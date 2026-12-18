/**
 * 映射预置页：内置预设浏览 + 原版 .d 文本导入解析 + 导出。
 * 数据层：mapping/PresetLibrary + PresetCodec（由独立模块提供，页面只负责展示与交互）。
 * 说明：鸿蒙端无法注入触摸，这里提供「配置数据可读、可校验、可导出」能力，便于与原安卓版配置互通。
 */
import { common } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { AppConst, RouteName } from '../common/AppConst';
import { fileIo, picker } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { resourceManager } from '@kit.LocalizationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PresetCodec } from '../mapping/PresetCodec';
import { MappingKey, MappingPreset, PresetParseResult, MappingConst } from '../mapping/MappingTypes';
import { PresetLibrary, PresetMeta, PresetGroup } from '../mapping/PresetLibrary';
import { CatalogConst, CatalogGame, CatalogGames } from '../mapping/CatalogModel';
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
import { ConfigShare, ShareExtractResult, SHARE_FORMAT_JSON } from '../mapping/ConfigShare';
import { SegmentedControl, UiButton } from '../view/DesignComponents';
import { ConfigShareSheet } from '../view/ConfigShareSheet';

/** AppStorage 键：须与 Index/SettingsPage 的同名键一致（@StorageLink 处保留字面量） */
const LAST_APPLIED_PRESET_KEY: string = 'last_applied_preset';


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
  /** 按游戏分组的预置列表（metas 经关键词过滤后再分组） */
  @State groups: Array<PresetGroup> = [];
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
  /** 0=推荐配置，1=我的配置 */
  @State presetTab: number = 0;
  @State shareVisible: boolean = false;
  @State receiveVisible: boolean = false;
  @State detailSheetVisible: boolean = false;
  /** 与当前设备不匹配的推荐配置收进这里（默认可展开查看） */
  @State otherGroups: Array<PresetGroup> = [];
  @State otherCount: number = 0;
  @State otherExpanded: boolean = false;
  @State visibleCount: number = 0;
  private static readonly DETAIL_KEY_PREVIEW: number = 12;
  private pathStack: NavPathStack | undefined = undefined;
  private hub: DeviceHub = DeviceHub.get();
  private listener: DeviceListener = new DeviceListener();
  /** selectMeta 的请求序号：快速连点预置时只接受最新选择的结果（防高亮/详情错配） */
  private selectSeq: number = 0;
  /** 正在进行的在线检查的取消令牌（用户点「取消检查」或页面销毁时 cancel()） */
  private syncCancel: CatalogSyncCancel | null = null;
  /** 玩家语言下的常用配置名（确认弹窗 / 成功 toast 用；技术名 A 空间只留专业模式与日志） */
  private static readonly APPLY_SPACE_LABEL: string = '配置 1（常用 / 自动）';

  aboutToAppear(): void {
    this.hub.init();
    this.hubSnap = this.hub.snapshot();
    this.developerMode = this.hubSnap.developerMode;
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.connected = this.hubSnap.connected;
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
    this.loadSaved();
    this.loadList();
  }

  aboutToDisappear(): void {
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

  /** 合并游戏目录：缓存优先（在线更新可能新增游戏），内置里缓存没有的游戏补在后面 */
  private static mergeGames(builtin: Array<CatalogGame>, cached: Array<CatalogGame>): Array<CatalogGame> {
    if (cached.length === 0) {
      return builtin;
    }
    const out: Array<CatalogGame> = [];
    for (let i = 0; i < cached.length; i++) {
      out.push(cached[i]);
    }
    for (let i = 0; i < builtin.length; i++) {
      let found: boolean = false;
      for (let j = 0; j < cached.length; j++) {
        if (cached[j].id === builtin[i].id) {
          found = true;
          break;
        }
      }
      if (!found) {
        out.push(builtin[i]);
      }
    }
    return out;
  }

  /**
   * 合并预置：同名以内置为准；在线只补充内置还没有的新预设。
   * 原因（2026-12-18 修复）：旧在线缓存里的 16 份推荐配置只有紧凑 keys（无 direction/mouse），
   * 会覆盖新版内置 → 「推荐配置 → 写入」被 EditCodec.validate 拦下（type13 缺 mouse）。
   * 内置预置随 App 版本发布，已包含原始 direction/mouse，必须能盖住过期的同名在线缓存。
   */
  private static mergeMetas(builtin: Array<PresetMeta>, online: Array<PresetMeta>): Array<PresetMeta> {
    const out: Array<PresetMeta> = [];
    for (let i = 0; i < builtin.length; i++) {
      out.push(builtin[i]);
    }
    for (let i = 0; i < online.length; i++) {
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

  /** 按当前关键词重新分组（按游戏中文名 / 别名 / 包名搜索，大小写不敏感） */
  private applyFilter(): void {
    const filtered: Array<PresetMeta> = PresetLibrary.filterByQuery(this.games, this.metas, this.query);
    this.visibleCount = filtered.length;
    const canFilter: boolean = this.hubSnap.connected && this.hubSnap.capability.presetFamily >= 0;
    if (!canFilter) {
      this.groups = PresetLibrary.grouped(this.games, filtered);
      this.otherGroups = [];
      this.otherCount = 0;
      return;
    }
    const applicable: Array<PresetMeta> = [];
    const others: Array<PresetMeta> = [];
    const snapshot: ActiveDeviceSnapshot = this.hubSnap;
    for (let i = 0; i < filtered.length; i++) {
      if (DeviceCompat.isMappingApplicable(filtered[i].device, snapshot)) {
        applicable.push(filtered[i]);
      } else {
        others.push(filtered[i]);
      }
    }
    this.groups = PresetLibrary.grouped(this.games, applicable);
    this.otherGroups = PresetLibrary.grouped(this.games, others);
    this.otherCount = others.length;
    this.visibleCount = applicable.length;
  }

  /** 按当前设备型号筛选的提示（未连接时说明显示全部） */
  private deviceFilterHint(): string {
    if (!this.hubSnap.connected || this.hubSnap.capability.presetFamily < 0) {
      return '连接设备后可按型号筛选：当前显示全部方案';
    }
    return `已按当前设备 ${this.hubSnap.modelLabel} 筛选：${this.visibleCount} 个适用` +
      (this.otherCount > 0 ? `，另有 ${this.otherCount} 个其他机型方案` : '');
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

  private openShare(): void {
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '请先选择一个方案');
      return;
    }
    this.shareVisible = true;
  }

  private openReceive(): void {
    this.importResult = '';
    this.receiveVisible = true;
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
          Text('选好方案后可直接写入键盘，也可以在编辑器里微调。好友发来的配置可以从这里导入。')
            .fontSize($r('app.float.font_body'))
            .fontColor($r('app.color.text_secondary'))
            .lineHeight($r('app.float.line_body'))
            .width('100%')
            .padding({ left: 2, right: 2, top: 2 })
          Row() {
            Blank()
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.arrow_down_to_line'))
                .fontSize(16)
                .fontColor([$r('app.color.brand_text')])
              Text('导入 / 接收配置')
                .fontSize($r('app.float.font_body'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
            }
            .constraintSize({ minHeight: $r('app.float.touch_sm') })
            .padding({ left: 8, right: 8 })
            .onClick(() => {
              this.openReceive();
            })
            .accessibilityText('导入或接收配置')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          }
          .width('100%')

          SegmentedControl({
            options: ['推荐配置', '我的配置'],
            selected: this.presetTab,
            onSelect: (index: number): void => {
              this.presetTab = index;
            }
          })

          if (this.presetTab === 0) {
            this.listCard()
          } else {
            this.savedCard()
          }
        }

        if (this.detailSheetVisible) {
          this.detailSheet()
        }

        if (this.savedDetailVisible) {
          this.savedDetailSheet()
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

        if (this.receiveVisible) {
          this.receiveOverlay()
        }
      }
    }
    .title($r('app.string.nav_preset'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    .onShown(() => {
      // 从编辑器保存/删除本地配置后返回本页：刷新「我的配置」与连接态
      this.hubSnap = this.hub.snapshot();
      this.connected = this.hubSnap.connected;
      this.developerMode = this.hubSnap.developerMode;
      this.loadSaved();
      this.applyFilter();
    })
    // 系统返回：按覆盖层级先关浮层，不直接退出预设页（避免丢失正在粘贴/查看的配置）。
    .onBackPressed(() => {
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
      return false;
    })
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  listCard(): void {
    SectionCard({ title: '推荐配置', subtitle: `${this.visibleCount} 个` }) {
      Column({ space: 10 }) {
        Text('安卓版 App 自带的键位方案，可直接写入键盘。游戏中文名按包名推断，仅供参考。')
          .fontSize(13)
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(19)
          .width('100%')
        TextInput({ text: this.query, placeholder: '搜索游戏名或别名，例如：吃鸡、和平、CF' })
          .fontSize($r('app.float.font_body'))
          .height($r('app.float.touch_min'))
          .backgroundColor($r('app.color.bg_card_alt'))
          .borderRadius($r('app.float.radius_button'))
          .placeholderColor($r('app.color.text_tertiary'))
          .accessibilityText('搜索游戏名或别名')
          .onChange((v: string) => {
            this.query = v;
            this.applyFilter();
          })
        Text(this.deviceFilterHint())
          .fontSize($r('app.float.font_caption'))
          .fontColor(this.hubSnap.connected ? $r('app.color.brand_text') : $r('app.color.text_tertiary'))
          .lineHeight(18)
          .width('100%')
          .accessibilityText(this.deviceFilterHint())

        Row() {
          Blank()
          Text(this.showOnlineTools ? '收起在线配置' : '在线配置与自定义源')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .constraintSize({ minHeight: $r('app.float.touch_sm') })
            .padding({ left: 8, right: 2, top: 10, bottom: 10 })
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
                .fontSize(13)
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
                .fontSize(13)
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
              Text(`自定义配置源：${this.sourceUrl}`)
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
                  .fontSize(13)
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
                  .fontSize(13)
                  .borderRadius($r('app.float.radius_button'))
                  .backgroundColor($r('app.color.btn_secondary_bg'))
                  .fontColor($r('app.color.text_primary'))
                  .enabled(!this.syncing)
                  .onClick(() => {
                    this.clearSource();
                  })
              }
              .width('100%')
              Text('只支持 http/https，例如 https://…/catalog；保存后点「检查配置更新」生效。留空 = 只用内置源。')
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

        if (this.metas.length === 0) {
          if (this.loading) {
            LoadingRow('正在读取内置预设…')
          } else {
            EmptyTip('没有可用的内置预设')
          }
        } else if (this.groups.length === 0 && this.otherCount === 0) {
          EmptyTip('没有匹配的预置，换个关键词试试')
        } else {
          if (this.groups.length === 0) {
            EmptyTip(`当前设备没有适用的推荐配置；下方 ${this.otherCount} 个其他机型方案可查看`)
          }
          ForEach(this.groups, (group: PresetGroup) => {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(group.gameName)
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))
                Text(`${group.presets.length} 个方案`)
                  .fontSize($r('app.float.font_caption'))
                  .fontColor($r('app.color.text_tertiary'))
              }
              .width('100%')
              .padding({ top: 8 })

              if (group.aliasesText.length > 0) {
                Text(`别名：${group.aliasesText}`)
                  .fontSize($r('app.float.font_caption'))
                  .fontColor($r('app.color.text_tertiary'))
                  .width('100%')
              }
              ForEach(group.presets, (meta: PresetMeta) => {
                Row({ space: 10 }) {
                  // 左侧整块是「打开方案详情」点击区；右侧「写入」是兄弟节点，不再嵌套点击。
                  Row({ space: 10 }) {
                    SymbolGlyph(this.isSelected(meta) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
                      .fontSize(20)
                      .fontColor([this.isSelected(meta) ? $r('app.color.brand_text') : $r('app.color.text_tertiary')])
                    Column({ space: 3 }) {
                      Row({ space: 6 }) {
                        Text(meta.title.length > 0 ? meta.title : meta.name)
                          .fontSize($r('app.float.font_body'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_primary'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        if (meta.source === CatalogConst.SOURCE_ONLINE) {
                          Text('在线')
                            .fontSize($r('app.float.font_micro'))
                            .fontColor($r('app.color.brand_text'))
                        }
                      }
                      Text(`${meta.keyCount} 键${meta.ratio.length > 0 ? ' · ' + meta.ratio : ''}`)
                        .fontSize($r('app.float.font_caption'))
                        .fontColor($r('app.color.text_tertiary'))
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                  }
                  .layoutWeight(1)
                  .constraintSize({ minHeight: $r('app.float.touch_min') })
                  .alignItems(VerticalAlign.Center)
                  .onClick(() => {
                    this.openPresetDetail(meta);
                  })
                  .accessibilityText(`预设 ${meta.title}，${meta.keyCount} 个键位；打开方案详情`)
                  .accessibilityRole(AccessibilityRoleType.BUTTON)
                  .accessibilitySelected(this.isSelected(meta))

                  Text(this.applying ? '写入中' : '写入')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.connected ? $r('app.color.brand_text') : $r('app.color.text_tertiary'))
                    .textAlign(TextAlign.Center)
                    .padding({ left: 13, right: 13, top: 11, bottom: 11 })
                    .backgroundColor(this.connected ? $r('app.color.brand_soft') : $r('app.color.neutral_soft'))
                    .borderRadius($r('app.float.radius_button'))
                    .constraintSize({ minHeight: $r('app.float.touch_min') })
                    .enabled(!this.applying)
                    .onClick(() => {
                      this.askApplyMeta(meta);
                    })
                    .accessibilityText(`将预置 ${meta.title} 写入键盘配置 1（常用 / 自动）`)
                    .accessibilityRole(AccessibilityRoleType.BUTTON)
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 10, bottom: 10 })
                .constraintSize({ minHeight: 64 })
                .alignItems(VerticalAlign.Center)
                .backgroundColor(this.isSelected(meta) ? $r('app.color.brand_soft') : $r('app.color.bg_card_alt'))
                .borderRadius($r('app.float.radius_card_sm'))
                .border({
                  width: this.isSelected(meta) ? 1 : 0,
                  color: this.isSelected(meta) ? $r('app.color.brand') : $r('app.color.editor_transparent')
                })
              }, (meta: PresetMeta) => `${meta.source}-${meta.name}-${this.isSelected(meta)}`)
            }
            .width('100%')
          }, (group: PresetGroup) => group.gameId.length > 0 ? group.gameId : 'other')

          if (this.otherCount > 0) {
            Column({ space: 8 }) {
              Row() {
                Column({ space: 2 }) {
                  Text(`其他机型方案（${this.otherCount}）`)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  Text(`不适用于当前 ${this.hubSnap.modelLabel}，可能键位错位`)
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.text_tertiary'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Text(this.otherExpanded ? '收起' : '展开')
                  .fontSize(13)
                  .fontColor($r('app.color.brand_text'))
                  .padding({ left: 12, right: 4, top: 12, bottom: 12 })
                  .constraintSize({ minHeight: $r('app.float.touch_min') })
                  .onClick(() => {
                    this.otherExpanded = !this.otherExpanded;
                  })
                  .accessibilityText(this.otherExpanded ? '收起其他机型方案' : '展开其他机型方案')
                  .accessibilityRole(AccessibilityRoleType.BUTTON)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ top: 8, bottom: 2 })
              if (this.otherExpanded) {
                ForEach(this.otherGroups, (group: PresetGroup) => {
                  Column({ space: 4 }) {
                    Text(group.gameName)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_secondary'))
                      .width('100%')
                    ForEach(group.presets, (meta: PresetMeta) => {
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
                          .fontSize(16)
                          .fontColor([$r('app.color.text_tertiary')])
                      }
                      .width('100%')
                      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                      .constraintSize({ minHeight: $r('app.float.touch_min') })
                      .backgroundColor($r('app.color.bg_card_alt'))
                      .borderRadius($r('app.float.radius_card_sm'))
                      .onClick(() => {
                        this.openPresetDetail(meta);
                      })
                      .accessibilityText(`其他机型方案 ${meta.title}，不适用于当前设备，打开详情`)
                      .accessibilityRole(AccessibilityRoleType.BUTTON)
                    }, (meta: PresetMeta) => `other-${meta.source}-${meta.name}`)
                  }
                  .width('100%')
                }, (group: PresetGroup) => `other-${group.gameId.length > 0 ? group.gameId : 'other'}`)
              }
            }
            .width('100%')
          }
        }
      }
      .width('100%')
    }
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
                .fontSize(18)
                .fontColor([$r('app.color.text_secondary')])
            }
            .width($r('app.float.touch_min'))
            .height($r('app.float.touch_min'))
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
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .width('100%')
            Text((this.savedDetailMeta.game.length > 0 ? this.savedDetailMeta.game + ' · ' : '') +
              `${this.savedDetailMeta.controls} 个按键` +
              (this.savedDetailRows.length > this.savedDetailMeta.controls ? '（另含方向盘 / 视角 / 摇杆）' : ''))
              .fontSize($r('app.float.font_caption'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            if (this.savedInapplicableText(this.savedDetailMeta).length > 0) {
              Text(this.savedInapplicableText(this.savedDetailMeta))
                .fontSize($r('app.float.font_caption'))
                .fontColor($r('app.color.danger'))
                .width('100%')
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .backgroundColor($r('app.color.danger_soft'))
                .borderRadius($r('app.float.radius_card_sm'))
            }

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

            if (this.savedDetailRows.length === 0) {
              EmptyTip('这个本地配置里没有控件')
            } else {
              ForEach(this.savedDetailRows, (r: SavedKeyPreview, idx: number) => {
                Row({ space: 8 }) {
                  Text(r.keyName)
                    .fontSize(13)
                    .fontColor($r('app.color.text_primary'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(r.typeName)
                    .fontSize(12)
                    .fontColor($r('app.color.text_secondary'))
                  if (r.detail.length > 0) {
                    Text(r.detail)
                      .fontSize(10)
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
      .backgroundColor($r('app.color.bg_page'))
      .borderRadius({ topLeft: 20, topRight: 20 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  savedCard(): void {
    SectionCard({ title: '我的配置', subtitle: `${this.savedList.length} 份` }) {
      Column({ space: 8 }) {
        if (this.savedList.length === 0) {
          EmptyTip('还没有保存过方案。可以在预设详情点「添加到我的配置」，或在编辑器里保存到本地。')
        } else {
          ForEach(this.savedList, (meta: EditedMappingMeta) => {
            Row({ space: 10 }) {
              // 左侧可点：打开本地配置的键位布局详情（右侧「写入」是兄弟节点，不嵌套点击）。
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
                  Text((meta.game.length > 0 ? `${meta.controls} 个控件 · ${meta.game}` : `${meta.controls} 个控件`) +
                    (this.savedApplicable(meta) ? '' : ` · 不适用于当前 ${this.hubSnap.modelLabel}`))
                    .fontSize($r('app.float.font_caption'))
                    .fontColor(this.savedApplicable(meta) ? $r('app.color.text_tertiary') : $r('app.color.danger'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(16)
                  .fontColor([$r('app.color.text_tertiary')])
              }
              .layoutWeight(1)
              .constraintSize({ minHeight: $r('app.float.touch_min') })
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.openSavedDetail(meta);
              })
              .accessibilityText(`查看本地配置 ${meta.title.length > 0 ? meta.title : meta.name} 的按键布局`)
              .accessibilityRole(AccessibilityRoleType.BUTTON)

              Text(this.applying ? '写入中' : (this.savedApplicable(meta) ? '写入' : '不适用'))
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.connected && this.savedApplicable(meta)
                  ? $r('app.color.brand_text') : $r('app.color.text_tertiary'))
                .padding({ left: 13, right: 13, top: 11, bottom: 11 })
                .backgroundColor(this.connected && this.savedApplicable(meta)
                  ? $r('app.color.brand_soft') : $r('app.color.neutral_soft'))
                .borderRadius($r('app.float.radius_button'))
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .enabled(!this.applying && this.savedApplicable(meta))
                .onClick(() => {
                  this.askApplySaved(meta);
                })
                .accessibilityText(this.savedApplicable(meta)
                  ? `将本地配置 ${meta.title} 写入当前设备`
                  : `${meta.title} 不适用于当前设备`)
                .accessibilityRole(AccessibilityRoleType.BUTTON)
            }
            .width('100%')
            .padding({ left: 12, right: 10, top: 10, bottom: 10 })
            .constraintSize({ minHeight: 64 })
            .alignItems(VerticalAlign.Center)
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_card_sm'))
          }, (meta: EditedMappingMeta) => `${meta.name}-${meta.updatedAt}`)
        }
      }
      .width('100%')
    }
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
                .fontSize(17)
                .fontColor([$r('app.color.brand_text')])
              Text('分享')
                .fontSize($r('app.float.font_body'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
            }
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .padding({ left: 8, right: 4 })
            .alignItems(VerticalAlign.Center)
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
                .fontSize(16)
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
              label: '微调键位',
              kind: 1,
              showIcon: true,
              icon: $r('sys.symbol.slider_horizontal_2'),
              onTap: (): void => {
                this.loadIntoEditor();
              }
            })
              .layoutWeight(1)
            UiButton({
              label: '分享方案',
              kind: 1,
              showIcon: true,
              icon: $r('sys.symbol.share'),
              onTap: (): void => {
                this.openShare();
              }
            })
              .layoutWeight(1)
          }
          .width('100%')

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

          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(15)
              .fontColor([$r('app.color.brand_text')])
            Text('添加到我的配置')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
          }
          .constraintSize({ minHeight: $r('app.float.touch_sm') })
          .padding({ left: 2, right: 8 })
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.addToMyConfigs();
          })
          .accessibilityText('把当前方案添加一份到我的配置')
          .accessibilityRole(AccessibilityRoleType.BUTTON)

          Divider().color($r('app.color.divider'))
          Column({ space: 2 }) {
            ForEach(this.visibleDetailKeys(), (k: MappingKey) => {
              Row({ space: 8 }) {
                // #id / type N / x,y 是技术细节，只在专业模式显示；默认只留「键名」
                if (this.developerMode) {
                  Text(`#${k.id}`)
                    .fontSize(10)
                    .fontColor($r('app.color.text_tertiary'))
                    .width(36)
                }
                Text(PresetCodec.keyDisplayName(k.keyRaw))
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                if (this.developerMode) {
                  Text(`type ${k.type}`)
                    .fontSize(10)
                    .fontColor($r('app.color.text_tertiary'))
                    .width(52)
                  Text(`${k.x},${k.y}`)
                    .fontSize(10)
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
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
              .constraintSize({ minHeight: $r('app.float.touch_sm') })
              .padding({ top: 10, bottom: 10 })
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
                .fontSize(18)
                .fontColor([$r('app.color.text_secondary')])
            }
            .width($r('app.float.touch_min'))
            .height($r('app.float.touch_min'))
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
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text('粘贴文本、选择文件，或导入好友发来的方案')
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .lineHeight(18)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(18)
              .fontColor([$r('app.color.text_secondary')])
          }
          .width($r('app.float.touch_min'))
          .height($r('app.float.touch_min'))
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
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_tertiary'))
              .backgroundColor($r('app.color.bg_card_alt'))
              .borderRadius($r('app.float.radius_card_sm'))
              .onChange((v: string) => {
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
                  .fontSize(16)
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
      .padding({ left: 16, right: 16, bottom: 16 })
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

  /** 连接前预检：未连接明确提示先连接，不打开确认框 */
  private canApplyNow(): boolean {
    if (this.applying) {
      return false;
    }
    if (!this.hubSnap.connected) {
      showToast(this.getUIContext(), '请先连接键盘，再应用到外设', AppConst.TOAST_DEFAULT_MS);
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
    this.syncDeviceProfile(mapping);
    return mapping;
  }

  /** 预置在界面上的显示名（也用于 last_applied_preset）：游戏中文名 · 标题（比例） */
  private static metaLabel(meta: PresetMeta): string {
    const title: string = meta.title.length > 0 ? meta.title : meta.name;
    const gameName: string = meta.gameName.length > 0 ? meta.gameName : meta.game;
    const base: string = gameName.length > 0 ? `${gameName} · ${title}` : title;
    return meta.ratio.length > 0 ? `${base}（${meta.ratio}）` : base;
  }

  /** 预置里的 device 是安卓型号号段（3=King 系 / 6=K3 系），转成玩家看得懂的型号名 */
  private static deviceLabel(device: number): string {
    return DeviceCompat.typeLabel(device);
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
        DeviceCompat.mismatchText(this.detailDevice, this.hubSnap) + '；请先切换设备或先「微调键位」再保存', AppConst.TOAST_LONG_MS);
      return;
    }
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '当前没有可应用的方案', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const preset: MappingPreset = this.currentPreset();
    const mapping: EditMapping | null = this.presetToMapping(preset);
    if (mapping !== null) {
      this.confirmApply(mapping, this.detailTitle.length > 0 ? this.detailTitle : '当前方案', this.detailRatio,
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
    this.syncDeviceProfile(mapping);
    this.confirmApply(mapping, meta.title.length > 0 ? meta.title : meta.name, mapping.ratio, sourceDevice);
  }

  /** iOS F3：「添加到我的配置」——把当前详情方案保存成一份本地存档（不改设备、不覆盖已有存档） */
  private addToMyConfigs(): void {
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '当前没有可保存的方案', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const preset: MappingPreset = this.currentPreset();
    const mapping: EditMapping | null = this.presetToMapping(preset);
    if (mapping === null) {
      return;
    }
    const base: string = (this.detailGameName.length > 0 ? this.detailGameName + ' · ' : '') +
      (this.detailTitle.length > 0 ? this.detailTitle : '推荐配置');
    const name: string = this.uniqueSavedName(base);
    mapping.title = name;
    mapping.desc = '从推荐配置添加';
    // docs/35 §5.1：添加到我的配置时保留「来源机型段」，不要写成当前连接型号（否则会被误判为当前设备适用）。
    mapping.deviceType = preset.device;
    const ok: boolean = EditStore.save(name, mapping);
    if (!ok) {
      showToast(this.getUIContext(), '添加到我的配置失败，请检查存储空间后重试', AppConst.TOAST_LONG_MS);
      return;
    }
    this.loadSaved();
    showToast(this.getUIContext(), `已添加到我的配置：${name}`, AppConst.TOAST_LONG_MS);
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
    try {
      this.getUIContext().showAlertDialog({
        title: usb ? '发送到 USB 幽眼' : '写入键盘',
        message: message,
        primaryButton: {
          value: usb ? '覆盖并发送' : '覆盖并写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doApply(mapping, label);
          }
        },
        secondaryButton: {
          value: '取消',
          action: (): void => {
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '一键应用确认弹窗打开失败', e);
    }
  }

  private async doApply(mapping: EditMapping, label: string): Promise<void> {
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
      MacroStore.normalizeLibraryOrder(mapping);
      const opts: DeviceWriteOptions = new DeviceWriteOptions();
      opts.slot = XyConst.SLOT_A;
      opts.screenMin = this.screenMin();
      const result: DeviceWriteResult = await this.hub.writeMapping(mapping, opts);
      if (!result.ok) {
        if (result.message.length > 0) {
          showToast(this.getUIContext(), result.message, AppConst.TOAST_LONG_MS);
        }
        return;
      }
      showToast(this.getUIContext(), result.message, AppConst.TOAST_LONG_MS);
      this.rememberApplied(label);
      // USB D4 写成功会生成/更新本地副本 → 刷新「我的配置」
      this.loadSaved();
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('xy', `预置页写入异常：code=${err.code} message=${err.message}`, e);
      showToast(this.getUIContext(), `应用失败：${err.code} ${err.message}`, AppConst.TOAST_LONG_MS);
    } finally {
      this.applying = false;
    }
  }

  /**
   * #59：把选中的预置序列化后经 AppStorage 传给编辑器（编辑器 aboutToAppear 消费）。
   * 已连接 → 直接进入编辑器（此时 toast 才可以说「已载入到编辑器」）；
   * 未连接 → 首页没有「键位设置」入口，不能假装已经载入，明确告知是暂存（仅本次运行有效）。
   */
  private loadIntoEditor(): void {
    const preset: MappingPreset = this.currentPreset();
    AppStorage.setOrCreate('editor.pendingPreset', PresetCodec.serialize(preset));
    if (this.pathStack !== undefined) {
      // 未连接也允许进入编辑器查看/编辑（写入键盘仍需连接）；否则用户无法在无键盘时预览键位。
      this.pathStack.pushPath({ name: RouteName.EDITOR });
      showToast(this.getUIContext(), this.hubSnap.connected ? '已载入到编辑器'
        : '未连接设备：可查看和编辑，写入需连接', AppConst.TOAST_LONG_MS);
      return;
    }
    showToast(this.getUIContext(), '已暂存；请进入键位设置载入', AppConst.TOAST_LONG_MS);
  }

  /**
   * 记录上次成功应用的预置名：AppStorage 的同名键供首页即时展示（r5-home 的
   * `PersistentStorage.persistProp('last_applied_preset', '')` 会接住），SettingsStore 供重启兜底。
   */
  private rememberApplied(label: string): void {
    try {
      SettingsStore.setLastAppliedPresetName(label);
      AppStorage.setOrCreate<string>(LAST_APPLIED_PRESET_KEY, label);
    } catch (e) {
      AppLog.warn('ui', '记录上次应用预置失败', e);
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
        this.syncStatus = r.message.length > 0 ? r.message : `更新成功 ${r.presetCount} 项`;
        await this.loadList();
      } else if (r.ok) {
        this.syncStatus = r.message.length > 0 ? r.message : '已是最新';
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
  private saveSource(): void {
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
      showToast(this.getUIContext(), '配置源需以 http:// 或 https:// 开头', AppConst.TOAST_LONG_MS);
      return;
    }
    const normalized: string = CatalogSync.normalizeSourceUrl(raw);
    SettingsStore.setCatalogUrl(normalized);
    this.sourceUrl = normalized;
    this.sourceDraft = normalized;
    this.showSourceEditor = false;
    showToast(this.getUIContext(), '已保存自定义配置源；点「检查在线配置更新」生效', AppConst.TOAST_LONG_MS);
  }

  private clearSource(): void {
    if (this.syncing) {
      showToast(this.getUIContext(), '正在检查在线配置，请稍候再修改配置源', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    SettingsStore.setCatalogUrl('');
    this.sourceUrl = '';
    this.sourceDraft = '';
    this.showSourceEditor = false;
    showToast(this.getUIContext(), '已恢复内置配置源', AppConst.TOAST_DEFAULT_MS);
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
    const extracted: ShareExtractResult = ConfigShare.extract(text);
    if (!extracted.ok) {
      this.importResult = `无法识别：${extracted.error}`;
      return false;
    }
    const result: PresetParseResult = extracted.format === SHARE_FORMAT_JSON
      ? PresetCodec.parseJsonString('imported', extracted.payload)
      : PresetCodec.parseFileText(extracted.payload);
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
    this.detailGameName = '';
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
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.d', '.json', '.txt'];
      const uris: Array<string> = await documentPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      const text: string = fileIo.readTextSync(uris[0]);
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
      showToast(this.getUIContext(), `文件导入失败：${err.code} ${err.message}`, AppConst.TOAST_LONG_MS);
    }
  }

  /** #29：把当前详情方案导出为 .d 文本文件 */
  private async exportToFile(): Promise<void> {
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '当前没有可导出的方案');
      return;
    }
    try {
      const preset: MappingPreset = this.currentPreset();
      const text: string = PresetCodec.serialize(preset);
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [`${PresetPage.safeFileName(this.detailTitle)}.d`];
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
