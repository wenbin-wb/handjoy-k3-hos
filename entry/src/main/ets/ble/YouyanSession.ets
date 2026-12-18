/**
 * 幽眼 USB 会话状态（D4=USB AOA 259；K5=387 / K6=388 / New K5=389=USB Host）。
 *
 * 与 K3 的 HjSession 完全独立（BLE 与 USB 两条线；K3 流程不受影响）。协议负载见
 * `protocol/YouyanProtocol.ets`（新基准 Android v1.30.3.3326）。
 */
import { YouyanAccessoryInfo, YouyanModels, YouyanUsb } from './YouyanUsb';
import {
  K5GunConfig, RandomState, YouyanBytes, YouyanCmd, YouyanConst, YouyanFrame, YouyanInputParser, YouyanProtocol,
  YouyanVersion
} from '../protocol/YouyanProtocol';
import { HjInputEvent } from '../protocol/HjProtocol';
import { SettingsStore } from '../common/SettingsStore';
import { AppLog } from '../common/AppLog';

/** 幽眼连接/设置快照（页面 @State 持有，整体替换触发刷新） */
export class YouyanSnapshot {
  /** 检测到 USB 设备（不一定已打开） */
  hasAccessory: boolean = false;
  accessory: YouyanAccessoryInfo | null = null;
  connected: boolean = false;
  connecting: boolean = false;
  statusText: string = '未连接';
  errorText: string = '';
  /** 型号：'D4' | 'K5' | 'K6' | 'New K5'（未连接时取枚举结果） */
  model: string = '';
  /** 259 / 387 / 388 / 389 */
  deviceType: number = -1;
  /** 主版本（2,80 → `ais`） */
  fw: YouyanVersion = new YouyanVersion();
  /** 升级器版本（3,85 → `aiy`；未读到 -1） */
  updaterGit: number = -1;
  /** D4：压枪 4 档力度（1,21 → `aiu`） */
  gunValues: Array<number> = [0, 0, 0, 0];
  /** D4：当前压枪档（1,23 → `aiv`） */
  gunIndex: number = -1;
  /** K5 系列：4 档压枪配置（1,21 逐档 → `aik`） */
  k5Guns: Array<K5GunConfig> = [];
  // ── USB K5/K6 设置 ──
  workInterval: number = -1;
  mouseWorkInterval: number = -1;
  randomValue: number = -1;
  randomTesting: boolean = false;
  audioSwitch: number = -1;
  audioReverse: number = -1;
  micVolume: number = -1;
  ori: number = -1;
  /** flash 日志长度（2,81）/ 内容（2,82 逐块拼 hex） */
  flashLogLen: number = -1;
  flashLogHex: string = '';
  /** K5 AI 模式：协议只有写命令(1,34)没有回读 → 记「本次会话最后发送的值」，-1 = 未发送/未知 */
  aiMode: number = -1;
  /** 最近一次收到的未知帧（专业模式/诊断展示） */
  lastFrameText: string = '';
  developerMode: boolean = false;
  /**
   * #159：本次连接是否由用户主动发起（connect(manual=true)，默认 true）。
   * false = refreshAccessory() 内部因 identityChanged 自动 disconnect+connect（由 2 秒轮询驱动）——
   * DeviceHub 不得因它改写「当前设备」偏好（会把用户正在用的 BLE 抢成 USB，与 HjSession.manualConnect 对称，#111）。
   */
  manualConnect: boolean = false;

  fwText(): string {
    return this.fw.major < 0 ? '未读到' : `${this.fw.major}.${this.fw.minor}.${this.fw.git}`;
  }

  /** 是否 K5 系列（K5/K6/New K5） */
  isK5(): boolean {
    return YouyanModels.isK5Family(this.model);
  }

  /** 空 K5 配置数组（4 档） */
  static emptyK5Guns(): Array<K5GunConfig> {
    const out: Array<K5GunConfig> = [];
    for (let i = 0; i < 4; i++) {
      const c: K5GunConfig = new K5GunConfig();
      c.index = i;
      out.push(c);
    }
    return out;
  }
}

/** 页面订阅器 */
export class YouyanListener {
  onState: (s: YouyanSnapshot) => void = (s: YouyanSnapshot): void => {
  };
  /** USB 幽眼输入事件（1,1 KEY_MOUSE）：与 BLE 的 HjInputEvent 同构，供「按键测试」页使用 */
  onInput: (ev: HjInputEvent) => void = (ev: HjInputEvent): void => {
  };
}

export class YouyanSession {
  private static instance: YouyanSession | undefined = undefined;

  static get(): YouyanSession {
    if (YouyanSession.instance === undefined) {
      YouyanSession.instance = new YouyanSession();
    }
    return YouyanSession.instance;
  }

  private usb: YouyanUsb = YouyanUsb.get();
  private state: YouyanSnapshot = new YouyanSnapshot();
  private listeners: Array<YouyanListener> = [];
  private initialized: boolean = false;
  private sessionSeq: number = 0;
  private inputParser: YouyanInputParser = new YouyanInputParser();
  /** flash log 分块：已发出上一块、等回包；收到回包才发下一块（Android FlashLogActivity） */
  private flashPending: boolean = false;
  /** #134③：分块等待回包的计时器 / 重发计数（300ms×3，与 Android FlashLogActivity:46-56 一致） */
  private flashTimer: number = -1;
  private flashRetry: number = 0;
  private static readonly FLASH_CHUNK_TIMEOUT_MS: number = 300;
  private static readonly FLASH_CHUNK_MAX_RETRY: number = 3;

  /** 把 USB 回调接到本会话（幂等） */
  init(): void {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    this.state.developerMode = SettingsStore.getDeveloperMode();
    this.state.k5Guns = YouyanSnapshot.emptyK5Guns();
    this.usb.hooks.onFrame = (frame: YouyanFrame): void => {
      this.onFrame(frame);
    };
    this.usb.hooks.onLost = (code: number): void => {
      this.onLost(code);
    };
  }

  addListener(l: YouyanListener): void {
    this.listeners.push(l);
  }

  removeListener(l: YouyanListener): void {
    const idx: number = this.listeners.indexOf(l);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  snapshot(): YouyanSnapshot {
    const s: YouyanSnapshot = new YouyanSnapshot();
    s.developerMode = this.state.developerMode;
    s.hasAccessory = this.state.hasAccessory;
    s.accessory = this.state.accessory;
    s.connected = this.state.connected;
    s.connecting = this.state.connecting;
    s.statusText = this.state.statusText;
    s.errorText = this.state.errorText;
    s.model = this.state.model;
    s.deviceType = this.state.deviceType;
    s.fw = this.state.fw;
    s.updaterGit = this.state.updaterGit;
    s.gunValues = this.state.gunValues.slice();
    s.gunIndex = this.state.gunIndex;
    s.k5Guns = [];
    for (let i = 0; i < this.state.k5Guns.length; i++) {
      s.k5Guns.push(this.state.k5Guns[i].clone());
    }
    s.workInterval = this.state.workInterval;
    s.mouseWorkInterval = this.state.mouseWorkInterval;
    s.randomValue = this.state.randomValue;
    s.randomTesting = this.state.randomTesting;
    s.audioSwitch = this.state.audioSwitch;
    s.audioReverse = this.state.audioReverse;
    s.micVolume = this.state.micVolume;
    s.ori = this.state.ori;
    s.flashLogLen = this.state.flashLogLen;
    s.flashLogHex = this.state.flashLogHex;
    s.aiMode = this.state.aiMode;
    s.lastFrameText = this.state.lastFrameText;
    s.manualConnect = this.state.manualConnect;
    return s;
  }

  private emitState(): void {
    const snap: YouyanSnapshot = this.snapshot();
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onState(snap);
      } catch (e) {
        AppLog.warn('usb', '幽眼状态回调异常', e);
      }
    }
  }

  setDeveloperMode(on: boolean): void {
    this.state.developerMode = on;
    this.emitState();
  }

  /** 轮询/前台刷新：更新「检测到设备」与型号（未连接时）；连接中断线则主动关闭复位 */
  refreshAccessory(): void {
    const info: YouyanAccessoryInfo | null = this.usb.enumerate();
    const has: boolean = info !== null;
    const hadAccessory: boolean = this.state.hasAccessory;
    const prevModel: string = this.state.model;
    const prevSerial: string = this.state.accessory !== null ? this.state.accessory.serialNumber : '';
    let changed: boolean = has !== this.state.hasAccessory;
    if (has && info !== null) {
      if (info.model !== this.state.model || info.serialNumber !== this.state.accessory?.serialNumber) {
        changed = true;
      }
    }
    // #134④：已连接时 serial/model 变了 = 换了另一台设备 → 必须先断开再按新设备重开
    // （旧实现只置 changed，继续沿用上一台的已连接状态与旧型号）。
    const identityChanged: boolean = this.state.connected && has && info !== null &&
      (info.model !== prevModel || info.serialNumber !== prevSerial);
    this.state.hasAccessory = has;
    this.state.accessory = info;
    // 重新插线是一次新的会话起点：清掉上一次连接失败遗留的错误，避免新设备一出现就带着旧红字。
    if (!hadAccessory && has && this.state.errorText.length > 0) {
      this.state.errorText = '';
      changed = true;
    }
    if (!this.state.connected && info !== null) {
      this.state.model = info.model;
      this.state.deviceType = info.deviceType;
    }
    // 拔出后不保留旧型号：否则切换设备面板/首页会同时显示旧型号与「未检测到」。
    if (!has && !this.state.connected && (this.state.model.length > 0 || this.state.deviceType !== -1)) {
      this.state.model = '';
      this.state.deviceType = -1;
      changed = true;
    }
    if (this.state.connected && !has) {
      this.disconnect();
      return;
    }
    if (identityChanged) {
      AppLog.info('usb', 'USB 设备身份变化（serial/model 变了）：复位旧连接并按新设备重开');
      this.disconnect();
      // #159：这是内部自动重开（2 秒轮询驱动的 identityChanged），不是用户点击「连接」——
      // manual=false，DeviceHub.onUsbState 不得据此把 preferred 抢成 USB。
      this.connect(false).then((ok: boolean): void => {
        if (!ok) {
          AppLog.warn('usb', '换设备后重新打开 USB 幽眼失败');
        }
      }, (e: Object): void => {
        AppLog.warn('usb', '换设备后重新打开 USB 幽眼异常', e);
      });
      return;
    }
    if (changed) {
      this.emitState();
    }
  }

  /**
   * 打开 USB 幽眼并读取初始信息。
   * @param manual 是否用户主动发起（首页/设备页点「连接」默认 true）；#159：refreshAccessory()
   *        内部因 identityChanged 的自动重开传 false，避免抢走用户手动选的 BLE 当前设备。
   */
  async connect(manual: boolean = true): Promise<boolean> {
    if (this.state.connected) {
      return true;
    }
    if (this.state.connecting) {
      return false;
    }
    this.init();
    this.state.connecting = true;
    this.state.manualConnect = manual;
    this.state.errorText = '';
    this.state.statusText = '正在打开 USB 幽眼…';
    this.emitState();
    const errs: Array<string> = [];
    const ok: boolean = await this.usb.open(errs);
    if (!ok) {
      this.state.connecting = false;
      this.state.errorText = errs.length > 0 ? errs.join('；') : '打开 USB 幽眼失败';
      this.state.statusText = '未连接';
      this.emitState();
      return false;
    }
    this.sessionSeq += 1;
    const info: YouyanAccessoryInfo | null = this.usb.enumerate();
    this.state.connected = true;
    this.state.connecting = false;
    this.state.statusText = '已连接 USB 幽眼';
    this.state.errorText = '';
    this.state.accessory = info;
    this.state.hasAccessory = info !== null;
    if (info !== null) {
      this.state.model = info.model;
      this.state.deviceType = info.deviceType;
    }
    this.state.fw = new YouyanVersion();
    this.state.updaterGit = -1;
    this.state.gunIndex = -1;
    this.state.gunValues = [0, 0, 0, 0];
    this.state.k5Guns = YouyanSnapshot.emptyK5Guns();
    this.state.workInterval = -1;
    this.state.mouseWorkInterval = -1;
    this.state.randomValue = -1;
    this.state.audioSwitch = -1;
    this.state.audioReverse = -1;
    this.state.micVolume = -1;
    this.state.ori = -1;
    // 重连不保留上次会话的日志/随机测试/未知帧提示。
    this.state.randomTesting = false;
    this.state.flashLogLen = -1;
    this.state.flashLogHex = '';
    this.state.aiMode = -1;
    this.state.lastFrameText = '';
    this.flashPending = false;
    this.flashRetry = 0;
    this.clearFlashTimer();
    this.inputParser.reset();
    this.emitState();
    AppLog.info('usb', `幽眼 USB 已连接（${this.state.model}，deviceType=${this.state.deviceType}）`);
    await this.readInitial();
    return true;
  }

  disconnect(): void {
    this.sessionSeq += 1;
    this.usb.close();
    const was: boolean = this.state.connected;
    this.state.connected = false;
    this.state.connecting = false;
    this.state.statusText = '未连接';
    this.state.errorText = '';
    this.flashPending = false;
    this.flashRetry = 0;
    this.clearFlashTimer();
    if (was) {
      AppLog.info('usb', '幽眼 USB 已断开');
    }
    this.emitState();
  }

  private onLost(code: number): void {
    // #94：异常断线与 disconnect() 同口径：作废在途会话序 + 清 flash 分块等待标记
    // （否则重连前若旧 flash 读的续体回来，会被 flashPending 挡住下一轮读取）。
    this.sessionSeq += 1;
    this.flashPending = false;
    this.flashRetry = 0;
    this.clearFlashTimer();
    this.usb.close();
    this.state.connected = false;
    this.state.connecting = false;
    this.state.statusText = '未连接';
    this.state.errorText = code !== 0 ? `USB 连接中断（${code}）` : 'USB 连接中断';
    AppLog.warn('usb', `幽眼 USB 连接中断（${code}）`);
    this.emitState();
  }

  /** 发送一帧（失败返回 false，不抛异常） */
  async send(frame: Uint8Array): Promise<boolean> {
    if (!this.state.connected) {
      return false;
    }
    return await this.usb.send(frame);
  }

  // ──────────────────────────────────────── 读取

  /**
   * 连接后的初始读取（对齐 Android）：
   * - 通用：主版本(2,80)、升级器(3,85)、设备/鼠标工作间隔(1,5)/(1,6)；
   * - D4（259）：读压枪 4 档(1,21 空) + 当前档(1,23)；
   * - K5 系列：读音频开关(4,118)、随机点击(1,29)、朝向(1,65) + 逐档读压枪配置(1,21 0..3)；
   * - K6（388）：另读音频反向(4,120)、麦克风音量(4,122)。
   */
  async readInitial(): Promise<void> {
    await this.send(YouyanProtocol.readMainVersion());
    await this.send(YouyanProtocol.readUpdaterVersion());
    await this.send(YouyanProtocol.readWorkInterval());
    await this.send(YouyanProtocol.readMouseWorkInterval());
    if (this.state.model === YouyanModels.D4) {
      await this.send(YouyanProtocol.readGun());
      await this.send(YouyanProtocol.readGunIndex());
      return;
    }
    await this.send(YouyanProtocol.readAudioSwitch());
    await this.send(YouyanProtocol.readRandomDelta());
    await this.send(YouyanProtocol.readOri());
    for (let i = 0; i < YouyanConst.GUN_GROUPS; i++) {
      await this.send(YouyanProtocol.readK5GunConfig(i));
    }
    if (this.state.model === YouyanModels.K6 || this.state.model === YouyanModels.NEW_K5) {
      await this.send(YouyanProtocol.readAudioReverse());
      await this.send(YouyanProtocol.readMicVolume());
    }
  }

  /** 重读设置（工作间隔/音频/随机/朝向 + 压枪）；#134② 同时重读固件/升级器版本（此前只有 readInitial 读） */
  async readSettings(): Promise<void> {
    await this.send(YouyanProtocol.readMainVersion());
    await this.send(YouyanProtocol.readUpdaterVersion());
    await this.send(YouyanProtocol.readWorkInterval());
    await this.send(YouyanProtocol.readMouseWorkInterval());
    if (this.state.model === YouyanModels.D4) {
      await this.send(YouyanProtocol.readGun());
      await this.send(YouyanProtocol.readGunIndex());
    } else {
      await this.send(YouyanProtocol.readAudioSwitch());
      await this.send(YouyanProtocol.readRandomDelta());
      await this.send(YouyanProtocol.readOri());
      for (let i = 0; i < YouyanConst.GUN_GROUPS; i++) {
        await this.send(YouyanProtocol.readK5GunConfig(i));
      }
      if (this.state.model === YouyanModels.K6 || this.state.model === YouyanModels.NEW_K5) {
        await this.send(YouyanProtocol.readAudioReverse());
        await this.send(YouyanProtocol.readMicVolume());
      }
    }
  }

  /** 读 flash 日志：先读长度（2,81），再分块读内容（2,82，每块 ≤256 字节） */
  async readFlashLog(): Promise<void> {
    this.state.flashLogLen = -1;
    this.state.flashLogHex = '';
    await this.send(YouyanProtocol.readFlashLogLen());
  }

  // ──────────────────────────────────────── 写入

  async writeParams(payload: Uint8Array): Promise<boolean> {
    return await this.send(YouyanProtocol.writeParams(payload));
  }

  /**
   * #112：写入成功就地更新本地快照 + 广播，不必等回包（基准 Android `aga.i()/j()`/`agb.java:95-111`
   * 等先赋值本地字段再发送）。否则 UsbDevicePanel 的 toggle 用“旧快照取反”算下一个值，
   * 永远只能发同一个电平；「当前：」类文案也会停留在写入前的旧值直到下一次整包刷新。
   */
  async writeGun(values: Array<number>): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeGun(values));
    if (ok) {
      this.state.gunValues = values.slice();
      this.emitState();
    }
    return ok;
  }

  async writeK5GunConfig(c: K5GunConfig): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeK5GunConfig(c.index, c.isSupport, c.isRepeat,
      c.power0, c.power1, c.power2));
    if (ok && c.index >= 0 && c.index < this.state.k5Guns.length) {
      this.state.k5Guns[c.index] = c.clone();
      this.emitState();
    }
    return ok;
  }

  async writeMacro(slot: number, bytes: Uint8Array): Promise<boolean> {
    return await this.send(YouyanProtocol.writeMacro(slot, bytes));
  }

  async writeReportMode(mode: number): Promise<boolean> {
    return await this.send(YouyanProtocol.reportMode(mode));
  }

  async writeWorkInterval(v: number): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeWorkInterval(v));
    if (ok) {
      this.state.workInterval = v;
      this.emitState();
    }
    return ok;
  }

  async writeMouseWorkInterval(v: number): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeMouseWorkInterval(v));
    if (ok) {
      this.state.mouseWorkInterval = v;
      this.emitState();
    }
    return ok;
  }

  async writeMouseResetTime(ms: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeMouseResetTime(ms));
  }

  async writeRandomDelta(value: number): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeRandomDelta(value));
    if (ok) {
      this.state.randomValue = value;
      this.emitState();
    }
    return ok;
  }

  async writeAudioSwitch(v: number): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeAudioSwitch(v));
    if (ok) {
      this.state.audioSwitch = v;
      this.emitState();
    }
    return ok;
  }

  async writeAudioReverse(v: number): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeAudioReverse(v));
    if (ok) {
      this.state.audioReverse = v;
      this.emitState();
    }
    return ok;
  }

  async writeMicVolume(v: number): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeMicVolume(v));
    if (ok) {
      this.state.micVolume = v;
      this.emitState();
    }
    return ok;
  }

  async writeOri(v: number): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeOri(v));
    if (ok) {
      this.state.ori = v;
      this.emitState();
    }
    return ok;
  }

  async writeAiMode(on: boolean): Promise<boolean> {
    const ok: boolean = await this.send(YouyanProtocol.writeAiMode(on));
    if (ok) {
      // 该命令无回读：只记录「本次会话最后发送的值」，并让页面能翻到「关」
      this.state.aiMode = on ? 1 : 0;
      this.emitState();
    }
    return ok;
  }

  async writeGundownEnable(on: boolean): Promise<boolean> {
    return await this.send(YouyanProtocol.writeGundownEnable(on));
  }

  async writeReqAutoClick(on: boolean): Promise<boolean> {
    return await this.send(YouyanProtocol.writeReqAutoClick(on));
  }

  async writeReqForce(v: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeReqForce(v));
  }

  // ──────────────────────────────────────── 收包

  private emitInput(ev: HjInputEvent): void {
    for (let i = 0; i < this.listeners.length; i++) {
      try {
        this.listeners[i].onInput(ev);
      } catch (e) {
        AppLog.warn('usb', '幽眼输入事件回调异常', e);
      }
    }
  }

  private onFrame(frame: YouyanFrame): void {
    if (AppLog.isVerbose()) {
      AppLog.debug('usb', `幽眼回包 cmd=${frame.cmd1},${frame.cmd2} len=${frame.data.length}`);
    }
    const cmd: number = frame.cmd();
    const d: Uint8Array = frame.data;
    let known: boolean = true;
    switch (cmd) {
      case YouyanCmd.KEY_MOUSE: {
        // Android air：USB 输入帧；fw>=8.11 才处理滚轮（8.9.256 的 D4 不处理）
        const evs: Array<HjInputEvent> = [];
        const fw: YouyanVersion = this.state.fw;
        const wheelOk: boolean = fw.major > 8 || (fw.major === 8 && fw.minor >= 11);
        this.inputParser.parse(d, evs, wheelOk);
        for (let i = 0; i < evs.length; i++) {
          this.emitInput(evs[i]);
        }
        break;
      }
      case YouyanCmd.MAIN_VERSION: {
        this.state.fw = YouyanProtocol.parseMainVersion(d);
        break;
      }
      case YouyanCmd.UPDATER_VERSION: {
        this.state.updaterGit = YouyanProtocol.parseUpdaterVersion(d);
        break;
      }
      case YouyanCmd.READ_GUN: {
        if (d.length === YouyanConst.GUN_GROUPS) {
          this.state.gunValues = YouyanProtocol.parseGun(d); // D4：4 字节力度
        } else {
          const c: K5GunConfig | null = YouyanProtocol.parseK5GunConfig(d);
          if (c !== null && c.index >= 0 && c.index < YouyanConst.GUN_GROUPS) {
            this.state.k5Guns[c.index] = c; // K5 系列：逐档配置
          }
        }
        break;
      }
      case YouyanCmd.READ_GUN_INDEX: {
        this.state.gunIndex = YouyanProtocol.parseGunIndex(d);
        break;
      }
      case YouyanCmd.READ_WORK_INTERVAL: {
        this.state.workInterval = YouyanProtocol.parseU8(d);
        break;
      }
      case YouyanCmd.READ_MOUSE_WORK_INTERVAL: {
        this.state.mouseWorkInterval = YouyanProtocol.parseU8(d);
        break;
      }
      case YouyanCmd.READ_RANDOM: {
        const r: RandomState | null = YouyanProtocol.parseRandomState(d);
        if (r !== null) {
          this.state.randomValue = r.value;
          this.state.randomTesting = r.testing;
        }
        break;
      }
      case YouyanCmd.READ_AUDIO: {
        this.state.audioSwitch = YouyanProtocol.parseU8(d);
        break;
      }
      case YouyanCmd.READ_AUDIO_REVERSE: {
        this.state.audioReverse = YouyanProtocol.parseU8(d);
        break;
      }
      case YouyanCmd.READ_MIC_VOLUME: {
        this.state.micVolume = YouyanProtocol.parseU8(d);
        break;
      }
      case YouyanCmd.READ_ORI: {
        this.state.ori = YouyanProtocol.parseU8(d);
        break;
      }
      case YouyanCmd.FLASH_LOG_LEN: {
        this.state.flashLogLen = YouyanProtocol.parseFlashLogLen(d);
        this.state.flashLogHex = '';
        this.flashPending = false;
        if (this.state.flashLogLen > 0) {
          this.requestFlashChunk();
        }
        break;
      }
      case YouyanCmd.FLASH_LOG: {
        this.state.flashLogHex += YouyanBytes.hex(d);
        this.flashPending = false;
        this.flashRetry = 0;
        this.clearFlashTimer();
        this.requestFlashChunk();
        break;
      }
      default: {
        known = false;
        break;
      }
    }
    if (!known) {
      this.state.lastFrameText = `cmd=${YouyanBytes.hex(new Uint8Array([frame.cmd1, frame.cmd2]))} len=${d.length}`;
      AppLog.info('usb', `幽眼未知帧 ${this.state.lastFrameText} len=${d.length}`);
    }
    // #116：KEY_MOUSE 输入帧（最高频，100Hz+）只走 onInput 事件回调，不重建/广播整份状态快照；
    // 只有设置/版本/日志等状态回包才 emitState（否则 DeviceHub 全量快照 + 各页重算被每帧击穿）。
    if (cmd === YouyanCmd.KEY_MOUSE) {
      return;
    }
    this.emitState();
  }

  /**
   * 请求 flash log 的下一块：按 Android FlashLogActivity，一块 194 字节、ago(addr, 总长度)，
   * 收到 2,82 回包后才发下一块（旧实现写 256 块并立刻连发，未对 Android）。
   */
  private clearFlashTimer(): void {
    if (this.flashTimer !== -1) {
      clearTimeout(this.flashTimer);
      this.flashTimer = -1;
    }
  }

  private requestFlashChunk(): void {
    if (this.flashPending) {
      return;
    }
    const total: number = this.state.flashLogLen;
    const got: number = Math.floor(this.state.flashLogHex.length / 2);
    if (total <= 0 || got >= total) {
      return;
    }
    this.flashPending = true;
    this.flashRetry = 0;
    this.sendFlashChunk(got, total);
  }

  /** #134③：发一块 + 300ms 超时计时；丢回包时最多重发 3 次，不再永久卡在 flashPending */
  private sendFlashChunk(got: number, total: number): void {
    this.clearFlashTimer();
    this.flashTimer = setTimeout((): void => {
      this.flashTimer = -1;
      this.onFlashChunkTimeout(got, total);
    }, YouyanSession.FLASH_CHUNK_TIMEOUT_MS);
    this.send(YouyanProtocol.readFlashLog(got, total)).then((ok: boolean): void => {
      if (!ok) {
        this.onFlashChunkTimeout(got, total);
      }
    }, (e: Error): void => {
      AppLog.warn('usb', '读取 flash 日志失败', e);
      this.onFlashChunkTimeout(got, total);
    });
  }

  private onFlashChunkTimeout(got: number, total: number): void {
    // 已收到该块 / 已断开 / 已发起新一轮读取 → 忽略这次迟到的超时
    if (!this.flashPending || this.state.flashLogLen !== total ||
      Math.floor(this.state.flashLogHex.length / 2) !== got) {
      return;
    }
    this.flashRetry += 1;
    if (this.flashRetry > YouyanSession.FLASH_CHUNK_MAX_RETRY) {
      this.flashPending = false;
      this.clearFlashTimer();
      AppLog.warn('usb', `flash 日志分块无响应：已重发 ${YouyanSession.FLASH_CHUNK_MAX_RETRY} 次，停止（已收 ${got}/${total} 字节）`);
      return;
    }
    this.sendFlashChunk(got, total);
  }
}
