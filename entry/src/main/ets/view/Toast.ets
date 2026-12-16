/**
 * 全局 Toast 封装（跨页共用）。
 * 规范：可复用控件统一收归 view/，页面不再各自维护 private toast / toastMsg 方法。
 * 说明：view 层允许依赖 @kit.ArkUI；common/ 仍禁止 import UI。
 */
import { UIContext } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from '../common/AppLog';

/** 默认展示时长（毫秒），对应原 DiagnosePage / PresetPage / SettingsPage 的 1500ms */
const DEFAULT_TOAST_DURATION_MS: number = 1500;

/**
 * 显示轻量提示。
 * 提示失败不应影响业务流程，但必须留痕（含错误码与原文），便于诊断页排查。
 * @param ui 调用方的 UIContext（页面内传 this.getUIContext()）
 * @param msg 提示文案
 * @param duration 展示时长（毫秒），不传时为 1500ms
 */
export function showToast(ui: UIContext, msg: string, duration?: number): void {
  try {
    ui.getPromptAction().showToast({
      message: msg,
      duration: duration === undefined ? DEFAULT_TOAST_DURATION_MS : duration
    });
  } catch (e) {
    const err: BusinessError = e as BusinessError;
    AppLog.warn('ui', `showToast 失败（${err.code}）：${msg}`, e);
  }
}
