# 24 · 第六轮 iOS 对照审查（iOS 4.4.35 ↔ 鸿蒙 round6）

- 日期：2026-12-16（Asia/Singapore）
- 审查人：独立只读审查（r6-ios）；**未改任何产品代码、未 commit/push**。
- iOS 基线：`apps/ios/zhiwan_4.4.35.ipa`（Bundle `com.handjoy.ultramanas40`，显示名「直玩」，`CFBundleShortVersionString=4.4.35`、`CFBundleVersion=139`，主二进制 `ultraman1`，ObjC，fat：armv7 + arm64）。
- 鸿蒙基线：worktree `.agents/worktrees/dsh-e004aa56-2220`（分支 `dsh-round6`，HEAD `95fec17`；含 #82–#86 及 #80 的改动）。
- iOS 一手产物：`re/ios/payload/Payload/ultraman1.app/`、`re/ios/dump/{strings.txt,otool-ov.txt,objc-classes.txt,nib-classes.txt,Info.plist.txt,lproj/}`；可由 `bash tools/dump-ios.sh` 重建（`tools/dump-ios.sh` 未 commit，本次未改）。
- 约定：本文件的 `re/ios/dump/otool-ov.txt:<n>` 行号一律指**第一段 armv7**（1–163422 行；163423 起是 arm64 的重复段，数字会不同，引用时以 armv7 段为准）。`lproj/*.strings` 的 zh-Hans 是文本文件；`en.lproj/Localizable.strings`、`th.lproj/Localizable.strings` 是**二进制 plist**，无稳定行号，引用时给 key 原文。
- 证据分级（下文逐条标注）：
  - **强**：多方法链/类语义 + 本地化文案/UUID 名 + Android 对照能互相印证；
  - **中**：方法名/UUID 属性名 + 文案能对上，但无调用链/未反汇编；
  - **弱**：仅单个字符串或单个方法名，未证 K3 支持。


> **第七轮补记（2026-12-17，[docs/26](26-ios-only-protocol-review.md)）**：r7-ios 用 armv7 定点反汇编（Capstone）复核了 §X1/X3 与 §F1：
> - §X3 的 iOS 独有方法都在 `ZWMfiController`，经 `sendPackData:` → `EADSessionController writeData:`（**iOS 的 USB/MFi 通道，不是 BLE**）；`read*` 也要先发一条写请求。**没有证据表明 K3 的 BLE 支持**。音频/亮度/显示模式/设备日志在 `ZWBTDeviceAdvancedSettingsViewController.viewDidLoad` 只有 `isK5` 分支才显示（**K5 专属**）；「随机点击范围」非 K5 也显示（唯一待证候选，仍不建议现在做）。
> - §X1：`switchReportMode` 与 `queryDeviceStatus`/`queryUpdaterStatus` 在 Android **USB** 侧有同命令号等价包（`z1.akd` (1,2)、`z1.ajy` (2,80)、`z1.ake` (3,85)）；`switchHidMode/switchReportMode` 的 xref 只在 `ZW2541Controller`（芯片通道切换），**不是 K3 的 HID/CONFIG 模式**。
> - §F1：`writeGunConfigIndex:` 也在 `ZWMfiController`（USB）；BLE 侧 `changeHidConfigIndex:device:withCharacteristic:` 的 xref 只见于 `ZW2541Controller` → **「iOS 会写 0x2010 当前压枪档」的 BLE 调用链仍不充分**，F1 由 P1 降为「待证」；下轮「设为当前档」前必须先补 BLE 证据。
> - 结论不变：**A 类（现在可安全实现）= 空；B 类（待证，最多 1 项）= 随机点击范围；C 类 = 不做；D 类（不是 iOS 独有，只改文档）= switchReportMode / queryDeviceStatus / queryUpdaterStatus / switchHidMode**。逐项证据与命令号见 docs/26。

---

## 0. 结论先行

1. **iOS 4.4.35 的协议底座与 Android 同源**：同样的 6 个逍遥模式 UUID（`2001/2102/2103/2010/2011/2100`）+ V2 `FFF2/FFF3/FFF5/FFF6/FFF7/FFF9` + TI/559 OAD 服务；宏（`0x2100`）、写映射/回读（`0x2102/0x2103`）、压枪参数（`0x2011`）、尾部支持包都已在鸿蒙实现。**没有发现「iOS 有、鸿蒙完全没有」的映射/宏主链路**。
2. **真正值得补的协议差只有一处：iOS 会写「当前压枪档」`0x2010`**（`TSCONFIG_GUN_CONFIG_INDEX_UUID`、`queryGunConfigIndex`、`writeGunConfigIndex:`）。鸿蒙目前 `0x2010` **只读不写**（`DevicePage` 只能点开编辑，不能把某档设为键盘当前档）。这是 iOS 侧明确的高价值候选，建议**下轮真机 A/B 后加「设为当前档」**（P1）。
3. **另一个待核实线索：iOS 的 `TSCONFIG_CURRENT_INDEX_UUID` 与 `0x2001` 成组出现，语义像「当前索引」而不是 Android 的 setAutoMode 只写 0**。鸿蒙从不写 `0x2001`；在未用 Ghidra/真机证实前**不要改**（P2，仅登记）。
4. **交互/文案方面最有价值的是 iOS 的「连接引导」体系、比例不匹配提醒、`我的配置` 的显式"添加"路径、`防失灵` 的更清楚文案。** 前两项鸿蒙没有；后两项是低成本文案/流程对齐。iOS 同样没有悬浮窗，因此它的「编辑器内编辑 → 写入外设 → 游戏内热键」与我们路线一致，可直接借文案。
5. **iOS 独占的协议能力（work interval、音频 EQ/音量、随机点击、辅助触控、鼠标回中延迟、flash log、设备状态查询等）不建议本轮跟**：Android 一手源码没有，K3 是否支持未证，且不少是 iOS 指针/旧协议相关。**OAD 写入仍不做**（高危，见 AGENTS §2.3）；`0xFFF5/FFF6` 等不是缺口（鸿蒙已用）。
6. **re/ 整理总体到位，但新脚本产物有两处失真 + 一处 dry-run 缺陷**（`objc-classes.txt` 里 0 个 App 类、`nib-classes.txt` 43 行里 13 行是垃圾、干净 clone 下 `--dry-run` 会 exit 1）。这些是 L0/L1，可以本轮随手修。
7. **「iOS 需要反编译吗」的准确回答**：不需要全量反编译。IPA 里是编译后的 Mach-O，**没有 jadx 那种一键还原源码的等价工具**；`strings`/`nm`/`otool -ov`/nib/本地化已足够做交互/文案/方法级对照。要确认「某个方法写哪个 UUID、什么字节布局」时才需用 Ghidra（或 Hopper/IDA）对**单个方法**看伪代码/汇编；本次审查**未用 Ghidra**，所以涉及字节语义的条目都只标「中/弱」。

### 0.1 发现总表（按优先级）

| # | 优先级 | 置信度 | 一句话发现 | iOS 证据 | 鸿蒙落点 |
|---|---|---|---|---|---|
| F1 | **P1** | 中 | iOS 会写 `0x2010` 切换「当前压枪档」；鸿蒙只读不写 | `strings.txt:58562-58566`、`otool-ov.txt:132516/132519/132522/132453` | `ble/HjBleCentral.ets:1365-1371`、`pages/DevicePage.ets:490-546` |
| F2 | P2 | 弱-中 | iOS `TSCONFIG_CURRENT_INDEX_UUID`（疑似 `0x2001`）像「当前索引」，鸿蒙从不写 `0x2001` | `strings.txt:58556-58557`、`otool-ov.txt:132189/132192` | `common/XyUuids.ets:19`、`ble/HjBleCentral.ets:1517-1520`（注释） |
| F3 | P2 | 强 | iOS 有「推荐配置/我的配置」及显式「添加到我的配置」；鸿蒙无添加动作、两组词混用 | `zh-Hans/Main.strings:21,24,12`、`Localizable.strings` key | `pages/PresetPage.ets:277,471,574,585`、`pages/Index.ets:500` |
| F4 | P2 | 强 | iOS 下载/接收配置时若分辨率不匹配会弹提醒；鸿蒙只显示宽高比、不提醒 | `Localizable.strings` key「该配置与当前手机分辨率不匹配…」 | `pages/PresetPage.ets:535,829-850,707-713` |
| F5 | P2 | 中 | iOS 有分型号的「连接引导/设置教程」+ 首次选型号；鸿蒙只外链 BBS，离线无步骤 | `Localizable.strings` keys、`ZWActivationGuideViewController` | `pages/HelpPage.ets:45-136`、`pages/SettingsPage.ets:272-310` |
| F6 | P2 | 强 | iOS 有干净的「防失灵设置建议」与「修改后记得应用到外设」提示；鸿蒙文案有重复「跳跃」、保存到本地后无提醒 | `Localizable.strings` keys | `view/EditorConfigPanel.ets:455-462`、`pages/EditorPage.ets:1558` |
| F7 | P2 | 强 | `tools/dump-ios.sh` 产物失真（`objc-classes.txt` 0 个 App 类；`nib-classes.txt` 10 个目录型 nib 丢名）且干净 clone 下 `--dry-run` 失败 | `tools/dump-ios.sh:37,46,51`；dump 文件实测 | 同左 |
| F8 | P2 | 中 | iOS 的「官方宏模板（推荐：王者荣耀一键换复活甲）」「二维码/口令分享」「en/th 多语言」是可做可不做项；不建议本轮做 | `MacroItemCell.strings`、`Localizable` keys、`lproj/en,th` | 无对应 |

> 编号约定：F1–F8 = 上表 8 条「差异/机会」；X1–X5 = 已查证但**不是缺口/不建议直接跟**的项（见 §1 X1/X2/X3、§2 X4/X5）。
> 补充（P3，不做/仅记录）：iOS 独有协议面（work interval、音频、随机点击、辅助触控、鼠标回中延迟、flash log、queryDeviceStatus、switchReportMode 等）见 §1 X3；iOS 的 5 档防失灵/延迟（`HJKeyNormalView.strings`）见 §2 X4。

---

## 1. 协议 / 命令层级

### F1（P1，置信度 中）iOS 会写 `0x2010` 当前压枪档；鸿蒙只读

> **第七轮补记**：见文首「第七轮补记」与 docs/26 §3.3——`writeGunConfigIndex:` 在 `ZWMfiController`（USB），BLE 侧 xref 只见 `ZW2541Controller`；本条降为待证，实现前先补 BLE 调用链证据。

**iOS 证据**

- UUID 组（`re/ios/dump/strings.txt:58492-58497`）里恰好 6 个：`2001/2102/2103/2010/2011/2100`。属性名块（`strings.txt:58556-58566`）按同顺序是：
  `TSCONFIG_CURRENT_INDEX_UUID`、`TSCONFIG_RECORD_1_UUID`、`TSCONFIG_RECORD_2_UUID`、`TSCONFIG_GUN_CONFIG_INDEX_UUID`、`TSCONFIG_GUN_CONFIG_UUID`、`TSCONFIG_MACRO_CONFIG_UUID`。
  按出现顺序一一对应：CURRENT_INDEX↔2001、RECORD_1↔2102、RECORD_2↔2103、GUN_CONFIG_INDEX↔2010、GUN_CONFIG↔2011、MACRO_CONFIG↔2100（与 Android `g.java` 的 `x=2010、y=2011、v=2102、w=2103、z=2100` 语义吻合）。
- `re/ios/dump/otool-ov.txt:132428`（ZWMfiController 的 baseMethods 区）：
  - `:132453 writeGunConfig:value:`（写某档力度，对应 0x2011）
  - `:132516 queryGunConfig` / `:132519 queryGunConfigIndex`（读 4 档 / 读当前档，对应 HOS 已有的 0x2011 / 0x2010 读）
  - **`:132522 writeGunConfigIndex:`**（写当前档）
  - `:132633 setGunConfigIndex:`（本地状态 setter）；`ZWGameControllerManager`（`:137156` 起也有 `setGunConfigIndex:`）。
- 文案：`Localizable.strings` key **`当前使用:配置%d`**（en/th 里都作为 key 存在，en 译为 `Current use: Cfg% d`）。说明 iOS 设备详情确实存在「当前使用第 N 组」这一玩家可见状态。
- 同区域还有 `changeHidConfigIndex:device:withCharacteristic:`（`otool-ov.txt:132189`，在 ZWReqController）——这是另一处「配置索引」写入线索；与 0x2010 是否同一个特征值未证。

**鸿蒙现状**

- `common/XyUuids.ets:25` 定义了 `RECOIL_CUR = 00002010-…`，仅此而已；全仓搜索 `xyRecoilCurChar`、`RECOIL_CUR` 只有：
  - `ble/HjBleCentral.ets:1365-1371` 在 `probeXiaoyao()` 里**读** `0x2010`（`xyStatus.recoilCur = cur[0]`）；
  - 没有任何 `writeStrict(this.xyRecoilCurChar, …)`。
- `ble/HjBleCentral.ets:1579-1620 writeXiaoyaoRecoil` 只写 `0x2011`（4 字节力度整包）；`pages/DevicePage.ets:479-546` 的 4 个「配置 1–4」只是**选择编辑目标**，没有「设为键盘当前档」。`DevicePage.ets:490-493` 只读展示 `键盘当前档`。
- 这与上轮 `docs/22:45` 的「0x2010 只读不上写」一致：#82 当时没有 iOS 的这个方法证据。

**建议**

1. 先补一个针对方便验证的函数：`writeXiaoyaoRecoilIndex(index: number): Promise<number>`（1 字节写 `0x2010`）+ 写后 `probeXiaoyao()` 回读确认。
2. DevicePage 在 4 档卡片下加「把「配置 N」设为游戏当前档」，二次确认并说明「只改当前档，不改 4 组力度值」；成功/失败 toast；成功后 `recoilCur` 高亮更新。
3. **真机 A/B 必须先做**：iOS 有这个方法名，但没证明该写不破坏映射/是否需要 0x2011 之后；确认后写文档；否则只留在候选。
4. 文案可顺带采用 iOS 的 `当前使用：配置 N`（替代/补充「键盘当前档」）。

**证据强度说明**：方法名 + UUID 名 + 文案三处一致（中）；未用 Ghidra 证明 `writeGunConfigIndex:` 实际就是 `writeCharacteristic 0x2010` 的 1 字节（未证）。建议按「先验证」处理，不要直接上架逻辑。

---

### F2（P2，置信度 弱-中）iOS `TSCONFIG_CURRENT_INDEX_UUID` 疑似 `0x2001`「当前索引」；鸿蒙从不写 0x2001

**iOS 证据**

- 六组 UUID/属性名按顺序对应（见 F1）：第 1 个属性 `TSCONFIG_CURRENT_INDEX_UUID`（`strings.txt:58556-58557`）对应的 UUID 是 `00002001-…`（`strings.txt:58492`）。
- `ZWReqController` 上紧邻的方法：`:132189 changeHidConfigIndex:device:withCharacteristic:`、`:132192 changeHidConfigModeToiOSMode:withCharacteristic:`、`:132193 changeHidConfigModeToAndroidMode:withCharacteristic:`。名字都是「切换当前索引/切换 HID 配置模式」。
- iOS 的 `Localizable` 还有 `当前使用:配置%d`（F1 已引）。

**鸿蒙现状**

- `common/XyUuids.ets:19` 定义 `TRIGGER`；`ble/HjBleCentral.ets:839-840` 只把 `TRIGGER` 特征值保存到 `xyTriggerChar`（探针），**没有任何写入**。
- `ble/HjBleCentral.ets:1517-1520` 注释明确写着：Android 一手 `abt.d()→adl.d(0)` 只在 setAutoMode 时写字节 `0`，「回读不写 0x2001，也不用于选槽」；此前「先写 2001 槽位号再读」在真机写 `2` 后读 0x2103 得到 2900099，已废弃。
- 结论：Android 证据支持「不写 0x2001」；iOS 的命名提示**可能是另一个新语义**（当前配置索引），但并不确定它写的是 0x2001 还是别的。

**建议**：**不要本轮改**。先做两件事之一：
- 用 Ghidra 反汇编 `ZWNewBLEDevice` 的 `setTSCONFIG_CURRENT_INDEX_UUID:` 使用点 / `ZWReqController changeHidConfigIndex` 的 `sendPackData` 参数，确认写哪个 UUID、写什么值、何时写；
- 或真机 A/B：连接后写 `0x2001 = 1`、`=2` 观察 `0x2010`、`0x2102/0x2103` 读回是否变化（**有弄坏键盘状态的风险，需要用户同意 + 可恢复**）。
没有上述证据前不要写 `0x2001`——上轮真机已证明猜槽位写 `0x2001=2` 会读 0x2103 失败。

---

### X1（仅登记）iOS 的 `switchHidMode` / `switchReportMode`：鸿蒙只有前者

> **第七轮补记**：见 docs/26 §2.7——Android USB 有 `z1.akd` (1,2) 同命令号包；iOS 的 xref 只在 `ZW2541Controller`，不是 K3 HID 模式。

**iOS 证据**：`otool-ov.txt:132498 switchHidMode`、`:132501 switchReportMode`、`:132504 writeAssistiveTouchSwitch:`（同在 ZWMfiController 的 baseMethods 区）。
**鸿蒙**：HID/配置模式切换已有（`ble/HjBleCentral.ets:1881 setConnectType`、`ble/HjSession.ets:536 setConnectType`、`pages/DevicePage.ets:994,1005`）。全仓没有 `reportMode` 概念。
**建议**：`switchReportMode` 语义未证（可能是「上报模式」/设备上传状态），**不实现**；在 iOS 待查清单登记。若以后要做需 Ghidra 看命令码与 K3 是否支持。

### X2（重要否定项）iOS 的 `0xFFF5/FFF6/FFF7/FFF9` 不是缺口；`C1_SPACE/K5_SPACE*` 也不是命令

- `strings.txt:58483-58489` 的 `fff2 fff3 fff5 fff6 fff7 fff9` 与鸿蒙 `common/HjConst.ets:34-39` 的 V2 特征值一一对应（`V2_KEYMOTION/V2_DATA/V2_FWINFO/V2_CONNTYPE/V2_PHONETYPE/V2_CONNPRM`），**鸿蒙已完整使用**，不是「iOS 有而鸿蒙没有」。
- `strings.txt:68760-68819` 的 `C1_ESC…C1_SPACE…`、`strings.txt:68876-68877` 的 `K5_SPACE1/K5_SPACE2` 是**按键名枚举**（键码表），不是 UUID/特征值/命令；`C1_SPACE` 对应的是键盘键「空格」。不要按命令去找实现。`hid2CustomCode:`/`setC1Value:`/`setK5...` 属其它型号的键码映射（K1/K5/幽眼等）。
- `strings.txt:58682-58686` 的 `67050A0379 / 67050A0278 / 67040B76 / 670601 / 67050A0177` 是 V1 协议硬编码帧（与 Android `adb`/`z1` 的 V1 帧一致）；鸿蒙的主流程（V2）已覆盖。
- iOS 同样没有 `0x2002–0x2006` 降级通道（6 个 UUID 里没有）→ iOS 放弃了 Android 的旧降级写（`HjBleCentral.ets:1386-1467` 的降级分支）。鸿蒙保留是**多做的兼容**，不用对齐删除。
- OAD：iOS `TSCONFIG` 之外有 `F000FFC0/FFC1/FFC2`、`F000FFD0/D1/D2`（`strings.txt:58481-58491`）、`TI_IMG_IDENTIFY/TI_IMG_BLOCK/USB_IMG_*`、`updateAreaA/B`、`ZWFirmwareUpgrdeAlert` 等，和 Android 一致。**仍坚持只读不写**（`pages/DevicePage.ets:922-934`），不是差距。

### X3（P3，仅登记）iOS 独有、Android 没有、K3 是否支持未证的协议能力

> **第七轮补记**：见 docs/26 §2–§3——这些方法在 `ZWMfiController`（USB/MFi，经 `EADSessionController writeData:`），不是 BLE；音频/亮度/显示/设备日志为 K5 专属；「随机点击范围」非 K5 也显示但仍无 K3 BLE 证据；`switchReportMode` 等 4 项应移出「iOS 独有」。

`otool-ov.txt:132486-132555`（ZWMfiController）里有一组 Android 反编译源码中搜不到等价物的方法：

| iOS 方法（行） | 可能含义 | 鸿蒙 |
|---|---|---|
| `writeDeviceWorkInterval:` / `readDeviceWorkInterval`（:132486） | 设备工作间隔（连接参数级别） | 只有连接参数读（`requestConnParams`）；无写 |
| `writeMouseWorkInterval:` / `readMouseWorkInterval`（:132492） | 鼠标工作间隔 | 无 |
| `writeAudioVolume:` / `writeAudioEq:` / `readAudioEq`（:132528 / :132531 / :132525） | 音量/均衡 | 无 |
| `writeRandomDelta:` / `readDirectionRandom`（:132534 / :132546） | 随机点击范围 | 无 |
| `writeAssistiveTouchSwitch:`（:132504） | 辅助触控开关 | 无（iOS 专属鼠标指针） |
| `writeMouseViewResetTime:`（:132510） | 鼠标回中延迟 | 无 |
| `readFlashLog`（:132552） | 读 flash 日志 | 无 |
| `queryDeviceStatus` / `queryUpdaterStatus`（:132468 / :132471） | 设备/升级状态查询 | 无 |
| `writeK5GunConfig…` / `writeK5AdvanceGunConfig…` | K5 压枪 | 非 K3 |
| `setNewBle2Mode:device:withCharacteristic:` | iOS 新 BLE 模式 | 无（iOS 特有） |

iOS 文案里也有对应证据：`Localizable.strings` 的 `视角发包间隔: %d`、`鼠标指针发包间隔: %d`、`警告：发包间隔调整到15以下，可能会导致部分游戏被封号。`、`随机点击范围: (%d, %d)`、`鼠标指针呼出键` 等。
**建议**：本轮不做。这些多数是 iOS 系统指针/旧设备（K5）专用，Android 源码无对应，K3 是否支持未知；要跟须先有 Ghidra 反汇编（确认命令码/UUID）和真机验证。**不要用「iOS 有」当成 K3 必须实现**。

---

## 2. 交互 / 流程

### F3（P2，置信度 强）「推荐配置 / 我的配置」+ 显式「添加到我的配置」

**iOS 证据**
- `zh-Hans.lproj/Main.strings:20-24`：`推荐配置` / `我的配置`；`:11-12`：`添加到我的配置`；`:71-72`：`新建配置`；`:83-84`：`添加配置`。
- `Localizable.strings`（en/th 的 key 原文）：
  - `暂无推荐配置，快到“我的配置”创建一条吧！`
  - `暂无配置(点击刷新)\n\n可到“我的配置”中“新建”配置进行设置`
  - `没有配置，请“新建”一条配置，或者下载官方配置，再进行编辑`
  - `点击列表中的配置可下载到“我的配置”`
  - `需要先将配置添加到“我的”配置，才能修改。` / `需先添加到“我的配置”` / `需先复制到“我的配置”`
  - `请在列表中选中一条配置，再进行修改。` 等
  - `另存配置` / `另存` / `重命名配置` / `复制配置` / `删除配置`。
- `AllPlayItemCell.strings:2-3`：`添加`；`HomeSettingCell.strings`：`配置名称` / `添加`。

**鸿蒙现状**
- 首页 `Index.ets:500/508` 叫「官方预置 / 打开官方预置」；`PresetPage.ets:277` 标题「官方预置 / 推荐配置」；`PresetPage.ets:471` 是「我的配置」；两套词混用（官方预置 vs 推荐配置）。
- `PresetPage.ets:574` 有「进入编辑器微调」、`:585` 有「直接写入键盘（推荐）」；`:638` 起是导入；**没有「添加到我的配置」/「另存到我的配置」这个独立动作**。用户想改官方预置只能先进编辑器再「保存到本地」（`EditorPage.ets:1558` 的「已保存到本地」）。
- 空态文案 `PresetPage.ets:378/381`：「没有可用的内置预设」「没有匹配的预置，换个关键词试试」；`PresetPage.ets:474`：「还没有本地配置；在编辑器里「保存到本地」后会出现在这里」——HOS 的空态其实**更具体**，不必全换；但 iOS 的「添加到我的配置」动作值得补。

**建议**
1. 词汇统一：外层统一叫「推荐配置 / 我的配置」（或保留「官方预置」但 `PresetPage:277` 的混合名要改；首页按钮同步）。
2. 方案详情加一个次级按钮「添加到我的配置」：把当前预置复制成本地存档（走现有 SaveLocal 路径），成功后提示「已添加到我的配置」；之后再允许编辑/重命名。
3. 空态可借 iOS 的短句：「暂无推荐配置，快到“我的配置”创建一条吧！」；现有 HOS 长句可保留。
- 置信度：强（文本/结构都直接可见）；改动风险低。

### F4（P2，强）比例不匹配提醒

**iOS 证据**：`Localizable.strings` key **`该配置与当前手机分辨率不匹配，接收后需要自行调整按键位置。是否接收？`**（en 译文 `This configuration does not match the current resolution of the mobile phone...`；th 同样有）。这是 iOS 在「接收/导入配置」前的确认提醒。
**鸿蒙现状**：`PresetPage.ets:535` 详情里只有 `InfoRow({ label: '宽高比', value: this.detailRatio })`；`PresetPage.ets:707-713 currentRatio()` 已经会算当前屏幕比例；但 `confirmApply()`（`:829-850`）只提示按键数与覆盖 A 空间，**不比较预置的 `ratio` 和 `currentRatio()`**。`presetToMapping`（`:749-770`）把当前 ratio 传给 `fromPresetText`（会按当前屏比例换算），但「不匹配」会让坐标/半径变形。
**建议**：在 `confirmApply` 的 message 里加一行（不阻断）：
- 若 `meta.ratio !== this.currentRatio()`：`该配置按 ${meta.ratio} 比例制作，与当前屏幕 ${this.currentRatio()} 不一致；写入后可能需在编辑器里微调按键位置。`
- 或复刻 iOS 原句「该配置与当前手机分辨率不匹配，接收后需要自行调整按键位置。是否接收？」改为「是否继续？」。
- 同时首页/详情也可加一个轻标签。**不阻断**：避免用户无法用 16:9 预置（现有 18:9 预置也未必覆盖所有屏）。
- 置信度：强；零设备可改。

### F5（P2，中）分型号「连接引导/设置教程」+ 首次选型号

**iOS 证据**
- 类与 nib：`ZWActivationGuideViewController`、`ZWGuideDeviceCollectionViewCell`（`nib-classes.txt` 有）；类名/界面是「请选择您当前使用的设备」（`ZWActivationGuideViewController.strings:2-3`）。
- `Localizable.strings` 有一整套分型号的连接步骤（key 原文）：
  - `连接引导`、`连接帮助`、`查看教程`、`设置教程`（Main、HomeSettingHeaderView）
  - `1.K3开机`、`2.K3进入配对状态`、`3.连接键盘鼠标`、`4.连接K3`；`1.D3开机`…`4.连接Kmax2` 等 7 个型号各自一套；
  - `长按[电源键+Y键]或长按蓝牙键，至灯快闪。(具体解绑方法请查看该手柄说明书)`、`同时按住功能键+X，指示灯最终变成橙色缓慢闪烁`、`短按蓝牙键开机。`、`拨动开关，打开K1电源。` 等；
  - `打开蓝牙，点击设备名称，在弹框中点击配对`、`打开蓝牙，点击手柄连接`…
- `BLESearchAndConnectView.strings`：`设备连接`、`设备未连接`、`打开设备电源，点击按钮开始搜索`、3 条排障（`1. 确保外设在手机附近…`，与 HOS 一致）；`Localizable` 还有 `正在搜索设备...` / `搜索到以下设备：` / `连接中，请稍等。` / `连接引导`。
- 还有 `传感器/摇杆测试`：`ZWDeviceKeyTestViewController`（`按键`、`清除轨迹`、`鼠标/触摸板(鼠标模式)`、`摇杆/触摸板(摇杆模式)`、`清空`）——HOS 的 `InputPage` 已有类似的「键盘/鼠标/摇杆/触摸板/轨迹」测试，等价。

**鸿蒙现状**
- `pages/HelpPage.ets:45-136` 只有 4 件通用事实（物理开关、写入即玩、快捷键、排查流），**没有「怎么配对」的分步流程**；
- `pages/SettingsPage.ets:272-310` 的「查看设置教程」只 `openUrl('http://bbs.handjoy.com/forum.php?mod=viewthread&tid=' + tid)`（`:309`），设备无教程时只 `showToast('该设备暂无设置教程')`（`:306`）；`:346-352` 的「K3 激活说明」也只是一段弹窗，且说明安卓 USB 调试授权。
- 首页首次连/未连引导（`Index.ets:617-650` firstConnectGuide）是 3 步操作卡，不是配对流程。
- 结论：**离线、分型号的连接步骤 iOS 有而鸿蒙没有**；HOS 目前把教程甩给外链（BBS 是 http，网络/域名失效就打不开）。

**建议**
1. `HelpPage` 新增「连接引导（K3）」折叠卡：`1. K3 开机`（短按蓝牙键）→`2. 进入配对`（长按…，按 iOS 原文）→`3. 手机蓝牙搜索 HKC/K3 名称并配对`→`4. 回 App 连接键盘`；可借 iOS 的按键/配对步骤原文。
2. `SettingsPage` 的教程入口保留 BBS 链接，但先在本地显示这组步骤（外链失败也不空）。
3. 首次启动的「选择你的设备」可以不做：HOS 已自动识别型号，且手动 override 在 `SettingsPage:121-194`，没必要复制 iOS 的选型号。
- 置信度：中（文案/类名齐全，步骤文本是给其它型号通用的；K3 对应 `1.K3开机` 等 key 明确存在）。

### F6（P2，强）两处文案可借：防失灵建议 + 「修改完成后，记得应用到外设」

**a. 防失灵设置建议**
- iOS `Localizable` key（较干净的版本，较长）：`如果遇到因为某个按键导致视角无法转动、鼠标失灵，启用防失灵\n防失灵设置建议：\n禁止开启：开火、跳跃、卧倒、小眼睛、人物移动\n需要开启：开门、拾取、开镜、驾驶、下车、武器1/2/3/4、自动/半自动、手雷、医疗道具`
  （另有短版：`防失灵设置建议：\n禁止开启：开火、跳跃、卧倒、跳跃、小眼睛、人物移动\n需要开启：物品拾取等\n仅在…`；**iOS 自身也带重复的「跳跃」**，所以不是 iOS 文案就更干净，但 iOS 有一版包含 `开门/拾取/开镜/驾驶/下车/武器1/2/3/4/自动/半自动/手雷/医疗道具`，比 HOS 现在更完整。）
- HOS `view/EditorConfigPanel.ets:455-462` 现行文案：「防失灵设置建议： 禁止开启：开火、跳跃、卧倒、跳跃、小眼睛、人物移动 需要开启：物品拾取等 仅在遇到因为点击某个按键导致视角无法转动时，启用防失灵」。**有重复「跳跃」**。
- 建议：换成 iOS 的完整清单版（至少去掉重复 + 加「开门/拾取/开镜/驾驶/下车/武器1-4/手雷/医疗道具」）。这是照 Android strings.xml 抄来的；改文案不影响协议。

**b. 修改后提醒**
- iOS key：**`修改完成后，记得应用到外设哦。`**（在 `Localizable.strings` 里；还有 `已设置为宏按键。点击按钮，可进入详细设置。`）。
- HOS `pages/EditorPage.ets:1558` 保存到本地成功只显示：`已保存到本地：` + name。**没有提醒还需要「保存到外设」才会进键盘**。而 HOS 核心玩法是「写入键盘后脱离 App 使用」，这个提醒对「以为保存了就会生效」的新手非常重要。
- 建议：保存到本地成功文案后追加一句（toast/状态）：`已保存到本地：{name}。别忘了「保存到外设」才会写进键盘。`（或在新手引导/保存成功弹窗里）。
- 置信度：强（两侧文本行号明确）。

### X4（不做，仅记录）iOS 的 5 档「防失灵」（关闭/模式1-4 + 延迟）不可直接照抄

- iOS `HJKeyNormalView.strings:20-40`：`关闭 / 模式1 / 模式2 / 模式3 / 模式4` + `防止视角失灵方式` + `延迟时间(x10毫秒)` + `2000`；`HJKeyPressView.strings`、`HJKeyTwoPointView.strings`、`HJKeyDivideClickView.strings` 也是 5 档；`HJKeyDivideClickView` 还有 `分身个数 2/3`。`Localizable` 说明：`目前模式3、模式4和延迟时间仅对幽眼(固件8.10.0以上版本)有效。...模式1-按下重置【鼠标】...模式2-抬起重置【全部】...`。
- HOS `view/EditorConfigPanel.ets:443-464` 是 Android K3 的三态 `关闭 / 开启 / 上·下车专用`；`protocol/XiaoyaoCodec.ets:895-896` 把 `upmouse` 0/1/2 映射到 `KEY_DOWN_NO_UP / PRINT_SCREEN / NUM_9`，解码在 `:1296`。
- **判断**：iOS 的 5 档（模式 1–4 + 延迟）主要面向「幽眼」等旧设备；与 Android K3 的三态编码不是同一套（Android 的 upmouse 只有 0/1/2）。**不要照抄**；如果真要在 K3 上做 5 档，必须先有 K3 真机证据（新固件？）。这条列「不做/待证」。

### X5（下轮可选）其它 iOS 交互能力（评估）

| iOS 能力 | 证据 | 对鸿蒙价值 | 建议 |
|---|---|---|---|
| 鼠标 FPS 细项：`速度（视角速度）`、`鼠标指针呼出键`、`出边界回中心延迟(毫秒)`；`速度建议 0.25` | `HJMouseFPSView.strings:8-31` | 鸿蒙视角面板只有「鼠标速度 1..255」；Android K3 的 逍遥模式也没有这些项（`EditorConfigPanel.ets:399-440` 已照 Android 隐藏）。 | **待证**：先 Ghidra/真机确认 K3 支不支持；iOS 文案里的 0.25 与 HOS 的 32 是不同量纲，别混。 |
| 摇杆 FPS「开镜减速」：`开镜减速(按下减速键减速，抬起减速键恢复)` 等 | `HJJoyStickFpsView.strings:8-9` | 鸿蒙摇杆只有疾跑锁定；Android K3 acj 只给 [200]。 | 不跟（Android K3 未提供）。 |
| 视角/鼠标「灵敏度 0.25」等 | 同上 | 同上 | 不跟。 |
| 方向键 `范围`、`疾跑/慢走切换键` | `HJDpadNormalView.strings` | HOS 方向盘有疾跑切换（walkOn）；`范围` 在 Android 里没有对应控件（HOS 没有）。 | 不跟（Android 无）。 |
| 配置二维码/口令分享、有效期 | `ZWShareSettingView.strings`、`Localizable`（`二维码分享`、`口令分享`、`配置分享有效期`、`永久有效/1天有效/7天有效`） | HOS 只有 `.d` 导入导出 + 复制文本（`PresetPage.ets:604-622`）。 | 下轮/可做（纯本地二维码可做；短口令要有服务端）；本轮不做。 |
| 官方宏模板（推荐：「王者荣耀一键换复活甲」） | `MacroItemCell.strings:5-6`、`HJKeyMacroView.strings`（`我的配置/官方配置`） | HOS 宏面板有库但无模板；`EditorMacroPanel.ets:245-268` 只有「＋ 新建宏」。 | 下轮可做（内置 1–2 条静态模板，不必联网）；本轮不做。 |
| 公告板/账号/登录 | `Main.strings` 账号文案、`ZWLoginViewController` 等 | 与核心玩法无关，HOS 刻意离线。 | 不做。 |

---

## 3. 文案一致性与玩家语言（对照 #82/#83/#86）

**总体判断**：#82/#83/#86 的玩家化方向（「配置 1（常用 / 自动）」「写入后不用悬浮窗」「Win+Alt+1/2」）与 iOS 不冲突，部分比 iOS 更通俗（如 HOS 的「配置 1（常用 / 自动）」比 iOS 的「配置 1」更有语义）。**HOS 应继续用自己的词，但有两处混用和 3 句可借。** 下表可直接当改文案清单。

| 场景 | iOS 原文（key / 文件行） | 鸿蒙现状 | 判断 / 建议 |
|---|---|---|---|
| 配置分组 | `推荐配置` / `我的配置`（`Main.strings:21/24`） | `PresetPage.ets:277`「官方预置 / 推荐配置」、`Index.ets:500`「官方预置」 | **混用**；建议统一成「推荐配置 / 我的配置」，或至少页内一致。 |
| 添加到我的 | `添加到我的配置`（`Main.strings:12`）；`暂无推荐配置，快到“我的配置”创建一条吧！` | 无独立动作；`PresetPage.ets:574`「进入编辑器微调」→ 编辑器内再「保存到本地」 | 增加「添加到我的配置」；空态可借短句。 |
| 压枪快捷键 | `提供4组不同的力度的配置，在游戏中，可按【Win/Ctrl+1、2、3、4】分别切换到不同配置。`（`HJKeyShootPressView.strings:35-36`） | `DevicePage.ets:525`：`游戏中按 Win/Ctrl + 1 / 2 / 3 / 4 快捷切换第 1–4 组压枪力度；需在键位配置中设置【辅助射击】按键后生效。` | **HOS 已对齐且加了前提条件，更好**；保留。 |
| 当前压枪档 | `当前使用:配置%d` | `DevicePage.ets:490`「键盘当前档」 | 可借「当前使用：配置 N」（更直接）；若做 F1 的切档按钮一起改。 |
| 防失灵建议 | `如果遇到…启用防失灵\n防失灵设置建议：\n禁止开启：开火、跳跃、卧倒、小眼睛、人物移动\n需要开启：开门、拾取、开镜、驾驶、下车、武器1/2/3/4、自动/半自动、手雷、医疗道具` | `EditorConfigPanel.ets:455-462`：较短且重复「跳跃」 | 采用 iOS 完整清单版，去重复；**不要抄 5 档 UI**。 |
| 修改后提醒 | `修改完成后，记得应用到外设哦。` | `EditorPage.ets:1558` `已保存到本地：…` 无提醒 | 追加「别忘了保存到外设才会写入键盘」。 |
| 分辨率提醒 | `该配置与当前手机分辨率不匹配，接收后需要自行调整按键位置。是否接收？` | 只有 `PresetPage.ets:535` 详情 InfoRow「宽高比」 | 确认弹窗加提醒（F4）。 |
| 空态 | `暂无配置(点击刷新)\n\n可到“我的配置”中“新建”配置进行设置` | `PresetPage.ets:474`「还没有本地配置；在编辑器里「保存到本地」后会出现在这里」 | **HOS 更具体**，保留；可另加「去选游戏」。 |
| 三步骤排障 | `BLESearchAndConnectView.strings:5-6` 3 步 | `Index.ets:807-820` 5 步（含 Android 版补充） | HOS 更全，保留。 |
| 搜索空态 | `未搜索到配置` / `暂无配置` | `PresetPage.ets:381`「没有匹配的预置，换个关键词试试」 | HOS 更好。 |
| 宏上限 | `按键宏最多支持设置5个(幽眼10个)…`（`HJKeyMacroView.strings:15`） | `EditorMacroPanel.ets:268`「按键宏最多支持 5 个…」；`:464` 鼠标键不可绑 | 一致；HOS 已借。 |
| 单次/循环 | `单次执行` / `循环执行`（`HJKeyMacroView.strings:6/9`） | `EditorMacroPanel.ets:411-418` | 一致；HOS 已借。 |
| 间隔/封号提示 | `间隔小于12，可能会被部分游戏检测为外挂，是否继续设置？`、`警告：发包间隔调整到15以下…` | HOS 连续点击滑杆 1..10 档（`EditorConfigPanel.ets:470-478`）；没有毫秒值 UI | **不适用**：HOS 的档位换算最小约 30ms（`XiaoyaoCodec.freqToPeriod`），没有 12ms 入口。不要硬加。 |

**不能照搬的 iOS 词**：
- iOS 用「外设」「应用」等较书面词，HOS 已用「键盘 / 写入键盘 / 保存到外设」；保留 HOS。
- iOS 面向 iOS 的「鼠标指针」「iOS13」等词（`该功能仅适用于IOS13以下的设备…`）与鸿蒙无关。
- iOS 的「幽眼」（=K5）与 K3 无关。

---

## 4. iOS 独有功能：值得/不值得

### 4.1 游戏名 / 图标映射、启动游戏 scheme
- **iOS 没有内置中文游戏名表**：`strings.txt` / `Localizable` 全文（UTF-8 部分）没有「和平精英/王者荣耀/荒野行动…」等游戏名；用 Python 扫 `strings.txt` 的 CJK 字符 = 0 行（`strings -a` 只有 ASCII）。游戏名来自服务端：`strings.txt:54727` 附近 `http://api.hand-joy.com/news/android/game-white-list?app=ios-new&ver=%@`，类 `HJGameListConfig`（`otool-ov.txt:68948`），字段 `bundleID`/`gameName`/`gameid`。iOS 通过 `loadDataWithBundleID:deviceType:…` 按 bundleid 拉取。
- **启动游戏 scheme 没有证据**：`Info.plist.txt` 的 `LSApplicationQueriesSchemes` 只有 `taobao`、`tmall`；没有 `CFBundleURLTypes`；没有游戏 scheme 字符串；`openURLAtOtherApp:`（`otool-ov.txt:47358`，ZWUtils）是通用工具，未见游戏名/包名拼接。**结论：不要做「启动游戏」这个 iOS 对照项**——iOS 本身没有。
- HOS 已有 `rawfile/games.json`（8 游戏、28 包名、16 预置）并标注 `nameInferred`；它来自 Android 资源推断，不是 iOS。**可借 iOS 的思路**是「游戏名由服务端/权威白名单下发」，但那需要网络与数据来源，且 HOS 已有静态库；不需要本轮做。

### 4.2 多语言
- iOS：`Base.lproj`、`en.lproj`、`th.lproj`、`zh-Hans.lproj` 四套；`zh-Hans.lproj` 有 39 个 `.strings`（nib 文案，946 行）；`en.lproj/Localizable.strings` 124 个 key、`th.lproj/Localizable.strings` 497 个 key（二进制 plist）；中文 source 就是 key。
- 鸿蒙：`entry/src/main/resources/{base,zh_CN,en_US}/element/string.json` 各 **18 条**（只有 nav/privacy），所有页面文案都是 `.ets` 里硬编码中文（`EditorConfigPanel`、`PresetPage`、`EditorPage` 等上千处 literal）。**鸿蒙实际只有中文 UI**。
- 判断：完全 i18n 化工作量大（约上千字符串）；优先级低。如果用户有海外意向，可先做「页面逐页 string 资源化 + 英文」；本轮不建议（不属 K3 主体验）。**下轮可选，不做本轮**。
- 需注意 iOS 的 en/th Localizable 是二进制 plist，审阅时需 `plutil -convert xml1` 或 Python `plistlib`；这不是 HOS 的活。

### 4.3 新手引导页 / 选型号
- iOS `ZWActivationGuideViewController`「请选择您当前使用的设备」 + 每型号步骤见 F5。
- HOS 已有首页首次连接 3 步引导（`Index.ets:617-650`、`HOME_GUIDE_KEY`）、编辑器新手卡（`EditorGuideCard`）、HelpPage。**已有等价物**；可补「分型号配对步骤」而已。选型号页面在 HOS 上没必要（自动识别 + 手动 override）。
- 结论：**F5 的补充步骤 = 下轮做**；新建整套选型号引导 = 不做。

### F8（P2，中）其它 iOS 独有功能（判定；下轮可选 / 不做）

> 对应总表 F8：`MacroItemCell.strings`（王者荣耀一键换复活甲）、`ZWShareSettingView.strings` / `Localizable`（二维码/口令分享）、`lproj/{en,th}`（多语言）。
| 功能 | iOS 证据 | 结论 |
|---|---|---|
| 官方宏 / 推荐宏（王者荣耀一键换复活甲） | `MacroItemCell.strings:5-6` | 下轮可做静态模板；本轮不做 |
| 二维码/口令分享（有效期 1天/7天/永久） | `ZWShareSettingView.strings`、`Localizable` | 下轮可选；本轮不做（要服务端短口令） |
| 「客户端账号 / 公告板 / 登录注册」 | `ZWLoginViewController`、`Main.strings` 账号段 | 不做（HOS 离线定位声明在 `AboutPage`/隐私） |
| 鼠标指针（iOS 13 辅助触控） | `Localizable` 一堆 `鼠标指针` / `IOS13` 文案 | 不做（iOS 系统特性） |
| USB 有线/MFi 手柄 | `Info.plist` `UISupportedExternalAccessoryProtocols`、`ZWMfiController` | 不做（鸿蒙无此配件生态） |
| OAD 固件升级 | `ZWFirmwareUpgrdeAlert`、`updateAreaA/B` 等 | **不做写入**（高危；HOS `DevicePage.ets:922-934` 已只读说明） |

---

## 5. `re/` 目录与 `tools/dump-ios.sh`

### 5.1 结构（总体到位）
```
apps/ios/zhiwan_4.4.35.ipa           15.7 MB（已入库）
re/ios/payload/Payload/ultraman1.app/   解包完整 bundle（nib/lproj/二进制）
re/ios/dump/strings.txt               92,217 行
re/ios/dump/otool-ov.txt              327,766 行（armv7 1–163422；arm64 163423+）
re/ios/dump/objc-classes.txt          166 行（见下，失真）
re/ios/dump/nib-classes.txt           43 行（见下，失真）
re/ios/dump/Info.plist(.txt)
re/ios/dump/lproj/{Base,en,th,zh-Hans}.lproj/
```
- `tools/README.md`（已修改、未提交）新增的 iOS 段与脚本产物名基本对应；`re/ios/ghidra/` 目前不存在（README 本来就写「输出可放这里 / 脚本不下载 Ghidra」，属可选项，不算 bug，但要在文档中写明**未生成**）。
- 标准里说「re/ 不入库」，`.gitignore` 有 `/re/`，`apps/ios/...ipa` 入库。✓
- 缺口提醒：`zh-Hans.lproj` 里**没有 `Localizable.strings`**（只有 en/th 有；中文 source 是 key）。`strings.txt` 没有中文。下一任审阅者如果只 grep `strings.txt` 会以为 iOS 没中文文案——`tools/README.md` 应加一句「中文文案在 `lproj/*.strings`（nib 文本）与 `en/th Localizable.strings` 的 key（二进制 plist）里，用 `plutil -convert xml1` 或 Python `plistlib` 读取」。**这是文档缺口，建议补**。

### 5.2 F7（P2，强）脚本两处产物失真 + dry-run 缺陷

**(a) `objc-classes.txt` 0 个 App 类**
- `tools/dump-ios.sh:46`：`nm -a … | grep 'OBJC_CLASS_\$' | sed …`。`nm -a` 里 `OBJC_CLASS_$` 命中的是**未定义的导入符号**（`U _OBJC_CLASS_$_NSArray` / `_AVAssetExportSession` / `_UIButton`…）。实测 166 行：74 行以 `NS` 开头，其余是 AV/UI/Core/系统类；**没有 `ZWK3`、`ZWNewBLEDevice`、`SDWebImage` 任何一个 App 类**。
- 可用的 App 类清单在 `otool-ov.txt`：`grep -E '^        name           ' …` 可得到 1,844 次类声明、**461 个去重类名**（其中 `ZW*`/`HJ*` 196 个）；或 `otool -ov -h`。建议把该文件改名为 `imported-classes.txt`（或删），另生成 `app-classes.txt`（从 otool-ov 解析、含 196 个 ZW/HJ）；同时把 README 的「ObjC 类清单」改成「导入的系统类符号（不是 App 类表）」。
- 这个 bug 会误导下一位审查员以为「没有 ObjC 业务类」；实测 `otool-ov` 可提取 196 个 ZW/HJ 业务类（总去重 461 类）。

**(b) `nib-classes.txt` 43 行里 13 行是垃圾，10 个 nib 丢名**
- `tools/dump-ios.sh:51`：`ls "$APP/Base.lproj"/*.nib | xargs -n1 basename | sed 's/\.nib$//'`。
- 新版 nib 有 10 个是**目录**（`BLESearchAndConnectView.nib`、`HJKeyMacroView.nib`、`HJTouchItemDetailSettingViewController.nib`、`MacroItemCell.nib`、`ZWGuideDeviceCollectionViewCell.nib`、`ZWKeyboardView.nib`、`ZWKeyboardView2.nib`、`ZWShareImageView.nib`、`ZWShareReceiveView.nib`、`ZWShareSettingView.nib`）；`ls` 对目录会列内部文件，因此输出 `*.nib:`（10 行）+ `objects-11.0+`、`objects-12.3+`、`runtime`（3 行）。实测 43 行 = 30 个有效纯文件名 + 13 行垃圾；而 `Base.lproj` 实际有 40 个 `.nib`，**丢了 10 个目录型 nib 的名字**。
- 修复：
  ```bash
  ls -1d "$APP/Base.lproj"/*.nib | while IFS= read -r n; do basename "$n" .nib; done | sort -u
  # 或: find "$APP/Base.lproj" -maxdepth 1 -name '*.nib' -print0 | xargs -0 -n1 basename | sed 's/\.nib$//'
  ```
  预期 40 行（含 `ZWKeyboardView` 等）。
- 另外 `xargs -n1 basename` 在路径含空格时也会炸（本包没遇到；顺手修）。

**(c) `--dry-run` 在干净 clone 下失败**
- `tools/dump-ios.sh:33` `run mkdir -p "$PAYLOAD"` 之后，`:37` 无条件 `[ -d "$APP" ] || exit 1`——dry-run 不会解压，所以任何没有 `re/ios/payload` 的机器跑 `bash tools/dump-ios.sh --dry-run` 都会 `解压后找不到 …` 并 exit 1。README 宣称支持 `--dry-run`。
- 修复：`if [ "$DRY" = 0 ]; then [ -d "$APP" ] || { …; exit 1; }; fi`，dry-run 只在 `[ -f "$IPA" ]` 后打印命令即可。
- 这条和 (a)(b) 一起是 **L0/L1**、不用真机、不碰产品代码，适合本轮顺手修。

### 5.3 其它小项
- `strings.txt` 里没有中文字符（`strings -a` 默认只出 ASCII）；这不是缺产物。若要看中文，用 lproj + `plutil`。
- `otool-ov.txt` 是**双架构重复**（armv7 1–163422；arm64 163423+，类名/方法名重复）。`tools/README.md` 可注明「引用行号请用 armv7 段」；正文已这样约定。
- `tools/README.md` 末句「协议 UUID/命令与 Android 同源（docs/21、docs/22 有对照）」：docs/21/22 是 Android 宏/轮次报告，**没有 iOS 对照**；建议改为引用本 `docs/24`。另外该 README 和 `tools/dump-ios.sh` 尚未 commit——本轮只读，未动。

---

## 6. 「iOS 需要反编译吗」的准确答案

**不需要全量反编译，也没有等价 jadx 的一键工具。**

- iOS 包是编译后的 Mach-O（本例为 ObjC 的双架构 fat：armv7+arm64）。`jadx` 只吃 dex，iOS 无对应「一键还原可读源码」产物。
- 做**交互/文案/能力对照**用现有 dump 就够：`strings`（方法名/sel 名）、`otool -ov`（类/方法/property/ivar 名，本包 461 个类、196 个 ZW/HJ 业务类）、`Info.plist`、nib 名、`lproj` 文案。
- 要核对**精确字节布局/命令码/调用链**（如「`writeGunConfigIndex:` 写哪个 UUID、写几个字节」）时，用 Ghidra 打开主二进制，对**单个方法**看伪代码/汇编（也可 Hopper/IDA），产物放 `re/ios/ghidra/`（脚本不下载 Ghidra）。不是全量反编译，只做定点方法。
- 本次审查**只用 strings/otool-ov/lproj/Info.plist，没有用 Ghidra**：所以 F1/F2 这类「写哪个 UUID」的结论标中/弱，必须要么 Ghidra 要么真机 A/B 后才能改代码。
- 规范上 iOS 是**参考**；协议的**唯一基准仍是 `re/android/jadx/sources/`**（AGENTS §2.1）。iOS 与 Android 不一致时，以 Android 为准；除非有明确证据表示 iOS 更新（如 0x2010 写）才走验证流程。

---

## 7. 建议三档清单

### 本轮修（不需要真机；低成本）
1. **tools**：修 `objc-classes.txt`（改基于 `otool-ov` 生成 App 类表 / 或改名 + 说明）、`nib-classes.txt`（`ls -1d`/`find -maxdepth 1`，期待 40 行）、`--dry-run` 干净 clone 的 `[ -d "$APP" ]`（`tools/dump-ios.sh:37`）；补 README：中文文案在 lproj/Localizable、双架构行号约定、ghidra 未生成、docs/24 引用。
2. **文案**：`EditorConfigPanel.ets:455-462` 用 iOS 的完整防失灵建议清单（去重复「跳跃」）；`EditorPage.ets:1558` 保存到本地后追加「别忘了保存到设备外才会写入键盘」；`PresetPage` 词汇统一「推荐配置 / 我的配置」。
3. **F4 比例提醒**：`PresetPage.confirmApply` 里比较 `meta.ratio` vs `currentRatio()`，确认框多一行提示（不阻断）——纯 UI/比较，无协议变更。
4. **F3 添加按钮**：详情加「添加到我的配置」（复用现有保存到本地链路）——如果本轮排得下；排不下放下轮。
5. 文档：`docs/24` 已写；`HANDOFF`/`docs/23` 的已知边界可链接本文。**（审查员未改其它文件，留 Lead 处理）**

### 下轮做（要真机 / A-B）
1. **F1**：`writeXiaoyaoRecoilIndex` + DevicePage「设为当前档」+ 读回确认 + 「当前使用：配置 N」文案。先在小规模真机验证（可恢复）。
2. **F2**：Ghidra 反汇编 `TSCONFIG_CURRENT_INDEX`/`changeHidConfigIndex` 或真机 A/B 确认 `0x2001` 的「当前索引」语义；确认前不写。
3. **F5**：HelpPage 内置 K3 连接引导（分步）；SettingsPage 教程先本地后外链。
4. **F8（可选）**：内置 1–2 条官方宏模板（纯静态，无需联网）；二维码分享（本地生成）；F6 的其它文案。
5. iOS-only 协议面：只用 Ghidra 做「是否 K3 支持」的调研，不默认实现。

### 不做
- **OAD 固件写入**（高危；`DevicePage.ets:922-934` 已只读说明；AGENTS §2.3）。
- **0x2001 猜测性写入 / 0x2010 未验证就上**。
- **iOS 5 档防失灵 + 延迟（模式1–4）**：Android K3 只有 3 态，幽眼/旧协议专属。
- **iOS 的鼠标指针/辅助触控/发包间隔/音频/随机点击/工作间隔/flash log**（Android 无、K3 未证）。
- **iOS 的摇杆 FPS 开镜减速、鼠标 FPS 半径/回中延迟/速度 0.25**（Android K3 无对应）。
- **游戏启动 scheme**（iOS 自身也没有）；**账号/登录/公告板/云配置**（离线定位）。
- **全量 en/th 多语言**（成本高、需求不明；本轮不做）。

---

## 8. 复现命令（供复核）

```bash
# iOS UUID / TSCONFIG 名
grep -nE '0000(2001|2102|2103|2010|2011|2100)-' re/ios/dump/strings.txt
grep -nE 'TSCONFIG_' re/ios/dump/strings.txt | head
# iOS 压枪档写入方法（armv7 段）
grep -nE 'name    .* (writeGunConfigIndex:|queryGunConfigIndex|writeGunConfig:value:|switchReportMode|writeDeviceWorkInterval:)' re/ios/dump/otool-ov.txt
# 鸿蒙：0x2010 只读、0x2001 未写
grep -rn 'RECOIL_CUR\|xyRecoilCurChar' entry/src/main/ets
grep -rn 'XyUuid.TRIGGER\|xyTriggerChar' entry/src/main/ets
# 产物失真
nm -a re/ios/payload/Payload/ultraman1.app/ultraman1 | grep 'OBJC_CLASS_' | wc -l      # 166（全是导入符号）
wc -l re/ios/dump/nib-classes.txt                                                          # 43
grep -cE ':$|^objects-|^runtime$' re/ios/dump/nib-classes.txt                               # 13
ls -1d re/ios/payload/Payload/ultraman1.app/Base.lproj/*.nib | wc -l                      # 40
# 类名（从 otool-ov）
grep -E '^        name           ' re/ios/dump/otool-ov.txt | awk '{print $2}' | sort -u | wc -l   # 461
# 中文文案（en/th 二进制 plist）
python3 - <<'PY'
import plistlib
d=plistlib.load(open('re/ios/dump/lproj/th.lproj/Localizable.strings','rb'))
for k in d:
    if '配置' in k or '分辨率' in k or '防失灵' in k: print(k)
PY
```

**未核实 / 局限**：0x2010 写入的字节数/写后是否需 0x2011、0x2001 的语义、`switchReportMode`、iOS-only 协议方法对 K3 的适用性，均**未用 Ghidra/真机证实**；本文的「iOS 有」只到方法名/UUID 属性名/文案级别。所有真机验证建议放「下轮」。
