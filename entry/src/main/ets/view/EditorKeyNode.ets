/**
 * 画布单个普通按键节点（#33/#39）：渲染外观 + 拖拽手势，数据刷新走 @Observed/@ObjectLink。
 *
 * 为什么需要这个组件：
 * - 官方《ForEach：循环渲染》明确：键值相同的「保留项」不会重新执行 itemGenerator，itemGenerator 里
 *   读到的普通字段变化不会触发更新；数据项自身的嵌套属性变化也观察不到（V1 @State 只观察第一层）。
 * - 官方《@Observed 和 @ObjectLink 装饰器》的 Object Array 示例：父组件 @State 数组持有 @Observed 实例，
 *   ForEach 用稳定键，子组件用 @ObjectLink 接收该实例；修改实例属性时只通知对应子组件刷新。
 * 因此这里用视图层 @Observed 状态（不放 protocol/EditModel.ets：该文件被 Node 自检用 TS 直接转译，
 * @Observed 会生成运行期装饰器引用导致自检报错）承载渲染字段，父页保持稳定键 ctrl.uid。
 *
 * 职责边界：
 * - 本组件只负责把状态画出来 + 把点击/拖拽手势转成回调，不读写 EditControl，也不做坐标换算/删除判定；
 *   这些仍留在 EditorPage（按 uid 查当前 mapping，避免映射被替换后闭包持有旧对象）。
 */
import { HjKeyCode } from '../protocol/HjKeyEvent';

/** 普通按键在画布上的边长（vp）；与 EditorPage.KEY_SIZE_VP 同源 */
export const EDITOR_KEY_SIZE_VP: number = 40;

/** 与 Android DragViewKey.getTheme().l 一一对应的按键背景图（资源名见原实现） */
export function editorKeyImage(type: number): Resource {
  switch (type) {
    case 7:
      return $r('app.media.single_key_mode_freq_click');
    case 8:
      return $r('app.media.single_key_mode_divide');
    case 10:
      return $r('app.media.single_key_mode_pop_win_down');
    case 13:
      return $r('app.media.single_key_mode_vision');
    case 17:
      return $r('app.media.single_key_mode_press_click');
    case 23:
      return $r('app.media.single_key_mode_record_macro');
    default:
      return $r('app.media.single_key_mode_normal');
  }
}

/** 键名显示（键码 0 = 未绑定） */
export function editorKeyName(code: number): string {
  if (code === 0) {
    return '未绑定';
  }
  return HjKeyCode.nameOf(code);
}

/**
 * 画布普通按键的视图状态（ArkUI V1 @Observed）。
 * 所有字段都由 EditorPage.syncKeyStates() 从 EditControl + 页面选择/捕获状态写入；
 * 子组件通过 @ObjectLink 观察，任一字段变化只刷新该按键节点。
 */
@Observed
export class EditorKeyState {
  /** 稳定键（= EditControl.uid，不参与删除/重排/拖拽变化） */
  uid: string = '';
  /** 按键类型（决定背景图） */
  type: number = 1;
  /** 内部键码（决定键名文字） */
  keyRaw: number = 0;
  /** 画布内中心坐标（vp，已由父页按 canvasW/H 换算） */
  vpX: number = 0;
  vpY: number = 0;
  /** 是否当前选中（scale 1.15） */
  selected: boolean = false;
  /** 物理按下反馈（opacity 0.5，DragViewItem.b(boolean)） */
  pressed: boolean = false;
  /** 选中且处于「等待按键捕获」态（opacity 0.7） */
  capturing: boolean = false;
  /** #200：待设置键（keyRaw=0 的占位键）→ 画布上显示「?」，等按一个键来定 */
  pending: boolean = false;
  /** 隐藏：被选中且面板打开（飞向徽标位）或 type8 母键（只显示分身） */
  hidden: boolean = false;
}

/**
 * 单个按键节点。
 * 必须是 @Component + @ObjectLink（而非 @Builder）：官方 ForEach 对保留项不重跑 itemGenerator，
 * @Builder 的参数按值传递也无法在字段变化时刷新；lint 的 avoid-overusing-custom-component-check
 * 性能提示在本场景不适用（每个按键需要独立观察自己的 @Observed 状态，是稳定 key 刷新的前提）。
 * @ObjectLink state 由父页 ForEach（稳定 key=uid）传入；回调由父页绑定，参数只带 uid。
 */
@Component
export struct EditorKeyNode {
  @ObjectLink state: EditorKeyState;
  onTapKey: (uid: string) => void = (uid: string): void => {
  };
  onKeyPanStart: (uid: string) => void = (uid: string): void => {
  };
  onKeyPanUpdate: (uid: string, offsetX: number, offsetY: number) => void =
    (uid: string, offsetX: number, offsetY: number): void => {
    };
  onKeyPanCancel: (uid: string) => void = (uid: string): void => {
  };
  onKeyPanEnd: (uid: string) => void = (uid: string): void => {
  };

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Image(editorKeyImage(this.state.type))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .draggable(false)
      Text(this.state.pending ? '?' : editorKeyName(this.state.keyRaw))
        // #183：10fp 白字叠在 50% 黑底图（alpha 128）上最差约 3.95:1；抬到 11fp 并加深色文字阴影提升可读性
        .fontSize(11)
        .fontColor(Color.White)
        .fontWeight(FontWeight.Bold)
        .textShadow({ radius: 3, color: $r('app.color.editor_toolbar_bg'), offsetX: 0, offsetY: 1 })
        .maxLines(1)
        .textAlign(TextAlign.Center)
    }
    .width(EDITOR_KEY_SIZE_VP)
    .height(EDITOR_KEY_SIZE_VP)
    // #183：视觉尺寸保持 40vp（与安卓 dp 尺寸/画布中心坐标一致），仅把可点热区向四周各扩 2vp 到 44vp 触控基线
    .responseRegion({ x: -2, y: -2, width: 44, height: 44 })
    // 按下反馈（DragViewItem.b(boolean)：物理按下 alpha 0.5，编辑时实时可见）
    .opacity(this.state.pressed ? 0.5 : (this.state.capturing ? 0.7 : 1))
    .scale({ x: this.state.selected ? 1.15 : 1, y: this.state.selected ? 1.15 : 1 })
    .position({
      x: this.state.vpX - EDITOR_KEY_SIZE_VP / 2,
      y: this.state.vpY - EDITOR_KEY_SIZE_VP / 2
    })
    // 面板打开期间该按键「飞」到了面板徽标位：原画布位置不再显示（安卓是同一个视图被移动）；
    // 分身模式下母键隐藏，画面上只有分身（原版 DragViewContainer.java:1525 setVisibility(8)，
    // 数据保留在母键里，切回其它类型即恢复）
    .visibility(this.state.hidden ? Visibility.None : Visibility.Visible)
    .accessibilityText('按键 ' + (this.state.pending ? '待设置问号键' : editorKeyName(this.state.keyRaw)) +
      '，点击编辑，拖动移动')
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .onClick(() => {
      this.onTapKey(this.state.uid);
    })
    .gesture(
      PanGesture({ fingers: 1 })
        .onActionStart(() => {
          this.onKeyPanStart(this.state.uid);
        })
        .onActionUpdate((event: GestureEvent) => {
          this.onKeyPanUpdate(this.state.uid, event.offsetX, event.offsetY);
        })
        .onActionCancel(() => {
          this.onKeyPanCancel(this.state.uid);
        })
        .onActionEnd(() => {
          this.onKeyPanEnd(this.state.uid);
        })
    )
  }
}
