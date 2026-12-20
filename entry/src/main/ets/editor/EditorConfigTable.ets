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
import { XiaoyaoCodec, XyOp } from '../protocol/XiaoyaoCodec';
import { EditConst } from '../protocol/EditCodec';
import { EditControl } from '../protocol/EditModel';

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
 * #199（新基准 Android 1.30.3.3326 `z1/zh.java:148-179`）：鼠标键（`hjdevice/k.f(i)`：25-29 / 34-38）
 * 的普通按键列表在「按下抬起点击(21)」之后插入「辅助射击(22 → type20)」；该列表是动态的，见
 * `cfgItemsByKind(kind, keyRaw, ...)`。非鼠标键仍是上面的 7 项，顺序/索引完全不变。
 * 同一条件里「按键宏(27)」还会按 `!k.f(i) || (l() && version > 8.11.0)` 在鼠标键上隐藏
 * （K3/BLE 8.5 不显示）：见 `cfgItemsByKind` 的 `mouseMacroAllowed` 与「已有 type23 回读」特例。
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

/** #199：辅助射击（原版菜单 22 → KeyBean.type 20）——只插入到鼠标键的普通按键列表里 */
const CFG_ITEM_SHOT_ASSIST: CfgItem = new CfgItem('22', '辅助射击', '');

/** #199：辅助射击 4 档力度（support1..4）的档数 / 取值范围（Android 力度滑杆 min 0 max 100） */
export const SUPPORT_LEVEL_COUNT: number = 4;
export const SUPPORT_MIN: number = 0;
export const SUPPORT_MAX: number = 100;
/** #199：辅助射击「连点速度」freq 的滑杆范围与默认值（与连续点击共用 1..10 / 默认 5 的口径） */
export const SHOT_ASSIST_FREQ_MIN: number = 1;
export const SHOT_ASSIST_FREQ_MAX: number = 10;
export const SHOT_ASSIST_FREQ_DEFAULT: number = 5;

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
 * #199：左栏功能项 key（原版 acj.b 的功能编号字符串）→ 设备 KeyBean.type。
 * 22「辅助射击」→ DragViewConfigKeyShotAssistUtman setType(20)；其余同 CFG_ITEM_TYPES 的既有顺序。
 * 未收录返回 -1。有了它，动态列表（多/少一项）不必再按「下标」查 type 表。
 */
export function cfgTypeByItemKey(key: string): number {
  switch (key) {
    case '19': return XyOp.TYPE_NORMAL;
    case '16': return XyOp.TYPE_CLICK;
    case '21': return XyOp.TYPE_DOUBLE_POINT;
    case '23': return XyOp.TYPE_AUTO_CLICK;
    case '24': return XyOp.TYPE_MUTIPOINT;
    case '20': return XyOp.TYPE_KEEP_MOUSE;
    case '27': return XyOp.TYPE_MACRO_UTMAN;
    case '22': return XyOp.TYPE_FIREKEY_SUPPORT;
    default: return -1;
  }
}

/**
 * 按类别返回左栏功能项（返回副本，避免调用方改动共享表）。
 * 左栏功能项按控件种类取（DragViewConfigContainer.java:379-544 的 instanceof 分支）：
 *   DragViewMotion 摇杆 → acj.j() [200]；DragViewMouse 视角 → acj.g() [102]；
 *   DragViewDor 方向盘 → acj.i() [502]；其余普通按键 → CFG_ITEMS_KEY。
 *
 * #199：普通按键再按「鼠标键 keyCode」动态生成：
 *   25..29 / 34..38 → [19,16,21,22(辅助射击),23,24,20,(27 按键宏)]；
 *   其它 keyCode 或没选中控件（keyRaw=0）→ 原 7 项不变。
 * 「按键宏(27)」按 Android `!k.f(i) || (l() && version > 8.11.0)`：鼠标键在 K3(BLE)/低版本 USB 下
 * 默认隐藏（`mouseMacroAllowed=false`）；但当前 type 已是 type23（回读/导入/已绑定）时仍保留该项，
 * 否则 `cfgSelIndexByKind` 会把它判成「未映射类型」并显示「暂未开放」的只读提示。
 * @param keyRaw 当前选中控件的内部键码（0/未选中 → 旧表）
 * @param mouseMacroAllowed 是否允许鼠标键显示「按键宏」（USB 且固件 ≥8.11：DeviceHub.usbMacroMouseAllowed）
 * @param currentType 当前 KeyBean.type（仅用于保留已有 type23 的回读索引）
 */
export function cfgItemsByKind(kind: number, keyRaw: number = 0, mouseMacroAllowed: boolean = false,
  currentType: number = 0): Array<CfgItem> {
  if (kind === CfgKind.MOTION) {
    return CFG_ITEMS_MOTION.slice();
  }
  if (kind === CfgKind.MOUSE) {
    return CFG_ITEMS_MOUSE.slice();
  }
  if (kind === CfgKind.DIRECTION) {
    return CFG_ITEMS_DIRECTION.slice();
  }
  if (kind === CfgKind.KEY && XiaoyaoCodec.isMouseKey(keyRaw)) {
    const out: Array<CfgItem> = [];
    out.push(CFG_ITEMS_KEY[0]);
    out.push(CFG_ITEMS_KEY[1]);
    out.push(CFG_ITEMS_KEY[2]);
    out.push(CFG_ITEM_SHOT_ASSIST);
    out.push(CFG_ITEMS_KEY[3]);
    out.push(CFG_ITEMS_KEY[4]);
    out.push(CFG_ITEMS_KEY[5]);
    if (mouseMacroAllowed || currentType === XyOp.TYPE_MACRO_UTMAN) {
      out.push(CFG_ITEMS_KEY[6]);
    }
    return out;
  }
  return CFG_ITEMS_KEY.slice();
}

/**
 * 当前 type → 选中项索引（映射关系取 acj.c(int)；方向盘固定 0）。
 * #120：未映射的 type（如 3=MOBA模式、24/26/27 等本面板尚未实现属性页的类型）
 * 必须返回 -1，不能落到 0（「普通点击」）——落到 0 会让面板把它显示成普通点击并高亮，
 * 用户点这个被误标高亮的项时 onCfgItem 会把 type 静默改成 1，丢失原语义（MOBA 等）。
 * #199：按当前动态列表（同一 `cfgItemsByKind`）查下标，type20 只在鼠标键列表里能命中（index 3）。
 */
export function cfgSelIndexByKind(kind: number, type: number, keyRaw: number = 0,
  mouseMacroAllowed: boolean = false): number {
  if (kind === CfgKind.DIRECTION) {
    return 0;
  }
  if (kind === CfgKind.KEY) {
    const items: Array<CfgItem> = cfgItemsByKind(kind, keyRaw, mouseMacroAllowed, type);
    for (let i = 0; i < items.length; i++) {
      if (cfgTypeByItemKey(items[i].key) === type) {
        return i;
      }
    }
    return -1;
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
 * 单个普通按键功能项的说明文字（原版 drag_config_stv_doc，取 acj.a(Context,int) 原文；
 * 安卓无文案的项返回空串）。按功能项 key（原版菜单号）取，动态列表不会串位。
 */
export function cfgDocByItemKey(key: string): string {
  switch (key) {
    case '19': // acj.a(ctx,19) → DOC_OF_KEY_NORMAL
      return '普通模式，模拟一次在屏幕上的点击。';
    case '16': // acj.a(ctx,16) → DOC_OF_PRESS_CLICK
      return '按下按钮点击';
    case '21': // acj.a(ctx,21) → drag_view_config_one_key_two_clicking_mode
      return '弹窗模式：按下当前键点击红色区域，松开点击蓝色区域。';
    case '23': // acj.a(ctx,23) → DOC_OF_KEY_REPEAT
      return '连击模式，表示在屏幕上某一个点进行固定频率的点击。';
    case '24': // acj.a(ctx,24) → DOC_OF_KEY_DIVIDE
      return '点击设置区域，即可生成分身，最多可拥有两个分身，点击分身即可删除分身。';
    case '20': // acj.a(ctx,20) → DOC_OF_LOCAL_MOUSE
      return '适用于吃鸡类游戏小眼睛自由查看视角功能';
    case '27': // acj.a(ctx,27) → DOC_OF_RECORD_MACRO「模拟手指操作」（strings.xml:24；jadx 把
      // return 的 R.string 引用丢成了空，已由 smali 核实为 DOC_OF_RECORD_MACRO，见任务 #12）
      return '模拟手指操作';
    case '22': // #199：辅助射击（压枪）面板的说明（Android 原版 DragViewConfigKeyShotAssistUtman）
      return '辅助射击（压枪）：按住这个键时，按「配置 1~4」当前档的力度自动压枪。';
    default:
      return '';
  }
}

/**
 * 说明文字（原版 drag_config_stv_doc，取 acj.a(Context,int) 原文；安卓无文案的项返回空串）。
 * 方向盘/摇杆/视角按各自面板给出固定说明；普通按键按当前动态功能项（cfgItemsByKind）的
 * 第 sel 项取（#199 起普通按键列表随鼠标键动态变化，不能再按固定下标取）。
 */
export function cfgDocByKindAndSel(kind: number, sel: number, keyRaw: number = 0,
  mouseMacroAllowed: boolean = false, currentType: number = 0): string {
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
  if (sel < 0) {
    return '';
  }
  const items: Array<CfgItem> = cfgItemsByKind(kind, keyRaw, mouseMacroAllowed, currentType);
  if (sel >= items.length) {
    return '';
  }
  return cfgDocByItemKey(items[sel].key);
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

// ══════════════════════════════════════════════════════ #199：辅助射击（type20）4 档力度

/** 取第 level（0..3 → support1..4）档力度；越界返回 0（不改模型） */
export function supportValueAt(c: EditControl, level: number): number {
  if (level === 0) {
    return c.support1;
  }
  if (level === 1) {
    return c.support2;
  }
  if (level === 2) {
    return c.support3;
  }
  if (level === 3) {
    return c.support4;
  }
  return 0;
}

/** 写第 level（0..3 → support1..4）档力度，按 0..100 夹紧；level 越界不改（保持原值） */
export function setSupportValueAt(c: EditControl, level: number, value: number): void {
  const v: number = value < SUPPORT_MIN ? SUPPORT_MIN : (value > SUPPORT_MAX ? SUPPORT_MAX : value);
  if (level === 0) {
    c.support1 = v;
  } else if (level === 1) {
    c.support2 = v;
  } else if (level === 2) {
    c.support3 = v;
  } else if (level === 3) {
    c.support4 = v;
  }
}

/** 当前 4 档力度的只读快照（面板显示用，副本） */
export function supportValuesOf(c: EditControl): Array<number> {
  const out: Array<number> = [];
  out.push(c.support1);
  out.push(c.support2);
  out.push(c.support3);
  out.push(c.support4);
  return out;
}

/** support1..4 是否全 0（#199 切到 type20 时是否可从设备页快照带入 4 档力度的前置条件） */
export function isSupportAllZero(c: EditControl): boolean {
  return c.support1 === 0 && c.support2 === 0 && c.support3 === 0 && c.support4 === 0;
}

/** 单段 1~2 位十六进制字节 → 0..255；非法返回 -1（不用正则，避开 ArkTS 的额外限制） */
function parseHexByte(s: string): number {
  if (s.length < 1 || s.length > 2) {
    return -1;
  }
  let v: number = 0;
  for (let i = 0; i < s.length; i++) {
    const ch: number = s.charCodeAt(i);
    let d: number = -1;
    if (ch >= 48 && ch <= 57) { // '0'..'9'
      d = ch - 48;
    } else if (ch >= 65 && ch <= 70) { // 'A'..'F'
      d = ch - 55;
    } else if (ch >= 97 && ch <= 102) { // 'a'..'f'
      d = ch - 87;
    }
    if (d < 0) {
      return -1;
    }
    v = v * 16 + d;
  }
  return v;
}

/**
 * #199：解析 `HjProtocol.toHex` 风格的 4 字节压枪力度串（如 "12 13 1E 07"）。
 * 空串 / 少于或多于 4 段 / 任一段不是 1~2 位十六进制 → null（调用方据此「保持原值」）。
 * 与 DevicePage.recoilValues() 的 4 档口径一致（每段 & 0xFF 由 1~2 位长度保证）。
 */
export function parseRecoilSupport(hex: string): Array<number> | null {
  const trimmed: string = hex.trim();
  if (trimmed.length === 0) {
    return null;
  }
  const parts: Array<string> = trimmed.split(' ');
  const vals: Array<number> = [];
  for (let i = 0; i < parts.length; i++) {
    const p: string = parts[i].trim();
    if (p.length === 0) {
      continue; // 容忍连续空格
    }
    const v: number = parseHexByte(p);
    if (v < 0) {
      return null;
    }
    vals.push(v);
  }
  if (vals.length !== SUPPORT_LEVEL_COUNT) {
    return null;
  }
  return vals;
}

/**
 * #199：把设备页已读到的 4 档压枪力度（snapshot.xyRecoilParam）带入当前控件的 support1..4。
 * 只在 support 全 0 且快照可解析时复制；返回是否发生带入。
 * 依据：`abw.e():105-114` 只取第一个 type20 的 support1..4 写 0x2011，设备页读到的 4 档
 * 就是当前设备生效的值，用户刚把开火键改成辅助射击时应直接沿用，而不是清零。
 */
export function adoptRecoilSupportIfEmpty(c: EditControl, recoilHex: string): boolean {
  if (!isSupportAllZero(c)) {
    return false;
  }
  const vals: Array<number> | null = parseRecoilSupport(recoilHex);
  if (vals === null) {
    return false;
  }
  // #199 复核 5：快照 "00 00 00 00" 也属于「全 0」——没有可带入的力度，不能返回 true
  // 否则状态会谎称「已带入设备当前 4 档力度」。
  if (vals[0] === 0 && vals[1] === 0 && vals[2] === 0 && vals[3] === 0) {
    return false;
  }
  c.support1 = vals[0];
  c.support2 = vals[1];
  c.support3 = vals[2];
  c.support4 = vals[3];
  return true;
}
