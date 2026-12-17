# 26 · iOS 独有协议能力复核（iOS 4.4.35 ↔ 鸿蒙 K3，round 7）

- 日期：2026-12-17（Asia/Singapore）
- 作者：只读子代理 r7-ios。**只新建本文件**；未改 docs/24、代码、README；未连真机；未 commit/push。
- 触发：用户看完第六轮结论后问「继续修复，还有 iOS 其独有协议项（音频/辅助触控/随机点击等）是什么？是不是也应该实现？」
- 基线：`re/ios/dump/otool-ov.txt` 的 **armv7 段（1–163422 行）**、`re/ios/dump/lproj/`、`re/ios/payload/Payload/ultraman1.app/ultraman1`（fat armv7+arm64）、`re/android/jadx/sources/`、main 上 `entry/src/main/ets/`（未含本轮 Lead 的待提交改动）。
- 方法：`otool -ov` 取 `imp` 地址（Thumb 位清 0）→ 对 armv7 slice 用临时装在 `/tmp` 的 Capstone 5.0.9 定点反汇编 → 解析 `add r?, pc` / `ldr [pc,#…]` 字面量里的 selector、类对象和字符串。**未用 Ghidra**，这是指令级证据、不是伪代码；**未真机验证**。
- 严守 `~/.dsh/AGENTS.md` 第 2 节 R1–R8：没有证据的一律写「未证 / 待证」，不猜 UUID、不猜命令。

> 与 docs/24 的编号关系：docs/24 的序号（F1–F8、X1–X5）不变；本文只做补充与勘误。**先看 §0，再看 §1 总表。**

---

## 0. 结论先行

1. **这组「iOS 独有协议」实际走的是 iOS 的 USB / MFi（ExternalAccessory）通道，不是 K3 的 BLE。** 全部 `write*` 方法都在 `ZWMfiController` 里，自己调 `sendPackData:`；`sendPackData:` 在 0x250570–0x250594 取 `[EADSessionController sharedController]`（类对象 0x376b50，`otool-ov:140468`）并调 `writeData:`（`EADSessionController` 的 `0x2d023a`，`otool-ov:140483`）。`EADSessionController` 是 iOS ExternalAccessory/MFi 会话类。BLE 侧 iOS 的请求都走 `ZWReqController` 的 `…withCharacteristic:` 族（显式传 characteristic）。
   - `sendPackData:` 还会在数据前加 4 字节帧头：**`E3 E3 <totalLen u16 LE>`**（`movw r2,#0xe3e3` @0x250520，`adds r0,#4` @0x250506，`strb` @0x250518、0x250532）。写方法构造的 payload 都在这个头之后。
   - 对得上的 Android 是 **USB 侧**：`z1.ajq`（UsbConnectionStrategy，`ajq.java:6`）与基类 `z1.akf`（UsbPacket，`akf.java:3`）；`akf.java:26-31` 也是 `-29,-29,len,cmd1,cmd2,…` 的 E3E3 帧。
2. **逐命令号核对后，原「iOS 独有」清单里 4 项要改判为「Android 也有（USB 路径）」**：
   - `switchReportMode` → Android `z1.akd` ReportModePacket `super(1,2,(byte)i)`（`akd.java:7`）+ `akm` parser（`akm.java:7`）；iOS payload 也是 `01 02 <v>`。
   - `queryDeviceStatus` → Android `z1.ajy` MainVersionPacket `super(2,80,…)`（`ajy.java:7`）+ `akj`（`akj.java:9`）；iOS payload `02 50`，一致。
   - `queryUpdaterStatus` → Android `z1.ake` UpdaterVersionPacket `super(3,85,…)`（`ake.java:7`）+ `akn`（`akn.java:7`）；iOS payload `03 55`，一致。
   - `switchHidMode` 与 `switchReportMode` 在 iOS 的 payload **一模一样**（都 `01 02 <value>`，@0x251b68 / 0x251bc4）；两者唯一 xref 都在 `ZWGameControllerManager changeChannelMode:withDevice:`（0x270eb2 / 0x270fc8），它遍历 `connectedBLEControllers` 调 **`ZW2541Controller`** 的 switch。**这是 2541 芯片控制器 / 通道切换（同方法里有 `inSelImageName`），不是 K3 的 HID 模式切换**。HOS 现用的 HID/CONFIG 是另一条：V1 命令 221 / V2 0xFFF6（`HjBleCentral.ets:1925-1958`、`HjProtocol.ets:83-86`）。
3. **UI 门槛（新证据，决定多数项「不适用」）**：`ZWBTDeviceAdvancedSettingsViewController`（`otool-ov:80286`；storyboard 里是「高级设置」）的 `viewDidLoad` 在 `isK5` 分支（0x125f3e `cmp r0,#0; beq 0x126238`）才显示音量 / 屏幕亮度 / 辅助射击模式 / 音频；**非 K5 分支**（0x126238–0x126354）对 `volContentView`、`brightnessContentView`、`modeTypeContentView`、`shootPressSettingModeContentView`、`audioContentView`、`deviceLogButton` 全部 `setHidden:1`；`randomClickRangeValueLabel` 反而显式 `setHidden:0`（0x126326）。
   → **音频（音量/EQ/开关）、屏幕亮度、显示模式、设备日志 = K5 专属**，与 K3 无关。
4. **随机点击范围**是唯一「非 K5 也显示」的（0x126326）。但写入链是 `BTDevice setRandomClickRange:`（0x6a372）→ `ZWGameControllerManager setRandomDelta:`（0x269eac）→ `ZWMfiController writeRandomDelta:` → **EADSession（USB）**；且有固件版本门槛（0x128cc0 `versionCompareFirst:andVersionSecond:`，结果 -1 走提示分支 0x128ce6）。**K3 的 BLE 是否支持 = 未证**。
5. **建议分层**：**A 类（现在可安全实现）= 空**；**B 类（待证，下轮最多 1 项）= 随机点击范围**；**C 类（明确不做）= 其余全部**；另有 **D 类（不是 iOS 独有，只需改文档）= 上述 4 项**。没有任何一项同时满足「Android 一手有对应」「K3 BLE 证据」「对 K3 用户价值明确」。
6. **「专业模式只读探测」不成立为"只读"**：`read*` 方法同样要 `sendPackData:` / `writeData:` 先写一条读请求（例：`readDeviceWorkInterval` 0x251a2e 发 `01 05`）。本轮 xref 扫描只追到这些命令的 USB 链，**未见 BLE 入口**；在未证前把 USB 命令号写进 BLE 写特征值，同样可能改到未知状态。**本轮不建议做**；只做「纯文字告知（专业模式标 iOS-only/未证实/未实现）」价值低，可做可不做。
7. **需要 Lead 复核的一条附带发现（不是本任务结论）**：docs/24 F1 引用的 `writeGunConfigIndex:`（:132522）也在 **ZWMfiController（USB 路径）**；BLE 侧的 `changeHidConfigIndex:device:withCharacteristic:`（:132189）本轮 xref 只见于 `ZW2541Controller initSelf` / `writeHidConfig:`（0x2825ce / 0x2862f0），**未见 K3 设备类调用**。→「iOS 会写 0x2010 当前压枪档」的 BLE 调用链仍不充分，下轮上「设为当前档」前必须先补证（不要只因方法名就实现）。`writeGunConfig:value:` 有同类疑问。

### 0.1 推荐分层一览

| 层 | 项 | 现在做什么 | 理由 |
|---|---|---|---|
| **A · 现在可安全实现** | **无** | — | 没有任何一项同时有 Android 一手对应 + K3 BLE 证据 + 明确用户价值 |
| **B · 待证（下轮可选，最多 1 项）** | 随机点击范围（`writeRandomDelta:` / `readRandomDelta`、`writeDirectionRandom:` / `readDirectionRandom`、BTDevice `randomClickRangeX/Y`、`setRandomClickRange:`） | 只做「真机 A/B 前置调研」，不做 UI | 非 K5 也显示 + Android 无等价 → 唯一「可能对 K3 有意义」的项；但 K3 BLE 无证据（iOS 只走 USB） |
| **C · 明确不做** | 设备/鼠标工作间隔、音频（音量/EQ/开关）、亮度/显示模式、辅助触控、鼠标回中延迟、flash log、设备日志、K5 系列、`setNewBle2Mode`、OAD 系列 | — | 无 Android 等价、无 K3 证据，或 K5/带屏/iOS 系统指针专属；不少属书面「iOS13 鼠标指针」旧方案 |
| **D · 不是 iOS 独有（改 docs/24 的措辞即可）** | `switchHidMode` / `switchReportMode` / `queryDeviceStatus` / `queryUpdaterStatus` | 文档勘误（§3.3）；**不实现** | Android USB 侧有同帧同命令号的包（`akd`/`ajy`/`ake`），只是不在 BLE 路径 |

---

## 1. 总表（iOS 方法/属性 → K3 判断）

> 行号均为 **armv7 段**；`otool-ov:NNNN` = `re/ios/dump/otool-ov.txt`。反汇编地址是 armv7 地址。所有 payload 均已去掉 `E3 E3 <len>` 帧头（除非写明「裸帧」）。「置信度」：**中** = 类/selector/指令常量/文案链能互证；**弱** = 只有字段/方法名或未完全解析。

| # | iOS 方法 / 属性（行号） | 所属类 | iOS 证据（文件:行） | 文案 / 用户可见名 | 可能含义（置信度；payload） | Android 有无等价（grep 证据） | 鸿蒙现状 | K3 适用性 / 建议 |
|---|---|---|---|---|---|---|---|---|
| W1 | `writeDeviceWorkInterval:` / `readDeviceWorkInterval` / `encodeDeviceWorkInterval:` / `decodeDeviceWorkInterval:` | ZWMfiController | `otool-ov:132486` / `132489` / `132474` / `132477` | Localizable key（en/th）`视角发包间隔: %d`；`警告：发包间隔调整到15以下，可能会导致部分游戏被封号。` | 设备（视角）工作间隔。**写 `01 03 <v>`（3B）**，读 `01 05`（2B）。K5 走 `encode=22−2x`（0x251984）；非 K5 直传。中 | **无**（`super(1,3)`/`(1,5)` 无对应包） | 无；只有连接参数 `requestConnParams`（FFF9 / CMD 173），不是这个 | 未证；K5+旧 USB 参数。**不做** |
| W2 | `writeMouseWorkInterval:` / `readMouseWorkInterval` / `encodeMouseWorkInterval:` / `decodeMouseWorkInterval:` | ZWMfiController | `otool-ov:132492` / `132495` / `132480` / `132483` | Localizable key `鼠标指针发包间隔: %d` | 鼠标工作间隔。**写 `01 04 <v>`（3B）**，读 `01 06`；K5 编码 `100−x`（0x251998）。中 | **无** | 无 | 未证；同上。**不做** |
| W3 | `writeAudioVolume:` / `writeAudioEq:` / `readAudioEq` / `writeAudioSwitch:` / `readAudioSwitch`（+ BTDevice `saveAudioVolume:` / `saveAudioEQ:` / `readAudioEQ` / `saveAudioSwitch:` / `readAudioSwitch`、`setVolume:`、`audioSwitch`、`eqArr`） | ZWMfiController / BTDevice | `otool-ov:132528` `132531` `132525` `132555` `132549`；BTDevice `26998-27011`、`setVolume:` `27223` | storyboard nib「音量」「外放」；无独立 Localizable 中文 key | **音量写 `04 71 <v>`；EQ 写 `04 72`+5×u32（26B 模板 `e3 e3 1a 00 04 72 …` @0x2fbf48）；EQ 读 `04 73`；音效开关写 `04 75 <v>`、读 `04 76`**。中 | **无**（`super(4,*)` 只有 `(4,12)`；无 0x71–0x76） | 无 | **K5 专属**（viewDidLoad 非 K5 分支隐藏 audioContentView/volContentView）→ **不做** |
| W4 | `saveBrightness:` / `saveDisplayMode:`、`brightness` / `displayMode`（`setBrightness:` / `setDisplayMode:` 是 BTDevice 的属性 setter） | BTDevice | `otool-ov:27013` `27016` `27229` `27235` | storyboard nib「屏幕亮度」「显示模式」 | K5 带屏设备的显示设置。**只看到本地属性存储（save→set），未找到对应写命令**（ZWMfiController 中没有 writeBrightness/writeDisplay）→ 有字段、无已证下行。弱 | **无** | 无 | **K5 专属**（非 K5 隐藏）→ **不做** |
| W5 | `writeRandomDelta:` / `readRandomDelta`；BTDevice `setRandomClickRange:`、`randomClickRangeX` / `randomClickRangeY`、`randomDeltaDic` | ZWMfiController / BTDevice | `otool-ov:132534` / `132537`；`26962`；`27199` / `27205` | Localizable key `随机点击范围: (%d, %d)` | **写 `01 18 X Y 00 00`（6B）；读 `01 19`**。中 | **无**（无 (1,0x18)/(1,0x19) 包） | 无 | **非 K5 也显示**（0x126326 setHidden:0）→ **唯一 B 类待证候选**；不是现在实现 |
| W6 | `writeDirectionRandom:` / `readDirectionRandom`；`directionRandomDic` | ZWMfiController | `otool-ov:132558` / `132546` | 与「随机点击范围」同组（`随机点击范围`） | 读 `01 1d`；写 `01 1c …`（payload 较长，含 `DHBinToHex:`，未完整解析）。弱 | **无** | 无 | 同 W5 待证；**不做**（与 W5 一起、先有 BLE 证据再说） |
| W7 | `writeAssistiveTouchSwitch:` / `readAssistiveTouchSwitch`；`assistiveTouchState`；BTDevice `mousePointOpen` | ZWMfiController / BTDevice | `otool-ov:132504` / `132507`；`27079`（mousePointOpen） | Localizable key `鼠标指针`、`该功能仅适用于IOS13以下的设备…`、`IOS13鼠标指针开启方法`、`坚持开启鼠标指针`；nib 里「鼠标指针」「开启指针/关闭指针」 | iOS 的「辅助触控」= 系统鼠标指针（iOS13 以下没有系统指针，只能开辅助触控）。**写 `01 13 <v>`；读 `01 07`**。中 | **无**（无 (1,0x13)/(1,7) 包） | 无（鸿蒙是手机，无需 iOS 辅助触控） | **明确不做**（iOS 系统特性） |
| W8 | `writeMouseViewResetTime:` / `readMouseViewResetTime`；`mouseViewResetTime` | ZWMfiController | `otool-ov:132510` / `132513` | `HJMouseFPSView.strings:31`「出边界回中心延迟(毫秒)」；`:19` 说明「固件需升级到8.8.199或以上版本该设置才生效」 | 鼠标移出边界后回中心前的延迟。**写 `01 14 <u32 LE>`，总长 10 的裸帧 `E3 E3 0A 00 01 14 …`**（0x251cde）；读 `01 08`。中 | **无** | 无 | 未证；属 iOS 鼠标指针/旧方案。**不做**（下轮可选 Ghidra 复核，但价值低） |
| W9 | `readFlashLog`（+ `requestFlashLog` 只在 ZWGameControllerManager） | ZWMfiController | `otool-ov:132552`；`137117` / `137120`；属性 `flashLogContent` / `flashLogLength` | 无直接中文；`deviceLogButton`/「设备日志」nib | 读 flash 日志。**读 `02 51`**。弱（请求方式/`requestFlashLog` 实际发包未完整确认） | **无** | 无 | 未证；日志属诊断。**不做** |
| W10 | `queryDeviceStatus` / `queryUpdaterStatus` | ZWMfiController | `otool-ov:132468` / `132471` | — | `02 50` / `03 55`。中 | **有 USB 等价**：`z1.ajy` MainVersionPacket (2,80)、`z1.ake` UpdaterVersionPacket (3,85)；`ajq.java:54-56` 同发 | HOS 已有固件信息读（V1 HW_INFO / V2 0xFFF5），**不是同一命令**；无 updater | **不是 iOS 独有**（D 类）→ 不做；无需对 K3 补 |
| W11 | `readDeviceType` | ZWMfiController | `otool-ov:132540` | — | 6 字节裸帧 `E3 E3 06 00 02 49`（0x252330）。中 | **无**（无 (2,0x49) 包） | 无 | 未证。**不做** |
| W12 | `switchHidMode` / `switchReportMode` | ZWMfiController | `otool-ov:132498` / `132501` | — | 两者 payload 相同：**`01 02 <v>`（3B）**；xref 只在 `changeChannelMode:withDevice:` → `ZW2541Controller`（芯片）。中 | **有 USB 等价**：`z1.akd` ReportModePacket (1,2)+`akm` | HOS 的 HID/CONFIG 切换是 V1 CMD 221 / V2 0xFFF6（`HjBleCentral.ets:1925-1958`），**不是这条** | **不是 K3 的 HID 模式**（2541 芯片路径）→ **不做**，只改文档 |
| W13 | K5 系列：`writeK5GunConfig:gundownValue:gundownSwitch:multiShootSwitch:`、`writeK5AdvanceGunConfig:…`、`sendGunPackData:…`、`writeK5GunMode:`、`writeK5CodData:`、`writeK5CodDataOld:`、BTDevice `writeK5GunConfig:data:`/`readK5GunConfig`/`writeK5GunConfig2:data:`/`writeK5CodShoot:`/`saveK5ClickSettings:` 等 | ZWMfiController / BTDevice | `otool-ov:132456` `132462` `132459` `132543` `132582` `132585`；BTDevice `26980-26998`；`26992`（writeK5CodShoot:） | 「幽眼」相关；无 K3 文案 | K5（幽眼）压枪 / COD / 点击设置。`writeK5GunMode` = `01 1a <v>`；其余未逐条解析。中（**仅 K5**） | **无**（Android 只搜到 `nick_name_youyan` 字符串，无 K5 协议类） | 无 | **非 K3 → 不做** |
| W14 | `setNewBle2Mode:device:withCharacteristic:` | ZWReqController | `otool-ov:132168` | — | **BLE 路径**（带 characteristic），写 1 字节。xref：`ZWNewBle2Controller initSelf`（0x274ab0）与 `ZW2541Controller` 多处；未见于 K3 设备类。弱 | **无** | 无 | 未证；不是 K3 证据 → **不做** |
| W15 | `updateDeviceLog` / `readDeviceLog`；`flashLogContent` 等 | BTDevice | `otool-ov:27019` / `27022` | nib `deviceLogButton`「设备日志」 | 设备日志。弱 | **无** | 无 | **K5 专属**（非 K5 隐藏 deviceLogButton）→ **不做** |
| W16 | `updateAreaA/B`、`startUpgradeAreaA/B`、`fixUpdateAreaB`、`upgradeCallback:` | ZWMfiController | `otool-ov:132564-132579` | 固件升级相关 | OAD / 固件升级（与 Android OAD 同类） | Android 有 OAD（但 HOS 政策禁写） | HOS 只读显示，**禁写** | **不做**（AGENTS §2.3 红线；不是本议题） |
| P1 | 属性镜像：`deviceWorkInterval`、`mouseWorkInterval`、`assistiveTouchState`、`mouseViewResetTime`、`audioSwitch`、`eqArr`、`flashLogContent`、`flashLogLength`、`dataLength`、`frameCount`、`randomDeltaDic`、`directionRandomDic`（ZWMfiController）；`postTimes`、`mPostTimes`、`mousePointOpen`、`randomClickRangeX`、`randomClickRangeY`（BTDevice） | ZWMfiController / BTDevice | `otool-ov:132588-132706`、`132827-132862`；BTDevice `27079`、`27187` 等 | 无 | 只是本地状态/回读缓存，不单独构成协议能力 | — | — | 不单列实现 |

**没列进表但 `otool-ov` 里实际存在的、与上述相关的方法**（归组，不算独立能力）：`parseCommand:`（:132561，响应解析）、`writeHidConfig:fmVersion:`（:132465，通用配置写；是否 iOS 独有未比对）、`writeHidtouchconfig:configData:withCharacteristic:`（:132183，BLE，未展开）、`change_areaB_to_areaA:withCharacteristic:`（:132198，升级相关）、`writeHidGunConfig:gunConfigData:withCharacteristic:`（:132186，BLE，未展开）、`changeHidConfigIndex:device:withCharacteristic:` / `changeHidConfigModeToiOSMode/AndroidMode`（:132189–132195，BLE，未展开；见 §3.3 的 F1 提醒）。

---

## 2. 逐项说明

### 2.1 这组东西为什么全在 `ZWMfiController`——USB/MFi，不是 BLE

- `ZWMfiController`（`otool-ov:132428`）有一个单例 `sharedController`（类方法，:132873；IMP 0x24fed0）。它所有写方法的尾巴都是同一种形状：构 `NSData`（`dataWithBytes:length:`）→ `[self sendPackData:data]` → `sendPackData:` 里变成 `[EADSessionController sharedController] writeData:`。
- `sendPackData:`（0x2504e2）：`objc_msgSend(data,length)` → `length + 4` → 造 `E3 E3 <totalLen u16 LE>`（0x250520 `movw r2,#0xe3e3`；0x250506 `adds r0,#4`；0x250518/0x250532 `strb` 写低/高字节）→ `dataWithBytes:length:` → `appendData:` 原数据 → 取 `sharedController`（类对象 0x376b50，即 `otool-ov:140468` 的 EADSessionController）→ `writeData:`。
- 与之对照，**BLE 侧** iOS 的请求在 `ZWReqController`（`otool-ov:132082`），方法签名统一带 `withCharacteristic:`（如 `changeHidConfigIndex:device:withCharacteristic:` :132189），由调用方把 `ZWNewBLEDevice.TSCONFIG_*_characteristic` 传进来。**X3 那些方法没有一个带 characteristic 参数**。
- 佐证：`ZWGameControllerManager`（`otool-ov:137074`）的 X3 包装方法名也叫 `writeMfiDeviceWorkInterval:` / `writeMfiMouseWorkInterval:`（:137096 / :137099）——字面就带 **Mfi**。`changeChannelMode:withDevice:` 里的 `switchHidMode/switchReportMode` 是针对 `ZW2541Controller`（芯片），不是 BLE 设备。

**这条决定了结论**：iOS 有 ≠ K3 BLE 有。iOS 的 K3 配置（写映射/压枪）是否也走这里、还是另有 BLE 入口，本轮没有完整追（超出 scope）；但 **上述 X3 项都只在 MFi 类里出现**。

### 2.2 工作间隔（device / mouse work interval）

- 两个「发包间隔」：`视角发包间隔: %d`、`鼠标指针发包间隔: %d`（en/th Localizable key，中文原文就是 key）。警告：`警告：发包间隔调整到15以下，可能会导致部分游戏被封号。`
- `writeDeviceWorkInterval:`：读参数 `r2`，K5 时先 `encodeDeviceWorkInterval:`（`22 − 2x`），再发 payload `01 03 <v>`；把 `v` 存到 `_deviceWorkInterval`（`str r5,[r4,#4]`）。
- 读 `01 05`；`writeMouseWorkInterval:` 同型 `01 04 <v>`，读 `01 06`，K5 编码 `100 − x`。
- 这些「工作间隔」= **USB 的连接/上报间隔档位**（名字里的发包间隔），不是 HOS 已有的 BLE 连接参数（`requestConnParams` 读 0xFFF9）。**无 Android 对应包**，K3 BLE 未证。**不做**。

### 2.3 音频 / 亮度 / 显示模式 / 设备日志：isK5 专属（UI 证据）

- 「高级设置」V C = `ZWBTDeviceAdvancedSettingsViewController`（`otool-ov:80286`）；对应 storyboard 场景的 nib（`re/ios/dump/lproj/Base.lproj/Main.storyboardc/Oya-DC-5AW-view-Rvt-c7-S7v.nib`）里能看到：`高级设置`、`音量`、`屏幕亮度`、`显示模式`、`辅助射击模式`、`随机点击范围`、`视角发包间隔`、`鼠标指针发包间隔`、`开启指针`、`关闭指针`、`外放`、`平滑`、`兼容设置`、`高级`、`简单`。
- `viewDidLoad`（0x125ad8）在 0x125f3e 判 `isK5`：**false → 跳到 0x126238**。0x126238–0x126354 的代码把 `volContentView`、`brightnessContentView`、`modeTypeContentView`、`shootPressSettingModeContentView`、`audioContentView`、`deviceLogButton` 一律 `setHidden:1`；并把 `randomClickRangeValueLabel` 设为 `setHidden:0`（0x126326 `movs r2,#0`）。
- 各项 action（0x1289bc 随机点击 / 0x129084 vol / 0x12975a brightness / 0x129b8c displayMode / 0x12a0ee audio / 0x12a62c deviceLog）都是本 VC 的方法。
- 结论：音频（`writeAudioVolume:`、`writeAudioEq:`、`writeAudioSwitch:`、`read*`）、亮度/显示、设备日志 → **K5 专属**，对 K3 **不适用**，**不做**。
- 另：`saveBrightness:` / `saveDisplayMode:` 的实现只调 `setBrightness:` / `setDisplayMode:`（BTDevice 属性 setter，0x6c1c2 / 0x6c1d2），**未见对应协议写方法**。不能仅凭「有 UI+有字段」就猜命令。

### 2.4 随机点击范围（唯一 B 类候选）

- 文案：Localizable key `随机点击范围: (%d, %d)`；nib 上「随机点击范围」。
- `randomClickRangeAction`（0x1289bc）：若 `isK5` → `performSegueWithIdentifier:…`（K5 有单独设置页）；否则读 `sharedUtils`/`cDevice` 的 `randomClickRangeX/Y`、判 `isConnected`、比较 `fmVersion`（0x128cc0 `versionCompareFirst:andVersionSecond:`；0x128ce6 `adds r0,r6,#1; beq 0x128faa` → 低于版本走提示），**再调 `[cDevice setRandomClickRange:]`**（0x128da0）。
- `BTDevice setRandomClickRange:`（0x6a372）：从 dict 取 X/Y → setRandomClickRangeX/Y → `[sharedManager setRandomDelta:dict]` → `ZWGameControllerManager setRandomDelta:`（0x269eac）→ `[ZWMfiController sharedController] writeRandomDelta:` → **sendPackData（USB 帧）**。
- `writeRandomDelta:` payload：`01 18 X Y 00 00`（6B，`strh r0,#0x1801` @0x25221a；X/Y 就是 dict 的 X/Y intValue）；`readRandomDelta` = `01 19`。
- **判断**：这是唯一「K5 也显示、非 K5 也显示」的东西，用户能感知（减少/增加随机点击偏移）。但 **Android 无任何等价命令**、**iOS 走 USB**、**K3 BLE 是否支持未证**。→ **待证，不实现**。
- 另 `writeDirectionRandom:` / `readDirectionRandom`（方向随机，`directionRandomDic`）同为 ZWMfiController/USB，命令 `01 1c …` / `01 1d`。同组待证，但更弱（未完整解析，也没有 UI 名字直接对应）。

### 2.5 辅助触控 = iOS 的系统鼠标指针；回中延迟是 iOS 旧鼠标方案

- 文案：`鼠标指针`、`该功能仅适用于IOS13以下的设备，IOS13及以上的设备请查看教程开启鼠标指针。`、`IOS13鼠标指针开启方法`、`坚持开启鼠标指针`、`鼠标指针呼出键`、`出边界回中心延迟(毫秒)`。
- iOS13 以下系统没有可用的鼠标指针，只能借「辅助触控」画一个指针；`writeAssistiveTouchSwitch:`（`01 13 <v>`）/ `readAssistiveTouchSwitch`（`01 07`）就是在开/关这个 iOS 系统特性。**与鸿蒙手机无关 → 不做**。
- `鼠标回中延迟`（`writeMouseViewResetTime:` = 裸帧 `E3 E3 0A 00 01 14 <u32 LE>`，共 10 字节；读 `01 08`；`HJMouseFPSView.strings:31`）是给 iOS 鼠标指针方案治「视角回弹」用的。它也属于 iOS 自己的鼠标方案（文案里说固件 8.8.199+ 才生效）。
- HOS 的「鼠标速度 1..255」与 iOS `速度（视角速度）`（0.25 量纲，`HJMouseFPSView.strings:8-9`）不是一个东西——docs/24 X5 已记录。

### 2.6 flash log / 状态查询 / 设备类型

- `readFlashLog`（`02 51`）→ 读设备的 flash 日志到 `flashLogContent`；manager 还有个 `requestFlashLog`（0x269dd0，内部再走 readFlashLog selector）。**无 Android 等价**。诊断用途，K3 未证 → 不做。
- `queryDeviceStatus`（`02 50`）与 Android `ajy` MainVersionPacket（`super(2,80)`）**同命令号**，`queryUpdaterStatus`（`03 55`）与 Android `ake` UpdaterVersionPacket（`super(3,85)`）**同命令号** → **不是 iOS 独有**。Android `ajq.d()`（`ajq.java:54-56`）一次发 `new ake()` + `new ajy()`。
- `readDeviceType`：6 字节裸帧 `E3 E3 06 00 02 49`（0x252330），**Android 无**（无 (2,0x49) 包）→ 未证，不做。

### 2.7 switchHidMode / switchReportMode：不是 K3 的 HID/CONFIG 模式

- 两个方法在 `ZWMfiController`（132498 / 132501）里构造的都是 **`01 02 <value>`**（3B；`strh 0x201` + `strb value`），没有区别。
- 唯一 xref（对 `__objc_selrefs` 地址 0x36e304 / 0x36e308 的 `ldr`）在 `ZWGameControllerManager changeChannelMode:withDevice:`（0x270eb2 / 0x270fc8）。这段代码枚举 `connectedBLEControllers`，对 `ZW2541Controller` 调 `[sharedController] switchHidMode` / `switchReportMode`；同方法里还出现 `inSelImageName`。→ **2541 芯片控制器 / 通道切换**场景。
- Android 有同命令号的 USB 包 `akd`（ReportModePacket，super(1,2)）+ `akm`（ReportModeParser）→ 也不是 iOS 独有。
- HOS 的 `setConnectType` 是 V1 命令 221（0xDD）/ V2 0xFFF6，写 16 字节；**与 `01 02 v` 无关**，不要混。
- 结论：**不做**；docs/24 X1 的「switchReportMode 语义未证」可以更新为「Android USB 有 (1,2) 包；iOS 只见于 2541 芯片通道切换」。

### 2.8 K5 系列 / setNewBle2Mode / 其它

- **K5 系列**（`writeK5GunConfig…`、`writeK5AdvanceGunConfig…`、`writeK5GunMode:`、`writeK5CodData:`、`writeK5CodDataOld:`、`writeK5CodShoot:`、BTDevice 的 `writeK5GunConfig:data:` 等）→ 仅 K5（幽眼）相关，K3 不适用。Android 里只搜到 `nick_name_youyan` 字符串，没有 K5 协议类。
- **`setNewBle2Mode:device:withCharacteristic:`**（ZWReqController :132168）是 BLE 带 characteristic 的 1 字节写；xref 都在 `ZWNewBle2Controller initSelf`（0x274ab0）与 `ZW2541Controller`（0x2827da…0x2854e0）。**不是 K3 的已知协议** → 未证、不做。
- **其它 iOS 侧独有（本轮只登记，不展开）**：`writeHidtouchconfig:configData:withCharacteristic:`（BLE、触摸板配置）、`writeHidGunConfig:gunConfigData:withCharacteristic:`（BLE 压枪配置）、`changeHidConfigIndex…`（BLE，1 字节 → 但与 K3 的关系见 §3.3）、`change_areaB_to_areaA…`、`parseCommand:`、`writeHidConfig:fmVersion:`。Android 是否一一对应未核（不在本轮用户问的「音频/辅助触控/随机点击」范围）。

---

## 3. 直接回答「是不是也应该实现？」

### 3.1 分层结论

- **A 类：现在可安全实现——没有。**
  理由：要「安全实现」必须满足 AGENTS §2.1——协议唯一基准是 Android 一手源码。凡是 Android 没有的、iOS 才有的，都不满足；其中少数 Android USB 有（D 类），但那是 USB 路径不是 BLE、也不能搬到 BLE。剩下的不是 K5 专属就是 iOS 系统指针专属。
- **B 类：待证——随机点击范围（以及同组的方向随机），下轮最多做一件。**
  用户价值：能做「随机点击范围」的滑杆对喜欢「随机压枪/随机抖动」的玩家可能有意义，且它非 K5 也能显示 → 说明 iOS 的 K3/非 K5 层级确实有这条 UI。但证据止步于「iOS 的 USB 类里有命令 + UI 有入口」，**没有证据表明 K3 的 BLE 固件认这条命令**。
- **C 类：明确不做——其余全部**（工作间隔、音频、亮度/显示、辅助触控、回中延迟、flash log、设备日志、K5 系列、`setNewBle2Mode`、OAD）。
  尤其：音频/亮度/显示/日志是 **K5 专属**；辅助触控/回中延迟是 **iOS 系统鼠标指针**的补丁；`switchHidMode/ReportMode` 是 **2541 芯片**；`query*` 是 **Android USB 已有**；OAD 是红线。

### 3.2 「专业模式只读探测/诊断」能不能先加？

**不建议。** 两点：

1. **这些读不是"只读"**：`readDeviceWorkInterval`、`readRandomDelta`、`readFlashLog` 等全是 `dataWithBytes:length:` + `sendPackData:`（`sendPackData` 走 `writeData:`）→ 发读请求本身就是向设备写一条命令。唯一「纯读」的是被动读已订阅特征值，而本轮 xref 扫描未见这些命令的 BLE 入口（iOS 侧只追到 USB 链）。
2. HOS 目前没有任何这些命令的 BLE **特征值/帧格式**依据：`XyUuids.ets` 里只有 2001/2102/2103/2010/2011/2100（`common/XyUuids.ets:19-25`），`HjBleCentral` 里搜不到 `workinterval|randomdelta|audio|assistive|flashlog`（0 命中）。在未证前把 USB payload 写到 BLE 写特征值（如 0x2102）属于猜协议——0x2001/0x2010 的教训就在前面。

**可做但价值有限**：专业模式里加一个**纯文字**的「iOS 独有、未证实、未实现」列表（不写设备、只读教）。本轮 Lead 主做别的修复，我建议**不做**（不影响 K3 玩家；不如把时间留给 F1 的 BLE 证据）。

### 3.3 对 docs/24 的修正 / 提醒

- §X3 的「Android 反编译源码中搜不到等价物」要按 §0 第 2 点修正 4 项：`switchReportMode`、`queryDeviceStatus`、`queryUpdaterStatus` 都有 Android USB 等价类；`switchHidMode`/`switchReportMode` 其实是 2541 芯片路径（不是 K3 HID 模式）。
- §X3 要补一句「这些方法所在的 `ZWMfiController` 走 `EADSessionController`（USB/MFi），不是 BLE」——否则下任会以为是 BLE 缺口。
- **docs/24 F1（0x2010 写）**：`writeGunConfigIndex:` 在 ZWMfiController（USB）；`changeHidConfigIndex:device:withCharacteristic:` 这个 BLE 入口本轮 xref 只见 `ZW2541Controller`（芯片控制器）。→ 下轮要加「设为当前档」前，**先证明 K3 的 BLE 路径确实会走到 0x2010 写**（否则这条 F1 可能要降级）。这不是本轮结论，只是给 Lead 的复核线索。
- docs/25 §4「0x2010 写、0x2001 未做」的边界仍成立（本轮未改任何代码）。

---

## 4. 下轮前置条件与验证步骤（若要做 B 类「随机点击范围」）

**前置条件（全部满足才动代码）**：

1. **静态**：Ghidra（或本机 Capstone 定点）确认这两件事之一 —— (a) iOS 的 BLE 路径里存在对 `writeRandomDelta`/`readRandomDelta` 的调用（现在只见 USB/SendPackData 链）；或 (b) K3 的 BLE 特征值（0x2102? 0x2011? 其它?）确实会接收 `01 18 …` / `01 19` 这类 payload。**没有这一步就不要猜写哪个特征值。**
2. **真机**：K3（固件版本记录清楚）+ 能回退（A/M 已有备份能力）。
3. **恢复方案**：先读当前的 random range（若读通道成立）；读出失败 = 不写。写入失败/异常 → 立刻写回原值并重启设备。

**A/B 步骤（若前置满足）**：

- 记录基线：现有 4 组压枪值、映射、`0x2010` 当前档、以及（若能读）`randomDelta` 的 X/Y（应等于「随机点击范围: (%d, %d)」）。
- 单项变量：只写 X/Y（例如 (0,0) → (30,30)），**不改别的**；写后回读（同一个读方法）确认；在「键位测试/诊断」里看是否生效；重启设备后再读一次。
- 对照：写回原值；重启；再读；在游戏里确认行为回到基线。
- 记录：写入值、读回值、异常码、是否掉线、重启后值是否保持。

**目前不能直接给出「怎么写」**：并不知道 K3 的 BLE 侧该写哪个 UUID、要不要剥 `E3E3` 头、要不要先切 CONFIG。**所以 §4 只能写在证据之后执行**——这也是「待证」而不是「下轮直接实现」的原因。

---

## 5. 反汇编证据（地址 / 指令）

> 所有地址均为 armv7 段。`imp` 来自 `otool-ov` 的 `imp 0x…` 去掉 Thumb 位。opcode 由 Capstone 解出。

### 5.1 `sendPackData:`（0x2504e2）— 帧头 + EADSession

```text
00250506: adds r0,#4                   ; [data length] + 4
00250518: strb.w r0,[sp,#2]            ; totalLen 低字节
00250520: movw r2,#0xe3e3; 0x250524 strh.w r2,[sp]   ; 头 2 字节 E3 E3
00250530: lsrs r0,r0,#8
00250532: strb.w r0,[sp,#3]            ; totalLen 高字节
0025053a: blx  objc_msgSend            ; [NSMutableData dataWithBytes:length:]  (selector 0x2c2367)
00250550: ... 'appendData:'            ; 追加原 data
00250570: ... 'sharedController'       ; 类对象 0x376b50 (= EADSessionController，otool-ov:140468)
00250594: ... 'writeData:'             ; EADSessionController 的 0x2d023a (otool-ov:140483)
```

### 5.2 命令号（payload，不含 E3 E3 头）

| 功能 | 写 | 读 | 关键地址 |
|---|---|---|---|
| 设备工作间隔 | `01 03 <v>` | `01 05` | 0x2519d8 / 0x251a4a |
| 鼠标工作间隔 | `01 04 <v>` | `01 06` | 0x251abe / 0x251b2c |
| 辅助触控开关 | `01 13 <v>` | `01 07` | 0x251c48 / 0x251ca2 |
| 回中延迟 | 裸帧 `E3 E3 0A 00 01 14 <u32 LE>`（10B） | `01 08` | 0x251cde / 0x251de8 |
| 随机点击范围 | `01 18 X Y 00 00`（6B） | `01 19` | 0x25221a / 0x2522f4 |
| 方向随机 | `01 1c …`（较长，未全解析） | `01 1d` | 0x25267c / 0x252430 |
| 音量 | `04 71 <v>` | — | 0x252062 |
| EQ 写 | `04 72` + 5×u32（总 26B 模板） | — | 模板 0x2fbf48 |
| EQ 读 | — | `04 73` | 0x252006 |
| 音效开关 | `04 75 <v>` | `04 76` | 0x25253e / 0x252488 |
| flash log | — | `02 51` | 0x2524e0 |
| queryDeviceStatus | — | `02 50` | 0x2518f0 |
| queryUpdaterStatus | — | `03 55` | 0x251948 |
| 读设备类型 | 裸帧 `E3 E3 06 00 02 49`（6B） | — | 0x25233a |
| `switchHidMode` / `switchReportMode` | `01 02 <v>` | — | 0x251b90 / 0x251bec |
| `writeK5GunMode:` | `01 1a <v>` | — | 0x2523d8 |

- 读方法同样走 `sendPackData:`，所以「读请求」也是一次写。
- `writeMouseViewResetTime:` 是唯一一个不走 `sendPackData:` 而自己拼 10 字节裸帧的（0x251cde 起），头直接写 `0xe3e3` 与 `0x000a` 长度。

### 5.3 UI 门控（`ZWBTDeviceAdvancedSettingsViewController viewDidLoad`，0x125ad8）

```text
00125f3e: cmp r0,#0
00125f40: beq.w 0x126238        ; isK5 == 0 → 非 K5 分支
...
0012625c / 0012628c / 001262b8 / 001262dc / 00126304 / 00126354:
    setHidden:1   on  volContentView / brightnessContentView / modeTypeContentView /
                       shootPressSettingModeContentView / audioContentView / deviceLogButton
00126326: setHidden:0  on randomClickRangeValueLabel
```

- `isK5` 分支（0x125f44 起）为 K5 设置各 label 文案；非 K5 分支只做上面的隐藏/显示。

### 5.4 selref xref 扫描（方法调用点）

- 用 selrefs（`otool-ov:156985` 起；节地址 0x3681f0）算出：`writeDeviceWorkInterval:`→0x36e214、`writeAssistiveTouchSwitch:`→0x36e21c、`writeMouseViewResetTime:`→0x36e220、`writeAudioVolume:`→0x36e224、`writeAudioEq:`→0x36e228、`writeRandomDelta:`→0x36e230、`switchHidMode`→0x36e304、`switchReportMode`→0x36e308、`setNewBle2Mode:…`→0x36e33c。
- 全 `.text`（0x97e0，0x2847fc 字节）Capstone 扫描的命中：X3 的写方法都只在 `ZWGameControllerManager` 的对应 wrapper 里被引用（0x26968c 等）；`switchHidMode`/`switchReportMode` 只在 `changeChannelMode:withDevice:`（0x270eb2/0x270fc8）；`setNewBle2Mode` 只在 `ZWNewBle2Controller` / `ZW2541Controller`。
- `changeHidConfigIndex:device:withCharacteristic:`（selref 0x36e5a8）的 xref 只有 0x2825ce（`ZW2541Controller initSelf`）与 0x2862f0（`ZW2541Controller writeHidConfig:`）；`changeHidConfigModeToiOSMode:withCharacteristic:`（0x36e5f4）同级。

---

## 6. 复现命令

```bash
# 1) 列出 ZWMfiController 的全部方法/行号（armv7 段）
awk 'NR>=132428 && NR<=132868 && /^            name /{print NR": "$3}' re/ios/dump/otool-ov.txt

# 2) 按名字找方法/属性
grep -nE 'name\s+0x[0-9a-f]+ (writeDeviceWorkInterval:|writeMouseWorkInterval:|writeAssistiveTouchSwitch:|writeMouseViewResetTime:|writeAudioVolume:|writeAudioEq:|readAudioEq|writeRandomDelta:|readRandomDelta|writeDirectionRandom:|readDirectionRandom|switchReportMode|switchHidMode|queryDeviceStatus|queryUpdaterStatus|readFlashLog|readDeviceType|writeK5GunMode:|setNewBle2Mode:device:withCharacteristic:)' re/ios/dump/otool-ov.txt | awk -F: '$1<163423'

# 3) 找 classref / 文案 key（en/th 是二进制 plist）
python3 - <<'PY'
import plistlib
d=plistlib.load(open('re/ios/dump/lproj/en.lproj/Localizable.strings','rb'))
for k in d:
    if any(s in k for s in ['发包间隔','随机点击','鼠标指针','辅助','IOS13','回中心','音量','亮度','显示模式']): print(k)
PY
grep -nE '出边界回中心延迟|鼠标指针呼出|速度（视角速度）|固件需升级' re/ios/dump/lproj/zh-Hans.lproj/HJMouseFPSView.strings

# 4) 确认 EADSessionController / sendPackData 类对象（otool-ov 行）
grep -n 'EADSessionController' re/ios/dump/otool-ov.txt | head
grep -nE 'name\s+0x[0-9a-f]+ (sendPackData:|sharedController)$' re/ios/dump/otool-ov.txt | head

# 5) Android 一级核对：命令号集合（其实是 USB 基类 akf 的 (cmd1,cmd2)）
grep -rhoE 'super\([0-9]+, [0-9]+' re/android/jadx/sources/z1 | sort | uniq -c
grep -nE 'compiled from: (UsbPacket|ReportModePacket|ReportModeParser|MainVersionPacket|MainVersionParser|UpdaterVersionPacket|UpdaterVersionParser)' re/android/jadx/sources/z1/{akf,akd,akm,ajy,akj,ake,akn}.java
grep -n '00002001\|00002102\|00002103\|00002010\|00002011\|00002100' re/android/jadx/sources/com/handjoy/utman/hjdevice/g.java
grep -rn 'ReportMode\|MainVersion\|UpdaterVersion' re/android/jadx/sources/z1 | head

# 6) 定点反汇编（本机没有 Ghidra 时）：
python3 -m pip install --target /tmp/r7-capstone capstone    # 5.0.9，仅临时用
# 之后按 otool-ov 的 imp(清 Thumb 位) 从 armv7 slice 读字节用 CS_ARCH_ARM/CS_MODE_THUMB 解码；
# __text 的 addr=0x97e0、offset=0x57e0（所以 file offset = addr - 0x4000；fat slice 偏移 0x4000 也一样）。
# 例：writeDeviceWorkInterval: imp 0x2519a5 → 0x2519a4
# 提示：otool -arch armv7 -tV 的线性扫描在 0x2519a4 失步（漏指令），不要只用它。
# 本轮临时脚本：/tmp/r7dis.py、/tmp/r7annot.py、/tmp/r7xref.py（不入库）。
```

---

## 7. 局限（如实）

- **未用 Ghidra**：以上 payload 是 armv7 指令级证据（movw 常量 + strb/strh + 调用顺序），不是伪代码；若编译器复用寄存器/有分支合并，个别字节可能读错（都标了「中/弱」）。**未真机验证**。
- **只看了 armv7**；arm64 的 `otool-ov` 段重复，没有逐条再核（若需要可用 arm64 imp 对同一 feature 再确认）。
- **「Android 无等价」是基于命令号集合与类名/语义 grep**（`super(1,3)`、`super(4,0x71)` 等；以及 audio/random/assistive/workinterval 关键词），不能 100% 排除被混淆成别的数值或其它通道的等价物。
- **`isK5` 之外的设备门控未穷举**（例如其它设备 type、固件版本码）。本文只写「非 K5 分支显式隐藏了什么」。
- 没有改 `docs/24`/代码/README（按约束）；上述「是否实现」是建议，最终由 Lead 定。
- 「iOS 独有」是相对于 `re/android/jadx/sources` 的判断；Android **USB** 的等价类在文中单列（D）。
