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
  JOYSTICK = 3,     // 摇杆
  PAD_ABS = 4,      // 触摸板/屏幕绝对坐标（已归一化到约 -1..1）
  PAD_ACTION = 5,   // 触摸板按下/抬起
  CJZC = 6          // 键位槽回包（x=槽位，keyList=7 个内部键码）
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

  /** 设置连接方式：0=BLE，1=HID */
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
 * 协议解析器：持有跨帧状态（位图异或差量、键盘按键集合等）。
 * 输出统一的 HjInputEvent；同时更新 HjDeviceInfo。
 */
export class HjProtocolParser {
  info: HjDeviceInfo = new HjDeviceInfo();

  private prevNewKeyBits: number = 0;
  private prevHyBits: number = 0;
  private prevKeyMod: number = 0;
  private prevKbdKeys: Array<number> = [0, 0, 0, 0, 0, 0];
  private prevMouseButtons: number = 0;
  private padDown: boolean = false;
  private deviceType: number = -1;
  /** CJZC 使用哪套 page/code 表：King 系（K3/King1）为 true，Kmax 为 false */
  private cjzcKingFamily: boolean = true;
  private prevV2KeyBits: number = 0;
  private prevTmaxKeyBits: number = 0;
  private tmaxPadDown: boolean = false;
  /** HY 触摸屏（cmd 251）基准坐标与「是否有键按下」状态 */
  private hyPadX: number = -1;
  private hyPadY: number = -1;
  private hyKeyBits: number = 0;

  /** true = King 系表（K3），false = Kmax 表 */
  isCjzcKingFamily(): boolean {
    return this.cjzcKingFamily;
  }

  setDeviceType(type: number): void {
    this.deviceType = type;
    // 源实现：type 6 用 i.a 表（King），type 3 用 i.b 表（Kmax）
    this.cjzcKingFamily = type !== 3;
  }

  reset(): void {
    this.prevNewKeyBits = 0;
    this.prevHyBits = 0;
    this.prevKeyMod = 0;
    this.prevKbdKeys = [0, 0, 0, 0, 0, 0];
    this.prevMouseButtons = 0;
    this.padDown = false;
    this.prevV2KeyBits = 0;
    this.prevTmaxKeyBits = 0;
    this.tmaxPadDown = false;
    this.hyPadX = -1;
    this.hyPadY = -1;
    this.hyKeyBits = 0;
  }

  /** 解析 V1 0x67 帧 */
  parseFrame(frame: HjFrame): Array<HjInputEvent> {
    const out: Array<HjInputEvent> = [];
    const p: Uint8Array = frame.payload;
    switch (frame.cmd) {
      case HjCmd.NEW_KEY:
        this.parseNewKey(p, out);
        break;
      case HjCmd.HY_KEY:
        this.parseHyKey(p, out);
        break;
      case HjCmd.KEYBOARD:
        this.parseKeyboardAt(p, 0, out);
        break;
      case HjCmd.MOUSE:
        this.parseMouseAt(p, 0, out);
        break;
      case HjCmd.KMAX_MERGE:
        // 鼠标段 payload[0..5]；键盘段 payload[6..14]（源 afh: a(9,9)，帧偏移 9 = payload[6]）
        this.parseMerge(p, 6, 9, out);
        break;
      case HjCmd.KING_MERGE:
        // 键盘段 payload[6..10]（源 afg: a(9,5)）
        this.parseMerge(p, 6, 5, out);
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
        this.info.serial = HjProtocolParser.asciiOf(p, 16);
        break;
      case HjCmd.CONN_PARAM:
        this.parseConnParamV1(p);
        break;
      case HjCmd.CONNECT_TYPE:
        this.info.connectType = p.length > 0 ? p[0] : -1;
        break;
      case HjCmd.CJZC_GET:
        this.parseCjzc(p, out);
        break;
      default:
        break;
    }
    return out;
  }

  /**
   * 解析 V2 特征值。
   * - isKeyMotionChar（0xFFF2）：普通型号走 afy（摇杆+8 位键位），Tmax（deviceType=4）走 afz（摇杆+触摸板+16 位键位）
   * - 0xFFF3：前 6 字节鼠标帧 + 后 8 字节键盘帧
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
    if (value.length >= 6) {
      const mp: Uint8Array = new Uint8Array(6);
      for (let i = 0; i < 6; i++) {
        mp[i] = value[i];
      }
      this.parseMouseAt(mp, 0, out);
    }
    if (value.length >= 14) {
      const kp: Uint8Array = new Uint8Array(8);
      for (let i = 0; i < 8; i++) {
        kp[i] = value[6 + i];
      }
      this.parseKeyboardAt(kp, 0, out);
    }
    return out;
  }

  /** 固件镜像标识（对应原版 packet.v1.FirmwareInfo.a：A / B） */
  static readonly FW_IMAGE_A: number = 0x41;
  static readonly FW_IMAGE_B: number = 0x42;

  /** V2 0xFFF5 固件信息（对应原版 `z1/agi.java` VersionCodeV2Parser）：
   *  版本 = value[3] . value[2]；value[4] 为固件镜像（0x41=A / 0x42=B，其它值不设置）；value[5] 为 IC。 */
  parseV2Firmware(value: Uint8Array): void {
    if (value === undefined || value.length < 5) {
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

  /** V2 0xFFFC 序列号：每个字节按十六进制（不补前导零）拼接（对应原版 `z1/agg.java` → `zq.b(bytes, false)`） */
  parseV2Serial(value: Uint8Array): void {
    if (value === undefined || value.length === 0) {
      return;
    }
    let s: string = '';
    for (let i = 0; i < value.length; i++) {
      s += (value[i] & 0xFF).toString(16);
    }
    this.info.serial = s;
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

  /** afy：0xFFF2 = 摇杆 X/Y + 8 位键位（bit i → 内部码 i+4，不做 300 段归一化） */
  private parseAfyKeyMotion(value: Uint8Array, out: Array<HjInputEvent>): void {
    if (value.length >= 2) {
      const ev: HjInputEvent = new HjInputEvent();
      ev.kind = HjEventKind.JOYSTICK;
      ev.x = HjProtocolParser.s8(value[0]);
      ev.y = HjProtocolParser.s8(value[1]);
      ev.desc = `摇杆 ${ev.x},${ev.y}`;
      out.push(ev);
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
   * 键位 bit i → 归一化(508+i)；触摸板按下时把绝对坐标线性映射到 -1..1。
   */
  private parseTmaxKeyMotion(value: Uint8Array, out: Array<HjInputEvent>): void {
    if (value.length >= 2) {
      const ev: HjInputEvent = new HjInputEvent();
      ev.kind = HjEventKind.JOYSTICK;
      ev.x = HjProtocolParser.s8(value[0]);
      ev.y = HjProtocolParser.s8(value[1]);
      ev.desc = `摇杆 ${ev.x},${ev.y}`;
      out.push(ev);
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

  /** cmd 129 新按键帧：payload[0..3] 混排大端 p2|p3<<24|p0<<16|p1<<8 */
  private parseNewKey(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 4) {
      return;
    }
    const bits: number = (p[2] & 0xFF) | ((p[3] & 0xFF) << 24) | ((p[0] & 0xFF) << 16) | ((p[1] & 0xFF) << 8);
    let effective: number = bits;
    if (this.deviceType === 4) {
      effective = bits & 0xFFFF00;
    }
    const diff: number = (this.prevNewKeyBits ^ effective) >>> 0;
    for (let bit = 0; bit < 32; bit++) {
      const mask: number = 1 << bit;
      if ((diff & mask) === 0) {
        continue;
      }
      const raw: number = this.newKeyRawCode(bit);
      const code: number = HjKeyCode.normalize(raw);
      if (code === K.KEY_ERROR) {
        continue;
      }
      out.push(HjProtocolParser.keyEvent(code, raw, (effective & mask) === 0 ? 0 : 1));
    }
    this.prevNewKeyBits = effective;
  }

  private newKeyRawCode(bit: number): number {
    if (this.deviceType === 2) {
      return 600 + bit;
    }
    if (this.deviceType === 4 || this.deviceType === 8) {
      return 500 + bit;
    }
    return 650 + bit;
  }

  /** cmd 254 HY 按键帧：源实现**直接透传** 210+bit，不做归一化 */
  private parseHyKey(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 4) {
      return;
    }
    const bits: number = (p[0] & 0xFF) | ((p[1] & 0xFF) << 8) | ((p[2] & 0xFF) << 16) | ((p[3] & 0xFF) << 24);
    const diff: number = (this.prevHyBits ^ bits) >>> 0;
    for (let bit = 0; bit < 32; bit++) {
      const mask: number = 1 << bit;
      if ((diff & mask) === 0) {
        continue;
      }
      const raw: number = bit + 210;
      out.push(HjProtocolParser.keyEvent(raw, raw, (bits & mask) === 0 ? 0 : 1));
    }
    this.prevHyBits = bits;
    this.hyKeyBits = bits;
  }

  /** cmd 215 通用键盘帧：payload[0]=修饰键位图，payload[1] 必须为 0，payload[2..7]=6 个 usage */
  private parseKeyboardAt(kp: Uint8Array, offset: number, out: Array<HjInputEvent>): void {
    if (kp.length < offset + 8) {
      return;
    }
    const mod: number = kp[offset] & 0xFF;
    const diffMod: number = (this.prevKeyMod ^ mod) & 0xFF;
    for (let bit = 7; bit >= 0; bit--) {
      if (((diffMod >>> bit) & 1) !== 0) {
        const raw: number = 290 + bit;
        out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, ((mod >>> bit) & 1)));
      }
    }
    this.prevKeyMod = mod;
    // 源实现：payload[1] 非 0 时整帧丢弃（不是只跳过该字节）
    if ((kp[offset + 1] & 0xFF) !== 0) {
      return;
    }
    const cur: Array<number> = [];
    for (let i = offset + 2; i < offset + 8; i++) {
      const usage: number = kp[i] & 0xFF;
      if (usage !== 0 && usage !== 1) {
        cur.push(usage);
      }
    }
    for (let i = 0; i < cur.length; i++) {
      const usage: number = cur[i];
      let found: boolean = false;
      for (let j = 0; j < 6; j++) {
        if (this.prevKbdKeys[j] === usage) {
          found = true;
          break;
        }
      }
      if (!found) {
        const raw: number = usage + 300;
        out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, 1));
      }
    }
    for (let j = 0; j < 6; j++) {
      const old: number = this.prevKbdKeys[j];
      if (old === 0) {
        continue;
      }
      let still: boolean = false;
      for (let i = 0; i < cur.length; i++) {
        if (cur[i] === old) {
          still = true;
          break;
        }
      }
      if (!still) {
        const raw: number = old + 300;
        out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, 0));
      }
    }
    this.prevKbdKeys = [0, 0, 0, 0, 0, 0];
    for (let i = 0; i < cur.length && i < 6; i++) {
      this.prevKbdKeys[i] = cur[i];
    }
  }

  /** cmd 214 通用鼠标帧：payload[0]=按键位图，[1..2]=dx，[3..4]=dy（int16 小端），[5]=滚轮 */
  private parseMouseAt(mp: Uint8Array, offset: number, out: Array<HjInputEvent>): void {
    if (mp.length < offset + 6) {
      return;
    }
    const buttons: number = mp[offset] & 0xFF;
    const diff: number = (this.prevMouseButtons ^ buttons) & 0xFF;
    for (let bit = 0; bit < 3; bit++) {
      if (((diff >>> bit) & 1) !== 0) {
        const raw: number = 106 + bit;
        out.push(HjProtocolParser.keyEvent(HjKeyCode.normalize(raw), raw, ((buttons >>> bit) & 1)));
      }
    }
    this.prevMouseButtons = buttons;
    const dx: number = HjFrameBuilder.readS16LE(mp, offset + 1);
    const dy: number = HjFrameBuilder.readS16LE(mp, offset + 3);
    if (dx !== 0 || dy !== 0) {
      const ev: HjInputEvent = new HjInputEvent();
      ev.kind = HjEventKind.MOUSE_MOVE;
      ev.x = dx;
      ev.y = dy;
      ev.desc = `鼠标位移 ${dx},${dy}`;
      out.push(ev);
    }
    // 源实现：无符号字节后取负（0xFF → -255）
    const wheel: number = mp[offset + 5] & 0xFF;
    if (wheel !== 0) {
      const ev: HjInputEvent = new HjInputEvent();
      ev.kind = HjEventKind.MOUSE_WHEEL;
      ev.wheel = -wheel;
      ev.desc = `滚轮 ${-wheel}`;
      out.push(ev);
    }
  }

  /** 合帧：鼠标 payload[0..5] + 键盘 payload[kbOffset .. kbOffset+kbLen-1] */
  private parseMerge(p: Uint8Array, kbOffset: number, kbLen: number, out: Array<HjInputEvent>): void {
    if (p.length >= 6) {
      const mp: Uint8Array = new Uint8Array(6);
      for (let i = 0; i < 6; i++) {
        mp[i] = p[i];
      }
      this.parseMouseAt(mp, 0, out);
    }
    if (p.length < kbOffset + 1) {
      return;
    }
    // 源实现把键盘段包成 [0,0,0] + 数据，键盘解析器再跳过 3 字节；
    // 等价于「数据首字节 = 修饰键位图」，这里直接构造 8 字节键盘帧（不足补 0）。
    const kp: Uint8Array = new Uint8Array(8);
    const copyLen: number = Math.min(kbLen, Math.min(8, p.length - kbOffset));
    for (let i = 0; i < copyLen; i++) {
      kp[i] = p[kbOffset + i];
    }
    this.parseKeyboardAt(kp, 0, out);
  }

  /** cmd 130 新摇杆帧：4×int16 小端，右摇杆 Y 取负（源 afk） */
  private parseNewJoystick(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 8) {
      return;
    }
    const lx: number = HjFrameBuilder.readS16LE(p, 0);
    const ly: number = HjFrameBuilder.readS16LE(p, 2);
    const rx: number = HjFrameBuilder.readS16LE(p, 4);
    const ry: number = -HjFrameBuilder.readS16LE(p, 6);
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.JOYSTICK;
    ev.x = lx;
    ev.y = ly;
    ev.desc = `摇杆 L(${lx},${ly}) R(${rx},${ry})`;
    out.push(ev);
  }

  private parseHyJoystick(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 4) {
      return;
    }
    const rawX: number = HjFrameBuilder.readU16LE(p, 0);
    const rawY: number = HjFrameBuilder.readU16LE(p, 2);
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.JOYSTICK;
    ev.x = HjProtocolParser.hyAxis(rawX);
    ev.y = HjProtocolParser.hyAxis(rawY);
    ev.desc = `摇杆 ${ev.x},${ev.y}`;
    out.push(ev);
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

  /** cmd 251 HY 触摸屏：12 位绝对坐标，按上一帧差分后映射到 -1..1（源 aff） */
  private parseHyPad(p: Uint8Array, out: Array<HjInputEvent>): void {
    if (p.length < 5) {
      return;
    }
    const x: number = (((p[3] & 0xF0) << 4) | (p[1] & 0xFF)) & 0x0FFF;
    const y: number = (((p[3] & 0x0F) << 8) | (p[2] & 0xFF)) & 0x0FFF;
    if (this.hyPadX < 0) {
      this.hyPadX = x;
      this.hyPadY = y;
      return;
    }
    const dx: number = x - this.hyPadX;
    const dy: number = y - this.hyPadY;
    this.hyPadX = x;
    this.hyPadY = y;
    if (this.hyKeyBits === 0) {
      return;
    }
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

  private parseHardwareInfo(p: Uint8Array): void {
    if (p.length < 1) {
      return;
    }
    const sub: number = p[0] & 0xFF;
    if (sub === 0 && p.length >= 3) {
      this.info.firmwareMajor = p[1] & 0xFF;
      this.info.firmwareMinor = p[2] & 0xFF;
    } else if (sub === 2 && p.length >= 2) {
      this.info.ic = p[1] & 0xFF;
    } else if (sub === 4 && p.length >= 6) {
      const abi: number = p[1] & 0xFF;
      this.info.imageAbi = abi === 0xAA ? 'A' : (abi === 0xBB ? 'B' : `0x${abi.toString(16)}`);
      this.info.checksumA = ((p[2] & 0xFF) << 8) | (p[3] & 0xFF);
      this.info.checksumB = ((p[4] & 0xFF) << 8) | (p[5] & 0xFF);
    }
  }

  /** cmd 173 连接参数回包：先跳 1 字节，interval[1..2]/latency[3..4]/timeout[5..6]（源 afn） */
  private parseConnParamV1(p: Uint8Array): void {
    if (p.length >= 7) {
      this.info.connInterval = HjFrameBuilder.readU16LE(p, 1);
      this.info.connLatency = HjFrameBuilder.readU16LE(p, 3);
      this.info.connTimeout = HjFrameBuilder.readU16LE(p, 5);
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

  private static asciiOf(arr: Uint8Array, maxLen: number): string {
    let s: string = '';
    const n: number = Math.min(maxLen, arr.length);
    for (let i = 0; i < n; i++) {
      const c: number = arr[i] & 0xFF;
      if (c === 0) {
        break;
      }
      s += String.fromCharCode(c);
    }
    return s.trim();
  }
}
