/**
 * 设备页：设备信息、设备侧设置、GATT 服务树。
 * 规范：NavDestination 页面；设置项按设备能力矩阵置灰并给出原因，不做「看起来能用其实不支持」的假按钮。
 */
import { ConnSnapshot } from '../ble/HjSession';
import { ActiveDeviceSnapshot, DeviceHub, DeviceListener, LinkKind } from '../common/DeviceHub';
import { AppConst, RouteName } from '../common/AppConst';
import { HjProtoGen } from '../ble/HjBleCentral';
import { HjConnectType, HjPadType } from '../common/HjConst';
import { XyConst } from '../common/XyUuids';
import { HjEventKind, HjInputEvent } from '../protocol/HjProtocol';
import { HjKeyCode } from '../protocol/HjKeyEvent';
import { AppLog } from '../common/AppLog';
import { SettingsStore } from '../common/SettingsStore';
import { BusinessError } from '@kit.BasicServicesKit';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, InfoRow, StatusChip, ActionTile } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { compactDeviceName, deviceModelImage, rssiImage, rssiLabel } from '../view/DeviceArt';
import { showToast } from '../view/Toast';
import { RecoilEditDialog } from '../view/Dialogs';
import { UsbDevicePanel } from '../view/UsbDevicePanel';
import { UiButton } from '../view/DesignComponents';
import { common } from '@kit.AbilityKit';
import { PermissionUtil, PermRequestResult } from '../common/PermissionUtil';

@Component
export struct DevicePage {
  @State tier: number = ScreenTier.COMPACT;
  /** 统一“当前设备”快照：usb 分支、能力门禁与页头都看它 */
  @State hubSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  @State snap: ConnSnapshot = new ConnSnapshot();
  @State showServices: boolean = false;
  @State keymapHint: string = '';
  @State targetSlot: number = 1;
  @State capturing: boolean = false;
  @State capturedKeys: Array<number> = [];
  /** #82-3：当前编辑/复制目标配置（0 起，对应 0x2011 的 4 组力度）；游戏内 Win/Ctrl+1..4 切换由设备固件处理 */
  @State recoilEditIdx: number = 0;
  /** 用户是否手动点选过配置：未点选前跟随 0x2010 读到的设备当前档 */
  private recoilSlotTouched: boolean = false;
  /** 压枪写入进行中：禁用编辑/复制入口防重复写 0x2011 */
  @State recoilBusy: boolean = false;
  /** #93：每次回到设备页递增 → UsbDevicePanel 的 @Watch 触发重新读取本地存档列表 */
  @State panelRefreshTick: number = 0;

  /** 压枪配置（0x2010 当前档 / 0x2011 四组力度）——当前编辑的组号与值 */
  /** 压枪力度取值范围（原版 dialog_gunconfig_setting 的 seekbar max=100） */
  private static readonly RECOIL_MIN: number = 0;
  private static readonly RECOIL_MAX: number = 100;
  private static readonly RECOIL_COUNT: number = 4;
  /**
   * #146：4 档压枪力度对应的游戏内快捷键角标。
   * 来源：仓库既有文案（`HelpPage.shortcutCard` / `view/EditorHelpOverlay.ets` / 本文件 785 行原有说明）
   * 已一致写明「游戏中按 Win/Ctrl + 1/2/3/4 快捷切换第 1–4 组压枪力度」——按既有口径第 N 组对应数字键 N，
   * 这里只是把已确认的文案拆成每张卡片的角标，不新增未核实的映射。
   */
  private static readonly RECOIL_HOTKEYS: Array<string> = ['Win/Ctrl+1', 'Win/Ctrl+2', 'Win/Ctrl+3', 'Win/Ctrl+4'];

  private hub: DeviceHub = DeviceHub.get();
  private listener: DeviceListener = new DeviceListener();
  private pathStack: NavPathStack | undefined = undefined;

  /**
   * 压枪力度编辑弹窗（原版 dialog_gunconfig_setting：一个数值 + 滑动条 0..100）。
   * #38：CustomDialogController 构造期会静态捕获 slot/value，若只建一次，第 2–4 组会永远编辑/覆写第 1 组；
   * 因此每次点开都按最新参数重建 controller。
   */
  private recoilDialog: CustomDialogController | undefined = undefined;

  private openRecoilDialog(slot: number, value: number): void {
    this.recoilDialog = new CustomDialogController({
      builder: RecoilEditDialog({
        slot: slot,
        value: value,
        min: DevicePage.RECOIL_MIN,
        max: DevicePage.RECOIL_MAX,
        onSave: (s: number, v: number): void => {
          this.saveRecoil(s, v);
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center
    });
    this.recoilDialog.open();
  }

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.hub.init();
    this.hubSnap = this.hub.snapshot();
    this.snap = this.hubSnap.ble;
    this.listener.onState = (s: ActiveDeviceSnapshot): void => {
      this.hubSnap = s;
      this.snap = s.ble;
      // #82-3：首次读到 0x2010（设备当前档）时把编辑目标对齐过去；用户手动点选后不再覆盖
      if (!this.recoilSlotTouched && s.ble.xyRecoilCur >= 0 && s.ble.xyRecoilCur < DevicePage.RECOIL_COUNT) {
        this.recoilEditIdx = s.ble.xyRecoilCur;
      }
    };
    this.listener.onError = (msg: string): void => {
      showToast(this.getUIContext(), msg, AppConst.TOAST_DEFAULT_MS);
    };
    this.listener.onEvent = (ev: HjInputEvent): void => {
      if (ev.kind === HjEventKind.CJZC_SET_ACK) {
        // CMD152：键位槽写入回执（x=槽位号；源 z1/aey.java），直接提示到键位区
        this.keymapHint = `槽位 ${ev.x} 写入回执：设备已确认写入`;
        return;
      }
      if (!this.capturing || ev.kind !== HjEventKind.KEY || ev.action !== 1) {
        return;
      }
      for (let i = 0; i < this.capturedKeys.length; i++) {
        if (this.capturedKeys[i] === ev.code) {
          return;
        }
      }
      if (this.capturedKeys.length >= 7) {
        return;
      }
      const next: Array<number> = this.capturedKeys.slice();
      next.push(ev.code);
      this.capturedKeys = next;
      if (next.length === 7) {
        this.capturing = false;
        this.keymapHint = '已录满 7 个键，可点「写入槽位」';
      }
    };
    this.hub.addListener(this.listener);
    if (!this.recoilSlotTouched && this.snap.xyRecoilCur >= 0 &&
      this.snap.xyRecoilCur < DevicePage.RECOIL_COUNT) {
      this.recoilEditIdx = this.snap.xyRecoilCur;
    }
    // 进页即读一次压枪配置（原版 DeviceInfoActivity:213-222 只对 adh/adl 策略显示 csConfig 并读 0x2010/0x2011）
    if (this.hubSnap.isBle() && this.canSetRecoil()) {
      this.hub.refreshXiaoyaoStatus();
    }
  }

  aboutToDisappear(): void {
    this.hub.removeListener(this.listener);
  }

  /** 固件升级链路的人类可读判定（来自设备能力矩阵） */
  private oadText(): string {
    const kind: number = this.snap.capability.oad;
    if (kind === 1) {
      return '固件升级模式（DFU）';
    }
    if (kind === 2) {
      return '固件升级模式（Chip559）';
    }
    if (kind === 3) {
      return '当前固件无 OAD 服务';
    }
    return '未知（需连接后按服务探测）';
  }

  /** 键码列表 → 可读名称 */
  private cjzcNames(keys: Array<number>): string {
    let s: string = '';
    for (let i = 0; i < keys.length; i++) {
      const name: string = HjKeyCode.nameOf(keys[i]);
      s += (s.length > 0 ? ' / ' : '') + (keys[i] === -999 ? '未绑定' : name);
    }
    return s.length > 0 ? s : '（空）';
  }

  private async doWriteKeymap(): Promise<void> {
    try {
      this.keymapHint = `正在写入槽位 ${this.targetSlot}…`;
      await this.hub.writeKeymap(this.targetSlot, this.capturedKeys);
      this.keymapHint = `已下发写入槽位 ${this.targetSlot}，请点该槽位按钮回读核对`;
    } catch (e) {
      AppLog.warn('ui', `写入键位槽失败：${(e as BusinessError).code}`, e);
      this.keymapHint = `写入失败：${(e as BusinessError).code}`;
    }
  }

  private startCapture(): void {
    this.capturedKeys = [];
    this.capturing = true;
    this.keymapHint = '请依次按下 7 个要绑定的键（同一键不会重复计数）';
  }

  /**
   * #177：设备页「重新连接」按需申请蓝牙权限，授权成功后自动续跑这次连接。
   * 与首页的 requestBlePermissionThen 同一口径：区分本次拒绝 / 系统不再弹窗 / 无效请求。
   */
  private reconnectBleWithPermission(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const deviceId: string = this.snap.deviceId;
    const deviceName: string = this.snap.deviceName;
    if (PermissionUtil.isGranted(ctx)) {
      this.hub.connectBle(deviceId, deviceName);
      return;
    }
    PermissionUtil.request(ctx).then((res: PermRequestResult): void => {
      if (res.granted) {
        this.hub.connectBle(deviceId, deviceName);
        return;
      }
      if (res.invalid) {
        showToast(this.getUIContext(), '蓝牙权限申请无效：请到 系统设置 → 应用 → 权限 中检查后重试',
          AppConst.TOAST_LONG_MS);
      } else if (!res.dialogShown) {
        showToast(this.getUIContext(), '蓝牙权限已被拒绝且不再弹窗：请到 系统设置 → 应用 → 权限 中开启',
          AppConst.TOAST_LONG_MS);
      } else {
        showToast(this.getUIContext(), '未授予蓝牙权限：请到 设置 → 应用 → 权限 中开启', AppConst.TOAST_DEFAULT_MS);
      }
    }).catch((e: Object): void => {
      AppLog.warn('perm', '蓝牙权限申请流程异常', e);
    });
  }

  private confirmWriteKeymap(): void {
    try {
      this.getUIContext().showAlertDialog({
        title: `写入键位槽 ${this.targetSlot}`,
        message: `将把 ${this.cjzcNames(this.capturedKeys)} 写入设备槽位 ${this.targetSlot}（覆盖原值）。是否继续？`,
        // #169：写入会覆盖设备槽位原值 → 取消放 primary 并默认聚焦，危险动作放 secondary（危险色）。
        primaryButton: {
          value: '取消',
          defaultFocus: true,
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doWriteKeymap();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '键位槽写入确认失败', e);
    }
  }

  /**
   * 型号展示文案。手动指定过型号时显示「自动识别结果（手动指定：X）」，让覆盖结果可见；
   * 否则只显示自动识别结果。
   */
  private modelText(): string {
    const auto: string = this.snap.capability.label.length > 0 ? this.snap.capability.label : '未知型号';
    const overrideType: number = SettingsStore.getDeviceTypeOverride();
    if (overrideType < 0) {
      return auto;
    }
    const name: string = SettingsStore.getDeviceTypeOverrideName();
    const shown: string = name.length > 0 ? name : (this.snap.developerMode ? `type ${overrideType}` : '手动指定型号');
    return `${auto}（手动指定：${shown}）`;
  }

  private isV2(): boolean {
    return this.snap.gen === HjProtoGen.V2;
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier }) {
        if (this.hubSnap.isUsb()) {
          // P3：USB 幽眼与蓝牙共用同一张设备页（压枪/间隔/写入映射都按能力在这里）。
          this.usbDeviceCard()
          UsbDevicePanel({ tier: this.tier, refreshTick: this.panelRefreshTick })
        } else if (this.usbDisconnected()) {
          // #115：USB 刚断开（拔线/点断开）→ 明确空态，不再无提示跳成旧蓝牙数据的页面
          this.usbDisconnectedCard()
        } else {
          this.basicCard()
          this.infoCard()
          this.xyHelpCard()
          this.actionCard()
          this.recoilCard()
          // #86：旧款设备（非 V2）的键位槽 / 触摸板设置保留；V2 默认界面不再出现「不支持」的灰控件
          if (this.snap.connected && (this.snap.developerMode || !this.isV2())) {
            this.settingCard()
          }
          // #86：固件升级链路 / GATT 服务属于技术数据，只收进专业模式
          if (this.snap.developerMode) {
            this.firmwareCard()
            this.servicesCard()
          }
        }
      }
    }
    .title($r('app.string.nav_device'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    .onShown(() => {
      // #93：从 PresetPage / EditorPage 返回时刷新 USB 面板的本地存档列表与游戏名
      this.panelRefreshTick += 1;
      // #94（复核 P4）：首页 USB 轮询在子页面暂停 → 每次显示本页补一次配件检测
      this.hub.refreshUsbAccessory();
      this.hubSnap = this.hub.snapshot();
    })
    .backgroundColor($r('app.color.bg_page'))
  }

  /** #115：最近一次实际连接的是 USB，但现在已经断开（拔线/手动断开） */
  private usbDisconnected(): boolean {
    return !this.hubSnap.connected && this.hubSnap.lastKind === LinkKind.USB;
  }

  /** #115：USB 已断开的空态卡（不展示旧蓝牙名/旧数据/「重新连接」） */
  @Builder
  usbDisconnectedCard(): void {
    SectionCard({ title: 'USB 幽眼已断开' }) {
      Column({ space: 10 }) {
        Text('USB 幽眼已断开，请重新插好数据线。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Text('插上后会自动识别；若想改用蓝牙键盘，请回首页扫描或重连蓝牙设备。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(18)
          .width('100%')
        UiButton({
          label: '重新检测 USB',
          kind: 0,
          showIcon: true,
          icon: $r('sys.symbol.arrow_clockwise'),
          onTap: (): void => {
            this.hub.refreshUsbAccessory();
            if (this.hub.snapshot().usbDetected) {
              this.hub.connectUsb();
            } else {
              showToast(this.getUIContext(), '仍未检测到 USB 幽眼，请检查数据线', AppConst.TOAST_DEFAULT_MS);
            }
          }
        })
        UiButton({
          label: '回首页',
          kind: 1,
          onTap: (): void => {
            if (this.pathStack !== undefined) {
              this.pathStack.pop();
            }
          }
        })
      }
      .width('100%')
    }
  }

  /** USB 设备（D4 / K5 / K6）的页头卡：连接信息 + 刷新/断开 + 选择方案/微调入口。 */
  @Builder
  usbDeviceCard(): void {
    SectionCard({ title: '连接', subtitle: 'USB 直连' }) {
      Column({ space: 8 }) {
        Row({ space: 12 }) {
          Stack({ alignContent: Alignment.Center }) {
            Image(deviceModelImage(this.hubSnap.type, this.hubSnap.modelLabel))
              .width(78)
              .height(52)
              .objectFit(ImageFit.Contain)
              .draggable(false)
          }
          .width(98)
          .height(64)
          .backgroundColor($r('app.color.device_plate'))
          .borderRadius(12)
          .clip(true)
          Column({ space: 6 }) {
            Text(this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel : 'USB 幽眼')
              .fontSize($r('app.float.font_card_title'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Row({ space: 8 }) {
              StatusChip({ text: '已连接', kind: 1 })
              Text('USB 直连')
                .fontSize($r('app.float.font_micro'))
                .fontColor($r('app.color.brand_text'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .backgroundColor($r('app.color.brand_soft'))
                .borderRadius($r('app.float.radius_pill'))
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        InfoRow({ label: '固件版本', value: this.hubSnap.firmwareText })
        InfoRow({ label: '升级器版本',
          value: this.hubSnap.usb.updaterGit >= 0 ? `${this.hubSnap.usb.updaterGit}` : '-' })
        if (this.hubSnap.usb.accessory !== null && this.hubSnap.usb.accessory.serialNumber.length > 0) {
          InfoRow({ label: '序列号', value: this.hubSnap.usb.accessory.serialNumber })
        }
        if (this.hubSnap.developerMode && this.hubSnap.usb.accessory !== null &&
          this.hubSnap.usb.accessory.productId >= 0) {
          InfoRow({ label: 'USB 标识',
            value: `VID ${this.hubSnap.usb.accessory.vendorId} / PID ${this.hubSnap.usb.accessory.productId}` })
        }
        if (this.hubSnap.statusText.length > 0) {
          Text(this.hubSnap.statusText)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
        if (this.hubSnap.errorText.length > 0) {
          Text(this.hubSnap.errorText)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.danger'))
            .width('100%')
        }

        Row({ space: 10 }) {
          ActionTile({
            title: '重新检测',
            desc: '重新检测 USB 配件',
            isEnabled: this.hubSnap.connected,
            onTap: (): void => {
              this.hub.refreshUsbAccessory();
              showToast(this.getUIContext(), '已重新检测 USB 配件', AppConst.TOAST_DEFAULT_MS);
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '断开连接',
            desc: '断开 USB 幽眼',
            isEnabled: this.hubSnap.connected,
            onTap: (): void => {
              this.hub.disconnect();
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        UiButton({
          label: '选择方案 / 换游戏',
          kind: 0,
          showIcon: true,
          icon: $r('sys.symbol.keyboard'),
          onTap: (): void => {
            if (this.pathStack !== undefined) {
              this.pathStack.pushPath({ name: RouteName.PRESET });
            }
          }
        })
        UiButton({
          label: '微调当前键位',
          kind: 1,
          showIcon: true,
          icon: $r('sys.symbol.slider_horizontal_2'),
          onTap: (): void => {
            this.openFineTune();
          }
        })
      }
      .width('100%')
    }
  }

  /** 微调当前键位（USB D4 无回读 → 用 hub 的本地副本；没有副本则引导去选择方案）。 */
  private openFineTune(): void {
    const mirror: string = this.hub.localMirrorName();
    if (mirror.length === 0) {
      try {
        this.getUIContext().showAlertDialog({
          title: '还没有可微调的当前配置',
          message: `${this.hubSnap.modelLabel} 走 USB 直连，协议没有回读，App 读不到设备里现有的键位。\n\n` +
            '请先在「选择方案」里按游戏选一份预设并写入；写入成功后会自动保存本地副本，下次可直接微调。',
          primaryButton: {
            value: '去选择方案',
            action: (): void => {
              if (this.pathStack !== undefined) {
                this.pathStack.pushPath({ name: RouteName.PRESET });
              }
            }
          },
          secondaryButton: {
            value: '取消',
            action: (): void => {
            }
          }
        });
      } catch (e) {
        AppLog.warn('ui', '无本地副本引导弹窗失败', e);
      }
      return;
    }
    AppStorage.setOrCreate<string>('editor.pendingSavedName', mirror);
    if (this.pathStack !== undefined) {
      this.pathStack.pushPath({ name: RouteName.EDITOR });
    }
  }

  @Builder
  basicCard(): void {
    SectionCard({ title: '连接' }) {
      Column({ space: 6 }) {
        Row({ space: 12 }) {
          Stack({ alignContent: Alignment.Center }) {
            Image(deviceModelImage(this.snap.capability.type,
              this.snap.capability.label.length > 0 ? this.snap.capability.label : this.snap.deviceName))
              .width(78)
              .height(52)
              .objectFit(ImageFit.Contain)
              .draggable(false)
          }
          .width(98)
          .height(64)
          .backgroundColor($r('app.color.device_plate'))
          .borderRadius(12)
          .clip(true)

          Column({ space: 6 }) {
            Text(this.snap.deviceName.length > 0 ? compactDeviceName(this.snap.deviceName) : '未连接')
              .fontSize($r('app.float.font_card_title'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 8 }) {
              StatusChip({ text: this.snap.connected ? '已连接' : '未连接', kind: this.snap.connected ? 1 : 0 })
              if (this.snap.rssi !== 0 && this.snap.connected) {
                Image(rssiImage(this.snap.rssi))
                  .width(20)
                  .height(20)
                  .objectFit(ImageFit.Contain)
                  .draggable(false)
                  .accessibilityText(rssiLabel(this.snap.rssi))
              }
            }
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        // #86：设备地址（MAC）/ 协议代际 / 信号 = 技术信息，仅专业模式显示
        if (this.snap.developerMode) {
          InfoRow({ label: '设备地址', value: this.snap.deviceId.length > 0 ? this.snap.deviceId : '-' })
          InfoRow({ label: '协议代际', value: this.snap.protoText() })
          InfoRow({ label: '信号', value: this.snap.rssi !== 0 ? `${this.snap.rssi} dBm` : '-' })
        }
        // 手动指定型号时把覆盖值一并显示：覆盖只改 type，label 仍按设备广播名推断，
        // 否则用户在「名字认不出型号」的场景下无从核对生效的是哪个型号（复核 D17）。
        InfoRow({ label: '设备型号', value: this.modelText() })
        if (this.snap.statusText.length > 0) {
          Text(this.snap.statusText)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  infoCard(): void {
    SectionCard({ title: '设备信息' }) {
      Column({ space: 6 }) {
        InfoRow({ label: '固件版本', value: this.snap.firmwareText() })
        InfoRow({ label: '序列号', value: this.snap.serial.length > 0 ? this.snap.serial : '-' })
        // 不显示电量：K3 的原版策略（adj/adl）不读电量特征值，设备不上报，显示「-」只会让用户误以为出了问题
        InfoRow({ label: '触摸板模式', value: this.snap.padType < 0 ? '-' : (this.snap.padType === HjPadType.ABSOLUTE ? '绝对' : '相对') })
        InfoRow({ label: '连接方式', value: this.snap.connectType < 0 ? '-' : (this.snap.connectType === HjConnectType.CONFIG ? '配置中' : '普通键鼠') })
        if (this.snap.developerMode) {
          InfoRow({ label: '芯片型号', value: this.snap.ic < 0 ? '-' : `${this.snap.ic}` })
          InfoRow({ label: '连接参数', value: this.snap.connInterval < 0 ? '-' :
            `${this.snap.connInterval} / ${this.snap.connLatency} / ${this.snap.connTimeout}` })
          InfoRow({ label: '固件镜像', value: this.snap.imageAbi.length > 0 ? this.snap.imageAbi : '-' })
        }
      }
      .width('100%')
    }
  }

  /**
   * #29 / #83 / #86：两套键位说明。
   * 默认只讲玩家语言「配置 1（常用 / 自动）」「配置 2（备用 / 手动）」；A/M 空间只在专业模式补充。
   */
  @Builder
  xyHelpCard(): void {
    SectionCard({ title: '两套键位（配置 1 / 配置 2）' }) {
      Column({ space: 6 }) {
        Row() {
          Column({ space: 3 }) {
            Text(this.slotTitle(1))
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Text('Win+Alt+1 切换')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Column({ space: 3 }) {
            Text(this.slotTitle(2))
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Text('Win+Alt+2 切换')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text('?')
            .fontSize($r('app.float.font_card_title'))
            .fontColor($r('app.color.brand_text'))
            .width($r('app.float.touch_min'))
            .height($r('app.float.touch_min'))
            .textAlign(TextAlign.Center)
            .focusable(true)
            .tabIndex(0)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.showXyHelp();
            })
            .accessibilityText('查看两套键位使用说明')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
        }
        .width('100%')
        Text('游戏中按 Win+Alt+1 / 2 切换两套键位；配置写入键盘后可脱离 App 使用。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(16)
      }
      .width('100%')
    }
  }

  /** #86：两套键位的玩家语言标题（专业模式才补 A/M 空间） */
  private slotTitle(slot: number): string {
    if (slot === 1) {
      return this.snap.developerMode ? '配置 1（常用 / 自动 · A 空间）' : '配置 1（常用 / 自动）';
    }
    return this.snap.developerMode ? '配置 2（备用 / 手动 · M 空间）' : '配置 2（备用 / 手动）';
  }

  private showXyHelp(): void {
    let message: string = '* 两套键位是什么？\n' +
      '键盘里可以保存两套键位：配置 1（常用 / 自动）和配置 2（备用 / 手动），' +
      '游戏中按 Win+Alt+1 / 2 随时切换。\n\n' +
      '* 怎么把方案写进键盘？\n' +
      '首页 → 选择方案 / 换游戏 → 写入键盘；或在编辑器「保存 / 更多」菜单里选' +
      '「保存到键盘 · 配置 1（常用 / 自动）」或「配置 2（备用 / 手动）」。\n' +
      '写入后可以脱离 App 使用，无需保持 App 在前台。\n\n' +
      '* 会互相覆盖吗？\n' +
      '写入配置 1 只覆盖配置 1 原来的内容，写入配置 2 只覆盖配置 2，不会影响另一套。';
    if (this.snap.developerMode) {
      message += '\n\n* 技术说明\n配置 1 = A 空间、配置 2 = M 空间；两者共用写入通道 0x2102，' +
        '由包头 header[3] 区分（1 = A，2 = M），读取分别走 0x2102 / 0x2103。';
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '两套键位（配置 1 / 配置 2）',
        message: message,
        primaryButton: {
          value: '知道了',
          action: (): void => {
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '两套键位说明弹窗失败', e);
    }
  }

  @Builder
  actionCard(): void {
    SectionCard({ title: '操作' }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          ActionTile({
            title: '刷新设备信息',
            desc: '重新读一次设备信息',
            isEnabled: this.snap.connected,
            onTap: async (): Promise<void> => {
              await this.hub.refreshInfo();
              showToast(this.getUIContext(), '设备信息查询已发送', AppConst.TOAST_DEFAULT_MS);
            }
          })
            .layoutWeight(1)
          // #44：两个方向都是「用户主动在设备页切换模式」→ 会写入持久化偏好（persist=true）；
          // 当前设备处于 HID 时提供「切回配置模式」，让用户能把自己选的 HID 偏好改回 App 管理（CONFIG）。
          ActionTile({
            title: this.snap.connectType === HjConnectType.HID ? '切回配置模式（App 设置）' : '当普通蓝牙键盘用',
            desc: this.snap.connectType === HjConnectType.HID ? '恢复由 App 管理键盘，写入偏好' : '切换后到系统蓝牙里配对',
            primary: this.snap.connected,
            isEnabled: this.snap.connected,
            onTap: (): void => {
              if (this.snap.connectType === HjConnectType.HID) {
                this.switchConfig();
              } else {
                this.switchHid();
              }
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        // 查看连接参数是排障件，仅专业模式显示（减少普通玩家的干扰项）；
        // 断开/重连保留为常显
        if (this.snap.developerMode) {
          Row({ space: 10 }) {
            ActionTile({
              title: '查看连接参数',
              desc: '刷新连接的详细参数',
              isEnabled: this.snap.connected,
              onTap: (): void => {
                this.hub.refreshInfo();
              }
            })
              .layoutWeight(1)
            ActionTile({
              title: this.snap.connected ? '断开连接' : '重新连接',
              desc: this.snap.connected ? '断开与键盘的连接' : '连接上次用的键盘',
              isEnabled: this.snap.connected || this.snap.deviceId.length > 0,
              onTap: (): void => {
                if (this.snap.connected) {
                  this.hub.disconnect();
                } else {
                  this.reconnectBleWithPermission();
                }
              }
            })
              .layoutWeight(1)
          }
          .width('100%')
        } else {
          Row({ space: 10 }) {
            ActionTile({
              title: this.snap.connected ? '断开连接' : '重新连接',
              desc: this.snap.connected ? '断开与键盘的连接' : '连接上次用的键盘',
              isEnabled: this.snap.connected || this.snap.deviceId.length > 0,
              onTap: (): void => {
                if (this.snap.connected) {
                  this.hub.disconnect();
                } else {
                  this.reconnectBleWithPermission();
                }
              }
            })
              .layoutWeight(1)
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  /**
   * 压枪配置（原版 DeviceInfoActivity 的 cs_config 区块 + dialog_gunconfig_setting 编辑弹窗）：
   * 0x2010 当前档位（value[0]，界面显示「当前：N+1」）、0x2011 四组力度（value[0..3] & 0xFF）。
   * 点任一数值 → 滑动条编辑（范围 0..100，原版 seekbar max=100）→ 确认后整包写回 0x2011
   * （DeviceInfoActivity.writeConfig：new byte[]{a0,a1,a2,a3}）。
   */
  @Builder
  recoilCard(): void {
    SectionCard({
      title: '4 档压枪力度',
      subtitle: this.recoilSubtitle()
    }) {
      Column({ space: 10 }) {
        if (this.snap.connected && !this.canSetRecoil()) {
          // 门禁（#11）：非 V2 或非 type 3/6 机型不展示任何写入控件，只给出原因
          Text(this.recoilUnavailableReason())
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        } else {
          // #82-3：「压枪档 1–4」切换（复用原 4 组力度控件）——点选后作为当前编辑/复制目标
          Row({ space: 10 }) {
            ForEach(this.recoilValues(), (v: number, idx: number) => {
              Stack({ alignContent: Alignment.TopEnd }) {
                Column({ space: 4 }) {
                  Text(`压枪档 ${idx + 1}`)
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_tertiary'))
                  Text(this.recoilReady() ? `${v}` : '--')
                    .fontSize($r('app.float.font_metric'))
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.snap.xyRecoilCur === idx ? $r('app.color.brand_text') : $r('app.color.text_primary'))
                  if (this.snap.xyRecoilCur === idx) {
                    Text('键盘当前档')
                      .fontSize($r('app.float.font_caption'))
                      .fontColor($r('app.color.brand_text'))
                  } else if (this.recoilEditIdx === idx) {
                    Text('正在编辑')
                      .fontSize($r('app.float.font_caption'))
                      .fontColor($r('app.color.text_tertiary'))
                  } else if (!this.recoilReady()) {
                    // #146：空闲/未读取槽位的生效条件说明——先读取才有力度可切，避免玩家以为快捷键能直接生效
                    Text('需先读取')
                      .fontSize($r('app.float.font_caption'))
                      .fontColor($r('app.color.text_tertiary'))
                  }
                }
                .width('100%')
                .padding({ top: 8, bottom: 8 })

                // #146：角标标注该槽位对应的游戏内热键（见 RECOIL_HOTKEYS 注释的文案来源）
                Text(DevicePage.RECOIL_HOTKEYS[idx])
                  .fontSize($r('app.float.font_micro'))
                  .fontColor($r('app.color.text_tertiary'))
                  .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                  .backgroundColor($r('app.color.bg_card_alt'))
                  .borderRadius($r('app.float.radius_pill'))
                  .margin({ top: 4, right: 4 })
              }
              .layoutWeight(1)
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .borderRadius($r('app.float.radius_card'))
              .backgroundColor(this.recoilEditIdx === idx ? $r('app.color.brand_soft') : $r('app.color.btn_secondary_bg'))
              .onClick(() => {
                if (this.recoilBusy) {
                  showToast(this.getUIContext(), '正在写入压枪配置，请稍候…', AppConst.TOAST_DEFAULT_MS);
                  return;
                }
                this.recoilEditIdx = idx;
                this.recoilSlotTouched = true;
                if (!this.canSetRecoil()) {
                  showToast(this.getUIContext(), `压枪配置不可用：${this.recoilUnavailableReason()}`, AppConst.TOAST_DEFAULT_MS);
                  return;
                }
                if (!this.recoilReady()) {
                  showToast(this.getUIContext(), '还没读到键盘里的压枪力度，请先点「从键盘读取 4 档」（避免把其它档位清零）', AppConst.TOAST_DEFAULT_MS);
                  return;
                }
                // #38：重建 dialog，确保第 2–4 组使用本次 slot/value
                this.openRecoilDialog(idx + 1, v);
              })
              .accessibilityText(`压枪档 ${idx + 1}，快捷键 ${DevicePage.RECOIL_HOTKEYS[idx]}，` +
                `压枪力度 ${this.recoilReady() ? v : '未读取'}${this.recoilEditIdx === idx ? '，正在编辑' : ''}`)
              .accessibilityRole(AccessibilityRoleType.BUTTON)
            }, (v: number, idx: number) => `recoil-${idx}-${v}`)
          }
          .width('100%')

          // 4 档快捷键说明：#199 起辅助射击(type20)属性面板已补齐——这里同时给出编辑器里的力度入口。
          Text('游戏中按 Win/Ctrl + 1 / 2 / 3 / 4 快捷切换第 1–4 组压枪力度；力度可在本页调节，' +
            '也可在编辑器点开火键（鼠标键）→ 左栏「辅助射击」→「配置 1~4」调力度 → 保存到键盘。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .lineHeight(16)

          Row({ space: 10 }) {
            Text(`正在编辑：压枪档 ${this.recoilEditIdx + 1}`)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
            Button('从键盘读取 4 档')
              .height($r('app.float.touch_min'))
              .fontSize($r('app.float.font_body'))
              .backgroundColor($r('app.color.btn_secondary_bg'))
              .fontColor($r('app.color.text_primary'))
              .enabled(this.snap.connected && !this.recoilBusy)
              .onClick(() => {
                this.recoilSlotTouched = false;
                this.hub.refreshXiaoyaoStatus();
              })
              .accessibilityText('从键盘读取 4 档辅助射击存档')
          }
          .width('100%')

          // 从外设 4 组存档复制一组到「当前编辑配置」：整包写回 0x2011（目标组=源组力度），需确认
          Text(`复制键盘里的存档到当前压枪档（压枪档 ${this.recoilEditIdx + 1}）：`)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
          Row({ space: 6 }) {
            ForEach(this.recoilValues(), (v: number, idx: number) => {
              Button(`存档 ${idx + 1}`)
                .layoutWeight(1)
                .height($r('app.float.touch_min'))
                .padding(0)
                .fontSize($r('app.float.font_body'))
                .backgroundColor($r('app.color.btn_secondary_bg'))
                .fontColor($r('app.color.text_primary'))
                .enabled(this.canSetRecoil() && this.recoilReady() && idx !== this.recoilEditIdx && !this.recoilBusy)
                .onClick(() => {
                  this.confirmCopyRecoil(idx);
                })
                .accessibilityText(`复制键盘存档 ${idx + 1} 到当前压枪档`)
            }, (v: number, idx: number) => `copy-recoil-${idx}-${v}`)
          }
          .width('100%')

          Row({ space: 10 }) {
            Text(`${DevicePage.RECOIL_COUNT} 档压枪力度：每档 ${DevicePage.RECOIL_MIN}–${DevicePage.RECOIL_MAX}，数值越大压枪越强`)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .layoutWeight(1)
          }
          .width('100%')

          if (this.recoilBusy) {
            Text('正在写入压枪档…')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.warning'))
              .width('100%')
          }
        }
      }
      .width('100%')
    }
  }

  /**
   * 压枪写入是否可用（Issue #11）：仅 V2 且型号 type∈{3,6}（K3/King1、Kmax/D3/D4，对应 adh/adj 继承链）。
   * 依据：DeviceInfoActivity.java:571-584 只在策略是 adh 时才写 0x2011，否则隐藏 csConfig；
   * d.java:293-311 中 type 6→adj、type 3→adh 均继承 adh→adl，其它 V2 策略（type 4/8）不继承 adh。
   */
  private canSetRecoil(): boolean {
    return this.snap.connected && this.isV2() && this.snap.capability.supportsRecoil;
  }

  /** 压枪区块不可写原因（空串表示可写） */
  private recoilUnavailableReason(): string {
    if (!this.snap.connected) {
      return '未连接';
    }
    if (!this.isV2()) {
      return this.snap.developerMode
        ? '压枪配置仅支持 V2 协议设备；当前设备为旧版协议，无 0x2011 写入路径'
        : '当前键盘不支持压枪配置（仅部分新款键盘支持）';
    }
    if (!this.snap.capability.supportsRecoil) {
      return this.snap.developerMode
        ? '当前机型不支持压枪配置（仅 K3/King1、Kmax/D3/D4 系 V2 设备支持写入 0x2011）'
        : '当前键盘型号暂不支持压枪配置';
    }
    return '';
  }

  private recoilSubtitle(): string {
    if (!this.snap.connected) {
      return '未连接';
    }
    if (!this.canSetRecoil()) {
      return '不支持';
    }
    return this.snap.xyRecoilCur < 0 ? '未读取' : `当前：${this.snap.xyRecoilCur + 1}`;
  }

  /**
   * 是否已从设备读到压枪基线（0x2011 至少 4 字节）。
   * 未读到时**禁止编辑**：原版是进页即先读再用读回值回填（DeviceInfoActivity:219-220 +
   * showConfigDialog:552-553 用 mConfigs.a[i]），本仓若在未读到基线时用 0 填充再整包写回，
   * 会把设备里其余 3 组的真实力度清零（复核指出的高危项）。
   */
  private recoilReady(): boolean {
    return this.snap.xyRecoilParam.length > 0 && this.recoilValues().length === DevicePage.RECOIL_COUNT;
  }

  /** 从快照的十六进制串解析 4 组压枪力度（HjProtocol.toHex 输出形如 "0A 14 1E 28"） */
  private recoilValues(): Array<number> {
    const out: Array<number> = [];
    for (let i = 0; i < DevicePage.RECOIL_COUNT; i++) {
      out.push(0);
    }
    const hex: string = this.snap.xyRecoilParam;
    if (hex.length === 0) {
      return out;
    }
    const parts: Array<string> = hex.split(' ');
    for (let i = 0; i < DevicePage.RECOIL_COUNT && i < parts.length; i++) {
      const v: number = parseInt(parts[i], 16);
      out[i] = isNaN(v) ? 0 : (v & 0xFF);
    }
    return out;
  }

  /** 保存某一组压枪力度：整包写回 0x2011（原版对 4 组一起写） */
  private async saveRecoil(slot: number, value: number): Promise<void> {
    if (this.recoilBusy) {
      showToast(this.getUIContext(), '正在写入压枪配置，请稍候…', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    if (!this.canSetRecoil()) {
      showToast(this.getUIContext(), `压枪配置不可写：${this.recoilUnavailableReason()}`, AppConst.TOAST_DEFAULT_MS);
      return;
    }
    if (!this.recoilReady()) {
      showToast(this.getUIContext(), '未读到压枪基线，已取消（避免覆盖设备里的其它组）', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const cur: Array<number> = this.recoilValues();
    const idx: number = slot - 1;
    if (idx < 0 || idx >= DevicePage.RECOIL_COUNT) {
      return;
    }
    cur[idx] = Math.max(DevicePage.RECOIL_MIN, Math.min(DevicePage.RECOIL_MAX, value)) & 0xFF;
    const payload: Uint8Array = new Uint8Array(4);
    for (let i = 0; i < DevicePage.RECOIL_COUNT; i++) {
      payload[i] = cur[i] & 0xFF;
    }
    this.recoilBusy = true;
    try {
      const rc: number = await this.hub.writeRecoilConfig(payload);
      if (rc === XyConst.ERR_OK) {
        showToast(this.getUIContext(), `已保存第 ${slot} 组压枪力度：${cur[idx]}`, AppConst.TOAST_DEFAULT_MS);
      } else {
        showToast(this.getUIContext(), `保存压枪配置失败：${XyConst.describeError(rc)}`, AppConst.TOAST_DEFAULT_MS);
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('xy', `保存压枪配置异常：code=${err.code} message=${err.message}`, e);
      showToast(this.getUIContext(), `保存压枪配置异常：${err.code} ${err.message}`, AppConst.TOAST_LONG_MS);
    } finally {
      this.recoilBusy = false;
    }
  }

  /**
   * #82-3：从外设 4 组辅助射击存档里选一组，复制到「当前编辑配置」（recoilEditIdx）。
   * 语义：读写同一条 0x2011（4 字节 = 4 组力度，DeviceInfoActivity.writeConfig 整包写回）。
   * 0x2010（当前档）原版只读不写（g.java 只声明 UUID、DeviceInfoActivity 无写路径），
   * 游戏内 Win/Ctrl+1..4 切档由设备固件处理，App 不改写 0x2010。
   * 复制 = 目标组力度替换为源组力度，再整包写 0x2011 → writeRecoilConfig 会重新探读刷新快照。
   */
  private confirmCopyRecoil(sourceIdx: number): void {
    if (this.recoilBusy) {
      showToast(this.getUIContext(), '正在写入压枪配置，请稍候…', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    if (!this.canSetRecoil()) {
      showToast(this.getUIContext(), `压枪配置不可写：${this.recoilUnavailableReason()}`, AppConst.TOAST_DEFAULT_MS);
      return;
    }
    if (!this.recoilReady()) {
      showToast(this.getUIContext(), '未读到压枪基线，已取消（避免覆盖设备里的其它组）', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const target: number = this.recoilEditIdx;
    if (sourceIdx < 0 || sourceIdx >= DevicePage.RECOIL_COUNT || sourceIdx === target) {
      return;
    }
    const vals: Array<number> = this.recoilValues();
    try {
      this.getUIContext().showAlertDialog({
        title: '复制键盘存档到当前压枪档',
        message: `将把键盘存档 ${sourceIdx + 1} 的力度（${vals[sourceIdx]}）复制到压枪档 ${target + 1}` +
          `（当前 ${vals[target]}），会覆盖压枪档 ${target + 1} 当前力度并写回键盘。是否继续？`,
        // #169：复制会覆盖压枪档并写回键盘 → 取消放 primary 并默认聚焦，危险动作放 secondary（危险色）。
        primaryButton: {
          value: '取消',
          defaultFocus: true,
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '复制并写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doCopyRecoil(sourceIdx);
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '复制压枪存档确认弹窗失败', e);
    }
  }

  private async doCopyRecoil(sourceIdx: number): Promise<void> {
    if (this.recoilBusy) {
      showToast(this.getUIContext(), '正在写入压枪配置，请稍候…', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    if (!this.canSetRecoil()) {
      showToast(this.getUIContext(), `压枪配置不可写：${this.recoilUnavailableReason()}`, AppConst.TOAST_DEFAULT_MS);
      return;
    }
    if (!this.recoilReady()) {
      showToast(this.getUIContext(), '未读到压枪基线，已取消（避免覆盖设备里的其它组）', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const target: number = this.recoilEditIdx;
    if (sourceIdx < 0 || sourceIdx >= DevicePage.RECOIL_COUNT || target < 0 ||
      target >= DevicePage.RECOIL_COUNT || sourceIdx === target) {
      return;
    }
    const cur: Array<number> = this.recoilValues();
    cur[target] = cur[sourceIdx] & 0xFF;
    const payload: Uint8Array = new Uint8Array(4);
    for (let i = 0; i < DevicePage.RECOIL_COUNT; i++) {
      payload[i] = cur[i] & 0xFF;
    }
    this.recoilBusy = true;
    try {
      const rc: number = await this.hub.writeRecoilConfig(payload);
      if (rc === XyConst.ERR_OK) {
        showToast(this.getUIContext(),
          `已复制键盘存档 ${sourceIdx + 1} 到当前压枪档（压枪档 ${target + 1}）`, AppConst.TOAST_DEFAULT_MS);
      } else {
        showToast(this.getUIContext(), `复制键盘存档失败：${XyConst.describeError(rc)}`, AppConst.TOAST_DEFAULT_MS);
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('xy', `复制外设存档异常：code=${err.code} message=${err.message}`, e);
      showToast(this.getUIContext(), `复制外设存档异常：${err.code} ${err.message}`, AppConst.TOAST_LONG_MS);
    } finally {
      this.recoilBusy = false;
    }
  }

  @Builder
  settingCard(): void {
    SectionCard({ title: '键盘上的设置', subtitle: !this.snap.connected ? '未连接' : (this.snap.developerMode ? (this.isV2() ? 'V2 协议' : 'V1 协议') : '可修改') }) {
      Column({ space: 12 }) {
        // 触摸板模式
        Column({ space: 6 }) {
          Row() {
            Text('触摸板模式')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Blank()
            Text(this.settingReason('pad'))
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')

          Row({ space: 10 }) {
            Button('绝对')
              .layoutWeight(1)
              .height($r('app.float.touch_min'))
              .backgroundColor(this.snap.padType === HjPadType.ABSOLUTE ?
                $r('app.color.brand') : $r('app.color.btn_secondary_bg'))
              .fontColor(this.snap.padType === HjPadType.ABSOLUTE ?
                $r('app.color.text_on_brand') : $r('app.color.text_primary'))
              .borderRadius($r('app.float.radius_button'))
              .enabled(this.canSetPadType())
              .onClick(async () => {
                const ok: boolean = await this.hub.setPadType(HjPadType.ABSOLUTE);
                showToast(this.getUIContext(), ok ? '触摸板=绝对 已生效' : '触摸板=绝对 设置失败（见错误提示）', AppConst.TOAST_DEFAULT_MS);
              })
              .accessibilityText('设置触摸板为绝对模式')
              .accessibilitySelected(this.snap.padType === HjPadType.ABSOLUTE)
            Button('相对')
              .layoutWeight(1)
              .height($r('app.float.touch_min'))
              .backgroundColor(this.snap.padType === HjPadType.RELATIVE ?
                $r('app.color.brand') : $r('app.color.btn_secondary_bg'))
              .fontColor(this.snap.padType === HjPadType.RELATIVE ?
                $r('app.color.text_on_brand') : $r('app.color.text_primary'))
              .borderRadius($r('app.float.radius_button'))
              .enabled(this.canSetPadType())
              .onClick(async () => {
                const ok: boolean = await this.hub.setPadType(HjPadType.RELATIVE);
                showToast(this.getUIContext(), ok ? '触摸板=相对 已生效' : '触摸板=相对 设置失败（见错误提示）', AppConst.TOAST_DEFAULT_MS);
              })
              .accessibilityText('设置触摸板为相对模式')
              .accessibilitySelected(this.snap.padType === HjPadType.RELATIVE)
          }
          .width('100%')
        }

        Divider().color($r('app.color.divider'))

        // 键位槽
        Column({ space: 6 }) {
          Row() {
            Text('PUBG 键位（1-8 组）')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Blank()
            Text(this.settingReason('keymap'))
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')

          // 4 × 2 槽位网格：每个热区≥44vp，且当前读取的槽位有明确选中态。
          this.keymapSlotRow(1)
          this.keymapSlotRow(5)

          if (this.keymapHint.length > 0) {
            Text(this.keymapHint)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          }

          if (this.snap.cjzcKeys.length > 0) {
            Text(`槽位 ${this.snap.cjzcSlot} 回包：${this.cjzcNames(this.snap.cjzcKeys)}`)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .width('100%')
              .padding(8)
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
          }

          if (this.capturing) {
            Text(`录制中（${this.capturedKeys.length}/7）：${this.cjzcNames(this.capturedKeys)}`)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.warning'))
              .width('100%')
          }

          Row({ space: 10 }) {
            ActionTile({
              title: this.capturing ? '停止录制' : '录制 7 个键',
              desc: this.capturing ? '按设备上的键依次录入' : '按下要绑定的键',
              isEnabled: this.canSetKeymap(),
              onTap: (): void => {
                if (this.capturing) {
                  this.capturing = false;
                } else {
                  this.startCapture();
                }
              }
            })
              .layoutWeight(1)
            ActionTile({
              title: `写入槽位 ${this.targetSlot}`,
              desc: this.capturedKeys.length === 7 ? '覆盖该槽位 7 个键' : '需先录满 7 个键',
              isEnabled: this.canSetKeymap() && this.capturedKeys.length === 7 && !this.capturing,
              onTap: (): void => {
                this.confirmWriteKeymap();
              }
            })
              .layoutWeight(1)
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  keymapSlotRow(start: number): void {
    Row({ space: 8 }) {
      ForEach([start, start + 1, start + 2, start + 3], (slot: number) => {
        Button(`${slot}`)
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .padding(0)
          .fontSize($r('app.float.font_body'))
          .fontWeight(FontWeight.Medium)
          .backgroundColor(this.targetSlot === slot ? $r('app.color.brand') : $r('app.color.btn_secondary_bg'))
          .fontColor(this.targetSlot === slot ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
          .borderRadius($r('app.float.radius_button'))
          .enabled(this.canSetKeymap())
          .onClick(() => {
            this.targetSlot = slot;
            this.hub.requestKeymap(slot);
            this.keymapHint = `已请求键位槽 ${slot}，回包稍后显示`;
          })
          .accessibilityText(`读取键位槽 ${slot}`)
          .accessibilitySelected(this.targetSlot === slot)
      }, (slot: number) => `slot-${slot}`)
    }
    .width('100%')
  }

  @Builder
  firmwareCard(): void {
    SectionCard({ title: '固件升级', subtitle: '暂不提供，避免变砖' }) {
      Column({ space: 6 }) {
        InfoRow({ label: '当前固件', value: this.snap.firmwareText() })
        InfoRow({ label: '芯片型号', value: this.snap.ic < 0 ? '-' : `${this.snap.ic}` })
        InfoRow({ label: '固件镜像', value: this.snap.imageAbi.length > 0 ? this.snap.imageAbi : '-' })
        InfoRow({ label: '升级链路判定', value: this.oadText() })
        Text('升级链路：主固件走 TI 风格 OAD（服务 F000FFC0），兼容固件走 Chip559 OAD（F000FFD0），' +
          '数据统一为 16 字节块写入，设备 notify 驱动逐块推进。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        Text('为避免设备变砖，本版本只读不写：原实现无回读校验、无断点续传、进度≥99% 时错误会被当作成功。' +
          '写入功能需在真实设备上完成断电/断连/CRC 校验联调后再开放。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.warning'))
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  servicesCard(): void {
    SectionCard({ title: this.snap.developerMode ? 'GATT 服务' : '技术服务列表', subtitle: this.showServices ? '点击收起' : '点击展开' }) {
      Column({ space: 8 }) {
        Text(this.snap.servicesText.length > 0
          ? (this.showServices ? this.snap.servicesText : '已获取服务列表，展开查看')
          : '连接后可以看设备提供的服务')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .fontFamily('monospace')
          .width('100%')
          .maxLines(this.showServices ? 60 : 1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .focusable(true)
      .tabIndex(0)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.showServices = !this.showServices;
      })
      .accessibilityText(this.showServices ? '收起 GATT 服务列表' : '展开 GATT 服务列表')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
    }
  }

  // ---------------- 逻辑 ----------------

  private canSetPadType(): boolean {
    return this.snap.connected && !this.isV2() && this.snap.capability.supportsPadType;
  }

  private canSetKeymap(): boolean {
    return this.snap.connected && !this.isV2() && this.snap.capability.supportsKeymapSlot;
  }

  private settingReason(kind: string): string {
    if (!this.snap.connected) {
      return '未连接';
    }
    if (this.isV2()) {
      return '这台设备不支持该操作';
    }
    if (kind === 'pad' && !this.snap.capability.supportsPadType) {
      return '该型号不支持';
    }
    if (kind === 'keymap' && !this.snap.capability.supportsKeymapSlot) {
      return '该型号不支持';
    }
    return '可用';
  }

  /** #44：用户主动在设备页切回配置模式（App 管理）→ 写入持久化偏好 CONFIG（与「当普通蓝牙键盘用」互逆） */
  private async switchConfig(): Promise<void> {
    const ok: boolean = await this.hub.setConnectType(HjConnectType.CONFIG, true);
    if (ok) {
      showToast(this.getUIContext(), '已切换为配置模式（App 管理），并记为偏好', AppConst.TOAST_DEFAULT_MS);
    } else {
      showToast(this.getUIContext(), '切换失败，请查看页面提示或重试', AppConst.TOAST_DEFAULT_MS);
    }
  }

  private async switchHid(): Promise<void> {
    // #44：用户主动在设备页选择「当普通蓝牙键盘用」→ 写入持久化偏好（persist=true 默认值），
    // 下次连接初始化会直接以 HID 启动；进入编辑器/设备测试时仍会临时切 CONFIG。
    const ok: boolean = await this.hub.setConnectType(HjConnectType.HID, true);
    if (ok) {
      showToast(this.getUIContext(), '已发送切换命令；请断开后到系统蓝牙里配对', AppConst.TOAST_DEFAULT_MS);
    } else {
      showToast(this.getUIContext(), '切换失败，请查看页面提示或重试', AppConst.TOAST_DEFAULT_MS);
    }
  }
}
