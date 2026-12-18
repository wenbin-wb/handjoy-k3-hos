/**
 * 逍遥模式编解码自检：断言值全部由「Java 源码手算」得出（`abw/acc/aca/acf/ace/acd/k/BaseBean`
 * 的逐行推导，独立算过一遍，不是从本 ArkTS 实现反推）。
 *
 * 覆盖：包头字节、记录数/总长位置、方向盘、鼠标、摇杆、acd 各 type 的完整 opcode 序列
 * （type 1/3/7/8/10/13/17/20/23）、鼠标键分支 vs 键盘分支、type20 两套 repeatSupport 输出、
 * switchKey 两种前缀、type23 宏槽位（含 macroValid/5 槽/重复 macroId）、重复点击尾、USB 尾、
 * `keyToDevice` 抽查、`devicePoint` 旋转、`rScaled` 边界，以及 `encode→decode→encode` 字节一致。
 *
 * 本轮新增硬回归（#3/#8/#12）：
 * - **真机 225B 回读夹具**（`docs/fixtures/slot-A-readback-225B.txt`，`decode→encode` 逐字节相等）；
 *   所需画像：K3（deviceType=6）+ 固件 8.5.884 + Utman 策略 0（夹具里有 type20 且是「支持 repeatSupport」
 *   的 mode3 形态，故画像必须让 `supportRepeatSupport()=true`；若固件 < 8.5.884 会改写成 mode16 导致不等）；
 *   `screenMin=1080`（夹具里方向盘 rDevice=810，810*1080/3240=270 恰好整除；其实回显 rDevice 后任意短边都相等）。
 * - 合成回显往返（含 `forceNoRepeat`/`periodRaw`/`switchKeyDevice`+`switchKeyMouseForm`/`macroIndex`/
 *   非整除 `rDevice=101 @ screenMin=1440`），断言 `decode→encode` 逐字节相等。
 * - support 由 keys 推导、macroValid 默认 false、walkOn 默认 1、编码溢出抛错（不返回损坏包）。
 */
import { HjKeyCode, K } from './HjKeyEvent';
import { XyConfig, XyDeviceProfile, XyDirection, XyKey, XyMotion, XyMouse, XyPoint } from './XiaoyaoModel';
import { XiaoyaoCodec, XyEncodeLimits, XyOp } from './XiaoyaoCodec';

/** 单条自检结果（契约类型） */
export class XyTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** 屏幕短边（测试固定用 1080：1920x1080） */
const SCREEN_MIN: number = 1080;

/** 回显/非整除半径用例的短边：rDevice=101 在 3240 设备域下，1440 短边反解 px=44 再缩放=99 ≠ 101 */
const SCREEN_ECHO: number = 1440;

/**
 * 真机 A 槽回读 225 字节（`docs/fixtures/slot-A-readback-225B.txt` 逐字节，十六进制空白分隔）。
 * 来源：K3 真机 `readDeviceMap(slot A)`；夹具本身 slot=0/gameId=0、27 条记录、键 22 个（类型序列
 * 20,1,8,13,1×16,17,17）、方向盘 walk_on=1/rDevice=810、鼠标 moveSpeed=32。
 */
const REAL_225B_HEX: string =
  '02 01 02 00 02 00 64 65 73 63 72 69 70 74 69 6F 6E 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 ' +
  '1B B8 00 81 00 01 70 08 E6 06 20 00 81 01 03 81 83 1A 07 16 04 02 21 03 16 04 2A 03 84 00 82 ' +
  '81 01 01 03 14 4E 06 71 01 81 01 02 00 06 06 51 15 B1 09 35 07 8E 10 B1 09 DA 04 44 0B B1 09 53 07 ' +
  'F4 03 85 E2 83 70 0B DB 04 90 0A D6 05 8C 10 80 2C DB 03 3C 15 80 2B 17 01 8E 01 80 E1 2D 09 0C 13 80 ' +
  '14 CE 07 1A 03 80 08 E3 07 A6 04 80 15 A8 00 D7 11 80 17 E2 0B 69 15 80 1E 68 01 11 0A 81 01 05 00 B4 ' +
  '06 64 14 80 1D 5F 01 09 15 80 1B 7D 01 1C 0B 80 06 E1 00 68 13 80 19 BD 00 05 07 80 05 D8 00 85 0E 80 ' +
  '1F 53 01 73 0C 81 01 04 02 6D 08 40 14 81 01 04 02 6D 08 40 14';

/**
 * #117：同一 225B 真机夹具按新基准（yz.java:34 `walkKey>0` 才算静步尾）重编码的结果：
 * 去掉 `84 00 82`（夹具 walkKey 反解为 0）、记录数 27→26、指令流长 184→181。
 */
const REAL_225B_WALKKEY0_HEX: string =
  '02 01 02 00 02 00 64 65 73 63 72 69 70 74 69 6F 6E 30 30 30 ' +
  '30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 1A B5 ' +
  '00 81 00 01 70 08 E6 06 20 00 81 01 03 81 83 1A 07 16 04 02 ' +
  '21 03 16 04 2A 03 81 01 01 03 14 4E 06 71 01 81 01 02 00 06 ' +
  '06 51 15 B1 09 35 07 8E 10 B1 09 DA 04 44 0B B1 09 53 07 F4 ' +
  '03 85 E2 83 70 0B DB 04 90 0A D6 05 8C 10 80 2C DB 03 3C 15 ' +
  '80 2B 17 01 8E 01 80 E1 2D 09 0C 13 80 14 CE 07 1A 03 80 08 ' +
  'E3 07 A6 04 80 15 A8 00 D7 11 80 17 E2 0B 69 15 80 1E 68 01 ' +
  '11 0A 81 01 05 00 B4 06 64 14 80 1D 5F 01 09 15 80 1B 7D 01 ' +
  '1C 0B 80 06 E1 00 68 13 80 19 BD 00 05 07 80 05 D8 00 85 0E ' +
  '80 1F 53 01 73 0C 81 01 04 02 6D 08 40 14 81 01 04 02 6D 08 ' +
  '40 14';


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
  // 注意：`XyDirection.walkOn` 缺省为 1（DirectionBean 构造器默认）；这里显式 0，保持既有「不写静步尾」断言
  d.walkOn = 0;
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

/** 十六进制空白串 → 字节数组（真机夹具内嵌用） */
function hexToBytes(text: string): Uint8Array {
  const parts: Array<string> = text.trim().split(/\s+/);
  const out: Uint8Array = new Uint8Array(parts.length);
  for (let i = 0; i < parts.length; i++) {
    out[i] = Number.parseInt(parts[i], 16) & 0xFF;
  }
  return out;
}

/** K3 真机画像（deviceType=6 / 8.5.884 / Utman 0） */
function k3Profile(): XyDeviceProfile {
  const d: XyDeviceProfile = new XyDeviceProfile();
  d.deviceType = 6;
  d.versionMajor = 8;
  d.versionMinor = 5;
  d.versionGit = 884;
  d.strategyCode = 0;
  return d;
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

  // 3. 记录数 / 总长位置（yv.java:99-100）；空流 = 0 / 0，整包 41 字节
  checkNum(items, '空配置记录数=0', 0, packet[XiaoyaoCodec.RECORD_COUNT_INDEX]);
  checkNum(items, '空配置总长=0', 0,
    packet[XiaoyaoCodec.STREAM_LEN_INDEX] | (packet[XiaoyaoCodec.STREAM_LEN_INDEX + 1] << 8));
  checkNum(items, '空配置整包长度=41', 41, packet.length);

  // 4. 方向盘（yz.java:21-31）：83 | 4 个方向键 | 02 | X Y R
  const dirCfg: XyConfig = baseCfg();
  dirCfg.direction = mkDir();
  check(items, '方向盘记录', '83 1A 07 16 04 02 60 03 4A 04 59 01', streamOf(dirCfg));
  checkNum(items, '方向盘记录数=2', 2, countOf(dirCfg));

  // 5. 方向盘 + 静步（yz.java:32-37）：追加 84 k 82，记录数 3
  const dirWalkCfg: XyConfig = baseCfg();
  dirWalkCfg.direction = mkDir();
  dirWalkCfg.direction.walkOn = 1;
  dirWalkCfg.direction.walkKey = 94;
  check(items, '方向盘静步尾', '83 1A 07 16 04 02 60 03 4A 04 59 01 84 1A 82', streamOf(dirWalkCfg));
  checkNum(items, '静步记录数=3', 3, countOf(dirWalkCfg));

  // 6. 鼠标（ze.java:20-32）：81 00 01 X Y speed 81 01 03 81；moveSpeed=0 → 32
  const mouseCfg: XyConfig = baseCfg();
  mouseCfg.mouse = mkMouse(3645, 1449, 0);
  check(items, '鼠标记录（moveSpeed 0→32）', '81 00 01 FF 06 3D 0E 20 00 81 01 03 81', streamOf(mouseCfg));
  checkNum(items, '鼠标记录数=2', 2, countOf(mouseCfg));

  // 7. 摇杆（zd.java:26-30）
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
  check(items, 'type7 鼠标键分支 freq=5（周期112）', '81 01 01 03 70 D8 04 E8 03', streamOf(t7m));
  const t7k: XyConfig = baseCfg();
  t7k.keys = [mkKey(XyOp.TYPE_AUTO_CLICK, 110, 1000, 2000)];
  t7k.keys[0].freq = 10; // → 3
  check(items, 'type7 键盘分支 freq=10（周期3）', 'C0 09 03 D8 04 E8 03', streamOf(t7k));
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

  // #98：新基准 zc.c(int)：27→3、28→240、29→241，27/28/29 走鼠标键分支（旧表把它们判键盘）
  const t1m27: XyConfig = baseCfg();
  t1m27.keys = [mkKey(XyOp.TYPE_NORMAL, 27, 1000, 2000)];
  check(items, '#98 type1 + 鼠标中键 27 → 鼠标键分支 81 01 03 00', '81 01 03 00 D8 04 E8 03',
    streamOf(t1m27));
  const t1m28: XyConfig = baseCfg();
  t1m28.keys = [mkKey(XyOp.TYPE_NORMAL, 28, 1000, 2000)];
  check(items, '#98 type1 + 滚轮 28 → 鼠标键分支，d=240（不是 usage 0）', '81 01 F0 00 D8 04 E8 03',
    streamOf(t1m28));
  const t1m29: XyConfig = baseCfg();
  t1m29.keys = [mkKey(XyOp.TYPE_NORMAL, 29, 1000, 2000)];
  check(items, '#98 type1 + 滚轮 29 → 鼠标键分支，d=241', '81 01 F1 00 D8 04 E8 03', streamOf(t1m29));
  check(items, '#98 isMouseBranchKey 27/28/29、isMouseKey 28/29 均为 true',
    'true,true,true,true,true', [
      XiaoyaoCodec.isMouseBranchKey(27), XiaoyaoCodec.isMouseBranchKey(28),
      XiaoyaoCodec.isMouseBranchKey(29), XiaoyaoCodec.isMouseKey(28), XiaoyaoCodec.isMouseKey(29)
    ].join(','));
  const t1m27Dec: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(t1m27, SCREEN_MIN));
  check(items, '#98 鼠标中键 27 decode→encode 逐字节一致、回读 keyCode=27',
    `27|${hex(XiaoyaoCodec.encode(t1m27, SCREEN_MIN))}`,
    `${t1m27Dec.keys.length > 0 ? t1m27Dec.keys[0].keyCode : -1}|` +
      `${hex(XiaoyaoCodec.encode(t1m27Dec, SCREEN_MIN))}`);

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
  check(items, '#101 旧 type20 per-key switchKey 鼠标键前缀不再写（新基准只读全局 supportFireSwitch）', '81 01 01 03 0C D8 04 E8 03', streamOf(t20s));
  const t20s2: XyConfig = baseCfg();
  t20s2.keys = [mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 1000, 2000)];
  t20s2.keys[0].freq = 4;
  t20s2.keys[0].switchKey = 110; // 键盘键 → 84 <k> 84
  check(items, '#101 旧 type20 per-key switchKey 键盘前缀不再写（新基准只读全局 supportFireSwitch）', '81 01 01 03 0C D8 04 E8 03', streamOf(t20s2));

  // 15. acd type23（按键宏）：88 k idx
  //     zo.java:259-265 只有「宏存在且 actions.size()>0」才占槽；本仓无宏库 → macroValid 默认 false。
  //     这里显式 macroValid=true 模拟「宏库证实存在」，验证槽位编号逻辑本身。
  const t23: XyConfig = baseCfg();
  t23.keys = [mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000)];
  t23.keys[0].macroId = 7;
  t23.keys[0].macroValid = true;
  check(items, 'type23 宏槽位（单宏 → idx 0，macroValid=true）', '88 09 00', streamOf(t23));
  // 缺省（无宏库）：macroValid=false → 不写 136 记录，但记录数仍按 zc.java:225 +1
  const t23none: XyConfig = baseCfg();
  t23none.keys = [mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000)];
  t23none.keys[0].macroId = 7;
  check(items, 'type23 无宏（macroValid=false）不写 136 记录', '', streamOf(t23none));
  checkNum(items, '#99 type23 键盘无引用记录数净为 -1（d.c() 后 continue，byte=255）', 255, countOf(t23none));
  // 解码回显 macroIndex>=0：即使 macroValid=false 也原样写回 [88 k idx]（读回→写回保真）
  const t23echo: XyConfig = baseCfg();
  t23echo.keys = [mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000)];
  t23echo.keys[0].macroIndex = 2;
  t23echo.keys[0].macroValid = false;
  check(items, 'type23 显式 macroIndex=2 → 88 09 02（macroValid=false 不影响回显写回）',
    '88 09 02', streamOf(t23echo));
  // 6 个有效宏：槽位 0..4，第 6/7 个仍写 5（acv 先 put(size) 后判 <5；acd 查 map 命中即写）
  const t23six: XyConfig = baseCfg();
  for (let i = 0; i < 7; i++) {
    const mk: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000);
    mk.macroId = 100 + i;
    mk.macroValid = true;
    t23six.keys.push(mk);
  }
  check(items, 'type23 7 个有效宏 → 槽位 0..4,5,5',
    '88 09 00 88 09 01 88 09 02 88 09 03 88 09 04 88 09 05 88 09 05', streamOf(t23six));
  // 同一 macroId 重复：acd.a.put 后者覆盖前者 → 两个键都写最后槽位（这里是 1）
  const t23dup: XyConfig = baseCfg();
  for (let i = 0; i < 2; i++) {
    const mk: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000);
    mk.macroId = 55;
    mk.macroValid = true;
    t23dup.keys.push(mk);
  }
  check(items, 'type23 重复 macroId → 两个键都写后写入的槽位 1',
    '88 09 01 88 09 01', streamOf(t23dup));

  // 16. acd type3（MOBA）：87 k M 00 X Y R
  const t3: XyConfig = baseCfg();
  t3.keys = [mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 1000, 2000)];
  t3.keys[0].mobaController = 1;
  t3.keys[0].r = 100; // → 300 = 0x012C
  check(items, 'type3 MOBA 分支 mobaController=1', '87 09 01 00 D8 04 E8 03 2C 01', streamOf(t3));
  checkNum(items, '#102 type3 记录数=1（新基准无额外 +1）', 1, countOf(t3));
  const t3b: XyConfig = baseCfg();
  t3b.keys = [mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 1000, 2000)];
  t3b.keys[0].mobaController = 2;
  t3b.keys[0].r = 100;
  check(items, 'type3 MOBA 分支 mobaController!=1 → 0', '87 09 00 00 D8 04 E8 03 2C 01', streamOf(t3b));

  // 17. 全局重复点击尾（yv.java:87-92）：repeatSwitch 0 → 171 → 设备码 106（0x6A）
  const tail: XyConfig = baseCfg();
  tail.keys = [mkKey(XyOp.TYPE_AUTO_CLICK, 110, 1000, 2000)];
  tail.keys[0].freq = 5;
  tail.repeatSwitch = 25;
  check(items, '#100 重复点击尾 repeatSwitch=25（鼠标键→鼠标形态 81 01 01 85）', 'C0 09 70 D8 04 E8 03 81 01 01 85', streamOf(tail));

  // 18. USB 尾（yv.java:95-98）
  const usbCfg: XyConfig = baseCfg();
  usbCfg.device.deviceType = 259; // 3 | 256
  usbCfg.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  check(items, 'USB 设备尾 F0 00', '80 09 D8 04 E8 03 F0 00', streamOf(usbCfg));

  // 19. deviceType==4 时整段不写鼠标（yv.java:53、hjdevice/a.java:146-149）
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
  check(items, '#104 keyToDevice 修饰键/鼠标/手柄抽查（n.java:34-35,44-53 新表）',
    '224,225,226,1,2,3,4,8,240,241,-115,-116,0', [
      XiaoyaoCodec.keyToDevice(131), // LCtrl → 224
      XiaoyaoCodec.keyToDevice(119), // LShift → 225
      XiaoyaoCodec.keyToDevice(133), // LAlt → 226
      XiaoyaoCodec.keyToDevice(25), // 鼠标左键 → 1
      XiaoyaoCodec.keyToDevice(26), // 鼠标右键 → 2
      XiaoyaoCodec.keyToDevice(27), // 鼠标中键 → 3
      XiaoyaoCodec.keyToDevice(34), // #104 HJMOUSE_EX1 → 4（新基准 n.java:49）
      XiaoyaoCodec.keyToDevice(38), // #104 HJMOUSE_EX5 → 8
      XiaoyaoCodec.keyToDevice(28), // #104 滚轮左 → 240
      XiaoyaoCodec.keyToDevice(29), // #104 滚轮右 → 241
      XiaoyaoCodec.keyToDevice(176), // #104 H1 → -115
      XiaoyaoCodec.keyToDevice(177), // #104 H2 → -116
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
  big.keys[9].macroValid = true; // 宏库证实存在才写 88 记录
  big.repeatSwitch = 25;
  const first: Uint8Array = XiaoyaoCodec.encode(big, SCREEN_MIN);
  const decoded: XyConfig = XiaoyaoCodec.decode(first);
  const second: Uint8Array = XiaoyaoCodec.encode(decoded, SCREEN_MIN);
  check(items, 'encode→decode→encode 字节一致', hex(first), hex(second));
  check(items, '往返解码无未知 opcode / 无错误', '', decoded.decodeError + decoded.unknownOps.join(','));
  checkNum(items, '往返解码记录数一致', first[XiaoyaoCodec.RECORD_COUNT_INDEX], decoded.recordCount);

  // 26. #8 support：由 keys 推导（abw.e:105-114），调用方预填的 cfg.support 会被覆盖
  const supCfg: XyConfig = baseCfg();
  const supK1: XyKey = mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 1000, 2000);
  supK1.support1 = 7;
  supK1.support2 = 8;
  supK1.support3 = 9;
  supK1.support4 = 10;
  const supK2: XyKey = mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 26, 1100, 2100);
  supK2.support1 = 1;
  supK2.support2 = 2;
  supK2.support3 = 3;
  supK2.support4 = 4;
  supCfg.keys = [supK1, supK2];
  supCfg.support = new Uint8Array([1, 2, 3, 4]); // 调用方乱填，必须被 keys 推导覆盖
  XiaoyaoCodec.encode(supCfg, SCREEN_MIN);
  check(items, 'support 由第一个 type20 的 support1..4 推导并覆盖调用方预填值',
    '7,8,9,10', `${supCfg.support[0]},${supCfg.support[1]},${supCfg.support[2]},${supCfg.support[3]}`);
  const supNone: XyConfig = baseCfg();
  supNone.support = new Uint8Array([5, 5, 5, 5]);
  supNone.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  XiaoyaoCodec.encode(supNone, SCREEN_MIN);
  check(items, '无 type20 → support 全 0（调用方预填被覆盖）',
    '0,0,0,0', `${supNone.support[0]},${supNone.support[1]},${supNone.support[2]},${supNone.support[3]}`);

  // 27. walkOn 缺省 1（DirectionBean.java:150-154 构造器默认）：新 XyDirection 直接写静步尾 [84 00 82]
  checkNum(items, 'XyDirection.walkOn 缺省值 = 1（DirectionBean 构造器）', 1, new XyDirection().walkOn);
  const walkDefault: XyConfig = baseCfg();
  const wd: XyDirection = new XyDirection();
  wd.up = 94; wd.right = 109; wd.down = 108; wd.left = 107;
  wd.centerX = 1098; wd.centerY = 2376; wd.r = 115;
  walkDefault.direction = wd;
  check(items, '#117 缺省 walkOn=1 但 walkKey=0 → 不写静步尾（yz.java:34 门限是 walkKey>0）',
    '83 1A 07 16 04 02 60 03 4A 04 59 01', streamOf(walkDefault));
  checkNum(items, '#117 缺省 walkOn=1 且 walkKey=0 记录数=2', 2, countOf(walkDefault));

  // 27b. #49 方向盘 walkOn=0/1 的 decode→encode 逐字节回归（含后接 motion / keys）。
  //   依据：yz.java:32-37 只在 walk_on==1 时写 [84][keyToDevice(walkKey)][82]；
  //   DirectionBean 构造器的默认 1 只适用于新建对象，不能反推「流里没有静步尾」的原值。
  for (let w: number = 0; w <= 1; w++) {
    const wc: XyConfig = baseCfg();
    wc.gameId = 4;
    wc.direction = mkDir();
    wc.direction.walkOn = w;
    wc.direction.walkKey = w === 1 ? 94 : 0; // walkOn=0 时 walkKey 不编码（应为 0）
    wc.motions = [mkMotion(1, 94), mkMotion(2, 0)];
    wc.keys = [
      mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000),
      mkKey(XyOp.TYPE_NORMAL, 25, 1100, 1700)
    ];
    const wb: Uint8Array = XiaoyaoCodec.encode(wc, SCREEN_MIN);
    const wDec: XyConfig = XiaoyaoCodec.decode(wb);
    const wb2: Uint8Array = XiaoyaoCodec.encode(wDec, SCREEN_MIN);
    check(items, `#49 walkOn=${w} decode→encode 逐字节一致（含后接 motion/keys）`,
      hex(wb), hex(wb2));
    check(items, `#49 walkOn=${w} 解码无错误/无未知 opcode，walkOn 原样回显`,
      `${w}||0`, `${wDec.direction !== null ? wDec.direction.walkOn : -1}|` +
        `${wDec.decodeError}|${wDec.unknownOps.length}`);
    checkNum(items, `#49 walkOn=${w} 记录数不变`, wb[XiaoyaoCodec.RECORD_COUNT_INDEX],
      wDec.recordCount);
    check(items, `#49 walkOn=${w} 后接 motion/keys 数量保留`,
      '2/2', `${wDec.motions.length}/${wDec.keys.length}`);
  }

  // 28. #3 合成回显往返（decode→encode 逐字节相等，screenMin=1440 让 rDevice=101 无法整除）
  const echoCfg: XyConfig = baseCfg();
  echoCfg.gameId = 3;
  echoCfg.device = k3Profile();
  echoCfg.direction = mkDir();
  echoCfg.direction.walkOn = 1;
  echoCfg.direction.walkKey = 94;
  echoCfg.direction.hasRDevice = true;
  echoCfg.direction.rDevice = 101; // 101*1440/3240=44.88 → px=44 → 再缩放 99 ≠ 101（必须靠回显）
  echoCfg.mouse = mkMouse(3645, 1449, 0);
  const echoMotion: XyMotion = mkMotion(1, 94);
  echoMotion.hasRDevice = true;
  echoMotion.rDevice = 103;
  echoCfg.motions = [echoMotion];
  // type20：forceNoRepeat=true（mode16）+ EX1 鼠标键 switchKey（k 表查不到 → 0，靠回显字节）
  const e20: XyKey = mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 800, 800);
  e20.freq = 1;
  e20.forceNoRepeat = true;
  e20.switchKey = 34; // HJMOUSE_EX1：isMouseKey=true、keyToDevice=0
  // type20：键盘形态 switchKey 且设备字节为 0（回显 switchKeyDevice=0/mouseForm=false）
  const e20b: XyKey = mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 26, 810, 810);
  e20b.freq = 2;
  e20b.switchKey = 110;
  e20b.switchKeyDevice = 0;
  e20b.switchKeyMouseForm = false;
  // type7（键盘分支）非标准周期 99：解码不能反解成 freq，靠 periodRaw 原样写回
  const e7: XyKey = mkKey(XyOp.TYPE_AUTO_CLICK, 110, 820, 820);
  e7.periodRaw = 99;
  // type23：macroIndex 回显（macroValid=false 也能写回）
  const e23: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 830, 830);
  e23.macroIndex = 0;
  // type3 MOBA：非整除 rDevice=101
  const e3: XyKey = mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 840, 840);
  e3.mobaController = 1;
  e3.hasRDevice = true;
  e3.rDevice = 101;
  echoCfg.keys = [e20, e20b, e7, e23, e3];
  echoCfg.support = new Uint8Array([0, 0, 0, 0]);
  const echoBytes: Uint8Array = XiaoyaoCodec.encode(echoCfg, SCREEN_ECHO);
  const echoDecoded: XyConfig = XiaoyaoCodec.decode(echoBytes);
  echoDecoded.device = k3Profile(); // 设备档位不在字节里，按原画像回填
  const echoAgain: Uint8Array = XiaoyaoCodec.encode(echoDecoded, SCREEN_ECHO);
  check(items, '合成回显 decode→encode 字节一致（forceNoRepeat/periodRaw/switchKey 回显/macroIndex/rDevice@1440）',
    hex(echoBytes), hex(echoAgain));
  check(items, '合成回显解码无错误/无未知 opcode', '', echoDecoded.decodeError + echoDecoded.unknownOps.join(','));
  check(items, '合成回显字段保留（e20.fnr / e7.periodRaw / e23.macroIndex / e3.rDevice）',
    'true/99/0/101',
    `${echoDecoded.keys[0].forceNoRepeat}/${echoDecoded.keys[2].periodRaw}/` +
      `${echoDecoded.keys[3].macroIndex}/${echoDecoded.keys[4].rDevice}`);
  check(items, '#101 旧 per-key switchKey 回显字段不再被新流填充（-1/false）',
    '-1/false/-1/false',
    `${echoDecoded.keys[0].switchKeyDevice}/${echoDecoded.keys[0].switchKeyMouseForm}/` +
      `${echoDecoded.keys[1].switchKeyDevice}/${echoDecoded.keys[1].switchKeyMouseForm}`);
  checkNum(items, '回显 rDevice 101 在 1440 短边不被 px 往返截断（direction/key）',
    101, echoDecoded.direction !== null ? echoDecoded.direction.rDevice : -1);
  checkNum(items, '回显 rDevice 103 在 1440 短边保留（motion）',
    103, echoDecoded.motions.length > 0 ? echoDecoded.motions[0].rDevice : -1);

  // 29. #12 缓冲溢出：Java aej.a(byte[]) 抛 AIOOBE → 本移植抛 Error + lastEncodeTruncated=true，不返回损坏包
  const fit: XyConfig = baseCfg();
  for (let i = 0; i < 43; i++) {
    fit.keys.push(mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)); // 每键 6 字节 → 258B 指令流
  }
  const fitBytes: Uint8Array = XiaoyaoCodec.encode(fit, SCREEN_MIN);
  check(items, '指令流 258B（整包 299B）仍可编码', '299/false',
    `${fitBytes.length}/${XiaoyaoCodec.lastEncodeTruncated}`);
  const over: XyConfig = baseCfg();
  for (let i = 0; i < 44; i++) {
    over.keys.push(mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)); // 264B → 整包 305B > 300
  }
  let overThrew: boolean = false;
  let overMsg: string = '';
  let overFlag: boolean = false;
  try {
    XiaoyaoCodec.encode(over, SCREEN_MIN);
  } catch (e) {
    overThrew = true;
    overFlag = XiaoyaoCodec.lastEncodeTruncated;
    const err: Error = e as Error;
    overMsg = err.message;
  }
  check(items, '指令流 264B（整包 305B）抛错且 lastEncodeTruncated=true（不返回截断包）',
    'threw=true/flag=true/含=true', `threw=${overThrew}/flag=${overFlag}/含=${overMsg.indexOf('缓冲区溢出') >= 0}`);

  // #166 [中]：records>255 时包头 `out.u8(records)` 按 `v & 0xFF` 回绕（与 Java aej.a(int) 同语义，
  // 不改变回绕后的字节），但上层必须能看见——借 lastEncodeTruncated 通道标记。用大 packetCap 绕开
  // 259B 指令流上限，单独触发「记录数回绕」这一种情况（不与 #12 的缓冲溢出抛错混在一起）。
  const limWide: XyEncodeLimits = new XyEncodeLimits();
  limWide.packetCap = 3000;
  const overflow256: XyConfig = baseCfg();
  for (let i = 0; i < 256; i++) {
    overflow256.keys.push(mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)); // 每键 1 记录，256 条→回绕到 0
  }
  const overflowBytes: Uint8Array = XiaoyaoCodec.encode(overflow256, SCREEN_MIN, limWide);
  check(items, '#166 256 条记录回绕：包头记录数字节=0（256&0xFF），lastEncodeTruncated=true',
    '0/true', `${overflowBytes[XiaoyaoCodec.RECORD_COUNT_INDEX]}/${XiaoyaoCodec.lastEncodeTruncated}`);
  const overflow300: XyConfig = baseCfg();
  for (let i = 0; i < 300; i++) {
    overflow300.keys.push(mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000));
  }
  const overflow300Bytes: Uint8Array = XiaoyaoCodec.encode(overflow300, SCREEN_MIN, limWide);
  check(items, '#166 300 条记录回绕：包头记录数字节=44（300&0xFF），lastEncodeTruncated=true（审计探针原始用例）',
    '44/true', `${overflow300Bytes[XiaoyaoCodec.RECORD_COUNT_INDEX]}/${XiaoyaoCodec.lastEncodeTruncated}`);
  const fine255: XyConfig = baseCfg();
  for (let i = 0; i < 255; i++) {
    fine255.keys.push(mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000));
  }
  const fine255Bytes: Uint8Array = XiaoyaoCodec.encode(fine255, SCREEN_MIN, limWide);
  check(items, '#166 255 条记录未回绕：包头记录数字节=255，lastEncodeTruncated=false（边界下沿）',
    '255/false', `${fine255Bytes[XiaoyaoCodec.RECORD_COUNT_INDEX]}/${XiaoyaoCodec.lastEncodeTruncated}`);

  // 30. #3 真机 225B 回读夹具：decode→encode 逐字节相等
  //     画像：K3（deviceType=6）+ 8.5.884 + Utman 0（夹具 type20 是 mode3，需要 supportRepeatSupport=true）；screenMin=1080
  const fixture: Uint8Array = hexToBytes(REAL_225B_HEX);
  checkNum(items, '真机 225B 夹具长度', 225, fixture.length);
  const fxDecoded: XyConfig = XiaoyaoCodec.decode(fixture);
  fxDecoded.device = k3Profile();
  const fxAgain: Uint8Array = XiaoyaoCodec.encode(fxDecoded, SCREEN_MIN);
  // #117：夹具 walkKey 反解为 0，新基准不再写 84 00 82（故不是 225B 原样，而是去掉该尾+计数/长度-1）。
  check(items, '#117 真机 225B 夹具按新基准重编码（去掉 walkKey=0 的静步尾、count 26/len 181）',
    REAL_225B_WALKKEY0_HEX, hex(fxAgain));
  checkNum(items, '#117 夹具重编码后记录数 26（原 27，少静步尾的 1 条）',
    26, XiaoyaoCodec.encode(fxDecoded, SCREEN_MIN)[XiaoyaoCodec.RECORD_COUNT_INDEX]);
  check(items, '真机 225B 夹具解码无错误/无未知 opcode', '', fxDecoded.decodeError + fxDecoded.unknownOps.join(','));
  checkNum(items, '真机 225B 夹具解码记录数 27 / 键 22 / 方向 rDevice 810',
    27 * 1000 + 22 * 10 + 810,
    fxDecoded.recordCount * 1000 + fxDecoded.keys.length * 10 +
      (fxDecoded.direction !== null ? fxDecoded.direction.rDevice : 0));

  // #37：设备 usage 4..16 同时被键盘 A..M 与手柄 1..15 复用；反解必须优先键盘，
  // 否则 K3 回读里 A..M / F 会被错解成手柄（真机复现）。期望值来自 k.java:25-57 的正向表反查。
  const abCfg: XyConfig = baseCfg();
  const abKey: XyKey = new XyKey();
  abKey.type = 1;
  abKey.keyCode = K.KMC_A;
  abKey.x = 1000;
  abKey.y = 1000;
  abCfg.keys.push(abKey);
  abCfg.device = k3Profile();
  const abBack: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(abCfg, SCREEN_MIN));
  checkNum(items, '#37 设备 usage 4..16 反解优先键盘 A（107，不落到手柄 1）',
    K.KMC_A, abBack.keys.length > 0 ? abBack.keys[0].keyCode : -1);
  abKey.keyCode = K.KMC_F;
  const fBack: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(abCfg, SCREEN_MIN));
  checkNum(items, '#37 设备 usage 9 反解优先键盘 F（110，不落到手柄 START 14）',
    K.KMC_F, fBack.keys.length > 0 ? fBack.keys[0].keyCode : -1);

  // ══════════════ #96 USB 500B / 10 槽 / 鼠标键 type23（1.30.3.3326 z1/yv/zn/zc）══════════════
  // USB 上限：10 个同型 type23 应拿到槽位 0..9（旧 5 槽上限会在 5 之后全写 5）。
  const lim10: XyEncodeLimits = new XyEncodeLimits();
  lim10.packetCap = 500;
  lim10.macroSlotLimit = 10;
  const tenCfg: XyConfig = baseCfg();
  for (let i = 0; i < 10; i++) {
    const tk: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000);
    tk.macroId = 100 + i;
    tk.macroValid = true;
    tenCfg.keys.push(tk);
  }
  const tenDec: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(tenCfg, SCREEN_MIN, lim10));
  let tenSlots: string = '';
  for (let i = 0; i < tenDec.keys.length; i++) {
    tenSlots += (i > 0 ? ',' : '') + `${tenDec.keys[i].macroIndex}`;
  }
  check(items, '#96 USB 10 槽：10 个有效 type23 的槽位为 0..9（yn.java:21 g()=10）',
    '0,1,2,3,4,5,6,7,8,9', tenSlots);

  // USB 500B：70 个普通键 = 6*70=420B 指令流 + 41 固定前缀 = 461B；默认 300 会抛，500 可编码。
  const wide: XyConfig = baseCfg();
  for (let i = 0; i < 70; i++) {
    wide.keys.push(mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000));
  }
  let wideDefaultThrew: boolean = false;
  try {
    XiaoyaoCodec.encode(wide, SCREEN_MIN);
  } catch (e) {
    wideDefaultThrew = true;
  }
  check(items, '#96 500B 上限：70 键 461B 在默认 300B 缓冲会抛（旧上限误拦 USB 大包）',
    'true', `${wideDefaultThrew}`);
  const lim500: XyEncodeLimits = new XyEncodeLimits();
  lim500.packetCap = 500;
  lim500.macroSlotLimit = 10;
  const wideBytes: Uint8Array = XiaoyaoCodec.encode(wide, SCREEN_MIN, lim500);
  check(items, '#96 500B 上限：70 键 461B 用 USB packetCap=500 可编码',
    '461/false', `${wideBytes.length}/${XiaoyaoCodec.lastEncodeTruncated}`);

  // USB 鼠标键 type23（zc.java:197-208）：仅 USB 且固件 ≥8.11 写 [136][a2][slot]，
  // a2 是专用设备码（25→242），不是普通鼠标分支的 1。
  const usb11: XyConfig = baseCfg();
  usb11.device.deviceType = 259;
  usb11.device.versionMajor = 8;
  usb11.device.versionMinor = 11;
  usb11.device.versionGit = 0;
  usb11.device.strategyCode = 3;
  const umk: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 25, 1000, 2000);
  umk.macroId = 7;
  umk.macroValid = true;
  usb11.keys = [umk];
  check(items, '#96 USB 8.11 鼠标键 type23：写 [88][F2][00]，不是普通鼠标键码 1',
    '88 F2 00 F0 00', hex(sub(XiaoyaoCodec.encode(usb11, SCREEN_MIN), XiaoyaoCodec.FIXED_LEN)));
  usb11.device.versionMinor = 9;
  usb11.device.versionGit = 256;
  check(items, '#96 USB 8.9.256 鼠标键 type23：版本不足不写任何字节（原版 zc.java 条件）',
    'F0 00', hex(sub(XiaoyaoCodec.encode(usb11, SCREEN_MIN), XiaoyaoCodec.FIXED_LEN)));
  check(items, '#96 鼠标键 type23 专用设备码表（zc.java:584-606）',
    '242,243,240,241,245,246,247,248,249', [
      XiaoyaoCodec.macroMouseDeviceCode(25), XiaoyaoCodec.macroMouseDeviceCode(26),
      XiaoyaoCodec.macroMouseDeviceCode(28), XiaoyaoCodec.macroMouseDeviceCode(29),
      XiaoyaoCodec.macroMouseDeviceCode(34), XiaoyaoCodec.macroMouseDeviceCode(35),
      XiaoyaoCodec.macroMouseDeviceCode(36), XiaoyaoCodec.macroMouseDeviceCode(37),
      XiaoyaoCodec.macroMouseDeviceCode(38)
    ].join(','));
  // 28/29：旧 isMouseBranchKey 把它们判成键盘分支（keyToDevice=0 → 写 88 00 00），新基准 → 240/241。
  usb11.device.versionMinor = 11;
  usb11.device.versionGit = 0;
  const umk28: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 28, 1000, 2000);
  umk28.macroId = 7;
  umk28.macroValid = true;
  usb11.keys = [umk28];
  check(items, '#96 鼠标键 type23 keyCode=28 → 专用码 240（不是键盘分支的 0）',
    '88 F0 00 F0 00', hex(sub(XiaoyaoCodec.encode(usb11, SCREEN_MIN), XiaoyaoCodec.FIXED_LEN)));
  const umk29: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 29, 1000, 2000);
  umk29.macroId = 7;
  umk29.macroValid = true;
  usb11.keys = [umk29];
  check(items, '#96 鼠标键 type23 keyCode=29 → 专用码 241',
    '88 F1 00 F0 00', hex(sub(XiaoyaoCodec.encode(usb11, SCREEN_MIN), XiaoyaoCodec.FIXED_LEN)));
  // B1 回归：鼠标键 type23 的 242–249 必须能反解回原键码，decode→encode 逐字节一致。
  usb11.keys = [umk];
  const umEncoded: Uint8Array = XiaoyaoCodec.encode(usb11, SCREEN_MIN);
  const umDecoded: XyConfig = XiaoyaoCodec.decode(umEncoded);
  check(items, '#96 鼠标键 type23 decode 回读原键码 25（不是 0）', '25/23/0',
    `${umDecoded.keys.length > 0 ? umDecoded.keys[0].keyCode : -1}/` +
      `${umDecoded.keys.length > 0 ? umDecoded.keys[0].type : -1}/` +
      `${umDecoded.keys.length > 0 ? umDecoded.keys[0].macroIndex : -1}`);
  umDecoded.device = usb11.device;
  check(items, '#96 鼠标键 type23 decode→encode 逐字节一致（含专用设备码反解）',
    hex(umEncoded), hex(XiaoyaoCodec.encode(umDecoded, SCREEN_MIN)));
  check(items, '#96 专用设备码 242–249 反查表', '25,26,28,29,34,35,36,37,38', [
    XiaoyaoCodec.macroMouseKeyFromDeviceCode(242), XiaoyaoCodec.macroMouseKeyFromDeviceCode(243),
    XiaoyaoCodec.macroMouseKeyFromDeviceCode(240), XiaoyaoCodec.macroMouseKeyFromDeviceCode(241),
    XiaoyaoCodec.macroMouseKeyFromDeviceCode(245), XiaoyaoCodec.macroMouseKeyFromDeviceCode(246),
    XiaoyaoCodec.macroMouseKeyFromDeviceCode(247), XiaoyaoCodec.macroMouseKeyFromDeviceCode(248),
    XiaoyaoCodec.macroMouseKeyFromDeviceCode(249)
  ].join(','));


  // ══════════════ 第四轮（1.30.3.3326 新基准）#99/#100/#101/#102/#103/#105 ══════════════
  // #99 type23：鼠标键分支仅 USB≥8.11；键盘分支按 zc.java:428-438 无设备门（源码如此）。
  let mx: XyConfig = baseCfg();
  const mkMouseMacro: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 25, 1000, 2000);
  mkMouseMacro.macroId = 7; mkMouseMacro.macroValid = true;
  mx.keys = [mkMouseMacro];
  check(items, '#99 BLE K3 鼠标键 type23 不写引用（zc.java:198 条件不成立）', '', streamOf(mx));
  checkNum(items, '#99 BLE K3 鼠标键 type23 d.c()+末尾 d.b() 净 0 条', 0, countOf(mx));
  const d4mx: XyConfig = baseCfg();
  d4mx.device.deviceType = 259; d4mx.device.versionMinor = 9; d4mx.device.versionGit = 256;
  d4mx.keys = [mkMouseMacro];
  check(items, '#99 D4(8.9.256) 鼠标键 type23 不写引用', 'F0 00', streamOf(d4mx));
  checkNum(items, '#99 D4 鼠标键 type23 记录数 0', 0, countOf(d4mx));
  let kbmx: XyConfig = baseCfg();
  const mkKbMacro: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000);
  mkKbMacro.macroId = 7; mkKbMacro.macroValid = true;
  kbmx.keys = [mkKbMacro];
  // zc.java:428-438：键盘分支无 f.isUsbDevice()/8.11 门（与 issue #99 正文的概括不同，按源码为准）
  check(items, '#99 键盘键 type23 按 zc.java:428-438 无设备门 → 88 09 00', '88 09 00', streamOf(kbmx));
  checkNum(items, '#99 键盘键 type23 单引用 = 1-1 = 0 条', 0, countOf(kbmx));
  // #105 多宏：macroAttributes 同键多个 macroId → 逐个引用
  let mm: XyConfig = baseCfg();
  const mkMultiKb: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 110, 1000, 2000);
  mkMultiKb.macroIds = [7, 8]; mkMultiKb.macroId = 7; mkMultiKb.macroValid = true;
  mm.keys = [mkMultiKb];
  check(items, '#105 多宏键盘 type23 → 按 id 逐条 88 09 00 88 09 01', '88 09 00 88 09 01', streamOf(mm));
  checkNum(items, '#105 多宏键盘 2 引用 net=1', 1, countOf(mm));
  let mmUsb: XyConfig = baseCfg();
  mmUsb.device.deviceType = 259; mmUsb.device.versionMinor = 11; mmUsb.device.versionGit = 0;
  const mkMultiM: XyKey = mkKey(XyOp.TYPE_MACRO_UTMAN, 25, 1000, 2000);
  mkMultiM.macroIds = [7, 8]; mkMultiM.macroId = 7; mkMultiM.macroValid = true;
  mmUsb.keys = [mkMultiM];
  check(items, '#105/#99 USB≥8.11 鼠标键多宏 → 88 F2 00 88 F2 01 + USB 尾',
    '88 F2 00 88 F2 01 F0 00', streamOf(mmUsb));
  checkNum(items, '#105 多宏鼠标键 2 引用 net=2', 2, countOf(mmUsb));
  const mmDec: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(mm, SCREEN_MIN));
  check(items, '#105 多宏键盘 decode→encode 一致', hex(XiaoyaoCodec.encode(mm, SCREEN_MIN)),
    hex(XiaoyaoCodec.encode(mmDec, SCREEN_MIN)));
  check(items, '#105 decode 回显 macroIndexes=0,1',
    '0,1', mmDec.keys.length > 0 ? mmDec.keys[0].macroIndexes.join(',') : 'none');

  // #100 默认 repeatSwitch=0 → 不写尾；>0 时键盘/鼠标形态 + K5K6K7 附加 1 + 版本门
  checkNum(items, '#100 GlobalConfigBean.repeatClickSwitch 默认 0（无尾）', 0, baseCfg().repeatSwitch);
  let rq: XyConfig = baseCfg();
  rq.keys = [mkKey(XyOp.TYPE_AUTO_CLICK, 110, 1000, 2000)];
  rq.keys[0].freq = 5;
  check(items, '#100 type7 默认 repeatSwitch=0 → 不写 84 6A 85', 'C0 09 70 D8 04 E8 03', streamOf(rq));
  rq.repeatSwitch = 94; // 键盘键 → [84][keyToDevice(94)=26][85]
  check(items, '#100 repeatSwitch=94（键盘键）→ 84 1A 85', 'C0 09 70 D8 04 E8 03 84 1A 85', streamOf(rq));
  rq.device.versionMinor = 2; rq.device.versionGit = 843;
  check(items, '#100 8.2.843 < 8.2.844 → 不写尾', 'C0 09 70 D8 04 E8 03', streamOf(rq));
  rq.device.versionMinor = 5; rq.device.versionGit = 884;
  let rq20: XyConfig = baseCfg();
  rq20.keys = [mkKey(XyOp.TYPE_FIREKEY_SUPPORT, 25, 1000, 2000)];
  rq20.repeatSwitch = 25; // 鼠标键 → 鼠标形态 81 01 01 85；type20 也会 g++
  check(items, '#100 鼠标键 type20 也会触发重复点击尾（g++）+ 鼠标形态',
    '81 01 01 03 14 D8 04 E8 03 81 01 01 85', streamOf(rq20));
  let rqG0: XyConfig = baseCfg();
  rqG0.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  rqG0.repeatSwitch = 25; // 无 type7 / 鼠标 type20 → g==0 → 全局被置 0，无尾
  check(items, '#100 g==0（无 type7/鼠标 type20）不写尾', '80 09 D8 04 E8 03', streamOf(rqG0));

  // #101 全局 supportFireSwitch 尾（在 keys 之后，不计记录数）
  let sf: XyConfig = baseCfg();
  sf.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  sf.supportFireSwitch = 94; // 键盘键 → [84][keyToDevice(94)=26][84]
  check(items, '#101 全局 supportFireSwitch=94（键盘键）→ 84 1A 84', '80 09 D8 04 E8 03 84 1A 84', streamOf(sf));
  checkNum(items, '#101 全局尾不计入记录数', 1, countOf(sf));
  sf.supportFireSwitch = 25; // 鼠标键 → [81][01][keyToDevice(25)=1][84]
  check(items, '#101 全局 supportFireSwitch=25（鼠标键）→ 81 01 01 84', '80 09 D8 04 E8 03 81 01 01 84', streamOf(sf));
  sf.supportFireSwitch = 0;
  check(items, '#101 supportFireSwitch 默认 0 → 无尾', '80 09 D8 04 E8 03', streamOf(sf));
  sf.supportFireSwitch = 94; sf.device.versionMinor = 1; sf.device.versionGit = 776;
  check(items, '#101 8.1.776 < 8.1.777 → 不写全局尾', '80 09 D8 04 E8 03', streamOf(sf));
  sf.supportFireSwitch = 25; sf.device.versionMinor = 11; sf.device.versionGit = 0;
  sf.device.deviceType = 259;
  check(items, '#101 无 type20 也写全局尾（位置在 keys 之后、USB 尾之前）',
    '80 09 D8 04 E8 03 81 01 01 84 F0 00', streamOf(sf));
  const sfDec: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(sf, SCREEN_MIN));
  checkNum(items, '#101 全局尾 decode 回 supportFireSwitch', 25, sfDec.supportFireSwitch);
  sfDec.device = sf.device;
  const sfRt: Uint8Array = XiaoyaoCodec.encode(sfDec, SCREEN_MIN);
  check(items, '#101 全局尾 decode→encode 字节一致（不挂到 type20）', hex(XiaoyaoCodec.encode(sf, SCREEN_MIN)), hex(sfRt));

  // #152 [高]：supportFireSwitch 鼠标形态尾（81 01 devByte 84）解码必须用 mouseButtonKey 反查，
  // 不能用键盘优先表 keyFromDevice（devByte=4..8 会被键盘键劫持，参见 n.java/k.java 的设备 usage 复用）。
  // EX1..EX5（内部码 34..38）覆盖整个鼠标形态尾（zc.java:534-538 `this.e.b(k)` 为真的分支）。
  for (let ex = 0; ex < 5; ex++) {
    const exCode: number = 34 + ex; // K.HJMOUSE_EX1..EX5
    const sfEx: XyConfig = baseCfg();
    sfEx.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
    sfEx.supportFireSwitch = exCode;
    sfEx.device.versionMinor = 11; sfEx.device.versionGit = 0; // ≥8.1.777
    const exBytes: Uint8Array = XiaoyaoCodec.encode(sfEx, SCREEN_MIN);
    const exDec: XyConfig = XiaoyaoCodec.decode(exBytes);
    exDec.device = sfEx.device;
    const exRt: Uint8Array = XiaoyaoCodec.encode(exDec, SCREEN_MIN);
    check(items, `#152 supportFireSwitch=EX${ex + 1}(${exCode}) decode 回原键（不被键盘表劫持）`,
      `${exCode}`, `${exDec.supportFireSwitch}`);
    check(items, `#152 supportFireSwitch=EX${ex + 1}(${exCode}) encode→decode→encode 字节一致`,
      hex(exBytes), hex(exRt));
  }

  // #102 MOBA type3 记录数：K3/D4/K5 三档（统一 +1；K5 c.c(h)=true 的 AI 分支未建模属性时无字节）
  const t3k3: XyConfig = baseCfg();
  t3k3.keys = [mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 1000, 2000)];
  checkNum(items, '#102 K3 type3 count=1', 1, countOf(t3k3));
  const t3d4: XyConfig = baseCfg();
  t3d4.device.deviceType = 259; t3d4.device.versionMinor = 9; t3d4.device.versionGit = 256;
  t3d4.keys = [mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 1000, 2000)];
  checkNum(items, '#102 D4 type3 count=1', 1, countOf(t3d4));
  const t3k5: XyConfig = baseCfg();
  t3k5.device.deviceType = 387; t3k5.device.versionMajor = 31; t3k5.device.versionMinor = 10; t3k5.device.versionGit = 496;
  t3k5.keys = [mkKey(XyOp.TYPE_MOBA_NORMAL, 110, 1000, 2000)];
  checkNum(items, '#102 K5 type3 count=1（c.c(h)=true，mobaAttribute=null 不写字节）', 1, countOf(t3k5));

  // #103 type24/26/27 编码
  let t24m: XyConfig = baseCfg();
  t24m.keys = [mkKey(XyOp.TYPE_MACRO_STOP, 25, 1000, 2000)];
  check(items, '#103 type24 鼠标键 → 81 01 01 86', '81 01 01 86', streamOf(t24m));
  checkNum(items, '#103 type24 鼠标键 count=1', 1, countOf(t24m));
  let t24k: XyConfig = baseCfg();
  t24k.keys = [mkKey(XyOp.TYPE_MACRO_STOP, 110, 1000, 2000)];
  check(items, '#103 type24 键盘 → 84 09 86', '84 09 86', streamOf(t24k));
  let t26m: XyConfig = baseCfg();
  const k26m: XyKey = mkKey(XyOp.TYPE_FIREKEY_CHANGE, 25, 1000, 2000);
  k26m.deltaTime1 = 10; k26m.deltaTime2 = 20; k26m.deltaTime3 = 30;
  t26m.keys = [k26m];
  check(items, '#103 type26 鼠标键 → 81 02 01 04 00 00 + 点 + 3×u16 累加',
    '81 02 01 04 00 00 D8 04 E8 03 0A 00 1E 00 3C 00', streamOf(t26m));
  checkNum(items, '#103 type26 鼠标键 count=1', 1, countOf(t26m));
  let t26k: XyConfig = baseCfg();
  const k26k: XyKey = mkKey(XyOp.TYPE_FIREKEY_CHANGE, 110, 1000, 2000);
  k26k.deltaTime1 = 10; k26k.deltaTime2 = 20; k26k.deltaTime3 = 30;
  t26k.keys = [k26k];
  check(items, '#103 type26 键盘 → F1 09 04 00 00 + 点 + 3×u16 累加',
    'F1 09 04 00 00 D8 04 E8 03 0A 00 1E 00 3C 00', streamOf(t26k));
  checkNum(items, '#103 type26 键盘 continue 跳过 d.b() → count=0', 0, countOf(t26k));
  let t27m: XyConfig = baseCfg();
  t27m.keys = [mkKey(XyOp.TYPE_MOBA_CANCEL, 25, 1000, 2000)];
  check(items, '#103 type27 鼠标键 K3（c.d(h)=false）无字节', '', streamOf(t27m));
  checkNum(items, '#103 type27 鼠标键 K3 count=1（d.b() 照常）', 1, countOf(t27m));
  let t27m5: XyConfig = baseCfg();
  t27m5.device.deviceType = 387; t27m5.device.versionMajor = 31; t27m5.device.versionMinor = 10; t27m5.device.versionGit = 496;
  t27m5.keys = [mkKey(XyOp.TYPE_MOBA_CANCEL, 25, 1000, 2000)];
  check(items, '#103 type27 鼠标键 K5 → 81 02 01 06 00 00 + 点',
    '81 02 01 06 00 00 D8 04 E8 03 F0 00', streamOf(t27m5));
  let t27k5: XyConfig = baseCfg();
  t27k5.device.deviceType = 387; t27k5.device.versionMajor = 31; t27k5.device.versionMinor = 10; t27k5.device.versionGit = 496;
  t27k5.keys = [mkKey(XyOp.TYPE_MOBA_CANCEL, 110, 1000, 2000)];
  check(items, '#103 type27 键盘 K5 → F1 09 06 00 00 + 点 + 公共尾 84 09 86',
    'F1 09 06 00 00 D8 04 E8 03 84 09 86 F0 00', streamOf(t27k5));
  // decode 不丢新类型（24/26 往返一致；27 K5 往返一致；K3 键盘 27 与 24 同形故解成 24 但字节一致）
  let rt24: XyConfig = baseCfg();
  rt24.keys = [mkKey(XyOp.TYPE_MACRO_STOP, 25, 1000, 2000)];
  const rt24d: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(rt24, SCREEN_MIN));
  check(items, '#103 type24 鼠标键 decode 回 type=24', '24', `${rt24d.keys.length > 0 ? rt24d.keys[0].type : -1}`);
  check(items, '#103 type24 鼠标键 decode→encode 一致', hex(XiaoyaoCodec.encode(rt24, SCREEN_MIN)),
    hex(XiaoyaoCodec.encode(rt24d, SCREEN_MIN)));
  let rt26: XyConfig = baseCfg();
  const rt26k: XyKey = mkKey(XyOp.TYPE_FIREKEY_CHANGE, 110, 1000, 2000);
  rt26k.deltaTime1 = 10; rt26k.deltaTime2 = 20; rt26k.deltaTime3 = 30;
  rt26.keys = [rt26k];
  const rt26d: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(rt26, SCREEN_MIN));
  check(items, '#103 type26 键盘 decode→encode 一致', hex(XiaoyaoCodec.encode(rt26, SCREEN_MIN)),
    hex(XiaoyaoCodec.encode(rt26d, SCREEN_MIN)));
  check(items, '#103 type26 decode 回三段延迟 10/20/30',
    '10/20/30', rt26d.keys.length > 0 ? `${rt26d.keys[0].deltaTime1}/${rt26d.keys[0].deltaTime2}/${rt26d.keys[0].deltaTime3}` : 'none');
  const rt27d: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(t27k5, SCREEN_MIN));
  rt27d.device = t27k5.device;
  check(items, '#103 type27 键盘 K5 decode→encode 一致（先回填设备档）', hex(XiaoyaoCodec.encode(t27k5, SCREEN_MIN)),
    hex(XiaoyaoCodec.encode(rt27d, SCREEN_MIN)));
  check(items, '#103 type27 K5 decode 保留 type=27', '27', `${rt27d.keys.length > 0 ? rt27d.keys[0].type : -1}`);


  // ══════════════ 独立复核阻断修复：B1/B2/B3/I1 ══════════════
  // B1 #104：keyCodeAt300 补 415-424 后，正向表 keyToDevice(180..189) 必须为 120..124,115..119
  const b1map: Array<string> = [];
  for (let c = 180; c <= 189; c++) {
    b1map.push(`${XiaoyaoCodec.keyToDevice(c)}`);
  }
  check(items, 'B1 keyToDevice(180..189)=120..124,115..119（keyCodeAt300 补齐反向表）',
    '120,121,122,123,124,115,116,117,118,119', b1map.join(','));
  check(items, 'B1 HjKeyCode.nameOf(176/177)=H1/H2（ajo.java:351-354）',
    'H1/H2', `${HjKeyCode.nameOf(176)}/${HjKeyCode.nameOf(177)}`);

  // #153 [高]：H1/H2（内部码 176/177）keyToDevice 为有符号值 -115/-116，写入 XyByteWriter.u8
  // 按 `v & 0xFF` 得到无符号 141/140；反查表 buildDeviceToKey 过去用未遮罩的负值建 key，
  // decode 侧 rd.u8() 读到的无符号 141/140 永远查不到 → 键丢失。断言 176/177 encode→decode→encode 全等。
  for (const h of [176, 177]) {
    const hCfg: XyConfig = baseCfg();
    hCfg.keys = [mkKey(XyOp.TYPE_NORMAL, h, 1000, 2000)];
    const hBytes: Uint8Array = XiaoyaoCodec.encode(hCfg, SCREEN_MIN);
    const hDec: XyConfig = XiaoyaoCodec.decode(hBytes);
    const hRt: Uint8Array = XiaoyaoCodec.encode(hDec, SCREEN_MIN);
    check(items, `#153 keyCode=${h}（H${h === 176 ? 1 : 2}）decode 回原键（不丢键）`,
      `${h}`, `${hDec.keys.length > 0 ? hDec.keys[0].keyCode : -1}`);
    check(items, `#153 keyCode=${h}（H${h === 176 ? 1 : 2}）encode→decode→encode 字节一致`,
      hex(hBytes), hex(hRt));
  }

  // B2 #100/#101：尾顺序 keys → supportFireSwitch → repeatClickSwitch → USB
  const bothTail: XyConfig = baseCfg();
  bothTail.keys = [mkKey(XyOp.TYPE_AUTO_CLICK, 110, 1000, 2000)];
  bothTail.keys[0].freq = 5;
  bothTail.repeatSwitch = 94;
  bothTail.supportFireSwitch = 94;
  check(items, 'B2 两尾同时存在：supportFireSwitch 尾在 repeatClickSwitch 尾之前',
    'C0 09 70 D8 04 E8 03 84 1A 84 84 1A 85', streamOf(bothTail));
  const bothDec: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(bothTail, SCREEN_MIN));
  check(items, 'B2 两尾 decode 回 supportFireSwitch=94 / repeatSwitch=94',
    '94/94', `${bothDec.supportFireSwitch}/${bothDec.repeatSwitch}`);
  check(items, 'B2 两尾 decode→encode 字节一致（顺序不漂移）', hex(XiaoyaoCodec.encode(bothTail, SCREEN_MIN)),
    hex(XiaoyaoCodec.encode(bothDec, SCREEN_MIN)));

  // B3 #102：type4/5/6 键盘键走同一 MOBA 分支（zc.java:349-352 case 3/4/5/6 共用）
  for (let mt = 4; mt <= 6; mt++) {
    const mobaCfg: XyConfig = baseCfg();
    const mobaKey: XyKey = mkKey(mt, 110, 1000, 2000);
    mobaKey.mobaController = 1;
    mobaKey.r = 100;
    mobaCfg.keys = [mobaKey];
    check(items, `B3 type${mt} 键盘 MOBA 分支字节与 type3 相同`,
      '87 09 01 00 D8 04 E8 03 2C 01', streamOf(mobaCfg));
    checkNum(items, `B3 type${mt} 键盘 MOBA count=1（无额外 +1）`, 1, countOf(mobaCfg));
  }

  // I1 #117：K5/K6/K7 方向静步尾多一个 82；decode 按设备 profile / 包头版本字节 4 消费
  const k5dir: XyConfig = baseCfg();
  k5dir.device.deviceType = 387;
  k5dir.device.versionMajor = 31; k5dir.device.versionMinor = 10; k5dir.device.versionGit = 496;
  k5dir.direction = mkDir();
  k5dir.direction.walkOn = 1;
  k5dir.direction.walkKey = 94;
  k5dir.motions = [mkMotion(1, 0)];
  k5dir.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  const k5dirBytes: Uint8Array = XiaoyaoCodec.encode(k5dir, SCREEN_MIN);
  check(items, 'I1 K5 方向盘+静步尾+额外 82+motion+键 字节（无提前消费）',
    '83 1A 07 16 04 02 60 03 4A 04 59 01 84 1A 82 82 82 D8 04 E8 03 2C 01 80 09 D8 04 E8 03 F0 00',
    hex(sub(k5dirBytes, XiaoyaoCodec.FIXED_LEN)));
  const k5dirNoArg: XyConfig = XiaoyaoCodec.decode(k5dirBytes);
  check(items, 'I1 K5 decode（不传 device，包头版本 4 兜底）→ motions=1 不是 2',
    '1/94/0', `${k5dirNoArg.motions.length}/${k5dirNoArg.direction !== null ? k5dirNoArg.direction.walkKey : -1}/${k5dirNoArg.unknownOps.length}`);
  k5dirNoArg.device = k5dir.device;
  check(items, 'I1 K5 decode→encode 逐字节一致（回填设备档）', hex(k5dirBytes),
    hex(XiaoyaoCodec.encode(k5dirNoArg, SCREEN_MIN)));
  const k5dirArg: XyConfig = XiaoyaoCodec.decode(k5dirBytes, k5dir.device);
  check(items, 'I1 K5 decode(bytes, device) 传 profile → motions=1 往返一致',
    `1/${hex(k5dirBytes) === hex(XiaoyaoCodec.encode(k5dirArg, SCREEN_MIN))}`,
    `${k5dirArg.motions.length}/${hex(k5dirBytes) === hex(XiaoyaoCodec.encode(k5dirArg, SCREEN_MIN))}`);
  const k5noWalk: XyConfig = baseCfg();
  k5noWalk.device.deviceType = 387;
  k5noWalk.device.versionMajor = 31; k5noWalk.device.versionMinor = 10; k5noWalk.device.versionGit = 496;
  k5noWalk.direction = mkDir();
  k5noWalk.direction.walkOn = 1;
  k5noWalk.direction.walkKey = 0;
  k5noWalk.motions = [mkMotion(1, 0)];
  k5noWalk.keys = [mkKey(XyOp.TYPE_NORMAL, 110, 1000, 2000)];
  const k5noWalkBytes: Uint8Array = XiaoyaoCodec.encode(k5noWalk, SCREEN_MIN);
  const k5noWalkDec: XyConfig = XiaoyaoCodec.decode(k5noWalkBytes, k5noWalk.device);
  check(items, 'I1 K5 无静步尾（walkKey=0）→ motions=1、decode→encode 一致',
    `1/true`, `${k5noWalkDec.motions.length}/${hex(k5noWalkBytes) === hex(XiaoyaoCodec.encode(k5noWalkDec, SCREEN_MIN))}`);

  return items;
}
