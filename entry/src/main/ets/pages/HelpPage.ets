/**
 * 使用必看 / 快捷键速查（#86）。
 * 从首页与设置页进入；与编辑器「更多 → 使用帮助」浮层保持同一口径。
 * 文案采用直接的产品说明，不使用英文 eyebrow / 营销式大标题。
 */
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { RouteName } from '../common/AppConst';
import { SectionCard } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { UiButton } from '../view/DesignComponents';
import { ActiveDeviceSnapshot, DeviceHub, DeviceListener } from '../common/DeviceHub';
import { AppLog } from '../common/AppLog';

@Component
export struct HelpPage {
  @State tier: number = ScreenTier.COMPACT;
  /** #130 A：当前连接方式（USB 幽眼 vs 蓝牙 K3）——K3 专属卡片只对蓝牙/未连接可见 */
  @State hubSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  private hub: DeviceHub = DeviceHub.get();
  private listener: DeviceListener = new DeviceListener();
  private pathStack: NavPathStack | undefined = undefined;

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    try {
      this.hub.init();
      this.hubSnap = this.hub.snapshot();
      this.listener.onState = (s: ActiveDeviceSnapshot): void => {
        this.hubSnap = s;
      };
      this.hub.addListener(this.listener);
    } catch (e) {
      AppLog.warn('ui', '帮助页订阅设备状态失败（保持默认全部显示）', e);
    }
  }

  aboutToDisappear(): void {
    this.hub.removeListener(this.listener);
  }

  /** K3（蓝牙键盘）专属内容：物理开关 / 首次配对 / 游戏内快捷键 */
  private showK3Cards(): boolean {
    return !this.hubSnap.isUsb();
  }

  /** USB 幽眼说明：已连接 USB 或未连接时显示；BLE 已连接时收起 */
  private showUsbCard(): boolean {
    return !this.hubSnap.isBle();
  }

  private introText(): string {
    if (this.hubSnap.isUsb()) {
      return `当前通过 USB 连接（${this.hubSnap.displayName()}）：下面只显示 USB 幽眼的连接与排查说明，` +
        '蓝牙键盘 K3 专属的物理开关 / 配对 / 快捷键说明已隐藏。';
    }
    if (this.hubSnap.isBle()) {
      return `当前通过蓝牙连接（${this.hubSnap.displayName()}）：下面为 K3 蓝牙键盘的连接、快捷键和排查说明。`;
    }
    return '未连接设备：下面同时列出蓝牙键盘（K3）与 USB 幽眼两种连接方式的说明，请按你手上的设备查看；' +
      '连接后只显示对应设备的内容。';
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier, bottomPadding: 32 }) {
        Text(this.introText())
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
          .lineHeight($r('app.float.line_body'))
          .width('100%')
          .padding({ left: 2, right: 2, bottom: 2 })
        if (this.showK3Cards()) {
          this.switchCard()
          this.k3PairCard()
        }
        if (this.showUsbCard()) {
          this.usbCard()
        }
        this.playCard()
        this.interopCard()
        if (this.showK3Cards()) {
          this.shortcutCard()
        }
        this.troubleshootCard()
        this.quickActionsCard()
      }
    }
    .title($r('app.string.nav_help'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  switchCard(): void {
    SectionCard({ title: '先检查物理开关（蓝牙 K3）' }) {
      Column({ space: 10 }) {
        Text('把 K3 侧边开关拨到「安卓 / 通用」端。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .fontWeight(FontWeight.Medium)
          .width('100%')
          .lineHeight(22)
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
            .fontSize($r('app.float.font_section'))
            .fontColor([$r('app.color.danger')])
          Text('拨到苹果端会连不上，或进游戏后按键没有反应。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.danger'))
            .lineHeight(19)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('app.color.danger_soft'))
        .borderRadius($r('app.float.radius_card_sm'))
      }
      .width('100%')
    }
  }

  @Builder
  k3PairCard(): void {
    SectionCard({ title: '首次连接 K3（蓝牙）' }) {
      Column({ space: 12 }) {
        this.stepRow('1', '短按蓝牙键开机，指示灯亮起。')
        this.stepRow('2', '长按蓝牙键（或按说明书操作）进入配对状态，直到指示灯快闪。')
        this.stepRow('3', '按说明书把键盘、鼠标（或 USB 接收器）接到 K3 上。')
        this.stepRow('4', '手机打开蓝牙，回到首页点「扫描附近的设备」，在列表里选择 K3。')
        Text('步骤名称取自 iOS 版连接引导，具体操作以随机器说明书为准。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(19)
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  usbCard(): void {
    SectionCard({ title: 'USB 幽眼（D4 / K5 / K6）' }) {
      Column({ space: 10 }) {
        Text('用数据线把幽眼接到手机（或 OTG 线）；首次连接会弹系统 USB 授权框，请选择「允许」。' +
          '连接成功后首页会把它显示为「当前设备」，不需要蓝牙。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .lineHeight(22)
          .width('100%')
        Text('USB 幽眼没有回读（无 ACK）：发送成功只代表已发送，请到游戏里验证。' +
          '每次写入成功都会自动保存一份本地副本；回到首页点「微调当前键位」可以接着改，' +
          '这份副本也会出现在「选择方案 → 对应游戏 → 我的配置」里。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_secondary'))
          .lineHeight(19)
          .width('100%')
        Text('K5 / K6 / New K5 的 USB 映射新编码（240 / 241）尚未移植，目前会提示不能写入映射。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(19)
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  playCard(): void {
    SectionCard({ title: '配置写入后怎么用' }) {
      Column({ space: 10 }) {
        Text('在「选择方案」里先选游戏、再点方案详情的「写入键盘（推荐）」（USB 幽眼为「发送到 USB 幽眼」），' +
          '或在编辑器里点「保存 / 更多 → 保存到键盘」。写完后切回桌面，打开游戏。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .lineHeight(22)
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.checkmark_circle'))
            .fontSize($r('app.float.font_section'))
            .fontColor([$r('app.color.success')])
          Text('不需要悬浮窗，也不用让这个 App 一直留在前台。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
    }
  }

  @Builder
  interopCard(): void {
    SectionCard({ title: '配置分享与互通' }) {
      Column({ space: 10 }) {
        Text('在「选择方案」进入某个游戏后选中方案并点「分享」，可以通过系统分享发给好友，或导出 .d 文件。' +
          '对方在首页「选择方案 → 导入 / 接收配置」里粘贴文本或选择文件即可识别。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .lineHeight(22)
          .width('100%')
        Text('.d 文本与安卓原版的 custom.d / default.d 格式一致；其它设备分享出的 .d 或 JSON 也可以导入，导入前请先看方案详情和适用比例。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_secondary'))
          .lineHeight(19)
          .width('100%')
        Text('原版登录后的二维码、口令有效期分享依赖官方云服务，本应用不提供同款云端；这里使用的是离线文本、文件和系统分享。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(19)
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  shortcutCard(): void {
    SectionCard({ title: '游戏内快捷键（蓝牙 K3）' }) {
      Column({ space: 12 }) {
        this.shortcutRow('Win + Alt + 1', '配置 1（常用 / 自动）')
        this.shortcutRow('Win + Alt + 2', '配置 2（备用 / 手动）')
        this.shortcutRow('Win / Ctrl + 1 / 2 / 3 / 4', '切换 4 档压枪力度；先在编辑器把鼠标键改成「辅助射击」，再在「配置 1~4」调力度')
        this.shortcutRow('开关键 / 终止键', '按你在键位配置里设置的键生效；没设置就不生效')
        Text('压枪设置：在编辑器点开火键（鼠标键）→ 左栏点「辅助射击」（在「按下抬起点击」之后）→ 右栏「配置 1~4」选档并拖「力度」0~100 → 点「完成」→「保存 / 更多 → 保存到键盘」。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .lineHeight(19)
        Text('论坛里说的「A 空间」就是配置 1，「M 空间」就是配置 2。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(19)
      }
      .width('100%')
    }
  }

  @Builder
  shortcutRow(keys: string, desc: string): void {
    Column({ space: 5 }) {
      Text(keys)
        .fontSize($r('app.float.font_body'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .backgroundColor($r('app.color.bg_card_alt'))
        .borderRadius($r('app.float.radius_chip'))
      Text(desc)
        .fontSize($r('app.float.font_body'))
        .fontColor($r('app.color.text_primary'))
        .width('100%')
        .lineHeight(21)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  troubleshootCard(): void {
    SectionCard({ title: this.hubSnap.isUsb() ? 'USB 连不上或按键没反应'
      : (this.hubSnap.isBle() ? '蓝牙 K3 连不上或按键没反应' : '连不上或按键没反应（蓝牙 K3 / USB 幽眼）') }) {
      Column({ space: 12 }) {
        if (!this.hubSnap.isUsb()) {
          Text('蓝牙键盘 K3')
            .fontSize($r('app.float.font_caption'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_secondary'))
          this.stepRow('1', '检查 K3 物理开关是否在安卓 / 通用端。')
          this.stepRow('2', '打开「按键测试」，按一下键盘或动一下鼠标，确认硬件有反应。')
          this.stepRow('3', '回首页重新连接键盘；或到编辑器的「保存 / 更多 → 保存到键盘」重新写入配置；必要时用「恢复默认」。')
        }
        if (!this.hubSnap.isBle()) {
          Text('USB 幽眼')
            .fontSize($r('app.float.font_caption'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_secondary'))
          this.stepRow('1', '检查数据线是否支持数据传输（有些线只能充电），必要时用 OTG 转接头；换一根线或换个口再试。')
          this.stepRow('2', '首次连接在系统 USB 授权弹窗点「允许」；没弹窗就拔插数据线，或回首页重新检测设备。')
          this.stepRow('3', '确认首页「当前设备」显示的是幽眼型号（如 D4）。USB 没有回读（无 ACK），发送成功后请到游戏里验证按键是否生效。')
          this.stepRow('4', 'K5 / K6 / New K5 目前不支持写入映射（只可查看设置/日志）；D4 固件未读到时点「刷新设置」或重新连接后再写入。')
        }
      }
      .width('100%')
    }
  }

  @Builder
  stepRow(num: string, text: string): void {
    Row({ space: 12 }) {
      Text(num)
        .fontSize($r('app.float.font_caption'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.brand_text'))
        .width(26)
        .height(26)
        .textAlign(TextAlign.Center)
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius(8)
      Text(text)
        .fontSize($r('app.float.font_body'))
        .fontColor($r('app.color.text_primary'))
        .lineHeight(22)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  quickActionsCard(): void {
    Row({ space: 10 }) {
      UiButton({
        label: '去按键测试',
        kind: 1,
        showIcon: true,
        icon: $r('sys.symbol.mouse'),
        onTap: (): void => {
          if (this.pathStack !== undefined) {
            this.pathStack.pushPath({ name: RouteName.INPUT });
          }
        }
      })
        .layoutWeight(1)
      UiButton({
        label: '设备设置',
        kind: 0,
        showIcon: true,
        icon: $r('sys.symbol.gearshape'),
        onTap: (): void => {
          if (this.pathStack !== undefined) {
            this.pathStack.pushPath({ name: RouteName.DEVICE });
          }
        }
      })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: 4 })
  }
}
