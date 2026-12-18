/**
 * 幽眼 USB 传输层（D4 走 USB Accessory/AOA；K5/K6/New K5 走 USB Host bulk），鸿蒙 API 14+。
 *
 * 一手依据：docs/30-harmonyos-usb-accessory.md；
 * 新基准 Android v1.30.3.3326 的 `z1/afv`（HJUsbDeviceConnection）：
 * - 先 `UsbManager.getAccessoryList()`（AOA 配件）→ D4：deviceType=259，`afs` AccessoryCommunicator
 *   经 `openAccessory` → fd 读写；
 * - 否则 `UsbManager.getDeviceList()`（USB Host）→ 找 interface class=255 / subclass=241 / protocol=1
 *   （`z1/afx.a(UsbDevice)` 的匹配条件）→ K5（387）/ K6（388，PID 19254）/ New K5（389，PID 19255），
 *   用 bulkTransfer 读写（in 端点 0x80，out 端点其余）。
 *
 * 帧协议两条链路完全一致（`z1/aia` UsbPacket：外层 [totalLen u16][02 02] + 内层 E3E3…）。
 * 权限：ACCESSORY 用 `hasAccessoryRight/requestAccessoryRight`；HOST 用 `requestRight(device.name)`；
 * 都不需要在 module.json5 声明 USB 权限（见 docs/30 §2）。
 */
import { BusinessError, usbManager } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppLog } from '../common/AppLog';
import { YouyanFrame, YouyanFrameReader } from '../protocol/YouyanProtocol';

/** USB 相关错误码（SDK d.ts；集中常量避免魔法值） */
export class YouyanUsbCode {
  static readonly SERVICE_EXCEPTION: number = 14400004;
  static readonly FS_INTERRUPTED: number = 13900004;
  static readonly FS_IO_ERROR: number = 13900005;
  static readonly FS_BAD_FD: number = 13900008;
  static readonly FS_TRY_AGAIN: number = 13900010;
  static readonly FS_INVALID_ARGUMENT: number = 13900020;
  static readonly FS_WOULD_BLOCK: number = 13900034;
  /** 无配件（getAccessoryList 抛 14400004）：正常状态，不刷错误 */
  static readonly NO_ACCESSORY: number = 14400004;
  /** #109：USB Host 真实断线类错误（access denied 14400001 / no such device 14400008 / pipe invalid 14400013） */
  static readonly HOST_ACCESS_DENIED: number = 14400001;
  static readonly HOST_NO_DEVICE: number = 14400008;
  static readonly HOST_PIPE_INVALID: number = 14400013;
}

/** 连线方式 */
export class YouyanLink {
  static readonly NONE: number = 0;
  /** USB Accessory / AOA（D4） */
  static readonly ACCESSORY: number = 1;
  /** USB Host bulk（K5 / K6 / New K5） */
  static readonly HOST: number = 2;
}

/** 型号 → deviceType（`afv.java` 构造） */
export class YouyanModels {
  static readonly D4: string = 'D4';
  static readonly K5: string = 'K5';
  static readonly K6: string = 'K6';
  static readonly NEW_K5: string = 'New K5';
  static readonly TYPE_D4: number = 259;
  static readonly TYPE_K5: number = 387;
  static readonly TYPE_K6: number = 388;
  static readonly TYPE_NEW_K5: number = 389;

  /** 是否 K5 系列（K5 / New K5 / K6；用 K5 策略 `aga`/`agb`） */
  static isK5Family(model: string): boolean {
    return model === YouyanModels.K5 || model === YouyanModels.K6 || model === YouyanModels.NEW_K5;
  }

  static typeOf(model: string): number {
    if (model === YouyanModels.K5) {
      return YouyanModels.TYPE_K5;
    }
    if (model === YouyanModels.K6) {
      return YouyanModels.TYPE_K6;
    }
    if (model === YouyanModels.NEW_K5) {
      return YouyanModels.TYPE_NEW_K5;
    }
    return YouyanModels.TYPE_D4;
  }
}

/** 配件/设备描述（`USBAccessory` 或 `USBDevice` 的只读字段拷贝，展示用） */
export class YouyanAccessoryInfo {
  /** YouyanLink */
  link: number = YouyanLink.NONE;
  /** 'D4' | 'K5' | 'K6' | 'New K5' */
  model: string = '';
  /** 259 / 387 / 388 / 389 */
  deviceType: number = -1;
  manufacturer: string = '';
  product: string = '';
  description: string = '';
  version: string = '';
  serialNumber: string = '';
  /** USB Host：设备名（requestRight 入参） */
  usbDeviceName: string = '';
  vendorId: number = -1;
  productId: number = -1;

  /** 一行展示 */
  label(): string {
    const parts: Array<string> = [];
    if (this.model.length > 0) {
      parts.push(this.model);
    }
    const mf: string = this.manufacturer.length > 0 ? this.manufacturer
      : (this.product.length > 0 ? this.product : this.description);
    if (mf.length > 0) {
      parts.push(mf);
    }
    if (this.link === YouyanLink.HOST && this.productId >= 0) {
      parts.push(`PID ${this.productId}`);
    }
    return parts.length > 0 ? parts.join(' · ') : 'USB 幽眼';
  }
}

/** 传输层回调 */
export class YouyanUsbHooks {
  onFrame: (frame: YouyanFrame) => void = (frame: YouyanFrame): void => {
  };
  /** 读循环异常/断开（code = BusinessError.code，0 = 未知） */
  onLost: (code: number) => void = (code: number): void => {
  };
}

export class YouyanUsb {
  private static instance: YouyanUsb | undefined = undefined;

  static get(): YouyanUsb {
    if (YouyanUsb.instance === undefined) {
      YouyanUsb.instance = new YouyanUsb();
    }
    return YouyanUsb.instance;
  }

  private static readonly TAG: string = 'usb';
  private static readonly READ_CHUNK_BYTES: number = 4096;
  private static readonly EMPTY_READ_BACKOFF_MS: number = 20;
  private static readonly ERROR_BACKOFF_MS: number = 50;
  private static readonly MAX_CONSECUTIVE_ERRORS: number = 10;
  private static readonly WRITE_WAIT_MAX_MS: number = 2000;
  /** USB Host bulk 传输超时（ms；`afx` 读用 10、写用 500） */
  private static readonly HOST_READ_TIMEOUT_MS: number = 100;
  private static readonly HOST_WRITE_TIMEOUT_MS: number = 500;
  /** #109：连续「无数据/超时」日志的节流间隔（不刷屏，也不把超时累计成掉线） */
  private static readonly HOST_TRANSIENT_LOG_MS: number = 10000;

  hooks: YouyanUsbHooks = new YouyanUsbHooks();
  private reader: YouyanFrameReader = new YouyanFrameReader();
  // AOA 通路
  private accHandle: usbManager.USBAccessoryHandle | null = null;
  private accessory: Readonly<usbManager.USBAccessory> | null = null;
  // USB Host 通路
  private hostDevice: usbManager.USBDevice | null = null;
  private hostIface: usbManager.USBInterface | null = null;
  private hostPipe: usbManager.USBDevicePipe | null = null;
  private hostEpIn: usbManager.USBEndpoint | null = null;
  private hostEpOut: usbManager.USBEndpoint | null = null;
  private link: number = YouyanLink.NONE;
  private generation: number = 0;
  private stopRequested: boolean = false;
  private writing: boolean = false;

  /** 枚举当前 USB 幽眼（AOA 配件优先，其次 USB Host；无设备返回 null；不弹窗、不打开） */
  enumerate(): YouyanAccessoryInfo | null {
    const acc: YouyanAccessoryInfo | null = this.enumerateAccessory();
    if (acc !== null) {
      return acc;
    }
    return this.enumerateHost();
  }

  private enumerateAccessory(): YouyanAccessoryInfo | null {
    try {
      const list: Array<Readonly<usbManager.USBAccessory>> = usbManager.getAccessoryList();
      if (list.length === 0) {
        return null;
      }
      const a: Readonly<usbManager.USBAccessory> = list[0];
      const info: YouyanAccessoryInfo = new YouyanAccessoryInfo();
      info.link = YouyanLink.ACCESSORY;
      info.model = YouyanModels.D4;
      info.deviceType = YouyanModels.TYPE_D4;
      info.manufacturer = a.manufacturer;
      info.product = a.product;
      info.description = a.description;
      info.version = a.version;
      info.serialNumber = a.serialNumber;
      return info;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      if (err.code !== YouyanUsbCode.NO_ACCESSORY) {
        AppLog.warn(YouyanUsb.TAG, `枚举 USB 配件失败（${err.code} ${err.message}）`, err);
      }
      return null;
    }
  }

  private enumerateHost(): YouyanAccessoryInfo | null {
    try {
      const list: Array<Readonly<usbManager.USBDevice>> = usbManager.getDevices();
      for (let i = 0; i < list.length; i++) {
        const d: Readonly<usbManager.USBDevice> = list[i];
        const iface: usbManager.USBInterface | null = YouyanUsb.findYouyanInterface(d);
        if (iface === null) {
          continue;
        }
        const info: YouyanAccessoryInfo = new YouyanAccessoryInfo();
        info.link = YouyanLink.HOST;
        info.deviceType = d.productId === 19254 ? YouyanModels.TYPE_K6
          : (d.productId === 19255 ? YouyanModels.TYPE_NEW_K5 : YouyanModels.TYPE_K5);
        info.model = info.deviceType === YouyanModels.TYPE_K6 ? YouyanModels.K6
          : (info.deviceType === YouyanModels.TYPE_NEW_K5 ? YouyanModels.NEW_K5 : YouyanModels.K5);
        info.manufacturer = d.manufacturerName;
        info.product = d.productName;
        info.description = d.serial;
        info.version = d.version;
        info.serialNumber = d.serial;
        info.usbDeviceName = d.name;
        info.vendorId = d.vendorId;
        info.productId = d.productId;
        return info;
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(YouyanUsb.TAG, `枚举 USB 设备失败（${err.code} ${err.message}）`, err);
    }
    return null;
  }

  /** 找幽眼接口：class 255 / subclass 241 / protocol 1（`afx.a(UsbDevice)` 的匹配条件） */
  private static findYouyanInterface(d: Readonly<usbManager.USBDevice>): usbManager.USBInterface | null {
    for (let i = 0; i < d.configs.length; i++) {
      const cfg: usbManager.USBConfiguration = d.configs[i];
      for (let j = 0; j < cfg.interfaces.length; j++) {
        const it: usbManager.USBInterface = cfg.interfaces[j];
        if (it.clazz === 255 && it.subClass === 241 && it.protocol === 1) {
          return it;
        }
      }
    }
    return null;
  }

  isOpen(): boolean {
    return this.link !== YouyanLink.NONE;
  }

  /** 当前连线方式（YouyanLink） */
  linkKind(): number {
    return this.link;
  }

  hasAccessory(): boolean {
    return this.enumerate() !== null;
  }

  /**
   * 打开设备：AOA 配件 → requestAccessoryRight → openAccessory → fd 读循环；
   * USB Host → requestRight → connectDevice → claimInterface → bulk 读循环。
   * 失败时给 outError 写一条可展示的原因。
   */
  async open(outError: string[] = []): Promise<boolean> {
    if (this.isOpen()) {
      return true;
    }
    const info: YouyanAccessoryInfo | null = this.enumerate();
    if (info === null) {
      outError.push('没有检测到 USB 幽眼，请插好数据线后重试');
      return false;
    }
    if (info.link === YouyanLink.ACCESSORY) {
      return await this.openAccessory(outError);
    }
    return await this.openHost(info, outError);
  }

  private async openAccessory(outError: string[]): Promise<boolean> {
    let list: Array<Readonly<usbManager.USBAccessory>>;
    try {
      list = usbManager.getAccessoryList();
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(YouyanUsb.TAG, `getAccessoryList 失败（${err.code} ${err.message}）`, err);
      outError.push('读取 USB 配件失败');
      return false;
    }
    if (list.length === 0) {
      outError.push('没有检测到 USB 幽眼，请插好数据线后重试');
      return false;
    }
    const accessory: Readonly<usbManager.USBAccessory> = list[0];
    try {
      if (!usbManager.hasAccessoryRight(accessory)) {
        const granted: boolean = await usbManager.requestAccessoryRight(accessory);
        if (!granted) {
          outError.push('未授予 USB 配件访问权限（请允许后重试）');
          return false;
        }
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(YouyanUsb.TAG, `requestAccessoryRight 失败（${err.code} ${err.message}）`, err);
      outError.push(`USB 授权失败（${err.code}）`);
      return false;
    }
    try {
      this.accHandle = usbManager.openAccessory(accessory);
      this.accessory = accessory;
      this.link = YouyanLink.ACCESSORY;
      this.reader.reset();
      this.stopRequested = false;
      this.generation += 1;
      this.startAccessoryReadLoop(this.accHandle.accessoryFd, this.generation);
      AppLog.info(YouyanUsb.TAG, `USB 幽眼（D4/AOA）已打开（fd=${this.accHandle.accessoryFd}）`);
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(YouyanUsb.TAG, `openAccessory 失败（${err.code} ${err.message}）`, err);
      this.accHandle = null;
      this.accessory = null;
      this.link = YouyanLink.NONE;
      outError.push(`打开 USB 幽眼失败（${err.code}）`);
      return false;
    }
  }

  private async openHost(info: YouyanAccessoryInfo, outError: string[]): Promise<boolean> {
    let device: usbManager.USBDevice | null = null;
    let iface: usbManager.USBInterface | null = null;
    try {
      const list: Array<Readonly<usbManager.USBDevice>> = usbManager.getDevices();
      for (let i = 0; i < list.length; i++) {
        const d: Readonly<usbManager.USBDevice> = list[i];
        if (d.name === info.usbDeviceName) {
          const it: usbManager.USBInterface | null = YouyanUsb.findYouyanInterface(d);
          if (it !== null) {
            device = d as usbManager.USBDevice;
            iface = it;
            break;
          }
        }
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(YouyanUsb.TAG, `getDevices 失败（${err.code} ${err.message}）`, err);
    }
    if (device === null || iface === null) {
      outError.push('没有找到 USB 幽眼设备接口（请拔插数据线后重试）');
      return false;
    }
    try {
      const granted: boolean = await usbManager.requestRight(device.name);
      if (!granted) {
        outError.push('未授予 USB 设备访问权限（请允许后重试）');
        return false;
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(YouyanUsb.TAG, `requestRight 失败（${err.code} ${err.message}）`, err);
      outError.push(`USB 授权失败（${err.code}）`);
      return false;
    }
    try {
      const pipe: usbManager.USBDevicePipe = usbManager.connectDevice(device);
      const ret: number = usbManager.claimInterface(pipe, iface, true);
      if (ret !== 0) {
        AppLog.warn(YouyanUsb.TAG, `claimInterface 返回 ${ret}`);
        try {
          usbManager.closePipe(pipe);
        } catch (e2) {
          AppLog.warn(YouyanUsb.TAG, '关闭 pipe 失败', e2);
        }
        outError.push('占用 USB 设备接口失败（请重插后再试）');
        return false;
      }
      let epIn: usbManager.USBEndpoint | null = null;
      let epOut: usbManager.USBEndpoint | null = null;
      for (let i = 0; i < iface.endpoints.length; i++) {
        const ep: usbManager.USBEndpoint = iface.endpoints[i];
        if (ep.direction === usbManager.USBRequestDirection.USB_REQUEST_DIR_FROM_DEVICE) {
          epIn = ep;
        } else {
          epOut = ep;
        }
      }
      if (epIn === null || epOut === null) {
        try {
          usbManager.releaseInterface(pipe, iface);
          usbManager.closePipe(pipe);
        } catch (e3) {
          AppLog.warn(YouyanUsb.TAG, '释放接口失败', e3);
        }
        outError.push('USB 幽眼接口缺少读写端点');
        return false;
      }
      this.hostDevice = device;
      this.hostIface = iface;
      this.hostPipe = pipe;
      this.hostEpIn = epIn;
      this.hostEpOut = epOut;
      this.link = YouyanLink.HOST;
      this.reader.reset();
      this.stopRequested = false;
      this.generation += 1;
      this.startHostReadLoop(this.generation);
      AppLog.info(YouyanUsb.TAG,
        `USB 幽眼（${info.model}/Host）已打开（VID ${device.vendorId} PID ${device.productId}）`);
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(YouyanUsb.TAG, `打开 USB Host 设备失败（${err.code} ${err.message}）`, err);
      this.clearHost();
      outError.push(`打开 USB 幽眼失败（${err.code}）`);
      return false;
    }
  }

  private clearHost(): void {
    this.hostDevice = null;
    this.hostIface = null;
    this.hostEpIn = null;
    this.hostEpOut = null;
    this.hostPipe = null;
    this.link = YouyanLink.NONE;
  }

  /** 关闭：停读循环 → AOA: closeAccessory / Host: releaseInterface + closePipe */
  close(): void {
    this.stopRequested = true;
    this.generation += 1;
    const h: usbManager.USBAccessoryHandle | null = this.accHandle;
    this.accHandle = null;
    this.accessory = null;
    const pipe: usbManager.USBDevicePipe | null = this.hostPipe;
    const iface: usbManager.USBInterface | null = this.hostIface;
    this.clearHost();
    this.reader.reset();
    if (h !== null) {
      try {
        usbManager.closeAccessory(h);
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        AppLog.warn(YouyanUsb.TAG, `closeAccessory 失败（${err.code} ${err.message}）`, err);
      }
    }
    if (pipe !== null) {
      try {
        if (iface !== null) {
          usbManager.releaseInterface(pipe, iface);
        }
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        AppLog.warn(YouyanUsb.TAG, `releaseInterface 失败（${err.code} ${err.message}）`, err);
      }
      try {
        usbManager.closePipe(pipe);
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        AppLog.warn(YouyanUsb.TAG, `closePipe 失败（${err.code} ${err.message}）`, err);
      }
    }
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout((): void => {
        resolve();
      }, ms);
    });
  }

  /** 收包交给切帧器 → 回调（两条链路共用） */
  private onChunk(chunk: Uint8Array): void {
    const frames: Array<YouyanFrame> = this.reader.feed(chunk);
    for (let i = 0; i < frames.length; i++) {
      this.hooks.onFrame(frames[i]);
    }
  }

  private startAccessoryReadLoop(fd: number, gen: number): void {
    // #94：不再用共享 reading 哨兵早退。旧循环可能在 await fileIo.read() 里阻塞；
    // 此时 close()+open() 已把 generation 递增，新循环必须无条件启动（由 gen === generation 自退出）。
    this.accessoryReadLoop(fd, gen).then((): void => {
    }, (e: Error): void => {
      AppLog.warn(YouyanUsb.TAG, 'USB 读循环异常退出', e);
    });
  }

  private async accessoryReadLoop(fd: number, gen: number): Promise<void> {
    const buffer: ArrayBuffer = new ArrayBuffer(YouyanUsb.READ_CHUNK_BYTES);
    let consecutiveErrors: number = 0;
    while (!this.stopRequested && gen === this.generation) {
      let length: number = 0;
      try {
        length = await fileIo.read(fd, buffer, { length: YouyanUsb.READ_CHUNK_BYTES });
      } catch (e) {
        if (this.stopRequested || gen !== this.generation) {
          return;
        }
        const err: BusinessError = e as BusinessError;
        if (err.code === YouyanUsbCode.FS_INTERRUPTED || err.code === YouyanUsbCode.FS_TRY_AGAIN ||
          err.code === YouyanUsbCode.FS_WOULD_BLOCK) {
          consecutiveErrors += 1;
          if (consecutiveErrors >= YouyanUsb.MAX_CONSECUTIVE_ERRORS) {
            AppLog.warn(YouyanUsb.TAG, `连续读异常 ${err.code}，停止读循环`, err);
            this.stopRequested = true;
            this.hooks.onLost(err.code);
            return;
          }
          await this.sleep(YouyanUsb.ERROR_BACKOFF_MS);
          continue;
        }
        AppLog.warn(YouyanUsb.TAG, `USB 配件读失败（${err.code} ${err.message}）`, err);
        this.stopRequested = true;
        this.hooks.onLost(err.code);
        return;
      }
      consecutiveErrors = 0;
      if (this.stopRequested || gen !== this.generation) {
        return;
      }
      if (length > 0) {
        AppLog.debug(YouyanUsb.TAG, `AOA 收到 ${length} 字节`);
        this.onChunk(new Uint8Array(buffer, 0, length));
      } else {
        await this.sleep(YouyanUsb.EMPTY_READ_BACKOFF_MS);
      }
    }
  }

  private startHostReadLoop(gen: number): void {
    // #94：同 startAccessoryReadLoop——去掉共享 reading 早退锁，靠 generation 边界退出旧循环。
    this.hostReadLoop(gen).then((): void => {
    }, (e: Error): void => {
      AppLog.warn(YouyanUsb.TAG, 'USB Host 读循环异常退出', e);
    });
  }

  /**
   * #109：只有「真实错误」（access denied / no such device / pipe invalid）才累计到
   * MAX_CONSECUTIVE_ERRORS 并 onLost。超时（bulkTransfer reject 或返回 -1）只代表本轮没数据：
   * 基准 Android `z1/afx.java:39-47` 的 10ms 超时只让本轮 read 返回，外层 `afu.java:97-100`
   * 的 `while(e) b()` 会无限重新进入读循环 —— 超时 ≠ 掉线，静止 ≥1.5s 不能判连接丢失。
   * 成功读到数据（或正常返回 0 空闲）会重置计数。
   */
  static isHostFatalReadError(code: number): boolean {
    return code === YouyanUsbCode.HOST_ACCESS_DENIED || code === YouyanUsbCode.HOST_NO_DEVICE ||
      code === YouyanUsbCode.HOST_PIPE_INVALID;
  }

  private async hostReadLoop(gen: number): Promise<void> {
    let consecutiveErrors: number = 0;
    let transientStreak: number = 0;
    let lastTransientLogAt: number = 0;
    while (!this.stopRequested && gen === this.generation) {
      const pipe: usbManager.USBDevicePipe | null = this.hostPipe;
      const ep: usbManager.USBEndpoint | null = this.hostEpIn;
      if (pipe === null || ep === null) {
        return;
      }
      const buf: Uint8Array = new Uint8Array(YouyanUsb.READ_CHUNK_BYTES);
      let n: number = 0;
      try {
        n = await usbManager.bulkTransfer(pipe, ep, buf, YouyanUsb.HOST_READ_TIMEOUT_MS);
      } catch (e) {
        if (this.stopRequested || gen !== this.generation) {
          return;
        }
        const err: BusinessError = e as BusinessError;
        if (!YouyanUsb.isHostFatalReadError(err.code)) {
          // 超时（SDK 未公开固定错误码）或未知类型：按本轮无数据处理，只退避继续读，不计连续错误
          transientStreak += 1;
          if (transientStreak === 1 || Date.now() - lastTransientLogAt >= YouyanUsb.HOST_TRANSIENT_LOG_MS) {
            lastTransientLogAt = Date.now();
            AppLog.info(YouyanUsb.TAG,
              `USB Host 读超时/无数据（${err.code} ${err.message}），本轮跳过并继续读（已连续 ${transientStreak} 次）`);
          }
          await this.sleep(YouyanUsb.EMPTY_READ_BACKOFF_MS);
          continue;
        }
        consecutiveErrors += 1;
        if (consecutiveErrors >= YouyanUsb.MAX_CONSECUTIVE_ERRORS) {
          AppLog.warn(YouyanUsb.TAG, `USB Host 真实读错误连续 ${consecutiveErrors} 次（${err.code} ${err.message}）`, err);
          this.stopRequested = true;
          this.hooks.onLost(err.code);
          return;
        }
        AppLog.warn(YouyanUsb.TAG, `USB Host 读失败（${err.code} ${err.message}），重试`, err);
        await this.sleep(YouyanUsb.ERROR_BACKOFF_MS);
        continue;
      }
      if (this.stopRequested || gen !== this.generation) {
        return;
      }
      if (n > 0) {
        // 成功读到数据：重置所有计数
        if (transientStreak > 0) {
          AppLog.info(YouyanUsb.TAG, `USB Host 恢复收包（此前连续 ${transientStreak} 次超时/无数据）`);
        }
        transientStreak = 0;
        consecutiveErrors = 0;
        this.onChunk(buf.slice(0, n));
      } else if (n < 0) {
        // -1（SDK 文档：driver abnormal）也可能由超时/无数据引起（issue #109）→ 同样按本轮无数据处理，不断线
        transientStreak += 1;
        if (transientStreak === 1 || Date.now() - lastTransientLogAt >= YouyanUsb.HOST_TRANSIENT_LOG_MS) {
          lastTransientLogAt = Date.now();
          AppLog.info(YouyanUsb.TAG,
            `USB Host bulkTransfer 返回 -1（本轮无数据），继续读（已连续 ${transientStreak} 次）`);
        }
        await this.sleep(YouyanUsb.EMPTY_READ_BACKOFF_MS);
      } else {
        // 0 字节：本轮没数据（正常空闲，不是错误）
        transientStreak = 0;
        consecutiveErrors = 0;
        await this.sleep(YouyanUsb.EMPTY_READ_BACKOFF_MS);
      }
    }
  }

  /** 写整帧（串行）：AOA 用 fileIo.write，Host 用 bulkTransfer(out) */
  async send(frame: Uint8Array): Promise<boolean> {
    const waitStart: number = Date.now();
    while (this.writing && Date.now() - waitStart < YouyanUsb.WRITE_WAIT_MAX_MS) {
      await this.sleep(1);
    }
    if (this.writing) {
      return false;
    }
    this.writing = true;
    try {
      if (this.link === YouyanLink.HOST) {
        return await this.writeHost(frame);
      }
      return await this.writeAccessory(frame);
    } finally {
      this.writing = false;
    }
  }

  private async writeAccessory(frame: Uint8Array): Promise<boolean> {
    const h: usbManager.USBAccessoryHandle | null = this.accHandle;
    if (h === null || this.stopRequested) {
      return false;
    }
    const fd: number = h.accessoryFd;
    // Uint8Array 可能只是更大 buffer 的 view：只取本帧真正占用的字节，并转成 ArrayBuffer
    const bytes: ArrayBuffer = frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength) as ArrayBuffer;
    let written: number = 0;
    while (written < bytes.byteLength) {
      try {
        const n: number = await fileIo.write(fd, bytes.slice(written));
        if (n > 0 && written === 0) {
          AppLog.debug(YouyanUsb.TAG, `AOA 发送 ${bytes.byteLength} 字节`);
        }
        if (n <= 0) {
          AppLog.warn(YouyanUsb.TAG, `USB 写返回 ${n}（已写 ${written}/${bytes.byteLength}）`);
          return false;
        }
        written += n;
      } catch (e) {
        if (this.stopRequested) {
          return false;
        }
        const err: BusinessError = e as BusinessError;
        AppLog.warn(YouyanUsb.TAG, `USB 写失败（${err.code} ${err.message}，已写 ${written}/${bytes.byteLength}）`, err);
        return false;
      }
    }
    return true;
  }

  private async writeHost(frame: Uint8Array): Promise<boolean> {
    const pipe: usbManager.USBDevicePipe | null = this.hostPipe;
    const ep: usbManager.USBEndpoint | null = this.hostEpOut;
    if (pipe === null || ep === null || this.stopRequested) {
      return false;
    }
    try {
      const n: number = await usbManager.bulkTransfer(pipe, ep, frame, YouyanUsb.HOST_WRITE_TIMEOUT_MS);
      if (n !== frame.length) {
        AppLog.warn(YouyanUsb.TAG, `USB Host 写长度不符（${n}/${frame.length}）`);
        return false;
      }
      return true;
    } catch (e) {
      if (this.stopRequested) {
        return false;
      }
      const err: BusinessError = e as BusinessError;
      AppLog.warn(YouyanUsb.TAG, `USB Host 写失败（${err.code} ${err.message}）`, err);
      return false;
    }
  }
}
