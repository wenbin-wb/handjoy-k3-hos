/**
 * 诊断页：协议自检、环境信息、诊断日志导出。
 * 自检不依赖真实硬件（构造帧→解析），用于验证协议实现；日志用于真机联调取证。
 * #130 B：8 组自检统一视图（DiagGroup/DiagCheck），顶部汇总「共 N 项 / 通过 / 失败」，
 *          失败项置顶高亮，默认只看失败项，可切「展开全部」；同时提升正文字号到可读令牌。
 * #130 C：导出走系统 DocumentViewPicker.save（用户可选保存位置），失败时把日志文本复制到剪贴板兜底。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import { HjSession } from '../ble/HjSession';
import { HjSelfTest, SelfTestItem, SelfTestReport } from '../protocol/HjSelfTest';
import { runPresetSelfTest, runPresetLibrarySelfTest, PresetTestItem } from '../mapping/PresetSelfTest';
import { runXiaoyaoSelfTest, XyTestItem } from '../protocol/XiaoyaoSelfTest';
import { runXyBridgeTest, XyBridgeTestItem } from '../protocol/XyPresetBridgeTest';
import { runMacroSelfTest, MacroTestItem } from '../protocol/MacroSelfTest';
import { runEditSelfTest, EditTestItem } from '../protocol/EditSelfTest';
import { runYouyanSelfTest, YouyanTestItem } from '../protocol/YouyanSelfTest';
import { runDeviceHubSelfTest, DeviceHubTestItem } from '../common/DeviceHubSelfTest';
import { AppLog, LogEntry } from '../common/AppLog';
import { AppConst } from '../common/AppConst';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, InfoRow, ActionTile, EmptyTip, LoadingRow } from '../view/Widgets';
import { PageContainer } from '../view/PageContainer';
import { showToast } from '../view/Toast';

/** #130 B：统一自检项视图（8 套 *TestItem 字段同构：name/expected/actual/pass） */
class DiagCheck {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

/** #130 B：一组自检（渲染为一张卡片） */
class DiagGroup {
  key: string = '';
  title: string = '';
  desc: string = '';
  items: Array<DiagCheck> = [];

  passedCount(): number {
    let n: number = 0;
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].pass) {
        n++;
      }
    }
    return n;
  }

  failedCount(): number {
    return this.items.length - this.passedCount();
  }

  /** 失败项永远在前；`failedOnly=false` 时再把通过项附在后面（#130 B 失败置顶/折叠通过项） */
  visibleItems(failedOnly: boolean): Array<DiagCheck> {
    const out: Array<DiagCheck> = [];
    for (let i = 0; i < this.items.length; i++) {
      if (!this.items[i].pass) {
        out.push(this.items[i]);
      }
    }
    if (!failedOnly) {
      for (let i = 0; i < this.items.length; i++) {
        if (this.items[i].pass) {
          out.push(this.items[i]);
        }
      }
    }
    return out;
  }
}

function toDiagCheck(name: string, expected: string, actual: string, pass: boolean): DiagCheck {
  const c: DiagCheck = new DiagCheck();
  c.name = name;
  c.expected = expected;
  c.actual = actual;
  c.pass = pass;
  return c;
}

/** #176：一个同步自检组（组间让出事件循环，避免 733 项自检把 loading 动画冻住） */
class DiagRunStep {
  title: string = '';
  run: () => void = (): void => {};

  constructor(title: string, run: () => void) {
    this.title = title;
    this.run = run;
  }
}

/** #176：组间让出事件循环的宏任务延迟；0ms 即可让 UI 刷新 loading 动画并处理点击 */
const SELF_TEST_YIELD_MS: number = 0;

/** #176：loading 初始文案（开始/重跑时复位，随后逐组更新为「正在运行自检 n/8 组：…」） */
const SELF_TEST_START_TEXT: string = '正在运行自检…';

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
  /** #130 B：自检默认只看失败项；可切换为展开全部 */
  @State failedOnly: boolean = true;
  /** #130 B：统一后的自检分组（每组的 items 来自对应 *SelfTest 的原始结果） */
  @State groups: Array<DiagGroup> = [];
  /** #34：自检延后到首帧之后执行，并显示 loading，避免进页面卡首帧 */
  @State selfTestLoading: boolean = true;
  /** #176：loading 文案随自检分组推进（如「正在运行自检 3/8 组：…」），让用户看到进度 */
  @State selfTestProgress: string = SELF_TEST_START_TEXT;
  /** #176：自检运行代次；「重新运行」或离页会递增，旧一轮在 await 之后据此自弃，避免覆盖新一轮结果 */
  private selfTestRunId: number = 0;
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
    this.selfTestRunId++;
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.logs = AppLog.snapshot().reverse();
    AppLog.subscribe(this.logCb);
    // #34：先让首帧渲染 LoadingRow，再在下一轮事件循环跑全量自检
    this.selfTestLoading = true;
    this.selfTestProgress = SELF_TEST_START_TEXT;
    this.selfTestTimer = setTimeout(() => {
      this.selfTestTimer = -1;
      this.startSelfTest(false);
    }, 50);
  }

  aboutToDisappear(): void {
    this.isActive = false;
    this.selfTestRunId++;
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
    this.selfTestRunId++;
    const runId: number = this.selfTestRunId;
    this.selfTestLoading = true;
    this.selfTestProgress = SELF_TEST_START_TEXT;
    this.runAll(runId).then((): void => {
      if (!this.isCurrentRun(runId)) {
        return;
      }
      this.selfTestLoading = false;
      if (showDoneToast) {
        showToast(this.getUIContext(),
          `自检完成：共 ${this.totalCount()} 项，${this.failedCount()} 项失败`,
          AppConst.TOAST_DEFAULT_MS);
      }
    }).catch((e: Object): void => {
      AppLog.warn('biz', '自检运行失败', e);
      if (this.isCurrentRun(runId)) {
        this.selfTestLoading = false;
      }
    });
  }

  /** #176：本轮自检是否仍应写状态（页面仍在前台，且没有被「重新运行自检」取代） */
  private isCurrentRun(runId: number): boolean {
    return this.isActive && runId === this.selfTestRunId;
  }

  /**
   * #176：原实现一口气同步跑完 8 组共 733 项自检（约 0.95s），期间 UI 线程被占满，
   * loading 动画冻住、点击无响应。现改为「一组 → 更新进度 → 让出事件循环（宏任务）→ 下一组」，
   * 每组前后都检查 isActive 与本轮 runId；组顺序、结果与汇总逻辑保持不变。
   */
  /** 更新自检进度文案（封装 @State 赋值，循环体内调用避免 lint 的 state-in-loop 提示） */
  private updateSelfTestProgress(text: string): void {
    this.selfTestProgress = text;
  }

  private async runAll(runId: number): Promise<void> {
    const type: number = this.session.snapshot().capability.type;
    const steps: Array<DiagRunStep> = this.buildSyncSteps(type);
    for (let i = 0; i < steps.length; i++) {
      if (!this.isCurrentRun(runId)) {
        return;
      }
      // 通过小方法写 @State，避免在循环体内直接访问状态变量（lint 性能提示）
      this.updateSelfTestProgress(`正在运行自检 ${i + 1}/${steps.length} 组：${steps[i].title}`);
      // 先让出再执行：既给 loading 首次显示，也让「重新运行自检」的 loading 先画出来。
      await this.yieldToNextRound();
      if (!this.isCurrentRun(runId)) {
        return;
      }
      steps[i].run();
    }
    if (!this.isCurrentRun(runId)) {
      return;
    }
    this.selfTestProgress = `已完成 ${steps.length}/${steps.length} 组自检，正在整理结果…`;
    this.rebuildGroups();
    await this.runLibrarySelfTest(runId);
  }

  /** #176：8 个同步自检组，严格保持原有执行顺序（与 rebuildGroups 的卡片顺序一致）。 */
  private buildSyncSteps(type: number): Array<DiagRunStep> {
    const steps: Array<DiagRunStep> = [];
    steps.push(new DiagRunStep('协议自检', (): void => {
      this.report = HjSelfTest.run(type);
    }));
    steps.push(new DiagRunStep('映射预置自检', (): void => {
      this.presetItems = runPresetSelfTest();
    }));
    steps.push(new DiagRunStep('逍遥模式编码自检', (): void => {
      this.xyItems = runXiaoyaoSelfTest();
    }));
    steps.push(new DiagRunStep('预置→设备编码自检', (): void => {
      this.bridgeItems = runXyBridgeTest();
    }));
    steps.push(new DiagRunStep('宏编码自检', (): void => {
      this.macroItems = runMacroSelfTest();
    }));
    steps.push(new DiagRunStep('映射编辑器自检', (): void => {
      this.editItems = runEditSelfTest();
    }));
    steps.push(new DiagRunStep('幽眼 USB 协议自检', (): void => {
      this.youyanItems = runYouyanSelfTest();
    }));
    steps.push(new DiagRunStep('统一设备能力矩阵自检', (): void => {
      this.deviceHubItems = runDeviceHubSelfTest();
    }));
    return steps;
  }

  /** #176：setTimeout(0) 宏任务让出事件循环（仅 await Promise.resolve() 是微任务，刷不到 UI 帧）。 */
  private yieldToNextRound(): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout((): void => {
        resolve();
      }, SELF_TEST_YIELD_MS);
    });
  }

  /** 异步补充「内置预置资源可读性」自检（isActive 守卫：离页后不写已销毁组件的状态） */
  private async runLibrarySelfTest(runId: number): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const rm: resourceManager.ResourceManager = ctx.resourceManager;
      const items: Array<PresetTestItem> = await runPresetLibrarySelfTest(rm);
      if (!this.isCurrentRun(runId)) {
        return;
      }
      this.presetItems = this.presetItems.concat(items);
      this.rebuildGroups();
    } catch (e) {
      AppLog.warn('biz', '预置资源自检失败', e);
    }
  }

  /** #130 B：把 8 组 *TestItem 统一成 DiagGroup 视图（仅展示层转换，不改自检逻辑本身） */
  private rebuildGroups(): void {
    const groups: Array<DiagGroup> = [];
    const protocol: DiagGroup = new DiagGroup();
    protocol.key = 'protocol';
    protocol.title = '协议自检';
    protocol.desc = '用「构造帧 → 解析」验证 0x67 帧格式、校验和与各命令解析，不依赖真实硬件。';
    protocol.items = this.report.items.map((it: SelfTestItem): DiagCheck =>
      toDiagCheck(it.name, it.expected, it.actual, it.pass));
    groups.push(protocol);

    const preset: DiagGroup = new DiagGroup();
    preset.key = 'preset';
    preset.title = '映射预置自检';
    preset.items = this.presetItems.map((it: PresetTestItem): DiagCheck =>
      toDiagCheck(it.name, it.expected, it.actual, it.pass));
    groups.push(preset);

    const xiaoyao: DiagGroup = new DiagGroup();
    xiaoyao.key = 'xiaoyao';
    xiaoyao.title = '逍遥模式编码自检';
    xiaoyao.items = this.xyItems.map((it: XyTestItem): DiagCheck =>
      toDiagCheck(it.name, it.expected, it.actual, it.pass));
    groups.push(xiaoyao);

    const bridge: DiagGroup = new DiagGroup();
    bridge.key = 'bridge';
    bridge.title = '预置→设备编码自检';
    bridge.items = this.bridgeItems.map((it: XyBridgeTestItem): DiagCheck =>
      toDiagCheck(it.name, it.expected, it.actual, it.pass));
    groups.push(bridge);

    const macro: DiagGroup = new DiagGroup();
    macro.key = 'macro';
    macro.title = '宏编码自检';
    macro.desc = '宏编码自检；按键宏已支持宏库、动作编辑与按键绑定，保存到键盘成功后随映射写入键盘（0x2100）。';
    macro.items = this.macroItems.map((it: MacroTestItem): DiagCheck =>
      toDiagCheck(it.name, it.expected, it.actual, it.pass));
    groups.push(macro);

    const edit: DiagGroup = new DiagGroup();
    edit.key = 'edit';
    edit.title = '映射编辑器自检';
    edit.items = this.editItems.map((it: EditTestItem): DiagCheck =>
      toDiagCheck(it.name, it.expected, it.actual, it.pass));
    groups.push(edit);

    const youyan: DiagGroup = new DiagGroup();
    youyan.key = 'youyan';
    youyan.title = '幽眼 USB 协议自检';
    youyan.desc = '幽眼 USB 帧格式 / 命令负载 / 解析（新基准 1.30.3.3326）；纯逻辑，不需要连接设备。';
    youyan.items = this.youyanItems.map((it: YouyanTestItem): DiagCheck =>
      toDiagCheck(it.name, it.expected, it.actual, it.pass));
    groups.push(youyan);

    const hub: DiagGroup = new DiagGroup();
    hub.key = 'devicehub';
    hub.title = '统一设备能力矩阵自检';
    hub.desc = 'BLE K3 / USB D4 / USB K5 的 ActiveCapabilities；配置兼容族；本地副本名合法性；' +
      'USB 单包上限。纯逻辑，不需要连接设备。';
    hub.items = this.deviceHubItems.map((it: DeviceHubTestItem): DiagCheck =>
      toDiagCheck(it.name, it.expected, it.actual, it.pass));
    groups.push(hub);

    this.groups = groups;
  }

  private totalCount(): number {
    let n: number = 0;
    for (let i = 0; i < this.groups.length; i++) {
      n += this.groups[i].items.length;
    }
    return n;
  }

  private passedCount(): number {
    let n: number = 0;
    for (let i = 0; i < this.groups.length; i++) {
      n += this.groups[i].passedCount();
    }
    return n;
  }

  private failedCount(): number {
    return this.totalCount() - this.passedCount();
  }

  build() {
    NavDestination() {
      PageContainer({ tier: this.tier }) {
        this.summaryCard()
        ForEach(this.groups, (group: DiagGroup) => {
          this.diagGroupCard(group)
        }, (group: DiagGroup) => `${group.key}-${group.items.length}-${group.passedCount()}`)
        this.envCard()
        this.logCard()
      }
    }
    .title($r('app.string.nav_diagnose'))
    .backgroundColor($r('app.color.bg_page'))
  }

  /** #130 B：顶部总览 —— 总数/通过/失败 + 只看失败↔展开全部切换 + 重新运行 + 复制失败项 */
  @Builder
  summaryCard(): void {
    SectionCard({
      title: '自检结果',
      subtitle: this.groups.length === 0 ? '未运行' : (this.failedCount() > 0 ? `${this.failedCount()} 项失败` : '全部通过')
    }) {
      Column({ space: 8 }) {
        if (this.selfTestLoading) {
          LoadingRow(this.selfTestProgress)
        }
        Text(`共 ${this.totalCount()} 项 · 通过 ${this.passedCount()} · 失败 ${this.failedCount()}`)
          .fontSize($r('app.float.font_section'))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.failedCount() > 0 ? $r('app.color.danger') : $r('app.color.text_primary'))
          .width('100%')
        Text('失败项已置顶并高亮。默认只显示未通过的项；点「展开全部」可查看通过项。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(18)
          .width('100%')
        Row({ space: 10 }) {
          ActionTile({
            title: this.failedOnly ? '展开全部' : '只看失败',
            desc: this.failedOnly ? '显示全部自检项' : '折叠已通过的项',
            onTap: (): void => {
              this.failedOnly = !this.failedOnly;
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '重新运行自检',
            desc: `${this.totalCount()} 项断言`,
            primary: true,
            onTap: (): void => {
              this.startSelfTest(true);
            }
          })
            .layoutWeight(1)
        }
        .width('100%')
        if (this.failedCount() > 0) {
          ActionTile({
            title: '复制失败项',
            desc: `只复制 ${this.failedCount()} 条未通过的断言与期望/实际值`,
            onTap: (): void => {
              this.copyFailedChecks();
            }
          })
            .width('100%')
        }
      }
      .width('100%')
    }
  }

  /** #130 B：单组自检卡 —— 失败项置顶高亮；failedOnly 时折叠通过项并给出「N 项已通过」说明 */
  @Builder
  diagGroupCard(group: DiagGroup): void {
    SectionCard({
      title: group.title,
      subtitle: `${group.passedCount()}/${group.items.length}`
    }) {
      Column({ space: 4 }) {
        if (group.desc.length > 0) {
          Text(group.desc)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .lineHeight(18)
            .width('100%')
        }
        if (group.items.length === 0) {
          EmptyTip('暂无自检项')
        } else if (this.failedOnly && group.failedCount() === 0) {
          Text(`本组 ${group.items.length} 项全部通过（已折叠）`)
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.success'))
            .width('100%')
        } else {
          ForEach(group.visibleItems(this.failedOnly), (item: DiagCheck, idx: number) => {
            Row({ space: 8 }) {
              Text(item.pass ? '✓' : '✗')
                .fontSize($r('app.float.font_body'))
                .fontColor(item.pass ? $r('app.color.success') : $r('app.color.danger'))
              Column({ space: 2 }) {
                Text(item.name)
                  .fontSize($r('app.float.font_body'))
                  .fontColor(item.pass ? $r('app.color.text_primary') : $r('app.color.danger'))
                  .fontWeight(item.pass ? FontWeight.Normal : FontWeight.Medium)
                if (!item.pass) {
                  Text(`期望 ${item.expected} · 实际 ${item.actual}`)
                    .fontSize($r('app.float.font_caption'))
                    .fontColor($r('app.color.danger'))
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            .backgroundColor(item.pass ? $r('app.color.editor_transparent') : $r('app.color.danger_soft'))
            .borderRadius($r('app.float.radius_card_sm'))
            .accessibilityText(`${item.pass ? '通过' : '失败'}：${item.name}` +
              (item.pass ? '' : `，期望 ${item.expected}，实际 ${item.actual}`))
          }, (item: DiagCheck, idx: number) => `${group.key}-${idx}-${item.name}-${item.pass ? 'p' : 'f'}`)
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
        Row({ space: 4 }) {
          Text(this.onlyError ? '只看错误' : '全部日志')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: $r('app.float.touch_sm') })
            .textAlign(TextAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.onlyError = !this.onlyError;
            })
            .accessibilityText(this.onlyError ? '日志筛选：只看错误，点击显示全部' : '日志筛选：全部日志，点击只看错误')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .accessibilityLevel('yes')
            .focusable(true)
            .tabIndex(0)
          Blank()
          Text('复制')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: $r('app.float.touch_sm') })
            .textAlign(TextAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.copyLogs();
            })
            .accessibilityText('复制诊断日志到剪贴板（已脱敏）')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .accessibilityLevel('yes')
            .focusable(true)
            .tabIndex(0)
          Text('导出文件')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: $r('app.float.touch_sm') })
            .textAlign(TextAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.exportLogFile();
            })
            .accessibilityText('把诊断日志导出为文件（选择保存位置，已脱敏；失败时自动复制到剪贴板）')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .accessibilityLevel('yes')
            .focusable(true)
            .tabIndex(0)
          Text('清空')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_secondary'))
            .padding({ left: 8, right: 8 })
            .constraintSize({ minHeight: $r('app.float.touch_min'), minWidth: $r('app.float.touch_sm') })
            .textAlign(TextAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              AppLog.clear();
              this.logs = [];
              this.exportPath = '';
            })
            .accessibilityText('清空诊断日志')
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .accessibilityLevel('yes')
            .focusable(true)
            .tabIndex(0)
        }
        .width('100%')

        Text(`原始帧日志：${AppLog.isVerbose() ? '开启（专业模式）' : '关闭（仅专业模式记录）'}；` +
          '日志已脱敏后展示/导出。点「导出文件」可选择保存位置；失败时会自动复制到剪贴板。')
          .fontSize($r('app.float.font_caption'))
          .fontColor($r('app.color.text_tertiary'))
          .lineHeight(18)
          .width('100%')

        if (this.exportPath.length > 0) {
          Text(`已导出：${this.exportPath}`)
            .fontSize($r('app.float.font_caption'))
            .fontFamily('monospace')
            .fontColor($r('app.color.success'))
            .width('100%')
        }
        if (this.filteredLogs().length === 0) {
          Text('暂无日志')
            .fontSize($r('app.float.font_caption'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        } else {
          List({ space: 2 }) {
            ForEach(this.filteredLogs(), (entry: LogEntry) => {
              ListItem() {
                Row({ space: 6 }) {
                  Text(this.levelText(entry.level))
                    .fontSize($r('app.float.font_caption'))
                    .fontColor(this.levelColor(entry.level))
                    .fontFamily('monospace')
                  Text(entry.text)
                    .fontSize($r('app.float.font_caption'))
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

  /** #130 B：「复制失败项」——把所有组里未通过的断言（名称/期望/实际）拼成文本复制到剪贴板 */
  private async copyFailedChecks(): Promise<void> {
    const lines: Array<string> = [];
    for (let i = 0; i < this.groups.length; i++) {
      const group: DiagGroup = this.groups[i];
      for (let j = 0; j < group.items.length; j++) {
        const item: DiagCheck = group.items[j];
        if (!item.pass) {
          lines.push(`[${group.title}] ${item.name}：期望 ${item.expected} · 实际 ${item.actual}`);
        }
      }
    }
    if (lines.length === 0) {
      showToast(this.getUIContext(), '没有失败项', AppConst.TOAST_DEFAULT_MS);
      return;
    }
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, lines.join('\n'));
      await pasteboard.getSystemPasteboard().setData(data);
      showToast(this.getUIContext(), `已复制 ${lines.length} 条失败项`, AppConst.TOAST_DEFAULT_MS);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('ui', `复制失败项失败：${err.code} ${err.message}`, e);
      showToast(this.getUIContext(), `复制失败：${err.code}`, AppConst.TOAST_DEFAULT_MS);
    }
  }

  /**
   * #130 C：导出诊断日志到用户选择的文件（系统 DocumentViewPicker.save，可见可选位置），
   * 不再只写应用沙箱（普通用户拿不到）。写入用 openSync + writeSync（TRUNC 覆盖）并确保 fd 关闭；
   * 若文件选择器/写入失败，自动把同一份日志文本复制到剪贴板兜底，避免用户丢日志。
   */
  private async exportLogFile(): Promise<void> {
    const text: string = AppLog.exportText();
    let pickerFailed: boolean = false;
    let failCode: number = 0;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [`hj-diag-${Date.now()}.log`];
      const uris: Array<string> = await documentPicker.save(options);
      if (uris.length === 0) {
        return;
      }
      const file: fileIo.File = await fileIo.open(uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        await fileIo.write(file.fd, text);
      } finally {
        await fileIo.close(file);
      }
      if (!this.isActive) {
        return;
      }
      this.exportPath = uris[0];
      showToast(this.getUIContext(), '已导出日志文件到所选位置', AppConst.TOAST_DEFAULT_MS);
      AppLog.info('biz', '诊断日志已通过系统文件选择器导出');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      pickerFailed = true;
      failCode = err.code;
      AppLog.error('biz', `导出日志文件失败：${err.code} ${err.message}`, e);
    }
    if (pickerFailed) {
      try {
        const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
        await pasteboard.getSystemPasteboard().setData(data);
        if (!this.isActive) {
          return;
        }
        this.exportPath = '';
        showToast(this.getUIContext(),
          `导出文件失败（${failCode}），已把日志复制到剪贴板，可粘贴保存`, AppConst.TOAST_LONG_MS);
      } catch (e2) {
        const err2: BusinessError = e2 as BusinessError;
        AppLog.error('ui', `导出失败后复制日志到剪贴板也失败：${err2.code} ${err2.message}`, e2);
        if (!this.isActive) {
          return;
        }
        showToast(this.getUIContext(), `导出失败：${failCode}；复制到剪贴板也失败：${err2.code}`, AppConst.TOAST_LONG_MS);
      }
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
