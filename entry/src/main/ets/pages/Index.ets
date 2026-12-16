/**
 * 应用主框架：Navigation 路由宿主 + 首页。
 * 规范：Navigation + NavPathStack 多页路由（官方推荐），响应式断点适配手机/平板，
 * 首启隐私声明，全量资源化字符串/颜色。
 */
import { common } from '@kit.AbilityKit';
import { HjSession, ConnSnapshot, HjListener } from '../ble/HjSession';
import { HjScanItem } from '../ble/HjBleCentral';
import { RouteName , AppConst} from '../common/AppConst';
import { SettingsStore } from '../common/SettingsStore';
import { PermissionUtil, PermState } from '../common/PermissionUtil';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, StatusChip, ActionTile } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';
import { AppLog } from '../common/AppLog';
import { DevicePage } from './DevicePage';
import { InputPage } from './InputPage';
import { PresetPage } from './PresetPage';
import { EditorPage } from './EditorPage';
import { DiagnosePage } from './DiagnosePage';
import { SettingsPage } from './SettingsPage';
import { AboutPage } from './AboutPage';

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
  /** 最近一次连接/扫描错误（#25：蓝牙未开等给出持续引导而非一闪而过的 toast） */
  @State lastError: string = '';

  private session: HjSession = HjSession.get();
  private listener: HjListener = new HjListener();

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.session.init();
    this.listener.onState = (s: ConnSnapshot): void => {
      this.snap = s;
      // #75③：HjSession 在连接成功/手动断开/新一轮扫描时清空 state.errorText 并广播；
      // 首页的持久错误卡片（lastError）随之清掉，避免旧错误残留。
      if (s.connected || s.errorText.length === 0) {
        this.lastError = '';
      }
      // #78：设置页重置后 HjSession.setDeveloperMode(false) 会广播状态；不依赖 Index.onPageShow
      this.syncFromSettings();
    };
    this.listener.onScan = (items: Array<HjScanItem>): void => {
      this.scanItems = items;
    };
    this.listener.onError = (msg: string, err?: Object): void => {
      if (err !== undefined) {
        AppLog.warn('ui', `会话错误：${msg}`, err);
      }
      this.lastError = msg;
      showToast(this.getUIContext(), msg, AppConst.TOAST_LONG_MS);
    };
    this.session.addListener(this.listener);
    this.snap = this.session.snapshot();
    // #56：上次设备由 ConnSnapshot.lastDeviceId/lastDeviceName 提供（HjSession.init 从偏好灌入），
    // 不再在首页就地改写 snap.deviceId 的冷启动补丁。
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
      showToast(this.getUIContext(), '未授予蓝牙权限：请到 设置 → 应用 → 权限 中开启', AppConst.TOAST_DEFAULT_MS);
    }
    return ok;
  }

  aboutToDisappear(): void {
    this.session.removeListener(this.listener);
  }

  /**
   * #78：同步首页依赖的偏好状态（隐私同意/版式/权限）。
   * NavDestination 返回首页时 @Entry 的 onPageShow 可能不触发（SDK：onPageShow 是 router 页面生命周期），
   * 因此 listener.onState 里也调用本方法（重置时 HjSession.setDeveloperMode(false) 会广播状态）。
   * onPageShow 仍保留，兼容真机上会触发的场景（例如从系统设置返回）。
   */
  private syncFromSettings(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    const agreed: boolean = SettingsStore.getPrivacyAgreed();
    if (agreed !== this.privacyAgreed) {
      this.privacyAgreed = agreed;
      this.privacyVisible = !agreed;
      if (!agreed) {
        // 重置后旧错误提示不应继续留在首页
        this.lastError = '';
      }
    }
    if (this.privacyAgreed) {
      this.refreshPermission();
    }
  }

  onPageShow(): void {
    this.syncFromSettings();
  }

  @Builder
  destBuilder(name: string): void {
    if (name === RouteName.DEVICE) {
      DevicePage()
    } else if (name === RouteName.INPUT) {
      InputPage()
    } else if (name === RouteName.PRESET) {
      PresetPage()
    } else if (name === RouteName.EDITOR) {
      EditorPage()
    } else if (name === RouteName.DIAGNOSE) {
      DiagnosePage()
    } else if (name === RouteName.SETTINGS) {
      SettingsPage()
    } else if (name === RouteName.ABOUT) {
      AboutPage()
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

  // ---------------- 首页（对齐安卓 DeviceSelectActivity：标题 + 设备列表，连接后进键位设置） ----------------

  @Builder
  homeContent(): void {
    Column() {
      this.header()
      // 首页列表要占满 header 下方剩余空间，必须用 layoutWeight(1)；
      // 而官方限制「尾随闭包场景下自定义组件不支持通用属性」，故这里改用命名插槽 +
      // 箭头函数调用父组件 @Builder（箭头保留父组件 this，状态变化能刷新，见 @BuilderParam 文档正例）。
      PageContainer({
        tier: this.tier,
        topPadding: 4,
        content: (): void => {
          this.homeList()
        }
      })
        .width('100%')
        .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }

  /** 首页滚动区内容（放在 @Builder 里供 PageContainer 插槽复用，保留父组件 this） */
  @Builder
  homeList(): void {
    // 安卓主界面只有一条标题（device_select_title：「请选择您当前使用的设备」）
    Text('请选择您当前使用的设备')
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_primary'))
      .width('100%')

    // 未连接：连接操作 + 权限 + 状态
    if (!this.snap.connected) {
      this.connectCard()
    }
    // 扫描结果（安卓主界面主体就是设备列表）。
    // 渲染条件要同时覆盖「找到了」和「扫完一个都没找到」两种情况，否则空态永不求值
    // （复核高危项）。列表此时只含 HandJoy 设备（HjBleCentral.publishScanList 已过滤）。
    if (!this.snap.connected && (this.scanItems.length > 0 || this.snap.scanHit >= 0)) {
      this.scanCard()
    }
    // 已连接：设备 + 大入口「键位设置」+ 次级入口（安卓连接后即进键位设置）
    if (this.snap.connected) {
      this.connectedCard()
    }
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
        .fontColor($r('app.color.brand_text'))
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .constraintSize({ minHeight: $r('app.float.touch_min') })
        .onClick(() => {
          this.pathStack.pushPath({ name: RouteName.SETTINGS });
        })
        .accessibilityText('打开设置')
        .accessibilityRole(AccessibilityRoleType.BUTTON)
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
  connectCard(): void {
    SectionCard({ title: '连接' }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          ActionTile({
            title: this.snap.connecting ? '取消连接' : (this.snap.scanning ? '停止扫描' : '扫描设备'),
            desc: this.snap.connecting ? `正在连接 ${this.snap.deviceName.length > 0 ? this.snap.deviceName : '设备'}…`
              : (this.snap.scanning ? `正在搜索附近的键盘（已发现 ${this.scanItems.length} 台，约 8 秒后结束）`
                : (this.permState === PermState.GRANTED ? '搜索附近的 HandJoy 键盘' : '需要蓝牙权限')),
            primary: true,
            // #40：未授权时也要可点——点击后先拉起权限申请；旧实现 isEnabled=false 把授权分支变成死代码
            isEnabled: true,
            onTap: (): void => {
              if (this.snap.connecting) {
                // #25：连接中可直接取消，不必干等 15s 超时
                this.session.disconnect();
                return;
              }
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
            title: '自动重连',
            desc: this.snap.lastDeviceId.length > 0 ? '重连上次设备' : '暂无上次设备',
            isEnabled: this.snap.lastDeviceId.length > 0,
            onTap: (): void => {
              this.session.connect(this.snap.lastDeviceId, this.snap.lastDeviceName);
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        // #82-4：iOS 侧提示外设拨到苹果端；鸿蒙走安卓/通用 HID，反向提醒勿拨苹果端
        Text('请确保 K3 开关在安卓/通用端，勿拨至苹果端。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')

        if (this.lastError.length > 0) {
          Column({ space: 3 }) {
            Text(this.lastError)
              .fontSize(10)
              .fontColor($r('app.color.danger'))
              .width('100%')
            if (this.lastError.indexOf('蓝牙未开启') >= 0 || this.lastError.indexOf('2900003') >= 0) {
              Text('请到 系统设置 → 蓝牙 打开蓝牙后回到本页重试；若已开启仍失败，可点「重新申请」检查权限。')
                .fontSize(10)
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
            }
          }
          .width('100%')
          .padding(8)
          .backgroundColor($r('app.color.bg_card_alt'))
          .borderRadius($r('app.float.radius_chip'))
        }

        Row({ space: 8 }) {
          StatusChip({
            text: this.permState === PermState.GRANTED ? '蓝牙权限已授予' :
              (this.permState === PermState.UNKNOWN ? '蓝牙权限未知' : '蓝牙权限未授予'),
            kind: this.permState === PermState.GRANTED ? 1 : 2
          })
          Blank()
          // 设备测试不依赖连接（演示回放无需硬件），未连接时也要能进
          Text('设备测试')
            .fontSize(11)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.pathStack.pushPath({ name: RouteName.INPUT });
            })
            .accessibilityText('打开设备测试')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          Text('官方预置')
            .fontSize(11)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.pathStack.pushPath({ name: RouteName.PRESET });
            })
            .accessibilityText('打开官方预置')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          Text(this.permState === PermState.GRANTED ? '重新申请' : '申请权限')
            .fontSize(11)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.askPermission();
            })
            .accessibilityText('申请或重新申请蓝牙权限')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  connectedCard(): void {
    SectionCard({ title: '已连接' }) {
      Column({ space: 10 }) {
        Row() {
          Column({ space: 3 }) {
            Text(this.snap.deviceName.length > 0 ? this.snap.deviceName : 'HandJoy 设备')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(`信号 ${this.snap.rssi} dBm`)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          Blank()
          StatusChip({ text: this.snap.protoText(), kind: 4 })
          Text('断开')
            .fontSize(12)
            .fontColor($r('app.color.danger'))
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.session.disconnect();
            })
            .accessibilityText('断开连接')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
        }
        .width('100%')

        // 连接后的主入口：键位设置（安卓连接后即进键位编辑）
        Button('键位设置')
          .width('100%')
          .height(44)
          .fontSize(15)
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .onClick(() => {
            this.pathStack.pushPath({ name: RouteName.EDITOR });
          })

        // #59：已连接时也提供「官方预置」入口（此前只在未连接的 connectCard 里，连接后反而找不到）
        Row() {
          Text('官方预置')
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.pathStack.pushPath({ name: RouteName.PRESET });
            })
            .accessibilityText('打开官方预置，选择后可载入到编辑器')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          Blank()
          Text('连接后载入预置会直接进入编辑器')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')

        Row({ space: 10 }) {
          ActionTile({
            title: '设备测试',
            desc: '按一下，看有没有反应',
            onTap: (): void => {
              this.pathStack.pushPath({ name: RouteName.INPUT });
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '设备详情',
            desc: '型号、固件、序列号',
            onTap: (): void => {
              this.pathStack.pushPath({ name: RouteName.DEVICE });
            }
          })
            .layoutWeight(1)
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  scanCard(): void {
    SectionCard({ title: '附近设备', subtitle: `${this.scanItems.length} 个键盘` }) {
      Column({ space: 8 }) {
        ForEach(this.scanItems, (item: HjScanItem) => {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(item.name.length > 0 ? item.name : '未命名设备')
                .fontSize(14)
                .fontColor(item.isHj ? $r('app.color.brand_text') : $r('app.color.text_primary'))
              Text(`${item.deviceId} · ${item.rssi} dBm${item.model.length > 0 ? ' · ' + item.model : ''}`)
                .fontSize(10)
                .fontColor($r('app.color.text_tertiary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text('连接')
              .fontSize(12)
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .onClick(() => {
                SettingsStore.saveLastDevice(item.deviceId, item.name);
                this.session.connect(item.deviceId, item.name);
              })
              .accessibilityText(`连接 ${item.name}`)
              .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
        }, (item: HjScanItem) => item.deviceId)

        // 无结果空态（原版 ConnectQuestionActivity 状态 E）：
        // 标题「没有搜索到设备」+「有可能出现的问题：」+ 5 条排查建议（conqaty_fail_desc 原文）
        // 判定口径 = 用户实际看到的列表是否为空（列表已只含 HandJoy 设备）。
        // 不要用 scanHit：真机实测「键盘以 HID 连过 → 扫不到、只能靠已配对列出」时，
        // 会出现列表有键盘却提示「没有搜索到设备」的自相矛盾。
        if (!this.snap.scanning && this.scanItems.length === 0 && this.snap.scanHit >= 0) {
          Column({ space: 6 }) {
            Text('没有搜索到设备')
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text('有可能出现的问题：')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
            // #82-4：iOS BLESearchAndConnectView 的 3 步连接排查（原文），放在扫描空态最前
            Text('先按这 3 步排查：')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
              .margin({ top: 4 })
            ForEach(Index.iosScanTips(), (tip: string) => {
              Text(tip)
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
            }, (tip: string) => `ios-${tip}`)
            Divider().color($r('app.color.divider'))
            ForEach(Index.scanTips(), (tip: string) => {
              Text(tip)
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
            }, (tip: string) => tip)
            Text('重新搜索')
              .fontSize(13)
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .onClick(() => {
                this.session.scan();
              })
              .accessibilityText('重新搜索设备')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ top: 4 })
        }
      }
      .width('100%')
    }
  }

  /** 搜索无结果时的 5 条排查建议（逐字取自原版 conqaty_fail_desc） */
  private static scanTips(): Array<string> {
    return [
      '1、确保外设在手机附近',
      '2、确保外设没有被其他手机连上',
      '3、尝试重启外设（关闭电源再开）',
      '4、重启手机蓝牙（关闭手机蓝牙后再打开）',
      '5、点击重新搜索，重连外设'
    ];
  }

  /** #82-4：iOS BLESearchAndConnectView.strings 原文（1/2/3 步） */
  private static iosScanTips(): Array<string> {
    return [
      '1. 确保外设在手机附近',
      '2. 确保外设没有被其他手机连上',
      '3. 尝试解绑外设，重新搜索'
    ];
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
            .fontColor($r('app.color.text_on_brand'))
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
