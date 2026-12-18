/**
 * 设备美术资源映射：直接复用安卓原版 APK 的型号外观图与 RSSI 信号格。
 * - 型号图来自 re/android/apktool/res/drawable-xxhdpi/dev_icon_*.png 与 icon_k3.png；
 * - 信号格来自 drawable-xxhdpi/rssi1..3.png；档位阈值取自原版 drawable/ic_rssi_bar.xml
 *   （maxLevel 10 / 33 / 100）与 common/a.java 的 `(rssi + 127) * 100 / 147` 归一化。
 * 本文件只做「数据 → 资源」映射，不包含业务状态与协议逻辑。
 */
import { HjDeviceName, HjModelInfo } from '../common/HjConst';
import { HjDeviceFamily } from '../common/DeviceCapability';

/** 按设备型号与标签选择原版外观图（K3 使用原版键盘线稿，其余使用原版产品图）。 */
export function deviceModelImage(type: number, label: string): Resource {
  const key: string = label.toUpperCase().replace(/ /g, '');
  // USB 幽眼 D4 的协议 deviceType 是 259（256|3），原版资源 home_d4.png。
  if (type === 259 || key === 'D4') {
    return $r('app.media.hj_model_d4');
  }
  if (type === 2) {
    return $r('app.media.hj_model_npro');
  }
  if (type === 4) {
    return $r('app.media.hj_model_tmax');
  }
  if (type === 8) {
    return key.indexOf('NANO') >= 0 ? $r('app.media.hj_model_nano') : $r('app.media.hj_model_xmax');
  }
  if (type === 6) {
    return key.indexOf('KING') >= 0 ? $r('app.media.hj_model_king1') : $r('app.media.hj_model_k3');
  }
  if (type === 3) {
    if (key.indexOf('KMAX2') >= 0) {
      return $r('app.media.hj_model_kmax2');
    }
    if (key.indexOf('KMAX') >= 0) {
      return $r('app.media.hj_model_kmax');
    }
    return $r('app.media.hj_model_d3');
  }
  return $r('app.media.hj_model_k3');
}

/** 按广播名/型号别名选择原版外观图（扫描列表尚未连接，只有广播名与可选的型号串）。 */
export function deviceModelImageByName(name: string, model: string = ''): Resource {
  const source: string = name.length > 0 ? name : model;
  let info: HjModelInfo = HjDeviceName.toModel(source, -1);
  if (info.type < 0 && model.length > 0) {
    info = HjDeviceName.toModel(model, -1);
  }
  if (!info.isV2 && info.type < 0) {
    return $r('app.media.hj_model_k3');
  }
  const hint: string = model.length > 0 ? model : source;
  return deviceModelImage(info.type, hint);
}

/** RSSI 归一化档位（Android common/a.java 原版公式）：0=未知，1/2/3 对应原版 rssi1..3。 */
export function rssiStrength(rssi: number): number {
  if (rssi === 0) {
    return 0;
  }
  const raw: number = Math.floor(((rssi + 127) * 100) / 147);
  const level: number = Math.max(0, Math.min(100, raw));
  if (level <= 10) {
    return 1;
  }
  if (level <= 33) {
    return 2;
  }
  return 3;
}

/** 原版三档信号图（42×42）；rssi=0 时返回最低档由调用方决定是否隐藏。 */
export function rssiImage(rssi: number): Resource {
  const strength: number = rssiStrength(rssi);
  if (strength <= 1) {
    return $r('app.media.hj_rssi_1');
  }
  if (strength === 2) {
    return $r('app.media.hj_rssi_2');
  }
  return $r('app.media.hj_rssi_3');
}

/** 给读屏使用的信号描述，避免所有档位都写成“信号良好”。 */
export function rssiLabel(rssi: number): string {
  const strength: number = rssiStrength(rssi);
  if (strength >= 3) {
    return '信号良好';
  }
  if (strength === 2) {
    return '信号一般';
  }
  if (strength === 1) {
    return '信号较弱';
  }
  return '信号未知';
}

/** 设备广播名常带多个连续空格（如 "HJ K3       F82"）；展示前折叠空白，不改原始扫描/连接标识。 */
export function compactDeviceName(raw: string): string {
  return raw.trim().replace(/\s+/g, ' ');
}

/** 测试布局家族说明（用于按键测试页的型号提示，非协议判断）。 */
export function familyLabel(type: number): string {
  return HjDeviceFamily.isGamepad(type) ? '手柄' : '键鼠';
}
