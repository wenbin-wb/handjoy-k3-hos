/**
 * 编辑器空画布「3 步对齐」新手引导卡（#86）。
 *
 * - 由 EditorPage 在「尚未导入游戏截图 && 未点过不再提示」时显示在画布中央；
 * - 纯展示：两个动作经 EditorGuideCardParams 回调交回页面（选择相册截图 → 既有 PhotoViewPicker 导入流程，
 *   不再提示 → 由 EntryAbility 启动时绑定 PersistentStorage，跨重启有效）；
 * - 用全局 @Builder 而不是 @Component：无本地状态，避免新增自定义组件 lint 性能提示。
 * - 位置/安全区由页面包装层负责；这里只渲染卡片本体。
 */
export class EditorGuideCardParams {
  /** USB 幽眼：没有「配置 1 / 配置 2」，引导文案改「发送到 USB 幽眼」 */
  usbMode: boolean = false;
  /** 点「选择相册截图」：页面调用既有 importBackground() */
  onPick: () => void = (): void => {
  };
  /** 点「不再提示」：页面写 AppStorage（已绑定 PersistentStorage） */
  onDismiss: () => void = (): void => {
  };
}

@Builder
export function EditorGuideCard(p: EditorGuideCardParams) {
  Column({ space: 8 }) {
    Row() {
      Text('3 步对齐你的游戏按键')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.editor_text_primary'))
        .layoutWeight(1)
      Text('不再提示')
        .fontSize(12)
        .fontColor($r('app.color.editor_text_soft'))
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: $r('app.float.touch_min') })
        .textAlign(TextAlign.Center)
        .backgroundColor($r('app.color.editor_button_bg'))
        .borderRadius(8)
        .accessibilityText('不再提示：以后不再显示对齐引导')
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onClick(() => {
          p.onDismiss();
        })
    }
    .width('100%')

    Text('① 打开游戏，在训练场或对局里用系统截一张屏。')
      .fontSize(13)
      .fontColor($r('app.color.editor_text_primary'))
      .width('100%')
    Text('② 点顶部工具栏的图片按钮，选刚才那张截图。')
      .fontSize(13)
      .fontColor($r('app.color.editor_text_primary'))
      .width('100%')
    Text('③ 把按键圆圈拖到游戏按钮上方（可用顶部透明度滑杆看清底层），点「保存 / 更多 → ' +
      (p.usbMode ? '发送到 USB 幽眼' : '保存到键盘 · 配置 1（常用 / 自动）') + '」，再直接切回游戏就能开玩。')
      .fontSize(13)
      .fontColor($r('app.color.editor_text_primary'))
      .width('100%')
    Text('提示：拖按键时，顶部设备徽标会变成「拖到这里删除」，拖上去松手即可删除。')
      .fontSize(11)
      .fontColor($r('app.color.editor_text_tertiary'))
      .width('100%')

    Row({ space: 12 }) {
      Button('选择相册截图')
        .height($r('app.float.touch_min'))
        .fontSize(13)
        .backgroundColor($r('app.color.editor_accent'))
        .fontColor(Color.White)
        .accessibilityText('选择相册截图，直接导入为对齐背景')
        .onClick(() => {
          p.onPick();
        })
      Text('已导入截图后本卡片会自动消失')
        .fontSize(11)
        .fontColor($r('app.color.editor_text_tertiary'))
        .layoutWeight(1)
        .maxLines(2)
    }
    .width('100%')
  }
  .width('68%')
  .constraintSize({ minWidth: 360, maxWidth: 640 })
  .padding({ left: 18, right: 18, top: 14, bottom: 14 })
  // 半透明深色卡片（editor_toolbar_bg 本身带透明度），描边用高亮色让入口更显眼
  .backgroundColor($r('app.color.editor_toolbar_bg'))
  .borderRadius(14)
  .border({ width: 1, color: $r('app.color.editor_highlight') })
}

/**
 * #180：已有控件的配置（复制微调 / 本地存档 / 设备回读）在未导入截图时显示的轻量提示条。
 * 不冻结画布、不阻挡拖拽；只占底部一条，带「导入截图 / 不再提示」两个可点入口。
 */
@Builder
export function EditorGuideBanner(p: EditorGuideCardParams) {
  Row({ space: 8 }) {
    Text('还没导入对齐截图：可继续编辑；点图片按钮导入后更容易对准。')
      .fontSize(11)
      .fontColor($r('app.color.editor_text_primary'))
      .layoutWeight(1)
      .maxLines(2)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
    Button('导入截图')
      .height($r('app.float.touch_min'))
      .fontSize(11)
      .backgroundColor($r('app.color.editor_accent'))
      .fontColor(Color.White)
      .accessibilityText('导入对齐截图')
      .onClick(() => {
        p.onPick();
      })
    Text('不再提示')
      .fontSize(11)
      .fontColor($r('app.color.editor_text_soft'))
      .padding({ left: 8, right: 8 })
      .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: $r('app.float.touch_min') })
      .textAlign(TextAlign.Center)
      .accessibilityText('不再提示对齐引导')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onClick(() => {
        p.onDismiss();
      })
  }
  .width('100%')
  .constraintSize({ maxWidth: 640 })
  .padding({ left: 12, right: 4, top: 2, bottom: 2 })
  .backgroundColor($r('app.color.editor_toolbar_bg'))
  .borderRadius(10)
  .border({ width: 1, color: $r('app.color.editor_divider') })
}
