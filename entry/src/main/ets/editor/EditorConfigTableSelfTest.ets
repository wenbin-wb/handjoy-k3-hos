/**
 * #199 自检：`EditorConfigTable` 的「辅助射击」动态功能项与外接力度纯逻辑。
 *
 * 覆盖：
 * 1. 鼠标键（25..29 / 34..38）的普通按键列表在「按下抬起点击」后插入「辅助射击」，
 *    非鼠标键仍是原 7 项（旧下标一一不变）；
 * 2. 22 → XyOp.TYPE_FIREKEY_SUPPORT(20) 的映射与 cfgSelIndexByKind 高亮下标；
 * 3. 按键宏(27) 在鼠标键上的动态隐藏（K3/BLE 8.5 不显示）与 type23 回读的索引保留；
 * 4. 4 档 support 读写 + 设备页 0x2011 快照串解析 + 切 type20 时「全 0 才带入」规则；
 * 5. 说明文字按功能项 key 取，动态列表不会串位。
 *
 * 预期值来源：Android 1.30.3.3326 `z1/zh.java:148-179`（鼠标键才加 22、宏的动态条件）、
 * `DragViewConfigKeyShotAssistUtman`（4 档 = support1..4，力度 0..100）。不是「照当前实现回填」。
 */
import { EditControl } from '../protocol/EditModel';
import { XyOp } from '../protocol/XiaoyaoCodec';
import {
  adoptRecoilSupportIfEmpty,
  cfgDocByKindAndSel,
  cfgItemsByKind,
  cfgSelIndexByKind,
  cfgTypeByItemKey,
  CfgItem,
  CfgKind,
  isSupportAllZero,
  parseRecoilSupport,
  setSupportValueAt,
  SHOT_ASSIST_FREQ_DEFAULT,
  SUPPORT_MAX,
  SUPPORT_MIN,
  supportValueAt,
  supportValuesOf
} from './EditorConfigTable';

export class EditorConfigTableSelfTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

function equal(items: Array<EditorConfigTableSelfTestItem>, name: string, expected: string, actual: string): void {
  const it: EditorConfigTableSelfTestItem = new EditorConfigTableSelfTestItem();
  it.name = name;
  it.expected = expected;
  it.actual = actual;
  it.pass = expected === actual;
  items.push(it);
}

function keysOf(list: Array<CfgItem>): string {
  const out: Array<string> = [];
  for (let i = 0; i < list.length; i++) {
    out.push(list[i].key);
  }
  return out.join(',');
}

function newControl(type: number): EditControl {
  const c: EditControl = new EditControl();
  c.type = type;
  c.keyRaw = 25; // 鼠标左键
  return c;
}

export function runEditorConfigTableSelfTest(): Array<EditorConfigTableSelfTestItem> {
  const items: Array<EditorConfigTableSelfTestItem> = [];

  // ---------- 1. 非鼠标键：原 7 项与旧下标完全不变 ----------
  const nonMouse: Array<CfgItem> = cfgItemsByKind(CfgKind.KEY, 110);
  equal(items, '#199 非鼠标键(keyRaw=110) 仍 7 项', '19,16,21,23,24,20,27', keysOf(nonMouse));
  equal(items, '#199 非鼠标键不出现辅助射击(22)', '-1', `${keysOf(nonMouse).indexOf('22') >= 0 ? 1 : -1}`);
  equal(items, '#199 未选中控件(keyRaw=0) 按旧表', '19,16,21,23,24,20,27', keysOf(cfgItemsByKind(CfgKind.KEY)));
  equal(items, '#199 非鼠标键旧下标：1→0', '0', `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_NORMAL, 110)}`);
  equal(items, '#199 非鼠标键旧下标：17→1', '1', `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_CLICK, 110)}`);
  equal(items, '#199 非鼠标键旧下标：10→2', '2', `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_DOUBLE_POINT, 110)}`);
  equal(items, '#199 非鼠标键旧下标：7→3', '3', `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_AUTO_CLICK, 110)}`);
  equal(items, '#199 非鼠标键旧下标：8→4', '4', `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_MUTIPOINT, 110)}`);
  equal(items, '#199 非鼠标键旧下标：13→5', '5', `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_KEEP_MOUSE, 110)}`);
  equal(items, '#199 非鼠标键旧下标：23→6', '6', `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_MACRO_UTMAN, 110)}`);
  equal(items, '#199 非鼠标键的 type20 仍未映射(-1，保持 #120 只读提示)', '-1',
    `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_FIREKEY_SUPPORT, 110)}`);

  // ---------- 2. 鼠标键：在 21 之后插入 22；type20 → 高亮下标 3 ----------
  const mouse25: Array<CfgItem> = cfgItemsByKind(CfgKind.KEY, 25);
  equal(items, '#199 鼠标键(25) 列表：21 后插入 22，按 K3 8.5 隐藏 27',
    '19,16,21,22,23,24,20', keysOf(mouse25));
  equal(items, '#199 鼠标键(25) type20 -> 高亮下标 3', '3',
    `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_FIREKEY_SUPPORT, 25)}`);
  equal(items, '#199 鼠标键(25) 辅助射击项名为「辅助射击」', '辅助射击', mouse25[3].label);
  equal(items, '#199 鼠标键(25) 其他旧类型下标顺延：7→4/8→5/13→6', '4,5,6',
    `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_AUTO_CLICK, 25)},` +
      `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_MUTIPOINT, 25)},` +
      `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_KEEP_MOUSE, 25)}`);
  equal(items, '#199 鼠标键(25) 普通点击仍 0 / 按下点击仍 1 / 按下抬起仍 2', '0,1,2',
    `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_NORMAL, 25)},` +
      `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_CLICK, 25)},` +
      `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_DOUBLE_POINT, 25)}`);

  // 全部鼠标键码（25..29 / 34..38）都出现 22，非鼠标键（26 是鼠标键，110 不是）
  const mouseCodes: Array<number> = [25, 26, 27, 28, 29, 34, 35, 36, 37, 38];
  let allMouseHas: boolean = true;
  for (let i = 0; i < mouseCodes.length; i++) {
    if (cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_FIREKEY_SUPPORT, mouseCodes[i]) !== 3) {
      allMouseHas = false;
    }
  }
  equal(items, '#199 25..29 / 34..38 全部 10 个鼠标键都含辅助射击(index 3)', 'true', `${allMouseHas}`);
  equal(items, '#199 非鼠标键 111 无辅助射击项(-1)', '-1',
    `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_FIREKEY_SUPPORT, 111)}`);

  // 仅普通按键（CfgKind.KEY）动态；方向盘/摇杆/视角仍按旧表
  equal(items, '#199 方向盘列表不受 keyRaw 影响', '502', keysOf(cfgItemsByKind(CfgKind.DIRECTION, 25)));
  equal(items, '#199 摇杆列表不受 keyRaw 影响', '200', keysOf(cfgItemsByKind(CfgKind.MOTION, 25)));
  equal(items, '#199 视角列表不受 keyRaw 影响', '102', keysOf(cfgItemsByKind(CfgKind.MOUSE, 25)));

  // ---------- 3. 按键宏(27) 的动态显隐与 type23 回读索引 ----------
  equal(items, '#199 K3 8.5 鼠标键默认不显示按键宏(27)', '-1',
    `${keysOf(mouse25).indexOf('27') >= 0 ? 1 : -1}`);
  const mouseMacro: Array<CfgItem> = cfgItemsByKind(CfgKind.KEY, 25, true);
  equal(items, '#199 USB≥8.11 鼠标键恢复显示 27 且仍在末尾', '19,16,21,22,23,24,20,27', keysOf(mouseMacro));
  equal(items, '#199 USB≥8.11 鼠标键 type23 高亮下标 7', '7',
    `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_MACRO_UTMAN, 25, true)}`);
  // 已有 type23 回读：即使宏项按 K3 默认隐藏，也保留它，避免被判「未映射类型」
  const mouseType23: Array<CfgItem> = cfgItemsByKind(CfgKind.KEY, 25, false, XyOp.TYPE_MACRO_UTMAN);
  equal(items, '#199 type23 鼠标键回读时保留宏项（8 项，下标 7）', '19,16,21,22,23,24,20,27', keysOf(mouseType23));
  equal(items, '#199 type23 鼠标键回读的高亮下标 7', '7',
    `${cfgSelIndexByKind(CfgKind.KEY, XyOp.TYPE_MACRO_UTMAN, 25)}`);
  equal(items, '#199 type23 鼠标键回读仍显示「按键宏」项', '按键宏', mouseType23[7].label);

  // ---------- 4. 类型映射 ----------
  equal(items, '#199 22 → TYPE_FIREKEY_SUPPORT(20)', '20', `${cfgTypeByItemKey('22')}`);
  equal(items, '#199 27 → TYPE_MACRO_UTMAN(23)', '23', `${cfgTypeByItemKey('27')}`);
  equal(items, '#199 未收录 key → -1', '-1', `${cfgTypeByItemKey('999')}`);
  equal(items, '#199 CFG_ITEM_TYPES 原 7 项映射未变', '1,17,10,7,8,13,23',
    `${cfgTypeByItemKey('19')},${cfgTypeByItemKey('16')},${cfgTypeByItemKey('21')},${cfgTypeByItemKey('23')},` +
      `${cfgTypeByItemKey('24')},${cfgTypeByItemKey('20')},${cfgTypeByItemKey('27')}`);

  // ---------- 5. 说明文字按 key 取，不与旧下标串位 ----------
  equal(items, '#199 鼠标键 sel=3 的说明是辅助射击（非「连击模式」）', 'true',
    `${cfgDocByKindAndSel(CfgKind.KEY, 3, 25, false, XyOp.TYPE_FIREKEY_SUPPORT).indexOf('辅助射击') >= 0}`);
  equal(items, '#199 非鼠标键 sel=3 仍是连续点击说明', 'true',
    `${cfgDocByKindAndSel(CfgKind.KEY, 3, 110).indexOf('连击模式') >= 0}`);
  equal(items, '#199 非鼠标键 sel=6 仍是按键宏说明', '模拟手指操作',
    cfgDocByKindAndSel(CfgKind.KEY, 6, 110));
  equal(items, '#199 sel=-1（未映射）说明为空', '', cfgDocByKindAndSel(CfgKind.KEY, -1, 25));
  equal(items, '#199 方向盘的固定说明不变', '方向键，可在映射界面双指放大。',
    cfgDocByKindAndSel(CfgKind.DIRECTION, 0));

  // ---------- 6. 4 档 support 读写 + 夹紧 ----------
  const c: EditControl = newControl(XyOp.TYPE_FIREKEY_SUPPORT);
  setSupportValueAt(c, 0, 11);
  setSupportValueAt(c, 1, 22);
  setSupportValueAt(c, 2, 33);
  setSupportValueAt(c, 3, 44);
  equal(items, '#199 4 档写入 support1..4', '11/22/33/44',
    `${c.support1}/${c.support2}/${c.support3}/${c.support4}`);
  equal(items, '#199 supportValueAt 读回 4 档', '11,22,33,44',
    `${supportValueAt(c, 0)},${supportValueAt(c, 1)},${supportValueAt(c, 2)},${supportValueAt(c, 3)}`);
  equal(items, '#199 supportValuesOf 是 4 档副本', '11,22,33,44', supportValuesOf(c).join(','));
  setSupportValueAt(c, 0, 999);
  setSupportValueAt(c, 3, -5);
  equal(items, '#199 力度夹紧到 0..100（100 / 0）', `100/0`,
    `${supportValueAt(c, 0)}/${supportValueAt(c, 3)}`);
  equal(items, '#199 SUPPORT_MIN/MAX 常量为 0/100', '0/100', `${SUPPORT_MIN}/${SUPPORT_MAX}`);
  setSupportValueAt(c, 9, 50);
  equal(items, '#199 越界档位写入不改变任何 support', '100/22/33/0',
    `${c.support1}/${c.support2}/${c.support3}/${c.support4}`);
  equal(items, '#199 默认连续点击速度 5', '5', `${SHOT_ASSIST_FREQ_DEFAULT}`);
  equal(items, '#199 非全 0 support 判定 false', 'false', `${isSupportAllZero(c)}`);

  // ---------- 7. 设备页 0x2011 快照串解析 ----------
  const parsed: Array<number> | null = parseRecoilSupport('12 13 1E 07');
  equal(items, '#199 解析 "12 13 1E 07" -> 18,19,30,7', '18,19,30,7',
    parsed === null ? 'null' : parsed.join(','));
  equal(items, '#199 解析小写 hex', '10,11,12,13', `${(parseRecoilSupport('0a 0b 0c 0d') as Array<number>).join(',')}`);
  equal(items, '#199 空串不可解析(null)', 'null',
    `${parseRecoilSupport('') === null ? 'null' : 'parsed'}`);
  equal(items, '#199 只有 3 段不可解析(null)', 'null',
    `${parseRecoilSupport('12 13 1E') === null ? 'null' : 'parsed'}`);
  equal(items, '#199 非十六进制不可解析(null)', 'null',
    `${parseRecoilSupport('GG 13 1E 07') === null ? 'null' : 'parsed'}`);
  equal(items, '#199 超过 4 段不可解析(null)', 'null',
    `${parseRecoilSupport('01 02 03 04 05') === null ? 'null' : 'parsed'}`);

  // ---------- 8. 切 type20：全 0 才带入设备页 4 档力度；不可解析/非全 0 保持原值 ----------
  const c1: EditControl = newControl(XyOp.TYPE_FIREKEY_SUPPORT);
  equal(items, '#199 全 0 + 可解析 → 带入 4 档', 'true', `${adoptRecoilSupportIfEmpty(c1, '12 13 1E 07')}`);
  equal(items, '#199 带入后的 support1..4', '18/19/30/7',
    `${c1.support1}/${c1.support2}/${c1.support3}/${c1.support4}`);
  const c2: EditControl = newControl(XyOp.TYPE_FIREKEY_SUPPORT);
  c2.support2 = 55;
  equal(items, '#199 非全 0 → 不覆盖原值', 'false', `${adoptRecoilSupportIfEmpty(c2, '12 13 1E 07')}`);
  equal(items, '#199 非全 0 保持原 support', '55', `${c2.support2}`);
  const c3: EditControl = newControl(XyOp.TYPE_FIREKEY_SUPPORT);
  equal(items, '#199 全 0 + 空串 → 不带入', 'false', `${adoptRecoilSupportIfEmpty(c3, '')}`);
  equal(items, '#199 空串不带入后仍全 0', 'true', `${isSupportAllZero(c3)}`);
  const c4: EditControl = newControl(XyOp.TYPE_FIREKEY_SUPPORT);
  equal(items, '#199 全 0 + 非法串 → 不带入', 'false', `${adoptRecoilSupportIfEmpty(c4, 'GG 13 1E 07')}`);
  equal(items, '#199 非法串不带入后仍全 0', 'true', `${isSupportAllZero(c4)}`);
  const c5: EditControl = newControl(XyOp.TYPE_FIREKEY_SUPPORT);
  equal(items, '#199 全 0 + 全 0 快照 → 不算带入（复核 5）', 'false',
    `${adoptRecoilSupportIfEmpty(c5, '00 00 00 00')}`);
  equal(items, '#199 全 0 快照后仍全 0', 'true', `${isSupportAllZero(c5)}`);

  return items;
}
