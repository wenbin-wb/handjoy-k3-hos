/**
 * 诊断页：协议自检、环境信息、诊断日志导出。
 * 自检不依赖真实硬件（构造帧→解析），用于验证协议实现；日志用于真机联调取证。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HjSession } from '../ble/HjSession';
import { HjSelfTest, SelfTestItem, SelfTestReport } from '../protocol/HjSelfTest';
import { runPresetSelfTest, runPresetLibrarySelfTest, PresetTestItem } from '../mapping/PresetSelfTest';
import { runXiaoyaoSelfTest, XyTestItem } from '../protocol/XiaoyaoSelfTest';
import { runXyBridgeTest, XyBridgeTestItem } from '../protocol/XyPresetBridgeTest';
import { runMacroSelfTest, MacroTestItem } from '../protocol/MacroSelfTest';
import { runEditSelfTest, EditTestItem } from '../protocol/EditSelfTest';
import { resourceManager } from '@kit.LocalizationKit';
import { common } from '@kit.AbilityKit';
import { AppLog, LogEntry } from '../common/AppLog';
import { AppConst } from '../common/AppConst';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, InfoRow, ActionTile, EmptyTip, LoadingRow } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';

@Component
export struct DiagnosePage {
  @State tier: number = ScreenTier.COMPACT;
  @State report: SelfTestReport = new SelfTestReport();
  @State logs: Array<LogEntry> = [];
  @State logVersion: number = 0;
  @State presetItems: Array<PresetTestItem> = [];
  @State xyItems: Array<XyTestItem> = [];
  @State bridgeItems: Array<XyBridgeTestItem> = [];
  @State macroItems: Array<MacroTestItem> = [];
  @State editItems: Array<EditTestItem> = [];
  @State onlyError: boolean = false;
  /** #34：自检延后到首帧之后执行，并显示 loading，避免进页面卡首帧 */
  @State selfTestLoading: boolean = true;
  private selfTestTimer: number = -1;
  @State exportPath: string = '';

  private session: HjSession = HjSession.get();
  private refreshTimer: number = -1;
  private logCb: () => void = (): void => {
    this.scheduleRefresh();
  };

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.logs = AppLog.snapshot().reverse();
    AppLog.subscribe(this.logCb);
    // #34：先让首帧渲染 LoadingRow，再在下一轮事件循环跑全量自检
    this.selfTestLoading = true;
    this.selfTestTimer = setTimeout(() => {
      this.selfTestTimer = -1;
      this.runAll();
      this.selfTestLoading = false;
    }, 50);
  }

  aboutToDisappear(): void {
    AppLog.unsubscribe(this.logCb);
    if (this.selfTestTimer !== -1) {
      clearTimeout(this.selfTestTimer);
      this.selfTestTimer = -1;
    }
    if (this.refreshTimer !== -1) {
      clearTimeout(this.refreshTimer);
      this.refreshTimer = -1;
    }
  }

  private scheduleRefresh(): void {
    if (this.refreshTimer !== -1) {
      return;
    }
    this.refreshTimer = setTimeout(() => {
      this.refreshTimer = -1;
      this.logs = AppLog.snapshot().reverse();
      this.logVersion = AppLog.version();
    }, 250);
  }

  private runAll(): void {
    const type: number = this.session.snapshot().capability.type;
    this.report = HjSelfTest.run(type);
    this.presetItems = runPresetSelfTest();
    this.runLibrarySelfTest();
    this.xyItems = runXiaoyaoSelfTest();
    this.bridgeItems = runXyBridgeTest();
    this.macroItems = runMacroSelfTest();
    this.editItems = runEditSelfTest();
  }

  /** 异步补充「内置预置资源可读性」自检 */
  private async runLibrarySelfTest(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const rm: resourceManager.ResourceManager = ctx.resourceManager;
      const items: Array<PresetTestItem> = await runPresetLibrarySelfTest(rm);
      this.presetItems = this.presetItems.concat(items);
    } catch (e) {
      AppLog.warn('biz', '预置资源自检失败', e);
    }
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier }) {
        if (this.selfTestLoading) {
          LoadingRow('正在运行自检…')
        }
        this.selfTestCard()
        this.presetTestCard()
        this.xiaoyaoTestCard()
        this.bridgeTestCard()
        this.macroTestCard()
        this.editTestCard()
        this.envCard()
        this.logCard()
      }
    }
    .title($r('app.string.nav_diagnose'))
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  selfTestCard(): void {
    SectionCard({
      title: '协议自检',
      subtitle: this.report.allPass ? '全部通过' : `${this.report.passed}/${this.report.total}`
    }) {
      Column({ space: 8 }) {
        Text('用「构造帧 → 解析」验证 0x67 帧格式、校验和与各命令解析，不依赖真实硬件。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        Row({ space: 10 }) {
          ActionTile({
            title: '重新运行自检',
            desc: `${this.report.total} 项断言`,
            primary: true,
            onTap: (): void => {
              this.runAll();
              showToast(this.getUIContext(), `自检完成：${this.report.passed}/${this.report.total}`);
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        ForEach(this.report.items, (item: SelfTestItem) => {
          Row({ space: 8 }) {
            Text(item.pass ? '✓' : '✗')
              .fontSize(13)
              .fontColor(item.pass ? $r('app.color.success') : $r('app.color.danger'))
            Column({ space: 2 }) {
              Text(item.name)
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
              Text(`期望 ${item.expected} · 实际 ${item.actual}`)
                .fontSize(10)
                .fontColor(item.pass ? $r('app.color.text_tertiary') : $r('app.color.danger'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ top: 4, bottom: 4 })
          Divider().color($r('app.color.divider'))
        }, (item: SelfTestItem, idx: number) => `${idx}-${item.name}`)
      }
      .width('100%')
    }
  }


  @Builder
  presetTestCard(): void {
    SectionCard({
      title: '映射预置自检',
      subtitle: `${this.presetItems.filter((i: PresetTestItem) => i.pass).length}/${this.presetItems.length}`
    }) {
      Column({ space: 4 }) {
        if (this.presetItems.length === 0) {
          EmptyTip('暂无预置自检项')
        } else {
          ForEach(this.presetItems, (item: PresetTestItem) => {
            Row({ space: 8 }) {
              Text(item.pass ? '✓' : '✗')
                .fontSize(12)
                .fontColor(item.pass ? $r('app.color.success') : $r('app.color.danger'))
              Text(item.name)
                .fontSize(11)
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
              Text(item.pass ? '' : `${item.expected} ≠ ${item.actual}`)
                .fontSize(10)
                .fontColor($r('app.color.danger'))
            }
            .width('100%')
          }, (item: PresetTestItem, idx: number) => `p-${idx}-${item.name}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  xiaoyaoTestCard(): void {
    SectionCard({
      title: '逍遥模式编码自检',
      subtitle: `${this.xyItems.filter((i: XyTestItem) => i.pass).length}/${this.xyItems.length}`
    }) {
      Column({ space: 3 }) {
        if (this.xyItems.length === 0) {
          EmptyTip('暂无自检项')
        } else {
          ForEach(this.xyItems, (item: XyTestItem) => {
            Row({ space: 8 }) {
              Text(item.pass ? '✓' : '✗')
                .fontSize(12)
                .fontColor(item.pass ? $r('app.color.success') : $r('app.color.danger'))
              Text(item.name)
                .fontSize(10)
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
              Text(item.pass ? '' : `${item.expected} ≠ ${item.actual}`)
                .fontSize(9)
                .fontColor($r('app.color.danger'))
            }
            .width('100%')
          }, (item: XyTestItem, idx: number) => `xy-${idx}-${item.name}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  bridgeTestCard(): void {
    SectionCard({
      title: '预置→设备编码自检',
      subtitle: `${this.bridgeItems.filter((i: XyBridgeTestItem) => i.pass).length}/${this.bridgeItems.length}`
    }) {
      Column({ space: 3 }) {
        if (this.bridgeItems.length === 0) {
          EmptyTip('暂无自检项')
        } else {
          ForEach(this.bridgeItems, (item: XyBridgeTestItem) => {
            Row({ space: 8 }) {
              Text(item.pass ? '✓' : '✗')
                .fontSize(12)
                .fontColor(item.pass ? $r('app.color.success') : $r('app.color.danger'))
              Text(item.name)
                .fontSize(10)
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
              Text(item.pass ? '' : `${item.expected} ≠ ${item.actual}`)
                .fontSize(9)
                .fontColor($r('app.color.danger'))
            }
            .width('100%')
          }, (item: XyBridgeTestItem, idx: number) => `br-${idx}-${item.name}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  macroTestCard(): void {
    SectionCard({
      title: '宏编码自检',
      subtitle: `${this.macroItems.filter((i: MacroTestItem) => i.pass).length}/${this.macroItems.length}`
    }) {
      Column({ space: 3 }) {
        // #4：本仓无宏库/宏动作编辑，这里只验证编码器；明确提示避免用户以为可以下发宏
        Text('仅编码器自检；本版不下发宏（宏库与宏动作编辑未接入，已有宏映射原样保留）。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if (this.macroItems.length === 0) {
          EmptyTip('暂无自检项')
        } else {
          ForEach(this.macroItems, (item: MacroTestItem) => {
            Row({ space: 8 }) {
              Text(item.pass ? '✓' : '✗')
                .fontSize(12)
                .fontColor(item.pass ? $r('app.color.success') : $r('app.color.danger'))
              Text(item.name)
                .fontSize(10)
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
              Text(item.pass ? '' : `${item.expected} ≠ ${item.actual}`)
                .fontSize(9)
                .fontColor($r('app.color.danger'))
            }
            .width('100%')
          }, (item: MacroTestItem, idx: number) => `mc-${idx}-${item.name}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  editTestCard(): void {
    SectionCard({
      title: '映射编辑器自检',
      subtitle: `${this.editItems.filter((i: EditTestItem) => i.pass).length}/${this.editItems.length}`
    }) {
      Column({ space: 3 }) {
        if (this.editItems.length === 0) {
          EmptyTip('暂无自检项')
        } else {
          ForEach(this.editItems, (item: EditTestItem) => {
            Row({ space: 8 }) {
              Text(item.pass ? '✓' : '✗')
                .fontSize(12)
                .fontColor(item.pass ? $r('app.color.success') : $r('app.color.danger'))
              Text(item.name)
                .fontSize(10)
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
              Text(item.pass ? '' : `${item.expected} ≠ ${item.actual}`)
                .fontSize(9)
                .fontColor($r('app.color.danger'))
            }
            .width('100%')
          }, (item: EditTestItem, idx: number) => `ed-${idx}-${item.name}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  envCard(): void {
    SectionCard({ title: '环境信息' }) {
      Column({ space: 6 }) {
        InfoRow({ label: '应用版本', value: `v${AppConst.APP_VERSION}` })
        InfoRow({ label: '系统 API', value: `${deviceInfo.sdkApiVersion}` })
        InfoRow({ label: '设备型号', value: deviceInfo.productModel })
        InfoRow({ label: '系统版本', value: deviceInfo.osFullName })
        InfoRow({ label: '协议实现', value: '0x67 帧 · V1/V2 双栈' })
      }
      .width('100%')
    }
  }

  @Builder
  logCard(): void {
    SectionCard({ title: '诊断日志', subtitle: `${this.logs.length} 条` }) {
      Column({ space: 8 }) {
        Row({ space: 10 }) {
          Text(this.onlyError ? '只看错误' : '全部日志')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .onClick(() => {
              this.onlyError = !this.onlyError;
            })
          Blank()
          Text('复制')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .onClick(() => {
              this.copyLogs();
            })
          Text('导出文件')
            .fontSize(11)
            .fontColor($r('app.color.brand'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.exportLogFile();
            })
            .accessibilityText('把诊断日志导出为文件，可用 hdc 取走')
          Text('清空')
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              AppLog.clear();
              this.logs = [];
            })
        }
        .width('100%')

        if (this.exportPath.length > 0) {
          Text(`已导出：${this.exportPath}`)
            .fontSize(9)
            .fontFamily('monospace')
            .fontColor($r('app.color.success'))
            .width('100%')
        }
        if (this.filteredLogs().length === 0) {
          Text('暂无日志')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        } else {
          List({ space: 2 }) {
            ForEach(this.filteredLogs(), (entry: LogEntry) => {
              ListItem() {
                Row({ space: 6 }) {
                  Text(this.levelText(entry.level))
                    .fontSize(10)
                    .fontColor(this.levelColor(entry.level))
                    .fontFamily('monospace')
                  Text(entry.text)
                    .fontSize(10)
                    .fontColor($r('app.color.text_secondary'))
                    .layoutWeight(1)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding({ top: 2, bottom: 2 })
              }
            }, (entry: LogEntry, idx: number) => `${idx}-${entry.ts}-${entry.text}`)
          }
          .height(240)
          .scrollBar(BarState.Auto)
        }
      }
      .width('100%')
    }
  }

  private filteredLogs(): Array<LogEntry> {
    if (!this.onlyError) {
      return this.logs;
    }
    return this.logs.filter((e: LogEntry) => e.level >= 2);
  }

  private levelText(level: number): string {
    if (level === 3) {
      return 'E';
    }
    if (level === 2) {
      return 'W';
    }
    if (level === 1) {
      return 'I';
    }
    return 'D';
  }

  private levelColor(level: number): ResourceColor {
    if (level === 3) {
      return $r('app.color.danger');
    }
    if (level === 2) {
      return $r('app.color.warning');
    }
    return $r('app.color.text_tertiary');
  }

  /** 导出日志到应用沙箱（可用 hdc file recv 取走） */
  private exportLogFile(): void {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const dir: string = `${ctx.filesDir}/logs`;
      try {
        fileIo.mkdirSync(dir, true);
      } catch (e) {
        // 目录已存在
      }
      const name: string = `hj-diag-${Date.now()}.log`;
      const path: string = `${dir}/${name}`;
      const f = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE);
      fileIo.writeSync(f.fd, AppLog.exportText());
      fileIo.closeSync(f);
      this.exportPath = path;
      showToast(this.getUIContext(), '已导出日志文件');
      AppLog.info('biz', `诊断日志已导出：${path}`);
    } catch (e) {
      showToast(this.getUIContext(), `导出失败：${(e as BusinessError).code}`);
    }
  }

  private async copyLogs(): Promise<void> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, AppLog.exportText());
      await pasteboard.getSystemPasteboard().setData(data);
      showToast(this.getUIContext(), '日志已复制到剪贴板');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      showToast(this.getUIContext(), `复制失败：${err.code}`);
    }
  }
}
