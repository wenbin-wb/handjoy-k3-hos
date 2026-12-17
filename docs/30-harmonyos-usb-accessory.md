# 30 · 鸿蒙 USB Accessory（幽眼）调研：API、权限、读写与热插拔

- 日期：2026-12-17（Asia/Singapore）
- 作者：只读子代理 r8-usbapi。**只新建本文件**；未改代码/其它文档，未 commit/push，未连设备。
- 目标工程：`handjoy-k3-hos` main 工作树；`targetSdkVersion 26.0.0`、`compatibleSdkVersion 26.0.0`、`runtimeOS HarmonyOS`（`build-profile.json5:6-8`）；模块 deviceTypes = `phone` / `tablet`（`entry/src/main/module.json5:7-9`）。
- 主题：为鸿蒙 App 新增「幽眼」（Android USB Accessory / AOA）支持做前置调研。
- 信源：本机 API 26 SDK 的 d.ts（**一手**，主证据）；OpenHarmony 官方文档 GitHub 镜像 master（**一手**，2026-12-17 拉取）；华为 HarmonyOS 开发者文档（**一手**，2026-12-17 用浏览器渲染后读取，页面标注更新时间 2026-12-08 16:50）；本仓库 `re/android/jadx/sources/` 的安卓反编译源码（**一手**，仅作对照）。**未采用任何二手来源**。
- 检索限制：本会话 `web_search` 返回 HTTP 401、magpie 搜索未配置；只按已知官方 URL 直取 + Chrome 渲染华为 SPA 页，**没有做关键词检索**，故「没找到」≠「不存在」。
- 与 `docs/26-ios-only-protocol-review.md` 的关系：docs/26 已判 Android USB 侧 E3E3 帧来自 `z1.akf` / `z1.ajq`；本文只补**鸿蒙 host 侧 Accessory 通道**，不重复协议结论、不改其判断。

**路径别名**（下文引用均以本机为准）

| 别名 | 实际路径 |
|---|---|
| `SDK` | `/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony` |
| `U` | `SDK/ets/api/@ohos.usbManager.d.ts`（1517 行） |
| `FS` | `SDK/ets/api/@ohos.file.fs.d.ts`（6126 行） |
| `CE` | `SDK/ets/api/@ohos.commonEventManager.d.ts`（2191 行） |
| `BSK` | `SDK/ets/kits/@kit.BasicServicesKit.d.ts` |
| `CFK` | `SDK/ets/kits/@kit.CoreFileKit.d.ts` |
| `PERM` | `SDK/toolchains/lib/PermissionDefinitions.json` |

---

## 0. 结论先行

| # | 问题 | 结论 | 关键证据 |
|---|---|---|---|
| 1 | 鸿蒙有 USB Accessory 的公开 API 吗？ | **有，API 14 起 6 个函数**：`getAccessoryList` / `hasAccessoryRight` / `requestAccessoryRight` / `cancelAccessoryRight` / `openAccessory` / `closeAccessory`；全在 `usbManager`（`@kit.BasicServicesKit` 导出） | `U:461,486,508,521,547,567`；`BSK:43,62` |
| 2 | 本工程 API 26 能用吗？ | **能**：六个接口 `@since 14`，无 `@deprecated`、无 `@systemapi`、无 `@permission`；华为页各接口徽标 = `Phone14+ / Tablet14+ / PC/2in114+ / TV19+ / Car26.0.1+` | `U:459,484,506,519,545,565`；华为参考页（见 §8 链接） |
| 3 | 要声明 `ohos.permission.USB_PERMISSION` 或其它权限吗？ | **不要，module.json5 无需新增任何 `requestPermissions`**。该权限名在 SDK 权限定义里**不存在**；六个接口的 d.ts 没有 `@permission`，华为参考页也无「需要权限」节 | `U` 全文件 grep `@permission` 无输出；`permissions.d.ts` / `PERM` grep `USB_PERMISSION` 无输出；华为页 innerText 无 `ohos.permission` |
| 4 | 那怎么授权？ | `hasAccessoryRight(acc)` 预检（不弹窗）→ 没有权限就 `await requestAccessoryRight(acc)`，**它会触发系统弹窗请求用户授权**（系统接口 `addAccessoryRight` 的文档明说「requestAccessoryRight 会触发弹窗，addAccessoryRight 不会」）→ **`true` 才可 `openAccessory`** | `U:461,486,547`；OpenHarmony 系统 API 文档 `addAccessoryRight` 节（`js-apis-usbManager-sys.md:703`） |
| 5 | `requestAccessoryRight` 的返回/拒绝/超时？ | 返回 `Promise<boolean>`：**`true`=权限申请成功，`false`=失败/未授予**。@throws 只有 `401 / 801（18+）/ 14400004 / 14400005 / 14401001`，**没有「用户拒绝」专用异常码**。**用户点拒绝/取消/弹窗超时分别返回什么，官方文档没写，属未核实** | `U:462-486`；华为页 requestAccessoryRight 节 |
| 6 | `openAccessory` 后怎么读写？ | `handle = openAccessory(acc)` → `handle.accessoryFd`（正整数）→ **Core File Kit 的 `fileIo.read(fd, ArrayBuffer, opts?)` / `fileIo.write(fd, ArrayBuffer｜string, opts?)`**。官方示例**直接把 `accessoryFd` 传进去，不需要 `dup`** | `U:523-524,1063-1071`；华为 openAccessory 节 + 官方示例 |
| 7 | 怎么关？ | **只调 `usbManager.closeAccessory(handle)`**（官方：「使用完后需要调用 closeAccessory 接口关闭文件描述符」；d.ts：「Closes the accessory file descriptor」）。**不要再对同一个 fd 调 `fileIo.closeSync/close`**（文档没说可以，且有双重关闭风险） | `U:548-549,567`；华为 openAccessory/closeAccessory 节 |
| 8 | 能用 `bulkTransfer` / `usbSubmitTransfer` / 中断传输来收发 accessory 吗？ | **不能**。它们要 `USBDevicePipe`（`getDevices`→`requestRight`→`connectDevice`→`claimInterface` 的 host 设备路径）和 `USBEndpoint`；accessory 只有 `accessoryFd` 这条 fd 通道，文档未提供任何 accessory 批量/中断 API | `U:387`（bulk 参数是 pipe）、`U:1331` + `U:1237`（devPipe）、`U:523-524` |
| 9 | 有 accessory 热插拔事件吗？ | **`usbManager` 没有 on/off，也没有 accessory 事件**（`U` grep `function on`/`function off`/`event` 无输出）。可用 `commonEventManager.Support.COMMON_EVENT_USB_ACCESSORY_ATTACHED` / `_DETACHED`（API 9，订阅者**无需权限**）；但**动态订阅在后台收不到**，回前台最多补发前 30s → **回前台必须主动 `getAccessoryList()` 重新对账**，并做前台轮询兜底 | `U` 无事件；`CE:1606,1613`；OpenHarmony 公共事件文档 |
| 10 | 异步循环读可行吗？`read` 阻塞吗？返回 0 是什么？ | 语法上可行：`while (!stop) await fileIo.read(fd, ab, {length})`。**官方未说明 accessory fd 的 read 是否阻塞、0 是 EOF 还是「暂时没数据」、offset 如何处理** → 必须按「可重试 + 退避」防忙等，并真机测。**`readSync` 是同步阻塞，禁止在 UI 线程用** | `FS:2637-2665,2716-2745`；华为页无相关说明（未核实项） |
| 11 | 手机/平板普遍支持吗？模拟器呢？ | 华为页把六个接口的**手机/平板最低版本标成 14+**（即 API 能力上手机/平板支持）；**具体机型 OTG/供电、幽眼枚举、模拟器 USB Host/AOA 均未核实**，本机无设备无 OTG，端到端 **未验证** | 华为页设备徽标 |
| 12 | 现在能直接照做吗？ | API 面可行、权限模型干净；**真正风险是未验证项**：真机 AOA 枚举、`requestAccessoryRight` 弹窗拒绝/超时、`fileIo.read` 阻塞与 0 语义、切游戏/后台期间能否继续读、幽眼 descriptors 是否能识别。**先做 §7 真机 spike，不要只凭本文宣称可用** | 本文 §7 |

**给 Lead 的最短路径**（细节/依据见后文）：

```text
getAccessoryList()                 // 无配件按文档抛 14400004（返回空列表也要兜底）；有→list[0]
  → hasAccessoryRight(acc) ?       // 不弹窗；true 直接用
      : await requestAccessoryRight(acc)   // 弹窗；true 才继续；false 即未授权
  → handle = openAccessory(acc)    // 失败看 14400001/14400004/14401001/14401002/14401003
  → fd = handle.accessoryFd
  → while (!stop) await fileIo.read(fd, new ArrayBuffer(4096), { length: 4096 })
  → await fileIo.write(fd, exactFrameArrayBuffer)     // 整帧串行
  → usbManager.closeAccessory(handle)                 // 唯一关闭方式
```

---

## 1. API 清单（本机 SDK d.ts）

### 1.1 import 与命名空间

```ts
import { usbManager } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
```

- `BSK:43` `import usbManager from '@ohos.usbManager'`，`BSK:62` 再导出 `usbManager` → **写 `import { usbManager } from '@kit.BasicServicesKit'`**（华为页「导入模块」同一写法）。
- `CFK:26,35` 把 `@ohos.file.fs` 的默认导出（模块内名 `fileIo`，`FS:6126` `export default fileIo`）以 `fileIo` 导出 → **写 `import { fileIo } from '@kit.CoreFileKit'`**，类型用 `fileIo.ReadOptions` / `fileIo.WriteOptions`。
- 六个接口都在 `declare namespace usbManager`（`U:39`）里；syscap 均为 `SystemCapability.USB.USBManager`（每个接口注释）。模块自 API 9 起（`U:36-39`）；Accessory 接口 **`@since 14`**。
- 参数类型 `usbManager.USBAccessory` / `usbManager.USBAccessoryHandle` 必须来自 `getAccessoryList()` / `openAccessory()`，**不要自己构造对象**（文档明确要求「通过 getAccessoryList 获取」；否则 14401001）。

### 1.2 六个接口

| 接口（签名） | since | 同步/异步 | 返回 | d.ts 错误码 | 语义 / 备注 | 行 |
|---|---|---|---|---|---|---|
| `hasAccessoryRight(accessory: USBAccessory): boolean` | 14 | 同步 | `true`=有权访问，`false`=无权 | 401, 801(18+), 14400004, 14400005, 14401001 | 只查，不弹窗。**Open 前先预检** | `U:438-461` |
| `requestAccessoryRight(accessory: USBAccessory): Promise<boolean>` | 14 | Promise | `true`=权限申请成功，`false`=失败 | 401, 801(18+), 14400004, 14400005, 14401001 | **触发系统弹窗**请求用户授权；**成功(true)后才可 open** | `U:462-486` |
| `cancelAccessoryRight(accessory: USBAccessory): void` | 14 | 同步 | — | 401, 801(18+), 14400004, 14400005, 14401001 | 取消**当前应用**对该配件的访问权限 | `U:487-508` |
| `getAccessoryList(): Array<Readonly<USBAccessory>>` | 14 | 同步 | 只读列表；**d.ts：当前列表只包含 1 个** | 801(18+), 14400004 | 无配件按文档**抛 14400004**（返回空列表也要兜底）。枚举入口 | `U:509-521` |
| `openAccessory(accessory: USBAccessory): USBAccessoryHandle` | 14 | 同步 | 句柄（含 `accessoryFd`） | 401, 801(18+), **14400001**, 14400004, 14401001, **14401002**, **14401003** | 打开配件 fd；**调用前须已 `requestAccessoryRight` 成功**；用完 `closeAccessory` | `U:522-547` |
| `closeAccessory(accessoryHandle: USBAccessoryHandle): void` | 14 | 同步 | — | 401, 801(18+), 14400004 | 「Closes the accessory file descriptor」；**唯一的关闭方式** | `U:548-567` |

要点：

- **只有 `requestAccessoryRight` 是 Promise 接口**；`hasAccessoryRight` / `getAccessoryList` / `openAccessory` / `cancelAccessoryRight` / `closeAccessory` 都是同步调用（也要 try/catch，它们会抛 `BusinessError`）。
- 华为页对 `openAccessory` 的原文：「**调用前需先调用 usbManager.requestAccessoryRight 请求访问配件权限，权限申请成功（返回 true）后方可调用本接口打开配件。**」以及「使用完后需要调用 closeAccessory 接口关闭文件描述符」。
- **`801` 在 d.ts 标 `[since 18]`**（`U:452,477,499,514,536,560`），华为页也写「适用版本：18+」：API 14–17 的文档不保证抛它；本工程 API 26 会碰到。含义是「Capability not supported」（设备/能力不支持）。
- `openAccessory` 的 **14400001 错误信息写的是** "Access right denied. Call **requestRight** to get the **USBDevicePipe** access right first."（`U:537`）。这句文案仍是 host 设备通道（`requestRight` / `USBDevicePipe`）的措辞，疑似沿用旧文案；**USBAccessory 路径的权限接口是 `requestAccessoryRight`，不是 `requestRight`**（`requestRight` 收 `deviceName: string`，`U:111`，和 USBAccessory 无关）。不要照字面去调 `requestRight`。
- 「使用说明」里 `USBDevicePipe` 的三步（getDevices → requestRight → connectDevice）**只适用于 USBDevicePipe 参数接口**（`U:25-37`），**不适用于**这六个 accessory 接口。

### 1.3 数据结构

`USBAccessory`（`@since 14`，`U:1014-1056`；全部字段 `string`，非可选、非 readonly —— 但 `getAccessoryList()` 返回的是 `Readonly<USBAccessory>`）：

| 字段 | 行 | 说明 |
|---|---|---|
| `manufacturer: string` | `U:1027` | 配件厂商 |
| `product: string` | `U:1034` | 配件产品类型 |
| `description: string` | `U:1041` | 配件描述 |
| `version: string` | `U:1048` | 配件版本 |
| `serialNumber: string` | `U:1055` | 配件 SN |

- **没有 `vendorId` / `productId` / `model` / `uri`**（对照 Android `UsbAccessory` 有 `getModel()`，见 `z1/ajn.java:98`）。鸿蒙只能拿这 5 个字符串来辨认；**不要假设幽眼的 manufacturer/product 具体值**（本机无设备，未核实）。
- Android 原版只 `getModel()` 打日志、直接取 `accessoryList[0]`、不做过滤（`z1/ajp.java:37-43`、`z1/ajn.java:98`）。鸿蒙侧建议：**先不按字符串过滤**，日志打印全部字段 + `JSON.stringify`，真机抓到真实值后再决定是否匹配；文档说当前只有一个配件。

`USBAccessoryHandle`（`@since 14`，`U:1057-1071`）：

| 字段 | 行 | 说明 |
|---|---|---|
| `accessoryFd: number` | `U:1070` | 配件文件描述符；**合法值是正整数**（`U:1065`） |

### 1.4 `@since 14` 在 API 26 上

- `14 ≤ 26`，接口无 `@deprecated`、无 `@systemapi`；本工程 `compatibleSdkVersion 26.0.0`，可直接调，无需版本判断。
- 华为页每个接口标题下的徽标：**Phone14+ / PC/2in114+ / Tablet14+ / TV19+ / Car26.0.1+**（六个接口相同；TV 要 19+、车 26.0.1+）。手机/平板从 API 14 起；本工程 `deviceTypes: phone, tablet` 在支持范围内。
- 这仅是**系统 API 能力支持**；OTG 供电/端口角色/具体配件枚举是另一层，未证（见 §7）。

---

## 2. 权限、弹窗与 module.json5

### 2.1 不需要任何 manifest 权限

1. `U` 全文件 **没有 `@permission`** 标注（grep 无输出），六个接口的 d.ts 注释也没有需要权限的语句。
2. 华为 HarmonyOS 参考页这六个接口**没有「需要权限」节，全文没有 `ohos.permission`**（用浏览器取 `document.body.innerText` 检查）。
3. SDK 权限定义里**根本没有 `ohos.permission.USB_PERMISSION`**：`SDK/ets/api/permissions.d.ts` 与 `PERM` 搜 `USB_PERMISSION` 均 0 命中。
4. SDK 里与 USB 有关、**但都不适用**的权限（别乱加）：`ohos.permission.MANAGE_USB_CONFIG`（`PERM:5521`，system_grant / system_basic / SYSTEM / since 11）、`ohos.permission.ACCESS_DDK_USB`（`PERM:4465`，system_basic / NORMAL / since 11）、`ohos.permission.ACCESS_DDK_USB_SERIAL`（`PERM:4475`，since 18）、`ohos.permission.READ_WRITE_USB_DEV`（`PERM:8085`，system_basic / NORMAL / since 13）等；它们不是本接口所需，且普通三方应用不可申请（system_basic）。**不要在 module.json5 里写。**
5. **结论**：`entry/src/main/module.json5` 的 `requestPermissions` **保持现状**（INTERNET / KEEP_BACKGROUND_RUNNING / ACCESS_BLUETOOTH，`module.json5:11` 起），**不需要 USB 权限片段**，也没有 Android 那种 `USB_ACCESSORY_ATTACHED` `<intent-filter>` / `usb-accessory` 资源。
6. `addAccessoryRight(tokenId, accessory)` 是**系统接口**（`ohos.permission.MANAGE_USB_CONFIG`，普通应用 202），只出现在 `js-apis-usbManager-sys.md:697-746`，**公开 d.ts 没有，不能用**。

### 2.2 `requestAccessoryRight` 的弹窗与返回语义

- **`hasAccessoryRight(acc)`**：查「当前应用是否已有权访问该配件」，`true`/`false`，**不弹窗**。用途：已有权限（例如上次授权仍在）就别再弹；`false` 才去 request。
- **`requestAccessoryRight(acc)`**：**会触发系统弹窗请求用户授权**——直接证据是系统接口 `addAccessoryRight` 的官方说明：「**usbManager.requestAccessoryRight 会触发弹窗请求用户授权；addAccessoryRight 不会触发弹窗，而是直接添加应用程序访问设备的权限。**」（`js-apis-usbManager-sys.md:703`，OpenHarmony 官方仓库 master，commit `47b2638ec8`，2026-12-17 拉取）。华为公开页没有描述弹窗的标题/文案/是否可取消。
- **返回值**（`U:470-471`、华为页）：「Promise 对象，返回应用访问配件权限的申请结果。**true 表示权限申请成功；false 表示权限申请失败**」。`openAccessory` 文档也写「权限申请成功（返回 true）后方可调用」。
- **官方示例的坑**：OpenHarmony 镜像的 `requestAccessoryRight` 示例写成 `let flag = usbManager.requestAccessoryRight(accList?.[0])` **没有 `await`**（此时 `flag` 是 Promise 不是 boolean）；华为 HarmonyOS 页示例是 `await`。**调用时必须 `await`**。
- **拒绝 / 取消 / 超时**：
  - 用户拒绝 → 按返回语义应为 `false`（官方没有专门给「拒绝」的异常码，`requestAccessoryRight` 的 @throws 只有 401、801、14400004、14400005、14401001）；
  - **弹窗超时多久、超时是 resolve(false) 还是 reject、取消算不算拒绝，官方文档都没写 → 未核实，真机确认**。代码里同时处理 `resolve(false)` 和 `catch`，不要自造异常码。
- **失败抛 BusinessError 的情况**（`U:472-482`）：401 参数错；801 能力不支持（18+）；**14400004 服务异常（常见：没插配件）**；14400005 数据库异常；**14401001 target USBAccessory not matched**（配件对象不匹配，重新 `getAccessoryList()` 取新的再试）。
- **`openAccessory` 未授权**：抛 **14400001**。**`hasAccessoryRight` 为 false 就直接 request**；授权后不要再依赖旧对象（重插配件后要重新 `getAccessoryList()`，否则 14401001）。
- **权限持续多久？** 文档没有说明（是否跨插件重插/跨进程重启保留、`closeAccessory` 后是否保留）；`hasAccessoryRight` 的存在说明需要每次先查。**每次回前台都 `hasAccessoryRight` 再决定是否 request**。
- **`cancelAccessoryRight`**：取消当前应用访问该配件的权限（`U:487-508`）。建议只在用户显式断开或 `closeAccessory` 之后可选调用；**不要在 `onBackground` 自动 cancel**（否则回前台又要弹窗）。文档未说明 `closeAccessory` 是否自动撤销授权。

### 2.3 module.json5 片段（如需要）

**不需要**。没有可加的 USB 权限项；不要写不存在的 `ohos.permission.USB_PERMISSION`。现有 `requestPermissions` 保持不动即可；`deviceTypes: ["phone", "tablet"]` 已落在官方支持范围内（Phone14+ / Tablet14+）。

---

## 3. 读写：`accessoryFd` + Core File Kit

### 3.1 流程

`getAccessoryList()` →（`hasAccessoryRight` / `requestAccessoryRight`）→ `openAccessory(acc)` → `handle.accessoryFd` → `fileIo.read` / `fileIo.write` → `closeAccessory(handle)`。

- `U:523-524`：「Obtains the accessory handle and opens the accessory file descriptor. **Then, the host can communicate with the accessory through the read and write APIs provided by Core File Kit.**」
- 华为 `openAccessory` 页示例（官方写法）：`let readLength = fileIo.readSync(handle.accessoryFd, arrayBuffer, {offset: 0, length: 4096});` —— **直接把 `accessoryFd` 交给 Core File Kit**，没有 `dup`。
- `import { fileIo } from '@kit.CoreFileKit'`（`CFK:26,35`）。`fileIo` 就是 `@ohos.file.fs` 模块（`FS:6126`）。

### 3.2 相关 API 签名（本机 d.ts，均为 `@since 9`，`@crossplatform since 10`，`@atomicservice since 11`）

| API | 签名 | 返回 | 行 |
|---|---|---|---|
| `fileIo.read` | `read(fd: number, buffer: ArrayBuffer, options?: ReadOptions): Promise<number>` | Promise：本次读到的字节数 | `FS:2665` |
| `fileIo.read`（callback） | `read(fd, buffer, callback: AsyncCallback<number>)`；`read(fd, buffer, options, callback)` | 回调返回字节数 | `FS:2686,2715` |
| `fileIo.readSync` | `readSync(fd: number, buffer: ArrayBuffer, options?: ReadOptions): number` | 同步：本次读到的字节数 | `FS:2745` |
| `fileIo.write` | `write(fd: number, buffer: ArrayBuffer \| string, options?: WriteOptions): Promise<number>` | Promise：本次写入的字节数 | `FS:3558` |
| `fileIo.write`（callback） | `write(fd, buffer, callback)`；`write(fd, buffer, options, callback)` | 回调返回字节数 | `FS:3583,3618` |
| `fileIo.writeSync` | `writeSync(fd: number, buffer: ArrayBuffer \| string, options?: WriteOptions): number` | 同步：写入字节数 | `FS:3652` |
| `fileIo.close` | `close(file: number \| File): Promise<void>` | —（**不要用于 accessoryFd**） | `FS:381` |
| `fileIo.closeSync` | `closeSync(file: number \| File): void` | —（**不要用于 accessoryFd**） | `FS:416` |
| `fileIo.dup` | `dup(fd: number): File` | 复制 fd 得到 `File`（**不需要**） | `FS:1307` |

- **`ReadOptions`**（`FS:5690-5710`）：`offset?: number`（起始位置 = 当前 filePointer + offset，默认从当前 filePointer 读）、`length?: number`（读多少字节，默认 = buffer 长度）。**`WriteOptions extends Options`**（`FS:5739-5759`）同样有 `offset?` / `length?`；`Options.encoding?: string`（`FS:5672-5681`），string 写默认且仅支持 utf-8。
- **读的 buffer 参数类型是 `ArrayBuffer`，不是 `Uint8Array`**。要按字节看：`new Uint8Array(buffer, 0, n)`（零拷贝 view，长度 n）；**不要把整个 `Uint8Array` 直接给 `read`**。
- **写的 buffer 类型是 `ArrayBuffer | string`**；二进制帧**必须传 ArrayBuffer**（传 string 会按 utf-8 编码，字节会变）。
- `fileIo.write` 的返回值是**本次实际写入字节数**，可能小于 buffer 长度（短写）；要循环写到整帧写完（见骨架）。
- 用 `Uint8Array` 的 view 时，`.buffer` 可能是整个底层分配区（比帧长）；**不要直接把 `frame.buffer` 传 write**，应 `frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength)` 或自己保证是精确长度的 ArrayBuffer。
- `offset` 对 **accessory fd**（字符设备）是否有效，官方没说；**官方示例传 `{offset: 0, length: 4096}`**。建议：读循环**只传 `length`、不传 `offset`**（避免依赖未定义的 seek 语义）；写也按顺序写，不传 offset，短写时用切片续写。
- **不要对 accessoryFd 调 `fileIo.close` / `closeSync`**：`closeAccessory` 的文档就是「关闭配件文件描述符」（`U:548-549,567`；华为：「使用完后需要调用 closeAccessory 接口关闭文件描述符」）。**`accessoryFd` 直接使用，不需要 `dup`**（官方示例就是直传；`dup` 会多一个 `File`，还得自己 close，没意义）。
- 关闭顺序：先停读循环、`usbManager.closeAccessory(handle)`；之后再可选 `cancelAccessoryRight(acc)`。关闭后 handle 作废、置 null，别再读/写。

### 3.3 阻塞语义（**关键未核实项**）

官方文档只说 `read` 是「Promise 异步」、`readSync` 是「returns the result synchronously」，**没有说 accessory fd 上 `read` 会阻塞到有数据、还是无数据立刻返回 0**：

- **能确定**：`readSync` 是同步 API，**禁止在 UI 线程调用**（会卡 UI）。异步 `fileIo.read` 返回 Promise，`await` 不会同步阻塞调用线程。
- **不能确定**：`fileIo.read` 内部是否在文件 IO 线程阻塞等待 USB 数据；**返回 0 是 EOF 还是「暂时没数据」**；offset 是否被字符设备忽略；**`closeAccessory` 能否打断一个正在阻塞的 `fileIo.read`**。以上都**未核实**，必须真机测时间戳。
- **设计成两种情况都对**：
  - 循环 `await` 一次 `fileIo.read`；**同一时刻只有一个读在途**；
  - `n > 0` → 交给上层按字节流累积/拆帧（**一次 read 不保证是一整帧**）；
  - `n === 0` → **不要立刻死循环**：`await sleep(20ms)` 再试（如果实际上阻塞，这行只在 EOF 时走；如果无数据返回 0，这就是防忙等）；
  - 异常：`13900004`（Interrupted）、`13900010`（Try again）、`13900034`（Operation would block）→ 短路退避重试，设连续错误上限（骨架用 10 次）；`13900008`（Bad fd）/ `13900005`（I/O error）/ `13900020`（Invalid argument）→ 当通道失效，停止循环并 `onLost(code)`；**所有 catch 都 `e as BusinessError` 并记录 code/message**（不要吞异常）。
  - 用「停止标志 + generation 计数」防止停止后旧循环复活/重开时两个循环并存。
- **避免 UI 阻塞的可行方案**：

| 方案 | 建议 | 说明 |
|---|---|---|
| 异步 `fileIo.read` 循环（`while + await`） | **首选** | 每次 `await` 让出当前协程；官方默认是 async API。是否占内部 IO 线程未文档化 |
| `fileIo.readSync` | **仅 Worker/TaskPool 里用** | 同步阻塞，UI 线程禁用；官方示例只是演示，不是推荐在 UI 线程跑循环 |
| TaskPool（`@Concurrent`）/ Worker | 可选备选 | 若真机发现 async `read` 也卡 UI（应不会）或需要独立线程；把 `fd` 当 `number` 传，别传 handle 对象；结果回 UI 用 emitter/MessagePort。**本篇未验证**，别先上 |
| `setInterval` 定时轮询 + `read` | 备选 | 只有 `read` 立即返回 0 时才有意义；**必须防重入**（上一轮没回来不得发下一轮），不如单循环 + 退避 |
| Promise.race 给 read 加超时 | **不推荐** | 底层 `fileIo.read` 无法取消，超时后悬挂的 read 仍会持有 fd，和 close/重开竞态 |

- **并发读写**：Android 原版是同一个 fd 上独立 `FileInputStream` 读线程 + `FileOutputStream` 写（`z1/ajn.java:89-112`）。鸿蒙文档没明确「同一 fd 可同时 read 和 write」；USB accessory 天然双工，建议读循环独立、**写方向串行化**（一次只 `await` 一个 write，整帧），真机验证并发。

### 3.4 有没有 accessory 的批量/中断传输？

**没有。** 所有 `usbManager` 传输 API 都以 `USBDevicePipe` 为入口，走的是 host 设备通道：

- `bulkTransfer(pipe: USBDevicePipe, endpoint: USBEndpoint, buffer: Uint8Array, timeout?)`（`U:387`，@since 9）；`usbControlTransfer` / `usbSubmitTransfer(transfer: UsbDataTransferParams)`（`U:1331`，`usbSubmitTransfer` 入参 `devPipe: USBDevicePipe`，`U:1237`）同样。
- 文档前置是 `getDevices()` → `requestRight(deviceName)` → `connectDevice(device)` → `claimInterface`（`U:25-37`；官方 `usbManager` 使用说明）。
- `getFileDescriptor(pipe)`（`U:302`）返回的是**host pipe 的 fd**，不是 accessory fd。
- **accessory 只有 `accessoryFd` 上 Core File Kit 的 read/write**（`U:523-524`），没有 endpoint/interrupt/iso API 可套。Android 原版也只做 fd 流读写。

### 3.5 与 Android 原版对照（只对齐「字节流」，不重复协议）

- `z1.ajn.java:79-96`：独立 `Thread`，`byte[256]` 循环 `f.read(bArr)`，每次 read 后 `Thread.sleep(10L)`；`read <= 0` 跳出；异常→`d()`（关配件并回调断开）。
- `z1.ajn.java:97-112`：`openAccessory(usbAccessory)` 后 `FileInputStream`/`FileOutputStream` 共用 `getFileDescriptor()`；写通过 `Handler` 回主线程 `g.write((byte[]) msg.obj)`。
- `z1.ajq.java:24-32`：收到字节数组后按帧长循环切帧（E3E3 帧由 `akf` 构造，见 docs/26）。
- 鸿蒙这边**没有** `FileInputStream`；用 Core File Kit。**读缓冲大小**官方示例用 4096、Android 用 256 —— 两者都不保证一次一帧，**必须自己按字节流累积**（现有 `entry/src/main/ets` 里还没有 E3E3/USB 代码，grep `E3E3|usbManager` 无命中）。拆帧/协议实现不在本文范围，别把 `onChunk` 当成整帧回调。
- 可选：`send` 整帧后适当 `await sleep`/节流（原版每次 read 后 sleep 10ms）；这是原版行为，**不是鸿蒙的要求**，是否需要测真机。

---

## 4. 热插拔检测与生命周期

### 4.1 `usbManager` 没有 accessory 事件

- `U` 中**没有** `function on(...)` / `off(...)` / `addEventListener` / `AccessoryEvent`（grep `function on|function off|event` 无输出）；六个接口之外没有监听 API。
- 唯一枚举手段就是 `getAccessoryList()`：**无配件按文档抛 14400004**（`U:514-517`）；正确写法是 catch `14400004` → 当作「没插」，**返回空列表也要兜底**。
- `getAccessoryList` 返回的对象**别长期缓存**：重插/拔出后旧对象可能 14401001（target not matched）；每次 attach/回前台重新枚举。

### 4.2 公共事件：`COMMON_EVENT_USB_ACCESSORY_ATTACHED` / `_DETACHED`

- `CE:1606`：`COMMON_EVENT_USB_ACCESSORY_ATTACHED = 'usual.event.hardware.usb.action.USB_ACCESSORY_ATTACHED'`（`@since 9`）；`CE:1613`：`..._DETACHED = '...USB_ACCESSORY_DETACHED'`（`@since 9`）。
- OpenHarmony《系统定义的公共事件》两条都写 **「订阅者所需权限：无」**（`commonEventManager-definitions.md:1664-1686`）。
- 用 `commonEventManager.Support` 常量，别手写字符串；`commonEventManager` 同样由 `@kit.BasicServicesKit` 导出（`BSK:48,62`）。
- 动态订阅 API：`createSubscriberSync(info)`（`CE:153`，from API 10）、`subscribe(subscriber, callback: AsyncCallback<CommonEventData>)`（`CE:170`，from API 9）、`unsubscribe(subscriber, callback?)`（`CE:205`）。`CommonEventSubscribeInfo.events: Array<string>`（`commonEventSubscribeInfo.d.ts:47`）。
- **限制（官方《动态订阅公共事件》「说明」）**：
  - 「当应用处于后台时，**无法接收到动态订阅公共事件**。当应用从后台切换到前台时，**最多可以回调切回前 30s 内监听的公共事件**。」
  - 「系统公共事件：CES 内部定义，当前仅支持系统应用和系统服务**发布**」——**发布**方受限，订阅方（三方 App）可动态订阅，这两条事件不要权限。
  - 静态订阅 `StaticSubscriberExtensionAbility` **仅对系统应用开放**（文档标题《静态订阅公共事件（仅对系统应用开放）》，`common-event-static-subscription-sys.md:1`）→ 三方 App 不能用静态订阅做后台热插拔。
- **公共事件 payload 内容官方没写详细**：**不要解析 `data`/`parameters` 判断设备身份**；收到事件后一律**重新 `getAccessoryList()`** 对账（幂等）。回前台补发的 30s 旧事件可能重复/顺序错乱 → 用「当前实际是否在列表」收敛状态机，别做 toggle。

### 4.3 建议的状态机（事件 + 主动重扫 + 前台轮询兜底）

```text
onForeground / aboutToAppear（首次）:
  1) 订阅 ATTACHED + DETACHED（已订阅则跳过）
  2) 主动 scan()：getAccessoryList()
       - 14400004 / 空 → 状态 NO_ACCESSORY
       - 有 → hasAccessoryRight?  false: await requestAccessoryRight()
                              true 之后 openAccessory → startRead
  3) 启动前台兜底轮询（例：1–2s 一次 scan，仅在「已回前台且未连接」时）；若事件经真机证实可靠，可关掉轮询
事件 ATTACHED → scan()（幂等；不要直接 open，先确认权限）
事件 DETACHED → stop 读循环 → closeAccessory（best-effort，可能抛 14400004）→ 清 handle/accessory → 状态 NO_ACCESSORY
onBackground / onDestroy:
  停读循环 → closeAccessory → 退订公共事件 → 停轮询；**不要 cancelAccessoryRight**（回前台不用再弹窗）
```

- **回前台必须主动 `getAccessoryList()`**：不能只等事件（后台不回调、补发最多 30s，可能漏）。`EntryAbility.onForeground()`（`entry/src/main/ets/entryability/EntryAbility.ets:62`）是合适的挂点，参考现有 `HjSession.get().onAppForeground()` 的写法；`onBackground()` 同（`:70`）。
- `aboutToAppear`（页面级，`pages/Index.ets:64`）只在首次出现；`onPageShow` 从系统设置返回等场景不一定触发（`Index.ets:207-209` 已有注释）。**USB 状态机放在 Ability 级单例**，页面只订阅状态，避免多处重复 open / 多次弹窗。
- `onBackground` **建议** `closeAccessory` + 退订 + 停轮询：后台收不到事件，读循环还活着可能读到一半/浪费电。但这样「切到游戏时还读配件」就断了 —— **这是产品级取舍，见 §4.4**。
- 轮询建议：**仅前台、仅未连接/已断开的探测**；优先级 `commonEvent` > 前台轮询；`setInterval` 20–50ms 一次 `fileIo.read` **不要用**（重入风险、无意义）；`getAccessoryList()` 轮询周期建议 1–2s 起，别更密（系统调用+日志）。
- 未插配件时 `getAccessoryList()` 抛 14400004：这是**正常状态**，不要按错误刷屏；但要在日志里留一份（debug）便于定位。

### 4.4 后台继续读？——未核实的产品级风险（R8 提示）

- 如果产品形态要求「切到游戏（本 App 在后台）时仍继续读幽眼」，**动态公共事件在后台收不到**；**App 在后台能否继续对 accessoryFd 读**官方文档没有保证，**未验证**。
- SDK 里有一个新线索：`BackgroundTaskMode.MODE_USB_CONNECTION = 16`（`@ohos.resourceschedule.backgroundTaskManager.d.ts:1534`，`@since 26.0.1`，`@stagemodelonly`），其说明的用例写的是「**an application transitions into the background during the process of audio play using USB**」（USB 音频播放场景），并配有 `SYSTEM_CANCEL_NOT_USE_USB = 16` / `SYSTEM_CANCEL_USB_ALREADY_OCCUPIED = 17`（同文件 :1834-1848）。**它是否覆盖 USB accessory 数据、26.0.1 高于本工程 targetSdk 26.0.0、能否用，全部未核实**；**不要**直接当「后台读配件」的许可证。
- 现有后台保活只申请 `['bluetoothInteraction']`（`entry/src/main/ets/service/KeepAlive.ets:140`，只给 BLE 用）；**不要想当然认为它能保住 USB 读取**。
- **结论**：这是本方案最大未知之一；若产品需要后台，必须先真机 spike + 查最新华为《长时任务》文档。

---

## 5. 错误码（d.ts 与官方 USB 错误码文档）

### 5.1 usbManager 错误码

| code | d.ts 的 message（`U` 行） | 官方《USB 服务错误码》处理 | 出现在 |
|---|---|---|---|
| `401` | Parameter error. Possible causes: 1. Mandatory parameters are left unspecified. 2. Incorrect parameter types. | 参数错 | 六个接口 |
| `801` | Capability not supported.（**d.ts `[since 18]`**；华为页「适用版本：18+」） | 设备/能力不支持 | 六个接口 |
| `14400001` | Access right denied. Call requestRight to get the USBDevicePipe access right first.（`U:537`） | 「没有获取到设备的使用权限」；原文让调 `requestRight`（host 设备路径文案） | 仅 `openAccessory` |
| `14400004` | Service exception. Possible causes: 1. No accessory is plugged in.（`U:454-456,479-481,501-503,515-517,538-540,561-563`） | 「服务异常」「没插配件 → 插入配件」 | 六个接口；**`getAccessoryList` 无配件按文档会抛它** |
| `14400005` | Database operation exception.（`U:457,482,504`） | 「数据库操作异常」→ 重试 | has / request / cancel |
| `14401001` | The target USBAccessory not matched.（`U:453,478,500,541`） | 「通过 getAccessoryList 获得配件列表，使用匹配的 USBAccessory 重新操作」 | has / request / cancel / open |
| `14401002` | Failed to open the native accessory node.（`U:542`） | 「打开配件节点失败」→ 重试 | 仅 `openAccessory` |
| `14401003` | Cannot reopen the accessory.（`U:543`） | 「不能重复打开配件」「配件已被打开，继续执行后续开发操作」 | 仅 `openAccessory` |

- 14400001 的 `requestRight`/`USBDevicePipe` 措辞不要照做（见 §1.2）；走 `requestAccessoryRight`。
- 14401003：**同一个配件不要重复 open**；若上轮句柄未关就重开，先 `closeAccessory`。
- 不是所有接口都抛 14400005（`getAccessoryList` / `openAccessory` / `closeAccessory` 的错误表里没有它）。
- 详细中文说明：OpenHarmony `errorcode-usb.md`（commit `25476a1a1e`）。

### 5.2 `fileIo.read/write` 的 `BusinessError`（从 `FS` 的 @throws 摘）

| code | 含义（d.ts 原文） | 读循环建议 |
|---|---|---|
| `13900004` | Interrupted system call | 重试 |
| `13900005` | I/O error | 停读循环 → 走断开清理 |
| `13900008` | Bad file descriptor | fd 失效（可能已 close/拔出）→ 停 → 断开 |
| `13900010` | Try again | 退避重试 |
| `13900013` | Bad address | 参数/内存问题 → 停 |
| `13900020` | Invalid argument | 参数错 → 停 |
| `13900034` | Operation would block | 退避重试（若设备 fd 是非阻塞） |
| `13900042` | Unknown error | 记录并停 |
| `13900044` | Network is unreachable（`since 12`） | 本场景无关 |

（`FS:2650-2659` 等；write 还有 13900001/24/25/41 等，正常帧写不太会遇到。）

---

## 6. 最小可用 ArkTS 骨架

> 只演示「USB 通道」：检测 → 权限 → open → 异步读循环 → 写 → 关闭。**不是协议实现**：`onChunk` 收到的是任意字节块（可能半帧/多帧），必须交给字节流累积器按 E3E3 拆帧（见 docs/26、`z1/ajq.java:24-32`）。
>
> 语法按本工程 ArkTS 严格模式（显式类型、无 any/unknown、try/catch `e as BusinessError`、日志用本工程 `AppLog`）。**未编译、未跑真机**；仅作落笔参考，接入时按仓库门禁编译/lint。

```ts
import { BusinessError, usbManager } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppLog } from '../common/AppLog';

const TAG: string = 'UsbAccessory';
const READ_CHUNK_BYTES: number = 4096;
const EMPTY_READ_BACKOFF_MS: number = 20;   // n===0 时退避（语义未文档化，防忙等）
const ERROR_BACKOFF_MS: number = 50;
const MAX_CONSECUTIVE_ERRORS: number = 10;

/** usbManager / 文件接口错误码（集中常量，避免魔法值） */
export class UsbAccessoryCode {
  static readonly ACCESS_DENIED: number = 14400001;
  static readonly SERVICE_EXCEPTION: number = 14400004;
  static readonly DATABASE_ERROR: number = 14400005;
  static readonly ACCESSORY_MISMATCH: number = 14401001;
  static readonly OPEN_NODE_FAILED: number = 14401002;
  static readonly ALREADY_OPEN: number = 14401003;
  static readonly FS_INTERRUPTED: number = 13900004;
  static readonly FS_IO_ERROR: number = 13900005;
  static readonly FS_BAD_FD: number = 13900008;
  static readonly FS_TRY_AGAIN: number = 13900010;
  static readonly FS_INVALID_ARGUMENT: number = 13900020;
  static readonly FS_WOULD_BLOCK: number = 13900034;
}

export class UsbAccessorySession {
  private accessory: Readonly<usbManager.USBAccessory> | null = null;
  private handle: usbManager.USBAccessoryHandle | null = null;
  private stopRequested: boolean = false;
  /** 每次 close/open 自增；读循环捕获自己的世代，防止旧循环复活 */
  private generation: number = 0;
  private reading: Promise<void> | null = null;
  private onLost: (code: number) => void = (code: number): void => {};

  /** 1) 枚举 → 2) has / request → 3) openAccessory；成功返回 true。 */
  async open(): Promise<boolean> {
    if (this.handle !== null) {
      return true;
    }
    let list: Array<Readonly<usbManager.USBAccessory>>;
    try {
      list = usbManager.getAccessoryList();
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      if (err.code !== UsbAccessoryCode.SERVICE_EXCEPTION) {   // 14400004＝没插，正常状态
        AppLog.warn(TAG, `getAccessoryList 失败 ${err.code} ${err.message}`, err);
      }
      return false;
    }
    if (list.length === 0) {
      return false;
    }
    const accessory: Readonly<usbManager.USBAccessory> = list[0];
    AppLog.info(TAG,
      `accessory: manufacturer=${accessory.manufacturer} product=${accessory.product} ` +
      `description=${accessory.description} version=${accessory.version} serialNumber=${accessory.serialNumber}`);

    try {
      if (!usbManager.hasAccessoryRight(accessory)) {
        const granted: boolean = await usbManager.requestAccessoryRight(accessory); // 系统弹窗
        if (!granted) {
          AppLog.warn(TAG, '用户未授予 USB 配件访问权限');
          return false;
        }
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(TAG, `requestAccessoryRight 失败 ${err.code} ${err.message}`, err);
      return false;
    }

    try {
      this.handle = usbManager.openAccessory(accessory);
      this.accessory = accessory;
      this.stopRequested = false;
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(TAG, `openAccessory 失败 ${err.code} ${err.message}`, err);
      return false;
    }
  }

  /** 4) 启动异步读循环：每轮 await fileIo.read；不阻塞 UI 线程。 */
  startReading(onChunk: (chunk: Uint8Array) => void, onLost: (code: number) => void): void {
    if (this.handle === null || this.reading !== null) {
      return;
    }
    this.onLost = onLost;
    this.generation += 1;
    const gen: number = this.generation;
    this.reading = this.readLoop(this.handle.accessoryFd, gen, onChunk);
  }

  private async readLoop(fd: number, gen: number, onChunk: (chunk: Uint8Array) => void): Promise<void> {
    const buffer: ArrayBuffer = new ArrayBuffer(READ_CHUNK_BYTES);
    let consecutiveErrors: number = 0;
    while (!this.stopRequested && gen === this.generation) {
      let length: number;
      try {
        // 只传 length、不传 offset（offset 对 accessory fd 的语义未文档化）；
        // 不用 readSync：那是同步阻塞 API，只能进 Worker/TaskPool。
        length = await fileIo.read(fd, buffer, { length: READ_CHUNK_BYTES });
      } catch (e) {
        if (this.stopRequested || gen !== this.generation) {
          return;                                   // 主动关闭/重开会导致的失败，不当断开处理
        }
        const err: BusinessError = e as BusinessError;
        if (err.code === UsbAccessoryCode.FS_INTERRUPTED || err.code === UsbAccessoryCode.FS_TRY_AGAIN ||
          err.code === UsbAccessoryCode.FS_WOULD_BLOCK) {
          consecutiveErrors += 1;
          if (consecutiveErrors >= MAX_CONSECUTIVE_ERRORS) {
            AppLog.warn(TAG, `连续读异常 ${err.code}，停止读循环`, err);
            this.stopRequested = true;
            this.onLost(err.code);
            return;
          }
          await this.sleep(ERROR_BACKOFF_MS);
          continue;
        }
        AppLog.warn(TAG, `USB 配件读失败 ${err.code} ${err.message}`, err);
        this.stopRequested = true;
        this.onLost(err.code);                      // 含 13900008 / 13900005 / 13900020
        return;
      }
      consecutiveErrors = 0;
      if (this.stopRequested || gen !== this.generation) {
        return;
      }
      if (length > 0) {
        onChunk(new Uint8Array(buffer, 0, length)); // 零拷贝 view；只覆盖本次读到的 length 字节
        // 不要在 onChunk 里假设「一次读 = 一整帧」；交给字节流累积器拆帧。
      } else {
        await this.sleep(EMPTY_READ_BACKOFF_MS);     // n===0：文档未定义（EOF？暂时无数据？）→ 退避重试
      }
    }
  }

  /** 5) 写整帧：调用方必须串行 await（不要并发调两次 write，避免帧交叉）。 */
  async write(frame: Uint8Array): Promise<boolean> {
    if (this.handle === null || this.stopRequested) {
      return false;
    }
    // Uint8Array 可能只是更大 buffer 的 view；只取本帧真正占用的字节。
    const bytes: ArrayBuffer = frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength);
    let written: number = 0;
    while (written < bytes.byteLength) {
      try {
        // write 的 buffer 参数是 ArrayBuffer | string；二进制帧传 ArrayBuffer（string 会按 utf-8 编码）。
        const n: number = await fileIo.write(this.handle.accessoryFd, bytes.slice(written));
        if (n <= 0) {
          AppLog.warn(TAG, `fileIo.write 返回 ${n}，停止`);
          return false;
        }
        written += n;                               // 可能是短写，循环续写
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        AppLog.warn(TAG, `USB 配件写失败 ${err.code} ${err.message}`, err);
        return false;
      }
    }
    return true;
  }

  /** 6) 关闭：只用 closeAccessory；不要 fileIo.closeSync(accessoryFd)（避免双重关闭）。 */
  close(): void {
    this.stopRequested = true;
    this.generation += 1;                           // 旧读循环醒来后自行退出
    const handle: usbManager.USBAccessoryHandle | null = this.handle;
    this.handle = null;
    this.reading = null;
    if (handle !== null) {
      try {
        usbManager.closeAccessory(handle);
      } catch (e) {
        const err: BusinessError = e as BusinessError;
        AppLog.warn(TAG, `closeAccessory 失败 ${err.code} ${err.message}`, err);
      }
    }
  }

  /** 可选：取消本应用对该配件的授权（下次会再弹窗）。切勿在 onBackground 自动调。 */
  cancelRight(): void {
    const accessory: Readonly<usbManager.USBAccessory> | null = this.accessory;
    this.accessory = null;
    if (accessory === null) {
      return;
    }
    try {
      usbManager.cancelAccessoryRight(accessory);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      AppLog.warn(TAG, `cancelAccessoryRight 失败 ${err.code} ${err.message}`, err);
    }
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, ms);
    });
  }
}
```

代码说明 / 边界：

- **为什么 `open()` 里先 `hasAccessoryRight` 再 `requestAccessoryRight`**：避免每次重连都弹窗；`requestAccessoryRight` 的弹窗只在 false 时触发。
- **`open()` 成功后就 `startReading`**；`close()` 不等待在途 `read`（**若 read 一直不返回，await 会让关闭流程卡死** —— 官方没说明 closeAccessory 能否打断 read，**真机必测**）。停止后读到数据也会被 `stopRequested/generation` 拦下，不回调上层。
- **`write()` 没有内部排队**：调用方保证串行。若多处发帧，自己加 Promise 链/队列。不要并发 `fileIo.write` 到同一 fd。
- **read 的 `length` 用常量 4096 与官方示例一致**；`n===0` 的 20ms 退避是**防御性假设**（真实行为待真机验证）。
- **`frame.buffer.slice(...)`**：ArkTS 里 `Uint8Array.buffer` 可能是大 buffer；切片后才是 `ArrayBuffer` 精确帧长。若 tsc/ArkTS 对 `.buffer` 的 `ArrayBufferLike` 类型有意见，用 `frame.slice().buffer` 或自建精确 ArrayBuffer 都可（**未编译验证**）。
- 日志：`AppLog.info/warn/error(tag, text, err?)` 是仓库现有封装（`entry/src/main/ets/common/AppLog.ets:110-126`）。`catch` 里拿到的要 `e as BusinessError`；记录 code+message，不吞异常（R1-R8 的诚信/工程要求）。

### 6.1 公共事件订阅/退订的最小片段

```ts
import { BusinessError, commonEventManager } from '@kit.BasicServicesKit';

private subscriber: commonEventManager.CommonEventSubscriber | null = null;

private subscribeAccessoryEvents(onChanged: () => void): void {
  if (this.subscriber !== null) {
    return;
  }
  const info: commonEventManager.CommonEventSubscribeInfo = {
    events: [
      commonEventManager.Support.COMMON_EVENT_USB_ACCESSORY_ATTACHED,
      commonEventManager.Support.COMMON_EVENT_USB_ACCESSORY_DETACHED
    ]
  };
  this.subscriber = commonEventManager.createSubscriberSync(info);
  commonEventManager.subscribe(this.subscriber,
    (err: BusinessError, data: commonEventManager.CommonEventData): void => {
      if (err) {
        AppLog.warn('UsbAccessory', `公共事件回调错误 ${err.code} ${err.message}`, err);
        return;
      }
      // 不要信 data 的 payload（官方未定义细节）：一律重新 getAccessoryList() 对账。
      onChanged();
    });
}

private unsubscribeAccessoryEvents(): void {
  const subscriber: commonEventManager.CommonEventSubscriber | null = this.subscriber;
  this.subscriber = null;
  if (subscriber === null) {
    return;
  }
  try {
    commonEventManager.unsubscribe(subscriber);
  } catch (e) {
    const err: BusinessError = e as BusinessError;
    AppLog.warn('UsbAccessory', `unsubscribe 失败 ${err.code} ${err.message}`, err);
  }
}
```

生命周期挂点：`EntryAbility.onForeground`（`:62`）调用「订阅 + 主动 scan + 起轮询」；`onBackground`（`:70`）「停循环 + `close` + 退订 + 停轮询」；`onDestroy` 同样清理；**不要**在 `onBackground` 里 `cancelRight`（否则回前台又弹窗）。页面侧 `aboutToAppear`/`onPageShow` 只触发一次 `scan()` 即可（幂等），状态机归 Ability 级单例。

---

## 7. 验证 / 限制（真机前别宣称可用）

**本机能核实的（已做）**：d.ts 的接口/`@since`/`@throws`/字段/`@permission` 有无；SDK 权限表；官方文档原文；SDK 版本 26.0.0；工程配置；Android 原版源码对照。

**本机不能核实、只能真机验证的**：

1. **幽眼 AOA 枚举**：插上 OTG + 幽眼后 `getAccessoryList()` 是否非空、返回哪 5 个 descriptor 字段、是否只有 1 个、是否与其它 USB 设备混插；**机型/OTG 供电/端口角色**（手机默认 device，需要作 host 才能认配件；见 `faqs-usb.md`）。
2. **权限弹窗**：`requestAccessoryRight` 弹窗文案/是否每次弹/用户拒绝是 `false` 还是 reject/取消与超时的行为、授权是否跨重启或重插保留、`hasAccessoryRight` 在重插后是否更新、`closeAccessory` 是否撤销授权。
3. **`fileIo.read` 语义**：是否阻塞直到有数据、返回 0 的含义、`offset` 是否被忽略、能否与 `write` 并发、`closeAccessory` 能否打断阻塞中的 read、单次最大/最小读长、`4096` 是否够用；读/写 latency 与吞吐（E3E3 帧可能很小，频繁 `await` 是否够及时）。
4. **写**：短写行为、帧写是否需节流（Android 读后 sleep 10ms 是原版行为，鸿蒙无此要求）、写 14401003 复现路径、错误码是否如文档。
5. **热插拔**：`COMMON_EVENT_USB_ACCESSORY_ATTACHED`/`DETACHED` 在目标机是否真的发出、事件顺序、`CommonEventData.parameters` 有什么；前台动态订阅是否收到；后台是否完全不收；回前台补发是否导致重复；**事件不灵时前台轮询 `getAccessoryList` 是否可用**。
6. **后台/切游戏**：应用退后台/游戏前台时读循环能否继续、进程是否会被挂起/回收、`KEEP_BACKGROUND_RUNNING` 的 `bluetoothInteraction` 是否足够、`MODE_USB_CONNECTION`（26.0.1）是否对 accessory 有效。
7. **模拟器**：DevEco 模拟器能否 USB Host/AOA 直通 —— **未查得官方说明，未核实**；本调研没有做模拟器实验。**先按必须真机准备**。
8. **通用支持度**：华为文档把手机/平板最低版本标 14+（API 能力），**不等于每台手机 OTG 硬件都支持**；没有找到官方「支持机型列表」。

**建议的真机 spike（最小、按顺序）**：
`getAccessoryList` 打印 5 字段 → `requestAccessoryRight` 分别测同意/拒绝/超时 → `openAccessory` + 记 fd → `fileIo.read` 3 组：无数据时是否立即返回/阻塞、有数据时返回多少、写一帧后能否读回 → 拉起 `aboutToAppear`/`onForeground`/`onBackground` 记录公共事件与状态变化 → 后台/切游戏测试。**在这些完成前，不要把「幽眼鸿蒙 USB 可用」写进发布说明或验收。**

---

## 8. 参考链接与出处

### 8.1 一手（本机 SDK，2026-12-17）

- `SDK/ets/api/@ohos.usbManager.d.ts`：接口 438–567，类型 1005–1071（上文 `U:行`）；文件 `1517` 行。
- `SDK/ets/api/@ohos.file.fs.d.ts`：`read` 2637–2745、`write` 3525–3652、`close` 364–416、`dup` 1292–1307、`ReadOptions` 5682–5710、`WriteOptions` 5731–5759、`Options` 5665–5681。
- `SDK/ets/api/@ohos.commonEventManager.d.ts`：`Support` 214 起、`createSubscriberSync` 153、`subscribe` 170、`unsubscribe` 205、`COMMON_EVENT_USB_ACCESSORY_ATTACHED` 1606 / `_DETACHED` 1613。
- `SDK/ets/api/commonEvent/commonEventSubscribeInfo.d.ts:38-47`（`events: Array<string>`）。
- `SDK/ets/kits/@kit.BasicServicesKit.d.ts:43,48,62`；`SDK/ets/kits/@kit.CoreFileKit.d.ts:26,35`。
- `SDK/ets/api/@ohos.resourceschedule.backgroundTaskManager.d.ts:1534`（`MODE_USB_CONNECTION = 16`，since 26.0.1）、`:1834-1848`、`:1274-1357`（旧 `BackgroundMode` 枚举，无 USB 项）。
- `SDK/toolchains/lib/PermissionDefinitions.json`：`ACCESS_DDK_USB` 4465、`ACCESS_DDK_USB_SERIAL` 4475、`MANAGE_USB_CONFIG` 5521、`READ_WRITE_USB_DEV` 8085；`SDK/ets/api/permissions.d.ts`。全库无 `USB_PERMISSION`。
- 工程：`build-profile.json5:6-8`；`entry/src/main/module.json5:7-9,11`；`entry/src/main/ets/entryability/EntryAbility.ets:62,70`；`entry/src/main/ets/service/KeepAlive.ets:140`。

### 8.2 联网（官方，2026-12-17 访问；OpenHarmony GitHub 镜像 master）

| 内容 | URL | 性质/版本 |
|---|---|---|
| `@ohos.usbManager` 参考（OpenHarmony） | https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-basic-services-kit/js-apis-usbManager.md | 一手，官方仓库；最后提交 `e49f6acc7f`（2026-04-17） |
| USB 服务错误码 | https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-basic-services-kit/errorcode-usb.md | 一手；`25476a1a1e`（2026-04-14） |
| `usbManager` 系统接口（`addAccessoryRight`、弹窗说明） | https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-basic-services-kit/js-apis-usbManager-sys.md | 一手；`47b2638ec8`（2026-04-23）；`addAccessoryRight` 在 :697-746 |
| 系统定义的公共事件（USB accessory 两条） | https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-basic-services-kit/common_event/commonEventManager-definitions.md | 一手；`1d5429abed`（2026-05-13）；条目 :1664-1686 |
| 动态订阅公共事件（后台不回调、回前台补 30s） | https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/basic-services/common-event/common-event-subscription.md | 一手；`a56d795a51`（2026-04-27） |
| 静态订阅公共事件（仅系统应用） | https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/basic-services/common-event/common-event-static-subscription-sys.md | 一手 |
| 华为 HarmonyOS `@ohos.usbManager`（设备徽标、接口说明） | https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-usbmanager | 一手；页面更新时间 2026-12-08 16:50；用 Chrome 渲染后读取 |
| OpenHarmony `usb-overview` / `usb-guidelines` / `faqs-usb` | https://github.com/openharmony/docs/tree/master/zh-cn/application-dev/basic-services/usb | 一手；确认公开指南只写 Host 设备路径、无 accessory 专章（FAQ 说明手机 Host/Device 角色） |

### 8.3 本仓库 Android 对照（一手反编译源码）

- `re/android/jadx/sources/z1/ajn.java:79-112`（读线程 256B + sleep 10ms、openAccessory、FileInputStream/FileOutputStream、Handler 写）
- `re/android/jadx/sources/z1/ajq.java:24-32`（按帧长循环切帧）；`z1/akf.java:26-38`（E3E3 帧构造）
- `re/android/jadx/sources/z1/ajp.java:37-43`、`z1/ajr.java`（`getAccessoryList()` 取 `[0]`，不按字段过滤）

---

### 复核命令（可复现上面「本机一手」的硬证据）

```bash
SDK=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony
U="$SDK/ets/api/@ohos.usbManager.d.ts"
grep -n "AccessoryRight\|AccessoryList\|Accessory(" "$U" | head -30
grep -n "@permission\|function on\|function off\|USB_PERMISSION" "$U"            # 预期 0 命中
grep -n "USB_PERMISSION" "$SDK/ets/api/permissions.d.ts" "$SDK/toolchains/lib/PermissionDefinitions.json"  # 预期 0 命中
grep -n "USB_ACCESSORY" "$SDK/ets/api/@ohos.commonEventManager.d.ts"
grep -n "function read(\|function write(\|function closeSync(\|function dup(" "$SDK/ets/api/@ohos.file.fs.d.ts" | head
```

> 本文的「未核实/未证」一律不要当成结论引用；若真机数据出来，优先修正 §0 表与 §3.3/§4.4，再改代码。
>
> 验收说明（R6）：本文属 API/权限说明类调研（**L2**）；上面的命令是作者自验，**尚未由独立上下文的子代理复核**，也未真机验证。合入前请 Lead 另派独立复核或以真机证据验收。
