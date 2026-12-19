/**
 * 权限工具：蓝牙为 user_grant 权限，必须运行时申请（仅 module.json5 声明不会授权）。
 * 参考：SDK @ohos.abilityAccessCtrl.d.ts（requestPermissionsFromUser / requestPermissionOnSetting /
 *      checkAccessTokenSync）
 *      及 PermissionDefinitions.json 中 ACCESS_BLUETOOTH 的 grantMode = user_grant。
 */
import { abilityAccessCtrl, common, Permissions, bundleManager, PermissionRequestResult } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from './AppLog';

/** 授权状态 */
export class PermState {
  static readonly UNKNOWN: number = -1;
  static readonly GRANTED: number = 0;
  static readonly DENIED: number = 1;
  /** #177：已被拒绝且系统不再弹授权框 → 只能引导用户去系统设置开启 */
  static readonly BLOCKED: number = 2;
}

/**
 * #177：一次 requestPermissionsFromUser 的结果分类。
 * SDK：authResults = 0 已授权 / -1 未授权 / 2 无效请求；
 * authResults=-1 时用 dialogShownResults 区分「本次拒绝」与「系统不再弹窗（需去设置）」。
 */
export class PermRequestResult {
  /** authResults[0] === 0 */
  granted: boolean = false;
  /** 本次是否真的弹出了系统授权框（dialogShownResults[0]）；字段缺失时按 true 兜底，不误报「不再弹窗」 */
  dialogShown: boolean = true;
  /** authResults[0] === 2：无效请求（权限未声明 / 权限名非法 / 前置条件不满足） */
  invalid: boolean = false;
}

export class PermissionUtil {
  static readonly BLUETOOTH: Permissions = 'ohos.permission.ACCESS_BLUETOOTH';

  /** 查询是否已授权（失败按未授权处理，但记录日志） */
  static isGranted(ctx: common.UIAbilityContext): boolean {
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const tokenId: number = info.appInfo.accessTokenId;
      const status: abilityAccessCtrl.GrantStatus = atManager.checkAccessTokenSync(tokenId, PermissionUtil.BLUETOOTH);
      return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn('perm', `查询蓝牙权限状态失败：code=${err.code} message=${err.message}`, e);
      return false;
    }
  }

  /** #177：申请蓝牙权限，并解析 authResults / dialogShownResults 供调用方区分拒绝类型 */
  static async request(ctx: common.UIAbilityContext): Promise<PermRequestResult> {
    const out: PermRequestResult = new PermRequestResult();
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const perms: Array<Permissions> = [PermissionUtil.BLUETOOTH];
      const result: PermissionRequestResult = await atManager.requestPermissionsFromUser(ctx, perms);
      const authCode: number = result.authResults.length > 0 ? result.authResults[0] : -1;
      out.granted = authCode === 0;
      out.invalid = authCode === 2;
      // dialogShownResults 是 API 12+ 的可选字段；未返回时无法判断「不再弹窗」，保持默认 true。
      const shown: Array<boolean> | undefined = result.dialogShownResults;
      if (shown !== undefined && shown.length > 0) {
        out.dialogShown = shown[0];
      }
      AppLog.info('perm', `蓝牙权限申请结果：authResults=${authCode}，dialogShown=${out.dialogShown}`);
      return out;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.error('perm', `申请蓝牙权限失败：${err.code}`, e);
      return out;
    }
  }

  /**
   * #177：用户已拒绝且系统不再弹授权框时，用官方 requestPermissionOnSetting 二次拉起系统权限设置弹窗
   * （前提：此前调用过 requestPermissionsFromUser）。返回是否已授权。
   */
  static async requestOnSetting(ctx: common.UIAbilityContext): Promise<boolean> {
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const perms: Array<Permissions> = [PermissionUtil.BLUETOOTH];
      const statuses: Array<abilityAccessCtrl.GrantStatus> =
        await atManager.requestPermissionOnSetting(ctx, perms);
      const granted: boolean = statuses.length > 0 &&
        statuses[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      AppLog.info('perm', granted ? '通过系统权限设置开启蓝牙权限成功' : '系统权限设置中未开启蓝牙权限');
      return granted;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      // 12100011（全部已授权）等异常：以系统实际授权状态为准，避免误报失败。
      const granted: boolean = PermissionUtil.isGranted(ctx);
      AppLog.warn('perm', `拉起系统权限设置失败：code=${err.code}，当前${granted ? '已' : '未'}授权`, e);
      return granted;
    }
  }
}
