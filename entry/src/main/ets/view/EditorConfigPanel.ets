/**
 * 编辑器设置面板（#17 拆分）：从 EditorPage.cfgPanel() / cfgKeyBadge() 迁出的按键属性面板与头部徽标。
 * 视觉为右侧浮动两栏面板（左侧遮罩保留画布位置感，遮罩/完成都会返回画布）；列内容与回调仍对齐安卓原版。
 *
 * 依据（Android 版行为对照与 EditorPage 原注释）：
 * - layout-land/drag_view_config.xml：左栏「功能名 + 徽标 + 功能项列表」，右栏「类型 + 说明 + 专属控件 + 保存」；
 * - DragViewConfigContainer.java:307-330 / i():337-349：被点按键飞入徽标位、保存后飞回；
 * - 各 DragViewConfig*Utman：右栏按 KeyBean.type 显示专属控件（方向盘/摇杆/视角/普通点击/连续点击/
 *   按下抬起点击/分身模式/按下点击/吃鸡视角/按键宏）。
 *
 * 刷新语义（官方《@Builder装饰器：自定义构建函数》一手文档）：
 * - 全局 @Builder 默认按值传参，状态变化不会刷新；按引用传递只在「只传一个参数且直接传对象字面量」时生效，
 *   两个及以上参数（或按值/按引用混传）都不刷新。因此这里只收一个对象字面量参数 EditorConfigPanelParams。
 * - 所有会随 @State/mapping 变化而变化的显示值，都由 EditorPage 在 build() 里现算后放进该字面量
 *   （计算过程会读取 renderTick 等依赖）；写操作与业务动作经 EditorConfigPanelHost 回调交回 EditorPage，
 *   本文件不持有状态、不改 mapping、不碰画布与写入流程。
 * - 徽标中心 (badgeCX/CY) 仍由 EditorPage 持有：徽标 onAreaChange 通过 host.onBadgeArea(n) 交回记录，
 *   供飞行动画落位使用。
 *
 * 颜色统一走 editor_* 令牌（支持浅色/深色与跟随系统）。
 */
import { XyOp } from '../protocol/XiaoyaoCodec';
import {
  CfgItem,
  SHOT_ASSIST_FREQ_MAX,
  SHOT_ASSIST_FREQ_MIN,
  SUPPORT_MAX,
  SUPPORT_MIN
} from '../editor/EditorConfigTable';
import { editorKeyImage, editorKeyName } from './EditorKeyNode';
import { SegBtn, DirKeyCell } from './EditorWidgets';

/** #95：右侧属性面板（靠右停靠）左侧固定内边距；左侧挖孔不在面板范围内，不再扣 insetLeft */
export const EDITOR_CONFIG_PANEL_LEFT_PAD: number = 12;

/** 面板徽标（方向盘/摇杆/视角）的图标类别；EditorPage 按当前选中控件判定后传入 */
export class EditorBadgeIcon {
  /** 方向盘（icon_shangxiazuoyou_gao） */
  static readonly DIRECTION: number = 0;
  /** 左摇杆（ls_mode_normal） */
  static readonly MOTION_LEFT: number = 1;
  /** 右摇杆（rs_mode_normal） */
  static readonly MOTION_RIGHT: number = 2;
  /** 视角（icon_shubiao） */
  static readonly MOUSE: number = 3;
}

/** 徽标图标：类别 → 资源（与画布控件外观一致，原 EditorPage.badgeIcon()） */
function badgeIconImage(kind: number): Resource {
  if (kind === EditorBadgeIcon.MOTION_LEFT) {
    return $r('app.media.ls_mode_normal');
  }
  if (kind === EditorBadgeIcon.MOTION_RIGHT) {
    return $r('app.media.rs_mode_normal');
  }
  if (kind === EditorBadgeIcon.MOUSE) {
    return $r('app.media.icon_shubiao');
  }
  return $r('app.media.icon_shangxiazuoyou_gao');
}

/** 属性卡片状态行：普通按键显示功能名，方向盘/摇杆/视角显示控件种类，避免「基本设置 · 已选中」这类歧义。 */
function panelSelectionSummary(params: EditorConfigPanelParams): string {
  if (params.hasCurrent) {
    return params.funcName + ' · 已选中';
  }
  if (params.isDirection) {
    return '方向盘 · 已选中';
  }
  if (params.isMotion) {
    return '摇杆 · 已选中';
  }
  if (params.isMouse) {
    return '视角 · 已选中';
  }
  return '未选中控件';
}

/**
 * 设置面板动作回调集合（由 EditorPage 在 aboutToAppear 中一次性绑定到自身方法）。
 * 只放「写状态/改模型/开捕获/关闭面板」的动作；只读显示值走 EditorConfigPanelParams 的字段。
 */
export class EditorConfigPanelHost {
  /** 点左栏功能项 = 把该键切换为对应 KeyBean.type（EditorPage.onCfgItem） */
  onCfgItem: (key: string) => void = (key: string): void => {
  };
  /** 徽标位置采集（onAreaChange）→ EditorPage 记录 badgeCX/badgeCY */
  onBadgeArea: (n: Area) => void = (n: Area): void => {
  };
  /** 底部「完成」：按键飞回画布、面板淡出、清捕获态（EditorPage.closeCfgPanel） */
  onCloseCfgPanel: () => void = (): void => {
  };
  /** 方向盘「疾跑切换开关」：开=引导进入「设置静步键」捕获；关=清 walkKey/walkOn（#117） */
  onWalkOnChange: (on: boolean) => void = (on: boolean): void => {
  };
  /** #117：方向盘「设置静步键」捕获入口（独立于开关，可在已设置后随时重新设置） */
  onWalkKeyCapture: () => void = (): void => {
  };
  /** 方向盘四向键捕获（槽位 0上 1左 2下 3右） */
  onDirCapture: (slot: number) => void = (slot: number): void => {
  };
  /** 摇杆「疾跑锁定开关」：打开只改界面态，关闭清 lock_run 与捕获态 */
  onLockToggle: (on: boolean) => void = (on: boolean): void => {
  };
  /** 摇杆「设置」：进入疾跑锁定键捕获 */
  onLockCapture: () => void = (): void => {
  };
  /** 视角「鼠标速度」滑杆：写 mouse.moveSpeed 并 touch；mode = SliderChangeMode（#181 合并拖动快照用） */
  onMoveSpeedChange: (v: number, mode: number) => void = (v: number, mode: number): void => {
  };
  /** 普通按键三态/两态（防失灵/鼠标保护）：写 upmouse 并 touch */
  onUpmouse: (v: number) => void = (v: number): void => {
  };
  /** 连续点击「速度设置」滑杆：写 freq 并 touch；mode = SliderChangeMode（#181 合并拖动快照用） */
  onFreqChange: (v: number, mode: number) => void = (v: number, mode: number): void => {
  };
  /** #199：辅助射击「配置 1~4」：切换当前编辑的力度档（0..3，纯界面态） */
  onSupportLevel: (level: number) => void = (level: number): void => {
  };
  /** #199：辅助射击「力度」滑杆：写 support1..4 并 touch；mode = SliderChangeMode（#181 合并拖动快照用） */
  onSupportChange: (v: number, mode: number) => void = (v: number, mode: number): void => {
  };
  /** 连续点击「设置按键」：切换开关键捕获态并更新状态栏提示 */
  onToggleRepeatCapture: () => void = (): void => {
  };
  /** 连续点击「恢复默认」：repeatSwitch 清回未设置、退出捕获并 touch */
  onResetRepeatSwitch: () => void = (): void => {
  };
  /** 分身模式数量 2/3：增加/移除分身点并 touch */
  onPointCount: (count: number) => void = (count: number): void => {
  };
  /** #147：方向微调步进器——按 vp 步长挪动当前选中控件/方向盘/摇杆/视角，并 touch */
  onNudge: (dx: number, dy: number) => void = (dx: number, dy: number): void => {
  };
}

/**
 * 面板只读显示值（按引用传递的单个参数对象字面量）。
 * 每个字段都对应 EditorPage 里一个 @State/mapping 来源，父页现算后传入；框架靠这些属性值的变化刷新 UI。
 */
export class EditorConfigPanelParams {
  /** 动作回调集合（EditorPage 一次性绑定，身份稳定） */
  host: EditorConfigPanelHost = new EditorConfigPanelHost();
  /** #83：四边安全区内缩（vp，已含最小 12vp），由 EditorPage 按 AvoidArea 传入 */
  insetLeft: number = 0;
  insetTop: number = 0;
  insetRight: number = 0;
  insetBottom: number = 0;

  // ---- 左栏：头部功能名 + 徽标 + 功能项列表 ----
  /** 当前功能名（cfgFuncName；原版 drag_config_state_func） */
  funcName: string = '';
  /** 左栏功能项列表（cfgItems；纯表在 editor/EditorConfigTable.ets） */
  items: Array<CfgItem> = [];
  /** 当前选中功能项的 key（左栏高亮） */
  selKey: string = '';

  // ---- 徽标（cfgKeyBadge）----
  /** 当前是否选中了普通按键（true = 按键外观徽标，false = 方向盘/摇杆/视角图标） */
  hasCurrent: boolean = false;
  /** 当前普通按键的 type（决定背景图） */
  currentType: number = 1;
  /** 当前普通按键的键码（决定键名） */
  badgeKeyRaw: number = 0;
  /** 徽标透明度：飞行未落位时隐藏，落位后露出（flyActive && !flyLanded → 0） */
  badgeOpacity: number = 1;
  /** 方向/摇杆/视角徽标图标类别（EditorBadgeIcon） */
  badgeIconKind: number = EditorBadgeIcon.DIRECTION;

  // ---- 右栏：说明（类型名与左栏功能名一致，直接复用 funcName） ----
  /** 说明文字（cfgDoc；原版 drag_config_stv_doc） */
  doc: string = '';
  /** #120：当前 type 未被左栏任何功能项映射（回读/导入的辅助射击/MOBA 等）；
   *  面板只读提示 + 点击任何项前先确认，避免误把它改成普通点击。 */
  unsupportedType: boolean = false;
  /** 当前普通按键在 5760×3240 虚拟画布的坐标摘要；无普通按键时为空 */
  positionText: string = '';

  // ---- 右栏分支：方向 / 摇杆 / 视角 / 普通按键 ----
  /** 选中方向盘 */
  isDirection: boolean = false;
  /** 选中摇杆 */
  isMotion: boolean = false;
  /** 选中视角 */
  isMouse: boolean = false;

  // ---- 方向盘（DragViewConfigDorNormalUtman）----
  /** 疾跑切换开关（#117：门控已改为 walkKey>0，这里显示值与之一致，不是裸 direction.walkOn） */
  walkOn: boolean = false;
  /** 静步触发键名（direction.walkKey） */
  walkKeyLabel: string = '';
  /** #117：正在捕获静步触发键（等待设备按键） */
  walkKeyCapturing: boolean = false;
  dirUpName: string = '';
  dirDownName: string = '';
  dirLeftName: string = '';
  dirRightName: string = '';
  /** 正在等待按键的方向槽位（0上 1左 2下 3右；-1 = 未捕获）；#61 用于格子高亮「等待按键…」 */
  dirCaptureSlot: number = -1;
  /** 方向盘四向键捕获提示（等待/冲突拒绝/替换成功）；#61 面板内显示，不依赖被隐藏的 status */
  dirHint: string = '';

  // ---- 摇杆（DragViewConfigMotionNormal）----
  /** 疾跑锁定开关显示态（lockUiOn || lock_run > 0） */
  lockOn: boolean = false;
  /** 锁定键名（selLockRun） */
  lockKeyLabel: string = '';
  /** 正在等待按键捕获锁定键 */
  lockCapture: boolean = false;

  // ---- 视角（DragViewConfigMouseFpsUtman）----
  /** 鼠标速度（mouse.moveSpeed；未设置兜底 32） */
  moveSpeed: number = 32;

  // ---- 普通按键专属控件 ----
  /** upmouse（防失灵三态 / 鼠标保护开关） */
  upmouse: number = 0;
  /** 连续点击速度显示值（freq < 1 兜底 5） */
  freqDisplay: number = 5;
  /** #199：辅助射击（type20）当前编辑的力度档 0..3（对应 support1..4） */
  supportLevel: number = 0;
  /** #199：辅助射击当前档力度 0..100 */
  supportValue: number = 0;
  /** #199：辅助射击 4 档力度快照（面板「当前 4 档」摘要用） */
  supportValues: Array<number> = [0, 0, 0, 0];
  /** 连续点击开关键正在捕获 */
  repeatCapture: boolean = false;
  /** 连续点击开关键显示文字（cfgRepeatSwitchText） */
  repeatSwitchLabel: string = '';
  /** 分身点数量（points.length，未设置按 2） */
  pointCount: number = 2;
  /** 该型号是否显示「鼠标保护」开关（deviceType != 4/8） */
  supportsMouseProtect: boolean = true;
  /** 专业模式：技术词（0x2100 等）只在专业模式显示，默认玩家语言 */
  developerMode: boolean = false;
  /** #147：是否有可微调的选中目标（普通按键 / 方向盘 / 摇杆 / 视角） */
  canNudge: boolean = false;
}

/**
 * 按键属性面板（右侧浮动两栏）+ 头部徽标。
 * 调用方只传一个对象字面量（按引用传递）以保证状态变化时面板 UI 刷新，不要拆成多个参数。
 */
@Builder
export function EditorConfigPanel(params: EditorConfigPanelParams) {
  // 右侧浮动设置面板 + 左侧遮罩：保留画布位置感，又不会让工具栏/游戏截图文字透进面板。
  Stack({ alignContent: Alignment.End }) {
    Column()
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.overlay_scrim'))
      .onClick(() => {
        params.host.onCloseCfgPanel();
      })

    Row() {
    // ---- 左栏（weight 1/4）：头部「功能名在左 + 徽标在右」+ 设置项列表 ----
    Column() {
      // 头部 80dp：功能名（weight=1）+ 40dp 徽标（被点的按键飞到这里；原版 item_container 在头部右侧）
      Row({ space: 10 }) {
        Text(params.funcName)
          .fontSize(14)
          .fontColor(Color.White)
          .layoutWeight(1)
          .maxLines(1)
          .textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        // 左栏头部右侧的徽标：普通按键显示其外观（飞行落位后露出），其它控件显示对应图标
        if (params.hasCurrent) {
          Stack({ alignContent: Alignment.Center }) {
            Image(editorKeyImage(params.currentType))
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .draggable(false)
            Text(editorKeyName(params.badgeKeyRaw))
              .fontSize(9)
              .fontColor(Color.White)
              .fontWeight(FontWeight.Bold)
              .maxLines(1)
          }
          .width(40)
          .height(40)
          .opacity(params.badgeOpacity)
          .onAreaChange((_o: Area, n: Area) => {
            // 记录徽标中心（vp，全局坐标）——飞行动画的落点（不再写死坐标）
            params.host.onBadgeArea(n);
          })
        } else {
          // 方向盘/摇杆/视角：徽标 = 该控件自己的图标（安卓面板左上角就是被移过来的控件本身）
          Stack({ alignContent: Alignment.Center }) {
            Circle()
              .width(40)
              .height(40)
              .fill($r('app.color.editor_fill_scrim'))
              .stroke(Color.White)
              .strokeWidth(1)
              .strokeDashArray([1, 2])
            Image(badgeIconImage(params.badgeIconKind))
              .width('78%')
              .height('78%')
              .objectFit(ImageFit.Contain)
              .draggable(false)
          }
          .width(40)
          .height(40)
          .onAreaChange((_o: Area, n: Area) => {
            params.host.onBadgeArea(n);
          })
        }
      }
      .width('100%')
      .height(80)
      .padding(4)
      .backgroundColor($r('app.color.editor_header_bg'))

      // 设置项列表（每行 40dp；对应原版 drag_config_item_view.xml：40dp、点击切换）
      List() {
        ForEach(params.items, (it: CfgItem) => {
          ListItem() {
            Row() {
              Text(it.label)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
              Blank()
              Text(it.value)
                .fontSize(13)
                .fontColor($r('app.color.editor_highlight'))
            }
            .width('100%')
            .height($r('app.float.touch_min'))
            .padding({ left: 12, right: 12 })
            .margin({ bottom: 5 })
            // 当前功能项高亮（原版 drag_config_item_view.xml 的 state_drawable：drag_config_item_foc）
            .backgroundColor(params.selKey === it.key ? $r('app.color.editor_item_selected_bg') : $r('app.color.editor_item_bg'))
            .borderRadius(8)
            .accessibilityText('功能项 ' + it.label + '，当前 ' + it.value)
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .accessibilitySelected(params.selKey === it.key)
            .onClick(() => {
              params.host.onCfgItem(it.key);
            })
          }
        }, (it: CfgItem) => it.key + it.value)
      }
      .width('100%')
      .layoutWeight(1)
      .padding(10)
      .scrollBar(BarState.Auto)
    }
    .width('25%')
    .height('100%')
    .backgroundColor($r('app.color.editor_bg'))

    // ---- 右栏：类型 + 说明 + 专属控件 + 右对齐「完成」 ----
    Column() {
      Text('按键属性')
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .padding({ left: 8, right: 8, top: 4 })
      Text(params.hasCurrent ? `${editorKeyName(params.badgeKeyRaw)} · ${params.funcName}` : params.funcName)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.editor_text_primary'))
        .width('100%')
        .padding({ left: 8, right: 8, top: 2, bottom: 2 })
      Text(panelSelectionSummary(params))
        .fontSize($r('app.float.font_caption'))
        .fontColor($r('app.color.brand_text'))
        .width('100%')
        .padding({ left: 8, right: 8, bottom: 2 })
      if (params.hasCurrent) {
        Row({ space: 12 }) {
          Column({ space: 1 }) {
            Text('按键值')
              .fontSize($r('app.float.font_micro'))
              .fontColor($r('app.color.editor_text_soft'))
            Text(params.badgeKeyRaw !== 0 ? editorKeyName(params.badgeKeyRaw) : '未绑定')
              .fontSize($r('app.float.font_caption'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.editor_text_primary'))
              .maxLines(1)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          if (params.positionText.length > 0) {
            Column({ space: 1 }) {
              Text('位置')
                .fontSize($r('app.float.font_micro'))
                .fontColor($r('app.color.editor_text_soft'))
              Text(params.positionText)
                .fontSize($r('app.float.font_caption'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.editor_text_primary'))
                .maxLines(1)
            }
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.editor_button_bg'))
        .borderRadius(8)
      }
      Text(params.doc)
        .fontSize(13)
        // #120：未映射类型的说明文字是只读提示（「该功能面板暂未开放，请勿改类型」），用高亮色
        // 而不是普通说明色，提醒用户这不是常规文案
        .fontColor(params.unsupportedType ? $r('app.color.editor_text_warning')
          : $r('app.color.editor_text_secondary'))
        .lineHeight(20)
        .width('100%')
        .padding({ left: 8, right: 8, bottom: 8 })
      // #147：像素微调步进器——拖拽图标易遮挡精确对位，补一个轻量方向键做 1vp 级别的微调。
      // 对当前选中目标生效（普通按键 / 方向盘 / 摇杆 / 视角），没有可微调目标时不渲染。
      // 四个方向键单排等宽排布，每个都保持 44vp 触控热区（仓库规范：触控最小 44vp），
      // 不采用十字/田字布局（那样上下两个格子高度会被压到 44vp 以下）。
      if (params.canNudge) {
        Row({ space: 6 }) {
          Text('微调：').fontSize(11).fontColor($r('app.color.editor_text_soft'))
          Blank()
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.arrow_left')).fontSize(16).fontColor([$r('app.color.editor_text_primary')])
          }
          .width($r('app.float.touch_sm')).height($r('app.float.touch_sm'))
          .backgroundColor($r('app.color.editor_button_bg')).borderRadius(8)
          .focusable(true).tabIndex(0)
          .accessibilityText('向左微调 1vp').accessibilityRole(AccessibilityRoleType.BUTTON)
          .onClick(() => { params.host.onNudge(-1, 0); })
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.arrow_up')).fontSize(16).fontColor([$r('app.color.editor_text_primary')])
          }
          .width($r('app.float.touch_sm')).height($r('app.float.touch_sm'))
          .backgroundColor($r('app.color.editor_button_bg')).borderRadius(8)
          .focusable(true).tabIndex(0)
          .accessibilityText('向上微调 1vp').accessibilityRole(AccessibilityRoleType.BUTTON)
          .onClick(() => { params.host.onNudge(0, -1); })
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.arrow_down')).fontSize(16).fontColor([$r('app.color.editor_text_primary')])
          }
          .width($r('app.float.touch_sm')).height($r('app.float.touch_sm'))
          .backgroundColor($r('app.color.editor_button_bg')).borderRadius(8)
          .focusable(true).tabIndex(0)
          .accessibilityText('向下微调 1vp').accessibilityRole(AccessibilityRoleType.BUTTON)
          .onClick(() => { params.host.onNudge(0, 1); })
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.arrow_right')).fontSize(16).fontColor([$r('app.color.editor_text_primary')])
          }
          .width($r('app.float.touch_sm')).height($r('app.float.touch_sm'))
          .backgroundColor($r('app.color.editor_button_bg')).borderRadius(8)
          .focusable(true).tabIndex(0)
          .accessibilityText('向右微调 1vp').accessibilityRole(AccessibilityRoleType.BUTTON)
          .onClick(() => { params.host.onNudge(1, 0); })
        }
        .width('100%')
        .padding({ left: 8, right: 8, bottom: 6 })
        // #192：把「1vp 步进」写出来（原先只有四个按钮的 accessibilityText 提到 1vp），
        // 并告诉用户拖动磁吸可在「保存 / 更多」关闭（拖不准时的另一条路）。
        Text('选中后可用四向微调按钮 1vp 步进；想完全按手指落点拖动，可在「保存 / 更多」里关闭拖动磁吸。')
          .fontSize(11)
          .fontColor($r('app.color.editor_text_soft'))
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 6 })
          .accessibilityText('提示：选中后可用四向微调按钮，每次 1vp 步进；拖动磁吸可在保存更多菜单里关闭')
      }
      // 专属控件 —— 逐项对照安卓逍遥模式各面板类（DragViewConfigKey*Utman），只实现源码里有的控件
      Scroll() {
        Column({ space: 8 }) {
        // ---- 方向盘（DragViewConfigDorNormalUtman + dragv_dor_config_view_utman.xml）----
        // 逍遥模式左栏只有「普通模式」一项（acj.j()：200）；
        // 右栏 = 说明「摇杆普通设置」+ 疾跑切换开关 + 自定义方向键（依次按下四个键）
        if (params.isDirection) {
          // 疾跑切换开关（drag_config_dor_run_fast_shift_toggle）；#117：门控改为 walkKey>0 后，
          // 开关显示值与是否已设静步键一致（而非裸 walkOn 字段），避免「关再开复活旧 walkKey」的假状态。
          Row({ space: 8 }) {
            Text('疾跑切换开关（Caps）：').fontSize(12).fontColor(Color.White)
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: params.walkOn })
              .selectedColor($r('app.color.editor_accent'))
              .accessibilityText('疾跑切换开关，' + (params.walkOn ? '已开启' : '已关闭'))
              .onChange((on: boolean) => {
                params.host.onWalkOnChange(on);
              })
          }
          .width('100%')
          // #117：静步键的唯一写入口——不再靠开关假状态，始终显示当前值 + 「设置/重新设置」按钮
          Row({ space: 8 }) {
            Text(
              params.walkOn ? (params.walkKeyLabel + ' 将作为静步触发键') : '尚未设置静步触发键（可选）'
            )
              .fontSize(11)
              .fontColor(params.walkOn ? $r('app.color.editor_highlight') : $r('app.color.editor_text_soft'))
              .layoutWeight(1)
            Button(params.walkKeyCapturing ? '取消' : (params.walkOn ? '重新设置' : '设置静步键'))
              .height($r('app.float.touch_min'))
              .fontSize(11)
              .backgroundColor($r('app.color.editor_accent'))
              .fontColor(Color.White)
              .accessibilityText('设置静步触发键')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .onClick(() => {
                params.host.onWalkKeyCapture();
              })
          }
          .width('100%')
          // 自定义方向键（drag_view_config_direction_key_setting_reminder）：
          // 安卓为十字表格（custom_keys_denoter）——「上」居中独占一行，下一行「左 / 下 / 右」，
          // 格内只显示键名（DorNormalUtman.java:336-343），方向靠格子位置表达
          Text('请依次按下四个键进行设置').fontSize(12).fontColor(Color.White).width('100%')
          if (params.dirHint.length > 0) {
            Text(params.dirHint)
              .fontSize(11)
              .fontColor($r('app.color.editor_highlight'))
              .width('100%')
              .maxLines(2)
              .accessibilityText('方向键设置提示：' + params.dirHint)
          }
          Row() {
            Blank()
            DirKeyCell({
              keyName: params.dirUpName,
              expecting: params.dirCaptureSlot === 0,
              onTap: (): void => {
                params.host.onDirCapture(0);
              }
            })
            Blank()
          }
          .width('100%')
          Divider().color($r('app.color.editor_divider_soft')).strokeWidth(1)
          Row() {
            DirKeyCell({
              keyName: params.dirLeftName,
              expecting: params.dirCaptureSlot === 1,
              onTap: (): void => {
                params.host.onDirCapture(1);
              }
            })
            DirKeyCell({
              keyName: params.dirDownName,
              expecting: params.dirCaptureSlot === 2,
              onTap: (): void => {
                params.host.onDirCapture(2);
              }
            })
            DirKeyCell({
              keyName: params.dirRightName,
              expecting: params.dirCaptureSlot === 3,
              onTap: (): void => {
                params.host.onDirCapture(3);
              }
            })
          }
          .width('100%')
        } else if (params.isMotion) {
          // ---- 摇杆（DragViewConfigMotionNormal）：逍遥模式下只有「疾跑锁定开关」与「锁定键」 ----
          // 开关是纯界面状态（安卓 onCheckedChanged 打开时只显示区域、不写数据，:97-105）；
          // 关闭时才写 lock_run=0（:101-104）。写键是第二步：点「设置」再按设备按键。
          Row({ space: 8 }) {
            Text('疾跑锁定开关：').fontSize(12).fontColor(Color.White)
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: params.lockOn })
              .selectedColor($r('app.color.editor_accent'))
              .accessibilityText('疾跑锁定开关，' + (params.lockOn ? '已开启' : '已关闭'))
              .onChange((on: boolean) => {
                params.host.onLockToggle(on);
              })
          }
          .width('100%')
          if (params.lockOn) {
            // drag_config_dor_lock「锁定键：」
            Text('锁定键：' + params.lockKeyLabel)
              .fontSize(12)
              .fontColor($r('app.color.editor_highlight'))
              .width('100%')
            // drag_config_dor_run_fast_tips「请点击按钮并按设备按键进行设置，当前：」
            Row({ space: 8 }) {
              Text(params.lockCapture ? '请按设备按键…' : '请点击按钮并按设备按键进行设置，当前：' +
                params.lockKeyLabel)
                .fontSize(11)
                .fontColor($r('app.color.editor_text_soft'))
                .layoutWeight(1)
              Button('设置')
                .height($r('app.float.touch_min'))
                .fontSize(11)
                .backgroundColor($r('app.color.editor_accent'))
                .fontColor(Color.White)
                .accessibilityText('设置疾跑锁定键')
                .onClick(() => {
                  params.host.onLockCapture();
                })
            }
            .width('100%')
          }
        } else if (params.isMouse) {
          // ---- 视角（DragViewConfigMouseFpsUtman + drag_config_setting_mouse_fps_view.xml）----
          // 逍遥模式只显示「鼠标速度：」滑杆（icon_speed_seekbar）：布局里写的是 1..10，
          // 但代码把范围改成 1..255、默认 5（DragViewConfigMouseFpsUtman.java:165
          // 的 getConfigBuilder().c(5).b(255).a(1)），写入 MouseBean.moveSpeed。
          // 同面板的「FPS 移动速度」「半径」「滚轮」等容器在 Utman 版里全部隐藏（:106-109）。
          Text('鼠标速度：').fontSize(12).fontColor(Color.White).width('100%')
          Row({ space: 8 }) {
            Text('慢').fontSize(11).fontColor($r('app.color.editor_text_soft'))
            Slider({ value: params.moveSpeed, min: 1, max: 255, step: 1, style: SliderStyle.OutSet })
              .layoutWeight(1)
              .selectedColor($r('app.color.editor_accent'))
              .trackColor($r('app.color.editor_divider'))
              .blockColor($r('app.color.editor_text_primary'))
              .accessibilityText('鼠标速度，当前 ' + params.moveSpeed)
              .onChange((v: number, mode: SliderChangeMode) => {
                params.host.onMoveSpeedChange(v, mode);
              })
            Text('快').fontSize(11).fontColor($r('app.color.editor_text_soft'))
          }
          .width('100%')
          Text(`${params.moveSpeed}`).fontSize(11).fontColor($r('app.color.editor_highlight')).width('100%')
          // drag_config_container_icon_speed_desc（:110 设为可见）
          Text('速度建议设置成【32】，如果鼠标速度过慢，建议调整鼠标自身DPI。32为鼠标原始速度，平滑度最好。超过32会在原始速度上增加倍速，影响平滑度。')
            .fontSize(10)
            .fontColor($r('app.color.editor_text_soft'))
            .width('100%')
        } else if (params.hasCurrent) {
          // ---- 普通点击（DragViewConfigKeyNormalUtman）----
          // 右栏为「防止【吃鸡类游戏】视觉失灵：」标题 + 关闭 / 开启 / 上/下车专用 三态
          // （drag_config_normal_avoid_eye_not_work*；K3 上 a.b() 为 false，所以这块是显示的）。
          // 不显示「压枪力度」滑杆：其容器 drag_config_fps_fire_balance_container 在 Utman 面板里
          // 从未被设为可见（DragViewConfigKeyNormalUtman.java:83 仅 findView，XML 默认 gone）。
          if (params.currentType === XyOp.TYPE_NORMAL) {
            Text('防止【吃鸡类游戏】视觉失灵：').fontSize(12).fontColor(Color.White).width('100%')
            Row({ space: 6 }) {
              SegBtn({ label: '关闭', on: params.upmouse === 0, onTap: (): void => {
                params.host.onUpmouse(0);
              }})
              SegBtn({ label: '开启', on: params.upmouse === 1, onTap: (): void => {
                params.host.onUpmouse(1);
              }})
              SegBtn({ label: '上/下车专用', on: params.upmouse === 2, onTap: (): void => {
                params.host.onUpmouse(2);
              }})
            }
            .width('100%')
            // iOS Localizable 的完整版建议（去掉 Android 原文里重复的「跳跃」并补全清单）；K3 上可见
            // #194：只在确实出现视角转不动 / 鼠标失灵时才开；建议文字放大到 font_caption（12fp）方便阅读。
            Text('只在出现视角转不动/鼠标失灵时开启：如果某个按键导致视角无法转动、鼠标失灵，再给该键启用防失灵。\n' +
              '防失灵设置建议：\n' +
              '禁止开启：开火、跳跃、卧倒、小眼睛、人物移动\n' +
              '需要开启：开门、拾取、开镜、驾驶、下车、武器1/2/3/4、自动/半自动、手雷、医疗道具')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.editor_text_soft'))
              .width('100%')
          }
          // ---- 连续点击（DragViewConfigKeyRepeatUtman + repeat_view_utman.xml）----
          else if (params.currentType === XyOp.TYPE_AUTO_CLICK) {
            Text('速度设置：').fontSize(12).fontColor(Color.White).width('100%')
            // drag_config_container_center_below_seekbar：范围 1..10，默认 5
            Row({ space: 8 }) {
              Text('慢').fontSize(11).fontColor($r('app.color.editor_text_soft'))
              Slider({ value: params.freqDisplay, min: 1, max: 10, step: 1,
                style: SliderStyle.OutSet })
                .layoutWeight(1)
                .selectedColor($r('app.color.editor_accent'))
                .trackColor($r('app.color.editor_divider'))
                .blockColor($r('app.color.editor_text_primary'))
                .accessibilityText('连续点击速度，当前 ' + params.freqDisplay)
                .onChange((v: number, mode: SliderChangeMode) => {
                  params.host.onFreqChange(v, mode);
                })
              Text('快').fontSize(11).fontColor($r('app.color.editor_text_soft'))
            }
            .width('100%')
            // 开关键（全局）：key_global_on_off + 设置按键 / 清除按键
            Row({ space: 8 }) {
              Text('开关键（全局）').fontSize(12).fontColor(Color.White)
              Blank()
              Text(params.repeatCapture ? '点击键鼠/手柄输入按键' : params.repeatSwitchLabel)
                .fontSize(12)
                .fontColor($r('app.color.editor_highlight'))
              Button('设置按键')
                .height($r('app.float.touch_min'))
                .fontSize(11)
                .backgroundColor($r('app.color.editor_accent'))
                .fontColor(Color.White)
                .accessibilityText('设置连续点击开关键')
                .onClick(() => {
                  // 原版 key_repeat_tips_input：「点击键鼠/手柄输入按键」，进入等待按键
                  params.host.onToggleRepeatCapture();
                })
              // 原版按钮运行时文案被改成「恢复默认」（RepeatUtman.java:78 setText keys_map_btn_reset）
              Button('恢复默认')
                .height($r('app.float.touch_min'))
                .fontSize(11)
                .backgroundColor($r('app.color.editor_divider'))
                .fontColor(Color.White)
                .accessibilityText('恢复连续点击开关键默认')
                .onClick(() => {
                  // 原版 sbtn_assist_clear（文案 keys_map_btn_reset「恢复默认」）：
                  // 把全局开关键清回未设置。写映射对象的 repeatSwitch，编码器读的正是这个字段。
                  params.host.onResetRepeatSwitch();
                })
            }
            .width('100%')
          }
          // ---- 按下抬起点击（DragViewConfigKeyDoubleClickUtman）----
          // 「关闭 / 开启」两个按钮（:114-118 加 close/open，onClick :204-207 写 upmouse 0/1），
          // 第三项「上/下车专用」在该面板被隐藏（:114 m.setVisibility(8)）。
          // 原版面板里的抬起延迟滑杆（downupDelay）不显示：该容器在 Utman 面板中从未被设为可见，
          // 逍遥模式编码器也不写该字段（复核确认，此前注释只说对了一半）。
          else if (params.currentType === XyOp.TYPE_DOUBLE_POINT) {
            // #147：简明图示说明——新建的蓝色「松」点已与母键（红色按下点）自动错开一段距离，
            // 画布上用细虚线标出两者的归属关系（选中本键时虚线高亮）；拖动蓝点可改松开位置，
            // 拖到工具栏删除区可摘掉松开点（恢复为普通点击）。
            Text('红色为按下点（本键），蓝色「松」为松开点：两点已自动错开，用虚线连接；' +
              '分别拖动可调整，拖蓝点到删除区可改回普通点击。')
              .fontSize(10)
              .fontColor($r('app.color.editor_text_soft'))
              .width('100%')
            // 该面板同样含防失灵区（DoubleClickUtman.java:108-111：a.b() 为假即显示，K3 可见），
            // 但「上/下车专用」被隐藏（:114）、说明文字被隐藏（:115）
            Text('防止【吃鸡类游戏】视觉失灵：').fontSize(12).fontColor(Color.White).width('100%')
            Row({ space: 8 }) {
              SegBtn({ label: '关闭', on: params.upmouse === 0, onTap: (): void => {
                params.host.onUpmouse(0);
              }})
              SegBtn({ label: '开启', on: params.upmouse === 1, onTap: (): void => {
                params.host.onUpmouse(1);
              }})
            }
            .width('100%')
          }
          // ---- 分身模式（DragViewConfigKeyDivideUtman + drag_config_setting_key_divide_utman.xml）----
          // 「分身设置：」+ 数量选择 2/3（key_divide_values）+「关闭 / 开启」
          // 数量变化：增加时用主键坐标生成分身点，减少时从前面移除（d(int)）
          else if (params.currentType === XyOp.TYPE_MUTIPOINT) {
            Text('分身设置：').fontSize(12).fontColor(Color.White).width('100%')
            Row({ space: 8 }) {
              SegBtn({ label: '2', on: params.pointCount === 2, onTap: (): void => {
                params.host.onPointCount(2);
              }})
              SegBtn({ label: '3', on: params.pointCount === 3, onTap: (): void => {
                params.host.onPointCount(3);
              }})
            }
            .width('100%')
            // #147：面板补齐标题——原来裸露开关，容易让玩家以为这组开关和上面的分身数量是一体的。
            // DivideUtman 同样有防失灵三态（与 TYPE_NORMAL/TYPE_DOUBLE_POINT 同款 a.b() 判断），
            // 之前漏写了标题说明，这里补齐与其它面板一致的措辞。
            Text('防止【吃鸡类游戏】视觉失灵：').fontSize(12).fontColor(Color.White).width('100%')
            Row({ space: 8 }) {
              SegBtn({ label: '关闭', on: params.upmouse === 0, onTap: (): void => {
                params.host.onUpmouse(0);
              }})
              SegBtn({ label: '开启', on: params.upmouse === 1, onTap: (): void => {
                params.host.onUpmouse(1);
              }})
            }
            .width('100%')
          }
          // ---- 按下点击（DragViewConfigKeyPressClick + normal_view.xml）----
          // 该面板唯一被显式设为可见的附加容器是 toggle_is_mouse_protect_container
          // （DragViewConfigKeyPressClick：this.n.setVisibility(0)，n = toggle_is_mouse_protect_container），
          // 开关写 KeyBean.upmouse（1=开 / 0=关，LocalMUtman:82 同款语义）。
          else if (params.currentType === XyOp.TYPE_CLICK) {
            // 原版该开关是**有条件可见**：PressClick:142-144
            //   `if (!acj.k() || !hjdevice.a.b()) this.n.setVisibility(0);`
            // 逍遥模式下 acj.k() 恒 true，故条件退化为 !a.b()；a.b() 为
            // 「deviceType 是 4 或 8」的设备（hjdevice/a.java:151-154）——这些型号原版不显示。
            if (params.supportsMouseProtect) {
              Row({ space: 8 }) {
                Text('鼠标保护').fontSize(12).fontColor(Color.White).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: params.upmouse === 1 })
                .selectedColor($r('app.color.editor_accent'))
                  .accessibilityText('鼠标保护，' + (params.upmouse === 1 ? '已开启' : '已关闭'))
                  .onChange((on: boolean) => {
                    params.host.onUpmouse(on ? 1 : 0);
                  })
              }
              .width('100%')
            }
          }
          // 吃鸡视角（type13）：安卓面板里可见的是「无边框 / 全屏」两个按钮，但它们的作用是
          // 把 KeyBean.r 置为 -2 / -3 并 setEndX(-101)，只影响**编辑器画布上控件的外观**
          // （本地渲染用）；type13 的编码分支（acd.java:174-179 / XiaoyaoCodec）只写
          // ALT+keycode+CTRL+x+y，不读 r、不读 endX。
          // 本仓视角控件尺寸不随 r 变化，设 -2/-3 无任何视觉效果，反而会被
          // EditCodec.validate 的「r 必须 ≥ 0」判为非法、直接堵死「保存到键盘」，
          // 故不实现这两个按钮（复核 D1/D2）。保留说明文字。
          else if (params.currentType === XyOp.TYPE_KEEP_MOUSE) {
            Text('适用于吃鸡类游戏小眼睛自由查看视角功能。')
              .fontSize(10)
              .fontColor($r('app.color.editor_text_soft'))
              .width('100%')
          }
          // ---- 辅助射击 / 压枪（DragViewConfigKeyShotAssistUtman，1.30.3.3326）----
          // 左栏「辅助射击」(22) → setType(20)；4 个 tab = 配置 1..4 → attribute.support1..4；
          // 「力度」滑杆 min 0 max 100；「连点速度」freq 1..10（与连续点击共用 onFreqChange 回调）。
          // 新版 KeyBean 已无 per-key switchKey（XiaoyaoCodec #101 不再写该尾），不做「临时关闭压枪键」捕获。
          else if (params.currentType === XyOp.TYPE_FIREKEY_SUPPORT && !params.unsupportedType) {
            Text('辅助射击（压枪）')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(Color.White)
              .width('100%')
            Text('按住这个键时，按下面选中的这一档力度自动压枪。4 档可在游戏里用 Win / Ctrl + 1~4 随时切换；数值越大压枪越强。')
              .fontSize(11)
              .fontColor($r('app.color.editor_text_soft'))
              .width('100%')
            Text('配置 1~4：').fontSize(12).fontColor(Color.White).width('100%')
            Row({ space: 6 }) {
              SegBtn({ label: '配置 1', on: params.supportLevel === 0, onTap: (): void => {
                params.host.onSupportLevel(0);
              }})
              SegBtn({ label: '配置 2', on: params.supportLevel === 1, onTap: (): void => {
                params.host.onSupportLevel(1);
              }})
              SegBtn({ label: '配置 3', on: params.supportLevel === 2, onTap: (): void => {
                params.host.onSupportLevel(2);
              }})
              SegBtn({ label: '配置 4', on: params.supportLevel === 3, onTap: (): void => {
                params.host.onSupportLevel(3);
              }})
            }
            .width('100%')
            Row({ space: 8 }) {
              Text('力度').fontSize(11).fontColor($r('app.color.editor_text_soft'))
              Slider({ value: params.supportValue, min: SUPPORT_MIN, max: SUPPORT_MAX, step: 1,
                style: SliderStyle.OutSet })
                .layoutWeight(1)
                .selectedColor($r('app.color.editor_accent'))
                .trackColor($r('app.color.editor_divider'))
                .blockColor($r('app.color.editor_text_primary'))
                .accessibilityText(`辅助射击配置 ${params.supportLevel + 1} 的力度，当前 ${params.supportValue}`)
                .onChange((v: number, mode: SliderChangeMode) => {
                  params.host.onSupportChange(v, mode);
                })
              Text('大').fontSize(11).fontColor($r('app.color.editor_text_soft'))
            }
            .width('100%')
            Text(`配置 ${params.supportLevel + 1} 当前力度：${params.supportValue}（0–100，越大压枪越强）`)
              .fontSize(11)
              .fontColor($r('app.color.editor_highlight'))
              .width('100%')
              .accessibilityText(`辅助射击配置 ${params.supportLevel + 1} 当前力度 ${params.supportValue}，满分 100`)
            Text(`当前 4 档：${params.supportValues[0]} / ${params.supportValues[1]} / ` +
              `${params.supportValues[2]} / ${params.supportValues[3]}`)
              .fontSize(10)
              .fontColor($r('app.color.editor_text_tertiary'))
              .width('100%')
            Text('连点速度：').fontSize(12).fontColor(Color.White).width('100%')
            Row({ space: 8 }) {
              Text('慢').fontSize(11).fontColor($r('app.color.editor_text_soft'))
              Slider({ value: params.freqDisplay, min: SHOT_ASSIST_FREQ_MIN, max: SHOT_ASSIST_FREQ_MAX, step: 1,
                style: SliderStyle.OutSet })
                .layoutWeight(1)
                .selectedColor($r('app.color.editor_accent'))
                .trackColor($r('app.color.editor_divider'))
                .blockColor($r('app.color.editor_text_primary'))
                .accessibilityText('辅助射击连点速度，当前 ' + params.freqDisplay)
                .onChange((v: number, mode: SliderChangeMode) => {
                  params.host.onFreqChange(v, mode);
                })
              Text('快').fontSize(11).fontColor($r('app.color.editor_text_soft'))
            }
            .width('100%')
            Text(`当前连点速度：${params.freqDisplay}（1~10）`)
              .fontSize(11)
              .fontColor($r('app.color.editor_highlight'))
              .width('100%')
            Text('改完点「完成」，再点工具栏「保存 / 更多 → 保存到键盘」写入键盘才生效。')
              .fontSize(10)
              .fontColor($r('app.color.editor_text_soft'))
              .width('100%')
          }
          // 按键宏（type23）：#82 起可在工具栏「按键宏」宏面板里编辑动作、重新绑定/解绑；
          // 保存到外设时映射写入成功后逐个写 0x2100（回读的槽位索引也能原样写回）
          else if (params.currentType === XyOp.TYPE_MACRO_UTMAN) {
            Text(params.developerMode
              ? '按键宏：点工具栏「按键宏」打开宏面板，编辑点击/滑动动作并绑定/解绑按键；保存到键盘时随映射写入 0x2100。'
              : '按键宏：点工具栏「按键宏」打开宏面板，编辑点击/滑动动作并绑定/解绑按键；保存到键盘时一起写入。')
              .fontSize(10)
              .fontColor($r('app.color.editor_text_soft'))
              .width('100%')
          }
          // #199：辅助射击入口已补齐——鼠标键在左栏可把类型改成「辅助射击」并在右侧调 4 档力度。
          if (params.currentType !== XyOp.TYPE_FIREKEY_SUPPORT) {
            Text('压枪（辅助射击）：点开火键（鼠标键）→ 左栏「辅助射击」→「配置 1~4」调力度 → 保存到键盘；' +
              '游戏内 Win / Ctrl + 1~4 切换 4 档。')
              .fontSize(10)
              .fontColor($r('app.color.editor_text_tertiary'))
              .width('100%')
          }
        }
        }
        .width('100%')
        .padding({ left: 8, right: 8 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)

      // 底部按钮：只把本面板的修改应用回画布，不写键盘；写键盘在工具栏「保存 / 更多」。
      Row() {
        // 点击后按键飞回画布原位、面板淡出（原版 i():337-349）；设备写入走全局保存入口。
        Button('完成')
          .width(100)
          .height($r('app.float.touch_min'))
          .fontSize($r('app.float.font_body'))
          .fontWeight(FontWeight.Medium)
          .backgroundColor($r('app.color.editor_accent'))
          .fontColor(Color.White)
          .borderRadius($r('app.float.radius_button'))
          .accessibilityText('完成按键设置并返回画布；尚未写入键盘')
          .onClick(() => {
            params.host.onCloseCfgPanel();
          })
      }
      .width('100%')
      // 底部按钮右对齐（原版 drag_config_back 的 layout_alignParentRight="true"）
      .justifyContent(FlexAlign.End)
      .padding(5)
    }
    .width('75%')
    .height('100%')
    .backgroundColor($r('app.color.editor_surface'))
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    }
    .width('76%')
    .constraintSize({ maxWidth: 860 })
    .height('100%')
    .backgroundColor($r('app.color.editor_surface'))
    .borderRadius({ topLeft: 20, bottomLeft: 20, topRight: 0, bottomRight: 0 })
    .clip(true)
    .padding({
      // #95：面板靠右停靠（width 76%、Alignment.End），左侧 24% 不在面板内，
      // 不应再扣 insetLeft（左挖孔）的宽度；左侧固定用常量，仅右/顶/底避让。
      left: EDITOR_CONFIG_PANEL_LEFT_PAD,
      top: params.insetTop + 5,
      right: params.insetRight + 5,
      bottom: params.insetBottom + 5
    })
    .onClick(() => {
    })
  }
  .width('100%')
  .height('100%')
  // 面板淡入 / 淡出（原版 alpha 0↔1，300ms，DragViewConfigContainer.java:326、:343）
  .transition(TransitionEffect.OPACITY.animation({ duration: 300 }))
}
