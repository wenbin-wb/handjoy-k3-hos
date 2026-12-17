# 29 · iOS 4.4.35 的 K5（幽眼）能力与精确负载

- 日期：2026-12-17（Asia/Singapore）
- 作者：只读调研子代理 r8-ios。**只新建本文件**；未改代码/其它 docs；未 commit/push；未连设备。
- 范围：iOS 4.4.35（`ultraman1.app`，armv7 slice）里所有 **K5（幽眼）** 相关的 USB/MFi 能力：命令号、精确负载字节、读回格式、UI 文案、固件门槛、默认/范围。
- 基线：`re/ios/dump/otool-ov.txt` 的 **armv7 段（1–163422 行）**、`re/ios/dump/lproj/`、`re/ios/payload/Payload/ultraman1.app/ultraman1`（fat armv7+arm64）；Android 对照 = `re/android/jadx/sources/z1/*.java` 与 `docs/28-youyan-usb-android-baseline.md`（本文成稿时已存在）。
- 方法：`otool-ov` 取 `imp`（Thumb 位清 0）→ Capstone 定点反汇编 → 解码 `__cfstring` 字面量、lproj；**未用 Ghidra，未真机验证**。
- 记号：`otool-ov:NN` = `re/ios/dump/otool-ov.txt` 行号（armv7 段）；地址 = armv7 指令地址。置信度 **中** = 指令级证据可互证（命令常量 + `strb/strh` + `dataWithBytes:length:` → `sendPackData:`）；**弱** = 只有字段/调用名或未解析完的部分。**任何「未证」都不要当已证。**

---

## 0. 结论先行

1. **K5 的全部能力在 `ZWMfiController`，走 USB/MFi 的 E3E3 帧**（`sendPackData:` → `EADSessionController writeData:`），与 Android z1 的 USB 是同一通道；**不是 BLE**。帧格式：`E3 E3 <len u16 LE> <总长> <cmd1> <cmd2> <data…>`，`总长 = data 长度 + 6`；`sendPackData:` 之前拼头（`0x2504e2` 起；docs/26 §5.1）。`parseCommand:` 里 `bytes[4]=cmd1, bytes[5]=cmd2`，**读回值一律从 `bytes[6]` 开始**（0x25293e `ldrb r3,[r0,#4]`、0x252984 `ldrb r3,[r6,#5]`）。
2. **本轮新解出 / 需要 Lead 核对的关键结论**：
   - **K5 压枪写入不是 Android 那种 4 字节**：`writeK5GunConfig:…` 发 **8 字节** `01 11 <idx> <gundownSwitch> <multiShootSwitch> <g0> <g1> <g2>`（详见 §2.6）；`writeK5AdvanceGunConfig:…` 同形，arg2 是一次性 3 值数组。两者最后都会再发一条 **`writeK5GunMode:` = `01 1a <v>`**（`writeK5GunConfig:data:` / `writeK5GunConfig2:data:` 尾部）。
   - **`writeAudioEq:` 的 26B 模板确认为 `E3 E3 1A 00 04 72` + 20 字节**：前 5 字节 = 5 个 EQ 值（`intValue` 低 8 位），**后 15 字节 = 0**。**不是 5×u32**（与 docs/26 的「5×u32」措辞相反，以本节为准）。
   - **读回格式**（K5 关键）：
     - `01 05` → `data[6]` 1 字节（K5 还要 `decodeDeviceWorkInterval:`）；`01 06` → `data[6]` 1 字节（K5 `decodeMouseWorkInterval:`）。
     - `01 07` → `data[6]`；`01 08` → **`data[6..8]` 3 字节 LE24**（`b6 | b7<<8 | b8<<16`）。
     - `01 19` → `data[6]=X, data[7]=Y`（键 `x`/`y` → `randomDeltaDic`）。
     - `02 49` → `data[6]=deviceType`。
     - `04 73` → `data[6..10]` **5 个 EQ 值**；`04 76` → `data[6]=audioSwitch`。
     - `01 15` → `data[6]=idx`，`data[7]=gundownSwitch`，`data[8]=multiShootSwitch`，`data[9..11]=gundownValue[0..2]`。
   - **`queryGunConfig`（不是 BTDevice.readK5GunConfig）才是发读请求的**：K5 时连发 4 帧 `01 15 00`、`01 15 01`、`01 15 02`、`01 15 03`（0x251e7a–0x251ed4 循环 fp<4）；非 K5 只发 `01 15`（0x251ed8）。BTDevice 的 `readK5GunConfig`/`readK5GunConfig2` 只是从 `sharedManager getK5GunConfig` 拿缓存（0x6bb5a / 0x6be02）。
   - **`writeK5CodShoot:` 按固件选包**：`fmVersion` 与 `"30.8.1"` 比较，`< 30.8.1` → `writeK5CodDataOld:`（`01 21` + 56B），否则 `writeK5CodData:`（先 `01 21` + 148B = 150B，再用 `replaceBytesInRange:withBytes:length:`（withBytes=NULL,length=0）**删掉** 1 字节 @0x4b 与 1 字节 @0x94，最终 data 长 148B；见 §2.6）。两者都在 ZWMfiController。
3. **UI/门槛**：`isK5` = `deviceType==2 || deviceType==3`（0x2503ec：`cmp #2` → 1；否则 `deviceType-3` → `clz>>5`），`isK5NewProtocol` = `deviceType==3`（0x250420）。K5 滑杆（K5 分支才设置）在 `senceSendPackageAction` / `mouseSendPackageAction`：**视角 1..10 step 1；鼠标 1..99 step 1**。K5 编码：`encodeDeviceWorkInterval: x → 22−2x`，`encodeMouseWorkInterval: x → 100−x`；decode 为其逆（§2.2）。
4. **「随机点击范围」的固件门槛 8.11.289 只在非 K5 分支**（0x128c9a–0x128ce8，`versionCompareFirst:andVersionSecond:` vs `0x305b7c` = `"8.11.289"`，HUD `0x305b8c` = `"固件版本不能低于8.11.289"`）。**K5 分支在 0x128a30 直接 `performSegueWithIdentifier:@"segid17"`**，segid17 → storyboard `UIViewController-5eO-KQ-cni` → 类 **`ZWModeTypeSettingsViewController`**（viewDidLoad 文案「兼容模式A–F」）。→ K5 的「随机点击范围」入口是另一套 UI（兼容模式）——与 X/Y 双滑杆不是同一界面；**是否用 `01 18` 仍待证（弱）**。
5. **音频/EQ/音量/亮度/显示模式/设备日志 = K5 专属 UI**（docs/26 §0.3 已证 isK5 分支；`viewDidLoad` 非 K5 分支隐藏 `volContentView`/`audioContentView`/`brightnessContentView`/`modeTypeContentView`/`shootPressSettingModeContentView`/`deviceLogButton`，随机点击范围 label 反而显示）。**亮度/显示模式只有 BTDevice 本地 setter（`saveBrightness:`→`setBrightness:`，`saveDisplayMode:`→`setDisplayMode:`），没有找到任何下行写命令**。
6. **K5 宏 = 10 个**（`HJKeyMacroView.strings:14-15`「按键宏最多支持设置5个(幽眼10个)…」「幽眼若要将鼠标键设置成按键宏，需升级固件到8.11.821或以上版本」）。
7. 实现优先级见 §5，真机验证清单见 §6；未证点见 §8。

---

## 1. K5 能力总表

> 「读」都是先发一条读请求（也走 `sendPackData:`，即也是一次写）；响应按 §0 的 `data[6]` 起规则解析。
> 「应/读」列里已注明返回格式的，是**本轮在 `parseCommand:` 里确认**的偏移。

| # | 功能 / 玩家文案 | iOS 方法（otool-ov 行 → imp→地址） | 写 payload（不含 E3E3 头） | 读请求与返回 | 门槛 / 备注 | 置信度 |
|---|---|---|---|---|---|---|
| W1 | 视角发包间隔（`视角发包间隔: %d`） | `writeDeviceWorkInterval:` 132486→0x2519a4；`readDeviceWorkInterval` 132489→0x251a2e；`encodeDeviceWorkInterval:` 132474→0x251984；`decode…` 132477→0x25198c | `01 03 <v>`（3B）。K5：`v = 22 − 2·x`（0x251984 `movs r0,#0x16; sub r0,r0,r2,lsl #1`） | 读 `01 05`（2B）；回 `data[6]` 1B；K5 再 `decode`：`(22−b + (b>>31)) >>1` | K5 滑杆 1..10 step1（0x127b7a–0x127bb4 `setStep:1` `setMinSliderValue:1` `setMaxSliderValue:10`）。警告「警告：发包间隔调整到15以下，可能会导致部分游戏被封号。」。写后 `self.deviceWorkInterval` 存的是**编码后**的 v（0x251a28）。平台无 Android 等价 | 中 |
| W2 | 鼠标指针发包间隔（`鼠标指针发包间隔: %d`） | `writeMouseWorkInterval:` 132492→0x251a86；`readMouseWorkInterval` 132495→0x251b10；`encodeMouseWorkInterval:` 132480→0x251998；`decode…` 132483→0x25199e | `01 04 <v>`；K5 `v = 100 − x` | 读 `01 06`；回 `data[6]`；K5 `decode = 100 − b` | K5 滑杆 1..99 step1（0x12856a–0x1285a2：`setStep:1` `setMinSliderValue:1` `setMaxSliderValue:0x63`） | 中 |
| W3 | 音量（nib「音量」） | `writeAudioVolume:` 132528→0x252042 | `04 71 <v>`（3B，`strb` 低 8 位） | **没有 readAudioVolume 方法**（方法表无） | K5 专属 UI；**范围/默认未证**（未在 UI 代码找到明确 min/max） | 中 |
| W4 | EQ（nib「平滑」等） | `writeAudioEq:` 132531→0x25209e；`readAudioEq` 132525→0x251fea | **26B 裸帧**（不走 sendPackData，直接 `EADSessionController writeData:`）：`E3 E3 1A 00 04 72` + 20B（前 5B=5 个 EQ 值，各 intValue 低 8 位；后 15B=0）。数组 count 必须==5，否则函数直接返回不发送（0x2520dc `cmp r0,#5`） | 读 `04 73`；回 `data[6..10]` 5 个值（0x252be8/2c6a/2ccc/2d36/2d96 连续 5 个 `ldrb [fp,#6..a]`，经 `%x`+`input0x16String:`+`numberWithInt:`） | 模板地址 0x2fbf48（26B：`e3 e3 1a 00 04 72` + 20×00） | 中 |
| W5 | 音效开关（nib「外放」） | `writeAudioSwitch:` 132555→0x25251c；`readAudioSwitch` 132549→0x25246c | `04 75 <v>`（3B） | 读 `04 76`；回 `data[6]`（0x253518 起） | v 0/1 语义**未证**（只知 `strb` 原值，`self.audioSwitch` 存 int） | 中 |
| W6 | 随机点击范围（`随机点击范围: (%d, %d)`） | `writeRandomDelta:` 132534→0x2521f0；`readRandomDelta` 132537→0x2522d8；BTDevice `setRandomClickRange:` 26962→0x6a372 | `01 18 X Y 00 00`（6B；0x25221a `strh 0x1801`，X/Y 为 intValue 低 8 位） | 读 `01 19`；回 `data[6]=X, data[7]=Y`（0x253cb8 起），写 `randomDeltaDic`（self+0x30，键 `x`/`y`） | K5 走 segue `segid17` → 兼容模式页；非 K5 需 `fmVersion ≥ 8.11.289` 才进 `DoubleSliderAlertView`（0x128c9a–0x128ce8；提示文案 0x305b8c）。范围/默认**未证** | 中（写/读）/ 弱（K5 UI 语义） |
| W7 | 方向随机（无直接中文 key；设置页文案「中心点随机范围」等） | `writeDirectionRandom:` 132558→0x25257a；`readDirectionRandom` 132546→0x252414 | **16B**：`01 1c <b2> 00 00 00 <b6>…<b15>`（详见 §2.4；b2 由 4 个 bool 经 `%d%d%d%d`→`DHBinToHex:`→intValue；b3-5=0；b6..b15 取 10 个 `direct_*` key 的 intValue 低 8 位） | 读 `01 1d`（2B）；回包走 `DHhexToBin:`/`substringWithRange:`（0x253dea 起），**逐字段布局未证** | 键名（cfstring）：`direct_up_down_asymmetric` etc.，见 §3.3；`k5ClickSettings` getter 提供默认字典 | 中（写）/ 弱（读） |
| W8 | 辅助触控开关（iOS 鼠标指针） | `writeAssistiveTouchSwitch:` 132504→0x251c20；`readAssistiveTouchSwitch` 132507→0x251c86 | `01 13 <v>`（3B） | 读 `01 07`；回 `data[6]` → `self.assistiveTouchState`（self+0xc） | 0/1 语义未证；iOS 系统特性，鸿蒙无对应；**K5 也显示**（K5 分支未隐藏） | 中 |
| W9 | 鼠标回中延迟（`出边界回中心延迟(毫秒)`） | `writeMouseViewResetTime:` 132510→0x251cde；`readMouseViewResetTime` 132513→0x251dcc | 唯一自拼 **10 字节裸帧**：`E3 E3 0A 00 01 14 <u32 LE>`（0x251cde 起，不走 sendPackData） | 读 `01 08`；回 **`data[6..8]` 3 字节 LE24**（0x253ba2 起：`b6 | b7<<8 | b8<<16` → self+0x10） | `HJMouseFPSView.strings:19`「固件需升级到8.8.199或以上版本该设置才生效」；文案行 :31。范围/默认未证。 | 中 |
| W10 | K5 压枪 普通写 | `writeK5GunConfig:gundownValue:gundownSwitch:multiShootSwitch:` 132456→0x250700 | `01 11 <idx> <gundownSwitch> <multiShootSwitch> <g0> <g1> <g2>`（8B） | 读：`queryGunConfig` 0x251e24 发 `01 15 idx`×4；回 `data[6]=idx, [7]=gundownSwitch, [8]=multiShootSwitch, [9..11]=g0..g2` | 参数类型 `v24@0:4i8i12i16i20`（4 个 int）。先改 `_k5GunConfig[idx]` 缓存。 | 中 |
| W11 | K5 压枪 高级写 | `writeK5AdvanceGunConfig:gundownValue:gundownSwitch:multiShootSwitch:` 132462→0x250b8c | 同 8B 形状，arg2=3 值数组 → `<g0..g2>` | 同上 | `v24@0:4i8@12i16i20`（arg2 是对象）。BTDevice `writeK5GunConfig2:data:`（26986→0x6bBAC）用 `standPower/squatPower/liePower/shootPressSwitchState/continueClickSwitchState` 组装后调它。 | 中 |
| W12 | K5 辅助射击模式 | `writeK5GunMode:` 132543→0x2523b8 | `01 1a <v>`（3B，0x2523d8 `strh 0x1a01`） | 无读请求方法；状态 `BTDevice.shootPressSettingMode` | 由 `writeK5GunConfig:data:` / `writeK5GunConfig2:data:` 结尾自动带发；UI 文案「模式1..4」「延迟时间(x10毫秒)」（HJKeyPressView / HJKeyTwoPointView / HJKeyNormalView）；「模式3、模式4和延迟时间仅对幽眼(固件8.10.0以上版本)有效…」。取值范围**未证**（很可能是 0..3） | 中（payload）/ 弱（取值） |
| W13 | K5 COD 数据（新） | `writeK5CodData:` 132582→0x2550d8 | 先 `01 21` + **148B**（`dataWithBytes:length:2` + `appendData:length:0x94` → 150B）；再 `replaceBytesInRange:{0x4b,1}`、`{0x94,1}` 且 withBytes=NULL/length=0 → **各删 1 字节**，最终 **148B**（含 `01 21`；cmd 后 146B）；然后 sendPackData（0x255736–0x2557ea） | 无读；响应无解析（写后无 ACK） | 入参 dict 的键：`guns`、`gunSelectedIdx`；gun 元素键：`dataH`、`dataV`、`zoomH`、`zoomV`、`t`、`v`、`v2`、`v3`。**148B 内部结构未逐字段解析（弱）** | 中（cmd/长度）/ 弱（内部布局） |
| W14 | K5 COD 数据（旧） | `writeK5CodDataOld:` 132585→0x25583c | `01 21` + **56B**（0x255ec4–0x255f22） | 同上 | `writeK5CodShoot:` 按 `fmVersion < "30.8.1"` 选本包；否则 W13 | 中（cmd/长度）/ 弱（内部） |
| W15 | 设备日志 / flash log | `readFlashLog` 132552→0x2524c4（读 `02 51`） | — | `02 51` → 回包走 `flashLogContent`/`flashLogLength`（0x2538f0 起；`stringByAppendingFormat:` 累加）。另 0x2537d4 的 `02 52` 分支可见 `dataWithBytes:length:` + `sendPackData:`，疑似「取到长度后再请求后续段」**（弱，未完全确认）** | `requestFlashLog` 在 ZWGameControllerManager（137117/137120 附近；见 docs/26）；`flashLogLength`/`flashLogContent` 属性 | 中（02 51 请求）/ 弱（分片协议） |
| W16 | 读设备类型 | `readDeviceType` 132540→0x252330 | 裸 6 字节 `E3 E3 06 00 02 49`（0x252330起，直接 writeData） | `02 49` → 回 `data[6]` → `setDeviceType:`（0x252ac2） | Android 无 | 中 |
| W17 | 读主固件/设备状态 | `queryDeviceStatus` 132468→0x2518d4 | `02 50`（2B，sendPackData） | 回包 → `deviceInfoModel`/`deviceInfoUpdate`；具体字段到 `parseCommand` 的 0x253570 分支（未逐字段） | = Android `ajy` MainVersion(2,80) | 中 |
| W18 | 读 updater 版本 | `queryUpdaterStatus` 132471→0x25192c | `03 55`（2B） | 回包 → `upgradeCallback:` 分支（0x252b3c）；未逐字段 | = Android `ake` (3,85) | 中 |
| W19 | 亮度 / 显示模式 | BTDevice `saveBrightness:` 27013→imp 0x6c1c3（→0x6c1c2）；`saveDisplayMode:` 27016→imp 0x6c1d3（→0x6c1d2）（只 set 属性） | **无已证下行命令** | 无 | K5 专属 UI（非 K5 隐藏） | 弱 |
| W20 | 设备信息 / deviceId | `getDeviceInfo` 132435→0x2501f0；`getDeviceId` 132444→0x25043e；`isUsbDevice:` 132447→0x25048e | —（本地 getter） | — | `getDeviceId`：deviceType==1 → `com.handjoy.usb_hid`（0x30c4dc）；其它 → `com.handjoy.ecm_k5`（0x30c50c）（0x25043e–0x25048c）。`isUsbDevice:` 比较 `com.handjoy.usb_hid` 或 `ecm_k5` | 中 |
| W21 | 宏上限 10 | UI 文案（不涉及新 cmd） | — | — | `HJKeyMacroView.strings:14-15`：功能最多 5 个，**幽眼 10 个**；非幽眼不支持把宏设成鼠标键；幽眼要这样做需固件 ≥ 8.11.821 | 中（文案） |
| W22 | 其他 K5 附属 | `k5ClickSettings` 26965→0x6a4e8；`k5ClickSettingsOption:` 26977→0x6a998；`saveK5ClickSettings:` 26968→0x6a832；`saveK5ClickSettingsAtOption:` 26971→0x6a88a；`saveDefaultClickMode` 26974→0x6a8c8；`writeK5CodShoot:` 26992→0x6be54 | `saveK5ClickSettings:` → sharedManager `writeDirectionRandom:`（即 W7）；`saveK5ClickSettingsAtOption:` 取 option 后转 `saveK5ClickSettings:`；`saveDefaultClickMode` 仅在 `isK5` 时 `click= k5ClickSettings["click"]`→`saveK5ClickSettingsAtOption:0`（且仅 click≤4 时），再 sleep | — | `k5ClickSettings` 是一大字典（`direct_*` + UI 文案键），带默认值（未逐项提取）；`k5ClickSettingsOption:` 按 option 0..3 生成四种预设字典（tbb 跳 4 路） | 中（关系）/ 弱（默认值） |

**未列进表但相关、已判非 K5 的**：`writeHidtouchconfig:configData:withCharacteristic:`（132183，BLE，带 characteristic）、`writeHidGunConfig:gunConfigData:withCharacteristic:`（132186，BLE）、`changeHidConfigIndex:device:withCharacteristic:`（132189，BLE）→ 在 `ZWReqController`（BLE 侧），本轮没有看到 K5 路径引用；`switchHidMode`/`switchReportMode`（`01 02 <v>`）= 2541 芯片通道（docs/26 §2.7），不是 K5。`writeHidConfig:fmVersion:`（132465→0x250dd4）是一大段 `01 10/01 12/…` 的通用 HID 配置（0x2516d2 有 `0x1201`），是否 K5 用**未证**、不是 K5 专属。

---

## 2. 逐项负载细节（精确字节）

### 2.1 统一帧与发送入口

- 帧：`E3 E3 <len u16 LE> <totalLen> <cmd1> <cmd2> <data…>`；`sendPackData:` 在 0x2504e2–0x250594 拼头（docs/26 §5.1）。
- `parseCommand:` 的入口（0x2528d4）：`data.bytes` 的 `[4]`=cmd1、`[5]`=cmd2（`0x25293e`/`0x252984`），然后 `cmd1` switch：`cmd1−1 ∈ {0,1,2,3}`（0x2529ac–0x2529b2，TBH 表），进一步 `cmd2` switch（TBH）。分支目标（本轮实际算表）：
  - `cmd1=1, cmd2=1→0x2529e4；5→0x253a4e；6→0x253ad2；7→0x253b6e；8→0x253ba2`（其余默认）。
  - `cmd1=1, cmd2=0x15→0x252e60；0x17→0x253c84；0x19→0x253cb8；0x1d→0x253dea`（对 `{0x15..0x1d}` 的 switch）。
  - `cmd1=2, cmd2=0x49→0x252ac2；0x50→0x253570；0x51→0x2537d4；0x52→0x2538f0`。
  - `cmd1=3`→0x252b3c；`cmd1=4`→0x252bc4，其中 `cmd2==0x76→0x253518`，`cmd2==0x73`→0x252bd0 起。
- `cmd1=1, cmd2=0x15` 的回包：`data[6]`=idx（0..3，>3 丢弃），`data[7]`=`gundownSwitch`，`data[8]`=`multiShootSwitch`，`data[9]`=`g0`，`data[10]`=`g1`，`data[11]`=`g2`。代码：`0x252e7a ldrb r3,[fp,#6]`；`0x253018 ldrb r3,[fp,#7]`；`0x25307a ldrb r3,[r5,#8]`；`0x252ec2 ldrb r3,[fp,#9]`；`0x252f2e ldrb r3,[fp,#10]`；`0x252f80 ldrb r3,[fp,#11]`；字典键 `gundownValue`(0x30075c)/`gundownSwitch`(0x30076c)/`multiShootSwitch`(0x30077c) 在 0x252ed8/0x253000/0x25305e 载入。

### 2.2 工作间隔（W1/W2）

- `writeDeviceWorkInterval:`（0x2519a4）：若 `isK5` → 调 `encodeDeviceWorkInterval:`：**`v = 22 − 2·x`**（0x251984 `movs r0,#0x16; sub.w r0,r0,r2,lsl #1`）。然后 `strh 0x0301`（`01 03`）+ `strb v`，3 字节，`sendPackData:`；**写后 `self.deviceWorkInterval` 存编码后的 v**（0x251a28）。
- `decodeDeviceWorkInterval:`（0x25198c）：`(22 − x + (x>>31)) >> 1` → 近似 `floor((22−x)/2)`（带符号四舍五入写法）。
- `writeMouseWorkInterval:`：`v = 100 − x`（0x251998 `rsb r0,r2,#0x64`）；读 `01 06` 回第 6 字节；`decodeMouseWorkInterval:` 同式 `100 − x`。
- **读回**：`cmd1=1, cmd2=5` 分支 0x253a4e：`ldrb r3,[fp,#6]` → `stringWithFormat:` → `intValue` →（if isK5）`decodeDeviceWorkInterval:` → `str r2,[self,#4]`；然后 `sharedManager deviceInfoUpdate`。`cmd2=6` 分支 0x253ad2 同型 → self+8。
- UI：`senceSendPackageAction:`（0x127a9e）K5 分支：`setStep:1`、`setMinSliderValue:1`、`setMaxSliderValue:10`；`mouseSendPackageAction:`（0x12848c）K5：`1/1/0x63`。文案 key：`视角发包间隔: %d`、`鼠标指针发包间隔: %d`、`警告：发包间隔调整到15以下，可能会导致部分游戏被封号。`；另有 key「间隔小于12，可能会被部分游戏检测为外挂，是否继续设置？」。

### 2.3 音频（W3–W5）

- **音量** `writeAudioVolume:`（0x252042）：`strh 0x7104` → 字节 `04 71`，`strb r2` → `04 71 <v>`（3B）。无读方法。
- **EQ** `writeAudioEq:`（0x25209e）：`count==5` 才继续；从 0x2fbf48 拷 26B 模板到栈（`vld1`）：`e3 e3 1a 00 04 72 00 00 00 …`（26B）。然后循环 r4=0..0x13：i<5 时取 `arr[i].intValue` 低字节写 `sp+6+i`；i≥5 写 0。填完 `[EADSessionController sharedController] writeData:` —— **不经 `sendPackData:`**（自带头）。所以负载 = `04 72` + 5 个值 + 15 个 0（**不是 5×u32**）。
- **EQ 读** `readAudioEq`（0x251fea）：`strh 0x7304` → `04 73`。响应 0x252bd0 起：读 `data[6]`,`[7]`,`[8]`,`[9]`,`[0xa]` 共 5 个（`ldrb` 在 0x252be8, 0x252c6a, 0x252ccc, 0x252d36, 0x252d96），每个经 `stringWithFormat:@"%x"` → `input0x16String:` → `numberWithInt:`。
- **开关** `writeAudioSwitch:`（0x25251c）：`04 75 <v>`，并 `self.audioSwitch`(self+0x3c)=v。`readAudioSwitch`（0x25246c）：`04 76`；响应在 0x253518：`ldrb [fp,#6]`。
- K5 分支不会隐藏 `audioContentView`/`volContentView`（非 K5 隐藏，docs/26 §2.3）。nib 文案：「音量」「外放」「平滑」。

### 2.4 随机点击范围 / 方向随机（W6/W7）

- `writeRandomDelta:`（0x2521f0）：`01 18 X Y 00 00`（6B）。读 `01 19`。响应 0x253cb8：`data[6]`→X（sp+0x68），`data[7]`→Y（r6）；两值 `numberWithInt:` 后字典键 `x`（0x2fef8c）/`y`（0x2fef9c）→ `randomDeltaDic`（self+0x30）。
- `saveK5ClickSettings:`（BTDevice 0x6a832）其实调 `sharedManager writeDirectionRandom:` —— 即 K5 的「点击设置」= 方向随机字典（W7）。
- `writeDirectionRandom:`（0x25257a）**16 字节**，起始 `strh 0x1c01`（`01 1c`）在 sp+0x34，`dataWithBytes:length:0x10` 在 0x25286a。布局：
  - `[0..1]` = `01 1c`
  - `[2]` = `strb`（0x2526ac 处之前：`0` + 4 个布尔 → `stringWithFormat:@"%d%d%d%d"`（0x30c51c）→ `DHBinToHex:` → `intValue` → 写 sp+0x36）。4 个位来自键 `direct_up_down_asymmetric`（0x30172c）、`direct_up_no_bounce`（0x30171c）、`direct_auto_bounce`（0x30170c）且第一位为常量 0（`movs r3,#0`）。**位序未逐一确认 → 弱**。
  - `[3..5]` = 0（`strh sl`@sp+0x37 + `strb sl`@sp+0x39，sl=0）
  - `[6]` = `direct_center_range`（0x30173c）intValue 低 8 位
  - `[7]` = `direct_pos_range`（0x30174c）
  - `[8]` = `direct_bounce_interval`（0x30175c）
  - `[9]` = `direct_bounce_range`（0x30176c）
  - `[10]` = `direct_range_range`（0x30177c）
  - `[11]` = `direct_pos_asymmetric`（0x30178c）
  - `[12]` = `direct_max_speed`（0x30179c）
  - `[13]` = `direct_rand_start_speed`（0x3017ac）
  - `[14]` = `mouse_center_range`（0x3017bc）
  - `[15]` = `click_range`（0x3017cc）
  - 以上均为 `objectForKeyedSubscript:` → `intValue` → `strb`（低 8 位）。顺序按写 sp 偏移（0x3a..0x43）自低到高。
- `readDirectionRandom`（0x252414）：`strh 0x1d01` → 读 `01 1d`。响应 0x253dea：`DHhexToBin:` / `substringWithRange:` / `numberWithInt:` —— 具体字节映射**未证**（弱）。
- `setRandomClickRange:`（BTDevice 0x6a372）→ `sharedManager setRandomDelta:` → `writeRandomDelta:`（docs/26 §2.4）。`randomClickRangeAction:` 的 K5 分支只 `performSegueWithIdentifier:@"segid17"`（0x128a30–0x128a54），segid17→`ZWModeTypeSettingsViewController`（「兼容模式A..F」）；非 K5 走 `DoubleSliderAlertView` 且有 `8.11.289` 门槛。

### 2.5 辅助触控 / 回中延迟（W8/W9）

- `writeAssistiveTouchSwitch:`（0x251c20）：`01 13 <v>`；`readAssistiveTouchSwitch`（0x251c86）：`01 07`；响应 0x253b6e：`ldrb [fp,#6]` 存 `self+0xc`（`assistiveTouchState`）。
- `writeMouseViewResetTime:`（0x251cde）：**10B 裸帧** `E3 E3 0A 00 01 14 <u32 LE>`（`strh 0x1401`@sp+4，`str 0xe3e3`、长度 0x0a）→ `[EADSessionController writeData:]`。`readMouseViewResetTime`（0x251dcc）：`01 08`；响应 0x253ba2：`b6 | b7<<8 | b8<<16`（3 字节 LE24）→ `self+0x10`。
- 文案：`HJMouseFPSView.strings:31`「出边界回中心延迟(毫秒)」；:19「固件需升级到8.8.199或以上版本该设置才生效。」

### 2.6 K5 压枪（W10–W12）

**写 payload 总表（本轮从指令重解）**

| 方法 | payload | 说明 |
|---|---|---|
| `writeK5GunConfig:gundownValue:gundownSwitch:multiShootSwitch:` -> 0x250700 | `01 11 idx gs ms g0 g1 g2`（8B） | 4 int 参数；`g0`=新 `gundownValue`；`g1,g2` 取旧 `_k5GunConfig[idx].gundownValue[1..2]`；随后 `_k5GunConfig[idx]` 更新为 `{gundownValue:[g0,g1,g2],gundownSwitch:gs,multiShootSwitch:ms}`（0x2508…0x250a3e）；`dataWithBytes:length:8` @0x250a02，`sendPackData:` @0x250a38 |
| `sendGunPackData:gundownSwitch:multiShootSwitch:gundownValueArr:` -> 0x250a6a | `01 11 <arg1> gs ms g0 g1 g2` | 内部公共发包：`arg1`=r2（index）、r3=gs、[sp]=ms、[sp+4]=数组 (取 [0..2].intValue)。0x250a9e–0x250b14 的 8 个 `strb`。**无单独调用方**（被 W11 调） |
| `writeK5AdvanceGunConfig:gundownValue:gundownSwitch:multiShootSwitch:` -> 0x250b8c | 同 8B 形状 | arg2 是数组；最后 0x250d76–0x250d86 调 `sendGunPackData:…`（无需再手动拼）；0x250c60 附近先 `replaceObjectAtIndex:` 写 `_k5GunConfig[idx]` |
| `writeK5GunMode:` -> 0x2523b8 | `01 1a <v>`（3B） | 0x2523d8 `strh 0x1a01` + `strb r2` @0x2523d4；sendPackData @0x252406 |
| `writeK5CodData:` -> 0x2550d8 | 先 150B，删 2 字节 → **148B**（含 `01 21`） | `dataWithBytes:length:2`（`strh 0x2101` @0x25575c），`appendData:`（`dataWithBytes:length:0x94` @0x255776，总 150B）；再两次 `replaceBytesInRange`，r3=length=1、`strd r8,r8,[sp]` 且 r8=0（withBytes=NULL,length=0）→ **删除** @0x4b 与 @0x94（0x2557b6/0x2557ca）；`sendPackData:`@0x2557ea |
| `writeK5CodDataOld:` -> 0x25583c | `01 21` + 56B | `strh 0x2101` @0x255ec4，`dataWithBytes:length:0x38` @0x255ee8；循环 `r8<6` 6 组（0x255e9e）；sendPackData @0x255f22 |

**BTDevice 包装层（`data` 参数都是 NSDictionary）**

| BTDevice 方法（otool-ov:26980 段） | 读取的 dict key | 转调 |
|---|---|---|
| `writeK5GunConfig:data:`（26980→0x6ba1a） | `value`(→ gundownValue), `pressSwitch`(→ gundownSwitch), `continueSwitch`(→ multiShootSwitch)（0x30075c/30076c/30077c 复用同一批 cfstring） | `sharedManager writeK5GunConfig:gundownValue:gundownSwitch:multiShootSwitch:`；**随后** `writeK5GunMode:[self shootPressSettingMode]`（0x6bb24–0x6bb46） |
| `writeK5GunConfig2:data:`（26986→0x6bbac） | `standPower`, `squatPower`, `liePower`, `shootPressSwitchState`, `continueClickSwitchState`（0x2ff6dc/2ec/6fc/70c/71c）——本轮反汇编里**只读这 5 个 key**；同区域的 `zw_shoot_remark1..4`、`joySticksConfig`、`dpadsConfig`、`mouseConfig`、`mouseXY`、`combinedKeysConfig` 等 cfstring 存在但本方法未引用（其它方法用，未追） | 数组 `[standPower, squatPower, liePower]` → `writeK5AdvanceGunConfig:gundownValue:gundownSwitch:multiShootSwitch:`（gundownSwitch=shootPressSwitchState，multiShootSwitch=continueClickSwitchState）；**随后** `writeK5GunMode:[self shootPressSettingMode]` |
| `readK5GunConfig`（26983→0x6bb5a） / `readK5GunConfig2`（26989→0x6be02） | — | 都只 `[sharedManager getK5GunConfig]` → 复制缓存；**不发 01 15**（发请求的是 ZWMfiController `queryGunConfig`） |
| `writeK5CodShoot:`（26992→0x6be54） | 调 `sharedManager writeK5CodData:`/`Old`：比较 `fmVersion` 与 `"30.8.1"`（0x30180c），`<` 用 Old | 见 W13/W14 |
| `setShootPressSettingMode:`（26995→0x6bf10） | 存 `shootPressSettingMode` | 供 `writeK5GunMode:` 取值 |
| `queryGunConfig`（ZWMfiController 132516→0x251e24） | — | K5：`01 15 00..03` ×4；非 K5：`01 15` |
| `queryGunConfigIndex`（132519→0x251f34） | — | 估计 `01 17`（本轮未逐字节核；Android ReadGunIndex=1,23=0x17）**弱** |
| `writeGunConfigIndex:`（132522→0x251f8c） | — | 未核（非 K5 gun 写） |

**`01 11` 与 Android GunPacket(1,17) 是不是同一回事？** 命令号一致（1,17），**但负载不同**：Android `ajw` 是 `super(1,17,byte[4])`，由 `DeviceInfoActivity:577` 发 `mConfigs.a[0..3]` 4 字节（docs/28 §…）；iOS 的 8 字节含 `idx(0..3)`、两个开关、3 个力度值，与 Android 的 4 个「力度」值不是同一布局。**判断：同一命令族、(1,17) 压枪语义，但 iOS 有 4 个配置档（配置1..4）与站/蹲/趴 3 值，Android 只有 4 字节数组** → 不能互抄 payload；是否同一固件分支能互认 = **未证**（需真机）。iOS 额外：`01 1a` gun mode、`01 21` COD 数据、`01 15` 逐档读、`writeK5GunConfig2` 的 stand/squat/lie。

### 2.7 flash log / device type / 版本（W15–W18）

- `readFlashLog`（0x2524c4）：`02 51`（2B）。响应：`cmd1=2,cmd2=0x51` → 0x2537d4（可见 `dataWithBytes:length:`/`sendPackData:` 疑似 02 52 请求），`cmd2=0x52` → 0x2538f0（`flashLogContent` / `flashLogLength` / `stringByAppendingFormat:`）。具体分片长度/头部**未完全解析（弱）**。`flashLogLength` 属性 @132702。
- `readDeviceType`（0x252330）：不是 `sendPackData:`，直接 `EADSessionController writeData:` 6B：`E3 E3 06 00 02 49`。响应 0x252ac2：`data[6]` → `setDeviceType:`。
- `queryDeviceStatus`：`02 50`；`queryUpdaterStatus`：`03 55`（与 Android `ajy`/`ake` 同号）。回包解析未逐字段（0x253570 / 0x252b3c）。

### 2.8 亮度/显示模式

- BTDevice `saveBrightness:`（otool-ov:27013，imp 0x6c1c3→0x6c1c2）→ `setBrightness:`；`saveDisplayMode:`（otool-ov:27016，imp 0x6c1d3→0x6c1d2）→ `setDisplayMode:`；另有 `brightness` / `displayMode` 属性。在 ZWMfiController 未发现 `writeBrightness:`/`writeDisplayMode:` 之类方法（方法表 132428–132868 无）。**结论：有 UI+本地属性，无已证下行写命令** → 弱。
- K5 专属（非 K5 隐藏），无需对 K3 做。

---

## 3. UI 文案 / 数值 / 门槛

### 3.1 Localizable（en.lproj 二进制 plist，key 即中文原文）

| key | 值/说明 |
|---|---|
| `视角发包间隔: %d` | 视角滑杆 label |
| `鼠标指针发包间隔: %d` | 鼠标滑杆 label |
| `警告：发包间隔调整到15以下，可能会导致部分游戏被封号。` | 发包间隔警告 |
| `间隔小于12，可能会被部分游戏检测为外挂，是否继续设置？` | 另一条提醒 |
| `随机点击范围: (%d, %d)` | 随机点击范围 label |
| `目前模式3、模式4和延迟时间仅对幽眼(固件8.10.0以上版本)有效。…` | 全文中含「模式1-按下重置【鼠标】…模式4-按下重置【全部】…」 |
| `固件版本不能低于8.11.289` | 非 K5 随机点击范围门槛提示（0x305b8c） |
| `该功能仅适用于IOS13以下的设备，IOS13及以上的设备请查看教程开启鼠标指针。` | 辅助触控/鼠标指针 |
| `幽眼` / `幽眼(升级中)` / `幽眼(未连接)` | 设备名（en 值 D4） |

### 3.2 nib / 本地化 strings（zh-Hans.lproj）

| 文件:行 | 原文 |
|---|---|
| `HJKeyMacroView.strings:14-15` | 「按键宏最多支持设置5个(幽眼10个)，多出的设置无效。」「除幽眼以外的外设，按键宏不支持设置成鼠标按键」「幽眼若要将鼠标键设置成按键宏，需升级固件到8.11.821或以上版本」 |
| `HJMouseFPSView.strings:19` | 「固件需升级到8.8.199或以上版本该设置才生效。…在鼠标移动视角时，如果鼠标移出边界，鼠标会重新回到映射中心点…」 |
| `HJMouseFPSView.strings:31` | 「出边界回中心延迟(毫秒)」 |
| `HJKeyShootPressView.strings:9` | 「辅助射击开关键(全局)」 |
| `HJKeyShootPressView.strings:53-54` | 「辅助射击」 |
| `HJKeyShootPressView.strings:35-36` | 「提供4组不同的力度的配置，在游戏中，可按【Win/Ctrl+1、2、3、4】分别切换到不同配置。」（`KxV-Zi-W9d`） |
| `HJKeyShootPressView.strings` | 「配置1..4」（segmentedControl）、「力度」、「连续点击时间间隔（毫秒）」、「连续点击开关键(全局)」 |
| `HJKeyPressView.strings:35` | 「延迟时间(x10毫秒)」 |
| `HJKeyPressView.strings:6/28/41/44` | segmentTitles 模式1..模式4 |
| `ShootPressTableViewCell.strings:2-3` | 「辅助射击配置」 |
| `HJMouseFPSView.strings`/Localizable | 辅助触控警告（iOS13 以下系统掉帧…） |
| `HJKeyTwoPointView.strings:19` | 「延迟时间(x10毫秒)」 |

### 3.3 高级设置页（`ZWBTDeviceAdvancedSettingsViewController`，otool-ov:80286）K5 数值

- 滑杆（本轮从 action 反汇编确认；0x127a9e / 0x12848c）：
  - 视角发包间隔：**min 1 / max 10 / step 1**（0x127b7a–0x127bb4）
  - 鼠标指针发包间隔：**min 1 / max 99 / step 1**（0x12856a–0x1285a2）
- K5 的 `viewDidLoad` 分支（0x125f3e `isK5`）：K5 才显示音量/EQ/亮度/显示模式/辅助射击模式/设备日志（docs/26 §2.3）；非 K5 分支把这些 `setHidden:1`（0x126238–0x126354）。
- `randomClickRangeAction:`（0x1289bc）：K5 → `performSegueWithIdentifier:@"segid17"` → `ZWModeTypeSettingsViewController`「兼容模式A–F」。非 K5 → `DoubleSliderAlertView`，`fmVersion < 8.11.289` 时 HUD 提示。
- `k5ClickSettings` 的 UI 文案（cfstring，0x3039xx 附近）：`在按下随机移动时不在up方向进行`、`中心点随机范围`、`方向点随机范围`、`长时间按下自动随机移动`、`前后方向range不对称(下方为上方的一半)`、`按下随机移动的间隔`、`按下随机移动的范围`、`半径随机范围`、`左右不对称随机`、`方向键的最大移动速度`、`方向键开始移动的随机初速度范围`、`鼠标中心点随机范围`、`按键点随机范围`、`设备未连接`（`ZWClickSettingsViewController` 用）。

### 3.4 设备类型 / isK5

- `isK5`（otool-ov:132438，imp 0x2503ed → 0x2503ec）：`deviceType==2 → 1`；否则 `(deviceType−3)==0 → 1`（`subs r0,#3; clz; lsrs #5`）；即 **2 或 3**。
- `isK5NewProtocol`（132441→0x250420）：`deviceType==3`。
- `getDeviceId`（132444→0x25043e）：deviceType==1 → `com.handjoy.usb_hid`（0x30c4dc），否则 `com.handjoy.ecm_k5`（0x30c50c）。
- `isUsbDevice:`（132447→0x25048e）：比较 `isEqualToString:` 上述两个 ID 之一。
- `deviceType` 由 `02 49` 回包 `data[6]`→`setDeviceType:` 设置。

---

## 4. K5 与 K3 的差异清单

**K3（BLE）专属、对 K5 不适用**：

- BLE UUID `0x2010`（当前压枪档写）/`0x2001`/`0x2100`/`0x2102`/`0x2103`（A/M 槽读、写、只读）/`0x2011` 等（`XyUuids.ets:19-25`）；`requestConnParams`（FFF9/CMD 173）；`HjBleCentral` 的 HID/CONFIG 切换（V1 CMD 221 / V2 0xFFF6）。
- 逍遥模式读写（Android `abw.d()` 的 BLE 出口/`acv…` 参数）：K5 USB 侧有 `(1,16)` 参数与 `(1,18)` 宏、`(1,2)` 模式，但 iOS 的 `ZWMfiController` 里**未见**对等名字的方法（本轮只解了 K5 gun 与上面这些）；**不能把 K3 的 BLE 0x2102/0x2103 搬到 K5**。
- `changeHidConfigIndex` / `writeHidGunConfig` / `writeHidtouchconfig`（ZWReqController，BLE 带 characteristic）：非 K5 路径。
- `switchHidMode`/`switchReportMode`（`01 02`）=2541 芯片通道（docs/26 §2.7），非 K5。
- 0x2010 A/M 槽、BLE 连接参数等（docs/25 §4）。

**K5 独有（iOS 一侧）**：

- USB/MFi 全系命令：`01 03/04/05/06` 发包间隔、`01 07/13` 辅助触控、`01 08/14` 回中延迟、`01 15/16/17` gun config/index、`01 18/19` 随机点击、`01 1a` gun mode、`01 1c/1d` 方向随机、`01 21` COD、`02 49` 设备类型、`02 51/52` flash log、`04 71..76` 音频；`02 50`、`03 55` 与 Android USB 同号。
- K5 gun：`writeK5GunConfig*`、`writeK5AdvanceGunConfig*`、`sendGunPackData*`、`writeK5GunMode:`、`writeK5CodData*`、`writeK5CodShoot:`、`saveK5ClickSettings*`、`k5ClickSettings*`、`saveDefaultClickMode`。
- K5 UI：`ZWK5ShootPressView2`/`ZWK5ShootPressCell*`/`ZWK5ShortcutKeySettingsViewController`/`ZWK5ShootPressSettingsAlert*`/`ZWK5DisplayModeSettingsAlertView`/`ZWClickSettingsViewController`。
- 宏上限 10（K5）。
- 音频/EQ/亮度/显示/设备日志（K5 专属 UI）。

---

## 5. 给实现的优先级建议

**A（可直接实现：iOS 指令级负载 + 读回格式都有据；条件允许先真机确认）** — 已由 Lead 实现的部分可对照本文字节：
- `02 49` deviceType（6B 裸帧）、`02 50`、`03 55`、`01 05/06`+decode、`01 07/13`、`01 08/14`、`01 18/19`、`01 1c/1d`、`04 71/72/73/75/76`（EQ 26B 模板）、`02 51`。
- `01 11` 8B（`writeK5GunConfig`/`writeK5AdvanceGunConfig`）、`01 1a`、`01 15` 读 4 帧。
- 宏上限 10 是 UI 逻辑，非协议。

**B（需真机试写/读回；payload 或语义未完全确定）**：
- `01 21` K5 COD 数据（148B/56B；只有 cmd/长度/触发门槛确定，内部字段与位布局未知）。
- `01 1c` 方向随机首字节的位序（`%d%d%d%d`→`DHBinToHex`）；`01 1d` 回包字段。
- K5「随机点击范围」= 兼容模式页（A–F）到底写什么（是否 `01 18`），以及 K5 时 `randomClickRangeX/Y` 值从哪来。
- `01 15` 回包的 idx 与 4 档对应、`queryGunConfigIndex`（`01 17`）等未逐字节核。
- `02 50`/`03 55`/`02 51` 回包逐字段；`02 52` 分片。

**C（不要实现 / 与 K5 无关）**：
- K3 的 BLE 0x2010/0x2001/0x2100/0x2102/0x2103、A/M 槽、逍遥模式 BLE 路径。
- `brightness`/`displayMode` 下行（无命令证据）。
- iOS 辅助触控在鸿蒙无意义（只是协议保留，可按需要只读）。
- `changeHidConfigIndex`/`writeHidGunConfig`/`writeHidtouchconfig`（BLE 侧非 K5）。
- OAD 固件升级写（AGENTS §2.3 红线；docs/26 W16 同结论）。

---

## 6. 真机验证清单（用户会验证幽眼）

> 前置：**读出基线**（deviceType、fmVersion、各读回值）→ 单项改 → 回读 → 重启再读 → 恢复原值。写入前必须能回滚。
> 每步记录：写入 payload、回读十六进制、设备响应、是否掉线/重启、断电保持。

1. **连接/识别**：发 `02 49` → 回 `data[6]` 应为 2 或 3（isK5）。读 `02 50` / `03 55` 记录版本（用非 K5 的 `query` 同样帧）。
2. **工作间隔**：先 `01 05` 读 `data[6]`；`01 03 <22−2x>` 写 e.g. x=5 → 20；回读应 20；UI label 显示原文与 `decode` 后值核对；`01 06`/`01 04` 同法（`100−x`）。建议先不动滑杆（K5 范围 1..10；值上限）。
3. **音频**：`04 71 v`、`04 72` 26B 模板（5 EQ 值 + 15 零）、`04 73` 读 5 值；`04 75`/`04 76`。先记录 EQ 原值再写，读回逐字节比对。
4. **随机点击**：`01 19` 读 X/Y → 写 `01 18 X Y 00 00` → 再读一致；并在 K5 兼容模式页看是否同步。
5. **方向随机**：`01 1d` 读 → 记录原始 16B；改单个 `direct_*` 值看是否只动对应字节（确认 §2.4 的偏移顺序；尤其 byte2 位序）。
6. **辅助触控/回中延迟**：`01 07` / `01 13 0/1`；`01 08`（3 字节 LE24！） / `01 14 <u32 LE>`（10B 裸帧，需直接写 EADSession）。写完读回看是否截断到 24 位。
7. **K5 压枪**：先 `01 15 00..03` 读 4 档 → 记录 4 组（idx, gs, ms, g0..g2）；对 idx=0 写 `01 11 00 gs ms g0 g1 g2` → 回读 `01 15 00` 是否一致；再写 `01 1a <0..3>` 看 UI 模式变化。`writeK5GunConfig2` 的 stand/squat/lie 三值与 UI「力度」对应关系需目视。
8. **COD**：先记录旧/新包触发门槛（`fmVersion` 与 30.8.1），写 `01 21`+payload 后观察是否生效、是否被设备忽略（无 ACK，**没有回读**）。
9. **flash log**：`02 51` 后 `flashLogContent` 是否分几次到达；观察 `02 52` 是否被发出。
10. **异常/恢复**：任何读失败→不写；写失败→写回原值并重启设备；设备掉线记录。

---

## 7. 复现命令

```bash
# 0) 行号/imp 定位
awk 'NR>=132428 && NR<=132868 && /name |imp /' re/ios/dump/otool-ov.txt | sed -n 1,120p
grep -nE 'name +0x[0-9a-f]+ (writeK5|sendGunPackData|writeAudio|readAudio|writeRandomDelta|readRandomDelta|writeDirectionRandom|readDirectionRandom|writeAssistiveTouchSwitch|readAssistiveTouchSwitch|writeMouseViewResetTime|readMouseViewResetTime|readDeviceType|readFlashLog|queryDeviceStatus|queryUpdaterStatus|writeHidConfig:fmVersion:)' re/ios/dump/otool-ov.txt | awk -F: '$1<163423'

# 1) Capstone 反汇编（脚本来自 /tmp/r7dis.py / r7annot.py / r7xref.py；capstone 在 /tmp/r7-capstone）
python3 /tmp/r7annot.py 250700 250a6b | sed -n 1,320p     # writeK5GunConfig
python3 /tmp/r7annot.py 250b8c 250dd5                     # writeK5AdvanceGunConfig
python3 /tmp/r7annot.py 2523b8 252415                     # writeK5GunMode
python3 /tmp/r7annot.py 2550d8 25583d                     # writeK5CodData
python3 /tmp/r7annot.py 25209e 2521f1                     # writeAudioEq
python3 /tmp/r7annot.py 25257a 2528d4                     # writeDirectionRandom
# 观察成对覆盖：读 0x253a4e（01 05）、0x253ad2（01 06）、0x253b6e（01 07）、0x253ba2（01 08）、0x253cb8（01 19）、0x253dea（01 1d）、0x252ac2（02 49）

# 2) 解码 __cfstring 字面量（地址来自 annotate 的 ->0x....）
python3 - <<'PY'
import struct
d=open('re/ios/payload/Payload/ultraman1.app/ultraman1','rb').read()
def w(a): return struct.unpack('<I',d[a:a+4])[0]
def cf(a):
    isa,fl,p,n=w(a),w(a+4),w(a+8),w(a+12)
    return d[p:p+n].decode('utf-8','replace') if p<0x2f66a6 else d[p:p+n*2].decode('utf-16le','replace')
for a in (0x30075c,0x30076c,0x30077c,0x30172c,0x30173c,0x305b7c): print(hex(a),cf(a))
PY
# 模板/常量：0x2fbf48 是 26B EQ 模板

# 3) Localizable（二进制 plist；key 是中文）
python3 - <<'PY'
import plistlib
d=plistlib.load(open('re/ios/dump/lproj/en.lproj/Localizable.strings','rb'))
for k in d:
    if any(s in k for s in ('发包间隔','随机点击','回中心','幽眼','8.11.289')): print(repr(k))
PY
grep -rn '幽眼' re/ios/dump/lproj/zh-Hans.lproj/ | head

# 4) TBH 分支表（parseCommand 的 switch）：对 0x2529b2/0x2529d0/0x252aaa/0x252e4a 处的 tbh 读半个字表
#    目标 = 指令地址+4 + 2*halfword（本轮算出的 case 目标见 §2.1）

# 5) Android 对照
grep -n 'super(1, 17' re/android/jadx/sources/z1/ajw.java
sed -n 1,40p docs/28-youyan-usb-android-baseline.md
```

---

## 8. 未证 / 局限（如实）

- 未用 Ghidra；全部是 armv7 指令级证据（`movw/movt` 常量 + `strb/strh` + `dataWithBytes:length:`/`sendPackData:` 调用顺序），**未真机验证**。个别分支寄存器复用处可能读错一两个字节（已标「弱」）。
- 只反了 armv7；arm64 未逐条复核。
- **未逐字段**的：`01 21` 148B/56B 的内部结构、`01 1d` 回包字段、`01 1c` byte2 的 4 位顺序（`%d%d%d%d`→`DHBinToHex:` 的输入顺序已见，但 bit 位序未证）、`02 50`/`03 55`/`02 51`/`02 52` 回包字段、`queryGunConfigIndex`（推 `01 17`）。
- **未证**：K5 随机点击范围（`segid17`→兼容模式页）到底用什么命令；`randomClickRangeX/Y` 在 K5 从哪读；`isK5` 的 deviceType 2 vs 3 差异（本轮只知 `isK5NewProtocol` 是 3）；`shootPressSettingMode` 的取值集合（很可能 0..3）；音量范围/默认；辅助触控 0/1 语义；`audioSwitch` 0/1 语义；各默认值（`k5ClickSettings` 的默认字典未逐项提取）；`zw_shoot_remark*`/`joySticksConfig` 等 key 由哪些方法用于发包（本方法未引用）。
- 「Android 无等价」的判断基于命令号与 `z1` 源码 grep（可与 docs/28 互证）；不能 100% 排除被混淆到别的数值。
- 本轮**未改** docs/24、docs/26、代码、README；未 commit/push。
