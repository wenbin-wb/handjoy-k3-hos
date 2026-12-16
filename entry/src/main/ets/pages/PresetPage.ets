/**
 * 映射预置页：内置预设浏览 + 原版 .d 文本导入解析 + 导出。
 * 数据层：mapping/PresetLibrary + PresetCodec（由独立模块提供，页面只负责展示与交互）。
 * 说明：鸿蒙端无法注入触摸，这里提供「配置数据可读、可校验、可导出」能力，便于与原安卓版配置互通。
 */
import { common } from '@kit.AbilityKit';
import { AppConst } from '../common/AppConst';
import { fileIo, picker } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { resourceManager } from '@kit.LocalizationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PresetCodec } from '../mapping/PresetCodec';
import { MappingKey, MappingPreset, PresetParseResult, MappingConst } from '../mapping/MappingTypes';
import { PresetLibrary, PresetMeta } from '../mapping/PresetLibrary';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { HjSession } from '../ble/HjSession';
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
  private pathStack: NavPathStack | undefined = undefined;

  aboutToAppear(): void {
    this.developerMode = HjSession.get().snapshot().developerMode;
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.loadList();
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
        this.detailCard()
        this.importCard()
      }
    }
    .title($r('app.string.nav_preset'))
    .onReady((ctx: NavDestinationContext) => {
      this.pathStack = ctx.pathStack;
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
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .onClick(() => {
              this.selectIndex(idx);
            })
            .accessibilityText(`预设 ${meta.title}，${meta.keyCount} 个键位`)
            Divider().color($r('app.color.divider'))
          }, (meta: PresetMeta, idx: number) => `${idx}-${meta.name}`)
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
            .height(42)
            .fontSize(14)
            .backgroundColor($r('app.color.brand'))
            .fontColor(Color.White)
            .onClick(() => {
              this.loadIntoEditor();
            })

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

  /** 把选中的预置序列化后经 AppStorage 传给编辑器载入（编辑器 aboutToAppear 消费），然后返回。 */
  private loadIntoEditor(): void {
    const preset: MappingPreset = new MappingPreset();
    preset.device = this.detailDevice;
    preset.ratio = this.detailRatio;
    preset.title = this.detailTitle;
    preset.game = this.detailGame;
    preset.keys = this.detailKeys;
    preset.rawJson = this.detailJson;
    AppStorage.setOrCreate('editor.pendingPreset', PresetCodec.serialize(preset));
    showToast(this.getUIContext(), '已载入到编辑器');
    if (this.pathStack !== undefined) {
      this.pathStack.pop();
    } else {
      // 无栈可退（直接打开的场景）提示手动返回
      showToast(this.getUIContext(), '请返回键位设置查看');
    }
  }

  private doImport(): void {
    const text: string = this.importText.trim();
    if (text.length === 0) {
      this.importResult = '请输入要解析的内容';
      return;
    }
    const result: PresetParseResult = text.startsWith('{')
      ? PresetCodec.parseJsonString('imported', text)
      : PresetCodec.parseFileText(text);
    if (!result.ok) {
      this.importResult = `解析失败：${result.error}`;
      return;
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
      this.doImport();
      showToast(this.getUIContext(), '已读取文件并解析');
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
      options.newFileNames = [`${this.detailTitle.length > 0 ? this.detailTitle : 'handjoy'}.d`];
      const uris: Array<string> = await documentPicker.save(options);
      if (uris.length === 0) {
        return;
      }
      const file: fileIo.File = fileIo.openSync(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE);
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
      showToast(this.getUIContext(), `复制失败：${(e as BusinessError).code}`);
    }
  }
}
