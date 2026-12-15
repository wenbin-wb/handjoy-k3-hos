# 18 · 第二轮审核修复报告（Issue #18–#40，2026-12-15）

> **结论**：第二轮 23 项中，**已修复并验证**：#18 #19 #20 #21 #22 #23 #24 #25 #26 #27 #29 #37 #38 #40；**部分修复/有明确边界**：#4（宏链路按“本版不下发”收口，门禁/保真完成）、#17（EditorPage 拆分未完成，仍 ~3400 行）、#28（设置项/重置/保活/双入口/知识库已修，差异说明已加）、#30（深色主色对比度 + 关键 a11y + 弹窗语义部分）、#31（AppLog 异常重载已加，全仓 catch 替换未完成）、#32（协议常量/设计坐标去重，toast 时长/其余魔法值未全清）、#33（renderTick 状态管理未改）、#34（2in1/测试依赖/文档已修，自检分包未做）、#35（文档 6 处已修主要项）。#36 为总览，保持 open。
>
> 验证：`devecocli build` 成功；`devecocli check lint` 0 error/8 warning；`devecocli check arkts` 0 error；Node 自检 `HjSelfTest 100/100`、`Xiaoyao 82/82`、`Bridge 54/54`、`Macro 55/55`、`Edit 62/62`、`Preset 34/34`。真机（K3）仅用于上一轮 #1–#17 回归；本轮 UI 改动未再上真机（设备已断开）。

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
| #28 设置页对齐 | ✅/部分 | 新增「与安卓原版的差异」卡（映射加强/悬浮球/游戏模式不可用原因）+ 知识库入口；重置清空全部偏好 + 本地存档/自动存档 + 运行时状态；EntryAbility 冷启动读取保活；设置页 `onShown` 同步专业模式；Index `onPageShow` 同步隐私同意 |
| #29 帮助与数据交换 | ✅ | 设备页新增「逍遥模式与 A/M 空间」卡（三段说明 + Win+Alt+1/2）；PresetPage 文件选择器导入 `.d/.json/.txt`、导出 `.d`；导入成功回填详情，「载入到编辑器」可用 |
| #30 主题/无障碍 | ✅ | 深色 `brand` 改 #1E64D6；新增 `text_on_brand`（白）与 `action_primary_desc`（#EAF2FF），`#DCE9FF` 清零；4+ 处「取消在 primary」弹窗改为主操作 primary、取消 secondary；EditorPage 15 个 onClick 节点全部补 accessibilityText（含方向/摇杆/视角/分身/按键/功能项/工具栏/弹窗按钮/遮罩） |
| #31 AppLog 异常 | ✅ | 新增 `LoggableError` + 四级别可选 err 重载（code/message、stack 写 DEBUG 缓冲）；104 处 catch 中 66 处日志全部补传异常对象（68 处调用）；38 处无日志为清理/默认值探测（注释说明）；docs/07 补异常日志约定 |
| #32 常量/魔法值 | ✅/部分 | `EditorPage` 设计坐标改用 `XY_WIDTH/HEIGHT_PRECISION`、`screenMin` 回退 `EditConst.SCREEN_MIN_DEFAULT`；`SettingsStore` 槽位判断用 `XyConst.SLOT_M`；新增 `XiaoyaoCodec.decodeHeader()`，页面不再访问 38–41 包偏移；pages 下 5760/3240/1080 字面量已清零；toast 时长统一为 `AppConst.TOAST_DEFAULT_MS/TOAST_LONG_MS` |
| #33 EditorPage 状态管理 | ✅/部分 | 普通按键/摇杆/子触点三组 ForEach 全部稳定 key（`ctrl.uid`/`mid`/`uid`）+ @Observed 状态 + @ObjectLink 子组件（`EditorKeyNode`/`EditorMotionNode`/`EditorSubPointNode`）；`sync*States()` 字段级标脏、数组仅增删/重排替换；方向/视角单例与面板/摘要仍用 renderTick，53 @State 未全量迁移 |
| #34 工程卫生 | ✅ | `deviceTypes` 补 `2in1`；删除未使用 `@ohos/hypium/@ohos/hamock`；新增 `tools/check.sh`/`tools/check.ps1`；删除 13 个零引用导出/成员；诊断页自检延后到首帧后并显示 LoadingRow |
| #35 文档不符 | ✅ | docs/07 颜色/字符串声明改为可核对口径；docs/14 固件升级归类/待机键表述修正；docs/16 补第二轮说明；HANDOFF 签名说明对齐 + 示例文件 |
| #36 第二轮总览 | — | 保持 open，待全部项收口 |
| #37 buildDeviceToKey 升序劫持 | ✅ | 反解改优先级：键盘（排除手柄/鼠标保留码段）→ 鼠标 25/26/27 → 手柄 1..15 兜底；新增 XiaoyaoSelfTest A/F 反解断言；`Xiaoyao 82/82` |
| #38 CustomDialog 静态捕获 | ✅ | 压枪弹窗每次打开重建 controller（slot/value 最新）；游戏名弹窗同样重建；删除旧 `recoilEditSlot/Value` 状态 |
| #39 子触点/幽灵/缩放/捕获/坐标 | ✅ | 蓝色松开点/分身删空回普通点击；虚线圈 100%；摇杆 pinch 自身 mid；捕获态清理；删除区画布局部坐标；普通按键/摇杆/子触点 ForEach 全部稳定 key（按键 uid、摇杆对象引用 mid、子触点对象引用 uid），拖拽/缩放/删中间项不重建其它节点 |
| #40 通知/RollOver/半径/哨兵/权限 | ✅ | 0x2100/2102/2103 通知显式忽略；RollOver 整帧丢弃（第一轮已有，核对）；aboutToAppear 先 snapshot + screenMin 统一；PresetCodec 放行 endX=-2；首页未授权可点扫描并申请权限 |

## 仍待处理（下一轮）

当前 open：#13（第一轮总览，等第二轮全部合入后关）、#17（EditorPage 拆分/i18n）、#33（状态管理重构）、#36（第二轮总览）、#39（仅 ForEach 稳定 key/拖拽性能，依赖 #33）。Round 10 状态：#33/#39 代码侧已完成（按键/摇杆/子触点/方向/视角五类节点全部 @Observed/@ObjectLink），但**按用户要求需 K3 真机回归后才关闭**，而 K3 自 2026-12-15 18:20 后一直未连接（`devecocli device list` 无设备）；#17 已完成工具栏/设置面板/四个节点/浮层/子触点/截图比例拆分，剩余页级写入/输入逻辑与 i18n。

已完成（不再待办）：#31 catch 日志补传、#32 常量收口、#34 工程卫生、#30 主题/无障碍、#35 文档；各 Issue 已回复并关闭。

架构说明：#17/#33 需要把 3658 行 EditorPage 的画布/配置面板/工具栏/写入状态机与 53 个 @State 一起迁移到 @Observed/@ObjectLink 子组件；在无真机复测条件下强行拆分易引入拖拽/面板回归，因此保留 open 并记录方案，待专门一轮实施并真机回归后再合并。


> 增量（Round 4）：EditorPage 顶部工具栏已拆到 `view/EditorToolbar.ets`（`EditorToolbarCallbacks` 回调交回业务），EditorPage 3658→约 3540 行（Round 4 工具栏）→3504 行（Round 5 子触点）；画布/配置面板/写入状态机与 #33 状态管理仍未拆，保持 open。

- 注：新增 `view/EditorToolbar.ets` 使用 `@Component + @Prop` 以便父组件状态变化时刷新，lint 新增 1 条既有类型的 custom-component 性能提示（0 error）。

> 增量（Round 5）：子触点（分身点/蓝色松开点）收集与 `SubPoint` 类拆到 `editor/EditorSubPoints.ets`（纯数据函数 `collectSubPoints`），EditorPage 3543→3504 行；画布/配置面板/写入状态机与 #33 状态管理仍未拆。

> 增量（Round 6）：截图比例校验/显示（`ratioText`/`screenRatioText`/`checkBackgroundRatio`）拆到 `editor/EditorBackground.ets`，EditorPage 3504→3446 行。

> 增量（Round 9）：设置面板 `cfgPanel()` 与头部徽标 `cfgKeyBadge()` 拆到 `view/EditorConfigPanel.ets`（596 行；单个对象字面量 @Builder + Host 回调，刷新依赖经父页现算），`EditorPage` 3729→3395 行；`cfgKindBySelection` 迁至 `editor/EditorConfigTable.ets`。画布方向/视角单例与背景仍在页内。

> 增量（Round 10）：方向盘/视角单例节点拆到 `view/EditorDirectionNode.ets`（103 行）/`view/EditorMouseNode.ets`（85 行），画布五个节点（按键/摇杆/子触点/方向/视角）全部为 @Observed + @ObjectLink 子组件，`canvasArea()` 内已无 live renderTick；EditorPage 3395→3445 行（新增同步/手势回调，模板移出）。
