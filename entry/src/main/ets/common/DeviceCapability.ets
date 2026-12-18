/**
 * 设备能力矩阵：型号 → 支持的功能集合。
 * 依据逆向结论（docs/01 §1、§3.3；hjdevice/d.java:703-709；z1/ade.java、z1/adi.java、z1/adj.java）。
 */
import { HjDeviceName, HjModelInfo } from './HjConst';

/** 固件升级链路 */
export enum OadKind {
  /** 未知（按广播名后缀 U/D 判定） */
  UNKNOWN = 0,
  /** Nordic Secure DFU（广播名带 D 后缀） */
  NORDIC_DFU = 1,
  /** 自研 Chip559 IAP（广播名带 U 后缀 / 暴露 F000FFD0 服务） */
  CHIP559 = 2,
  /** 不支持（当前固件无 OAD 服务） */
  NONE = 3
}

export class DeviceCapability {
  /** 型号类型号 */
  type: number = -1;
  /** 展示名 */
  label: string = '未知型号';
  /** 是否识别为 HandJoy 设备 */
  recognized: boolean = false;
  /** 是否可能为 V2（0xFFF0 服务）设备：连接后以实际探测为准 */
  v2Capable: boolean = false;
  /** 支持「触摸板绝对/相对」设置（源：adg/adm 的 PadTypePacket，仅 Tmax/Xmax 系） */
  supportsPadType: boolean = false;
  /** 支持设备内 PUBG 键位槽读写（源：d.java:703-709，仅 King/Kmax 系） */
  supportsKeymapSlot: boolean = false;
  /**
   * 支持压枪参数写入 0x2011（仅型号 type∈{3,6}，且需连接代际为 V2）：
   * DeviceInfoActivity.java:571-584 只有当策略是 adh 时才写 0x2011；
   * d.java:293-311 中 type 6→adj、type 3→adh，均继承 adh/adl（其它 V2 策略不继承 adh）。
   * 页面与 BLE 层需再叠加 "V2" 条件（此处只表达型号维度）。
   */
  supportsRecoil: boolean = false;
  /** 支持连接参数读写（V1 cmd 173/174，V2 0xFFF9） */
  supportsConnParams: boolean = true;
  /** 支持连接方式 HID(0)/CONFIG(1) 切换（cmd 221 / V2 0xFFF6；默认 CONFIG=1，见 app/b.java:7） */
  supportsConnectType: boolean = true;
  /** 支持读取固件信息（cmd 220 / V2 0xFFF5） */
  supportsFirmwareInfo: boolean = true;
  /** 固件升级链路 */
  oad: OadKind = OadKind.UNKNOWN;
  /** 备注（给用户看的说明） */
  note: string = '';
}

export class DeviceCapabilities {
  /** 按型号给出能力矩阵 */
  static of(model: HjModelInfo): DeviceCapability {
    const cap: DeviceCapability = new DeviceCapability();
    cap.type = model.type;
    cap.label = model.label;
    cap.recognized = model.type !== -1;
    // 家族划分
    const tmaxFamily: boolean = model.type === 4 || model.type === 8;
    const kingFamily: boolean = model.type === 3 || model.type === 6;
    cap.v2Capable = tmaxFamily || kingFamily;
    cap.supportsPadType = tmaxFamily;
    cap.supportsKeymapSlot = kingFamily;
    cap.supportsRecoil = kingFamily;
    if (!cap.recognized) {
      cap.label = HjDeviceName.looksLikeHj(model.name) ? 'HandJoy 未识别型号' : '未知设备';
      cap.note = '广播名不在已知型号表，将按连接后探测到的服务自动选择协议；可用「输入测试」的原始帧日志补齐型号。';
    } else if (kingFamily) {
      cap.note = 'King/K3 系：支持键位槽读写与自定义灵敏度；触摸板模式设置不支持（协议内无该命令）。';
    } else if (tmaxFamily) {
      cap.note = 'Tmax/Xmax 系：支持触摸板绝对/相对模式；键位槽设置不支持。';
    } else {
      cap.note = '基础型号：仅支持输入解析与固件信息查询。';
    }
    // OAD 链路：按广播名后缀判定（源 a.java#h/i 正则），否则按是否暴露 F000FFD0 判定
    if (HjDeviceName.isOadMode(model.name)) {
      cap.oad = model.name.toUpperCase().includes('U') ? OadKind.CHIP559 : OadKind.NORDIC_DFU;
    }
    return cap;
  }
}

/**
 * 测试页/列表的型号家族（仅用于 UI 布局，不参与协议能力判定）。
 * 依据 HjDevTestActivity.initData smali 的 Fragment 分支：
 * - type 2 / 4 / 8 → HjDevKeyTestFragment + RockerAndTouchTestFragment（手柄/摇杆测试）；
 * - type 1 / 3 / 6（以及 USB 的 259/387~389）→ HjDevKeyTestFragment + MouseTestFragment（键鼠测试）。
 */
export class HjDeviceFamily {
  static isGamepad(type: number): boolean {
    return type === 2 || type === 4 || type === 8;
  }

}
