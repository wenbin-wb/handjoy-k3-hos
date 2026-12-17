/**
 * 映射预置页：内置预设浏览 + 原版 .d 文本导入解析 + 导出。
 * 数据层：mapping/PresetLibrary + PresetCodec（由独立模块提供，页面只负责展示与交互）。
 * 说明：鸿蒙端无法注入触摸，这里提供「配置数据可读、可校验、可导出」能力，便于与原安卓版配置互通。
 */
import { common } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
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
import { HjSession, ConnSnapshot, HjListener } from '../ble/HjSession';
import { XyConst } from '../common/XyUuids';
import { XyPresetBridge } from '../protocol/XyPresetBridge';
import { EditCodec, EditConst } from '../protocol/EditCodec';
import { EditMapping } from '../protocol/EditModel';
import { XiaoyaoCodec } from '../protocol/XiaoyaoCodec';
import { EditStore, EditedMappingMeta } from '../common/EditStore';
import { SettingsStore } from '../common/SettingsStore';
import { HjDeviceName, HjModelInfo } from '../common/HjConst';
import { SectionCard, InfoRow, StatusChip, ActionTile, EmptyTip, LoadingRow } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';
import { AppLog } from '../common/AppLog';
import { MacroStore, MacroWritePlan } from '../protocol/MacroStore';
import { MacroCodec } from '../protocol/MacroCodec';

/** AppStorage 键：须与 Index/SettingsPage 的同名键一致（@StorageLink 处保留字面量） */
const LAST_APPLIED_PRESET_KEY: string = 'last_applied_preset';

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
  @State detailKeys: Array<MappingKey> = [];
  @State detailJson: string = '';
  @State detailError: string = '';
  @State importText: string = '';
  @State importResult: string = '';
  @State loading: boolean = false;
  /** 在线目录：正在检查 / 状态文案 / 自定义源编辑 */
  @State syncing: boolean = false;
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
  /** 正在写入 A 空间：期间禁用全部「应用」入口，防重复覆盖 */
  @State applying: boolean = false;
  /** 「我的配置」：本地 EditStore 里保存的映射 */
  @State savedList: Array<EditedMappingMeta> = [];
  private pathStack: NavPathStack | undefined = undefined;
  private session: HjSession = HjSession.get();
  private listener: HjListener = new HjListener();
  /** selectMeta 的请求序号：快速连点预置时只接受最新选择的结果（防高亮/详情错配） */
  private selectSeq: number = 0;
  /** 正在进行的在线检查的取消令牌（用户点「取消检查」或页面销毁时 cancel()） */
  private syncCancel: CatalogSyncCancel | null = null;
  /** 玩家语言下的常用配置名（确认弹窗 / 成功 toast 用；技术名 A 空间只留专业模式与日志） */
  private static readonly APPLY_SPACE_LABEL: string = '配置 1（常用 / 自动）';

  aboutToAppear(): void {
    this.developerMode = HjSession.get().snapshot().developerMode;
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.connected = this.session.snapshot().connected;
    this.listener.onState = (s: ConnSnapshot): void => {
      this.connected = s.connected;
    };
    this.session.addListener(this.listener);
    this.sourceUrl = SettingsStore.getCatalogUrl();
    this.sourceDraft = this.sourceUrl;
    const syncedAt: string = SettingsStore.getCatalogSyncedAt();
    this.lastSyncText = syncedAt.length > 0 ? `上次同步：${syncedAt}` : '';
    this.loadSaved();
    this.loadList();
  }

  aboutToDisappear(): void {
    this.session.removeListener(this.listener);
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

  /** 合并预置：同一个预设 id 的在线版本覆盖内置版本（带「在线」标签），其余合并 */
  private static mergeMetas(builtin: Array<PresetMeta>, online: Array<PresetMeta>): Array<PresetMeta> {
    const out: Array<PresetMeta> = [];
    for (let i = 0; i < builtin.length; i++) {
      let replaced: boolean = false;
      for (let j = 0; j < online.length; j++) {
        if (online[j].name === builtin[i].name) {
          replaced = true;
          break;
        }
      }
      if (!replaced) {
        out.push(builtin[i]);
      }
    }
    for (let i = 0; i < online.length; i++) {
      out.push(online[i]);
    }
    return out;
  }

  /** 按当前关键词重新分组（按游戏中文名 / 别名 / 包名搜索，大小写不敏感） */
  private applyFilter(): void {
    const filtered: Array<PresetMeta> = PresetLibrary.filterByQuery(this.games, this.metas, this.query);
    this.groups = PresetLibrary.grouped(this.games, filtered);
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

  private async selectMeta(meta: PresetMeta): Promise<void> {
    if (meta === null || meta === undefined) {
      return;
    }
    // code 第 8 条：快速连点两个预置时，先发起请求的晚到结果不能覆盖当前选择。
    // 用单调递增序号判断，只接受最后一次选择的结果（detailKeys 也被 askApplyDetail 读取）。
    const seq: number = ++this.selectSeq;
    this.selectedKey = PresetPage.metaKey(meta);
    const r: PresetParseResult = await this.loadMetaPreset(meta);
    if (seq !== this.selectSeq) {
      return;
    }
    if (!r.ok) {
      this.detailError = r.error;
      this.detailKeys = [];
      return;
    }
    this.detailError = '';
    this.detailTitle = r.preset.title.length > 0 ? r.preset.title : meta.name;
    this.detailGame = r.preset.game;
    this.detailGameName = meta.gameName.length > 0 ? meta.gameName : '';
    this.detailDevice = r.preset.device;
    this.detailRatio = r.preset.ratio;
    this.detailKeys = r.preset.keys;
    this.detailJson = r.preset.rawJson;
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier }) {
        this.listCard()
        this.savedCard()
        this.detailCard()
        this.importCard()
      }
    }
    .title($r('app.string.nav_preset'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
    })
    .onShown(() => {
      // 从编辑器保存/删除本地配置后返回本页：刷新「我的配置」与连接态
      this.connected = this.session.snapshot().connected;
      this.loadSaved();
    })
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  listCard(): void {
    SectionCard({ title: '推荐配置', subtitle: `${this.metas.length} 个` }) {
      Column({ space: 8 }) {
        Text('这些是安卓版 App 自带的键位方案，可以直接用。游戏中文名按包名推断，仅供参考。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        TextInput({ text: this.query, placeholder: '搜索游戏名或别名，例如：吃鸡、和平、CF' })
          .fontSize(12)
          .height($r('app.float.touch_min'))
          .backgroundColor($r('app.color.bg_card_alt'))
          .borderRadius($r('app.float.radius_chip'))
          .accessibilityText('搜索游戏名或别名')
          .onChange((v: string) => {
            this.query = v;
            this.applyFilter();
          })

        Row({ space: 8 }) {
          Button(this.syncing ? '取消检查' : '检查在线配置更新')
            .height($r('app.float.touch_min'))
            .layoutWeight(1)
            .fontSize(12)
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
            .fontSize(12)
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
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        if (this.lastSyncText.length > 0) {
          Text(this.lastSyncText)
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
        if (this.sourceUrl.length > 0 && !this.showSourceEditor) {
          Text(`自定义配置源：${this.sourceUrl}`)
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
        if (this.showSourceEditor) {
          TextInput({ text: this.sourceDraft, placeholder: '配置源地址（指向包含 index.json 的 catalog 目录）' })
            .fontSize(11)
            .height($r('app.float.touch_min'))
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_chip'))
            .enabled(!this.syncing)
            .accessibilityText('在线配置源地址')
            .onChange((v: string) => {
              this.sourceDraft = v;
            })
          Row({ space: 8 }) {
            Button('保存配置源')
              .height($r('app.float.touch_min'))
              .layoutWeight(1)
              .fontSize(12)
              .backgroundColor($r('app.color.brand'))
              .fontColor($r('app.color.text_on_brand'))
              .enabled(!this.syncing)
              .onClick(() => {
                this.saveSource();
              })
            Button('恢复内置源')
              .height($r('app.float.touch_min'))
              .layoutWeight(1)
              .fontSize(12)
              .backgroundColor($r('app.color.btn_secondary_bg'))
              .fontColor($r('app.color.text_primary'))
              .enabled(!this.syncing)
              .onClick(() => {
                this.clearSource();
              })
          }
          .width('100%')
          Text('只支持 http/https，例如 https://…/catalog；保存后点「检查在线配置更新」生效。留空 = 只用内置源。')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .lineHeight(16)
        }

        if (this.metas.length === 0) {
          if (this.loading) {
            LoadingRow('正在读取内置预设…')
          } else {
            EmptyTip('没有可用的内置预设')
          }
        } else if (this.groups.length === 0) {
          EmptyTip('没有匹配的预置，换个关键词试试')
        } else {
          ForEach(this.groups, (group: PresetGroup) => {
            Column({ space: 2 }) {
              Row({ space: 6 }) {
                Text(group.gameName)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                Text(`${group.presets.length} 个方案`)
                  .fontSize(10)
                  .fontColor($r('app.color.text_tertiary'))
              }
              .width('100%')
              .padding({ top: 10, bottom: 2 })

              if (group.aliasesText.length > 0) {
                Text(`别名：${group.aliasesText}`)
                  .fontSize(10)
                  .fontColor($r('app.color.text_tertiary'))
                  .width('100%')
              }
              ForEach(group.presets, (meta: PresetMeta) => {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Row({ space: 6 }) {
                      Text(meta.title.length > 0 ? meta.title : meta.name)
                        .fontSize(13)
                        .fontColor($r('app.color.text_primary'))
                      if (meta.source === CatalogConst.SOURCE_ONLINE) {
                        Text('在线')
                          .fontSize(9)
                          .fontColor($r('app.color.brand_text'))
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .backgroundColor($r('app.color.brand_soft'))
                          .borderRadius($r('app.float.radius_chip'))
                      }
                    }
                    Text(`${meta.keyCount} 键${meta.ratio.length > 0 ? ' · ' + meta.ratio : ''}`)
                      .fontSize(10)
                      .fontColor($r('app.color.text_tertiary'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  StatusChip({
                    text: this.isSelected(meta) ? '当前' : '查看',
                    kind: this.isSelected(meta) ? 1 : 0
                  })
                  // 一键应用（#82-2）：已连接才可用；未连接点击给出「先连接」提示
                  Text(this.applying ? '写入中…' : '写入键盘')
                    .fontSize(12)
                    .fontColor(this.connected ? $r('app.color.brand_text') : $r('app.color.text_tertiary'))
                    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                    .backgroundColor($r('app.color.brand_soft'))
                    .borderRadius($r('app.float.radius_chip'))
                    .constraintSize({ minHeight: $r('app.float.touch_min') })
                    .enabled(!this.applying)
                    .onClick(() => {
                      this.askApplyMeta(meta);
                    })
                    .accessibilityText(`将预置 ${meta.title} 写入键盘配置 1（常用 / 自动）`)
                    .accessibilityRole(AccessibilityRoleType.BUTTON)
                }
                .width('100%')
                .padding({ top: 8, bottom: 8 })
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .onClick(() => {
                  this.selectMeta(meta);
                })
                .accessibilityText(`预设 ${meta.title}，${meta.keyCount} 个键位`)
                .accessibilityRole(AccessibilityRoleType.BUTTON)
                .accessibilitySelected(this.isSelected(meta))
                Divider().color($r('app.color.divider'))
              }, (meta: PresetMeta) => `${meta.source}-${meta.name}`)
            }
            .width('100%')
          }, (group: PresetGroup) => group.gameId.length > 0 ? group.gameId : 'other')
        }
      }
      .width('100%')
    }
  }

  /**
   * 「我的配置」（#82-2）：本地 EditStore 里的存档，每条旁带「应用」直达 0x2102 A 空间，
   * 不必先载入编辑器再「保存到外设」。
   */
  @Builder
  savedCard(): void {
    SectionCard({ title: '我的配置', subtitle: `${this.savedList.length} 份` }) {
      Column({ space: 6 }) {
        if (this.savedList.length === 0) {
          EmptyTip('还没有本地配置；在编辑器里「保存到本地」后会出现在这里')
        } else {
          ForEach(this.savedList, (meta: EditedMappingMeta) => {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text(meta.title.length > 0 ? meta.title : meta.name)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                Text(`${meta.controls} 个控件`)
                  .fontSize(10)
                  .fontColor($r('app.color.text_tertiary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text(this.applying ? '写入中…' : '写入键盘')
                .fontSize(12)
                .fontColor(this.connected ? $r('app.color.brand_text') : $r('app.color.text_tertiary'))
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .backgroundColor($r('app.color.brand_soft'))
                .borderRadius($r('app.float.radius_chip'))
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .enabled(!this.applying)
                .onClick(() => {
                  this.askApplySaved(meta);
                })
                .accessibilityText(`将本地配置 ${meta.title} 写入键盘配置 1（常用 / 自动）`)
                .accessibilityRole(AccessibilityRoleType.BUTTON)
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            Divider().color($r('app.color.divider'))
          }, (meta: EditedMappingMeta) => `${meta.name}-${meta.updatedAt}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  detailCard(): void {
    SectionCard({ title: '方案详情', subtitle: this.detailTitle }) {
      Column({ space: 6 }) {
        if (this.detailError.length > 0) {
          Text(this.detailError)
            .fontSize(11)
            .fontColor($r('app.color.danger'))
            .width('100%')
        } else if (this.detailKeys.length === 0) {
          if (this.loading) {
            LoadingRow('正在读取内置预设…')
          } else {
            EmptyTip('没有可用的内置预设')
          }
        } else {
          if (this.detailGameName.length > 0) {
            InfoRow({ label: '游戏', value: this.detailGameName })
          }
          // 游戏包名属于技术信息，默认收进专业模式
          if (this.developerMode) {
            InfoRow({ label: '游戏包名', value: this.detailGame })
          }
          // 「适用机型 3/6」是型号号段，玩家看不懂：换成可读型号（专业模式再附号段）
          InfoRow({
            label: '适用机型',
            value: this.developerMode
              ? `${PresetPage.deviceLabel(this.detailDevice)}（型号 ${this.detailDevice}）`
              : PresetPage.deviceLabel(this.detailDevice)
          })
          InfoRow({ label: '宽高比', value: this.detailRatio })
          InfoRow({ label: '按键数', value: `${this.detailKeys.length}` })
          // 虚拟坐标系是技术细节，只在专业模式显示
          if (this.developerMode) {
            InfoRow({ label: '虚拟坐标系', value: `${MappingConst.VIRTUAL_WIDTH} × ${MappingConst.VIRTUAL_HEIGHT}` })
          }
          Divider().color($r('app.color.divider'))
          List({ space: 2 }) {
            ForEach(this.detailKeys, (k: MappingKey) => {
              ListItem() {
                Row({ space: 8 }) {
                  // #id / type N / x,y 是技术细节，只在专业模式显示；默认只留「键名」
                  if (this.developerMode) {
                    Text(`#${k.id}`)
                      .fontSize(10)
                      .fontColor($r('app.color.text_tertiary'))
                      .width(36)
                  }
                  Text(PresetCodec.keyDisplayName(k.keyRaw))
                    .fontSize(11)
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
                .padding({ top: 3, bottom: 3 })
              }
            }, (k: MappingKey, idx: number) => `${idx}-${k.id}-${k.keyRaw}`)
          }
          .height(200)
          .scrollBar(BarState.Auto)

          // 载入到编辑器：预置 → .d 文本 → AppStorage 暂存 → 编辑器页 aboutToAppear 载入并写映射。
          // （此前 doImport 只解析展示、结果丢弃——映射页删除后「预置→编辑器→写入键盘」链路断裂，这是补环）
          Button('进入编辑器微调')
            .width('100%')
            .height($r('app.float.touch_min'))
            .fontSize(14)
            .backgroundColor($r('app.color.brand'))
            .fontColor($r('app.color.text_on_brand'))
            .onClick(() => {
              this.loadIntoEditor();
            })
            .accessibilityText('进入编辑器微调；已连接时直接进入键位设置，未连接时先暂存')
          // 一键应用（#82-2）：确认后直接写 0x2102 A 空间（写前备份、写后回读校验）
          Button(this.applying ? '正在写入键盘…' : '直接写入键盘（推荐）')
            .width('100%')
            .height($r('app.float.touch_min'))
            .fontSize(14)
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .enabled(!this.applying)
            .onClick(() => {
              this.askApplyDetail();
            })
            .accessibilityText('直接写入键盘：把当前方案写入键盘配置 1（常用 / 自动），会覆盖当前映射')
          // #59：说明暂存语义（AppStorage 仅本次进程内有效），避免「已载入到编辑器」误导
          Text('已连接：直接进入键位设置并载入；未连接：先暂存，连接后进入键位设置会自动载入。')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .lineHeight(16)

          // iOS F3：把当前方案复制一份到「我的配置」（本地存档），之后可再编辑/重命名
          Button('添加到我的配置')
            .width('100%')
            .height($r('app.float.touch_min'))
            .fontSize(13)
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .onClick(() => {
              this.addToMyConfigs();
            })
            .accessibilityText('把当前方案保存一份到我的配置')

          ActionTile({
            title: '导出为文件（.d）',
            desc: '保存当前方案到系统文件管理器',
            onTap: (): void => {
              this.exportToFile();
            }
          })

          Row({ space: 10 }) {
            ActionTile({
              title: '复制成文本',
              desc: '格式和安卓版一致',
              onTap: (): void => {
                this.exportSelected();
              }
            })
              .layoutWeight(1)
            ActionTile({
              title: '复制原始数据',
              desc: '给排障用',
              onTap: (): void => {
                this.copyText(this.detailJson);
              }
            })
              .layoutWeight(1)
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  importCard(): void {
    SectionCard({ title: '导入方案', subtitle: '粘贴安卓版的配置文本' }) {
      Column({ space: 8 }) {
        TextArea({ text: this.importText, placeholder: '粘贴内容，例如：3/16:9/官方预设/{"keys":[...]}' })
          .height(100)
          .fontSize(11)
          .backgroundColor($r('app.color.bg_card_alt'))
          .borderRadius($r('app.float.radius_chip'))
          .onChange((v: string) => {
            this.importText = v;
          })
        ActionTile({
          title: '从文件导入（.d/.json/.txt）',
          desc: '用系统文件选择器选择安卓方案文件',
          onTap: (): void => {
            this.importFromFile();
          }
        })
        Row({ space: 10 }) {
          ActionTile({
            title: '识别',
            desc: '检查格式和坐标',
            primary: true,
            onTap: (): void => {
              this.doImport();
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '清空',
            desc: '清空输入与结果',
            onTap: (): void => {
              this.importText = '';
              this.importResult = '';
            }
          })
            .layoutWeight(1)
        }
        .width('100%')
        if (this.importResult.length > 0) {
          Text(this.importResult)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .padding(10)
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_chip'))
        }
      }
      .width('100%')
    }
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
    const snap: ConnSnapshot = this.session.snapshot();
    if (snap.capability.type >= 0) {
      m.deviceType = snap.capability.type;
    }
    if (snap.firmwareMajor >= 0 && snap.firmwareMinor >= 0 && snap.firmwareGit >= 0) {
      m.firmwareMajor = snap.firmwareMajor;
      m.firmwareMinor = snap.firmwareMinor;
      m.firmwareGit = snap.firmwareGit;
    }
    m.strategyCode = 0;
    m.slot = XyConst.SLOT_A;
    m.screenMin = this.screenMin();
  }

  /** 连接前预检：未连接明确提示先连接，不打开确认框 */
  private canApplyNow(): boolean {
    if (this.applying) {
      return false;
    }
    if (!this.session.snapshot().connected) {
      showToast(this.getUIContext(), '请先连接键盘，再应用到外设', AppConst.TOAST_DEFAULT_MS);
      return false;
    }
    return true;
  }

  /** 把 MappingPreset 物化为可写入的 EditMapping（走编辑器同一条 fromPresetText 链路） */
  private presetToMapping(preset: MappingPreset): EditMapping | null {
    const snap: ConnSnapshot = this.session.snapshot();
    const deviceType: number = snap.capability.type >= 0 ? snap.capability.type : preset.device;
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
    const list: Array<HjModelInfo> = HjDeviceName.candidates();
    const names: Array<string> = [];
    for (let i = 0; i < list.length; i++) {
      if (list[i].type === device && names.indexOf(list[i].label) < 0) {
        names.push(list[i].label);
      }
    }
    return names.length > 0 ? names.join(' / ') : '其他机型';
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
        this.confirmApply(mapping, PresetPage.metaLabel(meta), r.preset.ratio);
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
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '当前没有可应用的方案', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const preset: MappingPreset = new MappingPreset();
    preset.device = this.detailDevice;
    preset.ratio = this.detailRatio;
    preset.title = this.detailTitle;
    preset.game = this.detailGame;
    preset.keys = this.detailKeys;
    preset.rawJson = this.detailJson;
    const mapping: EditMapping | null = this.presetToMapping(preset);
    if (mapping !== null) {
      this.confirmApply(mapping, this.detailTitle.length > 0 ? this.detailTitle : '当前方案', this.detailRatio);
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
    this.syncDeviceProfile(mapping);
    this.confirmApply(mapping, meta.title.length > 0 ? meta.title : meta.name, mapping.ratio);
  }

  /** iOS F3：「添加到我的配置」——把当前详情方案保存成一份本地存档（不改设备、不覆盖已有存档） */
  private addToMyConfigs(): void {
    if (this.detailKeys.length === 0) {
      showToast(this.getUIContext(), '当前没有可保存的方案', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    const preset: MappingPreset = new MappingPreset();
    preset.device = this.detailDevice;
    preset.ratio = this.detailRatio;
    preset.title = this.detailTitle;
    preset.game = this.detailGame;
    preset.keys = this.detailKeys;
    preset.rawJson = this.detailJson;
    const mapping: EditMapping | null = this.presetToMapping(preset);
    if (mapping === null) {
      return;
    }
    const base: string = (this.detailGameName.length > 0 ? this.detailGameName + ' · ' : '') +
      (this.detailTitle.length > 0 ? this.detailTitle : '推荐配置');
    const name: string = this.uniqueSavedName(base);
    mapping.title = name;
    mapping.desc = '从推荐配置添加';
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
    while (n < 100) {
      let hit: boolean = false;
      for (let i = 0; i < existing.length; i++) {
        if (existing[i].name === candidate) {
          hit = true;
          break;
        }
      }
      if (!hit) {
        break;
      }
      const suffix: string = `（${n}）`;
      candidate = clean.substring(0, Math.max(1, 40 - suffix.length)) + suffix;
      n++;
    }
    return candidate;
  }

  /** 覆盖 A 空间前必须确认（#82 红线：不允许没确认就覆盖用户 A 空间） */
  private confirmApply(mapping: EditMapping, label: string, ratio: string = ''): void {
    const issues: Array<string> = EditCodec.validate(mapping);
    // code 中-4：把宏校验并入写前校验，宏不合法（缺宏/缺动作/超槽位）时阻止一键应用
    const macroIssues: Array<string> = MacroStore.validateForWrite(mapping);
    for (let i = 0; i < macroIssues.length; i++) {
      issues.push(macroIssues[i]);
    }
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
    const message: string = `将把「${label}」（${mapping.controls.length} 个按键）写入键盘` +
      `${PresetPage.APPLY_SPACE_LABEL}，覆盖当前映射。${ratioNote}是否继续？`;
    try {
      this.getUIContext().showAlertDialog({
        title: '直接写入键盘',
        message: message,
        primaryButton: {
          value: '覆盖并写入',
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
    if (!this.session.snapshot().connected) {
      showToast(this.getUIContext(), '请先连接键盘，再应用到外设', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    this.applying = true;
    try {
      // 确认期间设备画像/连接可能变化：写入前按最新快照再同步一次并复校验
      this.syncDeviceProfile(mapping);
      const issues: Array<string> = EditCodec.validate(mapping);
      const macroIssues: Array<string> = MacroStore.validateForWrite(mapping);
      for (let i = 0; i < macroIssues.length; i++) {
        issues.push(macroIssues[i]);
      }
      if (issues.length > 0) {
        showToast(this.getUIContext(), `无法应用：${issues[0]}`, AppConst.TOAST_LONG_MS);
        return;
      }
      // 与 EditorPage.doWrite 同口径：写前把宏库顺序整理成槽位顺序（不改任何字节）
      MacroStore.normalizeLibraryOrder(mapping);
      const screenMin: number = this.screenMin();
      const cfg = EditCodec.toXy(mapping, screenMin);
      cfg.slot = XyConst.SLOT_A;
      const blob: Uint8Array = XiaoyaoCodec.encode(cfg, screenMin);
      if (XiaoyaoCodec.lastEncodeTruncated) {
        showToast(this.getUIContext(), '内容太长，已停止（避免写坏键盘）', AppConst.TOAST_LONG_MS);
        return;
      }
      if (blob.length > XyConst.MAX_BLOB) {
        showToast(this.getUIContext(), this.developerMode
          ? `编码后 ${blob.length} 字节，超过 ${XyConst.MAX_BLOB} 上限`
          : '内容太长，已停止（避免写坏键盘）', AppConst.TOAST_LONG_MS);
        return;
      }
      // 写前备份 A 空间；读失败 != 空间为空 → 无备份不允许覆盖
      const before: Uint8Array = await this.session.readDeviceMap(XyConst.SLOT_A);
      if (before.length > 0) {
        SettingsStore.setXyBackup(XyConst.SLOT_A, PresetPage.bytesToHex(before));
        AppLog.info('xy', `预置页写入前已备份 A 空间（${before.length} 字节）`);
      } else {
        const readErr: number = this.session.getLastMapReadError();
        if (readErr !== 0) {
          showToast(this.getUIContext(), this.developerMode
            ? `写前回读失败（错误码 ${readErr}），无法备份，已取消写入；请靠近键盘后重试`
            : '写前读取失败，无法备份，已取消写入；请靠近键盘后重试', AppConst.TOAST_LONG_MS);
          AppLog.warn('xy', `预置页写前回读失败（${readErr}），取消写入`);
          return;
        }
        AppLog.info('xy', '预置页写前 A 空间为空（读取成功，按首次写入处理）');
      }
      const rc: number = await this.session.writeDeviceConfig(blob, cfg.support);
      const rcText: string = XyConst.describeError(rc);
      if (rc !== XyConst.ERR_OK) {
        showToast(this.getUIContext(),
          this.developerMode ? `写入失败（返回码 ${rc}）：${rcText}` : `写入失败：${rcText}`, AppConst.TOAST_LONG_MS);
        return;
      }
      // 写后回读逐字节比对；header[3] 是调用方传值，设备回读恒为 0，跳过
      const after: Uint8Array = await this.session.readDeviceMap(XyConst.SLOT_A);
      if (after.length === 0) {
        showToast(this.getUIContext(), `写入${rcText}，但读回来是空的（可能没真的写进去）`, AppConst.TOAST_LONG_MS);
        return;
      }
      let diff: number = 0;
      const n: number = Math.min(after.length, blob.length);
      for (let i = 0; i < n; i++) {
        if (i === XiaoyaoCodec.HEADER_CALLER_OFFSET) {
          continue;
        }
        if (after[i] !== blob[i]) {
          diff++;
        }
      }
      diff += Math.abs(after.length - blob.length);
      if (diff === 0) {
        // code 中-4：映射写入一致后还要按 plans 写 0x2100（按键宏）；没有宏时不写。
        // 参考 EditorPage.writeDeviceMacros：宏失败不报成功、不刷新「当前生效方案」。
        const plans: Array<MacroWritePlan> = MacroStore.plansForWrite(mapping, screenMin);
        let macroFail: string = '';
        for (let i = 0; i < plans.length; i++) {
          const p: MacroWritePlan = plans[i];
          if (p.bytes.length === 0 || p.bytes.length > MacroCodec.MAX_BYTES) {
            macroFail = `映射已写入，但按键宏「${p.macro.name}」数据异常，已停止写入；请到编辑器检查该按键宏`;
            AppLog.warn('xy', `预置页按键宏编码长度异常（${p.bytes.length} 字节，槽位 ${p.slot}）`);
            break;
          }
          const mrc: number = await this.session.writeXiaoyaoMacro(p.bytes, p.slot);
          if (mrc !== 0) {
            macroFail = this.developerMode
              ? `映射已写入，但按键宏「${p.macro.name}」写入失败（槽位 ${p.slot}，返回码 ${mrc}：` +
                `${XyConst.describeError(mrc)}）；请靠近键盘后重试`
              : `映射已写入，但按键宏「${p.macro.name}」写入失败；请靠近键盘后重试`;
            AppLog.warn('xy', `预置页按键宏写入失败：${p.macro.name} slot=${p.slot} rc=${mrc}`);
            break;
          }
          AppLog.info('xy', `预置页按键宏「${p.macro.name}」已写入 0x2100 槽位 ${p.slot}（${p.bytes.length} 字节）`);
        }
        if (macroFail.length > 0) {
          showToast(this.getUIContext(), macroFail, AppConst.TOAST_LONG_MS);
        } else {
          const macroText: string = plans.length > 0 ? `，按键宏 ${plans.length} 个` : '';
          const bytesText: string = this.developerMode ? `（${blob.length} 字节）` : '';
          showToast(this.getUIContext(),
            `已写入键盘${PresetPage.APPLY_SPACE_LABEL}并校验一致${macroText}${bytesText}`, AppConst.TOAST_LONG_MS);
          this.rememberApplied(label);
        }
      } else {
        showToast(this.getUIContext(),
          this.developerMode
            ? `已写入但回读不一致：差异 ${diff} 字节（返回码 ${rc}：${rcText}）`
            : '已写入，但回读校验不一致，请重试', AppConst.TOAST_LONG_MS);
      }
      AppLog.info('xy', `预置页一键应用 A 空间：rc=${rc}（${rcText}），${blob.length} 字节，diff=${diff}`);
    } catch (e) {
      if (XiaoyaoCodec.lastEncodeTruncated) {
        showToast(this.getUIContext(), '内容太长，已停止（避免写坏键盘）', AppConst.TOAST_LONG_MS);
      } else {
        const err: BusinessError = e as BusinessError;
        AppLog.warn('xy', `预置页应用 A 空间异常：code=${err.code} message=${err.message}`, e);
        showToast(this.getUIContext(), `应用失败：${err.code} ${err.message}`, AppConst.TOAST_LONG_MS);
      }
    } finally {
      this.applying = false;
    }
  }

  private static bytesToHex(bytes: Uint8Array): string {
    let s: string = '';
    for (let i = 0; i < bytes.length; i++) {
      const h: string = bytes[i].toString(16).toUpperCase();
      s += (h.length < 2 ? '0' + h : h) + (i === bytes.length - 1 ? '' : ' ');
    }
    return s;
  }

  /**
   * #59：把选中的预置序列化后经 AppStorage 传给编辑器（编辑器 aboutToAppear 消费）。
   * 已连接 → 直接进入编辑器（此时 toast 才可以说「已载入到编辑器」）；
   * 未连接 → 首页没有「键位设置」入口，不能假装已经载入，明确告知是暂存（仅本次运行有效）。
   */
  private loadIntoEditor(): void {
    const preset: MappingPreset = new MappingPreset();
    preset.device = this.detailDevice;
    preset.ratio = this.detailRatio;
    preset.title = this.detailTitle;
    preset.game = this.detailGame;
    preset.keys = this.detailKeys;
    preset.rawJson = this.detailJson;
    AppStorage.setOrCreate('editor.pendingPreset', PresetCodec.serialize(preset));
    if (HjSession.get().snapshot().connected) {
      if (this.pathStack !== undefined) {
        this.pathStack.pushPath({ name: RouteName.EDITOR });
        showToast(this.getUIContext(), '已载入到编辑器', AppConst.TOAST_DEFAULT_MS);
      } else {
        showToast(this.getUIContext(), '已暂存；请进入键位设置载入', AppConst.TOAST_LONG_MS);
      }
      return;
    }
    showToast(this.getUIContext(), '已暂存；连接键盘后进入键位设置会自动载入', AppConst.TOAST_LONG_MS);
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
    const result: PresetParseResult = text.startsWith('{')
      ? PresetCodec.parseJsonString('imported', text)
      : PresetCodec.parseFileText(text);
    if (!result.ok) {
      this.importResult = `解析失败：${result.error}`;
      return false;
    }
    const warn: string = result.warnings.length > 0 ? `；警告 ${result.warnings.length} 条：${result.warnings[0]}` : '';
    this.importResult =
      `解析成功：${result.preset.title}（${result.preset.keys.length} 键，适用机型 ` +
      `${PresetPage.deviceLabel(result.preset.device)}，比例 ${result.preset.ratio}）${warn}`;
    // #29：把导入结果接到详情/载入链路，避免「解析成功但无处可用」
    this.detailTitle = result.preset.title;
    this.detailDevice = result.preset.device;
    this.detailRatio = result.preset.ratio;
    this.detailGame = result.preset.game;
    this.detailGameName = '';
    this.detailKeys = result.preset.keys;
    this.detailJson = result.preset.rawJson;
    this.selectedKey = '';
    return true;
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
      const preset: MappingPreset = new MappingPreset();
      preset.device = this.detailDevice;
      preset.ratio = this.detailRatio;
      preset.title = this.detailTitle;
      preset.game = this.detailGame;
      preset.keys = this.detailKeys;
      preset.rawJson = this.detailJson;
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

  private async exportSelected(): Promise<void> {
    const preset: MappingPreset = new MappingPreset();
    preset.device = this.detailDevice;
    preset.ratio = this.detailRatio;
    preset.title = this.detailTitle;
    preset.game = this.detailGame;
    preset.keys = this.detailKeys;
    preset.rawJson = this.detailJson;
    await this.copyText(PresetCodec.serialize(preset));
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
