/**
 * 键位映射预设自检：用真实出厂样本片段 + 反例验证 PresetCodec 的解析 / 校验 / 回写。
 * 断言值一律按「原始样本文件」推导（re/apk/assets/touchdata 下各游戏的 default.d），不是迎合当前实现。
 *
 * 覆盖：正常解析、紧凑写法、缺字段、坐标越界（含真实历史瑕疵）、宽高比/型号非法、空 JSON、
 *       JSON 语法错误、序列化逐字节往返、键名推导。
 */
import { resourceManager } from '@kit.LocalizationKit';
import { MappingConst, MappingKey, MappingPreset, PresetParseResult } from './MappingTypes';
import { PresetCodec } from './PresetCodec';
import { PresetLibrary, PresetMeta } from './PresetLibrary';

export class PresetTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** 真实样本夹具（逐字取自 re/apk/assets/touchdata） */
class Fixture {
  /**
   * com.tencent.tmgp.pubgm/default.d 第 1 行的前 3 个键位 + 完整 direction / mouse。
   * 原始首行前缀为 `3/16:9/官方预设/`，device=3、ratio=16:9。
   */
  static readonly PUBGM_JSON: string =
    '{"direction":{"attribute":{"acceleration":0,"centerX":918,"centerY":2376,"maxSpeed":0,"radius":100,"type":3},' +
      '"down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,"up":94,' +
      '"viewKeyCode":10006,"walk_on":1},' +
      '"keys":[' +
      '{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":405,"y":1665},' +
        '"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":25},' +
      '{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5535,"y":1728},' +
        '"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":26},' +
      '{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5517,"y":2547},' +
        '"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":131}],' +
      '"mouse":{"attribute":{"centerX":3240,"centerY":1341,"radius":-1,"speed":2,"type":1},' +
        '"devType":0,"entity":"mouse","id":0}}';

  /** 完整 `.d` 行（解析→序列化的逐字节往返基准） */
  static readonly PUBGM_LINE: string = '3/16:9/官方预设/' + Fixture.PUBGM_JSON;

  /** 内置预设的紧凑写法（取自 resources/rawfile/presets/lx12.json，键位值与原文件一致） */
  static readonly COMPACT_JSON: string =
    '{"game":"com.netease.lx12","device":3,"ratio":"16:9","title":"官方预设","keys":[' +
      '{"id":1,"keyCode":134,"type":1,"x":4266,"y":2817,"endX":-101,"endY":0},' +
      '{"id":2,"keyCode":79,"type":1,"x":4878,"y":1863,"endX":-101,"endY":0}]}';

  /** com.tencent.ig 18:9 行的真实键位：x=5952 超出 5760（出厂数据历史瑕疵，必须收下） */
  static readonly OVERFLOW_JSON: string =
    '{"device":3,"ratio":"18:9","title":"官方预设-全面屏手机","keys":[' +
      '{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5952,"y":162},' +
        '"onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},"devType":0,"entity":"key","id":0,"keyCode":78}]}';

  /** 缺 y 字段 */
  static readonly MISSING_FIELD: string =
    '{"device":3,"ratio":"16:9","title":"坏样本","keys":[{"id":1,"keyCode":25,"type":1,"x":405}]}';

  /** 缺 keys 数组 */
  static readonly NO_KEYS: string = '{"device":3,"ratio":"16:9","title":"空壳","direction":{}}';

  /** 坐标明显越界 */
  static readonly BAD_COORD: string =
    '{"device":3,"ratio":"16:9","title":"越界","keys":[{"id":1,"keyCode":25,"type":1,"x":7000,"y":100}]}';

  /** 语法错误的 JSON */
  static readonly BROKEN_JSON: string = '{"keys":[';
}

export function runPresetSelfTest(): Array<PresetTestItem> {
  const items: Array<PresetTestItem> = [];

  // ---- 1. 正常解析：`.d` 行（真实样本） ----
  const fileRes: PresetParseResult = PresetCodec.parseFileText(Fixture.PUBGM_LINE);
  equalCheck(items, '解析 .d 行：device/ratio/title', '3/16:9/官方预设',
    `${fileRes.preset.device}/${fileRes.preset.ratio}/${fileRes.preset.title}`, fileRes.ok);
  equal(items, '解析 .d 行：键位数量', '3', `${fileRes.preset.keys.length}`);
  if (fileRes.preset.keys.length > 0) {
    const k0 = fileRes.preset.keys[0];
    equal(items, '首键 keyCode/type/x/y（坐标不换算）', '25/1/405/1665',
      `${k0.keyRaw}/${k0.type}/${k0.x}/${k0.y}`);
    equal(items, '首键展示名（由 keyRaw 推导）', '鼠标左键', k0.keyName);
    equal(items, '次键展示名', '鼠标右键', fileRes.preset.keys[1].keyName);
  }
  equal(items, '键名：0 = 未绑定', '未绑定', PresetCodec.keyDisplayName(0));
  equal(items, '键名：133 = 左Alt', '左Alt', PresetCodec.keyDisplayName(133));

  // ---- 2. 序列化往返：对真实样本逐字节还原（含 direction / mouse / endX 哨兵） ----
  const roundTrip: string = PresetCodec.serialize(fileRes.preset);
  const roundTripOk: boolean = roundTrip === Fixture.PUBGM_LINE;
  equalCheck(items, '序列化往返：`.d` 行逐字节一致', `${Fixture.PUBGM_LINE.length} 字节完全还原`,
    roundTripOk ? `${Fixture.PUBGM_LINE.length} 字节完全还原`
      : `不一致（${roundTrip.length} vs ${Fixture.PUBGM_LINE.length} 字节）`,
    roundTripOk);

  // ---- 3. 紧凑写法（内置 rawfile 格式） ----
  const compact: PresetParseResult = PresetCodec.parseJsonString('', Fixture.COMPACT_JSON);
  equal(items, '紧凑写法：键位数量', '2', `${compact.preset.keys.length}`);
  equal(items, '紧凑写法：游戏包名', 'com.netease.lx12', compact.preset.game);
  const reParsed: PresetParseResult = PresetCodec.parseFileText(PresetCodec.serialize(compact.preset));
  const c0 = compact.preset.keys.length > 0 ? compact.preset.keys[0] : null;
  const r0 = reParsed.preset.keys.length > 0 ? reParsed.preset.keys[0] : null;
  equal(items, '紧凑写法 → 回写 → 再解析：字段一致',
    c0 === null ? '-' : `${c0.keyRaw}/${c0.type}/${c0.x}/${c0.y}`,
    r0 === null ? '-' : `${r0.keyRaw}/${r0.type}/${r0.x}/${r0.y}`);

  // ---- 4. 反例：缺字段 / 缺数组 / 越界 / 非法比例 / 非法型号 / 空 / 语法错 ----
  const miss: PresetParseResult = PresetCodec.parseJsonString('', Fixture.MISSING_FIELD);
  errorCheck(items, '缺字段：键位无 y', '缺少字段 y', miss);
  const noKeys: PresetParseResult = PresetCodec.parseJsonString('', Fixture.NO_KEYS);
  errorCheck(items, '缺字段：无 keys 数组', '缺少 keys 数组', noKeys);
  const badCoord: PresetParseResult = PresetCodec.parseJsonString('', Fixture.BAD_COORD);
  errorCheck(items, '坐标越界：x=7000 拒收', '坐标越界', badCoord);
  const badRatio: PresetParseResult =
    PresetCodec.parseFileText('3/21:9/非法比例/' + Fixture.COMPACT_JSON);
  errorCheck(items, '宽高比非法：21:9 拒收', '宽高比非法', badRatio);
  const badDevice: PresetParseResult =
    PresetCodec.parseFileText('9/16:9/非法型号/' + Fixture.COMPACT_JSON);
  errorCheck(items, '设备型号非法：9 拒收', '设备型号越界', badDevice);
  const emptyJson: PresetParseResult = PresetCodec.parseJsonString('', '   ');
  errorCheck(items, '空 JSON 拒收', 'JSON 为空', emptyJson);
  const emptyFile: PresetParseResult = PresetCodec.parseFileText('');
  errorCheck(items, '空 .d 文本拒收', '预设文本为空', emptyFile);
  const broken: PresetParseResult = PresetCodec.parseJsonString('', Fixture.BROKEN_JSON);
  errorCheck(items, 'JSON 语法错误拒收', 'JSON 解析失败', broken);

  // ---- 5. 真实历史瑕疵：x=5952 在 5% 容差内，必须收下并给 warning ----
  const overflow: PresetParseResult = PresetCodec.parseJsonString('', Fixture.OVERFLOW_JSON);
  const overflowKey = overflow.preset.keys.length > 0 ? overflow.preset.keys[0] : null;
  const overflowOk: boolean = overflow.ok && overflowKey !== null && overflowKey.x === 5952 &&
    overflow.warnings.length >= 1;
  equalCheck(items, '出厂越界数据 x=5952 收下（容差）', 'ok=true, x=5952, warnings≥1',
    `ok=${overflow.ok}, x=${overflowKey === null ? '-' : overflowKey.x}, ` +
      `warnings=${overflow.warnings.length >= 1 ? '≥1' : '0'}`,
    overflowOk);

  return items;
}

/**
 * 附加自检（非契约要求，供「自检」页可选调用）：校验全部内置预设可解析且可回写。
 * 需要显式传入 resourceManager，避免非 UI 文件依赖 getContext(this)。
 */
export async function runPresetLibrarySelfTest(rm: resourceManager.ResourceManager): Promise<Array<PresetTestItem>> {
  const items: Array<PresetTestItem> = [];
  try {
    const listed: Array<PresetMeta> = await PresetLibrary.listBuiltin(rm);
    equalCheck(items, '内置预设可枚举', '至少 3 个', `${listed.length}`, listed.length >= 3);
    for (let i = 0; i < listed.length; i++) {
      const meta: PresetMeta = listed[i];
      equalCheck(items, `内置预设 ${meta.name}：解析`, 'ok=true, keyCount>0, game 非空',
        `title=${meta.title}, game=${meta.game}, keyCount=${meta.keyCount}`,
        meta.keyCount > 0 && meta.game.length > 0);
      const loaded: PresetParseResult = await PresetLibrary.loadBuiltin(rm, meta.name);
      if (!loaded.ok) {
        equalCheck(items, `内置预设 ${meta.name}：读取`, 'ok=true', `ok=false：${loaded.error}`, false);
        continue;
      }
      const preset: MappingPreset = loaded.preset;
      const back: PresetParseResult = PresetCodec.parseFileText(PresetCodec.serialize(preset));
      const before: string = signature(preset.keys);
      const after: string = signature(back.preset.keys);
      equalCheck(items, `内置预设 ${meta.name}：回写往返全部键位一致`, `${preset.keys.length} 键`,
        `${back.preset.keys.length} 键`, back.ok && before === after);
    }
  } catch (e) {
    equalCheck(items, '内置预设自检异常', '无异常', `异常：${e}`, false);
  }
  return items;
}

/** 键位指纹：keyRaw/type/x/y/endX，用于回写往返比对 */
function signature(keys: Array<MappingKey>): string {
  let s: string = `${keys.length}`;
  for (let i = 0; i < keys.length; i++) {
    const k: MappingKey = keys[i];
    s += `|${k.keyRaw},${k.type},${k.x},${k.y},${endXOf(k)}`;
  }
  return s;
}

/** 从 extra 里取第二点 endX（extra 缺失/损坏时返回哨兵 -101） */
function endXOf(k: MappingKey): number {
  if (k.extra.length === 0) {
    return MappingConst.END_X_SINGLE_POINT;
  }
  try {
    const extra: Record<string, Object> = JSON.parse(k.extra) as Record<string, Object>;
    const attr: Record<string, Object> = extra['attribute'] as Record<string, Object>;
    if (attr === undefined || attr === null) {
      return MappingConst.END_X_SINGLE_POINT;
    }
    const down: Record<string, Object> = attr['onDown'] as Record<string, Object>;
    if (down === undefined || down === null) {
      return MappingConst.END_X_SINGLE_POINT;
    }
    const v: Object = down['endX'];
    return typeof v === 'number' ? v as number : MappingConst.END_X_SINGLE_POINT;
  } catch (e) {
    return MappingConst.END_X_SINGLE_POINT;
  }
}

function equal(items: Array<PresetTestItem>, name: string, expected: string, actual: string): void {
  equalCheck(items, name, expected, actual, expected === actual);
}

/** 通用断言原语：expected/actual 用于展示，pass 由调用方判定 */
function equalCheck(items: Array<PresetTestItem>, name: string, expected: string, actual: string,
  pass: boolean): void {
  const item: PresetTestItem = new PresetTestItem();
  item.name = name;
  item.expected = expected;
  item.actual = actual;
  item.pass = pass;
  items.push(item);
}

/** 断言 ok=false 且错误信息含指定子串 */
function errorCheck(items: Array<PresetTestItem>, name: string, needle: string,
  res: PresetParseResult): void {
  const item: PresetTestItem = new PresetTestItem();
  item.name = name;
  item.expected = `ok=false，错误含「${needle}」`;
  item.actual = `ok=${res.ok}，错误=「${res.error}」`;
  item.pass = !res.ok && res.error.indexOf(needle) >= 0;
  items.push(item);
}
