/**
 * 原版键位映射预设（`.d`）→ 逍遥模式写入模型（`XyConfig`）桥接层。
 *
 * 输入：`re/apk/assets/touchdata/<包名>/default.d` 的一行（`型号/比例/标题/{JSON}`，`ParamsFileBean.fromFileString`），
 *      或纯 JSON 文本（`ParamsBean` / 内置紧凑预设）。
 * 输出：`XyConfig`（`protocol/XiaoyaoModel` 的写入模型），交给 `XiaoyaoCodec.encode(cfg, screenMin)` 生成设备包。
 *
 * ═══════════════ 字段映射总表（JSON key ↔ 实体类字段 ↔ 消费点，全部来自反编译源码）═══════════════
 * 说明：实体类字段名 == JSON key（Gson 默认策略 `z1/sk.java:44-46`，无 @SerializedName）。
 *   实体类：`com/handjoy/utman/touchservice/entity/{ParamsBean,KeyBean,DirectionBean,MotionBean,MouseBean,
 *          PointBean,PointBeanPercent,SupportAttribute,MacroAttribute,EventAttribute,GlobalConfigBean}.java`
 *   消费点：`z1/{abw,acc,aca,acf,ace,acd,abz}.java`、`com/handjoy/utman/touchservice/entity/BaseBean.java`。
 *
 * ┌ 目标字段（XyConfig/Xy*）─┬ 源 JSON ───────────────────────────────┬ 依据 / 单位说明 ────────────────────────────┐
 * │ direction.up/right/     │ direction.{up,right,down,left}          │ aca.java:22-25 直接取顶层四方向键            │
 * │   down/left              │                                        │                                            │
 * │ direction.centerX/      │ direction.attribute.centerX/centerY    │ aca.java:27 getOriginCenterX/Y()             │
 * │   centerY                │                                        │ = attribute.centerX（5760×3240 设计坐标）    │
 * │ direction.r             │ direction.attribute.radius             │ aca.java:30 DirectionBean.getR()             │
 * │                         │                                        │ = attribute.getRadius()；单位 = 屏幕像素 px  │
 * │ direction.walkOn        │ direction.walk_on  （**外**层字段）     │ aca.java:32 getWalk_on() = DirectionBean.walk_on│
 * │ direction.walkKey       │ direction.keycode_walk                 │ aca.java:34 getKeycode_walk()                │
 * │ mouse.centerX/centerY   │ mouse.attribute.centerX/centerY        │ acf.java:23 getOriginCenterX/Y()             │
 * │ mouse.moveSpeed         │ mouse.attribute.moveSpeed              │ acf.java:26 MouseBean.getMoveSpeed()；0→32   │
 * │                         │ ⚠ 不是 attribute.speed（见下方陷阱）    │ MouseBean.java:158-171                       │
 * │ motions[i].motionId     │ motions[i].motionId（顶层）             │ ace.java:26 MotionBean.getMotionId()          │
 * │ motions[i].centerX/Y    │ motions[i].attribute.centerX/centerY   │ ace.java:27 MotionBean.getOriginCenterX/Y()   │
 * │ motions[i].r            │ motions[i].attribute.r                 │ ace.java:30 MotionBean.getR()；单位 px        │
 * │ motions[i].lockRun      │ motions[i].attribute.lock_run          │ ace.java:32 getAttribute().getLock_run()      │
 * │ keys[i].type            │ keys[i].attribute.onDown.type          │ KeyBean.getType() = getAttribute().getOnDown()│
 * │                         │                                        │ .getType()（KeyBean.java:449-455）            │
 * │ keys[i].x/y             │ keys[i].attribute.onDown.x/y           │ acd.java:71 getOriginX/Y()（设计坐标，不换算）│
 * │ keys[i].endX/endY       │ keys[i].attribute.onDown.endX/endY     │ acd.java:87/169 getOriginEndX/Y()             │
 * │ keys[i].keyCode         │ keys[i].keyCode（顶层）                 │ acd.java:69 getKeycode()；内部键码域，编码器  │
 * │                         │                                        │ 自己查 `hjdevice/k.java` 转设备 usage         │
 * │ keys[i].freq            │ keys[i].attribute.freq                 │ acd.java:108/135/190 getFreq()                │
 * │ keys[i].upmouse         │ keys[i].attribute.upmouse              │ acd.java:77/159/181/197 getUpmouse()          │
 * │ keys[i].r               │ keys[i].attribute.r                    │ acd.java:221 getR()（仅 type3 写进包）        │
 * │ keys[i].mobaController  │ keys[i].attribute.mobaController       │ acd.java:217 getMobaController()              │
 * │ keys[i].switchKey       │ keys[i].attribute.support.switchKey    │ acd.java:115 getAttribute().getSwitchKey()    │
 * │ keys[i].macroId         │ keys[i].attribute.macroAttribute.macroId│ acd.java:209/212；槽位映射由编码器负责        │
 * │ keys[i].points[]        │ keys[i].attribute.points[].{x,y}       │ acd.java:148/203 PointBeanPercent.getOriginX/Y│
 * │ cfg.support[0..3]       │ 第一个 type==20 按键的                  │ abw.java:105-114 e()：getSupport1..4()         │
 * │                         │ attribute.support.support1..4          │ （= SupportAttribute.support1..4）            │
 * │ cfg.repeatSwitch        │ globalConfigBean.repeatClickSwitch     │ abw.java:88-90 getRepeatClickSwitch()；0→171  │
 * │ cfg.slot / cfg.gameId   │ 调用方入参（预设内没有）                │ acc.java:20/22（slot A=1/M=2，gameId 1 字节） │
 * │ cfg.device              │ defaultProfile()（预设内没有）          │ 见 defaultProfile() 注释                    │
 * └─────────────────────────┴────────────────────────────────────────┴───────────────────────────────────────────┘
 *
 * ═══════════════ 两个「照抄源码」的陷阱（不要"修正"）═══════════════
 * 1. 鼠标灵敏度取 `attribute.moveSpeed`，**不是** `attribute.speed`。
 *    `MouseBean.getSpeed()`（:158-160）返回 `(getMoveSpeed()/5)+1`，`getMoveSpeed()`（:166-171）读
 *    `attribute.moveSpeed` 且 0 → 32；`setSpeed()` 只写 `attribute.speed`，getter 从不读它。
 *    出厂样本只写 `"speed":2` 不写 `moveSpeed` ⇒ 设备端速度恒为 32（`docs/03-mapping-model.md` §2.6）。
 * 2. 静步开关取**外层** `direction.walk_on`，不是 `direction.attribute.walk_on`（两层确实都有同名字段，
 *    `DirectionBean.java:16` 外层 / `:48` 内层，但 `aca.java:32` 调的是外层 getter）。
 *
 * ═══════════════ 单位结论（逐条给依据，不做猜测）═══════════════
 * 1. 全部点位（keys/points/direction/mouse/motions 的 x/y/centerX/centerY/endX/endY）
 *    = **5760×3240 设计坐标系原值**，不是屏幕像素，本桥原样搬运、不做换算。
 *    依据：`KeyBean.getX():465-467` 才做 `x/5760*screenWidth` 的像素换算，而 `getOriginX():469-471`
 *    直接返回 `attribute.onDown.x`；`acd.java:71` 传的正是 `getOriginX/Y`。Direction/Mouse/Motion 的
 *    `getOriginCenterX/Y` 同理（`DirectionBean.java:184-198`、`MouseBean.java:130-144`、`MotionBean.java:173-179`），
 *    `PointBeanPercent.getOriginX/Y:22-31` 同理。设备坐标换算（旋转 + 半径缩放）由 `XiaoyaoCodec` 完成。
 * 2. 半径 `r`（`KeyBean.attribute.r` / `DirectionBean.attribute.radius` / `MotionBean.attribute.r`）
 *    = **屏幕物理像素 px**（不是设计坐标）。依据：编辑器拖拽结束回调
 *    `DragViewContainer.java:997 setR(dragViewItem.getRadius())`，而 `getRadius()` 返回 `this.p`
 *    （`DragViewItem.java:487-489`），`this.p = getMeasuredWidth()/2`（`:211`、`:277`；`:345` 缩放动画用
 *    `ofInt(getMeasuredWidth(), i*2)` 反证 p 是"半径=直径的一半"，量纲是视图测量宽度 = px）。
 *    编码时 `BaseBean.transformRForDirection:59-62` 用 `r*3240/min(W,H)` 换成设备坐标单位 →
 *    `XiaoyaoCodec.rScaled(r, screenMin)`，因此本桥必须原样传 px 值。
 * 3. `freq`（连发档位）、`mobaController`、`upmouse`、`switchKey`、`macroId` 均为无量纲整数，原样搬运。
 * 4. `keyCode` 是内部键码（`HjKeyEvent`/`hjdevice/k` 的输入域），**不需要**在本层查表，编码器负责转设备 usage。
 *
 * ═══════════════ 缺字段策略（Gson 语义 + 安全默认）═══════════════
 * 源实现用 Gson 反序列化，Gson 默认走 `Unsafe.allocateInstance`（不执行构造函数初始化器），
 * 缺字段一律填 0/null（例如 `MouseBean.attribute` 缺失时 `getMoveSpeed()` 会直接 NPE）。本桥取
 * 「Gson 的 0 值 + 一条 warning」，既与源实现字节一致，又不会崩。
 *
 * ── 显式标注的不确定项（`不确定：…（依据：…）`）──
 * 1. `不确定：direction.attribute.walk_on（内层同名 int）在新版编辑器里是否仍有独立语义`
 *    （依据：`DirectionBean.java:48` 只声明字段，全仓无 getter/序列化点；本桥按外层字段处理，内层忽略）。
 * 2. `不确定：半径哨兵 -1/-2/-3 写进设备包后固件如何解释`（依据：`BaseBean.transformRForDirection:59-62`
 *    与 `aca/ace/acd` 均不裁剪，源实现会把 -1 缩成负数再 `aej.b(int)` 截成 u16；本桥照抄不裁剪，
 *    仅在 warnings 提示）。
 * 3. `不确定：.d 行首的 device（预设适用机型号段）是否应覆盖 XyDeviceProfile.deviceType`
 *    （依据：`ParamsFileBean.device` 与 `HJDevice.getDeviceType()` 同域，但语义是"预设匹配键"，
 *    而 `XyDeviceProfile.deviceType` 是"当前连接设备的实测能力"；`hjdevice/a.java:146-149`、
 *    `HJDevice.java:120-133` 的判定读的是后者。故本桥不覆盖，由 UI 按真实连接设备填）。
 * 4. `不确定：motions[].attribute.type / speed / nodeviation / fromDevice / viewKeyCode 的写入语义`
 *    （依据：`ace.java:26-37` 逍遥模式只读 motionId/centerX/centerY/r/lock_run，其余字段不参与编码，故不转换）。
 */
import { MappingConst } from '../mapping/MappingTypes';
import { XyConfig, XyDeviceProfile, XyDirection, XyKey, XyMotion, XyMouse, XyPoint } from './XiaoyaoModel';
import { XyOp } from './XiaoyaoCodec';

// ══════════════════════════════════════════════════════ JSON 形状的显式接口
// 严格照抄实体类字段名（Gson 默认策略）。所有可选字段同时允许 null：
// `JSON.parse` 遇到 `"field": null` 会真的给 null，而 `typeof null === 'object'`，必须显式判空。

/** `keys[i].attribute.points[j]`（`PointBeanPercent`，设计坐标 x/y） */
interface XyJsonPoint {
  x?: number | null;
  y?: number | null;
}

/** `EventAttribute`（`KeyBean.java:156-209`；`type` 即控件类型） */
interface XyJsonEvent {
  type?: number | null;
  x?: number | null;
  y?: number | null;
  endX?: number | null;
  endY?: number | null;
}

/** `KeyBean.KeyAttribute.SupportAttribute`（`KeyBean.java:71-121`） */
interface XyJsonSupport {
  fingerSupport?: boolean | null;
  support1?: number | null;
  support2?: number | null;
  support3?: number | null;
  support4?: number | null;
  switchKey?: number | null;
}

/** `KeyBean.KeyAttribute.MacroAttribute`（`KeyBean.java:123-154`） */
interface XyJsonMacro {
  runMode?: number | null;
  stopKeyCode?: number | null;
  macroId?: number | null;
}

/** `KeyBean.KeyAttribute`（`KeyBean.java:48-434`） */
interface XyJsonKeyAttr {
  onDown?: XyJsonEvent | null;
  onUp?: XyJsonEvent | null;
  points?: Array<XyJsonPoint> | null;
  freq?: number | null;
  r?: number | null;
  upmouse?: number | null;
  mobaController?: number | null;
  support?: XyJsonSupport | null;
  macroAttribute?: XyJsonMacro | null;
}

/** `KeyBean`（`KeyBean.java:8-648`） */
interface XyJsonKey {
  keyCode?: number | null;
  attribute?: XyJsonKeyAttr | null;
  /** 紧凑写法（内置预设）才把 type/x/y 平铺在键对象顶层 */
  type?: number | null;
  x?: number | null;
  y?: number | null;
  endX?: number | null;
  endY?: number | null;
}

/** `DirectionBean.DirectionAttribute`（`DirectionBean.java:39-128`） */
interface XyJsonDirectionAttr {
  centerX?: number | null;
  centerY?: number | null;
  radius?: number | null;
  type?: number | null;
  maxSpeed?: number | null;
  acceleration?: number | null;
}

/** `DirectionBean`（`DirectionBean.java:6-275`） */
interface XyJsonDirection {
  attribute?: XyJsonDirectionAttr | null;
  up?: number | null;
  right?: number | null;
  down?: number | null;
  left?: number | null;
  /** 外层静步开关（**读取点**，见文件头「陷阱 2」） */
  walk_on?: number | null;
  keycode_walk?: number | null;
}

/** `MouseBean.MouseAttribute`（`MouseBean.java:19-99`） */
interface XyJsonMouseAttr {
  centerX?: number | null;
  centerY?: number | null;
  radius?: number | null;
  /** 运行期速度字段，**不参与**设备包（见文件头「陷阱 1」） */
  speed?: number | null;
  /** 真正写进包的灵敏度（0 → 32） */
  moveSpeed?: number | null;
  type?: number | null;
}

/** `MouseBean`（`MouseBean.java:6-204`） */
interface XyJsonMouse {
  attribute?: XyJsonMouseAttr | null;
}

/** `MotionBean.MotionAttribute`（`MotionBean.java:16-114`） */
interface XyJsonMotionAttr {
  centerX?: number | null;
  centerY?: number | null;
  r?: number | null;
  lock_run?: number | null;
  type?: number | null;
  speed?: number | null;
}

/** `MotionBean`（`MotionBean.java:4-220`；`motionId` 在**顶层**） */
interface XyJsonMotion {
  motionId?: number | null;
  attribute?: XyJsonMotionAttr | null;
}

/** `GlobalConfigBean`（`GlobalConfigBean.java:7-17`） */
interface XyJsonGlobalConfig {
  repeatClickSwitch?: number | null;
}

/** `ParamsBean`（`ParamsBean.java:9-141`）的逍遥模式相关子集 */
interface XyJsonParams {
  direction?: XyJsonDirection | null;
  mouse?: XyJsonMouse | null;
  motions?: Array<XyJsonMotion> | null;
  keys?: Array<XyJsonKey> | null;
  globalConfigBean?: XyJsonGlobalConfig | null;
}

/** 本文件用到的取值域常量（全部有来源，禁止裸数字散落） */
class XyBridgeConst {
  /** 槽位 A=1 / M=2（`XyConfig.slot` 注释、`adl.java:110-112`、`acc.java:20`） */
  static readonly SLOT_A: number = 1;
  static readonly SLOT_M: number = 2;
  /** `gameId` 只写低 8 位（`acc.java:22` → `aej.a(int)`） */
  static readonly GAME_ID_MAX: number = 255;
  /** 警告条数上限：脏数据不再逐条刷屏 */
  static readonly WARN_MAX: number = 48;
  /** `KeyBean.type` 缺省值：Gson 填 0（= acd 无分支，不产生字节） */
  static readonly KEY_TYPE_MISSING: number = 0;
  /** 键位缺 `keyCode` 时的默认值（0 = 未绑定，`MappingConst.KEY_RAW_UNBOUND` 同义） */
  static readonly KEY_CODE_MISSING: number = 0;
  /** `EventAttribute.endX/endY` 缺省值：Gson 填 0（不是编辑器哨兵 -101） */
  static readonly EVENT_END_DEFAULT: number = 0;
  /** `MotionBean.motionId` 缺省：Gson 填 0 → 编码成 134（KMC_SPACE） */
  static readonly MOTION_ID_MISSING: number = 0;
  /** 方向键缺省：Gson 填 0 */
  static readonly DIR_KEY_MISSING: number = 0;
  /** 静步开关取值域（`DirectionBean.SLOWLY_MOVE_ON`） */
  static readonly WALK_ON: number = 1;
  /** `aca/ace/acd` 会序列化的 9 种 `KeyBean.type`（`acd.java:73-223`，顺序无关） */
  static readonly SERIALIZED_TYPES: Array<number> = [
    XyOp.TYPE_NORMAL, XyOp.TYPE_MOBA_NORMAL, XyOp.TYPE_AUTO_CLICK, XyOp.TYPE_MUTIPOINT,
    XyOp.TYPE_DOUBLE_POINT, XyOp.TYPE_KEEP_MOUSE, XyOp.TYPE_CLICK, XyOp.TYPE_FIREKEY_SUPPORT,
    XyOp.TYPE_MACRO_UTMAN
  ];
}

/**
 * 桥接结果（契约类型）。
 * `ok=false` 时 `cfg` 可能已被部分填充 —— 不要用于写设备，只看 `error`。
 */
export class XyBridgeResult {
  ok: boolean = false;
  error: string = '';
  warnings: Array<string> = [];
  cfg: XyConfig = new XyConfig();
}

/**
 * `.d` 预设 / `ParamsBean` JSON → `XyConfig`。
 * 纯静态工具类，无状态（可重入）。
 */
export class XyPresetBridge {
  /**
   * 从 `.d` 文本构造：`型号/比例/标题/{JSON}`（可含多行；与 `ParamsFileBean.getParamsFromFile` 一致，
   * 一个 `.d` 文件 = 同一游戏的多（机型 × 宽高比）预设集合）。
   *
   * 行为：
   * - 取**首个非空行**（与 `mapping/PresetCodec.parseFileText` 一致）；多行时记一条 warning 说明只转了首行。
   *   ⚠ 出厂 `.d` 一个文件通常有 2~4 行（`3/16:9`、`6/16:9`、`3/18:9`、`6/18:9`）：首行是「device 3 + 16:9」。
   *   若 UI 需要按「当前连接机型（`HJDevice.getDeviceType()`）+ 屏幕宽高比」挑行，应先自行选行再把该行文本传进来
   *   （或另加一个 `fromDotTextAt(text, device, ratio, gameId, slot)` 重载）——本方法契约不含这两个入参。
   * - 行首三段只做合法性校验（型号数字 + 宽高比枚举）：它们是「预设匹配键」，不是写入参数，
   *   故不写入 `cfg`（见文件头「不确定项 3」）。
   * - 若整行以 `{` 开头（纯 JSON 兜底），直接转 `fromJsonText`。
   * - JSON 段允许含 `/`：按 Java `split("/", 4)` 语义只切前 3 个分隔符（见 `splitPrefix`）。
   */
  static fromDotText(text: string, gameId: number, slot: number): XyBridgeResult {
    const out: XyBridgeResult = new XyBridgeResult();
    const normalized: string = XyPresetBridge.stripBom(text).replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const lines: Array<string> = [];
    const all: Array<string> = normalized.split('\n');
    for (let i = 0; i < all.length; i++) {
      const line: string = all[i].trim();
      if (line.length > 0) {
        lines.push(line);
      }
    }
    if (lines.length === 0) {
      out.error = '预设文本为空';
      return out;
    }
    const line: string = lines[0];
    if (lines.length > 1) {
      XyPresetBridge.warn(out.warnings, XyPresetBridge.multiLineNote(lines.length));
    }
    // 纯 JSON 兜底（没有 `型号/比例/标题/` 前缀）
    if (line.charAt(0) === '{') {
      const inner: XyBridgeResult = XyPresetBridge.fromJsonText(line, gameId, slot);
      inner.warnings = out.warnings.concat(inner.warnings);
      return inner;
    }
    // 源实现 ParamsFileBean.fromFileString(str,false)：Java 的 split("/", 4) = **最多切 3 次**，
    // 第 4 段保留余下全部 `/`（JSON 里的 macroFile 路径等）。注意 JS/ArkTS 的 split('/',4) 是
    // 「先全切再截断成 4 个」，会把余下内容丢掉，故这里手写等价切分。
    const parts: Array<string> = XyPresetBridge.splitPrefix(line);
    if (parts.length < 4) {
      out.error = `预设行格式非法：应为 device/ratio/title/{JSON}，实际 ${parts.length} 段`;
      return out;
    }
    const deviceText: string = parts[0].trim();
    if (!/^\d+$/.test(deviceText)) {
      out.error = `设备型号非法：${deviceText}`;
      return out;
    }
    const device: number = Number.parseInt(deviceText, 10);
    if (device < MappingConst.DEVICE_MIN || device > MappingConst.DEVICE_MAX) {
      out.error = `设备型号越界：${device}（合法 ${MappingConst.DEVICE_MIN}..${MappingConst.DEVICE_MAX}）`;
      return out;
    }
    const ratio: string = parts[1].trim();
    if (MappingConst.RATIOS.indexOf(ratio) < 0) {
      out.error = `宽高比非法：${ratio}（合法 ${MappingConst.RATIOS.join(' / ')}）`;
      return out;
    }
    const inner: XyBridgeResult = XyPresetBridge.fromJsonText(parts[3], gameId, slot);
    out.ok = inner.ok;
    out.error = inner.error;
    out.cfg = inner.cfg;
    // 本层（文件级）警告排在前面，再接 JSON 层警告
    out.warnings = out.warnings.concat(inner.warnings);
    return out;
  }

  /**
   * 从纯 JSON 文本构造（`MappingPreset.rawJson` / 内置 `presets/*.json`）。
   *
   * 键对象支持两种写法（与 `mapping/PresetCodec` 一致）：
   * - 原始 schema：`{"attribute":{"onDown":{"type":1,"x":405,"y":1665}},"keyCode":25}`
   * - 紧凑写法：`{"type":1,"x":405,"y":1665,"endX":-101,"keyCode":25}`
   */
  static fromJsonText(jsonText: string, gameId: number, slot: number): XyBridgeResult {
    const out: XyBridgeResult = new XyBridgeResult();
    const src: string = XyPresetBridge.stripBom(jsonText).trim();
    if (src.length === 0) {
      out.error = 'JSON 文本为空';
      return out;
    }
    let root: XyJsonParams | null = null;
    try {
      const parsed: Object = JSON.parse(src) as Object;
      if (!XyPresetBridge.isPlainObject(parsed)) {
        out.error = 'JSON 根节点不是对象';
        return out;
      }
      root = parsed as XyJsonParams;
    } catch (e) {
      // `e` 在严格模式下的静态类型是 unknown（ArkTS 又不许 unknown/any），断言成 Object 再取信息
      const caught: Object = e as Object;
      out.error = `JSON 解析失败：${XyPresetBridge.errText(caught)}`;
      return out;
    }
    if (root === null) {
      out.error = 'JSON 根节点不是对象';
      return out;
    }

    const cfg: XyConfig = out.cfg;
    cfg.slot = XyPresetBridge.readSlot(slot, out.warnings);
    cfg.gameId = XyPresetBridge.readGameId(gameId, out.warnings);
    cfg.device = XyPresetBridge.defaultProfile();

    // ── direction ──
    let dirAttr: XyJsonDirectionAttr | null = null;
    if (root.direction !== undefined && root.direction !== null &&
      typeof root.direction === 'object') {
      const dirJson: XyJsonDirection = root.direction;
      if (dirJson.attribute !== undefined && dirJson.attribute !== null &&
        typeof dirJson.attribute === 'object') {
        dirAttr = dirJson.attribute;
      }
      cfg.direction = XyPresetBridge.buildDirection(dirJson, dirAttr, out.warnings);
    }

    // ── mouse ──
    if (root.mouse !== undefined && root.mouse !== null && typeof root.mouse === 'object') {
      const mouseJson: XyJsonMouse = root.mouse;
      let mouseAttr: XyJsonMouseAttr | null = null;
      if (mouseJson.attribute !== undefined && mouseJson.attribute !== null &&
        typeof mouseJson.attribute === 'object') {
        mouseAttr = mouseJson.attribute;
      }
      cfg.mouse = XyPresetBridge.buildMouse(mouseAttr, out.warnings);
    }

    // ── motions ──
    if (root.motions !== undefined && root.motions !== null) {
      if (!Array.isArray(root.motions)) {
        XyPresetBridge.warn(out.warnings, 'motions 字段不是数组，已忽略');
      } else {
        const arr: Array<XyJsonMotion> = root.motions;
        for (let i = 0; i < arr.length; i++) {
          const motion: XyJsonMotion | null =
            XyPresetBridge.asMotion(arr[i]);
          if (motion === null) {
            XyPresetBridge.warn(out.warnings, `motions[${i}] 不是对象，已跳过`);
            continue;
          }
          cfg.motions.push(XyPresetBridge.buildMotion(motion, i, out.warnings));
        }
      }
    }

    // ── keys ──
    if (root.keys === undefined || root.keys === null) {
      XyPresetBridge.warn(out.warnings,
        '缺少 keys 数组：本次只转换 direction/mouse/motions（源实现 abw.java:74 判 null 后同样跳过按键段）');
    } else if (!Array.isArray(root.keys)) {
      XyPresetBridge.warn(out.warnings, 'keys 字段不是数组，已忽略');
    } else {
      const keyArr: Array<XyJsonKey> = root.keys;
      let supportDone: boolean = false;
      for (let i = 0; i < keyArr.length; i++) {
        const rawKey: XyJsonKey | null = XyPresetBridge.asKey(keyArr[i]);
        if (rawKey === null) {
          XyPresetBridge.warn(out.warnings, `keys[${i}] 不是对象，已跳过`);
          continue;
        }
        const key: XyKey = XyPresetBridge.buildKey(rawKey, i, out.warnings);
        cfg.keys.push(key);
        // abw.e()：取**第一个** type==20 的按键的 support1..4
        if (!supportDone && key.type === XyOp.TYPE_FIREKEY_SUPPORT) {
          XyPresetBridge.fillSupport(rawKey, cfg.support);
          supportDone = true;
        }
      }
      XyPresetBridge.warnUnsupportedTypes(cfg.keys, out.warnings);
    }

    // ── 全局配置：连点键开关（abw.java:88-90） ──
    if (root.globalConfigBean !== undefined && root.globalConfigBean !== null &&
      typeof root.globalConfigBean === 'object') {
      const gc: XyJsonGlobalConfig = root.globalConfigBean;
      // 0 在源实现里等价于 171（GlobalConfigBean.getRepeatClickSwitch），编码器已按同语义处理，这里如实保留原值
      cfg.repeatSwitch = XyPresetBridge.readInt(gc.repeatClickSwitch, 0);
    }

    // ── 空壳保护：一个可写控件都没有时拒收（否则会往设备写一个空配置） ──
    if (cfg.direction === null && cfg.mouse === null && cfg.motions.length === 0 &&
      cfg.keys.length === 0) {
      out.error = '预设不含任何可写入的控件（direction/mouse/motions/keys 全缺）';
      return out;
    }
    out.ok = true;
    out.error = '';
    return out;
  }

  /**
   * 默认设备画像：**HJ K3**（`deviceType = 6`）。
   *
   * 版本号用 8.5 / git 884 是**保守高版本**，不是真机实测值：三个版本分支
   * （`acd.java:114` 需 ≥ 8.1.777、`abw.java:87` 需 ≥ 8.2.844、`HJDevice.java:120-129`
   * 的 repeatSupport 需 ≥ 8.5.884）全部**打开**，即"按最新固件能力拼包"。
   * 理由：K3 现役固件普遍高于 8.5.884；版本号只用于打开分支，不写进包头（`acc.java:17-26`
   * 只写魔数/槽位/gameId/占位串）。UI 拿不到真机版本时用它最不容易"少写特性"；
   * 拿到 `HjSession` 的真实 `DeviceVersionBean` 后应覆盖 `cfg.device`。
   */
  static defaultProfile(): XyDeviceProfile {
    const p: XyDeviceProfile = new XyDeviceProfile();
    p.deviceType = 6; // K3（deviceType==4 会整段不写鼠标，见 hjdevice/a.java:146-149，绝不能取 4）
    p.versionMajor = 8;
    p.versionMinor = 5;
    p.versionGit = 884;
    p.strategyCode = 0; // 0 = acv(Utman) 策略；非 0 会让 supportRepeatSupport 直接 false
    return p;
  }

  // ══════════════════════════════════════════════════ 各段构造

  /** 方向盘（`aca.java`；`add`/内层 `walk_on` 见文件头「陷阱 2」「不确定项 1」） */
  private static buildDirection(raw: XyJsonDirection, attr: XyJsonDirectionAttr | null,
    warnings: Array<string>): XyDirection {
    const d: XyDirection = new XyDirection();
    if (attr === null) {
      XyPresetBridge.warn(warnings, 'direction 缺少 attribute：圆心与半径按 0 处理');
    } else {
      d.centerX = XyPresetBridge.readInt(attr.centerX, 0); // aca.java:27 getOriginCenterX()
      d.centerY = XyPresetBridge.readInt(attr.centerY, 0); // aca.java:27 getOriginCenterY()
      d.r = XyPresetBridge.readInt(attr.radius, 0); // aca.java:30 getR() = attribute.radius（px）
      if (d.r < 0) {
        XyPresetBridge.warn(warnings,
          `direction.attribute.radius=${d.r}（负哨兵）：源实现不裁剪，将按 r*3240/screenMin 缩放成负数写入 u16（不确定项 2）`);
      }
    }
    d.up = XyPresetBridge.readInt(raw.up, XyBridgeConst.DIR_KEY_MISSING); // aca.java:22
    d.right = XyPresetBridge.readInt(raw.right, XyBridgeConst.DIR_KEY_MISSING); // :23
    d.down = XyPresetBridge.readInt(raw.down, XyBridgeConst.DIR_KEY_MISSING); // :24
    d.left = XyPresetBridge.readInt(raw.left, XyBridgeConst.DIR_KEY_MISSING); // :25
    d.walkOn = XyPresetBridge.readInt(raw.walk_on, 0); // aca.java:32 外层字段
    d.walkKey = XyPresetBridge.readInt(raw.keycode_walk, 0); // aca.java:34
    if (d.walkOn === XyBridgeConst.WALK_ON && d.walkKey <= 0) {
      XyPresetBridge.warn(warnings,
        'direction.walk_on=1 但 keycode_walk 未绑定（0）：编码器仍会写静步尾 [132][0][130]（源实现同样如此）');
    }
    return d;
  }

  /** 鼠标（`acf.java`；灵敏度取 moveSpeed，见文件头「陷阱 1」） */
  private static buildMouse(attr: XyJsonMouseAttr | null, warnings: Array<string>): XyMouse {
    const m: XyMouse = new XyMouse();
    if (attr === null) {
      XyPresetBridge.warn(warnings, 'mouse 缺少 attribute：圆心与灵敏度按 0 处理');
      return m;
    }
    m.centerX = XyPresetBridge.readInt(attr.centerX, 0); // acf.java:23
    m.centerY = XyPresetBridge.readInt(attr.centerY, 0);
    m.moveSpeed = XyPresetBridge.readInt(attr.moveSpeed, 0); // acf.java:26（0 → 编码器取 32）
    const hasSpeed: boolean = attr.speed !== undefined && attr.speed !== null;
    const hasMoveSpeed: boolean = attr.moveSpeed !== undefined && attr.moveSpeed !== null;
    if (hasSpeed && !hasMoveSpeed) {
      XyPresetBridge.warn(warnings,
        `mouse 只带 attribute.speed=${attr.speed}（运行期速度字段，MouseBean.getSpeed() 不读它）；` +
          'moveSpeed 按 0 处理 → 编码器取默认 32（出厂样本即此形态）');
    }
    return m;
  }

  /** 摇杆（`ace.java`） */
  private static buildMotion(raw: XyJsonMotion, index: number, warnings: Array<string>): XyMotion {
    const m: XyMotion = new XyMotion();
    let attr: XyJsonMotionAttr | null = null;
    if (raw.attribute !== undefined && raw.attribute !== null && typeof raw.attribute === 'object') {
      attr = raw.attribute;
    }
    m.motionId = XyPresetBridge.readInt(raw.motionId, XyBridgeConst.MOTION_ID_MISSING); // ace.java:26
    if (raw.motionId === undefined || raw.motionId === null) {
      XyPresetBridge.warn(warnings,
        `motions[${index}] 缺少顶层 motionId：按 0 处理 → 编码成 134（KMC_SPACE），不是 130（KMC_RIGHT_SHIFT）`);
    }
    if (attr === null) {
      XyPresetBridge.warn(warnings, `motions[${index}] 缺少 attribute：圆心/半径/锁跑键按 0 处理`);
      return m;
    }
    m.centerX = XyPresetBridge.readInt(attr.centerX, 0); // ace.java:27
    m.centerY = XyPresetBridge.readInt(attr.centerY, 0);
    m.r = XyPresetBridge.readInt(attr.r, 0); // ace.java:30（px）
    m.lockRun = XyPresetBridge.readInt(attr.lock_run, 0); // ace.java:32
    if (m.r < 0) {
      XyPresetBridge.warn(warnings,
        `motions[${index}].attribute.r=${m.r}（负哨兵）：源实现不裁剪，将缩放成负数写入 u16（不确定项 2）`);
    }
    return m;
  }

  /** 单个按键（`acd.java`）：`onDown` 优先，退化到紧凑平铺写法 */
  private static buildKey(raw: XyJsonKey, index: number, warnings: Array<string>): XyKey {
    const k: XyKey = new XyKey();
    let attr: XyJsonKeyAttr | null = null;
    if (raw.attribute !== undefined && raw.attribute !== null && typeof raw.attribute === 'object') {
      attr = raw.attribute;
    }
    let down: XyJsonEvent | null = null;
    if (attr !== null && attr.onDown !== undefined && attr.onDown !== null &&
      typeof attr.onDown === 'object') {
      down = attr.onDown;
    }

    // type / x / y / endX / endY：优先 attribute.onDown（原始 schema）
    if (down !== null) {
      k.type = XyPresetBridge.readInt(down.type, XyBridgeConst.KEY_TYPE_MISSING);
      k.x = XyPresetBridge.readInt(down.x, 0);
      k.y = XyPresetBridge.readInt(down.y, 0);
      k.endX = XyPresetBridge.readInt(down.endX, XyBridgeConst.EVENT_END_DEFAULT);
      k.endY = XyPresetBridge.readInt(down.endY, XyBridgeConst.EVENT_END_DEFAULT);
    } else if (raw.type !== undefined && raw.type !== null) {
      // 紧凑写法（内置 presets/*.json）
      k.type = XyPresetBridge.readInt(raw.type, XyBridgeConst.KEY_TYPE_MISSING);
      k.x = XyPresetBridge.readInt(raw.x, 0);
      k.y = XyPresetBridge.readInt(raw.y, 0);
      k.endX = XyPresetBridge.readInt(raw.endX, XyBridgeConst.EVENT_END_DEFAULT);
      k.endY = XyPresetBridge.readInt(raw.endY, XyBridgeConst.EVENT_END_DEFAULT);
    } else {
      XyPresetBridge.warn(warnings,
        `keys[${index}] 缺少 attribute.onDown 且无平铺 type：按 type=0/x=0/y=0 处理（acd 不产生字节，记录数仍 +1）`);
    }
    if (k.type === XyBridgeConst.KEY_TYPE_MISSING) {
      XyPresetBridge.warn(warnings,
        `keys[${index}] type 缺失或为 0：acd 无对应分支，不产生字节（记录数仍 +1）`);
    } else if (XyBridgeConst.SERIALIZED_TYPES.indexOf(k.type) < 0) {
      XyPresetBridge.warn(warnings,
        `keys[${index}] type=${k.type} 不在 acd 的 9 个分支内（1/3/7/8/10/13/17/20/23），不产生字节（记录数仍 +1）`);
    }
    if (down !== null && (down.x === undefined || down.y === undefined)) {
      XyPresetBridge.warn(warnings, `keys[${index}] onDown 缺 x 或 y：按 0 处理`);
    }
    if (k.type === XyOp.TYPE_DOUBLE_POINT && down !== null &&
      (down.endX === undefined || down.endY === undefined)) {
      XyPresetBridge.warn(warnings,
        `keys[${index}] type=10 缺 onDown.endX/endY：第二点按 (0,0) 处理（编辑器哨兵应为 -101）`);
    }

    // keyCode：键对象顶层（KeyBean.keyCode，内部键码域）
    if (raw.keyCode === undefined || raw.keyCode === null) {
      XyPresetBridge.warn(warnings, `keys[${index}] 缺 keyCode：按 0（未绑定）处理`);
    }
    k.keyCode = XyPresetBridge.readInt(raw.keyCode, XyBridgeConst.KEY_CODE_MISSING);

    if (attr !== null) {
      k.freq = XyPresetBridge.readInt(attr.freq, 0); // acd.java:108/135/190
      k.upmouse = XyPresetBridge.readInt(attr.upmouse, 0); // acd.java:77/159/181/197
      k.r = XyPresetBridge.readInt(attr.r, 0); // acd.java:221（仅 type3）
      k.mobaController = XyPresetBridge.readInt(attr.mobaController, 0); // acd.java:217
      let support: XyJsonSupport | null = null;
      if (attr.support !== undefined && attr.support !== null && typeof attr.support === 'object') {
        support = attr.support;
      }
      k.switchKey = support === null ? 0 : XyPresetBridge.readInt(support.switchKey, 0); // acd.java:115
      let macro: XyJsonMacro | null = null;
      if (attr.macroAttribute !== undefined && attr.macroAttribute !== null &&
        typeof attr.macroAttribute === 'object') {
        macro = attr.macroAttribute;
      }
      k.macroId = macro === null ? 0 : XyPresetBridge.readInt(macro.macroId, 0); // acd.java:209-212
      if (k.type === XyOp.TYPE_MACRO_UTMAN) {
        // 宏槽位索引由编码器算（acv.java:257-269），本层只如实填 macroId
        k.macroIndex = -1;
        k.macroValid = true;
        if (macro === null) {
          XyPresetBridge.warn(warnings,
            `keys[${index}] type=23 缺 attribute.macroAttribute.macroId：按 0 处理`);
        }
      }
      if (attr.points !== undefined && attr.points !== null) {
        if (!Array.isArray(attr.points)) {
          XyPresetBridge.warn(warnings, `keys[${index}].attribute.points 不是数组，已忽略`);
        } else {
          const pts: Array<XyJsonPoint> = attr.points;
          for (let j = 0; j < pts.length; j++) {
            const rawPt: XyJsonPoint | null = XyPresetBridge.asPoint(pts[j]);
            if (rawPt === null) {
              XyPresetBridge.warn(warnings, `keys[${index}].attribute.points[${j}] 不是对象，已跳过`);
              continue;
            }
            const p: XyPoint = new XyPoint();
            p.x = XyPresetBridge.readInt(rawPt.x, 0); // PointBeanPercent.getOriginX
            p.y = XyPresetBridge.readInt(rawPt.y, 0);
            k.points.push(p);
          }
        }
      }
    }
    if (k.type === XyOp.TYPE_MUTIPOINT && k.points.length === 0) {
      XyPresetBridge.warn(warnings,
        `keys[${index}] type=8（分身触点）但 attribute.points 为空：不产生字节（acd.java:141-152 遍历 points）`);
    }
    return k;
  }

  /** `abw.e()`：把第一个 type==20 按键的 support1..4 写进 4 字节尾包 */
  private static fillSupport(raw: XyJsonKey, support: Uint8Array): void {
    if (raw.attribute === undefined || raw.attribute === null || typeof raw.attribute !== 'object') {
      return;
    }
    const attr: XyJsonKeyAttr = raw.attribute;
    if (attr.support === undefined || attr.support === null || typeof attr.support !== 'object') {
      return;
    }
    const s: XyJsonSupport = attr.support;
    support[0] = XyPresetBridge.readInt(s.support1, 0) & 0xFF;
    support[1] = XyPresetBridge.readInt(s.support2, 0) & 0xFF;
    support[2] = XyPresetBridge.readInt(s.support3, 0) & 0xFF;
    support[3] = XyPresetBridge.readInt(s.support4, 0) & 0xFF;
  }

  /** 未序列化类型汇总一条 warning（避免每个键刷一条） */
  private static warnUnsupportedTypes(keys: Array<XyKey>, warnings: Array<string>): void {
    const seen: Array<number> = [];
    for (let i = 0; i < keys.length; i++) {
      const t: number = keys[i].type;
      if (XyBridgeConst.SERIALIZED_TYPES.indexOf(t) >= 0) {
        continue;
      }
      if (seen.indexOf(t) >= 0) {
        continue;
      }
      seen.push(t);
    }
    if (seen.length > 0) {
      XyPresetBridge.warn(warnings,
        `存在 acd 不序列化的控件类型 [${seen.join(',')}]：这些控件不产生字节，但记录数仍按原版各 +1`);
    }
  }

  // ══════════════════════════════════════════════════ 小工具

  /** 读整数：缺省/null/非 number/非有限值一律给默认（Gson 0 值语义） */
  private static readInt(v: number | null | undefined, def: number): number {
    if (v === undefined || v === null) {
      return def;
    }
    if (typeof v !== 'number') {
      return def; // 手写 JSON 里的字符串数值也不猜，直接给默认
    }
    const n: number = v;
    return Number.isFinite(n) ? Math.trunc(n) : def;
  }

  /** 槽位：A=1 / M=2；非法值给 A 并告警（`acc.java:20` 只写 1 字节） */
  private static readSlot(slot: number, warnings: Array<string>): number {
    if (slot === XyBridgeConst.SLOT_A || slot === XyBridgeConst.SLOT_M) {
      return slot;
    }
    XyPresetBridge.warn(warnings,
      `slot=${slot} 非法（A=1 / M=2），按 A=1 处理`);
    return XyBridgeConst.SLOT_A;
  }

  /** gameId：只写低 8 位（`acc.java:22`）；越界告警并夹取 */
  private static readGameId(gameId: number, warnings: Array<string>): number {
    if (!Number.isFinite(gameId)) {
      XyPresetBridge.warn(warnings, `gameId 非法（${gameId}），按 0 处理`);
      return 0;
    }
    const g: number = Math.trunc(gameId);
    if (g < 0 || g > XyBridgeConst.GAME_ID_MAX) {
      XyPresetBridge.warn(warnings, `gameId=${g} 越界（0..${XyBridgeConst.GAME_ID_MAX}），已按低 8 位夹取`);
      return ((g % 256) + 256) % 256;
    }
    return g;
  }

  private static asMotion(v: XyJsonMotion | null | undefined): XyJsonMotion | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  private static asKey(v: XyJsonKey | null | undefined): XyJsonKey | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  private static asPoint(v: XyJsonPoint | null | undefined): XyJsonPoint | null {
    if (v === undefined || v === null || typeof v !== 'object') {
      return null;
    }
    return v;
  }

  /**
   * Java `String.split("/", 4)` 的等价实现：按 `/` **最多切 3 次**，第 4 段保留余下全部内容。
   * 返回 4 段（第 4 段可能为空串）；不足 4 段时返回实际段数（调用方据此报错）。
   * 不用 JS 的 `line.split('/', 4)`：JS 语义是"全切后截断成 4 个"，会把 JSON 里带 `/` 的部分丢掉。
   */
  private static splitPrefix(line: string): Array<string> {
    const out: Array<string> = [];
    let rest: string = line;
    for (let i = 0; i < 3; i++) {
      const idx: number = rest.indexOf('/');
      if (idx < 0) {
        return out;
      }
      out.push(rest.substring(0, idx));
      rest = rest.substring(idx + 1);
    }
    out.push(rest);
    return out;
  }

  /** 多行提示（`.d` 一个文件 = 多份预设） */
  private static multiLineNote(lineCount: number): string {
    return `文本含 ${lineCount} 个非空行（同一游戏的多（机型×宽高比）预设），仅转换首行；` +
      '需要其它机型/宽高比请先按 device+ratio 选取行再传入';
  }

  private static warn(warnings: Array<string>, msg: string): void {
    if (msg.length === 0) {
      return;
    }
    if (warnings.length < XyBridgeConst.WARN_MAX) {
      warnings.push(msg);
    } else if (warnings.length === XyBridgeConst.WARN_MAX) {
      warnings.push(`（警告已达 ${XyBridgeConst.WARN_MAX} 条上限，后续省略）`);
    }
  }

  private static isPlainObject(v: Object | null | undefined): boolean {
    if (v === null || v === undefined) {
      return false;
    }
    if (Array.isArray(v)) {
      return false;
    }
    return typeof v === 'object';
  }

  private static stripBom(text: string): string {
    if (text === undefined || text === null || text.length === 0) {
      return '';
    }
    if (text.charCodeAt(0) === 0xFEFF) {
      return text.substring(1);
    }
    return text;
  }

  private static errText(e: Object): string {
    if (e === null || e === undefined) {
      return '未知错误';
    }
    if (typeof e === 'string') {
      return e as string;
    }
    const err: Error = e as Error;
    return err.message === undefined ? `${e}` : err.message;
  }
}
