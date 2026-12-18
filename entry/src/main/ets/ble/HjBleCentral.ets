/**
 * 鸿蒙 BLE 中央设备封装：负责扫描、连接、服务发现、订阅通知、下发命令。
 * 对应 Android 侧 HJDeviceConnection（hjdevice/d.java）与策略层（z1/ade.java、z1/adi.java）。
 *
 * 关键约定：
 * - 通道语义严格对齐安卓策略层（Issue #1）：
 *   V1：写通道 **0xFF02**（ade.java:38/147-149）；通知 **0xFF01 + 0xFF04**（ade.java:36-37/48-57/84-94）；
 *   V2：K3/D3 系（adh/adj，type 3/6）只订阅 **0xFFF3**（adi.java:60-64、adh.java:16-19）；
 *       Tmax/Xmax 系（adk/adn，type 4/8）只订阅 **0xFFF2**（adn.java:48-51、adk.java:5）；
 *       不订阅 0x2A19/0x20xx 及 V2 其他特征值。
 * - 命令帧用 **带响应写**（源实现 setWriteType(2)=WRITE_TYPE_DEFAULT），避免部分特征值拒绝 no-response；
 * - 所有 GATT 读/写/通知订阅经串行队列（原版 hjdevice/d.java:88/734-760 的 GATT 请求队列），
 *   每次操作 5s 超时（原版写应答 poll(5000ms)，adl.java:191/222）；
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
  /**
   * 2900011：The operation is busy. The last operation is not complete.（SDK since 20）
   * 上一次 GATT 读/写/订阅的原生请求还没结束（#50）。串行队列等待原生 settle 后应不再出现，
   * 若仍出现则短延迟重试而不是折叠成 -96。
   */
  static readonly OPERATION_BUSY: number = 2900011;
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

/** 一次 GATT 读的结果：字节 + **本次**读错误码（不依赖共享的 lastReadErrorCode，避免 await 后被下一次读改写） */
class HjReadResult {
  bytes: Uint8Array = new Uint8Array(0);
  errorCode: number = XyConst.ERR_OK;
}

/** 回调集合（用类承载空实现，避免 ArkTS 对象字面量的类型歧义） */
export class HjBleHooks {
  onScan: (items: Array<HjScanItem>) => void = () => {
  };
  onStateChange: (text: string) => void = () => {
  };
  onConnected: (gen: HjProtoGen) => void = () => {
  };
  /**
   * 连接初始化「真正完成」（runInitSequence + probeXiaoyao 全部成功，且代际仍有效）。
   * onConnected 只表示服务发现完成/协议代际确定；自动重连计数必须等到这里才能清零，
   * 否则初始化超时/ watchdog 走到 onConnectFailed 时计数被提前清零 → 超过 3 次上限仍无限重连。
   * seq = 当前连接代际（用于丢弃旧连接的迟到回调）。
   */
  onInitDone: (seq: number) => void = () => {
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
  /**
   * 连接/初始化失败（连接超时、gatt.connect 抛错、服务发现失败、初始化超时、GATT 原生操作卡死）：
   * 与普通「已连接后的单次读写错误」区分开（#55/#75②），会话层据此结束 connecting 并排程自动重连。
   * seq = 失败时（cleanup 之后）的连接代际，用于丢弃旧 attempt 的迟到回调。
   */
  onConnectFailed: (msg: string, seq: number) => void = () => {
  };
  /** 扫描自动停止后回调（hit = 本次发现的设备数；0 表示「没有搜索到设备」） */
  onScanFinished: (hit: number) => void = () => {
  };
  /**
   * 连接初始化（runInitSequence）决定下发的连接方式：入参为持久化偏好（SettingsStore），
   * 默认原样返回。HjSession 可覆盖为「当前页面需要配置模式时优先 CONFIG」，
   * 避免持久化偏好为 HID 时重连后编辑器/设备测试收不到按键（#44）。
   */
  resolveConnectType: (persisted: number) => number = (persisted: number): number => persisted;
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
  /** 单次 GATT 读/写/订阅超时（5s，对应 adl.java:191/222 的 poll(5000ms) 与 XyConst.ACK_TIMEOUT_MS） */
  static readonly GATT_TIMEOUT_MS: number = XyConst.ACK_TIMEOUT_MS;
  /**
   * GATT 超时后等原生 Promise 真正 settle 的宽限期（#50）。
   * 超时只让上层先拿到 -2；队列槽位必须等原生请求结束才放行（否则重试会撞 2900011 busy）。
   * 宽限期后仍未 settle：认为链路卡死，cleanup(true) 断开并让本次操作按失败处理，避免队列永久阻塞。
   */
  static readonly GATT_SETTLE_GRACE_MS: number = 5000;
  /** 2900011（operation busy）短延迟重试：间隔与次数（#50） */
  static readonly GATT_BUSY_RETRY_DELAY_MS: number = 200;
  static readonly GATT_BUSY_MAX_RETRIES: number = 2;
  /** V1 开通知顺序间隔：先 FF01，400ms 后开 FF04（z1/ade.java:84-94 的 postDelayed(400L)） */
  static readonly V1_NOTIFY_GAP_MS: number = 400;
  /** RSSI 轮询间隔（原版无该轮询；保持 5s，按应用可见性启停，见 setRssiPollingEnabled） */
  static readonly RSSI_POLL_MS: number = 5000;
  /** 压枪参数（0x2011）允许写入的型号 type：6→adj、3→adh（z1/d.java:293-311，均在 adh→adl 继承链） */
  private static readonly RECOIL_DEVICE_TYPES: Array<number> = [3, 6];
  /**
   * V2 里订阅 0xFFF2（而非 0xFFF3）的型号 type：4→adk、8→adn（d.java:261-266,282-289 策略选择）。
   * adn.java:48-51 的 `c(gatt)` 只对 `this.c`（g.h=0xFFF2）开通知，adk.java:5 继承 adn；
   * 其余 V2 型号（3→adh、6→adj）订阅 0xFFF3（adi.java:60-64、adh.java:16-19）。
   */
  private static readonly V2_KEYMOTION_NOTIFY_TYPES: Array<number> = [4, 8];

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
  /** V1 0xFF01 数据通知（z1/ade.java:36 `this.d`） */
  private v1DataChar: ble.BLECharacteristic | undefined = undefined;
  /** V1 0xFF02 写通道（z1/ade.java:38 `this.f`；所有 V1 命令帧写这里，:147-149） */
  private v1WriteChar: ble.BLECharacteristic | undefined = undefined;
  /** V1 0xFF04 高速通知（z1/ade.java:37 `this.e`；:90-94 单独开通知） */
  private v1SpeedChar: ble.BLECharacteristic | undefined = undefined;
  private v2KeyMotionChar: ble.BLECharacteristic | undefined = undefined;
  private v2DataChar: ble.BLECharacteristic | undefined = undefined;
  private v2ConnPrmChar: ble.BLECharacteristic | undefined = undefined;
  private v2FwInfoChar: ble.BLECharacteristic | undefined = undefined;
  private v2SerialChar: ble.BLECharacteristic | undefined = undefined;
  private v2ConnTypeChar: ble.BLECharacteristic | undefined = undefined;
  private v2PhoneTypeChar: ble.BLECharacteristic | undefined = undefined;
  private batteryChar: ble.BLECharacteristic | undefined = undefined;
  /**
   * 当前连接型号 type（广播名识别或手动覆盖；connect 时写入）。
   * 用于型号相关门禁：压枪 0x2011 仅 type∈{3,6} 可写（DeviceInfoActivity.java:577-584、d.java:293-311）。
   */
  private deviceType: number = -1;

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
  /**
   * V1 0xFF04 独立帧缓冲：原版 FF01 与 FF04 各有一个 aei 环形缓冲（ade.java:39-40 的 g/h），
   * 在 :48-57 分别喂给同一 packet.v1.d 解析器；两条通道的字节流不能混进同一个缓冲。
   */
  private cmdDecoder: HjFrameDecoder = new HjFrameDecoder();
  /** GATT 操作串行队列尾部（Promise 链，单次失败不断链） */
  private gattQueue: Promise<void> = Promise.resolve();
  /**
   * 最近一次 GATT 原生操作的 settle 信号（成功/失败都 resolve）。
   * 队列槽位放行必须等它（#50）：5s 超时只影响给上层的返回值/UI，不代表原生请求已结束。
   */
  private nativeSettled: Promise<void> = Promise.resolve();
  /**
   * cleanup 时 resolve 的「队列代际重置」信号（#54）：让旧代际里还在等 settle 的队列立即退出。
   * 每次 cleanup 会换成新的 pending Promise 给新代际用。
   */
  private queueReset: Promise<void> = new Promise<void>(() => {
  });
  private queueResetResolve: (() => void) | undefined = undefined;
  /** 最近一次成功读到的 RSSI（只在其变化时才回调上层，避免每 5s 全量快照，#65B） */
  private lastRssi: number = 0;
  /** RSSI 轮询是否允许（应用前后台可见性；HjSession.onAppBackground/onAppForeground 设置） */
  private rssiPollingEnabled: boolean = true;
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

  /**
   * 连接代际（每次 cleanup/connect 递增）：会话层据此丢弃旧 attempt 的迟到失败回调（#55）。
   */
  get connectionSeq(): number {
    return this.connSeq;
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
      AppLog.warn('ble', `读取蓝牙开关状态失败：${(e as BusinessError).code}`, e);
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
    if (code === 19) {
      // #23：GATT 19 配对失效。本机 SDK 未暴露解绑接口，只能给出系统蓝牙操作路径（不静默重连）。
      return `${action}失败：配对已失效（错误码 19）。请到 系统设置 → 蓝牙 → 找到该键盘 → 忽略/取消配对，` +
        '再回本应用重新扫描连接；如仍失败请重启外设电源';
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
      AppLog.warn('ble', '启动 BLE 扫描失败', e);
      this.emitError(HjBleCentral.describeBleError(e as Object, '扫描'));
      return false;
    }
    return true;
  }

  /**
   * 扫描过滤器。`startBLEScan(filters)` 要求过滤器非空：空数组在真机上返回 401（Invalid parameter），
   * 真机实测确认了这条限制。这里用「信号强度门限」做恒真过滤，等效于扫描全部设备，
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
        // 停止失败不阻塞（清理阶段非致命；按 #140 仍保留错误对象便于定位）
        AppLog.warn('ble', '停止 BLE 扫描失败（清理阶段，忽略）', e);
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
        // 已注销则忽略（清理阶段非致命；按 #140 仍保留错误对象便于定位）
        AppLog.warn('ble', '注销扫描监听失败（清理阶段，忽略）', e);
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
      AppLog.warn('ble', `读取已配对设备列表失败：${(e as BusinessError).code}`, e);
      return [];
    }
  }

  /** 已配对设备的蓝牙名（对应原版 `BluetoothDevice.getName()`）；读不到时返回空串并记日志 */
  private static readRemoteDeviceName(deviceId: string): string {
    try {
      return connection.getRemoteDeviceName(deviceId);
    } catch (e) {
      AppLog.warn('ble', `读取设备名称失败 ${deviceId}：${(e as BusinessError).code}`, e);
      return '';
    }
  }

  private mergePairedDevices(): void {
    let paired: Array<HjScanItem> = [];
    try {
      paired = HjBleCentral.listPairedHjDevices();
    } catch (e) {
      AppLog.warn('ble', `读取已配对设备失败：${(e as BusinessError).code}`, e);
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
    this.cmdDecoder.reset();
    this.parser.reset();
    // 每次连接用全新的设备画像（含 firmwareGit 等），避免上一位设备的旧值在 onInfo 时被重新拷贝（#5）
    this.parser.info = new HjDeviceInfo();
    const model: HjModelInfo = HjDeviceName.toModel(name, SettingsStore.getDeviceTypeOverride());
    this.deviceType = model.type;
    this.parser.setDeviceType(model.type);
    const seq: number = this.connSeq;
    try {
      const gatt: ble.GattClientDevice = ble.createGattClientDevice(deviceId);
      this.gatt = gatt;
      this.connStateCb = (state: ble.BLEConnectionChangeState): void => {
        if (seq !== this.connSeq) {
          return;
        }
        this.handleConnState(state);
      };
      this.charChangeCb = (char: ble.BLECharacteristic): void => {
        if (seq !== this.connSeq) {
          return;
        }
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
        if (seq !== this.connSeq) {
          return; // 旧连接的超时不得清理新连接
        }
        // 只有「服务已发现」才算真正就绪；单纯 STATE_CONNECTED 不足以放行——
        // 否则 getServices() 挂起时会永久停在「已连接，正在发现服务…」（复核指出的超时缺口）
        if (this.servicesReady) {
          return;
        }
        AppLog.warn('ble', this.connected ? '服务发现超时，自动放弃' : '连接超时，自动放弃');
        const wasConnected: boolean = this.connected;
        this.failConnect(wasConnected
          ? `已连上设备但服务发现超时（${HjBleCentral.CONNECT_TIMEOUT_MS / 1000} 秒）：` +
            '请断开后重试，或重启外设电源'
          : `连接超时（${HjBleCentral.CONNECT_TIMEOUT_MS / 1000} 秒未连上）：` +
            '请确认外设已开机、在手机附近，且没有被其他手机占用；' +
            '若系统提示配对失效（GATT 19），请在 系统设置 → 蓝牙 中忽略该键盘后重新连接');
      }, HjBleCentral.CONNECT_TIMEOUT_MS);
    } catch (e) {
      AppLog.warn('ble', '发起 GATT 连接失败', e);
      this.failConnect(HjBleCentral.describeBleError(e as Object, '连接'));
    }
  }

  /**
   * 统一「连接失败」出口（#55）：清理半开连接 → 报错 → 通知会话层结束 connecting 并排程自动重连。
   * 与单次 GATT 读写错误（仅 emitError）区分开（#75②）。
   */
  private failConnect(msg: string): void {
    this.cleanup(true);
    this.emitError(msg);
    this.hooks.onConnectFailed(msg, this.connSeq);
  }

  /** 用户主动断开 */
  disconnect(): void {
    this.cleanup(true);
    this.connected = false;
    this.hooks.onDisconnected();
  }

  /** 清理：注销监听 + close；full=false 时保留 gatt 引用（远端断开场景） */
  private cleanup(full: boolean): void {
    // 连接代际 +1：让仍在 await 的旧 discover/初始化续体在下一处 seq 校验处退出。
    // 断连/主动断开也走这里，否则旧续体会在新一轮或断开后继续回调 onConnected（独立验收中-2）。
    this.connSeq++;
    // 清掉全部超时定时器（连接/初始化/扫描），避免上一轮的幽灵超时打断新一轮
    this.clearAllTimers();
    this.servicesReady = false;
    // #54：丢弃旧代际的 GATT 队列并唤醒仍等在原生 settle 上的旧任务（代际已变 → 各入口返回失败）。
    // 旧队列里已排队但未执行的 job 会在代际校验处直接返回，不再碰新连接的 gatt。
    this.gattQueue = Promise.resolve();
    this.nativeSettled = Promise.resolve();
    const oldQueueReset: (() => void) | undefined = this.queueResetResolve;
    this.queueReset = new Promise<void>((resolve: () => void) => {
      this.queueResetResolve = resolve;
    });
    if (oldQueueReset !== undefined) {
      oldQueueReset();
    }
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
        // 忽略注销异常（清理阶段非致命）
        AppLog.warn('ble', '注销 GATT 连接监听失败（清理阶段，忽略）', e);
      }
      if (full) {
        try {
          gatt.disconnect();
        } catch (e) {
          // 未连接时忽略（清理阶段非致命）
          AppLog.warn('ble', '断开 GATT 连接失败（清理阶段，忽略）', e);
        }
        try {
          gatt.close();
        } catch (e) {
          // 已关闭时忽略（清理阶段非致命）
          AppLog.warn('ble', '关闭 GATT 连接失败（清理阶段，忽略）', e);
        }
        this.gatt = undefined;
      }
    }
    this.stopRssiPolling();
    this.connStateCb = undefined;
    this.charChangeCb = undefined;
    this.connected = false;
    this.v1DataChar = undefined;
    this.v1WriteChar = undefined;
    this.v1SpeedChar = undefined;
    this.v2KeyMotionChar = undefined;
    this.v2DataChar = undefined;
    this.v2ConnPrmChar = undefined;
    this.v2FwInfoChar = undefined;
    this.v2SerialChar = undefined;
    this.v2ConnTypeChar = undefined;
    this.v2PhoneTypeChar = undefined;
    this.batteryChar = undefined;
    // 逍遥模式特征值属于「当前连接」：不清会在换到不支持 0x2000 的机型时误判可用/拿旧 characteristic 操作新 gatt
    // （独立验收低-6；Android 的 adl 是每设备连接策略实例，不会残留上一台设备的通道引用）。
    this.xyTrigger = undefined;
    this.xyQ = undefined;
    this.xyR = undefined;
    this.xyS = undefined;
    this.xyT = undefined;
    this.xySpaceChar = undefined;
    this.xyRecoilCurChar = undefined;
    this.xyRecoilParamChar = undefined;
    this.xyRawChar = undefined;
    this.xyCfgChar = undefined;
    this.xyMap2Char = undefined;
    this.xyStatus = new XyStatus();
    this.deviceType = -1;
    // #75④：断线后不留旧代际/旧错误码/旧设备画像（否则 setConnectType 会按旧 gen 走进 V2 分支）
    this.gen = HjProtoGen.UNKNOWN;
    this.lastReadErrorCode = XyConst.ERR_OK;
    this.lastMapReadError = XyConst.ERR_OK;
    this.lastRssi = 0;
    this.parser.info = new HjDeviceInfo();
    this.parser.reset();
    this.decoder.reset();
    this.cmdDecoder.reset();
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
        if (seq !== this.connSeq) {
          return; // 旧连接/已清理：不得打断新连接
        }
        AppLog.warn('ble', '初始化超时');
        this.failConnect(`设备初始化超时（${HjBleCentral.INIT_TIMEOUT_MS / 1000} 秒）：` +
          '已连接但设备未就绪，已断开连接，请重试或重启外设电源');
      }, HjBleCentral.INIT_TIMEOUT_MS);
      // 与原版时序对齐（z1/adi.java:41-46、60-75）：先等设备就绪，再开通知，再等一段才开始读。
      await this.delay(XyConst.CONNECT_SETTLE_MS);
      if (seq !== this.connSeq) {
        return;
      }
      await this.enableNotifications(seq);
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(XyConst.NOTIFY_SETTLE_MS);
      if (seq !== this.connSeq) {
        return;
      }
      await this.runInitSequence(seq);
      if (seq !== this.connSeq) {
        return;
      }
      await this.probeXiaoyao(seq);
      if (seq !== this.connSeq) {
        return;
      }
      // 初始化真正完成（探测逍遥模式之后）才通知会话层：此时才允许清零自动重连计数
      this.hooks.onInitDone(seq);
      this.clearInitTimer();
    } catch (e) {
      if (seq !== this.connSeq) {
        return; // 旧代际（或已 cleanup）的失败不得清理/打断新连接
      }
      AppLog.warn('ble', `服务发现/初始化异常：${(e as BusinessError).code}`, e);
      // #54：发现失败必须清理半开连接（否则 gatt 仍占着、UI 却是未连接），并走统一失败出口（#55）
      this.failConnect(HjBleCentral.describeBleError(e as Object, '服务发现'));
    }
  }

  private assignCharacteristic(uuid: string, ch: ble.BLECharacteristic): void {
    // V1 通道语义：FF01 数据通知 / FF02 写通道 / FF04 高速通知（z1/ade.java:36-38）
    if (uuid === HjUuid.V1_DATA) {
      this.v1DataChar = ch;
    } else if (uuid === HjUuid.V1_WRITE) {
      this.v1WriteChar = ch;
    } else if (uuid === HjUuid.V1_NOTIFY_FAST) {
      this.v1SpeedChar = ch;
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

  /**
   * 订阅通知（只订阅原版真正用到的特征值，Issue #1/#11）：
   * - V2（0xFFF0 服务）按型号策略区分（不做「全通道全开」）：
   *   · K3/King1/D3/D4 系（type 3→adh、6→adj）：只订阅 0xFFF3（z1/adi.java:60-64、z1/adh.java:16-19）；
   *   · Tmax/Xmax 系（type 4→adk、8→adn）：只订阅 0xFFF2（z1/adn.java:48-51；z1/adk.java:5 继承 adn，
   *     解析器 afz 挂在 g.h=0xFFF2 上）；
   *   · 其它 V2（无法识别型号）按基础 adi 订阅 0xFFF3；
   *   原版不对 0xFFF9/0xFFF5/0xFFFC/0xFFF6/0xFFF7/0x2A19/0x2000 服务族开通知。
   * - V1（0xFF00 服务）：FF01 先开，400ms 后开 FF04（z1/ade.java:84-94,110-112）；FF02 只写不收。
   * 注：Issue 摘要里「V2 只通知 0xFFF3」对 K3/D3 成立；Tmax/Xmax V2 的 0xFFF2 订阅是 adn.java:48-51 的一手依据，
   * 若一刀切去掉会丢失 Tmax/Xmax 的键鼠/摇杆输入，故按型号区分。
   */
  private async enableNotifications(seq: number): Promise<void> {
    if (this.gatt === undefined || seq !== this.connSeq) {
      return;
    }
    if (this.v2DataChar !== undefined || this.v2KeyMotionChar !== undefined) {
      if (HjBleCentral.isKeyMotionNotifyType(this.deviceType)) {
        if (this.v2KeyMotionChar !== undefined) {
          await this.setNotify(this.v2KeyMotionChar, 'V2 0xFFF2');
          return;
        }
        // 兜底：Tmax/Xmax 正常应挂 0xFFF2；若缺失则退回 0xFFF3，避免完全没有输入通知
        AppLog.warn('ble', 'V2 0xFFF2 特征值缺失，回退订阅 0xFFF3');
      }
      if (this.v2DataChar !== undefined) {
        await this.setNotify(this.v2DataChar, 'V2 0xFFF3');
      }
      return;
    }
    if (this.v1DataChar !== undefined) {
      await this.setNotify(this.v1DataChar, 'V1 0xFF01');
      if (seq !== this.connSeq) {
        return; // 订阅期间断开/重连：不得再用（可能已属于新连接的）特征值继续订阅（#54）
      }
    }
    await this.delay(HjBleCentral.V1_NOTIFY_GAP_MS);
    if (seq !== this.connSeq) {
      return;
    }
    if (this.v1SpeedChar !== undefined) {
      await this.setNotify(this.v1SpeedChar, 'V1 0xFF04');
    }
  }

  /** 该型号的 V2 策略是否订阅 0xFFF2（type 4→adk、8→adn；adn.java:48-51、d.java:261-266,282-289） */
  private static isKeyMotionNotifyType(type: number): boolean {
    for (let i = 0; i < HjBleCentral.V2_KEYMOTION_NOTIFY_TYPES.length; i++) {
      if (type === HjBleCentral.V2_KEYMOTION_NOTIFY_TYPES[i]) {
        return true;
      }
    }
    return false;
  }

  /** 订阅单个特征值通知（串行队列 + 5s 超时；失败 emitError，不静默） */
  private async setNotify(char: ble.BLECharacteristic, label: string): Promise<boolean> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined) {
      return false;
    }
    const epoch: number = this.connSeq;
    return await this.enqueueGatt((): Promise<boolean> => {
      if (epoch !== this.connSeq) {
        return Promise.resolve(false); // 旧代际不得再订阅新连接的通道（#54）
      }
      return this.doSetNotify(gatt, char, label);
    });
  }

  private async doSetNotify(gatt: ble.GattClientDevice, char: ble.BLECharacteristic, label: string): Promise<boolean> {
    try {
      const subscribed: Promise<boolean> =
        gatt.setCharacteristicChangeNotification(char, true).then((): boolean => true);
      const ok: boolean = await this.withTimeout<boolean>(subscribed, HjBleCentral.GATT_TIMEOUT_MS, false);
      if (!ok) {
        AppLog.warn('ble', `订阅通知超时（${HjBleCentral.GATT_TIMEOUT_MS}ms）：${label}`);
        this.emitError(`订阅通知超时(${label})`);
      }
      return ok;
    } catch (e) {
      AppLog.warn('ble', `订阅通知失败 ${label}：${(e as BusinessError).code}`, e);
      this.emitError(`订阅通知失败(${label})`);
      return false;
    }
  }

  /** 按 APK 的初始化序列下发查询命令（seq = 连接代际；每个 await 后校验，#54） */
  private async runInitSequence(seq: number): Promise<void> {
    if (seq !== this.connSeq) {
      return;
    }
    const hasV2: boolean = this.v2KeyMotionChar !== undefined || this.v2DataChar !== undefined;
    const hasV1: boolean = this.v1WriteChar !== undefined || this.v1DataChar !== undefined;
    const gen: HjProtoGen = hasV2 ? HjProtoGen.V2 : (hasV1 ? HjProtoGen.V1 : HjProtoGen.UNKNOWN);
    this.gen = gen;
    this.hooks.onConnected(gen);
    if (seq !== this.connSeq) {
      return;
    }
    // 状态文案面向普通玩家，不出现协议代号；协议细节在「专业模式」与日志里
    this.hooks.onStateChange(gen === HjProtoGen.V2 ? '已连接' : '已连接');

    // 初始化写入的连接方式用持久化值（默认 CONFIG=1）：安卓 HjAppDataBean.b 默认 1（app/b.java:7），
    // 连接时 V1 写 cmd221 / V2 写 0xFFF6 均取当前值（ade.java:111、adi.java:114-119、adh.java:38）。
    // #44：先经 hooks.resolveConnectType 过一层（HjSession 在编辑器/设备测试页需要配置模式时返回 CONFIG），
    // 这样即使持久化偏好被用户设为 HID，页面重连后仍能收到按键。
    const connectType: number = this.hooks.resolveConnectType(SettingsStore.getConnectType());
    if (gen === HjProtoGen.V1) {
      AppLog.info('ble', `V1 初始化：下发持久化连接方式 ${connectType}`);
      // 严格对齐 z1/ade.java#a()：e()->c()->b()->a(connectType)->d()->f()
      await this.writeFrame(HjFrameBuilder.requestConnParams());
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(120);
      if (seq !== this.connSeq) {
        return;
      }
      await this.writeFrame(HjFrameBuilder.requireSerial());
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(120);
      if (seq !== this.connSeq) {
        return;
      }
      await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(0));
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(120);
      if (seq !== this.connSeq) {
        return;
      }
      if (await this.writeFrame(HjFrameBuilder.setConnectType(connectType))) {
        // 初始化写入成功：记录到设备画像，供快照显示（对应 Android 侧写后记录当前连接方式）
        this.parser.info.connectType = connectType & 0xFF;
        this.emitInfo();
      } else {
        AppLog.warn('ble', 'V1 初始化写 cmd221（连接方式）失败');
      }
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(120);
      if (seq !== this.connSeq) {
        return;
      }
      await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(2));
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(120);
      if (seq !== this.connSeq) {
        return;
      }
      await this.writeFrame(HjFrameBuilder.requireFirmwareInfo(4));
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(120);
      if (seq !== this.connSeq) {
        return;
      }
      await this.writeFrame(HjFrameBuilder.closeMouse0());
      if (seq !== this.connSeq) {
        return;
      }
    } else if (gen === HjProtoGen.V2) {
      AppLog.info('ble', `V2 初始化：下发持久化连接方式 ${connectType}`);
      // 对齐 z1/adi.java 继承的 ade.a()：FFF9 写 -> FFFC 读 -> FFF5 读 -> FFF6 写
      const prm: Uint8Array = new Uint8Array([12, 0, 12, 0, 3, 0, 100, 0]);
      await this.writeRaw(this.v2ConnPrmChar, prm);
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(150);
      if (seq !== this.connSeq) {
        return;
      }
      await this.readChar(this.v2SerialChar);
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(150);
      if (seq !== this.connSeq) {
        return;
      }
      await this.readChar(this.v2FwInfoChar);
      if (seq !== this.connSeq) {
        return;
      }
      await this.delay(150);
      if (seq !== this.connSeq) {
        return;
      }
      const ct: Uint8Array = new Uint8Array(16);
      ct[0] = connectType & 0xFF;
      if (await this.writeRaw(this.v2ConnTypeChar, ct)) {
        // 初始化写入成功：记录到设备画像，供快照显示（V2 0xFFF6 无回包；对应 Android d.java:513-515 在写回调记录）
        this.parser.info.connectType = connectType & 0xFF;
        this.emitInfo();
      } else {
        AppLog.warn('ble', 'V2 初始化写 0xFFF6（连接方式）失败');
      }
      if (seq !== this.connSeq) {
        return;
      }
      // Kmax/Tmax V2 策略还会读一次 FFF9 与 FFF7（手机类型）
      await this.delay(150);
      if (seq !== this.connSeq) {
        return;
      }
      await this.readChar(this.v2ConnPrmChar);
      if (seq !== this.connSeq) {
        return;
      }
      if (this.v2PhoneTypeChar !== undefined) {
        await this.delay(100);
        if (seq !== this.connSeq) {
          return;
        }
        await this.readChar(this.v2PhoneTypeChar);
        if (seq !== this.connSeq) {
          return;
        }
      }
    }
    if (this.batteryChar !== undefined) {
      await this.readChar(this.batteryChar);
      if (seq !== this.connSeq) {
        return;
      }
    }
    if (seq !== this.connSeq) {
      return;
    }
    this.startRssiPolling(seq);
  }

  // ---------------- 逍遥模式（映射写入外设） ----------------

  /** 是否存在逍遥模式通道（0x2102 主通道或 0x2100 原始通道） */
  xiaoyaoAvailable(): boolean {
    return this.xyCfgChar !== undefined || this.xyRawChar !== undefined;
  }

  get xiaoyaoStatus(): XyStatus {
    return this.xyStatus;
  }

  // ---------------- GATT 串行队列 / 超时 ----------------

  /**
   * 把所有 GATT 读/写/通知订阅排成一条串行链（Issue #10）：
   * - 任一操作失败后队列仍继续推进（不因单次失败断链，否则后续操作永久挂起）；
   * - **放行必须等原生 settle**（#50）：job 的 5s 超时只让上层先拿到 -2/UI 失败，
   *   槽位要等这次 gatt.* Promise 真正结束（成功/失败）才交给下一条，
   *   避免「超时后重试」与在途请求并发 → 2900011 operation busy → -96 打断重试链；
   * - 入队时快照连接代际：cleanup/重连后（代际已变）job 立即返回失败，不再碰旧 gatt（#54）。
   * - 对应原版 hjdevice/d.java:88/734-760 的 GATT 请求队列（只在 GATT 回调里出队）。
   */
  private enqueueGatt<T>(job: () => Promise<T>): Promise<T> {
    const epoch: number = this.connSeq;
    const logical: Promise<T> = this.gattQueue.then((): Promise<T> => job());
    const tail: Promise<void> = logical.then((): Promise<void> => this.waitGattSettled(epoch),
      (): Promise<void> => this.waitGattSettled(epoch));
    this.gattQueue = tail.then((): void => {
    }, (): void => {
    });
    return logical;
  }

  /**
   * 等本次 GATT 原生 Promise 真正 settle（成功/失败都算）：
   * - 原生 settle → 立即放行（nativeSettled 由 withTimeout 记录）；
   * - cleanup/重连 → queueReset 被 resolve，立即放行（旧 job 的代际校验会直接返回失败，#54）；
   * - 超过宽限期仍未 settle → 认为链路卡死：cleanup(true)+emitError+onConnectFailed（#54/#55），
   *   然后按失败放行，避免队列永久阻塞。
   */
  private waitGattSettled(epoch: number): Promise<void> {
    if (epoch !== this.connSeq) {
      return Promise.resolve();
    }
    const settled: Promise<void> = this.nativeSettled;
    const queueReset: Promise<void> = this.queueReset;
    return new Promise<void>((resolve: () => void) => {
      let done: boolean = false;
      let watchdog: number = -1;
      const finish = (): void => {
        if (done) {
          return;
        }
        done = true;
        if (watchdog !== -1) {
          clearTimeout(watchdog);
          watchdog = -1;
        }
        resolve();
      };
      watchdog = setTimeout((): void => {
        watchdog = -1;
        if (!done && epoch === this.connSeq) {
          const msg: string = 'GATT 操作超时后设备无响应，已断开连接，请检查设备后重试';
          AppLog.warn('ble', `GATT 原生操作超时后 ${HjBleCentral.GATT_SETTLE_GRACE_MS}ms 仍未结束，断开连接并让本次失败`);
          this.cleanup(true);
          this.emitError(msg);
          this.hooks.onConnectFailed(msg, this.connSeq);
        }
        finish();
      }, HjBleCentral.GATT_SETTLE_GRACE_MS);
      settled.then((): void => {
        finish();
      }, (): void => {
        finish();
      });
      queueReset.then((): void => {
        finish();
      });
    });
  }

  /**
   * 给单次 GATT 操作加超时（Promise.race + finally 清理定时器；超时返回 fallback）。
   * #50：超时只影响给上层的返回值；底层 work 的 settle 信号写入 nativeSettled，
   * 队列槽位由 waitGattSettled 等它真正结束才放行（不再「超时即放行」）。
   * work 若在超时后才 reject：Promise.race 已挂载拒绝处理，不会产生未处理的拒绝。
   */
  private async withTimeout<T>(work: Promise<T>, timeoutMs: number, fallback: T): Promise<T> {
    this.nativeSettled = work.then((): void => {
    }, (): void => {
    });
    let timer: number = -1;
    const timeout: Promise<T> = new Promise<T>((resolve: (value: T) => void) => {
      timer = setTimeout((): void => {
        timer = -1;
        resolve(fallback);
      }, timeoutMs);
    });
    try {
      return await Promise.race<T>([work, timeout]);
    } finally {
      if (timer !== -1) {
        clearTimeout(timer);
        timer = -1;
      }
    }
  }

  /**
   * 写特征值（带响应）并返回结果码：0 成功 / -2 超时 / -4 无通道 /
   * 其它失败 = BusinessError.code 原值（如 2900099；2900011 已先短延迟重试，仍失败才返回原值），
   * 缺 code/0 → -96（#50 不再一律折叠成 -96）。
   * 对应 adl.java:142-163/182-205 每块写后等待写响应 poll(5000ms)，超时返回 -2。
   */
  private async writeStrict(char: ble.BLECharacteristic | undefined, bytes: Uint8Array): Promise<number> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || char === undefined) {
      return XyConst.ERR_NO_CHANNEL;
    }
    const epoch: number = this.connSeq;
    return await this.enqueueGatt((): Promise<number> => {
      if (epoch !== this.connSeq) {
        return Promise.resolve(XyConst.ERR_NO_CHANNEL);
      }
      return this.doWriteStrict(gatt, char, bytes);
    });
  }

  private async doWriteStrict(gatt: ble.GattClientDevice, char: ble.BLECharacteristic,
    bytes: Uint8Array): Promise<number> {
    const buffer: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
    const target: ble.BLECharacteristic = {
      serviceUuid: char.serviceUuid,
      characteristicUuid: char.characteristicUuid,
      characteristicValue: buffer,
      descriptors: char.descriptors
    };
    for (let attempt = 0; attempt <= HjBleCentral.GATT_BUSY_MAX_RETRIES; attempt++) {
      try {
        const written: Promise<number> =
          gatt.writeCharacteristicValue(target, ble.GattWriteType.WRITE).then((): number => XyConst.ERR_OK);
        const rc: number = await this.withTimeout<number>(written, HjBleCentral.GATT_TIMEOUT_MS, XyConst.ERR_TIMEOUT);
        if (rc === XyConst.ERR_TIMEOUT) {
          AppLog.warn('xy', `写 ${char.characteristicUuid} 超时（${HjBleCentral.GATT_TIMEOUT_MS}ms）；` +
            '队列会等原生请求结束再放行，重试不会与其并发');
        }
        return rc;
      } catch (e) {
        // #50：保留 BusinessError.code 原值（不再一律 -96）；2900011=operation busy → 短延迟重试
        const code: number = HjBleCentral.errorCodeOf(e);
        if (code === HjBleError.OPERATION_BUSY && attempt < HjBleCentral.GATT_BUSY_MAX_RETRIES) {
          AppLog.warn('xy', `写 ${char.characteristicUuid} 忙（${code}），` +
            `${HjBleCentral.GATT_BUSY_RETRY_DELAY_MS}ms 后重试（第 ${attempt + 1} 次）`);
          await this.delay(HjBleCentral.GATT_BUSY_RETRY_DELAY_MS);
          continue;
        }
        AppLog.warn('xy', `写 ${char.characteristicUuid} 异常：${code}`, e);
        return code;
      }
    }
    return XyConst.ERR_EXCEPTION;
  }

  /** 读特征值（串行队列 + 5s 超时；失败/超时返回空数组，调用方按原语义判定） */
  private async readBytes(char: ble.BLECharacteristic | undefined): Promise<Uint8Array> {
    const res: HjReadResult = await this.readBytesEx(char);
    return res.bytes;
  }

  /**
   * 同 readBytes，但把**本次**读的错误码随结果返回（低危 L1）：
   * await 之后调用方不再读共享的 lastReadErrorCode —— 队列里下一次读可能已经先一步改写它。
   */
  private async readBytesEx(char: ble.BLECharacteristic | undefined): Promise<HjReadResult> {
    const out: HjReadResult = new HjReadResult();
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || char === undefined) {
      // #53/#75④：早退也必须给错误码，否则会沿用上一次的 -2/-96（或 0 被误当成功空）
      this.lastReadErrorCode = XyConst.ERR_NO_CHANNEL;
      out.errorCode = XyConst.ERR_NO_CHANNEL;
      return out;
    }
    const epoch: number = this.connSeq;
    return await this.enqueueGatt((): Promise<HjReadResult> => {
      if (epoch !== this.connSeq) {
        this.lastReadErrorCode = XyConst.ERR_NO_CHANNEL;
        const stale: HjReadResult = new HjReadResult();
        stale.errorCode = XyConst.ERR_NO_CHANNEL;
        return Promise.resolve(stale);
      }
      return this.doReadBytes(gatt, char);
    });
  }

  private async doReadBytes(gatt: ble.GattClientDevice, char: ble.BLECharacteristic): Promise<HjReadResult> {
    const out: HjReadResult = new HjReadResult();
    try {
      const r: ble.BLECharacteristic | undefined = await this.withTimeout<ble.BLECharacteristic | undefined>(
        gatt.readCharacteristicValue(char), HjBleCentral.GATT_TIMEOUT_MS, undefined);
      if (r === undefined) {
        this.lastReadErrorCode = XyConst.ERR_TIMEOUT;
        out.errorCode = XyConst.ERR_TIMEOUT;
        AppLog.warn('xy', `读 ${char.characteristicUuid} 超时（${HjBleCentral.GATT_TIMEOUT_MS}ms）`);
        return out;
      }
      this.lastReadErrorCode = XyConst.ERR_OK;
      out.errorCode = XyConst.ERR_OK;
      out.bytes = new Uint8Array(r.characteristicValue);
      return out;
    } catch (e) {
      // #53：保留真实 BusinessError.code（如 2900099/2900011），不折叠成 -96
      const code: number = HjBleCentral.errorCodeOf(e);
      this.lastReadErrorCode = code;
      out.errorCode = code;
      AppLog.warn('xy', `读 ${char.characteristicUuid} 失败：${code}`, e);
      return out;
    }
  }

  /**
   * 取 BusinessError.code 原值（缺失/0 → -96）：保留真实错误码（如 2900099/2900011），
   * 不再折叠成 -96（#50/#53/#75④）。本层既有码域（0/-1..-4/-96..-99）保持不变。
   */
  private static errorCodeOf(e: Object): number {
    const err: BusinessError = e as BusinessError;
    const code: number | undefined = err.code;
    if (code === undefined || code === 0) {
      return XyConst.ERR_EXCEPTION;
    }
    return code;
  }

  /**
   * 最近一次 GATT 读的错误码（约定，#53）：
   * 0 = 读成功（可能读到 0 字节，空是合法结果）；-2 = 超时；-4 = 无通道；
   * 其它 = BusinessError.code 原值（2900xxx 正数，不折叠）。由 readBytes 设置。
   */
  private lastReadErrorCode: number = 0;

  getLastReadError(): number {
    return this.lastReadErrorCode;
  }

  /**
   * 最近一次回读映射的错误码（约定，#53）：
   * 0 = 读成功（含 0..10 字节空数据，对应 abt.java:80 的 ≤10 视作无数据）；
   * 非 0 = 读失败，值为 GATT 读错误码（-2/-4 或 BusinessError.code 原值）。
   */
  private lastMapReadError: number = 0;

  getLastMapReadError(): number {
    return this.lastMapReadError;
  }

  /** 连接后探测：剩余空间 / 压枪参数 / 通道可用性（seq = 连接代际，await 后校验，#54） */
  async probeXiaoyao(seq?: number): Promise<void> {
    const epoch: number = seq === undefined ? this.connSeq : seq;
    if (epoch !== this.connSeq) {
      return;
    }
    this.xyStatus = new XyStatus();
    this.xyStatus.available = this.xiaoyaoAvailable();
    if (!this.xyStatus.available) {
      this.hooks.onXiaoyao(this.xyStatus);
      return;
    }
    AppLog.info('xy', `逍遥模式通道就绪：主通道=${this.xyCfgChar !== undefined} 原始通道=${this.xyRawChar !== undefined}`);
    this.xyStatus.space = await this.readXiaoyaoSpace();
    if (epoch !== this.connSeq) {
      return;
    }
    const recoil: Uint8Array = await this.readXiaoyaoRecoil();
    if (epoch !== this.connSeq) {
      return;
    }
    if (recoil.length >= 4) {
      this.xyStatus.recoilParam = HjFrameBuilder.toHex(recoil);
    }
    if (this.xyRecoilCurChar !== undefined) {
      const cur: Uint8Array = await this.readBytes(this.xyRecoilCurChar);
      if (epoch !== this.connSeq) {
        return;
      }
      if (cur.length > 0) {
        this.xyStatus.recoilCur = cur[0];
      }
    }
    if (epoch !== this.connSeq) {
      return;
    }
    this.hooks.onXiaoyao(this.xyStatus);
  }

  /**
   * 写入整份映射（对应 z1/adl.java#a(abw,boolean,long) 与 z1/abt.java#a(abw)）。
   * 返回 XyConst 结果码：0 成功；-2 超时；-3 超长；-4 无可用通道；-97 非 adl 策略/无写入通道；
   * GATT 异常保留 BusinessError.code 原值（如 2900099），缺 code/0 才回落 -96（#50/#53）。
   * 说明：本层没有游戏包名，原版 -98（包名为空）不适用、不会返回；-99 由参数校验产生。
   */
  async writeXiaoyaoConfig(blob: Uint8Array, support: Uint8Array): Promise<number> {
    if (blob.length === 0) {
      return XyConst.ERR_PARAM_NULL;
    }
    if (blob.length > XyConst.MAX_BLOB) {
      return XyConst.ERR_TOO_LONG;
    }
    if (!this.xiaoyaoAvailable()) {
      // 原版 abt.a(abw) 在 b()==null（非 adl 策略/机型不支持）时返回 -97（abt.java:114）；
      // 本层没有策略对象，以「0x2102 主通道与 0x2100 宏通道都不存在」作为等价判定。
      return XyConst.ERR_NOT_ADL;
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
      const headRc: number = await this.writeStrict(this.xyCfgChar, head);
      if (headRc !== XyConst.ERR_OK) {
        return headRc;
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
        const rc: number = await this.writeStrict(this.xyCfgChar, buf);
        if (rc !== XyConst.ERR_OK) {
          return rc;
        }
        await this.delay(XyConst.WRITE_GAP_MS);
      }
      // 尾包：4 字节 support（源：a(this.t, abwVar.e(), 2)，adl.java:206-209）
      // 原版不检查尾包写入结果，这里仅记录日志
      if (this.xyRecoilParamChar !== undefined) {
        const tail: Uint8Array = new Uint8Array(4);
        for (let i = 0; i < 4 && i < support.length; i++) {
          tail[i] = support[i];
        }
        const tailRc: number = await this.writeStrict(this.xyRecoilParamChar, tail);
        if (tailRc !== XyConst.ERR_OK) {
          AppLog.warn('xy', `写尾包 0x2011 失败：${XyConst.describeError(tailRc)}`);
        }
      }
      AppLog.info('xy', '映射写入完成');
      return XyConst.ERR_OK;
    }
    // 降级路径：逐块写到 B 列表特征值（源 adl.B：adl.java:76-83/215-238）
    const targets: Array<ble.BLECharacteristic | undefined> =
      [this.xyQ, this.xyR, this.xyS, this.xyT, this.xyCfgChar, this.xyMap2Char, this.xyRawChar];
    for (let i = 0; i < chunks; i++) {
      const ch: ble.BLECharacteristic | undefined = i < targets.length ? targets[i] : undefined;
      if (ch === undefined) {
        return XyConst.ERR_NO_CHANNEL;
      }
      const from: number = chunkSize * i;
      const to: number = Math.min(chunkSize * (i + 1), blob.length);
      const buf: Uint8Array = new Uint8Array(to - from);
      for (let k = from; k < to; k++) {
        buf[k - from] = blob[k];
      }
      const rc: number = await this.writeStrict(ch, buf);
      if (rc !== XyConst.ERR_OK) {
        return rc;
      }
      await this.delay(XyConst.WRITE_GAP_LEGACY_MS);
    }
    return XyConst.ERR_OK;
  }

  /**
   * 写入宏（对应 z1/abx.java + z1/adl.java:129-166 的 `a(byte[],long,byte)`）：
   *  通道 0x2100（adl.v）；头 [0xFF, 实际长度, 块数, 宏索引]（注意：长度用**实际字节数**，不是 块数*A）；
   *  每块走同一个 `a(byte[],int)`（adl.java:240-256）：**若存在 0x2102（v3 服务）则块头为 [0xEF, 序号] 且块大小 16**，
   *  否则才是不带块头的 70 字节块。
   */
  async writeXiaoyaoMacro(bytes: Uint8Array, index: number): Promise<number> {
    // 原版 abx.a(aby)：无 adl 策略返回 -97（abx.java:32），adl.v(0x2100)==null 返回 -4（adl.java:131-132）
    if (!this.xiaoyaoAvailable()) {
      return XyConst.ERR_NOT_ADL;
    }
    if (this.xyRawChar === undefined) {
      return XyConst.ERR_NO_CHANNEL;
    }
    if (bytes.length > XyConst.MAX_MACRO) {
      return XyConst.ERR_TOO_LONG;
    }
    const primary: boolean = this.xyCfgChar !== undefined;
    const chunkSize: number = primary ? XyConst.CHUNK_PRIMARY : XyConst.CHUNK_LEGACY;
    const chunks: number = Math.floor((bytes.length - 1) / chunkSize) + 1;
    const head: Uint8Array = new Uint8Array([XyConst.HEAD_FF, bytes.length & 0xFF, chunks & 0xFF, index & 0xFF]);
    const headRc: number = await this.writeStrict(this.xyRawChar, head);
    if (headRc !== XyConst.ERR_OK) {
      return headRc;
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
      const rc: number = await this.writeStrict(this.xyRawChar, buf);
      if (rc !== XyConst.ERR_OK) {
        return rc;
      }
      await this.delay(XyConst.WRITE_GAP_MS);
    }
    return XyConst.ERR_OK;
  }

  /**
   * 回读设备内映射（slot 1=A / 2=M）。
   * 与原版一致（`mvp/presenter/a.java:289-292`）：**直接读**对应特征值，不先写 `0x2001`。
   * 原版回读路径是 `abt.a(1)`/`abt.a(2)` → `adl.e(1)/e(2)`，只读 `0x2102`/`0x2103`（或降级 `0x2002`/`0x2003`）；
   * `0x2001` 全程只被 `abt.d()`→`adl.d(0)` 写过一次字节 `0`（setAutoMode 用，不是 1/2）。
   * 早期实现「先写 2001 槽位号再读」没有原版依据，真机上写 `2` 后读 `0x2103` 返回 2900099。
   * 读回不足 MIN_READ_BYTES 返回空数组（原版 `abt.java:80` 以 >10 判定有效）。#53：
   * 若 GATT 读本身成功（lastReadErrorCode==0），0..10 字节按「空间为空/无数据」的**成功**态处理
   * （lastMapReadError=0）；只有读失败才置真实错误码（-2/-4/2900xxx）。
   */
  async readXiaoyaoMap(slot: number): Promise<Uint8Array> {
    const empty: Uint8Array = new Uint8Array(0);
    const ch: ble.BLECharacteristic | undefined =
      slot === XyConst.SLOT_M ? (this.xyMap2Char !== undefined ? this.xyMap2Char : this.xyR)
        : (this.xyCfgChar !== undefined ? this.xyCfgChar : this.xyQ);
    const epoch: number = this.connSeq;
    const res: HjReadResult = await this.readBytesEx(ch);
    if (epoch !== this.connSeq) {
      // L1：读在途时发生 cleanup/重连 → 结果属于旧代际。绝不写新连接的 xyStatus / 触发 onXiaoyao；
      // 让旧调用方看到错误码（而不是把迟到空结果当成「空间为空」）。
      this.lastMapReadError = res.errorCode !== XyConst.ERR_OK ? res.errorCode : XyConst.ERR_NO_CHANNEL;
      AppLog.info('xy', `回读槽位 ${slot} 的结果已过期（连接代际变化），丢弃`);
      return empty;
    }
    const bytes: Uint8Array = res.bytes;
    this.xyStatus.lastReadSlot = slot;
    this.xyStatus.lastReadHex = HjFrameBuilder.toHex(bytes);
    this.hooks.onXiaoyao(this.xyStatus);
    if (bytes.length < XyConst.MIN_READ_BYTES) {
      // #53（对齐 abt.java:80 的 length<=10 视作无数据）：
      // - GATT 读失败（lastReadErrorCode != 0）→ lastMapReadError = 真实错误码（-2/-4/2900xxx）
      // - GATT 读成功但 0..10 字节 → 视为「空间为空/无数据」的**成功**态：lastMapReadError = 0，返回空
      const readCode: number = res.errorCode;
      this.lastMapReadError = readCode;
      if (readCode === XyConst.ERR_OK) {
        AppLog.info('xy', `回读槽位 ${slot}：读取成功但仅 ${bytes.length} 字节（≤` +
          `${XyConst.MIN_READ_BYTES - 1}，视为空）`);
      } else {
        AppLog.warn('xy', `回读槽位 ${slot} 读取失败（错误码 ${readCode}，${bytes.length} 字节）`);
      }
      return empty;
    }
    this.lastMapReadError = XyConst.ERR_OK;
    AppLog.info('xy', `回读槽位 ${slot}：${bytes.length} 字节`);
    return bytes;
  }

  /**
   * 剩余空间（0x2006）。依据 z1/agh.java:15：
   * `bluetoothGattCharacteristic.getIntValue(34, 0)` —— 类型 34 = Android BluetoothGattCharacteristic.FORMAT_SINT16，
   * 即 **2 字节有符号小端**（不是 uint32）；不足 2 字节返回 -1（XyConst.SPACE_UNKNOWN）。
   */
  async readXiaoyaoSpace(): Promise<number> {
    const b: Uint8Array = await this.readBytes(this.xySpaceChar);
    if (b.length < 2) {
      return XyConst.SPACE_UNKNOWN;
    }
    // Java agh.a() 用 getIntValue(FORMAT_UINT16, 0) 读无符号 16 位（SpaceLengthReader），不做 SINT16 符号扩展。
    return (b[0] & 0xFF) | ((b[1] & 0xFF) << 8);
  }

  /** 压枪参数（0x2011，4 字节；源 agc：value[0..3] 为 4 组压枪力度，各 & 0xFF） */
  async readXiaoyaoRecoil(): Promise<Uint8Array> {
    return await this.readBytes(this.xyRecoilParamChar);
  }

  /**
   * 写入压枪参数（0x2011，4 字节）。源 DeviceInfoActivity.writeConfig()（DeviceInfoActivity.java:571-584）：
   * `((adh) a).a(new byte[]{a0, a1, a2, a3})` —— 4 组力度整包写；**仅当策略是 adh 才写**。
   * d.java:293-311：type 6 → adj、type 3 → adh，均继承 adh→adl；其它 V2 策略（adk/adn，type 4/8）不继承 adh，
   * 原版 DeviceInfoActivity 会隐藏压枪区块、不写 0x2011。因此门禁 = 当前代际 V2 且型号 type∈{3,6}。
   * 不满足时保护性拒绝（按任务约定返回 -1 并 emitError 说明原因）。
   */
  async writeXiaoyaoRecoil(param: Uint8Array): Promise<number> {
    if (!this.recoilWriteSupported()) {
      const reason: string = this.gen !== HjProtoGen.V2
        ? '压枪配置仅支持 V2 协议设备，当前设备不支持写入 0x2011'
        : `当前型号（type ${this.deviceType}）不支持压枪配置写入（仅 V2 的 K3/King1、Kmax/D3/D4 系支持）`;
      this.emitError(reason);
      // 任务约定：门禁拒绝沿用 -1；真实原因由 emitError 承担（不要按 describeError(-1) 解读为空间不足）
      return XyConst.ERR_NO_SPACE;
    }
    if (this.xyRecoilParamChar === undefined) {
      this.emitError('设备没有压枪参数通道（0x2011）');
      return XyConst.ERR_NO_CHANNEL;
    }
    if (param.length < 4) {
      this.emitError('压枪参数必须是 4 字节');
      return XyConst.ERR_PARAM_NULL;
    }
    const payload: Uint8Array = new Uint8Array(4);
    for (let i = 0; i < 4; i++) {
      payload[i] = param[i] & 0xFF;
    }
    const rc: number = await this.writeStrict(this.xyRecoilParamChar, payload);
    if (rc !== XyConst.ERR_OK) {
      this.emitError(`写入压枪参数失败：${XyConst.describeError(rc)}`);
      return rc;
    }
    return XyConst.ERR_OK;
  }

  /** 压枪写入门禁：V2 且型号 type∈{3,6}（DeviceInfoActivity.java:571-584、d.java:293-311） */
  private recoilWriteSupported(): boolean {
    if (this.gen !== HjProtoGen.V2) {
      return false;
    }
    for (let i = 0; i < HjBleCentral.RECOIL_DEVICE_TYPES.length; i++) {
      if (this.deviceType === HjBleCentral.RECOIL_DEVICE_TYPES[i]) {
        return true;
      }
    }
    return false;
  }

  /** 读取一次 RSSI（dBm；入串行队列 + 5s 超时，失败返回 0 表示未知） */
  async readRssi(): Promise<number> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || !this.connected) {
      return 0;
    }
    const epoch: number = this.connSeq;
    return await this.enqueueGatt((): Promise<number> => {
      if (epoch !== this.connSeq) {
        return Promise.resolve(0);
      }
      return this.doReadRssi(gatt);
    });
  }

  private async doReadRssi(gatt: ble.GattClientDevice): Promise<number> {
    try {
      const rssi: number = await this.withTimeout<number>(gatt.getRssiValue(), HjBleCentral.GATT_TIMEOUT_MS, 0);
      if (rssi === 0) {
        return 0;
      }
      // #65B：只有值变化才回调 → HjSession 不会每 5s 重建/广播整份 ConnSnapshot
      if (rssi !== this.lastRssi) {
        this.lastRssi = rssi;
        this.hooks.onRssi(rssi);
      }
      return rssi;
    } catch (e) {
      AppLog.warn('ble', `读取 RSSI 失败：${(e as BusinessError).code}`, e);
      return 0;
    }
  }

  /**
   * 启动 RSSI 轮询（#54）：必须「已连接 + 连接代际匹配 + 应用可见」，
   * 否则旧初始化续体/断线后不得再 setInterval（否则每 5s 空转读 RSSI）。
   */
  private startRssiPolling(seq: number): void {
    this.stopRssiPolling();
    if (!this.rssiPollingEnabled || !this.connected || seq !== this.connSeq) {
      return;
    }
    this.rssiTimer = setInterval((): void => {
      if (seq !== this.connSeq || !this.connected) {
        this.stopRssiPolling();
        return;
      }
      this.readRssi();
    }, HjBleCentral.RSSI_POLL_MS);
  }

  private stopRssiPolling(): void {
    if (this.rssiTimer !== -1) {
      clearInterval(this.rssiTimer);
      this.rssiTimer = -1;
    }
  }

  /**
   * 按应用可见性启停 RSSI 轮询（原版无该轮询；保持 5s 间隔，仅应用在前台且已连接时才轮询）。
   * 取舍：Navigation 根页 Index 被 NavDestination 覆盖时不会触发 aboutToDisappear，无法可靠按「页面」判定可见性，
   * 因此用应用前后台近似（HjSession.onAppBackground/onAppForeground 调用）。后台停止避免多余 GATT 读与耗电；
   * 回前台时若已连接立即恢复。
   */
  setRssiPollingEnabled(enabled: boolean): void {
    this.rssiPollingEnabled = enabled;
    if (!enabled) {
      this.stopRssiPolling();
      return;
    }
    if (this.connected && this.rssiTimer === -1) {
      this.startRssiPolling(this.connSeq);
    }
  }

  // ---------------- 数据接收 ----------------

  private handleCharacteristicChange(char: ble.BLECharacteristic): void {
    const uuid: string = char.characteristicUuid.toUpperCase();
    const value: Uint8Array = new Uint8Array(char.characteristicValue);
    // #116：onRaw 在全仓唯一的消费者是 HjSession 的 `AppLog.debug('gatt', ...)`，而 AppLog.debug
    // 非 verbose（非专业模式）时直接丢弃整条日志——之前每帧都无条件构造 hex 字符串，普通模式下
    // 100% 浪费。这里提前判断 isVerbose()，非专业模式跳过 toHex，只传空串（回调签名不变）。
    this.hooks.onRaw(uuid, AppLog.isVerbose() ? HjFrameBuilder.toHex(value) : '');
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
    if (uuid === HjUuid.V1_DATA) {
      // 0xFF01 数据通知（ade.java:36/48-50），独立缓冲 decoder
      this.handleV1Frames(this.decoder, value);
      return;
    }
    if (uuid === HjUuid.V1_NOTIFY_FAST) {
      // 0xFF04 高速通知（ade.java:37/51-57），独立缓冲 cmdDecoder（原版 FF01/FF04 各一个 aei）
      this.handleV1Frames(this.cmdDecoder, value);
      return;
    }
    if (uuid === HjUuid.V1_WRITE) {
      // 0xFF02 只写不收（原版不订阅，ade.java:38/147-149）；设备若误发通知直接忽略
      return;
    }
    // 逍遥模式 0x2100/0x2102/0x2103 是读写通道，原版不订阅它们的通知（adu/adl 只用 onCharacteristicWrite）；
    // 若设备主动推送，字节流也不是 V1 0x67 帧，绝不能喂给 decoder（Issue #40）
    if (uuid === XyUuid.Z_RAW || uuid === XyUuid.V_CFG || uuid === XyUuid.W_MAP2) {
      return;
    }
    const frames: Array<HjFrame> = this.decoder.feed(value);
    for (let i = 0; i < frames.length; i++) {
      this.dispatchEvents(this.parser.parseFrame(frames[i]));
    }
    this.emitInfo();
  }

  /** V1 帧解码：FF01 与 FF04 各自两个独立缓冲喂给同一解析器（ade.java:39-57 的 g/h 与 packet.v1.d） */
  private handleV1Frames(source: HjFrameDecoder, value: Uint8Array): void {
    const frames: Array<HjFrame> = source.feed(value);
    for (let i = 0; i < frames.length; i++) {
      const frame: HjFrame = frames[i];
      this.hooks.onFrame(frame, `${frame.cmd.toString(16).toUpperCase()} | ${HjFrameBuilder.toHex(frame.payload)}`);
      this.dispatchEvents(this.parser.parseFrame(frame));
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

  /** 发送 V1 0x67 帧（写 0xFF02，带响应；z1/ade.java:38/147-149）。返回是否写入成功 */
  async writeFrame(bytes: Uint8Array): Promise<boolean> {
    if (!this.connected || this.gatt === undefined) {
      this.emitError('设备未连接，无法下发命令');
      return false;
    }
    const char: ble.BLECharacteristic | undefined = this.v1WriteChar;
    if (char === undefined) {
      this.emitError('未找到 V1 写特征值（0xFF02），无法下发');
      return false;
    }
    return await this.writeRaw(char, bytes);
  }

  /**
   * 写特征值（串行队列 + 5s 超时）。默认 **带响应**（WRITE），对应源实现 setWriteType(2)=WRITE_TYPE_DEFAULT；
   * 仅高频数据流才使用 no-response。返回是否写入成功。
   */
  async writeRaw(char: ble.BLECharacteristic | undefined, bytes: Uint8Array,
    noResponse: boolean = false): Promise<boolean> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || char === undefined) {
      return false;
    }
    const epoch: number = this.connSeq;
    return await this.enqueueGatt((): Promise<boolean> => {
      if (epoch !== this.connSeq) {
        return Promise.resolve(false); // 旧代际不得写新连接的通道（#54）
      }
      return this.doWriteRaw(gatt, char, bytes, noResponse);
    });
  }

  private async doWriteRaw(gatt: ble.GattClientDevice, char: ble.BLECharacteristic, bytes: Uint8Array,
    noResponse: boolean): Promise<boolean> {
    try {
      const buffer: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      const target: ble.BLECharacteristic = {
        serviceUuid: char.serviceUuid,
        characteristicUuid: char.characteristicUuid,
        characteristicValue: buffer,
        descriptors: char.descriptors
      };
      const type: ble.GattWriteType = noResponse ? ble.GattWriteType.WRITE_NO_RESPONSE : ble.GattWriteType.WRITE;
      const written: Promise<boolean> =
        gatt.writeCharacteristicValue(target, type).then((): boolean => true);
      const ok: boolean = await this.withTimeout<boolean>(written, HjBleCentral.GATT_TIMEOUT_MS, false);
      if (!ok) {
        AppLog.warn('ble', `写 ${char.characteristicUuid} 超时（${HjBleCentral.GATT_TIMEOUT_MS}ms）`);
        this.emitError(`写入超时（${HjBleCentral.GATT_TIMEOUT_MS / 1000} 秒），请检查连接后重试`);
      }
      return ok;
    } catch (e) {
      AppLog.warn('ble', '写特征值异常', e);
      this.emitError(HjBleCentral.describeBleError(e as Object, '写入'));
      return false;
    }
  }

  async readChar(char: ble.BLECharacteristic | undefined): Promise<void> {
    const gatt: ble.GattClientDevice | undefined = this.gatt;
    if (gatt === undefined || char === undefined) {
      return;
    }
    const epoch: number = this.connSeq;
    await this.enqueueGatt((): Promise<void> => {
      if (epoch !== this.connSeq) {
        return Promise.resolve(); // 旧代际不得读新连接的特征值（#54）
      }
      return this.doReadChar(gatt, char);
    });
  }

  private async doReadChar(gatt: ble.GattClientDevice, char: ble.BLECharacteristic): Promise<void> {
    try {
      const result: ble.BLECharacteristic | undefined = await this.withTimeout<ble.BLECharacteristic | undefined>(
        gatt.readCharacteristicValue(char), HjBleCentral.GATT_TIMEOUT_MS, undefined);
      if (result === undefined) {
        AppLog.warn('ble', `读 ${char.characteristicUuid} 超时（${HjBleCentral.GATT_TIMEOUT_MS}ms）`);
        this.emitError(`读取超时(${char.characteristicUuid})`);
        return;
      }
      this.handleCharacteristicChange(result);
    } catch (e) {
      AppLog.warn('ble', `读 ${char.characteristicUuid} 失败：${(e as BusinessError).code}`, e);
      this.emitError(`读取失败(${char.characteristicUuid})`);
    }
  }

  /**
   * 切换连接方式（0=HID 普通键鼠，1=CONFIG 配置模式）：V1 走命令帧 221（写 0xFF02），V2 走 0xFFF6 16 字节写。
   * 返回是否写入成功；成功后按 Android d.java:513-515/608-614 记录当前值到设备画像（供快照显示）。
   */
  async setConnectType(type: number): Promise<boolean> {
    if (!this.connected || this.gatt === undefined) {
      this.emitError('设备未连接，无法切换连接方式');
      return false;
    }
    if (this.gen === HjProtoGen.UNKNOWN) {
      this.emitError('设备尚未初始化完成，无法切换连接方式');
      return false;
    }
    let ok: boolean = false;
    if (this.gen === HjProtoGen.V2) {
      if (this.v2ConnTypeChar === undefined) {
        this.emitError('V2 设备缺少 0xFFF6 特征值，无法切换连接方式');
        return false;
      }
      const payload: Uint8Array = new Uint8Array(16);
      payload[0] = type & 0xFF;
      ok = await this.writeRaw(this.v2ConnTypeChar, payload);
    } else {
      ok = await this.writeFrame(HjFrameBuilder.setConnectType(type));
    }
    if (ok) {
      this.parser.info.connectType = type & 0xFF;
      this.emitInfo();
    }
    return ok;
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
    // #75⑤：源 d.java:702-708 的写入分发同样只走 type 6（King 表）/ type 3（Kmax 表），
    // 其它型号（-1/4/8 等）源实现什么都不写——不要用 King 表给它们下发。
    if (this.deviceType !== 3 && this.deviceType !== 6) {
      this.emitError(`当前型号（type ${this.deviceType}）不支持写入键位槽`);
      return;
    }
    await this.writeFrame(HjFrameBuilder.cjzcWrite(slot, keys, this.parser.isCjzcKingFamily()));
  }

  /** 设置触摸板模式（仅 V1 有该命令） */
  async setPadType(type: number): Promise<boolean> {
    if (this.gen === HjProtoGen.V2) {
      this.emitError('V2 设备协议内无「触摸板模式」命令（0xFFF0 服务未定义），该设置不可用');
      return false;
    }
    return await this.writeFrame(HjFrameBuilder.setPadType(type));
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
