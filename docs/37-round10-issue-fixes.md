# 37 · 第十轮 Issue 修复记录（#93–#97）

> 2026-12-18。输入：5 个新开 issue（#93 重构状态断层、#94 生命周期与状态错配、#95 UI 安全区/文案、
> #96 协议容量与循环宏、#97 编辑器细节）+ #96 评论。本轮只按 issue 逐条修复，不扩大功能面。
> 本轮**无真机可用**（`devecocli device list` → No active devices）：验证为 build/lint/arkts + 无设备自检，
> 真机路径留待后续（见 §4）。

## 1. 结论

5 个 issue 的指控经代码 + Android `1.30.3.3326` 一手源码核对后**全部成立**（少数描述有偏差的按源码修正，见各条），
已全部修复并在仓库内自验。修复分四层：

1. **协议容量**（#96）：`XyEncodeLimits`（整包缓冲 + 宏槽位）穿透 `XiaoyaoCodec` / `MacroCodec` / `MacroStore` /
   `DeviceHub` / `EditorMacroPanel` / `EditorPage`；`runMode=2` 循环宏按 `z1/yx.java:45-51` 编码；
   USB 鼠标键 type23 按 `z1/zc.java:197-208` 编码并加 `USB 固件 ≥ 8.11` 门禁。
2. **生命周期**（#94）：`YouyanUsb` 去掉共享 `reading` 哨兵；配置模式改「令牌 + 引用计数 + 串行队列」；
   当前生效方案按设备维度存储；重连预检、USB 轮询前后台暂停、重置清理补齐。
3. **状态闭环**（#93）：`doApply` 后 `applyFilter`；本地副本按 (设备, 游戏) 隔离并刷新时间戳；
   编辑器 `loadedSavedName` 贯通「保存当前存档」与 SaveDataPanel 预填；写入确认加机型不匹配警告；其余小项。
4. **UI/细节**（#95/#97）：底部弹层接 `SafeAreaWatcher`；工具栏按实测宽度 + 安全区夹紧、窄屏缩滑杆；
   属性面板左侧内边距不再扣左侧挖孔；过时文案与 USB 帮助；控件类型切换清脏字段；子触点点击复用 `openKeyConfig`。

## 2. 逐条修复

### #93 方案库 / 本地副本状态断层

| # | 问题 | 修复 |
|---|---|---|
| 93-1 | `doApply()` 写完只 `loadSaved()`，二级页 `gameSaved` 不刷新 | `doApply` 末尾补 `this.applyFilter()`（`PresetPage.ets`） |
| 93-2 | `DeviceHub` 单一本地副本被跨游戏覆盖、时间戳定格 | `mirrorSlotKeyFor(snap, game)` = `<type_serial>_g_<game>` 按游戏隔离；`saveLocalMirror` 生成带当前 `MM-DD HH-mm` 的名字（同分钟同名覆盖；跨分钟新名→成功后删旧名，旧 key 作「最近写入」指针供首页微调）；旧单份副本按 `lm.game === profiled.game` 迁移接续。**没有**再覆盖别的游戏文件 |
| 93-3 | 复制并微调后无法直接写回原副本；SaveDataPanel 名字总是空 | 新增 `@State loadedSavedName`（与展示用 `loadedFrom` 分离）在 doLoad/doSaveDialog 设置、其它载入清空；`EditorToolbar` 菜单置顶「保存当前存档（覆盖「name」）」→ `quickSaveLoadedArchive()`（复用 doSaveDialog）；SaveDataPanel 新增 `initialName` 预填 + 提示；写入确认/成功不再丢原存档名（USB 自动副本改名后跟到 `result.localCopyName`） |
| 93-4 | 其他机型方案复制进入编辑器后无隔离提示 | `confirmWrite()` 用 `DeviceCompat.mismatchText(mapping.deviceType, hubSnap)` 在 USB/BLE 确认弹窗都追加「这是 X 的配置，不适用于当前 Y…仍要按当前设备写入吗？」；`DeviceCompat` 新增 import |
| 93-5 | 一级页 loadList 静默 selectMeta；文件导入 readTextSync(uri)；UsbDevicePanel 不刷新/显示包名/不记生效方案 | `loadList` 在 `!detailSheetVisible` 时提前 return（仅详情打开才自动选中）；`importFromFile` 改 `openSync + statSync(fd) + readSync + TextDecoder`（finally close）；`DevicePage.onShown` 递增 `panelRefreshTick` → `UsbDevicePanel @Prop @Watch` 重读存档；`loadGames()` + `gameNameFor()` 把包名显示成中文游戏名；写入成功调用 `hub.rememberAppliedPlan(label)` |

### #94 生命周期与跨设备状态

| # | 问题 | 修复 |
|---|---|---|
| 94-1 | `YouyanUsb.reading` 哨兵会让重连后无读循环 | 删除 `reading` 字段与两处早退；`start*ReadLoop` 无条件启动，旧循环靠 `gen !== this.generation` / `stopRequested` 自退出 |
| 94-2 | Editor↔Input 的 CONFIG/HID 竞态 | `DeviceHub` 新增 `newConfigModeOwner(prefix)`、`acquireConfigMode(owner)`、`releaseConfigMode(owner)`；`configModeOwners` 引用计数，`configModeRequired` 由持有数派生；`enqueueConfigMode()` 以 Promise 链串行按最新状态收敛。EditorPage / InputPage 改用自己令牌（aboutToAppear/onShown acquire，aboutToDisappear release）。Input release 时 Editor 还持有时不再发 HID(0)。`setConfigModeRequired(false)` 仍可清空（设置页重置） |
| 94-3 | 首页「当前生效方案」单设备全局串显 | `SettingsStore.get/setLastAppliedPresetNameFor(key)`；`DeviceHub.appliedPlanKeyFor`（BLE deviceId / USB type_serial）→ `currentAppliedPlanName()` / `rememberAppliedPlan(label)`；PresetPage/EditorPage/UsbDevicePanel 统一走 hub；Index 用 `@StorageProp('last_applied_preset')` 仅作刷新信号，展示按设备读；USB 无记录显示「暂无记录（可在下方选择方案写入）」，BLE 仍「配置 1（常用 / 自动）」 |
| 94-4 | 重连绕过权限/蓝牙开关；USB 轮询后台不停 | 提取 `blePrecheckOk()`（权限 + 蓝牙开关），`toggleBleScan` 与 `reconnectLastDevice()` 共用；`DeviceListener` 新增 `onAppBackground/onAppForeground`，`DeviceHub.onApp*` 广播 → Index 停止/恢复 `stopUsbWatch`；interval 回调再加 `appInBackground || pathStack.size() > 0` 跳过（切出首页不空跑枚举） |
| 94-5 | 重置不清 `editor_bg*.png`、隐私清空却启动保活、提示矛盾；`onLost` 未复位 | `SettingsPage.clearEditorBackgroundFiles()` 用 `fileIo.listFileSync(filesDir)` 找 `editor_bg.png` / `editor_bg_*.png` 并 unlink；doReset 改为 `KeepAlive.setEnabled(...); KeepAlive.stop()`（Index 隐私同意按钮 `KeepAlive.start()` 恢复）；toast 改「请阅读并同意隐私声明后继续」；`YouyanSession.onLost` 增 `sessionSeq += 1; flashPending = false;` |

### #95 UI 安全区与文案

| # | 问题 | 修复 |
|---|---|---|
| 95-1 | 6 个底部弹层缺安全区 | PresetPage 自持 `sheetSafeWatcher`（4 个 sheet 的 Column padding 叠加 left/right/bottom）；`ConfigShareSheet`、`DeviceSwitcherSheet` 各自 `aboutToAppear` 启 `SafeAreaWatcher` / `aboutToDisappear` stop；Index `privacySheet` 复用 headerSafeWatcher 新增 bottom（左/右也叠加） |
| 95-2 | 工具栏拖动越界 + 属性面板扣错了左挖孔 | `EditorToolbar` 根 Row `onAreaChange` → `onWidthChange(w)`；EditorPage `toolbarWidth` 实测、`moveToolbarTo` 用 `usableW = canvasW - insetLeft - insetRight` 与 `(usableW - toolbarW)/2`；超出可用宽度时自适应把 `bgSliderWidth` 从 64 缩到最小 24（`Slider.width` 用 prop）；画布尺寸变化/清背景复位。`EditorConfigPanel` padding 左改 `EDITOR_CONFIG_PANEL_LEFT_PAD = 12`、只右/顶/底叠 insets；`cfgBadgeFallbackX` 同步 |
| 95-3 | 过时文案 / 缺 USB 帮助 / 「设置游戏名称」语义 | 菜单「切换数据（本地存档）」「切换数据（配置 1 / 2 / 本地存档）」；HelpPage/ConfigShare 的「预设」→「选择方案…」；HelpPage 新增 §3 USB 幽眼卡片并重排编号；EditorHelpOverlay §② 补 USB 幽眼段；菜单「设置游戏编号显示名（不改变『我的配置』归属）」+ Dialog 标题/说明同步 |
| 95-4 | EditorMacroPanel lint 注释 | 在 `@Component` 前补「必须 @Component + @Prop，@Builder 按值不刷新」的注释（lint 警告降到 14 条，0 Error） |

### #96 协议容量 / 循环宏 / 鼠标键宏

| 点 | 一手依据 | 修复 |
|---|---|---|
| 整包 500B/1000B | `z1/yv.java:104` `isK6K7 ? 1000 : 500`；`z1/yx.java:41` 宏 500 | 新增 `XyEncodeLimits { packetCap, macroSlotLimit }`；`XiaoyaoCodec.encode(cfg, screenMin, limits?)` 把 cap 贯穿 out/ins 及四个 part writer；`YouyanProtocol.encodeParams` 加 packetCap/slotLimit；`DeviceHub` 由 `ActiveCapabilities` 计算 `packetCap/macroSlotLimit/macroByteLimit/macroBufferCap`（BLE 300/5/250/300；USB D4 500/10/500/500；K6/K7 1000）。`USB_K6_PAYLOAD_MAX=1000` |
| 10 槽 | `z1/zn.java:21 g()=10`、`zo.java:276` | `MacroCodec.orderForDevice/slotIndexOf`、`MacroStore.collectDeviceMacros/slotOfMacro/normalizeLibraryOrder/bindingInfos/relinkReadback`、`XiaoyaoCodec.macroIndexMap/keysPart` 均有 `slotLimit` 参数；DeviceHub/EditorPage 传 `snap.capability.macroSlotLimit`；`EditorPage.MACRO_KEY_LIMIT` 变成兜底，实际 `macroKeyLimit()`；`EditorMacroPanel` 新 `@Prop macroSlotLimit/macroByteLimit/macroBufferCap`，校验/文案动态 |
| 循环宏 runMode=2 | `z1/yx.java:28-58` | `MacroCodec.encode`：先编码全部动作 → 若 runMode==2 且过滤 `cancelRepeat` 后非空：记 `d=w.length`、编码过滤后动作、写 `[34][d]`（0x22）→ `[00]`。`MacroAction.cancelRepeat` 建模并持久化（EditStore DTO）；`encodedLength` 计入循环二遍；`cloneAction`/DTO 同步。`MacroModel`/`MacroStore`/`EditorMacroPanel` 注释文案改为「循环已编码」 |
| 鼠标键 type23 | `z1/zc.java:197-208`、`584-606` | `XiaoyaoCodec.keysPart` 鼠标分支加 TYPE_MACRO_UTMAN：仅 `(deviceType & 256) != 0 && compareVersion(dev, 8, 11, 0) >= 0` 且 `macroSlot>=0` 写 `[136][a2][slot]`；`macroMouseDeviceCode()` 表 25→242、26→243、28→240、29→241、34→245…38→249。`EditCodec.validate(m, allowMacroOnMouseKey=false)` + `DeviceHub.usbMacroMouseAllowed(snap)`（USB && fw≥8.11）；`EditorPage.applyMacroBind` 对鼠标键按此放行/提示（D4 8.9.256 提示需 ≥8.11） |

### #97 编辑器状态残留 / 子触点动画

- `onCfgItem` 切 type 时：非 type23 → 清 `macroId/macroValid/macroIndex`；非 type8 → `points=[]`；非 type10 → `endX=endY=0`。
  `applyMacroBind` 从其它类型改绑 type23 时也清 `points/endX/endY`。
- `onSubPointTap` 查母键 `subPointCtrlOf(st)` 后直接 `this.openKeyConfig(c)`（与 `onKeyTap` 同一入口：清定时器 + 飞入动画）。

## 3. 验证（2026-12-18）

- `devecocli build` → **BUILD SUCCESSFUL**。
- `devecocli check lint` → **0 Error / 14 Warning / 0 Suggestion**。剩余为必要的 `@Component` 性能提示
  （`DesignComponents`/`EditorToolbar`/`EditorWidgets`/`UsbDevicePanel`/`Widgets` 等既有项）。
- `devecocli check arkts` → **0 error** / 22 条权限声明型 warning（ACCESS_BLUETOOTH / INTERNET / KEEP_BACKGROUND_RUNNING，既有）。
- 无设备自检（Node 24 `--experimental-transform-types` 转译纯协议/纯逻辑模块；@kit 走 stub，不改字节）：
  - Xiaoyao **101/101**（原 90，新增 11 条：#96 10 槽、500B 上限、USB 8.11 鼠标键 type23、8.9.256 不写、设备码表、28/29、decode 反查回读等）
  - Macro **90/90**（原 79，新增 11 条：runMode=2 字节 / cancelRepeat / 363B 500B 缓冲 / 10 槽贯穿等）
  - Youyan **55/55**
  - Edit **92/92**（原 89，新增 3 条：鼠标键 type23 默认拦 / allow 放行 / key28 分支）
  - DeviceHub **22/22**（原 16，新增 6 条：BLE/USB 容量、K6 1000B、8.11 门禁）
  - 合计 **360/360 通过**。
- 未验证（如实）：无真机，本轮所有交互/持久化/设备写入路径未在真机走查。重点待真机复验：
  - #94 配置模式令牌：Editor→Input→返回，USB ReportMode 应只发一次 1、返回不出现 0；退出 Editor 才 0。
  - #93 本地副本：两个游戏先后写入 D4 → 两份副本互不覆盖、时间戳更新；「保存当前存档」覆盖原副本。
  - #95 安全区：横屏左挖孔 + 底部手势条下弹层按钮可点；导入截图后工具栏窄屏自适应。
  - #96 循环宏/大包：USB D4 发送 >300B 包或循环宏，需在游戏中验证；D4 8.9.256 鼠标键宏被门禁拦住。
- 已知未做（非阻断）：#95-4 提到的深色画布 `Color.White` 收敛为资源令牌未做；`cancelRepeat` 已进模型/DTO/编码但 UI 暂无开关
  （本轮 #96 未要求 UI）；`MacroCodec` 顶部旧 `aby.java` 注释仍有部分历史表述（以函数内新注释与 `yx.java` 断言为准）。

## 4. 独立只读复核与补修（2026-12-18 20:00–20:40）

两位独立子代理（verify-round10 / verify-round10-ui）分别复核协议与 UI/生命周期，结论均为「有阻断，修后建议合并」。
已按复核意见补修并重跑 build/lint/自检（360/360）：

| 复核发现 | 处理 |
|---|---|
| **B1 阻断**：鼠标键 type23 的 242–249 只在编码表，decode 的 `KMC_RIGHT_WIN` 用 `keyFromDevice` 反查得到 0 → `decode→encode` 断链 | `XiaoyaoCodec.macroMouseKeyFromDeviceCode()` 反查（242↔25…249↔38），decode 在 `keyFromDevice===0` 时回查；加 `decode→encode` 逐字节断言 |
| **I1**：type23 的 28→240、29→241 因旧 `isMouseBranchKey`（b() 表）不含 28/29 而不可达，validate 还误报 usage 0 | `keysPart` 对 type23 增加 `macroMouseDeviceCode(keyCode)!==0` 即走鼠标键分支（其它 type 保持旧口径）；`EditCodec.validate` 的 mouseBranch 同判；`applyMacroBind` 的鼠标键门禁同判。加 28/29 encode 断言与 validate 断言 |
| **P1 阻断**：更改所属游戏后，旧槽指针仍指向已改归 B 的文件 → 再写 A 会删/覆写 B 的存档 | `saveLocalMirror` 取 oldName 后先 `EditStore.load` 确认 `game === profiled.game`，否则清 oldName（不删、不复用） |
| **P2**：#93-4 的「未保存的修改 → 保存并关闭/发送并关闭」绕过 confirmWrite 的 mismatch 警告 | `requestClose()` 弹窗消息同样拼 `DeviceCompat.mismatchText(...)` |
| **P3**：旧单份副本迁移只在升级后先写同一游戏时生效 | 若 legacy 属于别的游戏，先把它登记回该游戏的 slot 指针，再让设备级指针让位新写入 → 之后写该游戏仍会接续旧文件 |
| **P4**：#94 在子页面暂停轮询后无补偿刷新（插拔失明） | DevicePage/PresetPage/EditorPage/InputPage 的 `onShown` 各补一次 `hub.refreshUsbAccessory()`（每次显示做一次配件检测） |
| **P5**：重置后 KeepAlive 仍可被 BLE 重连 `setConnected→start` 重新拉起（隐私未同意） | doReset 改 `KeepAlive.setEnabled(false); KeepAlive.stop()`；只在 Index 隐私同意按钮按偏好 `setEnabled(true); start()` 恢复 |
| 次要：InputPage 退出日志在「Editor 仍持令牌」时仍写「恢复普通模式」；archiveNote 说“不会自动更新本地存档”不准 | `InputPage` 用 `hub.configModeStillRequired()` 区分日志；archiveNote 改为「可点保存当前存档同步（USB 自动副本按设备/游戏另行更新）」 |

### 复核提出、本轮未改（如实留档）

- **I2 record count 口径**：新 `z1/zc.java` 的 `d.b()/d.c()` 计数对 type23 与旧 `acd.java:225 恒 +1` 并不一致
  （键盘分支 m 条宏净 m−1、鼠标分支净 m、无宏净 −1），本仓 `keysPart` 仍按旧口径 `records += 1`。
  这是上一轮就有的全面计数模型差异（除 type23 外 type20 等也可能受影响）、不是本轮新增；本轮 #96 未提出。
  未擅自改（无真机、无法验证设备是否依赖该字节），留作后续专项核对。
- **type23 + keyCode 27（鼠标中键）**：new zc 用 `a()` 返回 3 走鼠标分支并受 USB≥8.11 门禁；本仓仍走旧键盘分支（写 [136][3][slot] 不受门禁），属同类既有差异，未扩大改动面。
- 旧 `last_applied_preset` 全局值未做 per-device 迁移（升级后首次写入前 BLE 首页回退「配置 1」），可接受。
- 极端窄屏 `bgSliderWidth` 到 24 仍超可用宽时只保证居中，不再降级；`onWidthChange` 的实际收敛需真机观测。
