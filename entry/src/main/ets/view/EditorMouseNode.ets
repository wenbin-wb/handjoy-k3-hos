/**
 * 画布视角（鼠标）节点（#17 拆分；沿用 #33/#39 的 @Observed/@ObjectLink 模式）：
 * 渲染外观（虚线圈 + 鼠标图标）+ 平移手势；状态由 EditorPage.syncMouseStates() 写入 @Observed 字段，
 * 子组件不读父页整包 @State，也不依赖 renderTick。
 *
 * 视角是单例控件（mapping.mouse 最多一个），不存在 ForEach 稳定 key 问题；
 * 是否显示由父页 `if (mousePresent)` 控制（原实现 mouse===null 时不渲染节点）。
 * 本组件只做渲染 + 把点击/手势回调给父页；坐标换算、clamp、删除区判定仍在 EditorPage。
 */

/** 视角节点边长（vp，固定 55；drag_dor_view_width/height = 55dp，与方向盘同尺寸） */
export const EDITOR_MOUSE_SIZE_VP: number = 55;

/** 画布视角的视图状态（ArkUI V1 @Observed），字段由 EditorPage.syncMouseStates() 写入 */
@Observed
export class EditorMouseState {
  /** 画布内中心坐标（vp，父页已按 canvasW/H 与 centerX/centerY 换算） */
  vpX: number = 0;
  vpY: number = 0;
}

/**
 * 单个视角节点。
 * 必须是 @Component + @ObjectLink（而非 @Builder）：位置字段由父页 mutate @Observed 实例驱动，
 * 需要独立观察并在字段变化时局部刷新（lint 的 avoid-overusing-custom-component-check 在本场景不适用）。
 */
@Component
export struct EditorMouseNode {
  @ObjectLink state: EditorMouseState;
  onTapMouse: () => void = (): void => {
  };
  onMousePanStart: () => void = (): void => {
  };
  onMousePanUpdate: (offsetX: number, offsetY: number) => void =
    (offsetX: number, offsetY: number): void => {
    };
  onMousePanCancel: () => void = (): void => {
  };
  onMousePanEnd: () => void = (): void => {
  };

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 背景 = drag_item_key_r_bg.xml（半透明黑圆 + 1dp 白色虚线描边）
      Circle()
        .width(EDITOR_MOUSE_SIZE_VP)
        .height(EDITOR_MOUSE_SIZE_VP)
        .fill($r('app.color.editor_fill_scrim'))
        .stroke(Color.White)
        .strokeWidth(1)
        .strokeDashArray([1, 2])
      // 图标 = DragViewMouse 的 getTheme().m（icon_shubiao）
      Image($r('app.media.icon_shubiao'))
        .width('82%')
        .height('82%')
        .objectFit(ImageFit.Contain)
        .draggable(false)
    }
    .width(EDITOR_MOUSE_SIZE_VP)
    .height(EDITOR_MOUSE_SIZE_VP)
    .position({
      x: this.state.vpX - EDITOR_MOUSE_SIZE_VP / 2,
      y: this.state.vpY - EDITOR_MOUSE_SIZE_VP / 2
    })
    .accessibilityText('视角控件：点击编辑，拖动移动')
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .onClick(() => {
      this.onTapMouse();
    })
    .gesture(
      PanGesture({ fingers: 1 })
        .onActionStart(() => {
          this.onMousePanStart();
        })
        .onActionUpdate((event: GestureEvent) => {
          this.onMousePanUpdate(event.offsetX, event.offsetY);
        })
        .onActionCancel(() => {
          this.onMousePanCancel();
        })
        .onActionEnd(() => {
          this.onMousePanEnd();
        })
    )
  }
}
