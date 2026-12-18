# 第四轮工程/安全/性能/文档修复（#135–#142）

日期：2026-12-18。范围：第四轮深度审核工程类 issue #135–#142（安全/性能/资源/门禁/日志/分层/文档）。
本文记录**实际改了什么、验证到什么程度、哪些没做/转交**；未做项不写成已完成。

## 改动文件（均在允许写作用域内）

| 文件 | 涉及 issue |
|---|---|
| `entry/src/main/ets/mapping/CatalogSync.ets` | #135、#137A/B、#127、#128、#141 |
| `entry/src/main/ets/common/AppLog.ets` | #140B（sanitize 已补，clear() 原已有） |
| `entry/src/main/ets/ble/HjBleCentral.ets` | #140A/B、#116（仅 onRaw 的 hex） |
| `entry/src/main/module.json5` | #138 |
| `tools/validate-catalog.py` | #139A |
| `.gitattributes`（新增） | #139A |
| `tools/check.sh`、`tools/check.ps1` | #139B |
| `tools/run-selftest.mjs`（新增） | #139B |
| `README.md`、`docs/07-hos-app-standards.md`、`docs/34-ui-redesign.md`、`docs/README.md` | #142 |
| `docs/39-round4-eng-fixes.md`（新增，本文） | #142 |

未改：`common/KeepAlive.ets`（实际不存在，文件在 `service/KeepAlive.ets`，复核后无需改）、`common/EditStore.ets`、`HjSession.ets`、`DeviceHub`、`pages/**`、`view/**`、`editor/**`、`protocol/**`、`mapping/PresetCodec.ets`、`mapping/ConfigShare.ets`、`mapping/PresetSelfTest.ets`、`mapping/CatalogModel.ets`、config 资源 JSON —— 均不在本代理写作用域，按下文「转交/未做」记录。

---

## 逐 issue 状态

### #135 性能（CatalogSync 同步 IO / 全缓存复验）— **部分完成（异步化完成；复验优化未做）**

- `CatalogSync.sync()` 内部整条磁盘链路已改为 `@kit.CoreFileKit` 异步 API：`fs.access` / `fs.readText` /
  `fs.open` / `fs.write` / `fs.close` / `fs.rename` / `fs.mkdir` / `fs.rmdir` / `fs.unlink`，
  `CatalogSync.ets` 中已无 `*Sync` fs 调用（`grep` 复核 0 命中）。
- 具体改动函数：`readSyncMetaAsync`、`readCachedIndexAsync`、`cacheLooksCompleteAsync`、`listCachedAtAsync`、
  `writeCacheAsync`、`writeSyncMetaAsync`/`writeTextFileAsync`/`writeFileAsync`、`existsAsync`、
  `mkdirRecursiveAsync`、`renameAsync`、`rmdirIfExists`。旧的同步版 `readSyncMeta/readCachedIndex/
  cacheLooksComplete/listCachedAt/writeCache/pruneStale/ensureDir/fileExists/readTextFile/writeTextFile`
  已删除；死代码公有方法 `loadCachedGames()` / `listCachedPresets()`（#141，全仓 0 调用）一并删除。
- 逐份预置校验循环的每一次 `await fetchText` 都让出事件循环；不再有连续的同步读盘。
- **返回结构/签名不变**：`sync(...)`、`listCachedPresetsAsync(...)`、`loadCachedGamesAsync(...)`、
  `loadCachedPreset(...)` 等既有公开方法均保留原签名与返回结构。
- **未做**：`cacheLooksCompleteAsync` 仍然逐份读取+校验全部缓存预置（只是变成异步分片让出）；
  没有改成「仅校验变更/元数据缓存/后台校验」。原因：本轮优先保证语义不变（不引入新的缓存一致性风险）。
  后续若仍需减负，可考虑按 mtime/size 或持久化校验摘要跳过未变更预置。
- **转交其他代理**：`common/EditStore.ets:list()` / `isLocalMirrorName` 渲染路径同步读盘（#135B）；
  `pages/PresetPage.ets`、`pages/SettingsPage.ets`、`pages/EditorPage.ets`、`view/UsbDevicePanel.ets`
  中仍有同步 `EditStore.list()/load()`（不在本代理作用域，未改）。

### #136 资源 — **未做（转交）**

- `EditorPage` 离页续体仍加载 PixelMap：**由编辑器代理负责**，本代理未改 `pages/EditorPage.ets`。
- `UsbDevicePanel` 600ms 定时器离页不取消：**由设备代理负责**，本代理未改 `view/UsbDevicePanel.ets`。
- 本代理不声称已修这两项。

### #137 安全 — **部分完成（CatalogSync 范围完成；文本/文件/网络 JSON 上限转交）**

已完成（`mapping/CatalogSync.ets`）：

- **仅 https**：`SyncConst.URL_PATTERN = /^https:\/\/[^\s]+$/i`（原 `https?`）。`isValidSourceUrl(url)` /
  `normalizeSourceUrl(url)` 保持原签名，内部 `isSafeHttpsUrl()` 额外拒绝：
  - 带 userinfo（`user:pass@`）的 URL；
  - 环回/私网/链路本地主机：`localhost`、`0.0.0.0`、`127.*`、`10.*`、`172.16–31.*`、
    `192.168.*`、`169.254.*`、`::1`、`::`、`fe80*`（含 `[::1]:port` 风格）。
  - 依据：issue 给的安全默认。**未发现产品有 http 需求**（自定义源是可选功能，非法 URL 按未配置处理并回退
    内置 https 源）。若将来需要 http/局域网源，必须加显式开关+警告，不在本轮。
- **日志脱敏**：`safeUrl()` 只返回 origin（`https://host[:port]`），去路径/查询串/userinfo；
  `sync_meta.json` 的 `source` 同样只存 origin（`sourceKeyForMeta()` = `safeUrl()`），ETag 匹配按 origin
  比对；同一主机换路径只是拿不到 304、走一次完整比对，不会错误复用其它资源的 ETag。旧版写入完整 URL 的
  `sync_meta.json` 不会匹配新格式，首次会走全量比对（可接受）。
- **响应体上限**：`fetchText()` 对 200 响应正文按字符数设硬上限 `MAX_RESPONSE_CHARS = 2 * 1024 * 1024`
  （2MB）；超限时 `ok=false`、`text=''`、不进入解析/写缓存流程，并记 warn。注意：http 栈会先把响应收进
  内存，这里能在解析前拦截超大 body，但**不能阻止下载本身占用内存**（受限于当前 `http.request` 非流式 API；
  未改网络栈）。
- **转交**：`mapping/PresetCodec.ets` / `mapping/ConfigShare.ets` / `pages/PresetPage.ets` 的文本/文件/
  网络 JSON 大小与字段上限（issue #137B 列出的 `readTextSync(uris[0])`、`JSON.parse` 前无上限、keys 上限等）
  以及 `mapping/CatalogModel.ets` 的数组/字符串长度上限 —— 不在本代理写作用域，**未改**，需方案库代理配合。
  本代理的 `MAX_RESPONSE_CHARS` 只兜住 CatalogSync 自己的网络响应。

### #138 后台保活（backgroundModes）— **已完成（配置）；真机未验**

- `entry/src/main/module.json5`：`abilities[EntryAbility]` 增加
  `"backgroundModes": ["bluetoothInteraction"]`（#138 根因）。
- 复核 `requestPermissions`：`ohos.permission.KEEP_BACKGROUND_RUNNING` 原本已声明（现文件第 16 行），无需加。
- 复核 `service/KeepAlive.ets`（**注意：实际路径是 `service/KeepAlive.ets`，写作用域里写的
  `common/KeepAlive.ets` 不存在；按 issue 证据路径处理，本文件未改任何代码**）：
  - `backgroundTaskManager.startBackgroundRunning(ctx, ['bluetoothInteraction'], agent)` 与 SDK
    `@ohos.resourceschedule.backgroundTaskManager.d.ts:856` 的 `(context, bgModes: string[], wantAgent)`
    重载匹配（返回 `Promise<ContinuousTaskNotification>`，`await` 忽略返回值合法）；
  - `wantAgent.getWantAgent({ wants: [{ bundleName, abilityName: 'EntryAbility' }], actionType: START_ABILITY,
    requestCode: 0, actionFlags: [UPDATE_PRESENT_FLAG] })` 结构正确；
  - `stopBackgroundRunning(ctx)` 匹配 `:1081` 的 Promise<void> 重载；
  - `BusinessError` 已传入 `AppLog.warn(..., e)`。
  - 结论：KeepAlive.ets 无需改代码，缺的就是 `module.json5` 的 `backgroundModes`。
- **未验证**：真机长时任务申请是否成功、通知栏表现、后台存活时长 —— 需真机验证，不宣称已达标。
  `KeepAlive` 仍是申请失败只 `AppLog.warn` 返回 false，用户不可见失败状态（issue 建议的「用户可见反馈」未做，
  因涉及页面，不在作用域）。
- 同步更新了 `docs/07` 的长时任务/配置说明与 SDK 行号（原 771/1180 已过时 → 856/1321，本机 SDK 核对）。

### #139 门禁 — **已完成（代码/脚本）；`check.sh` 整体未运行**

- **#139A 哈希**：`tools/validate-catalog.py` 新增 `sha256_text_normalized(path)`：
  以文本模式（通用换行）读 UTF-8（兼容 BOM）后按 `\n` 重新编码再 sha256，供 `check_index()` 的
  `presetsHash` 复算使用。`build-catalog.py` 生成哈希用的是内存中 LF 文本，两边口径一致了。
  `gamesHash` 走 JSON 重序列化（与换行无关），无需改；rawfile 镜像字节比较在同一次检出下两侧行尾一致，保持原样。
  新增根 `.gitattributes`：`* text=auto eol=lf`；`catalog/**`、`rawfile/**`、`*.json` 等文本显式 `eol=lf`；
  `*.png/*.jpg/*.apk/*.ipa/*.d` 等 `binary`。
- **#139B 无头自检**：新增 `tools/run-selftest.mjs`（Node ≥22.7，`--experimental-transform-types`）：
  复制 `protocol/mapping/common/ble/service` 到系统临时目录 → `.ets→.ts` → 为 `@kit.*` 生成桩 →
  给相对 import 补 `.ts` → 跑纯逻辑自检；输出每组 `通过/总数`、失败明细；有失败退出码 1；
  Node 不支持退出码 2；`--list` 列组；`--keep` 保留临时目录；`--group=Edit,Macro` 可只跑指定组。
  覆盖组：Xiaoyao / Macro / Youyan / Edit / XyPresetBridge / Preset / Catalog / DeviceHub / Hj(deviceType=3)；
  **不含**需要 ResourceManager 的 `runPresetLibrarySelfTest`（无头环境无 rawfile 资源）。
  2026-12-18 实测（本代理改动后、并行改动之前）：Hj 105/105、Catalog 39/39 通过；其余组也在 HEAD 基线通过
  （用 `git archive HEAD` 对照：540/540，只是当时 Hj 组因桩缺 `ble.ScanDuty` 报错，现已补桩，Hj 105/105）。
  `check.sh` 在 build/lint/arkts 之后调用它；node 缺失或版本 <22.7 时打印明确「跳过（不计入通过）」。
  `check.ps1` 同步加相同步骤（PowerShell 版本未在本机实测，本机无 pwsh）。
- 没有改 `devecocli build` / `check lint` 的判定标准；**没有运行 `check.sh`**（避免并发改 build 目录）。
- 只读运行：`python3 tools/validate-catalog.py` → `ALL OK`（见下「验证记录」）。
- **未做**：把 `validate-catalog.py` 加进 `check.sh`（issue 建议的“至少把 validate 纳入本地门禁”——
  本轮未动，避免扩大门禁范围；如果需要可另开小改）。CI（`.github/workflows/catalog-validate.yml`）仍只跑
  validate，不含 build/lint/自检 —— 未改。

### #140 日志 — **部分完成（AppLog/HjBleCentral/docs 已改；pages/view 等转交）**

- `common/AppLog.ets` `sanitize()`：新增 `正在连接 [^\n]*?…` → `正在连接 <设备>…`（覆盖
  `HjBleCentral.emitState('正在连接 ${name}…')` 经 HjSession 进入日志/导出的路径）。原 `名称="…"`、
  `已连接：… 协议=`、MAC、长 hex、长数字规则保留；仍**不做全局「…」折叠**（注释已说明）。
- `ble/HjBleCentral.ets`：多处 catch 补传异常对象 / 补日志：
  - `startScan` catch、`connect` catch、`writeChar` catch：新增 `AppLog.warn(..., e)`（原先只
    `describeBleError` 给出文案，错误对象没进日志）；
  - `offScanListener`、`stopScan`、`cleanup` 中 `gatt.off`/`disconnect`/`close` 的清理 catch：补
    `AppLog.warn(..., e)`（保留“清理阶段非致命”注释）。
- `common/AppLog.ets` 的 `clear(): void` **原本已存在**（第 205 行），无需新增；`sanitize` 与
  `dispatchChange` 中的 `catch` 属「订阅者异常不能反向重入 AppLog」「非业务日志路径」，保持忽略并注释。
- 复核 `common/AppLog.ets` 的 `sanitize` 未覆盖宏名 —— `DeviceHub.ets:1129` 记录 `「${p.macro.name}」`
  的宏名仍会进日志（`DeviceHub` 不在本代理作用域，未改）；`HjSession.ets` 的 catch、`SettingsStore`、
  `EditStore`、`YouyanUsb`（15 处）等仍有疑点。**转交清单**：
  - 本代理作用域内已处理：`HjBleCentral`（上述）、`CatalogSync.existsAsync`（探测 catch 加注释白名单）。
  - 作用域外候选（粗筛：catch 后 7 行内未见把 error 当第三参传 `AppLog`，含合理清理/探测/helper 转码，需人工复核）：
    `ble/YouyanUsb.ets` 15、`pages/EditorPage.ets` 7、`mapping/CatalogModel.ets` 5、`common/EditStore.ets` 4、
    `common/SettingsStore.ets` 4、`mapping/PresetSelfTest.ets` 3、`mapping/PresetCodec.ets` 2、
    `pages/PresetPage.ets` 2、`protocol/XiaoyaoSelfTest.ets` 2、`ble/HjSession.ets` 1、`pages/InputPage.ets` 1、
    `pages/SettingsPage.ets` 1、`pages/EditorPage.ets`、`view/SafeArea.ets` 1、`view/UsbDevicePanel.ets` 1、
    `protocol/YouyanSelfTest.ets` 1、`protocol/XiaoyaoCodec.ets` 1、`protocol/XyPresetBridge.ets` 1。
    其中 `SettingsStore.ets:52/65/78/209`、`HjSession.ets:417`、`view/SafeArea.ets:94`、
    `EditorPage.ets`、`DeviceHub.ets` 宏名等为 issue 点名的重点。
  - 全仓静态规则「禁止新增无错误对象 catch」的建议未落实。
- `common/AppLog.ets` 已加 `sanitize` 的 `正在连接` 模式，但没有单元测试（仓库自检未覆盖 AppLog）。
- `docs/07:166` 已更正为真实脱敏规则（不再写「『…』折叠」）；`docs/34` 未涉及该句。

### #141 分层债/未用代码 — **部分完成（本代理作用域内清理；其余列为清单）**

- `CatalogSync.ets`：删除未用公有方法 `loadCachedGames()`、`listCachedPresets()`（及随之无用的同步 helper），
  只保留 `*Async` 版本（全仓无调用者）。
- 未做（不在作用域，清单已列于 issue；目前仍存在）：
  - 未用 named import：`ble/YouyanUsb.ets:19 YouyanBytes`；`pages/DevicePage.ets:6`、`pages/EditorPage.ets:14`、
    `pages/InputPage.ets:9` 的 `LinkKind`；`protocol/YouyanProtocol.ets:23 XyDeviceProfile`。
  - 未用私有常量：`pages/EditorPage.ets:328 SUB_POINT_VP`；未用公开方法：`common/DeviceHub.ets:676 disconnectUsb()`。
  - 未用 token / string key 的清理、view 承载 USB 业务/持久化、DeviceHub 上帝对象拆分、页面统一门面：
    都未改（`view/UsbDevicePanel.ets`、`common/DeviceHub.ets`、`pages/*` 不在作用域）。
- `docs/34:224` 已加 #142 更正说明（声明未完全落实）。

### #142 文档 — **已完成（事实性修订）**

- `README.md`：去掉「中英双语」过度承诺 → 写明「界面中文为主，仅 11 个框架级文案 key（12 处引用）有中英资源」；
  K3 从「主要验证型号」改为「统一设备模型改造后 K3 蓝牙写入链路尚未真机回归（见 docs/35 §6）」。
- `docs/07`：更新目录树（补 `editor/`、`DeviceHub`、`EditStore`、`mapping/Catalog*`、`ConfigShare`、
  `PresetSelfTest` 等）、AppStorage 例外（实有 `editor.pendingPreset`/`editor.pendingSavedName`/
  `last_applied_preset`/引导标记/布局档位）、颜色事实（`Color.Blue` 1 处；`Color.White` 38、`Color.Black` 1）、
  `brand_text` 新值（浅 `#A62C14` / 深 `#FF9278`）、string key 数 10→11（12 处引用）、
  HjSelfTest 102→105、`backgroundModes` 已声明、SDK 行号 856/1321、脱敏声明更正（#140）。
- `docs/34`：#142 更正 `YouyanBytes`/`LinkKind`/`XyDeviceProfile`/`SUB_POINT_VP` 未用项仍在（#141 清单）、
  `YouyanPage` 标注已删除（已并入 DevicePage/UsbDevicePanel）。
- `docs/README.md` 索引加本文件一行。
- **未做**：README 的应用名不一致（AppScope `键鼠助手`/`KeyMate`、`app_title` `HandJoy 键鼠助手`/`HandJoy KeyMate`、
  `AboutPage` 标题「关于」）未统一走资源（涉及 `AppScope`/`pages`/资源，不在作用域）。

---

## 额外完成（Lead 协作点）

- `CatalogSync.clearCache(filesDir: string): Promise<boolean>`（**public static async**）：递归删除
  `<filesDir>/catalog_cache`、同级的 `.staging` / `.bak` 残留；目录不存在视为成功；失败 `AppLog.warn` 返回
  false。供 #128 方案库「重置」清缓存调用。签名是 async（返回 `Promise<boolean>`，不是同步 `number|boolean`）。
- #127 原子写缓存：`writeCacheAsync` 先写 `<filesDir>/catalog_cache.staging/`（只含本次产物，天然无旧
  预留文件；不再需要 `pruneStale`），全部成功后再用目录级 `rename`：旧 `catalog_cache` → `.bak`，
  `.staging` → `catalog_cache`，最后尽力删 `.bak`；写 staging 任一步失败整目录丢弃、旧缓存不动；
  swap 失败尝试回滚。绕不过 `fs.rename` 在个别文件系统上对非空目录的约束时会在日志中明示。
- `AppLog.clear(): void` 原本已存在（第 205 行），可直接调用。
- #135/#137 的 `isValidSourceUrl(url): boolean` / `normalizeSourceUrl(url): string` 签名保持；其它既有
  公开方法签名/返回结构保持。
- #141 未用 `loadCachedGames()` / `listCachedPresets()` 已在本文件删除（0 调用者）。

## #116 的 BLE 性能项（本代理作用域可做的部分）

- `HjBleCentral.handleCharacteristicChange`：`hooks.onRaw` 的 hex 参数改为
  `AppLog.isVerbose() ? HjFrameBuilder.toHex(value) : ''`。依据：`onRaw` 全仓唯一消费者是
  `HjSession` 的 `AppLog.debug('gatt', ...)`，非 verbose 直接丢弃；省掉普通模式每帧 `toHex` 字符串构造。
- **未做**：`handleV1Frames`/`onFrame` 的 `toHex(frame.payload)` 仍每帧构造 —— 它随 `HjSession.pushInput(2, …)`
  进入 `InputPage` 的「事件流」，不是仅 debug 日志，不能只凭 verbose 门控就删除（会改变普通模式下的输入页
  展示）。`HjSession.ets:245` 的 debug 参数求值与 `:405-413 pushInput` 的 `splice` 均属设备代理作用域，未改。

---

## 验证记录（本代理实际运行的命令与结果）

| 命令 | 结果 |
|---|---|
| `python3 tools/validate-catalog.py`（改后） | `ALL OK`；`games 8 / packages 28 / presets 16 / keys 279`；1 条既有 WARN（pubgmhd_18x9 keys[11] 坐标 5% 容差内） |
| 临时副本模拟 CRLF（catalog + rawfile 全部 `\n→\r\n`）后同命令 | `ALL OK`（改前会 presetsHash 不一致/rawfile 镜像报错） |
| 旧/新哈希对比脚本 | LF 与 CRLF 归一化后 sha256 一致（`66b768fd…`）；旧原始字节哈希 LF≠CRLF（复现了误报） |
| `node --check tools/run-selftest.mjs` | 语法通过 |
| `node tools/run-selftest.mjs --list` | 列出 9 个组 |
| `node tools/run-selftest.mjs --group='Hj(deviceType=3)'` | **105/105 通过** |
| `node tools/run-selftest.mjs --group=Catalog` 等（本轮中途） | Catalog **39/39** 通过；DeviceHub 23/23、Macro 90/90、Youyan 55/55、Edit 92/92（在其它代理未提交改动之前/HEAD 基线） |
| `node tools/run-selftest.mjs` 整体 | 本轮中途 544/548+1 组异常；排查：`git archive HEAD` 基线 540/540 通过，失败来自**并行其它代理**当时正在改的 `XiaoyaoCodec/XiaoyaoModel/XyPresetBridge/PresetCodec/ConfigShare/EditorPage` 等（非本代理文件）；Hj 组异常已通过补 ConnectivityKit 桩修复为 105/105 |
| `bash -n tools/check.sh` | 语法通过（**未执行** check.sh，避免 build 目录并发写） |
| `node -e` 解析 `module.json5`（去尾逗号后 JSON.parse） | 通过 |
| Node 脚本复核 `sanitize('正在连接 …')` | 输出 `正在连接 <设备>…`（设备名不再原样保留） |
| Node 脚本复核私网/环回/userinfo 判定 | 127/10/172.16-31/192.168/169.254/localhost/::1/fe80/userinfo 全部拒绝；example.com / raw.githubusercontent.com 通过 |
| Node 独立模拟缓存 swap 逻辑 | 旧→新替换成功，staging/bak 无残留 |

## 未验证 / 已知边界

- **未运行** `devecocli build` / `check lint` / `check arkts`（按 Lead 要求统一跑）；`CatalogSync.ets` 改动
  是否能通过 ArkTS 严格编译**尚未经编译验证**（仅静态审读 + Node 逻辑复核）。
- **未运行** `tools/check.sh`（会触发 build）。`check.ps1` 的 PowerShell 语法本机无 pwsh，未实测。
- `run-selftest.mjs` 只是纯逻辑自检，不覆盖 UI/BLE 真机/资源加载；`runPresetLibrarySelfTest` 未纳入。
- `module.json5` 的 `backgroundModes` 效果需真机验证。
- 全仓 `run-selftest.mjs` 当前整体结果依赖其它代理未提交改动收尾；Lead 汇总后应整体再跑一次。
- 本代理改动后其它代理仍在同一工作区并发改文件；本报告只对上述作用域内文件负责。
