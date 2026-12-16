/**
 * 内置预设库：从 `resources/rawfile/presets/<name>.json` 读取出厂预设。
 * 依赖显式传入 resourceManager（无 UI 耦合，非 UI 文件里不能用 getContext(this)）。
 *
 * 目录约定：`resources/rawfile/presets/<别名>.json`，<别名> 即 PresetMeta.name（如 pubgm / hyxd）。
 * 文件内容：`{"schemaVersion":1,"id":"pubgm","gameId":"pubgm","game":"<游戏包名>",
 *   "device":3,"ratio":"16:9","title":"官方预设","keys":[...],"author":"官方","tags":["官方","16:9"]}`。
 *
 * #84：`resources/rawfile/games.json` 是游戏目录（中文名/别名/包名/推荐预置）；
 * `listBuiltin` 会把 `PresetMeta` 按 `presetIds` 关联到游戏（gameId / gameName / ratio / device），
 * 供 PresetPage 按游戏分组与别名搜索。目录缺失/损坏时仍能列出预设本身（gameId 为空，归入「其他」）。
 */
import { resourceManager } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { MappingPreset, PresetParseResult } from './MappingTypes';
import { PresetCodec } from './PresetCodec';
import { AppLog } from '../common/AppLog';
import { CatalogConst, CatalogGame, CatalogGames, CatalogModel } from './CatalogModel';

/** 内置预设的摘要信息（列表页用，不必加载全部键位） */
export class PresetMeta {
  /** 预设名 = rawfile 文件名（不含 .json） */
  name: string = '';
  /** 预设标题（源 .d 第 3 段，如「官方预设」） */
  title: string = '';
  /** 游戏包名（如 com.tencent.tmgp.pubgm） */
  game: string = '';
  keyCount: number = 0;
  // ---- #84 目录扩展（旧调用方不用这些字段也完全兼容） ----
  /** 所属游戏 id（games.json 的 games[].id；关联不上时为空串） */
  gameId: string = '';
  /** 游戏中文名（按 games.json；未知时为空串） */
  gameName: string = '';
  /** 宽高比（16:9 / 18:9 / 19.5:9） */
  ratio: string = '';
  /** 适用设备型号号段（源 .d 首段） */
  device: number = 0;
  /** 来源：builtin（rawfile 内置）/ online（filesDir/catalog_cache 同步缓存） */
  source: string = CatalogConst.SOURCE_BUILTIN;
  description: string = '';
  author: string = '';
  tags: Array<string> = [];
}

/** 按游戏分组的预置列表（列表页用） */
export class PresetGroup {
  gameId: string = '';
  gameName: string = '';
  /** 逗号分隔的别名（展示用，如「吃鸡、和平」） */
  aliasesText: string = '';
  presets: Array<PresetMeta> = [];
}

export class PresetLibrary {
  /** rawfile 下的子目录 */
  static readonly DIR: string = 'presets';
  private static readonly SUFFIX: string = '.json';
  /** rawfile 根下的游戏目录 */
  static readonly GAMES_FILE: string = 'games.json';
  /** getRawFileListSync 不可用/为空时的兜底清单（与本工程交付的 rawfile 保持一致，16 份） */
  private static readonly FALLBACK: Array<string> = [
    'cf', 'cf_18x9', 'chicken', 'chicken_18x9', 'hyxd', 'hyxd_18x9', 'lx12', 'lx12_18x9',
    'mrzh', 'mrzh_18x9', 'pubgm', 'pubgm_18x9', 'pubgmhd', 'pubgmhd_18x9', 'zjz', 'zjz_18x9'
  ];

  /** 列出内置预设摘要（按文件名升序；已按 games.json 关联游戏） */
  static async listBuiltin(rm: resourceManager.ResourceManager): Promise<Array<PresetMeta>> {
    const out: Array<PresetMeta> = [];
    if (rm === undefined || rm === null) {
      AppLog.error('biz', '内置预置：resourceManager 为空');
      return out;
    }
    const games: Array<CatalogGame> = (await PresetLibrary.loadGames(rm)).games;
    const names: Array<string> = PresetLibrary.listNames(rm);
    for (let i = 0; i < names.length; i++) {
      const meta: PresetMeta | null = PresetLibrary.readMeta(rm, names[i]);
      if (meta !== null) {
        PresetLibrary.annotate(meta, games);
        out.push(meta);
      }
    }
    return out;
  }

  /** 载入一个内置预设；name 为 rawfile 文件名（不含 .json） */
  static async loadBuiltin(rm: resourceManager.ResourceManager, name: string): Promise<PresetParseResult> {
    const r: PresetParseResult = new PresetParseResult();
    if (rm === undefined || rm === null) {
      r.error = 'resourceManager 为空';
      return r;
    }
    const safe: string = name === undefined || name === null ? '' : name.trim();
    if (safe.length === 0) {
      r.error = '预设名为空';
      return r;
    }
    // 只接受安全字符，杜绝 ../ 路径穿越
    if (!CatalogModel.isSafePresetId(safe)) {
      r.error = `预设名非法：${name}`;
      return r;
    }
    const text: string | null = PresetLibrary.readText(rm, `${PresetLibrary.DIR}/${safe}${PresetLibrary.SUFFIX}`);
    if (text === null) {
      r.error = `内置预设不存在或不可读：${safe}`;
      return r;
    }
    const parsed: PresetParseResult = PresetCodec.parseJsonString('', text);
    if (parsed.ok && parsed.preset.game.length === 0) {
      parsed.preset.game = safe;
    }
    return parsed;
  }

  /** 读取并校验 rawfile/games.json；失败返回空目录（不抛异常，调用方回退「其他/按文件名」显示） */
  static async loadGames(rm: resourceManager.ResourceManager): Promise<CatalogGames> {
    const empty: CatalogGames = new CatalogGames();
    if (rm === undefined || rm === null) {
      return empty;
    }
    const text: string | null = PresetLibrary.readText(rm, PresetLibrary.GAMES_FILE);
    if (text === null) {
      AppLog.warn('biz', '没有可读的内置 games.json，预置列表按未分组展示');
      return empty;
    }
    const res = CatalogModel.parseGames(text);
    if (!res.ok) {
      AppLog.warn('biz', `内置 games.json 校验失败：${res.error}`);
      return empty;
    }
    return res.data;
  }

  /**
   * 按游戏分组（games 的顺序决定分组顺序，组内按 16:9 → 18:9、device、name 排序）。
   * 未关联到游戏的预置统一进「其他」组。
   */
  static grouped(games: Array<CatalogGame>, metas: Array<PresetMeta>): Array<PresetGroup> {
    const out: Array<PresetGroup> = [];
    const used: Array<boolean> = [];
    for (let i = 0; i < metas.length; i++) {
      used.push(false);
    }
    for (let i = 0; i < games.length; i++) {
      const g: CatalogGame = games[i];
      const group: PresetGroup = new PresetGroup();
      group.gameId = g.id;
      group.gameName = g.name;
      group.aliasesText = g.aliases.join(' / ');
      for (let j = 0; j < metas.length; j++) {
        if (metas[j].gameId === g.id) {
          group.presets.push(metas[j]);
          used[j] = true;
        }
      }
      if (group.presets.length > 0) {
        PresetLibrary.sortPresets(group.presets);
        out.push(group);
      }
    }
    const others: PresetGroup = new PresetGroup();
    others.gameId = '';
    others.gameName = '其他';
    for (let i = 0; i < metas.length; i++) {
      if (!used[i]) {
        others.presets.push(metas[i]);
      }
    }
    if (others.presets.length > 0) {
      PresetLibrary.sortPresets(others.presets);
      out.push(others);
    }
    return out;
  }

  /**
   * 关键词过滤：先按 games 的 name/aliases/id/包名 搜（大小写不敏感），
   * 再顺带匹配预置 title / name。空查询返回原列表。
   */
  static filterByQuery(games: Array<CatalogGame>, metas: Array<PresetMeta>, query: string): Array<PresetMeta> {
    const raw: string = query === undefined || query === null ? '' : query;
    const q: string = raw.trim().toLowerCase();
    if (q.length === 0) {
      return metas;
    }
    const matchedGames: Array<CatalogGame> = CatalogModel.searchGames(games, q);
    const ids: Array<string> = CatalogModel.gameIds(matchedGames);
    const out: Array<PresetMeta> = [];
    for (let i = 0; i < metas.length; i++) {
      const m: PresetMeta = metas[i];
      if (ids.indexOf(m.gameId) >= 0 || m.title.toLowerCase().indexOf(q) >= 0 ||
        m.name.toLowerCase().indexOf(q) >= 0 || m.gameName.toLowerCase().indexOf(q) >= 0) {
        out.push(m);
      }
    }
    return out;
  }

  // ---------------------------------------------------------------- 内部实现

  /** 用 games.json 给一条预置摘要补游戏信息（优先按预置自带的 gameId，旧文件按 presetIds 反查） */
  static annotate(meta: PresetMeta, games: Array<CatalogGame>): void {
    let game: CatalogGame | null = null;
    if (meta.gameId.length > 0) {
      game = CatalogModel.findGame(games, meta.gameId);
    }
    if (game === null) {
      for (let i = 0; i < games.length; i++) {
        if (games[i].presetIds.indexOf(meta.name) >= 0) {
          game = games[i];
          break;
        }
      }
    }
    if (game !== null) {
      meta.gameId = game.id;
      meta.gameName = game.name;
      if (meta.game.length === 0) {
        meta.game = game.androidPackages.length > 0 ? game.androidPackages[0] : '';
      }
    }
  }

  private static sortPresets(presets: Array<PresetMeta>): void {
    presets.sort((a: PresetMeta, b: PresetMeta): number => {
      if (a.ratio !== b.ratio) {
        return a.ratio < b.ratio ? -1 : 1;
      }
      if (a.device !== b.device) {
        return a.device - b.device;
      }
      if (a.name !== b.name) {
        return a.name < b.name ? -1 : 1;
      }
      return 0;
    });
  }

  private static listNames(rm: resourceManager.ResourceManager): Array<string> {
    const out: Array<string> = [];
    try {
      const listed: Array<string> = rm.getRawFileListSync(PresetLibrary.DIR);
      for (let i = 0; i < listed.length; i++) {
        const n: string = listed[i];
        if (n.endsWith(PresetLibrary.SUFFIX)) {
          out.push(n.substring(0, n.length - PresetLibrary.SUFFIX.length));
        }
      }
      out.sort();
    } catch (e) {
      // 目录不存在 / 空目录会抛异常（@ohos.resourceManager 文档：目录内无文件时抛错）
      AppLog.warn('biz', `读取内置预置目录失败（${PresetLibrary.DIR}），改用兜底清单`, e);
    }
    if (out.length === 0) {
      for (let i = 0; i < PresetLibrary.FALLBACK.length; i++) {
        out.push(PresetLibrary.FALLBACK[i]);
      }
    }
    return out;
  }

  private static readMeta(rm: resourceManager.ResourceManager, name: string): PresetMeta | null {
    const text: string | null = PresetLibrary.readText(rm, `${PresetLibrary.DIR}/${name}${PresetLibrary.SUFFIX}`);
    if (text === null) {
      AppLog.warn('biz', `跳过不可读的内置预设（名称长度 ${name.length}）`);
      return null;
    }
    const parsed: PresetParseResult = PresetCodec.parseJsonString('', text);
    if (!parsed.ok) {
      AppLog.warn('biz', `跳过解析失败的内置预设（名称长度 ${name.length}）：${parsed.error}`);
      return null;
    }
    const preset: MappingPreset = parsed.preset;
    const meta: PresetMeta = new PresetMeta();
    meta.name = name;
    meta.title = preset.title;
    meta.game = preset.game;
    meta.keyCount = preset.keys.length;
    meta.ratio = preset.ratio;
    meta.device = preset.device;
    // 展示元字段（可选）：解析失败不影响预置可用
    try {
      const root: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
      const gid: Object | undefined = root['gameId'];
      if (typeof gid === 'string') {
        meta.gameId = gid as string;
      }
      const desc: Object | undefined = root['description'];
      if (typeof desc === 'string') {
        meta.description = desc as string;
      }
      const author: Object | undefined = root['author'];
      if (typeof author === 'string') {
        meta.author = author as string;
      }
      const tags: Object | undefined = root['tags'];
      if (Array.isArray(tags)) {
        const arr: Array<Object> = tags as Array<Object>;
        for (let i = 0; i < arr.length; i++) {
          if (typeof arr[i] === 'string') {
            meta.tags.push(arr[i] as string);
          }
        }
      }
    } catch (e) {
      AppLog.warn('biz', `内置预置展示元字段解析失败（${name}），忽略元字段`, e);
    }
    return meta;
  }

  /** 读 rawfile 文本（UTF-8，去 BOM）；失败返回 null */
  static readText(rm: resourceManager.ResourceManager, path: string): string | null {
    try {
      const bytes: Uint8Array = rm.getRawFileContentSync(path);
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      const text: string = decoder.decodeToString(bytes);
      // 去掉 UTF-8 BOM，避免 JSON.parse 因首字符 \uFEFF 失败
      return text.length > 0 && text.charCodeAt(0) === 0xFEFF ? text.substring(1) : text;
    } catch (e) {
      AppLog.error('biz', '读取内置 rawfile 失败', e);
      return null;
    }
  }
}
