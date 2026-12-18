/**
 * 去除“AI 概念稿”感后的通用控件：只保留真实产品需要的分组行、分段选择、按钮与图标徽章。
 * 颜色、圆角、间距、字号全部取自资源令牌，不在组件内写色值。
 */

/**
 * 图标徽章：tone 0=品牌浅底，1=透明（供品牌实底上使用），2=中性底。
 * 保留 @Component + @Prop，保证图标/色调随父组件状态刷新。
 */
@Component
export struct IconBadge {
  @Prop icon: Resource = $r('sys.symbol.keyboard');
  @Prop tone: number = 0;
  @Prop badgeSize: number = 40;

  build() {
    Stack() {
      SymbolGlyph(this.icon)
        .fontSize(this.badgeSize * 0.5)
        .fontColor([this.tone === 1 ? $r('app.color.text_on_brand') :
          (this.tone === 2 ? $r('app.color.text_secondary') : $r('app.color.brand_text'))])
    }
    .width(this.badgeSize)
    .height(this.badgeSize)
    .backgroundColor(this.tone === 1 ? $r('app.color.editor_transparent') :
      (this.tone === 2 ? $r('app.color.neutral_soft') : $r('app.color.brand_soft')))
    .borderRadius(this.badgeSize * 0.30)
  }
}

/**
 * 分组列表中的普通入口行：中性图标 + 标题 + 一句说明 + 右侧箭头。
 * 需要 @Prop 刷新与点击回调，因此保留 @Component。
 */
@Component
export struct ListRow {
  @Prop icon: Resource = $r('sys.symbol.chevron_right');
  @Prop label: string = '';
  @Prop caption: string = '';
  @Prop trailing: string = '';
  @Prop showIcon: boolean = true;
  onTap: () => void = (): void => {
  };

  build() {
    Row({ space: 12 }) {
      if (this.showIcon) {
        IconBadge({ icon: this.icon, tone: 2, badgeSize: 38 })
      }
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize($r('app.float.font_body'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.caption.length > 0) {
          Text(this.caption)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .lineHeight(18)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.trailing.length > 0) {
        Text(this.trailing)
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
      }
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize($r('app.float.font_card_title'))
        .fontColor([$r('app.color.text_tertiary')])
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding({ top: 8, bottom: 8, left: 2, right: 2 })
    .alignItems(VerticalAlign.Center)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .onClick(() => {
      this.onTap();
    })
    .accessibilityText(`${this.label}${this.caption.length > 0 ? '，' + this.caption : ''}`)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityLevel('yes')
    .focusable(true)
    .tabIndex(0)
  }
}

/**
 * 分段选择：用于颜色模式、预设页签等二/三项切换，选中态使用实体滑块而不是全色块。
 * 需要 @Prop 选项/选中项与变更回调，保留 @Component。
 */
@Component
export struct SegmentedControl {
  @Prop options: Array<string> = [];
  @Prop selected: number = 0;
  onSelect: (index: number) => void = (index: number): void => {
  };

  build() {
    Row({ space: 2 }) {
      ForEach(this.options, (label: string, index: number) => {
        Text(label)
          .fontSize($r('app.float.font_caption'))
          .fontWeight(this.selected === index ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.selected === index ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .height($r('app.float.touch_sm'))
          .backgroundColor(this.selected === index ? $r('app.color.segment_thumb') : $r('app.color.editor_transparent'))
          .borderRadius(10)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            if (this.selected !== index) {
              this.onSelect(index);
            }
          })
          .accessibilityText(`${label}${this.selected === index ? '，已选中' : ''}`)
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilitySelected(this.selected === index)
          .accessibilityLevel('yes')
          .focusable(true)
          .tabIndex(0)
      }, (label: string, index: number) => `${index}-${label}`)
    }
    .width('100%')
    .padding(3)
    .backgroundColor($r('app.color.segment_track'))
    .borderRadius($r('app.float.radius_button'))
  }
}

/**
 * 统一按钮。kind: 0=主操作（品牌实底），1=次操作（中性底），2=危险/退出，3=文字按钮。
 * 交互控件采用自定义组件以便外部使用 layoutWeight；@Prop 保证禁用/重命名态刷新。
 */
@Component
export struct UiButton {
  @Prop label: string = '';
  @Prop kind: number = 0;
  @Prop isEnabled: boolean = true;
  @Prop showIcon: boolean = false;
  @Prop icon: Resource = $r('sys.symbol.arrow_right');
  onTap: () => void = (): void => {
  };

  private foreground(): ResourceColor {
    if (this.kind === 0) {
      return $r('app.color.text_on_brand');
    }
    if (this.kind === 2) {
      return $r('app.color.danger');
    }
    if (this.kind === 3) {
      return $r('app.color.brand_text');
    }
    return $r('app.color.text_primary');
  }

  build() {
    Row({ space: 8 }) {
      if (this.showIcon) {
        SymbolGlyph(this.icon)
          .fontSize($r('app.float.font_section'))
          .fontColor([this.foreground()])
      }
      Text(this.label)
        .fontSize($r('app.float.font_button'))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.foreground())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height($r('app.float.touch_min'))
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .padding({ left: 14, right: 14 })
    .backgroundColor(this.kind === 0 ? $r('app.color.brand') :
      (this.kind === 3 ? $r('app.color.editor_transparent') :
        (this.kind === 2 ? $r('app.color.danger_soft') : $r('app.color.btn_secondary_bg'))))
    .borderRadius($r('app.float.radius_button'))
    .border({
      width: this.kind === 1 ? 1 : 0,
      color: this.kind === 1 ? $r('app.color.card_outline') : $r('app.color.editor_transparent')
    })
    .opacity(this.isEnabled ? 1 : 0.42)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
    .onClick(() => {
      if (this.isEnabled) {
        this.onTap();
      }
    })
    .accessibilityText(`${this.label}${this.isEnabled ? '' : '，不可用'}`)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityLevel('yes')
    .focusable(true)
    .tabIndex(0)
  }
}
