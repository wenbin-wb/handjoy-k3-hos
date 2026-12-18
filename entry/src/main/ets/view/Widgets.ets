/**
 * 通用 UI 组件。
 * 规范：纯展示型小部件用全局 @Builder（性能优于自定义组件，符合 CodeLinter 建议）；
 * 只有需要插槽（@BuilderParam）或复杂交互/状态的才用 @Component。
 */

/**
 * 卡片容器（需要 @BuilderParam 插槽，必须为自定义组件）。
 * 用法：SectionCard({ title: '标题' }) { ...内容... }
 */
@Component
export struct SectionCard {
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @BuilderParam content: () => void = this.emptyContent;

  @Builder
  emptyContent(): void {
  }

  build() {
    Column({ space: 14 }) {
      if (this.title.length > 0) {
        Row() {
          Text(this.title)
            .fontSize($r('app.float.font_card_title'))
            .fontColor($r('app.color.text_primary'))
            .fontWeight(FontWeight.Bold)
          Blank()
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .fontWeight(FontWeight.Medium)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      this.content()
    }
    .width('100%')
    .padding($r('app.float.card_padding'))
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius($r('app.float.radius_card'))
    .border({ width: 1, color: $r('app.color.card_outline') })
  }
}

/**
 * 键值信息行。
 * 与 StatusChip 同理，用自定义组件 + @Prop 保证值会刷新
 * （否则回读成功后「A 套备份」一行会停留在进页面时的「无」）。
 */
@Component
export struct InfoRow {
  @Prop label: string = '';
  @Prop value: string = '';

  build() {
    Row() {
      Text(this.label)
        .fontSize($r('app.float.font_body'))
        .fontColor($r('app.color.text_secondary'))
      Blank()
      Text(this.value)
        .fontSize($r('app.float.font_body'))
        .fontColor($r('app.color.text_primary'))
        .fontWeight(FontWeight.Medium)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.End)
        .layoutWeight(1)
        .margin({ left: 18 })
    }
    .width('100%')
    .constraintSize({ minHeight: 36 })
    .alignItems(VerticalAlign.Center)
    .accessibilityText(`${this.label}：${this.value}`)
  }
}

/**
 * 状态徽标。
 * 必须是自定义组件而不是 @Builder：@Builder 的参数按值传递，状态变化后不会刷新
 * （表现为「已连接」后标题处仍显示「未连接」）。@Prop 让文字与颜色随调用方状态更新。
 */
@Component
export struct StatusChip {
  @Prop text: string = '';
  @Prop kind: number = 0;

  build() {
    Row({ space: 6 }) {
      Circle()
        .width(6)
        .height(6)
        .fill(statusChipColor(this.kind))
      Text(this.text)
        .fontSize($r('app.float.font_label'))
        .fontWeight(FontWeight.Medium)
        .fontColor(statusChipColor(this.kind))
        .maxLines(1)
    }
    .padding({ left: 10, right: 11, top: 6, bottom: 6 })
    .backgroundColor(statusChipBackground(this.kind))
    .borderRadius($r('app.float.radius_pill'))
    .accessibilityText(this.text)
  }
}

/** 徽标前景色 */
function statusChipColor(kind: number): ResourceColor {
  if (kind === 1) {
    return $r('app.color.success');
  }
  if (kind === 2) {
    return $r('app.color.warning');
  }
  if (kind === 3) {
    return $r('app.color.danger');
  }
  if (kind === 4) {
    return $r('app.color.brand_text');
  }
  return $r('app.color.text_secondary');
}

/** 徽标底色：同一语义色配浅色底，避免所有状态都挤在灰色胶囊里。 */
function statusChipBackground(kind: number): ResourceColor {
  if (kind === 1) {
    return $r('app.color.success_soft');
  }
  if (kind === 2) {
    return $r('app.color.warning_soft');
  }
  if (kind === 3) {
    return $r('app.color.danger_soft');
  }
  if (kind === 4) {
    return $r('app.color.brand_soft');
  }
  return $r('app.color.neutral_soft');
}

/**
 * 数值小块（鼠标/滚轮/摇杆/触摸板），输入测试页使用。
 * 必须是 @Component + @Prop：@Builder 的参数按值传递，数值变化后不会刷新（同 SegBtn 的坑）。
 */
@Component
export struct AxisItem {
  @Prop label: string = '';
  @Prop value: string = '';

  build() {
    Column({ space: 4 }) {
      Text(this.label)
        .fontSize($r('app.float.font_micro'))
        .fontColor($r('app.color.text_tertiary'))
        .fontWeight(FontWeight.Medium)
      Text(this.value)
        .fontSize($r('app.float.font_card_title'))
        .fontColor($r('app.color.text_primary'))
        .fontWeight(FontWeight.Medium)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .backgroundColor($r('app.color.bg_card_alt'))
    .borderRadius($r('app.float.radius_card_sm'))
  }
}

/** 键帽（纯展示，用 Builder） */
@Builder
export function KeyCap(label: string, pressed: boolean, wide: boolean) {
  Text(label)
    .fontSize($r('app.float.font_caption'))
    .fontWeight(FontWeight.Medium)
    .fontColor(pressed ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
    .textAlign(TextAlign.Center)
    .width(wide ? 54 : 38)
    .height(38)
    .backgroundColor(pressed ? $r('app.color.brand') : $r('app.color.bg_card_alt'))
    .borderRadius(9)
    .border({ width: 1, color: pressed ? $r('app.color.brand') : $r('app.color.card_outline') })
    .accessibilityText(`${label} ${pressed ? '按下' : ''}`)
}

/**
 * 操作块（含点击回调与启用态，属于交互组件，保留自定义组件；
 * 调用方需要 layoutWeight 时自行包一层 Row/Column）。
 */
@Component
export struct ActionTile {
  @Prop title: string = '';
  @Prop desc: string = '';
  @Prop isEnabled: boolean = true;
  @Prop primary: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Column({ space: 5 }) {
      Text(this.title)
        .fontSize($r('app.float.font_body'))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.primary && this.isEnabled ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
      if (this.desc.length > 0) {
        // 主色块上的说明文字色（#17/#30）：`action_primary_desc` 令牌（base/dark 同值），
        // 标题使用 `text_on_brand`（白）保证深色品牌底对比度 ≥3:1；不保留裸十六进制色值。
        Text(this.desc)
          .fontSize($r('app.float.font_caption'))
          .fontColor(this.primary && this.isEnabled ? $r('app.color.action_primary_desc') : $r('app.color.text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .constraintSize({ minHeight: 72 })
    .justifyContent(FlexAlign.Center)
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor(this.primary && this.isEnabled ? $r('app.color.brand') : $r('app.color.bg_card_alt'))
    .borderRadius($r('app.float.radius_card_sm'))
    .opacity(this.isEnabled ? 1 : 0.45)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .onClick(() => {
      if (this.isEnabled) {
        this.onTap();
      }
    })
    .accessibilityText(this.title + (this.desc.length > 0 ? '，' + this.desc : '') + (this.isEnabled ? '' : '，不可用'))
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityLevel('yes')
    .focusable(true)
    .tabIndex(0)
  }
}

/** 加载中提示（#27：统一 LoadingProgress + 文案，替代各页纯文字“正在读取…”） */
@Builder
export function LoadingRow(text: string) {
  Row({ space: 8 }) {
    LoadingProgress()
      .width(20)
      .height(20)
      .color($r('app.color.brand_text'))
    Text(text)
      .fontSize($r('app.float.font_caption'))
      .fontColor($r('app.color.text_tertiary'))
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
  }
  .width('100%')
  .justifyContent(FlexAlign.Center)
  .padding({ top: 12, bottom: 12 })
  .accessibilityText(text)
}

/** 空状态提示（纯展示，用 Builder） */
@Builder
export function EmptyTip(text: string) {
  Column() {
    Text(text)
      .fontSize($r('app.float.font_body'))
      .fontColor($r('app.color.text_tertiary'))
      .textAlign(TextAlign.Center)
  }
  .width('100%')
  .padding({ top: 24, bottom: 24 })
}
