# HandJoy 触摸注入通道技术规格（逆向结论）

> 目标 APK：`zhiwan.apk`，包名 `com.sta.mz`，应用名 HandJoy 键鼠配置工具（内部代号 utman）。
> 证据目录：主程序 `re\jadx\sources\`（classes.dex/classes2.dex），两个 app_process 服务端 `re\jadx_extra\sources\`（`htouch.dex` / `touchservice.dex`），APK 解包原件 `re\apk\assets\support\`。
> 文档日期：2026-12-11。凡标「未确认」者为静态分析未闭环处，检索范围在 §7 说明。

---

## 0. 一页速览

### 0.1 链路图（三条注入通道 + 一条真实触摸回传通道）

```
 HandJoy 手柄/键鼠
        │ BLE GATT（见 01-ble-protocol.md）
        ▼
 HJDeviceService（AIDL: IConnectionServiceInterface）
        │ onKey / onMotion / onAbsPad / onMouse / onMousez
        ▼
 DeviceListener ──► DeviceAdapter(e) / ActionBuilder(a) ──► 动作对象 air 子类
        │                                                   （点击/滑动/摇杆/连点…）
        │                                                            │ 生成 ais(TouchCommand)
        │                                                            ▼
        │                                              TouchImitator(aiv) 1ms 循环聚合
        │                                                     ╱              ╲
        │                        【模式 C 容器】aif/ahr            【模式 A/B】aiw
        │                             │ Binder                        │ TCP 127.0.0.1:7890
        │                             │ IInputEventCallback           │ ASCII 行
        │                             ▼                               ▼
        │                 game 进程内 HandJoy 插件           htouch.jar 或 touchservice.jar
        │                 ViewRootImpl.enqueueInputEvent      （uid 0 或 uid 2000）
        │                             │                               │ MotionEvent
        │                             │                               ▼
        └─────────────────────────────┴───────────────► InputManager.injectInputEvent
                                                                    │
                                                                    ▼
                                                        系统输入管线 → 目标游戏
```

另有一条**反向**通道（真实手指位置回传，用于压枪/真实触摸跟随）：

```
 /dev/input/* ──► hjserver（native, assets/support/hjserver）──TCP 127.0.0.1:7891──► App(ScreenEventReader)
                  发出 "0|sendevent touch a n id i x y …" / "0|sendevent reset"
                  App 回写 "0/1<pkg>"、"2"（reset）、"3<pkg>"（loadGame）
```

### 0.2 端口 / 协议一览

| 端点 | 传输 | 编码 | 方向 | 用途 | 证据 |
|---|---|---|---|---|---|
| `127.0.0.1:7890` | TCP | ASCII 行（`\r\n`/`\n`） | App → 服务端 | **触摸注入主通道**（本文明主体） | `re\jadx\sources\z1\aiw.java:95`、`re\jadx_extra\sources\com\handjoy\util\Constants.java:47`、`re\jadx\sources\z1\acz.java:38` |
| `127.0.0.1:7891` | TCP | ASCII 行 | 双向 | 真实触摸回传 / 屏幕控制（压枪、真实手指出图） | `re\jadx\sources\z1\ajc.java:20`、`re\jadx\sources\z1\ajd.java:82`、`re\jadx\sources\z1\aje.java:26`、`re\apk\assets\support\hjserver`（字符串 `0|sendevent touch %d %d %d`、`0|sendevent reset`） |
| `localhost:55101` | UDP | 文本 `1` | 服务端起服后广播 | 「服务端已上线」 | `re\jadx_extra\sources\com\handjoy\touch\TouchServer.java:173-178`、`re\jadx_extra\sources\com\handjoy\touchserver\TouchServer.java:15-50` |
| `:16730`（源端口 8888） | UDP | 文本状态串 | App → 监听方 | `TOUCHSERVER_CONNECTED` / `TOUCHSERVER_DISCONNECTED` 等 | `re\jadx\sources\z1\aiq.java:26-29`、`re\jadx\sources\z1\ajh.java:30-102` |
| `127.0.0.1:7888` | TCP | **ADB 协议**（非触摸协议） | App → adbd | 激活用：借 shell 权限拉起服务端 | `re\jadx\sources\com\handjoy\utman\touchservice\adb\a.java:61,75`、`re\apk\assets\support\hinit.sh:2` |
| 抽象 Unix socket `com.handjoy.touch.service` | LocalSocket | 同上 ASCII 行 | — | **死代码**（编译期条件恒假） | `re\jadx_extra\sources\com\handjoy\touch\TouchServerSocket.java:14`、`Constants.java:8,39` |

### 0.3 关键结论（先看这 8 条）

| # | 结论 | 证据 |
|---|---|---|
| 1 | **不是二进制协议**：注入通道是「本机 TCP + 纯 ASCII 行」，无魔数、无长度域、无序号、无 CRC/HMAC、无加密、无鉴权 | `aiw.java:130-148`（拼串+写 CRLF）、`TouchCommandHandler.java:21-41`（switch 字符串）、`PacketData.java:41-54`（按 `\|` 和空格切分） |
| 2 | **帧格式**：`0\|sendevent touch <action> <count> <pointerId> <id0> <x0> <y0> [<id1> <x1> <y1> …]` + `\r\n`，字段全为十进制 ASCII | `aiv.java:228-230`、`aiw.java:130-132`、`MotionBuilder.java:20-46` |
| 3 | **唯一的特权动作**：服务端进程反射调用 `InputManager.injectInputEvent(InputEvent,0)`；服务端以 **root(uid0)** 或 **shell(uid2000)** 运行 | `ReflectInputManager.java:48-58`、`TouchInput.java:195-216`、`re\apk\assets\support\htouch:4`、`startservice:4` |
| 4 | 服务端有**两套实现**，客户端同一帧两套都能吃：`htouch.jar`（旧，`EchoServer` 入口）与 `touchservice.jar`（新，`QuickServer` 入口）；握手差异见 §2.2 | `EchoServer.java:294-367`、`touchserver/TouchServer.java:52-65`、`aiw.java:112-120` |
| 5 | 会话唯一「鉴权/协商」是心跳回包：回 `new` = 新服务端，回 `0` = 旧服务端（客户端只打日志并降级） | `TouchCommandHandler.java:47-49`、`touch/TouchServer.java:37-41,94-97`、`aiw.java:112-120` |
| 6 | 坐标是**绝对像素**（不做归一化）；配置文件里归一化到 `5760×3240` 画布，运行时按真实分辨率换算 | `KeyBean.java:465-479`、`MotionBean.java:157-167`、`BaseBean.java:6,12-18`、`aai.java:34-62` |
| 7 | pointerId 从**固定池**分配：容器模式 `5..31`，ADB/root 模式 `0..31`（共 32 槽） | `ais.java:6,12,15-25`、`act.java:109`、`acw.java:129` |
| 8 | 容器模式（GoPlay/VirtualApp）是**进程内注入**：`ViewRootImpl.enqueueInputEvent(...)` 反射调用，**不需要 root/ADB**，移植价值最高 | `ayf.java:8-11`、`MotionEventController$1.java:38-42`、`ahr.java:16-24`、`aif.java:39-46` |

---

## 1. 注入链路全景

### 1.1 上游：事件从哪来

| 环节 | 说明 | 证据 |
|---|---|---|
| 设备事件 | 手柄/键鼠经 BLE 上报，由 `HJDeviceService` 解析后通过 AIDL 回调 `IDeviceActionCallback` 分发 | `re\jadx\sources\com\handjoy\utman\touchservice\service\DeviceListener.java:16,33-45` |
| 按键 | `onKey(device, KeyEventArgs)`；`KeyEventArgs.getAction()`：`1=DOWN, 0=UP` | `DeviceListener.java:34-45`、`re\jadx\sources\com\handjoy\utman\hjdevice\eventargs\KeyEventArgs.java:46-56` |
| 摇杆 | `onMotion(device, MotionEventArgs)`（motionId 1/2），`onAbsPad(x,y)` 浮点绝对量 | `DeviceListener.java:98-125`、`MotionEventArgs.java:48-58` |
| 鼠标 | `onMouse(dx,dy)`、`onMousez(z)` | `DeviceListener.java:175-191` |
| 映射引擎 | `ActionBuilder` 按 `ParamsBean` 把每个按键/摇杆绑定翻译成 `air` 动作对象（点击、滑动、连点、摇杆、宏…） | `re\jadx\sources\com\handjoy\utman\touchservice\service\a.java:66-73,367-463` |
| 动作调度 | `DeviceAdapter` 16ms tick 驱动所有动作对象，产出 `ais(TouchCommand)` | `service\e.java:93-100,130-160,172-185` |
| 聚合发送 | `TouchImitator(aiv)` 1ms 循环，把队列里的 `ais` 聚合成完整多点帧 | `re\jadx\sources\z1\aiv.java:102-118` |

### 1.2 模式总览

| 模式 | 触发/选择 | 服务端进程 | 运行身份 | 注入点 | 需要什么 |
|---|---|---|---|---|---|
| **A. root（utman）** | 策略 `acv`（`c()==0`），且 `su` 可用 | `/data/local/tmp/.handjoy/htouch`（脚本）→ `app_process … com.handjoy.touch.EchoServer 0` + `hjserver` | uid 0 | `InputManager.injectInputEvent`（htouch.jar 内 `TouchInput`） | 手机已 root |
| **B. ADB（XiaoY）** | 策略 `acw`（`c()==1`）；自动模式在「无 root/root 检测失败」时选它 | 先由 adbd(`sh`) 执行 `/sdcard/datas/hinit.sh` → `hinit` → `app_process … com.handjoy.touchserver.TouchServer`（`touchservice.jar`）+ hserver | **uid 2000（shell）** | `InputManager.injectInputEvent`（`ReflectInputManager`） | 开发者选项 + USB 调试（或无线调试）+ 用户授权 ADB 密钥 |
| **C. 容器（GoPlay）** | 策略 `act`（`c()==2`），游戏跑在 VirtualApp 式容器内 | 无独立服务端进程 | App 自身 | **game 进程内** `ViewRootImpl.enqueueInputEvent` | 无需 root/ADB；依赖容器宿主（引擎包）与注入到游戏的插件 |
| **D. USB（设备侧）** | 策略 `acu`（`c()==3`），`HJDevice.isUsbDevice()` | 无 | 无 | **不注入**：把键位/摇杆参数下发给手柄固件，由硬件按 BLE/USB HID 上报按键 | 手柄 USB 连接 |
| 无障碍 | `FgPkgAssitDetectService` | — | — | **不注入**，仅检测前台包名并发广播 | `re\jadx\sources\com\handjoy\utman\drag\service\FgPkgAssitDetectService.java:10-33` |

> 模式选择：`h.java:80-127`（`isUsbDevice()→3`、`ald.a(pkg)→1`、设置项 `alh.a().e()` 为 2 时选容器、0 时按 root 能力在 0/1 之间选、-2 自动）。
> 无障碍服务在 Manifest 中确实存在（`BIND_ACCESSIBILITY_SERVICE`），但实现只做 `TYPE_WINDOW_STATE_CHANGED` 前台包名检测，与触摸注入无关：`re\apk\AndroidManifest.xml`（`FgPkgAssitDetectService` 条目）、`FgPkgAssitDetectService.java:20-33`。

### 1.3 模式 A：root（su）启动序列

```
[App] acy.run()
  ├─ c(context)      : 把 assets/support/{htouch.jar,htouch,hjserver,hinit,startservice,touchservice.jar,tpl_hinit.sh} 落盘
  │                     → /sdcard/utman/cache/*（zs.c） 以及 /sdcard/datas/hinit.sh（zs.a + "/datas/"）
  ├─ aar.a()         : root 检测（遍历 /sbin,/system/bin,/system/xbin,… 找 su）
  ├─ a(context)      : 以 su 执行一串 shell（见下）
  └─ acz.a(context)  : 先探测 7890；不通则 su 执行 /data/local/tmp/.handjoy/htouch
```

| 步骤 | 命令/内容 | 证据 |
|---|---|---|
| 1 权限检查 | `aar.a()` 遍历 11 个目录找 `su`；再用 `aak.a(new String[]{...}, true)` → `Runtime.getRuntime().exec("su")` | `re\jadx\sources\z1\aar.java:330-339`、`re\jadx\sources\z1\aak.java:76` |
| 2 建目录 | `rm -Rf /data/local/tmp/.handjoy/`、`mkdir …`、`chmod 777 …`、`mkdir …/dalvik-cache` | `re\jadx\sources\z1\acy.java:58` |
| 3 拷二进制 | `cp /data/data/<pkg>/cache/htouch /data/local/tmp/.handjoy/`、`dd if=… of=…`、`chmod 777`、`chown shell`（htouch / htouch.jar / hjserver 三个） | `acy.java:58` |
| 4 起服务 | `acz.b()` → `aak.a("/data/local/tmp/.handjoy/htouch", true)` → 退出码 0 视为成功（调用链 `acy.run():37-47` → `acz.a(ctx):17-33` → `acz.b():43-47`） | `acy.java:37-47`、`acz.java:17-33,43-47` |
| 5 脚本内容 | `htouch`：`export CLASSPATH=/data/local/tmp/.handjoy/htouch.jar; export ANDROID_DATA=/data/local/tmp/.handjoy; trap "" HUP; exec app_process /data/local/tmp/.handjoy com.handjoy.touch.EchoServer 0 > /dev/null 2>&1 &` 再 `hjserver &` | `re\apk\assets\support\htouch:4-5` |
| 6 服务端启动日志 | `ES 2.01.21` / `MS 2.01.21` 打到 `/data/local/tmp/es_error.log`（并 chmod 777） | `EchoServer.java:20,177,294-308` |
| 7 就绪信号 | 起 `TouchServer` 后打印 `Touch Service Started OK.` 并 `broadcast("1")` → UDP `localhost:55101` | `touch/TouchServer.java:66-71,173-178` |

脚本里 **没有** `setprop`（root 路径不需要 adbd）；`setprop service.adb.tcp.port 7888` 只出现在 ADB 路径的 `hinit.sh` 与 native `hinit` 中。

### 1.4 模式 B：ADB（无线/USB 调试）+ app_process 启动序列

这是一条**完整的自研 ADB 客户端**链路：App 自己实现 ADB 协议（RSA 密钥对 + `AUTH` + `shell:` 流），通过本机 adbd 拿到 shell 权限。

| 步骤 | 内容 | 证据 |
|---|---|---|
| 1 前置 | 需 `Settings.Secure adb_enabled > 0`；部分机型再校验 `persist.security.adbinput` | `re\jadx\sources\z1\alk.java:377-387` |
| 2 生成/加载密钥 | 私钥 `/sdcard/datas/priv.key`，公钥 `/sdcard/datas/pub.key`（`zs.v = /sdcard/datas/`） | `adb\a.java:19-20`、`z1\zs.java`（`v` 字段） |
| 3 连 adbd | `new Socket("127.0.0.1", 7888)` → `rh.a(socket, crypto)`（ADB 连接）→ `a2.a()`（AUTH 握手） | `adb\a.java:61,70-80` |
| 4 开关 TCP 端口 | `hinit.sh` 与 native `hinit` 均执行 `setprop service.adb.tcp.port 7888`（让 adbd 额外监听 TCP 7888，普通 App 才连得上） | `re\apk\assets\support\hinit.sh:2`、`hinit` 字符串 `setprop service.adb.tcp.port 7888` |
| 5 执行脚本 | `rk a3 = a2.a("shell:")` → `a3.a("sh /sdcard/datas/hinit.sh &\n")` → `a3.a("exit\n")` → sleep 2000ms → close | `adb\a.java:82-87` |
| 6 脚本落盘 | `aar.a(context,"support/tpl_hinit.sh", zs.a+"/datas/", "hinit.sh")` → 读文件后用 `{{cacheDir}}` 替换为 `zs.c`（`/sdcard/utman/cache`） | `acy.java:236-239,252-265` |
| 7 脚本主体 | 清理 → `mkdir /sdcard/.hlock`、`/data/local/tmp/.hlock`（777）→ `mkdir /data/local/tmp/.handjoy` + `dalvik-cache`（777）→ 从 `/sdcard/utman/cache/`（或 `{{cacheDir}}`）拷贝 6 个文件 → `chmod 777` → `setprop service.adb.tcp.port 7888` → `/data/local/tmp/.handjoy/hinit com.sta.mz` | `hinit.sh:2`、`tpl_hinit.sh:2` |
| 8 native 启动器 | `hinit` 为 ELF：加锁（`/sdcard/.hlock`、`/data/local/tmp/.hlock`）→ 写 pid（`/data/local/tmp/.handjoy/hpid`）→ 杀旧进程（读 `/proc/<pid>/status` 匹配 `.handjoy.touchr`/`.handjoy.touchn`）→ `execv /system/bin/app_process`（`CLASSPATH=/data/local/tmp/.handjoy/touchservice.jar`、`ANDROID_DATA=/data/local/tmp/.handjoy`、类 `com.handjoy.touchserver.TouchServer`）→ 起 `hserver` → `am broadcast -a com.handjoy.action.HINIT_STATUS` | `hinit` 字符串（`/system/bin/app_process`、`com.handjoy.touchserver.TouchServer`、`CLASSPATH=/data/local/tmp/.handjoy/touchservice.jar`、`ANDROID_DATA=/data/local/tmp/.handjoy`、`hpid`、`/proc/%s/status`、`am start -n %s/com.handjoy.gamehouse.GameHouseBegin --ei source 10`、`com.handjoy.action.HINIT_STATUS`） |
| 9 备用手工脚本 | `startservice`：`export CLASSPATH=/data/local/tmp/.handjoy/touchservice.jar; export ANDROID_DATA=/data/local/tmp/.handjoy; trap "" HUP; exec app_process /data/local/tmp/.handjoy com.handjoy.touchserver.TouchServer 0 > /dev/null 2>&1 &` | `re\apk\assets\support\startservice:1-4` |
| 10 服务端监听 | `new QuickServer("com.handjoy.touchserver.TouchCommandHandler", 7890)` → `ServerSocket(7890, backlog=2, 0.0.0.0)` | `touchserver\TouchServer.java:55`、`QuickServer.java:355-373` |

> `ANDROID_DATA=/data/local/tmp/.handjoy` 的作用是让 `app_process` 把 dalvik-cache 写到可写目录（脚本同时 `mkdir …/dalvik-cache`、`chmod 777`）——shell 身份不能写 `/data/dalvik-cache`。
> 第 8 步的 `am start … GameHouseBegin`：本 APK 的 Manifest 中**不存在** `GameHouseBegin`（已全量检索 `re\apk\AndroidManifest.xml`），该组件应属「引擎/容器包」（`zs.u` 中的 `com.handjoy.xiaoy` / `com.handjoy.goplay` 等）；具体落到哪个包 **未确认**。

### 1.5 模式 C：容器（GoPlay / VirtualApp）启动序列

| 步骤 | 内容 | 证据 |
|---|---|---|
| 1 安装/启动游戏 | `VirtualCore.get().installPackageSync(...)`；`ParamsFileBean` 写入 game 数据 | `re\jadx\sources\z1\act.java:114-128` |
| 2 起本地服务 | `startService(new Intent(ctx, TouchService.class))`，`putExtra("params", json)`、`putExtra("com.handjoy.goplay.gamePkgName", pkg)`；随后 `bindService(…, IGlobalMouse)` | `act.java:168-181` |
| 3 选注入器 | `TouchService.onCreate` 里 `if (helper.h.a().b() instanceof act) { this.o = new aiv(); this.o.c(); }` | `re\jadx\sources\com\handjoy\utman\touchservice\service\TouchService.java:78-87` |
| 4 换通道 | 容器侧回调 `registerInputEventCallback(IInputEventCallback)` → `this.o.a(new ahr(cb))`：把默认「TCP 客户端」替换成「Binder 客户端」 | `TouchService.java:204-213`、`ahr.java:9-24` |
| 5 事件下行 | `aiv` → `aif.a(String)` → `aik`(PacketData) → `aig`(MotionBuilder) → `ain`(ReflectInputManager) 注入；同时构造 `MotionEvent` 走 Binder | `aif.java:39-46`、`aig.java:10-15`、`ain.java:30-43` |
| 6 进程内落地 | 游戏进程内插件 `IInputEventCallback.Stub.inputMotionEvent(MotionEvent)` → `ayf.sMerger.mergeHjEvent(...)` → 反射 `ViewRootImpl.enqueueInputEvent(event, null, 0, true)` | `re\jadx\sources\com\handjoy\utman\gameplugin\MotionEventController$1.java:19-42`、`gameplugin\a.java:14,30-36`、`z1\ayf.java:8-11` |
| 7 进程名 | 引擎进程名由资源 `engine_process_name` 指定；`hinit` 用 `com.handjoy.xiaoy` 作为伪装名 | `re\apk\AndroidManifest.xml`、`hinit` 字符串 |

> 该模式**不需要任何特权权限**（Manifest 中确实**没有**申请 `android.permission.INJECT_EVENTS`，已全量检索 `uses-permission` 行），是唯一「纯应用层可复刻」的注入通道。

### 1.6 模式 D：USB（设备侧）

`acu extends acv`，只改 `c()==3`；`UtmanStrategy` 的写入路径是把 `ParamsBean` 包成 `abw` 交给 `abt`（设备写入器），最终由手柄固件按 BLE 协议（见 `docs\01-ble-protocol.md`）上报按键——**App 不产生触摸事件**。

证据：`re\jadx\sources\z1\acu.java:9-22`、`z1\acv.java:220-239,276-283`、`helper\h.java:84-86`。

---

## 2. 通信协议

### 2.1 传输与端点细节（7890）

| 项 | 值 | 证据 |
|---|---|---|
| 传输 | TCP/IP，本机回环 | `aiw.java:95`（`InetSocketAddress(InetAddress.getLocalHost(), 7890)`） |
| 端口 | **7890**（硬编码在客户端；服务端取 `Constants.PORT_TOUCH_SERVICE_DATA=7890`，也可被 `/sdcard/handjoy/etc/touch.props` 的 `touch.service.data.port` 覆盖） | `aiw.java:95`、`Constants.java:47,41`、`acz.java:35-41`、`Utils.java:173-179` |
| 连接超时 | 客户端 `connect(addr, timeout)`，调用点传 5000ms | `aiw.java:92-102`、`aiv.java:121` |
| 字符集 | 客户端 `ascii`（`j="ascii"` → `getBytes(f())` / `InputStreamReader(…, f())`）；新服务端 `ascii`；旧服务端 `UTF-8`（`Constants.CHARSET_UTF8`）。载荷纯 ASCII，三者互通 | `aiw.java:27,43-45,137`、`BasicClientHandler.java:242`、`touch\TouchServer.java:80-81` |
| 行结束 | 客户端写 `\r\n`；两侧都用 `readLine()`（兼容 `\n`、`\r\n`） | `aiw.java:17,140-144`、`BasicClientHandler.java:256`、`touch/TouchServer.java:83` |
| 服务端并发 | `ServerSocket(port, backlog=2, 0.0.0.0)`；每个连接一个 `ClientHandler` 线程 | `QuickServer.java:367`、`BasicClientHandler.java:139-150` |
| 服务端读超时 | `socket.setSoTimeout(60000)`（60s 无数据 → 抛 `SocketTimeoutException` → 断连） | `QuickServer.java:56,171`、`BasicClientHandler.java:284-289` |

### 2.2 连接建立、心跳、断开

| 阶段 | 客户端行为 | 服务端行为 | 证据 |
|---|---|---|---|
| 连接 | `aiv` 循环里 `if (!connected && connect(5000)) keepAlive()` | `accept()` 后建 `BufferedReader`/`Writer` | `aiv.java:120-129`、`touch/TouchServer.java:72-81` |
| 握手 | 发 `KeepAlive?` → `readLine()` → `"new"`? 置位 new 标记；`"0"` → 日志「请使用新版后台服务」 | 新版回 `new`；旧版回服务端状态串（`type + "\n"`，脚本传 0 → `0\n`） | `aiw.java:112-120`、`TouchCommandHandler.java:47-49`、`touch/TouchServer.java:37-41,94-97` |
| 保活（客户端） | 每 ≥2s 做一次 `sendUrgentData(255)`（TCP URG 探活）；≥15s 无发送则补一次 `KeepAlive?` | — | `aiw.java:55-57,63-90,108-110` |
| 保活（服务端） | — | 定时器 5s 一次；`mConnected && now-mKeepAlive > 10000` → 主动 `close()` | `touch/TouchServer.java:43-59` |
| 探活（启动前） | `"Running?\n"` → 读一行整数状态；连接失败返回 -1 | 旧版回状态并**关闭连接**；新版无该 case → 落 `default` 回显命令名 | `acz.java:57-186`、`touch/TouchServer.java:99-103`、`TouchCommandHandler.java:37-39` |
| 优雅关闭 | — | `quit` → 回 `Bye ;-)` 并关连接；`shutdown?` → 先 quit 再 `stopServer()` | `TouchCommandHandler.java:51-62` |
| 异常断开 | 发送失败/连接关闭 → `TouchImitator` 捕获后重置状态并重连 | `readLine()==null` → 退出内层循环，`accept` 下一连接 | `aiv.java:102-118`、`touch/TouchServer.java:82-128` |

### 2.3 帧结构

**外层**（一行）：

```
<前缀>|<命令> <子命令> <arg1> <arg2> … <argN>\r\n
   │      │
   │      └── 服务端 PacketData：先按 "|" 切，取 [1]；再按 " " 切
   └───────── 客户端固定发 "0"（服务端完全忽略，仅作占位/序号位）
```

解析（服务端两套实现完全一致）：

| 步骤 | 新版（touchservice.jar） | 旧版（htouch.jar） |
|---|---|---|
| 切 `\|` | `PacketData.parser`：`newData = strData.split("\\|"); if (newData.length>1) strData = newData[1];` | `TouchServer.timestamp()`：`String[] e = mEvent.split("\\|"); mEvent = e[1];` |
| 切空格 | `rawElements = strData.split(Constants.SPACE)`（`SPACE=" "`） | `String[] events = mEvent.split(Constants.SPACE)` |
| 取命令 | `command = rawElements[0].toLowerCase()`，`subCommand = rawElements[1].toLowerCase()` | `events[0]=="sendevent"`、`events[1]=="touch"/"key"` |
| 证据 | `PacketData.java:41-54` | `touch/TouchServer.java:274-280,115-116` |

> 客户端把整串交给 `aiw.a(String)`，该方法拼 `"0|sendevent " + str`（`aiw.java:130-132`），所以完整帧的第一段恒为 `0|sendevent`。

**内层字段（`sendevent touch`）** —— 空格分隔的 token 数组（**不是**字节偏移，而是 token 下标）：

| token 下标 | 名称 | 类型 | 含义 | 证据 |
|---|---|---|---|---|
| 0 | `command` | string | 固定 `sendevent` | `PacketData.java:47-53` |
| 1 | `subCommand` | string | `touch` / `key` / `exit` | `TouchCommandHandler.java:64-76` |
| 2 | `action` | int | `0=DOWN, 1=UP, 2=MOVE` | `MotionBuilder.java:49`、`aix.java:5-8` |
| 3 | `pointerCount` | int | 本帧携带的触点个数 | `MotionBuilder.java:14` |
| 4 | `pointerId` | int | 「本帧动作作用于哪个触点」 | `MotionBuilder.java:50` |
| 5+3i | `id_i` | int | 第 i 个触点的 pointerId | `MotionBuilder.java:25` |
| 6+3i | `x_i` | int | 第 i 个触点绝对像素 x | `MotionBuilder.java:34` |
| 7+3i | `y_i` | int | 第 i 个触点绝对像素 y | `MotionBuilder.java:35` |

打包（客户端）与解包（服务端）成对关系：

| 方向 | 函数 | 关键代码 | 证据 |
|---|---|---|---|
| 打包-1 触点列表 | `aiv.h()` | `for slot in 0..31: if (g[slot]!=null) sb.append(g[slot].g())`，`g()` 返回 `"id x y"`，槽间用空格 | `aiv.java:174-188`、`ais.java:77-79` |
| 打包-2 帧体 | `aiv.d(ais)` | `"touch " + <动作枚举 aix>.value + " " + j()（活跃触点数） + " " + ais.c()（主 pointerId） + " " + h()（触点串）` | `aiv.java:228-230` |
| 打包-3 加前缀 | `aiw.a(String)` | `b("0|sendevent " + str)` | `aiw.java:130-132` |
| 打包-4 落线 | `aiw.b(String)` | `bytes → BufferedOutputStream.write` + `write("\r\n")` + `flush()` | `aiw.java:134-148` |
| 解包-1 读行 | `BasicClientHandler.processRead` | `bufferedReader.readLine()` | `BasicClientHandler.java:252-269` |
| 解包-2 分发 | `TouchCommandHandler.handleCommand` | `switch (packetData.getCommand())` | `TouchCommandHandler.java:21-41` |
| 解包-3 切分 | `PacketData.parser` | 见上表 | `PacketData.java:41-54` |
| 解包-4 取整 | `getIntElement(i)` | `Integer.parseInt(getElement(i))` | `PacketData.java:33-39` |
| 解包-5 建事件 | `MotionBuilder.build` | `MotionEvent.obtain(now, now, action, count, props, coords, 0,0,0f,0f,65535,0,4098,0)` | `MotionBuilder.java:13-18` |
| 注入 | `ReflectInputManager.injectInputEvent` | `mInjectInputEvent.invoke(mInputManager, event, 0)` | `ReflectInputManager.java:32-45` |

### 2.4 消息类型枚举

| 命令（规范化后） | 线上原文示例 | 方向 | 新版服务端实现 | 旧版服务端实现 | 回复 |
|---|---|---|---|---|---|
| `running?` | `Running?\n` | C→S | 无 case → 落 `default`，回显命令名 | 回 `<type>\n` 后**关闭连接** | 见左 |
| `keepalive?` | `KeepAlive?\r\n` | C→S | 回 `new` | 回 `<type>\n` | 见左 |
| `shutdown?` | `ShutDown?\r\n` | C→S | 先 quit 再停服 | 广播 UDP `2`，退出循环 | `Bye ;-)` / 无 |
| `quit` | `quit\r\n` | C→S | 回 `Bye ;-)` 并断开 | 无 | `Bye ;-)` |
| `sendevent touch …` | `0\|sendevent touch 0 2 6 5 540 1200 6 900 1500\r\n` | C→S | **注入**（`onEventTouch`） | **注入**（`TouchInput.handleEvent`） | 无 |
| `sendevent key …` | `0\|sendevent key 1 4 0 4\r\n` | C→S | 仅回 `EventKey`（**不注入**） | **真注入**（`handleKeyEvent`→`KeyEvent`） | `EventKey` |
| `sendevent exit` | `0\|sendevent exit\r\n` | C→S | 仅回 `EventExit` | 无（`exit` 只用于 `main` 的 stdin 循环） | `EventExit` |
| `0\|sendevent reset` | — | S→A（7891） | — | — | 释放全部真实触点（App 侧 `aje.a()` 生成 UP） |
| `3<pkg>` / `1<pkg>` / `0<pkg>` / `2` | `3com.tencent.tmgp.pubgm\n` | A→S（7891） | — | — | hjserver 侧 loadGame / 使能 / reset |

证据：`TouchCommandHandler.java:10-17,21-89`、`touch/TouchServer.java:17-20,94-113`、`TouchInput.java:60-80,171-188`、`aje.java:23-44`、`ajc.java:32-69`、`ajd.java:142-158`。

> 注意：**客户端从不发 `key`**。`aiv.d()` 恒定构造 `touch` 帧（`aiv.java:228-230`），`aiw.a(String)` 的唯一调用方是 `aiv.k()/aiv.h()`；`aif.a(String)` 同理。也就是说「键盘映射」最终一律折算成**触摸点按压**，`sendevent key` 分支在客户端是死代码。

**协议里没有的两类消息**（任务清单中出现，但确认不存在于本通道）：

| 期望的消息类型 | 实际情况 | 证据 |
|---|---|---|
| **截图** | 本通道**无**截图/图像命令。`sendevent` 子命令全量枚举为 `touch` / `key` / `exit`（7890）与 `touch` / `key` / `reset`（7891），无图像类。App 的截屏能力是本地 `MediaProjection`（把一帧存到 `cache/background.png`），不经过任何 socket | `TouchCommandHandler.java:64-76`、`aje.java:29-40`、`re\jadx\sources\com\handjoy\utman\drag\service\CaptureService.java:8-11,36,79-80` |
| **参数下发**（键位表/灵敏度） | 走**进程内 Intent**：`intent.putExtra("params", json)` + `putExtra("globalSetting", json)`；跨设备下发走 BLE（`abw`→`abt`，见 `docs\01-ble-protocol.md`）。7890 上没有配置类消息 | `act.java:168-181`、`acw.java:192-202`、`TouchService.java:291-308`、`acv.java:276-283` |

> 另外 `IGlobalMouse.setScreenParam(int,int)` 是 AIDL 调用（容器/悬浮窗侧告知触摸服务当前屏幕尺寸），同样不经 7890：`TouchService.java:199-202`、`service\h.java:196-206`。

### 2.5 动作值映射（线上 int → Android MotionEvent.action）

| 线上 `action` | 语义 | 单点（count≤1） | 多点（count>1） | 证据 |
|---|---|---|---|---|
| 0 | DOWN | `ACTION_DOWN(0)` | `(index<<8) \| 5` = `ACTION_POINTER_DOWN` | `MotionBuilder.java:51-71`、`TouchInput.java:136-142` |
| 1 | UP | `ACTION_UP(1)` | `(index<<8) \| 6` = `ACTION_POINTER_UP` | 同上 |
| 2 | MOVE | `ACTION_MOVE(2)` | 原样 `2` | 同上 |

`index` = 在 `id_0..id_{n-1}` 中第一个等于 token[4] 的槽位（`MotionBuilder.java:54-66`）。即**多点的 down/up 语义完全由服务端重建**，客户端只给「简单三态 + 主 pointerId」。

其余 MotionEvent 参数固化：

| 字段 | 值 | 含义 | 证据 |
|---|---|---|---|
| downTime / eventTime | `SystemClock.uptimeMillis()`（两者相同） | 服务端收到即注入，不做时间戳透传 | `MotionBuilder.java:15-17`、`TouchInput.java:114` |
| `toolType` | `1` | `TOOL_TYPE_FINGER` | `MotionBuilder.java:26` |
| `pressure` / `size` | `0.68f` / `0.6f` | 固定 | `MotionBuilder.java:40-41` |
| `setAxisValue(0/1)` | x / y | 冗余写入原始轴 | `MotionBuilder.java:42-43` |
| `metaState` / `buttonState` | 0 / 0 | — | `MotionBuilder.java:17` |
| `xPrecision` / `yPrecision` | 0f / 0f | — | 同上 |
| `deviceId` | `65535`（0xFFFF） | 无对应输入设备 | 同上 |
| `edgeFlags` | 0 | — | 同上 |
| `source` | `4098` = `0x1002` | `InputDevice.SOURCE_TOUCHSCREEN` | 同上 |
| `flags` | 0 | — | 同上 |

### 2.6 可复现的十六进制示例

全部为 ASCII，**大端无关**（纯文本）。`\r\n = 0D 0A`。

**示例 1：单指按下，pointerId=5，坐标 (540,1200)**
帧：`0|sendevent touch 0 1 5 5 540 1200\r\n`（36 字节）

| 偏移 | 字节(hex) | ASCII | 说明 |
|---|---|---|---|
| 0x00 | `30` | `0` | 前缀（被丢弃） |
| 0x01 | `7C` | `\|` | 前缀/命令分隔符 |
| 0x02–0x0A | `73 65 6E 64 65 76 65 6E 74` | `sendevent` | 命令 |
| 0x0B | `20` | ` ` | |
| 0x0C–0x10 | `74 6F 75 63 68` | `touch` | 子命令 |
| 0x11 | `20` | ` ` | |
| 0x12 | `30` | `0` | action=DOWN |
| 0x13 | `20` | ` ` | |
| 0x14 | `31` | `1` | pointerCount=1 |
| 0x15 | `20` | ` ` | |
| 0x16 | `35` | `5` | pointerId=5 |
| 0x17 | `20` | ` ` | |
| 0x18 | `35` | `5` | id0=5 |
| 0x19 | `20` | ` ` | |
| 0x1A–0x1C | `35 34 30` | `540` | x0 |
| 0x1D | `20` | ` ` | |
| 0x1E–0x21 | `31 32 30 30` | `1200` | y0 |
| 0x22–0x23 | `0D 0A` | CRLF | 行结束 |

整行 hex：
```
30 7C 73 65 6E 64 65 76 65 6E 74 20 74 6F 75 63 68 20 30 20 31 20 35 20 35 20
35 34 30 20 31 32 30 30 0D 0A
```

**示例 2：第二指按下（双指），id5=(540,1200)，id6=(900,1500)**
帧：`0|sendevent touch 0 2 6 5 540 1200 6 900 1500\r\n`（47 字节）

| token | 值 | 说明 |
|---|---|---|
| 2 | `0` | DOWN |
| 3 | `2` | pointerCount=2 |
| 4 | `6` | 主 pointerId=6（服务端据此算 index=1 → `ACTION_POINTER_DOWN(6) = (1<<8)\|5 = 0x105 = 261`） |
| 5,6,7 | `5 540 1200` | 触点 0 |
| 8,9,10 | `6 900 1500` | 触点 1 |

整行 hex：
```
30 7C 73 65 6E 64 65 76 65 6E 74 20 74 6F 75 63 68 20 30 20 32 20 36 20 35 20
35 34 30 20 31 32 30 30 20 36 20 39 30 30 20 31 35 30 30 0D 0A
```

**示例 3：心跳 / 服务端应答**
| 帧 | hex | 说明 |
|---|---|---|
| `KeepAlive?\r\n` | `4B 65 65 70 41 6C 69 76 65 3F 0D 0A` | 客户端心跳 |
| `new\r\n` | `6E 65 77 0D 0A` | 新版服务端应答 |
| `0\n` | `30 0A` | 旧版服务端应答（`type=0` 的 `mState`） |
| `Bye ;-)\r\n` | `42 79 65 20 3B 2D 29 0D 0A` | `quit` 应答 |

**示例 4：7891 通道（真实触摸回传）**
`0|sendevent touch 0 1 0 0 540 1200`（hjserver 用 `0|sendevent touch %d %d %d` 拼出，随后每多一个触点追加 ` %d %d %d`）。

复现脚本（仅用于分析环境，需先让服务端在跑）：

```powershell
$c = New-Object System.Net.Sockets.TcpClient('127.0.0.1', 7890)
$s = $c.GetStream()
$payload = [Text.Encoding]::ASCII.GetBytes("0|sendevent touch 0 1 5 5 540 1200`r`n")
$s.Write($payload, 0, $payload.Length); $s.Flush()
# 抬起
$payload = [Text.Encoding]::ASCII.GetBytes("0|sendevent touch 1 1 5 5 540 1200`r`n")
$s.Write($payload, 0, $payload.Length); $s.Flush()
```

### 2.7 7891 通道（反方向：真实触摸 / 屏幕档）

| 项 | 内容 | 证据 |
|---|---|---|
| 端点 | `127.0.0.1:7891`（客户端 `ajc` 继承 `Socket` 并在 `a()` 里 connect） | `ajc.java:11-30` |
| 服务端 | `hjserver`（native ELF，`assets/support/hjserver`）：扫 `/dev/input/*`（内嵌 libevdev）、按 `ABS_MT_*` 解析真手指，向 socket 推 `0|sendevent touch …` / `0|sendevent reset` | `hjserver` 字符串：`/dev/input`、`capacitivetouchscreen`、`ABS_MT_TRACKING_ID`、`0|sendevent touch %d %d %d`、`0|sendevent reset`、`accept(%d) ok!`、`session(%d) start` |
| App 侧读 | `ScreenEventReader.run()`：`readLine()` → `split(" ")` → `aje.a(String[])` | `ajd.java:66-99` |
| App 侧解析 | `strArr[0]=="0\|sendevent"`；`strArr[1]=="touch"` 走字段解析；`"reset"` 释放全部触点；`"key"` 忽略 | `aje.java:23-44` |
| 字段 | 与 7890 完全同构：`action=2`,`count=3`,`pointerId=4`,`id/x/y` 从 5 起三连 | `aje.java:59-91` |
| App 侧写 | `"0"+str` / `"1"+str`（使能开关，str 为包名）、`"2"`（reset）、`"3"+str`（loadGame） | `ajc.java:32-69`、`ajd.java:142-158` |
| 语义用途 | ①「压枪」：以真实手指位置为锚点持续 MOVE（`ScreenYaqiangHandler`）；② 真实手指出图时把屏幕坐标折算到映射点 | `ajg.java:21-38,41-83,104-130` |
| 状态联动 | 读线程连上后 `ajh.a().a(2)`；`ajh` 同时监听 UDP 16730 收 `TOUCHSERVER_CONNECTED`/`SYN_DROPPED`/`BAD_COORD`/`COULD_NOT_GET_EVENT` | `ajd.java:74-78`、`ajh.java:28-107` |

> 7891 的**写命令**（`0/1/2/3` 前缀）只有 App 侧证据；服务端解析逻辑在 native `hjserver` 内，仅能由字符串 `FDG_loadGame(%s)`、`buff: %s` 侧证，**具体分支未确认**。

### 2.8 「无魔数 / 无校验」的证明

| 声明 | 反证检索结果 | 结论 |
|---|---|---|
| 无魔数 | 帧首字节即 ASCII `0`(`0x30`)，随内容变化；解析用 `readLine()`+`split`，无二进制头 | 无魔数 |
| 无长度域 | 帧长由行结束符界定；`MotionBuilder`/`TouchInput` 按 token 数解析 | 无长度域 |
| 无序号 | 首段固定 `0`，服务端 `split("\\|")[1]` 直接丢弃 | 无语义序号 |
| 无 CRC / HMAC | `com.handjoy.util.CRC16`、`HMACMD5`、`NumberBytes` 存在于 `htouch.dex`，但**全仓库无调用方**（仅自身声明） | 与本通道无关 |
| 无加密 | 明文 ASCII，`utf-8`/`ascii` | 无 |
| 无鉴权 | 服务端只校验命令字面量；任何本机进程连上 7890 都能注入 | 无 |

证据：`PacketData.java:41-54`、`TouchInput.java:60-109`、`re\jadx_extra\sources\com\handjoy\util\CRC16.java:6`、`HMACMD5.java:7`、`NumberBytes.java:4-5`（三者均无外部引用，已全目录检索）。

---

## 3. 触摸事件的数据模型

### 3.1 坐标表示：绝对像素（配置层归一化 5760×3240）

| 层 | 表示 | 换算 | 证据 |
|---|---|---|---|
| 配置文件（JSON） | 归一化画布 **5760×3240**（`WIDTH_PRECISION`/`HEIGHT_PRECISION`） | 保存/读取时双向换算 | `BaseBean.java:6,52-57` |
| 运行时（`KeyBean.getX/getY`） | `x = cfgX/5760*screenWidth`，`y = cfgY/3240*screenHeight` | 依赖 `BaseBean.screenWidth/Height` | `KeyBean.java:465-479`（同理 490-510 起终点） |
| 摇杆中心 | `MotionBean.getCenterX/getCenterY` 同规则 | `MotionBean.java:157-167` |
| 屏幕尺寸来源 | `aai.d(ctx,true)` / `aai.c(ctx,true)`：`Display.getRealSize()`（含导航栏，横屏交换） | 写入 `BaseBean.setScreenSize(w,h)`，内部强制 `screenWidth=max, screenHeight=min` | `aai.java:34-62`、`BaseBean.java:12-18`、`mvp\presenter\c.java:114` |
| 线上 | **绝对像素 int**，不归一化、不缩放 | 直接落 `PointerCoords.x/y` | `MotionBuilder.java:34-43`、`TouchInput.java:126-131` |
| 越界判定 | 用 `screenWidth/screenHeight` 判 `x<=0 || x>=w || y<=0 || y>=h` | 出界则提前抬指 | `air.java:16-17,80-89` |

> `BaseBean.devicePointTransform`（`(x,y) → (3240-y, x)`，即 90° 旋转）只被 **宏下发到设备** 的代码使用（`z1\aby/aca/acd/ace/acf`，走 `aej` 二进制打包），注入链路未调用 → 屏幕旋转下的坐标交换在注入链路**未见显式处理**（若游戏竖屏，需依赖拖拽层保存的坐标即为竖屏系，属**未确认**）。

### 3.2 时间戳

| 环节 | 行为 | 证据 |
|---|---|---|
| 客户端生成 | `ais` 构造时打时间戳 `ahs.a().b()`（= `System.currentTimeMillis()`） | `ais.java:45-59`、`ahs.java:15-17` |
| 客户端限速 | 同一动作两帧最小间隔 **30ms**（`x()`：`now - last < 30 → last+30`） | `air.java:139-143`、`Constants.java:15`（`DELAY_WRITE_LE=30`） |
| 惯性类动作 | 距上一帧 <2ms 直接跳过 | `aib.java:65-68` |
| 调度节拍 | `DeviceAdapter` 16ms tick；`TouchImitator` 1ms tick | `service\e.java:130-143`、`aiv.java:102-118` |
| 线上 | **不传递时间戳**（帧内无时间字段） | §2.3 字段表全字段枚举 |
| 服务端 | 收到即用 `SystemClock.uptimeMillis()` 作为 downTime/eventTime | `MotionBuilder.java:15-17`、`TouchInput.java:114` |
| 旧版残留 | `TouchServer.timestamp()` 计算帧间隔并赋 `mTimestamp`，但 `handleEvent(events, mTimestamp)` 的 `timestamp` 参数在 `TouchInput` 中**未被使用** | `touch/TouchServer.java:274-280`、`TouchInput.java:60-109` |

### 3.3 pointerId 分配

| 项 | 值 | 证据 |
|---|---|---|
| 槽位数 | 32（`ais.a = 32`） | `ais.java:12-13` |
| 起始位 | `ais.b`：默认 **5**；`GoPlay` 策略完成后显式置 5；`XiaoY` 策略显式置 **0** | `ais.java:6`、`act.java:109`、`acw.java:129` |
| 分配 | `ais.a()` 从 `b` 扫到 31，取第一个未占用槽，置占用并返回；满则返回 0 | `ais.java:15-25` |
| 释放 | `ais.a(id)` 置空闲；`ais.b()` 全清 | `ais.java:27-39` |
| 非法判定 | `id > 32 或 id < b` 视为非法 | `ais.java:41-43` |
| 绑定到动作 | `air.q()` 在按下时分配，`air.i()` 释放（-1 = 空闲） | `air.java:72-86,134-137` |
| 复用检查 | `q()` 前若已占用则先发 UP 释放（`ahp.c()` 优先级仲裁通过时） | `air.java:65-70` |

> 结论：pointerId **不是** Android 的 `pointerId` 语义（0/1 顺序编号），而是「逻辑手指池」；服务端把它直接塞进 `PointerProperties.id`，因此**只要客户端自洽**即可，取值范围落在 0..31 时对输入系统最安全。容器模式从 5 起，是为了避开真实手指可能占用的 0..4（**动机推断，未在代码中标注**）。

### 3.4 手势并发与仲裁

| 机制 | 说明 | 证据 |
|---|---|---|
| 优先级表 | `ahp`：静态 `int[10]` 计数 + `HashMap<ahp,Boolean>`，同一优先级只允许一个动作占用；`b()` 取当前最高占用级 | `ahp.java:7-56` |
| 抢占 | 按下时若同 id 已被占用且 `ahp.c()` 返回 true（本级可进）→ 先 `q()`（重新分配 id） | `air.java:65-70` |
| 全局互斥 | `air.B()` 返回当前最高优先级（用于调试/判断） | `air.java:188-190` |
| 归一化重置 | `DeviceAdapter.c()` 重置全部动作与优先级表 | `service\e.java:77-91`、`ahp.java:12-17` |
| 帧级并发 | 一帧可携带最多 32 个触点；服务端按 `index` 合成 `ACTION_POINTER_DOWN/UP` | `aiv.java:174-188`、`MotionBuilder.java:48-73` |
| 特殊动作 | 摇杆/鼠标类动作不新增触点，而是复用同一个 pointerId 持续 MOVE（详见 §3.5） | `aij.java:53-96`、`aib.java:56-105` |

### 3.5 点击 / 滑动 / 长按 / 双击 / 摇杆如何实现

| 手势 | 实现类 | 机制 | 证据 |
|---|---|---|---|
| 点击 | `air.a(aiu)` → `a(aiu, x())`：`ais(id, DOWN)` 然后队列里 `UP` | DOWN/UP 两帧，间隔由队列次序保证 | `air.java:88-113`、`ahx.java:38-59` |
| 长按 | `aib`（惯性/按住）：DOWN 后持续 MOVE，超过 `l`(默认 200ms) 才抬；`aij` 在无位移 100ms 后置 `h=true` 允许结束 | 时间判定 | `aib.java:17-30,65-78`、`aij.java:64-96` |
| 滑动 | `ahx`（DownUpTouchAction）：起点 `e` + 终点 `a` 两个子动作，按 `downupDelay` 顺序下发 | 两个 `aib` 串联 | `ahx.java:14-25,38-59` |
| 拖动/甩枪 | `aib.c(j)` → `aii` 生成惯性位移（`aip` 速度策略，`d/200ms`→`d/1000ms`） | 每 tick 计算增量 | `aib.java:95-121`、`aip.java:9-42` |
| 双击 | 无独立类：由「两次点击」+ `downupDelay`/`freq` 组合而成（**推断**，未见专用 double-click 动作类；UI 层有 `DragViewConfigKeyDoubleClick`） | — | `re\jadx\sources\com\handjoy\utman\drag\views\config\DragViewConfigKeyDoubleClick.java`（配置项）、`a.java:388-394`（`freq`） |
| 连点 | `freq` → 定时重复 DOWN/UP；`freq==10` 特殊映射为 40 | 参数化 | `a.java:388-394` |
| 摇杆持续按压 | `aij`（MoveTouchAction）：按下后**保持 DOWN**，每 tick 用 `aii` 把偏移量算成目标点并 MOVE，回到中心/超时/`lock_run` 才 UP | 单 id 持续 MOVE | `aij.java:53-96`、`aib.java:56-78`、`a.java:103-153` |
| 右键/滚轮 | 复用动作队列（`onMousez` 造 `aiu` 进 `air.x` 队列） | — | `DeviceListener.java:184-191`、`air.java:40-57` |
| 宏 | `aht`/`aio` 播放录制的动作序列（离线配置 `macro_touch.d`） | — | `a.java:482-503`、`acv.java:241-273` |

---

## 4. 服务端能力（touchservice.jar / htouch.jar）

### 4.1 用到的隐藏 API

| API | 用法 | 说明 | 证据 |
|---|---|---|---|
| `InputManager.getInstance()` | `InputManager.class.getMethod("getInstance")` 反射调用（`@hide` static） | 拿单例 | `ReflectInputManager.java:50-51`、`TouchInput.java:234-236`、`ain.java:48` |
| `InputManager.injectInputEvent(InputEvent, int)` | 反射调用，第二参传 `0` | **核心注入点**，`@hide`；`mode=0` 是 AOSP 的 `INJECT_INPUT_EVENT_MODE_ASYNC`（异步派发、不等结果） | `ReflectInputManager.java:52`、`TouchInput.java:237`、`TouchInput.java:202` |
| `Process.setArgV0(String)` | 反射改进程名（伪装 `com.handjoy.touchr/n`） | `@hide` | `EchoServer.java:315`、`touchserver\TouchServer.java:67-74`、`Utils.java:321-329` |
| `MotionEvent.obtain(14 参重载)` | API16+ 多点构造 | 见 §2.5 | `MotionBuilder.java:17`、`TouchInput.java:143` |
| `new KeyEvent(9 参)` | 按键事件 | 仅 htouch 路径 | `TouchInput.java:190-193` |
| `Build.VERSION.SDK_INT` 门限 | `>15` 才注入（API16+） | 旧机直接打印 "NOT SUPPORT" | `ReflectInputManager.java:33-45`、`TouchInput.java:196-216` |
| `LocalServerSocket` | **死分支** | 条件 `SDK_INT < Integer.MIN_VALUE` 恒假，恒走 TCP | `TouchServerSocket.java:13-19`、`Constants.java:8` |

### 4.2 权限 / 环境要求

| 路数 | 所需身份 | 原因 | 证据 |
|---|---|---|---|
| A root | `uid 0` | `injectInputEvent` 需 `android.permission.INJECT_EVENTS`（signature 级，普通 App 拿不到；AOSP 权限模型中 uid 0 直接绕过权限检查） | `htouch:4`（`app_process` 由 su 拉起）、`acz.java:43-47` |
| B ADB | `uid 2000 (shell)` | AOSP 权限模型中 `shell` uid 已被授予 `INJECT_EVENTS`，故由 adbd 的 shell 拉起 `app_process` 即可注入（本会话未逐机型核对 ROM 改动） | `startservice:1-4`、`adb\a.java:82-87`、`hinit` 字符串 |
| C 容器 | 普通 App uid 即可 | 不用 `InputManager`，改走 `ViewRootImpl.enqueueInputEvent`（进程内） | `ayf.java:8-11`、`MotionEventController$1.java:38-42` |
| D USB | — | 不注入 | `acu.java` |
| 环境补丁 | `ANDROID_DATA=/data/local/tmp/.handjoy` + 自建 `dalvik-cache`（777） | shell 无 `/data/dalvik-cache` 写权限 | `startservice:2`、`hinit.sh:2` |
| 端口属性 | `setprop service.adb.tcp.port 7888` | 让普通 App 能连本机 adbd | `hinit.sh:2`、`adb\a.java:61,75` |
| 进程互斥 | `/sdcard/.hlock`、`/data/local/tmp/.hlock`、`/data/local/tmp/.handjoy/{hpid,pid}` | 防多实例、旧进程清理 | `hinit.sh:2`、`hinit` 字符串、`hjserver` 字符串 |
| 开机自启 | 无；每次由 App 拉起 | — | `acz.java:17-47` |

### 4.3 失败时的表现（**均为静默失败**）

| 失败点 | 表现 | 证据 |
|---|---|---|
| 反射取不到 `injectInputEvent` | `printStackTrace` + `Logger.e`，`mInjectInputEvent` 保持 null | `ReflectInputManager.java:48-58`、`TouchInput.java:231-243` |
| 注入时抛异常（无权限/`SecurityException`） | catch 后仅打印，**不回应客户端**；客户端认为已成功 | `ReflectInputManager.java:32-45`、`TouchInput.java:195-216` |
| `SDK_INT < 16` | 打印 `NOT SUPPORT Build.VERSION.SDK_INT(...) < 4.1.2(16).` | `ReflectInputManager.java:44` |
| 端口占用/绑定失败 | `BindException` → `Utils.notifyErrors` → `am broadcast -a com.handjoy.action.TOUCH_NOTIFACATION --es com.handjoy.extra.MESSAGE <msg>` + 写 `/sdcard/handjoy/handjoy.log` | `QuickServer.java:106-120`、`Utils.java:138-149`、`Constants.java:11` |
| 服务端异常退出 | 广播 UDP `-1`/`-2`/`2`（旧版）→ App 侧 `ajh` 收状态串提示「BAD_COORD/SYN_DROPPED」 | `touch/TouchServer.java:120-124,228-249`、`ajh.java:84-102` |
| 客户端连不上 | `TouchImitator` 每轮重试 connect(5000)，无提示 | `aiv.java:120-129` |
| 心跳超时 | 服务端 10s 无心跳主动断开；客户端继续重连 | `touch/TouchServer.java:43-59` |
| 坐标越界 | 客户端提前抬指（不发送越界点） | `air.java:80-89` |

---

## 5. 移植到鸿蒙：可替代点

### 5.1 纯协议层（**100% 可复用**，与平台无关）

| 可复用项 | 说明 |
|---|---|
| 行协议语法 | `<prefix>|sendevent touch <action> <count> <pointerId> <id x y>…`，ASCII 十进制，空格分词，`\r\n` 结尾 |
| 命令字 | `KeepAlive?` / `Running?` / `quit` / `shutdown?` / `sendevent`（大小写不敏感，服务端 `toLowerCase()`） |
| 端点 | `127.0.0.1:7890`（注入）、`7891`（真实触摸回传）、`55101`/`16730`（状态 UDP） |
| 三态动作 | `0=DOWN / 1=UP / 2=MOVE`，多点 down/up 由服务端按 `(index<<8)|5/6` 重建 |
| pointerId 池 | 32 槽，从 5（容器）或 0（注入服务）起分配 |
| 坐标语义 | 绝对像素；配置用 5760×3240 归一化画布 |
| 时序约定 | 同动作 ≥30ms/帧、16ms 调度 tick、2s TCP 探活、15s 心跳、服务端 60s 读超时 |
| 7891 回传解析 | `0|sendevent touch …` / `reset` 的解析逻辑可照搬（`aje.java` 可 1:1 翻译成 ArkTS） |

### 5.2 Android 专属（**必须替换**）

> ⚠️ 本表右列「鸿蒙候选替代」是**本会话未联网核实**的方向性候选（Android 侧结论见 §1–§4，均有代码证据）；落地前须按华为官方文档逐一核对 API 名称、权限与可用版本，勿直接照抄。

| 步骤 | 为何专属 | 鸿蒙候选替代（待核实） |
|---|---|---|
| `su` 提权（模式 A） | Android root/su | 鸿蒙无等价物；**放弃** |
| 自研 ADB 客户端 + `setprop service.adb.tcp.port`（模式 B） | `adbd`/`service.adb.*` 是 Android 专有；RSA AUTH、`shell:` 流协议也是 adbd 实现 | PC 侧 `hdc`（HarmonyOS Device Connector）可提供 shell，但**手机端没有 adbd 等价守护进程**，也没有 `setprop` 对应项 → 该路基本不可移植（**未确认**） |
| `app_process` + `CLASSPATH` + `ANDROID_DATA` + `dalvik-cache` | ART/dalvik 运行 Java main 的机制 | 鸿蒙无 `app_process`；若仍需「服务端进程」，改为 **C++ Native 进程**（NAPI/命令行拉起）承载协议解析 |
| `InputManager.injectInputEvent` | Android `@hide` API + `INJECT_EVENTS` 签名权限 | 鸿蒙侧可能的候选（**均需系统级权限/系统应用，名称待核实**）：<br>• 输入事件注入类系统能力（`multimodalInput` 域的系统 API）<br>• 无障碍扩展能力（`AccessibilityExtensionAbility`）派发手势<br>• 客制 ROM 提供注入接口 |
| `ViewRootImpl.enqueueInputEvent`（模式 C） | Android View 体系内部类反射 | ArkUI 无 `ViewRootImpl`；进程内注入需「系统输入订阅 + 事件重放」或系统签名能力 |
| LocalSocket 抽象命名空间 | Android `LocalSocket`/`LocalServerSocket` | 用 TCP 回环替代即可（本通道实际就是 TCP，天然兼容） |
| `MotionEvent` / `KeyEvent` 构造 | Android 类型 | 鸿蒙 `multimodalInput` 事件对象 |
| 无障碍仅用于前台包名检测 | `AccessibilityService` | 无障碍扩展能力或 `abilityManager` 类 API 查询前台应用（待核实） |

### 5.3 建议的移植路径（结论先行）

| 优先级 | 方案 | 理由 |
|---|---|---|
| ★★★ | **保留协议、替换传输端**：鸿蒙 App 仍以「客户端」身份用同一 ASCII 帧连 `127.0.0.1:7890`，把服务端换成 **C++ 原生进程**（NDK 交叉编译），由系统/客制 ROM 授予注入能力 | 协议零改动，`docs\01-ble-protocol.md` 的 BLE 输入解析也可直接复用 |
| ★★☆ | **纯无障碍方案**：用无障碍扩展能力派发手势（点击/滑动/长按），牺牲「多点同帧」「高频 MOVE」精度 | 无需 root/ADB，用户可自行授权；但连续摇杆类操作会有明显延迟（能力/API 待核实） |
| ★☆☆ | **设备侧注入（模式 D）**：把映射全下发给手柄固件，App 只做配置 | 最稳，但功能受固件限制（无压枪/宏） |
| ✗ | root/ADB 服务端、`ViewRootImpl` 反射 | 鸿蒙无对应机制，或需系统签名 |

> 结论：**协议与数据模型可以整体搬走（≈70% 的可迁移资产）**；真正的不可迁移部分只有 3 件事：①`injectInputEvent`/`enqueueInputEvent` 这两个注入原语；②`app_process` 服务端承载方式；③`su`/`adbd` 激活链路。其余（事件模型、手势算法、坐标换算、7891 压枪联动）均为纯逻辑，可在 ArkTS/C++ 中重写。

---

## 6. 未确认清单（明确不编造）

| # | 未确认项 | 已检索范围 | 现状 |
|---|---|---|---|
| 1 | `localhost:55101` UDP 的**监听方**是谁 | 全量 grep 主程序 dex（`55101` 仅以数字字面量存在，无法被字符串检索）+ 两个服务端 dex 字符串 | 只知道服务端会发 `"1"`；监听方可能为引擎/容器包，**未确认** |
| 2 | `hinit` 内部 argv 组装顺序、`am start … GameHouseBegin` 目标包 | `hinit` 仅做到字符串提取（无反汇编工具链）；本 APK Manifest 无该类 | 命令串联可信（字符串齐全），**执行顺序与目标包未确认** |
| 3 | 7891 的写命令（`0/1/2/3` 前缀）在服务端的分支语义 | App 侧代码 + `hjserver` 字符串（`FDG_loadGame(%s)`、`buff: %s`） | 只有客户端证据与服务端字符串侧证，**分支语义未确认** |
| 4 | 竖屏/旋转场景下注入坐标是否需要交换 | `BaseBean.devicePointTransform` 的调用点全部属于「宏下发设备」路径；注入链路未见调用 | **未确认**（代码中无显式处理） |
| 5 | 双击是否有专用动作类 | 遍历 `z1` 中所有 `air` 子类（`aht/ahu/ahv/ahx/ahz/aib/aic/aid/aie/aij/aio/aht`） | 未发现专用 double-click 类；疑为「两次点击 + 延时」组合，**未确认** |
| 6 | 服务端 `QuickServer` 的行结束符常量 | 见 §7.2：`"\r\n"` 在 `touchservice.dex` 字符串表**不存在** | 客户端写 CRLF 已被 `readLine()` 兼容，实际影响为零；常量值**未确认** |
| 7 | 无线 ADB 与 USB ADB 的行为差异 | 代码只连 `127.0.0.1:7888`，无区分逻辑 | 代码层面**不区分**；只在引导流程上有不同文案 |

---

## 7. 证据一致性与方法说明

### 7.1 交叉验证方式

对每个二进制原件做过 **字节级字符串比对**（`[System.Text.Encoding]::ASCII` + 逐字节匹配），确认反编译文本与其来源 dex 一致：

| 来源 | 抽样校验字面量 | 结果 |
|---|---|---|
| `re\extra\htouch.dex` | `LocalServerSocket`、`LocalSocket`、`com.handjoy.touch.service`、`KeepAlive?`、`Running?`、`ShutDown?`、`sendevent`、`ES 2.01.21`、`MS 2.01.21`、`Touch Service Started OK.` | 全部命中（次数 1–34） |
| `re\extra\touchservice.dex` | `keepalive?`、`running?`、`shutdown?`、`sendevent`、`touch`、`key`、`exit`、`new`、`Bye ;-)`、`EventKey`、`EventExit`、`ascii`、`127.0.0.1`、`handjoy.touchservice`、`asdfas` | 全部命中 |

### 7.2 一处反编译/来源不一致（必须记录）

`re\jadx_extra\sources\com\handjoy\touchserver\*` 与 `com\handjoy\quickserver\*` 中出现了对 `com.handjoy.util.Constants` 的引用（如 `Constants.SPACE`、`Constants.PORT_TOUCH_SERVICE_DATA`），但**字节级检索 `touchservice.dex` 中 `handjoy/util`、`Constants` 命中数均为 0**（该 dex 的 35 个 `com/handjoy/*` 类型里没有 `util` 包）；同时 `QuickServer` 的 `NEW_LINE = "\r\n"` 中 `\r\n` 也在该 dex 中检索为 0。

**处理原则**：凡涉及这两处的结论都在本文中降级标注——
- 端口 7890 **不依赖**该反编译文本，另有 3 条独立证据（客户端硬编码 `aiw.java:95`、`acz.java:38` 默认值、`htouch.dex` 的 `Constants.PORT_TOUCH_SERVICE_DATA=7890`）；
- 行结束符按**客户端实测代码**（`aiw.java:17` 写 `\r\n`）+ 双方 `readLine()` 兼容性下结论；
- `Constants.SPACE = " "` 的值由 `htouch.dex` 的 `Constants.java:49` 提供（同一厂商代码库，且与 `PacketData`/`TouchServer` 的分词行为一致）。

### 7.3 已知的 jadx 反编译瑕疵（不影响结论）

| 现象 | 位置 | 说明 |
|---|---|---|
| `if (SDK_INT < Integer.MIN_VALUE)` | `TouchServerSocket.java:14,22,26` | 编译期恒假 → LocalSocket 分支为死代码；`Constants.BUILD_VERSION_CODES_LOLLIPOP` 的值本身就是 `Integer.MIN_VALUE`（`Constants.java:8`） |
| 方法体被跳过 | `ShellUtils.execCommand(...)`（`ShellUtils.java:53-59`）、`QuickServer.stopServer()`（`QuickServer.java:248-254`） | jadx 未反编译成功；本文未依赖其内部逻辑 |
| 循环/异常块错乱 | `aar.java`、`acy.java` 等（示例见 `acy.java:112-202`） | 逻辑以「字符串常量 + 明显控制流」判断，未依赖具体行号顺序 |

---

## 8. 索引：本文引用的关键文件

| 路径 | 作用 |
|---|---|
| `re\apk\assets\support\hinit.sh` / `tpl_hinit.sh` | ADB 路径落盘与启动脚本（含 `{{cacheDir}}` 模板） |
| `re\apk\assets\support\htouch` | root 路径启动脚本（`app_process … EchoServer 0` + `hjserver`） |
| `re\apk\assets\support\startservice` | 手工启动 `touchservice.jar` 的脚本 |
| `re\apk\assets\support\hinit` | native 启动器（加锁/清进程/`execv app_process`/广播） |
| `re\apk\assets\support\hjserver` | native 真实触摸读取器（`/dev/input` → 7891） |
| `re\jadx_extra\sources\com\handjoy\touch\*` | 旧服务端：`EchoServer`/`TouchServer`/`TouchInput`/`TouchServerSocket` |
| `re\jadx_extra\sources\com\handjoy\touchserver\*` | 新服务端：`TouchServer`/`TouchCommandHandler`/`MotionBuilder`/`ReflectInputManager`/`PacketData` |
| `re\jadx_extra\sources\com\handjoy\quickserver\*` | 行协议 TCP 框架（`QuickServer`/`BasicClientHandler`） |
| `re\jadx_extra\sources\com\handjoy\util\*` | `Constants`/`Properties`/`ShellUtils`/`Utils` |
| `re\jadx\sources\z1\aiv.java` `aiw.java` `aif.java` `ahr.java` | 客户端：`TouchImitator` + 三种通道实现 |
| `re\jadx\sources\z1\ais.java` `aix.java` `air.java` `aib.java` `ahp.java` | 触点/动作数据模型与仲裁 |
| `re\jadx\sources\z1\ajc.java` `ajd.java` `aje.java` `ajg.java` `ajh.java` | 7891 真实触摸通道与压枪 |
| `re\jadx\sources\z1\acy.java` `acz.java` `aak.java` `aar.java` `adb\a.java` | 激活链路（root / ADB） |
| `re\jadx\sources\com\handjoy\utman\touchservice\service\*` | `TouchService`/`DeviceListener`/`DeviceAdapter`/`ActionBuilder` |
| `re\jadx\sources\com\handjoy\utman\touchservice\entity\*` | `ParamsBean`/`KeyBean`/`MotionBean`/`BaseBean`（坐标体系） |
