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
import { PresetLibrary, PresetMeta } from '../mapping/PresetLibrary';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { HjSession, ConnSnapshot, HjListener } from '../ble/HjSession';
import { XyConst } from '../common/XyUuids';
import { XyPresetBridge } from '../protocol/XyPresetBridge';
import { EditCodec, EditConst } from '../protocol/EditCodec';
import { EditMapping } from '../protocol/EditModel';
import { XiaoyaoCodec } from '../protocol/XiaoyaoCodec';
import { EditStore, EditedMappingMeta } from '../common/EditStore';
import { SettingsStore } from '../common/SettingsStore';
import { SectionCard, InfoRow, StatusChip, ActionTile, EmptyTip, LoadingRow } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';
import { AppLog } from '../common/AppLog';

@Component
export struct PresetPage {
  @State tier: number = ScreenTier.COMPACT;
  @State metas: Array<PresetMeta> = [];
  @State selected: number = -1;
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

  aboutToAppear(): void {
    this.developerMode = HjSession.get().snapshot().developerMode;
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.connected = this.session.snapshot().connected;
    this.listener.onState = (s: ConnSnapshot): void => {
      this.connected = s.connected;
    };
    this.session.addListener(this.listener);
    this.loadSaved();
    this.loadList();
  }

  aboutToDisappear(): void {
    this.session.removeListener(this.listener);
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
      this.metas = await PresetLibrary.listBuiltin(this.rm());
    } catch (e) {
      AppLog.warn('ui', `读取内置预设失败：${(e as BusinessError).code}`, e);
      this.detailError = `读取内置预设失败：${(e as BusinessError).code}`;
    }
    this.loading = false;
    if (this.metas.length > 0 && this.selected < 0) {
      await this.selectIndex(0);
    }
  }

  private async selectIndex(idx: number): Promise<void> {
    if (idx < 0 || idx >= this.metas.length) {
      return;
    }
    this.selected = idx;
    const meta: PresetMeta = this.metas[idx];
    const r: PresetParseResult = await PresetLibrary.loadBuiltin(this.rm(), meta.name);
    if (!r.ok) {
      this.detailError = r.error;
      this.detailKeys = [];
      return;
    }
    this.detailError = '';
    this.detailTitle = r.preset.title.length > 0 ? r.preset.title : meta.name;
    this.detailGame = r.preset.game;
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
    SectionCard({ title: '内置方案', subtitle: `${this.metas.length} 个` }) {
      Column({ space: 6 }) {
        Text('这些是安卓版 App 自带的键位方案，可以直接用。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if (this.metas.length === 0) {
          if (this.loading) {
            LoadingRow('正在读取内置预设…')
          } else {
            EmptyTip('没有可用的内置预设')
          }
        } else {
          ForEach(this.metas, (meta: PresetMeta, idx: number) => {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text(meta.title.length > 0 ? meta.title : meta.name)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                Text(`${meta.game} · ${meta.keyCount} 键`)
                  .fontSize(10)
                  .fontColor($r('app.color.text_tertiary'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              StatusChip({ text: this.selected === idx ? '当前' : '查看', kind: this.selected === idx ? 1 : 0 })
              // 一键应用（#82-2）：已连接才可用；未连接点击给出「先连接」提示
              Text(this.applying ? '写入中…' : '应用')
                .fontSize(12)
                .fontColor(this.connected ? $r('app.color.brand_text') : $r('app.color.text_tertiary'))
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .backgroundColor($r('app.color.brand_soft'))
                .borderRadius($r('app.float.radius_chip'))
                .constraintSize({ minHeight: $r('app.float.touch_min') })
                .enabled(!this.applying)
                .onClick(() => {
                  this.askApplyBuiltin(idx);
                })
                .accessibilityText(`应用预设 ${meta.title} 到外设 A 空间`)
                .accessibilityRole(AccessibilityRoleType.BUTTON)
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.selectIndex(idx);
            })
            .accessibilityText(`预设 ${meta.title}，${meta.keyCount} 个键位`)
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .accessibilitySelected(this.selected === idx)
            Divider().color($r('app.color.divider'))
          }, (meta: PresetMeta, idx: number) => `${idx}-${meta.name}`)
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

              Text(this.applying ? '写入中…' : '应用')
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
                .accessibilityText(`应用本地配置 ${meta.title} 到外设 A 空间`)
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
          InfoRow({ label: '游戏包名', value: this.detailGame })
          InfoRow({ label: '适用机型', value: `${this.detailDevice}` })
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
                  Text(`#${k.id}`)
                    .fontSize(10)
                    .fontColor($r('app.color.text_tertiary'))
                    .width(36)
                  Text(PresetCodec.keyDisplayName(k.keyRaw))
                    .fontSize(11)
                    .fontColor($r('app.color.text_primary'))
                    .layoutWeight(1)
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
                .width('100%')
                .padding({ top: 3, bottom: 3 })
              }
            }, (k: MappingKey, idx: number) => `${idx}-${k.id}-${k.keyRaw}`)
          }
          .height(200)
          .scrollBar(BarState.Auto)

          // 载入到编辑器：预置 → .d 文本 → AppStorage 暂存 → 编辑器页 aboutToAppear 载入并写映射。
          // （此前 doImport 只解析展示、结果丢弃——映射页删除后「预置→编辑器→写入键盘」链路断裂，这是补环）
          Button('载入到编辑器')
            .width('100%')
            .height($r('app.float.touch_min'))
            .fontSize(14)
            .backgroundColor($r('app.color.brand'))
            .fontColor($r('app.color.text_on_brand'))
            .onClick(() => {
              this.loadIntoEditor();
            })
            .accessibilityText('载入到编辑器；已连接时直接进入键位设置，未连接时先暂存')
          // 一键应用（#82-2）：确认后直接写 0x2102 A 空间（写前备份、写后回读校验）
          Button(this.applying ? '正在写入 A 空间…' : '应用到外设（A 空间）')
            .width('100%')
            .height($r('app.float.touch_min'))
            .fontSize(14)
            .backgroundColor($r('app.color.btn_secondary_bg'))
            .fontColor($r('app.color.text_primary'))
            .enabled(!this.applying)
            .onClick(() => {
              this.askApplyDetail();
            })
            .accessibilityText('把当前方案应用到外设 A 空间，会覆盖 A 空间当前映射')
          // #59：说明暂存语义（AppStorage 仅本次进程内有效），避免「已载入到编辑器」误导
          Text('已连接：直接进入键位设置并载入；未连接：先暂存，连接后进入键位设置会自动载入。')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .lineHeight(16)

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

  private askApplyBuiltin(idx: number): void {
    if (idx < 0 || idx >= this.metas.length || !this.canApplyNow()) {
      return;
    }
    const meta: PresetMeta = this.metas[idx];
    PresetLibrary.loadBuiltin(this.rm(), meta.name).then((r: PresetParseResult): void => {
      if (!r.ok) {
        showToast(this.getUIContext(), `预置读取失败：${r.error}`, AppConst.TOAST_LONG_MS);
        return;
      }
      const mapping: EditMapping | null = this.presetToMapping(r.preset);
      if (mapping !== null) {
        this.confirmApply(mapping, meta.title.length > 0 ? meta.title : meta.name);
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
      this.confirmApply(mapping, this.detailTitle.length > 0 ? this.detailTitle : '当前方案');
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
    this.confirmApply(mapping, meta.title.length > 0 ? meta.title : meta.name);
  }

  /** 覆盖 A 空间前必须确认（#82 红线：不允许没确认就覆盖用户 A 空间） */
  private confirmApply(mapping: EditMapping, label: string): void {
    const issues: Array<string> = EditCodec.validate(mapping);
    if (issues.length > 0) {
      showToast(this.getUIContext(), `无法应用：${issues[0]}`, AppConst.TOAST_LONG_MS);
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '应用到外设（A 空间）',
        message: `将把「${label}」（${mapping.controls.length} 个按键）写入键盘 A 空间，` +
          '覆盖 A 空间当前映射。是否继续？',
        primaryButton: {
          value: '覆盖并应用',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doApply(mapping);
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

  private async doApply(mapping: EditMapping): Promise<void> {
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
      if (issues.length > 0) {
        showToast(this.getUIContext(), `无法应用：${issues[0]}`, AppConst.TOAST_LONG_MS);
        return;
      }
      const screenMin: number = this.screenMin();
      const cfg = EditCodec.toXy(mapping, screenMin);
      cfg.slot = XyConst.SLOT_A;
      const blob: Uint8Array = XiaoyaoCodec.encode(cfg, screenMin);
      if (XiaoyaoCodec.lastEncodeTruncated) {
        showToast(this.getUIContext(), '内容太长，已停止（避免写坏键盘）', AppConst.TOAST_LONG_MS);
        return;
      }
      if (blob.length > XyConst.MAX_BLOB) {
        showToast(this.getUIContext(), `编码后 ${blob.length} 字节，超过 ${XyConst.MAX_BLOB} 上限`,
          AppConst.TOAST_LONG_MS);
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
          showToast(this.getUIContext(),
            `写前回读失败（错误码 ${readErr}），无法备份，已取消写入；请靠近键盘后重试`, AppConst.TOAST_LONG_MS);
          AppLog.warn('xy', `预置页写前回读失败（${readErr}），取消写入`);
          return;
        }
        AppLog.info('xy', '预置页写前 A 空间为空（读取成功，按首次写入处理）');
      }
      const rc: number = await this.session.writeDeviceConfig(blob, cfg.support);
      const rcText: string = XyConst.describeError(rc);
      if (rc !== XyConst.ERR_OK) {
        showToast(this.getUIContext(), `写入失败（返回码 ${rc}）：${rcText}`, AppConst.TOAST_LONG_MS);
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
        showToast(this.getUIContext(), `已应用到外设 A 空间并校验一致（${blob.length} 字节）`, AppConst.TOAST_LONG_MS);
      } else {
        showToast(this.getUIContext(),
          `已写入 A 空间但回读不一致：差异 ${diff} 字节（返回码 ${rc}：${rcText}）`, AppConst.TOAST_LONG_MS);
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
      `解析成功：${result.preset.title}（${result.preset.keys.length} 键，型号 ${result.preset.device}，比例 ${result.preset.ratio}）${warn}`;
    // #29：把导入结果接到详情/载入链路，避免「解析成功但无处可用」
    this.detailTitle = result.preset.title;
    this.detailDevice = result.preset.device;
    this.detailRatio = result.preset.ratio;
    this.detailGame = result.preset.game;
    this.detailKeys = result.preset.keys;
    this.detailJson = result.preset.rawJson;
    this.selected = -1;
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
