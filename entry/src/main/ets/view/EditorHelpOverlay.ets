/**
 * 编辑器「使用帮助 / 快捷键速查」内容（#86 不新建路由；#147 迁移至系统原生半模态 .bindSheet()）。
 *
 * 玩家不看源码也要知道的 4 件核心事实：
 * 1) K3 侧边物理开关拨「安卓端」（勿拨苹果端）；
 * 2) 配置写入 K3 后直接切到桌面打开游戏，无需悬浮窗、无需保持 App 前台；
 * 3) 游戏内快捷键：Win+Alt+1/2 切两套键位；Win/Ctrl+1~4 切 4 档压枪；开关键/终止键按配置；
 * 4) 排查流：检查物理开关 → 按键测试页按一下确认硬件反应 → 一键恢复/重新写入；
 * 5) 四种点击方式怎么选，以及「防失灵」是什么、什么时候才需要开（#194）。
 *
 * #147：原实现是自建 Stack 蒙层 + 居中卡片；本版迁移到系统原生 `.bindSheet()`
 * （EditorPage.build() 把本 Builder 挂在半模态上，自带半模态圆角、跟手下拉关闭、
 * 避让底部导航条安全区，过场用系统弹簧曲线，比自建蒙层更贴合鸿蒙系统体验）。
 * 本文件只负责内容区域（标题行 + 可滚动正文 + 底部按钮），不再绘制蒙层/居中容器——
 * 半模态容器本身已提供背板、圆角、拖拽关闭手柄。
 * 纯展示（全局 @Builder，无本地状态）：安全区内缩 + 关闭回调都由页面传入。
 */

export class EditorHelpOverlayParams {
  /** #180：USB 幽眼模式 → 章节重排为「USB 连接/发送 → 游戏内用法 → 排查」，过滤 K3 专属章节 */
  usbMode: boolean = false;
  /** 页面算好的四边安全内缩（vp，已含最小 12vp）；#147 迁移后主要用 insetBottom（底部导航条） */
  insetLeft: number = 0;
  insetTop: number = 0;
  insetRight: number = 0;
  insetBottom: number = 0;
  onClose: () => void = (): void => {
  };
}

@Builder
export function EditorHelpOverlay(p: EditorHelpOverlayParams) {
  Column({ space: 8 }) {
    Row() {
      Text(p.usbMode ? '使用帮助 · USB 幽眼速查' : '使用帮助 · K3 快捷键速查')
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
        if (p.usbMode) {
          Text('① USB 幽眼：连接与发送')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.editor_text_strong'))
            .width('100%')
          Text('用数据线直连手机，首次会弹系统 USB 授权（请允许）。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')
          Text('点「保存 / 更多 → 发送到 USB 幽眼」发送当前键位。USB 无回读（无 ACK），发送成功只代表已发送，' +
            '请到游戏里验证。发送成功会自动在手机里保存一份本地副本，回首页点「微调当前键位」可接着改。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')

          Text('② 游戏内怎么用')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.editor_text_strong'))
            .width('100%')
          Text('键位发送成功后，直接切到游戏即可开玩，不需要悬浮窗，也不需要让这个 App 保持在前台。' +
            'USB 幽眼只有一份映射，没有配置 1 / 配置 2 两套可切换。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')

          Text('③ 按键没反应？按顺序排查')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.editor_text_strong'))
            .width('100%')
          Text('1. 确认数据线连接牢靠，且系统 USB 授权已允许；\n' +
            '2. 到「按键测试」页按一下，确认硬件有反应；\n' +
            '3. 回到编辑器，重新点「保存 / 更多 → 发送到 USB 幽眼」发送一遍。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')
        } else {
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
            '· Win / Ctrl + 1 / 2 / 3 / 4：切换 4 档压枪力度（先把开火键所在鼠标键改成「辅助射击」，见下面「压枪怎么开」）。\n' +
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
        }

        // #194：点击方式与防失灵说明放在 if/else 之后，K3 与 USB 两个分支都能看到。
        Text(p.usbMode ? '④ 点击方式怎么选' : '⑤ 点击方式怎么选')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.editor_text_strong'))
          .width('100%')
        Text('· 普通点击：按住物理键时，屏幕触点在点位「一直按着」，松手才抬起。' +
          '适合按住开火、开镜、探头、小眼睛等需要按住的操作。\n' +
          '· 按下点击：按一下就在点位自动完成一次点击（安卓原版是 20ms 后自动抬起），松手不再补发。' +
          '适合拾取、开门、切枪、换弹、用药、跳跃、单发点射。\n' +
          '· 按下抬起点击（原「一键两击」）：按一下在红色「按下点」（母键）和蓝色「松」点各点一下；' +
          '两点可分别拖动、用虚线连接。适合快速两击，或两个不同位置依次点。\n' +
          '· 连续点击：按住期间按设定频率（1~10 速度滑杆 + 开关键）反复自动点。适合当连点器用。\n' +
          '· 别混淆：分身模式 = 一键多点同时按；吃鸡视角 = 按住并移动鼠标转视角；按键宏 = 按预设序列回放。')
          .fontSize(12)
          .fontColor($r('app.color.editor_text_primary'))
          .width('100%')

        Text(p.usbMode ? '⑤ 压枪怎么开（辅助射击）' : '⑥ 压枪怎么开（辅助射击）')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.editor_text_strong'))
          .width('100%')
        if (p.usbMode) {
          Text('USB 幽眼（D4 / K5 / K6）的压枪不在编辑器里设：请在设备页「压枪（辅助射击）」里调 4 档力度。' +
            '下面这套「辅助射击」按键类型只用于蓝牙 K3 的逍遥映射。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')
        } else {
          Text('① 在画布上点一下开火键（鼠标键：左/中/右键、侧键 25~29 / 34~38 才有「辅助射击」选项）；\n' +
            '② 左栏点「辅助射击」（在「按下抬起点击」之后）——把该键改成辅助射击类型；\n' +
            '③ 右栏「配置 1~4」选一档，拖「力度」滑杆（0~100，数值越大压枪越强）；连点速度 1~10 可选；\n' +
            '④ 点「完成」→「保存 / 更多 → 保存到键盘」；\n' +
            '⑤ 游戏里按住开火键就会按该档力度压枪，Win / Ctrl + 1~4 切 4 档。')
            .fontSize(12)
            .fontColor($r('app.color.editor_text_primary'))
            .width('100%')
        }

        Text(p.usbMode ? '⑥ 防止吃鸡类游戏视觉失灵（防失灵）' : '⑦ 防止吃鸡类游戏视觉失灵（防失灵）')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.editor_text_strong'))
          .width('100%')
        Text('· 是什么：给某个按键开的兼容开关（写入 upmouse 防失灵标志），不是性能开关。' +
          '开启后，逍遥协议会把这个键的写点指令换成另一形态（键盘 128 → 144 / 160；鼠标键也会带上对应标记）；' +
          '安卓原版在松手时还会让鼠标触点多留约 100ms 再抬起，避免游戏里触点「粘住」导致视角转不动。\n' +
          '· 什么时候开：只在确实遇到「点击这个键后视角转不动 / 鼠标失灵」时才开，默认关闭。\n' +
          '· 官方建议不要开：开火、跳跃、卧倒、小眼睛、人物移动。\n' +
          '· 官方建议可以开：拾取、开门、开镜、驾驶、下车、武器 1/2/3/4、自动/半自动、手雷、医疗道具。\n' +
          '· 档位：普通点击有「关闭 / 开启 / 上/下车专用」三档，「上/下车专用」用于上、下车场景；' +
          '按下点击、按下抬起点击等面板只有「开 / 关」两档（按下点击面板里这个开关叫「鼠标保护」）。')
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
          '· 摇杆 / 视角除了用键鼠物理触发，也可以在「添加按键」菜单里手动添加（备用入口）。\n' +
          '· 找不到特殊键（比如 ～）？点一下画布空白处，或「添加 → 待设置键（?）」，画布上会出现一个「?」按键——' +
          '按一下你那个键，它就变成这个按键了；再把它拖到位置即可。')
          .fontSize(12)
          .fontColor($r('app.color.editor_text_primary'))
          .width('100%')

        if (!p.usbMode) {
          Text('排障名词：配置 1 就是原来的 A 空间（自动存档），配置 2 就是 M 空间（手动存档）。' +
            '两套共用同一个键盘写入通道，写入时只选配置，不会改到另一套。')
            .fontSize(11)
            .fontColor($r('app.color.editor_text_tertiary'))
            .width('100%')
        }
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
  .width('100%')
  .height('100%')
  .padding({ left: 16, right: 16, top: 8, bottom: p.insetBottom + 8 })
}
