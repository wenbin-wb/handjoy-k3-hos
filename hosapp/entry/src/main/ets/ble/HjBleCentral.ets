/**
 * 鸿蒙 BLE 中央设备封装：负责扫描、连接、服务发现、订阅通知、下发命令。
 * 对应 Android 侧 HJDeviceConnection（hjdevice/d.java）与策略层（z1/ade.java、z1/adi.java）。
 *
 * 关键约定：
 * - 命令帧用 **带响应写**（源实现 setWriteType(2)=WRITE_TYPE_DEFAULT），避免部分特征值拒绝 no-response；
 * - 监听器成对注册/注销，断开时清理；
 * - V2 设备不发送 V1 命令帧（协议内无对应命令），相关设置项会明确报「V2 不支持」。
 */
import { ble, constant, access, connection } from '@kit.ConnectivityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HjUuid, HjCmd, HjDeviceName, HjModelInfo } from '../common/HjConst';
import { XyUuid, XyConst } from '../common/XyUuids';
import { AppLog } from '../common/AppLog';
import { SettingsStore } from '../common/SettingsStore';
import { HjFrame, HjFrameDecoder, HjFrameBuilder, HjInputEvent, HjProtocolParser, HjDeviceInfo } from '../protocol/HjProtocol';

/** 蓝牙接口错误码（依据 SDK @ohos.bluetooth.ble.d.ts 的 @throws 说明） */
export class HjBleError {
  /** 401：Invalid parameter（参数缺失/类型错误/校验失败），不是权限问题 */
  static readonly INVALID_PARAMETER: number = 401;
  /** 201：Permission denied（未授予 ohos.permission.ACCESS_BLUETOOTH） */
  static readonly PERMISSION_DENIED: number = 201;
}

/** 连接协议代际 */
export enum HjProtoGen {
  UNKNOWN = 0,
  V1 = 1,
  V2 = 2
}

/** 扫描到的设备 */
export class HjScanItem {
  deviceId: string = '';
  name: string = '';
  rssi: number = 0;
  isHj: boolean = false;
  model: string = '';
}

/** 逍遥模式通道状态 */
export class XyStatus {
  available: boolean = false;
  space: number = -1;
  recoilCur: number = -1;
  recoilParam: string = '';
  lastReadSlot: number = 0;
  lastReadHex: string = '';
}

/** 回调集合（用类承载空实现，避免 ArkTS 对象字面量的类型歧义） */
export class HjBleHooks {
  onScan: (items: Array<HjScanItem>) => void = () => {
  };
  onStateChange: (text: string) => void = () => {
  };
  onConnected: (gen: HjProtoGen) => void = () => {
  };
  onDisconnected: () => void = () => {
  };
  onServices: (desc: string) => void = () => {
  };
  onRaw: (uuid: string, hex: string) => void = () => {
  };
  onFrame: (frame: HjFrame, hex: string) => void = () => {
  };
  onEvent: (ev: HjInputEvent) => void = () => {
  };
  onInfo: (info: HjDeviceInfo) => void = () => {
  };
  onRssi: (rssi: number) => void = () => {
  };
  onXiaoyao: (st: XyStatus) => void = () => {
  };
  onError: (msg: string) => void = () => {
  };
  /** 扫描自动停止后回调（hit = 本次发现的设备数；0 表示「没有搜索到设备」） */
  onScanFinished: (hit: number) => void = () => {
  };
}

export class HjBleCentral {
  private static instance: HjBleCentral | undefined = undefined;

  /** 扫描信号门限（dBm）：官方文档规定 rssiThreshold 取值范围 [-128,127]，取 -127 表示不按信号强度过滤任何真实设备 */
  static readonly SCAN_RSSI_THRESHOLD_ALL: number = -127;
  /**
   * 扫描自动停止（原版 ConnectQuestionActivity.java:70 的 8 秒自动停；
   * 鸿蒙原来只有手动 stopScan，用户会一直停在「扫描中」看不到无结果态）。
   */
  static readonly SCAN_AUTO_STOP_MS: number = 8000;
  /** GATT 连接超时（原版 ConnectingActivity 连接阶段 5~15 秒，取上限 15 秒） */
  static readonly CONNECT_TIMEOUT_MS: number = 15000;
  /** 服务发现 + 初始化超时（原版 ConnectingActivity 初始化阶段 25 秒，HjKeyEvent:11） */
  static readonly INIT_TIMEOUT_MS: number = 25000;

  static get(): HjBleCentral {
    if (HjBleCentral.instance === undefined) {
      HjBleCentral.instance = new HjBleCentral();
    }
    return HjBleCentral.instance;
  }

  private hooks: HjBleHooks = new HjBleHooks();
  private gatt: ble.GattClientDevice | undefined = undefined;
  private connected: boolean = false;
  private scanning: boolean = false;
  private gen: HjProtoGen = HjProtoGen.UNKNOWN;

  /** 发现的特征值 */
  private dataChar: ble.BLECharacteristic | undefined = undefined;
  private fastChar: ble.BLECharacteristic | undefined = undefined;
  private cmdChar: ble.BLECharacteristic | undefined = undefined;
  private v2KeyMotionChar: ble.BLECharacteristic | undefined = undefined;
  private v2DataChar: ble.BLECharacteristic | undefined = undefined;
  private v2ConnPrmChar: ble.BLECharacteristic | undefined = undefined;
  private v2FwInfoChar: ble.BLECharacteristic | undefined = undefined;
  private v2SerialChar: ble.BLECharacteristic | undefined = undefined;
  private v2ConnTypeChar: ble.BLECharacteristic | undefined = undefined;
  private v2PhoneTypeChar: ble.BLECharacteristic | undefined = undefined;
  private batteryChar: ble.BLECharacteristic | undefined = undefined;

  // ---- 逍遥模式（0x2000-e619 服务族）----
  private xyTrigger: ble.BLECharacteristic | undefined = undefined;
  private xyQ: ble.BLECharacteristic | undefined = undefined;
  private xyR: ble.BLECharacteristic | undefined = undefined;
  private xyS: ble.BLECharacteristic | undefined = undefined;
  private xyT: ble.BLECharacteristic | undefined = undefined;
  private xySpaceChar: ble.BLECharacteristic | undefined = undefined;
  private xyRecoilCurChar: ble.BLECharacteristic | undefined = undefined;
  private xyRecoilParamChar: ble.BLECharacteristic | undefined = undefined;
  private xyRawChar: ble.BLECharacteristic | undefined = undefined;
  private xyCfgChar: ble.BLECharacteristic | undefined = undefined;
  private xyMap2Char: ble.BLECharacteristic | undefined = undefined;
  private xyStatus: XyStatus = new XyStatus();

  /** 保存回调引用，便于 off() 成对注销 */
  private connStateCb: ((state: ble.BLEConnectionChangeState) => void) | undefined = undefined;
  private charChangeCb: ((char: ble.BLECharacteristic) => void) | undefined = undefined;
  private scanCb: ((results: Array<ble.ScanResult>) => void) | undefined = undefined;

  private rssiTimer: number = -1;
  private decoder: HjFrameDecoder = new HjFrameDecoder();
  readonly parser: HjProtocolParser = new HjProtocolParser();

  private scanMap: Map<string, HjScanItem> = new Map<string, HjScanItem>();
  /** 扫描自动停止定时器 */
  private scanTimer: number = -1;
  /**
   * 本轮扫描结果中的 HandJoy 设备数（含 mergePairedDevices 并入的已配对设备）。
   * 原版「没有搜索到设备」判定用的是适配器里的 HJ 设备数
   * （common/a.java:42 仅收 HjDeviceName 命中的设备，:51 返回该数；
   * ConnectQuestionActivity:110-117/285-293 用它决定是否显示排查建议）。
   * 口径必须与**用户实际看到的列表**一致：键盘以 HID 身份连过之后就扫不到，
   * 只能靠已配对列表列出（真机实测该情况），若只数「空中发现的」会出现
   * 「列表里有键盘、却提示没有搜索到设备」的自相矛盾。
   */
  private hjHitCount(): number {
    let n: number = 0;
    this.scanMap.forEach((v: HjScanItem) => {
      if (v.isHj) {
        n++;
      }
    });
    return n;
  }
  /** GATT 连接超时定时器 */
  private connectTimer: number = -1;
  /** 初始化超时定时器 */
  private initTimer: number = -1;
  /**
   * 连接代际：每次 connect() 递增。discover() 在开头快照它，每个 await 之后比对，
   * 不一致说明期间发生过断开/重连，旧续体必须安静退出——否则会用旧代际的
   * onConnected 回调、并清掉新一轮的 initTimer（复核指出的加固项）。
   */
  private connSeq: number = 0;
  /** 服务是否已发现（用于区分「连上但服务发现卡住」与「根本连不上」两类超时） */
  private servicesReady: boolean = false;

  get connectionGen(): HjProtoGen {
    return this.gen;
  }

  get isConnected(): boolean {
    return this.connected;
  }

  setHooks(hooks: HjBleHooks): void {
    this.hooks = hooks;
  }

  /** 蓝牙是否已开启 */
  isBluetoothOn(): boolean {
    try {
      return access.getState() === access.BluetoothState.STATE_ON;
    } catch (e) {
      AppLog.warn('ble', `读取蓝牙开关状态失败：${(e as BusinessError).code}`);
      return false;
    }
  }

  /**
   * 把 BusinessError 翻译成可读原因。
   * 错误码依据 SDK `@ohos.bluetooth.ble.d.ts`：201 = Permission denied；401 = Invalid parameter；
   * 801 = Capability not supported；2900xxx = 蓝牙服务子系统错误。
   */
  static describeBleError(e: Object, action: string): string {
    const err: BusinessError = e as BusinessError;
    const code: number = err.code === undefined ? -1 : err.code;
    if (code === HjBleError.PERMISSION_DENIED) {
      return `${action}失败：未授予蓝牙权限，请点击「重新申请权限」`;
    }
    if (code === HjBleError.INVALID_PARAMETER) {
      return `${action}失败：参数无效（错误码 401）`;
    }
    if (code === 801) {
      return `${action}失败：当前设备不支持该能力`;
    }
    if (code === 2900001) {
      return `${action}失败：蓝牙服务异常，请重开蓝牙`;
    }
    if (code === 2900003) {
      return `${action}失败：蓝牙未开启`;
    }
    if (code === 2900099) {
      return `${action}失败：操作失败，请重试`;
    }
    return `${action}失败（错误码 ${code}）`;
  }

  // ---------------- 扫描 ----------------

  /**
   * 开始扫描。返回是否真的启动了（用于让上层回滚 scanning 标志：
   * 蓝牙未开等提前返回的分支不会走 onScanFinished，若不回滚会让 UI 永远停在「扫描中」）。
   */
  async startScan(): Promise<boolean> {
    if (this.scanning) {
      return true;
    }
    if (!this.isBluetoothOn()) {
      this.emitError('蓝牙未开启，请先在系统设置中打开蓝牙');
      return false;
    }
    this.scanCb = (results: Array<ble.ScanResult>): void => {
      this.handleScan(results);
    };
    try {
      ble.on('BLEDeviceFind', this.scanCb);
      ble.startBLEScan(HjBleCentral.buildScanFilters(), HjBleCentral.buildScanOptions());
      this.scanning = true;
      this.scanMap.clear();
      this.emitState('正在扫描附近的 BLE 设备…');
      this.mergePairedDevices();
      // 到点自动停（原版 8 秒），停后由上层展示「没有搜索到设备」空态
      this.clearScanTimer();
      this.scanTimer = setTimeout(() => {
        this.scanTimer = -1;
        const hit: number = this.hjHitCount();
        this.stopScan();
        this.emitState(hit > 0 ? `扫描结束，发现 ${hit} 个键盘` : '扫描结束，没有搜索到设备');
        this.hooks.onScanFinished(hit);
      }, HjBleCentral.SCAN_AUTO_STOP_MS);
    } catch (e) {
      // 注册成功但启动失败：成对撤销监听
      this.offScanListener();
      this.emitError(HjBleCentral.describeBleError(e as Object, '扫描'));
      return false;
    }
    return true;
  }

  /**
   * 扫描过滤器。`startBLEScan(filters)` 要求过滤器非空：空数组在真机上返回 401（Invalid parameter），
   * 真机实测见 docs/12。这里用「信号强度门限」做恒真过滤，等效于扫描全部设备，
   * 且不依赖设备名前缀（型号表含 HJ / HANDJOY / STK / HY01 多种前缀，按名过滤会漏设备）。
   * 官方文档明确「不允许 filters 中所有 ScanFilters 都配置为空过滤器，否则返回 401」；
   * rssiThreshold 取值范围 [-128,127]，-127 低于任何真实设备的接收信号。
   */
  static buildScanFilters(): Array<ble.ScanFilter> {
    const filter: ble.ScanFilter = {
      rssiThreshold: HjBleCentral.SCAN_RSSI_THRESHOLD_ALL
    };
    const filters: Array<ble.ScanFilter> = [filter];
    return filters;
  }

  /** 扫描参数：低延迟模式，尽快发现设备 */
  static buildScanOptions(): ble.ScanOptions {
    const options: ble.ScanOptions = {
      dutyMode: ble.ScanDuty.SCAN_MODE_LOW_LATENCY,
      matchMode: ble.MatchMode.MATCH_MODE_AGGRESSIVE
    };
    return options;
  }

  /**
   * 停止扫描。reportResult=true 时按当前空口命中数回传结论
   * （原版手动停止会立刻给出「找到/没找到」的判定：ConnectQuestionActivity:285-295）。
   * connect() 内部调用的 stopScan 不传该参数，避免把「连接前停扫」误报成扫描结论。
   */
  stopScan(reportResult: boolean = false): void {
    this.clearScanTimer();
    if (this.scanning) {
      try {
        ble.stopBLEScan();
      } catch (e) {
        // 停止失败不阻塞
      }
    }
    this.offScanListener();
    this.scanning = false;
    if (reportResult) {
      const hit: number = this.hjHitCount();
      this.emitState(hit > 0 ? `已停止扫描，发现 ${hit} 个键盘` : '已停止扫描，没有搜索到设备');
      this.hooks.onScanFinished(hit);
    }
  }

  private offScanListener(): void {
    if (this.scanCb !== undefined) {
      try {
        ble.off('BLEDeviceFind', this.scanCb);
      } catch (e) {
        // 已注销则忽略
      }
      this.scanCb = undefined;
    }
  }

  /** 清扫描自动停止定时器 */
  private clearScanTimer(): void {
    if (this.scanTimer !== -1) {
      clearTimeout(this.scanTimer);
      this.scanTimer = -1;
    }
  }

  /** 清连接超时定时器 */
  private clearConnectTimer(): void {
    if (this.connectTimer !== -1) {
      clearTimeout(this.connectTimer);
      this.connectTimer = -1;
    }
  }

  /** 清初始化超时定时器 */
  private clearInitTimer(): void {
    if (this.initTimer !== -1) {
      clearTimeout(this.initTimer);
      this.initTimer = -1;
    }
  }

  /** 清全部超时定时器（断开/重连/清理时统一调用，防止幽灵超时把新连接打断） */
  private clearAllTimers(): void {
    this.clearScanTimer();
    this.clearConnectTimer();
    this.clearInitTimer();
  }

  private handleScan(results: Array<ble.ScanResult>): void {
    for (let i = 0; i < results.length; i++) {
      const r: ble.ScanResult = results[i];
      const name: string = r.deviceName === undefined || r.deviceName === null ? '' : r.deviceName;
      const item: HjScanItem = new HjScanItem();
      item.deviceId = r.deviceId;
      item.name = name;
      item.rssi = r.rssi;
      const model: HjModelInfo = HjDeviceName.toModel(name);
      item.isHj = model.type !== -1;
      item.model = item.isHj ? model.label : '';
      this.scanMap.set(r.deviceId, item);
    }
    this.publishScanList();
  }

  /** 汇总扫描表并通知上层（HandJoy 设备优先，其后按信号强度） */
  /**
   * 通知上层扫描结果。**只推送 HandJoy 设备**：原版扫描适配器仅收录判定为 HandJoy 的
   * 设备（com/handjoy/utman/common/a.java:42 `hjdevice.a.f(name)` 才 add，:51 返回该数），
   * 否则附近几十个耳机/手环会淹掉键盘，且「没有搜索到设备」永远不成立
   * （真机实测：不过滤时一次扫到 46 个设备，其中只有 1 个是 K3）。
   * 已配对但不在空口的 HJ 设备由 mergePairedDevices 并入 scanMap 后同样在这里输出。
   */
  private publishScanList(): void {
    const list: Array<HjScanItem> = [];
    this.scanMap.forEach((v: HjScanItem) => {
      if (v.isHj) {
        list.push(v);
      }
    });
    list.sort((a: HjScanItem, b: HjScanItem) => b.rssi - a.rssi);
    this.hooks.onScan(list);
  }

  /**
   * 系统已配对的 HandJoy 设备。
   * 对应原版 `hjdevice/f.java:219-225`（遍历 getBondedDevices 按蓝牙名识别）：
   * 键盘以 HID 身份被系统连接后不出现在 BLE 扫描结果里，只能从已配对列表找到它。
   * 原版另用 HID Profile 连接状态判断它是否在线（`h.java:49-53`）；这里不做该判断，
   * 已配对的一律列出，能否连上以 GATT 连接结果为准。
   * 读取失败时抛出 BusinessError，由调用方 mergePairedDevices 记录日志（不吞异常）。
   */
  static listPairedHjDevices(): Array<HjScanItem> {
    const found: Array<HjScanItem> = [];
    const paired: Array<string> = HjBleCentral.readPairedDeviceIds();
    for (let i = 0; i < paired.length; i++) {
      const id: string = paired[i];
      const name: string = HjBleCentral.readRemoteDeviceName(id);
      AppLog.info('ble', `已配对设备：${id} 名称="${name}"`);
      const model: HjModelInfo = HjDeviceName.toModel(name);
      if (model.type === -1) {
        continue;
      }
      const item: HjScanItem = new HjScanItem();
      item.deviceId = id;
      item.name = name;
      item.rssi = 0;
      item.isHj = true;
      item.model = model.label;
      found.push(item);
    }
    return found;
  }

  /** 系统已配对设备的地址列表（对应原版 `BluetoothAdapter.getBondedDevices()`） */
  private static readPairedDeviceIds(): Array<string> {
    try {
      return connection.getPairedDevices();
    } catch (e) {
      AppLog.warn('ble', `读取已配对设备列表失败：${(e as BusinessError).code}`);
      return [];
    }
  }

  /** 已配对设备的蓝牙名（对应原版 `BluetoothDevice.getName()`）；读不到时返回空串并记日志 */
  private static readRemoteDeviceName(deviceId: string): string {
    try {
      return connection.getRemoteDeviceName(deviceId);
    } catch (e) {
      AppLog.warn('ble', `读取设备名称失败 ${deviceId}：${(e as BusinessError).code}`);
      return '';
    }
  }

  private mergePairedDevices(): void {
    let paired: Array<HjScanItem> = [];
    try {
      paired = HjBleCentral.listPairedHjDevices();
    } catch (e) {
      AppLog.warn('ble', `读取已配对设备失败：${(e as BusinessError).code}`);
      return;
    }
    for (let i = 0; i < paired.length; i++) {
      const p: HjScanItem = paired[i];
      const seen: HjScanItem | undefined = this.scanMap.get(p.deviceId);
      if (seen === undefined) {
        this.scanMap.set(p.deviceId, p);
      } else {
        seen.isHj = true;
        seen.model = p.model;
        if (seen.name.length === 0) {
          seen.name = p.name;
        }
      }
    }
    this.publishScanList();
    AppLog.info('ble', `已合并已配对设备 ${paired.length} 台，当前列表 ${this.scanMap.size} 台`);
  }

  // ---------------- 连接 ----------------

  async connect(deviceId: string, name: string): Promise<void> {
    this.stopScan();
    this.cleanup(true);
    this.connSeq++;
    this.servicesReady = false;
    this.gen = HjProtoGen.UNKNOWN;
    this.decoder.reset();
    this.parser.reset();
    const model: HjModelInfo = HjDeviceName.toModel(name, SettingsStore.getDeviceTypeOverride());
    this.parser.setDeviceType(model.type);
    try {
      const gatt: ble.GattClientDevice = ble.createGattClientDevice(deviceId);
      this.gatt = gatt;
      this.connStateCb = (state: ble.BLEConnectionChangeState): void => {
        this.handleConnState(state);
      };
      this.charChangeCb = (char: ble.BLECharacteristic): void => {
        this.handleCharacteristicChange(char);
      };
      gatt.on('BLEConnectionStateChange', this.connStateCb);
      gatt.on('BLECharacteristicChange', this.charChangeCb);
      gatt.connect();
      this.emitState(`正在连接 ${name}…`);
      // 连接超时（原版 ConnectingActivity 连接阶段超时）
      this.clearConnectTimer();
      this.connectTimer = setTimeout(() => {
        this.connectTimer = -1;
        // 只有「服务已发现」才算真正就绪；单纯 STATE_CONNECTED 不足以放行——
        // 否则 getServices() 挂起时会永久停在「已连接，正在发现服务…」（复核指出的超时缺口）
        if (this.servicesReady) {
          return;
        }
        AppLog.warn('ble', this.connected ? '服务发现超时，自动放弃' : '连接超时，自动放弃');
        const wasConnected: boolean = this.connected;
        this.cleanup(true);
        this.emitError(wasConnected
          ? `已连上设备但服务发现超时（${HjBleCentral.CONNECT_TIMEOUT_MS / 1000} 秒）：` +
            '请断开后重试，或重启外设电源'
          : `连接超时（${HjBleCentral.CONNECT_TIMEOUT_MS / 1000} 秒未连上）：` +
            '请确认外设已开机、在手机附近，且没有被其他手机占用');
      }, HjBleCentral.CONNECT_TIMEOUT_MS);
    } catch (e) {
      this.cleanup(true);
      this.emitError(HjBleCentral.describeBleError(e as Object, '连接'));
    }
  }

  /** 用户主动断开 */
  disconnect(): void {
    this.cleanup(true);
    this.connected = false;
    this.hooks.onDisconnected();
  }

  /** 清理：注销监听 + close；full=false 时保留 gatt 引用（远端断开场景） */
  private cleanup(full: boolean): void {
    // 清掉全部超时定时器（连接/初始化/扫描），避免上一轮的幽灵超时打断新一轮
    this.clearAllTimers();
    this.servicesReady = false;
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt !== undefined) {
      try {
        if (this.connStateCb !== undefined) {
          gatt.off('BLEConnectionStateChange', this.connStateCb);
        }
        if (this.charChangeCb !== undefined) {
          gatt.off('BLECharacteristicChange', this.charChangeCb);
        }
      } catch (e) {
        // 忽略注销异常
      }
      if (full) {
        try {
          gatt.disconnect();
        } catch (e) {
          // 未连接时忽略
        }
        try {
          gatt.close();
        } catch (e) {
          // 已关闭时忽略
        }
        this.gatt = undefined;
      }
    }
    this.stopRssiPolling();
    this.connStateCb = undefined;
    this.charChangeCb = undefined;
    this.connected = false;
    this.dataChar = undefined;
    this.fastChar = undefined;
    this.cmdChar = undefined;
    this.v2KeyMotionChar = undefined;
    this.v2DataChar = undefined;
    this.v2ConnPrmChar = undefined;
    this.v2FwInfoChar = undefined;
    this.v2SerialChar = undefined;
    this.v2ConnTypeChar = undefined;
    this.v2PhoneTypeChar = undefined;
    this.batteryChar = undefined;
    this.decoder.reset();
  }

  private handleConnState(state: ble.BLEConnectionChangeState): void {
    const st: number = state.state;
    if (st === constant.ProfileConnectionState.STATE_CONNECTED) {
      this.connected = true;
      this.emitState('已连接，正在发现服务…');
      this.discover();
    } else if (st === constant.ProfileConnectionState.STATE_DISCONNECTED) {
      // 远端断开：释放句柄并通知上层
      this.cleanup(true);
      this.emitState('连接已断开');
      this.hooks.onDisconnected();
    } else if (st === constant.ProfileConnectionState.STATE_CONNECTING) {
      this.emitState('连接中…');
    }
  }

  private async discover(): Promise<void> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined) {
      return;
    }
    const seq: number = this.connSeq; // 代际快照：await 之后比对，过了就安静退出
    try {
      const services: Array<ble.GattService> = await gatt.getServices();
      if (seq !== this.connSeq) {
        AppLog.info('ble', '服务发现期间发生重连，丢弃旧的发现结果');
        return;
      }
      let desc: string = '';
      for (let i = 0; i < services.length; i++) {
        const svc: ble.GattService = services[i];
        desc += `${svc.serviceUuid}${svc.isPrimary ? '(P)' : ''}\n`;
        for (let j = 0; j < svc.characteristics.length; j++) {
          const ch: ble.BLECharacteristic = svc.characteristics[j];
          const uuid: string = ch.characteristicUuid.toUpperCase();
          desc += `    ${uuid}\n`;
          this.assignCharacteristic(uuid, ch);
        }
      }
      this.clearConnectTimer();
      this.servicesReady = true;
      this.hooks.onServices(desc);
      // 初始化超时（原版 25 秒）；探完逍遥模式即算初始化完成
      this.clearInitTimer();
      this.initTimer = setTimeout(() => {
        this.initTimer = -1;
        AppLog.warn('ble', '初始化超时');
        this.emitError(`设备初始化超时（${HjBleCentral.INIT_TIMEOUT_MS / 1000} 秒）：` +
          '已连接但设备未就绪，请断开后重试，或重启外设电源');
      }, HjBleCentral.INIT_TIMEOUT_MS);
      // 与原版时序对齐（z1/adi.java:41-46、60-75）：先等设备就绪，再开通知，再等一段才开始读。
      await this.delay(XyConst.CONNECT_SETTLE_MS);
      if (seq !== this.connSeq) {
        return;
      }
      await this.enableNotifications();
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(XyConst.NOTIFY_SETTLE_MS);
      if (seq !== this.connSeq) {
        return;
      }
      await this.runInitSequence();
      if (seq !== this.connSeq) {
        return;
      }
      await this.probeXiaoyao();
      if (seq !== this.connSeq) {
        return;
      }
      this.clearInitTimer();
    } catch (e) {
      this.clearConnectTimer();
      this.clearInitTimer();
      this.emitError(HjBleCentral.describeBleError(e as Object, '服务发现'));
    }
  }

  private assignCharacteristic(uuid: string, ch: ble.BLECharacteristic): void {
    if (uuid === HjUuid.V1_DATA) {
      this.dataChar = ch;
    } else if (uuid === HjUuid.V1_FAST) {
      this.fastChar = ch;
    } else if (uuid === HjUuid.V1_CMD) {
      this.cmdChar = ch;
    } else if (uuid === HjUuid.V2_KEYMOTION) {
      this.v2KeyMotionChar = ch;
    } else if (uuid === HjUuid.V2_DATA) {
      this.v2DataChar = ch;
    } else if (uuid === HjUuid.V2_CONNPRM) {
      this.v2ConnPrmChar = ch;
    } else if (uuid === HjUuid.V2_FWINFO) {
      this.v2FwInfoChar = ch;
    } else if (uuid === HjUuid.V2_SERIAL) {
      this.v2SerialChar = ch;
    } else if (uuid === HjUuid.V2_CONNTYPE) {
      this.v2ConnTypeChar = ch;
    } else if (uuid === HjUuid.V2_PHONETYPE) {
      this.v2PhoneTypeChar = ch;
    } else if (uuid === HjUuid.BATT_LEVEL) {
      this.batteryChar = ch;
    } else if (uuid === XyUuid.TRIGGER) {
      this.xyTrigger = ch;
    } else if (uuid === XyUuid.Q) {
      this.xyQ = ch;
    } else if (uuid === XyUuid.R) {
      this.xyR = ch;
    } else if (uuid === XyUuid.S) {
      this.xyS = ch;
    } else if (uuid === XyUuid.T) {
      this.xyT = ch;
    } else if (uuid === XyUuid.SPACE) {
      this.xySpaceChar = ch;
    } else if (uuid === XyUuid.RECOIL_CUR) {
      this.xyRecoilCurChar = ch;
    } else if (uuid === XyUuid.RECOIL_PARAM) {
      this.xyRecoilParamChar = ch;
    } else if (uuid === XyUuid.Z_RAW) {
      this.xyRawChar = ch;
    } else if (uuid === XyUuid.V_CFG) {
      this.xyCfgChar = ch;
    } else if (uuid === XyUuid.W_MAP2) {
      this.xyMap2Char = ch;
    }
  }

  private async enableNotifications(): Promise<void> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined) {
      return;
    }
    const targets: Array<ble.BLECharacteristic> = [];
    if (this.dataChar !== undefined) {
      targets.push(this.dataChar);
    }
    if (this.fastChar !== undefined) {
      targets.push(this.fastChar);
    }
    if (this.v2KeyMotionChar !== undefined) {
      targets.push(this.v2KeyMotionChar);
    }
    if (this.v2DataChar !== undefined) {
      targets.push(this.v2DataChar);
    }
    if (this.batteryChar !== undefined) {
      targets.push(this.batteryChar);
    }
    // 逍遥通道也要开通知：原版对回读/应答通道逐个开通知并写 CCCD（z1/ade.java:77-80），
    // 回读数据与分块应答都是设备经通知回传的。
    if (this.xyCfgChar !== undefined) {
      targets.push(this.xyCfgChar);
    }
    if (this.xyMap2Char !== undefined) {
      targets.push(this.xyMap2Char);
    }
    if (this.xyRawChar !== undefined) {
      targets.push(this.xyRawChar);
    }
    for (let i = 0; i < targets.length; i++) {
      try {
        await gatt.setCharacteristicChangeNotification(targets[i], true);
      } catch (e) {
        this.emitError(`订阅通知失败(${targets[i].characteristicUuid})`);
      }
    }
  }

  /** 按 APK 的初始化序列下发查询命令 */
  private async runInitSequence(): Promise<void> {
    const hasV2: boolean = this.v2KeyMotionChar !== undefined || this.v2DataChar !== undefined;
    const gen: HjProtoGen = hasV2 ? HjProtoGen.V2 : (this.dataChar !== undefined ? HjProtoGen.V1 : HjProtoGen.UNKNOWN);
    this.gen = gen;
    this.hooks.onConnected(gen);
    // 状态文案面向普通玩家，不出现协议代号；协议细节在「专业模式」与日志里
    this.hooks.onStateChange(gen === HjProtoGen.V2 ? '已连接' : '已连接');

    if (gen === HjProtoGen.V1) {
      // 严格对齐 z1/ade.java#a()：e()->c()->b()->a(connectType)->d()->f()
      await this.writeFrame(HjFrameBuilder.requestConnParams());
      await this.delay(120);
      await this.writeFrame(HjFrameBuilder.requireSerial());
      await this.delay(120);
      await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(0));
      await this.delay(120);
      await this.writeFrame(HjFrameBuilder.setConnectType(0));
      await this.delay(120);
      await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(2));
      await this.delay(120);
      await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(4));
      await this.delay(120);
      await this.writeFrame(HjFrameBuilder.closeMouse0());
    } else if (gen === HjProtoGen.V2) {
      // 对齐 z1/adi.java 继承的 ade.a()：FFF9 写 -> FFFC 读 -> FFF5 读 -> FFF6 写
      const prm: Uint8Array = new Uint8Array([12, 0, 12, 0, 3, 0, 100, 0]);
      await this.writeRaw(this.v2ConnPrmChar, prm);
      await this.delay(150);
      await this.readChar(this.v2SerialChar);
      await this.delay(150);
      await this.readChar(this.v2FwInfoChar);
      await this.delay(150);
      const ct: Uint8Array = new Uint8Array(16);
      ct[0] = 0;
      await this.writeRaw(this.v2ConnTypeChar, ct);
      // Kmax/Tmax V2 策略还会读一次 FFF9 与 FFF7（手机类型）
      await this.delay(150);
      await this.readChar(this.v2ConnPrmChar);
      if (this.v2PhoneTypeChar !== undefined) {
        await this.delay(100);
        await this.readChar(this.v2PhoneTypeChar);
      }
    }
    if (this.batteryChar !== undefined) {
      await this.readChar(this.batteryChar);
    }
    this.startRssiPolling();
  }

  // ---------------- 逍遥模式（映射写入外设） ----------------

  /** 是否存在逍遥模式通道（0x2102 主通道或 0x2100 原始通道） */
  xiaoyaoAvailable(): boolean {
    return this.xyCfgChar !== undefined || this.xyRawChar !== undefined;
  }

  get xiaoyaoStatus(): XyStatus {
    return this.xyStatus;
  }

  /** 写特征值并返回是否成功（带响应；超时/失败返回 false） */
  private async writeStrict(char: ble.BLECharacteristic | undefined, bytes: Uint8Array): Promise<boolean> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || char === undefined) {
      return false;
    }
    try {
      const buffer: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      const target: ble.BLECharacteristic = {
        serviceUuid: char.serviceUuid,
        characteristicUuid: char.characteristicUuid,
        characteristicValue: buffer,
        descriptors: char.descriptors
      };
      await gatt.writeCharacteristicValue(target, ble.GattWriteType.WRITE);
      return true;
    } catch (e) {
      AppLog.warn('xy', `写 ${char.characteristicUuid} 失败：${(e as BusinessError).code}`);
      return false;
    }
  }

  private async readBytes(char: ble.BLECharacteristic | undefined): Promise<Uint8Array> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || char === undefined) {
      return new Uint8Array(0);
    }
    try {
      const r: ble.BLECharacteristic = await gatt.readCharacteristicValue(char);
      return new Uint8Array(r.characteristicValue);
    } catch (e) {
      AppLog.warn('xy', `读 ${char.characteristicUuid} 失败：${(e as BusinessError).code}`);
      return new Uint8Array(0);
    }
  }

  /** 连接后探测：剩余空间 / 压枪参数 / 通道可用性 */
  async probeXiaoyao(): Promise<void> {
    this.xyStatus = new XyStatus();
    this.xyStatus.available = this.xiaoyaoAvailable();
    if (!this.xyStatus.available) {
      this.hooks.onXiaoyao(this.xyStatus);
      return;
    }
    AppLog.info('xy', `逍遥模式通道就绪：主通道=${this.xyCfgChar !== undefined} 原始通道=${this.xyRawChar !== undefined}`);
    this.xyStatus.space = await this.readXiaoyaoSpace();
    const recoil: Uint8Array = await this.readXiaoyaoRecoil();
    if (recoil.length >= 4) {
      this.xyStatus.recoilParam = HjFrameBuilder.toHex(recoil);
    }
    if (this.xyRecoilCurChar !== undefined) {
      const cur: Uint8Array = await this.readBytes(this.xyRecoilCurChar);
      if (cur.length > 0) {
        this.xyStatus.recoilCur = cur[0];
      }
    }
    this.hooks.onXiaoyao(this.xyStatus);
  }

  /**
   * 写入整份映射（对应 z1/adl.java#a(abw,boolean,long)）。
   * 返回：0 成功；-2 写入失败/超时；-3 超长；-4 无可用通道。
   */
  async writeXiaoyaoConfig(blob: Uint8Array, support: Uint8Array): Promise<number> {
    if (blob.length > XyConst.MAX_BLOB) {
      return -3;
    }
    const primary: boolean = this.xyCfgChar !== undefined;
    const chunkSize: number = primary ? XyConst.CHUNK_PRIMARY : XyConst.CHUNK_LEGACY;
    const chunks: number = Math.floor((blob.length - 1) / chunkSize) + 1;
    AppLog.info('xy', `开始写入映射：${blob.length} 字节 / ${chunks} 块 / 块大小 ${chunkSize}`);
    if (primary) {
      const head: Uint8Array = new Uint8Array(3);
      head[0] = XyConst.HEAD_FF;
      head[1] = (chunks * chunkSize) & 0xFF;
      head[2] = chunks & 0xFF;
      if (!await this.writeStrict(this.xyCfgChar, head)) {
        return -2;
      }
      for (let i = 0; i < chunks; i++) {
        const buf: Uint8Array = new Uint8Array(chunkSize + 2);
        buf[0] = XyConst.CHUNK_EF;
        buf[1] = i & 0xFF;
        const from: number = chunkSize * i;
        const to: number = Math.min(chunkSize * (i + 1), blob.length);
        for (let k = from; k < to; k++) {
          buf[2 + k - from] = blob[k];
        }
        if (!await this.writeStrict(this.xyCfgChar, buf)) {
          return -2;
        }
        await this.delay(XyConst.WRITE_GAP_MS);
      }
      // 尾包：4 字节 support（源：a(this.t, abwVar.e(), 2)）
      if (this.xyRecoilParamChar !== undefined) {
        const tail: Uint8Array = new Uint8Array(4);
        for (let i = 0; i < 4 && i < support.length; i++) {
          tail[i] = support[i];
        }
        await this.writeStrict(this.xyRecoilParamChar, tail);
      }
      AppLog.info('xy', '映射写入完成');
      return 0;
    }
    // 降级路径：逐块写到 B 列表特征值（源 adl.B）
    const targets: Array<ble.BLECharacteristic | undefined> =
      [this.xyQ, this.xyR, this.xyS, this.xyT, this.xyCfgChar, this.xyMap2Char, this.xyRawChar];
    for (let i = 0; i < chunks; i++) {
      const ch: ble.BLECharacteristic | undefined = i < targets.length ? targets[i] : undefined;
      if (ch === undefined) {
        return -4;
      }
      const from: number = chunkSize * i;
      const to: number = Math.min(chunkSize * (i + 1), blob.length);
      const buf: Uint8Array = new Uint8Array(to - from);
      for (let k = from; k < to; k++) {
        buf[k - from] = blob[k];
      }
      if (!await this.writeStrict(ch, buf)) {
        return -2;
      }
      await this.delay(100);
    }
    return 0;
  }

  /**
   * 写入宏（对应 z1/abx.java + z1/adl.java:129-166 的 `a(byte[],long,byte)`）：
   *  通道 0x2100（adl.v）；头 [0xFF, 实际长度, 块数, 宏索引]（注意：长度用**实际字节数**，不是 块数*A）；
   *  每块走同一个 `a(byte[],int)`（adl.java:240-256）：**若存在 0x2102（v3 服务）则块头为 [0xEF, 序号] 且块大小 16**，
   *  否则才是不带块头的 70 字节块。
   */
  async writeXiaoyaoMacro(bytes: Uint8Array, index: number): Promise<number> {
    if (this.xyRawChar === undefined) {
      return -4;
    }
    if (bytes.length > 250) {
      return -3;
    }
    const primary: boolean = this.xyCfgChar !== undefined;
    const chunkSize: number = primary ? XyConst.CHUNK_PRIMARY : XyConst.CHUNK_LEGACY;
    const chunks: number = Math.floor((bytes.length - 1) / chunkSize) + 1;
    const head: Uint8Array = new Uint8Array([XyConst.HEAD_FF, bytes.length & 0xFF, chunks & 0xFF, index & 0xFF]);
    if (!await this.writeStrict(this.xyRawChar, head)) {
      return -2;
    }
    for (let i = 0; i < chunks; i++) {
      const from: number = chunkSize * i;
      const to: number = Math.min(chunkSize * (i + 1), bytes.length);
      let buf: Uint8Array;
      if (primary) {
        buf = new Uint8Array(chunkSize + 2);
        buf[0] = XyConst.CHUNK_EF;
        buf[1] = i & 0xFF;
        for (let k = from; k < to; k++) {
          buf[2 + k - from] = bytes[k];
        }
      } else {
        buf = new Uint8Array(to - from);
        for (let k = from; k < to; k++) {
          buf[k - from] = bytes[k];
        }
      }
      if (!await this.writeStrict(this.xyRawChar, buf)) {
        return -2;
      }
      await this.delay(50);
    }
    return 0;
  }

  /**
   * 回读设备内映射（slot 1=A / 2=M）。
   * 与原版一致（`mvp/presenter/a.java:289-292`）：**直接读**对应特征值，不先写 `0x2001`。
   * 原版回读路径是 `abt.a(1)`/`abt.a(2)` → `adl.e(1)/e(2)`，只读 `0x2102`/`0x2103`（或降级 `0x2002`/`0x2003`）；
   * `0x2001` 全程只被 `abt.d()`→`adl.d(0)` 写过一次字节 `0`（setAutoMode 用，不是 1/2）。
   * 早期实现「先写 2001 槽位号再读」没有原版依据，真机上写 `2` 后读 `0x2103` 返回 2900099。
   * 读回不足 MIN_READ_BYTES 视为无效并返回空（原版 `abt.java:80` 以 >10 判定有效）。
   */
  async readXiaoyaoMap(slot: number): Promise<Uint8Array> {
    const empty: Uint8Array = new Uint8Array(0);
    const ch: ble.BLECharacteristic | undefined =
      slot === XyConst.SLOT_M ? (this.xyMap2Char !== undefined ? this.xyMap2Char : this.xyR)
        : (this.xyCfgChar !== undefined ? this.xyCfgChar : this.xyQ);
    const bytes: Uint8Array = await this.readBytes(ch);
    this.xyStatus.lastReadSlot = slot;
    this.xyStatus.lastReadHex = HjFrameBuilder.toHex(bytes);
    this.hooks.onXiaoyao(this.xyStatus);
    if (bytes.length < XyConst.MIN_READ_BYTES) {
      AppLog.warn('xy', `回读槽位 ${slot}：仅 ${bytes.length} 字节，不足 ${XyConst.MIN_READ_BYTES}，视为无效`);
      return empty;
    }
    AppLog.info('xy', `回读槽位 ${slot}：${bytes.length} 字节`);
    return bytes;
  }

  /** 剩余空间（0x2006，uint32 小端；源 agh） */
  async readXiaoyaoSpace(): Promise<number> {
    const b: Uint8Array = await this.readBytes(this.xySpaceChar);
    if (b.length < 4) {
      return -1;
    }
    return (b[0] & 0xFF) | ((b[1] & 0xFF) << 8) | ((b[2] & 0xFF) << 16) | ((b[3] & 0xFF) << 24);
  }

  /** 压枪参数（0x2011，4 字节；源 agc：value[0..3] 为 4 组压枪力度，各 & 0xFF） */
  async readXiaoyaoRecoil(): Promise<Uint8Array> {
    return await this.readBytes(this.xyRecoilParamChar);
  }

  /**
   * 写入压枪参数（0x2011，4 字节）。源 DeviceInfoActivity.writeConfig():
   * `((adh) a).a(new byte[]{a0, a1, a2, a3})` —— 4 组力度整包写。
   */
  async writeXiaoyaoRecoil(param: Uint8Array): Promise<number> {
    if (this.xyRecoilParamChar === undefined) {
      this.emitError('设备没有压枪参数通道（0x2011）');
      return -1;
    }
    if (param.length < 4) {
      this.emitError('压枪参数必须是 4 字节');
      return -1;
    }
    const payload: Uint8Array = new Uint8Array(4);
    for (let i = 0; i < 4; i++) {
      payload[i] = param[i] & 0xFF;
    }
    // writeStrict 内部 catch 后返回 false（不抛异常），必须检查返回值；
    // 对照同文件 writeXiaoyaoConfig 的 `if (!await this.writeStrict(...)) return -2;`
    const ok: boolean = await this.writeStrict(this.xyRecoilParamChar, payload);
    if (!ok) {
      this.emitError('写入压枪参数失败（GATT 写入未成功）');
      return -1;
    }
    return 0;
  }

  /** 读取一次 RSSI（dBm） */
  async readRssi(): Promise<number> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || !this.connected) {
      return 0;
    }
    try {
      const rssi: number = await gatt.getRssiValue();
      this.hooks.onRssi(rssi);
      return rssi;
    } catch (e) {
      AppLog.warn('ble', `读取 RSSI 失败：${(e as BusinessError).code}`);
      return 0;
    }
  }

  private startRssiPolling(): void {
    this.stopRssiPolling();
    this.rssiTimer = setInterval(() => {
      this.readRssi();
    }, 5000);
  }

  private stopRssiPolling(): void {
    if (this.rssiTimer !== -1) {
      clearInterval(this.rssiTimer);
      this.rssiTimer = -1;
    }
  }

  // ---------------- 数据接收 ----------------

  private handleCharacteristicChange(char: ble.BLECharacteristic): void {
    const uuid: string = char.characteristicUuid.toUpperCase();
    const value: Uint8Array = new Uint8Array(char.characteristicValue);
    this.hooks.onRaw(uuid, HjFrameBuilder.toHex(value));
    if (uuid === HjUuid.BATT_LEVEL) {
      this.parser.parseBattery(value);
      this.emitInfo();
      return;
    }
    if (uuid === HjUuid.V2_KEYMOTION) {
      this.dispatchEvents(this.parser.parseV2Characteristic(uuid, value, true));
      return;
    }
    if (uuid === HjUuid.V2_DATA) {
      this.dispatchEvents(this.parser.parseV2Characteristic(uuid, value, false));
      return;
    }
    if (uuid === HjUuid.V2_CONNPRM) {
      this.parser.parseV2ConnParam(value);
      this.emitInfo();
      return;
    }
    // V2 固件（0xFFF5）与序列号（0xFFFC）是裸字节，各有专用解析器（原版 agi / agg），
    // 不能送进 0x67 帧解码器——真机数据不以 0x67 开头，送进去会被当作无效帧丢弃。
    if (uuid === HjUuid.V2_FWINFO) {
      this.parser.parseV2Firmware(value);
      this.emitInfo();
      return;
    }
    if (uuid === HjUuid.V2_SERIAL) {
      this.parser.parseV2Serial(value);
      this.emitInfo();
      return;
    }
    if (uuid === HjUuid.V1_DATA || uuid === HjUuid.V1_FAST) {
      const frames: Array<HjFrame> = this.decoder.feed(value);
      for (let i = 0; i < frames.length; i++) {
        const frame: HjFrame = frames[i];
        this.hooks.onFrame(frame, `${frame.cmd.toString(16).toUpperCase()} | ${HjFrameBuilder.toHex(frame.payload)}`);
        this.dispatchEvents(this.parser.parseFrame(frame));
      }
      this.emitInfo();
      return;
    }
    const frames: Array<HjFrame> = this.decoder.feed(value);
    for (let i = 0; i < frames.length; i++) {
      this.dispatchEvents(this.parser.parseFrame(frames[i]));
    }
    this.emitInfo();
  }

  private dispatchEvents(events: Array<HjInputEvent>): void {
    for (let i = 0; i < events.length; i++) {
      this.hooks.onEvent(events[i]);
    }
  }

  private emitInfo(): void {
    this.hooks.onInfo(this.parser.info);
  }

  private emitState(text: string): void {
    this.hooks.onStateChange(text);
  }

  private emitError(msg: string): void {
    this.hooks.onError(msg);
  }

  // ---------------- 发送 ----------------

  /** 发送 V1 0x67 帧（写 0xFF04，带响应） */
  async writeFrame(bytes: Uint8Array): Promise<void> {
    const char: ble.BLECharacteristic | undefined = this.cmdChar;
    if (char === undefined) {
      this.emitError('未找到命令特征值（0xFF04），无法下发');
      return;
    }
    await this.writeRaw(char, bytes);
  }

  /**
   * 写特征值。默认 **带响应**（WRITE），对应源实现 setWriteType(2)=WRITE_TYPE_DEFAULT；
   * 仅高频数据流才使用 no-response。
   */
  async writeRaw(char: ble.BLECharacteristic | undefined, bytes: Uint8Array,
    noResponse: boolean = false): Promise<void> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || char === undefined) {
      return;
    }
    try {
      const buffer: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      const target: ble.BLECharacteristic = {
        serviceUuid: char.serviceUuid,
        characteristicUuid: char.characteristicUuid,
        characteristicValue: buffer,
        descriptors: char.descriptors
      };
      const type: ble.GattWriteType = noResponse ? ble.GattWriteType.WRITE_NO_RESPONSE : ble.GattWriteType.WRITE;
      await gatt.writeCharacteristicValue(target, type);
    } catch (e) {
      this.emitError(HjBleCentral.describeBleError(e as Object, '写入'));
    }
  }

  async readChar(char: ble.BLECharacteristic | undefined): Promise<void> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || char === undefined) {
      return;
    }
    try {
      const result: ble.BLECharacteristic = await gatt.readCharacteristicValue(char);
      this.handleCharacteristicChange(result);
    } catch (e) {
      this.emitError(`读取失败(${char.characteristicUuid})`);
    }
  }

  /** 切换连接方式（BLE / HID）：V1 走命令帧 221，V2 走 0xFFF6 16 字节写 */
  async setConnectType(type: number): Promise<void> {
    if (this.gen === HjProtoGen.V2) {
      if (this.v2ConnTypeChar === undefined) {
        this.emitError('V2 设备缺少 0xFFF6 特征值，无法切换连接方式');
        return;
      }
      const payload: Uint8Array = new Uint8Array(16);
      payload[0] = type & 0xFF;
      await this.writeRaw(this.v2ConnTypeChar, payload);
      return;
    }
    await this.writeFrame(HjFrameBuilder.setConnectType(type));
  }

  /** 请求连接参数（V2 读 0xFFF9，V1 发命令 173） */
  async requestConnParams(): Promise<void> {
    if (this.gen === HjProtoGen.V2) {
      await this.readChar(this.v2ConnPrmChar);
      return;
    }
    await this.writeFrame(HjFrameBuilder.requestConnParams());
    await this.delay(120);
  }

  /** 查询固件信息 */
  async queryFirmwareInfo(): Promise<void> {
    if (this.gen === HjProtoGen.V2) {
      await this.readChar(this.v2FwInfoChar);
      return;
    }
    await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(0));
    await this.delay(100);
    await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(2));
    await this.delay(100);
    await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(4));
  }

  /** 查询序列号 */
  async querySerial(): Promise<void> {
    if (this.gen === HjProtoGen.V2) {
      await this.readChar(this.v2SerialChar);
      return;
    }
    await this.writeFrame(HjFrameBuilder.requireSerial());
  }

  /** 写设备内 PUBG 键位槽（CMD 152；King 系用页表 a，Kmax 用页表 b） */
  async writeCjzcKeymap(slot: number, keys: Array<number>): Promise<void> {
    if (this.gen === HjProtoGen.V2) {
      this.emitError('V2 设备协议内无键位槽写入命令');
      return;
    }
    await this.writeFrame(HjFrameBuilder.cjzcWrite(slot, keys, this.parser.isCjzcKingFamily()));
  }

  /** 设置触摸板模式（仅 V1 有该命令） */
  async setPadType(type: number): Promise<void> {
    if (this.gen === HjProtoGen.V2) {
      this.emitError('V2 设备协议内无「触摸板模式」命令（0xFFF0 服务未定义），该设置不可用');
      return;
    }
    await this.writeFrame(HjFrameBuilder.setPadType(type));
  }

  /** 请求设备内 PUBG 键位槽（仅 V1 有该命令） */
  async requestKeymap(slot: number): Promise<void> {
    if (this.gen === HjProtoGen.V2) {
      this.emitError('V2 设备协议内无「键位槽」命令（0xFFF0 服务未定义），该设置不可用');
      return;
    }
    await this.writeFrame(HjFrameBuilder.requestKeymap(slot));
  }

  /** 演示模式：解码一段已知字节流并回放演示帧 */
  runDemo(): number {
    const frames: Array<HjFrame> = this.feedDemoFrames();
    for (let i = 0; i < frames.length; i++) {
      const f: HjFrame = frames[i];
      this.hooks.onFrame(f, `${f.cmd.toString(16).toUpperCase()} | ${HjFrameBuilder.toHex(f.payload)}`);
      this.dispatchEvents(this.parser.parseFrame(f));
    }
    this.hooks.onInfo(this.parser.info);
    return frames.length;
  }

  /** 演示模式：直接注入一段已知帧，便于无硬件时验证解析逻辑 */
  feedDemoFrames(): Array<HjFrame> {
    const frames: Array<HjFrame> = [];
    const samples: Array<Uint8Array> = [
      HjFrameBuilder.build(HjCmd.HW_INFO, new Uint8Array([0, 1, 7])),
      HjFrameBuilder.build(HjCmd.SERIAL,
        new Uint8Array([0x48, 0x4A, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x30, 0x41, 0x42, 0x43, 0x44])),
      HjFrameBuilder.build(HjCmd.KEYBOARD, new Uint8Array([0x02, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00])),
      HjFrameBuilder.build(HjCmd.KEYBOARD, new Uint8Array([0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])),
      HjFrameBuilder.build(HjCmd.MOUSE, new Uint8Array([0x01, 0x0A, 0x00, 0xF6, 0xFF, 0x01])),
      HjFrameBuilder.build(HjCmd.NEW_KEY, new Uint8Array([0x00, 0x00, 0x01, 0x00])),
      HjFrameBuilder.build(HjCmd.NEW_KEY, new Uint8Array([0x00, 0x00, 0x00, 0x00])),
      HjFrameBuilder.build(HjCmd.HW_INFO, new Uint8Array([2, 10]))
    ];
    for (let i = 0; i < samples.length; i++) {
      const decoded: Array<HjFrame> = this.decoder.feed(samples[i]);
      for (let j = 0; j < decoded.length; j++) {
        frames.push(decoded[j]);
      }
    }
    return frames;
  }

  private delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }
}

