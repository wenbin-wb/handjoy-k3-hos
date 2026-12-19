/**
 * 编辑器的两个整屏浮层（从 EditorPage 抽出的独立组件）。
 * - SaveDataPanel：「保存到本地」（原版 DragViewSaveContainer + dragv_setting_save.xml）
 * - LoadDataPanel：「切换数据」（原版 DragViewLoadContainer + dragv_setting_load.xml）
 *
 * 规范：浮层自己的输入/选中状态由组件本地 @State 持有（面板打开即新建、关闭即销毁）；
 *       已有存档/预置列表用 @Prop 接收父组件刷新；删除/保存/载入/返回等副作用通过回调交回
 *       EditorPage，避免 @Builder 按值传参不刷新的坑。颜色统一走 editor_* 令牌。
 */
import { EditedMappingMeta } from '../common/EditStore';

/**
 * 「保存到本地」浮层：
 * 左右两栏权重 3:2 —— 左栏 = 数据图标 + 文件名输入 + 已有数据列表（点选填入名字、可删）；
 * 右栏 = 「模式说明：」标题 + 描述输入 + 底部「保存 / 返回」。
 * 文件名留空时用自动编号的默认名（原版 hint「默认数据(1)」）。
 */
@Component
export struct SaveDataPanel {
  /** 已有本地存档（删除后由父组件刷新） */
  @Prop savedList: Array<EditedMappingMeta> = [];
  /** 打开时的描述初值（EditorPage.mapping.desc） */
  @Prop initialDesc: string = '';
  /** 文件名留空时的占位默认名（父组件按 savedList 计算） */
  @Prop defaultName: string = '';
  /** #93：当前来自的本地存档名（非空时预填文件名 → 直接保存即覆盖原存档） */
  @Prop initialName: string = '';
  /** #83：四边安全区内缩（vp，已含最小 12vp），由 EditorPage 按 AvoidArea 传入 */
  @Prop insetLeft: number = 0;
  @Prop insetTop: number = 0;
  @Prop insetRight: number = 0;
  @Prop insetBottom: number = 0;
  onClose: () => void = (): void => {};
  /** #123A：返回空串=保存成功；非空=错误原因（面板内 errorText 显示，面板全屏/浮层时 EditorPage 的
   * 状态行不可见，错误必须能在面板内看到，否则用户会以为按钮无效）。 */
  onSave: (name: string, desc: string) => string = (name: string, desc: string): string => '';
  onDelete: (name: string) => void = (name: string): void => {};
  onSelect: (name: string) => void = (name: string): void => {};

  /** 文件名（原 EditorPage.saveDialogName；打开时为空） */
  @State fileName: string = '';
  /** 描述（原 EditorPage.saveDialogDesc；初始取 initialDesc） */
  @State fileDesc: string = '';
  /** #123A：上一次「保存」失败的原因；非空时在面板内显示，改动输入后清空 */
  @State errorText: string = '';

  aboutToAppear(): void {
    this.fileDesc = this.initialDesc;
    this.fileName = this.initialName;
  }

  /** #173：输入的名字是否已存在「别的」本地存档（不含当前进入时的存档名） */
  private hasOtherSameName(): boolean {
    const n: string = this.fileName.trim();
    if (n.length === 0 || n === this.initialName) {
      return false;
    }
    for (let i = 0; i < this.savedList.length; i++) {
      if (this.savedList[i].name === n) {
        return true;
      }
    }
    return false;
  }

  build() {
    Row() {
      // ---- 左栏（weight 3）：文件名 + 已有数据列表 ----
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Image($r('app.media.toolbarking1'))
            .width(28)
            .height(28)
            .objectFit(ImageFit.Contain)
            .draggable(false)
          TextInput({ text: this.fileName, placeholder: this.defaultName })
            .layoutWeight(1)
            .height($r('app.float.touch_min'))
            .fontSize(13)
            // #179：与编辑器主题色一致（默认系统蓝光标换主题色）
            .caretColor($r('app.color.editor_accent'))
            .accessibilityText('存档文件名')
            .backgroundColor($r('app.color.editor_input_bg'))
            .fontColor(Color.White)
            .placeholderColor($r('app.color.editor_placeholder'))
            .onChange((v: string) => {
              this.fileName = v;
              this.errorText = '';
            })
        }
        .width('100%')

        if (this.initialName.length > 0) {
          Text(`已填入当前存档「${this.initialName}」；直接点「保存」将覆盖它`)
            .fontSize(10)
            .fontColor($r('app.color.editor_text_hint'))
            .width('100%')
        }
        if (this.hasOtherSameName()) {
          Text(`已存在同名存档「${this.fileName.trim()}」，点「保存」会先确认是否覆盖`)
            .fontSize(10)
            .fontColor($r('app.color.editor_text_danger'))
            .width('100%')
        }

        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(11)
            .fontColor($r('app.color.editor_text_danger'))
            .width('100%')
            .maxLines(2)
        }

        List({ space: 4 }) {
          ForEach(this.savedList, (meta: EditedMappingMeta) => {
            ListItem() {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(meta.title.length > 0 ? meta.title : meta.name)
                    .fontSize(13)
                    .fontColor(Color.White)
                  Text(`${meta.controls} 控件 · ${meta.name}` + (meta.desc.length > 0 ? ' · ' + meta.desc : ''))
                    .fontSize(10)
                    .fontColor($r('app.color.editor_text_hint'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Text('删除')
                  .fontSize(11)
                  .fontColor($r('app.color.editor_text_danger'))
                  .padding({ left: 8, right: 8 })
                  // #26：删除存档按钮至少 44vp 触控热区，降低误触
                  .constraintSize({ minWidth: $r('app.float.touch_min'), minHeight: $r('app.float.touch_min') })
                  .textAlign(TextAlign.Center)
                  .accessibilityText('删除存档 ' + meta.name)
                  .onClick(() => {
                    this.onDelete(meta.name);
                  })
              }
              .width('100%')
              .padding({ top: 6, bottom: 6, left: 8, right: 8 })
              .backgroundColor($r('app.color.editor_input_bg'))
              .borderRadius(6)
              .accessibilityText('选择存档 ' + meta.name)
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .onClick(() => {
                // 点列表项 = 把该名字填入文件名框（原版：选中后 setText(title)）
                this.fileName = meta.title.length > 0 ? meta.title : meta.name;
                this.fileDesc = meta.desc;
                this.onSelect(meta.name);
              })
            }
          }, (meta: EditedMappingMeta) => `sd-${meta.name}-${meta.updatedAt}`)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      }
      .width('60%')
      .height('100%')
      .padding(6)

      // ---- 右栏（weight 2）：模式说明 + 描述 + 保存/返回 ----
      Column({ space: 8 }) {
        Text('模式说明：')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .width('100%')
          .padding(8)
          .backgroundColor($r('app.color.editor_input_bg'))
        TextArea({ text: this.fileDesc, placeholder: '这里可输入自定义的数据描述' })
          .layoutWeight(1)
          .width('100%')
          .fontSize(12)
          // #179：与编辑器主题色一致（默认系统蓝光标换主题色）
          .caretColor($r('app.color.editor_accent'))
          .accessibilityText('存档描述')
          .backgroundColor($r('app.color.editor_input_bg'))
          .fontColor(Color.White)
          .placeholderColor($r('app.color.editor_placeholder'))
          .onChange((v: string) => {
            this.fileDesc = v;
          })
        Row({ space: 10 }) {
          Blank()
          Button('保存')
            .width(90)
            .height($r('app.float.touch_min'))
            .fontSize(13)
            .backgroundColor($r('app.color.editor_accent'))
            .fontColor(Color.White)
            .accessibilityText('保存到本地')
            .onClick(() => {
              this.errorText = this.onSave(this.fileName, this.fileDesc);
            })
          Button('返回')
            .width(90)
            .height($r('app.float.touch_min'))
            .fontSize(13)
            .backgroundColor($r('app.color.editor_divider'))
            .fontColor(Color.White)
            .accessibilityText('返回画布，不保存')
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')
      }
      .width('40%')
      .height('100%')
      .padding(6)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.editor_bg'))
    .padding({
      left: this.insetLeft + 5,
      top: this.insetTop + 5,
      right: this.insetRight + 5,
      bottom: this.insetBottom + 5
    })
  }
}

/**
 * 「切换数据」浮层（dragv_setting_load.xml）：文件列表 + 模式说明 + 底部「返回/载入」。
 * 列表内容 = 读取 A/M 空间 + 本地存档（原版的本地布局文件）+ 官方预置（鸿蒙的内置方案）。
 * 点行只选中，底部「载入」执行——与原版交互一致。
 */
@Component
export struct LoadDataPanel {
  @Prop savedList: Array<EditedMappingMeta> = [];
  @Prop presetNames: Array<string> = [];
  /** 当前编辑器的数据来源（'A空间' / 'M空间' / '预置:xxx' / 存档名），用于预选与「当前」标记 */
  @Prop loadedFrom: string = '';
  /** 当前设备是否能回读（BLE=true；USB D4=false → 隐藏「从键盘读取」两组） */
  @Prop canReadDevice: boolean = true;
  /** #83：四边安全区内缩（vp，已含最小 12vp），由 EditorPage 按 AvoidArea 传入 */
  @Prop insetLeft: number = 0;
  @Prop insetTop: number = 0;
  @Prop insetRight: number = 0;
  @Prop insetBottom: number = 0;
  onClose: () => void = (): void => {};
  onLoad: (kind: number, selName: string) => void = (kind: number, selName: string): void => {};

  /** 选中条目的类型（1=A 2=M 3=存档 4=预置）与名称（原 EditorPage 的 loadKind/loadSelName） */
  @State loadKind: number = 0;
  @State loadSelName: string = '';

  aboutToAppear(): void {
    this.preselectLoaded();
  }

  /**
   * 按当前数据来源预选列表项（原 EditorPage.preselectLoaded；打开浮层时调用）：
   * 避免像原版那样一进来没有任何焦点、用户不知道在改哪一份（原版是点列表项才产生焦点）。
   */
  private preselectLoaded(): void {
    this.loadKind = 0;
    this.loadSelName = '';
    if (this.loadedFrom === 'A空间') {
      this.loadKind = 1;
      return;
    }
    if (this.loadedFrom === 'M空间') {
      this.loadKind = 2;
      return;
    }
    if (this.loadedFrom.startsWith('预置:')) {
      this.loadKind = 4;
      this.loadSelName = this.loadedFrom.substring(3);
      return;
    }
    const list: Array<EditedMappingMeta> = this.savedList;
    const from: string = this.loadedFrom;
    // 循环里不碰 @State（lint：循环内频繁读写状态变量），先收集结果再赋值
    let found: boolean = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i].name === from) {
        found = true;
        break;
      }
    }
    if (found) {
      this.loadKind = 3;
      this.loadSelName = from;
    }
  }

  /** 预置的展示名：rawfile 里是 xxx.d 的文件名，去掉扩展名后若太短就补个说明 */
  private presetLabel(name: string): string {
    const base: string = name.endsWith('.d') ? name.substring(0, name.length - 2) : name;
    return base.length > 0 ? base : '未命名预置';
  }

  /** 选中项的描述（原版 config_file_desc：显示选中布局的 describe） */
  private loadDesc(): string {
    if (this.loadKind === 1) {
      return '把键盘「配置 1（常用 / 自动）」的键位读进编辑器（只读，不改键盘）。游戏内按 Win+Alt+1 切到这套。';
    }
    if (this.loadKind === 2) {
      // #80：M 空间读进编辑器后仍可编辑；保存目标由「保存到外设」的 A/M 入口决定
      return '把键盘「配置 2（备用 / 手动）」的键位读进编辑器（只读，不改键盘）。游戏内按 Win+Alt+2 切到这套；' +
        '之后保存时可选择写回配置 1 或配置 2。';
    }
    if (this.loadKind === 3) {
      const list: Array<EditedMappingMeta> = this.savedList;
      const sel: string = this.loadSelName;
      for (let i = 0; i < list.length; i++) {
        const m: EditedMappingMeta = list[i];
        if (m.name === sel) {
          const t: string = m.title.length > 0 ? m.title : m.name;
          const d: string = m.desc.length > 0 ? m.desc : '（无描述）';
          return `${t}：${m.controls} 个控件，${d}`;
        }
      }
      return '选一个本地存档来载入。';
    }
    if (this.loadKind === 4) {
      return `官方内置方案「${this.loadSelName}」，载入后可再编辑。`;
    }
    return '先在下面选一项，再点右下角「载入」。';
  }

  /** 某一行是否被选中（1/2 = A/M 空间按 kind 判定；3/4 = 按名字判定） */
  private isLoadSelected(kind: number, selName: string): boolean {
    if (this.loadKind !== kind) {
      return false;
    }
    return kind === 1 || kind === 2 || this.loadSelName === selName;
  }

  /**
   * 「切换数据」列表的一行（40dp，选中高亮；点行只选中不执行，底部「载入」执行）。
   * 注意：**不能把 selected 当参数传**——@Builder 的参数按值传递、状态变化不会让
   * Builder 重算（本仓已因此踩坑 5 次：StatusChip/InfoRow、SegBtn、InputPage.axisItem、
   * KeyCap ForEach 键、这里）。改为在 Builder 内直接读 this.loadKind / this.loadSelName
   * 生成依赖，才会随点击刷新。
   */
  @Builder
  loadRow(label: string, note: string, kind: number, selName: string = ''): void {
    Row({ space: 8 }) {
      Row()
        .width(3)
        .height(20)
        .backgroundColor(this.isLoadSelected(kind, selName) ? $r('app.color.editor_highlight') : $r('app.color.editor_transparent'))
        .borderRadius(2)
      Text(label)
        .fontSize(14)
        .fontWeight(this.isLoadSelected(kind, selName) ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(this.isLoadSelected(kind, selName) ? Color.White : $r('app.color.editor_text_row'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (note.length > 0) {
        Text(note)
          .fontSize(11)
          .fontColor(note.startsWith('当前') ? $r('app.color.editor_highlight') : $r('app.color.editor_text_tertiary'))
      }
      if (this.isLoadSelected(kind, selName)) {
        Text('✓')
          .fontSize(13)
          .fontColor($r('app.color.editor_highlight'))
      }
    }
    .width('100%')
    .height(44)
    .padding({ left: 8, right: 12 })
    .margin({ bottom: 5 })
    .backgroundColor(this.isLoadSelected(kind, selName) ? $r('app.color.editor_selected_bg') : $r('app.color.editor_surface'))
    .borderRadius(8)
    .accessibilityText('选择 ' + label + (note.length > 0 ? '，' + note : ''))
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilitySelected(this.isLoadSelected(kind, selName))
    .onClick(() => {
      this.loadKind = kind;
      this.loadSelName = selName;
    })
  }

  build() {
    Column() {
      // 原版 dragv_setting_load.xml 的结构：列表（config_file_list_view）+ 底部
      // 「模式说明：」标题 + 选中项描述（config_file_desc）+「返回 / 载入」按钮。
      // 列表主体是**布局文件**（原版 ParamsFileBean）；「从键盘读取」和「官方预置」是
      // 鸿蒙端的数据来源分组（原版这些入口在工具栏其它位置），分组呈现避免混淆。
      Text('模式说明：')
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .width('100%')
        .padding({ left: 8, right: 8, top: 8 })
      Text(this.loadDesc())
        .fontSize(11)
        .fontColor($r('app.color.editor_text_secondary'))
        .width('100%')
        .padding({ left: 8, right: 8, bottom: 6 })

      List() {
        // ---- 分组 1：从键盘读取（#86 用玩家语言：配置 1 / 配置 2，括号里保留 A/M 便于排障）----
        if (this.canReadDevice) {
          ListItem() {
            Text('键盘里的两套键位（游戏内按 Win+Alt+1 / 2 切换）')
              .fontSize(12).fontColor($r('app.color.editor_text_tertiary')).width('100%')
              .padding({ top: 6, bottom: 4, left: 8 })
          }
          ListItem() {
            this.loadRow('配置 1（常用 / 自动）',
              this.loadedFrom === 'A空间' ? '当前 · Win+Alt+1' : 'Win+Alt+1', 1)
          }
          ListItem() {
            this.loadRow('配置 2（备用 / 手动）',
              this.loadedFrom === 'M空间' ? '当前 · Win+Alt+2' : 'Win+Alt+2', 2)
          }
        } else {
          ListItem() {
            Text('当前设备不支持回读：USB 幽眼没有读取映射的命令，请从本地存档或预置载入。')
              .fontSize(11).fontColor($r('app.color.editor_text_tertiary')).width('100%')
              .padding({ top: 6, bottom: 4, left: 8, right: 8 })
          }
        }

        // ---- 分组 2：本地存档（原版列表主体）----
        ListItem() {
          Text(`本地存档（${this.savedList.length}）`).fontSize(12).fontColor($r('app.color.editor_text_tertiary')).width('100%')
            .padding({ top: 8, bottom: 4, left: 8 })
        }
        if (this.savedList.length === 0) {
          ListItem() {
            Text('还没有存档。用「保存 / 更多 → 保存到本地」可以先存一份。')
              .fontSize(11).fontColor($r('app.color.editor_text_disabled')).width('100%')
              .padding({ left: 8, top: 4, bottom: 4 })
          }
        }
        ForEach(this.savedList, (meta: EditedMappingMeta) => {
          ListItem() {
            this.loadRow(meta.title.length > 0 ? meta.title : meta.name,
              this.loadedFrom === meta.name ? '当前' : `${meta.controls} 控件`, 3, meta.name)
          }
        }, (meta: EditedMappingMeta) => `sa-${meta.name}-${meta.updatedAt}-${this.loadKind}-${this.loadSelName}`)

        // ---- 官方预设只读：这里不再提供直接载入官方预设的入口 ----
        // （从「首页 → 选择方案 → 游戏 → 复制并微调」进入，先复制成我的配置再编辑）
        ListItem() {
          Text('官方预设只读：请从「选择方案 → 选游戏 → 复制并微调」进入。')
            .fontSize(11).fontColor($r('app.color.editor_text_tertiary')).width('100%')
            .padding({ top: 8, bottom: 4, left: 8 })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .padding(10)
      .scrollBar(BarState.Auto)

      Row({ space: 10 }) {
        Button('返回')
          .width(100)
          .height($r('app.float.touch_min'))
          .fontSize(13)
          .backgroundColor($r('app.color.editor_divider'))
          .fontColor(Color.White)
          .accessibilityText('关闭切换数据浮层')
          .onClick(() => {
            this.onClose();
          })
        Button('载入')
          .width(100)
          .height($r('app.float.touch_min'))
          .fontSize(13)
          .backgroundColor(this.loadKind > 0 ? $r('app.color.editor_accent') : $r('app.color.editor_button_disabled_bg'))
          .fontColor(this.loadKind > 0 ? Color.White : $r('app.color.editor_text_disabled'))
          // 未选中时置灰并禁用：原版没选中时会静默 return（只打日志），
          // 用户点了没反应更困惑，这里显式禁用。
          .enabled(this.loadKind > 0)
          .accessibilityText('载入所选项')
          .onClick(() => {
            this.onLoad(this.loadKind, this.loadSelName);
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .padding(5)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.editor_bg'))
    .padding({
      left: this.insetLeft + 5,
      top: this.insetTop + 5,
      right: this.insetRight + 5,
      bottom: this.insetBottom + 5
    })
  }
}
