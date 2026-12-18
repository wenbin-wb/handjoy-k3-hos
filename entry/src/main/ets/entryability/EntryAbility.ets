import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppConst, StoreKey } from '../common/AppConst';
import { AppLog } from '../common/AppLog';
import { HjSession } from '../ble/HjSession';
import { DeviceHub } from '../common/DeviceHub';
import { KeepAlive } from '../service/KeepAlive';
import { SettingsStore } from '../common/SettingsStore';
import { EditStore } from '../common/EditStore';
import { BreakpointUtil } from '../common/BreakpointUtil';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppLog.info('ui', `应用启动 v${AppConst.APP_VERSION}`);
    // 顺序要求：SettingsStore 必须先初始化——HjSession.init() 会读 developerMode
    // （HjSession.ets 里 `state.developerMode = SettingsStore.getDeveloperMode()`），
    // store 未就绪时 getBool 返回默认 false，会让每次启动的专业模式恒为 false，
    // 与设置页读到的落盘值相反（复核发现的既有缺陷）。
    SettingsStore.init(this.context);
    // 引导标记必须在页面（尤其 EditorPage 的 @StorageLink）构造前从持久层灌入 AppStorage；
    // 否则 @StorageLink 先写入默认 false，随后 persistProp 会用内存值覆盖持久值，导致“不再提示”跨重启失效。
    try {
      // #160：HOME_GUIDE_DISMISSED 保留绑定只作迁移源（不再被 Index/SettingsPage 的显示逻辑直接读）；
      // BLE/USB 分别用各自的 key，迁移标记保证旧值只单向灌入一次，之后两边各自独立。
      PersistentStorage.persistProp<boolean>(StoreKey.HOME_GUIDE_DISMISSED, false);
      PersistentStorage.persistProp<boolean>(StoreKey.HOME_GUIDE_DISMISSED_BLE, false);
      PersistentStorage.persistProp<boolean>(StoreKey.HOME_GUIDE_DISMISSED_USB, false);
      PersistentStorage.persistProp<boolean>(StoreKey.HOME_GUIDE_MIGRATED_V2, false);
      PersistentStorage.persistProp<boolean>(StoreKey.EDITOR_GUIDE_DISMISSED, false);
      const migrated: boolean | undefined = AppStorage.get<boolean>(StoreKey.HOME_GUIDE_MIGRATED_V2);
      if (migrated !== true) {
        const legacy: boolean | undefined = AppStorage.get<boolean>(StoreKey.HOME_GUIDE_DISMISSED);
        if (legacy === true) {
          AppStorage.setOrCreate<boolean>(StoreKey.HOME_GUIDE_DISMISSED_BLE, true);
          AppStorage.setOrCreate<boolean>(StoreKey.HOME_GUIDE_DISMISSED_USB, true);
        }
        AppStorage.setOrCreate<boolean>(StoreKey.HOME_GUIDE_MIGRATED_V2, true);
      }
    } catch (e) {
      AppLog.warn('ui', '初始化引导状态持久化失败', e);
    }
    HjSession.get().init();
    // 统一设备门面：两条会话（BLE / USB）只在 hub 里接一次回调，页面只订阅 hub。
    DeviceHub.get().init();
    KeepAlive.init(this.context);
    // #28：冷启动读取保活偏好，否则关掉保活在重启后失效（原仅设置页调用 setEnabled）
    KeepAlive.setEnabled(SettingsStore.getKeepAlive());
    EditStore.init(this.context.filesDir);
    // 颜色模式跟随系统（用户可在设置页强制浅色/深色）
    const mode: number = SettingsStore.getColorMode();
    try {
      if (mode === 0) {
        this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
      } else if (mode === 1) {
        this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      } else {
        this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      }
    } catch (err) {
      AppLog.warn('ui', '设置颜色模式失败', err);
    }
    HjSession.get().autoReconnect = SettingsStore.getAutoReconnect();
    // 开发者选项：布局档位覆盖（-1 表示跟随窗口）
    BreakpointUtil.setOverride(SettingsStore.getLayoutOverride());
  }

  onDestroy(): void {
    AppLog.info('ui', 'Ability onDestroy');
    KeepAlive.stop();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err.code) {
        AppLog.error('ui', `加载首页失败：${err.code}`);
        return;
      }
      AppLog.info('ui', '首页加载完成');
    });
  }

  onWindowStageDestroy(): void {
    AppLog.info('ui', '窗口销毁');
  }

  onForeground(): void {
    // 应用回前台：恢复 RSSI 轮询；若当前仍在编辑/测试页（configModeRequired=true）则恢复 CONFIG(1)
    // （Issue #14；Android 由页面 onStart 重新写 1，DragViewActivity.java:167-169）
    DeviceHub.get().onAppForeground().catch((e: BusinessError) => {
      AppLog.warn('ui', `应用回前台生命周期处理失败：${e.code} ${e.message}`);
    });
  }

  onBackground(): void {
    AppLog.info('ui', '应用进入后台');
    // 应用退后台：已连接则恢复 HID(0)，避免玩家切回游戏时键鼠无响应（Android app/a.java:84-89）
    DeviceHub.get().onAppBackground().catch((e: BusinessError) => {
      AppLog.warn('ui', `应用退后台生命周期处理失败：${e.code} ${e.message}`);
    });
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    AppLog.info('ui', '系统配置变化（语言/深浅色等）');
  }
}
