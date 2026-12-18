/**
 * 会话状态中枢：把 BLE 事件汇聚成「可订阅的状态 + 环形缓冲」，
 * 供多个页面同时订阅（页面进入订阅、离开取消），避免页面间抢夺回调。
 */
import { HjBleCentral, HjBleHooks, HjProtoGen, HjScanItem, XyStatus } from './HjBleCentral';
import { HjDeviceInfo, HjEventKind, HjFrame, HjInputEvent } from '../protocol/HjProtocol';
import { HjKeyCode } from '../protocol/HjKeyEvent';
import { HjConnectType, HjDeviceName, HjModelInfo } from '../common/HjConst';
import { XyConst } from '../common/XyUuids';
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
  /**
   * 上一次连接/尝试连接的设备（#56）：冷启动从 SettingsStore 灌入，connect 成功后更新，
   * 由 snapshot() 持续下发——扫描/错误/RSSI 等状态广播不会把它清空。
   * 首页「自动重连」应读这两个字段（而不是只用 deviceId 的冷启动补丁）。
   */
  lastDeviceId: string = '';
  lastDeviceName: string = '';
  statusText: string = '未连接';
  errorText: string = '';
  servicesText: string = '';
  rssi: number = 0;

  // 设备信息
  firmwareMajor: number = -1;
  firmwareMinor: number = -1;
  /** 固件 git 版本（V2 0xFFF5 value[8..9] 小端；V1 CMD220 子帧0 恒 0；未知 -1；供 #5 写包画像使用） */
  firmwareGit: number = -1;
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
  /**
   * #111：本次连接是否由用户主动发起（connect(..., resetAttempts=true)）。
   * false = 自动重连——DeviceHub 不得因它改写「当前设备」偏好（会抢走用户手动选的 USB）。
   */
  manualConnect: boolean = false;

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
  /** #116：自增 id（ForEach 稳定 key；头插时旧行 key 不变，不整表重建） */
  id: number = 0;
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
  /** #116：inputs 环形缓冲的写入头（满后覆盖最旧，pushInput 不再 O(n) splice） */
  private inputHead: number = 0;
  /** #116：输入行自增 id（ForEach 稳定 key，避免 index 变化整表重建） */
  private inputSeq: number = 0;
  /** #110：应用是否在后台（后台不得下发 CONFIG；后台完成的连接/初始化要补 HID(0)） */
  private appInBackground: boolean = false;
  /** #110：退后台后的 HID 补偿定时器（Android app/a.java:115-148 的 1s/3s 延迟补偿） */
  private bgHidTimer: number = -1;
  private scanning: boolean = false;
  private scanItems: Array<HjScanItem> = [];
  private initialized: boolean = false;

  /** 自动重连配置 */
  autoReconnect: boolean = true;
  private reconnectAttempts: number = 0;
  /** 用户主动断开：不触发自动重连 */
  private manualDisconnect: boolean = false;
  private reconnectTimer: number = -1;
  /** 自动重连最多尝试次数；达到后 errorText 文案与之保持一致（#55「最多 3 次尝试」） */
  private static readonly MAX_RECONNECT_ATTEMPTS: number = 3;
  /** 自动重连间隔（原 2000ms；#55 收敛为具名常量） */
  private static readonly RECONNECT_DELAY_MS: number = 2000;
  /**
   * 当前页面是否需要配置模式（CONFIG=1）：EditorPage/InputPage 进入时置 true、离开时置 false。
   * 应用退后台切 HID 时**保留**该标记；回前台时据此恢复 CONFIG（Issue #14）。
   */
  private configModeRequired: boolean = false;

  private static readonly MAX_INPUT: number = 400;
  /** #110：退后台后延迟补发 HID 的等待（Android app/a.java: 1000ms） */
  private static readonly BG_HID_COMPENSATE_MS: number = 1000;
  /**
   * 写配置重试上限：**2 次**（总尝试 ≤ 3）。
   * 依据 `z1/acv.java:157-160` 的 `retryWhen` 条件 `num < 3` 与 `z1/aqq.java:52-57`：
   * 首次 onError 前 `retries` 自增为 1（1<3 重试）、第二次为 2（2<3 重试）、第三次为 3（3<3 假→终止），
   * 所以是「首次 + 2 次重试 = 3 次尝试」，不是 4 次（独立验收指出）。
   */
  private static readonly MAX_WRITE_RETRIES: number = 2;
  /** -2（写超时）重试前等待：acv.java:143-147 Thread.sleep(1000L) */
  private static readonly RETRY_DELAY_TIMEOUT_MS: number = 1000;
  /** -97（非 adl 策略/无通道）重试前等待：acv.java:149-153 Thread.sleep(3000L) */
  private static readonly RETRY_DELAY_NOT_ADL_MS: number = 3000;

  /** 应用启动时调用一次：把 BLE 回调接到中枢 */
  init(): void {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    // 恢复上次的专业模式开关，保证各页与设置页一致
    this.state.developerMode = SettingsStore.getDeveloperMode();
    AppLog.setVerbose(this.state.developerMode);
    // #56：冷启动把「上次设备」灌进会话状态（而不是只在首页页面快照里改），后续 emitState 不会清空
    this.state.lastDeviceId = SettingsStore.getLastDeviceId();
    this.state.lastDeviceName = SettingsStore.getLastDeviceName();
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
    // #44：连接初始化时下发哪种连接方式——当前页面需要配置模式（编辑器/设备测试在栈顶）时用 CONFIG，
    // 否则用用户持久化偏好。这样即使用户把偏好设为 HID，页面打开期间重连也不会丢按键。
    hooks.resolveConnectType = (persisted: number): number => {
      // #110：应用在后台时绝不下发 CONFIG（后台连接/重连完成后玩家切回游戏会键鼠无响应）→ 用 HID
      if (this.appInBackground) {
        return HjConnectType.HID;
      }
      return this.configModeRequired ? HjConnectType.CONFIG : persisted;
    };
    hooks.onConnected = (gen: HjProtoGen): void => {
      this.state.connected = true;
      this.state.connecting = false;
      this.state.gen = gen;
      this.state.errorText = ''; // #75③：连接成功清掉上一轮错误卡片
      // 注意：这里**不能**清 reconnectAttempts。onConnected 只表示服务发现完成/协议代际已确定，
      // 后面的初始化仍可能超时/卡死并走 onConnectFailed→scheduleReconnect。
      // 若在此清零，「最多 3 次」永远不成立 → 无限重连。清零放到初始化真正完成的 onInitDone。
      const model: HjModelInfo = HjDeviceName.toModel(this.state.deviceName, SettingsStore.getDeviceTypeOverride());
      this.state.capability = DeviceCapabilities.of(model);
      AppLog.info('conn', `已连接：${this.state.deviceName} 协议=${gen === HjProtoGen.V2 ? 'V2' : 'V1'} 型号=${this.state.capability.label}`);
      // 连接期间申请蓝牙长时任务，降低后台被系统回收的概率
      KeepAlive.setConnected(true);
      KeepAlive.start();
      this.emitState();
    };
    // 连接初始化真正完成（runInitSequence + probeXiaoyao 成功）后才清零自动重连计数
    hooks.onInitDone = (seq: number): void => {
      if (seq !== this.ble.connectionSeq || !this.state.connected) {
        return; // 旧代际/已断开的迟到回调不得清零
      }
      this.reconnectAttempts = 0;
      // #110：连接初始化完成时若已在后台，且设备仍处 CONFIG → 补发 HID(0)
      if (this.appInBackground && this.state.connectType === HjConnectType.CONFIG) {
        AppLog.info('conn', '连接完成时应用在后台：补发 HID(0)');
        this.setConnectType(HjConnectType.HID, false);
      }
      if (this.appInBackground) {
        this.scheduleBackgroundHidCompensation();
      }
    };
    hooks.onDisconnected = (): void => {
      this.state.connected = false;
      this.state.connecting = false;
      this.state.gen = 0;
      this.state.errorText = ''; // #75③：断开后不残留上一轮错误
      KeepAlive.setConnected(false);
      KeepAlive.stop();
      this.emitState();
      this.scheduleReconnect();
    };
    // #55：连接失败统一出口（连接超时/异常/服务发现失败/初始化超时/GATT 卡死）：
    // 结束 connecting 并按代际去重后自动重连；与 onDisconnected 的排程通过 reconnectTimer 去重。
    hooks.onConnectFailed = (msg: string, seq: number): void => {
      if (seq !== this.ble.connectionSeq) {
        return; // 旧 attempt 的迟到失败：不得打断新连接/重复计数
      }
      this.state.connected = false;
      this.state.connecting = false;
      this.state.gen = 0;
      this.state.errorText = msg;
      KeepAlive.setConnected(false);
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
      // #116：AppLog.debug 自己会早退，但实参模板串在调用前已求值 → 用 isVerbose 门控，普通模式不做字符串拼接
      if (AppLog.isVerbose()) {
        AppLog.debug('protocol', `帧 cmd=${frame.cmd}(0x${frame.cmd.toString(16).toUpperCase()}) ${hex}`);
        this.pushInput(2, `帧 cmd=${frame.cmd} ${hex}`);
      }
    };
    hooks.onEvent = (ev: HjInputEvent): void => {
      if (ev.kind === HjEventKind.CJZC) {
        this.state.cjzcSlot = ev.x;
        this.state.cjzcKeys = ev.keyList.slice();
        AppLog.info('protocol', `键位槽 ${ev.x} 回包：${ev.keyList.length} 键`);
      }
      if (ev.kind === HjEventKind.CJZC_SET_ACK) {
        // CMD152：键位槽写入回执（源 z1/aey.java；protocol-fix 约定 x=槽位号）
        AppLog.info('protocol', `键位槽 ${ev.x} 写入回执`);
      }
      if (ev.kind === HjEventKind.DEVICE_NOTE) {
        AppLog.info('protocol', `设备回包：${ev.desc}`);
      }
      const text: string = HjSession.describeEvent(ev);
      this.pushInput(1, text);
      for (let i = 0; i < this.listeners.length; i++) {
        try {
          this.listeners[i].onEvent(ev);
        } catch (e) {
          AppLog.warn('ui', '输入事件回调异常', e);
        }
      }
    };
    hooks.onInfo = (info: HjDeviceInfo): void => {
      this.state.firmwareMajor = info.firmwareMajor;
      this.state.firmwareMinor = info.firmwareMinor;
      this.state.firmwareGit = info.firmwareGit;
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
      if (this.state.rssi === rssi) {
        return; // #65B：值没变不广播整份快照
      }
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
          AppLog.warn('ui', '逍遥状态回调异常', e);
        }
      }
      this.emitState();
    };
    hooks.onError = (msg: string): void => {
      // #75②：普通 GATT 操作错误（订阅/读写超时等）不再清 connecting——
      // connecting 只由 onConnected/onDisconnected/onConnectFailed/用户取消驱动。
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
        AppLog.warn('ui', '状态回调异常', e);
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
    s.lastDeviceId = this.state.lastDeviceId;
    s.lastDeviceName = this.state.lastDeviceName;
    s.statusText = this.state.statusText;
    s.errorText = this.state.errorText;
    s.servicesText = this.state.servicesText;
    s.rssi = this.state.rssi;
    s.firmwareMajor = this.state.firmwareMajor;
    s.firmwareMinor = this.state.firmwareMinor;
    s.firmwareGit = this.state.firmwareGit;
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
    s.manualConnect = this.state.manualConnect;
    return s;
  }

  /**
   * 切换开发者模式并通知所有订阅页面刷新。
   * 从设置页调用；其它页面只读快照里的 developerMode，不直接改。
   */
  setDeveloperMode(on: boolean): void {
    SettingsStore.setDeveloperMode(on);
    this.state.developerMode = on;
    AppLog.setVerbose(on); // r4-refactor：专业模式联动原始帧 DEBUG 开关
    this.emitState();
  }

  get scanResult(): Array<HjScanItem> {
    return this.scanItems;
  }

  /** #116：按时间顺序展开环形缓冲（每帧 pushInput 不再 O(n) splice 搬移 400 条） */
  recentInputs(): Array<InputRow> {
    if (this.inputs.length < HjSession.MAX_INPUT) {
      return this.inputs.slice();
    }
    return this.inputs.slice(this.inputHead).concat(this.inputs.slice(0, this.inputHead));
  }

  clearInputs(): void {
    this.inputs = [];
    this.inputHead = 0;
  }

  private pushInput(kind: number, text: string): void {
    const row: InputRow = new InputRow();
    row.id = ++this.inputSeq;
    row.ts = Date.now();
    row.kind = kind;
    row.text = text;
    if (this.inputs.length < HjSession.MAX_INPUT) {
      this.inputs.push(row);
    } else {
      this.inputs[this.inputHead] = row;
      this.inputHead = (this.inputHead + 1) % HjSession.MAX_INPUT;
    }
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onInput(row);
      } catch (e) {
        // 忽略单页异常（页面已销毁等清理分支，记录堆栈便于排查）
        AppLog.warn('ui', '输入行回调异常', e);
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
      case HjEventKind.JOYSTICK: {
        // 协议层 CMD130 左右摇杆各发一路（motionId 1=左 2=右），事件行需能区分
        const side: string = ev.motionId === 2 ? '右' : '左';
        return `${side}摇杆 x=${ev.x} y=${ev.y}`;
      }
      case HjEventKind.PAD_ABS:
        return `触摸板 ${ev.x.toFixed(2)}, ${ev.y.toFixed(2)}`;
      case HjEventKind.PAD_ACTION:
        return ev.action === 1 ? '触摸板按下' : '触摸板抬起';
      case HjEventKind.CJZC_SET_ACK:
        // CMD152 键位槽写入回执（x=槽位号）
        return `键位槽 ${ev.x} 写入成功`;
      case HjEventKind.DEVICE_NOTE:
        // 仅日志类回包（如 CMD224 序列号设置回包），desc 即文本
        return ev.desc;
      default:
        return ev.desc;
    }
  }

  // ---------------- 操作（转调 BLE） ----------------

  async scan(): Promise<void> {
    if (this.scanning) {
      return;
    }
    // 用户主动重新扫描 = 中断待执行的自动重连：否则 2s 后的 reconnectTimer 会走 connect()
    // → stopScanForConnect() 把刚开始的扫描静默停掉（用户既没结果也没提示）。
    // 只取消定时器；自动重连的计数与上限语义不变。
    this.cancelReconnect();
    // 先启动、成功后再置标志：BLE 层在「蓝牙未开启」等分支会提前返回（不抛异常、
    // 也不会走 onScanFinished），若先置 scanning 会让 UI 永远停在「扫描中」。
    this.state.scanHit = -1; // 新一轮扫描：清掉上一轮结果，避免空态残留
    this.state.errorText = ''; // #75③：新一轮扫描清掉上一轮错误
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
    if (!this.scanning && !this.state.scanning) {
      return; // #75①：未在扫描时不伪造「扫描结束/没有搜索到设备」空态
    }
    this.scanning = false;
    this.state.scanning = false;
    this.ble.stopScan(true);
    this.emitState();
  }

  /**
   * 发起连接前静默停扫（#75①）：只停扫描，不产出「扫描结束/没有搜索到设备」结论，
   * 也不改 scanHit（scanHit 只在真实扫描结束/手动停止时由 onScanFinished 更新）。
   */
  private stopScanForConnect(): void {
    this.scanning = false;
    this.state.scanning = false;
    this.ble.stopScan(false);
  }

  /**
   * 连接设备。
   * @param resetAttempts 是否清零自动重连计数。用户主动连接/切换设备时清零；
   *        自动重连内部调用必须传 false，否则计数永远归零、上限提示永不触发
   *        （复核指出的中危项：原版 ConnectingActivity:217-227 用独立持久计数，
   *        仅在连接成功时归零 :200）。
   */
  async connect(deviceId: string, name: string, resetAttempts: boolean = true): Promise<void> {
    this.stopScanForConnect();
    this.cancelReconnect();
    if (resetAttempts) {
      this.reconnectAttempts = 0;
    }
    this.manualDisconnect = false;
    this.state.deviceId = deviceId;
    this.state.deviceName = name;
    // #56：「上次设备」随连接更新，进会话状态（snapshot 持续下发）并落偏好
    this.state.lastDeviceId = deviceId;
    this.state.lastDeviceName = name;
    SettingsStore.saveLastDevice(deviceId, name);
    this.state.connecting = true;
    this.state.manualConnect = resetAttempts;
    this.state.errorText = '';
    this.state.serial = '';
    this.state.firmwareMajor = -1;
    this.state.firmwareMinor = -1;
    // 每次连接重置固件 git 与连接方式，避免上一位设备的画像残留（#5/#11）
    this.state.firmwareGit = -1;
    this.state.ic = -1;
    this.state.battery = -1;
    this.state.connectType = -1;
    this.emitState();
    await this.ble.connect(deviceId, name);
  }

  disconnect(): void {
    this.manualDisconnect = true;
    this.cancelReconnect();
    this.ble.disconnect();
  }

  /**
   * 切换设备连接方式（0=HID 普通键鼠，1=CONFIG 配置模式）。
   * 写入成功后更新快照里的 connectType（V2 0xFFF6 无回包，只能由写入结果更新；Android 侧 d.java:513-515 同样在写回调记录）。
   *
   * #44：`persist` 控制是否把该值写入 SettingsStore 的持久化偏好：
   * - true（默认）：用户主动在设备页切换模式（「当普通蓝牙键盘用」→ HID），写入偏好；
   * - false：页面进入/离开、退后台/回前台等**临时**切换（编辑器/设备测试需要 CONFIG、离开/退后台恢复 HID），
   *   只改运行时设备状态与快照，不覆盖用户偏好。否则退一次后台或离开一次编辑器，偏好就被改成 HID，
   *   重连时初始化会按偏好发 HID，编辑器/设备测试就收不到按键了。
   */
  async setConnectType(type: number, persist: boolean = true): Promise<boolean> {
    const ok: boolean = await this.ble.setConnectType(type);
    if (ok) {
      if (persist) {
        SettingsStore.setConnectType(type);
      }
      this.state.connectType = type;
      this.emitState();
      const modeText: string = type === HjConnectType.CONFIG ? '配置模式(1)' : 'HID/普通键鼠(0)';
      AppLog.info('conn', `设备连接方式已切换为 ${modeText}${persist ? '，已保存为偏好' : '（临时切换，不覆盖偏好）'}`);
    } else {
      AppLog.warn('conn', `设备连接方式切换失败（type=${type}），${persist ? '未保存设置' : '偏好未变'}`);
    }
    return ok;
  }

  async setPadType(type: number): Promise<boolean> {
    return await this.ble.setPadType(type);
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
   * 最近一次回读映射的错误码（#53 约定）：
   * 0 = 读成功（含 GATT 成功但 0..10 字节的空/无数据，对齐 abt.java:80 的 ≤10 语义）；
   * 非 0 = 读失败：-2 超时 / -4 无通道 / 其它为 BusinessError.code 原值（2900xxx，不折叠成 -96）。
   * 页面应按 `err !== 0` 才判失败；err===0 的空数据走「空间为空，可首次写入」分支。
   */
  getLastMapReadError(): number {
    return this.ble.getLastMapReadError();
  }

  /**
   * 写入整份映射（对应 z1/acv.java 的业务重试层）。
   * **只有 A 空间有写入通道**：原版 `abt.java:111-113` → `adl.java:168-213` 恒定写 `0x2102`，函数内无选槽动作，
   * 全仓也找不到写 `0x2103`（M 空间）的路径。因此本方法不接收槽位参数——传 M 也不会写到 M。
   * 调用方必须在目标为 M 空间时拦截（见 EditorPage 的 confirmWrite）。
   *
   * 重试对齐 z1/acv.java:118-160 + aqq.java:52-57：写失败返回 -2（超时）时等 1000ms、-97（非 adl/无通道）时等 3000ms，
   * 再重试；retryWhen 条件 `num < 3` 且首次失败 num 已自增为 1 → 最多 **2 次重试（总尝试 ≤ 3）**。
   * 其它错误码（-1/-3/-4/-96/-99 等）原版直接透传、不重试。返回值始终为最后一次尝试的错误码。
   */
  async writeDeviceConfig(blob: Uint8Array, support: Uint8Array): Promise<number> {
    let retries: number = 0;
    let rc: number = XyConst.ERR_EXCEPTION;
    while (true) {
      rc = await this.ble.writeXiaoyaoConfig(blob, support);
      if (rc === XyConst.ERR_OK) {
        if (retries > 0) {
          AppLog.info('xy', `写入重试成功：第 ${retries + 1} 次尝试`);
        }
        return rc;
      }
      if (retries >= HjSession.MAX_WRITE_RETRIES || !HjSession.isRetryableWriteCode(rc)) {
        break;
      }
      const waitMs: number = rc === XyConst.ERR_TIMEOUT
        ? HjSession.RETRY_DELAY_TIMEOUT_MS : HjSession.RETRY_DELAY_NOT_ADL_MS;
      AppLog.warn('xy', `写入失败 rc=${rc}（${XyConst.describeError(rc)}），` +
        `${waitMs}ms 后重试（第 ${retries + 1}/${HjSession.MAX_WRITE_RETRIES} 次重试）`);
      await this.delay(waitMs);
      retries++;
    }
    AppLog.warn('xy', `写入最终失败 rc=${rc}（${XyConst.describeError(rc)}），共尝试 ${retries + 1} 次`);
    return rc;
  }

  /** 原版仅对 -2/-97 重试：只有这两个码会转成 acn 异常触发 retryWhen（acv.java:126-160） */
  private static isRetryableWriteCode(rc: number): boolean {
    return rc === XyConst.ERR_TIMEOUT || rc === XyConst.ERR_NOT_ADL;
  }

  /**
   * 写入单个按键宏数据（#82）：对应 `z1/abx.java#a(aby)` → `adl.java#a(byte[], long, byte)`，
   * 通道 0x2100（`adl.v`），头包第 4 字节 = `index`（**0 起槽位**，来自 `abyVar.a(i)`，`acv.java:266-271`）。
   * 原版 abx **不重试**（超时 5000ms，失败直接返回错误码），本层同样不重试；
   * 返回 0 成功 / -3 超长 / -4 无 0x2100 通道 / -97 非 adl / 超时或 GATT 错误码原值。
   * 写成功只代表 BLE 写包被接受——是否生效需真机验证（由 Lead 做）。
   */
  async writeXiaoyaoMacro(bytes: Uint8Array, index: number): Promise<number> {
    const rc: number = await this.ble.writeXiaoyaoMacro(bytes, index);
    if (rc === XyConst.ERR_OK) {
      AppLog.info('xy', `宏写入完成：槽位 ${index}，${bytes.length} 字节`);
    } else {
      AppLog.warn('xy', `宏写入失败：槽位 ${index}，${bytes.length} 字节，rc=${rc}（${XyConst.describeError(rc)}）`);
    }
    return rc;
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
    if (rc === XyConst.ERR_OK) {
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

  // ---------------- 生命周期（Issue #14） ----------------

  /**
   * 标记当前页面是否需要配置模式（CONFIG=1）：只置标记、不直接下发命令。
   * EditorPage/InputPage 进入（aboutToAppear/onShown）置 true、离开（aboutToDisappear）置 false，
   * 发送动作仍由页面的 setConnectType 负责；本标记用于应用回前台时恢复 CONFIG。
   */
  setConfigModeRequired(required: boolean): void {
    this.configModeRequired = required;
    AppLog.info('conn', `配置模式需求：${required}`);
  }

  /**
   * 应用退后台：已连接则下发 HID(0)，并暂停 RSSI 轮询。
   * 依据 Android app/a.java:84-89（App 退后台时 `f.a().a(device, 0)`）。
   * #44：这是临时切 HID，**不持久化**（persist=false）——Android 的 HjAppDataBean 只是内存态，
   * 本端持久化偏好只代表用户的显式选择（设备页「当普通蓝牙键盘用」），不能被退后台覆盖。
   * **不修改 configModeRequired**：回前台时还要按它恢复 CONFIG（EditorPage/InputPage 仍在栈顶）。
   */
  async onAppBackground(): Promise<void> {
    this.appInBackground = true;
    this.ble.setRssiPollingEnabled(false);
    if (!this.state.connected) {
      return;
    }
    AppLog.info('conn', '应用退后台：下发 HID(0)（临时，不覆盖偏好）');
    const ok: boolean = await this.setConnectType(HjConnectType.HID, false);
    if (!ok) {
      AppLog.warn('conn', '应用退后台切换 HID 失败，设备可能仍处配置模式');
    }
    // 与 Android app/a.java:115-148 对齐：退后台 1s 后再补一次 HID（覆盖「切后台后才完成的连接」）
    this.scheduleBackgroundHidCompensation();
  }

  /** 退后台后的 HID 补偿：1s 后若仍在后台且设备为 CONFIG，再发一次 HID(0) */
  private scheduleBackgroundHidCompensation(): void {
    if (this.bgHidTimer !== -1) {
      clearTimeout(this.bgHidTimer);
    }
    this.bgHidTimer = setTimeout((): void => {
      this.bgHidTimer = -1;
      if (!this.appInBackground || !this.state.connected) {
        return;
      }
      if (this.state.connectType === HjConnectType.CONFIG) {
        AppLog.info('conn', '后台补偿：再次下发 HID(0)');
        this.setConnectType(HjConnectType.HID, false);
      }
    }, HjSession.BG_HID_COMPENSATE_MS);
  }

  /**
   * 应用回前台：恢复 RSSI 轮询；若已连接且当前页面需要配置模式，则恢复 CONFIG(1)。
   * 安卓由页面 onStart 重新写 1（DragViewActivity.java:167-169）；鸿蒙页面不重走 aboutToAppear，故按标记恢复。
   */
  async onAppForeground(): Promise<void> {
    this.appInBackground = false;
    if (this.bgHidTimer !== -1) {
      clearTimeout(this.bgHidTimer);
      this.bgHidTimer = -1;
    }
    this.ble.setRssiPollingEnabled(true);
    if (!this.state.connected) {
      return;
    }
    if (this.configModeRequired) {
      AppLog.info('conn', '应用回前台：恢复 CONFIG(1)（临时，不覆盖偏好）');
      const ok: boolean = await this.setConnectType(HjConnectType.CONFIG, false);
      if (!ok) {
        AppLog.warn('conn', '应用回前台恢复配置模式失败');
      }
      return;
    }
    // #110：非编辑态回前台但设备仍是 CONFIG（如持久偏好=CONFIG 用户主动选的）→ 恢复 HID，避免游戏键鼠无响应
    if (this.state.connectType === HjConnectType.CONFIG) {
      AppLog.info('conn', '应用回前台：非编辑态，设备仍为 CONFIG → 恢复 HID(0)');
      const hidOk: boolean = await this.setConnectType(HjConnectType.HID, false);
      if (!hidOk) {
        AppLog.warn('conn', '应用回前台恢复 HID 失败');
      }
    }
  }

  private delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout((): void => {
        resolve();
      }, ms);
    });
  }

  // ---------------- 自动重连 ----------------

  private scheduleReconnect(): void {
    if (this.manualDisconnect || !this.autoReconnect || this.state.deviceId.length === 0) {
      return;
    }
    // #55 去重：同一次失败可能同时经 onDisconnected / onConnectFailed / onError 到达；
    // 已有待执行的重连定时器时不再排程，也不重复计数。
    if (this.reconnectTimer !== -1) {
      return;
    }
    if (this.reconnectAttempts >= HjSession.MAX_RECONNECT_ATTEMPTS) {
      // 达到上限要对用户可见（原版 failed.overtimes 语义：多次重连失败请重新扫描）
      AppLog.warn('conn', `自动重连已停止（已达上限 ${HjSession.MAX_RECONNECT_ATTEMPTS} 次尝试），可手动重连`);
      this.state.errorText = `自动重连已尝试 ${HjSession.MAX_RECONNECT_ATTEMPTS} 次仍未成功` +
        `（最多 ${HjSession.MAX_RECONNECT_ATTEMPTS} 次）：请确认外设已开机、在手机附近，` +
        '且没有被其他手机连接；可点「扫描附近的设备」重新连接';
      this.emitState();
      return;
    }
    this.reconnectAttempts++;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      AppLog.info('conn', `自动重连（第 ${this.reconnectAttempts} 次）`);
      this.connect(this.state.deviceId, this.state.deviceName, false);
    }, HjSession.RECONNECT_DELAY_MS);
  }

  private cancelReconnect(): void {
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }
}
