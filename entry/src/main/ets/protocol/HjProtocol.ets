/**
 * HandJoy 设备协议实现：0x67 帧编解码 + 各命令解析 + V2 特征值解析。
 * 逆向依据：docs/01-ble-protocol.md（APK 内 packet/v1/*、z1/af*.java、z1/ade.java、z1/adi.java）。
 *
 * 偏移约定：本文件所有 `payload[n]` 均相对「0x67 帧负载第 0 字节」（= 帧字节 3）。
 * 与原实现逐条对齐，易错点已在注释中标出（189/173/FFF9/154/155/254/滚轮/Tmax）。
 */
import { HjCmd } from '../common/HjConst';
import { HjKeyCode, HjCjzcCode, K } from './HjKeyEvent';

/** 一帧数据 */
export class HjFrame {
  cmd: number = 0;
  payload: Uint8Array = new Uint8Array(0);
}

/** 输入事件类型 */
export enum HjEventKind {
  KEY = 0,          // 按键
  MOUSE_MOVE = 1,   // 相对位移
  MOUSE_WHEEL = 2,  // 滚轮
  JOYSTICK = 3,     // 摇杆（motionId 1=左 2=右）
  PAD_ABS = 4,      // 触摸板/屏幕绝对坐标（已归一化到约 -1..1）
  PAD_ACTION = 5,   // 触摸板按下/抬起
  CJZC = 6,         // 键位槽回包（CMD151；x=槽位，keyList=7 个内部键码）
  CJZC_SET_ACK = 7, // 键位槽写入回包（CMD152；x=槽位号；源 z1/aey.java）
  DEVICE_NOTE = 8   // 仅日志类回包的可观测文本（如 CMD224 序列号设置回包；desc 为文本）
}

/** 统一的输入事件 */
export class HjInputEvent {
  kind: HjEventKind = HjEventKind.KEY;
  /** 内部键码（HjKeyEvent.K 常量域；HY 帧为设备原值透传） */
  code: number = 0;
  /** 设备原始码（用于展示原始帧） */
  raw: number = 0;
  /** 1=按下 0=抬起（KEY） */
  action: number = 0;
  x: number = 0;
  y: number = 0;
  wheel: number = 0;
  /** 摇杆编号：1=左 2=右（源 MotionEventArgs.mMotionId，见 d.java:651-666；非 JOYSTICK 为 0） */
  motionId: number = 0;
  /** 只读描述 */
  desc: string = '';
  /** CJZC 键位槽的 7 个内部键码 */
  keyList: Array<number> = [];
}

/** 0x67 帧组装器（用于下行命令） */
export class HjFrameBuilder {
  static readonly MAGIC: number = 0x67;

  static build(cmd: number, payload: Uint8Array): Uint8Array {
    const len: number = payload.length + 4;
    const out: Uint8Array = new Uint8Array(len);
    out[0] = HjFrameBuilder.MAGIC;
    out[1] = len & 0xFF;
    out[2] = cmd & 0xFF;
    let sum: number = 0;
    for (let i = 0; i < payload.length; i++) {
      out[3 + i] = payload[i];
    }
    for (let i = 0; i < len - 1; i++) {
      sum = (sum + out[i]) & 0xFF;
    }
    out[len - 1] = sum;
    return out;
  }

  /** 查询硬件信息：sub = 0 版本 / 2 IC / 4 镜像 */
  static requireFirmwareInfo(sub: number): Uint8Array {
    return HjFrameBuilder.build(HjCmd.HW_INFO, new Uint8Array([sub & 0xFF]));
  }

  /** 查询序列号 */
  static requireSerial(): Uint8Array {
    return HjFrameBuilder.build(HjCmd.SERIAL, new Uint8Array(0));
  }

  /** 设置连接方式（CMD 221）：0=HID（普通键鼠，App 退后台时写）、1=CONFIG（进入编辑/输入测试页时写）。
   *  源 app/a.java:84-89（退后台写 0）、DragViewActivity.java:169（进编辑写 1）、HjDevTestActivity.java:201,210。 */
  static setConnectType(type: number): Uint8Array {
    return HjFrameBuilder.build(HjCmd.CONNECT_TYPE, new Uint8Array([type & 0xFF]));
  }

  /** 请求 BLE 连接参数（与 APK 默认一致：12/12/0/100/15） */
  static requestConnParams(): Uint8Array {
    const p: Uint8Array = new Uint8Array(10);
    HjFrameBuilder.putU16(p, 0, 12);
    HjFrameBuilder.putU16(p, 2, 12);
    HjFrameBuilder.putU16(p, 4, 0);
    HjFrameBuilder.putU16(p, 6, 100);
    HjFrameBuilder.putU16(p, 8, 15);
    return HjFrameBuilder.build(HjCmd.CONN_PARAM, p);
  }

  /** 关闭鼠标 000 上报 */
  static closeMouse0(): Uint8Array {
    return HjFrameBuilder.build(HjCmd.MOUSE_CLOSE0, new Uint8Array([0]));
  }

  /** 设置触摸板模式：1=绝对 2=相对（仅 V1） */
  static setPadType(type: number): Uint8Array {
    return HjFrameBuilder.build(HjCmd.PAD_TYPE, new Uint8Array([type & 0xFF]));
  }

  /**
   * 写设备内 PUBG 键位槽（CMD 152）。
   * King 系（K3）：[152][len][0][slot][7×(page,code)][chk]；Kmax：编码表不同（同一 CMD）。
   */
  static cjzcWrite(slot: number, keys: Array<number>, kingFamily: boolean): Uint8Array {
    const payload: Uint8Array = new Uint8Array(16);
    payload[0] = 0;
    payload[1] = slot & 0xFF;
    for (let i = 0; i < 7; i++) {
      const code: number = i < keys.length ? keys[i] : -999;
      const pc: Array<number> = HjCjzcCode.toPageCode(code, kingFamily);
      payload[2 + i * 2] = pc[0] & 0xFF;
      payload[3 + i * 2] = pc[1] & 0xFF;
    }
    return HjFrameBuilder.build(HjCmd.CJZC_BACK, payload);
  }

  /** 请求读取设备内 PUBG 键位槽（仅 V1） */
  static requestKeymap(slot: number): Uint8Array {
    return HjFrameBuilder.build(HjCmd.CJZC_GET, new Uint8Array([slot & 0xFF]));
  }

  static putU16(arr: Uint8Array, offset: number, value: number): void {
    arr[offset] = value & 0xFF;
    arr[offset + 1] = (value >> 8) & 0xFF;
  }

  static readU16LE(arr: Uint8Array, offset: number): number {
    return ((arr[offset] & 0xFF) | ((arr[offset + 1] & 0xFF) << 8)) & 0xFFFF;
  }

  static readS16LE(arr: Uint8Array, offset: number): number {
    const v: number = HjFrameBuilder.readU16LE(arr, offset);
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  static toHex(arr: Uint8Array): string {
    let s: string = '';
    for (let i = 0; i < arr.length; i++) {
      const h: string = arr[i].toString(16).toUpperCase();
      s += h.length < 2 ? ('0' + h) : h;
      if (i !== arr.length - 1) {
        s += ' ';
      }
    }
    return s;
  }
}

/** 流式帧解析：把 notify 收到的字节流切成完整帧 */
export class HjFrameDecoder {
  private buf: Array<number> = [];

  reset(): void {
    this.buf = [];
  }

  /** 喂入一段字节，返回本次能解析出的所有完整帧 */
  feed(bytes: Uint8Array): Array<HjFrame> {
    for (let i = 0; i < bytes.length; i++) {
      this.buf.push(bytes[i] & 0xFF);
    }
    const frames: Array<HjFrame> = [];
    while (true) {
      if (this.buf.length < 4) {
        break;
      }
      if (this.buf[0] !== HjFrameBuilder.MAGIC) {
        this.buf.shift();
        continue;
      }
      const len: number = this.buf[1];
      if (len < 4 || len > 126) {
        this.buf.shift();
        continue;
      }
      if (this.buf.length < len) {
        break;
      }
      let sum: number = 0;
      for (let i = 0; i < len - 1; i++) {
        sum = (sum + this.buf[i]) & 0xFF;
      }
      if (sum !== this.buf[len - 1]) {
        // 校验失败：丢弃头部 1 字节后重新同步
        this.buf.shift();
        continue;
      }
      const frame: HjFrame = new HjFrame();
      frame.cmd = this.buf[2];
      const payload: Uint8Array = new Uint8Array(len - 4);
      for (let i = 0; i < payload.length; i++) {
        payload[i] = this.buf[3 + i];
      }
      frame.payload = payload;
      frames.push(frame);
      this.buf.splice(0, len);
    }
    return frames;
  }
}

/** 设备信息（由命令回包解析得到） */
export class HjDeviceInfo {
  firmwareMajor: number = -1;
  firmwareMinor: number = -1;
  /** 固件 git 版本：V2 0xFFF5 value[8..9]（源 z1/agi.java:29）；V1 CMD220 子帧0 固定 0（DeviceVersionBean v_git 默认 0）；未知 -1 */
  firmwareGit: number = -1;
  ic: number = -1;
  serial: string = '';
  imageAbi: string = '';
  checksumA: number = -1;
  checksumB: number = -1;
  battery: number = -1;
  connInterval: number = -1;
  connLatency: number = -1;
  connTimeout: number = -1;
  connectType: number = -1;
  padType: number = -1;

  firmwareText(): string {
    if (this.firmwareMajor < 0) {
      return '未知';
    }
    return `${this.firmwareMajor}.${this.firmwareMinor}`;
  }
}

/**
 * 各解析器实例的差量状态。
 * 原版每个 parser 对象各自持有状态（afg/afh/afw 各自 new afl/afi/afj；PacketParser 里 afl 129 与 afg 里的 afl 154
 * 也是两个实例），所以这里按「命令路径」分开建对象，不能共用一个字段。
 */
class HjKeyBitmapState {
  /** 上一帧「已按型号掩码」的 32 位位图（源 afl.java:11 的 this.a） */
  bits: number = 0;

  reset(): void {
    this.bits = 0;
  }
}

class HjMouseButtonState {
  /** 上一帧按键位图字节（源 afq.java:6 / afj.java:8 的 this.a） */
  buttons: number = 0;

  reset(): void {
    this.buttons = 0;
  }
}

class HjKeyboardFrameState {
  /** 上一帧修饰键位图（源 afi.java:10 的 this.a） */
  mod: number = 0;
  /** 上一帧 6 个 usage 槽位（源 afi.java:11 的 this.b，初值 {0}） */
  keys: Array<number> = [0, 0, 0, 0, 0, 0];

  reset(): void {
    this.mod = 0;
    this.keys = [0, 0, 0, 0, 0, 0];
  }
}

/**
 * 协议解析器：持有跨帧状态（位图异或差量、键盘按键集合等）。
 * 输出统一的 HjInputEvent；同时更新 HjDeviceInfo。
 */
export class HjProtocolParser {
  info: HjDeviceInfo = new HjDeviceInfo();

  /** 129（afl）与 154 键盘段（afg 内嵌 afl）的差量状态互相独立 */
  private newKey129: HjKeyBitmapState = new HjKeyBitmapState();
  private newKey154: HjKeyBitmapState = new HjKeyBitmapState();
  /** 214 生效实现 afq（3 位按键）；154/155/V2 0xFFF3 用 afj（8 位按键），各自独立实例 */
  private mouse214: HjMouseButtonState = new HjMouseButtonState();
  private mouse154: HjMouseButtonState = new HjMouseButtonState();
  private mouse155: HjMouseButtonState = new HjMouseButtonState();
  private mouseV2: HjMouseButtonState = new HjMouseButtonState();
  /** 215（afi）/155（afh 内嵌 afi）/V2 0xFFF3（afw 内嵌 afi）各自独立 */
  private kbd215: HjKeyboardFrameState = new HjKeyboardFrameState();
  private kbd155: HjKeyboardFrameState = new HjKeyboardFrameState();
  private kbdV2: HjKeyboardFrameState = new HjKeyboardFrameState();
  private prevHyBits: number = 0;
  private padDown: boolean = false;
  private deviceType: number = -1;
  /** CJZC 使用哪套 page/code 表：type 6（King）为 true，type 3（Kmax）为 false */
  private cjzcKingFamily: boolean = false;
  /** 是否产出 CJZC 事件：源 aex.java:23-28 只对 deviceType 6/3 分发，其它型号不产生事件（#75⑤） */
  private cjzcDispatch: boolean = false;
  private prevV2KeyBits: number = 0;
  private prevTmaxKeyBits: number = 0;
  private tmaxPadDown: boolean = false;
  /** HY 触摸屏状态（源 packet.v1.b，251 与 254 共用）：
   *  a/b=当前坐标，c/d=基准坐标，e=HY 按键位图（0 表示不触摸） */
  private hyPadX: number = 0;
  private hyPadY: number = 0;
  private hyBaseX: number = 0;
  private hyBaseY: number = 0;
  private hyKeyBits: number = 0;
  /** 摇杆去重状态（源 d.java:45-48 的 static J/K/L/M），130/252/V2 0xFFF2 共用 */
  private joyLeftX: number = 0;
  private joyLeftY: number = 0;
  private joyRightX: number = 0;
  private joyRightY: number = 0;

  /** 摇杆死区阈值：|x|>=20 或 |y|>=20 才保留（源 d.java:689-700） */
  private static readonly JOY_DEADZONE: number = 20;
  /** MotionEventArgs.mMotionId：1=左摇杆 2=右摇杆（源 d.java:651-666、DeviceListener.java:98-108） */
  static readonly MOTION_LEFT: number = 1;
  static readonly MOTION_RIGHT: number = 2;

  /** true = King 系表（K3），false = Kmax 表 */
  isCjzcKingFamily(): boolean {
    return this.cjzcKingFamily;
  }

  setDeviceType(type: number): void {
    this.deviceType = type;
    // 源实现（z1/aex.java:23-28）：type 6 → i.a 表（King）；type 3 → i.b 表（Kmax）；
    // 其它型号（含 -1 未识别、4、8 等）根本不是这两张表，源实现不产出 CJZC 事件（三态，不再「非 3 即 King」）。
    this.cjzcKingFamily = type === 6;
    this.cjzcDispatch = type === 6 || type === 3;
  }

  reset(): void {
    this.newKey129.reset();
    this.newKey154.reset();
    this.mouse214.reset();
    this.mouse154.reset();
    this.mouse155.reset();
    this.mouseV2.reset();
    this.kbd215.reset();
    this.kbd155.reset();
    this.kbdV2.reset();
    this.prevHyBits = 0;
    this.padDown = false;
    this.prevV2KeyBits = 0;
    this.prevTmaxKeyBits = 0;
    this.tmaxPadDown = false;
    this.hyPadX = 0;
    this.hyPadY = 0;
    this.hyBaseX = 0;
    this.hyBaseY = 0;
    this.hyKeyBits = 0;
    this.joyLeftX = 0;
    this.joyLeftY = 0;
    this.joyRightX = 0;
    this.joyRightY = 0;
  }

  /** 解析 V1 0x67 帧 */
  parseFrame(frame: HjFrame): Array<HjInputEvent> {
    const out: Array<HjInputEvent> = [];
    const p: Uint8Array = frame.payload;
    switch (frame.cmd) {
      case HjCmd.NEW_KEY:
        // 源 afl.java（PacketParser 里 129 的独立 afl 实例）
        this.parseNewKey129(p, out);
        break;
      case HjCmd.HY_KEY:
        this.parseHyKey(p, out);
        break;
      case HjCmd.KEYBOARD:
        // 源 afi.java（215 的独立 afi 实例）
        this.parseKeyboardFrame(p, 0, this.kbd215, out);
        break;
      case HjCmd.MOUSE:
        // 源 afq.java：packet.v1.d 注册表里 afq 后注册，同键覆盖 afj（d.java:66-75），214 实际生效 afq
        this.parseMouseAfq(p, 0, this.mouse214, out);
        break;
      case HjCmd.KMAX_MERGE:
        // 源 afh.java：鼠标段 payload[0..5] 走 afj；键盘段 payload[6..14]（a(9,9)）走 afi
        this.parseMergeKmax(p, out);
        break;
      case HjCmd.KING_MERGE:
        // 源 afg.java：鼠标段 payload[0..5] 走 afj；键盘段 payload[6..10]（a(9,5)）走 afl（32 位混排位图）
        this.parseMergeKing(p, out);
        break;
      case HjCmd.NEW_JOYSTICK:
        this.parseNewJoystick(p, out);
        break;
      case HjCmd.HY_JOYSTICK:
        this.parseHyJoystick(p, out);
        break;
      case HjCmd.HY_MOUSE:
        this.parseHyMouse(p, out);
        break;
      case HjCmd.HY_PAD:
        this.parseHyPad(p, out);
        break;
      case HjCmd.PAD_RELATIVE:
        this.parsePadRelative(p, out);
        break;
      case HjCmd.PAD_ABSOLUTE:
        this.parsePadAbsolute(p, out);
        break;
      case HjCmd.PAD_TYPE:
        this.info.padType = p.length > 0 ? p[0] : -1;
        break;
      case HjCmd.HW_INFO:
        this.parseHardwareInfo(p);
        break;
      case HjCmd.SERIAL:
        this.parseSerialV1(p);
        break;
      case HjCmd.CONN_PARAM:
        this.parseConnParamV1(p);
        break;
      case HjCmd.CONN_PARAM_QUERY:
        this.parseConnParamCurrent(p);
        break;
      case HjCmd.CONNECT_TYPE:
        this.info.connectType = p.length > 0 ? p[0] : -1;
        break;
      case HjCmd.CJZC_GET:
        this.parseCjzc(p, out);
        break;
      case HjCmd.CJZC_BACK:
        this.parseCjzcSetAck(p, out);
        break;
      case HjCmd.SERIAL_SET:
        this.parseSerialSetAck(p, out);
        break;
      case HjCmd.MOUSE_CLOSE0:
        // 源 z1/aez.java（166「关闭鼠标 000 数据」回包）：解析器只打日志，随后调用 dVar.f()
        // ——设备就绪收尾：重新打开 0xFF04 通知、绑定系统 HID Host Profile、广播 ACTION_DEVICE_CONNECTED_
        // （d.java:364-395、ade.java:97-104）。这是 Android 连接层/系统 HID 行为，无法安全映射为解析事件；
        // 本解析器不伪造事件，留给连接层决定（详见 Issue #6 汇报）。
        break;
      default:
        break;
    }
    return out;
  }

  /**
   * 解析 V2 特征值。
   * - isKeyMotionChar（0xFFF2）：普通型号走 afy（摇杆+8 位键位），Tmax（deviceType=4）走 afz（摇杆+触摸板+16 位键位）
   * - 0xFFF3：源 afw.java = 14 字节键鼠合帧：前 6 字节交给 afj（8 位按键、有符号滚轮），
   *   后 8 字节 value[6..14] 交给 afi（通用键盘帧）。afw 用 aej(17) 缓冲（零填充）+ Arrays.copyOfRange。
   */
  parseV2Characteristic(charUuid: string, value: Uint8Array, isKeyMotionChar: boolean): Array<HjInputEvent> {
    const out: Array<HjInputEvent> = [];
    if (isKeyMotionChar) {
      if (this.deviceType === 4) {
        this.parseTmaxKeyMotion(value, out);
      } else {
        this.parseAfyKeyMotion(value, out);
      }
      return out;
    }
    // 鼠标段：afj 的 a(3,6) 在 aej(17) 零填充缓冲上读取，短包缺字节按 0 处理
    const mp: Uint8Array = new Uint8Array(6);
    for (let i = 0; i < 6; i++) {
      mp[i] = HjProtocolParser.byteAt(value, i);
    }
    this.parseMouseAfj(mp, 0, this.mouseV2, out);
    // 键盘段：afw Arrays.copyOfRange(value, 6, 14)（长度 >=6 时不足补 0；<6 时 Java 会越界抛异常，这里跳过）
    if (value.length >= 6) {
      const kp: Uint8Array = new Uint8Array(8);
      for (let i = 0; i < 8; i++) {
        kp[i] = HjProtocolParser.byteAt(value, 6 + i);
      }
      this.parseKeyboardFrame(kp, 0, this.kbdV2, out);
    }
    return out;
  }

  /** 固件镜像标识（对应原版 packet.v1.FirmwareInfo.a：A / B） */
  static readonly FW_IMAGE_A: number = 0x41;
  static readonly FW_IMAGE_B: number = 0x42;

  /** V2 0xFFF5 固件信息（对应原版 `z1/agi.java` VersionCodeV2Parser）：
   *  版本 = value[3].value[2]；value[4] 为固件镜像（0x41=A / 0x42=B，其它值不设置）；value[5] 为 IC；
   *  value[8..9] 为小端 git 版本：agi.java:29 `value.length > 9 ? afb.a(value[9], value[8]) : 0`
   *  （afb.a(hi, lo) = (hi << 8) | (lo & 0xFF)）→ 长度 <=9 时置 0。 */
  parseV2Firmware(value: Uint8Array): void {
    if (value === undefined) {
      return;
    }
    // agi.java:29：长度不足（<=9）时 v_git 为 0（DeviceVersionBean.setV_git(0)）
    this.info.firmwareGit = value.length > 9
      ? (((value[9] & 0xFF) << 8) | (value[8] & 0xFF))
      : 0;
    if (value.length < 5) {
      // 源实现会越界读 value[2..4]；这里保持版本/镜像/IC 不改写（避免短包越界）
      return;
    }
    this.info.firmwareMajor = value[3] & 0xFF;
    this.info.firmwareMinor = value[2] & 0xFF;
    const image: number = value[4] & 0xFF;
    this.info.imageAbi = image === HjProtocolParser.FW_IMAGE_A ? 'A' : (image === HjProtocolParser.FW_IMAGE_B ? 'B' : '');
    if (value.length > 5) {
      this.info.ic = value[5] & 0xFF;
    }
  }

  /** V2 0xFFFC 序列号：每个字节按十六进制（不补前导零）拼接（对应原版 `z1/agg.java:14-19` → `zq.b(bytes, false)`）。
   *  agg 总是 `setDeviceSerizeNo(zq.b(value, false))`：空值会得到空串并把序列号置空。 */
  parseV2Serial(value: Uint8Array): void {
    if (value === undefined) {
      return;
    }
    this.info.serial = HjProtocolParser.hexOfPrefix(value, value.length);
  }

  /** V2 0xFFF9 连接参数：interval[0..1] / latency[4..5] / timeout[6..7]（源 aga） */
  parseV2ConnParam(value: Uint8Array): void {
    if (value.length >= 2) {
      this.info.connInterval = HjFrameBuilder.readU16LE(value, 0);
    }
    if (value.length >= 6) {
      this.info.connLatency = HjFrameBuilder.readU16LE(value, 4);
    }
    if (value.length >= 8) {
      this.info.connTimeout = HjFrameBuilder.readU16LE(value, 6);
    }
  }

  /** 电量（0x2A19）：单字节，可接 read 或 notify */
  parseBattery(value: Uint8Array): void {
    if (value.length > 0) {
      this.info.battery = value[0] & 0xFF;
    }
  }

  // ---------------- 各命令实现 ----------------

  /** afy：0xFFF2 = 摇杆 X/Y + 8 位键位（bit i → 内部码 i+4，不做 300 段归一化）
   *  摇杆走 dVar.a(value[0], value[1], 0, 0)（d.a 四参，见 afy.java:33）：死区/去重/motionId=1 与 130 一致。 */
  private parseAfyKeyMotion(value: Uint8Array, out: Array<HjInputEvent>): void {
    if (value.length >= 2) {
      this.emitJoystick(HjProtocolParser.s8(value[0]), HjProtocolParser.s8(value[1]), 0, 0, out);
    }
    if (value.length >= 3) {
      const bits: number = value[2] & 0xFF;
      const diff: number = (this.prevV2KeyBits ^ bits) & 0xFF;
      for (let bit = 7; bit >= 0; bit--) {
        if (((diff >>> bit) & 1) !== 0) {
          const raw: number = bit + 4;
          const code: number = HjProtocolParser.remapV2Code(raw, this.deviceType);
          out.push(HjProtocolParser.keyEvent(code, raw, ((bits >>> bit) & 1)));
        }
      }
      this.prevV2KeyBits = bits;
    }
  }

  /**
   * afz（Tmax V2）：0xFFF2 = 摇杆[0..1] + 触摸板绝对[2..3] + 16 位键位[4..5]（大端）
   * 摇杆同样走 d.a 四参（afz.java:27）；键位 bit i → 归一化(508+i)；触摸板按下时把绝对坐标线性映射到 -1..1。
   */
  private parseTmaxKeyMotion(value: Uint8Array, out: Array<HjInputEvent>): void {
    if (value.length >= 2) {
      this.emitJoystick(HjProtocolParser.s8(value[0]), HjProtocolParser.s8(value[1]), 0, 0, out);
    }
    if (value.length >= 4) {
      const down: boolean = !((value[2] & 0xFF) === 0 && (value[3] & 0xFF) === 0);
      if (down !== this.tmaxPadDown) {
        this.tmaxPadDown = down;
        const act: HjInputEvent = new HjInputEvent();
        act.kind = HjEventKind.PAD_ACTION;
        act.action = down ? 1 : 0;
        act.desc = down ? '触摸板按下' : '触摸板抬起';
        out.push(act);
      }
      if (down) {
        const ev: HjInputEvent = new HjInputEvent();
        ev.kind = HjEventKind.PAD_ABS;
        ev.x = HjProtocolParser.lerp(HjProtocolParser.s8(value[2]), -1, 1, -110, 110);
        ev.y = HjProtocolParser.lerp(HjProtocolParser.s8(value[3]), -1, 1, -127, 127);
        ev.desc = `触摸板 ${ev.x.toFixed(2)},${ev.y.toFixed(2)}`;
        out.push(ev);
      }
    }
    if (value.length >= 6) {
      const bits: number = (((value[4] & 0xFF) << 8) | (value[5] & 0xFF)) & 0xFFFF;
      const diff: number = (this.prevTmaxKeyBits ^ bits) & 0xFFFF;
      for (let bit = 15; bit >= 0; bit--) {
        if (((diff >>> bit) & 1) !== 0) {
          const raw: number = bit + 508;
          out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, ((bits >>> bit) & 1)));
        }
      }
      this.prevTmaxKeyBits = bits;
    }
  }

  private static remapV2Code(raw: number, deviceType: number): number {
    if (deviceType === 8) {
      if (raw === 10) {
        return 6;
      }
      if (raw === 11) {
        return 10;
      }
    }
    return raw;
  }

  /**
   * 源 z1/afl.java（NewKeyParser，同时用于 129 与 154 的键盘段）：
   * 1) afl.java:41-43：deviceType==4 时先把位图 & 0xFFFF00（Tmax 只保留 500 段可映射位）；
   * 2) afl.java:30-38：与上一帧异或，bit i 映射 raw = a(i, deviceType)（见 aflRawCode），
   *    经 i.a 归一化后为 -999 的跳过；按下/抬起取掩码后的位；
   * 3) 状态各自独立（129 的 afl 与 afg 内嵌的 afl 是两个实例）。
   */
  private parseNewKeyBitmap(bits: number, state: HjKeyBitmapState, out: Array<HjInputEvent>): void {
    const effective: number = this.deviceType === 4 ? (bits & 0xFFFF00) : bits;
    const diff: number = (state.bits ^ effective) >>> 0;
    for (let bit = 0; bit < 32; bit++) {
      const mask: number = 1 << bit;
      if ((diff & mask) === 0) {
        continue;
      }
      const raw: number = this.aflRawCode(bit);
      const code: number = HjKeyCode.normalize(raw);
      if (code === K.KEY_ERROR) {
        continue;
      }
      out.push(HjProtocolParser.keyEvent(code, raw, (effective & mask) === 0 ? 0 : 1));
    }
    state.bits = effective;
  }

  /** afl.java:45-53：type 2 → 600+bit；type 4/8 → 500+bit；其余 → 650+bit（随后还要经 i.a 归一化） */
  private aflRawCode(bit: number): number {
    if (this.deviceType === 2) {
      return 600 + bit;
    }
    if (this.deviceType === 4 || this.deviceType === 8) {
      return 500 + bit;
    }
    return 650 + bit;
  }

  /** cmd 129（afl.java:55-58）：payload[0..3] 混排位图 p2 | p3<<24 | p0<<16 | p1<<8；短包缺字节按 0（aej.a 空数组） */
  private parseNewKey129(p: Uint8Array, out: Array<HjInputEvent>): void {
    const bits: number = HjProtocolParser.mixedBitmap(
      HjProtocolParser.byteAt(p, 0), HjProtocolParser.byteAt(p, 1),
      HjProtocolParser.byteAt(p, 2), HjProtocolParser.byteAt(p, 3));
    this.parseNewKeyBitmap(bits, this.newKey129, out);
  }

  /** cmd 254 HY 按键帧（源 z1/afc.java:20-45）：32 位小端位图异或差量，bit i → 键 210+i（原值透传，不归一化）。
   *  - code>213（bit>3）且按下（action=1）→ 把 HY 触摸基准 c/d 刷新为当前 251 坐标 a/b（afc.java:33-36）；
   *  - code>213 的任何变化（按下/抬起）→ 键事件之后补发一次 abs pad (0,0)（afc.java:38-40）；
   *  - 帧尾 e() 更新为最新位图（251 用它决定是否上报，afc.java:43-44）。 */
  private parseHyKey(p: Uint8Array, out: Array<HjInputEvent>): void {
    const bits: number = (HjProtocolParser.byteAt(p, 0) | (HjProtocolParser.byteAt(p, 1) << 8)
      | (HjProtocolParser.byteAt(p, 2) << 16) | (HjProtocolParser.byteAt(p, 3) << 24)) >>> 0;
    const diff: number = (this.prevHyBits ^ bits) >>> 0;
    for (let bit = 0; bit < 32; bit++) {
      const mask: number = 1 << bit;
      if ((diff & mask) === 0) {
        continue;
      }
      const raw: number = bit + 210;
      const action: number = (bits & mask) === 0 ? 0 : 1;
      if (action === 1 && raw > 213) {
        this.hyBaseX = this.hyPadX;
        this.hyBaseY = this.hyPadY;
      }
      out.push(HjProtocolParser.keyEvent(raw, raw, action));
      if (raw > 213) {
        // 源 dVar.a(0.0f, 0.0f)：与 251 的触摸上报同一事件通道
        const zero: HjInputEvent = new HjInputEvent();
        zero.kind = HjEventKind.PAD_ABS;
        zero.x = 0;
        zero.y = 0;
        zero.desc = 'HY 触摸板归零';
        out.push(zero);
      }
    }
    this.prevHyBits = bits;
    this.hyKeyBits = bits;
  }

  /** 通用键盘帧（源 z1/afi.java）：kp[offset]=修饰键位图、kp[offset+1] 必须为 0、kp[offset+2..7]=6 个 HID usage。
   *  同一实现被 215（afi）、155（afh 内嵌 afi）、V2 0xFFF3（afw 内嵌 afi）使用，状态由调用方各自传入。
   *  - 修饰键 i2 从 7 到 0 差分，raw=290+i2 经 i.a 归一化；
   *  - kp[offset+1] != 0：键处理整帧跳过（不更新 usage 状态）；
   *  - usage 槽位出现 1：整帧忽略（不产生按下/抬起，也不更新 usage 状态，afi.java:47-52）；
   *  - 按下 = 当前 usage 不在上一帧集合（HashSet.remove 语义），抬起 = 上一帧集合中剩余的键（afi.java:53-67）。 */
  private parseKeyboardFrame(kp: Uint8Array, offset: number, state: HjKeyboardFrameState, out: Array<HjInputEvent>): void {
    if (kp.length < offset + 8) {
      return;
    }
    const mod: number = kp[offset] & 0xFF;
    const diffMod: number = (state.mod ^ mod) & 0xFF;
    for (let bit = 7; bit >= 0; bit--) {
      if (((diffMod >>> bit) & 1) !== 0) {
        const raw: number = 290 + bit;
        out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, ((mod >>> bit) & 1)));
      }
    }
    state.mod = mod;
    if ((kp[offset + 1] & 0xFF) !== 0) {
      return;
    }
    for (let i = offset + 2; i < offset + 8; i++) {
      if ((kp[i] & 0xFF) === 1) {
        // afi.java:47-52：usage 槽位出现 1 → 整帧忽略（连 usage 状态也不更新）
        return;
      }
    }
    const cur: Array<number> = [];
    for (let i = offset + 2; i < offset + 8; i++) {
      const usage: number = kp[i] & 0xFF;
      if (usage !== 0) {
        cur.push(usage);
      }
    }
    // 上一帧集合（源 HashSet：0/1 忽略、重复项折叠）
    const remaining: Array<number> = [];
    for (let i = 0; i < state.keys.length; i++) {
      const old: number = state.keys[i];
      if (old !== 0 && old !== 1 && remaining.indexOf(old) < 0) {
        remaining.push(old);
      }
    }
    for (let i = 0; i < cur.length; i++) {
      const usage: number = cur[i];
      const idx: number = remaining.indexOf(usage);
      if (idx >= 0) {
        remaining.splice(idx, 1);
      } else {
        const raw: number = HjProtocolParser.keyboardRaw(usage);
        out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, 1));
      }
    }
    // 源 HashSet 对多个同时抬起的键顺序不固定（按哈希桶），这里按上一帧出现顺序发出
    for (let i = 0; i < remaining.length; i++) {
      const raw: number = HjProtocolParser.keyboardRaw(remaining[i]);
      out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, 0));
    }
    // afi.java:68：this.b = a[2..8)（6 个槽位；这里保留当前帧顺序并补 0）
    state.keys = [0, 0, 0, 0, 0, 0];
    for (let i = 0; i < cur.length && i < 6; i++) {
      state.keys[i] = cur[i];
    }
  }

  /** cmd 214 生效实现 afq（源 z1/afq.java；packet.v1.d 注册表里同键后注册，覆盖 afj，见 d.java:66-75）：
   *  - 按键只取 3 位（bit0..2 → i.a(106..108) = 25/26/27）；
   *  - dx/dy = int16 小端，**无条件**上报（afq.java:32-35，含 (0,0)）；
   *  - 滚轮 = -(无符号字节 0..255)（aejVar.b() 返回 0..255，afq.java:36-39；0xFF → -255）。 */
  private parseMouseAfq(mp: Uint8Array, offset: number, state: HjMouseButtonState, out: Array<HjInputEvent>): void {
    const buttons: number = HjProtocolParser.byteAt(mp, offset);
    const diff: number = (state.buttons ^ buttons) & 0xFF;
    for (let bit = 0; bit < 3; bit++) {
      if (((diff >>> bit) & 1) !== 0) {
        const raw: number = 106 + bit;
        out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, ((buttons >>> bit) & 1)));
      }
    }
    state.buttons = buttons;
    const dx: number = HjProtocolParser.readS16LEAt(mp, offset + 1);
    const dy: number = HjProtocolParser.readS16LEAt(mp, offset + 3);
    // afq.java:32-35：dVar.b(g, g2) 无条件调用（(0,0) 也上报）
    const move: HjInputEvent = new HjInputEvent();
    move.kind = HjEventKind.MOUSE_MOVE;
    move.x = dx;
    move.y = dy;
    move.desc = `鼠标位移 ${dx},${dy}`;
    out.push(move);
    const wheel: number = HjProtocolParser.byteAt(mp, offset + 5);
    if (wheel !== 0) {
      const ev: HjInputEvent = new HjInputEvent();
      ev.kind = HjEventKind.MOUSE_WHEEL;
      ev.wheel = -wheel;
      ev.desc = `滚轮 ${-wheel}`;
      out.push(ev);
    }
  }

  /** afj（源 z1/afj.java；154/155 合帧与 V2 0xFFF3 的鼠标段）：
   *  - 按键 8 位（bit0..7 → i.a(106..113) = 25,26,27,34,35,36,37,38）；
   *  - dx/dy = int16 小端，仅非 0 才上报（afj.java:71-73）；
   *  - 滚轮 = -(有符号字节 -128..127)（byte b2 = a[5]，afj.java:74-77；0xFF → +1）。 */
  private parseMouseAfj(mp: Uint8Array, offset: number, state: HjMouseButtonState, out: Array<HjInputEvent>): void {
    const buttons: number = HjProtocolParser.byteAt(mp, offset);
    const diff: number = (state.buttons ^ buttons) & 0xFF;
    for (let bit = 0; bit < 8; bit++) {
      if (((diff >>> bit) & 1) !== 0) {
        const raw: number = 106 + bit;
        const code: number = HjKeyCode.normalize(raw);
        if (code === K.KEY_ERROR) {
          continue;
        }
        out.push(HjProtocolParser.keyEvent(code, raw, ((buttons >>> bit) & 1)));
      }
    }
    state.buttons = buttons;
    const dx: number = HjProtocolParser.readS16LEAt(mp, offset + 1);
    const dy: number = HjProtocolParser.readS16LEAt(mp, offset + 3);
    if (dx !== 0 || dy !== 0) {
      const ev: HjInputEvent = new HjInputEvent();
      ev.kind = HjEventKind.MOUSE_MOVE;
      ev.x = dx;
      ev.y = dy;
      ev.desc = `鼠标位移 ${dx},${dy}`;
      out.push(ev);
    }
    const wheelRaw: number = HjProtocolParser.byteAt(mp, offset + 5);
    const wheel: number = wheelRaw >= 0x80 ? wheelRaw - 0x100 : wheelRaw;
    if (wheel !== 0) {
      const ev: HjInputEvent = new HjInputEvent();
      ev.kind = HjEventKind.MOUSE_WHEEL;
      ev.wheel = -wheel;
      ev.desc = `滚轮 ${-wheel}`;
      out.push(ev);
    }
  }

  /** cmd 154 King1 鼠标+键盘合帧（源 z1/afg.java:22-28）：
   *  鼠标 = payload[0..5] 送 afj；
   *  键盘 = payload[6..10]（afg 的 a(9,5)）送 afl，afl 再 a(3,4) 取该段前 4 字节 = payload[6..9] 做混排位图
   *  （第 5 字节 payload[10] 被读取但不参与位图）。 */
  private parseMergeKing(p: Uint8Array, out: Array<HjInputEvent>): void {
    const mp: Uint8Array = new Uint8Array(6);
    for (let i = 0; i < 6; i++) {
      mp[i] = HjProtocolParser.byteAt(p, i);
    }
    this.parseMouseAfj(mp, 0, this.mouse154, out);
    const bits: number = HjProtocolParser.mixedBitmap(
      HjProtocolParser.byteAt(p, 6), HjProtocolParser.byteAt(p, 7),
      HjProtocolParser.byteAt(p, 8), HjProtocolParser.byteAt(p, 9));
    this.parseNewKeyBitmap(bits, this.newKey154, out);
  }

  /** cmd 155 Kmax 鼠标+键盘合帧（源 z1/afh.java:22-28）：
   *  鼠标 = payload[0..5] 送 afj；键盘 = payload[6..14]（afh 的 a(9,9)）送 afi，
   *  afi 跳过 3 个 0 后取 8 字节 = payload[6..13]（第 9 字节 payload[14] 不参与）。 */
  private parseMergeKmax(p: Uint8Array, out: Array<HjInputEvent>): void {
    const mp: Uint8Array = new Uint8Array(6);
    for (let i = 0; i < 6; i++) {
      mp[i] = HjProtocolParser.byteAt(p, i);
    }
    this.parseMouseAfj(mp, 0, this.mouse155, out);
    const kp: Uint8Array = new Uint8Array(8);
    for (let i = 0; i < 8; i++) {
      kp[i] = HjProtocolParser.byteAt(p, 6 + i);
    }
    this.parseKeyboardFrame(kp, 0, this.kbd155, out);
  }

  /** cmd 130 新摇杆帧（源 z1/afk.java + d.java:651-666）：
   *  4×int16 小端（左 x/y、右 x/y），右摇杆 Y 先取负（afk.java:24）；
   *  随后交给 d.a(int,int,int,int)：死区 (|x|>=20 || |y|>=20)、左右各一路事件（motionId 1/2）、
   *  各自与上一帧比较、没变化不上报（J/K、L/M 去重）。 */
  private parseNewJoystick(p: Uint8Array, out: Array<HjInputEvent>): void {
    const lx: number = HjProtocolParser.readS16LEAt(p, 0);
    const ly: number = HjProtocolParser.readS16LEAt(p, 2);
    const rx: number = HjProtocolParser.readS16LEAt(p, 4);
    const ry: number = -HjProtocolParser.readS16LEAt(p, 6);
    this.emitJoystick(lx, ly, rx, ry, out);
  }

  /** cmd 252 HY 左摇杆（源 z1/afd.java）：u16 小端 - 512，|d|<25 归 0，÷4 截断；
   *  随后同样走 d.a(int,int,int,int)（dVar.a(x, y, 0, 0)，afd.java:23）。 */
  private parseHyJoystick(p: Uint8Array, out: Array<HjInputEvent>): void {
    const rawX: number = HjProtocolParser.byteAt(p, 0) | (HjProtocolParser.byteAt(p, 1) << 8);
    const rawY: number = HjProtocolParser.byteAt(p, 2) | (HjProtocolParser.byteAt(p, 3) << 8);
    this.emitJoystick(HjProtocolParser.hyAxis(rawX), HjProtocolParser.hyAxis(rawY), 0, 0, out);
  }

  /**
   * 源 d.java:651-666（HJDeviceConnection.a(int,int,int,int)，被 afk/afy/afz/afd 调用）：
   *   c2 = c(lx,ly) / d = d(lx,ly)：|x|>=20 || |y|>=20 时原样保留两个轴，否则都归 0（d.java:689-700）；
   *   左摇杆（motionId=1）：只有 (J,K) 变化才发；右摇杆（motionId=2）：只有 (L,M) 变化才发。
   * 源里 J/K/L/M 是 static（d.java:45-48），所以 130 / 252 / V2 0xFFF2 共用这一份去重状态。
   */
  private emitJoystick(lx: number, ly: number, rx: number, ry: number, out: Array<HjInputEvent>): void {
    const leftActive: boolean = Math.abs(lx) >= HjProtocolParser.JOY_DEADZONE || Math.abs(ly) >= HjProtocolParser.JOY_DEADZONE;
    const leftX: number = leftActive ? lx : 0;
    const leftY: number = leftActive ? ly : 0;
    const rightActive: boolean = Math.abs(rx) >= HjProtocolParser.JOY_DEADZONE || Math.abs(ry) >= HjProtocolParser.JOY_DEADZONE;
    const rightX: number = rightActive ? rx : 0;
    const rightY: number = rightActive ? ry : 0;
    if (this.joyLeftX !== leftX || this.joyLeftY !== leftY) {
      out.push(HjProtocolParser.joystickEvent(HjProtocolParser.MOTION_LEFT, leftX, leftY));
      this.joyLeftX = leftX;
      this.joyLeftY = leftY;
    }
    if (this.joyRightX === rightX && this.joyRightY === rightY) {
      return;
    }
    out.push(HjProtocolParser.joystickEvent(HjProtocolParser.MOTION_RIGHT, rightX, rightY));
    this.joyRightX = rightX;
    this.joyRightY = rightY;
  }

  private static joystickEvent(motionId: number, x: number, y: number): HjInputEvent {
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.JOYSTICK;
    ev.motionId = motionId;
    ev.x = x;
    ev.y = y;
    ev.desc = `${motionId === HjProtocolParser.MOTION_RIGHT ? '右摇杆' : '左摇杆'} ${x},${y}`;
    return ev;
  }

  private static hyAxis(v: number): number {
    let d: number = v - 512;
    if (Math.abs(d) < 25) {
      d = 0;
    }
    return Math.trunc(d / 4);
  }

  private parseHyMouse(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 2) {
      return;
    }
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.MOUSE_MOVE;
    ev.x = HjProtocolParser.s8(p[0]) * 4;
    ev.y = HjProtocolParser.s8(p[1]) * 4;
    ev.desc = `HY 鼠标位移 ${ev.x},${ev.y}`;
    out.push(ev);
  }

  /** cmd 251 HY 触摸屏（源 z1/aff.java + packet.v1.b 状态，与 254 共用）：
   *  - 每次更新「当前坐标」a/b（hyPadX/hyPadY）；
   *  - 坐标：x = (p3&0xF0)<<4 | p1，y = (p3&0x0F)<<8 | p2（12 位）；
   *  - 位移 = 当前坐标 - 基准坐标 c/d（hyBaseX/hyBaseY）；基准只在 254 的 code>213 按下时刷新（afc.java:33-36）；
   *  - 仅当 HY 按键位图 e()（hyKeyBits）!= 0 时才上报 abs pad（aff.java:38-40）：
   *    x = lerp(dy, -1..1, -100..100)，y = -lerp(dx, ...)（aff.java:36-39）。 */
  private parseHyPad(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 5) {
      return;
    }
    const x: number = (((p[3] & 0xF0) << 4) | (p[1] & 0xFF)) & 0x0FFF;
    const y: number = (((p[3] & 0x0F) << 8) | (p[2] & 0xFF)) & 0x0FFF;
    this.hyPadX = x;
    this.hyPadY = y;
    if (this.hyKeyBits === 0) {
      return;
    }
    const dx: number = x - this.hyBaseX;
    const dy: number = y - this.hyBaseY;
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.PAD_ABS;
    ev.x = HjProtocolParser.lerp(dy, -1, 1, -100, 100);
    ev.y = -HjProtocolParser.lerp(dx, -1, 1, -100, 100);
    ev.desc = `HY 触摸板 ${ev.x.toFixed(2)},${ev.y.toFixed(2)}`;
    out.push(ev);
  }

  /** cmd 189 触摸板相对帧：payload[0] 跳过，x=payload[1]、y=-payload[2]（均为 uint8） */
  private parsePadRelative(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 3) {
      return;
    }
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.MOUSE_MOVE;
    ev.x = p[1] & 0xFF;
    ev.y = -(p[2] & 0xFF);
    ev.desc = `触摸板相对 ${ev.x},${ev.y}`;
    out.push(ev);
  }

  /** cmd 191 触摸板绝对帧：payload[1]/[2] 同为 0 表示抬起 */
  private parsePadAbsolute(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 5) {
      return;
    }
    const down: boolean = !((p[1] & 0xFF) === 0 && (p[2] & 0xFF) === 0);
    if (down !== this.padDown) {
      this.padDown = down;
      const ev: HjInputEvent = new HjInputEvent();
      ev.kind = HjEventKind.PAD_ACTION;
      ev.action = down ? 1 : 0;
      ev.desc = down ? '触摸板按下' : '触摸板抬起';
      out.push(ev);
    }
    if (!down) {
      return;
    }
    const rawX: number = (((p[3] & 0xFF) & 0x0F) << 8) | (p[1] & 0xFF);
    const rawY: number = (p[2] & 0xFF) | ((p[3] & 0xF0) << 4);
    const ev2: HjInputEvent = new HjInputEvent();
    ev2.kind = HjEventKind.PAD_ABS;
    ev2.x = HjProtocolParser.lerp(rawX, -1, 1, 300, 1700);
    ev2.y = HjProtocolParser.lerp(rawY, -1, 1, 260, 1311);
    ev2.desc = `触摸板 ${ev2.x.toFixed(2)},${ev2.y.toFixed(2)}`;
    out.push(ev2);
  }

  /** CMD 151：槽位号 + 7 对 (page, code)（源 z1/aex.java） */
  private parseCjzc(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (!this.cjzcDispatch) {
      return; // #75⑤：源 aex.java:23-28 只对 deviceType 6/3 分发，其它型号不产生事件
    }
    if (p.length < 4) {
      return;
    }
    const slot: number = p[1] & 0xFF;
    const keys: Array<number> = [];
    for (let i = 0; i < 7; i++) {
      const idx: number = 2 + i * 2;
      if (idx + 1 >= p.length) {
        break;
      }
      const page: number = p[idx] & 0xFF;
      const code: number = p[idx + 1] & 0xFF;
      keys.push(HjCjzcCode.fromPageCode(page, code, this.cjzcKingFamily));
    }
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.CJZC;
    ev.x = slot;
    ev.keyList = keys;
    ev.desc = `键位槽 ${slot}：${keys.length} 个键`;
    out.push(ev);
  }

  /** cmd 218 序列号（源 z1/afo.java:17-22）：取 payload[0..15]（aej.a(0,16)），再
   *  zq.b(bytes, false) 逐字节 `%x` 不补零拼接（与 V2 0xFFFC 一致）。
   *  长度不足 16 时 a(0,16) 返回空数组 → zq.b 得空串，原版会把序列号置空。 */
  private parseSerialV1(p: Uint8Array): void {
    if (p.length < 16) {
      this.info.serial = '';
      return;
    }
    this.info.serial = HjProtocolParser.hexOfPrefix(p, 16);
  }

  /** cmd 152 PUBG 键位槽写入回包（源 z1/aey.java:18-23）：跳过帧头 3 字节与 payload[0]，
   *  读 payload[1] 为槽位号 → 原版 `dVar.b(槽位)` 广播 ACTION_CJZC_KEYMAP_SET_（d.java:402-409）。
   *  这里发独立的 CJZC_SET_ACK 事件（x=槽位），不携带 keyList，避免覆盖 151 的回读结果。 */
  private parseCjzcSetAck(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 2) {
      return;
    }
    const slot: number = p[1] & 0xFF;
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.CJZC_SET_ACK;
    ev.x = slot;
    ev.desc = `键位槽 ${slot} 写入回包`;
    out.push(ev);
  }

  /** cmd 224 大厅设置序列号回包（源 z1/afp.java:18-25）：payload[0..15] 按 UTF-8 转字符串，仅打日志。
   *  Java 不更新 deviceSerizeNo（序列号仍以 218/0xFFFC 为准）；这里同样不改 info.serial，
   *  仅发 DEVICE_NOTE 事件让回显文本可观测。 */
  private parseSerialSetAck(p: Uint8Array, out: Array<HjInputEvent>): void {
    // 源 aejVar.a(0,16)：长度不足 16 时返回空数组（与 218 同一口径）
    const text: string = p.length >= 16 ? HjProtocolParser.utf8OfPrefix(p, 16) : '';
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.DEVICE_NOTE;
    ev.desc = `设置序列号回包：${text}`;
    out.push(ev);
  }

  /** cmd 220 硬件信息包（源 z1/afb.java）：payload[0]=子帧类型
   *  - 0=版本：payload[1]=major、payload[2]=minor，v_git 默认 0（DeviceVersionBean(v0,v1)）；
   *  - 2=IC：payload[1]；
   *  - 4=镜像：payload[1]=0xAA/0xBB；随后「A、再一个 A 复核」「B、再一个 B 复核」，
   *    每组两个字节按大端组成 u16（afb.a(hi, lo) = hi<<8 | lo），两份相等才采纳，否则 -1（afb.java:55-61）。 */
  private parseHardwareInfo(p: Uint8Array): void {
    if (p.length < 1) {
      return;
    }
    const sub: number = p[0] & 0xFF;
    if (sub === 0 && p.length >= 3) {
      this.info.firmwareMajor = p[1] & 0xFF;
      this.info.firmwareMinor = p[2] & 0xFF;
      this.info.firmwareGit = 0;
    } else if (sub === 2 && p.length >= 2) {
      this.info.ic = p[1] & 0xFF;
    } else if (sub === 4) {
      // afb.java:43-51 依次读 image(p1)、p2..p5、p6..p9 → 完整子帧固定 10 字节
      if (p.length < 10) {
        return;
      }
      const abi: number = p[1] & 0xFF;
      this.info.imageAbi = abi === 0xAA ? 'A' : (abi === 0xBB ? 'B' : `0x${abi.toString(16)}`);
      const a1: number = HjProtocolParser.be16(p[2] & 0xFF, p[3] & 0xFF);
      const a2: number = HjProtocolParser.be16(p[4] & 0xFF, p[5] & 0xFF);
      this.info.checksumA = a1 === a2 ? a1 : -1;
      const b1: number = HjProtocolParser.be16(p[6] & 0xFF, p[7] & 0xFF);
      const b2: number = HjProtocolParser.be16(p[8] & 0xFF, p[9] & 0xFF);
      this.info.checksumB = b1 === b2 ? b1 : -1;
    }
  }

  /** cmd 173 连接参数回包：先跳 1 字节，interval[1..2]/latency[3..4]/timeout[5..6]（源 afn.java:17-24） */
  private parseConnParamV1(p: Uint8Array): void {
    if (p.length >= 7) {
      this.info.connInterval = HjFrameBuilder.readU16LE(p, 1);
      this.info.connLatency = HjFrameBuilder.readU16LE(p, 3);
      this.info.connTimeout = HjFrameBuilder.readU16LE(p, 5);
    }
  }

  /** cmd 174 当前 BLE 连接参数（源 z1/afr.java:17-20）：与 173 不同，**不跳过** payload[0]：
   *  interval=LE(p0,p1)、latency=LE(p2,p3)、timeout=LE(p4,p5)。
   *  Java 仅打日志、不写状态；这里写入 info.conn* 作为可观测状态（无事件、无副作用）。 */
  private parseConnParamCurrent(p: Uint8Array): void {
    if (p.length >= 6) {
      this.info.connInterval = HjFrameBuilder.readU16LE(p, 0);
      this.info.connLatency = HjFrameBuilder.readU16LE(p, 2);
      this.info.connTimeout = HjFrameBuilder.readU16LE(p, 4);
    }
  }

  static keyEvent(code: number, raw: number, action: number): HjInputEvent {
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.KEY;
    ev.code = code;
    ev.raw = raw;
    ev.action = action;
    ev.desc = `${HjKeyCode.nameOf(code)} ${action === 1 ? '按下' : '抬起'}`;
    return ev;
  }

  private static s8(v: number): number {
    const x: number = v & 0xFF;
    return x >= 0x80 ? x - 0x100 : x;
  }

  private static lerp(v: number, outMin: number, outMax: number, inMin: number, inMax: number): number {
    if (v < inMin) {
      return outMin;
    }
    if (v > inMax) {
      return outMax;
    }
    if (inMin === inMax) {
      return (outMax - outMin) / 2 + outMin;
    }
    return outMin + ((outMax - outMin) * (v - inMin)) / (inMax - inMin);
  }

  /**
   * 通用键盘帧的 usage → raw：源 `z1/afi.java:53-56` 对 `byte[]` 元素直接 `a[i4] + 300`，
   * Java byte 先符号扩展再相加（如 usage 0x9C = -100 → raw 200 → `i.a(200)=50`）；
   * 旧实现按无符号 `usage + 300`（0x9C → 456 → normalize=-999）与 Java 不符（独立验收低-1）。
   * `raw` 仍按 Java 语义记 `signed + 300`；键状态/相等比较仍用无符号字节值（与 Java byte 等价）。
   */
  private static keyboardRaw(usage: number): number {
    const signedUsage: number = usage >= 0x80 ? usage - 0x100 : usage;
    return signedUsage + 300;
  }

  /** 越界读返回 0（对应 aej 顺序缓冲：读尽后返回 0 / 零填充缓冲） */
  private static byteAt(arr: Uint8Array, index: number): number {
    return index >= 0 && index < arr.length ? (arr[index] & 0xFF) : 0;
  }

  private static readS16LEAt(arr: Uint8Array, offset: number): number {
    const v: number = HjProtocolParser.byteAt(arr, offset) | (HjProtocolParser.byteAt(arr, offset + 1) << 8);
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  /** 大端 16 位（源 afb.java:18-20 `a(hi, lo) = ((hi << 8) & 0xFF00) | (lo & 255)`） */
  private static be16(hi: number, lo: number): number {
    return ((hi & 0xFF) << 8) | (lo & 0xFF);
  }

  /** 32 位混排位图（源 afl.java:57）：b2 | b3<<24 | b0<<16 | b1<<8 */
  private static mixedBitmap(b0: number, b1: number, b2: number, b3: number): number {
    return ((b2 & 0xFF) | ((b3 & 0xFF) << 24) | ((b0 & 0xFF) << 16) | ((b1 & 0xFF) << 8));
  }

  /** 前 maxLen 个字节逐字节十六进制、不补零（源 zq.b(bytes, false)，zq.java:45-55） */
  private static hexOfPrefix(arr: Uint8Array, maxLen: number): string {
    let s: string = '';
    const n: number = Math.min(maxLen, arr.length);
    for (let i = 0; i < n; i++) {
      s += (arr[i] & 0xFF).toString(16);
    }
    return s;
  }

  /** UTF-8 解码前 maxLen 字节（源 `new String(bytes, "UTF-8")`；仅用于 CMD224 回显展示） */
  private static utf8OfPrefix(arr: Uint8Array, maxLen: number): string {
    const n: number = Math.min(maxLen, arr.length);
    let s: string = '';
    let i: number = 0;
    while (i < n) {
      const b0: number = arr[i] & 0xFF;
      if (b0 < 0x80) {
        s += String.fromCharCode(b0);
        i += 1;
      } else if (b0 >= 0xC0 && b0 < 0xE0 && i + 1 < n) {
        s += String.fromCharCode(((b0 & 0x1F) << 6) | (arr[i + 1] & 0x3F));
        i += 2;
      } else if (b0 >= 0xE0 && b0 < 0xF0 && i + 2 < n) {
        s += String.fromCharCode(((b0 & 0x0F) << 12) | ((arr[i + 1] & 0x3F) << 6) | (arr[i + 2] & 0x3F));
        i += 3;
      } else if (b0 >= 0xF0 && b0 < 0xF8 && i + 3 < n) {
        const cp: number = ((b0 & 0x07) << 18) | ((arr[i + 1] & 0x3F) << 12)
          | ((arr[i + 2] & 0x3F) << 6) | (arr[i + 3] & 0x3F);
        const v: number = cp - 0x10000;
        s += String.fromCharCode(0xD800 + (v >> 10));
        s += String.fromCharCode(0xDC00 + (v & 0x3FF));
        i += 4;
      } else {
        i += 1;
      }
    }
    return s;
  }
}
