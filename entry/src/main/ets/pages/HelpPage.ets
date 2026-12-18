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

@Component
export struct HelpPage {
  @State tier: number = ScreenTier.COMPACT;
  private pathStack: NavPathStack | undefined = undefined;

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier, bottomPadding: 32 }) {
        Text('配置写入键盘后，切回游戏就能使用。下面是连接、快捷键和排查方法。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
          .lineHeight($r('app.float.line_body'))
          .width('100%')
          .padding({ left: 2, right: 2, bottom: 2 })
        this.switchCard()
        this.k3PairCard()
        this.usbCard()
        this.playCard()
        this.interopCard()
        this.shortcutCard()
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
    SectionCard({ title: '1. 先检查物理开关' }) {
      Column({ space: 10 }) {
        Text('把 K3 侧边开关拨到「安卓 / 通用」端。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .fontWeight(FontWeight.Medium)
          .width('100%')
          .lineHeight(22)
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
            .fontSize(18)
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
    SectionCard({ title: '2. 首次连接 K3' }) {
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
    SectionCard({ title: '3. USB 幽眼（D4 / K5 / K6）' }) {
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
    SectionCard({ title: '4. 配置写入后怎么用' }) {
      Column({ space: 10 }) {
        Text('在「选择方案」里先选游戏、再点方案详情的「写入键盘（推荐）」（USB 幽眼为「发送到 USB 幽眼」），' +
          '或在编辑器里点「保存 / 更多 → 保存到键盘」。写完后切回桌面，打开游戏。')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .lineHeight(22)
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.checkmark_circle'))
            .fontSize(18)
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
    SectionCard({ title: '5. 游戏内快捷键' }) {
      Column({ space: 12 }) {
        this.shortcutRow('Win + Alt + 1', '配置 1（常用 / 自动）')
        this.shortcutRow('Win + Alt + 2', '配置 2（备用 / 手动）')
        this.shortcutRow('Win / Ctrl + 1 / 2 / 3 / 4', '切换 4 档压枪力度；力度可在设备页调节（辅助射击按键配置暂未开放）')
        this.shortcutRow('开关键 / 终止键', '按你在键位配置里设置的键生效；没设置就不生效')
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
        .fontSize(14)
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
    SectionCard({ title: '6. 连不上或按键没反应' }) {
      Column({ space: 12 }) {
        this.stepRow('1', '检查 K3 物理开关是否在安卓 / 通用端。')
        this.stepRow('2', '打开「按键测试」，按一下键盘或动一下鼠标，确认硬件有反应。')
        this.stepRow('3', '回首页重新连接键盘；或到编辑器的「保存 / 更多 → 保存到键盘」重新写入配置；必要时用「恢复默认」。')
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
