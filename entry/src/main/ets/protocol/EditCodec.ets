/**
 * 映射编辑器的编解码层：**可编辑模型（`EditMapping`）↔ 设备写入模型（`XyConfig`）/ 原版预设**，
 * 外加控件增删查、校验与摘要。纯函数式静态工具类，无状态（可重入），不碰文件 IO。
 *
 * 依赖（均为只读文件，本层不改动它们）：
 * - `protocol/XiaoyaoModel.ets`：`XyConfig`/`XyKey`/`XyDirection`/`XyMouse`/`XyMotion`/`XyPoint`/`XyDeviceProfile`
 * - `protocol/XiaoyaoCodec.ets`：`XyOp`（控件类型常量）；缩放由调用方交给 `XiaoyaoCodec.encode`
 * - `protocol/XyPresetBridge.ets`：`fromDotText`（预设 → `XyConfig`）、`defaultProfile`（默认设备画像）
 * - `mapping/MappingTypes.ets`：`MappingConst`（宽高比枚举、设备号段、`keyRaw=0` 约定）
 *
 * ══════════════ 三条硬约定（与任务要求逐条对应，勿"优化"）══════════════
 * 1. **半径 r 的单位是屏幕像素 px，本层不做任何缩放。**
 *    `toXy` 把 `EditControl.r` / `direction.r` / `motions[].r` 原样写进 `XyKey.r` / `XyDirection.r` / `XyMotion.r`
 *    且 `hasRDevice=false`，由 `XiaoyaoCodec.encode` 内部的 `rScaled(r, screenMin)` 做唯一一次换算
 *    （`BaseBean.transformRForDirection`：`r*3240/min(W,H)`）。若本层再乘/除，就是二次缩放。
 *    `fromXy` 只在 **解码回读**（`hasRDevice=true`，半径已是设备单位、短边=3240）时做一次逆向归一化
 *    `r_px = rDevice*screenMin/3240`，把模型统一回 px 域（否则 UI 画不出正确半径、再编码会丢值）。
 * 2. **坐标是 5760×3240 设计坐标原值**（`XY_WIDTH_PRECISION`/`XY_HEIGHT_PRECISION`），不做像素换算。
 * 3. **往返不改语义**：`fromXy(toXy(m))` 保持控件数量/类型/坐标/keyRaw/endX/endY/r/freq/upmouse/points 不变，
 *    并保留 #3 的设备回显字段（`forceNoRepeat/periodRaw/macroIndex/macroValid/switchKeyDevice/
 *    switchKeyMouseForm/hasRDevice/rDevice`，以及 direction/motion 的 `hasRDevice/rDevice` 与
 *    type20 的 `support1..4`）；`uid` 允许按序号重新生成；`title`/`ratio`/`game`/`screenMin`/`updatedAt`
 *    是纯编辑器字段（`XyConfig` 里没有对应字段，不会跟着往返）。
 *    `screenMin` 参数会被用来同步 `m.screenMin`（唯一副作用，见 `toXy` 注释）；设备画像四字段
 *    （`deviceType/firmwareMajor/firmwareMinor/firmwareGit/strategyCode`）经 `cfg.device` 往返。
 * 4. **support 推导**：`XyKey.support1..4` 是权威来源；`toXy` 与 `XiaoyaoCodec.encode` 都按
 *    `abw.e():105-114` 从「第一个 type==20 按键」推导 `cfg.support`，不信任调用方直接塞给
 *    `EditMapping.support` 的值（该字段只作回显/旧存档迁移）。
 */
import { MappingConst } from '../mapping/MappingTypes';
import {
  XY_HEIGHT_PRECISION,
  XY_WIDTH_PRECISION,
  XyConfig,
  XyDeviceProfile,
  XyDirection,
  XyKey,
  XyMotion,
  XyMouse,
  XyPoint
} from './XiaoyaoModel';
import { XiaoyaoCodec, XyOp } from './XiaoyaoCodec';
import { XyBridgeResult, XyPresetBridge } from './XyPresetBridge';
import { EditControl, EditMapping } from './EditModel';
import { MacroStore } from './MacroStore';

/** 本层用到的取值域常量（禁止在业务代码里散落裸数字） */
export class EditConst {
  /** 槽位 A=1 / M=2（`XyConfig.slot` 注释、`acc.java:20`） */
  static readonly SLOT_A: number = 1;
  static readonly SLOT_M: number = 2;
  /** gameId 只有 1 字节（`acc.java:22`） */
  static readonly GAME_ID_MAX: number = 255;
  /** 默认编码目标机型：K3（`XyPresetBridge.defaultProfile()` 同值） */
  static readonly DEVICE_TYPE_DEFAULT: number = 6;
  /** `deviceType==4` 时编码器整段不写鼠标（`hjdevice/a.java:146-149`） */
  static readonly DEVICE_TYPE_NO_MOUSE: number = 4;
  /** `KeyBean.type` 取值域 1..27（#103：新基准 1.30.3.3326 新增 24/26/27） */
  static readonly TYPE_MIN: number = 1;
  static readonly TYPE_MAX: number = 27;
  /** `KeyBean.TYPE_MOVE`（拖拽类，需要第二点） */
  static readonly TYPE_MOVE: number = 2;
  /** 连发档位上限（`zc.java:236-238` 的交互域 0..10） */
  static readonly FREQ_MAX: number = 10;
  /** 默认屏幕短边像素（与 `XyPresetBridgeTest`/`XiaoyaoSelfTest` 一致的测试档位） */
  static readonly SCREEN_MIN_DEFAULT: number = 1080;
  /** `abw.e()` 的 4 字节 support */
  static readonly SUPPORT_LEN: number = 4;
  /** `upmouse` 取值域 0/1/2（`zc.java:77/159/181/197`） */
  static readonly UPMOUSE_MAX: number = 2;
  /** 静步开关「开」（`DirectionBean.SLOWLY_MOVE_ON`） */
  static readonly WALK_ON: number = 1;
  /** uid 前缀：按键 / 摇杆 / 方向盘 / 鼠标（`EditCodec.nextUid` 用） */
  static readonly UID_KEY: string = 'k';
  static readonly UID_MOTION: string = 'm';
  static readonly UID_DIRECTION: string = 'd';
  static readonly UID_MOUSE: string = 'mo';
  /** 默认标题 / 默认宽高比 */
  static readonly TITLE_DEFAULT: string = '我的映射';
  static readonly RATIO_DEFAULT: string = '16:9';
  /**
   * `acd/aca/ace/acf` 会真正序列化的 9 种 `KeyBean.type`（`zc.java:73-223`）。
   * 其余类型可以编辑、可以保存，但**不产生字节**（记录数仍按原版各 +1）。
   */
  static readonly SERIALIZED_TYPES: Array<number> = [
    XyOp.TYPE_NORMAL, XyOp.TYPE_MOBA_NORMAL, XyOp.TYPE_MOBA_CUSTOM, XyOp.TYPE_MOBA_NORMAL_MOUSE,
    XyOp.TYPE_MOBA_CUSTOM_MOUSE, XyOp.TYPE_AUTO_CLICK, XyOp.TYPE_MUTIPOINT,
    XyOp.TYPE_DOUBLE_POINT, XyOp.TYPE_KEEP_MOUSE, XyOp.TYPE_CLICK, XyOp.TYPE_FIREKEY_SUPPORT,
    XyOp.TYPE_MACRO_UTMAN, XyOp.TYPE_MACRO_STOP, XyOp.TYPE_FIREKEY_CHANGE, XyOp.TYPE_MOBA_CANCEL
  ];
  /** 必须绑定 `keyRaw` 才有意义（设备 usage 0 是无效键）的类型 */
  static readonly BOUND_TYPES: Array<number> = [
    XyOp.TYPE_NORMAL, XyOp.TYPE_MOBA_NORMAL, XyOp.TYPE_MOBA_CUSTOM, XyOp.TYPE_MOBA_NORMAL_MOUSE,
    XyOp.TYPE_MOBA_CUSTOM_MOUSE, XyOp.TYPE_AUTO_CLICK, XyOp.TYPE_MUTIPOINT,
    XyOp.TYPE_DOUBLE_POINT, XyOp.TYPE_KEEP_MOUSE, XyOp.TYPE_CLICK, XyOp.TYPE_FIREKEY_SUPPORT,
    XyOp.TYPE_MACRO_UTMAN, XyOp.TYPE_MACRO_STOP, XyOp.TYPE_FIREKEY_CHANGE, XyOp.TYPE_MOBA_CANCEL
  ];
  /**
   * 坐标历史容差：与预置层 `MappingConst.COORD_TOLERANCE_RATIO` 同一个 5%。
   * 出厂 18:9 样本里存在 `x=5952`（相对 5760 溢出 3.3%）这类历史数据，原版按 u16 原值编码、不拒绝。
   * `validate` 对超出 `max*(1+容差)` 的才计阻塞问题；落在 `[max, max*(1+容差)]` 的只由 `notes()` 提示。
   */
  static readonly COORD_TOLERANCE_RATIO: number = MappingConst.COORD_TOLERANCE_RATIO;
  /**
   * `zc.java:73-154` 鼠标键分支（`b(int) != 0`）真正会写字节的 type：
   * 1（普通点击）、10（双击）、17（点击）、20（辅助射击）、7（连续点击）、8（分身）。
   * 其余 type（3/13/23）在该分支落入 else 的 switch(7/8) 之外，不写任何字节（记录数仍 +1）。
   */
  static readonly MOUSE_BRANCH_TYPES: Array<number> = [
    XyOp.TYPE_NORMAL, XyOp.TYPE_DOUBLE_POINT, XyOp.TYPE_CLICK, XyOp.TYPE_FIREKEY_SUPPORT,
    XyOp.TYPE_AUTO_CLICK, XyOp.TYPE_MUTIPOINT, XyOp.TYPE_MACRO_STOP, XyOp.TYPE_FIREKEY_CHANGE,
    XyOp.TYPE_MOBA_CANCEL
  ];
  /**
   * `zc.java:155-224` 键盘分支真正会写字节的 type：1/3/10/13/17/23/7/8
   * （23 还要有宏槽，见既有「缺 macroId」规则；type20 在该分支不写任何字节）。
   */
  static readonly KEYBOARD_BRANCH_TYPES: Array<number> = [
    XyOp.TYPE_NORMAL, XyOp.TYPE_MOBA_NORMAL, XyOp.TYPE_MOBA_CUSTOM, XyOp.TYPE_MOBA_NORMAL_MOUSE,
    XyOp.TYPE_MOBA_CUSTOM_MOUSE, XyOp.TYPE_DOUBLE_POINT, XyOp.TYPE_KEEP_MOUSE,
    XyOp.TYPE_CLICK, XyOp.TYPE_MACRO_UTMAN, XyOp.TYPE_AUTO_CLICK, XyOp.TYPE_MUTIPOINT,
    XyOp.TYPE_MACRO_STOP, XyOp.TYPE_FIREKEY_CHANGE, XyOp.TYPE_MOBA_CANCEL
  ];
}

/** 编辑器模型与设备模型/预设之间的双向转换 + 控件操作 + 校验 */
export class EditCodec {
  /**
   * 上一次 `fromPresetText` 的失败原因（空串 = 成功）。
   * 与 `XiaoyaoCodec.lastEncodeTruncated` 同一风格：契约里的返回值不带错误通道，用静态回显补充，
   * 不改变返回类型。UI 侧：`const m = EditCodec.fromPresetText(...); if (m.controls.length === 0 &&
   * EditCodec.lastPresetError.length > 0) { 提示错误 }`。
   */
  static lastPresetError: string = '';
  /** 上一次 `fromPresetText` 的非致命问题（来自桥接层，最多 48 条） */
  static lastPresetWarnings: Array<string> = [];

  // ══════════════════════════════════════════════════════ 构造

  /** 空映射（默认 K3 画像 / A 槽 / 1080 短边 / 5760×3240 设计坐标） */
  static blank(): EditMapping {
    const m: EditMapping = new EditMapping();
    m.title = EditConst.TITLE_DEFAULT;
    m.game = '';
    m.deviceType = EditConst.DEVICE_TYPE_DEFAULT;
    m.ratio = EditConst.RATIO_DEFAULT;
    m.gameId = 0;
    m.slot = EditConst.SLOT_A;
    m.screenMin = EditConst.SCREEN_MIN_DEFAULT;
    m.direction = null;
    m.mouse = null;
    m.motions = [];
    m.controls = [];
    m.repeatSwitch = 0;
    m.repeatSwitchDevice = -1;
    m.support = new Uint8Array(EditConst.SUPPORT_LEN);
    m.updatedAt = 0;
    return m;
  }

  /** 深拷贝（UI「复制映射」用；所有子对象都新建，不共享引用） */
  static clone(m: EditMapping): EditMapping {
    const out: EditMapping = EditCodec.blank();
    out.title = m.title;
    out.desc = m.desc;
    out.game = m.game;
    out.deviceType = m.deviceType;
    out.firmwareMajor = m.firmwareMajor;
    out.firmwareMinor = m.firmwareMinor;
    out.firmwareGit = m.firmwareGit;
    out.strategyCode = m.strategyCode;
    out.ratio = m.ratio;
    out.gameId = m.gameId;
    out.slot = m.slot;
    out.screenMin = m.screenMin;
    out.repeatSwitch = m.repeatSwitch;
    out.repeatSwitchDevice = m.repeatSwitchDevice;
    out.supportFireSwitch = m.supportFireSwitch;
    out.support = EditCodec.supportCopy(m.support);
    out.updatedAt = m.updatedAt;
    if (m.direction !== null) {
      out.direction = EditCodec.directionToEdit(m.direction, m.screenMin);
    }
    if (m.mouse !== null) {
      out.mouse = EditCodec.mouseToEdit(m.mouse);
    }
    for (let i = 0; i < m.motions.length; i++) {
      out.motions.push(EditCodec.motionToEdit(m.motions[i], m.screenMin));
    }
    for (let i = 0; i < m.controls.length; i++) {
      out.controls.push(EditCodec.controlCopy(m.controls[i]));
    }
    // #82：按键宏库随 map 深拷贝（否则 syncDeviceProfile 的 clone 会丢宏；宏不参与设备映射字节）
    out.macros = MacroStore.cloneMacros(m.macros);
    return out;
  }

  // ══════════════════════════════════════════════════════ 设备模型 ↔ 编辑器模型

  /**
   * 设备写入模型 → 编辑器模型。
   * - 每个 `XyKey` 变成一个 `EditControl`（`uid = k1..kN`，顺序与 `keys` 一致）。
   * - `direction`/`mouse`/`motions` 各自转成新对象（不与入参共享引用）。
   * - 解码回读的「设备单位半径」（`hasRDevice=true`）用 `m.screenMin` 做一次逆向归一化成 px。
   * - `title`/`game`/`ratio` 用默认值（`XyConfig` 里没有这些字段）。
   */
  static fromXy(cfg: XyConfig, screenMin: number = EditConst.SCREEN_MIN_DEFAULT): EditMapping {
    const m: EditMapping = EditCodec.blank();
    m.slot = cfg.slot;
    m.gameId = cfg.gameId;
    m.repeatSwitch = cfg.repeatSwitch;
    m.repeatSwitchDevice = cfg.repeatSwitchDevice;
    m.supportFireSwitch = cfg.supportFireSwitch;
    m.support = EditCodec.supportCopy(cfg.support);
    m.deviceType = cfg.device.deviceType;
    // #5：设备画像（型号/固件/策略）从 cfg.device 回填，供 toXy 原样还原（编辑期间不丢真实设备档位）
    m.firmwareMajor = cfg.device.versionMajor;
    m.firmwareMinor = cfg.device.versionMinor;
    m.firmwareGit = cfg.device.versionGit;
    m.strategyCode = cfg.device.strategyCode;
    // 回读的设备单位半径需要按**真实短边**逆向归一化，否则换机后 r 会二次缩放
    m.screenMin = screenMin > 0 ? screenMin : EditConst.SCREEN_MIN_DEFAULT;
    m.updatedAt = Date.now();
    if (cfg.direction !== null) {
      m.direction = EditCodec.directionToEdit(cfg.direction, m.screenMin);
    }
    if (cfg.mouse !== null) {
      m.mouse = EditCodec.mouseToEdit(cfg.mouse);
    }
    for (let i = 0; i < cfg.motions.length; i++) {
      m.motions.push(EditCodec.motionToEdit(cfg.motions[i], m.screenMin));
    }
    for (let i = 0; i < cfg.keys.length; i++) {
      m.controls.push(EditCodec.keyToControl(cfg.keys[i], i, m.screenMin));
    }
    return m;
  }

  /**
   * 编辑器模型 → 设备写入模型（可直接交给 `XiaoyaoCodec.encode(cfg, screenMin)`）。
   *
   * `screenMin`：编码目标屏幕短边像素。**不参与 r 的换算**（r 仍是 px，缩放由编码器做）；
   * 唯一副作用：当 `screenMin > 0` 且与 `m.screenMin` 不同时，把 `m.screenMin` 同步成该档位，
   * 避免「保存的档位」与「实际编码/UI 半径绘制档位」不一致（原实现只算了 `eff` 却没用，属死代码）。
   * 传 0 或不传有效值时沿用 `m.screenMin`。
   *
   * 回显字段（#3）全部透传：`XyKey` 的 `periodRaw/macroIndex/macroValid/hasRDevice/rDevice/
   * switchKeyDevice/switchKeyMouseForm/forceNoRepeat`、`XyKey.support1..4`、direction/motion 的
   * `hasRDevice/rDevice`；编码器优先使用这些回显值以保证「读回→编辑→写回」逐字节一致。
   * 注意：UI 改动半径时必须在调用方清掉 `hasRDevice/rDevice`（EditorPage 负责），本层不猜。
   *
   * 设备画像（#5）：用 `XyPresetBridge.defaultProfile()` 作底，再覆盖 `m` 的
   * `deviceType/firmwareMajor/firmwareMinor/firmwareGit/strategyCode`。
   */
  static toXy(m: EditMapping, screenMin: number): XyConfig {
    if (screenMin > 0) {
      m.screenMin = screenMin;
    }
    const cfg: XyConfig = new XyConfig();
    cfg.slot = m.slot;
    cfg.gameId = m.gameId;
    cfg.repeatSwitch = m.repeatSwitch;
    cfg.repeatSwitchDevice = m.repeatSwitchDevice;
    cfg.supportFireSwitch = m.supportFireSwitch;
    const profile: XyDeviceProfile = XyPresetBridge.defaultProfile();
    profile.deviceType = m.deviceType;
    profile.versionMajor = m.firmwareMajor;
    profile.versionMinor = m.firmwareMinor;
    profile.versionGit = m.firmwareGit;
    profile.strategyCode = m.strategyCode;
    cfg.device = profile;
    if (m.direction !== null) {
      cfg.direction = EditCodec.directionToXy(m.direction);
    }
    if (m.mouse !== null) {
      cfg.mouse = EditCodec.mouseToXy(m.mouse);
    }
    for (let i = 0; i < m.motions.length; i++) {
      cfg.motions.push(EditCodec.motionToXy(m.motions[i]));
    }
    for (let i = 0; i < m.controls.length; i++) {
      cfg.keys.push(EditCodec.controlToKey(m.controls[i]));
    }
    // #8：support 由 keys 推导（第一个 type20 的 support1..4），与 abw.e() 一致；不信任 m.support 的旧值
    cfg.support = XiaoyaoCodec.deriveSupport(cfg.keys);
    return cfg;
  }

  // ══════════════════════════════════════════════════════ 预设 → 编辑器模型

  /**
   * 原版预设（`.d` 行 `型号/比例/标题/{JSON}` 或 custom.d 的 `型号/标题/{JSON}`，可多行；也支持
   * 纯 `ParamsBean` JSON）→ 编辑器模型。
   *
   * 行选择（#9，对齐 `aky.java:106-153`）：当传入了 `deviceType`（≥0）或合法 `ratio` 时，交给
   * `XyPresetBridge.fromDotTextAt` 按「custom 行优先 + 比例过滤后的 default 行」再按 device 选行；
   * 两者都没传（旧调用 `fromPresetText(text, gameId, slot)`）时保持兼容，取首个非空行（`fromDotText`）。
   * `deviceType` 同时作为编码目标机型写进 `m.deviceType`（合法范围 1..8 时；与 `XyPresetBridge` 的
   * 「预设适用机型不覆盖 profile」不同：这里传入的已是 UI 实测的当前设备类型）；`ratio` 与选中行的
   * 前缀比例回填到 `m.ratio`（3 段 custom 行没有比例，回落到调用方传入的 ratio / 默认值）。
   * 标题回填选中行的标题。
   *
   * 失败时返回 `blank()`（带 `slot`/`gameId` 头部信息），原因见 `EditCodec.lastPresetError`。
   */
  static fromPresetText(dotText: string, gameId: number, slot: number,
    deviceType: number = -1, ratio: string = ''): EditMapping {
    EditCodec.lastPresetError = '';
    EditCodec.lastPresetWarnings = [];
    const m: EditMapping = EditCodec.blank();
    m.slot = slot;
    m.gameId = gameId;
    const wantRatio: boolean = MappingConst.RATIOS.indexOf(ratio) >= 0;
    let res: XyBridgeResult;
    if (deviceType < 0 && !wantRatio) {
      res = XyPresetBridge.fromDotText(dotText, gameId, slot);
    } else {
      res = XyPresetBridge.fromDotTextAt(dotText, deviceType, ratio, gameId, slot);
    }
    if (!res.ok) {
      EditCodec.lastPresetError = res.error.length > 0 ? res.error : '预设解析失败（桥接层未给出原因）';
      EditCodec.lastPresetWarnings = res.warnings.slice(0);
      return m;
    }
    const built: EditMapping = EditCodec.fromXy(res.cfg);
    // 选中行的标题/比例回填（3 段 custom 行 res.presetRatio 为空 → 用调用方 ratio / 保持默认）
    if (res.presetTitle.length > 0) {
      built.title = res.presetTitle;
    }
    if (MappingConst.RATIOS.indexOf(res.presetRatio) >= 0) {
      built.ratio = res.presetRatio;
    } else if (wantRatio) {
      built.ratio = ratio;
    }
    if (deviceType >= MappingConst.DEVICE_MIN && deviceType <= MappingConst.DEVICE_MAX) {
      built.deviceType = deviceType;
    }
    EditCodec.lastPresetWarnings = res.warnings.slice(0);
    return built;
  }

  // ══════════════════════════════════════════════════════ 控件增删查

  /**
   * 生成同一份映射内唯一的 uid：`prefix` + (已有同前缀最大数字 + 1)。
   * 例：`nextUid(m, 'k')` → `'k1'`；已有 `k1/k3` → `'k4'`。前缀彼此不同（k/m/d/mo）故不会冲突；
   * 非「前缀 + 纯数字」的 uid 不参与计数（UI 手工改过的 uid 不会被覆盖）。
   */
  static nextUid(m: EditMapping, prefix: string): string {
    let max: number = 0;
    for (let i = 0; i < m.controls.length; i++) {
      const uid: string = m.controls[i].uid;
      if (uid.length <= prefix.length || uid.indexOf(prefix) !== 0) {
        continue;
      }
      const tail: string = uid.substring(prefix.length);
      if (!/^\d+$/.test(tail)) {
        continue;
      }
      const n: number = Number.parseInt(tail, 10);
      if (Number.isFinite(n) && n > max) {
        max = n;
      }
    }
    return `${prefix}${max + 1}`;
  }

  /**
   * 新增一个按键控件并返回它（已 push 进 `m.controls`，`uid` 由 `nextUid(m,'k')` 生成）。
   * 新控件 `keyRaw=0`（未绑定），UI 应随后让用户按一下手柄键来绑定；
   * `type=10`（一键两击）的终点先落在起点，方便直接拖；`type=8`（分身触点）先给 1 个点，保证可编码。
   */
  static addControl(m: EditMapping, type: number, x: number, y: number): EditControl {
    const c: EditControl = new EditControl();
    c.uid = EditCodec.nextUid(m, EditConst.UID_KEY);
    c.type = type;
    c.keyRaw = MappingConst.KEY_RAW_UNBOUND;
    c.x = x;
    c.y = y;
    c.endX = 0;
    c.endY = 0;
    if (type === XyOp.TYPE_DOUBLE_POINT || type === EditConst.TYPE_MOVE) {
      c.endX = x;
      c.endY = y;
    }
    c.r = 0;
    c.freq = 0;
    c.upmouse = 0;
    c.mobaController = 0;
    c.switchKey = 0;
    c.macroId = 0;
    c.macroIds = [];
    c.macroIndexes = [];
    c.deltaTime1 = 0;
    c.deltaTime2 = 0;
    c.deltaTime3 = 0;
    c.points = [];
    if (type === XyOp.TYPE_MUTIPOINT) {
      const p: XyPoint = new XyPoint();
      p.x = x;
      p.y = y;
      c.points.push(p);
    }
    c.label = EditCodec.typeName(type);
    m.controls.push(c);
    m.updatedAt = Date.now();
    return c;
  }

  /** 删除控件（按 uid）；删到了返回 true，没找到返回 false */
  static removeControl(m: EditMapping, uid: string): boolean {
    for (let i = 0; i < m.controls.length; i++) {
      if (m.controls[i].uid === uid) {
        m.controls.splice(i, 1);
        m.updatedAt = Date.now();
        return true;
      }
    }
    return false;
  }

  /** 查控件（按 uid）；找不到返回 null（契约要求，UI 需判空） */
  static findControl(m: EditMapping, uid: string): EditControl | null {
    for (let i = 0; i < m.controls.length; i++) {
      if (m.controls[i].uid === uid) {
        return m.controls[i];
      }
    }
    return null;
  }

  // ══════════════════════════════════════════════════════ 校验 / 摘要

  /**
   * 返回人类可读的问题列表（空数组 = 没有发现问题）。
   * 覆盖：坐标越界（0..5760 / 0..3240，**≤5% 历史容差**：`MappingConst.COORD_TOLERANCE_RATIO`，
   *       例如 18:9 出厂预置 x=5952 不阻塞、由 `notes()` 提示）、r<0、type 非法、freq 越界、
   *       type8 无 points、type23 空壳（macroId<=0 且无宏数据、无回读 macroIndex）、type 不产生字节、
   *       未绑定按键、**acd 分支不兼容**（鼠标键分支只吃 1/10/17/20/7/8，键盘分支只吃 1/3/10/13/17/23/7/8）、
   *       **键盘分支 keyToDevice=0**（会写 usage 0，如手柄 L3=10）、uid 缺失/重复、
   *       槽位/gameId/设备型号/screenMin/support 非法、type13 缺 mouse、空映射。
   * 不阻塞但值得提示的（无宏库的 preset type23、非首个 type20 的 support、≤5% 容差坐标见 notes）。
   * 说明：出厂预设（type 1/10/13 + direction + mouse）过校验是**零问题**的 —— 比如单点控件的
   *       `endX=-101` 哨兵不会被误报（`endX/endY` 只对拖拽类 type10/type2 校验）。
   * 分支依据：`zc.java:27-49` 的 b(int)（25/26/34..38 → 鼠标分支；27 不在内 → 键盘分支）、
   *       `zc.java:73-154` 鼠标分支各 type、`zc.java:155-224` 键盘分支各 type、
   *       `k.java#a(int)`（未收录返回 SparseIntArray 默认 0）。
   */
  static validate(m: EditMapping, allowMacroOnMouseKey: boolean = false): Array<string> {
    const issues: Array<string> = [];
    const w: number = XY_WIDTH_PRECISION;
    const h: number = XY_HEIGHT_PRECISION;
    if (m.slot !== EditConst.SLOT_A && m.slot !== EditConst.SLOT_M) {
      issues.push(`槽位非法：slot=${m.slot}（A=1 / M=2）`);
    }
    if (!Number.isFinite(m.gameId) || m.gameId < 0 || m.gameId > EditConst.GAME_ID_MAX) {
      issues.push(`gameId 越界：${m.gameId}（合法 0..${EditConst.GAME_ID_MAX}）`);
    }
    // 幽眼 USB：deviceType = 259 = 3 | 256（Android `HJDevice(ajp)` 固定 259；`isUsbDevice()` 看 256 位）。
    // 1..8 是 BLE 型号号段；USB 位在 `XiaoyaoCodec.encode` 里决定追加 F0 00 尾，因此这里放行 259。
    const usbDevice: boolean = (m.deviceType & 256) !== 0;
    if (!Number.isFinite(m.deviceType) || (m.deviceType < MappingConst.DEVICE_MIN ||
      m.deviceType > MappingConst.DEVICE_MAX) && !usbDevice) {
      issues.push(`设备型号越界：deviceType=${m.deviceType}（合法 ${MappingConst.DEVICE_MIN}..${MappingConst.DEVICE_MAX}，或 USB 259）`);
    } else if (m.deviceType === EditConst.DEVICE_TYPE_NO_MOUSE && m.mouse !== null) {
      issues.push('deviceType=4：编码器整段不写鼠标段，当前 mouse 控件会被丢弃');
    }
    if (!Number.isFinite(m.screenMin) || m.screenMin <= 0) {
      issues.push(`屏幕短边非法：screenMin=${m.screenMin}（应 > 0，否则编码器不对半径缩放）`);
    }
    if (m.support.length !== EditConst.SUPPORT_LEN) {
      issues.push(`support 字节数非法：${m.support.length}（应为 ${EditConst.SUPPORT_LEN}）`);
    }

    // ── 三个特殊控件 ──
    if (m.direction !== null) {
      EditCodec.checkPoint(issues, 'direction', m.direction.centerX, m.direction.centerY, w, h);
      if (!Number.isFinite(m.direction.r) || m.direction.r < 0) {
        issues.push(`direction：半径 r=${m.direction.r} 非法（px，应 ≥ 0）`);
      }
      if (m.direction.walkOn !== 0 && m.direction.walkOn !== EditConst.WALK_ON) {
        issues.push(`direction：静步开关 walkOn=${m.direction.walkOn} 非 0/1`);
      }
      // #117：新基准 yz.java:34 的静步尾门限是 walkKey>0（不再看 walkOn）。
      if (!Number.isFinite(m.direction.walkKey) || m.direction.walkKey < 0 ||
        (m.direction.walkKey > 0 && XiaoyaoCodec.keyToDevice(m.direction.walkKey) === 0)) {
        issues.push(`direction：静步键 walkKey=${m.direction.walkKey} 非法或未被键表收录（` +
          `keyToDevice=0；walkKey>0 时才会写静步尾，且写出设备键 0）`);
      }
    }
    if (m.mouse !== null) {
      EditCodec.checkPoint(issues, 'mouse', m.mouse.centerX, m.mouse.centerY, w, h);
      if (!Number.isFinite(m.mouse.moveSpeed) || m.mouse.moveSpeed < 0) {
        issues.push(`mouse：灵敏度 moveSpeed=${m.mouse.moveSpeed} 非法（0 = 编码器取默认 32）`);
      }
    }
    for (let i = 0; i < m.motions.length; i++) {
      const mo: XyMotion = m.motions[i];
      const who: string = `motions[${i}]`;
      EditCodec.checkPoint(issues, who, mo.centerX, mo.centerY, w, h);
      if (!Number.isFinite(mo.r) || mo.r < 0) {
        issues.push(`${who}：半径 r=${mo.r} 非法（px，应 ≥ 0）`);
      }
      if (!Number.isFinite(mo.lockRun) || mo.lockRun < 0) {
        issues.push(`${who}：锁跑键 lockRun=${mo.lockRun} 非法（内部键码或 0）`);
      }
    }

    // ── 按键控件 ──
    const seen: Array<string> = [];
    let hasKeepMouse: boolean = false;
    for (let i = 0; i < m.controls.length; i++) {
      const c: EditControl = m.controls[i];
      const who: string = c.uid.length > 0 ? c.uid : `controls[${i}]`;
      if (c.uid.length === 0) {
        issues.push(`${who}：控件缺少 uid`);
      } else if (seen.indexOf(c.uid) >= 0) {
        issues.push(`${who}：uid 重复`);
      } else {
        seen.push(c.uid);
      }
      if (c.type === XyOp.TYPE_KEEP_MOUSE) {
        hasKeepMouse = true;
      }
      if (EditConst.SERIALIZED_TYPES.indexOf(c.type) < 0) {
        if (!Number.isFinite(c.type) || c.type < EditConst.TYPE_MIN || c.type > EditConst.TYPE_MAX) {
          issues.push(`${who}：控件类型非法 type=${c.type}（合法 ${EditConst.TYPE_MIN}..${EditConst.TYPE_MAX}）`);
        } else {
          issues.push(`${who}：type=${c.type}（${EditCodec.typeName(c.type)}）不产生设备字节` +
            '（编码器只处理 1/3/7/8/10/13/17/20/23）');
        }
      }
      // #51：按 `zc.java` 的两条实际分支校验「该 type 是否写字节」与「设备 usage 是否有效」。
      //  - 鼠标键分支 = `acd.b(int) != 0`（25/26/34..38，见 zc.java:27-49）：只处理 1/10/17/20/7/8；
      //    写入的是 b（1/2/4..8），**不是** `k.a()`；34..38 的 keyToDevice()=0 但原版照写，不能误拒。
      //  - 键盘分支（b()==0，含 27）：只处理 1/3/10/13/17/23/7/8；写入 `k.a(keycode)`，未收录(0)
      //    会把设备 usage 0 写进包（例如手柄 L3=10：`type1+key10` → `80 00 C0 08 E8 03`）。
      // 不满足时编码器会在「记录数 +1」后静默不写字节（或写 usage 0），故必须阻塞。
      if (EditConst.SERIALIZED_TYPES.indexOf(c.type) >= 0) {
        // #96：type23 的 28/29 在 zc.a(type23) 映射为 240/241 → 走鼠标键分支（旧 isMouseBranchKey 不含）。
        const macroMouseBranch: boolean = c.type === XyOp.TYPE_MACRO_UTMAN &&
          XiaoyaoCodec.macroMouseDeviceCode(c.keyRaw) !== 0;
        if (XiaoyaoCodec.isMouseBranchKey(c.keyRaw) || macroMouseBranch) {
          if (EditConst.MOUSE_BRANCH_TYPES.indexOf(c.type) < 0) {
            // #96：1.30.3.3326 z1/zc.java:197-208 的鼠标键 type23 仅在 USB 固件 ≥8.11 可编码；
            // 由 DeviceHub 按当前设备传入 allowMacroOnMouseKey（否则按原版不写任何字节拦下）。
            if (!(allowMacroOnMouseKey && c.type === XyOp.TYPE_MACRO_UTMAN)) {
              issues.push(`${who}：鼠标键 keyRaw=${c.keyRaw} 走 acd 鼠标键分支，` +
                `type=${c.type}（${EditCodec.typeName(c.type)}）在该分支不写任何字节（记录数仍 +1）`);
            }
          }
        } else {
          if (EditConst.KEYBOARD_BRANCH_TYPES.indexOf(c.type) < 0) {
            issues.push(`${who}：键盘键 keyRaw=${c.keyRaw} 走 acd 键盘分支，` +
              `type=${c.type}（${EditCodec.typeName(c.type)}）在该分支不写任何字节（记录数仍 +1）`);
          } else if (c.keyRaw !== MappingConst.KEY_RAW_UNBOUND &&
            Number.isFinite(c.keyRaw) && XiaoyaoCodec.keyToDevice(c.keyRaw) === 0) {
            issues.push(`${who}：keyRaw=${c.keyRaw} 未被 k.java 收录（keyToDevice=0），` +
              '键盘分支会把设备 usage 0 写进包');
          }
        }
      }
      EditCodec.checkPoint(issues, who, c.x, c.y, w, h);
      if (c.type === XyOp.TYPE_DOUBLE_POINT || c.type === EditConst.TYPE_MOVE) {
        EditCodec.checkPoint(issues, `${who}.end`, c.endX, c.endY, w, h);
      }
      if (!Number.isFinite(c.r) || c.r < 0) {
        issues.push(`${who}：半径 r=${c.r} 非法（px，应 ≥ 0）`);
      }
      if (!Number.isFinite(c.upmouse) || c.upmouse < 0 || c.upmouse > EditConst.UPMOUSE_MAX) {
        issues.push(`${who}：upmouse=${c.upmouse} 越界（0/1/2，编码器按非 0 处理）`);
      }
      if ((c.type === XyOp.TYPE_AUTO_CLICK || c.type === XyOp.TYPE_FIREKEY_SUPPORT) &&
        (!Number.isFinite(c.freq) || c.freq < 0 || c.freq > EditConst.FREQ_MAX)) {
        issues.push(`${who}：连发频率 freq=${c.freq} 越界（0..${EditConst.FREQ_MAX}）`);
      }
      if (c.type === XyOp.TYPE_MUTIPOINT) {
        if (c.points.length === 0) {
          issues.push(`${who}：分身触点控件（type8）缺 points，编码器不产生任何字节`);
        } else {
          for (let j = 0; j < c.points.length; j++) {
            EditCodec.checkPoint(issues, `${who}.points[${j}]`, c.points[j].x, c.points[j].y, w, h);
          }
        }
      }
      // type23 的可编码性判定（与编码器 `macroSlot` 同序）：
      //  1) macroIndex>=0（读回回显）→ 编码器直接写该槽位，**不要求** macroId/macroValid（#3 回读可保存）；
      //  2) macroValid=true（宏库已证实存在）→ 编码器按 macroId 查表，可写；
      //  3) 其余（无宏库、无回显）：不产生 136 记录。只有 macroId 也缺失（<=0）时才是「从未绑定过的
      //     空壳宏控件」→ 视为阻塞问题；macroId>0 来自预设但本仓无宏库的，不阻塞保存（只列入 notes）。
      if (c.type === XyOp.TYPE_MACRO_UTMAN) {
        const ids: Array<number> = c.macroIds.length > 0 ? c.macroIds : (c.macroId > 0 ? [c.macroId] : []);
        if (c.macroIndex < 0 && c.macroIndexes.length === 0 && !c.macroValid && ids.length === 0) {
          issues.push(`${who}：按键宏控件（type23）缺 macroId（当前 ${c.macroId}），且无宏数据` +
            '（macroValid=false、无回读 macroIndex）：编码器不产生任何字节');
        }
      }
      if (EditConst.BOUND_TYPES.indexOf(c.type) >= 0 &&
        (!Number.isFinite(c.keyRaw) || c.keyRaw === MappingConst.KEY_RAW_UNBOUND)) {
        issues.push(`${who}：未绑定按键（keyRaw=0），编码器会把设备 usage 0 写进包`);
      }
    }
    if (hasKeepMouse && m.mouse === null) {
      issues.push('存在吃鸡视角控件（type13）但没有 mouse 控件：原版该类型依赖鼠标动作（docs/03 §3.1）');
    }
    if (m.controls.length === 0 && m.direction === null && m.mouse === null && m.motions.length === 0) {
      issues.push('映射为空：没有任何可写入设备的控件');
    }
    return issues;
  }

  /**
   * 非阻塞提示（不参与 `validate` 的阻塞判定，供 UI 在保存前/状态栏提示用）。
   * 与 `validate` 的区别：这些情况**可以保存**（不会写坏设备），但写入结果与用户的直觉可能有偏差：
   * - type23 有 macroId 但无宏数据（macroValid=false 且无回读 macroIndex）：本仓无宏库，
   *   编码器不写 `[136][key][idx]`（`zo.java:259-265`），记录数仍 +1；保存后该宏绑定不会下发。
   * - 非第一个 type20 控件带 support1..4：`abw.e():105-114` 只取第一个 type20 的 4 字节，其余被忽略。
   */
  static notes(m: EditMapping): Array<string> {
    const out: Array<string> = [];
    // #51：坐标超出 0..5760/0..3240 但 ≤5% 历史容差的值（如出厂 18:9 的 x=5952）不阻塞，只在这里提示
    EditCodec.coordToleranceNotes(out, m);
    let firstType20: number = -1;
    for (let i = 0; i < m.controls.length; i++) {
      if (m.controls[i].type === XyOp.TYPE_FIREKEY_SUPPORT) {
        firstType20 = i;
        break;
      }
    }
    for (let i = 0; i < m.controls.length; i++) {
      const c: EditControl = m.controls[i];
      const who: string = c.uid.length > 0 ? c.uid : `controls[${i}]`;
      if (c.type === XyOp.TYPE_MACRO_UTMAN && c.macroIndex < 0 && !c.macroValid &&
        Number.isFinite(c.macroId) && c.macroId > 0) {
        out.push(`${who}：type23 按键宏（macroId=${c.macroId}）的宏在宏库中不存在或没有动作（macroValid=false），不写 136 记录（记录数仍 +1），保存后宏绑定不会下发`);
      }
      if (c.type === XyOp.TYPE_FIREKEY_SUPPORT && firstType20 >= 0 && i !== firstType20 &&
        (c.support1 !== 0 || c.support2 !== 0 || c.support3 !== 0 || c.support4 !== 0)) {
        out.push(`${who}：不是第一个 type20 控件，support1..4 不会写进 0x2011 尾包（abw.e 只取第一个 type20）`);
      }
    }
    return out;
  }

  /**
   * 一行摘要，如 `12 控件 / 1 摇杆 / 含方向盘`。
   * 计数口径：`控件` = 按键控件个数（不含 direction/mouse/motions，它们单独成段）；
   * `摇杆` 仅在有摇杆时出现；`含方向盘`/`含鼠标` 同理。
   */
  static summary(m: EditMapping): string {
    const parts: Array<string> = [];
    parts.push(`${m.controls.length} 控件`);
    if (m.motions.length > 0) {
      parts.push(`${m.motions.length} 摇杆`);
    }
    if (m.direction !== null) {
      parts.push('含方向盘');
    }
    if (m.mouse !== null) {
      parts.push('含鼠标');
    }
    return parts.join(' / ');
  }

  /**
   * 控件类型的权威中文名：`acj.b(ctx, acj.c(menuOf(type)))`（Utman 策略 `acj.k()==true`）。
   *
   * 两级映射（均为 Java 一手依据，不是 docs 反推）：
   * 1. `DragViewConfigContainer.f()`（`:382-490`）把 `KeyBean.type` 映射到**面板菜单 id**；
   *    例如 type 8 → 菜单 3、type 10 → 菜单 8、type 7 → 菜单 6、type 3/4/5/6 → 菜单 25（Utman）。
   * 2. `acj.c(menuId)`（`:443-486`）在 Utman 下把旧菜单 id 映射成当前策略菜单 id
   *    （1→19、3→24、6→23、8→21、12→20）；`acj.b(ctx, id)`（smali 还原，`:410-520`）给出字符串资源：
   *    - 19→普通点击、24→分身模式、21→按下抬起点击、23→连续点击、25→MOBA模式、20→吃鸡视角、27→按键宏…
   *    由此得到与旧版 `typeName` 不同的两处：**type8 → 分身模式**（不是「分身触点」）、
   *    **type10 → 按下抬起点击**（不是「一键两击」）；type4 → MOBA模式（Utman 下 type4 走菜单 25）；
   *    type 19 → 分身连续连击；type 9 无面板写入（死常量），按 `f()` default → 菜单 1 → 普通点击。
   * 3. 1001/1002/1003 → 菜单 4 → 组合键；1004/1005/1006 在 `f()` 里不选中任何面板 (i=0)，
   *    `b(0)` 返回空串（保持「未知控件」占位，避免 UI 展示空标签）。
   * 未识别的 type 返回「未知控件」（Java `b` 的 default 返回空串，这里给可读占位）。
   */
  static typeName(type: number): string {
    switch (type) {
      case 1: return '普通点击';
      case 2: return '移动模式';
      case 3: return 'MOBA模式';
      case 4: return 'MOBA模式';
      case 5: return 'MOBA模式';
      case 6: return 'MOBA模式';
      case 7: return '连续点击';
      case 8: return '分身模式';
      case 9: return '普通点击';
      case 10: return '按下抬起点击';
      case 11: return '扫射模式';
      case 12: return '视觉模式';
      case 13: return '吃鸡视角';
      case 14: return '重置映射';
      case 15: return '鼠标开关';
      case 16: return '按键宏'; // #73：acj.java 走 menu 15 → :425 统一文案「按键宏」（不是「手势模拟」）
      case 17: return '按下点击';
      case 18: return '模式切换';
      case 19: return '分身连续连击';
      case 20: return '辅助射击';
      case 21: return '辅助射击';
      case 22: return '辅助射击';
      case 23: return '按键宏';
      // #103：新基准 KeyBean.java:17,23,25 新增类型
      case 24: return '宏中止';
      case 26: return '切换射击';
      case 27: return 'MOBA取消';
      case 1001:
      case 1002:
      case 1003:
        return '组合键';
      default: return '未知控件';
    }
  }

  // ══════════════════════════════════════════════════════ 内部：单控件/单段转换

  /** 内部键码 → 编辑控件（`index` 只用于稳定 uid；#3 回显字段全部透传） */
  private static keyToControl(k: XyKey, index: number, screenMin: number): EditControl {
    const c: EditControl = new EditControl();
    c.uid = `${EditConst.UID_KEY}${index + 1}`;
    c.type = k.type;
    c.keyRaw = k.keyCode;
    c.x = k.x;
    c.y = k.y;
    c.endX = k.endX;
    c.endY = k.endY;
    // r 归一化成 px 供 UI 绘制；hasRDevice/rDevice 原样保留，编码优先用 rDevice（防双侧 trunc 漂移）
    c.r = EditCodec.radiusToPx(k.hasRDevice, k.rDevice, k.r, screenMin);
    c.freq = k.freq;
    c.upmouse = k.upmouse;
    c.mobaController = k.mobaController;
    c.switchKey = k.switchKey;
    c.macroId = k.macroId;
    c.macroIds = EditCodec.idsCopy(k.macroIds);
    c.deltaTime1 = k.deltaTime1;
    c.deltaTime2 = k.deltaTime2;
    c.deltaTime3 = k.deltaTime3;
    c.points = EditCodec.pointsCopy(k.points);
    c.label = EditCodec.typeName(k.type);
    // #3 回显字段
    c.forceNoRepeat = k.forceNoRepeat;
    c.periodRaw = k.periodRaw;
    c.macroIndex = k.macroIndex;
    c.macroIndexes = EditCodec.idsCopy(k.macroIndexes);
    c.macroValid = k.macroValid;
    c.switchKeyDevice = k.switchKeyDevice;
    c.switchKeyMouseForm = k.switchKeyMouseForm;
    c.hasRDevice = k.hasRDevice;
    c.rDevice = k.rDevice;
    c.support1 = k.support1;
    c.support2 = k.support2;
    c.support3 = k.support3;
    c.support4 = k.support4;
    return c;
  }

  /** 编辑控件 → 内部键（r 保持 px；hasRDevice/rDevice 等回显字段原样透传，编码器优先用回显） */
  private static controlToKey(c: EditControl): XyKey {
    const k: XyKey = new XyKey();
    k.type = c.type;
    k.keyCode = c.keyRaw;
    k.upmouse = c.upmouse;
    k.x = c.x;
    k.y = c.y;
    k.endX = c.endX;
    k.endY = c.endY;
    k.freq = c.freq;
    k.r = c.r;
    k.mobaController = c.mobaController;
    k.switchKey = c.switchKey;
    k.macroId = c.macroId;
    k.macroIds = EditCodec.idsCopy(c.macroIds);
    k.deltaTime1 = c.deltaTime1;
    k.deltaTime2 = c.deltaTime2;
    k.deltaTime3 = c.deltaTime3;
    k.points = EditCodec.pointsCopy(c.points);
    // #3 回显字段
    k.forceNoRepeat = c.forceNoRepeat;
    k.periodRaw = c.periodRaw;
    k.macroIndex = c.macroIndex;
    k.macroIndexes = EditCodec.idsCopy(c.macroIndexes);
    k.macroValid = c.macroValid;
    k.switchKeyDevice = c.switchKeyDevice;
    k.switchKeyMouseForm = c.switchKeyMouseForm;
    k.hasRDevice = c.hasRDevice;
    k.rDevice = c.rDevice;
    k.support1 = c.support1;
    k.support2 = c.support2;
    k.support3 = c.support3;
    k.support4 = c.support4;
    return k;
  }

  private static directionToEdit(src: XyDirection, screenMin: number): XyDirection {
    const d: XyDirection = new XyDirection();
    d.up = src.up;
    d.right = src.right;
    d.down = src.down;
    d.left = src.left;
    d.centerX = src.centerX;
    d.centerY = src.centerY;
    d.r = EditCodec.radiusToPx(src.hasRDevice, src.rDevice, src.r, screenMin);
    d.walkOn = src.walkOn;
    d.walkKey = src.walkKey;
    // #3：hasRDevice/rDevice 原样保留（不再重置），供 encode 直接写设备单位半径
    d.hasRDevice = src.hasRDevice;
    d.rDevice = src.rDevice;
    return d;
  }

  private static directionToXy(src: XyDirection): XyDirection {
    const d: XyDirection = new XyDirection();
    d.up = src.up;
    d.right = src.right;
    d.down = src.down;
    d.left = src.left;
    d.centerX = src.centerX;
    d.centerY = src.centerY;
    d.r = src.r;
    d.walkOn = src.walkOn;
    d.walkKey = src.walkKey;
    // #3：原样透传回显字段
    d.hasRDevice = src.hasRDevice;
    d.rDevice = src.rDevice;
    return d;
  }

  private static mouseToEdit(src: XyMouse): XyMouse {
    const m: XyMouse = new XyMouse();
    m.centerX = src.centerX;
    m.centerY = src.centerY;
    m.moveSpeed = src.moveSpeed;
    m.resetTime = src.resetTime;
    return m;
  }

  private static mouseToXy(src: XyMouse): XyMouse {
    return EditCodec.mouseToEdit(src);
  }

  private static motionToEdit(src: XyMotion, screenMin: number): XyMotion {
    const m: XyMotion = new XyMotion();
    m.motionId = src.motionId;
    m.centerX = src.centerX;
    m.centerY = src.centerY;
    m.r = EditCodec.radiusToPx(src.hasRDevice, src.rDevice, src.r, screenMin);
    m.lockRun = src.lockRun;
    // #3：hasRDevice/rDevice 原样保留（不再重置）
    m.hasRDevice = src.hasRDevice;
    m.rDevice = src.rDevice;
    return m;
  }

  private static motionToXy(src: XyMotion): XyMotion {
    const m: XyMotion = new XyMotion();
    m.motionId = src.motionId;
    m.centerX = src.centerX;
    m.centerY = src.centerY;
    m.r = src.r;
    m.lockRun = src.lockRun;
    // #3：原样透传回显字段
    m.hasRDevice = src.hasRDevice;
    m.rDevice = src.rDevice;
    return m;
  }

  private static controlCopy(src: EditControl): EditControl {
    const c: EditControl = new EditControl();
    c.uid = src.uid;
    c.type = src.type;
    c.keyRaw = src.keyRaw;
    c.x = src.x;
    c.y = src.y;
    c.endX = src.endX;
    c.endY = src.endY;
    c.r = src.r;
    c.freq = src.freq;
    c.upmouse = src.upmouse;
    c.mobaController = src.mobaController;
    c.switchKey = src.switchKey;
    c.macroId = src.macroId;
    c.macroIds = EditCodec.idsCopy(src.macroIds);
    c.deltaTime1 = src.deltaTime1;
    c.deltaTime2 = src.deltaTime2;
    c.deltaTime3 = src.deltaTime3;
    c.points = EditCodec.pointsCopy(src.points);
    c.label = src.label;
    // #3 回显字段
    c.forceNoRepeat = src.forceNoRepeat;
    c.periodRaw = src.periodRaw;
    c.macroIndex = src.macroIndex;
    c.macroIndexes = EditCodec.idsCopy(src.macroIndexes);
    c.macroValid = src.macroValid;
    c.switchKeyDevice = src.switchKeyDevice;
    c.switchKeyMouseForm = src.switchKeyMouseForm;
    c.hasRDevice = src.hasRDevice;
    c.rDevice = src.rDevice;
    c.support1 = src.support1;
    c.support2 = src.support2;
    c.support3 = src.support3;
    c.support4 = src.support4;
    return c;
  }

  /** 点集合深拷贝（避免 UI 与模型共享 `XyPoint` 引用） */
  private static idsCopy(src: Array<number>): Array<number> {
    const out: Array<number> = [];
    for (let i = 0; i < src.length; i++) {
      out.push(src[i]);
    }
    return out;
  }

  private static pointsCopy(src: Array<XyPoint>): Array<XyPoint> {
    const out: Array<XyPoint> = [];
    for (let i = 0; i < src.length; i++) {
      const p: XyPoint = new XyPoint();
      p.x = src[i].x;
      p.y = src[i].y;
      out.push(p);
    }
    return out;
  }

  /** `support` 恒 4 字节；入参长度异常时按缺省 0 补齐（不抛异常） */
  private static supportCopy(src: Uint8Array): Uint8Array {
    const out: Uint8Array = new Uint8Array(EditConst.SUPPORT_LEN);
    for (let i = 0; i < EditConst.SUPPORT_LEN; i++) {
      out[i] = i < src.length ? src[i] : 0;
    }
    return out;
  }

  /**
   * 半径归一化到 px 域。
   * `hasRDevice=false`（预设/新建）→ 原值是 px，原样返回；
   * `hasRDevice=true`（解码回读）→ 反解 `r_px = rDevice*screenMin/3240`（`rScaled` 的逆，向 0 截断）。
   */
  private static radiusToPx(hasRDevice: boolean, rDevice: number, r: number, screenMin: number): number {
    if (!hasRDevice) {
      return r;
    }
    if (screenMin <= 0) {
      return rDevice;
    }
    return Math.trunc((rDevice * screenMin) / XY_HEIGHT_PRECISION);
  }

  /** 单点坐标校验（设计坐标域） */
  private static checkPoint(issues: Array<string>, who: string, x: number, y: number,
    maxX: number, maxY: number): void {
    const tolX: number = EditCodec.toleranceMax(maxX);
    const tolY: number = EditCodec.toleranceMax(maxY);
    if (!Number.isFinite(x) || x < 0 || x > tolX) {
      issues.push(`${who}：x=${x} 超出 0..${maxX}（历史容差上限 ${tolX}）`);
    }
    if (!Number.isFinite(y) || y < 0 || y > tolY) {
      issues.push(`${who}：y=${y} 超出 0..${maxY}（历史容差上限 ${tolY}）`);
    }
  }

  /** 坐标容差上限：与预置层 `PresetCodec` 同一个 5%（`MappingConst.COORD_TOLERANCE_RATIO`） */
  private static toleranceMax(max: number): number {
    return Math.floor(max * (1 + EditConst.COORD_TOLERANCE_RATIO));
  }

  /** #51：超界但 ≤5% 容差的历史值逐条提示（不阻塞保存；`validate` 不再把这些算问题） */
  private static coordToleranceNotes(out: Array<string>, m: EditMapping): void {
    const w: number = XY_WIDTH_PRECISION;
    const h: number = XY_HEIGHT_PRECISION;
    if (m.direction !== null) {
      EditCodec.pushPointTolerance(out, 'direction', m.direction.centerX, m.direction.centerY, w, h);
    }
    if (m.mouse !== null) {
      EditCodec.pushPointTolerance(out, 'mouse', m.mouse.centerX, m.mouse.centerY, w, h);
    }
    for (let i = 0; i < m.motions.length; i++) {
      EditCodec.pushPointTolerance(out, `motions[${i}]`, m.motions[i].centerX, m.motions[i].centerY, w, h);
    }
    for (let i = 0; i < m.controls.length; i++) {
      const c: EditControl = m.controls[i];
      const who: string = c.uid.length > 0 ? c.uid : `controls[${i}]`;
      EditCodec.pushPointTolerance(out, who, c.x, c.y, w, h);
      if (c.type === XyOp.TYPE_DOUBLE_POINT || c.type === EditConst.TYPE_MOVE) {
        EditCodec.pushPointTolerance(out, `${who}.end`, c.endX, c.endY, w, h);
      }
      if (c.type === XyOp.TYPE_MUTIPOINT) {
        for (let j = 0; j < c.points.length; j++) {
          EditCodec.pushPointTolerance(out, `${who}.points[${j}]`, c.points[j].x, c.points[j].y, w, h);
        }
      }
    }
  }

  private static pushPointTolerance(out: Array<string>, who: string, x: number, y: number,
    maxX: number, maxY: number): void {
    const tolX: number = EditCodec.toleranceMax(maxX);
    const tolY: number = EditCodec.toleranceMax(maxY);
    if (Number.isFinite(x) && x > maxX && x <= tolX) {
      out.push(`${who}：x=${x} 超出 0..${maxX}（≤5% 历史容差，按原值保留）`);
    }
    if (Number.isFinite(y) && y > maxY && y <= tolY) {
      out.push(`${who}：y=${y} 超出 0..${maxY}（≤5% 历史容差，按原值保留）`);
    }
  }
}
