/**
 * 关于页（对照安卓 AboutActivity / AboutFragment，res/layout/activity_about.xml）。
 *
 * 原版条目与行为（逐条对齐，来源 ui/activity/AboutActivity.java）：
 *   1. App 图标 + 名称                       —— 原版是品牌名，本仓用应用名
 *   2. 版本号                               —— Activity:54,104-109；5 连击（600ms 窗口）翻转隐藏调试开关
 *   3. 官方网站 www.handjoy.com             —— :64-65 → WebActivity 打开（此处用系统浏览器）
 *   4. 微信公众号 handjoy66                 —— 原版 :99 走 default 分支、无任何点击处理；
 *                                              鸿蒙无公众号跳转能力，改为「复制到剪贴板」
 *   5. 版权 掌趣环球科技有限公司版权所有       —— activity_about.xml:5
 *
 * 安卓的 QQ 群条目是 visibility=gone 的隐藏项（activity_about.xml:12），不移植。
 */
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { AppConst } from '../common/AppConst';
import { AppLog } from '../common/AppLog';
import { SettingsStore } from '../common/SettingsStore';
import { HjSession } from '../ble/HjSession';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, InfoRow } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';

/** 版本号连击打开隐藏调试开关：原版 600ms 内的 5 次点击（AboutActivity:73-97） */
const TAP_WINDOW_MS: number = 600;
const TAP_REQUIRED: number = 5;

@Component
export struct AboutPage {
  @State tier: number = ScreenTier.COMPACT;
  /**
   * 专业模式（响应式）。不能直接用 SettingsStore.getDeveloperMode() 渲染：
   * 那是非响应式 getter，连点翻转后本页不会刷新（ArkUI 常见陷阱）。
   */
  @State devMode: boolean = false;
  /** 版本号连击计数与「上一次点击」时间（滑动窗口，对齐安卓 AboutActivity:77-97） */
  private tapCount: number = 0;
  private tapLastAt: number = 0;
  private pathStack: NavPathStack | undefined = undefined;

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.devMode = SettingsStore.getDeveloperMode();
  }

  build() {
    NavDestination() {
      // 关于页内容不足一屏时保持原版居中效果（Scroll.align 默认 Alignment.Center）
      PageContainer({ tier: this.tier, scrollBarState: BarState.Auto, alignTop: false }) {
        this.brandCard()
        this.linksCard()
        this.copyrightCard()
      }
    }
    .title('关于')
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    .backgroundColor($r('app.color.bg_page'))
  }

  /** App 图标 + 名称 + 版本号（版本号 5 连击） */
  @Builder
  brandCard(): void {
    SectionCard({ title: '应用' }) {
      Column({ space: 10 }) {
        Image($r('app.media.startIcon'))
          .width(72)
          .height(72)
          .objectFit(ImageFit.Contain)
          .draggable(false)
          .accessibilityText('应用图标')
        Text(AppConst.APP_NAME)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        // 版本号：连击 5 次切换隐藏调试开关（原版 firmware_debug）
        Text(`v${AppConst.APP_VERSION}`)
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .constraintSize({ minHeight: $r('app.float.touch_min') })
          .onClick(() => {
            this.onVersionTap();
          })
          .accessibilityText(`版本号 ${AppConst.APP_VERSION}`)
          .accessibilityRole(AccessibilityRoleType.BUTTON)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
  }

  /** 官方网站 / 微信公众号（原版 AboutActivity:64-72） */
  @Builder
  linksCard(): void {
    SectionCard({ title: '联系我们' }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('官方网站')
              .fontSize(15)
              .fontColor($r('app.color.text_primary'))
            Text('www.handjoy.com')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('打开')
            .fontSize($r('app.float.font_body'))
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.brand_soft'))
            .borderRadius($r('app.float.radius_chip'))
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.openUrl('http://www.handjoy.com');
            })
            .accessibilityText('打开官方网站')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
        }
        .width('100%')

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('微信公众号')
              .fontSize(15)
              .fontColor($r('app.color.text_primary'))
            Text('handjoy66')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('复制')
            .fontSize($r('app.float.font_body'))
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.brand_soft'))
            .borderRadius($r('app.float.radius_chip'))
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.copyText('handjoy66');
            })
            .accessibilityText('复制公众号')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  /** 版权 + 免责说明（activity_about.xml:5「掌趣环球科技有限公司版权所有」） */
  @Builder
  copyrightCard(): void {
    SectionCard({ title: '版权' }) {
      Column({ space: 6 }) {
        Text('掌趣环球科技有限公司版权所有')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        if (this.devMode) {
          InfoRow({ label: '系统 API', value: `${deviceInfo.sdkApiVersion}` })
          InfoRow({ label: '手机型号', value: deviceInfo.productModel })
          InfoRow({ label: '应用包名', value: AppConst.BUNDLE })
        }
        Divider().color($r('app.color.divider'))
        Text('本应用为非官方维护工具，用于个人 HandJoy 键鼠设备的连接、配置与故障诊断，与设备厂商无隶属关系。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(16)
      }
      .width('100%')
    }
  }

  /**
   * 版本号连击（原版 AboutActivity:73-97）：600ms 内连点 5 次翻转隐藏调试开关。
   * 原版成功提示是英文调试文案，这里保留行为、改成中文提示。
   */
  private onVersionTap(): void {
    const now: number = Date.now();
    // 滑动窗口：每次成功点击都把「上一次点击时间」刷新为 now，对齐安卓
    // `if (now - mVerStartClickMillis < 600) { mVerStartClickMillis = now; count++ }`
    // （AboutActivity:77-97）。用固定首击起点的写法要求 5 次点击全在 600ms 内，实际不可触发。
    if (now - this.tapLastAt > TAP_WINDOW_MS) {
      this.tapCount = 0;
    }
    this.tapLastAt = now;
    this.tapCount++;
    if (this.tapCount < TAP_REQUIRED) {
      return;
    }
    this.tapCount = 0;
    this.tapLastAt = 0;
    // 翻转「专业模式」：等价于原版 firmware_debug 可见性切换。
    // 必须走 HjSession.setDeveloperMode：它同时更新 HjSession.state.developerMode（其它页面
    // 读的是快照），并负责落盘（HjSession.ets:308-312 的契约）。
    const next: boolean = !this.devMode;
    HjSession.get().setDeveloperMode(next);
    this.devMode = next;
    showToast(this.getUIContext(), next ? '已开启专业模式' : '已关闭专业模式', AppConst.TOAST_DEFAULT_MS);
    AppLog.info('ui', `关于页版本号连击：专业模式=${next}`);
  }

  private openUrl(url: string): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    // openLink 返回 Promise：入参非法才同步抛，启动失败通过 promise 返回错误。
    // 必须挂 catch，否则运行期失败会变成未处理的 promise rejection 且用户没有任何提示。
    try {
      ctx.openLink(url, { appLinkingOnly: false }).catch((e: BusinessError) => {
        AppLog.warn('ui', `打开链接失败（${e.code}），改为复制`, e);
        this.copyText(url);
      });
    } catch (e) {
      AppLog.warn('ui', `打开链接参数非法：${(e as BusinessError).code}`, e);
      this.copyText(url);
    }
  }

  private async copyText(text: string): Promise<void> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      showToast(this.getUIContext(), '已复制：' + text, AppConst.TOAST_DEFAULT_MS);
    } catch (e) {
      AppLog.warn('ui', `复制失败：${(e as BusinessError).code}`, e);
      showToast(this.getUIContext(), '复制失败', AppConst.TOAST_DEFAULT_MS);
    }
  }
}
