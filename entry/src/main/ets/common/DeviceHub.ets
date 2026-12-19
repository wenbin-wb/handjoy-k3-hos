/**
 * DeviceHub：BLE（HjSession）与 USB 幽眼（YouyanSession）之上的“唯一当前设备”门面。
 *
 * 设计（docs/35 §1）：
 * - 对用户而言只有“当前设备”，连接方式（蓝牙 / USB）只是属性；
 * - ActiveDeviceSnapshot 把两边快照并成一份，页面只订阅 DeviceHub，不再各自同时挂两条会话；
 * - ActiveCapabilities 是按“当前设备”算出来的能力（能否回读/备份、槽位数、压枪、间隔、日志…）；
 * - 写映射（writeMapping）统一走这里：BLE 保留「写前备份 + 回读比对 + 宏」语义；
 *   USB D4 走「先宏(1,18) 后参数(1,16)」且无回读 → verified=false，并自动保存本地副本。
 *
 * 本文件不 import 任何 UI；可被单测（DeviceHubSelfTest）直接调用。
 */
import { BusinessError } from '@kit.BasicServicesKit';
import { HjSession, ConnSnapshot, HjListener, InputRow } from '../ble/HjSession';
import { YouyanSession, YouyanSnapshot, YouyanListener } from '../ble/YouyanSession';
import { HjProtoGen, HjScanItem } from '../ble/HjBleCentral';
import { HjInputEvent } from '../protocol/HjProtocol';
import { HjConnectType, HjDeviceName, HjModelInfo } from './HjConst';
import { DeviceCapability } from './DeviceCapability';
import { EditMapping } from '../protocol/EditModel';
import { EditCodec } from '../protocol/EditCodec';
import { EditStore } from './EditStore';
import { MacroStore, MacroWritePlan } from '../protocol/MacroStore';
import { MacroCodec } from '../protocol/MacroCodec';
import { XiaoyaoCodec, XyEncodeLimits } from '../protocol/XiaoyaoCodec';
import { XyConfig } from '../protocol/XiaoyaoModel';
import { K5GunConfig, YouyanConst, YouyanProtocol } from '../protocol/YouyanProtocol';
import { XyConst } from './XyUuids';
import { SettingsStore } from './SettingsStore';
import { AppLog } from './AppLog';

/** 当前设备连接方式 */
export enum LinkKind {
  NONE = 0,
  BLE = 1,
  USB = 2
}

/**
 * 当前设备能力（页面按它决定显示哪些区块，不再各自用 BLE type / USB session 判断）。
 * 字段名沿用 docs/35 的约定，另补充 BLE 老设置项与 K5 扩展。
 */
export class ActiveCapabilities {
  /** 能否写入映射（BLE 还需逍遥通道就绪；K5 系列 USB 新编码未移植 → false） */
  canEditMapping: boolean = false;
  /** 写后能否回读校验（BLE true / USB false） */
  canReadback: boolean = false;
  /** 写前能否读回备份（BLE true / USB false） */
  canBackup: boolean = false;
  /** 可写槽位数（BLE 2 = A/M；USB 1） */
  slots: number = 0;
  /** 压枪 / 辅助射击 */
  hasGun: boolean = false;
  /** USB 工作间隔 / 鼠标工作间隔 / 回中延迟 */
  hasIntervals: boolean = false;
  /** flash log（仅 USB K5 系列；D4 没有） */
  hasFlashLog: boolean = false;
  hasInputTest: boolean = true;
  /** HID / 配置模式切换（仅 BLE） */
  hasHidSwitch: boolean = false;
  /** BLE 专属设置项 */
  hasKeymapSlot: boolean = false;
  hasPadType: boolean = false;
  hasConnParams: boolean = false;
  /** BLE 0x2011 四组压枪（V2 + supportsRecoil） */
  hasRecoil: boolean = false;
  /** USB K5 系列扩展设置（音频/随机点击/朝向/麦克风） */
  hasK5Settings: boolean = false;
  /** 输入测试是否显示触摸板/摇杆等手柄专属区块（BLE Tmax/Xmax 系） */
  supportsPad: boolean = false;
  /** 当前设备可见的映射写入阻止原因（空串 = 可以写） */
  mappingBlockReason: string = '';
  /** 当前设备对应的 .d 机型段（按型号筛选配置用；-1 = 未知） */
  presetFamily: number = -1;
  presetFamilyLabel: string = '';
  /** 宏槽位上限（BLE 5 / USB 10；`zo.java:48` / `zn.java:21`，#96） */
  macroSlotLimit: number = XiaoyaoCodec.MACRO_SLOT_MAX;
  /** 映射整包编码缓冲上限（BLE 300 / USB D4 500 / K6K7 1000；`yv.java:104`，#96） */
  packetCap: number = XiaoyaoCodec.PACKET_CAP;
  /** 单宏字节上限（BLE 250 / USB 500；`adl.java:135-137` / `yx.java:41`，#96） */
  macroByteLimit: number = MacroCodec.MAX_BYTES;
  /** 宏编码缓冲（BLE 300 / USB 500；`aby.java:33` / `yx.java:41`，#96） */
  macroBufferCap: number = MacroCodec.BUFFER_CAP;
}

/** 统一“当前设备”快照（整体替换，页面用 @State 持有） */
export class ActiveDeviceSnapshot {
  kind: LinkKind = LinkKind.NONE;
  connected: boolean = false;
  connecting: boolean = false;
  /** 展示名（BLE 设备名 / USB 型号） */
  name: string = '';
  /** 型号标签（K3 / D4 …） */
  modelLabel: string = '';
  /** BLE 型号 type 1–8；USB 259/387/388/389 */
  type: number = -1;
  firmwareText: string = '';
  firmwareMajor: number = -1;
  firmwareMinor: number = -1;
  firmwareGit: number = -1;
  rssi: number = 0;
  battery: number = -1;
  developerMode: boolean = false;
  capability: ActiveCapabilities = new ActiveCapabilities();
  /** 原始快照：专用区块（GATT 参数等）可读；统一字段优先用外层 */
  ble: ConnSnapshot = new ConnSnapshot();
  usb: YouyanSnapshot = new YouyanSnapshot();
  bleConnected: boolean = false;
  usbConnected: boolean = false;
  /** 检测到 USB 配件但未必已连接 */
  usbDetected: boolean = false;
  usbModel: string = '';
  scanning: boolean = false;
  scanHit: number = -1;
  statusText: string = '';
  errorText: string = '';
  /**
   * #115：最近一次「实际连接过」的连接方式（断开后仍保留，不持久化）。
   * USB 拔出后 activeKind=NONE，用它可以显示「USB 已断开，请重新插线」的空态，
   * 而不是无提示地退回到旧蓝牙快照（旧名字/旧数据/「重新连接」）。
   */
  lastKind: LinkKind = LinkKind.NONE;

  isBle(): boolean {
    return this.kind === LinkKind.BLE;
  }

  isUsb(): boolean {
    return this.kind === LinkKind.USB;
  }

  /** 连接方式中文名（蓝牙 / USB），未连接为空串 */
  linkLabel(): string {
    if (this.kind === LinkKind.BLE) {
      return '蓝牙';
    }
    if (this.kind === LinkKind.USB) {
      return 'USB';
    }
    return '';
  }

  /** 用于卡片/提示的显示名（不返回空串） */
  displayName(): string {
    if (this.name.length > 0) {
      return this.name;
    }
    if (this.modelLabel.length > 0) {
      return this.modelLabel;
    }
    return '未连接设备';
  }
}

/** 页面订阅器（只订阅 DeviceHub，不再直接订阅 HjSession/YouyanSession） */
export class DeviceListener {
  onState: (s: ActiveDeviceSnapshot) => void = (s: ActiveDeviceSnapshot): void => {
  };
  /** 当前设备的输入事件（BLE 的 HjInputEvent 与 USB 1,1 解析结果同构） */
  onEvent: (ev: HjInputEvent) => void = (ev: HjInputEvent): void => {
  };
  /** 输入事件行（InputPage 事件流；USB 事件由 hub 合成同格式行） */
  onInputRow: (row: InputRow) => void = (row: InputRow): void => {
  };
  onScan: (items: Array<HjScanItem>) => void = (items: Array<HjScanItem>): void => {
  };
  onError: (msg: string) => void = (msg: string): void => {
  };
  /** #94：应用前后台通知（Index 用来暂停/恢复 USB 2s 轮询） */
  onAppForeground: () => void = (): void => {
  };
  onAppBackground: () => void = (): void => {
  };
}

/** 统一写映射入参 */
export class DeviceWriteOptions {
  /** BLE 目标槽位：A=1 / M=2；USB 恒为 A（无槽位概念） */
  slot: number = XyConst.SLOT_A;
  screenMin: number = 1080;
  /**
   * #107：确认框打开时固化的目标 token（`currentTargetToken()`）。
   * 非空时 writeMapping 会在发第一帧前校验当前 active 仍是该目标，设备切换/掉线则中止。
   */
  targetToken: string = '';
}

/** 统一写映射结果：页面据此决定状态/是否刷新 clean 基线，不再自己判断“蓝牙/ USB” */
export class DeviceWriteResult {
  ok: boolean = false;
  /** 写后是否已回读逐字节比对一致（USB 永远 false） */
  verified: boolean = false;
  /** 映射包是否已发出（即使宏失败也置 true，文案需要如实说明） */
  mappingWritten: boolean = false;
  /** 给用户看的整句结果（toast/状态栏） */
  message: string = '';
  /** 技术细节（日志/专业模式） */
  detail: string = '';
  /** BLE 回读差异字节数；未回读 = -1 */
  diff: number = -1;
  macroCount: number = 0;
  /** USB D4 写入后自动保存的本地副本名（空 = 没保存） */
  localCopyName: string = '';
  localCopySaved: boolean = false;
  /** #134⑥：结构化备份字段——BLE 写前是否已把原映射备份到 SettingsStore（不再只能从 message 文本判断） */
  backupSaved: boolean = false;
  /** #134⑥：真实已写入的宏个数（宏写入失败时也如实反映已成功的个数） */
  macroWritten: number = 0;
}

/** 设备型号 ↔ .d 配置机型段（按型号筛选配置）的统一口径 */
export class DeviceCompat {
  /**
   * D4 USB 的 deviceType=259；内置 .d 的 D4 家族段为 3（Kmax/D3/D4 同族，docs/35 §5.1）。
   * 注意：这是产品兼容族，**不是 Android 严格行为**——Android acx.java:37 用
   * `paramsFileBean.device == HJDevice.getDeviceType()` 整数严格比较，D4 AOA 的 deviceType 是 259
   * （HJDevice.java:65），不会匹配 device=3。本映射只为让 16 份 device=3 预置对 D4 可用（docs/35 §6.2）。
   */
  static readonly PRESET_FAMILY_D4: number = 3;

  /** 映射里记录的 deviceType → 机型段（D4 USB 259 归 3；K3 6 也归 3，#124；其余原样） */
  static mappingFamily(deviceType: number): number {
    if (deviceType === YouyanConst.DEVICE_TYPE_USB) {
      return DeviceCompat.PRESET_FAMILY_D4;
    }
    // #124：catalog/README.md 记载每份内置 .d 的 device=3 与 device=6 两行 {json} 逐字节相同，
    // 16 份内置只留下了 device=3。K3(BLE type=6) 若严格比较会「0 个适用」→ 把 6 并回 3 族。
    if (deviceType === 6) {
      return DeviceCompat.PRESET_FAMILY_D4;
    }
    return deviceType;
  }

  /** 当前设备（kind + type）对应的 .d 机型段 */
  static presetFamily(kind: LinkKind, type: number): number {
    if (kind === LinkKind.USB) {
      if (type === YouyanConst.DEVICE_TYPE_USB) {
        return DeviceCompat.PRESET_FAMILY_D4;
      }
      return type;
    }
    return type;
  }

  /** 型号号段的人类可读标签（沿用原预置页 deviceLabel 的口径，另补 USB 型号） */
  static typeLabel(deviceType: number): string {
    if (deviceType === YouyanConst.DEVICE_TYPE_USB) {
      return 'D4';
    }
    if (deviceType === 387) {
      return 'K5';
    }
    if (deviceType === 388) {
      return 'K6';
    }
    if (deviceType === 389) {
      return 'New K5';
    }
    const list: Array<HjModelInfo> = HjDeviceName.candidates();
    const names: Array<string> = [];
    for (let i = 0; i < list.length; i++) {
      if (list[i].type === deviceType && names.indexOf(list[i].label) < 0) {
        names.push(list[i].label);
      }
    }
    return names.length > 0 ? names.join(' / ') : '其他机型';
  }

  /** 配置里的 deviceType 是否适用于当前设备（未连接/未知时不拦，返回 true） */
  static isMappingApplicable(mappingDeviceType: number, snap: ActiveDeviceSnapshot): boolean {
    if (!snap.connected || snap.capability.presetFamily < 0) {
      return true;
    }
    if (mappingDeviceType <= 0) {
      return true;
    }
    return DeviceCompat.mappingFamily(mappingDeviceType) ===
      DeviceCompat.mappingFamily(snap.capability.presetFamily);
  }

  /**
   * 不适用时的玩家文案。按“映射设备族”找出对当前设备不匹配的原因，例如
   * 「这是 K3 专用配置，当前 D4 不适用（可能键位错位）」。
   */
  static mismatchText(mappingDeviceType: number, snap: ActiveDeviceSnapshot): string {
    if (DeviceCompat.isMappingApplicable(mappingDeviceType, snap)) {
      return '';
    }
    return `这是 ${DeviceCompat.typeLabel(mappingDeviceType)} 的配置，不适用于当前 ${snap.modelLabel.length > 0
      ? snap.modelLabel : '设备'}（键位可能错位）`;
  }
}

/** 本地副本保存结果 */
class LocalCopyResult {
  ok: boolean = false;
  name: string = '';
}

/** #134⑥：BLE 宏写入结果（结构化：失败原因 + 已成功写入个数） */
class MacroWriteOutcome {
  fail: string = '';
  written: number = 0;
}

/**
 * #158：reconcileConfigModeCore 的依赖注入载体（与 HjListener/YouyanListener 同样用「默认空实现字段
 * + 外部整体赋值」而非匿名对象字面量传参，和本文件既有风格一致）。字段对应竞态修复的三个关键点：
 * - restoreOldHid：旧设备 HID/ReportMode(0) 恢复（耗时 I/O，竞态窗口所在）；
 * - configModeRequired：每次调用都读「当前最新」持有状态，不是调用时刻的快照；
 * - enqueueApply：收尾统一走 enqueueConfigMode() 串行队列，而不是直接 applyConfigMode(true)。
 */
export class ConfigModeReconcileDeps {
  configModeRequired: () => boolean = (): boolean => false;
  restoreOldHid: () => Promise<void> = async (): Promise<void> => {
  };
  appInBackground: () => boolean = (): boolean => false;
  enqueueApply: () => Promise<boolean> = async (): Promise<boolean> => true;
}

export class DeviceHub {
  private static instance: DeviceHub | undefined = undefined;

  static get(): DeviceHub {
    if (DeviceHub.instance === undefined) {
      DeviceHub.instance = new DeviceHub();
    }
    return DeviceHub.instance;
  }

  private hj: HjSession = HjSession.get();
  private usb: YouyanSession = YouyanSession.get();
  private initialized: boolean = false;
  private listeners: Array<DeviceListener> = [];
  private bleSnap: ConnSnapshot = new ConnSnapshot();
  private usbSnap: YouyanSnapshot = new YouyanSnapshot();
  /** 手动/最近连接的 active 偏好（双连接时决定“当前设备”） */
  private preferred: LinkKind = LinkKind.NONE;
  private current: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  private usbRows: Array<InputRow> = [];
  /** #116：usbRows 环形缓冲头（满后覆盖最旧，不再每输入帧 splice 搬移 400 条） */
  private usbRowHead: number = 0;
  private configModeRequired: boolean = false;
  /** #94：配置模式的持有者令牌（Editor / Input 各自一枚）；引用计数归零才下发 HID(0) */
  private configModeOwners: Array<string> = [];
  private configModeSeq: number = 0;
  /** #94：配置模式下发的串行队列（后到的请求等前一个完成，只按最新持有状态收敛） */
  private configModeChain: Promise<void> = Promise.resolve();
  /** 统一写锁：同一时刻只允许一次写映射（页面自己的 busy 之外再兜一层） */
  private writing: boolean = false;
  /** #115：最近一次实际连接过的连接方式（断开后保留，用于 USB 拔出空态） */
  private lastConnectedKind: LinkKind = LinkKind.NONE;
  /** #110：应用是否在后台（后台不得下发 CONFIG；连接完成时若在后台则补 HID） */
  private appInBackground: boolean = false;
  /** #129：演示数据回放期间放行 BLE 输入事件（无设备/USB 时也能在按键测试页看到演示帧） */
  private demoRunning: boolean = false;
  private static readonly MAX_ROWS: number = 400;
  private static readonly MIRROR_DESC: string = '写入后自动保存的当前设备配置，可在「我的配置」里继续微调';
  private static readonly D4_LABEL: string = 'D4';

  /** 应用启动时调一次（幂等）：把两条会话的回调接到 hub */
  init(): void {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    this.hj.init();
    this.usb.init();
    this.bleSnap = this.hj.snapshot();
    this.usbSnap = this.usb.snapshot();

    const hl: HjListener = new HjListener();
    hl.onState = (s: ConnSnapshot): void => {
      this.onBleState(s);
    };
    hl.onEvent = (ev: HjInputEvent): void => {
      this.onBleEvent(ev);
    };
    hl.onInput = (row: InputRow): void => {
      this.onBleRow(row);
    };
    hl.onScan = (items: Array<HjScanItem>): void => {
      this.emitScan(items);
    };
    hl.onError = (msg: string): void => {
      this.emitError(msg);
    };
    this.hj.addListener(hl);

    const ul: YouyanListener = new YouyanListener();
    ul.onState = (s: YouyanSnapshot): void => {
      this.onUsbState(s);
    };
    ul.onInput = (ev: HjInputEvent): void => {
      this.onUsbInput(ev);
    };
    this.usb.addListener(ul);

    this.current = this.compose();
  }

  addListener(l: DeviceListener): void {
    this.listeners.push(l);
  }

  removeListener(l: DeviceListener): void {
    const idx: number = this.listeners.indexOf(l);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  /** 最新统一快照（每次整体替换） */
  snapshot(): ActiveDeviceSnapshot {
    return this.current;
  }

  /**
   * #107：当前 active 目标的一次性身份（确认框固化；切换/掉线/重连换设备都会变）。
   * BLE 用 deviceId（无则 name），USB 用 type_serial；未连接为 ''。
   */
  currentTargetToken(): string {
    return this.targetTokenFor(this.current);
  }

  private targetTokenFor(snap: ActiveDeviceSnapshot): string {
    if (!snap.connected) {
      return '';
    }
    if (snap.kind === LinkKind.BLE) {
      const id: string = snap.ble.deviceId.length > 0 ? snap.ble.deviceId : snap.name;
      return id.length > 0 ? `ble:${id}` : '';
    }
    if (snap.kind === LinkKind.USB) {
      return `usb:${this.mirrorKeyFor(snap)}`;
    }
    return '';
  }

  // ──────────────────────────────────────── 会话状态汇聚

  private activeKind(): LinkKind {
    const bc: boolean = this.bleSnap.connected;
    const uc: boolean = this.usbSnap.connected;
    if (this.preferred === LinkKind.BLE && bc) {
      return LinkKind.BLE;
    }
    if (this.preferred === LinkKind.USB && uc) {
      return LinkKind.USB;
    }
    // 未显式选择：两边都连着时默认 USB（最新连接方式在 onBle/onUsbState 里会更新 preferred）
    if (uc) {
      return LinkKind.USB;
    }
    if (bc) {
      return LinkKind.BLE;
    }
    return LinkKind.NONE;
  }

  private onBleState(s: ConnSnapshot): void {
    const was: boolean = this.bleSnap.connected;
    const prevKind: LinkKind = this.current.kind;
    this.bleSnap = s;
    // 编辑/测试中（configModeRequired）不自动抢 active，避免把刚配好的设备切走、遗留 CONFIG 状态。
    // #111：只有用户主动 connect（HjSession.connect 的 resetAttempts=true → manualConnect）才更新偏好；
    //       自动重连（manualConnect=false）不得把用户手动选的 USB 当前设备抢走。
    if (!was && s.connected && !this.configModeRequired && s.manualConnect) {
      this.preferred = LinkKind.BLE;
      AppLog.info('hub', '当前设备切换为蓝牙设备');
    }
    // HjSession.setDeveloperMode 是设置的单一写入口；USB 会话要跟着同步（此前漏同步导致 USB 页一直非专业模式）
    if (this.usbSnap.developerMode !== s.developerMode) {
      this.usb.setDeveloperMode(s.developerMode);
    }
    this.emitState();
    // active 因断连/重连自动变化时也要重新协调 CONFIG/ReportMode（编辑/测试中不能留在 HID）。
    this.reconcileConfigModeAfterSwitch(prevKind).catch((e: BusinessError): void => {
      AppLog.warn('hub', 'BLE 状态变化后的配置模式协调失败', e);
    });
  }

  private onUsbState(s: YouyanSnapshot): void {
    const was: boolean = this.usbSnap.connected;
    const prevKind: LinkKind = this.current.kind;
    this.usbSnap = s;
    // #159：与 BLE 对称（onBleState 的 s.manualConnect 门禁）——只有用户主动 connect（首页/
    // DevicePage 点「连接 USB」，YouyanSession.connect 默认 manual=true）才更新偏好；
    // refreshAccessory() 内部因 identityChanged 的自动重开（manual=false）不得把用户正在用的
    // BLE 当前设备抢成 USB。
    if (!was && s.connected && !this.configModeRequired && s.manualConnect) {
      this.preferred = LinkKind.USB;
      AppLog.info('hub', '当前设备切换为 USB 幽眼');
    }
    this.emitState();
    this.reconcileConfigModeAfterSwitch(prevKind).catch((e: BusinessError): void => {
      AppLog.warn('hub', 'USB 状态变化后的配置模式协调失败', e);
    });
  }

  /**
   * active 变化后（手动切换 / 断连回退）的配置模式交接：
   * 旧设备还连着就恢复 HID/ReportMode(0)，新 active（若在编辑/测试中）重新下发 CONFIG/ReportMode(1)。
   *
   * #158：旧实现在 await 旧设备 HID 恢复后，不复检直接 `applyConfigMode(true)`，且完全绕开
   * acquire/releaseConfigMode 共用的 `configModeChain` 串行队列——release 若在这两个 await 期间
   * 把 configModeRequired 收敛成 false，这里仍会迟到地把新 active 重新打回 CONFIG。
   * 修法两者兼具：① await 后复检最新 configModeRequired 才决定要不要继续；
   * ② 收尾改走 `enqueueConfigMode()`，与 acquire/release 同一队列串行，执行时才读最新持有状态。
   * 竞态核心逻辑抽成 `reconcileConfigModeCore`（纯回调，无真实 BLE/USB 依赖），供自检用可控
   * Promise 复现 #158 的证据时序（DeviceHubSelfTest）。
   */
  private async reconcileConfigModeAfterSwitch(prev: LinkKind): Promise<void> {
    if (!this.configModeRequired || prev === this.current.kind) {
      return;
    }
    this.syncConfigModeRequired();
    const deps: ConfigModeReconcileDeps = new ConfigModeReconcileDeps();
    deps.configModeRequired = (): boolean => this.configModeRequired;
    deps.restoreOldHid = async (): Promise<void> => {
      if (prev === LinkKind.BLE && this.bleSnap.connected) {
        await this.hj.setConnectType(HjConnectType.HID, false);
      } else if (prev === LinkKind.USB && this.usbSnap.connected) {
        await this.usb.writeReportMode(0);
      }
    };
    deps.appInBackground = (): boolean => this.appInBackground;
    deps.enqueueApply = (): Promise<boolean> => this.enqueueConfigMode();
    await DeviceHub.reconcileConfigModeCore(deps);
  }

  /**
   * #158：reconcileConfigModeAfterSwitch 的纯逻辑核心，依赖通过 `ConfigModeReconcileDeps` 注入
   * （无需真实 HjSession/YouyanSession，也无需访问 DeviceHub 私有字段）。
   * 时序：await 旧设备恢复 → 复检 configModeRequired（旧实现在此处缺失，#158 的根因）→
   * 后台门禁（#110）→ 入队下发。任意一步 configModeRequired() 已经是 false 就提前返回，
   * 不会把迟到的 reconcile 应用到已经不再需要配置模式的 active 设备上。
   */
  static async reconcileConfigModeCore(deps: ConfigModeReconcileDeps): Promise<void> {
    if (!deps.configModeRequired()) {
      return;
    }
    await deps.restoreOldHid();
    // #158：上面的 await 期间 acquireConfigMode/releaseConfigMode 可能已经把 configModeRequired
    // 收敛为 false（它们走 configModeChain，不等这里）——复检一次最新值，过期的「仍需配置模式」
    // 判断不能再无条件往下走。
    if (!deps.configModeRequired()) {
      return;
    }
    // #110：后台不向新连接/重连设备下发 CONFIG（切回游戏后键鼠无响应）；回前台由
    // onAppForeground / HjSession.onAppForeground 按 configModeRequired 补 CONFIG。
    if (deps.appInBackground()) {
      return;
    }
    // #158：不再直接 `applyConfigMode(true)`——统一走 enqueueConfigMode()，与 acquire/release
    // 共用同一串行队列；执行时才读最新持有状态，迟到的 release 不会被这里覆盖回 CONFIG。
    await deps.enqueueApply();
  }

  private onBleEvent(ev: HjInputEvent): void {
    if (this.activeKind() !== LinkKind.BLE && !this.demoRunning) {
      return;
    }
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onEvent(ev);
      } catch (e) {
        AppLog.warn('hub', '输入事件回调异常', e);
      }
    }
  }

  private onBleRow(row: InputRow): void {
    if (this.activeKind() !== LinkKind.BLE && !this.demoRunning) {
      return;
    }
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onInputRow(row);
      } catch (e) {
        AppLog.warn('hub', '输入行回调异常', e);
      }
    }
  }

  private onUsbInput(ev: HjInputEvent): void {
    if (this.activeKind() !== LinkKind.USB) {
      return;
    }
    const row: InputRow = new InputRow();
    row.ts = Date.now();
    row.kind = 1;
    row.text = HjSession.describeEvent(ev);
    if (this.usbRows.length < DeviceHub.MAX_ROWS) {
      this.usbRows.push(row);
    } else {
      this.usbRows[this.usbRowHead] = row;
      this.usbRowHead = (this.usbRowHead + 1) % DeviceHub.MAX_ROWS;
    }
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onEvent(ev);
      } catch (e) {
        AppLog.warn('hub', 'USB 输入事件回调异常', e);
      }
    }
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onInputRow(row);
      } catch (e) {
        AppLog.warn('hub', 'USB 输入行回调异常', e);
      }
    }
  }

  private emitScan(items: Array<HjScanItem>): void {
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onScan(items);
      } catch (e) {
        AppLog.warn('hub', '扫描回调异常', e);
      }
    }
  }

  private emitError(msg: string): void {
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onError(msg);
      } catch (e) {
        AppLog.warn('hub', '错误回调异常', e);
      }
    }
  }

  private emitState(): void {
    this.current = this.compose();
    const snap: ActiveDeviceSnapshot = this.current;
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onState(snap);
      } catch (e) {
        AppLog.warn('hub', '设备状态回调异常', e);
      }
    }
  }

  private compose(): ActiveDeviceSnapshot {
    const s: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
    const ble: ConnSnapshot = this.bleSnap;
    const usb: YouyanSnapshot = this.usbSnap;
    s.ble = ble;
    s.usb = usb;
    s.bleConnected = ble.connected;
    s.usbConnected = usb.connected;
    s.usbDetected = usb.hasAccessory;
    s.usbModel = usb.model;
    s.developerMode = ble.developerMode;
    s.scanning = ble.scanning;
    s.scanHit = ble.scanHit;
    s.kind = this.activeKind();
    s.connected = s.kind === LinkKind.BLE ? ble.connected : (s.kind === LinkKind.USB ? usb.connected : false);
    if (s.connected && s.kind !== LinkKind.NONE) {
      this.lastConnectedKind = s.kind;
    }
    s.lastKind = this.lastConnectedKind;
    if (s.kind === LinkKind.BLE) {
      s.connecting = ble.connecting;
      s.name = ble.deviceName;
      s.modelLabel = ble.capability.label.length > 0 ? ble.capability.label : ble.deviceName;
      s.type = ble.capability.type;
      s.firmwareMajor = ble.firmwareMajor;
      s.firmwareMinor = ble.firmwareMinor;
      s.firmwareGit = ble.firmwareGit;
      s.firmwareText = ble.firmwareText();
      s.rssi = ble.rssi;
      s.battery = ble.battery;
      s.statusText = ble.statusText;
      s.errorText = ble.errorText;
    } else if (s.kind === LinkKind.USB) {
      s.connecting = usb.connecting;
      s.name = usb.model.length > 0 ? usb.model : 'USB 幽眼';
      s.modelLabel = usb.model.length > 0 ? usb.model : 'USB 幽眼';
      s.type = usb.deviceType;
      s.firmwareMajor = usb.fw.major;
      s.firmwareMinor = usb.fw.minor;
      s.firmwareGit = usb.fw.git;
      s.firmwareText = usb.fwText();
      s.rssi = 0;
      s.battery = -1;
      s.statusText = usb.statusText;
      s.errorText = usb.errorText;
    } else {
      s.connecting = ble.connecting || usb.connecting;
      s.statusText = ble.connected ? ble.statusText : (usb.connected ? usb.statusText : '');
      s.errorText = ble.errorText.length > 0 ? ble.errorText : usb.errorText;
    }
    s.capability = DeviceHub.capabilityFor(s.kind, ble, usb);
    return s;
  }

  static presetLabelFor(family: number): string {
    if (family < 0) {
      return '';
    }
    if (family === DeviceCompat.PRESET_FAMILY_D4) {
      return 'Kmax / D3 / D4';
    }
    return DeviceCompat.typeLabel(family);
  }

  /**
   * #96：USB 鼠标键能否绑定为按键宏 / 写入 type23 鼠标分支。
   * 一手依据 `z1/zc.java:197-208`：`f.isUsbDevice() && f.getDeviceVersion().compareTo(
   * new DeviceVersionBean(8, 11)) >= 0`。D4 常见 8.9.256 不满足 → 原版不写任何字节。
   */
  static usbMacroMouseAllowed(snap: ActiveDeviceSnapshot): boolean {
    if (snap.kind !== LinkKind.USB) {
      return false;
    }
    if ((snap.type & XiaoyaoCodec.USB_DEVICE_BIT) === 0) {
      return false;
    }
    if (snap.firmwareMajor < 0 || snap.firmwareMinor < 0 || snap.firmwareGit < 0) {
      return false;
    }
    if (snap.firmwareMajor !== 8) {
      return snap.firmwareMajor > 8;
    }
    if (snap.firmwareMinor !== 11) {
      return snap.firmwareMinor > 11;
    }
    return snap.firmwareGit >= 0;
  }

  static capabilityFor(kind: LinkKind, ble: ConnSnapshot, usb: YouyanSnapshot): ActiveCapabilities {
    const cap: ActiveCapabilities = new ActiveCapabilities();
    if (kind === LinkKind.BLE) {
      const dc: DeviceCapability = ble.capability;
      cap.canReadback = true;
      cap.canBackup = true;
      cap.slots = 2;
      cap.hasInputTest = true;
      cap.hasHidSwitch = dc.supportsConnectType;
      cap.hasKeymapSlot = dc.supportsKeymapSlot;
      cap.hasPadType = dc.supportsPadType;
      cap.hasConnParams = dc.supportsConnParams;
      cap.hasRecoil = dc.supportsRecoil && ble.gen === HjProtoGen.V2;
      cap.hasGun = cap.hasRecoil;
      cap.supportsPad = dc.supportsPadType;
      cap.canEditMapping = ble.xyAvailable;
      cap.mappingBlockReason = ble.xyAvailable ? ''
        : (ble.developerMode
          ? '该设备未就绪或未探测到逍遥模式通道，无法写入键盘'
          : '键盘还没准备好，暂时无法写入；请靠近键盘后重试');
      cap.presetFamily = dc.type;
      cap.presetFamilyLabel = DeviceHub.presetLabelFor(dc.type);
    } else if (kind === LinkKind.USB) {
      const k5: boolean = usb.isK5();
      cap.canReadback = false;
      cap.canBackup = false;
      cap.slots = 1;
      cap.hasInputTest = true;
      cap.hasGun = true;
      cap.hasIntervals = true;
      cap.hasFlashLog = k5;
      cap.hasK5Settings = k5;
      cap.canEditMapping = !k5;
      cap.hasHidSwitch = false;
      cap.hasRecoil = false;
      cap.presetFamily = DeviceCompat.presetFamily(kind, usb.deviceType);
      cap.presetFamilyLabel = DeviceHub.presetLabelFor(cap.presetFamily);
      // #96：USB 容量（新基准 z1/yv.java:104）：10 槽、整包 500B（K6/K7 1000B）、宏 500B。
      cap.macroSlotLimit = YouyanConst.K5_MACRO_SLOTS;
      cap.packetCap = usb.deviceType === 388 || usb.deviceType === 389
        ? YouyanConst.USB_K6_PAYLOAD_MAX : YouyanConst.USB_PAYLOAD_MAX;
      cap.macroByteLimit = YouyanConst.USB_MACRO_BYTES_MAX;
      cap.macroBufferCap = YouyanConst.USB_MACRO_BYTES_MAX;
      if (k5) {
        cap.mappingBlockReason = 'K5 / K6 的 USB 新编码（240/241）尚未移植，暂不写入映射，以免写坏设备键位';
      } else if (usb.deviceType === YouyanConst.DEVICE_TYPE_USB) {
        cap.mappingBlockReason = '';
      } else {
        cap.mappingBlockReason = '当前 USB 设备类型未识别，暂不能写入映射';
      }
    }
    return cap;
  }

  // ──────────────────────────────────────── 选设备/连接/扫描

  /** 用户在“切换设备”里显式选择当前设备（两条都已连接时用） */
  async switchActive(kind: LinkKind): Promise<void> {
    if (this.writing) {
      AppLog.warn('hub', '正在写入设备，暂不允许切换当前设备');
      return;
    }
    if (kind === LinkKind.BLE && !this.bleSnap.connected) {
      return;
    }
    if (kind === LinkKind.USB && !this.usbSnap.connected) {
      return;
    }
    const prev: LinkKind = this.current.kind;
    if (prev === kind) {
      // #111：当前就是它，但偏好可能还指着另一条（如 USB 回退态）→ 也要把偏好钉住，
      // 否则另一条（BLE）自动重连成功时仍会按 preferred 抢走 active。
      if (this.preferred !== kind) {
        this.preferred = kind;
      }
      return;
    }
    this.preferred = kind;
    this.emitState();
    // 双连接且正处于编辑/测试：旧设备恢复 HID/ReportMode(0)，新 active 重新进入 CONFIG/ReportMode(1)。
    await this.reconcileConfigModeAfterSwitch(prev);
  }

  async scan(): Promise<void> {
    await this.hj.scan();
  }

  stopScan(): void {
    this.hj.stopScan();
  }

  scanResult(): Array<HjScanItem> {
    return this.hj.scanResult;
  }

  async connectBle(deviceId: string, name: string): Promise<void> {
    await this.hj.connect(deviceId, name);
  }

  async connectUsb(): Promise<boolean> {
    return await this.usb.connect();
  }

  /** 断开当前设备（active）；另一条已连接不受影响 */
  disconnect(): void {
    if (this.writing) {
      AppLog.warn('hub', '正在写入设备，暂不允许断开');
      return;
    }
    if (this.current.kind === LinkKind.BLE) {
      this.hj.disconnect();
    } else if (this.current.kind === LinkKind.USB) {
      this.usb.disconnect();
    }
  }

  disconnectBle(): void {
    if (this.writing) {
      AppLog.warn('hub', '正在写入设备，暂不允许断开蓝牙');
      return;
    }
    this.hj.disconnect();
  }

  refreshUsbAccessory(): void {
    this.usb.refreshAccessory();
  }

  /** 专业模式开关：HjSession 是设置的持久化入口，USB 会话在 onBleState 里同步（此处直接兜底一次）。 */
  setDeveloperMode(on: boolean): void {
    this.hj.setDeveloperMode(on);
    if (this.usbSnap.developerMode !== on) {
      this.usb.setDeveloperMode(on);
    }
  }

  // ──────────────────────────────────────── 配置模式（编辑器/输入测试）

  /** #94：分配一个配置模式持有令牌（每个页面实例 aboutToAppear 时拿一个） */
  newConfigModeOwner(prefix: string): string {
    this.configModeSeq += 1;
    return `${prefix}#${this.configModeSeq}`;
  }

  /** 把「是否仍需要 CONFIG」同步到两个会话的标记（只有 active=BLE 才置 HjSession 的标记） */
  private syncConfigModeRequired(): void {
    this.configModeRequired = this.configModeOwners.length > 0;
    // HjSession 的标记/回前台恢复逻辑只应作用在当前 active 为 BLE 时（USB active 时不能给另一台 BLE 发 CONFIG）
    this.hj.setConfigModeRequired(this.configModeRequired && this.current.kind === LinkKind.BLE);
  }

  /** #94：是否仍有页面持有配置模式令牌（退出日志区分「恢复普通模式」与「仍有上层页面持有」） */
  configModeStillRequired(): boolean {
    return this.configModeRequired;
  }

  /**
   * 兼容旧语义：设置「是否仍需要配置模式」。
   * false 会清空所有持有者（如设置页重置）；true 补一个匿名持有者（页面已改用 acquire/release）。
   */
  setConfigModeRequired(required: boolean): void {
    if (!required) {
      this.configModeOwners = [];
    } else if (this.configModeOwners.indexOf('legacy-anonymous') < 0) {
      this.configModeOwners.push('legacy-anonymous');
    }
    this.syncConfigModeRequired();
  }

  /**
   * #94：页面进入配置模式（幂等，同一 token 重复调用不重复加引用）。
   * 用「持有者令牌 + 引用计数 + 串行队列」取代原来的 setConfigModeRequired(true/false) 布尔门：
   * InputPage.aboutToDisappear 的 release 只在最后一个持有者退出时才真正下发 HID(0)，
   * 因此它和 EditorPage.onShown 的 acquire 竞态时不再把编辑器里的外设切回普通模式。
   */
  async acquireConfigMode(owner: string): Promise<boolean> {
    if (owner.length === 0) {
      return true;
    }
    if (this.configModeOwners.indexOf(owner) < 0) {
      this.configModeOwners.push(owner);
    }
    this.syncConfigModeRequired();
    return await this.enqueueConfigMode();
  }

  /** #94：页面退出/隐藏时释放自己的令牌；仍有其它页面持有时不下发 HID(0)。 */
  async releaseConfigMode(owner: string): Promise<boolean> {
    const idx: number = this.configModeOwners.indexOf(owner);
    if (idx >= 0) {
      this.configModeOwners.splice(idx, 1);
    }
    this.syncConfigModeRequired();
    if (this.configModeRequired) {
      return true; // 还有其它页面（如 Editor 覆盖在 Input 之下）仍需要配置模式
    }
    return await this.enqueueConfigMode();
  }

  /** #94：串行化配置模式下发；执行时按最新持有状态收敛（过期请求被后到请求覆盖也安全）。 */
  private enqueueConfigMode(): Promise<boolean> {
    const job: () => Promise<boolean> = async (): Promise<boolean> => {
      return await this.applyConfigMode(this.configModeRequired);
    };
    const p: Promise<boolean> = this.configModeChain.then(job, job);
    this.configModeChain = p.then((): void => {
    }, (): void => {
    });
    return p;
  }

  private async applyConfigMode(config: boolean): Promise<boolean> {
    // #110：后台不下发 CONFIG / ReportMode(1)（后台完成的连接/重连会给游戏里的键鼠致命影响）；
    // 回前台时 onAppForeground / HjSession.onAppForeground 按 configModeRequired 补发。
    if (config && this.appInBackground) {
      return true;
    }
    if (this.current.kind === LinkKind.BLE) {
      return await this.hj.setConnectType(config ? HjConnectType.CONFIG : HjConnectType.HID, false);
    }
    if (this.current.kind === LinkKind.USB) {
      return await this.usb.writeReportMode(config ? 1 : 0);
    }
    return true;
  }

  async onAppForeground(): Promise<void> {
    this.appInBackground = false;
    this.emitAppLifecycle(true);
    await this.hj.onAppForeground();
    // #110：回前台后若仍处于配置态且 active=USB，补 ReportMode(1)（BLE 由 HjSession.onAppForeground 恢复）
    if (this.configModeRequired && this.current.kind === LinkKind.USB) {
      await this.usb.writeReportMode(1);
    }
  }

  async onAppBackground(): Promise<void> {
    this.appInBackground = true;
    this.emitAppLifecycle(false);
    // #110：USB ReportMode(0) 先发、且与 BLE 的 HID 恢复并行——此前 await hj.onAppBackground()
    // 串行在前，BLE 写超时（最多 2s 级）会拖住 USB 的 HID 恢复。
    const usbJob: Promise<void> = this.configModeRequired && this.current.kind === LinkKind.USB
      ? this.usb.writeReportMode(0).then((): void => {
      }, (e: Object): void => {
        AppLog.warn('hub', '退后台 USB ReportMode(0) 失败', e);
      })
      : Promise.resolve();
    await Promise.all([usbJob, this.hj.onAppBackground()]);
  }

  /** #94：把前后台变化转给页面（回调异常不能影响设备生命周期本身） */
  private emitAppLifecycle(foreground: boolean): void {
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        if (foreground) {
          this.listeners[i].onAppForeground();
        } else {
          this.listeners[i].onAppBackground();
        }
      } catch (e) {
        AppLog.warn('hub', '应用前后台回调异常', e);
      }
    }
  }

  // ──────────────────────────────────────── BLE 专用操作透传（页面通过 hub 调用，不再直接持有 session）

  async setConnectType(type: number, persist: boolean = true): Promise<boolean> {
    return await this.hj.setConnectType(type, persist);
  }

  async setPadType(type: number): Promise<boolean> {
    return await this.hj.setPadType(type);
  }

  async requestKeymap(slot: number): Promise<void> {
    await this.hj.requestKeymap(slot);
  }

  async writeKeymap(slot: number, keys: Array<number>): Promise<void> {
    await this.hj.writeKeymap(slot, keys);
  }

  async refreshInfo(): Promise<void> {
    if (this.current.kind === LinkKind.BLE) {
      await this.hj.refreshInfo();
    } else if (this.current.kind === LinkKind.USB) {
      await this.usb.readSettings();
    }
  }

  async refreshXiaoyaoStatus(): Promise<void> {
    if (this.current.kind === LinkKind.BLE) {
      await this.hj.refreshXiaoyaoStatus();
    }
  }

  async writeRecoilConfig(param: Uint8Array): Promise<number> {
    if (this.current.kind !== LinkKind.BLE) {
      return XyConst.ERR_NO_CHANNEL;
    }
    return await this.hj.writeRecoilConfig(param);
  }

  async readDeviceMap(slot: number): Promise<Uint8Array> {
    if (this.current.kind !== LinkKind.BLE) {
      return new Uint8Array(0);
    }
    return await this.hj.readDeviceMap(slot);
  }

  getLastMapReadError(): number {
    return this.hj.getLastMapReadError();
  }

  async writeXiaoyaoMacro(bytes: Uint8Array, index: number): Promise<number> {
    if (this.current.kind !== LinkKind.BLE) {
      return XyConst.ERR_NO_CHANNEL;
    }
    return await this.hj.writeXiaoyaoMacro(bytes, index);
  }

  // ── USB 幽眼设置（DevicePage 的 USB 分支统一经 hub 调，不让页面直接持有 YouyanSession）

  async usbReadSettings(): Promise<void> {
    if (this.current.kind === LinkKind.USB) {
      await this.usb.readSettings();
    }
  }

  async usbReadFlashLog(): Promise<void> {
    if (this.current.kind === LinkKind.USB) {
      await this.usb.readFlashLog();
    }
  }

  async usbWriteGun(values: Array<number>): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeGun(values);
  }

  async usbWriteK5GunConfig(c: K5GunConfig): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeK5GunConfig(c);
  }

  async usbWriteWorkInterval(v: number): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeWorkInterval(v);
  }

  async usbWriteMouseWorkInterval(v: number): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeMouseWorkInterval(v);
  }

  async usbWriteMouseResetTime(ms: number): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeMouseResetTime(ms);
  }

  async usbWriteRandomDelta(v: number): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeRandomDelta(v);
  }

  async usbWriteAudioSwitch(v: number): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeAudioSwitch(v);
  }

  async usbWriteAudioReverse(v: number): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeAudioReverse(v);
  }

  async usbWriteMicVolume(v: number): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeMicVolume(v);
  }

  async usbWriteAiMode(on: boolean): Promise<boolean> {
    return this.current.kind === LinkKind.USB && await this.usb.writeAiMode(on);
  }

  /**
   * #129：演示数据只解码内置样本，不依赖设备连接（HjBleCentral.runDemo 不碰 GATT）。
   * NONE / USB 时也允许回放；回放期间放行 BLE 输入事件转发，让按键测试页能看到演示帧。
   */
  runDemo(): number {
    this.demoRunning = true;
    try {
      return this.hj.runDemo();
    } finally {
      this.demoRunning = false;
    }
  }

  clearInputs(): void {
    this.hj.clearInputs();
    this.usbRows = [];
    this.usbRowHead = 0;
  }

  /** 当前设备的最近输入行（BLE 来自 HjSession 环形缓冲；USB 来自 hub 合成） */
  recentInputs(): Array<InputRow> {
    if (this.current.kind === LinkKind.USB) {
      if (this.usbRows.length < DeviceHub.MAX_ROWS) {
        return this.usbRows.slice();
      }
      return this.usbRows.slice(this.usbRowHead).concat(this.usbRows.slice(0, this.usbRowHead));
    }
    if (this.current.kind === LinkKind.BLE) {
      return this.hj.recentInputs();
    }
    return [];
  }

  // ──────────────────────────────────────── 统一写映射（P2 核心）

  /**
   * 写前把“当前设备的真实画像”盖到映射副本上（不污染原 mapping）。
   * BLE：deviceType=capability.type；固件三字段全读到才覆盖；strategyCode=0；slot 按目标槽。
   * USB：deviceType=259；固件取 YouyanSnapshot.fw；slot=A；strategyCode=3（encodeParams 亦会设）。
   */
  profileForWrite(m: EditMapping, slot: number, screenMin: number,
    snapOverride?: ActiveDeviceSnapshot): EditMapping {
    const prof: EditMapping = EditCodec.clone(m);
    const snap: ActiveDeviceSnapshot = snapOverride === undefined ? this.current : snapOverride;
    prof.screenMin = screenMin;
    if (snap.kind === LinkKind.BLE) {
      if (snap.ble.capability.type >= 0) {
        prof.deviceType = snap.ble.capability.type;
      }
      if (snap.ble.firmwareMajor >= 0 && snap.ble.firmwareMinor >= 0 && snap.ble.firmwareGit >= 0) {
        prof.firmwareMajor = snap.ble.firmwareMajor;
        prof.firmwareMinor = snap.ble.firmwareMinor;
        prof.firmwareGit = snap.ble.firmwareGit;
      }
      prof.strategyCode = 0;
      prof.slot = slot === XyConst.SLOT_M ? XyConst.SLOT_M : XyConst.SLOT_A;
    } else if (snap.kind === LinkKind.USB) {
      prof.deviceType = snap.type;
      if (snap.usb.fw.major >= 0 && snap.usb.fw.minor >= 0 && snap.usb.fw.git >= 0) {
        prof.firmwareMajor = snap.usb.fw.major;
        prof.firmwareMinor = snap.usb.fw.minor;
        prof.firmwareGit = snap.usb.fw.git;
      }
      prof.strategyCode = 3;
      prof.slot = XyConst.SLOT_A;
    }
    return prof;
  }

  /** 按当前设备类型做写前校验（BLE: 5 槽/250B；USB: 10 槽/500B） */
  validateMapping(m: EditMapping, snapOverride?: ActiveDeviceSnapshot): Array<string> {
    const snap: ActiveDeviceSnapshot = snapOverride === undefined ? this.current : snapOverride;
    // #96：鼠标键宏只在 USB 且固件 ≥8.11 可编码（zc.java:197-208），否则仍按“不写任何字节”拦住。
    const issues: Array<string> = EditCodec.validate(m, DeviceHub.usbMacroMouseAllowed(snap));
    const cap: ActiveCapabilities = snap.capability;
    const more: Array<string> = MacroStore.validateForWrite(
      m, cap.macroSlotLimit, cap.macroByteLimit, cap.macroBufferCap);
    for (let i = 0; i < more.length; i++) {
      issues.push(more[i]);
    }
    return issues;
  }

  /** 写前置条件（空串 = 可写）；替代 EditorPage/PresetPage 各自写的 writeBlockedReason/canApplyNow */
  writeBlockedReason(): string {
    return this.writeBlockedReasonFor(this.current);
  }

  private writeBlockedReasonFor(snap: ActiveDeviceSnapshot): string {
    if (!snap.connected) {
      return '未连接设备，请先回首页连接';
    }
    if (snap.kind === LinkKind.USB) {
      if (snap.capability.mappingBlockReason.length === 0 && snap.usb.fw.major < 0) {
        return '还没读到 USB 设备固件版本，请稍候重试或点「刷新设置」后再写入';
      }
      return snap.capability.mappingBlockReason;
    }
    return snap.capability.mappingBlockReason;
  }

  /**
   * 统一写映射：
   * - BLE：写前备份 A/M（A 读失败=无备份→取消；M 读不到→按原版继续并明示）→ 0x2102 → 回读比对 →
   *   一致后写 0x2100 宏；`verified=true`。
   * - USB D4：先宏(1,18 10 槽/500B) 后参数(1,16)；无回读/无 ACK → `verified=false`；成功后
   *   EditStore 自动保存/更新「D4 · 当前配置 · MM-DD HH:mm」本地副本。
   */
  async writeMapping(mapping: EditMapping, opts: DeviceWriteOptions): Promise<DeviceWriteResult> {
    if (this.writing) {
      const busy: DeviceWriteResult = new DeviceWriteResult();
      busy.message = '正在写入设备，请稍候…';
      return busy;
    }
    // 先固化本次写入的目标快照：跨 await 期间若设备被切换，不能用“新 current”保存旧设备的副本/文案。
    const snap: ActiveDeviceSnapshot = this.current;
    const blocked: string = this.writeBlockedReasonFor(snap);
    if (blocked.length > 0) {
      const r: DeviceWriteResult = new DeviceWriteResult();
      r.message = '无法写入：' + blocked;
      return r;
    }
    // #107：确认框打开期间 active 切换/掉线 → 绝不能把用户确认的写入落到另一台设备。
    if (opts.targetToken.length > 0 && this.targetTokenFor(snap) !== opts.targetToken) {
      const r: DeviceWriteResult = new DeviceWriteResult();
      r.message = '确认后当前设备已切换或断开，已取消写入；请重新确认目标设备后重试。';
      AppLog.warn('hub', `写入目标已变化：确认时 ${opts.targetToken} → 当前 ${this.targetTokenFor(snap)}`);
      return r;
    }
    this.writing = true;
    try {
      if (snap.kind === LinkKind.USB) {
        return await this.writeMappingUsb(mapping, opts, snap);
      }
      return await this.writeMappingBle(mapping, opts, snap);
    } finally {
      this.writing = false;
    }
  }

  private async writeMappingBle(mapping: EditMapping, opts: DeviceWriteOptions,
    snap: ActiveDeviceSnapshot): Promise<DeviceWriteResult> {
    const result: DeviceWriteResult = new DeviceWriteResult();
    const target: number = opts.slot === XyConst.SLOT_M ? XyConst.SLOT_M : XyConst.SLOT_A;
    const slotName: string = target === XyConst.SLOT_M ? '配置 2（备用 / 手动）' : '配置 1（常用 / 自动）';
    const shortcut: string = target === XyConst.SLOT_M ? 'Win+Alt+2' : 'Win+Alt+1';
    const spaceName: string = target === XyConst.SLOT_M ? 'M' : 'A';
    const dev: boolean = snap.developerMode;
    const screenMin: number = opts.screenMin;
    const profiled: EditMapping = this.profileForWrite(mapping, target, screenMin, snap);
    const issues: Array<string> = this.validateMapping(profiled, snap);
    if (issues.length > 0) {
      result.message = `无法写入：${issues[0]}`;
      return result;
    }
    const fwUnknown: boolean = snap.firmwareMajor < 0 || snap.firmwareMinor < 0 || snap.firmwareGit < 0;
    // #134⑥：写映射是否已发出（catch 时同步到 mappingWritten，避免字段撒谎）
    let mapSent: boolean = false;
    try {
      MacroStore.normalizeLibraryOrder(profiled, snap.capability.macroSlotLimit);
      const cfg: XyConfig = EditCodec.toXy(profiled, screenMin);
      cfg.slot = target;
      cfg.gameId = profiled.gameId;
      const limits: XyEncodeLimits = new XyEncodeLimits();
      limits.packetCap = snap.capability.packetCap;
      limits.macroSlotLimit = snap.capability.macroSlotLimit;
      const blob: Uint8Array = XiaoyaoCodec.encode(cfg, screenMin, limits);
      if (XiaoyaoCodec.lastEncodeTruncated) {
        result.message = '内容太长，已停止（避免写坏键盘）';
        return result;
      }
      if (blob.length > XyConst.MAX_BLOB) {
        result.message = dev ? `编码后 ${blob.length} 字节，超过 ${XyConst.MAX_BLOB} 上限`
          : '内容太长，已停止（避免写坏键盘）';
        return result;
      }
      await this.hj.refreshXiaoyaoStatus();
      const space: number = this.bleSnap.xySpace;
      if (space >= 0 && space < blob.length) {
        AppLog.warn('xy', `剩余空间 ${space} < ${blob.length}，仍按原版直接写入，由设备判定是否足够`);
      }
      const before: Uint8Array = await this.hj.readDeviceMap(target);
      let backupNote: string = '';
      if (before.length > 0) {
        SettingsStore.setXyBackup(target, DeviceHub.bytesToHex(before));
        result.backupSaved = true;
        AppLog.info('xy', `hub 写入前已备份 ${spaceName} 空间（${before.length} 字节）`);
      } else {
        const readErr: number = this.hj.getLastMapReadError();
        if (readErr !== 0) {
          if (target === XyConst.SLOT_M) {
            backupNote = dev
              ? `；写前读不到「${slotName}」（错误码 ${readErr}），未能备份原内容（配置 1 不受影响）`
              : '；写前读不到原内容，未能备份（不影响配置 1）';
            AppLog.warn('xy', `hub 写前读取 M 空间失败（${readErr}），按原版继续写入 M（无备份）`);
          } else {
            result.message = dev
              ? `写前回读失败（错误码 ${readErr}），无法备份，已取消写入；请靠近键盘后重试`
              : '写前读取失败，无法备份，已取消写入；请靠近键盘后重试';
            AppLog.warn('xy', `hub 写前回读失败（${readErr}），取消写入`);
            return result;
          }
        } else {
          backupNote = `；写前「${slotName}」为空（读取成功，按首次写入处理）`;
          AppLog.info('xy', `hub 写入前 ${spaceName} 空间为空（读取成功）`);
        }
      }
      const rc: number = await this.hj.writeDeviceConfig(blob, cfg.support);
      const rcText: string = XyConst.describeError(rc);
      if (rc !== 0) {
        result.message = dev ? `写入失败（返回码 ${rc}）：${rcText}` : `写入失败：${rcText}`;
        return result;
      }
      mapSent = true;
      const after: Uint8Array = await this.hj.readDeviceMap(target);
      let diff: number = 0;
      const fwNote: string = fwUnknown && dev ? '；固件版本未知，按最新固件拼包' : '';
      if (after.length === 0) {
        const rbErr: number = this.hj.getLastMapReadError();
        if (rbErr !== 0 && target === XyConst.SLOT_M) {
          result.message = (dev
            ? `已向「${slotName}」下发写入（返回码 0 / ${rcText}），但回读失败（错误码 ${rbErr}），无法校验是否生效`
            : `已向「${slotName}」写入，但回读失败，暂时无法确认是否生效`) + backupNote + fwNote;
          AppLog.warn('xy', `hub M 空间写后回读失败（${rbErr}），无法校验`);
          result.mappingWritten = true;
          return result;
        }
        result.mappingWritten = true;
        result.message = `写入${rcText}，但读回来是空的（可能没真的写进去）` + backupNote + fwNote;
        return result;
      }
      const n: number = Math.min(after.length, blob.length);
      for (let i = 0; i < n; i++) {
        if (i === XiaoyaoCodec.HEADER_CALLER_OFFSET) {
          continue;
        }
        if (after[i] !== blob[i]) {
          diff++;
        }
      }
      diff += Math.abs(after.length - blob.length);
      result.mappingWritten = true;
      result.diff = diff;
      if (diff !== 0) {
        result.message = (dev
          ? `写入「${slotName}」完成但回读不一致：差异 ${diff} 字节（返回码 ${rc}：${rcText}）`
          : `写入「${slotName}」完成，但校验不一致，请再试一次`) + backupNote + fwNote;
        AppLog.info('xy', `hub 编辑器写入 ${spaceName} 空间：rc=${rc}（${rcText}），${blob.length} 字节，diff=${diff}`);
        return result;
      }
      const mo: MacroWriteOutcome = await this.writeBleMacros(profiled, screenMin, dev, snap.capability);
      result.macroCount = mo.written;
      result.macroWritten = mo.written;
      if (mo.fail.length > 0) {
        // #134⑥：映射本体已回读一致（verified=true）；宏只写了一部分：字段如实反映已写入个数
        result.verified = true;
        result.message = mo.fail + backupNote + fwNote;
        return result;
      }
      const macroCount: number = mo.written;
      result.ok = true;
      result.verified = true;
      result.message = (dev ? `写入「${slotName}」${rcText}并校验一致（${blob.length} 字节）✅`
        : `写入「${slotName}」并校验一致 ✅`) +
        (macroCount > 0 ? (dev ? `；按键宏 ${macroCount} 个已写入 0x2100` : `；按键宏 ${macroCount} 个已写入键盘`) : '') +
        `；游戏内按 ${shortcut} 使用，直接切回桌面打开游戏即可` + backupNote + fwNote;
      result.detail = `rc=${rc}（${rcText}），${blob.length} 字节，diff=${diff}`;
      AppLog.info('xy', `hub 写入 ${spaceName} 空间成功：${result.detail}`);
      return result;
    } catch (e) {
      if (mapSent) {
        result.mappingWritten = true;
      }
      if (XiaoyaoCodec.lastEncodeTruncated) {
        result.message = '内容太长，已停止（避免写坏键盘）';
      } else {
        const err = e as Error;
        result.message = `写入异常：${err.message}`;
        AppLog.warn('xy', `hub 写入异常：${err.message}`, e);
      }
      return result;
    }
  }

  /** BLE 宏：映射回读一致后按 type23 顺序逐个写 0x2100；fail 为空 = 成功，written = 已写个数 */
  private async writeBleMacros(profiled: EditMapping, screenMin: number, dev: boolean,
    cap: ActiveCapabilities): Promise<MacroWriteOutcome> {
    const out: MacroWriteOutcome = new MacroWriteOutcome();
    const plans: Array<MacroWritePlan> = MacroStore.plansForWrite(
      profiled, screenMin, cap.macroSlotLimit, cap.macroBufferCap);
    for (let i = 0; i < plans.length; i++) {
      const p: MacroWritePlan = plans[i];
      if (p.bytes.length === 0 || p.bytes.length > cap.macroByteLimit) {
        out.fail = dev
          ? `按键宏「${p.macro.name}」编码长度异常（${p.bytes.length} 字节），已停止写 0x2100`
          : `按键宏「${p.macro.name}」的数据异常，已停止写入`;
        // #140：日志不落用户自定义宏名原文（只记序号/名称长度/字节数）
        AppLog.warn('xy', `hub 按键宏数据异常，已停止写 0x2100（第 ${i + 1} 个，名称长度 ${p.macro.name.length}，${p.bytes.length} 字节）`);
        return out;
      }
      const rc: number = await this.hj.writeXiaoyaoMacro(p.bytes, p.slot);
      if (rc !== 0) {
        out.fail = dev
          ? `映射已写入，但按键宏「${p.macro.name}」写入失败（槽位 ${p.slot}，返回码 ${rc}：` +
            `${XyConst.describeError(rc)}）`
          : `映射已写入，但按键宏「${p.macro.name}」没有写成功，请再试一次`;
        AppLog.warn('xy', `hub 按键宏写入失败（第 ${i + 1} 个，名称长度 ${p.macro.name.length}，槽位 ${p.slot}，rc=${rc}：` +
          `${XyConst.describeError(rc)}）`);
        return out;
      }
      out.written += 1;
      AppLog.info('xy', `hub 按键宏已写入 0x2100 槽位 ${p.slot}（第 ${i + 1} 个，${p.bytes.length} 字节）`);
    }
    return out;
  }

  private async writeMappingUsb(mapping: EditMapping, opts: DeviceWriteOptions,
    snap: ActiveDeviceSnapshot): Promise<DeviceWriteResult> {
    const result: DeviceWriteResult = new DeviceWriteResult();
    const dev: boolean = snap.developerMode;
    const screenMin: number = opts.screenMin;
    const profiled: EditMapping = this.profileForWrite(mapping, XyConst.SLOT_A, screenMin, snap);
    const issues: Array<string> = this.validateMapping(profiled, snap);
    if (issues.length > 0) {
      result.message = `无法写入：${issues[0]}`;
      return result;
    }
    try {
      MacroStore.normalizeLibraryOrder(profiled, snap.capability.macroSlotLimit);
      const cfg: XyConfig = EditCodec.toXy(profiled, screenMin);
      const blob: Uint8Array | null = YouyanProtocol.encodeParams(
        cfg, screenMin, snap.capability.packetCap, snap.capability.macroSlotLimit);
      if (blob === null) {
        result.message = '内容太长，已停止（避免写坏键盘）';
        return result;
      }
      if (blob.length > snap.capability.packetCap) {
        result.message = `编码后 ${blob.length} 字节，超过幽眼单包上限 ${snap.capability.packetCap}`;
        return result;
      }
      // Android zo.java:229-299：先写宏（1,18），成功后才写参数（1,16）。
      const plans: Array<MacroWritePlan> = MacroStore.plansForWrite(
        profiled, screenMin, snap.capability.macroSlotLimit, snap.capability.macroBufferCap);
      let macroCount: number = 0;
      for (let i = 0; i < plans.length; i++) {
        const p: MacroWritePlan = plans[i];
        if (p.bytes.length === 0 || p.bytes.length > snap.capability.macroByteLimit) {
          result.macroCount = macroCount;
          result.macroWritten = macroCount;
          result.message = `宏「${p.macro.name}」编码长度异常，已停止，未写入映射`;
          return result;
        }
        const mok: boolean = await this.usb.writeMacro(p.slot, p.bytes);
        if (!mok) {
          result.macroCount = macroCount;
          result.macroWritten = macroCount;
          result.message = `宏「${p.macro.name}」发送失败，已停止，未写入映射` +
            (macroCount > 0 ? `（此前已发送 ${macroCount} 个宏）` : '');
          return result;
        }
        macroCount++;
      }
      const ok: boolean = await this.usb.writeParams(blob);
      if (!ok) {
        result.macroCount = macroCount;
          result.macroWritten = macroCount;
        result.message = macroCount > 0
          ? `映射参数发送失败（USB 写入失败）；已先发送 ${macroCount} 个宏，设备可能处于“新宏 + 旧映射”的半状态，请重新发送整份配置。`
          : '发送映射失败（USB 写入失败）';
        return result;
      }
      // #106：afz.java:64-73——写参数后，仅 `version>=8.8.199 && mouse!=null` 时再发
      // `ahb`(1,20) 帧携带 mouse.attribute.resetTime（[v0,v1,v2,0] 24 位小端毫秒）。
      if (cfg.mouse !== null && XiaoyaoCodec.compareVersion(cfg.device, 8, 8, 199) >= 0) {
        try {
          const resetOk: boolean = await this.usb.writeMouseResetTime(cfg.mouse.resetTime);
          if (!resetOk) {
            AppLog.warn('xy', `USB 映射已写入，但鼠标回中延迟帧（1,20）发送失败（resetTime=${cfg.mouse.resetTime}）`);
          }
        } catch (re) {
          const resetErr = re as Error;
          AppLog.warn('xy', `USB 映射已写入，但鼠标回中延迟帧（1,20）异常（resetTime=${cfg.mouse.resetTime}）：${resetErr.message}`, re);
        }
      }
      result.mappingWritten = true;
      result.verified = false;
      result.macroCount = macroCount;
          result.macroWritten = macroCount;
      // #111：本地副本按「写入开始时捕获的 snap」保存（设备 key 来自 snap，不读 current）。
      // 即使写入期间 active 被切换（BLE 自动重连等），这次已成功写入该 USB 设备的映射也不能丢副本。
      const copy: LocalCopyResult = this.saveLocalMirror(profiled, snap);
      result.localCopyName = copy.name;
      result.localCopySaved = copy.ok;
      const base: string = `已发送到 ${snap.modelLabel.length > 0 ? snap.modelLabel : '幽眼'}（${blob.length} 字节）` +
        (macroCount > 0 ? `，宏 ${macroCount} 个` : '') + '。USB 无回读，请到游戏中验证';
      result.message = copy.ok
        ? `${base}；已保存本地副本「${copy.name}」，下次可继续微调。`
        : `${base}；本地副本保存失败（存储不可用），请先到「我的配置」手动保存一份。`;
      result.detail = `USB 写映射 ${blob.length} 字节，宏 ${macroCount} 个，本地副本 ${copy.ok ? copy.name : '保存失败'}`;
      result.ok = true;
      AppLog.info('xy', `hub ${result.detail}`);
      if (!copy.ok) {
        AppLog.warn('xy', 'USB 写入成功但本地副本保存失败，用户再次微调会没有基线');
      }
      return result;
    } catch (e) {
      if (XiaoyaoCodec.lastEncodeTruncated) {
        result.message = '内容太长，已停止（避免写坏键盘）';
      } else {
        const err = e as Error;
        result.message = `发送异常：${err.message}`;
        AppLog.warn('xy', `hub USB 写入异常：${err.message}`, e);
      }
      return result;
    }
  }

  // ──────────────────────────────────────── 本地副本（D4 无回读 → 写后自动存）

  private static pad2(n: number): string {
    return n < 10 ? '0' + n : `${n}`;
  }

  /**
   * 本地副本名：D4 · 当前配置 · 12-18 13-02（首次生成后持久化，后续更新复用同一份）。
   * 注意：EditStore 的合法文件名拒绝半角冒号，所以时间用 `-` 分隔，不能用 `13:02`。
   */
  private mirrorTitleBase(model: string): string {
    const d: Date = new Date();
    const stamp: string = `${DeviceHub.pad2(d.getMonth() + 1)}-${DeviceHub.pad2(d.getDate())} ` +
      `${DeviceHub.pad2(d.getHours())}-${DeviceHub.pad2(d.getMinutes())}`;
    let base: string = `${model.length > 0 ? model : DeviceHub.D4_LABEL} · 当前配置 · ${stamp}`;
    if (base.length > 60) {
      base = base.substring(0, 60);
    }
    return base;
  }

  private newMirrorName(model: string): string {
    const base: string = this.mirrorTitleBase(model);
    let name: string = base;
    let n: number = 2;
    while (EditStore.load(name) !== null && n < 100) {
      name = `${base}（${n}）`;
      n++;
    }
    return name;
  }

  /**
   * 本地副本的持久化 key：优先 deviceType + USB 序列号（同一型号的两台 D4 不会互相覆盖）；
   * 序列号读不到时退回 deviceType（此时同型号共用一份，文档已注明该限制）。
   */
  private mirrorKeyFor(snap: ActiveDeviceSnapshot): string {
    const typeKey: number = snap.type >= 0 ? snap.type : YouyanConst.DEVICE_TYPE_USB;
    const acc = snap.usb.accessory;
    let serial: string = acc === null ? '' : acc.serialNumber;
    if (serial.length > 0) {
      serial = serial.replace(/[^A-Za-z0-9]/g, '');
    }
    return serial.length > 0 ? `${typeKey}_${serial}` : `${typeKey}`;
  }

  /**
   * #93：本地副本按 (设备, 游戏) 隔离的存储 key。此前只有 <设备> 一个 key，给另一个游戏写入
   * 会覆盖同名文件并把旧游戏的副本从「我的配置」移走。game 取 canonical 包名；空 = 未归类。
   */
  private mirrorSlotKeyFor(snap: ActiveDeviceSnapshot, game: string): string {
    const g: string = game.trim();
    let safe: string = g.length > 0 ? g.replace(/[^A-Za-z0-9._-]/g, '_') : '';
    if (safe.length > 80) {
      safe = safe.substring(0, 80);
    }
    return `${this.mirrorKeyFor(snap)}_g_${safe}`;
  }

  /** 当前已存在、可继续微调的本地副本名（无则空串） */
  localMirrorName(): string {
    const snap: ActiveDeviceSnapshot = this.current;
    if (!snap.connected || snap.kind !== LinkKind.USB || snap.type < 0) {
      return '';
    }
    // #135B：只做指针字符串比较，不在渲染路径 EditStore.load(name) 读盘+JSON.parse。
    return SettingsStore.getDeviceMirrorName(this.mirrorKeyFor(snap));
  }

  /**
   * #178：写入时间戳的后缀。复用 SettingsStore 已有的按设备 key 的 get/set 接口存本地时间文本
   * （SettingsStore 不在本次写作用域内，故不改它新增专用 API）。
   */
  private static readonly APPLIED_AT_SUFFIX: string = '__applied_at';

  /** #94：上次写入记录的设备维度 key（BLE 用 deviceId，USB 用 type_serial；避免 K3/D4 串显） */
  private appliedPlanKeyFor(snap: ActiveDeviceSnapshot): string {
    if (snap.kind === LinkKind.BLE) {
      const id: string = snap.ble.deviceId.length > 0 ? snap.ble.deviceId : snap.name;
      return id.length > 0 ? `ble_${id}` : '';
    }
    if (snap.kind === LinkKind.USB) {
      return `usb_${this.mirrorKeyFor(snap)}`;
    }
    return '';
  }

  /**
   * #94/#178：该设备「上次由本应用写入」的方案名称（按设备维度存储，K3 写 A / D4 写 B 互不影响）。
   * 这是本 App 的写入记录、不是设备回读：在键盘上用 Win+Alt 切档或别的设备写入都不会更新它。
   * 空串 = 该设备从未由本应用写入过 → 首页显示「未记录」，不再伪造「配置 1」。
   */
  currentAppliedPlanName(): string {
    const snap: ActiveDeviceSnapshot = this.current;
    if (!snap.connected) {
      return '';
    }
    return SettingsStore.getLastAppliedPresetNameFor(this.appliedPlanKeyFor(snap));
  }

  /**
   * #178：该设备上次由本应用写入的本地时间文本（YYYY-MM-DD HH:mm；无记录为空串）。
   */
  currentAppliedPlanTimeText(): string {
    const snap: ActiveDeviceSnapshot = this.current;
    if (!snap.connected) {
      return '';
    }
    const key: string = this.appliedPlanKeyFor(snap);
    if (key.length === 0) {
      return '';
    }
    return SettingsStore.getLastAppliedPresetNameFor(key + DeviceHub.APPLIED_AT_SUFFIX);
  }

  /**
   * 写入成功后记录该设备「上次由本应用写入」的方案名与本地时间（#178）。
   * AppStorage 的全局键仅为首页提供「刚发生过写入」的刷新信号；展示值始终按设备 key 从 store 读。
   */
  rememberAppliedPlan(label: string): void {
    try {
      const key: string = this.appliedPlanKeyFor(this.current);
      if (key.length > 0) {
        SettingsStore.setLastAppliedPresetNameFor(key, label);
        const d: Date = new Date();
        const stamp: string = `${d.getFullYear()}-${DeviceHub.pad2(d.getMonth() + 1)}-${DeviceHub.pad2(d.getDate())} ` +
          `${DeviceHub.pad2(d.getHours())}:${DeviceHub.pad2(d.getMinutes())}`;
        SettingsStore.setLastAppliedPresetNameFor(key + DeviceHub.APPLIED_AT_SUFFIX, stamp);
      }
      AppStorage.setOrCreate<string>('last_applied_preset', label);
    } catch (e) {
      AppLog.warn('ui', '记录上次由本应用写入的方案失败', e);
    }
  }

  /** 该名字是否是当前 USB 设备的自动本地副本（「我的配置」徽标用） */
  isLocalMirrorName(name: string): boolean {
    if (name.length === 0) {
      return false;
    }
    return name === this.localMirrorName();
  }

  private saveLocalMirror(profiled: EditMapping, snap: ActiveDeviceSnapshot): LocalCopyResult {
    const out: LocalCopyResult = new LocalCopyResult();
    const typeKey: number = snap.type >= 0 ? snap.type : YouyanConst.DEVICE_TYPE_USB;
    const mirrorKey: string = this.mirrorKeyFor(snap);
    const slotKey: string = this.mirrorSlotKeyFor(snap, profiled.game);
    const model: string = snap.modelLabel.length > 0 ? snap.modelLabel : DeviceHub.D4_LABEL;
    let oldName: string = SettingsStore.getDeviceMirrorName(slotKey);
    let oldMap: EditMapping | null = oldName.length > 0 ? EditStore.load(oldName) : null;
    // 复核 P1：「更改所属游戏」后旧槽指针可能指向已归另一个游戏的文件。
    // 只有文件当前仍属于本次写入的游戏才复用/删除它，否则清空 oldName（不删别人的存档）。
    if (oldName.length > 0 && (oldMap === null || oldMap.game !== profiled.game)) {
      oldName = '';
      oldMap = null;
    }
    if (oldName.length === 0) {
      // 迁移上一版只有 <设备> 一份的副本：同一游戏则接着更新；
      // 属于别的游戏则先把它登记回所属游戏的槽（P3），避免之后写该游戏时重复新建。
      const legacy: string = SettingsStore.getDeviceMirrorName(mirrorKey);
      if (legacy.length > 0) {
        const lm: EditMapping | null = EditStore.load(legacy);
        if (lm !== null && lm.game === profiled.game) {
          oldName = legacy;
        } else if (lm !== null) {
          const legacySlot: string = this.mirrorSlotKeyFor(snap, lm.game);
          const prevSlotName: string = SettingsStore.getDeviceMirrorName(legacySlot);
          if (prevSlotName.length === 0 || EditStore.load(prevSlotName) === null) {
            SettingsStore.setDeviceMirrorName(legacySlot, legacy);
          }
        }
      }
    }
    // #93：时间戳随写入刷新：同一分钟复用同名覆盖，跨分钟生成新名并把旧名字文件移除（不新增堆积）。
    const base: string = this.mirrorTitleBase(model);
    let name: string;
    if (oldName.length > 0 && (oldName === base || oldName.startsWith(`${base}（`))) {
      name = oldName;
    } else {
      name = this.newMirrorName(model);
    }
    const copy: EditMapping = EditCodec.clone(profiled);
    copy.title = name;
    copy.desc = DeviceHub.MIRROR_DESC;
    copy.deviceType = typeKey;
    copy.slot = XyConst.SLOT_A;
    const ok: boolean = EditStore.save(name, copy);
    if (ok) {
      if (oldName.length > 0 && oldName !== name) {
        try {
          EditStore.remove(oldName);
        } catch (e) {
          AppLog.warn('hub', `清理旧本地副本失败（${oldName}）`, e);
        }
      }
      SettingsStore.setDeviceMirrorName(slotKey, name);
      // 这个 key 作为“最近一次写入的副本”指针（首页「微调当前键位」沿用）。
      SettingsStore.setDeviceMirrorName(mirrorKey, name);
      AppLog.info('hub', `已保存当前设备本地副本：${name}（${copy.controls.length} 控件，游戏 ${copy.game || '未归类'}）`);
      out.ok = true;
      out.name = name;
    }
    return out;
  }

  private static bytesToHex(bytes: Uint8Array): string {
    let s: string = '';
    for (let i = 0; i < bytes.length; i++) {
      const h: string = bytes[i].toString(16).toUpperCase();
      s += (h.length < 2 ? '0' + h : h) + (i === bytes.length - 1 ? '' : ' ');
    }
    return s;
  }
}
