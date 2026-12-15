/**
 * 后台长时任务：BLE 连接期间保持应用存活（类型 bluetoothInteraction）。
 * 需要权限 ohos.permission.KEEP_BACKGROUND_RUNNING；失败不阻塞主流程（部分设备/场景不支持）。
 */
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { wantAgent, WantAgent, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from '../common/AppLog';
import { AppConst } from '../common/AppConst';

export class KeepAlive {
  private static context: common.UIAbilityContext | undefined = undefined;
  private static running: boolean = false;
  private static enabled: boolean = true;

  /** 由 EntryAbility 注入上下文 */
  static init(ctx: common.UIAbilityContext): void {
    KeepAlive.context = ctx;
  }

  static setEnabled(v: boolean): void {
    KeepAlive.enabled = v;
  }

  static isRunning(): boolean {
    return KeepAlive.running;
  }

  /** 开始长时任务（幂等） */
  static async start(): Promise<void> {
    if (KeepAlive.running || !KeepAlive.enabled) {
      return;
    }
    const ctx: common.UIAbilityContext | undefined = KeepAlive.context;
    if (ctx === undefined) {
      return;
    }
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: AppConst.BUNDLE,
            abilityName: 'EntryAbility'
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(ctx, ['bluetoothInteraction'], agent);
      KeepAlive.running = true;
      AppLog.info('biz', '已申请蓝牙长时任务，后台连接保活生效');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('biz', `长时任务申请失败（不影响使用）：${err.code}`);
    }
  }

  /** 结束长时任务（幂等） */
  static async stop(): Promise<void> {
    if (!KeepAlive.running) {
      return;
    }
    const ctx: common.UIAbilityContext | undefined = KeepAlive.context;
    if (ctx === undefined) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(ctx);
      KeepAlive.running = false;
      AppLog.info('biz', '已结束蓝牙长时任务');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('biz', `结束长时任务失败：${err.code}`);
    }
  }
}
