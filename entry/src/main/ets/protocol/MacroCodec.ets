/**
 * 按键宏编码（外设侧「宏」表）：`z1/aby.java#c()` 的逐字节移植 + 槽位映射（`acv.java:255-265`）+
 * 容量校验（`adl.java:129-166`）。行号均为 `re/android/jadx/sources/` 反编译源码真实行号。
 *
 * ══════════════════════ 一个宏的字节流（`aby.java#c():32-79`）══════════════════════
 * 每个动作依次产出（`aej` 是定长顺序写缓冲，`a(int)`=1 字节、`b(int)`=2 字节小端）：
 *
 *   点击（type = 101，`aby.java:47-54`）：
 *     [20][delay/15]?                  ← 仅 delay > 0（`:39-42`）  20 = 0x20 = 32
 *     [01][X u16LE][Y u16LE]           ← 落下点（`:43-45`）       X/Y 是 **变换后** 的设备坐标
 *     [20][duration/15]?               ← 仅 duration > 0（`:48-53`）
 *     [03]                             ← 动作结束（`:73`）
 *
 *   滑动（type = 102，`aby.java:55-71`）：
 *     [20][delay/15]?                  ← 仅 delay > 0（`:39-42`）
 *     [01][X u16LE][Y u16LE]           ← 起点（`:43-45`）
 *     [20][startDuration/15]?          ← 仅 startDuration > 0（`:56-59`）
 *     [02][speed][endX u16LE][endY u16LE]  ← 滑动（`:61-64`）
 *     [20][endDuration/15]?            ← 仅 endDuration > 0（`:65-70`）
 *     [03]                             ← 动作结束（`:73`）
 *
 *   其它 type：switch 无对应 case（`aby.java:46-72` 只有 101/102，**没有 default**），
 *   所以只写出 `[01][X][Y][03]`，不产生任何时间/滑动字节。
 *
 *   整宏尾部：`actions` 非空时补一个 `[00]`（`aby.java:75-77`）；`actions` 为空则**整份 0 字节**。
 *   例（点击 @设计坐标(1000,2000)、duration=150，无延时）：`01 D8 04 E8 03 20 0A 03 00`。
 *
 * ══════════════════════ 换算公式（照抄，不许"优化"）══════════════════════
 * 1. 坐标：`BaseBean.devicePointTransform`（`BaseBean.java:52-57`）：devX = 3240 - designY，
 *    devY = designX。输入是 `getOriginStartX/Y`、`getOriginEndX/Y` 的**设计坐标原值**
 *    （`aby.java:38,60`），与屏幕分辨率无关。
 * 2. 时间：`delay/15`、`duration/15`、`startDuration/15`、`endDuration/15`
 *    （`aby.java:41,52,58,69`）——**Java 整型除法（向 0 截断）**，再经 `aej.a(int)` 只取低 8 位
 *    （`aej.java:23-29`）。故 1..14ms 一律写 0，≥3840ms 回绕。
 * 3. 滑动速度（`aby.java:62`，**先对 sqrt 取整、再整型除法、再乘 15**）：
 *      speed = ((int) Math.sqrt(dx² + dy²)) / slideDuration * 15
 *    其中 dx/dy 用 **变换后** 的设备坐标差；`/` 是 Java int 除法；
 *    `(int) Math.sqrt(...)` 是截断（不是四舍五入）。
 *    例：dx=dy=1000 → sqrt=1414.21 → (int)=1414 → 1414/90=15 → 15*15=225=0xE1。
 *    ⚠ slideDuration = 0 时 Java 抛 `ArithmeticException`（整型除零）——本移植写 speed=0
 *    并置 `lastEncodeNote`，同时 `validate()` 报错（源实现没有这个兜底）。
 *
 * ══════════════════════ 传输层（不属本文件，仅说明字节去哪了）══════════════════════
 * `aby.java` 只产出 `bytes`，分包由 `adl.java#a(byte[], long, byte)`（`:129-166`）负责：
 *   头包 4 字节 `[FF, len, chunks, index]`（`:144`，`index` 就是宏槽位 0..4），
 *   然后逐块发数据；`chunks = (len - 1) / A + 1`，块大小 A 见 `adl.java:71-75`
 *   （v3 服务 = 16 字节/块且带 `[EF, seq]` 头，`:246-252`；老服务 = 70 字节/块且无头，`:253-255`）。
 *   整宏 > 250 字节直接返回 -3（`:135-137`）；单次应答超时 5000ms（`abx.java:30`）。
 *   对应的鸿蒙实现在 `ble/HjBleCentral.writeXiaoyaoMacro(bytes, index)`，本文件不重复实现。
 *
 * ══════════════════════ 宏 ↔ 按键联动（`acv.java:209-273`、`acd.java:209-213`）══════════════
 * 写包前先收集宏（`acv.java:255-265`）：遍历映射里的按键，对 `type == 23` 的按键查其
 * `macroAttribute.macroId` 对应的宏，**宏存在且 actions.size() > 0** 时：
 *   `acd.a.put(macroId, 已收集个数)`（`:260`，HashMap，同 id 后写覆盖先写）；
 *   若已收集个数 < 5 则把 macroId 追加进列表（`:261-263`）。
 * 随后按列表下标 i 作为槽位逐个写入（`:266-271` 的 `abyVar.a(i)`）。
 * 写映射时 type23 按键输出 `[136][key][macroIndex]`（`acd.java:209-213`，136 = KMC_RIGHT_WIN）
 * ——`macroIndex` 就是这里的槽位号，取值 0..4。
 *
 * 原版两处"怪行为"（本移植的选择已在各自方法注释里标注）：
 *  a) 第 6 个及以后的宏：`put` 仍会写 `下标 = 5`（`:260` 在 `< 5` 判断之前），
 *     于是 `acd.java:212` 会把 `5` 写进指令流，而槽位 5 根本没有宏数据。本移植按契约
 *     `slotIndexOf` 返回 -1（调用方据此不写该记录），**这是刻意差异**。
 *  b) 同一个宏被两个 type23 按键引用：宏会被**重复占两个槽位**（`:261-263` 不去重），
 *     而 `acd.a` 里该 macroId 的索引被后一次 `put` 覆盖 → 按键最终引用后一个槽位。
 *     `slotIndexOf` 相应返回**最后一次出现**的下标（与 HashMap 覆盖语义一致）。
 */
import {
  MACRO_BUFFER_CAP,
  MACRO_BYTES_LIMIT,
  MACRO_RUN_LOOP,
  MACRO_SLOT_MAX,
  MACRO_TIME_UNIT_MS,
  MACRO_TIME_UNITS_MAX,
  MACRO_TYPE_CLICK,
  MACRO_TYPE_SLIDE,
  MacroAction,
  MacroDef,
  MacroSet
} from './MacroModel';
import { XY_HEIGHT_PRECISION, XY_WIDTH_PRECISION } from './XiaoyaoModel';

/** `aby.java` 里出现的结构性单字节常量（都是 `aej.a(int)` 写的字面量，不是 HjKeyEvent 键码） */
export class MacroOp {
  /** 时间前缀 `aej.a(32)`（`aby.java:40,51,57,68`）；32 = 0x20 = 空格键的 HID 值，此处是"延时"指令 */
  static readonly DELAY: number = 32;
  /** 触摸落下 `aej.a(1)`（`aby.java:43`） */
  static readonly TOUCH_DOWN: number = 1;
  /** 滑动标记 `aej.a(2)`（`aby.java:61`） */
  static readonly SLIDE: number = 2;
  /** 触摸抬起 `aej.a(3)`（`aby.java:73`） */
  static readonly TOUCH_UP: number = 3;
  /** 宏结束 `aej.a(0)`（`aby.java:76`） */
  static readonly MACRO_END: number = 0;
  /** 循环宏跳转前缀 `[34][d]`（1.30.3.3326 `z1/yx.java:49-50`；34 = 0x22） */
  static readonly LOOP_JUMP: number = 34;
}

/**
 * 定长顺序写缓冲，语义对齐 `z1/aej.java`（容量来自 `aby.java:33` 的 `new aej(300)`）：
 * `u8` = `aej.a(int)`（越界静默丢弃）、`u16` = `aej.b(int)`（小端 2 字节）。
 * 与 Java 的唯一差异：Java 越界时只是 `g(i)` 返回 true 后跳过（`aej.java:23-29`），
 * 本移植额外置 `truncated` 暴露给调用方（不改变字节）。
 */
class MacroByteWriter {
  private readonly cap: number;
  private readonly buf: Uint8Array;
  private w: number = 0;
  truncated: boolean = false;

  constructor(cap: number) {
    this.cap = cap;
    this.buf = new Uint8Array(cap);
    for (let i = 0; i < cap; i++) {
      this.buf[i] = 0xFF; // aeh.java:22 Arrays.fill(b, (byte) -1)
    }
  }

  /** `aej.a(int)`：写 1 字节（`(byte) i` 只保留低 8 位） */
  u8(v: number): void {
    if (this.w + 1 > this.cap) {
      this.truncated = true;
      return;
    }
    this.buf[this.w] = v & 0xFF;
    this.w++;
  }

  /** `aej.b(int)`：写 2 字节小端（`aej.java:31-43`） */
  u16(v: number): void {
    if (this.w + 2 > this.cap) {
      this.truncated = true;
      return;
    }
    this.buf[this.w] = v & 0xFF;
    this.buf[this.w + 1] = (v >> 8) & 0xFF;
    this.w += 2;
  }

  /** 已写入字节数（`aej.d()`） */
  get length(): number {
    return this.w;
  }

  /** 取 [0, length) 的有效字节（`aby.java:78` 的 `aej.a(0, aejVar.d())`） */
  slice(): Uint8Array {
    const out: Uint8Array = new Uint8Array(this.w);
    for (let i = 0; i < this.w; i++) {
      out[i] = this.buf[i];
    }
    return out;
  }
}

export class MacroCodec {
  /** 设备宏槽位数：最多 5 个（`acv.java:262`；与 `XiaoyaoCodec.MACRO_SLOT_MAX` 同源） */
  static readonly MAX_MACROS: number = MACRO_SLOT_MAX;
  /** 单宏字节上限 250（`adl.java:135-137`） */
  static readonly MAX_BYTES: number = MACRO_BYTES_LIMIT;
  /** 编码缓冲容量 300（`aby.java:33`） */
  static readonly BUFFER_CAP: number = MACRO_BUFFER_CAP;

  /**
   * 上一次 `encode` 是否发生「300 字节缓冲静默丢弃」（`aej.java:23-29` 的越界语义）。
   * 源实现不返回该信息，加它是为了让 UI 能提示"宏过大"，不改变字节。
   */
  static lastEncodeTruncated: boolean = false;
  /**
   * 上一次 `encode` 遇到的「源实现会抛异常/未定义」情况（空串 = 无）。
   * 目前只有一种：`slideDurationMs = 0` 时 Java 整型除零（`aby.java:62`）。
   */
  static lastEncodeNote: string = '';

  // ────────────────────────────────────────────────────────────── 编码

  /**
   * 生成一个宏的字节流（`aby.java#c():32-79`）。
   *
   * @param macro 宏定义（坐标是 5760×3240 设计坐标）
   * @param screenMin 屏幕短边像素。**不参与计算**：源实现 `aby#c()` 全程没有屏幕尺寸换算，
   *   `aby.java:38,60` 只调 `BaseBean.devicePointTransform`（其内部用常量 3240，
   *   `BaseBean.java:52-57`）。保留该参数只为与 `XiaoyaoCodec.encode(cfg, screenMin)` 的调用习惯一致。
   * @returns 宏字节（空宏 = 长度 0）；分包/头包由 BLE 层负责（见文件头）
   */
  static encode(macro: MacroDef, screenMin: number,
    bufferCap: number = MacroCodec.BUFFER_CAP): Uint8Array {
    MacroCodec.lastEncodeTruncated = false;
    MacroCodec.lastEncodeNote = '';
    // screenMin 未参与任何字节计算（见上）；显式读一次以免被误改成"漏实现屏幕换算"。
    MacroCodec.checkScreenArg(screenMin);
    const w: MacroByteWriter = new MacroByteWriter(bufferCap > 0 ? bufferCap : MacroCodec.BUFFER_CAP);
    const actions: Array<MacroAction> = macro.actions;
    for (let i = 0; i < actions.length; i++) {
      MacroCodec.writeAction(w, actions[i]);
    }
    // 1.30.3.3326 `z1/yx.java:45-51` 循环宏：过滤 cancelRepeat 后若还有动作，
    // 先记下当前长度 d → 再编码过滤后的动作 → 追加 [34][d]（0x22 循环跳转）→ 末尾 [00]。
    if (macro.runMode === MACRO_RUN_LOOP) {
      let repeatable: number = 0;
      for (let i = 0; i < actions.length; i++) {
        if (!actions[i].cancelRepeat) {
          repeatable++;
        }
      }
      if (repeatable > 0) {
        const d: number = w.length; // aajVar.d()
        for (let i = 0; i < actions.length; i++) {
          if (!actions[i].cancelRepeat) {
            MacroCodec.writeAction(w, actions[i]);
          }
        }
        w.u8(MacroOp.LOOP_JUMP); // yx.java:49
        w.u8(d); // yx.java:50（aaj.a(int) 只写低 8 位）
      }
    }
    if (actions.length > 0) { // aby.java:75-77
      w.u8(MacroOp.MACRO_END);
    }
    MacroCodec.lastEncodeTruncated = w.truncated;
    return w.slice();
  }

  /** 编码单个动作（`aby.java:39-73`，循环宏两遍共用同一函数，保证字节一致）。 */
  private static writeAction(w: MacroByteWriter, a: MacroAction): void {
    const start: Array<number> = MacroCodec.devicePoint(a.x, a.y);
    if (a.delayMs > 0) { // aby.java:39
      w.u8(MacroOp.DELAY);
      w.u8(MacroCodec.timeUnits(a.delayMs)); // aby.java:41
    }
    w.u8(MacroOp.TOUCH_DOWN); // aby.java:43
    w.u16(start[0]); // aby.java:44
    w.u16(start[1]); // aby.java:45
    if (a.type === MACRO_TYPE_CLICK) { // aby.java:47-54
      if (a.durationMs > 0) {
        w.u8(MacroOp.DELAY);
        w.u8(MacroCodec.timeUnits(a.durationMs));
      }
    } else if (a.type === MACRO_TYPE_SLIDE) { // aby.java:55-71
      if (a.startDurationMs > 0) {
        w.u8(MacroOp.DELAY);
        w.u8(MacroCodec.timeUnits(a.startDurationMs)); // aby.java:58
      }
      const end: Array<number> = MacroCodec.devicePoint(a.endX, a.endY); // aby.java:60
      w.u8(MacroOp.SLIDE); // aby.java:61
      if (a.slideDurationMs === 0) {
        // 源实现在这里做 Java 整型除法，分母 0 会抛 ArithmeticException（aby.java:62）。
        // 本移植不抛异常：写 speed=0 并把偏差记进 lastEncodeNote，validate() 也会报错。
        MacroCodec.note('slideDurationMs=0：源实现 aby.java:62 整型除零会抛 ArithmeticException，本移植写 speed=0');
        w.u8(0);
      } else {
        w.u8(MacroCodec.slideSpeed(start, end, a.slideDurationMs)); // aby.java:62
      }
      w.u16(end[0]); // aby.java:63
      w.u16(end[1]); // aby.java:64
      if (a.endDurationMs > 0) {
        w.u8(MacroOp.DELAY);
        w.u8(MacroCodec.timeUnits(a.endDurationMs)); // aby.java:69
      }
    }
    // 其它 type：switch 无分支，原版同样只写 [1][x][y]（aby.java:46-72 无 default）
    w.u8(MacroOp.TOUCH_UP); // aby.java:73
  }

  /**
   * 动作个数无关的逻辑字节数（不含 300 字节缓冲的静默截断）。
   * 用于 `validate()` 报出真实长度——Java 侧超 250 时 `adl` 直接拒绝（`adl.java:135-137`），
   * 所以真实长度比缓冲里的 300 更有诊断价值。
   */
  static encodedLength(macro: MacroDef): number {
    let len: number = 0;
    const actions: Array<MacroAction> = macro.actions;
    for (let i = 0; i < actions.length; i++) {
      len += MacroCodec.actionLength(actions[i]);
    }
    // #96：循环宏第二遍（过滤 cancelRepeat）+ [34][d] 两个字节
    if (macro.runMode === MACRO_RUN_LOOP) {
      let repeatLen: number = 0;
      for (let i = 0; i < actions.length; i++) {
        if (!actions[i].cancelRepeat) {
          repeatLen += MacroCodec.actionLength(actions[i]);
        }
      }
      if (repeatLen > 0) {
        len += repeatLen + 2;
      }
    }
    if (actions.length > 0) {
      len += 1; // 宏结束 [00]
    }
    return len;
  }

  /** 单个动作的逻辑字节数（不含缓冲截断）。 */
  private static actionLength(a: MacroAction): number {
    let len: number = 0;
    if (a.delayMs > 0) {
      len += 2; // [20][delay/15]
    }
    len += 5; // [01][X u16][Y u16]
    if (a.type === MACRO_TYPE_CLICK) {
      if (a.durationMs > 0) {
        len += 2;
      }
    } else if (a.type === MACRO_TYPE_SLIDE) {
      if (a.startDurationMs > 0) {
        len += 2;
      }
      len += 6; // [02][speed][endX u16][endY u16]
      if (a.endDurationMs > 0) {
        len += 2;
      }
    }
    len += 1; // [03]
    return len;
  }

  // ────────────────────────────────────────────────────────────── 槽位

  /**
   * 宏 id → 设备槽位下标（0..4）；-1 = 不在前 5 个，不应写 `[136][key][idx]`。
   *
   * 对齐 `acv.java:255-265` 的收集顺序 + `acd.a`（`HashMap<Integer,Integer>`，`acd.java:19`）
   * 的**覆盖**语义：同一个 macroId 多次被引用时，`put` 后写覆盖先写（`acv.java:260`），
   * 所以按键最终引用的是**最后一次**出现的槽位，本方法从后往前找。
   *
   * ⚠ 与原版的刻意差异：某个 macroId 若排在第 6 个之后，原版 `put` 仍会写入 `5`
   * （`acv.java:260` 的 put 在 `size() < 5` 判断之前），随后 `acd.java:212` 会把 `5`
   * 写进指令流（指向不存在的槽位）。本方法按契约返回 -1。
   */
  static slotIndexOf(set: MacroSet, macroId: number,
    slotLimit: number = MacroCodec.MAX_MACROS): number {
    const order: Array<MacroDef> = MacroCodec.orderForDevice(set, slotLimit);
    for (let i = order.length - 1; i >= 0; i--) {
      if (order[i].macroId === macroId) {
        return i;
      }
    }
    return -1;
  }

  /**
   * 按原版收集顺序返回**会被写入设备的前 5 个宏**（槽位 0..4 即返回值的下标）。
   *
   * 规则（`acv.java:259-263`）：宏必须 `actions.size() > 0` 才参与收集（`:259`），
   * 且累计到 5 个就不再追加（`:261-263`）。
   * ⚠ 移植假设：原版遍历的是映射里的 type23 按键顺序，本模型没有按键列表，
   * 因此以 `set.macros` 的数组顺序代替（见 `MacroSet` 注释）。
   * 与源实现一致，**不做 macroId 去重**：同一宏被两个按键引用会占两个槽位。
   */
  static orderForDevice(set: MacroSet, slotLimit: number = MacroCodec.MAX_MACROS): Array<MacroDef> {
    const out: Array<MacroDef> = [];
    const macros: Array<MacroDef> = set.macros;
    const limit: number = slotLimit > 0 ? slotLimit : MacroCodec.MAX_MACROS;
    for (let i = 0; i < macros.length && out.length < limit; i++) {
      if (macros[i].actions.length > 0) {
        out.push(macros[i]);
      }
    }
    return out;
  }

  // ────────────────────────────────────────────────────────────── 校验

  /**
   * 编码前的合法性检查；返回空数组 = 通过。
   * 每条错误都在注释里给出源码依据，便于和原版行为对照。
   *
   * 注意：源实现**不做**这些检查（它直接写字节 / 直接抛异常 / 被 `adl` 拒绝），
   * 本方法是给 UI 层提前拦错的补充，不改变 `encode` 的字节结果。
   */
  static validate(macro: MacroDef, byteLimit: number = MacroCodec.MAX_BYTES,
    bufferCap: number = MacroCodec.BUFFER_CAP): Array<string> {
    const errs: Array<string> = [];
    const actions: Array<MacroAction> = macro.actions;
    if (actions.length === 0) {
      // acv.java:259 要求 actions.size() > 0，否则这个宏根本不会被写进设备
      errs.push('宏没有任何动作：源实现不会写入该宏（acv.java:259 的 actions.size() > 0 判定）');
    }
    for (let i = 0; i < actions.length; i++) {
      MacroCodec.validateAction(i, actions[i], errs);
    }
    const len: number = MacroCodec.encodedLength(macro);
    if (len > byteLimit) {
      errs.push(`编码后 ${len} 字节，超过单宏上限 ${byteLimit}：` +
        (byteLimit === MacroCodec.MAX_BYTES
          ? 'adl.java:135-137 会返回 -3 拒绝写入' : '设备宏缓冲上限（USB 宏 500 字节）') +
        `（另外 >${bufferCap} 字节时定长缓冲还会静默丢弃尾部，yx.java:41 / aej.java:23-29）`);
    }
    return errs;
  }

  /** 单个动作的检查（被 `validate` 调用，拆开只为可读性） */
  private static validateAction(index: number, a: MacroAction, errs: Array<string>): void {
    const where: string = `动作[${index}]`;
    if (a.type !== MACRO_TYPE_CLICK && a.type !== MACRO_TYPE_SLIDE) {
      // aby.java:46-72 的 switch 只有 101/102，且没有 default → 只写出 [1][x][y][3]，设备行为未知
      errs.push(`${where} type=${a.type} 不是 101(点击)/102(滑动)：aby.java:46-72 无该分支，` +
        '只会写出 [01][X][Y][03]，设备行为未知');
    }
    MacroCodec.checkCoord(`${where} 起点`, a.x, a.y, errs);
    if (a.type === MACRO_TYPE_SLIDE) {
      MacroCodec.checkCoord(`${where} 终点`, a.endX, a.endY, errs);
    }
    MacroCodec.checkTime(`${where} delay`, a.delayMs, errs);
    if (a.type === MACRO_TYPE_CLICK) {
      MacroCodec.checkTime(`${where} duration`, a.durationMs, errs);
    } else if (a.type === MACRO_TYPE_SLIDE) {
      MacroCodec.checkTime(`${where} startDuration`, a.startDurationMs, errs);
      MacroCodec.checkTime(`${where} endDuration`, a.endDurationMs, errs);
      if (a.slideDurationMs <= 0) {
        // aby.java:62 是 Java 整型除法 dist / slideDuration，0 → ArithmeticException
        errs.push(`${where} slideDurationMs=${a.slideDurationMs} <= 0：aby.java:62 用它做整型除法，` +
          '0 会抛 ArithmeticException（源实现按 ms 意义也应 > 0，MacroKeyBean 默认 90）');
      } else {
        const start: Array<number> = MacroCodec.devicePoint(a.x, a.y);
        const end: Array<number> = MacroCodec.devicePoint(a.endX, a.endY);
        const speed: number = MacroCodec.slideSpeed(start, end, a.slideDurationMs);
        if (speed > MACRO_TIME_UNITS_MAX) {
          // aby.java:62 的值经 aej.a(int)（aej.java:27）只保留低 8 位
          errs.push(`${where} 速度值 ${speed} > ${MACRO_TIME_UNITS_MAX}：aby.java:62 的结果经 aej.a(int) ` +
            '只写低 8 位（会回绕），请加大 slideDurationMs 或缩短滑动距离');
        }
      }
    }
  }

  /** 时间字段检查：2 字节写入时长 = ms/15，必须落在单字节 0..255 */
  private static checkTime(label: string, ms: number, errs: Array<string>): void {
    if (ms < 0) {
      // aby.java:39 / :48 / :56 / :65 都是 `> 0` 才写，负值等价于不写；但仍属数据错误
      errs.push(`${label}=${ms} 为负数：aby.java 只在该值 > 0 时写时间字节，负值等于静默忽略`);
      return;
    }
    const units: number = MacroCodec.timeUnits(ms);
    if (units > MACRO_TIME_UNITS_MAX) {
      errs.push(`${label}=${ms}ms → ${units} 档（ms/${MACRO_TIME_UNIT_MS}），超过单字节上限 ` +
        `${MACRO_TIME_UNITS_MAX}：aby.java:41,52,58,69 经 aej.a(int) 只写低 8 位会回绕`);
    }
  }

  /** 设计坐标检查：写入用 u16，且 deviceX = 3240 - y 必须非负 */
  private static checkCoord(label: string, x: number, y: number, errs: Array<string>): void {
    if (x < 0 || x > XY_WIDTH_PRECISION) {
      errs.push(`${label} X=${x} 超出设计坐标 0..${XY_WIDTH_PRECISION}（BaseBean.WIDTH_PRECISION）`);
    }
    if (y < 0 || y > XY_HEIGHT_PRECISION) {
      errs.push(`${label} Y=${y} 超出设计坐标 0..${XY_HEIGHT_PRECISION}（BaseBean.HEIGHT_PRECISION）：` +
        `deviceX = ${XY_HEIGHT_PRECISION} - y 会变负，写进 u16 就回绕`);
    }
  }

  // ────────────────────────────────────────────────────────────── 换算工具

  /**
   * 设计坐标 → 设备坐标（`BaseBean.devicePointTransform`，`BaseBean.java:52-57`）：
   * `[3240 - y, x]`。返回 `Array<number>` 而不是对象，与 `XiaoyaoCodec.devicePoint` 保持一致。
   */
  static devicePoint(x: number, y: number): Array<number> {
    const out: Array<number> = [XY_HEIGHT_PRECISION - y, x];
    return out;
  }

  /** 毫秒 → 时间档位（`aby.java:41,52,58,69` 的 `ms / 15`，Java 整型除法＝向 0 截断） */
  static timeUnits(ms: number): number {
    return Math.trunc(ms / MACRO_TIME_UNIT_MS);
  }

  /**
   * 滑动速度值（`aby.java:62`）：`((int) sqrt(dx² + dy²)) / slideDuration * 15`。
   * 入参是**设备坐标**（已 `devicePointTransform`）。返回值可能 > 255（`aej.a(int)` 会截断），
   * 也可能为负（slideDuration < 0 时，Java 与 JS 的截断方向一致）。
   * 调用方必须保证 `slideDuration !== 0`（源实现此处整型除零会抛异常）。
   */
  static slideSpeed(start: Array<number>, end: Array<number>, slideDuration: number): number {
    const dx: number = end[0] - start[0];
    const dy: number = end[1] - start[1];
    const dist: number = Math.trunc(Math.sqrt(dx * dx + dy * dy)); // (int) Math.sqrt(...)
    return Math.trunc(dist / slideDuration) * MACRO_TIME_UNIT_MS; // int 除法，再 * 15
  }

  // ────────────────────────────────────────────────────────────── 内部

  /** 追加一条"源实现会抛异常/未定义"的说明（多条以分号连接） */
  private static note(msg: string): void {
    if (MacroCodec.lastEncodeNote.length === 0) {
      MacroCodec.lastEncodeNote = msg;
    } else {
      MacroCodec.lastEncodeNote = `${MacroCodec.lastEncodeNote}；${msg}`;
    }
  }

  /**
   * `encode` 的第二参数在源实现里没有对应物（宏编码与屏幕尺寸无关）。
   * 保留该形参是为了与 `XiaoyaoCodec.encode(cfg, screenMin)` 调用习惯一致；
   * 这里只做一次非空判定，避免后续维护者误以为"漏了屏幕换算"。**不产生任何字节差异**。
   */
  private static checkScreenArg(screenMin: number): void {
    if (screenMin < 0) {
      MacroCodec.note(`screenMin=${screenMin} 为负数：宏编码不使用该参数（aby.java 无屏幕换算），不影响字节`);
    }
  }
}
