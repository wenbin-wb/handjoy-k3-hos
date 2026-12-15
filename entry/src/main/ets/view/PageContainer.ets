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
        left: BreakpointUtil.pagePadding(this.tier),
        right: BreakpointUtil.pagePadding(this.tier),
        top: this.topPadding,
        bottom: this.bottomPadding
      })
    }
    .scrollBar(this.scrollBarState)
    .width('100%')
    .height('100%')
    .align(this.alignTop ? Alignment.Top : Alignment.Center)
  }
}
