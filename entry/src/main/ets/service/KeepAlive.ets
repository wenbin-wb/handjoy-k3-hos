/**
 * 后台长时任务：BLE 连接期间保持应用存活（类型 bluetoothInteraction）。
 * 需要权限 ohos.permission.KEEP_BACKGROUND_RUNNING；失败不阻塞主流程（部分设备/场景不支持）。
 *
 * #74D 状态机（修复旧实现的三处问题）：
 * - **未连接不申请**：desired = enabled && connected && !suppressed；connected 由 HjSession 的
 *   onConnected/onDisconnected 经 setConnected() 维护。旧实现 start() 只要 enabled 就申请。
 * - **start/stop 串行化**：所有状态变化都进入 opChain 串行收敛；await 期间若 connected/enabled 再变，
 *   循环按最新 desired 继续申请/结束，不会出现「stop 被早退、start 完成后任务残留」。
 * - **stop 失败不永久卡死**：失败时保持 running=true（未知实际状态）并按 1s 间隔重试（最多 3 次）；
 *   任何后续 start()/stop()/状态变化都会再次触发收敛。
 */
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { wantAgent, WantAgent, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from '../common/AppLog';
import { AppConst } from '../common/AppConst';

export class KeepAlive {
  private static context: common.UIAbilityContext | undefined = undefined;
  /** 长时任务是否处于已申请状态（最后一次成功 start 后为 true；成功 stop 后 false） */
  private static running: boolean = false;
  /** 用户设置「后台保活」开关 */
  private static enabled: boolean = true;
  /** 设备已连接（HjSession onConnected/onDisconnected 维护）：未连接不申请长时任务（#74D） */
  private static connected: boolean = false;
  /** 显式 stop() 后的抑制标记；start()/新连接时清除 */
  private static suppressed: boolean = false;
  /** 期望状态：enabled && connected && !suppressed */
  private static desired: boolean = false;
  /** 串行化 start/stop/状态变化的收敛操作，避免并发进后台任务 API（#74D start/stop 竞态） */
  private static opChain: Promise<void> = Promise.resolve();
  /** stop 失败后的重试定时器与次数（不永久卡死，#74D） */
  private static retryTimer: number = -1;
  private static retryCount: number = 0;
  private static readonly STOP_RETRY_MS: number = 1000;
  private static readonly STOP_RETRY_MAX: number = 3;

  /** 由 EntryAbility 注入上下文 */
  static init(ctx: common.UIAbilityContext): void {
    KeepAlive.context = ctx;
  }

  static setEnabled(v: boolean): void {
    if (KeepAlive.enabled === v) {
      return;
    }
    KeepAlive.enabled = v;
    KeepAlive.refreshDesired();
  }

  /** 由 HjSession 在连接成功/断开（含连接失败清理）时调用（#74D） */
  static setConnected(v: boolean): void {
    if (KeepAlive.connected === v) {
      return;
    }
    KeepAlive.connected = v;
    if (v) {
      // 新连接视为重新需要保活：清掉上一轮显式 stop() 的抑制
      KeepAlive.suppressed = false;
    }
    KeepAlive.refreshDesired();
  }

  /**
   * 开始长时任务（幂等）。仅在「已连接 + 用户启用 + 未被显式 stop」时真正申请；
   * 未连接时 no-op（#74D）。重复调用/失败后重试都会触发一次收敛。
   */
  static async start(): Promise<void> {
    KeepAlive.suppressed = false;
    KeepAlive.refreshDesired();
    KeepAlive.trigger(); // desired 可能未变（上次申请失败后再次 start），也要重试
    await KeepAlive.opChain;
  }

  /**
   * 结束长时任务（幂等）。显式 stop 优先于 connected 状态；
   * stop 失败会重试而不是让之后 start() 永远早退（#74D）。
   */
  static async stop(): Promise<void> {
    KeepAlive.suppressed = true;
    KeepAlive.refreshDesired();
    KeepAlive.trigger();
    await KeepAlive.opChain;
  }

  private static refreshDesired(): void {
    const next: boolean = KeepAlive.enabled && KeepAlive.connected && !KeepAlive.suppressed;
    if (next === KeepAlive.desired) {
      return;
    }
    KeepAlive.desired = next;
    KeepAlive.trigger();
  }

  private static trigger(): void {
    const run: () => Promise<void> = (): Promise<void> => KeepAlive.reconcile();
    KeepAlive.opChain = KeepAlive.opChain.then(run, run);
  }

  /** 收敛循环：按最新 desired 申请/结束；await 期间状态再变（如 start 中调 stop）也继续收敛 */
  private static async reconcile(): Promise<void> {
    while (KeepAlive.desired !== KeepAlive.running) {
      if (KeepAlive.desired) {
        const ok: boolean = await KeepAlive.acquire();
        if (!ok) {
          return; // 申请失败：等下一次状态变化/start 再试，不在循环里空转
        }
      } else {
        const ok: boolean = await KeepAlive.release();
        if (!ok) {
          KeepAlive.scheduleStopRetry();
          return;
        }
      }
    }
    KeepAlive.retryCount = 0;
    KeepAlive.clearRetryTimer();
  }

  /** 申请长时任务；成功返回 true 并置 running=true */
  private static async acquire(): Promise<boolean> {
    const ctx: common.UIAbilityContext | undefined = KeepAlive.context;
    if (ctx === undefined) {
      return false;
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
      KeepAlive.retryCount = 0;
      AppLog.info('biz', '已申请蓝牙长时任务，后台连接保活生效');
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('biz', `长时任务申请失败（不影响使用）：${err.code}`, e);
      return false;
    }
  }

  /** 结束长时任务；失败返回 false（保留 running=true 并按计划重试，不假装已结束） */
  private static async release(): Promise<boolean> {
    const ctx: common.UIAbilityContext | undefined = KeepAlive.context;
    if (ctx === undefined) {
      return false;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(ctx);
      KeepAlive.running = false;
      AppLog.info('biz', '已结束蓝牙长时任务');
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('biz', `结束长时任务失败，将重试：${err.code}`, e);
      return false;
    }
  }

  private static scheduleStopRetry(): void {
    if (KeepAlive.retryTimer !== -1) {
      return;
    }
    if (KeepAlive.retryCount >= KeepAlive.STOP_RETRY_MAX) {
      AppLog.warn('biz', `结束长时任务重试已达上限（${KeepAlive.STOP_RETRY_MAX} 次），等下次状态变化再试`);
      return;
    }
    KeepAlive.retryCount++;
    KeepAlive.retryTimer = setTimeout((): void => {
      KeepAlive.retryTimer = -1;
      KeepAlive.trigger();
    }, KeepAlive.STOP_RETRY_MS);
  }

  private static clearRetryTimer(): void {
    if (KeepAlive.retryTimer !== -1) {
      clearTimeout(KeepAlive.retryTimer);
      KeepAlive.retryTimer = -1;
    }
  }
}
