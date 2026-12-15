/**
 * 逍遥模式（把整份键位映射写进外设芯片）的设备配置模型。
 *
 * 逆向依据（行号均为 `re/jadx/sources/` 下反编译源码的真实行号）：
 * - 打包：`z1/abw.java#d():48-103`（记录数/总长/指令流顺序/尾部）、`z1/abw.java#e():105-114`（support 4 字节）
 * - 包头：`z1/acc.java#a():17-26`
 * - 各序列化器：`z1/aca.java`（方向盘）、`z1/acf.java`（鼠标）、`z1/ace.java`（摇杆）、`z1/acd.java`（按键，239 行）
 * - 计数：`z1/abz.java#b():13-15`、`z1/abz.java#a():9-11`
 * - 坐标/半径换算：`BaseBean.java:5-6,52-62`（WIDTH_PRECISION=5760、HEIGHT_PRECISION=3240）
 * - 键码换算：`com/handjoy/utman/hjdevice/k.java:11-57`
 *
 * ── 单位结论（逐条给出依据，不做猜测）─────────────────────────────────────
 * 1. 点位 `x/y`（KeyBean/DirectionBean/MouseBean/MotionBean/PointBeanPercent）
 *    = **5760×3240 设计坐标系**，不是屏幕像素。依据：`KeyBean.java:465-471`
 *    `getX()` 才做 `x/5760*screenW` 的像素换算，而 `getOriginX()` 直接返回
 *    `attribute.onDown.x` 原值；`acd.java:71` 传的是 `getOriginX()/getOriginY()`，
 *    再交给 `BaseBean.devicePointTransform`。Direction/Mouse/Motion 的同名
 *    `getOriginCenterX/Y` 结论相同（`DirectionBean.java:184-198`、
 *    `MouseBean.java:130-144`、`MotionBean.java:173-179`）。
 * 2. 半径 `r`（DirectionBean.radius / MotionBean.r / KeyBean.r）
 *    = **屏幕物理像素（px）**，不是设计坐标。依据：编辑器拖拽时
 *    `setR(getRadius())`（`DragViewContainer.java:997`），而 `getRadius()` 返回
 *    `this.p`，`this.p = getMeasuredWidth()/2`（`DragViewItem.java:487-489`、`:211`）——视图宽度的
 *    一半，即 px。编码时才按 `BaseBean.transformRForDirection`（`BaseBean.java:59-62`）
 *    用 `r*3240/min(W,H)` 换成设备坐标单位（短边=3240）。
 * 3. `XyKey.freq` = 连发频率档位（0..10 交互域）。`acd.java:236-238` 的公式
 *    `round((((10-freq)/9)*1970+30)/10)` 会把档位换成设备周期字节；>10 会得到负值，
 *    原版**不做裁剪**，本移植同样不裁剪。
 * 4. `XyMouse.moveSpeed` = 视角灵敏度（设备单位，非坐标）。`0` 在源实现里被
 *    `MouseBean.getMoveSpeed()`（`MouseBean.java:166-171`）替换为 32，本移植按同一语义处理。
 * 5. `XyConfig.support` = `abw.e()` 的 4 字节：取**第一个 type==20** 的按键的
 *    `support1..4`，没有则全 0（`abw.java:105-114`）。
 *
 * ── 显式化说明 ────────────────────────────────────────────────────────────
 * 源实现的若干分支来自全局单例（当前设备型号/固件版本/策略），ArkTS 侧无此全局，
 * 故把它们收进 `XyDeviceProfile`，由 UI 侧按真实连接设备填写；默认值取
 * 「Kmax/D3/King1/K3 系 + 8.5.884 + Utman 策略（acv）」，即工厂预设最常见的组合。
 * 这不是猜测：每条默认值都在注释里给出来源，UI 侧可用 `HjSession` 的设备信息覆盖。
 */

/** 设计坐标系宽度精度（`BaseBean.WIDTH_PRECISION`） */
export const XY_WIDTH_PRECISION: number = 5760;
/** 设计坐标系高度精度（`BaseBean.HEIGHT_PRECISION`） */
export const XY_HEIGHT_PRECISION: number = 3240;

/** 设计坐标点（5760×3240） */
export class XyPoint {
  x: number = 0;
  y: number = 0;
}

/**
 * 按键控件（对应 `KeyBean` + macOS 无关字段省略）。
 * `type` 语义见 docs/03-mapping-model.md §3.1（落盘 KeyBean.type）。
 */
export class XyKey {
  /** KeyBean.getType()，取值 1/3/7/8/10/13/17/20/23 会被 acd 序列化，其余类型不产生字节 */
  type: number = 1;
  /** 内部键码（HjKeyEvent 域，即 KeyBean.keyCode / DeviceVersion 上报域） */
  keyCode: number = 0;
  /** 抬起时是否放掉鼠标左键：0/1/2（`KeyBean.KeyAttribute.upmouse`） */
  upmouse: number = 0;
  /** 设计坐标（`KeyBean.getOriginX/getOriginY`） */
  x: number = 0;
  y: number = 0;
  /** 第二点设计坐标（`KeyBean.getOriginEndX/getOriginEndY`，type 10 用） */
  endX: number = 0;
  endY: number = 0;
  /** 连发频率档位 0..10（`KeyBean.freq`），acd 用 `a(int)` 换算成周期字节 */
  freq: number = 0;
  /** 半径 px（`KeyBean.r`），仅 type 3 写进包（经 transformRForDirection） */
  r: number = 0;
  /** MOBA 施法控制量（`KeyBean.mobaController`），仅 `==1` 时写 1，否则写 0（acd.java:217） */
  mobaController: number = 0;
  /** 辅助射击切换键（`KeyBean.KeyAttribute.support.switchKey`），内部键码 */
  switchKey: number = 0;
  /**
   * 仅 type 20 有效：强制写「不支持 repeatSupport」的标记形态（opcode 16）。
   * 源实现按设备能力二选一（`acd.java:106-111`），本移植默认跟随
   * `XyDeviceProfile.supportRepeatSupport()`；解码遇到 16 时置 true 以保证往返一致。
   */
  forceNoRepeat: boolean = false;
  /** 按键宏 id（`attribute.macroAttribute.macroId`），仅 type 23 使用 */
  macroId: number = 0;
  /** 分身触点（设计坐标，`PointBeanPercent.getOriginX/Y`），type 8 用 */
  points: Array<XyPoint> = [];

  // ── 以下为本移植新增的「解码回显」字段（编码默认不启用，不影响 UI 侧既有调用）──
  /**
   * 宏槽位索引（设备宏表下标）。源实现由 `acv.java:257-269` 在写包前算出
   * （遍历 keys，对 type==23 且宏存在且 actions 非空者依次编号 0..N，最多占 5 槽）。
   * `-1`（默认）= 让编码器按上述规则自动推导；`>=0` = 直接使用该索引（解码时回填）。
   */
  macroIndex: number = -1;
  /** 源实现里的「宏存在且 actions.size()>0」判定结果（`acv.java:259`），默认 true */
  macroValid: boolean = true;
  /** 解码回显：原样周期字节（`-1` = 由 freq 换算） */
  periodRaw: number = -1;
  /** 解码回显：半径已是设备坐标单位（短边=3240），编码时不再做 rScaled */
  hasRDevice: boolean = false;
  /** 解码回显：设备坐标单位的半径 */
  rDevice: number = 0;
  /**
   * 解码回显：type20 的 switchKey **实际写入字节**。
   * 源实现写的是 `k.a(switchKey)`，而 `k` 表对 EX1..EX5(34..38) 等内部码没有映射，
   * 会返回 0（`k.java:19-21` SparseIntArray 默认值），反查不出原内部键码；
   * `>=0` 时编码直接写这个字节，保证往返一致。
   */
  switchKeyDevice: number = -1;
  /** 解码回显：switchKey 用的是「鼠标键前缀」形态（`acd.java:117`）而不是键盘形态 */
  switchKeyMouseForm: boolean = false;
}

/** 方向盘/十字键（`DirectionBean`） */
export class XyDirection {
  up: number = 0;
  right: number = 0;
  down: number = 0;
  left: number = 0;
  /** 设计坐标圆心（`DirectionBean.getOriginCenterX/Y`） */
  centerX: number = 0;
  centerY: number = 0;
  /** 半径 px（`DirectionBean.getR()` = attribute.radius） */
  r: number = 0;
  /** 静步开关：1=开（`DirectionBean.walk_on`，注意源里有同名 attribute 字段，序列化只读外层） */
  walkOn: number = 0;
  /** 静步键内部键码（`DirectionBean.keycode_walk`） */
  walkKey: number = 0;

  /** 解码回显，语义同 `XyKey.hasRDevice` */
  hasRDevice: boolean = false;
  rDevice: number = 0;
}

/** 鼠标/视角控件（`MouseBean`） */
export class XyMouse {
  /** 设计坐标圆心（`MouseBean.getOriginCenterX/Y`） */
  centerX: number = 0;
  centerY: number = 0;
  /** 视角灵敏度（设备单位）；0 按源实现等价于 32（`MouseBean.java:166-171`） */
  moveSpeed: number = 0;
}

/** 摇杆/视角控件（`MotionBean`） */
export class XyMotion {
  /** 1 → 记录首字节 130（RShift）；其它值 → 134（Space）（`ace.java:26`） */
  motionId: number = 1;
  /** 设计坐标圆心（`MotionBean.getOriginCenterX/Y`） */
  centerX: number = 0;
  centerY: number = 0;
  /** 半径 px（`MotionBean.getR()`） */
  r: number = 0;
  /** 锁跑键内部键码（`MotionBean.attribute.lock_run`），>0 时追加 3 字节（`ace.java:32-37`） */
  lockRun: number = 0;

  /** 解码回显，语义同 `XyKey.hasRDevice` */
  hasRDevice: boolean = false;
  rDevice: number = 0;
}

/**
 * 当前连接设备的判定输入（源实现的全局单例 `com.handjoy.utman.hjdevice.f.a().f()` 等）。
 * 每个字段都能在源码里找到唯一来源，便于 UI 侧填真实值。
 */
export class XyDeviceProfile {
  /**
   * `HJDevice.getDeviceType()`。影响三处：
   * 1) `hjdevice/a.java#a():146-149`（`deviceType==4` → abw 不写鼠标命令）；
   * 2) `HJDevice.isUsbDevice():131-133`（`(deviceType & 256) != 0` → 尾部追加 240 0）；
   * 3) `HJDevice.supportRepeatSupport():120-129`（`deviceType==3||6` 且版本 >= 8.5.884）。
   */
  deviceType: number = 3;
  /** 固件主版本 `DeviceVersionBean.v0` */
  versionMajor: number = 8;
  /** 固件次版本 `DeviceVersionBean.v1` */
  versionMinor: number = 5;
  /** 固件 git 版本 `DeviceVersionBean.v_git` */
  versionGit: number = 884;
  /**
   * 策略码 = `com.handjoy.utman.helper.h.a().b().c()`：
   * 0=acv(Utman，默认)、1=acw、2=act、3=acu、-1=acs。
   * `HJDevice.supportRepeatSupport(int i)` 里 `i != 0` 直接返回 false。
   */
  strategyCode: number = 0;
}

/**
 * 一份完整映射（`ParamsBean` 的逍遥模式子集）。
 * 结构与 `XyConfig` 契约一致；末尾三个字段是解码回显，编码时可忽略。
 */
export class XyConfig {
  /** 槽位：A=1 / M=2（`z1/acv.java:114` 写包时恒传 1；回读广播 EXTRA_NO_ 为 1/2） */
  slot: number = 1;
  /** 游戏 id（`abt.java:101-103` 查库得到，`acc` 第 6 字节） */
  gameId: number = 0;
  /** 方向盘，null = 不写该段 */
  direction: XyDirection | null = null;
  /** 鼠标控件，null = 不写该段 */
  mouse: XyMouse | null = null;
  /** 摇杆集合，空数组 = 不写该段 */
  motions: Array<XyMotion> = [];
  /** 按键集合，空数组 = 不写该段 */
  keys: Array<XyKey> = [];
  /** 全局「连点键」开关（`GlobalConfigBean.repeatClickSwitch`）：0 在源实现里等价于 171 */
  repeatSwitch: number = 0;
  /** 解码回显：重复点击尾里 **实际写入的字节**（`k.a(repeatSwitch)` 可能为 0），`>=0` 时编码直接写它 */
  repeatSwitchDevice: number = -1;
  /** `abw.e()` 的 4 字节 support（type==20 按键的 support1..4，无 type20 则全 0） */
  support: Uint8Array = new Uint8Array(4);
  /** 设备判定输入（默认值见 `XyDeviceProfile` 注释） */
  device: XyDeviceProfile = new XyDeviceProfile();
  // 说明：`support` 由调用方直接给，是因为原版 `abw.e()` 读的是 type==20 按键的
  // `support1..4` 四个字段，而本契约模型（`XyKey`）没有这 4 个字段 —— 不是本移植遗漏，
  // 复制这 4 个字节时请与按键数据保持一致（`abw.java:105-114`）。

  // ── 解码回显（encode 忽略）──
  /** 解码：包头里的记录数字节 */
  recordCount: number = 0;
  /** 解码：包头里的指令流长度（u16 LE） */
  streamLength: number = 0;
  /** 解码：无法识别的 opcode（不抛异常，按出现顺序记录） */
  unknownOps: Array<number> = [];
  /** 解码：结构性错误说明（空串 = 无） */
  decodeError: string = '';
}
