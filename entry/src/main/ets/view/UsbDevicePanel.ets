/**
 * USB 幽眼设置面板（D4 / K5 / K6 / New K5）——并入统一设备页 DevicePage 的 USB 分支（docs/35 P3）。
 * 状态只来自 DeviceHub 的 ActiveDeviceSnapshot；所有写入经 hub 统一入口。
 * 覆盖：D4 4 档压枪、工作间隔/鼠标回中延迟、K5 系列设置、flash log、本地配置写入（先宏后参数）。
 */
import { display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { AppConst } from '../common/AppConst';
import { AppLog } from '../common/AppLog';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import {
  ActiveDeviceSnapshot, DeviceCompat, DeviceHub, DeviceListener, DeviceWriteOptions, DeviceWriteResult
} from '../common/DeviceHub';
import { EditStore, EditedMappingMeta } from '../common/EditStore';
import { XyConst } from '../common/XyUuids';
import { EditConst } from '../protocol/EditCodec';
import { EditMapping } from '../protocol/EditModel';
import { K5GunConfig, YouyanConst } from '../protocol/YouyanProtocol';
import { YouyanModels } from '../ble/YouyanUsb';
import { YouyanSnapshot } from '../ble/YouyanSession';
import { EmptyTip, SectionCard } from './Widgets';
import { showToast } from './Toast';
import { CatalogGame, CatalogModel } from '../mapping/CatalogModel';
import { PresetLibrary } from '../mapping/PresetLibrary';

/**
 * USB 数值输入行：必须是 @Component + @Prop（原 @Builder 按值传参在回读刷新时不更新，docs/34 §13）。
 */
@Component
struct UsbNumField {
  @Prop label: string = '';
  @Prop valueText: string = '';
  @Prop a11y: string = '';
  onValueChange: (v: string) => void = (v: string): void => {
  };

  build() {
    Row({ space: 8 }) {
      Text(this.label)
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.text_secondary'))
        .width(120)
      TextInput({ text: this.valueText })
        .type(InputType.Number)
        .height($r('app.float.touch_min'))
        .fontSize($r('app.float.font_body'))
        .layoutWeight(1)
        .backgroundColor($r('app.color.bg_card_alt'))
        .borderRadius($r('app.float.radius_chip'))
        .accessibilityText(this.a11y)
        .onChange((v: string) => {
          this.onValueChange(v);
        })
    }
    .width('100%')
  }
}

@Component
export struct UsbDevicePanel {
  @Prop tier: number = ScreenTier.COMPACT;
  /** #93：DevicePage.onShown 递增 → 重新读取存档列表（从 Preset/Editor 返回后不刷新） */
  @Prop @Watch('onRefreshTick') refreshTick: number = 0;
  @State hubSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  @State games: Array<CatalogGame> = [];
  @State devIntervalText: string = '';
  @State mouseIntervalText: string = '';
  @State resetTimeText: string = '';
  @State randomText: string = '';
  @State micText: string = '';
  @State k5Powers: Array<string> = ['0', '0', '0', '0', '0', '0', '0', '0', '0', '0', '0', '0'];
  @State savedList: Array<EditedMappingMeta> = [];
  @State busy: boolean = false;
  @State applying: boolean = false;
  private hub: DeviceHub = DeviceHub.get();
  private listener: DeviceListener = new DeviceListener();
  /** #113：用户编辑过的草稿字段（dirty）不被自动回填覆盖；换设备/重连/显式刷新才清 */
  private dirtyDev: boolean = false;
  private dirtyMouse: boolean = false;
  private dirtyReset: boolean = false;
  private dirtyRandom: boolean = false;
  private dirtyMic: boolean = false;
  private dirtyGun: boolean = false;
  /** #113：草稿所属设备身份（deviceType_serial）；变化即整组重置草稿 */
  private draftKey: string = '';
  /** #112：刷新等待回包的可取消计时器（不用固定 sleep） */
  private refreshResolve: (() => void) | null = null;
  private refreshTimer: number = -1;
  private refreshDeadline: number = 0;
  private disposed: boolean = false;
  private static readonly REFRESH_TIMEOUT_MS: number = 1600;
  private static readonly REFRESH_QUIET_MS: number = 180;

  aboutToAppear(): void {
    this.disposed = false;
    this.hub.init();
    this.listener.onState = (s: ActiveDeviceSnapshot): void => {
      const prev: YouyanSnapshot = this.hubSnap.usb;
      const prevConnected: boolean = prev.connected;
      const prevKey: string = this.draftKeyFor(prev);
      this.hubSnap = s;
      const keyChanged: boolean = this.draftKeyFor(s.usb) !== prevKey;
      const reconnected: boolean = !prevConnected && s.usb.connected;
      this.syncDrafts(s.usb, keyChanged || reconnected);
      this.noteRefreshActivity();
    };
    this.hub.addListener(this.listener);
    this.hubSnap = this.hub.snapshot();
    this.draftKey = this.draftKeyFor(this.hubSnap.usb);
    this.syncDrafts(this.hubSnap.usb, true);
    this.loadSaved();
    this.loadGames();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.hub.removeListener(this.listener);
    // #136B：离页必须取消刷新等待（定时器+Promise），否则续体会在已销毁组件上写 @State/弹 toast
    this.cancelRefreshWait();
  }

  private loadSaved(): void {
    try {
      this.savedList = EditStore.list();
    } catch (e) {
      this.savedList = [];
      AppLog.warn('usb', '读取本地存档列表失败', e);
    }
  }

  private onRefreshTick(): void {
    this.loadSaved();
  }

  /** #93：把存档的 game 包名显示为中文游戏名（读不到时退回原包名） */
  private loadGames(): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      PresetLibrary.loadGames(ctx.resourceManager).then((r): void => {
        this.games = r.games;
      }).catch((e: Error): void => {
        AppLog.warn('usb', '读取游戏目录失败（存档游戏名退回包名）', e);
      });
    } catch (e) {
      AppLog.warn('usb', '读取游戏目录异常（存档游戏名退回包名）', e);
    }
  }

  private gameNameFor(pkg: string): string {
    const raw: string = pkg.trim();
    if (raw.length === 0) {
      return '';
    }
    const byPkg: CatalogGame | null = CatalogModel.findGameByPackage(this.games, raw);
    if (byPkg !== null) {
      return byPkg.name;
    }
    const byId: CatalogGame | null = CatalogModel.findGame(this.games, raw);
    return byId !== null ? byId.name : '';
  }

  private gameLabelFor(pkg: string): string {
    const name: string = this.gameNameFor(pkg);
    return name.length > 0 ? name : pkg;
  }

  private toast(msg: string): void {
    showToast(this.getUIContext(), msg === '' ? '完成' : msg, AppConst.TOAST_DEFAULT_MS);
  }

  private toastLong(msg: string): void {
    showToast(this.getUIContext(), msg, AppConst.TOAST_LONG_MS);
  }

  private parseIntOr(s: string, def: number): number {
    const n: number = Number.parseInt(s, 10);
    return isNaN(n) ? def : n;
  }

  private screenMin(): number {
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      return Math.min(d.width, d.height);
    } catch (e) {
      AppLog.warn('usb', '读取默认显示尺寸失败，按默认屏宽处理', e);
      return EditConst.SCREEN_MIN_DEFAULT;
    }
  }

  private modelName(): string {
    return this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel : 'USB 幽眼';
  }

  /** #113：草稿所属设备身份（deviceType_serial）；换一台设备即变化 */
  private draftKeyFor(s: YouyanSnapshot): string {
    const serial: string = s.accessory !== null ? s.accessory.serialNumber : '';
    return `${s.deviceType}_${serial}`;
  }

  private clearDirty(): void {
    this.dirtyDev = false;
    this.dirtyMouse = false;
    this.dirtyReset = false;
    this.dirtyRandom = false;
    this.dirtyMic = false;
    this.dirtyGun = false;
  }

  /** #113：换设备/重连时整组清空草稿（含用户已编辑的内容），避免把上一台的值写进新设备 */
  private resetDrafts(): void {
    this.devIntervalText = '';
    this.mouseIntervalText = '';
    this.resetTimeText = '';
    this.randomText = '';
    this.micText = '';
    this.k5Powers = ['0', '0', '0', '0', '0', '0', '0', '0', '0', '0', '0', '0'];
    this.clearDirty();
  }

  /**
   * #113：只按「设备值已知 + 用户没改过（或强制刷新）」回填。
   * 不再用「草稿为空 / 全 0」当未初始化标志 —— 空串与 0 都是合法输入。
   */
  private fillDrafts(s: YouyanSnapshot, force: boolean): void {
    if (s.workInterval >= 0 && (force || !this.dirtyDev)) {
      this.devIntervalText = `${s.workInterval}`;
    }
    if (s.mouseWorkInterval >= 0 && (force || !this.dirtyMouse)) {
      this.mouseIntervalText = `${s.mouseWorkInterval}`;
    }
    if (s.randomValue >= 0 && (force || !this.dirtyRandom)) {
      this.randomText = `${s.randomValue}`;
    }
    if (s.micVolume >= 0 && (force || !this.dirtyMic)) {
      this.micText = `${s.micVolume}`;
    }
    if (s.isK5() && s.k5Guns.length === YouyanConst.GUN_GROUPS) {
      if (force || !this.dirtyGun) {
        const next: Array<string> = [];
        for (let g = 0; g < s.k5Guns.length; g++) {
          const c: K5GunConfig = s.k5Guns[g];
          next.push(`${c.power0}`, `${c.power1}`, `${c.power2}`);
        }
        if (next.length === this.k5Powers.length) {
          this.k5Powers = next;
        }
      }
    }
    // D4：四档力度复用 k5Powers 的前 4 格（此前只在 isK5 分支回填，D4 界面会显示 0）
    if (!s.isK5() && s.gunValues.length === YouyanConst.GUN_GROUPS) {
      if (force || !this.dirtyGun) {
        const next: Array<string> = this.k5Powers.slice();
        for (let g = 0; g < s.gunValues.length; g++) {
          next[g] = `${s.gunValues[g]}`;
        }
        this.k5Powers = next;
      }
    }
  }

  /**
   * #113：同步草稿。force=true = 换设备/重连/显式刷新（先清 dirty 再整组回填）；
   * 普通状态广播只回填未被用户编辑过的字段。
   */
  private syncDrafts(s: YouyanSnapshot, force: boolean): void {
    const key: string = this.draftKeyFor(s);
    let doForce: boolean = force;
    if (key !== this.draftKey) {
      this.draftKey = key;
      this.resetDrafts();
      doForce = true;
    }
    if (doForce) {
      this.clearDirty();
    }
    this.fillDrafts(s, doForce);
  }

  /** #112：等待刷新回包的静默窗口（回包陆续到达时顺延），有硬超时，离页可取消 */
  private waitRefresh(): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      this.refreshResolve = resolve;
      this.refreshDeadline = Date.now() + UsbDevicePanel.REFRESH_TIMEOUT_MS;
      this.armRefreshTimer(UsbDevicePanel.REFRESH_TIMEOUT_MS);
    });
  }

  private armRefreshTimer(ms: number): void {
    if (this.refreshTimer >= 0) {
      clearTimeout(this.refreshTimer);
    }
    this.refreshTimer = setTimeout((): void => {
      this.refreshTimer = -1;
      this.finishRefreshWait();
    }, ms);
  }

  private finishRefreshWait(): void {
    if (this.refreshTimer >= 0) {
      clearTimeout(this.refreshTimer);
      this.refreshTimer = -1;
    }
    const r: (() => void) | null = this.refreshResolve;
    this.refreshResolve = null;
    if (r !== null) {
      r();
    }
  }

  private cancelRefreshWait(): void {
    this.finishRefreshWait();
  }

  /** 收到一次状态回包 → 静默窗口顺延（不超过硬上限） */
  private noteRefreshActivity(): void {
    if (this.refreshResolve === null) {
      return;
    }
    const left: number = this.refreshDeadline - Date.now();
    if (left <= 0) {
      this.finishRefreshWait();
      return;
    }
    this.armRefreshTimer(Math.min(UsbDevicePanel.REFRESH_QUIET_MS, left));
  }

  /** 手动刷新：发出读取后等回包（静默窗口/超时），再强制回填草稿（docs/34 §13）。 */
  private async refresh(): Promise<void> {
    if (!this.hubSnap.connected || this.busy) {
      return;
    }
    this.busy = true;
    try {
      const done: Promise<void> = this.waitRefresh();
      await this.hub.usbReadSettings();
      await done;
      if (this.disposed) {
        return;
      }
      this.hubSnap = this.hub.snapshot();
      this.syncDrafts(this.hubSnap.usb, true);
      this.toast('已刷新设置');
    } finally {
      this.busy = false;
    }
  }

  /** #112：所有 USB 设置写入统一串行 busy，防止并发点击互相打断/误报发送失败 */
  private beginWrite(): boolean {
    if (this.busy) {
      return false;
    }
    this.busy = true;
    return true;
  }

  /** #113：压枪格 i 的当前设备值文本（D4 4 档 / K5 12 格） */
  private gunDeviceValue(i: number): string {
    const u: YouyanSnapshot = this.hubSnap.usb;
    if (u.isK5()) {
      const g: number = Math.floor(i / YouyanConst.K5_GUN_POWERS);
      const p: number = i % YouyanConst.K5_GUN_POWERS;
      if (u.k5Guns.length > g) {
        return `${p === 0 ? u.k5Guns[g].power0 : (p === 1 ? u.k5Guns[g].power1 : u.k5Guns[g].power2)}`;
      }
      return '';
    }
    return u.gunValues.length > i ? `${u.gunValues[i]}` : '';
  }

  private onGunDraftChange(i: number, v: string): void {
    if (v !== this.gunDeviceValue(i)) {
      this.dirtyGun = true;
    }
    this.k5Powers[i] = v;
  }

  private async writeIntervals(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const a: number = this.parseIntOr(this.devIntervalText, -1);
      const b: number = this.parseIntOr(this.mouseIntervalText, -1);
      if (a < 0 || a > 255 || b < 0 || b > 255) {
        this.toast('工作间隔请输入 0–255');
        return;
      }
      const ok1: boolean = await this.hub.usbWriteWorkInterval(a);
      const ok2: boolean = await this.hub.usbWriteMouseWorkInterval(b);
      if (this.disposed) {
        return;
      }
      if (ok1 && ok2) {
        this.dirtyDev = false;
        this.dirtyMouse = false;
      }
      this.toast(ok1 && ok2 ? '已发送工作间隔' : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async writeMouseReset(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const ms: number = this.parseIntOr(this.resetTimeText, -1);
      if (ms < 0 || ms > 0xFFFFFF) {
        this.toast('回中延迟请输入 0–16777215 毫秒');
        return;
      }
      const ok: boolean = await this.hub.usbWriteMouseResetTime(ms);
      if (this.disposed) {
        return;
      }
      this.toast(ok ? '已发送鼠标回中延迟' : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async writeRandom(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const v: number = this.parseIntOr(this.randomText, -1);
      if (v < 0 || v > 255) {
        this.toast('随机点击范围请输入 0–255');
        return;
      }
      const ok: boolean = await this.hub.usbWriteRandomDelta(v);
      if (this.disposed) {
        return;
      }
      if (ok) {
        this.dirtyRandom = false;
      }
      this.toast(ok ? '已发送随机点击范围' : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async writeD4Gun(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const vals: Array<number> = [0, 0, 0, 0];
      for (let i = 0; i < YouyanConst.GUN_GROUPS; i++) {
        vals[i] = this.parseIntOr(this.k5Powers[i], 0);
      }
      for (let i = 0; i < vals.length; i++) {
        if (vals[i] < 0 || vals[i] > 255) {
          this.toast('压枪力度请输入 0–255');
          return;
        }
      }
      const ok: boolean = await this.hub.usbWriteGun(vals);
      if (this.disposed) {
        return;
      }
      if (ok) {
        this.dirtyGun = false;
      }
      this.toast(ok ? '已发送压枪 4 档' : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async writeOneK5Gun(index: number): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const base: number = index * YouyanConst.K5_GUN_POWERS;
      const c: K5GunConfig = new K5GunConfig();
      c.index = index;
      if (this.hubSnap.usb.k5Guns.length > index) {
        c.isSupport = this.hubSnap.usb.k5Guns[index].isSupport;
        c.isRepeat = this.hubSnap.usb.k5Guns[index].isRepeat;
      }
      c.power0 = this.parseIntOr(this.k5Powers[base], 0);
      c.power1 = this.parseIntOr(this.k5Powers[base + 1], 0);
      c.power2 = this.parseIntOr(this.k5Powers[base + 2], 0);
      if (c.power0 < 0 || c.power0 > 255 || c.power1 < 0 || c.power1 > 255 || c.power2 < 0 || c.power2 > 255) {
        this.toast('压枪功率请输入 0–255');
        return;
      }
      const ok: boolean = await this.hub.usbWriteK5GunConfig(c);
      if (this.disposed) {
        return;
      }
      this.toast(ok ? `已发送压枪档 ${index + 1}` : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async toggleAudio(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const next: number = this.hubSnap.usb.audioSwitch === 1 ? 0 : 1;
      const ok: boolean = await this.hub.usbWriteAudioSwitch(next);
      if (this.disposed) {
        return;
      }
      this.toast(ok ? (next === 1 ? '已开启音频' : '已关闭音频') : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async toggleAi(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const next: boolean = this.hubSnap.usb.aiMode !== 1;
      const ok: boolean = await this.hub.usbWriteAiMode(next);
      if (this.disposed) {
        return;
      }
      this.toast(ok ? (next ? '已发送 AI 模式：开' : '已发送 AI 模式：关') : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async toggleAudioReverse(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const next: number = this.hubSnap.usb.audioReverse === 1 ? 0 : 1;
      const ok: boolean = await this.hub.usbWriteAudioReverse(next);
      if (this.disposed) {
        return;
      }
      this.toast(ok ? (next === 1 ? '已开启音频反向' : '已关闭音频反向') : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async writeMic(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      const v: number = this.parseIntOr(this.micText, -1);
      if (v < 0 || v > 255) {
        this.toast('麦克风音量请输入 0–255');
        return;
      }
      const ok: boolean = await this.hub.usbWriteMicVolume(v);
      if (this.disposed) {
        return;
      }
      if (ok) {
        this.dirtyMic = false;
      }
      this.toast(ok ? '已发送麦克风音量' : '发送失败：请检查 USB 连接后重试');
    } finally {
      this.busy = false;
    }
  }

  private async readFlash(): Promise<void> {
    if (!this.beginWrite()) {
      return;
    }
    try {
      await this.hub.usbReadFlashLog();
      if (this.disposed) {
        return;
      }
      this.toast('已请求日志长度');
    } finally {
      this.busy = false;
    }
  }

  private savedApplicable(meta: EditedMappingMeta): boolean {
    return DeviceCompat.isMappingApplicable(meta.deviceType, this.hubSnap);
  }

  /** #134⑤：能力矩阵的阻塞原因（K5/K6 新编码未移植、固件未读等）——页面此前从未使用 */
  private writeBlockedReason(): string {
    return this.hub.writeBlockedReason();
  }

  /** #134⑤：canEditMapping + writeBlockedReason 都通过才允许点「写入幽眼」 */
  private canWriteNow(): boolean {
    return this.hubSnap.capability.canEditMapping && this.writeBlockedReason().length === 0;
  }

  /** 写入本地配置到幽眼：写前明确提示会覆盖 + USB 无回读；写成功后 hub 自动保存本地副本。 */
  private askWriteMapping(meta: EditedMappingMeta): void {
    if (!this.hubSnap.connected) {
      this.toastLong('USB 幽眼已断开，请重新插线并连接后再写入');
      return;
    }
    if (this.busy || this.applying) {
      this.toast('正在发送，请稍候…');
      return;
    }
    if (!this.savedApplicable(meta)) {
      this.toastLong(DeviceCompat.mismatchText(meta.deviceType, this.hubSnap));
      return;
    }
    if (!this.canWriteNow()) {
      this.toastLong(`暂不能写入：${this.writeBlockedReason()}`);
      return;
    }
    const displayName: string = meta.title.length > 0 ? meta.title : meta.name;
    // #107：固化确认框目标 token；确认后切换了 active 设备则 writeMapping 中止（不写到 BLE）
    const targetToken: string = this.hub.currentTargetToken();
    try {
      this.getUIContext().showAlertDialog({
        title: '覆盖幽眼里的映射？',
        message: `将把本地配置「${displayName}」的映射和按键宏写入 ${this.modelName()}。\n\n` +
          '这会覆盖设备当前的映射。USB 写入没有回读校验，发送成功也不代表已经在游戏中生效；' +
          '写完后请进入游戏验证。写成功会自动保存一份「当前设备」本地副本。',
        // #169：写入会覆盖幽眼当前映射 → 取消放 primary 并默认聚焦，危险动作放 secondary（危险色）。
        primaryButton: {
          value: '取消',
          defaultFocus: true,
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '确认写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doWriteMapping(meta, targetToken);
          }
        }
      });
    } catch (e) {
      AppLog.warn('usb', '打开写入映射确认弹窗失败，已取消写入', e);
      this.toastLong('无法打开写入确认，已取消本次写入');
    }
  }

  private async doWriteMapping(meta: EditedMappingMeta, expectedTarget: string = ''): Promise<void> {
    if (this.applying || !this.hubSnap.connected) {
      return;
    }
    this.applying = true;
    try {
      let m: EditMapping | null = null;
      try {
        m = EditStore.load(meta.name);
      } catch (e) {
        AppLog.warn('usb', '加载本地存档失败', e);
      }
      if (m === null) {
        this.toast('读取本地存档失败');
        return;
      }
      const opts: DeviceWriteOptions = new DeviceWriteOptions();
      opts.slot = XyConst.SLOT_A;
      opts.screenMin = this.screenMin();
      opts.targetToken = expectedTarget;
      const result: DeviceWriteResult = await this.hub.writeMapping(m, opts);
      // #136B：写映射耗时可能秒级，离开面板后续体不得再 toast / 写 @State。
      if (this.disposed) {
        return;
      }
      if (result.message.length > 0) {
        this.toastLong(result.message);
      }
      if (result.ok) {
        // #93/#178：写入成功要同步首页「上次由本应用写入」（与 PresetPage / EditorPage 同一设备维度入口）
        const label: string = `${meta.title.length > 0 ? meta.title : meta.name} · ${this.modelName()}`;
        this.hub.rememberAppliedPlan(label);
        this.loadSaved();
      }
    } finally {
      this.applying = false;
    }
  }

  build() {
    Column({ space: BreakpointUtil.gutter(this.tier) }) {
      this.toolbarCard()
      this.gunCard()
      this.intervalCard()
      if (this.hubSnap.usb.isK5()) {
        this.k5Card()
        this.flashCard()
      }
      this.mappingCard()
    }
    .width('100%')
  }

  @Builder
  toolbarCard(): void {
    SectionCard({ title: 'USB 设置', subtitle: '刷新 / 连接说明' }) {
      Column({ space: 8 }) {
        Text('用数据线把幽眼接到手机（USB 或 OTG）；首次连接会弹系统授权框，请选择「允许」。' +
          'D4、K5 / K6 / New K5 均为自动识别。' +
          'USB 直连没有回读校验，写入后请进入游戏验证。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(17)
          .width('100%')
        Button('刷新设置')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize($r('app.float.font_body'))
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .enabled(this.hubSnap.connected && !this.busy)
          .onClick(() => {
            this.refresh();
          })
      }
      .width('100%')
    }
  }

  @Builder
  gunCard(): void {
    SectionCard({ title: '压枪（辅助射击）', subtitle: this.hubSnap.usb.isK5() ? 'K5 逐档配置' : 'D4 四档力度' }) {
      Column({ space: 6 }) {
        if (!this.hubSnap.usb.isK5()) {
          if (this.hubSnap.usb.gunIndex >= 0) {
            Text(`当前档位：第 ${this.hubSnap.usb.gunIndex + 1} 档`)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          UsbNumField({
            label: '档 1（0–255）',
            valueText: this.k5Powers[0],
            a11y: '压枪档 1 力度',
            onValueChange: (v: string): void => {
              this.onGunDraftChange(0, v);
            }
          })
          UsbNumField({
            label: '档 2（0–255）',
            valueText: this.k5Powers[1],
            a11y: '压枪档 2 力度',
            onValueChange: (v: string): void => {
              this.onGunDraftChange(1, v);
            }
          })
          UsbNumField({
            label: '档 3（0–255）',
            valueText: this.k5Powers[2],
            a11y: '压枪档 3 力度',
            onValueChange: (v: string): void => {
              this.onGunDraftChange(2, v);
            }
          })
          UsbNumField({
            label: '档 4（0–255）',
            valueText: this.k5Powers[3],
            a11y: '压枪档 4 力度',
            onValueChange: (v: string): void => {
              this.onGunDraftChange(3, v);
            }
          })
          Button('保存 4 档力度')
            .height($r('app.float.touch_min'))
            .width('100%')
            .fontSize($r('app.float.font_body'))
            .backgroundColor($r('app.color.brand'))
            .fontColor($r('app.color.text_on_brand'))
            .enabled(!this.busy)
            .onClick(() => {
              this.writeD4Gun();
            })
        } else {
          Text('K5 每档有 3 个力度值。改完某档后点该档「保存」。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
          ForEach([0, 1, 2, 3], (g: number) => {
            Column({ space: 4 }) {
              Text(`压枪档 ${g + 1}` +
                (this.hubSnap.usb.k5Guns.length > g && this.hubSnap.usb.k5Guns[g].isSupport !== 0 ? ' · 支持' : ''))
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.text_primary'))
                .width('100%')
              Row({ space: 6 }) {
                this.k5PowerInput(g, 0)
                this.k5PowerInput(g, 1)
                this.k5PowerInput(g, 2)
              }
              .width('100%')
              Button(`保存压枪档 ${g + 1}`)
                .height($r('app.float.touch_min'))
                .width('100%')
                .fontSize($r('app.float.font_caption'))
                .backgroundColor($r('app.color.btn_secondary_bg'))
                .fontColor($r('app.color.text_primary'))
                .enabled(!this.busy)
                .onClick(() => {
                  this.writeOneK5Gun(g);
                })
            }
            .width('100%')
          }, (g: number) => `usb-k5g-${g}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  k5PowerInput(g: number, p: number): void {
    TextInput({ text: this.k5Powers[g * YouyanConst.K5_GUN_POWERS + p] })
      .type(InputType.Number)
      .height($r('app.float.touch_min'))
      .fontSize($r('app.float.font_caption'))
      .layoutWeight(1)
      .backgroundColor($r('app.color.bg_card_alt'))
      .borderRadius($r('app.float.radius_chip'))
      .accessibilityText(`压枪档 ${g + 1} 第 ${p + 1} 个力度`)
      .onChange((v: string) => {
        this.onGunDraftChange(g * YouyanConst.K5_GUN_POWERS + p, v);
      })
  }

  @Builder
  intervalCard(): void {
    SectionCard({ title: '工作间隔与回中' }) {
      Column({ space: 6 }) {
        UsbNumField({
          label: '设备工作间隔',
          valueText: this.devIntervalText,
          a11y: '设备工作间隔',
          onValueChange: (v: string): void => {
            if (v !== `${this.hubSnap.usb.workInterval}`) {
              this.dirtyDev = true;
            }
            this.devIntervalText = v;
          }
        })
        UsbNumField({
          label: '鼠标工作间隔',
          valueText: this.mouseIntervalText,
          a11y: '鼠标工作间隔',
          onValueChange: (v: string): void => {
            if (v !== `${this.hubSnap.usb.mouseWorkInterval}`) {
              this.dirtyMouse = true;
            }
            this.mouseIntervalText = v;
          }
        })
        Button('发送工作间隔')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize($r('app.float.font_body'))
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .enabled(!this.busy)
          .onClick(() => {
            this.writeIntervals();
          })
        UsbNumField({
          label: '鼠标回中延迟(ms)',
          valueText: this.resetTimeText,
          a11y: '鼠标回中延迟毫秒',
          onValueChange: (v: string): void => {
            this.dirtyReset = true;
            this.resetTimeText = v;
          }
        })
        Button('发送回中延迟')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize($r('app.float.font_body'))
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .enabled(!this.busy)
          .onClick(() => {
            this.writeMouseReset();
          })
        Text('当前：设备间隔 ' + (this.hubSnap.usb.workInterval >= 0 ? `${this.hubSnap.usb.workInterval}` : '未读到') +
          '，鼠标间隔 ' + (this.hubSnap.usb.mouseWorkInterval >= 0 ? `${this.hubSnap.usb.mouseWorkInterval}` : '未读到') +
          '。回中延迟没有读命令（只能写，写入前请自己记下原值）。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  k5Card(): void {
    SectionCard({ title: 'K5 / K6 设置' }) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text('音频开关').fontSize($r('app.float.font_caption')).fontColor($r('app.color.text_secondary')).width(120)
          Text(this.hubSnap.usb.audioSwitch === 1 ? '开' : (this.hubSnap.usb.audioSwitch === 0 ? '关' : '未读到'))
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Button(this.hubSnap.usb.audioSwitch === 1 ? '关闭' : '开启')
            .height($r('app.float.touch_min'))
            .fontSize($r('app.float.font_caption'))
            .backgroundColor($r('app.color.brand'))
            .fontColor($r('app.color.text_on_brand'))
            .enabled(!this.busy)
            .onClick(() => {
              this.toggleAudio();
            })
        }
        .width('100%')
        UsbNumField({
          label: '随机点击范围',
          valueText: this.randomText,
          a11y: '随机点击范围',
          onValueChange: (v: string): void => {
            if (v !== `${this.hubSnap.usb.randomValue}`) {
              this.dirtyRandom = true;
            }
            this.randomText = v;
          }
        })
        Button('发送随机点击范围')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize($r('app.float.font_body'))
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .enabled(!this.busy)
          .onClick(() => {
            this.writeRandom();
          })
        Text('当前朝向值：' + (this.hubSnap.usb.ori >= 0 ? `${this.hubSnap.usb.ori}` : '未读到') +
          ((this.hubSnap.usb.model === YouyanModels.K6 || this.hubSnap.usb.model === YouyanModels.NEW_K5)
            ? `；音频反向：${this.hubSnap.usb.audioReverse >= 0 ? `${this.hubSnap.usb.audioReverse}` : '未读到'}` +
              `；麦克风音量：${this.hubSnap.usb.micVolume >= 0 ? `${this.hubSnap.usb.micVolume}` : '未读到'}` : ''))
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if (this.hubSnap.usb.model === YouyanModels.K6 || this.hubSnap.usb.model === YouyanModels.NEW_K5) {
          Button(this.hubSnap.usb.audioReverse === 1 ? '关闭音频反向' : '开启音频反向')
            .height($r('app.float.touch_min'))
            .width('100%')
            .fontSize($r('app.float.font_caption'))
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .enabled(!this.busy)
            .onClick(() => {
              this.toggleAudioReverse();
            })
          UsbNumField({
            label: '麦克风音量（K6）',
            valueText: this.micText,
            a11y: '麦克风音量',
            onValueChange: (v: string): void => {
              if (v !== `${this.hubSnap.usb.micVolume}`) {
                this.dirtyMic = true;
              }
              this.micText = v;
            }
          })
          Button('发送麦克风音量')
            .height($r('app.float.touch_min'))
            .width('100%')
            .fontSize($r('app.float.font_caption'))
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .enabled(!this.busy)
            .onClick(() => {
              this.writeMic();
            })
        }
        Text('AI 模式：' + (this.hubSnap.usb.aiMode === 1 ? '已发送开' :
          (this.hubSnap.usb.aiMode === 0 ? '已发送关' : '状态未读（发一次后记录本次发送的值）')))
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        Button(this.hubSnap.usb.aiMode === 1 ? '关闭 AI 模式' : '开启 AI 模式')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize($r('app.float.font_caption'))
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .enabled(!this.busy)
          .onClick(() => {
            this.toggleAi();
          })
      }
      .width('100%')
    }
  }

  @Builder
  flashCard(): void {
    SectionCard({ title: '设备日志（K5 / K6）' }) {
      Column({ space: 6 }) {
        Button('读取日志长度')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize($r('app.float.font_body'))
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .enabled(!this.busy && this.hubSnap.usb.isK5())
          .onClick(() => {
            this.readFlash();
          })
        Text('日志长度：' + (this.hubSnap.usb.flashLogLen >= 0 ? `${this.hubSnap.usb.flashLogLen}` : '未读到') +
          (this.hubSnap.usb.flashLogHex.length > 0 ? `；已收 ${this.hubSnap.usb.flashLogHex.length / 2} 字节` : ''))
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if (this.hubSnap.usb.flashLogHex.length > 0) {
          Text(this.hubSnap.usb.flashLogHex.length > 600 ? this.hubSnap.usb.flashLogHex.substring(0, 600) + '…'
            : this.hubSnap.usb.flashLogHex)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  mappingCard(): void {
    SectionCard({ title: '写入映射', subtitle: `${this.savedList.length} 个本地存档` }) {
      Column({ space: 6 }) {
        Text('从「我的配置 / 保存到本地」的存档里选一个写入幽眼：写的是映射 + 按键宏；' +
          'USB 协议没有回读校验（与 Android 原版一致），发送成功只代表已写入 USB，请到游戏里测试。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(17)
          .width('100%')
        if (this.writeBlockedReason().length > 0) {
          Text(`暂不能写入：${this.writeBlockedReason()}`)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.warning'))
            .lineHeight(17)
            .width('100%')
        }
        if (this.savedList.length === 0) {
          EmptyTip('还没有本地存档：在「选择方案」里按游戏选一个预设写入，或在编辑器里「保存到本地」。')
        }
        ForEach(this.savedList, (m: EditedMappingMeta) => {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(m.title.length > 0 ? m.title : m.name)
                .fontSize($r('app.float.font_body'))
                .fontColor($r('app.color.text_primary'))
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(`${m.controls} 个按键` + (m.game.length > 0 ? ` · ${this.gameLabelFor(m.game)}` : '') +
                (this.savedApplicable(m) ? '' : ' · 不适用于当前设备'))
                .fontSize($r('app.float.font_caption'))
                .fontColor(this.savedApplicable(m) ? $r('app.color.text_tertiary') : $r('app.color.danger'))
                .width('100%')
            }
            .layoutWeight(1)
            Button(this.applying ? '发送中…'
              : (!this.canWriteNow() ? '不可写' : (this.savedApplicable(m) ? '写入幽眼' : '不适用')))
              .height($r('app.float.touch_min'))
              .fontSize($r('app.float.font_body'))
              .backgroundColor(this.canWriteNow() && this.savedApplicable(m) ? $r('app.color.brand')
                : $r('app.color.neutral_soft'))
              .fontColor(this.canWriteNow() && this.savedApplicable(m)
                ? $r('app.color.text_on_brand') : $r('app.color.text_tertiary'))
              .borderRadius($r('app.float.radius_button'))
              .enabled(!this.applying && this.savedApplicable(m) && this.canWriteNow())
              .onClick(() => {
                this.askWriteMapping(m);
              })
              .accessibilityText(`把 ${m.title.length > 0 ? m.title : m.name} 写入幽眼，需要确认`)
          }
          .width('100%')
        }, (m: EditedMappingMeta) => `${m.name}-${m.updatedAt}`)
      }
      .width('100%')
    }
  }
}
