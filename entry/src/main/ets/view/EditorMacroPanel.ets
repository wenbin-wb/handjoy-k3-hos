/**
 * 编辑器「按键宏」整屏面板（#82）：宏库增删改 + 动作编排（101 点击 / 102 滑动）+ type23 绑定/解绑。
 *
 * 依据（一手）：
 * - Java `z1/acv.java:246-281`、`z1/aby.java`、`z1/abx.java`、`z1/adl.java:131-137`、`MacroKeyBean.java`；
 * - iOS `HJKeyMacroView.strings`（单次执行/循环执行、按键宏最多 5 个、终止键、普通外设不支持鼠标键绑定宏）、
 *   `MacroClickView.strings`（持续时间 / 与上一动作时间间隔）、
 *   `MacroSlideView.strings`（按下点停顿时间 / 中间移动时间 / 抬起点停顿时间 / 滑动时间）。
 *
 * 本组件只渲染 + 把动作经回调交回 EditorPage；所有写模型（macros / type23 绑定 / touch）都在页面侧。
 * `macros`/`bindings` 由页面每次 build 现算快照传入（@Prop），保证嵌套字段改动也能刷新。
 * 颜色统一走 editor_* 令牌。
 */
import { MACRO_RUN_LOOP, MACRO_RUN_SINGLE, MACRO_TYPE_CLICK, MACRO_TYPE_SLIDE, MacroAction, MacroDef } from '../protocol/MacroModel';
import { MacroCodec } from '../protocol/MacroCodec';
import { MacroBindingInfo } from '../protocol/MacroStore';
import { editorKeyName } from './EditorKeyNode';
import { SegBtn } from './EditorWidgets';
import { AppLog } from '../common/AppLog';

/** 面板回调集合（EditorPage 一次性绑定） */
export class EditorMacroPanelCallbacks {
  onClose: () => void = (): void => {};
  onSelectMacro: (macroId: number) => void = (macroId: number): void => {};
  onAddMacro: () => void = (): void => {};
  onDeleteMacro: (macroId: number) => void = (macroId: number): void => {};
  onRenameMacro: (macroId: number, name: string) => void = (macroId: number, name: string): void => {};
  onRunMode: (macroId: number, mode: number) => void = (macroId: number, mode: number): void => {};
  onAddAction: (macroId: number, type: number) => void = (macroId: number, type: number): void => {};
  onDeleteAction: (macroId: number, index: number) => void = (macroId: number, index: number): void => {};
  /** 动作数值字段（field: x/y/endX/endY/delayMs/durationMs/startDurationMs/endDurationMs/slideDurationMs） */
  onActionNum: (macroId: number, index: number, field: string, value: number) => void =
    (macroId: number, index: number, field: string, value: number): void => {};
  /** 进入「等物理按键」捕获，绑定到该宏 */
  onBindCapture: (macroId: number) => void = (macroId: number): void => {};
  onCancelCapture: () => void = (): void => {};
  /** 绑定到进入面板时选中的画布按键（pendingKey） */
  onBindPending: (macroId: number) => void = (macroId: number): void => {};
  onUnbind: (uid: string) => void = (uid: string): void => {};
}

/**
 * 必须是 @Component + @Prop：宏库/绑定/选中态由父页每次 build 现算快照传入，
 * @Builder 参数按值传递嵌套字段变化不会刷新（与 Widgets.ets 的 SegBtn 同因）；
 * lint 的 @performance/avoid-overusing-custom-component-check 提示在本场景需保留此组件。
 */
@Component
export struct EditorMacroPanel {
  /** 宏库快照（父页每次 build 传入深拷贝） */
  @Prop macros: Array<MacroDef> = [];
  /** 当前所有 type23 按键的绑定信息（父页现算） */
  @Prop bindings: Array<MacroBindingInfo> = [];
  /** 当前选中宏 id（0 = 未选） */
  @Prop selMacroId: number = 0;
  /** 正在捕获按键的宏 id（0 = 未捕获） */
  @Prop captureMacroId: number = 0;
  /** 父页提示信息（绑定结果/失败原因等） */
  @Prop notice: string = '';
  /** 由设置面板「按键宏」进入时的画布选中按键名（空 = 无） */
  @Prop pendingKeyLabel: string = '';
  /** 用于强制刷新的 tick（父页 touch 递增） */
  @Prop tick: number = 0;
  /**
   * #119：动作列表版本号（父页在新增/删除动作等结构性变化时递增）。
   * 动作卡片 key 必须纳入它——splice 删除中间动作后，仅凭 `${selMacroId}-${i}-${type}` 做 key，
   * ArkUI 的 ForEach 会在同 key 时保留旧节点（不重建、只复用），导致卡片显示被删动作的旧数值，
   * 而模型其实已经是下一个动作：继续编辑会写错模型（见 actionCard 的输入都是受控组件，靠 key 重建刷新）。
   */
  @Prop actionsRevision: number = 0;
  /** #83：四边安全区内缩（vp，已含最小 12vp），由 EditorPage 按 AvoidArea 传入 */
  @Prop insetLeft: number = 0;
  @Prop insetTop: number = 0;
  @Prop insetRight: number = 0;
  @Prop insetBottom: number = 0;
  /** 专业模式：技术词（0x2100 / acv / aby / 按下帧）只在专业模式显示 */
  @Prop developerMode: boolean = false;
  /** #96：按设备能力传入的宏上限（BLE 250B/5 槽/300B 缓冲，USB 500B/10 槽/500B 缓冲） */
  @Prop macroByteLimit: number = 250;
  @Prop macroBufferCap: number = 300;
  @Prop macroSlotLimit: number = 5;
  callbacks: EditorMacroPanelCallbacks = new EditorMacroPanelCallbacks();

  private selMacro(): MacroDef | null {
    const macros: Array<MacroDef> = this.macros; // 循环外取 @Prop，避免循环内状态读取（lint）
    const id: number = this.selMacroId;
    for (let i = 0; i < macros.length; i++) {
      if (macros[i].macroId === id) {
        return macros[i];
      }
    }
    return null;
  }

  /** 当前选中宏（空库/未选时返回空壳，避免非空断言；只在已有宏分支内读取） */
  private sel(): MacroDef {
    const m: MacroDef | null = this.selMacro();
    if (m !== null) {
      return m;
    }
    return new MacroDef();
  }

  private errsOf(m: MacroDef): Array<string> {
    return MacroCodec.validate(m, this.macroByteLimit, this.macroBufferCap);
  }

  private actionTypeName(t: number): string {
    if (t === MACRO_TYPE_CLICK) {
      return '点击';
    }
    if (t === MACRO_TYPE_SLIDE) {
      return '滑动';
    }
    return `未知(${t})`;
  }

  private badgeOf(m: MacroDef): string {
    if (m.actions.length === 0) {
      return '无动作·不下发';
    }
    return MacroCodec.validate(m, this.macroByteLimit, this.macroBufferCap).length === 0 ? '可下发' : '有错误';
  }

  /** #121A：引用某个宏的已绑定按键数（优先按 macroId 匹配；legacySlot 回读未带 macroId 时按名字兜底） */
  private boundKeyCountFor(m: MacroDef): number {
    const list: Array<MacroBindingInfo> = this.bindings;
    let n: number = 0;
    for (let i = 0; i < list.length; i++) {
      const b: MacroBindingInfo = list[i];
      if (b.macroId === m.macroId || (b.macroId <= 0 && m.name.length > 0 && b.macroName === m.name)) {
        n++;
      }
    }
    return n;
  }

  /** #121A：删除宏二次确认——一次误触会删整个宏并解绑所有引用它的按键，之前没有任何确认/撤销 */
  private confirmDeleteMacro(m: MacroDef): void {
    const boundCount: number = this.boundKeyCountFor(m);
    const macroLabel: string = m.name.length > 0 ? m.name : `宏#${m.macroId}`;
    try {
      this.getUIContext().showAlertDialog({
        title: '删除按键宏？',
        message: `将删除「${macroLabel}」（${m.actions.length} 个动作）` +
          (boundCount > 0 ? `，并把 ${boundCount} 个绑定它的按键解绑` : '') + '，删除后无法恢复。',
        autoCancel: true,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '删除',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.callbacks.onDeleteMacro(m.macroId);
          }
        }
      });
    } catch (e) {
      // 弹窗打开失败按「安全侧」处理：不删除，用户可以重试（与误触删除相比，少删好过多删）
      AppLog.warn('ui', '删除按键宏确认弹窗打开失败', e);
    }
  }

  /** 小标题 */
  @Builder
  sectionTitle(text: string): void {
    Text(text)
      .fontSize(12)
      .fontWeight(FontWeight.Bold)
      .fontColor($r('app.color.editor_text_strong'))
      .width('100%')
      .margin({ top: 6, bottom: 2 })
  }

  /** 数值输入行（受控：text 取当前模型值；非法/空输入不提交） */
  @Builder
  numRow(label: string, value: number, field: string, actionIndex: number, hint: string): void {
    Row({ space: 6 }) {
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.editor_text_soft'))
        .width(110)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      TextInput({ text: `${value}` })
        .type(InputType.Number)
        .height($r('app.float.touch_min'))
        .fontSize(12)
        .layoutWeight(1)
        // #179：默认系统蓝光标换编辑器主题色
        .caretColor($r('app.color.editor_accent'))
        .fontColor($r('app.color.editor_text_primary'))
        .backgroundColor($r('app.color.editor_input_bg'))
        .placeholderColor($r('app.color.editor_placeholder'))
        .accessibilityText(`${label}，当前 ${value}`)
        .onChange((v: string) => {
          const n: number = Number.parseInt(v, 10);
          if (!isNaN(n) && n >= 0) {
            this.callbacks.onActionNum(this.selMacroId, actionIndex, field, n);
          }
        })
      if (hint.length > 0) {
        Text(hint)
          .fontSize(10)
          .fontColor($r('app.color.editor_text_hint'))
          .width(96)
          .maxLines(2)
      }
    }
    .width('100%')
    .height($r('app.float.touch_min'))
  }

  /** 单个动作卡片 */
  @Builder
  actionCard(m: MacroDef, i: number): void {
    Column({ space: 2 }) {
      Row({ space: 6 }) {
        Text(`动作 ${i + 1} · ${this.actionTypeName(m.actions[i].type)}`)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.editor_text_primary'))
        Blank()
        Text('删除动作')
          .fontSize(11)
          .fontColor($r('app.color.editor_text_danger'))
          .padding({ left: 8, right: 8 })
          .constraintSize({ minHeight: $r('app.float.touch_min') })
          .accessibilityText(`删除动作 ${i + 1}`)
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .onClick(() => {
            this.callbacks.onDeleteAction(m.macroId, i);
          })
      }
      .width('100%')
      this.numRow('起点 X（设计坐标）', m.actions[i].x, 'x', i, '0..5760')
      this.numRow('起点 Y（设计坐标）', m.actions[i].y, 'y', i, '0..3240')
      this.numRow('与上一动作时间间隔(ms)', m.actions[i].delayMs, 'delayMs', i, '动作前延时')
      if (m.actions[i].type === MACRO_TYPE_CLICK) {
        this.numRow('持续时间(ms)', m.actions[i].durationMs, 'durationMs', i, '按住时长')
      } else if (m.actions[i].type === MACRO_TYPE_SLIDE) {
        this.numRow('终点 X（设计坐标）', m.actions[i].endX, 'endX', i, '0..5760')
        this.numRow('终点 Y（设计坐标）', m.actions[i].endY, 'endY', i, '0..3240')
        this.numRow('按下点停顿时间', m.actions[i].startDurationMs, 'startDurationMs', i, '按下→移动前')
        this.numRow('中间移动时间', m.actions[i].slideDurationMs, 'slideDurationMs', i, '滑动总时长')
        this.numRow('抬起点停顿时间', m.actions[i].endDurationMs, 'endDurationMs', i, '移动后→抬起')
      }
    }
    .width('100%')
    .padding(8)
    .backgroundColor($r('app.color.editor_item_bg'))
    .borderRadius(8)
    .border({ width: 1, color: $r('app.color.editor_divider') })
    .margin({ bottom: 6 })
  }

  build() {
    Column() {
      // ───── 头部 ─────
      Row({ space: 8 }) {
        Text('按键宏')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.editor_text_primary'))
        Text(this.developerMode
          ? '单次/循环执行 · 点击/滑动动作 · 绑定按键后随「保存到键盘」写 0x2100'
          : '单次/循环执行 · 点击/滑动动作 · 绑定按键后随「保存到键盘」一起写入')
          .fontSize(11)
          .fontColor($r('app.color.editor_text_hint'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('关闭')
          .fontSize(12)
          .fontColor($r('app.color.text_on_brand'))
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .constraintSize({ minHeight: $r('app.float.touch_min') })
          .backgroundColor($r('app.color.editor_close_bg'))
          .borderRadius(8)
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilityText('关闭按键宏面板')
          .onClick(() => {
            this.callbacks.onClose();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor($r('app.color.editor_header_bg'))

      if (this.notice.length > 0) {
        Text(this.notice)
          .fontSize(11)
          .fontColor($r('app.color.editor_text_warning'))
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
      }
      if (this.captureMacroId !== 0) {
        Text(this.developerMode
          ? '等待按键：请在键盘上按一下要绑定的按键（只认按下帧）；点右侧「取消捕获」可退出'
          : '等待按键：请在键盘上按一下要绑定的按键；点右侧「取消捕获」可退出')
          .fontSize(12)
          .fontColor($r('app.color.editor_highlight'))
          .width('100%')
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
      }

      Row() {
        // ───── 左栏：宏库 + 已绑定按键 ─────
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(`宏库 ${this.macros.length}`)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.editor_text_primary'))
            Blank()
            Text('＋ 新建宏')
              .fontSize(12)
              .fontColor($r('app.color.text_on_brand'))
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .backgroundColor($r('app.color.editor_accent'))
              .borderRadius(8)
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .accessibilityText('新建按键宏')
              .onClick(() => {
                this.callbacks.onAddMacro();
              })
          }
          .width('100%')

          Text(this.developerMode
            ? `按键宏最多支持 ${this.macroSlotLimit} 个（acv.java:262 / zn.java:21）；只有绑定到按键且动作数 > 0 的宏才会下发。`
            : `按键宏最多支持 ${this.macroSlotLimit} 个；只有绑定到按键且添加了动作的宏才会写入键盘。`)
            .fontSize(10)
            .fontColor($r('app.color.editor_text_hint'))
            .width('100%')

          List({ space: 4 }) {
            ForEach(this.macros, (m: MacroDef) => {
              ListItem() {
                Row({ space: 6 }) {
                  Column({ space: 1 }) {
                    Text(m.name.length > 0 ? m.name : '（未命名）')
                      .fontSize(12)
                      .fontColor($r('app.color.editor_text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${m.actions.length} 个动作 · ${this.badgeOf(m)}`)
                      .fontSize(10)
                      .fontColor(this.badgeOf(m) === '可下发' ? $r('app.color.editor_highlight')
                        : $r('app.color.editor_text_hint'))
                      .maxLines(1)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .backgroundColor(m.macroId === this.selMacroId
                  ? $r('app.color.editor_item_selected_bg') : $r('app.color.editor_item_bg'))
                .borderRadius(6)
                .accessibilityText(`按键宏 ${m.name}，${m.actions.length} 个动作`)
                .accessibilitySelected(m.macroId === this.selMacroId)
                .onClick(() => {
                  this.callbacks.onSelectMacro(m.macroId);
                })
              }
            }, (m: MacroDef) => `mac-${m.macroId}-${this.tick}`)
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Auto)

          this.sectionTitle(`已绑定按键 ${this.bindings.length}`)
          List({ space: 3 }) {
            ForEach(this.bindings, (b: MacroBindingInfo) => {
              ListItem() {
                Row({ space: 4 }) {
                  Column({ space: 1 }) {
                    Text(`${editorKeyName(b.keyRaw)} → ${b.macroId > 0
                      ? (b.macroName.length > 0 ? b.macroName : `宏#${b.macroId}`) : '未绑定宏'}`)
                      .fontSize(11)
                      .fontColor($r('app.color.editor_text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(b.legacySlot >= 0
                      ? `回读槽位 ${b.legacySlot}（设备回读无 macroId，可重新绑定）`
                      : (b.slot >= 0 ? `保存到槽位 ${b.slot}` : '不占槽：无动作/未绑定'))
                      .fontSize(9)
                      .fontColor($r('app.color.editor_text_hint'))
                      .maxLines(2)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Text('解绑')
                    .fontSize(11)
                    .fontColor($r('app.color.editor_text_danger'))
                    .padding({ left: 6, right: 6 })
                    .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 44 })
                    .textAlign(TextAlign.Center)
                    .accessibilityText(`解绑按键 ${editorKeyName(b.keyRaw)}`)
                    .accessibilityRole(AccessibilityRoleType.BUTTON)
                    .onClick(() => {
                      this.callbacks.onUnbind(b.uid);
                    })
                }
                .width('100%')
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .backgroundColor($r('app.color.editor_item_bg'))
                .borderRadius(6)
              }
            }, (b: MacroBindingInfo) => `bind-${b.uid}-${b.macroId}-${b.slot}-${b.legacySlot}-${this.tick}`)
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Auto)
        }
        .width('32%')
        .height('100%')
        .padding(8)

        // ───── 右栏：选中宏编辑 ─────
        Column() {
          Scroll() {
            Column({ space: 6 }) {
              if (this.selMacro() === null) {
                Text(this.macros.length === 0
                  ? '还没有按键宏：点左侧「＋ 新建宏」，再添加点击/滑动动作并绑定按键。'
                  : '请在左侧选择一个宏。')
                  .fontSize(13)
                  .fontColor($r('app.color.editor_text_soft'))
                  .padding(16)
              } else {
                // 名称 + 删除宏
                Row({ space: 8 }) {
                  Text('名称')
                    .fontSize(12)
                    .fontColor($r('app.color.editor_text_soft'))
                  TextInput({ text: this.sel().name, placeholder: '宏名称' })
                    .height($r('app.float.touch_min'))
                    .fontSize(13)
                    .layoutWeight(1)
                    // #179：默认系统蓝光标换编辑器主题色
                    .caretColor($r('app.color.editor_accent'))
                    .fontColor($r('app.color.editor_text_primary'))
                    .backgroundColor($r('app.color.editor_input_bg'))
                    .placeholderColor($r('app.color.editor_placeholder'))
                    .accessibilityText('按键宏名称')
                    .onChange((v: string) => {
                      const m: MacroDef | null = this.selMacro();
                      if (m !== null) {
                        this.callbacks.onRenameMacro(m.macroId, v);
                      }
                    })
                  Text('删除宏')
                    .fontSize(12)
                    .fontColor($r('app.color.editor_text_danger'))
                    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                    .constraintSize({ minHeight: $r('app.float.touch_min') })
                    .accessibilityText('删除当前按键宏')
                    .accessibilityRole(AccessibilityRoleType.BUTTON)
                    .onClick(() => {
                      const m: MacroDef | null = this.selMacro();
                      if (m !== null) {
                        this.confirmDeleteMacro(m);
                      }
                    })
                }
                .width('100%')

                // 执行方式（UI 元数据，不进 0x2100 字节）
                Row({ space: 6 }) {
                  Text('执行方式')
                    .fontSize(12)
                    .fontColor($r('app.color.editor_text_soft'))
                  SegBtn({
                    label: '单次执行',
                    on: this.sel().runMode !== MACRO_RUN_LOOP,
                    onTap: (): void => {
                      this.callbacks.onRunMode(this.selMacroId, MACRO_RUN_SINGLE);
                    }
                  })
                  SegBtn({
                    label: '循环执行',
                    on: this.sel().runMode === MACRO_RUN_LOOP,
                    onTap: (): void => {
                      this.callbacks.onRunMode(this.selMacroId, MACRO_RUN_LOOP);
                    }
                  })
                  Text(this.developerMode
                    ? '循环执行 → yx.java:45-51 追加第二遍 + [34][d]（0x22）；单次只写一遍'
                    : '单次执行只执行一遍；循环执行会反复执行这些动作')
                    .fontSize(10)
                    .fontColor($r('app.color.editor_text_hint'))
                    .layoutWeight(1)
                    .maxLines(2)
                }
                .width('100%')

                // 绑定按键
                Row({ space: 6 }) {
                  Text(this.captureMacroId === this.selMacroId ? '等待按键…' : '绑定按键')
                    .fontSize(12)
                    .fontColor($r('app.color.text_on_brand'))
                    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                    .constraintSize({ minHeight: $r('app.float.touch_min') })
                    .backgroundColor(this.captureMacroId === this.selMacroId
                      ? $r('app.color.editor_highlight') : $r('app.color.editor_accent'))
                    .borderRadius(8)
                    .accessibilityRole(AccessibilityRoleType.BUTTON)
                    .accessibilityText('绑定按键：按下后进入等待物理按键状态')
                    .onClick(() => {
                      if (this.captureMacroId === this.selMacroId) {
                        this.callbacks.onCancelCapture();
                      } else {
                        this.callbacks.onBindCapture(this.selMacroId);
                      }
                    })
                  if (this.pendingKeyLabel.length > 0) {
                    Text(`绑定到当前按键：${this.pendingKeyLabel}`)
                      .fontSize(12)
                      .fontColor($r('app.color.text_on_brand'))
                      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                      .constraintSize({ minHeight: $r('app.float.touch_min') })
                      .backgroundColor($r('app.color.editor_button_alt_bg'))
                      .borderRadius(8)
                      .accessibilityRole(AccessibilityRoleType.BUTTON)
                      .onClick(() => {
                        this.callbacks.onBindPending(this.selMacroId);
                      })
                  }
                  Text('普通外设不支持把鼠标键绑定为按键宏（iOS HJKeyMacroView）')
                    .fontSize(10)
                    .fontColor($r('app.color.editor_text_hint'))
                    .layoutWeight(1)
                    .maxLines(2)
                }
                .width('100%')

                // 校验错误（MacroCodec.validate）
                if (this.errsOf(this.sel()).length > 0) {
                  Column({ space: 1 }) {
                    ForEach(this.errsOf(this.sel()), (e: string) => {
                      Text('⚠ ' + e)
                        .fontSize(11)
                        .fontColor($r('app.color.editor_text_danger'))
                        .width('100%')
                    }, (e: string) => `err-${this.selMacroId}-${e}`)
                  }
                  .width('100%')
                  .padding(6)
                  .backgroundColor($r('app.color.editor_surface'))
                  .borderRadius(6)
                }

                // 动作列表
                Text(`动作（${this.sel().actions.length}）`)
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.editor_text_strong'))
                  .width('100%')
                ForEach(this.sel().actions, (a: MacroAction, i: number) => {
                  this.actionCard(this.sel(), i)
                }, (a: MacroAction, i: number) => `act-${this.selMacroId}-${this.actionsRevision}-${i}-${a.type}`)

                Row({ space: 8 }) {
                  Text('＋ 添加点击')
                    .fontSize(12)
                    .fontColor($r('app.color.text_on_brand'))
                    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                    .constraintSize({ minHeight: $r('app.float.touch_min') })
                    .backgroundColor($r('app.color.editor_accent'))
                    .borderRadius(8)
                    .accessibilityRole(AccessibilityRoleType.BUTTON)
                    .onClick(() => {
                      this.callbacks.onAddAction(this.selMacroId, MACRO_TYPE_CLICK);
                    })
                  Text('＋ 添加滑动')
                    .fontSize(12)
                    .fontColor($r('app.color.text_on_brand'))
                    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                    .constraintSize({ minHeight: $r('app.float.touch_min') })
                    .backgroundColor($r('app.color.editor_accent'))
                    .borderRadius(8)
                    .accessibilityRole(AccessibilityRoleType.BUTTON)
                    .onClick(() => {
                      this.callbacks.onAddAction(this.selMacroId, MACRO_TYPE_SLIDE);
                    })
                }
                .width('100%')

                // 说明文案（iOS 原文 + Android 依据）；技术依据只在专业模式展示
                Text(this.developerMode
                  ? '· 点击：持续时间=按下后多久抬起（MacroClickView「持续时间(毫秒)」；源码默认 15ms）。\n' +
                    '· 滑动分为按下、移动、抬起三个过程：按下点停顿时间→按下后移动前；中间移动时间→滑动总时长；' +
                    '抬起点停顿时间→移动结束后多久抬起（MacroSlideView 原文）。\n' +
                    '· 与上一动作时间间隔(毫秒)=动作前延时（MacroClickView/MacroSlideView「与上一动作时间间隔」）。\n' +
                    '· 时间写入按 15ms 一档量化：ms/15 向 0 截断（<15ms 写 0，≥3840ms 会回绕并被校验拦下）。\n' +
                    '· 坐标是 5760×3240 设计坐标（aby 原样用 getOriginStartX/Y，不按屏幕换算）。\n' +
                    `· 最多 ${this.macroSlotLimit} 个宏槽（acv.java:262 / zn.java:21）；同一宏被两个按键引用会占两个槽、按键指向最后一个槽（原版行为）。\n` +
                    '· iOS「终止键」：Android KeyBean.MacroAttribute.stopKeyCode 只有字段、全仓无读取/编码路径，' +
                    '本版不实现、不入字节。'
                  : '· 点击：按下后多久抬起（默认 15 毫秒）。\n' +
                    '· 滑动：按下 → 移动 → 抬起，可分别设置停顿与时长。\n' +
                    '· 与上一动作时间间隔：执行这个动作前先等待多久。\n' +
                    '· 时间按 15 毫秒一档；坐标用 5760×3240 设计坐标。\n' +
                    `· 最多 ${this.macroSlotLimit} 个按键宏；同一宏被两个按键引用会各占一个位置。`)
                  .fontSize(10)
                  .fontColor($r('app.color.editor_text_hint'))
                  .width('100%')
                  .padding({ top: 4, bottom: 10 })
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(10)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Auto)
          .align(Alignment.TopStart)
        }
        .width('68%')
        .height('100%')
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.editor_surface'))
    // #83：整屏宏面板按 AvoidArea 内缩（头部关闭按钮 / 右栏动作 / 底部说明不被挖孔或导航条遮挡）
    .padding({
      left: this.insetLeft,
      top: this.insetTop,
      right: this.insetRight,
      bottom: this.insetBottom
    })
  }
}
