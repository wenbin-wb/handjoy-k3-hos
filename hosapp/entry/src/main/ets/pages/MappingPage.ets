/**
 * 映射配置页（逍遥模式）：写入/回读/备份「存在键盘芯片里的映射」。
 *
 * 逆向依据：z1/adl.java（V2XiaoyaoStrategy）、z1/acv/abw/abt、z1/abx（宏）。
 * 安全策略：写之前必须先回读备份；写回一律二次确认；任何失败立即停止并提示错误码。
 */
import { promptAction, display } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { resourceManager } from '@kit.LocalizationKit';
import { XyPresetBridge, XyBridgeResult } from '../protocol/XyPresetBridge';
import { XiaoyaoCodec } from '../protocol/XiaoyaoCodec';
import { XyConfig, XyDeviceProfile } from '../protocol/XiaoyaoModel';
import { pasteboard } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HjSession, ConnSnapshot, HjListener } from '../ble/HjSession';
import { XyStatus } from '../ble/HjBleCentral';
import { XyConst } from '../common/XyUuids';
import { SettingsStore } from '../common/SettingsStore';
import { AppLog } from '../common/AppLog';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, InfoRow, StatusChip, ActionTile, EmptyTip } from '../view/Widgets';

class PresetWriteItem {
  name: string = '';
  title: string = '';
  game: string = '';
  ok: boolean = false;
  error: string = '';
  bytes: number = 0;
  tooLong: boolean = false;
  hex: string = '';
  cfg: XyConfig = new XyConfig();
}

@Component
export struct MappingPage {
  @State tier: number = ScreenTier.COMPACT;
  @State snap: ConnSnapshot = new ConnSnapshot();
  @State slotAHex: string = '';
  @State slotMHex: string = '';
  @State readResult: string = '';
  @State writeResult: string = '';
  @State busy: boolean = false;
  @State manualHex: string = '';
  @State presets: Array<PresetWriteItem> = [];
  @State selectedPreset: number = -1;
  @State gameId: number = 0;
  @State targetSlot: number = 1;
  @State presetError: string = '';
  @State decodedSummary: string = '';
  @State backupAExists: boolean = false;
  @State backupMExists: boolean = false;

  private session: HjSession = HjSession.get();
  private listener: HjListener = new HjListener();

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.listener.onState = (s: ConnSnapshot): void => {
      this.snap = s;
    };
    this.listener.onXiaoyao = (st: XyStatus): void => {
      if (st.lastReadHex.length > 0) {
        this.readResult = `槽位 ${st.lastReadSlot} 回读 ${MappingPage.hexByteCount(st.lastReadHex)} 字节：${st.lastReadHex.substring(0, 120)}…`;
      }
    };
    this.session.addListener(this.listener);
    this.snap = this.session.snapshot();
    this.backupAExists = SettingsStore.getXyBackup(XyConst.SLOT_A).length > 0;
    this.backupMExists = SettingsStore.getXyBackup(XyConst.SLOT_M).length > 0;
    this.loadPresets();
    this.slotAHex = SettingsStore.getXyBackup(XyConst.SLOT_A);
    this.slotMHex = SettingsStore.getXyBackup(XyConst.SLOT_M);
  }

  aboutToDisappear(): void {
    this.session.removeListener(this.listener);
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: BreakpointUtil.gutter(this.tier) }) {
          this.statusCard()
          this.readCard()
          this.writeCard()
          this.presetWriteCard()
          if (this.snap.developerMode) {
          this.helpCard()
        }
        }
        .width('100%')
        .constraintSize({ maxWidth: BreakpointUtil.contentMaxWidth(this.tier) })
        .padding({
          left: BreakpointUtil.pagePadding(this.tier),
          right: BreakpointUtil.pagePadding(this.tier),
          top: 8,
          bottom: 24
        })
      }
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
    }
    .title($r('app.string.nav_mapping'))
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  statusCard(): void {
    SectionCard({ title: '逍遥模式', subtitle: this.snap.connected ? this.snap.protoText() : '未连接' }) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          StatusChip({ text: this.snap.xyAvailable ? '可以使用' : '不可用', kind: this.snap.xyAvailable ? 1 : 3 })
          Text(this.snap.xyAvailable ? '映射存在键盘里，保存后不开 App 也能玩' : '这台设备暂不支持把映射存进键盘')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .layoutWeight(1)
        }
        .width('100%')
        // 「剩余空间」不显示：K3 的原版策略（z1/adl.java）从不主动读取空间特征值，设备不应答，显示只会是「-」
        InfoRow({ label: '当前压枪档', value: this.snap.xyRecoilCur < 0 ? '-' : `${this.snap.xyRecoilCur}` })
        if (this.snap.developerMode) {
          InfoRow({ label: '压枪参数', value: this.snap.xyRecoilParam.length > 0 ? this.snap.xyRecoilParam : '-' })
        }
        InfoRow({ label: '可用的空间', value: 'A / M 两个' })
        if (this.busy) {
          Text('正在与设备通信…').fontSize(10).fontColor($r('app.color.warning'))
        }
        Row({ space: 10 }) {
          ActionTile({
            title: '刷新状态',
            desc: '重新读取键盘当前状态',
            isEnabled: this.snap.connected && !this.busy,
            onTap: (): void => {
              this.refreshStatus();
            }
          })
            .layoutWeight(1)
        }
        .width('100%')
        if (!this.snap.connected) {
          Text('还没连接设备：请先回首页连上键盘')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        } else if (!this.snap.xyAvailable) {
          Text('这台设备（' + this.snap.capability.label + '）不支持把映射存进键盘，可能需要升级固件。')
            .fontSize(10)
            .fontColor($r('app.color.warning'))
            .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  readCard(): void {
    SectionCard({ title: '读取键盘里的映射', subtitle: '只读，不会改动键盘' }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          ActionTile({
            title: '读取 A 空间',
            desc: '把 A 空间里的映射读到手机并备份',
            isEnabled: this.snap.connected && this.snap.xyAvailable && !this.busy,
            primary: true,
            onTap: (): void => {
              this.doRead(XyConst.SLOT_A);
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '读取 M 空间',
            desc: '把 M 空间里的映射读到手机并备份',
            isEnabled: this.snap.connected && this.snap.xyAvailable && !this.busy,
            onTap: (): void => {
              this.doRead(XyConst.SLOT_M);
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        if (this.decodedSummary.length > 0) {
          Text(this.decodedSummary)
            .fontSize(10)
            .fontColor($r('app.color.brand'))
            .width('100%')
            .padding(8)
            .backgroundColor($r('app.color.brand_soft'))
            .borderRadius($r('app.float.radius_chip'))
        }
        if (this.readResult.length > 0) {
          Text(this.readResult)
            .fontSize(10)
            .fontColor($r('app.color.text_secondary'))
            .fontFamily('monospace')
            .width('100%')
            .padding(8)
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_chip'))
        }

        Divider().color($r('app.color.divider'))

        Text('已备份到手机')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        // 直接按备份内容判断而不是 backupAExists：回读成功后这一行曾停留在进页面时的「无」。
        // 现 InfoRow 已改为 @Component + @Prop（会随 slotAHex 这个 @State 刷新），
        // 这里仍以内容为准，避免状态位与内容不一致时显示错。
        InfoRow({ label: 'A 空间备份', value: this.slotAHex.length > 0 ? `${MappingPage.hexByteCount(this.slotAHex)} 字节` : '无' })
        InfoRow({ label: 'M 空间备份', value: this.slotMHex.length > 0 ? `${MappingPage.hexByteCount(this.slotMHex)} 字节` : '无' })

        if (this.backupAExists || this.backupMExists) {
          Row({ space: 10 }) {
            ActionTile({
              title: '复制备份',
              desc: '复制成文本',
              onTap: (): void => {
                this.copyBackup();
              }
            })
              .layoutWeight(1)
            ActionTile({
              title: '清空备份',
              desc: '只清手机上的备份',
              onTap: (): void => {
                this.clearBackup();
              }
            })
              .layoutWeight(1)
          }
          .width('100%')
        }

        if (this.backupAExists) {
          Text(`A：${this.slotAHex.substring(0, Math.min(240, this.slotAHex.length))}${this.slotAHex.length > 240 ? ' …' : ''}`)
            .fontSize(9)
            .fontFamily('monospace')
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
        if (this.backupMExists) {
          Text(`M：${this.slotMHex.substring(0, Math.min(240, this.slotMHex.length))}${this.slotMHex.length > 240 ? ' …' : ''}`)
            .fontSize(9)
            .fontFamily('monospace')
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  writeCard(): void {
    SectionCard({ title: '保存到键盘', subtitle: '谨慎操作' }) {
      Column({ space: 10 }) {
        Text('会把手机上的备份原样写回键盘。万一写坏，键盘里的映射会丢失，可以用另一个空间或安卓版 App 恢复。')
          .fontSize(10)
          .fontColor($r('app.color.warning'))
          .width('100%')

        Row({ space: 10 }) {
          ActionTile({
            title: '保存到 A 空间',
            desc: this.backupAExists ? '使用本地备份' : '无备份，先回读',
            isEnabled: this.snap.connected && this.snap.xyAvailable && this.backupAExists && !this.busy,
            onTap: (): void => {
              this.confirmWrite(XyConst.SLOT_A);
            }
          })
            .layoutWeight(1)
          ActionTile({
            // 暂停 M 写入：设备只有 A 空间的写入通道（0x2102），原版全仓无写 0x2103 的路径。
            // 若放开，写 M 实际会覆盖 A —— 用户 A 空间里正是能玩的映射，属高危破坏，故禁用并说明。
            title: '保存到 M 空间',
            desc: '暂不支持：写入只有 A 通道，继续会覆盖 A',
            isEnabled: false,
            onTap: (): void => {
              this.writeResult = 'M 空间暂不支持写入：设备只提供 A 空间写入通道（0x2102），'
                + '原版 App 也没有写 M 空间的实现。继续写入会覆盖 A 空间里的映射。';
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        if (this.writeResult.length > 0) {
          Text(this.writeResult)
            .fontSize(10)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .padding(8)
            .backgroundColor($r('app.color.bg_card_alt'))
            .borderRadius($r('app.float.radius_chip'))
        }

        if (!this.backupAExists && !this.backupMExists) {
          EmptyTip('还没有备份：请先在上方读取 A 或 M 空间')
        }

        // 手动写原始字节属于排障手段，只在专业模式显示
        if (this.snap.developerMode) {
        Divider().color($r('app.color.divider'))
        Text('高级：手动写入原始数据包')
          .fontSize($r('app.float.font_body'))
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        TextArea({ text: this.manualHex, placeholder: '粘贴完整字节包（十六进制，空格分隔），例如 02 01 02 01 02 …' })
          .height(90)
          .fontSize(10)
          .fontFamily('monospace')
          .backgroundColor($r('app.color.bg_card_alt'))
          .borderRadius($r('app.float.radius_chip'))
          .onChange((v: string) => {
            this.manualHex = v;
          })
        Row({ space: 10 }) {
          ActionTile({
            title: '校验并写入',
            desc: `需 ≤ ${XyConst.MAX_BLOB} 字节`,
            isEnabled: this.snap.connected && this.snap.xyAvailable && this.manualHex.length > 0 && !this.busy,
            onTap: (): void => {
              this.confirmManualWrite();
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '清空输入',
            desc: '清空上方文本',
            onTap: (): void => {
              this.manualHex = '';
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
  presetWriteCard(): void {
    SectionCard({ title: '从预置写入（逍遥模式）', subtitle: `${this.presets.length} 个可用` }) {
      Column({ space: 10 }) {
        Text('选一个预置，保存到键盘里。保存前会先把键盘里现在的内容备份到手机。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.snap.developerMode ? 'gameId（设备侧游戏编号）' : '游戏编号')
              .fontSize(10)
              .fontColor($r('app.color.text_secondary'))
            TextInput({ text: `${this.gameId}`, placeholder: '0-255' })
              .type(InputType.Number)
              .height(36)
              .fontSize(12)
              .backgroundColor($r('app.color.bg_card_alt'))
              .onChange((v: string) => {
                const n: number = parseInt(v, 10);
                this.gameId = isNaN(n) ? 0 : Math.max(0, Math.min(255, n));
                this.loadPresets();
              })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column({ space: 4 }) {
            Text('存到哪个空间')
              .fontSize(10)
              .fontColor($r('app.color.text_secondary'))
            Row({ space: 8 }) {
              Button('A')
                .height(36)
                .fontSize(12)
                .backgroundColor(this.targetSlot === 1 ? $r('app.color.brand') : $r('app.color.btn_secondary_bg'))
                .fontColor(this.targetSlot === 1 ? Color.White : $r('app.color.text_primary'))
                .onClick(() => {
                  this.targetSlot = 1;
                  this.loadPresets();
                })
                .accessibilityText('选择槽位 A')
              Button('M')
                .height(36)
                .fontSize(12)
                .backgroundColor(this.targetSlot === 2 ? $r('app.color.brand') : $r('app.color.btn_secondary_bg'))
                .fontColor(this.targetSlot === 2 ? Color.White : $r('app.color.text_primary'))
                .onClick(() => {
                  this.targetSlot = 2;
                  this.loadPresets();
                })
                .accessibilityText('选择 M 空间（暂不支持写入，仅可读取）')
            }
          }
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        if (this.presetError.length > 0) {
          Text(this.presetError)
            .fontSize(10)
            .fontColor($r('app.color.danger'))
            .width('100%')
        }

        if (this.presets.length === 0) {
          EmptyTip('未找到内置预置（rawfile/presets_raw）')
        } else {
          List({ space: 4 }) {
            ForEach(this.presets, (item: PresetWriteItem, idx: number) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Text(item.ok ? `${item.title}（${item.game}）` : `${item.name}（编码失败）`)
                      .fontSize(12)
                      .fontColor(item.ok ? $r('app.color.text_primary') : $r('app.color.danger'))
                    Text(item.ok
                      ? `${item.bytes} 字节${item.tooLong ? ' · 超 291 上限' : ''}${this.selectedPreset === idx ? ' · 已选中' : ''}`
                      : item.error)
                      .fontSize(10)
                      .fontColor($r('app.color.text_tertiary'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  StatusChip({ text: this.selectedPreset === idx ? '当前' : '选择', kind: this.selectedPreset === idx ? 1 : 0 })
                }
                .width('100%')
                .padding({ top: 8, bottom: 8 })
                .onClick(() => {
                  this.selectedPreset = idx;
                })
                .accessibilityText(`预置 ${item.name}，${item.bytes} 字节`)
              }
            }, (item: PresetWriteItem, idx: number) => `${idx}-${item.name}`)
          }
          .height(180)
          .scrollBar(BarState.Auto)

          if (this.selectedPreset >= 0 && this.selectedPreset < this.presets.length) {
            Text(`包预览：${this.presets[this.selectedPreset].hex.substring(0, Math.min(160, this.presets[this.selectedPreset].hex.length))}…`)
              .fontSize(9)
              .fontFamily('monospace')
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          }

          Row({ space: 10 }) {
            ActionTile({
              title: '写入选中预置到外设',
              desc: this.selectedPreset >= 0 ? '会先备份再写入' : '先选择一个预置',
              primary: true,
              isEnabled: this.canWritePreset(),
              onTap: (): void => {
                this.confirmPresetWrite();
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
  helpCard(): void {
    SectionCard({ title: '协议说明（排障用）' }) {
      Column({ space: 4 }) {
        Text('· 通道：服务 0x2000-E619…；写数据 0x2102，尾包 0x2011，回读触发 0x2001，空间 0x2006')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
        Text('· 分块：头 [FF, 块数*16, 块数]，每块 [EF, 序号, 16 字节]，逐块等写响应，间隔 50ms')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
        Text('· 数据包：包头 + [记录数 1B][总长 2B] + 指令流（方向/鼠标/摇杆/按键 opcode）')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
        Text('· 上限：单次写入 ≤ 291 字节；失败码 -2 超时/写失败、-3 超长、-4 无通道')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  // ---------------- 逻辑 ----------------

  private hexToBytes(hex: string): Uint8Array {
    const out: Array<number> = [];
    let cur: string = '';
    for (let i = 0; i < hex.length; i++) {
      const ch: string = hex.charAt(i);
      if (ch === ' ' || ch === '\n' || ch === '\t') {
        if (cur.length > 0) {
          const v: number = parseInt(cur, 16);
          if (!isNaN(v)) {
            out.push(v & 0xFF);
          }
          cur = '';
        }
      } else {
        cur += ch;
      }
    }
    if (cur.length > 0) {
      const v: number = parseInt(cur, 16);
      if (!isNaN(v)) {
        out.push(v & 0xFF);
      }
    }
    return new Uint8Array(out);
  }

  /** 读取 rawfile/presets_raw 下的原始 .d 预置并编码预览 */
  private loadPresets(): void {
    const out: Array<PresetWriteItem> = [];
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const rm: resourceManager.ResourceManager = ctx.resourceManager;
      const files: Array<string> = rm.getRawFileListSync('presets_raw');
      for (let i = 0; i < files.length; i++) {
        const name: string = files[i];
        if (!name.endsWith('.d')) {
          continue;
        }
        const bytes: Uint8Array = rm.getRawFileContentSync(`presets_raw/${name}`);
        const text: string = util.TextDecoder.create('utf-8').decodeToString(bytes);
        const item: PresetWriteItem = new PresetWriteItem();
        item.name = name.substring(0, name.length - 2);
        const r: XyBridgeResult = XyPresetBridge.fromDotText(text, this.gameId, this.targetSlot);
        if (!r.ok) {
          item.ok = false;
          item.error = r.error;
          out.push(item);
          continue;
        }
        r.cfg.device = this.deviceProfile();
        item.cfg = r.cfg;
        item.title = this.dotTitle(text);
        item.game = `${r.cfg.motions.length} 摇杆 / ${r.cfg.direction !== null ? '含方向盘' : '无方向盘'}`;
        try {
          const blob: Uint8Array = XiaoyaoCodec.encode(r.cfg, this.screenMin());
          if (XiaoyaoCodec.lastEncodeTruncated) {
            item.ok = false;
            item.tooLong = true;
            item.error = '编码超长被截断（原版会越界），禁止写入';
            this.presetError = '存在超长预置：已标红禁止写入，避免写出空包覆盖映射';
            out.push(item);
            continue;
          }
          item.ok = blob.length >= XyConst.MIN_BLOB;
          item.bytes = blob.length;
          item.tooLong = blob.length > XyConst.MAX_BLOB;
          item.hex = this.bytesToHex(blob);
        } catch (e) {
          item.ok = false;
          item.error = '编码异常';
        }
        out.push(item);
      }
      this.presetError = '';
    } catch (e) {
      this.presetError = `读取预置失败：${(e as BusinessError).code}`;
    }
    this.presets = out;
    if (this.selectedPreset >= out.length) {
      this.selectedPreset = -1;
    }
  }

  /** 从 ".d" 文本前缀 "型号/比例/标题/{json}" 里取标题 */
  private dotTitle(text: string): string {
    const firstBrace: number = text.indexOf('{');
    const head: string = firstBrace > 0 ? text.substring(0, firstBrace) : '';
    const parts: Array<string> = head.split('/');
    if (parts.length >= 3) {
      return parts[2].trim();
    }
    return '预置';
  }

  /** 用真实连接信息覆盖默认画像（固件 major/minor、设备型号；git 未上报 → 保留默认并记日志） */
  private deviceProfile(): XyDeviceProfile {
    const p: XyDeviceProfile = XyPresetBridge.defaultProfile();
    if (this.snap.capability.type >= 0) {
      p.deviceType = this.snap.capability.type;
    }
    if (this.snap.firmwareMajor >= 0) {
      p.versionMajor = this.snap.firmwareMajor;
      p.versionMinor = this.snap.firmwareMinor >= 0 ? this.snap.firmwareMinor : 0;
      AppLog.info('xy', `设备画像：type=${p.deviceType} 固件=${p.versionMajor}.${p.versionMinor}（git 未上报，按 ${p.versionGit} 处理）`);
    }
    return p;
  }

  private screenMin(): number {
    try {
      const d = display.getDefaultDisplaySync();
      return Math.min(d.width, d.height);
    } catch (e) {
      return 1080;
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

  private canWritePreset(): boolean {
    if (!this.snap.connected || !this.snap.xyAvailable || this.busy) {
      return false;
    }
    if (this.selectedPreset < 0 || this.selectedPreset >= this.presets.length) {
      return false;
    }
    const item: PresetWriteItem = this.presets[this.selectedPreset];
    return item.ok && !item.tooLong;
  }

  private confirmPresetWrite(): void {
    // M 空间没有写入通道：设备只提供 0x2102（A），继续会覆盖 A 空间里的映射，必须在确认框之前拦住
    if (this.targetSlot === XyConst.SLOT_M) {
      this.writeResult = '暂不支持保存到 M 空间：设备只有 A 空间的写入通道，'
        + '保存到 M 实际会覆盖 A 空间。请把「存到哪个空间」切回 A 再保存。';
      return;
    }
    const item: PresetWriteItem = this.presets[this.selectedPreset];
    const slotText: string = this.targetSlot === 1 ? 'A' : 'M';
    try {
      this.getUIContext().showAlertDialog({
        title: '保存预置到键盘',
        message: `预置「${item.name}」编码为 ${item.bytes} 字节，将写入 ${slotText} 空间（游戏编号 ${this.gameId}）。会覆盖该空间现有映射，继续吗？`,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doPresetWrite();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '预置写入确认失败');
    }
  }

  private async doPresetWrite(): Promise<void> {
    const item: PresetWriteItem = this.presets[this.selectedPreset];
    // 写前先备份当前槽位（失败不阻断，但记录）
    this.busy = true;
    this.writeResult = '写入预置中…';
    try {
      const before: Uint8Array = await this.session.readDeviceMap(this.targetSlot);
      if (before.length > 0) {
        SettingsStore.setXyBackup(this.targetSlot, this.bytesToHex(before));
        if (this.targetSlot === 1) {
          this.slotAHex = SettingsStore.getXyBackup(1);
          this.backupAExists = true;
        } else {
          this.slotMHex = SettingsStore.getXyBackup(2);
          this.backupMExists = true;
        }
        AppLog.info('xy', `写入前已备份槽位 ${this.targetSlot}（${before.length} 字节）`);
      }
      await this.session.refreshXiaoyaoStatus();
      const space: number = this.snap.xySpace;
      if (space >= 0 && space < item.bytes) {
        this.writeResult = `剩余空间不足：${space} < ${item.bytes}，已中止`;
        this.busy = false;
        return;
      }
      const r: XyBridgeResult = XyPresetBridge.fromDotText(this.rawPresetText(item.name), this.gameId, this.targetSlot);
      if (!r.ok) {
        this.writeResult = `预置解析失败：${r.error}`;
        this.busy = false;
        return;
      }
      r.cfg.device = this.deviceProfile();
      const blob: Uint8Array = XiaoyaoCodec.encode(r.cfg, this.screenMin());
      if (XiaoyaoCodec.lastEncodeTruncated) {
        this.writeResult = '编码超长被截断，已中止（避免写出空包）';
        this.busy = false;
        return;
      }
      const bad: string = this.validateBlob(blob);
      if (bad.length > 0) {
        this.writeResult = `编码结果自检失败，已中止：${bad}`;
        this.busy = false;
        return;
      }
      const rc: number = await this.session.writeDeviceConfig(blob, r.cfg.support);
      if (rc === 0) {
        const verify: string = await this.verifyAfterWrite(this.targetSlot, blob);
        this.writeResult =
          `预置「${item.name}」写入成功（${blob.length} 字节，槽位 ${this.targetSlot === 1 ? 'A' : 'M'}）${verify}`;
      } else {
        this.writeResult = `写入失败，返回码 ${rc}`;
      }
      AppLog.info('xy', `预置写入 ${item.name} 返回 ${rc}，长度 ${blob.length}`);
    } catch (e) {
      this.writeResult = `写入异常：${(e as BusinessError).code}`;
    }
    this.busy = false;
  }

  private rawPresetText(name: string): string {
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const rm: resourceManager.ResourceManager = ctx.resourceManager;
      const bytes: Uint8Array = rm.getRawFileContentSync(`presets_raw/${name}.d`);
      return util.TextDecoder.create('utf-8').decodeToString(bytes);
    } catch (e) {
      return '';
    }
  }

  /** 用编码器的解码器还原设备包内容，给用户一个可读摘要 */
  private decodeSummary(bytes: Uint8Array): string {
    try {
      const cfg: XyConfig = XiaoyaoCodec.decode(bytes);
      const types: Map<number, number> = new Map<number, number>();
      for (let i = 0; i < cfg.keys.length; i++) {
        const t: number = cfg.keys[i].type;
        types.set(t, (types.get(t) === undefined ? 1 : (types.get(t) as number) + 1));
      }
      let typeText: string = '';
      types.forEach((count: number, type: number) => {
        typeText += (typeText.length > 0 ? ' / ' : '') + `type${type}×${count}`;
      });
      const parts: Array<string> = [];
      parts.push(`控件 ${cfg.keys.length} 个${typeText.length > 0 ? '（' + typeText + '）' : ''}`);
      if (cfg.direction !== null) {
        parts.push('方向盘 1');
      }
      if (cfg.mouse !== null) {
        parts.push('鼠标控件 1');
      }
      if (cfg.motions.length > 0) {
        parts.push(`摇杆 ${cfg.motions.length}`);
      }
      parts.push(`gameId=${cfg.gameId}`);
      // 不显示 cfg.slot：包头第 3 字节不是槽位号。原版 acv.java:276-278 把调用方传入的任意整数写进该字节
      //（abu.java:36 写死 0）；写到哪个空间由写入通道决定（A 走 0x2102，无 M 通道），与包头该字节无关。
      return '设备内映射：' + parts.join('，');
    } catch (e) {
      return '解码失败（包结构可能不完整）';
    }
  }

  /** 空间名的用户可读写法（A/M 用「空间」称呼，与安卓原版「保存到 A 空间」一致） */
  static spaceName(slot: number): string {
    return slot === XyConst.SLOT_M ? 'M 空间' : 'A 空间';
  }

  /**
   * 十六进制文本（形如 "02 01 02"，字节之间以单个空格分隔）对应的字节数。
   * 空格只出现在字节之间，所以字节数 = 空格数 + 1；空串返回 0。
   */
  static hexByteCount(hex: string): number {
    if (hex.length === 0) {
      return 0;
    }
    let spaces: number = 0;
    for (let i = 0; i < hex.length; i++) {
      if (hex.charAt(i) === ' ') {
        spaces++;
      }
    }
    return spaces + 1;
  }

  /** 校验设备返回的映射包结构；返回空串=合法，否则返回原因（不写回非法数据） */
  private validateBlob(b: Uint8Array): string {
    if (b.length < XyConst.MIN_BLOB) {
      return `长度 ${b.length} < ${XyConst.MIN_BLOB}`;
    }
    if (b[0] !== 0x02 || b[1] !== 0x01) {
      return '包头魔数不是 02 01';
    }
    if (b[2] !== 0x02 || b[4] !== 0x02) {
      return '包头结构不符';
    }
    const count: number = b[38];
    const streamLen: number = (b[39] & 0xFF) | ((b[40] & 0xFF) << 8);
    if (streamLen !== b.length - 41) {
      return `包头声明长度 ${streamLen} ≠ 实际 ${b.length - 41}`;
    }
    if (count === 0 && streamLen !== 0) {
      return '记录数为 0 但指令流非空';
    }
    return '';
  }

  private async doRead(slot: number): Promise<void> {
    this.busy = true;
    this.readResult = '正在读取…';
    try {
      const bytes: Uint8Array = await this.session.readDeviceMap(slot);
      if (bytes.length === 0) {
        this.readResult = `${MappingPage.spaceName(slot)}回读为空：键盘没有返回数据（这个空间可能是空的）`;
        this.busy = false;
        return;
      }
      let hex: string = '';
      for (let i = 0; i < bytes.length; i++) {
        const h: string = bytes[i].toString(16).toUpperCase();
        hex += (h.length < 2 ? '0' + h : h) + (i === bytes.length - 1 ? '' : ' ');
      }
      const valid: string = this.validateBlob(bytes);
      if (valid.length > 0) {
        this.readResult = `${MappingPage.spaceName(slot)}读到的数据不完整：${valid}（已存原始数据，但不会用它写回）`;
        SettingsStore.setXyBackup(slot, '');
      } else {
        SettingsStore.setXyBackup(slot, hex);
      }
      // 同时备份写尾包 support（0x2011）
      const sup: Uint8Array = await this.session.readDeviceSupport();
      if (sup.length >= 4) {
        SettingsStore.setXySupport(slot, this.bytesToHex(sup));
      }
      if (slot === XyConst.SLOT_A) {
        this.slotAHex = hex;
        this.backupAExists = true;
      } else {
        this.slotMHex = hex;
        this.backupMExists = true;
      }
      if (valid.length === 0) {
        this.readResult = `${MappingPage.spaceName(slot)}读取成功：${bytes.length} 字节，已备份到手机`;
        this.decodedSummary = this.decodeSummary(bytes);
      } else {
        this.decodedSummary = '';
      }
      AppLog.info('xy', `回读槽位 ${slot} 成功 ${bytes.length} 字节`);
    } catch (e) {
      this.readResult = `读取失败（错误码 ${(e as BusinessError).code}），请重连后重试`;
    }
    this.busy = false;
  }

  private async copyBackup(): Promise<void> {
    const text: string = `A=${this.slotAHex}\nM=${this.slotMHex}`;
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast('备份已复制');
    } catch (e) {
      this.toast('复制失败');
    }
  }

  private clearBackup(): void {
    SettingsStore.setXyBackup(XyConst.SLOT_A, '');
    SettingsStore.setXyBackup(XyConst.SLOT_M, '');
    this.slotAHex = '';
    this.slotMHex = '';
    this.backupAExists = false;
    this.backupMExists = false;
    this.toast('已清空本地备份');
  }

  private confirmManualWrite(): void {
    const blob: Uint8Array = this.hexToBytes(this.manualHex);
    if (blob.length === 0) {
      this.toast('请输入有效的十六进制字节');
      return;
    }
    if (blob.length > XyConst.MAX_BLOB) {
      this.toast(`超过上限 ${XyConst.MAX_BLOB} 字节`);
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '写入自定义字节包',
        message: `将写入 ${blob.length} 字节到外设（覆盖映射）。确定继续？`,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doWriteBlob(blob, '自定义包');
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '自定义写入确认失败');
    }
  }

  /**
   * 写入后自动回读并比对（真机验收的关键一步）。
   * 返回追加文案：一致 / 不一致（差异字节数）/ 回读为空。
   */
  private async verifyAfterWrite(slot: number, expected: Uint8Array): Promise<string> {
    try {
      const back: Uint8Array = await this.session.readDeviceMap(slot);
      if (back.length === 0) {
        return '；写入后回读为空（设备可能未落盘）';
      }
      let diff: number = 0;
      const n: number = Math.min(back.length, expected.length);
      for (let i = 0; i < n; i++) {
        if (back[i] !== expected[i]) {
          diff++;
        }
      }
      diff += Math.abs(back.length - expected.length);
      if (diff === 0 && back.length === expected.length) {
        AppLog.info('xy', `写入后回读一致（${back.length} 字节）`);
        return '；回读比对：一致 ✅';
      }
      AppLog.warn('xy', `写入后回读不一致：差异 ${diff} 字节（写 ${expected.length} / 读 ${back.length}）`);
      return `；回读比对：不一致（差异 ${diff} 字节，写 ${expected.length} / 读 ${back.length}）`;
    } catch (e) {
      return '；回读比对失败（可手动回读确认）';
    }
  }

  /** 备份里的 support 尾（4 字节），没有则全 0 */
  private supportOf(slot: number): Uint8Array {
    const hex: string = SettingsStore.getXySupport(slot);
    if (hex.length === 0) {
      return new Uint8Array(4);
    }
    const b: Uint8Array = this.hexToBytes(hex);
    const out: Uint8Array = new Uint8Array(4);
    for (let i = 0; i < 4 && i < b.length; i++) {
      out[i] = b[i];
    }
    return out;
  }

  private async doWriteBlob(blob: Uint8Array, label: string): Promise<void> {
    this.busy = true;
    this.writeResult = '写入中…';
    await this.session.refreshXiaoyaoStatus();
    const space: number = this.snap.xySpace;
    if (space >= 0 && space < blob.length) {
      this.writeResult = `设备剩余空间不足：${space} < ${blob.length} 字节，已中止`;
      this.busy = false;
      return;
    }
    try {
      const rc: number = await this.session.writeDeviceConfig(blob, new Uint8Array(4));
      if (rc === 0) {
        const verify: string = await this.verifyAfterWrite(this.targetSlot, blob);
        this.writeResult = `${label} 写入成功（${blob.length} 字节）${verify}`;
      } else {
        this.writeResult = `${label} 写入失败，返回码 ${rc}`;
      }
      AppLog.info('xy', `${label} 返回 ${rc}`);
    } catch (e) {
      this.writeResult = `${label} 写入异常：${(e as BusinessError).code}`;
    }
    this.busy = false;
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
    } catch (e) {
      AppLog.warn('ui', msg);
    }
  }

  private confirmWrite(slot: number): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '写回映射到外设',
        message: `将把本地备份写入槽位 ${slot === XyConst.SLOT_A ? 'A' : 'M'}（覆盖设备内该槽位）。写坏会丢失设备里的映射，确定继续？`,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doWrite(slot);
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '写回确认弹窗失败');
    }
  }

  private async refreshStatus(): Promise<void> {
    this.busy = true;
    try {
      await this.session.refreshXiaoyaoStatus();
      this.readResult = `通道状态已刷新：剩余空间 ${this.snap.xySpace} 字节`;
    } catch (e) {
      this.readResult = '刷新失败';
    }
    this.busy = false;
  }

  private async doWrite(slot: number): Promise<void> {
    const hex: string = SettingsStore.getXyBackup(slot);
    if (hex.length === 0) {
      this.writeResult = '没有备份，先回读';
      return;
    }
    const blob: Uint8Array = this.hexToBytes(hex);
    if (blob.length === 0 || blob.length > XyConst.MAX_BLOB) {
      this.writeResult = `备份长度异常：${blob.length} 字节`;
      return;
    }
    const bad: string = this.validateBlob(blob);
    if (bad.length > 0) {
      this.writeResult = `备份校验失败，拒绝写入：${bad}`;
      return;
    }
    this.busy = true;
    this.writeResult = '写入中…';
    // 写入前检查剩余空间（源 -1 = 空间不足，会中断）
    await this.session.refreshXiaoyaoStatus();
    const space: number = this.snap.xySpace;
    if (space >= 0 && space < blob.length) {
      this.writeResult = `设备剩余空间不足：${space} < ${blob.length} 字节，已中止`;
      this.busy = false;
      return;
    }
    try {
      const support: Uint8Array = this.supportOf(slot);
      const rc: number = await this.session.writeDeviceConfig(blob, support);
      if (rc === 0) {
        const verify: string = await this.verifyAfterWrite(slot, blob);
        this.writeResult = `槽位 ${slot} 写入成功（${blob.length} 字节）${verify}`;
      } else {
        this.writeResult = `写入失败，返回码 ${rc}`;
      }
      AppLog.info('xy', `写回槽位 ${slot} 返回 ${rc}`);
    } catch (e) {
      this.writeResult = `写入异常：${(e as BusinessError).code}`;
    }
    this.busy = false;
  }
}
