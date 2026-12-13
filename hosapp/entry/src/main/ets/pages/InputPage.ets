/**
 * 输入测试页：键盘按键可视化 + 鼠标按键/位移 + 摇杆/触摸板数值 + 事件流。
 * 用途：无映射注入能力时，仍能证明外设链路正常，并为真机校准提供原始数据。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HjSession, ConnSnapshot, HjListener, InputRow } from '../ble/HjSession';
import { HjConnectType } from '../common/HjConst';
import { AppLog } from '../common/AppLog';
import { HjEventKind, HjInputEvent } from '../protocol/HjProtocol';
import { HjKeyCode, K } from '../protocol/HjKeyEvent';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, KeyCap, StatusChip, EmptyTip } from '../view/Widgets';

/** 键位定义 */
class KeyDef {
  label: string = '';
  code: number = 0;
  wide: boolean = false;

  constructor(label: string, code: number, wide: boolean) {
    this.label = label;
    this.code = code;
    this.wide = wide;
  }
}

class KeyRow {
  keys: Array<KeyDef> = [];
}

/**
 * 数值小块（鼠标/滚轮/摇杆/触摸板）。
 * 必须是 @Component + @Prop：@Builder 的参数按值传递，数值变化后不会刷新（同 SegBtn 的坑）。
 */
@Component
struct AxisItem {
  @Prop label: string = '';
  @Prop value: string = '';

  build() {
    Column({ space: 3 }) {
      Text(this.label)
        .fontSize(10)
        .fontColor($r('app.color.text_tertiary'))
      Text(this.value)
        .fontSize(15)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    .padding(10)
    .backgroundColor($r('app.color.bg_card_alt'))
    .borderRadius($r('app.float.radius_chip'))
  }
}

@Component
export struct InputPage {
  @State tier: number = ScreenTier.COMPACT;
  @State snap: ConnSnapshot = new ConnSnapshot();
  @State pressed: Array<number> = [];
  @State mouseText: string = '无';
  @State wheelText: string = '0';
  @State joyText: string = '0, 0';
  @State padText: string = '-';
  @State rows: Array<InputRow> = [];
  @State rawVisible: boolean = false;
  @State eventCount: number = 0;

  private session: HjSession = HjSession.get();
  private listener: HjListener = new HjListener();
  private pending: Array<InputRow> = [];
  private flushTimer: number = -1;
  private pressedCodes: Set<number> = new Set<number>();
  private static readonly LAYOUT: Array<KeyRow> = InputPage.buildLayout();

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.rows = this.session.recentInputs().slice(-200).reverse();
    this.eventCount = this.session.recentInputs().length;
    // 设备测试也要切配置模式（HjDevTestActivity.onStart：f.a().a(f.a().f(), 1)）——
    // 否则键盘停在 HID 模式，按键直接给系统，本页收不到（用户实测踩坑）
    if (this.session.snapshot().connected) {
      this.session.setConnectType(HjConnectType.CONFIG);
      AppLog.info('xy', '进入设备测试：设备切换为配置模式(connectType=1)');
    }
    this.listener.onState = (s: ConnSnapshot): void => {
      this.snap = s;
    };
    this.listener.onEvent = (ev: HjInputEvent): void => {
      this.onInputEvent(ev);
    };
    this.listener.onInput = (row: InputRow): void => {
      this.pending.push(row);
      this.eventCount++;
      if (this.flushTimer === -1) {
        this.flushTimer = setTimeout(() => {
          this.flush();
        }, 120);
      }
    };
    this.session.addListener(this.listener);
    this.snap = this.session.snapshot();
  }

  aboutToDisappear(): void {
    this.session.removeListener(this.listener);
    if (this.flushTimer !== -1) {
      clearTimeout(this.flushTimer);
      this.flushTimer = -1;
    }
    // 退出测试：设备恢复 HID（HjDevTestActivity.onStop：f.a().a(f.a().f(), 0)）
    if (this.session.snapshot().connected) {
      this.session.setConnectType(HjConnectType.HID);
      AppLog.info('xy', '退出设备测试：设备恢复 HID(connectType=0)');
    }
  }

  private flush(): void {
    this.flushTimer = -1;
    if (this.pending.length === 0) {
      return;
    }
    const merged: Array<InputRow> = this.pending.slice().reverse().concat(this.rows);
    this.rows = merged.length > 200 ? merged.slice(0, 200) : merged;
    this.pending = [];
  }

  /** 处理输入事件（用于按键高亮与数值展示） */
  private onInputEvent(ev: HjInputEvent): void {
    if (ev.kind === HjEventKind.KEY) {
      if (ev.action === 1) {
        this.pressedCodes.add(ev.code);
        if (ev.code === K.KEY_M_LEFT || ev.code === K.KEY_M_RIGHT || ev.code === K.KEY_M_MIDDLE) {
          this.mouseText = this.mouseSummary();
        }
      } else {
        this.pressedCodes.delete(ev.code);
      }
      this.pressed = Array.from(this.pressedCodes);
    } else if (ev.kind === HjEventKind.MOUSE_MOVE) {
      this.mouseText = `dx=${ev.x} dy=${ev.y}`;
    } else if (ev.kind === HjEventKind.MOUSE_WHEEL) {
      this.wheelText = `${ev.wheel}`;
    } else if (ev.kind === HjEventKind.JOYSTICK) {
      this.joyText = `${ev.x}, ${ev.y}`;
    } else if (ev.kind === HjEventKind.PAD_ABS) {
      this.padText = `${ev.x.toFixed(2)}, ${ev.y.toFixed(2)}`;
    }
  }

  private mouseSummary(): string {
    const list: Array<string> = [];
    if (this.pressedCodes.has(K.KEY_M_LEFT)) {
      list.push('左');
    }
    if (this.pressedCodes.has(K.KEY_M_RIGHT)) {
      list.push('右');
    }
    if (this.pressedCodes.has(K.KEY_M_MIDDLE)) {
      list.push('中');
    }
    return list.length === 0 ? '无' : list.join('+');
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: BreakpointUtil.gutter(this.tier) }) {
          this.statusBar()
          this.keyboardCard()
          this.axisCard()
          this.eventCard()
        }
        .width('100%')
        .constraintSize({ maxWidth: BreakpointUtil.contentMaxWidth(this.tier) })
        .padding({
          left: BreakpointUtil.pagePadding(this.tier),
          right: BreakpointUtil.pagePadding(this.tier),
          top: 8,
          bottom: 24
        })
      }
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
    }
    .title($r('app.string.nav_input'))
    .backgroundColor($r('app.color.bg_page'))
    .onShown(() => {
      this.snap = this.session.snapshot();
    })
  }

  @Builder
  statusBar(): void {
    Row({ space: 8 }) {
      StatusChip({ text: this.snap.connected ? '已连接' : '未连接', kind: this.snap.connected ? 1 : 3 })
      Text(this.snap.connected ? '按一下键盘或动一下鼠标，下面会亮' : '请先回首页连上键盘')
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .layoutWeight(1)
      Text(`事件 ${this.eventCount}`)
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
    }
    .width('100%')
  }

  @Builder
  keyboardCard(): void {
    SectionCard({ title: '键盘', subtitle: `${this.pressed.length} 键按下` }) {
      Column({ space: 6 }) {
        ForEach(InputPage.LAYOUT, (row: KeyRow, ri: number) => {
          Flex({ wrap: FlexWrap.NoWrap, justifyContent: FlexAlign.Start }) {
            ForEach(row.keys, (k: KeyDef) => {
              Column() {
                KeyCap(k.label, this.pressed.indexOf(k.code) >= 0, k.wide)
              }
              .margin({ right: 4, bottom: 4 })
              // 键函数带按下状态：否则 @Builder 按值传参不刷新，按键按下不会亮
            }, (k: KeyDef) => `${ri}-${k.code}-${k.label}-${this.pressed.indexOf(k.code) >= 0}`)
          }
          .width('100%')
        }, (row: KeyRow, ri: number) => `row-${ri}`)

        Text('提示：按键不亮，说明键盘当前处于「普通蓝牙键盘」模式，收不到按键数据。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .margin({ top: 4 })
      }
      .width('100%')
    }
  }

  @Builder
  axisCard(): void {
    SectionCard({ title: '鼠标 / 摇杆 / 触摸板' }) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          AxisItem({ label: '鼠标按键', value: this.mouseText })
          AxisItem({ label: '滚轮', value: this.wheelText })
        }
        .width('100%')
        Row({ space: 8 }) {
          AxisItem({ label: '摇杆', value: this.joyText })
          AxisItem({ label: '触摸板', value: this.padText })
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  eventCard(): void {
    SectionCard({ title: '操作记录', subtitle: '最近 200 条' }) {
      Column({ space: 8 }) {
        Row({ space: 10 }) {
          Text(this.rawVisible ? '隐藏原始数据' : '显示原始数据')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .accessibilityText(this.rawVisible ? '隐藏原始数据' : '显示原始数据')
            .onClick(() => {
              this.rawVisible = !this.rawVisible;
            })
          Blank()
          Text('复制')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .accessibilityText('复制事件流到剪贴板')
            .onClick(() => {
              this.copyEvents();
            })
          Text('演示数据')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              const n: number = this.session.runDemo();
              this.toast(`已回放 ${n} 个演示帧（无需硬件）`);
            })
            .accessibilityText('回放演示数据')
          Text('清空')
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.rows = [];
              this.pending = [];
              this.eventCount = 0;
              this.session.clearInputs();
            })
        }
        .width('100%')

        if (this.rows.length === 0) {
          EmptyTip('还没有记录；连上键盘后按一下就会出现在这里')
        } else {
          List({ space: 2 }) {
            ForEach(this.visibleRows(), (row: InputRow) => {
              ListItem() {
                Row({ space: 8 }) {
                  Text(InputPage.timeText(row.ts))
                    .fontSize(10)
                    .fontColor($r('app.color.text_tertiary'))
                    .fontFamily('monospace')
                  Text(row.text)
                    .fontSize(11)
                    .fontColor(this.rowColor(row.kind))
                    .layoutWeight(1)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding({ top: 3, bottom: 3 })
              }
            }, (row: InputRow, idx: number) => `${idx}-${row.ts}-${row.text}`)
          }
          .height(260)
          .scrollBar(BarState.Auto)
        }
      }
      .width('100%')
    }
  }

  private visibleRows(): Array<InputRow> {
    if (this.rawVisible) {
      return this.rows;
    }
    const out: Array<InputRow> = [];
    for (let i = 0; i < this.rows.length; i++) {
      if (this.rows[i].kind === 1 || this.rows[i].kind === 3) {
        out.push(this.rows[i]);
      }
    }
    return out;
  }

  private rowColor(kind: number): ResourceColor {
    if (kind === 1) {
      return $r('app.color.text_primary');
    }
    if (kind === 3) {
      return $r('app.color.danger');
    }
    return $r('app.color.text_tertiary');
  }

  static timeText(ts: number): string {
    const d: Date = new Date(ts);
    const hh: string = d.getHours().toString().padStart(2, '0');
    const mm: string = d.getMinutes().toString().padStart(2, '0');
    const ss: string = d.getSeconds().toString().padStart(2, '0');
    const ms: string = d.getMilliseconds().toString().padStart(3, '0');
    return `${hh}:${mm}:${ss}.${ms}`;
  }

  private async copyEvents(): Promise<void> {
    const lines: Array<string> = [];
    lines.push('# HandJoy 输入测试日志');
    for (let i = this.rows.length - 1; i >= 0; i--) {
      lines.push(`${InputPage.timeText(this.rows[i].ts)} ${this.rows[i].text}`);
    }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, lines.join('\n'));
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast('已复制到剪贴板');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.toast(`复制失败：${err.code}`);
    }
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
    } catch (e) {
      // 忽略
    }
  }

  /** 构建键盘布局（内部键码） */
  private static buildLayout(): Array<KeyRow> {
    const rows: Array<KeyRow> = [];
    const r0: KeyRow = new KeyRow();
    r0.keys = [
      new KeyDef('Esc', K.KMC_ESC, false),
      new KeyDef('1', K.KMC_1, false), new KeyDef('2', K.KMC_2, false), new KeyDef('3', K.KMC_3, false),
      new KeyDef('4', K.KMC_4, false), new KeyDef('5', K.KMC_5, false), new KeyDef('6', K.KMC_6, false),
      new KeyDef('7', K.KMC_7, false), new KeyDef('8', K.KMC_8, false), new KeyDef('9', K.KMC_9, false),
      new KeyDef('0', K.KMC_0, false), new KeyDef('⌫', K.KMC_BACK, true)
    ];
    rows.push(r0);

    const r1: KeyRow = new KeyRow();
    r1.keys = [
      new KeyDef('Tab', K.KMC_TAB, true),
      new KeyDef('Q', K.KMC_Q, false), new KeyDef('W', K.KMC_W, false), new KeyDef('E', K.KMC_E, false),
      new KeyDef('R', K.KMC_R, false), new KeyDef('T', K.KMC_T, false), new KeyDef('Y', K.KMC_Y, false),
      new KeyDef('U', K.KMC_U, false), new KeyDef('I', K.KMC_I, false), new KeyDef('O', K.KMC_O, false),
      new KeyDef('P', K.KMC_P, false)
    ];
    rows.push(r1);

    const r2: KeyRow = new KeyRow();
    r2.keys = [
      new KeyDef('Caps', K.KMC_CAPS_LOCK, true),
      new KeyDef('A', K.KMC_A, false), new KeyDef('S', K.KMC_S, false), new KeyDef('D', K.KMC_D, false),
      new KeyDef('F', K.KMC_F, false), new KeyDef('G', K.KMC_G, false), new KeyDef('H', K.KMC_H, false),
      new KeyDef('J', K.KMC_J, false), new KeyDef('K', K.KMC_K, false), new KeyDef('L', K.KMC_L, false),
      new KeyDef('Enter', K.KMC_ENTER, true)
    ];
    rows.push(r2);

    const r3: KeyRow = new KeyRow();
    r3.keys = [
      new KeyDef('Shift', K.KMC_LIFT_SHIFT, true),
      new KeyDef('Z', K.KMC_Z, false), new KeyDef('X', K.KMC_X, false), new KeyDef('C', K.KMC_C, false),
      new KeyDef('V', K.KMC_V, false), new KeyDef('B', K.KMC_B, false), new KeyDef('N', K.KMC_N, false),
      new KeyDef('M', K.KMC_M, false), new KeyDef('↑', K.KMC_UP, false), new KeyDef('↓', K.KMC_DOWN, false)
    ];
    rows.push(r3);

    const r4: KeyRow = new KeyRow();
    r4.keys = [
      new KeyDef('Ctrl', K.KMC_LEFT_CTRL, true),
      new KeyDef('Win', K.KMC_LIFT_WIN, true),
      new KeyDef('Alt', K.KMC_LEFT_ALT, true),
      new KeyDef('Space', K.KMC_SPACE, true),
      new KeyDef('←', K.KMC_LEFT, false),
      new KeyDef('→', K.KMC_RIGHT, false),
      new KeyDef('鼠标左', K.KEY_M_LEFT, true),
      new KeyDef('鼠标右', K.KEY_M_RIGHT, true)
    ];
    rows.push(r4);
    return rows;
  }
}
