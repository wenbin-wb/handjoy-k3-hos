# 27 · 第七轮收尾修复（2026-12-17，无 Issue）

> 触发：用户「继续修复，还有 iOS 其独有协议项（音频/辅助触控/随机点击等）是什么？是不是也应该实现？」。
> 本轮做两件事：① 把第六轮 `docs/25` §4「未修/边界」里**不需要真机**的项继续修掉；② 把 iOS 独有协议项逐项查清并给结论（独立文档 **[docs/26](26-ios-only-protocol-review.md)**）。
> 无真机（未连 K3）。验证：build 0 Error / 0 告警；lint 0 error / 9 warning；arkts 0 error / 65 文件 / 22 声明型 warning；Node 自检 **102 / 90 / 54 / 79 / 89 / 70**（Preset 65→70，新增同步预算/取消纯逻辑 5 条）；validate-catalog ALL OK；build-catalog --check OK。

## 1. 在线同步：总超时 + 取消 + 防重入 + 元数据写失败

第六轮遗留：逐源 connect 5s / read 8s，但 3 源 ×（index + games + presets index + 16 份预置）最坏可等两分钟以上；且用户无法取消；`writeSyncMeta` 写失败被忽略。

**CatalogSync.ets**
- `SyncConst.TOTAL_TIMEOUT_MS = 60000`：`sync(filesDir, customUrl, cancel?, budgetMs?)` 默认 60s 总预算。
- 每次 `fetchText` 的 connect/read 超时都取 `min(基础值, 剩余预算)`（`capTimeout` / `remainingMs`）；换源前、每次请求返回后、逐份预置循环的每次迭代前都检查 `stopReason`：`cancel` → `cancelled=true` / `'已取消在线检查'`；`timeout` → `'在线检查超时（超过 N 秒），已中止'`。**超时/取消后不再换源，也不写缓存**。
- 新增 `CatalogSyncCancel`：`cancel()` 置 `cancelled` 并 `destroy()` 当前在途的 `HttpRequest`（`fetchText` 登记/清除），让 await 立即返回；`CatalogSyncResult.cancelled` 供 UI 区分「取消」与「离线失败」。
- `sync()` 静态 `syncRunning` 互斥：并发调用第二个立即返回「已有在线检查在进行中，请稍候」（页面已有 `syncing` 禁点，这里兜底）。
- `writeSyncMeta` 改为返回 boolean；`writeSyncMetaOrWarn` 在失败时 `AppLog.warn`（ETag 元数据写失败只让下次退化为完整比对，不影响本次同步成功）。`writeCache` 失败语义不变。
- 纯逻辑自检（`PresetSelfTest`，+5 条）：`remainingMs` / `capTimeout`（含剩余 0）/ 取消令牌幂等 / `stopReason` 的继续·超时·取消四态。

**PresetPage.ets**
- `checkOnline` 创建 `CatalogSyncCancel` 并传给 `sync`；状态文案「正在检查在线配置（最长约 60 秒，可点「取消检查」）…」。
- 检查中按钮变为 **「取消检查」**（可点，调用 `cancelOnlineCheck()`）；`aboutToDisappear` 也 cancel（销毁后不再改状态、白等网络）。`r.cancelled` → 「已取消在线检查」，不按失败文案显示。
- 取消/超时后 `syncing` 复位、`syncCancel` 清理，可立刻重试。

**验证（/tmp 临时脚本，不联网）**：stub `CatalogSync.fetchText` 后实跑 `sync`：10ms 预算 + 30ms 假请求 → 超时结果；在途 10ms 后 `cancel()` → `cancelled=true`；开始前已取消 → 直接返回；并发第二个 → 「已有在线检查在进行中」且第一个仍走完 3 源 × 1 次。全部 PASS（4/4）。

## 2. 缓存读取异步化（UI 线程不读盘）

- `CatalogSync` 新增 `loadCachedGamesAsync` / `listCachedPresetsAsync`（`fs.access` / `fs.readText` 异步），`loadCachedPreset` 也改异步读；抽出 `parseCachedGamesText` / `cachedPresetMeta` 让同步/异步共用同一套校验逻辑（不复制规则）。
- `PresetPage.loadList` 改用异步版；`hasCachedOnlinePresets` 改 async（失败文案判定也走异步）。
- 同步版 `loadCachedGames` / `listCachedPresets` / `listCachedAt` 保留（`cacheLooksComplete` 等同步流程内部使用）。

## 3. 文案与诊断分层

- `view/EditorHelpOverlay.ets`：排查流第 2 步「到「设备测试」页」→ **「到「按键测试」页」**（与 HelpPage/Dialogs/Index 统一；注释同步）。
- `pages/EditorPage.ets` 剩余诊断向文案按 `snap.developerMode` 分层（玩家版不带错误码/字节数/包头/固件细节）：
  - `readToEditor`：读取失败错误码；「数据不完整（N 字节）」；「包头声明长度 X ≠ 实际 Y」；「记录数为 0 但指令流非空」；`decodeError` 原文（玩家版 →「数据格式异常」）。
  - `doWrite`：编码超长字节数（玩家版「内容太长，已停止（避免写坏键盘）」）；写前读 M 失败错误码（玩家版「写前读不到原内容，未能备份（不影响配置 1）」）；写前回读失败错误码；「固件版本未知，按最新固件拼包」仅专业模式。
  - 已分层的（第六轮）：写入失败返回码、回读不一致差异字节、宏写失败槽位/返回码、未知 opcode 等保持。

## 4. 死代码 / 文档

- 删 3 个未使用导出：`MacroTestSummary`（MacroSelfTest）、`XyTestSummary`（XiaoyaoSelfTest）、`XyBridgeTestSummary` + `xyBridgeTestSummary()`（XyPresetBridgeTest，连带的摘要函数）。
- `docs/17`、`docs/19` 页首加「历史快照」注（当时数字不再代表当前；指向 docs/23/25）。
- README/HANDOFF 自检数字：Preset 65→**70**（同步 4→9），Edit 87→**89**（第六轮 saveAuto 回归），诊断页预置合计 102→**107**；新增 docs/26、docs/27 入口。
- `docs/25` §5 加一行「第七轮后 Preset 70 / Edit 89」。

## 5. iOS 独有协议项

见 **[docs/26-ios-only-protocol-review.md](26-ios-only-protocol-review.md)**（独立子代理 r7-ios 调研：armv7 定点反汇编 Capstone + 类/selector/文案链，Lead 复核）：逐项证据、可能含义、Android/K3 对照、建议分层。

**一句话**：这些「iOS 独有协议项」不是 K3 的 BLE 命令——它们全在 `ZWMfiController`，经 `sendPackData:` → `EADSessionController writeData:` 发出，是 **iOS 的 USB/MFi 通道**；`read*` 也要先发写请求。**没有任何一项同时满足「Android 一手有对应 + K3 BLE 有证据 + 用户价值明确」，所以本轮一项都没有实现。**

- **不是 iOS 独有（D 类，Android USB 有同命令号包）**：`switchReportMode` ↔ `z1.akd` (1,2)、`queryDeviceStatus` ↔ `z1.ajy` (2,80)、`queryUpdaterStatus` ↔ `z1.ake` (3,85)；`switchHidMode/switchReportMode` 的 xref 只在 `ZW2541Controller`（芯片通道切换），**不是 K3 HID/CONFIG**（HOS 用 V1 CMD 221 / V2 0xFFF6）。只需改 docs/24。
- **K5 专属（不做）**：音频（音量/EQ/开关）、亮度/显示模式、设备日志——`ZWBTDeviceAdvancedSettingsViewController.viewDidLoad` 的 `isK5` 分支才显示（非 K5 全部 setHidden:1）；K5 压枪/COD 系列、`writeK5GunMode:` 同属 K5。
- **iOS 系统鼠标指针专属（不做）**：`writeAssistiveTouchSwitch:`（`01 13 <v>`，即 iOS 辅助触控/鼠标指针）、`writeMouseViewResetTime:`（回中延迟）、鼠标指针发包间隔。
- **未证、低价值（不做）**：设备/鼠标工作间隔（`01 03/01 04`）、`readFlashLog`（`02 51`）、`readDeviceType`（`02 49`）、`setNewBle2Mode`、OAD。
- **唯一待证候选（B 类，最多 1 项）**：**随机点击范围**（`writeRandomDelta:` = `01 18 X Y 00 00`、读 `01 19`；非 K5 也显示）。但 iOS 只走 USB、Android 无等价、K3 BLE 是否认这条未知 → 本轮不实现；下轮先补 BLE 证据，再做真机 A/B（写前读原值、写后回读、重启确认、可恢复）。
- **「专业模式只读探测」也不做**：`read*` 同样是写一条请求；未证前把 USB payload 写 BLE 特征值等于猜协议。
- **附带发现（重要）**：docs/24 F1「iOS 会写 0x2010 当前压枪档」的 `writeGunConfigIndex:` 也在 `ZWMfiController`（USB）；BLE 侧 `changeHidConfigIndex…withCharacteristic:` 的 xref 只见 `ZW2541Controller` → **F1 的 BLE 调用链不充分**，已降为待证；下轮要加「设为当前档」前先补证据。docs/24 已加第七轮补记。

## 6. 未做 / 边界（第七轮后仍保留）

- **`0x2010` 写当前压枪档**（iOS F1）与 **`0x2001`**：仍需真机 A/B；且第七轮反汇编发现 F1 的写方法在 USB/MFi 类、BLE 侧调用链只见于 ZW2541Controller → 先补 BLE 证据再谈实现。写 0x2001 有上轮真机读 0x2103 失败的教训。本轮不做，避免未验证写入。
- **引导卡整块画布冻结**（第六轮保守方案）：真机确认观感；等价于「卡片外点画布无反应」，非穿透。
- **`gameId`** 无「新游戏数字 id」UI；只保留 mapping 自带值。
- **AppStorage 键字面量**：`@StorageLink('key')` 要求字面量，无法引用 `common` 常量；各页已加注释说明同名键，本轮不强行集中。
- **PageContainer 每页一个 SafeAreaWatcher + Index 自己的 header watcher**：Index 头部在 PageContainer 之外，需要独立监听；每页监听在 `aboutToDisappear` 已正确 `stop()`（第六轮审查确认），仅少量重复开销，不改为共享单例（跨页生命周期风险更大）。
- 真机项：横屏 AvoidArea、在线同步真机网络/权限、宏 0x2100 时序、新文案/对比度观感。

## 7. 验证（第七轮后，main + 本轮改动）

```text
devecocli build（清理后）          → BUILD SUCCESSFUL，0 Error / 0 告警
devecocli check lint                 → 0 error / 9 warning
devecocli check arkts                → 0 error（65 文件 / 22 条声明型 warning）
node /tmp/hj-harness/run-all.cjs     → Hj 102 / Xiaoyao 90 / Bridge 54 / Macro 79 / Edit 89 / Preset 70
python3 tools/validate-catalog.py    → ALL OK
python3 tools/build-catalog.py --check → OK
stub fetch 的 sync 测试（/tmp）       → 4/4 PASS（超时 / 在途取消 / 预取消 / 防重入）
```

## 8. 复现

- 自检新增项：`entry/src/main/ets/mapping/PresetSelfTest.ets` `runCatalogSelfTest()` 末尾 5 条（`#84 总预算…`、`#84 单次超时…`、`#84 剩余预算为 0…`、`#84 取消令牌…`、`#84 检查点…`）。
- 取消/超时逻辑：`CatalogSync.stopReason` / `remainingMs` / `capTimeout` / `stoppedResult` / `CatalogSyncCancel`。
- iOS 独有协议项：docs/26 的 grep/otool 命令清单。
