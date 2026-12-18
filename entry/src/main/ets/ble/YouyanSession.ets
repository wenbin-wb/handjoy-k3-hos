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
  /** 最近一次收到的未知帧（专业模式/诊断展示） */
  lastFrameText: string = '';
  developerMode: boolean = false;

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
    s.lastFrameText = this.state.lastFrameText;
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
    let changed: boolean = has !== this.state.hasAccessory;
    if (has && info !== null) {
      if (info.model !== this.state.model || info.serialNumber !== this.state.accessory?.serialNumber) {
        changed = true;
      }
    }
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
    if (changed) {
      this.emitState();
    }
  }

  /** 打开 USB 幽眼并读取初始信息 */
  async connect(): Promise<boolean> {
    if (this.state.connected) {
      return true;
    }
    if (this.state.connecting) {
      return false;
    }
    this.init();
    this.state.connecting = true;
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
    this.state.lastFrameText = '';
    this.flashPending = false;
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

  /** 重读设置（工作间隔/音频/随机/朝向 + 压枪） */
  async readSettings(): Promise<void> {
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

  async writeGun(values: Array<number>): Promise<boolean> {
    return await this.send(YouyanProtocol.writeGun(values));
  }

  async writeK5GunConfig(c: K5GunConfig): Promise<boolean> {
    return await this.send(YouyanProtocol.writeK5GunConfig(c.index, c.isSupport, c.isRepeat,
      c.power0, c.power1, c.power2));
  }

  async writeMacro(slot: number, bytes: Uint8Array): Promise<boolean> {
    return await this.send(YouyanProtocol.writeMacro(slot, bytes));
  }

  async writeReportMode(mode: number): Promise<boolean> {
    return await this.send(YouyanProtocol.reportMode(mode));
  }

  async writeWorkInterval(v: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeWorkInterval(v));
  }

  async writeMouseWorkInterval(v: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeMouseWorkInterval(v));
  }

  async writeMouseResetTime(ms: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeMouseResetTime(ms));
  }

  async writeRandomDelta(value: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeRandomDelta(value));
  }

  async writeAudioSwitch(v: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeAudioSwitch(v));
  }

  async writeAudioReverse(v: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeAudioReverse(v));
  }

  async writeMicVolume(v: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeMicVolume(v));
  }

  async writeOri(v: number): Promise<boolean> {
    return await this.send(YouyanProtocol.writeOri(v));
  }

  async writeAiMode(on: boolean): Promise<boolean> {
    return await this.send(YouyanProtocol.writeAiMode(on));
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
    AppLog.debug('usb', `幽眼回包 cmd=${frame.cmd1},${frame.cmd2} len=${frame.data.length}`);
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
      AppLog.info('usb', `幽眼未知帧 ${this.state.lastFrameText} data=${YouyanBytes.hex(d)}`);
    }
    this.emitState();
  }

  /**
   * 请求 flash log 的下一块：按 Android FlashLogActivity，一块 194 字节、ago(addr, 总长度)，
   * 收到 2,82 回包后才发下一块（旧实现写 256 块并立刻连发，未对 Android）。
   */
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
    this.send(YouyanProtocol.readFlashLog(got, total)).then((ok: boolean): void => {
      if (!ok) {
        this.flashPending = false;
      }
    }, (e: Error): void => {
      this.flashPending = false;
      AppLog.warn('usb', '读取 flash 日志失败', e);
    });
  }
}
