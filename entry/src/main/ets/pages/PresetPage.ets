/**
 * 映射预置页：内置预设浏览 + 原版 .d 文本导入解析 + 导出。
 * 数据层：mapping/PresetLibrary + PresetCodec（由独立模块提供，页面只负责展示与交互）。
 * 说明：鸿蒙端无法注入触摸，这里提供「配置数据可读、可校验、可导出」能力，便于与原安卓版配置互通。
 */
import { common } from '@kit.AbilityKit';
import { bundleManager, Want } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { AppConst, RouteName } from '../common/AppConst';
import { fileIo, picker } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { resourceManager } from '@kit.LocalizationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PresetCodec } from '../mapping/PresetCodec';
import { MappingKey, MappingPreset, PresetParseResult, MappingConst } from '../mapping/MappingTypes';
import { PresetLibrary, PresetMeta } from '../mapping/PresetLibrary';
import { CatalogConst, CatalogGame, CatalogGames, CatalogModel } from '../mapping/CatalogModel';
import { CatalogSync, CatalogSyncCancel, CatalogSyncResult } from '../mapping/CatalogSync';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import {
  ActiveDeviceSnapshot, DeviceCompat, DeviceHub, DeviceListener, DeviceWriteOptions, DeviceWriteResult
} from '../common/DeviceHub';
import { XyConst } from '../common/XyUuids';
import { XyPresetBridge } from '../protocol/XyPresetBridge';
import { EditCodec, EditConst } from '../protocol/EditCodec';
import { EditMapping } from '../protocol/EditModel';
import { EditStore, EditedMappingMeta } from '../common/EditStore';
import { SettingsStore } from '../common/SettingsStore';
import { SectionCard, InfoRow, EmptyTip, LoadingRow } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';
import { AppLog } from '../common/AppLog';
import { MacroStore } from '../protocol/MacroStore';
import {
  ConfigShare, ShareExtractResult, SHARE_FORMAT_JSON, MAX_SHARE_TEXT_CHARS
} from '../mapping/ConfigShare';
import { UiButton } from '../view/DesignComponents';
import { RenameMappingDialog } from '../view/Dialogs';
import { ConfigShareSheet } from '../view/ConfigShareSheet';
import { SafeAreaWatcher, SafeInsets } from '../view/SafeArea';

/** 一级/二级 IA：未归类我的配置的伪 gameId（不作为持久化游戏 id） */
const UNGROUPED_GAME_ID: string = '__ungrouped__';
const UNGROUPED_GAME_NAME: string = '未归类我的配置';
/** #137：外部导入文件硬上限 1MB（超过直接拒绝，不在 UI 线程整块读入） */
const MAX_IMPORT_FILE_BYTES: number = 1024 * 1024;


/** 「我的配置」详情里的一行：键名 + 功能（本应用本地存档的布局预览）。 */
class SavedKeyPreview {
  keyName: string = '';
  typeName: string = '';
  detail: string = '';
}

@Component
export struct PresetPage {
  @State tier: number = ScreenTier.COMPACT;
  @State metas: Array<PresetMeta> = [];
  /** 游戏目录（缓存的在线 games.json 优先，缺口用 rawfile 内置补齐） */
  @State games: Array<CatalogGame> = [];
  /** 搜索关键词：游戏中文名 / 别名 / 包名，大小写不敏感 */
  @State query: string = '';
  /** 当前选中的预置 = `source:name`（过滤后不用下标，避免选中错位） */
  @State selectedKey: string = '';
  @State detailTitle: string = '';
  @State detailGame: string = '';
  @State detailDevice: number = 0;
  @State detailRatio: string = '';
  @State detailHasRatio: boolean = true;
  @State detailKeys: Array<MappingKey> = [];
  @State detailExpanded: boolean = false;
  @State detailJson: string = '';
  @State detailError: string = '';
  /** 非致命警告（此前只写接收面板，面板关闭后丢失；现在在方案详情里持续展示） */
  @State detailWarning: string = '';
  /** 「我的配置」详情底部面板：查看本地存档的键位布局 */
  @State savedDetailVisible: boolean = false;
  @State savedDetailMeta: EditedMappingMeta = new EditedMappingMeta();
  @State savedDetailRows: Array<SavedKeyPreview> = [];
  @State savedDetailGameName: string = '';
  /** 重开面板、重新选文件或手动改动输入时，丢弃上一次文件读取结果。 */
  private importSeq: number = 0;
  @State importText: string = '';
  @State importResult: string = '';
  @State loading: boolean = false;
  /** 在线目录：正在检查 / 状态文案 / 自定义源编辑 */
  @State syncing: boolean = false;
  @State showOnlineTools: boolean = false;
  @State syncStatus: string = '';
  @State showSourceEditor: boolean = false;
  @State sourceUrl: string = '';
  @State sourceDraft: string = '';
  @State lastSyncText: string = '';
  @State detailGameName: string = '';
  /** 专业模式：虚拟坐标系等技术细节仅此模式下显示 */
  @State developerMode: boolean = false;
  /** 外设连接态：一键「应用」仅在已连接时可用（未连接点击给出先连接提示） */
  @State connected: boolean = false;
  /** 统一“当前设备”快照：按型号筛选配置、写入走哪条通道都以它为准 */
  @State hubSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  /** 正在写入 A 空间：期间禁用全部「应用」入口，防重复覆盖 */
  @State applying: boolean = false;
  /** 「我的配置」：本地 EditStore 里保存的映射 */
  @State savedList: Array<EditedMappingMeta> = [];
  @State shareVisible: boolean = false;
  /** #126：「我的配置」详情分享面板（独立于官方预设的 shareVisible，避免状态互相覆盖） */
  @State savedShareVisible: boolean = false;
  @State savedShareTitle: string = '';
  @State savedShareGame: string = '';
  private savedSharePreset: MappingPreset = new MappingPreset();
  @State receiveVisible: boolean = false;
  @State detailSheetVisible: boolean = false;
  @State otherCount: number = 0;
  @State otherExpanded: boolean = false;
  /** 两级 IA：'' = 选游戏（一级）；'__ungrouped__' = 未归类我的配置；其他 = 当前游戏 id（二级） */
  @State activeGameId: string = '';
  @State activeGameName: string = '';
  @State visibleGames: Array<CatalogGame> = [];
  @State gamePresets: Array<PresetMeta> = [];
  @State gameOtherPresets: Array<PresetMeta> = [];
  @State gameSaved: Array<EditedMappingMeta> = [];
  @State ungroupedCount: number = 0;
  @State lastGameId: string = '';
  /** 「改所属游戏」选择面板（叠在 my-config 详情之上） */
  @State gamePickerVisible: boolean = false;
  @State gamePickerConfigName: string = '';
  @State gamePickerCurrentId: string = '';
  /** #182：本次「更改所属游戏」是从「我的配置」详情里打开的 → 取消时恢复详情；避免两层底部面板叠着渲染 */
  private gamePickerFromSavedDetail: boolean = false;
  private static readonly DETAIL_KEY_PREVIEW: number = 12;
  /** #125 B：旧版本给无 game 字段导入写的哨兵值（不是包名；归一为空串） */
  private static readonly LEGACY_IMPORTED_GAME: string = 'imported';
  private pathStack: NavPathStack | undefined = undefined;
  private hub: DeviceHub = DeviceHub.get();
  private listener: DeviceListener = new DeviceListener();
  /** #95：底部弹层不在 PageContainer 里 → 自己监听窗口避让区（左右挖孔 + 底部导航条） */
  @State sheetInsetLeft: number = 0;
  @State sheetInsetRight: number = 0;
  @State sheetInsetBottom: number = 0;
  private sheetSafeWatcher: SafeAreaWatcher = new SafeAreaWatcher();
  /** selectMeta 的请求序号：快速连点预置时只接受最新选择的结果（防高亮/详情错配） */
  private selectSeq: number = 0;
  /** 正在进行的在线检查的取消令牌（用户点「取消检查」或页面销毁时 cancel()） */
  private syncCancel: CatalogSyncCancel | null = null;
  /**
   * #146：「重命名 / 复制为新配置」共用的文本输入弹窗。
   * CustomDialogController 构造期会静态捕获初值，每次打开都按当前配置重建 controller；
   * 要处理的原文件名通过闭包捕获（见 `openRenameDialog`/`openDuplicateDialog`），不需要额外字段。
   */
  private renameDialog: CustomDialogController | undefined = undefined;
  /** 玩家语言下的常用配置名（确认弹窗 / 成功 toast 用；技术名 A 空间只留专业模式与日志） */
  private static readonly APPLY_SPACE_LABEL: string = '配置 1（常用 / 自动）';

  aboutToAppear(): void {
    this.hub.init();
    this.hubSnap = this.hub.snapshot();
    this.developerMode = this.hubSnap.developerMode;
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.connected = this.hubSnap.connected;
    this.lastGameId = SettingsStore.getLastGameId();
    this.listener.onState = (s: ActiveDeviceSnapshot): void => {
      this.hubSnap = s;
      this.connected = s.connected;
      this.developerMode = s.developerMode;
      // 连接/断开/换设备后要按新型号重新筛选推荐配置
      this.applyFilter();
    };
    this.hub.addListener(this.listener);
    this.sourceUrl = SettingsStore.getCatalogUrl();
    this.sourceDraft = this.sourceUrl;
    const syncedAt: string = SettingsStore.getCatalogSyncedAt();
    this.lastSyncText = syncedAt.length > 0 ? `上次同步：${syncedAt}` : '';
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.sheetSafeWatcher.start(ctx, (insets: SafeInsets): void => {
        this.sheetInsetLeft = insets.left;
        this.sheetInsetRight = insets.right;
        this.sheetInsetBottom = insets.bottom;
      }, (px: number): number => this.getUIContext().px2vp(px));
    } catch (e) {
      AppLog.warn('ui', '底部弹层安全区初始化失败（保持原边距）', e);
    }
    this.loadSaved();
    this.loadList();
  }

  aboutToDisappear(): void {
    this.importSeq += 1;
    this.sheetSafeWatcher.stop();
    this.hub.removeListener(this.listener);
    // 页面销毁：取消在途的在线检查，避免 await 回来后继续改已销毁页面的状态、白等网络
    if (this.syncCancel !== null) {
      this.syncCancel.cancel();
      this.syncCancel = null;
    }
  }

  private loadSaved(): void {
    try {
      this.savedList = EditStore.list();
    } catch (e) {
      this.savedList = [];
      AppLog.warn('ui', '读取本地配置列表失败', e);
    }
  }

  private rm(): resourceManager.ResourceManager {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return ctx.resourceManager;
  }

  private async loadList(): Promise<void> {
    this.loading = true;
    try {
      const builtin: Array<PresetMeta> = await PresetLibrary.listBuiltin(this.rm());
      const builtinGames: CatalogGames = await PresetLibrary.loadGames(this.rm());
      // 在线缓存的读盘/逐份校验走异步 IO（第七轮：避免 loadList 在 UI 线程同步读盘）
      const cachedGames: CatalogGames = await CatalogSync.loadCachedGamesAsync(this.filesDir());
      const online: Array<PresetMeta> = await CatalogSync.listCachedPresetsAsync(this.filesDir());
      const mergedGames: Array<CatalogGame> = PresetPage.mergeGames(builtinGames.games, cachedGames.games);
      const merged: Array<PresetMeta> = PresetPage.mergeMetas(builtin, online);
      // 在线缓存里的游戏名可能比内置记录新：按合并后的 games 重新关联一遍（循环内用局部量，不读 @State）
      for (let i = 0; i < merged.length; i++) {
        PresetLibrary.annotate(merged[i], mergedGames);
      }
      this.games = mergedGames;
      this.metas = merged;
      // 在线/内置目录变化后当前游戏可能已不存在 → 退回一级，避免停在空详情页
      if (this.activeGameId.length > 0 && this.activeGameId !== UNGROUPED_GAME_ID &&
        CatalogModel.findGame(mergedGames, this.activeGameId) === null) {
        this.activeGameId = '';
        this.activeGameName = '';
      }
      this.applyFilter();
    } catch (e) {
      AppLog.warn('ui', `读取内置预设失败：${(e as BusinessError).code}`, e);
      this.detailError = `读取内置预设失败：${(e as BusinessError).code}`;
    }
    this.loading = false;
    // 选中的内置预置被同名的在线预置顶替时（source 变了）按名字重新选中，避免高亮丢失
    const metas: Array<PresetMeta> = this.metas;
    const prevKey: string = this.selectedKey;
    let hasSelected: boolean = false;
    for (let i = 0; i < metas.length; i++) {
      if (PresetPage.metaKey(metas[i]) === prevKey) {
        hasSelected = true;
        break;
      }
    }
    // #93：一级游戏主页 / 二级列表（详情未打开）不需要预选任何方案。
    // 旧平铺页的「自动选中第一项」会触发无意义解析，并在加载完把 loading 又置回 true。
    if (!this.detailSheetVisible) {
      return;
    }
    if (!hasSelected && prevKey.length > 0) {
      const sep: number = prevKey.indexOf(':');
      const prevName: string = sep >= 0 ? prevKey.substring(sep + 1) : prevKey;
      for (let i = 0; i < metas.length; i++) {
        if (metas[i].name === prevName) {
          await this.selectMeta(metas[i]);
          hasSelected = true;
          break;
        }
      }
    }
    if (!hasSelected && metas.length > 0) {
      // 列表加载/在线刷新期间用户已经导入方案（selectedKey 空但 detailJson 有值）时，
      // 不能用推荐列表第一项覆盖刚导入并正在查看的详情。
      if (prevKey.length === 0 && this.detailJson.length > 0) {
        return;
      }
      // #133 ⑥：prevKey 非空代表用户之前确实选中/打开了某个方案（而不是导入态）。
      // 同步后该方案被移除/改名导致按名字也找不到时，不能静默换成 `metas[0]`
      // （可能是完全不相关的另一个游戏的方案）——保留当前详情原样，只提示一句。
      if (prevKey.length > 0) {
        this.detailWarning = '该方案在最新目录中已被移除或更名，当前显示的是同步前的内容';
        return;
      }
      await this.selectMeta(metas[0]);
    }
  }

  /** 应用私有目录 filesDir：在线目录缓存与在线预置都在这里 */
  private filesDir(): string {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      return ctx.filesDir;
    } catch (e) {
      AppLog.warn('ui', '读取 filesDir 失败', e);
      return '';
    }
  }

  /**
   * 合并游戏目录：**内置优先**，在线缓存只补充内置还没有的新游戏（#127）。
   * 旧实现是「缓存优先」——与同一页的 `mergeMetas`（内置优先）方向相反：旧在线缓存会盖住
   * 新版内置游戏的名称/包名/预置关联，一级卡片计数与二级实际列表就对不上。统一为内置优先，
   * 在线新增游戏（内置没有的 id）仍会追加在末尾。
   * #195：旧在线缓存里仍可能带着已停运的 3 款游戏（pubgm / zjz / lx12）→ 按 CatalogModel 的
   * 退役判定跳过，避免更新内置目录后它们又从缓存「复活」。
   */
  private static mergeGames(builtin: Array<CatalogGame>, cached: Array<CatalogGame>): Array<CatalogGame> {
    if (cached.length === 0) {
      return builtin;
    }
    const out: Array<CatalogGame> = [];
    for (let i = 0; i < builtin.length; i++) {
      out.push(builtin[i]);
    }
    for (let i = 0; i < cached.length; i++) {
      if (CatalogModel.isRetiredGame(cached[i])) {
        continue;
      }
      let found: boolean = false;
      for (let j = 0; j < builtin.length; j++) {
        if (cached[i].id === builtin[j].id) {
          found = true;
          break;
        }
      }
      if (!found) {
        out.push(cached[i]);
      }
    }
    return out;
  }

  /**
   * 合并预置：同名以内置为准；在线只补充内置还没有的新预设。
   * 原因（2026-12-18 修复）：旧在线缓存里的 16 份推荐配置只有紧凑 keys（无 direction/mouse），
   * 会覆盖新版内置 → 「推荐配置 → 写入」被 EditCodec.validate 拦下（type13 缺 mouse）。
   * 内置预置随 App 版本发布，已包含原始 direction/mouse，必须能盖住过期的同名在线缓存。
   * #195：旧在线缓存里的 6 份已停运游戏预置（gameId / game 命中退役清单）跳过；其它在线新增预置照旧。
   */
  private static mergeMetas(builtin: Array<PresetMeta>, online: Array<PresetMeta>): Array<PresetMeta> {
    const out: Array<PresetMeta> = [];
    for (let i = 0; i < builtin.length; i++) {
      out.push(builtin[i]);
    }
    for (let i = 0; i < online.length; i++) {
      if (CatalogModel.isRetiredPreset(online[i].gameId, online[i].game)) {
        continue;
      }
      let dup: boolean = false;
      for (let j = 0; j < builtin.length; j++) {
        if (online[i].name === builtin[j].name) {
          dup = true;
          break;
        }
      }
      if (!dup) {
        out.push(online[i]);
      }
    }
    return out;
  }

  /**
   * 两级 IA 的唯一派生入口：
   * - 一级（activeGameId=''）：按关键词过滤游戏卡片，并统计「未归类我的配置」数量；
   * - 二级：只取该游戏的官方预设（分当前设备适用/其他）与该游戏的我的配置。
   */
  private applyFilter(): void {
    const games: Array<CatalogGame> = this.games;
    const saved: Array<EditedMappingMeta> = this.savedList;
    const metas: Array<PresetMeta> = this.metas;
    let ungrouped: number = 0;
    for (let i = 0; i < saved.length; i++) {
      if (this.savedGameIdFor(saved[i], games).length === 0) {
        ungrouped++;
      }
    }
    this.ungroupedCount = ungrouped;

    if (this.activeGameId.length === 0) {
      this.visibleGames = CatalogModel.searchGames(games, this.query);
      this.gamePresets = [];
      this.gameOtherPresets = [];
      this.gameSaved = [];
      this.otherCount = 0;
      return;
    }

    this.visibleGames = [];
    const gidNow: string = this.activeGameId;
    const isUngrouped: boolean = gidNow === UNGROUPED_GAME_ID;
    const applicable: Array<PresetMeta> = [];
    const others: Array<PresetMeta> = [];
    const snapshot: ActiveDeviceSnapshot = this.hubSnap;
    if (!isUngrouped) {
      for (let i = 0; i < metas.length; i++) {
        if (metas[i].gameId !== gidNow) {
          continue;
        }
        if (DeviceCompat.isMappingApplicable(metas[i].device, snapshot)) {
          applicable.push(metas[i]);
        } else {
          others.push(metas[i]);
        }
      }
    }
    const mine: Array<EditedMappingMeta> = [];
    for (let i = 0; i < saved.length; i++) {
      const gid: string = this.savedGameIdFor(saved[i], games);
      if (isUngrouped ? gid.length === 0 : gid === gidNow) {
        mine.push(saved[i]);
      }
    }
    this.gamePresets = applicable;
    this.gameOtherPresets = others;
    this.otherCount = others.length;
    this.gameSaved = mine;
  }

  /**
   * 「官方预设」卡片副标题（#133 ④ / #184）：未连接/未知机型时 `isMappingApplicable` 恒为 true，
   * `gamePresets` 等于全部方案——此时不能再说「N 个适用」，改用单行副标题标注「未按当前设备筛选」；
   * 连接后显示适用/总数。原 Section 内重复的规则说明与筛选提示已删（#184 文案墙）。
   */
  private officialSubtitle(): string {
    const total: number = this.gamePresets.length + this.gameOtherPresets.length;
    if (!this.hubSnap.connected || this.hubSnap.capability.presetFamily < 0) {
      return `共 ${total} 个（未按当前设备筛选）`;
    }
    return `${this.gamePresets.length} 个适用 / 共 ${total} 个`;
  }

  /** 「我的配置」所属游戏：EditMapping.game（包名）→ gameId；空/未知 → ''（未归类）。 */
  private savedGameIdFor(meta: EditedMappingMeta, games: Array<CatalogGame>): string {
    const raw: string = meta.game.trim();
    if (raw.length === 0) {
      return '';
    }
    const byPkg: CatalogGame | null = CatalogModel.findGameByPackage(games, raw);
    if (byPkg !== null) {
      return byPkg.id;
    }
    // 容错：旧值若写成 gameId 也能归上
    const byId: CatalogGame | null = CatalogModel.findGame(games, raw);
    return byId === null ? '' : byId.id;
  }

  private myCountForGame(gameId: string): number {
    const saved: Array<EditedMappingMeta> = this.savedList;
    const games: Array<CatalogGame> = this.games;
    let n: number = 0;
    for (let i = 0; i < saved.length; i++) {
      if (this.savedGameIdFor(saved[i], games) === gameId) {
        n++;
      }
    }
    return n;
  }

  /**
   * #127：一级游戏卡片的「官方 N」必须和二级列表用同一份 `metas` + 同一 `gameId` 谓词派生，
   * 不能用 `games.json` 里的 `presetIds`（缓存/内置摘要与实际可解析载荷可能不一致：载荷损坏被
   * `PresetLibrary`/`CatalogSync` 跳过时 presetIds 仍含它）。
   */
  private officialCountForGame(gameId: string): number {
    const metas: Array<PresetMeta> = this.metas;
    let n: number = 0;
    for (let i = 0; i < metas.length; i++) {
      if (metas[i].gameId === gameId) {
        n++;
      }
    }
    return n;
  }

  private gameRatioText(gameId: string): string {
    const metas: Array<PresetMeta> = this.metas;
    const ratios: Array<string> = [];
    for (let i = 0; i < metas.length; i++) {
      if (metas[i].gameId === gameId && metas[i].ratio.length > 0 && ratios.indexOf(metas[i].ratio) < 0) {
        ratios.push(metas[i].ratio);
      }
    }
    return ratios.join(' / ');
  }

  private static categoryText(category: string): string {
    if (category === 'fps') {
      return '射击';
    }
    if (category === 'survival') {
      return '生存';
    }
    if (category === 'casual') {
      return '休闲';
    }
    return category.length > 0 ? category : '游戏';
  }

  private static monogram(name: string): string {
    const t: string = name.trim();
    return t.length > 0 ? t.substring(0, 1) : '?';
  }

  /** 一级 → 二级：进入某个游戏的方案页（记住上次使用，便于一级卡片显示）。 */
  private openGame(game: CatalogGame): void {
    this.activeGameId = game.id;
    this.activeGameName = game.name;
    this.lastGameId = game.id;
    SettingsStore.setLastGameId(game.id);
    this.query = '';
    this.otherExpanded = false;
    this.detailSheetVisible = false;
    this.applyFilter();
  }

  private openUngrouped(): void {
    this.activeGameId = UNGROUPED_GAME_ID;
    this.activeGameName = UNGROUPED_GAME_NAME;
    this.query = '';
    this.otherExpanded = false;
    this.detailSheetVisible = false;
    this.applyFilter();
  }

  /** 二级 → 一级。 */
  private closeGame(): void {
    this.activeGameId = '';
    this.activeGameName = '';
    this.query = '';
    this.otherExpanded = false;
    this.detailSheetVisible = false;
    this.applyFilter();
  }

  private gameSubLine(g: CatalogGame): string {
    return PresetPage.categoryText(g.category);
  }

  /** 游戏名有「中文 / 英文」时，卡片标题只放中文主名，英文名放下一行小字（避免 48.5% 卡片截断）。 */
  private static gameNameMain(name: string): string {
    const i: number = name.indexOf(' / ');
    const main: string = i >= 0 ? name.substring(0, i) : name;
    // 「终结者2：审判日」「绝地求生：全军出击」在 48.5% 宽的卡片里从全角冒号后换行最自然
    return main.replace('：', '：\n');
  }

  private static gameNameAlt(name: string): string {
    const i: number = name.indexOf(' / ');
    return i >= 0 ? name.substring(i + 3) : '';
  }

  private savedGameName(meta: EditedMappingMeta): string {
    const gid: string = this.savedGameIdFor(meta, this.games);
    if (gid.length === 0) {
      return '未归类';
    }
    const g: CatalogGame | null = CatalogModel.findGame(this.games, gid);
    return g !== null ? g.name : '未归类';
  }

  private gameNameByPackage(pkg: string): string {
    if (pkg.length === 0) {
      return '';
    }
    const byPkg: CatalogGame | null = CatalogModel.findGameByPackage(this.games, pkg);
    if (byPkg !== null) {
      return byPkg.name;
    }
    const byId: CatalogGame | null = CatalogModel.findGame(this.games, pkg);
    return byId !== null ? byId.name : '';
  }

  /**
   * 归属/背景 key 统一用该游戏的「主包名」（androidPackages[0]）：
   * 同一个游戏的多个包名/大小写/旧 gameId 都归到同一个 key，避免同一游戏却被拆成多张背景。
   */
  private canonicalGamePackage(pkg: string): string {
    const raw: string = pkg.trim();
    if (raw.length === 0) {
      return '';
    }
    // #125 B：旧版本把无 game 字段的导入写成 'imported' 哨兵；它不是合法包名，统一归一为 ''
    // （未归类：沿用 `editor_bg_uri` 旧背景，不再生成 `editor_bg_uri_by_game_imported`），
    // 下次保存即自然迁移掉旧值。
    if (raw === PresetPage.LEGACY_IMPORTED_GAME) {
      return '';
    }
    const byPkg: CatalogGame | null = CatalogModel.findGameByPackage(this.games, raw);
    if (byPkg !== null) {
      return byPkg.androidPackages.length > 0 ? byPkg.androidPackages[0] : byPkg.id;
    }
    const byId: CatalogGame | null = CatalogModel.findGame(this.games, raw);
    if (byId !== null) {
      return byId.androidPackages.length > 0 ? byId.androidPackages[0] : byId.id;
    }
    // 未知字符串只有长得像合法包名（a.b.c）才保留为归属 key，避免任意展示名污染群组/背景 key。
    return /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$/.test(raw) ? raw : '';
  }

  /** 编辑「我的配置」（官方预设没有这个入口；所有可编辑的都是本地副本）。 */
  private editSaved(meta: EditedMappingMeta): void {
    if (this.blockWhileApplying()) {
      return;
    }
    this.savedDetailVisible = false;
    this.detailSheetVisible = false;
    AppStorage.setOrCreate<string>('editor.pendingSavedName', meta.name);
    if (this.pathStack !== undefined) {
      this.pathStack.pushPath({ name: RouteName.EDITOR });
    } else {
      showToast(this.getUIContext(), '无法打开编辑器：未取得导航栈', AppConst.TOAST_LONG_MS);
    }
  }

  /** 打开「更改所属游戏」面板（只改这个本地配置的 mapping.game，不动官方预设）。 */
  private openGamePicker(meta: EditedMappingMeta): void {
    if (this.blockWhileApplying()) {
      return;
    }
    this.gamePickerConfigName = meta.name;
    this.gamePickerCurrentId = this.savedGameIdFor(meta, this.games);
    // #182：picker 与「我的配置」详情共用同一个底部 Stack；先收起详情，取消时再恢复，避免双把手/双 X 叠层。
    this.savedDetailVisible = false;
    this.gamePickerFromSavedDetail = true;
    this.gamePickerVisible = true;
  }

  /** #182：关闭「更改所属游戏」面板；若来自「我的配置」详情则恢复详情（返回层级与视觉都只有一层）。 */
  private closeGamePicker(): void {
    this.gamePickerVisible = false;
    if (this.gamePickerFromSavedDetail) {
      this.gamePickerFromSavedDetail = false;
      this.savedDetailVisible = true;
    }
  }

  /** 选一个游戏（null = 未归类）作为该本地配置的归属，写回 EditStore 并刷新二级列表。 */
  private pickGame(game: CatalogGame | null): void {
    const name: string = this.gamePickerConfigName;
    let m: EditMapping | null = null;
    try {
      m = EditStore.load(name);
    } catch (e) {
      AppLog.warn('ui', '读取本地配置失败', e);
    }
    this.gamePickerVisible = false;
    this.gamePickerFromSavedDetail = false;
    if (m === null) {
      showToast(this.getUIContext(), '读取本地配置失败，可能已被删除', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    let pkg: string = '';
    if (game !== null) {
      pkg = game.androidPackages.length > 0 ? game.androidPackages[0] : game.id;
    }
    m.game = pkg;
    const ok: boolean = EditStore.save(name, m);
    if (!ok) {
      showToast(this.getUIContext(), '更改所属游戏失败，请检查存储空间后重试', AppConst.TOAST_LONG_MS);
      return;
    }
    this.savedDetailVisible = false;
    this.loadSaved();
    this.applyFilter();
    showToast(this.getUIContext(),
      game === null ? `已把「${name}」设为未归类` : `已把「${name}」归到「${game.name}」的我的配置`,
      AppConst.TOAST_LONG_MS);
  }

  // ───────────────────────── #146：「我的配置」重命名 / 复制为新配置 / 删除 ─────────────────────────

  /** 新名字是否已被另一份本地配置占用（不含当前正在重命名的原名）。 */
  private savedNameTaken(name: string, exceptName: string): boolean {
    const existing: Array<EditedMappingMeta> = EditStore.list();
    for (let i = 0; i < existing.length; i++) {
      if (existing[i].name === name && name !== exceptName) {
        return true;
      }
    }
    return false;
  }

  /** 输入弹窗的统一校验：格式（与 EditStore 保存时同一条规则）+ 是否重名。空串 = 合法。 */
  private validateSavedName(name: string, exceptName: string): string {
    const nameErr: string = EditStore.nameError(name);
    if (nameErr.length > 0) {
      return nameErr;
    }
    if (this.savedNameTaken(name, exceptName)) {
      return `已有一份叫「${name}」的配置，换个名字试试`;
    }
    return '';
  }

  /** 打开「重命名配置」弹窗（只改本地存档的文件名，不改官方预设，不动设备）。 */
  private openRenameDialog(meta: EditedMappingMeta): void {
    if (this.blockWhileApplying()) {
      return;
    }
    // #167：极快连点「重命名」（或在「重命名」/「复制为新配置」之间连点）会各自 new 一个 controller
    // 并立即 open，叠出两层弹窗。两者共用 this.renameDialog 字段，open 前先关掉上一个遗留的 controller
    // 再创建新的；对已关闭的 controller 调用 close() 是安全的空操作，不会报错。
    if (this.renameDialog !== undefined) {
      this.renameDialog.close();
    }
    const oldName: string = meta.name;
    this.renameDialog = new CustomDialogController({
      builder: RenameMappingDialog({
        title: '重命名配置',
        hint: '只改本地这份配置的名字，不会改动键位，也不会写入设备。',
        name: oldName,
        validate: (name: string): string => this.validateSavedName(name, oldName),
        onSave: (name: string): void => {
          this.renameSaved(oldName, name);
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center
    });
    this.renameDialog.open();
  }

  /**
   * 重命名：读旧档 → 用新名字保存 → 成功后才删除旧档（写失败时旧档原样保留，不会丢配置）。
   * 文件名即 EditStore 的主键；标题字段仅在它原本就等于旧文件名时同步成新名字，自定义标题不被覆盖。
   */
  private renameSaved(oldName: string, newName: string): void {
    if (this.blockWhileApplying() || oldName === newName) {
      return;
    }
    const err: string = this.validateSavedName(newName, oldName);
    if (err.length > 0) {
      showToast(this.getUIContext(), err, AppConst.TOAST_LONG_MS);
      return;
    }
    let m: EditMapping | null = null;
    try {
      m = EditStore.load(oldName);
    } catch (e) {
      AppLog.warn('ui', '重命名：读取本地配置失败', e);
    }
    if (m === null) {
      showToast(this.getUIContext(), '读取本地配置失败，可能已被删除', AppConst.TOAST_DEFAULT_MS);
      this.loadSaved();
      this.applyFilter();
      return;
    }
    if (m.title === oldName) {
      m.title = newName;
    }
    if (!EditStore.save(newName, m)) {
      showToast(this.getUIContext(), '重命名失败，原配置未改动，请检查存储空间后重试', AppConst.TOAST_LONG_MS);
      return;
    }
    if (!EditStore.remove(oldName)) {
      // 新名字已写入成功、旧名没删掉：不假装成功，明确告知出现了两份，由用户决定去留
      AppLog.warn('ui', `重命名：新档已写入但旧档删除失败（${oldName}）`);
      this.loadSaved();
      this.applyFilter();
      showToast(this.getUIContext(),
        `已保存为「${newName}」，但旧配置「${oldName}」未删除，请手动删除旧的那份`, AppConst.TOAST_LONG_MS);
      return;
    }
    // #157：同步指向旧文件名的设备本地副本指针（legacy 与各游戏槽位），否则「微调当前键位」仍指向已改名的旧档
    SettingsStore.renameDeviceMirrorPointers(oldName, newName);
    this.savedDetailVisible = false;
    this.loadSaved();
    this.applyFilter();
    showToast(this.getUIContext(), `已重命名为「${newName}」`, AppConst.TOAST_DEFAULT_MS);
  }

  /** 打开「复制为新配置」弹窗：预填一个不与现有存档冲突的名字（基于原配置名）。 */
  private openDuplicateDialog(meta: EditedMappingMeta): void {
    if (this.blockWhileApplying()) {
      return;
    }
    // #167：同一只早退 + 先关旧弹窗的防抖逻辑，见 openRenameDialog 顶部注释。
    if (this.renameDialog !== undefined) {
      this.renameDialog.close();
    }
    const oldName: string = meta.name;
    const suggested: string = this.uniqueSavedName(`${oldName} · 副本`);
    this.renameDialog = new CustomDialogController({
      builder: RenameMappingDialog({
        title: '复制为新配置',
        hint: '会另存一份独立副本（键位完全相同），原配置保持不变。',
        name: suggested,
        confirmLabel: '复制',
        validate: (name: string): string => this.validateSavedName(name, ''),
        onSave: (name: string): void => {
          this.duplicateSaved(oldName, name);
        }
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center
    });
    this.renameDialog.open();
  }

  /** 复制：读旧档 → 以新名字另存（标题改为新名字），原档原样保留。 */
  private duplicateSaved(oldName: string, newName: string): void {
    if (this.blockWhileApplying()) {
      return;
    }
    const err: string = this.validateSavedName(newName, '');
    if (err.length > 0) {
      showToast(this.getUIContext(), err, AppConst.TOAST_LONG_MS);
      return;
    }
    let src: EditMapping | null = null;
    try {
      src = EditStore.load(oldName);
    } catch (e) {
      AppLog.warn('ui', '复制配置：读取本地配置失败', e);
    }
    if (src === null) {
      showToast(this.getUIContext(), '读取本地配置失败，可能已被删除', AppConst.TOAST_DEFAULT_MS);
      this.loadSaved();
      this.applyFilter();
      return;
    }
    // 浅拷贝字段：load() 每次返回全新对象，改 title 不会影响原档（原档不重新 save）
    src.title = newName;
    if (!EditStore.save(newName, src)) {
      showToast(this.getUIContext(), '复制失败，请检查存储空间后重试', AppConst.TOAST_LONG_MS);
      return;
    }
    this.loadSaved();
    this.applyFilter();
    showToast(this.getUIContext(), `已复制为新配置「${newName}」`, AppConst.TOAST_LONG_MS);
  }

  /**
   * 删除前的二次确认。
   * #169：AlertDialog 获焦时 Enter 默认触发 primaryButton → 把「取消」放 primary 并设默认焦点，
   * 危险动作放 secondary 且着 danger 色，避免外接键盘按 Enter 直接删除本地配置。
   */
  private confirmDeleteSaved(meta: EditedMappingMeta): void {
    if (this.blockWhileApplying()) {
      return;
    }
    const name: string = meta.name;
    const label: string = meta.title.length > 0 ? meta.title : meta.name;
    try {
      this.getUIContext().showAlertDialog({
        title: '删除这份配置？',
        message: `将删除我的配置「${label}」。只删本机存档，不会改动设备里已写入的键位，也无法恢复。`,
        primaryButton: {
          value: '取消',
          defaultFocus: true,
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '删除',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.deleteSaved(name);
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '删除配置确认弹窗打开失败', e);
      showToast(this.getUIContext(), '无法打开确认弹窗，请稍后重试', AppConst.TOAST_DEFAULT_MS);
    }
  }

  /** 执行删除；成功才关详情并刷新列表，失败明确提示，不假装删掉了。 */
  private deleteSaved(name: string): void {
    if (this.blockWhileApplying()) {
      return;
    }
    const removed: boolean = EditStore.remove(name);
    if (!removed) {
      showToast(this.getUIContext(), `删除失败：没找到「${name}」或存储不可写，请重试`, AppConst.TOAST_LONG_MS);
      this.loadSaved();
      this.applyFilter();
      return;
    }
    // #157：删掉本地档后清掉指向它的设备本地副本指针，避免「微调当前键位」加载失败
    SettingsStore.clearDeviceMirrorPointers(name);
    this.savedDetailVisible = false;
    this.loadSaved();
    this.applyFilter();
    showToast(this.getUIContext(), `已删除「${name}」`, AppConst.TOAST_DEFAULT_MS);
  }

  private static metaKey(meta: PresetMeta): string {
    return `${meta.source}:${meta.name}`;
  }

  private isSelected(meta: PresetMeta): boolean {
    return this.selectedKey === PresetPage.metaKey(meta);
  }

  /** 预置来源：内置读 rawfile，在线读 catalog_cache（缓存写入前已校验） */
  private loadMetaPreset(meta: PresetMeta): Promise<PresetParseResult> {
    if (meta.source === CatalogConst.SOURCE_ONLINE) {
      return CatalogSync.loadCachedPreset(this.filesDir(), meta.name);
    }
    return PresetLibrary.loadBuiltin(this.rm(), meta.name);
  }

  /** 多条警告只展示第一条并注明总数，避免详情卡挤出大量文字。 */
  private static warningSummary(warnings: Array<string>): string {
    if (warnings.length === 0) {
      return '';
    }
    return warnings.length === 1 ? warnings[0] : `${warnings[0]}（另有 ${warnings.length - 1} 条警告）`;
  }

  private async selectMeta(meta: PresetMeta): Promise<void> {
    if (meta === null || meta === undefined) {
      return;
    }
    // code 第 8 条：快速连点两个预置时，先发起请求的晚到结果不能覆盖当前选择。
    // 用单调递增序号判断，只接受最后一次选择的结果（detailKeys 也被 askApplyDetail 读取）。
    const seq: number = ++this.selectSeq;
    this.selectedKey = PresetPage.metaKey(meta);
    this.detailExpanded = false;
    this.loading = true;
    let r: PresetParseResult | null = null;
    try {
      r = await this.loadMetaPreset(meta);
    } catch (e) {
      if (seq === this.selectSeq) {
        this.loading = false;
        this.detailError = '读取预置失败，请重试';
        this.detailWarning = '';
        this.detailKeys = [];
        this.detailTitle = '';
        this.detailGame = '';
        this.detailGameName = '';
        this.detailDevice = 0;
        this.detailRatio = '';
        this.detailHasRatio = true;
        this.detailJson = '';
      }
      AppLog.warn('ui', '读取预置异常', e);
      return;
    }
    if (r === null || seq !== this.selectSeq) {
      return;
    }
    this.loading = false;
    if (!r.ok) {
      this.detailError = r.error;
      this.detailWarning = '';
      this.detailKeys = [];
      this.detailTitle = '';
      this.detailGame = '';
      this.detailGameName = '';
      this.detailDevice = 0;
      this.detailRatio = '';
      this.detailHasRatio = true;
      this.detailJson = '';
      return;
    }
    this.detailError = '';
    this.detailWarning = PresetPage.warningSummary(r.warnings);
    this.detailTitle = r.preset.title.length > 0 ? r.preset.title : meta.name;
    this.detailGame = r.preset.game;
    this.detailGameName = meta.gameName.length > 0 ? meta.gameName : '';
    this.detailDevice = r.preset.device;
    this.detailRatio = r.preset.ratio;
    this.detailHasRatio = r.preset.hasRatio;
    this.detailKeys = r.preset.keys;
    this.detailJson = r.preset.rawJson;
  }

  /** 列表行点击：直接打开方案详情底部面板，不用先滚过全部推荐方案。 */
  private openPresetDetail(meta: PresetMeta): void {
    if (this.blockWhileApplying()) {
      return;
    }
    this.detailSheetVisible = true;
    this.selectMeta(meta);
  }

  /** 详情中的按键默认只显示摘要，避免嵌套滚动与把主操作推到很远；可一键展开全部。 */
  private visibleDetailKeys(): Array<MappingKey> {
    if (this.detailExpanded) {
      return this.detailKeys;
    }
    return this.detailKeys.slice(0, PresetPage.DETAIL_KEY_PREVIEW);
  }

  private currentPreset(): MappingPreset {
    const preset: MappingPreset = new MappingPreset();
    preset.device = this.detailDevice;
    preset.ratio = this.detailRatio;
    preset.title = this.detailTitle;
    preset.game = this.detailGame;
    preset.keys = this.detailKeys;
    preset.rawJson = this.detailJson;
    preset.hasRatio = this.detailHasRatio;
    return preset;
  }

  private shareGameText(): string {
    return this.detailGameName.length > 0 ? this.detailGameName : this.detailGame;
  }

  private shareMetaText(): string {
    const parts: Array<string> = [PresetPage.deviceLabel(this.detailDevice)];
    if (this.detailRatio.length > 0) {
      parts.push(this.detailRatio);
    }
    parts.push(`${this.detailKeys.length} 个按键`);
    return parts.join(' · ');
  }

  private detailSourceFormat(): string {
    return this.detailHasRatio ? 'default.d · 四段' : 'custom.d · 三段';
  }

  private metaLine(): string {
    const parts: Array<string> = [];
    if (this.detailGameName.length > 0) {
      parts.push(this.detailGameName);
    }
    parts.push(`适用 ${PresetPage.deviceLabel(this.detailDevice)}`);
    if (this.detailRatio.length > 0) {
      parts.push(this.detailRatio);
    }
    parts.push(`${this.detailKeys.length} 个按键`);
    return parts.join(' · ');
  }

  /**
   * #146/#161：屏幕比例匹配度档位（0=方案未标比例，1=匹配，2=轻微偏差，3=明显不匹配）。
   * #161：原先用字符串全等比较 presetRatio === currentRatio()，但 catalog 预置的 ratio 只有
   * 16:9/18:9（见 catalog/README.md），XyPresetBridge.ratioOfScreen 却可能返回 19.5:9（全面屏手机），
   * 字符串永远对不上 → 19.5:9 手机恒显示「不匹配」告警，弱化了差异化信号。
   * 改为按长宽比数值差分级：数值差 ≤5% 视为匹配，≤10% 视为轻微偏差（可微调），否则明显不匹配。
   */
  private static readonly RATIO_LEVEL_UNKNOWN: number = 0;
  private static readonly RATIO_LEVEL_MATCH: number = 1;
  private static readonly RATIO_LEVEL_SLIGHT: number = 2;
  private static readonly RATIO_LEVEL_MISMATCH: number = 3;
  private static readonly RATIO_MATCH_TOLERANCE: number = 0.05;
  private static readonly RATIO_SLIGHT_TOLERANCE: number = 0.10;

  /**
   * "W:H" → 数值长宽比（长边/短边，如 "19.5:9" → 2.1666...）。
   * 解析失败（非法分段数、非数字、分母为 0）一律返回 null，调用方按「方案未标比例」处理，不抛异常。
   */
  private static ratioStringToValue(ratio: string): number | null {
    const parts: Array<string> = ratio.split(':');
    if (parts.length !== 2) {
      return null;
    }
    const w: number = Number(parts[0]);
    const h: number = Number(parts[1]);
    if (!Number.isFinite(w) || !Number.isFinite(h) || w <= 0 || h <= 0) {
      return null;
    }
    const longSide: number = w >= h ? w : h;
    const shortSide: number = w >= h ? h : w;
    return longSide / shortSide;
  }

  private ratioMatchLevel(): number {
    const presetRatio: string = this.detailRatio.trim();
    if (presetRatio.length === 0) {
      return PresetPage.RATIO_LEVEL_UNKNOWN;
    }
    const presetVal: number | null = PresetPage.ratioStringToValue(presetRatio);
    const curVal: number | null = PresetPage.ratioStringToValue(this.currentRatio());
    if (presetVal === null || curVal === null || curVal === 0) {
      // 解析失败：不误导用户说「匹配」或「不匹配」，按「方案未标比例」的稳健态处理
      return PresetPage.RATIO_LEVEL_UNKNOWN;
    }
    const diffRatio: number = Math.abs(presetVal - curVal) / curVal;
    if (diffRatio <= PresetPage.RATIO_MATCH_TOLERANCE) {
      return PresetPage.RATIO_LEVEL_MATCH;
    }
    if (diffRatio <= PresetPage.RATIO_SLIGHT_TOLERANCE) {
      return PresetPage.RATIO_LEVEL_SLIGHT;
    }
    return PresetPage.RATIO_LEVEL_MISMATCH;
  }

  /**
   * #146/#161：官方预置的屏幕比例匹配度提示。
   * 当前手机比例来自 display.getDefaultDisplaySync() → XyPresetBridge.ratioOfScreen（与写入时选行同口径：
   * 16:9 / 18:9 / 19.5:9 三档，折叠屏展开后的宽屏也归到最接近的档位）。只提示不阻断，需微调时引导进编辑器。
   * 文案按「大致/建议检查」措辞，不使用「精确匹配」等准确率不实的绝对话术。
   */
  private ratioMatchHint(): string {
    const level: number = this.ratioMatchLevel();
    const cur: string = this.currentRatio();
    const presetRatio: string = this.detailRatio.trim();
    if (level === PresetPage.RATIO_LEVEL_UNKNOWN) {
      return `当前屏幕比例约 ${cur}。该方案未标注制作比例，写入后如按键位置有偏差，请进「复制并微调」调整。`;
    }
    if (level === PresetPage.RATIO_LEVEL_MATCH) {
      return `屏幕比例大致相符：该方案按 ${presetRatio} 制作，与当前手机屏幕比例（约 ${cur}）接近，可按原位置使用。`;
    }
    if (level === PresetPage.RATIO_LEVEL_SLIGHT) {
      return `屏幕比例略有差异：该方案按 ${presetRatio} 制作，当前手机屏幕约 ${cur}，偏差不大。` +
        '直接写入通常可用，如发现个别按键位置略偏，可进「复制并微调」调整。';
    }
    return `屏幕比例差异较大：该方案按 ${presetRatio} 制作，当前手机屏幕约 ${cur}。` +
      '直接写入可能按键位置偏移较多，建议写入后进「复制并微调」检查并调整键位位置。';
  }

  private openShare(): void {
    if (this.blockWhileApplying()) {
      return;
    }
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '请先选择一个方案');
      return;
    }
    this.shareVisible = true;
  }

  /**
   * #133 ②：写入进行中禁止会导航/切换详情/复制落盘的入口（返回已在 onBackPressed 拦截）。
   * 避免确认中的写入被页面上其它操作打断，或用户误以为可以同时改方案。
   */
  private blockWhileApplying(): boolean {
    if (this.applying) {
      showToast(this.getUIContext(), '正在写入设备，请等待完成后再操作', AppConst.TOAST_DEFAULT_MS);
      return true;
    }
    return false;
  }

  private openReceive(): void {
    this.importSeq += 1;
    this.importResult = '';
    this.receiveVisible = true;
  }

  /**
   * #126：「我的配置」详情（含自动本地副本）的「分享方案」入口。重新从 `EditStore` 读取映射
   * （不复用 `openSavedDetail` 的局部变量，避免为一次分享而扩大 `savedDetailMeta` 相关状态），
   * 用 `ConfigShare.fromEditMapping` 转成标准 `MappingPreset` 后交给既有分享面板渲染。
   */
  private openSavedShare(meta: EditedMappingMeta): void {
    if (this.blockWhileApplying()) {
      return;
    }
    let m: EditMapping | null = null;
    try {
      m = EditStore.load(meta.name);
    } catch (e) {
      AppLog.warn('ui', '读取本地配置失败', e);
    }
    if (m === null) {
      showToast(this.getUIContext(), '读取本地配置失败，可能已被删除', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    if (m.controls.length === 0 && m.direction === null && m.mouse === null && m.motions.length === 0) {
      showToast(this.getUIContext(), '这份配置没有可分享的控件', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    this.savedSharePreset = ConfigShare.fromEditMapping(m);
    this.savedShareTitle = meta.title.length > 0 ? meta.title : meta.name;
    this.savedShareGame = this.savedGameName(meta);
    this.savedShareVisible = true;
  }

  private savedShareMetaText(): string {
    const parts: Array<string> = [PresetPage.deviceLabel(this.savedSharePreset.device)];
    if (this.savedSharePreset.ratio.length > 0) {
      parts.push(this.savedSharePreset.ratio);
    }
    parts.push(`${this.savedSharePreset.keys.length} 个按键`);
    return parts.join(' · ');
  }

  private async savedShareViaSystem(): Promise<void> {
    if (this.savedSharePreset.keys.length === 0) {
      return;
    }
    const message: string = ConfigShare.buildMessage(this.savedSharePreset, this.savedShareGame,
      PresetPage.deviceLabel(this.savedSharePreset.device));
    try {
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        content: message
      };
      const shared: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(shared);
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await controller.show(ctx, {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', `系统分享失败：${err.code} ${err.message}`, e);
      showToast(this.getUIContext(), '系统分享暂不可用，可以改用「复制分享文本」', AppConst.TOAST_LONG_MS);
    }
  }

  private savedShareCopyMessage(): void {
    if (this.savedSharePreset.keys.length === 0) {
      return;
    }
    const message: string = ConfigShare.buildMessage(this.savedSharePreset, this.savedShareGame,
      PresetPage.deviceLabel(this.savedSharePreset.device));
    this.copyText(message);
  }

  private savedShareCopySource(): void {
    if (this.savedSharePreset.keys.length === 0) {
      return;
    }
    this.copyText(PresetCodec.serialize(this.savedSharePreset));
  }

  private async shareViaSystem(): Promise<void> {
    if (this.detailKeys.length === 0) {
      return;
    }
    const message: string = ConfigShare.buildMessage(this.currentPreset(), this.shareGameText(),
      PresetPage.deviceLabel(this.detailDevice));
    try {
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        content: message
      };
      const shared: systemShare.SharedData = new systemShare.SharedData(record);
      const controller: systemShare.ShareController = new systemShare.ShareController(shared);
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await controller.show(ctx, {
        previewMode: systemShare.SharePreviewMode.DEFAULT,
        selectionMode: systemShare.SelectionMode.SINGLE
      });
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', `系统分享失败：${err.code} ${err.message}`, e);
      showToast(this.getUIContext(), '系统分享暂不可用，可以改用「复制分享文本」', AppConst.TOAST_LONG_MS);
    }
  }

  private copyShareMessage(): void {
    if (this.detailKeys.length === 0) {
      return;
    }
    const message: string = ConfigShare.buildMessage(this.currentPreset(), this.shareGameText(),
      PresetPage.deviceLabel(this.detailDevice));
    this.copyText(message);
  }

  private copySourceLine(): void {
    if (this.detailKeys.length === 0) {
      return;
    }
    this.copyText(PresetCodec.serialize(this.currentPreset()));
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        PageContainer({ tier: this.tier }) {
          if (this.activeGameId.length === 0) {
            this.gameIndexView()
          } else {
            this.gameDetailView()
          }
        }

        if (this.detailSheetVisible) {
          this.detailSheet()
        }

        if (this.savedDetailVisible) {
          this.savedDetailSheet()
        }

        if (this.gamePickerVisible) {
          this.gamePickerSheet()
        }

        if (this.shareVisible) {
          ConfigShareSheet({
            title: this.detailTitle,
            game: this.shareGameText(),
            meta: this.shareMetaText(),
            sourceFormat: this.detailSourceFormat(),
            canExport: this.detailKeys.length > 0,
            onClose: (): void => {
              this.shareVisible = false;
            },
            onSystemShare: (): void => {
              this.shareViaSystem();
            },
            onCopyMessage: (): void => {
              this.copyShareMessage();
            },
            onCopySource: (): void => {
              this.copySourceLine();
            },
            onExportFile: (): void => {
              this.exportToFile();
            }
          })
            .width('100%')
            .height('100%')
        }

        if (this.savedShareVisible) {
          ConfigShareSheet({
            title: this.savedShareTitle,
            game: this.savedShareGame,
            meta: this.savedShareMetaText(),
            sourceFormat: this.savedSharePreset.hasRatio ? 'default.d · 四段' : 'custom.d · 三段',
            canExport: this.savedSharePreset.keys.length > 0,
            onClose: (): void => {
              this.savedShareVisible = false;
            },
            onSystemShare: (): void => {
              this.savedShareViaSystem();
            },
            onCopyMessage: (): void => {
              this.savedShareCopyMessage();
            },
            onCopySource: (): void => {
              this.savedShareCopySource();
            },
            onExportFile: (): void => {
              this.exportSavedToFile();
            }
          })
            .width('100%')
            .height('100%')
        }

        if (this.receiveVisible) {
          this.receiveOverlay()
        }
      }
    }
    // #184：二级页导航标题用当前游戏名，返回一级后恢复「选择方案」
    .title(this.activeGameId.length > 0 ? this.activeGameName : $r('app.string.nav_preset'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    .onShown(() => {
      // 从编辑器保存/删除本地配置后返回本页：刷新「我的配置」与连接态
      // #94（复核 P4）：首页轮询在子页面暂停 → 每次显示补一次 USB 配件检测
      this.hub.refreshUsbAccessory();
      this.hubSnap = this.hub.snapshot();
      this.connected = this.hubSnap.connected;
      this.developerMode = this.hubSnap.developerMode;
      // #162：aboutToAppear 只读一次 SettingsStore.getCatalogUrl()；若在本页停留期间经由设置页「重置」
      // 清空了 catalog_url，sourceUrl/sourceDraft 会残留旧值（显示旧「自定义配置源…」，且「改配置源」
      // 弹出的编辑框会把已清空的旧源重新预填，直接保存即写回）。这里每次显示都重读同步：
      // 编辑框未展开时才同步 sourceDraft，避免覆盖用户正在编辑但还没保存的输入。
      const latestCatalogUrl: string = SettingsStore.getCatalogUrl();
      if (latestCatalogUrl !== this.sourceUrl) {
        this.sourceUrl = latestCatalogUrl;
        // #162（复核 P4）：外部源已变化（如设置页重置清空）时，即使编辑框正开着也以最新值为准并收起旧草稿，
        // 否则旧 draft 仍会被「保存配置源」写回，等于把已清空的源复活。
        this.sourceDraft = latestCatalogUrl;
        this.showSourceEditor = false;
      }
      this.loadSaved();
      this.applyFilter();
    })
    // 系统返回：按覆盖层级先关浮层，不直接退出预设页（避免丢失正在粘贴/查看的配置）。
    .onBackPressed(() => {
      // #133 ②：写入进行中拦截返回，避免页面被弹出后 doApply 的后续回调（loadSaved/applyFilter）
      // 落在已销毁的页面状态上，也避免用户以为返回会中止写入。
      if (this.applying) {
        showToast(this.getUIContext(), '正在写入，请稍候…', AppConst.TOAST_DEFAULT_MS);
        return true;
      }
      if (this.gamePickerVisible) {
        this.closeGamePicker();
        return true;
      }
      if (this.savedShareVisible) {
        this.savedShareVisible = false;
        return true;
      }
      if (this.savedDetailVisible) {
        this.savedDetailVisible = false;
        return true;
      }
      if (this.receiveVisible) {
        this.receiveVisible = false;
        return true;
      }
      if (this.shareVisible) {
        this.shareVisible = false;
        return true;
      }
      if (this.detailSheetVisible) {
        this.detailSheetVisible = false;
        return true;
      }
      if (this.activeGameId.length > 0) {
        this.closeGame();
        return true;
      }
      return false;
    })
    .backgroundColor($r('app.color.bg_page'))
  }

  // ──────────────────────────────────────── 一级：选游戏 ────────────────────────────────────────

  @Builder
  gameIndexView(): void {
    Column({ space: 10 }) {
      Text('先选游戏，再选方案。官方预设只读；要改键位，请先复制到「我的配置」。')
        .fontSize($r('app.float.font_body'))
        .fontColor($r('app.color.text_secondary'))
        .lineHeight($r('app.float.line_body'))
        .width('100%')
        .padding({ left: 2, right: 2, top: 2 })

      Row() {
        Blank()
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.arrow_down_to_line'))
            .fontSize($r('app.float.font_card_title'))
            .fontColor([$r('app.color.brand_text')])
          Text('导入 / 接收配置')
            .fontSize($r('app.float.font_body'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_text'))
        }
        .constraintSize({ minHeight: $r('app.float.touch_sm') })
        .padding({ left: 8, right: 8 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
        .focusable(true)
        .tabIndex(0)
        .onClick(() => {
          this.openReceive();
        })
        .accessibilityText('导入或接收配置')
        .accessibilityRole(AccessibilityRoleType.BUTTON)
      }
      .width('100%')

      TextInput({ text: this.query, placeholder: '搜索游戏名 / 别名 / 包名' })
        .fontSize($r('app.float.font_body'))
        .height($r('app.float.touch_min'))
        .backgroundColor($r('app.color.bg_card_alt'))
        .borderRadius($r('app.float.radius_button'))
        .placeholderColor($r('app.color.text_tertiary'))
        .accessibilityText('搜索游戏名、别名或包名')
        .onChange((v: string) => {
          this.query = v;
          this.applyFilter();
        })

      Row({ space: 8 }) {
        Text('选择游戏')
          .fontSize($r('app.float.font_card_title'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text(`${this.visibleGames.length} 个`)
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .padding({ top: 6 })

      if (this.loading && this.games.length === 0) {
        LoadingRow('正在读取游戏目录…')
      } else if (this.games.length === 0) {
        EmptyTip('没有可用的游戏目录。可在「在线配置与自定义源」检查更新后重试')
      } else if (this.visibleGames.length === 0) {
        EmptyTip('没有匹配的游戏，换个关键词试试')
      } else {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.visibleGames, (g: CatalogGame) => {
            Column({ space: 8 }) {
              Row({ space: 10 }) {
                Stack({ alignContent: Alignment.Center }) {
                  Text(PresetPage.monogram(g.name))
                    .fontSize($r('app.float.font_title'))
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.brand_text'))
                }
                .width(44)
                .height(44)
                .backgroundColor($r('app.color.brand_soft'))
                .borderRadius(12)

                Column({ space: 2 }) {
                  Text(PresetPage.gameNameMain(g.name))
                    .fontSize($r('app.float.font_body'))
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .lineHeight(19)
                  Text(this.gameSubLine(g))
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_tertiary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (PresetPage.gameNameAlt(g.name).length > 0) {
                    Text(PresetPage.gameNameAlt(g.name))
                      .fontSize($r('app.float.font_micro'))
                      .fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 6 }) {
                Text(`官方 ${this.officialCountForGame(g.id)} · 我的 ${this.myCountForGame(g.id)}`)
                  .fontSize($r('app.float.font_caption'))
                  .fontColor($r('app.color.text_secondary'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.lastGameId === g.id) {
                  Text('上次')
                    .fontSize($r('app.float.font_micro'))
                    .fontColor($r('app.color.brand_text'))
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .backgroundColor($r('app.color.brand_soft'))
                    .borderRadius($r('app.float.radius_pill'))
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .width('48.5%')
            .padding(12)
            .margin({ bottom: 10 })
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius($r('app.float.radius_card_sm'))
            .border({ width: 1, color: $r('app.color.card_outline') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
            .focusable(true)
            .tabIndex(0)
            .onClick(() => {
              this.openGame(g);
            })
            .accessibilityText(`游戏 ${g.name}，官方 ${this.officialCountForGame(g.id)} 个预设，我的 ${this.myCountForGame(g.id)} 个配置，打开该游戏的方案`)
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          }, (g: CatalogGame) => `${g.id}-${g.name}-${g.category}-${this.officialCountForGame(g.id)}-` +
            `${this.metas.length}-${this.myCountForGame(g.id)}-${this.lastGameId === g.id}`)
        }
        .width('100%')
      }

      if (this.ungroupedCount > 0) {
        Row({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            Text('未')
              .fontSize($r('app.float.font_section'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_secondary'))
          }
          .width(38)
          .height(38)
          .backgroundColor($r('app.color.neutral_soft'))
          .borderRadius(10)

          Column({ space: 2 }) {
            Text('未归类我的配置')
              .fontSize($r('app.float.font_card_title'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(`${this.ungroupedCount} 个 · 还没绑定游戏，点开可改所属游戏`)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize($r('app.float.font_card_title'))
            .fontColor([$r('app.color.text_tertiary')])
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.bg_card'))
        .borderRadius($r('app.float.radius_card_sm'))
        .border({ width: 1, color: $r('app.color.card_outline') })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
        .focusable(true)
        .tabIndex(0)
        .onClick(() => {
          this.openUngrouped();
        })
        .accessibilityText(`未归类我的配置，共 ${this.ungroupedCount} 个，打开查看`)
        .accessibilityRole(AccessibilityRoleType.BUTTON)
      }

      this.onlineTools()
    }
    .width('100%')
  }

  @Builder
  onlineTools(): void {
    Column({ space: 8 }) {
      Row() {
        Blank()
        Text(this.showOnlineTools ? '收起在线配置' : '在线配置与自定义源')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .constraintSize({ minHeight: $r('app.float.touch_sm') })
          .padding({ left: 8, right: 2, top: 10, bottom: 10 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
          .focusable(true)
          .tabIndex(0)
          .onClick(() => {
            this.showOnlineTools = !this.showOnlineTools;
          })
          .accessibilityText(this.showOnlineTools ? '收起在线配置' : '展开在线配置与自定义源')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
      }
      .width('100%')

      if (this.showOnlineTools) {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Button(this.syncing ? '取消检查' : '检查配置更新')
              .height($r('app.float.touch_min'))
              .layoutWeight(1)
              .fontSize($r('app.float.font_body'))
              .borderRadius($r('app.float.radius_button'))
              .backgroundColor($r('app.color.btn_secondary_bg'))
              .fontColor($r('app.color.text_primary'))
              .onClick(() => {
                if (this.syncing) {
                  this.cancelOnlineCheck();
                } else {
                  this.checkOnline();
                }
              })
              .accessibilityText(this.syncing ? '取消正在进行的在线配置检查'
                : '检查在线配置更新；失败时继续使用已缓存或内置配置')
            Text(this.sourceUrl.length > 0 ? '改配置源' : '自定义配置源')
              .fontSize($r('app.float.font_body'))
              .fontColor(this.syncing ? $r('app.color.text_tertiary') : $r('app.color.brand_text'))
              .padding({ left: 10, right: 10, top: 10, bottom: 10 })
              .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: 64 })
              .enabled(!this.syncing)
              .onClick(() => {
                if (this.syncing) {
                  showToast(this.getUIContext(), '正在检查在线配置，请稍候再修改配置源', AppConst.TOAST_DEFAULT_MS);
                  return;
                }
                this.sourceDraft = this.sourceUrl;
                this.showSourceEditor = !this.showSourceEditor;
              })
              .accessibilityText('设置自定义配置源')
              .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')

          if (this.syncStatus.length > 0) {
            Text(this.syncStatus)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_secondary'))
              .lineHeight(18)
              .width('100%')
          }
          if (this.lastSyncText.length > 0) {
            Text(this.lastSyncText)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          }
          if (this.sourceUrl.length > 0 && !this.showSourceEditor) {
            Text(`自定义配置源：${PresetPage.maskSourceUrl(this.sourceUrl)}`)
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          }
          if (this.showSourceEditor) {
            TextInput({ text: this.sourceDraft, placeholder: '配置源地址（指向包含 index.json 的 catalog 目录）' })
              .fontSize($r('app.float.font_caption'))
              .height($r('app.float.touch_min'))
              .backgroundColor($r('app.color.bg_card_alt'))
              .borderRadius($r('app.float.radius_button'))
              .enabled(!this.syncing)
              .accessibilityText('在线配置源地址')
              .onChange((v: string) => {
                this.sourceDraft = v;
              })
            Row({ space: 8 }) {
              Button('保存配置源')
                .height($r('app.float.touch_min'))
                .layoutWeight(1)
                .fontSize($r('app.float.font_body'))
                .borderRadius($r('app.float.radius_button'))
                .backgroundColor($r('app.color.brand'))
                .fontColor($r('app.color.text_on_brand'))
                .enabled(!this.syncing)
                .onClick(() => {
                  this.saveSource();
                })
              Button('恢复内置源')
                .height($r('app.float.touch_min'))
                .layoutWeight(1)
                .fontSize($r('app.float.font_body'))
                .borderRadius($r('app.float.radius_button'))
                .backgroundColor($r('app.color.btn_secondary_bg'))
                .fontColor($r('app.color.text_primary'))
                .enabled(!this.syncing)
                .onClick(() => {
                  this.clearSource();
                })
            }
            .width('100%')
            Text('只支持 https:// 公网目录地址（不支持 localhost / 内网 IP / 账号密码 / ? 查询参数），' +
              '例如 https://…/catalog；保存后点「检查配置更新」生效。留空 = 只用内置源。')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
              .lineHeight(18)
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.bg_card_alt'))
        .borderRadius($r('app.float.radius_card_sm'))
      }
    }
    .width('100%')
  }

  // ──────────────────────────────────────── 二级：这个游戏的方案 ────────────────────────────────────────

  @Builder
  gameDetailView(): void {
    Column({ space: 10 }) {
      Row({ space: 4 }) {
        Text('‹')
          .fontSize($r('app.float.font_title'))
          .fontColor($r('app.color.brand_text'))
        Text('全部游戏')
          .fontSize($r('app.float.font_body'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_text'))
      }
      .width('100%')
      .constraintSize({ minHeight: $r('app.float.touch_min') })
      .alignItems(VerticalAlign.Center)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
      .focusable(true)
      .tabIndex(0)
      .onClick(() => {
        this.closeGame();
      })
      .accessibilityText('返回全部游戏')
      .accessibilityRole(AccessibilityRoleType.BUTTON)

      Column({ space: 4 }) {
        Text(this.activeGameName)
          .fontSize($r('app.float.font_metric'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Text(this.activeGameId === UNGROUPED_GAME_ID
          ? '这些配置还没有绑定游戏；点开「更改所属游戏」后，只会出现在对应游戏的我的配置里。'
          : '官方预设只读；要改键位，请先「复制并微调」——改动只保存到「我的配置」。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(18)
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')

      if (this.activeGameId !== UNGROUPED_GAME_ID) {
        this.officialSection()
      }
      this.myConfigSection()
    }
    .width('100%')
  }

  @Builder
  officialSection(): void {
    SectionCard({
      title: '官方预设 · 只读',
      subtitle: this.officialSubtitle()
    }) {
      Column({ space: 8 }) {
        if (this.gamePresets.length === 0) {
          EmptyTip('当前设备没有适用的官方预设；可在下方查看其他机型方案')
        } else {
          ForEach(this.gamePresets, (meta: PresetMeta) => {
            Row({ space: 10 }) {
              Row({ space: 6 }) {
                Column({ space: 3 }) {
                  Row({ space: 6 }) {
                    Text(meta.title.length > 0 ? meta.title : meta.name)
                      .fontSize($r('app.float.font_body'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text('只读')
                      .fontSize($r('app.float.font_micro'))
                      .fontColor($r('app.color.brand_text'))
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .backgroundColor($r('app.color.brand_soft'))
                      .borderRadius($r('app.float.radius_pill'))
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Text(`${meta.keyCount} 键${meta.ratio.length > 0 ? ' · ' + meta.ratio : ''}`)
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_tertiary'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize($r('app.float.font_card_title'))
                  .fontColor([$r('app.color.text_tertiary')])
              }
              .layoutWeight(1)
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .alignItems(VerticalAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
              .focusable(true)
              .tabIndex(0)
              .onClick(() => {
                this.openPresetDetail(meta);
              })
              .accessibilityText(`官方预设 ${meta.title}，只读；打开方案详情`)
              .accessibilityRole(AccessibilityRoleType.BUTTON)

              Text(this.applying ? '写入中' : '写入')
                .fontSize($r('app.float.font_body'))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.connected ? $r('app.color.brand_text') : $r('app.color.text_tertiary'))
                .padding({ left: 13, right: 13, top: 11, bottom: 11 })
                .backgroundColor(this.connected ? $r('app.color.brand_soft') : $r('app.color.neutral_soft'))
                .borderRadius($r('app.float.radius_button'))
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .enabled(!this.applying)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                .focusable(true)
                .tabIndex(0)
                .onClick(() => {
                  this.askApplyMeta(meta);
                })
                .accessibilityText(`将官方预设 ${meta.title} 写入当前设备`)
                .accessibilityRole(AccessibilityRoleType.BUTTON)
            }
            .width('100%')
            .padding({ left: 12, right: 10, top: 10, bottom: 10 })
            .constraintSize({ minHeight: 64 })
            .alignItems(VerticalAlign.Center)
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_card_sm'))
          }, (meta: PresetMeta) => `official-${meta.source}-${meta.name}-${meta.title}-${meta.ratio}-` +
            `${meta.keyCount}-${meta.device}`)
        }

        if (this.otherCount > 0) {
          Column({ space: 6 }) {
            Row() {
              Column({ space: 2 }) {
                Text(`其他机型方案（${this.otherCount}）`)
                  .fontSize($r('app.float.font_body'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                Text(`不适用于当前 ${this.hubSnap.modelLabel}，可能键位错位`)
                  .fontSize($r('app.float.font_caption'))
                  .fontColor($r('app.color.text_tertiary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Text(this.otherExpanded ? '收起' : '展开')
                .fontSize($r('app.float.font_body'))
                .fontColor($r('app.color.brand_text'))
                .padding({ left: 12, right: 4, top: 12, bottom: 12 })
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                .focusable(true)
                .tabIndex(0)
                .onClick(() => {
                  this.otherExpanded = !this.otherExpanded;
                })
                .accessibilityText(this.otherExpanded ? '收起其他机型方案' : '展开其他机型方案')
                .accessibilityRole(AccessibilityRoleType.BUTTON)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .padding({ top: 6, bottom: 2 })

            if (this.otherExpanded) {
              ForEach(this.gameOtherPresets, (meta: PresetMeta) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(meta.title.length > 0 ? meta.title : meta.name)
                      .fontSize($r('app.float.font_body'))
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${meta.keyCount} 键${meta.ratio.length > 0 ? ' · ' + meta.ratio : ''} · ` +
                      `适用 ${PresetPage.deviceLabel(meta.device)}`)
                      .fontSize($r('app.float.font_caption'))
                      .fontColor($r('app.color.text_tertiary'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize($r('app.float.font_card_title'))
                    .fontColor([$r('app.color.text_tertiary')])
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .backgroundColor($r('app.color.bg_card_alt'))
                .borderRadius($r('app.float.radius_card_sm'))
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                .focusable(true)
                .tabIndex(0)
                .onClick(() => {
                  this.openPresetDetail(meta);
                })
                .accessibilityText(`其他机型方案 ${meta.title}，不适用于当前设备，打开详情`)
                .accessibilityRole(AccessibilityRoleType.BUTTON)
              }, (meta: PresetMeta) => `other-${meta.source}-${meta.name}-${meta.title}-${meta.ratio}-` +
                `${meta.keyCount}-${meta.device}`)
            }
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  myConfigSection(): void {
    SectionCard({
      // #184：未归类页的大标题已是「未归类我的配置」，Section 标题不再重复「未归类列表」
      title: this.activeGameId === UNGROUPED_GAME_ID ? '我的配置' : '我的配置 · 这个游戏',
      subtitle: `${this.gameSaved.length} 个`
    }) {
      Column({ space: 8 }) {
        if (this.gameSaved.length === 0) {
          EmptyTip(this.activeGameId === UNGROUPED_GAME_ID
            ? '没有未归类的配置'
            : '还没有我的配置')
        } else {
          ForEach(this.gameSaved, (meta: EditedMappingMeta) => {
            Row({ space: 6 }) {
              Row({ space: 4 }) {
                Column({ space: 3 }) {
                  Row({ space: 6 }) {
                    Text(meta.title.length > 0 ? meta.title : meta.name)
                      .fontSize($r('app.float.font_body'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (this.hub.isLocalMirrorName(meta.name)) {
                      Text('当前设备')
                        .fontSize($r('app.float.font_micro'))
                        .fontColor($r('app.color.brand_text'))
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .backgroundColor($r('app.color.brand_soft'))
                        .borderRadius($r('app.float.radius_pill'))
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Text(`${meta.controls} 个控件` +
                    (this.savedApplicable(meta) ? '' : ` · 不适用于当前 ${this.hubSnap.modelLabel}`))
                    .fontSize($r('app.float.font_caption'))
                    .fontColor(this.savedApplicable(meta) ? $r('app.color.text_tertiary') : $r('app.color.danger'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize($r('app.float.font_card_title'))
                  .fontColor([$r('app.color.text_tertiary')])
              }
              .layoutWeight(1)
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .alignItems(VerticalAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
              .focusable(true)
              .tabIndex(0)
              .onClick(() => {
                this.openSavedDetail(meta);
              })
              .accessibilityText(`查看我的配置 ${meta.title.length > 0 ? meta.title : meta.name} 的键位布局`)
              .accessibilityRole(AccessibilityRoleType.BUTTON)

              Text('编辑')
                .fontSize($r('app.float.font_body'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .padding({ left: 8, right: 8, top: 11, bottom: 11 })
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .enabled(!this.applying)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                .focusable(true)
                .tabIndex(0)
                .onClick(() => {
                  this.editSaved(meta);
                })
                .accessibilityText(`编辑我的配置 ${meta.title.length > 0 ? meta.title : meta.name}`)
                .accessibilityRole(AccessibilityRoleType.BUTTON)

              Text(this.applying ? '写入中' : (this.savedApplicable(meta) ? '写入' : '不适用'))
                .fontSize($r('app.float.font_body'))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.connected && this.savedApplicable(meta)
                  ? $r('app.color.brand_text') : $r('app.color.text_tertiary'))
                .padding({ left: 13, right: 13, top: 11, bottom: 11 })
                .backgroundColor(this.connected && this.savedApplicable(meta)
                  ? $r('app.color.brand_soft') : $r('app.color.neutral_soft'))
                .borderRadius($r('app.float.radius_button'))
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .enabled(!this.applying && this.savedApplicable(meta))
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                .focusable(true)
                .tabIndex(0)
                .onClick(() => {
                  this.askApplySaved(meta);
                })
                .accessibilityText(this.savedApplicable(meta)
                  ? `将我的配置 ${meta.title} 写入当前设备`
                  : `${meta.title} 不适用于当前设备`)
                .accessibilityRole(AccessibilityRoleType.BUTTON)
            }
            .width('100%')
            .padding({ left: 12, right: 8, top: 10, bottom: 10 })
            .constraintSize({ minHeight: 64 })
            .alignItems(VerticalAlign.Center)
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_card_sm'))
          }, (meta: EditedMappingMeta) => `${meta.name}-${meta.updatedAt}-${meta.game}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  gamePickerSheet(): void {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.overlay_scrim'))
        .onClick(() => {
          this.closeGamePicker();
        })

      Column() {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(36)
            .height(4)
            .backgroundColor($r('app.color.card_outline'))
            .borderRadius(2)
          Row() {
            Blank()
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize($r('app.float.font_section'))
                .fontColor([$r('app.color.text_secondary')])
            }
            .width($r('app.float.touch_min'))
            .height($r('app.float.touch_min'))
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
            .focusable(true)
            .tabIndex(0)
            .onClick(() => {
              this.closeGamePicker();
            })
            .accessibilityText('关闭所属游戏选择')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')
        }
        .width('100%')
        .height($r('app.float.touch_sm'))

        Text('更改所属游戏')
          .fontSize($r('app.float.font_card_title'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Text(`「${this.gamePickerConfigName}」只会出现在所属游戏的「我的配置」里。`)
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .lineHeight(18)
          .padding({ top: 4, bottom: 8 })

        Scroll() {
          Column({ space: 6 }) {
            ForEach(this.games, (g: CatalogGame) => {
              Row({ space: 8 }) {
                Text(g.name)
                  .fontSize($r('app.float.font_body'))
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                if (this.gamePickerCurrentId === g.id) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize($r('app.float.font_card_title'))
                    .fontColor([$r('app.color.brand_text')])
                }
              }
              .width('100%')
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .backgroundColor(this.gamePickerCurrentId === g.id
                ? $r('app.color.brand_soft') : $r('app.color.bg_card_alt'))
              .borderRadius($r('app.float.radius_card_sm'))
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
              .focusable(true)
              .tabIndex(0)
              .onClick(() => {
                this.pickGame(g);
              })
              .accessibilityText(`把此配置归到 ${g.name} 的我的配置`)
              .accessibilityRole(AccessibilityRoleType.BUTTON)
            }, (g: CatalogGame) => `gp-${g.id}`)

            Row({ space: 8 }) {
              Text('未归类（不绑定游戏）')
                .fontSize($r('app.float.font_body'))
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
              if (this.gamePickerCurrentId.length === 0) {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize($r('app.float.font_card_title'))
                  .fontColor([$r('app.color.brand_text')])
              }
            }
            .width('100%')
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor(this.gamePickerCurrentId.length === 0
              ? $r('app.color.brand_soft') : $r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_card_sm'))
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
            .focusable(true)
            .tabIndex(0)
            .onClick(() => {
              this.pickGame(null);
            })
            .accessibilityText('把此配置设为未归类，不绑定游戏')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 460 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .constraintSize({ maxWidth: 720, maxHeight: '90%' })
      .padding({
        left: 16 + this.sheetInsetLeft,
        right: 16 + this.sheetInsetRight,
        bottom: 16 + this.sheetInsetBottom
      })
      .backgroundColor($r('app.color.bg_page'))
      .borderRadius({ topLeft: 20, topRight: 20 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
  }

  /**
   * 「我的配置」（#82-2）：本地 EditStore 里的存档，每条旁带「应用」直达 0x2102 A 空间，
   * 不必先载入编辑器再「保存到外设」。
   */
  /** 「我的配置」某条记录是否适用于当前设备（未连接/未知型号时不拦） */
  private savedApplicable(meta: EditedMappingMeta): boolean {
    return DeviceCompat.isMappingApplicable(meta.deviceType, this.hubSnap);
  }

  private savedInapplicableText(meta: EditedMappingMeta): string {
    if (!this.hubSnap.connected || this.savedApplicable(meta)) {
      return '';
    }
    return DeviceCompat.mismatchText(meta.deviceType, this.hubSnap);
  }

  /** 打开本地配置详情：从 EditStore 读出控件，按「键名 + 功能」列出——「我的配置」也能看键位布局。 */
  private openSavedDetail(meta: EditedMappingMeta): void {
    if (this.blockWhileApplying()) {
      return;
    }
    let m: EditMapping | null = null;
    try {
      m = EditStore.load(meta.name);
    } catch (e) {
      AppLog.warn('ui', '读取本地配置失败', e);
    }
    if (m === null) {
      showToast(this.getUIContext(), '读取本地配置失败，可能已被删除', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const rows: Array<SavedKeyPreview> = [];
    if (m.direction !== null) {
      const r: SavedKeyPreview = new SavedKeyPreview();
      r.keyName = '方向盘'; r.typeName = '方向键'; rows.push(r);
    }
    if (m.mouse !== null) {
      const r: SavedKeyPreview = new SavedKeyPreview();
      r.keyName = '视角'; r.typeName = '鼠标'; rows.push(r);
    }
    for (let i = 0; i < m.motions.length; i++) {
      const r: SavedKeyPreview = new SavedKeyPreview();
      r.keyName = '摇杆'; r.typeName = '摇杆'; rows.push(r);
    }
    // 循环里不反复读 @State（Lint: hp-arkui-no-state-var-access-in-loop）。
    const devMode: boolean = this.developerMode;
    for (let i = 0; i < m.controls.length; i++) {
      const c = m.controls[i];
      const r: SavedKeyPreview = new SavedKeyPreview();
      r.keyName = PresetCodec.keyDisplayName(c.keyRaw);
      r.typeName = EditCodec.typeName(c.type);
      r.detail = devMode ? `${Math.round(c.x)}, ${Math.round(c.y)}` : '';
      rows.push(r);
    }
    this.savedDetailMeta = meta;
    this.savedDetailRows = rows;
    this.savedDetailVisible = true;
  }

  @Builder
  savedDetailSheet(): void {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.overlay_scrim'))
        .onClick(() => {
          this.savedDetailVisible = false;
        })

      Column() {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(36)
            .height(4)
            .backgroundColor($r('app.color.card_outline'))
            .borderRadius(2)
          Row() {
            Blank()
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize($r('app.float.font_section'))
                .fontColor([$r('app.color.text_secondary')])
            }
            .width($r('app.float.touch_min'))
            .height($r('app.float.touch_min'))
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
            .focusable(true)
            .tabIndex(0)
            .onClick(() => {
              this.savedDetailVisible = false;
            })
            .accessibilityText('关闭本地配置详情')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')
        }
        .width('100%')
        .height($r('app.float.touch_sm'))

        Scroll() {
          Column({ space: 12 }) {
            Text('我的配置 · 键位布局')
              .fontSize($r('app.float.font_card_title'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text(this.savedDetailMeta.title.length > 0 ? this.savedDetailMeta.title : this.savedDetailMeta.name)
              .fontSize($r('app.float.font_metric'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text(`${this.savedGameName(this.savedDetailMeta)} · ${this.savedDetailMeta.controls} 个按键` +
              (this.savedDetailRows.length > this.savedDetailMeta.controls ? '（另含方向盘 / 视角 / 摇杆）' : ''))
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            Row({ space: 8 }) {
              Text(`所属游戏：${this.savedGameName(this.savedDetailMeta)}`)
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.text_secondary'))
                .layoutWeight(1)
              Text('更改所属游戏')
                .fontSize($r('app.float.font_caption'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .padding({ left: 8, right: 4, top: 10, bottom: 10 })
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                .focusable(true)
                .tabIndex(0)
                .onClick(() => {
                  this.openGamePicker(this.savedDetailMeta);
                })
                .accessibilityText('更改此配置的所属游戏')
                .accessibilityRole(AccessibilityRoleType.BUTTON)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            if (this.savedInapplicableText(this.savedDetailMeta).length > 0) {
              Text(this.savedInapplicableText(this.savedDetailMeta))
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.danger'))
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .backgroundColor($r('app.color.danger_soft'))
                .borderRadius($r('app.float.radius_card_sm'))
            }

            Row({ space: 10 }) {
              UiButton({
                label: '编辑键位',
                kind: 1,
                showIcon: true,
                icon: $r('sys.symbol.slider_horizontal_2'),
                isEnabled: !this.applying,
                onTap: (): void => {
                  this.editSaved(this.savedDetailMeta);
                }
              })
                .layoutWeight(1)
              UiButton({
                label: this.savedApplicable(this.savedDetailMeta)
                  ? (this.hubSnap.isUsb() ? '发送到 USB 幽眼' : '写入键盘（推荐）')
                  : '不适用于当前设备',
                kind: 0,
                showIcon: true,
                icon: $r('sys.symbol.bolt'),
                isEnabled: this.savedApplicable(this.savedDetailMeta) && !this.applying,
                onTap: (): void => {
                  this.savedDetailVisible = false;
                  this.askApplySaved(this.savedDetailMeta);
                }
              })
                .layoutWeight(1)
            }
            .width('100%')

            UiButton({
              label: '分享方案',
              kind: 1,
              showIcon: true,
              icon: $r('sys.symbol.share'),
              isEnabled: !this.applying,
              onTap: (): void => {
                this.openSavedShare(this.savedDetailMeta);
              }
            })
              .width('100%')

            // #146：本地方案生命周期管理——重命名 / 复制为新配置 / 删除（三列等宽，最小触控 44vp 由 UiButton 保证）
            Row({ space: 8 }) {
              UiButton({
                label: '重命名',
                kind: 1,
                isEnabled: !this.applying,
                onTap: (): void => {
                  this.openRenameDialog(this.savedDetailMeta);
                }
              })
                .layoutWeight(1)
              UiButton({
                label: '复制为副本',
                kind: 1,
                isEnabled: !this.applying,
                onTap: (): void => {
                  this.openDuplicateDialog(this.savedDetailMeta);
                }
              })
                .layoutWeight(1)
              UiButton({
                label: '删除',
                kind: 2,
                showIcon: true,
                icon: $r('sys.symbol.trash'),
                isEnabled: !this.applying,
                onTap: (): void => {
                  this.confirmDeleteSaved(this.savedDetailMeta);
                }
              })
                .layoutWeight(1)
            }
            .width('100%')

            if (this.savedDetailRows.length === 0) {
              EmptyTip('这个本地配置里没有控件')
            } else {
              ForEach(this.savedDetailRows, (r: SavedKeyPreview, idx: number) => {
                Row({ space: 8 }) {
                  Text(r.keyName)
                    .fontSize($r('app.float.font_body'))
                    .fontColor($r('app.color.text_primary'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(r.typeName)
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_secondary'))
                  if (r.detail.length > 0) {
                    Text(r.detail)
                      .fontSize($r('app.float.font_caption'))
                      .fontColor($r('app.color.text_tertiary'))
                      .width(88)
                      .textAlign(TextAlign.End)
                  }
                }
                .width('100%')
                .padding({ top: 6, bottom: 6 })
              }, (r: SavedKeyPreview, idx: number) => `saved-${idx}-${r.keyName}-${r.typeName}`)
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 16 })
        .constraintSize({ maxHeight: 640 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .constraintSize({ maxWidth: 720, maxHeight: '90%' })
      .padding({
        left: this.sheetInsetLeft,
        right: this.sheetInsetRight,
        bottom: this.sheetInsetBottom
      })
      .backgroundColor($r('app.color.bg_page'))
      .borderRadius({ topLeft: 20, topRight: 20 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  detailCard(): void {
    SectionCard({}) {
      Column({ space: 12 }) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('方案详情')
              .fontSize($r('app.float.font_card_title'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            if (this.detailTitle.length > 0) {
              Text(this.detailTitle)
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.text_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          if (this.detailKeys.length > 0) {
            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.share'))
                .fontSize($r('app.float.font_section'))
                .fontColor([$r('app.color.brand_text')])
              Text('分享')
                .fontSize($r('app.float.font_body'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
            }
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .padding({ left: 8, right: 4 })
            .alignItems(VerticalAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
            .focusable(true)
            .tabIndex(0)
            .onClick(() => {
              this.openShare();
            })
            .accessibilityText('分享当前方案')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.loading) {
          LoadingRow('正在读取预置…')
        } else if (this.detailError.length > 0) {
          Text(this.detailError)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.danger'))
            .width('100%')
        } else if (this.detailKeys.length === 0) {
          EmptyTip('没有可用的内置预设')
        } else {
          if (this.detailWarning.length > 0) {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
                .fontSize($r('app.float.font_card_title'))
                .fontColor([$r('app.color.warning')])
              Text('导入提示：' + this.detailWarning)
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.text_secondary'))
                .lineHeight(18)
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.warning_soft'))
            .borderRadius($r('app.float.radius_card_sm'))
            .accessibilityText('导入提示：' + this.detailWarning)
          }
          // 把主要操作放在按键列表之前，避免用户先扫过长列表才找到「写入键盘」。
          UiButton({
            label: this.applying ? '正在写入键盘…'
              : (DeviceCompat.isMappingApplicable(this.detailDevice, this.hubSnap)
                ? (this.hubSnap.isUsb() ? '发送到 USB 幽眼' : '写入键盘（推荐）')
                : '不适用于当前设备'),
            kind: 0,
            showIcon: true,
            icon: $r('sys.symbol.bolt'),
            isEnabled: !this.applying && DeviceCompat.isMappingApplicable(this.detailDevice, this.hubSnap),
            onTap: (): void => {
              this.askApplyDetail();
            }
          })

          Row({ space: 10 }) {
            UiButton({
              label: '复制并微调',
              kind: 1,
              showIcon: true,
              icon: $r('sys.symbol.slider_horizontal_2'),
              isEnabled: !this.applying,
              onTap: (): void => {
                this.addToMyConfigs(true);
              }
            })
              .layoutWeight(1)
            UiButton({
              label: '分享方案',
              kind: 1,
              showIcon: true,
              icon: $r('sys.symbol.share'),
              isEnabled: !this.applying,
              onTap: (): void => {
                this.openShare();
              }
            })
              .layoutWeight(1)
          }
          .width('100%')

          Text('官方预设只读，不能直接编辑。点「复制并微调」会先把它复制到「我的配置」，' +
            '之后修改和保存的只是你的副本，不会改动官方方案。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.brand_text'))
            .lineHeight(18)
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.brand_soft'))
            .borderRadius($r('app.float.radius_card_sm'))

          Text(this.hubSnap.isUsb()
            ? 'USB 写入会覆盖设备当前映射，无回读校验；发送成功后会自动保存本地副本，方便下次微调。分享不会改动设备。'
            : '写入会覆盖键盘的「配置 1（常用 / 自动）」，写前确认并自动备份；分享不会改动键盘。')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .lineHeight(18)
            .width('100%')

          Text(this.metaLine())
            .fontSize($r('app.float.font_body'))
            .fontColor($r('app.color.text_secondary'))
            .lineHeight(21)
            .width('100%')
          // #146：官方预置的「屏幕比例匹配度提示」——按当前手机屏幕比例（XyPresetBridge.ratioOfScreen 同口径）
          // 对比方案标注的 ratio；不匹配时只提示「需进编辑器微调」，不阻断写入。
          Text(this.ratioMatchHint())
            .fontSize($r('app.float.font_caption'))
            .fontColor(this.ratioMatchLevel() === PresetPage.RATIO_LEVEL_MISMATCH
              ? $r('app.color.warning') : $r('app.color.text_secondary'))
            .lineHeight(18)
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor(this.ratioMatchLevel() === PresetPage.RATIO_LEVEL_MISMATCH
              ? $r('app.color.warning_soft') : $r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_card_sm'))
          if (DeviceCompat.mismatchText(this.detailDevice, this.hubSnap).length > 0) {
            Text(DeviceCompat.mismatchText(this.detailDevice, this.hubSnap))
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.danger'))
              .lineHeight(18)
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .backgroundColor($r('app.color.danger_soft'))
              .borderRadius($r('app.float.radius_card_sm'))
          }
          if (this.developerMode) {
            InfoRow({ label: '游戏包名', value: this.detailGame.length > 0 ? this.detailGame : '-' })
            InfoRow({ label: '型号号段', value: `${this.detailDevice}` })
            InfoRow({ label: '虚拟坐标系', value: `${MappingConst.VIRTUAL_WIDTH} × ${MappingConst.VIRTUAL_HEIGHT}` })
          }

          Divider().color($r('app.color.divider'))
          Column({ space: 2 }) {
            ForEach(this.visibleDetailKeys(), (k: MappingKey) => {
              Row({ space: 8 }) {
                // #id / type N / x,y 是技术细节，只在专业模式显示；默认只留「键名」
                if (this.developerMode) {
                  Text(`#${k.id}`)
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_tertiary'))
                    .width(36)
                }
                Text(PresetCodec.keyDisplayName(k.keyRaw))
                  .fontSize($r('app.float.font_body'))
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                // #146：与「我的配置」详情一致，每个按键都标注功能类型（按下抬起 / 按键宏 / 连点…）
                Text(EditCodec.typeName(k.type))
                  .fontSize($r('app.float.font_caption'))
                  .fontColor($r('app.color.text_secondary'))
                if (this.developerMode) {
                  Text(`type ${k.type}`)
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_tertiary'))
                    .width(52)
                  Text(`${k.x},${k.y}`)
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_secondary'))
                    .width(88)
                    .textAlign(TextAlign.End)
                }
              }
              .width('100%')
              .padding({ top: 6, bottom: 6 })
            }, (k: MappingKey, idx: number) => `${idx}-${k.id}-${k.keyRaw}`)
          }
          .width('100%')
          if (this.detailKeys.length > PresetPage.DETAIL_KEY_PREVIEW) {
            Text(this.detailExpanded ? '收起按键列表' : `展开全部 ${this.detailKeys.length} 个按键`)
              .fontSize($r('app.float.font_body'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
              .constraintSize({ minHeight: $r('app.float.touch_sm') })
              .padding({ top: 10, bottom: 10 })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
              .focusable(true)
              .tabIndex(0)
              .onClick(() => {
                this.detailExpanded = !this.detailExpanded;
              })
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .accessibilityText(this.detailExpanded ? '收起按键列表' : `展开全部 ${this.detailKeys.length} 个按键`)
          }
        }
      }
      .width('100%')
    }
  }

  @Builder
  detailSheet(): void {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.overlay_scrim'))
        .onClick(() => {
          this.detailSheetVisible = false;
        })

      Column() {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(36)
            .height(4)
            .backgroundColor($r('app.color.card_outline'))
            .borderRadius(2)
          Row() {
            Blank()
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize($r('app.float.font_section'))
                .fontColor([$r('app.color.text_secondary')])
            }
            .width($r('app.float.touch_min'))
            .height($r('app.float.touch_min'))
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
            .focusable(true)
            .tabIndex(0)
            .onClick(() => {
              this.detailSheetVisible = false;
            })
            .accessibilityText('关闭方案详情')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')
        }
        .width('100%')
        .height($r('app.float.touch_sm'))

        Scroll() {
          this.detailCard()
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 16 })
        .constraintSize({ maxHeight: 640 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .constraintSize({ maxWidth: 720, maxHeight: '90%' })
      .padding({
        left: this.sheetInsetLeft,
        right: this.sheetInsetRight,
        bottom: this.sheetInsetBottom
      })
      .backgroundColor($r('app.color.bg_page'))
      .borderRadius({ topLeft: 20, topRight: 20, bottomLeft: 0, bottomRight: 0 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  receiveOverlay(): void {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.overlay_scrim'))
        .onClick(() => {
          this.receiveVisible = false;
        })

      Column() {
        Row() {
          Blank()
          Column()
            .width(36)
            .height(4)
            .backgroundColor($r('app.color.card_outline'))
            .borderRadius(2)
          Blank()
        }
        .width('100%')
        .padding({ top: 8, bottom: 8 })

        Row({ space: 12 }) {
          Column({ space: 4 }) {
            Text('导入 / 接收配置')
              .fontSize($r('app.float.font_section'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text('粘贴文本、选择文件，或导入好友发来的方案')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_secondary'))
              .lineHeight(18)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize($r('app.float.font_section'))
              .fontColor([$r('app.color.text_secondary')])
          }
          .width($r('app.float.touch_min'))
          .height($r('app.float.touch_min'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
          .focusable(true)
          .tabIndex(0)
          .onClick(() => {
            this.receiveVisible = false;
          })
          .accessibilityText('关闭导入面板')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
        }
        .width('100%')

        Scroll() {
          Column({ space: 10 }) {
            TextArea({
              text: this.importText,
              placeholder: '在这里粘贴分享文本、.d 原文或 JSON'
            })
              .width('100%')
              .height(112)
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_tertiary'))
              .backgroundColor($r('app.color.bg_card_alt'))
              .borderRadius($r('app.float.radius_card_sm'))
              .onChange((v: string) => {
                this.importSeq += 1;
                this.importText = v;
              })

            Text('长按输入框粘贴剪贴板内容；也可以选择 .d / .json / .txt 文件。')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
              .lineHeight(18)

            Row({ space: 10 }) {
              UiButton({
                label: '从文件导入',
                kind: 1,
                showIcon: true,
                icon: $r('sys.symbol.folder'),
                onTap: (): void => {
                  this.importFromFile();
                }
              })
                .layoutWeight(1)
              UiButton({
                label: '清空',
                kind: 1,
                onTap: (): void => {
                  this.importSeq += 1;
                  this.importText = '';
                  this.importResult = '';
                }
              })
                .layoutWeight(1)
            }
            .width('100%')

            UiButton({
              label: '识别并查看',
              kind: 0,
              showIcon: true,
              icon: $r('sys.symbol.checkmark'),
              onTap: (): void => {
                this.identifyImport();
              }
            })

            if (this.importResult.length > 0) {
              Row({ space: 8 }) {
                SymbolGlyph($r('sys.symbol.info_circle'))
                  .fontSize($r('app.float.font_card_title'))
                  .fontColor([$r('app.color.text_secondary')])
                Text(this.importResult)
                  .fontSize($r('app.float.font_caption'))
                  .fontColor($r('app.color.text_secondary'))
                  .lineHeight(18)
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.bg_card_alt'))
              .borderRadius($r('app.float.radius_card_sm'))
            }

            Text('支持与安卓原版格式一致的 .d 文本与通用 JSON。原版 Android / iOS 的二维码、口令分享走登录后的官方云服务，本应用不伪造；本应用导出的文本或 .d 文件可在这里接收。')
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .lineHeight(18)
              .width('100%')
              .padding({ top: 4, bottom: 6 })
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 430 })
        .scrollBar(BarState.Off)
        .margin({ top: 8 })
      }
      .width('100%')
      .constraintSize({ maxWidth: 720, maxHeight: '88%' })
      .padding({
        left: 16 + this.sheetInsetLeft,
        right: 16 + this.sheetInsetRight,
        bottom: 16 + this.sheetInsetBottom
      })
      .backgroundColor($r('app.color.bg_card'))
      .borderRadius({ topLeft: 20, topRight: 20, bottomLeft: 0, bottomRight: 0 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
  }

  /**
   * #82-2：一键应用的前置链路 —— 确认 → 编码 → 写前备份 → 0x2102 写 A 空间 → 回读校验。
   * 依据：EditorPage.doWrite 的同一套写入链路（EditCodec.toXy → XiaoyaoCodec.encode →
   * HjSession.writeDeviceConfig），这里只把入口从编辑器前移到预置/我的配置列表。
   */

  /** 当前屏幕短边（px），与 EditorPage.screenMin 同口径；读取失败回退默认值 */
  private screenMin(): number {
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      return Math.min(d.width, d.height);
    } catch (e) {
      AppLog.warn('ui', '读取屏幕尺寸失败，按默认短边编码', e);
      return EditConst.SCREEN_MIN_DEFAULT;
    }
  }

  /** 当前屏幕比例档位（与 EditorPage.currentRatio 同口径，用于预置选行） */
  private currentRatio(): string {
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      return XyPresetBridge.ratioOfScreen(d.width, d.height);
    } catch (e) {
      return EditConst.RATIO_DEFAULT;
    }
  }

  /** 写入前把「当前连接设备」的真实画像同步到映射副本（与 EditorPage.syncDeviceProfile 同口径） */
  private syncDeviceProfile(m: EditMapping): void {
    const p: EditMapping = this.hub.profileForWrite(m, XyConst.SLOT_A, this.screenMin());
    m.deviceType = p.deviceType;
    m.firmwareMajor = p.firmwareMajor;
    m.firmwareMinor = p.firmwareMinor;
    m.firmwareGit = p.firmwareGit;
    m.strategyCode = p.strategyCode;
    m.slot = XyConst.SLOT_A;
    m.screenMin = this.screenMin();
  }

  /**
   * 连接/写前预检：未连接明确提示先连接；已连接但不可写（USB 固件未读到 / BLE 未就绪 / K5 等能力门禁）
   * 时也在弹确认框前拦住（#133 ③，对齐 `EditorPage.ets:3994-3999` 已用的 `hub.writeBlockedReason()`）。
   */
  private canApplyNow(): boolean {
    if (this.applying) {
      return false;
    }
    if (!this.hubSnap.connected) {
      showToast(this.getUIContext(), '请先连接键盘，再应用到外设', AppConst.TOAST_DEFAULT_MS);
      return false;
    }
    const blocked: string = this.hub.writeBlockedReason();
    if (blocked.length > 0) {
      showToast(this.getUIContext(), `无法应用：${blocked}`, AppConst.TOAST_LONG_MS);
      return false;
    }
    return true;
  }

  /** 把 MappingPreset 物化为可写入的 EditMapping（走编辑器同一条 fromPresetText 链路） */
  private presetToMapping(preset: MappingPreset): EditMapping | null {
    const deviceType: number = this.hubSnap.type >= 0 ? this.hubSnap.type : preset.device;
    const mapping: EditMapping = EditCodec.fromPresetText(PresetCodec.serialize(preset), 0,
      XyConst.SLOT_A, deviceType, this.currentRatio());
    if (EditCodec.lastPresetError.length > 0) {
      showToast(this.getUIContext(), `预置解析失败：${EditCodec.lastPresetError}`, AppConst.TOAST_LONG_MS);
      return null;
    }
    if (mapping.controls.length === 0) {
      showToast(this.getUIContext(), '该预置没有可用键位，无法应用', AppConst.TOAST_DEFAULT_MS);
      return null;
    }
    // 所属游戏（包名）随副本/自动本地副本一起落盘：我的配置按游戏归属、截图跟游戏走都靠它。
    mapping.game = this.canonicalGamePackage(preset.game);
    this.syncDeviceProfile(mapping);
    return mapping;
  }

  /** 预置在界面上的显示名（也用于 last_applied_preset）：游戏中文名 · 标题（比例） */
  private static metaLabel(meta: PresetMeta): string {
    const title: string = meta.title.length > 0 ? meta.title : meta.name;
    const gameName: string = meta.gameName.length > 0 ? meta.gameName : meta.game;
    return PresetPage.applyLabel(title, gameName, meta.ratio);
  }

  /**
   * 统一的「应用/写入」记录标签格式（#133 ⑤）：`游戏 · 标题（比例）`。
   * 行内写入（官方预设列表）、详情页写入、我的配置写入此前各用一套拼法，
   * 首页「上次由本应用写入」直接原样展示 → 同一份方案从不同入口写入显示不同标签。统一走这里。
   */
  private static applyLabel(title: string, gameName: string, ratio: string): string {
    const base: string = gameName.length > 0 ? `${gameName} · ${title}` : title;
    return ratio.length > 0 ? `${base}（${ratio}）` : base;
  }

  /** 预置里的 device 是安卓型号号段（3=King 系 / 6=K3 系），转成玩家看得懂的型号名 */
  private static deviceLabel(device: number): string {
    return DeviceCompat.typeLabel(device);
  }

  /**
   * 展示用配置源地址：query/fragment 里可能带 token（如 `?token=xxx`），不能在页面明文展示
   * （#133 ①）。只保留 `scheme://host/path`，查询串/片段一律替换为 `?***`。
   */
  private static maskSourceUrl(url: string): string {
    if (url.length === 0) {
      return url;
    }
    const qAt: number = url.indexOf('?');
    const hAt: number = url.indexOf('#');
    let cut: number = -1;
    if (qAt >= 0 && hAt >= 0) {
      cut = Math.min(qAt, hAt);
    } else if (qAt >= 0) {
      cut = qAt;
    } else if (hAt >= 0) {
      cut = hAt;
    }
    if (cut < 0) {
      return url;
    }
    return `${url.substring(0, cut)}?***`;
  }

  private askApplyMeta(meta: PresetMeta): void {
    if (meta === null || meta === undefined || !this.canApplyNow()) {
      return;
    }
    this.loadMetaPreset(meta).then((r: PresetParseResult): void => {
      if (!r.ok) {
        showToast(this.getUIContext(), `预置读取失败：${r.error}`, AppConst.TOAST_LONG_MS);
        return;
      }
      // #133 ⑦：行内「写入」只靠渲染层分组/禁用筛选过，事件层再复核一次 applicability（对齐 askApplyDetail）。
      if (!DeviceCompat.isMappingApplicable(r.preset.device, this.hubSnap)) {
        showToast(this.getUIContext(),
          DeviceCompat.mismatchText(r.preset.device, this.hubSnap) + '；请先切换设备或先「复制并微调」再保存',
          AppConst.TOAST_LONG_MS);
        return;
      }
      const mapping: EditMapping | null = this.presetToMapping(r.preset);
      if (mapping !== null) {
        this.confirmApply(mapping, PresetPage.metaLabel(meta), r.preset.ratio, r.preset.device);
      }
    }).catch((e: BusinessError): void => {
      AppLog.warn('ui', `应用预置前读取失败：${e.code}`, e);
      showToast(this.getUIContext(), `预置读取失败：${e.code} ${e.message}`, AppConst.TOAST_LONG_MS);
    });
  }

  private askApplyDetail(): void {
    if (!this.canApplyNow()) {
      return;
    }
    if (!DeviceCompat.isMappingApplicable(this.detailDevice, this.hubSnap)) {
      showToast(this.getUIContext(),
        DeviceCompat.mismatchText(this.detailDevice, this.hubSnap) + '；请先切换设备或先「复制并微调」再保存', AppConst.TOAST_LONG_MS);
      return;
    }
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '当前没有可应用的方案', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const preset: MappingPreset = this.currentPreset();
    const mapping: EditMapping | null = this.presetToMapping(preset);
    if (mapping !== null) {
      const label: string = PresetPage.applyLabel(
        this.detailTitle.length > 0 ? this.detailTitle : '当前方案',
        this.detailGameName.length > 0 ? this.detailGameName : this.detailGame, this.detailRatio);
      this.confirmApply(mapping, label, this.detailRatio,
        this.detailDevice);
    }
  }

  private askApplySaved(meta: EditedMappingMeta): void {
    if (!this.canApplyNow()) {
      return;
    }
    const mapping: EditMapping | null = EditStore.load(meta.name);
    if (mapping === null) {
      showToast(this.getUIContext(), '读取本地配置失败，可能已被删除', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const sourceDevice: number = meta.deviceType;
    // #133 ⑦：我的配置行内写入同样补事件层 applicability 复核。
    if (!DeviceCompat.isMappingApplicable(sourceDevice, this.hubSnap)) {
      showToast(this.getUIContext(),
        DeviceCompat.mismatchText(sourceDevice, this.hubSnap) + '；请先切换设备或先「复制并微调」再保存',
        AppConst.TOAST_LONG_MS);
      return;
    }
    this.syncDeviceProfile(mapping);
    const label: string = PresetPage.applyLabel(
      meta.title.length > 0 ? meta.title : meta.name, this.savedGameName(meta), mapping.ratio);
    this.confirmApply(mapping, label, mapping.ratio, sourceDevice);
  }

  /** 官方/导入方案只读：复制为「我的配置」副本（不改设备、不改官方；副本才可编辑）。 */
  /**
   * 把当前详情方案（官方/导入，只读）复制为「我的配置」的一份可编辑副本。
   * openEditor=true：复制后直接进编辑器改副本（官方预设唯一编辑入口）。
   */
  private addToMyConfigs(openEditor: boolean = false): void {
    if (this.blockWhileApplying()) {
      return;
    }
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '当前没有可保存的方案', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const preset: MappingPreset = this.currentPreset();
    const mapping: EditMapping | null = this.presetToMapping(preset);
    if (mapping === null) {
      return;
    }
    const base: string = (this.detailTitle.length > 0 ? this.detailTitle : '官方预设') + ' · 副本';
    const name: string = this.uniqueSavedName(base);
    mapping.title = name;
    mapping.desc = '复制自官方预设（原方案只读；改动只影响这份我的配置）';
    // docs/35 §5.1：添加到我的配置时保留「来源机型段」，不要写成当前连接型号（否则会被误判为当前设备适用）。
    mapping.deviceType = preset.device;
    // 所属游戏；未带 game 的旧预置/导入保持空 → 进「未归类我的配置」
    mapping.game = this.canonicalGamePackage(preset.game);
    const ok: boolean = EditStore.save(name, mapping);
    if (!ok) {
      showToast(this.getUIContext(), '复制到我的配置失败，请检查存储空间后重试', AppConst.TOAST_LONG_MS);
      return;
    }
    this.loadSaved();
    this.applyFilter();
    if (openEditor) {
      this.detailSheetVisible = false;
      AppStorage.setOrCreate<string>('editor.pendingSavedName', name);
      if (this.pathStack !== undefined) {
        this.pathStack.pushPath({ name: RouteName.EDITOR });
        showToast(this.getUIContext(), `已复制到我的配置：${name} · 正在打开编辑器`, AppConst.TOAST_LONG_MS);
      } else {
        showToast(this.getUIContext(), `已复制到我的配置：${name}（未能打开编辑器）`, AppConst.TOAST_LONG_MS);
      }
    } else {
      showToast(this.getUIContext(), `已复制到我的配置：${name}`, AppConst.TOAST_LONG_MS);
    }
  }

  /** 生成不与现有存档冲突的合法名字（最多尝试 100 个后缀；不改动已有存档） */
  private uniqueSavedName(base: string): string {
    let clean: string = PresetPage.safeFileName(base).substring(0, 40);
    if (clean.length === 0 || EditStore.nameError(clean).length > 0) {
      clean = '推荐配置';
    }
    const existing: Array<EditedMappingMeta> = EditStore.list();
    let candidate: string = clean;
    let n: number = 2;
    // 每轮先检查当前候选再生成下一个：旧循环在第 100 次候选生成后直接返回，会覆盖已有的（99）存档。
    for (let tries: number = 0; tries < 100; tries++) {
      let hit: boolean = false;
      for (let i = 0; i < existing.length; i++) {
        if (existing[i].name === candidate) {
          hit = true;
          break;
        }
      }
      if (!hit) {
        return candidate;
      }
      const suffix: string = `（${n}）`;
      candidate = clean.substring(0, Math.max(1, 40 - suffix.length)) + suffix;
      n++;
    }
    const fallbackSuffix: string = `（${Date.now() % 1000000}）`;
    return clean.substring(0, Math.max(1, 40 - fallbackSuffix.length)) + fallbackSuffix;
  }

  /**
   * 覆盖设备当前映射前必须确认（#82 红线：不允许没确认就覆盖用户 A 空间）。
   * 统一走 DeviceHub 的校验与写入；USB 无回读 → 文案不再说“校验一致”，改为提示会保存本地副本。
   */
  private confirmApply(mapping: EditMapping, label: string, ratio: string = '', sourceDevice: number = 0): void {
    const issues: Array<string> = this.hub.validateMapping(mapping);
    if (issues.length > 0) {
      showToast(this.getUIContext(), `无法应用：${issues[0]}`, AppConst.TOAST_LONG_MS);
      return;
    }
    // iOS F4：分辨率/比例不匹配时确认框多一句提醒（不阻断，玩家仍可继续）
    const curRatio: string = this.currentRatio();
    const ratioNote: string = ratio.length > 0 && ratio !== curRatio
      ? `\n注意：该配置与当前手机分辨率不匹配（配置按 ${ratio} 制作，当前屏幕为 ${curRatio}）。` +
        '应用后需要自行调整按键位置。'
      : '';
    const mismatch: string = DeviceCompat.mismatchText(sourceDevice, this.hubSnap);
    const mismatchNote: string = mismatch.length > 0 ? `\n注意：${mismatch}。` : '';
    const usb: boolean = this.hubSnap.isUsb();
    const model: string = this.hubSnap.modelLabel.length > 0 ? this.hubSnap.modelLabel : 'USB 幽眼';
    const message: string = usb
      ? `将把「${label}」（${mapping.controls.length} 个按键）发送到 ${model}。\n\n` +
        'USB 写入没有回读校验（无 ACK），发送成功只代表已发送到设备，是否生效请到游戏里验证；' +
        '发送成功后会自动在「我的配置」保存一份本地副本，方便下次微调。' + ratioNote + mismatchNote + '\n是否继续？'
      : `将把「${label}」（${mapping.controls.length} 个按键）写入键盘` +
        `${PresetPage.APPLY_SPACE_LABEL}，覆盖当前映射。` + ratioNote + mismatchNote + '是否继续？';
    // #107：固化确认框目标；确认后若设备切换/掉线，writeMapping 会中止而不是写到另一台设备。
    const targetToken: string = this.hub.currentTargetToken();
    try {
      this.getUIContext().showAlertDialog({
        title: usb ? '发送到 USB 幽眼' : '写入键盘',
        message: message,
        // #169：覆盖写入是破坏性动作 → 取消放 primary 并默认聚焦，写入放 secondary（危险色）。
        primaryButton: {
          value: '取消',
          defaultFocus: true,
          action: (): void => {
          }
        },
        secondaryButton: {
          value: usb ? '覆盖并发送' : '覆盖并写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doApply(mapping, label, targetToken);
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '一键应用确认弹窗打开失败', e);
    }
  }

  private async doApply(mapping: EditMapping, label: string, expectedTarget: string = ''): Promise<void> {
    if (this.applying) {
      return;
    }
    if (!this.hubSnap.connected) {
      showToast(this.getUIContext(), '请先连接键盘，再应用到外设', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    this.applying = true;
    try {
      // 确认期间设备画像/连接可能变化：写入前按最新快照再同步一次并复校验
      this.syncDeviceProfile(mapping);
      const issues: Array<string> = this.hub.validateMapping(mapping);
      if (issues.length > 0) {
        showToast(this.getUIContext(), `无法应用：${issues[0]}`, AppConst.TOAST_LONG_MS);
        return;
      }
      // 与 EditorPage.doWrite 同口径：写前把宏库顺序整理成槽位顺序（不改任何字节）
      MacroStore.normalizeLibraryOrder(mapping, this.hubSnap.capability.macroSlotLimit);
      const opts: DeviceWriteOptions = new DeviceWriteOptions();
      opts.slot = XyConst.SLOT_A;
      opts.screenMin = this.screenMin();
      opts.targetToken = expectedTarget;
      const result: DeviceWriteResult = await this.hub.writeMapping(mapping, opts);
      if (!result.ok) {
        if (result.message.length > 0) {
          showToast(this.getUIContext(), result.message, AppConst.TOAST_LONG_MS);
        }
        return;
      }
      showToast(this.getUIContext(), result.message, AppConst.TOAST_LONG_MS);
      this.rememberApplied(label);
      // USB D4 写成功会生成/更新本地副本 → 刷新「我的配置」。
      // #93：二级页渲染的是 gameSaved / ungroupedCount（applyFilter 派生），只 loadSaved 不刷新。
      this.loadSaved();
      this.applyFilter();
      // #146：写入成功后，尽力而为地提供「立即打开游戏」快捷入口（不阻塞，查不到就不显示）。
      this.offerGameLaunch(mapping.game);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('xy', `预置页写入异常：code=${err.code} message=${err.message}`, e);
      showToast(this.getUIContext(), `应用失败：${err.code} ${err.message}`, AppConst.TOAST_LONG_MS);
    } finally {
      this.applying = false;
    }
  }

  /**
   * 记录上次成功应用的预置名：AppStorage 的同名键供首页即时展示（r5-home 的
   * `PersistentStorage.persistProp('last_applied_preset', '')` 会接住），SettingsStore 供重启兜底。
   */
  private rememberApplied(label: string): void {
    // #94：按设备维度（BLE deviceId / USB type_serial）记录，避免 K3 与 D4 互相串显。
    this.hub.rememberAppliedPlan(label);
  }

  // ───────────────────────── #146：关联游戏「一键直达开玩」（尽力而为，不编造成功） ─────────────────────────

  /**
   * 写入成功后，按 `games.json` 的 `hosBundles`（鸿蒙包名，当前因无一手来源而留空，见 catalog/README §1）
   * 逐个用 `bundleManager.getBundleInfo` 查询是否已安装（`ohos.permission.GET_BUNDLE_INFO`，normal 级、
   * 系统自动授权，无需运行时弹窗）；查到第一个已安装的包才弹出「立即打开」确认框，查不到/`hosBundles`
   * 为空则什么都不做——不伪造一个点了也跳不过去的按钮。
   */
  private offerGameLaunch(androidPackage: string): void {
    const game: CatalogGame | null = CatalogModel.findGameByPackage(this.games, androidPackage);
    if (game === null || game.hosBundles.length === 0) {
      return;
    }
    this.findInstalledHosBundle(game.hosBundles).then((bundle: string): void => {
      if (bundle.length === 0) {
        return;
      }
      this.promptGameLaunch(game.name, bundle);
    }).catch((e: Object): void => {
      AppLog.warn('ui', '查询游戏是否已安装失败（不影响写入结果）', e);
    });
  }

  /** 依次查询 hosBundles，返回第一个已安装的包名；都查不到（或查询异常）返回空串。 */
  private async findInstalledHosBundle(hosBundles: Array<string>): Promise<string> {
    for (let i = 0; i < hosBundles.length; i++) {
      const bundle: string = hosBundles[i];
      if (bundle.length === 0) {
        continue;
      }
      try {
        // 只查自己应用之外的指定包名信息；GET_BUNDLE_INFO_DEFAULT 足够判断「存在且未被禁用」。
        await bundleManager.getBundleInfo(bundle, bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
        return bundle;
      } catch (e) {
        // 17700001 = 未安装该包；其余错误也按「查不到」处理，不中断后续候选包名的查询。
        continue;
      }
    }
    return '';
  }

  private promptGameLaunch(gameName: string, bundle: string): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '写入成功',
        message: `检测到已安装《${gameName}》，是否现在打开？`,
        primaryButton: {
          value: `打开《${gameName}》`,
          action: (): void => {
            this.launchGame(gameName, bundle);
          }
        },
        secondaryButton: {
          value: '稍后自己切换',
          action: (): void => {
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '「立即打开游戏」确认弹窗打开失败', e);
    }
  }

  /**
   * 隐式 Want 跳转：`bundleName` + `ohos.want.action.home` + `entity.system.home`——这是鸿蒙应用声明
   * 「桌面图标可启动」主入口的标准 skill（与本应用 module.json5 里 EntryAbility 的 skills 同一规则），
   * 不需要已知对方 abilityName，也不需要 GET_BUNDLE_INFO_PRIVILEGED 等特权权限。
   * 跳转失败（未找到匹配 ability / 系统拒绝等）只提示降级为手动切换，不假装成功。
   */
  private launchGame(gameName: string, bundle: string): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = {
        bundleName: bundle,
        action: 'ohos.want.action.home',
        entities: ['entity.system.home']
      };
      ctx.startAbility(want).then((): void => {
        showToast(this.getUIContext(), `正在打开《${gameName}》`, AppConst.TOAST_DEFAULT_MS);
      }).catch((e: Object): void => {
        const err: BusinessError = e as BusinessError;
        AppLog.warn('ui', `打开游戏失败：code=${err.code} message=${err.message}`, e);
        showToast(this.getUIContext(), `无法自动打开《${gameName}》，请手动切换到游戏`, AppConst.TOAST_LONG_MS);
      });
    } catch (e) {
      AppLog.warn('ui', '打开游戏异常', e);
      showToast(this.getUIContext(), `无法自动打开《${gameName}》，请手动切换到游戏`, AppConst.TOAST_LONG_MS);
    }
  }

  // ------------------------------------------------------------ #84 在线目录

  /** 手动检查在线配置更新：不阻塞主流程；失败/离线 → 继续用旧缓存 + 内置库 */
  private async checkOnline(): Promise<void> {
    if (this.syncing) {
      return;
    }
    const token: CatalogSyncCancel = new CatalogSyncCancel();
    this.syncCancel = token;
    this.syncing = true;
    this.syncStatus = '正在检查在线配置（最长约 60 秒，可点「取消检查」）…';
    try {
      const r: CatalogSyncResult = await CatalogSync.sync(this.filesDir(), SettingsStore.getCatalogUrl(), token);
      if (r.cancelled) {
        this.syncStatus = '已取消在线检查';
      } else if (r.updated) {
        const at: string = PresetPage.nowText();
        SettingsStore.setCatalogSyncedAt(at);
        SettingsStore.setCatalogSyncedVersion(r.updatedAt);
        this.lastSyncText = `上次同步：${at}`;
        // #133 ⑨：透出本次实际命中的源（自定义源失败回退内置源时不再「静默」；含 token 的源先掩码）。
        const from: string = r.source.length > 0 ? ` · 来源 ${PresetPage.maskSourceUrl(r.source)}` : '';
        this.syncStatus = (r.message.length > 0 ? r.message : `更新成功 ${r.presetCount} 项`) + from;
        await this.loadList();
      } else if (r.ok) {
        const from: string = r.source.length > 0 ? ` · 来源 ${PresetPage.maskSourceUrl(r.source)}` : '';
        this.syncStatus = (r.message.length > 0 ? r.message : '已是最新') + from;
      } else {
        // 失败时页面仍合并着在线缓存（可能来自以前成功的同步），不能说成「离线用内置库」。
        // CatalogSyncResult.message 现在带具体原因（离线/域名/HTTP/校验失败/超时不同），透出给用户。
        this.syncStatus = PresetPage.syncFailText(r.message, await this.hasCachedOnlinePresets());
      }
    } catch (e) {
      AppLog.warn('ui', '检查在线配置更新异常', e);
      this.syncStatus = PresetPage.syncFailText('同步异常', await this.hasCachedOnlinePresets());
    }
    if (this.syncCancel === token) {
      this.syncCancel = null;
    }
    this.syncing = false;
  }

  /** 取消正在进行的在线检查（只中止本次同步，不改缓存；下一轮仍可重试） */
  private cancelOnlineCheck(): void {
    if (this.syncCancel === null) {
      return;
    }
    this.syncCancel.cancel();
    this.syncStatus = '正在取消在线检查…';
  }

  /** 本地是否已有可用的在线缓存（决定失败文案是「已缓存配置与内置库」还是「内置库」） */
  private async hasCachedOnlinePresets(): Promise<boolean> {
    try {
      return (await CatalogSync.listCachedPresetsAsync(this.filesDir())).length > 0;
    } catch (e) {
      AppLog.warn('ui', '读取在线缓存列表失败', e);
      return false;
    }
  }

  private static syncFailText(reason: string, hasCache: boolean): string {
    const base: string = hasCache ? '在线更新失败，继续使用已缓存配置与内置库'
      : '在线更新失败，继续使用内置库';
    return reason.length > 0 ? `${base}（${reason}）` : base;
  }

  /** 保存自定义配置源（空串 = 清空，只用内置源） */
  private async saveSource(): Promise<void> {
    if (this.syncing) {
      showToast(this.getUIContext(), '正在检查在线配置，请稍候再修改配置源', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const raw: string = this.sourceDraft.trim();
    if (raw.length === 0) {
      this.clearSource();
      return;
    }
    if (!CatalogSync.isValidSourceUrl(raw)) {
      showToast(this.getUIContext(),
        '配置源需为 https:// 公网地址（不支持 http、localhost、内网 IP 或含账号密码）', AppConst.TOAST_LONG_MS);
      return;
    }
    // #133 ①：查询串/片段（常见于 ?token=）会被直接拼上 `/index.json` 而必然失败，
    // 且 token 易在界面泄露；这里直接拒绝并说明（同步层只接受纯目录地址）。
    if (raw.indexOf('?') >= 0 || raw.indexOf('#') >= 0) {
      showToast(this.getUIContext(),
        '配置源地址不能带 ? 查询参数或 # 片段，只填到 catalog 目录路径即可', AppConst.TOAST_LONG_MS);
      return;
    }
    const normalized: string = CatalogSync.normalizeSourceUrl(raw);
    // #133 ①：`https:///` 之类的畸形输入能通过 isValidSourceUrl 的宽松正则，但归一化后会被判空
    // （CatalogSync.normalizeSourceUrl 内部口径，ENG 作用域不改）；此时不能提示「已保存」，否则等于
    // 无声清空了配置源。
    if (normalized.length === 0) {
      showToast(this.getUIContext(), '配置源地址无效，请检查后重试', AppConst.TOAST_LONG_MS);
      return;
    }
    const changed: boolean = normalized !== this.sourceUrl;
    SettingsStore.setCatalogUrl(normalized);
    this.sourceUrl = normalized;
    this.sourceDraft = normalized;
    this.showSourceEditor = false;
    if (changed) {
      // #133 ⑨：换源后旧源的在线缓存仍会被合并展示 → 清掉旧缓存，让下一轮同步只反映新源。
      const cleared: boolean = await this.clearCacheForSourceChange();
      this.syncStatus = cleared ? '配置源已变更，旧在线缓存已清空；点「检查配置更新」获取新源配置'
        : '配置源已变更，但旧在线缓存未能完全清空；点「检查配置更新」重试';
      await this.loadList();
    }
    showToast(this.getUIContext(), '已保存自定义配置源；点「检查在线配置更新」生效', AppConst.TOAST_LONG_MS);
  }

  private async clearSource(): Promise<void> {
    if (this.syncing) {
      showToast(this.getUIContext(), '正在检查在线配置，请稍候再修改配置源', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    SettingsStore.setCatalogUrl('');
    this.sourceUrl = '';
    this.sourceDraft = '';
    this.showSourceEditor = false;
    // #133 ⑨：恢复内置源同样清掉旧自定义源的在线缓存，避免旧源内容继续混入列表。
    const cleared: boolean = await this.clearCacheForSourceChange();
    if (!cleared) {
      this.syncStatus = '已恢复内置配置源，但旧在线缓存未能完全清空；点「检查配置更新」重试';
    } else {
      this.syncStatus = '已恢复内置配置源，旧在线缓存已清空';
    }
    await this.loadList();
    showToast(this.getUIContext(), '已恢复内置配置源', AppConst.TOAST_DEFAULT_MS);
  }

  /** #133 ⑨：切换/恢复配置源后清空旧源的在线目录缓存（含 sync_meta.json）；失败返回 false 由调用方提示 */
  private async clearCacheForSourceChange(): Promise<boolean> {
    try {
      return await CatalogSync.clearCache(this.filesDir());
    } catch (e) {
      AppLog.warn('ui', '切换配置源后清空旧缓存失败', e);
      return false;
    }
  }

  private static pad2(n: number): string {
    return n < 10 ? '0' + n : `${n}`;
  }

  /** 本地时间文本（YYYY-MM-DD HH:mm） */
  private static nowText(): string {
    const d: Date = new Date();
    return `${d.getFullYear()}-${PresetPage.pad2(d.getMonth() + 1)}-${PresetPage.pad2(d.getDate())} ` +
      `${PresetPage.pad2(d.getHours())}:${PresetPage.pad2(d.getMinutes())}`;
  }

  /** 解析输入并回填详情；返回是否成功（#73：调用方只在成功时提示成功） */
  private doImport(): boolean {
    const text: string = this.importText.trim();
    if (text.length === 0) {
      this.importResult = '请输入要解析的内容';
      return false;
    }
    if (text.length > MAX_SHARE_TEXT_CHARS) {
      this.importResult = '内容过大（超过 256K 字符），已拒绝解析';
      return false;
    }
    const extracted: ShareExtractResult = ConfigShare.extract(text);
    if (!extracted.ok) {
      this.importResult = `无法识别：${extracted.error}`;
      return false;
    }
    // #125 A：`.d` 走多行选行（当前设备 family + 屏幕比例），不再只取首行。
    // #125 B：纯 JSON 无 game 字段时兜底传 ''（未归类），禁止写 'imported' 哨兵污染存档/背景 key。
    // 选行用「按机型族」的 presetFamily（D4 USB 259 → 3、K3 BLE 6 → 6；未连接时退回实测 type/不筛）。
    const curDevice: number = this.hubSnap.connected && this.hubSnap.capability.presetFamily > 0
      ? this.hubSnap.capability.presetFamily : (this.hubSnap.type > 0 ? this.hubSnap.type : 0);
    const result: PresetParseResult = extracted.format === SHARE_FORMAT_JSON
      ? PresetCodec.parseJsonString('', extracted.payload)
      : PresetCodec.parseFileTextAt(extracted.payload, curDevice, this.currentRatio());
    if (!result.ok) {
      this.importResult = `解析失败：${result.error}`;
      return false;
    }
    const warn: string = result.warnings.length > 0 ? `；警告 ${result.warnings.length} 条：${result.warnings[0]}` : '';
    const ratioText: string = result.preset.ratio.length > 0 ? `，比例 ${result.preset.ratio}` : '，未标比例（custom.d）';
    const compatText: string = DeviceCompat.mismatchText(result.preset.device, this.hubSnap);
    this.importResult =
      `解析成功：${result.preset.title}（${result.preset.keys.length} 键，适用机型 ` +
      `${PresetPage.deviceLabel(result.preset.device)}${ratioText}）${warn}` +
      (compatText.length > 0 ? `；${compatText}` : '');
    // #29：把导入结果接到详情/载入链路，避免「解析成功但无处可用」
    // 先递增选择序号，挡住仍在途的列表行读取结果覆盖刚导入的方案。
    this.selectSeq += 1;
    this.loading = false;
    this.detailTitle = result.preset.title;
    this.detailDevice = result.preset.device;
    this.detailRatio = result.preset.ratio;
    this.detailHasRatio = result.preset.hasRatio;
    this.detailGame = result.preset.game;
    this.detailGameName = this.gameNameByPackage(result.preset.game);
    this.detailKeys = result.preset.keys;
    this.detailJson = result.preset.rawJson;
    this.detailWarning = PresetPage.warningSummary(result.warnings);
    this.selectedKey = '';
    this.detailExpanded = false;
    this.detailError = '';
    this.receiveVisible = false;
    // 导入成功直接展示方案详情，不用在长列表底部再找刚导入的配置。
    this.detailSheetVisible = true;
    return true;
  }

  /** 「识别并查看」按钮：成功时更新详情并关闭接收面板。 */
  private identifyImport(): void {
    const ok: boolean = this.doImport();
    if (ok) {
      showToast(this.getUIContext(), '已识别，方案详情已更新', AppConst.TOAST_DEFAULT_MS);
    }
  }

  /** #29：从系统文件选择器导入 .d/.json/.txt → 回填输入框并解析 */
  private async importFromFile(): Promise<void> {
    const seq: number = ++this.importSeq;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.d', '.json', '.txt'];
      const uris: Array<string> = await documentPicker.select(options);
      if (uris.length === 0 || seq !== this.importSeq || !this.receiveVisible) {
        return;
      }
      // #93：DocumentViewPicker 返回的可能是 content/file URI，部分系统版本 readTextSync(uri) 会
      // 报 13900002 / 路径错误；通过 open 获取 fd 后读取。
      let text: string = '';
      const file: fileIo.File = await fileIo.open(uris[0], fileIo.OpenMode.READ_ONLY);
      try {
        const stat: fileIo.Stat = await fileIo.stat(file.fd);
        if (seq !== this.importSeq || !this.receiveVisible) {
          return;
        }
        if (stat.size > MAX_IMPORT_FILE_BYTES) {
          showToast(this.getUIContext(), '文件过大（超过 1MB），已拒绝导入', AppConst.TOAST_LONG_MS);
          return;
        }
        const buf: ArrayBuffer = new ArrayBuffer(stat.size);
        const n: number = await fileIo.read(file.fd, buf);
        text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf, 0, n));
      } finally {
        await fileIo.close(file);
      }
      if (seq !== this.importSeq || !this.receiveVisible) {
        return;
      }
      this.importText = text;
      const ok: boolean = this.doImport();
      if (ok) {
        showToast(this.getUIContext(), '已读取文件并解析', AppConst.TOAST_DEFAULT_MS);
      } else {
        showToast(this.getUIContext(), this.importResult.length > 0 ? this.importResult : '解析失败',
          AppConst.TOAST_LONG_MS);
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', `文件导入失败：${err.code}`, e);
      if (seq !== this.importSeq || !this.receiveVisible) {
        return;
      }
      showToast(this.getUIContext(), `文件导入失败：${err.code} ${err.message}`, AppConst.TOAST_LONG_MS);
    }
  }

  /** #29：把当前详情方案导出为 .d 文本文件 */
  private async exportToFile(): Promise<void> {
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '当前没有可导出的方案');
      return;
    }
    await this.exportPresetToFile(this.currentPreset(), this.detailTitle);
  }

  /** #126：把「我的配置」详情（`savedSharePreset`）导出为 .d 文本文件 */
  private async exportSavedToFile(): Promise<void> {
    if (this.savedSharePreset.keys.length === 0) {
      showToast(this.getUIContext(), '当前没有可导出的方案');
      return;
    }
    await this.exportPresetToFile(this.savedSharePreset, this.savedShareTitle);
  }

  /** #29/#126 共用：序列化任意 `MappingPreset` 并通过系统文件选择器落盘为 `.d` 文本 */
  private async exportPresetToFile(preset: MappingPreset, titleForFileName: string): Promise<void> {
    try {
      const text: string = PresetCodec.serialize(preset);
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [`${PresetPage.safeFileName(titleForFileName)}.d`];
      const uris: Array<string> = await documentPicker.save(options);
      if (uris.length === 0) {
        return;
      }
      // #73：覆盖已有文件时必须 TRUNC，避免旧内容比新内容长时残留尾部字节
      const file: fileIo.File = fileIo.openSync(uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, text);
      } finally {
        fileIo.closeSync(file);
      }
      showToast(this.getUIContext(), '已导出 .d 文件');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', `文件导出失败：${err.code}`, e);
      showToast(this.getUIContext(), `文件导出失败：${err.code} ${err.message}`, AppConst.TOAST_LONG_MS);
    }
  }

  private async copyText(text: string): Promise<void> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      showToast(this.getUIContext(), '已复制到剪贴板');
    } catch (e) {
      AppLog.warn('ui', `复制失败：${(e as BusinessError).code}`, e);
      showToast(this.getUIContext(), `复制失败：${(e as BusinessError).code}`);
    }
  }

  /** #73：导出文件名清洗（去掉路径分隔符/通配符/控制字符），空则回退 handjoy，限长 60 */
  private static safeFileName(title: string): string {
    let s: string = title.trim().replace(/[\\/:*?"<>|\u0000-\u001F]/g, '_');
    s = s.replace(/^\.+/, '').replace(/[. ]+$/, '');
    if (s.length === 0) {
      s = 'handjoy';
    }
    if (s.length > 60) {
      s = s.substring(0, 60);
    }
    return s;
  }
}
