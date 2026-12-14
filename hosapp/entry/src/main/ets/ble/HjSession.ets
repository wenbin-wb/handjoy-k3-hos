/**
 * 会话状态中枢：把 BLE 事件汇聚成「可订阅的状态 + 环形缓冲」，
 * 供多个页面同时订阅（页面进入订阅、离开取消），避免页面间抢夺回调。
 */
import { HjBleCentral, HjBleHooks, HjProtoGen, HjScanItem, XyStatus } from './HjBleCentral';
import { HjDeviceInfo, HjEventKind, HjFrame, HjInputEvent } from '../protocol/HjProtocol';
import { HjKeyCode } from '../protocol/HjKeyEvent';
import { HjDeviceName, HjModelInfo } from '../common/HjConst';
import { DeviceCapability, DeviceCapabilities } from '../common/DeviceCapability';
import { SettingsStore } from '../common/SettingsStore';
import { AppLog } from '../common/AppLog';
import { KeepAlive } from '../service/KeepAlive';

/** 连接状态快照（页面用 @State 持有，整体替换以触发刷新） */
export class ConnSnapshot {
  scanning: boolean = false;
  /** 最近一次扫描自动停止时发现的设备数（-1 = 还没扫过；0 = 没有搜索到设备） */
  scanHit: number = -1;
  connected: boolean = false;
  connecting: boolean = false;
  gen: number = 0; // HjProtoGen
  deviceName: string = '';
  deviceId: string = '';
  statusText: string = '未连接';
  errorText: string = '';
  servicesText: string = '';
  rssi: number = 0;

  // 设备信息
  firmwareMajor: number = -1;
  firmwareMinor: number = -1;
  ic: number = -1;
  serial: string = '';
  battery: number = -1;
  connInterval: number = -1;
  connLatency: number = -1;
  connTimeout: number = -1;
  padType: number = -1;
  connectType: number = -1;
  imageAbi: string = '';

  /** 能力矩阵 */
  capability: DeviceCapability = new DeviceCapability();
  /** 逍遥模式状态 */
  xyAvailable: boolean = false;
  xySpace: number = -1;
  xyRecoilCur: number = -1;
  xyRecoilParam: string = '';
  /** 最近一次键位槽回包：槽位与 7 个内部键码 */
  cjzcSlot: number = 0;
  cjzcKeys: Array<number> = [];
  /** 开发者模式：开启后界面显示协议编号、原始数据等专业内容。随快照分发，设置页切换后各页即时刷新 */
  developerMode: boolean = false;

  firmwareText(): string {
    return this.firmwareMajor < 0 ? '未知' : `${this.firmwareMajor}.${this.firmwareMinor}`;
  }

  /** 协议代际的显示文字：普通模式只说「新版/旧版」，开发者模式显示编号 */
  protoText(): string {
    if (this.gen === HjProtoGen.V2) {
      return this.developerMode ? 'V2（0xFFF0）' : '新版';
    }
    if (this.gen === HjProtoGen.V1) {
      return this.developerMode ? 'V1（0xFF00）' : '旧版';
    }
    return '-';
  }
}

/** 输入事件行（保留给页面渲染） */
export class InputRow {
  ts: number = 0;
  kind: number = 0; // 0=状态 1=按键 2=原始帧 3=错误
  text: string = '';
}

/** 页面订阅器 */
export class HjListener {
  onState: (s: ConnSnapshot) => void = () => {
  };
  onEvent: (ev: HjInputEvent) => void = () => {
  };
  onXiaoyao: (st: XyStatus) => void = () => {
  };
  onInput: (row: InputRow) => void = () => {
  };
  onScan: (items: Array<HjScanItem>) => void = () => {
  };
  onError: (msg: string) => void = () => {
  };
}

export class HjSession {
  private static instance: HjSession | undefined = undefined;

  static get(): HjSession {
    if (HjSession.instance === undefined) {
      HjSession.instance = new HjSession();
    }
    return HjSession.instance;
  }

  private ble: HjBleCentral = HjBleCentral.get();
  private state: ConnSnapshot = new ConnSnapshot();
  private listeners: Array<HjListener> = [];
  private inputs: Array<InputRow> = [];
  private scanning: boolean = false;
  private scanItems: Array<HjScanItem> = [];
  private initialized: boolean = false;

  /** 自动重连配置 */
  autoReconnect: boolean = true;
  private reconnectAttempts: number = 0;
  /** 用户主动断开：不触发自动重连 */
  private manualDisconnect: boolean = false;
  private reconnectTimer: number = -1;

  private static readonly MAX_INPUT: number = 400;

  /** 应用启动时调用一次：把 BLE 回调接到中枢 */
  init(): void {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    // 恢复上次的专业模式开关，保证各页与设置页一致
    this.state.developerMode = SettingsStore.getDeveloperMode();
    const hooks: HjBleHooks = new HjBleHooks();
    hooks.onScan = (items: Array<HjScanItem>): void => {
      this.scanItems = items;
      for (let i = 0; i < this.listeners.length; i++) {
        this.listeners[i].onScan(items);
      }
    };
    hooks.onScanFinished = (hit: number): void => {
      // BLE 层到点自动停了：同步本层的 scanning 标志，否则上层会一直当作还在扫描
      this.scanning = false;
      this.state.scanning = false;
      this.state.scanHit = hit;
      this.emitState();
    };
    hooks.onStateChange = (text: string): void => {
      this.state.statusText = text;
      AppLog.info('conn', text);
      this.pushInput(0, text);
      this.emitState();
    };
    hooks.onConnected = (gen: HjProtoGen): void => {
      this.state.connected = true;
      this.state.connecting = false;
      this.state.gen = gen;
      this.reconnectAttempts = 0;
      const model: HjModelInfo = HjDeviceName.toModel(this.state.deviceName, SettingsStore.getDeviceTypeOverride());
      this.state.capability = DeviceCapabilities.of(model);
      AppLog.info('conn', `已连接：${this.state.deviceName} 协议=${gen === HjProtoGen.V2 ? 'V2' : 'V1'} 型号=${this.state.capability.label}`);
      // 连接期间申请蓝牙长时任务，降低后台被系统回收的概率
      KeepAlive.start();
      this.emitState();
    };
    hooks.onDisconnected = (): void => {
      this.state.connected = false;
      this.state.connecting = false;
      this.state.gen = 0;
      KeepAlive.stop();
      this.emitState();
      this.scheduleReconnect();
    };
    hooks.onServices = (desc: string): void => {
      this.state.servicesText = desc;
      this.emitState();
    };
    hooks.onRaw = (uuid: string, hex: string): void => {
      AppLog.debug('gatt', `RAW ${uuid.substring(4, 8)} ${hex}`);
    };
    hooks.onFrame = (frame: HjFrame, hex: string): void => {
      AppLog.debug('protocol', `帧 cmd=${frame.cmd}(0x${frame.cmd.toString(16).toUpperCase()}) ${hex}`);
      this.pushInput(2, `帧 cmd=${frame.cmd} ${hex}`);
    };
    hooks.onEvent = (ev: HjInputEvent): void => {
      if (ev.kind === HjEventKind.CJZC) {
        this.state.cjzcSlot = ev.x;
        this.state.cjzcKeys = ev.keyList.slice();
        AppLog.info('protocol', `键位槽 ${ev.x} 回包：${ev.keyList.length} 键`);
      }
      const text: string = HjSession.describeEvent(ev);
      this.pushInput(1, text);
      for (let i = 0; i < this.listeners.length; i++) {
        try {
          this.listeners[i].onEvent(ev);
        } catch (e) {
          AppLog.warn('ui', '输入事件回调异常');
        }
      }
    };
    hooks.onInfo = (info: HjDeviceInfo): void => {
      this.state.firmwareMajor = info.firmwareMajor;
      this.state.firmwareMinor = info.firmwareMinor;
      this.state.ic = info.ic;
      this.state.serial = info.serial;
      this.state.battery = info.battery;
      this.state.connInterval = info.connInterval;
      this.state.connLatency = info.connLatency;
      this.state.connTimeout = info.connTimeout;
      this.state.padType = info.padType;
      this.state.connectType = info.connectType;
      this.state.imageAbi = info.imageAbi;
      this.emitState();
    };
    hooks.onRssi = (rssi: number): void => {
      this.state.rssi = rssi;
      this.emitState();
    };
    hooks.onXiaoyao = (st: XyStatus): void => {
      this.state.xyAvailable = st.available;
      this.state.xySpace = st.space;
      this.state.xyRecoilCur = st.recoilCur;
      this.state.xyRecoilParam = st.recoilParam;
      for (let i = 0; i < this.listeners.length; i++) {
        try {
          this.listeners[i].onXiaoyao(st);
        } catch (e) {
          AppLog.warn('ui', '逍遥状态回调异常');
        }
      }
      this.emitState();
    };
    hooks.onError = (msg: string): void => {
      this.state.connecting = false;
      this.state.errorText = msg;
      AppLog.error('ble', msg);
      this.pushInput(3, msg);
      for (let i = 0; i < this.listeners.length; i++) {
        this.listeners[i].onError(msg);
      }
      this.emitState();
    };
    this.ble.setHooks(hooks);
  }

  // ---------------- 订阅 ----------------

  addListener(l: HjListener): void {
    this.listeners.push(l);
  }

  removeListener(l: HjListener): void {
    const idx: number = this.listeners.indexOf(l);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  private emitState(): void {
    const snap: ConnSnapshot = this.snapshot();
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onState(snap);
      } catch (e) {
        AppLog.warn('ui', '状态回调异常');
      }
    }
  }

  snapshot(): ConnSnapshot {
    const s: ConnSnapshot = new ConnSnapshot();
    s.scanning = this.state.scanning;
    s.scanHit = this.state.scanHit;
    s.connected = this.state.connected;
    s.connecting = this.state.connecting;
    s.gen = this.state.gen;
    s.deviceName = this.state.deviceName;
    s.deviceId = this.state.deviceId;
    s.statusText = this.state.statusText;
    s.errorText = this.state.errorText;
    s.servicesText = this.state.servicesText;
    s.rssi = this.state.rssi;
    s.firmwareMajor = this.state.firmwareMajor;
    s.firmwareMinor = this.state.firmwareMinor;
    s.ic = this.state.ic;
    s.serial = this.state.serial;
    s.battery = this.state.battery;
    s.connInterval = this.state.connInterval;
    s.connLatency = this.state.connLatency;
    s.connTimeout = this.state.connTimeout;
    s.padType = this.state.padType;
    s.connectType = this.state.connectType;
    s.imageAbi = this.state.imageAbi;
    s.capability = this.state.capability;
    s.xyAvailable = this.state.xyAvailable;
    s.xySpace = this.state.xySpace;
    s.xyRecoilCur = this.state.xyRecoilCur;
    s.xyRecoilParam = this.state.xyRecoilParam;
    s.cjzcSlot = this.state.cjzcSlot;
    s.cjzcKeys = this.state.cjzcKeys.slice();
    s.developerMode = this.state.developerMode;
    return s;
  }

  /**
   * 切换开发者模式并通知所有订阅页面刷新。
   * 从设置页调用；其它页面只读快照里的 developerMode，不直接改。
   */
  setDeveloperMode(on: boolean): void {
    SettingsStore.setDeveloperMode(on);
    this.state.developerMode = on;
    this.emitState();
  }

  get scanResult(): Array<HjScanItem> {
    return this.scanItems;
  }

  recentInputs(): Array<InputRow> {
    return this.inputs.slice();
  }

  clearInputs(): void {
    this.inputs = [];
  }

  private pushInput(kind: number, text: string): void {
    const row: InputRow = new InputRow();
    row.ts = Date.now();
    row.kind = kind;
    row.text = text;
    this.inputs.push(row);
    if (this.inputs.length > HjSession.MAX_INPUT) {
      this.inputs.splice(0, this.inputs.length - HjSession.MAX_INPUT);
    }
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onInput(row);
      } catch (e) {
        // 忽略单页异常
      }
    }
  }

  static describeEvent(ev: HjInputEvent): string {
    switch (ev.kind) {
      case HjEventKind.KEY:
        return `按键 ${HjKeyCode.nameOf(ev.code)} ${ev.action === 1 ? '↓' : '↑'}（原始 ${ev.raw}）`;
      case HjEventKind.MOUSE_MOVE:
        return `鼠标位移 dx=${ev.x} dy=${ev.y}`;
      case HjEventKind.MOUSE_WHEEL:
        return `滚轮 ${ev.wheel}`;
      case HjEventKind.JOYSTICK:
        return `摇杆 x=${ev.x} y=${ev.y}`;
      case HjEventKind.PAD_ABS:
        return `触摸板 ${ev.x.toFixed(2)}, ${ev.y.toFixed(2)}`;
      case HjEventKind.PAD_ACTION:
        return ev.action === 1 ? '触摸板按下' : '触摸板抬起';
      default:
        return ev.desc;
    }
  }

  // ---------------- 操作（转调 BLE） ----------------

  async scan(): Promise<void> {
    if (this.scanning) {
      return;
    }
    // 先启动、成功后再置标志：BLE 层在「蓝牙未开启」等分支会提前返回（不抛异常、
    // 也不会走 onScanFinished），若先置 scanning 会让 UI 永远停在「扫描中」。
    this.state.scanHit = -1; // 新一轮扫描：清掉上一轮结果，避免空态残留
    this.emitState();
    const started: boolean = await this.ble.startScan();
    if (!started) {
      this.scanning = false;
      this.state.scanning = false;
      this.emitState();
      return;
    }
    this.scanning = true;
    this.state.scanning = true;
    this.emitState();
  }

  /** 用户手动停止扫描：让 BLE 层按当前命中数回传结论（原版停止即判定找到/没找到） */
  stopScan(): void {
    this.scanning = false;
    this.state.scanning = false;
    this.ble.stopScan(true);
    this.emitState();
  }

  /**
   * 连接设备。
   * @param resetAttempts 是否清零自动重连计数。用户主动连接/切换设备时清零；
   *        自动重连内部调用必须传 false，否则计数永远归零、上限提示永不触发
   *        （复核指出的中危项：原版 ConnectingActivity:217-227 用独立持久计数，
   *        仅在连接成功时归零 :200）。
   */
  async connect(deviceId: string, name: string, resetAttempts: boolean = true): Promise<void> {
    this.stopScan();
    this.cancelReconnect();
    if (resetAttempts) {
      this.reconnectAttempts = 0;
    }
    this.manualDisconnect = false;
    this.state.deviceId = deviceId;
    this.state.deviceName = name;
    this.state.connecting = true;
    this.state.errorText = '';
    this.state.serial = '';
    this.state.firmwareMajor = -1;
    this.state.firmwareMinor = -1;
    this.state.ic = -1;
    this.state.battery = -1;
    this.emitState();
    await this.ble.connect(deviceId, name);
  }

  disconnect(): void {
    this.manualDisconnect = true;
    this.cancelReconnect();
    this.ble.disconnect();
  }

  async setConnectType(type: number): Promise<void> {
    await this.ble.setConnectType(type);
  }

  async setPadType(type: number): Promise<void> {
    await this.ble.setPadType(type);
  }

  async requestKeymap(slot: number): Promise<void> {
    await this.ble.requestKeymap(slot);
  }

  /** 写键位槽（7 个内部键码） */
  async writeKeymap(slot: number, keys: Array<number>): Promise<void> {
    await this.ble.writeCjzcKeymap(slot, keys);
  }

  async refreshInfo(): Promise<void> {
    await this.ble.queryFirmwareInfo();
    await this.ble.querySerial();
    await this.ble.requestConnParams();
    await this.ble.readRssi();
  }

  // ---------------- 逍遥模式 ----------------

  xiaoyaoAvailable(): boolean {
    return this.ble.xiaoyaoAvailable();
  }

  xiaoyaoStatus(): XyStatus {
    return this.ble.xiaoyaoStatus;
  }

  async readDeviceMap(slot: number): Promise<Uint8Array> {
    return await this.ble.readXiaoyaoMap(slot);
  }

  /**
   * 写入整份映射。
   * **只有 A 空间有写入通道**：原版 `abt.java:111-113` → `adl.java:168-213` 恒定写 `0x2102`，函数内无选槽动作，
   * 全仓也找不到写 `0x2103`（M 空间）的路径。因此本方法不接收槽位参数——传 M 也不会写到 M。
   * 调用方必须在目标为 M 空间时拦截（见 EditorPage 的 confirmWrite）。
   */
  async writeDeviceConfig(blob: Uint8Array, support: Uint8Array): Promise<number> {
    return await this.ble.writeXiaoyaoConfig(blob, support);
  }

  /** 读取写尾包 support（0x2011，4 字节） */
  async readDeviceSupport(): Promise<Uint8Array> {
    return await this.ble.readXiaoyaoRecoil();
  }

  /**
   * 写入压枪参数（0x2011，4 字节，4 组力度）。源 DeviceInfoActivity.writeConfig()。
   * 成功后刷新快照里的 recoilParam / recoilCur。
   */
  async writeRecoilConfig(param: Uint8Array): Promise<number> {
    const rc: number = await this.ble.writeXiaoyaoRecoil(param);
    if (rc === 0) {
      await this.ble.probeXiaoyao();
    }
    return rc;
  }

  async refreshXiaoyaoStatus(): Promise<void> {
    await this.ble.probeXiaoyao();
  }

  runDemo(): number {
    return this.ble.runDemo();
  }

  // ---------------- 自动重连 ----------------

  private scheduleReconnect(): void {
    if (this.manualDisconnect || !this.autoReconnect || this.state.deviceId.length === 0) {
      return;
    }
    if (this.reconnectAttempts >= 3) {
      // 达到上限要对用户可见（原版 failed.overtimes 语义：多次重连失败请重新扫描）
      AppLog.warn('conn', '自动重连已停止（连续 3 次失败），可手动重连');
      this.state.errorText = '多次自动重连失败：请确认外设已开机、在手机附近，' +
        '且没有被其他手机连接；可点「扫描设备」重新连接';
      this.emitState();
      return;
    }
    this.reconnectAttempts++;
    this.cancelReconnect();
    this.reconnectTimer = setTimeout(() => {
      AppLog.info('conn', `自动重连（第 ${this.reconnectAttempts} 次）`);
      this.connect(this.state.deviceId, this.state.deviceName, false);
    }, 2000);
  }

  private cancelReconnect(): void {
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }
}
