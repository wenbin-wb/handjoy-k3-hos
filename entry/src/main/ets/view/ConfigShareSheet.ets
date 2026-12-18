/**
 * 分享方案底部面板：系统分享 / 复制分享文本 / 复制 .d 原文 / 导出 .d 文件。
 * 只负责呈现与转发回调，文件系统、剪贴板与 ShareKit 调用由 PresetPage 负责。
 */
import { ListRow, UiButton } from './DesignComponents';
import { common } from '@kit.AbilityKit';
import { SafeAreaWatcher, SafeInsets } from './SafeArea';
import { AppLog } from '../common/AppLog';

// @Component + @Prop 必须保留：分享方案标题/元信息随当前选中方案变化，动作经回调交回 PresetPage。
@Component
export struct ConfigShareSheet {
  @Prop title: string = '';
  @Prop game: string = '';
  @Prop meta: string = '';
  @Prop sourceFormat: string = '';
  @Prop canExport: boolean = true;
  onClose: () => void = (): void => {
  };
  onSystemShare: () => void = (): void => {
  };
  onCopyMessage: () => void = (): void => {
  };
  onCopySource: () => void = (): void => {
  };
  onExportFile: () => void = (): void => {
  };
  /** #95：底部弹层不在 PageContainer 内 → 自监听窗口避让区（左右挖孔 + 底部导航条） */
  @State insetLeft: number = 0;
  @State insetRight: number = 0;
  @State insetBottom: number = 0;
  private safeWatcher: SafeAreaWatcher = new SafeAreaWatcher();

  aboutToAppear(): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.safeWatcher.start(ctx, (insets: SafeInsets): void => {
        this.insetLeft = insets.left;
        this.insetRight = insets.right;
        this.insetBottom = insets.bottom;
      }, (px: number): number => this.getUIContext().px2vp(px));
    } catch (e) {
      AppLog.warn('ui', '分享面板安全区初始化失败（保持原边距）', e);
    }
  }

  aboutToDisappear(): void {
    this.safeWatcher.stop();
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.overlay_scrim'))
        .onClick(() => {
          this.onClose();
        })

      Column() {
        Row() {
          Blank()
          Column()
            .width(36)
            .height(4)
            .backgroundColor($r('app.color.card_outline'))
            .borderRadius(2)
          Blank()
        }
        .width('100%')
        .padding({ top: 8, bottom: 8 })

        Row({ space: 12 }) {
          Column({ space: 4 }) {
            Text('分享方案')
              .fontSize($r('app.float.font_section'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text(this.game.length > 0 ? `${this.title} · ${this.game}` : this.title)
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.meta.length > 0) {
              Text(this.meta)
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.text_tertiary'))
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize($r('app.float.font_section'))
              .fontColor([$r('app.color.text_secondary')])
          }
          .width($r('app.float.touch_min'))
          .height($r('app.float.touch_min'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            this.onClose();
          })
          .accessibilityText('关闭分享面板')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilityLevel('yes')
          .focusable(true)
          .tabIndex(0)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        Column() {
          ListRow({
            icon: $r('sys.symbol.share'),
            label: '发送给好友',
            caption: '通过系统分享发送给微信、文件传输助手等',
            onTap: (): void => {
              this.onSystemShare();
            }
          })
          Divider().color($r('app.color.divider'))
          ListRow({
            icon: $r('sys.symbol.doc_text'),
            label: '复制分享文本',
            caption: '对方在本应用「导入 / 接收配置」粘贴即可识别',
            onTap: (): void => {
              this.onCopyMessage();
            }
          })
          Divider().color($r('app.color.divider'))
          ListRow({
            icon: $r('sys.symbol.doc_text'),
            label: '复制 .d 原文',
            caption: this.sourceFormat.length > 0 ? `与安卓原版文件格式一致（${this.sourceFormat}）`
              : '与安卓原版 .d 文件格式一致',
            onTap: (): void => {
              this.onCopySource();
            }
          })
          Divider().color($r('app.color.divider'))
          ListRow({
            icon: $r('sys.symbol.arrow_down_to_line'),
            label: '导出为 .d 文件',
            caption: '保存为 .d 文本文件，便于备份或发给好友',
            trailing: this.canExport ? '' : '不可用',
            onTap: (): void => {
              if (this.canExport) {
                this.onExportFile();
              }
            }
          })
        }
        .width('100%')
        .margin({ top: 12 })
        .padding({ left: 4, right: 4 })
        .backgroundColor($r('app.color.bg_card_alt'))
        .borderRadius($r('app.float.radius_card_sm'))

        UiButton({
          label: '取消',
          kind: 1,
          onTap: (): void => {
            this.onClose();
          }
        })
          .margin({ top: 12 })
      }
      .width('100%')
      .constraintSize({ maxWidth: 720 })
      .padding({
        left: 16 + this.insetLeft,
        right: 16 + this.insetRight,
        bottom: 20 + this.insetBottom,
        top: 4
      })
      .backgroundColor($r('app.color.bg_card'))
      .borderRadius({ topLeft: 20, topRight: 20, bottomLeft: 0, bottomRight: 0 })
      .onClick(() => {
        // 阻止点击面板内部时穿透到遮罩
      })
    }
    .width('100%')
    .height('100%')
  }
}
