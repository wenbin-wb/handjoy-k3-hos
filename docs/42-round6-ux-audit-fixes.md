# 42 · 第六轮「体验、UI、交互」深挖审计与新 issue 修复（#169–#186）

> 2026-12-19。在完成 #93–#167 之后，用 6 个只读审计代理分别从「端到端用户旅程 / 视觉与响应式 / 编辑器交互 / 鸿蒙平台原生体验 / 感知性能与动效 / 无障碍与文案」六个维度做了一轮**更偏体验**的深挖，
> 去重后新开 18 个 issue（#169–#186），本轮全部修复（PR 见仓库历史）。

## 1. 结论

- `devecocli build` → BUILD SUCCESSFUL
- `devecocli check lint` → 0 Error / 14 Warning（原有 `@Component` 性能提示）
- `devecocli check arkts` → 0 error / 24 warning
- `node tools/run-selftest.mjs` → **825/825** 通过（12 组）
- 真机：HUAWEI Pura 80 Pro+（LMR-AL10 / API 26），安装 `62e320a` 后逐项走查，见 §6（部分项通过、部分项因需清数据/撤权限未验）。
- 独立复核：两名只读复核者（编辑器侧、设置/隐私/交互侧）对本轮 diff 复核（见 §4）。

## 2. 本轮 18 个 issue 与修复

### 安全 / 隐私 / 设置

| Issue | 问题 | 修复 |
|---|---|---|
| #169 | 破坏性确认框把危险动作放在 `primaryButton`；SDK 说弹窗获焦时 primaryButton 默认响应 Enter → 误删/覆盖/重置 | 各页破坏性确认统一「取消 = primaryButton + defaultFocus，危险 = secondaryButton(危险色)」；编辑器的未保存退出改用 `AlertDialogParamWithOptions.buttons`；删掉错误的“默认焦点是取消”注释 |
| #170 | 隐私声明仍称“仅申请蓝牙、网络、后台保活”，未披露新增的 GET_BUNDLE_INFO / VIBRATE | 三份 `privacy_content` 补披露查询已安装游戏（仅判断候选包是否存在）与写入成功触感；权限清单写全 |
| #171 | 重置本地设置后普通模式不重新弹隐私声明（只在 developerMode 变化时同步） | `AppStorageKey.RESET_SEQ` + SettingsPage.doReset 递增 → Index `@StorageProp('reset_seq') @Watch` 重读 privacyAgreed 并弹隐私层 |
| #177 | 同意隐私后即无条件弹蓝牙权限；点扫描授权成功后不续扫；拒绝后无引导 | 权限按需在扫描/连接时请求；`requestBlePermissionThen` 授权成功自动续跑；`PermissionUtil.PermRequestResult` 解析 `authResults`/`dialogShownResults`，区分「不再弹窗」→ `requestPermissionOnSetting` / 提示框；DevicePage 重连也走权限 |
| #178 | 切换设备无显式「设为当前设备」；首页「当前生效方案」实为上次写入且 BLE 无记录兜底「配置 1」 | DeviceSwitcherSheet 非当前设备加「设为当前设备」按钮（留在面板），设备信息/设置恢复纯导航；首页文案改「上次由本应用写入」+时间并注明非回读；无记录显示「未记录」，删 FALLBACK_PLAN_NAME |
| #179 | 设置页 Toggle / Dialogs Slider、Checkbox 等仍为系统亮蓝 | SettingsPage 3×Toggle `selectedColor(brand)`+`switchPointColor`；Dialogs Slider 三色 + Checkbox selectedColor；EditorConfigPanel 两个 Slider 用 editor 令牌 |
| #182 | 「更改所属游戏」在旧详情面板上叠第二层底部面板（两个把手/两个 X） | openGamePicker 先关详情并记来源；`closeGamePicker()` 统一处理遮罩/X/返回；取消恢复详情；pick 成功清标记 |
| #184 | 二级页文案墙（同一句规则重复三遍、三层标题） | 删 Section 内重复说明，规则只留一句；未按设备筛选收为副标题 chip；我的配置说明/空态精简；未归类 Section 标题去重；二级导航标题用游戏名 |
| #186 | 蓝牙扫描 CTA 用 Wi‑Fi 图标 | Index 3 处 `sys.symbol.wifi` → `sys.symbol.bluetooth` |

### 编辑器

| Issue | 问题 | 修复 |
|---|---|---|
| #172 | 恢复默认/恢复自动存档后 markClean + 清空撤销 → 关闭不提示也不写自动存档（静默丢失）；「放弃修改」仍写草稿 | `dirtyForced` 让恢复后保持未保存并提示“仅画布已恢复，尚未写入键盘或本地存档”；放弃修改设 discardAutoOnExit 并清 auto；aboutToAppear 检测自动存档弹「恢复草稿/忽略并删除」；载入/回读成功清过期 auto |
| #173 | 保存到本地选已有存档直接覆盖无确认 | `doSaveDialog` 名字已存在且非当前 loadedSavedName → 覆盖确认（取消 primary/覆盖 secondary 危险）；保存面板加同名警示；改名即另存 |
| #174 | 新按键全落在画布正中一个点，重叠后下层选不中；旧文案与错开行为矛盾 | `nextNewControlCenter` 按 48vp 方形环级联错开并避开已有控件/摇杆/方向盘/视角（clamp）；`addControlAtFreeSpot` 用于物理键/宏键两处；更新过期文案 |
| #175 | 拖拽每帧全量 `touch()` + 即使无线也重绘 Canvas（#164 只修了 build 路径） | EditorLineLayer 内容签名比较，未变不重绘；syncLinkLines/rebuildMergedCanvasLines 相同不赋新引用；磁吸去临时数组、参考线真变才更新；拖拽 move 改增量 sync（不动画布全量 sync），结束/取消 `touch()` 兜底；onAreaChange 补 syncLinkLines |
| #180 | 已有控件的配置进入时仍被引导卡全屏冻结；USB 模式隐藏「使用帮助」入口 | 引导仅在 `!hasCanvasContent()` 且无截图/未 dismissed 时全屏；已有控件用底部非阻塞 `EditorGuideBanner`；USB 菜单恢复帮助入口，EditorHelpOverlay 按 usbMode 重排/过滤章节 |
| #181 | 撤销覆盖不全：改类型/点位/上/下车/方向键/静步键/捏合半径/滑杆/宏等不入栈，撤销会回退更早拖动 | 修改前补 `pushUndoSnapshot()`：applyCfgItemType/setPointCount/setUpmouse/applyDirKey/applyWalkKey/setMotionLockRun/按键重绑/摇杆与方向盘捏合起手/宏增删改绑定；两个滑杆用 `SliderChangeMode` Begin/End/Click 做一次拖动一个快照；修正无障碍文案 |
| #183 | 顶部状态/摘要文字直接压在游戏画面上（无底板、单行截断）；按键节点 10fp 低对比 | 顶部状态行加深色底板，maxLines(2)，调整顶距/安全间隔；按键文字 11fp + textShadow，40vp 视觉 + responseRegion 44vp 热区（飞行按键同步） |
| #185 | 「保存 / 更多」10–13 项单级平铺菜单，主写入与调试项混在一起 | 改 `Menu` + `MenuItemGroup` 四组：写入设备 / 数据与恢复 / 截图与显示 / 帮助与调试；调试项（技术信息/演示按键）仅专业模式显示，入口保留 |

### 性能 / 平台

| Issue | 问题 | 修复 |
|---|---|---|
| #176 | DiagnosePage 733 项自检同步串行约 1s 冻 UI | `runAll` 按 8 组 `await` 宏任务让出，进度文案「正在运行自检 n/8 组：…」；新增 `selfTestRunId` 代次 + isActive 防离页/重跑串写；顺序与结果不变（733 项） |

## 3. 测试与验证

- #176 自检顺序/733 总数用临时脚本逐组实调验证；其余主要为 UI 逻辑，无新增 runner 用例（UI 文件不在无头自检 COPY_DIRS 内）。
- `node tools/run-selftest.mjs` → 825/825（改动前后一致，协议层未受影响）。
- build SUCCESSFUL；lint 0 Error / 14 Warning（修复了 DiagnosePage 的一条 state-in-loop 新 warning，改 updateSelfTestProgress 封装）；arkts 0 error / 24 warning。
- 真机：只验证到「安装、启动成功（Smoke PASS）+ 首页/设置/方案页截图」；本轮修复后的新版本未真机安装。

## 4. 独立复核

两名只读复核者分别复核编辑器侧（#172–#175/#180/#181/#183/#185 与 #169/#179 的编辑器部分）与设置/隐私/交互侧（#169 非编辑器、#170/#171/#176–#179/#182/#184/#186）。

复核发现并已在合并前修正：
- **#180 回归（review-r6-a）**：`guideCardVisible()` 改为 `!hasCanvasContent()` 后，`canvasArea()` 里 `!guideCardVisible()` 的空画布居中提示会在「已有控件 + 无截图」时露出（与 banner 冲突）。已把该条件改为 `!hasCanvasContent() && !guideCardVisible()`。同时 `resetUndoHistory()` 补复位 `sliderUndoOpen`。
- **#178 阻断（review-r6-b）**：移除隐式 `switchActive` 后，双连接时对非当前设备点「设备信息/设备设置」会进入按 active 快照渲染的 DevicePage（可能误操作另一台设备）。已把非当前设备的「设备信息/设备设置」按钮隐藏——必须先点「设为当前设备」，再进入设备页。
- 其余次要点（如 #176 重新运行按钮 loading 期间未置灰、#184 导航标题与页内大标题重复、applyCfgItemType 重复点击会压空快照）记录为后续清理，不阻断本轮。

## 5. 复核发现 / 已知残留

**本轮未修、但值得后续排期的更深体验项**（来自六路审计，已去重，按建议价值排序）：

1. BLE 断连时 `KeepAlive.setConnected(false);stop()` 在 2s 重连之前就执行，且无 `continuousTaskSuspend`/`continuousTaskCancel`/ACL 状态监听 → 后台保活可能在断连瞬间失效；建议按官方长时任务指南补监听与断连主动扫描重连（2–3 人日，需真机）。
2. 未启用 UIAbility 备份恢复 / `Navigation.recoverable`；进程被回收后回不到原页面，自动存档入口仍藏在菜单（1–2 人日）。
3. 分屏/折叠/旋转后断点不重算（无 `windowSizeChange`）；编辑/输入页未 `setWindowKeepScreenOn(true)`（约 0.5 日）。
4. 自建底部面板（游戏选择、分享、详情等）仍是 Stack + 假拖拽条；仅编辑器帮助迁了 `bindSheet`。可先迁 DeviceSwitcherSheet / ConfigShareSheet。
5. 未注册系统「分享图片」到编辑器（PhotoViewPicker 路径仍是唯一入口）。
6. BLE 首页「微调当前键位」打开空画布（不读当前键位）；建议自动读取当前槽或首屏给「读取键盘当前键位」。
7. 「写前自动备份」只写不读、无恢复入口。
8. 写回键盘 ≠ 保存「我的配置」：写成功后 dirty 清掉但本地存档未更新，退出不提示；之后写入旧存档会覆盖。
9. 写入中无阶段进度（busy 只有静态文字），PresetPage 部分入口（closeGame/search/import/checkOnline）未完全锁。
10. 写成功仅 2.6s toast、无「去测试 / 回游戏 / 微调」的常驻结果面板。
11. 输入事件 100Hz+ 即使 InputPage 未打开也格式化/建行/广播；隐藏页仍订阅整份快照、Index 2s 定时器空转；自动存档击穿 EditStore.listCache、内置预置每次双解析。
12. 宏编辑器仍是手动坐标表（无画布取点/预览/排序/复制），错误文案泄漏源码术语；引导卡「不再提示」全局标记。

> 上述 backlog 未写入 GitHub issue（避免新建未修 open issue），保留在本文件；如需跟踪可后续一条条开单。


## 6. 真机验证（2026-12-19 13:20–14:05，HUAWEI Pura 80 Pro+，K3 蓝牙已连接）

安装版本 `62e320a`（PR #187 / merge `0d3ae92`），versionName 2.2.2 (versionCode 1000401)。截图证据在 `/tmp/hj_r6_shots/`（本机临时目录）。

**通过**：
- **#178** 首页显示「上次由本应用写入 / 未记录」+「仅记录本应用最近一次写入，不是设备回读；在键盘上切档不会同步这里。」，不再出现假「配置 1」。
- **#186** 首页蓝牙扫描按钮为蓝牙图标（不再 Wi‑Fi）。
- **#179** 设置页「自动重连 / 后台保活」两个 Toggle 已变为深红主题色（原系统亮蓝）。
- **#184** 和平精英二级页已去掉重复三遍的说明，只留标题下一句；官方预设标题右侧为「2 个适用 / 共 2 个」；导航标题显示游戏名。
- **#185** 「保存 / 更多」菜单出现「写入设备」「数据与恢复」分组头（`MenuItemGroup`）。
- **#183** 编辑器顶部状态条有深色底板，状态文字可读。
- **#181** Tab 键类型「普通点击」→「按下点击」→ 点撤销（状态栏「已撤销上一步操作」）→ 再打开属性显示「普通点击」（回退了该步）。
- **#173** 保存到本地选中已有存档「备份」→ 红字警示「已存在同名存档『备份』，点『保存』会先确认是否覆盖」→ 点保存 → 弹「覆盖已有存档？」对话框；取消为蓝色默认焦点（#169），未实际点覆盖保存。
- **#169** 破坏性确认对话框的取消为默认焦点（蓝色），危险动作为红色 secondary；未接外接键盘按 Enter 实测。
- **#172** 改类型后按返回 → 弹「未保存的修改」三按钮（继续编辑 / 保存并关闭 / 放弃修改）→ 点放弃修改返回 → 再从「编辑」进入，显示「已加载存档：官方预设 · 副本（2）...」，未出现已放弃内容的草稿提示。注：该入口带 pendingSaved，本来也会跳过草稿提示，此路径只验证「放弃后可正常重入」。
- **#182** 详情 → 更改所属游戏 → 只出现一层选择面板（单个把手/X）；按返回恢复原详情面板。
- **#176** 诊断页 770/770 全通；点「重新运行自检」后仍 770/770。
- **#175** 拖拽 Tab：位置从 (135,1093)-(275,1233) 移到 (339,1031)-(479,1171)（落点接近拖动终点）；撤销后回到原位。

**本轮未在真机验证**（保留到后续）：
- **#171** 重置后重新弹隐私声明（重置会清本地数据，真机上未点）。
- **#177** 蓝牙权限按需申请 / 授权后续扫 / 拒绝分流（需先撤权限重走授权）。
- **#174** 新按键级联错开（物理键添加无法在自动化中触发；「添加」菜单只有方向键/摇杆/视角）。
- **#180** 引导卡/指引条（当前测试配置有对齐截图，未构造「有控件无截图」场景；空画布进入时因仍有旧截图也未展示全屏卡）。
- **#170** 隐私声明权限文案（需重置/首次同意）。
- **#176** 「正在运行自检 n/8 组」进度文案未能截到（诊断 770 项在截屏返回前已完成）。
- **#175** 拖拽帧率/跟手只验证了最终位置与撤销，未量化性能。

补充观察：首次进入时因蓝牙键盘未就绪出现「连接超时（15 秒未连上）」错误提示（既有行为，非本轮回归）；随后 K3 连接成功、首页/编辑器正常。

### 6.1 补验（2026-12-19 17:42–18:00，真机重连后）

- **#180 补验并通过**：荒野行动 → 官方预设 → 复制并微调（生成副本(3)，19 控件）→ 保存/更多 → 清除对齐截图 → 底部出现提示条「还没导入对齐截图：可继续编辑…」+「导入截图 / 不再提示」，不是全屏冻结。
- **新发现 #189（已修）**：提示条显示时左下角 **Tab 点不中**（中上部 Q 正常）。原因 #180 外层包裹 Row `.width('100%')` 用默认 hitTest，透明区仍阻塞下层按键。给该 Row 加 `.hitTestBehavior(HitTestMode.Transparent)`（SDK：自身和子节点响应、不阻塞兄弟节点）。
  重建安装后复核：提示条仍显示，点 Tab 能打开「按键属性 / Tab · 普通点击」；点提示条文字区域不会穿透选中下层按键。
- 真机操作带来的测试数据变化：荒野行动新增一份「官方预设 · 副本（3）」并清除了该游戏的对齐截图（测试 #180 所需）。
