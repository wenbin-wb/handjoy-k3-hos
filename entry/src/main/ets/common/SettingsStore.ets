/**
 * 本地设置持久化（@ohos.data.preferences）。
 * 只保存本机设置与上次连接的设备地址，不做任何上传。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { StoreKey } from './AppConst';
import { HjConnectType } from './HjConst';
import { AppLog } from './AppLog';
import { XyConst } from './XyUuids';

export class SettingsStore {
  private static store: preferences.Preferences | undefined = undefined;

  static init(ctx: common.Context): void {
    if (SettingsStore.store !== undefined) {
      return;
    }
    try {
      const options: preferences.Options = { name: StoreKey.PREF_FILE };
      SettingsStore.store = preferences.getPreferencesSync(ctx, options);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.error('biz', `设置存储初始化失败：${err.code}`);
    }
  }

  private static getBool(key: string, def: boolean): boolean {
    const s: preferences.Preferences | undefined = SettingsStore.store;
    if (s === undefined) {
      return def;
    }
    try {
      const v: preferences.ValueType = s.getSync(key, def);
      return typeof v === 'boolean' ? v : def;
    } catch (e) {
      return def;
    }
  }

  private static getStr(key: string, def: string): string {
    const s: preferences.Preferences | undefined = SettingsStore.store;
    if (s === undefined) {
      return def;
    }
    try {
      const v: preferences.ValueType = s.getSync(key, def);
      return typeof v === 'string' ? v : def;
    } catch (e) {
      return def;
    }
  }

  private static getNum(key: string, def: number): number {
    const s: preferences.Preferences | undefined = SettingsStore.store;
    if (s === undefined) {
      return def;
    }
    try {
      const v: preferences.ValueType = s.getSync(key, def);
      return typeof v === 'number' ? v : def;
    } catch (e) {
      return def;
    }
  }

  private static put(key: string, value: preferences.ValueType): void {
    const s: preferences.Preferences | undefined = SettingsStore.store;
    if (s === undefined) {
      return;
    }
    try {
      s.putSync(key, value);
      s.flush().catch((e: BusinessError) => {
        AppLog.warn('biz', `设置写入失败：${e.code}`);
      });
    } catch (e) {
      AppLog.warn('biz', '设置写入异常');
    }
  }

  /** 清空全部本地偏好（#28 重置本地设置：隐私/游戏名/备份/上次设备/外观等一次性清干净） */
  static clearAll(): void {
    const s: preferences.Preferences | undefined = SettingsStore.store;
    if (s === undefined) {
      return;
    }
    try {
      s.clearSync();
      s.flush().catch((e: BusinessError) => {
        AppLog.warn('biz', `清空设置失败：${e.code}`);
      });
    } catch (e) {
      AppLog.warn('biz', '清空设置异常');
    }
  }

  // ---------------- 业务键 ----------------

  static getPrivacyAgreed(): boolean {
    return SettingsStore.getBool(StoreKey.PRIVACY_AGREED, false);
  }

  static setPrivacyAgreed(v: boolean): void {
    SettingsStore.put(StoreKey.PRIVACY_AGREED, v);
  }

  static getAutoReconnect(): boolean {
    return SettingsStore.getBool(StoreKey.AUTO_RECONNECT, true);
  }

  static setAutoReconnect(v: boolean): void {
    SettingsStore.put(StoreKey.AUTO_RECONNECT, v);
  }

  static getKeepAlive(): boolean {
    return SettingsStore.getBool(StoreKey.KEEP_ALIVE, true);
  }

  static setKeepAlive(v: boolean): void {
    SettingsStore.put(StoreKey.KEEP_ALIVE, v);
  }

  /** 0 跟随系统 / 1 浅色 / 2 深色 */
  static getColorMode(): number {
    return SettingsStore.getNum(StoreKey.COLOR_MODE, 0);
  }

  /** 开发者模式：默认关闭 */
  static getDeveloperMode(): boolean {
    return SettingsStore.getBool(StoreKey.DEVELOPER_MODE, false);
  }

  static setDeveloperMode(v: boolean): void {
    SettingsStore.put(StoreKey.DEVELOPER_MODE, v);
  }

  /** 手动指定的设备型号 type（-1 = 自动识别） */
  static getDeviceTypeOverride(): number {
    return SettingsStore.getNum(StoreKey.DEVICE_TYPE_OVERRIDE, -1);
  }

  static setDeviceTypeOverride(v: number): void {
    SettingsStore.put(StoreKey.DEVICE_TYPE_OVERRIDE, v);
  }

  /** 手动型号的展示名（与 type 一起存：KING1 与 K3 同为 type 6，只凭 type 无法还原选择） */
  static getDeviceTypeOverrideName(): string {
    return SettingsStore.getStr(StoreKey.DEVICE_TYPE_OVERRIDE_NAME, '');
  }

  static setDeviceTypeOverrideName(name: string): void {
    SettingsStore.put(StoreKey.DEVICE_TYPE_OVERRIDE_NAME, name);
  }

  /**
   * gameId → 游戏名（对应安卓「A/M 配置名」：原版用本地游戏库 getGameNameById 反查，
   * 空则显示 game_other「其他」；鸿蒙端无游戏库，改为用户自行登记）。
   * 存储格式 `id:name|id:name`，读取时解析。
   */
  static getGameName(gameId: number): string {
    const raw: string = SettingsStore.getStr(StoreKey.GAME_NAMES, '');
    if (raw.length === 0) {
      return '';
    }
    const parts: Array<string> = raw.split('|');
    for (let i = 0; i < parts.length; i++) {
      const kv: Array<string> = parts[i].split(':');
      if (kv.length === 2 && parseInt(kv[0], 10) === gameId) {
        return kv[1];
      }
    }
    return '';
  }

  static setGameName(gameId: number, name: string): void {
    const raw: string = SettingsStore.getStr(StoreKey.GAME_NAMES, '');
    const kept: Array<string> = [];
    if (raw.length > 0) {
      const parts: Array<string> = raw.split('|');
      for (let i = 0; i < parts.length; i++) {
        const kv: Array<string> = parts[i].split(':');
        if (kv.length === 2 && parseInt(kv[0], 10) !== gameId) {
          kept.push(parts[i]);
        }
      }
    }
    if (name.length > 0) {
      kept.push(gameId + ':' + name);
    }
    SettingsStore.put(StoreKey.GAME_NAMES, kept.join('|'));
  }

  /** 保存到外设成功后是否显示使用指南（对应安卓 key_show_save_guide，默认 true） */
  static getShowSaveGuide(): boolean {
    return SettingsStore.getBool(StoreKey.SHOW_SAVE_GUIDE, true);
  }

  static setShowSaveGuide(v: boolean): void {
    SettingsStore.put(StoreKey.SHOW_SAVE_GUIDE, v);
  }

  /** 编辑器对齐背景图（相册 URI；空串表示未设置） */
  static getEditorBgUri(): string {
    return SettingsStore.getStr(StoreKey.EDITOR_BG_URI, '');
  }

  static setEditorBgUri(uri: string): void {
    SettingsStore.put(StoreKey.EDITOR_BG_URI, uri);
  }

  static setColorMode(v: number): void {
    SettingsStore.put(StoreKey.COLOR_MODE, v);
  }


  /** 布局档位覆盖：-1 跟随窗口（开发者选项） */
  static getLayoutOverride(): number {
    return SettingsStore.getNum(StoreKey.LAYOUT_OVERRIDE, -1);
  }

  static setLayoutOverride(v: number): void {
    SettingsStore.put(StoreKey.LAYOUT_OVERRIDE, v);
  }

  /** 逍遥模式映射备份（十六进制字符串，空串表示无备份） */
  static getXyBackup(slot: number): string {
    return SettingsStore.getStr(slot === XyConst.SLOT_M ? StoreKey.XY_BACKUP_M : StoreKey.XY_BACKUP_A, '');
  }

  static setXyBackup(slot: number, hex: string): void {
    SettingsStore.put(slot === XyConst.SLOT_M ? StoreKey.XY_BACKUP_M : StoreKey.XY_BACKUP_A, hex);
  }

  /** 写尾包 support（4 字节，来自 0x2011）备份 */
  static getXySupport(slot: number): string {
    return SettingsStore.getStr(slot === XyConst.SLOT_M ? StoreKey.XY_SUPPORT_M : StoreKey.XY_SUPPORT_A, '');
  }

  static setXySupport(slot: number, hex: string): void {
    SettingsStore.put(slot === XyConst.SLOT_M ? StoreKey.XY_SUPPORT_M : StoreKey.XY_SUPPORT_A, hex);
  }

  /**
   * 设备连接方式（HjConnectType.HID=0 / CONFIG=1）。
   * 默认 CONFIG(1)：对应安卓 HjAppDataBean.b 的初始值 1（app/b.java:7）。
   * 连接初始化与切换连接方式时使用（ade.java:111、adi.java:114-119、adh.java:38；f.java:134-145）。
   */
  static getConnectType(): number {
    const v: number = SettingsStore.getNum(StoreKey.CONNECT_TYPE, HjConnectType.CONFIG);
    // 只接受 0/1，异常存档回退到安卓默认值 CONFIG
    return v === HjConnectType.HID ? HjConnectType.HID : HjConnectType.CONFIG;
  }

  static setConnectType(v: number): void {
    SettingsStore.put(StoreKey.CONNECT_TYPE, v);
  }

  static getLastDeviceId(): string {
    return SettingsStore.getStr(StoreKey.LAST_DEVICE_ID, '');
  }

  static getLastDeviceName(): string {
    return SettingsStore.getStr(StoreKey.LAST_DEVICE_NAME, '');
  }

  static saveLastDevice(id: string, name: string): void {
    SettingsStore.put(StoreKey.LAST_DEVICE_ID, id);
    SettingsStore.put(StoreKey.LAST_DEVICE_NAME, name);
  }
}
