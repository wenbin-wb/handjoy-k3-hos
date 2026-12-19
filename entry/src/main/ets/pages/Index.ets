/**
 * 应用主框架：Navigation 路由宿主 + 首页。
 * 规范：Navigation + NavPathStack 多页路由（官方推荐），响应式断点适配手机/平板，
 * 首启隐私声明，全量资源化字符串/颜色。
 */
import { common } from '@kit.AbilityKit';
import { access } from '@kit.ConnectivityKit';
import { ConnSnapshot } from '../ble/HjSession';
import { HjScanItem } from '../ble/HjBleCentral';
import { YouyanSnapshot } from '../ble/YouyanSession';
import { ActiveDeviceSnapshot, DeviceHub, DeviceListener, LinkKind } from '../common/DeviceHub';
import { RouteName, AppConst, StoreKey } from '../common/AppConst';
import { SettingsStore } from '../common/SettingsStore';
import { PermissionUtil, PermState, PermRequestResult } from '../common/PermissionUtil';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, StatusChip, InfoRow } from '../view/Widgets';
import { IconBadge, ListRow, UiButton } from '../view/DesignComponents';
import { compactDeviceName, deviceModelImage, deviceModelImageByName, rssiImage, rssiLabel } from '../view/DeviceArt';
import { DeviceSwitcherSheet } from '../view/DeviceSwitcherSheet';
import { PageContainer } from '../view/PageContainer';
import { SafeAreaWatcher, SafeInsets } from '../view/SafeArea';
import { showToast } from '../view/Toast';
import { AppLog } from '../common/AppLog';
import { DevicePage } from './DevicePage';
import { InputPage } from './InputPage';
import { PresetPage } from './PresetPage';
import { EditorPage } from './EditorPage';
import { DiagnosePage } from './DiagnosePage';
import { SettingsPage } from './SettingsPage';
import { AboutPage } from './AboutPage';
import { HelpPage } from './HelpPage';
import { KeepAlive } from '../service/KeepAlive';

/**
 * #160：首次连接 3 步引导的「不再提示」标记按连接方式拆成两个 key（BLE/USB 文案完全不同，见
 * `firstConnectGuide`），启动时已由 EntryAbility 绑定持久化并完成旧 key 一次性迁移。
 */
function homeGuideKeyFor(kind: LinkKind): string {
  return kind === LinkKind.USB ? StoreKey.HOME_GUIDE_DISMISSED_USB : StoreKey.HOME_GUIDE_DISMISSED_BLE;
}

@Entry
@Component
struct Index {
  pathStack: NavPathStack = new NavPathStack();
  @State tier: number = ScreenTier.COMPACT;
  /** 统一“当前设备”快照：首页所有设备卡只认它（不再同时看 BLE / USB 两套） */
  @State hubSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  /** #94：全局写入信号（值不用于展示；用于在 PresetPage/EditorPage 写成功后触发首页重算） */
  @StorageProp('last_applied_preset') appliedSignal: string = '';
  /** #129⑤：设置页切换布局档位后递增的序号（AppStorage 非持久化键）→ 首页立即重算 tier */
  @StorageProp('layout_override_seq') @Watch('onLayoutOverrideSeq') layoutOverrideSeq: number = 0;
  /**
   * #171：设置页「重置本地设置」后递增的跨页信号（同 AppStorageKey.RESET_SEQ='reset_seq'）。
   * 普通模式下 developerMode 仍为 false，onState 不会走 syncFromSettings，故单独监听重读隐私同意。
   */
  @StorageProp('reset_seq') @Watch('onResetSeq') resetSeq: number = 0;
  /** #129④：上次扫描时间（HH:mm）；扫描结果清空后空态仍能显示 */
  @State lastScanTime: string = '';
  @State snap: ConnSnapshot = new ConnSnapshot();
  @State scanItems: Array<HjScanItem> = [];
  @State privacyVisible: boolean = false;
  @State privacyAgreed: boolean = false;
  /** 蓝牙权限：PermState.UNKNOWN/GRANTED/DENIED/BLOCKED（已拒绝且系统不再弹窗） */
  @State permState: number = PermState.UNKNOWN;
  /** 最近一次连接/扫描错误（#25：蓝牙未开等给出持续引导而非一闪而过的 toast） */
  @State lastError: string = '';
  /** #129③：用户点「知道了」消掉的那条错误（同一文案不再重复显示） */
  private errorDismissed: string = '';
  /** #116：上次同步的开发者模式；onState 只在它变化时才做偏好/权限同步 */
  private lastDevMode: boolean = false;
  /** #177：系统授权框申请中 → 忽略连点，避免重复弹窗 */
  private permRequesting: boolean = false;
  /** #86：蓝牙开关状态（关闭时才显示引导条） */
  @State btOn: boolean = true;
  /** #86：首次连接 3 步引导（可关闭，不挡主操作） */
  @State guideVisible: boolean = false;
  @State guideDismissed: boolean = false;
  /** #160：guideDismissed 当前对应的连接方式；kind 变化（如首页「切换设备」BLE↔USB）时据此重新按新 kind 的 key 读取 */
  private guideKind: LinkKind = LinkKind.NONE;
  /** #83：固定 header 的左右避让内缩（滚动区由 PageContainer 自己处理） */
  @State headerInsetLeft: number = 0;
  @State headerInsetRight: number = 0;
  @State headerInsetBottom: number = 0;
  /** USB 幽眼自动检测快照（home 生命周期内前台轮询，无配件热插拔 API可用） */
  @State usbSnap: YouyanSnapshot = new YouyanSnapshot();
  @State deviceSwitcherVisible: boolean = false;

  private hub: DeviceHub = DeviceHub.get();
  private hubListener: DeviceListener = new DeviceListener();
  /** #94：应用是否在后台（后台时暂停 2s USB 枚举轮询） */
  private appInBackground: boolean = false;
  private usbPollId: number = -1;
  private usbWatchStarted: boolean = false;
  private static readonly USB_POLL_MS: number = 2000;
  private headerSafeWatcher: SafeAreaWatcher = new SafeAreaWatcher();
  /** 系统蓝牙开关变化：只刷新首页引导条（不用轮询） */
  private btStateCb: (state: access.BluetoothState) => void = (state: access.BluetoothState): void => {
    this.btOn = state === access.BluetoothState.STATE_ON;
  };

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    // #94/#178：「上次由本应用写入」已按设备维度存 SettingsStore；AppStorage 的 last_applied_preset 仅作刷新信号。
    // 引导标记的持久化已在 EntryAbility.onCreate 完成（含旧 key 迁移），这里只读取。
    // #160：尚未连接设备（hubSnap.kind=NONE）时按 BLE key 兜底初始化；真正展示的引导内容
    // 在 syncGuide() 里按连接成功后的实际 kind 重新读取对应 key，兜底值不影响最终显示。
    this.guideKind = this.hubSnap.kind;
    this.guideDismissed = this.loadGuideDismissed(this.guideKind);
    this.hub.init();
    this.lastDevMode = SettingsStore.getDeveloperMode();
    this.hubListener.onState = (s: ActiveDeviceSnapshot): void => {
      const wasConnected: boolean = this.hubSnap.connected;
      const wasScanning: boolean = this.snap.scanning;
      this.hubSnap = s;
      this.snap = s.ble;
      this.usbSnap = s.usb;
      // #75③：连接成功/断开/新一轮扫描时清空上一轮错误，避免旧错误残留。
      if (s.connected || s.errorText.length === 0) {
        this.lastError = '';
      }
      if (s.errorText.length === 0) {
        this.errorDismissed = '';
      }
      // #129④：连接成功 / 断开后清空旧扫描结果，页面上不再挂已不在的设备
      if ((s.connected && !wasConnected) || (wasConnected && !s.connected) ||
        (s.scanning && !wasScanning)) {
        if (this.scanItems.length > 0) {
          this.scanItems = [];
        }
      }
      // #116：不再每次状态广播都查系统权限/偏好（BreakpointUtil + PermissionUtil + access.getState）。
      // 只有开发者模式变化（设置页重置等）才需要同步一次；其余由 onPageShow / AppStorage 信号驱动。
      if (this.lastDevMode !== s.developerMode) {
        this.lastDevMode = s.developerMode;
        this.syncFromSettings();
      }
      this.syncGuide();
    };
    this.hubListener.onScan = (items: Array<HjScanItem>): void => {
      this.scanItems = items;
      this.lastScanTime = Index.clockText(new Date());
    };
    this.hubListener.onError = (msg: string): void => {
      this.lastError = msg;
      showToast(this.getUIContext(), msg, AppConst.TOAST_LONG_MS);
    };
    this.hubListener.onAppBackground = (): void => {
      this.appInBackground = true;
      this.stopUsbWatch();
    };
    this.hubListener.onAppForeground = (): void => {
      this.appInBackground = false;
      if (this.privacyAgreed) {
        this.ensureUsbWatch();
        this.hub.refreshUsbAccessory();
      }
    };
    this.hub.addListener(this.hubListener);
    this.hubSnap = this.hub.snapshot();
    this.snap = this.hubSnap.ble;
    this.usbSnap = this.hubSnap.usb;
    this.syncGuide();
    // #56：上次设备由 ConnSnapshot.lastDeviceId/lastDeviceName 提供（HjSession.init 从偏好灌入），
    // 不再在首页就地改写 snap.deviceId 的冷启动补丁。
    this.scanItems = this.hub.scanResult().slice();

    // 首启隐私声明
    this.privacyAgreed = SettingsStore.getPrivacyAgreed();
    this.privacyVisible = !this.privacyAgreed;

    // #86：监听系统蓝牙开关（授权后 stateChange 回调用于显示/隐藏引导条）
    try {
      access.on('stateChange', this.btStateCb);
    } catch (e) {
      AppLog.warn('ui', '监听蓝牙开关状态失败', e);
    }
    this.refreshBluetoothState();

    // 已同意隐私后：查询蓝牙权限（未授权则等待用户点扫描时申请）
    if (this.privacyAgreed) {
      this.refreshPermission();
      this.ensureUsbWatch();
    } else {
      // 撤回/重置隐私同意后不再枚举 USB，也不保留上一次的 USB 快照。
      this.stopUsbWatch();
      this.usbSnap = new YouyanSnapshot();
      this.deviceSwitcherVisible = false;
    }
    // #83：横屏挖孔屏左右避让（header 在 PageContainer 外，需要自己收一份）
    try {
      const winCtx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.headerSafeWatcher.start(winCtx, (insets: SafeInsets): void => {
        this.headerInsetLeft = insets.left;
        this.headerInsetRight = insets.right;
        this.headerInsetBottom = insets.bottom;
      }, (px: number): number => this.getUIContext().px2vp(px));
    } catch (e) {
      AppLog.warn('ui', '首页 header 安全区初始化失败（保持原边距）', e);
    }
  }

  /** 查询当前蓝牙权限状态 */
  private refreshPermission(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (PermissionUtil.isGranted(ctx)) {
      this.permState = PermState.GRANTED;
    } else if (this.permState !== PermState.BLOCKED) {
      // #177：BLOCKED（已拒绝且系统不再弹窗）在本次进程内保持，用于展示「去系统设置」引导
      this.permState = PermState.DENIED;
    }
    this.refreshBluetoothState();
  }

  /** #86：读取系统蓝牙开关（不能读时按「已开」处理，避免误导） */
  private refreshBluetoothState(): void {
    try {
      this.btOn = access.getState() === access.BluetoothState.STATE_ON;
    } catch (e) {
      AppLog.warn('ui', '读取蓝牙开关状态失败', e);
    }
  }

  /**
   * #177：按需申请蓝牙权限并解析 authResults / dialogShownResults：
   * 区分本次拒绝（可再申请）与系统不再弹窗（只能去系统设置开启）。
   */
  private async askPermission(): Promise<boolean> {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const res: PermRequestResult = await PermissionUtil.request(ctx);
    if (res.granted) {
      this.permState = PermState.GRANTED;
      return true;
    }
    if (res.invalid) {
      this.permState = PermState.DENIED;
      showToast(this.getUIContext(), '蓝牙权限申请无效：请到 系统设置 → 应用 → 权限 中检查后重试',
        AppConst.TOAST_LONG_MS);
      return false;
    }
    if (!res.dialogShown) {
      // authResults=-1 且 dialogShownResults=false：用户此前拒绝且系统不再弹授权框
      this.permState = PermState.BLOCKED;
      this.showPermissionBlockedDialog();
      return false;
    }
    this.permState = PermState.DENIED;
    showToast(this.getUIContext(), '未授予蓝牙权限：请到 设置 → 应用 → 权限 中开启', AppConst.TOAST_DEFAULT_MS);
    return false;
  }

  /**
   * #177：系统不再弹蓝牙授权框 → 说明原因并给「去系统设置」入口
   * （requestPermissionOnSetting）。取消放 primary 并默认聚焦（#169 同口径，Enter 不误触）。
   */
  private showPermissionBlockedDialog(): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '蓝牙权限已被拒绝',
        message: '系统不再弹出蓝牙授权框。\n\n请到系统设置中开启「附近设备」权限后再扫描；' +
          '也可以在 设置 → 应用 → 权限 中手动开启。',
        primaryButton: {
          value: '取消',
          defaultFocus: true,
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '去系统设置',
          fontColor: $r('app.color.brand_text'),
          action: (): void => {
            this.openPermissionSettings();
          }
        }
      });
    } catch (e) {
      AppLog.warn('perm', '蓝牙权限引导弹窗打开失败', e);
      showToast(this.getUIContext(), '蓝牙权限已被拒绝且不再弹窗：请到 系统设置 → 应用 → 权限 中开启',
        AppConst.TOAST_LONG_MS);
    }
  }

  /**
   * #177：按需申请蓝牙权限，await 授权成功后自动续跑刚才点击的扫描/连接。
   * 权限已授予则直接续跑；申请中忽略连点，避免重复拉起系统授权框。
   */
  private requestBlePermissionThen(next: () => void): void {
    if (this.permRequesting) {
      return;
    }
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (PermissionUtil.isGranted(ctx)) {
      this.permState = PermState.GRANTED;
      next();
      return;
    }
    this.permRequesting = true;
    this.askPermission().then((ok: boolean): void => {
      this.permRequesting = false;
      if (ok) {
        next();
      }
    }).catch((e: Object): void => {
      this.permRequesting = false;
      AppLog.warn('perm', '蓝牙权限申请流程异常', e);
    });
  }

  /** #177：已拒绝且系统不再弹授权框 → 用官方 requestPermissionOnSetting 引导去系统设置开启 */
  private async openPermissionSettings(): Promise<void> {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ok: boolean = await PermissionUtil.requestOnSetting(ctx);
    if (ok) {
      this.permState = PermState.GRANTED;
      showToast(this.getUIContext(), '蓝牙权限已开启，请重新点扫描', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    if (PermissionUtil.isGranted(ctx)) {
      this.permState = PermState.GRANTED;
      return;
    }
    showToast(this.getUIContext(), '蓝牙权限仍未开启：请到 系统设置 → 应用 → 权限 中开启', AppConst.TOAST_LONG_MS);
  }

  aboutToDisappear(): void {
    this.hub.removeListener(this.hubListener);
    this.stopUsbWatch();
    this.headerSafeWatcher.stop();
    try {
      access.off('stateChange', this.btStateCb);
    } catch (e) {
      AppLog.warn('ui', '解除蓝牙开关监听失败', e);
    }
  }

  /** 同意隐私后开始观察 USB 幽眼：前后台轮询 + 会话快照，让首页与「切换设备」不必单独进页面才知道有设备。 */
  private ensureUsbWatch(): void {
    if (this.usbWatchStarted) {
      return;
    }
    this.usbWatchStarted = true;
    this.hub.refreshUsbAccessory();
    this.usbPollId = setInterval((): void => {
      // Home 在前台期间常驻轮询配件：USB 没有热插拔事件（docs/30 §4），设备页也复用这一份状态。
      // #94：后台已 stopUsbWatch；切到别的路由（Preset/Editor/Device/Input…）时首页被盖住，不再空跑枚举。
      if (this.appInBackground || this.pathStack.size() > 0) {
        return;
      }
      this.hub.refreshUsbAccessory();
    }, Index.USB_POLL_MS);
  }

  private stopUsbWatch(): void {
    if (!this.usbWatchStarted) {
      return;
    }
    this.usbWatchStarted = false;
    if (this.usbPollId >= 0) {
      clearInterval(this.usbPollId);
      this.usbPollId = -1;
    }
  }

  private openDeviceSwitcher(): void {
    this.hub.refreshUsbAccessory();
    this.deviceSwitcherVisible = true;
  }

  /** #129⑤：布局档位覆盖序号变化 → 立即重算 tier（不依赖 onPageShow） */
  private onLayoutOverrideSeq(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
  }

  /**
   * #171：设置页「重置本地设置」完成后（AppStorage.reset_seq 递增）→ 重读隐私同意等状态。
   * 普通模式下 developerMode 仍为 false，onState 不会走 syncFromSettings，此前重置后不弹隐私声明。
   */
  private onResetSeq(): void {
    this.hubSnap = this.hub.snapshot();
    this.snap = this.hubSnap.ble;
    this.usbSnap = this.hubSnap.usb;
    this.syncFromSettings();
  }

  private static clockText(d: Date): string {
    const hh: string = d.getHours().toString().padStart(2, '0');
    const mm: string = d.getMinutes().toString().padStart(2, '0');
    return `${hh}:${mm}`;
  }

  /** #129③：首页错误只保留连接卡内这一处（lastError 与 hubSnap.errorText 合并，不重复渲染两遍） */
  private homeErrorText(): string {
    const msg: string = this.lastError.length > 0 ? this.lastError : this.hubSnap.errorText;
    return msg === this.errorDismissed ? '' : msg;
  }

  private dismissHomeError(): void {
    this.errorDismissed = this.homeErrorText();
    this.lastError = '';
  }

  /** #115：刚刚用的是 USB（现在什么都没连）→ 不能无提示退成旧蓝牙设备页 */
  private usbDisconnected(): boolean {
    return !this.hubSnap.connected && !this.hubSnap.usbDetected && this.hubSnap.lastKind === LinkKind.USB;
  }

  /** #115：首页未连接态同样不展示过时蓝牙名/「重连上次设备」 */
  private bleReconnectUsable(): boolean {
    return !this.usbDisconnected() && this.snap.lastDeviceId.length > 0;
  }

  /** #108：在「切换设备」面板里扫描蓝牙（不关闭面板，结果直接显示在面板的蓝牙卡里） */
  private scanBleFromSwitcher(): void {
    if (this.snap.scanning) {
      this.hub.stopScan();
      return;
    }
    if (this.snap.connecting) {
      return;
    }
    // #177：按需申请权限，授权成功后自动续跑这次扫描
    this.startBleScan();
  }

  private usbModelName(): string {
    return this.hubSnap.usbModel.length > 0 ? this.hubSnap.usbModel : 'USB 幽眼';
  }

  private usbHasDevice(): boolean {
    return this.hubSnap.usbConnected || this.hubSnap.usbDetected;
  }

  /** 打开统一设备页（DEVICE 会按当前设备能力显示 BLE/USB 区块）。 */
  private openDeviceSettings(): void {
    this.deviceSwitcherVisible = false;
    this.pathStack.pushPath({ name: RouteName.DEVICE });
  }

  /**
   * #178：切换设备面板里的显式「设为当前设备」——只切换 active，不关闭面板、不跳页。
   * hub.switchActive emitState → hubSnap 更新 → 面板 chip 与首页设备卡一起刷新。
   */
  private async setActiveDevice(kind: LinkKind): Promise<void> {
    try {
      await this.hub.switchActive(kind);
      this.hubSnap = this.hub.snapshot();
      this.snap = this.hubSnap.ble;
      this.usbSnap = this.hubSnap.usb;
      if (this.hubSnap.kind === kind) {
        const name: string = kind === LinkKind.USB ? this.usbModelName() : compactDeviceName(this.hubSnap.name);
        showToast(this.getUIContext(), `已将当前设备切换为 ${name}`, AppConst.TOAST_DEFAULT_MS);
      } else {
        showToast(this.getUIContext(), '暂时无法切换当前设备（可能正在写入设备），请稍后再试',
          AppConst.TOAST_LONG_MS);
      }
    } catch (e) {
      AppLog.warn('ui', '切换当前设备失败', e);
      showToast(this.getUIContext(), '切换当前设备失败，请重试', AppConst.TOAST_DEFAULT_MS);
    }
  }

  /**
   * 首页 USB 主 CTA：直接尝试打开幽眼（系统会弹 USB 授权，不绕过）。
   * 原版 ConnectQuestionActivity 先试 USB，再 HID/BLE；这里让检测到的 USB 设备先于蓝牙扫描成为唯一主操作。
   */
  private async connectUsbFromHome(): Promise<void> {
    if (this.hubSnap.usb.connecting || this.hubSnap.usbConnected) {
      return;
    }
    this.hub.refreshUsbAccessory();
    const now: ActiveDeviceSnapshot = this.hub.snapshot();
    if (!now.usbDetected) {
      showToast(this.getUIContext(), '未检测到 USB 幽眼，请检查数据线', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    // docs/35 §4.3：连接另一端前要提示当前设备会切换（不强行断开蓝牙，保留随时切回）。
    if (now.connected && now.kind === LinkKind.BLE) {
      this.askSwitchToUsb();
      return;
    }
    await this.doConnectUsb();
  }

  private askSwitchToUsb(): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '切换到 USB 幽眼？',
        message: `当前正在使用 ${compactDeviceName(this.hubSnap.name)}（蓝牙）。连接 USB 幽眼后，首页与各项操作会切换到 USB 设备；` +
          '蓝牙连接保持，可在「切换设备」里再切回。',
        primaryButton: {
          value: '连接 USB',
          action: (): void => {
            this.doConnectUsb();
          }
        },
        secondaryButton: {
          value: '取消',
          action: (): void => {
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '切换 USB 确认弹窗失败', e);
    }
  }

  private async doConnectUsb(): Promise<void> {
    try {
      const ok: boolean = await this.hub.connectUsb();
      this.hubSnap = this.hub.snapshot();
      this.usbSnap = this.hubSnap.usb;
      if (ok) {
        showToast(this.getUIContext(), 'USB 幽眼已连接', AppConst.TOAST_DEFAULT_MS);
      } else {
        const err: string = this.usbSnap.errorText.length > 0 ? this.usbSnap.errorText : '连接 USB 幽眼失败';
        showToast(this.getUIContext(), err, AppConst.TOAST_LONG_MS);
      }
    } catch (e) {
      AppLog.warn('ui', '首页直连 USB 幽眼异常', e);
      showToast(this.getUIContext(), '连接 USB 幽眼失败，可进入 USB 页面重试', AppConst.TOAST_LONG_MS);
    }
  }

  /**
   * 首页「微调当前键位」：
   * - USB D4：USB 无回读 → 用写入成功后自动保存的本地副本进编辑器（没有副本则引导去选方案）；
   * - BLE：维持原入口（进入编辑器后可切换数据/读取键盘）。
   */
  private openFineTune(): void {
    if (this.hubSnap.isUsb()) {
      const mirror: string = this.hub.localMirrorName();
      if (mirror.length === 0) {
        this.showNoMirrorDialog();
        return;
      }
      AppStorage.setOrCreate<string>('editor.pendingSavedName', mirror);
      this.pathStack.pushPath({ name: RouteName.EDITOR });
      return;
    }
    this.pathStack.pushPath({ name: RouteName.EDITOR });
  }

  private showNoMirrorDialog(): void {
    const model: string = this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel : '当前设备';
    try {
      this.getUIContext().showAlertDialog({
        title: '还没有可微调的当前配置',
        message: `${model} 走 USB 直连，协议没有回读，App 读不到设备里现有的键位。\n\n` +
          '请先在「选择方案」里按游戏选一份预设并写入；写入成功后会自动保存一份本地副本，' +
          '下次点「微调当前键位」就能直接修改它。',
        primaryButton: {
          value: '去选择方案',
          action: (): void => {
            this.pathStack.pushPath({ name: RouteName.PRESET });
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
  }

  /** 扫描结果点「连接」：先按需确认蓝牙权限（#177），授权成功后自动续跑连接流程。 */
  private connectScanItem(item: HjScanItem): void {
    this.requestBlePermissionThen((): void => {
      this.confirmConnectScanItem(item);
    });
  }

  /** 扫描结果点「连接」的实际流程：当前已有设备时先提示会切换（USB 与蓝牙可并存，不强行断开）。 */
  private confirmConnectScanItem(item: HjScanItem): void {
    const doConnect = (): void => {
      SettingsStore.saveLastDevice(item.deviceId, item.name);
      this.deviceSwitcherVisible = false;
      this.hub.connectBle(item.deviceId, item.name);
    };
    if (!this.hubSnap.connected) {
      doConnect();
      return;
    }
    const keep: string = this.hubSnap.isUsb() ? '\nUSB 连接会保持，可稍后在「切换设备」里切回。' : '';
    try {
      this.getUIContext().showAlertDialog({
        title: '切换蓝牙设备？',
        message: `当前正在使用 ${compactDeviceName(this.hubSnap.name)}。连接「${item.name.length > 0 ? item.name : '该设备'}」后，` +
          `当前设备会切换到它。${keep}`,
        primaryButton: {
          value: '连接并切换',
          action: (): void => {
            doConnect();
          }
        },
        secondaryButton: {
          value: '取消',
          action: (): void => {
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '切换蓝牙设备确认弹窗失败', e);
    }
  }

  /**
   * #86：连上外设后首次展示 3 步上手引导；断开后收起（已点「不再提示」则不再显示）。
   * #146：USB 幽眼玩家此前看不到任何新手引导（旧条件只认 `isBle()`）——改为蓝牙/USB 都展示，
   * 具体文案按连接方式分支（见 `firstConnectGuide`）。
   * #160：BLE/USB 各自一个「不再提示」key——当前连接方式变化时（如设备切换面板 BLE↔USB）
   * 重新按新 kind 读取对应 key，不再把其中一种的「不再提示」误用到另一种上。
   */
  private syncGuide(): void {
    if (!this.hubSnap.connected) {
      this.guideVisible = false;
      return;
    }
    if (this.guideKind !== this.hubSnap.kind) {
      this.guideKind = this.hubSnap.kind;
      this.guideDismissed = this.loadGuideDismissed(this.guideKind);
      // #160（复核 N1）：切到另一种连接方式时，按其「不再提示」状态同步收起/显示引导
      // （此前只会在 false 时置 true，切到 already-dismissed 的 kind 时旧引导条不会消失）。
      this.guideVisible = !this.guideDismissed;
    }
    if (!this.guideDismissed) {
      this.guideVisible = true;
    }
  }

  /** #160：读取「当前连接方式」对应的引导「不再提示」持久值；未持久化过（理论上不会，EntryAbility 已绑定）则按 false 兜底 */
  private loadGuideDismissed(kind: LinkKind): boolean {
    const key: string = homeGuideKeyFor(kind);
    const seen: boolean | undefined = AppStorage.get<boolean>(key);
    if (seen === undefined) {
      AppStorage.setOrCreate<boolean>(key, false);
      return false;
    }
    return seen;
  }

  private dismissGuide(): void {
    this.guideDismissed = true;
    this.guideVisible = false;
    this.guideKind = this.hubSnap.kind;
    AppStorage.setOrCreate<boolean>(homeGuideKeyFor(this.hubSnap.kind), true);
  }

  /**
   * #94/#178：上次由本应用写入的方案，按当前设备维度读取（BLE deviceId / USB type_serial），K3 与 D4 不串显。
   * 这是 App 写入记录、不是设备回读；无记录一律显示「未记录」，不再用「配置 1」兜底。
   */
  private currentPlanText(): string {
    // 读取 @StorageProp 建立刷新依赖（这个全局值是写入信号，本身可能来自另一台设备，不能直接展示）
    const signal: string = this.appliedSignal;
    if (signal.length >= 0) {
      const name: string = this.hub.currentAppliedPlanName();
      if (name.length > 0) {
        return name;
      }
    }
    return '未记录';
  }

  /** #178：上次由本应用写入的本地时间文本（无记录为空串） */
  private currentPlanTimeText(): string {
    const signal: string = this.appliedSignal;
    if (signal.length >= 0) {
      return this.hub.currentAppliedPlanTimeText();
    }
    return '';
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
      this.ensureUsbWatch();
    } else {
      // 重置/撤回隐私同意后不再枚举 USB，并清掉主页上的 USB 快照。
      this.stopUsbWatch();
      this.usbSnap = new YouyanSnapshot();
      this.deviceSwitcherVisible = false;
    }
    // #86/#160 重置：SettingsPage.doReset 现已同时清两个新 key（HOME_GUIDE_DISMISSED_BLE/USB）
    // 与旧 key；这里按当前连接方式的 key 重新读一次，保证本进程内重置后的状态同步。
    const guideKey: string = homeGuideKeyFor(this.hubSnap.kind);
    const guideSeen: boolean | undefined = AppStorage.get<boolean>(guideKey);
    if (guideSeen !== undefined && guideSeen !== this.guideDismissed) {
      this.guideDismissed = guideSeen;
      this.guideKind = this.hubSnap.kind;
      this.syncGuide();
    }
  }

  onPageShow(): void {
    this.syncFromSettings();
    if (this.privacyAgreed) {
      this.hub.refreshUsbAccessory();
    }
  }

  /** 系统返回：优先关闭首页上的设备切换面板/隐私说明，不直接退出应用。 */
  onBackPress(): boolean {
    if (this.deviceSwitcherVisible) {
      this.deviceSwitcherVisible = false;
      return true;
    }
    if (this.privacyVisible) {
      return true;
    }
    return false;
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
    } else if (name === RouteName.HELP) {
      HelpPage()
    } else if (name === RouteName.YOUYAN) {
      // 旧路由兼容：USB 幽眼页已并入统一设备页（docs/35 P3）。
      DevicePage()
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
      if (this.deviceSwitcherVisible) {
        DeviceSwitcherSheet({
          bleConnected: this.hubSnap.bleConnected,
          bleScanning: this.snap.scanning,
          bleConnecting: this.snap.connecting,
          bleDeviceName: compactDeviceName(this.snap.deviceName),
          bleRssi: this.snap.rssi,
          usbConnected: this.hubSnap.usbConnected,
          usbConnecting: this.hubSnap.usb.connecting,
          usbHasAccessory: this.hubSnap.usbDetected,
          usbModel: this.usbHasDevice() ? this.usbSnap.model : '',
          usbError: this.usbHasDevice() ? this.usbSnap.errorText : '',
          activeKind: this.hubSnap.kind,
          onClose: (): void => {
            this.deviceSwitcherVisible = false;
          },
          onOpenBleInfo: (): void => {
            // #178：纯导航，不再隐式 switchActive
            this.openDeviceSettings();
          },
          onSetActiveBle: (): void => {
            this.setActiveDevice(LinkKind.BLE);
          },
          scanItems: this.scanItems,
          bleScanHit: this.snap.scanHit,
          onScanBle: (): void => {
            this.scanBleFromSwitcher();
          },
          onConnectScan: (item: HjScanItem): void => {
            this.connectScanItem(item);
          },
          onOpenUsb: (): void => {
            if (this.hubSnap.usbConnected) {
              // #178：纯导航，不再隐式 switchActive
              this.openDeviceSettings();
            } else if (this.hubSnap.usbDetected) {
              this.deviceSwitcherVisible = false;
              this.connectUsbFromHome();
            } else {
              this.hub.refreshUsbAccessory();
              showToast(this.getUIContext(), '未检测到 USB 幽眼，请插好数据线后重试', AppConst.TOAST_DEFAULT_MS);
            }
          },
          onSetActiveUsb: (): void => {
            this.setActiveDevice(LinkKind.USB);
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_page'))
  }

  // ---------------- 首页（蓝牙/ USB 自动识别 + 当前设备卡 + 方案主操作 + 分组工具） ----------------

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
    // 以「当前状态 → 第一动作 → 其他工具」的顺序组织首页，不让平铺的功能入口抢走主任务。
    if (!this.hubSnap.connected) {
      this.connectCard()
      if (this.shouldShowScanCard()) {
        this.scanCard()
      }
      this.toolGrid(false)
    } else {
      this.connectedCard()
      if (this.guideVisible) {
        this.firstConnectGuide()
      }
      this.toolGrid(true)
      if (this.hubSnap.developerMode) {
        this.techInfoCard()
      }
    }

    // 扫描结果在未连接时展示；渲染条件要同时覆盖「找到了」和「扫完一个都没找到」两种情况。
    if (this.hubSnap.statusText.length > 0) {
      Text(this.hubSnap.statusText)
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .padding({ top: 2 })
    }
  }

  /** 首页扫描卡片只在未连接且发起过扫描/已有结果时出现。 */
  private shouldShowScanCard(): boolean {
    return !this.hubSnap.connected && (this.scanItems.length > 0 || this.snap.scanHit >= 0);
  }

  private connectHint(): string {
    if (this.usbDisconnected()) {
      return 'USB 幽眼已断开，请重新插好数据线（插上后会自动识别）。';
    }
    if (this.snap.connecting) {
      return `正在连接 ${this.snap.deviceName.length > 0 ? this.snap.deviceName : '设备'}…`;
    }
    if (this.snap.scanning) {
      return `正在搜索附近的设备，已发现 ${this.scanItems.length} 台`;
    }
    if (this.hubSnap.usbDetected) {
      return `USB 直连 · 已自动识别 ${this.usbModelName()}，无需等待蓝牙扫描`;
    }
    if (!this.btOn && !this.usbHasDevice()) {
      return '蓝牙已关闭，请先在系统设置里打开蓝牙';
    }
    if (this.permState === PermState.BLOCKED && !this.usbHasDevice()) {
      return '蓝牙权限已被拒绝且不再弹窗，请点上方「去系统设置」开启';
    }
    if (this.permState !== PermState.GRANTED && !this.usbHasDevice()) {
      return '需要蓝牙权限后才能扫描附近的设备';
    }
    return '打开设备电源，靠近手机后扫描添加';
  }

  /** 首页“扫描附近设备”按钮的统一入口（连接中→取消；扫描中→停止）。 */
  private toggleBleScan(): void {
    if (this.snap.connecting) {
      // #25：连接中可直接取消，不必干等 15s 超时
      this.hub.disconnectBle();
      return;
    }
    if (this.snap.scanning) {
      this.hub.stopScan();
      return;
    }
    this.startBleScan();
  }

  /**
   * #177：蓝牙扫描统一入口——按需申请权限，await 授权成功后自动续跑刚才点的扫描。
   * 蓝牙开关预检放在授权回调里做，避免还没授权就先弹「蓝牙已关闭」。
   */
  private startBleScan(): void {
    this.requestBlePermissionThen((): void => {
      if (!this.btReadyForBle()) {
        return;
      }
      this.hub.scan();
    });
  }

  /** #94/#177：蓝牙开关预检（权限申请由 requestBlePermissionThen 负责）；返回 false 时已给出提示。 */
  private btReadyForBle(): boolean {
    if (!this.btOn) {
      this.refreshBluetoothState();
      if (!this.btOn) {
        showToast(this.getUIContext(), '蓝牙已关闭：请到 系统设置 → 蓝牙 打开后重试', AppConst.TOAST_DEFAULT_MS);
        return false;
      }
    }
    return true;
  }

  /** #94/#177：重连上次设备不能绕过权限与蓝牙开关前置检查；授权成功后自动继续连接。 */
  private reconnectLastDevice(): void {
    if (this.snap.connecting || this.snap.scanning) {
      return;
    }
    if (this.snap.lastDeviceId.length === 0) {
      return;
    }
    const deviceId: string = this.snap.lastDeviceId;
    const deviceName: string = this.snap.lastDeviceName;
    this.requestBlePermissionThen((): void => {
      if (!this.btReadyForBle()) {
        return;
      }
      this.hub.connectBle(deviceId, deviceName);
    });
  }

  /** 轻量内联提示条：错误与提醒共用，避免裸文字漂在页面底部。 */
  @Builder
  inlineNotice(text: string, tone: string): void {
    Row({ space: 10 }) {
      SymbolGlyph(tone === 'danger' ? $r('sys.symbol.exclamationmark_circle') : $r('sys.symbol.info_circle'))
        .fontSize($r('app.float.font_section'))
        .fontColor([tone === 'danger' ? $r('app.color.danger') : $r('app.color.warning')])
      Text(text)
        .fontSize($r('app.float.font_caption'))
        .fontColor(tone === 'danger' ? $r('app.color.danger') : $r('app.color.text_secondary'))
        .lineHeight(19)
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Top)
    .backgroundColor(tone === 'danger' ? $r('app.color.danger_soft') : $r('app.color.warning_soft'))
    .borderRadius($r('app.float.radius_card_sm'))
  }

  @Builder
  header(): void {
    Row({ space: 12 }) {
      Text($r('app.string.app_title'))
        .fontSize($r('app.float.font_title'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Stack() {
        SymbolGlyph($r('sys.symbol.gearshape'))
          .fontSize($r('app.float.font_metric'))
          .fontColor([$r('app.color.text_primary')])
      }
      .width($r('app.float.touch_min'))
      .height($r('app.float.touch_min'))
      .borderRadius($r('app.float.radius_button'))
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.pathStack.pushPath({ name: RouteName.SETTINGS });
      })
      .accessibilityText('打开设置')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({
      left: BreakpointUtil.pagePadding(this.tier) + this.headerInsetLeft,
      right: BreakpointUtil.pagePadding(this.tier) + this.headerInsetRight,
      top: 14,
      bottom: 10
    })
  }

  @Builder
  connectCard(): void {
    Column({ space: 16 }) {
      Row({ space: 12 }) {
        if (this.hubSnap.usbDetected) {
          IconBadge({ icon: $r('sys.symbol.link'), tone: 2, badgeSize: 44 })
        } else {
          IconBadge({ icon: $r('sys.symbol.bluetooth'), tone: 2, badgeSize: 44 })
        }
        Column({ space: 3 }) {
          Text(this.usbDisconnected() ? 'USB 幽眼已断开'
            : (this.hubSnap.usbDetected ? `${this.usbModelName()} 已检测到` : '连接设备'))
            .fontSize($r('app.float.font_metric'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
          Text(this.connectHint())
            .fontSize($r('app.float.font_body'))
            .fontColor($r('app.color.text_tertiary'))
            .lineHeight(19)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text('切换设备 ›')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.brand_text'))
          .padding({ left: 8, right: 4, top: 12, bottom: 12 })
          .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
          .textAlign(TextAlign.Center)
          .focusable(true)
          .tabIndex(0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.openDeviceSwitcher();
          })
          .accessibilityText('切换设备：查看蓝牙与 USB 幽眼')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.permState !== PermState.GRANTED && !this.usbHasDevice()) {
        Row({ space: 10 }) {
          SymbolGlyph($r('sys.symbol.info_circle'))
            .fontSize($r('app.float.font_metric'))
            .fontColor([$r('app.color.brand_text')])
          Column({ space: 2 }) {
            Text('需要蓝牙权限')
              .fontSize($r('app.float.font_body'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(this.permState === PermState.BLOCKED
              ? '已拒绝且系统不再弹窗，请到系统设置中开启'
              : '授权后才能搜索附近的键盘')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text(this.permState === PermState.BLOCKED ? '去系统设置' : '授权')
            .fontSize($r('app.float.font_body'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
            .focusable(true)
            .tabIndex(0)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              if (this.permState === PermState.BLOCKED) {
                this.openPermissionSettings();
              } else {
                this.askPermission();
              }
            })
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .accessibilityText(this.permState === PermState.BLOCKED ? '去系统设置开启蓝牙权限' : '申请蓝牙权限')
        }
        .width('100%')
        .padding({ left: 14, right: 6, top: 10, bottom: 10 })
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius($r('app.float.radius_card_sm'))
      }
      if (!this.btOn && !this.usbHasDevice()) {
        this.inlineNotice('蓝牙已关闭：请到 系统设置 → 蓝牙 打开后回到本页重试。', 'warning')
      }

      if (this.hubSnap.usbDetected) {
        // 已自动识别到 USB 幽眼：连接 USB 是唯一主操作，蓝牙扫描降为次要按钮。
        UiButton({
          label: this.usbSnap.connecting ? '正在连接 USB 幽眼…' : '连接 USB 幽眼',
          kind: 0,
          isEnabled: !this.usbSnap.connecting,
          showIcon: true,
          icon: $r('sys.symbol.link'),
          onTap: (): void => {
            this.connectUsbFromHome();
          }
        })
        UiButton({
          label: this.snap.connecting ? '取消连接' : (this.snap.scanning ? '停止扫描' : '改连蓝牙设备'),
          kind: 1,
          showIcon: true,
          icon: this.snap.connecting || this.snap.scanning ? $r('sys.symbol.xmark') : $r('sys.symbol.bluetooth'),
          onTap: (): void => {
            this.toggleBleScan();
          }
        })
      } else {
        UiButton({
          label: this.snap.connecting ? '取消连接' : (this.snap.scanning ? '停止扫描' : '扫描附近的设备'),
          kind: 0,
          showIcon: true,
          icon: this.snap.connecting || this.snap.scanning ? $r('sys.symbol.xmark') : $r('sys.symbol.bluetooth'),
          onTap: (): void => {
            this.toggleBleScan();
          }
        })
      }
      if (this.usbDisconnected()) {
        UiButton({
          label: '重新检测 USB',
          kind: 0,
          showIcon: true,
          icon: $r('sys.symbol.arrow_clockwise'),
          onTap: (): void => {
            this.hub.refreshUsbAccessory();
            if (this.hub.snapshot().usbDetected) {
              this.connectUsbFromHome();
            } else {
              showToast(this.getUIContext(), '仍未检测到 USB 幽眼，请检查数据线', AppConst.TOAST_DEFAULT_MS);
            }
          }
        })
      } else {
        UiButton({
          label: this.bleReconnectUsable() ? '重连上次设备' : '暂无上次设备',
          kind: 1,
          showIcon: true,
          icon: $r('sys.symbol.arrow_clockwise'),
          isEnabled: this.bleReconnectUsable(),
          onTap: (): void => {
            this.reconnectLastDevice();
          }
        })
      }

      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.info_circle'))
          .fontSize($r('app.float.font_card_title'))
          .fontColor([$r('app.color.text_tertiary')])
        Text(this.hubSnap.usbDetected
          ? 'USB 幽眼直连无需蓝牙；连接前请确认数据线插稳。若要使用蓝牙键盘，点「改连蓝牙设备」。'
          : '使用 K3 时，请确保物理开关拨在「安卓 / 通用」端，勿拨至苹果端。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(18)
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (this.homeErrorText().length > 0) {
        Column({ space: 8 }) {
          this.inlineNotice(this.homeErrorText(), 'danger')
          if (this.homeErrorText().indexOf('蓝牙未开启') >= 0 || this.homeErrorText().indexOf('2900003') >= 0) {
            Text('请到 系统设置 → 蓝牙 打开蓝牙后回到本页重试；若已开启仍失败，请到 系统设置 → 应用 → 权限 中检查蓝牙权限。')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .lineHeight(19)
              .width('100%')
          }
          Row() {
            Blank()
            Text('知道了')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
              .textAlign(TextAlign.Center)
              .focusable(true)
              .tabIndex(0)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .accessibilityText('关闭错误提示')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .onClick(() => {
                this.dismissHomeError();
              })
          }
          .width('100%')
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding($r('app.float.card_padding'))
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius($r('app.float.radius_card'))
    .border({ width: 1, color: $r('app.color.card_outline') })
  }

  /** 已连接设备卡（唯一）：BLE / USB 共用一张卡，连接方式只是 chip。 */

  @Builder
  connectedCard(): void {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          Image(deviceModelImage(this.hubSnap.type,
            this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel : this.hubSnap.name))
            .width(64)
            .height(44)
            .objectFit(ImageFit.Contain)
            .draggable(false)
            .accessibilityText('当前设备外观')
        }
        .width(82)
        .height(58)
        .backgroundColor($r('app.color.device_plate'))
        .borderRadius(12)
        .clip(true)
        Column({ space: 3 }) {
          Row({ space: 8 }) {
            Text('当前设备')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
            Text(this.hubSnap.linkLabel())
              .fontSize($r('app.float.font_micro'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_pill'))
              .accessibilityText(`连接方式：${this.hubSnap.linkLabel()}`)
          }
          .alignItems(VerticalAlign.Center)
          Text(this.hubSnap.name.length > 0 ? compactDeviceName(this.hubSnap.name) : 'HandJoy 设备')
            .fontSize($r('app.float.font_metric'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.hubSnap.firmwareText.length > 0
            ? `${this.hubSnap.modelLabel} · 固件 ${this.hubSnap.firmwareText}`
            : this.hubSnap.modelLabel)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Column({ space: 4 }) {
          StatusChip({ text: '已连接', kind: 1 })
          if (this.hubSnap.isBle() && this.hubSnap.rssi !== 0) {
            Image(rssiImage(this.hubSnap.rssi))
              .width(18)
              .height(18)
              .objectFit(ImageFit.Contain)
              .draggable(false)
              .accessibilityText(rssiLabel(this.hubSnap.rssi))
          }
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column({ space: 4 }) {
        Text('上次由本应用写入')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
        Text(this.currentPlanText())
          .fontSize($r('app.float.font_metric'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.currentPlanText() !== '未记录') {
          Text(this.currentPlanTimeText().length > 0
            ? `写入时间 ${this.currentPlanTimeText()}`
            : '写入时间未记录')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        Text('仅记录本应用最近一次写入，不是设备回读；在键盘上切档不会同步这里。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(16)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 14 })
      .backgroundColor($r('app.color.bg_card_alt'))
      .borderRadius($r('app.float.radius_card_sm'))

      UiButton({
        label: '选择方案 / 换游戏',
        kind: 0,
        showIcon: true,
        icon: $r('sys.symbol.keyboard'),
        onTap: (): void => {
          this.pathStack.pushPath({ name: RouteName.PRESET });
        }
      })

      Row({ space: 10 }) {
        UiButton({
          label: '微调当前键位',
          kind: 1,
          showIcon: true,
          icon: $r('sys.symbol.slider_horizontal_2'),
          onTap: (): void => {
            this.openFineTune();
          }
        })
          .layoutWeight(1)
        UiButton({
          label: '设备设置',
          kind: 1,
          showIcon: true,
          icon: $r('sys.symbol.gearshape'),
          onTap: (): void => {
            this.openDeviceSettings();
          }
        })
          .layoutWeight(1)
      }
      .width('100%')

      Row() {
        Text('切换设备 ›')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.brand_text'))
          .padding({ left: 4, right: 4, top: 12, bottom: 12 })
          .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
          .focusable(true)
          .tabIndex(0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.openDeviceSwitcher();
          })
          .accessibilityText('切换设备：查看蓝牙与 USB 幽眼')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
        Blank()
        Text('断开连接')
          .fontSize($r('app.float.font_body'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.danger'))
          .padding({ left: 8, top: 12, bottom: 12 })
          .constraintSize({ minHeight: $r('app.float.touch_sm') })
          .onClick(() => {
            this.hub.disconnect();
          })
          .accessibilityText('断开连接')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding($r('app.float.card_padding'))
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius($r('app.float.radius_card'))
    .border({ width: 1, color: $r('app.color.card_outline') })
  }

  /** #86：首次连接 3 步上手（AppStorage 记住「不再提示」） */
  @Builder
  firstConnectGuide(): void {
    Column({ space: 10 }) {
      Row() {
        Text('首次使用，按这 3 步完成')
          .fontSize($r('app.float.font_body'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text('不再提示')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .padding({ left: 12, top: 10, bottom: 10 })
          .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
          .focusable(true)
          .tabIndex(0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.dismissGuide();
          })
          .accessibilityText('关闭首次连接引导，不再提示')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      this.guideStep('1', this.hubSnap.isUsb() ? '插线授权：首次连接系统会弹 USB 授权框，请选择「允许」' : '连接键盘：保持外设在手机附近')
      this.guideStep('2', this.hubSnap.isUsb() ? '选方案发送：在下方选择方案，发送到 USB 幽眼' : '选择方案并写入键盘')
      this.guideStep('3', '切回游戏：切到桌面，打开游戏即可')
      Text(this.hubSnap.isUsb()
        ? 'USB 幽眼没有回读（无 ACK），发送成功只代表已发送，请到游戏里验证按键是否生效。'
        : '写入后不需要保持 App 在前台运行。')
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 14 })
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius($r('app.float.radius_card'))
    .border({ width: 1, color: $r('app.color.card_outline') })
  }

  @Builder
  guideStep(num: string, text: string): void {
    Row({ space: 10 }) {
      Text(num)
        .fontSize($r('app.float.font_body'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.brand_text'))
        .width(20)
      Text(text)
        .fontSize($r('app.float.font_body'))
        .fontColor($r('app.color.text_primary'))
        .lineHeight(21)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  /** #86：#86 技术细节（RSSI / 设备地址 / 协议代际）仅专业模式显示 */
  @Builder
  techInfoCard(): void {
    SectionCard({ title: '技术信息（专业模式）' }) {
      Column({ space: 6 }) {
        if (this.hubSnap.isUsb()) {
          InfoRow({ label: '连接方式', value: 'USB 直连' })
          InfoRow({ label: '设备型号', value: this.hubSnap.modelLabel })
          InfoRow({ label: '固件版本', value: this.hubSnap.firmwareText })
          InfoRow({ label: '升级器版本', value: this.usbSnap.updaterGit >= 0 ? `${this.usbSnap.updaterGit}` : '-' })
        } else {
          InfoRow({ label: '信号', value: this.hubSnap.rssi !== 0 ? `${this.hubSnap.rssi} dBm` : '-' })
          InfoRow({ label: '设备地址', value: this.snap.deviceId.length > 0 ? this.snap.deviceId : '-' })
          InfoRow({ label: '协议代际', value: this.snap.protoText() })
        }
      }
      .width('100%')
    }
  }

  /** 连接区和主操作之后的工具区；未连接时仍保留离线可用的入口。 */
  @Builder
  toolGrid(connected: boolean): void {
    SectionCard({ title: '工具' }) {
      Column() {
        if (connected) {
          ListRow({
            icon: $r('sys.symbol.mouse'),
            label: '按键测试',
            caption: '按一下，查看按键是否正常上报',
            onTap: (): void => {
              this.pathStack.pushPath({ name: RouteName.INPUT });
            }
          })
          Divider().color($r('app.color.divider'))
          ListRow({
            icon: $r('sys.symbol.slider_horizontal_2'),
            label: '压枪与设备设置',
            caption: '调节压枪力度或查看设备信息',
            onTap: (): void => {
              this.pathStack.pushPath({ name: RouteName.DEVICE });
            }
          })
          Divider().color($r('app.color.divider'))
        } else {
          ListRow({
            icon: $r('sys.symbol.keyboard'),
            label: '选择方案',
            caption: '浏览游戏键位方案',
            onTap: (): void => {
              this.pathStack.pushPath({ name: RouteName.PRESET });
            }
          })
          Divider().color($r('app.color.divider'))
          ListRow({
            icon: $r('sys.symbol.mouse'),
            label: '按键测试',
            caption: '不连接也能先体验',
            onTap: (): void => {
              this.pathStack.pushPath({ name: RouteName.INPUT });
            }
          })
          Divider().color($r('app.color.divider'))
        }
        ListRow({
          icon: $r('sys.symbol.questionmark_circle'),
          label: '使用必看',
          caption: '物理开关、快捷键与连不上排查',
          onTap: (): void => {
            this.pathStack.pushPath({ name: RouteName.HELP });
          }
        })
      }
      .width('100%')
    }
  }

  @Builder
  scanCard(): void {
    SectionCard({
      title: '附近设备',
      subtitle: `${this.scanItems.length} 个设备` + (this.lastScanTime.length > 0 ? ` · 上次扫描 ${this.lastScanTime}` : '')
    }) {
      Column({ space: 8 }) {
        ForEach(this.scanItems, (item: HjScanItem) => {
          Row({ space: 12 }) {
            Stack({ alignContent: Alignment.Center }) {
              Image(deviceModelImageByName(item.name, item.model))
                .width(52)
                .height(34)
                .objectFit(ImageFit.Contain)
                .draggable(false)
            }
            .width(60)
            .height(44)
            .backgroundColor($r('app.color.device_plate'))
            .borderRadius(10)
            .clip(true)
            Column({ space: 2 }) {
              Text(item.name.length > 0 ? item.name : '未命名设备')
                .fontSize($r('app.float.font_body'))
                .fontWeight(FontWeight.Medium)
                .fontColor(item.isHj ? $r('app.color.brand_text') : $r('app.color.text_primary'))
              // #86：设备地址 / 信号只在专业模式露出，默认只显示设备名
              if (this.snap.developerMode) {
                Text(`${item.deviceId} · ${item.rssi} dBm${item.model.length > 0 ? ' · ' + item.model : ''}`)
                  .fontSize($r('app.float.font_micro'))
                  .fontColor($r('app.color.text_tertiary'))
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (item.rssi !== 0) {
              Image(rssiImage(item.rssi))
                .width(18)
                .height(18)
                .objectFit(ImageFit.Contain)
                .draggable(false)
                .accessibilityText(rssiLabel(item.rssi))
            }
            Text('连接')
              .fontSize($r('app.float.font_body'))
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
                this.connectScanItem(item);
              })
              .accessibilityText(`连接 ${item.name}`)
              .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 12, bottom: 12 })
          .backgroundColor($r('app.color.bg_card_alt'))
          .borderRadius($r('app.float.radius_card_sm'))
        }, (item: HjScanItem) => item.deviceId)

        // 无结果空态（原版 ConnectQuestionActivity 状态 E）：
        // 标题「没有搜索到设备」+「有可能出现的问题：」+ 5 条排查建议（conqaty_fail_desc 原文）
        // 判定口径 = 用户实际看到的列表是否为空（列表已只含 HandJoy 设备）。
        // 不要用 scanHit：真机实测「键盘以 HID 连过 → 扫不到、只能靠已配对列出」时，
        // 会出现列表有键盘却提示「没有搜索到设备」的自相矛盾。
        if (!this.snap.scanning && this.scanItems.length === 0 && this.snap.scanHit >= 0) {
          Column({ space: 8 }) {
            Text('没有搜索到设备')
              .fontSize($r('app.float.font_section'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text('有可能出现的问题：')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
            // #129④：去重后只保留原版 Android conqaty_fail_desc 的 5 条建议
            // （iOS 3 条的前两条与 Android 前两条重复，且标题顺序倒置）
            if (this.lastScanTime.length > 0) {
              Text(`上次扫描 ${this.lastScanTime}`)
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
            }
            ForEach(Index.scanTips(), (tip: string) => {
              Text(tip)
                .fontSize($r('app.float.font_body'))
                .fontColor($r('app.color.text_secondary'))
                .lineHeight(21)
                .width('100%')
            }, (tip: string) => tip)
            UiButton({
              label: '重新搜索',
              kind: 1,
              showIcon: true,
              icon: $r('sys.symbol.bluetooth'),
              onTap: (): void => {
                // #177：重新搜索同样走按需授权 + 蓝牙开关预检；授权成功后自动续跑扫描
                this.startBleScan();
              }
            })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .backgroundColor($r('app.color.bg_card_alt'))
          .borderRadius($r('app.float.radius_card_sm'))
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

  // ---------------- 隐私声明 ----------------

  @Builder
  privacySheet(): void {
    Column() {
      Scroll() {
        Column({ space: 16 }) {
        Row({ space: 12 }) {
          IconBadge({ icon: $r('sys.symbol.lock'), tone: 0, badgeSize: 44 })
          Text($r('app.string.privacy_title'))
            .fontSize($r('app.float.font_metric'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Text($r('app.string.privacy_content'))
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
          .lineHeight(23)
        Row({ space: 10 }) {
          Button($r('app.string.privacy_exit'))
            .layoutWeight(1)
            .height($r('app.float.touch_min'))
            .fontSize($r('app.float.font_body'))
            .borderRadius($r('app.float.radius_button'))
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .onClick(() => {
              const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
              ctx.terminateSelf();
            })
          Button($r('app.string.privacy_agree'))
            .layoutWeight(1)
            .height($r('app.float.touch_min'))
            .fontSize($r('app.float.font_body'))
            .borderRadius($r('app.float.radius_button'))
            .backgroundColor($r('app.color.brand'))
            .fontColor($r('app.color.text_on_brand'))
            .onClick(() => {
              SettingsStore.setPrivacyAgreed(true);
              this.privacyAgreed = true;
              this.privacyVisible = false;
              this.ensureUsbWatch();
              // #94：重置清空隐私同意后曾停止保活；重新同意隐私再恢复（按偏好开关）。
              KeepAlive.setEnabled(SettingsStore.getKeepAlive());
              KeepAlive.start();
              // #177：同意隐私本身不立即申请蓝牙权限；扫描/连接时再按需申请。
              // 这里只刷新权限状态（不弹窗），已有权限时权限提示卡会随之消失。
              this.refreshPermission();
            })
        }
        .width('100%')
        }
        .width('100%')
        .padding(24)
      }
      .width('100%')
      .constraintSize({ maxWidth: 560, maxHeight: '88%' })
      .backgroundColor($r('app.color.bg_card'))
      .borderRadius(24)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding({
      left: 20 + this.headerInsetLeft,
      right: 20 + this.headerInsetRight,
      bottom: this.headerInsetBottom
    })
    .backgroundColor($r('app.color.overlay_scrim'))
  }
}
