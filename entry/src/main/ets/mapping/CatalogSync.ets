/**
 * #84 在线目录同步（GitHub 静态 catalog/）+ 本地缓存 + 离线兜底。
 *
 * 数据流：多重镜像按顺序拉取 `<base>/index.json` → 校验 → `games.json` + `presets/index.json`
 *        → 逐份预置载荷校验 → 全部通过后才原子写入 `<filesDir>/catalog_cache/`。
 * 约束：
 * - 显式超时：连接 5s / 读取 8s；单源失败/超时立即换下一源（不做无界重试）。
 * - ETag：带 `If-None-Match`，304 直接算「已是最新」；没有 ETag 时按 updatedAt + 哈希比对。
 * - 任何一步校验失败都不写缓存，不覆盖已有可用配置；离线/缓存损坏 → 调用方继续用 rawfile 内置库。
 * - 不阻塞 UI：全部方法都是 async（由页面手动点击触发），也不在后台偷偷联网。
 * - IO 全部走 `filesDir`（调用方传入，避免本层依赖 UI/Ability Context）。
 */
import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from '../common/AppLog';
import { PresetParseResult } from './MappingTypes';
import { PresetCodec } from './PresetCodec';
import {
  CatalogConst, CatalogGame, CatalogGames, CatalogIndex, CatalogIndexResult, CatalogModel, CatalogPresetCheck,
  CatalogPresetIndex, CatalogPresetIndexResult, CatalogPresetSummary
} from './CatalogModel';
import { PresetMeta } from './PresetLibrary';

/** catalog 同步相关的内部常量（禁止在业务代码里写裸数字/裸串） */
class SyncConst {
  static readonly DIR_NAME: string = 'catalog_cache';
  static readonly INDEX_FILE: string = 'index.json';
  static readonly GAMES_FILE: string = 'games.json';
  static readonly PRESETS_DIR: string = 'presets';
  static readonly PRESETS_INDEX_FILE: string = 'index.json';
  static readonly SYNC_META_FILE: string = 'sync_meta.json';
  static readonly SEP: string = '/';
  static readonly SUFFIX: string = '.json';
  static readonly TMP_SUFFIX: string = '.tmp';
  static readonly CONNECT_TIMEOUT_MS: number = 5000;
  static readonly READ_TIMEOUT_MS: number = 8000;
  static readonly HTTP_OK_MIN: number = 200;
  static readonly HTTP_OK_MAX: number = 300;
  static readonly HTTP_NOT_MODIFIED: number = 304;
  /** 防御性上限：目录单次同步最多接受这么多预置（异常大的清单直接判失败） */
  static readonly MAX_PRESETS: number = 300;
  static readonly TAG: string = 'biz';
  static readonly URL_PATTERN: RegExp = /^https?:\/\/[^\s]+$/i;
}

/** 一次文本 HTTP 拉取的结果 */
export class HttpTextResult {
  ok: boolean = false;
  /** HTTP 304（ETag 命中） */
  notModified: boolean = false;
  status: number = 0;
  text: string = '';
  etag: string = '';
  error: string = '';
}

/** 一次同步的结果（给 UI 用；message 是可直接展示的一句话） */
export class CatalogSyncResult {
  /** true = 同步流程走通（有新数据，或远端未变化） */
  ok: boolean = false;
  /** true = 本次写入了新缓存 */
  updated: boolean = false;
  /** true = 远端与本地一致（etag 304 或 updatedAt/hash 相同） */
  upToDate: boolean = false;
  presetCount: number = 0;
  gamesCount: number = 0;
  source: string = '';
  updatedAt: string = '';
  message: string = '';
}

/** `catalog_cache/sync_meta.json` 的形状（仅本机用） */
class CatalogSyncMeta {
  etag: string = '';
  source: string = '';
  updatedAt: string = '';
  presetsHash: string = '';
}

export class CatalogSync {
  /** 内置只读源（按顺序尝试；自定义源会排在最前） */
  static readonly SOURCES: Array<string> = [
    'https://wenbin-wb.github.io/handjoy-k3-hos/catalog',
    'https://cdn.jsdelivr.net/gh/wenbin-wb/handjoy-k3-hos@main/catalog',
    'https://raw.githubusercontent.com/wenbin-wb/handjoy-k3-hos/main/catalog'
  ];

  // ------------------------------------------------------------ HTTP

  /**
   * 拉取 UTF-8 文本。显式超时；失败只返回结果对象，不抛异常。
   * @param etag 非空时带 `If-None-Match`；服务端 304 时 `notModified=true`
   */
  static async fetchText(url: string, connectTimeout: number = SyncConst.CONNECT_TIMEOUT_MS,
    readTimeout: number = SyncConst.READ_TIMEOUT_MS, etag: string = ''): Promise<HttpTextResult> {
    const out: HttpTextResult = new HttpTextResult();
    let req: http.HttpRequest | null = null;
    try {
      req = http.createHttp();
      const header: Record<string, string> = {};
      if (etag.length > 0) {
        header['If-None-Match'] = etag;
      }
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        connectTimeout: connectTimeout,
        readTimeout: readTimeout,
        expectDataType: http.HttpDataType.STRING,
        header: header,
        usingCache: false
      };
      const resp: http.HttpResponse = await req.request(url, options);
      out.status = resp.responseCode as number;
      out.etag = CatalogSync.headerValue(resp.header, 'etag');
      if (typeof resp.result === 'string') {
        out.text = resp.result as string;
      } else {
        out.text = '';
      }
      if (out.status === SyncConst.HTTP_NOT_MODIFIED) {
        out.notModified = true;
        out.error = 'HTTP 304 Not Modified';
      } else if (out.status >= SyncConst.HTTP_OK_MIN && out.status < SyncConst.HTTP_OK_MAX) {
        out.ok = true;
      } else {
        out.error = `HTTP ${out.status}`;
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      out.error = `code=${err.code} ${err.message}`;
      AppLog.warn(SyncConst.TAG, `在线目录请求失败（${CatalogSync.safeUrl(url)}）：${out.error}`, e);
    } finally {
      if (req !== null) {
        try {
          req.destroy();
        } catch (e2) {
          AppLog.warn(SyncConst.TAG, '释放 HTTP 请求对象失败', e2);
        }
      }
    }
    if (!out.ok && !out.notModified) {
      out.error = out.error.length > 0 ? out.error : '请求失败';
    }
    return out;
  }

  /** 从 HttpResponse.header（对象；键名大小写不定）读一个字符串头 */
  private static headerValue(header: Object, name: string): string {
    try {
      if (header === undefined || header === null || typeof header !== 'object') {
        return '';
      }
      const rec: Record<string, Object> = header as Record<string, Object>;
      const keys: Array<string> = Object.keys(rec);
      for (let i = 0; i < keys.length; i++) {
        if (keys[i].toLowerCase() !== name.toLowerCase()) {
          continue;
        }
        const v: Object = rec[keys[i]];
        if (typeof v === 'string') {
          return v as string;
        }
        if (Array.isArray(v)) {
          const arr: Array<Object> = v as Array<Object>;
          if (arr.length > 0 && typeof arr[0] === 'string') {
            return arr[0] as string;
          }
        }
      }
    } catch (e) {
      AppLog.warn(SyncConst.TAG, '读取 HTTP 响应头失败', e);
    }
    return '';
  }

  // ------------------------------------------------------------ 源列表

  /** 自定义源（合法则排最前）+ 内置源；去掉重复项 */
  static sources(customUrl: string = ''): Array<string> {
    const out: Array<string> = [];
    const c: string = CatalogSync.normalizeSourceUrl(customUrl);
    if (c.length > 0) {
      out.push(c);
    }
    for (let i = 0; i < CatalogSync.SOURCES.length; i++) {
      if (out.indexOf(CatalogSync.SOURCES[i]) < 0) {
        out.push(CatalogSync.SOURCES[i]);
      }
    }
    return out;
  }

  /** 规范化自定义源 URL：去首尾空白/末尾斜杠；非 http(s) 返回空串（按未配置处理） */
  static normalizeSourceUrl(url: string): string {
    if (url === undefined || url === null) {
      return '';
    }
    let s: string = url.trim();
    while (s.length > 0 && s.charAt(s.length - 1) === '/') {
      s = s.substring(0, s.length - 1);
    }
    if (s.length === 0 || !SyncConst.URL_PATTERN.test(s)) {
      return '';
    }
    return s;
  }

  /** 用户输入是否像一条合法配置源 URL（保存前校验用） */
  static isValidSourceUrl(url: string): boolean {
    return url !== undefined && url !== null && SyncConst.URL_PATTERN.test(url.trim());
  }

  // ------------------------------------------------------------ 同步主流程

  /**
   * 手动检查更新：按源顺序尝试，单源失败/超时立即下一源；全部失败 → ok=false，
   * message 带最后一次失败原因（调用方结合缓存情况显示「继续使用已缓存/内置」）。
   * 校验通过才写缓存；已有旧缓存时校验失败的远端不会覆盖它。
   */
  static async sync(filesDir: string, customUrl: string = ''): Promise<CatalogSyncResult> {
    const out: CatalogSyncResult = new CatalogSyncResult();
    if (filesDir === undefined || filesDir === null || filesDir.trim().length === 0) {
      out.message = '没有可用的缓存目录';
      return out;
    }
    const root: string = CatalogSync.cachedDir(filesDir);
    const sources: Array<string> = CatalogSync.sources(customUrl);
    const meta: CatalogSyncMeta | null = CatalogSync.readSyncMeta(root);
    const cachedIdx: CatalogIndex | null = CatalogSync.readCachedIndex(root);
    let lastError: string = '';

    for (let s = 0; s < sources.length; s++) {
      const base: string = sources[s];
      const etag: string = meta !== null && meta.source === base ? meta.etag : '';
      let idxResp: HttpTextResult = await CatalogSync.fetchText(base + SyncConst.SEP + SyncConst.INDEX_FILE,
        SyncConst.CONNECT_TIMEOUT_MS, SyncConst.READ_TIMEOUT_MS, etag);
      if (idxResp.status === SyncConst.HTTP_NOT_MODIFIED) {
        if (cachedIdx !== null && CatalogSync.cacheLooksComplete(root, cachedIdx)) {
          CatalogSync.writeSyncMeta(root, base, idxResp.etag, cachedIdx);
          out.ok = true;
          out.upToDate = true;
          out.source = base;
          out.presetCount = cachedIdx.presetsCount;
          out.gamesCount = cachedIdx.gamesCount;
          out.updatedAt = cachedIdx.updatedAt;
          out.message = '已是最新';
          return out;
        }
        // 缓存不完整却拿到 304：去掉 ETag 再拉一次完整清单
        idxResp = await CatalogSync.fetchText(base + SyncConst.SEP + SyncConst.INDEX_FILE,
          SyncConst.CONNECT_TIMEOUT_MS, SyncConst.READ_TIMEOUT_MS);
      }
      if (!idxResp.ok) {
        lastError = `${CatalogSync.safeUrl(base)}：${idxResp.error}`;
        AppLog.warn(SyncConst.TAG, `在线目录源不可用：${lastError}，换下一个源`);
        continue;
      }
      const idxRes: CatalogIndexResult = CatalogModel.parseIndex(idxResp.text);
      if (!idxRes.ok) {
        lastError = `index.json 校验失败：${idxRes.error}`;
        AppLog.warn(SyncConst.TAG, `在线目录清单校验失败（${CatalogSync.safeUrl(base)}）：${idxRes.error}`);
        continue;
      }
      const remoteIndex: CatalogIndex = idxRes.data;
      // 远端版本与本地一致（无 ETag 时按 updatedAt + 哈希比对）→ 已是最新
      if (cachedIdx !== null && cachedIdx.schemaVersion === remoteIndex.schemaVersion &&
        cachedIdx.updatedAt === remoteIndex.updatedAt && cachedIdx.presetsHash === remoteIndex.presetsHash &&
        cachedIdx.gamesHash === remoteIndex.gamesHash && CatalogSync.cacheLooksComplete(root, cachedIdx)) {
        CatalogSync.writeSyncMeta(root, base, idxResp.etag, remoteIndex);
        out.ok = true;
        out.upToDate = true;
        out.source = base;
        out.presetCount = cachedIdx.presetsCount;
        out.gamesCount = cachedIdx.gamesCount;
        out.updatedAt = cachedIdx.updatedAt;
        out.message = '已是最新';
        return out;
      }

      // 1) games.json
      const gamesResp: HttpTextResult = await CatalogSync.fetchText(base + SyncConst.SEP + SyncConst.GAMES_FILE,
        SyncConst.CONNECT_TIMEOUT_MS, SyncConst.READ_TIMEOUT_MS);
      if (!gamesResp.ok) {
        lastError = `games.json 拉取失败：${gamesResp.error}`;
        AppLog.warn(SyncConst.TAG, `${lastError}（${CatalogSync.safeUrl(base)}）`);
        continue;
      }
      const gamesRes = CatalogModel.parseGames(gamesResp.text);
      if (!gamesRes.ok) {
        lastError = `games.json 校验失败：${gamesRes.error}`;
        AppLog.warn(SyncConst.TAG, `${lastError}（${CatalogSync.safeUrl(base)}）`);
        continue;
      }
      const games: CatalogGames = gamesRes.data;

      // 2) presets/index.json
      const listResp: HttpTextResult = await CatalogSync.fetchText(
        base + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + SyncConst.PRESETS_INDEX_FILE,
        SyncConst.CONNECT_TIMEOUT_MS, SyncConst.READ_TIMEOUT_MS);
      if (!listResp.ok) {
        lastError = `presets/index.json 拉取失败：${listResp.error}`;
        AppLog.warn(SyncConst.TAG, `${lastError}（${CatalogSync.safeUrl(base)}）`);
        continue;
      }
      const listRes: CatalogPresetIndexResult = CatalogModel.parsePresetIndex(listResp.text);
      if (!listRes.ok) {
        lastError = `presets/index.json 校验失败：${listRes.error}`;
        AppLog.warn(SyncConst.TAG, `${lastError}（${CatalogSync.safeUrl(base)}）`);
        continue;
      }
      const presetIndex: CatalogPresetIndex = listRes.data;
      if (presetIndex.presets.length > SyncConst.MAX_PRESETS) {
        lastError = `presets/index.json 条目过多（${presetIndex.presets.length}）`;
        AppLog.warn(SyncConst.TAG, lastError);
        continue;
      }
      if (presetIndex.presets.length !== remoteIndex.presetsCount) {
        lastError = `预置数量与 index.json 不一致（${presetIndex.presets.length} != ${remoteIndex.presetsCount}）`;
        AppLog.warn(SyncConst.TAG, lastError);
        continue;
      }
      const crossErrors: Array<string> = CatalogModel.crossValidate(games.games, presetIndex.presets);
      if (crossErrors.length > 0) {
        lastError = `games/presets 不一致：${crossErrors.join('；')}`;
        AppLog.warn(SyncConst.TAG, lastError);
        continue;
      }

      // 3) 逐份预置：必须全部校验通过才写缓存
      const gameIds: Array<string> = CatalogModel.gameIds(games.games);
      const texts: Array<string> = [];
      let failed: boolean = false;
      for (let i = 0; i < presetIndex.presets.length; i++) {
        const summary: CatalogPresetSummary = presetIndex.presets[i];
        if (!CatalogModel.isSafePresetId(summary.id)) {
          lastError = `预置 id 非法：${summary.id}`;
          failed = true;
          break;
        }
        const pResp: HttpTextResult = await CatalogSync.fetchText(
          base + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + summary.id + SyncConst.SUFFIX,
          SyncConst.CONNECT_TIMEOUT_MS, SyncConst.READ_TIMEOUT_MS);
        if (!pResp.ok) {
          lastError = `预置 ${summary.id} 拉取失败：${pResp.error}`;
          failed = true;
          break;
        }
        const chk: CatalogPresetCheck = CatalogModel.validatePreset(summary.id, pResp.text, gameIds);
        if (!chk.ok) {
          lastError = `预置 ${summary.id} 校验失败：${chk.error}`;
          failed = true;
          break;
        }
        if (chk.gameId !== summary.gameId || chk.ratio !== summary.ratio || chk.device !== summary.device ||
          chk.keyCount !== summary.keyCount || chk.title !== summary.title) {
          lastError = `预置 ${summary.id} 与 presets/index.json 摘要不一致`;
          failed = true;
          break;
        }
        texts.push(pResp.text);
      }
      if (failed) {
        AppLog.warn(SyncConst.TAG, `${lastError}（${CatalogSync.safeUrl(base)}）`);
        continue;
      }

      // 4) 全部通过 → 写缓存（校验在写之前完成）
      if (!CatalogSync.writeCache(root, idxResp.text, gamesResp.text, listResp.text, presetIndex.presets,
        texts)) {
        lastError = '写入本地缓存失败';
        AppLog.error(SyncConst.TAG, lastError);
        break;
      }
      CatalogSync.writeSyncMeta(root, base, idxResp.etag, remoteIndex);
      out.ok = true;
      out.updated = true;
      out.updatedAt = remoteIndex.updatedAt;
      out.source = base;
      out.presetCount = presetIndex.presets.length;
      out.gamesCount = games.games.length;
      out.message = `更新成功 ${presetIndex.presets.length} 项`;
      AppLog.info(SyncConst.TAG,
        `在线目录同步成功：${presetIndex.presets.length} 份预置 / ${games.games.length} 款游戏（${CatalogSync.safeUrl(base)}）`);
      return out;
    }

    out.ok = false;
    // UI 要区分「断网 / 域名不可达 / 数据校验失败 / 写缓存失败」：把最后一次源的原因透出去
    // （旧文案固定「离线使用内置库」，页面又合并着在线缓存，会误报）。
    out.message = lastError.length > 0 ? lastError : '所有在线源均不可用';
    AppLog.warn(SyncConst.TAG,
      `在线目录同步失败，继续用本地缓存/内置库：${lastError.length > 0 ? lastError : '所有源均不可用'}`);
    return out;
  }

  // ------------------------------------------------------------ 缓存读取（同步 fs）

  /** `<filesDir>/catalog_cache` */
  static cachedDir(filesDir: string): string {
    return filesDir + SyncConst.SEP + SyncConst.DIR_NAME;
  }

  /** 读取缓存里的 games.json；不存在/校验失败返回空目录（调用方回退 rawfile 内置 games.json） */
  static loadCachedGames(filesDir: string): CatalogGames {
    if (filesDir === undefined || filesDir === null || filesDir.length === 0) {
      return new CatalogGames();
    }
    return CatalogSync.loadCachedGamesAt(CatalogSync.cachedDir(filesDir));
  }

  private static loadCachedGamesAt(root: string): CatalogGames {
    const empty: CatalogGames = new CatalogGames();
    const text: string | null = CatalogSync.readTextFile(root + SyncConst.SEP + SyncConst.GAMES_FILE);
    if (text === null) {
      return empty;
    }
    const res = CatalogModel.parseGames(text);
    if (!res.ok) {
      AppLog.warn(SyncConst.TAG, `缓存 games.json 校验失败，回退内置目录：${res.error}`);
      return empty;
    }
    return res.data;
  }

  /** 列出缓存里的在线预置摘要（带 source='online'）；缓存缺失/损坏返回空数组 */
  static listCachedPresets(filesDir: string): Array<PresetMeta> {
    if (filesDir === undefined || filesDir === null || filesDir.length === 0) {
      return [];
    }
    return CatalogSync.listCachedAt(CatalogSync.cachedDir(filesDir));
  }

  /** 列出某个 catalog_cache 根目录下的在线预置摘要（逐份校验载荷；不合格的跳过 → 内置同名预置顶上） */
  private static listCachedAt(root: string): Array<PresetMeta> {
    const out: Array<PresetMeta> = [];
    const listText: string | null = CatalogSync.readTextFile(
      root + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + SyncConst.PRESETS_INDEX_FILE);
    if (listText === null) {
      return out;
    }
    const listRes: CatalogPresetIndexResult = CatalogModel.parsePresetIndex(listText);
    if (!listRes.ok) {
      AppLog.warn(SyncConst.TAG, `缓存 presets/index.json 校验失败，回退内置库：${listRes.error}`);
      return out;
    }
    const games: Array<CatalogGame> = CatalogSync.loadCachedGamesAt(root).games;
    const gameIds: Array<string> = CatalogModel.gameIds(games);
    for (let i = 0; i < listRes.data.presets.length; i++) {
      const s: CatalogPresetSummary = listRes.data.presets[i];
      if (!CatalogModel.isSafePresetId(s.id)) {
        continue;
      }
      const path: string = root + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + s.id + SyncConst.SUFFIX;
      if (!CatalogSync.fileExists(path)) {
        continue;
      }
      // 列表阶段也校验载荷（缓存可能被外部损坏）：不合格的条目不展示，同名内置预置照常顶上
      const text: string | null = CatalogSync.readTextFile(path);
      if (text === null) {
        continue;
      }
      const chk: CatalogPresetCheck = CatalogModel.validatePreset(s.id, text, gameIds);
      if (!chk.ok) {
        AppLog.warn(SyncConst.TAG, `缓存预置 ${s.id} 校验失败，跳过（改用内置库同名预置）：${chk.error}`);
        continue;
      }
      if (chk.title !== s.title || chk.ratio !== s.ratio || chk.device !== s.device ||
        chk.keyCount !== s.keyCount || chk.gameId !== s.gameId) {
        AppLog.warn(SyncConst.TAG, `缓存预置 ${s.id} 与 presets/index.json 摘要不一致，跳过`);
        continue;
      }
      const meta: PresetMeta = new PresetMeta();
      meta.name = s.id;
      meta.title = s.title;
      meta.gameId = s.gameId;
      meta.ratio = s.ratio;
      meta.device = s.device;
      meta.keyCount = s.keyCount;
      meta.source = CatalogConst.SOURCE_ONLINE;
      meta.description = s.description;
      meta.author = s.author;
      for (let t = 0; t < s.tags.length; t++) {
        meta.tags.push(s.tags[t]);
      }
      const g: CatalogGame | null = CatalogModel.findGame(games, s.gameId);
      if (g !== null) {
        meta.gameName = g.name;
        meta.game = g.androidPackages.length > 0 ? g.androidPackages[0] : '';
      }
      out.push(meta);
    }
    return out;
  }

  /** 读取并校验缓存里的一份在线预置；失败返回 ok=false 的 PresetParseResult（不抛异常） */
  static async loadCachedPreset(filesDir: string, id: string): Promise<PresetParseResult> {
    const r: PresetParseResult = new PresetParseResult();
    if (!CatalogModel.isSafePresetId(id)) {
      r.error = `预设名非法：${id}`;
      return r;
    }
    if (filesDir === undefined || filesDir === null || filesDir.length === 0) {
      r.error = '没有可用的缓存目录';
      return r;
    }
    const root: string = CatalogSync.cachedDir(filesDir);
    const text: string | null = CatalogSync.readTextFile(
      root + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + id + SyncConst.SUFFIX);
    if (text === null) {
      r.error = `在线预置不存在或不可读：${id}`;
      return r;
    }
    const games: Array<CatalogGame> = CatalogSync.loadCachedGames(filesDir).games;
    const chk: CatalogPresetCheck = CatalogModel.validatePreset(id, text, CatalogModel.gameIds(games));
    if (!chk.ok) {
      r.error = `在线预置校验失败：${chk.error}`;
      return r;
    }
    return PresetCodec.parseJsonString('', text);
  }

  // ------------------------------------------------------------ 内部：缓存文件 IO

  private static readCachedIndex(root: string): CatalogIndex | null {
    const text: string | null = CatalogSync.readTextFile(root + SyncConst.SEP + SyncConst.INDEX_FILE);
    if (text === null) {
      return null;
    }
    const res: CatalogIndexResult = CatalogModel.parseIndex(text);
    if (!res.ok) {
      AppLog.warn(SyncConst.TAG, `缓存 index.json 校验失败：${res.error}`);
      return null;
    }
    return res.data;
  }

  private static readSyncMeta(root: string): CatalogSyncMeta | null {
    const text: string | null = CatalogSync.readTextFile(root + SyncConst.SEP + SyncConst.SYNC_META_FILE);
    if (text === null) {
      return null;
    }
    try {
      const obj: Object = JSON.parse(text) as Object;
      if (obj === null || typeof obj !== 'object' || Array.isArray(obj)) {
        return null;
      }
      const rec: Record<string, Object> = obj as Record<string, Object>;
      const m: CatalogSyncMeta = new CatalogSyncMeta();
      const etag: Object | undefined = rec['etag'];
      if (typeof etag === 'string') {
        m.etag = etag as string;
      }
      const source: Object | undefined = rec['source'];
      if (typeof source === 'string') {
        m.source = source as string;
      }
      const updatedAt: Object | undefined = rec['updatedAt'];
      if (typeof updatedAt === 'string') {
        m.updatedAt = updatedAt as string;
      }
      const hash: Object | undefined = rec['presetsHash'];
      if (typeof hash === 'string') {
        m.presetsHash = hash as string;
      }
      return m;
    } catch (e) {
      AppLog.warn(SyncConst.TAG, '缓存 sync_meta.json 解析失败（忽略 ETag）', e);
      return null;
    }
  }

  private static writeSyncMeta(root: string, source: string, etag: string, index: CatalogIndex): void {
    const m: CatalogSyncMeta = new CatalogSyncMeta();
    m.etag = etag;
    m.source = source;
    m.updatedAt = index.updatedAt;
    m.presetsHash = index.presetsHash;
    CatalogSync.writeTextFile(root + SyncConst.SEP + SyncConst.SYNC_META_FILE, JSON.stringify(m));
  }

  /**
   * 缓存是否完整且可读：index/games/presets index 存在且可解析，逐份预置载荷校验通过、数量对得上。
   * 任何一份损坏都判 false → 本次同步会重新拉取整份目录（404/离线时旧缓存仍照常在 UI 显示）。
   */
  private static cacheLooksComplete(root: string, idx: CatalogIndex): boolean {
    const indexText: string | null = CatalogSync.readTextFile(root + SyncConst.SEP + SyncConst.INDEX_FILE);
    if (indexText === null) {
      return false;
    }
    const gamesText: string | null = CatalogSync.readTextFile(root + SyncConst.SEP + SyncConst.GAMES_FILE);
    if (gamesText === null) {
      return false;
    }
    const gamesRes = CatalogModel.parseGames(gamesText);
    if (!gamesRes.ok) {
      return false;
    }
    const listed: Array<PresetMeta> = CatalogSync.listCachedAt(root);
    if (listed.length !== idx.presetsCount) {
      return false;
    }
    // listCachedAt 已逐份校验；再确认摘要自身可解析（避免 0 条摘要的坏清单被当成「完整」）
    const listText: string | null = CatalogSync.readTextFile(
      root + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + SyncConst.PRESETS_INDEX_FILE);
    if (listText === null) {
      return false;
    }
    const listRes: CatalogPresetIndexResult = CatalogModel.parsePresetIndex(listText);
    return listRes.ok && listRes.data.presets.length === idx.presetsCount;
  }

  /**
   * 写缓存：先写各预置文件，再 presets/index.json → games.json → index.json（最后写清单，失败时旧清单仍可读）。
   * 仅在所有内容都已校验通过后调用。
   */
  private static writeCache(root: string, indexText: string, gamesText: string, listText: string,
    summaries: Array<CatalogPresetSummary>, texts: Array<string>): boolean {
    const presetsDir: string = root + SyncConst.SEP + SyncConst.PRESETS_DIR;
    if (!CatalogSync.ensureDir(root) || !CatalogSync.ensureDir(presetsDir)) {
      return false;
    }
    for (let i = 0; i < summaries.length; i++) {
      const path: string = presetsDir + SyncConst.SEP + summaries[i].id + SyncConst.SUFFIX;
      if (!CatalogSync.writeTextFile(path, texts[i])) {
        return false;
      }
    }
    if (!CatalogSync.writeTextFile(
      presetsDir + SyncConst.SEP + SyncConst.PRESETS_INDEX_FILE, listText)) {
      return false;
    }
    if (!CatalogSync.writeTextFile(root + SyncConst.SEP + SyncConst.GAMES_FILE, gamesText)) {
      return false;
    }
    if (!CatalogSync.writeTextFile(root + SyncConst.SEP + SyncConst.INDEX_FILE, indexText)) {
      return false;
    }
    CatalogSync.pruneStale(presetsDir, summaries);
    return true;
  }

  /** 清掉上游已删除的旧预置文件（保留 index.json 与 .tmp 之外的 .json） */
  private static pruneStale(presetsDir: string, summaries: Array<CatalogPresetSummary>): void {
    try {
      const names: Array<string> = fs.listFileSync(presetsDir);
      const keep: Array<string> = [SyncConst.PRESETS_INDEX_FILE];
      for (let i = 0; i < summaries.length; i++) {
        keep.push(summaries[i].id + SyncConst.SUFFIX);
      }
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        if (!n.endsWith(SyncConst.SUFFIX) || keep.indexOf(n) >= 0) {
          continue;
        }
        try {
          fs.unlinkSync(presetsDir + SyncConst.SEP + n);
        } catch (e) {
          AppLog.warn(SyncConst.TAG, `清理旧预置文件失败（${n}）`, e);
        }
      }
    } catch (e) {
      AppLog.warn(SyncConst.TAG, '枚举缓存预置目录失败（跳过清理）', e);
    }
  }

  private static ensureDir(path: string): boolean {
    try {
      if (fs.accessSync(path)) {
        return true;
      }
      fs.mkdirSync(path, true);
      return true;
    } catch (e) {
      AppLog.error(SyncConst.TAG, '创建目录缓存目录失败', e);
      return false;
    }
  }

  private static fileExists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (e) {
      return false;
    }
  }

  /** 读 UTF-8 文本；文件不存在/读失败返回 null（不抛异常） */
  private static readTextFile(path: string): string | null {
    try {
      if (!fs.accessSync(path)) {
        return null;
      }
      return fs.readTextSync(path);
    } catch (e) {
      AppLog.warn(SyncConst.TAG, '读取缓存文件失败', e);
      return null;
    }
  }

  /** 先写 .tmp 再 rename 覆盖（避免写一半留下坏 JSON） */
  private static writeTextFile(path: string, text: string): boolean {
    const tmp: string = path + SyncConst.TMP_SUFFIX;
    let fd: number = -1;
    try {
      fd = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC).fd;
      fs.writeSync(fd, text);
      fs.closeSync(fd);
      fd = -1;
      fs.renameSync(tmp, path);
      return true;
    } catch (e) {
      AppLog.error(SyncConst.TAG, `写缓存文件失败（${path.length} 字符路径）`, e);
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (e2) {
          AppLog.warn(SyncConst.TAG, '关闭缓存临时文件失败', e2);
        }
      }
      try {
        if (fs.accessSync(tmp)) {
          fs.unlinkSync(tmp);
        }
      } catch (e3) {
        AppLog.warn(SyncConst.TAG, '清理缓存临时文件失败', e3);
      }
      return false;
    }
  }

  /** 日志里不打印 URL 查询串（自定义源可能带 token） */
  private static safeUrl(url: string): string {
    if (url === undefined || url === null) {
      return '';
    }
    const q: number = url.indexOf('?');
    return q >= 0 ? url.substring(0, q) + '?…' : url;
  }
}
