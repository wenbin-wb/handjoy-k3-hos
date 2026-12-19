/**
 * 跨页共用的自定义弹窗组件（@CustomDialog）。
 * 说明：@CustomDialog 保持不变，弹窗状态由调用方的 CustomDialogController 管理；
 *       从页面文件收归到 view/ 后经 export 导出，避免复制样板。
 */
import { SettingsStore } from '../common/SettingsStore';

/**
 * 压枪力度编辑弹窗（原版 dialog_gunconfig_setting.xml：数值文本 + seekbar 0..100，
 * 确定写入 4 组参数整包）。
 */
@CustomDialog
export struct RecoilEditDialog {
  controller?: CustomDialogController;
  /** 第几组（1 起） */
  slot: number = 1;
  /** 当前力度值 */
  @Prop value: number = 0;
  min: number = 0;
  max: number = 100;
  onSave: (slot: number, value: number) => void = (s: number, v: number): void => {
  };

  build() {
    Column({ space: 14 }) {
      Text(`第 ${this.slot} 组压枪力度`)
        .fontSize($r('app.float.font_section'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text(`${this.value}`)
        .fontSize($r('app.float.font_display'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.brand_text'))
      Slider({
        value: this.value,
        min: this.min,
        max: this.max,
        step: 1,
        style: SliderStyle.OutSet
      })
        .width('100%')
        .selectedColor($r('app.color.brand'))
        .trackColor($r('app.color.divider'))
        .blockColor($r('app.color.brand'))
        .onChange((v: number) => {
          this.value = Math.round(v);
        })
      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .borderRadius($r('app.float.radius_button'))
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            this.controller?.close();
          })
        Button('确定')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .borderRadius($r('app.float.radius_button'))
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .onClick(() => {
            this.onSave(this.slot, this.value);
            this.controller?.close();
          })
      }
      .width('100%')
    }
    .width('86%')
    .padding(24)
    .borderRadius($r('app.float.radius_card'))
    .backgroundColor($r('app.color.bg_card'))
  }
}

/**
 * 「设置游戏名称」弹窗：登记 gameId → 游戏名。
 * 对应安卓 A/M 配置名的来源（设备只存 gameId 第 5 字节，原版用本地游戏库反查，
 * 查不到显示 game_other「其他」，见 abt.java:180-198）。鸿蒙无游戏库，改为手动登记。
 */
@CustomDialog
export struct GameNameDialog {
  controller?: CustomDialogController;
  gameId: number = 0;
  @Prop name: string = '';
  /** 输入校验失败的原因（#72；空串 = 无错误）。允许 `:` `|`，仅拦超长/控制字符 */
  @State errorText: string = '';
  onSave: (gameId: number, name: string) => void = (id: number, n: string): void => {
  };

  build() {
    Column({ space: 14 }) {
      Text(`游戏编号显示名（编号 ${this.gameId}）`)
        .fontSize($r('app.float.font_section'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      TextInput({ text: this.name, placeholder: '例如：和平精英' })
        .width('100%')
        .height($r('app.float.touch_min'))
        .fontSize($r('app.float.font_body'))
        .backgroundColor($r('app.color.bg_card_alt'))
        .borderRadius($r('app.float.radius_button'))
        .accessibilityText('游戏显示名称')
        .onChange((v: string) => {
          this.name = v;
          this.errorText = '';
        })
      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.danger'))
          .width('100%')
      }
      Text('留空并保存 = 清除名称（读取时显示「其他」）')
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .lineHeight(18)
      Text('这里只改硬件游戏编号的显示名，不会把配置归到某个游戏；' +
        '「我的配置」的所属游戏请在「选择方案 → 我的配置 → 更改所属游戏」里设置。')
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .lineHeight(18)
      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .borderRadius($r('app.float.radius_button'))
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            this.controller?.close();
          })
        Button('保存')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .borderRadius($r('app.float.radius_button'))
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .onClick(() => {
            const trimmed: string = this.name.trim();
            const err: string = SettingsStore.validateGameName(trimmed);
            if (err.length > 0) {
              this.errorText = err;
              return; // 校验失败不关闭弹窗，用户可继续改
            }
            this.errorText = '';
            this.onSave(this.gameId, trimmed);
            this.controller?.close();
          })
      }
      .width('100%')
    }
    .width('86%')
    .padding(24)
    .borderRadius($r('app.float.radius_card'))
    .backgroundColor($r('app.color.bg_card'))
  }
}

/**
 * 「我的配置」重命名 / 复制为新配置 共用的文本输入弹窗（#146）：
 * 两种用途只是标题与 onSave 语义不同（覆盖式改名 vs 另存一份），输入校验与布局完全一致，
 * 收归一个组件避免在 PresetPage 里复制样板（仓库规范：公共控件沉淀到 view/）。
 * 校验交给调用方（`EditStore.nameError` / 是否与现有存档重名），这里只负责展示 errorText。
 */
@CustomDialog
export struct RenameMappingDialog {
  controller?: CustomDialogController;
  /** 弹窗标题，如「重命名配置」「复制为新配置」 */
  title: string = '';
  /** 输入框下方的说明文案（可为空） */
  hint: string = '';
  @Prop name: string = '';
  /** 外部（调用方）校验失败的原因；为空表示合法。每次改动输入会被清空，由调用方在 onSave 里重新校验 */
  @State errorText: string = '';
  /** 确定按钮文案，默认「保存」 */
  confirmLabel: string = '保存';
  onSave: (name: string) => void = (): void => {
  };
  /** 外部校验钩子：返回非空字符串即错误原因，不关闭弹窗 */
  validate: (name: string) => string = (): string => '';

  build() {
    Column({ space: 14 }) {
      Text(this.title)
        .fontSize($r('app.float.font_section'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      TextInput({ text: this.name, placeholder: '输入配置名称' })
        .width('100%')
        .height($r('app.float.touch_min'))
        .fontSize($r('app.float.font_body'))
        .backgroundColor($r('app.color.bg_card_alt'))
        .borderRadius($r('app.float.radius_button'))
        .accessibilityText('配置名称')
        .onChange((v: string) => {
          this.name = v;
          this.errorText = '';
        })
      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.danger'))
          .width('100%')
      }
      if (this.hint.length > 0) {
        Text(this.hint)
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(18)
      }
      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .borderRadius($r('app.float.radius_button'))
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            this.controller?.close();
          })
        Button(this.confirmLabel)
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .borderRadius($r('app.float.radius_button'))
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .onClick(() => {
            const trimmed: string = this.name.trim();
            const err: string = this.validate(trimmed);
            if (err.length > 0) {
              this.errorText = err;
              return;
            }
            this.errorText = '';
            this.onSave(trimmed);
            this.controller?.close();
          })
      }
      .width('100%')
    }
    .width('86%')
    .padding(24)
    .borderRadius($r('app.float.radius_card'))
    .backgroundColor($r('app.color.bg_card'))
  }
}

/**
 * 「保存到键盘成功」引导弹窗（#4 / #16）：
 * 对应安卓 DragViewContainer.java:624-640 的 SimpleDialogFragment（标题 + 原版说明 + 关闭 + checkbox「不再提醒」），
 * 并补充两处鸿蒙侧引导：
 * - 「确认系统蓝牙已配对键盘 HID」提示（脱离本应用时键盘走系统 HID）；
 * - 「去按键测试」入口（RouteName.INPUT，返回后由 EditorPage.onShown 恢复配置模式）。
 * 勾选「不再提醒」立即写 key_show_save_guide=false（原版 onChecked 语义，与关窗方式无关）。
 */
@CustomDialog
export struct SaveGuideDialog {
  controller?: CustomDialogController;
  onGoTest: () => void = (): void => {
  };
  @State noMore: boolean = false;

  build() {
    Column({ space: 12 }) {
      Text('保存到键盘成功')
        .fontSize($r('app.float.font_metric'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text('映射配置已成功保存到键盘中，下次使用键盘玩该游戏时，可以脱离本 App 使用' +
        '（打开外设电源，等待系统蓝牙自动连接，桌面启动游戏）。')
        .fontSize($r('app.float.font_body'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
        .lineHeight(22)
      Text('使用前请确认系统蓝牙已配对键盘 HID：在系统「设置 → 蓝牙」的已配对设备里确认键盘已配对；' +
        '若未配对，请先在系统蓝牙中完成配对，否则无法脱离本应用直接键鼠操作手机。')
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.text_primary'))
        .width('100%')
        .lineHeight(20)
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('app.color.warning_soft'))
        .borderRadius($r('app.float.radius_card_sm'))
      Row({ space: 8 }) {
        Toggle({ type: ToggleType.Checkbox, isOn: this.noMore })
          .selectedColor($r('app.color.brand'))
          .accessibilityText('不再提醒：保存成功后不再弹出此引导')
          .onChange((on: boolean) => {
            this.noMore = on;
            SettingsStore.setShowSaveGuide(!on);
          })
        Text('不再提醒')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')

      Row({ space: 12 }) {
        Button('关闭')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .borderRadius($r('app.float.radius_button'))
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            this.controller?.close();
          })
        Button('去按键测试')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .borderRadius($r('app.float.radius_button'))
          .backgroundColor($r('app.color.brand'))
          .fontColor($r('app.color.text_on_brand'))
          .onClick(() => {
            this.controller?.close();
            this.onGoTest();
          })
      }
      .width('100%')
    }
    .width('88%')
    .padding(24)
    .borderRadius($r('app.float.radius_card'))
    .backgroundColor($r('app.color.bg_card'))
  }
}
