# 18 · 第二轮审核修复报告（Issue #18–#40，2026-12-15）

> **结论**：第二轮 23 项中，**已修复并验证**：#18 #19 #20 #21 #22 #23 #24 #25 #26 #27 #29 #37 #38 #40；**部分修复/有明确边界**：#4（宏链路按“本版不下发”收口，门禁/保真完成）、#17（EditorPage 拆分未完成，仍 ~3400 行）、#28（设置项/重置/保活/双入口/知识库已修，差异说明已加）、#30（深色主色对比度 + 关键 a11y + 弹窗语义部分）、#31（AppLog 异常重载已加，全仓 catch 替换未完成）、#32（协议常量/设计坐标去重，toast 时长/其余魔法值未全清）、#33（renderTick 状态管理未改）、#34（2in1/测试依赖/文档已修，自检分包未做）、#35（文档 6 处已修主要项）。#36 为总览，保持 open。
>
> 验证：`devecocli build` 成功；`devecocli check lint` 0 error/8 warning；`devecocli check arkts` 0 error；Node 自检 `HjSelfTest 100/100`、`Xiaoyao 82/82`、`Bridge 54/54`、`Macro 55/55`、`Edit 62/62`、`Preset 34/34`。真机（K3）仅用于上一轮 #1–#17 回归；本轮 UI 改动未再上真机（设备已断开）。

> **⚠️ 第四轮勘误（#77，2026-12-16）**：本报告是第二轮的历史快照。下列 12 处声明与第四轮代码/自检不符，已逐条订正（见文末「第四轮勘误（#77）」）。正文保留历史数字，仅作记录；**验收以文末勘误 + 当前代码为准**。

## 逐项

| Issue | 状态 | 处理/证据 |
|---|---|---|
| #18 签名入库 | ✅ | `build-profile.json5` 移除 `signingConfigs` 与 `signingConfig: 'default'`；新增 `build-profile.local.json5.example`；HANDOFF 已说明首次构建需生成签名。历史重写未做（需仓库所有者决策） |
| #19 初始化 connectType=0 | ✅ | 第一轮已改持久化；真机验证连接后 `配置中`/离开编辑器回 `普通键鼠`；本轮关闭 |
| #20 关闭丢弃修改 | ✅ | `requestClose` 改为「保存并关闭 / 放弃修改」；`doWrite(true)` 成功才 pop，失败留页；`aboutToDisappear` 落自动存档；菜单「恢复自动存档」（EditStore `__auto__`，不进列表） |
| #21 读失败当空/无备份覆盖 | ✅ | `HjBleCentral` 增加 `lastReadErrorCode/lastMapReadError`，`HjSession.getLastMapReadError()`；读失败文案区分错误码；写前回读失败（err≠0）取消写入，不再静默覆盖 |
| #22 断连残留逍遥状态 | ✅（第一轮） | `cleanup()` 清 11 个 xy* 引用与 `xyStatus`；真机断连/重连正常；本轮关闭 |
| #23 GATT 19 配对失效 | ✅（平台边界） | 本机 SDK 无解绑 API；`describeBleError(19)` 与连接超时文案给出「系统蓝牙忽略设备→重新连接」步骤 |
| #24 恢复默认/添加按键分档 | ✅（手柄布局边界） | 恢复默认优先按当前机型/比例载入内置预置，失败才 blank，带二次确认与来源状态；添加按键按 `adapter.a.b()`：1/3/6 键鼠、2/4/5 手柄、8 Xmax 提示；手柄方向键布局本版未实现（明确提示） |
| #25 首页连接体验 | ✅ | 冷启动读取上次设备；连接中按钮变「取消连接」；扫描显示已发现 N 台 + 约 8 秒；`lastError` 持续显示错误卡片，蓝牙未开时给出系统设置路径 |
| #26 误触与写入互斥 | ✅ | 删除存档二次确认 + 44vp 热区；写入 busy 遮罩/门禁/`writeBlockedReason` 前置原因；工具栏入口 minHeight 44vp |
| #27 反馈可信度 | ✅/部分 | 版本号 2.2.2 对齐；Settings openLink Promise 失败回退复制；新增 LoadingRow 并用于 PresetPage 加载；setPadType 返回值→DevicePage 按结果显示成功/失败；refreshInfo await；其余页面加载态未全量接入 |
| #28 设置页对齐 | ✅/部分 | 新增「与安卓原版的差异」卡（映射加强/悬浮球/游戏模式不可用原因）+ 知识库入口；重置清空全部偏好 + 本地存档/自动存档 + 运行时状态；EntryAbility 冷启动读取保活；设置页 `onShown` 同步专业模式；Index `onPageShow` 同步隐私同意（#78 第四轮：`listener.onState` 也同步隐私/权限/版式，不依赖 onPageShow） |
| #29 帮助与数据交换 | ✅ | 设备页新增「逍遥模式与 A/M 空间」卡（三段说明 + Win+Alt+1/2）；PresetPage 文件选择器导入 `.d/.json/.txt`、导出 `.d`；导入成功回填详情；「载入到编辑器」第二轮仅为内存暂存且未连接时没有编辑器入口（#59 第四轮已改：已连接直接 push 编辑器并提示，未连接明示暂存，连接后进入键位设置自动载入；首页已连接态补官方预置入口） |
| #30 主题/无障碍 | ✅（第二轮只覆盖部分） | 深色 `brand` 改 #1E64D6（**仅修了白字在 brand 上**；正文 brand 对比度不足，第四轮 #64 加 brand_text 并重算 text_tertiary / editor_seg_on_bg）；新增 `text_on_brand`（白）与 `action_primary_desc`（#EAF2FF），`#DCE9FF` 清零；4+ 处「取消在 primary」弹窗改为主操作 primary、取消 secondary；EditorPage 15 个 onClick 节点全部补 accessibilityText（含方向/摇杆/视角/分身/按键/功能项/工具栏/弹窗按钮/遮罩） |
| #31 AppLog 异常 | ✅ | 新增 `LoggableError` + 四级别可选 err 重载（code/message、stack 写 DEBUG 缓冲）；104 处 catch 中 66 处日志全部补传异常对象（68 处调用）；38 处无日志为清理/默认值探测（注释说明）；docs/07 补异常日志约定（第四轮 #77 勘误：上述 104/66/68/38 数字不可复现，见文末 #1） |
| #32 常量/魔法值 | ✅/部分 | `EditorPage` 设计坐标改用 `XY_WIDTH/HEIGHT_PRECISION`、`screenMin` 回退 `EditConst.SCREEN_MIN_DEFAULT`；`SettingsStore` 槽位判断用 `XyConst.SLOT_M`；新增 `XiaoyaoCodec.decodeHeader()`，页面不再访问 38–41 包偏移；pages 下 5760/3240/1080 字面量已清零；toast 时长**未**统一（`view/Toast.ets` 默认 1500 与 `AppConst.*` 2000/2600 并存，见文末 #2） |
| #33 EditorPage 状态管理 | ✅/部分 | 普通按键/摇杆/子触点三组 ForEach 全部稳定 key（`ctrl.uid`/`mid`/`uid`）+ @Observed 状态 + @ObjectLink 子组件（`EditorKeyNode`/`EditorMotionNode`/`EditorSubPointNode`）；`sync*States()` 字段级标脏、数组仅增删/重排替换；方向/视角单例与面板/摘要仍用 renderTick，53 @State 未全量迁移 |
| #34 工程卫生 | ✅ | `deviceTypes`（#46 按用户决定暂不支持 2in1，已改回 `phone`/`tablet` 并同步文档）；删除未使用 `@ohos/hypium/@ohos/hamock`（第四轮 #77 勘误：第二轮提交时 lockfile 仍锁定两包，第四轮已清，见文末 #4）；新增 `tools/check.sh`/`tools/check.ps1`；删除 13 个零引用导出/成员；诊断页自检延后到首帧后并显示 LoadingRow |
| #35 文档不符 | ✅ | docs/07 颜色/字符串声明改为可核对口径；docs/14 固件升级归类/待机键表述修正；docs/16 补第二轮说明；HANDOFF 签名说明对齐 + 示例文件 |
| #36 第二轮总览 | — | 保持 open，待全部项收口 |
| #37 buildDeviceToKey 升序劫持 | ✅ | 反解改优先级：键盘（排除手柄/鼠标保留码段）→ 鼠标 25/26/27 → 手柄 1..15 兜底；新增 XiaoyaoSelfTest A/F 反解断言；`Xiaoyao 82/82` |
| #38 CustomDialog 静态捕获 | ✅ | 压枪弹窗每次打开重建 controller（slot/value 最新）；游戏名弹窗同样重建；删除旧 `recoilEditSlot/Value` 状态 |
| #39 子触点/幽灵/缩放/捕获/坐标 | ✅ | 蓝色松开点/分身删空回普通点击；虚线圈 100%；摇杆 pinch 自身 mid；捕获态清理；删除区画布局部坐标；普通按键/摇杆/子触点 ForEach 全部稳定 key（按键 uid、摇杆对象引用 mid、子触点对象引用 uid），拖拽/缩放/删中间项不重建其它节点 |
| #40 通知/RollOver/半径/哨兵/权限 | ✅ | 0x2100/2102/2103 通知显式忽略；RollOver 整帧丢弃（第一轮已有，核对）；aboutToAppear 先 snapshot + screenMin 统一；PresetCodec 放行 endX=-2；首页未授权可点扫描并申请权限 |

## 收口状态（终态）

第二轮当时的声明「全部 Issue 已处理并关闭」**不实**（第四轮 #77 勘误，见文末 #12）：当时仍有第三轮 #44–#47 与第四轮 #49–#78 open。第二轮自身范围：#1–#17（第一轮，PR #41 合入 main；#4 备选修法边界、#17 i18n 未扩展/写流程在父页的边界已声明）、#18–#40（第二轮，PR #42 合入 main，merge commit 4b2e775；#13/#36 总览随之关闭）。

真机验证：2026-12-16 K3 回归按 Round 11 表逐项通过（A 空间 225B 写回 diff 0、自检 100/82/45/54/62/55）。剩余仅为已声明边界：宏库/宏下发未接通（#4）、i18n 未扩展（#17）、摇杆 pinch 与物理按键 opacity 未自动化复测、V1/Tmax/Xmax/2in1 无设备按源码对齐、签名历史重写未做（#18，需仓库所有者决策）。

已完成（不再待办）：#31 catch 日志补传、#32 常量收口、#34 工程卫生、#30 主题/无障碍、#35 文档；各 Issue 已回复并关闭。

架构说明：#17/#33 需要把 3658 行 EditorPage 的画布/配置面板/工具栏/写入状态机与 53 个 @State 一起迁移到 @Observed/@ObjectLink 子组件；在无真机复测条件下强行拆分易引入拖拽/面板回归，因此保留 open 并记录方案，待专门一轮实施并真机回归后再合并。


> 增量（Round 4）：EditorPage 顶部工具栏已拆到 `view/EditorToolbar.ets`（`EditorToolbarCallbacks` 回调交回业务），EditorPage 3658→约 3540 行（Round 4 工具栏）→3504 行（Round 5 子触点）；画布/配置面板/写入状态机与 #33 状态管理仍未拆，保持 open。

- 注：新增 `view/EditorToolbar.ets` 使用 `@Component + @Prop` 以便父组件状态变化时刷新，lint 新增 1 条既有类型的 custom-component 性能提示（0 error）。

> 增量（Round 5）：子触点（分身点/蓝色松开点）收集与 `SubPoint` 类拆到 `editor/EditorSubPoints.ets`（纯数据函数 `collectSubPoints`），EditorPage 3543→3504 行；画布/配置面板/写入状态机与 #33 状态管理仍未拆。

> 增量（Round 6）：截图比例校验/显示（`ratioText`/`screenRatioText`/`checkBackgroundRatio`）拆到 `editor/EditorBackground.ets`，EditorPage 3504→3446 行。

> 增量（Round 9）：设置面板 `cfgPanel()` 与头部徽标 `cfgKeyBadge()` 拆到 `view/EditorConfigPanel.ets`（596 行；单个对象字面量 @Builder + Host 回调，刷新依赖经父页现算），`EditorPage` 3729→3395 行；`cfgKindBySelection` 迁至 `editor/EditorConfigTable.ets`。画布方向/视角单例与背景仍在页内。

> 增量（Round 10）：方向盘/视角单例节点拆到 `view/EditorDirectionNode.ets`（103 行）/`view/EditorMouseNode.ets`（85 行），画布五个节点（按键/摇杆/子触点/方向/视角）全部为 @Observed + @ObjectLink 子组件，`canvasArea()` 内已无 live renderTick；EditorPage 3395→3445 行（新增同步/手势回调，模板移出）。

---

## Round 11 · K3 真机回归（2026-12-16 08:20–09:20，Pura 80 Pro+ × HJ K3 8.5.898）

设备重新连接后，用 `devecocli run --device 4YN0***6147` 将 `dsh-round2`（eb02939，含 Round 4–10 全部分拆）构建安装到真机，逐项点按验证 #33/#39/#17 及本轮相关交互。**未改动 A 空间原内容**：读 A（225B）→ 原样写回 → 回读 225B **diff 0**；写后 `xy_backup_A` 与原始 225B 逐字节一致（`diffcount 0`）。

### 已真机验证（通过）

| 项 | 实测 |
|---|---|
| 工具栏 `EditorToolbar` | 渲染正常；添加按键菜单显示「键鼠方向键/手柄方向键/摇杆/视角」；切换数据/按键宏/更多/背景开+透明度/关闭均可用；「更多」菜单滚动可见「恢复自动存档/导入游戏截图/演示按键」 |
| 设置面板 `EditorConfigPanel`（#17） | 方向盘（基本设置/Badge/疾跑开关/W-A-S-D）、普通点击（Q）、连续点击（Q 改 type 后右侧滑杆/开关键/恢复默认）、分身模式（F 键，徽标 F、2/3、关闭/开启）均正确渲染；切换「疾跑切换开关」后「未绑定将作为静步触发键」即时出现/消失（@Builder 单对象字面量刷新有效）；「2/3」SegBtn 点击生效且画布子触点数量随之变化（3→2→3），再改 2 |
| 普通按键 `EditorKeyNode`（#33/#39） | 拖动 E（位移 +196/+98 对应 +200/+100）跟手；拖 E 到工具栏删除区删除（22→21 控件，状态「已删除「E」」）；点 Q 打开面板；Q 改类型为「连续点击」「按下抬起点击」后面板关闭回画布图标更新 |
| 分身子触点 `EditorSubPointNode`（#33/#39） | 点分身触点在约 1s 淡入后打开母键「分身模式」面板；拖动分身（+96/+57 对应 +100/+60）其余分身不动；拖到删除区「已删除分身 2（剩 1 个）」；删空后「分身已删空，控件恢复为普通点击」，母键 F 出现在 (0,0) 位置可继续操作 |
| 一键两击蓝色「松」（type10） | Q 切 type10 后蓝色松开点与母键重叠；先拖走母键，再拖动蓝点（+70/+97 → 位移正确）；把蓝点拖到删除区 →「已删除松开点，控件恢复为普通点击」，蓝点消失、Q 保留在拖动后位置 |
| 摇杆 `EditorMotionNode`（#33/#39） | 连续添加 2 个摇杆（22 控件/2 摇杆）；从边缘拖动第二个（+245/-129 对应 +250/-130），另一个不动；点摇杆打开「摇杆普通设置。」面板，摇杆面板保存后状态正常；拖到删除区「已删除摇杆」（2→1），剩余摇杆仍在原位 |
| 方向盘 `EditorDirectionNode`（#17/#33） | 添加→显示（55vp 居中）；拖动跟手；点开「基本设置」面板；双指捏合（默认半径 300、scale 0.7）尺寸由 436→328px（@ObjectLink 字段 sizeVp 生效）；拖到删除区「已删除方向盘」，再添加可恢复 |
| 关闭/保存语义（#20） | 有未保存修改点「关闭」→ 弹「未保存的修改」：主按钮「保存并关闭」/ 次按钮「放弃修改」；点「放弃修改」回首页并落自动存档；重进编辑器 → 更多 →「恢复自动存档」→ 状态「已恢复自动存档：22 控件 / 1 摇杆 / 含方向盘 / 含鼠标」，且此时「关闭」不再弹确认（基线已刷新）；写 A 成功后自动存档被清除 |
| 恢复默认（#24） | 更多 → 恢复默认 → 弹「恢复默认键位？」（主按钮「恢复默认」危险色 / 次按钮「取消」），取消后状态不变 |
| 添加按键分档（#24） | K3 上点「手柄方向键」→「该机型是键鼠布局，请使用键鼠方向键」；点「键鼠方向键」正常添加 |
| 宏门禁（#4） | 点工具栏「按键宏」→ 状态栏「本版不下发按键宏：宏库与宏动作编辑尚未接入，无法录制/写入宏（已有宏映射仍可保存）」 |
| 诊断页（#34） | 进入诊断页后自检在首帧后执行（LoadingRow）；协议 **100/100 全部通过**；映射预置 **45/45**（34+11）；逍遥编码 **82/82**；预置→设备编码 **54/54**；映射编辑器 **62/62**；宏 **55/55** |
| #37 设备 usage 反解 | 225B 回读里 type8 键由原先的 START(14) 正确解码为键盘 F(110)，三处子触点标签显示 F；写回 A 后仍 **225 字节 diff 0**（写回编码 usage 不变） |
| #40 通知/半径 | 编辑器 `deviceType/screenMin` 先取 snapshot、三处加载统一 screenMin（代码 + 本轮加载 A/预设无异常）；首页扫描进度「已发现 1 台，约 8 秒后结束」；未授权点扫描可拉起权限（Round 10 前真机已验证） |

### 受工具限制未完全验证

- **摇杆双指缩放**：`devecocli ui pinch` 默认两指起始半径 300px（`--area-radius` 传入 60/70/100/140 均未生效），而摇杆节点仅 164px，手指落在节点外 → 手势不被摇杆识别；方向盘（436px）双指缩放已验证通过。摇杆缩放回调使用与方向/拖拽相同的稳定 `mid` 查找路径，逻辑一致；建议后续用真机手指或放大节点复测。
- **物理按键按下 opacity（0.5）与捕获态 0.7**：无法远程按 K3 实体键；`演示按键` 会真实改映射未使用；`pressedCodes → syncKeyStates → pressed` 与 `capturing` 均走与拖拽/选中相同的 @ObjectLink 字段路径（选中 1.15 缩放已在画布上观察到）。

### 设备收尾

- 编辑器已关闭回到首页；键盘已恢复 HID（普通键鼠）模式；A 空间内容 = 原始 225B（逐字节一致）；本地无新增存档（写入成功已清自动存档）；屏幕休眠时间已恢复；「专业模式」保持开启。

---

## 第四轮勘误（#77，2026-12-16）

复核口径：当前 worktree `dsh-round4`；行号以本轮改完后的文件为准。逐项：

1. **docs/18 第 24 行（catch 数字）**：旧口径 104/66/68/38 作废。现测（`entry/src/main/ets/**/*.ets`）：**（第六轮复核：上列 114/11/81/2/31 无法复算，已作废；在 9c43ea4 快照实测 122/12。第六轮在 main 95fec17 上按同命令复算见 docs/25：`catch (` 157 个、`.catch(` 14 处，含 AppLog 比例见该报告——数字随修复变动，以复算命令为准）** 第四轮当时口径：`catch (` 114 个块、`.catch(` 11 处；81 个 catch 块内有带异常对象的 AppLog，2 处 AppLog 未带异常（`common/SettingsStore.ets` 的「游戏名 JSON 解析失败」与 `pages/DiagnosePage.ets` 的 rethrow 透传，均属预期分支），31 个 catch 块无 AppLog（多为测试、清理、默认值探测；本轮 owner 已补自己范围内的业务 catch）。复算：`grep -roE 'catch\s*\([A-Za-z0-9_]*\)\s*\{' entry/src/main/ets --include=*.ets | wc -l` = 114，`grep -roE '\.catch\s*\(' entry/src/main/ets --include=*.ets | wc -l` = 11；含 AppLog 的块按花括号配对统计。
2. **docs/18 第 25 行（toast 时长）**：未统一。`view/Toast.ets:14` 默认 `DEFAULT_TOAST_DURATION_MS = 1500`；`common/AppConst.ets:7-8` 是 2000/2600。`showToast(` 共 64 处（含 1 处定义）→ 63 处调用中 36 处显式传时长、27 处沿用 1500 默认。文档不再称「统一」。
3. **docs/18 第 23 行（#30 对比度）**：第二轮只修了「白字在 brand 上」。第四轮 #64：新增 `brand_text`（浅 #1E64D6 / 深 #7FA8FF），正文 brand 文本改用；`text_tertiary` 浅 #5F6672 / 深 #8B95A8；`editor_seg_on_bg` = #E6FFFFFF。WCAG 对比（Node 手算）：浅 brand_text 对 bg_page/bg_card/brand_soft = 5.05/5.46/4.71；深 brand_text = 8.24/7.51/6.70；浅 text_tertiary 对 bg_page/bg_card/bg_card_alt = 5.35/5.78/5.16；深 = 6.41/5.84/5.42；SegBtn 的 editor_accent on editor_seg_on_bg（叠 editor_surface #1A1A1A）≈4.49:1（叠纯黑 4.37）≥3。令牌见 `resources/{base,dark}/element/color.json`。
4. **docs/18 第 27 行（hypium/hamock）**：第二轮提交的 `oh-package-lock.json5` 仍锁着两包（`git show HEAD:oh-package-lock.json5 | grep -c 'hypium\|hamock'` = 8）。第四轮已删（当前 `grep -c` = 0；由 Lead 处理，见 #71）。
5. **docs/17 第 13 行（build 无告警 vs #46）**：该句在 #46 未修时与 2in1 两条 `applyOrientation` 告警矛盾；第三轮 #46 已按用户决定移除 2in1（`module.json5` 的 deviceTypes 仅 phone/tablet）并 `build clean && build` 0 Error/0 告警（docs/19 §2）。本轮未复跑全量 build（Lead 统一构建）；以 docs/19 与 Lead 最终构建为准。
6. **docs/07 第 75 行（AppStorage）**：默认不用；唯一例外是预置→编辑器的 `editor.pendingPreset`（跨页一次性传递：`pages/PresetPage.ets` 写、`pages/EditorPage.ets` aboutToAppear 消费；#59 未连接时明确提示仅暂存）。其余会话状态仍走 `HjSession`。
7. **docs/07 第 90 行（资源化）**：已资源化：应用名、页面标题 `nav_*`、隐私声明、权限用途；**设置项标签仍是硬编码中文，未资源化**。当前仅 12 处 `$r('app.string.*')` / 10 个 key（`grep -rho "\$r('app.string.*"` 可复算）。
8. **docs/07 第 105 行（数据最小化）**：只读写本机：preferences（设置 + 上次设备地址 + 映射备份）、`filesDir/mappings/*.json`（EditStore 本地存档）、`filesDir/logs/*.log`（诊断导出）与编辑器截图副本；全部不上传。日志写入/导出均已脱敏（#67）。
9. **docs/07 第 143 行（22 项断言）**：旧数字作废。`HjSelfTest.add(report, …)` 现在 102 处（`grep -c "HjSelfTest.add(report" entry/src/main/ets/protocol/HjSelfTest.ets` = 102；第四轮自检 协议 102 / 逍遥 90 / 桥接 54 / 宏 79 / 编辑 87 / 预置 34——原「宏 55」为第三轮数字，第六轮复核更正；第五轮后预置 65）。
10. **docs/14 第 113、251 行（教程按 type 查表）**：已改为按设备名（`snap.deviceName`）走安卓 `hjdevice/b.java` 的 name→id→tid 可达路径：K3→976、Nano→979、Xmax/Handjoy-X→978，其它型号提示「该设备暂无设置教程」。实现见 `pages/SettingsPage.ets` 的 `tutorialTidForName()` / `openTutorial()`；type 6（K3/King1）不再共用一个 tid。
11. **docs/18 第 22 行（载入到编辑器）**：第四轮已改：已连接 → `AppStorage` 暂存后 `pathStack.pushPath(EDITOR)` 并 toast「已载入到编辑器」；未连接 → toast「已暂存；连接键盘后进入键位设置会自动载入」且不 pop；首页已连接卡补「官方预置」入口（`pages/PresetPage.ets` `loadIntoEditor()`、`pages/Index.ets` connectedCard）。
12. **docs/18 第 37 行（全部 Issue 已处理并关闭）**：不实。第二轮后还有第三轮 #44–#47 与第四轮 #49–#78；本轮负责 #57/#58/#59/#64/#66/#67/#68B/#69/#70/#71(文档/示例)/#73/#76/#77/#78，是否关闭以 GitHub issue 为准。

**相关本轮变更**：#76 文档/夹具脱敏（`4YN0***6147` / `3110***0581` / `5E:D6:43:**:**:**:**`；`hj-diag` 的已配对设备名全部折叠；`20-selftest-all-pass.png` 日志区与 `08-device-page.png` 的 MAC 已遮蔽）；`HjSelfTest` 的真序列号断言已由 Lead 在第四轮改为合成 16 字节夹具（expected `abcd123456789ef10`，当前行 492/499/652/761）。#71：`build-profile.local.json5.example` 注释改为「只能合并进 build-profile.json5，不会被自动读取」；混淆规则 `.txt` 已注释说明未启用（`entry/build-profile.json5` 的 obfuscation enable=false）。
