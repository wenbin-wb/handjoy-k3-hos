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
  MACRO_SLOT_MAX,
  MACRO_TIME_UNIT_MS,
  MACRO_TYPE_CLICK,
  MACRO_TYPE_SLIDE,
  MacroAction,
  MacroDef,
  MacroSet
} from './MacroModel';
import { MacroCodec } from './MacroCodec';
import { XY_HEIGHT_PRECISION, XY_WIDTH_PRECISION } from './XiaoyaoModel';

/** 单条自检结果（契约类型） */
export class MacroTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** 自检结果摘要（UI 侧展示用） */
export class MacroTestSummary {
  total: number = 0;
  passed: number = 0;
  failed: Array<string> = [];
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

  return items;
}

/** 跑一遍并汇总（UI 侧一行展示"通过/总数"） */
export function macroSelfTestSummary(): MacroTestSummary {
  const items: Array<MacroTestItem> = runMacroSelfTest();
  const s: MacroTestSummary = new MacroTestSummary();
  s.total = items.length;
  for (let i = 0; i < items.length; i++) {
    if (items[i].pass) {
      s.passed++;
    } else {
      s.failed.push(`${items[i].name}: 期望 ${items[i].expected} 实际 ${items[i].actual}`);
    }
  }
  return s;
}
