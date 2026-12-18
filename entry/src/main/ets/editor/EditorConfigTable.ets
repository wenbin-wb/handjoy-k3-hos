/**
 * 编辑器设置面板的纯逻辑表（无 UI、无状态）：功能项、说明文档、UI 项 → 设备 type 映射。
 *
 * 来源（Android 版行为对照）：
 * - acj.b(int)（SettingConfigTypesUtils）：左栏功能项列表与名称；
 * - acj.a(Context, int)：右栏「说明文字」原文；
 * - acj.c(int)：当前 KeyBean.type → 选中功能项索引；
 * - 各 DragViewConfig*Utman 的 setType：点左栏功能项后写入设备的 KeyBean.type。
 *
 * 说明：此处只放常量表与纯函数；selectedUid / renderTick 等渲染状态仍由 EditorPage 持有。
 */
import { XyOp } from '../protocol/XiaoyaoCodec';
import { EditConst } from '../protocol/EditCodec';

/** 设置项类别（决定左栏功能项列表；对应原版 DragViewConfigContainer 的 instanceof 分支） */
export class CfgKind {
  /** 普通按键（DragViewKey） */
  static readonly KEY: number = 0;
  /** 方向盘（DragViewDor） */
  static readonly DIRECTION: number = 1;
  /** 摇杆（DragViewMotion） */
  static readonly MOTION: number = 2;
  /** 视角（DragViewMouse） */
  static readonly MOUSE: number = 3;
}

/** 设置面板左栏的一行设置项（对应安卓 drag_config_item_view.xml 的 40dp 行） */
export class CfgItem {
  key: string = '';
  label: string = '';
  value: string = '';

  constructor(key: string, label: string, value: string) {
    this.key = key;
    this.label = label;
    this.value = value;
  }
}

/**
 * 普通按键的基础功能项列表 —— 对照旧包 acj / 新包 z1/zh 的逍遥模式列表，
 * 名称取 SettingConfigTypesUtils.b(Context,int)，说明取 a(Context,int) 的原文：
 *   19 普通点击 / 16 按下点击 / 21 按下抬起点击 / 23 连续点击 / 24 分身模式 / 20 吃鸡视角 / 27 按键宏
 * 「MOBA模式(25)」在 K3 上不出现：条件 a.a() 为 deviceType==4
 *
 * 已知对齐缺口（新基准 Android 1.30.3.3326 `z1/zh.java:148-179`）：
 * - 键码 25-29/34-38（hjdevice/k.java f(i) 为 true）时会显示「辅助射击(22 → type20)」，并按固件版本决定
 *   是否隐藏「按键宏(27)」；本表尚未按 keycode/firmware 动态生成，也未实现 type20 的属性面板；
 * - 选定 type20 目前会落到通用说明而不是可用设置，所以故意不在这里暴露 22，待后续连同专属面板一起接。
 */
const CFG_ITEMS_KEY: Array<CfgItem> = [
  new CfgItem('19', '普通点击', ''),
  new CfgItem('16', '按下点击', ''),
  new CfgItem('21', '按下抬起点击', ''),
  new CfgItem('23', '连续点击', ''),
  new CfgItem('24', '分身模式', ''),
  new CfgItem('20', '吃鸡视角', ''),
  new CfgItem('27', '按键宏', '')
];

/**
 * 摇杆功能项：acj.j() 逍遥模式 = [200]，项名 acj.b(ctx,200) = 「普通点击」。
 * 名称出处（acj.b 的嵌套 if 按括号深度实算，z1/acj.java:331-431）：
 *   i==200 → :431 TIP_OF_KEY_NORMAL「普通点击」；i==700 → :429 同上；
 *   i==800 → :427 drag_view_config_one_key_two_clicking_mode_tag「弹窗模式」；
 *   switch 内 case 27 → break 落到 :425 TIP_KEY_RECORD_MACRO_UTMAN「按键宏」。
 * 即摇杆项的原版名称就是「普通点击」（其说明文案 acj.a(ctx,200)=DOC_OF_MOTION_NORMAL
 * 「摇杆普通设置。」能把两者区分开），按 1:1 复刻照抄。
 */
const CFG_ITEMS_MOTION: Array<CfgItem> = [new CfgItem('200', '普通点击', '')];

/** 视角功能项：acj.g() 逍遥模式 = [102]，项名 acj.b(ctx,102) = 「普通点击」 */
const CFG_ITEMS_MOUSE: Array<CfgItem> = [new CfgItem('102', '普通点击', '')];

/** 方向盘功能项：acj.i() 逍遥模式 = [502]，项名 acj.b(ctx,502) = 「基本设置」 */
const CFG_ITEMS_DIRECTION: Array<CfgItem> = [new CfgItem('502', '基本设置', '')];

/**
 * UI 功能项索引 → 设备 KeyBean.type（各 *Utman 的 setType 实测）。
 * 这是「面板项顺序」映射（顺序必须与 CFG_ITEMS_KEY 一致），不是按 key 字符串：
 *   19 普通点击 → 1      （DragViewConfigKeyNormalUtman:221 setType(1)）
 *   16 按下点击 → 17     （DragViewConfigKeyPressClick setType(17)）
 *   21 按下抬起点击 → 10 （DragViewConfigKeyDoubleClickUtman setType(10)）
 *   23 连续点击 → 7      （DragViewConfigKeyRepeatUtman setType(7)）
 *   24 分身模式 → 8      （DragViewConfigKeyDivideUtman:57 setType(8)）
 *   20 吃鸡视角 → 13     （DragViewConfigKeyLocalMUtman setType(13)）
 *   27 按键宏   → 23     （DragViewConfigKeyRecordMacroUtman2 setType(23)；#82 起通过宏面板绑定后才置 23）
 * acd.java 的主循环直接用 next.getType() 判断（case 1/10/17/20/…），没有归一化步骤，
 * 所以写进设备的必须是右列那套值。
 */
export const CFG_ITEM_TYPES: Array<number> = [
  XyOp.TYPE_NORMAL,
  XyOp.TYPE_CLICK,
  XyOp.TYPE_DOUBLE_POINT,
  XyOp.TYPE_AUTO_CLICK,
  XyOp.TYPE_MUTIPOINT,
  XyOp.TYPE_KEEP_MOUSE,
  XyOp.TYPE_MACRO_UTMAN
];

/**
 * 按类别返回左栏功能项（返回副本，避免调用方改动共享表）。
 * 左栏功能项按控件种类取（DragViewConfigContainer.java:379-544 的 instanceof 分支）：
 *   DragViewMotion 摇杆 → acj.j() [200]；DragViewMouse 视角 → acj.g() [102]；
 *   DragViewDor 方向盘 → acj.i() [502]；其余普通按键 → CFG_ITEMS_KEY。
 */
export function cfgItemsByKind(kind: number): Array<CfgItem> {
  if (kind === CfgKind.MOTION) {
    return CFG_ITEMS_MOTION.slice();
  }
  if (kind === CfgKind.MOUSE) {
    return CFG_ITEMS_MOUSE.slice();
  }
  if (kind === CfgKind.DIRECTION) {
    return CFG_ITEMS_DIRECTION.slice();
  }
  return CFG_ITEMS_KEY.slice();
}

/**
 * 当前 type → 选中项索引（映射关系取 acj.c(int)；方向盘固定 0）。
 * #120：未映射的 type（如 3=MOBA模式、20=辅助射击、24/26/27 等本面板尚未实现属性页的类型）
 * 必须返回 -1，不能落到 0（「普通点击」）——落到 0 会让面板把它显示成普通点击并高亮，
 * 用户点这个被误标高亮的项时 onCfgItem 会把 type 静默改成 1，丢失原语义（辅助射击/MOBA 等）。
 */
export function cfgSelIndexByKind(kind: number, type: number): number {
  if (kind === CfgKind.DIRECTION) {
    return 0;
  }
  if (type === XyOp.TYPE_NORMAL) {
    return 0;
  }
  if (type === 17) {
    return 1;
  }
  if (type === 10) {
    return 2;
  }
  if (type === 7) {
    return 3;
  }
  if (type === 8) {
    return 4;
  }
  if (type === 13) {
    return 5;
  }
  if (type === 23) {
    return 6;
  }
  return -1;
}

/**
 * 说明文字（原版 drag_config_stv_doc，取 acj.a(Context,int) 原文；安卓无文案的项返回空串）。
 * 方向盘/摇杆/视角按各自面板给出固定说明；普通按键按选中项索引（CFG_ITEMS_KEY 顺序）取。
 */
export function cfgDocByKindAndSel(kind: number, sel: number): string {
  if (kind === CfgKind.DIRECTION) {
    // acj.a(ctx,502) → drag_view_config_direction_basic_setting
    return '方向键，可在映射界面双指放大。';
  }
  if (kind === CfgKind.MOTION) {
    // acj.a(ctx,200) → DOC_OF_MOTION_NORMAL
    return '摇杆普通设置。';
  }
  if (kind === CfgKind.MOUSE) {
    // acj.a(ctx,102) → DOC_OF_MOUSE_NORMAL（与 100 共用）
    return '鼠标滑动方式，FPS移动速度，指针速度设置';
  }
  if (sel === 0) {
    // acj.a(ctx,19) → DOC_OF_KEY_NORMAL
    return '普通模式，模拟一次在屏幕上的点击。';
  }
  if (sel === 1) {
    // acj.a(ctx,16) → DOC_OF_PRESS_CLICK
    return '按下按钮点击';
  }
  if (sel === 2) {
    // acj.a(ctx,21) → drag_view_config_one_key_two_clicking_mode
    return '弹窗模式：按下当前键点击红色区域，松开点击蓝色区域。';
  }
  if (sel === 3) {
    // acj.a(ctx,23) → DOC_OF_KEY_REPEAT
    return '连击模式，表示在屏幕上某一个点进行固定频率的点击。';
  }
  if (sel === 4) {
    // acj.a(ctx,24) → DOC_OF_KEY_DIVIDE
    return '点击设置区域，即可生成分身，最多可拥有两个分身，点击分身即可删除分身。';
  }
  if (sel === 5) {
    // acj.a(ctx,20) → DOC_OF_LOCAL_MOUSE
    return '适用于吃鸡类游戏小眼睛自由查看视角功能';
  }
  if (sel === 6) {
    // acj.a(ctx,27) → DOC_OF_RECORD_MACRO「模拟手指操作」（strings.xml:24；jadx 把 return 的
    // R.string 引用丢成了空，已由 smali 核实为 DOC_OF_RECORD_MACRO，见任务 #12）
    return '模拟手指操作';
  }
  return '';
}

/**
 * 按当前选中控件判定设置面板类别（原 EditorPage.cfgKind 的纯逻辑，从页内迁出）。
 * 对应安卓 DragViewConfigContainer.java:379-544 的 instanceof 分支：方向盘 / 摇杆 / 视角 / 普通按键。
 * selectedUid 取值见 EditConst.UID_*；控件存在性（direction/motions/mouse 是否非空）由调用方从
 * mapping 读取后传入，未选中对应控件时按普通按键处理。
 */
export function cfgKindBySelection(selectedUid: string, hasDirection: boolean, hasMotion: boolean,
  hasMouse: boolean): number {
  if (hasDirection && selectedUid === EditConst.UID_DIRECTION) {
    return CfgKind.DIRECTION;
  }
  if (hasMotion && selectedUid === EditConst.UID_MOTION) {
    return CfgKind.MOTION;
  }
  if (hasMouse && selectedUid === EditConst.UID_MOUSE) {
    return CfgKind.MOUSE;
  }
  return CfgKind.KEY;
}
