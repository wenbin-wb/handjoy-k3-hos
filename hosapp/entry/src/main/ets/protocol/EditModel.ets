/**
 * 映射编辑器的数据模型（**纯数据**：不含文件 IO、不含设备编码、不含 UI 状态）。
 *
 * 分工：
 * - 本文件：可编辑模型（`EditControl` / `EditMapping`），供 UI 直接改字段 + 直接 `@State` 持有。
 * - `protocol/EditCodec.ets`：与设备模型（`XyConfig`）/预设 JSON 的双向转换、校验、摘要。
 * - `common/EditStore.ets`：本地 JSON 持久化（`filesDir/mappings/<name>.json`，版本号 `v:1`）。
 *
 * ═══════════════ 单位约定（与 `protocol/XiaoyaoModel.ets` 文件头结论一致，不做二次缩放）═══════════════
 * 1. 点位 `x/y/endX/endY/points[].x/y` = **5760×3240 设计坐标系**原值（`XY_WIDTH_PRECISION`×`XY_HEIGHT_PRECISION`），
 *    不做屏幕像素换算。依据：`KeyBean.getOriginX/Y`、`DirectionBean/MouseBean/MotionBean.getOriginCenterX/Y`
 *    （见 `XiaoyaoModel.ets` 文件头「单位结论 1」）。
 * 2. 半径 `r` = **屏幕物理像素 px**（方向盘/摇杆/type3 共用）。依据：`DragViewContainer.java:997 setR(getRadius())`、
 *    `DragViewItem.java:487-489 this.p = getMeasuredWidth()/2`。**编码时才由 `XiaoyaoCodec.rScaled(r, screenMin)`
 *    换算成设备单位（短边=3240）**，本模型里绝不能再乘/除 `3240/screenMin`，否则二次缩放
 *    （`EditCodec.toXy` 明确不缩放，`EditCodec.fromXy` 对解码回读的「设备单位半径」只做一次归一化）。
 * 3. `freq` = 连发档位 0..10；`upmouse` 0/1/2；`mobaController` 0/1；`switchKey`/`macroId` = 内部键码 / 宏 id（无量纲）。
 * 4. `keyRaw` = **内部键码（`HjKeyEvent` 域）**，与预设 JSON 的 `keyCode` 同域，0 = 未绑定（`MappingConst.KEY_RAW_UNBOUND`）。
 *
 * `uid` 是**本地编辑用**的稳定 id（`'k1'`、`'m1'`…），不落设备包、不参与 `XyConfig`；新增/删除控件后由
 * `EditCodec.nextUid` 递增生成，保证同一份映射内唯一（UI 列表 `ForEach` 的 key 可直接用它）。
 */
import { XyDirection, XyMotion, XyMouse, XyPoint } from './XiaoyaoModel';

/**
 * 一个可编辑控件（按键类）。
 * 字段与原版 `KeyBean` 的逍遥模式子集一一对应，另有 `uid`/`label` 两个纯编辑器字段。
 */
export class EditControl {
  /** 稳定 id（如 'k1'、'm1'），本地编辑用；不写设备包 */
  uid: string = '';
  /** KeyBean.type（1/3/7/8/10/13/17/20/23 会被编码器序列化，其余类型不产生字节） */
  type: number = 1;
  /** 内部键码（HjKeyEvent 域），0=未绑定 */
  keyRaw: number = 0;
  /** 5760×3240 设计坐标（控件中心） */
  x: number = 0;
  /** 5760×3240 设计坐标（控件中心） */
  y: number = 0;
  /** 拖拽类（type10/移动）终点 x（设计坐标） */
  endX: number = 0;
  /** 拖拽类（type10/移动）终点 y（设计坐标） */
  endY: number = 0;
  /** 半径：**屏幕像素**（编码时由 XiaoyaoCodec.rScaled 缩放） */
  r: number = 0;
  /** 连击频率 0..10 */
  freq: number = 0;
  /** 抬起时是否放掉鼠标左键：0/1/2 */
  upmouse: number = 0;
  /** MOBA 施法控制量（仅 type3 写包，==1 写 1，其余写 0） */
  mobaController: number = 0;
  /**
   * 压枪力度（原版 KeyBean.yaqiang；各 *Utman 面板的 drag_config_fps_fire_balance_seek_bar
   * → NormalUtman:121 setYaqiang(i)）。存 KeyBean.attribute，逍遥模式不进 acd 主包
   * （abw.e() 只在 type20 时把它当 support 写 0x2011）。
   */
  yaqiang: number = 0;
  /**
   * 按下/抬起延迟（原版 KeyBean.downupDelay；DoubleClickUtman 的
   * drag_config_down_up_delay_seek_bar，文案「二段抬枪缩小时长，毫秒级」）
   */
  downupDelay: number = 0;
  /**
   * 抬起时重置摇杆（原版 KeyBean.resetMotion；DoubleClickUtman 的
   * drag_config_reset_motion 开关，文案「重置摇杆」）
   */
  resetMotion: number = 0;
  /** 辅助射击切换键（内部键码，仅 type20） */
  switchKey: number = 0;
  /** 按键宏 id（仅 type23） */
  macroId: number = 0;
  /** 分身触点（设计坐标，type8 用） */
  points: Array<XyPoint> = [];
  /** 展示名（如「开火」「左摇杆」） */
  label: string = '';
}

/**
 * 一份可编辑映射：等价于逍遥模式的一份写入配置（`XyConfig`）+ 编辑器元信息。
 * `direction` / `mouse` / `motions` 是三个特殊控件，直接作为字段持有（与 `XyConfig` 同构），
 * 它们的 `r` 同样是**屏幕像素 px**，`hasRDevice/rDevice` 回显字段一律置 false/0（本层统一 px 域）。
 */
export class EditMapping {
  /** 映射标题（保存/列表展示用；不写设备包 —— 设备包头 32 字节是常量占位） */
  title: string = '我的映射';
  /** 数据描述（本地存档用；对应安卓 dragv_setting_save 的描述输入 →
   *  `save_data_description` → 数据库记录的 desc 字段。不写设备包） */
  desc: string = '';
  /** 游戏包名（可为空；不写设备包，仅用于列表/匹配） */
  game: string = '';
  /** 编码目标设备型号（`XyDeviceProfile.deviceType`，K3=6；==4 时编码器不写鼠标段） */
  deviceType: number = 6;
  /** 宽高比（`16:9` / `18:9` / `19.5:9`，来自预设行前缀，编辑器筛选/展示用） */
  ratio: string = '16:9';
  /** gameId（包头第 5 字节，0..255） */
  gameId: number = 0;
  /** 槽位：A=1 / M=2 */
  slot: number = 1;
  /** 屏幕短边像素（编码目标；`XiaoyaoCodec.encode` 的 screenMin） */
  screenMin: number = 1080;
  /** 方向盘，null = 无该控件（编码不写该段） */
  direction: XyDirection | null = null;
  /** 鼠标/视角，null = 无该控件 */
  mouse: XyMouse | null = null;
  /** 摇杆集合，空数组 = 无该控件 */
  motions: Array<XyMotion> = [];
  /** 按键控件集合（顺序即编码顺序） */
  controls: Array<EditControl> = [];
  /** 全局「连点键」开关（0 在编码器里等价于 171） */
  repeatSwitch: number = 0;
  /** type20 的 4 字节 support（写尾包 0x2011 用，通常全 0） */
  support: Uint8Array = new Uint8Array(4);
  /** 最后修改时间（毫秒；`EditStore.save` 会刷新它，`list()` 按其倒序） */
  updatedAt: number = 0;
}
