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

/** 游戏名长度上限（`GAME_NAMES` 的输入校验，#72） */
const GAME_NAME_MAX_LENGTH: number = 32;

/** 游戏编号 → 游戏名 的一条登记（#72：`GAME_NAMES` 改为 JSON 数组存储） */
export class GameNameEntry {
  gameId: number = 0;
  name: string = '';
}

/** `GAME_NAMES` 里 JSON 数组元素的读取形状（缺省/类型不对一律跳过） */
interface GameNameJson {
  gameId?: number | null;
  name?: string | null;
}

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
      AppLog.error('biz', `设置存储初始化失败：${err.code}`, e);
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
      AppLog.warn('biz', '设置写入异常', e);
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
      AppLog.warn('biz', '清空设置异常', e);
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
   * 游戏名输入校验（`GameNameDialog` 与 `setGameName` 共用；#72）。
   * 返回空串 = 合法；否则返回可直接展示给用户的原因。空串表示「清除名称」，合法。
   * 允许 `:` `|` 等任意可见字符（JSON 存储不再需要分隔符转义）。
   */
  static validateGameName(name: string): string {
    if (name === undefined || name === null) {
      return '游戏名不能为空';
    }
    if (name.length > GAME_NAME_MAX_LENGTH) {
      return `游戏名最长 ${GAME_NAME_MAX_LENGTH} 个字符`;
    }
    if (/[\u0000-\u001F\u007F]/.test(name)) {
      return '游戏名不能包含换行或其他控制字符';
    }
    return '';
  }

  /**
   * `GAME_NAMES` 原始串 → 登记表（#72）。
   * 新格式：JSON 数组 `[{"gameId":5,"name":"PUBG:和平精英"}]`（名字里 `:` `|` 都安全）；
   * 兼容旧格式：`id:name|id:name`（按 `|` 分段、按**首个** `:` 切 id/name —— 旧数据若名字含 `:` 也尽量救回）。
   * 损坏/类型不对的条目跳过，永不返回 null。
   */
  static parseGameNames(raw: string): Array<GameNameEntry> {
    const out: Array<GameNameEntry> = [];
    if (raw === undefined || raw === null) {
      return out;
    }
    const text: string = raw.trim();
    if (text.length === 0) {
      return out;
    }
    if (text.charAt(0) === '[') {
      let parsed: Object | null = null;
      try {
        parsed = JSON.parse(text) as Object;
      } catch (e) {
        AppLog.warn('biz', '游戏名 JSON 解析失败，按空表处理');
        return out;
      }
      if (parsed === null || parsed === undefined || !Array.isArray(parsed)) {
        return out;
      }
      const arr: Array<Object> = parsed as Array<Object>;
      for (let i = 0; i < arr.length; i++) {
        const one: Object = arr[i];
        if (one === null || one === undefined || typeof one !== 'object' || Array.isArray(one)) {
          continue;
        }
        const gj: GameNameJson = one as GameNameJson;
        const id: number = typeof gj.gameId === 'number' ? gj.gameId : -1;
        const nm: string = typeof gj.name === 'string' ? gj.name : '';
        if (!Number.isFinite(id) || id < 0 || nm.length === 0) {
          continue;
        }
        out.push(SettingsStore.makeGameNameEntry(id, nm));
      }
      return out;
    }
    // 旧格式 `id:name|id:name`：只接受纯数字 id 前缀
    const parts: Array<string> = text.split('|');
    for (let i = 0; i < parts.length; i++) {
      const part: string = parts[i];
      const sep: number = part.indexOf(':');
      if (sep <= 0) {
        continue;
      }
      const idText: string = part.substring(0, sep);
      if (!/^\d+$/.test(idText)) {
        continue;
      }
      const id: number = Number.parseInt(idText, 10);
      if (!Number.isFinite(id)) {
        continue;
      }
      const nm: string = part.substring(sep + 1);
      if (nm.length === 0) {
        continue;
      }
      out.push(SettingsStore.makeGameNameEntry(id, nm));
    }
    return out;
  }

  /** 登记表 → JSON 文本（过滤掉空名/非法 id；单条也落成数组） */
  static stringifyGameNames(entries: Array<GameNameEntry>): string {
    const arr: Array<GameNameEntry> = [];
    for (let i = 0; i < entries.length; i++) {
      const e: GameNameEntry = entries[i];
      if (e === null || e === undefined) {
        continue;
      }
      if (!Number.isFinite(e.gameId) || e.gameId < 0 || e.name.length === 0) {
        continue;
      }
      arr.push(SettingsStore.makeGameNameEntry(e.gameId, e.name));
    }
    return JSON.stringify(arr);
  }

  /** 纯解析查询：从原始串取某个 gameId 的名字（第一条匹配；没有返回 ''） */
  static getGameNameFromRaw(raw: string, gameId: number): string {
    const entries: Array<GameNameEntry> = SettingsStore.parseGameNames(raw);
    for (let i = 0; i < entries.length; i++) {
      if (entries[i].gameId === gameId) {
        return entries[i].name;
      }
    }
    return '';
  }

  /**
   * 纯更新：在原始串上登记/清除 `gameId` 的名字，返回**新的原始串**（JSON 数组；空表返回 ''）。
   * 无论旧串是旧格式还是 JSON，写出都统一成 JSON（顺带清理旧格式）。
   */
  static updateGameNamesRaw(raw: string, gameId: number, name: string): string {
    const trimmed: string = name === undefined || name === null ? '' : name.trim();
    const entries: Array<GameNameEntry> = SettingsStore.parseGameNames(raw);
    const kept: Array<GameNameEntry> = [];
    for (let i = 0; i < entries.length; i++) {
      if (entries[i].gameId !== gameId) {
        kept.push(entries[i]);
      }
    }
    if (trimmed.length > 0) {
      kept.push(SettingsStore.makeGameNameEntry(gameId, trimmed));
    }
    if (kept.length === 0) {
      return '';
    }
    return SettingsStore.stringifyGameNames(kept);
  }

  private static makeGameNameEntry(gameId: number, name: string): GameNameEntry {
    const e: GameNameEntry = new GameNameEntry();
    e.gameId = gameId;
    e.name = name;
    return e;
  }

  /**
   * gameId → 游戏名（对应安卓「A/M 配置名」：原版用本地游戏库 getGameNameById 反查，
   * 空则显示 game_other「其他」；鸿蒙端无游戏库，改为用户自行登记）。
   * 新存储格式为 JSON 数组（#72），同时兼容旧 `id:name|id:name`；读取统一走 `parseGameNames`。
   */
  static getGameName(gameId: number): string {
    const raw: string = SettingsStore.getStr(StoreKey.GAME_NAMES, '');
    return SettingsStore.getGameNameFromRaw(raw, gameId);
  }

  /**
   * 登记游戏名（空串 = 清除）。先 trim 再校验；非法时记日志、返回 false 且不动原存储。
   * @returns true = 已写入偏好；false = 名称非法/写入异常
   */
  static setGameName(gameId: number, name: string): boolean {
    const trimmed: string = name === undefined || name === null ? '' : name.trim();
    const err: string = SettingsStore.validateGameName(trimmed);
    if (err.length > 0) {
      AppLog.warn('biz', `游戏名非法，已拒绝：${err}`);
      return false;
    }
    const raw: string = SettingsStore.getStr(StoreKey.GAME_NAMES, '');
    SettingsStore.put(StoreKey.GAME_NAMES,
      SettingsStore.updateGameNamesRaw(raw, gameId, trimmed));
    return true;
  }

  /** 保存到外设成功后是否显示使用指南（对应安卓 key_show_save_guide，默认 true） */
  static getShowSaveGuide(): boolean {
    return SettingsStore.getBool(StoreKey.SHOW_SAVE_GUIDE, true);
  }

  static setShowSaveGuide(v: boolean): void {
    SettingsStore.put(StoreKey.SHOW_SAVE_GUIDE, v);
  }

  /** 编辑器对齐背景图（相册 URI；空串表示未设置） */
  /**
   * 编辑器对齐背景：按游戏包名分开存（截图跟游戏走）。
   * game 为空 → 旧单图 key（兼容旧的无游戏配置）；**不跨游戏回退**（没设就是空，不借别的游戏图）。
   */
  static getEditorBgUri(game: string = ''): string {
    const g: string = game === undefined || game === null ? '' : game.trim();
    if (g.length === 0) {
      return SettingsStore.getStr(StoreKey.EDITOR_BG_URI, '');
    }
    return SettingsStore.getStr(StoreKey.EDITOR_BG_URI_BY_GAME_PREFIX + g, '');
  }

  static setEditorBgUri(uri: string, game: string = ''): void {
    const g: string = game === undefined || game === null ? '' : game.trim();
    const key: string = g.length === 0 ? StoreKey.EDITOR_BG_URI : StoreKey.EDITOR_BG_URI_BY_GAME_PREFIX + g;
    SettingsStore.put(key, uri);
  }

  static getLastGameId(): string {
    return SettingsStore.getStr(StoreKey.LAST_GAME_ID, '');
  }

  static setLastGameId(gameId: string): void {
    SettingsStore.put(StoreKey.LAST_GAME_ID, gameId === undefined || gameId === null ? '' : gameId);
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

  static setXyBackup(slot: number, hex: string): void {
    SettingsStore.put(slot === XyConst.SLOT_M ? StoreKey.XY_BACKUP_M : StoreKey.XY_BACKUP_A, hex);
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

  // ---------------- #84 在线游戏目录（catalog） ----------------
  // 键名固定为以下 4 个字符串；`last_applied_preset` 同时供首页「当前生效方案」与 AppStorage 同名键共用。

  /** 自定义配置源 URL（空串 = 只用内置源） */
  static getCatalogUrl(): string {
    return SettingsStore.getStr('catalog_url', '');
  }

  static setCatalogUrl(url: string): void {
    const v: string = url === undefined || url === null ? '' : url.trim();
    SettingsStore.put('catalog_url', v);
  }

  /** 上次同步成功的时间（本地时间文本，如 2026-12-16 18:30；空串 = 从未成功同步） */
  static getCatalogSyncedAt(): string {
    return SettingsStore.getStr('catalog_synced_at', '');
  }

  static setCatalogSyncedAt(at: string): void {
    SettingsStore.put('catalog_synced_at', at === undefined || at === null ? '' : at);
  }

  /** 上次同步到的目录版本（catalog/index.json 的 updatedAt；空串 = 无） */
  static getCatalogSyncedVersion(): string {
    return SettingsStore.getStr('catalog_synced_version', '');
  }

  static setCatalogSyncedVersion(version: string): void {
    SettingsStore.put('catalog_synced_version', version === undefined || version === null ? '' : version);
  }

  /** 上次成功写入外设的预置名（首页「当前生效方案」展示用；空串 = 没有记录） */
  static getLastAppliedPresetName(): string {
    return SettingsStore.getStr('last_applied_preset', '');
  }

  static setLastAppliedPresetName(name: string): void {
    SettingsStore.put('last_applied_preset', name === undefined || name === null ? '' : name);
  }

  /**
   * #94：按设备维度记录「当前生效方案」。
   * key 由 DeviceHub 生成（BLE deviceId / USB type_serial），避免 K3 与 D4 互相串显。
   */
  static getLastAppliedPresetNameFor(key: string): string {
    if (key.length === 0) {
      return '';
    }
    return SettingsStore.getStr('last_applied_preset_for_' + key, '');
  }

  static setLastAppliedPresetNameFor(key: string, name: string): void {
    if (key.length === 0) {
      return;
    }
    SettingsStore.put('last_applied_preset_for_' + key, name === undefined || name === null ? '' : name);
  }

  /**
   * 无回读设备（USB D4）写入成功后自动保存的「当前配置」本地副本名。
   * 同一 deviceType 复用同一个名字（每次写成功覆盖更新，不重复新增）；空串 = 还没有。
   */
  static getDeviceMirrorName(key: string): string {
    return SettingsStore.getStr(StoreKey.DEVICE_MIRROR_NAME_PREFIX + key, '');
  }

  static setDeviceMirrorName(key: string, name: string): void {
    SettingsStore.put(StoreKey.DEVICE_MIRROR_NAME_PREFIX + key,
      name === undefined || name === null ? '' : name);
  }

  /**
   * #157：用户在「我的配置」里重命名本地档后，把所有指向旧文件名的设备镜像指针
   * （legacy `<type>[_serial]` 与按游戏隔离的 `..._g_<game>` 槽位）同步改成新名。
   * 不枚举具体设备 key，而是扫描全部 preferences 中以 DEVICE_MIRROR_NAME_PREFIX 开头的条目。
   * @returns 实际改写的指针个数
   */
  static renameDeviceMirrorPointers(oldName: string, newName: string): number {
    if (oldName.length === 0 || newName.length === 0) {
      return 0;
    }
    return SettingsStore.replaceDeviceMirrorPointers(oldName, newName);
  }

  /**
   * #157：本地档被删除后，清掉所有指向该名字的设备镜像指针，
   * 避免「微调当前键位」继续指向已不存在的文件（`doLoad` 会提示「加载失败」）。
   * @returns 实际清掉的指针个数
   */
  static clearDeviceMirrorPointers(name: string): number {
    if (name.length === 0) {
      return 0;
    }
    return SettingsStore.replaceDeviceMirrorPointers(name, '');
  }

  /** 把所有值等于 oldName 的设备镜像指针改写为 newName（newName 为空串即清除） */
  private static replaceDeviceMirrorPointers(oldName: string, newName: string): number {
    const s: preferences.Preferences | undefined = SettingsStore.store;
    if (s === undefined) {
      return 0;
    }
    let updated: number = 0;
    try {
      const all: Record<string, preferences.ValueType> = s.getAllSync() as Record<string, preferences.ValueType>;
      const keys: Array<string> = Object.keys(all);
      for (let i = 0; i < keys.length; i++) {
        const key: string = keys[i];
        if (key.indexOf(StoreKey.DEVICE_MIRROR_NAME_PREFIX) !== 0) {
          continue;
        }
        if (all[key] === oldName) {
          SettingsStore.put(key, newName);
          updated++;
        }
      }
    } catch (e) {
      AppLog.warn('biz', '同步设备本地副本指针失败', e);
    }
    return updated;
  }
}
