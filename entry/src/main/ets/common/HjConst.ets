/**
 * HandJoy 键鼠设备常量：GATT UUID、命令字、型号识别。
 * 逆向依据：docs/01-ble-protocol.md（对应 APK 反编译 hjdevice/g.java、hjdevice/a.java）。
 */

/** GATT UUID（统一大写 128 位形式，便于大小写无关比较） */
export class HjUuid {
  /** 电池服务（标准 0x180F）/ 电量特征值（0x2A19）：原版只读，不开通知（d.java:433-436，仅订阅 FF01/FF04 或 FFF3） */
  static readonly BATT_SERVICE: string = '0000180F-0000-1000-8000-00805F9B34FB';
  static readonly BATT_LEVEL: string = '00002A19-0000-1000-8000-00805F9B34FB';

  /**
   * V1（0xFF00 服务）。通道语义依据 z1/ade.java:36-38（g.java:10-13 的 c/d/e/f）：
   * - 0xFF01 = 数据通知：ade.java:36 `this.d`，:48-50 收到后送入帧解码；
   * - 0xFF02 = **写通道**：ade.java:38 `this.f`，:147-149 所有 `a(packet, 2)` 都写这里；
   * - 0xFF04 = 高速通知：ade.java:37 `this.e`，:51-57 收到后送入帧解码，:90-94 开通知。
   * 早先把 0xFF04 当写通道、0xFF02 当通知，正好与安卓相反（Issue #1）。
   */
  static readonly V1_SERVICE: string = '0000FF00-0000-1000-8000-00805F9B34FB';
  /** 0xFF01 数据通知（notify） */
  static readonly V1_DATA: string = '0000FF01-0000-1000-8000-00805F9B34FB';
  /** 0xFF02 写通道（write）；旧名 V1_FAST 语义有误，仅为兼容保留 */
  static readonly V1_FAST: string = '0000FF02-0000-1000-8000-00805F9B34FB';
  /** 0xFF04 高速通知（notify）；旧名 V1_CMD 语义有误，仅为兼容保留 */
  static readonly V1_CMD: string = '0000FF04-0000-1000-8000-00805F9B34FB';
  /** 语义化别名（新代码使用）：V1 写通道 = 0xFF02（ade.java:38/147-149） */
  static readonly V1_WRITE: string = '0000FF02-0000-1000-8000-00805F9B34FB';
  /** 语义化别名（新代码使用）：V1 高速通知 = 0xFF04（ade.java:37/90-94） */
  static readonly V1_NOTIFY_FAST: string = '0000FF04-0000-1000-8000-00805F9B34FB';

  /**
   * V2（0xFFF0 服务）语义化特征值（g.java:14-21、adi.java:35-40）：
   * 订阅规则按型号策略区分：K3/D3 系（adh/adj，type 3/6）只订阅 0xFFF3（adi.java:60-64、adh.java:16-19）；
   * Tmax/Xmax 系（adk/adn，type 4/8）只订阅 0xFFF2（adn.java:48-51、adk.java:5）；0xFFF2 从不被写入。
   */
  static readonly V2_SERVICE: string = '0000FFF0-0000-1000-8000-00805F9B34FB';
  static readonly V2_KEYMOTION: string = '0000FFF2-0000-1000-8000-00805F9B34FB';
  static readonly V2_DATA: string = '0000FFF3-0000-1000-8000-00805F9B34FB';
  static readonly V2_FWINFO: string = '0000FFF5-0000-1000-8000-00805F9B34FB';
  static readonly V2_CONNTYPE: string = '0000FFF6-0000-1000-8000-00805F9B34FB';
  static readonly V2_PHONETYPE: string = '0000FFF7-0000-1000-8000-00805F9B34FB';
  static readonly V2_CONNPRM: string = '0000FFF9-0000-1000-8000-00805F9B34FB';
  static readonly V2_SERIAL: string = '0000FFFC-0000-1000-8000-00805F9B34FB';

  /** 自研 Chip559 OAD（固件升级） */
  static readonly C559_OAD_SERVICE: string = 'F000FFD0-0451-4000-B000-000000000000';
}

/** 0x67 帧命令字（设备 -> App；App -> 设备的方向在注释中标注） */
export enum HjCmd {
  // --- 设备 -> App ---
  HY_KEY = 254,             // 32 位按键位图（XOR 增量）
  HY_MOUSE = 253,           // HY01 鼠标
  HY_JOYSTICK = 252,        // HY 左摇杆
  HY_PAD = 251,             // HY 触摸屏绝对坐标
  NEW_KEY = 129,            // 新按键数据帧（32 位位图）
  NEW_JOYSTICK = 130,       // 新摇杆数据帧（4×int16）
  KEYBOARD = 215,           // 通用键盘数据帧
  MOUSE = 214,              // 通用鼠标数据帧
  KING_MERGE = 154,         // King1 鼠标+键盘合帧
  KMAX_MERGE = 155,         // Kmax 鼠标+键盘合帧
  PAD_TYPE = 190,           // 触摸板类型（双向）
  PAD_RELATIVE = 189,       // 触摸板相对位移
  PAD_ABSOLUTE = 191,       // 触摸板绝对坐标
  HW_INFO = 220,            // 硬件信息（版本/IC/镜像）
  SERIAL = 218,             // 序列号（双向：读）
  SERIAL_SET = 224,         // 大厅设置序列号回包
  CONNECT_TYPE = 221,       // 连接方式 BLE/HID（双向）
  CONN_PARAM = 173,         // 请求连接参数（双向）
  CONN_PARAM_QUERY = 174,   // 当前连接参数
  MOUSE_CLOSE0 = 166,       // 关闭鼠标 000 数据
  CJZC_GET = 151,           // 刺激战场键位获取
  CJZC_BACK = 152           // 刺激战场键位回包
}

/** 连接模式（对应 cmd 221 的 payload 首字节） */
/**
 * 连接方式（写入 0xFFF6 的首字节；V1 为命令帧 221 的参数）。
 * 取值含义依据原版源码，不是命名猜测：
 * - 0 = HID：App 退到后台时写入（app/a.java:84-89），键盘作为系统键鼠直接操作手机；
 * - 1 = 配置模式：进入键位编辑界面时写入（drag/DragViewActivity.java:167-169），按键数据上报给 App。
 * 早先把 0 标成 BLE、1 标成 HID，正好标反，导致键盘一直停在 HID 模式、App 收不到按键。
 */
export enum HjConnectType {
  HID = 0,
  CONFIG = 1
}

/** 触摸板工作模式（对应 cmd 190） */
export enum HjPadType {
  ABSOLUTE = 1,
  RELATIVE = 2
}

/** 设备型号识别结果 */
export class HjModelInfo {
  name: string = '';
  type: number = -1;
  label: string = '';
  /** 是否使用 V2（0xFFF0 服务）协议 */
  isV2: boolean = false;
}

/** 设备名 -> 型号（依据 hjdevice/a.java:71-98 与 b.java:34-124） */
export class HjDeviceName {
  private static readonly TABLE: Array<Array<string>> = [
    ['HANDJOY M2', '1', 'M2'],
    ['HANDJOY NPRO', '2', 'nPro'],
    ['HANDJOY PRO', '2', 'nPro'],
    ['HANDJOYN', '2', 'nPro'],
    ['HJ NPRO2', '2', 'nPro2'],
    ['HJ KMAX', '3', 'Kmax'],
    ['STK M', '3', 'Kmax'],
    ['HJ D3', '3', 'D3'],
    ['HJ D4', '3', 'D4'],
    ['HJ TMAX', '4', 'Tmax'],
    ['HY01', '5', 'HY01'],
    ['HJ KING1', '6', 'King1'],
    ['HJ K3', '6', 'K3'],
    ['HSPRO', '7', 'HSPro'],
    ['HJ XMAX', '8', 'Xmax'],
    ['HJ NANO', '8', 'Nano'],
    ['HANDJOY-X', '8', 'Xmax']
  ];

  /** 是否为 HandJoy 设备 */
  static isHjDevice(name: string): boolean {
    return HjDeviceName.matchType(name) !== -1;
  }

  /** 型号类型；-1 表示非 HandJoy 设备 */
  static matchType(name: string): number {
    if (!name) {
      return -1;
    }
    const upper: string = HjDeviceName.normalize(name);
    for (let i = 0; i < HjDeviceName.TABLE.length; i++) {
      const prefix: string = HjDeviceName.normalize(HjDeviceName.TABLE[i][0]);
      if (upper.startsWith(prefix)) {
        return parseInt(HjDeviceName.TABLE[i][1], 10);
      }
    }
    return -1;
  }

  /**
   * 型号匹配用的名字归一化：转大写并去掉全部空格。
   * 与原版一致（`hjdevice/a.java:112-114`：设备名与表项**两边都**去空格后再比较前缀）。
   * 真机广播名带多余空格与后缀（实测 `"HJ K3       F82"`），两边都必须归一化才能匹配。
   */
  private static normalize(name: string): string {
    return name.toUpperCase().replace(/ /g, '');
  }

  /** 广播名以 HandJoy 开头但型号未识别（源实现返回 -1，这里只用于提示） */
  static looksLikeHj(name: string): boolean {
    return name !== undefined && name.length > 0 && name.toUpperCase().startsWith('HANDJOY');
  }

  /**
   * 设备名 -> 型号。overrideType >= 0 时用调用方提供的型号覆盖自动识别结果
   * （对应安卓「机型选择」：用户在 DeviceSelectActivity 里手动选型号后，能力判定按所选型号走）。
   * label/isV2 仍按真实名字推断——名字是设备上报的事实，型号是可纠正的判断。
   */
  static toModel(name: string, overrideType: number = -1): HjModelInfo {
    const info = new HjModelInfo();
    info.name = name;
    const auto: number = HjDeviceName.matchType(name);
    info.type = overrideType >= 0 ? overrideType : auto;
    info.label = HjDeviceName.labelOf(name);
    info.isV2 = HjDeviceName.isV2Name(name);
    return info;
  }

  /** 手动型号选择用的候选列表（对照安卓 DeviceSelectActivity 的 9 个型号，type 依 hjdevice/a.java） */
  static candidates(): Array<HjModelInfo> {
    const out: Array<HjModelInfo> = [];
    const raw: Array<Array<string>> = [
      ['HJ NPRO2', '2', 'nPro2'],
      ['HJ TMAX', '4', 'Tmax'],
      ['HJ KING1', '6', 'King1'],
      ['HJ K3', '6', 'K3'],
      ['HJ KMAX', '3', 'Kmax'],
      // 注意：hjdevice/a.java:71-98 的型号表里**没有 KMAX2**（只有 HJ kmax/STK M/D3/D4 → 3），
      // 这里的 3 是按 Kmax 同族推定，未经源码核实（复核 D16）。若后续拿到设备回包可校正。
      ['HJ KMAX2', '3', 'Kmax2'],
      ['HJ D3', '3', 'D3'],
      ['HJ XMAX', '8', 'Xmax'],
      ['HJ NANO', '8', 'Nano']
    ];
    for (let i = 0; i < raw.length; i++) {
      const m: HjModelInfo = new HjModelInfo();
      m.name = raw[i][0];
      m.type = parseInt(raw[i][1], 10);
      m.label = raw[i][2];
      out.push(m);
    }
    return out;
  }

  private static labelOf(name: string): string {
    const upper: string = HjDeviceName.normalize(name);
    for (let i = 0; i < HjDeviceName.TABLE.length; i++) {
      if (upper.startsWith(HjDeviceName.normalize(HjDeviceName.TABLE[i][0]))) {
        return HjDeviceName.TABLE[i][2];
      }
    }
    return '未知型号';
  }

  /** OAD/DFU 模式（广播名带 U/D 后缀），或 V2 型号 */
  static isV2Name(name: string): boolean {
    const upper: string = name.toUpperCase();
    // V2 特征：Kmax2 / D3 / K3 / King1 / Xmax / Nano / Tmax 的新固件；静态无法区分，
    // 采用「探测到 0xFFF0 服务即视为 V2」的策略，此处仅做名称侧提示。
    return upper.includes('V2');
  }

  /** OAD 升级模式判定：`HJ xxx Uabc` / `HJ xxx Dabc` */
  static isOadMode(name: string): boolean {
    return /^HJ \w+ +U[\da-fA-F]{3}$/.test(name) || /^HJ \w+ +D[\da-fA-F]{3}$/.test(name);
  }
}
