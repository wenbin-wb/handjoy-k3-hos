/**
 * 编辑器画布连线 / 磁吸参考线绘制层（#147：子触点归属连线 + 拖拽磁吸参考线）。
 *
 * 两类线共用同一张 Canvas：
 * - LINK：母键 ↔「松」点 / 分身点的归属连线（细虚线，选中母键时高亮），由 EditorPage.syncLinkLines()
 *   按 mapping.controls 重算，语义变化才重建（与 syncKeyStates 等同一节奏，见 EditorPage.touch()）。
 * - GUIDE：拖拽磁吸对齐参考线（淡色实线，贯穿画布，只在拖拽磁吸命中时出现，拖拽开始/结束清空）。
 *
 * 性能：不随动画帧重绘——只在 lines（父页传入的新数组引用）变化时重绘一次整张画布
 * （@Prop + @Watch），不使用 requestAnimationFrame／setInterval 之类逐帧重绘。
 * 不拦截手势：hitTestBehavior(HitTestMode.None)，画布里应放在按键 / 子触点 ForEach 之前（最底层）。
 */

/** 线条种类：区分虚线归属连线与实线磁吸参考线，样式/透明度不同 */
export class EditorLineKind {
  static readonly LINK: number = 0;
  static readonly GUIDE: number = 1;
}

/** 单条线描述（vp 坐标，父页已按 canvasW/H 换算） */
export class EditorLinkLine {
  id: string = '';
  kind: number = EditorLineKind.LINK;
  x1: number = 0;
  y1: number = 0;
  x2: number = 0;
  y2: number = 0;
  /** LINK 专用：母键或其子触点被选中时高亮该连线 */
  highlight: boolean = false;
}

@Component
export struct EditorLineLayer {
  @Prop @Watch('onLinesChanged') lines: Array<EditorLinkLine> = [];
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        this.redraw();
      })
  }

  private onLinesChanged(): void {
    this.redraw();
  }

  /** 整张画布只在 lines 变化时清空重绘一次；线条数量通常个位数，开销可忽略。 */
  private redraw(): void {
    const ctx: CanvasRenderingContext2D = this.ctx;
    if (ctx.width <= 0 || ctx.height <= 0) {
      return;
    }
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    const items: Array<EditorLinkLine> = this.lines;
    for (let i = 0; i < items.length; i++) {
      const l: EditorLinkLine = items[i];
      ctx.beginPath();
      ctx.moveTo(l.x1, l.y1);
      ctx.lineTo(l.x2, l.y2);
      if (l.kind === EditorLineKind.GUIDE) {
        ctx.setLineDash([]);
        ctx.lineWidth = 1;
        ctx.globalAlpha = 0.35;
        ctx.strokeStyle = '#FFFFFF';
      } else {
        ctx.setLineDash([4, 4]);
        ctx.lineWidth = l.highlight ? 1.6 : 1;
        ctx.globalAlpha = l.highlight ? 0.95 : 0.45;
        ctx.strokeStyle = l.highlight ? '#FFD0C0' : '#FFFFFF';
      }
      ctx.stroke();
    }
    ctx.globalAlpha = 1;
  }
}
