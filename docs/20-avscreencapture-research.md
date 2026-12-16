# 20 · #48 预研：AVScreenCapture 自动抓取游戏画面一帧

- 日期：2026-12-16（Asia/Singapore）
- 分支／工作树：`dsh-round4`（当前工作树；仅新增本文档，未改代码）
- 范围：`@ohos.multimedia.media` 的 AVScreenCaptureRecorder、取帧链路、权限、后台行为；并核对 `@ohos.screenshot` 这条更直接的线索
- 信源：**本机 SDK 声明（一手）**、**华为官方开发者文档（一手，2026-12-16 访问，经官方知识库检索）**；未采用二手来源；**未做真机验证**
- 本机 SDK 根：`/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/`。下文 `SDK_API/…` = 该根下 `ets/api/…`，`SDK_TOOLCHAIN/…` = 该根下 `toolchains/lib/…`。项目 `compatibleSdkVersion = 26.0.0`（`build-profile.json5`）。
- 与既有资料的关系：`docs/13-interaction-redesign.md:46-56` 把 AVScreenCapture 标为「待验证」；本文用 SDK 与官方文档给出了更准确的边界，并推翻「需要 `CAPTURE_SCREEN`」的担心。**`docs/13` 的 P3 定位不变。**

---

## 0. 结论先行

| 问题 | 结论 | 关键证据 |
|---|---|---|
| 普通三方应用能用 AVScreenCaptureRecorder 吗？ | **权限模型上能**：公开 API、phone 12+，d.ts 无 `@systemapi`、无 `@permission`；官方指南只要求可选的 `MICROPHONE` 和后台所需的 `KEEP_BACKGROUND_RUNNING`。不需要、也不应申请 `ohos.permission.CAPTURE_SCREEN` | `SDK_API/@ohos.multimedia.media.d.ts:500-509, 8288`；官方指南「申请权限」节；`SDK_TOOLCHAIN/PermissionDefinitions.json:252-260` |
| 能直接抓一帧吗？ | **不能。** ArkTS 的 `AVScreenCaptureRecorder` 只有「录到 MP4 文件」一种输出，没有帧回调、没有 PixelMap 输出。要一帧只能「录一小段 MP4 → 用 `AVImageGenerator` 抽一帧」 | 官方对比表原文「仅支持文件输出模式（OH_CAPTURE_FILE），无法获取原始数据码流」；d.ts 只有 `stateChange`/`error` 回调和 `fd` 输出 |
| 能抓「当前游戏画面」吗？ | **只有「编辑器前台发起 → 切到游戏 → 切回 → 抽中间帧」这一条路可能成立（未真机验证）。** 纯前台调用只能抓到本应用自己的编辑器 UI | 录屏覆盖的是整屏；回到本应用后最后几帧是编辑器，必须记录 `onBackground`/`onForeground` 时刻，在两者之间取帧 |
| 切后台怎么办？ | 官方 FAQ：未申请长时任务时，录屏应用切后台约 5 秒被停掉/录屏停止；解决措施是申请长时任务。SDK 的 `BackgroundMode.AUDIO_RECORDING = 3` 的用途原文就是「recording and screen capture in the background」 | 官方 `avscreencapture-faqs`；`SDK_API/@ohos.resourceschedule.backgroundTaskManager.d.ts:1297,1304` |
| 需要 `CAPTURE_SCREEN` 吗？ | **不需要。** 它是 `system_core` / `availableType=SYSTEM` 的系统权限，官方只把它与系统应用专属的 `Screen` 接口关联；AVScreenCaptureRecorder 的声明与指南都不引用它 | `PermissionDefinitions.json:252-260`；官方 `displaymanager-overview`：「Screen 接口仅支持系统应用使用，且部分接口需要申请 ohos.permission.CAPTURE_SCREEN」 |
| 有更简单的 API 吗？ | 有 `screenshot.capture()`：**直接返回 PixelMap**，需 `ohos.permission.CUSTOM_SCREEN_CAPTURE`（normal / user_grant，phone 从 API 21 起）。但它是「调用时当前屏幕」，在编辑器前台调用只能截到编辑器 UI；**能否在后台调用官方未说明，未核实** | `SDK_API/@ohos.screenshot.d.ts:35-36,53`；官方 `js-apis-screenshot`、`permissions-for-all-user` |
| 当前是否实施？ | **本轮不实施，保留现有 `PhotoViewPicker` 零权限方案。** 先把 §4 的真机 spike 做完；通过后再作为 P3 增强（见 §5） | 端到端链路（后台长时任务 + 录屏 + 抽帧 + 游戏隐私策略 + 授权体验）全未真机验证 |

**一句话**：**不是系统权限卡住了它，而是「AVScreenCaptureRecorder 只能录文件、必须短暂退后台」把「一帧」变成了「录一段 MP4 + 长时任务 + 选帧 + 抽帧」；官方的普通应用可用性已可确认，但端到端产品可用性未确认，所以本轮不实施。**

---

## 1. 权限证据

### 1.1 权限清单（本机 SDK 元数据 / 官方文档）

| 权限 | 元数据（`PermissionDefinitions.json`） | 作用与结论 |
|---|---|---|
| `ohos.permission.CAPTURE_SCREEN` | `:252-260`：`grantMode=system_grant`，`availableLevel=system_core`，`availableType=SYSTEM`，since 7 | **系统级权限，普通应用不可申请**。`SDK_API` 中只有 `permissions.d.ts:122` 列出名字，没有任何公共 API 的 `@permission` 引用它。官方 `displaymanager-overview` 只把它与系统应用的 `Screen` 接口关联。**AVScreenCaptureRecorder 不需要它。** |
| `ohos.permission.CUSTOM_SCREEN_CAPTURE` | `:6799-6810`：`grantMode=user_grant`，`availableLevel=normal`，`availableType=NORMAL`，since 14 | 普通应用可申请（声明 + 运行时 `requestPermissionsFromUser`）。用途：`screenshot.capture()` / `window.getMainWindowSnapshot()` / `screenshot.capture` 的 C API。官方 `permissions-for-all-user` 明列：**API 14–20 仅 Tablet/PC 2in1 可申请，从 API 21 起 Phone 可申请**；起始 14。 |
| `ohos.permission.CUSTOM_SCREEN_RECORDING` | `:10107-10118`：`grantMode=manual_settings`，`availableLevel=system_basic`，since 22，`deviceTypes: ["2in1","tv"]` | 受限权限，**手机不可用**。官方指南只说它用于 PC/2in1 上「录屏时不再弹出隐私告警弹窗」；**本方案不需要、也不应声明**。 |
| `ohos.permission.MICROPHONE` | 官方 `permissions-for-all-user`：normal / user_grant | 只有采集麦克风音频才需要。本方案不启用麦克风（见 §3.1）。**默认值/是否必须显式 `setMicEnabled(false)` 尚需真机确认，见 §6。** |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | 已声明：`entry/src/main/module.json5:12-14` | 后台长时任务需要。**当前 `module.json5` 没有 `backgroundModes` 字段；`KeepAlive.ets:140` 只申请 `bluetoothInteraction`。** 录屏需要另加 `audioRecording`（§2.2）。 |

补充：

- 官方 `permissions-for-all-user` 文档标题即「开放权限（用户授权）……此列表内所有权限均为用户授权（user_grant）的开放权限，面向所有应用开放」，`CUSTOM_SCREEN_CAPTURE` 在列。
- 官方 `AVScreenCaptureRecorder` 指南的「申请权限」一节**只列出** `MICROPHONE`（需要麦克风时）和 `KEEP_BACKGROUND_RUNNING`（后台长时任务）两项作为本功能的权限需求；另有 PC/2in1 专属的可选权限，与手机无关。`SDK_API/@ohos.multimedia.media.d.ts` 中 `createAVScreenCaptureRecorder`(:509)、`AVScreenCaptureRecorder`(:8288) 及其方法均无 `@permission` 标注、无 `@systemapi` 标注。
- **结论纠正**：Issue #48 背景里「普通第三方应用受 `SYSTEM_FLOAT_WINDOW` / `GET_RUNNING_INFO` 限制」成立；但**这两个限制不妨碍 AVScreenCaptureRecorder**。它没有「系统权限/ACL」门槛，只有普通应用也能申请的可选权限与系统授权弹窗。
- **对个人开发者**：`CAPTURE_SCREEN` 的 `availableType=SYSTEM`、`availableLevel=system_core`，不是普通 APL 能申请/能靠 ACL 获批的开放权限；但本方案不用它。AVScreenCaptureRecorder 是面向普通开发者的公开 Kit API，`CUSTOM_SCREEN_CAPTURE` 也在「面向所有应用开放的用户授权权限」列表里（normal、user_grant，无 AGC/ACL 审批），所以**个人开发者可用**；真正的门槛是系统授权弹窗与后台长时任务，不是 ACL。

### 1.2 AVScreenCaptureRecorder 的 API 形态（本机 SDK 逐条核对）

> 检索记录：本机 `SDK_API` 下没有独立的 `@ohos.screenCapture*` 模块；`grep -ril ScreenCapture` 在 `ets/api` 命中 `@ohos.multimedia.media.d.ts`（本方案）、`@ohos.multimedia.audio.d.ts`（音频相关字样）与 `@ohos.UiTest.d.ts:3490` 的 `screenCapture(savePath)`（UI 测试框架的截图辅助，测试场景，未采用）。`@ohos.graphics.*` 无 AVScreenCapture 声明。

| 项 | 声明（`SDK_API/@ohos.multimedia.media.d.ts`） | 说明 |
|---|---|---|
| 创建实例 | `createAVScreenCaptureRecorder(): Promise<AVScreenCaptureRecorder>` `:500-509` | since 12；官方参考：phone 12+ / 2in1 13+ / tablet 12+ |
| 配置 | `AVScreenCaptureRecordConfig` `:8135`；`fd: number` `:8142`（必填） | 还有 `frameWidth`/`frameHeight`/`videoBitrate`/`preset`/`displayId`/`fillMode`/`strategy`；**有 `fd`，没有 PixelMap/帧缓冲区配置** |
| 格式预设 | `AVScreenCaptureRecordPreset` `:7935`：`SCREEN_RECORD_PRESET_H264_AAC_MP4=0`、`…H265_AAC_MP4=1` | 输出是 MP4 文件（H.264/H.265 + AAC） |
| 生命周期 | `init(config)` `:8301`、`startRecording()` `:8313`、`stopRecording()` `:8323`、`release()` `:8435` | 全部 Promise |
| 回调 | `on('stateChange')` `:8477`、`on('error')` `:8491`；`off(...)` | **只有这两种事件**；没有帧/缓冲区回调。状态枚举 `AVScreenCaptureStateCode` `:7979`（STARTED=0、CANCELED=1、STOPPED_BY_USER=2、INTERRUPTED_BY_OTHER=3、STOPPED_BY_CALL=4、…） |
| 选源 | `setPickerMode(PickerMode)` `:8380`；`PickerMode` `:8224`（`SCREEN_ONLY=1` 等）；`presentPicker()` / `excludePickerWindows()` | API 22+；默认 `SCREEN_AND_WINDOW`；做「全屏一帧」可考虑 `SCREEN_ONLY`，**是否在手机端出现、是否能锁定整屏未核实** |
| 麦克风 | `setMicEnabled(enable)` `:8425` | 不需要麦克风时应显式关掉（默认值未核实） |
| 其他 | `skipPrivacyMode(windowIDs)` `:8364`（只能豁免本应用的隐私窗口） | 不改变「其它应用隐私窗口会被涂黑」的系统规则 |

**没有「抓一帧」接口**。官方 `avscreencapture-screen-recording-arkts` 的对比表原文：

> AVScreenCaptureRecorder……「功能缺失，仅支持文件输出模式（OH_CAPTURE_FILE），无法获取原始数据码流。……格式受限，仅支持输出 MP4 格式。」

所以「AVScreenCapture 抓到一帧」实际只能是 **MP4 → 抽帧**：

| 抽帧步骤 | 依据 |
|---|---|
| `AVImageGenerator`：`createAVImageGenerator()` `:631`、接口 `:1173`、`fdSrc`、`fetchFrameByTime(timeUs, AVImageQueryOptions, PixelMapParams): Promise<image.PixelMap>` `:1219` | phone 12+；官方指南 `avimagegenerator` |
| `AVImageQueryOptions` `:1264`：`AV_IMAGE_QUERY_CLOSEST`（最近的非关键帧）/ `…CLOSEST_SYNC` 等 | 要准确站位用 `CLOSEST`；关键帧模式可能提前数秒 |
| 需要**另一份 fd** | 官方指南明确：不同 AVImageGenerator / AVMetadataExtractor 访问同一资源要多次打开 fd，**不能共用** |
| 需要整段时长/时间定位 | 可用 `AVMetadataExtractor.fetchMetadata()`（`media.d.ts:714`，`AVMetadata.duration` 为 string）或直接用记录的 `start/stop/onBackground/onForeground` 时刻推算 |

### 1.3 后台行为：官方 FAQ 原文能确认到哪一步

官方 FAQ `avscreencapture-faqs`「录屏应用进入后台5秒左右被关闭」：

> 问题现象：用户未主动点击停止按钮，当发起录屏的应用切到后台约5秒后，应用在后台被停止，录屏被自动停止。
> 可能原因：**录屏未申请长时任务**——录屏类应用需通过申请长时任务保证应用可以在后台运行，若应用未申请或申请后被撤销，系统按普通后台应用处理，5秒后进入挂起/回收流程。
> 解决措施：可以申请长时任务解决。

这条是一手官方 FAQ，但**只说明「未申请长时任务会被停」，没有给出「申请了什么样的长时任务后录屏仍可工作」的实机数据**。本机 SDK 给出了长时任务类型：

- `SDK_API/@ohos.resourceschedule.backgroundTaskManager.d.ts:1297,1304`：`AUDIO_RECORDING = 3` 的 Use scenario 原文为 **"recording and screen capture in the background"**。
- `BackgroundMode` 枚举（同文件 `:1257-1357`）；官方 `continuous-task` 指南说明需在 `module.json5` 的 `abilities[].backgroundModes` 里声明 `audioRecording`，并按 `startBackgroundRunning(context, ['audioRecording'], wantAgent)` 申请。
- **本仓库现状**：`module.json5:29-49` 的 EntryAbility **没有 `backgroundModes` 字段**；`KeepAlive.ets:140` 只调用 `startBackgroundRunning(ctx, ['bluetoothInteraction'], agent)`。目前没有任何 `audioRecording` 的长时任务声明/申请。另：仓库中 `bluetoothInteraction` 也未见 `backgroundModes` 声明（这一既有问题不在本预研范围，仅提示）。
- **未核实**：手机端 `AUDIO_RECORDING` 长时任务能否与既有 BLE 的 `bluetoothInteraction` 并存（官方文档称 API 21+ 一个 UIAbility 最多 10 个长时任务，但并存的实机表现未测）；长时任务通知/权限/后台回收策略；录屏自身是否也受「后台业务类型不匹配」管控。

### 1.4 更直接的线索：`@ohos.screenshot`

`SDK_API/@ohos.screenshot.d.ts`（模块属于 `@kit.ArkUI`，`ets/kits/@kit.ArkUI.d.ts:88,126`）：

| 接口 | 声明与权限 | 可用性（官方 `js-apis-screenshot`） |
|---|---|---|
| `screenshot.capture(options?: CaptureOption): Promise<image.PixelMap>` | d.ts `:53`；`@permission`：API 14–21 为 `CUSTOM_SCREEN_CAPTURE`，API 22+ 为 `CUSTOM_SCREEN_CAPTURE` **或** `CUSTOM_SCREEN_RECORDING`（`:35-36`） | **直接返回 PixelMap**，只支持全屏；支持 `displayId`。**phone 21+ / 2in1 14+ / tablet 14+**；API 21 以前在手机返回 801。权限 `CUSTOM_SCREEN_CAPTURE` 是 normal/user_grant，普通应用可申请 |
| `screenshot.pick(): Promise<PickInfo>` | d.ts `:66`；**无需权限** | 官方说明：**仅 2in1 13+**，「在其他设备中返回 801 错误码」；`pickRect` + `PixelMap`。**手机用不了**，不能作为回退 |
| `window.snapshot` / `window.getMainWindowSnapshot` | `window` 模块 | `window.snapshot` 只截当前应用窗口；`getMainWindowSnapshot` 按 windowId 截图并需 `CUSTOM_SCREEN_CAPTURE`，**官方文档未给出获取其它应用 windowId 的公开接口（未核实）** → 本预研不采用 |

**结论与边界**：

- `screenshot.capture()` 是「一步拿到 PixelMap」的更简单 API；有 `displayId`、只支持全屏、需要 `CUSTOM_SCREEN_CAPTURE` 运行时授权。
- 但它是**调用瞬间的屏幕**：在编辑器前台调用只能截到编辑器自己（含我们的 UI），**不能拿到游戏画面**。
- 官方文档**没有说它仅限前台**，也**没有说后台可以调用**。在应用退后台 / 长时任务内调用它是否成功，**未核实**；这是本预研新增的头号备选验证项（若成立，将省掉 MP4 与 AVImageGenerator，明显更优）。
- `screenshot.pick()` 因 2in1 限制，手机不可用——**不要把它当作「零权限截屏」方案**（官方 API 顶部的设备支持表容易误读，以「设备行为差异」和接口页的 `2in1 13+` 为准）。
- 官方 `screenshot-and-privacy-mode` 指南给出了 `requestPermissionsFromUser(['ohos.permission.CUSTOM_SCREEN_CAPTURE'])` + `screenshot.capture({displayId})` 的完整示例，可作为最小示例参考。

---

## 2. 从「一帧」倒推的最小链路（设计，不是实现）

### 2.1 为什么不能「在编辑器前台请求一帧」就够了

`AVScreenCaptureRecorder` 录的是整屏。要拿到「游戏画面」，用户必须离开编辑器进入游戏，再回来停止：

1. 编辑器前台点「抓取游戏画面（预研）」。
2. `createAVScreenCaptureRecorder` → 打开沙箱内临时 `.mp4` 的 fd → `init({fd, frameWidth, frameHeight, preset: H264_AAC_MP4, displayId: 0})` → 注册 `stateChange`/`error` →（可选 `setMicEnabled(false)`）→ `startRecording()`。
3. 系统展示录屏授权/隐私提示（**每次是否都弹、文案、可否勾选「不再提醒」，官方文档未说明，未核实**）。用户授权后状态 `STARTED`。
4. 用户切到游戏。**从这一刻起要保证应用不被后台回收**：按 §1.3，需 `audioRecording` 长时任务（`backgroundModes` + `startBackgroundRunning`）。记录 `onBackground` 时刻。
5. 用户切回编辑器（`onForeground` 时刻）→ `stopRecording()` → `release()` → 关闭文件 fd。
6. 用 `AVImageGenerator` 从 MP4 抽帧：**不能取最后一帧**（最后几帧是切回后的编辑器）。应在 `[onBackground, onForeground]` 区间内取（例如中点，或取 2–3 个候选让用户选），`AV_IMAGE_QUERY_CLOSEST`，参数用 `PixelMapParams` 原始宽高。
7. 得到的 `PixelMap` 通过 `image.ImagePacker` 存为 PNG 到现有 `bgFilePath()`（`EditorPage.copyAndLoadBackground` 已证明的沙箱背景路径），然后复用现有 `checkBackgroundRatio` / 比例确认 / `loadBackground` / `bgOpacity=1`。
8. 删除临时 MP4；释放 PixelMap/ImageGenerator；状态栏给结果。**任何拒绝/取消/中断都回退到现有 `PhotoViewPicker` 入口**。

> 用 `AVImageGenerator` 的 `AV_IMAGE_QUERY_CLOSEST` 而不是 `CLOSEST_SYNC`，是因为关键帧间隔不确定。抽帧时刻的误差、以及录屏从 `startRecording` 到第一帧的实际偏移，需要真机标定（未核实）。

### 2.2 现有仓库要改什么（仅列评估，不实施）

- `entry/src/main/module.json5`：为 EntryAbility 增加 `backgroundModes: ["audioRecording"]`（当前无此字段）；`KEEP_BACKGROUND_RUNNING` 已声明（`:12-14`）。
- `service/KeepAlive.ets`：目前只会 `startBackgroundRunning(ctx, ['bluetoothInteraction'], agent)`（`:140`），且用全局 `stopBackgroundRunning(ctx)` 收尾（`:159`）。要加一个**独立的录屏长时任务生命周期**（拿到新的 notificationId，不要停掉 BLE 任务；现有是否可并存未验证）。不要复用它单一 `running` 状态。
- 新增采集服务（建议放 `service/`）：状态机 `idle → preparing → recording → stopping → extracting → done/failed`；持有 fd、文件、时刻、recorder/generator；`try/finally` 清理；监听 `CANCELED`/`INTERRUPTED_BY_OTHER`/`STOPPED_BY_USER`/`STOPPED_BY_CALL`/`STOPPED_BY_USER_SWITCHES`；错误码按 `BusinessError.code` 记录。
- `EditorPage`：只加一个入口（放「更多」菜单，与现有「导入游戏截图」并列）和一个结果回调；**复用现有** `importBackground` 后续的尺寸/比例校验与加载路径（`EditorPage.ets:543-679`、`checkBackgroundRatio` / `confirmImportBackground` / `copyAndLoadBackground`），不要改现有 PhotoViewPicker 逻辑。
- 新增的 frame 抽取建议 `AVMetadataExtractor` 取时长/`AVImageGenerator` 抽帧，且**为 generator 另开一份 fd**（官方指南要求）。
- 隐私/合规：用户明确点击才录；提示「会录下整屏，仅抽取一帧后删除视频」；不自动上传；系统录屏胶囊存在时用户可随时停止；录屏失败/取消不报错阻断，状态栏说明并保留相册入口。

### 2.3 「只在编辑器前台请求一帧」这个最小方案的评价

| 理解 | 评价 |
|---|---|
| 只在编辑器前台调用一次，不切到游戏 | **抓不到游戏。** `AVScreenCaptureRecorder` 录的是当前屏幕，此时只有编辑器；`screenshot.capture()` 同理（抓到编辑器自身 UI）。不能解决 Issue 的目标 |
| 编辑器前台发起，切到游戏后 **≤5 秒内**切回（不申请长时任务） | 利用 FAQ 的「约 5 秒」宽限，**理论上能在极短往返中录到一点游戏画面**；但「约 5 秒」不是可用性保证，游戏加载/看清画面/切回的时间不可控，**只适合作为 spike 的省事路径**（先验证「能否取到游戏帧」），**不能作为产品方案**。是否可行未真机核实 |
| 编辑器前台发起 → 切游戏 → 切回，期间申请 `audioRecording` 长时任务 | **较完整的最小产品路径**；但需要 `backgroundModes`、第二类长时任务、系统授权弹窗、帧选择与抽帧，复杂度远大于现方案；当前未验证 |

**因此**：「编辑器中请求一帧」的最小方案必须额外假设「用户短暂切到游戏再切回来 + FAQ 的 5 秒宽限」或「长时任务」，两者都不是零成本。**结论保持：先 spike，不在本轮实现。**

---

## 3. 回退（不可变）

- **现有零权限保底**：`EditorPage.importBackground()` 的 `photoAccessHelper.PhotoViewPicker`（`EditorPage.ets:543-579`）；官方 `js-apis-file-picker`：「应用无需申请权限即可使用该接口」；`docs/13` 已把它定为最高优先级、确定可行。
- 任何 AVScreenCapture/screenshot 路径：用户拒绝授权（`SCREENCAPTURE_STATE_CANCELED`）、被其它录屏打断、被通话/系统停止、权限 201、设备 801、`screenshot.capture` 失败 → **不报错阻断**，状态栏给出原因，并**保留/打开现有相册导入入口**。不要自动再次弹录屏授权。
- 现有背景加载路径（`bgPath` / `SettingsStore.setEditorBgUri` / `loadBackground` / 比例提示）**保持原样**；新功能只在成功拿到帧后把 PNG 写到同一目标路径并走同一校验。新入口失败不得影响 `EditorPage` 既有 `bgPath` 与当前背景。
- 可随时删掉新入口而不影响 PhotoViewPicker；建议整个能力默认隐藏（开关/专业模式），验证通过后再决定是否给普通用户。

---

## 4. 真机验证清单（先做 spike，再决定是否实施）

> 前置：正常签名的 HAP、真实手机（API 26 / HarmonyOS 7.0 实机）、蓝牙已连接 K3 不影响录屏；目标游戏至少一款（如 PUBG 手游鸿蒙版），另测一款普通应用/桌面作为对照。所有结果留日志/截图，**不要把推测写成结论**。

**A. 权限与 API 可用性（决定「普通应用能不能用」）**
- [ ] 不声明 `CAPTURE_SCREEN`、不声明 `CUSTOM_SCREEN_RECORDING`，只加 `audioRecording` 后，`createAVScreenCaptureRecorder()`/`init()`/`startRecording()` 是否能走通；返回码/异常码是什么。
- [ ] `startRecording()` 触发的系统界面具体是什么（选整屏/窗口？隐私勾选？）；**每次**启动是否都弹、用户取消时是 `CANCELED` 还是 promise reject。
- [ ] 同一应用已有 BLE `bluetoothInteraction` 长时任务时，再申请 `AUDIO_RECORDING` 是否成功；通知栏显示什么；停掉录屏任务是否影响 BLE 任务。

**B. 后台行为（官方 FAQ 的实机核对）**
- [ ] 不申请长时任务：从退后台到录屏被停止/应用被挂起的**实际**时长；`stateChange` 收到哪个状态；录出的 MP4 是否可读。
- [ ] 申请 `audioRecording` 长时任务后：切到游戏 10s / 30s / 2min 再回来，录屏是否仍在；`onBackground` 至 `onForeground` 期间的帧是否连续。
- [ ] 锁屏、来电、被其它录屏打断（系统录屏、通话）、用户点录屏胶囊停止、账号切换 → 各自状态与清理。

**C. 帧质量与对齐**
- [ ] 切到游戏、停留 2~3 秒后切回，`stopRecording` 后用 `AVImageGenerator` 在 `[onBackground, onForeground]` 的中点取帧：是否拿到游戏画面（不是黑屏、不是编辑器、不是隐私遮盖）。
- [ ] 同一流程取「最后一帧」作反例，确认它确实是编辑器画面（证明必须按时间取中间帧）。
- [ ] 帧尺寸/旋转/宽高比与屏幕一致；`checkBackgroundRatio` 是否报错；与 5760×3240 画布对齐是否准确；系统导航条/状态栏/录屏胶囊是否进入画面。
- [ ] 录屏帧率与静止画面行为（SDK FAQ 提到静止时可能不出新帧）；画面静止/加载时取帧是否成功。
- [ ] 隐私模式窗口（密码输入、其它应用隐私窗口）是否黑屏；游戏是否禁止截屏（防录屏）。
- [ ] 临时 MP4 大小/时长（例如 5 秒 1080p、10 Mbps）与抽帧耗时；pixelmap→PNG 成功写入沙箱并复用 `loadBackground`。

**D. 备选 `screenshot.capture()` 线索**
- [ ] 声明并运行时申请 `ohos.permission.CUSTOM_SCREEN_CAPTURE`；在前台调用 `screenshot.capture({displayId:0})` 是否成功、返回 PixelMap 的尺寸。
- [ ] **关键**：在编辑器退后台、游戏在前台且存在长时任务时调用 `screenshot.capture()`，是否成功？成功则它比 AVScreenCapture 简单得多（无 MP4/无录屏提示），应改为优先路线；失败或权限被拒则记录错误码，继续评估 AVScreenCapture。
- [ ] `screenshot.pick()` 在手机上是否确实返回 801（文档说 2in1 才可用）。

**E. 授权体验与合规**
- [ ] 每次录屏授权弹窗的可接受度、文案、是否可永久授权；是否显示录屏胶囊/隐私指示；用户能否随时停止。
- [ ] 拒绝/取消后回退 PhotoViewPicker 是否无缝、状态栏文案是否清楚；是否会造成「以为在录屏」的误解。
- [ ] 临时文件删除（失败路径也删）；不保留、不上传、不写日志敏感内容。

**F. 现有回归**
- [ ] 现有 `PhotoViewPicker` 导入、比例提示、`bgOpacity`、清除背景、重启恢复（`SettingsStore.setEditorBgUri`）不受影响。
- [ ] 不改变 BLE 连接/长时任务/退后台 HID 行为（`EntryAbility.onBackground`、`KeepAlive`）。

---

## 5. 建议（当前不实施；通过再立项）

1. **本轮：不实施。** 保留 `PhotoViewPicker` 作为唯一入口。不在手机权限上做任何声明，不改 `module.json5`、不改 `KeepAlive`、不改 `EditorPage`。
2. 先用一个**最小 spike**（临时 Demo 页面/临时分支均可，不入主干）按 §4 验证。优先验证两件事：
   - `AVScreenCaptureRecorder` 在 `audioRecording` 长时任务下能否在后台（退后台切游戏再回来）录到可用的游戏帧；
   - `screenshot.capture()` 在后台 + 已授权 `CUSTOM_SCREEN_CAPTURE` 时能否直接返回 PixelMap（若成立，优先采用这条更简单的路）。
3. **若通过**：按 §2.2 作为 P3 增强实现（独立 service + 入口 + 复用现有背景加载）；保留 PhotoViewPicker 作为回退；先放到专业模式/设置开关，收集真机反馈后再考虑默认开放。
4. **若不通过**：记录失败证据（错误码/状态/日志/截图）到本文档续写；关闭 Issue #48 的「自动取帧」部分，维持现状。

**若通过后的粗估**：采集服务 + 长时任务约 1–1.5 天；`AVImageGenerator` 抽帧/时刻选择/保存与清理约 1 天；Editor 入口与回退/状态约 0.5–1 天；真机与回归约 1–2 天。合计约 **3.5–5.5 人日**（含设备调试的不确定性，非承诺）。无 `audioRecording` 长时任务时不要上线。

---

## 6. 未核实清单（不得当作已确认）

- [ ] 手机端 AVScreenCaptureRecorder 真机端到端可用性（权限模型已有官方文档支持，但未在本机真机运行）。
- [ ] 授权弹窗的触发频率/文案/是否可「不再提醒」；拒绝后的确切状态（CANCELED 与 promise 拒绝的先后）。
- [ ] `audioRecording` 长时任务与 `bluetoothInteraction` 长时任务能否并存；系统对「录屏类业务」的实际管控；当前仓库 `backgroundModes` 缺失的既有问题是否能申请成功。
- [ ] 切后台/锁屏/来电/其它录屏中断的实机状态；FAQ 的「约 5 秒」在不同机型的真实阈值。
- [ ] 从 MP4 抽样取帧的时刻准确性、性能、帧率（静止画面不出新帧）；游戏防录屏/隐私窗口是否导致黑帧。
- [ ] `screenshot.capture()` 能否在后台/长时任务内调用（官方未写前台限制，也未写允许）；若可以，是否算合规的「用户一次性授权」体验。
- [ ] 录屏是否默认带系统内录音频、是否需要/会收集 `MICROPHONE`、`setMicEnabled(false)` 的默认与效果。
- [ ] 本方案在平板/2in1 的表现（项目当前 deviceTypes 仅 phone/tablet；2in1 未声明）。

---

## 7. 信源（均为官方 / 本机一手；访问日期 2026-12-16）

- 本机 SDK：`/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/ets/api/@ohos.multimedia.media.d.ts`、`@ohos.screenshot.d.ts`、`@ohos.resourceschedule.backgroundTaskManager.d.ts`、`@ohos.window.d.ts`、`permissions.d.ts`；`.../toolchains/lib/PermissionDefinitions.json`；`.../ets/kits/@kit.ArkUI.d.ts`。SDK 版本以本机 `sdk-pkg.json` / 工程 `build-profile.json5` 的 26.0.0 为准。
- [AVScreenCaptureRecorder 接口](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/arkts-apis-media-avscreencapturerecorder)
- [使用 AVScreenCaptureRecorder 录屏写文件（ArkTS）](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/using-avscreencapture-arkts)
- [基于 AVScreenCapture 实现屏幕录制（ArkTS）](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/avscreencapture-screen-recording-arkts)（ArkTS 仅文件输出、与 C API 对比表）
- [录屏常见问题](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/avscreencapture-faqs)（后台约 5 秒、授权弹窗、隐私）
- [使用 AVImageGenerator 提取视频指定时间图像（ArkTS）](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/avimagegenerator)
- [@ohos.screenshot（屏幕截图）](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-screenshot)
- [截图与隐私模式（ArkTS）](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/screenshot-and-privacy-mode)
- [开放权限（用户授权）](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/permissions-for-all-user)（`CUSTOM_SCREEN_CAPTURE` 的级别/设备/起始版本）
- [屏幕管理简介](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/displaymanager-overview)（`Screen` 仅系统应用 + `CAPTURE_SCREEN`）
- [长时任务（ArkTS）](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/continuous-task)（`backgroundModes` / `startBackgroundRunning`）
- [应用文件选择器（PhotoViewPicker 所在模块）](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-file-picker)（应用无需申请权限）
- 仓库既有：`docs/13-interaction-redesign.md:46-56`、`docs/04-harmonyos-capability.md`、`EditorPage.ets:533-679`。
