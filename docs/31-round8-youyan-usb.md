# 31 · 第八轮：幽眼 USB 支持（D4 / K5 / K6 / New K5）+ 新基准 1.30.3.3326 复核

> 触发：用户「我还有一台幽眼，是通过 usb 连接的，感觉不能局限于 k3……我到时候真机验证幽眼，记得不要有遗漏」；
> 之后用户上传新基准 APK `v1.30.3.3326` 并说「你前面改的几轮，等重新反编译后看看要不要再核对下」。
> 本轮重新反编译新包到 `re/android`（`bash tools/decompile.sh --skip-download`，exit 0），以新包为唯一协议基准；无真机。

## 0. 结论先行

1. **新基准**：`apps/android/zhiwan_1.30.3.3326.apk`（MD5 `ef5ae1e7fcbf60f147be3eda4cb567d6` 实测一致）已反编译；新包把 USB 一套重新混淆（`akf`→`aia`、`ajq`→`afz`、`ajp`→`afv`、`ajn`→`afs`、`aka`→`ahd`…），**帧格式不变**；USB 命令集从旧包 12 条扩到 **39 条**（工作间隔/音频/随机/朝向/flash log/K5 四档压枪等，与 iOS K5 命令号一致或更全）。
2. **新包把「幽眼」拆成两种连线**：
   - **D4 幽眼** = USB Accessory / AOA（`UsbManager.openAccessory`），`deviceType=259`（`HJDevice(afv)`）；
   - **K5（387）/ K6（388，PID 19254）/ New K5（389，PID 19255）** = USB Host bulk（`UsbManager.getDeviceList`），接口 class **255 / subclass 241 / protocol 1**（`afx.a(UsbDevice)`）。
   三条都走同一套 `afz`/`aia` 帧。所以本轮**两条线都实现**（不只 AOA）。
3. **重新反编译后核对的收获（重要）**：新包 `z1/zb.java`（旧 `HeaderConverter`）对 USB 写 **包头版本字节 3 / 4**（USB ≥ 8.10.10 → 3；K5 ≥ 31.10.496 或 K6/K7 ≥ 31.10.178 → 4；BLE 恒 2）。旧实现恒写 2 → 已给 `XiaoyaoCodec` 加 `headerVersion(dev)` 并在 `encode` 使用；`decode` 前导校验放宽到 2/3/4。BLE 不受影响（自检全绿）。
4. **新包确认的其它变化**：USB 宏槽位上限 `acx.java:32` `MACRO_KEY_LIMIT = isUsbDevice() ? 10 : 5`（旧包/旧文档写 5）；`KeysConverter` 为 USB 加了 240/241、type 26/27、K5/K6/K7 的 `(50-freq)*5`、withShoot 联动等编码分支——**这些编码扩展本轮未移植**（见 §5）。
5. **本轮交付**：`protocol/YouyanProtocol.ets`（帧 + 39 条命令 + 解析）、`ble/YouyanUsb.ets`（AOA + Host 两条传输、权限、热插拔轮询/读循环）、`ble/YouyanSession.ets`、`pages/YouyanPage.ets`（连接/信息/压枪/工作间隔/随机/音频/flash log/映射与宏写入）、首页入口 + 路由、诊断页自检、自检 45 条（`Youyan`）。build 0/0、lint 0/9、arkts 0 error（70 文件 / 22 warning）；自检 **Hj 105 / Xiaoyao 90 / Bridge 54 / Macro 79 / Edit 89 / Preset 70 / Youyan 45**。
6. **无真机**：USB 枚举/授权/读写、AOA vs Host 判别、K5 各命令实际响应，全部待用户真机验证（§6 清单）。

## 1. 设备识别（新包）

| 设备 | 连线 | deviceType | 证据 |
|---|---|---|---|
| D4（幽眼） | USB Accessory（AOA） | 259（3 \| 256） | `HJDevice.java:61-69`（`HJDevice(afv)`）、`afv.java:33-39`（先 `getAccessoryList()`）|
| K5 | USB Host bulk | 387（IC 20） | `afv.java:56-65`（PID 非 19254/19255 → K5）|
| K6 | USB Host bulk | 388（IC 22） | `afv.java:59-62`（PID 19254）|
| New K5 | USB Host bulk | 389（IC 23） | `afv.java:55-58`（PID 19255）|

- `isUsbDevice() = (deviceType & 256) != 0`（`HJDevice.java:137-139`）；`isK5K6K7()` = 387/388/389；`isK5()`=387；`isK6K7()`=388/389（`HJDevice.java:141-159`）。
- Host 匹配接口：`afx.a(UsbDevice)`：interfaceClass==255 && interfaceSubclass==241 && interfaceProtocol==1；in 端点 = direction 0x80（`afx.java:76-99`）。
- 旧包 `DeviceTypeWrap` 的「10→幽眼 / D4」是 UI 名索引，不是协议 deviceType；新包 `b.java:128` 显示名从「幽眼」改「D4」。
- Android `getDeviceList()` 取 list 第一个（`agd.b`），鸿蒙版收紧为「找 class 255/241/1 的接口」，避免误开别家 USB。

## 2. 日期：新包 USB 命令全表（`z1/*.java`；命令号 = (cmd1,cmd2) 十进制，wire 即 `cmd1 cmd2`）

| cmd1,cmd2 | wire | 类（新包） | 含义 / 负载 | 解析（响应） |
|---|---|---|---|---|
| 1,1 | 01 01 | `air` KeyMouseParser | 输入事件（按键/鼠标） | `air`（未在页面使用）|
| 1,2 | 01 02 | `aho` ReportModePacket | 1B：0=HID / 1=配置 | `aix` 仅日志 |
| 1,3 | 01 03 | `ahr` ReqDeviceWorkInterval | 1B 设备工作间隔 | — |
| 1,4 | 01 04 | `aht` ReqMouseWorkInterval | 1B 鼠标工作间隔 | — |
| 1,5 | 01 05 | `ahg` ReadDeviceWorkInterval | 读设备工作间隔 | `ait`：data[0] |
| 1,6 | 01 06 | `ahk` ReadMouseWorkInterval | 读鼠标工作间隔 | `aiw`：data[0] |
| 1,16 | 01 10 | `ahd` ParamsPacket | 映射（`XiaoyaoCodec.encode`，USB 尾 F0 00）| 无 parser / 无 ACK |
| 1,17 | 01 11 | `agp` GunPacket（D4 4B）/ `ags` K5GunPacket（7B：index,isSupport,isRepeat,power0..2）| 写压枪 | — |
| 1,18 | 01 12 | `agz` MacroPacket | `[slot 0起] + aby.c()` 宏字节 | — |
| 1,20 | 01 14 | `ahb` MouseViewResetTimePacket | `[v0,v1,v2,0]` 24 位 ms | 无读命令 |
| 1,21 | 01 15 | `ahi` ReadGunPacket（D4 空）/ `agu` K5ReadGunPacket（+index）| 读压枪 | `aiu`（D4 4B）/ `aik`（K5：index,isSupport,isRepeat,power0..2）|
| 1,23 | 01 17 | `ahh` ReadGunIndexPacket | 读当前档（D4）| `aiv`：data[0]（0 起）|
| 1,26 | 01 1A | `agx` K5SupportModePacket | 1B K5 支持模式 | — |
| 1,28 | 01 1C | `ahv` ReqRandomPacket | 16B：`00 00 00 00 01 01 01 01 01 01 <v> 01 01 01` | — |
| 1,29 | 01 1D | `ahm` ReadRandomPacket | 读随机点击 | `aij`：data[10]=值，data[13]≥5 → testing |
| 1,30 / 1,31 | 01 1E / 1F | cursor 响应 | K5 指针坐标/状态（未显示）| `aie` / `aif` |
| 1,32 | 01 20 | `ahx` ScreenRotationPacket | 1B 旋转 | — |
| 1,33 | 01 21 | `agr` K5FourSupPacket | 四指/连发支持（结构复杂，未接 UI）| — |
| 1,34 | 01 22 | `agq` K5AIModePacket | bool 1/0 | — |
| 1,35 | 01 23 | K5SupForceParser `ail` | 压枪回执 | `ail`：data[1]=值，data[2]≠0 开关 |
| 1,36 | 01 24 | `agw` K5ReqForcePacket | 1B 压枪力度 | — |
| 1,37 | 01 25 | `agv` K5ReqAutoClickPacket | bool | — |
| 1,38 | 01 26 | `agt` K5GundownEnablePacket | bool 压枪总开关 | — |
| 1,39 | 01 27 | `ahw` ScenePacket | `(i<<4)\|1` | — |
| 1,40 | 01 28 | `agy` K6ReadSpeedPacket | 空 | — |
| 1,64 / 1,65 | 01 40 / 01 41 | `ahu` ReqOriPacket / `ahl` ReadOriPacket | 1B / 读朝向 | `aii`：data[0] |
| 1,66 / 1,67 | 01 42 / 01 43 | `ahy` ScreenScalePacket / `ahn` ReadScreenScalePacket | `[1, f32 x4, f32 x4]`（`ahy.a(true,f,1.0)`）| 无 parser |
| 2,80 | 02 50 | `aha` MainVersionPacket | 读主版本 | `ais`：data[0]=img, [1]=v0, [2]=v1, [3..4]=git LE |
| 2,81 | 02 51 | `agn` FlashLogLenPacket | 读日志长度 | `aig`：data[0..1] u16 LE |
| 2,82 | 02 52 | `ago` FlashLogPacket | addr u32 LE + len u32 LE | `aih`：文本 |
| 3,81 | 03 51 | `agl` ChangeImgPacket | 1B（升级相关，禁写）| — |
| 3,83 | 03 53 | `agm` DFUStartPakcet | 升级（禁写）| — |
| 3,84 | 03 54 | `ahc` OadPacket / `aib` DfuIndexParser | 升级（禁写）| `aib` |
| 3,85 | 03 55 | `ahz` UpdaterVersionPacket | 读升级器版本 | `aiy`：data[0]==2 时 data[1..2] u16 LE |
| 4,117 | 04 75 | `ahp` ReqAudioPacket | 1B 音频开关 | — |
| 4,118 | 04 76 | `ahe` ReadAudioPacket | 读音频开关 | `aid`：data[0] |
| 4,119 | 04 77 | `ahq` ReqAudioReversePacket | 1B（K6/K7）| — |
| 4,120 | 04 78 | `ahf` ReadAudioReversePacket | 读 | `aim`：data[0] |
| 4,121 | 04 79 | `ahs` ReqMicVolumPacket | 1B（K6）| — |
| 4,122 | 04 7A | `ahj` ReadMicVolumePacket | 读（K6）| `aio`：data[0] |

> 旧包（1.30.2）的 USB 命令只有：1,1 / 1,2 / 1,16 / 1,17 / 1,18 / 1,21 / 1,23 / 2,80 / 3,81 / 3,83 / 3,84 / 3,85（12 条，docs/28 §3.1）。新包新增 1,3..1,6、1,20、1,26、1,28..1,32、1,34、1,36..1,40、1,64..1,67、2,81/2,82、4,117..4,122 及响应解析类（`aga` 的构造里注册：`aik/aid/aim/aio/aii/aij/aig/aih/aie/aif/ail`）。
>
> **与 iOS K5 的对应**：iOS 的 `01 03/04/05/06`（工作间隔）、`01 14`（回中延迟）、`01 1c/1d`（随机/方向随机）、`04 75/76`（音效开关）、`01 22`（AI mode）等在新包中都有同命令号/近似负载；iOS 的 `04 71` 音量 / `04 72` EQ / `01 13` 辅助触控 / `02 49` readDeviceType 在新包中**没有**（新包以 04 75 音频开关替换）。**实现以新包 Android 为准**。

### 2.1 新旧类名对照（USB 部分；详见 docs/28-apk-1.30.3.3326-diff §4）

| 语义 | 旧包 | 新包 |
|---|---|---|
| UsbPacket | `akf` | `aia` |
| UsbConnectionStrategy | `ajq` | `afz` |
| HJUsbDeviceConnection | `ajp` | `afv` |
| AccessoryCommunicator | `ajn` | `afs` |
| HostCommunicator | （无） | `afx` |
| UsbParserManager | `akp` | `ajb` |
| UsbParser 基类 | `ako` | `aiz` |
| ParamsPacket / GunPacket / MacroPacket | `aka` / `ajw` / `ajx` | `ahd` / `agp`（D4）+ `ags`（K5） / `agz` |
| ReadGun / ReadGunIndex | `akc` / `akb` | `ahi`+`agu` / `ahh` |
| ReportMode / MainVersion / Updater | `akd` / `ajy` / `ake` | `aho` / `aha` / `ahz` |
| MainVersionParser / Updater / Gun / Index | `akj` / `akn` / `akk` / `akl` | `ais` / `aiy` / `aiu` / `aiv` |
| HeaderConverter | `acc` | `zb`（**新增版本字节 3/4 逻辑**）|
| KeysConverter | `acd` | `zc`（**新增 USB 编码分支**）|
| ConfigWriteParams | `abw` | `yv` |
| MacroTransfer / MacroWriteParams | `abx` / `aby` | `yw` / `yx` |

## 3. 本轮实现（文件）

| 文件 | 内容 |
|---|---|
| `protocol/YouyanProtocol.ets`（~640 行）| 帧：`buildFrame/buildCmd/parseFrame`（外层 `[totalLen u16][02 02]` + `E3 E3 [innerLen u16][cmd1][cmd2][data]`，`total=data+10`、`inner=data+6`）；`YouyanFrameReader` 流式切帧（半包/粘包/垃圾重同步）；全部 39 条命令 builder（PDF 见 §2）；解析 `parseMainVersion/parseUpdaterVersion/parseGun/parseGunIndex/parseK5GunConfig/parseRandomState/parseFlashLogLen/parseU8`；`encodeParams(cfg, screenMin)` 强制 `deviceType=259` + `strategyCode=3`（USB 尾 F0 00）；`K5GunConfig`/`RandomState` 模型 |
| `ble/YouyanUsb.ets`（~660 行）| USB 传输：`enumerate()` 先 `getAccessoryList()`（D4）再 `getDevices()`（class 255/241/1 → K5/K6/New K5，按 PID 19254/19255 判别）；`open()`：AOA → `hasAccessoryRight`/`requestAccessoryRight`/`openAccessory` → `fileIo.read/write(fd)`；Host → `requestRight(name)`/`connectDevice`/`claimInterface(force)` → `usbManager.bulkTransfer(pipe, epIn/out)`；单读循环（async，n=0 退避 20ms，异常退避/连续 10 次断开）、串行整帧写（AOA 短写循环；Host 校验写长）；`close()`：`closeAccessory` / `releaseInterface`+`closePipe`；generation 防旧循环复活 |
| `ble/YouyanSession.ets`（~512 行）| 会话：快照/订阅、连接/断开/中断、初始读（D4：主版本/升级器/工作间隔/压枪/当前档；K5：再读音频/随机/朝向/4 档 K5 压枪，K6 再加音频反向/麦克风）、设置读/写（工作间隔、回中延迟、随机、音频、朝向、AI、压枪）、flash log 分块（2,81 → 2,82，每块 ≤256B）、映射 `writeParams`、宏 `writeMacro`、`writeK5GunConfig`、各命令回包解析 |
| `pages/YouyanPage.ets`（~700 行）| 页面：连接/断开/刷新（1.5s 前台轮询检测拔出）、设备信息、压枪（D4 4 档 / K5 4 档×3 值）、USB 设置（工作间隔、回中延迟）、K5/K6 设置（音频开关、随机点击、AI 模式）、flash log、本地存档写入幽眼（映射 + 宏）|
| `pages/Index.ets` / `common/AppConst.ets` | `RouteName.YOUYAN='youyan'`；首页 `usbEntry()` 入口（未连接/已连接两处）；`destBuilder` 分支 |
| `pages/DiagnosePage.ets` / `protocol/YouyanSelfTest.ets` | 诊断页新增「幽眼 USB 协议自检」卡片；45 条自检（帧、命令负载、解析、切帧、常量、headerVersion）|
| `protocol/XiaoyaoCodec.ets` | `headerVersion(dev)`：BLE→2；USB ≥8.10.10→3；K5 ≥31.10.496 / K6/K7 ≥31.10.178→4；`encode` 使用；`decode` 前导接受 2/3/4 |
| `protocol/EditCodec.ets` | `validate` 放行 `(deviceType & 256) != 0`（259/387/388/389 不再判「型号越界」）|

### 3.1 关键字节口径

- **Params 负载**：`XiaoyaoCodec.encode(cfg)`（旧包已逐字节对齐）；USB 设备 `deviceType ≠ 4` → 鼠标段照写；尾部 `F0 00` 由 `(deviceType & 256)` 决定；USB `supportRepeatSupport` 恒 true（`XiaoyaoCodec` 已实现）。
- **包头版本字节**：`zb.java` → 见 §0-3。
- **D4 压枪**：`(1,21)` 回 data[0..3] → 4 档；`(1,17)` 写 4B；`(1,23)` 回 data[0] 当前档（0 起，UI 显示 +1）。
- **K5 压枪**：`(1,21)` data = index（0..3）→ 回 `[index, isSupport, isRepeat, power0, power1, power2]`；写 `(1,17)` 7B（`ags`：index, isSupport, isRepeat, power0..2）。`aga.e()` 连接读 4 次 `agu(0..3)`。
- **工作间隔**：写 `(1,3)/(1,4)` 1B；读 `(1,5)/(1,6)` → data[0]。
- **随机点击**：写 `(1,28)` 16B 模板（`ahv` 构造）；读 `(1,29)` → a[10]=值、a[13]≥5 → testing。
- **回中延迟**：写 `(1,20)` `[v0,v1,v2,0]`（24 位 LE）；新包无读命令。
- **音频**：开关 `(4,117)` / 读 `(4,118)`；K6 音频反向 `(4,119)/(4,120)`、麦克风 `(4,121)/(4,122)`。
- **flash log**：长度 `(2,81)` → u16 LE；读 `(2,82)` addr u32 + len u32（LE）。
- **宏**：`(1,18)` = `[slot]+宏字节`（新包 `acx.java:32` USB 宏上限 10；`MacroCodec` 的 BLE 250B 上限不适用于 USB，`aby` 缓冲 300B）。

## 4. 重新反编译后的「前几轮核对」

| 核对项 | 结果 |
|---|---|
| `python3 tools/collect-audit-refs.py` | 新包后 1 个引用缺失：旧类 `DragViewConfigKeyShotAssist`（新包叫 `DragViewConfigKeyShotAssistUtman`）→ 已改正，**213 个引用全命中** |
| Node 自检（新包 + 本轮改动）| Hj **105/105**（用户新加 D4 识别 3 条）、Xiaoyao 90/90、Bridge 54/54、Macro 79/79、Edit 89/89、Preset 70/70、Youyan 45/45 |
| BLE 协议是否受新包影响 | 抽查 `zb.java`：BLE 恒写版本字节 2（与旧一致）；`XiaoyaoCodec` 全部既有自检通过；未对新包做逐类全量 diff（docs/28-apk 的对比结论是「BLE 无破坏性变更」，本轮**未逐条复核其全部附件**）|
| **新包带来的真实差异** | USB 包头版本字节 3/4（旧实现恒 2）→ 已改（§0-3）；USB 宏槽 10（旧 5）→ `YouyanConst.K5_MACRO_SLOTS=10`；USB 命令集 12→39；D4 设备名由「幽眼」改「D4」（用户已改 `HjConst`）|
| 文档中的旧类名 | docs/13–19、22、28 等引用的都是旧包类名（历史快照）；docs/28 已加「基准说明」指向本文 §2.1 的新旧对照；后续新代码用新类名 |
| **未核对项（如实）** | 新包 `KeysConverter`（`zc`）对 USB 的新编码分支（240/241、type 26/27、K5/K6/K7 的 `(50-freq)*5` repeat 公式、withShoot 联动）**没有移植到 `XiaoyaoCodec`**；新包 K5/K6 其它命令（四指 1,33、场景 1,39、屏幕缩放 1,66/1,67、旋转 1,32、K6 速度 1,40 等）协议层有 builder，UI 未接；`MacroStore/MacroCodec` 的 5 槽/250B 限制仍按 BLE 写；`EditCodec.validate` 的 259 放行是本轮新增（页面用 `EditCodec.toXy` + `encodeParams` 强制 259）。**这些属已知缺口，不影响 D4 四档压枪/工作间隔/映射写入的基本路径**。|

## 5. 未做 / 边界（如实）

- **无真机**：AOA 授权弹窗、K5 USB Host `requestRight/connectDevice/claimInterface/bulkTransfer` 实际行为、端点方向、read 阻塞语义（docs/30 §3.3 未文档化）、各命令的回包格式（依据新包源码）均待用户真机验证。
- **KeysConverter USB 扩展未移植**（见 §4）：K5/K6 的按键编码（240/241、type 26/27、repeat 公式、withShoot）可能与我们写出的字节不同 → K5 映射写入前需先对照；D4 用旧编码即可（旧包/new 包对 D4 的基础路径未变）。
- **USB 映射无回读/ACK**：`(1,16)` 发出即成功（新包 `ys.a(abw)` USB return 0 在判空之前），页面文案已明说「USB 无回读校验，请到游戏中测试」。
- **宏槽 10**：协议层常量 10，但 `MacroStore.validateForWrite` 仍按 BLE 5 槽限制；USB 用 5 个宏以内不受影响。
- **`MacroCodec.MAX_BYTES=250`** 仍按 BLE 的 adl 限制；USB `aby` 300B（未放开）。
- K5 四指支持（1,33）结构复杂（`FourTimeFireSupBean`）、AI 模式/压枪总开关/自动点击等的 UI 只接了「AI 模式（开）」一个按钮，其余仅协议函数。
- K5 gun `isSupport/isRepeat` 的语义（是否支持/是否连发）未在 UI 文案细化；`(1,17)` K5 写 7 字节时 `isSupport/isRepeat` 沿用读到的值（若没读到则 0）。
- 无真机前不宣称「完成」：§6 的真机验证清单必须由用户走一遍。

## 6. 用户真机验证清单（幽眼 USB）

1. 插线 → 首页「USB 幽眼」→ 页面显示检测到型号（D4/K5/K6/New K5）与 USB 标识；点「连接 USB 幽眼」→ 系统授权弹窗 → 允许 → 显示已连接。
2. 看「设备信息」：固件版本应等于设备实际版本（v0.v1.git），升级器版本非 -1。
3. D4：压枪 4 档读出原值 → 改一档 → 保存 → 重新「刷新设置」→ 看是否回读为新值；游戏里看力度变化。
   K5：4 档各 3 个 power → 逐档保存 → 刷新 → 回读一致；游戏里验证。
4. 工作间隔：读当前值 → 改 → 发送 → 刷新 → 回读；鼠标回中延迟：写后观察游戏内表现（无读回）。
5. K5/K6：音频开关切换 → 刷新回读；随机点击范围写后刷新看 a[10]；朝向值读。
6. flash log：点「读取日志长度」→ 应显示长度并陆续收到日志 hex。
7. 映射写入：先在编辑器「保存到本地」一个简单映射（少键位）→ 幽眼页「写入幽眼」→ 提示「已发送…USB 无回读校验」→ 游戏中验证按键；跨游戏先试 1 个键。
8. 拔出数据线 → 页面应在 1–2 秒内显示「未检测到」并回到未连接；重新插上能再次连接。
9. 若 K5 映射写入后按键错乱：怀疑 §4 未移植的 KeysConverter USB 扩展，先停下并反馈。

## 7. 验证（本轮，main 含新包 + 本轮改动）

```text
md5 apps/android/zhiwan_1.30.3.3326.apk = ef5ae1e7fcbf60f147be3eda4cb567d6（与 issue #90 一致）
bash tools/decompile.sh --skip-download → exit 0（re/android 重建）
python3 tools/collect-audit-refs.py → 213 个引用全命中
devecocli build → BUILD SUCCESSFUL，0 Error / 0 告警
devecocli check lint → 0 error / 9 warning
devecocli check arkts → 0 error（70 文件 / 22 warning）
Node 自检 → Hj 105 / Xiaoyao 90 / Bridge 54 / Macro 79 / Edit 89 / Preset 70 / Youyan 45
validate-catalog.py → ALL OK；build-catalog.py --check → OK
```

## 8. 复现 / 入口

- 新包反编译：`bash tools/decompile.sh --skip-download`（默认读 `apps/android/zhiwan_1.30.3.3326.apk`）。
- 自检：`entry/src/main/ets/protocol/YouyanSelfTest.ets`（`runYouyanSelfTest`），诊断页「幽眼 USB 协议自检」卡片。
- 关键协议源码：`re/android/jadx/sources/z1/{aia,afz,afv,afs,afx,aga,agb,ajb}.java`、`com/handjoy/utman/hjdevice/{HJDevice,c}.java`、`z1/zb.java`。
- 旧包基线（历史）：`docs/28-youyan-usb-android-baseline.md`、`docs/29-youyan-ios-k5-features.md`、`docs/30-harmonyos-usb-accessory.md`。
