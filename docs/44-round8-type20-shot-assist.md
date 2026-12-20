# 44 · 第八轮：#199 辅助射击（type20）按键类型与 4 档 support 力度编辑入口

> 2026-12-20。对应 issue #199「[高][编辑器/压枪] 补齐『辅助射击』type20 按键类型与 4 档 support
> 力度编辑入口（压枪生效前置）」。基线 HEAD `21e7378`（#197 之后），**未 commit**；build/lint 由 Lead
> 统一跑；手机未连 hdc，**真机未验**。

## 1. 结论

用户反馈「压枪没效果」的根因是编辑器里**没有 type20 辅助射击入口**：左栏只有 7 项，选中鼠标键时
也调不出「辅助射击」，用户无法把开火键改成 type20。而 `XiaoyaoCodec.encode` 的 `deriveSupport(keys)`
只取**第一个 type20** 的 `support1..4` 写尾包 0x2011——没有 type20 时设备页写的 4 档力度会被尾包覆盖成 0。

本轮补齐：

- 鼠标键（keyCode 25..29 / 34..38）的普通按键左栏，在「按下抬起点击」之后动态出现「辅助射击」项
  （原版菜单 22 → `KeyBean.type = 20`）；非鼠标键仍是原 7 项，旧下标完全不变。
- 属性面板新增 type20 专属分支：「配置 1~4」四个页签 + 「力度」滑杆 0..100（写 `support1..4`）+
  「连点速度」滑杆 freq 1..10（复用 `onFreqChange`）；带当前值/无障碍文本、穿梭提示与撤销事务。
- 切到 type20 时：support 全 0 且 `snap.xyRecoilParam`（设备页 0x2011 快照，如 `"12 13 1E 07"`）
  可解析 → 直接带入 4 档；否则保持原值。freq ≤ 0 时默认 5。
- 去掉四处「辅助射击按键配置暂未开放」旧文案，并补操作路径。
- 未改协议编码（`deriveSupport` / 尾包 0x2011 / `EditCodec` 透传原已存在并测试）。
- 未做：`switchKey`「临时关闭压枪键」捕获（新基准 `KeyBean.SupportAttribute` 已无 per-key switchKey，
  `XiaoyaoCodec` #101 起不再写该尾，做了也是死字段）；K5 专属的 type20 写入参数、全局 supportFireSwitch
  入口（不在本轮最小范围）。

## 2. 改动清单

| 文件 | 改动 |
|---|---|
| `entry/src/main/ets/editor/EditorConfigTable.ets` | 动态功能项：`cfgItemsByKind(kind, keyRaw, mouseMacroAllowed, currentType)`；`cfgTypeByItemKey`（22→20）；`cfgSelIndexByKind` 改成按动态列表查下标；`cfgDocByKindAndSel` 改按功能项 key 取说明（新增 `cfgDocByItemKey`，含 22 的说明）；新增 support 读写/解析/带入纯函数（`supportValueAt` / `setSupportValueAt` / `supportValuesOf` / `isSupportAllZero` / `parseRecoilSupport` / `adoptRecoilSupportIfEmpty`）与常量 `SUPPORT_LEVEL_COUNT=4`、`SUPPORT_MIN/MAX=0/100`、`SHOT_ASSIST_FREQ_DEFAULT=5` 等 |
| `entry/src/main/ets/pages/EditorPage.ets` | `@State cfgSupportLevel`；`cfgItems/cfgSelIndex/cfgDoc` 传入 `currentKeyRaw()` + `DeviceHub.usbMacroMouseAllowed(hubSnap)`；`applyCfgItemType` 改用 `cfgTypeByItemKey`（不再按固定下标），切到 type20 时带入 0x2011 快照/freq 默认 5/提示；新增 host 回调 `onSupportLevel`/`onSupportChange`（走 `noteSliderUndo` 合并拖动快照）；新增 `cfgSupportValue()/cfgSupportValues()`；打开面板重置档位为 1 |
| `entry/src/main/ets/view/EditorConfigPanel.ets` | `EditorConfigPanelHost` + `EditorConfigPanelParams` 新增 support 字段/回调；type20 专属面板（配置 1~4 SegBtn、力度滑杆 0..100、当前 4 档摘要、连点速度滑杆 1..10）；改掉「压枪 4 档…力度在设备页调节」旧文案并给操作路径 |
| `entry/src/main/ets/view/EditorHelpOverlay.ets` | 快捷鍵行改掉「辅助射击按键配置暂未开放」；新增「压枪怎么开（辅助射击）」章节（K3 / USB 两个分支都有），防失灵章节编号顺延，**防失灵说明未动** |
| `entry/src/main/ets/pages/HelpPage.ets` | 快捷键行去掉旧说法；新增一行压枪设置操作路径 |
| `entry/src/main/ets/pages/DevicePage.ets` | 仅改 4 档压枪说明文案（`辅助射击(type20)专属属性面板尚未实现` 的注释也同步更正），**4 档读写逻辑未动** |
| `entry/src/main/ets/editor/EditorConfigTableSelfTest.ets` | 新增自检 58 条（见 §4） |
| `tools/run-selftest.mjs` | `COPY_DIRS` 加 `editor`；新增 `EditorConfigTable` 自检组 |
| `docs/34-ui-redesign.md` | 给旧「type20 缺口」记录补 `#199 已补齐` 的指引 |

## 3. 关键行为与依据

### 3.1 左栏动态功能项（Android 1.30.3.3326 `z1/zh.java:148-179`）

- 鼠标键（`hjdevice/k.f(i)`：25..29 / 34..38，本仓用 `XiaoyaoCodec.isMouseKey`）的**普通按键**：
  `19 普通点击, 16 按下点击, 21 按下抬起点击, 22 辅助射击, 23 连续点击, 24 分身模式, 20 吃鸡视角`
  （K3/BLE 8.5 上「按键宏 27」按 Android `!k.f(i) || (l() && version > 8.11.0)` 隐藏）。
- 其它 keyCode / 未选中控件：原 7 项不变（`19,16,21,23,24,20,27`）。
- `mouseMacroAllowed` = `DeviceHub.usbMacroMouseAllowed(hubSnap)`（USB 且固件 ≥8.11 才为 true）。
  **特例**：已有 type23（回读/导入/绑定）的鼠标键仍保留「按键宏」项，否则它会被
  `cfgSelIndex` 判成「未映射类型」而显示「暂未开放」只读提示、破坏回读索引。
- 类型映射新增 `22 → XyOp.TYPE_FIREKEY_SUPPORT(20)`；`cfgSelIndexByKind` 对鼠标键的 type20 返回 3；
  22 未出现（非鼠标键）时仍返回 -1（保留 #120 的只读提示语义）。
- `cfgDocByKindAndSel` 不再按 `sel` 下标写死 0..6，而是用同一张动态列表取 `items[sel].key` 后再查文案
  ——否则鼠标键 sel=3 会拿到「连续点击」说明（串位）。
- `applyCfgItemType` 不再读 `CFG_ITEM_TYPES[idx]`（动态列表下标已不平行），改为 `cfgTypeByItemKey(key)`。
  `CFG_ITEM_TYPES` 这一导出常量保留不动（原 7 项）。

### 3.2 type20 面板与力度写入

- 「配置 1~4」= `support1..4` 4 个页签（`EditorPage.cfgSupportLevel` 0..3，纯界面态）。
- 「力度」滑杆 min 0 max 100 step 1；`onSupportChange(v, mode)` 写对应 `supportN`：
  `noteSliderUndo(mode, supportValueAt(c, lv) !== next)` → `setSupportValueAt(...)` → `touch()`。
  沿用 #181 的 `SliderChangeMode.Begin/End/Click` 事务，一次连续拖动只压一个撤销快照（不是每帧）。
- 显示「配置 N 当前力度：X（0–100，越大压枪越强）」「当前 4 档：a / b / c / d」；
  滑杆 accessibilityText 带档位与当前值。
- 「连点速度」滑杆 1..10，复用 `params.freqDisplay` + `host.onFreqChange`（已有 #181 滑杆事务）。
- 切到 type20 且 `freq <= 0` → 置 5（`SHOT_ASSIST_FREQ_DEFAULT`）。
- 切到 type20 且 `support1..4` 全 0 → `adoptRecoilSupportIfEmpty(c, this.snap.xyRecoilParam)`：
  按 `DevicePage.recoilValues()` 同口径解析 `HjProtocol.toHex` 的 4 字节串（`"12 13 1E 07"` →
  18,19,30,7），拷入 4 档并给提示「已带入设备当前 4 档力度」。空串/段数不是 4/非法 hex → 返回 false、
  保持原值。**非全 0 一定不覆盖**（回读/导入/刚调过的力度优先）。
- 旧类型专属字段清理逻辑维持原样，**不清理 support1..4**（切走再切回仍保留已调力度）。
- `forceNoRepeat` 等回显字段未动；`switchKey` 未做（见 §1）。

## 4. 自检

`node tools/run-selftest.mjs` → **893/893 通过**（基线 833 + 新增 `EditorConfigTable` 组 60 条；
未改任何既有断言）。新增断言覆盖：

1. 非鼠标键/未选中 仍是 7 项、旧下标 1→0…23→6 全不变、非鼠标 type20 仍 -1；
2. 鼠标键列表 `19,16,21,22,23,24,20`、type20 下标 3；25..29/34..38 十个码全命中；
3. `mouseMacroAllowed=true` 时恢复 27（下标 7）；type23 鼠标键回读仍保留 27 且下标 7；
4. `cfgTypeByItemKey('22') === 20`、原 7 项映射不变；
5. 说明按 key 取：鼠标键 sel=3 是辅助射击说明、非鼠标 sel=3 仍是连击模式；
6. support 4 档读写/夹紧 0..100/越界档不改；
7. `parseRecoilSupport` 正常/小写/空/3 段/非法/5 段；
8. `adoptRecoilSupportIfEmpty` 全 0 带入、非全 0 不覆盖、空串/非法不带入。

`node tools/run-selftest.mjs --group=EditorConfigTable` 单独跑 → 58/58。

## 5. 未做 / 风险

- **真机未验**（手机未连 hdc）。
- build / lint / arkts 由 Lead 统一跑（本轮未执行 devecocli）。
- `switchKey`（临时关闭压枪键）未做：新基准已无 per-key 该字段、编码器不写，属死字段。
- 非鼠标键若回读出 type20（理论外层可能出现的导入文件）仍按 #120 显示「暂未开放」只读提示，
  不改其 type；type20 面板分支用 `!params.unsupportedType` 门控。鼠标键才是原版入口。
- 按键宏在鼠标键上的动态隐藏只按 `usbMacroMouseAllowed(hubSnap)`（USB & 固件≥8.11）+「当前 type23
  特例」；Android 的 `l()`（策略）条件本仓策略恒 Utman，未单独建模。
- K5/K6 的 type20 输入通道、全局 supportFireSwitch 入口不在本轮范围。

## 6. 真机验证步骤（下次连上后）

1. 连接 K3（BLE）→ 编辑器载入一份带鼠标左键（keyCode 25）的预置（如和平精英/荒野行动）。
2. 点鼠标左键 → 左栏应出现 8 项内按 K3 8.5 隐藏「按键宏」后的 7 项：普通点击 / 按下点击 /
   按下抬起点击 / **辅助射击** / 连续点击 / 分身模式 / 吃鸡视角；点「辅助射击」→ 标题「左键 · 辅助射击」。
3. 左栏再选普通键（如键盘 110）→ 应回到原 7 项（无辅助射击、有按键宏）。
4. 点「辅助射击」后右栏出现「配置 1~4」4 个 tab、力度滑杆 0..100（带当前值）、连点速度 1..10、
   提示「游戏里用 Win / Ctrl + 1~4 切换 4 档」。
5. 选配置 1 → 拖力度到 60 → 切配置 2 → 拖到 30 → 切换 tab 再切回 1 应仍是 60；「当前 4 档」同步显示。
6. 先到设备页「从键盘读取 4 档」得到非 0 的 4 档（如 12 13 1E 07）→ 回编辑器把另一个 type1 的
   鼠标键（未调过 support，全 0）改成「辅助射击」→ 应带入该 4 档并提示（「已带入设备当前 4 档力度」）；
   若 support 非全 0 不应被覆盖。
7. 点「完成」→ 工具栏「保存 / 更多 → 保存到键盘」→ 回设备页「从键盘读取 4 档」→ 回读的 4 字节
   应与编辑器里配置 1~4 的 support1..4 一致（0x2011 尾包 = 第一个 type20 的 4 档）。
8. 进游戏按住该开火键 → 应有效果；Win / Ctrl + 1~4 切档后力度随之变化。
9. 帮助（工具栏「保存 / 更多 → 使用帮助」）与帮助页：不再出现「辅助射击按键配置暂未开放」，
   「压枪怎么开（辅助射击）」章节可见（K3 / USB 两种模式）、防失灵说明与编号正常。


## 7. 独立复核（review-r8-type20）与修正

复核结论：**可合并，无阻断**。核心链路（鼠标键 → 左栏辅助射击 → type20 → support1..4 → cfg.support → 0x2011 尾包）静态追踪成立，动态列表/索引/面板绑定/快照带入/自检均通过。

已在合并前顺手修的次要项：
- **全 0 快照**：`adoptRecoilSupportIfEmpty('00 00 00 00')` 原返回 true 会让状态谎称「已带入」→ 改为 false，并补 2 条自检（891→893）。
- **旧快照跨设备**：带入前加 `hubSnap.isBle() && snap.connected && snap.xyAvailable` 门槛，断连/切 USB 的残留 4 档不拿来填新配置。
- **USB 帮助误导**：USB 幽眼写映射不消费 cfg.support（D4/K5 有自己的设备页「压枪（辅助射击）」4 档）→ USB 分支的「压枪怎么开」改为提示去设备页设置，不再照抄 K3 的 type20 步骤。
- **自检**：把「解析小写 hex」的样例从 `01 02 03 04` 改成真正含 a-f 的 `0a 0b 0c 0d`（期望 10,11,12,13）。
- 还原 `oh-package-lock.json5` 换行噪声。

未修（非阻断）：Android 8.11.0 边界用 `usbMacroMouseAllowed` 是 ≥，Android 是 >；deviceType 4/8 的「不显示辅助射击」条件未建模；type20 画布图标仍用 default（普通点击图）；`CFG_ITEM_TYPES` 已无调用；多个 type20 只取第一个 support 生效（已有 EditCodec.notes，未在 EditorPage 展示）；switchKey/supportFireSwitch/K5 参数未做。
