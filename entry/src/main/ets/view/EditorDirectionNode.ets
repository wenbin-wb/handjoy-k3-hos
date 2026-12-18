/**
 * 画布方向盘节点（#17 拆分；沿用 #33/#39 的 @Observed/@ObjectLink 模式）：
 * 渲染外观（虚线圈 + 四方向箭头图标）+ 平移/双指缩放手势；状态由 EditorPage.syncDirectionStates()
 * 写入 @Observed 字段，子组件不读父页整包 @State，也不依赖 renderTick。
 *
 * 方向盘是单例控件（mapping.direction 最多一个），不存在 ForEach 稳定 key 问题；
 * 是否显示由父页 `if (directionPresent)` 控制（原实现 direction===null 时不渲染节点）。
 * 本组件只做渲染 + 把点击/手势回调给父页；坐标换算、clamp、删除区判定、pinch 清
 * hasRDevice/rDevice 等业务仍在 EditorPage（按当前 mapping 判断，避免闭包持旧对象）。
 */

/** 方向盘默认边长（vp）；与 EditorPage.DOR_SIZE_VP 同源（drag_dor_view_width/height = 55dp） */
export const EDITOR_DIRECTION_SIZE_VP: number = 55;

/** 画布方向盘的视图状态（ArkUI V1 @Observed），字段由 EditorPage.syncDirectionStates() 写入 */
@Observed
export class EditorDirectionState {
  /** 画布内中心坐标（vp，父页已按 canvasW/H 与 centerX/centerY 换算） */
  vpX: number = 0;
  vpY: number = 0;
  /** 显示直径（vp，= 2r 按屏幕短边换算；父页 dirSizeVp 计算，r<=0 回退 55） */
  sizeVp: number = EDITOR_DIRECTION_SIZE_VP;
}

/**
 * 单个方向盘节点。
 * 必须是 @Component + @ObjectLink（而非 @Builder）：位置/尺寸字段由父页 mutate @Observed 实例驱动，
 * 需要独立观察并在字段变化时局部刷新（lint 的 avoid-overusing-custom-component-check 在本场景不适用）。
 */
@Component
export struct EditorDirectionNode {
  @ObjectLink state: EditorDirectionState;
  onTapDirection: () => void = (): void => {
  };
  onDirectionPanStart: () => void = (): void => {
  };
  onDirectionPanUpdate: (offsetX: number, offsetY: number) => void =
    (offsetX: number, offsetY: number): void => {
    };
  onDirectionPanCancel: () => void = (): void => {
  };
  onDirectionPanEnd: () => void = (): void => {
  };
  onDirectionPinchStart: () => void = (): void => {
  };
  onDirectionPinchUpdate: (scale: number) => void = (scale: number): void => {
  };

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 背景 = drag_item_key_r_bg.xml（半透明黑圆 + 1dp 白色虚线描边）
      Circle()
        .width('100%')
        .height('100%')
        .fill($r('app.color.editor_fill_scrim'))
        .stroke(Color.White)
        .strokeWidth(1)
        .strokeDashArray([1, 2])
      // 图标 = DragViewDor 的 getTheme().m（icon_shangxiazuoyou_gao）
      Image($r('app.media.icon_shangxiazuoyou_gao'))
        .width('78%')
        .height('78%')
        .objectFit(ImageFit.Contain)
        .draggable(false)
    }
    .width(this.state.sizeVp)
    .height(this.state.sizeVp)
    .position({
      x: this.state.vpX - this.state.sizeVp / 2,
      y: this.state.vpY - this.state.sizeVp / 2
    })
    .accessibilityText('方向盘控件：点击编辑，拖动移动，双指缩放半径')
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .onClick(() => {
      this.onTapDirection();
    })
    .gesture(
      // 平移与双指缩放并行（安卓：拖动 + 双指放大调半径，drag_view_config_direction_basic_setting
      // 「方向键，可在映射界面双指放大」；缩放即改 r，视图大小随 r）
      GestureGroup(GestureMode.Parallel,
        PanGesture({ fingers: 1 })
          .onActionStart(() => {
            this.onDirectionPanStart();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.onDirectionPanUpdate(event.offsetX, event.offsetY);
          })
          .onActionCancel(() => {
            this.onDirectionPanCancel();
          })
          .onActionEnd(() => {
            this.onDirectionPanEnd();
          }),
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.onDirectionPinchStart();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.onDirectionPinchUpdate(event.scale);
          })
      )
    )
  }
}
