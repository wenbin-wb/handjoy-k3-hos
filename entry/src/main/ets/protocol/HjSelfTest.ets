/**
 * 协议自检：用「构造帧 → 解析」的方式验证帧格式、校验和与各命令解析是否符合逆向结论。
 * 断言值均按 Java 反编译源码手算并注明行号（re/android/jadx/sources），禁止照当前实现回填。覆盖：
 *  - 0x67 帧/校验和；
 *  - 215 键盘帧（afi）、214 鼠标（afq）、154/155 合帧（afj + afl/afi）、129 新按键（afl，含 deviceType=4 掩码）；
 *  - 130 双摇杆+死区+去重+motionId、252 HY 摇杆、V2 0xFFF2 摇杆；
 *  - 218 序列号十六进制、220 子帧 0/2/4（checksumA/B 复核、firmwareGit）、173/174 连接参数；
 *  - 251/254 HY 触摸基准与归零、189/191 触摸板；
 *  - 151/152 CJCZ 键位槽与 page 6 合成键回退、152 写入回包、224 序列号设置回包；
 *  - V2 0xFFF3/0xFFF5/0xFFF9/0xFFFC、Tmax 0xFFF2；
 *  - BLE 扫描/错误码/型号名匹配。
 */
import { ble } from '@kit.ConnectivityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HjCmd, HjDeviceName } from '../common/HjConst';
import { HjBleCentral, HjBleError } from '../ble/HjBleCentral';
import { HjCjzcCode, HjKeyCode, K } from './HjKeyEvent';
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
    HjSelfTest.checkKeyboardFrameEdges(report);
    HjSelfTest.checkMouse(report);
    HjSelfTest.checkWheelUnsigned(report);
    HjSelfTest.checkNewKey(report, deviceType);
    HjSelfTest.checkMergeFrames(report);
    HjSelfTest.checkJoystick(report);
    HjSelfTest.checkHyKey(report);
    HjSelfTest.checkHyPad(report);
    HjSelfTest.checkPadRelative(report);
    HjSelfTest.checkHardwareInfo(report);
    HjSelfTest.checkSerial(report);
    HjSelfTest.checkBattery(report);
    HjSelfTest.checkConnParamV1(report);
    HjSelfTest.checkCjzcKeymap(report);
    HjSelfTest.checkCjzcPageSix(report);
    HjSelfTest.checkUnhandledReplies(report);
    HjSelfTest.checkV2KeyMotion(report);
    HjSelfTest.checkV2ConnParam(report);
    HjSelfTest.checkTmaxKeyMotion(report);
    HjSelfTest.checkV2Data(report);
    HjSelfTest.checkV2FirmwareAndSerial(report);
    HjSelfTest.checkBleScanParams(report);
    HjSelfTest.checkBleErrorCodes(report);
    HjSelfTest.checkDeviceNameMatch(report);
    return report;
  }

  /** 全部事件的一行摘要（校验事件顺序与字段；PAD_ABS 用 3 位小数，避免浮点尾差） */
  private static eventSummary(events: Array<HjInputEvent>): string {
    let s: string = '';
    for (let i = 0; i < events.length; i++) {
      const ev: HjInputEvent = events[i];
      if (s.length > 0) {
        s += '|';
      }
      if (ev.kind === HjEventKind.KEY) {
        s += `KEY:${ev.code}:${ev.action}`;
      } else if (ev.kind === HjEventKind.MOUSE_MOVE) {
        s += `MOVE:${ev.x},${ev.y}`;
      } else if (ev.kind === HjEventKind.MOUSE_WHEEL) {
        s += `WHEEL:${ev.wheel}`;
      } else if (ev.kind === HjEventKind.JOYSTICK) {
        s += `JOY:${ev.motionId}:${ev.x},${ev.y}`;
      } else if (ev.kind === HjEventKind.PAD_ABS) {
        s += `PAD:${ev.x.toFixed(3)},${ev.y.toFixed(3)}`;
      } else if (ev.kind === HjEventKind.PAD_ACTION) {
        s += `PADACT:${ev.action}`;
      } else if (ev.kind === HjEventKind.CJZC) {
        s += `CJZC:${ev.x}:${ev.keyList.join(',')}`;
      } else if (ev.kind === HjEventKind.CJZC_SET_ACK) {
        s += `CJZCACK:${ev.x}`;
      } else if (ev.kind === HjEventKind.DEVICE_NOTE) {
        s += `NOTE:${ev.desc}`;
      }
    }
    return s;
  }

  /**
   * 帧构造：0x67 | len | cmd | payload | sum（源 packet/v1/a.java:12-34）。
   * 期望值：payload=[0,1,7]，len=7；cmd=220=0xDC；校验和 = (0x67+0x07+0xDC+0x00+0x01+0x07)&0xFF = 0x52。
   */
  private static checkFraming(report: SelfTestReport): void {
    const frame: Uint8Array = HjFrameBuilder.build(HjCmd.HW_INFO, new Uint8Array([0, 1, 7]));
    HjSelfTest.add(report, '帧头/长度/命令', '67 07 DC 00 01 07 52', HjFrameBuilder.toHex(frame));
    let sum: number = 0;
    for (let i = 0; i < frame.length - 1; i++) {
      sum = (sum + frame[i]) & 0xFF;
    }
    HjSelfTest.add(report, '校验和（前序字节累加低 8 位）', '52', (sum & 0xFF).toString(16));
  }

  /** 校验和错误必须被丢弃（源 packet/v1/d.java:95-99） */
  private static checkChecksum(report: SelfTestReport): void {
    const frame: Uint8Array = HjFrameBuilder.build(HjCmd.HW_INFO, new Uint8Array([0, 1, 7]));
    frame[frame.length - 1] = (frame[frame.length - 1] + 1) & 0xFF;
    const frames: Array<HjFrame> = HjSelfTest.framesOf(frame);
    HjSelfTest.add(report, '错误校验帧被丢弃', '0', `${frames.length}`);
  }

  /**
   * cmd 215 键盘帧（源 z1/afi.java:26-70）：
   * payload[0]=修饰键位图（bit1 → raw 291 → i.a(291)=119），payload[2..7]=HID usage（usage 4 → raw 304 → i.a(304)=107）。
   */
  private static checkKeyboard(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x02, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    HjSelfTest.add(report, '键盘帧：Shift+A（291→119、304→107）', `${K.KMC_LIFT_SHIFT}:1;${K.KMC_A}:1;`,
      HjSelfTest.keySummary(events));
  }

  /**
   * 源 z1/afi.java 的两处边界：
   *  - afi.java:47-52：usage 槽位出现 1 → 整帧忽略（不按下、不抬起，this.b 也不更新）；
   *  - afi.java:40-69：payload[1] != 0 → 键处理整帧跳过（this.b 不更新），但修饰键差量已处理。
   * 预期：先按 usage 4（raw 304 → 107）；带 1 的帧（4,1,5）无事件且状态不变；下一帧 0 只抬 4 → 107:0；
   *       若按旧实现「过滤 1 继续处理」，带 1 的帧会按下 5（raw 305 → i.a(305)=124）并更新状态。
   */
  private static checkKeyboardFrameEdges(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(6);
    const press: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x00, 0x00, 0x04, 0, 0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '键盘帧：usage=4 → A 按下（raw 304→107）', '107:1;', HjSelfTest.keySummary(press));
    const ignored: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x00, 0x00, 0x04, 0x01, 0x05, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '键盘帧：usage 槽位出现 1 → 整帧忽略（不按 5、不抬 4）', '',
      HjSelfTest.keySummary(ignored));
    const release: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x00, 0x00, 0, 0, 0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '键盘帧：忽略帧后上一帧状态仍保留（下一帧抬 4）', '107:0;',
      HjSelfTest.keySummary(release));

    const parser2: HjProtocolParser = HjSelfTest.parser(6);
    parser2.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x00, 0x00, 0x04, 0, 0, 0, 0, 0])))[0]);
    const reserved: Array<HjInputEvent> = parser2.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x00, 0x01, 0, 0, 0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '键盘帧：payload[1]!=0 → 键处理整帧跳过', '', HjSelfTest.keySummary(reserved));
    const release2: Array<HjInputEvent> = parser2.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x00, 0x00, 0, 0, 0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '键盘帧：payload[1]!=0 不改 usage 状态（下一帧仍抬 4）', '107:0;',
      HjSelfTest.keySummary(release2));

    // afi.java:53-56：对 byte usage 直接 +300（Java 先符号扩展）。0x9C = -100 → raw 200 → i.a(200)=50；
    // 旧实现按无符号（0x9C+300=456）→ normalize=-999，会漏报/误报（独立验收低-1）。
    const parser3: HjProtocolParser = HjSelfTest.parser(6);
    const signExt: Array<HjInputEvent> = parser3.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KEYBOARD,
      new Uint8Array([0x00, 0x00, 0x9C, 0, 0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '键盘帧：usage=0x9C（byte -100 → raw 200 → 50）', '50:1;',
      HjSelfTest.keySummary(signExt));
  }

  /**
   * cmd 214 生效实现是 afq（packet/v1/d.java 注册表里 afq 后注册，同键 214 覆盖 afj）。
   * 源 z1/afq.java:19-40：
   *  - 按键只取 3 位：bit0..2 → i.a(106..108) = 25/26/27；
   *  - dx=LE(p1,p2)、dy=LE(p3,p4) 为 int16 小端，**无条件**上报（含 0,0）；
   *  - 滚轮 = -(无符号字节 p5)：0x01 → -1。
   * 合帧（154/155）与 V2 0xFFF3 的鼠标段走 afj（见 checkMergeFrames / checkV2Data）。
   * 夹具 payload=[0x01,0x0A,0x00,0xF6,0xFF,0x01]：dx=10、dy=0xFFF6=-10、滚轮 -1。
   */
  private static checkMouse(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.MOUSE,
      new Uint8Array([0x01, 0x0A, 0x00, 0xF6, 0xFF, 0x01])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    HjSelfTest.add(report, '鼠标帧(214,afq)：左键+位移(10,-10)+滚轮 -1',
      'KEY:25:1|MOVE:10,-10|WHEEL:-1', HjSelfTest.eventSummary(events));

    // afq 只循环 3 位：bit7（0x80）不产生键事件；且 dVar.b(g,g2) 无条件调用 → (0,0) 也上报位移
    const parser2: HjProtocolParser = HjSelfTest.parser(3);
    const events2: Array<HjInputEvent> = parser2.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.MOUSE,
      new Uint8Array([0x80, 0x00, 0x00, 0x00, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, '鼠标帧(214,afq)：bit7 忽略 + (0,0) 仍上报位移', 'MOVE:0,0',
      HjSelfTest.eventSummary(events2));

    // 同一鼠标字节 0x80 走 155 的 afj：bit7 → i.a(113)=38；滚轮 0x01（有符号）→ -1
    const parser3: HjProtocolParser = HjSelfTest.parser(3);
    const events3: Array<HjInputEvent> = parser3.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KMAX_MERGE,
      new Uint8Array([0x80, 0x0A, 0x00, 0xF6, 0xFF, 0x01, 0, 0, 0, 0, 0, 0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '合帧(155,afj)：bit7→38，位移/滚轮同 214',
      'KEY:38:1|MOVE:10,-10|WHEEL:-1', HjSelfTest.eventSummary(events3));
  }

  /** 214 滚轮以无符号字节取负：0xFF → -255（源 afq.java:36-39 的 aejVar.b() 返回 0..255） */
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
    HjSelfTest.add(report, '滚轮 0xFF → -255（afq 无符号语义）', '-255', wheel);
  }

  /**
   * cmd 129 新按键帧（源 z1/afl.java:28-58）：
   *  位图 = p[2] | p[3]<<24 | p[0]<<16 | p[1]<<8；
   *  deviceType==4 时先 & 0xFFFF00（afl.java:41-43），再与上一帧异或；
   *  bit i 的 raw：type 2 → 600+i，type 4/8 → 500+i，其余 → 650+i，随后 i.a 归一化（-999 跳过）。
   *  手算：i.a(600)=14（START）、i.a(650)=110（F）、i.a(500)=-999（跳过）、i.a(508)=14、i.a(667)=79。
   */
  private static checkNewKey(report: SelfTestReport, deviceType: number): void {
    const parser: HjProtocolParser = HjSelfTest.parser(deviceType);
    const frames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_KEY,
      new Uint8Array([0x00, 0x00, 0x01, 0x00])));
    const events: Array<HjInputEvent> = parser.parseFrame(frames[0]);
    let expected: string = '110:1;';
    if (deviceType === 2) {
      expected = '14:1;';
    } else if (deviceType === 4 || deviceType === 8) {
      expected = '';
    }
    HjSelfTest.add(report, `新按键帧：bit0（型号 ${deviceType}）`, expected, HjSelfTest.keySummary(events));

    // 型号 4 掩码：payload [0,1,1,0] → bits=0x101 → &0xFFFF00 后只剩 bit8 → raw 508 → 14
    const p4: HjProtocolParser = HjSelfTest.parser(4);
    const e4: Array<HjInputEvent> = p4.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_KEY,
      new Uint8Array([0x00, 0x01, 0x01, 0x00])))[0]);
    HjSelfTest.add(report, '新按键帧：型号4 &0xFFFF00 只留 bit8（508→START）', '14:1;', HjSelfTest.keySummary(e4));
    const e4up: Array<HjInputEvent> = p4.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_KEY,
      new Uint8Array([0x00, 0x00, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, '新按键帧：型号4 bit8 抬起（掩码后状态）', '14:0;', HjSelfTest.keySummary(e4up));

    // 型号 6：payload [0x02,0,0,0] → p0<<16 = 0x20000 → bit17 → raw 667 → 79
    const p6: HjProtocolParser = HjSelfTest.parser(6);
    const e6: Array<HjInputEvent> = p6.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_KEY,
      new Uint8Array([0x02, 0x00, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, '新按键帧：型号6 bit17 → 667→79', '79:1;', HjSelfTest.keySummary(e6));

    // 型号 8：bit0→raw 500→i.a=-999 跳过；bit8→raw 508→14
    const p8: HjProtocolParser = HjSelfTest.parser(8);
    const e8: Array<HjInputEvent> = p8.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_KEY,
      new Uint8Array([0x00, 0x01, 0x01, 0x00])))[0]);
    HjSelfTest.add(report, '新按键帧：型号8（bit0 跳过，bit8 → 508→14）', '14:1;', HjSelfTest.keySummary(e8));
  }

  /**
   * 合帧（源 z1/afg.java、z1/afh.java、z1/afj.java）：
   *  - 154（King1）：鼠标 payload[0..5] 走 afj；键盘段 a(9,5)=payload[6..10] 送 afl，取前 4 字节 payload[6..9] 做混排位图；
   *  - 155（Kmax）：鼠标同样走 afj；键盘段 a(9,9)=payload[6..14] 送 afi（实际取 payload[6..13]）；
   *  - afj：8 位按键 bit0..7 → i.a(106..113) = 25,26,27,34,35,36,37,38；位移仅非 0 上报；滚轮 = -(有符号字节)（0xFF→+1）。
   */
  private static checkMergeFrames(report: SelfTestReport): void {
    // 154 键盘段：payload[6..10]=[0x02,0x00,0x04,0x00,0x00] → bits = p8 | p9<<24 | p6<<16 | p7<<8 = 0x00020004
    // → bit2/bit17；型号 6 → raw 652/667 → i.a(652)=124（B）、i.a(667)=79（1），bit 升序 → 124:1;79:1;
    const parser: HjProtocolParser = HjSelfTest.parser(6);
    const payload: Uint8Array = new Uint8Array([0, 0, 0, 0, 0, 0, 0x02, 0x00, 0x04, 0x00, 0x00]);
    const events: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KING_MERGE, payload))[0]);
    HjSelfTest.add(report, '合帧(154,King)：键盘段为 afl 混排位图（bit2/bit17 → 124/79）',
      '124:1;79:1;', HjSelfTest.keySummary(events));

    // 155 键盘段：payload[6..13]=[0x02,0x00,0x04,0,...] → afi：mod bit1 → 119，usage 4 → 107；payload[14]=0xEE 不参与
    const p155: HjProtocolParser = HjSelfTest.parser(3);
    const payload155: Uint8Array = new Uint8Array([0, 0, 0, 0, 0, 0, 0x02, 0x00, 0x04, 0, 0, 0, 0, 0, 0xEE]);
    const e155: Array<HjInputEvent> = p155.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KMAX_MERGE, payload155))[0]);
    HjSelfTest.add(report, '合帧(155,Kmax)：键盘段仍为 afi 键盘帧（Shift+A）', '119:1;107:1;',
      HjSelfTest.keySummary(e155));

    // 154 鼠标段 afj：bit3 → raw 109 → i.a(109)=34；滚轮 0xFF（有符号 -1）→ +1；dx=dy=0 不上报
    const pM1: HjProtocolParser = HjSelfTest.parser(6);
    const eM1: Array<HjInputEvent> = pM1.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KING_MERGE,
      new Uint8Array([0x08, 0, 0, 0, 0, 0xFF, 0, 0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '合帧(154)鼠标：afj bit3→34、0xFF→滚轮+1、零位移不发',
      'KEY:34:1|WHEEL:1', HjSelfTest.eventSummary(eM1));

    // 155 鼠标段 afj：bit7 → raw 113 → 38
    const pM2: HjProtocolParser = HjSelfTest.parser(3);
    const eM2: Array<HjInputEvent> = pM2.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KMAX_MERGE,
      new Uint8Array([0x80, 0, 0, 0, 0, 0xFF, 0, 0, 0, 0, 0, 0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '合帧(155)鼠标：afj bit7→38、0xFF→滚轮+1', 'KEY:38:1|WHEEL:1',
      HjSelfTest.eventSummary(eM2));

    // 154 的 afl 差量状态必须独立于 129（两个 afl 实例）：同一 bit0 先 129 按下、再 154 按下，各自都要上报
    const pInd: HjProtocolParser = HjSelfTest.parser(6);
    const s129down: Array<HjInputEvent> = pInd.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_KEY,
      new Uint8Array([0, 0, 1, 0])))[0]);
    const s154down: Array<HjInputEvent> = pInd.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KING_MERGE,
      new Uint8Array([0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0])))[0]);
    const s154up: Array<HjInputEvent> = pInd.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.KING_MERGE,
      new Uint8Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])))[0]);
    const s129up: Array<HjInputEvent> = pInd.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_KEY,
      new Uint8Array([0, 0, 0, 0])))[0]);
    HjSelfTest.add(report, '129/154 位图差量状态互不影响（各报按下/抬起）',
      '110:1;|110:1;|110:0;|110:0;',
      `${HjSelfTest.keySummary(s129down)}|${HjSelfTest.keySummary(s154down)}|${HjSelfTest.keySummary(s154up)}|${HjSelfTest.keySummary(s129up)}`);
  }

  /**
   * 摇杆（源 z1/afk.java + hjdevice/d.java:651-666、689-700）：
   *  - 130：4×int16 小端，右 y 取负；d.a(int,int,int,int) 先做死区（|x|>=20 || |y|>=20 才保留，否则两轴都归 0），
   *    左右各发一路 MotionEventArgs（motionId 1=左 2=右），各自与上一帧 (J,K)/(L,M) 比较、不变不发；
   *  - 252 HY：u16-512，|d|<25→0，÷4 截断，再走同一个 d.a（motionId=1）。
   * 手算夹具：
   *  - [64 00 CE FF 1E 00 28 00] = 左(100,-50)、右(30,40)→右 y 取负 (30,-40)；
   *  - 同值重复 → 无事件；
   *  - [0A 00 0A 00 00 00 00 00] = 左(10,10) 死区 (0,0)、右(0,0) → 与上一帧不同 → 左右各发 (0,0)；
   *  - [13 00 13 00 ED FF 13 00] = 左(19,19)、右(-19,19) 均在死区 → (0,0)，与上一帧相同 → 无事件；
   *  - [14 00 00 00 00 00 E2 FF] = 左(20,0) 保留、右原值(0,-30)→取负 (0,30) 保留。
   */
  private static checkJoystick(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(6);
    const f1: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_JOYSTICK,
      new Uint8Array([0x64, 0x00, 0xCE, 0xFF, 0x1E, 0x00, 0x28, 0x00])))[0]);
    HjSelfTest.add(report, '新摇杆(130)：左(100,-50)+右(30,-40) 左右各一路事件',
      'JOY:1:100,-50|JOY:2:30,-40', HjSelfTest.eventSummary(f1));
    const f2: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_JOYSTICK,
      new Uint8Array([0x64, 0x00, 0xCE, 0xFF, 0x1E, 0x00, 0x28, 0x00])))[0]);
    HjSelfTest.add(report, '新摇杆(130)：同值重复帧不上报（J/K、L/M 去重）', '',
      HjSelfTest.eventSummary(f2));
    const f3: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_JOYSTICK,
      new Uint8Array([0x0A, 0x00, 0x0A, 0x00, 0x00, 0x00, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, '新摇杆(130)：左(10,10)+右(0,0) → 死区归 0 并上报', 'JOY:1:0,0|JOY:2:0,0',
      HjSelfTest.eventSummary(f3));
    const f4: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_JOYSTICK,
      new Uint8Array([0x13, 0x00, 0x13, 0x00, 0xED, 0xFF, 0x13, 0x00])))[0]);
    HjSelfTest.add(report, '新摇杆(130)：左(19,19)+右(-19,19) 死区内且无变化 → 不上报', '',
      HjSelfTest.eventSummary(f4));
    const f5: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.NEW_JOYSTICK,
      new Uint8Array([0x14, 0x00, 0x00, 0x00, 0x00, 0x00, 0xE2, 0xFF])))[0]);
    HjSelfTest.add(report, '新摇杆(130)：|x|>=20 保留；右 y 取负后再判死区', 'JOY:1:20,0|JOY:2:0,30',
      HjSelfTest.eventSummary(f5));

    // 252 HY 摇杆（源 afd.java:21-32）：[90 03 70 00] → raw(912,112) → (100,-100)；[30 02 34 02] → (12,13) → 死区 (0,0)
    const p252: HjProtocolParser = HjSelfTest.parser(5);
    const h1: Array<HjInputEvent> = p252.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_JOYSTICK,
      new Uint8Array([0x90, 0x03, 0x70, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 摇杆(252)：raw(912,112)→(100,-100)，motionId=1', 'JOY:1:100,-100',
      HjSelfTest.eventSummary(h1));
    const h2: Array<HjInputEvent> = p252.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_JOYSTICK,
      new Uint8Array([0x30, 0x02, 0x34, 0x02])))[0]);
    HjSelfTest.add(report, 'HY 摇杆(252)：经 d.a 死区 (12,13)→(0,0)', 'JOY:1:0,0', HjSelfTest.eventSummary(h2));
  }

  /**
   * cmd 254 HY 按键帧（源 z1/afc.java:20-45）：
   *  - 32 位小端位图，bit i → 键 210+i（原值透传，不归一化）；
   *  - code>213（bit>3）且按下 → 把 251 的触摸基准刷新为当前坐标；code>213 任何变化都在键事件后补发 (0,0)；
   *  - 帧尾把 e() 更新为最新位图。
   * 夹具：bit0 → 210（raw 210 ≤213 不补 (0,0)）；再 bit1 → 抬 210、按 211；再 bit4 → 抬 211、按 214 + PAD(0,0)；再 0 → 抬 214 + PAD(0,0)。
   */
  private static checkHyKey(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(5);
    const events: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_KEY,
      new Uint8Array([0x01, 0x00, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 按键帧：bit0 → 210（透传）', '210:1;', HjSelfTest.keySummary(events));
    const bits01: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_KEY,
      new Uint8Array([0x02, 0x00, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 按键帧：bit1 → 抬 210、按 211', '210:0;211:1;', HjSelfTest.keySummary(bits01));
    const bits4: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_KEY,
      new Uint8Array([0x10, 0x00, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 按键帧：code>213 按下 → 键事件 + 触摸归零 (0,0)',
      'KEY:211:0|KEY:214:1|PAD:0.000,0.000', HjSelfTest.eventSummary(bits4));
    const bits0: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_KEY,
      new Uint8Array([0x00, 0x00, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 按键帧：code>213 抬起 → 键事件 + 触摸归零 (0,0)',
      'KEY:214:0|PAD:0.000,0.000', HjSelfTest.eventSummary(bits0));
  }

  /**
   * cmd 251 HY 触摸屏（源 z1/aff.java:25-41 + z1/afc.java:33-44 + packet.v1.b 状态）：
   *  - 坐标：x = (p3&0xF0)<<4 | p1，y = (p3&0x0F)<<8 | p2；
   *  - 每次只更新「当前坐标」a/b；位移 = 当前 - 基准 c/d；基准只在 254 中 code>213 按下时设为当前坐标；
   *  - 仅当 HY 按键位图 e()!=0 才上报：x = lerp(dy, -1..1, -100..100)，y = -lerp(dx, ...)；同坐标重复帧仍按基准输出；
   *  - 抬起后（e()=0）不再上报；再次按下时基准刷新到当时的当前坐标。
   * 夹具序列（手算）：
   *  1) 251 (100,200) [00 64 C8 00 00]：无键 → 不上报；
   *  2) 254 按 bit4：基准=(100,200)，键 214 按下 + PAD(0,0)；
   *  3) 251 (150,170) [00 96 AA 00 00]：dx=50,dy=-30 → x=lerp(-30)=-0.3，y=-lerp(50)=-0.5；
   *  4) 同坐标重复：仍 (-0.3,-0.5)（不是 0,0）；
   *  5) 251 (200,200) [00 C8 C8 00 00]：dx=100,dy=0 → (0,-1)；
   *  6) 254 抬 bit4；7) 251 (300,300) [00 2C 2C 11 00]：无键 → 不上报；
   *  8) 254 再按 bit4：基准=(300,300)；9) 251 (350,300) [00 5E 2C 11 00]：dx=50,dy=0 → (0,-0.5)。
   */
  private static checkHyPad(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(5);
    const idle: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_PAD,
      new Uint8Array([0x00, 0x64, 0xC8, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 触摸(251)：无 HY 按键位图时不上报', '', HjSelfTest.eventSummary(idle));
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_KEY, new Uint8Array([0x10, 0, 0, 0])))[0]);
    const move: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_PAD,
      new Uint8Array([0x00, 0x96, 0xAA, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 触摸(251)：相对基准 dx=50,dy=-30 → (-0.300,-0.500)', 'PAD:-0.300,-0.500',
      HjSelfTest.eventSummary(move));
    const same: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_PAD,
      new Uint8Array([0x00, 0x96, 0xAA, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 触摸(251)：同坐标重复帧仍相对基准输出 (-0.300,-0.500)', 'PAD:-0.300,-0.500',
      HjSelfTest.eventSummary(same));
    const edge: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_PAD,
      new Uint8Array([0x00, 0xC8, 0xC8, 0x00, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 触摸(251)：dx=100 夹到 y=-1', 'PAD:0.000,-1.000', HjSelfTest.eventSummary(edge));
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_KEY, new Uint8Array([0x00, 0, 0, 0])))[0]);
    const idle2: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_PAD,
      new Uint8Array([0x00, 0x2C, 0x2C, 0x11, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 触摸(251)：HY 键抬起后不上报', '', HjSelfTest.eventSummary(idle2));
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_KEY, new Uint8Array([0x10, 0, 0, 0])))[0]);
    const move2: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HY_PAD,
      new Uint8Array([0x00, 0x5E, 0x2C, 0x11, 0x00])))[0]);
    HjSelfTest.add(report, 'HY 触摸(251)：再次按下后基准刷新为 (300,300) → (0,-0.500)', 'PAD:0.000,-0.500',
      HjSelfTest.eventSummary(move2));
  }

  /** cmd 189 触摸板相对（源 afm.java:17-24）：跳 payload[0]，x=payload[1]，y=-payload[2]（均为 uint8） */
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

  /**
   * cmd 220 硬件信息包（源 z1/afb.java:27-61）：
   *  - 子帧 0：DeviceVersionBean(v0=payload[1], v1=payload[2])，v_git 默认 0（Issue #6：V1 firmwareGit=0）；
   *  - 子帧 2：IC=payload[1]；
   *  - 子帧 4：payload[1]=镜像（0xAA=A/0xBB=B），随后 A=BE(p2,p3) 必须等于 BE(p4,p5)、
   *    B=BE(p6,p7) 必须等于 BE(p8,p9)，不相等 → -1（afb.java:55-61 的 a(aej) 与 a(hi,lo)=hi<<8|lo）。
   * 夹具手算：
   *  - 通过：[4,AA,12,34,12,34,AB,CD,AB,CD] → A=0x1234=4660，B=0xABCD=43981；
   *  - 不通过：[4,BB,00,01,01,00,00,02,00,03] → A: 1≠256 → -1；B: 2≠3 → -1。
   */
  private static checkHardwareInfo(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HW_INFO,
      new Uint8Array([0, 1, 7])))[0]);
    HjSelfTest.add(report, '固件版本 1.7（220 子帧0）', '1.7', parser.info.firmwareText());
    HjSelfTest.add(report, '固件 git（V1 220 子帧0 默认 0）', '0', `${parser.info.firmwareGit}`);
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HW_INFO,
      new Uint8Array([2, 10])))[0]);
    HjSelfTest.add(report, 'IC 型号（220 子帧2）', '10', `${parser.info.ic}`);

    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HW_INFO,
      new Uint8Array([4, 0xAA, 0x12, 0x34, 0x12, 0x34, 0xAB, 0xCD, 0xAB, 0xCD])))[0]);
    HjSelfTest.add(report, '220 子帧4：镜像 A / checksumA 0x1234 复核通过', 'A/4660',
      `${parser.info.imageAbi}/${parser.info.checksumA}`);
    HjSelfTest.add(report, '220 子帧4：checksumB 0xABCD 复核通过', '43981', `${parser.info.checksumB}`);

    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.HW_INFO,
      new Uint8Array([4, 0xBB, 0x00, 0x01, 0x01, 0x00, 0x00, 0x02, 0x00, 0x03])))[0]);
    HjSelfTest.add(report, '220 子帧4：两份校验不相等 → -1/-1（镜像 B）', 'B/-1/-1',
      `${parser.info.imageAbi}/${parser.info.checksumA}/${parser.info.checksumB}`);
  }

  /**
   * cmd 218 序列号（源 z1/afo.java:17-22）：aejVar.a(0,16) 取 16 字节 → zq.b(bytes, false) 逐字节 `%x`、不补零。
   * 夹具 16 字节 [0A 0B 0C 0D 01 02 03 04 05 06 07 08 09 0E 0F 10] → "abcd123456789ef10"（#76 合成值，不用真机序列号）；
   * payload 不足 16 时 aej.a(0,16) 返回空数组 → zq.b 得空串，原版 setDeviceSerizeNo("")。
   */
  private static checkSerial(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const payload: Uint8Array = new Uint8Array([0x0A, 0x0B, 0x0C, 0x0D, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0E, 0x0F, 0x10]);
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.SERIAL, payload))[0]);
    HjSelfTest.add(report, '序列号(218)：zq.b(false) 逐字节 %x 不补零', 'abcd123456789ef10', parser.info.serial);
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.SERIAL, new Uint8Array([0x03, 0x01])))[0]);
    HjSelfTest.add(report, '序列号(218)：payload<16 → 空串（aej.a 返回空数组）', '', parser.info.serial);
  }

  /** 电量：0x2A19 单字节 */
  private static checkBattery(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    parser.parseBattery(new Uint8Array([87]));
    HjSelfTest.add(report, '电量解析（0x2A19）', '87', `${parser.info.battery}`);
  }

  /**
   * cmd 173（源 z1/afn.java:17-24）：d(3) 后再 d(1) 跳 payload[0]，然后 3 个 u16 小端：
   *  [00,0C,00,64,00,0F,00] → interval=12、latency=100、timeout=15。
   * cmd 174（源 z1/afr.java:17-20）：**不跳过** payload[0]：interval=LE(p0,p1)、latency=LE(p2,p3)、timeout=LE(p4,p5)；
   *  [20,00,05,00,30,00] → 32/5/48（若误用 173 的偏移会得到 1280/...）。
   */
  private static checkConnParamV1(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const payload: Uint8Array = new Uint8Array([0x00, 0x0C, 0x00, 0x64, 0x00, 0x0F, 0x00]);
    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.CONN_PARAM, payload))[0]);
    HjSelfTest.add(report, '连接参数(173)：跳 payload[0] 后 12/100/15', '12/100/15',
      `${parser.info.connInterval}/${parser.info.connLatency}/${parser.info.connTimeout}`);
    const p174: HjProtocolParser = HjSelfTest.parser(3);
    p174.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.CONN_PARAM_QUERY,
      new Uint8Array([0x20, 0x00, 0x05, 0x00, 0x30, 0x00])))[0]);
    HjSelfTest.add(report, '当前连接参数(174)：不跳首字节 32/5/48', '32/5/48',
      `${p174.info.connInterval}/${p174.info.connLatency}/${p174.info.connTimeout}`);
  }

  /**
   * CMD 151 键位槽回读 + CMD 152 写入的编码/解码闭环（源 z1/aex.java、z1/ael.java、i.java）。
   * 回读 pairs=[0,1, 0,4, 1,1, 2,128, 4,1, 5,1, 0,2]（King 表）：
   *  (0,1)→78、(0,4)→80、(1,1)→95、(2,128)→119、(4,1)→25、(5,1)→28、(0,2)→79。
   */
  private static checkCjzcKeymap(report: SelfTestReport): void {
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

    // #75⑤（源 z1/aex.java:23-28）：只有 deviceType 6（King 表）/3（Kmax 表）才产出 CJCZ 键位槽事件，
    // 其它型号（如 type 8）源实现不产生事件——不能拿 King 表兜底。
    const type8Events: Array<HjInputEvent> = HjSelfTest.parser(8).parseFrame(frames[0]);
    let type8CjzcCount: number = 0;
    for (let i = 0; i < type8Events.length; i++) {
      if (type8Events[i].kind === HjEventKind.CJZC) {
        type8CjzcCount++;
      }
    }
    HjSelfTest.add(report, '键位槽回包：type 8 不产生 CJZC 事件', '0', `${type8CjzcCount}`);
    const type3Events: Array<HjInputEvent> = HjSelfTest.parser(3).parseFrame(frames[0]);
    let type3Keys: number = -1;
    for (let i = 0; i < type3Events.length; i++) {
      if (type3Events[i].kind === HjEventKind.CJZC) {
        type3Keys = type3Events[i].keyList.length;
      }
    }
    HjSelfTest.add(report, '键位槽回包：type 3（Kmax）仍产出 7 个键', '7', `${type3Keys}`);
  }

  /**
   * #7 CJCZ page 6 合成键回退（源 i.java:502-533 反向、625-643 正向）：
   *  - 内部键 -> (page,code)：表未命中且 10000<=code<10100 → [6, code-10000]；表内命中优先（10020 → [7,0]）；
   *    越界 → [255,255]；两套表都适用。
   *  - (page,code) -> 内部键：表未命中且 page===6 → 10000+code；否则 -999。
   *  - 152 写入 → 151 回读：King 表 [10001,10007,10020,10005,78,25,10099]；
   *    Kmax 表 [10001,10007,107,131,25,10020,10099]（107→[0,4]、131→[1,1] 是 Kmax 独有编码）。
   */
  private static checkCjzcPageSix(report: SelfTestReport): void {
    HjSelfTest.add(report, 'CJCZ 合成键：10001→[6,1]（King）', '6,1', HjCjzcCode.toPageCode(10001, true).join(','));
    HjSelfTest.add(report, 'CJCZ 合成键：10007→[6,7]（Kmax）', '6,7', HjCjzcCode.toPageCode(10007, false).join(','));
    HjSelfTest.add(report, 'CJCZ 表内命中优先：10020→[7,0]', '7,0', HjCjzcCode.toPageCode(10020, true).join(','));
    HjSelfTest.add(report, 'CJCZ 越界：10100→[255,255]', '255,255', HjCjzcCode.toPageCode(10100, true).join(','));
    HjSelfTest.add(report, 'CJCZ 越界：9999→[255,255]', '255,255', HjCjzcCode.toPageCode(9999, false).join(','));
    HjSelfTest.add(report, 'CJCZ 回退：(6,1)→10001（King）', '10001', `${HjCjzcCode.fromPageCode(6, 1, true)}`);
    HjSelfTest.add(report, 'CJCZ 回退：(6,7)→10007（Kmax）', '10007', `${HjCjzcCode.fromPageCode(6, 7, false)}`);
    HjSelfTest.add(report, 'CJCZ 表内命中：(7,0)→10020（Kmax）', '10020', `${HjCjzcCode.fromPageCode(7, 0, false)}`);
    HjSelfTest.add(report, 'CJCZ 未知：(9,1)→-999', '-999', `${HjCjzcCode.fromPageCode(9, 1, true)}`);

    const keys: Array<number> = [10001, 10007, 10020, 10005, 78, 25, 10099];
    const wf: Uint8Array = HjFrameBuilder.cjzcWrite(2, keys, true);
    const wframes: Array<HjFrame> = HjSelfTest.framesOf(wf);
    const readFrames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.CJZC_GET, wframes[0].payload));
    const rev: Array<HjInputEvent> = HjSelfTest.parser(6).parseFrame(readFrames[0]);
    HjSelfTest.add(report, 'CJCZ 往返（King）：10001/10007/10020/10005/78/25/10099',
      `CJZC:2:${keys.join(',')}`, HjSelfTest.eventSummary(rev));

    const kmaxKeys: Array<number> = [10001, 10007, 107, 131, 25, 10020, 10099];
    const wfK: Uint8Array = HjFrameBuilder.cjzcWrite(3, kmaxKeys, false);
    const wfKFrames: Array<HjFrame> = HjSelfTest.framesOf(wfK);
    const readKFrames: Array<HjFrame> = HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.CJZC_GET, wfKFrames[0].payload));
    const revK: Array<HjInputEvent> = HjSelfTest.parser(3).parseFrame(readKFrames[0]);
    HjSelfTest.add(report, 'CJCZ 往返（Kmax）：10001/10007/107/131/25/10020/10099',
      `CJZC:3:${kmaxKeys.join(',')}`, HjSelfTest.eventSummary(revK));

    // #104（1.30.3.3326 新基准）：k.java:363-381 raw 415-424 → 内部 185..189,180..184
    const rawNew: Array<number> = [415, 416, 417, 418, 419, 420, 421, 422, 423, 424];
    const mapped: Array<string> = [];
    for (let i = 0; i < rawNew.length; i++) {
      mapped.push(`${HjKeyCode.normalize(rawNew[i])}`);
    }
    HjSelfTest.add(report, '#104 raw 415-424 normalize → 185..189,180..184',
      '185,186,187,188,189,180,181,182,183,184', mapped.join(','));
    // ajo.java:357-376：180-189 名称 CtrlQ..CtrlT / AltQ..AltT
    const ctrlNames: Array<string> = [];
    for (let c = 180; c <= 189; c++) {
      ctrlNames.push(HjKeyCode.nameOf(c));
    }
    HjSelfTest.add(report, '#104 180-189 名称 = CtrlQ..CtrlT + AltQ..AltT',
      'CtrlQ,CtrlW,CtrlE,CtrlR,CtrlT,AltQ,AltW,AltE,AltR,AltT', ctrlNames.join(','));
    HjSelfTest.add(report, '#104 新增常量 10009/10010 与 K 常量一致',
      '10009:10010:true:true',
      `${K.KEY_KEY_CROSS_MOUSE}:${K.KEY_GAME_HREO_CENTER}:${K.KEY_KEY_CROSS_MOUSE === 10009}:${K.KEY_GAME_HREO_CENTER === 10010}`);
    const cjNew: Array<string> = [];
    for (let usage = 115; usage <= 124; usage++) {
      cjNew.push(`${HjCjzcCode.fromPageCode(0, usage, false)}`);
    }
    HjSelfTest.add(report, '#104 CJCZ Kmax page6 code 115..124 → 185..189,180..184',
      '185,186,187,188,189,180,181,182,183,184', cjNew.join(','));
    const cjBack: Array<string> = [];
    for (let c = 180; c <= 189; c++) {
      const pc: Array<number> = HjCjzcCode.toPageCode(c, false);
      cjBack.push(`${pc.join('/')}`);
    }
    HjSelfTest.add(report, '#104 CJCZ Kmax 180-189 → page0 code 120..124,115..119',
      '0/120,0/121,0/122,0/123,0/124,0/115,0/116,0/117,0/118,0/119', cjBack.join(','));
  }

  /**
   * 未处理回包补齐（Issue #6）：
   *  - 152（源 z1/aey.java:18-23）：跳帧头 3 字节 + payload[0]，读 payload[1] 为槽位 → 原版广播 ACTION_CJZC_KEYMAP_SET_；
   *    夹具 payload=[0x00,0x02] → 槽位 2；
   *  - 224（源 z1/afp.java:18-25）：payload[0..15] 按 UTF-8 转字符串仅打日志；不更新设备序列号。
   */
  private static checkUnhandledReplies(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(6);
    const ack: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.CJZC_BACK,
      new Uint8Array([0x00, 0x02])))[0]);
    HjSelfTest.add(report, '152 键位槽写入回包：payload[1]=槽位 2', 'CJZCACK:2', HjSelfTest.eventSummary(ack));

    parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.SERIAL,
      new Uint8Array([0x0A, 0x0B, 0x0C, 0x0D, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0E, 0x0F, 0x10])))[0]);
    const text: string = 'HJ1234567890ABCD';
    const ascii: Uint8Array = new Uint8Array(16);
    for (let i = 0; i < text.length; i++) {
      ascii[i] = text.charCodeAt(i);
    }
    const note: Array<HjInputEvent> = parser.parseFrame(HjSelfTest.framesOf(HjFrameBuilder.build(HjCmd.SERIAL_SET, ascii))[0]);
    HjSelfTest.add(report, '224 序列号设置回包：UTF-8 回显文本可观测', `NOTE:设置序列号回包：${text}`,
      HjSelfTest.eventSummary(note));
    HjSelfTest.add(report, '224 不改写设备序列号（仍为 218 的十六进制）', 'abcd123456789ef10', parser.info.serial);
  }

  /**
   * V2 0xFFF2（源 z1/afy.java:31-46）：
   *  - 摇杆 = dVar.a(value[0], value[1], 0, 0) → 与 130 同一 d.a 四参（死区/去重/motionId=1）；
   *  - 键位 8 位：bit i → code i+4（不经 normalize）；deviceType=8 时 code 10→6、11→10（afy.java:12-23）。
   * 夹具：
   *  - [10,10,0] → 死区 (0,0) 与初始相同 → 无事件；
   *  - [20,F6,02] → 左 (20,-10) + bit1 → code 5（B）；
   *  - 同帧重复 → 无事件；
   *  - [10,10,02] → 摇杆回中 (0,0)，键位不变 → 只报 JOY:1:0,0；
   *  - 型号 8 [0,0,0x40] → bit6 → code 10 → 重映射 6（X）。
   */
  private static checkV2KeyMotion(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const f0: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([10, 10, 0x00]), true);
    HjSelfTest.add(report, 'V2 摇杆：死区内 (10,10) 首帧不上报', '', HjSelfTest.eventSummary(f0));
    const f1: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([20, 0xF6, 0x02]), true);
    HjSelfTest.add(report, 'V2 摇杆/键位：左 (20,-10) motionId=1 + bit1→B', 'JOY:1:20,-10|KEY:5:1',
      HjSelfTest.eventSummary(f1));
    const f2: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([20, 0xF6, 0x02]), true);
    HjSelfTest.add(report, 'V2 摇杆/键位：重复帧不上报', '', HjSelfTest.eventSummary(f2));
    const f3: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([10, 10, 0x02]), true);
    HjSelfTest.add(report, 'V2 摇杆：回中上报 (0,0)', 'JOY:1:0,0', HjSelfTest.eventSummary(f3));

    const p8: HjProtocolParser = HjSelfTest.parser(8);
    const r8: Array<HjInputEvent> = p8.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([0, 0, 0x40]), true);
    HjSelfTest.add(report, 'V2 键位：型号8 code 10→6（afy 重映射）', 'KEY:6:1', HjSelfTest.eventSummary(r8));
  }

  /** V2 0xFFF9 连接参数：interval[0..1] / latency[4..5] / timeout[6..7]（源 z1/aga.java:14-24） */
  private static checkV2ConnParam(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(6);
    parser.parseV2ConnParam(new Uint8Array([12, 0, 0xAA, 0xBB, 3, 0, 100, 0]));
    HjSelfTest.add(report, 'V2 连接参数(FFF9)：12/3/100', '12/3/100',
      `${parser.info.connInterval}/${parser.info.connLatency}/${parser.info.connTimeout}`);
  }

  /**
   * Tmax V2 0xFFF2（源 z1/afz.java:25-65）：
   *  - 摇杆 d.a 四参；触摸板 bArr[2]/bArr[3] 同为 0 表示抬起，否则按下并把 s8 值线映射：
   *    x = lerp(32, -1..1, -110..110) = -1 + 2*142/220 = 0.290909… → 0.291；
   *    y = lerp(-16, -1..1, -127..127) = -1 + 2*111/254 = -0.125984… → -0.126；
   *  - 16 位键位 value[4..5] 大端：0x0001 → bit0 → raw 508 → i.a(508)=14（START）。
   * 第二帧：摇杆 (20,0) 保留（motionId=1）；触摸板归零 → 抬起；键位归零 → bit0 抬起。
   */
  private static checkTmaxKeyMotion(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(4);
    const events: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([10, 0xF6, 0x20, 0xF0, 0x00, 0x01]), true);
    HjSelfTest.add(report, 'Tmax 0xFFF2：触摸板按下+绝对坐标+bit0→START',
      'PADACT:1|PAD:0.291,-0.126|KEY:14:1', HjSelfTest.eventSummary(events));
    const events2: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF2-0000-1000-8000-00805F9B34FB',
      new Uint8Array([0x14, 0x00, 0x00, 0x00, 0x00, 0x00]), true);
    HjSelfTest.add(report, 'Tmax 0xFFF2：摇杆 (20,0) + 触摸板抬起 + bit0 抬起',
      'JOY:1:20,0|PADACT:0|KEY:14:0', HjSelfTest.eventSummary(events2));
  }

  /**
   * V2 0xFFF3（源 z1/afw.java:18-28）：鼠标 value[0..5] 走 afj，键盘 value[6..14] 走 afi。
   * 夹具 [80 0A 00 F6 FF 01 | 02 00 04 00 00 00 00 00]：
   *  - 鼠标：bit7 → i.a(113)=38；dx=10、dy=-10；滚轮=-(0x01)=-1；
   *  - 键盘：mod 0x02 → raw 291 → 119；usage 4 → raw 304 → 107。
   * 第二帧滚轮 0xFF（有符号 -1）→ +1（与 214 的无符号 -255 不同），零位移不上报。
   */
  private static checkV2Data(report: SelfTestReport): void {
    const parser: HjProtocolParser = HjSelfTest.parser(3);
    const value: Uint8Array = new Uint8Array([0x80, 0x0A, 0x00, 0xF6, 0xFF, 0x01, 0x02, 0x00, 0x04, 0, 0, 0, 0, 0]);
    const events: Array<HjInputEvent> = parser.parseV2Characteristic('0000FFF3-0000-1000-8000-00805F9B34FB', value, false);
    HjSelfTest.add(report, 'V2 0xFFF3：afj 鼠标 + afi 键盘',
      'KEY:38:1|MOVE:10,-10|WHEEL:-1|KEY:119:1|KEY:107:1', HjSelfTest.eventSummary(events));
    const p2: HjProtocolParser = HjSelfTest.parser(3);
    const events2: Array<HjInputEvent> = p2.parseV2Characteristic('0000FFF3-0000-1000-8000-00805F9B34FB',
      new Uint8Array([0x00, 0, 0, 0, 0, 0xFF, 0, 0, 0, 0, 0, 0, 0, 0]), false);
    HjSelfTest.add(report, 'V2 0xFFF3：afj 有符号滚轮 0xFF→+1，零位移不发', 'WHEEL:1', HjSelfTest.eventSummary(events2));
  }

  /**
   * V2 固件（0xFFF5）与序列号（0xFFFC）解析（源 z1/agi.java:16-34、z1/agg.java:14-19）。
   * 夹具是 2026-12-12 真机（HJ K3）读到的 16 字节；手算：
   * - 固件：版本 = value[3].value[2] = 8.5；镜像 value[4]=0x42 → B；IC value[5]=0x11=17；
   *   value[8]=0x82、value[9]=0x03 → v_git = (0x03<<8)|0x82 = 0x0382 = 898；
   *   长度 <=9 时 agi.java:29 的 `value.length > 9` 不成立 → v_git=0；
   * - 序列号 zq.b(bytes,false)：每字节 %x（不补零）拼接，03→3、00→0、09→9。
   */
  private static checkV2FirmwareAndSerial(report: SelfTestReport): void {
    const fw: Uint8Array = new Uint8Array([0x00, 0x01, 0x05, 0x08, 0x42, 0x11, 0x00, 0x00, 0x82, 0x03,
      0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
    const p1: HjProtocolParser = HjSelfTest.parser(6);
    p1.parseV2Firmware(fw);
    HjSelfTest.add(report, 'V2 固件：版本 value[3].value[2]', '8.5', `${p1.info.firmwareMajor}.${p1.info.firmwareMinor}`);
    HjSelfTest.add(report, 'V2 固件：镜像 0x42 → B', 'B', `${p1.info.imageAbi}`);
    HjSelfTest.add(report, 'V2 固件：IC value[5]=0x11', '17', `${p1.info.ic}`);
    HjSelfTest.add(report, 'V2 固件：v_git = value[9]<<8 | value[8] = 898', '898', `${p1.info.firmwareGit}`);

    const p9: HjProtocolParser = HjSelfTest.parser(6);
    p9.parseV2Firmware(new Uint8Array([0x00, 0x01, 0x05, 0x08, 0x42, 0x11, 0x00, 0x00, 0x82]));
    HjSelfTest.add(report, 'V2 固件：长度 9 → firmwareGit=0', '8.5/B/17/0',
      `${p9.info.firmwareMajor}.${p9.info.firmwareMinor}/${p9.info.imageAbi}/${p9.info.ic}/${p9.info.firmwareGit}`);

    const sn: Uint8Array = new Uint8Array([0x0A, 0x0B, 0x0C, 0x0D, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0E, 0x0F, 0x10]);
    const p2: HjProtocolParser = HjSelfTest.parser(6);
    p2.parseV2Serial(sn);
    HjSelfTest.add(report, 'V2 序列号：逐字节 %x 拼接', 'abcd123456789ef10', `${p2.info.serial}`);

    const empty: HjProtocolParser = HjSelfTest.parser(6);
    empty.parseV2Firmware(new Uint8Array([0x00, 0x01]));
    empty.parseV2Serial(new Uint8Array(0));
    HjSelfTest.add(report, 'V2 固件短包：版本不改写（-1）、序列号为空', '-1|',
      `${empty.info.firmwareMajor}|${empty.info.serial}`);
    HjSelfTest.add(report, 'V2 固件短包：长度 <=9 → firmwareGit=0', '0', `${empty.info.firmwareGit}`);
  }

  /**
   * 型号名匹配。期望值按原版 `hjdevice/a.java:71-98` 手算：
   * 设备名与表项**两边都**去空格、转大写后做前缀匹配（`a.java:112-114`）。
   * 真机实测广播名为 "HJ K3       F82"（含 7 个空格与后缀），单边归一化会匹配失败。
   */
  private static checkDeviceNameMatch(report: SelfTestReport): void {
    HjSelfTest.add(report, '型号匹配：真机名 "HJ K3       F82" → 6', '6',
      `${HjDeviceName.matchType('HJ K3       F82')}`);
    HjSelfTest.add(report, '型号匹配：小写 "hj k3" → 6', '6', `${HjDeviceName.matchType('hj k3')}`);
    HjSelfTest.add(report, '型号匹配："HJ D3" → 3', '3', `${HjDeviceName.matchType('HJ D3')}`);
    HjSelfTest.add(report, '型号匹配："HJ D4" → 3', '3', `${HjDeviceName.matchType('HJ D4')}`);
    HjSelfTest.add(report, '型号匹配：精确 "D4" → 3 / label=D4', '3/D4',
      `${HjDeviceName.matchType('D4')}/${HjDeviceName.toModel('D4').label}`);
    HjSelfTest.add(report, '型号匹配："D400" 不误判 → -1', '-1', `${HjDeviceName.matchType('D400')}`);
    HjSelfTest.add(report, '型号匹配："STK M" → 3', '3', `${HjDeviceName.matchType('STK M')}`);
    HjSelfTest.add(report, '型号匹配：非 HandJoy 设备 → -1', '-1', `${HjDeviceName.matchType('DUDUAUTO')}`);
    HjSelfTest.add(report, '型号显示名："HJ K3       F82" → K3', 'K3',
      `${HjDeviceName.toModel('HJ K3       F82').label}`);
  }

  /**
   * 扫描参数。期望值依据 SDK `@ohos.bluetooth.ble.d.ts` 的 `startBLEScan` 说明：
   * 「filters 设为 null 表示不过滤」——即空数组不是合法的「不过滤」表示；
   * `ScanFilter.rssiThreshold` 取值范围 [-128, 127]，-127 对所有真实设备恒成立。
   */
  private static checkBleScanParams(report: SelfTestReport): void {
    const filters: Array<ble.ScanFilter> = HjBleCentral.buildScanFilters();
    HjSelfTest.add(report, 'BLE 扫描：过滤器非空（空数组真机返回 401）', '1', `${filters.length}`);
    HjSelfTest.add(report, 'BLE 扫描：rssiThreshold=-127（低于任何真实设备信号）', '-127', `${filters[0].rssiThreshold}`);
    const options: ble.ScanOptions = HjBleCentral.buildScanOptions();
    HjSelfTest.add(report, 'BLE 扫描：低延迟模式', `${ble.ScanDuty.SCAN_MODE_LOW_LATENCY}`, `${options.dutyMode}`);
  }

  /**
   * 错误码翻译。期望值依据 SDK `@ohos.bluetooth.ble.d.ts`：201 = Permission denied，
   * 401 = Invalid parameter。旧实现把 401 译成「未授予权限」，真机上掩盖了扫描失败的真实原因。
   */
  private static checkBleErrorCodes(report: SelfTestReport): void {
    const denied: string = HjBleCentral.describeBleError(HjSelfTest.bleError(HjBleError.PERMISSION_DENIED), '扫描');
    HjSelfTest.add(report, 'BLE 错误码：201 → 权限未授予', 'true',
      `${denied.includes('未授予蓝牙权限') && !denied.includes('401')}`);
    const invalid: string = HjBleCentral.describeBleError(HjSelfTest.bleError(HjBleError.INVALID_PARAMETER), '扫描');
    HjSelfTest.add(report, 'BLE 错误码：401 → 参数无效（不是权限）', 'true',
      `${invalid.includes('参数无效') && !invalid.includes('权限')}`);
  }

  /** 构造带指定 code 的 BusinessError 形状对象（仅用于 describeBleError 的分支断言） */
  private static bleError(code: number): BusinessError {
    const err: BusinessError = new Error('') as BusinessError;
    err.code = code;
    return err;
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
}
