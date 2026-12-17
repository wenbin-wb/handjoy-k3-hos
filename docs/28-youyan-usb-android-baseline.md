# 28 · 幽眼（D4 / K5）USB Android 基线

> **基准说明（第八轮补记）**：本文的类名/行号来自旧包 `1.30.2.1839`（`z1/akf`/`ajq`/`ajp`…）。新基准 `1.30.3.3326` 重新混淆了类名（`aia`/`afz`/`afv`…），并扩展了 USB 命令集（工作间隔/音频/随机/朝向/flash log/K5 压枪等）——见 [docs/31](31-round8-youyan-usb.md) §2 的新旧类名对照与命令表。本文的协议结论（帧格式、USB 尾、宏、D4 压枪）在新包中仍成立；**具体实现以新包源码为准**。


> **任务**：为鸿蒙端新增「幽眼」USB 支持，查清 Android 反编译源码（唯一协议基准，`re/android/jadx/sources/`）里与幽眼 / USB 相关的协议与功能。
> **方法**：只读 grep / sed / 逐行阅读 Java；对照 `re/android/apktool` smali 与资源（仅用于核实 jadx 是否漏赋值、UI 文案）；**未连设备、未改代码、未 commit**。
> **状态**：2026-12-17。除特别标注外，行号都是本次实际查到的行号（不是转抄）。
> **一句话**：幽眼 USB 是「DJ 自研 USB Accessory 通道 + `E3 E3` 内层帧 + `[总长][02 02]` 外层 4 字节」；和 K3 共用同一份逍遥参数编码（`abw.d()`），区别只在于 **USB 设备 `deviceType = 259` ⇒ 参数尾追加 `F0 00`、`supportRepeatSupport` 恒 true、`abw.e()` 的 support 4 字节不下发**；USB 没有读回映射、没有写 ACK、没有 A/M 双槽、没有设备侧压枪档切换、没有音频/亮度/随机点击/发包间隔命令；宏在 Android 侧**上限 5 槽**（不是 10）且按 `(1,18)` 逐槽下发。

---

## 0. 结论速览（TL;DR）

| # | 结论 | 证据 |
|---|---|---|
| 1 | USB 设备对象：`deviceType = 259`、`deviceIC = 19`、`deviceName = "D4"`、`deviceAddress = ""`；`isUsbDevice() = (deviceType & 256) != 0` | `HJDevice.java:60-68`、`:131-133` |
| 2 | 外层帧 = `[totalLen u16 LE][02 02]` + 内层帧；内层帧 = `E3 E3 [innerLen u16 LE][cmd1][cmd2][data]`。**totalLen = data.length + 10（含外头 4）**；**innerLen = data.length + 6（含内层 6）** | `akf.java:22-43`、`ako.java:23-25`、`ajo.java:11-13` |
| 3 | 全部命令号（十进制 `(cmd1,cmd2)` → wire 字节）：(1,1)=`01 01`、**(1,2)=`01 02`**、**(1,16)=`01 10`**、**(1,17)=`01 11`**、**(1,18)=`01 12`**、(1,21)=`01 15`、(1,23)=`01 17`、(2,80)=`02 50`、(3,81)=`03 51`、(3,83)=`03 53`、(3,84)=`03 54`、(3,85)=`03 55`，外加 UsbOad 里一条无解析器的 `(3,55)=03 37` | `aju..ake` 各自 `super(...)`；见 §3 |
| 4 | 参数写入 `(1,16)` 的 payload 就是 `abw.d()`（= 鸿蒙 `XiaoyaoCodec.encode`）；**USB 尾 `F0 00` 只在 `(deviceType & 256) != 0` 时追加**、且不计记录数 | `abw.java:95-98`、`XiaoyaoCodec.ets:715-718` |
| 5 | `supportRepeatSupport(int)` 对 USB **先短路返回 true**（不看策略码、不看版本）；USB 的策略码是 **3（acu）**，若走通用分支会 `i != 0 → false` | `HJDevice.java:120-129`、`acu.java:16-18`、`helper/h.java:84-85` |
| 6 | USB 写 `(1,16)` **没有回读命令、没有 ACK 解析器**；`abt.a()` 对 USB **无条件 return 0**（连 `usbConnection==null` 也是 0）；发送异常只 `zx.d` 日志，`ajq.a(String)` 是空实现 | `abt.java:104-110`、`ajq.java:16-17`、`akp.java:16-24` |
| 7 | USB 宏：payload = `[index (1B, 从 0 起)] + aby.c()`；**`acv.java:261` 上限 5 槽**（`arrayList2.size() < 5`）；无分包、无 250 字节限制（300 字节 `aej` 缓冲）；只有 `(1,18)` | `acv.java:255-273`、`aby.java:32-79`、`abx.java:20-33` |
| 8 | 压枪：`(1,21)` 回 4 字节 → `mConfigs.a[0..3]`；`(1,23)` 回 1 字节 → `mConfigs.b`（**0 起的当前档**，UI 显示 `b+1`）；写 `(1,17)` 4 字节；**没有写当前档的命令** | `akk.java:11-17`、`akl.java:13-17`、`akj.java:13-16`、`DeviceInfoActivity.java:577` |
| 9 | `MainVersion (2,80)` 回包 data = `[img][v0][v1][git u16 LE]`（至少 5B）；解析成功后**才触发「已连接」**（`ajp.a()`） | `akj.java:13-20` |
| 10 | 版本门槛（源码实际数字）：8.1.777（switchKey 前缀，`acd:114`）、8.2.844（重复点击尾，`abw:87`）、8.5.884（BLE repeatSupport，`HJDevice:128`）、**8.2.846（两处 UI 门槛，不进编码字节）**、8.9.235（USB 固件升级按钮门槛，`DeviceInfoActivity:334`）。**源码里没有 8.2.846 的协议分支** | §10.3 |
| 11 | Android 没有：读 Params / 写 Params 的 ACK / 读取 A/M 槽 / 0x2100·0x2102·0x2103 等价物；音频、亮度、随机点击、发包间隔全部只在 iOS `ZWMfiController`，Android USB 命令表里没有 | §3.4、§8 |
| 12 | 流式：`ajn` 读缓冲 256B；`ajq.a()` 按 u16 长度切但 **切片起点硬编码 4，不把 i2 算进去**；**没有半包/粘包重组** | `ajn.java:80-87`、`ajq.java:24-34` |

---

## 1. 设备识别与生命周期

### 1.1 发现 → 连接（Android UI → Service → ajp）

1. **检测**：`ajr.a(context)` = `((UsbManager) context.getSystemService("usb")).getAccessoryList()`，非空就取 `accessoryList[0]`（`ajr.java:10-17`）。**不校验 manufacturer/model**；`ajn` 里只把 `usbAccessory.getModel()` 打日志（`ajn.java:98-100`）。
   - `WaitingPresenter.a(Context)`（`mvp/presenter/i.java:141-153`）与 `ConnectQuestionActivity.scanDevice()`（`ui/activity/ConnectQuestionActivity.java:235-245`）：
     `if (hasPermission(accessory) == false) toast(no_usb_permission)`，否则 `ConnectingActivity.StartConnectUsb(context)`。
2. **入口**：`ConnectingActivity.ACTION_CONNECT_USB`（`ui/activity/ConnectingActivity.java:38, 85-89`）→ `onResume()` case 2 → `startConnectUsb()`（`:434-444`）→ `this.mHJDeviceManager.b(this)`，`this` 是 Context ⇒ `hjdevice/f.java:105-110` 的 `b(Context)`：`Intent.setAction("com.handjoy.goplay.connecton_usb")` → `context.startService(...)`。
3. **Service 收到**：`BaseHJDeviceService.onStartCommand`（`:539-550`）
   ```java
   if ("com.handjoy.goplay.connecton_usb".equals(intent.getAction())) {
       this.b = new ajp(this, this);          // this.b 是 protected ajp
       ... try { zx.b("onStartCommand: name" + this.l.getSelectedDevice().getDeviceName()); } ...
       return 2;
   }
   ```
4. **`ajp` 构造**（`z1/ajp.java:34-45`）：
   ```java
   UsbAccessory[] list = ((UsbManager) context.getSystemService("usb")).getAccessoryList();
   if (list == null || list.length == 0) { zx.c("HJUsbDeviceConnection", "err device no accessory"); return; }
   this.c = new HJDevice(this); this.c.setDeviceIC(19);
   this.a = new ajn(context, list[0], this);
   this.a.c();
   ```
   `HJDevice(ajp)`（`HJDevice.java:60-68`）：
   `deviceSerizeNo="0000000000000000"`、`deviceVersion=new DeviceVersionBean()`（默认 `img=1`）、`deviceIC=-1`→随后 `19`、**`deviceType=259`**、**`deviceAddress=""`**、**`deviceName="D4"`**、`mUsb=ajp`。
5. **`ajn` 打开 Accessory**（`ajn.java:97-122`）：`this.i = new ajq(this.j)`；`this.e = usbManager.openAccessory(accessory)`；成功 → 取 `ParcelFileDescriptor.getFileDescriptor()` 建 `FileInputStream f` / `FileOutputStream g`；**启动读线程 `new a().start()`**；建一个 `Handler`（`handleMessage` 把 `message.obj` 写 `g.write(...)`）；最后 `a()` → `ajq.a()`（空实现）。打开失败 → `a("could not connect")` → `d()`（关闭 + 断开回调）。
6. **读线程**（`ajn.java:72-95`）：`h = true`；`while (h) { byte[256] buf; int read = f.read(buf); while (f != null && read > 0 && h) { b(buf, read); Thread.sleep(10L); read = f.read(buf); } }`。`b(buf,read)` 复制出精确长度数组 → `a(bArr,i)` → `ajq.a(bArr,i)`。**读缓冲 256 字节，每帧后 sleep 10ms**。
7. **发送**：`ajn.a(byte[])` → `handler.obtainMessage(); msg.obj = bArr; sendMessage` → `g.write((byte[]) msg.obj)`（`ajn.java:35-41, 107-116`）。`ajq.c(byte[])` → `this.a.a.a(bArr)`（`ajq.java:40-42`，即 ajp.a=ajn → ajn.a(byte[])）。
   发送异常：`ajn.a("USB Send Failed "+e)` → `zx.d("onError msg:"+str)` + `this.i.a(str)`；`ajq.a(String)` **空方法**（`ajq.java:16-17`）⇒ 发送失败**不会回报给业务**。
   读异常：`ajn.a("USB Receive Failed ...")` → `e.printStackTrace()` → `ajn.d()`（关闭 PFD、`h=false`、`e=null`，再 `b()` → `ajq.b()` → `ajp.b()` → 断开回调）。

### 1.2 三个「幽眼」编号，不要混

| 编号 | 来源 | 含义 |
|---|---|---|
| **259** | `HJDevice(ajp)` 直接赋值 `deviceType=259`（`HJDevice.java:64`） | USB 幽眼的 **deviceType**；`isUsbDevice()` 就是 `(deviceType & 256) != 0`。`259 = 3 \| 256` |
| **10** | `hjdevice/b.java`（`DeviceTypeWrap`）的 `a(String)`：`if (str.equals("D4")) return 10;`（`b.java:34-40`）；`e()` case 10 → `"幽眼"`（`:119-120`） | **名称映射索引**。由 `deviceName="D4"` 得来；`b(HJDevice)` 读 `getDeviceName()` 再查表。源码里没有「259 → 10」的转换 |
| **`HJ D4` 名称 → 3** | `hjdevice/a.java:82` 的 `c(String)` 命中 `"HJ D4       "` 返回 **3**（kmax/STK M/D3 同族） | 这是**蓝牙广播名**的型号判定，不适用于 USB（USB 名字是 `"D4"`，不是 `"HJ D4"`） |

`z1/ach.java`（`HjDevNameMap`）`a(context, 259)` → `R.string.nick_name_youyan`（`ach.java:13-31`）。**259 和 10 是两套独立的编号体系**：259 是协议层/`isUsbDevice()` 用的；10 只是 UI 名称表索引，不参与任何协议判断。

### 1.3 连接建立（「已连接」何时算成功）

`ajn.c()` → `ajq.c()`（`ajq.java:49-52`）：
1. `d()` → 发 `ake` (3,85 UpdaterVersion) + `ajy` (2,80 MainVersion)（`ajq.java:54-57`，顺序：先 3,85 再 2,80）；
2. `a(HjApp.e().j().b())` → 发 `akd` (1,2 ReportMode)，值 `HjAppDataBean.b` 默认 **1**（`app/b.java:7`），见 §7.1。

收到 **MainVersion (2,80)** 响应时，`akj.a()` 才执行（`akj.java:13-20`）：
```java
int img = bArr[6];
DeviceVersionBean v = new DeviceVersionBean(bArr[7], bArr[8], a(bArr, 9));  // (v0, v1, u16LE@9)
v.setImg(img);
ajpVar.c().setDeviceVersion(v);
ajpVar.a();   // ← 触发「已连接」：d.a(this) + ACTION_USB_DEVICE_CONNECTED_
```
- `ajp.a()`（`ajp.java:68-77`）：`f` 防重入 → `d.a(this)` → `BaseHJDeviceService.a(ajp)` → `a(null,true)` → `IDevConnectionChangeCallback.onUsbDeviceConnected(intent)`（`BaseHJDeviceService.java:175-184, 187-215`）；同时发本地广播 `ACTION_USB_DEVICE_CONNECTED_`（`EXTRA_DEVICE_USB`=HJDevice）→ `HJDeviceEventReceiver` → `HJDeviceEventReceiver.onUsbConnected` → 如 `ConnectingActivity.onUsbConnected`（`:203-209`）→ `doAfterConnected(hJDevice)`。
- `doAfterConnected`（`ConnectingActivity.java:232-246`）：`getDevSubType()==31/32` 或 `OadActivity.a(hJDevice)` 走 OAD；**`getDeviceVersion().getImg() == 0` → 直接路由 `ACTIVITY_OAD_USB`**（说明 img=0 = 升级器/待升级态）；否则 `startMainActivity()`。
- **含义**：没有 MainVersion 回包 ⇒ 永远不算已连接。`ajp.a()` 的调用点只有这里。

### 1.4 断开 / 错误回调

- `ajn.d()`：`h=false`；关 `ParcelFileDescriptor`；`e=null`；`b()` → `ajq.b()` → `ajp.b()`（`ajn.java:124-138`、`ajq.java:36-38`、`ajp.java:79-84`）。
- `ajp.b()` → `d.b(this)` → `BaseHJDeviceService.b(ajp)` → `this.b = null; a(null,false)` → `IDevConnectionChangeCallback.onUsbDeviceDisconnected(intent)`（`BaseHJDeviceService.java:180-184, 204-208`）；同时 `ACTION_USB_DEVICE_DISCONNECTED_` → `ConnectingActivity.onUsbDisConnected` → `connectTimeoutFailed("handjoy.goplay.init.failed")`。
- **没有「用户主动断开 USB」的调用点**：`disconnectFromAllDevices()` 只遍历 BLE 映射 `c`/`d`（`BaseHJDeviceService.java:240-254`），不碰 `this.b`。`ajn.d()` 只在读线程异常路径与 `openAccessory` 失败路径被调用（`ajn.java:91, 121, 132`）。
- **注意（jadx + smali 双证）**：`ajp.b` 是 `private Context b`，全类从未赋值（`ajp.java:15` 只有声明；`apktool/smali_classes2/z1/ajp.smali` 构造函数里没有对应 `iput-object`）。`ajp.a()/b()` 结尾 `LocalBroadcastManager.getInstance(this.b)` 传 `null`（`ajp.java:76, 83`）。`LocalBroadcastManager.getInstance(null)` 在 `mInstance == null` 时会 `null.getApplicationContext()` NPE（`LocalBroadcastManager.java:65-74`）；实际过程序里活动已先调过 `getInstance(context)`（`e.a()` 注册接收器），`mInstance != null` 后不会再解引用 context，所以平时不炸。**鸿蒙侧不要复制这个 bug**，能做就显式持有 Context。
- `ajp` 的 `a(HJDevice,int,int)` → `KeyEventArgs`（统一事件池 `eventargs/a.java:29-42`）→ `d.a(hj,keyArgs)` → `IDeviceActionCallback.onKey`；`b(int,int)` → `d.a(hj,x,y)` → `onMouse`；`a(int)` → `onMousez(hj, i)`；`b(int)` → **`this.a.e().a(i)` → `ajq.a(int)` → ReportMode (1,2)**（`ajp.java:47-62, 64-66`）。注意 `ajp.b(int)` 和 `ajp.b()`（断开）同名不同参。

### 1.5 `isUsbDevice()` 的全部影响（grep 全仓，去重）

| 位置 | 分支/影响 |
|---|---|
| `z1/abw.java:95-98` | `abw.d()` 指令流末尾追加 `F0 00`（见 §4） |
| `HJDevice.java:120-129` | `supportRepeatSupport(int i)`：**USB 直接 `return true`**（先于 `i != 0` 与版本判断） |
| `HJDevice.java:131-133` | 定义本身 `(deviceType & 256) != 0` |
| `z1/abx.java:21-28` | 宏写入：USB 走 `usbConnection.d().a((byte)index, aby.c())`；BLE 走 `adl.a(bytes,5000L,index)` |
| `z1/abt.java:104-110` | 映射写入：USB 走 `usbConnection.a(abwVar)`；**`return 0` 在判空之前**（null 也 0） |
| `helper/h.java:84-85` | `b(hJDevice, str)`（策略选择前置）→ USB 直接 **return 3**（= `acu` 策略，`h.java:56-72` case 3；`acu extends acv`，`c()=3`）；绕过蓝牙/游戏判定 |
| `helper/interceptor/g.java:30-31` | `PhoneTypeCheckHelper` 回调：`if (m_.isUsbDevice()) return;`（USB 不做后面的 `getConnection().a()` 能力判断） |
| `mvp/presenter/f.java:250-253` | `L()`（onResume 更新）末尾：USB 直接 return，**不调 `m()`**（`m()`=`startService(TouchService)`，`:194-198`） |
| `mvp/presenter/f.java:269-277` | `M()`：USB 直接 return（不动 `b().a(adl)` 那套 BLE 配置） |
| `ui/activity/DeviceInfoActivity.java:213-224` | USB：隐藏 `mCompatFwVerView`、`mConnectionParametersView`，并 `g.getUsbConnection().d().e()` → 发 (1,21)+(1,23)；不执行 BLE 的 `adh.g()` |
| `DeviceInfoActivity.java:334` | USB 固件版本 `< DeviceVersionBean(8,9,235)` ⇒ 禁用固件升级入口 |
| `DeviceInfoActivity.java:399` | 非 USB 才做 HID 连接态的错误图标判断 |
| `DeviceInfoActivity.java:469-471` | 升级确认：USB → `ACTIVITY_OAD_USB`，BLE → `ACTIVITY_OAD` |
| `DeviceInfoActivity.java:576-578` | 写压枪：USB → `d().b(4Byte)`（(1,17)）；否则 `adh.a(4Byte)` |
| `ui/activity/adapter/FormalOadListFragment.java:111-114` | 固件列表确认跳转：USB → `ACTIVITY_OAD_USB` |
| `firmware/UsbOadActivity.java:85-87` | 非 USB 直接提示 `tips_no_usb_device` 并退出 |
| `d.java:261,272,277,282,293,304` | BLE 连接对象 `d` 内按 deviceType 分策略；USB 不实例化 `d`，不适用 |

> 未知/未证：`DeviceInfoActivity.onStrategyReady(i)` 用 `alh.a().e()`（`game_model_strategy` 设置项）决定 A/M 容器可见性（`i==0` 才显示，`DeviceInfoActivity.java:370-381`、`mvp/presenter/a.java:295-301`）。**`alh.e()` 是否在 USB 场景被置 3 未追到赋值点**；不要据此断言 USB 「一定隐藏 A/M」。

---

## 2. 帧格式（精确字节）

### 2.1 编码：`akf.UsbPacket.a()`（`akf.java:22-43`）

构造（`akf(int cmd1, int cmd2, byte... data)`）：
```
innerLen = data.length + 6        // 含 E3 E3 + innerLen(2) + cmd1 + cmd2
缓冲  = [E3][E3] + u16LE(innerLen) + [cmd1] + [cmd2] + data
```
`a()`：
```
totalLen = innerLen + 4 = data.length + 10
frame = u16LE(totalLen) + [02][02] + 缓冲
```
**纸面布局（下标从 0 起）**：

| 偏移 | 长度 | 值 | 说明 |
|---|---|---|---|
| 0..1 | 2 | `totalLen` u16 LE | **含**外层 2 字节长度自身 + 2 字节 02 02 + 内层全部（`akf.java:35-38`） |
| 2..3 | 2 | `02 02` | 常量（`akf.java:39-40`）；**Android 收发都不校验** |
| 4..5 | 2 | `E3 E3` | 内层魔数（`akf.java:26-27` 写 `-29` 两次）；**Android 也不校验** |
| 6..7 | 2 | `innerLen` u16 LE | `= data.length + 6`（`akf.java:24, 28`）；**含**内层 6 字节头 |
| 8 | 1 | `cmd1` | `akf.java:29` |
| 9 | 1 | `cmd2` | `akf.java:30` |
| 10.. | data.length | data | `akf.java:31` |

- **全小端**（`aej.b(int)`：低字节在前的 1 字节 + 高字节）；`akf` 的 `a(int)/b(int)` 只是 1/2 字节截断（`alc.java:8-23`）。
- `ajo.a(byte[])` 直接取 `bArr[4], bArr[5]`（`ajo.java:11-13`）——注意它要求传入的是**去掉外层 4 字节后的内层帧**（`ajq` 正是这样切的）。`ako.a(byte[])` 取 data：`Arrays.copyOfRange(bArr, 6, a(bArr,2))`（`ako.java:23-25`，`bArr[2..3]` 即 innerLen）。
- 帧头标记 Android 不校验；`akp` 只按 `(cmd1,cmd2)` 查表（`akp.java:30-40`）。

### 2.2 手算样例

**样例 A — MainVersion 查询 `(2,80)`，空负载**（`ajy.java:6-8`）：data 0B → innerLen 6 → total 10：

```
0A 00 02 02 E3 E3 06 00 02 50
```
- `[0..1]=0A 00`=10；`[2..3]=02 02`；`[4..5]=E3 E3`；`[6..7]=06 00`=6；`[8]=02`；`[9]=50`。

**样例 B — GunPacket `(1,17)`，4 字节负载 `10 20 30 40`**（`ajw.java`）：data 4B → innerLen 10 → total 14：

```
0E 00 02 02 E3 E3 0A 00 01 11 10 20 30 40
```
- 偏移：`[8]=01`、`[9]=11`（17=0x11）；data 从 `[10]` 开始。

**样例 C — MainVersion 响应 `(2,80)`，data = `[img=01][v0=08][v1=02][git=034E]`**（846=0x034E，u16 LE = `4E 03`）：data 5B → innerLen 11（0x0B）→ total 15（0x0F）：

```
0F 00 02 02 E3 E3 0B 00 02 50 01 08 02 4E 03
```
解析：整包（`akj` 拿到的 `bArr` 是内层，起点 `[0]=E3`）`bArr[6]=01`→img，`[7]=08`→v0，`[8]=02`→v1，`a(bArr,9)=0x034E`→git；换成「外层整包」的 data 偏移就是 `[10]=img, [11]=v0, [12]=v1, [13..14]=git`。

**样例 D — Macro `(1,18)`，槽 0，宏字节 `01 D8 04 E8 03 20 0A 03 00`**（9B，见 `MacroCodec.ets` 文件头例）：data = `00` + 9B = 10B → innerLen 16（0x10）→ total 20（0x14）：

```
14 00 02 02 E3 E3 10 00 01 12 00 01 D8 04 E8 03 20 0A 03 00
```
`[10]=00` 槽位；`[11..19]` 宏。

**样例 E — ReadGun/ReadGunIndex 空负载**：`(1,21)` → `0A 00 02 02 E3 E3 06 00 01 15`；`(1,23)` → `0A 00 02 02 E3 E3 06 00 01 17`。
`(1,16)` 写 225 字节参数 → total 235 = `EB 00`；`(1,16)` 写 300 字节极限 → total 310 = `36 01`；`(1,18)` 宏最大 300B → data 301B → total 311 = `37 01`。

### 2.3 长度上限与流式（Android 的缺陷）

- **无协议级 MAX 字段/校验**：`akf` 不检查 `data.length` 上限；`totalLen` 由 `(byte)(i & 255)`、`(i>>8)&255` 写（超过 65535 会回绕，但外部缓冲先崩）。
- 实际容量来自 `aej(300)` 缓冲：`abw.d()` 的外层与指令流各 `new aej(300)`（`abw.java:50,52`）、`aby.c()` = `new aej(300)`（`aby.java:33`）；`acc` 用 `aej(100)`。→ **参数 payload ≤ 300B、宏字节 ≤ 300B**（USB 宏另有 1B 槽位 → 301B）。`adl` 的 291B BLE 传输上限（`adl.java:171-174`）只对 BLE 生效，**USB 不适用**。
- OAD 固定 128B 块（`UsbOadActivity.java:157,165,167`）→ data 4+128=132 → total 142（`ajz`）。
- **接收**：`ajn` 读缓冲只有 **256 字节**（`ajn.java:80`）；**没有重组**。`ajq.a(byte[],int)`（`ajq.java:24-34`）：
  ```java
  int i2 = 0;
  while (i2 < i) {
      int a = alc.a(bArr[i2], bArr[i2 + 1]);  // 读第 i2 帧的总长
      if (a == 0) return;
      this.b.a(Arrays.copyOfRange(bArr, 4, a));  // ⚠ 起点硬编码 4（没有 +i2！）
      i2 += a;
  }
  ```
  - **单帧**、且 `read == total`：正常（slice [4,a) 就是内层帧）。
  - **一包多帧**：第 2 帧起 `copyOfRange(bArr,4,a2)` 的起点仍是 4 → 喂给解析器的是错位数据。**这是源码里真实存在的 bug，不要照抄**。
  - **半包**：不做「不够长度就等」；`Arrays.copyOfRange(buf,4,a)` 若 `a > buf.length` 会用 0 补齐 → 解析垃圾。`i < 2` 时读 `bArr[i2+1]` 可能读到 0（new byte[256] 初始 0）→ `a==0` 返回。
  - 因此：Android 的可用前提是「**一次 read = 恰好一帧**」（设备小响应 + sleep 10ms 下通常成立，但源码无保证）。
  - **鸿蒙侧必须做流式重组**（按 `totalLen` 收齐、校验 `[2..3]`、`[4..5]`、`innerLen` 等；当前工作区 `YouyanFrameReader` 已按此思路实现）。
- **发送**：每次 `g.write` 写一整帧（写线程是主线程 Handler；见 §1.3）；不拆包。

---

## 3. 所有 USB 包与解析器

### 3.1 发送包（`akf` 子类）

| 类 | (cmd1,cmd2) | wire | data 结构与字节数 | 构造/调用点（Android 调用链） |
|---|---|---|---|---|
| `aka` ParamsPacket | (1,16) | `01 10` | 变长：`abw.d()` 输出（≤300） | `ajq.a(byte[])`（`ajq.java:63-65`）← `ajp.a(abw)`（`ajp.java:64-66`）← `abt.a(abw)` USB 分支（`abt.java:104-110`） |
| `ajw` GunPacket | (1,17) | `01 11` | 4B：`mConfigs.a[0..3]` | `ajq.b(byte[])`（`:67-69`）← `DeviceInfoActivity:577`、`DragViewConfigKeyShotAssist:230` |
| `ajx` MacroPacket | (1,18) | `01 12` | `1+n`：`[slot][aby.c() 字节]` | `ajq.a(byte,byte[])`（`:76-81`，byte 被 `bArr2[0]=b` 前置）← `abx.a(aby)` USB 分支（`abx.java:21-28`） |
| `akb` ReadGunIndexPacket | (1,23) | `01 17` | 0 | `ajq.e()`（`:71-74`）← `DeviceInfoActivity:216` |
| `akc` ReadGunPacket | (1,21) | `01 15` | 0 | 同上（`e()` 顺序：先 akc 再 akb，`:72-73`） |
| `akd` ReportModePacket | (1,2) | `01 02` | 1B：`(byte) i` | `ajq.a(int)`（`:59-61`）← ① `ajq.c()`（`:51`，值=`HjAppDataBean.b` 默认 1）② `ajp.b(i)` ← `BaseHJDeviceService.setConnectType`（`:332-335`） |
| `ajy` MainVersionPacket | (2,80) | `02 50` | 0 | `ajq.d()`（`:54-57`）← `ajq.c()` ← `ajn.c()` ← `ajp` 构造（连接后立刻） |
| `ake` UpdaterVersionPacket | (3,85) | `03 55` | 0 | 同上 |
| `aju` ChangeImgPacket | (3,81) | `03 51` | 1B：image index | `ajq.b(int)`（`:87-89`）← `UsbOadActivity.java:135`（img==1 且 updaterGit≥249 时 `g.b(0)`） |
| `ajv` DFUStartPakcet（原拼写） | (3,83) | `03 53` | 10B：`E2 E2 img 00 00 gitLE4 size1B` | `ajq.a(int,int,int,int)`（`:83-85`）← `UsbOadActivity.java:158`（参数：`img`, `DeviceVersionBean.parse(ver).getV_git()`, `file.length()`, `128`） |
| `ajz` OadPacket | (3,84) | `03 54` | `4+n`：`[idx low][idx high][0][0]` + 块（128B） | `ajq.a(int,byte[])`（`:91-93`）← `UsbOadActivity.java:167`（idx=读到的 DfuIndex，data=128B） |
| 裸 `new akf(3,55,...)` | (3,55) | `03 37` | 0 | `UsbOadActivity.java:197`（onViewClicked 按钮）；**无解析器**，语义未证 |

**`ajq` 的完整方法 → 命令映射**：`a()` 空、`a(String)` 空；`c()`=d()+reportMode；`d()`=ake+ajy；`e()`=akc+akb；`a(byte[])`=aka；`b(byte[])`=ajw；`a(byte,byte[])`=ajx；`a(int)`=akd；`a(int,int,int,int)`=ajv；`b(int)`=aju；`a(int,byte[])`=ajz（`ajq.java:13-93`）。

### 3.2 解析器（`akp` 注册的 7 个，`akp.java:16-24`）

| 类 | (cmd1,cmd2) | 从 data 的偏移取什么 | 写到哪里 |
|---|---|---|---|
| `akj` MainVersionParser | (2,80) | `data[0]=img`、`data[1]=v0`、`data[2]=v1`、`data[3..4]=git` u16 LE（`bArr` 内层帧：`bArr[6], [7], [8], a(bArr,9)`） | `new DeviceVersionBean(v0,v1,git).setImg(img)` → `HJDevice.setDeviceVersion`；然后 `ajp.a()`（连接成功 + 广播） |
| `akn` UpdaterVersionParser | (3,85) | `a(bArr,7)` = `data[1..2]` u16 LE（`bArr[6]` 是 data[0]，**不读**） | `HJDevice.setD4UpdaterGitVer(int)` |
| `akm` ReportModeParser | (1,2) | 无取值 | 只 `zx.f("ReportModeParser","report mode: "+整帧hex)` |
| `akk` ReadGunConfigParser | (1,21) | `a(bArr)` = `data[0..3]`（4B） | `ajp.e().a[0..3]`（`ajt.a`，**直接 byte→int 符号扩展**）**不 post EventBus** |
| `akl` ReadGunIndexParser | (1,23) | `a(bArr)` = `data[0]`（1B） | `ajp.e().b = data[0]`；`EventBus.post(ajp.e())`（同一个 `ajt`，`c` 默认 0） |
| `akg` DfuIndexParser | (3,84) | `bArr[6], bArr[7]` = `data[0], data[1]` → `new ajs(lo,hi)`，`index = lo \| hi<<8`（`ajs.java:10-14`） | `EventBus.post(new ajs(...))`；`UsbOadActivity.writeOad` 收到后 `seek(index*128)` 读 128B 再发 `ajz` |
| `aki` KeyMouseParser | (1,1) | 见 §7.8（14B data：6B 指针/按键 + 8B 修饰/HID） | `ajp.a(code, state)`→KeyEventArgs；`ajp.b(x,y)`→onMouse；`ajp.a(-wheel)`→onMousez |

- 未注册的命令（如 `(1,16)` 写参数、`(1,17)`、`(1,18)`、(1,2) 等）回包一律 `zx.c("UsbParserManager","not support cmd:"+cmd)`（`akp.java:39`）——**也就是说：写映射/写宏/写压枪都没有回包处理**。
- 解析器拿到的 `bArr` 是「内层帧」（`[0]=E3`）。`ako.a(byte[])` 用 `bArr[2..3]` 的 `innerLen` 截 data（`ako.java:23-25`）。
- **`akj` 是唯一会触发 `ajp.a()` 的解析器**（连接完成）。

### 3.3 `ajt`（GunConfigEvent）与 EventBus

`ajt.java:5-9`：
```java
public int[] a = new int[4];   // 压枪 4 档数值（配置1..4）
public int b;                   // 当前压枪档（0 起；UI 显示 b+1）
public transient int c;         // EventBus 事件类型：0=全量；1=仅 index；2=仅 a[]
```
- 订阅者 `DeviceInfoActivity.onGunConfigEvent`（`:492-506`）：`c==0 → mConfigs = e`（全量替换）；`c==1 → mConfigs.b = e.b`；`c==2 → mConfigs.a = e.a`；然后 `updateConfig()`。
- **USB 路径**：`akl` post 的是 `ajp.e()` 单例（`c` 从未赋值 ⇒ 0）→ 触发 case 0 全量赋值（这时 `akk` 刚把 `a[]` 写完；`ajq.e()` 先发 1,21 再发 1,23，同一读线程顺序处理）。`akk` 本身不 post。BLE 路径的 `agb`/`agc` 才用 c=1/2（`agb.java:17-20`、`agc.java:16-23`）。
- `mConfigs` 初始 `new ajt()`（`DeviceInfoActivity.java:116`）；`initViews()` 对 USB 调 `e()` 读一次 → 填 4+1 字节。

### 3.4 USB 命令全集 & 「没有」清单（grep 证据）

`grep -rn "super(1, \|super(2, \|super(3, " z1/*.java` 全部命中即上表 12 条 + 1 条裸 `(3,55)`。**没有**：

| 想找的 | 结论 | grep |
|---|---|---|
| ReadParams / 读映射 | **没有**（无任何 (1,x) 读参数包；`ajq` 只有 `e()` 读压枪） | `grep -rn 'super(1,' z1/` / `grep -n 'Read' z1/ajq.java` |
| 写 Params 的 ACK | **没有解析器** | `akp.java:16-24` 7 个注册里无 (1,16) |
| 写宏 ACK | 没有 | 同上 |
| 写压枪 ACK | 没有 | 同上 |
| A/M 双槽读写 | 无（`(1,16)` 头里第 4 字节 slot 可以写 1 或 2，但 USB 的 Android 调用点恒 1，见 §4.3） | §4.3 |
| 0x2100/0x2102/0x2103（K3 的 A/M/读回） | **无等价 USB 命令** | grep `2100\|2102\|2103` 只在 BLE `adl` 里 |
| 设备侧「设为当前压枪档」 | 无写命令（只有 (1,23) 读） | grep `1, 23` 只有 akb 查询 |
| 音频、亮度、随机点击、发包间隔、辅助触控… | Android USB **一条都没有** | 以上命令表即全部；这些只出现在 iOS `ZWMfiController`（docs/26） |
| 固件升级（OAD） | 有（3,81/3,83/3,84/3,85）；**按仓库政策禁写，仅登记** | §7.5-7.8 |

---

## 4. 映射（Params）写入

### 4.1 `abw.d()` 的完整结构（`abw.java:48-103`）

`abw` 的字段/方法语义先明确（`abw.java:15-46`）：
- field `a` = **slot**；`a()`/`a(int)` 读写它。
- field `b` = **包名 String**；`b()` 返回它，`a(String)` 设置。
- field `c` = **gameId**；`b(int)` 设置它（没有 getter；`b()` 是 String getter，别混）。
- field `d` = `ParamsBean`；`a(ParamsBean)` / `c()`。

编码过程：

```
out = aej(300)
out += acc(slot, gameId).a()          // 38B 头（acc.java:17-26）
ins = aej(300); n = 0
if !(deviceType == 4) && mouse != null:        // abw:53 的 a.a() || d.getMouse()==null
     ins += acf(mouse).c(); n = 2
if direction != null:  ins += aca(direction);  n += aca 的 abz 计数
if motions.size() > 0: ins += ace(motions);     n += ...
if keys.size() > 0:
     acd = new acd(keys); 若有 motions 也 set
     ins += acd.b();  n += acd 的计数
     if ver >= 8.2.844 && acd.f > 0 && GlobalConfigBean.getRepeatClickSwitch() > 0:
         ins += [132, k.a(repeatClickSwitch), 133]   // 84 k 85，不计入 n
if isUsbDevice():  ins += [F0, 00]                   // abw:95-98，不计入 n
out += u8(n)
out += u16LE(ins.length)
out += ins
```
- 38 字节头（`acc.java:16-26`）：`u16LE(258)=02 01` · `02` · `slot`(u8) · `02` · `gameId`(u8) · 32 字节 ASCII `"description"+21×'0'`。合计 2+1+1+1+1+32=38。
- `acc` 缓冲 `aej(100)`；`aej.a(int)` 越界静默丢弃（`aej.java:23-29`），`aej.a(byte[])` 越界会抛 `ArrayIndexOutOfBoundsException`（`aej.java:45-48`）。
- 重复点击尾里的 `k.a(...)` = `hjdevice/k.java` 内部键码→HID usage（`k.java:11-57`；未收录返回 0）。
- `abw.e()`（`:105-114`）= 取**第一个 `type==20` 按键**的 `support1..4` 四字节，否则全 0。**只有 BLE 的 `adl.java:207` 会发它**；USB 路径没有调用它，也没有等价命令（§4.2）。
- 段顺序不能换：**鼠标 → 方向盘 → 摇杆 → 按键（+重复点击尾）→ USB 尾**。

### 4.2 USB 与 K3 的差异（逐条）

| 项 | Android `abw.d()` 实际 | USB（259） | K3（BLE 6） |
|---|---|---|---|
| 鼠标段 | 条件 `a.a() || mouse==null`；`a.a()` = `f != null && f.getDeviceType()==4`（`hjdevice/a.java:146-149`） | **deviceType=259，不是 4 ⇒ 鼠标段照写**（这是最容易踩的坑：`DeviceTypeWrap 10` 不能拿来当 `deviceType==4` 用） | deviceType=6 ⇒ 写 |
| 参数尾 | `if (isUsbDevice())` 追加 `F0 00`（不计记录数） | **有** | 无 |
| 重复点击尾 | `ver≥8.2.844 && acd.f>0 && getRepeatClickSwitch()>0` → `[84][k.a(v)][85]` | 同条件（**由主版本的真实 git 决定**）；`GlobalConfigBean.getRepeatClickSwitch()` 的 0 → 171（`GlobalConfigBean.java:11-16`） | 同 |
| `support` 4 字节 | `abw.e()` 只在 BLE `adl.java:207` 另发；`abw.d()` 根本不写它 | **不下发**（没有 0x2011 等价命令） | BLE `adl` 在写完后用 0x2011 发 |
| `supportRepeatSupport` | `HJDevice:120-129`：USB 最先 return true；否则 `i != 0 → false`；再判 deviceType∈{3,6} 且 ≥8.5.884 | **恒 true** ⇒ type20 走 `a=3, (10-freq)*2`（`acd:106-108`） | 由策略码/型号/版本决定；策略码=0 且 ≥8.5.884 才 true |
| 策略 | USB `helper/h.b()` 直接返回 3 → `acu`（extends `acv`，`c()=3`） | 策略码=3 | 0=acv、1=acw、2=act、-1=acs |
| 包长上限 | `aej(300)` 的 300B payload 上限 | USB 没有 291B 的 BLE 传输上限 | `adl:171-174` 拒 `>291` |
| ACK/回读 | USB 无 | 无 | BLE 有返回码与回读通道（`adl` 的 poll/0x2103 等） |

### 4.3 slot 与 gameId

- **`abw.a(int)` 是 slot**（field a）；`abw.b(int)` 是 **gameId**（field c）。✅
- **gameId 来源**：`abt.a(abw)`（`abt.java:101-103`）：
  ```java
  int gameIdByPkgName = HjDbManager.get().db().appInfoDao().getGameIdByPkgName(abwVar.b());
  zx.c("ConfigTransfer", "gameId:%s,query:%s", gameIdByPkgName, abwVar.b());
  abwVar.b(gameIdByPkgName);   // ← 写 field c（gameId）
  ```
  即「包名 → 本地 AppInfo 数据库的 game id」。`abwVar.b()` 是 `String` 包名。查不到时返回值未追（DAO 实现不在 jadx 里，**未证**）；按 `0` 处理是合理假设，不是源码结论。
- **USB 写入的 slot 通常 = 1**：`acv.a(ParamsBean, Object...)`（`acv.java:290-293`）默认 `i=1` → `a(paramsBean, 1)` → `abwVar.a(1)`（`:277-281`）；拖拽页 `drag/b.java:682` 调 `a2.a(paramsBean, new Object[0])` → 走默认 1。**USB 没有传 2 的调用点**（`acv` 的 `objArr[0]` 只有 UI 直接传时的通用入口；USB 无 A/M 选择）。
- 例外：`abu.a(Context,String)` 的 `abwVar.a(0)`（`abu.java:35-39`）**只在 BLE `onDeviceConnected` 回调里调**（`FloatViewManager.java:185-189`、`DragViewActivity.java:298`）；USB 的 `onUsbDeviceConnected`（`FloatViewManager.java:198-200`）**不调**。所以 USB 实际只看到 1。
- **`abt.a(abw)` 对 USB 的返回值**（`:104-110`）：`getUsbConnection()` 为 null 也 **return 0**；`abw.b()` 空串 → `-98`；`abw.c()==null` → `-99`。因此「返回 0」不等于真写出去了。
- 没有回读 Params 的包（§3.4）。写后「成功」只能靠：返回值 0（= 已入队）＋ 设备没断线；**无法从协议确认**。K3 有写后回读；USB 没有。

### 4.4 与鸿蒙 `XiaoyaoCodec` 的逐项对照

| Android | 鸿蒙 | 是否覆盖 |
|---|---|---|
| `abw.d()` 段序/计数/长度 | `XiaoyaoCodec.encodeUnchecked`（`:669-725`） | ✅ 一致（已逐行比对 `acc/aca/acf/ace/acd/abw`） |
| 38B 头 `u16 258, 2, slot, 2, gameId, 32B` | `header()`（`:728-737`） | ✅ |
| deviceType==4 不写鼠标 | `:681-687` | ✅ |
| 重复点击尾（8.2.844） | `:705-712`；条件里 **多了 `\|\| cfg.repeatSwitchDevice >= 0`**（解码回读时保留原字节用） | ⚠ 正常 encode 无影响（`repeatSwitchDevice` 默认 -1）；属刻意「解码往返」扩展，注释写明即可 |
| **USB 尾 F0 00** | `:715-718`，条件 `(cfg.device.deviceType & 256) !== 0` | ✅ **已实现**；但调用方必须给 `deviceType` 带 256 位（如 259） |
| `supportRepeatSupport` USB 恒 true | `:590-592` 先判 USB 位 → true | ✅ **已按 Android 实现**；`strategyCode≠0` 的分支在 USB 下被短路（USB 应设 `strategyCode=3`，字节不受影响） |
| `compareVersion` | `:1072-1080` | ✅ |
| `decode` 遇 F0 00 置 USB 位 | `:1257-1263` | ✅ |
| 300B 编码上限 | `PACKET_CAP=300` | ✅ |
| BLE 291 上限 | `XyConst.MAX_BLOB=291`，EditorPage/PresetPage 用它拦 | ⚠ **USB 不应套 291**（USB 无此上限；300B payload → 310B 帧可发） |

**还缺的（鸿蒙侧，非编码器本身）**：

1. `XyDeviceProfile.deviceType` 要能填 **259**：`XyPresetBridge.defaultProfile()` 是 6（K3），`EditCodec.validate` 把 `deviceType` 限死在 `MappingConst.DEVICE_MIN=1 .. DEVICE_MAX=8`（`EditCodec.ets:445-450`）→ **259 会被判非法**；`EditCodec.fromPresetText` 也只在 1..8 才写 `deviceType`（`:326-327`）；`XyPresetBridge` 的 .d 行设备校验同样 1..8（`:979-1000`）。
2. 设备快照 `capability.type` 来自 `DeviceCapabilities.of(HjModelInfo)`（按蓝牙名型号 1..8，`DeviceCapability.ets:53-80`）→ **没有 259**；USB 接入需要自建 `DeviceCapability{ type:259 }` 或独立 profile 来源。`EditorPage.syncDeviceProfile()`（`:4395-4409`）目前从 `snap.capability.type` 覆盖。
3. `XyConfig.slot/gameId`：slot 应写 1；gameId 需按「包名→game id」取值（Android 是 DB 查询），鸿蒙现有 `EditMapping.gameId` 来自映射本身；USB 写入前可按 Android 规则重新查（若没有 DB，就沿用 mapping 自带值并明示，不能编）。
4. `XyConfig.support` 的 4 字节对 USB 无出口；UI 若显示「辅助射击配置」应走 (1,21)/(1,17) 的 gun 通道，而不是依赖 `abw.e()`。
5. 版本门槛需要真实 MainVersion（v0,v1,git）；`versionGit` 缺失时保守按 8.5.884（会打开 8.2.844 尾）必须提示；不要凭 8.2.846。

---

## 5. 宏（Macro）写入

### 5.1 `aby` / `abx`

- `aby`（`aby.java:12-79`）：`a` = **index（int）**，`a(int)` 设置；`b` = `MacroUtmanBean`，`a(MacroUtmanBean)` 设置；`c()` 把 `b().getActions()` 编码为字节（缓冲 `aej(300)`）。
- 负载格式（与鸿蒙 `MacroCodec` 一致，见其文件头）：每个动作按 type 101（点击）或 102（滑动）写（`getDelay()/15` 前置 `[32][delay/15]` 等），末尾每个动作 `[3]`，整宏最后 `if actions.size()>0 → [0]`。
- **`abx.a(aby)`**（`abx.java:20-33`）：
  ```java
  if (isUsbDevice()) {
      ajp usb = f.a().c().getUsbConnection();
      if (usb == null) return 0;
      usb.d().a((byte) abyVar.a(), abyVar.c());   // 前置 index 1B → ajx (1,18)
      return 0;
  }
  if (a() != null) return a().a(abyVar.c(), 5000L, (byte) abyVar.a());  // BLE adl 分包
  return -97;
  ```
  ⇒ USB `(1,18)` 的 data 是：**`[index 1B] + aby.c()`**（`ajq.a(byte,byte[])` 把 byte 放到 `bArr2[0]`，`ajq.java:76-81`）。
- **index 从 0 起**：`acv.java:266-271`：
  ```java
  for (int i = 0; i < arrayList2.size(); i++) {
      aby abyVar = new aby();
      abyVar.a(i);                              // ← 0 起
      abyVar.a(arrayList(list, arrayList2.get(i)));
      new abx().a(abyVar);
  }
  ```
- **上限 = 5 槽**：`acv.java:259-265`：
  ```java
  if (next.getType() == 23 && ... && actions.size() > 0) {
      acd.a.put(macroId, Integer.valueOf(arrayList2.size()));   // 先 put（即使 >=5）
      if (arrayList2.size() < 5) arrayList2.add(macroId);       // 再只收前 5 个
  }
  ```
  ⇒ 第 6 个及以后的 type23 会把 `acd.a` 的 index 写成 5 但**从不发槽 5 的数据**（`acd` 的 `[136][key][idx]` 引用一个不存在的槽）——原版 bug；鸿蒙 `MacroCodec` 已刻意改为 `slotIndexOf` 返回 -1（见其注释）。**Android 侧没有任何宏=10 的证据**；iOS 的「幽眼 10 个」文案不能当 Android 协议上限（见 §9.4 提醒）。
- 写宏时机：`acv.a(ParamsBean)` 的 Callable 里**先发全部宏**（`:242-272`），成功才走 mapping 写入（`:275-283`）。这里返回值恒 1（`:272`）——宏写入结果**不作为失败依据**。
- 无分包（USB 不是 `adl`）；`aby` 缓冲 300 → 宏字节 ≤300；帧 data = 1+300 = 301 → total 311。BLE 的 250 字节上限（`adl:135-137`）不适用于 USB。
- 宏存在性判定：需要读外部库 `touchdata/<pkg>/macro/macro_touch.d`（`acv.java:246-254`），`actions.size()>0` 才占槽。**Android 侧从哪里读宏文件**（路径常量 `zs.f`）没有逐一深挖；本仓 `MacroStore` 是可复用等价物。

### 5.2 幽眼最多几个宏？

- **Android 源码（唯一协议基准）：5（槽 0..4）**，依据 `acv.java:261`。
- iOS 文案说的 10（`YouyanProtocol.ets:42-43` 的 `K5_MACRO_SLOTS=10`）**不是 Android 证据**；若要用 10 必须有 iOS 反汇编/真机证据，并且要回答「宏指令里的 `[136][key][idx]` 用 1 字节 idx 能达到 9」——但 Android 侧所有写入路径只循环 `arrayList2.size()` 最多 5。**本基线建议按 5 实现**，10 依据另列。

---

## 6. 压枪（Gun）

- **`mConfigs`（`ajt`）4 字节 ↔ (1,17)**：`DeviceInfoActivity.writeConfig()`（`:571-587`）对 USB：`g.getUsbConnection().d().b(new byte[]{(byte) a[0], ..., a[3]})` → `ajq.b(byte[])` → `ajw` (1,17)。`DragViewConfigKeyShotAssist.a(HJDevice, ajt)`（`:225-239`）同样 USB → `d().b(4B)`；BLE → `adh.a(4B)`。
- **`ReadGunConfigParser (1,21)`**：`akk` 取 `data[0..3]` → `ajp.e().a[0..3]`（4 字节力度，**不校验长度**；`a(bArr)` 为空时 `a[0]` 会 AIOOBE——即要求至少 4B）。
- **`ReadGunIndexParser (1,23)`**：`akl` 取 `data[0]` → `ajp.e().b` → EventBus post。**b 是 0 起的当前压枪档索引**（`updateConfig` 显示 `getString(R.string.current_) + (this.mConfigs.b + 1)`，`DeviceInfoActivity.java:536`；`current_` 资源 = `当前：`）。**不是某个力度值**。
- `DeviceInfoActivity` 的 UI：`layout/activity_device_info.xml` 有 `tv_gunconfig_title`（`String shot_assist_config` = 「辅助射击配置」）、`tv_gunconfig_title2`（`当前：`+N）、`tv_config1..4` + `tv_config_msg1..4`（`config1..4` = 「配置1..4」）。4 个数值，各有 `BubbleSeekBar` 对话框；确认 → 改 `mConfigs.a[i]` → `updateConfig()` → 立刻 `writeConfig()`（(1,17) 全 4 字节）。`mConfigs` 初始 `new ajt()`。
- 读：`initViews()` 对 USB 调 `g.getUsbConnection().d().e()`（`:216`）→ 先 (1,21) 后 (1,23)；`akl` post `ajt`（c=0）→ 全量刷新。
- **Android USB 没有「设为当前压枪档」的写命令**（(1,23) 是只读查询；`akj/akl/akk` 只读；整个命令表无写 index）。iOS F1 的 0x2010 写当前档只在 USB/MFi 类有，Android 无对应命令。
- 读取值的符号：`akk` 里 `ajpVar.e().a[0] = a[0]` 是 byte→int 的 Java 符号扩展；若设备值 >127，UI 会显示负数（原版如此；是否真机会出现未证）。写时 `(byte) mConfigs.a[i]` 回写。鸿蒙如照原版实现需注意这一点（或与真机核对范围）。
- 这一组 4 值在 Android 里叫「辅助射击配置」；与 `KeysConverter` 的 type20 `support1..4`（`abw.e()` 的 4 字节、BLE 写后 0x2011）**同是 4 个值、名字相近，但源码里没有直接绑定**——只能确认它们都来自「4 项配置」概念。是否同一设备存储，**未证**。

---

## 7. 其它命令

### 7.1 ReportMode `(1,2)`（`akd`，1B）

- 发送：`ajd` 构造 `super(1,2,(byte)i)`；`ajq.a(int)`。
- 调用点：
  - 连接时 `ajq.c()` → `a(HjApp.e().j().b())`，`HjAppDataBean.b` 默认 **1**（`app/b.java:7`）；
  - `BaseHJDeviceService.setConnectType(HJDevice,int)` 对 USB → `ajp.b(i)` → `ajq.a(i)` → (1,2)（`BaseHJDeviceService.java:332-335`）；上层 `f.a(hj, i)` 也写 `HjAppDataBean.a(i)`（`f.java:134-144`）。
  - UI 调用：进入映射拖拽 `FloatViewManager.java:77-79` → `a(hj, 1)`；关闭拖拽 `:97-99` → `a(hj, 0)`；应用退后台 `app/a.java:88` → `a(hj, 0)`；`HjDevTestActivity.java:201/210`。
- **含义**：按调用时机，`1` = 进入配置/编辑模式，`0` = 回到普通 HID 键鼠模式。Android 源码**没有给 0/1 命名枚举**；这里「语义」来自调用点+命名 `setConnectType`，不是源码明文常量。
- **与 K3 的 V1 CMD 221 / V2 0xFFF6 不是同一个 wire**（Android K3 走 BLE `0x67` 帧，USB 走 `01 02` + `E3E3` 帧）；**概念对应**（都是 HID/CONFIG 切换）。收到 (1,2) 的 `akm` 只打日志，不回数据。
- 注意：连接后**默认已发 1**（配置模式）；若接上后要玩，须切 0。

### 7.2 MainVersion `(2,80)`

- 查询：data 0（`ajy`），在 `ajq.d()`（连接后）发。
- 响应（`akj`）：`data[0]=img`、`data[1]=v0`、`data[2]=v1`、`data[3..4]=git u16 LE` → `DeviceVersionBean` + `setImg` → `HJDevice.setDeviceVersion` → `ajp.a()`。
- `img` 的用途：`ConnectingActivity.java:240` 的 `getImg() == 0` → 直接进 `ACTIVITY_OAD_USB`（升级态）；`UsbOadActivity` 里 `getImg()==1` 时按 `d4UpdaterGitVer < 249` 决定先发 ChangeImg(0) 还是等下一段。默认 `DeviceVersionBean.img=1`。
- 也用于 `DeviceInfoActivity` USB 升级按钮门槛 8.9.235；`UsbOadActivity` 用 `getDeviceVersion().getImg()` 与 `getD4UpdaterGitVer()`。

### 7.3 UpdaterVersion `(3,85)`

- 查询 data 0（`ake`），连接后与 MainVersion 一起发（先 3,85 后 2,80）。
- 响应（`akn`）：`a(bArr,7)` = `data[1..2]` u16 LE → `HJDevice.setD4UpdaterGitVer`。**data[0] 不读**（语义未证）。
- 用途：`UsbOadActivity.java:130` 的 `getD4UpdaterGitVer() < 249` 门槛；`ConnectingActivity` 的 OAD 路径。

### 7.4 DfuIndex `(3,84)`（响应）

- `akg`：`data[0], data[1]` → `new ajs(lo,hi)`，`index = lo \| hi<<8`（LE）→ EventBus post。
- `UsbOadActivity.writeOad`：`seek(index*128)` 读 128B → `ajq.a(index, block)`（(3,84) 写，见 §7.5）。

### 7.5 ChangeImg `(3,81)`（`aju`）

- data 1B（image index）。`ajq.b(int)` → `aju`。调用：`UsbOadActivity.java:135` 在 `img==1 && d4UpdaterGitVer>=249` 时 `g.b(0)`。无解析器。

### 7.6 DFUStart `(3,83)`（`ajv`）与 OAD `(3,84)`（`ajz`）

- DFUStart data（10B）：`E2 E2 | img u8 | 00 00 | git u32 LE | size u8`。`ajv(int i, int i2, int i3, int i4)` 的第 3 个参数（`i3`）= `DeviceVersionBean.parse(target).getV_git()`，第 4 个=`128`（块大小）。`UsbOadActivity.java:158`：`g.a(imageIdx, targetGit, fileLen, 128)`。无解析器。
- OAD data：`index u16 LE`（`b(i)&0xFF, a(i)&0xFF`，即低字节先） + `00 00` + 数据（128B）。`ajq.a(int,byte[])` → `ajz`。**按政策：只登记、不实现写入**（`AGENTS.md §2.3`）。
- 额外：`UsbOadActivity.onViewClicked` 发裸 `new akf(3,55,new byte[0])`（`UsbOadActivity.java:197`）——无解析器、语义未证（疑似 OAD 结束/退出）；不要凭猜实现。

### 7.7 `(3,55)` 裸包

同 §7.5 末尾。全仓唯一 `new akf(` 直接构造（`grep -rn 'new akf('` → 1 行）。

### 7.8 `(1,1)` KeyMouse 输入事件（`aki`）

`aki.a(byte[] bArr, ajp)` 收到**内层帧**后：
```
b = data[0..5]   (bArr[6..12])   → 指针/鼠标键
c = data[6..13]  (bArr[12..20])  → 修饰键/键盘
```
**data 布局（14 字节）**：

| data 偏移 | 内容 |
|---|---|
| 0 | 鼠标键位图（8 bit）。bit i → 内部键码：0→25（M_LEFT）、1→26（M_RIGHT）、2→27（M_MIDDLE）、3→34（EX1）、4→35（EX2）、5→36（EX3）、6→37（EX4）、7→38（EX5） |
| 1..2 | **X（大端有符号 16：`b[1]<<8 \| b[2]`）** |
| 3..4 | **Y（大端有符号 16：`b[3]<<8 \| b[4]`）** |
| 5 | 滚轮：`ajp.a(-(int) b[5])`（取负后作 onMousez 值） |
| 6 | 修饰键位图（bit0→290, 1→291, …, 7→297）→ 内部码：290 LEFT_CTRL(131)、291 LIFT_SHIFT(119)、292 LEFT_ALT(133)、293 LIFT_WIN(132)、294 RIGHT_CTRL(138)、295 RIGHT_SHIFT(130)、296 RIGHT_ALT(135)、297 RIGHT_WIN(136)（`i.java:136-151`） |
| 7 | 键盘状态标志：`==0` 才处理 data[8..13] |
| 8..13 | 6 个 HID usage；`i.a(usage+300)` → 内部键码（如 4→`i.a(304)=107`；`i.java:152-491`） |

- `b()`（data[0..5]）逻辑（`aki.java:63-86`）：`key` 位图与上一帧 `this.a` 异或，逐 bit → `ajpVar.a(code, newState)`；X/Y 用 `alc.a(bArr[2],bArr[1])`（**大端**）并只在非 0 时 `ajpVar.b(x,y)`；滚轮非 0 时 `ajpVar.a(-wheel)`。
- `c()`（data[6..13]）（`aki.java:88-126`）：修饰位图异或 → 逐 bit `ajpVar.a(i.a(290+i), state)`；`if (bArr[1]==0)`（= data[7]==0）才处理后面的 6 个 usage：把**上一帧** `this.f` 的非 0/1 字节放 HashSet，新帧里若任意字节==1 则直接 return（不更新）；否则新出现非 0 且不在 HashSet 的 → 按下 `ajpVar.a(i.a(usage+300), 1)`；HashSet 剩余的旧键 → 抬起 `ajpVar.a(i.a(usage+300), 0)`；最后 `this.f = data[8..14]`。
- 说明：`i.a()` 的 switch 里 `300..303` 无 case（→ `KEY_ERROR=-999`）；`304..` 才映射（`i.java:152-491`）。`i.a` 的总表很长，不必照抄，复刻映射即可（仅取用到的 usage）。
- 这里**不是小端**：X/Y 是 `b[1]<<8|b[2]` 形式（`alc.a(byte,byte)` 首参=低字节，而调用把 `bArr[2]` 当低）。实现时别顺手按 LE 读。

### 7.9 对于 `i.a()` 的缺失/特殊

- `i.a(int)` 是巨大的 switch；`i.a(usage+300)` 采用「HID usage + 300」的偏移。没有默认偏移算法，**必须按 switch**。
- `KeyEventArgs` 的 action：`1`=按下、`0`=抬起（`aki` 传入 1/0；`ajpVar.a(code, i3 & b == 0 ? 0 : 1)`）。

---

## 8. Android 幽眼 UI 功能清单（与 K3 差异）

**能做的（Android 实际有调用链）**
- USB 设备发现/授权/连接（`ajr`→`WaitingPresenter`/`ConnectQuestionActivity`→`ConnectingActivity`→service→`ajp`）。
- 读取：MainVersion (2,80)、UpdaterVersion (3,85)；连接后默认 (1,2)=1。
- 设备详情：名称「幽眼」、固件版本（v0.v1.git）、序列号（`HJDevice` 默认 `000…`）等；隐藏了兼容固件版本、连接参数。
- 辅助射击配置：4 个值读写 `(1,21)/(1,17)`；读当前档 `(1,23)`；UI「配置1..4」「当前：N」。
- 逍遥映射写入 `(1,16)`：走同一份 `acv`（`acu`），`XiaoyaoCodec` 编码 + USB 尾；无回读/无确认。
- 宏：`(1,18)` 逐槽 0..4（最多 5 槽）；UI 入口受 `8.2.846` 门槛与 type23 ≥5 限制。
- 输入事件解析（1,1）—— USB 直连时键鼠通过 USB 事件上报（`aki`）。
- 固件升级 UI 入口（需 `≥8.9.235`；USB→`UsbOadActivity`）；**政策上只登记，不写**。
- 切换 HID/CONFIG：`setConnectType`→(1,2)（0/1）。

**不能做的 / 没有的**
- **没有 A/M 双槽**：USB 无读映射、无 A/M 通道、无 0x2100/0x2102/0x2103 等价物；slot 恒 1（§4.3）。
- **没有设备侧「设为当前压枪档」**：只能读 `(1,23)`。
- **没有写回确认/回读**：`(1,16)/(1,17)/(1,18)/(1,2)` 无 ACK/无解析器；`abt.a()` USB return 0 在判空之前。
- **没有** 音频/亮度/随机点击/发包间隔/辅助触控/鼠标回中延迟等——Android USB 命令表里没有（iOS K5 才有）。
- **没有 `abw.e()` 的 support 4 字节通道**（BLE 的 0x2011 无 USB 等价）；`type20 support1..4` 在 USB 映射中仅影响 `abw.e()`，但没被发出去；`supportRepeatSupport` 只看 bool。
- **没有**「连接参数」（BLE `adh.g()` 等）的 USB UI；`mConnectionParametersView` 隐藏。

**其它 UI 差异**
- `DeviceInfoActivity:213-224`：USB 隐藏 `mCompatFwVerView`、`mConnectionParametersView`；不调 `adh.g()`，改调 `e()` 读压枪。
- `DeviceInfoActivity:334`：USB 固件更新按钮 `version < 8.9.235` 禁用。
- `DeviceInfoActivity:399`：USB 不做 HID 连接错误图标判断。
- `DeviceInfoActivity:469`：升级走 `ACTIVITY_OAD_USB`。
- `FormalOadListFragment:111`：USB 固件列表走 `ACTIVITY_OAD_USB`。
- `UsbOadActivity:85`：非 USB 直接提示并退出。
- `helper/interceptor/g.java:30`：USB 跳过手机型号/能力检查。
- `mvp/presenter/f.java:250`：USB 不启动 TouchService；`:271` 不做 BLE 的后处理。
- `helper/h.java:84`：USB 策略恒 3（`acu`），跳过游戏/型号判断。
- `HJDevice.supportRepeatSupport` USB true（所以 `acd` 的 type20 走 `3,(10-freq)*2` 而不是 `16`）。
- `abw:95` 的 USB 尾。

---

## 9. 鸿蒙侧建议（对照 `XiaoyaoCodec` / `MacroCodec` / `XyDeviceProfile`）

### 9.1 已经可复用 / 已验证一致

1. **`XiaoyaoCodec.encode`**：与 `abw.d()` 的段序、计数、`acc` 38B 头、版本分支逐项一致（本次逐行核对）。
2. **`supportRepeatSupport(dev)`**（`XiaoyaoCodec.ets:590-599`）：**已经**先判 `(deviceType & 256) !== 0 → true`，与 Android `HJDevice.supportRepeatSupport` 一致。⚠ 保证 `XyDeviceProfile.deviceType` 带 256 位（259）。
3. **`encodeUnchecked` 的 USB 尾**（`:715-718`）：`(deviceType & 256) !== 0` → 追加 `F0 00`（`USB_TAIL_BYTES`），与 `abw.java:95-98` 一致、且不计数。
4. **`decode` 的 USB 尾**（`:1257-1263`）：遇到 `F0` 会补 USB 位；确保「解码 → 重编码」往返。
5. **`MacroCodec`/`MacroStore.plansForWrite`**：槽位 0 起、`slot=max 5`、`MACRO_BYTES_LIMIT=250` 是 BLE 限制（USB 不在 `adl` 路径，**不要用它拦 USB**；`aby` 是 300 缓冲）。
6. `XyDeviceProfile` 的 4 个版本分支常量：8.1.777 / 8.2.844 / 8.5.884 已由 `compareVersion` 用上。

### 9.2 需要新增 / 修改

- **USB 设备画像**：`deviceType=259`（必须），`deviceIC=19`（仅展示）、`deviceName="D4"`；`strategyCode=3`（Android `acu.c()`；对 USB 编码字节无影响，但语义正确）。
- **`EditCodec.validate`**：当前 `deviceType` 1..8 合法 → 259 会被报 `设备型号越界`。USB 路径需要放行 259（并同步 `MappingConst.DEVICE_MAX` 的语境或提供 `isUsb` 旁路）；`EditCodec.fromPresetText(deviceType=…)` 也只接受 1..8 → 不应把 259 传进去选行（可先按型号 3 选 `.d` 行，再把 profile 改成 259）。
- **`XyPresetBridge` 的 `.d` 头 device 校验**（`XyPresetBridge.ets:979-1000`）同样 1..8；保持不动，另走 USB profile。
- **`DeviceCapabilities.of` / `ConnSnapshot.capability.type`**：没有 259 的模型；USB session 需要自建 `DeviceCapability{type:259}`（或独立 `usb` 字段），并保证 `EditorPage.syncDeviceProfile()` 不再用 BLE `snap.capability.type` 覆盖它。
- **版本**：接 MainVersion 回包赋 `versionMajor/versionMinor/versionGit`；按 `(2,80)` 字节解析（见 §7.2）。`versionGit` 缺失时沿用现有「8.5.884 保守高版本」但需提示；不要用 8.2.846。
- **帧层**：Android 的 `ajq.a` 不能照抄（切片 bug）；用 `YouyanFrameReader` 按 `totalLen` 做流式重组；发送用 `akf` 规则（`totalLen = data+10`, `innerLen = data+6`）。
- **ReportMode**：连接后默认发 1（Android 默认 `HjAppDataBean.b=1`）；进入编辑/输入页发 1、退出/回 HID 发 0；**这与 K3 的 CONNECT_TYPE 是两套 wire**，不要复用 K3 帧。
- **`XyConst.MAX_BLOB=291`**：BLE 传输限制；USB 不套用。转为「payload ≤300、帧 ≤311（宏）」的 USB 上限。
- **slot/gameId**：USB 写 `slot=1`、`gameId` 取「包名 → game id」（Android DB）；若没有 DB，就沿用 `EditMapping.gameId` 并在 UI 说明。
- **写后「成功」**：不要假称成功。Android 只保证入队（`ajt.a` 0）；如需确认，只有 (1,21)/(1,23) 可读（压枪），没有映射回读。
- **versionGate 8.2.846**：只用于「宏/重复设置 UI 门槛」；**不是** `abw` 分支门槛。

### 9.3 对当前工作区新文件的初步核对（**非基线，写入时尚在变化**）

写文档时工作区已出现 `entry/src/main/ets/protocol/YouyanProtocol.ets` 等（未提交）。快速对照发现：
- `buildFrame` 的 `totalLen`/`innerLen` 推导正确；`parseFrame`/`YouyanFrameReader` 做加法校验合理（Android 不验 `02 02`/`E3 E3`，多校验不会错）。
- `YouyanConst.K5_MACRO_SLOTS = 10` **与 Android `acv.java:261` 的 5 冲突**；Android 基线只能证 5（§5.2）。如不另补 iOS 证据，建议按 5；文档/自检里不要把它写成 Android 事实。
- `YouyanConst.FRAME_MAX_LEN = 4096` 是防御值（Android 没有）；可保留，但要在注释里写明「非 Android 来源；Android 读取缓冲 256、编码上限 300」。`DATA_MAX_LEN=4086` 同理。
- `YouyanCmd.RANDOM_DELTA = 0x0118` 的注释写「（1,18：`01 18`）」——`0x0118` 解出来是 `(1,24)`，wire 字节 `01 18`；Android 的 `(1,18)` 是 `0x0112`（Macro）。**看注释时不要把十进制 18 与字节 0x18 混了**（Android `super(1,18)` 是十进制 → 字节 `01 12`）。
- `encodeParams()` 把 `deviceType` 兜底改成 259 时把 `strategyCode` 置之不管——对字节无影响（USB 短路），但若要写「Android 画像」建议同时 `strategyCode=3`。
- 由于这是我最后一次读盘时的状态，以上仅作提示，以最终 lead 决定为准。

---

## 10. 复现命令与未证项

### 10.1 复现（全部实际跑过）

```bash
# 帧
sed -n '22,59p' re/android/jadx/sources/z1/akf.java
sed -n '24,34p' re/android/jadx/sources/z1/ajq.java
sed -n '1,20p'  re/android/jadx/sources/z1/ajo.java
sed -n '19,25p' re/android/jadx/sources/z1/ako.java

# 连接生命周期
sed -n '34,84p'  re/android/jadx/sources/z1/ajp.java
sed -n '1,143p'  re/android/jadx/sources/z1/ajn.java
sed -n '539,550p' re/android/jadx/sources/com/handjoy/utman/hjdevice/BaseHJDeviceService.java
sed -n '60,68p;120,133p' re/android/jadx/sources/com/handjoy/utman/hjdevice/HJDevice.java

# 发送/解析
grep -rn 'super(1, \|super(2, \|super(3, ' re/android/jadx/sources/z1/*.java
sed -n '16,24p'  re/android/jadx/sources/z1/akp.java
sed -n '11,20p'  re/android/jadx/sources/z1/akj.java       # MainVersion 偏移
sed -n '11,17p'  re/android/jadx/sources/z1/akk.java       # ReadGun
sed -n '13,17p'  re/android/jadx/sources/z1/akl.java       # ReadGunIndex + EventBus
sed -n '11,15p'  re/android/jadx/sources/z1/akn.java       # UpdaterVersion
sed -n '13,15p'  re/android/jadx/sources/z1/akg.java       # DfuIndex
sed -n '57,126p' re/android/jadx/sources/z1/aki.java       # KeyMouse

# Params / USB / 宏 / 压枪
sed -n '48,114p' re/android/jadx/sources/z1/abw.java
sed -n '16,26p'  re/android/jadx/sources/z1/acc.java
sed -n '94,115p' re/android/jadx/sources/z1/abt.java
sed -n '220,293p' re/android/jadx/sources/z1/acv.java
sed -n '32,79p'  re/android/jadx/sources/z1/aby.java
sed -n '20,33p'  re/android/jadx/sources/z1/abx.java
sed -n '11,17p'  re/android/jadx/sources/z1/akk.java
sed -n '530,587p' re/android/jadx/sources/com/handjoy/utman/ui/activity/DeviceInfoActivity.java
sed -n '300,330p' re/android/jadx/sources/com/handjoy/utman/drag/views/config/DragViewConfigKeyShotAssistUtman.java

# 版本门槛
grep -rn 'new DeviceVersionBean(8' re/android/jadx/sources/com/handjoy/utman --include=*.java
grep -rn '846' re/android/jadx/sources/com/handjoy/utman --include=*.java

# 工作区鸿蒙对照
grep -n 'supportRepeatSupport\|USB_DEVICE_BIT\|USB_TAIL\|encodeUnchecked' entry/src/main/ets/protocol/XiaoyaoCodec.ets
grep -n 'DEVICE_MIN\|DEVICE_MAX\|deviceType' entry/src/main/ets/protocol/EditCodec.ets | head -40
```

关键 grep 输出（摘要）：
- `grep -n 'super(1,\|super(2,\|super(3,' z1/*.java` → 12 个类 + 1 裸 `new akf(3,55)`。
- `grep -rln 'isUsbDevice' …` → 上面 §1.5 的表。
- `grep -rn '846' com/handjoy/utman` → 仅 `DragViewConfigKeyRepeatUtman.java:119`、`DragViewConfigContainer.java:187`（两个 UI 门槛）；编码相关的 `new DeviceVersionBean(8,…)` 只有 8.1.777、8.2.844、8.5.884、8.9.235 → **没有 8.2.846 的协议分支**。
- `apktool/smali_classes2/z1/ajp.smali` 构造：只有 `iput-object ...->c` / `->a` / `->d` / `->e`，**没有 `->b`（Context）** → ajp.b 未赋值属实。

### 10.2 未证 / 推断（明确标出）

| 项 | 状态 |
|---|---|
| `gameId` 查不到时的返回值 | **未证**（DAO 实现不在 jadx 输出） |
| `UpdaterVersion` 响应的 `data[0]` 含义 | 未读（`akn` 只读 `data[1..2]`） → 未证 |
| `(3,55)` 语义 | 仅 `UsbOadActivity:197` 一处裸包，无解析器，**未证**（别实现） |
| `DeviceInfoActivity` USB 场景 `onStrategyReady(i)` 的 `i` 值来源 | 来自 `alh.e()`（设置项）——USB 下是否=3 未追到赋值点 |
| 「辅助射击配置」4 值 == type20 `support1..4` | 名字/数量一致，但**无直接赋值链** → 未证 |
| `ReadGunIndex` b 具体是「档位」还是「配置组序号」 | 源码只能证明「0 起索引 + UI 显示 b+1」；命名来自 `current_`，「当前档」是用法推断 |
| `img` 值枚举（0/1 之外） | 只见到 `==0` → OAD、`==1` → UsbOad 分支；其它值未证 |
| USB 一次 `read` 是否可能多帧/半帧 | 不能从静态源码证明；**没有重组代码是事实**；设备行为须真机验证 |
| `(1,13)` 等 iOS K5 命令在 Android USB 是否存在 | **否**（Android 全命令表里没有） |
| 宏 10 个（iOS 文案）在 Android | **没有 Android 证据**；Android 上限 5 |
| `i.a()` 是否覆盖全部 HID usage | 不是（`300..303` 等无 case）；只按 switch 映射 |
| 吞吐/时延/ACK 超时 | Android USB 无超时/无重试/无 ACK 代码 |
| Harmony USB 接入（`YouyanUsb.ets`/`YouyanSession.ets`）行为 | 写入时仍在变化，**本基线不评**；只对照协议层 `YouyanProtocol.ets`（§9.3） |

### 10.3 特别澄清（与任务描述的出入）

- **`8.2.846` 不是协议门槛**：编码分支只有 `8.1.777`（`acd.java:114`）与 `8.2.844`（`abw.java:87`）；`8.2.846` 仅两处 UI 门槛（`DragViewConfigKeyRepeatUtman.java:119`、`DragViewConfigContainer.java:187`）。不要再把它当「USB 版本门槛」。
- **`abw.e()` 不发给 USB**：只有 BLE `adl.java:207` 调它（0x2011）；USB 没有等价命令。
- **USB 不是 `deviceType==4`**：USB 是 259，`deviceType==4` 是 Tmax（`hjdevice/a.java:148`）；所以 USB 的鼠标段是**要写的**。
- **`isUsbDevice` 位是 256**，不是 0x100 之外的东西：`259 = 3 \| 256`，`HJDevice(ajp)` 硬编码；`DeviceTypeWrap` 的 10 与此无关。

---

*本文件为跨轮基线；后续真机验证结果请另开 docs 条目并在本文件首部加指向。*
