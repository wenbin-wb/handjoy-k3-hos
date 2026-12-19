/**
 * 全局常量：路由名、存储键、版本信息。
 */
export class AppConst {
  static readonly APP_VERSION: string = '2.2.2';
  /** 统一 toast 默认时长（#32：1500/1600/2000 → 2000；长文案用 TOAST_LONG_MS） */
  static readonly TOAST_DEFAULT_MS: number = 2000;
  static readonly TOAST_LONG_MS: number = 2600;
  static readonly APP_NAME: string = 'HandJoy 键鼠助手';
  static readonly BUNDLE: string = 'com.zhiwan.handjoykit';

  /** 日志域（hilog） */
  static readonly LOG_DOMAIN: number = 0x3201;
  static readonly LOG_TAG: string = 'HandJoyKit';
}

/** 路由名（Navigation 的 NavPathStack 使用） */
export class RouteName {
  static readonly HOME: string = 'home';
  static readonly DEVICE: string = 'device';
  static readonly INPUT: string = 'input';
  static readonly PRESET: string = 'preset';
  static readonly EDITOR: string = 'editor';
  static readonly DIAGNOSE: string = 'diagnose';
  static readonly SETTINGS: string = 'settings';
  static readonly ABOUT: string = 'about';
  /** #86：使用必看 / 快捷键速查（首页与设置页共用） */
  static readonly HELP: string = 'help';
  /** 第八轮：USB 幽眼（D4 / K5 / K6 / New K5） */
  static readonly YOUYAN: string = 'youyan';
}

/** 持久化键（@ohos.data.preferences） */
export class StoreKey {
  static readonly PRIVACY_AGREED: string = 'privacy_agreed_v1';
  static readonly LAST_DEVICE_ID: string = 'last_device_id';
  static readonly LAST_DEVICE_NAME: string = 'last_device_name';
  static readonly AUTO_RECONNECT: string = 'auto_reconnect';
  static readonly KEEP_ALIVE: string = 'keep_alive';
  static readonly COLOR_MODE: string = 'color_mode';
  static readonly LAYOUT_OVERRIDE: string = 'layout_override';
  /** 开发者模式：开启后界面显示协议编号、原始数据等专业内容（默认关闭，面向普通玩家） */
  static readonly DEVELOPER_MODE: string = 'developer_mode';
  /** 编辑器对齐用的游戏截图（相册 URI，仅本机保存） */
  static readonly EDITOR_BG_URI: string = 'editor_bg_uri';
  /** 按游戏分开的对齐截图 URI key 前缀（key = 前缀 + 游戏包名；空游戏沿用旧的 EDITOR_BG_URI） */
  static readonly EDITOR_BG_URI_BY_GAME_PREFIX: string = 'editor_bg_uri_by_game_';
  /** 最近进入的方案游戏 id（首页一级游戏卡片显示「上次使用」） */
  static readonly LAST_GAME_ID: string = 'last_game_id';
  /**
   * 手动指定的设备型号 type（-1 = 自动识别）。
   * 本应用扩展：设备广播名识别不出型号时手动纠正能力判定。
   * 注意：安卓原版 DeviceSelectActivity 是「设置教程设备选择」，不覆盖设备能力，两者语义不同。
   */
  static readonly DEVICE_TYPE_OVERRIDE: string = 'device_type_override';
  /** 手动型号的展示名（KING1 与 K3 同为 type 6，只存 type 无法还原用户选的是哪个） */
  static readonly DEVICE_TYPE_OVERRIDE_NAME: string = 'device_type_override_name';
  /**
   * gameId → 游戏名 的本地映射（形如 `0:通用|5:和平精英`）。
   * 对应安卓「A/M 配置名」：设备里只存 gameId（包头第 5 字节），原版用本地游戏库反查名字，
   * 查不到显示 game_other「其他」。鸿蒙端无游戏大厅/游戏库，改由用户自己登记名字。
   */
  static readonly GAME_NAMES: string = 'game_names';
  /** 保存到外设成功后是否还显示使用指南（对应安卓 key_show_save_guide，勾「不再提醒」后置 false） */
  static readonly SHOW_SAVE_GUIDE: string = 'key_show_save_guide';
  /** 首次连接 3 步引导「不再提示」（EntryAbility 启动时先绑定 PersistentStorage，避免被 @StorageLink 默认值覆盖） */
  static readonly HOME_GUIDE_DISMISSED: string = 'homeGuideDismissed';
  /**
   * #160：旧版只有一个 HOME_GUIDE_DISMISSED，BLE/USB 文案完全不同（#146 分叉）却共用「不再提示」，
   * 先点掉 BLE 引导会连带永久隐藏 USB 引导（反之亦然）。拆成两个独立 key；
   * HOME_GUIDE_DISMISSED 继续绑定持久化只作旧值迁移源，不再直接驱动显示逻辑。
   */
  static readonly HOME_GUIDE_DISMISSED_BLE: string = 'homeGuideDismissed_ble';
  static readonly HOME_GUIDE_DISMISSED_USB: string = 'homeGuideDismissed_usb';
  /** #160：旧 key → 两个新 key 的一次性迁移完成标记；避免往后每次启动都用旧值覆盖用户之后分别做出的新选择 */
  static readonly HOME_GUIDE_MIGRATED_V2: string = 'homeGuideMigratedV2';
  /** 编辑器首次对齐引导「不再提示」（同上，必须在任何页面构造前持久化） */
  static readonly EDITOR_GUIDE_DISMISSED: string = 'editorGuideDismissed';
  /**
   * 设备连接方式（0=HID 普通键鼠 / 1=CONFIG 配置模式）。
   * 对应安卓内存态 HjAppDataBean.b（默认 1，app/b.java:7），
   * 连接初始化时作为 V1 cmd221 与 V2 0xFFF6 的写入值（z1/ade.java:111、z1/adi.java:114-119、z1/adh.java:38）。
   */
  static readonly CONNECT_TYPE: string = 'connect_type';
  static readonly XY_BACKUP_A: string = 'xy_backup_A';
  static readonly XY_BACKUP_M: string = 'xy_backup_M';
  static readonly XY_SUPPORT_A: string = 'xy_support_A';
  static readonly XY_SUPPORT_M: string = 'xy_support_M';
  static readonly PREF_FILE: string = 'handjoy_settings';
  /** 无回读设备的「当前配置」本地副本名（键后缀为设备 deviceType，如 259） */
  static readonly DEVICE_MIRROR_NAME_PREFIX: string = 'device_mirror_name_';
}

/**
 * 非持久化 AppStorage 键（运行时事件/跨页刷新用，不写 preferences）。
 * #129⑤：设置页选择布局档位后写这两个键；Index 等页面订阅后即时重算 tier
 * （`LAYOUT_OVERRIDE` = 档位值，`LAYOUT_OVERRIDE_SEQ` = 递增序号，供 @StorageProp 触发刷新）。
 */
export class AppStorageKey {
  static readonly LAYOUT_OVERRIDE: string = 'layout_override';
  static readonly LAYOUT_OVERRIDE_SEQ: string = 'layout_override_seq';
  /**
   * #171：设置页「重置本地设置」完成后递增的跨页重置信号（非持久化）。
   * Index 用 @StorageProp 监听后重读 privacy_agreed 并重新弹出隐私声明——
   * 普通模式下 developerMode 由 false 仍为 false，不会触发 Hub 状态里的开发者模式变化分支。
   */
  static readonly RESET_SEQ: string = 'reset_seq';
}
