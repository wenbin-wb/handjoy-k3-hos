/**
 * 画布单个子触点节点（#33/#39）：分身模式（type8）的分身点 + 一键两击（type10）的蓝色松开点。
 * 与 EditorKeyNode / EditorMotionNode 同构：父页 ForEach 使用稳定 uid（SubPointCollector 按底层
 * XyPoint/控件对象引用分配），位置/标签等由父页 syncSubPointStates() 写 @Observed 字段。
 *
 * 本组件只负责渲染 + 把手势回调给父页（参数只有稳定 uid）；拖拽写回、删除区判定、
 * 删空转普通点击等业务仍在 EditorPage（按 uid 查当前状态/模型，避免闭包持旧对象）。
 */
import { EDITOR_KEY_SIZE_VP } from './EditorKeyNode';

/** 画布子触点的视图状态（ArkUI V1 @Observed），字段由 EditorPage.syncSubPointStates() 写入 */
@Observed
export class EditorSubPointState {
  /** 稳定实例 uid（SubPoint.uid；同一底层触点对象跨 tick 不变，见 editor/EditorSubPoints.ets） */
  uid: string = '';
  /** 母键 uid（点击分身/松开会打开母键设置；拖拽时父页据此查当前控件） */
  ctrlUid: string = '';
  /** true = 一键两击的蓝色「松开点」；false = type8 分身点 */
  blue: boolean = false;
  /** 当前在母键 points 中的下标（分身用；蓝色松开点为 -1）；父页据此定位写回，不依赖 uid 编码 */
  pointIndex: number = -1;
  /** 分身显示文字 = 母键键名（蓝色点固定显示「松」，不用此字段） */
  label: string = '';
  /** 画布内中心坐标（vp，父页已按 canvasW/H 与当前点坐标换算） */
  vpX: number = 0;
  vpY: number = 0;
}

/**
 * 单个子触点节点。
 * 必须是 @Component + @ObjectLink（而非 @Builder）：ForEach 保留项不重跑 itemGenerator，
 * 位置/标签变化要由 @Observed/@ObjectLink 驱动局部刷新（lint 性能提示在本场景不适用）。
 */
@Component
export struct EditorSubPointNode {
  @ObjectLink state: EditorSubPointState;
  onTapSubPoint: (uid: string) => void = (uid: string): void => {
  };
  onSubPanStart: (uid: string) => void = (uid: string): void => {
  };
  onSubPanUpdate: (uid: string, offsetX: number, offsetY: number) => void =
    (uid: string, offsetX: number, offsetY: number): void => {
    };
  onSubPanCancel: (uid: string) => void = (uid: string): void => {
  };
  onSubPanEnd: (uid: string) => void = (uid: string): void => {
  };

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.state.blue) {
        Circle()
          .width('100%')
          .height('100%')
          .fill($r('app.color.editor_point_fill'))
          .stroke(Color.Blue)
          .strokeWidth(1.5)
        Text('松')
          .fontSize(10)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Bold)
      } else {
        // 分身外观 = 专属图 single_key_mode_divide（原版 DragViewKeyDivide.a(int) 强制用它，
        // 不是母键的图）；文字 = 母键键名（setFirstKey：getTheme().j = 母键键码）
        Image($r('app.media.single_key_mode_divide'))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .draggable(false)
        Text(this.state.label)
          .fontSize(10)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Bold)
          .maxLines(1)
          .textAlign(TextAlign.Center)
      }
    }
    .width(EDITOR_KEY_SIZE_VP)
    .height(EDITOR_KEY_SIZE_VP)
    .position({
      x: this.state.vpX - EDITOR_KEY_SIZE_VP / 2,
      y: this.state.vpY - EDITOR_KEY_SIZE_VP / 2
    })
    .gesture(
      PanGesture({ fingers: 1 })
        .onActionStart(() => {
          this.onSubPanStart(this.state.uid);
        })
        .onActionUpdate((event: GestureEvent) => {
          this.onSubPanUpdate(this.state.uid, event.offsetX, event.offsetY);
        })
        .onActionCancel(() => {
          this.onSubPanCancel(this.state.uid);
        })
        .onActionEnd(() => {
          this.onSubPanEnd(this.state.uid);
        })
    )
    .accessibilityText(this.state.blue ? '松开点：拖动移动，拖到删除图标删除' : '分身触点：拖动移动，拖到删除图标删除')
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .onClick(() => {
      // 点击分身 = 打开母键的设置面板（原版 Container.c():250-253 把 Divide 转成 parent 再开面板；
      // DragViewKeyDivide 没有覆盖单击）。分身删除只有拖到删除图标一种方式。
      // 面板文案「点击分身即可删除分身」描述的是游戏里的分身概念，不是编辑操作。
      this.onTapSubPoint(this.state.uid);
    })
  }
}
