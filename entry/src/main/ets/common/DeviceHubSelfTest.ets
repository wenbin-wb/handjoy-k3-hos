/**
 * DeviceHub 能力矩阵自检（纯逻辑，不需要连接设备）：
 * BLE K3 / USB D4 / USB K5 三种画像下 ActiveCapabilities 是否正确；
 * D4 的配置兼容族、本地副本名字合法性、USB 单包上限（500，Android 1.30.3.3326）。
 */
import { ConnSnapshot } from '../ble/HjSession';
import { YouyanSnapshot } from '../ble/YouyanSession';
import { HjProtoGen } from '../ble/HjBleCentral';
import { DeviceCapabilities } from './DeviceCapability';
import { HjDeviceName } from './HjConst';
import { ActiveDeviceSnapshot, ConfigModeReconcileDeps, DeviceCompat, DeviceHub, LinkKind } from './DeviceHub';
import { EditStore } from './EditStore';
import { YouyanConst } from '../protocol/YouyanProtocol';
import { YouyanUsb, YouyanUsbCode } from '../ble/YouyanUsb';

export class DeviceHubTestItem {
  name: string = '';
  expected: string = '';
  actual: string = '';
  pass: boolean = false;
}

function equal(items: Array<DeviceHubTestItem>, name: string, expected: string, actual: string): void {
  const it: DeviceHubTestItem = new DeviceHubTestItem();
  it.name = name;
  it.expected = expected;
  it.actual = actual;
  it.pass = expected === actual;
  items.push(it);
}

function bleSnap(name: string, connected: boolean, xy: boolean): ConnSnapshot {
  const s: ConnSnapshot = new ConnSnapshot();
  s.connected = connected;
  s.deviceName = name;
  s.capability = DeviceCapabilities.of(HjDeviceName.toModel(name, -1));
  s.gen = HjProtoGen.V2;
  s.xyAvailable = xy;
  s.firmwareMajor = 8;
  s.firmwareMinor = 5;
  s.firmwareGit = 884;
  return s;
}

function usbSnap(model: string, deviceType: number): YouyanSnapshot {
  const s: YouyanSnapshot = new YouyanSnapshot();
  s.model = model;
  s.deviceType = deviceType;
  s.connected = true;
  s.fw.major = 8;
  s.fw.minor = 9;
  s.fw.git = 256;
  return s;
}

export function runDeviceHubSelfTest(): Array<DeviceHubTestItem> {
  const items: Array<DeviceHubTestItem> = [];
  const k3: ConnSnapshot = bleSnap('HJ K3', true, true);
  const d4: YouyanSnapshot = usbSnap('D4', 259);
  const k5: YouyanSnapshot = usbSnap('K5', 387);

  // 1) BLE K3 能力矩阵
  const k3cap = DeviceHub.capabilityFor(LinkKind.BLE, k3, new YouyanSnapshot());
  equal(items, '能力: BLE K3 → 可回读/可备份/2 槽', 'true/true/2',
    `${k3cap.canReadback}/${k3cap.canBackup}/${k3cap.slots}`);
  equal(items, '能力: BLE K3 → 键位槽+HID 切换+压枪', 'true/true/true',
    `${k3cap.hasKeymapSlot}/${k3cap.hasHidSwitch}/${k3cap.hasRecoil}`);
  equal(items, '能力: BLE K3 presetFamily=6', '6/King1 / K3',
    `${k3cap.presetFamily}/${k3cap.presetFamilyLabel}`);

  // 2) USB D4 能力矩阵：无回读、无备份、1 槽、压枪+间隔、无 flash/K5 设置
  const dcap = DeviceHub.capabilityFor(LinkKind.USB, new ConnSnapshot(), d4);
  equal(items, '能力: USB D4 → 不可回读/不可备份/1 槽', 'false/false/1',
    `${dcap.canReadback}/${dcap.canBackup}/${dcap.slots}`);
  equal(items, '能力: USB D4 → 压枪+间隔+可写映射', 'true/true/true',
    `${dcap.hasGun}/${dcap.hasIntervals}/${dcap.canEditMapping}`);
  equal(items, '能力: USB D4 → 无 flash log / 无 HID 切换', 'false/false',
    `${dcap.hasFlashLog}/${dcap.hasHidSwitch}`);
  equal(items, '能力: USB D4 presetFamily=3（产品兼容族，非 Android 严格行为）', '3',
    `${dcap.presetFamily}`);

  // 3) USB K5：新编码未移植 → 能力层拦写入
  const k5cap = DeviceHub.capabilityFor(LinkKind.USB, new ConnSnapshot(), k5);
  equal(items, '能力: USB K5 → 映射写入被能力门禁拦下', 'false/true',
    `${k5cap.canEditMapping}/${k5cap.mappingBlockReason.length > 0}`);
  equal(items, '能力: USB K5 → flash+K5 设置', 'true/true',
    `${k5cap.hasFlashLog}/${k5cap.hasK5Settings}`);

  // 4) 配置机型兼容：D4(259) ↔ device3 族；K3(6) 不适用 D4；旧 K3 存档对 D4 禁用
  const d4active: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  d4active.kind = LinkKind.USB;
  d4active.connected = true;
  d4active.type = 259;
  d4active.modelLabel = 'D4';
  d4active.capability = dcap;
  const k3active: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  k3active.kind = LinkKind.BLE;
  k3active.connected = true;
  k3active.type = 6;
  k3active.modelLabel = 'K3';
  k3active.capability = k3cap;
  equal(items, '兼容: 映射 deviceType 259 → 族 3', '3', `${DeviceCompat.mappingFamily(259)}`);
  equal(items, '兼容 #124: K3 device6 与内置 device3 同族（catalog/README.md：两行 JSON 逐字节相同）', '3',
    `${DeviceCompat.mappingFamily(6)}`);
  equal(items, '兼容 #124: D4 适用 device3 族配置 / device6(K3) 存档也适用', 'true/true',
    `${DeviceCompat.isMappingApplicable(3, d4active)}/${DeviceCompat.isMappingApplicable(6, d4active)}`);
  equal(items, '兼容 #124: K3 适用 device6 存档 / device3 内置官方预置也适用', 'true/true',
    `${DeviceCompat.isMappingApplicable(6, k3active)}/${DeviceCompat.isMappingApplicable(3, k3active)}`);
  equal(items, '兼容 #124: K3 对非 3 族（如 device4）仍不适用', 'false',
    `${DeviceCompat.isMappingApplicable(4, k3active)}`);

  // 5) 本地副本名合法（EditStore 拒绝半角冒号，时间必须用 - 分隔）
  equal(items, '副本名: D4 · 当前配置 · 12-18 13-02 合法', '',
    EditStore.nameError('D4 · 当前配置 · 12-18 13-02'));
  equal(items, '副本名: 含半角冒号 12:02 非法（防回归）', 'true',
    `${EditStore.nameError('D4 · 当前配置 · 12-18 13:02').length > 0}`);

  // 6) USB 单包/单宏上限：Android 1.30.3.3326 = 500（旧值 300 会误拦合法大包）
  equal(items, 'USB 上限: payload=500 / macro=500', '500/500',
    `${YouyanConst.USB_PAYLOAD_MAX}/${YouyanConst.USB_MACRO_BYTES_MAX}`);

  // 7) #96 容量按设备能力：BLE 5 槽/300B / D4 10 槽/500B / K6 1000B；鼠标键宏仅 USB ≥8.11
  equal(items, '#96 容量: BLE 5 槽 / 300 缓冲 / 250 宏 / 300 宏缓冲', '5/300/250/300',
    `${k3cap.macroSlotLimit}/${k3cap.packetCap}/${k3cap.macroByteLimit}/${k3cap.macroBufferCap}`);
  equal(items, '#96 容量: USB D4 10 槽 / 500 缓冲 / 500 宏 / 500 宏缓冲', '10/500/500/500',
    `${dcap.macroSlotLimit}/${dcap.packetCap}/${dcap.macroByteLimit}/${dcap.macroBufferCap}`);
  const k6cap = DeviceHub.capabilityFor(LinkKind.USB, new ConnSnapshot(), usbSnap('K6', 388));
  equal(items, '#96 容量: USB K6 整包 1000B（yv.java:104 isK6K7）', '1000',
    `${k6cap.packetCap}`);
  const mouseSnap: ActiveDeviceSnapshot = new ActiveDeviceSnapshot();
  mouseSnap.kind = LinkKind.USB;
  mouseSnap.connected = true;
  mouseSnap.type = 259;
  mouseSnap.firmwareMajor = 8;
  mouseSnap.firmwareMinor = 9;
  mouseSnap.firmwareGit = 256;
  equal(items, '#96 鼠标键宏: USB D4 8.9.256 < 8.11 不允许（zc.java:197-208）', 'false',
    `${DeviceHub.usbMacroMouseAllowed(mouseSnap)}`);
  mouseSnap.firmwareMinor = 11;
  mouseSnap.firmwareGit = 0;
  equal(items, '#96 鼠标键宏: USB 8.11.0 允许', 'true', `${DeviceHub.usbMacroMouseAllowed(mouseSnap)}`);
  equal(items, '#96 鼠标键宏: BLE K3 仍不允许', 'false', `${DeviceHub.usbMacroMouseAllowed(k3active)}`);

  // 8) #109 USB Host 读循环：只有「真实错误」才累计到掉线，超时/返回 -1 不算
  equal(items, '#109 Host 真实错误: access denied / no device / pipe invalid → true', 'true/true/true',
    `${YouyanUsb.isHostFatalReadError(YouyanUsbCode.HOST_ACCESS_DENIED)}/` +
    `${YouyanUsb.isHostFatalReadError(YouyanUsbCode.HOST_NO_DEVICE)}/` +
    `${YouyanUsb.isHostFatalReadError(YouyanUsbCode.HOST_PIPE_INVALID)}`);
  equal(items, '#109 Host 超时/未知错误不累计掉线（code=0 / 14400012）', 'false/false',
    `${YouyanUsb.isHostFatalReadError(0)}/${YouyanUsb.isHostFatalReadError(14400012)}`);

  // 9) #115 快照默认 lastKind=NONE（未连接过时不误显示「USB 已断开」）
  equal(items, '#115 ActiveDeviceSnapshot.lastKind 默认 NONE', '0', `${new ActiveDeviceSnapshot().lastKind}`);

  return items;
}

/**
 * #158：reconcileConfigModeAfterSwitch 竞态回归用例（可控 Promise，不需要真实 BLE/USB 连接）。
 * 复现审计证据同款时序：configModeRequired=true → reconcile 进入 await 恢复旧设备 HID/
 * ReportMode(0) → 在它恢复完成之前，acquire/releaseConfigMode 已经把 configModeRequired 收敛为
 * false（证据：编辑器持有令牌 → switchActive(USB) → 旧 BLE HID 写入未完时编辑器释放令牌 release
 * 先执行）→ 旧实现会在 await 后不复检直接 applyConfigMode(true)，把已经不需要配置模式的新 active
 * 重新打回 CONFIG；修复后必须在 await 后复检，且收尾统一走 enqueueConfigMode() 串行队列，最终不
 * 下发 CONFIG（即不调用 enqueueApply）。
 *
 * 用一个已 resolve 的 Promise 代替真实延迟即可确定性复现：`await` 已 resolve 的 Promise 仍会让出
 * 一次微任务，足够让紧随其后同步执行的「迟到 release」先把 configModeRequired 改写为 false，
 * 再轮到 reconcileConfigModeCore 的续体读取——不依赖真实计时器，因此在 Node 自检与真机运行时序
 * 语义一致（都是标准 Promise 微任务调度）。
 *
 * 未并入 `runDeviceHubSelfTest()`：该函数与 `DiagnosePage.ets` 的调用点都是同步签名
 * （`Array<DeviceHubTestItem>`），无法在不改 DiagnosePage 的情况下改 async。
 * 已由 `tools/run-selftest.mjs` 的 `DeviceHubReconcile` 组调用（经 Wrapped 包装）；
 * 后续把 DiagnosePage/同步组一并改 async 后可合回主组。
 */
export async function runDeviceHubReconcileRaceSelfTest(): Promise<DeviceHubTestItem> {
  let configModeRequired: boolean = true;
  let applyCalled: boolean = false;
  const deps: ConfigModeReconcileDeps = new ConfigModeReconcileDeps();
  deps.configModeRequired = (): boolean => configModeRequired;
  deps.restoreOldHid = (): Promise<void> => Promise.resolve();
  deps.appInBackground = (): boolean => false;
  deps.enqueueApply = async (): Promise<boolean> => {
    applyCalled = true;
    return true;
  };
  const corePromise: Promise<void> = DeviceHub.reconcileConfigModeCore(deps);
  // 模拟迟到的 release：在 restoreOldHid 的 await 续体真正执行前，持有状态已经收敛为 false。
  configModeRequired = false;
  await corePromise;
  const it: DeviceHubTestItem = new DeviceHubTestItem();
  it.name = '#158 reconcile 竞态: await 恢复旧设备期间迟到 release 不应再把新 active 打回 CONFIG';
  it.expected = 'false';
  it.actual = `${applyCalled}`;
  it.pass = !applyCalled;
  return it;
}

/**
 * `runDeviceHubReconcileRaceSelfTest` 的数组包装：`node tools/run-selftest.mjs` 的分组表要求
 * 导出函数返回 `Array<DeviceHubTestItem>`（见 main() 里的 `Array.isArray(items)` 校验）。
 * 已接入 `tools/run-selftest.mjs` 的 `DeviceHubReconcile` 组：
 * `fn: 'runDeviceHubReconcileRaceSelfTestWrapped'`。
 */
export async function runDeviceHubReconcileRaceSelfTestWrapped(): Promise<Array<DeviceHubTestItem>> {
  return [await runDeviceHubReconcileRaceSelfTest()];
}
