# 21 · #80 第 2 部分：可做核心功能评估（宏编辑 / 绑定 / 下发 与其它纯协议缺口）

- 日期：2026-12-16（Asia/Singapore）
- 基线：`dsh-round4` 工作树（HEAD `a3439e7` + 本轮未提交改动）。**本文只做评估，未改代码。**
- 证据：
  - **Android 一手**：`re/android/jadx/sources/**`（本地反编译源码；下文 `z1/…`、`com/handjoy/utman/…` 均指 `re/android/jadx/sources/` 下路径，行号为本地这份反编译产物行号）。**路径说明**：写作时 `re/` 不入库、位于主仓库根 `/Users/wenbin/DevecostudioProjects/handjoy-k3-hos/re/android/jadx/sources/`；主仓库的新版 AGENTS 已改称 `re/android/jadx/sources/`，若目录后续迁移，同一份源码按新路径阅读即可。
  - **鸿蒙现状**：`entry/src/main/ets/**`（写作时工作树）。行号会随本轮并行编辑漂移，阅读时以「符号名 + 原文」为准。
- 重要时点说明：**截至 2026-12-16 约 15:00 的工作树快照**，**#80 主线（M 空间写入）已在 `EditorToolbar`/`EditorPage` 等文件中改好**（未提交、我未验证构建/真机）。因此本文把 M 写入记为「已有改动、待真机验证」，而不是「未实现」；相关旧文档/旧注释的收口另列。
- 与既有资料的关系：`docs/14-android-parity-audit.md` 把宏面板列为「暂缓（用户当时明确暂不做）」；`docs/15` 指出的 #4「宏链路零接通」与 #80 的结论一致。**本文把宏拆成「触摸采集录制（不可做）」与「可视化编辑/绑定/下发（纯协议，可做）」两件事，后者不应再被前者连坐。**

---

## 0. 结论先行

1. **「宏的可视化序列/坐标/延时编辑 + 绑定 + 下发」可行，且不依赖触摸注入、悬浮窗或安卓的屏幕触控录制。** 这是一条纯 BLE 协议链路：应用侧宏库 → `aby` 宏字节 → `0x2100` 分块写宏 → `0x2102` 写映射（type23 指令带上宏槽位号）。**唯一不可做的是「在游戏画面上录制触摸动作」**（需要触摸采集/悬浮层，见 `docs/04`），可以改为「手动摆点 + 时间轴」。
2. **仓库已具备约 80% 的底层积木，缺的是「库 + 界面 + 接线」**：`MacroModel/MacroCodec`（逐字节编码、槽位、校验、自检 55/55）、`HjBleCentral.writeXiaoyaoMacro`（0x2100 写入）、`XiaoyaoCodec` 的 type23 槽位/`macroValid`、`EditCodec` 的 `macroId/macroIndex/macroValid` 透传都已有。**`writeXiaoyaoMacro` 目前没有任何调用方，`HjSession` 未暴露包装**；没有宏库存储、没有宏编辑 UI、没有「选宏/绑定」入口、没有「先上传宏、再写配置」的编排。
3. **M 空间写入**：Android 源码有明确且完整的 M 写入链路（`header[3]=slot`，A=1/M=2，共用 `0x2102`）。旧结论「原版无 M 写入通道 / 设备仅 A 可写」是**误读**（漏看了 `abw.a(int)` → `acc` 的 slot 字节；`adl` 恒写 `0x2102` 恰恰说明槽位在包头里）。**本轮工作树已加 A/M 两个入口**（待真机验证）。在真机确认前，不能写「M 写入已可用」。
4. 其余纯协议缺口（按重要度）：
   - `0x2001` **setAutoMode 写 0**：Android `MainPresenter` 回前台会 `abt.d()→adl.d(0)`（0x2001 写 1 字节 `0`），HOS 未实现，**语义未核实**，低优先级、先 A/B。
   - **非 K3 / 特殊键型专属配置项**：Android `acj.b(int)` 会按设备/键型动态加「辅助射击(22)」「MOBA模式(25)」；HOS `EditorConfigTable` 固定 K3 的 7 项、注释已承认这两项不出现。`XiaoyaoCodec` 已有 type20/type3 的编码能力，缺的是 UI 入口与按机型/键型的条件判断。无设备可测，低优先级。
   - `macro_touch.d` **导入/导出**是兼容性加分项，**不是设备协议必需**（见 §3.4）。
5. **仍未实现且不应尝试**（平台/权限/高危）：跨应用触摸注入、全屏悬浮窗、安卓式游戏内触控录制、USB 调试激活、UsageStats 自动识别游戏、云端宏/游戏大厅、固件 OAD 写入。依据见 `docs/04-harmonyos-capability.md` §3/§4、`docs/14` §2 与 `AGENTS.md` §2.3。
6. **优先级建议**：
   - **P0（先做）**：M 写入的**真机验证与收口**（A 未被覆写、M 生效、回读一致；然后同步 `AGENTS.md`/旧注释/旧文档；失败则撤回并留证）。
   - **P1**：宏能力——先做「宏库 + 绑定 + 上传 + 最小编辑器」。粗估 **4–6 人日**（含测试，不含跨设备）；若只做「导入已有 `macro_touch.d` + 绑定 + 上传」不做图形编辑器，约 2–3 人日。
   - **P2**：`macro_touch.d` 导入/导出、宏画布/模板（锦上添花）。
   - **P3**：`0x2001` autoMode、22/25 机型条件项。
7. 工程量均为**粗估**，没有在真机/K3 上验证宏槽位写入行为；所有「已具备」仅指静态源码与已有 Node 自检（`Macro 55/55`，`docs/19:22`）。

### 0.1 逐项总表

| 能力 | Android 依据 | HOS 现状 | 纯协议可实现 | 粗估 | 建议 |
|---|---|---|---|---|---|
| M 空间写入（A/M 共用 0x2102，header[3]） | `KeysMapToolBar.java:236-240`；`DragViewContainer.java:545-556,657-664`；`acv.java:276-281`；`acc.java:16-26`；`adl.java:65-66,168-213` | **工作树已改**（`EditorToolbar` A/M 入口、`EditorPage.confirmWrite(slot)/doWrite(...,slot)`、`cfg.slot`）；真机未验 | 是（已实现） | 已投入；验证 0.5–1 天 | **P0**：真机验证后收口 |
| 宏：库 + 可视化编辑 + type23 绑定 + 0x2100 上传 | `acv.java:242-272`；`abx.java:20-33`；`adl.java:129-166`；`aby.java:32-79`；`acd.java:209-213`；`KeyBean.java:123-152` | 编解码器/自检/0x2100 写函数有；**无调用方、无库/UI/编排** | 是（本期最大可做项） | 4–6 人日 | **P1**：建议立项 |
| `macro_touch.d` 导入/导出 | `acv.java:246-254`；`zs.java:26-31`；`MacroManagerUtman.java:349-401` | 无 | 是（导入即数据格式适配） | 0.5–1 人日 | **P2**（可选） |
| `0x2001` setAutoMode 写 0 | `mvp/presenter/f.java:98-118,228-233`；`abt.java:88-92`；`adl.java:110-112` | 只读写 0x2102/0x2103；无 0x2001 写入 | 是 | 0.5–1 天 + 设备 | **P3**：先查语义 |
| 非 K3/特殊键型配置项（22 辅助射击、25 MOBA） | `acj.java:142-160`；`a.java:146-154`；`i.java:495-500` | `EditorConfigTable` 固定 K3 的 7 项；**编码器已支持 type3/type20** | 是 | 1–2 人日 | **P3**：无设备不先做 |
| 触摸采集 / 悬浮窗 / 触摸注入 | `FloatViewManager`、`CaptureService` | 平台不可行 | **否** | — | 不做（`docs/04` §3–§4） |
| 宏「录制」（屏幕触控采集） | `MacroManagerUtman`、`CaptureService` | 平台不可行 | **否** | — | 不做；改手动编辑 |
| 固件 OAD 写入 | `FwListActivity` 等 | 只读 | 协议上部分可行但**高危** | — | 不做（原版无回读校验） |
| 云端宏/官方宏列表 | `DragViewConfigKeyRecordMacroUtman2.java:211-233`（`mapdata.ku-lo.com`） | 无后端，且不属纯协议 | 否（网络/服务） | — | 不做（离线可用即可） |

---

## 1. M 空间写入：Android 实证（并纠正旧结论）

### 1.1 完整链路（一手 Android）

| 步骤 | 证据 | 要点 |
|---|---|---|
| 更多菜单 → A/M | `com/handjoy/utman/drag/views/container/KeysMapToolBar.java:236-240` | `keys_map_save_auto` → `q.c()`；`keys_map_save_mannual` → `q.b()` |
| 回调 → slot | `com/handjoy/utman/drag/DragViewContainer.java:657-664` | `b()` 调 `d(2)`（M），`c()` 调 `d(1)`（A） |
| 传 slot 给策略 | 同上 `:545-556` | `b(int i)` 组好 `ParamsBean` 后 `h.a().a(...).a(a, Integer.valueOf(i))`；然后 `:653` 调 `b(i)` |
| 策略接收 | `z1/acv.java:290-293` → `:276-281` | `a(ParamsBean, Object...)` 取 `Integer`（缺省 1）→ `a(paramsBean,i)` → `abwVar.a(i)`（slot）→ `abt.b(abwVar)` |
| 写进包头 | `z1/abw.java:48-51` + `z1/acc.java:11-26` | `abw.d()` 里 `new acc(this.a, this.c).a().c()`：`:18 b(258)` 写 `02 01`、`:19 a(2)`、`:20 a(this.b)`（=slot）、`:21 a(2)`、`:22 a(this.c)`（gameId 低 8 位）、`:23` 32 字节 description → **偏移 3 = slot** |
| 传输通道 | `z1/adl.java:65-66,168-213`；`com/handjoy/utman/hjdevice/g.java:29-33` | `this.q = g.v = 0x2102`；`adl.a(abw,true,5000)` 循环始终写 `this.q`，块头 `[FF, w*A, w]`，后续块 `[EF, seq]+data`（`:184-187`, `:240-256`）。**槽位不在通道选择里，在包头里** |
| 读 M 用另一特征值 | `adl.java:110-120`；`g.java:29-30` | `e(1)` 读 `q`（0x2102）；`e(2)` 读 `r`（0x2103）；0x2103 是只读回读通道，没人写它 |
| 旧文错在哪 | `docs/11-xiaoyao-protocol.md:321`、`docs/12-realdevice-verification.md:275,489-497`、`AGENTS.md:34` | 只看到 `adl.a` 恒写 `0x2102`，就断言「无选槽动作/无 M 写入路径」；**漏掉 `abw.a(int i)` 把 slot 写入 `acc` 包头第 4 字节**。`adl` 恒写同一特征值恰好证明 slot 必须在包内。`abw.a(int)` 的 setter 名与字段 `a` 在 jadx 中容易看漏 |

**结论**：Android 原版确实支持写 M；确实共用 `0x2102`；M 回读用 `0x2103`。但**「Android 源码说明设备固件会接受 header[3]=2」仍需真机确认**——源码只能证明意图与写入路径，不能证明固件行为。

### 1.2 HOS 现状（写作时工作树，未提交）

- `entry/src/main/ets/view/EditorToolbar.ets:136-154`：更多菜单新增「保存到外设（A 空间）」「保存到外设（M 空间）」，分别调 `onSaveExternal(1|2)`；`:141-142` 注释对齐 `KeysMapToolBar.java:236-240`。
- `entry/src/main/ets/pages/EditorPage.ets`：`:884-885` 接回调 → `confirmWrite(slot)`（`:3265-3311`）；`doWrite(..., slot)`（`:3313-3449`）在 `:3328-3329` 设 `profiled.slot = target`，`:3348` 设 `cfg.slot = target`；写前备份/写后回读都按 `target`（`:3371`, `:3397`）。
- `entry/src/main/ets/protocol/XiaoyaoCodec.ets` 的 `header(slot, gameId)`（写作时 `:728-736`）在偏移 3 写 `slot`；`EditCodec.toXy` 已把 `m.slot` 带入 `XyConfig.slot`（`EditCodec.ets:250` 附近）。
- `entry/src/main/ets/ble/HjBleCentral.ets` 的 `writeXiaoyaoConfig`（`~:1377-1453`）**不接收/不使用 slot**，只写 `0x2102`；这是正确的——slot 已在 blob 内。
- `entry/src/main/ets/view/EditorOverlays.ets:241-242` 已改为「读 M 后可选择写回 A 或 M」。
- **收口待办（写作时仍在，行号可能已漂移）**：
  - `AGENTS.md:34`：仍写「设备硬件仅开放 A 空间写入通道……禁止对用户暴露 M 写入入口」——与 #80 新共识冲突，**真机验证通过后才应改写**。
  - `entry/src/main/ets/ble/HjSession.ets:598-600`：`writeDeviceConfig` 的注释仍是「只有 A 空间有写入通道」，并说明「本方法不接收槽位参数」；实现上确实不需要 slot 参数（slot 在 blob 里），但文字需要改成「slot 在包头」的准确说法。
  - `entry/src/main/ets/protocol/XiaoyaoCodec.ets:9` 附近注释「写包方 `acv.java:114` 恒传 1」仍是被推翻的旧说法（`acv.java:276-282` 的 `i` 由 `DragViewContainer.d(1/2)` 传入）。
  - `docs/11:321`、`docs/12` 相关旧结论、`docs/14` 表格、`README.md:144`、`HANDOFF.md` 的「仅 A 可写」表述。
- **写后校验的注意点**：`EditorPage.doWrite` 比较回读与 blob 时**无条件跳过偏移 3**（`:3405-3407`，依据旧记录「回读恒为 0」）。M 写入后，写 M 的回读是否回显 2 未验证；**验证应直接比较「写前 A/M 备份 + 写后 A/M 回读」**，不能只看 `diff` 的结论。
- **旧资料的另一个重要更正**：`docs/11:320` 记录「向 0x2001 写 2 再读 0x2103 返回 2900099」——那个写 2 本来就是误用（0x2001 不是槽位选择器），所以该失败**不能作为「M 不可用」的证据**。

### 1.3 M 写入真机验证清单（必须先做）

1. 连接 K3（当前启动连接时仍会下发 HID？在验证前把编辑器置 CONFIG）；先读 A（0x2102）与 M（0x2103），**导出并保存原始字节**（可先用现有 `readToEditor(1)` / `readToEditor(2)` + 备份）。
2. 用「保存到外设（M 空间）」写入一份**不同内容**的测试映射（建议先导出本地存档以便恢复）；确认 sha 与 A 不同。
3. 立即回读：
   - A（0x2102）**未被覆写**（与步骤 1 的 A 逐字节一致）；
   - M（0x2103）**变成新内容**（与写入 blob 比，允许 header 差异按既有规则解释）；
   - 读回字节至少包含 22 控件等可解析结构，进编辑器能加载。
4. （可选）用另一份内容写 A，确认 M 仍保持新内容；再写回原 A/M 备份，检查恢复。
5. 若设备实际把 M 写当成 A、返回错误码、或 M 读回仍是旧内容：记录**完整错误码、状态、两次回读的 hash/前若干字节**，按 #80 的规则撤回 M 入口、保留 A-only，并更新文档（不要沉默保留一个会覆盖 A 的入口）。
6. 通过后：更新 `AGENTS.md` §2.3、`docs/11`、`docs/12`、`docs/14`、`README.md`、`HANDOFF.md` 与上述代码注释；在报告里贴出 A/M 回读对比。

---

## 2. 宏编辑 / 绑定 / 下发：可行性

### 2.1 Android 原始链路（逐环）

```
(编辑器) 选「按键宏」→ type=23 + macroId
   DragViewConfigContainer.java:185-201（固件/数量门禁）
   DragViewConfigKeyRecordMacroUtman2.java:121（setType(23)）, :655（setMacroId）
(保存) acv.a(ParamsBean, slot)
   ├─ 先 acv.a(paramsBean)（:242-273）读宏库并逐个上传
   │    · 宏库文件：acv.java:246  touchdata/<pkg>/macro/macro_touch.d
   │    · 按 paramsBean.getKeys() 顺序：仅 type==23 且宏存在且 actions.size()>0（:259）
   │    · acd.a.put(macroId, list.size())；list.size()<5 才 add（:260-263）
   │    · 逐个 aby(槽位 i, MacroUtmanBean) → new abx().a(aby)（:266-271）
   │    · abx.a(aby) → adl.a(aby.c(), 5000, (byte) aby.a())（abx.java:29-32）
   │    · adl.a(byte[])（129-166）：头 [FF, len, chunks, macroIndex]；块 16（有 0x2102 时）/70；
   │      有 0x2102 时每块 [EF, seq]+data（240-256）；len>250→-3（135-137）
   │    · 实际通道：0x2100（adl.v = g.z，g.java:33）
   └─ 再 abt.b(abw)（acv:281）→ abt.a(abw):111-113 → adl.a(abw,true,5000)（168-213）→ 0x2102
        · abw 指令流里 type23 写入 [136(=KMC_RIGHT_WIN)][key][macroIndex]（acd.java:209-213）
```

要点：

- **`macro_touch.d` 是 Android 应用自己的外部存储文件**（`zs.java:26-31` → `/storage/emulated/0/utman/`；`acv.java:246` 拼 `touchdata/<包名>/macro/macro_touch.d`），**不是设备的文件**；设备只收到 `0x2100` 的宏字节和 `0x2102` 里的类型 23 槽位号。
- **设备没有「宏回读」路径**：`adl`/`abx` 只往 `0x2100` 写；宏不在 0x2102/0x2103 映射回读里。HOS 必须自己保存宏库（或从用户给的 `.d` 导入），读回映射只能得到 type23 的 `macroIndex`，**不能知道 `macroId`**。
- `MacroUtmanBean` 的 `runMode` 与 `MacroKeyBean.cancelRepeat` 在宏动作编码里**不参与**（`aby.java` 不读；`acd.java:209-213` 只写 macroId → 槽位）。`MacroAttribute.runMode` 只被 UI 用（`KeyBean.java:123-152`；`DragViewConfigKeyRecordMacroUtman2` 用它决定显示模式）。因此 runMode 不是本轮下发必须项，最多 UI 元数据。
- `aby.java:38/60` 使用 `getOriginStartX/Y`（5760×3240 **设计坐标**），然后 `BaseBean.devicePointTransform`（`:52-57` = `[3240-y, x]`）；**宏编码不做屏幕尺寸换算**。`MacroCodec` 已照抄并自检（`MacroCodec.ets:28-41`）。
- `aby.c()` 的时间是 `ms/15` 单字节（`aby.java:41,52,58,69`，`aej.a(int)` 截低 8 位）；`MacroKeyBean` 默认 `duration=15`、`slideDuration=90`（`:18-19`）——**新建动作必须用这些默认值**，否则 `slideDuration=0` 会让 `aby.java:62` 除零。`MacroModel` 脚手架默认都是 0，UI 必须显式赋默认（见 `MacroModel.ets:39-50` 的注释）。
- 槽位异常规则：Android 的 `acd.a` 是 static HashMap（`acd.java:19`），`acv.java:260` 的 `put` 先于 `:261` 的 `<5` 判断 → 第 6 个有效 type23 会写 `5`（不存在的槽）；跨写包条目还会残留（`XiaoyaoCodec.ets:1010-1018` 已说明 HOS 的刻意差异）。HOS 实现宏库时**建议直接拦截 >5 的有效绑定**，不要写出指向未上传槽位的 5。
- 失败语义：`acv` 在 `:266-272` 里**忽略 `abx.a` 的返回值**，即使宏上传失败也继续写配置（`acv.a(paramsBean)` 固定 return 1）；HOS 可以做更安全的「宏上传失败就中止，不写配置」，但要在报告/测试里标明这是**有意偏离安卓**。

### 2.2 HOS 现状（可复用的部分与缺口）

**已有**（写作时）：

| 文件 / 符号 | 证据 | 说明 |
|---|---|---|
| `protocol/MacroModel.ets` | `:53-122` | `MacroAction`（type/x/y/endX/endY/delayMs/durationMs/startDurationMs/endDurationMs/slideDurationMs）、`MacroDef`（macroId/name/actions）、`MacroSet`；常量 `MACRO_SLOT_MAX=5`、`MACRO_BYTES_LIMIT=250`、`MACRO_BUFFER_CAP=300`、`MACRO_TIME_UNIT_MS=15` |
| `protocol/MacroCodec.ets` | `:152-451`；`encode` 182-234；`validate` 323-338；`orderForDevice` 303-312；`slotIndexOf` 284-292 | 逐字节对齐 `aby`；`MacroSelfTest.ets` 覆盖点击/滑动/时间/速度/截断/槽位（`docs/19:22` 记为 55/55） |
| `protocol/XiaoyaoCodec.ets` | type23 写出 `:930-936`（`KMC_RIGHT_WIN` + key + idx）；`macroSlot` `:998-1005`；`macroIndexMap` `:1007-1035` | type23 槽位：显式 `macroIndex>=0` 优先；否则遍历 keys 的 `macroValid` 序列（`macroValid` 为真的才会占） |
| `protocol/EditModel.ets` / `EditCodec.ets` | EditModel `:61-62, 76-79`；EditCodec `:553-560, 581-601, 698-705, 731-737` | `macroId`、`macroIndex`、`macroValid` 已建模并透传 `fromXy/keyToControl/toXy/controlToKey`；validate 会在「无 macroId 且无回读 index」时报阻塞错误，并对「有 macroId 但无宏库」给 notes |
| `protocol/XyPresetBridge.ets` | `:795-812` | 预置导入会读 `attribute.macroAttribute.macroId`；**但 `macroValid` 固定 false**（本仓无宏库），所以预置里的 type23 目前不占槽、不写 136 |
| `ble/HjBleCentral.ets` | `writeXiaoyaoMacro`（写作时约 `:1470-1513`） | 0x2100；头 `[FF,len,chunks,index]`；v3 时每块 `[EF,seq]` + 16 字节；无 0x2102 时 70 字节块；`>250→-3`；`writeStrict` 有 5s 超时（前轮 #10） |
| `pages/EditorPage.ets` | `blockMacroItem` `:1816-1832`；`onCfgItem` 调用 `:1769` | 目前：固件门禁 → 5 个上限 → 「已有 type23 可保留」→ 一律提示「本版不下发宏」；**绝不把 type 设为 23**（`#4` 安全处理） |
| `protocol/MacroSelfTest.ets` | 全文件 | 55 条宏编码自检（`docs/19:22`） |

**缺口（需要新增）**：

1. **宏库**：没有 `macro_touch.d` 读取、没有 `MacroSet` 持久化、没有默认宏数据；`MacroSet` 在协议层之外无引用。
2. **宏编辑 UI**：没有宏管理页、没有动作列表/坐标/延时编辑、没有预览；`MacroCodec.encode` UI 无调用（除自检）。
3. **绑定**：没有「选择宏 → type23.macroId/macroValid」入口。`macroValid` 只有默认 false；`macroIndex` 只有回读设值。`XyPresetBridge` 不会把已有的 `macroId` 变成有效。
4. **上传编排**：`writeXiaoyaoMacro` 零调用；`HjSession` 没有对应包装方法；保存流程只调 `writeDeviceConfig`。没有「先上传 N 个宏、再写配置」的顺序。
5. **排序/槽位对齐**：`MacroCodec.orderForDevice(set)` 按 `MacroSet.macros` 的顺序取 — **不是** Android 的「按键出现顺序」（`MacroModel.ets:114-117`、`MacroCodec.ets:299-301` 注释自己承认是假设）。真实上传必须按 `paramsBean.keys` 的 type23 顺序遍历（`acv.java:256-265`），否则 `[136][key][idx]` 会指向错误宏。
6. **`macroValid` 与显式 `macroIndex` 的冲突规则**：`XiaoyaoCodec.macroSlot` 显式 index 优先；如果新绑定宏时不清掉回读来的 `macroIndex`，会写回旧槽位。混合「回读 index-only 的 type23」与「新库绑定」也没有规则。
7. **错误/回滚**：宏上传的失败处理、重试、部分槽位被改写的提示、超 5 个有效绑定的拦截。
8. **地址/数据**：宏库没有；`macro_touch.d` 也没有。

### 2.3 最小设计（只设计，不写代码）

#### A. 数据：应用侧宏库（必须）

- 新增 `MacroStore`（放 `common/`，`EditStore` 风格）：持久化 JSON，结构直接复用 `MacroSet` 的字段：`macroId`, `name`, `actions[]`；坐标是 **5760×3240 设计坐标**，时间 ms。建议走 `Preferences`/应用沙箱文件，随 `EditStore.init` 初始化；**不放在 `re/` 或 rawfile**（宏是用户数据）。
- 宏 ID 规则：正整数、稳定；`type23.macroId` 引用它。**与预置 `.d` 中 `attribute.macroAttribute.macroId` 同一命名空间**（`XyPresetBridge` 已读入）。导入预置时：命中库中 macroId 且有动作 → 可把 `macroValid` 视为 true；否则保持「无宏」（当前行为），提醒用户重新绑定。
- 新动作默认：`durationMs=15`（click）、`slideDurationMs=90`（slide），其余 0（`MacroKeyBean.java:18-19`；`MacroModel.ets:45-50`）。禁止 `slideDurationMs=0`（编码 `aby.java:62` 会除零，`MacroCodec.validate` 已报错）。
- 上限预检：单宏编码后 ≤250 字节（`MacroCodec.MAX_BYTES` / `adl.java:135-137`）；总动作数、时间单位 ≤255；超 300 字节缓冲会静默截断（`aej`）。
- 可选导入：`DocumentViewPicker` 选 `macro_touch.d`（JSON 数组，`MacroUtmanBean` 结构：`id,name,runMode,actions[]`）。`macro_touch.d` 路径 `/utman/touchdata/<pkg>/macro/` 是 Android 外部存储（`zs.java:26-31`），HOS 不能假定存在；让用户主动选文件即可。**导入不是 MVP 必需**。

#### B. 宏编辑器（建议独立页/组件，不往 EditorPage 堆）

- 独立 `pages/MacroPage.ets`（或 `pages/MacroEditPage.ets`），从编辑器的按键宏面板/「更多」进入；页面列表：宏名、动作数、预计字节数、是否被当前映射引用。
- 详情：复用编辑器截图背景做参考底图（只读），**点画布新增 type101 点击**（并填默认时长），**拖拽起点→终点新增 type102 滑动**（默认 slideDuration=90）；动作列表显示顺序、坐标、各时间；可增删改、上移下移。
- 纯列表数字编辑版也够先验证功能：x/y/endX/endY/delay/duration/startDuration/endDuration/slideDuration。**没有「录屏/触摸录制」**，全部手动。
- 实时显示 `MacroCodec.encodedLength` 与 `validate` 错误；超过 250 字节禁止保存；显示 `MacroCodec.lastEncodeNote`（例如 slideDuration=0）。
- 不进入设备的元数据（name/runMode/selected）只留在宏库，不参与编码。
- 宏动作的坐标系与编辑器画布一致（5760×3240），`MacroCodec.encode` 会做 `[3240-y, x]`。

#### C. 绑定（Editor 配置面板）

- 在 type23 的配置面板（或左栏选中「按键宏」时）提供「选择宏」列表：显示宏名/动作数/长度/是否可编码，底部「管理宏…」。当前绑定显示 `macroId`（如果回读只有 index，则显示「未关联，槽位 N」）。
- 选择后：`c.macroId = def.macroId; c.macroValid = true; c.macroIndex = -1`（**必须清掉显式 index，否则 `macroSlot` 仍用旧 index**）。
- 解绑：不要留空壳 type23（编码器会不写 136，只留记录数）；建议改成普通点击或要求先选宏再切 type。删除被引用宏时：阻止或提示并自动解绑。
- 门禁：保持 `blockMacroItem` 的固件门禁（<8.2.846 且 Utman → 提示，`DragViewConfigContainer.java:185-191`、`acj.k()`=`acj.java:434-441`）和「已有 type23 ≥5 不加新」；第 3 条「本仓无宏库」应改为「库为空 → 提示去新建/导入宏」，库非空后允许选择宏并设 type=23。
- 回读映射：type23 只有 `macroIndex`。保持现有 `macroIndex` 原样写回；若用户重新绑定，则清 index 并按当前 keys 顺序重新编号（可能与其他 type23 的 index 冲突，见 E）。
- 绑定后的可保存条件用现有 `EditCodec.validate` 复查；type23 无 macroId 且无 index 才阻塞。

#### D. 上传顺序（保存时）——最关键的设计

1. **先验证**：`MacroCodec.validate`、`encodedLength<=250`；逐条 `encode` 并确认 `!lastEncodeTruncated`；所有 type23 绑定有效（action>0）。失败则**不写设备**，不弹成功。
2. **生成槽位计划（纯函数，需自检）**：按 `mapping.controls` 的**原顺序**遍历：
   - `type == 23` 且 `macroValid`（或库中存在同 macroId 且 actions>0）→ `slots.push(def)`；若 `slots.length <5` 才追加；`map[macroId]=slots.length`（与 `acv.java:259-263` 的 `put` 先于 `<5` 判断一致）；`slots.length>=5` 后若还有有效 type23 → **直接报错「最多 5 个宏」**，不写 index=5（有意比 Android 更严）。
   - 注意：**`XiaoyaoCodec.macroIndexMap` 的输入是 `keys` 顺序、只看 `macroValid`**；新的计划函数必须与它完全同序，否则 `[136][key][idx]` 与上传的槽位错位。建议抽一个共享的纯函数（`XiaoyaoCodec` 与计划共用）或在计划后用 `XiaoyaoCodec` 的现有映射反向核验。
3. **若有「回读 index-only、无 macroId」的 type23**：不要与其他库绑定混写。最小规则：
   - 只有 index 的（`macroIndex>=0` 且 `!macroValid`）→ 保持「不自动上传」；若要新增库绑定，要求用户先为这些键「重新绑定宏」或把其中非库绑定的 type 改掉。
   - 若混存 → 保存前阻止并说明「映射里有旧槽位引用，请先重新绑定全部宏键」，避免覆盖/碰撞。
4. **上传**（只有在计划非空时）：对每个 `slot i`：`bytes = MacroCodec.encode(slots[i].actions, screenMin)` → 新增 `HjSession.writeXiaoyaoMacro(bytes, i)`（包装 `HjBleCentral.writeXiaoyaoMacro`）；**顺序 `i=0..n-1`**；每写一块等现有的 50ms 间隔（`XyConst.WRITE_GAP_MS`）与 5s 写超时。**任一步失败 → 中止，不写配置**，状态栏显示错误码 +「宏上传失败，键盘配置未修改」（可能前几个槽位已变，要提示重试）。
   - Android 的顺序：宏上传在配置写入之前（`acv` 的 `.b(...)` 流水线），所以 HOS 的 `doWrite` 要在现有 `writeDeviceConfig` 之前做。
   - **需要用户确认**：上传会覆盖键盘内已有宏槽（且设备无宏回读、无法备份）；保存确认文案要写明「将上传 N 个宏（覆盖槽 0..N-1）」。
5. 宏上传成功后，走现有 `writeDeviceConfig(blob, support)`（type23 的 index 由第 2 步与 `XiaoyaoCodec.macroIndexMap` 计算）。再回读校验映射（现有逻辑）。
6. 可选成功后将 `[{slot, macroId}]` 计划存到 MacroStore/Settings（能以后把回读的 index 映射回宏名；否则读回只能显示「槽位 N」）。
7. **不要把 `MacroCodec.orderForDevice(MacroSet)` 当上传顺序**：它只按 `set.macros` 的顺序（`MacroCodec.ets:299-301` 已标注假设），用的应该是「按键出现顺序」；建议新增 `planFromControls(controls, macroSet)` 或在 EditorPage 里按上述规则计算。

#### E. 必须自检的边界（Node 纯逻辑可测；不需要设备）

- 两段式：`aby` 编码逐字节与 Android 手算（`MacroSelfTest` 已有）；同宏多键引用 → 后者覆盖 index、重复占槽；空动作不占槽；`macroValid=false` 的 type23 不写 136（仍 +1 记录数）。
- 槽位计划：按键顺序 vs `MacroSet` 顺序不同；>5 个有效绑定→报错；显式 `macroIndex>=0` 时 `macroIndex` 优先；绑定后 `macroIndex` 被清 `-1`；读回 index-only + 新绑定混合→阻止。
- `MacroCodec.validate`/截断：250 字节边界、slideDuration=0、时间≥3840ms 回绕、坐标越界。
- `abx` 块头/长度：单块、多块、250 字节上限、空宏（当前 `writeXiaoyaoMacro` 的 `chunks=floor((len-1)/16)+1` 对 len=0 会得 0；`acv` 只上传有动作的宏，空宏必须在 UI 拦截——建议加断言）。
- UI 默认值（15/90）；宏删除被引用校验；读回后绑定丢失的展示。

#### F. 工作量与风险

- **粗估**：宏库+模型序列化 0.5–1 天；宏编辑页（列表+背景画布+点/拖产生动作）1.5–2.5 天；绑定 UI 0.5–1 天；上传编排+槽位计划 1–1.5 天；自检+真机 1–2 天。**合计约 4–6 人日**（与真机验证强相关；无 UI 编辑器的导入+绑定+上传版约 2–3 人日）。
- **高风险点**：槽位/序号错配 → 按键触发错误宏或指向不存在槽；上传失败导致宏槽部分变化；`macroValid` 与 `macroIndex` 不一致；`macroId` 与预置/文件导入的命名空间冲突；设备是否真的接受 0x2100 写入（**从未真机验证**，已有代码无调用方）。
- **缓解**：先用 Node 自检把槽位计划/字节对齐钉死；先做只读/回放型 UI，再开上传；上传前后给出明确提示与错误码；可先只支持「新建宏（手动点）→ 绑定 → 上传」的单一路径，不做导入/云/宏录制。**若设备实测 0x2100 不可用（例如返回码/无效果），则本项退回到现有「type23 只读回显」状态，不再扩大。**

### 2.4 `macro/macro_touch.d` 要不要？

- **作为设备协议：不要。** 设备侧没有这个文件；只收 0x2100 宏字节 + 0x2102 的 type23 index。
- **作为应用侧宏库的兼容格式：可选。** Android 的实际文件在 `/utman/touchdata/<包名>/macro/macro_touch.d`（`zs.java:26-31` + `acv.java:246`），是 JSON 数组（`MacroUtmanBean` 的 `id/name/actions/...`，`MacroManagerUtman.java:349-401` 的保存逻辑）。HOS 可以用 `DocumentViewPicker`（无需权限）让用户选择这个文件导入；**不要求**复刻 Android 的目录/路径，也不要把 HOS 的内部宏库做成 Android 路径。
- 最小 MVP 可以**完全不读 `macro_touch.d`**：用 HOS 自己的宏库（`MacroStore`）即可。若要做用户迁移，再加导入/导出适配器（0.5–1 天）。

---

## 3. 其它「可做但未接」的纯协议项（排查记录）

### 3.1 `0x2001` setAutoMode（写 1 字节 0）——缺失，语义未核实

- Android：`com/handjoy/utman/mvp/presenter/f.java:228-233`（`L()` 中调用 `K()`）→ `:98-118`（`K()` → `d(...)` → `new abt(context).d()`）→ `abt.java:88-92` → `adl.d(0)` → `adl.java:110-112` (`d(int i)` → `a(this.l, new byte[]{(byte)i}, 2)`，`this.l = g.p = 0x2001`，`g.java:23`)。
- HOS：`grep '2001' entry/src/main/ets` 只在注释里（说明回读不写 0x2001），**没有任何 0x2001 写入实现**。
- 语义：代码只写死 `0`，方法名叫 `d(int)`/“setAutoMode”只在日志（`f.java:109` 的 “setAutoMode Over”）。它到底影响设备什么模式，文档/源码都看不出，**未核实**。风险：写 0 一般无害（原版每次回前台都做），但在 HOS 上没测过；如果实现，只按 `adl.d(0)` 写，不能写 1/2（旧错已踩过，见 `docs/11:320`）。
- 建议：**P3**，真机 A/B（写入前后观察设备行为、是否影响映射/按键）；若没有可见差异且原版行为一致可补；不要因为「原版有」就盲写。工作量 ≤0.5 天 + 设备。
- 顺带：`adl` 的 `g(int i)`（字段 z）在写入相关路径里没被使用（`adl.java:291-293` 附近）；无证据需要移植。

### 3.2 机型 / 键型专属配置项（22 辅助射击、25 MOBA 模式）

- Android 列表是动态的：`acj.b(int)`（`z1/acj.java:142-160`）在 Utman（`k()` 真）下依次加入 19/16/21，条件 `!a.b() && i.f(i)` 加 22（辅助射击），23/24，`a.a()` 真时加 25（MOBA）否则加 20（吃鸡视角），最后按 `i.f(i)` 决定是否加 27。门控含义：
  - `a.java:146-154`：`a()` = `deviceType==4`；`b()` = `deviceType==4||8`。
  - `i.java:495-500`：`f(i)` = 键码 25–29 或 34–38（鼠标键族）。
  - 结果：K3（type 6）键盘键上只有 19/16/21/23/24/20/27 这 7 项（`docs/14` 1.3 表）；**type4 会用 25 替代 20**，`type8` 维持 20；**鼠标键型的控件**在非 4/8 机型上还可能多出 22。K3 的鼠标键是否也显示 22，取决于该控件是否走 `DragViewConfigKeyNormalUtman`；未在真机确认（`EditorConfigTable.ets:20-26,76-90` 只注释了 K3 键盘键）。
- HOS：`EditorConfigTable.ets` 的 `CFG_ITEMS_KEY` 固定 7 项，`CFG_ITEM_TYPES` 只映射到 1/17/10/7/8/13/23；**没有 22、25 的入口**。但 `XiaoyaoCodec` 已有 type3（MOBA_NORMAL，`XiaoyaoCodec.ets:101` 及 acd 分支）和 type20（FIREKEY_SUPPORT，`:107`）的编码能力。
- 评估：属于**「非 K3 + 鼠标键型的完整对齐」**，不是 K3 键盘映射的核心缺口。需要按 `acj.b` 的条件动态建菜单 + 新增 `*Utman` 配置面板（22 的 switchKey/support 等字段 HOS 已有 `support1..4`、`switchKey` 模型；25 的 `mobaController` 有）。**无 Tmax/Xmax/2in1 设备，无法验证**。**P3**：等有设备/有需求再做，先把条件函数写清楚并加自检可能更稳。

### 3.3 核对后「不是缺口」的项（避免重复排查）

| 项 | 依据 | HOS 状态 |
|---|---|---|
| `abw.d()` 整包/包头/记录数/段 | `abw.java:48-103`；`acc.java:16-26` | `XiaoyaoCodec.encode`（含 header/`support` 尾包）已对齐，225B 回读夹具往返已做（`docs/19` 前几轮） |
| `acd.java` 的 type1/3/7/8/10/13/17/20/23 分支 | `acd.java:63-234` | `XiaoyaoCodec.keysPart` 已逐分支实现（`930-936` type23 等）；type3/20 见上（UI 入口缺） |
| `abw.e()` support 4 字节（取第一个 type20） | `abw.java:105-114` | `XiaoyaoCodec.deriveSupport` 已有（#8 修复） |
| `adl.a(abw)` 分块/超时/错误码 | `adl.java:168-213`、`adl.java:240-256` | `writeXiaoyaoConfig` 已实现（16/70 块、EF 头、`writeStrict` 5s、重试 -2/-97 在 `HjSession.writeDeviceConfig`） |
| A/M 回读 | `adl.e(1/2)` `:114-119`；`abt.a(int)` | `readXiaoyaoMap(slot)` 已按直接读（`HjBleCentral` ~`:1514`）；M 读的 `2900099` 是历史真机问题，需复测 |
| 全局配置 / type20 switch / 连发开关 | `acd` 已覆盖 | `EditCodec`/`XiaoyaoCodec` 已实现；`#8/#12` 已修 |
| 压枪 0x2011 | `DeviceInfoActivity.java:577-584`；`d.java:293-311` | 门禁 + 写已实现（第三轮 #11） |
| 游戏名/包名 | `abt.java:101-103,180-187` | 无 Android 的本地游戏库；HOS 改为手动游戏名（`docs/14` #2 已核实，不是协议缺口） |
| 预置/本地保存/导入、恢复默认、查看包名比例、保存指南 | `KeysMapToolBar.java:179-200` 等 | `docs/14` 1.3 已实现 |
| 固件升级（OAD） | 原版无回读校验/断点续传 | 高危只读，不做（`AGENTS.md` §2.3） |
| 悬浮窗/触摸注入/USB 激活/UsageStats/云 | `docs/04` §3–§4、`docs/14` §2 | 平台不可行，不做；不要因「#80 说要尽量对齐」再打开这些 |

### 3.4 其它小观察（不改代码，仅提示）

- `XiaoyaoCodec.macroIndexMap`（`~:1022-1035`）在 `<5` 判断前 `map.set`，与 `acv.java:260-262` 一致；对第 6 个有效绑定会写 index 5。实现宏库后，建议在 **UI/validate 层**拒绝第 6 个有效绑定（否则与 Android 一样指向空槽）；这属于有意加强，不是修复已有 bug。
- `XiaoyaoCodec.ets:1007-1020` 的注释已说明 HOS 没有 Android 的 `acd.a` 静态 map 跨包残留；这属于已记录的有意差异。
- `MacroCodec.orderForDevice` 是按 `MacroSet.macros` 顺序（注释已写「移植假设」）；在宏库 UI 落地时必须改用按键顺序，**不要直接拿它生成上传计划**。
- `MacroCodec.encode` 用 `screenMin` 只为接口习惯，不参与计算（`MacroCodec.ets:174-186`）；与 Android `aby` 一致，别「顺手修正」成乘以屏幕比例。
- 宏编辑动作坐标若来自「编辑器画布」，要确认画布 x/y 就是 5760×3240 设计坐标（`EditModel.ets:9-12`）；不要把 px/vp 直接当设计坐标写进宏。

---

## 4. 建议优先级（结论）

| 优先级 | 事项 | 触发条件 | 验收 |
|---|---|---|---|
| **P0** | **M 空间真机验证 + 收口** | 现在（有 K3） | A 回读未变、M 回读为新内容；通过后改 `AGENTS.md`/旧注释/旧文档；失败则撤 M 入口并留证 |
| **P1** | **宏：宏库 + 绑定 + 上传 + 最小手动编辑器** | M 验证后 / 有设备可测 0x2100 时 | Node：槽位/字节自检全绿；真机：绑定宏后按键触发正确宏（或设备返回可验证）；不破坏现有 type23 回读保存 |
| **P2** | `macro_touch.d` 导入/导出；宏画布与模板 | P1 稳定后 | 用户能用文件导入；格式/错误处理自检 |
| **P3** | `0x2001` autoMode；`22/25` 条件项 | 有设备 + 明确需求 | 0x2001 先 A/B 语义；22/25 需非 K3/特殊键型设备验证 |
| — | 触控录制、悬浮窗、触摸注入、OAD 写入、云宏 | — | 不做（见 `docs/04` §3/§4、`docs/14` §2） |

**当前可不可能做？** 宏这一项**可以做**，且不需要系统权限；M 写入已经改到工作树。**当前是否建议直接做？** 建议把「宏最小闭环」作为 M 验证后的下一个纯协议增强；在那之前，至少在文档/Issue 里把旧的「宏=不可做」与「M=不可写」两条错误结论纠正掉。

---

## 5. 未核实 / 需真机确认清单

- [ ] M 写入：设备固件是否真接受 `header[3]=2`；写后 A 未被覆写、M 生效；回读的偏移 3 值行为；`0x2103` 读 M 的历史 `2900099` 是否已解决（前轮已改直接读，需复测）。
- [ ] 0x2100 宏写入：从未有真机调用；`writeXiaoyaoMacro` 的块头/时序是否被设备接受；设备是否真执行宏（需游戏/输入测试观察）。
- [ ] 宏上传后 type23 的 `[136][key][index]` 是否触发正确宏；第 5/第 6 槽的边界行为。
- [ ] `macroValid` 标记默认 false 的预置 type23：在「无宏库」时保存会不写 136（有意，曾 #4 修复）；宏库接入后需重新评估该默认对旧预置的影响。
- [ ] 非 K3 的 22/25 菜单条件；K3 鼠标键是否显示 22。
- [ ] `0x2001` 写 0 的语义/副作用。
- [ ] `MacroSelfTest 55/55` 是 Node 自检；当前树还可能因并行改动 shift 行号；`docs/19` 的结果是第三轮快照。

## 6. 主要参考（仓库内）

- Android：`re/android/jadx/sources/z1/{acv,abw,acc,abx,aby,adl,acd,acj,aej}.java`、`com/handjoy/utman/drag/DragViewContainer.java`、`.../views/container/KeysMapToolBar.java`、`.../views/config/DragViewConfigKeyRecordMacroUtman2.java`、`.../widget/macro/MacroManagerUtman.java`、`.../touchservice/entity/{MacroUtmanBean,MacroKeyBean,KeyBean}.java`、`.../hjdevice/{g,a,i}.java`、`.../mvp/presenter/f.java`、`z1/abt.java`、`z1/zs.java`。
- HOS：`entry/src/main/ets/protocol/{MacroModel,MacroCodec,MacroSelfTest,XiaoyaoCodec,XiaoyaoModel,EditModel,EditCodec,XyPresetBridge}.ets`、`ble/{HjBleCentral,HjSession}.ets`、`pages/EditorPage.ets`、`view/{EditorToolbar,EditorConfigPanel,EditorOverlays}.ets`、`editor/EditorConfigTable.ets`、`common/XyUuids.ets`、`AGENTS.md` §2.3。
- 既有文档：`docs/14` §1.3/§4、`docs/15`、`docs/11` §16-17、`docs/12` §7.3、`docs/19`（自检结果）。
