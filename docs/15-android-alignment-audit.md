# 15 · 与安卓原版对齐审核（2026-12-15）

> **修复状态（2026-12-15 修复轮）**：本报告所列 `#1`–`#12` 已逐项修复并补回归自检（另有 `#14`–`#17` 的生命周期/交互/重构项一并处理）；逐项改动、验证记录与仍未真机复测项见 [docs/17-fix-round-report.md](17-fix-round-report.md)。本报告保留原始审核结论作为历史证据，不随修复回改。
>
> 触发：用户明确要求「核心功能代码逻辑一定要对齐安卓，不要自己实现，否则一堆错误。毕竟安卓是真机原版测试可行的」。
> 基准：`re/android/jadx/sources/**` 反编译 Java 源码（本地，未入库）+ `re/android/apktool`（资源与 smali）。
> **文档、自检断言一律不作为证据**——本轮发现的多个缺陷正是因为「自检写的是自己实现的结果」而一直显示绿色。
>
> **范围说明**：本文只管「代码逻辑是否等于安卓」。功能层面的迁移完整性（哪些功能做了 / 哪些平台不可行 / 哪些是原版死代码）
> 见 `docs/14-android-parity-audit.md`。

---

## 0. 结论先行

| 维度 | 结论 |
|---|---|
| 逍遥模式**编码器本体** | ✅ **与安卓逐字节一致**。用 Java 语义重写参考实现，两侧喂 1028 组配置（19 条真实预设 + 全分支合成），**0 处字节差异**；38 字节包头、32 字节 description、全部 opcode 分支、u16 小端、坐标变换、`freqToPeriod`、`k.java` 键表、`abz` 计数位置全部对上 |
| 问题在哪 | ❌ 不在「怎么拼字节」，而在四层：**输入从哪来**（设备画像）、**链路有没有接上**（宏）、**解码后怎么存**（编辑器丢字段）、**通道选得对不对**（V1 特征值） |
| 缺陷数量 | **12 项**：高 5 / 中 7（其中含 20+ 个子项）；已全部建 GitHub Issue |
| 自检可信度 | 240+ 条断言全绿，但**至少 4 处是「照实现回填」**，无法发现上述缺陷 |
| 真机范围 | 本机无安卓/鸿蒙真机；仓库内真机验证只覆盖「连接 / 读设备信息 / 回读 A 空间 225 字节」 |

**一句话：编码对，接线和对齐不对。**

---

## 1. 审核方法

1. **唯一基准**：只认反编译 Java 源码。`docs/*.md`、代码注释、`*SelfTest.ets` 的期望值全部视为「待验证的二手陈述」。
2. **五个只读审核线程并行**（各认领一个模块，独立取证、不继承作者结论）：

| 线程 | 范围 | 主要 Java 基准 |
|---|---|---|
| 编码器 | 逍遥模式序列化 | `acc/abw/aca/acd/ace/acf/abz/aej`、`BaseBean`、`k.java`、`i.java` |
| 传输与连接 | GATT、分块、回读、压枪、初始化时序 | `adl/ade/adi/adh/abt/acv/agd..agh`、`hjdevice/d.java`、`g.java` |
| 协议帧与键码 | 0x67 帧、23 个解析器、下行构造、CJCZ | `packet/v1/*`、`z1/af*.java`、`i.java`、`k.java` |
| 预置与模型 | `.d` 解析、JSON 字段、编辑器模型往返 | `ParamsFileBean`、`aky`、`touchservice/entity/*`、`acj`、各 `*Utman` |
| 宏与编辑器语义 | 宏字节、面板 type 映射、upmouse/r/endX | `aby/abx/acd/acv`、`acj`、`DragViewConfig*` |

3. **主代理二次复核**：凡要写进 Issue 的高危项，自己再开 Java 与 ArkTS 两侧对照一遍（本轮复核了 #1/#2/#3/#7/#11 前三项）。
4. **编码器额外做差分**：独立参考实现（Python 按 Java 逐行转写）+ Node 直接执行仓库里的 `.ets`，同输入比字节。

---

## 2. 缺陷清单（对应 GitHub Issue）

| Issue | 严重度 | 摘要 | 关键证据（鸿蒙 → 安卓） |
|---|---|---|---|
| [#1](../../issues/1) | **高** | V1 下行写 0xFF04，安卓写 **0xFF02**；0xFF04 通知从未订阅 | `HjConst.ets:15` + `HjBleCentral.ets:1147-1155` → `ade.java:36-38,147-149` |
| [#2](../../issues/2) | **高** | CMD 154 键盘段用键盘解析器，安卓用 **32 位位图**（`afl`） | `HjProtocol.ets:300-303` → `afg.java:22-28` |
| [#3](../../issues/3) | **高** | 读回→编辑器→写回丢失 5 个回显字段（`forceNoRepeat` 等），字节不一致 | `EditModel.ets`（`EditControl` 15 字段）→ `XiaoyaoModel.ets:88-111` 要求保留 |
| [#4](../../issues/4) | **高** | 宏链路零接通（`writeXiaoyaoMacro` 无调用方）；选「按键宏」把整份映射堵死 | `HjBleCentral.ets:939` 无调用 → `acv.java:259-272` |
| [#5](../../issues/5) | **高** | 写包用硬编码画像（type6 / 8.5.884 / 策略 0），安卓按真机取 | `EditCodec.ets:205-207` → `abw.java:73,87,95`、`acd.java:106,114` |
| [#6](../../issues/6) | 中 | 输入解析 5 处：130 右摇杆丢失+无死区、214 与合帧鼠标解析混用、218 序列号、251 触摸基准、220 子帧4 | `HjProtocol.ets:686-701` 等 → `afk.java` + `d.java`、`afq` vs `afj`、`afo`、`aff/afc`、`afb` |
| [#7](../../issues/7) | 中 | CJCZ 缺 10000–10099 → page 6 回退（摇杆/滚轮等合成键） | `HjKeyEvent.ets` 的 `HjCjzcCode` → `i.java:502-530,625-643` |
| [#8](../../issues/8) | 中 | `support` 4 字节未按 `abw.e()` 从 type20 推导；`macroValid` 默认 true；`walkOn` 缺省反了 | `XiaoyaoCodec.ets` / `XiaoyaoModel.ets:95,126` → `abw.java:105-114`、`acv.java:259-265`、`DirectionBean.java:150-154` |
| [#9](../../issues/9) | 中 | 多行 `.d` 只取首行（18:9 用错布局）；不支持 `custom.d`；两个解析器缺省值不一致 | `XyPresetBridge.ets:301` → `aky.java:106-153`、`ParamsFileBean.java:61-74` |
| [#10](../../issues/10) | 中 | 无 5s 应答超时、无重试、错误码全塌成 -2、GATT 无串行队列 | `HjBleCentral` 写入循环 → `adl.java:188-200`、`acv.java:143-160`、`d.java:734-760` |
| [#11](../../issues/11) | 中 | 回读前写 0x2001（无依据）、通知订阅集合偏离、压枪缺 `instanceof adh`、0x2006 解析、connType 硬编码 | `HjBleCentral.readXiaoyaoMap/writeXiaoyaoRecoil/readXiaoyaoSpace` → `abt.java:151-155`、`adi.java:60-64`、`DeviceInfoActivity.java:577-584`、`agh.java`、`ade.java:111` |
| [#12](../../issues/12) | 中 | 连击 freq 默认 0（周期 222 vs 112）、一键两击松开点偏 +400；4 处自检回填 + 6 项死代码 | `EditorPage.ets:1836,2257` → `DragViewConfigKeyRepeatUtman.java:27,135-137`、`DragViewConfigKeyDoubleClickUtman.java:189-191` |
| [#13](../../issues/13) | — | 总览（方法、优先级、复核状态、自测陷阱） | — |

---

## 3. 建议修复顺序与理由

| 顺序 | 项 | 理由 |
|---|---|---|
| 1 | **#3、#4** | 直接影响「用户手里的键盘」：读回再写会改坏已存的映射；选一次「按键宏」就再也存不了 |
| 2 | **#1、#2** | V1 型号整条链路不可用（K3 是 V2 不受 #1 影响，但 #2 在 V1 回退路径上仍会错） |
| 3 | **#5** | 需先让连接层透出固件 git 号 / 策略码；旧固件与 tmax/USB 机型才会受影响 |
| 4 | #6、#7 | 影响具体机型/控件，按用户实际使用排 |
| 5 | #9–#12 | 真机写入验证前一并处理；其中 #10 的超时若不修，设备不回写回调时 UI 会永久卡死 |

---

## 4. 「自检全绿 ≠ 与安卓一致」

本轮发现的 4 处「照实现回填」：

| 自检 | 问题 |
|---|---|
| `HjSelfTest` CMD 154（`：264-272`） | 期望 `Shift+A` 正是错误实现（#2）的输出，把 bug 固化成「通过」 |
| `HjSelfTest` CMD 129 deviceType=4（`：244-262`） | 期望 `500:1`，但实现按 `afl.java:41-43` 会 `& 0xFFFF00` 抹掉 bit0..7 → Tmax 上必红 |
| `EditSelfTest` typeName（`：296-298`） | 期望值直接取 `EditCodec.typeName()` 的输出 |
| `XyPresetBridgeTest` 往返 | 只验「键数守恒」，验不出 #3 的字节漂移 |

**建议新增两条硬约束（可作为 CI 门禁）：**
1. `encode(decode(真实回读包))` 必须逐字节相等（用 `docs/shots/realdevice/slot-A-readback-225B.txt` 做夹具）；
2. `encode` 结果必须与独立参考实现逐字节相等（本轮已用 1028 组配置验证过一次，把它固化下来）。

---

## 5. 审核局限（必须如实标注）

1. **无真机**：本机只能跑鸿蒙模拟器；真机只验证过连接 / 设备信息 / 回读 A 空间。所有「设备端会怎样」的判断都是**源码推导**，不是实测。
2. **未审范围**：固件升级（`ado/adu/FirmwareUpdateDialog`，本仓只读）、触摸注入（平台不可行，见 `docs/04`）、登录/大厅/虚拟引擎（`docs/14 §2` 已确认不移植）。
3. **明确未确认项**：
   - 真机上 0xFF04 是否也接受写入（#1）；
   - 设备端对「旧固件不认识的子记录」如何处理（#5）；
   - `FORMAT_SINT16 = 34` 来自 Android SDK 常量表，本机无其源码（#11）；
   - 非 `adh` 机型写 0x2011 的后果（#11）；
   - 鸿蒙 GATT 长属性读是否自动续读（真机实测 225 字节可读成功，说明 K3 上没问题，但未证实通用）。
4. **`re/` 未入库**：复现需自备 APK 并按 `tools/README.md` 重新反编译。

---

## 6. 本轮没有改代码

按「先审后修」的原则，本轮**只出问题清单，不动实现**，避免审计与修复混在一起难以回溯。修复时建议一个小项一个 commit，并在提交说明里引用对应 Issue 编号。
