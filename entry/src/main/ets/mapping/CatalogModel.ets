/**
 * #84 游戏目录（catalog）纯逻辑层：games.json / catalog/index.json / presets/index.json 的
 * 解析、schema 校验、关键词搜索（别名匹配，大小写不敏感）与跨文件一致性校验。
 *
 * 设计约束：
 * - 纯逻辑，不碰 UI、不碰文件与网络（IO 见 PresetLibrary / CatalogSync）。
 * - 远端数据一律视为不可信：`schemaVersion <= SUPPORTED_SCHEMA_VERSION` 且逐字段类型校验通过才算 ok；
 *   预置载荷还必须再过 `PresetCodec.parseJsonString` + 坐标/键位校验。
 * - 所有列表型查询都返回空数组，不用 null 表示空结果。
 * - 与 `catalog/README.md`、`tools/validate-catalog.py` 的 schema 约定保持一致。
 */
import { MappingConst, PresetParseResult } from './MappingTypes';
import { PresetCodec } from './PresetCodec';

/** 目录数据契约里用到的常量（禁止在业务代码里写裸数字/裸串） */
export class CatalogConst {
  /** 本端能理解的最高 schemaVersion；远端更高版本一律拒绝（不写缓存，继续用旧缓存/内置库） */
  static readonly SUPPORTED_SCHEMA_VERSION: number = 1;
  static readonly GAME_ID_PATTERN: RegExp = /^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$/;
  static readonly PRESET_ID_PATTERN: RegExp = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/;
  static readonly PACKAGE_PATTERN: RegExp = /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$/;
  static readonly DATE_PATTERN: RegExp = /^\d{4}-\d{2}-\d{2}/;
  /** 预置来源：`PresetMeta.source` 取值 */
  static readonly SOURCE_BUILTIN: string = 'builtin';
  static readonly SOURCE_ONLINE: string = 'online';
  // #195：已停运并下线的游戏（旧在线缓存/旧目录仍可能带回来 → PresetPage 合并前按此过滤）。
  // 包名清单与 tools/build-catalog.py 的 RETIRED_PACKAGES 对齐（原 pubgm / zjz / lx12 的全部 androidPackages）。
  static readonly RETIRED_GAME_IDS: Array<string> = ['pubgm', 'zjz', 'lx12'];
  static readonly RETIRED_GAME_PACKAGES: Array<string> = [
    'com.tencent.tmgp.pubgm',
    'com.netease.zjz', 'com.netease.zjz.huawei', 'com.netease.zjz.m4399', 'com.netease.zjz.meizu',
    'com.netease.zjz.mi', 'com.netease.zjz.qihoo', 'com.netease.zjz.uc', 'com.netease.zjz.vivo',
    'com.netease.zjz.xiaomi', 'com.tencent.tmgp.yongyong.zjz', 'com.netease.chiji',
    'com.netease.lx12'
  ];
  // #156：补 24（TYPE_MACRO_STOP）/26（TYPE_FIREKEY_CHANGE）/27（TYPE_MOBA_CANCEL）三类，与协议层 #103 扩展的编码分支对齐
  // （真源见 protocol/XiaoyaoCodec.ets、protocol/EditModel.ets 的 #103 注释；此处未做跨层常量复用，
  // 以最小改动为先——后续如协议层导出统一类型常量，这里应改为引用）。
  static readonly KEY_TYPES_ALLOWED: Array<number> = [
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 26, 27, 1004, 1005
  ];
}

/** 一款游戏（games.json 的 games[] 元素） */
export class CatalogGame {
  id: string = '';
  name: string = '';
  aliases: Array<string> = [];
  category: string = '';
  androidPackages: Array<string> = [];
  hosBundles: Array<string> = [];
  launchLinks: Array<string> = [];
  defaultRatio: string = '';
  defaultPresetId: string = '';
  presetIds: Array<string> = [];
  /**
   * 可选：中文名是否只是按包名/公开常识「推断」（本仓没有一手的中文名映射来源）。
   * 缺省 false；只影响展示标注，不影响任何功能。
   */
  nameInferred: boolean = false;
}

/** games.json 解析结果体 */
export class CatalogGames {
  schemaVersion: number = 0;
  updatedAt: string = '';
  games: Array<CatalogGame> = [];
}

/** games.json 解析结果（ok=false 时 error 为可直接展示/记日志的原因） */
export class CatalogGamesResult {
  ok: boolean = false;
  error: string = '';
  data: CatalogGames = new CatalogGames();
}

/** catalog/index.json（目录清单） */
export class CatalogIndex {
  schemaVersion: number = 0;
  updatedAt: string = '';
  gamesVersion: string = '';
  presetsVersion: string = '';
  gamesHash: string = '';
  presetsHash: string = '';
  gamesCount: number = 0;
  presetsCount: number = 0;
}

export class CatalogIndexResult {
  ok: boolean = false;
  error: string = '';
  data: CatalogIndex = new CatalogIndex();
}

/** presets/index.json 里的一条预置摘要 */
export class CatalogPresetSummary {
  id: string = '';
  gameId: string = '';
  title: string = '';
  ratio: string = '';
  device: number = 0;
  keyCount: number = 0;
  author: string = '';
  description: string = '';
  tags: Array<string> = [];
}

export class CatalogPresetIndex {
  schemaVersion: number = 0;
  updatedAt: string = '';
  presets: Array<CatalogPresetSummary> = [];
}

export class CatalogPresetIndexResult {
  ok: boolean = false;
  error: string = '';
  data: CatalogPresetIndex = new CatalogPresetIndex();
}

/** 单份预置载荷的校验结果（校验通过才允许写缓存 / 展示） */
export class CatalogPresetCheck {
  ok: boolean = false;
  error: string = '';
  title: string = '';
  gameId: string = '';
  ratio: string = '';
  device: number = 0;
  keyCount: number = 0;
  author: string = '';
  description: string = '';
  tags: Array<string> = [];
}

// ---------------------------------------------------------------- 模块内 JSON 取值小工具

function asRecord(v: Object | null | undefined): Record<string, Object> | null {
  if (v === undefined || v === null) {
    return null;
  }
  if (typeof v !== 'object' || Array.isArray(v)) {
    return null;
  }
  return v as Record<string, Object>;
}

function readStr(rec: Record<string, Object>, key: string): string {
  const v: Object | undefined = rec[key];
  return typeof v === 'string' ? v as string : '';
}

function readNumOrNull(rec: Record<string, Object>, key: string): number | null {
  const v: Object | undefined = rec[key];
  if (typeof v !== 'number') {
    return null;
  }
  const n: number = v as number;
  return Number.isFinite(n) ? n : null;
}

function readBoolOr(rec: Record<string, Object>, key: string, def: boolean): boolean {
  const v: Object | undefined = rec[key];
  return typeof v === 'boolean' ? v as boolean : def;
}

/** 读字符串数组字段：缺失→[]；有值但不是「纯字符串数组」→记错误并返回 [] */
function readStrArray(rec: Record<string, Object>, key: string, path: string,
  errors: Array<string>): Array<string> {
  const out: Array<string> = [];
  const v: Object | undefined = rec[key];
  if (v === undefined || v === null) {
    return out;
  }
  if (!Array.isArray(v)) {
    errors.push(`${path} 不是数组`);
    return out;
  }
  const arr: Array<Object> = v as Array<Object>;
  for (let i = 0; i < arr.length; i++) {
    const o: Object = arr[i];
    if (typeof o !== 'string') {
      errors.push(`${path}[${i}] 不是字符串`);
      continue;
    }
    out.push(o as string);
  }
  return out;
}

function isSafeId(id: string, pattern: RegExp): boolean {
  return id.length > 0 && pattern.test(id);
}

/** JSON 解析错误的可读文本 */
function errText(e: Object): string {
  try {
    if (e instanceof Error) {
      return e.message;
    }
    return `${e}`;
  } catch (e2) {
    return '未知错误';
  }
}

// ---------------------------------------------------------------- 纯逻辑

export class CatalogModel {
  // ------------------------------------------------------------ 解析 games.json

  /**
   * 解析并校验 games.json。
   * 规则：schemaVersion ∈ [1, SUPPORTED]、updatedAt 非空、games 非空；
   * 每款游戏 id/name/category/defaultRatio/defaultPresetId/presetIds/androidPackages 齐全，
   * 包名/ id 合法且全局唯一，defaultPresetId ∈ presetIds。
   */
  static parseGames(text: string): CatalogGamesResult {
    const r: CatalogGamesResult = new CatalogGamesResult();
    const src: string = CatalogModel.stripBom(text).trim();
    if (src.length === 0) {
      r.error = 'games.json 为空';
      return r;
    }
    let parsed: Object | null = null;
    try {
      parsed = JSON.parse(src) as Object;
    } catch (e) {
      r.error = `games.json 不是合法 JSON：${errText(e)}`;
      return r;
    }
    const root: Record<string, Object> | null = asRecord(parsed);
    if (root === null) {
      r.error = 'games.json 根节点不是对象';
      return r;
    }
    const errors: Array<string> = [];
    const sv: number | null = readNumOrNull(root, 'schemaVersion');
    if (sv === null) {
      errors.push('缺少 schemaVersion');
      r.data.schemaVersion = 0;
    } else {
      r.data.schemaVersion = sv;
      if (Math.floor(sv) !== sv || sv < 1) {
        errors.push(`schemaVersion 非法：${sv}`);
      } else if (sv > CatalogConst.SUPPORTED_SCHEMA_VERSION) {
        errors.push(`schemaVersion=${sv} 高于本端支持的 ${CatalogConst.SUPPORTED_SCHEMA_VERSION}`);
      }
    }
    const updatedAt: string = readStr(root, 'updatedAt');
    if (updatedAt.length === 0 || !CatalogConst.DATE_PATTERN.test(updatedAt)) {
      errors.push('缺少或非法 updatedAt');
    }
    r.data.updatedAt = updatedAt;

    const gamesVal: Object | undefined = root['games'];
    if (!Array.isArray(gamesVal)) {
      errors.push('games 字段不是数组');
      r.error = errors.join('；');
      return r;
    }
    const gameArr: Array<Object> = gamesVal as Array<Object>;
    if (gameArr.length === 0) {
      errors.push('games 为空');
    }
    const seenIds: Array<string> = [];
    for (let i = 0; i < gameArr.length; i++) {
      const rec: Record<string, Object> | null = asRecord(gameArr[i]);
      if (rec === null) {
        errors.push(`games[${i}] 不是对象`);
        continue;
      }
      const game: CatalogGame | null = CatalogModel.parseGameRecord(rec, i, errors);
      if (game === null) {
        continue;
      }
      if (seenIds.indexOf(game.id) >= 0) {
        errors.push(`games[${i}].id 重复：${game.id}`);
        continue;
      }
      seenIds.push(game.id);
      r.data.games.push(game);
    }
    // 同一个包名不能同时属于两款游戏（否则无法判定该显示哪一份推荐键位）
    const allPkgs: Array<string> = [];
    for (let i = 0; i < r.data.games.length; i++) {
      const pkgs: Array<string> = r.data.games[i].androidPackages;
      for (let j = 0; j < pkgs.length; j++) {
        if (allPkgs.indexOf(pkgs[j]) >= 0) {
          errors.push(`androidPackages 重复：${pkgs[j]}`);
        } else {
          allPkgs.push(pkgs[j]);
        }
      }
    }
    if (errors.length > 0) {
      r.ok = false;
      r.error = errors.join('；');
      r.data.games = [];
      return r;
    }
    r.ok = true;
    r.error = '';
    return r;
  }

  private static parseGameRecord(rec: Record<string, Object>, i: number,
    errors: Array<string>): CatalogGame | null {
    const p: string = `games[${i}]`;
    const g: CatalogGame = new CatalogGame();
    g.id = readStr(rec, 'id');
    if (!isSafeId(g.id, CatalogConst.GAME_ID_PATTERN)) {
      errors.push(`${p}.id 非法：${g.id}`);
    }
    g.name = readStr(rec, 'name').trim();
    if (g.name.length === 0) {
      errors.push(`${p}.name 为空`);
    }
    g.aliases = readStrArray(rec, 'aliases', `${p}.aliases`, errors);
    g.category = readStr(rec, 'category');
    if (g.category.length === 0) {
      errors.push(`${p}.category 为空`);
    }
    g.androidPackages = readStrArray(rec, 'androidPackages', `${p}.androidPackages`, errors);
    if (g.androidPackages.length === 0) {
      errors.push(`${p}.androidPackages 为空`);
    }
    for (let k = 0; k < g.androidPackages.length; k++) {
      if (!CatalogConst.PACKAGE_PATTERN.test(g.androidPackages[k])) {
        errors.push(`${p}.androidPackages[${k}] 非法包名：${g.androidPackages[k]}`);
      }
    }
    g.hosBundles = readStrArray(rec, 'hosBundles', `${p}.hosBundles`, errors);
    g.launchLinks = readStrArray(rec, 'launchLinks', `${p}.launchLinks`, errors);
    g.defaultRatio = readStr(rec, 'defaultRatio');
    if (MappingConst.RATIOS.indexOf(g.defaultRatio) < 0) {
      errors.push(`${p}.defaultRatio 非法：${g.defaultRatio}`);
    }
    g.defaultPresetId = readStr(rec, 'defaultPresetId');
    g.presetIds = readStrArray(rec, 'presetIds', `${p}.presetIds`, errors);
    if (g.presetIds.length === 0) {
      errors.push(`${p}.presetIds 为空`);
    }
    const seen: Array<string> = [];
    for (let k = 0; k < g.presetIds.length; k++) {
      const pid: string = g.presetIds[k];
      if (!isSafeId(pid, CatalogConst.PRESET_ID_PATTERN)) {
        errors.push(`${p}.presetIds[${k}] 非法：${pid}`);
      }
      if (seen.indexOf(pid) >= 0) {
        errors.push(`${p}.presetIds 重复：${pid}`);
      }
      seen.push(pid);
    }
    if (g.defaultPresetId.length === 0 || g.presetIds.indexOf(g.defaultPresetId) < 0) {
      errors.push(`${p}.defaultPresetId 不在 presetIds 里：${g.defaultPresetId}`);
    }
    g.nameInferred = readBoolOr(rec, 'nameInferred', false);
    return g;
  }

  // ------------------------------------------------------------ 解析 index.json / presets/index.json

  /** 解析并校验 catalog/index.json（清单版本、数量与哈希） */
  static parseIndex(text: string): CatalogIndexResult {
    const r: CatalogIndexResult = new CatalogIndexResult();
    const src: string = CatalogModel.stripBom(text).trim();
    if (src.length === 0) {
      r.error = 'index.json 为空';
      return r;
    }
    let parsed: Object | null = null;
    try {
      parsed = JSON.parse(src) as Object;
    } catch (e) {
      r.error = `index.json 不是合法 JSON：${errText(e)}`;
      return r;
    }
    const root: Record<string, Object> | null = asRecord(parsed);
    if (root === null) {
      r.error = 'index.json 根节点不是对象';
      return r;
    }
    const errors: Array<string> = [];
    const sv: number | null = readNumOrNull(root, 'schemaVersion');
    if (sv === null) {
      errors.push('缺少 schemaVersion');
    } else {
      r.data.schemaVersion = sv;
      if (Math.floor(sv) !== sv || sv < 1) {
        errors.push(`schemaVersion 非法：${sv}`);
      } else if (sv > CatalogConst.SUPPORTED_SCHEMA_VERSION) {
        errors.push(`schemaVersion=${sv} 高于本端支持的 ${CatalogConst.SUPPORTED_SCHEMA_VERSION}`);
      }
    }
    r.data.updatedAt = readStr(root, 'updatedAt');
    if (r.data.updatedAt.length === 0 || !CatalogConst.DATE_PATTERN.test(r.data.updatedAt)) {
      errors.push('缺少或非法 updatedAt');
    }
    r.data.gamesVersion = readStr(root, 'gamesVersion');
    r.data.presetsVersion = readStr(root, 'presetsVersion');
    r.data.gamesHash = readStr(root, 'gamesHash');
    r.data.presetsHash = readStr(root, 'presetsHash');
    if (r.data.presetsHash.length === 0) {
      errors.push('缺少 presetsHash');
    }
    const pc: number | null = readNumOrNull(root, 'presetsCount');
    if (pc === null || Math.floor(pc) !== pc || pc < 0) {
      errors.push('缺少或非法 presetsCount');
    } else {
      r.data.presetsCount = pc;
    }
    const gc: number | null = readNumOrNull(root, 'gamesCount');
    r.data.gamesCount = gc === null ? 0 : gc;
    if (errors.length > 0) {
      r.error = errors.join('；');
      return r;
    }
    r.ok = true;
    r.error = '';
    return r;
  }

  /** 解析并校验 presets/index.json（预置摘要列表） */
  static parsePresetIndex(text: string): CatalogPresetIndexResult {
    const r: CatalogPresetIndexResult = new CatalogPresetIndexResult();
    const src: string = CatalogModel.stripBom(text).trim();
    if (src.length === 0) {
      r.error = 'presets/index.json 为空';
      return r;
    }
    let parsed: Object | null = null;
    try {
      parsed = JSON.parse(src) as Object;
    } catch (e) {
      r.error = `presets/index.json 不是合法 JSON：${errText(e)}`;
      return r;
    }
    const root: Record<string, Object> | null = asRecord(parsed);
    if (root === null) {
      r.error = 'presets/index.json 根节点不是对象';
      return r;
    }
    const errors: Array<string> = [];
    const sv: number | null = readNumOrNull(root, 'schemaVersion');
    if (sv === null) {
      errors.push('缺少 schemaVersion');
    } else {
      r.data.schemaVersion = sv;
      if (Math.floor(sv) !== sv || sv < 1) {
        errors.push(`schemaVersion 非法：${sv}`);
      } else if (sv > CatalogConst.SUPPORTED_SCHEMA_VERSION) {
        errors.push(`schemaVersion=${sv} 高于本端支持的 ${CatalogConst.SUPPORTED_SCHEMA_VERSION}`);
      }
    }
    r.data.updatedAt = readStr(root, 'updatedAt');
    if (r.data.updatedAt.length === 0) {
      errors.push('缺少 updatedAt');
    }
    const arrVal: Object | undefined = root['presets'];
    if (!Array.isArray(arrVal)) {
      errors.push('presets 字段不是数组');
      r.error = errors.join('；');
      return r;
    }
    const arr: Array<Object> = arrVal as Array<Object>;
    const seen: Array<string> = [];
    for (let i = 0; i < arr.length; i++) {
      const rec: Record<string, Object> | null = asRecord(arr[i]);
      if (rec === null) {
        errors.push(`presets[${i}] 不是对象`);
        continue;
      }
      const s: CatalogPresetSummary = CatalogModel.parseSummary(rec, i, errors);
      if (seen.indexOf(s.id) >= 0) {
        errors.push(`presets[${i}].id 重复：${s.id}`);
        continue;
      }
      seen.push(s.id);
      r.data.presets.push(s);
    }
    if (errors.length > 0) {
      r.error = errors.join('；');
      r.data.presets = [];
      return r;
    }
    r.ok = true;
    return r;
  }

  private static parseSummary(rec: Record<string, Object>, i: number,
    errors: Array<string>): CatalogPresetSummary {
    const p: string = `presets[${i}]`;
    const s: CatalogPresetSummary = new CatalogPresetSummary();
    s.id = readStr(rec, 'id');
    if (!isSafeId(s.id, CatalogConst.PRESET_ID_PATTERN)) {
      errors.push(`${p}.id 非法：${s.id}`);
    }
    s.gameId = readStr(rec, 'gameId');
    if (!isSafeId(s.gameId, CatalogConst.GAME_ID_PATTERN)) {
      errors.push(`${p}.gameId 非法：${s.gameId}`);
    }
    s.title = readStr(rec, 'title').trim();
    if (s.title.length === 0) {
      errors.push(`${p}.title 为空`);
    }
    s.ratio = readStr(rec, 'ratio');
    if (MappingConst.RATIOS.indexOf(s.ratio) < 0) {
      errors.push(`${p}.ratio 非法：${s.ratio}`);
    }
    const dev: number | null = readNumOrNull(rec, 'device');
    if (dev === null || dev < MappingConst.DEVICE_MIN || dev > MappingConst.DEVICE_MAX) {
      errors.push(`${p}.device 非法`);
    } else {
      s.device = dev;
    }
    const kc: number | null = readNumOrNull(rec, 'keyCount');
    if (kc === null || Math.floor(kc) !== kc || kc <= 0) {
      errors.push(`${p}.keyCount 非法`);
    } else {
      s.keyCount = kc;
    }
    s.author = readStr(rec, 'author');
    s.description = readStr(rec, 'description');
    s.tags = readStrArray(rec, 'tags', `${p}.tags`, errors);
    return s;
  }

  // ------------------------------------------------------------ 解析/校验单份预置载荷

  /**
   * 校验一份预置 JSON（rawfile 内置与在线下载共用）。
   * @param expectedId 文件名（不含 .json）；要求载荷里的 `id` 与之一致
   * @param gameIds 已知游戏 id 列表；空数组表示不校验 gameId 归属（内置预置冷启动时用）
   */
  static validatePreset(expectedId: string, text: string, gameIds: Array<string>,
    games: Array<CatalogGame> = []): CatalogPresetCheck {
    const out: CatalogPresetCheck = new CatalogPresetCheck();
    const src: string = CatalogModel.stripBom(text).trim();
    if (src.length === 0) {
      out.error = '预置 JSON 为空';
      return out;
    }
    let parsed: Object | null = null;
    try {
      parsed = JSON.parse(src) as Object;
    } catch (e) {
      out.error = `预置 JSON 解析失败：${errText(e)}`;
      return out;
    }
    const root: Record<string, Object> | null = asRecord(parsed);
    if (root === null) {
      out.error = '预置 JSON 根节点不是对象';
      return out;
    }
    const errors: Array<string> = [];
    const sv: number | null = readNumOrNull(root, 'schemaVersion');
    if (sv === null) {
      errors.push('缺少 schemaVersion');
    } else if (Math.floor(sv) !== sv || sv < 1) {
      errors.push(`schemaVersion 非法：${sv}`);
    } else if (sv > CatalogConst.SUPPORTED_SCHEMA_VERSION) {
      errors.push(`schemaVersion=${sv} 高于本端支持的 ${CatalogConst.SUPPORTED_SCHEMA_VERSION}`);
    }
    const id: string = readStr(root, 'id');
    if (id !== expectedId) {
      errors.push(`预置 id=${id} 与文件名 ${expectedId} 不一致`);
    }
    out.gameId = readStr(root, 'gameId');
    if (out.gameId.length === 0) {
      errors.push('缺少 gameId');
    } else if (gameIds.length > 0 && gameIds.indexOf(out.gameId) < 0) {
      errors.push(`gameId 不存在：${out.gameId}`);
    }
    const gamePackage: string = readStr(root, 'game');
    if (gamePackage.length === 0) {
      errors.push('缺少 game（游戏包名）');
    } else if (games.length > 0) {
      // #133⑧：预置载荷的 game 必须是 gameId 对应游戏的 androidPackages 之一
      const ownerGame: CatalogGame | null = CatalogModel.findGame(games, out.gameId);
      if (ownerGame !== null && ownerGame.androidPackages.indexOf(gamePackage) < 0) {
        errors.push(`game 包名 ${gamePackage} 不属于游戏 ${out.gameId} 的 androidPackages`);
      }
    }
    out.author = readStr(root, 'author');
    out.description = readStr(root, 'description');
    out.tags = readStrArray(root, 'tags', 'tags', errors);

    // 键位走 PresetCodec：必要字段、坐标区间（含 5% 容差）、宽高比/型号都在那里
    const res: PresetParseResult = PresetCodec.parseJsonString('', src);
    if (!res.ok) {
      errors.unshift(res.error);
    } else {
      out.title = res.preset.title;
      out.ratio = res.preset.ratio;
      out.device = res.preset.device;
      out.keyCount = res.preset.keys.length;
      if (out.title.length === 0) {
        errors.push('缺少 title');
      }
      if (out.keyCount === 0) {
        errors.push('keys 为空');
      }
      for (let i = 0; i < res.preset.keys.length; i++) {
        const t: number = res.preset.keys[i].type;
        if (CatalogConst.KEY_TYPES_ALLOWED.indexOf(t) < 0) {
          errors.push(`keys[${i}].type 未收录：${t}`);
        }
      }
    }
    if (errors.length > 0) {
      out.ok = false;
      out.error = errors.join('；');
      return out;
    }
    out.ok = true;
    return out;
  }

  // ------------------------------------------------------------ 跨文件一致性

  /**
   * games.json 与 presets/index.json 的一致性：
   * - 每个游戏 presetIds 都在预置摘要里；
   * - 每条预置摘要的 gameId 都存在，且该游戏的 presetIds 包含它；
   * - defaultPresetId ∈ presetIds。
   * 返回空数组表示一致。
   */
  static crossValidate(games: Array<CatalogGame>, presets: Array<CatalogPresetSummary>): Array<string> {
    const errors: Array<string> = [];
    const allIds: Array<string> = [];
    for (let i = 0; i < presets.length; i++) {
      allIds.push(presets[i].id);
      if (CatalogModel.findGame(games, presets[i].gameId) === null) {
        errors.push(`预置 ${presets[i].id} 的 gameId 不存在：${presets[i].gameId}`);
      }
    }
    for (let i = 0; i < games.length; i++) {
      const g: CatalogGame = games[i];
      for (let j = 0; j < g.presetIds.length; j++) {
        if (allIds.indexOf(g.presetIds[j]) < 0) {
          errors.push(`游戏 ${g.id} 的 presetIds 缺少预置：${g.presetIds[j]}`);
        }
      }
      for (let j = 0; j < presets.length; j++) {
        if (presets[j].gameId === g.id && g.presetIds.indexOf(presets[j].id) < 0) {
          errors.push(`预置 ${presets[j].id} 属于游戏 ${g.id}，但未列入该游戏 presetIds`);
        }
      }
      if (g.presetIds.indexOf(g.defaultPresetId) < 0) {
        errors.push(`游戏 ${g.id} 的 defaultPresetId 不在 presetIds：${g.defaultPresetId}`);
      }
    }
    return errors;
  }

  // ------------------------------------------------------------ 查询 / 搜索

  /** 按 id 找游戏；找不到返回 null（单个查找，不是列表查询） */
  static findGame(games: Array<CatalogGame>, gameId: string): CatalogGame | null {
    for (let i = 0; i < games.length; i++) {
      if (games[i].id === gameId) {
        return games[i];
      }
    }
    return null;
  }

  /**
   * 按包名找游戏（任一 androidPackages，大小写不敏感）；找不到返回 null。
   * 用于「我的配置按游戏归属」：EditMapping.game 存的是游戏包名。
   */
  static findGameByPackage(games: Array<CatalogGame>, pkg: string): CatalogGame | null {
    const raw: string = pkg === undefined || pkg === null ? '' : pkg;
    const p: string = raw.trim().toLowerCase();
    if (p.length === 0) {
      return null;
    }
    for (let i = 0; i < games.length; i++) {
      const pkgs: Array<string> = games[i].androidPackages;
      for (let k = 0; k < pkgs.length; k++) {
        if (pkgs[k].toLowerCase() === p) {
          return games[i];
        }
      }
    }
    return null;
  }

  // ------------------------------------------------------------ #195 已停运目录（退役过滤）

  /** #195：是否已停运游戏 id（去空白、大小写不敏感） */
  static isRetiredGameId(id: string): boolean {
    const v: string = (id === undefined || id === null ? '' : id).trim().toLowerCase();
    if (v.length === 0) {
      return false;
    }
    for (let i = 0; i < CatalogConst.RETIRED_GAME_IDS.length; i++) {
      if (CatalogConst.RETIRED_GAME_IDS[i].toLowerCase() === v) {
        return true;
      }
    }
    return false;
  }

  /** #195：是否已停运游戏的历史安卓包名（含渠道包；去空白、大小写不敏感） */
  static isRetiredGamePackage(pkg: string): boolean {
    const v: string = (pkg === undefined || pkg === null ? '' : pkg).trim().toLowerCase();
    if (v.length === 0) {
      return false;
    }
    for (let i = 0; i < CatalogConst.RETIRED_GAME_PACKAGES.length; i++) {
      if (CatalogConst.RETIRED_GAME_PACKAGES[i].toLowerCase() === v) {
        return true;
      }
    }
    return false;
  }

  /** #195：游戏目录项是否属于已停运游戏（id 或任一安卓包名命中） */
  static isRetiredGame(game: CatalogGame): boolean {
    if (CatalogModel.isRetiredGameId(game.id)) {
      return true;
    }
    for (let i = 0; i < game.androidPackages.length; i++) {
      if (CatalogModel.isRetiredGamePackage(game.androidPackages[i])) {
        return true;
      }
    }
    return false;
  }

  /** #195：预置是否属于已停运游戏（gameId 或 game 包名命中；旧缓存可能只带其中一个） */
  static isRetiredPreset(gameId: string, game: string): boolean {
    return CatalogModel.isRetiredGameId(gameId) || CatalogModel.isRetiredGamePackage(game);
  }

  /** 全部游戏 id（按 games 顺序） */
  static gameIds(games: Array<CatalogGame>): Array<string> {
    const out: Array<string> = [];
    for (let i = 0; i < games.length; i++) {
      out.push(games[i].id);
    }
    return out;
  }

  /**
   * 关键词搜索（大小写不敏感）：匹配 name / aliases / id（前缀优先）与 androidPackages。
   * 空查询返回原数组（全部游戏）。
   */
  static searchGames(games: Array<CatalogGame>, query: string): Array<CatalogGame> {
    const raw: string = query === undefined || query === null ? '' : query;
    const q: string = raw.trim().toLowerCase();
    if (q.length === 0) {
      return games;
    }
    const top: Array<CatalogGame> = [];
    const mid: Array<CatalogGame> = [];
    const low: Array<CatalogGame> = [];
    for (let i = 0; i < games.length; i++) {
      const score: number = CatalogModel.matchScore(games[i], q);
      if (score >= 3) {
        top.push(games[i]);
      } else if (score === 2) {
        mid.push(games[i]);
      } else if (score === 1) {
        low.push(games[i]);
      }
    }
    return top.concat(mid).concat(low);
  }

  /** 3 = 名称/别名前缀命中；2 = 名称/别名/id 包含；1 = 仅包名包含；0 = 未命中 */
  private static matchScore(g: CatalogGame, q: string): number {
    const name: string = g.name.toLowerCase();
    if (name.indexOf(q) === 0) {
      return 3;
    }
    for (let i = 0; i < g.aliases.length; i++) {
      if (g.aliases[i].toLowerCase().indexOf(q) === 0) {
        return 3;
      }
    }
    if (name.indexOf(q) >= 0) {
      return 2;
    }
    for (let i = 0; i < g.aliases.length; i++) {
      if (g.aliases[i].toLowerCase().indexOf(q) >= 0) {
        return 2;
      }
    }
    if (g.id.toLowerCase().indexOf(q) >= 0) {
      return 2;
    }
    for (let i = 0; i < g.androidPackages.length; i++) {
      if (g.androidPackages[i].toLowerCase().indexOf(q) >= 0) {
        return 1;
      }
    }
    return 0;
  }

  /** 是否为合法预置 id（文件名安全；防路径穿越） */
  static isSafePresetId(id: string): boolean {
    return isSafeId(id, CatalogConst.PRESET_ID_PATTERN);
  }

  /** 是否为合法游戏 id */
  static isSafeGameId(id: string): boolean {
    return isSafeId(id, CatalogConst.GAME_ID_PATTERN);
  }

  /** 去掉 UTF-8 BOM（JSON.parse 不认首字符 \uFEFF） */
  static stripBom(text: string): string {
    if (text === undefined || text === null) {
      return '';
    }
    return text.length > 0 && text.charCodeAt(0) === 0xFEFF ? text.substring(1) : text;
  }
}
