/**
 * 逍遥模式设备配置编解码：Android `z1/abw|acc|aca|acf|ace|acd` + `hjdevice/k` + `BaseBean`
 * 的逐分支移植（行号均为 `re/android/jadx/sources/` 反编译源码真实行号）。
 *
 * ══════════════════════ 完整字节包结构（`yv.java#d():48-103`）══════════════════════
 *   [0..37]  包头 38 字节（`acc.java#a():17-26`）
 *     [0..1]   u16 LE = 0x0102（`aej.b(258)`，`:18`）→ `02 01`
 *     [2]      0x02 分隔（`:19`）
 *     [3]      槽位 slot（A=1 / M=2）（`:20`；写包方 `zo.java:114` 恒传 1）
 *     [4]      0x02 分隔（`:21`）
 *     [5]      gameId 低 8 位（`:22`；`abt.java:101-103` 由包名查库得到）
 *     [6..37]  32 字节 ASCII 常量 `description` + 21 个 `'0'`（`:9`、`:23`）
 *   [38]      记录数（1 字节，`yv.java:99`）
 *   [39..40]  指令流总长（u16 LE，`yv.java:100`）
 *   [41..]    指令流（`yv.java:101-102`）
 *
 * 容量语义（原版是定长缓冲，必须照抄）：
 *   - 外层 `aej(300)`（`yv.java:50`）、指令流 `aej(300)`（`:52`）、各段 `aej(280)`（`zc.java:64` 等）、
 *     包头 `aej(100)`（`acc.java:17`）。
 *   - `aej#a(int)/b(int)`（写 u8/u16）越界**静默丢弃**（`aej.java:23-43`）→ 本移植 `u8/u16` 同语义，只置 truncated 标记。
 *   - `aej#a(byte...)`（整段追加）越界时 `System.arraycopy` 抛 `ArrayIndexOutOfBoundsException`（`aej.java:45-48`）
 *     → 本移植 `raw()` 抛 `Error`，`encode()` 捕获后置 `lastEncodeTruncated=true` 再原样抛出。
 *     由于 38 字节包头 + 3 字节计数/长度固定，整包上限 300 ⇒ 指令流上限 259 字节；一旦段/指令流越界，
 *     `abw.d()` 在 Java 侧必然在 `aejVar2.a(part)` 或 `aejVar.a(stream)` 处抛异常，**不会返回截断包**。
 *     故本移植同样抛错，不会返回长度字段自洽但内容缺半截的「损坏包」；`lastEncodeTruncated` 仍保留给 UI 拦截提示。
 *   - 传输层另有整包 ≤ 291 的拒绝条件（`adl.java:171-174`），由 BLE 层负责，本文件不重复拦截。
 *
 * ══════════════════════ 指令流 opcode 全表 ══════════════════════
 * 说明：opcode 与 `HjKeyEvent.KMC_*` 复用同一字节值，是「指令首字节 + 分隔/修饰标记」混排，
 *       不是真的按键码；下表按「出现在指令流第几个字节」区分。
 *
 * ┌ op ┬ 后续参数 ────────────────────────────┬ 含义 / 产生分支 ────────────────────────────┬ 来源 ─────────────────┐
 * │ 81 │ 00 01 X(u16) Y(u16) speed(u16)       │ 鼠标控件（视角）：devPoint(centerX,centerY) │ ze.java:20-27        │
 * │ 81 │ 01 03 81                             │ 鼠标控件第二条记录（常量尾巴，无数据）      │ ze.java:28-32        │
 * │ 81 │ 01 b mode(0)  X Y                   │ type1 鼠标键分支，upmouse==0                │ zc.java:73-79        │
 * │ 81 │ 01 b mode(2)  X Y                   │ type1 鼠标键分支，upmouse!=0                 │ zc.java:77            │
 * │    │                                      │ 及 type10/17/8(鼠标键) 的点记录             │ zc.java:84,99,147    │
 * │ 81 │ 01 b mode(3)  p X Y                 │ type20（支持 repeatSupport）：p=(10-freq)*2 │ zc.java:106-113      │
 * │    │                                      │ type7（鼠标键）：p=周期字节 a(freq)          │ zc.java:130-139      │
 * │ 81 │ 01 b mode(16) X Y                   │ type20（不支持 repeatSupport）              │ zc.java:109-111      │
 * │ 81 │ 01 k 84                              │ type20 的 switchKey 前缀（switchKey 是鼠标键）│ zc.java:117-122   │
 * │ 80 │ k X(u16) Y(u16)                      │ type1 键盘分支，upmouse==0                  │ zc.java:158-162      │
 * │ 90 │ k X Y                                │ type1 键盘分支，upmouse==1（KMC_PRINT_SCREEN）│ zc.java:159        │
 * │ A0 │ k X Y                                │ type1 键盘分支，upmouse==2（KMC_NUM_9）     │ zc.java:159          │
 * │ 83 │ up.right.down.left(各1B) 02 X Y R    │ 方向盘记录（KMC_LEFT_CTRL 前缀）            │ yz.java:21-30        │
 * │ 84 │ k 130                                │ 方向盘静步后缀（walk_on==1）                │ yz.java:32-37        │
 * │ 82 │ X Y R                                │ 摇杆记录，motionId==1（KMC_RIGHT_SHIFT）    │ zd.java:26-30        │
 * │ 84 │ k 82                                 │ 摇杆锁跑后缀（lock_run>0）                  │ zd.java:32-37        │
 * │ 86 │ X Y R                                │ 摇杆记录，motionId!=1（KMC_SPACE）          │ zd.java:26-30        │
 * │ 85 │ k 83 X Y                             │ type13 吃鸡视角（KMC_LEFT_ALT…LEFT_CTRL）   │ zc.java:174-179      │
 * │ 87 │ k M 00 X Y R                         │ type3 MOBA（KMC_RIGHT_ALT；M=moba==1?1:0）  │ zc.java:214-223      │
 * │ 88 │ k idx                                │ type23 按键宏（KMC_RIGHT_WIN，idx=宏槽位）  │ zc.java:209-213      │
 * │ B0 │ k X Y                                │ 点记录 upmouse==0：type17(1点)/type10(2点)/type8(N点) │ zc.java:164-173,180-184,186-207 │
 * │ B1 │ k X Y                                │ 点记录 upmouse!=0                          │ zc.java:181,197      │
 * │ C0 │ k p X Y                              │ type7 连发（键盘分支），p=周期字节 a(freq)   │ zc.java:187-194      │
 * │ 84 │ k 85                                 │ 全局重复点击尾（版本>=8.2.844 且存在 type7）│ yv.java:87-92        │
 * │ 84 │ k 84                                 │ type20 的 switchKey 前缀（switchKey 非鼠标键）│ zc.java:123-126    │
 * │ F0 │ 00                                   │ USB 设备尾（isUsbDevice）                   │ yv.java:95-98        │
 * └────┴──────────────────────────────────────┴─────────────────────────────────────────────┴───────────────────────┘
 *   k   = `hjdevice/k.java#a(int)`：内部键码 → 设备 HID usage（鼠标键分支里则是 acd#b() 的 1/2/4..8）
 *   X/Y = `BaseBean.devicePointTransform`：devX = 3240 - designY，devY = designX
 *   R   = `BaseBean.transformRForDirection`：r*3240/min(W,H)（r 是屏幕像素）
 *   p   = 周期字节，`zc.java:236-238`：round((((10-freq)/9)*1970+30)/10)
 *
 * 段顺序（`yv.java:53-98`，不可调换）：鼠标 → 方向盘 → 摇杆集合 → 按键集合 → 重复点击尾 → USB 尾。
 */
import { K } from './HjKeyEvent';
import {
  XY_HEIGHT_PRECISION,
  XyConfig,
  XyDeviceProfile,
  XyDirection,
  XyKey,
  XyMotion,
  XyMouse,
  XyPoint
} from './XiaoyaoModel';

/** 结构常量与 opcode 常量（opcode 里借用 `K.KMC_*` 的见文件头表；此处是其余结构性标记） */
export class XyOp {
  /** type1 键盘分支 upmouse==0 的首字节（`zc.java:159` 的常量分支，非 HjKeyEvent 常量） */
  static readonly KEY_DOWN_NO_UP: number = 128;
  /** 点记录 upmouse==0（`zc.java:176`、`:197`） */
  static readonly POINT_UP_ZERO: number = 176;
  /** 点记录 upmouse!=0（`zc.java:177`、`:181`、`:197`） */
  static readonly POINT_UP_NONZERO: number = 177;
  /** type7 键盘分支首字节（`zc.java:188`） */
  static readonly TYPE7_KBD: number = 192;
  /** USB 尾首字节（`yv.java:96`） */
  static readonly USB_TAIL: number = 240;
  /** 记录族内的子类型标记（`zc.java:77`、`:84` 等） */
  static readonly MODE_UP_ZERO: number = 0;
  static readonly MODE_POINT: number = 2;
  static readonly MODE_PERIOD: number = 3;
  static readonly MODE_NO_REPEAT: number = 16;
  /** 方向/摇杆记录里的分隔或类型标记（`yz.java:26`、`ze.java:22`、`acc.java:19`） */
  static readonly MARK_TWO: number = 2;

  // KeyBean.type（`KeyBean.java:9-31`），acd 会序列化的 8 种
  static readonly TYPE_NORMAL: number = 1;
  static readonly TYPE_MOBA_NORMAL: number = 3;
  /** #102/B3：KeyBean 的 4/5/6 与 3 共用同一 MOBA 分支（zc.java:124-127 / 349-352） */
  static readonly TYPE_MOBA_CUSTOM: number = 4;
  static readonly TYPE_MOBA_NORMAL_MOUSE: number = 5;
  static readonly TYPE_MOBA_CUSTOM_MOUSE: number = 6;
  static readonly TYPE_AUTO_CLICK: number = 7;
  static readonly TYPE_MUTIPOINT: number = 8;
  static readonly TYPE_DOUBLE_POINT: number = 10;
  static readonly TYPE_KEEP_MOUSE: number = 13;
  static readonly TYPE_CLICK: number = 17;
  static readonly TYPE_FIREKEY_SUPPORT: number = 20;
  static readonly TYPE_MACRO_UTMAN: number = 23;
  /** #103：新基准 `KeyBean.java:23` 新增（1.30.3.3326），宏中止键 */
  static readonly TYPE_MACRO_STOP: number = 24;
  /** #103：新基准 `KeyBean.java:17` 新增，切换射击键 */
  static readonly TYPE_FIREKEY_CHANGE: number = 26;
  /** #103：新基准 `KeyBean.java:25` 新增，MOBA 取消键 */
  static readonly TYPE_MOBA_CANCEL: number = 27;
  /** #103：type26/27 键盘分支的首字节（`zc.java:444,456` 的 241） */
  static readonly RECORD_241: number = 241;

  /** #102/B3：zc.java 的 `case 3/4/5/6` 共用 MOBA 分支 */
  static isMobaType(type: number): boolean {
    return type === XyOp.TYPE_MOBA_NORMAL || type === XyOp.TYPE_MOBA_CUSTOM ||
      type === XyOp.TYPE_MOBA_NORMAL_MOUSE || type === XyOp.TYPE_MOBA_CUSTOM_MOUSE;
  }
}

/** 32 字节包头常量（`acc.java:9`）：ASCII "description" + 21 个 '0' */
const HEADER_DESCRIPTION: Uint8Array = new Uint8Array([
  100, 101, 115, 99, 114, 105, 112, 116, 105, 111, 110, // "description"
  48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48 // 21 × '0'
]);

/**
 * 定长顺序写缓冲，语义对齐 `z1/aej.java`（由 `z1/aeh.java` 提供定长 byte[]，初值 0xFF）。
 * - `u8/u16` 对应 `aej.a(int)/b(int)`：越界静默丢弃（并置 `truncated` 供诊断）。
 * - `raw` 对应 `aej.a(byte...)`：越界抛 `Error`（Java `System.arraycopy` 抛 ArrayIndexOutOfBoundsException）。
 */
class XyByteWriter {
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

  /** `aej#a(int)`：写 1 字节（越界丢弃） */
  u8(v: number): void {
    if (this.w + 1 > this.cap) {
      this.truncated = true;
      return;
    }
    this.buf[this.w] = v & 0xFF;
    this.w++;
  }

  /** `aej#b(int)`：写 2 字节小端（越界丢弃） */
  u16(v: number): void {
    if (this.w + 2 > this.cap) {
      this.truncated = true;
      return;
    }
    this.buf[this.w] = v & 0xFF;
    this.buf[this.w + 1] = (v >> 8) & 0xFF;
    this.w += 2;
  }

  /**
   * `aej#a(byte...)`：整段追加。越界时 Java `System.arraycopy` 抛 ArrayIndexOutOfBoundsException；
   * 本移植抛 `Error`（由 `encode` 捕获后置 `lastEncodeTruncated` 并继续抛出），不返回截断包。
   */
  raw(src: Uint8Array): void {
    if (this.w + src.length > this.cap) {
      this.truncated = true;
      throw new Error(`逍遥配置缓冲区溢出：已写 ${this.w} 字节，追加 ${src.length} 字节，容量 ${this.cap}` +
        '（对应 Java aej.a(byte[]) 抛 ArrayIndexOutOfBoundsException）');
    }
    for (let i = 0; i < src.length; i++) {
      this.buf[this.w + i] = src[i];
    }
    this.w += src.length;
  }

  /** 已写入字节数（`aej#d()` = c - d） */
  get length(): number {
    return this.w;
  }

  /** 取 [0, length) 的有效字节（`aej#a(int,int)` 在写指针 0 处的切片） */
  slice(): Uint8Array {
    const out: Uint8Array = new Uint8Array(this.w);
    for (let i = 0; i < this.w; i++) {
      out[i] = this.buf[i];
    }
    return out;
  }
}

/** 只读游标（解码用，替代 `aej` 的读指针） */
class XyReader {
  private readonly buf: Uint8Array;
  private readonly base: number;
  private readonly end: number;
  private pos: number = 0;

  constructor(buf: Uint8Array, base: number, end: number) {
    this.buf = buf;
    this.base = base;
    this.end = Math.min(end, buf.length);
  }

  remaining(): number {
    return this.end - this.base - this.pos;
  }

  /** 前瞻第 i 个字节；越界返回 -1 */
  peek(i: number): number {
    const p: number = this.base + this.pos + i;
    if (p < this.base || p >= this.end) {
      return -1;
    }
    return this.buf[p];
  }

  u8(): number {
    const p: number = this.base + this.pos;
    if (p >= this.end) {
      return -1;
    }
    this.pos++;
    return this.buf[p];
  }

  u16(): number {
    const lo: number = this.u8();
    const hi: number = this.u8();
    if (lo < 0 || hi < 0) {
      return 0;
    }
    return lo | (hi << 8);
  }

  skip(n: number): void {
    this.pos += n;
  }
}

/** 一个段的结果：字节 + 记录数贡献 + （按键段）type7 计数 */
class XyPart {
  bytes: Uint8Array = new Uint8Array(0);
  count: number = 0;
  autoClick: number = 0;
}

/** 解码中间产物：一条按键指令（点记录可合并，见 `XiaoyaoCodec.decode`） */
class XyAtom {
  type: number = XyOp.TYPE_NORMAL;
  keyCode: number = 0;
  upmouse: number = 0;
  /** 记录数贡献（type3=2，其余=1） */
  count: number = 1;
  /** >=0 表示可与相邻同类点记录合并（值为判别键：176/177 或 2） */
  group: number = -1;
  fromMouseBranch: boolean = false;
  pts: Array<XyPoint> = [];
  freq: number = 0;
  periodRaw: number = -1;
  mobaController: number = 0;
  hasRDevice: boolean = false;
  rDevice: number = 0;
  macroIndex: number = -1;
  /** #105：解码得到的多个宏槽位（同一键的多个 [136] 引用合并） */
  macroIndexes: Array<number> = [];
  /** #103：type26 三段延迟的原值（编码写累加值，这里存原始 1/2/3） */
  deltaTime1: number = 0;
  deltaTime2: number = 0;
  deltaTime3: number = 0;
  switchKey: number = 0;
  switchKeyDevice: number = -1;
  switchKeyMouseForm: boolean = false;
  forceNoRepeat: boolean = false;
}

let gKeyToDevice: Map<number, number> | null = null;
let gDeviceToKey: Map<number, number> | null = null;
let gInternalCodes: Array<number> = [];

/** `hjdevice/i.java#a(int)` 在 300..427 段的等价表（`i.java:152-357`，只会被 k 表用到这一段） */
function keyCodeAt300(code: number): number {
  switch (code) {
    case 304: return 107;
    case 305: return 124;
    case 306: return 122;
    case 307: return 109;
    case 308: return 95;
    case 309: return 110;
    case 310: return 111;
    case 311: return 112;
    case 312: return 100;
    case 313: return 113;
    case 314: return 114;
    case 315: return 115;
    case 316: return 126;
    case 317: return 125;
    case 318: return 101;
    case 319: return 102;
    case 320: return 93;
    case 321: return 96;
    case 322: return 108;
    case 323: return 97;
    case 324: return 99;
    case 325: return 123;
    case 326: return 94;
    case 327: return 121;
    case 328: return 98;
    case 329: return 120;
    case 330: return 79;
    case 331: return 80;
    case 332: return 81;
    case 333: return 82;
    case 334: return 83;
    case 335: return 84;
    case 336: return 85;
    case 337: return 86;
    case 338: return 87;
    case 339: return 88;
    case 340: return 118;
    case 341: return 65;
    case 342: return 91;
    case 343: return 92;
    case 344: return 134;
    case 345: return 89;
    case 346: return 90;
    case 347: return 103;
    case 348: return 104;
    case 349: return 105;
    case 351: return 116;
    case 352: return 117;
    case 353: return 78;
    case 354: return 127;
    case 355: return 128;
    case 356: return 129;
    case 357: return 106;
    case 358: return 66;
    case 359: return 67;
    case 360: return 68;
    case 361: return 69;
    case 362: return 70;
    case 363: return 71;
    case 364: return 72;
    case 365: return 73;
    case 366: return 74;
    case 367: return 75;
    case 368: return 76;
    case 369: return 77;
    case 370: return 144;
    case 371: return 145;
    case 372: return 146;
    case 373: return 147;
    case 374: return 148;
    case 375: return 149;
    case 376: return 150;
    case 377: return 151;
    case 378: return 152;
    case 379: return 142;
    case 380: return 141;
    case 381: return 140;
    case 382: return 139;
    case 383: return 153;
    case 384: return 154;
    case 385: return 155;
    case 386: return 156;
    case 387: return 157;
    case 388: return 143;
    case 389: return 164;
    case 390: return 165;
    case 391: return 166;
    case 392: return 161;
    case 393: return 162;
    case 394: return 163;
    case 395: return 158;
    case 396: return 159;
    case 397: return 160;
    case 398: return 167;
    case 399: return 168;
    case 401: return 137;
    case 404: return 169;
    case 405: return 170;
    case 406: return 171;
    case 407: return 172;
    case 408: return 173;
    case 409: return 174;
    case 410: return 175;
    // #104（B1 复核）：k.java:363-381（1.30.3.3326 新基准）raw 415-424 → 内部 185..189,180..184；
    // 必须与 `HjKeyCode.normalize` 同表，否则 buildKeyToDevice 的正向表漏收 180-189，
    // keyToDevice(180..189) 会退化成 0（validate 拒绝 / 写 usage 0）。
    case 415: return 185;
    case 416: return 186;
    case 417: return 187;
    case 418: return 188;
    case 419: return 189;
    case 420: return 180;
    case 421: return 181;
    case 422: return 182;
    case 423: return 183;
    case 424: return 184;
    default: return K.KEY_ERROR;
  }
}

/** 建 `k.java` 的「内部键码 → 设备 HID usage」表（`k.java:23-57`） */
function buildKeyToDevice(): Map<number, number> {
  const t: Map<number, number> = new Map<number, number>();
  const add = (internal: number, device: number): void => {
    t.set(internal, device); // SparseIntArray.append：同键覆盖
    gInternalCodes.push(internal);
  };
  for (let i = 0; i < 128; i++) {
    const code: number = keyCodeAt300(i + 300);
    if (code !== K.KEY_ERROR) {
      add(code, i);
    }
  }
  // k.java:31-38 八个修饰键
  add(K.KMC_LEFT_CTRL, 224);
  add(K.KMC_LIFT_SHIFT, 225);
  add(K.KMC_LEFT_ALT, 226);
  add(K.KMC_LIFT_WIN, 227);
  add(K.KMC_RIGHT_CTRL, 228);
  add(K.KMC_RIGHT_SHIFT, 229);
  add(K.KMC_RIGHT_ALT, 230);
  add(K.KMC_RIGHT_WIN, 231);
  // #104：n.java:34-35,44-53（1.30.3.3326 新基准）新增的键表项
  add(176, -115);
  add(177, -116);
  add(28, 240);
  add(29, 241);
  add(34, 4);
  add(35, 5);
  add(36, 6);
  add(37, 7);
  add(38, 8);
  // k.java:39-57 手柄/鼠标/摇杆键
  add(25, 1);
  add(26, 2);
  add(27, 3);
  add(201, 1);
  add(200, 2);
  add(204, 3);
  add(2, 4);
  add(1, 5);
  add(3, 6);
  add(8, 7);
  add(9, 8);
  add(14, 9);
  add(15, 10);
  add(6, 11);
  add(7, 12);
  add(4, 13);
  add(5, 14);
  add(11, 15);
  add(12, 16);
  return t;
}

/**
 * 建反向表（设备 usage → 内部键码）。
 *
 * 设备 usage 4..16 同时被键盘 A..M（内部 95..126）与手柄键（内部 1..15）复用
 * （`k.java:25-57` 是「内部码 → usage」的正向表，本表是它的反解，Java 没有唯一答案）。
 * 旧实现按内部码**升序**取最小者，导致 1..15 的手柄码劫持 4..16，键盘 A..M / F 全部错解
 * （Issue #37，K3 回读复现）。这里按业务优先级建表：
 *   1) 键盘键（除手柄/鼠标保留码段外的所有内部码，含 A..M 95..126、修饰键 224..231）
 *   2) 鼠标键（25/26/27，以及 200/201/204 的别名）
 *   3) 手柄/摇杆键（1..15）仅在无冲突时兜底
 */
function buildDeviceToKey(): Map<number, number> {
  const fwd: Map<number, number> = keyToDeviceTable();
  const rev: Map<number, number> = new Map<number, number>();
  const all: Array<number> = Array.from(fwd.keys());
  const isGamepad = (c: number): boolean => c >= 1 && c <= 15;
  const isMouse = (c: number): boolean => c === 25 || c === 26 || c === 27 ||
    c === 200 || c === 201 || c === 204;
  const put = (internal: number): void => {
    const dev: number | undefined = fwd.get(internal);
    if (dev === undefined) {
      return;
    }
    // #153：正向表 add(176,-115)/add(177,-116) 是有符号值；写入走 XyByteWriter.u8 的 `v & 0xFF`
    // （-115→141, -116→140），解码 rd.u8() 读到的也是无符号 141/140。反查表必须用同一 `& 0xFF`
    // 口径建 key，否则 rev 里存的是 -115/-116，141/140 永远查不到（H1/H2 解码丢键）。
    const key: number = dev & 0xFF;
    if (!rev.has(key)) {
      rev.set(key, internal);
    }
  };
  // 1) 键盘优先：排除手柄/鼠标保留码段；其余内部码（含 95..126、224..231、130+）都算键盘
  for (let i = 0; i < all.length; i++) {
    const c: number = all[i];
    if (!isGamepad(c) && !isMouse(c)) {
      put(c);
    }
  }
  // 2) 鼠标键（1/2/3 归属鼠标 25/26/27 的既有语义）
  for (let i = 0; i < all.length; i++) {
    const c: number = all[i];
    if (isMouse(c)) {
      put(c);
    }
  }
  // 3) 手柄/摇杆兜底
  for (let i = 0; i < all.length; i++) {
    const c: number = all[i];
    if (isGamepad(c)) {
      put(c);
    }
  }
  return rev;
}

function keyToDeviceTable(): Map<number, number> {
  if (gKeyToDevice === null) {
    gKeyToDevice = buildKeyToDevice();
  }
  return gKeyToDevice;
}

function deviceToKeyTable(): Map<number, number> {
  if (gDeviceToKey === null) {
    gDeviceToKey = buildDeviceToKey();
  }
  return gDeviceToKey;
}

/** 映射包头（41 字节固定前缀）的结构化视图（#32：页面不再直接访问协议字节偏移） */
export class XyHeaderInfo {
  ok: boolean = false;
  recordCount: number = 0;
  streamLength: number = 0;
  reason: string = '';
}

/**
 * 按设备能力的编码上限（2026-12-18 第十轮，#96）。
 * Android 1.30.3.3326 `z1/yv.java:104`：USB 映射整包缓冲 500B（K6/K7 = 1000B）；
 * `z1/zo.java:276`：宏槽位 USB=10（`z1/zn.java:21`）、BLE=5（`z1/zo.java:48`）。
 * 缺省仍走 BLE 旧上限，保证既有调用与自检字节不变。
 */
export class XyEncodeLimits {
  /** 整包缓冲上限：BLE 300 / USB D4 500 / K6/K7 1000 */
  packetCap: number = XiaoyaoCodec.PACKET_CAP;
  /** 宏槽位上限：BLE 5 / USB 10 */
  macroSlotLimit: number = XiaoyaoCodec.MACRO_SLOT_MAX;
}

export class XiaoyaoCodec {
  /** 整包上限：外层缓冲 `aej(300)`（`yv.java:50`） */
  static readonly PACKET_CAP: number = 300;
  /** 包头缓冲 `aej(100)`（`acc.java:17`） */
  static readonly HEADER_CAP: number = 100;
  /** 各段缓冲 `aej(280)`（`zc.java:64`、`yz.java:20`、`ze.java:19`、`zd.java:22`） */
  static readonly PART_CAP: number = 280;
  /** 包头长度：38（`acc.java#a()`：2+1+1+1+1+32 字节） */
  static readonly HEADER_LEN: number = 38;
  /** 固定前缀长度：38（包头）+ 1（记录数）+ 2（总长）= 41（`yv.java:99-100`） */
  static readonly FIXED_LEN: number = 41;
  /** 记录数字节下标（`yv.java:99`，紧接 38 字节包头） */
  static readonly RECORD_COUNT_INDEX: number = 38;
  /** 总长低字节下标（`yv.java:100`，记录数之后） */
  static readonly STREAM_LEN_INDEX: number = 39;
  /**
   * 包头偏移 3：`abw.a()` 的调用方传值（acv 写 1、abu 写 0；**不是槽位号**，docs/11 §3 更正）。
   * 真机写入后回读该字节恒为 0（2026-12-15 真机复测：写 1 → 回读 0，其余内容一致），
   * 因此写后逐字节校验必须忽略该字节，否则会误报「差异 1 字节」（真机验证发现）。
   */
  static readonly HEADER_CALLER_OFFSET: number = 3;
  /** `GlobalConfigBean.getRepeatClickSwitch()` 的默认返回值（`GlobalConfigBean.java:12-17`） */
  static readonly REPEAT_SWITCH_DEFAULT: number = 171;
  /** `MouseBean.getMoveSpeed()` 的默认返回值（`MouseBean.java:166-171`） */
  static readonly MOUSE_SPEED_DEFAULT: number = 32;
  /** 设备宏槽位上限（`zo.java:262`：`arrayList2.size() < 5`） */
  static readonly MACRO_SLOT_MAX: number = 5;
  /** `hjdevice/a.java#a()`：deviceType==4 时 abw 不写鼠标命令（`a.java:146-149`、`yv.java:53`） */
  static readonly DEVICE_TYPE_NO_MOUSE: number = 4;
  /** `HJDevice.isUsbDevice()` 的位（`HJDevice.java:131-133`） */
  static readonly USB_DEVICE_BIT: number = 256;
  /** USB 尾两个常量字节（`yv.java:96-97`） */
  static readonly USB_TAIL_BYTES: Array<number> = [240, 0];

  /**
   * 上一次 `encode` 是否发生缓冲截断（对应 Java 侧「静默丢弃」或「抛异常」的场景），
   * 或 #166 记录数 `records>255` 的包头字节回绕。
   * 原版不会返回这个信息，加它是为了让 UI 能提示「配置过大」，不改变字节结果。
   */
  static lastEncodeTruncated: boolean = false;

  // ────────────────────────────────────────────────────────────── 公开工具

  /** 内部键码 → 设备 HID usage（`k.java#a(int)`；未收录返回 0，SparseIntArray 默认值） */
  static keyToDevice(internalCode: number): number {
    const v: number | undefined = keyToDeviceTable().get(internalCode);
    return v === undefined ? 0 : v;
  }

  /** 是否鼠标键（新基准 `n.java:44-53` / `zc.c(int)`：25/26/27/28/29/34..38，#98 已含 28/29） */
  static isMouseKey(internalCode: number): boolean {
    return internalCode === 25 || internalCode === 26 || internalCode === 27 ||
      internalCode === 28 || internalCode === 29 ||
      internalCode === 34 || internalCode === 35 || internalCode === 36 ||
      internalCode === 37 || internalCode === 38;
  }

  /**
   * 是否走**鼠标键分支**：新基准 `zc.a()` 的返回值 != 0，即 25/26/27/28/29/34..38（#98）。
   * 旧 `acd.b(int)` 对 27 返回 0 的旧表已过期（27→3、28→240、29→241）。
   */
  static isMouseBranchKey(internalCode: number): boolean {
    return XiaoyaoCodec.mouseButtonIndex(internalCode) !== 0;
  }

  /** 设计坐标 → 设备坐标（`BaseBean.devicePointTransform`，`BaseBean.java:52-57`）：[3240-y, x] */
  static devicePoint(x: number, y: number): Array<number> {
    const out: Array<number> = [XY_HEIGHT_PRECISION - y, x];
    return out;
  }

  /** 设备坐标 → 设计坐标（上式的逆，仅解码用；Java 侧没有此函数） */
  static designPoint(devX: number, devY: number): Array<number> {
    const out: Array<number> = [devY, XY_HEIGHT_PRECISION - devX];
    return out;
  }

  /** 半径 px → 设备坐标单位（`BaseBean.transformRForDirection`，`BaseBean.java:59-62`） */
  static rScaled(r: number, screenMin: number): number {
    if (screenMin <= 0) {
      return r; // 源实现 screenMin<=0 时原样返回
    }
    return Math.trunc((r * XY_HEIGHT_PRECISION) / screenMin); // Java int 除法＝向 0 截断
  }

  /** 程序集里的周期字节换算（`zc.java:236-238`） */
  static freqToPeriod(freq: number): number {
    // ((10-i)/9.0f*1970.0f+30.0f)/10.0f 后 Math.round；用 double 计算与本式等价
    // （已核对 freq=0..10 全部落在非 .5 边界，float32 与 double 结果一致）
    const v: number = (((10 - freq) / 9) * 1970 + 30) / 10;
    return Math.round(v);
  }

  /** 某设备是否支持 repeatSupport 记录形态（`HJDevice.supportRepeatSupport(int)`，`HJDevice.java:120-129`） */
  static supportRepeatSupport(dev: XyDeviceProfile): boolean {
    if ((dev.deviceType & XiaoyaoCodec.USB_DEVICE_BIT) !== 0) {
      return true; // isUsbDevice() → true
    }
    if (dev.strategyCode !== 0) {
      return false;
    }
    const familyOk: boolean = dev.deviceType === 3 || dev.deviceType === 6;
    return familyOk && XiaoyaoCodec.compareVersion(dev, 8, 5, 884) >= 0;
  }

  /** opcode 名称（调试展示；同一字节在不同位置含义不同，这里给「首字节出现时」的主含义） */
  static opcodeName(op: number): string {
    switch (op) {
      case 128: return 'type1-键盘分支(upmouse=0)';
      case 129: return '记录族(鼠标/按键/点)';
      case 130: return '摇杆记录(motionId=1)';
      case 131: return '方向盘记录';
      case 132: return 'LIFT_WIN 前缀/重复点击尾';
      case 133: return 'type13 首字节/重复点击尾';
      case 134: return '摇杆记录(motionId!=1)';
      case 135: return 'type3 MOBA';
      case 136: return 'type23 按键宏';
      case 144: return 'type1-键盘分支(upmouse=1)';
      case 160: return 'type1-键盘分支(upmouse=2)';
      case 176: return '点记录(upmouse=0)';
      case 177: return '点记录(upmouse!=0)';
      case 192: return 'type7 连发(键盘分支)';
      case 240: return 'USB 尾';
      default: return `未知 opcode ${op}`;
    }
  }

  /**
   * `abw.e():105-114`：取**第一个 `type==20`** 按键的 `support1..4`；没有 type20 按键则全 0。
   * 用 `& 0xFF` 模拟 Java `(byte)` 截断（`aej` 写的是字节）。
   */
  static deriveSupport(keys: Array<XyKey>): Uint8Array {
    const out: Uint8Array = new Uint8Array(4);
    for (let i = 0; i < keys.length; i++) {
      const k: XyKey = keys[i];
      if (k.type === XyOp.TYPE_FIREKEY_SUPPORT) {
        out[0] = k.support1 & 0xFF;
        out[1] = k.support2 & 0xFF;
        out[2] = k.support3 & 0xFF;
        out[3] = k.support4 & 0xFF;
        return out;
      }
    }
    return out;
  }

  // ────────────────────────────────────────────────────────────── encode

  /**
   * 生成完整字节包（`yv.java#d()`）。
   *
   * 副作用/失败语义（对齐 Java）：
   * - 按 `abw.e():105-114` 用 `keys` 推导 `cfg.support` 并覆盖（见 `deriveSupport`）。
   * - 指令流超过 259 字节（整包 300 − 41 固定前缀）或任一 `aej.a(byte[])` 越界时**抛 Error**，
   *   同时置 `lastEncodeTruncated=true`；不会返回截断/自相矛盾的包（Java 在该处抛 AIOOBE）。
   * - #166：记录数 `records>255` 时包头字节按 `v & 0xFF` 回绕（与 Java `aej.a(int)` 同语义，
   *   不改变返回的字节内容），但会正常返回（不抛错）并置 `lastEncodeTruncated=true`，供上层识别
   *   「包头记录数字段已回绕、与实际记录条数不符」。
   * - 其余情况正常返回时 `lastEncodeTruncated=false`。
   * @param cfg 映射配置
   * @param screenMin 屏幕短边像素（`BaseBean.setScreenSize` 里的 min(W,H)，`BaseBean.java:12-18`）
   * @param limits 按设备能力的上限（#96：BLE 300B/5 槽，USB D4 500B/10 槽，K6/K7 1000B）；
   *   省略时沿用 BLE 旧上限，既有调用与自检字节不变。
   */
  static encode(cfg: XyConfig, screenMin: number, limits?: XyEncodeLimits): Uint8Array {
    XiaoyaoCodec.lastEncodeTruncated = false;
    // abw.e()：support 的唯一权威来源是 keys（第一个 type==20 的 support1..4），调用方预填值被覆盖
    cfg.support = XiaoyaoCodec.deriveSupport(cfg.keys);
    const cap: number = limits === undefined || limits.packetCap <= 0
      ? XiaoyaoCodec.PACKET_CAP : limits.packetCap;
    const slotLimit: number = limits === undefined || limits.macroSlotLimit <= 0
      ? XiaoyaoCodec.MACRO_SLOT_MAX : limits.macroSlotLimit;
    try {
      return XiaoyaoCodec.encodeUnchecked(cfg, screenMin, cap, slotLimit);
    } catch (e) {
      XiaoyaoCodec.lastEncodeTruncated = true;
      const err: Error = e as Error;
      throw err;
    }
  }

  /** `encode` 主体（不含失败标记；越界时由 `XyByteWriter.raw` 抛错） */
  private static encodeUnchecked(cfg: XyConfig, screenMin: number, cap: number,
    slotLimit: number): Uint8Array {
    const out: XyByteWriter = new XyByteWriter(cap); // yv.java:50；USB 500 / K6K7 1000（yv.java:104）
    // yv.java:51：包头必须恰为 38 字节（acc.java 固定 38；FIXED_LEN=HEADER_LEN+3 的前提）
    const headerBytes: Uint8Array = XiaoyaoCodec.header(cfg.slot, cfg.gameId, XiaoyaoCodec.headerVersion(cfg.device));
    if (headerBytes.length !== XiaoyaoCodec.HEADER_LEN) {
      throw new Error(`包头长度异常：${headerBytes.length} ≠ ${XiaoyaoCodec.HEADER_LEN}（acc.java 固定 38 字节）`);
    }
    out.raw(headerBytes);
    const ins: XyByteWriter = new XyByteWriter(cap); // yv.java:52
    let records: number = 0;

    // yv.java:53-59 鼠标（deviceType==4 或 mouse==null 时整段跳过，且计数从 0 起）
    if (cfg.device.deviceType === XiaoyaoCodec.DEVICE_TYPE_NO_MOUSE || cfg.mouse === null) {
      records = 0;
    } else {
      const part: XyPart = XiaoyaoCodec.mousePart(cfg.mouse, cap);
      ins.raw(part.bytes);
      records = part.count + 0;
    }
    // yv.java:60-64 方向盘
    if (cfg.direction !== null) {
      const part: XyPart = XiaoyaoCodec.directionPart(cfg.direction, cfg.device, screenMin, cap);
      ins.raw(part.bytes);
      records += part.count;
    }
    // yv.java:65-72 摇杆集合
    if (cfg.motions.length > 0) {
      const part: XyPart = XiaoyaoCodec.motionsPart(cfg.motions, screenMin, cap);
      ins.raw(part.bytes);
      records += part.count;
    }
    // yv.java:74-94 按键集合 + 重复点击尾
    if (cfg.keys.length > 0) {
      const part: XyPart = XiaoyaoCodec.keysPart(cfg.keys, cfg.device, screenMin, cap, slotLimit);
      ins.raw(part.bytes);
      records += part.count;
      // #101：全局辅助射击切换键尾（zc.java:531-548），在 keys 段之后、USB 尾之前，
      // 仅 `supportFireSwitch>0 && version>=8.1.777`；不计入记录数（在 i2 之后追加）。
      if (cfg.supportFireSwitch > 0 && XiaoyaoCodec.compareVersion(cfg.device, 8, 1, 777) >= 0) {
        const k: number = cfg.supportFireSwitch;
        if (XiaoyaoCodec.isSupportFireSwitchMouseKey(k)) {
          // zc.java:534-538 `this.e.b(k)` 为真（n.java:14-16：25/26/27/34..38，不含 28/29）
          ins.u8(K.KMC_QUESTION_MARK);
          ins.u8(1);
          ins.u8(XiaoyaoCodec.keyToDevice(k));
          ins.u8(K.KMC_LIFT_WIN);
        } else {
          // zc.java:539-543 键盘键：0x84 key 0x84
          ins.u8(K.KMC_LIFT_WIN);
          ins.u8(XiaoyaoCodec.keyToDevice(k));
          ins.u8(K.KMC_LIFT_WIN);
        }
        if (XiaoyaoCodec.isK5K6K7(cfg.device)) {
          ins.u8(1); // zc.java:544-546
        }
      }
      // #100：新基准 yv.java:147-155（GlobalConfigBean.repeatClickSwitch 默认 0）：
      // 仅 `version>=8.2.844 && repeatClickSwitch>0` 才写尾；不再有 171 缺省写尾。
      const rs: number = cfg.repeatSwitch;
      const verOk: boolean = XiaoyaoCodec.compareVersion(cfg.device, 8, 2, 844) >= 0;
      if (verOk && rs > 0 && part.autoClick > 0) {
        // zc.java 的 g 计数 >0 才会走到这里（zc:528-530 在 g==0 时把 repeatClickSwitch 置 0）；
        // 尾巴字节**不计入**记录数（yv.java:145-155 在 i2 累加之后追加）。
        const mouseCode: number = XiaoyaoCodec.mouseButtonIndex(rs);
        if (cfg.repeatSwitchMouseForm || mouseCode > 0) {
          // yv.a(aajVar,int) 的鼠标形态（yv.java:291-297）：[0x81][1][d][0x85]
          ins.u8(K.KMC_QUESTION_MARK);
          ins.u8(1);
          ins.u8(cfg.repeatSwitchDevice >= 0 ? cfg.repeatSwitchDevice : mouseCode);
          ins.u8(K.KMC_LEFT_ALT);
        } else {
          // 键盘形态：0x84 deviceKey 0x85（K5K6K7 再 +1）
          ins.u8(K.KMC_LIFT_WIN);
          ins.u8(cfg.repeatSwitchDevice >= 0 ? cfg.repeatSwitchDevice : XiaoyaoCodec.keyToDevice(rs));
          ins.u8(K.KMC_LEFT_ALT);
        }
        if (XiaoyaoCodec.isK5K6K7(cfg.device)) {
          ins.u8(1);
        }
      }
    }
    // yv.java:95-98 USB 尾（同样不计入记录数）
    if ((cfg.device.deviceType & XiaoyaoCodec.USB_DEVICE_BIT) !== 0) {
      ins.u8(XiaoyaoCodec.USB_TAIL_BYTES[0]);
      ins.u8(XiaoyaoCodec.USB_TAIL_BYTES[1]);
    }
    // yv.java:99-102
    out.u8(records); // #166：records>255 时 `v & 0xFF` 回绕（与 Java aej.a(int) 同语义，不在此处改字节）；
    // 回绕场景下流/包头仍自洽但记录数语义已丢失，借既有 lastEncodeTruncated 通道让上层可见（见下）。
    out.u16(ins.length);
    out.raw(ins.slice());
    XiaoyaoCodec.lastEncodeTruncated = out.truncated || ins.truncated || records > 255;
    return out.slice();
  }

  /** 包头（`acc.java#a()`） */
  /**
   * 包头偏移 2 的版本字节（新基准 `z1/zb.java` = old `HeaderConverter`）：
   * - 4：K6/K7（388/389）≥ 31.10.178，或 K5（387）≥ 31.10.496（`hjdevice/c.c(HJDevice)`）；
   * - 3：其余 USB 设备且固件 ≥ 8.10.10；
   * - 2：其它（含全部 BLE 设备：K3/D3/D4/Tmax）。
   * 新包 `zb.java` 的 `aajVar.b(258); ... aajVar.a(ver); aajVar.a(slot); aajVar.a(2); aajVar.a(gameId)`。
   */
  static headerVersion(dev: XyDeviceProfile): number {
    if ((dev.deviceType & 256) === 0) {
      return 2;
    }
    const k6k7: boolean = dev.deviceType === 388 || dev.deviceType === 389;
    if (k6k7 && XiaoyaoCodec.compareVersion(dev, 31, 10, 178) >= 0) {
      return 4;
    }
    if (dev.deviceType === 387 && XiaoyaoCodec.compareVersion(dev, 31, 10, 496) >= 0) {
      return 4;
    }
    if (XiaoyaoCodec.compareVersion(dev, 8, 10, 10) >= 0) {
      return 3;
    }
    return 2;
  }

  private static header(slot: number, gameId: number, versionByte: number = 2): Uint8Array {
    const w: XyByteWriter = new XyByteWriter(XiaoyaoCodec.HEADER_CAP); // zb.java:17
    w.u16(0x0102); // zb.java:18 aaj.b(258) → 02 01
    w.u8(versionByte); // zb.java:19-25：2（默认/全部 BLE）/ 3（USB ≥8.10.10）/ 4（K5 ≥31.10.496 或 K6/K7 ≥31.10.178）
    w.u8(slot); // :26
    w.u8(XyOp.MARK_TWO); // :27
    w.u8(gameId); // :28
    w.raw(HEADER_DESCRIPTION); // :29
    return w.slice();
  }

  /** 鼠标段（`ze.java#a()`），恒定 2 条记录 */
  private static mousePart(m: XyMouse, cap: number = XiaoyaoCodec.PART_CAP): XyPart {
    const r: XyPart = new XyPart();
    const w: XyByteWriter = new XyByteWriter(cap); // ze.java:19
    const p: Array<number> = XiaoyaoCodec.devicePoint(m.centerX, m.centerY);
    w.u8(K.KMC_QUESTION_MARK); // ze.java:20
    w.u8(0); // :21
    w.u8(1); // :22
    w.u16(p[0]); // :24
    w.u16(p[1]); // :25
    // MouseBean.getMoveSpeed()：0 视为默认 32（MouseBean.java:166-171）
    w.u16(m.moveSpeed === 0 ? XiaoyaoCodec.MOUSE_SPEED_DEFAULT : m.moveSpeed); // ze.java:26
    w.u8(K.KMC_QUESTION_MARK); // :28
    w.u8(1); // :29
    w.u8(3); // :30
    w.u8(K.KMC_QUESTION_MARK); // :31
    r.bytes = w.slice();
    r.count = 2; // ze.java:27,32
    return r;
  }

  /** 方向盘段（`yz.java#a()`）；记录数 = 2 + (walk_on==1 ? 1 : 0) */
  private static directionPart(d: XyDirection, dev: XyDeviceProfile, screenMin: number,
    cap: number = XiaoyaoCodec.PART_CAP): XyPart {
    const r: XyPart = new XyPart();
    const w: XyByteWriter = new XyByteWriter(cap); // yz.java:20
    let count: number = 0;
    w.u8(K.KMC_LEFT_CTRL); // yz.java:21
    w.u8(XiaoyaoCodec.keyToDevice(d.up)); // :22
    w.u8(XiaoyaoCodec.keyToDevice(d.right)); // :23
    w.u8(XiaoyaoCodec.keyToDevice(d.down)); // :24
    w.u8(XiaoyaoCodec.keyToDevice(d.left)); // :25
    w.u8(XyOp.MARK_TWO); // :26
    const p: Array<number> = XiaoyaoCodec.devicePoint(d.centerX, d.centerY); // :27
    w.u16(p[0]); // :28
    w.u16(p[1]); // :29
    w.u16(XiaoyaoCodec.radiusValue(d.hasRDevice, d.rDevice, d.r, screenMin)); // :30
    count += 1; // yz.java:31 b()
    // #117：新基准 yz.java:34-42 的门限是 `getKeycode_walk() > 0`（静步键非 0），不是 walkOn 开关；
    // walkOn 只在 UI 侧使用（DirectionBean 的外层字段），编码不再读它。
    if (d.walkKey > 0) { // yz.java:34
      w.u8(K.KMC_LIFT_WIN); // yz.java:35
      w.u8(XiaoyaoCodec.keyToDevice(d.walkKey)); // yz.java:36
      w.u8(K.KMC_RIGHT_SHIFT); // yz.java:37
      if (XiaoyaoCodec.isK5K6K7(dev)) { // yz.java:38-40（K5/K6/K7 额外一个 131）
        w.u8(K.KMC_RIGHT_SHIFT);
      }
      count += 1; // yz.java:41
    }
    count += 1; // yz.java:39 b()（原版此处多计一条，勿修正）
    r.bytes = w.slice();
    r.count = count;
    return r;
  }

  /** 摇杆集合段（`zd.java#a()`）；每个 1 条，lock_run>0 再 +1 */
  private static motionsPart(motions: Array<XyMotion>, screenMin: number,
    cap: number = XiaoyaoCodec.PART_CAP): XyPart {
    const r: XyPart = new XyPart();
    const w: XyByteWriter = new XyByteWriter(cap); // zd.java:22
    let count: number = 0;
    for (let i = 0; i < motions.length; i++) {
      const m: XyMotion = motions[i];
      w.u8(m.motionId === 1 ? K.KMC_RIGHT_SHIFT : K.KMC_SPACE); // zd.java:26
      const p: Array<number> = XiaoyaoCodec.devicePoint(m.centerX, m.centerY); // :27
      w.u16(p[0]); // :28
      w.u16(p[1]); // :29
      w.u16(XiaoyaoCodec.radiusValue(m.hasRDevice, m.rDevice, m.r, screenMin)); // :30
      count += 1; // :31
      if (m.lockRun > 0) { // :32
        w.u8(K.KMC_LIFT_WIN); // :33
        w.u8(XiaoyaoCodec.keyToDevice(m.lockRun)); // :34
        w.u8(K.KMC_RIGHT_SHIFT); // :35
        count += 1; // :36
      }
    }
    r.bytes = w.slice();
    r.count = count;
    return r;
  }

  /**
   * 按键集合段：新基准 `z1/zc.java#a()`（KeysConverter）。逐分支按 1.30.3.3326 复刻：
   * - type20 不再有 per-key switchKey 尾（#101，全局 supportFireSwitch 尾在 encodeUnchecked）；
   * - type23 按 `getMacroIds()` 多 id 写引用、记录数按 `d.b()/d.c()`（#99/#105）；
   * - type24/26/27 新分支（#103）。
   * 记录数 `d.b()`（+1）在每键末尾统一执行；`d.c()`（-1）见各分支；键盘分支 type23/type26
   * 在源码里是 `continue`（跳过末尾的 `d.b()`），本实现用 `continue` 同语义。
   */
  private static keysPart(keys: Array<XyKey>, dev: XyDeviceProfile, screenMin: number,
    cap: number = XiaoyaoCodec.PART_CAP, slotLimit: number = XiaoyaoCodec.MACRO_SLOT_MAX): XyPart {
    const r: XyPart = new XyPart();
    const w: XyByteWriter = new XyByteWriter(cap); // zc.java:86 aaj(280)
    let records: number = 0; // zc.yy.a（d.b() +1 / d.c() -1）
    let autoClick: number = 0; // zc.g：type7（两分支）+ 鼠标键 type20，决定重复点击尾
    const macroMap: Map<number, number> = XiaoyaoCodec.macroIndexMap(keys, slotLimit); // zc.a + zo.java:263-281
    const ver777: boolean = XiaoyaoCodec.compareVersion(dev, 8, 1, 777) >= 0; // zc.java:531
    const srp: boolean = XiaoyaoCodec.supportRepeatSupport(dev); // zc.java:109
    const usb811: boolean = (dev.deviceType & XiaoyaoCodec.USB_DEVICE_BIT) !== 0 &&
      XiaoyaoCodec.compareVersion(dev, 8, 11, 0) >= 0; // zc.java:198
    const k6k7: boolean = XiaoyaoCodec.isK6K7(dev);
    const k5: boolean = dev.deviceType === 387;
    // hjdevice/c.java:16-18 c.c(h)：K6/K7 >=31.10.178 或 K5 >=31.10.496
    const mobaGate: boolean = (k6k7 && XiaoyaoCodec.compareVersion(dev, 31, 10, 178) >= 0) ||
      (k5 && XiaoyaoCodec.compareVersion(dev, 31, 10, 496) >= 0);
    // hjdevice/c.java:20-22 c.d(h)：K6/K7 >=31.10.185 或 K5 >=31.10.496
    const cancelGate: boolean = (k6k7 && XiaoyaoCodec.compareVersion(dev, 31, 10, 185) >= 0) ||
      (k5 && XiaoyaoCodec.compareVersion(dev, 31, 10, 496) >= 0);
    for (let i = 0; i < keys.length; i++) {
      const k: XyKey = keys[i];
      const b: number = XiaoyaoCodec.mouseButtonIndex(k.keyCode); // zc.a(KeyBean,HJDevice):608-634
      const p: Array<number> = XiaoyaoCodec.devicePoint(k.x, k.y);
      // #96：type23 专用鼠标码（zc.a(KeyBean,HJDevice):586-607）也走鼠标键分支。
      const isMacroMouse: boolean = k.type === XyOp.TYPE_MACRO_UTMAN &&
        XiaoyaoCodec.macroMouseDeviceCode(k.keyCode) !== 0;
      if (b !== 0 || isMacroMouse) {
        // ── 鼠标键分支（zc.java:82-322）──
        if (k.type === XyOp.TYPE_NORMAL) { // zc.java:299-321
          w.u8(K.KMC_QUESTION_MARK);
          w.u8(1);
          w.u8(b);
          w.u8(k.upmouse !== 0 ? 2 : 0);
          w.u16(p[0]);
          w.u16(p[1]);
        } else if (k.type === XyOp.TYPE_DOUBLE_POINT) { // zc.java:270-298
          w.u8(K.KMC_QUESTION_MARK);
          w.u8(1);
          w.u8(b);
          w.u8(2);
          w.u16(p[0]);
          w.u16(p[1]);
          const pe: Array<number> = XiaoyaoCodec.devicePoint(k.endX, k.endY);
          w.u8(K.KMC_QUESTION_MARK);
          w.u8(1);
          w.u8(b);
          w.u8(2);
          w.u16(pe[0]);
          w.u16(pe[1]);
          records += 1; // zc.java:297 this.d.b()
        } else if (k.type === XyOp.TYPE_CLICK) { // zc.java:247-269
          w.u8(K.KMC_QUESTION_MARK);
          w.u8(1);
          w.u8(b);
          w.u8(2);
          w.u16(p[0]);
          w.u16(p[1]);
        } else if (k.type === XyOp.TYPE_FIREKEY_SUPPORT) { // zc.java:105-121
          w.u8(K.KMC_QUESTION_MARK);
          w.u8(1);
          w.u8(b);
          if (!k.forceNoRepeat && srp) { // zc.java:109-116
            w.u8(3);
            w.u8(XiaoyaoCodec.repeatFreqByte(dev, k));
          } else { // zc.java:118
            w.u8(XyOp.MODE_NO_REPEAT);
          }
          w.u16(p[0]);
          w.u16(p[1]);
          autoClick += 1; // zc.java:121 this.g++（#100：鼠标键 type20 也触发重复点击尾）
          // #101：新基准不再读 per-key switchKey（KeyBean.SupportAttribute 已无该字段）
        } else if (k.type === XyOp.TYPE_AUTO_CLICK) { // zc.java:171-183
          w.u8(K.KMC_QUESTION_MARK);
          w.u8(1);
          w.u8(b);
          w.u8(3);
          w.u8(XiaoyaoCodec.freqByte(dev, k)); // K5/K6/K7=(50-freq)*5，其它 a(freq)
          w.u16(p[0]);
          w.u16(p[1]);
          autoClick += 1; // zc.java:182 this.g++
        } else if (k.type === XyOp.TYPE_MUTIPOINT) { // zc.java:184-194
          for (let j = 0; j < k.points.length; j++) {
            const pp: Array<number> = XiaoyaoCodec.devicePoint(k.points[j].x, k.points[j].y);
            w.u8(K.KMC_QUESTION_MARK);
            w.u8(1);
            w.u8(b);
            w.u8(2);
            w.u16(pp[0]);
            w.u16(pp[1]);
          }
        } else if (k.type === XyOp.TYPE_MACRO_UTMAN) { // zc.java:197-209
          const mSlots: Array<number> = XiaoyaoCodec.macroSlots(k, macroMap);
          const a2: number = XiaoyaoCodec.macroMouseDeviceCode(k.keyCode) !== 0
            ? XiaoyaoCodec.macroMouseDeviceCode(k.keyCode) : b;
          if (usb811) {
            for (let j = 0; j < mSlots.length; j++) {
              w.u8(K.KMC_RIGHT_WIN); // zc.java:201
              w.u8(a2); // zc.java:202 a2 = a(KeyBean,HJDevice)（25→242 等专用码；27→3）
              w.u8(mSlots[j]); // zc.java:203
              records += 1; // zc.java:204 this.d.b()
            }
          }
          records -= 1; // zc.java:208 this.d.c()（无条件，门不满足时与末尾 d.b() 抵消）
        } else if (k.type === XyOp.TYPE_MACRO_STOP) { // zc.java:210-215
          w.u8(K.KMC_QUESTION_MARK);
          w.u8(1);
          w.u8(b);
          w.u8(K.KMC_SPACE);
        } else if (k.type === XyOp.TYPE_FIREKEY_CHANGE) { // zc.java:218-229
          w.u8(K.KMC_QUESTION_MARK);
          w.u8(2);
          w.u8(b);
          w.u8(4);
          w.u8(0);
          w.u8(0);
          w.u16(p[0]);
          w.u16(p[1]);
          w.u16(k.deltaTime1);
          w.u16(k.deltaTime1 + k.deltaTime2);
          w.u16(k.deltaTime1 + k.deltaTime2 + k.deltaTime3);
        } else if (k.type === XyOp.TYPE_MOBA_CANCEL) { // zc.java:230-242
          if (cancelGate) {
            w.u8(K.KMC_QUESTION_MARK);
            w.u8(2);
            w.u8(b);
            w.u8(6);
            w.u8(0);
            w.u8(0);
            w.u16(p[0]);
            w.u16(p[1]);
          }
        }
        // 其它 type（13/3…）在鼠标键分支不写字节（原版 switch 无对应 case）
      } else {
        // ── 键盘分支（zc.java:322-524）──
        const kd: number = XiaoyaoCodec.keyToDevice(k.keyCode); // zc.java:98 this.e.a(keycode)
        if (k.type === XyOp.TYPE_NORMAL) { // zc.java:505-523
          w.u8(k.upmouse === 0 ? XyOp.KEY_DOWN_NO_UP
            : (k.upmouse === 1 ? K.KMC_PRINT_SCREEN : K.KMC_NUM_9));
          w.u8(kd);
          w.u16(p[0]);
          w.u16(p[1]);
        } else if (XyOp.isMobaType(k.type)) { // zc.java:349-396（case 3/4/5/6 共用）
          // #102：新基准无额外 +1，仅末尾 zc.java:526 统一 +1。
          if (!mobaGate) {
            // K3(6)/D4(259) 等 c.c(h)=false：135 kd M 00 + 点 + R
            w.u8(K.KMC_RIGHT_ALT); // 135
            w.u8(kd);
            w.u8(k.mobaController !== 1 ? 0 : 1);
            w.u8(0);
            w.u16(p[0]);
            w.u16(p[1]);
            w.u16(XiaoyaoCodec.radiusValue(k.hasRDevice, k.rDevice, k.r, screenMin));
          }
          // c.c(h)=true（K5 ≥31.10.496 / K6K7 ≥31.10.178）：源码进入 mobaAttribute 分支
          // （mobaAttribute==null → 不写任何字节；否则按 useForMouseDirection 写 133/241 形态）。
          // 本仓尚未建模 mobaAttribute 的 useForMouseDirection/stopKey/gameMobaR 等字段（K5/K6 未解禁），
          // 此处按「mobaAttribute==null」处理 → 不写字节（仅末尾 +1），已在 #102 汇报。
        } else if (k.type === XyOp.TYPE_DOUBLE_POINT) { // zc.java:482-504
          w.u8(XyOp.POINT_UP_ZERO);
          w.u8(kd);
          w.u16(p[0]);
          w.u16(p[1]);
          const pe: Array<number> = XiaoyaoCodec.devicePoint(k.endX, k.endY);
          w.u8(XyOp.POINT_UP_ZERO);
          w.u8(kd);
          w.u16(pe[0]);
          w.u16(pe[1]);
        } else if (k.type === XyOp.TYPE_KEEP_MOUSE) { // zc.java:473-481
          w.u8(K.KMC_LEFT_ALT);
          w.u8(kd);
          w.u8(K.KMC_LEFT_CTRL);
          w.u16(p[0]);
          w.u16(p[1]);
        } else if (k.type === XyOp.TYPE_CLICK) { // zc.java:482-504（type10）
          w.u8(k.upmouse !== 0 ? XyOp.POINT_UP_NONZERO : XyOp.POINT_UP_ZERO);
          w.u8(kd);
          w.u16(p[0]);
          w.u16(p[1]);
        } else if (k.type === XyOp.TYPE_MACRO_UTMAN) { // zc.java:428-438
          const mSlots: Array<number> = XiaoyaoCodec.macroSlots(k, macroMap);
          for (let j = 0; j < mSlots.length; j++) {
            w.u8(K.KMC_RIGHT_WIN); // zc.java:431
            w.u8(kd); // zc.java:432
            w.u8(mSlots[j]); // zc.java:433
            records += 1; // zc.java:434 this.d.b()
          }
          records -= 1; // zc.java:437 this.d.c()
          continue; // zc.java:438 跳过 zc.java:526 的 this.d.b()
        } else if (k.type === XyOp.TYPE_MACRO_STOP) { // zc.java:439-440，落到 467-470 公共尾
          w.u8(K.KMC_LIFT_WIN); // 132
          w.u8(kd);
          w.u8(K.KMC_SPACE); // 134
        } else if (k.type === XyOp.TYPE_AUTO_CLICK) { // zc.java:397-408
          w.u8(XyOp.TYPE7_KBD); // 192
          w.u8(kd);
          w.u8(XiaoyaoCodec.freqByte(dev, k));
          w.u16(p[0]);
          w.u16(p[1]);
          autoClick += 1; // zc.java:398,407 this.g++（源码此处两处自增，只作 >0 判断）
        } else if (k.type === XyOp.TYPE_MUTIPOINT) { // zc.java:409-425
          const op: number = k.upmouse !== 0 ? XyOp.POINT_UP_NONZERO : XyOp.POINT_UP_ZERO;
          for (let j = 0; j < k.points.length; j++) {
            const pp: Array<number> = XiaoyaoCodec.devicePoint(k.points[j].x, k.points[j].y);
            w.u8(op);
            w.u8(kd);
            w.u16(pp[0]);
            w.u16(pp[1]);
          }
        } else if (k.type === XyOp.TYPE_FIREKEY_CHANGE) { // zc.java:443-453
          w.u8(241);
          w.u8(kd);
          w.u8(4);
          w.u8(0);
          w.u8(0);
          w.u16(p[0]);
          w.u16(p[1]);
          w.u16(k.deltaTime1);
          w.u16(k.deltaTime1 + k.deltaTime2);
          w.u16(k.deltaTime1 + k.deltaTime2 + k.deltaTime3);
          continue; // zc.java:453 跳过 zc.java:526 的 this.d.b()
        } else if (k.type === XyOp.TYPE_MOBA_CANCEL) { // zc.java:454-470
          if (cancelGate) {
            w.u8(241);
            w.u8(kd);
            w.u8(6);
            w.u8(0);
            w.u8(0);
            w.u16(p[0]);
            w.u16(p[1]);
          }
          // 无论 c.d(h) 是否为真，break 都落到 zc.java:467-470 的公共尾
          w.u8(K.KMC_LIFT_WIN);
          w.u8(kd);
          w.u8(K.KMC_SPACE);
        }
      }
      records += 1; // zc.java:526 this.d.b()
    }
    r.bytes = w.slice();
    r.count = records;
    r.autoClick = autoClick;
    return r;
  }

  /** 半径写入值：已含设备单位则原样，否则走 transformRForDirection */
  private static radiusValue(hasRDevice: boolean, rDevice: number, r: number, screenMin: number): number {
    return hasRDevice ? rDevice : XiaoyaoCodec.rScaled(r, screenMin);
  }

  /** 是否 K5/K6/K7（USB 新设备，deviceType 387/388/389；`HJDevice.isK5K6K7()`） */
  static isK5K6K7(dev: XyDeviceProfile): boolean {
    return dev.deviceType === 387 || dev.deviceType === 388 || dev.deviceType === 389;
  }

  /** `HJDevice.isK6K7()`（388/389） */
  static isK6K7(dev: XyDeviceProfile): boolean {
    return dev.deviceType === 388 || dev.deviceType === 389;
  }

  /**
   * #101：`hjdevice/n.java:14-16 b(int)`：25/26/27/34..38（**不含 28/29**）。
   * zc.java:534 决定 supportFireSwitch 全局尾的鼠标形态（`[129][1][key][132]`）。
   */
  static isSupportFireSwitchMouseKey(k: number): boolean {
    return k === 25 || k === 26 || k === 27 || (k >= 34 && k <= 38);
  }

  /**
   * 连发周期字节（新基准 `zc.java`）：K5/K6/K7 用 `(50-freq)*5`；其它（含 D4 259、K3）用旧公式
   * `Math.round((((10-freq)/9)*1970+30)/10)`（`freqToPeriod`）。解码回显优先（periodRaw>=0）。
   */
  static freqByte(dev: XyDeviceProfile, k: XyKey): number {
    if (k.periodRaw >= 0) {
      return k.periodRaw;
    }
    if (XiaoyaoCodec.isK5K6K7(dev)) {
      return (50 - k.freq) * 5;
    }
    return XiaoyaoCodec.freqToPeriod(k.freq);
  }

  /** type20 重复点击的周期字节（新基准 `zc.java`：K5K6K7→(50-freq)*5，其它→(10-freq)*2） */
  static repeatFreqByte(dev: XyDeviceProfile, k: XyKey): number {
    if (XiaoyaoCodec.isK5K6K7(dev)) {
      return (50 - k.freq) * 5;
    }
    return (10 - k.freq) * 2;
  }

  /** 周期字节：解码回显优先（`periodRaw>=0`），否则按 freq 换算 */
  private static periodByte(k: XyKey): number {
    if (k.periodRaw >= 0) {
      return k.periodRaw;
    }
    return XiaoyaoCodec.freqToPeriod(k.freq);
  }

  /**
   * #105：`KeyBean.getAttribute().getMacroIds()`（`KeyBean.java:647-664`）：
   * `macroAttributes[]` 非空（`macroIds`）优先，否则退回旧的单数 `macroAttribute`（`macroId`）。
   */
  static effectiveMacroIds(k: XyKey): Array<number> {
    if (k.macroIds.length > 0) {
      return k.macroIds;
    }
    if (k.macroId > 0) {
      return [k.macroId];
    }
    return [];
  }

  /** type23 的宏槽位（单宏/回显）：显式 `macroIndex` 优先，否则查源实现的 map */
  private static macroSlot(k: XyKey, map: Map<number, number>): number {
    if (k.macroIndex >= 0) {
      return k.macroIndex;
    }
    const v: number | undefined = map.get(k.macroId);
    return v === undefined ? -1 : v;
  }

  /**
   * #105：本键要写的全部宏槽位（按 `getMacroIds()` 顺序）。
   * - `macroIndexes`（解码回显的多槽位）非空 → 直接原样写；
   * - 旧的显式 `macroIndex>=0`（#96 回显兼容）→ 单槽；
   * - 否则按 `effectiveMacroIds(k)` 逐个查 `macroMap`，未收录的 id 不写。
   */
  private static macroSlots(k: XyKey, map: Map<number, number>): Array<number> {
    const out: Array<number> = [];
    if (k.macroIndexes.length > 0) {
      for (let i = 0; i < k.macroIndexes.length; i++) {
        out.push(k.macroIndexes[i]);
      }
      return out;
    }
    if (k.macroIndex >= 0) {
      out.push(k.macroIndex);
      return out;
    }
    const ids: Array<number> = XiaoyaoCodec.effectiveMacroIds(k);
    for (let i = 0; i < ids.length; i++) {
      const v: number | undefined = map.get(ids[i]);
      if (v !== undefined) {
        out.push(v);
      }
    }
    return out;
  }

  /**
   * 宏槽位表（`zo.java:257-269`）：遍历 keys，`type==23` 且宏有效（`macroValid`）者依次编号。
   * 复刻细节（逐条对应 Java）：
   * - `acd.a` 是 `HashMap<Integer,Integer>`：`put(macroId, arrayList2.size())` **先于** 5 槽上限判断
   *   （`zo.java:260-263`），所以第 6 个及以后的有效宏槽位号停在 5（仍在 map 里 → `acd` 会写
   *   `[136][key][5]`），只是不会再有 `abx` 宏数据；本实现同样「先 put 后判上限」。
   * - 同一 `macroId` 出现多次：后一次 `put` 覆盖前一次，所有同 id 的 type23 都写最后那个槽位号。
   * - `acd.a` 在 Java 里是**静态 map**，`acv` 每次写包只 `put` 不清空：若上一次写包有某 macroId、
   *   这次该宏被删掉（或 `actions` 为空 → `macroValid=false`），静态 map 里会残留旧槽位，`acd` 的
   *   `containsKey` 分支仍会写 `[136][key][旧idx]`（跨写包的状态泄漏）。本移植无进程级静态表，
   *   每次都从当前 keys 重算 → 等价于「全新进程/无残留」的 Java 行为，不会写出指向不存在宏的残留槽位；
   *   这是有意为之的差异（状态更干净），已在汇报中说明。
   * - 本仓无宏库（`macro/macro_touch.d` 未接入），`macroValid` 默认 false → 无宏的 type23 不占槽、
   *   不写 `[136][key][idx]`，但记录数仍按 `zc.java:225` 恒 +1。
   */
  private static macroIndexMap(keys: Array<XyKey>,
    slotLimit: number = XiaoyaoCodec.MACRO_SLOT_MAX): Map<number, number> {
    const map: Map<number, number> = new Map<number, number>();
    const order: Array<number> = [];
    for (let i = 0; i < keys.length; i++) {
      const k: XyKey = keys[i];
      if (k.type === XyOp.TYPE_MACRO_UTMAN && k.macroValid) {
        // #105：zo.java:263-281 遍历每个键的 getMacroIds() 全部 id（先 put 后判上限）
        const ids: Array<number> = XiaoyaoCodec.effectiveMacroIds(k);
        for (let j = 0; j < ids.length; j++) {
          map.set(ids[j], order.length);
          if (order.length < slotLimit) {
            order.push(ids[j]);
          }
        }
      }
    }
    return map;
  }

  /**
   * #96：`z1/zc.java:584-606` 的 `a(KeyBean, HJDevice)`：`type==23` 的鼠标键使用**专用设备码**
   * （不是普通鼠标分支的 1/2/4..8）：25→242、26→243、28→240、29→241、34→245、35→246、
   * 36→247、37→248、38→249；其余键码返回 0（原版 switch 无 default → 不会进入该分支分支）。
   */
  static macroMouseDeviceCode(internalCode: number): number {
    switch (internalCode) {
      case 25: return 242;
      case 26: return 243;
      case 28: return 240;
      case 29: return 241;
      case 34: return 245;
      case 35: return 246;
      case 36: return 247;
      case 37: return 248;
      case 38: return 249;
      default: return 0;
    }
  }

  /** #96：`macroMouseDeviceCode` 的反查（decode 的 [136][a2][slot] 回读用；240↔28/241↔29 等）。 */
  static macroMouseKeyFromDeviceCode(deviceCode: number): number {
    switch (deviceCode) {
      case 242: return 25;
      case 243: return 26;
      case 240: return 28;
      case 241: return 29;
      case 245: return 34;
      case 246: return 35;
      case 247: return 36;
      case 248: return 37;
      case 249: return 38;
      default: return 0;
    }
  }

  /** 新基准 `zc.c(int)` / `yv.d(int)`：鼠标键 → 1/2/3/240/241/4..8，其余 0（#98） */
  private static mouseButtonIndex(internalCode: number): number {
    switch (internalCode) {
      case 25: return 1;
      case 26: return 2;
      case 27: return 3;
      case 28: return 240;
      case 29: return 241;
      case 34: return 4;
      case 35: return 5;
      case 36: return 6;
      case 37: return 7;
      case 38: return 8;
      default: return 0;
    }
  }

  /** 反向：acd#b(int) 的值 → 内部鼠标键 */
  private static mouseButtonKey(b: number): number {
    switch (b) {
      case 1: return 25;
      case 2: return 26;
      case 3: return 27;
      case 240: return 28;
      case 241: return 29;
      case 4: return 34;
      case 5: return 35;
      case 6: return 36;
      case 7: return 37;
      case 8: return 38;
      default: return 0;
    }
  }

  /** 设备 usage → 内部键码（解码用；同一 usage 多来源时取较小内部码） */
  private static keyFromDevice(deviceCode: number): number {
    const v: number | undefined = deviceToKeyTable().get(deviceCode);
    return v === undefined ? 0 : v;
  }

  /** `DeviceVersionBean.compareTo`（`DeviceVersionBean.java:67-75`） */
  static compareVersion(dev: XyDeviceProfile, v0: number, v1: number, vGit: number): number {
    if (dev.versionMajor === v0) {
      if (dev.versionMinor === v1) {
        return dev.versionGit - vGit;
      }
      return dev.versionMinor - v1;
    }
    return dev.versionMajor - v0;
  }

  // ────────────────────────────────────────────────────────────── decode

  /**
   * 指令流 → 模型（回读用）。
   * 只需覆盖 `encode` 会产生的全部 opcode；未知 opcode 记入 `cfg.unknownOps` 不抛异常。
   *
   * 歧义消解（源实现是「一份模型 → 一条流」，反解天然不唯一，这里以**包头记录数**为准）：
   *  1) `[81 01 b 02 …]` 点记录无法区分 type10（2 条记录、计 1）/ type17（1 条、计 1）/ type8（N 条、计 1），
   *     也无法区分 type1（鼠标键分支，`upmouse != 0` 时也写 2，`zc.java:77`）。
   *     先按「一记录 = 一个 type17」拆到最细（此时记录数 = 记录条数），再按记录数差额把相邻同键同形态的
   *     点记录合并（键盘分支 2 条且 upmouse==0 → type10；其余 → type8）。合并后计数与包头一致，
   *     故 `encode(decode(bytes))` 逐字节相等。
   *  2) `[81 01 b 03 p …]` 里 `p` 若是已知周期值 → type7，否则按 type20 的 `(10-freq)*2` 反解。
   *  3) `[81 01 b 10 …]` → type20 且 `forceNoRepeat=true`（保证往返不因设备能力默认值而变）。
   *  4) 半径字段在流里是**设备单位**，解码回填 `hasRDevice/rDevice`，encode 原样写回。
   *  5) 宏槽位无法反推 macroId，解码只回填 `macroIndex`（encode 的 `macroSlot` 优先用显式
   *     `macroIndex>=0`，所以即使 `macroValid` 默认 false 也能原样写回 `[136][key][idx]`）。
   *  6) 反查设备码时，同一 usage 可能对应多个内部键码（如 usage 9 既是 F(110) 也是 START(14)，
   *     见 `k.java:39-57` 与 `i.java:309`），解码取**内部码较小者**（原版没有反向解码，
   *     不存在「正确」答案；两条路重编码字节相同）。
   *
   * ⚠ 字节层面无法还原的三种情况（`encode(decode(x))` 不可能与 `x` 相等，属格式固有限制）：
   *  a) **不产生任何字节的按键**：记录数会 +1 但流里没有指令，例如 type 23 配鼠标键 code、
   *     type 20 配键盘键 code、type 8 但 `points` 为空、type 5/6/9/11/12/14/15/16/18/19/21/22 等
   *     （`zc.java:128-154` 的鼠标键分支只处理 1/10/17/20/7/8；键盘分支只处理 1/3/10/13/17/23/7/8）。
   *  b) **设备档位**（型号/固件版本/策略码）不在字节里：调用方应在 `decode` 后用真实连接设备回填
   *     `cfg.device`，否则重复点击尾、switchKey 前缀、USB 尾可能重现差异。
   *  c) **哨兵/越界值**：如 `freq>10`、`mobaController` 非 0/1、`moveSpeed=0`（源实现按 32 写）等，
   *     重编码会落到规范值。
   * 以上都不影响「设备读回的真实数据 → 模型 → 再写回」在同等档位下的字节一致性（见自检最后一条）。
   */
  /** 只校验并解析固定前缀（不要求完整指令流）；供页面在解码前做完整性提示（#32） */
  static decodeHeader(bytes: Uint8Array): XyHeaderInfo {
    const h: XyHeaderInfo = new XyHeaderInfo();
    if (bytes.length < XiaoyaoCodec.FIXED_LEN) {
      h.reason = `长度不足：${bytes.length} < ${XiaoyaoCodec.FIXED_LEN}`;
      return h;
    }
    if (bytes[0] !== 2 || bytes[1] !== 1 ||
      (bytes[2] !== XiaoyaoCodec.MARK_ORIGIN && bytes[2] !== 3 && bytes[2] !== 4) ||
      bytes[4] !== XiaoyaoCodec.MARK_ORIGIN) {
      h.reason = '包头前导不符';
      return h;
    }
    h.recordCount = bytes[XiaoyaoCodec.RECORD_COUNT_INDEX];
    h.streamLength = bytes[XiaoyaoCodec.STREAM_LEN_INDEX] |
      (bytes[XiaoyaoCodec.STREAM_LEN_INDEX + 1] << 8);
    h.ok = true;
    return h;
  }

  /**
   * #117（I1）：`decode` 可带设备档（可选）。方向盘的 K5/K6/K7 静步尾会多一个 82（yz.java:38-40），
   * 仅凭字节无法唯一反解（与 motion 首字节同值）；调用方可传入设备 profile。
   * 未传时用包头版本字节兜底：`bytes[2] === 4` 只可能来自 K5/K6/K7 的新版头（`headerVersion`），
   * 据此按 K5K6K7 消费额外 82。`cfg.device` 仍默认原值（调用方按既有方式回填真实 profile）。
   */
  static decode(bytes: Uint8Array, device?: XyDeviceProfile): XyConfig {
    const cfg: XyConfig = new XyConfig();
    if (device !== undefined) {
      cfg.device = device;
    }
    if (bytes.length < XiaoyaoCodec.FIXED_LEN) {
      cfg.decodeError = `长度不足：${bytes.length} < ${XiaoyaoCodec.FIXED_LEN}`;
      return cfg;
    }
    if (bytes[0] !== 2 || bytes[1] !== 1 ||
      (bytes[2] !== XiaoyaoCodec.MARK_ORIGIN && bytes[2] !== 3 && bytes[2] !== 4) ||
      bytes[4] !== XiaoyaoCodec.MARK_ORIGIN) {
      cfg.decodeError = '包头前导不符（期望 02 01 02/03/04 ?? 02 ??）';
    }
    cfg.slot = bytes[3];
    cfg.gameId = bytes[5];
    cfg.recordCount = bytes[XiaoyaoCodec.RECORD_COUNT_INDEX];
    cfg.streamLength = bytes[XiaoyaoCodec.STREAM_LEN_INDEX] |
      (bytes[XiaoyaoCodec.STREAM_LEN_INDEX + 1] << 8);
    const rd: XyReader = new XyReader(bytes, XiaoyaoCodec.FIXED_LEN,
      XiaoyaoCodec.FIXED_LEN + cfg.streamLength);

    // #117/I1：K5K6K7 的静步尾多一个 82（yz.java:38-40）。优先用调用方传入 device；
    // 否则用包头版本字节 4（headerVersion 只在 K5/K6/K7 新固件产生）兜底。
    const k5WalkExtra: boolean = XiaoyaoCodec.isK5K6K7(cfg.device) || bytes[2] === 4;
    const nonKeyCount: number = XiaoyaoCodec.decodeMouse(rd, cfg) +
      XiaoyaoCodec.decodeDirection(rd, cfg, k5WalkExtra) + XiaoyaoCodec.decodeMotions(rd, cfg);
    const atoms: Array<XyAtom> = XiaoyaoCodec.decodeKeys(rd, cfg);
    // 记录数还含鼠标(2)/方向盘(2~3)/摇杆(1~2 每个)，按键段自身的额度要扣掉它们
    let keyTarget: number = cfg.recordCount - nonKeyCount;
    if (keyTarget < 0) {
      keyTarget = 0;
    }
    XiaoyaoCodec.reconcile(atoms, keyTarget);
    XiaoyaoCodec.reconcileMacros(atoms, keyTarget);
    for (let i = 0; i < atoms.length; i++) {
      cfg.keys.push(XiaoyaoCodec.atomToKey(atoms[i]));
    }
    if (rd.remaining() > 0 && cfg.decodeError.length === 0) {
      cfg.decodeError = `指令流尾部剩余 ${rd.remaining()} 字节未消费`;
    }
    return cfg;
  }

  /** `[81 00 01 X Y speed]` 整段（`ze.java`）；返回记录数贡献 */
  private static decodeMouse(rd: XyReader, cfg: XyConfig): number {
    if (rd.peek(0) !== K.KMC_QUESTION_MARK || rd.peek(1) !== 0) {
      return 0;
    }
    rd.skip(2);
    rd.skip(1); // 常量 1
    const dx: number = rd.u16();
    const dy: number = rd.u16();
    const sp: number = rd.u16();
    const m: XyMouse = new XyMouse();
    const p: Array<number> = XiaoyaoCodec.designPoint(dx, dy);
    m.centerX = p[0];
    m.centerY = p[1];
    m.moveSpeed = sp;
    cfg.mouse = m;
    // 第二条记录：81 01 03 81
    if (rd.peek(0) === K.KMC_QUESTION_MARK && rd.peek(1) === 1 &&
      rd.peek(2) === 3 && rd.peek(3) === K.KMC_QUESTION_MARK) {
      rd.skip(4);
    }
    return 2; // ze.java:27,32
  }

  /** `[83 up right down left 02 X Y R]` + 可选静步尾（`yz.java`）；返回记录数贡献 */
  private static decodeDirection(rd: XyReader, cfg: XyConfig, k5WalkExtra: boolean = false): number {
    if (rd.peek(0) !== K.KMC_LEFT_CTRL) {
      return 0;
    }
    rd.skip(1);
    const d: XyDirection = new XyDirection();
    // #49：`XyDirection.walkOn` 的类默认值是 1（`DirectionBean` 构造器默认 1 只适用于新建对象）。
    // 解码必须从「流里没有静步尾」这一事实出发：先置 0，命中可选尾才置 1。
    // 否则 walkOn=0 的包读回后变 1，写回时会凭空多出 [84][walkKey][82] 3 字节并把记录数 +1。
    d.walkOn = 0;
    d.up = XiaoyaoCodec.keyFromDevice(rd.u8());
    d.right = XiaoyaoCodec.keyFromDevice(rd.u8());
    d.down = XiaoyaoCodec.keyFromDevice(rd.u8());
    d.left = XiaoyaoCodec.keyFromDevice(rd.u8());
    rd.skip(1); // 分隔 2
    const dx: number = rd.u16();
    const dy: number = rd.u16();
    d.rDevice = rd.u16();
    d.hasRDevice = true;
    const p: Array<number> = XiaoyaoCodec.designPoint(dx, dy);
    d.centerX = p[0];
    d.centerY = p[1];
    if (rd.peek(0) === K.KMC_LIFT_WIN && rd.peek(2) === K.KMC_RIGHT_SHIFT) {
      rd.skip(1);
      d.walkKey = XiaoyaoCodec.keyFromDevice(rd.u8());
      rd.skip(1);
      d.walkOn = 1;
      if (k5WalkExtra) {
        rd.skip(1); // #117/I1：yz.java:38-40 K5/K6/K7 的额外 KMC_RIGHT_SHIFT(82)
      }
    }
    cfg.direction = d;
    return d.walkOn === 1 ? 3 : 2; // yz.java:31,36,39
  }

  /** `[82|86 X Y R]` + 可选锁跑尾（`zd.java`）；返回记录数贡献 */
  private static decodeMotions(rd: XyReader, cfg: XyConfig): number {
    let count: number = 0;
    while (rd.peek(0) === K.KMC_RIGHT_SHIFT || rd.peek(0) === K.KMC_SPACE) {
      const op: number = rd.u8();
      const m: XyMotion = new XyMotion();
      m.motionId = op === K.KMC_RIGHT_SHIFT ? 1 : 2;
      const dx: number = rd.u16();
      const dy: number = rd.u16();
      m.rDevice = rd.u16();
      m.hasRDevice = true;
      const p: Array<number> = XiaoyaoCodec.designPoint(dx, dy);
      m.centerX = p[0];
      m.centerY = p[1];
      if (rd.peek(0) === K.KMC_LIFT_WIN && rd.peek(2) === K.KMC_RIGHT_SHIFT) {
        rd.skip(1);
        m.lockRun = XiaoyaoCodec.keyFromDevice(rd.u8());
        rd.skip(1);
        count += 2; // zd.java:31,36
      } else {
        count += 1;
      }
      cfg.motions.push(m);
    }
    return count;
  }

  /** 按键段 + 两个尾巴（`zc.java`、`yv.java:87-98`） */
  private static decodeKeys(rd: XyReader, cfg: XyConfig): Array<XyAtom> {
    const atoms: Array<XyAtom> = [];
    while (rd.remaining() > 0) {
      const op: number = rd.peek(0);
      if (op === XyOp.USB_TAIL) { // yv.java:95-98
        rd.skip(1);
        if (rd.remaining() > 0) {
          rd.skip(1);
        }
        cfg.device.deviceType = (cfg.device.deviceType & 0xFF) | XiaoyaoCodec.USB_DEVICE_BIT;
        continue;
      }
      if (op === K.KMC_LIFT_WIN) { // 132：全局尾 / 重复点击尾（键盘形态）/ type24 / type27 公共尾
        const third: number = rd.peek(2);
        if (third === K.KMC_LEFT_ALT) { // 重复点击尾（键盘形态）[132][dev][133]（yv.java:150-151）
          rd.skip(1);
          const devByte: number = rd.u8();
          rd.skip(1);
          const rsCode: number = XiaoyaoCodec.keyFromDevice(devByte);
          // 设备字节反查不到内部键码（如 keyToDevice(10/13)=0 → 流尾 84 00 85）时，
          // 新基准要求 repeatClickSwitch>0 才写尾；取一个 keyToDevice=0 的非鼠标内部码 10 占位，
          // 配合 repeatSwitchDevice 原样写回，字节不变（具体原键不可从流中恢复）。
          cfg.repeatSwitch = rsCode > 0 ? rsCode : 10;
          cfg.repeatSwitchDevice = devByte;
          cfg.repeatSwitchMouseForm = false;
          continue;
        }
        if (third === K.KMC_LIFT_WIN) { // #101：全局 supportFireSwitch 尾（键盘形态）[132][key][132]
          rd.skip(1);
          const devByte: number = rd.u8();
          rd.skip(1);
          cfg.supportFireSwitch = XiaoyaoCodec.keyFromDevice(devByte);
          continue;
        }
        if (third === K.KMC_SPACE) { // #103：type24 键盘分支 [132][kd][134]
          rd.skip(1);
          const a: XyAtom = new XyAtom();
          a.type = XyOp.TYPE_MACRO_STOP;
          a.keyCode = XiaoyaoCodec.keyFromDevice(rd.u8());
          rd.skip(1);
          atoms.push(a);
          continue;
        }
        cfg.unknownOps.push(op);
        rd.skip(1);
        continue;
      }
      if (op === XyOp.RECORD_241) { // #103：type26/type27 键盘分支 [241][kd][4|6][0][0]…
        rd.skip(1);
        const a: XyAtom = new XyAtom();
        a.keyCode = XiaoyaoCodec.keyFromDevice(rd.u8());
        const sub: number = rd.u8();
        rd.skip(2); // 常量 0,0
        XiaoyaoCodec.pushPoint(a, rd);
        if (sub === 4) { // type26
          a.type = XyOp.TYPE_FIREKEY_CHANGE;
          const v1: number = rd.u16();
          const v2: number = rd.u16();
          const v3: number = rd.u16();
          a.deltaTime1 = v1;
          a.deltaTime2 = v2 - v1;
          a.deltaTime3 = v3 - v2;
          atoms.push(a);
          continue;
        }
        if (sub === 6) { // type27
          a.type = XyOp.TYPE_MOBA_CANCEL;
          // zc.java:454-470：type27 键盘分支在 241 载荷后还紧跟公共尾 [132][kd][134]
          if (rd.peek(0) === K.KMC_LIFT_WIN && rd.peek(2) === K.KMC_SPACE) {
            rd.skip(3);
          }
          atoms.push(a);
          continue;
        }
        cfg.unknownOps.push(XyOp.RECORD_241);
        atoms.push(a);
        continue;
      }
      if (op === K.KMC_QUESTION_MARK) { // 129 记录族
        XiaoyaoCodec.decodeRecordFamily(rd, atoms, cfg);
        continue;
      }
      if (op === XyOp.KEY_DOWN_NO_UP || op === K.KMC_PRINT_SCREEN || op === K.KMC_NUM_9) {
        // type1 键盘分支（zc.java:158-162）
        const flag: number = rd.u8();
        const a: XyAtom = new XyAtom();
        a.type = XyOp.TYPE_NORMAL;
        a.keyCode = XiaoyaoCodec.keyFromDevice(rd.u8());
        a.upmouse = flag === XyOp.KEY_DOWN_NO_UP ? 0 : (flag === K.KMC_PRINT_SCREEN ? 1 : 2);
        XiaoyaoCodec.pushPoint(a, rd);
        atoms.push(a);
        continue;
      }
      if (op === K.KMC_RIGHT_ALT) { // type3（zc.java:214-223）
        rd.skip(1);
        const a: XyAtom = new XyAtom();
        a.type = XyOp.TYPE_MOBA_NORMAL;
        a.keyCode = XiaoyaoCodec.keyFromDevice(rd.u8());
        a.mobaController = rd.u8() === 1 ? 1 : 0;
        rd.skip(1); // 常量 0
        XiaoyaoCodec.pushPoint(a, rd);
        a.rDevice = rd.u16();
        a.hasRDevice = true;
        // #102：新基准 zc.java 统一末尾 +1（无额外计数），atom.count 默认 1 即可
        atoms.push(a);
        continue;
      }
      if (op === K.KMC_LEFT_ALT) { // type13（zc.java:174-179）
        rd.skip(1);
        const a: XyAtom = new XyAtom();
        a.type = XyOp.TYPE_KEEP_MOUSE;
        a.keyCode = XiaoyaoCodec.keyFromDevice(rd.u8());
        rd.skip(1); // LEFT_CTRL 常量
        XiaoyaoCodec.pushPoint(a, rd);
        atoms.push(a);
        continue;
      }
      if (op === XyOp.POINT_UP_ZERO || op === XyOp.POINT_UP_NONZERO) { // type10/17/8（键盘分支）
        const a: XyAtom = new XyAtom();
        a.type = XyOp.TYPE_CLICK;
        a.fromMouseBranch = false;
        a.upmouse = op === XyOp.POINT_UP_NONZERO ? 1 : 0;
        a.group = op;
        rd.skip(1);
        a.keyCode = XiaoyaoCodec.keyFromDevice(rd.u8());
        XiaoyaoCodec.pushPoint(a, rd);
        atoms.push(a);
        continue;
      }
      if (op === XyOp.TYPE7_KBD) { // type7 键盘分支（zc.java:187-194）
        rd.skip(1);
        const a: XyAtom = new XyAtom();
        a.type = XyOp.TYPE_AUTO_CLICK;
        a.keyCode = XiaoyaoCodec.keyFromDevice(rd.u8());
        XiaoyaoCodec.readPeriod(a, rd.u8());
        XiaoyaoCodec.pushPoint(a, rd);
        atoms.push(a);
        continue;
      }
      if (op === K.KMC_RIGHT_WIN) { // type23（zc.java:197-208 / 428-438，多宏引用）
        rd.skip(1);
        const devCode: number = rd.u8();
        const idx: number = rd.u8();
        const mouseKind: boolean = devCode === 3 || XiaoyaoCodec.macroMouseKeyFromDeviceCode(devCode) !== 0;
        let kc: number = XiaoyaoCodec.keyFromDevice(devCode);
        if (mouseKind) {
          kc = XiaoyaoCodec.macroMouseKeyFromDeviceCode(devCode);
          if (kc === 0) {
            kc = 27; // 专用码 0 时 a2 走普通鼠标表：27 → 3
          }
        }
        const a: XyAtom = new XyAtom();
        a.type = XyOp.TYPE_MACRO_UTMAN;
        a.fromMouseBranch = mouseKind;
        a.keyCode = kc;
        a.macroIndexes.push(idx);
        a.macroIndex = idx; // 旧单槽位回显保留
        // 键盘分支净记录数 = refs-1（每条 d.b() 后 d.c() 再 continue）；单引用暂记 0，
        // 多个相邻同键引用是否合并由 reconcileMacros 按包头记录数决定。
        // 鼠标键分支净 = refs（d.c() 后末尾 d.b()），每条 1。
        a.count = mouseKind ? 1 : 0;
        atoms.push(a);
        continue;
      }
      // 未识别
      cfg.unknownOps.push(op);
      rd.skip(1);
    }
    return atoms;
  }

  /** 记录族 0x81：`00`=鼠标移动 / `01`=按键记录 / `02`=type26/27（`zc.java` 鼠标键分支） */
  private static decodeRecordFamily(rd: XyReader, atoms: Array<XyAtom>, cfg: XyConfig): void {
    const flag: number = rd.peek(1);
    if (flag === 0) { // 鼠标移动记录（只可能出现在段首，此处视为未知）
      cfg.unknownOps.push(K.KMC_QUESTION_MARK);
      rd.skip(1);
      return;
    }
    if (flag === 2) { // #103：type26/27 鼠标键 [129][2][b][4|6][0][0] + 点 …
      rd.skip(2);
      const b: number = rd.u8();
      const sub: number = rd.u8();
      rd.skip(2); // 常量 0,0
      const a: XyAtom = new XyAtom();
      a.fromMouseBranch = true;
      a.keyCode = XiaoyaoCodec.mouseButtonKey(b);
      XiaoyaoCodec.pushPoint(a, rd);
      if (sub === 4) {
        a.type = XyOp.TYPE_FIREKEY_CHANGE;
        const v1: number = rd.u16();
        const v2: number = rd.u16();
        const v3: number = rd.u16();
        a.deltaTime1 = v1;
        a.deltaTime2 = v2 - v1;
        a.deltaTime3 = v3 - v2;
        atoms.push(a);
        return;
      }
      if (sub === 6) {
        a.type = XyOp.TYPE_MOBA_CANCEL;
        atoms.push(a);
        return;
      }
      cfg.unknownOps.push(K.KMC_QUESTION_MARK);
      return;
    }
    if (flag !== 1) {
      cfg.unknownOps.push(K.KMC_QUESTION_MARK);
      rd.skip(1);
      return;
    }
    const mode: number = rd.peek(3);
    if (mode === K.KMC_LIFT_WIN) {
      // #101：新基准不再写 per-key switchKey 鼠标前缀；[129][1][key][132] 是全局 supportFireSwitch 尾
      // #152：这是鼠标形态尾（由 zc.java:534-538 `this.e.b(k)` 为真时才走此形态），必须用
      // mouseButtonKey 反查（与 :1840 的 repeatSwitch 鼠标尾同一口径），不能用键盘优先表 keyFromDevice。
      rd.skip(2);
      const devByte: number = rd.u8();
      rd.skip(1);
      cfg.supportFireSwitch = XiaoyaoCodec.mouseButtonKey(devByte);
      return;
    }
    if (mode === K.KMC_LEFT_ALT) {
      // #100：鼠标形态重复点击尾 [129][1][d][133]（yv.a(aajVar,int) 的 d>0 分支）
      rd.skip(2);
      const devByte: number = rd.u8();
      rd.skip(1);
      cfg.repeatSwitch = XiaoyaoCodec.mouseButtonKey(devByte);
      cfg.repeatSwitchDevice = devByte;
      cfg.repeatSwitchMouseForm = true;
      return;
    }
    if (mode === K.KMC_SPACE) { // #103：type24 鼠标键 [129][1][b][134]
      rd.skip(2);
      const b: number = rd.u8();
      rd.skip(1);
      const a: XyAtom = new XyAtom();
      a.type = XyOp.TYPE_MACRO_STOP;
      a.fromMouseBranch = true;
      a.keyCode = XiaoyaoCodec.mouseButtonKey(b);
      atoms.push(a);
      return;
    }
    rd.skip(2);
    const b: number = rd.u8();
    const m: number = rd.u8();
    const a: XyAtom = new XyAtom();
    a.fromMouseBranch = true;
    a.keyCode = XiaoyaoCodec.mouseButtonKey(b);
    if (m === XyOp.MODE_UP_ZERO) { // type1 鼠标键，upmouse==0
      a.type = XyOp.TYPE_NORMAL;
      a.upmouse = 0;
      XiaoyaoCodec.pushPoint(a, rd);
      atoms.push(a);
      return;
    }
    if (m === XyOp.MODE_POINT) { // 点记录：type10/17/8（鼠标键分支）
      a.type = XyOp.TYPE_CLICK;
      a.group = XyOp.MODE_POINT;
      XiaoyaoCodec.pushPoint(a, rd);
      atoms.push(a);
      return;
    }
    if (m === XyOp.MODE_PERIOD) {
      const pb: number = rd.u8();
      const sign: number = pb > 127 ? pb - 256 : pb;
      if (XiaoyaoCodec.periodToFreq(pb) >= 0) { // 命中周期值 → type7
        a.type = XyOp.TYPE_AUTO_CLICK;
        XiaoyaoCodec.readPeriod(a, pb);
      } else { // 按 type20 的 (10-freq)*2 反解
        a.type = XyOp.TYPE_FIREKEY_SUPPORT;
        a.freq = 10 - Math.trunc(sign / 2);
      }
      XiaoyaoCodec.pushPoint(a, rd);
      atoms.push(a);
      return;
    }
    if (m === XyOp.MODE_NO_REPEAT) { // type20（不支持 repeatSupport）
      a.type = XyOp.TYPE_FIREKEY_SUPPORT;
      a.forceNoRepeat = true;
      XiaoyaoCodec.pushPoint(a, rd);
      atoms.push(a);
      return;
    }
    cfg.unknownOps.push(K.KMC_QUESTION_MARK);
  }

  /** 周期字节 → freq；不在已知集合返回 -1 */
  private static periodToFreq(period: number): number {
    for (let f = 0; f <= 10; f++) {
      if (XiaoyaoCodec.freqToPeriod(f) === period) {
        return f;
      }
    }
    return -1;
  }

  /** 写回周期：命中已知值则记 freq，否则原样记 `periodRaw` */
  private static readPeriod(a: XyAtom, period: number): void {
    const f: number = XiaoyaoCodec.periodToFreq(period);
    if (f >= 0) {
      a.freq = f;
    } else {
      a.periodRaw = period;
    }
  }

  /** 读一组点（设备坐标）并转回设计坐标，塞进 atom 的第 1 个点 */
  private static pushPoint(a: XyAtom, rd: XyReader): void {
    const dx: number = rd.u16();
    const dy: number = rd.u16();
    const p: Array<number> = XiaoyaoCodec.designPoint(dx, dy);
    const pt: XyPoint = new XyPoint();
    pt.x = p[0];
    pt.y = p[1];
    a.pts.push(pt);
  }

  /** 把 switchKey 挂到最近一个 type20 上（同时记录实际写入字节与形态，保证往返一致） */
  private static attachSwitchKey(atoms: Array<XyAtom>, code: number, devByte: number,
    mouseForm: boolean): void {
    for (let i = atoms.length - 1; i >= 0; i--) {
      if (atoms[i].type === XyOp.TYPE_FIREKEY_SUPPORT) {
        atoms[i].switchKey = code;
        atoms[i].switchKeyDevice = devByte;
        atoms[i].switchKeyMouseForm = mouseForm;
        return;
      }
    }
  }

  /**
   * #105 键盘 type23 多引用合并：源实现的记录数 net = refs-1 / 键，单条 [136] 引用单独看是 0 条。
   * 解码先把每条引用当一个 atom（count=0）；若包头记录数大于当前合计，就把相邻同键的
   * 键盘 type23 atom 合并（每合并一次合计 +1），直到对齐或无可合并。
   */
  private static reconcileMacros(atoms: Array<XyAtom>, target: number): void {
    let total: number = 0;
    for (let i = 0; i < atoms.length; i++) {
      total += atoms[i].count;
    }
    let guard: number = 0;
    while (total < target && guard < 4096) {
      guard++;
      let merged: boolean = false;
      for (let i = 0; i + 1 < atoms.length; i++) {
        const a: XyAtom = atoms[i];
        const b: XyAtom = atoms[i + 1];
        if (a.type === XyOp.TYPE_MACRO_UTMAN && b.type === XyOp.TYPE_MACRO_UTMAN &&
          !a.fromMouseBranch && !b.fromMouseBranch && a.keyCode === b.keyCode) {
          a.macroIndexes.push(b.macroIndexes[0]);
          a.count = a.macroIndexes.length - 1;
          atoms.splice(i + 1, 1);
          total += 1;
          merged = true;
          break;
        }
      }
      if (!merged) {
        break;
      }
    }
  }

  /** 按包头记录数（已扣掉鼠标/方向盘/摇杆）合并点记录（见 `decode` 文档的歧义消解 1） */
  private static reconcile(atoms: Array<XyAtom>, target: number): void {
    let total: number = 0;
    for (let i = 0; i < atoms.length; i++) {
      total += atoms[i].count;
    }
    let guard: number = 0;
    while (total > target && guard < 4096) {
      guard++;
      let merged: boolean = false;
      for (let i = 0; i + 1 < atoms.length; i++) {
        const a: XyAtom = atoms[i];
        const b: XyAtom = atoms[i + 1];
        if (a.group >= 0 && b.group >= 0 && a.group === b.group &&
          a.keyCode === b.keyCode && a.upmouse === b.upmouse &&
          a.fromMouseBranch === b.fromMouseBranch) {
          for (let j = 0; j < b.pts.length; j++) {
            a.pts.push(b.pts[j]);
          }
          atoms.splice(i + 1, 1);
          a.type = XiaoyaoCodec.mergedPointType(a);
          total -= 1;
          merged = true;
          break;
        }
      }
      if (!merged) {
        break;
      }
    }
  }

  /** 合并后的点记录该还原成哪个 type（保证重编码字节一致） */
  private static mergedPointType(a: XyAtom): number {
    if (a.fromMouseBranch) {
      // 鼠标键分支：type10 计 2、type8 计 1；必须用 type8 才能真正把计数降下来
      return XyOp.TYPE_MUTIPOINT;
    }
    if (a.pts.length === 2 && a.upmouse === 0) {
      return XyOp.TYPE_DOUBLE_POINT; // type10 只会写 upmouse==0 的 176
    }
    return XyOp.TYPE_MUTIPOINT;
  }

  /** atom → XyKey */
  private static atomToKey(a: XyAtom): XyKey {
    const k: XyKey = new XyKey();
    k.type = a.type;
    k.keyCode = a.keyCode;
    k.upmouse = a.upmouse;
    k.freq = a.freq;
    k.periodRaw = a.periodRaw;
    k.mobaController = a.mobaController;
    k.hasRDevice = a.hasRDevice;
    k.rDevice = a.rDevice;
    k.macroIndex = a.macroIndex;
    k.macroIndexes = a.macroIndexes;
    k.deltaTime1 = a.deltaTime1;
    k.deltaTime2 = a.deltaTime2;
    k.deltaTime3 = a.deltaTime3;
    k.switchKey = a.switchKey;
    k.switchKeyDevice = a.switchKeyDevice;
    k.switchKeyMouseForm = a.switchKeyMouseForm;
    k.forceNoRepeat = a.forceNoRepeat;
    if (a.type === XyOp.TYPE_DOUBLE_POINT && a.pts.length >= 2) {
      k.x = a.pts[0].x;
      k.y = a.pts[0].y;
      k.endX = a.pts[1].x;
      k.endY = a.pts[1].y;
    } else if (a.type === XyOp.TYPE_MUTIPOINT) {
      k.points = a.pts;
    } else if (a.pts.length > 0) {
      k.x = a.pts[0].x;
      k.y = a.pts[0].y;
    }
    return k;
  }

  /** `acc` 包头里 [2]/[4] 位的固定分隔值 */
  private static readonly MARK_ORIGIN: number = 2;
}
