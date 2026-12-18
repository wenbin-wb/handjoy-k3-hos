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
import { runYouyanSelfTest, YouyanTestItem } from '../protocol/YouyanSelfTest';
import { runDeviceHubSelfTest, DeviceHubTestItem } from '../common/DeviceHubSelfTest';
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
  @State youyanItems: Array<YouyanTestItem> = [];
  @State deviceHubItems: Array<DeviceHubTestItem> = [];
  @State onlyError: boolean = false;
  /** #34：自检延后到首帧之后执行，并显示 loading，避免进页面卡首帧 */
  @State selfTestLoading: boolean = true;
  private selfTestTimer: number = -1;
  /** 页面是否仍在前台：异步自检结束后据此丢弃过期结果（#73） */
  private isActive: boolean = false;
  @State exportPath: string = '';

  private session: HjSession = HjSession.get();
  private refreshTimer: number = -1;
  private logCb: () => void = (): void => {
    this.scheduleRefresh();
  };

  aboutToAppear(): void {
    this.isActive = true;
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.logs = AppLog.snapshot().reverse();
    AppLog.subscribe(this.logCb);
    // #34：先让首帧渲染 LoadingRow，再在下一轮事件循环跑全量自检
    this.selfTestLoading = true;
    this.selfTestTimer = setTimeout(() => {
      this.selfTestTimer = -1;
      this.startSelfTest(false);
    }, 50);
  }

  aboutToDisappear(): void {
    this.isActive = false;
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

  /**
   * 统一的自检入口（首进页 + 「重新运行自检」都走这里，避免 #73 的重跑漏掉异步项）。
   * await runLibrarySelfTest 后 presetItems 才会包含内置预置资源项（45 项而非 34 项）。
   */
  private startSelfTest(showDoneToast: boolean): void {
    this.selfTestLoading = true;
    this.runAll().then((): void => {
      if (!this.isActive) {
        return;
      }
      this.selfTestLoading = false;
      if (showDoneToast) {
        showToast(this.getUIContext(),
          `自检完成：协议 ${this.report.passed}/${this.report.total}，预置 ${this.presetItems.filter((i: PresetTestItem) => i.pass).length}/${this.presetItems.length}`,
          AppConst.TOAST_DEFAULT_MS);
      }
    }).catch((e: Object): void => {
      AppLog.warn('biz', '自检运行失败', e);
      if (this.isActive) {
        this.selfTestLoading = false;
      }
    });
  }

  private async runAll(): Promise<void> {
    const type: number = this.session.snapshot().capability.type;
    this.report = HjSelfTest.run(type);
    this.presetItems = runPresetSelfTest();
    this.xyItems = runXiaoyaoSelfTest();
    this.bridgeItems = runXyBridgeTest();
    this.macroItems = runMacroSelfTest();
    this.editItems = runEditSelfTest();
    this.youyanItems = runYouyanSelfTest();
    this.deviceHubItems = runDeviceHubSelfTest();
    await this.runLibrarySelfTest();
  }

  /** 异步补充「内置预置资源可读性」自检（isActive 守卫：离页后不写已销毁组件的状态） */
  private async runLibrarySelfTest(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const rm: resourceManager.ResourceManager = ctx.resourceManager;
      const items: Array<PresetTestItem> = await runPresetLibrarySelfTest(rm);
      if (!this.isActive) {
        return;
      }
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
        this.youyanTestCard()
        this.deviceHubTestCard()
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
              this.startSelfTest(true);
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
        // 宏已接入：宏库 / 动作编辑 / 按键绑定 / 保存到键盘后写 0x2100；这里仍跑宏编码自检
        Text('宏编码自检；按键宏已支持宏库、动作编辑与按键绑定，保存到键盘成功后随映射写入键盘（0x2100）。')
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
  deviceHubTestCard(): void {
    SectionCard({
      title: '统一设备能力矩阵自检',
      subtitle: `${this.deviceHubItems.filter((i: DeviceHubTestItem) => i.pass).length}/${this.deviceHubItems.length}`
    }) {
      Column({ space: 3 }) {
        Text('BLE K3 / USB D4 / USB K5 的 ActiveCapabilities；配置兼容族；本地副本名合法性；USB 单包上限。纯逻辑，不需要连接设备。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if (this.deviceHubItems.length === 0) {
          EmptyTip('暂无自检项')
        } else {
          ForEach(this.deviceHubItems, (item: DeviceHubTestItem) => {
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
          }, (item: DeviceHubTestItem, idx: number) => `dh-${idx}-${item.name}`)
        }
      }
      .width('100%')
    }
  }

  @Builder
  youyanTestCard(): void {
    SectionCard({
      title: '幽眼 USB 协议自检',
      subtitle: `${this.youyanItems.filter((i: YouyanTestItem) => i.pass).length}/${this.youyanItems.length}`
    }) {
      Column({ space: 3 }) {
        Text('幽眼 USB 帧格式 / 命令负载 / 解析（新基准 1.30.3.3326）；纯逻辑，不需要连接设备。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if (this.youyanItems.length === 0) {
          EmptyTip('暂无自检项')
        } else {
          ForEach(this.youyanItems, (item: YouyanTestItem) => {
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
          }, (item: YouyanTestItem, idx: number) => `yy-${idx}-${item.name}`)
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
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.onlyError = !this.onlyError;
            })
            .accessibilityText(this.onlyError ? '日志筛选：只看错误，点击显示全部' : '日志筛选：全部日志，点击只看错误')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          Blank()
          Text('复制')
            .fontSize(11)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.copyLogs();
            })
            .accessibilityText('复制诊断日志到剪贴板（已脱敏）')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          Text('导出文件')
            .fontSize(11)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              this.exportLogFile();
            })
            .accessibilityText('把诊断日志导出为文件，可用 hdc 取走（已脱敏）')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
          Text('清空')
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min') })
            .onClick(() => {
              AppLog.clear();
              this.logs = [];
            })
            .accessibilityText('清空诊断日志')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
        }
        .width('100%')

        Text(`原始帧日志：${AppLog.isVerbose() ? '开启（专业模式）' : '关闭（仅专业模式记录）'}；日志已脱敏后展示/导出`)
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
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

  /**
   * 把日志写入应用沙箱并返回路径（可用 hdc file recv 取走）。
   * #68：mkdir 只按「目录不存在」分支创建（accessSync 判断，不再吞掉所有 mkdir 异常）；
   * openSync 后 writeSync 在 try 中、closeSync 在 finally 中，写失败也保证 fd 关闭。
   */
  private writeLogFile(): string {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const dir: string = `${ctx.filesDir}/logs`;
      let dirExists: boolean = false;
      try {
        dirExists = fileIo.accessSync(dir);
      } catch (e) {
        // 目录不存在时 accessSync 可能抛 13900002（No such file or directory）：按「不存在」处理
        dirExists = false;
      }
      if (!dirExists) {
        fileIo.mkdirSync(dir, true);
      }
      const name: string = `hj-diag-${Date.now()}.log`;
      const path: string = `${dir}/${name}`;
      const f: fileIo.File = fileIo.openSync(path,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(f.fd, AppLog.exportText());
      } finally {
        fileIo.closeSync(f);
      }
      return path;
    } catch (e) {
      // 只透传给 exportLogFile：由那里统一 AppLog.error + 用户提示（避免重复记两条）
      throw e as Error;
    }
  }

  /** 导出日志到应用沙箱（可用 hdc file recv 取走） */
  private exportLogFile(): void {
    try {
      const path: string = this.writeLogFile();
      this.exportPath = path;
      showToast(this.getUIContext(), '已导出日志文件');
      AppLog.info('biz', `诊断日志已导出：${path}`);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.error('biz', `导出日志文件失败：${err.code} ${err.message}`, e);
      showToast(this.getUIContext(), `导出失败：${err.code}`);
    }
  }

  private async copyLogs(): Promise<void> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, AppLog.exportText());
      await pasteboard.getSystemPasteboard().setData(data);
      showToast(this.getUIContext(), '日志已复制到剪贴板');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.error('ui', `复制日志失败：${err.code} ${err.message}`, e);
      showToast(this.getUIContext(), `复制失败：${err.code}`);
    }
  }
}
