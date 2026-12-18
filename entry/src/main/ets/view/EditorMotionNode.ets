/**
 * 画布单个摇杆节点（#33/#39）：渲染外观 + 平移/双指缩放手势，数据刷新走 @Observed/@ObjectLink。
 * 与 view/EditorKeyNode.ets 同构：父页 ForEach 使用稳定实例 id（mid），
 * 位置/尺寸等由父页 syncMotionStates() 写 @Observed 字段，拖拽一个摇杆不会重建其它摇杆节点。
 *
 * 稳定身份由父页按 XyMotion 对象引用分配（删除/重排时剩余对象引用不变 → id 不变；
 * 载入/预置/回读会整体换新对象 → 分配新 id 并重建，语义正确）。本组件不读写模型，
 * 手势只回调 mid + 累计偏移/缩放比例，坐标边界/删除区/选中下标仍由 EditorPage 处理。
 */
/** 摇杆默认边长（vp）；与 EditorPage.MOTION_SIZE_VP 同源 */
export const EDITOR_MOTION_SIZE_VP: number = 60;

/** 画布摇杆的视图状态（ArkUI V1 @Observed），字段由 EditorPage.syncMotionStates() 写入 */
@Observed
export class EditorMotionState {
  /** 稳定实例 id（父页按 XyMotion 对象引用分配，如 'mt-1'）；不随坐标/半径变化 */
  mid: string = '';
  /** 摇杆编号（1=左，决定 ls/rs 图标；XyMotion.motionId） */
  motionId: number = 0;
  /** 画布内中心坐标（vp，父页已按 canvasW/H 换算） */
  vpX: number = 0;
  vpY: number = 0;
  /** 显示直径（vp，= 2r 按屏幕短边换算；父页 motionSizeVpOf 计算） */
  sizeVp: number = EDITOR_MOTION_SIZE_VP;
}

/**
 * 单个摇杆节点。
 * 必须是 @Component + @ObjectLink（而非 @Builder）：ForEach 保留项不重跑 itemGenerator，
 * 字段变化要由 @Observed/@ObjectLink 驱动局部刷新（lint 性能提示在本场景不适用）。
 */
@Component
export struct EditorMotionNode {
  @ObjectLink state: EditorMotionState;
  onTapMotion: (mid: string) => void = (mid: string): void => {
  };
  onMotionPanStart: (mid: string) => void = (mid: string): void => {
  };
  onMotionPanUpdate: (mid: string, offsetX: number, offsetY: number) => void =
    (mid: string, offsetX: number, offsetY: number): void => {
    };
  onMotionPanCancel: (mid: string) => void = (mid: string): void => {
  };
  onMotionPanEnd: (mid: string) => void = (mid: string): void => {
  };
  onMotionPinchStart: (mid: string) => void = (mid: string): void => {
  };
  onMotionPinchUpdate: (mid: string, scale: number) => void = (mid: string, scale: number): void => {
  };

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Circle()
        .width('100%')
        .height('100%')
        .fill($r('app.color.editor_fill_scrim'))
        .stroke(Color.White)
        .strokeWidth(1)
        .strokeDashArray([1, 2])
      Image(this.state.motionId === 1 ? $r('app.media.ls_mode_normal') : $r('app.media.rs_mode_normal'))
        .width('82%')
        .height('82%')
        .objectFit(ImageFit.Contain)
        .draggable(false)
    }
    .width(this.state.sizeVp)
    .height(this.state.sizeVp)
    .position({
      x: this.state.vpX - this.state.sizeVp / 2,
      y: this.state.vpY - this.state.sizeVp / 2
    })
    .accessibilityText('摇杆控件：点击编辑，拖动移动，双指缩放半径')
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .onClick(() => {
      // 选中摇杆并打开它的设置（此前误设为方向盘的 id，会打开方向盘面板）
      this.onTapMotion(this.state.mid);
    })
    .gesture(
      // 平移与双指缩放并行（同方向盘：捏合改 r，视图大小随 r）
      GestureGroup(GestureMode.Parallel,
        PanGesture({ fingers: 1 })
          .onActionStart(() => {
            this.onMotionPanStart(this.state.mid);
          })
          .onActionUpdate((event: GestureEvent) => {
            this.onMotionPanUpdate(this.state.mid, event.offsetX, event.offsetY);
          })
          .onActionCancel(() => {
            this.onMotionPanCancel(this.state.mid);
          })
          .onActionEnd(() => {
            this.onMotionPanEnd(this.state.mid);
          }),
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.onMotionPinchStart(this.state.mid);
          })
          .onActionUpdate((event: GestureEvent) => {
            this.onMotionPinchUpdate(this.state.mid, event.scale);
          })
      )
    )
  }
}
