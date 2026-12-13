/**
 * 应用主框架：Navigation 路由宿主 + 首页。
 * 规范：Navigation + NavPathStack 多页路由（官方推荐），响应式断点适配手机/平板/2in1，
 * 首启隐私声明，全量资源化字符串/颜色。
 */
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { HjSession, ConnSnapshot, HjListener, InputRow } from '../ble/HjSession';
import { HjScanItem, HjProtoGen } from '../ble/HjBleCentral';
import { AppConst, RouteName } from '../common/AppConst';
import { SettingsStore } from '../common/SettingsStore';
import { PermissionUtil, PermState } from '../common/PermissionUtil';
import { AppLog } from '../common/AppLog';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { DeviceCapabilities } from '../common/DeviceCapability';
import { SectionCard, InfoRow, StatusChip, ActionTile, EmptyTip } from '../view/Widgets';
import { DevicePage } from './DevicePage';
import { InputPage } from './InputPage';
import { PresetPage } from './PresetPage';
import { MappingPage } from './MappingPage';
import { EditorPage } from './EditorPage';
import { DiagnosePage } from './DiagnosePage';
import { SettingsPage } from './SettingsPage';

@Entry
@Component
struct Index {
  pathStack: NavPathStack = new NavPathStack();
  @State tier: number = ScreenTier.COMPACT;
  @State snap: ConnSnapshot = new ConnSnapshot();
  @State scanItems: Array<HjScanItem> = [];
  @State privacyVisible: boolean = false;
  @State privacyAgreed: boolean = false;
  /** 蓝牙权限：PermState.UNKNOWN/GRANTED/DENIED */
  @State permState: number = PermState.UNKNOWN;

  private session: HjSession = HjSession.get();
  private listener: HjListener = new HjListener();

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.session.init();
    this.listener.onState = (s: ConnSnapshot): void => {
      this.snap = s;
    };
    this.listener.onScan = (items: Array<HjScanItem>): void => {
      this.scanItems = items;
    };
    this.listener.onError = (msg: string): void => {
      this.toast(msg);
    };
    this.session.addListener(this.listener);
    this.snap = this.session.snapshot();
    this.scanItems = this.session.scanResult;

    // 首启隐私声明
    this.privacyAgreed = SettingsStore.getPrivacyAgreed();
    this.privacyVisible = !this.privacyAgreed;

    // 已同意隐私后：查询蓝牙权限（未授权则等待用户点扫描时申请）
    if (this.privacyAgreed) {
      this.refreshPermission();
    }
  }

  /** 查询当前蓝牙权限状态 */
  private refreshPermission(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.permState = PermissionUtil.isGranted(ctx) ? PermState.GRANTED : PermState.DENIED;
  }

  /** 申请蓝牙权限（用户主动触发或首次扫描前） */
  private async askPermission(): Promise<boolean> {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ok: boolean = await PermissionUtil.request(ctx);
    this.permState = ok ? PermState.GRANTED : PermState.DENIED;
    if (!ok) {
      this.toast('未授予蓝牙权限：请到 设置 → 应用 → 权限 中开启');
    }
    return ok;
  }

  aboutToDisappear(): void {
    this.session.removeListener(this.listener);
  }

  onPageShow(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    // 从系统设置返回或权限刚授予时，刷新权限状态
    if (this.privacyAgreed) {
      this.refreshPermission();
    }
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2000 });
    } catch (e) {
      AppLog.warn('ui', msg);
    }
  }

  @Builder
  destBuilder(name: string): void {
    if (name === RouteName.DEVICE) {
      DevicePage()
    } else if (name === RouteName.INPUT) {
      InputPage()
    } else if (name === RouteName.PRESET) {
      PresetPage()
    } else if (name === RouteName.MAPPING) {
      MappingPage()
    } else if (name === RouteName.EDITOR) {
      EditorPage()
    } else if (name === RouteName.DIAGNOSE) {
      DiagnosePage()
    } else if (name === RouteName.SETTINGS) {
      SettingsPage()
    }
  }

  build() {
    Stack() {
      Navigation(this.pathStack) {
        this.homeContent()
      }
      .navDestination(this.destBuilder)
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .backgroundColor($r('app.color.bg_page'))
      .width('100%')
      .height('100%')

      if (this.privacyVisible) {
        this.privacySheet()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_page'))
  }

  // ---------------- 首页 ----------------

  @Builder
  homeContent(): void {
    Column() {
      this.header()
      Scroll() {
        Column({ space: BreakpointUtil.gutter(this.tier) }) {
          this.connectionCard()
          this.quickEntryCard()
          if (this.scanItems.length > 0 && !this.snap.connected) {
            this.scanCard()
          }
          this.capabilityCard()
          this.hintCard()
        }
        .width('100%')
        .constraintSize({ maxWidth: BreakpointUtil.contentMaxWidth(this.tier) })
        .padding({
          left: BreakpointUtil.pagePadding(this.tier),
          right: BreakpointUtil.pagePadding(this.tier),
          top: 4,
          bottom: 24
        })
      }
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  header(): void {
    Row() {
      Column({ space: 2 }) {
        Text($r('app.string.app_title'))
          .fontSize($r('app.float.font_title'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Row({ space: 6 }) {
          StatusChip({ text: this.snap.connected ? '已连接' : (this.snap.connecting ? '连接中' : '未连接'), kind: this.snap.connected ? 1 : (this.snap.connecting ? 2 : 0) })
          if (this.snap.connected) {
            Text(this.snap.protoText())
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
        }
      }
      .alignItems(HorizontalAlign.Start)

      Blank()
      Text($r('app.string.nav_settings'))
        .fontSize(13)
        .fontColor($r('app.color.brand'))
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .constraintSize({ minHeight: $r('app.float.touch_min') })
        .onClick(() => {
          this.pathStack.pushPath({ name: RouteName.SETTINGS });
        })
        .accessibilityText('打开设置')
    }
    .width('100%')
    .padding({
      left: BreakpointUtil.pagePadding(this.tier),
      right: BreakpointUtil.pagePadding(this.tier),
      top: 14,
      bottom: 10
    })
  }

  @Builder
  connectionCard(): void {
    SectionCard({ title: '连接状态' }) {
      Column({ space: 10 }) {
        Row() {
          Column({ space: 3 }) {
            Text(this.snap.connected ? (this.snap.deviceName.length > 0 ? this.snap.deviceName : 'HandJoy 设备') : '未连接设备')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(this.snap.connected
              ? `信号 ${this.snap.rssi} dBm`
              : '连上后可以看设备信息、试试按键、配置映射')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          if (this.snap.connected) {
            StatusChip({ text: this.snap.protoText(), kind: 4 })
          }
        }
        .width('100%')

        Row({ space: 10 }) {
          ActionTile({
            title: this.snap.scanning ? '停止扫描' : '扫描设备',
            desc: this.snap.scanning ? '正在搜索附近的键盘'
              : (this.permState === PermState.GRANTED ? '搜索附近的 HandJoy 键盘' : '需要蓝牙权限'),
            primary: !this.snap.connected,
            isEnabled: this.snap.scanning || this.permState === PermState.GRANTED,
            onTap: (): void => {
              if (this.snap.scanning) {
                this.session.stopScan();
                return;
              }
              if (this.permState !== PermState.GRANTED) {
                this.askPermission();
                return;
              }
              this.session.scan();
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: this.snap.connected ? '断开连接' : '自动重连',
            desc: this.snap.connected ? '释放当前连接' : (this.snap.deviceId.length > 0 ? '重连上次设备' : '暂无上次设备'),
            isEnabled: this.snap.connected || this.snap.deviceId.length > 0,
            onTap: (): void => {
              if (this.snap.connected) {
                this.session.disconnect();
              } else if (this.snap.deviceId.length > 0) {
                this.session.connect(this.snap.deviceId, this.snap.deviceName);
              }
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        Row({ space: 8 }) {
          StatusChip({
            text: this.permState === PermState.GRANTED ? '蓝牙权限已授予' :
              (this.permState === PermState.UNKNOWN ? '蓝牙权限未知' : '蓝牙权限未授予'),
            kind: this.permState === PermState.GRANTED ? 1 : 2
          })
          Blank()
          Text(this.permState === PermState.GRANTED ? '重新申请' : '申请权限')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.askPermission();
            })
            .accessibilityText('申请或重新申请蓝牙权限')
        }
        .width('100%')

        if (this.snap.statusText.length > 0) {
          Text(this.snap.statusText)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
        if (this.snap.errorText.length > 0) {
          Text(this.snap.errorText)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.danger'))
            .width('100%')
            .padding(8)
            .backgroundColor($r('app.color.chip_bg'))
            .borderRadius($r('app.float.radius_chip'))
        }
      }
      .width('100%')
    }
  }

  @Builder
  quickEntryCard(): void {
    // 按「玩家想做什么」组织，而不是按模块平铺：
    // 最常用的是「调按键位置」，放主位；其次是换预设、查按键反应；读写备份/设备信息/诊断收在「更多」。
    SectionCard({ title: '我要…' }) {
      Column({ space: 10 }) {
        ActionTile({
          title: '调按键位置',
          desc: '导入游戏截图，对着画面摆键位，再存进键盘',
          primary: true,
          onTap: (): void => {
            this.pathStack.pushPath({ name: RouteName.EDITOR });
          }
        })
          .width('100%')

        Row({ space: 10 }) {
          ActionTile({
            title: '用官方预设',
            desc: '现成的键位方案，直接存',
            onTap: (): void => {
              this.pathStack.pushPath({ name: RouteName.PRESET });
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '检查按键反应',
            desc: '按一下，看有没有反应',
            onTap: (): void => {
              this.pathStack.pushPath({ name: RouteName.INPUT });
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        Divider().color($r('app.color.divider'))

        Grid() {
          GridItem() {
            ActionTile({
              title: '键盘设置与备份',
              desc: '读取 / 保存 / 备份映射',
              onTap: (): void => {
                this.pathStack.pushPath({ name: RouteName.MAPPING });
              }
            })
          }

          GridItem() {
            ActionTile({
              title: '设备详情',
              desc: '型号、固件、序列号',
              onTap: (): void => {
                this.pathStack.pushPath({ name: RouteName.DEVICE });
              }
            })
          }

          GridItem() {
            ActionTile({
              title: '诊断',
              desc: '检查功能、导出日志',
              onTap: (): void => {
                this.pathStack.pushPath({ name: RouteName.DIAGNOSE });
              }
            })
          }
        }
        .columnsTemplate(this.tier === ScreenTier.COMPACT ? '1fr 1fr' : '1fr 1fr 1fr')
        .columnsGap(10)
        .rowsGap(10)
        .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  scanCard(): void {
    SectionCard({ title: '附近设备', subtitle: `${this.scanItems.length} 个` }) {
      Column({ space: 8 }) {
        ForEach(this.scanItems, (item: HjScanItem) => {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(item.name.length > 0 ? item.name : '未命名设备')
                .fontSize(14)
                .fontColor(item.isHj ? $r('app.color.brand') : $r('app.color.text_primary'))
              Text(`${item.deviceId} · ${item.rssi} dBm${item.model.length > 0 ? ' · ' + item.model : ''}`)
                .fontSize(10)
                .fontColor($r('app.color.text_tertiary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text('连接')
              .fontSize(12)
              .fontColor($r('app.color.brand'))
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .onClick(() => {
                SettingsStore.saveLastDevice(item.deviceId, item.name);
                this.session.connect(item.deviceId, item.name);
              })
              .accessibilityText(`连接 ${item.name}`)
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
        }, (item: HjScanItem) => item.deviceId)
      }
      .width('100%')
    }
  }

  @Builder
  capabilityCard(): void {
    SectionCard({ title: '当前设备能力' }) {
      Column({ space: 6 }) {
        InfoRow({ label: '设备型号', value: this.snap.capability.label })
        InfoRow({ label: this.snap.developerMode ? '协议代际' : '设备版本', value: this.snap.protoText() })
        InfoRow({ label: '触摸板模式', value: this.snap.capability.supportsPadType ? '支持' : '不支持' })
        InfoRow({ label: '键位槽', value: this.snap.capability.supportsKeymapSlot ? '支持' : '不支持' })
        InfoRow({ label: '切换键盘/鼠标模式', value: this.snap.capability.supportsConnectType ? '支持' : '不支持' })
        if (this.snap.capability.note.length > 0) {
          Text(this.snap.capability.note)
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  hintCard(): void {
    SectionCard({ title: '如何让键盘恢复可用' }) {
      Column({ space: 6 }) {
        Text('1. 连接设备后，在「设备」页点「切换为 HID 模式」；')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
        Text('2. 断开连接，到 系统设置 → 蓝牙 配对设备；')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
        Text('3. 配对后即为标准蓝牙键盘/鼠标，可输入文字与操作界面。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
        Text('说明：鸿蒙不允许第三方应用把触摸注入其它应用，因此原安卓版的「按键映射成游戏触摸」无法在手机端复刻。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .margin({ top: 4 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  // ---------------- 隐私声明 ----------------

  @Builder
  privacySheet(): void {
    Column() {
      Column({ space: 12 }) {
        Text($r('app.string.privacy_title'))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text($r('app.string.privacy_content'))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .lineHeight(19)
        Row({ space: 10 }) {
          Button($r('app.string.privacy_exit'))
            .layoutWeight(1)
            .height($r('app.float.touch_min'))
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_secondary'))
            .onClick(() => {
              const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
              ctx.terminateSelf();
            })
          Button($r('app.string.privacy_agree'))
            .layoutWeight(1)
            .height($r('app.float.touch_min'))
            .backgroundColor($r('app.color.brand'))
            .fontColor(Color.White)
            .onClick(() => {
              SettingsStore.setPrivacyAgreed(true);
              this.privacyAgreed = true;
              this.privacyVisible = false;
              this.askPermission();
            })
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxWidth: 560 })
      .padding(20)
      .backgroundColor($r('app.color.bg_card'))
      .borderRadius($r('app.float.radius_card'))
      .margin({ left: 24, right: 24 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.overlay_scrim'))
  }
}
