# HandJoy 键位映射：数据模型 + 运行时映射引擎（逆向规格）

> 当前基准 APK：`apps/android/zhiwan_1.30.3.3326.apk`（`1.30.3.3326_204c3bc`，包名 `com.zz.a`）；早期归档 `apps/android/zhiwan.apk`（`1.30.2.1839_1552488`，包名 `com.sta.mz`）。
> 证据来源：`re/android/jadx/sources/`（jadx 反编译，主 DEX + `classes2.dex` 混淆栈 `z1.*`）、`re/android/apktool/smali*/`（smali 交叉验证）、`re/android/apktool/res/values/strings.xml`（控件官方中文名）、`re/android/apk/assets/touchdata/*/default.d|default.v`（**经校验与 `1.30.3.3326` 逐文件一致**）。新旧包 `z1.*` 混淆类名对照见 [docs/28-android-1.30.3.3326-diff.md](28-android-1.30.3.3326-diff.md)。
> 行号引用格式：`相对路径:行号`。凡「未确认」= 静态分析未闭环，已注明检索范围。
> 文档日期：2026-12-11。BLE 传输层见同目录 `01-ble-protocol.md`，本文只讲「映射数据 + 映射引擎」。

---

## 1. 一页速览

### 1.1 三层结构

| 层 | 载体 | 说明 |
|---|---|---|
| **持久层** | `/sdcard/utman/touchdata/<游戏包名>/{default.d, default.v, custom.d, hjconfig.d, last.txt, macro/macro_touch.d}` | 纯文本；一行一个预设项，行内用 `/` 分段，末段是 JSON（`z1/aky.java:21-54`、`z1/zs.java:26-35`） |
| **模型层** | `com.handjoy.utman.touchservice.entity.ParamsBean` 及其子对象 | 与 JSON **字段名一一对应**（Gson 默认策略，`z1/sk.java:44-46`） |
| **引擎层** | `ActionBuilder`（编译期）+ `DeviceAdapter`/`TouchAction` 族（运行期）+ `TouchImitator`（注入） | 把 JSON 编译成「按键事件 → 触摸序列」的状态机，16ms 帧驱动 |

### 1.2 顶层 JSON（`ParamsBean`）12 个字段

```
{ "describe":String, "direction":DirectionBean, "mousedir":DirectionBean, "prodir":DirectionBean,
  "keys":[KeyBean...], "motions":[MotionBean...], "mouse":MouseBean, "wheel":MouseWheelBean,
  "guns":[GunConfig...], "globalConfigBean":{...}, "hjconfig":String }
```
证据：`re/android/jadx/sources/com/handjoy/utman/touchservice/entity/ParamsBean.java:9-20`。
出厂样本实际只用到 `direction` / `keys[]` / `mouse` 三个（见 §2.9）。

### 1.3 控件类型：两套编号必须分开看

| 编号体系 | 归谁 | 取值 | 是否落进 JSON |
|---|---|---|---|
| **A. `KeyBean.type`（持久类型）** | `KeyBean.getType()` = `attribute.onDown.type` | `1,2,3,4,5,6,7,8,10,11,12,13,14,15,16,17,18,19,20,21,22,23`（+ 编辑器内部哨兵 `1004/1005`） | ✅ 唯一写进文件的类型 |
| **B. 编辑器菜单 id** | `abo.t` → `DragViewConfigContainer.c(int)` | `1..27` + `100/101/102`（鼠标）、`200/300..302/400/401`（摇杆）、`500/501/502`（方向盘）、`700`（滚轮）、`800`（一键两击） | ❌ 只是面板选择器 |

**两者在 `19..27` 段完全不同名**（例如菜单 `19` = 「普通点击(Utman)」，落盘 type 仍是 `1`；而落盘 `type=19` 表示「分身连续连击」，由菜单 `18` 的面板生成）。证据：`KeyBean.java:9-31`、`DragViewConfigContainer.java:644-780`、各面板的 `setType(...)` 调用（见 §3.1 表最后一列）。

运行时真正产生注入行为的持久类型 19 个：`1,3,4,5,6,7,10,11,12,13,14,15,16,17,18,19,21,22,23`；不注入的 4 个各有原因（`2` 移动键与 `8` 分身触点由方向盘/摇杆或纯绘制承担、`11/13` 实际在鼠标构建器里建动作、`20` 仅作压枪标记），另有 1 个死常量 `9`。详见 §3。

### 1.4 键值体系一句话

设备上报自研**内部键码**（不是标准 HID 报告字节）→ `hjdevice/i.java#a(int)` 映射为 `HjKeyEvent.KMC_*` 常量；主键区满足 **设备码 = USB-HID 键盘 usage + 300**（`i.java:152-341`：304..329 = A..Z，330..339 = 1..0，340..399 = Enter/Esc/编辑键/F1-F12/小键盘……）；虚拟键 `10000+n` 独立成域。

---

## 2. 配置数据模型（schema）

### 2.1 文件与行格式

| 文件 | 行格式 | 证据 |
|---|---|---|
| `default.d`（出厂/云端预设） | `device/ratio/title/{JSON}` | `ParamsFileBean.fromFileString(z=false)`：`touchservice/entity/ParamsFileBean.java:76-90` |
| `custom.d`（用户预设） | `device/title/{JSON}`（**无 ratio**） | 同文件 `:60-74`；`aky.java:21-28` |
| `default.v` | `版本号\n数据文件名` 两行 | 见 §6.1 |

* `device` = `Integer.parseInt(段0)` = **手柄型号 id**（`HJDevice.getDeviceType()`，`hjdevice/HJDevice.java:215-217`）。出厂样本只出现 `3`（Kmax/D3/D4 系）与 `6`（King1/K3 系），见 §2.9 统计。
* `ratio` = `"16:9"` / `"18:9"` / `"19.5:9"`（运行时按设备宽高比算出，`aky.java:124-129`）。出厂样本只出现 `16:9`、`18:9`。
* `title` = 预设项名称，中文如 `官方预设` / `官方预设-全面屏手机`。
* `JSON` 段允许含 `/`：`str.split("/", 4)` 只切前 3 个分隔符（`ParamsFileBean.java:76-79`）。
* 行尾 `\r\n`，读用 `str.split("\r\n")`（`:51`），写用 `toFileString()`（`:37-47`，**写回 custom.d 时会丢弃 ratio**，这是设计如此：custom.d 本来就无 ratio 段）。
* 解析失败不抛错，只上报一条 `"预设数据格式转换失败：%s"` 埋点（`:87-89`）。

### 2.2 `ParamsBean` 顶层字段表

| 字段 | 类型 | 含义 | 证据 |
|---|---|---|---|
| `describe` | String | 方案描述（保存时写入） | `ParamsBean.java:10,29-35` |
| `keys` | `KeyBean[]` | **键位控件数组**（主力） | `:15,53-59` |
| `motions` | `MotionBean[]` | 摇杆/视角控件数组（`viewKeyCode` 10001/10002/10004） | `:16,61-67` |
| `mouse` | `MouseBean` | 鼠标（视角）控件，最多 1 个 | `:17,69-75` |
| `wheel` | `MouseWheelBean` | 滚轮控件 | `:20,77-83` |
| `direction` | `DirectionBean` | 方向盘（十字键）控件 | `:11,101-107` |
| `mousedir` | `DirectionBean` | 鼠标方向盘（备用，出厂样本未用） | `:18,93-99` |
| `prodir` | `DirectionBean` | 增强方向盘（备用，出厂样本未用） | `:19,85-91` |
| `guns` | `GunConfig[]` | 压枪/辅助射击的枪械列表 | `:13,45-51` |
| `globalConfigBean` | object | 全局开关，`entity` 写作 `"glocalConfigBean"`（原文拼写，勿改） | `GlobalConfigBean.java:4-9` |
| `hjconfig` | String | **AES 加密**后的 `guns` JSON（密钥 `123456789handjoy`），单独落 `hjconfig.d` | `drag/views/setting/FloatSupportConfigContainer.java:76-83,215` |
| — | — | `hasValidData()` 判定非空（`:124-126`）；`containSupport()` 判定是否有压枪键（`:128-140`） | — |

> 注意：`keys` / `motions` 在 `params` JSON 里没有出现时，Gson 留 null，引擎侧逐处判空（如 `ActionBuilder.java:342`、`:268`）。

### 2.3 `KeyBean`（最复杂，控件主力）

```
entity = "key"（构造器硬编码，KeyBean.java:437）
id:int（保存时按遍历顺序 1..n 回填，drag/b.java:632-633）
keyCode:int   ← 设备键值域（HjKeyEvent 常量），见 §4
desc:String
switchExtra:String ← 仅 type=18（模式切换）使用，见 §3.18
attribute: KeyAttribute
```

`KeyAttribute` 字段（`touchservice/entity/KeyBean.java:48-69`）：

| 字段 | 类型 | 取值域 | 含义 |
|---|---|---|---|
| `onDown` | `{type,x,y,endX,endY}` | — | **按下事件**；`type` 即控件类型（`getType()` 直接返回它，`:449-455`） |
| `onUp` | 同上 | — | 抬起事件；出厂样本一律写 `{"endX":0,"endY":0,"type":0,"x":0,"y":0}`，引擎不读（保留字段） |
| `devType` | int | 0 / 3 见样本 | 子设备类型（编辑器写入；出厂样本另外在**条目顶层**也写了 `devType`，本版模型无此字段 → 解析时被 Gson 忽略，见 §2.10） |
| `r` | int | 0..300；`-1/-2/-3` 为哨兵 | 控件半径。`-1`=屏幕边界判定，`-2`=永不自动抬起，`-3`=越界回夹（`z1/aib.java:80-89`、`z1/ahz.java:44-50`） |
| `downupDelay` | int | 0..N ms | 双击/弹窗模式的按下→抬起延迟（`z1/ahx.java:14-25,48`） |
| `freq` | int | 1..40 | 连发频率（次/秒）；`10` 会被特判成 `40`（`ActionBuilder.java:390-394`） |
| `speed` | int | 0..100 | 视角/滑动速度，映射 `speed*1500/100`（`ActionBuilder.java:439`） |
| `shiftkey` | int | 0 或某 keyCode | **组合键修饰键**：非 0 时该动作注册进「功能表」，见 §5.7 |
| `upmouse` | int | 0/1/2 | 抬起时是否放掉鼠标左键（`ActionBuilder.java:361-365`、`a$18`） |
| `yaqiang` | int | 0..N | 压枪力度（`service/e.d(int)` → `aih` 半径收缩，见 §5.6） |
| `globalctrl` | int | 0..4 | 全局副作用开关：0=不干预；非 0 在按下/抬起时对「全局鼠标」做一次性开/关或切换（`a$18.smali` 的 `t()/c()` 内有 4 个分支；1/2/3/4 的精确分工**未确认**，仅确认 `ActionBuilder.java:414-427` 中 `4` 与 `h.b(bool)` 相关） |
| `resetMotion` | int | 0/1 | 抬起时复位摇杆/鼠标（`ActionBuilder.java:417-419`） |
| `mobaController` | int | 1..6 | MOBA 施法方向：1/2/3/4/5/6 = 左摇杆/右摇杆/自动/… （`DragViewConfigKeyMoba.java:217-286`，语义未在代码中显式枚举，**未确认**具体方向映射） |
| `points` | `[{x,y}]` | 1..3 个 | **分身模式的三个触点**（百分比坐标，`PointBeanPercent`），`DragViewConfigKeyDivide.java:81-122` |
| `macroFile` | String | 路径 | 宏文件路径（本版仅保留字段，实际宏走 `macroAttribute.macroId`） |
| `support` | `{fingerSupport,support1..4,switchKey}` | — | 辅助射击（压枪键）参数，`:71-121` |
| `macroAttribute` | `{runMode,stopKeyCode,macroId}` | runMode 默认 1 | 按键宏：`macroId` 指向 `macro_touch.d` 中的宏，`runMode==2` 表示循环（`ActionBuilder.java:486`） |
| `customActions` | `CustomActionBean` | — | 手势录制宏（type=16），`:49` |

坐标语义（`KeyBean.java:465-511`）：`attribute.onDown.x/y` 是 **5760×3240 虚拟坐标系**里的值，getter 换算到真机像素；`endX/endY` 为第二点。两个哨兵值：

* `endX = -101`（= `PackageHelper.INSTALL_PARSE_FAILED_BAD_MANIFEST`）→「单点控件，没有第二点」。编辑器保存非两点类控件时写死此值（`drag/views/DragViewKey.java:363-365`）。
* `endX = -100` →「type 11（扫射键）按 `r` 画圆、可缩放」（`drag/views/DragViewKey.java:386-391`；该分支只在 `type==11` 时进入）。

> **缺省值（2026-12-15 对齐）**：Gson 反序列化缺字段时 int 为 **0**（`EventAttribute` 缺省），不是哨兵 -101。
> `PresetCodec` 与 `XyPresetBridge` 统一把缺失 `endX/endY` 当 **0**（`MappingConst.END_X_DEFAULT/END_Y_DEFAULT`）；
> 只有显式写了 -101/-100 才保留为哨兵。`type`/`x`/`y` 缺失则两解析器都直接拒收（错误文案一致：
> `keys[i] 缺少字段 type|x|y`），不把未校验的 0 坐标静默写进设备。

### 2.4 `DirectionBean`（方向盘/十字键）

| 字段 | 类型 | 含义 | 证据 |
|---|---|---|---|
| `entity` | `"direction"` | | `DirectionBean.java:151` |
| `attribute.type` | int | 固定 3（出厂样本） | 运行时按 `type` 未分支 |
| `attribute.centerX/centerY` | int | 圆心（5760×3240 虚拟坐标） | `:180-202` |
| `attribute.radius` | int | 摇杆半径（像素，按 `min(W,H)/3240` 缩放，`BaseEntity.transformRForDirection`） | `BaseBean.java:59-62` |
| `attribute.maxSpeed` | int | 0 → 运行时取 10000（px/s） | `ActionBuilder.java:111` |
| `attribute.acceleration` | int | 0 → 运行时取 10000（px/s²） | 同上 |
| `attribute.walk_on` / `walk_on` | int | 静步模式开关（1=开） | `DirectionBean.java:7-8,16`（还有个同名 `attribute.walk_on` 字段，`:48`） |
| `keycode_walk` | int | 静步键（按住→速度减半域） | `ActionBuilder.java:115-127` |
| `attribute.keycode_run_shift` | int | 加速键（按住→速度×2 域） | `ActionBuilder.java:128-140` |
| `attribute.keycode_run_lock` | int | 锁定键（切换持续奔跑） | `ActionBuilder.java:141-152` |
| `up/down/left/right` | int | 四方向键值（出厂 `94/108/107/109` = W/S/A/D） | `ActionBuilder.java:107-110` |
| `viewKeyCode` | int | 控件类别标记：`10005`=手搓十字、`10006`=键盘十字 | `drag/b.java:461-470` |

### 2.5 `MotionBean`（摇杆/视角）

`entity="motion"`（`MotionBean.java:133`）。`attribute` 字段（`:16-26`）：`type`（1=普通 2=FPS？见下）、`centerX/centerY`、`r`、`speed`（映射 `speed*1500/100` px/s，`ActionBuilder.java:303`）、`fromDevice`、`viewKeyCode`（`10001`=左摇杆、`10002`=右摇杆、`10004`=触摸板双用）、`devType`、`nodeviation`、`lock_run`。

> `MotionBean.type`：编辑器面板 `300=键盘模式 / 301=FPS / 302=视觉（小地图）`；运行时只有一个分支 —— `type==2` 走「摇杆+FPS 连发」复合动作（`ActionBuilder.java:275-279`）。type 1 与 2 的完整语义**未确认**（代码把 type 1 走通用 `aij` 分支）。

### 2.6 `MouseBean`（视角/鼠标）

`entity="mouse"`（`MouseBean.java:102`）。`attribute`（`:19-27`）：`type`(1)、`centerX/centerY`、`radius`（`-1`=边界判定 / `-2`=不自动抬起，样本两值都出现）、`speed`、`moveSpeed`（默认 32）、`slowKeycode`（慢速键）、`slowRate`（慢速倍率）。

**关键陷阱**：`getSpeed()` **不读** `attribute.speed`，而是 `(moveSpeed||32)/5+1`；出厂样本只写 `"speed":2` 不写 `moveSpeed` ⇒ 运行时速度恒为 `7`（`MouseBean.java:158-171`）。复刻时必须照抄这个「忽略 speed 字段」的行为，否则灵敏度不一致。

### 2.7 `MouseWheelBean`（滚轮）

`entity` 为 null（JSON 中不出现）。字段：`type`（0=按下/抬起两点、1=滚动、2=跟随鼠标滚动，`:24-26`）、`speed`（默认 20，`:21`）、`ori`（0=纵向滚、1=横向滚，`:22-23`）、`upx/upy/downx/downy`、`viewKeyCode`（`10007`/`10008`）、`devType`、`desc`。

### 2.8 压枪数据（`hjconfig` / `hjconfig.d`）

`hjconfig` = `guns` 数组的 JSON 再做 AES 加密，密钥硬编码 `123456789handjoy`：

```json
[ {"gun":{"name":"M416","url":"..."},
   "configs":[ {"mSettings":[..int 数组..], "totalTime":1200, "parts":[{"name":"..","url":".."}]} ],
   "tips":"...", "freq":20 } ]
```
证据：`GunConfig.java:7-11`、`SupportConfig.java:6-9`、`ConfigPicture.java:4-6`、`FloatSupportConfigContainer.java:83`（`akw.a(b, GunConfig.class)`）与 `:215`（`ajj.a(json,"123456789handjoy")`）。

### 2.9 出厂预设真实样本（逐字摘录）

统计（35 个游戏、`re/android/apk/assets/touchdata/*/default.d`）：每行只含 `direction` / `keys[]` / `mouse`；`keys[]` 的 `onDown.type` 只出现 **1、10、13**；`device` 只出现 3、6；`ratio` 只出现 `16:9`、`18:9`。

| 游戏包名 | keys 数 | 出现 type | dirViewCode | dirR | mouseR | walk_on |
|---|---|---|---|---|---|---|
| com.tencent.tmgp.pubgm | 21 | 1,10,13 | 10006 | 100 | -1 | 1 |
| com.tencent.ig | 23 | 1,10,13 | 10006 | 150 | -1 | 1 |
| com.pubg.krmobile | 23 | 1,10,13 | 10006 | 150 | -1 | 1 |
| com.tencent.tmgp.cf | 16 | 1,10 | 10006 | 100 | -1 | 0 |
| com.netease.hyxd | 19 | 1,10,13 | 10006 | 90 | -2 | 1 |
| com.netease.mrzh | 14 | 1,13 | 10006 | 95 | -2 | 1 |
| com.sofunny.Chicken | 17 | 1,13 | 10006 | 80 | -2 | 1 |

**逐字摘录**（可直接 `JSON.parse`；下方对象全部原样复制自这两个真实文件的第 1 行）：

```json
{
  "direction": {"attribute":{"acceleration":0,"centerX":1098,"centerY":2376,"maxSpeed":0,"radius":115,"type":3},
                "down":108,"entity":"direction","id":0,"keycode_walk":0,"left":107,"right":109,
                "up":94,"viewKeyCode":10006,"walk_on":1},
  "keys": [
    {"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":5004,"y":2835},
                  "onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},
     "devType":0,"entity":"key","id":0,"keyCode":25},
    {"attribute":{"onDown":{"endX":-101,"endY":0,"type":13,"x":4230,"y":900},
                  "onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},
     "devType":0,"entity":"key","id":0,"keyCode":133},
    {"attribute":{"onDown":{"endX":3613,"endY":2200,"type":10,"x":3978,"y":1188},
                  "onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},
     "devType":0,"entity":"key","id":0,"keyCode":110}
  ],
  "mouse": {"attribute":{"centerX":3645,"centerY":1449,"radius":-1,"speed":2,"type":1},
            "devType":0,"entity":"mouse","id":0}
}
```
* `keys[0]`、`direction`、`mouse` ← `com.netease.lx12/default.d` 第 1 行（`3/16:9/官方预设/…`），`keyCode:25` = 鼠标左键。
* `keys[1]`（type 13，`endX:-101`，`keyCode:133`=左 Alt）、`keys[2]`（type 10 两点弹窗，`keyCode:110`=F）← `com.tencent.tmgp.pubgm/default.d` 第 1 行。
* 原始行首完整形态：`3/16:9/官方预设/{上面这段 JSON}`（`device=3`，`ratio=16:9`）。

`com.netease.lx12/default.d` 有 3 行：`3/16:9/官方预设`、`3/18:9/官方预设-全面屏手机`、`6/18:9/官方预设-全面屏手机`；`pubgm` 有 4 行（多一个 `6/16:9`）。**同一 `.d` 文件 = 同一游戏的多（机型×宽高比）预设集合**，加载时按 `device`+`ratio` 选一行（§6.2）。

### 2.10 兼容性提示（重要）

出厂 `.d` 在 `keys[]` 与 `mouse` **条目顶层**写了 `"devType":0`，而本版模型 `KeyBean`/`MouseBean` 没有该字段（`KeyBean.smali` 字段清单：`attribute/desc/keyCode/switchExtra`；`MouseBean`：`attribute/description/fromDevice`）。Gson 默认忽略未知字段（`z1/sk.java:44-46`），所以**读出厂文件没问题**；但**写回**时 `devType` 会落到 `attribute.devType`（`KeyBean.java:51`），且会额外写出 `support`、`macroAttribute` 等默认对象——即出厂文件与用户保存文件的形状不完全一致。复刻时按「宽进严出」处理。

---

## 3. 控件类型全集与运行时行为

类型编号来源：`KeyBean.java:9-31` 常量 + `ActionBuilder.java:367-462` 的 switch + **smali 还原**（`re/android/apktool/smali/com/handjoy/utman/touchservice/service/a.smali:1489` 的 `packed-switch`、`:1994-2019` 的跳转表）。官方中文名来自 `z1/acj.java:226-325`（`DOC_OF_*`）与 `re/android/apktool/res/values/strings.xml`。

### 3.1 类型总表（以落盘 `KeyBean.type` 为准）

类型编号来源：`KeyBean.java:9-31` 常量 + `ActionBuilder.java:367-462` 的 switch + **smali 还原**（`re/android/apktool/smali/com/handjoy/utman/touchservice/service/a.smali:1489` 的 `packed-switch`、`:1994-2019` 的跳转表）；「谁写入它」由各配置面板的 `setType(..)` 实测枚举；官方中文名来自 `z1/acj.java:226-325`（`DOC_OF_*`/`TIP_*`）+ `re/android/apktool/res/values/strings.xml`。

| 落盘 type | 常量名（`KeyBean`） | 官方中文名（菜单 id） | 写入它的面板 → 菜单 id | 运行时动作类 | 注入 |
|---|---|---|---|---|---|
| 1 | `TYPE_NORMAL` | 普通点击（1）/ 普通点击 Utman（19） | `KeyNormal`(1)、`KeyNormalUtman`(19)、以及各面板的「关闭」态 | `a$18`（匿名 `air`） | ✅ |
| 2 | `TYPE_MOVE` | 移动模式（2） | `KeyMove`(2) | 无（`null`；由方向盘/摇杆驱动移动） | ❌ 直接注入 |
| 3 | `TYPE_MOBA_NORMAL` | 分身模式（3）/ MOBA模式（5） | `KeyDivide`(3)、`KeyMoba`(5) | `z1/aib`（惯性单点） | ✅ |
| 4 | `TYPE_MOBA_CUSTOM` | 组合键（4）/ MOBA模式（5） | `KeyUnite`(4)（只写 1）、`KeyMoba`(5) | `z1/aib` | ✅ |
| 5 | `TYPE_MOBA_NORMAL_MOUSE` | MOBA模式（5） | `KeyMoba`(5) | `z1/aib` | ✅ |
| 6 | `TYPE_MOBA_CUSTOM_MOUSE` | MOBA模式（5） | `KeyMoba`(5) | `z1/aib` | ✅ |
| 7 | `TYPE_AUTO_CLICK` | 连续点击（6）/ 连续点击 Utman（23） | `KeyRepeat`(6)、`KeyRepeatUtman`(23) | `a$3`（继承 `z1/ahq`） | ✅ |
| 8 | `TYPE_MUTIPOINT` | 分身模式（3）/ 分身模式 Utman（24） | `KeyDivide`(3)、`KeyDivideUtman`(24) | 无（`attribute.points[]` 只是绘制数据） | ❌ |
| 9 | `TYPE_FUNCTION` | 功能模式（无面板） | **无任何面板写入**（`Strafe`(9) 写的是 11） | 无（`null`） | ❌ 死常量 |
| 10 | `TYPE_DOUBLE_POINT` | 按下抬起点击（8）/ 一键两击（800） | `KeyDoubleClick`(8)、`KeyDoubleClickUtman`(21)、`OneKeyTwoClick`(800) | `a$2`（`z1/ahx`） | ✅ |
| 11 | `TYPE_FIREKEY` | 扫射模式（9） | `KeyStrafe`(9) | ① 鼠标构建器建 `z1/ahz`；② 作为 `motions[]` 的开火键（`ActionBuilder.java:285-300`） | ✅ 需有 `mouse` |
| 12 | `TYPE_VIEW` | 视觉模式（11） | `KeyVision`(11) | `a$4`（`aib` + `aip` 速度策略） | ✅ |
| 13 | `TYPE_KEEP_MOUSE` | 吃鸡视角（12）/ 吃鸡视角 Utman（20） | `KeyLocalM`(12)、`KeyLocalMUtman`(20) | 鼠标构建器建 `z1/ahz`（半径取 `-2`） | ✅ 需有 `mouse` |
| 14 | `TYPE_RESET` | 重置映射（13） | `KeyMaps`(13)（另有哨兵 `setType(1004)`） | `a$5`（`z1/aia`） | ✅（清空全部触摸） |
| 15 | `TYPE_MOUSE_CTRL` | 鼠标开关（14） | `KeyToggle`(14)（另有哨兵 `setType(1005)`） | `a$6`（`z1/aia`） | ✅（切全局鼠标） |
| 16 | `TYPE_MACRO` | 手势模拟（15） | `KeyRecordMacro`(15) | `z1/aht`（`CustomActionBean`） | ✅ |
| 17 | `TYPE_CLICK` | 按下点击（16） | `KeyPressClick`(16) | `a$7` | ✅ |
| 18 | `TYPE_SWITCH` | 模式切换（17） | `KeySwitch`(17) | `z1/aie`（`KeyModeSwitchAction`） | ✅（改别键 type） |
| 19 | `TYPE_DOUBLE_AUTO_CLICK` | 分身连续连击（18） | `KeyDoubleAutoClick`(18) | `z1/ahw`（两个 `z1/ahq`） | ✅ |
| 20 | `TYPE_FIREKEY_SUPPORT` | 辅助射击（22） | `KeyShotAssist`(22) | 无（`support.fingerSupport` 标记，供压枪容器消费） | ❌ |
| 21 | `TYPE_XIAOY_SUPPORT` | 辅助射击（26） | `KeyShotAssistTouch`(26) | `a$18` | ✅ |
| 22 | `TYPE_XIAOY_AUTO_SUPPORT` | 辅助射击（26） | `KeyShotAssistTouch`(26) | `a$3`（定频连点） | ✅ |
| 23 | `TYPE_MACRO_UTMAN` | 按键宏（27） | `KeyRecordMacroUtman(2)`(27) | `z1/aio`（`macro_touch.d`） | ✅ |

证据：面板→type 由 `re/android/jadx/sources/com/handjoy/utman/drag/views/config/*.java` 的 `setType(...)` 穷举；菜单 id→面板由 `DragViewConfigContainer.java:644-780`；动作类由 `a.smali:1994-2019` 跳转表（§5.2）。

> **`EditCodec.typeName(type)` 权威名称（2026-12-15 修正）**：按 `acj.b(ctx, acj.c(menuOf(type)))`（Utman 策略 `acj.k()==true`）推导，
> 其中 `menuOf(type)` 来自 `DragViewConfigContainer.f()`（type→菜单 id），`acj.c` 再做策略映射（1→19、3→24、6→23、8→21、12→20），
> `acj.b` 取字符串资源。与本表一致的 Utman 名称：**type8→分身模式**（不是「分身触点」）、**type10→按下抬起点击**（不是「一键两击」）、
> type4→MOBA模式、type19→分身连续连击、type9（死常量、无面板）→按 `f()` default 归「普通点击」、1001..1003→组合键、1004..1006/未知→「未知控件」占位。
> `EditSelfTest` 的 typeName 断言已改为上述 Java 字面期望值，不再拿 `typeName()` 自身输出当期望。
**菜单 id 24/25/26/27（DivideUtman / MobaUtman / ShotAssistTouch / RecordMacroUtman2）落盘仍是基础类型 8 / 3-6 / 21-22 / 23**，不存在 `type=24..27` 的持久值。

> 关于常量名的可信度：**常量名不可作为行为依据**。例如 `TYPE_KEEP_MOUSE=13` 实际是「吃鸡视角」，`TYPE_MOUSE_CTRL=15` 实际是「鼠标总开关」，`TYPE_CLICK=17` 实际是「按下点击（20ms 后自动抬起）」，`TYPE_MACRO=16` 实际是「手势录制宏」。以 `acj` 中文名 + ActionBuilder 实际动作类为准。

### 3.2 各类型的按下/移动/抬起注入序列

以下 `DOWN/UP/MOVE` 指注入到游戏的触摸事件（`aix` 枚举，`z1/aix.java:5-16`）；`POINT(x,y)` 为 `5760×3240` 虚拟坐标换算后的真机像素。

| type | 按下 | 保持 | 抬起/释放 |
|---|---|---|---|
| **1 / 21** | `DOWN@(x,y)` + 压枪值生效（`e.d(yaqiang)`）+ `globalctrl` 副作用 | 无（单点） | `UP@(x,y)` + 压枪归零 + `globalctrl` 复原；`upmouse==1` 时顺带放掉鼠标左键 |
| **3 / 4 / 5 / 6** | `DOWN@(x,y)`（`aib` 惯性动作，`mobaController` 参与） | 若 `r>0` 且手指"越界"则自动 `UP` | `UP@(x,y)` |
| **7 / 22** | `DOWN@(x,y)`，之后每 `1000/freq` ms 自动 `UP`+`DOWN` | 定时器循环（`ahq.a()`） | 停止定时器 + `UP` |
| **10** | `DOWN@(x,y)`；延迟 `downupDelay` ms 后 `MOVE→(endX,endY)`，再 `UP@(endX,endY)` | 无 | 见左（`a$2`→`ahx`） |
| **11** | `DOWN@(x,y)` + 之后跟随鼠标位移 `MOVE`（拖动速度取鼠标灵敏度），并**抑制鼠标视角动作**（`aih.q` 占用时跳过 `f()`） | 按住期间持续；与 mouse 动作互斥 | 松开键 → `UP`；`upmouse==1` 时额外 100ms 后释放 |
| **11（作为 `motions[]` 开火键）** | 摇杆按下时用该键位置作为「开火点」，动作与摇杆联动（`aic.y`） | 摇杆按住期间 | 摇杆抬起 |
| **12** | `DOWN@(x,y)`，之后位移由 `aip` 速度策略产生 | 同左 | `UP@(x,y)` |
| **13** | 同 11，但半径参数取 `r>0 ? -2 : r`（永不因越界自动释放） | 仅在鼠标停手/`upmouse` 条件下释放 | 同 11 |
| **14** | 触发瞬间：`DeviceAdapter.a()` 复位全部动作 + `TouchImitator.i()` 抬起所有触点 + 关全局鼠标（`a$5`） | — | — |
| **15** | 开全局鼠标（`a$6.f()`→`h.b(true)`） | — | 关全局鼠标（`a$6.e()`） |
| **16** | `DOWN` 时按 `CustomActionBean.actions[]` 回放（`aht.a()`），`endflag==1` 结束 | 回放中忽略再次按下 | 不依赖抬起（`aht.a(aiu)` 只认 DOWN） |
| **17** | `DOWN@(x,y)`；**20ms 后**自动 `UP@(x,y)`（`a$7` 第 659-662 行，`const-wide/16 v6, 0x14`） | — | 抬起事件不再二次注入 |
| **18** | 循环切换目标键的 `type`（`aie.h()`），并把新动作注册进对应 keyCode | — | — |
| **19** | `DOWN@(x,y)` + `DOWN@(endX,endY)`（两个 `ahq` 同时开始） | 各自按 `1000/freq` 循环 | 两者都 `UP` |
| **23** | `DOWN` → 从 `macro_touch.d` 读宏，按 `delay/duration/slideDuration` 逐条注入 | 循环播放（`runMode==2` 时） | 宏播完自动 `UP` |

证据：`ActionBuilder.java:367-462`；对应匿名类 `smali/.../service/a$2..a$8,a$18.smali`（逐行 `.line` 注释对齐 `ActionBuilder.java` 行号）；`z1/ahq.java:40-49`；`z1/aht.java:62-118`；`z1/aie.java:57-84`；`z1/aio.java:92-147`。

### 3.3 「切枪」是否存在专用控件

**没有**。全量类型表（§3.1）无「切枪/换枪」项；`strings.xml` 里也没有对应文案（检索 `切枪|换枪` 无结果，`枪` 仅命中压枪/枪神等）。PUBG 类游戏里的切枪通过 **普通键（1）+ 组合键 `shiftkey`（4）** 或 **模式切换（18）** 实现 → 结论：复刻时不需要专用控件。

---

## 4. 键值体系

### 4.1 双向关系总览

```
设备上报字节 ──► 包解析器 (hjdevice/packet/*, z1/afi|afl|afq|afz|aki…)
                    └─ 调用 KeyCode.a(deviceCode)  ──►  HjKeyEvent.KMC_*  (内部键值域)
                                                          └─► 配置 JSON 里的 keyCode 字段
```
`KeyCode` = `com.handjoy.utman.hjdevice.i`（反编译文件名 `i.java`，源码注释 `/* compiled from: KeyCode.java */`，`hjdevice/i.java:10`）。

### 4.2 `i.java` 五个方法的语义

| 方法 | 签名 | 语义 | 证据 |
|---|---|---|---|
| `a(int)` | 设备码 → 内部键值 | **主映射表**，`switch` 覆盖 `0..23 / 33..36 / 101..113 / 200..217 / 290..297 / 304..410 / 500..526 / 600..625 / 650..677`（有少量空号，如 350、400、402-403），未命中返回 `KEY_ERROR(-999)` | `i.java:16-493` |
| `f(int)` | 内部键值 → 是否鼠标键 | `25..29`（左右中/滚左右）或 `34..38`（EX1-5）为 true | `i.java:495-500` |
| `b(int)` / `c(int)` | 内部键值 → (字节序号, 位掩码) | **B 表**（Kmax 键位重映射协议）：`b()`=字节号，`c()`=位掩码；未收录时若 `10000<=i<10100` 取 `6`/`i-10000`，否则 `255` | `i.java:502-521` |
| `d(int)` / `e(int)` | 内部键值 → (字节序号, 位掩码) | **A 表**（King1 键位重映射协议）：同上规则 | `i.java:523-530, 544-554` |
| `a(int,int)` / `b(int,int)` | (字节序号, 位掩码) → 内部键值 | 反查 A 表 / B 表；未命中且字节号==6 时返回 `位掩码+10000`（虚拟键域） | `i.java:625-643` |

A 表构建 = `c()`（`i.java:556-589`，29 项，4 字节紧凑键盘位图）；B 表构建 = `d()`（`:591-609`，第 0 字节覆盖 128 个键 + 第 1 字节 8 个修饰键），两者末尾都追加鼠标/滚轮项 `a(SparseArray)`（`:611-623`）。使用方：`z1/aem`（CjzcKmaxKeysetPacket）用 B 表、`z1/ael`（CjzcKing1KeysetPacket）用 A 表——即 **两代手柄的「App 下发键位重映射」协议**，与上行输入解析无关。

### 4.3 主映射表的可验证规律

**主键盘区：设备码 = USB-HID Keyboard usage ID + 300**

| 设备码 | 内部键值 | 键 | 设备码 | 内部键值 | 键 |
|---|---|---|---|---|---|
| 304 | 107 `KMC_A` | A | 320 | 93 `KMC_Q` | Q |
| 305 | 124 `KMC_B` | B | 321 | 96 `KMC_R` | R |
| 309 | 110 `KMC_F` | F | 326 | 94 `KMC_W` | W |
| 329 | 120 `KMC_Z` | Z | 330/339 | 79/88 `KMC_1`/`KMC_0` | 1 / 0 |
| 340 | 118 `KMC_ENTER` | Enter | 341 | 65 `KMC_ESC` | Esc |
| 342 | 91 `KMC_BACK` | Backspace | 343 | 92 `KMC_TAB` | Tab |
| 344 | 134 `KMC_SPACE` | Space | 345/346 | 89/90 | `-` / `=` |
| 358..369 | 66..77 | F1..F12 | 383..399 | 153..168 | 小键盘 |

（逐条见 `i.java:152-341`；HID usage 映射顺序：字母 A-Z 连续 = usage 4-29 → 码 304-329；数字 1-0 = usage 30-39 → 330-339。）

**其余区段**

| 码段 | 内部键值 | 含义 | 证据 |
|---|---|---|---|
| `0..23` | 0..23 | 手柄虚拟键（`KEY_UP=0/LEFT=2/DOWN=1/RIGHT=3/X=6/Y=7/L1=8/L2=9/L3=10/R1=11/R2=12/R3=13/START=14/SELECT=15/LS_UP=16..RS_RIGHT=23`） | `i.java:18-65` + `HjKeyEvent.java:40-81` |
| `33..36` | -1..-4 | `HJFUNCBTN_1..4`（手柄功能键） | `i.java:66-73` + `HjKeyEvent.java:15-18` |
| `101..113` | 24..38 | 鼠标区：`M_FUNC=24/M_LEFT=25/M_RIGHT=26/M_MIDDLE=27/M_WLEFT=28/M_WRIGHT=29/M_A=30/M_B=31/M_X=32/M_Y=33/EX1..EX5=34..38` | `i.java:74-99` + `HjKeyEvent.java:19-70` |
| `200..217` | 47..64 | 小键盘键（`K_UP/DOWN/LEFT/RIGHT`、`K_0..K_9`、`M_SLASH/STAR/MINUS/MUN`、`K_ENTER`） | `i.java:100-135` |
| `290..297` | 131..138 | **8 个修饰键**：LCtrl/LShift/LAlt/LWin/RCtrl/RShift/RAlt/RWin | `i.java:136-151` + `HjKeyEvent.java:131-175` |
| `300..410` | 65..175 | 主键盘区（上文），其中 `404..410` → 169..175（媒体/扩展键） | `i.java:152-357` |
| `500..526` | 手柄键 + `200/201/202/203/204` | 手柄/摇杆键（`KEY_M_*` 组合键、`KEY_K_*`） | `i.java:358-393` |
| `600..625` | 手柄键（另一套映射） | 见 §4.4 | `i.java:394-433` |
| `650..677` | 主键盘子集 | **A 表位图族**的 32 键（`Q/W/E/T/1..6/R`、`A/S/D/F/G/H/…`、修饰键） | `i.java:434-489` |

### 4.4 三套「32 位键位图」族（500 / 600 / 650）

`z1/afl`（NewKeyParser）把 4 字节位图解释成 32 个键，族号由机型决定：

```java
if (deviceType == 2)          base = 600;   // 依次 a(i+600)
else if (type == 4 || 8)      base = 500;   // a(i+500)
else                          base = 650;   // a(i+650)
```
证据：`z1/afl.java:45-53`、`:55-58`（位图取自帧偏移 3..6）。这也是 A 表（`650` 族）只有 29 个有效键的原因。

### 4.5 修饰键（Ctrl/Shift/Alt/Win）如何参与组合

三层机制，互不干扰：

1. **设备侧位图**：B 表把 8 个修饰键放在第 1 字节的 8 个 bit（`i.java:593-600`），上行包解析时按位还原成 `KMC_LEFT_CTRL(131)` 等。
2. **配置侧 `shiftkey`**：`KeyBean.shiftkey != 0` 表示「先按住 `shiftkey` 对应键，再触发本键」，见 §5.7。出厂样本中 `shiftkey` 全为 0（字段缺省）。
3. **游戏侧**：注入的是纯触摸事件，修饰键对游戏无意义——它只影响**引擎内部的键位分组**（同一 `keyCode` 可挂「无修饰」与「有修饰」两套动作，`ActionBuilder.java:350-354`）。

### 4.6 `10000+` 前缀（虚拟键域）

`HjKeyEvent.BASE_STEP = 10000`（`HjKeyEvent.java:14`）。`10000..10099` 是**虚拟/控件类别键**，不是物理键：

| 值 | 常量 | 用途 |
|---|---|---|
| 10001 | `KEY_LS` | 左摇杆控件（`motions[].viewKeyCode`） |
| 10002 | `KEY_RS` | 右摇杆控件 |
| 10003 | `KEY_MOUSE` | 鼠标控件 |
| 10004 | `KEY_TOUCH` | 触摸板（可切摇杆/鼠标） |
| 10005 | `KEY_KEY_CROSS_HANDS` | 手搓十字方向盘 |
| 10006 | `KEY_KEY_CROSS_KEYBORD` | 键盘十字方向盘（出厂样本全用这个） |
| 10007 / 10008 | `KEY_M_WHEEL_UP` / `_DOWN` | 滚轮上/下 |

证据：`HjKeyEvent.java:29-30,49-82,65-66`；控件类别判定在 `drag/b.java:408-515`（`switch(getKey())` 按这些值决定该视图序列化成 `motion`/`mouse`/`direction`/`wheel`）。

反向查表时（`i.b(int,int)`/`i.a(int,int)`）字节号 `6` 即虚拟键字节：`return i2 + 10000`（`i.java:632,642`）；B 表里 `10020 → (7, 0)`（`i.java:622`）是唯一的虚拟位特例。

---

## 5. 运行时映射引擎主循环

### 5.1 总调用链（一次按键 → 一次注入）

```
① BLE/GATT notify（hjdevice 线程，见 01 文档）
   hjdevice/d.java  ──► packet 解析器 z1/afi|afl|afq|afz|aki…
                      └─ KeyCode.a(设备码) → HjKeyEvent 内部键值          hjdevice/i.java:16
   hjdevice/d.java:669  b(int,int,int) 构造 MotionEventArgs
        ↓ Binder/回调
② touchservice/service/DeviceListener.java:34  onKey(HJDevice, KeyEventArgs)
      ├─ :35  mGlobalMouse.a(action,key)   ← 鼠标模式优先拦截（25/12 等）
      └─ :47  deviceOnKey(action, key)
            ├─ :49  air a = mDevice.a(key)        // e.a(int) 取 key 对应的 TouchAction
            ├─ :55  aiu createEvent(action)       // action:1→DOWN, 0→UP（:85-95）
            ├─ :57-61 mDevice.n() 时的普通动作表
            ├─ :63-67 非 n() 时的功能动作表
            ├─ :70  a.b(createEvent)               // ★ 事件入 TouchAction 自己的队列(128)
            └─ :72-73 DirectionAdapter.a(key,action) → e.e(directionPoint)
③ touchservice/service/e.java（DeviceAdapter，线程 16ms 一帧，:131-143、:137 Thread.sleep(16)）
      q() :145-160
        ├─ a(HashMap,now) :172-185   // 先更新方向向量 e(airVar.p())，再 airVar.a(deltaMs)
        ├─ a(mouseAction, now)       // 类型 3/11 的鼠标动作
        └─ ajk/ajd 宏调度 :152
④ z1/air.java
      a(long):40-45   →  x.poll() 取一条事件
      a(aiu):59-70    →  c(aiu) 判定优先级/是否合并 → a(aiu, x()) :88-97
      a(aiu,long):88-97 → ais.a(this.t, type, x, y, time) → this.r.a(ais)   ★ 进入注入器队列
⑤ z1/aiv.java（TouchImitator，线程 1ms 轮询 :103-118）
      e()/g() :120-148  把队列 drain 成「每触点最新状态」
      本地注入：this.l.a() 构造 MotionEvent，k() :72-89 调 aif/ahr
      Socket 注入：d(aisVar) :228-230 → 字符串 "touch 0 1 5 100 200 ..."
⑥ 落地
      本地(root/无障碍)：aif.a(MotionEvent) → 系统注入（z1/aif.java）
      Binder：z1/ahr.java:14-20 → IInputEventCallback.inputMotionEvent()
      Socket：z1/aiw.java:92-102 连 localhost:7890，:130-148 写 ASCII 行
      UDP 心跳：z1/aiq.java:17-33（8888→16730 "TOUCHSERVER_*"）
```

### 5.2 `ActionBuilder.buildKey` 的 switch 跳转表（smali 原文还原）

`a.smali:1489` `packed-switch v0, :pswitch_data_0`，跳转表 `a.smali:1994-2019`（base `0x1`）。jadx 丢失了各分支的局部变量，**以下以 smali 为准**：

| 落盘 type | 跳转目标（smali 行） | 产生 | 备注 |
|---|---|---|---|
| 1, 21 | `:pswitch_d`（1963） | `a$18`（`new a$18(a, aiv, ail(x,y), keyBean, aih, fingerSupport)`） | 带上 `support.fingerSupport` 标志（`a.smali:1499-1520`） |
| 2 | `:pswitch_c`（1959） | `null` | 移动键 |
| 3, 4, 5, 6 | `:pswitch_b`（1877） | `new z1/aib(aiv, ail(x,y), r)` + `b(mobaController)` + `d(0/1)`（`mobaProtect` 或 keyCode∈{202,203} → 0，否则 1） | `a.smali:1900-1957` |
| 7, 22 | `:pswitch_a`（1804） | `a$3`，周期 `1000/freq`（`freq==0→1`，`freq==10→40`） | `a.smali:1804-1830` |
| 8, 9, 20 | `:pswitch_0`（默认） | `null` | |
| 10 | `:pswitch_9`（1730） | `a$2` → `z1/ahx(aiv, e, ail(x,y), ail(endX,endY), downupDelay)` | |
| 11, 13 | `:pswitch_0`（默认） | `null`（改由 `a(ParamsBean, aih)` 构建 `z1/ahz`） | `ActionBuilder.java:200-264` |
| 12 | `:pswitch_8`（1688） | `a$4`（`aib` 子类，`e()` 返回 `aip`）+ `a(speed*1500/100.0)` + `b(mobaController)` | |
| 14 | `:pswitch_7`（1680） | `a$5`（`z1/aia`） | |
| 15 | `:pswitch_6`（1672） | `a$6`（`z1/aia`） | |
| 16 | `:pswitch_5`（1666） | `z1/aht`（`CustomActionBean`） | |
| 17 | `:pswitch_4`（1636） | `a$7` | |
| 18 | `:pswitch_3`（1602） | `z1/aie`（`KeyModeSwitchAction`，`g()` 解析 `switchExtra` 失败则返回 null） | |
| 19 | `:pswitch_2`（1501） | `z1/ahw(aiv, ahq(x,y,周期), ahq(endX,endY,周期))` | |
| 23 | `:pswitch_1`（1495） | `z1/aio`（`macroId`、`runMode==2` 循环） | |

### 5.3 时间基准与节流

| 参数 | 值 | 证据 |
|---|---|---|
| 引擎帧率 | **16ms**（约 60Hz） | `touchservice/service/e.java:137` |
| 注入器轮询 | **1ms** | `z1/aiv.java:107` |
| 单动作事件队列 | 128 | `z1/air.java:14` |
| 注入器命令队列 | 60 | `z1/aiv.java:16` |
| 同时触点上限 | 32（可用 5..31） | `z1/ais.java:12`、`:17`、`:41-43` |
| 最小事件间隔 | 30ms（`x()` 强制 `last+30`） | `z1/air.java:139-143` |
| 惯性/自动抬起阈值 | `aib.l` 默认 200ms；鼠标 100ms；开火 50ms | `aib.java:26,31`、`aih.java:31`、`ahz.java:12` |
| 优先级层级 | 0..10（同点位多动作互斥） | `z1/ahp.java:28-56` |

### 5.4 坐标：5760×3240 虚拟空间

所有点位都存成 **5760×3240** 逻辑坐标（`BaseBean.java:5-6`：`WIDTH_PRECISION=5760`、`HEIGHT_PRECISION=3240`），运行时线性映射到真机像素：

```
px_x = round( vx / 5760.0 * screenWidth )
px_y = round( vy / 3240.0 * screenHeight )
```
证据：`KeyBean.java:465-511`、`DirectionBean.java:180-202`、`MotionBean.java:157-171`、`MouseBean.java:126-148`、`PointBeanPercent.java:14-31`；`screenWidth/Height` 由 `BaseBean.setScreenSize(W,H)` 注入，唯一调用点在 `mvp/presenter/c.java:114`（`aai.d(c,true)`/`aai.c(c,true)` = `Display.getRealSize`）。

半径类字段（方向盘 `radius`、控件 `r`）走另一套：`r_px = r * 3240 / min(W,H)`（`BaseBean.java:59-62`）——即半径只按**短边**缩放，保证圆形不变形。

### 5.5 鼠标移动 → 视角滑动（灵敏度公式）

鼠标在游戏里被模拟成「按住屏幕中央，然后拖动」：

```
speedNum   = MouseBean.getSpeed() = (moveSpeed ?: 32) / 5 + 1        // 出厂样本恒为 7
maxSpeed   = speedNum / 30.0                                          // aih.java:27-31
加速度     = 50000 (aii 默认, aii.java:14-21)
触点坐标   = mouse.center + Σ(设备鼠标位移 Δ) × maxSpeed              // 见下推导
```
推导链：
* 设备鼠标位移累加到 `DeviceAdapter.j`（`e.java:243-245 d(ail)` 累加，`:187-213` 按动作类型取用），动作类型 3（鼠标）读到 `k()`。
* `aih.b(long)`：`ahy = new ahy(j()).a(l())`，`j()` = 输入位移，`l()` = `aii.b`（= maxSpeed）→ **位移乘以 maxSpeed**（`aih.java:100-107`、`aib.java:171-173`）。
* `air.a(aiu,j)`：`point = this.s.a(delta)`，`this.s` = 控件基点（鼠标圆心），即最终触点 = 圆心 + 缩放后位移（`air.java:88-97`）。

辅助规则：
* 鼠标停住超过 **200ms**（`aih.f()` 的 `this.d > 200`）→ 自动 `UP`，即「松手」（`aih.java:73-86`）。
* 慢速键（`slowKeycode`）：按下时把 `maxSpeed` 改为 `speed * slowRate`（`ActionBuilder.java:167-195`）。
* 边界：`radius == -1` 时用**屏幕边界**代替圆形边界判定，越界即抬起（`aih.java:110-119`）。

### 5.6 摇杆 / 方向盘 → 持续按压 + 位移

```
输入：W/S/A/D（direction.up/down/left/right）→ DirectionAdapter 里 ±1 向量
      ↓
方向向量 magnitude = 200（斜向再 × 1/√2）                     f.java:38-55
      ↓ 目标位移 = 方向向量 × (r / 200)  ⇒ 正好等于半径 r          aib.java:112-121
速度积分（每帧 dt ms）：                                        aii.java:44-53
      v += acceleration * dt / 1000        (px/s² → px/s，上限 maxSpeed)
      step = v * dt / 1000                 (px)
      cur → cur + normalize(target-cur) * min(step, 剩余距离)     aii.java:28-42
      ↓ 每次位置变化注入 MOVE@(圆心 + cur)                          aib.java:56-78
释放条件：|cur - 圆心| > r  或  输入归零 + 惯性超时               aib.java:80-89, 74
```
参数来源（**三处默认值不同，别混用**）：
* **方向盘**（`ParamsBean.direction`，走 6 参 `aij` 构造）：`v_max` = `direction.maxSpeed`，0 → **10000** px/s；`accel` = `direction.acceleration`，0 → **10000** px/s²（`ActionBuilder.java:111`，`VUserHandle.FIRST_SHARED_APPLICATION_GID`=10000）
* **摇杆**（`motions[]`，走 3 参 `aij` 构造 → `aij.a(z)` 内置默认）：`v_max` = **1600**（游戏为 pubgmhd/sgame 时 **18000**）、`accel` = **9000**（`aij.java:16-25,40-51`）
* **摇杆且 `motion.type==2`**：改走 `aic`，`v_max` 被覆盖为 `speed*1500/100`，策略换成 `aip`（`ActionBuilder.java:303-304`、`aic.java:10-22`）
* **type 12（视觉）**：`a$4.e()` 返回 `aip`，即 `v = 方向向量 × maxSpeed / 200` 的速度直给（`aip.java:14-30`）
* 静步/加速/锁定键通过 `ahv`（方向适配器包装）改速度系数实现（`ActionBuilder.java:114-152`）

### 5.7 组合键（`shiftkey`）的双表机制

`ActionBuilder` 把动作注册进 `DeviceAdapter` 的两张表，`DeviceListener` 按当前模式选表：

| 表 | 注册条件 | 读取位置 |
|---|---|---|
| `d`（普通/功能表） | `shiftkey == 0` → `e.a(keyCode, action)`；`shiftkey != 0` → `e.b(keyCode, action)` | `ActionBuilder.java:350-354` |
| `e`（功能表） | 同上 | `DeviceListener.java:57-67`：`mDevice.n()` 真时读功能表，否则读普通表 |

`mDevice.n()` 由 `e.a(boolean)` 设置（`e.java:263-265`），进入 Function 模式的时机在引擎外部（`未确认`：检索 `setFunctionMode`/`a(true)` 调用点，未找到明确的用户入口，可能与手柄物理「Fn 键」组合相关）。复刻时建议：**同 keyCode 双动作表 + 一个可切换开关**即可等价实现。

### 5.8 宏（`macro_touch.d`）的时序生成

文件：`/sdcard/utman/touchdata/<pkg>/macro/macro_touch.d`（`z1/aio.java:30`、`MacroManagerUtman.java:350`）。结构 = **JSON 数组**，元素 `MacroUtmanBean`（`MacroUtmanBean.java:12-19`）；读写用同一个 Gson（`MacroManagerUtman.java:379-400`：先整文件读出数组，替换同 `id` 的元素再整体写回）。

> 下面片段是**按字段定义构造的示意值**（非真实文件原文，仓库里没有 `macro_touch.d` 样本），字段名与类型取自 `MacroUtmanBean.java:14-19` 与 `MacroKeyBean.java:8-19`：

```json
[ {"id":1,"name":"压枪","isOffical":true,"runMode":1,"selected":false,
   "actions":[ {"id":1,"type":101,"startX":1200,"startY":900,"endX":0,"endY":0,
                "delay":0,"duration":15,"slideDuration":90,"startDuration":0,"endDuration":0,
                "cancelRepeat":false} ]} ]
```
* `type=101`（`TYPE_MACRO_CLICK`）：单点按下-抬起，`duration`（默认 15ms）为按压时长。
* `type=102`（`TYPE_MACRO_SLIDE`）：滑动，`startDuration`→`slideDuration`（默认 90ms）→`endDuration`。
* `cancelRepeat`：`runMode==1`（单次）时被过滤掉（`aio.java:45`）。

**编译成扁平时间轴**（`aio.java:40-65`）：

| 事件 | action 值 | deltime |
|---|---|---|
| 按下 `DOWN(startX,startY)` | 0 | `t += 前一条 + delay` |
| 抬起 `UP(...)` | 1 | `t += duration` |
| 移动起点 `MOVE(start)` | 2 + `moveFlag=1` | `t += startDuration`（带 `vx=(endX-startX)/slideDuration`、`vy`） |
| 移动终点 `MOVE(end)` | 2 | `t += slideDuration` |
| 结束 `UP(end)` | 1 | `t += endDuration` |

**播放**（`aio.java:112-147`）：每帧比较 `now - t0` 与 `deltime`，到点就调 `this.r.a(ais.a(...))` 直接进注入器；`moveFlag==1` 的条目按 `vx*(now-deltime)` 逐帧插值（`:131-133`），实现"匀速拖动"。

另有 **手势录制宏**（type=16 → `CustomActionBean`，`CustomActionBean.java:12-16`）：

```json
{"actions":[{"id":0,"x":100,"y":200,"action":0,"deltime":0,"endflag":0}],"playSpeed":1.0,"time":0}
```
`action`：0=DOWN、1=UP、2=MOVE；`endflag==1` 表示宏结束；`playSpeed` 全局倍速（`z1/aht.java:91-118`、`:35-50`）。

### 5.9 注入实现（四种通路）

| 通路 | 类 | 说明 | 证据 |
|---|---|---|---|
| 本地 MotionEvent（root/自注入） | `z1/aiv` + `z1/aif` | `aiv$1.a()` 用 `MotionEvent.obtain(...)` 造多指事件，`aif` 直接注入 | `z1/aiv.java:240-253`；`z1/aif.java:1-30` |
| Binder 回调 | `z1/ahr` | `IInputEventCallback.inputMotionEvent(motionEvent)`（由双开/伴生进程注入） | `z1/ahr.java:14-20`；`TouchService.java:205-213` |
| Socket ASCII | `z1/aiw` | 连 `127.0.0.1:7890`，逐行写 `"0|sendevent ..."` / `"KeepAlive?"`，读回 `"new"` 判定服务版本 | `z1/aiw.java:92-102,112-148` |
| UDP 握手 | `z1/aiq` | 绑 8888 → 向 16730 发 `TOUCHSERVER_CONNECTED/DISCONNECTED` | `z1/aiq.java:17-33` |

多指事件构造细节（复刻注入时可直接照搬）：`PointerProperties.id = 触点 id`、`toolType=1`、`pressure=0.68`、`size=0.6`、`action = (index<<8)|5(DOWN)/6(UP)`（`z1/aiv.java:270-320`）。

---

## 6. 保存 / 加载 / 版本 / 分辨率

### 6.1 `default.v` 到底是什么

**内容 = 两行文本：第 1 行「数据版本号（纯十进制整数）」，第 2 行「数据文件名」**。因此长度恒为 11~12 字节：

| 样本 | 字节 | 解析 |
|---|---|---|
| `com.tencent.tmgp.pubgm/default.v` | `39 0A 64 65 66 61 75 6C 74 2E 64` | `"9\ndefault.d"` |
| `com.netease.hyxd/default.v` | 同构 | `"7\ndefault.d"` |
| `com.tencent.ig/default.v` | `31 30 0A …` | `"10\ndefault.d"` |
| `com.tencent.tmgp.cf/default.v` | `31 35 0A …` | `"15\ndefault.d"` |

**读取逻辑（云端更新流程）**（`z1/ajl.java:91-245`）：
1. 下载 `…/<pkg>/default.v?v=<ts>` 与 `…/<pkg>/default.d?v=<ts>`（`:93-94`）。
2. 本地已有 `default.v` 时，比较**第 1 行整数**：远端 > 本地 才更新（`:118-122`）。
3. 先写 `*.tmp` 再原子改名替换；校验失败/改名失败则把该 pkg 记为失败（`:123-163`）。
4. 本地没有文件 → 直接落地（`:209-232`）；远端文件不存在 → 记失败（`:235-244`）。
5. **只有 `.v` 第 2 行给出的文件名被当作数据文件**（样本恒为 `default.d`）→ 该字段是「文件名指针」，为将来换名预留。
6. TV 变体用 `t.v` / `t.d`（`:95-101`）。

> 「3/16:9/官方预设」里的 `3` **不是版本号**，是手柄型号；版本号只在 `.v` 第一行。二者无关，见下。

### 6.2 本地加载与选择

```
TouchConfigFile.loadConfig(ctx, pkg, cb)                       beans/TouchConfigFile.java:37-46
  └─ new drag.b(ctx,false).a(cb).a(pkg, "", deviceType)         （deviceType = HJDevice.getDeviceType()）
       └─ drag/b.java:145-204  b(pkg, lastTitle, deviceType)
            ① aky.a(ctx,pkg)  ── 读 default.d，按 ratio 过滤       aky.java:106-122
            ② aky.b(pkg,true) ── 读 custom.d（全部）              aky.java:50-54
            ③ lastTitle 为空时读 last.txt 取上次标题              aky.java:189-191
            ④ 依次尝试：default+精确(device,title) → custom+精确 → default+仅device → custom+仅device
               （device 还做「同族」放宽：0/2 一族、1/3 一族）      b.java:156-198
            ⑤ 全都不中 → 上报异常埋点并返回空 ParamsFileBean     b.java:202-203
       └─ 解析 JSON：new Gson().fromJson(params, ParamsBean.class) b.java:211
```

* 宽高比匹配：`ratio <= 1.9 → "16:9"`；`>= 2.1 → "19.5:9"`；否则 `"18:9"`（`aky.java:124-129`，注意三元表达式有冗余分支，效果如上）。**若无匹配行则回退返回全部行**（`aky.java:121`）。
* 刘海适配：对 x 落在左 1/3 / 右 1/3 的控件，按刘海宽度整体内缩（`x < W/3 → +inset`，`x > 2W/3 → -inset`），仅对 `ald.a(pkg)` 命中名单的游戏或 pubgmhd/sgame 生效（`aky.java:56-104,114`）。
* 保存：`b.a(...)` → Gson 序列化 `ParamsBean` → `ParamsFileBean{device,title,params}` → 追加/替换进 `custom.d`（`b.java:223-277`、`aky.java:193-206`）；同时把标题写进 `last.txt`（`aky.java:181-183`）。
* **注意**：`default.d` 由云端覆盖，用户改动一律落 `custom.d`（`aky.java:43-48`：`custom.d` 存在时不再写 `default.d`）。

### 6.3 云端下发结构

| 项 | 值 | 证据 |
|---|---|---|
| 预设静态基址 | `http://mapdata.ku-lo.com/utman/downloads`（dev）/ `http://static-inter.ku-lo.com/touchdata/android`（其他） | `z1/zs.java:79-84,103-108` |
| 目录形态 | `<base>/<游戏包名>/default.v`、`<base>/<游戏包名>/default.d` | `z1/ajl.java:93-94` |
| API 基址 | `http://api.ku-lo.com/` / `http://api-inter.ku-lo.com/` | `zs.java:61-66` |
| 上传（用户方案回传 OSS） | 请求 token → `bucket/dirName` 上传 `custom.d`（`KeysMapUploadOssTokenBean`） | `drag/b.java:293-362` |
| 只有 dev 版上传 | `zs.g == zs.a.a` 才上传 | `drag/b.java:293` |

### 6.4 存储位置总表

| 路径 | 内容 | 证据 |
|---|---|---|
| `/sdcard/utman/touchdata/<pkg>/default.d` | 云端预设（可被覆盖） | `aky.java:21-28`、`zs.java:27` |
| `/sdcard/utman/touchdata/<pkg>/default.v` | 版本号 + 文件名 | `ajl.java:98,103` |
| `/sdcard/utman/touchdata/<pkg>/custom.d` | 用户预设 | `aky.java:25` |
| `/sdcard/utman/touchdata/<pkg>/last.txt` | 上次使用的方案标题 | `aky.java:181-191` |
| `/sdcard/utman/touchdata/<pkg>/hjconfig.d` | AES 压枪数据 | `aky.java:31` |
| `/sdcard/utman/touchdata/<pkg>/macro/macro_touch.d` | 按键宏 | `aio.java:30` |
| `/sdcard/utman/{cache,config,downloads,firmware}/` | 缓存/固件 | `zs.java:28-34` |

> 无 SQLite 存储键位方案；唯一数据库（`com.handjoy.utman.db`）用于 App 信息/固件信息。`ParamsFileBean` 只是纯文本 bean（`ParamsFileBean.java:11-31`）。

---

## 7. 鸿蒙复刻：可直接复用 vs 必须重写

### 7.1 可直接复用（0 改动）

| 资产 | 复用方式 |
|---|---|
| **配置 JSON schema**（§2） | 字段名/语义/取值域 1:1 照搬；Gson 语义用 `@ohos` 的手写 mapper 或 JSON.parse + 默认值兜底 |
| **`.d` / `.v` / `hjconfig.d` / `macro_touch.d` 文件格式** | 纯文本，照抄解析器即可直接加载出厂 35 个游戏的预设 |
| **键值表 `i.java` 的 `switch`**（§4） | 直接翻译成 `Map<int,int>`（`a(int)` 的 600+ case 逐条搬运），这是最容易出错也最容易搬的部分 |
| **5760×3240 虚拟坐标系 + 换算公式**（§5.4） | 纯数学 |
| **灵敏度公式**（§5.5/§5.6） | 纯数学，含 `(moveSpeed||32)/5+1` 这个「忽略 speed 字段」的坑 |
| **AES 压枪数据解密**（密钥 `123456789handjoy`） | `@ohos.security.cryptoFramework` 可直接解密 |
| **文件目录布局** | 保持 `utman/touchdata/<pkg>/…` 便于把安卓端配置直接搬到鸿蒙设备 |

### 7.2 必须重写

| 安卓实现 | 鸿蒙替代 | 风险 |
|---|---|---|
| 悬浮窗 + 拖拽编辑器（`DragViewContainer` 112KB、`DragViewItem`/`DragView` 等 ~40 个 View 类） | ArkUI `Window`/`overlay` + 自绘 | 工作量大，但纯 UI |
| **触摸注入**（`MotionEvent.obtain` + `aif`/`ahr`/socket/UDP，§5.9） | HarmonyOS **无 `MotionEvent` 注入 API**；只能走「无障碍服务模拟点击（`@ohos.accessibility`）」或外部 HDC/自研 socket 服务 | **最高风险，未确认可行性**：检索 `re/android/jadx/sources` 无鸿蒙等价实现可参考；建议先做「外部 socket 注入服务」的 PoC |
| 多指触摸合成（32 触点、`(index<<8)|5/6`） | 取决于注入通路能力；无障碍通常只支持单点手势 → 方向盘/多指组合键会退化 | 高 |
| 进程/游戏前台检测（`FgPkgAssitDetectService`、`ProcessPollingService`、`VirtualApp` 双开 `com.lody.virtual`） | 鸿蒙 `bundleManager` 可查前台应用（权限受限） | 中 |
| 手柄按键上行（BLE GATT + 包解析 `hjdevice/*`、`z1/afi|afl|…`） | `@ohos.bluetooth.ble` 可复刻（见 `01-ble-protocol.md`） | 中 |
| 手柄侧键位重映射下发（A 表/B 表协议，§4.2） | 同上，按 `.d` 里的 `keyCode` 反查 A/B 表下发（`i.java:625-643`） | 中 |
| ROOT/ADB/无障碍权限申请、`Shizuku` 式方案 | 鸿蒙权限模型不同，需重设计 | 高 |
| 云同步（OSS + 自有 API） | HTTP 请求可复刻 | 低 |

### 7.3 建议的复刻分层

1. **数据层（1:1）**：`ParamsBean` 等价结构 + `.d/.v` 解析 + 键值表。
2. **引擎层（1:1）**：`TouchAction` 状态机（`air`/`aib`/`aij`/`ahq`/`ahx`/`ahz`…）+ 16ms 帧循环 + 5760×3240 → 像素换算 + 灵敏度公式。这一层与平台无关，可先用纯逻辑单测覆盖（给定事件序列 → 断言触摸序列与时间戳）。
3. **注入层（重写）**：先抽象成 `TouchSink { down(id,x,y); move(id,x,y); up(id,x,y) }`，再用鸿蒙可用通路实现（PoC 优先级最高）。
4. **UI 层（重写）**：悬浮编辑 + 配置面板（27 类参数面板可先只做最低可用的 1/10/13/方向/鼠标 5 种，覆盖出厂预设 100%）。

---

## 8. 未确认清单（附检索范围）

| 项 | 状态 | 已检索范围 |
|---|---|---|
| `MotionBean.attribute.type` 的取值含义（面板 300/301/302 分别写 3/2/4） | 只有 `type==2` 有显式运行分支；3/4 的含义未在代码中体现 | `ActionBuilder.java:275-279`、`DragViewConfigMotion{Fps,Eye,Keyboard,Normal}.java` 的 `setType`、`strings.xml` 的 `TIP_OF_MOTION_*` |
| `KeyAttribute.globalctrl` 的 1/2/3/4 分别做什么 | 只确认与全局鼠标开关相关 | `a$18.smali`（`t()` 约 `:501-512`、`c()` 约 `:518-526`）、`ActionBuilder.java:414-427` |
| `mobaController` 1..6 的语义 | 6 个枚举值有 UI，但无字面含义表 | `DragViewConfigKeyMoba.java:217-286`、`KeyBean.java:58` |
| `mDevice.n()`（Function 模式）的用户入口 | 只找到读取点，未找到设置点的业务入口 | `e.java:259-265`、`DeviceListener.java:47-74` |
| `KeyAttribute.func` / `interrupt` / `macroFile` 字段的实际使用 | 字段存在，全仓无写入调用 | `KeyBean.java:54,56,57`、全仓 `setFunc(`/`setInterrupt(` 无匹配 |
| 鸿蒙侧触摸注入可行性 | 本文未验证；安卓侧证据不能外推 | 需独立 PoC（`@ohos.accessibility` / 外部 socket 服务） |
| `prodir` / `mousedir` 的写入路径 | 模型与 UI 都有，出厂样本未用 | `ParamsBean.java:18-19`、`DragViewContainer.java:1259-1263`、`HjKeysPromptView.java:390-394` |
| `setType(1004)` / `setType(1005)` 两个哨兵 | 出现在重置/鼠标开关面板，运行时不识别 | `DragViewConfigKeyMaps.java`、`DragViewConfigKeyToggle.java` |

---

## 附录 A：`KeyBean.type` → 动作类 → 行为 速查

| type | 动作类（`z1.*` / 匿名） | 一句话行为 |
|---|---|---|
| 1, 21 | `a$18` | 单点按下/抬起 + 压枪/全局开关副作用 |
| 2 | 无 | 移动键（编辑态标记，运行期由方向盘/摇杆移动） |
| 3, 4, 5, 6 | `aib` | 单点（可选惯性滑出 `r`） |
| 7, 22 | `a$3` → `ahq` | 定频连点（`1000/freq` ms） |
| 8 | 无 | 分身触点集合（`points[]`，纯绘制/编辑数据） |
| 9 | 无 | 死常量，无面板写入 |
| 10 | `a$2` → `ahx` | 两点弹窗：按下点 → 延迟 `downupDelay` → 抬起点 |
| 11 | `ahz`（+`ahu` 延迟） | 在自身位置按下，跟随鼠标位移拖动；同时抑制鼠标视角 |
| 12 | `a$4` → `aib`+`aip` | 视角滑动（速度直给 `speed*15` px/s） |
| 13 | `ahz`（`r→-2`） | 同 11，但不因越界自动释放（吃鸡「小眼睛」） |
| 14 | `a$5` → `aia` | 重置全部触摸与映射 |
| 15 | `a$6` → `aia` | 全局鼠标开关 |
| 16 | `aht` | 手势录制宏回放 |
| 17 | `a$7` | 按下后 20ms 自动抬起 |
| 18 | `aie` | 循环切换另一键的 type |
| 19 | `ahw`(2×`ahq`) | 两点各自定频连点 |
| 20 | 无 | 辅助射击（压枪）标记键 |
| 23 | `aio` | `macro_touch.d` 按键宏回放 |

## 附录 B：关键证据索引

| 主题 | 文件:行 |
|---|---|
| 数据模型 | `touchservice/entity/{ParamsBean,KeyBean,DirectionBean,MotionBean,MouseBean,MouseWheelBean,ParamsFileBean,PointBeanPercent,BaseBean,GunConfig,SupportConfig,MacroKeyBean,MacroUtmanBean,CustomActionBean,PointActionBean,GlobalConfigBean}.java` |
| 控件类型常量 | `touchservice/entity/KeyBean.java:9-31` |
| 类型→动作编译 | `touchservice/service/a.java:367-462` + `smali/com/handjoy/utman/touchservice/service/a.smali:1489-2019` |
| 类型中文名 | `z1/acj.java:226-325`、`re/android/apktool/res/values/strings.xml`（`DOC_OF_*`/`TIP_*`） |
| 键值表 | `hjdevice/i.java:16-643`、`beans/HjKeyEvent.java:4-190` |
| 上位解析器 | `z1/afl.java`（32 位键位图）、`z1/afi.java`（0xD7 键盘帧）、`hjdevice/d.java:669` |
| 主循环 | `touchservice/service/{DeviceListener,e,f,h,a}.java`、`z1/{air,aib,aij,ahq,ahx,ahz,aiv}.java` |
| 文件 IO/加载 | `z1/aky.java`、`drag/b.java:127-311,385-677`、`z1/ajl.java:91-245`、`z1/zs.java` |
| 出厂样本 | `re/android/apk/assets/touchdata/*/default.d`、`default.v` |
