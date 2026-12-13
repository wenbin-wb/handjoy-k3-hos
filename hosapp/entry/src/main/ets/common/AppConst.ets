/**
 * 全局常量：路由名、存储键、版本信息。
 */
export class AppConst {
  static readonly APP_VERSION: string = '2.2.2';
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
  static readonly MAPPING: string = 'mapping';
  static readonly EDITOR: string = 'editor';
  static readonly DIAGNOSE: string = 'diagnose';
  static readonly SETTINGS: string = 'settings';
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
  /** 截图背景不透明度（0..100，默认 60：既能看清游戏 UI，也不挡住映射点） */
  static readonly EDITOR_BG_OPACITY: string = 'editor_bg_opacity';
  static readonly XY_BACKUP_A: string = 'xy_backup_A';
  static readonly XY_BACKUP_M: string = 'xy_backup_M';
  static readonly XY_SUPPORT_A: string = 'xy_support_A';
  static readonly XY_SUPPORT_M: string = 'xy_support_M';
  static readonly PREF_FILE: string = 'handjoy_settings';
}
