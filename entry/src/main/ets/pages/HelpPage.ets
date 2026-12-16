/**
 * 使用必看 / 快捷键速查（#86）。
 * 从首页与设置页进入；与编辑器「更多 → 使用帮助」浮层（EditorHelpOverlay）保持同一套口径。
 *
 * 玩家不看源码也要知道的 4 件核心事实：
 * 1) 物理开关：鸿蒙手机拨「安卓 / 通用」端（勿拨苹果端）；
 * 2) 配置写入 K3 后直接切到桌面打开游戏，不需要悬浮窗、不用保持 App 在前台；
 * 3) 游戏内快捷键：Win+Alt+1/2 切两套键位，Win/Ctrl+1~4 切 4 档压枪，开关键/终止键按配置；
 * 4) 排查流：检查物理开关 → 按键测试确认硬件反应 → 重新写入 / 恢复默认。
 */
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { RouteName } from '../common/AppConst';
import { SectionCard } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';

@Component
export struct HelpPage {
  @State tier: number = ScreenTier.COMPACT;
  private pathStack: NavPathStack | undefined = undefined;

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier }) {
        this.overviewCard()
        this.switchCard()
        this.k3PairCard()
        this.playCard()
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
  overviewCard(): void {
    SectionCard({ title: '先看这 4 件事' }) {
      Text('配置写进键盘后就能脱离 App 使用。物理开关、开玩方式、游戏内快捷键、出问题怎么查，都在这一页。')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .lineHeight(19)
        .width('100%')
    }
  }

  @Builder
  switchCard(): void {
    SectionCard({ title: '① 先确认物理开关' }) {
      Column({ space: 6 }) {
        Text('请把 K3 侧边开关拨在「安卓 / 通用」端，不要拨到苹果端。')
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .lineHeight(20)
        Text('拨到苹果端会连不上，或进游戏后按键没有反应。')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  k3PairCard(): void {
    SectionCard({ title: '首次连接 K3（4 步）' }) {
      Column({ space: 8 }) {
        this.stepRow('1', 'K3 开机：短按蓝牙键开机，指示灯亮起。')
        this.stepRow('2', 'K3 进入配对状态：长按蓝牙键（或按说明书操作），直到指示灯快闪。')
        this.stepRow('3', '连接键盘鼠标：按说明书把键盘、鼠标（或 USB 接收器）接到 K3 上。')
        this.stepRow('4', '连接 K3：手机打开蓝牙，回到首页点「扫描设备」，在列表里选 K3 连接。')
        Text('步骤名称取自 iOS 版「连接引导」原文（1.K3开机 / 2.K3进入配对状态 / 3.连接键盘鼠标 / 4.连接K3），' +
          '具体按键以随机器说明书为准。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(16)
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  playCard(): void {
    SectionCard({ title: '② 配置写入后，直接开玩' }) {
      Column({ space: 6 }) {
        Text('在「选游戏 / 换方案」里选中配置后点「直接写入键盘（推荐）」，或在编辑器点' +
          '「更多 → 保存到键盘」把配置写入 K3 后，直接切回桌面打开游戏即可。')
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .lineHeight(20)
        Text('不需要悬浮窗，也不需要让本 App 保持在前台。')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  shortcutCard(): void {
    SectionCard({ title: '③ 游戏内快捷键速查' }) {
      Column({ space: 10 }) {
        this.shortcutRow('Win + Alt + 1', '配置 1（常用 / 自动）')
        this.shortcutRow('Win + Alt + 2', '配置 2（备用 / 手动）')
        this.shortcutRow('Win / Ctrl + 1 / 2 / 3 / 4', '切换 4 档压枪力度；需在键位配置里设置【辅助射击】按键后生效')
        this.shortcutRow('开关键 / 终止键', '按你在键位配置里设置的键生效；没设置就不生效')
        Divider().color($r('app.color.divider'))
        Text('老版本或论坛里说的「A 空间」就是配置 1（常用 / 自动），「M 空间」就是配置 2（备用 / 手动）。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(16)
      }
      .width('100%')
    }
  }

  @Builder
  shortcutRow(keys: string, desc: string): void {
    Column({ space: 2 }) {
      Text(keys)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.brand_text'))
        .width('100%')
      Text(desc)
        .fontSize(12)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
        .lineHeight(18)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .backgroundColor($r('app.color.bg_card_alt'))
    .borderRadius($r('app.float.radius_chip'))
  }

  @Builder
  troubleshootCard(): void {
    SectionCard({ title: '④ 连不上 / 按键没反应？按顺序排查' }) {
      Column({ space: 8 }) {
        this.stepRow('1', '检查 K3 物理开关是否拨在安卓 / 通用端。')
        this.stepRow('2', '打开「按键测试」，按一下键盘或动一下鼠标，确认硬件有反应。')
        this.stepRow('3', '回首页重新连接键盘；或到编辑器点「更多 → 保存到键盘 · 配置 1（常用 / 自动）」重新写入配置；' +
          '必要时用「更多 → 恢复默认」恢复默认键位。')
      }
      .width('100%')
    }
  }

  @Builder
  stepRow(num: string, text: string): void {
    Row({ space: 8 }) {
      Text(num)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.brand_text'))
        .width(22)
        .height(22)
        .textAlign(TextAlign.Center)
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius(11)
      Text(text)
        .fontSize(12)
        .fontColor($r('app.color.text_primary'))
        .lineHeight(18)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  quickActionsCard(): void {
    SectionCard({ title: '现在去试试' }) {
      Row({ space: 10 }) {
        Button('去按键测试')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize(13)
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            if (this.pathStack !== undefined) {
              this.pathStack.pushPath({ name: RouteName.INPUT });
            }
          })
        Button('压枪与设备设置')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize(13)
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .onClick(() => {
            if (this.pathStack !== undefined) {
              this.pathStack.pushPath({ name: RouteName.DEVICE });
            }
          })
      }
      .width('100%')
    }
  }
}
