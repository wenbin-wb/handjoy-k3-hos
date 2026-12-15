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
import { HjSession, ConnSnapshot, HjListener } from '../ble/HjSession';
import { HjEventKind, HjInputEvent } from '../protocol/HjProtocol';
import { HjKeyCode } from '../protocol/HjKeyEvent';
import { XyConfig, XyMotion, XyDirection, XyMouse, XyPoint, XY_WIDTH_PRECISION, XY_HEIGHT_PRECISION } from '../protocol/XiaoyaoModel';
import { XiaoyaoCodec, XyOp, XyHeaderInfo } from '../protocol/XiaoyaoCodec';
import { XyPresetBridge } from '../protocol/XyPresetBridge';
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
import { RouteName , AppConst} from '../common/AppConst';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SegBtn, DirKeyCell } from '../view/EditorWidgets';
import { GameNameDialog, SaveGuideDialog } from '../view/Dialogs';
import { SaveDataPanel, LoadDataPanel } from '../view/EditorOverlays';
import { showToast } from '../view/Toast';
import {
  CfgItem,
  CfgKind,
  CFG_ITEM_TYPES,
  cfgDocByKindAndSel,
  cfgItemsByKind,
  cfgSelIndexByKind
} from '../editor/EditorConfigTable';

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
   * 不能固定 16:9：设计坐标只是「名义」比例，真机是 20:9 左右；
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
  /** 对齐截图透明度（0..1，默认 1=原图）与显隐开关（#16：工具栏快捷开关 + 滑杆） */
  @State bgOpacity: number = 1;
  @State bgVisible: boolean = true;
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
  /** 「设置游戏名称」弹窗（gameId → 名字）。
   *  #38：controller 构造期会捕获 gameId/name，必须在每次打开时按当前值重建。 */
  private gameNameDialog: CustomDialogController | undefined = undefined;

  private openGameNameDialog(): void {
    this.gameNameDraft = SettingsStore.getGameName(this.gameId);
    this.gameNameDialog = new CustomDialogController({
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
  /** 正在捕获的方向键槽位：0上 1左 2下 3右，-1 未捕获 */
  @State dirCaptureSlot: number = -1;
  /** 当前选中的摇杆下标 */
  @State motionSel: number = 0;
  /** 正在捕获摇杆的疾跑锁定键 */
  @State lockCapture: boolean = false;
  /** 摇杆「疾跑锁定开关」的界面状态（安卓打开时不写数据，只在关闭时清 lock_run） */
  @State lockUiOn: boolean = false;
  /** onShown 是否已执行过：首次显示的 CONFIG 由 aboutToAppear 下发，之后每次重新显示在 onShown 补发 */
  private shownOnce: boolean = false;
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

  private session: HjSession = HjSession.get();
  private listener: HjListener = new HjListener();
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
  private static readonly MACRO_KEY_LIMIT: number = 5;
  /**
   * 写入策略码（#5）：0=Utman 主策略、3=兼容 Utman；`acj.k()` 在这两个值下走 Utman 面板/写入路径。
   * 本端只实现 Utman（`acj` 系列面板 + `acv` 写入），故固定写 0；非 0 会让 `supportRepeatSupport` 直接 false。
   */
  private static readonly STRATEGY_UTMAN: number = 0;
  private static readonly STRATEGY_UTMAN_COMPAT: number = 3;
  /** 连续点击默认频率：DragViewConfigKeyRepeatUtman.java:27 `q = 5`、:135-137 `freq == 0 → setFreq(q)` */
  private static readonly REPEAT_FREQ_DEFAULT: number = 5;
  /** 截图比例告警阈值：截图横屏比例与当前屏幕横屏比例相差超过 5% 即提示（#16） */
  private static readonly BG_RATIO_TOLERANCE: number = 0.05;
  /** 方向切换请求序号（#14：防止异步 getLastWindow 的晚到回调覆盖「已退出页面」的竖屏恢复） */
  private orientationSeq: number = 0;

  async aboutToAppear(): Promise<void> {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    // 先取一次真实连接快照：新建映射的 deviceType 要用当前设备型号（#5/#9）
    this.snap = this.session.snapshot();
    this.mapping = EditCodec.blank();
    // #40：新建映射的画布半径口径必须与写入编码一致（原实现按默认短边，真机屏幕会差 ~15%）
    this.mapping.screenMin = this.screenMin();
    this.mapping.deviceType = this.snap.capability.type >= 0 ? this.snap.capability.type : EditConst.DEVICE_TYPE_DEFAULT;
    this.markClean();
    this.listener.onState = (s: ConnSnapshot): void => {
      this.snap = s;
    };
    this.listener.onEvent = (ev: HjInputEvent): void => {
      this.handleInput(ev);
    };
    this.session.addListener(this.listener);
    this.loadSavedList();
    this.loadPresetNames();
    this.consumePendingPreset();
    // #14（独立验收阻断项）：方向/配置模式/标记必须在**第一个 await 之前**完成。
    // 否则 loadBackground 期间用户返回或退后台时，aboutToDisappear 已发 HID/竖屏，
    // 晚到的异步续体又会把设备切回 CONFIG 并重新锁横屏（键鼠停在配置模式 = 死锁风险）。
    this.applyOrientation(true);
    // 进入编辑：把设备切到配置模式（connectType=1），按键数据才会上报给 App。
    // 依据 drag/DragViewActivity.java:167-169：onStart 里 f.a().a(f.a().f(), 1)
    // #14：同时置「需要配置模式」标记，退后台/回前台时由 HjSession.onAppForeground 按标记恢复 CONFIG
    this.session.setConfigModeRequired(true);
    await this.enterConfigMode();
    // 恢复上次用过的对齐截图（读沙箱文件，不依赖相册 URI 的临时权限）。
    // 这个 await 的续体只更新 bgPixelMap/bgPath，不再包含任何生命周期副作用。
    this.bgPath = SettingsStore.getEditorBgUri();
    await this.loadBackground(this.bgPath);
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
    // #20：隐藏/退出时落一份自动存档（对齐安卓 AutoSaved），异常退出也能恢复；
    // 只有确有内容且存在未保存修改时才写，避免每次返回都产生垃圾文件。
    if (this.isDirty() && (this.mapping.controls.length > 0 || this.mapping.direction !== null ||
      this.mapping.mouse !== null || this.mapping.motions.length > 0)) {
      if (EditStore.saveAuto(this.mapping)) {
        AppLog.info('ui', '编辑器已写入自动存档');
      }
    }
    // 成对退订，避免离开页面后仍收到回调
    this.session.removeListener(this.listener);
    // 离开编辑器恢复默认方向，避免其它页面被锁成横屏
    this.applyOrientation(false);
    // #14：清除配置模式标记并恢复 HID，避免玩家切回游戏时键鼠无响应
    this.session.setConfigModeRequired(false);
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
      const seq: number = ++this.orientationSeq;
      window.getLastWindow(ctx).then((win: window.Window) => {
        if (seq !== this.orientationSeq) {
          return; // 已有更新的方向请求（如页面已退出恢复竖屏），丢弃旧续体
        }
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
        if (seq === this.orientationSeq) {
          AppLog.warn('ui', `取窗口失败：code=${e.code} message=${e.message}`);
        }
      });
    } catch (e) {
      AppLog.warn('ui', '切换方向异常', e);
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
      AppLog.warn('ui', `加载对齐截图失败：code=${err.code} message=${err.message}`, e);
    } finally {
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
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
        const reason: string = this.checkBackgroundRatio(w, h);
        if (reason.length > 0) {
          this.confirmImportBackground(result.photoUris[0], dst, w, h, reason);
          return;
        }
      } else {
        AppLog.warn('ui', '未能读取截图尺寸，跳过比例校验并继续导入');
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

  /**
   * 校验截图比例（#16）：竖屏（w < h）或与当前屏幕横屏比例相差超过 5% 时返回提示原因；空串 = 可接受。
   * 只提示、不静默拉伸：由用户选择「仍然导入」或「取消」。
   */
  private checkBackgroundRatio(w: number, h: number): string {
    if (!Number.isFinite(w) || !Number.isFinite(h) || w <= 0 || h <= 0) {
      return '';
    }
    let screenW: number = 0;
    let screenH: number = 0;
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      screenW = d.width;
      screenH = d.height;
    } catch (e) {
      AppLog.warn('ui', '读取屏幕尺寸失败，跳过截图比例校验', e);
      return '';
    }
    const screenLong: number = Math.max(screenW, screenH);
    const screenShort: number = Math.min(screenW, screenH);
    if (screenLong <= 0 || screenShort <= 0) {
      return '';
    }
    if (w < h) {
      return `截图为竖屏（${w}×${h}），编辑器画布是横屏（屏幕 ${screenW}×${screenH}），导入后会按整屏拉伸并与游戏画面错位，建议在游戏横屏状态下重新截图`;
    }
    const shotRatio: number = w / h;
    const screenRatio: number = screenLong / screenShort;
    const diff: number = Math.abs(shotRatio - screenRatio) / screenRatio;
    if (diff > EditorPage.BG_RATIO_TOLERANCE) {
      return `截图比例 ${shotRatio.toFixed(2)}:1（${w}×${h}）与屏幕横屏比例 ${screenRatio.toFixed(2)}:1` +
        `（${screenW}×${screenH}）相差 ${(diff * 100).toFixed(0)}%`;
    }
    return '';
  }

  /** 截图比例异常时的确认弹窗（#16）：取消 = 不导入；仍然导入 = 拷贝进沙箱并加载 */
  private confirmImportBackground(uri: string, dst: string, w: number, h: number, reason: string): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '截图比例和屏幕不一致',
        message: `${reason}。仍然导入会按整屏拉伸显示，映射点可能与游戏内按钮错位；建议重新截一张横屏游戏截图。`,
        autoCancel: false,
        primaryButton: {
          value: '仍然导入',
          action: (): void => {
            this.copyAndLoadBackground(uri, dst, w, h);
          }
        },
        secondaryButton: {
          value: '取消',
          action: (): void => {
            this.status = `已取消导入截图（${w}×${h}，比例 ${EditorPage.ratioText(w, h)} 与屏幕不一致）`;
          }
        }
      });
    } catch (e) {
      this.status = '截图比例确认弹窗打开失败，已取消导入';
      AppLog.warn('ui', '截图比例确认弹窗打开失败', e);
    }
  }

  /** 把选中的截图拷贝进沙箱并加载为画布背景（Picker URI 只有临时权限，退出后台后失效） */
  private async copyAndLoadBackground(uri: string, dst: string, w: number, h: number): Promise<void> {
    let srcFile: fileIo.File | undefined = undefined;
    try {
      srcFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      fileIo.copyFileSync(srcFile.fd, dst);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.status = `导入截图失败：code=${err.code} message=${err.message}`;
      AppLog.warn('ui', `拷贝对齐截图失败：${err.code}`, e);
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
    this.bgPath = dst;
    SettingsStore.setEditorBgUri(dst);
    await this.loadBackground(dst);
    if (this.bgPixelMap !== undefined) {
      // 新截图默认全不透明并显示：避免沿用上次调低的透明度导致导入后看不见
      this.bgOpacity = 1;
      this.bgVisible = true;
      const shotRatio: string = EditorPage.ratioText(w, h);
      const screenRatio: string = this.screenRatioText();
      const sizePart: string = w > 0 && h > 0
        ? `${w}×${h}（${w < h ? '竖屏' : '横屏'}，比例 ${shotRatio}${screenRatio.length > 0 ? '；屏幕 ' + screenRatio : ''}）`
        : '（未读取到尺寸，未做比例校验）';
      this.status = `已导入截图 ${sizePart}：现在可以对着游戏画面拖动映射点了`;
    } else {
      this.status = '截图已保存，但读取失败（可能不是图片格式）';
    }
    AppLog.info('ui', `编辑器已导入对齐背景 ${w}×${h}`);
  }

  /** 宽高 → 长边/短边比例文字（如 2.23:1）；非法值返回 '-' */
  private static ratioText(w: number, h: number): string {
    if (!Number.isFinite(w) || !Number.isFinite(h) || w <= 0 || h <= 0) {
      return '-';
    }
    const long: number = Math.max(w, h);
    const short: number = Math.min(w, h);
    return `${(long / short).toFixed(2)}:1`;
  }

  /** 当前屏幕横屏比例文字（长边/短边）；读取失败返回空串 */
  private screenRatioText(): string {
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      return EditorPage.ratioText(Math.max(d.width, d.height), Math.min(d.width, d.height));
    } catch (e) {
      AppLog.warn('ui', '读取屏幕比例失败', e);
      return '';
    }
  }

  private clearBackground(): void {
    this.bgPath = '';
    this.bgPixelMap = undefined;
    this.bgOpacity = 1;
    this.bgVisible = true;
    SettingsStore.setEditorBgUri('');
    const p: string = this.bgFilePath();
    if (p.length > 0) {
      try {
        fileIo.unlinkSync(p);
      } catch (e) {
        AppLog.warn('ui', '删除旧截图失败（可能不存在）', e);
      }
    }
    this.status = '已清除对齐截图';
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
              .fontColor($r('app.color.editor_text_strong'))
            Text(this.status)
              .fontSize(10)
              .fontColor($r('app.color.editor_text_warning'))
              .constraintSize({ maxWidth: '50%' })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 6 })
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
    }
    // 与安卓一致：真全屏（原版 setContentView(DragViewContainer)，无标题栏），返回键放在顶部浮动条里
    .hideTitleBar(true)
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    // 每次显示都刷新：连接状态可能变了；预置页「载入到编辑器」的暂存也要在这里消费
    .onShown(() => {
      // 重新显示：恢复处理输入事件（覆盖期间暂停，见 pageCovered）
      this.pageCovered = false;
      this.snap = this.session.snapshot();
      this.loadSavedList();
      this.consumePendingPreset();
      // #14：从设备测试页返回时 InputPage.aboutToDisappear 已把设备置回 HID 并清标记；
      // 这里重新置标记，并在「非首次显示」时补发 CONFIG（首次显示的 CONFIG 由 aboutToAppear 下发）。
      this.session.setConfigModeRequired(true);
      if (this.shownOnce) {
        this.enterConfigMode();
      }
      this.shownOnce = true;
    })
    // 系统返回键：有未保存修改时二次确认「放弃修改？」。
    // 依据本机 SDK：NavDestination.onBackPressed(callback: () => boolean)，返回 true 拦截默认返回、false 走默认 pop。
    .onBackPressed(() => {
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
  // 「添加按键」菜单 = 手柄方向键 / 键鼠方向键；「更多」菜单 = 保存到外设（A 空间） / 恢复默认 / 保存到本地 / 查看包名比例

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
          .backgroundColor($r('app.color.editor_toolbar_chip_bg'))
          .borderRadius(8)
          .onAreaChange((_o: Area, n: Area) => {
            this.recordDelZone(n);
          })
      } else {
        Text(this.snap.capability.label.length > 0 ? this.snap.capability.label : 'K3')
          .fontSize(12)
          .fontColor(Color.White)
          .padding({ left: 8, right: 8, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.editor_toolbar_chip_bg'))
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
        .constraintSize({ minHeight: $r('app.float.touch_min') })
        .backgroundColor($r('app.color.editor_button_bg'))
        .borderRadius(8)
        .accessibilityText('添加按键，打开方向键菜单')
        .bindMenu([
          { value: '键鼠方向键', action: (): void => { this.addSpecialKey('kbm'); } },
          // #24：按机型分档（adapter.a.b()：1/3/6=键鼠，2/4/5/8=手柄，Xmax=8 菜单为空）
          { value: '手柄方向键', action: (): void => { this.addSpecialKey('gamepad'); } },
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
        .constraintSize({ minHeight: $r('app.float.touch_min') })
        .backgroundColor($r('app.color.editor_button_bg'))
        .borderRadius(8)
        .accessibilityText('切换数据：读取 A/M 空间、本地存档或预置')
        .onClick(() => {
          // 打开时按「当前数据来源」预选，避免像原版那样一进来没有任何焦点、
          // 用户不知道在改哪一份（原版是点列表项才产生焦点）；预选在 LoadDataPanel 内完成
          this.panelTab = 4;
          this.touch();
        })

      Text('按键宏')
        .fontSize(12)
        .fontColor(Color.White)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .constraintSize({ minHeight: $r('app.float.touch_min') })
        .backgroundColor($r('app.color.editor_button_bg'))
        .borderRadius(8)
        .accessibilityText('按键宏：本版不下发宏，仅保留已有宏映射')
        .onClick(() => {
          // #4：不再声称「编码器已就绪」；本仓无宏库/宏动作编辑，明确告知不下发宏
          this.status = '本版不下发按键宏：宏库与宏动作编辑尚未接入，无法录制/写入宏（已有宏映射仍可保存）';
          showToast(this.getUIContext(), '本版暂不支持按键宏：宏库/宏动作编辑未接入，无法录制或下发宏');
        })

      Text('更多')
        .fontSize(12)
        .fontColor(Color.White)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .constraintSize({ minHeight: $r('app.float.touch_min') })
        .backgroundColor($r('app.color.editor_button_bg'))
        .borderRadius(8)
        .accessibilityText('更多操作：保存到外设、恢复默认、保存到本地、设置游戏名称')
        // 「更多」菜单按 KeysMapToolBar.java:174-200 的顺序与文案：
        //   保存到外设（原版带子菜单 A/M：keys_map_toolbar_more_0_sub）→ 恢复默认 → 保存到本地 → 查看包名和分辨率
        // #15：设备只有 A 空间（0x2102）写入通道，M 空间仅支持读取；「保存到外设」收敛为 A 空间确认，
        // 不再提供「保存到 M 空间」假入口（确认弹窗里注明这一限制）。
        // 「导入游戏截图」「演示按键」是鸿蒙独有的补充项，放在安卓原有项之后
        .bindMenu([
          {
            value: '保存到外设',
            action: (): void => {
              this.confirmWrite();
            }
          },
          {
            value: '恢复默认',
            action: (): void => {
              this.confirmRestoreDefault();
            }
          },
          {
            value: '保存到本地',
            action: (): void => {
              // 原版打开另存为浮层（DragViewSaveContainer）：文件名 + 描述 + 已有数据列表 + 保存/返回。
              // 输入状态由 SaveDataPanel 自己初始化（描述初值取 mapping.desc）。
              this.panelTab = 5;
              this.touch();
            }
          },
          {
            value: '恢复自动存档',
            action: (): void => {
              this.restoreAutoSave();
            }
          },
          {
            value: '设置游戏名称',
            action: (): void => {
              this.openGameNameDialog();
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

      // #16：对齐截图快捷显隐 + 透明度滑杆（仅导入了截图时出现；新 UI 走 editor_* 令牌）
      if (this.bgPixelMap !== undefined) {
        Text(this.bgVisible ? '背景开' : '背景关')
          .fontSize(12)
          .fontColor($r('app.color.editor_text_primary'))
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .constraintSize({ minHeight: $r('app.float.touch_min') })
          .backgroundColor($r('app.color.editor_button_bg'))
          .borderRadius($r('app.float.radius_chip'))
          .accessibilityText(this.bgVisible ? '隐藏对齐截图背景' : '显示对齐截图背景')
          .onClick(() => {
            this.bgVisible = !this.bgVisible;
          })
        Slider({ value: this.bgOpacity, min: 0, max: 1, step: 0.05, style: SliderStyle.OutSet })
          .width(84)
          .selectedColor($r('app.color.editor_highlight'))
          .trackColor($r('app.color.editor_divider'))
          .blockColor($r('app.color.editor_text_primary'))
          .accessibilityText(`截图背景透明度 ${Math.round(this.bgOpacity * 100)}%`)
          .onChange((v: number) => {
            this.bgOpacity = v;
          })
      }

      Text('关闭')
        .fontSize(12)
        .fontColor(Color.White)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .constraintSize({ minHeight: $r('app.float.touch_min') })
        .backgroundColor($r('app.color.editor_close_bg'))
        .borderRadius(8)
        .accessibilityText('关闭编辑器，有未保存修改会先确认')
        .onClick(() => {
          // #15：有未保存修改时先确认「放弃修改？」
          this.requestClose();
        })
    }
    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
    .backgroundColor($r('app.color.editor_toolbar_bg'))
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
    // 一键两击的蓝色松开点 uid 形如 `e-<uid>`（没有数字下标），删除时不能 parseInt('e-...'-suffix)
    if (sp.blue) {
      c.type = XyOp.TYPE_NORMAL;
      c.endX = 0;
      c.endY = 0;
      this.touch();
      this.status = '已删除松开点，控件恢复为普通点击';
      return;
    }
    const j: number = parseInt(sp.uid.substring(sp.uid.lastIndexOf('-') + 1), 10);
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
      // #15：M 空间只读，仍可读取进编辑器；保存时固定写 A 空间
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
    const t: number = this.snap.capability.type >= 0 ? this.snap.capability.type : this.mapping.deviceType;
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

  /**
   * 设置面板容器：整屏两栏（原版 DragViewConfigContainer 为整屏 FrameLayout，300ms 淡入）；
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
          onClose: (): void => {
            this.panelTab = 0;
          },
          onSave: (name: string, desc: string): void => {
            this.doSaveDialog(name, desc);
          },
          onDelete: (name: string): void => {
            // #26：删除本地存档先二次确认，防误触直接落盘删除
            try {
              this.getUIContext().showAlertDialog({
                title: '删除本地存档？',
                message: `将删除「${name}」，删除后无法恢复。`,
                autoCancel: true,
                primaryButton: {
                  value: '删除',
                  fontColor: $r('app.color.danger'),
                  action: (): void => {
                    EditStore.remove(name);
                    this.loadSavedList();
                    this.status = '已删除存档：' + name;
                  }
                },
                secondaryButton: {
                  value: '取消',
                  action: (): void => {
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
        this.cfgPanel()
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

  /** 浮层「保存」（SaveDataPanel 回调）：名称留空用默认名；写入 title/desc 后存本地（原版 type=5 事件的落库语义） */
  private doSaveDialog(rawName: string, desc: string): void {
    const trimmed: string = rawName.trim();
    const name: string = trimmed.length > 0 ? trimmed : this.defaultSaveName();
    if (!EditStore.isValidName(name)) {
      this.status = '这个名字不能用，别包含 / \\ .. 等符号';
      return;
    }
    this.mapping.title = name;
    this.mapping.desc = desc;
    const ok: boolean = EditStore.save(name, this.mapping);
    if (ok) {
      this.loadSavedList();
      this.panelTab = 0;
      // 保存到本地成功 = 当前内容已落盘，刷新未保存基线（#15）；「当前」来源随之变为该存档（独立验收低-6）
      this.loadedFrom = name;
      this.markClean();
      EditStore.clearAuto();
      this.status = '已保存到本地：' + name + (desc.length > 0 ? '（' + desc + '）' : '');
    } else {
      this.status = '保存失败';
    }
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
      } else if (this.bgPixelMap === undefined) {
        Text('请在键盘上按一个键，画面上会出现对应的按键\n把它拖到游戏里的按钮位置，再点它可以改功能')
          .fontSize(12)
          .fontColor($r('app.color.editor_text_tertiary'))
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
            .width('100%')
            .height('100%')
            .fill($r('app.color.editor_fill_scrim'))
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
        .accessibilityText('方向盘控件：点击编辑，拖动移动，双指缩放半径')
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
                // 缩放改半径（安卓视图尺寸=r*2，捏合缩放即调 r）；UI 改动半径后必须清 hasRDevice/rDevice，
                // 否则编码仍用回读的旧 rDevice（#3，EditModel 约定由 EditorPage 负责）
                this.mapping.direction.r = this.clamp(this.pinchBaseR * event.scale, 40, 600);
                this.mapping.direction.hasRDevice = false;
                this.mapping.direction.rDevice = 0;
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
            .width('100%')
            .height('100%')
            .fill($r('app.color.editor_fill_scrim'))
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
        .accessibilityText('摇杆控件：点击编辑，拖动移动，双指缩放半径')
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
                // 多摇杆时必须用回调自身的 idx，不能读 this.motionSel（可能是上一次选中的另一个摇杆）
                if (idx >= 0 && idx < ms.length) {
                  this.motionSel = idx;
                  this.pinchBaseR = ms[idx].r;
                }
              })
              .onActionUpdate((event: GestureEvent) => {
                const ms: Array<XyMotion> = this.mapping.motions;
                if (idx < 0 || idx >= ms.length) {
                  return;
                }
                ms[idx].r = this.clamp(this.pinchBaseR * event.scale, 40, 600);
                // 同方向盘：UI 改动半径后清回显，避免编码仍写旧 rDevice（#3）
                ms[idx].hasRDevice = false;
                ms[idx].rDevice = 0;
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
              .fill($r('app.color.editor_point_fill'))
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
        .accessibilityText(sp.blue ? '松开点：拖动移动，拖到删除图标删除' : '分身触点：拖动移动，拖到删除图标删除')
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
            .fill($r('app.color.editor_fill_scrim'))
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
        .accessibilityText('视角控件：点击编辑，拖动移动')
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
        .accessibilityText('按键 ' + this.keyName(ctrl.keyRaw) + '，点击编辑，拖动移动')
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
      // #39：记录画布全局原点，删除区（工具栏全局坐标）与控件（画布局部坐标）统一换算
      this.recordCanvasOrigin(newArea);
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
        .backgroundColor($r('app.color.editor_header_bg'))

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
                  .fontColor($r('app.color.editor_highlight'))
              }
              .width('100%')
              .height(40)
              .padding({ left: 12, right: 12 })
              .margin({ bottom: 5 })
              // 当前功能项高亮（原版 drag_config_item_view.xml 的 state_drawable：drag_config_item_foc）
              .backgroundColor(this.cfgItems()[this.cfgSel()].key === it.key ? $r('app.color.editor_item_selected_bg') : $r('app.color.editor_item_bg'))
              .borderRadius(8)
              .accessibilityText('功能项 ' + it.label + '，当前 ' + it.value)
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
          .fontColor($r('app.color.editor_text_soft'))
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
                .fontColor($r('app.color.editor_highlight'))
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
            Divider().color($r('app.color.editor_divider_soft')).strokeWidth(1)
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
                .fontColor($r('app.color.editor_highlight'))
                .width('100%')
              // drag_config_dor_run_fast_tips「请点击按钮并按设备按键进行设置，当前：」
              Row({ space: 8 }) {
                Text(this.lockCapture ? '请按设备按键…' : '请点击按钮并按设备按键进行设置，当前：' +
                  this.keyName(this.selLockRun()))
                  .fontSize(11)
                  .fontColor($r('app.color.editor_text_soft'))
                  .layoutWeight(1)
                Button('设置')
                  .height(30)
                  .fontSize(11)
                  .backgroundColor($r('app.color.editor_accent'))
                  .fontColor(Color.White)
                  .accessibilityText('设置疾跑锁定键')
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
              Text('慢').fontSize(11).fontColor($r('app.color.editor_text_soft'))
              Slider({ value: this.cfgMoveSpeed(), min: 1, max: 255, step: 1, style: SliderStyle.OutSet })
                .layoutWeight(1)
                .onChange((v: number) => {
                  if (this.mapping.mouse !== null) {
                    this.mapping.mouse.moveSpeed = v;
                    this.touch();
                  }
                })
              Text('快').fontSize(11).fontColor($r('app.color.editor_text_soft'))
            }
            .width('100%')
            Text(`${this.cfgMoveSpeed()}`).fontSize(11).fontColor($r('app.color.editor_highlight')).width('100%')
            // drag_config_container_icon_speed_desc（:110 设为可见）
            Text('速度建议设置成【32】，如果鼠标速度过慢，建议调整鼠标自身DPI。32为鼠标原始速度，平滑度最好。超过32会在原始速度上增加倍速，影响平滑度。')
              .fontSize(10)
              .fontColor($r('app.color.editor_text_soft'))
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
                .fontColor($r('app.color.editor_text_soft'))
                .width('100%')
            }
            // ---- 连续点击（DragViewConfigKeyRepeatUtman + repeat_view_utman.xml）----
            else if (this.currentType() === 7) {
              Text('速度设置：').fontSize(12).fontColor(Color.White).width('100%')
              // drag_config_container_center_below_seekbar：范围 1..10，默认 5
              Row({ space: 8 }) {
                Text('慢').fontSize(11).fontColor($r('app.color.editor_text_soft'))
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
                Text('快').fontSize(11).fontColor($r('app.color.editor_text_soft'))
              }
              .width('100%')
              // 开关键（全局）：key_global_on_off + 设置按键 / 清除按键
              Row({ space: 8 }) {
                Text('开关键（全局）').fontSize(12).fontColor(Color.White)
                Blank()
                Text(this.repeatCapture ? '点击键鼠/手柄输入按键' : this.cfgRepeatSwitchText())
                  .fontSize(12)
                  .fontColor($r('app.color.editor_highlight'))
                Button('设置按键')
                  .height(30)
                  .fontSize(11)
                  .backgroundColor($r('app.color.editor_accent'))
                  .fontColor(Color.White)
                  .accessibilityText('设置连续点击开关键')
                  .onClick(() => {
                    // 原版 key_repeat_tips_input：「点击键鼠/手柄输入按键」，进入等待按键
                    this.repeatCapture = !this.repeatCapture;
                    this.status = this.repeatCapture ? '点击键鼠/手柄输入按键' : '';
                  })
                // 原版按钮运行时文案被改成「恢复默认」（RepeatUtman.java:78 setText keys_map_btn_reset）
                Button('恢复默认')
                  .height(30)
                  .fontSize(11)
                  .backgroundColor($r('app.color.editor_divider'))
                  .fontColor(Color.White)
                  .accessibilityText('恢复连续点击开关键默认')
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
                .fontColor($r('app.color.editor_text_soft'))
                .width('100%')
            }
            // 按键宏（type23，来自回读/预置）：本仓无宏库，没有可编辑的宏动作；
            // 回读得到的宏索引可原样写回；预置/无宏数据时不写宏引用记录（独立验收低-7 文案修正）
            else if (this.currentType() === XyOp.TYPE_MACRO_UTMAN) {
              Text('本版不编辑宏动作；回读得到的宏索引会原样写回（无宏库数据时不写宏引用记录，记录数仍按原版 +1）。')
                .fontSize(10)
                .fontColor($r('app.color.editor_text_soft'))
                .width('100%')
            }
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
            .backgroundColor($r('app.color.editor_accent'))
            .fontColor(Color.White)
            .accessibilityText('保存面板设置并返回画布')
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
      .backgroundColor($r('app.color.editor_header_bg'))
      .margin({ left: 4 })
      .padding(5)
    }
    .width('100%')
    .height('100%')
    // 根背景 = 原版 black_test（纯黑不透明）：面板打开整屏盖住游戏截图与工具栏，杜绝文字透底重叠
    .backgroundColor($r('app.color.editor_bg'))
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
          .fill($r('app.color.editor_fill_scrim'))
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
    // 独立验收中-3：关闭面板时清掉所有「等待按键捕获」状态；否则下一次按键会在面板外
    // 写入 repeatSwitch/lockRun/方向键，或下次打开面板时被残留捕获吞掉。
    this.capturing = false;
    this.repeatCapture = false;
    this.lockCapture = false;
    this.lockUiOn = false;
    this.dirCaptureSlot = -1;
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
   * 当前设置项类别（决定左栏功能项列表与说明文档）：方向盘 / 摇杆 / 视角 / 普通按键。
   * 原版 DragViewConfigContainer.java:379-544 按 instanceof 分支：Key / Motion / Mouse / Dor。
   */
  private cfgKind(): number {
    if (this.isDirectionSelected()) {
      return CfgKind.DIRECTION;
    }
    if (this.isMotionSelected()) {
      return CfgKind.MOTION;
    }
    if (this.isMouseSelected()) {
      return CfgKind.MOUSE;
    }
    return CfgKind.KEY;
  }

  /** 左栏「功能项」列表（纯表在 editor/EditorConfigTable.ets） */
  private cfgItems(): Array<CfgItem> {
    const tick: number = this.renderTick; // 建立 @State 依赖：切换功能后面板整体重算
    return tick >= 0 ? cfgItemsByKind(this.cfgKind()) : cfgItemsByKind(CfgKind.KEY);
  }

  /** 选中项的索引（按当前 KeyBean.type 映射到功能项，映射关系取 acj.c(int)） */
  private cfgSelIndex(): number {
    return cfgSelIndexByKind(this.cfgKind(), this.currentType());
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

  /** 说明文字（原版 drag_config_stv_doc；纯文案表在 editor/EditorConfigTable.ets） */
  private cfgDoc(): string {
    const tick: number = this.renderTick; // 建立 @State 依赖
    return tick >= 0 ? cfgDocByKindAndSel(this.cfgKind(), this.cfgSel()) : '';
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
    //   27 按键宏   → 23     （DragViewConfigKeyRecordMacroUtman2 setType(23)；本版被门禁拦截，不置 23）
    // acd.java 的主循环直接用 next.getType() 判断（case 1/10/17/20/…），没有归一化步骤，
    // 所以写进设备的必须是右列那套值。
    // #4 按键宏前置门禁（对齐 DragViewConfigContainer.java:185-201）：必须放在改 type 之前，
    // 只提示并 return，绝不把 c.type 置为 23（否则本仓无宏库会导致整份映射无法编码/保存）。
    if (key === '27') {
      this.blockMacroItem(c);
      return;
    }
    const types: Array<number> = CFG_ITEM_TYPES;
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
      if (c.type === XyOp.TYPE_MUTIPOINT && c.points.length < 2) {
        this.initDividePoints(c, 2);
      }
      // #12：切到连续点击（type7）时若 freq 未设（<=0）置默认 5
      // （DragViewConfigKeyRepeatUtman.java:27 q=5、:135-137 `freq == 0 → setFreq(q)`）
      if (c.type === XyOp.TYPE_AUTO_CLICK && c.freq <= 0) {
        c.freq = EditorPage.REPEAT_FREQ_DEFAULT;
      }
      // #12：切到一键两击（type10）时松开点每次重置为按下点（DoubleClickUtman.java:189-191
      // setEndX(getX())/setEndY(getY())；去掉此前错误的 +400 设计像素偏移）
      if (c.type === XyOp.TYPE_DOUBLE_POINT) {
        c.endX = c.x;
        c.endY = c.y;
      }
      this.touch();
      if (c.type === XyOp.TYPE_MUTIPOINT) {
        this.status = '已切换为：' + items[idx].label + '（' + c.points.length +
          ' 个分身重叠在主键位置，拖动其中一个可分开）';
      } else {
        this.status = '已切换为：' + items[idx].label;
      }
    }
  }

  /**
   * 按键宏功能项拦截（#4）：按原版 DragViewConfigContainer.java:185-201 的顺序检查：
   *   1) 固件 < 8.2.846 且 acj.k()（Utman 策略 0/3）→ macro_no_support_tips；
   *   2) 已有 type23 控件 ≥ 5 且当前不是 type23 → macro_key_reach_limit；
   *   3) 本仓无宏库/宏动作编辑数据 → 明确提示本版不下发宏。
   * 所有分支都只提示、不改 c.type；已有 type23（回读/预置）保持原样可保存。
   */
  private blockMacroItem(c: EditControl): void {
    const utman: boolean = this.mapping.strategyCode === EditorPage.STRATEGY_UTMAN ||
      this.mapping.strategyCode === EditorPage.STRATEGY_UTMAN_COMPAT;
    if (utman && this.isFirmwareBelowMacroMin()) {
      this.macroBlocked('该功能需要升级固件到 8.2.846 或以上的版本，请先升级固件。');
      return;
    }
    if (c.type !== XyOp.TYPE_MACRO_UTMAN && this.countMacroControls() >= EditorPage.MACRO_KEY_LIMIT) {
      this.macroBlocked('当前宏按键数量已达上限（最多 5 个），无法设置更多宏按键，请删除一些宏按键再设置');
      return;
    }
    if (c.type === XyOp.TYPE_MACRO_UTMAN) {
      this.macroBlocked('该按键已是按键宏（来自回读/预置）：本版不编辑宏动作，宏索引原样保留，可继续保存');
      return;
    }
    this.macroBlocked('本版不下发按键宏：宏库与宏动作编辑尚未接入，无法新增宏按键（已有宏映射仍可保存）');
  }

  /**
   * 固件是否低于 8.2.846（DeviceVersionBean.compareTo：major → minor → git 依次比较）。
   * 版本号不完整（任一 <0，如未连接/未读到固件）时不算「低于下限」，避免误报不支持。
   */
  private isFirmwareBelowMacroMin(): boolean {
    const major: number = this.snap.firmwareMajor;
    const minor: number = this.snap.firmwareMinor;
    const git: number = this.snap.firmwareGit;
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

  private currentKeyRaw(): number {
    const c: EditControl | null = this.current();
    return c === null ? 0 : c.keyRaw;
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

  /** 真正载入暂存预置（#9：传当前设备类型与屏幕比例选行；#15：成功后刷新 dirty 基线；失败不替换当前内容） */
  private applyPendingPreset(pending: string): void {
    const loaded: EditMapping = EditCodec.fromPresetText(pending, this.gameId, XyConst.SLOT_A,
      this.currentDeviceType(), this.currentRatio());
    if (EditCodec.lastPresetError.length > 0) {
      this.status = '预置载入失败：' + EditCodec.lastPresetError;
      return;
    }
    this.mapping = loaded;
    // #40：暂存预置同样统一 screenMin 口径
    this.mapping.screenMin = this.screenMin();
    this.selectedUid = '';
    // 来源是预置页的暂存文本（列表里没有对应文件名），不保留旧来源标记（独立验收低-6）
    this.loadedFrom = '';
    this.markClean();
    this.touch();
    this.status = '已载入预置：' + EditCodec.summary(this.mapping);
  }

  private handleInput(ev: HjInputEvent): void {
    // 被其它页面覆盖（如「去设备测试」）期间不处理输入：EditorPage 还在栈里、监听器仍在，不能误改映射。
    // #15：写入/读取键盘期间同样忽略输入，避免「写入期间的新编辑被写完后的基线刷新误标为已保存」。
    if (this.pageCovered || this.busy) {
      return;
    }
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
      // #14：只在无浮层（panelTab===0）时自动新建摇杆；切换数据/保存浮层打开时不误添控件。
      // 130 帧左右摇杆各发一路（motionId 1=左 2=右）；V2/HY 摇杆帧恒为左摇杆（motionId=1）。
      // 新建摇杆的 motionId 取事件值，保证「按右摇杆生成的是右摇杆」。
      if (this.panelTab === 0 && (ev.x !== 0 || ev.y !== 0) && this.mapping.motions.length === 0) {
        this.addMotion(ev.motionId);
      }
      return;
    }
    if (ev.kind === HjEventKind.MOUSE_MOVE) {
      if (this.panelTab === 0 && (ev.x !== 0 || ev.y !== 0) && this.mapping.mouse === null) {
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
    if (this.repeatCapture && this.panelTab === 1) {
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
    // 捕获分支统一只认「按下帧」（ev.action === 1），防止松手抬起帧误绑定（#14）
    if (this.panelTab === 1 && this.capturing && this.dirCaptureSlot >= 0 && ev.action === 1) {
      this.applyDirKey(ev.code);
      return;
    }
    // 摇杆的疾跑锁定键捕获（同样只认按下帧，且仅设置面板打开时生效）
    if (this.lockCapture && this.panelTab === 1 && ev.action === 1) {
      this.setMotionLockRun(ev.code);
      this.lockCapture = false;
      this.status = '已设置疾跑锁定键：' + this.keyName(ev.code);
      return;
    }
    if (this.panelTab === 1 && this.capturing && ev.action === 1) {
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
    // #8：静步开关默认开（DirectionBean.java:150-154 无参构造器 walk_on = 1；与 XyDirection 默认值一致）
    d.walkOn = EditConst.WALK_ON;
    d.walkKey = 0;
    return d;
  }

  /**
   * 新建摇杆。
   * @param motionId 事件携带的摇杆编号（1=左 2=右）；<=0 时（「添加摇杆」备用入口）按已有数量顺延
   */
  private addMotion(motionId: number = 0): void {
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
      const loaded: EditMapping = EditCodec.fromPresetText(text, this.gameId, XyConst.SLOT_A,
        this.currentDeviceType(), this.currentRatio());
      if (EditCodec.lastPresetError.length > 0) {
        this.status = `导入预置失败：${EditCodec.lastPresetError}`;
        return;
      }
      this.mapping = loaded;
      // #40：预置里 screenMin 为默认短边，导入后统一到当前屏幕短边，避免画布/写入半径偏差
      this.mapping.screenMin = this.screenMin();
      this.loadedFrom = '预置:' + name;
      this.selectedUid = '';
      // 载入替换后刷新未保存基线（#15）
      this.markClean();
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
    if (this.busy) {
      this.status = '正在与键盘通信，请稍候';
      return;
    }
    // #15（独立验收严重项）：读取期间置 busy（UI 遮罩 + handleInput/返回门禁），
    // 并在 finally 复位；否则读取窗口内的编辑会在读取完成时被整份替换而丢失。
    this.busy = true;
    this.status = '正在读取' + (slot === XyConst.SLOT_A ? 'A' : 'M') + '空间…';
    try {
      const bytes: Uint8Array = await this.session.readDeviceMap(slot);
      if (bytes.length === 0) {
        const err: number = this.session.getLastMapReadError();
        if (err !== 0) {
          this.status = (slot === XyConst.SLOT_A ? 'A' : 'M') + `空间读取失败（错误码 ${err}）：` +
            '不是“空间是空的”，请靠近键盘后重试';
        } else {
          this.status = (slot === XyConst.SLOT_A ? 'A' : 'M') + '空间为空（读取成功但设备没有映射数据）';
        }
        return;
      }
      // 完整性校验：协议布局由 XiaoyaoCodec.decodeHeader() 解析，页面不再直接访问包头偏移（#32）
      const hdr: XyHeaderInfo = XiaoyaoCodec.decodeHeader(bytes);
      if (bytes.length < XyConst.MIN_BLOB || !hdr.ok) {
        this.status = (slot === XyConst.SLOT_A ? 'A' : 'M') + '空间数据不完整（' + bytes.length + ' 字节），未载入';
        return;
      }
      const streamLen: number = hdr.streamLength;
      const count: number = hdr.recordCount;
      if (streamLen !== bytes.length - XiaoyaoCodec.FIXED_LEN) {
        this.status = '包头声明长度 ' + streamLen + ' ≠ 实际 ' + (bytes.length - XiaoyaoCodec.FIXED_LEN) + '，未载入';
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
      // 用旧 mapping 的默认短边会让半径还原偏小 ≈15%，读→写往返持续漂移——复核抓到的真 bug）
      const cfg: XyConfig = XiaoyaoCodec.decode(bytes);
      this.mapping = EditCodec.fromXy(cfg, this.screenMin());
      // #15：编辑器产物固定写 A 空间（设备仅 0x2102 可写）；M 空间来源只记在 loadedFrom，
      // 任何路径都不把 slot 写成 2（读 M 后保存会写入 A 并覆盖 A，confirmWrite 已注明）。
      this.mapping.slot = XyConst.SLOT_A;
      this.selectedUid = '';
      this.panelTab = 0;
      // 读取替换后刷新未保存基线（#15）
      this.markClean();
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
      AppLog.warn('xy', `读取槽位 ${slot} 失败：${err.code} ${err.message}`, e);
    } finally {
      this.busy = false;
    }
  }


  private doLoad(name: string): void {
    const m: EditMapping | null = EditStore.load(name);
    if (m === null) {
      showToast(this.getUIContext(), '加载失败');
      return;
    }
    this.mapping = m;
    // 旧存档可能带 slot=2；编辑器只写 A，载入后统一归一为 A（#15，保证任何路径不会把 slot 写成 2）
    this.mapping.slot = XyConst.SLOT_A;
    // #40：本地存档可能来自别的屏幕短边，载入后统一到当前屏幕
    this.mapping.screenMin = this.screenMin();
    this.loadedFrom = name;
    this.selectedUid = '';
    // 载入替换后刷新未保存基线（#15）
    this.markClean();
    this.touch();
    this.status = `已加载存档：${name}（${EditCodec.summary(m)}）`;
  }

  /**
   * 「保存到外设」确认（#15）：设备只有 A 空间（0x2102）写入通道，M 空间仅支持读取，
   * 因此删除「保存到 M 空间」入口并收敛为 A 空间确认；任何路径都不会设置 slot=2。
   */
  /** 写入前置条件（Issue #26）：未连接/逍遥通道未就绪时先给出具体原因，而不是等设备返回 -2 */
  private writeBlockedReason(): string {
    if (!this.snap.connected) {
      return '未连接键盘，请先回首页连接';
    }
    if (!this.snap.xyAvailable) {
      return '该设备未就绪或未探测到逍遥模式通道，无法写入 A 空间';
    }
    return '';
  }

  private confirmWrite(): void {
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
    const issues: Array<string> = EditCodec.validate(this.syncDeviceProfile());
    if (issues.length > 0) {
      this.status = `无法写入：${issues[0]}`;
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '保存到键盘（A 空间）',
        message: `把「${this.mapping.title}」（${this.mapping.controls.length} 个按键）保存到键盘的 A 空间，` +
          `会覆盖 A 空间里原来的内容。设备仅支持写入 A 空间，M 空间仅支持读取。继续吗？`,
        primaryButton: {
          value: '写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doWrite(false);
          }
        },
        secondaryButton: {
          value: '取消',
          action: (): void => {
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '编辑器写入确认失败', e);
    }
  }

  private async doWrite(closeAfter: boolean = false): Promise<void> {
    if (this.busy) {
      return;
    }
    // #15（独立验收严重项）：记录「本次要写入的内容」指纹；写入期间即使发生编辑，
    // 成功后也只把这一份指纹记为干净基线，不会把未写入的新编辑误标为已保存。
    const writeFp: string = this.mappingFingerprint();
    this.busy = true;
    this.status = '正在保存到键盘…';
    try {
      // #5：写入前把当前连接设备的真实画像（deviceType/firmware/strategyCode）写到 clone 上再编码，
      // 不改 this.mapping（不污染 #15 未保存指纹；写失败也不会留下脏画像）。
      const profiled: EditMapping = this.syncDeviceProfile();
      // 确认弹窗打开期间设备画像可能变化：编码前用同一份画像副本再校验一次（独立验收低-5）。
      const issues: Array<string> = EditCodec.validate(profiled);
      if (issues.length > 0) {
        this.status = `无法写入：${issues[0]}`;
        this.busy = false;
        return;
      }
      // 固件未知/不完整（任一字段 <0）：保留 mapping 默认画像（8.5.884），在状态/日志注明「按最新固件拼包」
      const fwUnknown: boolean = this.snap.firmwareMajor < 0 || this.snap.firmwareMinor < 0 ||
        this.snap.firmwareGit < 0;
      if (fwUnknown) {
        AppLog.warn('xy', `未读到完整设备固件版本，按最新固件拼包（${profiled.firmwareMajor}.` +
          `${profiled.firmwareMinor}.${profiled.firmwareGit}）`);
      }
      AppLog.info('xy', `写入画像：deviceType=${profiled.deviceType} firmware=${profiled.firmwareMajor}.` +
        `${profiled.firmwareMinor}.${profiled.firmwareGit} strategyCode=${profiled.strategyCode}`);
      const cfg: XyConfig = EditCodec.toXy(profiled, this.screenMin());
      // #15：写包槽位恒为 A（acv.java:114 恒传 1；设备只有 0x2102 可写），任何路径不会把 slot 写成 2
      cfg.slot = XyConst.SLOT_A;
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
      // 不再用「剩余空间 < 包长」提前拦截：Java 写入路径（adl.a(abw,...)）没有该检查，
      // 空间不足由设备在写入时返回错误（adl 的 -1）；真机复测 free=108 < 225 时重写同尺寸映射仍成功，
      // 说明该值不含当前映射可回收空间，提前拦截会误堵死保存（Issue #15/#21 真机验证发现）。
      const space: number = this.snap.xySpace;
      if (space >= 0 && space < blob.length) {
        AppLog.warn('xy', `剩余空间 ${space} < ${blob.length}，仍按原版直接写入，由设备判定是否足够`);
      }
      // 备份目标恒为 A 空间（向 0x2102 写入前回读 A）
      const before: Uint8Array = await this.session.readDeviceMap(XyConst.SLOT_A);
      let backupNote: string = '';
      if (before.length > 0) {
        SettingsStore.setXyBackup(XyConst.SLOT_A, this.bytesToHex(before));
        AppLog.info('xy', `编辑器写入前已备份 A 空间（${before.length} 字节）`);
      } else {
        const readErr: number = this.session.getLastMapReadError();
        if (readErr !== 0) {
          // #21：读失败 != 空间为空。无备份不允许静默覆盖；直接拦下并让用户重试读取。
          this.status = `写前回读失败（错误码 ${readErr}），无法备份，已取消写入；请靠近键盘后重试`;
          AppLog.warn('xy', `编辑器写前回读失败（${readErr}），取消写入`);
          this.busy = false;
          return;
        }
        backupNote = '；写前 A 空间为空（读取成功，按首次写入处理）';
        AppLog.info('xy', '编辑器写入前 A 空间为空（读取成功）');
      }
      const rc: number = await this.session.writeDeviceConfig(blob, cfg.support);
      const rcText: string = XyConst.describeError(rc);
      if (rc !== 0) {
        // 失败提示用 XyConst.describeError(rc)（#10/#15），保留返回码方便排障
        this.status = `写入失败（返回码 ${rc}）：${rcText}`;
        this.busy = false;
        return;
      }
      // 写后回读比对（A 空间）
      const after: Uint8Array = await this.session.readDeviceMap(XyConst.SLOT_A);
      let diff: number = 0;
      const fwNote: string = fwUnknown ? '；固件版本未知，按最新固件拼包' : '';
      if (after.length === 0) {
        this.status = `写入${rcText}，但读回来是空的（可能没真的写进去）` + backupNote + fwNote;
      } else {
        const n: number = Math.min(after.length, blob.length);
        for (let i = 0; i < n; i++) {
          // 包头偏移 3 是调用方传值（acv 写 1），设备回读恒为 0（真机验证；docs/11 §3），不属于内容差异。
          if (i === XiaoyaoCodec.HEADER_CALLER_OFFSET) {
            continue;
          }
          if (after[i] !== blob[i]) {
            diff++;
          }
        }
        diff += Math.abs(after.length - blob.length);
        this.status = (diff === 0
          ? `写入${rcText}并校验一致（${blob.length} 字节）✅`
          : `写入完成但回读不一致：差异 ${diff} 字节（返回码 ${rc}：${rcText}）`) + backupNote + fwNote;
        if (diff === 0) {
          // 写入校验一致：用**写入前捕获的指纹**刷新干净基线（#15），而非当前 mapping；
          // 若写入期间仍有编辑，当前 mapping 与 writeFp 不同，仍保持 dirty。
          this.cleanFingerprint = writeFp;
          // A 空间内容已与当前（写入时）内容一致，切换数据列表里的「当前」来源随之更新
          this.loadedFrom = 'A空间';
          EditStore.clearAuto();
          if (closeAfter) {
            // #20：保存并关闭——写入成功才 pop；失败路径已经留在页内并显示原因
            this.status = '已保存到键盘，正在关闭…';
            this.busy = false;
            this.doPop();
            return;
          }
          // 与原版一致：写入成功后显示使用指南（DragViewContainer.java:624-640，
          // 由 key_show_save_guide 控制；勾「不再提醒」后不再显示）
          this.showSaveSuccessGuide();
        }
      }
      AppLog.info('xy', `编辑器写入 A 空间：rc=${rc}（${rcText}），${blob.length} 字节，diff=${diff}`);
    } catch (e) {
      if (XiaoyaoCodec.lastEncodeTruncated) {
        // 编码溢出：XiaoyaoCodec.encode 现在与 Java 一致地抛错并置 lastEncodeTruncated
        this.status = '内容太长，已停止（避免写坏键盘）';
      } else {
        const err: BusinessError = e as BusinessError;
        this.status = `写入异常：code=${err.code} ${err.message}`;
        AppLog.warn('xy', `编辑器写入异常：code=${err.code} message=${err.message}`, e);
      }
    }
    this.busy = false;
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
  }

  /** 是否有未保存修改（只比较映射内容；选中控件、开关面板不改变映射，不误报） */
  private isDirty(): boolean {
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
    try {
      this.getUIContext().showAlertDialog({
        title: '未保存的修改',
        message: '可以把当前映射写入键盘 A 空间后再关闭；写入失败会留在本页。也可以直接放弃修改。',
        autoCancel: true,
        primaryButton: {
          value: '保存并关闭',
          action: (): void => {
            this.doWrite(true);
          }
        },
        secondaryButton: {
          value: '放弃修改',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doPop();
          }
        }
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
          value: '恢复默认',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.restoreDefaultMap();
          }
        },
        secondaryButton: {
          value: '取消',
          action: (): void => {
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
    if (this.presetNames.length > 0) {
      const name: string = this.presetNames[0];
      try {
        const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync(`presets_raw/${name}.d`);
        const text: string = util.TextDecoder.create('utf-8').decodeToString(bytes);
        const m: EditMapping = EditCodec.fromPresetText(text, this.gameId, XyConst.SLOT_A,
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
      loaded.deviceType = this.snap.capability.type >= 0 ? this.snap.capability.type : EditConst.DEVICE_TYPE_DEFAULT;
      loaded.screenMin = this.screenMin();
      source = '';
    } else {
      loaded.screenMin = this.screenMin();
    }
    this.mapping = loaded;
    this.selectedUid = '';
    this.panelTab = 0;
    this.loadedFrom = '';
    this.markClean();
    this.touch();
    this.status = source.length > 0 ? `已恢复默认：${source}` : '未找到匹配的默认键位，已清空画布';
  }

  /** 恢复退出/隐藏时写入的自动存档（Issue #20）；有未保存修改先确认替换 */
  private restoreAutoSave(): void {
    const m: EditMapping | null = EditStore.loadAuto();
    if (m === null) {
      showToast(this.getUIContext(), '没有可用的自动存档');
      return;
    }
    const apply = (): void => {
      this.mapping = m;
      this.mapping.slot = XyConst.SLOT_A;
      this.mapping.screenMin = this.screenMin();
      this.selectedUid = '';
      this.panelTab = 0;
      this.loadedFrom = '';
      this.markClean();
      this.touch();
      this.status = '已恢复自动存档：' + EditCodec.summary(this.mapping);
    };
    if (!this.isDirty()) {
      apply();
      return;
    }
    this.askDiscardChanges('恢复自动存档会替换当前未保存的编辑内容，确定继续吗？', apply, () => {
      this.status = '已取消恢复自动存档';
    });
  }

  /** 当前编码目标机型（#9）：已连接且识别到型号时用实测型号，否则用映射现有值 */
  private currentDeviceType(): number {
    return this.snap.capability.type >= 0 ? this.snap.capability.type : this.mapping.deviceType;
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

  /**
   * 设备真实画像 → 写入用映射副本（#5）。返回 clone，不修改 this.mapping（保持 #15 指纹稳定）：
   * - deviceType：snap.capability.type >= 0 时覆盖，否则保留 mapping.deviceType；
   * - firmwareMajor/Minor/Git：对应 snap 字段 >= 0 时覆盖；snap.firmwareMajor < 0（未读到固件）时保留
   *   mapping 默认（8/5/884），由 doWrite 在状态/日志注明「按最新固件拼包」；
   * - strategyCode：固定 0。依据 acj.k()（strategy == 0 || 3 才走 Utman 面板与写入）与 acv.java 写入路径，
   *   本端只实现 Utman（acj 系列面板 + acv 写入），其它策略没有对应面板/编码实现。
   */
  private syncDeviceProfile(): EditMapping {
    const profiled: EditMapping = EditCodec.clone(this.mapping);
    if (this.snap.capability.type >= 0) {
      profiled.deviceType = this.snap.capability.type;
    }
    // 固件三字段必须都读到才覆盖；任一缺失则整套保留 mapping 默认（8/5/884），
    // 避免拼出「9.5.884」这类混合版本（独立验收低-9）。doWrite 的 fwUnknown 据此提示。
    if (this.snap.firmwareMajor >= 0 && this.snap.firmwareMinor >= 0 && this.snap.firmwareGit >= 0) {
      profiled.firmwareMajor = this.snap.firmwareMajor;
      profiled.firmwareMinor = this.snap.firmwareMinor;
      profiled.firmwareGit = this.snap.firmwareGit;
    }
    profiled.strategyCode = EditorPage.STRATEGY_UTMAN;
    return profiled;
  }

  private bytesToHex(bytes: Uint8Array): string {
    let s: string = '';
    for (let i = 0; i < bytes.length; i++) {
      const h: string = bytes[i].toString(16).toUpperCase();
      s += (h.length < 2 ? '0' + h : h) + (i === bytes.length - 1 ? '' : ' ');
    }
    return s;
  }
}
