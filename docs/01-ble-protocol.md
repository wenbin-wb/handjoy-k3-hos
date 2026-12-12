# HandJoy 键鼠外设 BLE 协议规格（逆向结论）

> 目标 APK：`zhiwan.apk`，包名 `com.sta.mz`，应用名 HandJoy 键鼠配置工具（内部代号 utman / zhiwan）。
> 证据均来自反编译源码：`re/jadx/sources/`（主 DEX）与 `re/jadx/sources/` 内 `z1.*`（混淆后的协议栈，来自 classes2.dex）。
> 文档日期：2026-12-11。凡标「未确认」者为静态分析未闭环处。

---

## 0. 结论速览

| 项 | 结论 |
|---|---|
| 连接方式 | BLE GATT（非标准 HID 通路）。设备同时具备标准蓝牙 HID 能力，但手柄/键鼠的**输入数据走自定义 GATT 特征值** |
| 绑定 | 需要系统配对（`createBond`），并尝试绑定 Android HID Host Profile（`d.java:376-394`） |
| 协议代际 | **V1（0xFF00 服务，带帧头 0x67 + 校验和）** 与 **V2（0xFFF0 服务，按特征值语义化）** 两套，按设备型号选择 |
| 输入上行 | V1：`0xFF01` notify 每帧 `67 len cmd payload… chk`；V2：`0xFFF2`/`0xFFF3` notify（每特征值独立语义） |
| 命令下行 | V1：写 `0xFF04`（同样 0x67 帧）；V2：写 `0xFFF6`/`0xFFF9`/`0xFFF7` 等语义化特征值 |
| 设备信息 | 固件版本（0xDC=220）、IC（220 子帧 2）、固件镜像信息（220 子帧 4）、序列号（0xDA=218）、连接参数（0xAD=173） |
| 键值体系 | 设备上报的是**按位图压缩的内部键码**（210-241/290-297/300-329/500-527/600-625/650-677），再由 `KeyCode` 映射成 `HjKeyEvent.KMC_*` 常量 |
| 固件升级 | 两条路径：Nordic nRF5 Secure DFU（`00002000-…` 一族按钮特征值）+ 自研 Chip559 OAD（`F000FFD0-0451-4000-B000-000000000000`） |
| 可移植性 | GATT 连接与收发、帧格式、键码表均可在鸿蒙用 `@ohos.bluetooth.ble` 平移；但**逐命令的离线解析细节需按真机日志校准**（本规格已尽力对齐，仍有 6 处待真机确认，见 §10）。BLE 不是鸿蒙端的主要障碍 |

---

## 1. 设备识别：蓝牙名 → 设备类型

应用不依赖厂商 ID，而是**按广播名（BT name）匹配型号**，再据此选择协议策略类。

| 蓝牙名（前缀匹配，忽略大小写与空格） | 型号 | `getDeviceType` | 策略类（z1.*） | 协议代际 |
|---|---|---|---|---|
| `HandJoy M2` | M2 | 1 | `ade`（NProStrategy 默认） | V1 |
| `HandJoy nPro` / `HandJoy Pro` / `HandJoyn` / `HJ npro2` | nPro | 2 | `ade` | V1 |
| `HJ kmax` / `STK M` / `HJ D3` / `HJ D4` | Kmax / D3 / D4 | 3 | `add`（V1）/ `adh`（V2, deviceType==3 且 `y==true`） | V1+V2 |
| `HJ D4`（广播名恰为 `D4` 时） | D4 | 10（`DeviceTypeWrap` 特判） | 同上 | V1+V2 |
| `HJ tmax` | Tmax | 4 | `adg`（V1）/ `adk`（V2） | V1+V2 |
| `HY01` | HY01 触摸板 | 5 | `adb` + `packet.v1.b`（HYPad 状态机） | V1(SDK 变体) |
| `HJ King1` / `HJ K3` | King1 / K3 | 6 | `adc`（V1）/ `adj`（V2） | V1+V2 |
| `HSPro` | HSPro | 7 | `ada`（自研 10 字节触摸点报文） | V1 变体 |
| `HJ Xmax` / `HJ Nano` / `Handjoy-X` | Xmax / Nano | 8 | `adm`（V1）/ `adn`（V2） | V1+V2 |
| `^HJ \w+ +U[0-9a-fA-F]{3}$` | OAD 升级模式设备 | —（`devSubType=31`） | `adf`（OAD 策略） | — |
| `^HJ \w+ +D[0-9a-fA-F]{3}$` | DFU 模式设备 | —（`devSubType=32`） | `adf` | — |

证据：`re/jadx/sources/com/handjoy/utman/hjdevice/a.java:71-98`（`getDeviceType`）、`a.java:34-43` 与 `100-106`（子类型正则）、`b.java:34-57` 与 `99-124`（型号→显示名）、`hjdevice/d.java:255-313`（策略选择）。

> 注：`a.java:14-32` 的 `a(int)/b(int)/c(int)/d(int)/g(String)` 在本 APK 中恒返回 `false`，属被裁剪的机型判定，不影响协议。

---

## 2. GATT 结构

### 2.1 V1（旧代：0xFF00 服务 + 0x67 帧）

| 角色 | UUID | 名称/用途 | 证据 |
|---|---|---|---|
| Service | `0000FF00-0000-1000-8000-00805F9B34FB` | 主服务 | `hjdevice/g.java:10`、`z1/ade.java:33` |
| Char | `0000FF01-…` | **设备→App 输入数据**（notify，帧格式见 §3） | `g.java:11`、`ade.java:36` |
| Char | `0000FF04-…` | **App→设备命令写**（write，帧格式见 §3） | `g.java:13`、`ade.java:37` |
| Char | `0000FF02-…` | 高频通道（速度更快的输入流 / HY01 触摸板） | `g.java:12`、`ade.java:38` |
| Service | `0000180F-…` | 电池服务 | `g.java:8` |
| Char | `00002A19-…` | 电池电量（notify/read，uint8） | `g.java:9`、`d.java:433-436,460-466` |
| Descriptor | `00002902-…` | CCCD（开/关通知） | `g.java:36`（`new UUID(…)` = 0x2902）、`d.java:592-606` |

### 2.2 V2（新代：0xFFF0 服务 + 语义化特征值）

| Char UUID | 方向 | 用途 | 证据 |
|---|---|---|---|
| `0000FFF2-…` | 设备→App notify | 摇杆 + 键位位图（V2 键盘/摇杆合帧） | `adi.java:35`（UUID 见 `g.java:15`）、`z1/afy.java` |
| `0000FFF3-…` | 设备→App notify | 主力数据通道（D3/King 键鼠合帧） | `adi.java:36`（`g.java:16`）、`z1/afw.java` |
| `0000FFF9-…` | 双向 | BLE 连接参数读写（interval/latency/timeout，uint16 小端） | `adi.java:37`（`g.java:17`）、写 `adi.java:123-126` / 读 `adi.java:128-131` |
| `0000FFF5-…` | 读 | 请求固件/硬件信息（帧同 V1 cmd=220） | `adi.java:38`（`g.java:18`）、`adi.java:103-106` |
| `0000FFFC-…` | 读 | 读取序列号（16 字节 ASCII） | `adi.java:39`（`g.java:19`）、`adi.java:109-112` |
| `0000FFF6-…` | 写 | 连接方式 / 手机类型（16 字节，首字节可用） | `adi.java:40`（`g.java:20`）、`adi.java:115-120` |
| `0000FFF7-…` | 读写 | 手机类型（1 字节）；V2 Kmax 型号会先读它 | `adi.java:63-67`（`g.java:21`）、`z1/adh.java:86-92` |

> V2 的 `0xFFF0` 服务里还定义了 `0xFFF2..0xFFF7/0xFFF9/0xFFFC` 全族（`g.java:14-21`），不同型号用到的子集不同；探测时按「有多少用多少」策略实现最稳。

### 2.3 其他 UUID（固件升级 / 兼容判断）

| UUID | 含义 | 证据 |
|---|---|---|
| `00002000-e619-419b-bc43-821e71a409b8` … `00002006-…` | Nordic nRF5 Secure DFU 控制/数据点对（DFU 服务 `00002000`，包 `00002002`，控制 `00002001`，选择 `00002004` 等） | `g.java:22-28` |
| `00002100-…`、`00002102-…`、`00002103-…`、`00002010/2011` | DFU 附属（按钮状态/版本等） | `g.java:29-33` |
| `e38e721e-36e0-4a99-9256-c5a8d46f3da6`、`a71eb84e-2ab5-4c00-8581-8fe418b60856` | 私有无线/升级服务 | `g.java:34-35` |
| `F000FFD0-0451-4000-B000-000000000000`（服务）/ `F000FFD1…`（notify）/ `F000FFD2…`（write） | Chip559 自研 OAD（IAP 块传输） | `z1/adq.java:34-36` |
| `F000FFD0` 服务是否存在 | 用于判定设备是否「USB 兼容固件」：`setUsbCompat(getService(adq.q) != null)` | `hjdevice/d.java:439` |

---

## 3. V1 帧协议（0x67 帧）

### 3.1 帧格式

```
+------+-------+-------+------------------+-------+
| 0x67 | LEN   | CMD   | PAYLOAD (0..n)   |  CHK  |
+------+-------+-------+------------------+-------+
  1B     1B      1B      LEN-4 字节         1B
```

- `LEN` = 整帧字节数 = payload 长度 + 4；解析侧要求 `LEN < 127`，并要求 `LEN <= 缓冲区剩余`。
- `CHK` = 从第 0 字节累加到 `payload` 末字节（`payload` 不含 `CHK` 自身），按 uint8 截断。
- 数值字段默认 **小端**（`aej.b(int)` 先写低字节）；个别字段为大端（见各命令说明）。

构造（发送）：`packet.v1.a(int cmd, int payloadLen)` → `[0x67][len][cmd][payload…][sum]`；证据 `com/handjoy/utman/hjdevice/packet/v1/a.java:12-34`。
解析（接收）：`packet.v1.d` 三段校验（magic + 长度 + 校验和）后按 `CMD` 分发；证据 `packet/v1/d.java:100-118`、`d.java:77-98`。

### 3.2 CMD 一览（设备 → App，来自 23 个 parser 的注册表）

| CMD | 十进制 | 含义 | 关键字段 | 证据 |
|---|---|---|---|---|
| 0xFE | 254 | **HY 按键帧**（32 位 bitmask，XOR 增量） | `payload[0..3]` = uint32 位图（**小端**，`aej.c()`→`all.b()`）；bit i → 键 `210+i` | `z1/afc.java:20-58`、`z1/all.java` |
| 0xFD | 253 | HY01 鼠标（相对位移 ×4） | `payload[0]=x`、`payload[1]=y`（int8，各自 ×4） | `z1/afe.java` |
| 0xFC | 252 | HY 左摇杆 | `payload[0..1]=X`、`payload[2..3]=Y`（uint16 小端；减 512、死区 25、÷4） | `z1/afd.java` |
| 0xFB | 251 | HY 触摸屏（绝对坐标） | `payload[0..4]`：x = (p3&0xF0)<<4 \| p1，y = (p3&0x0F)<<8 \| p2 | `z1/aff.java` |
| 0xFA | 250 | — | 未见注册（未确认是否使用） | — |
| 0xF9 | 249 | — | 未见注册 | — |
| 0xD7 | 215 | **通用键盘数据帧** | `payload[0]`=修饰键位图(bit0..7)、`payload[1]`=保留(须为 0)、`payload[2..7]`=6 个 HID usage | `z1/afi.java:38-96` |
| 0xD6 | 214 | **通用鼠标数据帧** | `payload[0]`=按键位图(bit0 左/bit1 右/bit2 中)、`payload[1..2]`=dx、`payload[3..4]`=dy（**int16 小端**）、`payload[5]`=滚轮（有符号，向上为负） | `z1/afq.java`（注册后覆盖 `afj` 同 CMD） |
| （214 备用） | — | 「键盘 HOST 接通用鼠标帧(D6)」 | 同一 CMD 214 的另一实现，被 `afq` 覆盖；其位移同样为 **int16 小端**（`a(a[2],a[1])` 先取低字节），区别在于按键位图按 8 bit 处理 | `z1/afj.java:60-92` |
| 0xBE | 190 | 触摸板类型设置（Absolute/Relative） | `payload[0]`=1 绝对 / 2 相对 | `z1/aeq.java`、`z1/aer.java` |
| 0xBD | 189 | 触摸板相对数据 | `payload[0]`=x（uint8）、`payload[1]`=y（取负后的 uint8）；**注意不是 int16** | `z1/afm.java` |
| 0xBF | 191 | 触摸板绝对数据帧 | `payload[0..4]`：`p1/p2` 同为 0 表示抬起；x=(p3&0x0F)<<8\|p1、y=p2\|(p3&0xF0)<<4，线性映射到 -1..1 | `z1/aev.java` |
| 0xDC | 220 | **硬件信息包**（多子帧） | `payload[0]`=子帧类型：0=版本（`payload[1]`=major, `payload[2]`=minor）、2=IC、4=固件镜像（`[1]`=AA/BB、`[2..3]`/`[4..5]`=checksumA/B 大端） | `z1/afb.java` |
| 0xDA | 218 | 序列号（16 字节 ASCII） | `payload[0..15]`=ASCII | `z1/afo.java` |
| 0xE0 | 224 | 大厅设置序列号（16 字节） | `payload[0..15]`=ASCII | `z1/afp.java` |
| 0xDD | 221 | 连接方式（BLE/HID）设置回包 | `payload[0]` = 0/1 | `z1/afa.java` |
| 0xAD | 173 | BLE 连接参数回包 | `payload[1..2]`=interval、`[3..4]`=latency、`[5..6]`=timeout（uint16 小端；`payload[0]` 恒跳过） | `z1/afn.java` |
| 0xAE | 174 | 当前 BLE 连接参数（只读查询） | 同 173 | `z1/afr.java` |
| 0xA6 | 166 | 「关闭鼠标 000 数据」 | 触发 `HJDeviceConnection.f()` | `z1/aez.java` |
| 0x97 | 151 | **刺激战场键位获取帧**（CJCZ keymap） | `payload[1]`=槽位号，随后 7 对 (page, code) 单字节 | `z1/aex.java` |
| 0x98 | 152 | 刺激战场键位设置回包 | `payload[1]`=槽位号 | `z1/aey.java` |
| 0x81 | 129 | **新按键数据帧**（32 位 bitmask） | `payload[0..3]` **混排大端**：`p2 \| p3<<24 \| p0<<16 \| p1<<8`；bit i → `650+i`（型号 2 用 `600+i`，型号 4/8 用 `500+i`） | `z1/afl.java:56-62` |
| 0x82 | 130 | **新摇杆数据帧** | `payload[0..7]` = 4×int16 小端：左 x/y、右 x/y（右 y 取负） | `z1/afk.java` |
| 0x9A | 154 | **King1 鼠标+键盘合帧** | `payload[0..5]` 按通用鼠标帧解析；键盘段起点为 **`payload[6]`**（源 `a(9,5)`，帧偏移 9 − 帧头 3），共 5 字节，首字节即修饰键位图 | `z1/afg.java:24-27` |
| 0x9B | 155 | **Kmax 鼠标+键盘合帧** | `payload[0..5]` 鼠标；键盘段起点同样为 **`payload[6]`**（源 `a(9,9)`），共 9 字节 | `z1/afh.java:24-27` |

> ⚠️ 表内 0xFA/0xF9 两个空号是从 `g.java:17-18` 存在但 `packet.v1.d` 注册表（`d.java:40-64`）中未注册推得，**未确认**设备是否真发。
> ⚠️ CMD 214 在两处注册（`afj` 与 `afq`），`SparseArray.append` 同键覆盖，实际生效为 `afq`（通用鼠标帧）。证据 `packet/v1/d.java:66-75`。

### 3.3 CMD 一览（App → 设备）

| 名称（类） | CMD | payload | 说明 | 证据 |
|---|---|---|---|---|
| `RequireFirmwareInfoPacket` (`aet`) | 220 | `[subType]`：0 版本 / 2 IC / 4 镜像信息 | 查询硬件信息 | `z1/aet.java` |
| `SerizeNoPacket` (`aeu`) | 218 | 无 | 查询序列号 | `z1/aeu.java` |
| `ConnectTypePacket` (`aep`) | 221 | `[0=BLE / 1=HID]` | **切换连接方式** | `z1/aep.java`、`ade.java:125-128` |
| `RequestConnprmPacket` (`aes`) | 173 | 5×uint16：`interval=12, interval2=12, reserved=0, latency=100, timeout=15` | 请求 BLE 连接参数 | `z1/aes.java`、`ade.java:137-140` |
| `Close0Packet` (`aeo`) | 166 | `[0]` | 关闭鼠标 000 上报 | `z1/aeo.java`、`ade.java:142-145` |
| `PadTypePacket` (`aeq`) | 190 | `[1 绝对 / 2 相对]` | 触摸板工作模式 | `z1/aeq.java`、`adg.java`(`g()`) |
| `CjzcRequestKeymapPacket` (`aen`) | 151 | `[slot]` | 读取设备内 PUBG 键位槽（与上行 0x97 同号） | `z1/aen.java`、`ade.java:151-153` |
| `KeyMapSetKmax` (`aem`) | 152 | 16 字节（`[0]=0`、`[1]=槽位`、`[2..15]`=7 组键码对） | 写 PUBG 键位槽（Kmax 系编码） | `z1/aem.java`、`hjdevice/d.java:703-709` |
| `KeyMapSetKing` (`ael`) | 152 | 16 字节（同上，编码函数不同） | 同上（King/D3 编码） | `z1/ael.java` |

> `ProgressBar`/`aei` 等为内部缓冲与超时工具，不属协议。

---

## 4. V2 语义化通道（0xFFF0 服务）

V2 不再用统一帧，而是「一个特征值一种语义」，解析器注册在 `z1/afs` 子类里，收到 notify/read 后按 UUID 分发。

| 特征值 | 解析器 | 数据布局 | 证据 |
|---|---|---|---|
| `0xFFF2` (notify) | `afy` | `[0]=左摇杆X(int8) [1]=左摇杆Y(int8) [2]=键位 bitmask` → bit i 映射键码 `i+4`，并做型号相关重映射（deviceType 8 时 10→6、11→10） | `z1/afy.java` |
| `0xFFF2`（Tmax） | `afz` | `[0..1]` 摇杆、`[2..3]` 触摸板绝对 xy、`[4..5]` = 16 位键位掩码（bit i → 键 `i+508`） | `z1/afz.java` |
| `0xFFF3` (notify) | `afw` | 14 字节键鼠合帧：前 6 字节按通用鼠标帧解析，后 8 字节按通用键盘帧解析 | `z1/afw.java` |
| `0xFFF9` (read) | `aga` | interval(0..1) / latency(4..5) / timeout(6..7)，uint16 小端 | `z1/aga.java` |
| `0xFFF5` (read) | — | 复用 V1 的 0xDC 帧内容（固件/IC/镜像信息） | `adi.java:103-106` |
| `0xFFFC` (read) | — | 16 字节序列号 ASCII | `adi.java:109-112` |
| `0xFFF6` (write) | — | 16 字节，byte0 = 连接类型 | `adi.java:115-120` |
| `0xFFF7` (read/write) | — | 1 字节手机类型（`request PhoneType`） | `adi.java:63-67` |

V2 的 `0xFFF5/0xFFFC` 读取结果仍按 V1 的 `0x67` 帧解析（这两个特征值里装的就是 V1 帧），因此**实现上可复用同一套帧解析器**。（证据：`adi.requireFirmwareInfo()` 只是发起 read，解析器 `afb`/`afo` 仍注册在 `packet.v1.d`。）

---

## 5. 连接与初始化时序

### 5.1 连接流程（两代通用）

```
1. connectGatt(context, autoConnect=false, callback)                        d.java:544-548
2. onConnectionStateChange(STATE_CONNECTED)
   ├─ 若未配对(bondState==10) → createBond()                                 d.java:376-378
   ├─ 延迟 1000~1500ms → discoverServices()                                  d.java:217-226, 250-253
   └─ 同时尝试绑定 HID Host Profile（隐藏 API 反射，见 §5.4）                  d.java:390-394
3. onServicesDiscovered(status=0)
   ├─ 记录 0x180F→0x2A19 电池特征值                                          d.java:433-436
   ├─ 判定是否带 0xF000FFD0 服务 → isUsbCompat                              d.java:439
   └─ 策略类.onServicesDiscovered()：取到特征值 → 延迟 1400ms 开通知          ade.java:31-46 / adi.java:37-51
4. setCharacteristicNotification(char, true) + 写 CCCD(0x2902)=01 00         ade.java:77-80, d.java:592-606
5. 延迟 400ms ~ 1000ms 后执行 initDevice()（下发查询/设置命令）
```

### 5.2 V1 初始化（`ade.a()`，`z1/ade.java:106-114`）

顺序：`requestConnprm`(写 0xFF04, cmd=173) → `requireSerizeNo`(cmd=218) → `requireFirmwareInfo`(cmd=220 sub=0) → `requestConnectType(0/1)`(cmd=221) → `requireFirmwareInfo(sub=2)`, `requireFirmwareInfo(sub=4)` → `close0`(cmd=166)。

各型号在子类里增补：
- Tmax/Xmax（`adg`）：额外发 `PadTypePacket(Absolute)`（cmd=190）。证据 `adg.java:21-26`。
- Kmax V2（`adh`）：`b(); i(); a(connectType); h(); c();` 其中 `i()`=读 0xFFF9，`h()`=读 0xFFF7。证据 `adh.java:44-52`。
- Xmax V2（`adn`）：初始化后再起线程每 500ms 读一次连接参数，共 5 次。证据 `adn.java:26-52`。

### 5.3 V2 初始化（`adi`/`adh`/`adn`）

写 `0xFFF9` = `{12,0, 12,0, 3,0, 100,0}`（interval=12, interval2=12, latency=3, timeout=100）→ **读 `0xFFFC` 序列号** → **读 `0xFFF5` 固件信息** → 写 `0xFFF6` 连接类型（16 字节）→ 再读 `0xFFF9` / 读 `0xFFF7` 手机类型（Kmax/Tmax 策略）。
证据：`adi.java:31-132`（继承自 `ade.java:106-114` 的 `e→c→b→a(connectType)→d→f` 执行序，`adi` 用 0xFFF0 服务覆盖各步实现）。

### 5.4 HID Host Profile 绑定（Android 专有）

`hjdevice/h.java` 通过 `BluetoothAdapter.getProfileProxy(..., HID_HOST)` 反射拿到 Profile 实例，并在连接后调用 `connect()`；`BluetoothHidHost` 是隐藏 API，需要 `BLUETOOTH_PRIVILEGED`（Manifest 已声明，`AndroidManifest.xml:4`）。
作用：让系统把设备识别为「已连接的 HID 主机」，从而 `getConnectionState()==2` 可用；**输入数据本身仍来自 GATT**。
证据：`hjdevice/h.java:28-60`、`hjdevice/d.java:390-394`、`AndroidManifest.xml:2-4`。
→ 鸿蒙侧不需要（也不存在）这一步，直接 GATT 即可。

---

## 6. 设备信息解析

| 信息 | 来源 | 解析 | 证据 |
|---|---|---|---|
| 固件版本 | cmd 220 子帧 0 | 2 字节 = `major.minor`（`DeviceVersionBean(int,int)`） | `afb.java:44-52`、`DeviceVersionBean.java` |
| IC 型号 | cmd 220 子帧 2 | 1 字节枚举 | `afb.java:53-58` |
| 固件镜像 | cmd 220 子帧 4 | `[abi: 0xAA=A / 0xBB=B][checksumA 2B][checksumB 2B]`，大端 | `afb.java:59-70`、`FirmwareInfo.java` |
| 序列号 | cmd 218 | 16 字节 ASCII（`"0000000000000000"` 为空值） | `afo.java`、`HJDevice.EMPTY_SN` |
| 电量 | 0x2A19 notify | uint8 | `d.java:460-466` |
| 连接参数 | cmd 173/174 或 0xFFF9 | interval/latency/timeout（单位 1.25ms / 10ms） | `afn.java`、`afr.java`、`aga.java` |
| 连接方式 | cmd 221 | 0=BLE, 1=HID | `afa.java` |

`HJDevice` 聚合这些字段：`deviceType / devSubType / deviceIC / deviceSerizeNo / deviceVersion / firmwareInfo / interval / latency / timeout / isUsbCompat`（`hjdevice/HJDevice.java:33-52`）。

---

## 7. 键值体系（设备输入 → 内部键码）

这是鸿蒙端复刻映射引擎的关键：**设备并不发标准 HID 报告，而是发厂商内部键码**，由 `KeyCode.a(int)` 转成 `HjKeyEvent.KMC_*` 常量。

### 7.1 分段

| 键码区间 | 含义 | 证据 |
|---|---|---|
| 0..23 | 手柄键（A/B/X/Y/L1..R3/START/SELECT…） | `hjdevice/i.java:16-65`、`HjKeyEvent.java:24-85` |
| 25..29, 34..38 | 鼠标（左/中/右/侧键 1-5） | `HjKeyEvent.java:19-23,57-68` |
| 33..36 | 功能键 HJFUNCBTN_1..4（映射为 -1..-4） | `HjKeyEvent.java:15-18`、`i.java:66-73` |
| 101..113 | 手柄方向/右摇杆方向键 | `i.java:74-99` |
| 200..217 | 手柄方向键（DPAD 全向） | `i.java:100-135` |
| 290..297 | 键盘修饰键（左/右 Ctrl/Shift/Alt/Win） | `i.java:136-151`、`HjKeyEvent.java:131-139` |
| 300..329 | 通用键盘 HID usage 映射区 | `i.java:152-203`、`i.java:601-606` |
| 330..410 | 扩展键（F1-F12、方向、小键盘、编辑键） | `i.java:204-357` |
| 500..527 | 新按键帧（0x81）位图键 | `i.java:358-393`、`afl.java:45-55` |
| 600..625 | 另一套位图键（0x81 位图，第二组） | `i.java:394-433` |
| 650..677 | 混合帧（Kmax/King 合帧）位图键 | `i.java:434-489`、`afl.java:46-54` |
| 10000+ | 合成键：`10000+n` 表示「page 6 的 code n」；特殊：10001=LS, 10002=RS, 10003=鼠标移动, 10004=触摸, 10005/10006=交叉手/交叉键盘 | `i.java:502-554,625-643`、`HjKeyEvent.java:29-30,49-54,65-66` |

### 7.2 双向映射

- `KeyCode.a(int raw)`：内部键 → 标准键值（0..700 区间）。
- `KeyCode.b(int page,int code)` / `c(...)`：标准 HID (page,usage) → 内部键（`i.java:502-554`）。
- `KeyCode.a(int page,int code)` / `d()` / `e()`：反向（`i.java:625-643`）。
- 修饰键位图：`HjFuncBtn` 组合存放于 page 1/2/3/4/5/7（`i.java:556-623`）。

> 映射引擎实际使用的常量表 = `com/handjoy/utman/beans/HjKeyEvent.java`，共 100+ 常量，鸿蒙端可直接照抄（纯数据）。

---

## 8. 固件升级（两条链路）

| 链路 | 触发 | 协议要点 | 证据 |
|---|---|---|---|
| Nordic Secure DFU | 广播名 `… D[0-9a-f]{3}`（`devSubType=32`） | 按钮特征值：从 `0x2001` 控制点开始，`0x2002` 数据点，MTU 分块，CRC 校验，`0x2004` 选定 | `hjdevice/g.java:22-33`、`d.java:255-260`（选择 `adf`） |
| Chip559 自研 OAD | 广播名 `… U[0-9a-f]{3}`（`devSubType=31`） | 服务 `F000FFD0`：写 `FFD2` 传块（16B/块），`FFD1` 通知回块号；`AA/BB` 识别码 与 `checksumA/B` | `z1/adq.java:34-36,144-278`、`adp.java` |

另有 USB OAD 入口：`UsbOadActivity`（`AndroidManifest.xml:169`）。

---

## 9. 鸿蒙端复刻要点（BLE 层）

| Android 能力 | 鸿蒙对应 | 备注 |
|---|---|---|
| `BluetoothAdapter.startLeScan` | `@ohos.bluetooth.ble.startBLEScan` | 需 `ohos.permission.ACCESS_BLUETOOTH` |
| `connectGatt` | `ble.createGattClientDevice(deviceId)` + `connect()` | 连接后需 `getServices()` 再开通知 |
| `onCharacteristicChanged` | `on('BLECharacteristicChange')` | 同 UUID 语义 |
| `setCharacteristicNotification` + 写 CCCD | `setCharacteristicChangeNotification(char, true)` | 鸿蒙会自行写 CCCD，无需手工 |
| `writeCharacteristic`（含 writeType） | `writeCharacteristicValue(char, value, writeType)` | 0x67 帧较短（<20B），用默认写即可 |
| 0x2A19 电量 | 同 GATT | — |
| 绑定/配对 | `bluetooth.pairDevice`（按需） | V1 部分型号靠系统配对缓存，若拒绝写入可先配对 |

**无需**复刻：HID Host Profile 反射、`createBond` 的 HID 绑定、`setUsbCompat` 判定（可用 0xF000FFD0 服务探测替代）。

---

## 10. 未闭环 / 待实测项

> 说明：以下为**真机才能闭环**的部分。v1.1 已把静态可判定的 6 处解析问题（189/173/154/155/254/滚轮）按源码修正，并补齐 Tmax 的 0xFFF2（afz）与 V2 初始化顺序；剩余项需硬件实测。

1. 0xFA / 0xF9 两个 CMD 是否真实存在（注册表无解析器）。
2. 各型号实际只实现哪些 notify 特征值（V2 全族 0xFFF2..0xFFF7 是否都挂载）。
3. `0xFFF6` 写 16 字节中除 byte0 外其余字段含义（代码只用首字节）。
4. PUBG 键位槽（读 CMD 151、写 CMD 152）的编码细节：`i.d()/i.e()` 与 `i.b()/i.c()` 两套编码的差异（King vs Kmax）。
5. Chip559 OAD 的完整 IAP 状态机（`adp` 的 10/11/1/8/7 子命令）需要真机 logcat 验证顺序。
6. 设备是否支持在 HID 模式下完全脱离 App 工作（`ConnectType=1`）——这是「不装 App 也能用键盘」的关键，需真机验证。

---

## 附：证据索引（快速定位）

| 主题 | 文件:行 |
|---|---|
| 帧格式构造/校验 | `com/handjoy/utman/hjdevice/packet/v1/a.java:12-34` |
| 帧解析校验/分发 | `packet/v1/d.java:77-118` |
| UUID 全表 | `com/handjoy/utman/hjdevice/g.java:8-37` |
| V1 策略/初始化 | `z1/ade.java:31-153` |
| V2 策略/初始化 | `z1/adi.java:31-132`（`b()` 103 / `c()` 109 / `a(int)` 115 / `e()` 123 / `i()` 128） |
| 各命令解析器 | `z1/afb..afr.java`（对照 §3.2） |
| 键码映射 | `com/handjoy/utman/hjdevice/i.java:16-644` |
| 键常量表 | `com/handjoy/utman/beans/HjKeyEvent.java:4-190` |
| 设备名→型号 | `hjdevice/a.java:34-98`、`hjdevice/b.java:34-124` |
| 连接/重连/HID 绑定 | `hjdevice/d.java:151-394` |
| OAD（Chip559） | `z1/adq.java:144-278` |
