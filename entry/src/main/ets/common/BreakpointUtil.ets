/**
 * 响应式断点工具。
 * 依据官方指南：窗口宽度断点 XSmall(<320vp)/Small(320~600)/Medium(600~840)/Large(840~1440)/XLarge(≥1440)，
 * 通过 UIContext.getWindowWidthBreakpoint() 获取（API 13+）。
 */
import { UIContext } from '@kit.ArkUI';
import { AppLog } from './AppLog';

/** 界面密度分级（业务自定义三档） */
export class ScreenTier {
  /** 手机竖屏（<600vp）：单列 */
  static readonly COMPACT: number = 0;
  /** 平板竖屏 / 折叠展开 / 2in1 小窗（600~840vp）：双列 */
  static readonly MEDIUM: number = 1;
  /** 平板横屏 / 2in1 全屏（≥840vp）：双栏 + 三列 */
  static readonly EXPANDED: number = 2;
}

export class BreakpointUtil {
  /** 调试用布局档位覆盖：-1 表示按真实窗口 */
  private static overrideTier: number = -1;

  /** 开发者选项：强制布局档位（-1 关闭） */
  static setOverride(tier: number): void {
    BreakpointUtil.overrideTier = tier;
  }

  static getOverride(): number {
    return BreakpointUtil.overrideTier;
  }

  /** 当前窗口密度分级 */
  static tier(ui: UIContext): number {
    if (BreakpointUtil.overrideTier >= 0) {
      return BreakpointUtil.overrideTier;
    }
    let bp: WidthBreakpoint;
    try {
      bp = ui.getWindowWidthBreakpoint();
    } catch (e) {
      AppLog.warn('ui', '读取窗口断点失败，按紧凑档位渲染', e);
      return ScreenTier.COMPACT;
    }
    if (bp === WidthBreakpoint.WIDTH_XS || bp === WidthBreakpoint.WIDTH_SM) {
      return ScreenTier.COMPACT;
    }
    if (bp === WidthBreakpoint.WIDTH_MD) {
      return ScreenTier.MEDIUM;
    }
    return ScreenTier.EXPANDED;
  }

  /** 内容区最大宽度（避免大屏上文字拉得过宽） */
  static contentMaxWidth(tier: number): number {
    if (tier === ScreenTier.COMPACT) {
      return 720;
    }
    if (tier === ScreenTier.MEDIUM) {
      return 980;
    }
    return 1280;
  }


  /** 卡片间距（vp） */
  static gutter(tier: number): number {
    return tier === ScreenTier.COMPACT ? 12 : 16;
  }

  /** 页面左右内边距（vp） */
  static pagePadding(tier: number): number {
    if (tier === ScreenTier.COMPACT) {
      return 16;
    }
    return tier === ScreenTier.MEDIUM ? 24 : 32;
  }
}
