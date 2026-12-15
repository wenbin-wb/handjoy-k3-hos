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
      .fontColor(this.on ? $r('app.color.editor_accent') : Color.White)
      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .backgroundColor(this.on ? $r('app.color.editor_seg_on_bg') : $r('app.color.editor_seg_off_bg'))
      .borderRadius(8)
      .border({ width: 1, color: this.on ? $r('app.color.editor_accent') : $r('app.color.editor_button_border') })
      .onClick(() => {
        this.onTap();
      })
  }
}

/** 方向盘十字表格的格子（原版 up/left/down/right_key_denoter，格内只显示键名） */
@Component
export struct DirKeyCell {
  @Prop keyName: string = '';
  onTap: () => void = (): void => {};

  build() {
    Text(this.keyName)
      .fontSize(12)
      .fontColor(Color.White)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(56)
      .backgroundColor($r('app.color.editor_button_alt_bg'))
      .borderRadius(8)
      .border({ width: 1, color: $r('app.color.editor_button_border') })
      .onClick(() => {
        this.onTap();
      })
  }
}
