/**
 * 按键宏编码自检：断言值全部由 **Java 源码手算**得出（`aby/aej/BaseBean/acv/adl/MacroKeyBean`
 * 逐行推导，独立算过一遍，不是从本 ArkTS 实现反推）。
 *
 * 覆盖：
 *  1) 点击（type 101）无延时/有时长/全时长三种字节串；
 *  2) 滑动（type 102）无时长/全时长/速度整型除法三种字节串；
 *  3) 时间换算 `ms / 15` 的整型截断（14ms → 0 档、15ms → 1 档、3825ms → 255 档、3840ms 回绕）；
 *  4) 滑动速度 `((int) sqrt(dx²+dy²)) / slide * 15` 的"先取整再整除"次序；
 *  5) 空动作（整份 0 字节）与非 101/102 的非法 type；
 *  6) 坐标变换 `[3240 - y, x]`；
 *  7) 容量：单宏 250 字节上限的边界（247/249 通过、251/253 报错）；
 *  8) 槽位：最多 5 个、空动作不占槽、超 5 个返回 -1、重复 macroId 取最后一个槽位；
 *  9) 校验规则：slideDuration = 0（源实现整型除零）、速度 > 255、坐标越界。
 */

import {
  MACRO_RUN_LOOP,
  MACRO_RUN_SINGLE,
  MACRO_SLOT_MAX,
  MACRO_TIME_UNIT_MS,
  MACRO_TYPE_CLICK,
  MACRO_TYPE_SLIDE,
  MacroAction,
  MacroDef,
  MacroSet
} from './MacroModel';
import { MacroCodec } from './MacroCodec';
import { MacroBindingInfo, MacroStore, MacroWritePlan } from './MacroStore';
import { EditControl, EditMapping } from './EditModel';
import { EditCodec } from './EditCodec';
import { XiaoyaoCodec, XyOp } from './XiaoyaoCodec';
import { XY_HEIGHT_PRECISION, XY_WIDTH_PRECISION, XyConfig } from './XiaoyaoModel';

/** 单条自检结果（契约类型） */
export class MacroTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** 屏幕短边（`encode` 不读它，这里固定传一个真实值以证明字节与它无关） */
const SCREEN_MIN: number = 1080;

// ────────────────────────────────────────────── 构造辅助

function mkAction(type: number, x: number, y: number): MacroAction {
  const a: MacroAction = new MacroAction();
  a.type = type;
  a.x = x;
  a.y = y;
  return a;
}

function mkClick(x: number, y: number, delayMs: number, durationMs: number): MacroAction {
  const a: MacroAction = mkAction(MACRO_TYPE_CLICK, x, y);
  a.delayMs = delayMs;
  a.durationMs = durationMs;
  return a;
}

function mkSlide(x: number, y: number, endX: number, endY: number, delayMs: number, startDurationMs: number,
  endDurationMs: number, slideDurationMs: number): MacroAction {
  const a: MacroAction = mkAction(MACRO_TYPE_SLIDE, x, y);
  a.endX = endX;
  a.endY = endY;
  a.delayMs = delayMs;
  a.startDurationMs = startDurationMs;
  a.endDurationMs = endDurationMs;
  a.slideDurationMs = slideDurationMs;
  return a;
}

function mkMacro(macroId: number, actions: Array<MacroAction>): MacroDef {
  const m: MacroDef = new MacroDef();
  m.macroId = macroId;
  m.name = `macro-${macroId}`;
  m.actions = actions;
  return m;
}

/** n 个「无延时无时长」的点击动作（每个 6 字节：01 X Y 03） */
function manyClicks(n: number, withDelay: number): MacroDef {
  const actions: Array<MacroAction> = [];
  for (let i = 0; i < n; i++) {
    // 坐标固定 (1000,2000)，i < withDelay 的动作带 100ms 延时（+2 字节）
    actions.push(mkClick(1000, 2000, i < withDelay ? 100 : 0, 0));
  }
  return mkMacro(1, actions);
}

// ────────────────────────────────────────────── 字节/断言工具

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

function check(items: Array<MacroTestItem>, name: string, expected: string, actual: string): void {
  const it: MacroTestItem = new MacroTestItem();
  it.name = name;
  it.expected = expected;
  it.actual = actual;
  it.pass = expected === actual;
  items.push(it);
}

function checkNum(items: Array<MacroTestItem>, name: string, expected: number, actual: number): void {
  check(items, name, `${expected}`, `${actual}`);
}

function checkBool(items: Array<MacroTestItem>, name: string, expected: boolean, actual: boolean): void {
  check(items, name, expected ? 'true' : 'false', actual ? 'true' : 'false');
}

/** 错误列表里是否含某个关键字（用于断言"报了这类错"） */
function hasError(errs: Array<string>, key: string): boolean {
  for (let i = 0; i < errs.length; i++) {
    if (errs[i].indexOf(key) >= 0) {
      return true;
    }
  }
  return false;
}

function errSummary(errs: Array<string>): string {
  if (errs.length === 0) {
    return '无错误';
  }
  let s: string = `${errs.length} 条`;
  for (let i = 0; i < errs.length; i++) {
    s += ` | ${errs[i]}`;
  }
  return s;
}

// ────────────────────────────────────────────── 自检主体

/**
 * 运行宏编码自检，返回逐条结果（UI 侧可直接渲染）。
 */
export function runMacroSelfTest(): Array<MacroTestItem> {
  const items: Array<MacroTestItem> = [];

  // ════════ 1. 点击（type 101）：aby.java:39-54,73,76 ════════
  // 设计坐标 (1000,2000) → 设备 (3240-2000, 1000) = (1240, 1000) = D8 04 / E8 03
  const clickPlain: MacroDef = mkMacro(1, [mkClick(1000, 2000, 0, 0)]);
  check(items, '点击：无延时无时长 → 01 X Y 03 00',
    '01 D8 04 E8 03 03 00', hex(MacroCodec.encode(clickPlain, SCREEN_MIN)));
  checkNum(items, '点击：无延时无时长长度=7', 7, MacroCodec.encode(clickPlain, SCREEN_MIN).length);

  // 延时 100/15=6；时长 150/15=10(0x0A)
  const clickFull: MacroDef = mkMacro(1, [mkClick(1000, 2000, 100, 150)]);
  check(items, '点击：延时100ms + 时长150ms → 20 06 … 20 0A 03 00',
    '20 06 01 D8 04 E8 03 20 0A 03 00', hex(MacroCodec.encode(clickFull, SCREEN_MIN)));
  checkNum(items, '点击：全时长长度=11', 11, MacroCodec.encode(clickFull, SCREEN_MIN).length);

  // 整型截断：延时 14ms → 14/15 = 0 → 写 20 00；15ms → 1
  const clickTrunc: MacroDef = mkMacro(1, [mkClick(1000, 2000, 14, 15)]);
  check(items, '点击：延时14ms→0档、时长15ms→1档（整型截断）',
    '20 00 01 D8 04 E8 03 20 01 03 00', hex(MacroCodec.encode(clickTrunc, SCREEN_MIN)));

  // 坐标边界 (0,0) → (3240, 0) = A8 0C / 00 00
  const clickOrigin: MacroDef = mkMacro(1, [mkClick(0, 0, 0, 0)]);
  check(items, '点击：设计坐标(0,0) → 设备(3240,0)',
    '01 A8 0C 00 00 03 00', hex(MacroCodec.encode(clickOrigin, SCREEN_MIN)));

  // ════════ 2. 滑动（type 102）：aby.java:55-71 ════════
  // 起 (1000,2000)→设备(1240,1000)；终 (2000,1000)→设备(2240,2000)=C0 08/D0 07
  // dist = sqrt(1000²+1000²) = 1414.21 → (int)1414 → 1414/90 = 15 → 15*15 = 225 = E1
  const slidePlain: MacroDef = mkMacro(2, [mkSlide(1000, 2000, 2000, 1000, 0, 0, 0, 90)]);
  check(items, '滑动：无时长 → 01 X Y 02 <speed> endX endY 03 00',
    '01 D8 04 E8 03 02 E1 C0 08 D0 07 03 00', hex(MacroCodec.encode(slidePlain, SCREEN_MIN)));
  checkNum(items, '滑动：无时长长度=13', 13, MacroCodec.encode(slidePlain, SCREEN_MIN).length);

  // 延时 45/15=3；按下停留 30/15=2；抬起前 60/15=4；速度同 225
  const slideFull: MacroDef = mkMacro(2, [mkSlide(1000, 2000, 2000, 1000, 45, 30, 60, 90)]);
  check(items, '滑动：延时45ms+按下停留30ms+抬起前60ms',
    '20 03 01 D8 04 E8 03 20 02 02 E1 C0 08 D0 07 20 04 03 00',
    hex(MacroCodec.encode(slideFull, SCREEN_MIN)));
  checkNum(items, '滑动：全时长长度=19（动作 18 字节 + 宏尾 1 字节）', 19,
    MacroCodec.encode(slideFull, SCREEN_MIN).length);

  // 速度整型除法：dy=900 → (int)sqrt(810000)=900 → 900/90=10 → 150 = 96
  const slideSpeed: MacroDef = mkMacro(3, [mkSlide(1000, 2000, 1900, 2000, 0, 0, 0, 90)]);
  check(items, '滑动：速度整型除法 900/90*15=150(0x96)',
    '01 D8 04 E8 03 02 96 D8 04 6C 07 03 00', hex(MacroCodec.encode(slideSpeed, SCREEN_MIN)));

  // 速度表达式次序（aby.java:62）：先对 sqrt 截断、再整除、再 *15
  checkNum(items, '速度：dist1414/slide90 → 225（若先算 1414.21/90*15 会得 235）', 225,
    MacroCodec.slideSpeed([1240, 1000], [2240, 2000], 90));
  checkNum(items, '速度：dist89/slide45 → 15（89/45 整除=1）', 15,
    MacroCodec.slideSpeed([0, 0], [89, 0], 45));
  checkNum(items, '速度：起终同点 → 0', 0, MacroCodec.slideSpeed([1240, 1000], [1240, 1000], 90));

  // slideDuration=0：源实现整型除零（会抛 ArithmeticException），本移植写 speed=0 且留痕
  const slideZero: MacroDef = mkMacro(4, [mkSlide(1000, 2000, 2000, 1000, 0, 0, 0, 0)]);
  check(items, '滑动：slideDuration=0 → speed 写 0（源实现此处抛异常）',
    '01 D8 04 E8 03 02 00 C0 08 D0 07 03 00', hex(MacroCodec.encode(slideZero, SCREEN_MIN)));
  checkBool(items, '滑动：slideDuration=0 时 lastEncodeNote 非空', true,
    MacroCodec.lastEncodeNote.length > 0);
  checkBool(items, '滑动：slideDuration=0 被 validate 拦下', true,
    hasError(MacroCodec.validate(slideZero), 'slideDurationMs'));

  // ════════ 3. 空动作 / 非法 type ════════
  const empty: MacroDef = mkMacro(5, []);
  checkNum(items, '空动作：encode 长度=0（aby.java:75 的尾部 00 也不写）', 0,
    MacroCodec.encode(empty, SCREEN_MIN).length);
  checkBool(items, '空动作：validate 报错', true,
    hasError(MacroCodec.validate(empty), '没有任何动作'));

  const badType: MacroDef = mkMacro(6, [mkAction(103, 1000, 2000)]);
  check(items, '非法 type=103：switch 无分支 → 只写 01 X Y 03 00',
    '01 D8 04 E8 03 03 00', hex(MacroCodec.encode(badType, SCREEN_MIN)));
  checkBool(items, '非法 type=103：validate 报错', true,
    hasError(MacroCodec.validate(badType), '不是 101'));

  // ════════ 4. 坐标变换（BaseBean.java:52-57）════════
  const p0: Array<number> = MacroCodec.devicePoint(0, 0);
  const p1: Array<number> = MacroCodec.devicePoint(1098, 2376);
  const p2: Array<number> = MacroCodec.devicePoint(XY_WIDTH_PRECISION, XY_HEIGHT_PRECISION);
  check(items, '坐标变换：devicePoint(0,0)/(1098,2376)/(5760,3240)',
    '3240,0 | 864,1098 | 0,5760',
    `${p0[0]},${p0[1]} | ${p1[0]},${p1[1]} | ${p2[0]},${p2[1]}`);
  const badCoord: MacroDef = mkMacro(7, [mkClick(0, XY_HEIGHT_PRECISION + 1, 0, 0)]);
  checkBool(items, '坐标越界（y>3240 → deviceX 变负）validate 报错', true,
    hasError(MacroCodec.validate(badCoord), '超出设计坐标'));

  // ════════ 5. 容量：单宏 250 字节上限（adl.java:135-137）════════
  // 每个点击动作 6 字节，尾部 00 1 字节；带延时再 +2。
  // 41 个 = 247；41 个其中 1 个带延时 = 249；其中 2 个带延时 = 251；42 个 = 253。
  const len247: MacroDef = manyClicks(41, 0);
  const len249: MacroDef = manyClicks(41, 1);
  const len251: MacroDef = manyClicks(41, 2);
  const len253: MacroDef = manyClicks(42, 0);
  checkNum(items, '长度：41 点击 = 247 字节', 247, MacroCodec.encodedLength(len247));
  checkNum(items, '长度：41 点击(1 个带延时) = 249 字节', 249, MacroCodec.encodedLength(len249));
  checkNum(items, '长度：41 点击(2 个带延时) = 251 字节', 251, MacroCodec.encodedLength(len251));
  checkNum(items, '长度：42 点击 = 253 字节', 253, MacroCodec.encodedLength(len253));
  check(items, '长度：247 字节通过校验', '无错误', errSummary(MacroCodec.validate(len247)));
  check(items, '长度：249 字节通过校验（250 以内最大可取值）', '无错误',
    errSummary(MacroCodec.validate(len249)));
  checkBool(items, '长度：251 字节超限报错', true,
    hasError(MacroCodec.validate(len251), '超过单宏上限 250'));
  checkBool(items, '长度：253 字节超限报错', true,
    hasError(MacroCodec.validate(len253), '超过单宏上限 250'));
  checkNum(items, '长度：253 字节仍完整落在 300 字节缓冲内', 253,
    MacroCodec.encode(len253, SCREEN_MIN).length);
  checkBool(items, '长度：253 字节未触发缓冲截断标记', false, MacroCodec.lastEncodeTruncated);

  // ════════ 6. 时间档位边界（ms/15 只能占 1 字节）════════
  const t255: MacroDef = mkMacro(8, [mkClick(1000, 2000, 255 * MACRO_TIME_UNIT_MS, 0)]);
  const tWrap: MacroDef = mkMacro(9, [mkClick(1000, 2000, 256 * MACRO_TIME_UNIT_MS, 0)]);
  check(items, '时间：3825ms=255 档，通过校验', '无错误', errSummary(MacroCodec.validate(t255)));
  checkBool(items, '时间：3840ms=256 档回绕，validate 报错', true,
    hasError(MacroCodec.validate(tWrap), '超过单字节上限'));

  // 速度 > 255：起点 (0,3240)→设备(0,0)，终点 (5760,0)→设备(3240,5760)
  // dist = sqrt(3240²+5760²) = 6608.7 → 6608；6608/1*15 = 99120 → 超出单字节
  const fastSlide: MacroDef = mkMacro(10, [mkSlide(0, 3240, XY_WIDTH_PRECISION, 0, 0, 0, 0, 1)]);
  checkNum(items, '速度：极端滑动 dist6608/slide1 = 99120', 99120,
    MacroCodec.slideSpeed(MacroCodec.devicePoint(0, 3240), MacroCodec.devicePoint(XY_WIDTH_PRECISION, 0), 1));
  checkBool(items, '速度：99120 > 255 被 validate 拦下', true,
    hasError(MacroCodec.validate(fastSlide), '速度值 99120'));

  // ════════ 7. 槽位映射（acv.java:255-265 + acd.a 覆盖语义）════════
  // 7 个宏：id22 没有动作（不占槽），其余 6 个竞争 5 个槽位
  const set: MacroSet = new MacroSet();
  set.macros = [
    mkMacro(11, [mkClick(1000, 2000, 0, 0)]),
    mkMacro(22, []),
    mkMacro(33, [mkClick(1000, 2000, 0, 0)]),
    mkMacro(44, [mkClick(1000, 2000, 0, 0)]),
    mkMacro(55, [mkClick(1000, 2000, 0, 0)]),
    mkMacro(66, [mkClick(1000, 2000, 0, 0)]),
    mkMacro(77, [mkClick(1000, 2000, 0, 0)])
  ];
  const order: Array<MacroDef> = MacroCodec.orderForDevice(set);
  let orderIds: string = '';
  for (let i = 0; i < order.length; i++) {
    orderIds += (i > 0 ? ',' : '') + `${order[i].macroId}`;
  }
  check(items, '槽位：前 5 个且有动作的宏（空动作宏不占槽）', '11,33,44,55,66', orderIds);
  checkNum(items, '槽位：上限 = 5（acv.java:262）', 5, MacroCodec.MAX_MACROS);
  checkNum(items, '槽位：MAX_MACROS 与 MacroSet 上限常量一致', MACRO_SLOT_MAX, MacroCodec.MAX_MACROS);
  check(items, '槽位：id11/33/44/55/66 → 0..4',
    '0,1,2,3,4', [
      MacroCodec.slotIndexOf(set, 11), MacroCodec.slotIndexOf(set, 33),
      MacroCodec.slotIndexOf(set, 44), MacroCodec.slotIndexOf(set, 55),
      MacroCodec.slotIndexOf(set, 66)
    ].join(','));
  check(items, '槽位：空动作宏 id22 → -1', '-1', `${MacroCodec.slotIndexOf(set, 22)}`);
  check(items, '槽位：第 6 个宏 id77 → -1（不写 [136][key][5]）', '-1',
    `${MacroCodec.slotIndexOf(set, 77)}`);
  check(items, '槽位：不存在的 id999 → -1', '-1', `${MacroCodec.slotIndexOf(set, 999)}`);

  // 重复 macroId：原版不去重（会被写进两个槽），acd.a 后写覆盖 → 取最后一个槽位
  const dup: MacroSet = new MacroSet();
  dup.macros = [
    mkMacro(5, [mkClick(1000, 2000, 0, 0)]),
    mkMacro(6, [mkClick(1000, 2000, 0, 0)]),
    mkMacro(5, [mkClick(1000, 2000, 0, 0)])
  ];
  const dupOrder: Array<MacroDef> = MacroCodec.orderForDevice(dup);
  let dupIds: string = '';
  for (let i = 0; i < dupOrder.length; i++) {
    dupIds += (i > 0 ? ',' : '') + `${dupOrder[i].macroId}`;
  }
  check(items, '槽位：重复 macroId 不去重，占 2 个槽', '5,6,5', dupIds);
  check(items, '槽位：重复 macroId 取最后出现的槽位（HashMap 覆盖）', '2,1',
    `${MacroCodec.slotIndexOf(dup, 5)},${MacroCodec.slotIndexOf(dup, 6)}`);

  // 空集合
  const none: MacroSet = new MacroSet();
  checkNum(items, '槽位：空宏集合 → 0 个待写', 0, MacroCodec.orderForDevice(none).length);
  check(items, '槽位：空宏集合 slotIndexOf → -1', '-1', `${MacroCodec.slotIndexOf(none, 1)}`);

  // ════════ 8. 尾部字节与整宏形状 ════════
  // 两个点击动作：01 X Y 03 | 01 X Y 03 | 00（动作间没有分隔，只有宏尾 00）
  const twoClicks: MacroDef = mkMacro(12, [mkClick(1000, 2000, 0, 0), mkClick(0, 0, 0, 0)]);
  check(items, '整宏：两个动作首尾相接 + 宏尾 00',
    '01 D8 04 E8 03 03 01 A8 0C 00 00 03 00', hex(MacroCodec.encode(twoClicks, SCREEN_MIN)));
  checkNum(items, '整宏：两个点击 = 13 字节', 13, MacroCodec.encodedLength(twoClicks));
  checkNum(items, '整宏：最后一个字节是 00（aby.java:76）', 0,
    MacroCodec.encode(twoClicks, SCREEN_MIN)[MacroCodec.encode(twoClicks, SCREEN_MIN).length - 1]);

  // ════════ 9. 参数独立性：screenMin 不参与字节（aby.java 无屏幕换算）════════
  const scr0: Uint8Array = MacroCodec.encode(twoClicks, 0);
  const scr1: Uint8Array = MacroCodec.encode(twoClicks, 4320);
  checkBool(items, '参数：screenMin 不影响宏字节（0 与 4320 输出相同）', true,
    hex(scr0) === hex(scr1));

  // ════════ 10. 合法宏整体校验为绿 ════════
  const okMacro: MacroDef = mkMacro(13, [
    mkClick(1000, 2000, 100, 150),
    mkSlide(1000, 2000, 2000, 1000, 45, 30, 60, 90)
  ]);
  check(items, '校验：一个点击 + 一个滑动 → 无错误', '无错误', errSummary(MacroCodec.validate(okMacro)));
  // 点击动作 10 字节 + 滑动动作 18 字节 + 宏尾 00 1 字节 = 29
  checkNum(items, '校验：点击+滑动 = 10 + 18 + 宏尾 1 = 29', 29, MacroCodec.encodedLength(okMacro));
  checkNum(items, '校验：点击+滑动实际字节数 = 29', 29, MacroCodec.encode(okMacro, 0).length);

  // ════════ 11. #82 宏库 ↔ type23 绑定 / 0x2100 槽位（纯逻辑，不碰 UI/BLE）════════
  // 绑定：1 个宏（1 个点击动作）→ type23 按键 → toXy → encode → decode 回槽位 0（0 起）
  const map1: EditMapping = EditCodec.blank();
  const bm1: MacroDef = MacroStore.addMacro(map1.macros);
  bm1.actions.push(mkClick(1000, 2000, 0, 0));
  const bk1: EditControl = EditCodec.addControl(map1, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  bk1.keyRaw = 107; // A
  bk1.macroId = bm1.macroId;
  bk1.macroValid = true;
  bk1.macroIndex = -1;
  MacroStore.syncBindings(map1);
  check(items, '#82 绑定：syncBindings 后 type23 → macroValid=true、macroIndex=-1（保存时重算槽位）',
    'true,-1', `${bk1.macroValid},${bk1.macroIndex}`);
  const xcfg1: XyConfig = EditCodec.toXy(map1, 1080);
  const xb1: Uint8Array = XiaoyaoCodec.encode(xcfg1, 1080);
  const xd1: XyConfig = XiaoyaoCodec.decode(xb1);
  check(items, '#82 往返：encode→decode 得 type23 键，macroIndex=0（abyVar.a(i) 槽位 0 起）',
    '23,0', xd1.keys.length === 1 ? `${xd1.keys[0].type},${xd1.keys[0].macroIndex}` : `keys=${xd1.keys.length}`);
  const xb1b: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(EditCodec.fromXy(xd1, 1080), 1080), 1080);
  check(items, '#82 往返：decode 的 macroIndex 回显 → 重编码字节一致（不依赖 macroId）',
    hex(xb1), hex(xb1b));

  // 回读后保留宏库 → relinkReadback 按槽位 0 关联回 macroId，再 encode 字节一致
  const mapR: EditMapping = EditCodec.fromXy(xd1, 1080);
  mapR.macros = MacroStore.cloneMacros(map1.macros);
  const relinked: number = MacroStore.relinkReadback(mapR);
  const relKind: string = mapR.controls.length === 1
    ? `${mapR.controls[0].macroId},${mapR.controls[0].macroValid},${mapR.controls[0].macroIndex}` : '-';
  check(items, '#82 回读：relinkReadback 按槽位把 macroId 关联回宏库（macroValid=true、macroIndex=-1）',
    `1,${bm1.macroId},true,-1`, `${relinked},${relKind}`);
  const xbR: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(mapR, 1080), 1080);
  check(items, '#82 回读：relink 后重编码与回读字节一致', hex(xb1), hex(xbR));

  // 两个 type23 按键按 keys 顺序占槽 0/1（与 XiaoyaoCodec.macroIndexMap 一致）
  const map2: EditMapping = EditCodec.blank();
  const a2: MacroDef = MacroStore.addMacro(map2.macros);
  a2.actions.push(mkClick(1000, 2000, 0, 0));
  const b2: MacroDef = MacroStore.addMacro(map2.macros);
  b2.actions.push(mkClick(1000, 2000, 0, 0));
  const k2a: EditControl = EditCodec.addControl(map2, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  k2a.keyRaw = 107;
  k2a.macroId = a2.macroId;
  k2a.macroValid = true;
  k2a.macroIndex = -1;
  const k2b: EditControl = EditCodec.addControl(map2, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  k2b.keyRaw = 108;
  k2b.macroId = b2.macroId;
  k2b.macroValid = true;
  k2b.macroIndex = -1;
  MacroStore.syncBindings(map2);
  const xd2: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(EditCodec.toXy(map2, 1080), 1080));
  let slots2: string = '';
  for (let i = 0; i < xd2.keys.length; i++) {
    slots2 += (i > 0 ? ',' : '') + `${xd2.keys[i].macroIndex}`;
  }
  check(items, '#82 槽位：两 type23 按 keys 顺序 → macroIndex 0,1', '0,1', slots2);
  const plans2: Array<MacroWritePlan> = MacroStore.plansForWrite(map2, 1080);
  check(items, '#82 写包计划：槽位 0,1 且按按键顺序对应宏 id', `0/${a2.macroId}|1/${b2.macroId}`,
    plans2.map((p: MacroWritePlan): string => `${p.slot}/${p.macro.macroId}`).join('|'));
  check(items, '#82 写包计划：槽位 0 字节 == MacroCodec.encode(宏)', hex(MacroCodec.encode(a2, 1080)),
    plans2.length === 2 ? hex(plans2[0].bytes) : '-');
  check(items, '#82 槽位：slotOfMacro(a)=0、slotOfMacro(b)=1',
    `0,1`, `${MacroStore.slotOfMacro(map2, a2.macroId)},${MacroStore.slotOfMacro(map2, b2.macroId)}`);

  // 交换按键绑定顺序 → 槽位随按键顺序变化（不是宏库数组顺序）
  k2a.macroId = b2.macroId;
  k2b.macroId = a2.macroId;
  MacroStore.syncBindings(map2);
  const xd2b: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(EditCodec.toXy(map2, 1080), 1080));
  let slots2b: string = '';
  for (let i = 0; i < xd2b.keys.length; i++) {
    slots2b += (i > 0 ? ',' : '') + `${xd2b.keys[i].macroIndex}`;
  }
  check(items, '#82 槽位：交换绑定后仍按 keys 顺序 → macroIndex 0,1', '0,1', slots2b);
  const plans2b: Array<MacroWritePlan> = MacroStore.plansForWrite(map2, 1080);
  check(items, '#82 槽位：交换后写包计划 = b 在槽 0、a 在槽 1', `${b2.macroId},${a2.macroId}`,
    `${plans2b.length === 2 ? plans2b[0].macro.macroId : -1},${plans2b.length === 2 ? plans2b[1].macro.macroId : -1}`);

  // 同一宏被两个 type23 引用：占 2 个槽，按键都指向最后槽位（HashMap 覆盖，acv.java:260）
  const mapD: EditMapping = EditCodec.blank();
  const dm: MacroDef = MacroStore.addMacro(mapD.macros);
  dm.actions.push(mkClick(1000, 2000, 0, 0));
  for (let i = 0; i < 2; i++) {
    const kd: EditControl = EditCodec.addControl(mapD, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
    kd.keyRaw = 107 + i;
    kd.macroId = dm.macroId;
    kd.macroValid = true;
    kd.macroIndex = -1;
  }
  MacroStore.syncBindings(mapD);
  const xdD: XyConfig = XiaoyaoCodec.decode(XiaoyaoCodec.encode(EditCodec.toXy(mapD, 1080), 1080));
  check(items, '#82 重复引用：两个按键都写 macroIndex=1（acd.a HashMap 后写覆盖）且占 2 槽',
    `1,1|2|1`,
    `${xdD.keys.length === 2 ? xdD.keys[0].macroIndex : -1},${xdD.keys.length === 2 ? xdD.keys[1].macroIndex : -1}` +
      `|${MacroStore.collectDeviceMacros(mapD).length}|${MacroStore.slotOfMacro(mapD, dm.macroId)}`);

  // 无动作宏绑定：macroValid=false、不占槽、写外设校验报「未生效」
  const mapE: EditMapping = EditCodec.blank();
  const em: MacroDef = MacroStore.addMacro(mapE.macros);
  const ek: EditControl = EditCodec.addControl(mapE, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  ek.keyRaw = 107;
  ek.macroId = em.macroId;
  ek.macroValid = true;
  ek.macroIndex = -1;
  MacroStore.syncBindings(mapE);
  check(items, '#82 无动作：syncBindings → macroValid=false、不占槽、collect=0',
    'false,0,-1', `${ek.macroValid},${MacroStore.collectDeviceMacros(mapE).length},${ek.macroIndex}`);
  checkBool(items, '#82 无动作：validateForWrite 报「未生效」（不假装成功）', true,
    hasError(MacroStore.validateForWrite(mapE), '未生效'));

  // 合法绑定：validateForWrite 无错误；slideDuration=0 报错；runMode 不进字节
  const mapV: EditMapping = EditCodec.blank();
  const vm: MacroDef = MacroStore.addMacro(mapV.macros);
  vm.actions.push(mkClick(1000, 2000, 0, 0));
  const vk: EditControl = EditCodec.addControl(mapV, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  vk.keyRaw = 107;
  vk.macroId = vm.macroId;
  vk.macroValid = true;
  vk.macroIndex = -1;
  MacroStore.syncBindings(mapV);
  check(items, '#82 校验：合法绑定 validateForWrite 无错误', '无错误', errSummary(MacroStore.validateForWrite(mapV)));
  const vx1: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(mapV, 1080), 1080);
  vm.runMode = 2;
  const vx2: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(mapV, 1080), 1080);
  // #96：1.30.3.3326 z1/yx.java:45-51 → 循环宏 yx 会编进 0x2100 字节（旧 aby 不读 runMode 已过期）。
  // 注意 XiaoyaoCodec.encode 不出宏字节（宏走 0x2100 单独下发），这里要断言 MacroCodec.encode。
  checkBool(items, '#96 回归：XiaoyaoCodec 映射包仍不含宏字节（runMode 不改映射包）', true,
    hex(vx1) === hex(vx2));
  vm.runMode = MACRO_RUN_SINGLE;
  check(items, '#96 循环宏：单次 1 个点击动作为 6+1 字节（aby/yx 首遍）',
    '01 D8 04 E8 03 03 00', hex(MacroCodec.encode(vm, 1080)));
  vm.runMode = MACRO_RUN_LOOP;
  check(items, '#96 循环宏（runMode=2）：首遍 + 过滤后第二遍 + [22][06] + [00]（yx.java:45-51）',
    '01 D8 04 E8 03 03 01 D8 04 E8 03 03 22 06 00', hex(MacroCodec.encode(vm, 1080)));
  checkNum(items, '#96 循环宏 encodedLength=15（首遍7 + 二遍6 + 22 06）', 15,
    MacroCodec.encodedLength(vm));
  vm.actions[0].cancelRepeat = true;
  check(items, '#96 循环宏过滤 cancelRepeat：唯一动作被过滤 → 不追加第二遍/[22]（等于单次字节）',
    '01 D8 04 E8 03 03 00', hex(MacroCodec.encode(vm, 1080)));
  vm.actions[0].cancelRepeat = false;
  // 循环宏缓冲上限：USB 500B 缓冲下可编码的循环宏（>300B）不再截断
  const loopLong: MacroDef = new MacroDef();
  loopLong.runMode = MACRO_RUN_LOOP;
  for (let i = 0; i < 30; i++) {
    loopLong.actions.push(mkClick(1000, 2000, 0, 0)); // 每遍 6*30=180B；两遍 360 + 2 + 1 = 363B
  }
  const loopLongBytes: Uint8Array = MacroCodec.encode(loopLong, 1080, 500);
  checkNum(items, '#96 循环宏 363B 在 USB 500B 缓冲可编码且不截断', 363,
    loopLongBytes.length);
  MacroCodec.encode(loopLong, 1080, 300);
  checkBool(items, '#96 循环宏 363B 用旧 300B 缓冲会截断（truncated=true）', true,
    MacroCodec.lastEncodeTruncated);
  const vBad: MacroDef = MacroStore.cloneMacro(vm);
  vBad.actions[0].type = MACRO_TYPE_SLIDE;
  vBad.actions[0].slideDurationMs = 0;
  const vMapBad: EditMapping = EditCodec.blank();
  vMapBad.macros.push(vBad);
  const vkb: EditControl = EditCodec.addControl(vMapBad, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  vkb.keyRaw = 107;
  vkb.macroId = vBad.macroId;
  vkb.macroValid = true;
  vkb.macroIndex = -1;
  checkBool(items, '#82 校验：绑定宏 slideDurationMs=0 → validateForWrite 报错', true,
    hasError(MacroStore.validateForWrite(vMapBad), 'slideDurationMs'));

  // 默认值（MacroKeyBean.java:18-19：duration=15 / slideDuration=90）与克隆深拷贝
  const dClick: MacroAction = MacroStore.newAction(MACRO_TYPE_CLICK);
  const dSlide: MacroAction = MacroStore.newAction(MACRO_TYPE_SLIDE);
  check(items, '#82 默认值：新点击 durationMs=15；新滑动 slideDurationMs=90',
    '15,90', `${dClick.durationMs},${dSlide.slideDurationMs}`);
  const srcClone: MacroDef = MacroStore.cloneMacro(bm1);
  srcClone.actions[0].x = 4321;
  srcClone.name = 'changed';
  check(items, '#82 克隆：cloneMacro 深拷贝，改副本不影响原宏',
    `1000,${bm1.name}`, `${bm1.actions[0].x},${bm1.name}`);
  const infos: Array<MacroBindingInfo> = MacroStore.bindingInfos(map2);
  check(items, '#82 绑定列表：2 个 type23 → macroName/slot 与按键顺序一致（已交换绑定）',
    `0/${b2.name}|1/${a2.name}`,
    infos.map((b: MacroBindingInfo): string => `${b.slot}/${b.macroName}`).join('|'));
  const mapLegacy: EditMapping = EditCodec.blank();
  const lk: EditControl = EditCodec.addControl(mapLegacy, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  lk.keyRaw = 107;
  lk.macroIndex = 2;
  MacroStore.syncBindings(mapLegacy);
  const li: Array<MacroBindingInfo> = MacroStore.bindingInfos(mapLegacy);
  check(items, '#82 回读 legacy：macroId=0/macroIndex=2 原样保留并显示 legacySlot=2、slot=-1',
    '2,-1,2,false',
    li.length === 1 ? `${li[0].legacySlot},${li[0].slot},${lk.macroIndex},${lk.macroValid}` : '-');

  // 槽位归一 + 回读反查：绑定顺序与宏库创建顺序相反时，normalizeLibraryOrder 保证回读能反查正确宏
  const mapN: EditMapping = EditCodec.blank();
  const nA: MacroDef = MacroStore.addMacro(mapN.macros);
  nA.actions.push(mkClick(1000, 2000, 0, 0));
  const nB: MacroDef = MacroStore.addMacro(mapN.macros);
  nB.actions.push(mkClick(1000, 2000, 0, 0));
  const nk1: EditControl = EditCodec.addControl(mapN, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  nk1.keyRaw = 107;
  nk1.macroId = nB.macroId; // 第一个按键先绑「后创建」的 B
  nk1.macroValid = true;
  nk1.macroIndex = -1;
  const nk2: EditControl = EditCodec.addControl(mapN, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
  nk2.keyRaw = 108;
  nk2.macroId = nA.macroId;
  nk2.macroValid = true;
  nk2.macroIndex = -1;
  MacroStore.syncBindings(mapN);
  const nxb: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(mapN, 1080), 1080);
  MacroStore.normalizeLibraryOrder(mapN);
  let nOrder: string = '';
  for (let i = 0; i < mapN.macros.length; i++) {
    nOrder += (i > 0 ? ',' : '') + `${mapN.macros[i].macroId}`;
  }
  check(items, '#82 归序：normalizeLibraryOrder → 宏库顺序 = 当前槽位顺序（B,A）',
    `${nB.macroId},${nA.macroId}`, nOrder);
  const nxb2: Uint8Array = XiaoyaoCodec.encode(EditCodec.toXy(mapN, 1080), 1080);
  checkBool(items, '#82 归序：不改编码字节', true, hex(nxb) === hex(nxb2));
  const nxd: XyConfig = XiaoyaoCodec.decode(nxb2);
  const nMapR: EditMapping = EditCodec.fromXy(nxd, 1080);
  nMapR.macros = MacroStore.cloneMacros(mapN.macros);
  const nRel: number = MacroStore.relinkReadback(nMapR);
  check(items, '#82 回读反查：归序后 relinkReadback 把槽位 0/1 还原为 B/A（macroId）',
    `2,${nB.macroId},${nA.macroId}`,
    `${nRel},${nMapR.controls.length === 2 ? nMapR.controls[0].macroId : -1},` +
      `${nMapR.controls.length === 2 ? nMapR.controls[1].macroId : -1}`);

  // ══════════ #96 USB 10 槽贯穿 MacroStore（collect → orderForDevice → plansForWrite）
  const map10: EditMapping = EditCodec.blank();
  let lastMacroId: number = 0;
  for (let i = 0; i < 10; i++) {
    const dm: MacroDef = MacroStore.addMacro(map10.macros);
    dm.actions.push(mkClick(1000, 2000, 0, 0));
    lastMacroId = dm.macroId;
    const c10: EditControl = EditCodec.addControl(map10, XyOp.TYPE_MACRO_UTMAN, 2880, 1620);
    c10.keyRaw = 107;
    c10.macroId = dm.macroId;
    c10.macroValid = true;
    c10.macroIndex = -1;
  }
  MacroStore.syncBindings(map10);
  check(items, '#96 collectDeviceMacros 默认 5 槽 / 传 10 槽 → 5|10',
    '5|10', `${MacroStore.collectDeviceMacros(map10).length}|` +
      `${MacroStore.collectDeviceMacros(map10, 10).length}`);
  const plans10: Array<MacroWritePlan> = MacroStore.plansForWrite(map10, 1080, 10, 500);
  let planSlots: string = '';
  for (let i = 0; i < plans10.length; i++) {
    planSlots += (i > 0 ? ',' : '') + `${plans10[i].slot}`;
  }
  check(items, '#96 plansForWrite(10 槽/500B) → 10 个计划，槽位 0..9', '0,1,2,3,4,5,6,7,8,9', planSlots);
  check(items, '#96 slotOfMacro 默认 5 槽找不到第 10 个宏 / 传 10 槽 → 9',
    '-1|9', `${MacroStore.slotOfMacro(map10, lastMacroId)}|${MacroStore.slotOfMacro(map10, lastMacroId, 10)}`);
  const set10: MacroSet = new MacroSet();
  set10.macros = map10.macros;
  check(items, '#96 orderForDevice(set,10) → 10 个（旧 MAX_MACROS=5 会砍到 5 个）',
    '10', `${MacroCodec.orderForDevice(set10, 10).length}`);
  MacroStore.normalizeLibraryOrder(map10, 10);
  check(items, '#96 normalizeLibraryOrder(10 槽) 不丢第 6–10 个宏', '10',
    `${map10.macros.length}`);

  return items;
}
