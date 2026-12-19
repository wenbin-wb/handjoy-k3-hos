/**
 * 编辑器画布连线 / 磁吸参考线绘制层（#147：子触点归属连线 + 拖拽磁吸参考线；#193：type8 不再画归属虚线）。
 *
 * 两类线共用同一张 Canvas：
 * - LINK：仅「一键两击」(type 10) 母键 ↔ 蓝「松」点的归属连线（细虚线，选中母键时高亮）。
 *   #193：分身(type 8) 的母键在画布上隐藏（只画 3 个分身），不再为它画指向隐藏原点的归属虚线。
 *   由 EditorPage.syncLinkLines() 按 mapping.controls 重算，语义变化才重建
 *   （与 syncKeyStates 等同一节奏，见 EditorPage.touch()）。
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
  /** #175：上一次真正绘制的内容签名（含画布尺寸）；新数组引用但内容相同则跳过清空重画 */
  private lastDrawKey: string = '';

  /**
   * #164：Canvas 2D 的 strokeStyle 只接受字面量颜色字符串，不能直接传 $r() 资源对象；
   * 本文件未混入 UI 资源解析（无已验证的 getContext(this)/resourceManager 调用先例，
   * 仓库里另两处注释明确写了「非 UI 文件不能用 getContext(this)」），贸然引入有风险，
   * 按任务要求走最小风险方案：保留字面量常量，但与 app.color 令牌值对齐并加显式对照注释，
   * 两个值改动令牌时必须同步改这里（已评审例外，非未注意的硬编码）。
   */
  /** 对应 $r('app.color.editor_text_primary')，当前取值 #FFFFFF（base/dark 皆同） */
  private static readonly COLOR_GUIDE: string = '#FFFFFF';
  /** 对应 $r('app.color.editor_highlight')，当前取值 #FFD0C0（base/dark 皆同） */
  private static readonly COLOR_LINK_HIGHLIGHT: string = '#FFD0C0';
  /** 对应 $r('app.color.editor_text_primary')，归属连线未高亮态复用同一个主文字色 */
  private static readonly COLOR_LINK_NORMAL: string = '#FFFFFF';

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => {
        // 画布（重新）就绪时内容可能已被清空：强制下一次 redraw 真正绘制
        this.lastDrawKey = '';
        this.redraw();
      })
  }

  private onLinesChanged(): void {
    this.redraw();
  }

  /** #175：一次 O(线条数) 的字符串签名，用于判断「新数组引用、但绘制内容没变」的冗余重绘 */
  private drawKey(): string {
    const ctx: CanvasRenderingContext2D = this.ctx;
    let key: string = ctx.width + 'x' + ctx.height + ':';
    const items: Array<EditorLinkLine> = this.lines;
    for (let i = 0; i < items.length; i++) {
      const l: EditorLinkLine = items[i];
      key += l.id + ',' + l.kind + ',' + l.x1 + ',' + l.y1 + ',' + l.x2 + ',' + l.y2 + ',' +
        (l.highlight ? '1' : '0') + ';';
    }
    return key;
  }

  /** 整张画布只在 lines 变化时清空重绘一次；线条数量通常个位数，开销可忽略。 */
  private redraw(): void {
    const ctx: CanvasRenderingContext2D = this.ctx;
    if (ctx.width <= 0 || ctx.height <= 0) {
      return;
    }
    const key: string = this.drawKey();
    if (key === this.lastDrawKey) {
      return;
    }
    this.lastDrawKey = key;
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
        ctx.strokeStyle = EditorLineLayer.COLOR_GUIDE;
      } else {
        ctx.setLineDash([4, 4]);
        ctx.lineWidth = l.highlight ? 1.6 : 1;
        ctx.globalAlpha = l.highlight ? 0.95 : 0.45;
        ctx.strokeStyle = l.highlight ? EditorLineLayer.COLOR_LINK_HIGHLIGHT : EditorLineLayer.COLOR_LINK_NORMAL;
      }
      ctx.stroke();
    }
    ctx.globalAlpha = 1;
  }
}
