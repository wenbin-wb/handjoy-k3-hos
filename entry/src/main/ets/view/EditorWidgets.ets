/**
 * 编辑器专用通用控件（从 EditorPage 收归到 view/）。
 * 规范：需要 @Prop 响应式刷新或交互回调的控件必须用 @Component；
 *       @Builder 参数按值传递，状态变化后高亮不会刷新。
 *       颜色统一走 editor_* 令牌（支持浅色/深色与跟随系统）。
 */

/**
 * 设置面板的三态/两态按钮（原版 SuperTextView）。
 * 必须是 @Component + @Prop：@Builder 的参数按值传递，状态变化后高亮不会刷新
 * （本会话已两次踩这个坑：StatusChip/InfoRow 与此同因改过一次）。
 */
@Component
export struct SegBtn {
  @Prop label: string = '';
  @Prop on: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(12)
      // #64：选中态改 accent 底 + 白字（对比度 5.46:1），不再用 60% 白底蓝字（2.16:1）
      .fontColor(this.on ? $r('app.color.text_on_brand') : $r('app.color.editor_text_primary'))
      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .constraintSize({ minHeight: $r('app.float.touch_min') })
      .backgroundColor(this.on ? $r('app.color.editor_accent') : $r('app.color.editor_seg_off_bg'))
      .borderRadius(8)
      .border({ width: 1, color: this.on ? $r('app.color.editor_accent') : $r('app.color.editor_button_border') })
      .accessibilityText(this.label + (this.on ? '，已选中' : ''))
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilitySelected(this.on)
      .onClick(() => {
        this.onTap();
      })
  }
}

/** 方向盘十字表格的格子（原版 up/left/down/right_key_denoter，格内只显示键名） */
@Component
export struct DirKeyCell {
  @Prop keyName: string = '';
  /** #61：正在等待按键捕获（高亮并显示「等待按键…」） */
  @Prop expecting: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.expecting ? '等待按键…' : this.keyName)
      .fontSize(12)
      .fontColor(this.expecting ? $r('app.color.text_on_brand') : $r('app.color.editor_text_primary'))
      .fontWeight(this.expecting ? FontWeight.Bold : FontWeight.Normal)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(56)
      .backgroundColor(this.expecting ? $r('app.color.editor_accent') : $r('app.color.editor_button_alt_bg'))
      .borderRadius(8)
      .border({ width: 1, color: this.expecting ? $r('app.color.editor_accent') : $r('app.color.editor_button_border') })
      .accessibilityText(this.expecting ? '等待按键' : ('方向键 ' + this.keyName))
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilitySelected(this.expecting)
      .onClick(() => {
        this.onTap();
      })
  }
}
