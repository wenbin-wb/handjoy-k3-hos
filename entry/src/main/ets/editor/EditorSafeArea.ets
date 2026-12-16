/**
 * 编辑器避让区（#83）：画布继续全屏，只把可交互控件 / 文字容器按 AvoidArea 内缩。
 *
 * 一手依据（本机 SDK /Applications/DevEco-Studio.app/.../ets/api/@ohos.window.d.ts）：
 * - `getWindowAvoidArea(type)` 返回 AvoidArea { visible, leftRect, topRect, rightRect, bottomRect }，
 *   Rect 的四字段单位是 px（同文件 Rect 注释「in px」）；
 * - `on('avoidAreaChange', Callback<AvoidAreaOptions>)` / `off('avoidAreaChange', callback?)`；
 * - 需要避让的三类：TYPE_CUTOUT（挖孔）、TYPE_SYSTEM（状态栏）、TYPE_NAVIGATION_INDICATOR（导航条）。
 *
 * 这里只做纯计算（不碰窗口生命周期）：EditorPage 读窗口、注册监听后把三类 AvoidArea 传进来。
 */

import { window } from '@kit.ArkUI';

/** 四边安全内缩（vp） */
export class EditorInsets {
  left: number = 0;
  top: number = 0;
  right: number = 0;
  bottom: number = 0;
}

export class EditorSafeArea {
  /** 避让区为 0 时仍保留的最小安全边距（vp），避免直屏贴边 */
  static readonly MIN_VP: number = 12;

  /**
   * 三类 AvoidArea 合成四边内缩（vp）：
   * 每边取三类里最大的 px 宽度，px2vp 换算后再与最小安全边距取大。
   * 不按 AvoidArea.visible 过滤：全屏隐藏系统栏时 visible 可能为 false，但 rect 仍是实际
   * 挖孔 / 圆角 / 导航条范围，保守按 rect 宽度避让（宁多不漏）。
   */
  static compute(cutout: window.AvoidArea, system: window.AvoidArea,
    navigation: window.AvoidArea, toVp: (px: number) => number): EditorInsets {
    const insets: EditorInsets = new EditorInsets();
    const leftPx: number = Math.max(cutout.leftRect.width, system.leftRect.width,
      navigation.leftRect.width);
    const topPx: number = Math.max(cutout.topRect.height, system.topRect.height,
      navigation.topRect.height);
    const rightPx: number = Math.max(cutout.rightRect.width, system.rightRect.width,
      navigation.rightRect.width);
    const bottomPx: number = Math.max(cutout.bottomRect.height, system.bottomRect.height,
      navigation.bottomRect.height);
    // 用调用方传入的 UIContext.px2vp（SDK 建议，替代已废弃的全局 px2vp）
    insets.left = Math.max(EditorSafeArea.MIN_VP, toVp(leftPx));
    insets.top = Math.max(EditorSafeArea.MIN_VP, toVp(topPx));
    insets.right = Math.max(EditorSafeArea.MIN_VP, toVp(rightPx));
    insets.bottom = Math.max(EditorSafeArea.MIN_VP, toVp(bottomPx));
    return insets;
  }
}
