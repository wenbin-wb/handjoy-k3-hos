# 鸿蒙（HarmonyOS NEXT / OpenHarmony）复刻「Android 键鼠映射工具」能力调研

- 文档版本：v1.0
- 调研日期：2026-12-11（Asia/Singapore）
- 调研对象：HarmonyOS NEXT（以 API 26 / HarmonyOS 6.x 官方文档为准）
- 调研方法：优先检索华为官方开发者文档知识库（`harmonyos_developer_knowledge` MCP：searchDocuments / getDocumentsById），仅采信 `developer.huawei.com` 官方文档与官方 API 参考
- 信源分级：**官方** = developer.huawei.com 官方文档/API 参考/FAQ；**二手** = 博客、社区、第三方站点（本文未采用二手来源支撑任何结论）
- 声明：本文所有 API 名称、权限名称、版本号均摘自官方文档原文，未凭记忆补全；无法核实项在文末「待核实清单」中显式列出

---

## 0. 结论速览

### 0.1 一句话结论

**核心注入能力不可复刻。** 鸿蒙对「第三方应用向其它应用注入触摸事件」是**从系统架构层面关闭**的：无障碍框架的注入接口自 API 12 起全部废弃且官方明确「无替代接口」；唯一现存的公开注入 API（`inputEventClient`）要求 `ohos.permission.CONTROL_DEVICE` 且**仅 PC/2in1 设备可用**，手机/平板上直接返回 801 错误码。悬浮层在手机侧也拿不到「全屏可交互覆盖层」，只有受场景审批的受限窗口形态。

**但蓝牙侧几乎无损失**：原 App 走的是自定义 GATT（0xFF00/0xFFF0）而非标准 HID Profile，`@ohos.bluetooth.ble` 提供的 GATT Client 能力完整（扫描/连接/服务发现/读写/notify/MTU/连接状态），可 1:1 平移。真实卡点只有「收到按键后往哪里注入」这一环。

### 0.2 能力逐项结论表

| # | 能力 | 结论 | 关键限制 | 主要出处（官方） |
|---|---|---|---|---|
| 1 | BLE 中央设备（GATT Client） | ✅ **可行** | 需 `ohos.permission.ACCESS_BLUETOOTH`（user_grant/normal）；设备地址为虚拟 MAC，需 `addPersistentDeviceId` 持久化 | [js-apis-bluetooth-ble](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-ble)、[gatt-development-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/gatt-development-guide) |
| 2 | 以 HID Host 身份接收键鼠报告 | ❌ **不可行** | `createHidHostProfile()` 只能拿连接状态，**无任何接收 Input Report 的接口**；HID 报告由系统消费后作为按键/鼠标事件投递给焦点窗口 | [js-apis-bluetooth-hid](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-hid) |
| 2b | 以 BLE 自定义 GATT 收设备数据 | ✅ **可行** | 这正是原 App 的做法，不受 HID 限制影响 | [gatt-development-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/gatt-development-guide) |
| 3 | 无障碍服务注入手势 | ❌ **不可行**（框架已废弃） | `AccessibilityExtensionAbility` 官方原文：「接口自 API version 12 起已废弃，当前版本不支持调用，**无替代接口**」；`injectGesture`（API 10 废弃）、`injectGestureSync`（API 12 废弃）、`performAction`（API 12 废弃） | [js-apis-application-accessibilityextensionability](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-application-accessibilityextensionability)、[js-apis-inner-application-accessibilityextensioncontext](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-inner-application-accessibilityextensioncontext) |
| 3b | 公开输入注入 API（普通应用） | ⚠️ **仅 PC/2in1，手机不可用** | `inputEventClient.createTouchController()` 等需 `ohos.permission.CONTROL_DEVICE`（system_basic/manual_settings，**支持设备：PC/2in1**），非 PC/2in1 返回 801 | [js-apis-inputeventclient](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-inputeventclient)、[restricted-permissions](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions) |
| 3c | Native 注入到目标窗口 | ❌ **不可行** | `OH_WindowManager_InjectTouchEvent` **仅支持注入同进程窗口** | [native-window-event-filter](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/native-window-event-filter) |
| 4 | 全屏可交互覆盖层（游戏之上） | ❌ **手机不可行** | `WindowType.TYPE_FLOAT` 需 `ohos.permission.SYSTEM_FLOAT_WINDOW`（system_basic/**仅 PC/2in1 可申请**），且「全局悬浮窗当前仅支持在 PC/2in1 设备上使用」 | [global-floating-window-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/global-floating-window-guide)、[restricted-permissions](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions) |
| 4b | 受限替代：闪控窗 / 闪控球 | ⚠️ **受限可用，但形态不满足** | 闪控窗需 `FLOAT_VIEW`（system_basic/user_grant，API 26 起，场景限「游戏直播/金融盯盘」）；同一应用仅 1 个、模板固定（圆角矩形/横条）、尺寸有上限、主体必须前台才能启动、避让区内组件不响应手势。**无法做成多个可拖拽控件的全屏层** | [js-apis-floatview](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-floatview)、[float-view-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/float-view-guide) |
| 5 | 长时后台保活 + BLE 断连 | ✅ **可行（有坑）** | `BLUETOOTH_INTERACTION` 类型长时任务存在；**仅申请蓝牙长时任务时，蓝牙断连会被系统取消长时任务**，需 `on('continuousTaskSuspend')` + 重连才能恢复保活 | [continuous-task](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/continuous-task) |
| 6 | 系统原生蓝牙键鼠 / 系统级键鼠映射 | ⚠️ **部分可核实** | 系统具备 HID Host + HOGP 协议栈能力（官方术语与 Profile 文档可证）；「系统设置里直接配对键鼠即可用」为面向用户的系统功能，开发文档未描述；**未检索到华为官方「游戏键鼠映射/游戏空间」能力的公开文档** | [connectivity-kit-intro](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/connectivity-kit-intro)、[terminology](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/terminology) |

### 0.3 普通应用（normal APL）能做到 / 做不到

| 能做 | 做不到 |
|---|---|
| 扫描/连接 BLE 外设，读写自定义 GATT 特征值、订阅 notify/indicate、协商 MTU（23~517） | 接收系统 HID 键盘/鼠标的原始 Input Report |
| 长时任务后台保活（`bluetoothInteraction` 等类型），配合断连恢复机制 | 把触摸/按键事件注入到其它应用（手机/平板） |
| 前台自绘 UI、应用内子窗口、应用内悬浮交互 | 在其它全屏应用之上绘制全屏可交互覆盖层（手机） |
| 申请 `FLOAT_VIEW` 创建**单个**受模板约束的闪控窗（需 ACL 审批 + 场景合规） | 创建多个任意位置/大小的可拖拽悬浮控件 |
| 通过 `inputConsumer` 订阅**自己定义的**全局组合键（API 14+） | 拦截并改写其它应用的输入事件流（`INTERCEPT_INPUT_EVENT` 仅限云桌面/远程登录被控端场景） |

> **可行性判定**：如果「复刻」定义为「键鼠映射 + 跨应用触摸注入」这个核心闭环 —— **不可行**。如果定义为「BLE 外设连接与配置/宏编辑/固件通道」 —— **完全可行**。见第 7 节推荐方案。

---

## 1. BLE 中央设备能力（结论：可行）

### 1.1 模块与版本

| 项 | 内容 |
|---|---|
| 模块 | `@ohos.bluetooth.ble`（蓝牙 ble 模块） |
| 导入 | `import { ble } from '@kit.ConnectivityKit';` |
| Kit | **Connectivity Kit**（连接与通信服务） |
| 首批接口 | **API version 10** |
| 设备支持（页首标注） | phone 12+ \| 2in1 13+ \| tablet 12+ \| tv 19+ \| car 26.0.1+ \| wearable 18+ |
| 系统能力 | `SystemCapability.Communication.Bluetooth.Core` |
| 模型约束 | 仅 Stage 模型 |
| 权限 | `ohos.permission.ACCESS_BLUETOOTH`（**normal / user_grant / 面向所有应用开放**） |

出处（官方）：[@ohos.bluetooth.ble](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-ble)、[permissions-for-all-user](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/permissions-for-all-user)（原文：「ohos.permission.ACCESS_BLUETOOTH 允许应用接入蓝牙并使用蓝牙功能」，用户授权列表内），访问日期 2026-12-11。

### 1.2 关键 API 清单（GATT Client 全链路）

| 阶段 | API | 说明 |
|---|---|---|
| 开蓝牙 | `access.enableBluetooth()` / `access.getState()` | 属 `@ohos.bluetooth.access` |
| 扫描 | `ble.startBLEScan(filters: Array<ScanFilter>, options?: ScanOptions): void` | 单路扫描，下次调用前须 `stopBLEScan()` |
| 多路扫描 | `BleScanner`（API 15+） | `startScan` / `stopScan` |
| 扫描结果 | `ble.on('BLEDeviceFind', (data: Array<ble.ScanResult>) => void)` | — |
| 停止扫描 | `ble.stopBLEScan()` | — |
| 建客户端 | `ble.createGattClientDevice(deviceId: string): GattClientDevice` | API 10 起 |
| 建客户端（带参数） | `ble.createGattClientDevice(deviceId: string, setting: GattSetting): GattClientDevice` | **API 26.0.0 起**；`GattSetting { autoConnect?, transport? }` |
| 连接 | `gattClient.connect()` / `disconnect()` / `close()` | — |
| MTU | `gattClient.setBLEMtuSize(mtu: number)` | 连接成功后调用；**范围 23~517**；结果经 `on('BLEMtuChange', (mtu: number) => void)` 回调 |
| 服务发现 | `gattClient.getServices(): Promise<Array<ble.GattService>>` | — |
| 读特征值 | `gattClient.readCharacteristicValue(characteristic): Promise<ble.BLECharacteristic>` | — |
| 写特征值 | `gattClient.writeCharacteristicValue(characteristic, writeType: ble.GattWriteType, callback)` | — |
| 读/写描述符 | `readDescriptorValue()` / `writeDescriptorValue()` | — |
| 订阅通知 | `gattClient.setCharacteristicChangeNotification(characteristic, enable: boolean, callback)` | 需服务端具备 CCCD（0x2902） |
| 订阅指示 | `gattClient.setCharacteristicChangeIndication(characteristic, enable: boolean, callback)` | notify/indicate 二选一 |
| 收数据 | `gattClient.on('BLECharacteristicChange', (char: ble.BLECharacteristic) => void)` | — |
| 连接状态 | `gattClient.on('BLEConnectionStateChange', (state: ble.BLEConnectionChangeState) => void)` | `constant.ProfileConnectionState` |
| 自动重连 | `GattSetting.autoConnect = true`（API 26.0.0） | 对端地址须为 Public / Static Random / 已配对的 RPA |
| 地址持久化 | `access.addPersistentDeviceId`（API 16） | 需 `ohos.permission.PERSISTENT_BLUETOOTH_PEERS_MAC`（system_basic，**本地安装应用无需审批，声明即可用**） |

> **关于「连接参数」**：官方仅公开 `GattSetting.transport`（`TRANSPORT_LE` / `TRANSPORT_BR_EDR`）与 `autoConnect`，**未检索到公开的 connection interval / slave latency / supervision timeout 设置接口**。Android 的 `requestConnectionPriority()` 在鸿蒙公开 API 中**无对应物** —— 见「待核实清单」第 1 项。

出处（官方）：[@ohos.bluetooth.ble](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-ble)、[gatt-development-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/gatt-development-guide)、[connectivity-kit-troubleshooting-0001（MTU 示例）](https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/connectivity-kit-troubleshooting-0001)、[BLE 最佳实践](https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-bluetooth-low-energy)，访问日期 2026-12-11。

### 1.3 代码骨架（官方示例风格）

```ts
// entry/src/main/ets/ble/HandJoyGattClient.ets
import { ble, constant, access } from '@kit.ConnectivityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';

const TAG: string = 'HandJoyGatt';
// 原 Android App 使用的自定义服务/特征值（示例占位，实际值需从设备侧 GATT 表确认）
const SERVICE_UUID: string = '0000ff00-0000-1000-8000-00805f9b34fb';
const NOTIFY_CHAR_UUID: string = '0000fff0-0000-1000-8000-00805f9b34fb';
const CCCD_UUID: string = '00002902-0000-1000-8000-00805f9b34fb';
const MTU: number = 185;

export class HandJoyGattClient {
  private gattClient: ble.GattClientDevice | undefined = undefined;
  private connectState: ble.ProfileConnectionState = constant.ProfileConnectionState.STATE_DISCONNECTED;
  private targetService: ble.GattService | undefined = undefined;
  private notifyChar: ble.BLECharacteristic | undefined = undefined;

  // 1) 申请权限（user_grant，必须走弹窗）
  public static async requestPermission(context: common.UIAbilityContext): Promise<boolean> {
    const atManager = abilityAccessCtrl.createAtManager();
    const perms: Permissions[] = ['ohos.permission.ACCESS_BLUETOOTH'];
    const result = await atManager.requestPermissionsFromUser(context, perms);
    return result.authResults.length > 0 && result.authResults[0] === 0;
  }

  // 2) 扫描 + 过滤自定义服务 UUID
  public startScan(filterName: string): void {
    ble.on('BLEDeviceFind', (data: Array<ble.ScanResult>) => {
      data.forEach((item: ble.ScanResult) => {
        console.info(TAG, `find device: ${item.deviceId}, rssi: ${item.rssi}`);
      });
    });
    const filters: Array<ble.ScanFilter> = [{ name: filterName }];
    const options: ble.ScanOptions = {
      interval: 500,
      dutyMode: ble.ScanDuty.SCAN_MODE_LOW_LATENCY,
      matchMode: ble.MatchMode.MATCH_MODE_AGGRESSIVE
    };
    ble.startBLEScan(filters, options);
  }

  public stopScan(): void {
    ble.stopBLEScan();
  }

  // 3) 连接（API 26 起可传 GattSetting 开启 autoConnect）
  public connect(deviceId: string): void {
    this.gattClient = ble.createGattClientDevice(deviceId);
    this.gattClient.on('BLEConnectionStateChange', (state: ble.BLEConnectionChangeState) => {
      this.connectState = state.state;
      if (state.state === constant.ProfileConnectionState.STATE_CONNECTED) {
        // 连接成功后先协商 MTU（范围 23~517）
        try {
          this.gattClient?.setBLEMtuSize(MTU);
        } catch (err) {
          const e = err as BusinessError;
          console.error(TAG, `setBLEMtuSize failed: ${e.code}, ${e.message}`);
        }
      }
    });
    this.gattClient.on('BLEMtuChange', (mtu: number) => {
      console.info(TAG, `mtu changed: ${mtu}`);
      this.discoverServices();
    });
    this.gattClient.connect();
  }

  // 4) 服务发现 + 使能通知
  private async discoverServices(): Promise<void> {
    if (!this.gattClient) { return; }
    try {
      const services: Array<ble.GattService> = await this.gattClient.getServices();
      for (const svc of services) {
        if (svc.serviceUuid.toLowerCase() !== SERVICE_UUID) { continue; }
        this.targetService = svc;
        for (const char of svc.characteristics) {
          if (char.characteristicUuid.toLowerCase() !== NOTIFY_CHAR_UUID) { continue; }
          this.notifyChar = char;
        }
      }
      if (!this.notifyChar) {
        console.error(TAG, 'notify characteristic not found');
        return;
      }
      // 先订阅数据回调，再使能 notify
      this.gattClient.on('BLECharacteristicChange', (char: ble.BLECharacteristic) => {
        this.onHidReport(new Uint8Array(char.characteristicValue));
      });
      this.gattClient.setCharacteristicChangeNotification(this.notifyChar, true, (err: BusinessError) => {
        if (err) {
          console.error(TAG, `enable notify failed: ${err.code}, ${err.message}`);
          return;
        }
        console.info(TAG, 'enable notify success');
      });
    } catch (err) {
      const e = err as BusinessError;
      console.error(TAG, `getServices failed: ${e.code}, ${e.message}`);
    }
  }

  // 5) 收到厂商私有 HID 报告（字节布局需按 HandJoy 协议解析）
  private onHidReport(bytes: Uint8Array): void {
    if (bytes.length === 0) { return; }
    const reportId: number = bytes[0];
    console.info(TAG, `report id=${reportId}, len=${bytes.length}`);
    // TODO: 解析按键位图 / 摇杆轴 / 鼠标位移，交给上层映射引擎
  }

  public disconnect(): void {
    this.gattClient?.disconnect();
    this.gattClient?.off('BLECharacteristicChange');
    this.gattClient?.off('BLEConnectionStateChange');
    this.gattClient?.close();
    this.gattClient = undefined;
  }
}
```

### 1.4 与原 Android 实现的差异点（迁移风险）

| 项 | Android | 鸿蒙 | 影响 |
|---|---|---|---|
| 设备地址 | 真实 MAC | **虚拟 MAC**（安全考虑），蓝牙开关重启后会变 | 必须用 `access.addPersistentDeviceId` 固化，否则保存的配置对不上设备 |
| 后台扫描 | 前台服务 + scan filters | 长时任务 + 重连机制 | 见第 5 节 |
| 连接优先级 | `requestConnectionPriority()` | 未检索到公开 API | **可能无对应能力**，低延迟无法主动协商 |
| 广播名过滤 | 支持 | `ScanFilter.name` 支持 | 一致 |
| MTU | `requestMtu()` | `setBLEMtuSize(23~517)` | 一致 |

---

## 2. BLE HID：应用能否以 HID Host 身份接收键盘报告？（结论：不能）

### 2.1 官方明确的两个角色与两套 API

`@ohos.bluetooth.hid` 模块说明（原文）：

> 「本模块提供基于人机接口协议（HID）技术的蓝牙人机交互能力，支持获取连接状态等方法。**当本端设备被注册为 HID 设备的角色时**，可以使用 `HidDeviceProfile` 相关接口，且仅支持与传统蓝牙类型设备连接和交互。」

同时模块里**确实存在** `hid.createHidHostProfile(): HidHostProfile`，但官方描述其能力边界为：

> 「创建蓝牙 HID Host 实例。通过该实例可使用本端作为 HID Host 的接口，**如：获取和其他设备间的蓝牙 HID 连接状态**。」

`HidHostProfile` 继承 `baseProfile.BaseProfile`，可用的只有连接状态订阅/查询类方法（`on('connectionStateChange')`、`getConnectionState` 等）。

**结论：鸿蒙公开 API 中没有任何「读取 HID Input Report」的接口。**
- `HidDeviceProfile` 方向是**反的**（本机当键盘/鼠标/游戏手柄，向主机上报 `sendReport()`）；
- `HidHostProfile` **只有连接状态**，收不到报告数据。

对比之下，`HidDeviceProfile`（API 23+）接口非常齐全（`sendReport`、`replyReport`、`reportError`、`onGetReport`、`onSetReport`、`onInterruptDataReceived`、`onSetProtocol`、`onVirtualCableUnplug`），而 Host 侧**一个数据接口都没有** —— 这是刻意的能力边界。

出处（官方）：[@ohos.bluetooth.hid](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-hid)、[br-pair-device-development-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/br-pair-device-development-guide)（示例中出现 `hid.createHidHostProfile()`）、[js-apis-bluetooth-constant](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-constant)（`PROFILE_HID_HOST = 6`）、[terminology](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/terminology)（HID Host / HID Device / HOGP 定义），访问日期 2026-12-11。

### 2.2 这对本项目是否构成阻塞？

**不构成。** 待复刻的 Android 应用连接的是 **自定义 GATT 服务（0xFF00/0xFFF0 系列）**，走的是通用 BLE GATT 通道，HID 报告只是「厂商自定义协议格式的字节流」，由 App 自己解析。这条路在鸿蒙由 `@ohos.bluetooth.ble` 的 GATT Client 完全覆盖（见第 1 节）。

**真正被 HID 结论卡住的是「备选方案」**：如果想让 HandJoy 当作系统级蓝牙键盘被鸿蒙原生识别，让游戏直接吃键鼠事件，那么：
- 配对与 HID Host 建链是系统行为，**App 无法接管报告**；
- App 最多能查「连接状态」，查不到「按了什么键」；
- 因此 App 也就无法做「按键 → 触摸点」的映射（因为拿不到按键）。

### 2.3 一个可用的旁路（仅记录，不推荐）

`@ohos.multimodalInput.inputConsumer`（全局快捷键，API 14+）允许应用订阅**应用自定义的**全局组合键，即使不在前台也能收到。**但这需要按键先作为系统按键事件产生**，而 HandJoy 的自定义 GATT 通道不会产生系统按键事件；若改用系统配对的真键盘，则 App 只能在「组合键」粒度感知，且仍然无法注入触摸 —— 闭环依旧断裂。

出处（官方）：[js-apis-inputconsumer](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-inputconsumer)，访问日期 2026-12-11。**注意：本段为能力交叉推理，`inputConsumer` 的完整签名与前置条件尚未逐条核实。**

---

## 3. 触摸/手势注入（结论：第三方应用不可行）

这是全部调研中最关键、也是结论最硬的一节。逐条核查如下。

### 3.1 路线 A：无障碍服务扩展（AccessibilityExtensionAbility）—— 框架已废弃

#### 3.1.1 官方原文（决定性）

在 `@ohos.application.AccessibilityExtensionAbility` 参考页中：

> **「AccessibilityExtensionAbility 接口自 API version 12 起已废弃，当前版本不支持调用，无替代接口。」**

同一页面的四个回调全部标注 `deprecated`：
- `onConnect()`：「从 API version 9 开始支持，从 API version 12 开始废弃」
- `onDisconnect()`：同上
- `onAccessibilityEvent(event: AccessibilityEvent)`：同上
- `onKeyEvent(keyEvent: KeyEvent): boolean`：同上（`onKeyEvent` 本可「按键按下时回调并消费事件」，是最接近键盘映射的钩子，也已废弃）

出处（官方）：[@ohos.application.AccessibilityExtensionAbility](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-application-accessibilityextensionability)，访问日期 2026-12-11。

#### 3.1.2 上下文里的注入接口：存在过，但全部废弃

`AccessibilityExtensionContext` 的方法清单（官方参考页完整枚举）：`setTargetBundleName`、`getFocusElement`、`getWindowRootElement`、`getWindows`、`injectGesture`、`injectGestureSync`、`attributeNames`、`attributeValue`、`actionNames`、`performAction`、`findElement`。

其中与注入相关的三个，**全部废弃**：

| 接口 | 签名 | 废弃情况 |
|---|---|---|
| `injectGesture` | `injectGesture(gesturePath: GesturePath): Promise<void>` | 「从 API version 9 开始支持，**从 API version 10 开始废弃**。建议使用 `injectGestureSync` 替代，但该替代接口从 API version 12 开始也已废弃」 |
| `injectGestureSync` | `injectGestureSync(...)` | 「**从 API version 12 开始已废弃**」 |
| `performAction` | `performAction(actionName: string, parameters?: object): Promise<void>` | 「从 API version 9 开始支持，**从 API version 12 开始废弃**」 |

`GesturePath` / `GesturePoint`（API 9 引入、用于构造任意触摸轨迹）的 `constructor` 同样标注「从 API version 12 开始废弃」。

**关键判断：官方给出了「无替代接口」的明确表述，因此不存在「新 API 取代旧 API」的可能 —— 这条路线是被关闭，而不是被迁移。**

出处（官方）：[AccessibilityExtensionContext](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-inner-application-accessibilityextensioncontext)、[GesturePath](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-accessibility-gesturepath)，访问日期 2026-12-11。

#### 3.1.3 官方文档体系中的旁证

`Accessibility Kit（无障碍服务）` 官方指南目录**只有 4 篇**：
1. Accessibility Kit 简介
2. 提升应用的无障碍体验
3. 测试应用的无障碍功能
4. 应用长辈关怀功能体验

**没有「开发第三方无障碍服务」的开发指南** —— 全部内容围绕「让**自己**的应用更好被无障碍服务读取」，而非「开发无障碍服务去操作别人」。这与 API 全部废弃的结论一致。

出处（官方）：[Accessibility Kit](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/accessibility-kit)，访问日期 2026-12-11。

#### 3.1.4 一处文档矛盾（必须如实记录）

`ExtensionAbility 概述` 表格中仍写：

> 「ExtensionAbility 类型：AccessibilityExtensionAbility；功能描述：无障碍服务扩展能力，支持访问与操作前台界面；**是否允许三方应用实现：是**；是否有独立 Extension 沙箱：否」

这与 API 参考页「自 API 12 废弃、当前版本不支持调用、无替代接口」**直接冲突**。按 R1/R4 原则如实并列：

- 该表述为「是否允许三方应用实现」的**类型定义层面**说明，属较早期概览文档，未见版本标注；
- API 参考页有明确版本与废弃说明，**证明力更强**；
- **结论仍按「不可用」处理**，但建议在立项前以真机 + 官方工单二次确认（`DevEco Studio` 能否创建 Accessibility 类型 Extension Ability 模板本身可作为一条反证 —— 见待核实清单第 2 项）。

出处（官方）：[extensionability-overview](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/extensionability-overview)、[ide-hmos-add-new-ability](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-hmos-add-new-ability)（仍列有「Accessibility：用于提供辅助功能业务/无障碍能力」），访问日期 2026-12-11。

#### 3.1.5 回答任务书里的具体追问

| 追问 | 结论 |
|---|---|
| 是否存在？叫什么？ | 存在过：`AccessibilityExtensionContext.injectGesture` / `injectGestureSync`。**均已废弃** |
| 注入的是「手势」还是「点击/节点动作」？ | 原设计两者都有：`injectGesture(GesturePath)` 是**任意路径的触摸手势**（GesturePath 由 `GesturePoint(x, y)` 序列 + `durationTime` 组成）；`performAction('click')` 是**节点动作**（需先 `findElement` 拿到节点） |
| 能否持续按住 / 多指 / 自定义路径？ | `GesturePath` 支持自定义路径（`points: Array<GesturePoint>`）与总时长（`durationTime` ms），**但官方 API 未暴露多指（多点同时）参数**；「持续按住」需要超长 duration，属未定义行为。**且整个 API 已废弃，这些讨论已无工程意义** |
| 需要用户手工开启什么开关？ | 设计上是「用户在系统设置中启用无障碍服务」（`onConnect` 注释原文：「用户启用 AccessibilityExtensionAbility 时，系统服务完成连接后回调此接口」）。**但框架废弃后该开关不再对三方应用开放** |
| 有无 GP 权限（system_basic/system_core）限制？ | 注入相关错误码为 `9300003 No accessibility permission to perform the operation`，属「无障碍授权」而非 APL 权限位；无需 `ohos.permission.INJECT_INPUT_EVENT`。**但框架级废弃是比 APL 更硬的门禁** |

### 3.2 路线 B：公开输入注入 API（`@ohos.multimodalInput.inputEventClient`）—— 仅 PC/2in1

这是 API 26 新开放的模块，**是唯一的官方公开注入通道**：

| 项 | 内容 |
|---|---|
| 模块 | `@ohos.multimodalInput.inputEventClient` |
| 导入 | `import { inputEventClient } from '@kit.InputKit';` |
| Kit | **Input Kit** |
| 起始版本 | **26.0.0** |
| 系统能力 | `SystemCapability.MultimodalInput.Input.InputSimulator` |
| 权限 | **`ohos.permission.CONTROL_DEVICE`** |
| **设备行为差异** | **「该接口仅在 PC/2in1 设备中可正常调用，在其他设备上返回 801 错误码」**（出现在每个 API 条目下） |

API 清单：
- `inputEventClient.createKeyboardController(): Promise<KeyboardController>` → `pressKey(keyCode: KeyCode)` / `releaseKey(keyCode)`
- `inputEventClient.createMouseController(): Promise<MouseController>` → `moveTo(displayId, x, y)` / `pressButton(button)` / `releaseButton(button)` / `beginAxis(axis, value)` / `updateAxis(axis, value)` / `endAxis(axis)`
- `inputEventClient.createTouchController(): Promise<TouchController>` → `touchDown(touch: TouchPoint)` / `touchMove(touch)` / `touchUp(touch)`
  - `TouchPoint { id: number /* 0~9 */, displayId: number, displayX: number, displayY: number }`
- 事件约束：同一触点 `touchDown → touchMove* → touchUp`；所有触点 displayId 必须相同；键盘最多同时按住 5 键；轴事件 begin→update*→end 且同时只允许一个进行中序列

**`ohos.permission.CONTROL_DEVICE` 的详细规格（受限开放权限）**：

| 项 | 内容 |
|---|---|
| 描述 | 允许应用注入输入事件以控制本设备 |
| 可申请场景 | ① 远程登录器的**被控端**（接收主控端输入事件操作本地设备）② 需要辅助操控设备的**智能体应用**（模拟用户输入操控设备） |
| 权限级别 | **system_basic** |
| 授权方式 | **手动设置授权（manual_settings）** |
| **支持设备** | **PC/2in1** |
| 本地安装应用 | 无需 AGC 审批，声明后由用户在设置中手动开启 |
| 起始版本 | 26.0.0 |

**结论**：
- 在**手机/平板**上，"让第三方应用注入触摸" **不可行** —— 权限不支持该设备形态，API 直接返回 801。
- 在 **PC/2in1** 上**技术上可行**，但需过 ACL 审批 + 用户手动开启，且申请场景限定「远程登录器被控端」或「智能体应用」，**「游戏键鼠映射」不在列**。

出处（官方）：[js-apis-inputeventclient](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-inputeventclient)、[restricted-permissions · ohos.permission.CONTROL_DEVICE](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions)、[input-kit-glossary](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/input-kit-glossary)，访问日期 2026-12-11。

### 3.3 路线 C：Native C API 注入 —— 系统应用专属

`Input Kit` 提供 C API 头文件 `multimodalinput/oh_input_manager.h`（库 `libohinput.so`，起始版本 **12**），概览描述：

> 「提供输入事件注入、按键状态查询、设备热插拔监听、事件拦截、快捷键管理、鼠标光标管理、输入设备信息查询、注入权限管理等功能。」

权限模型（官方术语表原文）：

> 「注入须遵循事件状态约束……并受权限管控：**系统侧需 `ohos.permission.INJECT_INPUT_EVENT`，开放侧需 `ohos.permission.CONTROL_DEVICE` 权限或先获得用户注入授权**，注入产生的事件会被标记为注入事件。」

**解读**：
- **系统侧**（system_core 及以上，系统应用）走 `INJECT_INPUT_EVENT`；
- **开放侧**（三方）走 `CONTROL_DEVICE` —— 即 3.2 节，**仅 PC/2in1**。
- 因此 C API 本身对三方开放的部分同样受设备形态限制，**没有绕过 3.2 的通道**。

出处（官方）：[capi-oh-input-manager-h](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/capi-oh-input-manager-h)、[input-kit-glossary](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/input-kit-glossary)，访问日期 2026-12-11。

### 3.4 路线 D：Native 注入到指定窗口 —— 仅同进程

`OH_WindowManager_InjectTouchEvent(int32_t windowId, Input_TouchEvent* touchEvent, int32_t windowX, int32_t windowY)`

> 「为指定的窗口注入触屏输入事件。构造事件参数，向目标窗口 ID 注入事件。**仅支持注入同进程窗口**。注入不会触发窗口焦点、层级变化或拖拽，事件直接发送给 ArkUI。接口需要在指定窗口加载 UI 后调用。」

**结论：不能跨进程，不能用于注入游戏。**

出处（官方）：[使用 WindowManager 管理多模输入事件（C/C++）](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/native-window-event-filter)，访问日期 2026-12-11。

### 3.5 路线 E：`uinput` / `uitest` 命令行工具 —— 仅调试

- `uinput`：官方调试指导。「uinput 可模拟用户操作，例如鼠标、键盘、触控板等设备，适用于稳定性等压力测试。**环境要求：根据 hdc 命令行工具指导完成环境准备，确保设备已成功连接，并执行 `hdc shell`**」。支持 `-D/--display`、`-M/--mouse`、`enable_key_status` 等子命令。
- `uitest`：`UI 测试框架` 的 `uiInput` 命令（click / swipe / drag / keyEvent / inputText 等），同样通过 hdc shell 调用。

**结论：两者都是「PC 侧 hdc 驱动」的调试/测试工具，不是应用内可调用的 API。普通应用无法在运行时调用（沙箱内无法 spawn 系统命令）。** 与原 Android 的「root / 无线 ADB + app_process」思路方向相同 —— 而鸿蒙 consumer 设备不开放 root/adb 给三方应用。

出处（官方）：[uinput](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/uinput)、[uitest-guidelines](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/uitest-guidelines)、[hdc](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/hdc)，访问日期 2026-12-11。

### 3.6 路线 F：`/dev/uinput` 设备节点直写 —— 不可行（无权限 + 无 NDK 路径）

- 鸿蒙应用沙箱不允许直接访问 `/dev/*` 字符设备；
- 即便能访问，也无公开系统能力位；相关能力被封装为 `Input Kit` 的 C API（见 3.3），受同一套权限管控；
- 官方文档中**未见任何面向三方的 `/dev/uinput` 授权接口**。

**结论：不可行。** 说明：本项为「未检索到」的负向结论，非官方明文禁止 —— 见待核实清单第 3 项。

### 3.7 总结：普通应用能做到 / 做不到

| 目标 | 手机/平板 | PC/2in1 |
|---|---|---|
| 注入触摸到**自己**应用 | ✅ 应用内正常 UI 交互 | ✅ 同左 |
| 注入触摸到**其它**应用（普通应用身份） | ❌ **不可行** | ⚠️ **需 `CONTROL_DEVICE`**（ACL + manual_settings + 场景审批） |
| 无障碍服务注入手势 | ❌ 框架自 API 12 废弃、无替代接口 | ❌ 同左 |
| 系统级 ADB / root 注入 | ❌ 消费者设备不开放 | ❌ 同左 |
| 监听其它应用的按键事件 | ⚠️ `INPUT_MONITORING`（system_basic，**仅录屏/共享桌面场景，本地安装不允许申请**） | 同左 |

---

## 4. 悬浮窗 / 覆盖层（结论：手机不可行；受限替代形态不满足需求）

### 4.1 路线 A：`window.createWindow` + `WindowType.TYPE_FLOAT`（全局悬浮窗）

**官方三重限制，逐条列明：**

**限制一：仅 PC/2in1 设备可用**

> `全局悬浮窗开发指导` → 「## 约束限制：**全局悬浮窗当前仅支持在 PC/2in1 设备上使用。**」

**限制二：需受控开放权限 `ohos.permission.SYSTEM_FLOAT_WINDOW`**

> 「创建 `WindowType.TYPE_FLOAT` 即全局悬浮窗类型的窗口，需要申请 `ohos.permission.SYSTEM_FLOAT_WINDOW` 权限，**该权限为受控开放权限**。申请方式请参考：申请使用受限权限（ACL 权限）。
> 注意：如果应用未在应用市场（AGC）申请相应的权限证书，却试图在配置文件中声明此类权限，**将会导致应用安装失败**。」

**限制三：权限本身限定设备与场景**

> `受限开放权限` → `ohos.permission.SYSTEM_FLOAT_WINDOW`
> - 描述：允许应用使用悬浮窗的能力
> - 可申请特殊场景：**多人视频通话 / 屏幕共享**；「**当前仅 PC/2in1 设备应用可申请此权限**」
> - 权限级别：**system_basic**；授权方式：系统授权（system_grant）；起始版本：7

**API 侧的权限声明方式**（`arkts-apis-window-f` → `window.createWindow`）：

> 「API 版本 12+：`ohos.permission.SYSTEM_FLOAT_WINDOW`（仅当创建窗口类型为 `window.WindowType.TYPE_FLOAT` 时需要申请）；API 版本 9-11：NA」
> 元服务 API：从 API version 12 开始支持；系统能力：`SystemCapability.WindowManager.WindowManager.Core`

另有一处官方 FAQ 佐证窗口类型归属：

> 「Type 取值: 2000+ / 窗口类型: 系统窗口 / 说明: 主要为系统应用创建并使用的窗口（如状态栏、导航栏、桌面等），开发者通常不可创建；**例外是全局悬浮窗，应用申请 `ohos.permission.SYSTEM_FLOAT_WINDOW` 权限后可通过 createWindow() 创建**」

**结论：手机上普通应用 100% 无法创建全局悬浮窗；PC/2in1 上可行但仅限视频通话/屏幕共享场景，游戏映射不在列。**

出处（官方）：[global-floating-window-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/global-floating-window-guide)、[restricted-permissions](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions)、[arkts-apis-window-f](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/arkts-apis-window-f)、[window-log-faqs](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-log-faqs)、[window-terminology](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-terminology)，访问日期 2026-12-11。

### 4.2 路线 B：闪控窗（`@ohos.window.floatView`）—— 唯一在手机上可用的「应用外窗口」

这是当前唯一能在 Phone 上显示到其它应用之上的三方窗口能力，**必须精确评估**：

| 项 | 内容 |
|---|---|
| 模块 | `@ohos.window.floatView` |
| 导入 | `import { floatView } from '@kit.ArkUI';` |
| Kit | **ArkUI（ArkTS 接口）** |
| 起始版本 | **26.0.0**（非常新，生态覆盖有限） |
| 设备支持 | **phone 26.0.0+** \| 2in1 26.0.0+ \| tablet 26.0.0+ \| tv / car / wearable（页首标注） |
| 系统能力 | `SystemCapability.Window.SessionManager` |
| 权限 | **`ohos.permission.FLOAT_VIEW`** |

`ohos.permission.FLOAT_VIEW` 规格（受限开放权限）：

| 项 | 内容 |
|---|---|
| 描述 | 允许应用使用闪控窗的能力 |
| 可申请场景 | **跨应用悬浮显示关键信息**：① 游戏直播（主播退后台时展示互动内容）② 金融盯盘 |
| 权限级别 | **system_basic** |
| 授权方式 | **用户授权（user_grant）** |
| 支持设备 | **Phone \| PC/2in1 \| Tablet** |
| 本地安装应用 | 「无需通过 HarmonyOS 开发者中心申请，在应用配置文件中声明并向用户申请授权后即可使用」 |
| 起始版本 | **26.0.0** |

**关键限制（决定它无法承载「映射控件层」）：**

1. **主体必须在前台才能启动**：`start()` 错误码 `1300033`「Failed to start float view. Possible causes: 1. **Start multiple float views**. 2. **The main window of context is not foreground**.」
2. **同一应用仅 1 个闪控窗**：同上错误码 1300033 第一因；且 `1300030 Repeated operations on the float view`。
3. **与其他悬浮形态互斥**：`1300034`「This operation conflicts with other floating windows. Possible cause: App has already started floating ball or pip window.」
4. **模板固定，只有 2 种**：`FloatViewTemplateType { ROUNDED_RECTANGLE = 0, HORIZONTAL_BAR = 1 }`；「闪控窗由系统管理并统一绘制UI」，应用只能在「可绘制区域」加载页面。
5. **尺寸受系统上限约束**：须先 `getFloatViewLimits(templateType)` 取 `FloatViewLimits { minSize, maxSize, ratioLimits }`，再 `setWindowSize()`；「建议大小满足 getFloatViewLimits 接口返回的限制」，超范围抛 `1300016`。**官方未公布具体像素上限，需真机查询**。
6. **避让区不响应手势**：`FloatViewProperties.avoidArea` 注意事项原文：「通过 setUIContext() 或 setUIContextByName() 加载的页面中，**位于避让区域的组件将不响应手势事件**」。
7. **窗口位置由用户拖动，系统吸附**，应用只能通过 `onRectChange` 感知变化，**不能把控件铺到屏幕任意位置**。

**结论：闪控窗能提供「一个受系统模板约束的小窗口 + 其中可加载自定义页面」，无法提供「全屏 10 个可拖拽映射控件」的覆盖层。且权限申请场景（游戏直播/金融盯盘）不覆盖键鼠映射，上架存在被驳回风险。**

出处（官方）：[js-apis-floatview](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-floatview)、[float-view-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/float-view-guide)、[restricted-permissions · ohos.permission.FLOAT_VIEW](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions)、[window-type-overview](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-type-overview)，访问日期 2026-12-11。

### 4.3 路线 C：闪控球（`@ohos.window.floatingBall`）—— 更受限

| 项 | 内容 |
|---|---|
| 起始版本 | **20**（API 20 起支持） |
| 权限 | **`ohos.permission.USE_FLOAT_BALL`** |
| 权限规格 | system_basic / **系统授权（system_grant）**；支持设备 Phone\|PC/2in1\|Tablet；起始版本 20 |
| 场景 | 题目搜索、账单记录、商品比价、抢单、翻译、金融盯盘 |
| 形态 | 仅模板化（`STATIC` / `NORMAL` / `EMPHATIC` / `SIMPLE`），**只能贴边展示**，「应用不能定制 UI」 |

官方约束原文（`floatingball-guide`）：

> 「基于安全考虑，仅允许应用在前台时启动闪控球，并且需要具有 `ohos.permission.USE_FLOAT_BALL` 权限……应用需支持跨应用悬浮展示关键信息与跨应用交互。如题目搜索、账单记录、商品比价、抢单、翻译，以及金融类应用的实时盯盘等场景可申请此权限。**接入后需在以上场景范围内使用，否则将会进行相关处罚与限制**。」
> 「同一个应用只能启动一个闪控球，同一个设备最多同时存在两个闪控球。」

**结论：对键鼠映射场景完全不适用**（不能定制 UI、只能贴边、场景不合规）。

出处（官方）：[floatingball-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/floatingball-guide)、[js-apis-floatingball](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-floatingball)、[restricted-permissions · ohos.permission.USE_FLOAT_BALL](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions)，访问日期 2026-12-11。

### 4.4 路线 D：画中画（PiPWindow）

官方 `窗口类型开发概述` 明确画中画的适用边界：

> 「针对其他非指定场景，如**视频播放、视频会议、视频通话**等，建议使用画中画来以小窗模式呈现视频内容。」

**结论：画中画定位是视频内容小窗，不支持作为可交互控件层；且与闪控窗互斥（闪控窗错误码 1300034 明确「App has already started floating ball or pip window」）。**

出处（官方）：[window-type-overview](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-type-overview)，访问日期 2026-12-11。

### 4.5 路线 E：子窗口 / 独立子窗口

- `createSubWindow()` / `createSubWindowWithOptions()`（`createSubWindowWithOptions()` 可配 `zLevelAboveParentLoosened` 得到「独立子窗」）；
- 但独立子窗的独立特性「**仅在自由窗口状态下生效**」（自由窗口 = 平板/PC 的多窗口模式），**手机全屏模式下独立子窗与普通子窗表现一致，且不脱离应用任务栈**；
- 手机全屏游戏场景下，应用子窗不可能盖在别的应用之上。

**结论：不可行。**

出处（官方）：[window-type-overview](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-type-overview)、[window-terminology](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-terminology)，访问日期 2026-12-11。

### 4.6 一个值得记录的相邻能力：`ohos.permission.SET_WINDOW_TOUCH_AREAS`

`受限开放权限` 原文：

> 「**允许应用设置窗口事件热区，非热区事件将被透传。** 可申请特殊场景：虚拟机相关应用厂商开发者。权限级别：system_basic；授权方式：系统授权（system_grant）；**支持设备：PC/2in1**；起始版本：26.0.0」

**解读**：这正是「悬浮层部分区域接收触摸、其余透传给下层应用」所需的能力，说明系统在架构上有该能力 —— 但仅对 PC/2in1 的虚拟机厂商开放，**手机侧不开放，也不覆盖游戏辅助场景**。

出处（官方）：[restricted-permissions · ohos.permission.SET_WINDOW_TOUCH_AREAS](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions)，访问日期 2026-12-11。

### 4.7 悬浮层小结

| 方案 | 手机可用 | 可交互 | 全屏/任意位置 | 权限门槛 | 是否满足需求 |
|---|---|---|---|---|---|
| `TYPE_FLOAT` 全局悬浮窗 | ❌ 仅 PC/2in1 | ✅ | ✅ | `SYSTEM_FLOAT_WINDOW`（ACL，场景限视频/投屏） | ❌ |
| 闪控窗 `floatView` | ⚠️ 需 ACL | ✅（避让区除外） | ❌ 单窗/模板/尺寸上限 | `FLOAT_VIEW`（ACL + 场景限直播/盯盘） | ❌ |
| 闪控球 `floatingBall` | ⚠️ 需 ACL | ❌ 不能定制 UI | ❌ 贴边小球 | `USE_FLOAT_BALL`（ACL） | ❌ |
| 画中画 | ✅ | 有限 | ❌ 视频小窗 | — | ❌ |
| 应用子窗口 | ✅ | ✅ | 仅应用内 | — | ❌（盖不住别人） |
| 无障碍覆盖层 | — | — | — | 框架已废弃 | ❌ |

**结论：手机端不存在满足「全屏多控件可拖拽映射层」的公开能力。**

---

## 5. 后台运行与 BLE 连接保活（结论：可行，但必须专门设计重连）

### 5.1 长时任务类型与蓝牙

`长时任务(ArkTS)` 官方指南表 1 中，与蓝牙相关的类型：

| 参数名 | 描述 | 配置项 | 场景举例 |
|---|---|---|---|
| `BLUETOOTH_INTERACTION` | 蓝牙相关业务 | `bluetoothInteraction` | 通过蓝牙传输文件时退后台 |
| `MULTI_DEVICE_CONNECTION` | 多设备互联（API 12 起支持元服务） | `multiDeviceConnection` | 分布式业务连接、投播 |
| `DATA_TRANSFER` | 数据传输 | `dataTransfer` | 非托管形式的上传、下载 |

前置权限：**`ohos.permission.KEEP_BACKGROUND_RUNNING`**（配置方式见「声明权限」）。

### 5.2 官方对「BLE 断连导致长时任务被取消」的明确说明（关键坑位）

`continuous-task` 原文（关于 `BLUETOOTH_INTERACTION`）：

> 「如果应用仅申请了蓝牙长时任务，因设备远离等原因导致蓝牙断连，**系统将取消应用的蓝牙长时任务**。为确保蓝牙接续使用体验，在断连后的一段时间内（具体时长受系统负载影响，**最长可达十分钟**），系统允许满足如下条件的应用在恢复连接时重新保活，实现在后台长时间运行。
> 1. 主动注册长时任务暂停监听的事件以避免蓝牙断连之后长时任务被系统直接取消，可参考 `on('continuousTaskSuspend')`，这样在蓝牙断连时系统不会立即取消长时任务，而是将其标记为暂停态。
> 2. 为保证在蓝牙断连之后能及时恢复连接，在蓝牙连接之后通过 `on('connectionStateChange')` 订阅蓝牙连接状态变化的事件，断连之后通过 `startScan` 主动发起 BLE 蓝牙扫描，订阅 BLE 设备扫描结果上报 `on('BLEDeviceFind')` 事件，检测设备是否重回连接范围。
> 3. 成功扫描到设备之后，应用需要通过 `connect` 主动恢复蓝牙连接，使系统检测到蓝牙恢复连接后重新激活暂停的长时任务，实现重新保活。
> 4. 从 API 版本 26.0.0 开始，BR 蓝牙断开连接后一定时间内……可通过 `onAclStateChange` 接口感知 ACL 连接状态变化，实现重新保活。」

**这是本项目后台方案的设计依据**：不能只申请长时任务就认为万事大吉，必须实现「暂停监听 + 断连扫描 + 主动重连」三件套。

### 5.3 其他运行约束

- **申请限制**：「Stage 模型中，长时任务仅支持 UIAbility 申请」；「跨设备或跨应用仅对系统应用开放」。
- **数量限制**：API 21 起一个 UIAbility 最多同时申请 10 个长时任务；API 20 及之前仅 1 个。
- **运行限制**：「申请长时任务后，应用未执行相应的业务，系统会对应用进行管控」「应用执行的业务类型与申请的不一致，系统会对应用进行管控」「若运行长时任务的进程后台负载持续高于所申请类型的典型负载，系统会对应用进行管控」。
- **通知栏**：申请成功后通知栏显示长时任务通知；用户删除通知即自动停止长时任务。建议在 `onBackground` 生命周期里申请，避免前台出现通知。

### 5.4 代码骨架

```ts
// entry/src/main/ets/background/KeepAliveManager.ets
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { wantAgent, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';

const BG_MODE: string = 'bluetoothInteraction';

export class KeepAliveManager {
  private continuousTaskId: number | undefined = undefined;

  public async start(context: common.UIAbilityContext, bundleName: string, abilityName: string): Promise<void> {
    const info: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: bundleName, abilityName: abilityName }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent: WantAgent = await wantAgent.getWantAgent(info);
    const modes: string[] = [BG_MODE];
    try {
      const res = await backgroundTaskManager.startBackgroundRunning(context, modes, agent);
      this.continuousTaskId = res.notificationId;
      console.info(`startBackgroundRunning ok, id=${res.notificationId}`);
    } catch (err) {
      const e = err as BusinessError;
      console.error(`startBackgroundRunning failed: ${e.code}, ${e.message}`);
    }
  }

  // 关键：断连时不让系统直接取消，先转暂停态
  public registerSuspendListener(onSuspended: () => void): void {
    try {
      backgroundTaskManager.on('continuousTaskSuspend', (info: backgroundTaskManager.ContinuousTaskSuspendInfo) => {
        console.info(`continuousTaskSuspend id=${info.id}`);
        onSuspended(); // 上层立即启动「重扫描 → 重连」流程
      });
    } catch (err) {
      const e = err as BusinessError;
      console.error(`register suspend listener failed: ${e.code}, ${e.message}`);
    }
  }

  public async stop(context: common.UIAbilityContext): Promise<void> {
    try {
      if (this.continuousTaskId === undefined) {
        await backgroundTaskManager.stopBackgroundRunning(context);
      } else {
        await backgroundTaskManager.stopBackgroundRunning(context, this.continuousTaskId);
      }
    } catch (err) {
      const e = err as BusinessError;
      console.error(`stopBackgroundRunning failed: ${e.code}, ${e.message}`);
    }
  }
}
```

`module.json5` 声明：

```json5
{
  "module": {
    "requestPermissions": [
      { "name": "ohos.permission.ACCESS_BLUETOOTH" },
      { "name": "ohos.permission.KEEP_BACKGROUND_RUNNING" }
    ],
    "abilities": [
      {
        "name": "EntryAbility",
        // ...
        "backgroundModes": ["bluetoothInteraction"]
      }
    ]
  }
}
```

> ⚠️ `backgroundTaskManager.ContinuousTaskSuspendInfo` 的类型名与字段**未逐字核实**（仅从指南引用推断），落地前须对照 `@ohos.resourceschedule.backgroundTaskManager` 参考页确认 —— 见待核实清单第 4 项。

出处（官方）：[continuous-task](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/continuous-task)、[@ohos.resourceschedule.backgroundTaskManager](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-resourceschedule-backgroundtaskmanager)、[background-task-overview](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/background-task-overview)，访问日期 2026-12-11。

---

## 6. HID 外设直连与系统级键鼠映射

### 6.1 鸿蒙系统对蓝牙键鼠的原生支持（部分可核实）

可核实的官方依据：

1. **协议栈具备 HID Host + HOGP 能力**。`Connectivity Kit 简介`：
   > 「（HID 模块）提供基于人机接口协议（Human Interface Device Profile, HID）实现蓝牙设备间通信连接、无线控制和传输的能力。例如：**支持键盘、鼠标、游戏手柄等设备与主机（如手机、平板和PC）间的低延迟双向通信**。」

2. **HID 双角色定义明确**。`术语`：
   > 「HID：Human Interface Device Profile……该协议定义了 2 种角色：HID Host 和 HID Device。」
   > 「HID Host：HID 主机设备，负责接收和处理 HID Device 的输入数据，并执行对应操作。典型设备如：手机、平板等。」
   > 「HOGP：HID over GATT Profile，基于低功耗蓝牙的 GATT 协议实现的 HID 规范，将传统 HID 功能移植到 BLE 设备上复用，兼容键盘、鼠标、自拍杆等 BLE 设备的 HID 交互逻辑。」

3. **应用层可发起 HID 配对与连接**。`BR 配对设备开发指导` 示例中：
   ```ts
   let hidHost = hid.createHidHostProfile();
   hidHost.on('connectionStateChange', onHidConnectStateChange);
   connection.connectAllowedProfiles(device);
   ```

4. **`PROFILE_HID_HOST = 6`** 已在 `constant.ProfileConnectionState` 中定义，可用于查询 HID 连接状态。

**结论（可核实部分）**：鸿蒙具备完整的 HID Host 侧协议栈，系统可以接收键盘/鼠标的 HID 报告并将其转换为系统输入事件。系统设置中的配对入口属**面向用户的系统功能**，不在开发文档范围内 —— 因此「用户可在设置里配对键鼠即可用」这一句**属常识性推断，未能取得开发文档原文印证**。

**关键推论**：既然系统消费了 HID 报告，**三方应用就拿不到原始报告**（与 2.1 节结论一致）。游戏能否收到键鼠事件，取决于游戏自身是否处理 `KeyEvent` / 鼠标事件 —— 这是每个游戏的实现问题，不是平台能力问题。

出处（官方）：[connectivity-kit-intro](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/connectivity-kit-intro)、[terminology](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/terminology)、[br-pair-device-development-guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/br-pair-device-development-guide)、[js-apis-bluetooth-constant](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-constant)，访问日期 2026-12-11。

### 6.2 系统级「键鼠映射 / 游戏助手」能力

**未能核实。** 检索范围与结果：

- 知识库内检索「游戏键鼠映射」「游戏空间」「游戏助手」「game buddy」等关键词，**未命中任何面向第三方或系统级的键鼠映射能力文档**；
- 唯一相关的是 `受限开放权限` 中的 **`ohos.permission.ACCESS_GAME_BUDDY_SERVICE`**（游戏伴随服务，API 26 起）：
  > 「允许应用访问游戏伴随服务。获取该权限后，应用可使用游戏伴随服务提供的接口，**比如获取正在运行的游戏应用截图、获取游戏应用前后台状态等**。可申请特殊场景：应用提供游戏 AI 陪玩类功能，需要在用户玩游戏时通过分析游戏应用截图来为用户提供辅助建议。**本地安装应用不允许申请此权限。**」
  - 该能力是「读截图 + 读前后台状态」，**不含注入**，也**不含键鼠映射**；且本地安装无法申请。
- 另有 `ohos.permission.vehicle.MMA_SPATIALACTION`（车机隔空手势），与本议题无关。

**结论：官方公开文档中不存在「系统级键鼠映射」的可申请能力；是否存在仅面向华为自家应用（游戏中心/游戏空间）的私有实现，属未公开信息，无法核实。**

出处（官方）：[restricted-permissions](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions)，访问日期 2026-12-11。

---

## 7. 备选技术路线

### 路线 A：纯「外设配置工具」（推荐，零合规风险）

**形态**：App 只做 BLE 连接 + 配置下发（灵敏度/DPI/宏/灯效/固件升级/按键重定义写入设备本地），把「映射与注入」交给系统或其它生态。

- **能完整复刻的部分**：外设发现/配对/连接/断连、配置页、按游戏保存配置（本地 + 云同步）、宏编辑与下发、固件 OTA、电量/RSSI 显示
- **不能复刻的部分**：屏幕映射控件层、跨应用注入
- **用户操作成本**：低（配对一次即可），但**无法在鸿蒙手机上玩游戏时真正"用键盘鼠标操作"**
- **工作量**：约原 App 的 25%~35%（BLE 层几乎 1:1 平移，砍掉注入引擎与悬浮层）
- **风险**：无政策风险；但产品价值大幅缩水 —— 用户会问"这和厂商官方 App 有什么区别"

### 路线 B：仅 PC/2in1 平台的完整方案（技术上唯一可能闭环）

**形态**：目标设备限定为 HarmonyOS PC / 2in1（如 MateBook 系列鸿蒙版），在此平台上：

- 悬浮层：`WindowType.TYPE_FLOAT` + `SYSTEM_FLOAT_WINDOW`（**ACL 审批 + 场景限多人视频通话/屏幕共享**）
- 注入：`inputEventClient.createTouchController()` + `CONTROL_DEVICE`（**ACL + manual_settings + 场景限远程登录被控端/智能体**）
- BLE：完整可用
- 后台：长时任务可用

- **可行性**：技术上闭环
- **致命限制**：两个 ACL 权限的申请场景**都不包含 "游戏键鼠映射"**。按 `restricted-permissions` 原文：「应用上架时华为将校验应用是否严格按照申请场景合规使用该权限。若存在违规使用，将驳回应用上架申请；情节严重者，将撤销该受限权限的使用授权」
- **用户操作成本**：极高（需在设置中手动开启权限 + 权限本身需审批）
- **工作量**：最高（悬浮层 + 注入 + BLE + 配置全部自研）
- **风险**：**极高**（上架被驳回概率大）

### 路线 C：无障碍"模拟点击"受限实现（已被官方关闭）

- 原设想：用无障碍服务 `performAction('click')` / `injectGesture` 做有限注入
- **实际结论：不可行**。`AccessibilityExtensionAbility` 自 API 12 废弃且无替代接口；`injectGesture` / `injectGestureSync` / `performAction` / `GesturePath` 全部废弃
- **且即便可用，也不满足需求**：`performAction` 是「节点动作」，需要先 `findElement` 拿到无障碍节点；全屏 OpenGL/自绘游戏画面**没有可枚举的无障碍节点**，无法定位到任意屏幕坐标

### 路线 D：设备侧解决 —— 让外设直接冒充系统 HID 设备（硬件路线，非 App 路线）

**形态**：不再由 App 做映射，而是让 HandJoy 固件以标准 BLE HID（HOGP）设备身份被鸿蒙系统直接配对，按键作为系统键盘事件投递给游戏；映射逻辑前置到外设固件，或由用户在 PC 侧工具配置。

- **可行性**：平台侧完全支持（系统具备 HID Host + HOGP）
- **限制**：一是需要外设固件改造（不是 App 能做的）；二是**游戏是否响应键盘事件取决于游戏本身**（很多手游不处理键盘）；三是「键盘 → 触摸」的映射依然无法在系统内完成
- **工作量**：App 侧极小（几乎为零），但需要硬件团队配合

### 路线 E：跨端引导 —— 引导用户到 PC/模拟器/云游戏

**形态**：App 只做「设备管理与配置」，同时在 App 内引导用户在鸿蒙 PC 或云游戏/投屏方案上游玩。

- **可行性**：商业上可行，工程上就是把路线 A 做好
- **用户操作成本**：中（要换设备/换玩法）
- **工作量**：低
- **风险**：低；但**用户价值主张从"手游键鼠映射"变成"外设管家"**

### 7.1 路线横向对比

| 维度 | A 配置工具 | B PC/2in1 全功能 | C 无障碍注入 | D 外设侧 HID | E 跨端引导 |
|---|---|---|---|---|---|
| 技术上能闭环吗 | 部分（缺映射） | ✅ 能 | ❌ 不能 | 部分（缺映射） | 部分 |
| 手机可用 | ✅ | ❌ | ❌ | ✅ | ✅ |
| 权限可行性 | ✅ 无门槛 | ❌ 两个 ACL 场景均不符 | ❌ 框架废弃 | ✅ | ✅ |
| 上架风险 | 低 | **高** | — | 低 | 低 |
| 工作量（相对原 App） | 25~35% | 90~110% | — | 5% | 30% |
| 用户操作成本 | 低 | 高 | — | 低 | 中 |
| 产品价值 | 低 | 高但拿不到 | — | 中 | 中 |

---

## 8. 推荐方案 A/B/C 比较表

> 综合前 7 节结论，给出三条可落地的推荐路线（编号与第 7 节不完全对应，按推荐优先级排序）。

| 维度 | **方案 A：外设配置工具（BLE + 宏 + 固件）** | **方案 B：PC/2in1 专属全功能映射** | **方案 C：闪控窗轻量辅助面板** |
|---|---|---|---|
| 一句话定位 | 把原 App 的「配置编辑与保存」独立成产品，砍掉映射与注入 | 只做鸿蒙 PC/2in1，尝试走 ACL 拿全套权限 | 用 `floatView` 做一个跨应用小面板，只做状态显示/配置快捷操作 |
| 核心 API | `ble.*`（GATT Client）、`access.*` | `ble.*` + `window.createWindow(TYPE_FLOAT)` + `inputEventClient.*` | `ble.*` + `floatView.*` |
| 必需权限 | `ACCESS_BLUETOOTH`、`KEEP_BACKGROUND_RUNNING`、（可选）`PERSISTENT_BLUETOOTH_PEERS_MAC` | 上述 + `SYSTEM_FLOAT_WINDOW` + `CONTROL_DEVICE`（**均需 ACL 审批**） | `ACCESS_BLUETOOTH` + `FLOAT_VIEW`（**ACL 审批**） |
| 权限可得性 | ✅ 全部为 normal/开放权限，本地安装仅供声明 | ❌ 两个权限的场景描述均不含游戏映射 | ⚠️ `FLOAT_VIEW` 场景为游戏直播/金融盯盘，映射属边缘 |
| 手机支持 | ✅ | ❌ 仅 PC/2in1 | ✅（API 26 起） |
| 映射控件层 | ❌ 无 | ✅ 可自绘（`TYPE_FLOAT` 允许自定义 UI） | ❌ 单窗 + 模板 + 尺寸上限 + 避让区手势失效 |
| 触摸注入 | ❌ 无 | ⚠️ 仅 PC/2in1 可用 | ❌ 无（与方案 A 同） |
| 后台保活 | ✅ `bluetoothInteraction` + 断连恢复 | ✅ 同左 | ✅ 同左 |
| 工作量（人日估算，不含逆向） | **20~30** | **60~80** | **25~35** |
| 用户操作成本 | 低：配对一次 + 每次游戏前后手动切换配置 | 高：需装机后到设置里手工开权限；且需鸿蒙 PC 设备 | 中：需装 App + 申请权限 + 每次从后台唤起面板 |
| 合规/上架风险 | **低**：权限与场景天然匹配 | **极高**：ACL 场景不符将被驳回甚至撤销授权 | **中高**：`FLOAT_VIEW` 审批场景不符，有被驳回风险 |
| 技术不确定性 | 低 | 中（ACL 审批为不可控外部依赖） | 中（`floatView` 为 API 26 新能力，真机覆盖率待验证） |
| 建议 | ✅ **主推** | ⚠️ 仅在明确拿到华为书面许可后启动 | ⚠️ 可作为方案 A 的增值模块试点 |

### 8.1 落地建议（结论先行）

1. **不要按原 Android App 的形态做鸿蒙版**。核心闭环（映射 + 跨应用注入）在鸿蒙手机上是平台级关闭的，任何工期投入都会打水漂。
2. **按方案 A 立项**：把「BLE 外设连接与配置」做到极致（这是能 100% 复刻且官方支持的部分），把「映射」明确定义为**不在鸿蒙端提供**，并在产品文案上说清楚 —— 这比做一个「装了不能用」的功能更负责。
3. **方案 B 先做技术预研、不做排期**：ACL 审批结果不可控，且两个权限的场景描述与产品形态明显不符，不要把它当作主线。
4. **优先和 HandJoy 硬件团队对齐路线 D**：让外设以标准 HOGP 身份被鸿蒙原生识别，是唯一能"不改平台规则就让键鼠进入游戏"的方向，App 侧成本极低。
5. **保留跨端叙事**（路线 E）：鸿蒙手机做「配置 + 设备管理 + 社区」，PC/云游戏侧做「真正能玩」。

---

## 9. 待核实清单（诚实边界）

按 R1「不知道就是不知道」原则，以下事项**在本次调研中未能取得官方一手证据**，落地前必须补验：

| # | 待核实事项 | 已检索范围 | 建议验证方式 |
|---|---|---|---|
| 1 | 是否存在公开的 BLE **连接参数**控制接口（connection interval / latency / timeout，对应 Android `requestConnectionPriority`） | 知识库检索「连接参数 / interval / MTU / 吞吐」；已确认 `GattSetting` 只有 `autoConnect` 与 `transport` | 通读 `@ohos.bluetooth.ble` 全页 + 查 `BleScanner` / `GattClientDevice` 全部方法 |
| 2 | `AccessibilityExtensionAbility` 与 `ExtensionAbility 概述` 的**文档矛盾**（前者称已废弃无替代，后者称三方可实现） | 两处官方页面均已定位并对比 | ① DevEco Studio 是否仍可创建 Accessibility 类型 Extension Ability 模板；② 真机安装后「设置 > 辅助功能」是否列出该服务；③ 提 Huawei 工单确认 |
| 3 | 三方应用是否有任何途径访问 `/dev/uinput` 或等效底层注入 | 知识库检索 `uinput` / 注入 / DDK；仅命中调试 CLI 与 C API 权限模型 | 检视 `applications_capabilities` 权限清单全表；查 `External Device Driver Kit` 是否有 input 子系统 DDK |
| 4 | `backgroundTaskManager.on('continuousTaskSuspend')` 的**回调类型名与字段**（本文写作 `ContinuousTaskSuspendInfo`，未逐字核实） | 仅从 `continuous-task` 指南的引用推断 | 对照 `@ohos.resourceschedule.backgroundTaskManager` 参考页 `on('continuousTaskSuspend')` 条目 |
| 5 | `FloatViewLimits.maxSize` 的**具体像素上限**（决定闪控窗能否装下映射面板） | `js-apis-floatview` 只给出结构体，未给数值 | 真机调用 `floatView.getFloatViewLimits()` 打印 |
| 6 | 用户能否在系统设置中直接配对蓝牙键鼠（面向用户的系统功能） | 开发文档只证明协议栈具备 HID Host 能力，未描述设置入口 | 真机操作验证 / 华为消费者支持页 |
| 7 | 鸿蒙是否存在华为私有的系统级「游戏键鼠映射 / 游戏空间」实现 | 知识库检索「游戏键鼠映射/游戏空间/游戏助手/game buddy」；仅命中 `ACCESS_GAME_BUDDY_SERVICE`（读截图+前后台，不含注入） | 华为游戏中心 App 实机体验；或向华为确认是否属未公开能力 |
| 8 | `ACCESS_EXTENSIONAL_DEVICE_DRIVER` / `ACCESS_DDK_HID` 路径能否让三方 App 接管 USB/BLE HID 外设数据 | 仅确认两者均「当前仅 PC/2in1 设备应用可申请」，且需配套驱动服务端上架 | 通读 `External Device Driver Kit` 开发指导 + `ACCESS_DDK_DRIVERS` 申请指南 |

---

## 10. 参考文档清单（全部为官方来源，访问日期 2026-12-11）

### 10.1 Connectivity Kit（蓝牙）

| # | 文档 | URL | 性质 |
|---|---|---|---|
| 1 | @ohos.bluetooth.ble (蓝牙ble模块) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-ble | 官方 API 参考 |
| 2 | @ohos.bluetooth.hid (蓝牙hid模块) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-hid | 官方 API 参考 |
| 3 | @ohos.bluetooth.connection (蓝牙connection模块) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-connection | 官方 API 参考 |
| 4 | @ohos.bluetooth.constant (蓝牙constant模块) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-constant | 官方 API 参考 |
| 5 | @ohos.bluetooth.baseProfile (蓝牙baseProfile模块) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bluetooth-baseprofile | 官方 API 参考 |
| 6 | GATT 开发指导 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/gatt-development-guide | 官方开发指南 |
| 7 | BLE 开发指导 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ble-development-guide | 官方开发指南 |
| 8 | 蓝牙低功耗（BLE）最佳实践 | https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-bluetooth-low-energy | 官方最佳实践 |
| 9 | BR 配对设备开发指导 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/br-pair-device-development-guide | 官方开发指南 |
| 10 | Connectivity Kit 简介 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/connectivity-kit-intro | 官方 Kit 简介 |
| 11 | 术语（HID / HID Host / HID Device / HOGP） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/terminology | 官方术语表 |
| 12 | Connectivity Kit FAQ（MTU 协商示例） | https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/connectivity-kit-troubleshooting-0001 | 官方 FAQ |
| 13 | Connectivity Kit FAQ（HCI 关键字） | https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/connectivity-kit-troubleshooting-0004 | 官方 FAQ |
| 14 | BLE 扫描示例 FAQ | https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/connectivity-kit-faq-0004 | 官方 FAQ |

### 10.2 Accessibility Kit（无障碍）

| # | 文档 | URL | 性质 |
|---|---|---|---|
| 15 | @ohos.application.AccessibilityExtensionAbility | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-application-accessibilityextensionability | 官方 API 参考（**含废弃声明**） |
| 16 | AccessibilityExtensionContext | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-inner-application-accessibilityextensioncontext | 官方 API 参考（**含 injectGesture/performAction 废弃声明**） |
| 17 | @ohos.accessibility.GesturePath | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-accessibility-gesturepath | 官方 API 参考 |
| 18 | @ohos.accessibility.GesturePoint | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-accessibility-gesturepoint | 官方 API 参考 |
| 19 | @ohos.accessibility | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-accessibility | 官方 API 参考 |
| 20 | Accessibility Kit（指南目录） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/accessibility-kit | 官方指南目录 |
| 21 | ExtensionAbility 概述 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/extensionability-overview | 官方概述（**与 #15 存在矛盾**） |
| 22 | 添加 ExtensionAbility（IDE 指导） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-hmos-add-new-ability | 官方开发指导 |

### 10.3 Input Kit（输入）

| # | 文档 | URL | 性质 |
|---|---|---|---|
| 23 | @ohos.multimodalInput.inputEventClient (输入事件注入) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-inputeventclient | 官方 API 参考 |
| 24 | oh_input_manager.h (C API) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/capi-oh-input-manager-h | 官方 C API 参考 |
| 25 | Input Kit 术语（注入 / 拦截 / 权限模型） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/input-kit-glossary | 官方术语表 |
| 26 | 使用 WindowManager 管理多模输入事件（C/C++） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/native-window-event-filter | 官方开发指南 |
| 27 | 输入事件拦截开发指导 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/interceptor-guidelines | 官方开发指南 |
| 28 | @ohos.multimodalInput.inputConsumer (全局快捷键) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-inputconsumer | 官方 API 参考 |
| 29 | @ohos.multimodalInput.keyEvent | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-keyevent | 官方 API 参考 |
| 30 | @ohos.multimodalInput.mouseEvent | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-mouseevent | 官方 API 参考 |
| 31 | @ohos.multimodalInput.touchEvent | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-touchevent | 官方 API 参考 |
| 32 | uinput 调试工具 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/uinput | 官方调试指导 |
| 33 | UITest 指导（uiInput 注入） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/uitest-guidelines | 官方测试指导 |
| 34 | hdc 工具 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/hdc | 官方工具文档 |

### 10.4 ArkUI / Window（窗口与悬浮）

| # | 文档 | URL | 性质 |
|---|---|---|---|
| 35 | 全局悬浮窗开发指导 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/global-floating-window-guide | 官方开发指南 |
| 36 | @ohos.window (window 接口，含 createWindow) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/arkts-apis-window-f | 官方 API 参考 |
| 37 | interface (window) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/arkts-apis-window-window | 官方 API 参考 |
| 38 | 窗口类型开发概述 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-type-overview | 官方开发指南 |
| 39 | 窗口术语 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-terminology | 官方术语表 |
| 40 | 窗口日志 FAQ（窗口类型取值说明） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/window-log-faqs | 官方 FAQ |
| 41 | @ohos.window.floatView (闪控窗) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-floatview | 官方 API 参考 |
| 42 | 闪控窗开发指导 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/float-view-guide | 官方开发指南 |
| 43 | @ohos.window.floatingBall (闪控球窗口) | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-floatingball | 官方 API 参考 |
| 44 | 闪控球开发指导 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/floatingball-guide | 官方开发指南 |

### 10.5 Background Tasks Kit（后台）

| # | 文档 | URL | 性质 |
|---|---|---|---|
| 45 | 长时任务(ArkTS) | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/continuous-task | 官方开发指南 |
| 46 | @ohos.resourceschedule.backgroundTaskManager | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-resourceschedule-backgroundtaskmanager | 官方 API 参考 |
| 47 | 后台任务概述 | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/background-task-overview | 官方概述 |
| 48 | 后台任务错误码 | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/errorcode-backgroundtaskmgr | 官方错误码 |

### 10.6 权限（Permission）

| # | 文档 | URL | 性质 |
|---|---|---|---|
| 49 | 受限开放权限（ACL） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/restricted-permissions | 官方权限清单（**核心依据**） |
| 50 | 开放权限（system_grant） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/permissions-for-all | 官方权限清单 |
| 51 | 开放权限（user_grant） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/permissions-for-all-user | 官方权限清单 |
| 52 | 应用权限管理概述（APL 级别） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/app-permission-mgmt-overview | 官方概述 |
| 53 | 申请使用受限权限（ACL） | https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/declare-permissions-in-acl | 官方开发指导 |

---

## 11. 附录：本文所有关键权限速查表

| 权限名 | 权限级别 | 授权方式 | 支持设备 | 起始版本 | 场景限制 | 本文用途 |
|---|---|---|---|---|---|---|
| `ohos.permission.ACCESS_BLUETOOTH` | normal | user_grant | 全设备 | — | 无 | BLE 一切操作 |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | 开放 | system_grant | 全设备 | — | 无 | 长时任务 |
| `ohos.permission.PERSISTENT_BLUETOOTH_PEERS_MAC` | system_basic | system_grant | — | 16 | 智能家居/穿戴/出行绑定 | 固定虚拟 MAC |
| `ohos.permission.SYSTEM_FLOAT_WINDOW` | system_basic | system_grant | **仅 PC/2in1** | 7 | 多人视频通话、屏幕共享 | `TYPE_FLOAT` 全局悬浮窗 |
| `ohos.permission.FLOAT_VIEW` | system_basic | **user_grant** | Phone/PC/Tablet | **26.0.0** | 游戏直播、金融盯盘 | 闪控窗 |
| `ohos.permission.USE_FLOAT_BALL` | system_basic | system_grant | Phone/PC/Tablet | 20 | 搜索/账单/比价/抢单/翻译/盯盘 | 闪控球 |
| `ohos.permission.CONTROL_DEVICE` | system_basic | **manual_settings** | **仅 PC/2in1** | **26.0.0** | 远程登录被控端、智能体辅助操控 | 输入事件注入 |
| `ohos.permission.INJECT_INPUT_EVENT` | system_core（系统侧） | — | — | — | — | 系统侧注入（三方不可得） |
| `ohos.permission.INTERCEPT_INPUT_EVENT` | system_basic | system_grant | General（API 26 起全设备） | 11 | 云桌面/远程登录客户端 | 拦截输入事件 |
| `ohos.permission.INPUT_MONITORING` | system_basic | system_grant | — | 7 | 录屏/共享桌面（**本地安装不允许申请**） | 监听输入事件 |
| `ohos.permission.HOOK_KEY_EVENT` | system_basic | **manual_settings** | PC/2in1 / Tablet | 21 | 证券交易、网银密码控件 | 拦截键盘输入 |
| `ohos.permission.SET_WINDOW_TOUCH_AREAS` | system_basic | system_grant | **仅 PC/2in1** | 26.0.0 | 虚拟机厂商 | 窗口热区 + 非热区透传 |
| `ohos.permission.ACCESS_GAME_BUDDY_SERVICE` | system_basic | system_grant | 全设备 | 26.0.0 | 游戏 AI 陪玩（**本地安装不允许申请**） | 游戏截图/前后台状态 |
| `ohos.permission.ACCESS_DDK_HID` | system_basic | system_grant | **仅 PC/2in1** | 11 | HID 外设扩展驱动 | HID DDK |

---

## 12. 变更与复核记录

| 日期 | 版本 | 变更 | 复核 |
|---|---|---|---|
| 2026-12-11 | v1.0 | 初稿，基于官方文档知识库 + 官方 API 参考逐条核实 | **本文档为 L2 级技术结论（改变架构决策），尚未由独立子代理/第二人复核**；9 项待核实清单需在立项前补验 |

> **给下游读者的提示**：第 9 节「待核实清单」中的 8 项若全部或部分被推翻，结论不会改变（核心矛盾在「注入」与「悬浮层」两条硬约束上，均有官方明文），但会影响备选方案的细节设计。建议立项评审时把第 9 节作为风险登记表逐项跟踪。
