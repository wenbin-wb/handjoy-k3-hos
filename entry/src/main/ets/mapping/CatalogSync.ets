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
  /** 一次「检查在线配置更新」的总预算（含全部源 × 全部预置）；超时即中止，避免弱网下无界等待 */
  static readonly TOTAL_TIMEOUT_MS: number = 60000;
  static readonly MIN_TIMEOUT_MS: number = 1;
}

/**
 * 同步取消令牌（可选，由调用方持有）：用户点「取消」或页面销毁时调 cancel()。
 * cancel() 置 cancelled 并 destroy 当前在途 HTTP 请求，使 await 立即返回；sync 在下一个检查点
 * 看到 cancelled → 返回 cancelled=true 的结果，且不写缓存。
 */
export class CatalogSyncCancel {
  cancelled: boolean = false;
  private active: http.HttpRequest | null = null;

  cancel(): void {
    if (this.cancelled) {
      return;
    }
    this.cancelled = true;
    if (this.active !== null) {
      try {
        this.active.destroy();
      } catch (e) {
        AppLog.warn(SyncConst.TAG, '取消在线检查时释放请求失败', e);
      }
    }
  }

  /** 仅供 CatalogSync 内部登记/清除当前在途请求（跨类访问，故为 public） */
  attach(req: http.HttpRequest | null): void {
    this.active = req;
  }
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
  /** true = 用户取消（或页面销毁触发的取消）；调用方不应显示成「离线失败」 */
  cancelled: boolean = false;
}

/** `catalog_cache/sync_meta.json` 的形状（仅本机用） */
class CatalogSyncMeta {
  etag: string = '';
  source: string = '';
  updatedAt: string = '';
  presetsHash: string = '';
}

export class CatalogSync {
  /** 防重入：同一时刻只允许一个在线检查（页面已禁重复点击，这里再兜底） */
  private static syncRunning: boolean = false;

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
    readTimeout: number = SyncConst.READ_TIMEOUT_MS, etag: string = '',
    cancel: CatalogSyncCancel | null = null): Promise<HttpTextResult> {
    const out: HttpTextResult = new HttpTextResult();
    let req: http.HttpRequest | null = null;
    try {
      req = http.createHttp();
      if (cancel !== null) {
        cancel.attach(req);
      }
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
      if (cancel !== null && cancel.cancelled) {
        out.error = '已取消';
      } else {
        const err: BusinessError = e as BusinessError;
        out.error = `code=${err.code} ${err.message}`;
        AppLog.warn(SyncConst.TAG, `在线目录请求失败（${CatalogSync.safeUrl(url)}）：${out.error}`, e);
      }
    } finally {
      if (cancel !== null) {
        cancel.attach(null);
      }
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
   *
   * 第七轮：总预算 + 取消 + 防重入。
   * - budgetMs 默认 60s：每源每次请求的 connect/read 超时都不超过「剩余总预算」，
   *   检查点发现耗尽即中止（不再换源），message 说明超时；
   * - cancel 令牌由调用方持有：cancel() 会 destroy 在途 HTTP 请求，返回 cancelled=true；
   * - 同一时刻只允许一个 sync（页面已禁重复点击，这里再兜底防重入）。
   */
  static async sync(filesDir: string, customUrl: string = '', cancel: CatalogSyncCancel | null = null,
    budgetMs: number = SyncConst.TOTAL_TIMEOUT_MS): Promise<CatalogSyncResult> {
    if (CatalogSync.syncRunning) {
      const busy: CatalogSyncResult = new CatalogSyncResult();
      busy.message = '已有在线检查在进行中，请稍候';
      return busy;
    }
    CatalogSync.syncRunning = true;
    try {
      return await CatalogSync.syncInner(filesDir, customUrl, cancel, budgetMs);
    } finally {
      CatalogSync.syncRunning = false;
    }
  }

  /** 总预算的剩余毫秒；<=0 表示耗尽 */
  static remainingMs(deadline: number, now: number): number {
    const r: number = deadline - now;
    return r > 0 ? r : 0;
  }

  /** 单次请求超时不超过剩余总预算（剩余 >0 时至少 1ms） */
  static capTimeout(baseMs: number, remainingMs: number): number {
    if (remainingMs <= 0) {
      return 0;
    }
    const cap: number = remainingMs < baseMs ? remainingMs : baseMs;
    return cap < SyncConst.MIN_TIMEOUT_MS ? SyncConst.MIN_TIMEOUT_MS : cap;
  }

  /** 检查点：返回 'cancel' / 'timeout' 表示应中止；空串表示继续 */
  static stopReason(cancel: CatalogSyncCancel | null, deadline: number, now: number): string {
    if (cancel !== null && cancel.cancelled) {
      return 'cancel';
    }
    if (deadline > 0 && now >= deadline) {
      return 'timeout';
    }
    return '';
  }

  /** 取消/超时的终态结果（不写缓存） */
  private static stoppedResult(out: CatalogSyncResult, reason: string, budgetMs: number): CatalogSyncResult {
    out.ok = false;
    if (reason === 'cancel') {
      out.cancelled = true;
      out.message = '已取消在线检查';
      AppLog.info(SyncConst.TAG, '在线目录同步已取消');
    } else {
      out.message = `在线检查超时（超过 ${Math.max(1, Math.round(budgetMs / 1000))} 秒），已中止`;
      AppLog.warn(SyncConst.TAG, out.message);
    }
    return out;
  }

  /** 写 ETag 元数据；失败只告警（下次退化为无 ETag 的完整比对，不影响本次同步结果） */
  private static writeSyncMetaOrWarn(root: string, source: string, etag: string, index: CatalogIndex): void {
    if (!CatalogSync.writeSyncMeta(root, source, etag, index)) {
      AppLog.warn(SyncConst.TAG, '写入同步元数据 sync_meta.json 失败（下次检查将重新比对完整清单）');
    }
  }

  private static async syncInner(filesDir: string, customUrl: string, cancel: CatalogSyncCancel | null,
    budgetMs: number): Promise<CatalogSyncResult> {
    const out: CatalogSyncResult = new CatalogSyncResult();
    if (filesDir === undefined || filesDir === null || filesDir.trim().length === 0) {
      out.message = '没有可用的缓存目录';
      return out;
    }
    const budget: number = budgetMs > 0 ? budgetMs : SyncConst.TOTAL_TIMEOUT_MS;
    const deadline: number = Date.now() + budget;
    const root: string = CatalogSync.cachedDir(filesDir);
    const sources: Array<string> = CatalogSync.sources(customUrl);
    const meta: CatalogSyncMeta | null = CatalogSync.readSyncMeta(root);
    const cachedIdx: CatalogIndex | null = CatalogSync.readCachedIndex(root);
    let lastError: string = '';

    for (let s = 0; s < sources.length; s++) {
      // 换源前先看总预算/取消：预算耗尽或用户取消后不应再尝试下一个源
      let stop: string = CatalogSync.stopReason(cancel, deadline, Date.now());
      if (stop.length > 0) {
        return CatalogSync.stoppedResult(out, stop, budget);
      }
      const base: string = sources[s];
      const etag: string = meta !== null && meta.source === base ? meta.etag : '';
      let remain: number = CatalogSync.remainingMs(deadline, Date.now());
      let idxResp: HttpTextResult = await CatalogSync.fetchText(base + SyncConst.SEP + SyncConst.INDEX_FILE,
        CatalogSync.capTimeout(SyncConst.CONNECT_TIMEOUT_MS, remain),
        CatalogSync.capTimeout(SyncConst.READ_TIMEOUT_MS, remain), etag, cancel);
      stop = CatalogSync.stopReason(cancel, deadline, Date.now());
      if (stop.length > 0) {
        return CatalogSync.stoppedResult(out, stop, budget);
      }
      if (idxResp.status === SyncConst.HTTP_NOT_MODIFIED) {
        if (cachedIdx !== null && CatalogSync.cacheLooksComplete(root, cachedIdx)) {
          CatalogSync.writeSyncMetaOrWarn(root, base, idxResp.etag, cachedIdx);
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
        remain = CatalogSync.remainingMs(deadline, Date.now());
        idxResp = await CatalogSync.fetchText(base + SyncConst.SEP + SyncConst.INDEX_FILE,
          CatalogSync.capTimeout(SyncConst.CONNECT_TIMEOUT_MS, remain),
          CatalogSync.capTimeout(SyncConst.READ_TIMEOUT_MS, remain), '', cancel);
        stop = CatalogSync.stopReason(cancel, deadline, Date.now());
        if (stop.length > 0) {
          return CatalogSync.stoppedResult(out, stop, budget);
        }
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
        CatalogSync.writeSyncMetaOrWarn(root, base, idxResp.etag, remoteIndex);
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
      remain = CatalogSync.remainingMs(deadline, Date.now());
      const gamesResp: HttpTextResult = await CatalogSync.fetchText(base + SyncConst.SEP + SyncConst.GAMES_FILE,
        CatalogSync.capTimeout(SyncConst.CONNECT_TIMEOUT_MS, remain),
        CatalogSync.capTimeout(SyncConst.READ_TIMEOUT_MS, remain), '', cancel);
      stop = CatalogSync.stopReason(cancel, deadline, Date.now());
      if (stop.length > 0) {
        return CatalogSync.stoppedResult(out, stop, budget);
      }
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
      remain = CatalogSync.remainingMs(deadline, Date.now());
      const listResp: HttpTextResult = await CatalogSync.fetchText(
        base + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + SyncConst.PRESETS_INDEX_FILE,
        CatalogSync.capTimeout(SyncConst.CONNECT_TIMEOUT_MS, remain),
        CatalogSync.capTimeout(SyncConst.READ_TIMEOUT_MS, remain), '', cancel);
      stop = CatalogSync.stopReason(cancel, deadline, Date.now());
      if (stop.length > 0) {
        return CatalogSync.stoppedResult(out, stop, budget);
      }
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
        stop = CatalogSync.stopReason(cancel, deadline, Date.now());
        if (stop.length > 0) {
          return CatalogSync.stoppedResult(out, stop, budget);
        }
        const summary: CatalogPresetSummary = presetIndex.presets[i];
        if (!CatalogModel.isSafePresetId(summary.id)) {
          lastError = `预置 id 非法：${summary.id}`;
          failed = true;
          break;
        }
        remain = CatalogSync.remainingMs(deadline, Date.now());
        const pResp: HttpTextResult = await CatalogSync.fetchText(
          base + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + summary.id + SyncConst.SUFFIX,
          CatalogSync.capTimeout(SyncConst.CONNECT_TIMEOUT_MS, remain),
          CatalogSync.capTimeout(SyncConst.READ_TIMEOUT_MS, remain), '', cancel);
        stop = CatalogSync.stopReason(cancel, deadline, Date.now());
        if (stop.length > 0) {
          return CatalogSync.stoppedResult(out, stop, budget);
        }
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
      CatalogSync.writeSyncMetaOrWarn(root, base, idxResp.etag, remoteIndex);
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
    return CatalogSync.parseCachedGamesText(
      CatalogSync.readTextFile(root + SyncConst.SEP + SyncConst.GAMES_FILE));
  }

  /** 缓存 games.json 文本 → CatalogGames（同步/异步读盘共用；纯校验，不碰文件系统） */
  private static parseCachedGamesText(text: string | null): CatalogGames {
    const empty: CatalogGames = new CatalogGames();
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

  /** 异步版：读取缓存 games.json（UI 页用，避免在 UI 线程同步读盘） */
  static async loadCachedGamesAsync(filesDir: string): Promise<CatalogGames> {
    if (filesDir === undefined || filesDir === null || filesDir.length === 0) {
      return new CatalogGames();
    }
    const root: string = CatalogSync.cachedDir(filesDir);
    const text: string | null = await CatalogSync.readTextFileAsync(root + SyncConst.SEP + SyncConst.GAMES_FILE);
    return CatalogSync.parseCachedGamesText(text);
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
      const meta: PresetMeta | null = CatalogSync.cachedPresetMeta(s, games, gameIds, text);
      if (meta !== null) {
        out.push(meta);
      }
    }
    return out;
  }

  /**
   * 一份缓存预置载荷 → PresetMeta（校验失败/摘要不一致返回 null；同步/异步读盘共用）。
   * 列表阶段也校验载荷（缓存可能被外部损坏）：不合格的条目不展示，同名内置预置照常顶上。
   */
  private static cachedPresetMeta(s: CatalogPresetSummary, games: Array<CatalogGame>,
    gameIds: Array<string>, text: string): PresetMeta | null {
    const chk: CatalogPresetCheck = CatalogModel.validatePreset(s.id, text, gameIds);
    if (!chk.ok) {
      AppLog.warn(SyncConst.TAG, `缓存预置 ${s.id} 校验失败，跳过（改用内置库同名预置）：${chk.error}`);
      return null;
    }
    if (chk.title !== s.title || chk.ratio !== s.ratio || chk.device !== s.device ||
      chk.keyCount !== s.keyCount || chk.gameId !== s.gameId) {
      AppLog.warn(SyncConst.TAG, `缓存预置 ${s.id} 与 presets/index.json 摘要不一致，跳过`);
      return null;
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
    return meta;
  }

  /** 异步版：列出缓存里的在线预置摘要（UI 页用，避免在 UI 线程同步读盘/逐份校验） */
  static async listCachedPresetsAsync(filesDir: string): Promise<Array<PresetMeta>> {
    const out: Array<PresetMeta> = [];
    if (filesDir === undefined || filesDir === null || filesDir.length === 0) {
      return out;
    }
    const root: string = CatalogSync.cachedDir(filesDir);
    const listText: string | null = await CatalogSync.readTextFileAsync(
      root + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + SyncConst.PRESETS_INDEX_FILE);
    if (listText === null) {
      return out;
    }
    const listRes: CatalogPresetIndexResult = CatalogModel.parsePresetIndex(listText);
    if (!listRes.ok) {
      AppLog.warn(SyncConst.TAG, `缓存 presets/index.json 校验失败，回退内置库：${listRes.error}`);
      return out;
    }
    const gamesText: string | null = await CatalogSync.readTextFileAsync(
      root + SyncConst.SEP + SyncConst.GAMES_FILE);
    const games: Array<CatalogGame> = CatalogSync.parseCachedGamesText(gamesText).games;
    const gameIds: Array<string> = CatalogModel.gameIds(games);
    for (let i = 0; i < listRes.data.presets.length; i++) {
      const s: CatalogPresetSummary = listRes.data.presets[i];
      if (!CatalogModel.isSafePresetId(s.id)) {
        continue;
      }
      const text: string | null = await CatalogSync.readTextFileAsync(
        root + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + s.id + SyncConst.SUFFIX);
      if (text === null) {
        continue;
      }
      const meta: PresetMeta | null = CatalogSync.cachedPresetMeta(s, games, gameIds, text);
      if (meta !== null) {
        out.push(meta);
      }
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
    const text: string | null = await CatalogSync.readTextFileAsync(
      root + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + id + SyncConst.SUFFIX);
    if (text === null) {
      r.error = `在线预置不存在或不可读：${id}`;
      return r;
    }
    const games: Array<CatalogGame> = (await CatalogSync.loadCachedGamesAsync(filesDir)).games;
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

  private static writeSyncMeta(root: string, source: string, etag: string, index: CatalogIndex): boolean {
    const m: CatalogSyncMeta = new CatalogSyncMeta();
    m.etag = etag;
    m.source = source;
    m.updatedAt = index.updatedAt;
    m.presetsHash = index.presetsHash;
    return CatalogSync.writeTextFile(root + SyncConst.SEP + SyncConst.SYNC_META_FILE, JSON.stringify(m));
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

  /** 异步读文本（UI 页用）：不存在/失败返回 null（不抛异常） */
  private static async readTextFileAsync(path: string): Promise<string | null> {
    try {
      const exists: boolean = await fs.access(path);
      if (!exists) {
        return null;
      }
      return await fs.readText(path);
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
