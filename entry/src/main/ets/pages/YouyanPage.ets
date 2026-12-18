/**
 * 幽眼 USB 页面（D4=USB AOA 259 / K5=387 / K6=388 / New K5=389=USB Host）。
 * 与 K3 BLE 完全独立；新基准 Android v1.30.3.3326（docs/31）。
 *
 * 能力（证据见 docs/31）：
 * - 连接：USB Accessory（AOA）或 USB Host（interface 255/241/1）自动识别；拔出自检；
 * - 信息：主版本 2,80 / 升级器 3,85；
 * - 压枪：D4 4 档力度（1,21 读 / 1,17 写 4B / 1,23 当前档）；K5 4 档配置（1,21 逐档 / 1,17 7B）；
 * - USB 设置：工作间隔 (1,3)/(1,4)，读 (1,5)/(1,6)；鼠标回中延迟 (1,20)；
 * - K5/K6：音频开关 (4,117)/(4,118)、随机点击 (1,28)/(1,29)、朝向 (1,64)/(1,65)；
 *   K6：音频反向 (4,119)/(4,120)、麦克风音量 (4,121)/(4,122)；flash 日志 (2,81)/(2,82)；
 * - 映射写入：本地存档 → `XiaoyaoCodec.encode`（USB 画像 259 → F0 00 尾）→ (1,16)；宏 → (1,18)。
 *   注意：USB **没有回读/ACK**（Android 原版如此），只能确认「已发送」；不假称已校验。
 */
import { AppConst, StoreKey } from '../common/AppConst';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { EditStore, EditedMappingMeta } from '../common/EditStore';
import { AppLog } from '../common/AppLog';
import { SectionCard, InfoRow, StatusChip } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';
import { YouyanSession, YouyanSnapshot, YouyanListener } from '../ble/YouyanSession';
import { YouyanModels, YouyanLink } from '../ble/YouyanUsb';
import { K5GunConfig, YouyanConst, YouyanProtocol } from '../protocol/YouyanProtocol';
import { EditCodec } from '../protocol/EditCodec';
import { EditMapping } from '../protocol/EditModel';
import { MacroStore, MacroWritePlan } from '../protocol/MacroStore';
import { XiaoyaoCodec } from '../protocol/XiaoyaoCodec';


/**
 * 幽眼数值输入行：必须是 @Component + @Prop。
 * 原 @Builder numField 的 text 按值传参：连接读回/「刷新设置」把草稿改回设备值时 TextInput 不刷新，
 * 用户会看到旧值仍以为是设备读到的值。@Prop 才能随父页 @State 更新。
 */
@Component
struct YouyanNumField {
  @Prop label: string = '';
  @Prop valueText: string = '';
  @Prop a11y: string = '';
  onValueChange: (v: string) => void = (v: string): void => {};

  build() {
    Row({ space: 8 }) {
      Text(this.label)
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width(120)
      TextInput({ text: this.valueText })
        .type(InputType.Number)
        .height($r('app.float.touch_min'))
        .fontSize(13)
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
export struct YouyanPage {
  @State tier: number = ScreenTier.COMPACT;
  @State snap: YouyanSnapshot = new YouyanSnapshot();
  @State devIntervalText: string = '';
  @State mouseIntervalText: string = '';
  @State resetTimeText: string = '';
  @State randomText: string = '';
  @State micText: string = '';
  @State k5Powers: Array<string> = ['0', '0', '0', '0', '0', '0', '0', '0', '0', '0', '0', '0'];
  @State savedList: Array<EditedMappingMeta> = [];
  @State busy: boolean = false;
  private session: YouyanSession = YouyanSession.get();
  private listener: YouyanListener = new YouyanListener();
  private pollId: number = -1;

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    AppStorage.setOrCreate<boolean>(StoreKey.YOUYAN_PAGE_ACTIVE, true);
    this.session.init();
    this.listener.onState = (s: YouyanSnapshot): void => {
      this.snap = s;
      this.syncDrafts(s);
    };
    this.session.addListener(this.listener);
    this.snap = this.session.snapshot();
    this.syncDrafts(this.snap);
    this.loadSaved();
    this.session.refreshAccessory();
    // 前台兜底轮询：usbManager 没有配件热插拔事件（docs/30 §4）
    this.pollId = setInterval((): void => {
      if (!this.snap.connected) {
        this.session.refreshAccessory();
      }
    }, 1500);
  }

  aboutToDisappear(): void {
    AppStorage.setOrCreate<boolean>(StoreKey.YOUYAN_PAGE_ACTIVE, false);
    this.session.removeListener(this.listener);
    if (this.pollId >= 0) {
      clearInterval(this.pollId);
      this.pollId = -1;
    }
  }

  private loadSaved(): void {
    try {
      this.savedList = EditStore.list();
    } catch (e) {
      this.savedList = [];
      AppLog.warn('usb', '读取本地存档列表失败', e);
    }
  }

  /** 只填空缺的草稿：不覆盖用户正在编辑的输入；force=true（手动刷新）时用设备回读值覆盖。 */
  private syncDrafts(s: YouyanSnapshot, force: boolean = false): void {
    if ((force || this.devIntervalText.length === 0) && s.workInterval >= 0) {
      this.devIntervalText = `${s.workInterval}`;
    }
    if ((force || this.mouseIntervalText.length === 0) && s.mouseWorkInterval >= 0) {
      this.mouseIntervalText = `${s.mouseWorkInterval}`;
    }
    if ((force || this.randomText.length === 0) && s.randomValue >= 0) {
      this.randomText = `${s.randomValue}`;
    }
    if ((force || this.micText.length === 0) && s.micVolume >= 0) {
      this.micText = `${s.micVolume}`;
    }
    if (s.isK5() && s.k5Guns.length === YouyanConst.GUN_GROUPS) {
      let allZero: boolean = true;
      for (let i = 0; i < this.k5Powers.length; i++) {
        if (this.k5Powers[i] !== '0') {
          allZero = false;
        }
      }
      if (force || allZero) {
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
    // D4：四档力度同样走 k5Powers 的 4 个输入框；此前只在 isK5 分支回填，D4 读到的值被显示成 0，
    // 直接点保存会把设备原有力度覆盖成 0。这里在草稿仍全 0（未被用户编辑）时回填设备读到的四档值。
    if (!s.isK5() && s.gunValues.length === YouyanConst.GUN_GROUPS) {
      let allZero: boolean = true;
      for (let i = 0; i < this.k5Powers.length; i++) {
        if (this.k5Powers[i] !== '0') {
          allZero = false;
        }
      }
      if (force || allZero) {
        // k5Powers 是 4 档 × 3 值（K5 用的 12 格），D4 只占前 4 格；不能要求 next.length == 12。
        const next: Array<string> = this.k5Powers.slice();
        for (let g = 0; g < s.gunValues.length; g++) {
          next[g] = `${s.gunValues[g]}`;
        }
        this.k5Powers = next;
      }
    }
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

  private async connect(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const ok: boolean = await this.session.connect();
      if (!ok) {
        const err: string = this.session.snapshot().errorText;
        this.toastLong(err.length > 0 ? err : '连接失败');
      } else {
        this.toast('已连接');
      }
    } finally {
      this.busy = false;
    }
  }

  private disconnect(): void {
    this.session.disconnect();
    this.toast('已断开');
  }

  private async refresh(): Promise<void> {
    if (!this.snap.connected || this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.session.readSettings();
      // 等回包到达（设备回包是异步 onFrame → snapshot）再把手动刷新读到的值强制写入草稿；
      // 否则 syncDrafts 的“不覆盖已有文字”会让「刷新设置」看起来毫无变化。
      await new Promise<void>((resolve: () => void): void => {
        setTimeout((): void => {
          resolve();
        }, 600);
      });
      this.snap = this.session.snapshot();
      this.syncDrafts(this.snap, true);
      this.toast('已刷新设置');
    } finally {
      this.busy = false;
    }
  }

  // ──────────────────────────────────────── 写入操作

  private async writeIntervals(): Promise<void> {
    const a: number = this.parseIntOr(this.devIntervalText, -1);
    const b: number = this.parseIntOr(this.mouseIntervalText, -1);
    if (a < 0 || a > 255 || b < 0 || b > 255) {
      this.toast('工作间隔请输入 0–255');
      return;
    }
    const ok1: boolean = await this.session.writeWorkInterval(a);
    const ok2: boolean = await this.session.writeMouseWorkInterval(b);
    this.toast(ok1 && ok2 ? '已发送工作间隔' : '发送失败');
  }

  private async writeMouseReset(): Promise<void> {
    const ms: number = this.parseIntOr(this.resetTimeText, -1);
    if (ms < 0 || ms > 0xFFFFFF) {
      this.toast('回中延迟请输入 0–16777215 毫秒');
      return;
    }
    const ok: boolean = await this.session.writeMouseResetTime(ms);
    this.toast(ok ? '已发送鼠标回中延迟' : '发送失败');
  }

  private async writeRandom(): Promise<void> {
    const v: number = this.parseIntOr(this.randomText, -1);
    if (v < 0 || v > 255) {
      this.toast('随机点击范围请输入 0–255');
      return;
    }
    const ok: boolean = await this.session.writeRandomDelta(v);
    this.toast(ok ? '已发送随机点击范围' : '发送失败');
  }

  private async writeD4Gun(): Promise<void> {
    const vals: Array<number> = [];
    for (let i = 0; i < YouyanConst.GUN_GROUPS; i++) {
      vals.push(0);
    }
    vals[0] = this.parseIntOr(this.k5Powers[0], 0);
    vals[1] = this.parseIntOr(this.k5Powers[1], 0);
    vals[2] = this.parseIntOr(this.k5Powers[2], 0);
    vals[3] = this.parseIntOr(this.k5Powers[3], 0);
    for (let i = 0; i < vals.length; i++) {
      if (vals[i] < 0 || vals[i] > 255) {
        this.toast('压枪力度请输入 0–255');
        return;
      }
    }
    const ok: boolean = await this.session.writeGun(vals);
    this.toast(ok ? '已发送压枪 4 档' : '发送失败');
  }

  private async writeOneK5Gun(index: number): Promise<void> {
    const base: number = index * 3;
    const c: K5GunConfig = new K5GunConfig();
    c.index = index;
    if (this.snap.k5Guns.length > index) {
      c.isSupport = this.snap.k5Guns[index].isSupport;
      c.isRepeat = this.snap.k5Guns[index].isRepeat;
    }
    c.power0 = this.parseIntOr(this.k5Powers[base], 0);
    c.power1 = this.parseIntOr(this.k5Powers[base + 1], 0);
    c.power2 = this.parseIntOr(this.k5Powers[base + 2], 0);
    if (c.power0 < 0 || c.power0 > 255 || c.power1 < 0 || c.power1 > 255 || c.power2 < 0 || c.power2 > 255) {
      this.toast('压枪功率请输入 0–255');
      return;
    }
    const ok: boolean = await this.session.writeK5GunConfig(c);
    this.toast(ok ? `已发送压枪档 ${index + 1}` : '发送失败');
  }

  private async toggleAudio(): Promise<void> {
    const next: number = this.snap.audioSwitch === 1 ? 0 : 1;
    const ok: boolean = await this.session.writeAudioSwitch(next);
    this.toast(ok ? (next === 1 ? '已开启音频' : '已关闭音频') : '发送失败');
  }

  private async toggleAi(): Promise<void> {
    const ok: boolean = await this.session.writeAiMode(true);
    this.toast(ok ? '已发送' : '发送失败');
  }

  private async toggleAudioReverse(): Promise<void> {
    const next: number = this.snap.audioReverse === 1 ? 0 : 1;
    const ok: boolean = await this.session.writeAudioReverse(next);
    this.toast(ok ? (next === 1 ? '已开启音频反向' : '已关闭音频反向') : '发送失败');
  }

  private async writeMic(): Promise<void> {
    const v: number = this.parseIntOr(this.micText, -1);
    if (v < 0 || v > 255) {
      this.toast('麦克风音量请输入 0–255');
      return;
    }
    const ok: boolean = await this.session.writeMicVolume(v);
    this.toast(ok ? '已发送麦克风音量' : '发送失败');
  }

  /** 把本地存档写入幽眼（XiaoyaoCodec.encode + USB 尾 F0 00 → (1,16)；宏 → (1,18)，0 起槽） */
  private async writeMapping(name: string): Promise<void> {
    if (!this.snap.connected) {
      this.toastLong('USB 幽眼已断开，请重新插线并连接后再写入');
      return;
    }
    if (this.busy) {
      this.toast('正在发送，请稍候…');
      return;
    }
    // 新包 zc.java G1：USB 且固件 >=8.10.10 的 K5/K6 映射要走 240/241 新编码（尚未移植）。
    // 用 D4 的 259 画像 / 旧编码写会产出错误字节；在 G1 完成前显式阻止 K5 系列映射写入（docs/32）。
    if (this.snap.isK5()) {
      this.toastLong('K5 / K6 的 USB 新编码（240/241）尚未移植，暂不写入映射，以免写坏设备键位');
      return;
    }
    let m: EditMapping | null = null;
    try {
      m = EditStore.load(name);
    } catch (e) {
      AppLog.warn('usb', '加载本地存档失败', e);
    }
    if (m === null) {
      this.toast('读取本地存档失败');
      return;
    }
    const issues: Array<string> = EditCodec.validate(m);
    // USB 幽眼：宏槽 10（新包 acx.java:32）、单宏 300 字节（aby 缓冲 300；BLE 才是 250）
    const macroIssues: Array<string> = MacroStore.validateForWrite(m, YouyanConst.K5_MACRO_SLOTS,
      YouyanConst.USB_MACRO_BYTES_MAX);
    for (let i = 0; i < macroIssues.length; i++) {
      issues.push(macroIssues[i]);
    }
    if (issues.length > 0) {
      this.toastLong(`无法写入：${issues[0]}`);
      return;
    }
    this.busy = true;
    try {
      MacroStore.normalizeLibraryOrder(m);
      const screenMin: number = 1080;
      const cfg = EditCodec.toXy(m, screenMin);
      const blob: Uint8Array | null = YouyanProtocol.encodeParams(cfg, screenMin);
      if (blob === null) {
        this.toastLong('内容太长，已停止（避免写坏键盘）');
        return;
      }
      if (blob.length > YouyanConst.USB_PAYLOAD_MAX) {
        this.toastLong(`编码后 ${blob.length} 字节，超过幽眼单包上限 ${YouyanConst.USB_PAYLOAD_MAX}`);
        return;
      }
      // Android 写映射顺序（zo.java:229-248, 283-299）：先逐个写宏（1,18），成功后才写参数（1,16）。
      const plans: Array<MacroWritePlan> = MacroStore.plansForWrite(m, screenMin, YouyanConst.K5_MACRO_SLOTS);
      let macroCount: number = 0;
      for (let i = 0; i < plans.length; i++) {
        const p: MacroWritePlan = plans[i];
        if (p.bytes.length === 0 || p.bytes.length > YouyanConst.USB_MACRO_BYTES_MAX) {
          this.toastLong(`宏「${p.macro.name}」编码长度异常，已停止，未写入映射`);
          return;
        }
        const mok: boolean = await this.session.writeMacro(p.slot, p.bytes);
        if (!mok) {
          this.toastLong(`宏「${p.macro.name}」发送失败，已停止，未写入映射`);
          return;
        }
        macroCount++;
      }
      const ok: boolean = await this.session.writeParams(blob);
      if (!ok) {
        this.toastLong('发送映射失败（USB 写入失败）');
        return;
      }
      this.toastLong(`已发送到幽眼（${blob.length} 字节）${macroCount > 0 ? `，宏 ${macroCount} 个` : ''}。` +
        'USB 无回读校验，请到游戏中测试');
    } finally {
      this.busy = false;
    }
  }

  /** 写入会覆盖幽眼当前映射，且 USB 没有 ACK；先明确告知风险，再调用原写入链路。 */
  private askWriteMapping(name: string, title: string): void {
    if (!this.snap.connected) {
      this.toastLong('USB 幽眼尚未连接，请先连接后再写入');
      return;
    }
    if (this.busy) {
      this.toast('正在发送，请稍候…');
      return;
    }
    const displayName: string = title.length > 0 ? title : name;
    const model: string = this.snap.model.length > 0 ? this.snap.model : '幽眼';
    try {
      this.getUIContext().showAlertDialog({
        title: '覆盖幽眼里的映射？',
        message: `将把本地配置「${displayName}」的映射和按键宏写入 ${model}。\n\n` +
          '这会覆盖设备当前的映射。USB 写入没有回读校验（ACK），发送成功也不代表已经在游戏中生效；写完后请进入游戏验证。',
        primaryButton: {
          value: '确认写入',
          action: (): void => {
            this.writeMapping(name);
          }
        },
        secondaryButton: {
          value: '取消',
          action: (): void => {
          }
        }
      });
    } catch (e) {
      AppLog.warn('usb', '打开写入映射确认弹窗失败，已取消写入', e);
      this.toastLong('无法打开写入确认，已取消本次写入');
    }
  }

  // ──────────────────────────────────────── UI

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier }) {
        this.connectCard()
        this.infoCard()
        if (this.snap.connected) {
          this.gunCard()
          this.intervalCard()
          if (this.snap.isK5()) {
            this.k5Card()
            // Android DeviceInfoActivity:626-634 仅 isK5K6K7 显示 flash log 入口；D4 不显示。
            this.flashCard()
          }
          this.mappingCard()
        }
      }
    }
    .title('USB 幽眼')
    .onShown(() => {
      this.session.refreshAccessory();
    })
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  connectCard(): void {
    SectionCard({ title: 'USB 幽眼', subtitle: this.snap.model.length > 0 ? this.snap.model : '未检测到' }) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          StatusChip({ text: this.snap.connected ? '已连接' : (this.snap.hasAccessory ? '已检测到' : '未检测到'),
            kind: this.snap.connected ? 1 : (this.snap.hasAccessory ? 2 : 0) })
          if (this.snap.accessory !== null) {
            Text(this.snap.accessory.label())
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
              .maxLines(2)
          }
        }
        .width('100%')

        Text(this.snap.statusText)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        if (this.snap.errorText.length > 0) {
          Text(this.snap.errorText)
            .fontSize(12)
            .fontColor($r('app.color.danger'))
            .width('100%')
        }
        Text('用数据线把幽眼接到手机（USB 或 OTG）；首次连接会弹系统授权框，请选择「允许」。' +
          'D4 走 USB 配件（AOA），K5 / K6 / New K5 走 USB Host，均为自动识别。' +
          '注意：Android 幽眼与 K3 走两套不同的连接方式，本页只管理 USB 幽眼。')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(17)
          .width('100%')
        Row({ space: 8 }) {
          Button(this.snap.connected ? '断开' : '连接 USB 幽眼')
            .height($r('app.float.touch_min'))
            .layoutWeight(1)
            .fontSize(13)
            .enabled(!this.busy && (this.snap.connected || this.snap.hasAccessory))
            .onClick(() => {
              if (this.snap.connected) {
                this.disconnect();
              } else {
                this.connect();
              }
            })
          Button('刷新设置')
            .height($r('app.float.touch_min'))
            .layoutWeight(1)
            .fontSize(13)
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .enabled(this.snap.connected && !this.busy)
            .onClick(() => {
              this.refresh();
            })
        }
        .width('100%')
        Button('重新检测')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize(13)
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            this.session.refreshAccessory();
          })
      }
      .width('100%')
    }
  }

  @Builder
  infoCard(): void {
    SectionCard({ title: '设备信息' }) {
      Column({ space: 4 }) {
        InfoRow({ label: '型号', value: this.snap.model.length > 0 ? this.snap.model : '-' })
        InfoRow({ label: '连接方式', value: this.snap.accessory === null ? '-' :
          (this.snap.accessory.link === YouyanLink.HOST ? 'USB Host（有线）' : 'USB 配件（AOA）') })
        InfoRow({ label: '固件版本', value: this.snap.fwText() })
        InfoRow({ label: '升级器版本', value: this.snap.updaterGit < 0 ? '-' : `${this.snap.updaterGit}` })
        if (this.snap.accessory !== null && this.snap.accessory.serialNumber.length > 0) {
          InfoRow({ label: '序列号', value: this.snap.accessory.serialNumber })
        }
        if (this.snap.accessory !== null && this.snap.accessory.productId >= 0) {
          InfoRow({ label: 'USB 标识', value: `VID ${this.snap.accessory.vendorId} / PID ${this.snap.accessory.productId}` })
        }
      }
      .width('100%')
    }
  }


  @Builder
  gunCard(): void {
    SectionCard({ title: '压枪（辅助射击）', subtitle: this.snap.isK5() ? 'K5 逐档配置' : 'D4 四档力度' }) {
      Column({ space: 6 }) {
        if (!this.snap.isK5()) {
          if (this.snap.gunIndex >= 0) {
            Text(`当前档位：第 ${this.snap.gunIndex + 1} 档`)
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          YouyanNumField({
            label: '档 1（0–255）',
            valueText: this.k5Powers[0],
            a11y: '压枪档 1 力度',
            onValueChange: (v: string): void => {
              this.k5Powers[0] = v;
            }
          })
          YouyanNumField({
            label: '档 2（0–255）',
            valueText: this.k5Powers[1],
            a11y: '压枪档 2 力度',
            onValueChange: (v: string): void => {
              this.k5Powers[1] = v;
            }
          })
          YouyanNumField({
            label: '档 3（0–255）',
            valueText: this.k5Powers[2],
            a11y: '压枪档 3 力度',
            onValueChange: (v: string): void => {
              this.k5Powers[2] = v;
            }
          })
          YouyanNumField({
            label: '档 4（0–255）',
            valueText: this.k5Powers[3],
            a11y: '压枪档 4 力度',
            onValueChange: (v: string): void => {
              this.k5Powers[3] = v;
            }
          })
          Button('保存 4 档力度')
            .height($r('app.float.touch_min'))
            .width('100%')
            .fontSize(13)
            .enabled(!this.busy)
            .onClick(() => {
              this.writeD4Gun();
            })
        } else {
          Text('K5 每档有 3 个力度值（power0/1/2）。改完某档后点该档「保存」。')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
          ForEach([0, 1, 2, 3], (g: number) => {
            Column({ space: 4 }) {
              Text(`压枪档 ${g + 1}` +
                (this.snap.k5Guns.length > g && this.snap.k5Guns[g].isSupport !== 0 ? ' · 支持' : ''))
                .fontSize(12)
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
                .fontSize(12)
                .backgroundColor($r('app.color.btn_secondary_bg'))
                .fontColor($r('app.color.text_primary'))
                .enabled(!this.busy)
                .onClick(() => {
                  this.writeOneK5Gun(g);
                })
            }
            .width('100%')
          }, (g: number) => `k5g-${g}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  k5PowerInput(g: number, p: number): void {
    TextInput({ text: this.k5Powers[g * 3 + p] })
      .type(InputType.Number)
      .height($r('app.float.touch_min'))
      .fontSize(12)
      .layoutWeight(1)
      .backgroundColor($r('app.color.bg_card_alt'))
      .borderRadius($r('app.float.radius_chip'))
      .accessibilityText(`压枪档 ${g + 1} 第 ${p + 1} 个力度`)
      .onChange((v: string) => {
        this.k5Powers[g * 3 + p] = v;
      })
  }

  @Builder
  intervalCard(): void {
    SectionCard({ title: 'USB 设置' }) {
      Column({ space: 6 }) {
        YouyanNumField({
            label: '设备工作间隔',
            valueText: this.devIntervalText,
            a11y: '设备工作间隔',
            onValueChange: (v: string): void => {
              this.devIntervalText = v;
            }
          })
        YouyanNumField({
            label: '鼠标工作间隔',
            valueText: this.mouseIntervalText,
            a11y: '鼠标工作间隔',
            onValueChange: (v: string): void => {
              this.mouseIntervalText = v;
            }
          })
        Button('发送工作间隔')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize(13)
          .enabled(!this.busy)
          .onClick(() => {
            this.writeIntervals();
          })
        YouyanNumField({
            label: '鼠标回中延迟(ms)',
            valueText: this.resetTimeText,
            a11y: '鼠标回中延迟毫秒',
            onValueChange: (v: string): void => {
              this.resetTimeText = v;
            }
          })
        Button('发送回中延迟')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize(13)
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .enabled(!this.busy)
          .onClick(() => {
            this.writeMouseReset();
          })
        Text('当前：设备间隔 ' + (this.snap.workInterval >= 0 ? `${this.snap.workInterval}` : '未读到') +
          '，鼠标间隔 ' + (this.snap.mouseWorkInterval >= 0 ? `${this.snap.mouseWorkInterval}` : '未读到') +
          '。回中延迟没有读命令（只能写，写入前请自己记下原值）。')
          .fontSize(11)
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
          Text('音频开关').fontSize(12).fontColor($r('app.color.text_secondary')).width(120)
          Text(this.snap.audioSwitch === 1 ? '开' : (this.snap.audioSwitch === 0 ? '关' : '未读到'))
            .fontSize(12)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Button(this.snap.audioSwitch === 1 ? '关闭' : '开启')
            .height($r('app.float.touch_min'))
            .fontSize(12)
            .enabled(!this.busy)
            .onClick(() => {
              this.toggleAudio();
            })
        }
        .width('100%')
        YouyanNumField({
            label: '随机点击范围',
            valueText: this.randomText,
            a11y: '随机点击范围',
            onValueChange: (v: string): void => {
              this.randomText = v;
            }
          })
        Button('发送随机点击范围')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize(13)
          .enabled(!this.busy)
          .onClick(() => {
            this.writeRandom();
          })
        Text('当前朝向值：' + (this.snap.ori >= 0 ? `${this.snap.ori}` : '未读到') +
          ((this.snap.model === YouyanModels.K6 || this.snap.model === YouyanModels.NEW_K5)
            ? `；音频反向：${this.snap.audioReverse >= 0 ? `${this.snap.audioReverse}` : '未读到'}` +
              `；麦克风音量：${this.snap.micVolume >= 0 ? `${this.snap.micVolume}` : '未读到'}` : ''))
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if ((this.snap.model === YouyanModels.K6 || this.snap.model === YouyanModels.NEW_K5)) {
          Button(this.snap.audioReverse === 1 ? '关闭音频反向' : '开启音频反向')
            .height($r('app.float.touch_min'))
            .width('100%')
            .fontSize(12)
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .enabled(!this.busy)
            .onClick(() => {
              this.toggleAudioReverse();
            })
          YouyanNumField({
            label: '麦克风音量（K6）',
            valueText: this.micText,
            a11y: '麦克风音量',
            onValueChange: (v: string): void => {
              this.micText = v;
            }
          })
          Button('发送麦克风音量')
            .height($r('app.float.touch_min'))
            .width('100%')
            .fontSize(12)
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .enabled(!this.busy)
            .onClick(() => {
              this.writeMic();
            })
        }
        Button('发送 AI 模式（开）')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize(12)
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
    SectionCard({ title: '设备日志（flash log）' }) {
      Column({ space: 6 }) {
        Button('读取日志长度')
          .height($r('app.float.touch_min'))
          .width('100%')
          .fontSize(13)
          .enabled(!this.busy && this.snap.isK5())
          .onClick(() => {
            this.session.readFlashLog();
            this.toast('已请求日志长度');
          })
        Text('日志长度：' + (this.snap.flashLogLen >= 0 ? `${this.snap.flashLogLen}` : '未读到') +
          (this.snap.flashLogHex.length > 0 ? `；已收 ${this.snap.flashLogHex.length / 2} 字节` : ''))
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if (this.snap.flashLogHex.length > 0) {
          Text(this.snap.flashLogHex.length > 600 ? this.snap.flashLogHex.substring(0, 600) + '…'
            : this.snap.flashLogHex)
            .fontSize(10)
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
        Text('从「我的配置 / 保存到本地」的存档里选一个写入幽眼。写的是映射 + 按键宏；' +
          'USB 协议没有回读/ACK（与 Android 原版一致），发送成功只代表已写入 USB，请到游戏里测试。' +
          '写前请确认设备已连接且映射匹配当前游戏。')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(17)
          .width('100%')
        if (this.savedList.length === 0) {
          Text('还没有本地存档：在编辑器「保存到本地」或在推荐配置里「添加到我的配置」后再回来。')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        ForEach(this.savedList, (m: EditedMappingMeta) => {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(m.title.length > 0 ? m.title : m.name)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
              Text(`${m.controls} 个按键` + (m.game.length > 0 ? ` · ${m.game}` : ''))
                .fontSize(10)
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
            }
            .layoutWeight(1)
            Button('写入幽眼')
              .height($r('app.float.touch_min'))
              .fontSize(13)
              .backgroundColor($r('app.color.brand'))
              .fontColor($r('app.color.text_on_brand'))
              .borderRadius($r('app.float.radius_button'))
              .enabled(!this.busy)
              .onClick(() => {
                this.askWriteMapping(m.name, m.title);
              })
              .accessibilityText(`把 ${m.title.length > 0 ? m.title : m.name} 写入幽眼，需要确认`)
          }
          .width('100%')
        }, (m: EditedMappingMeta) => `${m.name}`)
      }
      .width('100%')
    }
  }
}
