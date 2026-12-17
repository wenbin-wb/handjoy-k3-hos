# 25 · 第六轮整体审查与修复（无 Issue 的巡检轮，2026-12-16 夜–17 凌晨）

> 触发：用户「再整体检查下，看看有什么优化或者需要修复的地方，各个方面都要仔细审查」+「re/ 目录没更新吗？iOS 的包需不需要反编译？现在可以跟 iOS 做比对」。
> 做法：4 个独立只读审查（代码正确性 / 体验·文案·a11y / 工程·文档·仓库 / iOS 对照）+ Lead 复核修复；**无真机**（用户已下班）。
> 结果：**修掉 1 个高（自动存档自 #72 起恒失败）+ 若干中**；iOS 对照结论「无需全量反编译，Mach-O 用 strings/otool-ov/lproj 做方法/文案级对照足够」；`re/` 已按 `re/android` + `re/ios/{payload,dump}` 整理。
> 验证：`devecocli build` 0 Error / 0 告警；lint 0 error / 9 warning；arkts 0 error / 65 文件 / 22 声明型 warning；Node 自检 **102 / 90 / 54 / 79 / 89 / 65**（Edit 87→89）；`validate-catalog.py` ALL OK；`build-catalog.py --check` OK；`dump-ios.sh --dry-run` 干净树 exit 0。

## 1. re/ 目录 + iOS 产物 + 「iOS 要反编译吗」

- 本地 `re/` 之前还是旧布局（`re/jadx` 等），而 docs/tools 早已按 `re/android/...` 引用 → 已整理为：
  `re/android/{apk,apktool,extra,jadx,jadx_extra}`、`re/ios/payload/Payload/ultraman1.app/`、`re/ios/dump/`（均 .gitignore，不入库）。
  `python3 tools/collect-audit-refs.py` → 165 个引用全部命中；`tools/decompile.sh --dry-run` 已是 `re/android/...`。
- 新增 **`tools/dump-ios.sh`**（可复现提取，非全量反编译）：
  - `re/ios/payload/` = IPA 解压；`re/ios/dump/` = `Info.plist(.txt)`、`strings.txt`（92k 行）、`objc-classes.txt`（**461 个 App 类**，含 196 个 ZW/HJ，从 `otool -ov` 的 `__objc_classlist` 段取）、`otool-ov.txt`（32 万行类/方法/ivar 结构）、`lproj/{zh-Hans,en,th,...}/*.strings`、`nib-classes.txt`（40 个 nib basename）。
  - 修了两个产物失真：① `nm` 只有导入系统类（0 App 类）→ 改从 otool-ov 取；② `.nib` 是目录，`ls` 展开成 43 行垃圾 → for-loop basename 40 行；③ 干净 clone `--dry-run` 之前会 exit 1（存在性检查在 DRY 之外）→ 已修。
  - 平台：`otool -ov`/`objc-classes.txt`/`Info.plist.txt` 仅 macOS；Linux/Windows 只能 `strings`/`lproj`/`nib-classes`（GNU nm 不解析 Mach-O），README 已写。
- **答「iOS 需要反编译吗」**：不需要全量。IPA 是编译后的 Mach-O，没有 jadx 那种一键还原源码的等价工具；`strings`/`nm`/`otool -ov`/nib/本地化已足够做方法/文案/UUID 级对照；要字节级语义再用 Ghidra 定点看伪代码（本轮未做）。
- 审查文档：`docs/24-ios-parity-audit.md`（405 行，F1–F8 + X1–X5，带 iOS 证据行号与置信度）。要点：
  - 协议底座与 Android 同源（6 个 UUID 2001/2102/2103/2010/2011/2100 + V2 FFF2/3/5/6/7/9 + OAD）；无宏/映射主链路缺口。
  - **唯一值得补的协议差**：iOS 会写 `0x2010`「当前压枪档」（`writeGunConfigIndex:`、`queryGunConfigIndex`、文案「当前使用:配置%d」）；鸿蒙只读 → **列为下轮真机 A/B 后加按钮，未验证前不上**。
  - 第二条待证：`0x2001`（TSCONFIG_CURRENT_INDEX_UUID）疑似「当前索引」而非 Android setAutoMode 只写 0 → 不在本轮改。
  - 可借交互：推荐配置/我的配置显式「添加到我的配置」、比例不匹配提醒、K3 配对引导步骤、防失灵建议完整清单、「修改完成后记得应用到键盘」→ 已修（§3）；iOS 无游戏启动 scheme、无内置游戏名表 → 不要做；iOS 独有协议（work interval/音频/随机点击/辅助触控/鼠标回中延迟/flash log…）不盲跟。

## 2. 独立审查规模

| 审查 | 报告 | 结论 |
|---|---|---|
| 代码正确性/回归 | `/tmp/hj-round6-audit/code.md`（166 行） | 1 高 + 3 中 + 4 低（含 1 高：saveAuto 恒失败） |
| 体验/文案/a11y | `/tmp/hj-round6-audit/ux.md`（238 行） | 高 2 / 中 8 / 低 11；「#86 去黑话半成品」 |
| 工程/文档/仓库 | `/tmp/hj-round6-audit/eng.md` | 7 必须修（数字/路径/工具脚本/文档入口） |
| iOS 对照 | `docs/24-ios-parity-audit.md` | F1–F8，含 1 个 P1（0x2010 写，待真机） |

（`/tmp` 报告不入库；结论与采纳情况见下。）

## 3. 本轮已修

### 3.1 高/中（代码）
- **[高] EditStore.saveAuto 恒 false（#72 回归）**：`saveAuto → saveVia → nameError('__auto__')` 被保留名规则拒 → 自动存档自第四轮起从未成功、恢复自动存档永远为空。修：`saveAuto` 走新的内部事务 `saveAutoTransaction`（仍共用 `saveTransaction` 的 updatedAt 语义），用户路径 `saveVia('__auto__')` 仍拒绝。回归 `EditSelfTest.ets:924-940`（+2，Edit 87→89）。
- **重连计数永不累加（#55 回归）**：`onConnected` 在 init 开头就清零 attempts → init 超时/看门狗失败后无限重连。修：新增 `HjBleHooks.onInitDone(seq)`（runInitSequence+probe 都成功且代际一致才调），HjSession 在 `onInitDone` 且 seq 匹配/connected 时才清零；用户主动 connect 的 reset 保留。
- **handleInput 未拦 helpVisible**：使用帮助模态打开时物理键仍新增/选中/改 keyRaw → 在按下态跟踪后加 `if (this.helpVisible) return;`。
- **编辑器 gameId 恒 0**：删除从未赋值的 `@State gameId`；doWrite 不再用 0 覆盖 `cfg.gameId`（用 mapping.gameId）；设置游戏名称/载入预置改用 mapping.gameId。边界：无「给新游戏指定数字 id」的 UI（协议层无可靠映射）。
- **scan() 不 cancelReconnect**：扫描前 cancel 重连定时器，避免 2s 后重连把刚起的扫描停掉。
- **readXiaoyaoMap 代际/错误码**：`readBytesEx` 返回本次错误码（`HjReadResult`），await 后校验 connSeq，失效不写 xyStatus；`lastMapReadError` 用本次结果。
- **PresetPage 一键应用不写宏**：写前并入 `MacroStore.validateForWrite`；写成功且 diff 0 后 `plansForWrite → session.writeXiaoyaoMacro`（0 宏不写；宏失败提示且不刷新「当前生效方案」）。
- **PresetPage selectMeta 竞态**：加 selectSeq，晚到结果不覆盖 detailKeys。
- **AppLog.sanitize 误伤「」**：删全局 `「…」→「<已脱敏>」` 替换（保留 名称= / 已连接： / MAC / 长 hex / 长数字）。
- **CatalogSync 失败 message 透出原因**（`out.message=lastError`）。

### 3.2 高/中（文案/体验）
- **PresetPage 去技术词**：默认详情只留「键名」（`#id`/`type N`/`x,y` 仅专业模式）；`适用机型 6` → `deviceLabel()`（3→Kmax/Kmax2/D3、6→King1/K3；专业模式追加型号 N）；确认/Toast/a11y 的「A 空间」→「配置 1（常用 / 自动）」；成功 toast 字节数仅专业模式。游戏包名也收专业模式。
- **编辑器/宏面板去黑话**：`逍遥模式`→玩家话；`opcode`→「无法识别的按键数据」（专业模式保留 opcode）；`0x2100`/`acv.java`/`aby`/`按下帧`/返回码/字节等默认隐藏（专业模式保留）；EditorMacroPanel 新 `@Prop developerMode`，EditorToolbar a11y 同；DevicePage 压枪「配置 N」→「压枪档 N」（与键位配置 1/2 区分）。
- **帮助/菜单叫法**：HelpPage「更多 → 保存到外设」→ 实际「更多 → 保存到键盘 · 配置 1（常用 / 自动）」；「一键写入键盘」→「直接写入键盘（推荐）」；「设备测试」统一「按键测试」（Index 次级入口/Dialogs/HelpPage）；Index 次级「官方预置」→「推荐配置」。
- **首页当前生效方案**：EditorPage 写成功（diff 0 且宏无失败）后 `rememberAppliedPlan`：写 `SettingsStore.last_applied_preset` + `AppStorage('last_applied_preset')`，label=`${mapping.title || '自定义键位'} · ${slotLabel(target)}`。
- **引导卡穿透**：`guideCardShowing()` 时画布 Stack `.enabled(false)`（保守方案：整块画布冻结；工具栏不在画布内仍可点「导入游戏截图」，「不再提示/选择相册截图」仍可点）。**取舍：卡片外画布也不可点**，真机确认；原 `HitTestMode.Transparent` 的穿透已消除。
- **诊断页宏文案**：`DiagnosePage:308`「本版不下发宏」→ 宏已支持（宏库/动作编辑/绑定/0x2100）。
- **浅色 warning 对比度**：Index 蓝牙关闭条 `.warning`(#B26A00 3.78:1) → `.danger` (#C4342B 4.83:1 浅 / #FF7B7B 6.51:1 深)。
- **重置清引导**：SettingsPage.doReset 清 `homeGuideDismissed`/`editorGuideDismissed`；Index `syncFromSettings` 重读并 syncGuide（不重启也再出现）。
- **Index 蓝牙关时扫描按钮**：onTap guard btOn（先刷新再提示）。
- **iOS 可借**：比例不匹配提醒（confirmApply 比 ratio/currentRatio，不阻断）；词统一「推荐配置 / 我的配置」+ 详情「添加到我的配置」（EditStore.save 新存档、冲突加后缀）；HelpPage 增 K3 配对 4 步（iOS 中文原文扩为可执行步骤）；防失灵建议清单（去重复「跳跃」，iOS 完整版）；保存到本地成功后「修改完成后，记得应用到键盘哦」。
- **a11y**：PresetPage 搜索框/配置源输入 accessibilityText；EditorMacroPanel 输入 34/38→44vp；行内按钮「应用」→「写入键盘」（a11y 同步）。
- **工程/文档**：README 数字（自检 102 + 预置 65 + 内置库 37/诊断页合计 102 + 逍遥 90 + 桥接 54 + 宏 79 + 编辑 87；16 预置/8 游戏）、轮次标签（README/HANDOFF 的「第四/五轮」混用）、HANDOFF lint 明细（Widgets5+EditorWidgets2+EditorToolbar1+EditorMacroPanel1）与代码地图新模块、docs/18 勘误#1/#9（catch 计数标作废并给复算口径；宏 55→79）、docs/23 re/ 说明、旧路径 `re/apk|re/jadx|re/apktool`→`re/android/...`（tools/build-catalog.py、catalog/README、docs/21/23/14、MacroStore/EditSelfTest 注释）、README/HANDOFF 增加 docs/22–24 入口与 catalog/HelpPage 功能介绍、`collect-audit-refs.py`「CI 门禁」改为本地校验（CI 只跑 catalog）、tools/README iOS 平台说明、**`build-catalog.py --check` 跨天误报修**（默认沿用现有 index.updatedAt；跨日不再 DIFF）。
- 其他：`tools/build-catalog.py` 默认 touchdata 改 `re/android/apk/assets/touchdata`（之前 `--check` 直接 FileNotFoundError）。

## 4. 未修 / 边界（如实）

- **0x2010 写当前压枪档**（iOS F1，P1/置信度中）：需真机 A/B，**本轮未实现**；`0x2001` 同理（更弱证据）。下轮连 K3 时验证。
  - 第七轮补记（[docs/26](26-ios-only-protocol-review.md) §3.3）：`writeGunConfigIndex:` 在 `ZWMfiController`（USB/MFi）；BLE 侧 `changeHidConfigIndex…withCharacteristic:` 的 xref 只见 `ZW2541Controller` → F1 的 BLE 调用链不充分，先补证据再谈「设为当前档」（docs/24 已加补记）。
- **在线同步总超时/取消**未加（逐源 5s/8s × 3 源 + 预置逐份，无总预算；`Promise.race` 会让旧同步后台写缓存，需要给 sync 加预算+互斥）。
- **引导卡整块画布冻结**（见 §3.2）待真机确认观感；若要卡片外仍可点画布，需单独屏障层。
- **gameId** 无「新游戏数字 id」UI；只能保留 mapping 自带。**0x2001**、游戏启动（iOS 也没有 scheme）、i18n 全量（多语言）、官方宏模板、二维码分享：不做。
- 代码审查剩余低项：CatalogSync.writeSyncMeta 忽略写失败、PresetPage.loadList 同步读缓存、PageContainer/Index 双 SafeArea 监听（已确认都 off，仅开销）、AppStorage 字面量未集中常量、`view/EditorHelpOverlay.ets:89`「设备测试」一词未统一（范围外）、少量诊断向技术残留（readToEditor「数据不完整（N 字节）」「固件版本未知」等）。
- 无法真机：横屏 AvoidArea、在线同步真机网络/权限、宏时序、新文案/对比度观感。
- `docs/17`/`docs/19` 的「现测」数字为历史快照（未改，docs/25 说明最新值）。
- 3 个未使用导出（MacroTestSummary/XyTestSummary/xyBridgeTestSummary）未清（低）；仓库无 LICENSE（既有）；catalog 数据「从原 App 出厂资产提取、仅个人研究」边界说明在 `docs/24`/catalog README 中有述，未加 LICENSE。

## 5. 验证（第六轮修复后，worktree dsh-round6）

```text
devecocli build（清理后）      → BUILD SUCCESSFUL，0 Error / 0 告警
devecocli check lint             → 0 error / 9 warning
devecocli check arkts            → 0 error（65 文件；22 条声明型 warning）
node /tmp/hj-harness/run-all.cjs → Hj 102 / Xiaoyao 90 / Bridge 54 / Macro 79 / Edit 89 / Preset 65
python3 tools/validate-catalog.py → ALL OK（8 游戏/28 包名/16 预置/279 键位；1 条容差 WARN）
python3 tools/build-catalog.py --check → OK: 16 预置 / 8 索引与 .d 生成结果一致
bash tools/dump-ios.sh --dry-run（干净树）→ exit 0；完整运行 → nib 40、objc-classes 461（196 ZW/HJ）
grep -roE 'catch\s*\([A-Za-z0-9_]*\)\s*\{' … → 159；\.catch\( → 14（第六轮修复后 HEAD；docs/18 勘误#1 的 114/11 已作废）
```

> 第七轮后：预置 65→70（新增同步总预算/取消纯逻辑自检 5 条）、编辑器 87→89（第六轮 saveAuto 回归）。见 [docs/27](27-round7-followup.md)。

## 6. 复现 / 复核入口

- 审查原件：`/tmp/hj-round6-audit/{code,ux,eng,ios}.md`（临时；不入库，可重跑同 prompt 复现）。
- iOS：`bash tools/dump-ios.sh` → `re/ios/dump/`；`docs/24-ios-parity-audit.md` §8 有 grep 复现命令（`writeGunConfigIndex:`、`TSCONFIG_GUN_CONFIG_INDEX_UUID` 等）。
- `re/`：`bash tools/decompile.sh`（android）→ `re/android`；`bash tools/dump-ios.sh` → `re/ios`。
- docs 数字：README/HANDOFF/docs/23 已同步本轮；docs/24 为新；docs/22 保持第四轮快照。
