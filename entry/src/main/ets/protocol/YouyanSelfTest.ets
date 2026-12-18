/**
 * 幽眼 USB 协议自检（纯逻辑，不联网、不碰 USB；新基准 Android v1.30.3.3326）：
 * - 帧编码与 Android `z1/aia.java`（UsbPacket.a）逐字节比对（手算期望）；
 * - 切帧器：半包 / 粘包 / 垃圾字节重同步；
 * - 版本 / 压枪 / K5 压枪配置 / 随机点击 解析（`ais/aik/aij` 的偏移）；
 * - 新包 USB 命令负载（docs/31）与 `encodeParams` 强制 USB 画像（F0 00 尾）。
 */
import { XyConfig, XyDeviceProfile, XyKey } from './XiaoyaoModel';
import { XiaoyaoCodec } from './XiaoyaoCodec';
import {
  K5GunConfig, RandomState, YouyanBytes, YouyanCmd, YouyanConst, YouyanFrame, YouyanFrameReader, YouyanInputParser,
  YouyanProtocol, YouyanVersion
} from './YouyanProtocol';
import { HjInputEvent } from './HjProtocol';

export class YouyanTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

function equal(items: Array<YouyanTestItem>, name: string, expected: string, actual: string): void {
  const it: YouyanTestItem = new YouyanTestItem();
  it.name = name;
  it.expected = expected;
  it.actual = actual;
  it.pass = expected === actual;
  items.push(it);
}

function hex(data: Uint8Array): string {
  return YouyanBytes.hex(data);
}

export function runYouyanSelfTest(): Array<YouyanTestItem> {
  const items: Array<YouyanTestItem> = [];

  // 1) 帧格式：主版本读包 (2,80) 空负载 → 10 字节
  //    手算：total=10(0x0A) 00 | 02 02 | E3 E3 | inner=6(0x06) 00 | 02 50
  equal(items, '帧：读主版本 (2,80) 空负载 = 0A 00 02 02 E3 E3 06 00 02 50',
    '0A 00 02 02 E3 E3 06 00 02 50', hex(YouyanProtocol.readMainVersion()));

  // 2) ReportMode (1,2) 1 字节：total=11(0x0B)、inner=7
  equal(items, '帧：ReportMode (1,2) mode=1 = 0B 00 02 02 E3 E3 07 00 01 02 01',
    '0B 00 02 02 E3 E3 07 00 01 02 01', hex(YouyanProtocol.reportMode(1)));

  // 3) 压枪 4 档 (1,17)：data=01 02 03 04 → total=14(0x0E)、inner=10(0x0A)
  equal(items, '帧：写压枪 D4 (1,17) 01 02 03 04',
    '0E 00 02 02 E3 E3 0A 00 01 11 01 02 03 04',
    hex(YouyanProtocol.writeGun([1, 2, 3, 4])));

  // 4) 宏 (1,18)：slot=0 + bytes AA BB → data=00 AA BB → total=13(0x0D)、inner=9
  equal(items, '帧：写宏 (1,18) slot=0 AA BB',
    '0D 00 02 02 E3 E3 09 00 01 12 00 AA BB',
    hex(YouyanProtocol.writeMacro(0, new Uint8Array([0xAA, 0xBB]))));

  // 5) 参数包 (1,16)：payload 2 字节 DE AD
  equal(items, '帧：写映射参数 (1,16) DE AD',
    '0C 00 02 02 E3 E3 08 00 01 10 DE AD',
    hex(YouyanProtocol.writeParams(new Uint8Array([0xDE, 0xAD]))));

  // 6) 新包 USB 命令负载（逐字节来自 z1/aia 子类构造）
  equal(items, '工作间隔写 (1,3) v=20 → 0B 00 02 02 E3 E3 07 00 01 03 14',
    '0B 00 02 02 E3 E3 07 00 01 03 14', hex(YouyanProtocol.writeWorkInterval(20)));
  equal(items, '鼠标工作间隔写 (1,4) v=16 → … 01 04 10',
    '0B 00 02 02 E3 E3 07 00 01 04 10', hex(YouyanProtocol.writeMouseWorkInterval(16)));
  equal(items, '读工作间隔 (1,5) → … 01 05', '0A 00 02 02 E3 E3 06 00 01 05',
    hex(YouyanProtocol.readWorkInterval()));
  equal(items, '读鼠标工作间隔 (1,6) → … 01 06', '0A 00 02 02 E3 E3 06 00 01 06',
    hex(YouyanProtocol.readMouseWorkInterval()));
  equal(items, '回中延迟 (1,20) ms=250 → 0E 00 02 02 E3 E3 0A 00 01 14 FA 00 00 00',
    '0E 00 02 02 E3 E3 0A 00 01 14 FA 00 00 00', hex(YouyanProtocol.writeMouseResetTime(250)));
  equal(items, '随机点击 (1,28) 值=30 → 18 00 02 02 E3 E3 14 00 01 1C 00 00 00 00 01 01 01 01 01 01 1E 01 01 01',
    '18 00 02 02 E3 E3 14 00 01 1C 00 00 00 00 01 01 01 01 01 01 1E 01 01 01',
    hex(YouyanProtocol.writeRandomDelta(30)));
  equal(items, '音频开关写 (4,117) v=1 → 0B 00 02 02 E3 E3 07 00 04 75 01',
    '0B 00 02 02 E3 E3 07 00 04 75 01', hex(YouyanProtocol.writeAudioSwitch(1)));
  equal(items, '读音频开关 (4,118) → 0A 00 02 02 E3 E3 06 00 04 76',
    '0A 00 02 02 E3 E3 06 00 04 76', hex(YouyanProtocol.readAudioSwitch()));
  equal(items, '音频反向写 (4,119) v=1 → 0B 00 02 02 E3 E3 07 00 04 77 01',
    '0B 00 02 02 E3 E3 07 00 04 77 01', hex(YouyanProtocol.writeAudioReverse(1)));
  equal(items, '麦克风音量写 (4,121) v=5 → 0B 00 02 02 E3 E3 07 00 04 79 05',
    '0B 00 02 02 E3 E3 07 00 04 79 05', hex(YouyanProtocol.writeMicVolume(5)));
  equal(items, '场景 (1,39) i=3 → (3<<4)|1=0x31 → … 01 27 31',
    '0B 00 02 02 E3 E3 07 00 01 27 31', hex(YouyanProtocol.writeScene(3)));
  equal(items, '读 flash 日志长度 (2,81) → 0A 00 02 02 E3 E3 06 00 02 51',
    '0A 00 02 02 E3 E3 06 00 02 51', hex(YouyanProtocol.readFlashLogLen()));
  equal(items, '读 flash 日志 (2,82) addr=0 len=16 → … 02 52 00 00 00 00 10 00 00 00',
    '12 00 02 02 E3 E3 0E 00 02 52 00 00 00 00 10 00 00 00', hex(YouyanProtocol.readFlashLog(0, 16)));

  // K5 压枪配置（ags: 7 字节 [index, isSupport, isRepeat, power0..2]）
  equal(items, 'K5 压枪写 (1,17) 7 字节 idx=1 sup=1 rep=0 powers=10/20/30',
    '10 00 02 02 E3 E3 0C 00 01 11 01 01 00 0A 14 1E',
    hex(YouyanProtocol.writeK5GunConfig(1, 1, 0, 10, 20, 30)));
  equal(items, 'K5 读压枪配置 (1,21) index=2 → 0B 00 02 02 E3 E3 07 00 01 15 02',
    '0B 00 02 02 E3 E3 07 00 01 15 02', hex(YouyanProtocol.readK5GunConfig(2)));

  // 7) 帧解析：读主版本
  const f1: YouyanFrame | null = YouyanProtocol.parseFrame(YouyanProtocol.readMainVersion());
  equal(items, '解析：主版本帧 cmd=250 / data 空', '250|0',
    f1 === null ? 'null' : `${f1.cmd().toString(16)}|${f1.data.length}`);

  // 8) 主版本解析（ais：data[0]=img, data[1]=v0, data[2]=v1, data[3..4]=git LE）
  const ver: YouyanVersion = YouyanProtocol.parseMainVersion(new Uint8Array([0x13, 8, 5, 0x74, 0x03]));
  equal(items, '解析：主版本 img=19 / 8.5.884', '19|8.5.884', `${ver.image}|${ver.text()}`);
  equal(items, '解析：主版本 data 不足 → 未知', '未知', YouyanProtocol.parseMainVersion(new Uint8Array([1, 2])).text());

  // 9) 升级器版本（aiy：data[0]==2 时取 data[1..2] LE）
  equal(items, '解析：升级器版本 data[0]=2 / data[1..2]=2C 01 → 300', '300',
    `${YouyanProtocol.parseUpdaterVersion(new Uint8Array([2, 0x2C, 0x01]))}`);
  equal(items, '解析：升级器版本 data[0]!=2 → 0', '0',
    `${YouyanProtocol.parseUpdaterVersion(new Uint8Array([1, 0x2C, 0x01]))}`);

  // 10) 压枪 4 档 / 当前档（aiu/aiv）
  equal(items, '解析：压枪 4 档 data=10 20 30 40', '16,32,48,64',
    YouyanProtocol.parseGun(new Uint8Array([16, 32, 48, 64])).join(','));
  equal(items, '解析：当前压枪档 data[0]=2', '2', `${YouyanProtocol.parseGunIndex(new Uint8Array([2]))}`);

  // 11) K5 压枪配置响应（aik）
  const k5c: K5GunConfig | null = YouyanProtocol.parseK5GunConfig(new Uint8Array([1, 1, 0, 10, 20, 30]));
  equal(items, '解析：K5 压枪配置 idx=1 sup=1 rep=0 p=10/20/30', '1|1|0|10|20|30',
    k5c === null ? 'null' : `${k5c.index}|${k5c.isSupport}|${k5c.isRepeat}|${k5c.power0}|${k5c.power1}|${k5c.power2}`);
  equal(items, '解析：K5 压枪配置 data 不足 6 → null', 'null',
    `${YouyanProtocol.parseK5GunConfig(new Uint8Array([1, 2, 3]))}`);

  // 12) 随机点击响应（aij）：a[10]=值、a[13]>=5 → testing
  const rnd: Uint8Array = new Uint8Array(16);
  rnd[10] = 30;
  rnd[13] = 5;
  const rs: RandomState | null = YouyanProtocol.parseRandomState(rnd);
  equal(items, '解析：随机点击 a[10]=30 / a[13]=5→true', '30|true',
    rs === null ? 'null' : `${rs.value}|${rs.testing}`);
  equal(items, '解析：随机点击 data<14 → null', 'null',
    `${YouyanProtocol.parseRandomState(new Uint8Array(10))}`);

  // 13) flash 日志长度（aig：u32 LE @0，ajz.b(a,0)）
  equal(items, '解析：flash 长度 data=00 02 01 00 → 66048（u32 LE）', '66048',
    `${YouyanProtocol.parseFlashLogLen(new Uint8Array([0x00, 0x02, 0x01, 0x00]))}`);

  // 14) 切帧：半包
  const reader: YouyanFrameReader = new YouyanFrameReader();
  const full: Uint8Array = YouyanProtocol.writeGun([5, 6, 7, 8]);
  const partA: Array<YouyanFrame> = reader.feed(full.slice(0, 6));
  equal(items, '切帧：半包（前 6 字节）→ 0 帧，pending=6', '0|6', `${partA.length}|${reader.pending()}`);
  const partB: Array<YouyanFrame> = reader.feed(full.slice(6));
  equal(items, '切帧：补齐后 → 1 帧，cmd=111，data=05 06 07 08', '1|111|05 06 07 08',
    partB.length === 0 ? '0' : `${partB.length}|${partB[0].cmd().toString(16)}|${hex(partB[0].data)}`);

  // 15) 切帧：粘包（两帧一次喂入）
  const a: Uint8Array = YouyanProtocol.reportMode(0);
  const b: Uint8Array = YouyanProtocol.readGun();
  const two: Uint8Array = new Uint8Array(a.length + b.length);
  two.set(a, 0);
  two.set(b, a.length);
  const r2: Array<YouyanFrame> = new YouyanFrameReader().feed(two);
  equal(items, '切帧：粘包两帧 → 2 帧 / 102 与 115', '2|102|115',
    r2.length === 2 ? `${r2.length}|${r2[0].cmd().toString(16)}|${r2[1].cmd().toString(16)}` : `${r2.length}`);

  // 16) 切帧：垃圾字节 + 重同步
  const dirty: Uint8Array = new Uint8Array(3 + full.length);
  dirty[0] = 0xAA;
  dirty[1] = 0xBB;
  dirty[2] = 0x00;
  dirty.set(full, 3);
  const r3: YouyanFrameReader = new YouyanFrameReader();
  const f3: Array<YouyanFrame> = r3.feed(dirty);
  equal(items, '切帧：垃圾 3 字节后重同步 → 1 帧，丢弃 3', '1|3',
    `${f3.length}|${r3.droppedBytes()}`);

  // 16.1) 真机 D4 回包帧头：第 2 字节 0x02、第 3 字节 0x00（请求帧是 02 02）
  const d4VerFrame: Uint8Array = new Uint8Array([15, 0, 2, 0, 227, 227, 11, 0, 2, 80, 1, 8, 9, 0, 1]);
  const d4Ver: YouyanFrame | null = YouyanProtocol.parseFrame(d4VerFrame);
  equal(items, '真机 D4 回包帧头 02 00：parseFrame 成功 / cmd=250 / 主版本 8.9.256', '250|8.9.256',
    d4Ver === null ? 'null' : `${d4Ver.cmd().toString(16)}|${YouyanProtocol.parseMainVersion(d4Ver.data).text()}`);
  const d4Reader: YouyanFrameReader = new YouyanFrameReader();
  const d4Frames: Array<YouyanFrame> = d4Reader.feed(d4VerFrame);
  equal(items, '真机 D4 回包帧头 02 00：切帧器识别 1 帧 / pending=0', '1|0',
    `${d4Frames.length}|${d4Reader.pending()}`);

  // 17) encodeParams 强制 USB 画像（deviceType=259）→ 末尾 F0 00
  const cfg: XyConfig = new XyConfig();
  cfg.device.deviceType = 3;
  const blob: Uint8Array | null = YouyanProtocol.encodeParams(cfg, 1080);
  equal(items, 'encodeParams：强制 deviceType=259', '259', `${cfg.device.deviceType}`);
  equal(items, 'encodeParams：空映射编码末尾 F0 00', 'F0 00',
    blob === null ? 'null' : hex(blob.slice(blob.length - 2)));

  // 18) 常量：D4=259 / K5=387 / K6=388 / New K5=389；USB 宏槽 10；GUN_GROUPS=4
  equal(items, '常量：259|387|388|389 / 10 / 4', '259|387|388|389|10|4',
    `${YouyanConst.DEVICE_TYPE_USB}|${YouyanConst.DEVICE_TYPE_K5}|${YouyanConst.DEVICE_TYPE_K6}|` +
      `${YouyanConst.DEVICE_TYPE_NEW_K5}|${YouyanConst.K5_MACRO_SLOTS}|${YouyanConst.GUN_GROUPS}`);

  // 18b) 新包头版本字节（`zh`/`zb.java`）：BLE 恒 2；USB ≥8.10.10 → 3；K5 ≥31.10.496 或 K6/K7 ≥31.10.178 → 4
  const d1: XyDeviceProfile = new XyDeviceProfile();
  d1.deviceType = 6; d1.versionMajor = 8; d1.versionMinor = 5; d1.versionGit = 884;
  equal(items, '包头版本字节：K3 BLE 8.5.884 → 2', '2', `${XiaoyaoCodec.headerVersion(d1)}`);
  const d2: XyDeviceProfile = new XyDeviceProfile();
  d2.deviceType = 387; d2.versionMajor = 30; d2.versionMinor = 8; d2.versionGit = 100;
  equal(items, '包头版本字节：K5 USB 30.8.100 → 3', '3', `${XiaoyaoCodec.headerVersion(d2)}`);
  const d3: XyDeviceProfile = new XyDeviceProfile();
  d3.deviceType = 387; d3.versionMajor = 31; d3.versionMinor = 10; d3.versionGit = 496;
  equal(items, '包头版本字节：K5 USB 31.10.496 → 4', '4', `${XiaoyaoCodec.headerVersion(d3)}`);
  const d4: XyDeviceProfile = new XyDeviceProfile();
  d4.deviceType = 388; d4.versionMajor = 31; d4.versionMinor = 10; d4.versionGit = 178;
  equal(items, '包头版本字节：K6 USB 31.10.178 → 4', '4', `${XiaoyaoCodec.headerVersion(d4)}`);
  const d5: XyDeviceProfile = new XyDeviceProfile();
  d5.deviceType = 259; d5.versionMajor = 8; d5.versionMinor = 5; d5.versionGit = 884;
  equal(items, '包头版本字节：D4 USB 8.5.884（<8.10.10）→ 2', '2', `${XiaoyaoCodec.headerVersion(d5)}`);

  // 18c) K5/K6/K7 的连发周期公式（新包 zc.java）：(50-freq)*5；其它设备用旧公式
  const fk: XyKey = new XyKey();
  fk.freq = 5;
  equal(items, '连发周期：K5 freq=5 → (50-5)*5=225', '225', `${XiaoyaoCodec.freqByte(d2, fk)}`);
  equal(items, '连发周期：K3 freq=5 → 旧公式 112', '112', `${XiaoyaoCodec.freqByte(d1, fk)}`);
  equal(items, 'type20 周期：K5 → 225 / K3 → 10', '225|10',
    `${XiaoyaoCodec.repeatFreqByte(d2, fk)}|${XiaoyaoCodec.repeatFreqByte(d1, fk)}`);
  const d6: XyDeviceProfile = new XyDeviceProfile();
  d6.deviceType = 389;
  equal(items, 'isK5K6K7：387/388/389 → true，6/259 → false', 'true|true|true|false|false',
    `${XiaoyaoCodec.isK5K6K7(d2)}|${XiaoyaoCodec.isK5K6K7(d4)}|${XiaoyaoCodec.isK5K6K7(d6)}|` +
      `${XiaoyaoCodec.isK5K6K7(d1)}|${XiaoyaoCodec.isK5K6K7(d5)}`);

  // 20) USB 输入事件 (1,1 air) 解析
  const inParser: YouyanInputParser = new YouyanInputParser();
  const evs: Array<HjInputEvent> = [];
  const kf: Uint8Array = new Uint8Array(14);
  kf[8] = 4; // HID usage 4 → A
  inParser.parse(kf, evs, false);
  equal(items, 'USB 输入：usage 4 → A(107) 按下', '107|1',
    evs.length === 0 ? 'none' : `${evs[0].code}|${evs[0].action}`);
  evs.length = 0;
  const mf: Uint8Array = new Uint8Array(14);
  mf[0] = 1; // 鼠标左键
  mf[2] = 5; // dx=5 (data[2] low, data[1] high)
  inParser.parse(mf, evs, false);
  equal(items, 'USB 输入：鼠标左键(25) 按下 + dx=5', '25|1|dx5',
    evs.length < 2 ? 'none' : `${evs[0].code}|${evs[0].action}|${evs[1].x === 5 ? 'dx5' : 'dx?'}`);
  // 同一帧里 usage 4 消失 → A 抬起也应在这次 diff 里发出（Android air.c 的 HashSet 差分）
  let sawReleaseA: boolean = false;
  for (let i = 0; i < evs.length; i++) {
    if (evs[i].code === 107 && evs[i].action === 0) {
      sawReleaseA = true;
    }
  }
  equal(items, 'USB 输入：usage 帧变 0 → A(107) 抬起', 'true', `${sawReleaseA}`);
  evs.length = 0;
  const mf2: Uint8Array = new Uint8Array(14); // 再发全 0：无状态变化 → 不应重复发事件
  inParser.parse(mf2, evs, false);
  equal(items, 'USB 输入：再发全 0 帧 → 只补发左键(25)抬起，不重复键盘', '1|25|0',
    evs.length !== 1 ? `${evs.length}` : `${evs.length}|${evs[0].code}|${evs[0].action}`);

  // 19) 超长数据抛错（防御上限）
  let thrown: boolean = false;
  try {
    YouyanProtocol.buildCmd(YouyanCmd.PARAMS, new Uint8Array(YouyanConst.DATA_MAX_LEN + 1));
  } catch (e) {
    thrown = true;
  }
  equal(items, '防御：data > 4086 抛错', 'true', `${thrown}`);

  return items;
}
