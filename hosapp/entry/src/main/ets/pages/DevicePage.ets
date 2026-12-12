/**
 * 设备页：设备信息、设备侧设置、GATT 服务树。
 * 规范：NavDestination 页面；设置项按设备能力矩阵置灰并给出原因，不做「看起来能用其实不支持」的假按钮。
 */
import { promptAction } from '@kit.ArkUI';
import { HjSession, ConnSnapshot, HjListener } from '../ble/HjSession';
import { HjProtoGen } from '../ble/HjBleCentral';
import { HjConnectType, HjPadType } from '../common/HjConst';
import { HjEventKind, HjInputEvent } from '../protocol/HjProtocol';
import { HjKeyCode } from '../protocol/HjKeyEvent';
import { AppLog } from '../common/AppLog';
import { BusinessError } from '@kit.BasicServicesKit';
import { BreakpointUtil, ScreenTier } from '../common/BreakpointUtil';
import { SectionCard, InfoRow, StatusChip, ActionTile } from '../view/Widgets';

@Component
export struct DevicePage {
  @State tier: number = ScreenTier.COMPACT;
  @State snap: ConnSnapshot = new ConnSnapshot();
  @State showServices: boolean = false;
  @State keymapHint: string = '';
  @State targetSlot: number = 1;
  @State capturing: boolean = false;
  @State capturedKeys: Array<number> = [];

  private session: HjSession = HjSession.get();
  private listener: HjListener = new HjListener();

  aboutToAppear(): void {
    this.tier = BreakpointUtil.tier(this.getUIContext());
    this.listener.onState = (s: ConnSnapshot): void => {
      this.snap = s;
    };
    this.listener.onError = (msg: string): void => {
      this.toast(msg);
    };
    this.listener.onInput = (): void => {
    };
    this.listener.onEvent = (ev: HjInputEvent): void => {
      if (!this.capturing || ev.kind !== HjEventKind.KEY || ev.action !== 1) {
        return;
      }
      for (let i = 0; i < this.capturedKeys.length; i++) {
        if (this.capturedKeys[i] === ev.code) {
          return;
        }
      }
      if (this.capturedKeys.length >= 7) {
        return;
      }
      const next: Array<number> = this.capturedKeys.slice();
      next.push(ev.code);
      this.capturedKeys = next;
      if (next.length === 7) {
        this.capturing = false;
        this.keymapHint = '已录满 7 个键，可点「写入槽位」';
      }
    };
    this.session.addListener(this.listener);
    this.snap = this.session.snapshot();
  }

  aboutToDisappear(): void {
    this.session.removeListener(this.listener);
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2000 });
    } catch (e) {
      // 页面已销毁时忽略
    }
  }

  /** 固件升级链路的人类可读判定（来自设备能力矩阵） */
  private oadText(): string {
    const kind: number = this.snap.capability.oad;
    if (kind === 1) {
      return 'Nordic DFU（广播名 D 后缀）';
    }
    if (kind === 2) {
      return 'Chip559 IAP（广播名 U 后缀 / F000FFD0）';
    }
    if (kind === 3) {
      return '当前固件无 OAD 服务';
    }
    return '未知（需连接后按服务探测）';
  }

  /** 键码列表 → 可读名称 */
  private cjzcNames(keys: Array<number>): string {
    let s: string = '';
    for (let i = 0; i < keys.length; i++) {
      const name: string = HjKeyCode.nameOf(keys[i]);
      s += (s.length > 0 ? ' / ' : '') + (keys[i] === -999 ? '未绑定' : name);
    }
    return s.length > 0 ? s : '（空）';
  }

  private async doWriteKeymap(): Promise<void> {
    try {
      this.keymapHint = `正在写入槽位 ${this.targetSlot}…`;
      await this.session.writeKeymap(this.targetSlot, this.capturedKeys);
      this.keymapHint = `已下发写入槽位 ${this.targetSlot}，请点该槽位按钮回读核对`;
    } catch (e) {
      this.keymapHint = `写入失败：${(e as BusinessError).code}`;
    }
  }

  private startCapture(): void {
    this.capturedKeys = [];
    this.capturing = true;
    this.keymapHint = '请依次按下 7 个要绑定的键（同一键不会重复计数）';
  }

  private confirmWriteKeymap(): void {
    try {
      this.getUIContext().showAlertDialog({
        title: `写入键位槽 ${this.targetSlot}`,
        message: `将把 ${this.cjzcNames(this.capturedKeys)} 写入设备槽位 ${this.targetSlot}（覆盖原值）。是否继续？`,
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '写入',
          fontColor: $r('app.color.danger'),
          action: (): void => {
            this.doWriteKeymap();
          }
        }
      });
    } catch (e) {
      AppLog.warn('ui', '键位槽写入确认失败');
    }
  }

  private isV2(): boolean {
    return this.snap.gen === HjProtoGen.V2;
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: BreakpointUtil.gutter(this.tier) }) {
          this.basicCard()
          this.infoCard()
          this.actionCard()
          this.settingCard()
          this.firmwareCard()
          this.servicesCard()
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
    .title($r('app.string.nav_device'))
    .backgroundColor($r('app.color.bg_page'))
  }

  @Builder
  basicCard(): void {
    SectionCard({ title: '连接' }) {
      Column({ space: 6 }) {
        Row() {
          Text(this.snap.deviceName.length > 0 ? this.snap.deviceName : '未连接')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Blank()
          StatusChip(this.snap.connected ? '在线' : '离线', this.snap.connected ? 1 : 0)
        }
        .width('100%')
        InfoRow('设备地址', this.snap.deviceId.length > 0 ? this.snap.deviceId : '-')
        InfoRow('协议代际', this.snap.protoText())
        InfoRow('信号强度', this.snap.rssi !== 0 ? `${this.snap.rssi} dBm` : '-')
        InfoRow('型号识别', this.snap.capability.label)
        if (this.snap.statusText.length > 0) {
          Text(this.snap.statusText)
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  infoCard(): void {
    SectionCard({ title: '设备信息' }) {
      Column({ space: 6 }) {
        InfoRow('固件版本', this.snap.firmwareText())
        InfoRow('芯片型号', this.snap.ic < 0 ? '-' : `${this.snap.ic}`)
        InfoRow('序列号', this.snap.serial.length > 0 ? this.snap.serial : '-')
        InfoRow('电量', this.snap.battery < 0 ? '-' : `${this.snap.battery}%`, this.snap.battery >= 0 && this.snap.battery < 20 ? $r('app.color.warning') : $r('app.color.text_secondary'))
        InfoRow('连接参数', this.snap.connInterval < 0 ? '-' :
                                                `${this.snap.connInterval} / ${this.snap.connLatency} / ${this.snap.connTimeout}`, undefined)
        InfoRow('固件镜像', this.snap.imageAbi.length > 0 ? this.snap.imageAbi : '-')
        InfoRow('触摸板模式', this.snap.padType < 0 ? '-' : (this.snap.padType === HjPadType.ABSOLUTE ? '绝对' : '相对'))
        InfoRow('连接方式', this.snap.connectType < 0 ? '-' : (this.snap.connectType === HjConnectType.HID ? 'HID' : 'BLE'))
      }
      .width('100%')
    }
  }

  @Builder
  actionCard(): void {
    SectionCard({ title: '操作' }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          ActionTile({
            title: '刷新设备信息',
            desc: '固件/序列号/连接参数',
            isEnabled: this.snap.connected,
            onTap: (): void => {
              this.session.refreshInfo();
              this.toast('已发送查询命令');
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: '切换为 HID 模式',
            desc: '切到 HID 后用系统蓝牙配对',
            primary: this.snap.connected,
            isEnabled: this.snap.connected,
            onTap: (): void => {
              this.switchHid();
            }
          })
            .layoutWeight(1)
        }
        .width('100%')

        Row({ space: 10 }) {
          ActionTile({
            title: '请求连接参数',
            desc: '读取 interval/latency/timeout',
            isEnabled: this.snap.connected,
            onTap: (): void => {
              this.session.refreshInfo();
            }
          })
            .layoutWeight(1)
          ActionTile({
            title: this.snap.connected ? '断开连接' : '重新连接',
            desc: this.snap.connected ? '释放当前连接' : '连接上次设备',
            isEnabled: this.snap.connected || this.snap.deviceId.length > 0,
            onTap: (): void => {
              if (this.snap.connected) {
                this.session.disconnect();
              } else {
                this.session.connect(this.snap.deviceId, this.snap.deviceName);
              }
            }
          })
            .layoutWeight(1)
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  settingCard(): void {
    SectionCard({ title: '设备侧设置', subtitle: !this.snap.connected ? '未连接' : (this.isV2() ? 'V2 协议' : 'V1 协议') }) {
      Column({ space: 12 }) {
        // 触摸板模式
        Column({ space: 6 }) {
          Row() {
            Text('触摸板模式')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Blank()
            Text(this.settingReason('pad'))
              .fontSize(10)
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')

          Row({ space: 10 }) {
            Button('绝对')
              .layoutWeight(1)
              .height($r('app.float.touch_min'))
              .backgroundColor($r('app.color.btn_secondary_bg'))
              .fontColor($r('app.color.text_primary'))
              .enabled(this.canSetPadType())
              .onClick(() => {
                this.session.setPadType(HjPadType.ABSOLUTE);
                this.toast('已下发：触摸板=绝对');
              })
              .accessibilityText('设置触摸板为绝对模式')
            Button('相对')
              .layoutWeight(1)
              .height($r('app.float.touch_min'))
              .backgroundColor($r('app.color.btn_secondary_bg'))
              .fontColor($r('app.color.text_primary'))
              .enabled(this.canSetPadType())
              .onClick(() => {
                this.session.setPadType(HjPadType.RELATIVE);
                this.toast('已下发：触摸板=相对');
              })
              .accessibilityText('设置触摸板为相对模式')
          }
          .width('100%')
        }

        Divider().color($r('app.color.divider'))

        // 键位槽
        Column({ space: 6 }) {
          Row() {
            Text('PUBG 键位槽 1-8')
              .fontSize($r('app.float.font_body'))
              .fontColor($r('app.color.text_primary'))
            Blank()
            Text(this.settingReason('keymap'))
              .fontSize(10)
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')

          Row({ space: 8 }) {
            ForEach([1, 2, 3, 4, 5, 6, 7, 8], (slot: number) => {
              Button(`${slot}`)
                .layoutWeight(1)
                .height($r('app.float.touch_min'))
                .padding(0)
                .fontSize(12)
                .backgroundColor($r('app.color.btn_secondary_bg'))
                .fontColor($r('app.color.text_primary'))
                .enabled(this.canSetKeymap())
                .onClick(() => {
                  this.targetSlot = slot;
                  this.session.requestKeymap(slot);
                  this.keymapHint = `已请求键位槽 ${slot}，回包稍后显示`;
                })
                .accessibilityText(`读取键位槽 ${slot}`)
            }, (slot: number) => `${slot}`)
          }
          .width('100%')

          if (this.keymapHint.length > 0) {
            Text(this.keymapHint)
              .fontSize(10)
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          }

          if (this.snap.cjzcKeys.length > 0) {
            Text(`槽位 ${this.snap.cjzcSlot} 回包：${this.cjzcNames(this.snap.cjzcKeys)}`)
              .fontSize(10)
              .fontColor($r('app.color.brand'))
              .width('100%')
              .padding(8)
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius($r('app.float.radius_chip'))
          }

          if (this.capturing) {
            Text(`录制中（${this.capturedKeys.length}/7）：${this.cjzcNames(this.capturedKeys)}`)
              .fontSize(10)
              .fontColor($r('app.color.warning'))
              .width('100%')
          }

          Row({ space: 10 }) {
            ActionTile({
              title: this.capturing ? '停止录制' : '录制 7 个键',
              desc: this.capturing ? '按设备上的键依次录入' : '按下要绑定的键',
              isEnabled: this.canSetKeymap(),
              onTap: (): void => {
                if (this.capturing) {
                  this.capturing = false;
                } else {
                  this.startCapture();
                }
              }
            })
              .layoutWeight(1)
            ActionTile({
              title: `写入槽位 ${this.targetSlot}`,
              desc: this.capturedKeys.length === 7 ? '覆盖该槽位 7 个键' : '需先录满 7 个键',
              isEnabled: this.canSetKeymap() && this.capturedKeys.length === 7 && !this.capturing,
              onTap: (): void => {
                this.confirmWriteKeymap();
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
  firmwareCard(): void {
    SectionCard({ title: '固件升级', subtitle: '实验性 · 未开放写入' }) {
      Column({ space: 6 }) {
        InfoRow('当前固件', this.snap.firmwareText())
        InfoRow('芯片型号', this.snap.ic < 0 ? '-' : `${this.snap.ic}`)
        InfoRow('固件镜像', this.snap.imageAbi.length > 0 ? this.snap.imageAbi : '-')
        InfoRow('升级链路判定', this.oadText())
        Text('升级链路（按 docs/08 逆向结论）：主固件走 TI 风格 OAD（服务 F000FFC0），兼容固件走 Chip559 OAD（F000FFD0），' +
          '数据统一为 16 字节块写入，设备 notify 驱动逐块推进。')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        Text('为避免设备变砖，本版本只读不写：原实现无回读校验、无断点续传、进度≥99% 时错误会被当作成功。' +
          '写入功能需在真实设备上完成断电/断连/CRC 校验联调后再开放。')
          .fontSize(10)
          .fontColor($r('app.color.warning'))
          .width('100%')
      }
      .width('100%')
    }
  }

  @Builder
  servicesCard(): void {
    SectionCard({ title: 'GATT 服务', subtitle: this.showServices ? '点击收起' : '点击展开' }) {
      Column({ space: 8 }) {
        Text(this.snap.servicesText.length > 0
          ? (this.showServices ? this.snap.servicesText : '已获取服务列表，展开查看')
          : '连接后显示设备暴露的服务与特征值')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
          .fontFamily('monospace')
          .width('100%')
          .maxLines(this.showServices ? 60 : 1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .onClick(() => {
        this.showServices = !this.showServices;
      })
      .accessibilityText(this.showServices ? '收起 GATT 服务列表' : '展开 GATT 服务列表')
    }
  }

  // ---------------- 逻辑 ----------------

  private canSetPadType(): boolean {
    return this.snap.connected && !this.isV2() && this.snap.capability.supportsPadType;
  }

  private canSetKeymap(): boolean {
    return this.snap.connected && !this.isV2() && this.snap.capability.supportsKeymapSlot;
  }

  private settingReason(kind: string): string {
    if (!this.snap.connected) {
      return '未连接';
    }
    if (this.isV2()) {
      return 'V2 设备协议内无该命令';
    }
    if (kind === 'pad' && !this.snap.capability.supportsPadType) {
      return '该型号不支持';
    }
    if (kind === 'keymap' && !this.snap.capability.supportsKeymapSlot) {
      return '该型号不支持';
    }
    return '可用';
  }

  private async switchHid(): Promise<void> {
    await this.session.setConnectType(HjConnectType.HID);
    this.toast('已发送切换命令；请断开后到系统蓝牙里配对');
  }
}
