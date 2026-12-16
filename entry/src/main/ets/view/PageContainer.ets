/**
 * 响应式页面容器（跨页共用）。
 * 封装各页重复的滚动样板：Scroll + 内容 Column 的最大宽度、左右内边距、卡片间距、滚动条状态与对齐。
 * 规范：需要 @BuilderParam 插槽，必须为自定义组件（同 SectionCard）；
 *       tier 等参数用 @Prop，页面断点变化后能刷新内容列宽/间距。
 *
 * 用法（尾随闭包，适用于 NavDestination 下需要铺满的页面）：
 *   NavDestination() {
 *     PageContainer({ tier: this.tier }) { ...卡片... }
 *   }
 *
 * 首页的列表位于 header 下方，需要占据 Column 主轴剩余空间（layoutWeight(1)）。
 * 官方限制「尾随闭包场景下自定义组件不支持通用属性」，因此首页不能用尾随闭包，改为命名传参：
 *   PageContainer({
 *     tier: this.tier,
 *     topPadding: 4,
 *     content: (): void => { this.homeList() }
 *   })
 *     .width('100%')
 *     .layoutWeight(1)
 * 箭头函数保留父组件 this，状态变化时内容会刷新（见官方 @BuilderParam 文档「改变内容UI不刷新」正例）。
 */
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { common } from '@kit.AbilityKit';
import { SafeAreaWatcher, SafeInsets } from './SafeArea';
import { AppLog } from '../common/AppLog';

@Component
export struct PageContainer {
  /** 界面密度分级（ScreenTier） */
  @Prop tier: number = ScreenTier.COMPACT;
  /** 内容区顶部内边距（vp） */
  @Prop topPadding: number = 8;
  /** 内容区底部内边距（vp） */
  @Prop bottomPadding: number = 24;
  /** 滚动条状态：默认隐藏；关于页保持原行为用 BarState.Auto */
  @Prop scrollBarState: BarState = BarState.Off;
  /** 内容不足一屏时是否顶部对齐；关于页原版为居中（Scroll.align 默认值），传 false 保持现状 */
  @Prop alignTop: boolean = true;
  @BuilderParam content: () => void = this.emptyContent;
  /** #83：窗口避让区（vp）。只叠加左右 / 底部，顶部由非全屏窗口默认避让，避免双倍留白 */
  @State insetLeft: number = 0;
  @State insetRight: number = 0;
  @State insetBottom: number = 0;
  private safeWatcher: SafeAreaWatcher = new SafeAreaWatcher();

  aboutToAppear(): void {
    // 无 context 时 SafeAreaWatcher 自己会记录并保持 0（不改变原布局）
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.safeWatcher.start(ctx, (insets: SafeInsets): void => {
        this.insetLeft = insets.left;
        this.insetRight = insets.right;
        this.insetBottom = insets.bottom;
      }, (px: number): number => this.getUIContext().px2vp(px));
    } catch (e) {
      // 取不到 UI context 时保持原内边距（仅记录，不打断页面）
      AppLog.warn('ui', '页面安全区初始化失败（保持原边距）', e);
      this.insetLeft = 0;
      this.insetRight = 0;
      this.insetBottom = 0;
    }
  }

  aboutToDisappear(): void {
    this.safeWatcher.stop();
  }

  @Builder
  emptyContent(): void {
  }

  build() {
    Scroll() {
      Column({ space: BreakpointUtil.gutter(this.tier) }) {
        this.content()
      }
      .width('100%')
      .constraintSize({ maxWidth: BreakpointUtil.contentMaxWidth(this.tier) })
      .padding({
        left: BreakpointUtil.pagePadding(this.tier) + this.insetLeft,
        right: BreakpointUtil.pagePadding(this.tier) + this.insetRight,
        top: this.topPadding,
        bottom: this.bottomPadding + this.insetBottom
      })
    }
    .scrollBar(this.scrollBarState)
    .width('100%')
    .height('100%')
    .align(this.alignTop ? Alignment.Top : Alignment.Center)
  }
}
