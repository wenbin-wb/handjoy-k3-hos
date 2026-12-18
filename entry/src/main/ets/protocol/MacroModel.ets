/**
 * 按键宏（Macro）数据模型：对应 Android 侧
 * `com/handjoy/utman/touchservice/entity/MacroUtmanBean.java`、`MacroKeyBean.java`、`PointBean.java`，
 * 以及写入链路 `z1/aby.java`（MacroWriteParams）。行号均为 `re/android/jadx/sources/` 反编译源码真实行号。
 *
 * ══════════════════════ 字段语义（Gson 名 ↔ JSON key）══════════════════════
 * 源实现用 Gson 直接读写字段名（`akw.a(json, MacroUtmanBean.class)`，`MacroUtmanBean.java:47`；
 * `sk.a(xxx, MacroUtmanBean.class)`，`acv.java:252`），三个 Bean 上**没有** `@SerializedName`，
 * 因此 JSON key 就是 Java 字段名，落盘文件为 `touchdata/<pkg>/macro/macro_touch.d`（`acv.java:246`）。
 *
 * MacroUtmanBean（一个宏）
 * ┌ JSON key ─┬ Java 字段 ────┬ 语义 ─────────────────────────────────────────────┬ 依据 ────────────────┐
 * │ actions   │ ArrayList     │ 动作列表（顺序即执行顺序，编码顺序也照此）        │ MacroUtmanBean.java:14 │
 * │ id        │ int id        │ 宏 id（**不是**槽位；与 KeyBean.macroId 对应）    │ MacroUtmanBean.java:15 │
 * │ isOffical │ boolean       │ 官方预设标记（只影响 UI）                         │ MacroUtmanBean.java:16 │
 * │ name      │ String        │ 宏名（只影响 UI）                                 │ MacroUtmanBean.java:17 │
 * │ runMode   │ int           │ 运行模式（1=单次 / 2=循环；新基准 yx 会编码循环跳转）│ MacroUtmanBean.java:18 │
 * │ selected  │ boolean       │ 选中态（只影响 UI）                               │ MacroUtmanBean.java:19 │
 * └───────────┴───────────────┴──────────────────────────────────────────────────┴───────────────────────┘
 * 源实现只在两个条件同时成立时才把宏写进外设：被 type23 按键引用（`KeyBean.attribute.macroAttribute.macroId`）
 * **且** `actions.size() > 0`（`acv.java:259`）。
 *
 * MacroKeyBean（一个动作）→ 本文件 `MacroAction`
 * ┌ JSON key ──────┬ 本模型字段 ──────┬ 语义 ────────────────────────────────────────────────┬ 依据 ─────────────────┐
 * │ type           │ type             │ 101=点击 102=滑动（`MacroKeyBean.java:6-7`，aby switch）│ MacroKeyBean.java:21-27│
 * │ startX         │ x                │ **5760×3240 设计坐标**起点；aby 读 getOriginStartX()   │ MacroKeyBean.java:33-36│
 * │ startY         │ y                │ 同上，getOriginStartY()                               │ MacroKeyBean.java:45-48│
 * │ endX           │ endX             │ 设计坐标终点，getOriginEndX()（仅 type102 用）        │ MacroKeyBean.java:57-60│
 * │ endY           │ endY             │ 同上，getOriginEndY()                                 │ MacroKeyBean.java:69-72│
 * │ delay          │ delayMs          │ 动作**前**延时（ms），写入时 /15                      │ MacroKeyBean.java:77-79│
 * │ duration       │ durationMs       │ 按住时长（ms），源码默认 15，写入时 /15（仅 101）     │ MacroKeyBean.java:85-87│
 * │ startDuration  │ startDurationMs  │ 按下后停留（ms），写入时 /15（仅 102）                │ MacroKeyBean.java:101-103│
 * │ endDuration    │ endDurationMs    │ 抬起前停留（ms），写入时 /15（仅 102）                │ MacroKeyBean.java:109-111│
 * │ slideDuration  │ slideDurationMs  │ 滑动总时长（ms），源码默认 90，用于算速度（仅 102）    │ MacroKeyBean.java:117-119│
 * │ cancelRepeat   │ cancelRepeat     │ 取消连点（循环宏第二遍过滤此动作，yx.java:29-40）      │ MacroKeyBean.java:125-131│
 * │ totalTime      │ （不建模）       │ `transient`，Gson 不落盘                              │ MacroKeyBean.java:16   │
 * └────────────────┴──────────────────┴──────────────────────────────────────────────────────┴───────────────────────┘
 *
 * ── 三处必须注意的源码事实（都已在 `MacroCodec` 中逐字节照抄）──────────────────
 * 1. **坐标不换算屏幕尺寸**：`aby.java:38,60` 传给 `BaseBean.devicePointTransform` 的是
 *    `getOriginStartX/Y`、`getOriginEndX/Y`（设计坐标原值）；`MacroKeyBean.getStartX()`（会乘
 *    `screenWidth/5760`）**没有被 aby 使用**。因此本模型的 x/y/endX/endY 一律是 5760×3240 设计坐标。
 * 2. **时间全部按 15ms 一档、写成单字节**：`aby.java:41,52,58,69` 都是 `a(x / 15)`，
 *    `aej.a(int)`（`aej.java:23-29`）只取低 8 位。故 15ms 以下的值写 0、≥3840ms 的值会回绕。
 * 3. **`MacroKeyBean` 的两个字段有非 0 默认值**：`duration = 15`、`slideDuration = 90`
 *    （`MacroKeyBean.java:18-19`）。本契约按脚手架要求全部初始化为 0，**语义差异如下**：
 *    - `durationMs = 0`：aby 走 `duration <= 0` 分支，**不写** `20 00`（`aby.java:48-49`）——等价于源实现的 0；
 *    - `slideDurationMs = 0`：aby 的 `dist / slideDuration` 是 **Java 整型除法**，分母 0 会抛
 *      `ArithmeticException`（`aby.java:62`）——源实现在这里会崩，本移植改为写 speed=0 并置
 *      `MacroCodec.lastEncodeNote`，同时 `MacroCodec.validate()` 给出错误。**构造滑动动作请显式设 90（或其它 >0 值）。**
 */

/** 动作类型：点击（`MacroKeyBean.TYPE_MACRO_CLICK` = 101，`MacroKeyBean.java:6`） */
export const MACRO_TYPE_CLICK: number = 101;
/** 动作类型：滑动（`MacroKeyBean.TYPE_MACRO_SLIDE` = 102，`MacroKeyBean.java:7`） */
export const MACRO_TYPE_SLIDE: number = 102;
/**
 * 执行方式：单次（1）/ 循环（2）。
 * 依据：`KeyBean.MacroAttribute.runMode` 默认 1（`KeyBean.java:124`），
 * `DragViewConfigKeyRecordMacroUtman2.java:506-517` 点「单次执行」→ setRunMode(1)、
 * 点「循环执行」→ setRunMode(2)；Android 侧由手机端宏播放服务读取
 * （`touchservice/service/a.java:486`：`getRunMode() == 2` 传入 loop 标志）。
 * ⚠ 1.30.3.3326 `z1/yx.java:45-51`：`runMode == 2 && 过滤 cancelRepeat 后动作数 > 0` 时，
 * 宏字节先编码原动作、再编码过滤后的动作并追加 `[34][g]`（0x22 循环跳转），最后写 `[00]`。
 * 旧包 `aby.java#c()` 不读 runMode；本仓自 2026-12-18 第十轮（#96）按新基准编码循环宏。
 */
export const MACRO_RUN_SINGLE: number = 1;
/** 执行方式：循环（2，见 `MACRO_RUN_SINGLE` 注释） */
export const MACRO_RUN_LOOP: number = 2;

/**
 * `MacroKeyBean.MACRO_KEY_LIMIT` = 5（`MacroKeyBean.java:5`）。
 * ⚠ 不确定：该常量在反编译源码里**只有定义、没有任何引用点**（全量 grep 仅命中 `MacroKeyBean.java:5`），

/** 设备端宏槽位数上限（`acv.java:262` 的 `arrayList2.size() < 5`） */
export const MACRO_SLOT_MAX: number = 5;
/** 单宏字节硬上限（`adl.java:135-137`：`bArr.length > 250` 返回 -3） */
export const MACRO_BYTES_LIMIT: number = 250;
/** 编码缓冲容量（`aby.java:33` 的 `new aej(300)`） */
export const MACRO_BUFFER_CAP: number = 300;
/** 时间量化单位：延时/时长写入值 = ms / 15（`aby.java:41,52,58,69`） */
export const MACRO_TIME_UNIT_MS: number = 15;
/** 单字节可表示的最大时间档位：255（`aej.a(int)` 只取低 8 位，`aej.java:27`） */
export const MACRO_TIME_UNITS_MAX: number = 255;

/**
 * 一个宏动作（`MacroKeyBean`）。坐标为 **5760×3240 设计坐标**，编码时才做
 * `BaseBean.devicePointTransform`（`BaseBean.java:52-57`：x' = 3240 - y，y' = x）。
 */
export class MacroAction {
  /** 101=点击 / 102=滑动（`MacroKeyBean.java:6-7`；aby 的 switch 只处理这两个值，`aby.java:46-72`） */
  type: number = MACRO_TYPE_CLICK;
  /** 起点 X（设计坐标，`getOriginStartX()`） */
  x: number = 0;
  /** 起点 Y（设计坐标，`getOriginStartY()`） */
  y: number = 0;
  /** 滑动终点 X（设计坐标，`getOriginEndX()`；仅 type=102 使用） */
  endX: number = 0;
  /** 滑动终点 Y（设计坐标，`getOriginEndY()`；仅 type=102 使用） */
  endY: number = 0;
  /** 动作前延时（ms，`MacroKeyBean.delay`）：>0 才写 `20 <ms/15>` */
  delayMs: number = 0;
  /** 按住时长（ms，`MacroKeyBean.duration`，源码默认 15）：>0 才写 `20 <ms/15>`（仅 type=101） */
  durationMs: number = 0;
  /** 按下后停留（ms，`MacroKeyBean.startDuration`）：>0 才写 `20 <ms/15>`（仅 type=102） */
  startDurationMs: number = 0;
  /** 抬起前停留（ms，`MacroKeyBean.endDuration`）：>0 才写 `20 <ms/15>`（仅 type=102） */
  endDurationMs: number = 0;
  /** 滑动总时长（ms，`MacroKeyBean.slideDuration`，源码默认 90）：速度 = dist / 本值 * 15（仅 type=102） */
  slideDurationMs: number = 0;
  /**
   * 取消连点（`MacroKeyBean.cancelRepeat`，默认 false）。新基准 `z1/yx.java:29-40` 的 `a(list)`
   * 过滤掉 `cancelRepeat=true` 的动作，循环宏第二遍只编码其余动作（单次宏不受它影响）。
   */
  cancelRepeat: boolean = false;
}

/** 一个宏（`MacroUtmanBean`）：`macroId` 与原版 `id` 对应，写入设备时映射为 0..4 槽位 */
export class MacroDef {
  /** 宏 id（`MacroUtmanBean.getId()`，`MacroUtmanBean.java:59-65`）；与 `KeyBean.macroId` 关联 */
  macroId: number = 1;
  /** 宏名（`MacroUtmanBean.getName()`，只影响 UI） */
  name: string = '';
  /**
   * 执行方式（1=单次 / 2=循环；`MacroUtmanBean.runMode`，`MacroUtmanBean.java:18`）。
   * 新基准 `z1/yx.java:45-51`：循环(2)且过滤后动作非空 → 追加第二遍 + `[34][len]` 循环跳转。
   */
  runMode: number = MACRO_RUN_SINGLE;
  /** 动作列表（`MacroUtmanBean.getActions()`），顺序即编码顺序 */
  actions: Array<MacroAction> = [];
}

/**
 * 一份宏集合（等价于 `macro_touch.d` 里的 `MacroUtmanBean[]`）。
 * 槽位数按设备能力（BLE 5 槽 `zo.java:48` / USB 10 槽 `zn.java:21`），
 * 由 `MacroCodec.orderForDevice(set, limit)` 决定。
 *
 * ⚠ 移植假设（必须由调用方保证）：原版遍历的是**映射里的 type23 按键顺序**
 * （`acv.java:256-265` 的 `paramsBean.getKeys()`），本模型没有按键列表，
 * 因此约定 `macros` 数组**按原版收集顺序**（即 type23 按键出现顺序）填好。
 * 若顺序不同，槽位编号会与原版不同（字节格式不变，但 `[136][key][macroIndex]` 里的索引会变）。
 */
export class MacroSet {
  /** 宏列表，按原版收集顺序排列；只有前 slotLimit 个「有动作」的宏会被写入设备 */
  macros: Array<MacroDef> = [];
}
