/**
 * 幽眼 USB 协议层（新基准 Android v1.30.3.3326；旧类名见 docs/28-android-1.30.3.3326-diff）。
 *
 * 一手依据（`re/android/jadx/sources/z1/`，唯一协议基准）：
 * - 帧：`aia`（UsbPacket.a）、`aft`（Command）、`afz`（UsbConnectionStrategy 切帧）、`aiz`（UsbParser 取 data）、
 *       `ajb`（UsbParserManager 按 cmd 分发）；
 * - USB 设备三条链路（`afv` HJUsbDeviceConnection 构造）：
 *   · `afs`（AccessoryCommunicator, USB AOA）：D4 幽眼 → deviceType=259（`HJDevice(afv)`）；
 *   · `afx`（HostCommunicator, USB Host bulk）：K5 → 387（IC 20）、K6 → 388（PID 19254, IC 22）、
 *     New K5 → 389（PID 19255, IC 23）；三者共用 `afz` 帧格式（`aia`，E3E3 + 外层 4 字节）。
 * - 策略：D4 用 `afz`；K5/New K5 用 `aga`（UsbK5Strategy）；K6 用 `agb`（UsbK6Strategy，继承 aga）；K7 `agc`。
 * - 包/解析类（新包）：见各常量注释；旧包（1.30.2）类名→新名映射见 docs/28-android-1.30.3.3326-diff §4。
 * - iOS K5 的 USB/MFi 命令与这里的新包命令号是同一组字节（如 1,3/1,4/1,20/1,28/1,29/4,117..），
 *   但新包写得更完整（含音频反向 4,119/4,120、麦克风 4,121/4,122、屏幕方向 1,64/1,65、屏幕缩放 1,66/1,67 等）。
 *
 * 帧格式（与 Android `aia.UsbPacket.a()` 逐字节一致）：
 *   [0..1] totalLen u16 LE = 内层长度 + 4（含 2+2 外头）
 *   [2..3] 02 02
 *   [4..5] E3 E3
 *   [6..7] innerLen u16 LE = data.length + 6（含 E3E3 + len + cmd1 + cmd2）
 *   [8]    cmd1   [9] cmd2   [10..] data
 */
import { XyConfig, XyDeviceProfile } from './XiaoyaoModel';
import { XiaoyaoCodec, XyEncodeLimits } from './XiaoyaoCodec';
import { HjEventKind, HjInputEvent } from './HjProtocol';
import { HjKeyCode, K } from './HjKeyEvent';

/** 帧与协议常量（全部来自 Android 一手源码 1.30.3.3326 或 iOS 反汇编，见文件头） */
export class YouyanConst {
  /** D4（USB AOA Accessory）：`HJDevice(afv)` 固定 259 = 3 | 256（`isUsbDevice()` 看 256 位） */
  static readonly DEVICE_TYPE_USB: number = 259;
  /** K5（USB Host） */
  static readonly DEVICE_TYPE_K5: number = 387;
  /** K6（USB Host，PID 19254） */
  static readonly DEVICE_TYPE_K6: number = 388;
  /** New K5（USB Host，PID 19255） */
  static readonly DEVICE_TYPE_NEW_K5: number = 389;
  /** USB Host 产品 ID → 型号（`afv.java` 构造：19254→K6、19255→New K5、否则 K5） */
  static readonly PID_K6: number = 19254;
  static readonly PID_NEW_K5: number = 19255;
  /** USB Host 接口：class 255 / subclass 241 / protocol 1（`afx.a(UsbDevice)` 匹配条件） */
  static readonly IFACE_CLASS: number = 255;
  static readonly IFACE_SUBCLASS: number = 241;
  static readonly IFACE_PROTOCOL: number = 1;
  /** USB 设备尾两个常量字节（`abw` 旧包 / 新包 `yv`：isUsbDevice() → F0 00） */
  static readonly USB_TAIL_BYTES: Array<number> = [240, 0];
  /** 外层头长度：[totalLen u16][02 02]（`aia.a()` 的 `this.b + 4`） */
  static readonly OUTER_HEAD_LEN: number = 4;
  /** 内层头长度：E3 E3 + innerLen u16 + cmd1 + cmd2（`aia` 构造的 `bArr.length + 6`） */
  static readonly INNER_HEAD_LEN: number = 6;
  /** 最小帧：无负载 = 10 字节 */
  static readonly FRAME_MIN_LEN: number = 10;
  /** 防御上限（Android 未定义；USB 无 291 的 BLE 上限，编码缓冲 300、宏 ≤300，给足余量） */
  static readonly FRAME_MAX_LEN: number = 4096;
  /** 数据区最大长度 */
  static readonly DATA_MAX_LEN: number = 4086;
  static readonly MARK: number = 0xE3;
  static readonly VER: number = 0x02;
  /** 幽眼宏槽位上限：新包 `acx.java:32` `MACRO_KEY_LIMIT = isUsbDevice() ? 10 : 5`（USB 设备 10 槽） */
  static readonly K5_MACRO_SLOTS: number = 10;
  /** 压枪档数：Android `agg.a[0..3]`（4 组） */
  static readonly GUN_GROUPS: number = 4;
  /** K5 每档压枪值的个数（power0..2） */
  static readonly K5_GUN_POWERS: number = 3;
  /**
   * USB 可发送 payload 上限：Android 1.30.3.3326 `z1/yv.java:104` 用 `aaj(500)`（K6K7=1000）
   * 顺序缓冲；旧包的 300 已过期，会误拦合法大包（docs/34 §14 S7，本轮按新基准修正）。
   */
  static readonly USB_PAYLOAD_MAX: number = 500;
  /** USB K6/K7 的整包缓冲：Android 1.30.3.3326 `z1/yv.java:104` `f.isK6K7() ? 1000 : 500` */
  static readonly USB_K6_PAYLOAD_MAX: number = 1000;
  /** USB 单宏字节上限：Android 1.30.3.3326 `z1/yx.java:41` 的 `aaj(500)`（BLE 才是 250） */
  static readonly USB_MACRO_BYTES_MAX: number = 500;
}

/** 命令号 = (cmd1 << 8) | cmd2（`z1/aft.java` 的 `Command[a:b]`；十进制 (c1,c2) 即 wire `c1 c2`） */
export class YouyanCmd {
  // ── 通用 / D4（afz，旧包同名类）──
  static readonly KEY_MOUSE: number = 0x0101; // (1,1)  KeyMouseParser → `air`
  static readonly REPORT_MODE: number = 0x0102; // (1,2)  ReportModePacket `aho`
  static readonly WRITE_WORK_INTERVAL: number = 0x0103; // (1,3)  ReqDeviceWorkIntervalPacket `ahr`
  static readonly WRITE_MOUSE_WORK_INTERVAL: number = 0x0104; // (1,4) ReqMouseWorkIntervalPacket `aht`
  static readonly READ_WORK_INTERVAL: number = 0x0105; // (1,5)  ReadDeviceWorkIntervalPacket `ahg` → 响应 `ait`
  static readonly READ_MOUSE_WORK_INTERVAL: number = 0x0106; // (1,6) ReadMouseWorkIntervalPacket `ahk` → 响应 `aiw`
  static readonly PARAMS: number = 0x0110; // (1,16) ParamsPacket `ahd`（负载 = `XiaoyaoCodec.encode`）
  static readonly GUN: number = 0x0111; // (1,17) GunPacket `agp`（D4 4B）/ K5GunPacket `ags`（7B）
  static readonly MACRO: number = 0x0112; // (1,18) MacroPacket `agz`（[slot]+宏字节）
  static readonly MOUSE_RESET: number = 0x0114; // (1,20) MouseViewResetTimePacket `ahb`（[v0,v1,v2,0]）
  static readonly READ_GUN: number = 0x0115; // (1,21) ReadGunPacket `ahi`（空）/ K5ReadGunPacket `agu`（+index）
  static readonly READ_GUN_INDEX: number = 0x0117; // (1,23) ReadGunIndexPacket `ahh`
  static readonly SUPPORT_MODE: number = 0x011A; // (1,26) K5SupportModePacket `agx`
  static readonly RANDOM_DELTA: number = 0x011C; // (1,28) ReqRandomPacket `ahv`（16B 模板，见 buildRandom）
  static readonly READ_RANDOM: number = 0x011D; // (1,29) ReadRandomPacket `ahm` → 响应 `aij`
  static readonly CURSOR: number = 0x011E; // (1,30) K5CursorParser `aie`（响应）
  static readonly CURSOR_STATE: number = 0x011F; // (1,31) K5CursorStateParser `aif`（响应）
  static readonly SCREEN_ROTATION: number = 0x0120; // (1,32) ScreenRotationPacket `ahx`
  static readonly K5_FOUR_SUP: number = 0x0121; // (1,33) K5FourSupPacket `agr`
  static readonly K5_AI_MODE: number = 0x0122; // (1,34) K5AIModePacket `agq`
  static readonly K5_SUP_FORCE: number = 0x0123; // (1,35) K5SupForceParser `ail`（响应）
  static readonly K5_REQ_FORCE: number = 0x0124; // (1,36) K5ReqForcePacket `agw`
  static readonly K5_REQ_AUTO_CLICK: number = 0x0125; // (1,37) K5ReqAutoClickPacket `agv`
  static readonly K5_GUNDOWN_ENABLE: number = 0x0126; // (1,38) K5GundownEnablePacket `agt`
  static readonly SCENE: number = 0x0127; // (1,39) ScenePacket `ahw`（(i<<4)|1）
  static readonly K6_READ_SPEED: number = 0x0128; // (1,40) K6ReadSpeedPacket `agy`
  static readonly REQ_ORI: number = 0x0140; // (1,64) ReqOriPacket `ahu`
  static readonly READ_ORI: number = 0x0141; // (1,65) ReadOriPacket `ahl` → 响应 `aii`
  static readonly SCREEN_SCALE: number = 0x0142; // (1,66) ScreenScalePacket `ahy`
  static readonly READ_SCREEN_SCALE: number = 0x0143; // (1,67) ReadScreenScalePacket `ahn`
  static readonly MAIN_VERSION: number = 0x0250; // (2,80) MainVersionPacket `aha` → 响应 `ais`
  static readonly FLASH_LOG_LEN: number = 0x0251; // (2,81) FlashLogLenPacket `agn` → 响应 `aig`
  static readonly FLASH_LOG: number = 0x0252; // (2,82) FlashLogPacket `ago` → 响应 `aih`
  static readonly CHANGE_IMG: number = 0x0351; // (3,81) ChangeImgPacket `agl`
  static readonly DFU_START: number = 0x0353; // (3,83) DFUStartPakcet `agm`
  static readonly DFU_INDEX: number = 0x0354; // (3,84) DfuIndexParser `aib` / OadPacket `ahc`
  static readonly UPDATER_VERSION: number = 0x0355; // (3,85) UpdaterVersionPacket `ahz` → 响应 `aiy`
  static readonly REQ_AUDIO: number = 0x0475; // (4,117) ReqAudioPacket `ahp`
  static readonly READ_AUDIO: number = 0x0476; // (4,118) ReadAudioPacket `ahe` → 响应 `aid`
  static readonly REQ_AUDIO_REVERSE: number = 0x0477; // (4,119) ReqAudioReversePacket `ahq`
  static readonly READ_AUDIO_REVERSE: number = 0x0478; // (4,120) ReadAudioReversePacket `ahf` → 响应 `aim`
  static readonly REQ_MIC_VOLUME: number = 0x0479; // (4,121) ReqMicVolumPacket `ahs`
  static readonly READ_MIC_VOLUME: number = 0x047A; // (4,122) ReadMicVolumePacket `ahj` → 响应 `aio`
}

/** 一个已切出的帧（cmd1/cmd2 + data） */
export class YouyanFrame {
  cmd1: number = 0;
  cmd2: number = 0;
  data: Uint8Array = new Uint8Array(0);

  cmd(): number {
    return (this.cmd1 << 8) | this.cmd2;
  }
}

/** 主版本（`akj.MainVersionParser`：data[0]=img、data[1]=v0、data[2]=v1、data[3..4]=git u16 LE） */
export class YouyanVersion {
  image: number = -1;
  major: number = -1;
  minor: number = -1;
  git: number = -1;

  text(): string {
    return this.major < 0 ? '未知' : `${this.major}.${this.minor}.${this.git}`;
  }
}

/** 小端读写工具（避免在业务里散落位移） */
export class YouyanBytes {
  static u16(data: Uint8Array, off: number): number {
    if (off < 0 || off + 1 >= data.length) {
      return -1;
    }
    return data[off] | (data[off + 1] << 8);
  }

  static u32(data: Uint8Array, off: number): number {
    if (off < 0 || off + 3 >= data.length) {
      return -1;
    }
    return (data[off] | (data[off + 1] << 8) | (data[off + 2] << 16)) + data[off + 3] * 0x1000000;
  }

  static hex(data: Uint8Array): string {
    let s: string = '';
    for (let i = 0; i < data.length; i++) {
      const h: string = data[i].toString(16).toUpperCase();
      s += (h.length < 2 ? '0' + h : h) + (i === data.length - 1 ? '' : ' ');
    }
    return s;
  }
}

/** 帧编码/切帧/包构造/解析（纯函数，不碰传输层） */
export class YouyanProtocol {
  // ──────────────────────────────────────── 帧

  /** 构造一整帧（与 `akf.UsbPacket.a()` 逐字节一致） */
  static buildFrame(cmd1: number, cmd2: number, data: Uint8Array): Uint8Array {
    if (data.length > YouyanConst.DATA_MAX_LEN) {
      throw new Error(`幽眼数据过长：${data.length} > ${YouyanConst.DATA_MAX_LEN}`);
    }
    const innerLen: number = data.length + YouyanConst.INNER_HEAD_LEN;
    const total: number = innerLen + YouyanConst.OUTER_HEAD_LEN;
    const out: Uint8Array = new Uint8Array(total);
    out[0] = total & 0xFF;
    out[1] = (total >> 8) & 0xFF;
    out[2] = YouyanConst.VER;
    out[3] = YouyanConst.VER;
    out[4] = YouyanConst.MARK;
    out[5] = YouyanConst.MARK;
    out[6] = innerLen & 0xFF;
    out[7] = (innerLen >> 8) & 0xFF;
    out[8] = cmd1 & 0xFF;
    out[9] = cmd2 & 0xFF;
    for (let i = 0; i < data.length; i++) {
      out[10 + i] = data[i];
    }
    return out;
  }

  /** 构造命令帧（cmd = (c1 << 8) | c2） */
  static buildCmd(cmd: number, data: Uint8Array = new Uint8Array(0)): Uint8Array {
    return YouyanProtocol.buildFrame((cmd >> 8) & 0xFF, cmd & 0xFF, data);
  }

  /** 校验并解析一整帧（buf 必须以帧头开始且长度 = totalLen）；失败返回 null */
  static parseFrame(buf: Uint8Array): YouyanFrame | null {
    if (buf.length < YouyanConst.FRAME_MIN_LEN) {
      return null;
    }
    const total: number = YouyanBytes.u16(buf, 0);
    if (total < YouyanConst.FRAME_MIN_LEN || total > YouyanConst.FRAME_MAX_LEN || buf.length < total) {
      return null;
    }
    // Android afz.a 只按 total 切帧、不看 [2]/[3]；真机回包 [2]=2,[3]=0 已证实。
    // 不用请求帧的 02 02 去校验回包（K5 等回包字节未证），只保留 E3 E3 + 长度一致性作为重同步校验。
    if (buf[4] !== YouyanConst.MARK || buf[5] !== YouyanConst.MARK) {
      return null;
    }
    const innerLen: number = YouyanBytes.u16(buf, 6);
    if (innerLen !== total - YouyanConst.OUTER_HEAD_LEN) {
      return null;
    }
    const f: YouyanFrame = new YouyanFrame();
    f.cmd1 = buf[8];
    f.cmd2 = buf[9];
    f.data = buf.slice(10, total);
    return f;
  }

  // ──────────────────────────────────────── 通用 / D4 包

  /** 读主版本（2,80） */
  static readMainVersion(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.MAIN_VERSION);
  }

  /** 读升级器版本（3,85） */
  static readUpdaterVersion(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.UPDATER_VERSION);
  }

  /** 上报/连接模式（1,2，`aho` 1 字节；0=HID，1=配置） */
  static reportMode(mode: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.REPORT_MODE, new Uint8Array([mode & 0xFF]));
  }

  /** 写映射参数（1,16；payload 即 `XiaoyaoCodec.encode` 的字节，USB 画像含 F0 00 尾） */
  static writeParams(payload: Uint8Array): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.PARAMS, payload);
  }

  /** 写压枪 4 档力度（1,17 D4 `agp`：4 字节 = 4 组力度） */
  static writeGun(values: Array<number>): Uint8Array {
    const data: Uint8Array = new Uint8Array(YouyanConst.GUN_GROUPS);
    for (let i = 0; i < YouyanConst.GUN_GROUPS; i++) {
      data[i] = i < values.length ? (values[i] & 0xFF) : 0;
    }
    return YouyanProtocol.buildCmd(YouyanCmd.GUN, data);
  }

  /** 读压枪 4 档力度（1,21 D4 `ahi` 空负载） */
  static readGun(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_GUN);
  }

  /** 读当前压枪档（1,23 `ahh`） */
  static readGunIndex(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_GUN_INDEX);
  }

  /** 写宏（1,18 `agz`：data[0]=槽位 0 起，data[1..]=宏字节） */
  static writeMacro(slot: number, bytes: Uint8Array): Uint8Array {
    const data: Uint8Array = new Uint8Array(bytes.length + 1);
    data[0] = slot & 0xFF;
    for (let i = 0; i < bytes.length; i++) {
      data[i + 1] = bytes[i];
    }
    return YouyanProtocol.buildCmd(YouyanCmd.MACRO, data);
  }

  // ──────────────────────────────────────── 新基准 USB 扩展（1.30.3.3326）

  /** 写设备工作间隔（1,3 `ahr`，1 字节） */
  static writeWorkInterval(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.WRITE_WORK_INTERVAL, new Uint8Array([v & 0xFF]));
  }

  /** 读设备工作间隔（1,5 `ahg` → 响应 `ait` data[0]） */
  static readWorkInterval(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_WORK_INTERVAL);
  }

  /** 写鼠标工作间隔（1,4 `aht`，1 字节） */
  static writeMouseWorkInterval(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.WRITE_MOUSE_WORK_INTERVAL, new Uint8Array([v & 0xFF]));
  }

  /** 读鼠标工作间隔（1,6 `ahk` → 响应 `aiw` data[0]） */
  static readMouseWorkInterval(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_MOUSE_WORK_INTERVAL);
  }

  /** 鼠标回中延迟（1,20 `ahb`：data = [v0,v1,v2,0]，24 位小端毫秒） */
  static writeMouseResetTime(ms: number): Uint8Array {
    const v: number = ms < 0 ? 0 : ms;
    return YouyanProtocol.buildCmd(YouyanCmd.MOUSE_RESET,
      new Uint8Array([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, 0]));
  }

  /**
   * 随机点击范围写入（1,28 `ahv`）：模板 14 字节
   * `[0,0,0,0, 1,1,1,1, 1,1, i, 1,1,1]`（`ahv` 构造 `super(1,28,0,0,0,0,1,1,1,1,1,1,i,1,1,1)`）。
   * 响应 `aij`（1,29）：a.length>=14 时 a[10] = 当前值，a[13]>=5 → 测试标志（`aga.d(boolean)`）。
   */
  static writeRandomDelta(value: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.RANDOM_DELTA,
      new Uint8Array([0, 0, 0, 0, 1, 1, 1, 1, 1, 1, value & 0xFF, 1, 1, 1]));
  }

  /** 读随机点击范围（1,29 `ahm`） */
  static readRandomDelta(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_RANDOM);
  }

  /** 音频开关（4,117 `ahp`，1 字节；响应 `aid` data[0] 写回 aga.i()） */
  static writeAudioSwitch(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.REQ_AUDIO, new Uint8Array([v & 0xFF]));
  }

  /** 读音频开关（4,118 `ahe`） */
  static readAudioSwitch(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_AUDIO);
  }

  /** 音频反向（K6/K7，4,119 `ahq`，1 字节；响应 `aim` 4,120 data[0]） */
  static writeAudioReverse(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.REQ_AUDIO_REVERSE, new Uint8Array([v & 0xFF]));
  }

  static readAudioReverse(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_AUDIO_REVERSE);
  }

  /** K6 麦克风音量（4,121 `ahs`，1 字节；响应 `aio` 4,122 data[0]） */
  static writeMicVolume(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.REQ_MIC_VOLUME, new Uint8Array([v & 0xFF]));
  }

  static readMicVolume(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_MIC_VOLUME);
  }

  /** 方向/朝向（1,64 `ahu` 写，1,65 `ahl` 读 → 响应 `aii` data[0] 写回 aga.j()） */
  static writeOri(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.REQ_ORI, new Uint8Array([v & 0xFF]));
  }

  static readOri(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_ORI);
  }

  /** 屏幕旋转（1,32 `ahx` 1 字节） */
  static writeScreenRotation(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.SCREEN_ROTATION, new Uint8Array([v & 0xFF]));
  }

  /** 屏幕缩放/比例（1,66 `ahy`：`[1, f32 x4, f32 x4]`? 实际 `a(z,f,1.0)` → 1 + 4B float + 4B float） */
  static writeScreenScale(ratio: number): Uint8Array {
    const f: number = ratio;
    const buf: ArrayBuffer = new ArrayBuffer(4);
    const dv: DataView = new DataView(buf);
    dv.setFloat32(0, f, true);
    const b: Uint8Array = new Uint8Array(buf);
    return YouyanProtocol.buildCmd(YouyanCmd.SCREEN_SCALE,
      new Uint8Array([1, b[0], b[1], b[2], b[3], b[0], b[1], b[2], b[3]]));
  }

  /** 场景（1,39 `ahw`：`(i << 4) | 1`） */
  static writeScene(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.SCENE, new Uint8Array([((v << 4) | 1) & 0xFF]));
  }

  /** K5 支持模式（1,26 `agx`，1 字节） */
  static writeSupportMode(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.SUPPORT_MODE, new Uint8Array([v & 0xFF]));
  }

  /** K5 AI 模式（1,34 `agq`，bool → 1/0） */
  static writeAiMode(on: boolean): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.K5_AI_MODE, new Uint8Array([on ? 1 : 0]));
  }

  /** K5 压枪总开关（1,38 `agt`，bool） */
  static writeGundownEnable(on: boolean): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.K5_GUNDOWN_ENABLE, new Uint8Array([on ? 1 : 0]));
  }

  /** K5 自动点击（1,37 `agv`，bool） */
  static writeReqAutoClick(on: boolean): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.K5_REQ_AUTO_CLICK, new Uint8Array([on ? 1 : 0]));
  }

  /** K5 压枪力度（1,36 `agw`，1 字节） */
  static writeReqForce(v: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.K5_REQ_FORCE, new Uint8Array([v & 0xFF]));
  }

  /** 读 flash 日志长度（2,81 `agn` → 响应 `aig`：u16 LE 长度） */
  static readFlashLogLen(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.FLASH_LOG_LEN);
  }

  /** 读 flash 日志（2,82 `ago`：addr u32 LE + len u32 LE） */
  static readFlashLog(addr: number, len: number): Uint8Array {
    const d: Uint8Array = new Uint8Array(8);
    d[0] = addr & 0xFF;
    d[1] = (addr >> 8) & 0xFF;
    d[2] = (addr >> 16) & 0xFF;
    d[3] = (addr >> 24) & 0xFF;
    d[4] = len & 0xFF;
    d[5] = (len >> 8) & 0xFF;
    d[6] = (len >> 16) & 0xFF;
    d[7] = (len >> 24) & 0xFF;
    return YouyanProtocol.buildCmd(YouyanCmd.FLASH_LOG, d);
  }

  /** K5 压枪配置写入（1,17 `ags`：6 字节 [index, isSupport, isRepeat, power0, power1, power2]） */
  static writeK5GunConfig(index: number, isSupport: number, isRepeat: number,
    power0: number, power1: number, power2: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.GUN, new Uint8Array([
      index & 0xFF, isSupport & 0xFF, isRepeat & 0xFF, power0 & 0xFF, power1 & 0xFF, power2 & 0xFF
    ]));
  }

  /** K5 读某一档压枪配置（1,21 `agu`，data = index 0..3） */
  static readK5GunConfig(index: number): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.READ_GUN, new Uint8Array([index & 0xFF]));
  }

  /** K6 读速度（1,40 `agy`，空负载） */
  static readK6Speed(): Uint8Array {
    return YouyanProtocol.buildCmd(YouyanCmd.K6_READ_SPEED);
  }

  // ──────────────────────────────────────── 解析

  /** 主版本解析（`ais`）：data[0]=img, data[1]=v0, data[2]=v1, data[3..4]=git u16 LE */
  static parseMainVersion(data: Uint8Array): YouyanVersion {
    const v: YouyanVersion = new YouyanVersion();
    if (data.length < 5) {
      return v;
    }
    v.image = data[0];
    v.major = data[1];
    v.minor = data[2];
    v.git = YouyanBytes.u16(data, 3);
    return v;
  }

  /** 升级器版本（`aiy`：data[0]==2 时取 data[1..2] u16 LE） */
  static parseUpdaterVersion(data: Uint8Array): number {
    if (data.length < 3 || data[0] !== 2) {
      return 0;
    }
    return YouyanBytes.u16(data, 1);
  }

  /** 读设备/鼠标工作间隔响应（`ait`/`aiw`：data[0]） */
  static parseU8(data: Uint8Array): number {
    return data.length > 0 ? data[0] : -1;
  }

  /** K5 压枪配置响应（`aik`）：data = [index, isSupport, isRepeat, power0, power1, power2] */
  static parseK5GunConfig(data: Uint8Array): K5GunConfig | null {
    if (data.length < 6) {
      return null;
    }
    const c: K5GunConfig = new K5GunConfig();
    c.index = data[0];
    c.isSupport = data[1];
    c.isRepeat = data[2];
    c.power0 = data[3];
    c.power1 = data[4];
    c.power2 = data[5];
    return c;
  }

  /** 随机点击响应（`aij`）：data.length>=14 时 data[10]=值、data[13]>=5 为「随机测试」标志 */
  static parseRandomState(data: Uint8Array): RandomState | null {
    if (data.length < 14) {
      return null;
    }
    const r: RandomState = new RandomState();
    r.value = data[10];
    r.testing = data[13] >= 5;
    return r;
  }

  /** flash 日志长度响应（`aig`：`ajz.b(a,0)` = u16 LE @0） */
  static parseFlashLogLen(data: Uint8Array): number {
    // Android aig.java:16 → ajz.b(a,0)：u32 LE（旧实现误用 u16）。
    return YouyanBytes.u32(data, 0);
  }

  /** 压枪 4 档（`akk`：data[0..3]） */
  static parseGun(data: Uint8Array): Array<number> {
    const out: Array<number> = [];
    for (let i = 0; i < YouyanConst.GUN_GROUPS; i++) {
      out.push(i < data.length ? data[i] : 0);
    }
    return out;
  }

  /** 当前压枪档（`akl`：data[0]） */
  static parseGunIndex(data: Uint8Array): number {
    return data.length > 0 ? data[0] : -1;
  }

  /**
   * 把 `abw.d()` 同口径的映射编码成 USB 幽眼参数包 payload：
   * `XiaoyaoCodec.encode(cfg, screenMin)`，但设备画像必须带 USB 位（deviceType=259）才会写 F0 00 尾。
   * 直接改传入 cfg.device.deviceType（调用方持有）。返回 null 表示编码被截断。
   */
  static encodeParams(cfg: XyConfig, screenMin: number,
    packetCap: number = YouyanConst.USB_PAYLOAD_MAX,
    slotLimit: number = YouyanConst.K5_MACRO_SLOTS): Uint8Array | null {
    if ((cfg.device.deviceType & 256) === 0) {
      cfg.device.deviceType = YouyanConst.DEVICE_TYPE_USB;
    }
    // Android USB 策略恒为 acu（`helper/h.java:84` 返回 3；`acu.c()=3`）→ strategyCode=3。
    // 对字节无影响（USB 的 supportRepeatSupport 先短路 true），但语义与 Android 一致。
    cfg.device.strategyCode = 3;
    const limits: XyEncodeLimits = new XyEncodeLimits();
    limits.packetCap = packetCap;
    limits.macroSlotLimit = slotLimit;
    const blob: Uint8Array = XiaoyaoCodec.encode(cfg, screenMin, limits);
    if (XiaoyaoCodec.lastEncodeTruncated) {
      return null;
    }
    return blob;
  }
}

/** K5 压枪配置（`agh`） */
export class K5GunConfig {
  index: number = 0;
  isSupport: number = 0;
  isRepeat: number = 0;
  power0: number = 0;
  power1: number = 0;
  power2: number = 0;

  clone(): K5GunConfig {
    const c: K5GunConfig = new K5GunConfig();
    c.index = this.index;
    c.isSupport = this.isSupport;
    c.isRepeat = this.isRepeat;
    c.power0 = this.power0;
    c.power1 = this.power1;
    c.power2 = this.power2;
    return c;
  }
}

/** 随机点击状态（`aij`） */
export class RandomState {
  value: number = 0;
  testing: boolean = false;
}

/** 流式切帧器：处理粘包/半包/垃圾字节（`afz.a` 只按长度切；这里额外校验帧头并支持重同步） */
export class YouyanFrameReader {
  private buf: Uint8Array = new Uint8Array(0);
  private dropped: number = 0;

  feed(chunk: Uint8Array): Array<YouyanFrame> {
    const out: Array<YouyanFrame> = [];
    if (chunk.length === 0) {
      return out;
    }
    const merged: Uint8Array = new Uint8Array(this.buf.length + chunk.length);
    for (let i = 0; i < this.buf.length; i++) {
      merged[i] = this.buf[i];
    }
    for (let i = 0; i < chunk.length; i++) {
      merged[this.buf.length + i] = chunk[i];
    }
    this.buf = merged;
    let off: number = 0;
    while (this.buf.length - off >= 4) {
      // 先校验帧头魔数（02 02 E3 E3），再信长度字段：否则垃圾字节里一个「看起来合理」的大长度
      // 会让切帧器一直等数据、永远无法重同步。
      // Android afz.a 只按 total 切帧；不校验 [2]/[3]（真机回包 [3]=0，请求 [3]=2）。
      if (this.buf.length - off >= 6 &&
        (this.buf[off + 4] !== YouyanConst.MARK || this.buf[off + 5] !== YouyanConst.MARK)) {
        off++;
        this.dropped++;
        continue;
      }
      const total: number = this.buf[off] | (this.buf[off + 1] << 8);
      if (total < YouyanConst.FRAME_MIN_LEN || total > YouyanConst.FRAME_MAX_LEN) {
        off++;
        this.dropped++;
        continue;
      }
      if (this.buf.length - off < total) {
        break;
      }
      const innerLen: number = this.buf[off + 6] | (this.buf[off + 7] << 8);
      if (innerLen !== total - YouyanConst.OUTER_HEAD_LEN) {
        off++;
        this.dropped++;
        continue;
      }
      const f: YouyanFrame = new YouyanFrame();
      f.cmd1 = this.buf[off + 8];
      f.cmd2 = this.buf[off + 9];
      f.data = this.buf.slice(off + 10, off + total);
      out.push(f);
      off += total;
    }
    if (off > 0) {
      this.buf = this.buf.slice(off);
    }
    return out;
  }

  /** 被丢弃的垃圾字节数（诊断用） */
  droppedBytes(): number {
    return this.dropped;
  }

  pending(): number {
    return this.buf.length;
  }

  reset(): void {
    this.buf = new Uint8Array(0);
  }
}


/**
 * 幽眼 USB 输入事件解析（1,1 `air` KeyMouseParser，Android 1.30.3.3326）。
 * 进入本类前 data 是内层帧的 14 字节 payload（已去掉 E3 E3 len cmd）：
 *   [0]      鼠标按键位图（8 位 → 25/26/27/34/35/36/37/38）
 *   [1..2]   dx（数值 = data[2] | data[1]<<8，按 int16 解释）—— 注意字节序与常规 LE 相反
 *   [3..4]   dy（同上）
 *   [5]      滚轮（signed byte，仅固件 ≥8.11 处理：>0 → 28 按下+抬起，<0 → 29）
 *   [6]      修饰键位图（bit 7..0 → HjKeyCode.normalize(290+bit)）
 *   [7]      必须为 0（与 BLE afi 同：非 0 则整帧跳过 usage 处理）
 *   [8..13]  6 个 HID usage → HjKeyCode.normalize(signed(usage)+300)
 * 键集合的差分/比较沿用 Android 的 HashSet 语义（与 HjProtocolParser.parseKeyboardFrame 相同）。
 */
export class YouyanInputParser {
  private mouseButtons: number = 0;
  private mod: number = 0;
  private usages: Array<number> = [0, 0, 0, 0, 0, 0];

  reset(): void {
    this.mouseButtons = 0;
    this.mod = 0;
    this.usages = [0, 0, 0, 0, 0, 0];
  }

  private static s16(hi: number, lo: number): number {
    const v: number = (lo & 0xFF) | ((hi & 0xFF) << 8);
    return v >= 0x8000 ? v - 0x10000 : v;
  }

  private static keyEvent(code: number, action: number): HjInputEvent {
    const e: HjInputEvent = new HjInputEvent();
    e.kind = HjEventKind.KEY;
    e.code = code;
    e.raw = code;
    e.action = action;
    return e;
  }

  parse(data: Uint8Array, out: Array<HjInputEvent>, wheelSupported: boolean): void {
    if (data.length < 14) {
      return;
    }
    // 鼠标按键（air.b 的 curkeys 掩码）
    const buttons: number = data[0] & 0xFF;
    if (buttons !== this.mouseButtons) {
      const diff: number = (this.mouseButtons ^ buttons) & 0xFF;
      const codes: Array<number> = [K.KEY_M_LEFT, K.KEY_M_RIGHT, K.KEY_M_MIDDLE, K.HJMOUSE_EX1,
        K.HJMOUSE_EX2, K.HJMOUSE_EX3, K.HJMOUSE_EX4, K.HJMOUSE_EX5];
      for (let i = 0; i < 8; i++) {
        if (((diff >>> i) & 1) === 0) {
          continue;
        }
        out.push(YouyanInputParser.keyEvent(codes[i], (buttons >>> i) & 1));
      }
      this.mouseButtons = buttons;
    }
    // 鼠标位移（air.b：dx=a(data[2],data[1]) dy=a(data[4],data[3])）
    const dx: number = YouyanInputParser.s16(data[1], data[2]);
    const dy: number = YouyanInputParser.s16(data[3], data[4]);
    if (dx !== 0 || dy !== 0) {
      const m: HjInputEvent = new HjInputEvent();
      m.kind = HjEventKind.MOUSE_MOVE;
      m.x = dx;
      m.y = dy;
      out.push(m);
    }
    // 滚轮：Android 仅固件 >= 8.11 才处理（按设备版本判断，由调用方传入）
    const wheel: number = data[5] >= 128 ? data[5] - 256 : data[5];
    if (wheelSupported && wheel !== 0) {
      const wc: number = wheel > 0 ? K.KEY_M_WLEFT : K.KEY_M_WRIGHT;
      out.push(YouyanInputParser.keyEvent(wc, 1));
      out.push(YouyanInputParser.keyEvent(wc, 0));
    }
    // 键盘修饰键（air.c 上半）
    const mod: number = data[6] & 0xFF;
    const diffMod: number = (this.mod ^ mod) & 0xFF;
    for (let bit = 7; bit >= 0; bit--) {
      if (((diffMod >>> bit) & 1) !== 0) {
        out.push(YouyanInputParser.keyEvent(HjKeyCode.normalize(290 + bit), (mod >>> bit) & 1));
      }
    }
    this.mod = mod;
    if ((data[7] & 0xFF) !== 0) {
      return;
    }
    for (let i = 8; i < 14; i++) {
      if ((data[i] & 0xFF) === 1) {
        return; // usage 槽位出现 1：整帧忽略（不更新 usage 状态）
      }
    }
    const cur: Array<number> = [];
    for (let i = 8; i < 14; i++) {
      const u: number = data[i] & 0xFF;
      if (u !== 0) {
        cur.push(u);
      }
    }
    const remaining: Array<number> = [];
    for (let i = 0; i < this.usages.length; i++) {
      const old: number = this.usages[i];
      if (old !== 0 && old !== 1 && remaining.indexOf(old) < 0) {
        remaining.push(old);
      }
    }
    for (let i = 0; i < cur.length; i++) {
      const idx: number = remaining.indexOf(cur[i]);
      if (idx >= 0) {
        remaining.splice(idx, 1);
      } else {
        const signed: number = cur[i] >= 0x80 ? cur[i] - 0x100 : cur[i];
        out.push(YouyanInputParser.keyEvent(HjKeyCode.normalize(signed + 300), 1));
      }
    }
    for (let i = 0; i < remaining.length; i++) {
      const signed: number = remaining[i] >= 0x80 ? remaining[i] - 0x100 : remaining[i];
      out.push(YouyanInputParser.keyEvent(HjKeyCode.normalize(signed + 300), 0));
    }
    this.usages = [0, 0, 0, 0, 0, 0];
    for (let i = 0; i < cur.length && i < 6; i++) {
      this.usages[i] = cur[i];
    }
  }
}
