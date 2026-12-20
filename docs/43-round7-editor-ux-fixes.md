# 43 · 第七轮：用户真机反馈的编辑器体验修复（#191–#195）

> 2026-12-20。用户醒来后在真机上试用编辑器，提出 6 条体验反馈；去重后开 5 个 issue（#191–#195），
> 11:xx–00:xx 完成修复、门禁与独立复核。用户随后说“手机准备断开了，修复好后等我下次连上再验证”，
> 所以**本轮修复未做真机复验**（仅用断开前的复现确认了 #191 的现象）。

## 1. 结论

- `devecocli build` → BUILD SUCCESSFUL
- `devecocli check lint` → 0 Error / 14 Warning（原 `@Component` 性能提示）
- `devecocli check arkts` → 0 error / 24 warning
- `node tools/run-selftest.mjs` → **833/833** 通过（新增 4 条 Catalog 退役判定断言；Preset 100→104，Catalog 43→47）
- `python3 tools/validate-catalog.py` → ALL OK（5 款 / 15 个安卓包名 / 10 份预置 / 182 键位）
- **真机验证：待用户下次连接**（下节列出需验项）

## 2. 用户 6 条反馈 → 5 个 issue

| 用户反馈 | Issue | 修复 |
|---|---|---|
| ① 拖到顶部的图标没法再拖？应该全屏任何位置都能拖 | **#191** | 顶部状态栏 Row+两个 Text 设 `HitTestMode.None`（不再拦截下层画布）；原「点状态栏看全文」入口移到「保存/更多 → 查看状态详情」。工具栏外层 Row 不再 `width('100%')`，改成自适应 EditorToolbar 实测宽并用 `toolbarWrapLeft()` 定位（左右空白处不再挡画布；按钮区保持原 hitTest） |
| ② 拖动像被“自动对齐”粘住，左一下偏左右一下偏右，不够细 | **#192** | 磁吸阈值 6→3vp；「保存/更多 → 截图与显示 → 拖动磁吸：已开启/已关闭」可临时关闭（`editorDragMagnetEnabled`，PersistentStorage 持久化，默认开）；属性面板增加“1vp 四向微调 + 可关磁吸”提示 |
| ③ 选分身 3 后三条虚线都指向消失的原始点位 | **#193** | `syncLinkLines()` 删除 type8（分身）的母键↔子触点连线循环（母键是 hidden），只保留 type10「一键两击」母键↔蓝「松」点虚线；同步注释 |
| ④ 防吃鸡类游戏视角失灵靠什么？哪些开哪些不开？＋点击方式说明 | **#194** | `EditorHelpOverlay` 新增「点击方式怎么选」「防止吃鸡类游戏视觉失灵（防失灵）」两节（K3 与 USB 两种模式都能看到）；EditorConfigPanel 防失灵建议文字 10fp→12fp、补“只在出现视角转不动/鼠标失灵时开启” |
| ⑤ 有些游戏已下架，是不是删一下 | **#195** | 删去 3 款已停运游戏（pubgm 绝地求生：全军出击 / zjz 终结者2：审判日 / lx12 量子特攻），catalog+rawfile 同步删除 6 份预置并更新 index 数量/哈希/版本；`CatalogModel` 新增退役 id/包名判定，`mergeGames/mergeMetas` 过滤旧在线缓存（防复活）；新增 4 条 Catalog 断言 |
| ⑥ 按“～”没找到按键显示在哪里，是不是新键默认在正中？ | **#191**（同根因） | 「～」= keyCode 78，本来就在荒野行动官方预置里，设计坐标 (5535,153) → 屏幕右上角，被顶部状态栏盖住，所以按物理 ～ 只是把已有控件选中却看不到。修好 #191 的顶部遮挡后可见可拖。 |

## 3. 真机复现（断开前，供 #191）
- 和平精英「我的配置」编辑器：Q 原 `Stack [347,390,487,530]`，从顶边 (417,393) 拖 (500,600) 可动（→[427,583,567,723]）；再拖到 (600,120) 落到 `[537,52,677,192]`。
- 从 Q 中心 (607,122) 拖到 (700,420) → 完全不动（顶部状态栏拦截）。
- 布局树里 `Stack [2680,15,2820,155] Text "~"` 在顶部状态条下。
- 测试副作用：本次把 Q 拖到了顶部（只改编辑器内存状态，未保存到存档、未写入键盘）。等用户下次连接后真机复验时留意如果有未保存提示/自动存档，直接放弃即可。

## 4. 独立复核

两名只读复核者（`review-r7-editor`：编辑器/帮助；`review-r7-catalog`：目录清理）复核 diff，结论均为**可合并、无阻断**。

- **review-r7-editor**：`HitTestMode.None` 语义、`toolbarWrapLeft()` 在测量后与旧居中公式等价、`onWidthChange`/`toolbarWidth` 反馈收敛、`magnetEnabled` 持久化顺序、type8 连线删除无遗漏、帮助两分支都可见 — 均核对通过。
  - 指出 2 个待真机复验点：① `HitTestMode.None` 只让触摸穿透，不改绘制——顶部状态栏 85% 深色底板**视觉上仍可能盖住「～」**（需真机确认）；② `canvasW` 初值 320、`toolbarWidth` 初值 0 时 `toolbarWrapLeft()` 首帧为 -75vp（测量后即等价，可能一闪）。
  - 次要：过期的状态栏注释（已改）。
- **review-r7-catalog**：复算 `gamesHash`/`presetsHash` 一致、catalog 与 rawfile 字节一致、无孤儿、退役判定只过滤 cached/online 且不误伤、旧「我的配置」落到「未归类」仍可见。
  - 指出 `rawfile/presets_raw` 仍残留 lx12.d / pubgm.d / zjz.d（会打进 HAP，且 EditorPage.loadPresetNames 会枚举）——**已在本轮一并删除**（保留 cf.d/hyxd.d），删后 selftest 833/833、validate-catalog ALL OK。
  - 次要（未改）：`tools/build-catalog.py --check` 不能发现多余预置文件；测试夹具中还以 `pubgm` 作为 id 别名（未调退役判定）；部分历史注释/文档计数过期。

## 5. 待真机复验（下次连接）
1. 顶部「～」: 能点中、能拖；把 Q 拖到顶部后，能从中心拖回。
2. 工具栏按钮/拖动把手/删除区/导入截图后宽度变化（toolbarWidth 首帧、居中）仍工作；「保存/更多 → 查看状态详情」能弹窗。
3. 磁吸：拖动手感变轻；菜单「拖动磁吸」切换后无参考线/完全跟手；重启后开关保持；属性面板提示可读。
4. 分身 3：无 3 条汇聚虚线；type10 的虚线仍在且选中时高亮。
5. 帮助：新两节在 K3 与 USB 模式能看到，滚动正常；防失灵文字变大；「鼠标保护」名称与面板一致。
6. 目录：游戏列表只剩 5 款；之前的我的配置（含已删游戏）显示在「未归类」且仍可编辑；在线缓存刷新后不复活。

## 6. 补修 #197：状态条视觉遮挡（用户装 26c2bb4 后仍说看不到「～」）

- 反馈：装完 #196 后“还是看不到「～」按键在哪”。
- 原因：#191 的 `HitTestMode.None` 只改命中（触碰能穿透），不改绘制；顶部状态 Row 的 85% 深色底板仍画在 canvasArea 上面，把右上角的「～」压住。
- 修法：`@State topStatusObscured` + 状态 Row `onAreaChange` 实测 `topStatusHeight`；`refreshTopStatusObscured()` 在 `touch()` / 画布 onAreaChange / 状态条 onAreaChange 调用：只要任一可见控件（按键 40vp、子触点、摇杆 sizeVp、方向盘、视角；隐藏的 type8 母键不计）与状态条区域相交，整条状态条 `opacity(0)` 淡出；控件离开后恢复。占位与高度测量保留（opacity 不改布局）。
- 验证：build SUCCESSFUL；lint 0 Error/14 Warning；arkts 0 error/24 warning；selftest 833/833。**未真机复验**（手机未连上 hdc）。
- 预期验证：进入带「～」的和平精英/荒野行动预置 → 顶部状态条淡出、「～」看得见且可点/可拖；把「～」移出顶部后状态条恢复。

### 6.1 #197 独立复核（review-r7-197）与修正

复核结论：初版**不建议合并（阻断）**，指出：
- **P1（阻断）**：打开「～」属性面板时该键被 hidden=true → `refreshTopStatusObscured()` 算成 false；`closeCfgPanel` 两个分支只 syncKeyStates 没 refresh（状态 Row 的 onAreaChange 又只在高度变化才 refresh），关面板后状态条重新以 opacity 1 盖住「～」——验收必走路径。
- **P2**：视角节点用 `KEY_SIZE_VP/2=20` 算上沿，实际 EDItOR_MOUSE_SIZE_VP=55（应 -27.5）。
- P3 拖动 move 期间不实时重算（松手才切换）；P5 opacity 0 的 accessibility 文本仍在、lockfile 换行噪声。
已修：
- 状态 Row onAreaChange 改为 h>0 无条件 refresh（0.5vp 去抖仅用于 topStatusHeight 赋值）；`onShown` sync 段补 refresh；`closeCfgPanel` 两个分支（飞回动画结束、无动画）在 syncKeyStates 后补 refresh；
- 视角遮挡改用 `EDITOR_MOUSE_SIZE_VP / 2`；
- 4 类拖拽 update（按键/子触点/摇杆/方向盘/视角）在增量 sync 后加 refresh（实时淡出/恢复）；
- 还原 oh-package-lock 的换行噪声。
重跑：build SUCCESSFUL；lint 0 Error/14 Warning；arkts 0 error/24 warning；selftest 833/833。
