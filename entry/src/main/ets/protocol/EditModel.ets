/**
 * 映射编辑器的数据模型（**纯数据**：不含文件 IO、不含设备编码、不含 UI 状态）。
 *
 * 分工：
 * - 本文件：可编辑模型（`EditControl` / `EditMapping`），供 UI 直接改字段 + 直接 `@State` 持有。
 * - `protocol/EditCodec.ets`：与设备模型（`XyConfig`）/预设 JSON 的双向转换、校验、摘要。
 * - `common/EditStore.ets`：本地 JSON 持久化（`filesDir/mappings/<name>.json`，版本号 `v:1`）。
 *
 * ═══════════════ 单位约定（与 `protocol/XiaoyaoModel.ets` 文件头结论一致，不做二次缩放）═══════════════
 * 1. 点位 `x/y/endX/endY/points[].x/y` = **5760×3240 设计坐标系**原值（`XY_WIDTH_PRECISION`×`XY_HEIGHT_PRECISION`），
 *    不做屏幕像素换算。依据：`KeyBean.getOriginX/Y`、`DirectionBean/MouseBean/MotionBean.getOriginCenterX/Y`
 *    （见 `XiaoyaoModel.ets` 文件头「单位结论 1」）。
 * 2. 半径 `r` = **屏幕物理像素 px**（方向盘/摇杆/type3 共用）。依据：`DragViewContainer.java:997 setR(getRadius())`、
 *    `DragViewItem.java:487-489 this.p = getMeasuredWidth()/2`。**编码时才由 `XiaoyaoCodec.rScaled(r, screenMin)`
 *    换算成设备单位（短边=3240）**，本模型里绝不能再乘/除 `3240/screenMin`，否则二次缩放
 *    （`EditCodec.toXy` 明确不缩放，`EditCodec.fromXy` 对解码回读的「设备单位半径」只做一次归一化）。
 * 3. `freq` = 连发档位 0..10；`upmouse` 0/1/2；`mobaController` 0/1；`switchKey`/`macroId` = 内部键码 / 宏 id（无量纲）。
 * 4. `keyRaw` = **内部键码（`HjKeyEvent` 域）**，与预设 JSON 的 `keyCode` 同域，0 = 未绑定（`MappingConst.KEY_RAW_UNBOUND`）。
 *
 * `uid` 是**本地编辑用**的稳定 id（`'k1'`、`'m1'`…），不落设备包、不参与 `XyConfig`；新增/删除控件后由
 * `EditCodec.nextUid` 递增生成，保证同一份映射内唯一（UI 列表 `ForEach` 的 key 可直接用它）。
 */
import { XyDirection, XyMotion, XyMouse, XyPoint } from './XiaoyaoModel';
import { MacroDef } from './MacroModel';

/**
 * 一个可编辑控件（按键类）。
 * 字段与原版 `KeyBean` 的逍遥模式子集一一对应，另有 `uid`/`label` 两个纯编辑器字段。
 */
export class EditControl {
  /** 稳定 id（如 'k1'、'm1'），本地编辑用；不写设备包 */
  uid: string = '';
  /** KeyBean.type（1/3/7/8/10/13/17/20/23 会被编码器序列化，其余类型不产生字节） */
  type: number = 1;
  /** 内部键码（HjKeyEvent 域），0=未绑定 */
  keyRaw: number = 0;
  /** 5760×3240 设计坐标（控件中心） */
  x: number = 0;
  /** 5760×3240 设计坐标（控件中心） */
  y: number = 0;
  /** 拖拽类（type10/移动）终点 x（设计坐标） */
  endX: number = 0;
  /** 拖拽类（type10/移动）终点 y（设计坐标） */
  endY: number = 0;
  /** 半径：**屏幕像素**（编码时由 XiaoyaoCodec.rScaled 缩放） */
  r: number = 0;
  /** 连击频率 0..10 */
  freq: number = 0;
  /** 抬起时是否放掉鼠标左键：0/1/2 */
  upmouse: number = 0;
  /** MOBA 施法控制量（仅 type3 写包，==1 写 1，其余写 0） */
  mobaController: number = 0;
  /**
   * 说明：原版 KeyBean 还有 yaqiang（压枪力度）、downupDelay（抬起延迟）、resetMotion（重置摇杆）
   * 三个字段，但它们在逍遥模式各 *Utman 面板里的容器在 XML 中为 `visibility="gone"` 且
   * 代码从不设为可见（NormalUtman/LocalMUtman/DoubleClickUtman 的 setVisibility 调用已逐个核对），
   * 即原版 UI 上不可编辑；且逍遥模式不进 acd 主包（仅 abw.e() 在 type20 时取 support 写 0x2011）。
   * 故本仓不建这三个字段，避免死代码。
   */
  /** 辅助射击切换键（内部键码，仅 type20） */
  switchKey: number = 0;
  /** 按键宏 id（仅 type23；兼容旧单宏字段，等于 macroIds[0]） */
  macroId: number = 0;
  /** #105：多宏绑定（`macroAttributes[]`，`getMacroIds()`）；非空时优先于 macroId */
  macroIds: Array<number> = [];
  /** #103：type26（TYPE_FIREKEY_CHANGE）三段延迟（编码写累加值） */
  deltaTime1: number = 0;
  deltaTime2: number = 0;
  deltaTime3: number = 0;
  /** 分身触点（设计坐标，type8 用） */
  points: Array<XyPoint> = [];
  /** 展示名（如「开火」「左摇杆」） */
  label: string = '';

  // ── 设备回读回显字段（#3 往返保真；与 `XyKey` 同名字段一一透传，编码器优先用它们）──
  /**
   * type20 强制写 mode16（`zc.java:106-111` 的「不支持 repeatSupport」形态）。
   * 解码得到，编辑/写回必须原样保留，否则同机型重编码会变字节。
   */
  forceNoRepeat: boolean = false;
  /** 解码回显：原样周期字节（`-1` = 由 freq 换算，`zc.java:236-238`） */
  periodRaw: number = -1;
  /** 解码回显：宏槽位下标（`>=0` 时编码直接写该下标，`zc.java:197-209`） */
  macroIndex: number = -1;
  /** #105 解码回显：同一键的多个宏槽位（多个 [136] 引用合并）；非空时优先于 macroIndex */
  macroIndexes: Array<number> = [];
  /**
   * 宏是否有效（`zo.java:259-265`）：true = 本键的宏在宏库里**存在且有动作** → 占槽并写 `[136][key][idx]`；
   * false = 不占槽、不写 136 记录。回读得到的 type23 默认 false，但保留 `macroIndex>=0` 时编码器
   * 仍按显式槽位原样写回（见 XiaoyaoCodec.macroSlot）；新增绑定由 EditorPage/MacroStore 维护本字段。
   */
  macroValid: boolean = false;
  /** 解码回显：type20 switchKey 实际写入的设备字节（`-1` = 按 switchKey 查 k 表） */
  switchKeyDevice: number = -1;
  /** 解码回显：switchKey 前缀形态为鼠标键（`81 01 k 84`）还是键盘（`84 k 84`） */
  switchKeyMouseForm: boolean = false;
  /** 解码回显：半径已是设备单位（短边=3240），编码时直接写 `rDevice`，不再按 px 缩放 */
  hasRDevice: boolean = false;
  /** 解码回显：设备单位的半径（`hasRDevice=true` 时编码写它；`r` 仅供 UI 展示） */
  rDevice: number = 0;
  /** type20 的 4 字节 support1..4（`KeyBean.attribute.support`；`abw.e()` 取第一个 type20 的这 4 字节） */
  support1: number = 0;
  support2: number = 0;
  support3: number = 0;
  support4: number = 0;
}

/**
 * 一份可编辑映射：等价于逍遥模式的一份写入配置（`XyConfig`）+ 编辑器元信息。
 * `direction` / `mouse` / `motions` 是三个特殊控件，直接作为字段持有（与 `XyConfig` 同构）。
 * 半径有两套表达：`r` 是**屏幕像素 px**（UI 拖拽/绘制用）；若来自设备回读，`hasRDevice=true` 且
 * `rDevice` 是设备单位原值。`fromXy` 同时保留两者，`toXy` 原样透传回 `XyKey/XyDirection/XyMotion`，
 * 编码器在 `hasRDevice=true` 时直接写 `rDevice`（避免 px→设备单位双向 trunc 漂移）。
 * **UI 改动半径时必须由调用方清掉 `hasRDevice=false, rDevice=0`**（EditorPage 负责），否则编码仍用旧 rDevice。
 */
export class EditMapping {
  /** 映射标题（保存/列表展示用；不写设备包 —— 设备包头 32 字节是常量占位） */
  title: string = '我的映射';
  /** 数据描述（本地存档用；对应安卓 dragv_setting_save 的描述输入 →
   *  `save_data_description` → 数据库记录的 desc 字段。不写设备包） */
  desc: string = '';
  /** 游戏包名（可为空；不写设备包，仅用于列表/匹配） */
  game: string = '';
  /** 编码目标设备型号（`XyDeviceProfile.deviceType`，K3=6；==4 时编码器不写鼠标段） */
  deviceType: number = 6;
  /** 编码目标设备固件主版本（`XyDeviceProfile.versionMajor`，默认 8 = 按最新固件能力拼包） */
  firmwareMajor: number = 8;
  /** 编码目标设备固件次版本（`XyDeviceProfile.versionMinor`，默认 5） */
  firmwareMinor: number = 5;
  /** 编码目标设备固件 git 版本（`XyDeviceProfile.versionGit`，默认 884；真实值由 EditorPage 按连接设备同步） */
  firmwareGit: number = 884;
  /** 写入策略码（`XyDeviceProfile.strategyCode`，0=Utman/acv；非 0 会让 `supportRepeatSupport` 直接 false） */
  strategyCode: number = 0;
  /** 宽高比（`16:9` / `18:9` / `19.5:9`，来自预设行前缀，编辑器筛选/展示用） */
  ratio: string = '16:9';
  /** gameId（包头第 5 字节，0..255） */
  gameId: number = 0;
  /** 槽位：A=1 / M=2 */
  slot: number = 1;
  /** 屏幕短边像素（编码目标；`XiaoyaoCodec.encode` 的 screenMin） */
  screenMin: number = 1080;
  /** 方向盘，null = 无该控件（编码不写该段） */
  direction: XyDirection | null = null;
  /** 鼠标/视角，null = 无该控件 */
  mouse: XyMouse | null = null;
  /** 摇杆集合，空数组 = 无该控件 */
  motions: Array<XyMotion> = [];
  /** 按键控件集合（顺序即编码顺序） */
  controls: Array<EditControl> = [];
  /**
   * 按键宏库（`MacroUtmanBean[]`，应用侧数据；对齐 Android `touchdata/<pkg>/macro/macro_touch.d`）。
   * 不进 0x2102 映射包；保存到外设时按 type23 按键顺序收集（zo.java:255-265），逐个编码写 0x2100。
   * 本地存档 JSON 字段 `macros`；旧档缺省 []。由 `protocol/MacroStore.ets` 维护。
   */
  macros: Array<MacroDef> = [];
  /** 全局「连点键」开关（#100：新基准默认 0 = 不写尾；仅 >0 且固件≥8.2.844 才写） */
  repeatSwitch: number = 0;
  /**
   * 重复点击尾里**实际写入的设备字节**（#52A；对应 `XyConfig.repeatSwitchDevice`，编码器优先用它）。
   * `-1` = 无回显，按 `repeatSwitch` 查 `k.java` 表；`>=0` 时编码器原样写该字节。
   * 回读得到的值必须原样透传：`repeatSwitch=10(L3)/13(R3)` 时 `keyToDevice` 未收录，设备里存的是
   * `84 00 85`；若丢掉这个回显，`fromXy→toXy→encode` 会改写成 `84 6A 85`。
   * 用户在编辑器重新捕获开关键时应由调用方清回 `-1`（EditorPage 负责，见 #52B）。
   */
  repeatSwitchDevice: number = -1;
  /** #101：全局辅助射击切换键（`GlobalConfigBean.supportFireSwitch`，默认 0）；>0 且固件≥8.1.777 写全局尾 */
  supportFireSwitch: number = 0;
  /**
   * 设备回读/桥接的 4 字节 support 回显（写尾包 0x2011 用）。
   * 权威来源是各控件的 `support1..4`：`EditCodec.toXy` 与 `XiaoyaoCodec.encode` 都按
   * 「第一个 type20 控件的 support1..4」重新推导（`abw.e():105-114`），本字段仅用于展示/旧存档迁移。
   */
  support: Uint8Array = new Uint8Array(4);
  /** 最后修改时间（毫秒；`EditStore.save` 会刷新它，`list()` 按其倒序） */
  updatedAt: number = 0;
}
