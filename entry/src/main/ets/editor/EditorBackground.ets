/**
 * 截图对齐的比例校验与显示（#17 拆分）：纯函数，不持有页面状态。
 * 只提示、不静默拉伸；是否仍然导入由页面弹窗决定。
 */
import { display } from '@kit.ArkUI';
import { AppLog } from '../common/AppLog';

/** 截图横屏比例与当前屏幕横屏比例允许的偏差（#16：超过 5% 提示） */
export const BG_RATIO_TOLERANCE: number = 0.05;

/** 宽高 → 长边/短边比例文字（如 2.23:1）；非法值返回 '-' */
export function ratioText(w: number, h: number): string {
  if (!Number.isFinite(w) || !Number.isFinite(h) || w <= 0 || h <= 0) {
    return '-';
  }
  const long: number = Math.max(w, h);
  const short: number = Math.min(w, h);
  return `${(long / short).toFixed(2)}:1`;
}

/** 当前屏幕横屏比例文字（长边/短边）；读取失败返回空串 */
export function screenRatioText(): string {
  try {
    const d: display.Display = display.getDefaultDisplaySync();
    return ratioText(Math.max(d.width, d.height), Math.min(d.width, d.height));
  } catch (e) {
    AppLog.warn('ui', '读取屏幕比例失败', e);
    return '';
  }
}

/** 校验截图比例：竖屏（w < h）或与当前屏幕横屏比例相差超过 5% 时返回提示原因；空串 = 可接受 */
export function checkBackgroundRatio(w: number, h: number): string {
  if (!Number.isFinite(w) || !Number.isFinite(h) || w <= 0 || h <= 0) {
    return '';
  }
  let screenW: number = 0;
  let screenH: number = 0;
  try {
    const d: display.Display = display.getDefaultDisplaySync();
    screenW = d.width;
    screenH = d.height;
  } catch (e) {
    AppLog.warn('ui', '读取屏幕尺寸失败，跳过截图比例校验', e);
    return '';
  }
  const screenLong: number = Math.max(screenW, screenH);
  const screenShort: number = Math.min(screenW, screenH);
  if (screenLong <= 0 || screenShort <= 0) {
    return '';
  }
  if (w < h) {
    return `截图为竖屏（${w}×${h}），编辑器画布是横屏（屏幕 ${screenW}×${screenH}），导入后会按整屏拉伸并与游戏画面错位，建议在游戏横屏状态下重新截图`;
  }
  const shotRatio: number = w / h;
  const screenRatio: number = screenLong / screenShort;
  const diff: number = Math.abs(shotRatio - screenRatio) / screenRatio;
  if (diff > BG_RATIO_TOLERANCE) {
    return `截图比例 ${shotRatio.toFixed(2)}:1（${w}×${h}）与屏幕横屏比例 ${screenRatio.toFixed(2)}:1` +
      `（${screenW}×${screenH}）相差 ${(diff * 100).toFixed(0)}%`;
  }
  return '';
}
