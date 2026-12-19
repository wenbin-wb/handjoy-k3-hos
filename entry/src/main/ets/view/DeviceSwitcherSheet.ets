/**
 * 首页「切换设备」底部面板：把蓝牙设备与 USB 幽眼并列，只做展示与回调转发。
 * 状态来自 Index 的 HjSession/YouyanSession 快照；具体扫描、进入设备页、进入 USB 页由 Index 处理。
 * 保留 @Component + @Prop：连接/检测状态变化时面板必须刷新。
 */
import { IconBadge, UiButton } from './DesignComponents';
import { StatusChip } from './Widgets';
import { rssiLabel } from './DeviceArt';
import { common } from '@kit.AbilityKit';
import { SafeAreaWatcher, SafeInsets } from './SafeArea';
import { AppLog } from '../common/AppLog';
import { HjScanItem } from '../ble/HjBleCentral';

@Component
export struct DeviceSwitcherSheet {
  @Prop bleConnected: boolean = false;
  @Prop bleScanning: boolean = false;
  @Prop bleConnecting: boolean = false;
  @Prop bleDeviceName: string = '';
  @Prop bleRssi: number = 0;
  /** #108：扫描结果列表（由 Index 透传 hub.scanResult()，与首页同一份数据） */
  @Prop scanItems: Array<HjScanItem> = [];
  /** 最近一次扫描自动停止时发现的设备数（-1 = 还没扫过） */
  @Prop bleScanHit: number = -1;
  @Prop usbConnected: boolean = false;
  @Prop usbConnecting: boolean = false;
  @Prop usbHasAccessory: boolean = false;
  @Prop usbModel: string = '';
  @Prop usbError: string = '';
  /** 当前 active 的连接方式（0 无 / 1 蓝牙 / 2 USB） */
  @Prop activeKind: number = 0;
  onClose: () => void = (): void => {
  };
  onOpenBleInfo: () => void = (): void => {
  };
  onScanBle: () => void = (): void => {
  };
  onOpenUsb: () => void = (): void => {
  };
  /** #178：非当前设备卡的显式「设为当前设备」——只切换 active，留在面板并刷新 chip/toast */
  onSetActiveBle: () => void = (): void => {
  };
  onSetActiveUsb: () => void = (): void => {
  };
  /** #108：扫描结果行点「连接」——面板保持打开，连接/切换确认由调用方处理 */
  onConnectScan: (item: HjScanItem) => void = (): void => {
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
      AppLog.warn('ui', '切换设备面板安全区初始化失败（保持原边距）', e);
    }
  }

  aboutToDisappear(): void {
    this.safeWatcher.stop();
  }

  private bleTitle(): string {
    if (this.bleConnected) {
      return this.bleDeviceName.length > 0 ? this.bleDeviceName : 'HandJoy 蓝牙设备';
    }
    if (this.bleConnecting) {
      return '正在连接…';
    }
    return this.bleScanning ? '正在扫描附近设备…' : '未连接';
  }

  private bleCaption(): string {
    if (this.bleConnected) {
      const rssi: string = this.bleRssi !== 0 ? ' · ' + rssiLabel(this.bleRssi) : '';
      return '蓝牙直连已连接' + rssi + '，点「设备信息」查看详情。';
    }
    if (this.bleConnecting) {
      return '正在连接蓝牙设备，请稍候…';
    }
    if (this.bleScanning) {
      return '正在扫描附近的蓝牙设备…点按钮可停止扫描。';
    }
    return '尚未连接；可扫描附近的 K3 等蓝牙设备。';
  }

  private usbTitle(): string {
    if (!this.usbConnected && !this.usbHasAccessory) {
      return '未检测到设备';
    }
    return this.usbModel.length > 0 ? this.usbModel : 'USB 幽眼';
  }

  private usbCaption(): string {
    let text: string = '未检测到 USB 幽眼。插入数据线后会自动出现在这里。';
    if (this.usbConnected) {
      text = 'USB 直连已连接，进入设备设置可调节压枪、工作间隔并写入配置。';
    } else if (this.usbConnecting) {
      text = '正在连接 USB 幽眼，请稍候…';
    } else if (this.usbHasAccessory) {
      text = `已自动识别 ${this.usbTitle()}，点下方按钮完成授权与连接。`;
    }
    if (this.usbError.length > 0) {
      text += ' ' + this.usbError;
    }
    return text;
  }

  private usbActionKind(): number {
    if (this.usbConnected) {
      return 1;
    }
    return this.usbHasAccessory ? 0 : 3;
  }

  private bleScanLabel(): string {
    if (this.bleScanning) {
      return '停止扫描';
    }
    return '扫描附近的蓝牙设备';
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
          Column()
            .width(36)
            .height(4)
            .backgroundColor($r('app.color.card_outline'))
            .borderRadius(2)
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 6, bottom: 4 })

        Row({ space: 8 }) {
          Column({ space: 3 }) {
            Text('切换设备')
              .fontSize($r('app.float.font_metric'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text('蓝牙与 USB 设备都在这里；USB 插入后自动识别。')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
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
          .focusable(true)
          .tabIndex(0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.onClose();
          })
          .accessibilityText('关闭切换设备')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ bottom: 12 })

        Scroll() {
          Column({ space: 12 }) {
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                IconBadge({ icon: $r('sys.symbol.bluetooth'), tone: 2, badgeSize: 40 })
                Column({ space: 2 }) {
                  Text('蓝牙')
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_tertiary'))
                  Text(this.bleTitle())
                    .fontSize($r('app.float.font_card_title'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                if (this.bleConnected) {
                  StatusChip({ text: this.activeKind === 1 ? '当前设备' : '已连接', kind: this.activeKind === 1 ? 4 : 1 })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Text(this.bleCaption())
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.text_secondary'))
                .lineHeight(19)
                .width('100%')

              if (this.bleConnected && this.activeKind !== 1) {
                UiButton({
                  label: '设为当前设备',
                  kind: 0,
                  showIcon: true,
                  icon: $r('sys.symbol.checkmark_circle'),
                  onTap: (): void => {
                    this.onSetActiveBle();
                  }
                })
              }
              if (!(this.bleConnected && this.activeKind !== 1)) {
              UiButton({
                label: this.bleConnected ? '设备信息'
                  : (this.bleConnecting ? '正在连接…' : this.bleScanLabel()),
                kind: this.bleConnected || this.bleScanning || this.bleConnecting ? 1 : 0,
                isEnabled: !this.bleConnecting,
                showIcon: this.bleConnected,
                icon: this.bleConnected ? $r('sys.symbol.gearshape') : $r('sys.symbol.bluetooth'),
                onTap: (): void => {
                  if (this.bleConnected) {
                    this.onOpenBleInfo();
                  } else {
                    this.onScanBle();
                  }
                }
              })
              }
              if (this.bleConnected) {
                // #108：已连接蓝牙时也能扫描并切到另一台蓝牙设备（此前面板只有「设备信息」没有扫描入口）
                UiButton({
                  label: this.bleScanLabel(),
                  kind: 1,
                  showIcon: true,
                  icon: $r('sys.symbol.bluetooth'),
                  isEnabled: !this.bleConnecting,
                  onTap: (): void => {
                    this.onScanBle();
                  }
                })
              }

              // #108：扫描状态与结果直接由本面板承接（USB 已连接 / 蓝牙已连接时也可扫描、点选连接）
              if (this.bleScanning) {
                Text(`正在扫描附近设备… 已发现 ${this.scanItems.length} 台`)
                  .fontSize($r('app.float.font_caption'))
                  .fontColor($r('app.color.text_secondary'))
                  .width('100%')
              }
              if (this.scanItems.length > 0) {
                Column({ space: 6 }) {
                  ForEach(this.scanItems, (item: HjScanItem) => {
                    Row({ space: 10 }) {
                      Column({ space: 2 }) {
                        Text(item.name.length > 0 ? item.name : '未命名设备')
                          .fontSize($r('app.float.font_body'))
                          .fontWeight(item.isHj ? FontWeight.Medium : FontWeight.Normal)
                          .fontColor(item.isHj ? $r('app.color.brand_text') : $r('app.color.text_primary'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(`${item.rssi} dBm` + (item.model.length > 0 ? ` · ${item.model}` : ''))
                          .fontSize($r('app.float.font_caption'))
                          .fontColor($r('app.color.text_tertiary'))
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)

                      Text('连接')
                        .fontSize($r('app.float.font_caption'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.brand_text'))
                        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                        .backgroundColor($r('app.color.brand_soft'))
                        .borderRadius($r('app.float.radius_button'))
                        .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
                        .focusable(true)
                        .tabIndex(0)
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                        .onClick(() => {
                          this.onConnectScan(item);
                        })
                        .accessibilityText(`连接 ${item.name.length > 0 ? item.name : '该蓝牙设备'}`)
                        .accessibilityRole(AccessibilityRoleType.BUTTON)
                    }
                    .width('100%')
                    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                    .backgroundColor($r('app.color.bg_card_alt'))
                    .borderRadius($r('app.float.radius_card_sm'))
                  }, (item: HjScanItem) => item.deviceId)
                }
                .width('100%')
              } else if (!this.bleScanning && this.bleScanHit >= 0) {
                Text('没有搜索到设备：请确认键盘在附近、已开机，且没有被其他手机连接。')
                  .fontSize($r('app.float.font_caption'))
                  .fontColor($r('app.color.text_secondary'))
                  .lineHeight(19)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius($r('app.float.radius_card'))
            .border({ width: 1, color: $r('app.color.card_outline') })

            Column({ space: 10 }) {
              Row({ space: 10 }) {
                IconBadge({ icon: $r('sys.symbol.link'), tone: 2, badgeSize: 40 })
                Column({ space: 2 }) {
                  Text('USB 幽眼')
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_tertiary'))
                  Text(this.usbTitle())
                    .fontSize($r('app.float.font_card_title'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                if (this.usbConnected) {
                  StatusChip({ text: this.activeKind === 2 ? '当前设备' : '已连接', kind: this.activeKind === 2 ? 4 : 1 })
                } else if (this.usbHasAccessory) {
                  StatusChip({ text: '已检测到', kind: 4 })
                } else if (this.usbConnecting) {
                  StatusChip({ text: '正在连接', kind: 2 })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Text(this.usbCaption())
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.text_secondary'))
                .lineHeight(19)
                .width('100%')

              if (this.usbConnected && this.activeKind !== 2) {
                UiButton({
                  label: '设为当前设备',
                  kind: 0,
                  showIcon: true,
                  icon: $r('sys.symbol.checkmark_circle'),
                  onTap: (): void => {
                    this.onSetActiveUsb();
                  }
                })
              }
              if (!(this.usbConnected && this.activeKind !== 2)) {
              UiButton({
                label: this.usbConnected ? '设备设置'
                  : (this.usbConnecting ? '正在连接 USB 幽眼…'
                    : (this.usbHasAccessory ? '连接 USB 幽眼' : '重新检测 USB')),
                kind: this.usbConnected ? 1 : this.usbActionKind(),
                isEnabled: !this.usbConnecting,
                showIcon: false,
                onTap: (): void => {
                  this.onOpenUsb();
                }
              })
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius($r('app.float.radius_card'))
            .border({ width: 1, color: $r('app.color.card_outline') })
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: '74%' })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .constraintSize({ maxWidth: 720, maxHeight: '90%' })
      .padding({
        left: 20 + this.insetLeft,
        right: 20 + this.insetRight,
        top: 4,
        bottom: 20 + this.insetBottom
      })
      .backgroundColor($r('app.color.bg_page'))
      .borderRadius({ topLeft: 20, topRight: 20 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
  }
}
