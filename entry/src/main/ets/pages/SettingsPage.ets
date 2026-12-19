/**
 * 设置页：外观、连接行为、数据与隐私、关于。
 * 规范：所有开关即时生效并持久化；危险操作二次确认；隐私声明可随时重看。
 */
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { HjSession } from '../ble/HjSession';
import { ActiveDeviceSnapshot, DeviceHub, DeviceListener } from '../common/DeviceHub';
import { KeepAlive } from '../service/KeepAlive';
import { SettingsStore } from '../common/SettingsStore';
import { TutorialLinks, TutorialDeviceOption } from '../common/TutorialLinks';
import { EditStore, EditedMappingMeta } from '../common/EditStore';
import { AppConst, AppStorageKey, RouteName, StoreKey } from '../common/AppConst';
import { HjDeviceName, HjModelInfo } from '../common/HjConst';
import { AppLog } from '../common/AppLog';
import { CatalogSync } from '../mapping/CatalogSync';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, InfoRow, ActionTile } from '../view/Widgets';
import { SegmentedControl } from '../view/DesignComponents';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';

/** AppStorage 键：须与 Index/EditorPage 使用的键一致；EntryAbility 启动时已绑定持久化 */
const HOME_GUIDE_KEY: string = StoreKey.HOME_GUIDE_DISMISSED;
// #160：首页引导已按连接方式拆分两个 key（BLE/USB），重置必须一起清，否则换设备后不再提示
const HOME_GUIDE_BLE_KEY: string = StoreKey.HOME_GUIDE_DISMISSED_BLE;
const HOME_GUIDE_USB_KEY: string = StoreKey.HOME_GUIDE_DISMISSED_USB;
const EDITOR_GUIDE_KEY: string = StoreKey.EDITOR_GUIDE_DISMISSED;
const LAST_APPLIED_PRESET_KEY: string = 'last_applied_preset';

@Component
export struct SettingsPage {
  @State tier: number = ScreenTier.COMPACT;
  @State colorMode: number = 0;
  @State autoReconnect: boolean = true;
  @State keepAlive: boolean = true;
  @State showPrivacy: boolean = false;
  @State layoutOverride: number = -1;
  /** 专业模式开关（与快照里的 developerMode 同源，进页面时读取一次） */
  @State developerMode: boolean = false;
  /** 手动指定的设备型号 type（-1 = 自动识别），本应用扩展（不是安卓 DeviceSelectActivity） */
  @State modelOverride: number = -1;
  /** 手动型号的展示名（type 6 同时对应 KING1 与 K3，只能靠名字区分高亮） */
  @State modelOverrideName: string = '';
  /** 当前设备广播名（教程 tid / K3 激活说明都按设备名判定，与安卓 b.java 一致） */
  @State deviceName: string = '';
  /** 统一“当前设备”快照：USB 设备时不显示 BLE 专属的型号纠正 / 自动重连。 */
  @State hubSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  private hub: DeviceHub = DeviceHub.get();
  private hubListener: DeviceListener = new DeviceListener();
  private pathStack: NavPathStack | undefined = undefined;

  aboutToAppear(): void {
    this.hub.init();
    this.hubSnap = this.hub.snapshot();
    this.hubListener.onState = (s: ActiveDeviceSnapshot): void => {
      this.hubSnap = s;
      this.deviceName = s.connected ? s.name : s.ble.deviceName;
    };
    this.hub.addListener(this.hubListener);
    this.modelOverride = SettingsStore.getDeviceTypeOverride();
    // 名字从偏好读回：只凭 type 反查会在 KING1/K3（同为 6）时错成先命中的那个
    const savedName: string = SettingsStore.getDeviceTypeOverrideName();
    this.modelOverrideName = savedName.length > 0 ? savedName : this.modelLabel(this.modelOverride);
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.colorMode = SettingsStore.getColorMode();
    this.autoReconnect = SettingsStore.getAutoReconnect();
    this.keepAlive = SettingsStore.getKeepAlive();
    this.layoutOverride = SettingsStore.getLayoutOverride();
    this.developerMode = SettingsStore.getDeveloperMode();
    this.deviceName = this.hubSnap.connected ? this.hubSnap.name : this.hubSnap.ble.deviceName;
    HjSession.get().autoReconnect = this.autoReconnect;
    KeepAlive.setEnabled(this.keepAlive);
  }

  aboutToDisappear(): void {
    this.hub.removeListener(this.hubListener);
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier }) {
        this.appearanceCard()
        // P4：自动重连/保活/手动型号纠正都只对 BLE 有意义；USB 幽眼下隐藏，不做假灰控件。
        if (!this.hubSnap.isUsb()) {
          this.connectionCard()
          this.modelCard()
        }
        this.helpCard()
        this.dataCard()
        this.developerCard()
        this.differenceCard()
        this.aboutCard()
      }
    }
    .title($r('app.string.nav_settings'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    // #28：从关于页（连点版本号）返回后同步「专业模式」等双入口状态，避免开关显示反向
    .onShown(() => {
      this.developerMode = SettingsStore.getDeveloperMode();
      this.keepAlive = SettingsStore.getKeepAlive();
      this.colorMode = SettingsStore.getColorMode();
      this.autoReconnect = SettingsStore.getAutoReconnect();
      this.layoutOverride = SettingsStore.getLayoutOverride();
      this.hubSnap = this.hub.snapshot();
      this.deviceName = this.hubSnap.connected ? this.hubSnap.name : this.hubSnap.ble.deviceName;
    })
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  appearanceCard(): void {
    SectionCard({ title: '外观' }) {
      Column({ space: 8 }) {
        Text('颜色模式')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        SegmentedControl({
          options: ['跟随系统', '浅色', '深色'],
          selected: this.colorMode,
          onSelect: (index: number): void => {
            this.setColorMode(index);
          }
        })
      }
      .width('100%')
    }
  }

  /**
   * 设备型号纠正（本应用扩展，不是安卓 DeviceSelectActivity 的教程设备选择）：
   * 广播名识别不出型号时手动指定，影响能力判定（哪些设置项可用）。
   * 默认「自动识别」；选了型号后写入偏好，连接时覆盖自动识别结果（HjDeviceName.toModel 的 overrideType）。
   */
  @Builder
  modelCard(): void {
    SectionCard({
      title: '设备型号',
      subtitle: this.modelOverride < 0 ? '自动识别' : `手动指定：${this.modelOverrideName.length > 0
        ? this.modelOverrideName : this.modelLabel(this.modelOverride)}`
    }) {
      Column({ space: 8 }) {
        Text('设备名字识别不出型号时，可以在这里手动指定；指定后按该型号判断可用功能。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(16)
        Flex({ wrap: FlexWrap.Wrap }) {
          // 「自动识别」+ 本应用扩展的机型纠正候选（安卓原版没有这组能力覆盖）
          Text('自动识别')
            .fontSize($r('app.float.font_body'))
            .fontColor(this.modelOverride < 0 ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .margin({ right: 8, bottom: 8 })
            .backgroundColor(this.modelOverride < 0 ? $r('app.color.brand') : $r('app.color.btn_secondary_bg'))
            .borderRadius($r('app.float.radius_chip'))
            .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: $r('app.float.touch_sm') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.setModelOverride(-1);
            })
            .accessibilityText('设备型号自动识别')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .accessibilitySelected(this.modelOverride < 0)
            .accessibilityLevel('yes')
            .focusable(true)
            .tabIndex(0)
          ForEach(HjDeviceName.candidates(), (m: HjModelInfo) => {
            Text(m.label)
              .fontSize($r('app.float.font_body'))
              .fontColor(this.modelOverrideName === m.label ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .margin({ right: 8, bottom: 8 })
              .backgroundColor(this.modelOverrideName === m.label ?
                $r('app.color.brand') : $r('app.color.btn_secondary_bg'))
              .borderRadius($r('app.float.radius_chip'))
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: $r('app.float.touch_sm') })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.setModelOverride(m.type, m.label);
              })
              .accessibilityText(`指定型号 ${m.label}`)
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .accessibilitySelected(this.modelOverrideName === m.label)
              .accessibilityLevel('yes')
              .focusable(true)
              .tabIndex(0)
          }, (m: HjModelInfo) => `model-${m.label}`)
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  private modelLabel(type: number): string {
    if (type < 0) {
      return '自动识别';
    }
    const list: Array<HjModelInfo> = HjDeviceName.candidates();
    for (let i = 0; i < list.length; i++) {
      if (list[i].type === type) {
        return list[i].label;
      }
    }
    return '未知型号';
  }

  private setModelOverride(type: number, label: string = ''): void {
    this.modelOverride = type;
    this.modelOverrideName = type < 0 ? '自动识别' : label;
    SettingsStore.setDeviceTypeOverride(type);
    SettingsStore.setDeviceTypeOverrideName(type < 0 ? '' : label);
    showToast(this.getUIContext(), type < 0 ? '已改为自动识别设备型号' : `已指定型号：${label}（重新连接后生效）`, AppConst.TOAST_DEFAULT_MS);
  }

  @Builder
  connectionCard(): void {
    SectionCard({ title: '连接行为' }) {
      Column({ space: 4 }) {
        Row() {
          Column({ space: 2 }) {
            Text('自动重连')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Text('断连后自动尝试重连（最多 3 次）')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.autoReconnect })
            .selectedColor($r('app.color.brand'))
            .switchPointColor($r('app.color.text_on_brand'))
            .onChange((on: boolean) => {
              this.autoReconnect = on;
              SettingsStore.setAutoReconnect(on);
              HjSession.get().autoReconnect = on;
            })
            .accessibilityText(`自动重连开关，${this.autoReconnect ? '已开启' : '已关闭'}`)
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })

        Divider().color($r('app.color.divider'))

        Row() {
          Column({ space: 2 }) {
            Text('后台保活')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Text('连接期间申请蓝牙长时任务，切到后台不轻易断开')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.keepAlive })
            .selectedColor($r('app.color.brand'))
            .switchPointColor($r('app.color.text_on_brand'))
            .onChange((on: boolean) => {
              this.keepAlive = on;
              SettingsStore.setKeepAlive(on);
              KeepAlive.setEnabled(on);
              if (on) {
                KeepAlive.start();
              } else {
                KeepAlive.stop();
              }
            })
            .accessibilityText(`后台保活开关，${this.keepAlive ? '已开启' : '已关闭'}`)
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })
      }
      .width('100%')
    }
  }

  /**
   * 使用帮助（对照原版两处入口）：
   *   1. 「设置教程」——ConnectQuestionFragment:139-147 → DeviceTypeWrap 的 BBS 教程链接（新基准 K3 = tid 1177）
   *   2. 「K3激活」——GuideActOrConnFragment:164-165（guide_fragment_k3_active_help2 / _body 原文；原文含 775/777/755 三条引导链接，当前弹窗「打开教程」打开第一条 775）
   * 原版激活靠 USB 调试窗口点确定（Android 专有），鸿蒙无此通道，故此处给原文 + 适配说明。
   */
  @Builder
  helpCard(): void {
    SectionCard({ title: '使用帮助' }) {
      Column({ space: 8 }) {
        // #86：全局「使用必看 / 快捷键速查」（首页也有入口）
        ActionTile({
          title: '使用必看 / 快捷键速查',
          desc: '按当前连接方式显示：连接、快捷键与连不上排查',
          onTap: (): void => {
            if (this.pathStack !== undefined) {
              this.pathStack.pushPath({ name: RouteName.HELP });
            }
          }
        })
        ActionTile({
          title: '查看设置教程',
          desc: '手柄/键鼠的连接与使用方法（官方图文）',
          onTap: (): void => {
            this.openTutorial();
          }
        })
        // #73：安卓 GuideActOrConnFragment:164-168 只在设备是 K3 时给该引导（d==203）
        if (this.isK3Device()) {
          ActionTile({
            title: 'K3 激活说明',
            desc: '首次使用需要先激活，点开看步骤',
            onTap: (): void => {
              this.showK3ActiveDialog();
            }
          })
        }
      }
      .width('100%')
    }
  }

  /**
   * 设备广播名 → 安卓新版 hjdevice/b.java 的 tid 映射（实现见 common/TutorialLinks）：
   *   K3 / D3 → 1177；Tmax / Xmax / Nano → 1208；D4 → 1227；已识别但无 tid 的型号提示暂无教程；
   *   未连接/未知型号走教程设备选择（DeviceSelectActivity 语义）。
   * 域名用安卓的 `bbs.hand-joy.com`（旧域名 bbs.handjoy.com 已失效）。
   * 注意：手动型号 override 只影响能力判定，教程始终按 snap.deviceName（真实设备名）判定。
   */
  private openTutorial(): void {
    const name: string = this.deviceName.length > 0
      ? this.deviceName : HjSession.get().snapshot().deviceName;
    const url: string = TutorialLinks.urlForDeviceName(name);
    if (url.length > 0) {
      this.openUrl(url);
      return;
    }
    // Android ConnectQuestionFragment: 已识别但 b.d() 无 tid 的型号直接提示 device_no_setting_guide，
    // 只有尚未选定/无法识别的设备才进入 DeviceSelectActivity 的教程设备选择。
    if (name.length > 0 && HjDeviceName.toModel(name, -1).type >= 0) {
      showToast(this.getUIContext(), '该设备暂无设置教程', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    // 未知型号/未连接：对应原版 DeviceSelectActivity 的教程设备选择，不直接报「暂无教程」。
    this.chooseTutorialDevice();
  }

  private async chooseTutorialDevice(): Promise<void> {
    const options: Array<TutorialDeviceOption> = TutorialLinks.deviceOptions();
    const color: Resource = $r('app.color.text_primary');
    // SDK ActionMenuOptions.buttons 是 1–6 个元组，必须字面量满足签名（不能传普通数组）。
    const buttons: [promptAction.Button, promptAction.Button, promptAction.Button,
      promptAction.Button, promptAction.Button, promptAction.Button] = [
      { text: options[0].label, color: color },
      { text: options[1].label, color: color },
      { text: options[2].label, color: color },
      { text: options[3].label, color: color },
      { text: options[4].label, color: color },
      { text: options[5].label, color: color }
    ];
    try {
      const result: promptAction.ActionMenuSuccessResponse = await this.getUIContext().getPromptAction()
        .showActionMenu({ title: '选择要查看教程的设备', buttons: buttons });
      if (result.index >= 0 && result.index < options.length) {
        this.openUrl(TutorialLinks.urlForTid(options[result.index].tid));
      }
    } catch (e) {
      AppLog.warn('ui', '选择教程设备取消或失败', e);
    }
  }

  /**
   * 是否 K3：安卓 GuideActOrConnFragment:164-168 仅在 d==203（K3）时展示 K3 激活引导。
   * type 6 同时覆盖 K3/King1，不能只看 capability.type；未连接时只在手动指定 K3 时提供。
   */
  private isK3Device(): boolean {
    const name: string = this.deviceName.length > 0 ? this.deviceName : HjSession.get().snapshot().deviceName;
    if (name.length > 0) {
      return name.toUpperCase().replace(/ /g, '').startsWith('HJK3');
    }
    return SettingsStore.getDeviceTypeOverrideName() === 'K3';
  }

  /** K3 激活说明（原文取自 guide_fragment_k3_active_help2 / _body） */
  private showK3ActiveDialog(): void {
    try {
      this.getUIContext().showAlertDialog({
        title: 'K3激活',
        message: '.使用数据线连接K3与手机\n' +
          '.等待手机弹出USB调试窗口\n' +
          '.在USB调试窗口中点击确定\n\n' +
          '说明：USB 调试授权是安卓系统的能力，鸿蒙系统不提供该通道。' +
          '若你的 K3 还没激活过，请先用一台安卓手机按上面三步激活一次；' +
          '激活完成后，K3 可以直接以蓝牙键盘身份连接本机使用（映射配置保存在键盘芯片里）。',
        primaryButton: {
          value: '知道了',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '打开教程',
          action: (): void => {
            this.openUrl(TutorialLinks.k3ActivationGuideUrl(0));
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '激活说明弹窗失败', e);
    }
  }

  /** 打开外部链接（鸿蒙用 openLink；失败回退复制到剪贴板） */
  private openUrl(url: string): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      // #27：openLink 失败走 Promise 拒绝，必须 catch 后回退复制链接，不能静默失败
      ctx.openLink(url, { appLinkingOnly: false }).catch((e: BusinessError) => {
        AppLog.warn('ui', `打开链接失败：${e.code}`, e);
        this.copyToClipboard(url);
      });
    } catch (e) {
      AppLog.warn('ui', `打开链接失败：${(e as BusinessError).code}`, e);
      this.copyToClipboard(url);
    }
  }

  private async copyToClipboard(text: string): Promise<void> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      showToast(this.getUIContext(), '链接已复制，可在浏览器打开', AppConst.TOAST_DEFAULT_MS);
    } catch (e) {
      AppLog.warn('ui', `复制失败：${(e as BusinessError).code}`, e);
    }
  }

  @Builder
  dataCard(): void {
    SectionCard({ title: '数据与隐私' }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          ActionTile({
            title: '查看隐私说明',
            desc: '本应用如何处理数据',
            onTap: (): void => {
              this.showPrivacy = !this.showPrivacy;
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '导出诊断日志',
            desc: '复制到剪贴板',
            onTap: (): void => {
              this.copyLogs();
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        if (this.showPrivacy) {
          Text($r('app.string.privacy_content'))
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_secondary'))
            .lineHeight(18)
            .width('100%')
            .padding(10)
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_chip'))
        }

        Divider().color($r('app.color.divider'))

        // #128 B：360vp 下 Row(标题 + Blank + 单行说明) 会把说明右侧裁切；改两行 Column 全宽换行。
        Column({ space: 2 }) {
          Text('重置本地设置')
            .fontSize($r('app.float.font_body'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.danger'))
          Text('清除隐私同意、全部偏好、本地存档与自动存档、对齐截图、在线目录缓存与诊断日志（不可恢复）')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .lineHeight(18)
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ top: 8, bottom: 8 })
        .width('100%')
        .constraintSize({ minHeight: $r('app.float.touch_min') })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
        .accessibilityText('重置本地设置，需要二次确认')
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .accessibilityLevel('yes')
        .focusable(true)
        .tabIndex(0)
        .onClick(() => {
          this.confirmReset();
        })
      }
      .width('100%')
    }
  }

  @Builder
  developerCard(): void {
    SectionCard({ title: '高级选项' }) {
      Column({ space: 8 }) {
        Row() {
          Column({ space: 2 }) {
            Text('专业模式')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Text('显示协议编号、原始数据等技术细节，普通使用无需开启')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.developerMode })
            .selectedColor($r('app.color.brand'))
            .switchPointColor($r('app.color.text_on_brand'))
            .onChange((on: boolean) => {
              this.developerMode = on;
              DeviceHub.get().setDeveloperMode(on);
              showToast(this.getUIContext(), on ? '专业模式已开启' : '专业模式已关闭');
            })
            .accessibilityText(`专业模式开关，${this.developerMode ? '已开启' : '已关闭'}`)
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })

        if (this.developerMode) {
          Divider().color($r('app.color.divider'))
          // 诊断页入口（原首页「我要…」的排障入口收编到这里，仅专业模式可见）
          ActionTile({
            title: '诊断',
            desc: '检查功能、导出日志',
            onTap: (): void => {
              if (this.pathStack !== undefined) {
                this.pathStack.pushPath({ name: RouteName.DIAGNOSE });
              }
            }
          })
          Divider().color($r('app.color.divider'))
          Text('强制布局档位（用于在单一设备上验证手机/平板版式；选择会保存，重启后仍生效）')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
          Row({ space: 8 }) {
            ForEach([-1, 0, 1, 2], (mode: number) => {
              Button(mode === -1 ? '自动' : (mode === 0 ? '紧凑' : (mode === 1 ? '中等' : '扩展')))
                .layoutWeight(1)
                .height($r('app.float.touch_min'))
                .fontSize($r('app.float.font_body'))
                .accessibilityText(`布局档位：${mode === -1 ? '自动' : (mode === 0 ? '紧凑' : (mode === 1 ? '中等' : '扩展'))}，${this.layoutOverride === mode ? '已选中' : '未选中'}`)
                .accessibilitySelected(this.layoutOverride === mode)
                .backgroundColor(this.layoutOverride === mode ? $r('app.color.brand') : $r('app.color.btn_secondary_bg'))
                .fontColor(this.layoutOverride === mode ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                .onClick(() => {
                  this.layoutOverride = mode;
                  BreakpointUtil.setOverride(mode);
                  SettingsStore.setLayoutOverride(mode);
                  // #129⑤：写 AppStorage 供 Index 等页面立即重算 tier；本页自己也立即刷新。
                  AppStorage.setOrCreate<number>(AppStorageKey.LAYOUT_OVERRIDE, mode);
                  const prevSeq: number = AppStorage.get<number>(AppStorageKey.LAYOUT_OVERRIDE_SEQ) ?? 0;
                  AppStorage.setOrCreate<number>(AppStorageKey.LAYOUT_OVERRIDE_SEQ, prevSeq + 1);
                  this.tier = BreakpointUtil.tier(this.getUIContext());
                  showToast(this.getUIContext(), '已切换布局档位');
                })
            }, (mode: number) => `lo-${mode}`)
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  aboutCard(): void {
    SectionCard({ title: '关于' }) {
      Column({ space: 6 }) {
        InfoRow({ label: '应用版本', value: `v${AppConst.APP_VERSION}` })
        // 系统 API 与手机型号属于排障信息，只在专业模式显示
        if (this.developerMode) {
          InfoRow({ label: '系统 API', value: `${deviceInfo.sdkApiVersion}` })
          InfoRow({ label: '手机型号', value: deviceInfo.productModel })
        }
        // 完整「关于」页（对照安卓 AboutActivity：图标/版本/官网/公众号/版权 + 版本号连击）
        ActionTile({
          title: '查看关于详情',
          desc: '版本信息、官方网站、联系方式',
          onTap: (): void => {
            if (this.pathStack !== undefined) {
              this.pathStack.pushPath({ name: RouteName.ABOUT });
            }
          }
        })
        Divider().color($r('app.color.divider'))
        Text('本应用为非官方维护工具，用于个人 HandJoy 键鼠设备的连接、配置与故障诊断，与设备厂商无隶属关系。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(16)
        Text('说明：鸿蒙系统不允许第三方应用模拟触摸操作其它应用，所以按键映射需要写进键盘里（配置写入后可脱离 App 使用），再把键盘当成普通蓝牙键盘连手机使用。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(16)
      }
      .width('100%')
    }
  }

  /** 与安卓原版的差异说明（#28）：三个安卓独有项在鸿蒙不可用，给出可核查原因，不再静默缺失 */
  @Builder
  differenceCard(): void {
    SectionCard({ title: '与安卓原版的差异' }) {
      Column({ space: 6 }) {
        Text('「映射加强」「强制显示悬浮球」「游戏模式」依赖安卓悬浮窗/触摸注入能力，鸿蒙系统不向第三方应用开放；' +
          '本应用改为把键位映射写进键盘芯片（配置写入后可脱离 App 使用）。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(16)
        ActionTile({
          title: '知识库（社区论坛）',
          desc: '打开 HandJoy 官方论坛查看教程与讨论',
          onTap: (): void => {
            this.openUrl(TutorialLinks.forumUrl());
          }
        })
      }
      .width('100%')
    }
  }

  /**
   * 重置二次确认（#57：删前统计本地存档数量；#128：把实际会清的所有内容逐项披露——
   * clearAll 清的是**全部** preferences，不只是隐私/开关/外观，还包括专业模式、型号纠正、游戏名、
   * 上次设备、A/M 备份、截图 URI、上次方案、自定义在线源、同步元数据等，且会删缓存/截图/日志）。
   */
  private confirmReset(): void {
    let archiveCount: number = 0;
    try {
      archiveCount = EditStore.list().length;
    } catch (e) {
      AppLog.warn('ui', '统计本地存档数量失败', e);
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '重置本地设置',
        message: '将清空以下内容且不可恢复：\n' +
          '• 隐私同意状态与全部本地设置（外观、自动重连/后台保活、专业模式、设备型号纠正、游戏名、' +
          '上次设备/方案、A/M 备份、编辑背景、自定义在线源与同步记录等）\n' +
          `• ${archiveCount} 份本地存档与自动存档\n` +
          '• 对齐截图（editor_bg*.png）\n' +
          '• 在线目录缓存（含同步元数据）\n' +
          '• 诊断日志（内存与已导出文件）\n' +
          '重置后将立即重新展示隐私声明要求同意。是否继续？',
        // #169：AlertDialog 获焦时 Enter 默认触发 primaryButton。把「取消」放 primary 并设默认焦点，
        // 危险动作放 secondary 且着 danger 色，避免外接键盘按 Enter 直接重置。
        primaryButton: {
          value: '取消',
          defaultFocus: true,
          action: (): void => {
            // 取消不删除任何内容
          }
        },
        secondaryButton: {
          value: '重置',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doReset();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '重置确认弹窗失败', e);
    }
  }

  private async doReset(): Promise<void> {
    // #28：本地设置全部清空（隐私/游戏名/备份/上次设备/外观/型号…），并同步运行时状态；
    // #57：本地映射存档/自动存档也删除 —— 确认弹窗已写明会删除的存档数量（不可恢复）。
    SettingsStore.clearAll();
    // #86/#178：清掉首页「上次由本应用写入」的进程内刷新信号，重置后不再显示旧写入记录
    AppStorage.setOrCreate<string>(LAST_APPLIED_PRESET_KEY, '');
    // ux 中-8：重置本地设置也要清引导标记；两键已绑定 PersistentStorage，setOrCreate 会同步清持久值。
    AppStorage.setOrCreate<boolean>(HOME_GUIDE_KEY, false);
    AppStorage.setOrCreate<boolean>(HOME_GUIDE_BLE_KEY, false);
    AppStorage.setOrCreate<boolean>(HOME_GUIDE_USB_KEY, false);
    AppStorage.setOrCreate<boolean>(EDITOR_GUIDE_KEY, false);
    let removedCount: number = 0;
    try {
      const metas: Array<EditedMappingMeta> = EditStore.list();
      removedCount = metas.length;
      for (let i = 0; i < metas.length; i++) {
        EditStore.remove(metas[i].name);
      }
      EditStore.clearAuto();
    } catch (e) {
      AppLog.warn('ui', `清除本地存档失败：${(e as BusinessError).code}`, e);
    }
    // #94：重置还要清掉沙箱里的对齐截图（editor_bg_<game>.png / editor_bg.png，每张 1–2MB）。
    const bgRemoved: number = this.clearEditorBackgroundFiles();
    // #128：清在线目录缓存（catalog_cache 及 staging/backup 残留 + sync_meta.json）与诊断日志文件。
    let cacheCleared: boolean = false;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      cacheCleared = await CatalogSync.clearCache(ctx.filesDir);
    } catch (e) {
      AppLog.warn('ui', '清空在线目录缓存失败', e);
    }
    const logsRemoved: number = this.clearDiagnosticLogs();
    this.modelOverride = -1;
    this.modelOverrideName = '自动识别';
    this.colorMode = 0;
    this.autoReconnect = true;
    this.keepAlive = true;
    this.layoutOverride = -1;
    // #129⑤：布局覆盖是运行时静态字段 + AppStorage 事件，重置也要复位，否则仍停在旧档位。
    BreakpointUtil.setOverride(-1);
    AppStorage.setOrCreate<number>(AppStorageKey.LAYOUT_OVERRIDE, -1);
    const prevSeq: number = AppStorage.get<number>(AppStorageKey.LAYOUT_OVERRIDE_SEQ) ?? 0;
    AppStorage.setOrCreate<number>(AppStorageKey.LAYOUT_OVERRIDE_SEQ, prevSeq + 1);
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.developerMode = false;
    DeviceHub.get().setDeveloperMode(false);
    HjSession.get().autoReconnect = true;
    DeviceHub.get().setConfigModeRequired(false);
    // #94：隐私同意已清空 → 关闭保活（同时置 enabled=false，避免 BLE 重连的 setConnected→start 绕过抑制）。
    // 用户重新同意隐私后由首页同意按钮按偏好 setEnabled + start 恢复。
    KeepAlive.setEnabled(false);
    KeepAlive.stop();
    // 主题真正跟随系统（旧实现只改状态，不调用 setColorMode）
    this.setColorMode(0);
    // #128：清空诊断日志后记一条重置摘要（清掉的是历史日志，「已重置」本身留痕便于排障）。
    AppLog.clear();
    AppLog.info('ui', `重置本地设置完成：存档 ${removedCount} 份、对齐截图 ${bgRemoved} 张、` +
      `诊断日志 ${logsRemoved} 份、在线目录缓存${cacheCleared ? '已清空' : '清空未完全成功'}`);
    // #171：普通模式下 developerMode 由 false→false，Index 的 onState 不会走 syncFromSettings →
    // 递增跨页重置信号，让 Index 立即重读 privacy_agreed 并重新弹出隐私声明。
    const prevResetSeq: number = AppStorage.get<number>(AppStorageKey.RESET_SEQ) ?? 0;
    AppStorage.setOrCreate<number>(AppStorageKey.RESET_SEQ, prevResetSeq + 1);
    const cacheText: string = cacheCleared ? '在线目录缓存与诊断日志已清' : '在线目录缓存清空未完全成功，请稍后重试';
    showToast(this.getUIContext(),
      `已重置：删除 ${removedCount} 份存档、${bgRemoved} 张对齐截图，${cacheText}；请重新同意隐私声明`,
      AppConst.TOAST_LONG_MS);
  }

  /** #94：删除沙箱内按游戏保存的对齐截图（editor_bg.png 与 editor_bg_*.png），返回删除张数 */
  private clearEditorBackgroundFiles(): number {
    let removed: number = 0;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const names: Array<string> = fileIo.listFileSync(ctx.filesDir);
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        if (n !== 'editor_bg.png' && !(n.startsWith('editor_bg_') && n.endsWith('.png'))) {
          continue;
        }
        try {
          fileIo.unlinkSync(ctx.filesDir + '/' + n);
          removed++;
        } catch (e) {
          AppLog.warn('ui', `删除对齐截图失败：${n}`, e);
        }
      }
    } catch (e) {
      AppLog.warn('ui', '列出对齐截图失败', e);
    }
    return removed;
  }

  /**
   * #128：删除沙箱 `filesDir/logs` 下导出的诊断日志文件（DiagnosePage「导出到文件」写入的位置），
   * 返回删除文件数；目录不存在视为 0。递归删除目录本身（rmdirSync 会移除其下文件）。
   */
  private clearDiagnosticLogs(): number {
    let removed: number = 0;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const dir: string = `${ctx.filesDir}/logs`;
      let names: Array<string> = [];
      try {
        names = fileIo.listFileSync(dir);
      } catch (e) {
        // 目录不存在（从未导出过诊断日志）→ 无需清理
        return 0;
      }
      removed = names.length;
      fileIo.rmdirSync(dir);
    } catch (e) {
      AppLog.warn('ui', '清除诊断日志文件失败', e);
    }
    return removed;
  }

  private setColorMode(mode: number): void {
    this.colorMode = mode;
    SettingsStore.setColorMode(mode);
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (mode === 0) {
        ctx.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
      } else if (mode === 1) {
        ctx.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      } else {
        ctx.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      }
    } catch (e) {
      AppLog.warn('ui', '切换颜色模式失败', e);
    }
  }

  private async copyLogs(): Promise<void> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, AppLog.exportText());
      await pasteboard.getSystemPasteboard().setData(data);
      showToast(this.getUIContext(), '日志已复制');
    } catch (e) {
      AppLog.warn('ui', `复制日志失败：${(e as BusinessError).code}`, e);
      showToast(this.getUIContext(), '复制失败');
    }
  }
}
