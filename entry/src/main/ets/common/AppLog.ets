/**
 * 统一日志：hilog 输出 + 内存环形缓冲（供诊断页展示/导出）。
 * 规范：使用 hilog 而非 console，域名/标签统一，敏感数据不入日志。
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
  private static readonly MAX: number = 600;
  private static entries: Array<LogEntry> = [];
  private static seq: number = 0;
  private static listeners: Array<() => void> = [];

  static debug(tag: string, text: string): void {
    AppLog.append(LogLevel.DEBUG, tag, text);
  }

  static info(tag: string, text: string): void {
    AppLog.append(LogLevel.INFO, tag, text);
  }

  static warn(tag: string, text: string): void {
    AppLog.append(LogLevel.WARN, tag, text);
  }

  /**
   * 错误日志（#31）：第二参可选异常对象，自动附带 code/message/stack，避免 98 处 catch 只剩一句话。
   * 兼容旧调用 AppLog.error(tag, text)。
   */
  static error(tag: string, text: string, err?: LoggableError): void {
    let detail: string = '';
    if (err !== undefined) {
      const code: string = err.code !== undefined ? `code=${err.code} ` : '';
      const msg: string = err.message !== undefined ? err.message : '';
      detail = `（${code}${msg}）`;
      if (err.stack !== undefined && err.stack.length > 0) {
        AppLog.append(LogLevel.DEBUG, tag, `stack/${err.stack}`);
      }
    }
    AppLog.append(LogLevel.ERROR, tag, text + detail);
  }

  private static append(level: LogLevel, tag: string, text: string): void {
    const e: LogEntry = new LogEntry();
    e.ts = Date.now();
    e.level = level;
    e.tag = tag;
    e.text = text;
    AppLog.entries.push(e);
    AppLog.seq++;
    if (AppLog.entries.length > AppLog.MAX) {
      AppLog.entries.splice(0, AppLog.entries.length - AppLog.MAX);
    }
    if (level === LogLevel.ERROR) {
      hilog.error(AppConst.LOG_DOMAIN, AppConst.LOG_TAG, '%{public}s/%{public}s', tag, text);
    } else if (level === LogLevel.WARN) {
      hilog.warn(AppConst.LOG_DOMAIN, AppConst.LOG_TAG, '%{public}s/%{public}s', tag, text);
    } else if (level === LogLevel.DEBUG) {
      hilog.debug(AppConst.LOG_DOMAIN, AppConst.LOG_TAG, '%{public}s/%{public}s', tag, text);
    } else {
      hilog.info(AppConst.LOG_DOMAIN, AppConst.LOG_TAG, '%{public}s/%{public}s', tag, text);
    }
    AppLog.notifyChange();
  }

  /** 订阅日志变化（用于页面刷新，需自行节流） */
  static subscribe(cb: () => void): void {
    AppLog.listeners.push(cb);
  }

  static unsubscribe(cb: () => void): void {
    const idx: number = AppLog.listeners.indexOf(cb);
    if (idx >= 0) {
      AppLog.listeners.splice(idx, 1);
    }
  }

  private static notifyChange(): void {
    for (let i = 0; i < AppLog.listeners.length; i++) {
      try {
        AppLog.listeners[i]();
      } catch (e) {
        // 单个订阅者异常不影响其它订阅者
      }
    }
  }

  /** 快照（按时间正序） */
  static snapshot(): Array<LogEntry> {
    return AppLog.entries.slice();
  }

  static version(): number {
    return AppLog.seq;
  }

  static clear(): void {
    AppLog.entries = [];
    AppLog.notifyChange();
  }

  /** 导出为文本（诊断用） */
  static exportText(): string {
    const lines: Array<string> = [];
    lines.push(`# HandJoy 键鼠助手 v${AppConst.APP_VERSION} 诊断日志`);
    lines.push(`# 生成时间 ${new Date().toISOString()}`);
    lines.push(`# 条目 ${AppLog.entries.length}`);
    for (let i = 0; i < AppLog.entries.length; i++) {
      lines.push(AppLog.entries[i].format());
    }
    return lines.join('\n');
  }
}
