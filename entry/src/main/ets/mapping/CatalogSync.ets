/**
 * #84 在线目录同步（GitHub 静态 catalog/）+ 本地缓存 + 离线兜底。
 *
 * 数据流：多重镜像按顺序拉取 `<base>/index.json` → 校验 → `games.json` + `presets/index.json`
 *        → 逐份预置载荷校验 → 全部通过后才原子写入 `<filesDir>/catalog_cache/`。
 * 约束：
 * - 显式超时：连接 5s / 读取 8s；单源失败/超时立即换下一源（不做无界重试）。
 * - ETag：带 `If-None-Match`，304 直接算「已是最新」；没有 ETag 时按 updatedAt + 哈希比对。
 * - 任何一步校验失败都不写缓存，不覆盖已有可用配置；离线/缓存损坏 → 调用方继续用 rawfile 内置库。
 * - 不阻塞 UI（第四轮 #135）：全部磁盘 IO 改用 `@kit.CoreFileKit` 的异步 API（`fs.access/readText/open/
 *   write/close/rename/mkdir/rmdir/listFile`），不再有任何 `*Sync` 调用；逐份预置校验循环里的每次
 *   `await` 都会让出事件循环，避免长时间占用 UI 线程。也不在后台偷偷联网。
 * - 写缓存原子化（第四轮 #127）：先把全部产物写进 `<filesDir>/catalog_cache.staging/`，全部成功后
 *   把旧 `catalog_cache/` 整体改名为 `.bak`、再把 `.staging` 改名为正式目录（目录级 rename 在同一
 *   文件系统上是原子操作），最后尽力删除 `.bak`；任何一步写 staging 失败都整目录丢弃，旧缓存保持
 *   原样不动——不会出现「新旧文件混在一起」的中间态。`clearCache()` 同时清掉 staging/backup 残留。
 * - 自定义源安全加固（第四轮 #137）：仅接受 `https://`；拒绝 URL 带 userinfo（`user:pass@`）；
 *   拒绝环回/私网主机（127.x / 10.x / 172.16-31.x / 192.168.x / 169.254.x / localhost / ::1 / fe80::…）。
 *   日志里的 URL 只保留 origin（协议+主机[:端口]），不含路径/查询串；`sync_meta.json` 持久化的
 *   `source` 字段同样只存 origin（不再落完整 URL），ETag 匹配也按 origin 比对——同一主机换路径时
 *   只是拿不到 304 而走一次完整比对（安全），不会错误复用其它资源的校验值。
 * - 响应体上限（第四轮 #137）：`fetchText` 对 200 响应的正文长度设硬上限（默认 2MB），超限直接按
 *   失败处理且不进入解析/写缓存流程。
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
  static readonly STAGING_SUFFIX: string = '.staging';
  static readonly BACKUP_SUFFIX: string = '.bak';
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
  /** #137B：单次文本响应（index/games/presets 清单/单份预置）正文长度上限，超限直接判失败不解析不落盘 */
  static readonly MAX_RESPONSE_CHARS: number = 2 * 1024 * 1024;
  static readonly TAG: string = 'biz';
  /** #137A：仅接受 https；http/ftp 等一律拒绝（按未配置处理，回退内置源） */
  static readonly URL_PATTERN: RegExp = /^https:\/\/[^\s]+$/i;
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
   * #137B：200 响应正文超过 `MAX_RESPONSE_CHARS` 时判失败（不解析、调用方也不会写缓存），
   * 避免被劫持/恶意配置源的超大响应占满内存。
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
        if (out.text.length > SyncConst.MAX_RESPONSE_CHARS) {
          out.ok = false;
          out.error = `响应体过大（${out.text.length} 字符，上限 ${SyncConst.MAX_RESPONSE_CHARS}）`;
          AppLog.warn(SyncConst.TAG, `在线目录响应超限（${CatalogSync.safeUrl(url)}）：${out.error}`);
          out.text = '';
        } else {
          out.ok = true;
        }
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

  // ------------------------------------------------------------ 源列表 / URL 安全校验（#137A）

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

  /**
   * 规范化自定义源 URL：去首尾空白/末尾斜杠；非法（非 https / 带 userinfo / 环回或私网主机）
   * 返回空串（按未配置处理，调用方回退到内置源）。
   * 签名与既有调用方（PresetPage 等）保持一致，仅收紧内部校验规则（#137A）。
   */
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
    if (!CatalogSync.isSafeHttpsUrl(s)) {
      return '';
    }
    return s;
  }

  /** 用户输入是否像一条合法且安全的配置源 URL（保存前校验用） */
  static isValidSourceUrl(url: string): boolean {
    if (url === undefined || url === null) {
      return false;
    }
    const s: string = url.trim();
    return SyncConst.URL_PATTERN.test(s) && CatalogSync.isSafeHttpsUrl(s);
  }

  /** 解析 `https://` URL 的 authority 段（scheme 之后、首个 `/`/`?`/`#` 之前） */
  private static authorityOf(httpsUrl: string): string {
    let rest: string = httpsUrl.substring('https://'.length);
    for (let i = 0; i < rest.length; i++) {
      const ch: string = rest.charAt(i);
      if (ch === '/' || ch === '?' || ch === '#') {
        rest = rest.substring(0, i);
        break;
      }
    }
    return rest;
  }

  /** authority 段去掉端口后的主机名（兼容 `[::1]:443` 形式的 IPv6 字面量） */
  private static hostOf(authority: string): string {
    if (authority.length === 0) {
      return '';
    }
    if (authority.charAt(0) === '[') {
      const end: number = authority.indexOf(']');
      return end >= 0 ? authority.substring(1, end) : authority;
    }
    const colon: number = authority.lastIndexOf(':');
    return colon >= 0 ? authority.substring(0, colon) : authority;
  }

  /**
   * #137A / #151（新审计）：`https://` URL 是否安全可用作配置源——
   * authority 不含 userinfo（`user:pass@`），主机规范化后不是环回/私网/链路本地地址。
   *
   * #151 修复：原实现只对 host 做字符串前缀黑名单，未规范化就比对，可被等价编码绕过
   * （`[::ffff:127.0.0.1]`、`2130706433`、`0x7f000001`、`127%2E0%2E0%2E1`、`localhost.` 等
   * 均被误判为合法）。现在先把 hostOf() 取出的主机做 decodeURIComponent 解码 + 转小写 +
   * 去尾点，再交给 isLoopbackOrPrivateHost 判定；该函数内部再识别纯数字/0x 主机、
   * IPv4-映射 IPv6（`::ffff:a.b.c.d` 与十六进制形式 `::ffff:7f00:1`）、IPv6 ULA
   * （`fc00::/7`）与链路本地（`fe80::/10`，按数值位判断而非字符串前缀，覆盖 fe80~febf 全段）。
   * decodeURIComponent 解码失败（畸形 %XX 序列）按不安全处理（拒绝），不做二次猜测。
   */
  private static isSafeHttpsUrl(httpsUrl: string): boolean {
    const authority: string = CatalogSync.authorityOf(httpsUrl);
    if (authority.length === 0 || authority.indexOf('@') >= 0) {
      return false;
    }
    const decoded: string | null = CatalogSync.tryDecodeHost(CatalogSync.hostOf(authority));
    if (decoded === null) {
      return false;
    }
    let host: string = decoded.toLowerCase();
    while (host.length > 0 && host.charAt(host.length - 1) === '.') {
      host = host.substring(0, host.length - 1);
    }
    return host.length > 0 && !CatalogSync.isLoopbackOrPrivateHost(host);
  }

  /** decodeURIComponent 的安全包装：解码失败（非法 %XX 序列）返回 null，调用方按不安全处理 */
  private static tryDecodeHost(raw: string): string | null {
    try {
      return decodeURIComponent(raw);
    } catch (e) {
      return null;
    }
  }

  /**
   * 若 host 是 IPv4-映射 IPv6（`::ffff:a.b.c.d` 点分十进制，或 `::ffff:7f00:1` 两组十六进制），
   * 返回内嵌的点分十进制 IPv4；不是该形态则返回空串。host 需已转小写。
   */
  private static embeddedIpv4OfMapped(host: string): string {
    const prefix: string = '::ffff:';
    if (host.indexOf(prefix) !== 0) {
      return '';
    }
    const tail: string = host.substring(prefix.length);
    if (/^\d{1,3}(\.\d{1,3}){3}$/.test(tail)) {
      return tail;
    }
    const parts: Array<string> = tail.split(':');
    if (parts.length === 2 && /^[0-9a-f]{1,4}$/.test(parts[0]) && /^[0-9a-f]{1,4}$/.test(parts[1])) {
      const hi: number = parseInt(parts[0], 16);
      const lo: number = parseInt(parts[1], 16);
      if (!isNaN(hi) && !isNaN(lo)) {
        const b0: number = (hi >> 8) & 0xff;
        const b1: number = hi & 0xff;
        const b2: number = (lo >> 8) & 0xff;
        const b3: number = lo & 0xff;
        return `${b0}.${b1}.${b2}.${b3}`;
      }
    }
    return '';
  }

  /** 单个 IPv6 十六进制组 → 0..65535；非法返回 -1 */
  private static ipv6GroupValue(g: string): number {
    if (!/^[0-9a-f]{1,4}$/.test(g)) {
      return -1;
    }
    const v: number = parseInt(g, 16);
    return isNaN(v) ? -1 : v;
  }

  /**
   * #151（复核 B1）：把 IPv6 字面量展开成 8 个 16 位组。支持 `::` 压缩与末尾内嵌 IPv4
   * （`::ffff:127.0.0.1`）。非法、带 zone id（`%`）或形式不规范返回 null。
   * 非法字面量按「不安全」处理（拒绝），避免漏网。host 需已小写。
   */
  private static parseIpv6Groups(host: string): Array<number> | null {
    if (host.indexOf(':') < 0 || host.indexOf('%') >= 0) {
      return null;
    }
    let s: string = host;
    const lastColon: number = s.lastIndexOf(':');
    if (lastColon >= 0) {
      const tail: string = s.substring(lastColon + 1);
      if (tail.indexOf('.') >= 0) {
        const v4: number | null = CatalogSync.parseIpv4NumberHost(tail);
        if (v4 === null) {
          return null;
        }
        const hi: number = Math.floor(v4 / 65536);
        const lo: number = v4 % 65536;
        s = s.substring(0, lastColon + 1) + hi.toString(16) + ':' + lo.toString(16);
      }
    }
    const dbl: number = s.indexOf('::');
    if (dbl >= 0 && s.indexOf('::', dbl + 2) >= 0) {
      return null;
    }
    const head: Array<string> = dbl >= 0
      ? (dbl > 0 ? s.substring(0, dbl).split(':') : [])
      : s.split(':');
    const tail: Array<string> = dbl >= 0
      ? (dbl + 2 < s.length ? s.substring(dbl + 2).split(':') : [])
      : [];
    if (dbl >= 0 ? (head.length + tail.length >= 8) : (head.length !== 8)) {
      return null;
    }
    const groups: Array<number> = [];
    for (let i = 0; i < head.length; i++) {
      const v: number = CatalogSync.ipv6GroupValue(head[i]);
      if (v < 0) {
        return null;
      }
      groups.push(v);
    }
    const missing: number = 8 - head.length - tail.length;
    for (let i = 0; i < missing; i++) {
      groups.push(0);
    }
    for (let i = 0; i < tail.length; i++) {
      const v: number = CatalogSync.ipv6GroupValue(tail[i]);
      if (v < 0) {
        return null;
      }
      groups.push(v);
    }
    return groups.length === 8 ? groups : null;
  }

  /**
   * #151（复核 B1）：按 WHATWG 的 "ends in a number" 规则解析 IPv4 数值主机
   * （支持十进制、`0x` 十六进制、前导 0 八进制；1~4 段，末段可填满剩余字节：
   * `2130706433`、`0x7f000001`、`0x7f.0.0.1`、`0177.0.0.1`、`127.1`）。
   * 返回 0..0xFFFFFFFF 的数值；不是合法 IPv4 数值形式返回 null。
   */
  private static parseIpv4NumberHost(host: string): number | null {
    const parts: Array<string> = host.split('.');
    if (parts.length < 1 || parts.length > 4) {
      return null;
    }
    const nums: Array<number> = [];
    for (let i = 0; i < parts.length; i++) {
      const p: string = parts[i];
      if (p.length === 0) {
        return null;
      }
      let v: number;
      if (p.length >= 2 && p.charAt(0) === '0' && (p.charAt(1) === 'x' || p.charAt(1) === 'X')) {
        const digits: string = p.substring(2);
        if (digits.length === 0 || !/^[0-9a-f]+$/.test(digits)) {
          return null;
        }
        v = parseInt(digits, 16);
      } else if (p.length >= 2 && p.charAt(0) === '0') {
        if (!/^[0-7]+$/.test(p)) {
          return null;
        }
        v = parseInt(p, 8);
      } else if (/^[0-9]+$/.test(p)) {
        v = parseInt(p, 10);
      } else {
        return null;
      }
      if (isNaN(v) || v < 0) {
        return null;
      }
      nums.push(v);
    }
    let ip: number = 0;
    for (let i = 0; i < nums.length; i++) {
      if (i < nums.length - 1) {
        if (nums[i] > 255) {
          return null;
        }
        ip += nums[i] * Math.pow(256, 3 - i);
      } else {
        const max: number = Math.pow(256, 5 - nums.length) - 1;
        if (nums[i] > max) {
          return null;
        }
        ip += nums[i];
      }
    }
    return ip;
  }

  /** #151：按字节判断 IPv4 数值是否属于环回/私网/链路本地/CGNAT/0 网段 */
  private static isPrivateIpv4Number(ip: number): boolean {
    if (isNaN(ip) || ip < 0 || ip > 0xffffffff) {
      return true;
    }
    const a: number = Math.floor(ip / 16777216) % 256;
    const b: number = Math.floor(ip / 65536) % 256;
    if (a === 0 || a === 10 || a === 127) {
      return true;
    }
    if (a === 172 && b >= 16 && b <= 31) {
      return true;
    }
    if (a === 192 && b === 168) {
      return true;
    }
    if (a === 169 && b === 254) {
      return true;
    }
    if (a === 100 && b >= 64 && b <= 127) {
      return true;
    }
    return false;
  }

  /** 环回 / IPv4 私网 / 链路本地 / IPv6 等价地址判定（host 已规范化：解码 + 转小写 + 去尾点） */
  private static isLoopbackOrPrivateHost(host: string): boolean {
    if (host === 'localhost' || host === '0.0.0.0' || host === '::1' || host === '::') {
      return true;
    }
    // #151：纯数字（十进制 IP 记号，如 2130706433）/ 0x 前缀十六进制主机一律直接拒
    if (/^[0-9]+$/.test(host) || /^0x[0-9a-f]+$/.test(host)) {
      return true;
    }
    // #151：IPv4-映射 IPv6（::ffff:a.b.c.d / ::ffff:7f00:1）→ 还原内嵌 IPv4 后递归判定
    const mapped: string = CatalogSync.embeddedIpv4OfMapped(host);
    if (mapped.length > 0) {
      return CatalogSync.isLoopbackOrPrivateHost(mapped);
    }
    if (host.indexOf(':') >= 0) {
      // #151（复核 B1）：补齐非规范 IPv6 写法（0:0:0:0:0:0:0:1 等）——必须先把字面量展开成 8 组再判。
      const groups: Array<number> | null = CatalogSync.parseIpv6Groups(host);
      if (groups === null) {
        return true; // 无法解析的 IPv6 字面量按不安全拒绝
      }
      let zeroPrefix: boolean = true;
      for (let i = 0; i < 7; i++) {
        if (groups[i] !== 0) {
          zeroPrefix = false;
        }
      }
      if (zeroPrefix && (groups[7] === 0 || groups[7] === 1)) {
        return true; // :: 与 ::1 的任意等价写法
      }
      const firstFiveZero: boolean = groups[0] === 0 && groups[1] === 0 && groups[2] === 0 &&
        groups[3] === 0 && groups[4] === 0;
      if (firstFiveZero && (groups[5] === 0xffff || groups[5] === 0)) {
        // ::ffff:a.b.c.d（任意写法）或 IPv4-compatible ::a.b.c.d
        const v4num: number = groups[6] * 65536 + groups[7];
        return CatalogSync.isPrivateIpv4Number(v4num);
      }
      // IPv6 链路本地（fe80::/10）/ ULA（fc00::/7）按首个 16 位组掩码判断
      if ((groups[0] & 0xffc0) === 0xfe80 || (groups[0] & 0xfe00) === 0xfc00) {
        return true;
      }
      return false;
    }
    // #151（复核 B1）：WHATWG “ends in a number” —— 末段为数字/0x 的主机按 IPv4 数值形式解析后再判，
    // 覆盖 `0x7f.0.0.1`、`0177.0.0.1`、`127.1`、`2130706433` 等非常规写法。
    const lastDot: number = host.lastIndexOf('.');
    const lastLabel: string = lastDot >= 0 ? host.substring(lastDot + 1) : host;
    if (/^(0x[0-9a-f]+|[0-9]+)$/.test(lastLabel)) {
      const ipNum: number | null = CatalogSync.parseIpv4NumberHost(host);
      if (ipNum === null) {
        return true;
      }
      return CatalogSync.isPrivateIpv4Number(ipNum);
    }
    if (host.indexOf('127.') === 0 || host.indexOf('10.') === 0 || host.indexOf('192.168.') === 0 ||
      host.indexOf('169.254.') === 0) {
      return true;
    }
    if (host.indexOf('172.') === 0) {
      const parts: Array<string> = host.split('.');
      if (parts.length >= 2) {
        const second: number = parseInt(parts[1], 10);
        if (!isNaN(second) && second >= 16 && second <= 31) {
          return true;
        }
      }
    }
    return false;
  }

  /** 日志/诊断展示用：只保留 origin（协议+主机[:端口]），不含路径与查询串，避免路径里的 token 外泄 */
  private static safeUrl(url: string): string {
    if (url === undefined || url === null) {
      return '';
    }
    if (!/^https?:\/\//i.test(url)) {
      return '';
    }
    const schemeEnd: number = url.indexOf('://') + 3;
    const scheme: string = url.substring(0, schemeEnd);
    // 不假定 https:// 前缀（兼容日志场景下可能出现的历史 http:// 残留），手动截到 authority 段
    let rest: string = url.substring(schemeEnd);
    for (let i = 0; i < rest.length; i++) {
      const ch: string = rest.charAt(i);
      if (ch === '/' || ch === '?' || ch === '#') {
        rest = rest.substring(0, i);
        break;
      }
    }
    const at: number = rest.lastIndexOf('@');
    const originHost: string = at >= 0 ? rest.substring(at + 1) : rest;
    return scheme + originHost;
  }

  /** `sync_meta.json` 持久化 / ETag 匹配用的键：只保留 origin（协议+主机[:端口]），不含路径/查询串/userinfo */
  private static sourceKeyForMeta(url: string): string {
    return CatalogSync.safeUrl(url);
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
   *
   * 第四轮 #135：内部缓存读取/写入全部改为异步 IO（不阻塞 UI 线程）；返回结构与既有调用方
   * （PresetPage 等）保持完全一致，不是破坏性变更。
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
  private static async writeSyncMetaOrWarn(root: string, source: string, etag: string,
    index: CatalogIndex): Promise<void> {
    if (!(await CatalogSync.writeSyncMetaAsync(root, source, etag, index))) {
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
    const meta: CatalogSyncMeta | null = await CatalogSync.readSyncMetaAsync(root);
    const cachedIdx: CatalogIndex | null = await CatalogSync.readCachedIndexAsync(root);
    let lastError: string = '';

    for (let s = 0; s < sources.length; s++) {
      // 换源前先看总预算/取消：预算耗尽或用户取消后不应再尝试下一个源
      let stop: string = CatalogSync.stopReason(cancel, deadline, Date.now());
      if (stop.length > 0) {
        return CatalogSync.stoppedResult(out, stop, budget);
      }
      const base: string = sources[s];
      const baseKey: string = CatalogSync.sourceKeyForMeta(base);
      const etag: string = meta !== null && meta.source === baseKey ? meta.etag : '';
      let remain: number = CatalogSync.remainingMs(deadline, Date.now());
      let idxResp: HttpTextResult = await CatalogSync.fetchText(base + SyncConst.SEP + SyncConst.INDEX_FILE,
        CatalogSync.capTimeout(SyncConst.CONNECT_TIMEOUT_MS, remain),
        CatalogSync.capTimeout(SyncConst.READ_TIMEOUT_MS, remain), etag, cancel);
      stop = CatalogSync.stopReason(cancel, deadline, Date.now());
      if (stop.length > 0) {
        return CatalogSync.stoppedResult(out, stop, budget);
      }
      if (idxResp.status === SyncConst.HTTP_NOT_MODIFIED) {
        if (cachedIdx !== null && await CatalogSync.cacheLooksCompleteAsync(root, cachedIdx)) {
          await CatalogSync.writeSyncMetaOrWarn(root, base, idxResp.etag, cachedIdx);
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
        cachedIdx.gamesHash === remoteIndex.gamesHash && await CatalogSync.cacheLooksCompleteAsync(root, cachedIdx)) {
        await CatalogSync.writeSyncMetaOrWarn(root, base, idxResp.etag, remoteIndex);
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

      // 3) 逐份预置：必须全部校验通过才写缓存（每次 await 都会让出事件循环，不会连续占用 UI 线程）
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
        const chk: CatalogPresetCheck = CatalogModel.validatePreset(summary.id, pResp.text, gameIds, games.games);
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

      // 4) 全部通过 → 原子写缓存（先写 staging 整目录，再整体 swap；校验已在写之前完成）
      if (!(await CatalogSync.writeCacheAsync(filesDir, idxResp.text, gamesResp.text, listResp.text,
        presetIndex.presets, texts))) {
        lastError = '写入本地缓存失败';
        AppLog.error(SyncConst.TAG, lastError);
        break;
      }
      await CatalogSync.writeSyncMetaOrWarn(root, base, idxResp.etag, remoteIndex);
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

  // ------------------------------------------------------------ 缓存读取（异步 fs，#135）

  /** `<filesDir>/catalog_cache` */
  static cachedDir(filesDir: string): string {
    return filesDir + SyncConst.SEP + SyncConst.DIR_NAME;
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

  /** 缓存 games.json 文本 → CatalogGames（纯校验，不碰文件系统） */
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

  /**
   * 一份缓存预置载荷 → PresetMeta（校验失败/摘要不一致返回 null）。
   * 列表阶段也校验载荷（缓存可能被外部损坏）：不合格的条目不展示，同名内置预置照常顶上。
   */
  private static cachedPresetMeta(s: CatalogPresetSummary, games: Array<CatalogGame>,
    gameIds: Array<string>, text: string): PresetMeta | null {
    const chk: CatalogPresetCheck = CatalogModel.validatePreset(s.id, text, gameIds, games);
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

  /** 列出某个 catalog_cache 根目录下的在线预置摘要（逐份异步校验载荷；不合格的跳过） */
  private static async listCachedAtAsync(root: string): Promise<Array<PresetMeta>> {
    const out: Array<PresetMeta> = [];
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

  /** 异步版：列出缓存里的在线预置摘要（UI 页用，避免在 UI 线程同步读盘/逐份校验） */
  static async listCachedPresetsAsync(filesDir: string): Promise<Array<PresetMeta>> {
    if (filesDir === undefined || filesDir === null || filesDir.length === 0) {
      return [];
    }
    return CatalogSync.listCachedAtAsync(CatalogSync.cachedDir(filesDir));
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
    const chk: CatalogPresetCheck = CatalogModel.validatePreset(id, text, CatalogModel.gameIds(games), games);
    if (!chk.ok) {
      r.error = `在线预置校验失败：${chk.error}`;
      return r;
    }
    return PresetCodec.parseJsonString('', text);
  }

  // ------------------------------------------------------------ 内部：缓存文件 IO（全异步，#135）

  private static async readCachedIndexAsync(root: string): Promise<CatalogIndex | null> {
    const text: string | null = await CatalogSync.readTextFileAsync(root + SyncConst.SEP + SyncConst.INDEX_FILE);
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

  private static async readSyncMetaAsync(root: string): Promise<CatalogSyncMeta | null> {
    const text: string | null = await CatalogSync.readTextFileAsync(root + SyncConst.SEP + SyncConst.SYNC_META_FILE);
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

  /** 写 ETag 元数据；`source` 持久化前只保留 origin（#137A：不含路径/查询串/userinfo） */
  private static async writeSyncMetaAsync(root: string, source: string, etag: string,
    index: CatalogIndex): Promise<boolean> {
    const m: CatalogSyncMeta = new CatalogSyncMeta();
    m.etag = etag;
    m.source = CatalogSync.sourceKeyForMeta(source);
    m.updatedAt = index.updatedAt;
    m.presetsHash = index.presetsHash;
    return CatalogSync.writeTextFileAsync(root + SyncConst.SEP + SyncConst.SYNC_META_FILE, JSON.stringify(m));
  }

  /**
   * 缓存是否完整且可读：index/games/presets index 存在且可解析，逐份预置载荷校验通过、数量对得上。
   * 任何一份损坏都判 false → 本次同步会重新拉取整份目录（404/离线时旧缓存仍照常在 UI 显示）。
   */
  private static async cacheLooksCompleteAsync(root: string, idx: CatalogIndex): Promise<boolean> {
    const indexText: string | null = await CatalogSync.readTextFileAsync(root + SyncConst.SEP + SyncConst.INDEX_FILE);
    if (indexText === null) {
      return false;
    }
    const gamesText: string | null = await CatalogSync.readTextFileAsync(root + SyncConst.SEP + SyncConst.GAMES_FILE);
    if (gamesText === null) {
      return false;
    }
    const gamesRes = CatalogModel.parseGames(gamesText);
    if (!gamesRes.ok) {
      return false;
    }
    const listed: Array<PresetMeta> = await CatalogSync.listCachedAtAsync(root);
    if (listed.length !== idx.presetsCount) {
      return false;
    }
    // listCachedAtAsync 已逐份校验；再确认摘要自身可解析（避免 0 条摘要的坏清单被当成「完整」）
    const listText: string | null = await CatalogSync.readTextFileAsync(
      root + SyncConst.SEP + SyncConst.PRESETS_DIR + SyncConst.SEP + SyncConst.PRESETS_INDEX_FILE);
    if (listText === null) {
      return false;
    }
    const listRes: CatalogPresetIndexResult = CatalogModel.parsePresetIndex(listText);
    return listRes.ok && listRes.data.presets.length === idx.presetsCount;
  }

  /**
   * 原子写缓存（#127）：全部产物先写进 `<filesDir>/catalog_cache.staging/`（新鲜目录，只含本次
   * 产物，天然没有「陈旧文件」问题，不再需要单独的 prune 步骤）；全部写成功后：
   *   1. 若旧 `catalog_cache/` 存在，rename 成 `catalog_cache.bak/`；
   *   2. rename `catalog_cache.staging/` → `catalog_cache/`（目录级 rename，同文件系统上原子）；
   *   3. 尽力删除 `catalog_cache.bak/`（失败只告警，不影响本次同步结果，下次写入会先清理残留）。
   * 任一写 staging 的步骤失败 → 整个 staging 目录丢弃，旧缓存保持原样，不返回半新半旧的中间态。
   * 若步骤 2 失败（旧缓存已改名但新目录没能就位），尝试把 backup 改回原名回滚，失败则记录 error
   * （此时旧缓存可能仍在 `.bak` 下，不会丢数据，只是需要人工/下次同步介入）。
   */
  private static async writeCacheAsync(filesDir: string, indexText: string, gamesText: string, listText: string,
    summaries: Array<CatalogPresetSummary>, texts: Array<string>): Promise<boolean> {
    const root: string = CatalogSync.cachedDir(filesDir);
    const staging: string = root + SyncConst.STAGING_SUFFIX;
    const backup: string = root + SyncConst.BACKUP_SUFFIX;
    const stagingPresets: string = staging + SyncConst.SEP + SyncConst.PRESETS_DIR;

    // 清掉上一次失败遗留的 staging（不存在时 rmdir 会抛错，忽略即可）
    await CatalogSync.rmdirIfExists(staging);

    if (!(await CatalogSync.mkdirRecursiveAsync(stagingPresets))) {
      AppLog.error(SyncConst.TAG, '创建 staging 缓存目录失败');
      await CatalogSync.rmdirIfExists(staging);
      return false;
    }
    for (let i = 0; i < summaries.length; i++) {
      const path: string = stagingPresets + SyncConst.SEP + summaries[i].id + SyncConst.SUFFIX;
      if (!(await CatalogSync.writeFileAsync(path, texts[i]))) {
        AppLog.error(SyncConst.TAG, `写 staging 预置文件失败（${summaries[i].id}）`);
        await CatalogSync.rmdirIfExists(staging);
        return false;
      }
    }
    if (!(await CatalogSync.writeFileAsync(
      stagingPresets + SyncConst.SEP + SyncConst.PRESETS_INDEX_FILE, listText)) ||
      !(await CatalogSync.writeFileAsync(staging + SyncConst.SEP + SyncConst.GAMES_FILE, gamesText)) ||
      !(await CatalogSync.writeFileAsync(staging + SyncConst.SEP + SyncConst.INDEX_FILE, indexText))) {
      AppLog.error(SyncConst.TAG, '写 staging 清单文件失败');
      await CatalogSync.rmdirIfExists(staging);
      return false;
    }

    // staging 全部就绪 → 原子 swap
    const hadOldCache: boolean = await CatalogSync.existsAsync(root);
    if (hadOldCache) {
      if (!(await CatalogSync.renameAsync(root, backup))) {
        AppLog.error(SyncConst.TAG, '备份旧缓存目录失败，放弃本次写入（旧缓存未受影响）');
        await CatalogSync.rmdirIfExists(staging);
        return false;
      }
    }
    if (!(await CatalogSync.renameAsync(staging, root))) {
      AppLog.error(SyncConst.TAG, 'swap 新缓存目录失败，尝试回滚旧缓存');
      if (hadOldCache && !(await CatalogSync.renameAsync(backup, root))) {
        AppLog.error(SyncConst.TAG, '回滚旧缓存失败：旧缓存现位于 catalog_cache.bak，请人工核实');
      }
      await CatalogSync.rmdirIfExists(staging);
      return false;
    }
    if (hadOldCache) {
      await CatalogSync.rmdirIfExists(backup);
    }
    return true;
  }

  /**
   * #128：清空在线目录缓存（方案库「重置」功能用）。删除 `<filesDir>/catalog_cache` 及可能残留的
   * `.staging`/`.bak` 目录；目录本就不存在视为成功。失败记录日志并返回 false。
   */
  static async clearCache(filesDir: string): Promise<boolean> {
    if (filesDir === undefined || filesDir === null || filesDir.trim().length === 0) {
      return false;
    }
    const root: string = CatalogSync.cachedDir(filesDir);
    const ok1: boolean = await CatalogSync.rmdirIfExists(root);
    const ok2: boolean = await CatalogSync.rmdirIfExists(root + SyncConst.STAGING_SUFFIX);
    const ok3: boolean = await CatalogSync.rmdirIfExists(root + SyncConst.BACKUP_SUFFIX);
    const ok: boolean = ok1 && ok2 && ok3;
    if (ok) {
      AppLog.info(SyncConst.TAG, '已清空在线目录缓存');
    } else {
      AppLog.warn(SyncConst.TAG, '清空在线目录缓存未完全成功（部分目录可能仍残留，见前述日志）');
    }
    return ok;
  }

  // ------------------------------------------------------------ 内部：底层异步 fs 封装

  private static async existsAsync(path: string): Promise<boolean> {
    try {
      return await fs.access(path);
    } catch (e) {
      // 存在性探测：access 对「不存在」抛 BusinessError 属正常分支，返回 false 不记日志（#140 白名单）
      return false;
    }
  }

  private static async mkdirRecursiveAsync(path: string): Promise<boolean> {
    try {
      await fs.mkdir(path, true);
      return true;
    } catch (e) {
      AppLog.error(SyncConst.TAG, '创建缓存目录失败', e);
      return false;
    }
  }

  private static async renameAsync(oldPath: string, newPath: string): Promise<boolean> {
    try {
      await fs.rename(oldPath, newPath);
      return true;
    } catch (e) {
      AppLog.warn(SyncConst.TAG, `重命名缓存目录失败（${oldPath.length} → ${newPath.length} 字符路径）`, e);
      return false;
    }
  }

  /** 删除目录（递归）；目录不存在也算成功（幂等） */
  private static async rmdirIfExists(path: string): Promise<boolean> {
    try {
      if (!(await fs.access(path))) {
        return true;
      }
      await fs.rmdir(path);
      return true;
    } catch (e) {
      AppLog.warn(SyncConst.TAG, '删除缓存目录失败', e);
      return false;
    }
  }

  /** 读 UTF-8 文本（异步）；文件不存在/读失败返回 null（不抛异常） */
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

  /** 直接写文件内容（异步，覆盖已存在文件）。用于 staging 目录内的文件——整目录失败即整体丢弃，无需单文件 tmp+rename */
  private static async writeFileAsync(path: string, text: string): Promise<boolean> {
    let fd: number = -1;
    try {
      const file = await fs.open(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fd = file.fd;
      await fs.write(fd, text);
      await fs.close(fd);
      fd = -1;
      return true;
    } catch (e) {
      AppLog.error(SyncConst.TAG, `写缓存文件失败（${path.length} 字符路径）`, e);
      if (fd >= 0) {
        try {
          await fs.close(fd);
        } catch (e2) {
          AppLog.warn(SyncConst.TAG, '关闭缓存文件失败', e2);
        }
      }
      return false;
    }
  }

  /** 先写 .tmp 再 rename 覆盖（异步；避免写一半留下坏 JSON）。用于 sync_meta.json 这类独立单文件 */
  private static async writeTextFileAsync(path: string, text: string): Promise<boolean> {
    const tmp: string = path + SyncConst.TMP_SUFFIX;
    if (!(await CatalogSync.writeFileAsync(tmp, text))) {
      await CatalogSync.unlinkIfExists(tmp);
      return false;
    }
    if (!(await CatalogSync.renameAsync(tmp, path))) {
      await CatalogSync.unlinkIfExists(tmp);
      return false;
    }
    return true;
  }

  private static async unlinkIfExists(path: string): Promise<void> {
    try {
      if (await fs.access(path)) {
        await fs.unlink(path);
      }
    } catch (e) {
      AppLog.warn(SyncConst.TAG, '清理缓存临时文件失败', e);
    }
  }
}
