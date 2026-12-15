/**
 * 逍遥模式编解码自检：断言值全部由「Java 源码手算」得出（`abw/acc/aca/acf/ace/acd/k/BaseBean`
 * 的逐行推导，独立算过一遍，不是从本 ArkTS 实现反推）。
 *
 * 覆盖：包头字节、记录数/总长位置、方向盘、鼠标、摇杆、acd 各 type 的完整 opcode 序列
 * （type 1/3/7/8/10/13/17/20/23）、鼠标键分支 vs 键盘分支、type20 两套 repeatSupport 输出、
 * switchKey 两种前缀、type23 宏槽位、重复点击尾、USB 尾、`keyToDevice` 抽查、
 * `devicePoint` 旋转、`rScaled` 边界，以及 `encode→decode→encode` 字节一致。
 */
import { K } from './HjKeyEvent';
import { XyConfig, XyDirection, XyKey, XyMotion, XyMouse, XyPoint } from './XiaoyaoModel';
import { XiaoyaoCodec, XyOp } from './XiaoyaoCodec';

/** 单条自检结果（契约类型） */
export class XyTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** 屏幕短边（测试固定用 1080：1920x1080） */
const SCREEN_MIN: number = 1080;

// ────────────────────────────────────────────── 构造辅助

function pt(x: number, y: number): XyPoint {
  const p: XyPoint = new XyPoint();
  p.x = x;
  p.y = y;
  return p;
}

function mkKey(type: number, keyCode: number, x: number, y: number): XyKey {
  const k: XyKey = new XyKey();
  k.type = type;
  k.keyCode = keyCode;
  k.x = x;
  k.y = y;
  return k;
}

function mkMouse(cx: number, cy: number, speed: number): XyMouse {
  const m: XyMouse = new XyMouse();
  m.centerX = cx;
  m.centerY = cy;
  m.moveSpeed = speed;
  return m;
}

function mkDir(): XyDirection {
  const d: XyDirection = new XyDirection();
  d.up = 94; // Q
  d.right = 109; // D
  d.down = 108; // S
  d.left = 107; // A
  d.centerX = 1098;
  d.centerY = 2376;
  d.r = 115;
  return d;
}

function mkMotion(motionId: number, lockRun: number): XyMotion {
  const m: XyMotion = new XyMotion();
  m.motionId = motionId;
  m.centerX = 1000;
  m.centerY = 2000;
  m.r = 100;
  m.lockRun = lockRun;
  return m;
}

/** 默认设备档（Kmax/D3 系 + 8.5.884 + Utman 策略），slot=1 / gameId=1 */
function baseCfg(): XyConfig {
  const c: XyConfig = new XyConfig();
  c.slot = 1;
  c.gameId = 1;
  return c;
}

// ────────────────────────────────────────────── 字节工具

function hex(bytes: Uint8Array): string {
  let s: string = '';
  for (let i = 0; i < bytes.length; i++) {
    if (i > 0) {
      s += ' ';
    }
    const v: number = bytes[i];
    s += (v < 16 ? '0' : '') + v.toString(16).toUpperCase();
  }
  return s;
}

function sub(bytes: Uint8Array, from: number): Uint8Array {
  const n: number = bytes.length > from ? bytes.length - from : 0;
  const out: Uint8Array = new Uint8Array(n);
  for (let i = 0; i < n; i++) {
    out[i] = bytes[from + i];
  }
  return out;
}

/** 取 [from, from+len) 的十六进制串 */
function hexRange(bytes: Uint8Array, from: number, len: number): string {
  const end: number = Math.min(bytes.length, from + len);
  const n: number = end > from ? end - from : 0;
  const out: Uint8Array = new Uint8Array(n);
  for (let i = 0; i < n; i++) {
    out[i] = bytes[from + i];
  }
  return hex(out);
}

/** 只取指令流（跳过 41 字节固定前缀） */
function streamOf(cfg: XyConfig): string {
  return hex(sub(XiaoyaoCodec.encode(cfg, SCREEN_MIN), XiaoyaoCodec.FIXED_LEN));
}

function countOf(cfg: XyConfig): number {
  return XiaoyaoCodec.encode(cfg, SCREEN_MIN)[XiaoyaoCodec.RECORD_COUNT_INDEX];
}

// ────────────────────────────────────────────── 自检主体

function check(items: Array<XyTestItem>, name: string, expected: string, actual: string): void {
  const it: XyTestItem = new XyTestItem();
  it.name = name;
  it.expected = expected;
  it.actual = actual;
  it.pass = expected === actual;
  items.push(it);
}

function checkNum(items: Array<XyTestItem>, name: string, expected: number, actual: number): void {
  check(items, name, `${expected}`, `${actual}`);
}

/**
 * 运行自检，返回逐条结果（UI 侧可直接渲染）。
 */
export function runXiaoyaoSelfTest(): Array<XyTestItem> {
  const items: Array<XyTestItem> = [];

  // 1. 包头前 6 字节：02 01 | 02 | slot | 02 | gameId（acc.java:18-22）
  const headerCfg: XyConfig = baseCfg();
  const packet: Uint8Array = XiaoyaoCodec.encode(headerCfg, SCREEN_MIN);
  check(items, '包头前导 + 槽位 + gameId', '02 01 02 01 02 01', hexRange(packet, 0, 6));

  // 2. 32 字节 "description"+21×'0'（acc.java:9,23）
  check(items, '包头 description 32 字节',
    '64 65 73 63 72 69 70 74 69 6F 6E 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30',
    hexRange(packet, 6, 32));

  // 3. 记录数 / 总长位置（abw.java:99-100）；空流 = 0 / 0，整包 41 字节
  checkNum(items, '空配置记录数=0', 0, packet[XiaoyaoCodec.RECORD_COUNT_INDEX]);
  checkNum(items, '空配置总长=0', 0,
    packet[XiaoyaoCodec.STREAM_LEN_INDEX] | (packet[XiaoyaoCodec.STREAM_LEN_INDEX + 1] << 8));
  checkNum(items, '空配置整包长度=41', 41, packet.length);

  // 4. 方向盘（aca.java:21-31）：83 | 4 个方向键 | 02 | X Y R
  const dirCfg: XyConfig = baseCfg();
  dirCfg.direction = mkDir();
  check(items, '方向盘记录', '83 1A 07 16 04 02 60 03 4A 04 59 01', streamOf(dirCfg));
  checkNum(items, '方向盘记录数=2', 2, countOf(dirCfg));

  // 5. 方向盘 + 静步（aca.java:32-37）：追加 84 k 82，记录数 3
  const dirWalkCfg: XyConfig = baseCfg();
  dirWalkCfg.direction = mkDir();
  dirWalkCfg.direction.walkOn = 1;
  dirWalkCfg.direction.walkKey = 94;
  check(items, '方向盘静步尾', '83 1A 07 16 04 02 60 03 4A 04 59 01 84 1A 82', streamOf(dirWalkCfg));
  checkNum(items, '静步记录数=3', 3, countOf(dirWalkCfg));

  // 6. 鼠标（acf.java:20-32）：81 00 01 X Y speed 81 01 03 81；moveSpeed=0 → 32
  const mouseCfg: XyConfig = baseCfg();
  mouseCfg.mouse = mkMouse(3645, 1449, 0);
  check(items, '鼠标记录（moveSpeed 0→32）', '81 00 01 FF 06 3D 0E 20 00 81 01 03 81', streamOf(mouseCfg));
  checkNum(items, '鼠标记录数=2', 2, countOf(mouseCfg));

  // 7. 摇杆（ace.java:26-30）
  const motionCfg: XyConfig = baseCfg();
  motionCfg.motions = [mkMotion(1, 0)];
  check(items, '摇杆记录 motionId=1', '82 D8 04 E8 03 2C 01', streamOf(motionCfg));
  checkNum(items, '摇杆记录数=1', 1, countOf(motionCfg));
  const motion2Cfg: XyConfig = baseCfg();
  motion2Cfg.motions = [mkMotion(2, 0)];
  check(items, '摇杆记录 motionId=2', '86 D8 04 E8 03 2C 01', streamOf(motion2Cfg));
  const motionLockCfg: XyConfig = baseCfg();
  motionLockCfg.motions = [mkMotion(1, 94)];
  check(items, '摇杆锁跑尾', '82 D8 04 E8 03 2C 01 84 1A 82', streamOf(motionLockCfg));
  checkNum(items, '锁跑记录数=2', 2, countOf(motionLockCfg));

  // 8. acd type1
  const t1m: XyConfig = baseCfg(); // 鼠标键分支（keyCode 25 → acd.b()=1）
  t1m.keys = [mkKey(XyOp.TYPE_NORMAL, 25, 1000, 2000)];
  check(items, 'type1 鼠标键分支 upmouse=0', '81 01 01 00 D8 04 E8 03', streamOf(t1m));
  const t1m1: XyConfig = baseCfg();
  t1m1.keys = [mkKey(XyOp.TYPE_NORMAL, 25, 1000, 2000)];
  t1m1.keys[0].upmouse = 1;
  check(items, 'type1 鼠标键分支 upmouse=1', '81 01 01 02 D8 04 E8 03', streamOf(t1m1));
  const t1k: XyConfig = baseCfg(); // 键盘分支（keyCode 110=F → 设备 usage 9）
  t1k.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  check(items, 'type1 键盘分支 upmouse=0', '80 09 D8 04 E8 03', streamOf(t1k));
  const t1k1: XyConfig = baseCfg();
  t1k1.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  t1k1.keys[0].upmouse = 1;
  check(items, 'type1 键盘分支 upmouse=1', '90 09 D8 04 E8 03', streamOf(t1k1));
  const t1k2: XyConfig = baseCfg();
  t1k2.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  t1k2.keys[0].upmouse = 2;
  check(items, 'type1 键盘分支 upmouse=2', 'A0 09 D8 04 E8 03', streamOf(t1k2));

  // 9. acd type7（连发）：freq 换算 = round((((10-freq)/9)*1970+30)/10)
  const t7m: XyConfig = baseCfg();
  t7m.keys = [mkKey(XyOp.TYPE_AUTO_CLICK, 25, 1000, 2000)];
  t7m.keys[0].freq = 5; // → 112 = 0x70
  check(items, 'type7 鼠标键分支 freq=5（周期112）', '81 01 01 03 70 D8 04 E8 03 84 6A 85', streamOf(t7m));
  const t7k: XyConfig = baseCfg();
  t7k.keys = [mkKey(XyOp.TYPE_AUTO_CLICK, 110, 1000, 2000)];
  t7k.keys[0].freq = 10; // → 3
  check(items, 'type7 键盘分支 freq=10（周期3）', 'C0 09 03 D8 04 E8 03 84 6A 85', streamOf(t7k));
  checkNum(items, 'type7 记录数仍为 1', 1, countOf(t7k));

  // 10. acd type8（分身多点，键盘分支用 176/177）
  const t8k: XyConfig = baseCfg();
  t8k.keys = [mkKey(XyOp.TYPE_MUTIPOINT, 110, 1000, 2000)];
  t8k.keys[0].points = [pt(1000, 2000), pt(2000, 1000)];
  check(items, 'type8 键盘分支（2 点共用 176）', 'B0 09 D8 04 E8 03 B0 09 C0 08 D0 07', streamOf(t8k));
  checkNum(items, 'type8 记录数=1', 1, countOf(t8k));
  const t8m: XyConfig = baseCfg();
  t8m.keys = [mkKey(XyOp.TYPE_MUTIPOINT, 34, 1000, 2000)]; // EX1 → acd.b()=4
  t8m.keys[0].upmouse = 1;
  t8m.keys[0].points = [pt(1000, 2000), pt(2000, 1000)];
  check(items, 'type8 鼠标键分支（记录族 81 01 04 02）', '81 01 04 02 D8 04 E8 03 81 01 04 02 C0 08 D0 07',
    streamOf(t8m));

  // 11. acd type10（一键两击）
  const t10k: XyConfig = baseCfg();
  t10k.keys = [mkKey(XyOp.TYPE_DOUBLE_POINT, 110, 1000, 2000)];
  t10k.keys[0].endX = 2000;
  t10k.keys[0].endY = 1000;
  check(items, 'type10 键盘分支（起点+终点）', 'B0 09 D8 04 E8 03 B0 09 C0 08 D0 07', streamOf(t10k));
  checkNum(items, 'type10 键盘记录数=1', 1, countOf(t10k));
  const t10m: XyConfig = baseCfg();
  t10m.keys = [mkKey(XyOp.TYPE_DOUBLE_POINT, 25, 1000, 2000)];
  t10m.keys[0].endX = 2000;
  t10m.keys[0].endY = 1000;
  check(items, 'type10 鼠标键分支', '81 01 01 02 D8 04 E8 03 81 01 01 02 C0 08 D0 07', streamOf(t10m));
  checkNum(items, 'type10 鼠标键记录数=2（原版额外 +1）', 2, countOf(t10m));

  // 12. acd type13（吃鸡视角）：85 09 83 X Y
  const t13: XyConfig = baseCfg();
  t13.keys = [mkKey(XyOp.TYPE_KEEP_MOUSE, 110, 1000, 2000)];
  check(items, 'type13 键盘分支', '85 09 83 D8 04 E8 03', streamOf(t13));

  // 13. acd type17（按下点击）
  const t17k: XyConfig = baseCfg();
  t17k.keys = [mkKey(XyOp.TYPE_CLICK, 110, 1000, 2000)];
  t17k.keys[0].upmouse = 1;
  check(items, 'type17 键盘分支 upmouse=1（177）', 'B1 09 D8 04 E8 03', streamOf(t17k));
  const t17m: XyConfig = baseCfg(); // keyCode 26 = 鼠标右键 → acd.b()=2
  t17m.keys = [mkKey(XyOp.TYPE_CLICK, 26, 1000, 2000)];
  check(items, 'type17 鼠标键分支', '81 01 02 02 D8 04 E8 03', streamOf(t17m));

  // 14. acd type20（辅助射击）：repeatSupport 两套输出 + switchKey 两种前缀
  const t20: XyConfig = baseCfg();
  t20.keys = [mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 1000, 2000)];
  t20.keys[0].freq = 4; // (10-4)*2 = 12 = 0x0C
  check(items, 'type20 支持 repeatSupport（mode3+周期）', '81 01 01 03 0C D8 04 E8 03', streamOf(t20));
  const t20n: XyConfig = baseCfg();
  t20n.device.deviceType = 8; // 非 3/6 且非 USB → supportRepeatSupport=false
  t20n.keys = [mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 1000, 2000)];
  t20n.keys[0].freq = 4;
  check(items, 'type20 不支持 repeatSupport（mode16）', '81 01 01 10 D8 04 E8 03', streamOf(t20n));
  const t20s: XyConfig = baseCfg();
  t20s.keys = [mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 1000, 2000)];
  t20s.keys[0].freq = 4;
  t20s.keys[0].switchKey = 25; // 鼠标键 → 81 01 <k> 84
  check(items, 'type20 switchKey 鼠标键前缀', '81 01 01 03 0C D8 04 E8 03 81 01 01 84', streamOf(t20s));
  const t20s2: XyConfig = baseCfg();
  t20s2.keys = [mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 1000, 2000)];
  t20s2.keys[0].freq = 4;
  t20s2.keys[0].switchKey = 110; // 键盘键 → 84 <k> 84
  check(items, 'type20 switchKey 键盘前缀', '81 01 01 03 0C D8 04 E8 03 84 09 84', streamOf(t20s2));

  // 15. acd type23（按键宏）：88 k idx
  const t23: XyConfig = baseCfg();
  t23.keys = [mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000)];
  t23.keys[0].macroId = 7;
  check(items, 'type23 宏槽位（单宏 → idx 0）', '88 09 00', streamOf(t23));

  // 16. acd type3（MOBA）：87 k M 00 X Y R
  const t3: XyConfig = baseCfg();
  t3.keys = [mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 1000, 2000)];
  t3.keys[0].mobaController = 1;
  t3.keys[0].r = 100; // → 300 = 0x012C
  check(items, 'type3 MOBA 分支 mobaController=1', '87 09 01 00 D8 04 E8 03 2C 01', streamOf(t3));
  checkNum(items, 'type3 记录数=2（原版额外 +1）', 2, countOf(t3));
  const t3b: XyConfig = baseCfg();
  t3b.keys = [mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 1000, 2000)];
  t3b.keys[0].mobaController = 2;
  t3b.keys[0].r = 100;
  check(items, 'type3 MOBA 分支 mobaController!=1 → 0', '87 09 00 00 D8 04 E8 03 2C 01', streamOf(t3b));

  // 17. 全局重复点击尾（abw.java:87-92）：repeatSwitch 0 → 171 → 设备码 106（0x6A）
  const tail: XyConfig = baseCfg();
  tail.keys = [mkKey(XyOp.TYPE_AUTO_CLICK, 110, 1000, 2000)];
  tail.keys[0].freq = 5;
  tail.repeatSwitch = 25;
  check(items, '重复点击尾 repeatSwitch=25（设备码1）', 'C0 09 70 D8 04 E8 03 84 01 85', streamOf(tail));

  // 18. USB 尾（abw.java:95-98）
  const usbCfg: XyConfig = baseCfg();
  usbCfg.device.deviceType = 259; // 3 | 256
  usbCfg.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  check(items, 'USB 设备尾 F0 00', '80 09 D8 04 E8 03 F0 00', streamOf(usbCfg));

  // 19. deviceType==4 时整段不写鼠标（abw.java:53、hjdevice/a.java:146-149）
  const noMouse: XyConfig = baseCfg();
  noMouse.device.deviceType = 4;
  noMouse.mouse = mkMouse(3645, 1449, 0);
  checkNum(items, 'deviceType=4 不写鼠标（记录数=0）', 0, countOf(noMouse));
  check(items, 'deviceType=4 指令流为空', '', streamOf(noMouse));

  // 20. keyToDevice 抽查（k.java:23-57）
  check(items, 'keyToDevice 键盘区抽查',
    '4,5,9,30,39,40,20,0', [
      XiaoyaoCodec.keyToDevice(107), // A  → 4
      XiaoyaoCodec.keyToDevice(124), // B  → 5
      XiaoyaoCodec.keyToDevice(110), // F  → 9
      XiaoyaoCodec.keyToDevice(79), // KMC_1 → 30
      XiaoyaoCodec.keyToDevice(88), // KMC_0 → 39
      XiaoyaoCodec.keyToDevice(118), // Enter → 40
      XiaoyaoCodec.keyToDevice(93), // Q → 20（设备码 320）
      XiaoyaoCodec.keyToDevice(999) // 未收录 → 0
    ].join(','));
  check(items, 'keyToDevice 修饰键/鼠标/手柄抽查',
    '224,225,226,1,2,3,0,0', [
      XiaoyaoCodec.keyToDevice(131), // LCtrl → 224
      XiaoyaoCodec.keyToDevice(119), // LShift → 225
      XiaoyaoCodec.keyToDevice(133), // LAlt → 226
      XiaoyaoCodec.keyToDevice(25), // 鼠标左键 → 1
      XiaoyaoCodec.keyToDevice(26), // 鼠标右键 → 2
      XiaoyaoCodec.keyToDevice(27), // 鼠标中键 → 3
      XiaoyaoCodec.keyToDevice(34), // HJMOUSE_EX1：k 表未收录 → 0（原版事实，勿"修正"）
      XiaoyaoCodec.keyToDevice(998) // 未收录 → 0
    ].join(','));
  checkNum(items, 'keyToDevice(171) 重复点击默认键', 106, XiaoyaoCodec.keyToDevice(171));

  // 21. isMouseKey（k.java:11-13）：27 也是 true，但 acd 分支对 27 返回 0
  check(items, 'isMouseKey 25/27/38 为 true，110/171 为 false',
    'true,true,true,false,false', [
      XiaoyaoCodec.isMouseKey(25), XiaoyaoCodec.isMouseKey(27),
      XiaoyaoCodec.isMouseKey(38), XiaoyaoCodec.isMouseKey(110),
      XiaoyaoCodec.isMouseKey(171)
    ].join(','));

  // 22. devicePoint 旋转（BaseBean.java:52-57）：[3240-y, x]
  const dp1: Array<number> = XiaoyaoCodec.devicePoint(1098, 2376);
  check(items, 'devicePoint(1098,2376)', '864,1098', `${dp1[0]},${dp1[1]}`);
  const dp2: Array<number> = XiaoyaoCodec.devicePoint(0, 0);
  check(items, 'devicePoint(0,0)', '3240,0', `${dp2[0]},${dp2[1]}`);
  const dp3: Array<number> = XiaoyaoCodec.devicePoint(5760, 3240);
  check(items, 'devicePoint(5760,3240)', '0,5760', `${dp3[0]},${dp3[1]}`);

  // 23. rScaled 边界（BaseBean.java:59-62）：r*3240/min，Java int 除法向 0 截断
  check(items, 'rScaled 边界', '345,-3,450,100,-6', [
    XiaoyaoCodec.rScaled(115, 1080),
    XiaoyaoCodec.rScaled(-1, 1080), // 哨兵 -1 也会被缩放
    XiaoyaoCodec.rScaled(100, 720),
    XiaoyaoCodec.rScaled(100, 0), // min<=0 → 原值
    XiaoyaoCodec.rScaled(-2, 1080)
  ].join(','));

  // 24. opcodeName（调试展示）
  check(items, 'opcodeName 抽查', '方向盘记录|type23 按键宏|点记录(upmouse!=0)',
    [XiaoyaoCodec.opcodeName(K.KMC_LEFT_CTRL),
      XiaoyaoCodec.opcodeName(K.KMC_RIGHT_WIN),
      XiaoyaoCodec.opcodeName(XyOp.POINT_UP_NONZERO)].join('|'));

  // 25. 往返：encode → decode → encode 必须逐字节一致
  const big: XyConfig = baseCfg();
  big.gameId = 7;
  big.direction = mkDir();
  big.direction.walkOn = 1;
  big.direction.walkKey = 94;
  big.mouse = mkMouse(3645, 1449, 0);
  big.motions = [mkMotion(1, 94), mkMotion(2, 0)];
  big.keys = [
    mkKey(XyOp.TYPE_NORMAL, 25, 1000, 2000),
    mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000),
    mkKey(XyOp.TYPE_DOUBLE_POINT, 110, 500, 500),
    mkKey(XyOp.TYPE_AUTO_CLICK, 110, 1000, 2000),
    mkKey(XyOp.TYPE_MUTIPOINT, 110, 300, 300),
    mkKey(XyOp.TYPE_CLICK, 110, 400, 400),
    mkKey(XyOp.TYPE_KEEP_MOUSE, 110, 600, 600),
    mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 700, 700),
    mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 800, 800),
    mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 900, 900)
  ];
  big.keys[2].endX = 1500;
  big.keys[2].endY = 500;
  big.keys[3].freq = 3;
  big.keys[4].points = [pt(300, 300), pt(600, 400), pt(900, 500)];
  big.keys[6].upmouse = 1;
  big.keys[7].mobaController = 1;
  big.keys[7].r = 100;
  big.keys[8].freq = 4;
  big.keys[8].switchKey = 110;
  big.keys[9].macroId = 7;
  big.repeatSwitch = 25;
  const first: Uint8Array = XiaoyaoCodec.encode(big, SCREEN_MIN);
  const decoded: XyConfig = XiaoyaoCodec.decode(first);
  const second: Uint8Array = XiaoyaoCodec.encode(decoded, SCREEN_MIN);
  check(items, 'encode→decode→encode 字节一致', hex(first), hex(second));
  check(items, '往返解码无未知 opcode / 无错误', '', decoded.decodeError + decoded.unknownOps.join(','));
  checkNum(items, '往返解码记录数一致', first[XiaoyaoCodec.RECORD_COUNT_INDEX], decoded.recordCount);

  return items;
}

/** 自检结果摘要（UI 侧展示用） */
export class XyTestSummary {
  total: number = 0;
  passed: number = 0;
  failed: Array<string> = [];
}

/** 跑一遍并汇总 */
export function xiaoyaoSelfTestSummary(): XyTestSummary {
  const items: Array<XyTestItem> = runXiaoyaoSelfTest();
  const s: XyTestSummary = new XyTestSummary();
  s.total = items.length;
  for (let i = 0; i < items.length; i++) {
    if (items[i].pass) {
      s.passed++;
    } else {
      s.failed.push(`${items[i].name}: 期望 ${items[i].expected} 实际 ${items[i].actual}`);
    }
  }
  return s;
}
