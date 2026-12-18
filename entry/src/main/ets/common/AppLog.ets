/**
 * 统一日志：hilog 输出 + 内存环形缓冲（供诊断页展示/导出）。
 * 规范：使用 hilog 而非 console，域名/标签统一。
 *
 * 隐私（#67）：写入前统一脱敏 —— MAC 只留后 4 位（末 2 字节），设备名/存档名折叠为占位符，
 * 长 hex（原始帧/按键流）与长数字折叠为长度占位符；系统 hilog 用 %{private}s；导出前再脱敏一次。
 * 性能（#66）：固定容量 600 条环形缓冲（无 splice 搬移）；notifyChange 在 100ms 窗口内合并；
 * debug 只在 verbose（专业模式，由 HjSession.setDeveloperMode 联动调用 setVerbose）时记录，
 * 普通模式下高频 gatt/protocol RAW/帧 hex 直接丢弃，不会把 WARN/ERROR 挤出缓冲。
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConst } from './AppConst';

/** 日志等级 */
export enum LogLevel {
  DEBUG = 0,
  INFO = 1,
  WARN = 2,
  ERROR = 3
}

/** 日志条目 */
export class LogEntry {
  /** 毫秒时间戳 */
  ts: number = 0;
  level: LogLevel = LogLevel.INFO;
  /** 业务分类：conn / gatt / protocol / ui / biz */
  tag: string = '';
  text: string = '';

  format(): string {
    const d: Date = new Date(this.ts);
    const hh: string = d.getHours().toString().padStart(2, '0');
    const mm: string = d.getMinutes().toString().padStart(2, '0');
    const ss: string = d.getSeconds().toString().padStart(2, '0');
    const ms: string = d.getMilliseconds().toString().padStart(3, '0');
    const lv: string = this.level === LogLevel.ERROR ? 'E' : (this.level === LogLevel.WARN ? 'W' : (this.level === LogLevel.DEBUG ? 'D' : 'I'));
    return `${hh}:${mm}:${ss}.${ms} ${lv}/${this.tag} ${this.text}`;
  }
}

/** 可记录的错误对象形状（BusinessError / Error 都满足）；用于 catch 中保留 code/message/stack */
export interface LoggableError {
  code?: number;
  message?: string;
  stack?: string;
  name?: string;
}

export class AppLog {
  /** 固定容量：满了以后覆盖最旧条目（环形，不再 splice 搬移） */
  private static readonly MAX: number = 600;
  private static readonly NOTIFY_INTERVAL_MS: number = 100;
  /** 连续 hex 达到该长度视为长 hex（原始帧/按键流）并折叠 */
  private static readonly LONG_HEX_MIN: number = 24;
  /** 连续数字达到该长度视为设备序列号等稳定标识并折叠 */
  private static readonly LONG_NUM_MIN: number = 14;
  private static entries: Array<LogEntry> = [];
  /** 环形缓冲下一写入位置（仅在 entries 已满时使用） */
  private static head: number = 0;
  private static seq: number = 0;
  private static listeners: Array<() => void> = [];
  /** 是否记录 DEBUG（原始帧/高频细节）：默认 false，仅专业模式开启 */
  private static verbose: boolean = false;
  private static notifyTimer: number = -1;

  /** 由 HjSession 在 developerMode 变化时调用（默认 false） */
  static setVerbose(on: boolean): void {
    const next: boolean = on === true;
    if (AppLog.verbose === next) {
      return;
    }
    AppLog.verbose = next;
    AppLog.info('log', next ? '原始帧日志已开启（专业模式）' : '原始帧日志已关闭');
  }

  static isVerbose(): boolean {
    return AppLog.verbose;
  }

  /** 异常对象 → 可读详情（code/message）；stack 由 appendErr 同条目保留，不因 DEBUG 门控丢掉 */
  private static errDetail(err?: Object): string {
    if (err === undefined) {
      return '';
    }
    const e: LoggableError = err as LoggableError;
    const code: string = e.code !== undefined ? `code=${e.code} ` : '';
    const msg: string = e.message !== undefined ? e.message : '';
    return `（${code}${msg}）`;
  }

  private static stackOf(err?: Object): string {
    if (err === undefined) {
      return '';
    }
    const e: LoggableError = err as LoggableError;
    return e.stack !== undefined && e.stack.length > 0 ? e.stack : '';
  }

  private static appendErr(level: LogLevel, tag: string, text: string, err?: Object): void {
    let full: string = text + AppLog.errDetail(err);
    const stack: string = AppLog.stackOf(err);
    if (stack.length > 0) {
      // #69：异常堆栈必须留得住；不再作为 DEBUG 行（否则普通模式会被门控丢弃）
      full += `\nstack/${stack}`;
    }
    AppLog.append(level, tag, full);
  }

  static debug(tag: string, text: string, err?: Object): void {
    // #66：非 verbose（非专业模式）时 debug 直接丢弃；RAW/帧 hex 高频日志不进缓冲也不进 hilog
    if (!AppLog.verbose) {
      return;
    }
    AppLog.appendErr(LogLevel.DEBUG, tag, text, err);
  }

  static info(tag: string, text: string, err?: Object): void {
    AppLog.appendErr(LogLevel.INFO, tag, text, err);
  }

  static warn(tag: string, text: string, err?: Object): void {
    AppLog.appendErr(LogLevel.WARN, tag, text, err);
  }

  static error(tag: string, text: string, err?: Object): void {
    AppLog.appendErr(LogLevel.ERROR, tag, text, err);
  }

  private static append(level: LogLevel, tag: string, text: string): void {
    const e: LogEntry = new LogEntry();
    e.ts = Date.now();
    e.level = level;
    e.tag = tag;
    e.text = AppLog.sanitize(text);
    if (AppLog.entries.length < AppLog.MAX) {
      AppLog.entries.push(e);
    } else {
      AppLog.entries[AppLog.head] = e;
      AppLog.head = (AppLog.head + 1) % AppLog.MAX;
    }
    AppLog.seq++;
    // 系统 hilog 全部按 private 输出（#67）：只允许读日志的调试方看到脱敏后的文本
    if (level === LogLevel.ERROR) {
      hilog.error(AppConst.LOG_DOMAIN, AppConst.LOG_TAG, '%{private}s/%{private}s', tag, e.text);
    } else if (level === LogLevel.WARN) {
      hilog.warn(AppConst.LOG_DOMAIN, AppConst.LOG_TAG, '%{private}s/%{private}s', tag, e.text);
    } else if (level === LogLevel.DEBUG) {
      hilog.debug(AppConst.LOG_DOMAIN, AppConst.LOG_TAG, '%{private}s/%{private}s', tag, e.text);
    } else {
      hilog.info(AppConst.LOG_DOMAIN, AppConst.LOG_TAG, '%{private}s/%{private}s', tag, e.text);
    }
    AppLog.notifyChange();
  }

  /** 订阅日志变化（100ms 窗口内自动合并；页面无需再自己防抖） */
  static subscribe(cb: () => void): void {
    AppLog.listeners.push(cb);
  }

  static unsubscribe(cb: () => void): void {
    const idx: number = AppLog.listeners.indexOf(cb);
    if (idx >= 0) {
      AppLog.listeners.splice(idx, 1);
    }
  }

  /** #66：100ms 窗口内的多次变化合并为一次通知（尾沿触发） */
  private static notifyChange(): void {
    if (AppLog.listeners.length === 0) {
      return;
    }
    if (AppLog.notifyTimer !== -1) {
      return;
    }
    AppLog.notifyTimer = setTimeout((): void => {
      AppLog.notifyTimer = -1;
      AppLog.dispatchChange();
    }, AppLog.NOTIFY_INTERVAL_MS);
  }

  private static dispatchChange(): void {
    const list: Array<() => void> = AppLog.listeners.slice();
    for (let i = 0; i < list.length; i++) {
      try {
        list[i]();
      } catch (e) {
        // 订阅者异常不影响其它订阅者；也不能反向重入 AppLog（会递归/日志风暴），故仅忽略
      }
    }
  }

  /** 快照（按时间正序） */
  static snapshot(): Array<LogEntry> {
    if (AppLog.entries.length < AppLog.MAX) {
      return AppLog.entries.slice();
    }
    return AppLog.entries.slice(AppLog.head).concat(AppLog.entries.slice(0, AppLog.head));
  }

  static version(): number {
    return AppLog.seq;
  }

  static clear(): void {
    AppLog.entries = [];
    AppLog.head = 0;
    AppLog.notifyChange();
  }

  /**
   * #67/#140B：统一脱敏（写入前/导出前都用）。
   * - MAC（带 : 或 - 分隔）只留后 4 位（末 2 字节）；
   * - 设备名（名称="…" / 「已连接：… 协议=」/「正在连接 …」）折叠为占位符，不保留原文；
   *   （不再全局替换「…」：日志里大量「…」是普通 UI 文案/槽位/错误说明，无差别替换会把
   *    诊断信息吞成「<已脱敏>」；存档名本身已由 EditStore.safeRef 处理，设备名有上面三条规则——
   *    #140 复审指出「正在连接 ${name}…」原先未被任何模式覆盖，这里补上）。
   *   #150（新审计）：BLE 设备名来自广播/已配对设备，是外部输入，可含 `"`/`…`。三条规则原先
   *   用「到分隔符为止」+ 懒惰匹配（`[^"]*`/懒惰的 `[^\n]*?`），设备名里一旦出现同样的分隔符，
   *   正则会在第一次出现处提前收尾，把分隔符之后、直到行尾的原始内容当成「正常日志」透传出去
   *   （脱敏绕过）。现在改为「取最后一次分隔符」：把 `[^"]*`/`[^\n]*?` 一律换成贪婪的
   *   `[^\n]*`，让正则引擎先吞到行尾再回溯到本行最后一个分隔符——调用方模板里「真实」分隔符
   *   都唯一且位于行内最后，贪婪回溯必然落在真实分隔符上，设备名内部任何数量的伪造
   *   `"`/`…`/` 协议=` 都会被整体吞进占位符里，不会在占位符之后残留原文。
   *   （已知边界：若设备名本身含真实换行符，会让 `[^\n]*` 提前在该行内停止——这是 append()
   *    按单行记录场景下的既有限制，不属于本次两个分隔符绕过的范围，未在本轮处理）。
   * - 长 hex（≥24 连续 / 8 字节以上空格分隔）折叠为 <hex>；≥14 位长数字折叠为 <num>。
   */
  static sanitize(text: string): string {
    if (text.length === 0) {
      return text;
    }
    let s: string = text;
    // 设备名 / 存档名：不保留原文（长度或 hash 都不留，占位符最稳）
    // #150：贪婪匹配到本行最后一个 `"`，设备名内部出现 `"` 也不会提前收尾（见上方注释）
    s = s.replace(/名称="[^\n]*"/g, '名称="<已脱敏>"');
    s = s.replace(/已连接：[^\n]* 协议=/g, '已连接：<设备> 协议=');
    // #140B：HjBleCentral.emitState(`正在连接 ${name}…`) 经 HjSession 转发进日志，之前未被折叠
    // #150：贪婪匹配到本行最后一个「…」，设备名内部出现「…」也不会提前收尾
    s = s.replace(/正在连接 [^\n]*…/g, '正在连接 <设备>…');
    // BLE MAC：只留后 4 位（末 2 字节，统一大写冒号形态）
    s = s.replace(/(?:[0-9A-Fa-f]{2}[:-]){4}([0-9A-Fa-f]{2})[:-]([0-9A-Fa-f]{2})/g, '**:**:**:**:$1:$2');
    // 长 hex / 原始按键流：折叠，不落原文
    s = s.replace(/0[xX][0-9A-Fa-f]{8,}/g, '<hex>');
    s = s.replace(new RegExp('[0-9A-Fa-f]{' + AppLog.LONG_HEX_MIN + ',}', 'g'), '<hex>');
    s = s.replace(/(?:[0-9A-Fa-f]{2} ){7,}[0-9A-Fa-f]{2}/g, '<hex>');
    // 设备序列号等长数字
    s = s.replace(new RegExp('[0-9]{' + AppLog.LONG_NUM_MIN + ',}', 'g'), '<num>');
    return s;
  }

  /** 导出为文本（诊断用）；导出前再做一次脱敏（#67 纵深防御） */
  static exportText(): string {
    const lines: Array<string> = [];
    lines.push(`# HandJoy 键鼠助手 v${AppConst.APP_VERSION} 诊断日志`);
    lines.push(`# 生成时间 ${new Date().toISOString()}`);
    lines.push(`# 条目 ${AppLog.entries.length}；原始帧日志：${AppLog.verbose ? '开启' : '关闭'}`);
    const list: Array<LogEntry> = AppLog.snapshot();
    for (let i = 0; i < list.length; i++) {
      lines.push(list[i].format());
    }
    return AppLog.sanitize(lines.join('\n'));
  }
}
