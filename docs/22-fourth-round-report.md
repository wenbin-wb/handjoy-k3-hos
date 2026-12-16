# 22 · 第四轮审核修复报告（#48–#82，2026-12-16）

> 范围：第三轮复审 #48–#79（33 项）+ iOS 对齐 #82（高优）。
> 结论：**已修复并静态/自检通过：全部 #48–#82**（#48 为预研，本轮不实施，结论写入 docs/20）。
> 构建：`devecocli build`（清理后 + 本轮）**0 Error / 0 告警**；lint **0 error / 10 warning**（既有 `@Component` 提示 9 条 + 新增 EditorMacroPanel 1 条）；`check arkts` **0 error（58 文件）**。
> Node 自检：**Hj 102 / Xiaoyao 90 / Bridge 54 / Macro 79 / Edit 87 / Preset 34**（较第三轮：Macro +24，#49/#51/#52/#72 等共 +33 分散在 Xiaoyao/Edit）。
> 真机 K3（8.5.898）：#80 M 写入、#82 宏写入 0x2100、#63 蓝点、#60 返回隔离、#61 捕获提示、#82-2/3/4 UI、#44/#47 回归 —— 见 §3。

## 1. 逐项

| Issue | 处理 | 主要文件 |
|---|---|---|
| #49 [高] 方向盘 walkOn=0 读回还原 1 | `decodeDirection` 先置 0，命中静步尾才 1；walkOn=0/1 decode→encode 逐字节回归（含后接 motion/keys）；225B 夹具仍一致 | XiaoyaoCodec / XiaoyaoSelfTest / EditSelfTest |
| #50 [高] GATT 超时后队列并发 2900011→-96 | 槽位 tail 等原生 settle（超时只影响逻辑返回，不释放槽位）；5s 宽限后强制 cleanup+重连；`doWriteStrict` 保留 BusinessError.code，2900011 200ms×2 重试；读/写/订阅入口 epoch 守卫。fake-gatt 26 PASS | HjBleCentral |
| #51 [中] validate 过严/过松 | 复刻 `acd.b` 分支：鼠标 1/10/17/20/7/8（不要求 keyToDevice，34..38 合法 EX 鼠键）、键盘 1/3/10/13/17/23/7/8 且 keyToDevice>0；容差 5%：>6048/3402 拒，(原值,上限] 仅 notes 不阻塞（不夹取）；18:9 出厂 5952 样本通过 | EditCodec / EditSelfTest |
| #52 [中] repeatSwitchDevice 丢失 + 畸形包 | EditMapping/EditStore DTO/JSON/fromXy/toXy/clone 透传 `repeatSwitchDevice`（默认 -1）；`readToEditor` 在 fromXy 前判 `decodeError` / `unknownOps`：非空则拒绝载入并提示（不覆盖 mapping/备份） | EditModel / EditCodec / EditStore / EditorPage |
| #53 [中] 空回读永远 -1 | 约定：`getLastMapReadError()` **0=读成功（含 0..10 字节空）**；失败 -2 超时 / -4 无通道 / 其它 BusinessError.code 原值（不折叠不取负）；EditorPage 仅 `err!==0` 拦截 | HjBleCentral / HjSession / XyUuids.describeError |
| #54 [中] init 代际守卫/失败清理 | `runInitSequence(seq)` 每 await 后校验；discover/enableNotifications/probe 代际校验；cleanup 增代际+清队列+parser；initTimer 超时与 discover catch → cleanup(true)+emitError+onConnectFailed；rssi 轮询校验 seq | HjBleCentral |
| #55 [中] 自动重连只在 onDisconnected | 新 `HjBleHooks.onConnectFailed(msg,seq)`：超时/异常/init 失败统一入口 → HjSession 排重连（attempt 去重、3 次上限文案）；旧 attempt 按 seq 丢弃 | HjBleCentral / HjSession |
| #56 [中] 冷启动 lastDevice 被清 | `ConnSnapshot.lastDeviceId/lastDeviceName`：init 从偏好灌入，connect 更新，snapshot 持续下发；Index 改读快照 | HjSession / Index |
| #57 [中] 重置本地设置删存档未告知 | 确认弹窗「同时删除 N 份本地存档与自动存档，不可恢复」（删前统计）；副标题同步；doReset 记日志 | SettingsPage |
| #58 [中] 教程 tid 映射错 | `tutorialTidForName()` 按 Android `b.java`：K3→976、Nano→979、Xmax/Handjoy-X→978；其它「暂无设置教程」 | SettingsPage |
| #59 [中] 预置「载入到编辑器」仅暂存 | 已连接：暂存后直接 push EditorPage 并 toast「已载入到编辑器」；未连接：明确「已暂存；连接后进入键位设置自动载入」；首页已连接卡补官方预置入口 | PresetPage / Index |
| #60 [中] 浮层/面板打开未隔离输入与返回 | handleInput：panelTab 非 0/1（4/5 浮层）在按下态跟踪后直接 return；onBackPressed 先关 4/5 浮层 → 再关 1 面板 → 才 busy/dirty；closeCfgPanel 重入保护 | EditorPage |
| #61 [中] 方向键捕获无反馈/不能取消 | DirKeyCell `expecting`：「等待按键…」高亮+accent 底；同格再点取消；同族键替换旧槽并提示；walkKey/普通键/开关键/疾跑键 在面板 dirHint 明确拒绝；切换/关面板清捕获 | EditorWidgets / EditorConfigPanel / EditorPage |
| #62 [中] 连续点击捕获态切功能项残留 | `onCfgItem` 开头清 repeatCapture/lockCapture/capturing/dirCaptureSlot/dirHint；捕获分支加当前类型门禁（7/方向/摇杆）；重捕获/恢复默认清 repeatSwitchDevice=-1 | EditorPage |
| #63 [中] type10 蓝点 endX>0 判定/z-order | 存在性 `type===10 && endX>=0`；子触点 ForEach 移到按键 ForEach 之后（蓝点在上）；x=0 仍存在 | EditorSubPoints / EditorPage |
| #64 [中] 深色 brand 正文对比度等 | 新 `brand_text`（浅 #1E64D6 / 深 #7FA8FF）；text_tertiary #5F6672 / #8B95A8；SegBtn 选中 accent 底+白字；页面 brand 文本改 brand_text（Editor/Input 同步）；对比度数值见 docs/18 勘误#3 | color.json ×2 / Widgets / 各页 |
| #65 [中] 高频路径整页重算 | InputPage：per-event @State 写→120ms 批处理，cursor/trail 50ms 采样；RSSI 仅值变化才 emit（HjSession 兜底） | InputPage / HjBleCentral / HjSession |
| #66 [中] DEBUG 无门控冲缓冲 | `AppLog.setVerbose(bool)`（仅 developerMode 记 gatt/protocol RAW）；固定环形 600；notify 100ms 合并；HjSession 在 init/setDeveloperMode 调 setVerbose | AppLog / HjSession |
| #67 [中] 诊断日志未脱敏 | AppLog.sanitize：MAC 留后 2 段、设备名/存档名 → `<已脱敏>`、长 hex → `<hex>`；hilog `%{private}s`；导出再脱敏；PresetLibrary 走 AppLog；EditStore 日志用 safeRef（长度+hash） | AppLog / PresetLibrary / EditStore |
| #68 [中] PixelMap/ImageSource/fd 泄漏、setTimeout 失控 | 编辑器背景释放旧 PixelMap、ImageSource finally release、清除/离开释放；fly/close 定时器句柄化并在离开清；诊断导出 fd try/finally + AppLog.error；mkdir 只忽略已存在 | EditorPage / DiagnosePage |
| #69 [中] catch 残留 | 本范围 `.catch` 传 e；业务 catch 补 AppLog(…, e)；全仓复算见 docs/18 勘误#1 | 各页 / PresetLibrary |
| #70 [中] 新组件 a11y | Toggle/Slider 加 accessibilityText（含当前值）；可点 Text/行 Role/Selected；日志操作/行 ≥44vp；SegBtn accessibilitySelected；ActionTile role/focusable | EditorConfigPanel / InputPage / Widgets / 各页 |
| #71 [低] 工程 | 锁文件移除 hypium/hamock；obfuscation 规则注释（enable=false，说明了为何不能直接开 property 混淆）；entry 移除空 ohosTest target；示例说明只能合并进 build-profile.json5；CI 边界在文档 | oh-package-lock.json5 / obfuscation-rules.txt / entry/build-profile.json5 |
| #72 [低] 存档健壮性 | 保留名 `__` 前缀 + 中文「自动存档」；游戏名 JSON（兼容旧 `id:name|`），`:` `|` 可存；Dialogs 错误提示；写入原子替换+失败回滚（不先删旧档）；save 失败不污染 updatedAt | EditStore / SettingsStore / Dialogs |
| #73 [低] 交互小问题 | 导入 toast 只在成功；导出 TRUNC+文件名清洗；Diagnose runAll await 异步库自检+isActive（重跑仍 45/45）；K3 激活说明仅 K3；typeName(16)=按键宏 | PresetPage / DiagnosePage / SettingsPage / EditCodec |
| #74 [低] 生命周期 | 编辑器/测试页 setConnectType 接返回值失败提示；编辑/测试页 onHidden 自动存档 + aboutToDisappear 共用 saveAutoIfDirty；#74B 已由 #44 resolveConnectType 覆盖；KeepAlive 状态机（未连接 no-op、竞态收敛、stop 失败重试 3 次、setConnected） | EditorPage / InputPage / KeepAlive |
| #75 [低] 连接低危 | connect 用 stopScanForConnect（stopScan(false)）不伪造 scanHit；onError 不再清 connecting；errorText 在 onConnected/onDisconnected/connect/scan 清；cleanup 清全；CJCZ 三态 type6 King/type3 Kmax/其它不产事件（write 门禁） | HjBleCentral / HjSession / HjProtocol / HjSelfTest / Index |
| #76 [低] 隐私序列号 | 文档/HANDOFF/截图/自检夹具：`4YN0***6147`、`3110***0581`、`5E:D6:43:**:**:**:**`；HjSelfTest 序列号夹具改合成 16 字节 → `abcd123456789ef10` | docs/shots / HjSelfTest / docs |
| #77 [低] 文档 12 处不符 | docs/18 加「第四轮勘误」12 条、docs/07、docs/14、docs/17、README、HANDOFF 数字/口径 | docs |
| #78 [低] Index.onPageShow 不触发 | Index `syncFromSettings()` 并入 HjSession 状态回调与 onPageShow；重置后 privacy/tier/权限实时同步 | Index |
| #79 总览 | 30 项均已修复/收口（本文件） | — |
| #80 [高] M 空间写入 + 核心功能 | **真机验证通过**（见 §3）：`0x2102`+header[3]=2 写入 M 成功，回读 225B diff 0，A 保持不变（225B 逐字节一致）；恢复 A/M 两个保存入口（确认弹窗区分、备份/回读按目标空间、M 写前读不到 2900099 按原版继续并明示未备份）；**按键宏可选下发**：宏库/macros 持久化、宏面板（新建/动作/校验）、绑定 type23、映射写成功后按 acv 顺序 `MacroCodec.encode → 0x2100`（槽位 0 起）并真机验证（见 §3）；docs/21 评估：宏可做（已做最小可用）、`0x2001`/22/25 为 P3、触摸注入平台不可行 | EditorPage / EditorToolbar / EditorMacroPanel(new) / MacroStore(new) / MacroModel / EditStore / EditCodec / HjSession |
| #82 [高] iOS 对齐 | ① 宏编辑+0x2100 下发（同上，参考 iOS HJKeyMacroView 文案与 Android acv/aby；单次/循环 runMode 仅本地元数据；终止键协议无读取点，未编码并在 UI 说明；最多 5 宏、鼠标键不可绑）；② 预置/我的配置每行「应用」一键写 A（确认弹窗+回读校验），「自动存档」保留名校验；③ DevicePage 配置 1–4 切换、Win/Ctrl+1..4 提示、从外设读取 4 组、复制存档 N 到当前配置（写 0x2011 整包；0x2010 只读不上写）；④ Index K3 开关提示与 iOS 三步排障文案；视角重置场景文案在 Android/iOS 一手源无对应对象，跳过 | PresetPage / DevicePage / Index / 宏相关 |
| #48 [优化] AVScreenCapture 预研 | **本轮不实施**（文档结论）：AVScreenCaptureRecorder 公开、无需 CAPTURE_SCREEN 权限，但只能录 MP4 无帧回调，需 MP4→AVImageGenerator 抽帧、且后台需 audioRecording 长时任务（与 BLE 长时任务并存未核实）；`screenshot.capture()` 可直接得 PixelMap（CUSTOM_SCREEN_CAPTURE，API 21+）但只能截前台（编辑器 UI）且后台调用未核实。保留 PhotoViewPicker 方案；给真机验证清单 | docs/20-avscreencapture-research.md |
| #48/#80 评估 | docs/21：宏「可视化编辑+绑定+下发」可行（本轮已最小实现）；0x2001/22/25 等为 P3；其余已覆盖/平台不可行；M 写入旧结论「仅 A 可写」为误读 | docs/21-feature-gap-eval.md |

## 2. 验证命令与输出（2026-12-16 第四轮）

```text
devecocli build（清理后）       → BUILD SUCCESSFUL，0 Error / 0 告警
devecocli check lint              → 0 error / 10 warning（新增 EditorMacroPanel @Component 1 条）
devecocli check arkts             → 0 error（58 文件，21 条既有权限 warning）
node /tmp/hj-harness/run-all.cjs  → Hj 102/102、Xiaoyao 90/90、Bridge 54/54、Macro 79/79、Edit 87/87、Preset 34/34
```

## 3. 真机（K3 8.5.898，Pura 80 Pro+，2026-12-16 16:40–18:00）

| 项 | 实测 |
|---|---|
| #80 M 空间写入（主线） | 写前读 M 返回 **2900099**（读不到）；确认「保存到外设（M 空间）」→ 写入 → 状态「写入M 空间成功并校验一致（225 字节）✅；写前读不到 M 空间（错误码 2900099），未能备份 M 原内容（A 空间不受影响）」；随后 `切换数据 → M 空间 → 载入` 成功「已读取M空间：22 个控件 + 方向盘」；再读 A：**225 字节与写前逐字节一致**（prefs `xy_backup_A` 前后相等）。→ M 可写，A 未被覆写。 |
| #82 宏（最小闭环） | 按键宏面板：新建「按键宏1」→ 添加点击动作（默认 15ms）→ 选中 Q → 面板「按键宏」→「绑定到当前按键：Q」→ 状态「已把「按键宏1」绑定到按键「Q」（保存到外设后占槽位 0）」→ 保存到 M → 「写入M 空间成功并校验一致（222 字节）✅；按键宏 1 个已写入 0x2100」；日志「宏写入完成：槽位 0，9 字节」「按键宏「<已脱敏>」已写入 0x2100 槽位 0（9 字节）」。**设备端宏实际生效未验证**（协议无宏回读，需手动试玩触发）。 |
| #63 蓝点 | 新键 A 改「按下抬起点击」后面板保存 → 布局中「松」在按键之后（上层）；拖动蓝点从 (1719,834) 到 x≈0 → 蓝点仍在 `Stack [0,764,89,904]`（未消失）。 |
| #60 返回隔离 | 切换数据浮层打开时按 Back → 仅关闭浮层（编辑器仍在）；再按 Back → 弹「未保存的修改」（保存并关闭/放弃修改）。 |
| #61 方向键捕获 | 方向面板点 W → 显示「等待按键…」高亮；再点 W → 取消（不再显示）。 |
| #82-2 | 官方预置页：每个预置行有「应用」；「我的配置」列出本地存档「默认数据(1)」并带「应用」。真机写了 M 空间（非 A 一键应用）；A 一键应用未真机点击（会覆盖用户 A 映射），复用同一 writeDeviceConfig 链路。 |
| #82-3 | 设备详情压枪区：「配置 1」…、「提供 4 组不同力度的配置；游戏中可按 Win/Ctrl + 1/2/3/4 切换配置。」、「正在编辑：配置 1」「从外设读取 4 组」「复制外设存档到当前配置（配置 1）」「存档 1..4」。读取/复制动作未真机点击（只读/写 0x2011）。 |
| #82-4 | 断开后首页显示「请确保 K3 开关在安卓/通用端，勿拨至苹果端。」；三步排障在扫描空态。 |
| #44/#47 回归 | 偏好 connect_type 在真机读为 0（HID）（本轮未调用显式切换；第三轮结束后为 1 → 来源未确认，可能用户操作）。临时进出编辑器/后台不写偏好逻辑未变。演示按键不再测。 |
| 屏幕/状态 | 退出编辑器回首页、已连接、HID；A 空间 = 用户上午调整的 225 字节（未改）；**M 空间现在有测试写入的 A 映射副本（225B）与 Q→按键宏1（222B，含宏 0x2100 槽位 0）**；屏幕休眠恢复失败（`power-shell timeout -r` 返回 failed），需用户在系统设置确认。 |

## 4. 边界 / 未验证

- #50/#54/#55/#65 仅 fake-gatt/Node + 静态；无真机弱信号重连注入。
- #48 不实施（见 docs/20）；`screenshot.capture()` 后台可行性、录屏长时任务并存未核实。
- 宏：设备端不验证效果；runMode/终止键不进字节（aby 不读；stopKeyCode 无读取点）；宏库随 mapping 存储（非 Android 全局 macro_touch.d）；validateForWrite 对「绑定宏但无动作/校验错/type23>5」偏严直接阻止保存。
- 视角重置场景化文案：Android/iOS 一手源未找到对应对象，未改。
- 真机测试写了 M 空间（A 未变）；如不希望保留 M 内容，可在编辑器读 M 后重写别的映射或忽略（M 原为读不到/未初始化）。
