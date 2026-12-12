/**
 * 协议自检：用「构造帧 → 解析」的方式验证帧格式、校验和与各命令解析是否符合逆向结论。
 * 断言值均按「反编译源码推导」给出（而非迎合当前实现），覆盖 189/173/154/254/滚轮/Tmax 等易错路径。
 */
import { HjCmd } from '../common/HjConst';
import { K } from './HjKeyEvent';
import { HjEventKind, HjFrame, HjFrameBuilder, HjFrameDecoder, HjInputEvent, HjProtocolParser } from './HjProtocol';

export class SelfTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

export class SelfTestReport {
  items: Array<SelfTestItem> = [];

  get total(): number {
    return this.items.length;
  }

  get passed(): number {
    let n: number = 0;
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].pass) {
        n++;
      }
    }
    return n;
  }

  get allPass(): boolean {
    return this.passed === this.total && this.total > 0;
  }
}

export class HjSelfTest {
  static run(deviceType: number): SelfTestReport {
    const report: SelfTestReport = new SelfTestReport();
    HjSelfTest.checkFraming(report);
    HjSelfTest.checkChecksum(report);
    HjSelfTest.checkKeyboard(report);
    HjSelfTest.checkMouse(report);
    HjSelfTest.checkWheelUnsigned(report);
    HjSelfTest.checkNewKey(report, deviceType);
    HjSelfTest.checkMergeFrames(report);
    HjSelfTest.checkHyKey(report);
    HjSelfTest.checkPadRelative(report);
    HjSelfTest.checkHardwareInfo(report);
    HjSelfTest.checkSerial(report);
    HjSelfTest.checkBattery(report);
    HjSelfTest.checkConnParamV1(report);
    HjSelfTest.checkV2KeyMotion(report);
    HjSelfTest.checkV2ConnParam(report);
    HjSelfTest.checkTmaxKeyMotion(report);
    HjSelfTest.checkCjzcKeymap(report);
    return report;
  }

  private static add(report: SelfTestReport, name: string, expected: string, actual: string): void {
    const item: SelfTestItem = new SelfTestItem();
    item.name = name;
    item.expected = expected;
    item.actual = actual;
    item.pass = expected === actual;
    report.items.push(item);
  }

  private static parser(type: number): HjProtocolParser {
    const p: HjProtocolParser = new HjProtocolParser();
    p.setDeviceType(type);
    return p;
  }

  private static framesOf(bytes: Uint8Array): Array<HjFrame> {
    return new HjFrameDecoder().feed(bytes);
  }

  private static keySummary(events: Array<HjInputEvent>): string {
    let got: string = '';
    for (let i = 0; i < events.length; i++) {
      if (events[i].kind === HjEventKind.KEY) {
        got += `${events[i].code}:${events[i].action};`;
      }
    }
    return got;
  }

  /** 帧构造：0x67 | len | cmd | payload | sum */
  private static checkFraming(report: SelfTestReport): void {
    const frame: Uint8Array = HjFrameBuilder.build(HjCmd.HW_INFO, new Uint8Array([0, 1, 7]));
    HjSelfTest.add(report, '帧头/长度/命令', '67 07 DC 00 01 07 52', HjFrameBuilder.toHex(frame));
    let sum: number = 0;
    for (let i = 0; i < frame.length - 1; i++) {
      sum = (sum + frame[i]) & 0xFF;
    }
    HjSelfTest.add(report, '校验和（前序字节累加低 8 位）', '52', (sum & 0xFF).toString(16));
  }

  /** 校验和错误必须被丢弃 */
  private static checkChecksum(report: SelfTestReport): void {
    const frame: Uint8Array = HjFrameBuilder.build(HjCmd.HW_INFO, new Uint8Array([0, 1, 7]));
    frame[frame.length - 1] = (frame[frame.length - 1] + 1) & 0xFF;
    const frames: Array<HjFrame> = HjSelfTest.framesOf(frame);
    HjSelfTest.add(report, '错误校验帧被丢弃', '0', `${frames.length}`);
  }

  /** cmd 215 键盘帧：payload[0]=修饰键位图，payload[2..7]=HID usage */
  private static checkKeyboard(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x02, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    // 修饰键 bit1 -> raw 291 -> KMC_LIFT_SHIFT(119)；usage 4 -> raw 304 -> KMC_A(107)
    HjSelfTest.add(report, '键盘帧：Shift+A', `${K.KMC_LIFT_SHIFT}:1;${K.KMC_A}:1;`, HjSelfTest.keySummary(events));
  }

  /** cmd 214 鼠标帧：payload[0]=按键位图，[1..2]=dx，[3..4]=dy（int16 小端），[5]=滚轮 */
  private static checkMouse(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.MOUSE,
      new Uint8Array([0x01, 0x0A, 0x00, 0xF6, 0xFF, 0x01])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    let key: string = '';
    let move: string = '';
    let wheel: string = '';
    for (let i = 0; i < events.length; i++) {
      const ev: HjInputEvent = events[i];
      if (ev.kind === HjEventKind.KEY) {
        key = `${ev.code}:${ev.action}`;
      } else if (ev.kind === HjEventKind.MOUSE_MOVE) {
        move = `${ev.x},${ev.y}`;
      } else if (ev.kind === HjEventKind.MOUSE_WHEEL) {
        wheel = `${ev.wheel}`;
      }
    }
    HjSelfTest.add(report, '鼠标帧：左键', `${K.KEY_M_LEFT}:1`, key);
    HjSelfTest.add(report, '鼠标帧：位移 (10,-10)', '10,-10', move);
    HjSelfTest.add(report, '鼠标帧：滚轮 +1 → -1', '-1', wheel);
  }

  /** 滚轮以无符号字节取负：0xFF → -255 */
  private static checkWheelUnsigned(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.MOUSE,
      new Uint8Array([0x00, 0x00, 0x00, 0x00, 0x00, 0xFF])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    let wheel: string = '';
    for (let i = 0; i < events.length; i++) {
      if (events[i].kind === HjEventKind.MOUSE_WHEEL) {
        wheel = `${events[i].wheel}`;
      }
    }
    HjSelfTest.add(report, '滚轮 0xFF → -255（无符号语义）', '-255', wheel);
  }

  /** cmd 129 新按键帧：混排大端位图，按型号映射到 650/600/500 段 */
  private static checkNewKey(report: SelfTestReport, deviceType: number): void {
    const parser: HjProtocolParser = HjSelfTest.parser(deviceType);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_KEY,
      new Uint8Array([0x00, 0x00, 0x01, 0x00])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    let raw: string = '';
    for (let i = 0; i < events.length; i++) {
      if (events[i].kind === HjEventKind.KEY) {
        raw = `${events[i].raw}:${events[i].action}`;
      }
    }
    let expected: string = '650:1';
    if (deviceType === 2) {
      expected = '600:1';
    } else if (deviceType === 4 || deviceType === 8) {
      expected = '500:1';
    }
    HjSelfTest.add(report, `新按键帧：bit0（型号 ${deviceType}）`, expected, raw);
  }

  /** cmd 154 合帧：键盘段从 payload[6] 开始（源 afg: a(9,5)） */
  private static checkMergeFrames(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(6);
    const payload: Uint8Array = new Uint8Array([0, 0, 0, 0, 0, 0, 0x02, 0x00, 0x04, 0x00, 0x00]);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KING_MERGE, payload));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    HjSelfTest.add(report, '合帧(154)：键盘段偏移 payload[6]', `${K.KMC_LIFT_SHIFT}:1;${K.KMC_A}:1;`,
      HjSelfTest.keySummary(events));
  }

  /** cmd 254 HY 按键：源实现直接透传 210+bit，不做归一化 */
  private static checkHyKey(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(5);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_KEY,
      new Uint8Array([0x01, 0x00, 0x00, 0x00])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    HjSelfTest.add(report, 'HY 按键帧：bit0 → 210（透传）', '210:1;', HjSelfTest.keySummary(events));
  }

  /** cmd 189 触摸板相对：payload[1]=x、payload[2]=-y */
  private static checkPadRelative(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.PAD_RELATIVE,
      new Uint8Array([0xAA, 0x05, 0x03])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    let move: string = '';
    for (let i = 0; i < events.length; i++) {
      if (events[i].kind === HjEventKind.MOUSE_MOVE) {
        move = `${events[i].x},${events[i].y}`;
      }
    }
    HjSelfTest.add(report, '触摸板相对帧 (x=5, y=-3)', '5,-3', move);
  }

  /** cmd 220 硬件信息包：版本 / IC */
  private static checkHardwareInfo(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HW_INFO,
      new Uint8Array([0, 1, 7])))[0]);
    HjSelfTest.add(report, '固件版本 1.7', '1.7', parser.info.firmwareText());
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HW_INFO,
      new Uint8Array([2, 10])))[0]);
    HjSelfTest.add(report, 'IC 型号', '10', `${parser.info.ic}`);
  }

  /** cmd 218 序列号：16 字节 ASCII */
  private static checkSerial(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const serial: string = 'HJ1234567890ABCD';
    const payload: Uint8Array = new Uint8Array(16);
    for (let i = 0; i < serial.length; i++) {
      payload[i] = serial.charCodeAt(i);
    }
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.SERIAL, payload))[0]);
    HjSelfTest.add(report, '序列号解析', serial, parser.info.serial);
  }

  /** 电量：0x2A19 单字节 */
  private static checkBattery(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    parser.parseBattery(new Uint8Array([87]));
    HjSelfTest.add(report, '电量解析（0x2A19）', '87', `${parser.info.battery}`);
  }

  /** cmd 173 连接参数：跳过 1 字节后 interval/latency/timeout（源 afn） */
  private static checkConnParamV1(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const payload: Uint8Array = new Uint8Array([0x00, 0x0C, 0x00, 0x64, 0x00, 0x0F, 0x00]);
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.CONN_PARAM, payload))[0]);
    HjSelfTest.add(report, '连接参数(173)：12/100/15', '12/100/15',
      `${parser.info.connInterval}/${parser.info.connLatency}/${parser.info.connTimeout}`);
  }

  /** V2 0xFFF2：摇杆 + 8 位键位（bit i → 内部码 i+4，不归一化） */
  private static checkV2KeyMotion(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const events: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([20, 0xF6, 0x02]), true);
    let joy: string = '';
    let key: string = '';
    for (let i = 0; i < events.length; i++) {
      const ev: HjInputEvent = events[i];
      if (ev.kind === HjEventKind.JOYSTICK) {
        joy = `${ev.x},${ev.y}`;
      } else if (ev.kind === HjEventKind.KEY) {
        key = `${ev.code}:${ev.action}`;
      }
    }
    HjSelfTest.add(report, 'V2 摇杆 (20,-10)', '20,-10', joy);
    HjSelfTest.add(report, 'V2 键位 bit1 → B 键', `${K.KEY_B}:1`, key);
  }

  /** V2 0xFFF9 连接参数：interval[0..1] / latency[4..5] / timeout[6..7]（源 aga） */
  private static checkV2ConnParam(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(6);
    parser.parseV2ConnParam(new Uint8Array([12, 0, 0xAA, 0xBB, 3, 0, 100, 0]));
    HjSelfTest.add(report, 'V2 连接参数(FFF9)：12/3/100', '12/3/100',
      `${parser.info.connInterval}/${parser.info.connLatency}/${parser.info.connTimeout}`);
  }

  /** CMD 151 键位槽回读 + CMD 152 写入的编码/解码闭环 */
  private static checkCjzcKeymap(report: SelfTestReport): void {
    // 回读解析：payload[1]=槽位，随后 7 对 (page, code)
    const slot: number = 1;
    const pairs: Array<number> = [0, 1, 0, 4, 1, 1, 2, 128, 4, 1, 5, 1, 0, 2];
    const payload: Uint8Array = new Uint8Array(2 + pairs.length);
    payload[0] = 0;
    payload[1] = slot;
    for (let i = 0; i < pairs.length; i++) {
      payload[2 + i] = pairs[i];
    }
    const parser: HjProtocolParser = HjSelfTest.parser(6);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.CJZC_GET, payload));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    let cjzcSlot: number = -1;
    let keys: Array<number> = [];
    for (let i = 0; i < events.length; i++) {
      if (events[i].kind === HjEventKind.CJZC) {
        cjzcSlot = events[i].x;
        keys = events[i].keyList;
      }
    }
    HjSelfTest.add(report, '键位槽回包：槽位号', '1', `${cjzcSlot}`);
    HjSelfTest.add(report, '键位槽回包：7 个键（King 表）', '78,80,95,119,25,28,79', keys.join(','));

    // 写入闭环：cjzcWrite 生成 payload（CMD 152）→ 用同样的 payload 构造读帧（CMD 151）→ 解析回同样 7 键
    // （注意：写入帧的 CMD 是 152，解析器只认 151，所以不能直接解析写入帧）
    const wf: Uint8Array = HjFrameBuilder.cjzcWrite(slot, keys, true);
    const wframes: Array<HjFrame> = HjSelfTest.framesOf(wf);
    const writePayload: Uint8Array = wframes[0].payload;
    const readFrame: Uint8Array = HjFrameBuilder.build(HjCmd.CJZC_GET, writePayload);
    const rframes: Array<HjFrame> = HjSelfTest.framesOf(readFrame);
    const wevents: Array<HjInputEvent> = HjSelfTest.parser(6).parseFrame(rframes[0]);
    let back: Array<number> = [];
    for (let i = 0; i < wevents.length; i++) {
      if (wevents[i].kind === HjEventKind.CJZC) {
        back = wevents[i].keyList;
      }
    }
    HjSelfTest.add(report, '键位槽写入→回读闭环', '78,80,95,119,25,28,79', back.join(','));
    HjSelfTest.add(report, '键位槽写入帧长度', '20', `${wf.length}`);
  }

  /** Tmax V2 0xFFF2：16 位键位在 payload[4..5]（大端），bit i → 归一化(508+i) */
  private static checkTmaxKeyMotion(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(4);
    const events: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([10, 0xF6, 0x20, 0xF0, 0x00, 0x01]), true);
    let key: string = '';
    let padAction: number = -1;
    for (let i = 0; i < events.length; i++) {
      const ev: HjInputEvent = events[i];
      if (ev.kind === HjEventKind.KEY) {
        key = `${ev.code}:${ev.action}`;
      } else if (ev.kind === HjEventKind.PAD_ACTION) {
        padAction = ev.action;
      }
    }
    // 508 → i.a(508) = 14 = KEY_START
    HjSelfTest.add(report, 'Tmax 0xFFF2：bit0 → 键 508→START', `${K.KEY_START}:1`, key);
    HjSelfTest.add(report, 'Tmax 0xFFF2：触摸板按下', '1', `${padAction}`);
  }
}
