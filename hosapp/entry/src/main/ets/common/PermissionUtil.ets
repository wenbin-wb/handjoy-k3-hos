/**
 * 权限工具：蓝牙为 user_grant 权限，必须运行时申请（仅 module.json5 声明不会授权）。
 * 参考：SDK @ohos.abilityAccessCtrl.d.ts（requestPermissionsFromUser / checkAccessTokenSync）
 *      及 PermissionDefinitions.json 中 ACCESS_BLUETOOTH 的 grantMode = user_grant。
 */
import { abilityAccessCtrl, common, Permissions, bundleManager } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from './AppLog';

/** 授权状态 */
export class PermState {
  static readonly UNKNOWN: number = -1;
  static readonly GRANTED: number = 0;
  static readonly DENIED: number = 1;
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
      AppLog.warn('perm', `查询蓝牙权限状态失败：${(e as BusinessError).code}`);
      return false;
    }
  }

  /** 申请蓝牙权限；返回是否授权 */
  static async request(ctx: common.UIAbilityContext): Promise<boolean> {
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const perms: Array<Permissions> = [PermissionUtil.BLUETOOTH];
      const result = await atManager.requestPermissionsFromUser(ctx, perms);
      const granted: boolean = result.authResults.length > 0 && result.authResults[0] === 0;
      AppLog.info('perm', granted ? '蓝牙权限已授权' : '蓝牙权限被拒绝');
      return granted;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.error('perm', `申请蓝牙权限失败：${err.code}`);
      return false;
    }
  }
}
