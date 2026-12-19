/**
 * 键位映射预设自检：用真实出厂样本片段 + 反例验证 PresetCodec 的解析 / 校验 / 回写。
 * 断言值一律按「原始样本文件」推导（re/android/apk/assets/touchdata 下各游戏的 default.d），不是迎合当前实现。
 *
 * 覆盖：正常解析、紧凑写法、缺字段、坐标越界（含真实历史瑕疵）、宽高比/型号非法、空 JSON、
 *       JSON 语法错误、序列化逐字节往返、键名推导。
 *
 * 本轮新增（#9）：custom.d 三段行 `device/title/{json}` 的判别与回写、缺 endX/endY 按 Gson=0、
 * 缺 type/x/y 与 `XyPresetBridge` 行为/文案完全一致、多行 `.d` 选行（`fromDotTextAt`）、`ratioOfScreen`。
 *
 * 本轮新增（#84）：`runCatalogSelfTest()` 校验 CatalogModel（games.json / presets index / 预置载荷 /
 * 别名搜索 / 跨文件一致性 / 拒绝分支）与 CatalogSync 的源顺序归一化（纯逻辑、不联网）；
 * `runPresetLibrarySelfTest(rm)` 追加「16 份内置预置都关联到游戏 + 别名搜索 + 分组」检查。
 */
import { resourceManager } from '@kit.LocalizationKit';
import { MappingConst, MappingKey, MappingPreset, PresetParseResult } from './MappingTypes';
import { PresetCodec } from './PresetCodec';
import { ConfigShare, ShareExtractResult, SHARE_BEGIN, SHARE_FORMAT_D, SHARE_FORMAT_JSON } from './ConfigShare';
import { PresetLibrary, PresetMeta } from './PresetLibrary';
import {
  CatalogConst, CatalogGame, CatalogGamesResult, CatalogModel, CatalogPresetIndexResult
} from './CatalogModel';
import { CatalogSync, CatalogSyncCancel } from './CatalogSync';
import { XyBridgeResult, XyPresetBridge } from '../protocol/XyPresetBridge';
import { EditControl, EditMapping } from '../protocol/EditModel';
import { XyDirection, XyMouse } from '../protocol/XiaoyaoModel';

export class PresetTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** 真实样本夹具（逐字取自 re/android/apk/assets/touchdata） */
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

  /**
   * custom.d 三段行（device/title/{json}，z=true；没有比例段）。
   * JSON 用原版落盘形状（attribute.onDown + id + keyCode），以便逐字节验证回写。
   */
  static readonly CUSTOM_3SEG_LINE: string =
    '3/我的预设/{"keys":[{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":10,"y":20}},' +
      '"id":1,"keyCode":25}]}';

  /** 缺 endX/endY 的 type10 键（Gson 语义应为 0，而不是编辑器哨兵 -101） */
  static readonly NO_END_JSON: string =
    '{"keys":[{"keyCode":110,"type":10,"x":1,"y":2}]}';

  /** 缺 y 的键（用于两解析器一致性对比） */
  static readonly MISS_X_JSON: string =
    '{"keys":[{"id":1,"keyCode":25,"type":1,"x":405}]}';

  /** 缺 type 的键 */
  static readonly MISS_TYPE_JSON: string =
    '{"keys":[{"x":1,"y":2}]}';

  /** 多行 .d：3/16:9（x=1）与 6/18:9（x=7） */
  static readonly MULTI_DOT: string =
    '3/16:9/官方预设/{"keys":[{"keyCode":110,"type":1,"x":1,"y":2}]}' + '\r\n' +
    '6/18:9/官方预设-全面屏手机/{"keys":[{"keyCode":110,"type":1,"x":7,"y":8}]}' + '\r\n';

  /** 多行：custom 三行（device=6，x=9）+ default 行 */
  static readonly MULTI_DOT_CUSTOM: string =
    '6/我的预设/{"keys":[{"keyCode":25,"type":1,"x":9,"y":9}]}' + '\r\n' +
    '3/16:9/官方预设/{"keys":[{"keyCode":110,"type":1,"x":1,"y":2}]}' + '\r\n' +
    '6/18:9/官方预设-全面屏手机/{"keys":[{"keyCode":110,"type":1,"x":7,"y":8}]}' + '\r\n';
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

  // ---- 6. custom.d 三段行（device/title/{json}）判别与回写 ----
  const custom3: PresetParseResult = PresetCodec.parseFileText(Fixture.CUSTOM_3SEG_LINE);
  equalCheck(items, 'custom.d 三段行：device/title 解析、ratio 空、hasRatio=false',
    'ok=true, 3/我的预设/""/false',
    `ok=${custom3.ok}, ${custom3.preset.device}/${custom3.preset.title}/"${custom3.preset.ratio}"/` +
      `${custom3.preset.hasRatio}`,
    custom3.ok && custom3.preset.device === 3 && custom3.preset.title === '我的预设' &&
      custom3.preset.ratio === '' && custom3.preset.hasRatio === false);
  equal(items, 'custom.d 三段行回写仍为三段（逐字节往返）', Fixture.CUSTOM_3SEG_LINE,
    PresetCodec.serialize(custom3.preset));
  // 4 段仍按 4 段解析（既有真实样本）
  equal(items, '4 段行 hasRatio=true 且回写逐字节一致', Fixture.PUBGM_LINE, roundTrip);

  // ---- 7. 缺省值对齐 Gson：endX/endY 缺省 0（不是 -101）；两个解析器一致 ----
  const noEndP: PresetParseResult = PresetCodec.parseJsonString('', Fixture.NO_END_JSON);
  const noEndKey: MappingKey | null = noEndP.preset.keys.length > 0 ? noEndP.preset.keys[0] : null;
  equalCheck(items, '缺 endX/endY → Gson 默认 0（PresetCodec）', 'ok=true, endX/endY=0/0',
    `ok=${noEndP.ok}, endX/endY=${noEndKey === null ? '-' : endSig(noEndKey)}`,
    noEndP.ok && noEndKey !== null && endSig(noEndKey) === '0/0');
  const noEndB: XyBridgeResult = XyPresetBridge.fromJsonText(Fixture.NO_END_JSON, 1, 1);
  equalCheck(items, '缺 endX/endY → Gson 默认 0（XyPresetBridge，与 PresetCodec 一致）', 'ok=true, endX/endY=0/0',
    `ok=${noEndB.ok}, endX/endY=${noEndB.cfg.keys.length > 0 ?
      `${noEndB.cfg.keys[0].endX}/${noEndB.cfg.keys[0].endY}` : '-'}`,
    noEndB.ok && noEndB.cfg.keys.length === 1 && noEndB.cfg.keys[0].endX === 0 &&
      noEndB.cfg.keys[0].endY === 0);

  // ---- 8. 缺 type/x/y 的严格度与文案：PresetCodec 与 XyPresetBridge 必须完全一致 ----
  const missXP: PresetParseResult = PresetCodec.parseJsonString('', Fixture.MISS_X_JSON);
  const missXB: XyBridgeResult = XyPresetBridge.fromJsonText(Fixture.MISS_X_JSON, 1, 1);
  equalCheck(items, '缺 y：两解析器都拒收且错误文案一致（keys[0] 缺少字段 y）', 'keys[0] 缺少字段 y | 同',
    `${missXP.error} | ${missXB.error}`,
    !missXP.ok && !missXB.ok && missXP.error === 'keys[0] 缺少字段 y' &&
      missXP.error === missXB.error);
  const missTP: PresetParseResult = PresetCodec.parseJsonString('', Fixture.MISS_TYPE_JSON);
  const missTB: XyBridgeResult = XyPresetBridge.fromJsonText(Fixture.MISS_TYPE_JSON, 1, 1);
  equalCheck(items, '缺 type：两解析器都拒收且错误文案一致（keys[0] 缺少字段 type）', 'keys[0] 缺少字段 type | 同',
    `${missTP.error} | ${missTB.error}`,
    !missTP.ok && !missTB.ok && missTP.error === 'keys[0] 缺少字段 type' &&
      missTP.error === missTB.error);

  // ---- 9. 多行 .d 选行（aky.java:106-153）与 ratioOfScreen（aky.java:124-129） ----
  const pick6: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(Fixture.MULTI_DOT, 6, '18:9', 1, 1);
  equalCheck(items, '多行选行：device=6 + 18:9 → 6/18:9 行（x=7，title=全面屏）', 'x=7, title=官方预设-全面屏手机',
    `x=${pick6.ok && pick6.cfg.keys.length > 0 ? pick6.cfg.keys[0].x : '-'}, title=${pick6.presetTitle}`,
    pick6.ok && pick6.cfg.keys.length === 1 && pick6.cfg.keys[0].x === 7 &&
      pick6.presetTitle === '官方预设-全面屏手机' && pick6.presetRatio === '18:9');
  const pick3: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(Fixture.MULTI_DOT, 3, '16:9', 1, 1);
  equalCheck(items, '多行选行：device=3 + 16:9 → 3/16:9 行（x=1）', 'x=1',
    `x=${pick3.ok && pick3.cfg.keys.length > 0 ? pick3.cfg.keys[0].x : '-'}`,
    pick3.ok && pick3.cfg.keys.length === 1 && pick3.cfg.keys[0].x === 1);
  const pickFallback: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(Fixture.MULTI_DOT, 6, '16:9', 1, 1);
  equalCheck(items, '多行选行：16:9 只有 device=3 行 → 无 device=6 时降级首行（x=1）', 'x=1',
    `x=${pickFallback.ok && pickFallback.cfg.keys.length > 0 ? pickFallback.cfg.keys[0].x : '-'}`,
    pickFallback.ok && pickFallback.cfg.keys.length === 1 && pickFallback.cfg.keys[0].x === 1);
  const pickCustom: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(Fixture.MULTI_DOT_CUSTOM, 6, '16:9', 1, 1);
  equalCheck(items, '多行选行：custom 三段行优先（device=6 命中 x=9）', 'x=9, title=我的预设',
    `x=${pickCustom.ok && pickCustom.cfg.keys.length > 0 ? pickCustom.cfg.keys[0].x : '-'}, ` +
      `title=${pickCustom.presetTitle}`,
    pickCustom.ok && pickCustom.cfg.keys.length === 1 && pickCustom.cfg.keys[0].x === 9 &&
      pickCustom.presetTitle === '我的预设');
  const customOnly: XyBridgeResult =
    XyPresetBridge.fromDotTextAt(Fixture.CUSTOM_3SEG_LINE, 3, '16:9', 1, 1);
  equalCheck(items, '仅 custom 三段行也可被选行加载（ratio 参数无匹配行不受影响）', 'ok=true, x=10',
    `ok=${customOnly.ok}, x=${customOnly.ok && customOnly.cfg.keys.length > 0 ?
      customOnly.cfg.keys[0].x : '-'}`,
    customOnly.ok && customOnly.cfg.keys.length === 1 && customOnly.cfg.keys[0].x === 10);
  equal(items, 'ratioOfScreen：1.9→16:9 / 2.0→18:9 / 2.1→19.5:9 / 2.166→19.5:9',
    '16:9|16:9|18:9|19.5:9|19.5:9', [
      XyPresetBridge.ratioOfScreen(1920, 1080),
      XyPresetBridge.ratioOfScreen(2052, 1080),
      XyPresetBridge.ratioOfScreen(2160, 1080),
      XyPresetBridge.ratioOfScreen(2268, 1080),
      XyPresetBridge.ratioOfScreen(2340, 1080)
    ].join('|'));

  // #40：吃鸡视角合法哨兵 endX=-2（LocalMUtman:195-204）必须能导入，不能按越界拒绝
  const viewSentinel = '{"device":3,"ratio":"16:9","title":"视角哨兵","keys":[' +
    '{"id":1,"keyCode":133,"type":13,"x":10,"y":20,"endX":-2,"endY":0}]}';
  const viewRes: PresetParseResult = PresetCodec.parseJsonString('', viewSentinel);
  equalCheck(items, '#40 吃鸡视角 endX=-2 放行并保留', 'ok=true, endX/endY=-2/0',
    `ok=${viewRes.ok}, endX/endY=${viewRes.ok && viewRes.preset.keys.length > 0 ?
      endSig(viewRes.preset.keys[0]) : '-'}`,
    viewRes.ok && viewRes.preset.keys.length === 1 && endSig(viewRes.preset.keys[0]) === '-2/0');

  // #84 目录模型（games.json / presets/index.json / 预置载荷校验 / 别名搜索）
  const catalogItems: Array<PresetTestItem> = runCatalogSelfTest();
  for (let i = 0; i < catalogItems.length; i++) {
    items.push(catalogItems[i]);
  }

  // 配置分享文本：好友消息里取正文、原版 .d / JSON 直贴、残缺标记拒绝
  const shareMsg: string = ConfigShare.buildMessage(fileRes.preset, '和平精英', '手机 / 平板');
  const shareBack: ShareExtractResult = ConfigShare.extract(shareMsg);
  equalCheck(items, '配置分享：分隔线内 .d 正文原样取回', Fixture.PUBGM_LINE,
    shareBack.payload, shareBack.ok && shareBack.format === SHARE_FORMAT_D &&
      shareBack.payload === PresetCodec.serialize(fileRes.preset));
  const rawD: ShareExtractResult = ConfigShare.extract(Fixture.PUBGM_LINE);
  equalCheck(items, '配置分享：直接粘贴安卓 .d 可识别', 'ok=true / d', `ok=${rawD.ok} / ${rawD.format}`,
    rawD.ok && rawD.format === SHARE_FORMAT_D && rawD.payload === Fixture.PUBGM_LINE);
  const rawJson: ShareExtractResult = ConfigShare.extract(Fixture.PUBGM_JSON);
  equalCheck(items, '配置分享：直接粘贴 JSON 可识别', 'ok=true / json', `ok=${rawJson.ok} / ${rawJson.format}`,
    rawJson.ok && rawJson.format === SHARE_FORMAT_JSON &&
      rawJson.payload === Fixture.PUBGM_JSON.trim());
  const chatText: string = '这是我在用的键位：\n' + Fixture.PUBGM_LINE + '\n你试试看';
  const fromChat: ShareExtractResult = ConfigShare.extract(chatText);
  equalCheck(items, '配置分享：聊天文本中提取 .d 行', 'ok=true', `ok=${fromChat.ok}`,
    fromChat.ok && fromChat.payload === Fixture.PUBGM_LINE);
  const shareBroken: ShareExtractResult = ConfigShare.extract('手滑只复制了开头\n' + SHARE_BEGIN + '\n' + Fixture.PUBGM_LINE);
  equalCheck(items, '配置分享：残缺分隔标记拒收', 'ok=false，错误含「不完整」',
    `ok=${shareBroken.ok}，${shareBroken.error}`,
    !shareBroken.ok && shareBroken.error.indexOf('不完整') >= 0);
  const junk: ShareExtractResult = ConfigShare.extract('今天天气不错');
  equalCheck(items, '配置分享：无配置正文拒收', 'ok=false，错误含「没有找到」', `ok=${junk.ok}，${junk.error}`,
    !junk.ok && junk.error.indexOf('没有找到') >= 0);
  const wideLine: string = Fixture.PUBGM_LINE.replace('3/16:9/', '3/19.5:9/');
  const wideRes: PresetParseResult = PresetCodec.parseFileText(wideLine);
  const wideShare: ShareExtractResult = ConfigShare.extract(wideLine);
  const wideMsg: ShareExtractResult = ConfigShare.extract(ConfigShare.buildMessage(wideRes.preset, '', ''));
  equalCheck(items, '配置分享：19.5:9 .d 直贴与分享消息均可识别', 'ok=true / 19.5:9',
    `ok=${wideShare.ok} / ${wideShare.payload.length > 0 ? PresetCodec.parseFileText(wideShare.payload).preset.ratio : '-'}`,
    wideRes.ok && wideShare.ok && wideMsg.ok && wideShare.payload === wideLine &&
      wideMsg.payload === PresetCodec.serialize(wideRes.preset));
  const customShareMsg: string = ConfigShare.buildMessage(custom3.preset, '', '');
  const customShareBack: ShareExtractResult = ConfigShare.extract(customShareMsg);
  equalCheck(items, '配置分享：custom.d 三段行保持 three-seg 原格式', Fixture.CUSTOM_3SEG_LINE,
    customShareBack.payload,
    custom3.ok && customShareBack.ok && customShareBack.payload === PresetCodec.serialize(custom3.preset) &&
      PresetCodec.parseFileText(customShareBack.payload).preset.hasRatio === false);

  // #125 A：PresetCodec.parseFileTextAt 按「设备+比例」从完整多行 .d 选行（不是只取首行）
  const atPick6: PresetParseResult = PresetCodec.parseFileTextAt(Fixture.MULTI_DOT, 6, '18:9');
  equalCheck(items, '#125 PresetCodec.parseFileTextAt：device=6+18:9 从多行中选中 6/18:9 行（x=7）', 'x=7',
    `x=${atPick6.ok && atPick6.preset.keys.length > 0 ? atPick6.preset.keys[0].x : '-'}`,
    atPick6.ok && atPick6.preset.keys.length === 1 && atPick6.preset.keys[0].x === 7);
  const atPick3: PresetParseResult = PresetCodec.parseFileTextAt(Fixture.MULTI_DOT, 3, '16:9');
  equalCheck(items, '#125 PresetCodec.parseFileTextAt：device=3+16:9 选中首行（x=1）', 'x=1',
    `x=${atPick3.ok && atPick3.preset.keys.length > 0 ? atPick3.preset.keys[0].x : '-'}`,
    atPick3.ok && atPick3.preset.keys.length === 1 && atPick3.preset.keys[0].x === 1);
  const atPickCustom: PresetParseResult = PresetCodec.parseFileTextAt(Fixture.MULTI_DOT_CUSTOM, 6, '16:9');
  equalCheck(items, '#125 PresetCodec.parseFileTextAt：custom 行优先命中（device=6，x=9）', 'x=9',
    `x=${atPickCustom.ok && atPickCustom.preset.keys.length > 0 ? atPickCustom.preset.keys[0].x : '-'}`,
    atPickCustom.ok && atPickCustom.preset.keys.length === 1 && atPickCustom.preset.keys[0].x === 9);
  const atSingle: PresetParseResult = PresetCodec.parseFileTextAt(Fixture.PUBGM_LINE, 3, '16:9');
  equalCheck(items, '#125 PresetCodec.parseFileTextAt：单行文本行为与 parseFileText 一致', roundTrip,
    PresetCodec.serialize(atSingle.preset), atSingle.ok && PresetCodec.serialize(atSingle.preset) === roundTrip);

  // #125 B：无 game 字段的 JSON 导入不得兜底成 'imported' 哨兵（PresetPage.doImport 已改用 '' 兜底）
  const noGameJson: string = '{"device":3,"ratio":"16:9","title":"无 game 字段","keys":[' +
    '{"id":1,"keyCode":25,"type":1,"x":10,"y":20}]}';
  const noGameRes: PresetParseResult = PresetCodec.parseJsonString('', noGameJson);
  equalCheck(items, '#125 B：JSON 无 game 字段 + 兜底传空串 → preset.game 保持空串（不是 "imported"）',
    'ok=true, game=""', `ok=${noGameRes.ok}, game="${noGameRes.preset.game}"`,
    noGameRes.ok && noGameRes.preset.game === '');

  // #126：ConfigShare.fromEditMapping 把「我的配置」EditMapping 转成可分享/导出的 MappingPreset，
  // 往返后按键字段（type/keyRaw/x/y/endX/endY）必须保真。
  const editSample: EditMapping = buildShareSampleMapping();
  const sharePreset: MappingPreset = ConfigShare.fromEditMapping(editSample);
  const shareLine: string = PresetCodec.serialize(sharePreset);
  const shareBackP: PresetParseResult = PresetCodec.parseFileText(shareLine);
  // 注：`.d` 行前缀只有 device/ratio/title，没有 game 字段（游戏归属靠目录/调用方）；所以
  // 往返后 `preset.game` 为空是格式决定，不是丢失——分享/导出文本的 game 文案仍取自调用方传入的
  // 游戏名（`ConfigShare.buildMessage(preset, gameName, …)`）。
  const metaOk: boolean = sharePreset.device === editSample.deviceType && sharePreset.ratio === editSample.ratio &&
    sharePreset.title === editSample.title && sharePreset.game === editSample.game &&
    shareBackP.ok && shareBackP.preset.device === editSample.deviceType &&
    shareBackP.preset.ratio === editSample.ratio && shareBackP.preset.title === editSample.title;
  equalCheck(items, '#126 fromEditMapping：device/ratio/title/game 透传（parse 后 .d 行无 game 属正常）', 'true',
    `${metaOk}`, metaOk);
  const sharedKey: MappingKey | null = shareBackP.preset.keys.length > 0 ? shareBackP.preset.keys[0] : null;
  equalCheck(items, '#126 fromEditMapping：首个按键 type/keyRaw/x/y/endX/endY 保真',
    '1/25/100/200/-101/0',
    sharedKey === null ? '-' : `${sharedKey.type}/${sharedKey.keyRaw}/${sharedKey.x}/${sharedKey.y}/${endSig(sharedKey)}`,
    sharedKey !== null && sharedKey.type === 1 && sharedKey.keyRaw === 25 && sharedKey.x === 100 &&
      sharedKey.y === 200 && endSig(sharedKey) === '-101/0');
  equalCheck(items, '#126 fromEditMapping：direction 随 rawJson 一起透传（序列化文本含 direction 段）',
    'true', `${shareLine.indexOf('"direction"') >= 0}`, shareLine.indexOf('"direction"') >= 0);
  const usbSample: EditMapping = buildShareSampleMapping();
  usbSample.deviceType = 259;
  equalCheck(items, '#126 fromEditMapping：USB D4 的 deviceType=259 落到 .d 可解析的兼容族段 3',
    '259 → 3', `${usbSample.deviceType} → ${ConfigShare.fromEditMapping(usbSample).device}`,
    ConfigShare.fromEditMapping(usbSample).device === 3);
  equalCheck(items, '#126 fromEditMapping：D4 副本导出的 .d 可被 parseFileText 重新解析', 'true',
    `${PresetCodec.parseFileText(PresetCodec.serialize(ConfigShare.fromEditMapping(usbSample))).ok}`,
    PresetCodec.parseFileText(PresetCodec.serialize(ConfigShare.fromEditMapping(usbSample))).ok);

  // ══════════════ I3 #126：ConfigShare.fromEditMapping 新字段 export→parse 往返 ══════════════
  const richMap: EditMapping = buildShareSampleMapping();
  richMap.repeatSwitch = 25;
  richMap.supportFireSwitch = 94;
  richMap.mouse = new XyMouse();
  richMap.mouse.centerX = 1000; richMap.mouse.centerY = 2000; richMap.mouse.moveSpeed = 8;
  richMap.mouse.resetTime = 1234;
  const richMacro: EditControl = new EditControl();
  richMacro.uid = 'r1'; richMacro.type = 23; richMacro.keyRaw = 110; richMacro.x = 10; richMacro.y = 20;
  richMacro.macroId = 7; richMacro.macroIds = [7, 8]; richMacro.macroValid = true;
  const richDelta: EditControl = new EditControl();
  richDelta.uid = 'r2'; richDelta.type = 26; richDelta.keyRaw = 110; richDelta.x = 30; richDelta.y = 40;
  richDelta.deltaTime1 = 10; richDelta.deltaTime2 = 20; richDelta.deltaTime3 = 30;
  richMap.controls.push(richMacro);
  richMap.controls.push(richDelta);
  const richLine: string = PresetCodec.serialize(ConfigShare.fromEditMapping(richMap));
  const richBack: XyBridgeResult = XyPresetBridge.fromDotText(richLine, 1, 1);
  equalCheck(items, 'I3 #126 ConfigShare 导出→fromDotText 往返可解析', 'true', `${richBack.ok}`, richBack.ok);
  equalCheck(items, 'I3 #126 导出保留 supportFireSwitch=94 / repeatSwitch=25',
    '94/25', `${richBack.cfg.supportFireSwitch}/${richBack.cfg.repeatSwitch}`,
    richBack.cfg.supportFireSwitch === 94 && richBack.cfg.repeatSwitch === 25);
  equalCheck(items, 'I3 #126 导出保留 mouse.resetTime=1234',
    '1234', `${richBack.cfg.mouse !== null ? richBack.cfg.mouse.resetTime : -1}`,
    richBack.cfg.mouse !== null && richBack.cfg.mouse.resetTime === 1234);
  let richMacroCfg = -1; let richDeltaCfg = -1;
  for (let i = 0; i < richBack.cfg.keys.length; i++) {
    if (richBack.cfg.keys[i].type === 23) {
      richMacroCfg = i;
    }
    if (richBack.cfg.keys[i].type === 26) {
      richDeltaCfg = i;
    }
  }
  equalCheck(items, 'I3 #126 导出保留 macroIds=[7,8]（macroId 兼容保留）',
    '7,8/7', richMacroCfg < 0 ? '-' :
      `${richBack.cfg.keys[richMacroCfg].macroIds.join(',')}/${richBack.cfg.keys[richMacroCfg].macroId}`,
    richMacroCfg >= 0 && richBack.cfg.keys[richMacroCfg].macroIds.join(',') === '7,8' &&
      richBack.cfg.keys[richMacroCfg].macroId === 7);
  equalCheck(items, 'I3 #126 导出保留 deltaTime1..3（10/20/30）',
    '10/20/30', richDeltaCfg < 0 ? '-' :
      `${richBack.cfg.keys[richDeltaCfg].deltaTime1}/${richBack.cfg.keys[richDeltaCfg].deltaTime2}/${richBack.cfg.keys[richDeltaCfg].deltaTime3}`,
    richDeltaCfg >= 0 && richBack.cfg.keys[richDeltaCfg].deltaTime1 === 10 &&
      richBack.cfg.keys[richDeltaCfg].deltaTime2 === 20 && richBack.cfg.keys[richDeltaCfg].deltaTime3 === 30);

  return items;
}

/** #126 自检样本：一份含方向盘的「我的配置」EditMapping（字段取常见默认/非默认混合值） */
function buildShareSampleMapping(): EditMapping {
  const m: EditMapping = new EditMapping();
  m.title = '我的自检方案';
  m.game = 'com.tencent.tmgp.pubgmhd';
  m.deviceType = 6;
  m.ratio = '16:9';
  const c: EditControl = new EditControl();
  c.uid = 'k1';
  c.type = 1;
  c.keyRaw = 25;
  c.x = 100;
  c.y = 200;
  c.endX = -101;
  c.endY = 0;
  m.controls = [c];
  const d: XyDirection = new XyDirection();
  d.centerX = 1000;
  d.centerY = 2000;
  d.r = 100;
  d.up = 94;
  d.right = 109;
  d.down = 108;
  d.left = 107;
  d.walkOn = 1;
  d.walkKey = 130;
  m.direction = d;
  return m;
}

/** #84 目录模型夹具：**不是**真实远端数据，只为验证解析/搜索/拒绝分支；真实数据由 tools/validate-catalog.py 校验 */
class CatalogFixture {
  static readonly GAMES_JSON: string =
    '{"schemaVersion":1,"updatedAt":"2026-12-16","games":[' +
      '{"id":"pubgm","name":"和平精英","aliases":["吃鸡","和平"],"category":"fps",' +
        '"androidPackages":["com.tencent.tmgp.pubgmhd","com.tencent.ig"],"hosBundles":[],"launchLinks":[],' +
        '"defaultRatio":"16:9","defaultPresetId":"pubgm","presetIds":["pubgm","pubgm_18x9"]},' +
      '{"id":"cf","name":"穿越火线","aliases":["CF","枪战王者"],"category":"fps",' +
        '"androidPackages":["com.tencent.tmgp.cf"],"hosBundles":[],"launchLinks":[],' +
        '"defaultRatio":"16:9","defaultPresetId":"cf","presetIds":["cf"]}]}';

  static readonly PRESET_JSON: string =
    '{"schemaVersion":1,"id":"pubgm","gameId":"pubgm","game":"com.tencent.tmgp.pubgmhd",' +
      '"device":3,"ratio":"16:9","title":"官方预设","author":"官方","tags":["官方","16:9"],"description":"夹具",' +
      '"keys":[' +
        '{"id":1,"keyCode":25,"type":1,"x":405,"y":1665,"endX":-101,"endY":0},' +
        '{"id":2,"keyCode":26,"type":1,"x":5535,"y":1728,"endX":-101,"endY":0}]}';

  static readonly PRESET_INDEX_JSON: string =
    '{"schemaVersion":1,"updatedAt":"2026-12-16","presets":[' +
      '{"id":"pubgm","gameId":"pubgm","title":"官方预设","ratio":"16:9","device":3,"keyCount":2},' +
      '{"id":"pubgm_18x9","gameId":"pubgm","title":"官方预设-全面屏手机","ratio":"18:9","device":3,"keyCount":2},' +
      '{"id":"cf","gameId":"cf","title":"官方预设","ratio":"16:9","device":3,"keyCount":2}]}';
}

/**
 * #84 目录模型自检（纯逻辑，无 IO）：games.json 解析与拒绝分支、预置载荷校验、别名搜索、跨文件一致性。
 */
export function runCatalogSelfTest(): Array<PresetTestItem> {
  const items: Array<PresetTestItem> = [];

  const gamesRes: CatalogGamesResult = CatalogModel.parseGames(CatalogFixture.GAMES_JSON);
  equalCheck(items, '#84 games.json 解析（2 款）', 'ok=true, games=2',
    `ok=${gamesRes.ok}, games=${gamesRes.data.games.length}, err=${gamesRes.error}`,
    gamesRes.ok && gamesRes.data.games.length === 2);
  if (gamesRes.ok && gamesRes.data.games.length === 2) {
    const g: CatalogGame = gamesRes.data.games[0];
    equal(items, '#84 游戏字段：名称/别名/包名', '和平精英|吃鸡/和平|com.tencent.tmgp.pubgmhd',
      `${g.name}|${g.aliases.join('/')}|${g.androidPackages[0]}`);
    equal(items, '#84 游戏字段：默认预置', 'pubgm|pubgm/pubgm_18x9',
      `${g.defaultPresetId}|${g.presetIds.join('/')}`);
    equal(items, '#84 游戏字段：nameInferred 缺省 false', 'false', `${g.nameInferred}`);
  }

  const tooNew: CatalogGamesResult = CatalogModel.parseGames(
    CatalogFixture.GAMES_JSON.replace('"schemaVersion":1', '"schemaVersion":2'));
  equalCheck(items, '#84 games.json：schemaVersion 高于本端支持 → 拒绝', 'ok=false',
    `ok=${tooNew.ok}, err=${tooNew.error}`, !tooNew.ok && tooNew.error.indexOf('高于') >= 0);

  const badDefault: CatalogGamesResult = CatalogModel.parseGames(
    CatalogFixture.GAMES_JSON.replace('"defaultPresetId":"cf"', '"defaultPresetId":"nope"'));
  equalCheck(items, '#84 games.json：defaultPresetId 不在 presetIds → 拒绝', 'ok=false',
    `ok=${badDefault.ok}, err=${badDefault.error}`,
    !badDefault.ok && badDefault.error.indexOf('defaultPresetId') >= 0);

  const dupPkg: CatalogGamesResult = CatalogModel.parseGames(
    CatalogFixture.GAMES_JSON.replace('"com.tencent.tmgp.cf"', '"com.tencent.tmgp.pubgmhd"'));
  equalCheck(items, '#84 games.json：包名跨游戏重复 → 拒绝', 'ok=false',
    `ok=${dupPkg.ok}, err=${dupPkg.error}`, !dupPkg.ok && dupPkg.error.indexOf('androidPackages 重复') >= 0);

  const badJson: CatalogGamesResult = CatalogModel.parseGames('{"schemaVersion":1,');
  equalCheck(items, '#84 games.json：坏 JSON → ok=false（不抛异常）', 'ok=false',
    `ok=${badJson.ok}, err=${badJson.error}`, !badJson.ok && badJson.error.length > 0);

  if (gamesRes.ok) {
    const games: Array<CatalogGame> = gamesRes.data.games;
    equal(items, '#84 搜索：别名「吃鸡」命中和平精英', 'pubgm',
      `${CatalogModel.searchGames(games, '吃鸡').length > 0 ? CatalogModel.searchGames(games, '吃鸡')[0].id : '-'}`);
    equal(items, '#84 搜索：别名大小写不敏感「cf」→ CF 游戏', 'cf',
      `${CatalogModel.searchGames(games, 'cf').length > 0 ? CatalogModel.searchGames(games, 'cf')[0].id : '-'}`);
    equal(items, '#84 搜索：包名片段「tencent.tmgp.cf」命中', 'cf',
      `${CatalogModel.searchGames(games, 'tencent.tmgp.cf').length > 0 ?
        CatalogModel.searchGames(games, 'tencent.tmgp.cf')[0].id : '-'}`);
    equal(items, '#84 搜索：空查询返回全部', '2', `${CatalogModel.searchGames(games, '   ').length}`);
    equal(items, '#84 搜索：无命中返回空数组（不是 null）', '0', `${CatalogModel.searchGames(games, 'zzzz').length}`);
    equal(items, '#84 按 id 找游戏：不存在返回 null', 'null',
      `${CatalogModel.findGame(games, 'nope') === null ? 'null' : 'found'}`);
    // 我的配置按游戏归属：EditMapping.game 是包名（androidPackages 任一），大小写不敏感
    const byPkg: CatalogGame | null = CatalogModel.findGameByPackage(games, 'COM.TENCENT.TMGP.CF');
    equal(items, '按包名找游戏（大小写不敏感）→ cf', 'cf', `${byPkg !== null ? byPkg.id : '-'}`);
    equal(items, '按包名找游戏：未知包名返回 null', 'null',
      `${CatalogModel.findGameByPackage(games, 'com.example.nope') === null ? 'null' : 'found'}`);
    equal(items, '按包名找游戏：空串返回 null', 'null',
      `${CatalogModel.findGameByPackage(games, '   ') === null ? 'null' : 'found'}`);
  }

  const pOk = CatalogModel.validatePreset('pubgm', CatalogFixture.PRESET_JSON, ['pubgm', 'cf']);
  equalCheck(items, '#84 预置载荷校验：合法 → ok=true, keyCount=2', 'ok=true, keys=2',
    `ok=${pOk.ok}, keys=${pOk.keyCount}, err=${pOk.error}`, pOk.ok && pOk.keyCount === 2);
  const pId = CatalogModel.validatePreset('other', CatalogFixture.PRESET_JSON, ['pubgm', 'cf']);
  equalCheck(items, '#84 预置载荷校验：id 与文件名不一致 → 拒绝', 'ok=false',
    `ok=${pId.ok}, err=${pId.error}`, !pId.ok && pId.error.indexOf('不一致') >= 0);
  const pVer = CatalogModel.validatePreset('pubgm',
    CatalogFixture.PRESET_JSON.replace('"schemaVersion":1', '"schemaVersion":2'), ['pubgm', 'cf']);
  equalCheck(items, '#84 预置载荷校验：schemaVersion 太高 → 拒绝', 'ok=false',
    `ok=${pVer.ok}, err=${pVer.error}`, !pVer.ok && pVer.error.indexOf('高于') >= 0);
  const pCoord = CatalogModel.validatePreset('pubgm',
    CatalogFixture.PRESET_JSON.replace('"x":405', '"x":99999'), ['pubgm', 'cf']);
  equalCheck(items, '#84 预置载荷校验：坐标越界（>5% 容差）→ 拒绝', 'ok=false',
    `ok=${pCoord.ok}, err=${pCoord.error}`, !pCoord.ok && pCoord.error.indexOf('坐标越界') >= 0);
  const pType = CatalogModel.validatePreset('pubgm',
    CatalogFixture.PRESET_JSON.replace('"keyCode":25,"type":1', '"keyCode":25,"type":99'), ['pubgm', 'cf']);
  equalCheck(items, '#84 预置载荷校验：未收录 type → 拒绝', 'ok=false',
    `ok=${pType.ok}, err=${pType.error}`, !pType.ok && pType.error.indexOf('type') >= 0);
  const pGame = CatalogModel.validatePreset('pubgm', CatalogFixture.PRESET_JSON, ['cf']);
  equalCheck(items, '#84 预置载荷校验：gameId 不在已知游戏里 → 拒绝', 'ok=false',
    `ok=${pGame.ok}, err=${pGame.error}`, !pGame.ok && pGame.error.indexOf('gameId 不存在') >= 0);
  const pEmpty = CatalogModel.validatePreset('pubgm',
    CatalogFixture.PRESET_JSON.replace(/"keys":\[.*\]\}$/, '"keys":[]}'), ['pubgm', 'cf']);
  equalCheck(items, '#84 预置载荷校验：keys 为空 → 拒绝', 'ok=false',
    `ok=${pEmpty.ok}, err=${pEmpty.error}`, !pEmpty.ok && pEmpty.error.indexOf('keys 为空') >= 0);
  // #156：type24/26/27（#103 新基准新增）不应再被 KEY_TYPES_ALLOWED 拒绝
  const pType24 = CatalogModel.validatePreset('pubgm',
    CatalogFixture.PRESET_JSON.replace('"keyCode":25,"type":1', '"keyCode":25,"type":24'), ['pubgm', 'cf']);
  equalCheck(items, '#156 预置载荷校验：type24 → 不再报「未收录」', 'ok=true',
    `ok=${pType24.ok}, err=${pType24.error}`, pType24.ok);
  const pType26 = CatalogModel.validatePreset('pubgm',
    CatalogFixture.PRESET_JSON.replace('"keyCode":25,"type":1', '"keyCode":25,"type":26'), ['pubgm', 'cf']);
  equalCheck(items, '#156 预置载荷校验：type26 → 不再报「未收录」', 'ok=true',
    `ok=${pType26.ok}, err=${pType26.error}`, pType26.ok);
  const pType27 = CatalogModel.validatePreset('pubgm',
    CatalogFixture.PRESET_JSON.replace('"keyCode":25,"type":1', '"keyCode":25,"type":27'), ['pubgm', 'cf']);
  equalCheck(items, '#156 预置载荷校验：type27 → 不再报「未收录」', 'ok=true',
    `ok=${pType27.ok}, err=${pType27.error}`, pType27.ok);
  const pType25Still = CatalogModel.validatePreset('pubgm',
    CatalogFixture.PRESET_JSON.replace('"keyCode":25,"type":1', '"keyCode":25,"type":25'), ['pubgm', 'cf']);
  equalCheck(items, '#156 回归：真正未收录的 type25 仍被拒绝', 'ok=false',
    `ok=${pType25Still.ok}, err=${pType25Still.error}`,
    !pType25Still.ok && pType25Still.error.indexOf('type') >= 0);

  const idxOk: CatalogPresetIndexResult = CatalogModel.parsePresetIndex(CatalogFixture.PRESET_INDEX_JSON);
  equalCheck(items, '#84 presets/index.json 解析（3 条）', 'ok=true, n=3',
    `ok=${idxOk.ok}, n=${idxOk.data.presets.length}, err=${idxOk.error}`,
    idxOk.ok && idxOk.data.presets.length === 3);
  const idxBad: CatalogPresetIndexResult = CatalogModel.parsePresetIndex(
    CatalogFixture.PRESET_INDEX_JSON.replace('"ratio":"16:9","device":3,"keyCount":2',
      '"ratio":"21:9","device":3,"keyCount":2'));
  equalCheck(items, '#84 presets/index.json：非法 ratio → 拒绝', 'ok=false',
    `ok=${idxBad.ok}, err=${idxBad.error}`, !idxBad.ok && idxBad.error.indexOf('ratio') >= 0);

  if (gamesRes.ok && idxOk.ok) {
    const cross: Array<string> = CatalogModel.crossValidate(gamesRes.data.games, idxOk.data.presets);
    equal(items, '#84 跨文件一致性：合法夹具无错误', '0', `${cross.length}`);
    const broken: Array<string> = CatalogModel.crossValidate(gamesRes.data.games, []);
    equalCheck(items, '#84 跨文件一致性：缺预置摘要 → 报错', '有错误', `${broken.length} 条`,
      broken.length > 0);
  }

  equal(items, '#84 预置 id 安全校验', 'true|false|false',
    `${CatalogModel.isSafePresetId('pubgm_18x9')}|${CatalogModel.isSafePresetId('../x')}|` +
      `${CatalogModel.isSafePresetId('')}`);
  equal(items, '#84 SUPPORTED_SCHEMA_VERSION', '1', `${CatalogConst.SUPPORTED_SCHEMA_VERSION}`);

  // #195 已停运目录：旧在线缓存/旧目录里的 3 款必须在 PresetPage 合并时过滤掉（不得复活）
  equal(items, '#195 退役游戏 id：pubgm / zjz / lx12', 'true|true|true',
    `${CatalogModel.isRetiredGameId('pubgm')}|${CatalogModel.isRetiredGameId('zjz')}|` +
      `${CatalogModel.isRetiredGameId('lx12')}`);
  equal(items, '#195 退役旧包名（含历史渠道包）', 'true|true|true',
    `${CatalogModel.isRetiredGamePackage('com.tencent.tmgp.pubgm')}|` +
      `${CatalogModel.isRetiredGamePackage('com.netease.zjz.vivo')}|` +
      `${CatalogModel.isRetiredGamePackage('com.netease.lx12')}`);
  const retiredGameA: CatalogGame = new CatalogGame();
  retiredGameA.id = 'pubgm';
  const retiredGameB: CatalogGame = new CatalogGame();
  retiredGameB.id = 'legacy-renamed';
  retiredGameB.androidPackages = ['com.netease.lx12'];
  const keptGame: CatalogGame = new CatalogGame();
  keptGame.id = 'pubgmhd';
  keptGame.androidPackages = ['com.tencent.tmgp.pubgmhd'];
  equal(items, '#195 isRetiredGame：id 或旧包名任一命中；保留游戏不误伤', 'true|true|false',
    `${CatalogModel.isRetiredGame(retiredGameA)}|${CatalogModel.isRetiredGame(retiredGameB)}|` +
      `${CatalogModel.isRetiredGame(keptGame)}`);
  equal(items, '#195 isRetiredPreset：gameId / 旧包名任一命中；在线新增不误伤', 'true|true|false|false',
    `${CatalogModel.isRetiredPreset('pubgm', '')}|${CatalogModel.isRetiredPreset('', 'com.netease.zjz')}|` +
      `${CatalogModel.isRetiredPreset('pubgmhd', 'com.tencent.tmgp.pubgmhd')}|` +
      `${CatalogModel.isRetiredPreset('newgame', 'com.example.newgame')}`);

  // 在线源顺序 / 自定义源归一化（纯逻辑，不联网）
  const defaultSources: Array<string> = CatalogSync.sources('');
  equal(items, '#84 默认源数量（Pages / jsDelivr / raw 三源）', '3',
    `${defaultSources.length}`);
  equal(items, '#84 自定义源优先 + 末尾斜杠归一化', 'https://example.com/catalog|4',
    `${CatalogSync.normalizeSourceUrl('https://example.com/catalog/')}|` +
      `${CatalogSync.sources('https://example.com/catalog/').length}`);
  equal(items, '#84 自定义源与内置源重复时去重', '3',
    `${CatalogSync.sources('https://raw.githubusercontent.com/wenbin-wb/handjoy-k3-hos/main/catalog').length}`);
  equal(items, '#84 非 http(s) 源被忽略 / 合法性判断', '|false|true',
    `${CatalogSync.normalizeSourceUrl('ftp://example.com/catalog')}|` +
      `${CatalogSync.isValidSourceUrl('ftp://x')}|${CatalogSync.isValidSourceUrl('https://x')}`);

  // 第七轮：在线检查「总预算 / 取消」的纯逻辑（不联网；真实请求预算由 syncInner 的检查点使用这些函数）
  equal(items, '#84 总预算：剩余时间计算（3000 / 已耗尽=0）', '3000|0',
    `${CatalogSync.remainingMs(13000, 10000)}|${CatalogSync.remainingMs(10000, 13000)}`);
  equal(items, '#84 单次超时不超过剩余预算（5s/3s、5s/9s、8s/9s）', '3000|5000|8000',
    `${CatalogSync.capTimeout(5000, 3000)}|${CatalogSync.capTimeout(5000, 9000)}|` +
      `${CatalogSync.capTimeout(8000, 9000)}`);
  equal(items, '#84 剩余预算为 0 → 请求超时 0（不再发请求）', '0', `${CatalogSync.capTimeout(5000, 0)}`);
  const cancelToken: CatalogSyncCancel = new CatalogSyncCancel();
  const beforeCancel: boolean = cancelToken.cancelled;
  cancelToken.cancel();
  equal(items, '#84 取消令牌：初始 false → cancel() 后 true（幂等）', 'false|true|true',
    `${beforeCancel}|${cancelToken.cancelled}|${cancelToken.cancelled}`);
  equal(items, '#84 检查点：无预算=继续 / 未到点=继续 / 到点=timeout / 取消=cancel', '||timeout|cancel',
    `${CatalogSync.stopReason(null, 0, 1000)}|${CatalogSync.stopReason(null, 2000, 1000)}|` +
      `${CatalogSync.stopReason(null, 1000, 1000)}|${CatalogSync.stopReason(cancelToken, 0, 1000)}`);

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
    // #84：游戏目录分组 / 别名搜索（需要 rawfile games.json）
    const games: Array<CatalogGame> = (await PresetLibrary.loadGames(rm)).games;
    equalCheck(items, '#84 内置 games.json 可读且非空', 'games>0', `${games.length} 款`, games.length > 0);
    let linked: number = 0;
    for (let i = 0; i < listed.length; i++) {
      if (listed[i].gameId.length > 0 && listed[i].gameName.length > 0) {
        linked++;
      }
    }
    equalCheck(items, '#84 每个内置预置都能关联到游戏', `${listed.length} 个关联`,
      `${linked}/${listed.length} 个关联`, games.length > 0 && linked === listed.length);
    equalCheck(items, '#84 别名搜索「吃鸡」命中', '>0',
      `${PresetLibrary.filterByQuery(games, listed, '吃鸡').length} 个`,
      PresetLibrary.filterByQuery(games, listed, '吃鸡').length > 0);
    equalCheck(items, '#84 按游戏分组覆盖所有游戏', `${games.length} 组`,
      `${PresetLibrary.grouped(games, listed).length} 组`,
      PresetLibrary.grouped(games, listed).length === games.length);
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

/** 从 extra 里取第二点 endX（extra 缺失/损坏时返回 Gson 默认值 0，不是哨兵 -101） */
function endXOf(k: MappingKey): number {
  if (k.extra.length === 0) {
    return MappingConst.END_X_DEFAULT;
  }
  try {
    const extra: Record<string, Object> = JSON.parse(k.extra) as Record<string, Object>;
    const attr: Record<string, Object> = extra['attribute'] as Record<string, Object>;
    if (attr === undefined || attr === null) {
      return MappingConst.END_X_DEFAULT;
    }
    const down: Record<string, Object> = attr['onDown'] as Record<string, Object>;
    if (down === undefined || down === null) {
      return MappingConst.END_X_DEFAULT;
    }
    const v: Object = down['endX'];
    return typeof v === 'number' ? v as number : MappingConst.END_X_DEFAULT;
  } catch (e) {
    return MappingConst.END_X_DEFAULT;
  }
}

/** 从 extra 里读 `endX/endY` 签名（缺字段按 Gson 默认 0） */
function endSig(k: MappingKey): string {
  if (k.extra.length === 0) {
    return '0/0';
  }
  try {
    const extra: Record<string, Object> = JSON.parse(k.extra) as Record<string, Object>;
    const attr: Record<string, Object> = extra['attribute'] as Record<string, Object>;
    const down: Record<string, Object> = attr['onDown'] as Record<string, Object>;
    const ex: Object = down['endX'];
    const ey: Object = down['endY'];
    const exN: number = typeof ex === 'number' ? ex as number : 0;
    const eyN: number = typeof ey === 'number' ? ey as number : 0;
    return `${exN}/${eyN}`;
  } catch (e) {
    return 'err';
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
