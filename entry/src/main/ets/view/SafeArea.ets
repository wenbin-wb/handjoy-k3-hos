/**
 * 普通页面安全区（#83）：为 PageContainer 与首页固定 header 提供窗口避让区。
 *
 * 一手依据（本机 SDK @ohos.window.d.ts）：
 * - window.getWindowAvoidArea(type) 返回 AvoidArea（rect 单位为 px）；
 * - window.Window.on('avoidAreaChange', Callback<AvoidAreaOptions>) / off(...)。
 *
 * 非全屏页面由系统默认避让状态栏（顶部），这里不叠加 top，避免双倍留白；
 * 只取左右（横屏挖孔 / 圆角 / 侧边系统栏）与底部（手势导航条）的实际避让宽度。
 */
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from '../common/AppLog';

/** 页面四边安全内缩（vp，不含页面原内边距） */
export class SafeInsets {
  left: number = 0;
  right: number = 0;
  top: number = 0;
  bottom: number = 0;
}

/**
 * 监听窗口避让区变化的轻量封装：start 时异步取窗口并注册监听，stop 时解除。
 * seq 用于丢弃退出后才回来的 getLastWindow 回调。
 */
export class SafeAreaWatcher {
  private win: window.Window | undefined = undefined;
  private seq: number = 0;
  private changeCb: ((data: window.AvoidAreaOptions) => void) | undefined = undefined;
  private onInsets: (insets: SafeInsets) => void = (): void => {
  };
  /** px → vp 换算器（由页面/容器传入 UIContext.px2vp，避免使用已废弃的全局 px2vp） */
  private toVp: (px: number) => number = (px: number): number => px;

  start(ctx: common.UIAbilityContext, onInsets: (insets: SafeInsets) => void,
    toVp: (px: number) => number): void {
    this.onInsets = onInsets;
    this.toVp = toVp;
    const seq: number = ++this.seq;
    try {
      window.getLastWindow(ctx).then((win: window.Window) => {
        if (seq !== this.seq) {
          return;
        }
        this.win = win;
        this.changeCb = (data: window.AvoidAreaOptions): void => {
          AppLog.info('ui', `页面避让区变化：type=${data.type}`);
          this.refresh();
        };
        try {
          win.on('avoidAreaChange', this.changeCb);
        } catch (e) {
          AppLog.warn('ui', '监听页面避让区变化失败', e);
        }
        this.refresh();
      }).catch((e: BusinessError) => {
        if (seq === this.seq) {
          AppLog.warn('ui', `取窗口（页面安全区）失败：code=${e.code} message=${e.message}`);
        }
      });
    } catch (e) {
      AppLog.warn('ui', '绑定页面安全区监听异常', e);
    }
  }

  stop(): void {
    this.seq++;
    const win: window.Window | undefined = this.win;
    const cb: ((data: window.AvoidAreaOptions) => void) | undefined = this.changeCb;
    this.win = undefined;
    this.changeCb = undefined;
    if (win !== undefined && cb !== undefined) {
      try {
        win.off('avoidAreaChange', cb);
      } catch (e) {
        AppLog.warn('ui', '解除页面避让区监听失败', e);
      }
    }
  }

  private refresh(): void {
    const win: window.Window | undefined = this.win;
    if (win === undefined) {
      return;
    }
    try {
      const cutout: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const system: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navigation: window.AvoidArea =
        win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.onInsets(SafeAreaWatcher.compute(cutout, system, navigation, this.toVp));
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', `读取页面避让区失败：code=${err.code} message=${err.message}`);
    }
  }

  /** 三类 AvoidArea → 四边 vp 内缩（每边取三类中最大值） */
  static compute(cutout: window.AvoidArea, system: window.AvoidArea,
    navigation: window.AvoidArea, toVp: (px: number) => number): SafeInsets {
    const insets: SafeInsets = new SafeInsets();
    const leftPx: number = Math.max(cutout.leftRect.width, system.leftRect.width,
      navigation.leftRect.width);
    const topPx: number = Math.max(cutout.topRect.height, system.topRect.height,
      navigation.topRect.height);
    const rightPx: number = Math.max(cutout.rightRect.width, system.rightRect.width,
      navigation.rightRect.width);
    const bottomPx: number = Math.max(cutout.bottomRect.height, system.bottomRect.height,
      navigation.bottomRect.height);
    insets.left = toVp(leftPx);
    insets.top = toVp(topPx);
    insets.right = toVp(rightPx);
    insets.bottom = toVp(bottomPx);
    return insets;
  }
}
