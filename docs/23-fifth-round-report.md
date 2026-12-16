# 23 · 第五轮：体验重构 #83 / #84 / #86（2026-12-16，无人值守·无真机）

> 触发：#83（横屏 AvoidArea + 使用说明）、#84（GitHub 静态游戏库 + 离线兜底 + 在线同步）、#86（面向普通玩家的极简 UI/交互重构）三个新 Issue（含用户补充更新）。
> 结论：三项已实现并静态/自检/构建通过；**无真机（用户下班、设备不在线）**，横屏避让与在线同步均未真机验证，报告 §4 如实列出。
> 构建：`devecocli build` **0 Error / 0 告警**；`check lint` **0 error / 9 warning**（既有 @Component 提示）；`check arkts` **0 error / 65 文件 / 22 条声明型 warning**（新增 INTERNET 1 条）。
> 自检：**Hj 102 / Xiaoyao 90 / Bridge 54 / Macro 79 / Edit 87 / Preset 65**（Preset 34→65：新增 CatalogModel 27 + CatalogSync 4；`runPresetLibrarySelfTest` 另增 4，仅诊断页跑）。
> Catalog 校验：`python3 tools/validate-catalog.py` → ALL OK（8 游戏/28 包名/16 预置/279 键位；1 条既有 5% 容差 WARN）。

## 1. #83 横屏异形屏 / 挖孔 / 系统栏避让 + 说明补全

- **安全区（可交互控件内缩，画布不动）**：新增 `editor/EditorSafeArea.ets`（纯函数 `compute(cutout, system, navigation, toVp)`：每边取三类 max，px→vp，下限 12vp）；EditorPage 在 `aboutToAppear` 绑定 `win.on('avoidAreaChange')` 并 `getWindowAvoidArea(TYPE_CUTOUT/SYSTEM/NAVIGATION_INDICATOR)`，旋转完成后（applyOrientation.then）与 onShown 补读一次，`aboutToDisappear` off 清理，seq 丢弃晚到回调。
- 应用范围：EditorToolbar、顶部状态/摘要行、EditorConfigPanel（根 padding）、EditorOverlays 两个整屏浮层、EditorMacroPanel、引导卡/帮助浮层（均按 inset 内缩）；`canvasW/canvasH` 仍来自 `canvasArea.onAreaChange`，背景画布保持全屏 1:1（未把避让尺寸混入坐标换算）。
- 非编辑器：新增 `view/SafeArea.ets`（SafeAreaWatcher）+ `view/PageContainer.ets` 自动按 left/right/bottom 三类 AvoidArea 叠加内边距（不做 top，非全屏窗口默认已避让状态栏）；Index 固定 header 单独加左右避让。
- `module.json5` 增加 `metadata: avoid_cutout=true`（Lead 已加）。
- 文案：#83 压枪 4 档说明（Win/Ctrl + 1~4 + 需设置【辅助射击】按键后生效）在 DevicePage 与 EditorConfigPanel 补全；编辑器 A/M → 「配置 1（常用 / 自动）」「配置 2（备用 / 手动）」+ Win+Alt+1/2（切换数据浮层、更多菜单、确认弹窗、状态提示）；DevicePage 两套键位卡同步为玩家语言；「更多 → 使用帮助」+ HelpPage 快捷键速查（物理开关/写入即用/快捷键/排查流）。
- **未真机**：横屏左右旋转下的实际挖孔/圆角/导航条避让与 getWindowAvoidArea 真机返回（px 口径）未验证；TODO 真机左右横屏+竖屏截图核对。

## 2. #84 GitHub 静态游戏库 + 离线兜底 + 在线同步 + 预置扩容

**Phase 1 离线扩容（零网络）**
- 来源：本地 `re/android/apk/assets/touchdata/*/default.d`（实际 28 个包目录、28 个 default.d，Issue 写 29 有误），全部解析成功（111 行）。
- 去重：组内渠道包 `.d` 字节相同；device 3/6 同 JSON → 每组仅留 16:9 + 18:9 各一份 → **8 组 = 16 份预置**（原 5 份 keys/meta 未变，仅加 schemaVersion/id/gameId/author/description/tags；新增 11 份：pubgmhd、mrzh、chicken + 8 份 *_18x9）。
- `rawfile/games.json`：8 游戏 / 28 安卓包名 / aliases / category / defaultPresetId / presetIds；**中文名/别名/分类均为推断**（Android 源码无包名→中文名映射），每款 `nameInferred:true`，PresetPage 注明“按包名推断，仅供参考”。lx12→量子特攻、com.tencent.tmgp.pubgm→绝地求生：全军出击 为推断需核实；com.netease.rs/chiji 归入 hyxd/zjz 待核实；hosBundles/launchLinks 留空（不虚构成功）。
- `PresetLibrary`：PresetMeta 扩展（gameId/gameName/ratio/device/source/description/author/tags）；`loadGames/grouped/filterByQuery/annotate`；旧 `listBuiltin/loadBuiltin` 兼容。
- `PresetPage`：游戏分组 + 搜索（名称/别名/id/包名）+ 「在线」标签 + 「进入编辑器微调」（pushPath）+「直接写入键盘（推荐）」（确认→写 A→回读校验）；`rememberApplied` 回读一致后写 `SettingsStore.last_applied_preset` 与 `AppStorage('last_applied_preset')`（首页「当前生效方案」读它）。
- 体积：rawfile presets 12,048 → 43,054 字节；catalog 约 100K。

**Phase 2 在线同步**
- 仓库根 `catalog/`：`index.json` / `games.json` / `presets/index.json` / `presets/<id>.json` / README；`tools/build-catalog.py`（生成+`--check`）、`tools/validate-catalog.py`（schema、包名、键位 type/坐标 5% 容差、摘要↔载荷、presetIds↔物料、哈希复算、rawfile 镜像）；`.github/workflows/catalog-validate.yml`（push/PR paths + workflow_dispatch 跑校验；本机未跑 Actions）。
- `mapping/CatalogModel.ets`：parseGames/parseIndex/parsePresetIndex/validatePreset/crossValidate/searchGames（schemaVersion≤SUPPORTED、必填/唯一性、别名搜索）。
- `mapping/CatalogSync.ets`：`fetchText`（connect 5s / read 8s、If-None-Match→ETag/304）、多源（自定义源优先；内置 GitHub raw 与 jsDelivr 占位 URL）、`sync`（校验全部通过才写缓存：`.tmp→rename`，index 最后写）、`loadCachedGames/listCachedPresets/loadCachedPreset/cacheLooksComplete`；离线/缓存缺失/校验失败 → 回退 rawfile 内置。缓存目录 `context.filesDir/catalog_cache/`。
- `SettingsStore`：`catalog_url`、`catalog_synced_at`、`catalog_synced_version`、`last_applied_preset` 存取。
- PresetPage：「检查在线配置更新」（手动；状态：正在检查/已是最新/更新成功 N 项/离线使用内置库）与「自定义配置源」编辑；同步成功后合并在线预置（在线标签）。`module.json5` 已加 `ohos.permission.INTERNET`（Lead）。
- 集成测试（临时 http mock + Node 转译 CatalogSync，不入库）：16/16 PASS（首次同步、缓存落盘、ETag 304、schemaVersion 2 拒绝且不覆盖旧缓存、越界整次拒绝、离线回退、损坏缓存不抛异常等）。
- **未真机**：HTTP/缓存只在 mock 传输下验证；三个内置源是占位 GitHub 地址（需先推 catalog/，Pages 是否启用未知）；下载不逐文件重算 presetsHash（设备端无 sha256）；`canOpenLink/openLink` 未接（launchLinks 空）；`catalog/macros/` 未做；`rawfile/catalog/**` 未镜像（内置兜底直接读 rawfile/games.json + presets/）。

## 3. #86 面向普通玩家的极简 UI / 交互

- **首页（Index）去噪**：默认隐藏 RSSI / 设备地址（MAC）/ 协议代际 / 型号；「蓝牙权限已授予/重新申请」常驻行删除（仅在未授权/蓝牙关闭出引导条 + 申请入口，监听系统蓝牙 stateChange）；新增仅专业模式可见的「技术信息」卡。连接态大卡：设备名 + 已连接 + 当前生效方案（读 last_applied_preset，回退「配置 1（常用 / 自动）」）+ 断开；四大核心操作 2×2：选游戏 / 换方案（PresetPage）、微调当前键位（EditorPage）、测试按键反应（InputPage）、压枪与设备设置（DevicePage）。首次连接 3 步引导（① 连上键盘 → ② 选游戏/应用配置 → ③ 切回桌面开游戏），可「不再提示」（AppStorage 本进程）。
- **使用必看 / 快捷键速查**：新增 `pages/HelpPage.ets`（路由 `RouteName.HELP='help'`，nav_help 字符串 3 语言）；4 条核心事实（物理开关安卓端、写入后直接开游戏无需悬浮窗/前台、Win+Alt+1/2 与 Win/Ctrl+1~4 快捷键、排查流）；入口：Index 连接卡下方「使用必看」、SettingsPage「使用帮助」卡首项。编辑器有独立 `EditorHelpOverlay`（不共享路由）。
- **编辑器新手引导（EditorGuideCard）**：未导入背景截图且未「不再提示」时，画布中央半透明 3 步对齐卡片（① 游戏里截屏 ② 点顶部「导入游戏截图」③ 拖按键对齐→保存写进键盘）+「选择相册截图」（复用 PhotoViewPicker）+「不再提示」（`@StorageLink('editorGuideDismissed')` 本进程）；卡片外 `HitTestMode.Transparent` 仍可操作画布/工具栏。
- **显眼导入入口**：EditorToolbar 在「添加按键」后新增强调色「导入游戏截图」按钮（原更多菜单项保留）。
- **删除区提示**：拖动时顶部设备徽标变「拖到这里删除」高亮红边 chip（热区 onAreaChange 含文字，原删除判定未改）。
- **去黑话**：编辑器/首页/设备页/设置/InputPage 默认界面玩家化（配置 1/2、4 档压枪力度、键盘芯片模式等）；协议/type/0x/A-M 技术词收进专业模式或 HelpPage 对照；InputPage 标题「按键测试」；未知型号不再显示 type N。
- **未做 / 边界**：
  - 「模式1–4（普通点击视图重置）」编辑器中无对应 UI（K3 只显示 关闭/开启/上/下车专用；EditorConfigTable 注 acj 对 K3 不提供 22），未改；「适用机型/宽高比/.d 导出/原始 JSON」编辑器内无入口，不适用。
  - PresetPage 列表行内小按钮仍叫「应用」（详情主按钮已改「直接写入键盘（推荐）」）。
  - 「当前生效方案」只在 PresetPage 一键应用成功时更新；编辑器保存到外设/写 M 路径不写该键，会沿用旧名或回退「配置 1（常用 / 自动）」。
  - 首次引导「不再提示」都是 AppStorage（本进程），不跨重启持久化；重置设置不重新展示引导。
  - `SaveGuideDialog`（view/Dialogs.ets）成功弹窗原文未改（未含 Win+Alt 快捷提示，状态文案已补）。

## 4. 验证（2026-12-16 第五轮）

```text
devecocli build（清理后）      → BUILD SUCCESSFUL，0 Error / 0 告警
devecocli check lint             → 0 error / 9 warning
devecocli check arkts            → 0 error（65 文件；22 条声明型 warning，+INTERNET）
node /tmp/hj-harness/run-all.cjs → 102 / 90 / 54 / 79 / 87 / 65
python3 tools/validate-catalog.py → ALL OK（含 1 条容差 WARN）
python3 tools/build-catalog.py --check → OK（16 预置/8 索引与 .d 一致）
CatalogSync mock 集成测试 → 16/16 PASS
EditorSafeArea mock 单测 → PASS（三类全 0→12vp；cutout/system/nav 换算）
```

**真机未做**（用户下班、设备离线）：横屏左右旋转 AvoidArea 截图、在线同步真机网络/权限弹窗、首页/引导真机观感。

## 5. 已知边界 / 待办

- `re/` 已整理为 `re/android/{apk,jadx,apktool,extra,jadx_extra}` + `re/ios/{payload,dump}`（均 gitignore）；`tools/dump-ios.sh` 可重建 iOS 产物，iOS 对照审查见 `docs/24-ios-parity-audit.md`。
- 游戏中文名/别名/分类为推断（`nameInferred`）需后续核实；catalog 在线源的 Pages 未启用；#84 的 `canOpenLink` 一键开游戏未做。
- 无真机 → #83 验收的“真机横屏截图验证避让效果”未完成。
