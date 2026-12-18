/**
 * 编辑器「使用帮助 / 快捷键速查」浮层（#86，不新建路由）。
 *
 * 玩家不看源码也要知道的 4 件核心事实：
 * 1) K3 侧边物理开关拨「安卓端」（勿拨苹果端）；
 * 2) 配置写入 K3 后直接切到桌面打开游戏，无需悬浮窗、无需保持 App 前台；
 * 3) 游戏内快捷键：Win+Alt+1/2 切两套键位；Win/Ctrl+1~4 切 4 档压枪；开关键/终止键按配置；
 * 4) 排查流：检查物理开关 → 按键测试页按一下确认硬件反应 → 一键恢复/重新写入。
 *
 * 纯展示（全局 @Builder，无本地状态）：安全区内缩 + 关闭回调都由页面传入。
 */

export class EditorHelpOverlayParams {
  /** 页面算好的四边安全内缩（vp，已含最小 12vp） */
  insetLeft: number = 0;
  insetTop: number = 0;
  insetRight: number = 0;
  insetBottom: number = 0;
  onClose: () => void = (): void => {
  };
}

@Builder
export function EditorHelpOverlay(p: EditorHelpOverlayParams) {
  Column() {
    Column({ space: 8 }) {
      Row() {
        Text('使用帮助 · K3 快捷键速查')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.editor_text_primary'))
          .layoutWeight(1)
        Text('关闭')
          .fontSize(12)
          .fontColor($r('app.color.text_on_brand'))
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .constraintSize({ minHeight: $r('app.float.touch_min') })
          .backgroundColor($r('app.color.editor_close_bg'))
          .borderRadius(8)
          .accessibilityText('关闭使用帮助')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .onClick(() => {
            p.onClose();
          })
      }
      .width('100%')

      Scroll() {
        Column({ space: 6 }) {
          Text('① 物理开关')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.editor_text_strong'))
            .width('100%')
          Text('请把 K3 侧边开关拨到「安卓端」（不要拨到苹果端）。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')

          Text('② 保存后怎么玩 · USB 幽眼')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.editor_text_strong'))
            .width('100%')
          Text('点「保存 / 更多 → 保存到键盘」把配置写入 K3 后，直接切到桌面打开游戏即可开玩。' +
            '不需要悬浮窗，也不需要让这个 App 保持在前台。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')
          Text('USB 幽眼（D4 / K5 / K6）：用数据线直连，首次会弹系统 USB 授权（请允许）；' +
            'USB 无回读（无 ACK），发送成功只代表已发送，请到游戏里验证。写入成功会自动保存本地副本，' +
            '回首页点「微调当前键位」可接着改。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')

          Text('③ 游戏内快捷键')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.editor_text_strong'))
            .width('100%')
          Text('· Win + Alt + 1 / 2：切换「配置 1（常用 / 自动）」和「配置 2（备用 / 手动）」两套键位。\n' +
            '· Win / Ctrl + 1 / 2 / 3 / 4：切换 4 档压枪力度（力度可在设备页调节；辅助射击按键配置暂未开放）。\n' +
            '· 开关键 / 终止键：按你在键位配置里设置的键生效（没设置就不生效）。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')

          Text('④ 按键没反应？按顺序排查')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.editor_text_strong'))
            .width('100%')
          Text('1. 检查 K3 物理开关是否拨在安卓端；\n' +
            '2. 到「按键测试」页按一下，确认键盘硬件有反应；\n' +
            '3. 回到编辑器用「保存 / 更多 → 恢复默认 / 恢复自动存档」恢复，' +
            '或重新点「保存 / 更多 → 保存到键盘」写一遍。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')

          Text('编辑器小贴士')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.editor_text_strong'))
            .width('100%')
          Text('· 拖动按键时，顶部设备徽标会变成「删除」热区，把按键拖上去松手即可删除。\n' +
            '· 点顶部工具栏的图片按钮导入游戏截图，再对着截图拖按键圆圈；用旁边的眼睛按钮和透明度滑杆看清底层。\n' +
            '· 摇杆 / 视角除了用键鼠物理触发，也可以在「添加按键」菜单里手动添加（备用入口）。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')

          Text('排障名词：配置 1 就是原来的 A 空间（自动存档），配置 2 就是 M 空间（手动存档）。' +
            '两套共用同一个键盘写入通道，写入时只选配置，不会改到另一套。')
            .fontSize(11)
            .fontColor($r('app.color.editor_text_tertiary'))
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ right: 6 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)

      Row() {
        Blank()
        Button('知道了')
          .width(120)
          .height($r('app.float.touch_min'))
          .fontSize(13)
          .backgroundColor($r('app.color.editor_accent'))
          .fontColor(Color.White)
          .accessibilityText('关闭使用帮助')
          .onClick(() => {
            p.onClose();
          })
      }
      .width('100%')
    }
    .width('78%')
    .height('88%')
    .constraintSize({ maxWidth: 760 })
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.editor_surface'))
  }
  .width('100%')
  .height('100%')
  .justifyContent(FlexAlign.Center)
  .alignItems(HorizontalAlign.Center)
  .padding({
    left: p.insetLeft + 12,
    right: p.insetRight + 12,
    top: p.insetTop + 12,
    bottom: p.insetBottom + 12
  })
  .backgroundColor($r('app.color.overlay_scrim'))
  // Default：自身 + 子节点（关闭/知道了按钮）都响应，并阻塞下层画布/工具栏；
  // 不能用 Block —— Block 会把子节点的点击也一起挡住（见 SDK HitTestMode 注释）
  .hitTestBehavior(HitTestMode.Default)
  .onClick(() => {
    // 吸收空白处点击：避免穿透到画布/工具栏（帮助是模态浮层）
  })
}
