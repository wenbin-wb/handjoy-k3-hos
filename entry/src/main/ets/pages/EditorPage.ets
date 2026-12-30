/**
 * 映射编辑器（画布拖拽 + 属性面板 + 保存/加载 + 写入外设）。
 *
 * 数据层：protocol/EditModel + EditCodec（编辑器模型 ↔ 设备模型）、common/EditStore（本地保存）
 * 写入：EditCodec.toXy → XiaoyaoCodec.encode → HjSession.writeDeviceConfig（写前自动备份 + 空间检查 + 写后回读比对）
 */
import { display, window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { resourceManager } from '@kit.LocalizationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { ConnSnapshot } from '../ble/HjSession';
import {
  ActiveDeviceSnapshot, DeviceCompat, DeviceHub, DeviceListener, DeviceWriteOptions, DeviceWriteResult
} from '../common/DeviceHub';
import { HjEventKind, HjInputEvent } from '../protocol/HjProtocol';
import { XyConfig, XyMotion, XyDirection, XyMouse, XyPoint, XY_WIDTH_PRECISION, XY_HEIGHT_PRECISION } from '../protocol/XiaoyaoModel';
import { XiaoyaoCodec, XyOp, XyHeaderInfo } from '../protocol/XiaoyaoCodec';
import { XyPresetBridge } from '../protocol/XyPresetBridge';
import { XyConst } from '../common/XyUuids';
import { EditControl, EditMapping } from '../protocol/EditModel';
import { EditCodec, EditConst } from '../protocol/EditCodec';
import { EditStore, EditedMappingMeta } from '../common/EditStore';
import { MACRO_RUN_LOOP, MACRO_RUN_SINGLE, MACRO_TYPE_SLIDE, MacroAction, MacroDef } from '../protocol/MacroModel';
import { MacroBindingInfo, MacroStore } from '../protocol/MacroStore';
import { EditorMacroPanel, EditorMacroPanelCallbacks } from '../view/EditorMacroPanel';
import { SettingsStore } from '../common/SettingsStore';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { AppLog } from '../common/AppLog';
import { RouteName, AppConst, StoreKey } from '../common/AppConst';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { GameNameDialog, SaveGuideDialog } from '../view/Dialogs';
import { SaveDataPanel, LoadDataPanel } from '../view/EditorOverlays';
import { EditorToolbar, EditorToolbarCallbacks } from '../view/EditorToolbar';
import {
  EDITOR_CONFIG_PANEL_LEFT_PAD,
  EditorBadgeIcon,
  EditorConfigPanel,
  EditorConfigPanelHost
} from '../view/EditorConfigPanel';
import {
  EDITOR_KEY_SIZE_VP,
  EditorKeyNode,
  EditorKeyState,
  editorKeyImage,
  editorKeyName
} from '../view/EditorKeyNode';
import {
  EDITOR_MOTION_SIZE_VP,
  EditorMotionNode,
  EditorMotionState
} from '../view/EditorMotionNode';
import {
  EditorSubPointNode,
  EditorSubPointState
} from '../view/EditorSubPointNode';
import {
  EDITOR_DIRECTION_SIZE_VP,
  EditorDirectionNode,
  EditorDirectionState
} from '../view/EditorDirectionNode';
import {
  EditorMouseNode,
  EditorMouseState,
  EDITOR_MOUSE_SIZE_VP
} from '../view/EditorMouseNode';
import { SubPoint, SubPointCollector } from '../editor/EditorSubPoints';
import { EditorLineLayer, EditorLinkLine, EditorLineKind } from '../editor/EditorLineLayer';
import { checkBackgroundRatio, ratioText, screenRatioText } from '../editor/EditorBackground';
import { EditorInsets, EditorSafeArea } from '../editor/EditorSafeArea';
import { showToast } from '../view/Toast';
import { EditorGuideBanner, EditorGuideCard } from '../view/EditorGuideCard';
import { EditorHelpOverlay } from '../view/EditorHelpOverlay';
import {
  adoptRecoilSupportIfEmpty,
  CfgItem,
  CfgKind,
  cfgDocByKindAndSel,
  cfgItemsByKind,
  cfgKindBySelection,
  cfgSelIndexByKind,
  cfgTypeByItemKey,
  setSupportValueAt,
  SHOT_ASSIST_FREQ_DEFAULT,
  SUPPORT_MAX,
  SUPPORT_MIN,
  supportValueAt,
  supportValuesOf,
  SUPPORT_LEVEL_COUNT
} from '../editor/EditorConfigTable';


@Component
export struct EditorPage {
  @State tier: number = ScreenTier.COMPACT;
  @State snap: ConnSnapshot = new ConnSnapshot();
  /** 统一“当前设备”快照（类型/固件/连接方式都看它） */
  @State hubSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  @State mapping: EditMapping = EditCodec.blank();
  @State selectedUid: string = '';
  @State canvasW: number = 320;
  @State canvasH: number = 180;
  /**
   * 画布宽高比 = 真实屏幕横屏比例（如 2848:1276 ≈ 2.23）。
   * 不能固定 16:9：设计坐标只是「名义」比例，真机是 20:9 左右；
   * 已用真机回读映射 + 游戏截图逐点叠图验证：按轴等比换算才对得上，
   * 因此画布必须跟屏幕同比例，映射点才会落在游戏真实按钮位置上。
   * 原版安卓同理：DragViewContainer 用 getMeasuredWidth()/getMeasuredHeight()（全屏横屏即实际屏幕）。
   */
  @State capturing: boolean = false;
  @State status: string = '';
  /**
   * #83：AvoidArea 四边安全内缩（vp，含最小 12vp）。
   * 只作用于工具栏 / 状态行 / 面板 / 浮层等可交互控件与文字容器；
   * 画布尺寸仍由 canvasArea.onAreaChange 的 canvasW/canvasH 决定（全屏 1:1 对齐，不混用）。
   */
  @State insetLeft: number = EditorSafeArea.MIN_VP;
  @State insetTop: number = EditorSafeArea.MIN_VP;
  @State insetRight: number = EditorSafeArea.MIN_VP;
  @State insetBottom: number = EditorSafeArea.MIN_VP;
  /** 空画布 3 步引导「不再提示」；EntryAbility.onCreate 先绑定 PersistentStorage 再灌入 AppStorage。 */
  @StorageLink('editorGuideDismissed') guideDismissed: boolean = false;
  /** #192：拖动磁吸开关（默认开）。菜单「保存 / 更多 → 拖动磁吸」切换；restoreDragMagnetPref 里持久化 */
  @State magnetEnabled: boolean = true;
  /**
   * #197：顶部状态条与任何可见控件（按键 / 子触点 / 摇杆 / 方向盘 / 视角）重叠时自动淡出
   * （opacity 0），否则控件（如预置右上角的「～」）会被 85% 深色底板盖住看不见。
   * #191 的 HitTestMode.None 只修了触摸穿透，不改变绘制。
   */
  @State topStatusObscured: boolean = false;
  /** #197：状态条实测高度（vp），由状态 Row 的 onAreaChange 写入 */
  private topStatusHeight: number = 0;
  /** #86：「更多 → 使用帮助」浮层开关（页面内浮层，不新建路由） */
  @State helpVisible: boolean = false;
  @State savedList: Array<EditedMappingMeta> = [];
  @State presetNames: Array<string> = [];
  @State presetIndex: number = -1;
  @State renderTick: number = 0;
  /**
   * 画布普通按键的视图状态数组（#33/#39）：ForEach 数据源，稳定 key = ctrl.uid。
   * 单键字段变化只更新对应 @Observed 实例，不再把 renderTick/坐标塞进 key 触发整表重建；
   * 由 syncKeyStates() 从 mapping.controls + 选择/捕获状态同步，子组件见 view/EditorKeyNode.ets。
   */
  @State keyStates: Array<EditorKeyState> = [];
  private keyStatesByUid: Map<string, EditorKeyState> = new Map<string, EditorKeyState>();
  /**
   * 画布摇杆的视图状态（#33/#39）：ForEach 数据源，稳定 key = EditorMotionState.mid。
   * mid 由 motionIdsByRef 按 XyMotion 对象引用分配（编辑期删除/重排剩余引用不变 → 稳定；
   * 载入/预置/回读整体换新对象 → 新 id 重建）。节点见 view/EditorMotionNode.ets。
   */
  @State motionStates: Array<EditorMotionState> = [];
  private motionStatesById: Map<string, EditorMotionState> = new Map<string, EditorMotionState>();
  private motionIdsByRef: Map<XyMotion, string> = new Map<XyMotion, string>();
  private motionSeq: number = 0;
  /**
   * 画布子触点的视图状态（#33/#39）：ForEach 数据源，稳定 key = EditorSubPointState.uid。
   * uid 由 SubPointCollector 按底层 XyPoint/EditControl 对象引用分配（见 editor/EditorSubPoints.ets）；
   * 节点见 view/EditorSubPointNode.ets。
   */
  @State subPointStates: Array<EditorSubPointState> = [];
  private subPointStatesById: Map<string, EditorSubPointState> =
    new Map<string, EditorSubPointState>();
  private subPointCollector: SubPointCollector = new SubPointCollector();
  /**
   * #147：母键↔子触点的归属连线（画布底层虚线）。#193：只保留可见母键的 type10「松」点连线；
   * 分身(type8) 的母键在画布上被隐藏（见 EditorKeyNode.visibility），不再为它画指向隐藏原点的线。
   * 由 syncLinkLines() 按 mapping.controls 重算，纳入 touch() 的统一刷新节奏，
   * 不随动画帧重绘；拖拽磁吸命中时的参考线走 guideLines（见下）。
   */
  @State linkLines: Array<EditorLinkLine> = [];
  /** #147：拖拽磁吸对齐参考线（临时态，只在命中时非空，拖拽开始/结束清空） */
  @State guideLines: Array<EditorLinkLine> = [];
  /**
   * #164：画布连线层实际吃的数组，缓存为独立 @State 而不是在 build() 里现算 concat。
   * 此前 canvasLines() 每次 build 都 `linkLines.concat(guideLines)` 返回新数组引用，
   * EditorLineLayer 的 @Prop @Watch 一看到新引用就清空重绘整张画布——哪怕触发 build() 的
   * 是完全无关的 @State（滑杆、工具栏按钮…）。现在只在 syncLinkLines()/guideLines 真正被
   * 赋新值的地方调用 rebuildMergedCanvasLines() 同步重算一次，build() 直接读这份缓存，
   * @Prop @Watch 仍然在「连线真的变了」时才触发（语义不变，只是不再被无关重建连带触发）。
   */
  @State mergedCanvasLines: Array<EditorLinkLine> = [];
  /**
   * 画布方向盘/视角的单例视图状态（#17）：各自最多一个控件，不走 ForEach；
   * 节点见 view/EditorDirectionNode.ets / view/EditorMouseNode.ets。present 控制节点挂载/卸载，
   * vpX/vpY/sizeVp 由 syncDirectionStates()/syncMouseStates() 字段级标脏（不读整包 @State/renderTick）。
   */
  @State directionPresent: boolean = false;
  @State directionState: EditorDirectionState = new EditorDirectionState();
  @State mousePresent: boolean = false;
  @State mouseState: EditorMouseState = new EditorMouseState();
  /**
   * #121B：用户显式删除视角（工具栏「移除视角」确认 / 拖到删除区）后的抑制标记。
   * 没有这个标记时，物理鼠标一动（MOUSE_MOVE）且当前无视角会自动新建一个默认位置的视角——
   * 这会让用户刚删除的视角立刻复活并丢失原位置/设置。显式新增（addMouseOnly）时清除。
   */
  @State mouseRemovedByUser: boolean = false;
  @State busy: boolean = false;
  /**
   * 对齐背景：游戏截图 + 不透明度。
   * 原版安卓用「悬浮窗 + 截图当窗口背景」让用户对着游戏按键位置拖点（drag/DragViewActivity.java:93-97）；
   * 鸿蒙手机不给悬浮窗，但这里保留同样的对齐手段：截图铺满画布，映射点叠在上面，按比例对齐。
   * 注意：相册 Picker 给的 URI 只有**临时**权限（官方文档：应用退出后台后失效），
   * 所以导入时把图片**拷贝进应用沙箱**，之后只读沙箱里的文件，避免重启后静默失效。
   */
  @State bgPath: string = '';
  @State bgPixelMap: image.PixelMap | undefined = undefined;
  /** 对齐截图透明度（0..1，默认 1=原图）与显隐开关（#16：工具栏快捷开关 + 滑杆） */
  @State bgOpacity: number = 1;
  @State bgVisible: boolean = true;
  /** 背景加载请求序号：连续切游戏/配置时旧请求晚到只释放、不覆盖当前画布（防串图） */
  private bgLoadSeq: number = 0;
  /** #136A：页面存活标志。aboutToDisappear 后，aboutToAppear 里 await 的续体不得再加载背景/写状态 */
  private pageAlive: boolean = false;
  /** 上次读取的设备映射（用于对比）。
   * 浮动面板：0=无 1=属性 2=列表 3=存档 */
  @State panelTab: number = 0;
  /** #199：辅助射击（type20）当前在编辑的力度档 0..3（对应 support1..4） */
  @State cfgSupportLevel: number = 0;
  /** #82：按键宏面板（独立整屏浮层；与 panelTab 互斥：打开前 panelTab 置 0） */
  @State macroPanelOpen: boolean = false;
  /** #82：宏面板当前选中宏 id（0 = 无） */
  @State macroSelId: number = 0;
  /** #82：等待物理按键捕获绑定的宏 id（0 = 未捕获） */
  @State macroBindId: number = 0;
  /**
   * #119：宏动作列表的结构性版本号（新增/删除动作、删宏时递增）。
   * ForEach 的 key 原来只含 `selMacroId-i-type`，splice 删除中间动作后同 key 导致 ArkUI 复用旧节点、
   * 卡片显示被删动作的旧值而模型已是下一条——这个 tick 经 EditorMacroPanel 的 actionsRevision 传入，
   * 纳入 key 后能在结构变化时强制重建卡片（而不是用 tick/renderTick，那样会在每次按键输入时都重建、丢焦点）。
   */
  @State macroActionRevision: number = 0;
  /** #82：宏面板提示（绑定结果/校验失败原因） */
  @State macroNotice: string = '';
  /** 连续点击的全局开关键（原版 getGlobalConfigBean().repeatClickSwitch，0=未设） */
  /** 正在捕获连续点击的「开关键（全局）」 */
  @State repeatCapture: boolean = false;
  // ---- 被点按键的飞行动画（安卓 DragViewConfigContainer.java:307-330 / i():337-349）----
  /** 飞行浮层是否显示（true = 面板打开中，按键离开画布） */
  @State flyActive: boolean = false;
  /** 飞行是否已落到面板徽标位 */
  @State flyLanded: boolean = false;
  /** 面板头部徽标的中心（vp，设置面板徽标 onAreaChange 经 panelHost.onBadgeArea 实时采集）——飞行动画落点 */
  @State badgeCX: number = 0;
  @State badgeCY: number = 0;
  /** 物理按下的键码（DragViewItem.b(boolean)：按下 alpha 0.5、抬起恢复，编辑时实时反馈） */
  @State pressedCodes: Array<number> = [];
  /** 双指缩放的基准半径（方向盘/摇杆） */
  private pinchBaseR: number = 0;
  /**
   * 当前编辑器里的数据来自哪里（保存名 / 'A空间' / 'M空间' / '预置:xxx'）。
   * 用于「切换数据」列表里标出「当前」，对应原版载入界面把正在用的布局设为焦点
   * （DragViewLoadContainer 用 ParamsFileBean 列表 + 选中项高亮）。
   */
  @State loadedFrom: string = '';
  /**
   * #93：当前 mapping 来自的本地存档名（空 = 不是从本地存档进入）。
   * 与 loadedFrom（展示用文本，写入成功后变成「已发送到…」）分开：
   * 用于「保存 / 更多 → 保存当前存档（覆盖 …）」与 SaveDataPanel 文件名预填。
   */
  @State loadedSavedName: string = '';
  /** 「设置游戏名称」弹窗的草稿名（gameId → 名字，对应原版 A/M 配置名）；须声明在 controller 之前 */
  @State gameNameDraft: string = '';
  /** 「设置游戏名称」弹窗（gameId → 名字）。
   *  #38：controller 构造期会捕获 gameId/name，必须在每次打开时按当前值重建。 */
  private gameNameDialog: CustomDialogController | undefined = undefined;

  private openGameNameDialog(): void {
    // gameId 的唯一可靠来源是当前映射（设备回读/本地存档都会带回来）；旧版恒 0 的 @State 已移除
    const gid: number = this.mapping.gameId;
    this.gameNameDraft = SettingsStore.getGameName(gid);
    this.gameNameDialog = new CustomDialogController({
      builder: GameNameDialog({
        gameId: gid,
        name: this.gameNameDraft,
        onSave: (id: number, name: string): void => {
          SettingsStore.setGameName(id, name);
          this.status = name.length > 0
            ? `游戏编号 ${id} 的名称已设为「${name}」`
            : `已清除游戏编号 ${id} 的名称`;
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center
    });
    this.gameNameDialog.open();
  }
  /** 「保存到外设成功」引导弹窗（原版说明 + HID 配对确认 + 不再提醒 + 去设备测试） */
  private saveGuideDialog: CustomDialogController = new CustomDialogController({
    builder: SaveGuideDialog({
      onGoTest: (): void => {
        this.goDeviceTest();
      }
    }),
    autoCancel: true,
    alignment: DialogAlignment.Center
  });
  /** 「切换数据」/「保存到本地」浮层的选中项与输入框状态已收归 view/EditorOverlays.ets 的独立组件 */
  /** 飞行按键的当前中心（vp） */
  @State flyX: number = 0;
  @State flyY: number = 0;
  /** 按键在画布上的原中心（vp），「保存」时飞回 */
  @State flyFromX: number = 0;
  @State flyFromY: number = 0;
  /** 删除区 = 工具栏第一个设备图标（dev_denoter）的范围；拖动控件时它变为删除图标 */
  @State delX: number = -1;
  @State delY: number = -1;
  @State delW: number = 0;
  @State delH: number = 0;
  /** 工具栏拖动偏移（vp）；轻点把手复位。工具栏走 position 移动，onAreaChange 会刷新删除区。 */
  @State toolbarShiftX: number = 0;
  @State toolbarShiftY: number = 0;
  /** #95：工具栏实测宽度（onWidthChange 回调）；边界按它 + 安全区计算，不再用写死的 470 */
  @State toolbarWidth: number = 0;
  /** #95：背景透明度滑杆宽度；窄横屏不够放下整条工具栏时自适应缩窄 */
  @State bgSliderWidth: number = 64;
  /** 画布在窗口中的全局原点（Issue #39：删除区是工具栏全局坐标，控件位置是画布局部坐标，需换算） */
  private canvasOriginX: number = 0;
  private canvasOriginY: number = 0;
  /** 正在拖动任意控件（工具栏第一个图标此时显示为删除图标，KeysMapToolBar.a(true)） */
  @State dragInProgress: boolean = false;

  private recordCanvasOrigin(n: Area): void {
    this.canvasOriginX = n.globalPosition.x as number;
    this.canvasOriginY = n.globalPosition.y as number;
  }

  private recordDelZone(n: Area): void {
    // 删除区与控件判定统一到画布局部坐标，避免安全区/挖孔导致热区错位（#39）
    this.delX = (n.globalPosition.x as number) - this.canvasOriginX;
    this.delY = (n.globalPosition.y as number) - this.canvasOriginY;
    this.delW = n.width as number;
    this.delH = n.height as number;
  }

  private toolbarBaseTop(): number {
    return Math.max(EditorPage.TOOLBAR_MIN_TOP, this.insetTop + EditorPage.TOOLBAR_SAFE_GAP);
  }

  /** 按画布范围夹紧工具栏偏移；位置变化会触发 NavDestination 子节点 onAreaChange，删除区随徽标自动更新。 */
  private moveToolbarTo(x: number, y: number): void {
    // #95：可用宽度 = 画布宽 - 左右安全区；工具栏实际宽度优先用 onWidthChange 实测值。
    // 工具栏在安全区内的可用宽里居中 → 允许的左右位移上限 = (可用宽 - 工具栏宽) / 2。
    const usableW: number = Math.max(0, this.canvasW - this.insetLeft - this.insetRight);
    const tw: number = this.toolbarWidth > 0 ? this.toolbarWidth : EditorPage.TOOLBAR_DRAG_GUARD_VP;
    const maxX: number = Math.max(0, (usableW - Math.min(tw, usableW)) / 2);
    const maxY: number = Math.max(0, this.canvasH - this.toolbarBaseTop() - EditorPage.TOOLBAR_BOTTOM_GUARD_VP);
    this.toolbarShiftX = this.clamp(x, -maxX, maxX);
    this.toolbarShiftY = this.clamp(y, 0, maxY);
  }

  /**
   * #191：工具栏外层包装 Row 的 x（vp，画布局部）。包装 Row 不设宽度（自适应 EditorToolbar 的
   * 实际内容宽，onWidthChange 再回填 toolbarWidth），所以这里按实测宽算「安全区内水平居中」：
   * 与旧版 width('100%') + padding + justifyContent Center 的落点等价。不用 width('100%')
   * 是因为全宽包装 + 默认 HitTestMode 会把工具栏左右空白处的下层画布按键一并拦住
   * （顶部 Q 拖不动、右上角「～」点不到）。未测得宽度时沿用旧护栏估值。
   */
  private toolbarWrapLeft(): number {
    const usableW: number = Math.max(0, this.canvasW - this.insetLeft - this.insetRight);
    const tw: number = this.toolbarWidth > 0 ? this.toolbarWidth : EditorPage.TOOLBAR_DRAG_GUARD_VP;
    return this.insetLeft + (usableW - tw) / 2 + this.toolbarShiftX;
  }
  /** 正在捕获的方向键槽位：0上 1左 2下 3右，-1 未捕获 */
  @State dirCaptureSlot: number = -1;
  /**
   * #117：正在捕获「静步触发键」（walkKey）；与 dirCaptureSlot 同组互斥、同样复用 capturing 门禁。
   * 协议门控已改为 walkKey>0（新基准 z1/yz.java:33-41），walkOn 只是展示/持久化字段，
   * 必须靠这个捕获动作显式写 walkKey，不能再靠裸 Toggle 置假状态。
   */
  @State dirWalkCapture: boolean = false;
  /** 方向盘四向键捕获的面板内提示（#61）：等待提示 / 冲突拒绝 / 替换说明；面板打开时 status 不可见 */
  @State dirHint: string = '';
  /** 当前选中的摇杆下标 */
  @State motionSel: number = 0;
  /** 正在捕获摇杆的疾跑锁定键 */
  @State lockCapture: boolean = false;
  /** 摇杆「疾跑锁定开关」的界面状态（安卓打开时不写数据，只在关闭时清 lock_run） */
  @State lockUiOn: boolean = false;
  /** #94：配置模式持有令牌（每个 EditorPage 实例一枚；Editor 与 Input 可同时在栈里） */
  private configModeOwner: string = '';
  /**
   * 编辑器是否被其它页面覆盖（例如保存引导「去设备测试」推入 InputPage）。
   * 覆盖期间 EditorPage 仍在栈里、监听器仍会收到输入事件，必须忽略，否则测试按键会误添/误改映射。
   */
  private pageCovered: boolean = false;
  private pathStack: NavPathStack | undefined = undefined;
  /**
   * 未保存变更基线：当前 mapping 的内容指纹（#15）。
   * 只在「载入替换 / 保存成功 / 写入校验成功 / 恢复默认」后刷新；选中控件、开关面板不改变 mapping，不误报 dirty。
   */
  private cleanFingerprint: string = '';
  /** 拖拽基准：记录手势开始时的控件设计坐标与上一次累计偏移，避免累计量被重复相加 */
  private dragUid: string = '';
  private dragBaseX: number = 0;
  private dragBaseY: number = 0;
  private dragLastOffsetX: number = 0;
  private dragLastOffsetY: number = 0;
  /**
   * #147/#181：撤销/重做——按「手势 / 一次操作」粒度入栈：拖动在各 onXxxPanStart 起手压栈
   * （一次完整拖动只占一位），增删控件/方向盘/摇杆/视角、改类型/触发方式/分身数、方向键/静步键、
   * 开关键与锁定键、捏合起手、滑杆一次连续拖动（Begin 压栈 / End 收尾）以及宏库增删等
   * 都在修改 mapping 前压一次快照；不做像素级逐帧入栈。深拷贝用 EditCodec.clone（已处理
   * direction/mouse/motions/controls/macros 的深拷贝与类型还原），不重复实现序列化。
   */
  private undoStack: Array<EditMapping> = [];
  private redoStack: Array<EditMapping> = [];
  private static readonly UNDO_CAP: number = 20;
  @State canUndo: boolean = false;
  @State canRedo: boolean = false;
  /**
   * #172：恢复默认 / 恢复自动存档只改画布，尚未写入键盘或本地存档 → 强制保持「未保存」态。
   * 不能依赖指纹比较：恢复结果若恰好与旧基线内容相同（例如都是空白映射），指纹法会误判为干净。
   * 只有 markClean()（载入/保存成功/写入成功）能清掉它。
   */
  private dirtyForced: boolean = false;
  /** #172：用户明确「放弃修改」离开 → 清掉自动存档并跳过离页/隐藏时的 saveAutoIfDirty。 */
  private discardAutoOnExit: boolean = false;
  /** #181：滑杆连续拖动合并入栈标记（一次拖动只压一个快照；End/Click 复位）。 */
  private sliderUndoOpen: boolean = false;
  /**
   * #147：拖拽磁吸对齐命中阈值（vp）；命中后吸附到目标坐标并显示参考线。
   * #192：6 → 3vp。23 个控件时 6vp 几乎处处有参考点，用户「往左偏左、往右偏右」拖不到想要的点；
   * 阈值减半（命中面积 1/4）明显降低「粘」感，同时保留对齐功能。想完全自由拖动可在
   * 「保存 / 更多 → 拖动磁吸」临时关闭（magnetEnabled，持久化）。
   */
  private static readonly MAGNET_THRESHOLD_VP: number = 3;
  /** #192：拖动磁吸开关的 AppStorage/PersistentStorage 键（EditorPage 自管；见 restoreDragMagnetPref） */
  private static readonly MAGNET_STORAGE_KEY: string = 'editorDragMagnetEnabled';
  /** #147：初始错开偏移基准（vp）；canvasW/H 未测得时退化为设计坐标近似值 */
  private static readonly STAGGER_OFFSET_VP: number = 48;
  private static readonly STAGGER_FALLBACK_DESIGN: number = 160;
  /** #174：新按键默认落点与级联错开步长（vp）/ 边界内缩（vp）/ 占用判定容差（步长的比例） */
  private static readonly NEW_KEY_CENTER_X: number = 2880;
  private static readonly NEW_KEY_CENTER_Y: number = 1620;
  private static readonly NEW_KEY_STAGGER_VP: number = 48;
  private static readonly NEW_KEY_EDGE_MARGIN_VP: number = 24;
  private static readonly NEW_KEY_MAX_RING: number = 6;
  private static readonly NEW_KEY_TAKEN_RATIO: number = 0.5;

  private hub: DeviceHub = DeviceHub.get();
  private listener: DeviceListener = new DeviceListener();
  /** 顶部工具栏回调绑定（#17 拆分；aboutToAppear 里一次性绑定到本页方法） */
  private toolbarCb: EditorToolbarCallbacks = new EditorToolbarCallbacks();
  /** #82：宏面板回调绑定（aboutToAppear 里一次性绑定到本页方法） */
  private macroCb: EditorMacroPanelCallbacks = new EditorMacroPanelCallbacks();
  /** 设置面板动作回调绑定（#17 拆分；aboutToAppear 里一次性绑定到本页方法） */
  private panelHost: EditorConfigPanelHost = new EditorConfigPanelHost();
  // 尺寸取安卓 dimens.xml（DragViewContainer.java:196-201 读取）：
  //   drag_item_view_width/height = 40dp（普通按键）
  //   drag_dor_view_width/height  = 55dp（方向盘、视角）
  //   drag_motion_view_width/height = 60dp（摇杆）
  private static readonly KEY_SIZE_VP: number = EDITOR_KEY_SIZE_VP;
  private static readonly DOR_SIZE_VP: number = EDITOR_DIRECTION_SIZE_VP;
  private static readonly MOTION_SIZE_VP: number = EDITOR_MOTION_SIZE_VP;
  // #32：设计坐标常量只在 protocol/XiaoyaoModel 保留一处，页面不再另写魔法值
  private static readonly DESIGN_W: number = XY_WIDTH_PRECISION;
  private static readonly DESIGN_H: number = XY_HEIGHT_PRECISION;
  /**
   * 按键宏门禁（#4，对齐 DragViewConfigContainer.java:185-201）：
   * 固件下限 DeviceVersionBean(8, 2, 846)（`compareTo` 按 major/minor/git 依次比较）；
   * 已有 type23 数量上限 i3 >= 5（macro_key_reach_limit）。
   */
  private static readonly MACRO_MIN_FIRMWARE_MAJOR: number = 8;
  private static readonly MACRO_MIN_FIRMWARE_MINOR: number = 2;
  private static readonly MACRO_MIN_FIRMWARE_GIT: number = 846;
  /** 未连接/能力未知时的宏按键数量兜底上限（BLE 5 槽；USB 按 hubSnap.capability.macroSlotLimit=10） */
  private static readonly MACRO_KEY_LIMIT: number = 5;
  /**
   * 写入策略码（#5）：0=Utman 主策略、3=兼容 Utman；`acj.k()` 在这两个值下走 Utman 面板/写入路径。
   * 本端只实现 Utman（`acj` 系列面板 + `acv` 写入），故固定写 0；非 0 会让 `supportRepeatSupport` 直接 false。
   */
  private static readonly STRATEGY_UTMAN: number = 0;
  private static readonly STRATEGY_UTMAN_COMPAT: number = 3;
  /** 连续点击默认频率：DragViewConfigKeyRepeatUtman.java:27 `q = 5`、:135-137 `freq == 0 → setFreq(q)` */
  private static readonly REPEAT_FREQ_DEFAULT: number = 5;
  /** 方向切换请求序号（#14：防止异步 getLastWindow 的晚到回调覆盖「已退出页面」的竖屏恢复） */
  private orientationSeq: number = 0;
  /** 面板飞入落位 / 关闭淡出定时器句柄（#68C）；离页或重排时必须 clear，防止离页后仍改状态 */
  private flyTimer: number = -1;
  private closeTimer: number = -1;
  /** #83：窗口避让区 —— 最近一次 getLastWindow 取到的窗口 + on('avoidAreaChange') 回调引用（离页必须 off） */
  private avoidWin: window.Window | undefined = undefined;
  private avoidSeq: number = 0;
  private avoidCb: (data: window.AvoidAreaOptions) => void = (data: window.AvoidAreaOptions): void => {
    // 事件只告诉「哪类区域变了」；三类一起重读最简单也最稳（都是同步轻量调用）
    const win: window.Window | undefined = this.avoidWin;
    if (win === undefined) {
      return;
    }
    AppLog.info('ui', `避让区变化：type=${data.type}`);
    this.refreshAvoidAreas(win);
  };
  /** #86：引导「不再提示」AppStorage 键（须与 @StorageLink 字面量一致） */
  private static readonly GUIDE_KEY: string = StoreKey.EDITOR_GUIDE_DISMISSED;
  /** #86：工具栏顶部最小间距（原 topMargin=33）与安全区追加间距 */
  // #183：顶部状态条允许两行（字号 12fp）并带底板，工具栏起点随之下移，避免与状态条叠字
  private static readonly TOOLBAR_MIN_TOP: number = 50;
  private static readonly TOOLBAR_SAFE_GAP: number = 50;
  /** 还没实测到工具栏宽度时的兜底估值（含截图透明度滑杆时的最大宽度约 470vp）。 */
  private static readonly TOOLBAR_DRAG_GUARD_VP: number = 470;
  /** #95：透明度滑杆的最小可用宽度 */
  private static readonly TOOLBAR_SLIDER_MIN_VP: number = 24;
  /** #95：透明度滑杆默认宽度（与 EditorToolbar 的 bgSliderWidth 默认值一致） */
  private static readonly TOOLBAR_SLIDER_DEFAULT_VP: number = 64;
  /** 工具栏纵向拖动时底部至少留出的高度（vp）。 */
  private static readonly TOOLBAR_BOTTOM_GUARD_VP: number = 72;
  /** #122A：fileIo 在文件不存在时的 BusinessError.code（本仓已核实，见 PresetPage.ets:3106 同款注释） */
  private static readonly ENOENT_CODE: number = 13900002;

  /**
   * #83：注册窗口避让区监听（aboutToAppear 调）。getLastWindow 晚到回调用 avoidSeq 丢弃。
   * 依据本机 SDK @ohos.window.d.ts：
   *   on('avoidAreaChange', Callback<AvoidAreaOptions>) / off('avoidAreaChange', callback)
   *   getWindowAvoidArea(AvoidAreaType.TYPE_CUTOUT | TYPE_SYSTEM | TYPE_NAVIGATION_INDICATOR)
   */
  private bindAvoidArea(): void {
    const seq: number = ++this.avoidSeq;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      window.getLastWindow(ctx).then((win: window.Window) => {
        if (seq !== this.avoidSeq) {
          return; // 页面已退出或有更新的绑定请求
        }
        this.avoidWin = win;
        try {
          win.on('avoidAreaChange', this.avoidCb);
        } catch (e) {
          AppLog.warn('ui', '监听避让区变化失败', e);
        }
        this.refreshAvoidAreas(win);
      }).catch((e: BusinessError) => {
        if (seq === this.avoidSeq) {
          AppLog.warn('ui', `取窗口（避让区）失败：code=${e.code} message=${e.message}`);
        }
      });
    } catch (e) {
      AppLog.warn('ui', '绑定避让区监听异常', e);
    }
  }

  /** #83：离页解除监听（aboutToDisappear 调；连同晚到的 getLastWindow 回调一起作废） */
  private unbindAvoidArea(): void {
    this.avoidSeq++;
    const win: window.Window | undefined = this.avoidWin;
    this.avoidWin = undefined;
    if (win !== undefined) {
      try {
        win.off('avoidAreaChange', this.avoidCb);
      } catch (e) {
        AppLog.warn('ui', '解除避让区监听失败', e);
      }
    }
  }

  /** #83：读三类 AvoidArea（px→vp + 最小 12vp）刷新四边状态；失败保留旧值，绝不把安全区清 0 */
  private refreshAvoidAreas(win: window.Window): void {
    try {
      const cutout: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const system: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navigation: window.AvoidArea =
        win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const toVp: (px: number) => number = (px: number): number => this.getUIContext().px2vp(px);
      const insets: EditorInsets = EditorSafeArea.compute(cutout, system, navigation, toVp);
      this.insetLeft = insets.left;
      this.insetTop = insets.top;
      this.insetRight = insets.right;
      this.insetBottom = insets.bottom;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', `读取避让区失败：code=${err.code} message=${err.message}`);
    }
  }

  /** #86：A/M 空间 → 玩家语言（括号里保留 A/M 仅供排障注释，不展示） */
  private slotLabel(slot: number): string {
    return slot === XyConst.SLOT_M ? '配置 2（备用 / 手动）' : '配置 1（常用 / 自动）';
  }

  /** #86：两套键位的游戏内切换快捷键 */
  private slotShortcut(slot: number): string {
    return slot === XyConst.SLOT_M ? 'Win+Alt+2' : 'Win+Alt+1';
  }

  /** 当前画布上是否已有任何可编辑控件（按键 / 摇杆 / 方向盘 / 视角） */
  private hasCanvasContent(): boolean {
    return this.mapping.controls.length > 0 || this.mapping.motions.length > 0 ||
      this.mapping.direction !== null || this.mapping.mouse !== null;
  }

  /**
   * #86 / #180：空画布「3 步对齐」新手引导卡显示条件。
   * 只有「首次使用（没点不再提示）+ 没有对齐截图 + 画布为空」才全屏显示并冻结画布；
   * 已有控件的配置（复制微调/本地存档/设备回读）不再被全屏卡片挡住，改由底部不拦截的提示条提醒。
   */
  private guideCardVisible(): boolean {
    const hasBg: boolean = this.bgPixelMap !== undefined || this.bgPath.length > 0;
    return !hasBg && !this.guideDismissed && !this.hasCanvasContent();
  }

  /** #180：已有控件但没有对齐截图时的非阻塞提示条（不冻结画布，可关闭） */
  private guideBannerVisible(): boolean {
    const hasBg: boolean = this.bgPixelMap !== undefined || this.bgPath.length > 0;
    return !hasBg && !this.guideDismissed && this.hasCanvasContent();
  }

  /** #180：提示条与全屏卡片同样避开面板/宏面板/帮助/忙碌遮罩 */
  private guideBannerShowing(): boolean {
    return this.guideBannerVisible() && !this.busy && this.panelTab === 0 && !this.macroPanelOpen &&
      !this.helpVisible;
  }

  /**
   * #86 修复（中-4）：引导卡**实际**显示的条件（与 build 里的 if 完全一致）。
   * 用它同时冻结画布子树：卡片正文是纯 Text、没有事件消费者，外层 Column 的
   * HitTestMode.Transparent 会把触摸继续透给下层画布/按键/摇杆。
   * ArkUI 的 enabled(false) 对整棵子树生效（子节点不响应点击/拖拽/手势），
   * 而工具栏不在 canvasArea 内、渲染在引导卡之前，仍可点「导入游戏截图」。
   */
  private guideCardShowing(): boolean {
    return this.guideCardVisible() && !this.busy && this.panelTab === 0 && !this.macroPanelOpen &&
      !this.helpVisible;
  }

  /**
   * #118：引导卡显示期间画布整棵 `.enabled(false)`，但工具栏「添加」菜单的四个入口是独立按钮，
   * 不经过画布命中测试，必须在回调里显式挡住，否则会在卡片下方新增不可见/不可拖的控件。
   */
  private blockedByGuideCard(): boolean {
    if (!this.guideCardShowing()) {
      return false;
    }
    this.status = '请先选择对齐截图或关闭引导提示，再添加控件';
    return true;
  }

  async aboutToAppear(): Promise<void> {
    this.pageAlive = true;
    this.tier = BreakpointUtil.tier(this.getUIContext());
    // #192：拖动磁吸开关（默认开）——先绑定持久化再读，避免 AppStorage 默认值覆盖磁盘上的持久值
    this.restoreDragMagnetPref();
    // 引导状态已在 EntryAbility.onCreate 绑定 PersistentStorage，此时 @StorageLink 读到的是持久值。
    if (AppStorage.get<boolean>(EditorPage.GUIDE_KEY) === undefined) {
      AppStorage.setOrCreate<boolean>(EditorPage.GUIDE_KEY, false);
    }
    // 先取一次真实连接快照：新建映射的 deviceType 要用当前设备型号（#5/#9）
    this.hub.init();
    this.hubSnap = this.hub.snapshot();
    this.snap = this.hubSnap.ble;
    this.configModeOwner = this.hub.newConfigModeOwner('editor');
    this.mapping = EditCodec.blank();
    this.resetUndoHistory();
    this.mouseRemovedByUser = false;
    this.macroActionRevision++;
    // #40：新建映射的画布半径口径必须与写入编码一致（原实现按默认短边，真机屏幕会差 ~15%）
    this.mapping.screenMin = this.screenMin();
    this.mapping.deviceType = this.hubSnap.type >= 0 ? this.hubSnap.type : EditConst.DEVICE_TYPE_DEFAULT;
    this.markClean();
    this.listener.onState = (s: ActiveDeviceSnapshot): void => {
      this.hubSnap = s;
      this.snap = s.ble;
    };
    this.listener.onEvent = (ev: HjInputEvent): void => {
      this.handleInput(ev);
    };
    this.hub.addListener(this.listener);
    this.loadSavedList();
    this.loadPresetNames();
    // #172：预置页/首页「微调当前键位」带来的待载入内容优先于自动存档提示（避免两个替换源打架）
    const hadPendingLoad: boolean = this.hasPendingIncomingMapping();
    this.consumePendingPreset();
    this.consumePendingSaved();
    this.bindToolbarCallbacks();
    this.bindPanelHost();
    this.bindMacroCallbacks();
    // #14（独立验收阻断项）：方向/配置模式/标记必须在**第一个 await 之前**完成。
    // 否则 loadBackground 期间用户返回或退后台时，aboutToDisappear 已发 HID/竖屏，
    // 晚到的异步续体又会把设备切回 CONFIG 并重新锁横屏（键鼠停在配置模式 = 死锁风险）。
    this.applyOrientation(true);
    // #83：注册窗口避让区监听（在第一个 await 之前同步发起；监听回调在各面板/工具栏等 @State 上生效）
    this.bindAvoidArea();
    // 进入编辑：把当前设备切到配置模式（BLE connectType=1 / USB ReportMode=1），按键数据才会上报给 App。
    // DeviceHub.enterConfigMode 同时置「需要配置模式」标记（回前台时恢复）。
    await this.enterConfigMode();
    if (!this.pageAlive) {
      return;
    }
    // 恢复上次用过的对齐截图（读沙箱文件，不依赖相册 URI 的临时权限）。
    // 这个 await 的续体只更新 bgPixelMap/bgPath，不再包含任何生命周期副作用。
    this.bgPath = SettingsStore.getEditorBgUri(this.bgGameKey());
    await this.loadBackground(this.bgPath);
    if (!this.pageAlive) {
      return;
    }
    // #172：进入编辑器时检测上次留下的自动存档，给出「恢复草稿 / 忽略并删除」提示
    if (!hadPendingLoad) {
      this.promptAutoSaveDraft();
    }
  }

  /** #172：本次进入是否带着要消费的外部待载入映射（预置暂存 / 首页微调副本） */
  private hasPendingIncomingMapping(): boolean {
    const preset: string | undefined = AppStorage.get<string>('editor.pendingPreset');
    const saved: string | undefined = AppStorage.get<string>('editor.pendingSavedName');
    return (preset !== undefined && preset.length > 0) || (saved !== undefined && saved.length > 0);
  }

  /** 进入键位编辑：设备切到配置模式（connectType=1），否则键盘停在 HID 模式、App 收不到按键。
   * #44：进入页面属于临时切换（persist=false），不覆盖用户持久化偏好（偏好只由设备页显式操作设置）。 */
  private async enterConfigMode(): Promise<void> {
    // #94：令牌引用计数幂等。未连接时也要持有令牌，连接恢复后的 reconcile 才会补 CONFIG。
    if (this.configModeOwner.length === 0) {
      return;
    }
    const connected: boolean = this.hubSnap.connected;
    const ok: boolean = await this.hub.acquireConfigMode(this.configModeOwner);
    if (!connected) {
      return;
    }
    if (ok) {
      AppLog.info('xy', '进入编辑：设备已切换为配置模式（临时，不覆盖偏好）');
    } else {
      // #74：失败时不能写「成功」日志，且必须让用户看到原因（否则会以为按键失灵）
      this.status = '切换配置模式失败：设备可能仍处于普通模式，按键可能无法在编辑器内上报；请回首页检查连接后重试';
      AppLog.warn('xy', '进入编辑：设备切换为配置模式失败，未切换成功');
      showToast(this.getUIContext(), this.status, AppConst.TOAST_LONG_MS);
    }
  }

  /** 退出键位编辑：设备恢复 HID（connectType=0），键盘继续作为系统键鼠使用。
   * 依据 drag/DragViewActivity.java:173-179（onStop）与 app/a.java:84-89（退后台写 0）
   * #44：临时恢复 HID，persist=false，不覆盖用户偏好（否则偏好被改成 HID，重连初始化发 HID）。 */
  private async leaveConfigMode(): Promise<void> {
    if (this.configModeOwner.length === 0) {
      return;
    }
    const connected: boolean = this.hubSnap.connected;
    const ok: boolean = await this.hub.releaseConfigMode(this.configModeOwner);
    if (!connected) {
      return;
    }
    if (ok) {
      AppLog.info('xy', '退出编辑：设备恢复 HID(connectType=0)（临时，不覆盖偏好）');
    } else {
      this.status = '恢复 HID 模式失败：请回首页重新连接键盘，避免游戏里键鼠无响应';
      AppLog.warn('xy', '退出编辑：设备恢复 HID(connectType=0) 失败');
      try {
        // 离页后上下文可能已失效；toast 失败不应再抛出未处理异常
        showToast(this.getUIContext(), this.status, AppConst.TOAST_LONG_MS);
      } catch (e) {
        AppLog.warn('ui', '退出编辑：HID 恢复失败提示无法显示', e);
      }
    }
  }

  /** 清掉面板飞入/关闭定时器（#68C）：离页、重排、重新打开面板前调用，避免晚到回调改状态 */
  private clearPanelTimers(): void {
    if (this.flyTimer !== -1) {
      clearTimeout(this.flyTimer);
      this.flyTimer = -1;
    }
    if (this.closeTimer !== -1) {
      clearTimeout(this.closeTimer);
      this.closeTimer = -1;
    }
  }

  /** 自动存档（#74）：仅 dirty 且确有内容时落盘；aboutToDisappear 与 NavDestination.onHidden 共用 */
  private saveAutoIfDirty(): void {
    // #172：用户明确点了「放弃修改」→ 不把被放弃的内容写回自动存档
    if (this.discardAutoOnExit) {
      return;
    }
    if (!this.isDirty()) {
      return;
    }
    if (this.mapping.controls.length === 0 && this.mapping.direction === null &&
      this.mapping.mouse === null && this.mapping.motions.length === 0) {
      return;
    }
    if (EditStore.saveAuto(this.mapping)) {
      AppLog.info('ui', '编辑器已写入自动存档');
    }
  }

  aboutToDisappear(): void {
    // #136A：先置死，令 aboutToAppear 中 await 后的续体不再加载背景/写状态
    this.pageAlive = false;
    // #20/#74：隐藏/退出时落一份自动存档（对齐安卓 AutoSaved），异常退出也能恢复
    this.saveAutoIfDirty();
    // #68C：离页前清掉面板飞入/关闭定时器
    this.clearPanelTimers();
    // #83：解除 avoidAreaChange 监听（getLastWindow 晚到回调由 avoidSeq 丢弃）
    this.unbindAvoidArea();
    // #68A：释放对齐截图 PixelMap，避免每次导入/离页留下原生内存
    // 先作废在途的背景加载（晚到的 createPixelMap 结果只释放，不再写状态）
    this.bgLoadSeq += 1;
    const oldBg: image.PixelMap | undefined = this.bgPixelMap;
    this.bgPixelMap = undefined;
    this.releasePixelMap(oldBg);
    // 成对退订，避免离开页面后仍收到回调
    this.hub.removeListener(this.listener);
    // 离开编辑器恢复默认方向，避免其它页面被锁成横屏
    this.applyOrientation(false);
    // #14/#94：释放本页的配置模式令牌（引用计数归零才恢复 HID，避免覆盖上层 Editor 的持有）
    this.leaveConfigMode();
    // 清掉未完成的交互状态（飞行动画、按键捕获、删除图标态）
    this.flyActive = false;
    this.flyLanded = false;
    this.capturing = false;
    this.repeatCapture = false;
    this.lockCapture = false;
    this.lockUiOn = false;
    this.dragInProgress = false;
    this.dirCaptureSlot = -1;
    this.dirWalkCapture = false;
    this.dirHint = '';
    this.panelTab = 0;
    this.macroPanelOpen = false;
    this.macroBindId = 0;
    this.macroNotice = '';
    this.helpVisible = false;
    // #123C：离页统一清掉按下态，避免下次重进（或另一实例）残留半透明的“卡住的键”
    this.pressedCodes = [];
    this.syncKeyStates();
  }

  /** 释放 PixelMap（#68A）；失败只记录不抛出，替换/清除/离页共用 */
  private async releasePixelMap(pm: image.PixelMap | undefined): Promise<void> {
    if (pm === undefined) {
      return;
    }
    try {
      await pm.release();
    } catch (e) {
      AppLog.warn('ui', '释放对齐截图 PixelMap 失败', e);
    }
  }

  /**
   * 全屏横屏编辑：与安卓一致（原版 DragViewActivity 全屏、游戏截图铺满窗口）。
   * 游戏截图是横屏的，竖屏画布会把画面压扁，无法对齐。
   */
  private applyOrientation(landscape: boolean): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const seq: number = ++this.orientationSeq;
      window.getLastWindow(ctx).then((win: window.Window) => {
        if (seq !== this.orientationSeq) {
          return; // 已有更新的方向请求（如页面已退出恢复竖屏），丢弃旧续体
        }
        const o: window.Orientation = landscape ? window.Orientation.LANDSCAPE : window.Orientation.UNSPECIFIED;
        win.setPreferredOrientation(o).then(() => {
          // #83：旋转完成后补读一次（avoidAreaChange 在某些机型/全屏隐藏系统栏时不保证触发）
          if (landscape && seq === this.orientationSeq) {
            this.refreshAvoidAreas(win);
          }
        }).catch((e: BusinessError) => {
          AppLog.warn('ui', `切换方向失败：code=${e.code} message=${e.message}`);
        });
        // 沉浸式全屏：内容铺到状态栏/导航条之下，隐藏这两条系统栏，消除截图上下的黑边。
        // 原版编辑界面为全屏（DragViewActivity.java:79 setFlags(1024,1024)）。
        win.setWindowLayoutFullScreen(landscape).catch((e: BusinessError) => {
          AppLog.warn('ui', `设置沉浸式失败：code=${e.code} message=${e.message}`);
        });
        win.setWindowSystemBarEnable(landscape ? [] : ['status', 'navigation']).catch((e: BusinessError) => {
          AppLog.warn('ui', `设置系统栏失败：code=${e.code} message=${e.message}`);
        });
      }).catch((e: BusinessError) => {
        if (seq === this.orientationSeq) {
          AppLog.warn('ui', `取窗口失败：code=${e.code} message=${e.message}`);
        }
      });
    } catch (e) {
      AppLog.warn('ui', '切换方向异常', e);
    }
  }

  /** 当前映射所属游戏（包名；空 = 未归类，沿用旧单图）。截图跟游戏走：不同游戏各用各的。 */
  private bgGameKey(): string {
    return this.mapping.game.length > 0 ? this.mapping.game.trim() : '';
  }

  /** 背景图沙箱路径：按游戏分开（游戏包名哈希化）；未归类沿用旧 editor_bg.png */
  private bgFilePath(): string {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const g: string = this.bgGameKey();
      if (g.length === 0) {
        return `${ctx.filesDir}/editor_bg.png`;
      }
      // #122C：旧实现把非字母数字字符替换成 '_'（g.replace(/[^A-Za-z0-9._-]/g, '_')）非单射——
      // 「com.a_b」与「com.a.b」都会映射到同一个文件名，后导入的会覆盖前者，而 SettingsStore 的 key
      // 仍用原始包名（不冲突），导致 key 与文件错配。改用哈希命名：不同包名碰撞概率可忽略，
      // key 继续用原始包名存取，不需要任何迁移。
      const hash: string = EditorPage.fnv1a64Hex(g);
      return `${ctx.filesDir}/editor_bg_${hash}.png`;
    } catch (e) {
      return '';
    }
  }

  /**
   * #122C：64 位强度的 FNV-1a 哈希（十六进制，32 个字符），不依赖 BigInt（ArkTS 严格语法下用
   * 两个不同种子的 32 位 FNV-1a 拼接，碰撞概率与真正的 64 位哈希相当）。只用于背景文件名，
   * 不需要可逆——原始包名仍由 SettingsStore 按 key 存取。
   */
  private static fnv1a32Hex(s: string, seed: number): string {
    let hash: number = seed >>> 0;
    for (let i = 0; i < s.length; i++) {
      hash ^= s.charCodeAt(i);
      hash = Math.imul(hash, 16777619) >>> 0;
    }
    return hash.toString(16).padStart(8, '0');
  }

  private static fnv1a64Hex(s: string): string {
    return EditorPage.fnv1a32Hex(s, 0x811c9dc5) + EditorPage.fnv1a32Hex(s, 0x1000193);
  }

  /**
   * 按当前 mapping.game 重新载入对齐背景（切换数据/加载另一游戏的配置后调用）。
   * 没有为该游戏设过截图时 loadBackground('') 会清掉旧 PixelMap，不会串用别的游戏截图。
   * 最新请求为准由 loadBackground 的 bgLoadSeq 保证（旧请求晚到只释放结果，不写状态）。
   */
  private async reloadGameBackground(): Promise<void> {
    try {
      await this.loadBackground(SettingsStore.getEditorBgUri(this.bgGameKey()));
    } catch (e) {
      AppLog.warn('ui', '切换游戏背景失败', e);
    }
    // #122B：切换游戏后统一重置显隐/透明度，避免 A 游戏调低的透明度/隐藏状态带到 B
    // （哪怕 B 还没有自己的截图也先重置，保证之后导入时是正常状态，而不是继承上一个游戏的设置）。
    this.bgOpacity = 1;
    this.bgVisible = true;
  }

  /**
   * 从沙箱文件加载背景为 PixelMap；失败则清空状态并记录原因（不静默）。
   * 竞态：连续切换游戏/配置时旧请求可能晚到 → 单调递增 bgLoadSeq，过期结果只释放、不落到当前画布；
   * 过期请求失败也不能清当前游戏的 key（forGame 是调用开始时应捕获的那一个）。
   */
  private async loadBackground(path: string): Promise<void> {
    if (!this.pageAlive) {
      return;
    }
    const seq: number = ++this.bgLoadSeq;
    const forGame: string = this.bgGameKey();
    if (path.length === 0) {
      const old: image.PixelMap | undefined = this.bgPixelMap;
      this.bgPixelMap = undefined;
      this.bgPath = '';
      await this.releasePixelMap(old);
      return;
    }
    let file: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    try {
      file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
      if (!this.pageAlive || seq !== this.bgLoadSeq) {
        return;
      }
      source = image.createImageSource(file.fd);
      const next: image.PixelMap = await source.createPixelMap();
      if (!this.pageAlive || seq !== this.bgLoadSeq) {
        await this.releasePixelMap(next);
        return;
      }
      // #68A：替换前先释放旧 PixelMap，再挂新图
      const old: image.PixelMap | undefined = this.bgPixelMap;
      this.bgPixelMap = next;
      this.bgPath = path;
      await this.releasePixelMap(old);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      if (seq === this.bgLoadSeq) {
        const old: image.PixelMap | undefined = this.bgPixelMap;
        this.bgPixelMap = undefined;
        this.bgPath = '';
        await this.releasePixelMap(old);
        // #122A：只在确认文件已不存在（ENOENT）时才清持久化 key；其它解码失败（临时资源问题、
        // 格式不受支持等）只清内存状态、保留 key——不能把一次瞬时失败当成「截图已损坏」悄悄
        // 丢弃用户的设置，否则下次进页面会发现设置也没了，而不仅仅是「这次没显示出来」。
        if (err.code === EditorPage.ENOENT_CODE) {
          SettingsStore.setEditorBgUri('', forGame);
        }
      }
      AppLog.warn('ui', `加载对齐截图失败：code=${err.code} message=${err.message}` +
        (err.code === EditorPage.ENOENT_CODE ? '（文件不存在，已清除设置）' : '（保留设置未清除）'), e);
    } finally {
      // #68A：ImageSource 必须在 finally 释放（createPixelMap 抛异常也不能泄漏）
      if (source !== undefined) {
        try {
          await source.release();
        } catch (e) {
          AppLog.warn('ui', '释放截图 ImageSource 失败', e);
        }
      }
      if (file !== undefined) {
        try {
          await fileIo.close(file);
        } catch (e) {
          AppLog.warn('ui', '关闭截图文件失败', e);
        }
      }
    }
  }

  /**
   * 导入游戏截图作为对齐背景（零权限）。
   * 官方文档：PhotoViewPicker「应用无需申请权限即可使用该接口」。
   * 用法：在游戏里用系统截图 → 回到本页导入 → 对着截图拖映射点 → 保存到键盘。
   *
   * #16：导入前用 ImageSource.getImageInfo() 读取实际像素宽高：
   * - 竖屏截图（w < h）或与当前屏幕横屏比例相差 > 5%：弹确认说明「会按整屏拉伸、建议横屏重截」，
   *   用户可选「仍然导入 / 取消」，绝不静默拉伸；
   * - 状态栏给出截图尺寸与比例信息。
   */
  private async importBackground(): Promise<void> {
    try {
      const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const picker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
      const result: photoAccessHelper.PhotoSelectResult = await picker.select(options);
      if (result.photoUris.length === 0) {
        return;
      }
      const dst: string = this.bgFilePath();
      if (dst.length === 0) {
        this.status = '导入失败：取不到应用目录';
        return;
      }
      // 先读尺寸做比例校验（不拷贝、不覆盖已有截图）
      const size: image.Size | undefined = await this.readImageSize(result.photoUris[0]);
      let w: number = 0;
      let h: number = 0;
      if (size !== undefined) {
        w = size.width;
        h = size.height;
        const reason: string = checkBackgroundRatio(w, h);
        if (reason.length > 0) {
          this.confirmImportBackground(result.photoUris[0], dst, w, h, reason);
          return;
        }
      } else {
        // #122A：连尺寸都读不出来说明该来源无法被 ImageSource 解析——不再走「跳过比例校验并继续导入」
        // 的覆盖流程，直接中止并保留旧图/旧 key（之前会照常拷贝，坏图冲掉旧截图）。
        AppLog.warn('ui', '未能读取截图尺寸，中止导入（保留原截图与设置）');
        this.status = '导入截图失败：无法读取图片信息（可能不是受支持的图片格式），原截图已保留';
        return;
      }
      await this.copyAndLoadBackground(result.photoUris[0], dst, w, h);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.status = `导入截图失败：code=${err.code} message=${err.message}`;
      AppLog.warn('ui', `导入对齐背景失败：${err.code}`, e);
    }
  }

  /**
   * 读取相册图片的真实像素宽高（#16）。
   * 依据本机 SDK：@ohos.multimedia.image.d.ts 中 ImageSource.getImageInfo(index?: number): Promise<ImageInfo>，
   * 返回 ImageInfo.size { width, height }。失败返回 undefined（调用方继续导入但状态栏注明未校验比例）。
   */
  private async readImageSize(uri: string): Promise<image.Size | undefined> {
    let file: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(file.fd);
      const info: image.ImageInfo = await source.getImageInfo();
      return info.size;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', `读取截图尺寸失败：code=${err.code} message=${err.message}`, e);
      return undefined;
    } finally {
      if (source !== undefined) {
        try {
          await source.release();
        } catch (e) {
          AppLog.warn('ui', '释放截图 ImageSource 失败', e);
        }
      }
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          AppLog.warn('ui', '关闭截图来源失败', e);
        }
      }
    }
  }

  /** 截图比例异常时的确认弹窗（#16）：取消 = 不导入；仍然导入 = 拷贝进沙箱并加载 */
  private confirmImportBackground(uri: string, dst: string, w: number, h: number, reason: string): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '截图比例和屏幕不一致',
        message: `${reason}。仍然导入会按整屏拉伸显示，映射点可能与游戏内按钮错位；建议重新截一张横屏游戏截图。`,
        autoCancel: false,
        primaryButton: {
          value: '取消',
          action: (): void => {
            this.status = `已取消导入截图（${w}×${h}，比例 ${ratioText(w, h)} 与屏幕不一致）`;
          }
        },
        secondaryButton: {
          value: '仍然导入',
          action: (): void => {
            this.copyAndLoadBackground(uri, dst, w, h);
          }
        }
      });
    } catch (e) {
      this.status = '截图比例确认弹窗打开失败，已取消导入';
      AppLog.warn('ui', '截图比例确认弹窗打开失败', e);
    }
  }

  /**
   * #122A：校验文件能否被解码成 PixelMap（不改任何状态，仅探测），用于导入覆盖前的原子性检查。
   * 复用与 loadBackground 相同的解码路径，确保「校验通过」与「真正加载」判断一致。
   */
  private async validateImageDecodable(path: string): Promise<boolean> {
    let file: fileIo.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      source = image.createImageSource(file.fd);
      const pm: image.PixelMap = await source.createPixelMap();
      await this.releasePixelMap(pm);
      return true;
    } catch (e) {
      AppLog.warn('ui', `校验截图可解码失败：code=${(e as BusinessError).code}`, e);
      return false;
    } finally {
      if (source !== undefined) {
        try {
          await source.release();
        } catch (e) {
          AppLog.warn('ui', '释放校验用 ImageSource 失败', e);
        }
      }
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          AppLog.warn('ui', '关闭校验用文件失败', e);
        }
      }
    }
  }

  /**
   * 把选中的截图拷贝进沙箱并加载为画布背景（Picker URI 只有临时权限，退出后台后失效）。
   * #122A：原子化导入——先拷到临时文件，解码验证通过才 renameSync 覆盖正式文件、再写持久化 key；
   * 验证失败则删除临时文件、保留旧图与旧 key 不动，并给出明确失败原因。之前「先覆盖旧图再解码」
   * 的顺序下，一张坏图会直接冲掉仅有的对齐截图且清空 key，无法恢复。
   */
  private async copyAndLoadBackground(uri: string, dst: string, w: number, h: number): Promise<void> {
    const tmp: string = dst + '.tmp';
    let srcFile: fileIo.File | undefined = undefined;
    try {
      srcFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      fileIo.copyFileSync(srcFile.fd, tmp);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.status = `导入截图失败：code=${err.code} message=${err.message}`;
      AppLog.warn('ui', `拷贝对齐截图到临时文件失败：${err.code}`, e);
      try {
        fileIo.unlinkSync(tmp);
      } catch (e2) {
        // 临时文件可能从未生成；清理失败不影响「保留旧图/旧 key」的结果，仍记录原因
        AppLog.warn('ui', '拷贝失败后清理临时截图失败', e2);
      }
      return;
    } finally {
      if (srcFile !== undefined) {
        try {
          fileIo.closeSync(srcFile);
        } catch (e) {
          AppLog.warn('ui', '关闭截图来源失败', e);
        }
      }
    }
    const decodable: boolean = await this.validateImageDecodable(tmp);
    if (!decodable) {
      try {
        fileIo.unlinkSync(tmp);
      } catch (e) {
        AppLog.warn('ui', '删除校验失败的临时截图失败', e);
      }
      this.status = '导入截图失败：图片无法解码（可能不是受支持的图片格式），原截图已保留';
      AppLog.warn('ui', '导入截图校验未通过，已保留原图/原设置不变');
      return;
    }
    try {
      // renameSync 原子替换：覆盖前旧图仍在磁盘上，失败也不会丢失原文件
      fileIo.renameSync(tmp, dst);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      try {
        fileIo.unlinkSync(tmp);
      } catch (e2) {
        AppLog.warn('ui', '替换失败后清理临时截图失败', e2);
      }
      this.status = `导入截图失败：替换文件失败（code=${err.code}），原截图已保留`;
      AppLog.warn('ui', `原子替换对齐截图失败：${err.code}`, e);
      return;
    }
    this.bgPath = dst;
    SettingsStore.setEditorBgUri(dst, this.bgGameKey());
    await this.loadBackground(dst);
    if (this.bgPixelMap !== undefined) {
      // 新截图默认全不透明并显示：避免沿用上次调低的透明度导致导入后看不见
      this.bgOpacity = 1;
      this.bgVisible = true;
      const shotRatio: string = ratioText(w, h);
      const screenRatio: string = screenRatioText();
      const sizePart: string = w > 0 && h > 0
        ? `${w}×${h}（${w < h ? '竖屏' : '横屏'}，比例 ${shotRatio}${screenRatio.length > 0 ? '；屏幕 ' + screenRatio : ''}）`
        : '（未读取到尺寸，未做比例校验）';
      this.status = `已导入截图 ${sizePart}：现在可以对着游戏画面拖动映射点了`;
    } else {
      // 理论上不会走到这里（上面已校验可解码）；仍兜底给出明确提示而非静默
      this.status = '截图已保存，但读取失败（可能不是图片格式）';
    }
    AppLog.info('ui', `编辑器已导入对齐背景 ${w}×${h}`);
  }

  /** #122D：清除当前游戏的对齐截图——清持久化 key + 文件、重置显隐/透明度，回到首次引导态 */
  private async clearBackground(): Promise<void> {
    // 作废在途的背景加载请求：清除后若旧请求晚到，不得把已清掉的图重新挂回画布
    this.bgLoadSeq += 1;
    // 记录当前实际使用的文件路径（旧版本用旧命名规则导入的图也按真实路径删除）
    const knownPath: string = this.bgPath;
    const old: image.PixelMap | undefined = this.bgPixelMap;
    this.bgPath = '';
    this.bgPixelMap = undefined;
    await this.releasePixelMap(old);
    this.bgOpacity = 1;
    this.bgVisible = true;
    this.bgSliderWidth = EditorPage.TOOLBAR_SLIDER_DEFAULT_VP;
    SettingsStore.setEditorBgUri('', this.bgGameKey());
    const p: string = this.bgFilePath();
    if (p.length > 0) {
      try {
        fileIo.unlinkSync(p);
      } catch (e) {
        AppLog.warn('ui', '删除旧截图失败（可能不存在）', e);
      }
    }
    if (knownPath.length > 0 && knownPath !== p) {
      try {
        fileIo.unlinkSync(knownPath);
      } catch (e) {
        AppLog.warn('ui', '删除旧命名截图失败（可能不存在）', e);
      }
    }
    this.status = '已清除对齐截图';
  }

  /** #122D：工具栏「清除对齐截图」菜单项二次确认（原图不可恢复，避免误触） */
  private confirmClearBackground(): void {
    if (this.bgPixelMap === undefined && this.bgPath.length === 0) {
      this.status = '当前没有对齐截图可清除';
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '清除对齐截图？',
        message: '将清除当前游戏的对齐截图，清除后会回到首次引导提示；可以重新导入。',
        autoCancel: true,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '清除',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.clearBackground();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '清除对齐截图确认弹窗打开失败', e);
    }
  }

  build() {
    NavDestination() {
      // 与安卓一致：整屏就是画布（原版 setContentView(DragViewContainer)，窗口背景是游戏截图）。
      // 控件浮在画布之上，不再用「卡片 + 长列表」式布局。
      Stack({ alignContent: Alignment.TopStart }) {
        this.canvasArea()
        // 原版：工具栏顶部居中、topMargin=100px；同时它就是删除区（拖按键进来松手即删）
        Row() {
          EditorToolbar({
            deviceLabel: this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel
              : (this.snap.capability.label.length > 0 ? this.snap.capability.label : 'K3'),
            dragInProgress: this.dragInProgress,
            showBg: this.bgPixelMap !== undefined,
            bgVisible: this.bgVisible,
            bgOpacity: this.bgOpacity,
            developerMode: this.snap.developerMode,
            usbMode: this.hubSnap.isUsb(),
            toolbarOffsetX: this.toolbarShiftX,
            toolbarOffsetY: this.toolbarShiftY,
            currentSavedName: this.loadedSavedName,
            bgSliderWidth: this.bgSliderWidth,
            hasMouse: this.mapping.mouse !== null,
            canUndo: this.canUndo,
            canRedo: this.canRedo,
            magnetEnabled: this.magnetEnabled,
            callbacks: this.toolbarCb
          })
        }
        // #191：包装 Row 不设宽度 → 自适应工具栏自身宽度（不再 width('100%') 全宽居中）。
        // 全宽包装 + 默认 HitTestMode 会在左右空白处拦住下层画布按键（顶部 Q 拖不动、～ 点不到）。
        // 这里没有用 HitTestMode.None：None 会让「按钮的点击」也继续命中下层按键（拖按钮还可能
        // 把下层按键拖走）。收紧到工具栏实际宽度后：按钮区仍由包装 Row 的默认模式挡住下层
        // （保持改动前语义），工具栏之外的空白区不在包装矩形内 → 触摸测试直接落到 canvasArea。
        // 注意：不能把 .width() 绑到 toolbarWidth——内容变宽（导入截图多出眼睛+滑杆）时旧宽度会
        // 成为测量约束，onWidthChange 永远量不到新宽度（死锁）；故宽度 auto、只用 toolbarWidth 算 x。
        .justifyContent(FlexAlign.Center)
        // #83：工具栏按 AvoidArea 左右内缩（在 toolbarWrapLeft() 里算）；顶部在原 33vp 与
        // 「安全区 + 28vp」取大，避免挖孔/状态栏包住工具栏，也避免与下方状态摘要行叠字
        // 拖动把手移动工具栏：用 position 改变布局位置（而非单纯 translate），设备删除区 onAreaChange 会随之刷新。
        .position({ x: this.toolbarWrapLeft(), y: this.toolbarBaseTop() + this.toolbarShiftY })
        // #86：首次未导入截图时的 3 步对齐卡片（放在面板/浮层之前 → 打开面板时自动被盖住）。
        // 卡片只占中间区域，外层用 HitTestMode.Transparent 让卡片外的点击继续落到画布。
        if (this.guideCardShowing()) {
          Column() {
            EditorGuideCard({
              usbMode: this.hubSnap.isUsb(),
              onPick: (): void => {
                this.importBackground();
              },
              onDismiss: (): void => {
                this.guideDismissed = true;
                this.status = '已关闭对齐引导；需要时可点顶部「导入游戏截图」';
              }
            })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .padding({
            left: this.insetLeft + 12,
            right: this.insetRight + 12,
            top: this.insetTop + 12,
            bottom: this.insetBottom + 12
          })
          .hitTestBehavior(HitTestMode.Transparent)
        }
        // #180：已有控件但没截图 → 不冻结画布，改为底部一条提示条（带导入/关闭）
        if (this.guideBannerShowing()) {
          Row() {
            EditorGuideBanner({
              usbMode: this.hubSnap.isUsb(),
              onPick: (): void => {
                this.importBackground();
              },
              onDismiss: (): void => {
                this.guideDismissed = true;
                this.status = '已关闭对齐引导；需要时可点顶部「导入游戏截图」';
              }
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ left: this.insetLeft + 12, right: this.insetRight + 12 })
          .position({ x: 0, y: this.canvasH - this.insetBottom - 60 })
          // #187（真机验证）：外层 Row 占满全宽，透明区域在 Default 模式会拦截下层按键
          // （左下 Tab 等点不中）。Transparent 让自身/子节点响应的同时不阻塞兄弟节点（画布按键）。
          .hitTestBehavior(HitTestMode.Transparent)
        }
        if (this.panelTab > 0) {
          this.panelOverlay()
        }
        // #82：按键宏整屏面板（独立组件；与 panelTab 互斥，打开前 panelTab 置 0）
        if (this.macroPanelOpen) {
          EditorMacroPanel({
            macros: this.macroSnapshot(),
            bindings: this.macroBindingSnapshot(),
            selMacroId: this.macroSelId,
            captureMacroId: this.macroBindId,
            notice: this.macroNotice,
            pendingKeyLabel: this.macroPendingLabel(),
            tick: this.renderTick,
            actionsRevision: this.macroActionRevision,
            insetLeft: this.insetLeft,
            insetTop: this.insetTop,
            insetRight: this.insetRight,
            insetBottom: this.insetBottom,
            developerMode: this.snap.developerMode,
            macroByteLimit: this.hubSnap.capability.macroByteLimit,
            macroBufferCap: this.hubSnap.capability.macroBufferCap,
            macroSlotLimit: this.macroKeyLimit(),
            callbacks: this.macroCb
          })
            .width('100%')
            .height('100%')
        }
        // 飞行中的按键（面板打开时从画布飞到面板徽标位，「保存」时飞回）；
        // 类型/键名读当前值：面板里切换功能后外观跟着变（安卓 setTheme 同理）
        if (this.flyActive) {
          Stack({ alignContent: Alignment.Center }) {
            Image(this.keyImage(this.currentType()))
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .draggable(false)
            Text(this.keyName(this.currentKeyRaw()))
              // #183：与画布按键节点一致的字号 / 文字阴影（飞行浮层同样是白字叠在 50% 黑底图上）
              .fontSize(11)
              .fontColor(Color.White)
              .fontWeight(FontWeight.Bold)
              .textShadow({ radius: 3, color: $r('app.color.editor_toolbar_bg'), offsetX: 0, offsetY: 1 })
              .maxLines(1)
          }
          .width(EditorPage.KEY_SIZE_VP)
          .height(EditorPage.KEY_SIZE_VP)
          // 落位后隐藏浮层（徽标接手显示同一个按键），否则浮层与徽标两层文字叠影
          .visibility(this.flyLanded ? Visibility.None : Visibility.Visible)
          .position({
            x: this.flyX - EditorPage.KEY_SIZE_VP / 2,
            y: this.flyY - EditorPage.KEY_SIZE_VP / 2
          })
        }
        // 顶部左侧状态（摘要 + 提示）——属性面板打开时隐藏，避免与右侧浮动面板/遮罩叠字。
        if (this.panelTab === 0) {
          Row({ space: 8 }) {
            Text(this.summaryText())
              .fontSize(11)
              .fontColor($r('app.color.editor_text_strong'))
              .hitTestBehavior(HitTestMode.None)
            Text(this.status)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.editor_text_primary'))
              .layoutWeight(1)
              // #183：长状态最多两行，不再一上来就被省略号吞掉
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              // #191：整条状态栏不再拦截画布（见下）；完整状态入口在「保存 / 更多 → 查看状态详情」
              .accessibilityText('状态：' + this.status)
              .hitTestBehavior(HitTestMode.None)
          }
          .width('100%')
          // #83：状态/摘要行按 AvoidArea 左右与顶部内缩
          // #183：固定深色半透明底板，叠在游戏截图上文字不再被 HUD 吞掉
          .backgroundColor($r('app.color.editor_toolbar_bg'))
          .padding({
            left: this.insetLeft + 10,
            right: this.insetRight + 10,
            top: this.insetTop + 6,
            bottom: 6
          })
          // #191：整条状态栏只做展示 → Row 及两个 Text 都设 HitTestMode.None。
          // SDK：None = 自身不响应触摸测试，不阻塞子节点/兄弟节点/祖先节点 → 全宽底板不再
          // 盖死顶部画布按键（如右上角放在状态区下面的「～」）。
          // 原「点状态文字看全文」入口挪到「保存 / 更多 → 查看状态详情」：不在这里放可点小按钮，
          // 否则按钮正好压住右上角的「～」，问题只解决一半。
          .hitTestBehavior(HitTestMode.None)
          // #197：有可见控件压到状态条区域时整条淡出（占位/量高仍在，避免隐藏后测不到高度），
          // 控件移走后再恢复显示。opacity 不改布局，也不会影响已设的 HitTestMode.None。
          .opacity(this.topStatusObscured ? 0 : 1)
          .onAreaChange((_o: Area, n: Area) => {
            // #197（复核 P1）：高度没变也要 refresh——关掉「～」属性面板时该键先被隐藏
            // （topStatusObscured 被算成 false），Row 重新挂载后若只在高度变化时重算会漏掉，
            // 状态条会重新盖住「～」。所以无条件重算（0.5vp 去抖只用于 topStatusHeight 的赋值）。
            const h: number = Number(n.height);
            if (h > 0) {
              if (Math.abs(h - this.topStatusHeight) > 0.5) {
                this.topStatusHeight = h;
              }
              this.refreshTopStatusObscured();
            }
          })
        }
        // #15（独立验收严重项）：写入/读取键盘期间的全屏遮罩，阻断画布手势/工具栏/浮层点击，
        // 避免异步窗口内修改映射（写完后只按写入前捕获的指纹清 dirty，新编辑仍保持未保存）。
        if (this.busy) {
          Column({ space: 10 }) {
            Text('正在与键盘通信…')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.editor_text_primary'))
            Text(this.status)
              .fontSize(11)
              .fontColor($r('app.color.editor_text_soft'))
              .textAlign(TextAlign.Center)
              .padding({ left: 24, right: 24 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.overlay_scrim'))
          .hitTestBehavior(HitTestMode.Block)
          .accessibilityText('正在与键盘通信，请稍候')
          .onClick(() => {
          })
        }
      }
      .width('100%')
      .height('100%')
      // #147：「更多 → 使用帮助」从自建 Stack 蒙层迁移到系统原生半模态 .bindSheet()
      // （自带半模态圆角、跟手下拉关闭、避让底部导航条安全区，过场用系统弹簧曲线）。
      // 不用 $$ 双向绑定（本仓未用过该语法，构建链路未验证）：onDisappear 回调在任何关闭方式
      // （点关闭/下拉/点遮罩）后都会触发，用它同步 helpVisible，等价覆盖官方文档提示的
      // 「非双向绑定时拖拽关闭不会改变 isShow」。
      .bindSheet(this.helpVisible, this.helpSheetBuilder(), {
        height: SheetSize.LARGE,
        backgroundColor: $r('app.color.editor_surface'),
        dragBar: true,
        onDisappear: (): void => {
          this.helpVisible = false;
        }
      })
    }
    // 与安卓一致：真全屏（原版 setContentView(DragViewContainer)，无标题栏），返回键放在顶部浮动条里
    .hideTitleBar(true)
    // #74：切后台/被其它页覆盖而隐藏时也自动存档（安卓在视图隐藏时写 AutoSaved），
    // 避免进程在后头被杀导致未保存修改丢失；仅 dirty 且有内容时写。
    .onHidden(() => {
      this.saveAutoIfDirty();
    })
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    // 每次显示都刷新：连接状态可能变了；预置页「载入到编辑器」的暂存也要在这里消费
    .onShown(() => {
      // 重新显示：恢复处理输入事件（覆盖期间暂停，见 pageCovered）
      this.pageCovered = false;
      // #94（复核 P4）：首页轮询在子页面暂停 → 每次显示补一次 USB 配件检测
      this.hub.refreshUsbAccessory();
      this.hubSnap = this.hub.snapshot();
      this.snap = this.hubSnap.ble;
      this.loadSavedList();
      this.consumePendingPreset();
      this.consumePendingSaved();
      // 覆盖期间可能清过按下态/面板态（如去设备测试返回）：把按键/摇杆/子触点/方向/视角视图状态对齐当前模型与页面状态
      this.syncKeyStates();
      this.syncMotionStates();
      this.syncSubPointStates();
      this.syncDirectionStates();
      this.syncMouseStates();
      // #197（复核 P1）：onShown 只 sync 不 touch，这里补一次状态条遮挡重算
      this.refreshTopStatusObscured();
      // #83：导航返回 / 从其它页面回到编辑器后补读一次避让区（旋转后可能已变）
      if (this.avoidWin !== undefined) {
        this.refreshAvoidAreas(this.avoidWin);
      }
      // #94：引用计数令牌。每次重新显示幂等 acquire（已在 aboutToAppear 持有时不会重复加）。
      // 从 InputPage 返回时 Editor 的令牌一直未释放，Input 的 release 归零不了计数 → 不会发 HID(0)。
      this.enterConfigMode();
    })
    // 系统返回键：有未保存修改时二次确认「放弃修改？」。
    // 依据本机 SDK：NavDestination.onBackPressed(callback: () => boolean)，返回 true 拦截默认返回、false 走默认 pop。
    .onBackPressed(() => {
      // #86：帮助浮层最上层，返回键先关帮助
      if (this.helpVisible) {
        this.helpVisible = false;
        return true;
      }
      // #60：先退面板/浮层这一层，再走 busy/dirty 的退出确认。
      // #82：宏面板最上层；捕获中先取消捕获，再按返回才关闭面板
      if (this.macroPanelOpen) {
        if (this.macroBindId > 0) {
          this.macroBindId = 0;
          this.macroNotice = '已取消按键捕获';
          this.touch();
          return true;
        }
        this.closeMacroPanel();
        return true;
      }
      if (this.panelTab === 4 || this.panelTab === 5) {
        this.panelTab = 0;
        this.touch();
        return true;
      }
      if (this.panelTab === 1) {
        this.closeCfgPanel();
        return true;
      }
      // #15：写入/读取键盘期间禁止离开（异步窗口内的退出会让写入结果与页面生命周期错位）
      if (this.busy) {
        this.status = '正在与键盘通信，请稍候再离开';
        return true;
      }
      if (!this.isDirty()) {
        return false;
      }
      this.requestClose();
      return true;
    })
    .backgroundColor(Color.Black)
  }

  /** 摘要文字：读一次 renderTick 让 ArkUI 把它算作依赖，否则加/删按键后不会刷新 */
  private summaryText(): string {
    const tick: number = this.renderTick;
    return tick >= 0 ? EditCodec.summary(this.mapping) : '';
  }

  // ---------------- 工具栏（1:1 对齐安卓 KeysMapToolBar） ----------------
  // 依据：layout-land/keys_map_main_ios_ui.xml —— 横向排列，依次为
  //   dev_denoter(设备图标) / add_special_key(添加按键) / select_data(切换数据)
  //   / macro_function(按键宏) / more_function(更多) / exit_btn(关闭)
  // 位置：DragViewContainer.java:525-528 —— leftMargin 居中、topMargin=100px
  // 「添加按键」菜单 = 手柄方向键 / 键鼠方向键；「更多」菜单 = 保存到外设（A/M 空间）/ 恢复默认 / 保存到本地 / 查看包名比例

  /** 绑定顶部工具栏回调（#17 拆分：EditorToolbar 只发事件，业务仍在 EditorPage） */
  private bindToolbarCallbacks(): void {
    const cb: EditorToolbarCallbacks = this.toolbarCb;
    cb.onAreaChange = (n: Area): void => {
      this.recordDelZone(n);
    };
    cb.onToolbarOffset = (x: number, y: number): void => {
      this.moveToolbarTo(x, y);
    };
    cb.onToolbarReset = (): void => {
      this.moveToolbarTo(0, 0);
    };
    cb.onWidthChange = (w: number): void => {
      if (!(w > 0)) {
        return;
      }
      this.toolbarWidth = w;
      const usableW: number = Math.max(0, this.canvasW - this.insetLeft - this.insetRight);
      if (w > usableW + 0.5 && this.bgSliderWidth > EditorPage.TOOLBAR_SLIDER_MIN_VP) {
        // #95：窄横屏导入截图后多出眼睛+滑杆可能超过可用安全宽度 → 自适应缩窄滑杆
        const next: number = Math.max(EditorPage.TOOLBAR_SLIDER_MIN_VP,
          this.bgSliderWidth - Math.ceil(w - usableW));
        if (next !== this.bgSliderWidth) {
          AppLog.info('ui', `工具栏宽 ${w} 超出可用宽 ${usableW}：透明度滑杆缩窄到 ${next}vp`);
          this.bgSliderWidth = next;
          return;
        }
      }
      // 工具栏宽度变化后旧偏移可能越界 → 按新宽度 + 安全区立即夹紧
      this.moveToolbarTo(this.toolbarShiftX, this.toolbarShiftY);
    };
    cb.onUndo = (): void => {
      this.undo();
    };
    cb.onRedo = (): void => {
      this.redo();
    };
    cb.onAddStandbyKey = (): void => {
      if (this.blockedByGuideCard()) {
        return;
      }
      this.addStandbyKey();
    };
    cb.onAddKbm = (): void => {
      if (this.blockedByGuideCard()) {
        return;
      }
      this.addSpecialKey('kbm');
    };
    cb.onAddGamepad = (): void => {
      if (this.blockedByGuideCard()) {
        return;
      }
      this.addSpecialKey('gamepad');
    };
    cb.onAddMotion = (): void => {
      if (this.blockedByGuideCard()) {
        return;
      }
      this.addMotion();
    };
    cb.onAddMouse = (): void => {
      if (this.blockedByGuideCard()) {
        return;
      }
      // #121B：菜单文案按 hasMouse 切换「添加」/「移除（需确认）」；toggleMouse 的裸删除语义
      // 不再被这个入口触发，避免「添加视角」按钮实际上执行的是删除。
      if (this.mapping.mouse !== null) {
        this.confirmRemoveMouse();
      } else {
        this.addMouseOnly();
      }
    };
    cb.onSwitchData = (): void => {
      this.panelTab = 4;
      this.touch();
    };
    cb.onMacro = (): void => {
      // #82：打开按键宏面板（宏库/动作编辑/type23 绑定；保存到外设时写 0x2100）
      this.openMacroPanel();
    };
    cb.onSaveExternal = (slot: number): void => {
      this.confirmWrite(slot);
    };
    cb.onRestoreDefault = (): void => {
      this.confirmRestoreDefault();
    };
    cb.onSaveLocal = (): void => {
      this.panelTab = 5;
      this.touch();
    };
    cb.onSaveCurrentArchive = (): void => {
      this.quickSaveLoadedArchive();
    };
    cb.onRestoreAuto = (): void => {
      this.restoreAutoSave();
    };
    cb.onGameName = (): void => {
      this.openGameNameDialog();
    };
    cb.onShowPkgInfo = (): void => {
      const d: display.Display = display.getDefaultDisplaySync();
      // 原版格式 pkg_and_ratio：「包名：%s,分辨率比例：%s」
      this.status = '包名：' + (this.mapping.game.length > 0 ? this.mapping.game : '未设置') +
        ',分辨率比例：' + d.width + '×' + d.height;
    };
    cb.onImportBg = (): void => {
      this.importBackground();
    };
    cb.onClearBg = (): void => {
      this.confirmClearBackground();
    };
    cb.onHelp = (): void => {
      this.helpVisible = true;
    };
    cb.onDemo = (): void => {
      this.demoKeyPress();
    };
    cb.onToggleBg = (): void => {
      this.bgVisible = !this.bgVisible;
    };
    cb.onBgOpacityChange = (v: number): void => {
      this.bgOpacity = v;
    };
    cb.onClose = (): void => {
      this.requestClose();
    };
    // #192：工具栏菜单「拖动磁吸」开关
    cb.onToggleMagnet = (): void => {
      this.toggleDragMagnet();
    };
    // #191：状态栏不再整条可点 → 完整状态查看入口移到「保存 / 更多 → 查看状态详情」
    cb.onShowStatus = (): void => {
      this.showStatusDialog();
    };
  }

  /** 分身渲染用：按 uid 取键名 */
  private ctrlKeyByUid(uid: string): number {
    const c: EditControl | null = EditCodec.findControl(this.mapping, uid);
    return c === null ? 0 : c.keyRaw;
  }

  // ---------------- 画布子触点手势（由 view/EditorSubPointNode.ets 回调，按稳定 uid 查当前状态/模型） ----------------

  private subPointStateOf(uid: string): EditorSubPointState | null {
    const st: EditorSubPointState | undefined = this.subPointStatesById.get(uid);
    return st === undefined ? null : st;
  }

  /** 按子触点视图状态定位当前母键控件；分身点下标越界/母键已删时返回 null */
  private subPointCtrlOf(st: EditorSubPointState): EditControl | null {
    const c: EditControl | null = EditCodec.findControl(this.mapping, st.ctrlUid);
    if (c === null) {
      return null;
    }
    if (!st.blue && (st.pointIndex < 0 || st.pointIndex >= c.points.length)) {
      return null;
    }
    return c;
  }

  /** 点分身/松开点 = 打开母键的设置面板（原版 Container.c():250-253 把 Divide 转成 parent 再开面板） */
  private onSubPointTap(uid: string): void {
    const st: EditorSubPointState | null = this.subPointStateOf(uid);
    if (st === null) {
      return;
    }
    const c: EditControl | null = this.subPointCtrlOf(st);
    if (c === null) {
      return;
    }
    // #97：与主按键点击走同一入口（清面板定时器 + 飞入徽标位 + 隐藏画布按键的动画状态机）
    this.openKeyConfig(c);
  }

  private onSubPointPanStart(uid: string): void {
    this.dragInProgress = true;
    this.dragUid = uid;
    this.dragLastOffsetX = 0;
    this.dragLastOffsetY = 0;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    const st: EditorSubPointState | null = this.subPointStateOf(uid);
    if (st === null) {
      return;
    }
    const c: EditControl | null = this.subPointCtrlOf(st);
    if (c === null) {
      return;
    }
    // #147：按「拖动结束」粒度压入撤销快照（在真正移动之前，undo 一次即可回到拖动前位置）
    this.pushUndoSnapshot();
    if (st.blue) {
      this.dragBaseX = c.endX;
      this.dragBaseY = c.endY;
    } else {
      this.dragBaseX = c.points[st.pointIndex].x;
      this.dragBaseY = c.points[st.pointIndex].y;
    }
  }

  private onSubPointPanUpdate(uid: string, offsetX: number, offsetY: number): void {
    if (this.dragUid !== uid) {
      return;
    }
    const st: EditorSubPointState | null = this.subPointStateOf(uid);
    if (st === null) {
      return;
    }
    const c: EditControl | null = this.subPointCtrlOf(st);
    if (c === null) {
      return;
    }
    const nx: number = this.clamp(this.dragBaseX + this.vpToDesignX(offsetX), 0, EditorPage.DESIGN_W);
    const ny: number = this.clamp(this.dragBaseY + this.vpToDesignY(offsetY), 0, EditorPage.DESIGN_H);
    if (st.blue) {
      c.endX = nx;
      c.endY = ny;
    } else {
      c.points[st.pointIndex].x = nx;
      c.points[st.pointIndex].y = ny;
    }
    this.dragLastOffsetX = offsetX;
    this.dragLastOffsetY = offsetY;
    // #175：子触点拖拽 move 只增量同步它自己的 vp 坐标 + （type10 时）归属连线
    this.syncDraggedSubPointState(st, c);
    this.refreshTopStatusObscured(); // #197：实时重算顶部状态条
  }

  private onSubPointPanCancel(uid: string): void {
    this.dragInProgress = false;
    this.dragUid = '';
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    this.touch();
  }

  private onSubPointPanEnd(uid: string): void {
    this.dragInProgress = false;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #175：结束做全量同步兜底（拖拽中只做了增量同步）
    this.touch();
    // 拖到删除图标上删子点（原实现用闭包里的 sp.x/y；这里按稳定 uid 取当前模型/状态，语义一致且不怕重建）
    if (this.dragUid !== uid) {
      return;
    }
    const st: EditorSubPointState | null = this.subPointStateOf(uid);
    if (st === null) {
      return;
    }
    const c: EditControl | null = this.subPointCtrlOf(st);
    if (c === null) {
      return;
    }
    const x: number = st.blue ? c.endX : c.points[st.pointIndex].x;
    const y: number = st.blue ? c.endY : c.points[st.pointIndex].y;
    const nx: number = this.toVpX(x);
    const ny: number = this.toVpY(y);
    if (this.delW > 0 && nx >= this.delX && nx <= this.delX + this.delW &&
      ny >= this.delY && ny <= this.delY + this.delH) {
      this.removeSubPointByState(st, c);
    }
  }

  /** 点分身点删除（DOC_OF_KEY_DIVIDE「点击分身即可删除分身」）；蓝点删除=摘掉第二触点恢复普通点击 */
  private removeSubPointByState(st: EditorSubPointState, c: EditControl): void {
    if (st.blue) {
      c.type = XyOp.TYPE_NORMAL;
      c.endX = 0;
      c.endY = 0;
      this.touch();
      this.status = '已删除松开点，控件恢复为普通点击';
      return;
    }
    const j: number = st.pointIndex;
    if (j < 0 || j >= c.points.length) {
      return;
    }
    const rest: Array<XyPoint> = c.points.slice(0, j).concat(c.points.slice(j + 1));
    c.points = rest;
    if (rest.length === 0) {
      // 分身删空后若仍保留 type8，母键 Visibility.None 且 validate 报错，画布上再也选不到它；
      // 按原版「分身点即母键的触点」语义退回普通点击，保证可见/可删/可保存（Issue #39）。
      c.type = XyOp.TYPE_NORMAL;
      c.points = [];
      this.touch();
      this.status = '分身已删空，控件恢复为普通点击';
      return;
    }
    this.touch();
    this.status = '已删除分身 ' + (j + 1) + '（剩 ' + rest.length + ' 个）';
  }

  /**
   * 底部「载入」（LoadDataPanel 回调）：按选中的条目类型执行（读取外设 / 载入存档 / 导入预置）。
   * #15：载入会替换当前编辑内容，若存在未保存修改先二次确认「放弃修改？」；取消则保持浮层与当前内容不变。
   */
  private doLoadSelection(kind: number, selName: string): void {
    if (kind === 0) {
      this.status = '先在上面选一个要载入的条目';
      return;
    }
    if (!this.isDirty()) {
      this.performLoadSelection(kind, selName);
      return;
    }
    this.askDiscardChanges('载入会替换当前未保存的编辑内容，确定放弃修改吗？', () => {
      this.performLoadSelection(kind, selName);
    }, () => {
      this.status = '已取消载入：保留当前编辑内容';
    });
  }

  /** 真正执行载入（dirty 确认之后 / 无未保存修改时）；kind/selName 由 LoadDataPanel 传入 */
  private performLoadSelection(kind: number, selName: string): void {
    if (kind === 1) {
      this.readToEditor(XyConst.SLOT_A);
      this.panelTab = 0;
      return;
    }
    if (kind === 2) {
      // #80：M 空间可读取进编辑器并保留来源槽位（slot=2）；写回目标由「保存到外设」的 A/M 入口决定
      this.readToEditor(XyConst.SLOT_M);
      this.panelTab = 0;
      return;
    }
    if (kind === 3) {
      this.doLoad(selName);
      this.panelTab = 0;
      return;
    }
    if (kind === 4) {
      const i: number = this.presetNames.indexOf(selName);
      if (i >= 0) {
        this.presetIndex = i;
        this.importPreset();
      }
      this.panelTab = 0;
    }
  }

  /** 「添加按键」按机型分档（Issue #24）：1/3/6=键鼠方向键；2/4/5=手柄方向键；8=Xmax 菜单为空 */
  private addSpecialKey(kind: string): void {
    const t: number = this.hubSnap.type >= 0 ? this.hubSnap.type : this.mapping.deviceType;
    if (t === 8) {
      this.status = 'Xmax 不支持添加方向键（原版「添加按键」菜单为空）';
      showToast(this.getUIContext(), this.status);
      return;
    }
    if (kind === 'kbm') {
      if (t === 2 || t === 4 || t === 5) {
        this.status = '该机型是手柄布局，请使用手柄方向键';
        showToast(this.getUIContext(), this.status);
        return;
      }
      this.addDirection();
      return;
    }
    // 手柄方向键
    if (t === 1 || t === 3 || t === 6) {
      this.status = '该机型是键鼠布局，请使用键鼠方向键';
      showToast(this.getUIContext(), this.status);
      return;
    }
    this.status = '手柄方向键布局本版暂未提供（当前只实现键鼠方向键）';
    showToast(this.getUIContext(), this.status);
  }

  /** 原版「添加按键 → 方向键」：添加一个方向盘控件（ACA 编码的口径） */
  private addDirection(): void {
    if (this.mapping.direction === null) {
      // #147：增删控件类操作——压入撤销快照
      this.pushUndoSnapshot();
      this.mapping.direction = this.buildDirection();
      this.selectedUid = EditConst.UID_DIRECTION;
      // 添加后不自动打开设置面板（与添加普通按键一致：先拖到位置，点它再改设置）
      this.panelTab = 0;
      this.touch();
      this.status = '已添加方向盘：拖到游戏里的移动摇杆位置';
    } else {
      this.status = '已经有方向盘了';
    }
  }
  /**
   * #200：添加「待设置键（?）」——占位按键，放到画布上后按任意键就会变成那个键。
   * 相当于安卓的 DragViewCurrent 问号键：找不到的特殊键（如 ～）用它添加。
   * @param designX 可选落点（画布设计坐标）；缺省用空闲落点（从中间开始错开）
   */
  private addStandbyKey(designX: number = -1, designY: number = -1): void {
    const existing: EditControl | null = this.findStandbyControl();
    if (existing !== null) {
      // 已有一个「?」：再次添加不重复，把已有的选中即可
      this.selectedUid = existing.uid;
      this.touch();
      this.status = '已有一个待设置键（?）：按任意键就会变成那个键';
      return;
    }
    let x: number = designX;
    let y: number = designY;
    if (x < 0 || y < 0) {
      const pos: Array<number> = this.nextNewControlCenter();
      x = pos[0];
      y = pos[1];
    }
    this.pushUndoSnapshot();
    const c: EditControl = EditCodec.addControl(this.mapping, XyOp.TYPE_NORMAL,
      this.clamp(x, 0, EditorPage.DESIGN_W), this.clamp(y, 0, EditorPage.DESIGN_H));
    c.keyRaw = 0; // 未绑定 → 画布显示「?」，等待按一个键来定
    c.label = '?';
    this.selectedUid = c.uid;
    this.panelTab = 0;
    this.touch();
    this.status = '已添加待设置键「?」：按一下键盘/鼠标上的键，它就会变成那个键';
  }

  /**
   * #200：画布空白处点一下 → 在那里放一个待设置键「?」（安卓 DragViewContainer.onTouchEvent 同款）。
   * 已有「?」时把已有的挪到点击位置。只在无浮层时生效。
   */
  private onCanvasBlankTap(ev: ClickEvent): void {
    if (this.panelTab !== 0 || this.guideCardShowing() || this.busy || this.helpVisible) {
      return;
    }
    const x: number = this.vpToDesignX(ev.x);
    const y: number = this.vpToDesignY(ev.y);
    const existing: EditControl | null = this.findStandbyControl();
    if (existing !== null) {
      // 复核：移动「?」也要先压撤销快照（与添加/绑定一致，可撤销）
      this.pushUndoSnapshot();
      existing.x = this.clamp(x, 0, EditorPage.DESIGN_W);
      existing.y = this.clamp(y, 0, EditorPage.DESIGN_H);
      this.selectedUid = existing.uid;
      this.touch();
      this.status = '待设置键（?）已移到这里：按一下键盘/鼠标键，它就会变成那个键';
      return;
    }
    this.addStandbyKey(x, y);
  }

  // ---------------- 浮动面板（属性 / 列表 / 存档） ----------------

  /**
   * 设置面板容器：本应用重做为右侧浮动两栏（原版 DragViewConfigContainer 为整屏 FrameLayout，300ms 淡入）；
   * panelTab=4 为「切换数据」独立浮层组件、panelTab=5 为「保存到本地」独立浮层组件
   * （原版 DragViewLoadContainer / DragViewSaveContainer：编辑器内浮层，不是独立页面）。
   */
  @Builder
  panelOverlay(): void {
    if (this.panelTab === 4) {
      // 淡入过渡保留在条件分支的顶层节点（原 savePanel/loadPanel 根节点上的 transition）；
      // 浮层内部 UI/状态已收归 LoadDataPanel / SaveDataPanel。
      Column() {
        LoadDataPanel({
          savedList: this.savedList,
          presetNames: this.presetNames,
          loadedFrom: this.loadedFrom,
          canReadDevice: this.hubSnap.capability.canReadback,
          insetLeft: this.insetLeft,
          insetTop: this.insetTop,
          insetRight: this.insetRight,
          insetBottom: this.insetBottom,
          onClose: (): void => {
            this.panelTab = 0;
          },
          onLoad: (kind: number, selName: string): void => {
            this.doLoadSelection(kind, selName);
          }
        })
          .width('100%')
          .height('100%')
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY.animation({ duration: 300 }))
    } else if (this.panelTab === 5) {
      Column() {
        SaveDataPanel({
          savedList: this.savedList,
          initialDesc: this.mapping.desc,
          defaultName: this.defaultSaveName(),
          initialName: this.loadedSavedName,
          insetLeft: this.insetLeft,
          insetTop: this.insetTop,
          insetRight: this.insetRight,
          insetBottom: this.insetBottom,
          onClose: (): void => {
            this.panelTab = 0;
          },
          onSave: (name: string, desc: string): string => {
            return this.doSaveDialog(name, desc);
          },
          onDelete: (name: string): void => {
            // #26：删除本地存档先二次确认，防误触直接落盘删除
            try {
              this.getUIContext().showAlertDialog({
                title: '删除本地存档？',
                message: `将删除「${name}」，删除后无法恢复。`,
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
                    if (EditStore.remove(name)) {
                      // #157（复核 P1）：EditorPage 的存档删除入口也会删到 DeviceHub 的自动副本，
                      // 必须同样清掉指向它的镜像指针，否则「微调当前键位」仍会去加载已删文件。
                      SettingsStore.clearDeviceMirrorPointers(name);
                    }
                    this.loadSavedList();
                    this.status = '已删除存档：' + name;
                  }
                }
              });
            } catch (e) {
              AppLog.warn('ui', '删除存档确认弹窗打开失败', e);
            }
          },
          onSelect: (name: string): void => {
            this.status = '已选中存档：' + name;
          }
        })
          .width('100%')
          .height('100%')
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY.animation({ duration: 300 }))
    } else {
      Column() {
        // 设置面板已迁至 view/EditorConfigPanel.ets（#17）：全局 @Builder 只收一个对象字面量参数
        // （官方刷新规则：按引用传递仅单参数且直接传对象字面量时生效），因此这里把会变化的数据
        // 全部现算后传入；写操作/业务动作经 this.panelHost 回调交回本页。
        // 每个字段的读取都会登记 @State/renderTick 依赖，值变化即触发面板刷新。
        EditorConfigPanel({
          host: this.panelHost,
          insetLeft: this.insetLeft,
          insetTop: this.insetTop,
          insetRight: this.insetRight,
          insetBottom: this.insetBottom,
          funcName: this.cfgFuncName(),
          items: this.cfgItems(),
          selKey: this.cfgSelKey(),
          hasCurrent: this.current() !== null,
          currentType: this.currentType(),
          badgeKeyRaw: this.renderTick >= 0 ? this.currentKeyRaw() : 0,
          badgeOpacity: this.flyActive && !this.flyLanded ? 0 : 1,
          badgeIconKind: this.cfgBadgeIconKind(),
          doc: this.cfgDoc(),
          positionText: this.cfgPositionText(),
          isDirection: this.isDirectionSelected(),
          isMotion: this.isMotionSelected(),
          isMouse: this.isMouseSelected(),
          unsupportedType: this.cfgUnsupportedType(),
          // #117：门控已改为 walkKey>0；UI 显示值须与之一致，不能再用裸 walkOn 字段造成假状态
          // （关掉再开会复活旧 walkKey 的问题正是源于此）。
          walkOn: this.renderTick >= 0 && this.mapping.direction !== null &&
            this.mapping.direction.walkKey > 0,
          walkKeyLabel: this.keyName(this.mapping.direction !== null ? this.mapping.direction.walkKey : 0),
          walkKeyCapturing: this.dirWalkCapture,
          dirUpName: this.dirUpName(),
          dirDownName: this.dirDownName(),
          dirLeftName: this.dirLeftName(),
          dirRightName: this.dirRightName(),
          dirCaptureSlot: this.dirCaptureSlot,
          dirHint: this.dirHint,
          lockOn: this.lockUiOn || this.selLockRun() > 0,
          lockKeyLabel: this.keyName(this.selLockRun()),
          lockCapture: this.lockCapture,
          moveSpeed: this.cfgMoveSpeed(),
          upmouse: this.currentUpmouse(),
          freqDisplay: this.renderTick >= 0 && this.cfgFreq() >= 1 ? this.cfgFreq() : 5,
          supportLevel: this.cfgSupportLevel,
          supportValue: this.cfgSupportValue(),
          supportValues: this.cfgSupportValues(),
          repeatCapture: this.repeatCapture,
          repeatSwitchLabel: this.cfgRepeatSwitchText(),
          pointCount: this.currentPointCount(),
          supportsMouseProtect: this.supportsMouseProtect(),
          developerMode: this.snap.developerMode,
          standbyKey: this.isStandbySelected()
        })
      }
      .width('100%')
      .height('100%')
    }
  }

  /** 自动编号的默认名：扫描已有「默认数据(N)」取 N 最大值 +1（原版 DragViewSaveContainer.a(list)） */
  private defaultSaveName(): string {
    const base: string = '默认数据';
    let maxN: number = 0;
    for (let i = 0; i < this.savedList.length; i++) {
      const t: string = this.savedList[i].title;
      if (t.startsWith(base + '(') && t.endsWith(')')) {
        const n: number = parseInt(t.substring(base.length + 1, t.length - 1), 10);
        if (!isNaN(n) && n > maxN) {
          maxN = n;
        }
      }
    }
    return base + '(' + (maxN + 1) + ')';
  }

  /**
   * 浮层「保存」（SaveDataPanel 回调）：名称留空用默认名；写入 title/desc 后存本地（原版 type=5 事件的落库语义）。
   * #123A：返回空串=成功，非空=错误原因，交给面板内 @State errorText 显示（面板全屏/浮层时 EditorPage
   * 的状态行不可见，仅靠 this.status 用户看不到）。失败前会把 title/desc 还原，不污染 live mapping、
   * 也不会让一份干净的映射被错误标记为「未保存修改」。
   */
  private doSaveDialog(rawName: string, desc: string): string {
    const trimmed: string = rawName.trim();
    const name: string = trimmed.length > 0 ? trimmed : this.defaultSaveName();
    if (!EditStore.isValidName(name)) {
      const err: string = '这个名字不能用，别包含 / \\ .. 等符号';
      this.status = err;
      return err;
    }
    // #173：名字已存在且不是当前进入时的存档 → 覆盖前二次确认，避免从列表选别的存档后一键静默覆盖。
    // 面板是同步回调（errorText 直接取返回值），这里先不落盘、也不关面板，确认后再调用 commitSaveDialog。
    if (name !== this.loadedSavedName && EditStore.load(name) !== null) {
      this.confirmOverwriteSave(name, desc);
      return '';
    }
    return this.commitSaveDialog(name, desc);
  }

  /** #173：「覆盖已有存档？」确认——取消 = primaryButton（默认 Enter 安全），覆盖 = secondaryButton（危险色） */
  private confirmOverwriteSave(name: string, desc: string): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '覆盖已有存档？',
        message: `本地已经有同名存档「${name}」，保存会覆盖它原来的内容，且无法恢复。` +
          '如果想保留原存档，请先返回改一个新名字再保存。',
        autoCancel: true,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '覆盖保存',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            const err: string = this.commitSaveDialog(name, desc);
            if (err.length > 0) {
              // 面板内 errorText 只能接同步返回值；确认后异步落盘失败改用 toast，避免静默无反馈
              showToast(this.getUIContext(), err, AppConst.TOAST_LONG_MS);
            }
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '覆盖存档确认弹窗打开失败', e);
    }
  }

  /** 真正落盘（#173 从 doSaveDialog 抽出，供「覆盖保存」确认后复用）；返回空串=成功，非空=错误原因 */
  private commitSaveDialog(name: string, desc: string): string {
    const prevTitle: string = this.mapping.title;
    const prevDesc: string = this.mapping.desc;
    this.mapping.title = name;
    this.mapping.desc = desc;
    const ok: boolean = EditStore.save(name, this.mapping);
    if (ok) {
      this.loadSavedList();
      this.panelTab = 0;
      // 保存到本地成功 = 当前内容已落盘，刷新未保存基线（#15）；「当前」来源随之变为该存档（独立验收低-6）
      this.loadedFrom = name;
      this.loadedSavedName = name;
      this.markClean();
      EditStore.clearAuto();
      // iOS 原文提醒：保存到本地 ≠ 写入键盘，还要「保存到键盘」才会生效
      this.status = '已保存到本地：' + name + (desc.length > 0 ? '（' + desc + '）' : '') +
        '。修改完成后，记得应用到键盘哦';
      return '';
    }
    // 保存失败：还原 title/desc（不留下未确认的草稿，也不让干净映射被误标为 dirty）
    this.mapping.title = prevTitle;
    this.mapping.desc = prevDesc;
    const err: string = '保存失败';
    this.status = err;
    return err;
  }

  /**
   * #93：菜单「保存当前存档（覆盖 xxx）」→ 把当前修改写回进入编辑器时的本地存档。
   * 与「保存到本地」不同：不弹面板、不要求重新输入名字，避免改完副本后只能另存成新的「默认数据(N)」。
   */
  private quickSaveLoadedArchive(): void {
    const name: string = this.loadedSavedName;
    if (name.length === 0) {
      this.status = '当前不是从本地存档进入的，没有可覆盖的存档';
      return;
    }
    if (EditStore.load(name) === null) {
      this.loadedSavedName = '';
      this.status = `原存档「${name}」已不存在，请用「保存到本地」另存一份`;
      return;
    }
    this.doSaveDialog(name, this.mapping.desc);
  }

  // ---------------- 画布 ----------------

  @Builder
  canvasArea(): void {
    Stack() {      // 底色（没有截图时可见）
      Column() {
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.editor_surface'))
      // #200：点空白处 = 放一个待设置键「?」（按任意键后变成那个键，安卓同款）
      .onClick((ev: ClickEvent): void => {
        this.onCanvasBlankTap(ev);
      })

      // 游戏截图铺满整屏（ImageFit.Fill 与安卓「窗口背景=截图」一致；#16：显隐开关 + 透明度滑杆，
      // 默认 1 即原图。无截图或手动隐藏时露出底色）
      if (this.bgPixelMap !== undefined && this.bgVisible) {
        Image(this.bgPixelMap)
          .width('100%')
          .height('100%')
          .opacity(this.bgOpacity)
          .objectFit(ImageFit.Fill)
          .draggable(false)
          .interpolation(ImageInterpolation.High)
          // #200：有截图时空白处是这张图 → 同样把点击交给「放待设置键」
          .onClick((ev: ClickEvent): void => {
            this.onCanvasBlankTap(ev);
          })
      } else if (this.bgPixelMap === undefined && !this.hasCanvasContent() && !this.guideCardVisible()) {
        Text('请在键盘上按一个键，画面上会出现对应的按键\n把它拖到游戏里的按钮位置，再点它可以改功能')
          .fontSize(12)
          .fontColor($r('app.color.editor_text_tertiary'))
          .textAlign(TextAlign.Center)
      }

      // ---- 方向盘 / 摇杆 / 视角：外观取安卓原图 ----
      // 背景 = drag_item_key_r_bg.xml（半透明黑圆 + 1dp 白色虚线描边），
      // 图标 = DragViewDor/DragViewMouse 的 getTheme().m（icon_shangxiazuoyou_gao / icon_shubiao），
      // 摇杆 = DragViewMotion 的 rs_mode_normal（右摇杆）/ ls_mode_normal（左摇杆）

      // #147/#193：一键两击「松」点归属虚线（type8 分身不画）+ 拖拽磁吸参考线——
      // 画在所有可交互节点之下（最底层），不拦截手势（EditorLineLayer 内部 hitTestBehavior(HitTestMode.None)）。
      EditorLineLayer({ lines: this.mergedCanvasLines })
        .width('100%')
        .height('100%')

      // 方向盘（DragViewDor：背景 r_bg + 四方向箭头图标）
      // #17：单例节点抽到 view/EditorDirectionNode.ets（@Observed/@ObjectLink）；是否显示由 directionPresent
      // 控制（原实现 direction===null 时不渲染），位置/尺寸由 syncDirectionStates() 字段级同步，不依赖 renderTick。
      if (this.directionPresent) {
        EditorDirectionNode({
          state: this.directionState,
          onTapDirection: (): void => {
            this.onDirectionTap();
          },
          onDirectionPanStart: (): void => {
            this.onDirectionPanStart();
          },
          onDirectionPanUpdate: (offsetX: number, offsetY: number): void => {
            this.onDirectionPanUpdate(offsetX, offsetY);
          },
          onDirectionPanCancel: (): void => {
            this.onDirectionPanCancel();
          },
          onDirectionPanEnd: (): void => {
            this.onDirectionPanEnd();
          },
          onDirectionPinchStart: (): void => {
            this.onDirectionPinchStart();
          },
          onDirectionPinchUpdate: (scale: number): void => {
            this.onDirectionPinchUpdate(scale);
          }
        })
      }

      // 摇杆（DragViewMotion：背景 r_bg + rs_mode_normal 右摇杆 / ls_mode_normal 左摇杆）
      // #33/#39：ForEach 只用稳定实例 id（st.mid），节点见 view/EditorMotionNode.ets；
      // 位置/尺寸/图标由 syncMotionStates() 写入 @Observed 字段，其余摇杆节点不重建。
      ForEach(this.motionStates, (st: EditorMotionState) => {
        EditorMotionNode({
          state: st,
          onTapMotion: (mid: string): void => {
            this.onMotionTap(mid);
          },
          onMotionPanStart: (mid: string): void => {
            this.onMotionPanStart(mid);
          },
          onMotionPanUpdate: (mid: string, offsetX: number, offsetY: number): void => {
            this.onMotionPanUpdate(mid, offsetX, offsetY);
          },
          onMotionPanCancel: (mid: string): void => {
            this.onMotionPanCancel(mid);
          },
          onMotionPanEnd: (mid: string): void => {
            this.onMotionPanEnd(mid);
          },
          onMotionPinchStart: (mid: string): void => {
            this.onMotionPinchStart(mid);
          },
          onMotionPinchUpdate: (mid: string, scale: number): void => {
            this.onMotionPinchUpdate(mid, scale);
          }
        })
      }, (st: EditorMotionState) => st.mid)

      // 视角（DragViewMouse：背景 r_bg + icon_shubiao）
      // #17：单例节点抽到 view/EditorMouseNode.ets（@Observed/@ObjectLink）；是否显示由 mousePresent
      // 控制（原实现 mouse===null 时不渲染），位置由 syncMouseStates() 字段级同步，不依赖 renderTick。
      if (this.mousePresent) {
        EditorMouseNode({
          state: this.mouseState,
          onTapMouse: (): void => {
            this.onMouseTap();
          },
          onMousePanStart: (): void => {
            this.onMousePanStart();
          },
          onMousePanUpdate: (offsetX: number, offsetY: number): void => {
            this.onMousePanUpdate(offsetX, offsetY);
          },
          onMousePanCancel: (): void => {
            this.onMousePanCancel();
          },
          onMousePanEnd: (): void => {
            this.onMousePanEnd();
          }
        })
      }

      // 控件 —— 1:1 对应安卓 drag_item_view.xml：
      //   圆形背景图按类型取（DragViewKey.java getTheme().l）+ 居中单行键名
      //   安卓只有一行键名；此前的「类型名 + 键名」两行是自己加的，已去掉
      // #33/#39：ForEach 只用稳定 key = uid，单键渲染/手势在 view/EditorKeyNode.ets；
      // 拖拽/面板改值时由 syncKeyStates() 更新 @Observed 字段，仅对应子组件局部刷新。
      ForEach(this.keyStates, (st: EditorKeyState) => {
        EditorKeyNode({
          state: st,
          onTapKey: (uid: string): void => {
            this.onKeyTap(uid);
          },
          onKeyPanStart: (uid: string): void => {
            this.onKeyDragStart(uid);
          },
          onKeyPanUpdate: (uid: string, offsetX: number, offsetY: number): void => {
            this.onKeyDragUpdate(uid, offsetX, offsetY);
          },
          onKeyPanCancel: (uid: string): void => {
            this.onKeyDragCancel(uid);
          },
          onKeyPanEnd: (uid: string): void => {
            this.onKeyDragEnd(uid);
          }
        })
      }, (st: EditorKeyState) => st.uid)

      // ---- 子触点 ----
      // #63：本段位于按键 ForEach 之后 → 后渲染在上层；type10 初始蓝点与母键同心时仍可见/可拖。
      // 分身模式（type 8）按原版 DragViewContainer.java:1501-1527：
      //   每个 point 渲染一个完整按键外观的分身（DragViewKeyDivide 与母键同款），母键隐藏
      //   （:1525 setVisibility(8)）；分身可拖、点击删除该分身（DOC_OF_KEY_DIVIDE）。
      // 一键两击（type 10）：主键=按下点，蓝色第二触点=松开点（官方文案「按红区松蓝区」），
      //   母键不隐藏，两个点都在。
      // #33/#39：ForEach 只用稳定 uid（SubPointCollector 按底层对象引用分配），key 不再含坐标/renderTick；
      // 节点见 view/EditorSubPointNode.ets，位置/标签由 syncSubPointStates() 写入 @Observed 字段。
      ForEach(this.subPointStates, (st: EditorSubPointState) => {
        EditorSubPointNode({
          state: st,
          onTapSubPoint: (uid: string): void => {
            this.onSubPointTap(uid);
          },
          onSubPanStart: (uid: string): void => {
            this.onSubPointPanStart(uid);
          },
          onSubPanUpdate: (uid: string, offsetX: number, offsetY: number): void => {
            this.onSubPointPanUpdate(uid, offsetX, offsetY);
          },
          onSubPanCancel: (uid: string): void => {
            this.onSubPointPanCancel(uid);
          },
          onSubPanEnd: (uid: string): void => {
            this.onSubPointPanEnd(uid);
          }
        })
      }, (st: EditorSubPointState) => st.uid)

    }
    .width('100%')
    .height('100%')
    // #86 修复（中-4）：引导卡打开时冻结画布子树交互，点/拖卡片正文不会再落到下层画布/按键
    .enabled(!this.guideCardShowing())
    .onAreaChange((oldArea: Area, newArea: Area) => {
      const prevW: number = this.canvasW;
      const prevH: number = this.canvasH;
      this.canvasW = Number(newArea.width);
      this.canvasH = Number(newArea.height);
      if (prevW !== this.canvasW || prevH !== this.canvasH) {
        // 窗口尺寸变化后旧偏移可能落到屏外，复位到顶部居中。
        this.toolbarShiftX = 0;
        this.toolbarShiftY = 0;
        // 新画布尺寸重新给滑杆默认宽度，onWidthChange 再按需缩窄。
        this.bgSliderWidth = EditorPage.TOOLBAR_SLIDER_DEFAULT_VP;
      }
      // #39：记录画布全局原点，删除区（工具栏全局坐标）与控件（画布局部坐标）统一换算
      this.recordCanvasOrigin(newArea);
      // 画布尺寸变化后按键/摇杆/子触点/方向/视角的 vp 坐标要重算（换算在父页，子组件只读 vpX/vpY）
      this.syncKeyStates();
      this.syncMotionStates();
      this.syncSubPointStates();
      this.syncDirectionStates();
      this.syncMouseStates();
      // #175：画布尺寸变了，归属连线的 vp 端点也要重算（内容没变时 syncLinkLines 会跳过）
      this.syncLinkLines();
      // #197：画布尺寸变了，控件坐标/状态条高度都可能变 → 重算是否要淡出状态条
      this.refreshTopStatusObscured();
    })
  }

  // ---------------- 设置面板（1:1 对齐安卓 DragViewConfigContainer） ----------------
  // 依据：layout-land/drag_view_config.xml —— 左右两栏（原版整屏高；本应用重做为右侧浮窗）：
  //   左栏：顶部 80dp「按键图标 + 功能名」，下方 RecyclerView 设置项列表（每行 40dp，点击切换）
  //   右栏：类型名(drag_config_state) + 说明(drag_config_stv_doc) + 专属控件容器(drag_config_fl_container)
  //         + 底部按钮(drag_config_back)
  // 触发（DragViewConfigContainer.java:307-330）：被点的按键飞到左上角（300ms 动画）后面板淡入
  // #17：面板 UI 与头部徽标已迁至 view/EditorConfigPanel.ets；本页只保留只读数据计算
  // （cfgKind/cfgItems/cfgSel/cfgFuncName/cfgDoc 等）、动作回调绑定（bindPanelHost）与关闭流程。

  /**
   * 绑定设置面板动作回调（#17 拆分：EditorConfigPanel 只发事件，业务逻辑仍在 EditorPage）。
   * 只读显示值不在回调里算：它们由 panelOverlay() 现算后作为单个对象字面量传给 @Builder，
   * 这样状态依赖由父页 build 登记、面板才能按官方规则刷新。
   */
  private bindPanelHost(): void {
    const h: EditorConfigPanelHost = this.panelHost;
    h.onCfgItem = (key: string): void => {
      this.onCfgItem(key);
    };
    h.onBadgeArea = (n: Area): void => {
      // 记录徽标中心（vp，全局坐标）——飞行动画的落点（不再写死坐标）
      this.badgeCX = n.globalPosition.x as number + (n.width as number) / 2;
      this.badgeCY = n.globalPosition.y as number + (n.height as number) / 2;
    };
    h.onCloseCfgPanel = (): void => {
      this.closeCfgPanel();
    };
    h.onWalkOnChange = (on: boolean): void => {
      if (this.mapping.direction === null) {
        return;
      }
      if (on) {
        // #117：门控已改为 walkKey>0，开关打开本身不再直接写出脏尾；真正置位靠「设置静步键」捕获，
        // 这里直接引导用户进入捕获（避免「开关看起来开了但其实没有键」的假状态）。
        this.startWalkKeyCapture();
      } else {
        // #181：关闭静步会清 walkKey/walkOn → 修改映射前压撤销快照
        if (this.mapping.direction.walkKey !== 0 || this.mapping.direction.walkOn !== 0) {
          this.pushUndoSnapshot();
        }
        this.mapping.direction.walkOn = 0;
        this.mapping.direction.walkKey = 0;
        this.capturing = false;
        this.dirWalkCapture = false;
        this.dirHint = '';
        this.touch();
      }
    };
    h.onWalkKeyCapture = (): void => {
      this.startWalkKeyCapture();
    };
    h.onDirCapture = (slot: number): void => {
      this.startDirKeyCapture(slot);
    };
    h.onLockToggle = (on: boolean): void => {
      if (on) {
        this.lockUiOn = true;
      } else {
        this.lockUiOn = false;
        this.setMotionLockRun(0);
        this.lockCapture = false;
      }
    };
    h.onLockCapture = (): void => {
      // 进入疾跑锁定键捕获：先退出其它等待捕获态，避免同一按键被两个分支争抢
      this.repeatCapture = false;
      this.capturing = false;
      this.dirCaptureSlot = -1;
      this.dirWalkCapture = false;
      this.dirHint = '';
      this.lockCapture = true;
      this.status = '请按设备按键，作为疾跑锁定触发键';
    };
    h.onMoveSpeedChange = (v: number, mode: number): void => {
      if (this.mapping.mouse !== null) {
        // #181：滑杆一次连续拖动只压一个快照（Begin/首个变化压，End 收尾）
        this.noteSliderUndo(mode, this.mapping.mouse.moveSpeed !== v);
        this.mapping.mouse.moveSpeed = v;
        this.touch();
      }
    };
    h.onUpmouse = (v: number): void => {
      this.setUpmouse(v);
    };
    h.onFreqChange = (v: number, mode: number): void => {
      const c: EditControl | null = this.current();
      if (c !== null) {
        this.noteSliderUndo(mode, c.freq !== v);
        c.freq = v;
        this.touch();
      }
    };
    // #199：辅助射击（type20）——「配置 1..4」切当前档（纯界面态，不改 mapping）
    h.onSupportLevel = (level: number): void => {
      const lv: number = level < 0 ? 0 : (level >= SUPPORT_LEVEL_COUNT ? SUPPORT_LEVEL_COUNT - 1 : level);
      if (this.cfgSupportLevel !== lv) {
        this.cfgSupportLevel = lv;
        this.touch();
      }
    };
    // #199：辅助射击力度滑杆：写 support[1..4]，一次连续拖动只压一个撤销快照（#181 noteSliderUndo）
    h.onSupportChange = (v: number, mode: number): void => {
      const c: EditControl | null = this.current();
      if (c === null) {
        return;
      }
      const lv: number = this.cfgSupportLevel >= 0 && this.cfgSupportLevel < SUPPORT_LEVEL_COUNT
        ? this.cfgSupportLevel : 0;
      const next: number = v < SUPPORT_MIN ? SUPPORT_MIN : (v > SUPPORT_MAX ? SUPPORT_MAX : Math.round(v));
      this.noteSliderUndo(mode, supportValueAt(c, lv) !== next);
      setSupportValueAt(c, lv, next);
      this.touch();
    };
    h.onToggleRepeatCapture = (): void => {
      // 原版 key_repeat_tips_input：「点击键鼠/手柄输入按键」，进入等待按键
      this.repeatCapture = !this.repeatCapture;
      if (this.repeatCapture) {
        // 进入开关键捕获：退出其它捕获态（#61/#62）
        this.lockCapture = false;
        this.capturing = false;
        this.dirCaptureSlot = -1;
        this.dirWalkCapture = false;
        this.dirHint = '';
      }
      this.touch();
      this.status = this.repeatCapture ? '点击键鼠/手柄输入按键' : '';
    };
    h.onResetRepeatSwitch = (): void => {
      // 原版 sbtn_assist_clear（文案 keys_map_btn_reset「恢复默认」）：
      // 把全局开关键清回未设置。写映射对象的 repeatSwitch，编码器读的正是这个字段。
      // #181：修改 mapping 前压撤销快照
      this.pushUndoSnapshot();
      this.mapping.repeatSwitch = 0;
      this.mapping.repeatSwitchDevice = -1;
      this.repeatCapture = false;
      this.touch();
    };
    h.onPointCount = (count: number): void => {
      this.setPointCount(count);
    };
  }

  /**
   * 设置面板徽标的图标类别（方向盘 / 左右摇杆 / 视角）。
   * 读 renderTick：选中摇杆、motionId 等字段变化时徽标要重算（原 badgeIcon() 同样读它）。
   */
  private cfgBadgeIconKind(): number {
    const tick: number = this.renderTick;
    if (tick >= 0 && this.isMotionSelected()) {
      const m: XyMotion | null = this.selMotion();
      return m !== null && m.motionId === 1 ? EditorBadgeIcon.MOTION_LEFT : EditorBadgeIcon.MOTION_RIGHT;
    }
    if (tick >= 0 && this.isMouseSelected()) {
      return EditorBadgeIcon.MOUSE;
    }
    return EditorBadgeIcon.DIRECTION;
  }

  /**
   * 首次打开属性面板时徽标尚未 onAreaChange，按右侧浮动面板的几何预算落点，避免仍飞向旧整屏左上角：
   * 面板宽 min(76%, 860vp)、左栏 25%、内边距 5+安全区、徽标 40vp 在左栏头部右侧。
   */
  private cfgBadgeFallbackX(): number {
    const padL: number = EDITOR_CONFIG_PANEL_LEFT_PAD;
    const padR: number = this.insetRight + 5;
    const panelW: number = Math.min(this.canvasW * 0.76, 860);
    const innerW: number = Math.max(0, panelW - padL - padR);
    return Math.max(0, this.canvasW - panelW + padL + innerW * 0.25 - 24);
  }

  private cfgBadgeFallbackY(): number {
    // 左栏头部 Row 固定高 80vp，徽标 40vp 在垂直方向居中 → 中心为面板顶 + 内边距 + 40vp。
    return this.insetTop + 5 + 40;
  }

  /** 点按键：按键飞到面板左上角徽标位（300ms，DragViewConfigContainer.h():307-330）后面板淡入 */
  private openKeyConfig(ctrl: EditControl): void {
    if (this.flyActive) {
      return;
    }
    // #68C：重新打开面板前清掉上一轮残留的飞入落位/关闭定时器（避免旧回调改新状态）
    this.clearPanelTimers();
    const cx: number = this.toVpX(ctrl.x);
    const cy: number = this.toVpY(ctrl.y);
    this.flyFromX = cx;
    this.flyFromY = cy;
    this.flyX = cx;
    this.flyY = cy;
    this.flyLanded = false;
    this.flyActive = true;
    this.selectedUid = ctrl.uid;
    this.cfgSupportLevel = 0; // #199：每次打开属性面板从「配置 1」开始编辑力度
    this.panelTab = 1;
    this.touch();
    this.getUIContext().animateTo({ duration: 300 }, () => {
      // 徽标位中心：徽标实际位置由设置面板徽标的 onAreaChange 实时采集（view/EditorConfigPanel.ets，
      // 经 panelHost.onBadgeArea 写回 badgeCX/badgeCY）；首次打开尚未采集时按右侧浮动面板几何兜底。
      this.flyX = this.badgeCX > 0 ? this.badgeCX : this.cfgBadgeFallbackX();
      this.flyY = this.badgeCY > 0 ? this.badgeCY : this.cfgBadgeFallbackY();
    });
    this.flyTimer = setTimeout(() => {
      this.flyTimer = -1;
      this.flyLanded = true;
    }, 320);
  }

  /** 「保存」：按键飞回画布原位（i():337-341）、面板淡出（:343-349） */
  private closeCfgPanel(): void {
    // 已进入关闭动画：忽略重复调用（连点「保存」/返回键），避免旧定时器覆盖新状态
    if (this.closeTimer !== -1) {
      return;
    }
    // 独立验收中-3：关闭面板时清掉所有「等待按键捕获」状态；否则下一次按键会在面板外
    // 写入 repeatSwitch/lockRun/方向键，或下次打开面板时被残留捕获吞掉。
    this.capturing = false;
    this.repeatCapture = false;
    this.lockCapture = false;
    this.lockUiOn = false;
    this.dirCaptureSlot = -1;
    this.dirWalkCapture = false;
    this.dirHint = '';
    // #68C：关闭前清掉飞入落位定时器，避免它晚到把 flyLanded 又置 true
    this.clearPanelTimers();
    if (this.flyActive) {
      // 浮层重新接管显示（徽标隐藏），从徽标位飞回画布
      this.flyLanded = false;
      this.getUIContext().animateTo({ duration: 300 }, () => {
        this.flyX = this.flyFromX;
        this.flyY = this.flyFromY;
      });
      this.closeTimer = setTimeout(() => {
        this.closeTimer = -1;
        this.flyActive = false;
        this.panelTab = 0;
        // 面板关闭后选中按键恢复显示/缩放（hidden/selected 是 @Observed 字段，需显式同步）
        this.syncKeyStates();
        // #197（复核 P1）：关闭面板后该键不再 hidden，要重算状态条遮挡，否则又会盖住「～」
        this.refreshTopStatusObscured();
      }, 310);
    } else {
      this.panelTab = 0;
      this.syncKeyStates();
      // #197（复核 P1）：同上（无飞入动画分支）
      this.refreshTopStatusObscured();
    }
  }

  
  /**
   * 当前设置项类别（决定左栏功能项列表与说明文档）：方向盘 / 摇杆 / 视角 / 普通按键。
   * 分支逻辑已迁至 editor/EditorConfigTable.ets 的 cfgKindBySelection（纯函数）；
   * 原版 DragViewConfigContainer.java:379-544 按 instanceof 分支：Key / Motion / Mouse / Dor。
   */
  private cfgKind(): number {
    return cfgKindBySelection(this.selectedUid, this.mapping.direction !== null,
      this.mapping.motions.length > 0, this.mapping.mouse !== null);
  }

  /** #199：鼠标键是否显示「按键宏」项（Android：USB 且固件 ≥8.11 才显示） */
  private mouseMacroAllowed(): boolean {
    return DeviceHub.usbMacroMouseAllowed(this.hubSnap);
  }

  /** 左栏「功能项」列表（纯表在 editor/EditorConfigTable.ets；#199 起按当前 keyCode 动态生成） */
  private cfgItems(): Array<CfgItem> {
    const tick: number = this.renderTick; // 建立 @State 依赖：切换功能后面板整体重算
    return tick >= 0
      ? cfgItemsByKind(this.cfgKind(), this.currentKeyRaw(), this.mouseMacroAllowed(), this.currentType())
      : cfgItemsByKind(CfgKind.KEY);
  }

  /** 选中项的索引（按当前 KeyBean.type 映射到功能项，映射关系取 acj.c(int)） */
  private cfgSelIndex(): number {
    return cfgSelIndexByKind(this.cfgKind(), this.currentType(), this.currentKeyRaw(),
      this.mouseMacroAllowed());
  }

  /** 当前选中的功能项索引（-1 = 当前 type 未在左栏功能项里映射，见 #120） */
  private cfgSel(): number {
    return this.cfgSelIndex();
  }

  /** #120：左栏没有高亮项时（未映射类型）的安全 key；selKey 传空串，面板不会误高亮任何项 */
  private cfgSelKey(): string {
    const items: Array<CfgItem> = this.cfgItems();
    const sel: number = this.cfgSel();
    return sel >= 0 && sel < items.length ? items[sel].key : '';
  }

  /**
   * 功能名（原版 drag_config_state_func）。
   * #120：type 未被左栏任何功能项映射时（如回读/导入的 type3 MOBA、type20 辅助射击），
   * 不能再落到 items[0]（会显示成「普通点击」）——用 EditCodec.typeName(type) 显示真实类型名。
   */
  private cfgFuncName(): string {
    if (this.isStandbySelected()) {
      return '待设置键';
    }
    const items: Array<CfgItem> = this.cfgItems();
    const sel: number = this.cfgSel();
    if (sel < 0 || sel >= items.length) {
      return this.hasCurrent() ? EditCodec.typeName(this.currentType()) : '';
    }
    return items[sel].label;
  }

  /** #120：当前 type 是否未被左栏任何功能项映射（面板需显示只读提示，点击任何项先确认） */
  private cfgUnsupportedType(): boolean {
    return this.hasCurrent() && this.cfgSel() < 0;
  }

  private hasCurrent(): boolean {
    return this.current() !== null;
  }

  /** #200：当前选中的是否「待设置键（?）」——keyRaw=0 的占位键，按任意键后变成那个键 */
  private isStandbySelected(): boolean {
    const c: EditControl | null = this.current();
    return c !== null && c.keyRaw === 0;
  }

  /** #200：画布上是否已有待设置键（keyRaw=0 的占位键） */
  private findStandbyControl(): EditControl | null {
    const controls: Array<EditControl> = this.mapping.controls;
    for (let i = 0; i < controls.length; i++) {
      if (controls[i].keyRaw === 0) {
        return controls[i];
      }
    }
    return null;
  }

  /** 说明文字（原版 drag_config_stv_doc；纯文案表在 editor/EditorConfigTable.ets） */
  private cfgDoc(): string {
    const tick: number = this.renderTick; // 建立 @State 依赖
    if (tick < 0) {
      return '';
    }
    // #200：待设置键（问号键）的专属说明
    if (this.isStandbySelected()) {
      return '待设置键（问号键）：按键盘或鼠标任意一个键，这个「?」就会变成那个键——' +
        '找不到的特殊键（比如 ～）就用它添加。放好后按一个键即可。';
    }
    // #120：未映射类型给出明确的只读提示，而不是落到 sel=0 的「普通点击」说明文字
    if (this.cfgUnsupportedType()) {
      return `当前类型为「${EditCodec.typeName(this.currentType())}」，该功能面板暂未开放，请勿改类型。`;
    }
    return cfgDocByKindAndSel(this.cfgKind(), this.cfgSel(), this.currentKeyRaw(),
      this.mouseMacroAllowed(), this.currentType());
  }

  /** 属性面板摘要用的虚拟画布坐标（设计单位，不是设备写入坐标）。 */
  private cfgPositionText(): string {
    const tick: number = this.renderTick;
    const c: EditControl | null = this.current();
    return tick < 0 || c === null ? '' : `X ${Math.round(c.x)} · Y ${Math.round(c.y)}`;
  }

  /** #199：辅助射击当前编辑档（cfgSupportLevel 0..3）的力度值（面板滑杆用） */
  private cfgSupportValue(): number {
    const tick: number = this.renderTick;
    const c: EditControl | null = this.current();
    if (tick < 0 || c === null) {
      return 0;
    }
    const lv: number = this.cfgSupportLevel >= 0 && this.cfgSupportLevel < SUPPORT_LEVEL_COUNT
      ? this.cfgSupportLevel : 0;
    return supportValueAt(c, lv);
  }

  /** #199：type20 的 4 档力度快照（面板「当前 4 档」摘要用；不直接暴露模型数组） */
  private cfgSupportValues(): Array<number> {
    const tick: number = this.renderTick;
    const c: EditControl | null = this.current();
    if (tick < 0 || c === null) {
      const zeros: Array<number> = [];
      for (let i = 0; i < SUPPORT_LEVEL_COUNT; i++) {
        zeros.push(0);
      }
      return zeros;
    }
    return supportValuesOf(c);
  }

  /**
   * 点左栏功能项 = 把该键切换为对应 KeyBean.type。
   * 对应关系以「该面板打开后最终写入的 type」为准（面板类自己的 j()/a() 会 setType）：
   *   普通点击(19)→1；按下点击(16)→17；按下抬起点击(21, DoubleClickUtman)→10；
   *   连续点击(23, RepeatUtman)→7（a(z2) 里 setType(7)，RepeatUtman.java:128-142）；
   *   分身模式(24, DivideUtman)→8（j() 里 setType(8)，DivideUtman.java:53-60）；
   *   吃鸡视角(20)→13；按键宏(27)→23
   * 注意：acj.c(int) 的 3→24 / 8→21 是「type→面板」映射，3/8 不是最终落库的 type，别照它写注释。
   */
  private onCfgItem(key: string): void {
    // #62：切换功能项时清掉所有「等待按键捕获」状态（连续点击开关键/疾跑锁定键/方向键/重绑定），
    // 否则旧捕获分支会吞掉下一次按键并改写全局开关键或方向键。
    if (this.repeatCapture || this.lockCapture || this.capturing || this.dirCaptureSlot >= 0) {
      this.repeatCapture = false;
      this.lockCapture = false;
      this.capturing = false;
      this.dirCaptureSlot = -1;
      this.dirWalkCapture = false;
      this.dirHint = '';
      this.touch();
    }
    const c: EditControl | null = this.current();
    if (c === null) {
      return;
    }
    // UI 面板项索引（逍遥模式 acj.b(type) = 19/16/21/23/24/20/27）与写入设备的 KeyBean.type
    // 是**两套值**：点击面板项后要按下面这张表转成设备认识的 type（各 *Utman 配置类的 setType 实测）：
    //   19 普通点击 → 1      （DragViewConfigKeyNormalUtman:221 setType(1)）
    //   16 按下点击 → 17     （DragViewConfigKeyPressClick setType(17)）
    //   21 按下抬起点击 → 10 （DragViewConfigKeyDoubleClickUtman setType(10)）
    //   23 连续点击 → 7      （DragViewConfigKeyRepeatUtman setType(7)）
    //   24 分身模式 → 8      （DragViewConfigKeyDivideUtman:57 setType(8)）
    //   20 吃鸡视角 → 13     （DragViewConfigKeyLocalMUtman setType(13)）
    //   27 按键宏   → 23     （DragViewConfigKeyRecordMacroUtman2 setType(23)；#82 起通过宏面板绑定后才置 23）
    // acd.java 的主循环直接用 next.getType() 判断（case 1/10/17/20/…），没有归一化步骤，
    // 所以写进设备的必须是右列那套值。
    // #82 按键宏：不再门禁关闭；保留原版固件/数量门禁（DragViewConfigContainer.java:185-201），
    // 通过后打开宏面板（不立即把 c.type 置 23：等用户把某个宏真正绑定到该键时才改，
    // 避免出现无 macroId / 无动作的「空壳」type23）。
    if (key === '27') {
      this.openMacroForControl(c);
      return;
    }
    // #120：当前 type 未被任何左栏功能项映射（如回读的辅助射击/MOBA）时，点击任意项不能再静默
    // 覆盖成该项——先弹确认，说清楚会把原类型改掉；确认后才按原逻辑切换，取消则保持原类型不变。
    if (this.cfgUnsupportedType()) {
      const fromName: string = EditCodec.typeName(c.type);
      const items: Array<CfgItem> = this.cfgItems();
      let toLabel: string = '';
      for (let i = 0; i < items.length; i++) {
        if (items[i].key === key) {
          toLabel = items[i].label;
        }
      }
      try {
        this.getUIContext().showAlertDialog({
          title: '更改控件类型？',
          message: `当前类型「${fromName}」暂未开放专属设置面板。继续会把它改为「${toLabel}」，` +
            '原有的专属设置（如有）会丢失。确定继续吗？',
          autoCancel: true,
          primaryButton: {
            value: '取消',
            action: (): void => {
            }
          },
          secondaryButton: {
            value: '确定更改',
            fontColor: $r('app.color.danger'),
            action: (): void => {
              this.applyCfgItemType(c, key);
            }
          }
        });
      } catch (e) {
        AppLog.warn('ui', '更改控件类型确认弹窗打开失败', e);
      }
      return;
    }
    this.applyCfgItemType(c, key);
  }

  /** #120：真正把左栏功能项 key 对应的设备 type 写入控件（从 onCfgItem 抽出，供确认后复用） */
  private applyCfgItemType(c: EditControl, key: string): void {
    // #199：按功能项 key 查 type —— 鼠标键的动态列表多/少一项，旧「按下标查 CFG_ITEM_TYPES」会错位
    const newType: number = cfgTypeByItemKey(key);
    if (newType < 0) {
      return;
    }
    // #181：改类型会改 c.type 及旧类型专属字段 → 修改前压一次撤销快照
    this.pushUndoSnapshot();
    const oldType: number = c.type;
    c.type = newType;
    // #97：切换控件类型时清掉「旧类型专属」脏字段（此前残留会随映射一起落盘 JSON）。
    // #199：support1..4 是 type20 的 4 档力度（abw.e() 取第一个 type20 写 0x2011），
    // 不在此清理；切走再切回来仍保留用户调过的力度。
    if (oldType !== c.type) {
      if (c.type !== XyOp.TYPE_MACRO_UTMAN) {
        c.macroId = 0;
        c.macroValid = false;
        c.macroIndex = -1;
      }
      if (c.type !== XyOp.TYPE_MUTIPOINT) {
        c.points = [];
      }
      if (c.type !== XyOp.TYPE_DOUBLE_POINT) {
        c.endX = 0;
        c.endY = 0;
      }
    }
    // 切到分身模式：分身点用主键坐标初始化（安卓 DivideUtman.d(int):176 就是
    // points.add(new PointBeanPercent(getX(), getY()))，所以多个分身初始完全重叠，
    // 原版也如此、靠用户拖动分开）。下面给出提示，避免用户以为只生成了一个。
    if (c.type === XyOp.TYPE_MUTIPOINT && c.points.length < 2) {
      this.initDividePoints(c, 2);
    }
    // #12：切到连续点击（type7）时若 freq 未设（<=0）置默认 5
    // （DragViewConfigKeyRepeatUtman.java:27 q=5、:135-137 `freq == 0 → setFreq(q)`）
    if (c.type === XyOp.TYPE_AUTO_CLICK && c.freq <= 0) {
      c.freq = EditorPage.REPEAT_FREQ_DEFAULT;
    }
    // #12：切到一键两击（type10）时松开点每次重置为按下点（DoubleClickUtman.java:189-191
    // setEndX(getX())/setEndY(getY())；去掉此前错误的 +400 设计像素偏移——这是**写入设备的协议
    // 字段初值**，必须和安卓完全一致，不能凭直觉加偏移）。
    // #147：在此基础上叠加一个**编辑器 UI 专属**的初始错开（画布最终落盘的仍是用户实际拖到的
    // endX/endY，这里只是给一个比「完全同心」更易发现的初值，任何坐标本身对协议都合法，
    // 不是编码逻辑变化，不碰 protocol/）；避免新手找不到「松」点。
    if (c.type === XyOp.TYPE_DOUBLE_POINT) {
      c.endX = this.clamp(c.x + this.staggerDx(c.x, 0), 0, EditorPage.DESIGN_W);
      c.endY = this.clamp(c.y + this.staggerDy(c.y, 0), 0, EditorPage.DESIGN_H);
    }
    // #199：切到辅助射击（type20）
    let supportAdopted: boolean = false;
    if (c.type === XyOp.TYPE_FIREKEY_SUPPORT) {
      // 4 档全 0 时沿用设备页已读到的 4 档力度（snap.xyRecoilParam 形如 "12 13 1E 07"）；
      // 已有力度（回读/导入/刚调过）保持原值不动。
      // #199 复核 6：只在当前确实是已连接且有逍遥数据的 BLE 设备时带入——断连/切 USB 后
      // snap.xyRecoilParam 可能残留上一台设备的值，不能拿来填新配置。
      const recoilHex: string = this.hubSnap.isBle() && this.snap.connected && this.snap.xyAvailable
        ? this.snap.xyRecoilParam : '';
      supportAdopted = adoptRecoilSupportIfEmpty(c, recoilHex);
      // 连点速度未设（<=0）给默认 5（DragViewConfigKeyShotAssistUtman 的 freq 滑杆 1..10）
      if (c.freq <= 0) {
        c.freq = SHOT_ASSIST_FREQ_DEFAULT;
      }
      if (oldType !== c.type) {
        this.cfgSupportLevel = 0;
      }
    }
    this.touch();
    const label: string = EditCodec.typeName(c.type);
    if (c.type === XyOp.TYPE_MUTIPOINT) {
      this.status = '已切换为：' + label + '（' + c.points.length +
        ' 个分身已在主键附近错开，可分别拖动调整）';
    } else if (c.type === XyOp.TYPE_FIREKEY_SUPPORT) {
      this.status = supportAdopted
        ? '已切换为：辅助射击（压枪），已带入设备当前 4 档力度；右侧可调「配置 1~4」，保存到键盘后生效。'
        : '已切换为：辅助射击（压枪）；右侧「配置 1~4」选档并拖「力度」0–100，保存到键盘后生效；' +
          '游戏内 Win / Ctrl + 1~4 切换。';
    } else {
      this.status = '已切换为：' + label;
    }
  }

  // ---------------- #82 按键宏（宏库 / type23 绑定 / 0x2100 下发） ----------------

  /** 按键宏门禁（对齐 DragViewConfigContainer.java:185-201）：空串 = 通过 */
  private macroGateMessage(c: EditControl): string {
    const utman: boolean = this.mapping.strategyCode === EditorPage.STRATEGY_UTMAN ||
      this.mapping.strategyCode === EditorPage.STRATEGY_UTMAN_COMPAT;
    if (utman && this.isFirmwareBelowMacroMin()) {
      return '该功能需要升级固件到 8.2.846 或以上的版本，请先升级固件。';
    }
    if (c.type !== XyOp.TYPE_MACRO_UTMAN && this.countMacroControls() >= this.macroKeyLimit()) {
      return `当前宏按键数量已达上限（最多 ${this.macroKeyLimit()} 个），无法设置更多宏按键，请删除一些宏按键再设置`;
    }
    return '';
  }

  /** 设置面板「按键宏」入口：通过门禁后打开宏面板（先用宏面板绑定，再改 type=23） */
  private openMacroForControl(c: EditControl): void {
    const blocked: string = this.macroGateMessage(c);
    if (blocked.length > 0) {
      this.macroBlocked(blocked);
      return;
    }
    this.selectedUid = c.uid;
    if (c.type === XyOp.TYPE_MACRO_UTMAN && c.macroId > 0) {
      this.macroSelId = c.macroId;
    }
    this.openMacroPanel();
    this.macroNotice = c.type === XyOp.TYPE_MACRO_UTMAN
      ? '该按键已是按键宏：可重新绑定到其它宏，或点「解绑」改回普通点击'
      : '请选择/新建一个宏，再点「绑定到当前按键」；也可点「绑定按键」后按一下物理键';
    this.touch();
  }

  /** 打开按键宏面板（清掉其它捕获态/设置面板；与 panelTab 互斥） */
  private openMacroPanel(): void {
    this.clearPanelTimers();
    this.macroBindId = 0;
    this.capturing = false;
    this.repeatCapture = false;
    this.lockCapture = false;
    this.lockUiOn = false;
    this.dirCaptureSlot = -1;
    this.dirWalkCapture = false;
    this.dirHint = '';
    this.flyActive = false;
    this.flyLanded = false;
    this.panelTab = 0;
    if (MacroStore.findMacroIndex(this.mapping.macros, this.macroSelId) < 0) {
      this.macroSelId = this.mapping.macros.length > 0 ? this.mapping.macros[0].macroId : 0;
    }
    this.macroNotice = '';
    this.macroPanelOpen = true;
    this.touch();
  }

  private closeMacroPanel(): void {
    this.macroPanelOpen = false;
    this.macroBindId = 0;
    this.macroNotice = '';
    this.syncKeyStates();
    this.touch();
  }

  /** 父页 build 现算：宏库快照（深拷贝，@Prop 才看得到嵌套字段变化；面板不直接改模型） */
  private macroSnapshot(): Array<MacroDef> {
    const tick: number = this.renderTick;
    return tick >= 0 ? MacroStore.cloneMacros(this.mapping.macros) : [];
  }

  /** 父页 build 现算：type23 按键绑定展示列表 */
  private macroBindingSnapshot(): Array<MacroBindingInfo> {
    const tick: number = this.renderTick;
    return tick >= 0 ? MacroStore.bindingInfos(this.mapping, this.macroKeyLimit()) : [];
  }

  /** #96：按键宏数量上限按设备能力（BLE 5 槽 / USB 10 槽），未连接回落 BLE 上限。 */
  private macroKeyLimit(): number {
    const lim: number = this.hubSnap.capability.macroSlotLimit;
    return lim > 0 ? lim : EditorPage.MACRO_KEY_LIMIT;
  }

  /** 「绑定到当前按键」按钮文案：当前选中的画布按键名（空 = 不显示按钮） */
  private macroPendingLabel(): string {
    const c: EditControl | null = this.current();
    if (c === null || c.keyRaw === 0) {
      return '';
    }
    return this.keyName(c.keyRaw);
  }

  private bindMacroCallbacks(): void {
    const cb: EditorMacroPanelCallbacks = this.macroCb;
    cb.onClose = (): void => {
      this.closeMacroPanel();
    };
    cb.onSelectMacro = (macroId: number): void => {
      this.macroSelId = macroId;
      this.macroBindId = 0;
      this.touch();
    };
    cb.onAddMacro = (): void => {
      // #181：新增宏也属于 mapping 修改（撤销可回到新增前）
      this.pushUndoSnapshot();
      const m: MacroDef = MacroStore.addMacro(this.mapping.macros);
      this.macroSelId = m.macroId;
      this.macroNotice = `已新建「${m.name}」：添加点击/滑动动作并绑定按键后才会下发`;
      this.touch();
    };
    cb.onDeleteMacro = (macroId: number): void => {
      const idx: number = MacroStore.findMacroIndex(this.mapping.macros, macroId);
      if (idx < 0) {
        return;
      }
      // #181：删除宏（含解绑引用它的按键）前压撤销快照
      this.pushUndoSnapshot();
      // 删宏同时把引用它的 type23 按键改回普通点击（否则留下无宏可用的死键）
      let unbound: number = 0;
      const cs: Array<EditControl> = this.mapping.controls;
      for (let i = 0; i < cs.length; i++) {
        if (cs[i].type === XyOp.TYPE_MACRO_UTMAN && cs[i].macroId === macroId) {
          cs[i].type = XyOp.TYPE_NORMAL;
          cs[i].macroId = 0;
          cs[i].macroValid = false;
          cs[i].macroIndex = -1;
          unbound++;
        }
      }
      this.mapping.macros.splice(idx, 1);
      this.macroActionRevision++;
      if (this.macroSelId === macroId) {
        this.macroSelId = this.mapping.macros.length > 0
          ? this.mapping.macros[Math.min(idx, this.mapping.macros.length - 1)].macroId : 0;
      }
      if (this.macroBindId === macroId) {
        this.macroBindId = 0;
      }
      this.macroNotice = `已删除按键宏` + (unbound > 0 ? `，并把 ${unbound} 个绑定按键改回普通点击` : '');
      this.touch();
    };
    cb.onRenameMacro = (macroId: number, name: string): void => {
      const m: MacroDef | null = MacroStore.findMacro(this.mapping.macros, macroId);
      if (m === null) {
        return;
      }
      m.name = name;
      this.touch();
    };
    cb.onRunMode = (macroId: number, mode: number): void => {
      const m: MacroDef | null = MacroStore.findMacro(this.mapping.macros, macroId);
      if (m === null) {
        return;
      }
      // #181：切换运行方式前压撤销快照（值未变则不压）
      if (m.runMode !== mode) {
        this.pushUndoSnapshot();
      }
      m.runMode = mode === MACRO_RUN_LOOP ? MACRO_RUN_LOOP : MACRO_RUN_SINGLE;
      this.touch();
    };
    cb.onAddAction = (macroId: number, type: number): void => {
      const m: MacroDef | null = MacroStore.findMacro(this.mapping.macros, macroId);
      if (m === null) {
        return;
      }
      // #181：新增动作前压撤销快照
      this.pushUndoSnapshot();
      m.actions.push(MacroStore.newAction(type));
      MacroStore.syncBindings(this.mapping);
      this.macroActionRevision++;
      this.macroNotice = type === MACRO_TYPE_SLIDE
        ? '已添加滑动动作：滑动总时长默认 90 毫秒，可按需修改'
        : '已添加点击动作：持续时间默认 15 毫秒';
      this.touch();
    };
    cb.onDeleteAction = (macroId: number, index: number): void => {
      const m: MacroDef | null = MacroStore.findMacro(this.mapping.macros, macroId);
      if (m === null || index < 0 || index >= m.actions.length) {
        return;
      }
      // #181：删除动作前压撤销快照
      this.pushUndoSnapshot();
      m.actions.splice(index, 1);
      MacroStore.syncBindings(this.mapping);
      this.macroActionRevision++;
      this.macroNotice = m.actions.length === 0
        ? (this.snap.developerMode ? '该宏已无动作：按 acv.java:259 不占槽、不下发'
          : '该宏已无动作，暂时不会写入键盘')
        : '已删除动作';
      this.touch();
    };
    cb.onActionNum = (macroId: number, index: number, field: string, value: number): void => {
      const m: MacroDef | null = MacroStore.findMacro(this.mapping.macros, macroId);
      if (m === null || index < 0 || index >= m.actions.length) {
        return;
      }
      this.setMacroActionField(m.actions[index], field, value);
      this.touch();
    };
    cb.onBindCapture = (macroId: number): void => {
      this.macroBindId = macroId;
      this.macroSelId = macroId;
      this.capturing = false;
      this.repeatCapture = false;
      this.lockCapture = false;
      this.dirCaptureSlot = -1;
      this.dirWalkCapture = false;
      this.macroNotice = '请按下要绑定的按键…（只认按下帧；点「绑定按键」可取消）';
      this.touch();
    };
    cb.onCancelCapture = (): void => {
      this.macroBindId = 0;
      this.macroNotice = '已取消按键捕获';
      this.touch();
    };
    cb.onBindPending = (macroId: number): void => {
      this.bindMacroToSelected(macroId);
    };
    cb.onUnbind = (uid: string): void => {
      this.unbindMacroKey(uid);
    };
  }

  /** `field` → MacroAction 数值字段（全部 int，不做换算） */
  private setMacroActionField(a: MacroAction, field: string, value: number): void {
    if (field === 'x') {
      a.x = value;
    } else if (field === 'y') {
      a.y = value;
    } else if (field === 'endX') {
      a.endX = value;
    } else if (field === 'endY') {
      a.endY = value;
    } else if (field === 'delayMs') {
      a.delayMs = value;
    } else if (field === 'durationMs') {
      a.durationMs = value;
    } else if (field === 'startDurationMs') {
      a.startDurationMs = value;
    } else if (field === 'endDurationMs') {
      a.endDurationMs = value;
    } else if (field === 'slideDurationMs') {
      a.slideDurationMs = value;
    }
  }

  /** 物理按键捕获分支（只认 action===1 按下帧）：把选中的宏绑定到该键（新增或更新 type23 控件） */
  private applyMacroBind(code: number): void {
    const macroId: number = this.macroBindId;
    this.macroBindId = 0;
    const m: MacroDef | null = MacroStore.findMacro(this.mapping.macros, macroId);
    if (m === null) {
      this.macroNotice = '绑定失败：宏已不存在';
      this.touch();
      return;
    }
    const utman: boolean = this.mapping.strategyCode === EditorPage.STRATEGY_UTMAN ||
      this.mapping.strategyCode === EditorPage.STRATEGY_UTMAN_COMPAT;
    if (utman && this.isFirmwareBelowMacroMin()) {
      this.macroNotice = '绑定失败：该功能需要升级固件到 8.2.846 或以上版本';
      this.touch();
      return;
    }
    if (XiaoyaoCodec.isMouseKey(code) || XiaoyaoCodec.macroMouseDeviceCode(code) !== 0) {
      // iOS HJKeyMacroView：「除幽眼以外的外设，按键宏不支持设置成鼠标按键」。
      // #96：新基准 zc.java:197-208 仅 USB 且固件 ≥8.11 才写鼠标键 type23；其余仍应拦住。
      if (!DeviceHub.usbMacroMouseAllowed(this.hubSnap)) {
        this.macroNotice = this.hubSnap.isUsb()
          ? '绑定失败：当前 USB 固件低于 8.11，鼠标键绑定按键宏不会写入设备（需 USB 固件 ≥ 8.11）'
          : '绑定失败：普通外设不支持将鼠标键绑定为按键宏';
        this.touch();
        return;
      }
    }
    const existing: EditControl | null = this.findByKey(code);
    if ((existing === null || existing.type !== XyOp.TYPE_MACRO_UTMAN) &&
      this.countMacroControls() >= this.macroKeyLimit()) {
      this.macroNotice = this.snap.developerMode
        ? `绑定失败：宏按键数量已达上限（最多 ${this.macroKeyLimit()} 个，acv.java:262）`
        : `绑定失败：按键宏数量已达上限（最多 ${this.macroKeyLimit()} 个）`;
      this.touch();
      return;
    }
    let target: EditControl;
    if (existing !== null) {
      target = existing;
      // #181：改绑已有按键（type23/宏 id 等会变）也要能撤销
      this.pushUndoSnapshot();
    } else {
      // #147：新增控件——压入撤销快照
      this.pushUndoSnapshot();
      target = this.addControlAtFreeSpot(XyOp.TYPE_MACRO_UTMAN);
      target.keyRaw = code;
      target.label = this.keyName(code);
    }
    const oldType: number = target.type;
    target.type = XyOp.TYPE_MACRO_UTMAN;
    target.macroId = macroId;
    target.macroValid = true;
    target.macroIndex = -1;
    // #97：从其它类型（分身 / 一键两击等）改绑按键宏时，也清掉旧类型专属字段
    if (oldType !== XyOp.TYPE_MACRO_UTMAN) {
      target.points = [];
      target.endX = 0;
      target.endY = 0;
    }
    this.selectedUid = target.uid;
    MacroStore.syncBindings(this.mapping);
    const slot: number = MacroStore.slotOfMacro(this.mapping, macroId, this.macroKeyLimit());
    this.macroNotice = slot >= 0
      ? `已把「${m.name}」绑定到按键「${this.keyName(code)}」（保存到键盘后占槽位 ${slot}）`
      : `已把「${m.name}」绑定到按键「${this.keyName(code)}」，但该宏没有动作：不占槽、不会下发`;
    this.status = this.macroNotice;
    this.touch();
  }

  /** 「绑定到当前按键」：把宏绑定到画布上当前选中的按键（不新键；存在则转换/更新） */
  private bindMacroToSelected(macroId: number): void {
    const c: EditControl | null = this.current();
    if (c === null || c.keyRaw === 0) {
      this.macroNotice = '请先在画布上选中一个已绑定按键的控件';
      this.touch();
      return;
    }
    this.macroBindId = macroId;
    this.applyMacroBind(c.keyRaw);
  }

  /** 解绑：把 type23 按键改回普通点击（type1，宏绑定清空，不占槽） */
  private unbindMacroKey(uid: string): void {
    const c: EditControl | null = EditCodec.findControl(this.mapping, uid);
    if (c === null || c.type !== XyOp.TYPE_MACRO_UTMAN) {
      return;
    }
    // #181：解绑把 type23 改回普通点击 → 修改前压撤销快照
    this.pushUndoSnapshot();
    c.type = XyOp.TYPE_NORMAL;
    c.macroId = 0;
    c.macroValid = false;
    c.macroIndex = -1;
    MacroStore.syncBindings(this.mapping);
    this.macroNotice = `已解除按键「${this.keyName(c.keyRaw)}」的宏绑定（改回普通点击）`;
    this.touch();
  }

  /**
   * 固件是否低于 8.2.846（DeviceVersionBean.compareTo：major → minor → git 依次比较）。
   * 版本号不完整（任一 <0，如未连接/未读到固件）时不算「低于下限」，避免误报不支持。
   */
  private isFirmwareBelowMacroMin(): boolean {
    const major: number = this.hubSnap.firmwareMajor;
    const minor: number = this.hubSnap.firmwareMinor;
    const git: number = this.hubSnap.firmwareGit;
    if (major < 0 || minor < 0 || git < 0) {
      return false;
    }
    if (major !== EditorPage.MACRO_MIN_FIRMWARE_MAJOR) {
      return major < EditorPage.MACRO_MIN_FIRMWARE_MAJOR;
    }
    if (minor !== EditorPage.MACRO_MIN_FIRMWARE_MINOR) {
      return minor < EditorPage.MACRO_MIN_FIRMWARE_MINOR;
    }
    return git < EditorPage.MACRO_MIN_FIRMWARE_GIT;
  }

  /** 当前映射中 type23 控件数量（DragViewConfigContainer.java:192-194 的 i3 计数） */
  private countMacroControls(): number {
    let n: number = 0;
    const cs: Array<EditControl> = this.mapping.controls;
    for (let i = 0; i < cs.length; i++) {
      if (cs[i].type === XyOp.TYPE_MACRO_UTMAN) {
        n++;
      }
    }
    return n;
  }

  /** 宏门禁提示统一走状态栏 + toast（状态栏 maxLines=1 会截断长文案） */
  private macroBlocked(msg: string): void {
    this.status = msg;
    showToast(this.getUIContext(), msg);
  }

  /** 用主键坐标生成分身点（不足时补齐；同 DivideUtman.d(int) 增加分支） */
  /**
   * 用主键坐标生成分身点（不足时补齐；同 DivideUtman.d(int) 增加分支）。
   * #147：原版多个分身初始完全重叠（安卓 DivideUtman.d(int):176 就是
   * points.add(new PointBeanPercent(getX(), getY()))），靠用户自己拖开；
   * 这里按下标错开一段距离，让新手一眼看到有几个分身可拖，仍是编辑器 UI 层行为，
   * 不改变 points[].x/y 的协议含义（任意坐标都合法）。
   */
  private initDividePoints(c: EditControl, count: number): void {
    const pts: Array<XyPoint> = c.points.slice();
    while (pts.length < count) {
      const idx: number = pts.length;
      const p: XyPoint = new XyPoint();
      p.x = this.clamp(c.x + this.staggerDx(c.x, idx), 0, EditorPage.DESIGN_W);
      p.y = this.clamp(c.y + this.staggerDy(c.y, idx), 0, EditorPage.DESIGN_H);
      pts.push(p);
    }
    c.points = pts;
  }

  private cfgFreq(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.freq;
  }

  // ---- 设置面板专属控件的读写辅助（字段含义均对照安卓 KeyBean）----
  // 三态/两态按钮已改为 view/EditorWidgets.ets 的 SegBtn 组件（@Builder 按值传参不刷新）。

  private currentUpmouse(): number {
    const tick: number = this.renderTick; // 建立 @State 依赖：嵌套字段变化时三态按钮重算
    const c: EditControl | null = this.current();
    return c === null || tick < 0 ? 0 : c.upmouse;
  }

  /** 当前选中的是否是方向盘 */
  private isDirectionSelected(): boolean {
    return this.selectedUid === EditConst.UID_DIRECTION && this.mapping.direction !== null;
  }

  /** 当前选中的是否是摇杆 */
  private isMotionSelected(): boolean {
    return this.selectedUid === EditConst.UID_MOTION && this.mapping.motions.length > 0;
  }

  /** 当前选中的是否是视角 */
  private isMouseSelected(): boolean {
    return this.selectedUid === EditConst.UID_MOUSE && this.mapping.mouse !== null;
  }

  /** 当前选中的摇杆（按 motionSel 下标） */
  private selMotion(): XyMotion | null {
    const ms: Array<XyMotion> = this.mapping.motions;
    if (this.motionSel < 0 || this.motionSel >= ms.length) {
      return ms.length > 0 ? ms[0] : null;
    }
    return ms[this.motionSel];
  }

  /**
   * 方向盘显示直径（vp）＝ 2r 按屏幕换算——安卓直接用 r*2px 建视图
   * （DragViewContainer.java:1326-1331 方向盘；r<=0 回退 55dp）。
   * r 的单位是「短边=screenMin 的屏幕上的 px」→ 直径 vp = 2r/screenMin*画布短边vp。
   * 由 syncDirectionStates() 调用，结果写入 EditorDirectionState.sizeVp（不再读 renderTick）。
   */
  private dirSizeVp(): number {
    const d: XyDirection | null = this.mapping.direction;
    if (d === null) {
      return EditorPage.DOR_SIZE_VP;
    }
    const shortVp: number = Math.min(this.canvasW, this.canvasH);
    if (d.r <= 0 || this.mapping.screenMin <= 0 || shortVp <= 0) {
      return EditorPage.DOR_SIZE_VP;
    }
    return this.clamp(2 * d.r / this.mapping.screenMin * shortVp, 40, 240);
  }

  /** 摇杆尺寸（按摇杆自己的 r 取；由 syncMotionStates() 调用，结果写入 EditorMotionState.sizeVp） */
  private motionSizeVpOf(motion: XyMotion): number {
    const shortVp: number = Math.min(this.canvasW, this.canvasH);
    if (motion.r <= 0 || this.mapping.screenMin <= 0 || shortVp <= 0) {
      return EditorPage.MOTION_SIZE_VP;
    }
    return this.clamp(2 * motion.r / this.mapping.screenMin * shortVp, 40, 240);
  }

  /** 选中摇杆的疾跑锁定键（0 = 未开启） */
  private selLockRun(): number {
    const tick: number = this.renderTick; // 建立 @State 依赖
    const m: XyMotion | null = this.selMotion();
    return m === null ? 0 : m.lockRun;
  }

  private setMotionLockRun(code: number): void {
    const m: XyMotion | null = this.selMotion();
    if (m !== null) {
      // #181：疾跑锁定键写入前压撤销快照（值未变则不压）
      if (m.lockRun !== code) {
        this.pushUndoSnapshot();
      }
      m.lockRun = code;
      this.touch();
    }
  }

  /** 视角「鼠标速度」（XyMouse.moveSpeed）。
   *  滑杆范围 1..255（布局写 1..10，代码 DragViewConfigMouseFpsUtman.java:165 改范围）；
   *  未设置（<=0）时显示 32（MouseBean.java:165-170 的 getMoveSpeed() 0 兜底 32）。 */
  private cfgMoveSpeed(): number {
    const tick: number = this.renderTick; // 建立 @State 依赖：字段变化时滑杆重算
    const m: XyMouse | null = this.mapping.mouse;
    // 0 兜底 32（MouseBean.java:165-170 的 getMoveSpeed()）
    return tick < 0 || m === null || m.moveSpeed <= 0 ? 32 : m.moveSpeed;
  }

  private dirUpName(): string {
    const tick: number = this.renderTick; // 建立 @State 依赖：格子键名重算
    return this.keyName(this.mapping.direction !== null ? this.mapping.direction.up : 0);
  }

  private dirDownName(): string {
    const tick: number = this.renderTick;
    return this.keyName(this.mapping.direction !== null ? this.mapping.direction.down : 0);
  }

  private dirLeftName(): string {
    const tick: number = this.renderTick;
    return this.keyName(this.mapping.direction !== null ? this.mapping.direction.left : 0);
  }

  private dirRightName(): string {
    const tick: number = this.renderTick;
    return this.keyName(this.mapping.direction !== null ? this.mapping.direction.right : 0);
  }

  /**
   * 开始捕获某个方向键：下一个键盘按键写入对应方向。
   * 原版 DragViewConfigDorNormalUtman：依次捕获四个键；#61：面板内高亮「等待按键…」，再点同一格取消。
   */
  private startDirKeyCapture(slot: number): void {
    if (this.mapping.direction === null || slot < 0 || slot > 3) {
      return;
    }
    if (this.capturing && this.dirCaptureSlot === slot) {
      // 再点同一格 = 取消捕获（安卓 setSelected 再点置 -1 的同义交互）
      this.capturing = false;
      this.dirCaptureSlot = -1;
      this.dirHint = '';
      this.status = '已取消方向键捕获';
      this.touch();
      return;
    }
    // 进入方向键捕获：退出其它等待捕获，避免一次按键被多个分支消费
    this.repeatCapture = false;
    this.lockCapture = false;
    this.dirWalkCapture = false;
    this.capturing = true;
    this.dirCaptureSlot = slot;
    this.dirHint = '请按下一个键，作为' + this.dirSlotLabel(slot) + '键';
    this.status = this.dirHint;
    this.touch();
  }

  /**
   * #117：开始/取消捕获「静步触发键」（walkKey）。与 startDirKeyCapture 同模式：
   * 再点一次取消；协议门控已改为 walkKey>0，这里是唯一真正写 walkKey 的入口。
   */
  private startWalkKeyCapture(): void {
    if (this.mapping.direction === null) {
      return;
    }
    if (this.capturing && this.dirWalkCapture) {
      // 再点 = 取消捕获（同 startDirKeyCapture 的同义交互）
      this.capturing = false;
      this.dirWalkCapture = false;
      this.dirHint = '';
      this.status = '已取消静步触发键捕获';
      this.touch();
      return;
    }
    this.repeatCapture = false;
    this.lockCapture = false;
    this.dirCaptureSlot = -1;
    this.capturing = true;
    this.dirWalkCapture = true;
    this.dirHint = '请按下一个键，作为静步触发键';
    this.status = this.dirHint;
    this.touch();
  }

  /** 方向槽位显示名：0上 1左 2下 3右 */
  private dirSlotLabel(slot: number): string {
    if (slot === 0) {
      return '方向上';
    }
    if (slot === 1) {
      return '方向左';
    }
    if (slot === 2) {
      return '方向下';
    }
    if (slot === 3) {
      return '方向右';
    }
    return '方向';
  }

  private dirKeyAt(slot: number): number {
    const d: XyDirection | null = this.mapping.direction;
    if (d === null) {
      return 0;
    }
    if (slot === 0) {
      return d.up;
    }
    if (slot === 1) {
      return d.left;
    }
    if (slot === 2) {
      return d.down;
    }
    if (slot === 3) {
      return d.right;
    }
    return 0;
  }

  private setDirKeyAt(slot: number, code: number): void {
    const d: XyDirection | null = this.mapping.direction;
    if (d === null) {
      return;
    }
    if (slot === 0) {
      d.up = code;
    } else if (slot === 1) {
      d.left = code;
    } else if (slot === 2) {
      d.down = code;
    } else if (slot === 3) {
      d.right = code;
    }
  }

  /** 该键是否已被某个普通按键控件/全局开关键/摇杆锁定键占用（android adapter/b.a(i)==0 → 拒绝） */
  private isKeyUsedElsewhere(code: number): boolean {
    for (let i = 0; i < this.mapping.controls.length; i++) {
      if (this.mapping.controls[i].keyRaw === code) {
        return true;
      }
    }
    for (let i = 0; i < this.mapping.motions.length; i++) {
      if (this.mapping.motions[i].lockRun === code) {
        return true;
      }
    }
    return code === this.mapping.repeatSwitch;
  }

  /** 捕获到的键写入方向盘对应方向（drag）。#61：同方向键族替换旧槽；walkKey/已用键明确拒绝并给面板内提示 */
  private applyDirKey(code: number): void {
    const slot: number = this.dirCaptureSlot;
    if (this.mapping.direction === null || slot < 0 || slot > 3) {
      return;
    }
    const d: XyDirection = this.mapping.direction;
    const target: string = this.dirSlotLabel(slot) + '键';
    // 同方向键族：安卓 DragViewConfigDorNormalUtman.java:211-218 把旧方向清空（-999）再写入当前方向。
    // 本仓的方向键未设置用 0 表示（与 buildDirection/UI「未绑定」一致）。
    let replaced: number = -1;
    for (let i = 0; i < 4; i++) {
      if (i !== slot && this.dirKeyAt(i) === code) {
        replaced = i;
      }
    }
    if (code === d.walkKey && code !== 0) {
      // key_setting_desc_as_dor_walk
      this.dirHint = '此键已被设为静步触发键，不能同时作为' + target + '，请重新设置';
      this.status = this.dirHint;
      return;
    }
    if (this.isKeyUsedElsewhere(code)) {
      // key_setting_desc_as_view / 全局键冲突：明确拒绝，不再静默保持捕获
      this.dirHint = '此键已被其它按键或全局功能使用，不能作为' + target + '，请重新设置';
      this.status = this.dirHint;
      return;
    }
    // #181：方向键写入前压撤销快照（含「替换同族旧方向键」的两处写入，只压一次）
    this.pushUndoSnapshot();
    if (replaced >= 0) {
      this.setDirKeyAt(replaced, 0);
      this.setDirKeyAt(slot, code);
      this.capturing = false;
      this.dirCaptureSlot = -1;
      this.touch();
      this.dirHint = '此键原为' + this.dirSlotLabel(replaced) + '键，已替换为' + target + '：' + this.keyName(code);
      this.status = this.dirHint;
      return;
    }
    this.setDirKeyAt(slot, code);
    this.capturing = false;
    this.dirCaptureSlot = -1;
    this.touch();
    this.dirHint = '已设置' + target + '：' + this.keyName(code);
    this.status = this.dirHint;
  }

  /**
   * #117：捕获到的键写入静步触发键（walkKey），并把 walkOn 同步置 1（协议门控已改为 walkKey>0，
   * walkOn 此后只是随 walkKey 派生的展示/持久化字段，但仍要写成 1 保持与协议侧字段语义一致）。
   */
  private applyWalkKey(code: number): void {
    if (this.mapping.direction === null || !this.dirWalkCapture) {
      return;
    }
    const d: XyDirection = this.mapping.direction;
    if (code === 0) {
      return;
    }
    // 循环前取一次四个方向键快照，避免在循环体内反复读取 @State（lint 性能提示）。
    const dirKeys: Array<number> = [d.up, d.left, d.down, d.right];
    let hitSlot: number = -1;
    for (let i = 0; i < 4; i++) {
      if (dirKeys[i] === code) {
        hitSlot = i;
        break;
      }
    }
    if (hitSlot >= 0) {
      const hint: string = '此键已被设为' + this.dirSlotLabel(hitSlot) + '键，不能同时作为静步触发键，请重新设置';
      this.dirHint = hint;
      this.status = hint;
      return;
    }
    if (this.isKeyUsedElsewhere(code)) {
      this.dirHint = '此键已被其它按键或全局功能使用，不能作为静步触发键，请重新设置';
      this.status = this.dirHint;
      return;
    }
    // #181：静步触发键写入前压撤销快照
    this.pushUndoSnapshot();
    d.walkKey = code;
    d.walkOn = EditConst.WALK_ON;
    this.capturing = false;
    this.dirWalkCapture = false;
    this.touch();
    this.dirHint = '已设置静步触发键：' + this.keyName(code);
    this.status = this.dirHint;
  }

  /** 写入 KeyBean.upmouse（DragViewConfigKeyNormalUtman.java:139-143 / DoubleClickUtman:156-160） */
  /** 当前按键的分身点数量（KeyBean.points；未设置时按面板默认 2） */
  private currentPointCount(): number {
    const tick: number = this.renderTick; // 建立 @State 依赖：数量按钮重算
    const c: EditControl | null = this.current();
    return c === null || tick < 0 || c.points.length < 2 ? 2 : c.points.length;
  }

  /**
   * 设置分身点数量（DragViewConfigKeyDivideUtman.d(int)）：
   * 增加时用主键坐标 (x, y) 新建分身点；减少时移除最前面的点。
   */
  /**
   * 设置分身点数量（DragViewConfigKeyDivideUtman.d(int)）：
   * 增加时用主键坐标 (x, y) 新建分身点（#147：按下标错开，见 initDividePoints 的说明）；
   * 减少时移除最前面的点。
   */
  private setPointCount(count: number): void {
    const c: EditControl | null = this.current();
    if (c === null) {
      return;
    }
    // #181：改分身点数量前压撤销快照（数量未变则不压）
    if (c.points.length !== count) {
      this.pushUndoSnapshot();
    }
    const pts: Array<XyPoint> = c.points.slice();
    while (pts.length > count) {
      pts.shift();
    }
    while (pts.length < count) {
      const idx: number = pts.length;
      const p: XyPoint = new XyPoint();
      p.x = this.clamp(c.x + this.staggerDx(c.x, idx), 0, EditorPage.DESIGN_W);
      p.y = this.clamp(c.y + this.staggerDy(c.y, idx), 0, EditorPage.DESIGN_H);
      pts.push(p);
    }
    c.points = pts;
    this.touch();
  }

  /**
   * 该型号是否显示「鼠标保护」开关。原版 PressClick:142-144 的条件是
   * `!acj.k() || !hjdevice.a.b()`；逍遥模式 acj.k() 恒 true，故等价于 `!a.b()`，
   * 而 hjdevice/a.java:151-154 的 a.b() 为「deviceType == 4 或 8」。
   */
  private supportsMouseProtect(): boolean {
    const type: number = this.hubSnap.type >= 0 ? this.hubSnap.type : this.snap.capability.type;
    return type !== 4 && type !== 8;
  }

  private setUpmouse(v: number): void {
    const c: EditControl | null = this.current();
    if (c !== null) {
      // #181：改触发方式前压撤销快照（三态值未变则不压）
      if (c.upmouse !== v) {
        this.pushUndoSnapshot();
      }
      c.upmouse = v;
      this.touch();
      this.status = '触发方式已设为：' + ['关闭', '开启', '上/下车专用'][v];
    }
  }

  /** 连续点击「开关键（全局）」的显示文字。读映射对象的 repeatSwitch（编码器写入时用的同一字段）；
   *  未设置时显示默认键（原版 alb.a(171)：0 等价于 171） */
  private cfgRepeatSwitchText(): string {
    const tick: number = this.renderTick; // 建立 @State 依赖
    const v: number = this.mapping.repeatSwitch;
    return this.keyName(v === 0 ? 171 : v);
  }

  // ---------------- 逻辑 ----------------

  private touch(): void {
    this.renderTick++;
    this.syncKeyStates();
    this.syncMotionStates();
    this.syncSubPointStates();
    this.syncDirectionStates();
    this.syncMouseStates();
    this.syncLinkLines();
    this.refreshTopStatusObscured();
  }

  /**
   * #197：顶部状态条与任何可见控件重叠时把它淡出（opacity 0），控件离开后恢复。
   * 状态条是在 canvasArea 之后渲染的深色底板，会盖住顶部按键（如预置右上角的「～」）。
   * 只在 touch() / 画布 onAreaChange / 状态条 onAreaChange 时算，不逐帧。
   */
  private refreshTopStatusObscured(): void {
    const h: number = this.topStatusHeight;
    let obscured: boolean = false;
    if (h > 0) {
      const keys: Array<EditorKeyState> = this.keyStates;
      for (let i = 0; i < keys.length; i++) {
        const st: EditorKeyState = keys[i];
        if (!st.hidden && st.vpY - EditorPage.KEY_SIZE_VP / 2 < h) {
          obscured = true;
          break;
        }
      }
      const subs: Array<EditorSubPointState> = this.subPointStates;
      for (let i = 0; i < subs.length && !obscured; i++) {
        const st: EditorSubPointState = subs[i];
        if (st.vpY - EditorPage.KEY_SIZE_VP / 2 < h) {
          obscured = true;
        }
      }
      const motions: Array<EditorMotionState> = this.motionStates;
      for (let i = 0; i < motions.length && !obscured; i++) {
        const st: EditorMotionState = motions[i];
        if (st.vpY - st.sizeVp / 2 < h) {
          obscured = true;
        }
      }
      if (!obscured && this.directionPresent &&
        this.directionState.vpY - this.directionState.sizeVp / 2 < h) {
        obscured = true;
      }
      if (!obscured && this.mousePresent &&
        this.mouseState.vpY - EDITOR_MOUSE_SIZE_VP / 2 < h) {
        obscured = true;
      }
    }
    if (this.topStatusObscured !== obscured) {
      this.topStatusObscured = obscured;
    }
  }

  // ---------------- #147：子触点归属连线 / 拖拽磁吸参考线 / 像素微调 / 撤销重做 ----------------

  /**
   * 按 mapping.controls 重算母键↔子触点的归属虚线（画布最底层，见 canvasArea()）。
   * #193：只画 type10（一键两击）母键可见时的母键↔蓝「松」点虚线。
   * 分身(type8) 的母键是 state.hidden = true（画布上只剩 3 个分身）——原先对每个 c.points[j]
   * 都以母键中心为起点拉线，3 条虚线全汇聚到看不见的原点，故删除该循环。
   * 只在 touch() 时重算（与 syncKeyStates 等同一节奏），不随手势逐帧新建 Canvas 重绘指令；
   * EditorLineLayer 内部只在收到新的 lines 数组引用时才清空重绘一次。
   */
  private syncLinkLines(): void {
    const controls: Array<EditControl> = this.mapping.controls;
    const next: Array<EditorLinkLine> = [];
    for (let i = 0; i < controls.length; i++) {
      const c: EditControl = controls[i];
      const highlight: boolean = this.selectedUid === c.uid;
      const cx: number = this.toVpX(c.x);
      const cy: number = this.toVpY(c.y);
      // #193：type8 分身不画归属虚线（母键隐藏，坐标不可见）；
      // type10 一键两击保留母键↔蓝「松」点的线（母键可见）。
      if (c.type === 10 && c.endX >= 0) {
        const l: EditorLinkLine = new EditorLinkLine();
        l.id = 'll-' + c.uid + '-end';
        l.kind = EditorLineKind.LINK;
        l.x1 = cx;
        l.y1 = cy;
        l.x2 = this.toVpX(c.endX);
        l.y2 = this.toVpY(c.endY);
        l.highlight = highlight;
        next.push(l);
      }
    }
    // #175：内容没变（拖普通按键时最常见）就不赋新引用 → 不触发 EditorLineLayer 的 @Watch/重绘
    let same: boolean = next.length === this.linkLines.length;
    for (let i = 0; same && i < next.length; i++) {
      if (!this.sameLinkLine(next[i], this.linkLines[i])) {
        same = false;
      }
    }
    if (same) {
      return;
    }
    this.linkLines = next;
    this.rebuildMergedCanvasLines();
  }

  /**
   * #164：重算 linkLines + guideLines 合并缓存（mergedCanvasLines）。
   * 只应在 linkLines（syncLinkLines）或 guideLines（拖拽生命周期/磁吸命中）真正被赋新值处调用，
   * 不要在 build() 里按帧调用——否则又回到「每次 build 都新建数组」的老问题。
   */
  private rebuildMergedCanvasLines(): void {
    // #175：linkLines/guideLines 合并后内容相同则保持旧数组引用，避免每帧全量重绘 Canvas
    const links: Array<EditorLinkLine> = this.linkLines;
    const guides: Array<EditorLinkLine> = this.guideLines;
    const total: number = links.length + guides.length;
    const cur: Array<EditorLinkLine> = this.mergedCanvasLines;
    let same: boolean = cur.length === total;
    for (let i = 0; same && i < links.length; i++) {
      if (!this.sameLinkLine(cur[i], links[i])) {
        same = false;
      }
    }
    for (let j = 0; same && j < guides.length; j++) {
      if (!this.sameLinkLine(cur[links.length + j], guides[j])) {
        same = false;
      }
    }
    if (same) {
      return;
    }
    this.mergedCanvasLines = links.concat(guides);
  }

  /** #175：两条线是否绘制等价（用于避免内容未变时赋新引用/重绘） */
  private sameLinkLine(a: EditorLinkLine, b: EditorLinkLine): boolean {
    return a.id === b.id && a.kind === b.kind && a.x1 === b.x1 && a.y1 === b.y1 &&
      a.x2 === b.x2 && a.y2 === b.y2 && a.highlight === b.highlight;
  }

  /**
   * 初始错开偏移（vp 域折算成设计坐标）：canvasW/H 未测得（极早期）时退化为固定设计坐标近似值。
   * #155：原先固定同向偏移（永远 +base*(idx+1)），母键靠近画布右/下边缘时所有分身点的候选坐标
   * 都会被各自的 clamp(0, DESIGN_W/H) 夹到同一条边上而重新重叠——TYPE_DOUBLE_POINT 的「松」点
   * 在角落甚至会被夹回与母键完全同坐标，正是 #147 想修的重叠问题。
   * 改为按母键在设计坐标系里的实际位置动态选错开方向：母键落在右（下）半边就往左（上）错开，
   * 否则往右（下）错开；夹紧后如果结果仍退回母键原坐标（说明可用空间已经不够，例如母键本身
   * 就贴在 0 或 DESIGN_W/H 边界上），再反向偏一次兜底，保证任何边缘/角落都有实际位移。
   */
  private staggerDx(baseX: number, index: number): number {
    const base: number = this.canvasW > 0
      ? this.vpToDesignX(EditorPage.STAGGER_OFFSET_VP)
      : EditorPage.STAGGER_FALLBACK_DESIGN;
    const dir: number = baseX > EditorPage.DESIGN_W / 2 ? -1 : 1;
    // #155（复核 P2）：按可用空间封顶（room/(index+2)）——原先固定 base*(index+1) 在极窄画布
    // 下 idx=1/2 都会被夹到同一条边而重新重叠；封顶后 0..2 各点拥有不同位移，且不会出界。
    const room: number = dir > 0 ? EditorPage.DESIGN_W - baseX : baseX;
    const magnitude: number = Math.min(base * (index + 1), room / (index + 2));
    return dir * magnitude;
  }

  private staggerDy(baseY: number, index: number): number {
    const base: number = this.canvasH > 0
      ? this.vpToDesignY(EditorPage.STAGGER_OFFSET_VP)
      : EditorPage.STAGGER_FALLBACK_DESIGN;
    const dir: number = baseY > EditorPage.DESIGN_H / 2 ? -1 : 1;
    const room: number = dir > 0 ? EditorPage.DESIGN_H - baseY : baseY;
    const magnitude: number = Math.min(base * (index + 1), room / (index + 2));
    return dir * magnitude;
  }

  /**
   * 拖拽磁吸：扫描其它控件/摇杆/方向盘/视角的 vp 坐标，命中阈值内吸附并登记参考线；未命中清空参考线。
   * #163：此前只有普通按键拖拽（onKeyDragUpdate）接入，摇杆/方向盘/视角拖拽直接 clamp 不吸附。
   * 扩展为四个独立 exclude 参数而不是单一 excludeUid——因为被拖拽对象本身也位于候选列表里
   * （摇杆在 motions 数组按下标、方向盘/视角是单独字段，都不是靠 EditControl.uid 排除得掉的），
   * 不排除自身会导致候选点永远包含「自己这一帧还没写回前的旧坐标」，产生假吸附。
   * 性能：仍然只在拖拽 move 回调里跑一次（不逐帧全量重建画布/不新增定时器），候选数量等于
   * 控件+摇杆+方向盘+视角总数，和原先按键拖拽时的规模一致。
   * #192：阈值 6→3vp，且新增可关闭开关 magnetEnabled（「保存 / 更多 → 拖动磁吸」，持久化）。
   */
  private magnetSnapDesign(excludeControlUid: string, excludeMotionIndex: number, excludeDirection: boolean,
    excludeMouse: boolean, rawDesignX: number, rawDesignY: number): void {
    // #192：关闭磁吸 → 不扫候选点、不出参考线，直接用原始手指落点（仍按画布范围夹紧）
    if (!this.magnetEnabled) {
      this.updateMagnetGuides(-1, -1);
      this.magnetOutDesignX = this.clamp(rawDesignX, 0, EditorPage.DESIGN_W);
      this.magnetOutDesignY = this.clamp(rawDesignY, 0, EditorPage.DESIGN_H);
      return;
    }
    const vx: number = this.toVpX(rawDesignX);
    const vy: number = this.toVpY(rawDesignY);
    // #175：不再每帧新建 xs/ys 数组；直接扫候选坐标并维护最近值（语义与原两趟扫描一致）
    let bestDx: number = EditorPage.MAGNET_THRESHOLD_VP;
    let bestVx: number = -1;
    let bestDy: number = EditorPage.MAGNET_THRESHOLD_VP;
    let bestVy: number = -1;
    const controls: Array<EditControl> = this.mapping.controls;
    for (let i = 0; i < controls.length; i++) {
      if (controls[i].uid === excludeControlUid) {
        continue;
      }
      const cvx: number = this.toVpX(controls[i].x);
      const cvy: number = this.toVpY(controls[i].y);
      const ddx: number = Math.abs(vx - cvx);
      if (ddx < bestDx) {
        bestDx = ddx;
        bestVx = cvx;
      }
      const ddy: number = Math.abs(vy - cvy);
      if (ddy < bestDy) {
        bestDy = ddy;
        bestVy = cvy;
      }
    }
    const motions: Array<XyMotion> = this.mapping.motions;
    for (let i = 0; i < motions.length; i++) {
      if (i === excludeMotionIndex) {
        continue;
      }
      const mvx: number = this.toVpX(motions[i].centerX);
      const mvy: number = this.toVpY(motions[i].centerY);
      const ddx: number = Math.abs(vx - mvx);
      if (ddx < bestDx) {
        bestDx = ddx;
        bestVx = mvx;
      }
      const ddy: number = Math.abs(vy - mvy);
      if (ddy < bestDy) {
        bestDy = ddy;
        bestVy = mvy;
      }
    }
    if (this.mapping.direction !== null && !excludeDirection) {
      const dvx: number = this.toVpX(this.mapping.direction.centerX);
      const dvy: number = this.toVpY(this.mapping.direction.centerY);
      const ddx: number = Math.abs(vx - dvx);
      if (ddx < bestDx) {
        bestDx = ddx;
        bestVx = dvx;
      }
      const ddy: number = Math.abs(vy - dvy);
      if (ddy < bestDy) {
        bestDy = ddy;
        bestVy = dvy;
      }
    }
    if (this.mapping.mouse !== null && !excludeMouse) {
      const ovx: number = this.toVpX(this.mapping.mouse.centerX);
      const ovy: number = this.toVpY(this.mapping.mouse.centerY);
      const ddx: number = Math.abs(vx - ovx);
      if (ddx < bestDx) {
        bestDx = ddx;
        bestVx = ovx;
      }
      const ddy: number = Math.abs(vy - ovy);
      if (ddy < bestDy) {
        bestDy = ddy;
        bestVy = ovy;
      }
    }
    const outVx: number = bestVx >= 0 ? bestVx : vx;
    const outVy: number = bestVy >= 0 ? bestVy : vy;
    this.updateMagnetGuides(bestVx, bestVy);
    this.magnetOutDesignX = this.clamp(this.vpToDesignX(outVx), 0, EditorPage.DESIGN_W);
    this.magnetOutDesignY = this.clamp(this.vpToDesignY(outVy), 0, EditorPage.DESIGN_H);
  }

  /**
   * #192：恢复「拖动磁吸」开关（默认开）。这里按 PersistentStorage 文档的
   * 「先 persistProp 再访问 AppStorage」顺序读取：本键故意不用 @StorageLink，否则
   * AppStorage 会先被变量默认值 true 占位，persistProp 的「AppStorage 优先」规则
   * 会拿默认值覆盖磁盘上的持久值。
   */
  private restoreDragMagnetPref(): void {
    try {
      PersistentStorage.persistProp<boolean>(EditorPage.MAGNET_STORAGE_KEY, true);
      const saved: boolean | undefined = AppStorage.get<boolean>(EditorPage.MAGNET_STORAGE_KEY);
      this.magnetEnabled = saved !== false;
    } catch (e) {
      AppLog.warn('ui', '读取拖动磁吸开关失败，按默认开启处理', e);
    }
  }

  /** #192：工具栏「保存 / 更多 → 拖动磁吸」开关；写 AppStorage 后由 PersistentStorage 自动落盘 */
  private toggleDragMagnet(): void {
    this.setDragMagnet(!this.magnetEnabled);
    this.status = this.magnetEnabled
      ? '已开启拖动磁吸：拖动靠近参考点自动对齐'
      : '已关闭拖动磁吸：拖动完全跟随手指位置';
  }

  /** #192：写开关状态（页面 @State 立即生效 + AppStorage 持久化；PersistentStorage 已由 restore 绑定） */
  private setDragMagnet(on: boolean): void {
    this.magnetEnabled = on;
    try {
      AppStorage.setOrCreate<boolean>(EditorPage.MAGNET_STORAGE_KEY, on);
    } catch (e) {
      AppLog.warn('ui', '保存拖动磁吸开关失败', e);
    }
  }

  /** #175：磁吸参考线仅在「参考线内容真的变化」时才赋新引用；相同则完全不触发重绘 */
  private updateMagnetGuides(bestVx: number, bestVy: number): void {
    const count: number = (bestVx >= 0 ? 1 : 0) + (bestVy >= 0 ? 1 : 0);
    if (count === this.guideLines.length) {
      let same: boolean = true;
      let idx: number = 0;
      if (bestVx >= 0) {
        const gx: EditorLinkLine = this.guideLines[idx++];
        if (gx.id !== 'gx' || gx.kind !== EditorLineKind.GUIDE || gx.x1 !== bestVx ||
          gx.x2 !== bestVx || gx.y1 !== 0 || gx.y2 !== this.canvasH) {
          same = false;
        }
      }
      if (same && bestVy >= 0) {
        const gy: EditorLinkLine = this.guideLines[idx++];
        if (gy.id !== 'gy' || gy.kind !== EditorLineKind.GUIDE || gy.x1 !== 0 ||
          gy.x2 !== this.canvasW || gy.y1 !== bestVy || gy.y2 !== bestVy) {
          same = false;
        }
      }
      if (same) {
        return;
      }
    }
    const guides: Array<EditorLinkLine> = [];
    if (bestVx >= 0) {
      const g: EditorLinkLine = new EditorLinkLine();
      g.id = 'gx';
      g.kind = EditorLineKind.GUIDE;
      g.x1 = bestVx;
      g.y1 = 0;
      g.x2 = bestVx;
      g.y2 = this.canvasH;
      guides.push(g);
    }
    if (bestVy >= 0) {
      const g: EditorLinkLine = new EditorLinkLine();
      g.id = 'gy';
      g.kind = EditorLineKind.GUIDE;
      g.x1 = 0;
      g.y1 = bestVy;
      g.x2 = this.canvasW;
      g.y2 = bestVy;
      guides.push(g);
    }
    this.guideLines = guides;
    this.rebuildMergedCanvasLines();
  }

  /** magnetSnapDesign() 的输出（设计坐标，吸附后或原值） */
  private magnetOutDesignX: number = 0;
  private magnetOutDesignY: number = 0;

  /**
   * 压入撤销快照（在变更**之前**调用，栈顶即「这一步操作之前」的状态）。
   * 深拷贝用 EditCodec.clone：直接返回带正确类/字段的 EditMapping，不必手搓 JSON 反序列化。
   * 新操作发生后重做栈清空（标准撤销/重做语义：旧的「重做」分支已失效）。
   */
  private pushUndoSnapshot(): void {
    this.undoStack.push(EditCodec.clone(this.mapping));
    if (this.undoStack.length > EditorPage.UNDO_CAP) {
      this.undoStack.shift();
    }
    this.redoStack = [];
    this.canUndo = true;
    this.canRedo = false;
    // #181：任何新的压栈都打断滑杆的连续拖动合并段（本次滑杆自己的 push 之后会重新置 true）
    this.sliderUndoOpen = false;
  }

  /**
   * #181：滑杆连续拖动合并入栈（一次拖动只压一个快照）。
   * - Begin/Click 开始新手势（即使上次没收到 End，也强制另起一段）；
   * - 首次真正改值（或没收到 Begin 的 Moving 兜底）压一次快照；
   * - End/Click 复位合并段。
   */
  private noteSliderUndo(mode: number, changed: boolean): void {
    const isStart: boolean = mode === SliderChangeMode.Begin || mode === SliderChangeMode.Click;
    const isEnd: boolean = mode === SliderChangeMode.End || mode === SliderChangeMode.Click;
    if (isStart) {
      this.sliderUndoOpen = false;
    }
    if (changed && !this.sliderUndoOpen) {
      this.pushUndoSnapshot();
      this.sliderUndoOpen = true;
    }
    if (isEnd) {
      this.sliderUndoOpen = false;
    }
  }

  /**
   * #154a：整份映射替换前清空撤销/重做历史。6 个整份替换入口
   * （doLoad / applyPendingPreset / importPreset / readToEditor / restoreDefaultMap / restoreAutoSave）
   * 必须调用，否则旧栈里残留着「替换前那份完全无关的映射」，用户点撤销会静默跳回去、
   * 还可能被误写回设备。
   */
  private resetUndoHistory(): void {
    this.undoStack = [];
    this.redoStack = [];
    this.canUndo = false;
    this.canRedo = false;
    this.sliderUndoOpen = false;
  }

  private undo(): void {
    if (this.undoStack.length === 0) {
      this.status = '没有可撤销的操作';
      // #154b：状态栏 maxLines(1) 且只在 panelTab===0 时渲染，打开属性面板时点灰色按钮会完全无反馈；
      // 补 toast 保证任何面板下都有反馈（按钮本身也已加 .enabled(canUndo) 防止误触）。
      showToast(this.getUIContext(), this.status);
      return;
    }
    const prev: EditMapping = this.undoStack.pop() as EditMapping;
    this.redoStack.push(EditCodec.clone(this.mapping));
    if (this.redoStack.length > EditorPage.UNDO_CAP) {
      this.redoStack.shift();
    }
    this.mapping = prev;
    if (EditCodec.findControl(this.mapping, this.selectedUid) === null &&
      this.selectedUid !== EditConst.UID_DIRECTION && this.selectedUid !== EditConst.UID_MOTION &&
      this.selectedUid !== EditConst.UID_MOUSE) {
      this.selectedUid = '';
      this.panelTab = 0;
    }
    this.mouseRemovedByUser = this.mapping.mouse === null;
    this.macroActionRevision++;
    this.touch();
    this.canUndo = this.undoStack.length > 0;
    this.canRedo = true;
    this.status = '已撤销上一步操作';
  }

  private redo(): void {
    if (this.redoStack.length === 0) {
      this.status = '没有可重做的操作';
      // #154b：同上，空栈反馈不能只靠状态栏
      showToast(this.getUIContext(), this.status);
      return;
    }
    const next: EditMapping = this.redoStack.pop() as EditMapping;
    this.undoStack.push(EditCodec.clone(this.mapping));
    this.mapping = next;
    if (EditCodec.findControl(this.mapping, this.selectedUid) === null &&
      this.selectedUid !== EditConst.UID_DIRECTION && this.selectedUid !== EditConst.UID_MOTION &&
      this.selectedUid !== EditConst.UID_MOUSE) {
      this.selectedUid = '';
      this.panelTab = 0;
    }
    this.mouseRemovedByUser = this.mapping.mouse === null;
    this.macroActionRevision++;
    this.touch();
    this.canRedo = this.redoStack.length > 0;
    this.canUndo = true;
    this.status = '已重做';
  }

  /** 完整状态查看弹窗（#147；#191 起入口改为「保存 / 更多 → 查看状态详情」，顶部状态栏不再可点） */
  private showStatusDialog(): void {
    if (this.status.length === 0) {
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '状态详情',
        message: this.status,
        autoCancel: true,
        primaryButton: {
          value: '关闭',
          action: (): void => {
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '状态详情弹窗打开失败', e);
    }
  }

  /** 「写入成功」关键操作点的轻触震动反馈（#147，需 ohos.permission.VIBRATE；本机 SDK：
   *  @kit.SensorServiceKit 的 vibrator.startVibration + HapticFeedback.EFFECT_NOTICE_SUCCESS，
   *  API 18+，本仓 API 26 满足）。设备/系统不支持时静默降级为日志，不打断写入成功流程。 */
  private vibrateSuccess(): void {
    try {
      // 显式声明具体接口类型（而非让字面量在联合类型 VibrateEffect 处推断），
      // 避免 ArkTS 静态类型检查对「字面量 → 联合类型形参」的收窄比 TS 更严格。
      const effect: vibrator.VibratePreset = {
        type: 'preset',
        effectId: vibrator.HapticFeedback.EFFECT_NOTICE_SUCCESS,
        count: 1
      };
      const attr: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };
      vibrator.startVibration(effect, attr).catch((e: BusinessError): void => {
        AppLog.warn('ui', `写入成功触感反馈失败：code=${e.code} ${e.message}`, e);
      });
    } catch (e) {
      AppLog.warn('ui', '触感反馈调用异常（本机可能不支持/未授权该 API）', e);
    }
  }

  /** 「更多 → 使用帮助」半模态内容（#147：迁移到 .bindSheet()，见 build() 的 .bindSheet 绑定） */
  @Builder
  helpSheetBuilder(): void {
    EditorHelpOverlay({
      usbMode: this.hubSnap.isUsb(),
      insetLeft: this.insetLeft,
      insetTop: this.insetTop,
      insetRight: this.insetRight,
      insetBottom: this.insetBottom,
      onClose: (): void => {
        this.helpVisible = false;
      }
    })
  }

  /**
   * 把 mapping.controls 同步到画布普通按键的 @Observed 视图状态（#33/#39）。
   * - 既有 uid 复用同一状态实例并只改字段：@ObjectLink 子组件局部刷新，ForEach 不重建节点；
   * - 仅在增/删/重排（数组内容或顺序变化）时替换 keyStates，让 ForEach 按稳定键 diff；
   * - 所有模型改动路径都经过 touch()（新增/删除/载入/面板改 type/keyRaw/拖拽/读写替换），
   *   选择/捕获/按下态/画布尺寸变化另有显式调用。
   */
  private syncKeyStates(): void {
    const controls: Array<EditControl> = this.mapping.controls;
    const next: Array<EditorKeyState> = [];
    for (let i = 0; i < controls.length; i++) {
      const c: EditControl = controls[i];
      let st: EditorKeyState | undefined = this.keyStatesByUid.get(c.uid);
      if (st === undefined) {
        st = new EditorKeyState();
        st.uid = c.uid;
        this.keyStatesByUid.set(c.uid, st);
      }
      next.push(st);
      // 只在字段确实变化时写 @Observed 属性：未受影响的按键节点不会被无谓标脏
      const vpX: number = this.toVpX(c.x);
      const vpY: number = this.toVpY(c.y);
      const selected: boolean = this.selectedUid === c.uid;
      const pressed: boolean = this.pressedCodes.includes(c.keyRaw);
      const capturing: boolean = this.capturing && this.selectedUid === c.uid;
      // #200：keyRaw=0 的占位键在画布上显示「?」（待设置键）
      const pending: boolean = c.keyRaw === 0;
      // 面板打开期间该按键「飞」到了面板徽标位：原画布位置不再显示（安卓是同一个视图被移动）；
      // 分身模式下母键隐藏，画面上只有分身（原版 DragViewContainer.java:1525 setVisibility(8)）
      const hidden: boolean = (this.selectedUid === c.uid && this.panelTab === 1) || c.type === 8;
      if (st.type !== c.type) {
        st.type = c.type;
      }
      if (st.keyRaw !== c.keyRaw) {
        st.keyRaw = c.keyRaw;
      }
      if (st.vpX !== vpX) {
        st.vpX = vpX;
      }
      if (st.vpY !== vpY) {
        st.vpY = vpY;
      }
      if (st.selected !== selected) {
        st.selected = selected;
      }
      if (st.pressed !== pressed) {
        st.pressed = pressed;
      }
      if (st.capturing !== capturing) {
        st.capturing = capturing;
      }
      if (st.pending !== pending) {
        st.pending = pending;
      }
      if (st.hidden !== hidden) {
        st.hidden = hidden;
      }
    }
    // 已删除控件的视图状态不留引用，避免 Map 持续增长
    if (this.keyStatesByUid.size !== next.length) {
      const alive: Map<string, EditorKeyState> = new Map<string, EditorKeyState>();
      for (let i = 0; i < next.length; i++) {
        alive.set(next[i].uid, next[i]);
      }
      this.keyStatesByUid = alive;
    }
    // 元素与顺序都一致时不替换 @State 数组：拖拽/改值期间 ForEach 数据源不变
    let same: boolean = this.keyStates.length === next.length;
    for (let i = 0; same && i < next.length; i++) {
      if (this.keyStates[i] !== next[i]) {
        same = false;
      }
    }
    if (!same) {
      this.keyStates = next;
    }
  }

  /**
   * 把 mapping.motions 同步到画布摇杆的 @Observed 视图状态（#33/#39）。
   * - mid 按 XyMotion 对象引用分配（motionIdsByRef）：删除/重排后剩余对象引用不变 → mid 不变，
   *   ForEach 按稳定键只做增删/移动，不重建其它摇杆节点；载入/预置/回读整体换新对象 → 新 mid 重建；
   * - 位置/尺寸/图标只在字段变化时写 @Observed 属性；数组仅在元素或顺序变化时替换。
   */
  private syncMotionStates(): void {
    const motions: Array<XyMotion> = this.mapping.motions;
    const next: Array<EditorMotionState> = [];
    const idsByRef: Map<XyMotion, string> = new Map<XyMotion, string>();
    for (let i = 0; i < motions.length; i++) {
      const m: XyMotion = motions[i];
      let mid: string | undefined = this.motionIdsByRef.get(m);
      if (mid === undefined) {
        this.motionSeq++;
        mid = 'mt-' + this.motionSeq;
      }
      idsByRef.set(m, mid);
      let st: EditorMotionState | undefined = this.motionStatesById.get(mid);
      if (st === undefined) {
        st = new EditorMotionState();
        st.mid = mid;
        this.motionStatesById.set(mid, st);
      }
      next.push(st);
      const vpX: number = this.toVpX(m.centerX);
      const vpY: number = this.toVpY(m.centerY);
      const sizeVp: number = this.motionSizeVpOf(m);
      if (st.motionId !== m.motionId) {
        st.motionId = m.motionId;
      }
      if (st.vpX !== vpX) {
        st.vpX = vpX;
      }
      if (st.vpY !== vpY) {
        st.vpY = vpY;
      }
      if (st.sizeVp !== sizeVp) {
        st.sizeVp = sizeVp;
      }
    }
    // 只保留当前仍在画布上的摇杆引用 → mid 映射，避免已删对象长期占用 Map
    this.motionIdsByRef = idsByRef;
    if (this.motionStatesById.size !== next.length) {
      const alive: Map<string, EditorMotionState> = new Map<string, EditorMotionState>();
      for (let i = 0; i < next.length; i++) {
        alive.set(next[i].mid, next[i]);
      }
      this.motionStatesById = alive;
    }
    // 元素与顺序都一致时不替换 @State 数组：拖拽/缩放期间 ForEach 数据源不变
    let same: boolean = this.motionStates.length === next.length;
    for (let i = 0; same && i < next.length; i++) {
      if (this.motionStates[i] !== next[i]) {
        same = false;
      }
    }
    if (!same) {
      this.motionStates = next;
    }
  }

  /**
   * 把子触点描述同步到画布 @Observed 视图状态（#33/#39）。
   * 稳定 uid 由 SubPointCollector 按底层 XyPoint/EditControl 对象引用分配：删中间分身、改分身数量时
   * 剩余点对象引用不变 → uid 不变（ForEach 不重建）；位置/标签/当前 points 下标只在变化时写
   * @Observed 字段；数组仅在增删/顺序变化时替换。
   */
  private syncSubPointStates(): void {
    const refs: Array<SubPoint> = this.subPointCollector.collect(this.mapping.controls);
    const next: Array<EditorSubPointState> = [];
    for (let i = 0; i < refs.length; i++) {
      const sp: SubPoint = refs[i];
      let st: EditorSubPointState | undefined = this.subPointStatesById.get(sp.uid);
      if (st === undefined) {
        st = new EditorSubPointState();
        st.uid = sp.uid;
        this.subPointStatesById.set(sp.uid, st);
      }
      next.push(st);
      const vpX: number = this.toVpX(sp.x);
      const vpY: number = this.toVpY(sp.y);
      // 分身文字 = 母键键名（蓝点固定显示「松」，不需要 label）；母键改键名时这里同步刷新
      const label: string = sp.blue ? '' : this.keyName(this.ctrlKeyByUid(sp.ctrlUid));
      if (st.ctrlUid !== sp.ctrlUid) {
        st.ctrlUid = sp.ctrlUid;
      }
      if (st.blue !== sp.blue) {
        st.blue = sp.blue;
      }
      if (st.pointIndex !== sp.pointIndex) {
        st.pointIndex = sp.pointIndex;
      }
      if (st.label !== label) {
        st.label = label;
      }
      if (st.vpX !== vpX) {
        st.vpX = vpX;
      }
      if (st.vpY !== vpY) {
        st.vpY = vpY;
      }
    }
    if (this.subPointStatesById.size !== next.length) {
      const alive: Map<string, EditorSubPointState> = new Map<string, EditorSubPointState>();
      for (let i = 0; i < next.length; i++) {
        alive.set(next[i].uid, next[i]);
      }
      this.subPointStatesById = alive;
    }
    let same: boolean = this.subPointStates.length === next.length;
    for (let i = 0; same && i < next.length; i++) {
      if (this.subPointStates[i] !== next[i]) {
        same = false;
      }
    }
    if (!same) {
      this.subPointStates = next;
    }
  }

  /**
   * 同步方向盘单例视图状态（#17）：present 控制节点挂载/卸载，vpX/vpY/sizeVp 只在变化时写 @Observed 字段。
   * direction===null 时只隐藏节点（状态保留，重新添加会被覆盖），不再依赖 renderTick 让整包 @State 重算。
   */
  private syncDirectionStates(): void {
    const d: XyDirection | null = this.mapping.direction;
    const present: boolean = d !== null;
    if (this.directionPresent !== present) {
      this.directionPresent = present;
    }
    if (d === null) {
      return;
    }
    const vpX: number = this.toVpX(d.centerX);
    const vpY: number = this.toVpY(d.centerY);
    const sizeVp: number = this.dirSizeVp();
    if (this.directionState.vpX !== vpX) {
      this.directionState.vpX = vpX;
    }
    if (this.directionState.vpY !== vpY) {
      this.directionState.vpY = vpY;
    }
    if (this.directionState.sizeVp !== sizeVp) {
      this.directionState.sizeVp = sizeVp;
    }
  }

  /**
   * 同步视角单例视图状态（#17）：present 控制节点挂载/卸载，vpX/vpY 只在变化时写 @Observed 字段
   * （固定 55vp 尺寸在 view/EditorMouseNode.ets 内，不走状态）。
   */
  private syncMouseStates(): void {
    const m: XyMouse | null = this.mapping.mouse;
    const present: boolean = m !== null;
    if (this.mousePresent !== present) {
      this.mousePresent = present;
    }
    if (m === null) {
      return;
    }
    const vpX: number = this.toVpX(m.centerX);
    const vpY: number = this.toVpY(m.centerY);
    if (this.mouseState.vpX !== vpX) {
      this.mouseState.vpX = vpX;
    }
    if (this.mouseState.vpY !== vpY) {
      this.mouseState.vpY = vpY;
    }
  }

  // ---------------- 画布普通按键手势（由 view/EditorKeyNode.ets 回调，按 uid 查当前模型） ----------------

  /** 点按键：飞到面板徽标位（安卓把按键视图本身动画到面板左上角） */
  private onKeyTap(uid: string): void {
    const c: EditControl | null = EditCodec.findControl(this.mapping, uid);
    if (c === null) {
      return;
    }
    this.openKeyConfig(c);
  }

  /**
   * #175：拖拽 move 的轻量同步 —— 只写被拖拽控件的 @Observed vpX/vpY（及带归属连线类型的连线），
   * 不再每帧 touch()（renderTick++ + 5 个全量 sync）。结束/取消仍走 touch() 做全量兜底，
   * 所以拖完后的选中/隐藏/连线/位置与原来完全一致。
   */
  private syncDraggedKeyState(uid: string): void {
    const c: EditControl | null = EditCodec.findControl(this.mapping, uid);
    if (c === null) {
      return;
    }
    const st: EditorKeyState | undefined = this.keyStatesByUid.get(uid);
    if (st !== undefined) {
      const vx: number = this.toVpX(c.x);
      const vy: number = this.toVpY(c.y);
      if (st.vpX !== vx) {
        st.vpX = vx;
      }
      if (st.vpY !== vy) {
        st.vpY = vy;
      }
    }
    // 普通按键的关联连线不随坐标变；#193 起只有一键两击(type10) 的连线端点要跟着走
    // （分身 type8 已不画归属虚线；仍调 syncLinkLines 会让它按内容比对后直接早退，无重绘开销）
    if (c.type === XyOp.TYPE_DOUBLE_POINT) {
      this.syncLinkLines();
    }
  }

  /** #175：摇杆拖拽 move 的轻量同步（只写该摇杆视图状态的坐标） */
  private syncDraggedMotionState(mid: string): void {
    const idx: number = this.motionIndexById(mid);
    if (idx < 0) {
      return;
    }
    const m: XyMotion = this.mapping.motions[idx];
    const st: EditorMotionState | undefined = this.motionStatesById.get(mid);
    if (st === undefined) {
      return;
    }
    const vx: number = this.toVpX(m.centerX);
    const vy: number = this.toVpY(m.centerY);
    if (st.vpX !== vx) {
      st.vpX = vx;
    }
    if (st.vpY !== vy) {
      st.vpY = vy;
    }
  }

  /** #175：子触点（分身/松点）拖拽 move 的轻量同步（视图坐标 + type10 归属连线） */
  private syncDraggedSubPointState(st: EditorSubPointState, c: EditControl): void {
    let x: number = c.endX;
    let y: number = c.endY;
    if (!st.blue) {
      if (st.pointIndex < 0 || st.pointIndex >= c.points.length) {
        return;
      }
      x = c.points[st.pointIndex].x;
      y = c.points[st.pointIndex].y;
    }
    const vx: number = this.toVpX(x);
    const vy: number = this.toVpY(y);
    if (st.vpX !== vx) {
      st.vpX = vx;
    }
    if (st.vpY !== vy) {
      st.vpY = vy;
    }
    this.syncLinkLines();
  }

  private onKeyDragStart(uid: string): void {
    this.dragInProgress = true;
    const c: EditControl | null = EditCodec.findControl(this.mapping, uid);
    // #154d：查空后必须先 return——此前空查未提前退出就压快照，会把「这次根本没有目标」的
    // 无效拖拽也记成一步可撤销操作，且 dragBaseX/dragBaseY 退化成 0 也没意义。
    if (c === null) {
      this.dragInProgress = false;
      return;
    }
    this.dragUid = uid;
    this.dragBaseX = c.x;
    this.dragBaseY = c.y;
    this.dragLastOffsetX = 0;
    this.dragLastOffsetY = 0;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #147：按「拖动结束」粒度压入撤销快照（在真正移动之前）
    this.pushUndoSnapshot();
  }

  private onKeyDragUpdate(uid: string, offsetX: number, offsetY: number): void {
    if (this.dragUid !== uid) {
      return;
    }
    const c: EditControl | null = EditCodec.findControl(this.mapping, uid);
    if (c === null) {
      return;
    }
    // offsetX/offsetY 是「自手势开始」的累计偏移
    this.dragLastOffsetX = offsetX;
    this.dragLastOffsetY = offsetY;
    const rawX: number = this.clamp(this.dragBaseX + this.vpToDesignX(offsetX), 0, EditorPage.DESIGN_W);
    const rawY: number = this.clamp(this.dragBaseY + this.vpToDesignY(offsetY), 0, EditorPage.DESIGN_H);
    // #147：拖拽磁吸——靠近其它控件/摇杆/方向盘/视角的中心 X/Y 时吸附并显示淡色参考线
    this.magnetSnapDesign(uid, -1, false, false, rawX, rawY);
    c.x = this.magnetOutDesignX;
    c.y = this.magnetOutDesignY;
    // #175：move 只做轻量增量同步（上一行已改模型），不再每帧 touch() 全量同步
    this.syncDraggedKeyState(uid);
    // #197（复核）：拖拽中实时重算状态条遮挡（O(n) 小扫描），拖入顶部即淡出
    this.refreshTopStatusObscured();
  }

  private onKeyDragCancel(uid: string): void {
    this.dragInProgress = false;
    this.dragUid = '';
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #175：取消后全量兜底一次，确保视图与模型一致（拖拽中只做了增量同步）
    this.touch();
  }

  private onKeyDragEnd(uid: string): void {
    this.dragInProgress = false;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #175：拖拽结束做一次全量同步兜底（选中/隐藏/连线/位置以模型为准）
    this.touch();
    // 删除判定（DragView.java:296-306）：松手时落在删除图标（dev_denoter）范围内 → 删除
    const c: EditControl | null = EditCodec.findControl(this.mapping, uid);
    if (c === null || this.delW <= 0) {
      return;
    }
    const cx: number = this.toVpX(c.x);
    const cy: number = this.toVpY(c.y);
    if (cx >= this.delX && cx <= this.delX + this.delW && cy >= this.delY && cy <= this.delY + this.delH) {
      const removedName: string = this.keyName(c.keyRaw);
      if (EditCodec.removeControl(this.mapping, uid)) {
        this.selectedUid = this.selectedUid === uid ? '' : this.selectedUid;
        this.touch();
        this.status = '已删除「' + removedName + '」';
      }
    }
  }

  // ---------------- 画布摇杆手势（由 view/EditorMotionNode.ets 回调，按稳定 mid 查当前模型） ----------------

  /** mid → 当前 mapping.motions 下标；找不到返回 -1（载入/删除后旧节点回调自动失效） */
  private motionIndexById(mid: string): number {
    const ms: Array<XyMotion> = this.mapping.motions;
    for (let i = 0; i < ms.length; i++) {
      if (this.motionIdsByRef.get(ms[i]) === mid) {
        return i;
      }
    }
    return -1;
  }

  private onMotionTap(mid: string): void {
    const idx: number = this.motionIndexById(mid);
    if (idx < 0) {
      return;
    }
    // 选中摇杆并打开它的设置（此前误设为方向盘的 id，会打开方向盘面板）
    this.selectedUid = EditConst.UID_MOTION;
    this.motionSel = idx;
    this.panelTab = 1;
    this.touch();
  }

  private onMotionPanStart(mid: string): void {
    this.dragInProgress = true;
    const idx: number = this.motionIndexById(mid);
    if (idx < 0) {
      return;
    }
    const ms: Array<XyMotion> = this.mapping.motions;
    this.dragUid = mid;
    this.motionSel = idx;
    this.dragBaseX = ms[idx].centerX;
    this.dragBaseY = ms[idx].centerY;
    this.dragLastOffsetX = 0;
    this.dragLastOffsetY = 0;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #147：按「拖动结束」粒度压入撤销快照
    this.pushUndoSnapshot();
  }

  private onMotionPanUpdate(mid: string, offsetX: number, offsetY: number): void {
    if (this.dragUid !== mid) {
      return;
    }
    const idx: number = this.motionIndexById(mid);
    if (idx < 0) {
      return;
    }
    const ms: Array<XyMotion> = this.mapping.motions;
    this.dragLastOffsetX = offsetX;
    this.dragLastOffsetY = offsetY;
    const rawX: number = this.clamp(this.dragBaseX + this.vpToDesignX(offsetX), 0, EditorPage.DESIGN_W);
    const rawY: number = this.clamp(this.dragBaseY + this.vpToDesignY(offsetY), 0, EditorPage.DESIGN_H);
    // #163：摇杆拖拽接入磁吸——排除自身下标，否则候选点里永远有「自己这一帧还没写回的旧坐标」
    this.magnetSnapDesign('', idx, false, false, rawX, rawY);
    ms[idx].centerX = this.magnetOutDesignX;
    ms[idx].centerY = this.magnetOutDesignY;
    // #175：摇杆拖拽 move 只增量同步它自己的视图坐标
    this.syncDraggedMotionState(mid);
    this.refreshTopStatusObscured(); // #197：实时重算顶部状态条
  }

  private onMotionPanCancel(mid: string): void {
    this.dragInProgress = false;
    this.dragUid = '';
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    this.touch();
  }

  private onMotionPanEnd(mid: string): void {
    this.dragInProgress = false;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #175：结束做全量同步兜底（拖拽中只做了增量同步）
    this.touch();
    // 拖到删除图标（dev_denoter）上松手 = 删除
    if (this.dragUid !== mid) {
      return;
    }
    const idx: number = this.motionIndexById(mid);
    if (idx < 0) {
      return;
    }
    const ms: Array<XyMotion> = this.mapping.motions;
    const cx: number = this.toVpX(ms[idx].centerX);
    const cy: number = this.toVpY(ms[idx].centerY);
    if (this.delW > 0 && cx >= this.delX && cx <= this.delX + this.delW &&
      cy >= this.delY && cy <= this.delY + this.delH) {
      const rest: Array<XyMotion> = ms.slice(0, idx).concat(ms.slice(idx + 1));
      this.mapping.motions = rest;
      this.motionSel = 0;
      if (this.selectedUid === EditConst.UID_MOTION) {
        this.selectedUid = '';
        this.panelTab = 0;
      }
      this.touch();
      this.status = '已删除摇杆';
    }
  }

  private onMotionPinchStart(mid: string): void {
    const idx: number = this.motionIndexById(mid);
    if (idx < 0) {
      return;
    }
    const ms: Array<XyMotion> = this.mapping.motions;
    // 多摇杆时必须用回调自身对应的 mid 查当前下标，不能读 this.motionSel（可能是上一次选中的另一个摇杆）
    this.motionSel = idx;
    this.pinchBaseR = ms[idx].r;
    // #181：捏合起手压一次快照，整段捏合只占一个撤销位
    this.pushUndoSnapshot();
  }

  private onMotionPinchUpdate(mid: string, scale: number): void {
    const idx: number = this.motionIndexById(mid);
    if (idx < 0) {
      return;
    }
    const ms: Array<XyMotion> = this.mapping.motions;
    ms[idx].r = this.clamp(this.pinchBaseR * scale, 40, 600);
    // 同方向盘：UI 改动半径后清回显，避免编码仍写旧 rDevice（#3）
    ms[idx].hasRDevice = false;
    ms[idx].rDevice = 0;
    this.touch();
  }

  // ---------------- 画布方向盘/视角手势（由 view/EditorDirectionNode.ets、view/EditorMouseNode.ets 回调） ----------------

  private onDirectionTap(): void {
    this.selectedUid = EditConst.UID_DIRECTION;
    this.panelTab = 1;
    this.touch();
  }

  private onDirectionPanStart(): void {
    this.dragInProgress = true;
    if (this.mapping.direction === null) {
      return;
    }
    this.dragUid = EditConst.UID_DIRECTION;
    this.dragBaseX = this.mapping.direction.centerX;
    this.dragBaseY = this.mapping.direction.centerY;
    this.dragLastOffsetX = 0;
    this.dragLastOffsetY = 0;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #147：按「拖动结束」粒度压入撤销快照
    this.pushUndoSnapshot();
  }

  private onDirectionPanUpdate(offsetX: number, offsetY: number): void {
    if (this.dragUid !== EditConst.UID_DIRECTION || this.mapping.direction === null) {
      return;
    }
    this.dragLastOffsetX = offsetX;
    this.dragLastOffsetY = offsetY;
    const rawX: number = this.clamp(this.dragBaseX + this.vpToDesignX(offsetX), 0, EditorPage.DESIGN_W);
    const rawY: number = this.clamp(this.dragBaseY + this.vpToDesignY(offsetY), 0, EditorPage.DESIGN_H);
    // #163：方向盘拖拽接入磁吸——排除方向盘自身，否则候选点里永远有它自己这一帧还没写回的旧坐标
    this.magnetSnapDesign('', -1, true, false, rawX, rawY);
    this.mapping.direction.centerX = this.magnetOutDesignX;
    this.mapping.direction.centerY = this.magnetOutDesignY;
    // #175：方向盘拖拽 move 只增量同步单例状态（O(1)，无数组分配）
    this.syncDirectionStates();
    this.refreshTopStatusObscured(); // #197：实时重算顶部状态条
  }

  private onDirectionPanCancel(): void {
    this.dragInProgress = false;
    this.dragUid = '';
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    this.touch();
  }

  private onDirectionPanEnd(): void {
    this.dragInProgress = false;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #175：结束做全量同步兜底（拖拽中只做了增量同步）
    this.touch();
    // 拖到删除图标（dev_denoter）上松手 = 删除（DragView.java:296-306）
    if (this.dragUid !== EditConst.UID_DIRECTION || this.mapping.direction === null) {
      return;
    }
    const cx: number = this.toVpX(this.mapping.direction.centerX);
    const cy: number = this.toVpY(this.mapping.direction.centerY);
    if (this.delW > 0 && cx >= this.delX && cx <= this.delX + this.delW &&
      cy >= this.delY && cy <= this.delY + this.delH) {
      this.mapping.direction = null;
      if (this.selectedUid === EditConst.UID_DIRECTION) {
        this.selectedUid = '';
        this.panelTab = 0;
      }
      this.touch();
      this.status = '已删除方向盘';
    }
  }

  private onDirectionPinchStart(): void {
    if (this.mapping.direction !== null) {
      this.pinchBaseR = this.mapping.direction.r;
      // #181：捏合起手压一次快照，整段捏合只占一个撤销位
      this.pushUndoSnapshot();
    }
  }

  private onDirectionPinchUpdate(scale: number): void {
    if (this.mapping.direction === null) {
      return;
    }
    // 缩放改半径（安卓视图尺寸=r*2，捏合缩放即调 r）；UI 改动半径后必须清 hasRDevice/rDevice，
    // 否则编码仍用回读的旧 rDevice（#3，EditModel 约定由 EditorPage 负责）
    this.mapping.direction.r = this.clamp(this.pinchBaseR * scale, 40, 600);
    this.mapping.direction.hasRDevice = false;
    this.mapping.direction.rDevice = 0;
    this.touch();
  }

  private onMouseTap(): void {
    // 选中视角并打开它的设置（此前误设为方向盘的 id）
    this.selectedUid = EditConst.UID_MOUSE;
    this.panelTab = 1;
    this.touch();
  }

  private onMousePanStart(): void {
    this.dragInProgress = true;
    if (this.mapping.mouse === null) {
      return;
    }
    this.dragUid = EditConst.UID_MOUSE;
    this.dragBaseX = this.mapping.mouse.centerX;
    this.dragBaseY = this.mapping.mouse.centerY;
    this.dragLastOffsetX = 0;
    this.dragLastOffsetY = 0;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #147：按「拖动结束」粒度压入撤销快照
    this.pushUndoSnapshot();
  }

  private onMousePanUpdate(offsetX: number, offsetY: number): void {
    if (this.dragUid !== EditConst.UID_MOUSE || this.mapping.mouse === null) {
      return;
    }
    this.dragLastOffsetX = offsetX;
    this.dragLastOffsetY = offsetY;
    const rawX: number = this.clamp(this.dragBaseX + this.vpToDesignX(offsetX), 0, EditorPage.DESIGN_W);
    const rawY: number = this.clamp(this.dragBaseY + this.vpToDesignY(offsetY), 0, EditorPage.DESIGN_H);
    // #163：视角拖拽接入磁吸——排除视角自身，否则候选点里永远有它自己这一帧还没写回的旧坐标
    this.magnetSnapDesign('', -1, false, true, rawX, rawY);
    this.mapping.mouse.centerX = this.magnetOutDesignX;
    this.mapping.mouse.centerY = this.magnetOutDesignY;
    // #175：视角拖拽 move 只增量同步单例状态（O(1)，无数组分配）
    this.syncMouseStates();
    this.refreshTopStatusObscured(); // #197：实时重算顶部状态条
  }

  private onMousePanCancel(): void {
    this.dragInProgress = false;
    this.dragUid = '';
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    this.touch();
  }

  private onMousePanEnd(): void {
    this.dragInProgress = false;
    this.guideLines = [];
    this.rebuildMergedCanvasLines();
    // #175：结束做全量同步兜底（拖拽中只做了增量同步）
    this.touch();
    // 拖到删除图标（dev_denoter）上松手 = 删除
    if (this.dragUid !== EditConst.UID_MOUSE || this.mapping.mouse === null) {
      return;
    }
    const cx: number = this.toVpX(this.mapping.mouse.centerX);
    const cy: number = this.toVpY(this.mapping.mouse.centerY);
    if (this.delW > 0 && cx >= this.delX && cx <= this.delX + this.delW &&
      cy >= this.delY && cy <= this.delY + this.delH) {
      // #121B：拖删同样要置抑制标记，否则随后物理鼠标一动，刚拖走删除的视角会在默认位复活
      this.removeMouse();
    }
  }

  private current(): EditControl | null {
    return EditCodec.findControl(this.mapping, this.selectedUid);
  }

  private currentType(): number {
    const tick: number = this.renderTick; // 建立 @State 依赖：嵌套对象字段变化时重算
    const c: EditControl | null = this.current();
    return c === null ? 1 : c.type;
  }

  private currentKeyRaw(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.keyRaw;
  }

  private keyName(code: number): string {
    return editorKeyName(code);
  }

  /**
   * 输入事件进入编辑器。
   * 键盘按键：对齐安卓 DragViewContainer.java:2283-2374 的 a(key, action, mode)
   *   - 设置面板打开时：按键用于「绑定按键」
   *   - 否则按下(action==1)一个键：
   *       · 该键已有映射 → 只选中它（DragViewContainer.java:2294-2296 仅切换按下态，不打开面板）
   *       · 没有 → 在画面中央生成该键的透明按键（默认类型：普通点击），可直接拖动
   * 摇杆 / 视角：对齐 ControllerAdapter$1.java:241-243 与 :417
   *   - 摇杆坐标不为 0 → 生成摇杆（KEY_LS=10001）
   *   - 鼠标位移不为 0 → 生成视角（KEY_MOUSE=10003）
   */
  /**
   * 消费预置页「载入到编辑器」的暂存预置（预置→编辑器→写入键盘 的闭环）。
   * 必须在 aboutToAppear 与 onShown 都调用：从编辑器进预置页再返回时页面不重建，
   * aboutToAppear 不会执行；onShown（NavDestination 每次显示都触发）补上这条路径。
   */
  private consumePendingPreset(): void {
    const pending: string | undefined = AppStorage.get<string>('editor.pendingPreset');
    if (pending === undefined || pending.length === 0) {
      return;
    }
    // #15：当前有未保存修改时先二次确认；取消则保留当前编辑内容（并丢弃暂存，避免下次显示再弹）
    if (this.isDirty()) {
      this.askDiscardChanges('载入预置会替换当前未保存的编辑内容，确定放弃修改吗？', () => {
        AppStorage.setOrCreate<string>('editor.pendingPreset', '');
        this.applyPendingPreset(pending);
      }, () => {
        AppStorage.setOrCreate<string>('editor.pendingPreset', '');
        this.status = '已取消载入预置：保留当前编辑内容';
      });
      return;
    }
    AppStorage.setOrCreate<string>('editor.pendingPreset', '');
    this.applyPendingPreset(pending);
  }

  /**
   * 首页「微调当前键位」为 USB D4 写入成功后自动保存的本地副本名
   * （USB 无回读 → 用本地镜像作基线；BLE 不走这个入口）。
   */
  private consumePendingSaved(): void {
    const name: string | undefined = AppStorage.get<string>('editor.pendingSavedName');
    if (name === undefined || name.length === 0) {
      return;
    }
    AppStorage.setOrCreate<string>('editor.pendingSavedName', '');
    if (this.isDirty()) {
      this.askDiscardChanges('载入当前设备配置会替换当前未保存的编辑内容，确定放弃修改吗？', () => {
        this.doLoad(name);
      }, () => {
        this.status = '已取消载入当前设备配置：保留当前编辑内容';
      });
      return;
    }
    this.doLoad(name);
    AppLog.info('ui', `已载入当前设备本地副本：${name}`);
  }

  /** 真正载入暂存预置（#9：传当前设备类型与屏幕比例选行；#15：成功后刷新 dirty 基线；失败不替换当前内容） */
  private applyPendingPreset(pending: string): void {
    const loaded: EditMapping = EditCodec.fromPresetText(pending, this.mapping.gameId, XyConst.SLOT_A,
      this.currentDeviceType(), this.currentRatio());
    if (EditCodec.lastPresetError.length > 0) {
      this.status = '预置载入失败：' + EditCodec.lastPresetError;
      return;
    }
    this.mapping = loaded;
    // #154a：整份映射替换，清空旧的撤销/重做历史（防止撤销跳回替换前那份无关映射）
    this.resetUndoHistory();
    this.mouseRemovedByUser = false;
    this.macroActionRevision++;
    // #40：暂存预置同样统一 screenMin 口径
    this.mapping.screenMin = this.screenMin();
    if (this.hubSnap.type >= 0) {
      this.mapping.deviceType = this.hubSnap.type;
    }
    this.selectedUid = '';
    // 来源是预置页的暂存文本（列表里没有对应文件名），不保留旧来源标记（独立验收低-6）
    this.loadedFrom = '';
    this.loadedSavedName = '';
    this.markClean();
    // #172：整份载入已替换当前内容 → 旧的自动存档草稿过期，清掉避免下次进入误提示
    EditStore.clearAuto();
    this.touch();
    this.reloadGameBackground();
    this.status = '已载入预置：' + EditCodec.summary(this.mapping);
  }

  private handleInput(ev: HjInputEvent): void {
    // #123C：按下态跟踪必须先于 pageCovered/busy 早退，否则忙碌（保存/读取）期间松开的抬起帧会被丢弃，
    // 该键会长期停在 0.5 透明度「按下」态，直到下次再按/松才清（doWrite/readToEditor 的 finally 另有补清）。
    if (ev.kind === HjEventKind.KEY) {
      const i: number = this.pressedCodes.indexOf(ev.code);
      if (ev.action === 1 && i < 0) {
        const pc: Array<number> = this.pressedCodes.slice();
        pc.push(ev.code);
        this.pressedCodes = pc;
      } else if (ev.action === 0 && i >= 0) {
        const pc: Array<number> = this.pressedCodes.slice();
        pc.splice(i, 1);
        this.pressedCodes = pc;
      }
      // 按下态影响按键节点 opacity（@Observed 字段），同步给视图状态
      this.syncKeyStates();
    }
    // 被其它页面覆盖（如「去设备测试」）期间不处理输入：EditorPage 还在栈里、监听器仍在，不能误改映射。
    // #15：写入/读取键盘期间同样忽略输入，避免「写入期间的新编辑被写完后的基线刷新误标为已保存」。
    if (this.pageCovered || this.busy) {
      return;
    }
    // #86：使用帮助是模态浮层，物理键事件不经过 UI 命中测试，必须在这里显式挡住：
    // 否则帮助打开期间按未占用的键会在画布新增控件，捕获中还会改写 keyRaw。
    // 放在按下态跟踪之后：浮层关闭后按键高亮状态仍然正确。
    if (this.helpVisible) {
      return;
    }
    // #118：引导卡显示期间画布 `.enabled(false)` 整体冻结，但物理按键/摇杆/鼠标事件和工具栏「添加」入口
    // 都绕过 UI 命中测试，不挡住的话会在卡片下方新增不可见/不可拖的控件，退出时还会误报未保存修改。
    if (this.guideCardShowing()) {
      return;
    }
    // #82：宏面板打开时只处理「等物理按键绑定宏」的捕获（只认按下帧）；其它输入一律隔离
    if (this.macroBindId > 0) {
      if (ev.kind === HjEventKind.KEY && ev.action === 1) {
        this.applyMacroBind(ev.code);
      }
      return;
    }
    if (this.macroPanelOpen) {
      return;
    }
    // #60：切换数据(4)/保存到本地(5)等浮层打开时隔离物理输入：不新增/不选中/不改映射/不关浮层。
    // 面板（1）内的捕获分支由后面各自的门禁处理；这里放行 0（无浮层）与 1（设置面板）。
    // 放在按下态跟踪之后：浮层打开期间仍能正确清除松手状态，避免按键高亮卡住。
    if (this.panelTab !== 0 && this.panelTab !== 1) {
      return;
    }
    if (ev.kind === HjEventKind.JOYSTICK) {
      // #14：只在无浮层（panelTab===0）时自动新建摇杆；切换数据/保存浮层打开时不误添控件。
      // 130 帧左右摇杆各发一路（motionId 1=左 2=右）；V2/HY 摇杆帧恒为左摇杆（motionId=1）。
      // 新建摇杆的 motionId 取事件值，保证「按右摇杆生成的是右摇杆」。
      if (this.panelTab === 0 && (ev.x !== 0 || ev.y !== 0) && this.mapping.motions.length === 0) {
        this.addMotion(ev.motionId);
      }
      return;
    }
    if (ev.kind === HjEventKind.MOUSE_MOVE) {
      // #121B：用户显式删除视角后抑制自动重建，否则下一次物理鼠标移动会在默认位把刚删的视角复活。
      if (this.panelTab === 0 && (ev.x !== 0 || ev.y !== 0) && this.mapping.mouse === null &&
        !this.mouseRemovedByUser) {
        this.toggleMouse();
      }
      return;
    }
    if (ev.kind !== HjEventKind.KEY) {
      return;
    }
    // 连续点击的「开关键（全局）」捕获：写入映射对象的 repeatSwitch（原版 a(int,int) :146-156 → setRepeatClickSwitch）。
    // 必须排在「重绑定当前键」之前，否则会被当成给当前按键换键。
    // 仅在设置面板打开时生效（关闭面板已清标记，这里再加一道 panelTab 门禁，防残留标志吞键）。
    if (this.repeatCapture && this.panelTab === 1 && this.currentType() === XyOp.TYPE_AUTO_CLICK) {
      if (ev.action !== 1) {
        return;
      }
      this.repeatCapture = false;
      // 原版 DragViewConfigKeyRepeatUtman.java:149-151：鼠标键（i.f(code)：键码 25-29 或 34-38）
      // 与滚轮键（10007/10008）不能作为开关键，提示 key_repeat_tips_no_mouse
      const isMouseKey: boolean = (ev.code >= 25 && ev.code <= 29) || (ev.code >= 34 && ev.code <= 38) ||
        ev.code === 10007 || ev.code === 10008;
      if (isMouseKey) {
        this.status = '暂不支持鼠标按键作为开关键，请使用键盘按键';
        return;
      }
      // #181：开关键写入前压撤销快照
      this.pushUndoSnapshot();
      this.mapping.repeatSwitch = ev.code;
      // #52A：重新捕获开关键后清掉回读的设备字节回显，编码器才会按新 repeatSwitch 查表
      this.mapping.repeatSwitchDevice = -1;
      this.touch();
      this.status = '已设置开关键：' + this.keyName(ev.code);
      return;
    }
    // 捕获分支统一只认「按下帧」（ev.action === 1），防止松手抬起帧误绑定（#14）
    if (this.panelTab === 1 && this.capturing && this.dirCaptureSlot >= 0 &&
      this.isDirectionSelected() && ev.action === 1) {
      this.applyDirKey(ev.code);
      return;
    }
    // #117：静步触发键捕获（与方向四键捕获同组互斥，dirCaptureSlot 会在开始捕获时被清为 -1）
    if (this.panelTab === 1 && this.capturing && this.dirWalkCapture &&
      this.isDirectionSelected() && ev.action === 1) {
      this.applyWalkKey(ev.code);
      return;
    }
    // 摇杆的疾跑锁定键捕获（同样只认按下帧，且仅设置面板打开时生效）
    if (this.lockCapture && this.panelTab === 1 && this.isMotionSelected() && ev.action === 1) {
      this.setMotionLockRun(ev.code);
      this.lockCapture = false;
      this.status = '已设置疾跑锁定键：' + this.keyName(ev.code);
      return;
    }
    if (this.panelTab === 1 && this.capturing && ev.action === 1) {
      const cur: EditControl | null = this.current();
      if (cur !== null) {
        // #181：重新绑定按键前压撤销快照（键码未变则不压）
        if (cur.keyRaw !== ev.code) {
          this.pushUndoSnapshot();
        }
        cur.keyRaw = ev.code;
        this.capturing = false;
        this.status = '已绑定：' + this.keyName(ev.code);
        this.touch();
      }
      return;
    }
    // #200：待设置键（?）等一个键 —— 按下哪个键，它就是这个键。
    // 放在捕获分支之后（捕获优先），但放在「panelTab===1 直接 return」之前：
    // 用户点开「?」看完说明后，直接按一个键也应当完成绑定（与安卓待设置键一致）。
    if (ev.action === 1) {
      const pending: EditControl | null = this.findStandbyControl();
      if (pending !== null) {
        this.pushUndoSnapshot();
        pending.keyRaw = ev.code;
        pending.label = this.keyName(ev.code);
        this.capturing = false;
        this.selectedUid = pending.uid;
        this.touch();
        this.status = '已把待设置键设为「' + this.keyName(ev.code) + '」';
        return;
      }
    }
    if (ev.action !== 1 || this.panelTab === 1) {
      return;
    }
    const exist: EditControl | null = this.findByKey(ev.code);
    if (exist !== null) {
      // 与安卓一致：同键重复按只选中并高亮，不打开设置面板（要改设置就点它）
      this.selectedUid = exist.uid;
      this.touch();
      this.status = '已选中：' + this.keyName(ev.code);
      return;
    }
    // #147：新增控件（物理按键新建）——压入撤销快照
    this.pushUndoSnapshot();
    const c: EditControl = this.addControlAtFreeSpot(1);
    c.keyRaw = ev.code;
    c.label = this.keyName(ev.code);
    this.selectedUid = c.uid;
    this.panelTab = 0;
    this.touch();
    this.status = '已添加「' + this.keyName(ev.code) + '」：拖到游戏按钮上，点它可改功能';
  }

  /** 按键背景图：与安卓 DragViewKey.java 的 getTheme().l 一一对应（single_key_mode_*）；映射表在 EditorKeyNode.ets */
  private keyImage(type: number): Resource {
    return editorKeyImage(type);
  }

  /** 演示：模拟按下一个键（等价于键盘事件），用于无键盘环境验证按键生成与外观 */
  /**
   * 演示按键（无键盘时验证）：按顺序模拟 K3 常用键盘键的按下事件，用来新增/选中控件。
   * #47：原来用的 30..33（侧键A/B/X/Y，非 K3 键盘键）与 44..46（未收录键码）既显示成「#44」，
   * 也无法被 XiaoyaoCodec.keyToDevice() 编码进设备（返回 0）→ 改为 A/S/D/F/空格/Q/E，
   * 均为 HjKeyCode.NAMES 已收录且 keyToDevice 有有效 usage 的键。
   */
  private static readonly DEMO_KEY_CODES: Array<number> = [107, 108, 109, 110, 134, 93, 95];

  private demoKeyPress(): void {
    const codes: Array<number> = EditorPage.DEMO_KEY_CODES;
    const c: number = codes[this.mapping.controls.length % codes.length];
    const ev: HjInputEvent = new HjInputEvent();
    ev.kind = HjEventKind.KEY;
    ev.action = 1;
    ev.code = c;
    this.handleInput(ev);
  }

  private findByKey(code: number): EditControl | null {
    const controls: Array<EditControl> = this.mapping.controls;
    for (let i = 0; i < controls.length; i++) {
      if (controls[i].keyRaw === code) {
        return controls[i];
      }
    }
    return null;
  }

  /** 构造一个居中的默认方向盘（设计坐标，r 以屏幕像素给一个可用的初值） */
  private buildDirection(): XyDirection {
    const d: XyDirection = new XyDirection();
    d.centerX = 1440;
    d.centerY = 1620;
    d.r = 75;
    // 默认方向键取安卓 DragViewConfigDorNormalUtman.java:91-94：上 94 / 下 108 / 左 107 / 右 109
    d.up = 94;
    d.right = 109;
    d.down = 108;
    d.left = 107;
    // #117：新基准门控改为 walkKey>0（z1/yz.java:33-41），walkOn 只是展示/持久化字段；
    // 新建方向盘不再默认 walkOn=1，否则 walkKey=0 时会被编码器写出脏尾 [84 00 82] 且记录数 +1。
    // 静步触发键需用户在设置面板主动「设置静步键」捕获后才会写入（见 startWalkKeyCapture/applyWalkKey）。
    d.walkOn = 0;
    d.walkKey = 0;
    return d;
  }

  /**
   * 新建摇杆。
   * @param motionId 事件携带的摇杆编号（1=左 2=右）；<=0 时（「添加摇杆」备用入口）按已有数量顺延
   */
  private addMotion(motionId: number = 0): void {
    // #147：新增控件——压入撤销快照
    this.pushUndoSnapshot();
    const m: XyMotion = new XyMotion();
    m.motionId = motionId > 0 ? motionId : this.mapping.motions.length + 1;
    m.centerX = 4320;
    m.centerY = 1620;
    // 默认半径 = 安卓新建摇杆视图 60dp（MotionBean r=半宽；换算到默认短边域 ≈ 82）
    m.r = 82;
    m.lockRun = 0;
    // 用新数组替换而不是原地 push：原地 push 不会触发 ArkUI 对 @State 的重绘，摇杆不会出现在画布上
    const ms: Array<XyMotion> = this.mapping.motions.slice();
    ms.push(m);
    this.mapping.motions = ms;
    this.motionSel = ms.length - 1;
    this.selectedUid = EditConst.UID_MOTION;
    this.panelTab = 0;
    this.touch();
    this.status = `已添加${m.motionId === 2 ? '右' : '左'}摇杆：拖到游戏里的摇杆位置，点它可改设置`;
  }

  /**
   * #121B：MOUSE_MOVE 自动新建视角的唯一入口（物理鼠标移动且当前无视角时调用）。
   * 工具栏菜单不再调用这个方法——它在「有视角」时会被误用为删除（见 addMouseOnly/confirmRemoveMouse）。
   */
  private toggleMouse(): void {
    if (this.mapping.mouse !== null) {
      // #147：删除视角——压入撤销快照
      this.pushUndoSnapshot();
      this.mapping.mouse = null;
      if (this.selectedUid === EditConst.UID_MOUSE) {
        this.selectedUid = '';
        this.panelTab = 0;
      }
      this.status = '已移除视角';
    } else {
      // #147：新增视角——压入撤销快照
      this.pushUndoSnapshot();
      const mo: XyMouse = new XyMouse();
      // 放在画面右下方：与默认居中的摇杆（4320,1620）错开，也避开顶部的工具栏
      mo.centerX = 4320;
      mo.centerY = 2700;
      // moveSpeed 直接设 32：安卓新建 MouseBean 虽不写字段（=0），但读取与编码时 0 一律兜底为 32
      // （MouseBean.java:165-170 的 getMoveSpeed()；acf.java:26 写该值）——语义上新建即是 32
      mo.moveSpeed = 32;
      this.mapping.mouse = mo;
      this.selectedUid = EditConst.UID_MOUSE;
      this.panelTab = 0;
      this.status = '已添加视角：拖到游戏里的小眼睛位置，点它可改设置';
    }
    this.touch();
  }

  /**
   * #121B：工具栏「添加视角（备用入口）」的唯一写入口——已有视角时只提示、不删除；
   * 无视角才新建。用户显式新增后清掉 mouseRemovedByUser，恢复 MOUSE_MOVE 的自动重建能力。
   */
  private addMouseOnly(): void {
    if (this.mapping.mouse !== null) {
      this.status = '已有视角：如需移动请直接拖动，不会新建';
      return;
    }
    // #147：新增控件——压入撤销快照
    this.pushUndoSnapshot();
    const mo: XyMouse = new XyMouse();
    mo.centerX = 4320;
    mo.centerY = 2700;
    mo.moveSpeed = 32;
    this.mapping.mouse = mo;
    this.selectedUid = EditConst.UID_MOUSE;
    this.panelTab = 0;
    this.mouseRemovedByUser = false;
    this.touch();
    this.status = '已添加视角：拖到游戏里的小眼睛位置，点它可改设置';
  }

  /** #121B：工具栏「移除视角（需确认）」二次确认，避免一次误触即删除视角 */
  private confirmRemoveMouse(): void {
    if (this.mapping.mouse === null) {
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '移除视角？',
        message: '将删除当前视角控件；需要时可重新添加，但位置需要重新设置。',
        autoCancel: true,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '移除',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            // #147：删除控件——压入撤销快照（在真正删除之前）
            this.pushUndoSnapshot();
            this.removeMouse();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '移除视角确认弹窗打开失败', e);
    }
  }

  /** #121B：真正执行视角删除并置抑制标记——拖到删除区（onMousePanEnd）与菜单确认删除共用 */
  private removeMouse(): void {
    this.mapping.mouse = null;
    if (this.selectedUid === EditConst.UID_MOUSE) {
      this.selectedUid = '';
      this.panelTab = 0;
    }
    // 抑制 MOUSE_MOVE 自动重建：不设这个标记的话，用户刚删掉的视角会在下一次物理鼠标移动时
    // 在默认位 (4320,2700) 复活，原拖拽位置/设置全部丢失（#121B 核心问题）。
    this.mouseRemovedByUser = true;
    this.touch();
    this.status = '已移除视角';
  }

  private toVpX(designX: number): number {
    return this.canvasW <= 0 ? 0 : designX / EditorPage.DESIGN_W * this.canvasW;
  }

  private toVpY(designY: number): number {
    return this.canvasH <= 0 ? 0 : designY / EditorPage.DESIGN_H * this.canvasH;
  }

  private vpToDesignX(vp: number): number {
    return this.canvasW <= 0 ? 0 : vp / this.canvasW * EditorPage.DESIGN_W;
  }

  private vpToDesignY(vp: number): number {
    return this.canvasH <= 0 ? 0 : vp / this.canvasH * EditorPage.DESIGN_H;
  }

  private clamp(v: number, min: number, max: number): number {
    return v < min ? min : (v > max ? max : v);
  }

  /**
   * #174：新按键的落点——不再固定堆在画布正中 (2880,1620)。
   * 从主键位出发按方形环逐圈级联错开（步长 48vp 按画布换算），跳过与现有按键/摇杆/方向盘/视角
   * 中心重合的候选点，并按边界 clamp；所有环都占满时用现有控件数线性错开兜底。
   */
  private nextNewControlCenter(): Array<number> {
    const cx: number = EditorPage.NEW_KEY_CENTER_X;
    const cy: number = EditorPage.NEW_KEY_CENTER_Y;
    const stepX: number = this.canvasW > 0 ? this.vpToDesignX(EditorPage.NEW_KEY_STAGGER_VP)
      : EditorPage.STAGGER_FALLBACK_DESIGN;
    const stepY: number = this.canvasH > 0 ? this.vpToDesignY(EditorPage.NEW_KEY_STAGGER_VP)
      : EditorPage.STAGGER_FALLBACK_DESIGN;
    const marginX: number = this.canvasW > 0 ? this.vpToDesignX(EditorPage.NEW_KEY_EDGE_MARGIN_VP)
      : EditorPage.STAGGER_FALLBACK_DESIGN;
    const marginY: number = this.canvasH > 0 ? this.vpToDesignY(EditorPage.NEW_KEY_EDGE_MARGIN_VP)
      : EditorPage.STAGGER_FALLBACK_DESIGN;
    for (let ring: number = 0; ring <= EditorPage.NEW_KEY_MAX_RING; ring++) {
      for (let dy: number = -ring; dy <= ring; dy++) {
        for (let dx: number = -ring; dx <= ring; dx++) {
          if (Math.max(Math.abs(dx), Math.abs(dy)) !== ring) {
            continue;
          }
          const x: number = this.clamp(cx + dx * stepX, marginX, EditorPage.DESIGN_W - marginX);
          const y: number = this.clamp(cy + dy * stepY, marginY, EditorPage.DESIGN_H - marginY);
          if (!this.isNewControlSlotTaken(x, y, stepX, stepY)) {
            return [x, y];
          }
        }
      }
    }
    const n: number = this.mapping.controls.length;
    const fx: number = this.clamp(cx + ((n % 7) - 3) * stepX, marginX, EditorPage.DESIGN_W - marginX);
    const fy: number = this.clamp(cy + (((Math.floor(n / 7)) % 5) - 2) * stepY, marginY,
      EditorPage.DESIGN_H - marginY);
    return [fx, fy];
  }

  /** #174：候选落点是否离某个已有控件中心太近（同一格 / 半个步长内视为已占用） */
  private isNewControlSlotTaken(x: number, y: number, stepX: number, stepY: number): boolean {
    const tolX: number = stepX * EditorPage.NEW_KEY_TAKEN_RATIO;
    const tolY: number = stepY * EditorPage.NEW_KEY_TAKEN_RATIO;
    const controls: Array<EditControl> = this.mapping.controls;
    for (let i = 0; i < controls.length; i++) {
      if (Math.abs(controls[i].x - x) < tolX && Math.abs(controls[i].y - y) < tolY) {
        return true;
      }
    }
    const motions: Array<XyMotion> = this.mapping.motions;
    for (let i = 0; i < motions.length; i++) {
      if (Math.abs(motions[i].centerX - x) < tolX && Math.abs(motions[i].centerY - y) < tolY) {
        return true;
      }
    }
    if (this.mapping.direction !== null &&
      Math.abs(this.mapping.direction.centerX - x) < tolX &&
      Math.abs(this.mapping.direction.centerY - y) < tolY) {
      return true;
    }
    if (this.mapping.mouse !== null &&
      Math.abs(this.mapping.mouse.centerX - x) < tolX &&
      Math.abs(this.mapping.mouse.centerY - y) < tolY) {
      return true;
    }
    return false;
  }

  /** #174：按空闲落点新增控件（物理键 / 宏键共用） */
  private addControlAtFreeSpot(type: number): EditControl {
    const pos: Array<number> = this.nextNewControlCenter();
    return EditCodec.addControl(this.mapping, type, pos[0], pos[1]);
  }

  private screenMin(): number {
    try {
      const d = display.getDefaultDisplaySync();
      return Math.min(d.width, d.height);
    } catch (e) {
      return EditConst.SCREEN_MIN_DEFAULT;
    }
  }

  private loadSavedList(): void {
    try {
      this.savedList = EditStore.list();
    } catch (e) {
      this.savedList = [];
    }
  }

  private loadPresetNames(): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const rm: resourceManager.ResourceManager = ctx.resourceManager;
      const files: Array<string> = rm.getRawFileListSync('presets_raw');
      const names: Array<string> = [];
      for (let i = 0; i < files.length; i++) {
        if (files[i].endsWith('.d')) {
          names.push(files[i].substring(0, files[i].length - 2));
        }
      }
      this.presetNames = names;
      this.presetIndex = names.length > 0 ? 0 : -1;
    } catch (e) {
      this.presetNames = [];
      this.presetIndex = -1;
    }
  }

  private importPreset(): void {
    if (this.presetIndex < 0 || this.presetIndex >= this.presetNames.length) {
      return;
    }
    const name: string = this.presetNames[this.presetIndex];
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const rm: resourceManager.ResourceManager = ctx.resourceManager;
      const bytes: Uint8Array = rm.getRawFileContentSync(`presets_raw/${name}.d`);
      const text: string = util.TextDecoder.create('utf-8').decodeToString(bytes);
      // #9：传当前设备类型与屏幕比例，走 XyPresetBridge.fromDotTextAt 多行选行
      const loaded: EditMapping = EditCodec.fromPresetText(text, this.mapping.gameId, XyConst.SLOT_A,
        this.currentDeviceType(), this.currentRatio());
      if (EditCodec.lastPresetError.length > 0) {
        this.status = `导入预置失败：${EditCodec.lastPresetError}`;
        return;
      }
      this.mapping = loaded;
      // #154a：整份映射替换（导入预置），清空旧的撤销/重做历史
      this.resetUndoHistory();
      this.mouseRemovedByUser = false;
      this.macroActionRevision++;
      // #40：预置里 screenMin 为默认短边，导入后统一到当前屏幕短边，避免画布/写入半径偏差
      this.mapping.screenMin = this.screenMin();
      if (this.hubSnap.type >= 0) {
        this.mapping.deviceType = this.hubSnap.type;
      }
      this.loadedFrom = '预置:' + name;
      this.loadedSavedName = '';
      this.selectedUid = '';
      // 载入替换后刷新未保存基线（#15）
      this.markClean();
      // #172：整份载入已替换当前内容 → 旧的自动存档草稿过期
      EditStore.clearAuto();
      this.touch();
      this.reloadGameBackground();
      this.status = `已导入预置 ${name}：${EditCodec.summary(this.mapping)}`;
    } catch (e) {
      this.status = `导入预置失败：${(e as BusinessError).code}`;
    }
  }

  /**
   * 读取键盘 A/M 空间到编辑器（原版「切换数据」的数据加载；只读不写）。
   * 读法与原版一致（M 空间直接读，不写 0x2001）；读到的包先做完整性校验，
   * 通过才解码进编辑器，同时备份到本机（写前有备份可用）。
   */
  private async readToEditor(slot: number): Promise<void> {
    if (!this.hubSnap.connected || !this.hubSnap.capability.canReadback ||
      (this.hubSnap.isBle() && !this.snap.xyAvailable)) {
      this.status = '未连接或键盘未就绪，无法读取';
      return;
    }
    if (this.busy) {
      this.status = '正在与键盘通信，请稍候';
      return;
    }
    // #15（独立验收严重项）：读取期间置 busy（UI 遮罩 + handleInput/返回门禁），
    // 并在 finally 复位；否则读取窗口内的编辑会在读取完成时被整份替换而丢失。
    this.busy = true;
    const slotName: string = this.slotLabel(slot);
    this.status = '正在读取「' + slotName + '」…';
    try {
      const bytes: Uint8Array = await this.hub.readDeviceMap(slot);
      if (bytes.length === 0) {
        const err: number = this.hub.getLastMapReadError();
        if (err !== 0) {
          // 错误码只给专业模式；玩家只需知道「不是空的、靠近重试」
          this.status = this.snap.developerMode
            ? `「${slotName}」读取失败（错误码 ${err}）：不是“配置是空的”，请靠近键盘后重试`
            : `「${slotName}」读取失败，请靠近键盘后重试`;
        } else {
          this.status = `「${slotName}」为空（读取成功但设备没有映射数据）`;
        }
        return;
      }
      // 完整性校验：协议布局由 XiaoyaoCodec.decodeHeader() 解析，页面不再直接访问包头偏移（#32）
      const hdr: XyHeaderInfo = XiaoyaoCodec.decodeHeader(bytes);
      if (bytes.length < XyConst.MIN_BLOB || !hdr.ok) {
        this.status = this.snap.developerMode
          ? `「${slotName}」的数据不完整（${bytes.length} 字节），未载入`
          : `「${slotName}」的数据不完整，未载入`;
        return;
      }
      const streamLen: number = hdr.streamLength;
      const count: number = hdr.recordCount;
      if (streamLen !== bytes.length - XiaoyaoCodec.FIXED_LEN) {
        this.status = this.snap.developerMode
          ? `包头声明长度 ${streamLen} ≠ 实际 ${bytes.length - XiaoyaoCodec.FIXED_LEN}，未载入`
          : `「${slotName}」的数据不完整，未载入`;
        return;
      }
      if (count === 0 && streamLen !== 0) {
        this.status = this.snap.developerMode ? '记录数为 0 但指令流非空，未载入'
          : `「${slotName}」的数据不完整，未载入`;
        return;
      }
      // #52B：解码失败通道必须先消费——未知 opcode / 尾随字节说明这份包无法完整还原，
      // 不能静默载入成成功（否则用户再保存就会用残缺映射覆盖设备原内容）。
      const cfg: XyConfig = XiaoyaoCodec.decode(bytes);
      if (cfg.decodeError.length > 0 || cfg.unknownOps.length > 0) {
        const reasons: Array<string> = [];
        if (cfg.unknownOps.length > 0) {
          reasons.push(this.snap.developerMode
            ? `含 ${cfg.unknownOps.length} 个未识别 opcode`
            : `含 ${cfg.unknownOps.length} 段无法识别的按键数据`);
        }
        if (cfg.decodeError.length > 0) {
          reasons.push(this.snap.developerMode ? cfg.decodeError : '数据格式异常');
        }
        const detail: string = reasons.join('；');
        this.status = `「${slotName}」的数据无法完整解析，未载入：` + detail;
        showToast(this.getUIContext(), this.status, AppConst.TOAST_LONG_MS);
        AppLog.warn('xy', `读取槽位 ${slot} 拒绝载入：${detail}（${bytes.length} 字节）`);
        return;
      }
      // 备份到本机（十六进制，写前可回滚）；仅在解析通过后覆盖备份
      let hex: string = '';
      for (let i = 0; i < bytes.length; i++) {
        const h: string = bytes[i].toString(16).toUpperCase();
        hex += (h.length < 2 ? '0' + h : h) + (i === bytes.length - 1 ? '' : ' ');
      }
      SettingsStore.setXyBackup(slot, hex);
      // 解码进编辑器。screenMin 用当前设备短边（与写入路径同一口径；
      // 用旧 mapping 的默认短边会让半径还原偏小 ≈15%，读→写往返持续漂移——复核抓到的真 bug）
      // #82：宏库是应用侧数据（Android touchdata/<pkg>/macro/macro_touch.d），不随设备映射回读清空；
      // 回读的 type23 只带槽位索引（[136][key][idx]），先保留旧库，再尝试按槽位顺序重新关联 macroId。
      const prevMacros: Array<MacroDef> = this.mapping.macros;
      this.mapping = EditCodec.fromXy(cfg, this.screenMin());
      this.mapping.macros = prevMacros;
      // #154a：整份映射替换（读取设备），清空旧的撤销/重做历史
      this.resetUndoHistory();
      this.mouseRemovedByUser = false;
      this.macroActionRevision++;
      // 设备回读只带数字 gameId（不是目录 id），不能可靠映射到某个游戏；不继承旧归属 → 进「未归类」，
      // 免把另一游戏的设备内容错归到旧游戏（独立复核发现；背景随后按未归类的旧单图 key 走）。
      this.mapping.game = '';
      const relinked: number = MacroStore.relinkReadback(this.mapping, this.macroKeyLimit());
      // #80：保留 A/M 来源槽位（A=1 / M=2）；写回目标槽由「保存到外设」入口决定，
      // 不再在读取时强制归一 A（否则读 M 再保存会悄悄写到 A）。
      this.mapping.slot = slot;
      this.selectedUid = '';
      this.panelTab = 0;
      // 读取替换后刷新未保存基线（#15）
      this.markClean();
      // #172：整份载入已替换当前内容 → 旧的自动存档草稿过期
      EditStore.clearAuto();
      this.touch();
      this.reloadGameBackground();
      this.loadedFrom = slot === XyConst.SLOT_A ? 'A空间' : 'M空间';
      this.loadedSavedName = '';
      // A/M「配置名」等效（原版 DeviceInfoActivity.onReadDeviceInfoReady：
      // 设备只存 gameId，原版用本地游戏库反查名字，查不到显示 game_other「其他」）
      const gName: string = SettingsStore.getGameName(cfg.gameId);
      this.status = '已读取「' + slotName + '」：' + cfg.keys.length + ' 个控件' +
        (cfg.direction !== null ? ' + 方向盘' : '') + '，游戏：' + (gName.length > 0 ? gName : '其他') +
        '，已备份到手机' + (relinked > 0 ? `；已按槽位关联回宏库 ${relinked} 个按键宏` : '') +
        `；游戏内按 ${this.slotShortcut(slot)} 切换到这套键位`;
      AppLog.info('xy', `读取槽位 ${slot} 进编辑器成功 ${bytes.length} 字节`);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.status = '读取失败：' + err.code + ' ' + err.message;
      AppLog.warn('xy', `读取槽位 ${slot} 失败：${err.code} ${err.message}`, e);
    } finally {
      this.busy = false;
      // #123C：busy 期间丢弃的抬起帧会让某些键卡在按下态（半透明）；读取结束（无论成败）统一清掉。
      this.pressedCodes = [];
      this.syncKeyStates();
    }
  }


  private doLoad(name: string): void {
    const m: EditMapping | null = EditStore.load(name);
    if (m === null) {
      showToast(this.getUIContext(), '加载失败');
      return;
    }
    this.mapping = m;
    // #154a：整份映射替换（加载本地存档），清空旧的撤销/重做历史
    this.resetUndoHistory();
    this.mouseRemovedByUser = false;
    this.macroActionRevision++;
    // #80：保留存档里的来源槽位（A=1 / M=2）；非法值才回退 A，写回目标由保存入口决定
    if (this.mapping.slot !== XyConst.SLOT_A && this.mapping.slot !== XyConst.SLOT_M) {
      this.mapping.slot = XyConst.SLOT_A;
    }
    // #40：本地存档可能来自别的屏幕短边，载入后统一到当前屏幕
    this.mapping.screenMin = this.screenMin();
    this.loadedFrom = name;
    this.loadedSavedName = name;
    this.selectedUid = '';
    // 载入替换后刷新未保存基线（#15）
    this.markClean();
    // #172：整份载入已替换当前内容 → 旧的自动存档草稿过期
    EditStore.clearAuto();
    this.touch();
    this.reloadGameBackground();
    this.status = `已加载存档：${name}（${EditCodec.summary(m)}）`;
  }

  /** 写入前置条件：未连接 / 当前设备未就绪时给出具体原因（由 DeviceHub 统一判断） */
  private writeBlockedReason(): string {
    return this.hub.writeBlockedReason();
  }

  /**
   * 「保存到外设」确认：
   * - BLE：A/M 两个入口共用 0x2102 写入通道，仅包头 header[3]（cfg.slot）不同；A=1 默认，M=2 会明确提示覆盖 M 空间。
   * - USB D4：没有槽位/没有回读，文案明确写“USB 无回读、发送成功≠已生效”，发送后自动存本地副本。
   */
  private confirmWrite(slot: number = XyConst.SLOT_A): void {
    const target: number = slot === XyConst.SLOT_M ? XyConst.SLOT_M : XyConst.SLOT_A;
    const slotName: string = this.slotLabel(target);
    const otherName: string = this.slotLabel(target === XyConst.SLOT_M ? XyConst.SLOT_A : XyConst.SLOT_M);
    // #15：写入进行中禁止再次弹确认/重入
    if (this.busy) {
      this.status = '正在与键盘通信，请稍候';
      return;
    }
    const blocked: string = this.writeBlockedReason();
    if (blocked.length > 0) {
      this.status = '无法写入：' + blocked;
      showToast(this.getUIContext(), this.status, AppConst.TOAST_LONG_MS);
      return;
    }
    // 与 doWrite 用同一份「已同步当前设备画像」的副本校验：如连接 Tmax(type=4) 时能提示鼠标段会被丢弃
    const profiled: EditMapping = this.hub.profileForWrite(this.mapping, target, this.screenMin());
    const issues: Array<string> = this.hub.validateMapping(profiled);
    if (issues.length > 0) {
      this.status = `无法写入：${issues[0]}`;
      return;
    }
    // #93：从「其他机型方案」复制并微调后，mapping.deviceType 仍是来源机型；
    // PresetPage.confirmApply 会拦/提醒，编辑器不能绕过这句提示直接写。
    const mismatch: string = DeviceCompat.mismatchText(this.mapping.deviceType, this.hubSnap);
    const mismatchNote: string = mismatch.length > 0 ? `\n\n注意：${mismatch}。仍要按当前设备写入吗？` : '';
    const archiveNote: string = this.loadedSavedName.length > 0
      ? `\n提示：写入后可点「保存 / 更多 → 保存当前存档」把改动同步到本地存档「${this.loadedSavedName}」` +
        '（USB 的自动本地副本按设备 / 游戏另行更新）。'
      : '';
    // #107：把确认框对应的目标固化为 token；确认后若 active 切换/断开，writeMapping 会中止而不是写另一台。
    const targetToken: string = this.hub.currentTargetToken();
    try {
      if (this.hubSnap.isUsb()) {
        const model: string = this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel : 'USB 幽眼';
        this.getUIContext().showAlertDialog({
          title: `发送到 ${model}（USB）`,
          message: `把「${this.mapping.title}」（${this.mapping.controls.length} 个按键）发送到 ${model}。\n\n` +
            'USB 写入没有回读校验（无 ACK），发送成功只代表已发送到设备，是否生效请到游戏里验证；' +
            '发送成功后会自动在「我的配置」保存一份本地副本，方便下次微调。继续吗？' +
            mismatchNote + archiveNote,
          primaryButton: {
            value: '取消',
            action: (): void => {
            }
          },
          secondaryButton: {
            value: '发送',
            fontColor: $r('app.color.danger'),
            action: (): void => {
              this.doWrite(false, XyConst.SLOT_A, targetToken);
            }
          }
        });
        return;
      }
      this.getUIContext().showAlertDialog({
        title: `保存到键盘 · ${slotName}`,
        message: `把「${this.mapping.title}」（${this.mapping.controls.length} 个按键）保存到键盘的` +
          `「${slotName}」，会覆盖这一套原来的内容（「${otherName}」不受影响）。` +
          `游戏内按 ${this.slotShortcut(target)} 切换到这套键位，继续吗？` + mismatchNote + archiveNote,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doWrite(false, target, targetToken);
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '编辑器写入确认失败', e);
    }
  }

  private async doWrite(closeAfter: boolean = false, slot: number = XyConst.SLOT_A,
    expectedTarget: string = ''): Promise<void> {
    if (this.busy) {
      return;
    }
    // #123B：曾在这里对 **live** this.mapping 原地调 MacroStore.normalizeLibraryOrder——写入失败时
    // 不回滚、不刷新基线，干净映射就被就地重排成「未保存修改」。DeviceHub.writeMapping 内部
    // （profileForWrite 之后）已经在**写入副本**上做过同样的重排，这里不需要也不应该再碰 live 对象。
    const target: number = slot === XyConst.SLOT_M ? XyConst.SLOT_M : XyConst.SLOT_A;
    const slotName: string = this.slotLabel(target);
    // #15（独立验收严重项）：记录「本次要写入的内容」指纹；写入期间即使发生编辑，
    // 成功后也只把这一份指纹记为干净基线，不会把未写入的新编辑误标为已保存。
    const writeFp: string = this.mappingFingerprint();
    const usb: boolean = this.hubSnap.isUsb();
    this.busy = true;
    this.status = usb ? `正在发送到 ${this.hubSnap.modelLabel}…` : `正在保存到键盘「${slotName}」…`;
    try {
      // 确认弹窗打开期间设备画像可能变化：编码前用同一份画像副本再校验一次（独立验收低-5）。
      const profiled: EditMapping = this.hub.profileForWrite(this.mapping, target, this.screenMin());
      const issues: Array<string> = this.hub.validateMapping(profiled);
      if (issues.length > 0) {
        this.status = `无法写入：${issues[0]}`;
        return;
      }
      const opts: DeviceWriteOptions = new DeviceWriteOptions();
      opts.slot = target;
      opts.screenMin = this.screenMin();
      opts.targetToken = expectedTarget;
      // 统一写入：BLE 保留「写前备份 + 回读比对 + 宏」；USB D4 先宏后参数、无回读、写后自动存本地副本。
      const result: DeviceWriteResult = await this.hub.writeMapping(this.mapping, opts);
      if (result.message.length > 0) {
        this.status = result.message;
      }
      if (!result.ok) {
        return;
      }
      // #93：USB 自动本地副本按游戏隔离并会带新时间戳改名；原镜像名已不存在时把当前存档名跟到新副本，
      // 这样「保存 / 更多 → 保存当前存档」仍能直接覆盖它。
      if (result.localCopySaved && result.localCopyName.length > 0 &&
        (this.loadedSavedName.length === 0 || EditStore.load(this.loadedSavedName) === null)) {
        this.loadedSavedName = result.localCopyName;
      }
      // #86：成功写入后同步首页「当前生效方案」
      this.rememberAppliedPlan(target);
      // 用**写入前捕获的指纹**刷新干净基线（#15），而非当前 mapping；写入期间的新编辑仍保持 dirty。
      // USB D4：fromPresetText 的 deviceType 合法范围只到 8，可能整份映射仍是 6；写成功后按当前设备型号
      // 校正 mapping.deviceType（这样「保存到本地」的 deviceType 才能被「我的配置」正确判断适用性）。
      if (this.hubSnap.type >= 0 && this.mapping.deviceType !== this.hubSnap.type) {
        const editedDuringWrite: boolean = this.mappingFingerprint() !== writeFp;
        this.mapping.deviceType = this.hubSnap.type;
        this.cleanFingerprint = editedDuringWrite ? writeFp : this.mappingFingerprint();
      } else {
        this.cleanFingerprint = writeFp;
      }
      // #172：写入成功 = 已落到键盘 → 清掉恢复类操作后的强制未保存标记（这里不走 markClean）
      this.dirtyForced = false;
      this.discardAutoOnExit = false;
      this.loadedFrom = usb ? `已发送到 ${this.hubSnap.modelLabel}` : (target === XyConst.SLOT_M ? 'M空间' : 'A空间');
      EditStore.clearAuto();
      // #147：写入成功的关键操作点轻触震动反馈（验证点；其余操作——面板切换/按键落位/删除吸附——
      // 列为后续清单，见任务汇报，避免对每个小动作都发起系统调用）
      this.vibrateSuccess();
      if (closeAfter) {
        this.status = usb ? `已发送到 ${this.hubSnap.modelLabel}，正在关闭…`
          : `已保存到键盘「${slotName}」，正在关闭…`;
        this.busy = false;
        this.doPop();
        return;
      }
      if (result.verified) {
        // 与原版一致：写入校验一致后显示使用指南（BLE / 有回读设备）
        this.showSaveSuccessGuide();
      } else {
        // USB 无回读：不弹“保存到键盘成功/系统蓝牙配对”文案（那是 K3 的指南），用明确的结果 toast。
        showToast(this.getUIContext(), result.message, AppConst.TOAST_LONG_MS);
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.status = `写入异常：code=${err.code} ${err.message}`;
      AppLog.warn('xy', `编辑器写入异常：code=${err.code} message=${err.message}`, e);
    } finally {
      this.busy = false;
      // #123C：busy 期间丢弃的抬起帧会让某些键卡在按下态（半透明）；写入结束（无论成败）统一清掉。
      this.pressedCodes = [];
      this.syncKeyStates();
    }
  }

  /**
   * #86：保存到键盘成功后同步首页「当前生效方案」。
   * 与 PresetPage.rememberApplied 相同双写：AppStorage 供首页即时刷新，SettingsStore 供重启兜底。
   * label 用「映射标题 · 配置 1（常用 / 自动）/ 配置 2（备用 / 手动）」，与首页兜底文案同一口径。
   */
  private rememberAppliedPlan(slot: number): void {
    const title: string = this.mapping.title.length > 0 ? this.mapping.title : '自定义键位';
    const label: string = this.hubSnap.isUsb()
      ? `${title} · ${this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel : 'USB'}`
      : `${title} · ${this.slotLabel(slot)}`;
    // #94：按设备维度记录「当前生效方案」（hub 内同时写 AppStorage 刷新信号）。
    this.hub.rememberAppliedPlan(label);
  }

  /**
   * 保存到外设成功后的使用指南（原版 DragViewContainer.java:624-640）：
   * 保留「保存到外设成功」原版说明与「不再提醒」复选框，并补充：
   * - 确认系统蓝牙已配对键盘 HID；
   * - 「去设备测试」入口（RouteName.INPUT，经 pushPath；配置模式由页面生命周期与 HjSession 维护）。
   * 勾过「不再提醒」后按原版改为轻提示「保存成功」（touch_data_m_save_success）。
   */
  private showSaveSuccessGuide(): void {
    if (!SettingsStore.getShowSaveGuide()) {
      showToast(this.getUIContext(), '保存成功');
      return;
    }
    try {
      this.saveGuideDialog.open();
    } catch (e) {
      AppLog.warn('ui', '保存成功引导弹窗打开失败', e);
    }
  }

  /** 去设备测试（保存成功引导入口）：经同一 NavPathStack 推入 InputPage，返回后由 EditorPage.onShown 恢复 CONFIG */
  private goDeviceTest(): void {
    if (this.pathStack !== undefined) {
      // 覆盖期间暂停编辑器输入处理，并清掉残留按下态；返回时 onShown 复位
      this.pageCovered = true;
      this.pressedCodes = [];
      // 清掉按下态（按键节点 opacity 由 @Observed 字段控制）
      this.syncKeyStates();
      this.pathStack.pushPath({ name: RouteName.INPUT });
    } else {
      this.status = '无法打开设备测试：未取得导航栈';
    }
  }

  // ---------------- 未保存变更（dirty）与设备画像（#15 / #5） ----------------

  /** 当前映射内容指纹：字段顺序稳定（对象均由类构造器/编解码层创建），直接 JSON.stringify 即可稳定比较 */
  private mappingFingerprint(): string {
    return JSON.stringify(this.mapping);
  }

  /** 把当前内容记为干净基线（载入替换 / 保存成功 / 写入校验一致 / 恢复默认后调用） */
  private markClean(): void {
    this.cleanFingerprint = this.mappingFingerprint();
    this.dirtyForced = false;
    this.discardAutoOnExit = false;
  }

  /** 是否有未保存修改（只比较映射内容；选中控件、开关面板不改变映射，不误报） */
  private isDirty(): boolean {
    // #172：恢复默认/恢复自动存档后强制未保存（即使内容恰好等于旧基线）
    if (this.dirtyForced) {
      return true;
    }
    if (this.cleanFingerprint.length === 0) {
      return false;
    }
    return this.mappingFingerprint() !== this.cleanFingerprint;
  }

  /**
   * 二次确认「放弃修改？」（#15）：系统返回 / 关闭按钮 / 切换数据载入 / 暂存预置替换共用。
   * primary=继续编辑（取消），secondary=放弃修改（危险色）。autoCancel=false：点遮罩或返回不算确认。
   */
  private askDiscardChanges(message: string, onDiscard: () => void, onCancel: () => void): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '放弃修改？',
        message: message,
        autoCancel: false,
        primaryButton: {
          value: '继续编辑',
          action: (): void => {
            onCancel();
          }
        },
        secondaryButton: {
          value: '放弃修改',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            onDiscard();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '未保存修改确认弹窗打开失败', e);
      onCancel();
    }
  }

  /** 「关闭」按钮 / 系统返回统一出口：有未保存修改先确认，确认后才 pop。
   * #20：对齐安卓「先写外设再关闭」——提供“保存并关闭”，失败留在页内；取消则继续编辑。 */
  private requestClose(): void {
    // #15：与系统返回一致，写入/读取期间不允许离开
    if (this.busy) {
      this.status = '正在与键盘通信，请稍候再离开';
      showToast(this.getUIContext(), this.status);
      return;
    }
    if (!this.isDirty()) {
      this.doPop();
      return;
    }
    // #93-4：关闭入口的「保存并关闭 / 发送并关闭」也要显示机型不匹配的警告（不能绕过 confirmWrite）。
    const mismatch: string = DeviceCompat.mismatchText(this.mapping.deviceType, this.hubSnap);
    const mismatchNote: string = mismatch.length > 0 ? `\n\n注意：${mismatch}。` : '';
    // #107：关闭确认的目标 token 也固化，确认后设备切换则中止写入
    const closeToken: string = this.hub.currentTargetToken();
    try {
      this.getUIContext().showAlertDialog({
        title: '未保存的修改',
        message: this.hubSnap.isUsb()
          ? '当前有未保存的修改：可以先发送到 USB 幽眼再关闭（USB 无回读，发送后请到游戏里验证），' +
            '发送失败会留在本页；也可以继续编辑，或放弃本次修改。' + mismatchNote
          : '当前有未保存的修改：可以先写进键盘「配置 1（常用 / 自动）」再关闭（游戏内按 Win+Alt+1 使用），' +
            '写入失败会留在本页；也可以继续编辑，或放弃本次修改。' + mismatchNote,
        autoCancel: true,
        // #169：3 个选项用 buttons 数组（showAlertDialog 的 AlertDialogParamWithOptions）；
        // 只有「继续编辑」标 primary=true —— 蓝牙/外接键盘按 Enter 时默认走安全项，不会误写入或放弃。
        buttons: [
          {
            value: '继续编辑',
            primary: true,
            action: (): void => {
              this.status = '已留在编辑器：可先保存，再关闭';
            }
          },
          {
            value: this.hubSnap.isUsb() ? '发送并关闭' : '保存并关闭',
            action: (): void => {
              this.doWrite(true, XyConst.SLOT_A, closeToken);
            }
          },
          {
            value: '放弃修改',
            fontColor: $r('app.color.danger'),
            action: (): void => {
              // #172：明确放弃 → 不把被放弃的内容留进自动存档（清掉旧草稿 + 标记离页跳过 saveAuto）
              this.discardAutoOnExit = true;
              EditStore.clearAuto();
              this.doPop();
            }
          }
        ]
      });
    } catch (e) {
      AppLog.warn('ui', '关闭确认弹窗打开失败', e);
      this.doPop();
    }
  }

  private doPop(): void {
    if (this.pathStack !== undefined) {
      this.pathStack.pop();
    }
  }

  /** 恢复默认：优先载入当前机型/比例适用的内置预置，找不到才清空（Issue #24）；二次确认防误触 */
  private confirmRestoreDefault(): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '恢复默认键位？',
        message: '会替换当前画布为内置默认键位（找不到匹配预置时才清空）。当前未保存的修改不会保留。',
        autoCancel: true,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '恢复默认',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.restoreDefaultMap();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '恢复默认确认弹窗打开失败', e);
    }
  }

  /** 按当前设备类型/屏幕比例挑内置预置；没有可用预置则空白映射；结果写入状态（#24） */
  private restoreDefaultMap(): void {
    let loaded: EditMapping | null = null;
    let source: string = '';
    const keepGame: string = this.mapping.game; // 恢复默认不清掉所属游戏（背景截图跟游戏走）
    if (this.presetNames.length > 0) {
      const name: string = this.presetNames[0];
      try {
        const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync(`presets_raw/${name}.d`);
        const text: string = util.TextDecoder.create('utf-8').decodeToString(bytes);
        const m: EditMapping = EditCodec.fromPresetText(text, this.mapping.gameId, XyConst.SLOT_A,
          this.currentDeviceType(), this.currentRatio());
        if (EditCodec.lastPresetError.length === 0 && m.controls.length > 0) {
          loaded = m;
          source = `默认预置 ${name}`;
        }
      } catch (e) {
        AppLog.warn('ui', `恢复默认读取内置预置失败：${(e as BusinessError).code}`, e);
      }
    }
    if (loaded === null) {
      loaded = EditCodec.blank();
      loaded.deviceType = this.hubSnap.type >= 0 ? this.hubSnap.type : EditConst.DEVICE_TYPE_DEFAULT;
      loaded.screenMin = this.screenMin();
      source = '';
    } else {
      loaded.screenMin = this.screenMin();
    }
    this.mapping = loaded;
    this.mapping.game = keepGame;
    // #154a：整份映射替换（恢复默认），清空旧的撤销/重做历史
    this.resetUndoHistory();
    this.mouseRemovedByUser = false;
    this.macroActionRevision++;
    if (this.hubSnap.type >= 0) {
      this.mapping.deviceType = this.hubSnap.type;
    }
    this.selectedUid = '';
    this.panelTab = 0;
    this.loadedFrom = '';
    this.loadedSavedName = '';
    // #172：恢复默认只改画布，尚未写入键盘或本地存档 → 不能 markClean，保持「未保存」
    this.dirtyForced = true;
    this.touch();
    this.reloadGameBackground();
    this.status = source.length > 0
      ? `已恢复默认：${source}。仅画布已恢复，尚未写入键盘或本地存档`
      : '未找到匹配的默认键位，已清空画布。仅画布已恢复，尚未写入键盘或本地存档';
  }

  /** 恢复退出/隐藏时写入的自动存档（Issue #20）；有未保存修改先确认替换 */
  private restoreAutoSave(): void {
    const m: EditMapping | null = EditStore.loadAuto();
    if (m === null) {
      showToast(this.getUIContext(), '没有可用的自动存档');
      return;
    }
    const draft: EditMapping = m as EditMapping;
    const apply = (): void => {
      this.applyAutoSaveMapping(draft);
    };
    if (!this.isDirty()) {
      apply();
      return;
    }
    this.askDiscardChanges('恢复自动存档会替换当前未保存的编辑内容，确定继续吗？', apply, () => {
      this.status = '已取消恢复自动存档';
    });
  }

  /**
   * #172：把一份自动存档/草稿放回画布。只改画布 —— 必须保持「未保存」态（不 markClean），
   * 状态栏写明「仅画布已恢复，尚未写入键盘或本地存档」，避免用户以为已落盘。
   */
  private applyAutoSaveMapping(m: EditMapping): void {
    this.mapping = m;
    // #154a：整份映射替换（恢复自动存档），清空旧的撤销/重做历史
    this.resetUndoHistory();
    this.mouseRemovedByUser = false;
    this.macroActionRevision++;
    // #80：保留自动存档里的来源槽位；非法值才回退 A
    if (this.mapping.slot !== XyConst.SLOT_A && this.mapping.slot !== XyConst.SLOT_M) {
      this.mapping.slot = XyConst.SLOT_A;
    }
    this.mapping.screenMin = this.screenMin();
    this.selectedUid = '';
    this.panelTab = 0;
    this.loadedFrom = '';
    this.loadedSavedName = '';
    this.dirtyForced = true;
    this.touch();
    this.reloadGameBackground();
    this.status = '已恢复自动存档：' + EditCodec.summary(this.mapping) +
      '（仅画布已恢复，尚未写入键盘或本地存档）';
  }

  /**
   * #172：进入编辑器时发现自动存档 → 弹「恢复草稿 / 忽略并删除」。
   * 「恢复」走 applyAutoSaveMapping（保持未保存）；「忽略」明确删除草稿，避免每次进入反复打扰。
   */
  private promptAutoSaveDraft(): void {
    let loaded: EditMapping | null = null;
    try {
      loaded = EditStore.loadAuto();
    } catch (e) {
      AppLog.warn('ui', '读取自动存档失败', e);
      return;
    }
    if (loaded === null) {
      return;
    }
    const draft: EditMapping = loaded as EditMapping;
    const empty: boolean = draft.controls.length === 0 && draft.direction === null &&
      draft.mouse === null && draft.motions.length === 0;
    if (empty) {
      EditStore.clearAuto();
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '发现上次未保存的草稿',
        message: `上次退出编辑器时留下了未保存的键位修改（${EditCodec.summary(draft)}）。` +
          '恢复到画布后仍是「未保存」状态，需要再点「保存到本地」或「保存到键盘」才会生效。',
        autoCancel: false,
        primaryButton: {
          value: '恢复草稿',
          action: (): void => {
            this.applyAutoSaveMapping(draft);
          }
        },
        secondaryButton: {
          value: '忽略并删除',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            EditStore.clearAuto();
            this.status = '已忽略并删除上次自动存档';
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '自动存档恢复提示弹窗打开失败', e);
    }
  }

  /** 当前编码目标机型（#9）：已连接且识别到型号时用实测型号，否则用映射现有值 */
  private currentDeviceType(): number {
    return this.hubSnap.type >= 0 ? this.hubSnap.type : this.mapping.deviceType;
  }

  /** 当前屏幕比例档位（#9）：XyPresetBridge.ratioOfScreen（长/短边 → 16:9 / 18:9 / 19.5:9）；失败回退默认 */
  private currentRatio(): string {
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      return XyPresetBridge.ratioOfScreen(d.width, d.height);
    } catch (e) {
      AppLog.warn('ui', '读取屏幕比例失败，按默认比例选预置行', e);
      return EditConst.RATIO_DEFAULT;
    }
  }
}
