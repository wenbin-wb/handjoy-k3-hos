/**
 * 键位映射预设：数据模型与取值域常量（纯数据，不做解析 / 不做 IO）。
 * 逆向依据：docs/03-mapping-model.md §2（ParamsBean / KeyBean schema）、§2.3（坐标语义）、§3.1（控件类型）、§5.4（5760×3240 虚拟坐标系）。
 * 说明：本层只做「必要字段」建模，KeyBean 的其余字段全部收进 MappingKey.extra，保证解析→回写不失真。
 */

/** 虚拟坐标系、取值域与哨兵值（全部来自逆向结论，禁止在业务代码里写裸数字） */
export class MappingConst {
  /** 5760×3240 逻辑坐标（BaseBean.WIDTH_PRECISION / HEIGHT_PRECISION） */
  static readonly VIRTUAL_WIDTH: number = 5760;
  static readonly VIRTUAL_HEIGHT: number = 3240;

  /** 出厂样本出现过的宽高比（acky.java:124-129 只产出这三种） */
  static readonly RATIOS: Array<string> = ['16:9', '18:9', '19.5:9'];
  static readonly DEFAULT_RATIO: string = '16:9';

  /** 手柄型号号段（common/HjConst.ets 的 HjDeviceName.TABLE 覆盖 1..8） */
  static readonly DEVICE_MIN: number = 1;
  static readonly DEVICE_MAX: number = 8;
  static readonly DEFAULT_DEVICE: number = 3;

  /**
   * 坐标溢出容差比例。
   * 取证：出厂样本 com.tencent.ig / com.pubg.krmobile / com.tencent.tmgp.pubgmhd 的
   * 18:9 行存在 `x=5952`（相对 5760 溢出 3.3%）的历史数据，直接按 0..5760 判死会误拒真实预设。
   * 因此：溢出 ≤ 5% 只记 warning，> 5% 才判「坐标越界」。
   */
  static readonly COORD_TOLERANCE_RATIO: number = 0.05;

  /** 「单点控件没有第二点」哨兵（drag/views/DragViewKey.java:363-365） */
  static readonly END_X_SINGLE_POINT: number = -101;
  /** 「type=11 扫射键按 r 画圆」哨兵（同上 :386-391） */
  static readonly END_X_FIRE_CIRCLE: number = -100;
  /**
   * 吃鸡视角（type13）合法哨兵：`LocalMUtman:195-204` 会写 `endX=-2`（只影响原版画布外观，
   * 编码分支不读）。预设导入必须放行，不能按坐标越界拒绝（Issue #40）。
   */
  static readonly END_X_VIEW_SENTINEL: number = -2;
  /**
   * `endX/endY` 缺省值：Gson 反序列化缺字段给 0（`EventAttribute` 的 int 字段默认值），
   * **不是**编辑器哨兵 -101（-101 是编辑器保存单点控件时主动写的值）。
   * PresetCodec 与 XyPresetBridge 两处统一按 0 处理。
   */
  static readonly END_X_DEFAULT: number = 0;
  static readonly END_Y_DEFAULT: number = 0;

  /** keyRaw = 0 约定为「未绑定任何设备键」 */
  static readonly KEY_RAW_UNBOUND: number = 0;
  static readonly KEY_NAME_UNBOUND: string = '未绑定';
}

/**
 * KeyBean 的落盘持久类型（docs/03 §3.1）。
 * 注意：这里的编号是「写进 JSON 的 KeyBean.type」，不是编辑器菜单 id（两套体系在 19..27 段完全不同名）。
 */
export enum MappingKeyType {
  /** 普通点击（菜单 1 / 19） */
  NORMAL = 1,
  /** 移动模式（菜单 2），运行期不注入，由方向盘/摇杆驱动 */
  MOVE = 2,
  /** 分身模式 / MOBA（菜单 3 / 5） */
  MOBA_NORMAL = 3,
  MOBA_CUSTOM = 4,
  MOBA_NORMAL_MOUSE = 5,
  MOBA_CUSTOM_MOUSE = 6,
  /** 连续点击（菜单 6 / 23） */
  AUTO_CLICK = 7,
  /**
   * 分身模式（菜单 3 / 24；`DragViewConfigKeyDivideUtman` 写 8）。触点集合在 `attribute.points`，
   * 纯绘制数据；官方中文名按 `acj.b(ctx, acj.c(3))` = 分身模式（`acj.c(3)` 在 Utman 下映射到菜单 24）。
   */
  MUTIPOINT = 8,
  /** 死常量，无面板写入 */
  FUNCTION = 9,
  /** 按下抬起点击 / 一键两击（菜单 8 / 21 / 800） */
  DOUBLE_POINT = 10,
  /** 扫射模式（菜单 9），需配合 mouse 控件 */
  FIREKEY = 11,
  /** 视觉模式（菜单 11） */
  VIEW = 12,
  /** 吃鸡视角（菜单 12 / 20），需配合 mouse 控件 */
  KEEP_MOUSE = 13,
  /** 重置映射（菜单 13） */
  RESET = 14,
  /** 鼠标总开关（菜单 14） */
  MOUSE_CTRL = 15,
  /** 手势录制宏（菜单 15） */
  MACRO = 16,
  /** 按下点击，20ms 后自动抬起（菜单 16） */
  CLICK = 17,
  /** 模式切换（菜单 17），依赖 switchExtra */
  SWITCH = 18,
  /** 分身连续连击（菜单 18） */
  DOUBLE_AUTO_CLICK = 19,
  /** 辅助射击（菜单 22），不注入，仅作压枪标记 */
  FIREKEY_SUPPORT = 20,
  XIAOY_SUPPORT = 21,
  XIAOY_AUTO_SUPPORT = 22,
  /** 按键宏（菜单 27），数据在 macro/macro_touch.d */
  MACRO_UTMAN = 23
}

/**
 * 单个键位控件。
 * 契约字段之外的信息（attribute.onUp、attribute.onDown.endX/endY、devType、entity、switchExtra、
 * support、points 等）一律序列化进 extra，回写时按 extra 原样合并，保证「宽进严出」。
 */
export class MappingKey {
  /** 控件 id（源文件 id；缺省时按数组下标 1..n 回填） */
  id: number = 0;
  /** KeyBean.type（见 MappingKeyType） */
  type: number = 0;
  /** 绑定的设备原始键码（源 JSON 的 keyCode，HjKeyEvent 内部键值域；无绑定为 0） */
  keyRaw: number = 0;
  /** 展示名（由 keyRaw 经 HjKeyCode 推导，可为空字符串） */
  keyName: string = '';
  /** 5760×3240 虚拟坐标（原样保留，不做像素换算） */
  x: number = 0;
  y: number = 0;
  /** 其他字段的 JSON 串，便于无损回写 */
  extra: string = '';
}

/** 一份完整预设（对应 default.d 的一行） */
export class MappingPreset {
  /** 预设适用的设备型号号段（源文件首段，HJDevice.getDeviceType()） */
  device: number = 3;
  /** 宽高比，取值见 MappingConst.RATIOS */
  ratio: string = '16:9';
  /** 预设标题，如「官方预设」「官方预设-全面屏手机」 */
  title: string = '';
  /** 游戏包名（来自文件名 / 目录） */
  game: string = '';
  keys: Array<MappingKey> = [];
  /** 原始 JSON 文本（无损；serialize 会以它为底板保留 direction / mouse 等非键位控件） */
  rawJson: string = '';
  /**
   * 行前缀是否带比例段：true = 4 段 `device/ratio/title/{json}`（default.d）；
   * false = 3 段 `device/title/{json}`（custom.d，`ParamsFileBean.fromFileString z=true`，此时 `ratio` 为空串）。
   * serialize 按它决定回写 3 段还是 4 段。
   */
  hasRatio: boolean = true;
}

/** 解析结果 */
export class PresetParseResult {
  ok: boolean = false;
  /** 首个致命错误；ok 为 true 时为空串 */
  error: string = '';
  preset: MappingPreset = new MappingPreset();
  /**
   * 非致命问题（例如出厂数据里 x=5952 的越界容差、未收录的键码、未知控件类型）。
   * 不影响 ok，供 UI 提示用。
   */
  warnings: Array<string> = [];
}
