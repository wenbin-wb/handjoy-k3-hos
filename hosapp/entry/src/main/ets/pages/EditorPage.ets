/**
 * 映射编辑器（画布拖拽 + 属性面板 + 保存/加载 + 写入外设）。
 *
 * 数据层：protocol/EditModel + EditCodec（编辑器模型 ↔ 设备模型）、common/EditStore（本地保存）
 * 写入：EditCodec.toXy → XiaoyaoCodec.encode → HjSession.writeDeviceConfig（写前自动备份 + 空间检查 + 写后回读比对）
 */
import { promptAction, display, window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { resourceManager } from '@kit.LocalizationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HjSession, ConnSnapshot, HjListener } from '../ble/HjSession';
import { HjEventKind, HjInputEvent } from '../protocol/HjProtocol';
import { HjKeyCode } from '../protocol/HjKeyEvent';
import { XyConfig, XyMotion, XyDirection, XyMouse, XyPoint } from '../protocol/XiaoyaoModel';
import { XiaoyaoCodec } from '../protocol/XiaoyaoCodec';
import { XyConst } from '../common/XyUuids';
import { HjConnectType } from '../common/HjConst';
import { EditControl, EditMapping } from '../protocol/EditModel';
import { EditCodec, EditConst } from '../protocol/EditCodec';
import { EditStore, EditedMappingMeta } from '../common/EditStore';
import { SettingsStore } from '../common/SettingsStore';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { AppLog } from '../common/AppLog';
import { RouteName } from '../common/AppConst';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, InfoRow, StatusChip, ActionTile, EmptyTip } from '../view/Widgets';

/** 画布上的子触点：分身模式的分身点 / 一键两击的「松开点」（蓝） */
class SubPoint {
  uid: string = '';
  ctrlUid: string = '';
  blue: boolean = false;
  idx: number = 0;
  x: number = 0;
  y: number = 0;

  constructor(uid: string, ctrlUid: string, blue: boolean, idx: number, x: number, y: number) {
    this.uid = uid;
    this.ctrlUid = ctrlUid;
    this.blue = blue;
    this.idx = idx;
    this.x = x;
    this.y = y;
  }
}

/** 设置面板左栏的一行设置项（对应安卓 drag_config_item_view.xml 的 40dp 行） */
class CfgItem {
  key: string = '';
  label: string = '';
  value: string = '';

  constructor(key: string, label: string, value: string) {
    this.key = key;
    this.label = label;
    this.value = value;
  }
}

/** 类型下拉项 */
class TypeOption {
  label: string = '';
  type: number = 1;

  constructor(label: string, type: number) {
    this.label = label;
    this.type = type;
  }
}

/**
 * 设置面板的三态/两态按钮（原版 SuperTextView）。
 * 必须是 @Component + @Prop：@Builder 的参数按值传递，状态变化后高亮不会刷新
 * （本会话已两次踩这个坑：StatusChip/InfoRow 与此同因改过一次）。
 */
@Component
struct SegBtn {
  @Prop label: string = '';
  @Prop on: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Text(this.label)
      .fontSize(12)
      .fontColor(this.on ? '#1E64D6' : Color.White)
      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .backgroundColor(this.on ? '#99FFFFFF' : '#55222222')
      .borderRadius(8)
      .border({ width: 1, color: this.on ? '#1E64D6' : '#66FFFFFF' })
      .onClick(() => {
        this.onTap();
      })
  }
}

/** 方向盘十字表格的格子（原版 up/left/down/right_key_denoter，格内只显示键名） */
@Component
struct DirKeyCell {
  @Prop keyName: string = '';
  onTap: () => void = (): void => {};

  build() {
    Text(this.keyName)
      .fontSize(12)
      .fontColor(Color.White)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(56)
      .backgroundColor('#33222222')
      .borderRadius(8)
      .border({ width: 1, color: '#66FFFFFF' })
      .onClick(() => {
        this.onTap();
      })
  }
}

@Component
export struct EditorPage {
  @State tier: number = ScreenTier.COMPACT;
  @State snap: ConnSnapshot = new ConnSnapshot();
  @State mapping: EditMapping = EditCodec.blank();
  @State selectedUid: string = '';
  @State canvasW: number = 320;
  @State canvasH: number = 180;
  /**
   * 画布宽高比 = 真实屏幕横屏比例（如 2848:1276 ≈ 2.23）。
   * 不能固定 16:9：设计坐标 5760×3240 只是「名义」比例，真机是 20:9 左右；
   * 已用真机回读映射 + 游戏截图逐点叠图验证（docs/13 §8）：按轴等比换算才对得上，
   * 因此画布必须跟屏幕同比例，映射点才会落在游戏真实按钮位置上。
   * 原版安卓同理：DragViewContainer 用 getMeasuredWidth()/getMeasuredHeight()（全屏横屏即实际屏幕）。
   */
  @State capturing: boolean = false;
  @State status: string = '';
  @State savedList: Array<EditedMappingMeta> = [];
  @State presetNames: Array<string> = [];
  @State presetIndex: number = -1;
  @State gameId: number = 0;
  @State slot: number = 1;
  @State renderTick: number = 0;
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
  /** 上次读取的设备映射（用于对比）。
   * 浮动面板：0=无 1=属性 2=列表 3=存档 */
  @State panelTab: number = 0;
  /** 连续点击的全局开关键（原版 getGlobalConfigBean().repeatClickSwitch，0=未设） */
  /** 正在捕获连续点击的「开关键（全局）」 */
  @State repeatCapture: boolean = false;
  // ---- 被点按键的飞行动画（安卓 DragViewConfigContainer.java:307-330 / i():337-349）----
  /** 飞行浮层是否显示（true = 面板打开中，按键离开画布） */
  @State flyActive: boolean = false;
  /** 飞行是否已落到面板徽标位 */
  @State flyLanded: boolean = false;
  /** 面板头部徽标的中心（vp，cfgKeyBadge 的 onAreaChange 实时采集）——飞行动画落点 */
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
  /** 「设置游戏名称」弹窗的草稿名（gameId → 名字，对应原版 A/M 配置名）；须声明在 controller 之前 */
  @State gameNameDraft: string = '';
  /** 「设置游戏名称」弹窗（gameId → 名字） */
  private gameNameDialog: CustomDialogController = new CustomDialogController({
    builder: GameNameDialog({
      gameId: this.gameId,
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
  /** 「切换数据」浮层：选中条目的类型（1=A 2=M 3=存档 4=预置）与名称 */
  @State loadKind: number = 0;
  @State loadSelName: string = '';
    /** 「保存到本地」浮层的文件名与描述（原版 dragv_setting_save 的两个输入框） */
  @State saveDialogName: string = '';
  @State saveDialogDesc: string = '';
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
  /** 正在拖动任意控件（工具栏第一个图标此时显示为删除图标，KeysMapToolBar.a(true)） */
  @State dragInProgress: boolean = false;

  private recordDelZone(n: Area): void {
    this.delX = n.globalPosition.x as number;
    this.delY = n.globalPosition.y as number;
    this.delW = n.width as number;
    this.delH = n.height as number;
  }
  /** 正在捕获的方向键槽位：0上 1左 2下 3右，-1 未捕获 */
  @State dirCaptureSlot: number = -1;
  /** 当前选中的摇杆下标 */
  @State motionSel: number = 0;
  /** 正在捕获摇杆的疾跑锁定键 */
  @State lockCapture: boolean = false;
  /** 摇杆「疾跑锁定开关」的界面状态（安卓打开时不写数据，只在关闭时清 lock_run） */
  @State lockUiOn: boolean = false;
  private pathStack: NavPathStack | undefined = undefined;
  /** 拖拽基准：记录手势开始时的控件设计坐标与上一次累计偏移，避免累计量被重复相加 */
  private dragUid: string = '';
  private dragBaseX: number = 0;
  private dragBaseY: number = 0;
  private dragLastOffsetX: number = 0;
  private dragLastOffsetY: number = 0;

  private session: HjSession = HjSession.get();
  private listener: HjListener = new HjListener();
  private static readonly TYPE_OPTIONS: Array<TypeOption> = EditorPage.buildTypes();
  // 尺寸取安卓 dimens.xml（DragViewContainer.java:196-201 读取）：
  //   drag_item_view_width/height = 40dp（普通按键）
  //   drag_dor_view_width/height  = 55dp（方向盘、视角）
  //   drag_motion_view_width/height = 60dp（摇杆）
  private static readonly KEY_SIZE_VP: number = 40;
  private static readonly DOR_SIZE_VP: number = 55;
  private static readonly MOUSE_SIZE_VP: number = 55;
  private static readonly MOTION_SIZE_VP: number = 60;
  /** 画布子触点（分身点/松开点）的直径（vp） */
  private static readonly SUB_POINT_VP: number = 24;
  private static readonly DESIGN_W: number = 5760;
  private static readonly DESIGN_H: number = 3240;

  async aboutToAppear(): Promise<void> {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.mapping = EditCodec.blank();
    this.mapping.deviceType = this.snap.capability.type >= 0 ? this.snap.capability.type : 6;
    this.listener.onState = (s: ConnSnapshot): void => {
      this.snap = s;
    };
    this.listener.onEvent = (ev: HjInputEvent): void => {
      this.handleInput(ev);
    };
    this.session.addListener(this.listener);
    this.snap = this.session.snapshot();
    this.loadSavedList();
    this.loadPresetNames();
    this.consumePendingPreset();
    // 恢复上次用过的对齐截图（读沙箱文件，不依赖相册 URI 的临时权限）
    this.bgPath = SettingsStore.getEditorBgUri();
    await this.loadBackground(this.bgPath);
    // 进入即横屏全屏，让横屏游戏截图与画布比例一致
    this.applyOrientation(true);
    // 进入编辑：把设备切到配置模式（connectType=1），按键数据才会上报给 App。
    // 依据 drag/DragViewActivity.java:167-169：onStart 里 f.a().a(f.a().f(), 1)
    await this.enterConfigMode();
  }

  /** 进入键位编辑：设备切到配置模式（connectType=1），否则键盘停在 HID 模式、App 收不到按键 */
  private async enterConfigMode(): Promise<void> {
    if (this.snap.connected) {
      await this.session.setConnectType(HjConnectType.CONFIG);
      AppLog.info('xy', '进入编辑：设备切换为配置模式(connectType=1)');
    }
  }

  /** 退出键位编辑：设备恢复 HID（connectType=0），键盘继续作为系统键鼠使用。
   * 依据 drag/DragViewActivity.java:173-179（onStop）与 app/a.java:84-89（退后台写 0） */
  private async leaveConfigMode(): Promise<void> {
    if (this.snap.connected) {
      await this.session.setConnectType(HjConnectType.HID);
      AppLog.info('xy', '退出编辑：设备恢复 HID(connectType=0)');
    }
  }

  aboutToDisappear(): void {
    // 成对退订，避免离开页面后仍收到回调
    this.session.removeListener(this.listener);
    // 离开编辑器恢复默认方向，避免其它页面被锁成横屏
    this.applyOrientation(false);
    // 退出编辑：设备恢复 HID，键盘继续能操作手机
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
    this.panelTab = 0;
  }

  /**
   * 全屏横屏编辑：与安卓一致（原版 DragViewActivity 全屏、游戏截图铺满窗口）。
   * 游戏截图是横屏的，竖屏画布会把画面压扁，无法对齐。
   */
  private applyOrientation(landscape: boolean): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      window.getLastWindow(ctx).then((win: window.Window) => {
        const o: window.Orientation = landscape ? window.Orientation.LANDSCAPE : window.Orientation.UNSPECIFIED;
        win.setPreferredOrientation(o).catch((e: BusinessError) => {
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
        AppLog.warn('ui', `取窗口失败：code=${e.code} message=${e.message}`);
      });
    } catch (e) {
      AppLog.warn('ui', '切换方向异常');
    }
  }

  /** 背景图沙箱路径（固定文件名，覆盖式保存，不占空间） */
  private bgFilePath(): string {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      return `${ctx.filesDir}/editor_bg.png`;
    } catch (e) {
      return '';
    }
  }

  /** 从沙箱文件加载背景为 PixelMap；失败则清空状态并记录原因（不静默） */
  private async loadBackground(path: string): Promise<void> {
    if (path.length === 0) {
      this.bgPixelMap = undefined;
      return;
    }
    let file: fileIo.File | undefined = undefined;
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const source: image.ImageSource = image.createImageSource(file.fd);
      this.bgPixelMap = await source.createPixelMap();
      source.release();
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.bgPixelMap = undefined;
      this.bgPath = '';
      SettingsStore.setEditorBgUri('');
      AppLog.warn('ui', `加载对齐截图失败：code=${err.code} message=${err.message}`);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          AppLog.warn('ui', '关闭截图文件失败');
        }
      }
    }
  }

  /**
   * 导入游戏截图作为对齐背景（零权限）。
   * 官方文档：PhotoViewPicker「应用无需申请权限即可使用该接口」。
   * 用法：在游戏里用系统截图 → 回到本页导入 → 对着截图拖映射点 → 保存到键盘。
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
      // 拷贝进沙箱：Picker URI 只有临时权限，退出后台后失效（官方文档明确）
      let srcFile: fileIo.File | undefined = undefined;
      try {
        srcFile = fileIo.openSync(result.photoUris[0], fileIo.OpenMode.READ_ONLY);
        fileIo.copyFileSync(srcFile.fd, dst);
      } finally {
        if (srcFile !== undefined) {
          fileIo.closeSync(srcFile);
        }
      }
      this.bgPath = dst;
      SettingsStore.setEditorBgUri(dst);
      await this.loadBackground(dst);
      if (this.bgPixelMap !== undefined) {
        this.status = '已导入截图：现在可以对着游戏画面拖动映射点了';
      } else {
        this.status = '截图已保存，但读取失败（可能不是图片格式）';
      }
      AppLog.info('ui', '编辑器已导入对齐背景');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.status = `导入截图失败：code=${err.code} message=${err.message}`;
      AppLog.warn('ui', `导入对齐背景失败：${err.code}`);
    }
  }

  private clearBackground(): void {
    this.bgPath = '';
    this.bgPixelMap = undefined;
    SettingsStore.setEditorBgUri('');
    const p: string = this.bgFilePath();
    if (p.length > 0) {
      try {
        fileIo.unlinkSync(p);
      } catch (e) {
        AppLog.warn('ui', '删除旧截图失败（可能不存在）');
      }
    }
    this.status = '已清除对齐截图';
  }

  private static buildTypes(): Array<TypeOption> {
    const list: Array<TypeOption> = [];
    list.push(new TypeOption('普通点击', 1));
    list.push(new TypeOption('MOBA(3)', 3));
    list.push(new TypeOption('连击', 7));
    list.push(new TypeOption('分身触点', 8));
    list.push(new TypeOption('一键两击', 10));
    list.push(new TypeOption('吃鸡视角', 13));
    list.push(new TypeOption('按下点击', 17));
    list.push(new TypeOption('辅助射击', 20));
    list.push(new TypeOption('按键宏', 23));
    return list;
  }

  build() {
    NavDestination() {
      // 与安卓一致：整屏就是画布（原版 setContentView(DragViewContainer)，窗口背景是游戏截图）。
      // 控件浮在画布之上，不再用「卡片 + 长列表」式布局。
      Stack({ alignContent: Alignment.TopStart }) {
        this.canvasArea()
        // 原版：工具栏顶部居中、topMargin=100px；同时它就是删除区（拖按键进来松手即删）
        Row() {
          this.toolbarBar()
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .margin({ top: 33 })
        if (this.panelTab > 0) {
          this.panelOverlay()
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
              .fontSize(10)
              .fontColor(Color.White)
              .fontWeight(FontWeight.Bold)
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
        // 顶部左侧状态（摘要 + 提示）——面板打开时隐藏：面板是整屏纯黑（原版无状态行），
        // 状态行在面板之上会与右栏标题叠字
        if (this.panelTab === 0) {
          Row({ space: 8 }) {
            Text(this.summaryText())
              .fontSize(11)
              .fontColor('#CCFFFFFF')
            Text(this.status)
              .fontSize(10)
              .fontColor('#CCFFD666')
              .constraintSize({ maxWidth: '50%' })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 6 })
        }
      }
      .width('100%')
      .height('100%')
    }
    // 与安卓一致：真全屏（原版 setContentView(DragViewContainer)，无标题栏），返回键放在顶部浮动条里
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    // 每次显示都刷新：连接状态可能变了；预置页「载入到编辑器」的暂存也要在这里消费
    .onShown(() => {
      this.snap = this.session.snapshot();
      this.loadSavedList();
      this.consumePendingPreset();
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
  // 「添加按键」菜单 = 手柄方向键 / 键鼠方向键；「更多」菜单 = 保存到外设(A/M) / 重置映射 / 保存到本地 / 查看包名比例

  @Builder
  toolbarBar(): void {
    Row({ space: 6 }) {
      // dev_denoter（原版第一个设备图标）：拖动任意控件时变为删除图标（KeysMapToolBar.a(boolean)
      // 换 seeting_bar_icon_delete），把控件拖到它上面松手即删除（DragView.java:296-306）
      if (this.dragInProgress) {
        Image($r('app.media.seeting_bar_icon_delete'))
          .width(34)
          .height(34)
          .objectFit(ImageFit.Contain)
          .draggable(false)
          .padding(2)
          .backgroundColor('#CC222222')
          .borderRadius(8)
          .onAreaChange((_o: Area, n: Area) => {
            this.recordDelZone(n);
          })
      } else {
        Text(this.snap.capability.label.length > 0 ? this.snap.capability.label : 'K3')
          .fontSize(12)
          .fontColor(Color.White)
          .padding({ left: 8, right: 8, top: 8, bottom: 8 })
          .backgroundColor('#CC222222')
          .borderRadius(8)
          .onAreaChange((_o: Area, n: Area) => {
            this.recordDelZone(n);
          })
      }

      // 「添加按键」菜单：KeysMapToolBar.java:247-261 —— K3（deviceType=6）经 adapter/a.b(6) 得 4096，
      // 只加入「键鼠方向键」一项（没有手柄方向键）。摇杆与视角不在此菜单：
      // 安卓由摇杆移动 / 鼠标位移事件生成（ControllerAdapter$1.java:190、:417），见 handleInput。
      Text('添加按键')
        .fontSize(12)
        .fontColor(Color.White)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .backgroundColor('#CC333333')
        .borderRadius(8)
        .bindMenu([
          { value: '键鼠方向键', action: (): void => { this.addDirection(); } },
          // 以下两项不是安卓的入口，仅作无摇杆/鼠标硬件时的备用入口
          { value: '添加摇杆（备用入口）', action: (): void => { this.addMotion(); } },
          { value: '添加视角（备用入口）', action: (): void => { this.toggleMouse(); } }
        ])

      // 工具栏第 3 项「切换数据」（keys_map_btn_select_data）：原版是编辑器内浮层
      // （DragViewLoadContainer，DragViewContainer.java:1050-1070），点开后列文件选择载入
      Text('切换数据')
        .fontSize(12)
        .fontColor(Color.White)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .backgroundColor('#CC333333')
        .borderRadius(8)
        .onClick(() => {
          // 打开时按「当前数据来源」预选，避免像原版那样一进来没有任何焦点、
          // 用户不知道在改哪一份（原版是点列表项才产生焦点）
          this.preselectLoaded();
          this.panelTab = 4;
          this.touch();
        })

      Text('按键宏')
        .fontSize(12)
        .fontColor(Color.White)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .backgroundColor('#CC333333')
        .borderRadius(8)
        .onClick(() => {
          this.status = '宏编辑暂未开放（编码器已就绪）';
        })

      Text('更多')
        .fontSize(12)
        .fontColor(Color.White)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .backgroundColor('#CC333333')
        .borderRadius(8)
        // 「更多」菜单按 KeysMapToolBar.java:174-200 的顺序与文案：
        //   保存到外设（原版带子菜单 A/M：keys_map_toolbar_more_0_sub）→ 恢复默认 → 保存到本地 → 查看包名和分辨率
        // ArkUI 的 bindMenu 不支持二级子菜单，故「保存到外设」点开后再弹 A/M 二选一对话框，
        // 等价于原版展开子菜单（文案沿用 keys_map_save_auto / keys_map_save_mannual）。
        // 「导入游戏截图」「演示按键」是鸿蒙独有的补充项，放在安卓原有项之后
        .bindMenu([
          {
            value: '保存到外设',
            action: (): void => {
              this.askSaveSlot();
            }
          },
          {
            value: '恢复默认',
            action: (): void => {
              this.mapping = EditCodec.blank();
              this.mapping.deviceType = this.snap.capability.type >= 0 ? this.snap.capability.type : 6;
              this.selectedUid = '';
              this.panelTab = 0;
              this.touch();
              this.status = '已恢复默认';
            }
          },
          {
            value: '保存到本地',
            action: (): void => {
              // 原版打开另存为浮层（DragViewSaveContainer）：文件名 + 描述 + 已有数据列表 + 保存/返回
              this.saveDialogName = '';
              this.saveDialogDesc = this.mapping.desc;
              this.panelTab = 5;
              this.touch();
            }
          },
          {
            value: '设置游戏名称',
            action: (): void => {
              this.gameNameDraft = SettingsStore.getGameName(this.gameId);
              this.gameNameDialog.open();
            }
          },
          {
            value: '查看包名和分辨率',
            action: (): void => {
              const d: display.Display = display.getDefaultDisplaySync();
              // 原版格式 pkg_and_ratio：「包名：%s,分辨率比例：%s」
              this.status = '包名：' + (this.mapping.game.length > 0 ? this.mapping.game : '未设置') +
                ',分辨率比例：' + d.width + '×' + d.height;
            }
          },
          {
            value: '导入游戏截图（鸿蒙补充）',
            action: (): void => {
              this.importBackground();
            }
          },
          {
            value: '演示按键（无键盘时验证）',
            action: (): void => {
              this.demoKeyPress();
            }
          }
        ])

      Text('关闭')
        .fontSize(12)
        .fontColor(Color.White)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .backgroundColor('#CC8B2E2E')
        .borderRadius(8)
        .onClick(() => {
          if (this.pathStack !== undefined) {
            this.pathStack.pop();
          }
        })
    }
    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
    .backgroundColor('#99000000')
    .borderRadius(10)
  }

  /** 子触点扁平视图：分身点（type 8 的 points）+ 一键两击的松开点（type 10 的 endX/endY，蓝）。
   *  读 renderTick：points/endX 的修改不被 ArkUI 观察。 */
  private subPoints(): Array<SubPoint> {
    const tick: number = this.renderTick;
    const out: Array<SubPoint> = [];
    if (tick < 0) {
      return out;
    }
    const cs: Array<EditControl> = this.mapping.controls;
    for (let i = 0; i < cs.length; i++) {
      const c: EditControl = cs[i];
      if (c.type === 8) {
        for (let j = 0; j < c.points.length; j++) {
          out.push(new SubPoint('p-' + c.uid + '-' + j, c.uid, false, j + 1, c.points[j].x, c.points[j].y));
        }
      } else if (c.type === 10 && c.endX > 0) {
        out.push(new SubPoint('e-' + c.uid, c.uid, true, 2, c.endX, c.endY));
      }
    }
    return out;
  }

  /** 分身渲染用：按 uid 取键名 */
  private ctrlKeyByUid(uid: string): number {
    const c: EditControl | null = EditCodec.findControl(this.mapping, uid);
    return c === null ? 0 : c.keyRaw;
  }

  private writeSubPoint(sp: SubPoint, nx: number, ny: number): void {
    const c: EditControl | null = EditCodec.findControl(this.mapping, sp.ctrlUid);
    if (c === null) {
      return;
    }
    if (sp.blue) {
      c.endX = nx;
      c.endY = ny;
      return;
    }
    const j: number = parseInt(sp.uid.substring(sp.uid.lastIndexOf('-') + 1), 10);
    if (j >= 0 && j < c.points.length) {
      c.points[j].x = nx;
      c.points[j].y = ny;
    }
  }

  /** 点分身点删除（DOC_OF_KEY_DIVIDE「点击分身即可删除分身」） */
  private removeSubPoint(sp: SubPoint): void {
    const c: EditControl | null = EditCodec.findControl(this.mapping, sp.ctrlUid);
    if (c === null) {
      return;
    }
    const j: number = parseInt(sp.uid.substring(sp.uid.lastIndexOf('-') + 1), 10);
    if (j < 0 || j >= c.points.length) {
      return;
    }
    const rest: Array<XyPoint> = c.points.slice(0, j).concat(c.points.slice(j + 1));
    c.points = rest;
    this.touch();
    this.status = '已删除分身 ' + (j + 1) + '（剩 ' + rest.length + ' 个）';
  }

  /** 按当前数据来源预选列表项（切换数据浮层打开时调用） */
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

  /** 底部「载入」：按选中的条目类型执行（读取外设 / 载入存档 / 导入预置），然后关浮层 */
  private doLoadSelection(): void {
    if (this.loadKind === 1) {
      this.readToEditor(XyConst.SLOT_A);
      this.panelTab = 0;
      return;
    }
    if (this.loadKind === 2) {
      this.readToEditor(XyConst.SLOT_M);
      this.panelTab = 0;
      return;
    }
    if (this.loadKind === 3) {
      this.doLoad(this.loadSelName);
      this.panelTab = 0;
      return;
    }
    if (this.loadKind === 4) {
      const i: number = this.presetNames.indexOf(this.loadSelName);
      if (i >= 0) {
        this.presetIndex = i;
        this.importPreset();
      }
      this.panelTab = 0;
      return;
    }
    this.status = '先在上面选一个要载入的条目';
  }

  /** 原版「添加按键 → 方向键」：添加一个方向盘控件（ACA 编码的口径） */
  private addDirection(): void {
    if (this.mapping.direction === null) {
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
  // ---------------- 浮动面板（属性 / 列表 / 存档） ----------------

  /** 设置面板容器：整屏两栏（原版 DragViewConfigContainer 为整屏 FrameLayout，300ms 淡入）；
   *  panelTab=4 时为「切换数据」浮层（原版 DragViewLoadContainer：编辑器内浮层，不是独立页面） */
  @Builder
  panelOverlay(): void {
    if (this.panelTab === 4) {
      this.loadPanel()
    } else if (this.panelTab === 5) {
      this.savePanel()
    } else {
      Column() {
        this.cfgPanel()
      }
      .width('100%')
      .height('100%')
    }
  }

  /**
   * 「保存到本地」浮层（原版 DragViewSaveContainer + dragv_setting_save.xml）：
   * 左右两栏权重 3:2 —— 左栏 = 数据图标 + 文件名输入 + 已有数据列表（点选填入名字、可删）；
   * 右栏 = 「模式说明：」标题 + 描述输入 + 底部「保存 / 返回」。
   * 文件名留空时用自动编号的默认名（原版 hint「默认数据(1)」）。
   */
  @Builder
  savePanel(): void {
    Row() {
      // ---- 左栏（weight 3）：文件名 + 已有数据列表 ----
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Image($r('app.media.toolbarking1'))
            .width(28)
            .height(28)
            .objectFit(ImageFit.Contain)
            .draggable(false)
          TextInput({ text: this.saveDialogName, placeholder: this.defaultSaveName() })
            .layoutWeight(1)
            .height(40)
            .fontSize(13)
            .backgroundColor('#22FFFFFF')
            .fontColor(Color.White)
            .placeholderColor('#88FFFFFF')
            .onChange((v: string) => {
              this.saveDialogName = v;
            })
        }
        .width('100%')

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
                    .fontColor('#99FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Text('删除')
                  .fontSize(11)
                  .fontColor('#FF6B6B')
                  .padding({ left: 8, right: 8 })
                  .onClick(() => {
                    EditStore.remove(meta.name);
                    this.loadSavedList();
                    this.status = '已删除存档：' + meta.name;
                  })
              }
              .width('100%')
              .padding({ top: 6, bottom: 6, left: 8, right: 8 })
              .backgroundColor('#22FFFFFF')
              .borderRadius(6)
              .onClick(() => {
                // 点列表项 = 把该名字填入文件名框（原版：选中后 setText(title)）
                this.saveDialogName = meta.title.length > 0 ? meta.title : meta.name;
                this.saveDialogDesc = meta.desc;
                this.status = '已选中存档：' + meta.name;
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
          .backgroundColor('#22FFFFFF')
        TextArea({ text: this.saveDialogDesc, placeholder: '这里可输入自定义的数据描述' })
          .layoutWeight(1)
          .width('100%')
          .fontSize(12)
          .backgroundColor('#22FFFFFF')
          .fontColor(Color.White)
          .placeholderColor('#88FFFFFF')
          .onChange((v: string) => {
            this.saveDialogDesc = v;
          })
        Row({ space: 10 }) {
          Blank()
          Button('保存')
            .width(90)
            .fontSize(13)
            .backgroundColor('#1E64D6')
            .fontColor(Color.White)
            .onClick(() => {
              this.doSaveDialog();
            })
          Button('返回')
            .width(90)
            .fontSize(13)
            .backgroundColor('#555555')
            .fontColor(Color.White)
            .onClick(() => {
              this.panelTab = 0;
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
    .backgroundColor('#000000')
    .padding(5)
    .transition(TransitionEffect.OPACITY.animation({ duration: 300 }))
  }

  /**
   * 「保存到外设」：原版是子菜单（保存到A空间 / 保存到M空间）。ArkUI bindMenu 无二级子菜单，
   * 用二选一对话框等价实现（文案沿用 keys_map_save_auto / keys_map_save_mannual）。
   */
  private askSaveSlot(): void {
    this.getUIContext().showAlertDialog({
      title: '保存到外设',
      message: '选择要保存到的存储空间。',
      primaryButton: {
        value: '保存到A空间',
        action: (): void => {
          this.slot = 1;
          this.mapping.slot = 1;
          this.confirmWrite();
        }
      },
      secondaryButton: {
        value: '保存到M空间',
        action: (): void => {
          this.slot = 2;
          this.mapping.slot = 2;
          this.confirmWrite();
        }
      },
      cancel: (): void => {
      }
    });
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

  /** 浮层「保存」：名称留空用默认名；写入 title/desc 后存本地（原版 type=5 事件的落库语义） */
  private doSaveDialog(): void {
    const name: string = this.saveDialogName.trim().length > 0 ? this.saveDialogName.trim() : this.defaultSaveName();
    if (!EditStore.isValidName(name)) {
      this.status = '这个名字不能用，别包含 / \\ .. 等符号';
      return;
    }
    this.mapping.title = name;
    this.mapping.desc = this.saveDialogDesc;
    const ok: boolean = EditStore.save(name, this.mapping);
    if (ok) {
      this.loadSavedList();
      this.panelTab = 0;
      this.status = '已保存到本地：' + name + (this.saveDialogDesc.length > 0 ? '（' + this.saveDialogDesc + '）' : '');
    } else {
      this.status = '保存失败';
    }
  }

  /**
   * 「切换数据」浮层（dragv_setting_load.xml）：文件列表 + 模式说明 + 底部「返回/载入」。
   * 列表内容 = 读取 A/M 空间 + 本地存档（原版的本地布局文件）+ 官方预置（鸿蒙的内置方案）。
   * 点行只选中，底部「载入」执行——与原版交互一致。
   */
  @Builder
  loadPanel(): void {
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
        .fontColor('#AAAAAA')
        .width('100%')
        .padding({ left: 8, right: 8, bottom: 6 })

      List() {
        // ---- 分组 1：从键盘读取（数据来源）----
        ListItem() {
          Text('从键盘读取').fontSize(12).fontColor('#888888').width('100%')
            .padding({ top: 6, bottom: 4, left: 8 })
        }
        ListItem() {
          this.loadRow('A 空间', this.loadedFrom === 'A空间' ? '当前' : '', 1)
        }
        ListItem() {
          this.loadRow('M 空间', this.loadedFrom === 'M空间' ? '当前' : '', 2)
        }

        // ---- 分组 2：本地存档（原版列表主体）----
        ListItem() {
          Text(`本地存档（${this.savedList.length}）`).fontSize(12).fontColor('#888888').width('100%')
            .padding({ top: 8, bottom: 4, left: 8 })
        }
        if (this.savedList.length === 0) {
          ListItem() {
            Text('还没有存档。用「更多 → 保存到本地」可以先存一份。')
              .fontSize(11).fontColor('#777777').width('100%').padding({ left: 8, top: 4, bottom: 4 })
          }
        }
        ForEach(this.savedList, (meta: EditedMappingMeta) => {
          ListItem() {
            this.loadRow(meta.title.length > 0 ? meta.title : meta.name,
              this.loadedFrom === meta.name ? '当前' : `${meta.controls} 控件`, 3, meta.name)
          }
        }, (meta: EditedMappingMeta) => `sa-${meta.name}-${meta.updatedAt}-${this.loadKind}-${this.loadSelName}`)

        // ---- 分组 3：官方预置 ----
        ListItem() {
          Text('官方预置').fontSize(12).fontColor('#888888').width('100%')
            .padding({ top: 8, bottom: 4, left: 8 })
        }
        ForEach(this.presetNames, (name: string) => {
          ListItem() {
            this.loadRow(this.presetLabel(name),
              this.loadedFrom === ('预置:' + name) ? '当前' : '', 4, name)
          }
        }, (name: string) => `pr-${name}-${this.loadKind}-${this.loadSelName}`)
      }
      .width('100%')
      .layoutWeight(1)
      .padding(10)
      .scrollBar(BarState.Auto)

      Row({ space: 10 }) {
        Button('返回')
          .width(100)
          .fontSize(13)
          .backgroundColor('#555555')
          .fontColor(Color.White)
          .onClick(() => {
            this.panelTab = 0;
          })
        Button('载入')
          .width(100)
          .fontSize(13)
          .backgroundColor(this.loadKind > 0 ? '#1E64D6' : '#333333')
          .fontColor(this.loadKind > 0 ? Color.White : '#777777')
          // 未选中时置灰并禁用：原版没选中时会静默 return（只打日志），
          // 用户点了没反应更困惑，这里显式禁用。
          .enabled(this.loadKind > 0)
          .onClick(() => {
            this.doLoadSelection();
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .padding(5)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .padding(5)
    .transition(TransitionEffect.OPACITY.animation({ duration: 300 }))
  }

  /** 预置的展示名：rawfile 里是 xxx.d 的文件名，去掉扩展名后若太短就补个说明 */
  private presetLabel(name: string): string {
    const base: string = name.endsWith('.d') ? name.substring(0, name.length - 2) : name;
    return base.length > 0 ? base : '未命名预置';
  }

  /** 选中项的描述（原版 config_file_desc：显示选中布局的 describe） */
  private loadDesc(): string {
    if (this.loadKind === 1) {
      return '把键盘 A 空间里现在存着的键位方案读进编辑器（只读，不改键盘）。';
    }
    if (this.loadKind === 2) {
      return '把键盘 M 空间里现在存着的键位方案读进编辑器（只读，不改键盘）。';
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

  /** 载入列表的一行（40dp，选中高亮；点行只选中不执行，底部「载入」执行） */
  /**
   * 「切换数据」列表的一行。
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
        .backgroundColor(this.isLoadSelected(kind, selName) ? '#7FD3FF' : '#00000000')
        .borderRadius(2)
      Text(label)
        .fontSize(14)
        .fontWeight(this.isLoadSelected(kind, selName) ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(this.isLoadSelected(kind, selName) ? Color.White : '#DDDDDD')
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (note.length > 0) {
        Text(note)
          .fontSize(11)
          .fontColor(note === '当前' ? '#7FD3FF' : '#888888')
      }
      if (this.isLoadSelected(kind, selName)) {
        Text('✓')
          .fontSize(13)
          .fontColor('#7FD3FF')
      }
    }
    .width('100%')
    .height(44)
    .padding({ left: 8, right: 12 })
    .margin({ bottom: 5 })
    .backgroundColor(this.isLoadSelected(kind, selName) ? '#2E4FA8' : '#1A1A1A')
    .borderRadius(8)
    .onClick(() => {
      this.loadKind = kind;
      this.loadSelName = selName;
    })
  }

  /** 某一行是否被选中（1/2 = A/M 空间按 kind 判定；3/4 = 按名字判定） */
  private isLoadSelected(kind: number, selName: string): boolean {
    if (this.loadKind !== kind) {
      return false;
    }
    return kind === 1 || kind === 2 || this.loadSelName === selName;
  }
  // ---------------- 画布 ----------------

  @Builder
  canvasArea(): void {
    Stack() {
      // 底色（没有截图时可见）
      Column() {
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#1A1A1A')

      // 游戏截图铺满整屏（不透明度 100%，与安卓一致：窗口背景就是截图原图）
      if (this.bgPixelMap !== undefined) {
        Image(this.bgPixelMap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
          .draggable(false)
          .interpolation(ImageInterpolation.High)
      } else {
        Text('请在键盘上按一个键，画面上会出现对应的按键\n把它拖到游戏里的按钮位置，再点它可以改功能')
          .fontSize(12)
          .fontColor('#888888')
          .textAlign(TextAlign.Center)
      }

      // ---- 方向盘 / 摇杆 / 视角：外观取安卓原图 ----
      // 背景 = drag_item_key_r_bg.xml（半透明黑圆 + 1dp 白色虚线描边），
      // 图标 = DragViewDor/DragViewMouse 的 getTheme().m（icon_shangxiazuoyou_gao / icon_shubiao），
      // 摇杆 = DragViewMotion 的 rs_mode_normal（右摇杆）/ ls_mode_normal（左摇杆）

      // 方向盘（DragViewDor：背景 r_bg + 四方向箭头图标）
      // 条件里读 renderTick：touch() 只递增 renderTick，渲染不读它就不会重绘
      if (this.renderTick >= 0 && this.mapping.direction !== null) {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(EditorPage.DOR_SIZE_VP)
            .height(EditorPage.DOR_SIZE_VP)
            .fill('#22000000')
            .stroke(Color.White)
            .strokeWidth(1)
            .strokeDashArray([1, 2])
          Image($r('app.media.icon_shangxiazuoyou_gao'))
            .width('78%')
            .height('78%')
            .objectFit(ImageFit.Contain)
            .draggable(false)
        }
        .width(this.dirSizeVp())
        .height(this.dirSizeVp())
        .position({
          x: this.dirCx() - this.dirSizeVp() / 2,
          y: this.dirCy() - this.dirSizeVp() / 2
        })
        .onClick(() => {
          this.selectedUid = EditConst.UID_DIRECTION;
          this.panelTab = 1;
          this.touch();
        })
        .gesture(
          // 平移与双指缩放并行（安卓：拖动 + 双指放大调半径，drag_view_config_direction_basic_setting
          // 「方向键，可在映射界面双指放大」；缩放即改 r，视图大小随 r）
          GestureGroup(GestureMode.Parallel,
            PanGesture({ fingers: 1 })
              .onActionStart(() => {
                this.dragInProgress = true;
                if (this.mapping.direction === null) {
                  return;
                }
                this.dragUid = EditConst.UID_DIRECTION;
                this.dragBaseX = this.mapping.direction.centerX;
                this.dragBaseY = this.mapping.direction.centerY;
                this.dragLastOffsetX = 0;
                this.dragLastOffsetY = 0;
              })
              .onActionUpdate((event: GestureEvent) => {
                if (this.dragUid !== EditConst.UID_DIRECTION || this.mapping.direction === null) {
                  return;
                }
                this.dragLastOffsetX = event.offsetX;
                this.dragLastOffsetY = event.offsetY;
                this.mapping.direction.centerX =
                  this.clamp(this.dragBaseX + this.vpToDesignX(event.offsetX), 0, EditorPage.DESIGN_W);
                this.mapping.direction.centerY =
                  this.clamp(this.dragBaseY + this.vpToDesignY(event.offsetY), 0, EditorPage.DESIGN_H);
                this.touch();
              })
              .onActionCancel(() => {
                this.dragInProgress = false;
                this.dragUid = '';
              })
              .onActionEnd(() => {
                this.dragInProgress = false;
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
              }),
            PinchGesture({ fingers: 2 })
              .onActionStart(() => {
                if (this.mapping.direction !== null) {
                  this.pinchBaseR = this.mapping.direction.r;
                }
              })
              .onActionUpdate((event: GestureEvent) => {
                if (this.mapping.direction === null) {
                  return;
                }
                // 缩放改半径（安卓视图尺寸=r*2，捏合缩放即调 r）
                this.mapping.direction.r = this.clamp(this.pinchBaseR * event.scale, 40, 600);
                this.touch();
              })
          )
        )
      }

      // 摇杆（DragViewMotion：背景 r_bg + rs_mode_normal 右摇杆 / ls_mode_normal 左摇杆）
      // 键函数里带 renderTick：touch() 只递增 renderTick，渲染若不读它就不会重绘
      ForEach(this.mapping.motions, (motion: XyMotion, idx: number) => {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(EditorPage.MOTION_SIZE_VP)
            .height(EditorPage.MOTION_SIZE_VP)
            .fill('#22000000')
            .stroke(Color.White)
            .strokeWidth(1)
            .strokeDashArray([1, 2])
          Image(motion.motionId === 1 ? $r('app.media.ls_mode_normal') : $r('app.media.rs_mode_normal'))
            .width('82%')
            .height('82%')
            .objectFit(ImageFit.Contain)
            .draggable(false)
        }
        .width(this.motionSizeVpOf(motion))
        .height(this.motionSizeVpOf(motion))
        .position({
          x: this.toVpX(motion.centerX) - this.motionSizeVpOf(motion) / 2,
          y: this.toVpY(motion.centerY) - this.motionSizeVpOf(motion) / 2
        })
        .onClick(() => {
          // 选中摇杆并打开它的设置（此前误设为方向盘的 id，会打开方向盘面板）
          this.selectedUid = EditConst.UID_MOTION;
          this.motionSel = idx;
          this.panelTab = 1;
          this.touch();
        })
        .gesture(
          // 平移与双指缩放并行（同方向盘：捏合改 r，视图大小随 r）
          GestureGroup(GestureMode.Parallel,
            PanGesture({ fingers: 1 })
              .onActionStart(() => {
                this.dragInProgress = true;
                const ms: Array<XyMotion> = this.mapping.motions;
                if (idx < 0 || idx >= ms.length) {
                  return;
                }
                this.dragUid = EditConst.UID_MOTION;
                this.motionSel = idx;
                this.dragBaseX = ms[idx].centerX;
                this.dragBaseY = ms[idx].centerY;
                this.dragLastOffsetX = 0;
                this.dragLastOffsetY = 0;
              })
              .onActionUpdate((event: GestureEvent) => {
                if (this.dragUid !== EditConst.UID_MOTION) {
                  return;
                }
                const ms: Array<XyMotion> = this.mapping.motions;
                if (this.motionSel < 0 || this.motionSel >= ms.length) {
                  return;
                }
                this.dragLastOffsetX = event.offsetX;
                this.dragLastOffsetY = event.offsetY;
                ms[this.motionSel].centerX =
                  this.clamp(this.dragBaseX + this.vpToDesignX(event.offsetX), 0, EditorPage.DESIGN_W);
                ms[this.motionSel].centerY =
                  this.clamp(this.dragBaseY + this.vpToDesignY(event.offsetY), 0, EditorPage.DESIGN_H);
                this.touch();
              })
              .onActionCancel(() => {
                this.dragInProgress = false;
                this.dragUid = '';
              })
              .onActionEnd(() => {
                this.dragInProgress = false;
                // 拖到删除图标（dev_denoter）上松手 = 删除
                if (this.dragUid !== EditConst.UID_MOTION) {
                  return;
                }
                const ms: Array<XyMotion> = this.mapping.motions;
                if (this.motionSel < 0 || this.motionSel >= ms.length) {
                  return;
                }
                const cx: number = this.toVpX(ms[this.motionSel].centerX);
                const cy: number = this.toVpY(ms[this.motionSel].centerY);
                if (this.delW > 0 && cx >= this.delX && cx <= this.delX + this.delW &&
                  cy >= this.delY && cy <= this.delY + this.delH) {
                  const rest: Array<XyMotion> = ms.slice(0, this.motionSel).concat(ms.slice(this.motionSel + 1));
                  this.mapping.motions = rest;
                  this.motionSel = 0;
                  if (this.selectedUid === EditConst.UID_MOTION) {
                    this.selectedUid = '';
                    this.panelTab = 0;
                  }
                  this.touch();
                  this.status = '已删除摇杆';
                }
              }),
            PinchGesture({ fingers: 2 })
              .onActionStart(() => {
                const ms: Array<XyMotion> = this.mapping.motions;
                if (this.motionSel >= 0 && this.motionSel < ms.length) {
                  this.pinchBaseR = ms[this.motionSel].r;
                }
              })
              .onActionUpdate((event: GestureEvent) => {
                const ms: Array<XyMotion> = this.mapping.motions;
                if (this.motionSel < 0 || this.motionSel >= ms.length) {
                  return;
                }
                ms[this.motionSel].r = this.clamp(this.pinchBaseR * event.scale, 40, 600);
                this.touch();
              })
          )
        )
      }, (motion: XyMotion, idx: number) => `motion-${idx}-${motion.centerX}-${motion.centerY}-${motion.r}-${this.renderTick}`)

      // ---- 子触点 ----
      // 分身模式（type 8）按原版 DragViewContainer.java:1501-1527：
      //   每个 point 渲染一个完整按键外观的分身（DragViewKeyDivide 与母键同款），母键隐藏
      //   （:1525 setVisibility(8)）；分身可拖、点击删除该分身（DOC_OF_KEY_DIVIDE）。
      // 一键两击（type 10）：主键=按下点，蓝色第二触点=松开点（官方文案「按红区松蓝区」），
      //   母键不隐藏，两个点都在。
      ForEach(this.subPoints(), (sp: SubPoint) => {
        Stack({ alignContent: Alignment.Center }) {
          if (sp.blue) {
            Circle()
              .width('100%')
              .height('100%')
              .fill('#4A2E86FF')
              .stroke(Color.Blue)
              .strokeWidth(1.5)
            Text('松')
              .fontSize(10)
              .fontColor(Color.White)
              .fontWeight(FontWeight.Bold)
          } else {
            // 分身外观 = 专属图 single_key_mode_divide（原版 DragViewKeyDivide.a(int) 强制用它，
            // 不是母键的图）；文字 = 母键键名（setFirstKey：getTheme().j = 母键键码）
            Image($r('app.media.single_key_mode_divide'))
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .draggable(false)
            Text(this.keyName(this.ctrlKeyByUid(sp.ctrlUid)))
              .fontSize(10)
              .fontColor(Color.White)
              .fontWeight(FontWeight.Bold)
              .maxLines(1)
              .textAlign(TextAlign.Center)
          }
        }
        .width(EditorPage.KEY_SIZE_VP)
        .height(EditorPage.KEY_SIZE_VP)
        .position({
          x: this.toVpX(sp.x) - EditorPage.KEY_SIZE_VP / 2,
          y: this.toVpY(sp.y) - EditorPage.KEY_SIZE_VP / 2
        })
        .gesture(
          PanGesture({ fingers: 1 })
            .onActionStart(() => {
              this.dragInProgress = true;
              this.dragUid = sp.uid;
              this.dragBaseX = sp.x;
              this.dragBaseY = sp.y;
              this.dragLastOffsetX = 0;
              this.dragLastOffsetY = 0;
            })
            .onActionUpdate((event: GestureEvent) => {
              if (this.dragUid !== sp.uid) {
                return;
              }
              const nx: number = this.clamp(this.dragBaseX + this.vpToDesignX(event.offsetX), 0, EditorPage.DESIGN_W);
              const ny: number = this.clamp(this.dragBaseY + this.vpToDesignY(event.offsetY), 0, EditorPage.DESIGN_H);
              this.writeSubPoint(sp, nx, ny);
              this.touch();
            })
            .onActionCancel(() => {
              this.dragInProgress = false;
              this.dragUid = '';
            })
            .onActionEnd(() => {
              this.dragInProgress = false;
              // 拖到删除图标上删子点
              if (this.dragUid !== sp.uid) {
                return;
              }
              const nx: number = this.toVpX(sp.x);
              const ny: number = this.toVpY(sp.y);
              if (this.delW > 0 && nx >= this.delX && nx <= this.delX + this.delW &&
                ny >= this.delY && ny <= this.delY + this.delH) {
                this.removeSubPoint(sp);
              }
            })
        )
        .onClick(() => {
          // 点击分身 = 打开母键的设置面板（原版 Container.c():250-253 把 Divide 转成 parent 再开面板；
          // DragViewKeyDivide 没有覆盖单击）。分身删除只有拖到删除图标一种方式。
          // 面板文案「点击分身即可删除分身」描述的是游戏里的分身概念，不是编辑操作。
          this.selectedUid = sp.ctrlUid;
          this.panelTab = 1;
          this.touch();
        })
      }, (sp: SubPoint) => `${sp.uid}-${sp.x}-${sp.y}-${this.renderTick}`)

      // 视角（DragViewMouse：背景 r_bg + icon_shubiao）
      if (this.renderTick >= 0 && this.mapping.mouse !== null) {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(EditorPage.MOUSE_SIZE_VP)
            .height(EditorPage.MOUSE_SIZE_VP)
            .fill('#22000000')
            .stroke(Color.White)
            .strokeWidth(1)
            .strokeDashArray([1, 2])
          Image($r('app.media.icon_shubiao'))
            .width('82%')
            .height('82%')
            .objectFit(ImageFit.Contain)
            .draggable(false)
        }
        .width(EditorPage.MOUSE_SIZE_VP)
        .height(EditorPage.MOUSE_SIZE_VP)
        .position({
          x: this.mouseCx() - EditorPage.MOUSE_SIZE_VP / 2,
          y: this.mouseCy() - EditorPage.MOUSE_SIZE_VP / 2
        })
        .onClick(() => {
          // 选中视角并打开它的设置（此前误设为方向盘的 id）
          this.selectedUid = EditConst.UID_MOUSE;
          this.panelTab = 1;
          this.touch();
        })
        .gesture(
          PanGesture({ fingers: 1 })
            .onActionStart(() => {
              this.dragInProgress = true;
              if (this.mapping.mouse === null) {
                return;
              }
              this.dragUid = EditConst.UID_MOUSE;
              this.dragBaseX = this.mapping.mouse.centerX;
              this.dragBaseY = this.mapping.mouse.centerY;
              this.dragLastOffsetX = 0;
              this.dragLastOffsetY = 0;
            })
            .onActionUpdate((event: GestureEvent) => {
              if (this.dragUid !== EditConst.UID_MOUSE || this.mapping.mouse === null) {
                return;
              }
              this.dragLastOffsetX = event.offsetX;
              this.dragLastOffsetY = event.offsetY;
              this.mapping.mouse.centerX =
                this.clamp(this.dragBaseX + this.vpToDesignX(event.offsetX), 0, EditorPage.DESIGN_W);
              this.mapping.mouse.centerY =
                this.clamp(this.dragBaseY + this.vpToDesignY(event.offsetY), 0, EditorPage.DESIGN_H);
              this.touch();
            })
            .onActionCancel(() => {
              this.dragInProgress = false;
              this.dragUid = '';
            })
            .onActionEnd(() => {
              this.dragInProgress = false;
              // 拖到删除图标（dev_denoter）上松手 = 删除
              if (this.dragUid !== EditConst.UID_MOUSE || this.mapping.mouse === null) {
                return;
              }
              const cx: number = this.toVpX(this.mapping.mouse.centerX);
              const cy: number = this.toVpY(this.mapping.mouse.centerY);
              if (this.delW > 0 && cx >= this.delX && cx <= this.delX + this.delW &&
                cy >= this.delY && cy <= this.delY + this.delH) {
                this.mapping.mouse = null;
                if (this.selectedUid === EditConst.UID_MOUSE) {
                  this.selectedUid = '';
                  this.panelTab = 0;
                }
                this.touch();
                this.status = '已删除视角';
              }
            })
        )
      }

      // 控件 —— 1:1 对应安卓 drag_item_view.xml：
      //   圆形背景图按类型取（DragViewKey.java getTheme().l）+ 居中单行键名
      //   安卓只有一行键名；此前的「类型名 + 键名」两行是自己加的，已去掉
      ForEach(this.mapping.controls, (ctrl: EditControl) => {
        Stack({ alignContent: Alignment.Center }) {
          Image(this.keyImage(ctrl.type))
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .draggable(false)
          Text(this.keyName(ctrl.keyRaw))
            .fontSize(10)
            .fontColor(Color.White)
            .fontWeight(FontWeight.Bold)
            .maxLines(1)
            .textAlign(TextAlign.Center)
        }
        .width(EditorPage.KEY_SIZE_VP)
        .height(EditorPage.KEY_SIZE_VP)
        // 按下反馈（DragViewItem.b(boolean)：物理按下 alpha 0.5，编辑时实时可见）
        .opacity(this.pressedCodes.includes(ctrl.keyRaw) ? 0.5 :
          (this.capturing && this.selectedUid === ctrl.uid ? 0.7 : 1))
        .scale({ x: this.selectedUid === ctrl.uid ? 1.15 : 1, y: this.selectedUid === ctrl.uid ? 1.15 : 1 })
        .position({
          x: this.toVpX(ctrl.x) - EditorPage.KEY_SIZE_VP / 2,
          y: this.toVpY(ctrl.y) - EditorPage.KEY_SIZE_VP / 2
        })
        // 面板打开期间该按键「飞」到了面板徽标位：原画布位置不再显示（安卓是同一个视图被移动）；
        // 分身模式下母键隐藏，画面上只有分身（原版 DragViewContainer.java:1525 setVisibility(8)，
        // 数据保留在母键里，切回其它类型即恢复）
        .visibility(this.selectedUid === ctrl.uid && this.panelTab === 1 ? Visibility.None :
          (ctrl.type === 8 ? Visibility.None : Visibility.Visible))
        .onClick(() => {
          // 点按键：飞到面板徽标位（安卓把按键视图本身动画到面板左上角）
          this.openKeyConfig(ctrl);
        })
        .gesture(
          PanGesture({ fingers: 1 })
            .onActionStart(() => {
              this.dragInProgress = true;
              const c: EditControl | null = EditCodec.findControl(this.mapping, ctrl.uid);
              this.dragUid = ctrl.uid;
              this.dragBaseX = c === null ? 0 : c.x;
              this.dragBaseY = c === null ? 0 : c.y;
              this.dragLastOffsetX = 0;
              this.dragLastOffsetY = 0;
            })
            .onActionUpdate((event: GestureEvent) => {
              if (this.dragUid !== ctrl.uid) {
                return;
              }
              const c: EditControl | null = EditCodec.findControl(this.mapping, ctrl.uid);
              if (c === null) {
                return;
              }
              // offsetX/offsetY 是「自手势开始」的累计偏移
              this.dragLastOffsetX = event.offsetX;
              this.dragLastOffsetY = event.offsetY;
              c.x = this.clamp(this.dragBaseX + this.vpToDesignX(event.offsetX), 0, EditorPage.DESIGN_W);
              c.y = this.clamp(this.dragBaseY + this.vpToDesignY(event.offsetY), 0, EditorPage.DESIGN_H);
              this.touch();
            })
            .onActionCancel(() => {
              this.dragInProgress = false;
              this.dragUid = '';
            })
            .onActionEnd(() => {
              this.dragInProgress = false;
              // 删除判定（DragView.java:296-306）：松手时落在删除图标（dev_denoter）范围内 → 删除
              const c2: EditControl | null = EditCodec.findControl(this.mapping, ctrl.uid);
              if (c2 === null || this.delW <= 0) {
                return;
              }
              const cx2: number = this.toVpX(c2.x);
              const cy2: number = this.toVpY(c2.y);
              if (cx2 >= this.delX && cx2 <= this.delX + this.delW && cy2 >= this.delY && cy2 <= this.delY + this.delH) {
                if (EditCodec.removeControl(this.mapping, ctrl.uid)) {
                  this.selectedUid = this.selectedUid === ctrl.uid ? '' : this.selectedUid;
                  this.touch();
                  this.status = '已删除「' + this.keyName(c2.keyRaw) + '」';
                }
              }
            })
        )
      }, (ctrl: EditControl) => `${ctrl.uid}-${ctrl.x}-${ctrl.y}-${ctrl.keyRaw}-${this.renderTick}`)
    }
    .width('100%')
    .height('100%')
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.canvasW = Number(newArea.width);
      this.canvasH = Number(newArea.height);
    })
  }

  // ---------------- 设置面板（1:1 对齐安卓 DragViewConfigContainer） ----------------
  // 依据：layout-land/drag_view_config.xml —— 左右两栏，整屏高：
  //   左栏：顶部 80dp「按键图标 + 功能名」，下方 RecyclerView 设置项列表（每行 40dp，点击切换）
  //   右栏：类型名(drag_config_state) + 说明(drag_config_stv_doc) + 专属控件容器(drag_config_fl_container)
  //         + 底部按钮(drag_config_back)
  // 触发（DragViewConfigContainer.java:307-330）：被点的按键飞到左上角（300ms 动画）后面板淡入

  @Builder
  cfgPanel(): void {
    // 根背景 = 纯黑不透明（原版 black_test.png 实测 RGBA(0,0,0,255)）：面板打开整屏盖住
    // 游戏截图与工具栏——半透明会让工具栏文字透出来与面板文字重叠（用户实测踩坑）
    Row() {
      // ---- 左栏（weight 1/4）：头部「功能名在左 + 徽标在右」+ 设置项列表 ----
      Column() {
        // 头部 80dp：功能名（weight=1）+ 40dp 徽标（被点的按键飞到这里；原版 item_container 在头部右侧）
        Row({ space: 10 }) {
          Text(this.cfgFuncName())
            .fontSize(14)
            .fontColor(Color.White)
            .layoutWeight(1)
            .maxLines(1)
            .textAlign(TextAlign.Center)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.cfgKeyBadge()
        }
        .width('100%')
        .height(80)
        .padding(4)
        .backgroundColor('#0DFFFFFF')

        // 设置项列表（每行 40dp；对应原版 drag_config_item_view.xml：40dp、点击切换）
        List() {
          ForEach(this.cfgItems(), (it: CfgItem) => {
            ListItem() {
              Row() {
                Text(it.label)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                Blank()
                Text(it.value)
                  .fontSize(13)
                  .fontColor('#7FD3FF')
              }
              .width('100%')
              .height(40)
              .padding({ left: 12, right: 12 })
              .margin({ bottom: 5 })
              // 当前功能项高亮（原版 drag_config_item_view.xml 的 state_drawable：drag_config_item_foc）
              .backgroundColor(this.cfgItems()[this.cfgSel()].key === it.key ? '#3355CC' : '#33000000')
              .borderRadius(8)
              .onClick(() => {
                this.onCfgItem(it.key);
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

      // ---- 右栏（weight 3/4）：类型 + 说明 + 专属控件 + 右对齐「保存」 ----
      Column() {
        Text(this.cfgTypeName())
          .fontSize(15)
          .fontColor(Color.White)
          .width('100%')
          .padding(8)
        Text(this.cfgDoc())
          .fontSize(12)
          .fontColor('#CCCCCC')
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 6 })
        // 专属控件 —— 逐项对照安卓逍遥模式各面板类（DragViewConfigKey*Utman），只实现源码里有的控件
        Column({ space: 8 }) {
          // ---- 方向盘（DragViewConfigDorNormalUtman + dragv_dor_config_view_utman.xml）----
          // 逍遥模式左栏只有「普通模式」一项（acj.j()：200）；
          // 右栏 = 说明「摇杆普通设置」+ 疾跑切换开关 + 自定义方向键（依次按下四个键）
          if (this.isDirectionSelected()) {
            // 疾跑切换开关（drag_config_dor_run_fast_shift_toggle）
            Row({ space: 8 }) {
              Text('疾跑切换开关（Caps）：').fontSize(12).fontColor(Color.White)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.mapping.direction !== null && this.mapping.direction.walkOn === 1 })
                .onChange((on: boolean) => {
                  if (this.mapping.direction !== null) {
                    this.mapping.direction.walkOn = on ? 1 : 0;
                    this.touch();
                  }
                })
            }
            .width('100%')
            if (this.mapping.direction !== null && this.mapping.direction.walkOn === 1) {
              // drag_view_config_int_slowly_mode_key_description：「%s将作为静步触发键」
              Text(this.keyName(this.mapping.direction.walkKey) + '将作为静步触发键')
                .fontSize(11)
                .fontColor('#7FD3FF')
                .width('100%')
            }
            // 自定义方向键（drag_view_config_direction_key_setting_reminder）：
            // 安卓为十字表格（custom_keys_denoter）——「上」居中独占一行，下一行「左 / 下 / 右」，
            // 格内只显示键名（DorNormalUtman.java:336-343），方向靠格子位置表达
            Text('请依次按下四个键进行设置').fontSize(12).fontColor(Color.White).width('100%')
            Row() {
              Blank()
              DirKeyCell({ keyName: this.dirUpName(), onTap: (): void => {
                this.startDirKeyCapture(0);
              }})
              Blank()
            }
            .width('100%')
            Divider().color('#FF333333').strokeWidth(1)
            Row() {
              DirKeyCell({ keyName: this.dirLeftName(), onTap: (): void => {
                this.startDirKeyCapture(1);
              }})
              DirKeyCell({ keyName: this.dirDownName(), onTap: (): void => {
                this.startDirKeyCapture(2);
              }})
              DirKeyCell({ keyName: this.dirRightName(), onTap: (): void => {
                this.startDirKeyCapture(3);
              }})
            }
            .width('100%')
          } else if (this.isMotionSelected()) {
            // ---- 摇杆（DragViewConfigMotionNormal）：逍遥模式下只有「疾跑锁定开关」与「锁定键」 ----
            // 开关是纯界面状态（安卓 onCheckedChanged 打开时只显示区域、不写数据，:97-105）；
            // 关闭时才写 lock_run=0（:101-104）。写键是第二步：点「设置」再按设备按键。
            Row({ space: 8 }) {
              Text('疾跑锁定开关：').fontSize(12).fontColor(Color.White)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.lockUiOn || this.selLockRun() > 0 })
                .onChange((on: boolean) => {
                  if (on) {
                    this.lockUiOn = true;
                  } else {
                    this.lockUiOn = false;
                    this.setMotionLockRun(0);
                    this.lockCapture = false;
                  }
                })
            }
            .width('100%')
            if (this.lockUiOn || this.selLockRun() > 0) {
              // drag_config_dor_lock「锁定键：」
              Text('锁定键：' + this.keyName(this.selLockRun()))
                .fontSize(12)
                .fontColor('#7FD3FF')
                .width('100%')
              // drag_config_dor_run_fast_tips「请点击按钮并按设备按键进行设置，当前：」
              Row({ space: 8 }) {
                Text(this.lockCapture ? '请按设备按键…' : '请点击按钮并按设备按键进行设置，当前：' +
                  this.keyName(this.selLockRun()))
                  .fontSize(11)
                  .fontColor('#CCCCCC')
                  .layoutWeight(1)
                Button('设置')
                  .height(30)
                  .fontSize(11)
                  .backgroundColor('#1E64D6')
                  .fontColor(Color.White)
                  .onClick(() => {
                    this.lockCapture = true;
                    this.status = '请按设备按键，作为疾跑锁定触发键';
                  })
              }
              .width('100%')
            }
          } else if (this.isMouseSelected()) {
            // ---- 视角（DragViewConfigMouseFpsUtman + drag_config_setting_mouse_fps_view.xml）----
            // 逍遥模式只显示「鼠标速度：」滑杆（icon_speed_seekbar）：布局里写的是 1..10，
            // 但代码把范围改成 1..255、默认 5（DragViewConfigMouseFpsUtman.java:165
            // 的 getConfigBuilder().c(5).b(255).a(1)），写入 MouseBean.moveSpeed。
            // 同面板的「FPS 移动速度」「半径」「滚轮」等容器在 Utman 版里全部隐藏（:106-109）。
            Text('鼠标速度：').fontSize(12).fontColor(Color.White).width('100%')
            Row({ space: 8 }) {
              Text('慢').fontSize(11).fontColor('#CCCCCC')
              Slider({ value: this.cfgMoveSpeed(), min: 1, max: 255, step: 1, style: SliderStyle.OutSet })
                .layoutWeight(1)
                .onChange((v: number) => {
                  if (this.mapping.mouse !== null) {
                    this.mapping.mouse.moveSpeed = v;
                    this.touch();
                  }
                })
              Text('快').fontSize(11).fontColor('#CCCCCC')
            }
            .width('100%')
            Text(`${this.cfgMoveSpeed()}`).fontSize(11).fontColor('#7FD3FF').width('100%')
            // drag_config_container_icon_speed_desc（:110 设为可见）
            Text('速度建议设置成【32】，如果鼠标速度过慢，建议调整鼠标自身DPI。32为鼠标原始速度，平滑度最好。超过32会在原始速度上增加倍速，影响平滑度。')
              .fontSize(10)
              .fontColor('#CCCCCC')
              .width('100%')
          } else if (this.current() !== null) {
            // ---- 普通点击（DragViewConfigKeyNormalUtman）----
            // 右栏为「防止【吃鸡类游戏】视觉失灵：」标题 + 关闭 / 开启 / 上/下车专用 三态
            // （drag_config_normal_avoid_eye_not_work*；K3 上 a.b() 为 false，所以这块是显示的）。
            // 不显示「压枪力度」滑杆：其容器 drag_config_fps_fire_balance_container 在 Utman 面板里
            // 从未被设为可见（DragViewConfigKeyNormalUtman.java:83 仅 findView，XML 默认 gone）。
            if (this.currentType() === 1) {
              Text('防止【吃鸡类游戏】视觉失灵：').fontSize(12).fontColor(Color.White).width('100%')
              Row({ space: 6 }) {
                SegBtn({ label: '关闭', on: this.currentUpmouse() === 0, onTap: (): void => {
                  this.setUpmouse(0);
                }})
                SegBtn({ label: '开启', on: this.currentUpmouse() === 1, onTap: (): void => {
                  this.setUpmouse(1);
                }})
                SegBtn({ label: '上/下车专用', on: this.currentUpmouse() === 2, onTap: (): void => {
                  this.setUpmouse(2);
                }})
              }
              .width('100%')
              // drag_config_normal_avoid_eye_not_work_desc（strings.xml:392-395 原文，K3 上可见）
              Text('防失灵设置建议： 禁止开启：开火、跳跃、卧倒、跳跃、小眼睛、人物移动 需要开启：物品拾取等 仅在遇到因为点击某个按键导致视角无法转动时，启用防失灵')
                .fontSize(10)
                .fontColor('#CCCCCC')
                .width('100%')
            }
            // ---- 连续点击（DragViewConfigKeyRepeatUtman + repeat_view_utman.xml）----
            else if (this.currentType() === 7) {
              Text('速度设置：').fontSize(12).fontColor(Color.White).width('100%')
              // drag_config_container_center_below_seekbar：范围 1..10，默认 5
              Row({ space: 8 }) {
                Text('慢').fontSize(11).fontColor('#CCCCCC')
                Slider({ value: this.cfgFreq() < 1 ? 5 : this.cfgFreq(), min: 1, max: 10, step: 1,
                  style: SliderStyle.OutSet })
                  .layoutWeight(1)
                  .onChange((v: number) => {
                    const c: EditControl | null = this.current();
                    if (c !== null) {
                      c.freq = v;
                      this.touch();
                    }
                  })
                Text('快').fontSize(11).fontColor('#CCCCCC')
              }
              .width('100%')
              // 开关键（全局）：key_global_on_off + 设置按键 / 清除按键
              Row({ space: 8 }) {
                Text('开关键（全局）').fontSize(12).fontColor(Color.White)
                Blank()
                Text(this.repeatCapture ? '点击键鼠/手柄输入按键' : this.cfgRepeatSwitchText())
                  .fontSize(12)
                  .fontColor('#7FD3FF')
                Button('设置按键')
                  .height(30)
                  .fontSize(11)
                  .backgroundColor('#1E64D6')
                  .fontColor(Color.White)
                  .onClick(() => {
                    // 原版 key_repeat_tips_input：「点击键鼠/手柄输入按键」，进入等待按键
                    this.repeatCapture = !this.repeatCapture;
                    this.status = this.repeatCapture ? '点击键鼠/手柄输入按键' : '';
                  })
                // 原版按钮运行时文案被改成「恢复默认」（RepeatUtman.java:78 setText keys_map_btn_reset）
                Button('恢复默认')
                  .height(30)
                  .fontSize(11)
                  .backgroundColor('#555555')
                  .fontColor(Color.White)
                  .onClick(() => {
                    // 原版 sbtn_assist_clear（文案 keys_map_btn_reset「恢复默认」）：
                    // 把全局开关键清回未设置。写映射对象的 repeatSwitch，编码器读的正是这个字段。
                    this.mapping.repeatSwitch = 0;
                    this.repeatCapture = false;
                    this.touch();
                  })
              }
              .width('100%')
            }
            // ---- 按下抬起点击（DragViewConfigKeyDoubleClickUtman）----
            // 「关闭 / 开启」两个按钮（:114-118 加 close/open，onClick :204-207 写 upmouse 0/1），
            // 第三项「上/下车专用」在该面板被隐藏（:114 m.setVisibility(8)）。
            // 原版面板里的抬起延迟滑杆（downupDelay）不显示：该容器在 Utman 面板中从未被设为可见，
            // 逍遥模式编码器也不写该字段（复核确认，此前注释只说对了一半）。
            else if (this.currentType() === 10) {
              // 该面板同样含防失灵区（DoubleClickUtman.java:108-111：a.b() 为假即显示，K3 可见），
              // 但「上/下车专用」被隐藏（:114）、说明文字被隐藏（:115）
              Text('防止【吃鸡类游戏】视觉失灵：').fontSize(12).fontColor(Color.White).width('100%')
              Row({ space: 8 }) {
                SegBtn({ label: '关闭', on: this.currentUpmouse() === 0, onTap: (): void => {
                  this.setUpmouse(0);
                }})
                SegBtn({ label: '开启', on: this.currentUpmouse() === 1, onTap: (): void => {
                  this.setUpmouse(1);
                }})
              }
              .width('100%')
            }
            // ---- 分身模式（DragViewConfigKeyDivideUtman + drag_config_setting_key_divide_utman.xml）----
            // 「分身设置：」+ 数量选择 2/3（key_divide_values）+「关闭 / 开启」
            // 数量变化：增加时用主键坐标生成分身点，减少时从前面移除（d(int)）
            else if (this.currentType() === 8) {
              Text('分身设置：').fontSize(12).fontColor(Color.White).width('100%')
              Row({ space: 8 }) {
                SegBtn({ label: '2', on: this.currentPointCount() === 2, onTap: (): void => {
                  this.setPointCount(2);
                }})
                SegBtn({ label: '3', on: this.currentPointCount() === 3, onTap: (): void => {
                  this.setPointCount(3);
                }})
              }
              .width('100%')
              Row({ space: 8 }) {
                SegBtn({ label: '关闭', on: this.currentUpmouse() === 0, onTap: (): void => {
                  this.setUpmouse(0);
                }})
                SegBtn({ label: '开启', on: this.currentUpmouse() === 1, onTap: (): void => {
                  this.setUpmouse(1);
                }})
              }
              .width('100%')
            }
            // ---- 按下点击（DragViewConfigKeyPressClick + normal_view.xml）----
            // 该面板唯一被显式设为可见的附加容器是 toggle_is_mouse_protect_container
            // （DragViewConfigKeyPressClick：this.n.setVisibility(0)，n = toggle_is_mouse_protect_container），
            // 开关写 KeyBean.upmouse（1=开 / 0=关，LocalMUtman:82 同款语义）。
            else if (this.currentType() === 17) {
              // 原版该开关是**有条件可见**：PressClick:142-144
              //   `if (!acj.k() || !hjdevice.a.b()) this.n.setVisibility(0);`
              // 逍遥模式下 acj.k() 恒 true，故条件退化为 !a.b()；a.b() 为
              // 「deviceType 是 4 或 8」的设备（hjdevice/a.java:151-154）——这些型号原版不显示。
              if (this.supportsMouseProtect()) {
                Row({ space: 8 }) {
                  Text('鼠标保护').fontSize(12).fontColor(Color.White).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.currentUpmouse() === 1 })
                    .onChange((on: boolean) => {
                      this.setUpmouse(on ? 1 : 0);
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
            else if (this.currentType() === 13) {
              Text('适用于吃鸡类游戏小眼睛自由查看视角功能。')
                .fontSize(10)
                .fontColor('#CCCCCC')
                .width('100%')
            }
            // 按键宏（type23）依赖宏库数据，本仓无宏数据，只有说明文字
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 8, right: 8 })

        // 底部按钮：100dp 宽、居中（原版 drag_config_back）
        Row() {
          // 原版底部按钮：非待机键时文案为「保存」（DragViewConfigContainer.java:607，R.string.drag_config_btn_save）；
          // 点击后按键飞回画布原位、面板淡出（i():337-349）
          Button('保存')
            .width(100)
            .fontSize(13)
            .backgroundColor('#1E64D6')
            .fontColor(Color.White)
            .onClick(() => {
              this.closeCfgPanel();
            })
        }
        .width('100%')
        // 底部按钮右对齐（原版 drag_config_back 的 layout_alignParentRight="true"）
        .justifyContent(FlexAlign.End)
        .padding(5)
      }
      .width('75%')
      .height('100%')
      .backgroundColor('#0DFFFFFF')
      .margin({ left: 4 })
      .padding(5)
    }
    .width('100%')
    .height('100%')
    // 根背景 = 原版 black_test（纯黑不透明）：面板打开整屏盖住游戏截图与工具栏，杜绝文字透底重叠
    .backgroundColor('#000000')
    .padding(5)
    // 面板淡入 / 淡出（原版 alpha 0↔1，300ms，DragViewConfigContainer.java:326、:343）
    .transition(TransitionEffect.OPACITY.animation({ duration: 300 }))
  }

  /** 左栏头部右侧的徽标：普通按键显示其外观（飞行落位后露出），其它控件显示对应图标 */
  @Builder
  cfgKeyBadge(): void {
    if (this.current() !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Image(this.keyImage(this.currentType()))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .draggable(false)
        Text(this.keyName(this.currentKeyRaw()))
          .fontSize(9)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Bold)
          .maxLines(1)
      }
      .width(40)
      .height(40)
      .opacity(this.flyActive && !this.flyLanded ? 0 : 1)
      .onAreaChange((_o: Area, n: Area) => {
        // 记录徽标中心（vp，全局坐标）——飞行动画的落点（不再写死坐标）
        this.badgeCX = n.globalPosition.x as number + (n.width as number) / 2;
        this.badgeCY = n.globalPosition.y as number + (n.height as number) / 2;
      })
    } else {
      // 方向盘/摇杆/视角：徽标 = 该控件自己的图标（安卓面板左上角就是被移过来的控件本身）
      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(40)
          .height(40)
          .fill('#22000000')
          .stroke(Color.White)
          .strokeWidth(1)
          .strokeDashArray([1, 2])
        Image(this.badgeIcon())
          .width('78%')
          .height('78%')
          .objectFit(ImageFit.Contain)
          .draggable(false)
      }
      .width(40)
      .height(40)
      .onAreaChange((_o: Area, n: Area) => {
        this.badgeCX = n.globalPosition.x as number + (n.width as number) / 2;
        this.badgeCY = n.globalPosition.y as number + (n.height as number) / 2;
      })
    }
  }

  /** 点按键：按键飞到面板左上角徽标位（300ms，DragViewConfigContainer.h():307-330）后面板淡入 */
  private openKeyConfig(ctrl: EditControl): void {
    if (this.flyActive) {
      return;
    }
    const cx: number = this.toVpX(ctrl.x);
    const cy: number = this.toVpY(ctrl.y);
    this.flyFromX = cx;
    this.flyFromY = cy;
    this.flyX = cx;
    this.flyY = cy;
    this.flyLanded = false;
    this.flyActive = true;
    this.selectedUid = ctrl.uid;
    this.panelTab = 1;
    this.touch();
    this.getUIContext().animateTo({ duration: 300 }, () => {
      // 徽标位中心：徽标实际位置由 cfgKeyBadge 的 onAreaChange 实时采集（头部右侧，不再写死）；
      // 尚未采集到时回退到左栏头部的大致位置
      this.flyX = this.badgeCX > 0 ? this.badgeCX : this.canvasW * 0.25 - 27;
      this.flyY = this.badgeCY > 0 ? this.badgeCY : 44;
    });
    setTimeout(() => {
      this.flyLanded = true;
    }, 320);
  }

  /** 「保存」：按键飞回画布原位（i():337-341）、面板淡出（:343-349） */
  private closeCfgPanel(): void {
    if (this.flyActive) {
      // 浮层重新接管显示（徽标隐藏），从徽标位飞回画布
      this.flyLanded = false;
      this.getUIContext().animateTo({ duration: 300 }, () => {
        this.flyX = this.flyFromX;
        this.flyY = this.flyFromY;
      });
      setTimeout(() => {
        this.flyActive = false;
        this.panelTab = 0;
      }, 310);
    } else {
      this.panelTab = 0;
    }
  }

  
  /**
   * 左栏「功能项」列表 —— 原样对应安卓 acj.b(int)（SettingConfigTypesUtils）在逍遥模式下的列表，
   * 名称取 acj.b(Context,int)，说明取 acj.a(Context,int) 的原文：
   *   19 普通点击 / 16 按下点击 / 21 按下抬起点击 / 23 连续点击 / 24 分身模式 / 20 吃鸡视角 / 27 按键宏
   * 「辅助射击(22)」在 K3 上不出现：条件 !a.b() && i.f(key) 对键盘键不成立（a.b(): deviceType 4 或 8；i.f(): 键码 25-29/34-38）
   * 「MOBA模式(25)」在 K3 上不出现：条件 a.a() 为 deviceType==4
   */
  private cfgItems(): Array<CfgItem> {
    const tick: number = this.renderTick; // 建立 @State 依赖：切换功能后面板整体重算
    // 左栏功能项按控件种类取（DragViewConfigContainer.java:379-544 的 instanceof 分支（Key 379 / Motion 492 / Mouse 512 / Dor 536））：
    //   DragViewMotion 摇杆 → acj.j()   逍遥模式 = [200]，项名 acj.b(ctx,200) = 「普通点击」
    //   DragViewMouse  视角 → acj.g()   逍遥模式 = [102]，项名 acj.b(ctx,102) = 「普通点击」
    //   DragViewDor    方向盘 → acj.i() 逍遥模式 = [502]，项名 acj.b(ctx,502) = 「基本设置」
    // 名称出处（acj.b 的嵌套 if 按括号深度实算，z1/acj.java:331-431）：
    //   i==200 → :431 TIP_OF_KEY_NORMAL「普通点击」；i==700 → :429 同上；
    //   i==800 → :427 drag_view_config_one_key_two_clicking_mode_tag「弹窗模式」；
    //   switch 内 case 27 → break 落到 :425 TIP_KEY_RECORD_MACRO_UTMAN「按键宏」。
    // 即摇杆项的原版名称就是「普通点击」（其说明文案 acj.a(ctx,200)=DOC_OF_MOTION_NORMAL
    // 「摇杆普通设置。」能把两者区分开），按 1:1 复刻照抄。
    if (this.isMotionSelected()) {
      const ml: Array<CfgItem> = [new CfgItem('200', '普通点击', '')];
      return ml;
    }
    if (this.isMouseSelected()) {
      const el: Array<CfgItem> = [new CfgItem('102', '普通点击', '')];
      return el;
    }
    if (this.isDirectionSelected()) {
      const dl: Array<CfgItem> = [new CfgItem('502', '基本设置', '')];
      return dl;
    }
    const list: Array<CfgItem> = [
      new CfgItem('19', '普通点击', ''),
      new CfgItem('16', '按下点击', ''),
      new CfgItem('21', '按下抬起点击', ''),
      new CfgItem('23', '连续点击', ''),
      new CfgItem('24', '分身模式', ''),
      new CfgItem('20', '吃鸡视角', ''),
      new CfgItem('27', '按键宏', '')
    ];
    return list;
  }

  /** 选中项的索引（按当前 KeyBean.type 映射到功能项，映射关系取 acj.c(int)） */
  private cfgSelIndex(): number {
    if (this.isDirectionSelected()) {
      return 0;
    }
    const ty: number = this.currentType();
    if (ty === 17) {
      return 1;
    }
    if (ty === 10) {
      return 2;
    }
    if (ty === 7) {
      return 3;
    }
    if (ty === 8) {
      return 4;
    }
    if (ty === 13) {
      return 5;
    }
    if (ty === 23) {
      return 6;
    }
    return 0;
  }

  /** 当前选中的功能项索引 */
  private cfgSel(): number {
    return this.cfgSelIndex();
  }

  /** 功能名（原版 drag_config_state_func） */
  private cfgFuncName(): string {
    const items: Array<CfgItem> = this.cfgItems();
    return items[this.cfgSel()].label;
  }

  /** 说明文字（原版 drag_config_stv_doc，取 acj.a(Context,int) 原文；安卓无文案的项返回空串） */
  private cfgDoc(): string {
    const tick: number = this.renderTick; // 建立 @State 依赖
    if (this.isDirectionSelected()) {
      // acj.a(ctx,502) → drag_view_config_direction_basic_setting
      return '方向键，可在映射界面双指放大。';
    }
    if (this.isMotionSelected()) {
      // acj.a(ctx,200) → DOC_OF_MOTION_NORMAL
      return '摇杆普通设置。';
    }
    if (this.isMouseSelected()) {
      // acj.a(ctx,102) → DOC_OF_MOUSE_NORMAL（与 100 共用）
      return '鼠标滑动方式，FPS移动速度，指针速度设置';
    }
    switch (this.cfgSel()) {
      case 0:
        // acj.a(ctx,19) → DOC_OF_KEY_NORMAL
        return '普通模式，模拟一次在屏幕上的点击。';
      case 1:
        // acj.a(ctx,16) → DOC_OF_PRESS_CLICK
        return '按下按钮点击';
      case 2:
        // acj.a(ctx,21) → drag_view_config_one_key_two_clicking_mode
        return '弹窗模式：按下当前键点击红色区域，松开点击蓝色区域。';
      case 3:
        // acj.a(ctx,23) → DOC_OF_KEY_REPEAT
        return '连击模式，表示在屏幕上某一个点进行固定频率的点击。';
      case 4:
        // acj.a(ctx,24) → DOC_OF_KEY_DIVIDE
        return '点击设置区域，即可生成分身，最多可拥有两个分身，点击分身即可删除分身。';
      case 5:
        // acj.a(ctx,20) → DOC_OF_LOCAL_MOUSE
        return '适用于吃鸡类游戏小眼睛自由查看视角功能';
      case 6:
        // acj.a(ctx,27) 无返回值，安卓此处说明为空
        return '';
      default:
        return '';
    }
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
    //   27 按键宏   → 23     （DragViewConfigKeyRecordMacroUtman2 setType(23)）
    // acd.java 的主循环直接用 next.getType() 判断（case 1/10/17/20/…），没有归一化步骤，
    // 所以写进设备的必须是右列那套值。
    const types: Array<number> = [1, 17, 10, 7, 8, 13, 23];
    let idx: number = -1;
    const items: Array<CfgItem> = this.cfgItems();
    for (let i = 0; i < items.length; i++) {
      if (items[i].key === key) {
        idx = i;
      }
    }
    if (idx >= 0 && idx < types.length) {
      c.type = types[idx];
      // 切到分身模式：分身点用主键坐标初始化（安卓 DivideUtman.d(int):176 就是
      // points.add(new PointBeanPercent(getX(), getY()))，所以多个分身初始完全重叠，
      // 原版也如此、靠用户拖动分开）。下面给出提示，避免用户以为只生成了一个。
      if (c.type === 8 && c.points.length < 2) {
        this.initDividePoints(c, 2);
      }
      // 切到一键两击：第二触点（松开点）默认在主键右侧 400 设计像素处
      if (c.type === 10 && c.endX <= 0) {
        c.endX = this.clamp(c.x + 400, 0, EditorPage.DESIGN_W);
        c.endY = c.y;
      }
      this.touch();
      if (c.type === 8) {
        this.status = '已切换为：' + items[idx].label + '（' + c.points.length +
          ' 个分身重叠在主键位置，拖动其中一个可分开）';
      } else {
        this.status = '已切换为：' + items[idx].label;
      }
    }
  }

  /** 用主键坐标生成分身点（不足时补齐；同 DivideUtman.d(int) 增加分支） */
  private initDividePoints(c: EditControl, count: number): void {
    const pts: Array<XyPoint> = c.points.slice();
    while (pts.length < count) {
      const p: XyPoint = new XyPoint();
      p.x = c.x;
      p.y = c.y;
      pts.push(p);
    }
    c.points = pts;
  }

  /** 类型名（原版 drag_config_state）：与功能名一致 */
  private cfgTypeName(): string {
    return this.cfgFuncName();
  }
  private cfgFreq(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.freq;
  }

  // ---- 设置面板专属控件的读写辅助（字段含义均对照安卓 KeyBean）----
  // 三态/两态按钮已改为上面的 SegBtn 组件（@Builder 按值传参不刷新）。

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

  /** 方向盘中心（vp）。读 renderTick：嵌套对象字段（direction.centerX）的修改 ArkUI 观察不到，
   *  不读它的话拖动时位置表达式不会重算——这是方向盘/视角此前「拖不动」的根因（普通按键靠
   *  ForEach 键函数里的 renderTick 整体重建，所以能动）。 */
  private dirCx(): number {
    const tick: number = this.renderTick;
    const d: XyDirection | null = this.mapping.direction;
    return d === null || tick < 0 ? 0 : this.toVpX(d.centerX);
  }

  private dirCy(): number {
    const tick: number = this.renderTick;
    const d: XyDirection | null = this.mapping.direction;
    return d === null || tick < 0 ? 0 : this.toVpY(d.centerY);
  }

  /** 视角中心（vp），同上需 renderTick 依赖 */
  private mouseCx(): number {
    const tick: number = this.renderTick;
    const m: XyMouse | null = this.mapping.mouse;
    return m === null || tick < 0 ? 0 : this.toVpX(m.centerX);
  }

  private mouseCy(): number {
    const tick: number = this.renderTick;
    const m: XyMouse | null = this.mapping.mouse;
    return m === null || tick < 0 ? 0 : this.toVpY(m.centerY);
  }

  /**
   * 方向盘/摇杆的显示直径（vp）＝ 2r 按屏幕换算——安卓直接用 r*2px 建视图
   * （DragViewContainer.java:1326-1331 方向盘、:1414-1422 摇杆；r<=0 回退 55/60dp）。
   * r 的单位是「短边=screenMin 的屏幕上的 px」→ 直径 vp = 2r/screenMin*画布短边vp。
   * 读 renderTick：r 的修改不被观察，不读它缩放时尺寸不会变。
   */
  private dirSizeVp(): number {
    const tick: number = this.renderTick;
    const d: XyDirection | null = this.mapping.direction;
    if (d === null || tick < 0) {
      return EditorPage.DOR_SIZE_VP;
    }
    const shortVp: number = Math.min(this.canvasW, this.canvasH);
    if (d.r <= 0 || this.mapping.screenMin <= 0 || shortVp <= 0) {
      return EditorPage.DOR_SIZE_VP;
    }
    return this.clamp(2 * d.r / this.mapping.screenMin * shortVp, 40, 240);
  }

  /** 摇杆尺寸（按 ForEach 条目自己的 r 取；键函数带 renderTick，条目会整体重建） */
  private motionSizeVpOf(motion: XyMotion): number {
    const tick: number = this.renderTick;
    if (tick < 0) {
      return EditorPage.MOTION_SIZE_VP;
    }
    const shortVp: number = Math.min(this.canvasW, this.canvasH);
    if (motion.r <= 0 || this.mapping.screenMin <= 0 || shortVp <= 0) {
      return EditorPage.MOTION_SIZE_VP;
    }
    return this.clamp(2 * motion.r / this.mapping.screenMin * shortVp, 40, 240);
  }

  /** 面板徽标的图标（方向盘/摇杆/视角各用自己的图标，与画布外观一致） */
  private badgeIcon(): Resource {
    const tick: number = this.renderTick;
    if (this.isMotionSelected()) {
      const m: XyMotion | null = this.selMotion();
      return m !== null && m.motionId === 1 ? $r('app.media.ls_mode_normal') : $r('app.media.rs_mode_normal');
    }
    if (this.isMouseSelected()) {
      return $r('app.media.icon_shubiao');
    }
    return $r('app.media.icon_shangxiazuoyou_gao');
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
   * 原版 DragViewConfigDorNormalUtman：依次捕获四个键，重复会提示「此键已经被设置为方向X键」。
   */
  private startDirKeyCapture(slot: number): void {
    if (this.mapping.direction === null) {
      return;
    }
    this.dirCaptureSlot = slot;
    this.capturing = true;
    this.status = '请按下一个键，作为' + ['方向上键', '方向左键', '方向下键', '方向右键'][slot];
  }

  /** 捕获到的键写入方向盘对应方向（drag） */
  private applyDirKey(code: number): void {
    if (this.mapping.direction === null) {
      return;
    }
    const d: XyDirection = this.mapping.direction;
    // 原版：不能与其它方向键/静步键相同（key_setting_desc_as_dor_*）
    const used: Array<number> = [d.up, d.right, d.down, d.left, d.walkKey];
    let dup: boolean = false;
    for (let i = 0; i < used.length; i++) {
      if (used[i] === code) {
        dup = true;
      }
    }
    if (dup) {
      this.status = '此键已经被设置为其它方向键，请重新设置';
      return;
    }
    if (this.dirCaptureSlot === 0) {
      d.up = code;
    } else if (this.dirCaptureSlot === 1) {
      d.left = code;
    } else if (this.dirCaptureSlot === 2) {
      d.down = code;
    } else if (this.dirCaptureSlot === 3) {
      d.right = code;
    }
    this.capturing = false;
    this.dirCaptureSlot = -1;
    this.touch();
    this.status = '已设置：' + this.keyName(code);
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
  private setPointCount(count: number): void {
    const c: EditControl | null = this.current();
    if (c === null) {
      return;
    }
    const pts: Array<XyPoint> = c.points.slice();
    while (pts.length > count) {
      pts.shift();
    }
    while (pts.length < count) {
      const p: XyPoint = new XyPoint();
      p.x = c.x;
      p.y = c.y;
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
    const type: number = this.snap.capability.type;
    return type !== 4 && type !== 8;
  }

  /** 当前按键的 r（视角范围标记：-2 无边框 / -3 全屏 / >0 半径） */
  private currentR(): number {
    const tick: number = this.renderTick;
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.r;
  }

  private setUpmouse(v: number): void {
    const c: EditControl | null = this.current();
    if (c !== null) {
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
  }

  private current(): EditControl | null {
    return EditCodec.findControl(this.mapping, this.selectedUid);
  }

  private currentType(): number {
    const tick: number = this.renderTick; // 建立 @State 依赖：嵌套对象字段变化时重算
    const c: EditControl | null = this.current();
    return c === null ? 1 : c.type;
  }

  private typeIndex(type: number): number {
    for (let i = 0; i < EditorPage.TYPE_OPTIONS.length; i++) {
      if (EditorPage.TYPE_OPTIONS[i].type === type) {
        return i;
      }
    }
    return 0;
  }

  private currentKeyRaw(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.keyRaw;
  }

  private currentX(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.x;
  }

  private currentY(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.y;
  }

  private currentEndX(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.endX;
  }

  private currentEndY(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.endY;
  }

  private currentFreq(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.freq;
  }

  private keyName(code: number): string {
    if (code === 0) {
      return '未绑定';
    }
    return HjKeyCode.nameOf(code);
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
    AppStorage.setOrCreate<string>('editor.pendingPreset', '');
    this.mapping = EditCodec.fromPresetText(pending, this.gameId, this.slot);
    this.selectedUid = '';
    if (EditCodec.lastPresetError.length > 0) {
      this.status = '预置载入失败：' + EditCodec.lastPresetError;
    } else {
      this.touch();
      this.status = '已载入预置：' + EditCodec.summary(this.mapping);
    }
  }

  private handleInput(ev: HjInputEvent): void {
    // 按下态跟踪（DragViewItem.b(boolean)：按下 alpha 0.5 / 抬起恢复）——任何状态下都更新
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
    }
    if (ev.kind === HjEventKind.JOYSTICK) {
      // K3（V2）的摇杆帧 0xFFF2 只带一组 X/Y，协议里没有第二个摇杆，所以只对应摇杆 1
      if (this.panelTab !== 1 && (ev.x !== 0 || ev.y !== 0) && this.mapping.motions.length === 0) {
        this.addMotion();
      }
      return;
    }
    if (ev.kind === HjEventKind.MOUSE_MOVE) {
      if (this.panelTab !== 1 && (ev.x !== 0 || ev.y !== 0) && this.mapping.mouse === null) {
        this.toggleMouse();
      }
      return;
    }
    if (ev.kind !== HjEventKind.KEY) {
      return;
    }
    // 连续点击的「开关键（全局）」捕获：写入映射对象的 repeatSwitch（原版 a(int,int) :146-156 → setRepeatClickSwitch）。
    // 必须排在「重绑定当前键」之前，否则会被当成给当前按键换键。
    if (this.repeatCapture) {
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
      this.mapping.repeatSwitch = ev.code;
      this.touch();
      this.status = '已设置开关键：' + this.keyName(ev.code);
      return;
    }
    if (this.panelTab === 1 && this.capturing && this.dirCaptureSlot >= 0) {
      this.applyDirKey(ev.code);
      return;
    }
    // 摇杆的疾跑锁定键捕获
    if (this.lockCapture) {
      this.setMotionLockRun(ev.code);
      this.lockCapture = false;
      this.status = '已设置疾跑锁定键：' + this.keyName(ev.code);
      return;
    }
    if (this.panelTab === 1 && this.capturing) {
      const cur: EditControl | null = this.current();
      if (cur !== null) {
        cur.keyRaw = ev.code;
        this.capturing = false;
        this.status = '已绑定：' + this.keyName(ev.code);
        this.touch();
      }
      return;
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
    const c: EditControl = EditCodec.addControl(this.mapping, 1, 2880, 1620);
    c.keyRaw = ev.code;
    c.label = this.keyName(ev.code);
    this.selectedUid = c.uid;
    this.panelTab = 0;
    this.touch();
    this.status = '已添加「' + this.keyName(ev.code) + '」：拖到游戏按钮上，点它可改功能';
  }

  /** 按键背景图：与安卓 DragViewKey.java 的 getTheme().l 一一对应（single_key_mode_*） */
  private keyImage(type: number): Resource {
    switch (type) {
      case 7:
        return $r('app.media.single_key_mode_freq_click');
      case 8:
        return $r('app.media.single_key_mode_divide');
      case 10:
        return $r('app.media.single_key_mode_pop_win_down');
      case 13:
        return $r('app.media.single_key_mode_vision');
      case 17:
        return $r('app.media.single_key_mode_press_click');
      case 23:
        return $r('app.media.single_key_mode_record_macro');
      default:
        return $r('app.media.single_key_mode_normal');
    }
  }

  /** 演示：模拟按下一个键（等价于键盘事件），用于无键盘环境验证按键生成与外观 */
  private demoKeyPress(): void {
    const codes: Array<number> = [30, 31, 32, 33, 44, 45, 46];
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

  /** 构造一个居中的默认方向盘（5760×3240 设计坐标，r 以屏幕像素给一个可用的初值） */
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
    d.walkOn = 0;
    d.walkKey = 0;
    return d;
  }

  private addMotion(): void {
    const m: XyMotion = new XyMotion();
    m.motionId = this.mapping.motions.length + 1;
    m.centerX = 4320;
    m.centerY = 1620;
    // 默认半径 = 安卓新建摇杆视图 60dp（MotionBean r=半宽；换算到 1080 短边域 ≈ 82）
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
    this.status = `已添加摇杆 ${m.motionId}：拖到游戏里的摇杆位置，点它可改设置`;
  }

  private toggleMouse(): void {
    if (this.mapping.mouse !== null) {
      this.mapping.mouse = null;
      if (this.selectedUid === EditConst.UID_MOUSE) {
        this.selectedUid = '';
        this.panelTab = 0;
      }
      this.status = '已移除视角';
    } else {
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

  private toggleDirection(): void {
    if (this.mapping.direction !== null) {
      this.mapping.direction = null;
      this.status = '已关闭方向盘';
    } else {
      this.mapping.direction = this.buildDirection();
      this.status = '已添加方向盘（在画面中央，可拖动）';
    }
    this.touch();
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

  private screenMin(): number {
    try {
      const d = display.getDefaultDisplaySync();
      return Math.min(d.width, d.height);
    } catch (e) {
      return 1080;
    }
  }

  private canWrite(): boolean {
    if (!this.snap.connected || !this.snap.xyAvailable) {
      return false;
    }
    return EditCodec.validate(this.mapping).length === 0;
  }

  private doValidate(): void {
    const issues: Array<string> = EditCodec.validate(this.mapping);
    this.status = issues.length === 0 ? '检查通过，可以保存到键盘' : `发现 ${issues.length} 个问题：${issues[0]}`;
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
      this.mapping = EditCodec.fromPresetText(text, this.gameId, this.slot);
      this.loadedFrom = '预置:' + name;
      this.selectedUid = '';
      this.touch();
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
    if (!this.snap.connected || !this.snap.xyAvailable) {
      this.status = '未连接或设备不支持逍遥模式';
      return;
    }
    this.status = '正在读取' + (slot === XyConst.SLOT_A ? 'A' : 'M') + '空间…';
    try {
      const bytes: Uint8Array = await this.session.readDeviceMap(slot);
      if (bytes.length === 0) {
        this.status = (slot === XyConst.SLOT_A ? 'A' : 'M') + '空间是空的（键盘没有返回数据）';
        return;
      }
      // 完整性校验（包头魔数 02 01 / 结构 / 流长 / 记录数），共 41 字节包头
      if (bytes.length < XyConst.MIN_BLOB || bytes[0] !== 0x02 || bytes[1] !== 0x01 ||
        bytes[2] !== 0x02 || bytes[4] !== 0x02) {
        this.status = (slot === XyConst.SLOT_A ? 'A' : 'M') + '空间数据不完整（' + bytes.length + ' 字节），未载入';
        return;
      }
      const streamLen: number = (bytes[39] & 0xFF) | ((bytes[40] & 0xFF) << 8);
      const count: number = bytes[38];
      if (streamLen !== bytes.length - 41) {
        this.status = '包头声明长度 ' + streamLen + ' ≠ 实际 ' + (bytes.length - 41) + '，未载入';
        return;
      }
      if (count === 0 && streamLen !== 0) {
        this.status = '记录数为 0 但指令流非空，未载入';
        return;
      }
      // 备份到本机（十六进制，写前可回滚）
      let hex: string = '';
      for (let i = 0; i < bytes.length; i++) {
        const h: string = bytes[i].toString(16).toUpperCase();
        hex += (h.length < 2 ? '0' + h : h) + (i === bytes.length - 1 ? '' : ' ');
      }
      SettingsStore.setXyBackup(slot, hex);
      // 解码进编辑器。screenMin 用当前设备短边（与写入路径同一口径；
      // 用旧 mapping 的默认 1080 会让半径还原偏小 ≈15%，读→写往返持续漂移——复核抓到的真 bug）
      const cfg: XyConfig = XiaoyaoCodec.decode(bytes);
      this.mapping = EditCodec.fromXy(cfg, this.screenMin());
      this.mapping.slot = slot;
      this.slot = slot;
      this.selectedUid = '';
      this.panelTab = 0;
      this.touch();
      this.loadedFrom = slot === XyConst.SLOT_A ? 'A空间' : 'M空间';
      // A/M「配置名」等效（原版 DeviceInfoActivity.onReadDeviceInfoReady：
      // 设备只存 gameId，原版用本地游戏库反查名字，查不到显示 game_other「其他」）
      const gName: string = SettingsStore.getGameName(cfg.gameId);
      this.status = '已读取' + (slot === XyConst.SLOT_A ? 'A' : 'M') + '空间：' + cfg.keys.length + ' 个控件' +
        (cfg.direction !== null ? ' + 方向盘' : '') + '，游戏：' + (gName.length > 0 ? gName : '其他') +
        '，已备份到手机';
      AppLog.info('xy', `读取槽位 ${slot} 进编辑器成功 ${bytes.length} 字节`);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.status = '读取失败：' + err.code + ' ' + err.message;
      AppLog.warn('xy', `读取槽位 ${slot} 失败：${err.code} ${err.message}`);
    }
  }


  private doLoad(name: string): void {
    const m: EditMapping | null = EditStore.load(name);
    if (m === null) {
      this.toast('加载失败');
      return;
    }
    this.mapping = m;
    this.loadedFrom = name;
    this.selectedUid = '';
    this.touch();
    this.status = `已加载存档：${name}（${EditCodec.summary(m)}）`;
  }

  private confirmWrite(): void {
    // M 空间没有写入通道：设备只提供 0x2102（A），继续会覆盖 A 空间里的映射。
    // 不改 slot（菜单点「保存到M空间」被拒后保持原空间，复核指出残留问题）
    if (this.slot === 2) {
      this.status = '暂不支持保存到 M 空间：设备只有 A 空间的写入通道，保存会覆盖 A 空间的映射（M 空间仍可读取）。';
      return;
    }
    // 「保存到A空间」入口已把 slot 置 1；保险起见这里按 A 处理
    this.slot = 1;
    this.mapping.slot = 1;
    const issues: Array<string> = EditCodec.validate(this.mapping);
    if (issues.length > 0) {
      this.status = `无法写入：${issues[0]}`;
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '保存到键盘',
        message: `把「${this.mapping.title}」（${this.mapping.controls.length} 个按键）保存到 ${this.slot === 1 ? 'A' : 'M'} 空间，会覆盖键盘里原来的内容。继续吗？`,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doWrite();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '编辑器写入确认失败');
    }
  }

  private async doWrite(): Promise<void> {
    this.busy = true;
    this.status = '正在保存到键盘…';
    try {
      const cfg: XyConfig = EditCodec.toXy(this.mapping, this.screenMin());
      cfg.slot = this.slot;
      cfg.gameId = this.gameId;
      const blob: Uint8Array = XiaoyaoCodec.encode(cfg, this.screenMin());
      if (XiaoyaoCodec.lastEncodeTruncated) {
        this.status = '内容太长，已停止（避免写坏键盘）';
        this.busy = false;
        return;
      }
      if (blob.length > XyConst.MAX_BLOB) {
        this.status = `编码后 ${blob.length} 字节，超过 ${XyConst.MAX_BLOB} 上限`;
        this.busy = false;
        return;
      }
      // 先检查空间（避免白备份），再备份，最后写
      await this.session.refreshXiaoyaoStatus();
      const space: number = this.snap.xySpace;
      if (space >= 0 && space < blob.length) {
        this.status = `剩余空间不足：${space} < ${blob.length}`;
        this.busy = false;
        return;
      }
      const before: Uint8Array = await this.session.readDeviceMap(this.slot);
      let backupNote: string = '';
      if (before.length > 0) {
        SettingsStore.setXyBackup(this.slot, this.bytesToHex(before));
        AppLog.info('xy', `编辑器写入前已备份槽位 ${this.slot}（${before.length} 字节）`);
      } else {
        backupNote = '；注意：保存前没能读到键盘原有内容，建议先手动读取一次做备份';
        AppLog.warn('xy', '编辑器写入前回读为空，跳过备份');
      }
      const rc: number = await this.session.writeDeviceConfig(blob, cfg.support);
      if (rc !== 0) {
        this.status = `写入失败，返回码 ${rc}`;
        this.busy = false;
        return;
      }
      // 写后回读比对
      const after: Uint8Array = await this.session.readDeviceMap(this.slot);
      let diff: number = 0;
      if (after.length === 0) {
        this.status = '保存完成，但读回来是空的（可能没真的写进去）';
      } else {
        const n: number = Math.min(after.length, blob.length);
        for (let i = 0; i < n; i++) {
          if (after[i] !== blob[i]) {
            diff++;
          }
        }
        diff += Math.abs(after.length - blob.length);
        this.status = (diff === 0
          ? `写入成功并校验一致（${blob.length} 字节）✅`
          : `写入完成但回读不一致：差异 ${diff} 字节`) + backupNote;
        if (diff === 0) {
          // 与原版一致：写入成功后显示使用指南（DragViewContainer.java:624-640，
          // 由 key_show_save_guide 控制；勾「不再提醒」后不再显示）
          this.showSaveSuccessGuide();
        }
      }
      AppLog.info('xy', `编辑器写入槽位 ${this.slot}：rc=${rc}，${blob.length} 字节，diff=${diff}`);
    } catch (e) {
      this.status = `写入异常：${(e as BusinessError).code}`;
    }
    this.busy = false;
  }

  /**
   * 保存到外设成功后的使用指南（原版 DragViewContainer.java:624-640）：
   * 标题「保存到外设成功」、正文说明可脱离大厅使用，按钮「关闭 / 不再提醒」。
   * 「不再提醒」置 key_show_save_guide=false（原版是对话框 checkbox 的 onChecked 语义）。
   */
  private showSaveSuccessGuide(): void {
    if (!SettingsStore.getShowSaveGuide()) {
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '保存到外设成功',
        message: '映射配置已成功保存到外设中，下次使用外设玩该游戏时，可以脱离大厅使用' +
          '（打开外设电源，等待系统蓝牙自动连接，桌面启动游戏）。',
        primaryButton: {
          value: '关闭',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '不再提醒',
          action: (): void => {
            SettingsStore.setShowSaveGuide(false);
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '保存成功提示失败');
    }
  }

  private bytesToHex(bytes: Uint8Array): string {
    let s: string = '';
    for (let i = 0; i < bytes.length; i++) {
      const h: string = bytes[i].toString(16).toUpperCase();
      s += (h.length < 2 ? '0' + h : h) + (i === bytes.length - 1 ? '' : ' ');
    }
    return s;
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
    } catch (e) {
      AppLog.warn('ui', msg);
    }
  }
}


/**
 * 「设置游戏名称」弹窗：登记 gameId → 游戏名。
 * 对应安卓 A/M 配置名的来源（设备只存 gameId 第 5 字节，原版用本地游戏库反查，
 * 查不到显示 game_other「其他」，见 abt.java:180-198）。鸿蒙无游戏库，改为手动登记。
 */
@CustomDialog
struct GameNameDialog {
  controller?: CustomDialogController;
  gameId: number = 0;
  @Prop name: string = '';
  onSave: (gameId: number, name: string) => void = (id: number, n: string): void => {
  };

  build() {
    Column({ space: 14 }) {
      Text(`游戏名称（编号 ${this.gameId}）`)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      TextInput({ text: this.name, placeholder: '例如：和平精英' })
        .width('100%')
        .height(40)
        .fontSize(14)
        .onChange((v: string) => {
          this.name = v;
        })
      Text('留空并保存 = 清除名称（读取时显示「其他」）')
        .fontSize(10)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .backgroundColor($r('app.color.btn_secondary_bg'))
          .fontColor($r('app.color.text_primary'))
          .onClick(() => {
            this.controller?.close();
          })
        Button('保存')
          .layoutWeight(1)
          .height($r('app.float.touch_min'))
          .backgroundColor($r('app.color.brand'))
          .fontColor(Color.White)
          .onClick(() => {
            this.onSave(this.gameId, this.name.trim());
            this.controller?.close();
          })
      }
      .width('100%')
    }
    .width('86%')
    .padding(20)
    .borderRadius($r('app.float.radius_card'))
    .backgroundColor($r('app.color.bg_card'))
  }
}
