# 逍遥模式（映射写入外设）协议规格

> 目标：把「按键 → 屏幕触点/摇杆/视角」的映射**写进键盘芯片**，之后脱离 App 也能玩。
> 当前基准 APK：`apps/android/zhiwan_1.30.3.3326.apk`（`1.30.3.3326_204c3bc`，对应 `z1/aae.java` `V2XiaoyaoStrategy`、`z1/yv.java` `ConfigWriteParams`、`z1/zb.java` `HeaderConverter`、`z1/yz.java`、`z1/zc.java`、`z1/zd.java`、`z1/ze.java`、`z1/yw.java`/`yx.java`、`hjdevice/n.java`；完整新旧类名映射与 K5/K6/D4 差异见 [docs/28-apk-1.30.3.3326-diff.md](28-apk-1.30.3.3326-diff.md)）。
> 下文保留初版 `1.30.2.1839` 类名/行号作历史核对记录；经 2026-12-17 对比验证，**BLE 设备（K3/D3/D4/Tmax）在 `1.30.3.3326` 中的逍遥编码与通道完全一致**。
> 文档日期：2026-12-12（2026-12-17 升级基准核验）。`re/android/jadx/sources/` 下可逐行复核。

---

## 0. 一页速览

| 项 | 结论 |
|---|---|
| 适用设备 | **仅 V2 协议**，且型号属于 `HJ K3 / HJ D3 / HJ D4 / HJ tmax`（`a.java#e` 判定）；K3 命中 |
| 专用服务 | `0000 2000-E619-419B-BC43-821E71A409B8`（**不是** Nordic DFU） |
| 写主通道 | `0x2102`（存在时）；尾包 `0x2011` |
| 降级通道 | 无 `0x2102` 时：逐块写 `0x2002 / 0x2003 / 0x2004 / 0x2005 / 0x2102 / 0x2103 / 0x2100`（`adl.B` 列表），块大小 70 |
| 宏通道 | `0x2100`（头 `[-1,len,chunks,macroIndex]`） |
| 回读 | 读 `0x2102`（A）/ `0x2103`（M）—— **直接读，不写 `0x2001`**（见未确认项 #17 更正） |
| 剩余空间 | 读 `0x2006`（**2 字节有符号小端 SINT16**，`agh.java:15` 的 `getIntValue(34, 0)`）—— **原版从不主动读取**，见未确认项 #14 |
| 压枪 | 当前档 `0x2010`（1B），参数 `0x2011`（4B）；**仅 V2 且型号 type∈{3,6}** 可写 0x2011（`DeviceInfoActivity.java:577-584`、`d.java:293-311`） |
| 单次上限 | **291 字节**（`adl.a(abw,...)`）；宏 250 字节 |
| 分块 | 块大小 **16**（有 0x2102）/ **70**（降级）；逐块等 GATT 写响应，间隔 50ms，超时 5s |
| 槽位 | A=1、M=2（原版 `acv` 固定传 1；回读广播 `EXTRA_NO_` 为 1/2） |

---

## 1. GATT 通道表

| UUID | 代码字段 | 语义 | 证据 |
|---|---|---|---|
| `…2000…` | `g.o` | 配置服务 | `g.java:22` |
| `…2001…` | `g.p` = `adl.l` | 模式触发（`adl.d(i)` 写 1B）；原版仅 `abt.d()`→`adl.d(0)` 写字节 0（setAutoMode），**不用于回读选槽/写槽位** | `g.java:23`、`adl.java:110-112`、`abt.java:82-86`、`mvp/presenter/a.java:289-292` |
| `…2002…` | `g.q` = `adl.m` | 降级块通道；回读 A（无 0x2102 时） | `g.java:24`、`adl.java:43,116` |
| `…2003…` | `g.r` = `adl.n` | 降级块通道；回读 M（无 0x2103 时） | `g.java:25`、`adl.java:44,118` |
| `…2004…` | `g.s` = `adl.o` | 降级块通道 | `g.java:26` |
| `…2005…` | `g.t` = `adl.p` | 降级块通道 | `g.java:27` |
| `…2006…` | `g.u` → `agh` | 剩余空间（`agh.java:15`：`getIntValue(34, 0)` = **SINT16，2 字节有符号小端**） | `g.java:28`、`agh.java:15` |
| `…2010…` | `g.x` → `agb` | 当前压枪档 | `g.java:31`、`agb.java` |
| `…2011…` | `g.y` = `adl.t`；→ `agc` | **写尾包**（映射写入必写）+ 压枪参数（4B，**仅 V2 且 type∈{3,6} 可写**） | `g.java:32`、`adl.java:206-209`、`agc.java`、`DeviceInfoActivity.java:571-584`、`d.java:293-311` |
| `…2100…` | `g.z` = `adl.v` | **宏/原始写入**（头 `[-1,len,chunks,idx]`） | `g.java:33`、`adl.java:144` |
| `…2102…` | `g.v` = `adl.q` | **映射写主通道**；回读 A | `g.java:29`、`adl.java:184` |
| `…2103…` | `g.w` = `adl.r` | 回读 M | `g.java:30`、`adl.java:118` |

---

## 2. 写入时序

### 2.1 映射（主通道 `0x2102` 存在时）

```
块大小 A = 16
块数 w = floor((len-1)/A) + 1
① 写 0x2102：[FF, (w*A) & 0xFF, w & 0xFF]            ← 3 字节
② 循环 i=0..w-1：
     写 0x2102：[EF, i, blob[i*16 .. i*16+15]]        ← 18 字节，末块补 0
     等待写响应 status == 0（源码队列+5000ms 超时）
     sleep 50ms
③ 写 0x2011：[support0..3]（4 字节，通常全 0；type20 按键存在时来自 KeyAttribute.support1..4）
```
证据：`adl.java:179-213`、`:240-256`、`abw.java:100-105`。

### 2.2 降级（无 `0x2102`）

```
块大小 A = 70
for i in 0..w-1：写 adl.B[i] = [0x2002, 0x2003, 0x2004, 0x2005, 0x2102, 0x2103, 0x2100][i]
                数据为该块原始字节（无 EF 前缀）
                sleep 100ms，等写响应
```
证据：`adl.java:215-238`。

### 2.3 宏（`0x2100`）

```
头：[FF, 实际字节数, 块数, macroIndex]      ← 4 字节；注意长度用的是**实际长度**（不是 块数*A）
块：走与映射相同的 `a(byte[],int)`（adl.java:240-256）：
    · 存在 0x2102（v3 服务）→ 块大小 16，块头 [EF, 序号]
    · 否则                   → 块大小 70，无块头
每块等写响应，间隔 50ms
```
证据：`adl.java:129-166`（头与循环）、`adl.java:240-256`（块构造，含 `this.q != null` 分支）、`abx.java:38-50`。

> ⚠️ 早期实现漏了「v3 服务下宏块也要 `[EF, 序号]` 头」这一条，已在 v2.1 修正（宏写入与映射写入共用同一分块规则）。

---

## 3. 数据包结构

```
偏移  长度   含义
0     2     0x0102（小端 258，版本/魔数）
2     1     0x02
3     1     `abw.a()` 由调用方传入的值（**不是槽位号**，见下方更正）
4     1     0x02
5     1     gameId（0..255，来自本地 app_info.game_id）
6     32    ASCII "description" + 0x00 填充（固定占位，设备存标题无意义）
38    1     记录数（direction/mouse/motions/keys 各自 abz 计数之和）
39    2     指令流总长度（小端 u16）
41    N     指令流
```
证据：`acc.java:17-31`（包头 38 字节）、`abw.java:44-105`（打包顺序与计数）。

> **更正（2026-12-13，真机验证）**：本节初版把偏移 3 标注为「槽位：1=A / 2=M」，**该结论不正确**。
> 证据：`acv.java:276-278` 把调用方传入的任意整数写进该字节（`acv.java:292` 无参时默认 1），
> `abu.java:36` 另一路径写死 `0`；而「写到 A 还是 M」在原版**没有选槽动作**——写入恒定走 `0x2102`（A 空间，
> `adl.java:168-213`；`0x2001` 仅在 setAutoMode 时被写字节 0，见未确认项 #17），与包头该字节无关。真机回读该字节为 `00`，属正常值。
> 同理，偏移 5 的 gameId 真机回读为 `00`，因为原版 gameId 来自云端题库（`abt.java:101`），
> 存进键盘时即为 0，**无法从回读包反推游戏编号**。详见 [12-realdevice-verification.md](12-realdevice-verification.md) §5.3。

> 校验：`abw.d()` 用 `aej(300)` 容器，先写包头，再写 1 字节计数、2 字节长度，最后追加指令流。

---

## 4. 指令流 opcode 表

opcode 直接复用 `HjKeyEvent.KMC_*` 常量值（源码如此，不是我们编的）：

| op | 常量 | 参数布局 | 含义 | 证据 |
|---|---|---|---|---|
| 128 | （字面量） | `[key][x u16][y u16]` | 键盘键→触点（upmouse=0） | `acd.java:159-162` |
| 129 | `KMC_QUESTION_MARK` | 子命令 `1/0` + … | **鼠标/触点命令族**（见 §5.1） | `acd.java:74-127`、`acf.java:16-27` |
| 130 | `KMC_RIGHT_SHIFT` | 前缀/后缀 | 摇杆 1（motionId=1）或 type20 switchKey 后缀 | `ace.java:20-38`、`acd.java:120-126` |
| 131 | `KMC_LEFT_CTRL` | `[up][right][down][left][2][x][y][r]` | **方向盘/十字键** | `aca.java:18-33` |
| 132 | `KMC_LIFT_WIN` | `[key]` | 修饰键前缀（走路/锁跑/切换键） | `aca.java:30-33`、`ace.java:30-34` |
| 133 | `KMC_LEFT_ALT` | `[key][131][x][y]` | type13 吃鸡视角 | `acd.java:174-179` |
| 134 | `KMC_SPACE` | `[x][y][r]` | 摇杆 2（motionId≠1） | `ace.java:20-27` |
| 135 | `KMC_RIGHT_ALT` | `[key][mobaCtl][0][x][y][r]` | type3 MOBA | `acd.java:214-222` |
| 136 | `KMC_RIGHT_WIN` | `[key][macroIndex]` | type23 宏引用 | `acd.java:209-213` |
| 144 | `KMC_PRINT_SCREEN` | 同 128 | type1 且 upmouse=1 | `acd.java:159` |
| 160 | `KMC_NUM_9` | 同 128 | type1 且 upmouse=2 | `acd.java:159` |
| 176 | （字面量） | `[key][x][y]` | 键盘键按下/一键两击（upmouse=0） | `acd.java:164-184` |
| 177 | （字面量） | `[key][x][y]` | upmouse≠0 的按下点击 | `acd.java:180-184,197-206` |
| 192 | （字面量） | `[key][freqByte][x][y]` | 键盘键连击 | `acd.java:187-193` |
| 224-231 | 修饰键 KMC | `[usage]` | 键盘修饰键映射 | `k.java:28-35` |
| 1-16 | 特殊键 | `[code]` | 鼠标/手柄键映射 | `k.java:36-57` |

---

## 5. 各控件编码

### 5.1 鼠标类按键（`k.b(keyCode) != 0`，即 keyCode ∈ {25,26,34,35,36,37,38}）

`k.b()` 返回鼠标序号：25→1、26→2、34→4、35→5、36→6、37→7、38→8（`acd.java:27-49`）。

| KeyBean.type | 输出 |
|---|---|
| 1 普通点击 | `[129][1][b][upmouse?2:0][x][y]` |
| 10 一键两击 | `[129][1][b][2][x1][y1]` + `[129][1][b][2][x2][y2]` |
| 17 按下点击 | `[129][1][b][2][x][y]` |
| 20 辅助射击 | `[129][1][b][(supportRepeat ? 3,[(10-freq)*2] : 16)][x][y]`，若 `switchKey>0` 且固件 ≥ (8,1,git777)：`[129][1][b_switch][132]` 或 `[132][b_switch][132]` |
| 7 连击 | `[129][1][b][3][freqByte][x][y]`，记录数 +1 |
| 8 分身触点 | 每个点：`[129][1][b][2][x][y]` |

### 5.2 键盘/手柄类按键（`b == 0`）

| type | 输出 |
|---|---|
| 1 | `[upmouse==0 ? 128 : upmouse==1 ? 144 : 160][key][x][y]` |
| 10 | `[176][key][x1][y1]` + `[176][key][x2][y2]` |
| 13 | `[133][key][131][x][y]` |
| 17 | `[upmouse!=0 ? 177 : 176][key][x][y]` |
| 23 宏 | `[136][key][macroIndex]`（macroIndex 来自 `acd.a` 映射表，最多 5 个宏） |
| 3 MOBA | `[135][key][mobaController==1 ? 1 : 0][0][x][y][r]` |
| 7 连击 | `[192][key][freqByte][x][y]`，记录数 +1 |
| 8 分身 | 每点：`[upmouse!=0 ? 177 : 176][key][x][y]` |
| 20 | 同鼠标分支的 supportRepeat 前缀（`[132][key][130]` 等） |

### 5.3 方向/十字键（`aca.java`）

```
[131][upKey][rightKey][downKey][leftKey][2][x u16][y u16][r u16]
若 walk_on==1：[132][walkKey][130]
记录数 +1
```

### 5.4 鼠标/视角（`acf.java`）

```
[129][0][1][x u16][y u16][moveSpeed u16]
[129][1][3][129]        ← 源码原样输出的第 2 段，未省略
记录数 +1
```

### 5.5 摇杆集合（`ace.java`）

每个 MotionBean：
```
[motionId==1 ? 130 : 134][x u16][y u16][r u16]
若 attribute.lock_run > 0：[132][lockRunKey][130]
记录数 +1（每个 motion 一次）
```

---

## 6. 坐标与缩放

| 变换 | 公式 | 证据 |
|---|---|---|
| 触点坐标 | `devX = 3240 - originY`；`devY = originX`；各写 u16 小端 | `BaseBean.java#devicePointTransform` |
| 方向盘/摇杆半径 | `rDev = r * 3240 / min(screenW, screenH)`（screenMin==0 时原样） | `BaseBean.java#transformRForDirection` |
| 连击频率字节 | `round((((10-freq)/9)*1970 + 30)/10)` | `acd.java:236-238` |

> 编辑器的 `originX/originY` 位于 **5760×3240 虚拟坐标系**（`BaseBean.WIDTH_PRECISION/HEIGHT_PRECISION`）。

---

## 7. 键码表（`k.java#a(int)`，内部码 → 设备 usage）

- 0..127：`KeyCode.a(i+300)` 反查得到的标准 HID usage（键盘区）
- 修饰键：`左Ctrl=224, 左Shift=225, 左Alt=226, 左Win=227, 右Ctrl=228, 右Shift=229, 右Alt=230, 右Win=231`
- 鼠标/手柄特殊：`25→1(左), 26→2(右), 27→3(中), 34→4, 35→5, 36→6, 37→7, 38→8`
- 手柄：`方向左4、方向下5、方向右6、L1 7、L2 8、START 9、SELECT 10、X 11、Y 12、A 13、B 14、R1 15、R2 16`

---

## 8. 回读

1. **不写 `0x2001`**：原版直接读通道（`mvp/presenter/a.java:289-292` → `abt.a(1/2)` → `adl.e(1/2)`，纯读）
2. 读 `0x2102`（A）或 `0x2103`（M）；若缺失则读 `0x2002`/`0x2003`
3. 解析：`abs` 只取头部 `bytes[2..5]` 作为 4 个版本/配置号；指令流需按 §4 逆向解析
4. 原版还把 `EXTRA_NO_`（1/2）与原始字节广播给 UI（`d.java:338-343`）

> 更正：初版第 1 步曾写「写 `0x2001`：1 字节槽位（1=A，2=M）」，与未确认项 #17 的复核结论矛盾，已删除。
> 本实现 `HjBleCentral.readXiaoyaoMap()` 当前直接读、不写 `0x2001`（Issue #11 第 1 项核实通过）。

> 真机注意：单次 GATT 读受 MTU 限制（默认 23），若设备返回长度不足，需要多次读或依赖 notify——**待真机确认**（源码未显式申请 MTU）。

---

## 9. 错误码

| 码 | 含义（源码文案） |
|---|---|
| 0 | 成功 |
| -1 | 设备剩余空间不足，写入终止（`adl.java:264-266`） |
| -2 | 等待写应答超时 5s（`adl.java:194-200`）；`acv` 等 1000ms 重试（`acv.java:143-147`） |
| -3 | 数据超长（映射 >291，宏 >250；`adl.java:135-136,172-173`） |
| -4 | 无可用通道（宏 `adl.v==null`：`adl.java:131-132`；降级块缺失） |
| -96 | 写入过程异常（`abt.java:144-147`；文案 `touch_data_exception_tips`「数据异常，请重新设置」） |
| -97 | 该型号/策略不支持（非 `adl`：`abt.java:114`、`abx.java:32`）；`acv` 等 3000ms 重试（`acv.java:149-153`） |
| -98 | 未选择游戏（包名为空：`abt.java:96-98`）；**蓝牙写入层不产生该码**（无游戏包名参数） |
| -99 | 无配置数据（`abwVar.c()==null`：`abt.java:99-101`；文案 `error_no_touch_data_tips`「没有数据，请前往设置」） |

证据：`adl.java:129-166,168-213,258-285`、`abt.java:82-116,144-147`、`acv.java:118-160`。
重试：`HjSession.writeDeviceConfig` 仅对 -2/-97 重试（`retryWhen` 条件 `num<3`、首次失败 num 已为 1 → 总尝试 ≤3），保留最后一次错误码。

---

## 9.5 实现侧确认结论（编码器移植后回填）

| 项 | 结论 | 依据 |
|---|---|---|
| 点位坐标 | 一律取 `origin` 原值（`onDown.x/y`、`direction/mouse/motion.attribute.centerX/Y`、`PointBeanPercent.x/y`），即 **5760×3240 设计坐标**，不做换算 | `KeyBean.getOriginX/Y`、`aca/ace/acf` |
| 半径 `r` | 存的是**屏幕物理像素**（编辑器 `getRadius()=measuredWidth/2`），写包时 `r × 3240 / min(screenW,screenH)` | `DragViewContainer:997`、`BaseBean.transformRForDirection` |
| 鼠标 moveSpeed | `attribute.moveSpeed`；为 0 时取 **32** | 编码器与源码对齐 |
| 重复点击开关 | `globalConfigBean.repeatClickSwitch`，缺省 **171** | `acd.java` 分支 |
| support 4 字节 | **由 `keys` 推导**：第一个 `type==20` 按键的 `support1..4`，无 type20 则全 0；`encode` 会用推导值覆盖 `cfg.support`（不信任调用方预填） | `abw.e():105-114`、`adl.java:207` |
| 空配置 | 记录数 = 0、总长 = 0、整包 41 字节（38 头 + 3） | `abw.d()` |
| deviceType=4 | 不写鼠标段（`a.a()` 分支） | `abw.java:63-66` |
| 宏槽位 | 仅 `type==23` 且**宏存在且 actions>0** 才占槽（`acv.java:259-265`）；本仓无宏库 → `macroValid` 默认 false，不占槽、不写 `[136][key][idx]`（记录数仍 +1）；读回 `macroIndex>=0` 时优先原样写回 | `acv.java:257-269`、`acd.java:209-213` |
| 静步缺省 | `DirectionBean` 构造器 `walk_on=1`（`DirectionBean.java:150-154`）→ 桥接缺省 1、`XyDirection.walkOn` 默认 1 | `aca.java:32-37` |
| 编码溢出 | 与 Java 一致：`aej.a(byte[])` 越界在 Java 抛 AIOOBE → 本移植 `encode` 抛 `Error` + `lastEncodeTruncated=true`，**不返回截断包**（指令流上限 259B，整包 300B） | `abw.java:50-52,99-102`、`aej.java:45-48` |

**编码器自检**：`XiaoyaoSelfTest` **80/80** 通过（覆盖 type 1/3/7/8/10/13/17/20/23、鼠标键两条分支、switchKey 两种前缀、往返一致；
含真机 **225B 回读夹具** decode→encode 逐字节相等、合成回显往返、support 推导、macroValid/5 槽/重复 macroId、walkOn 缺省、溢出抛错）。
开发期另用独立 Python 参考实现（按 Java 逐行转写）做过 **400 组随机配置**差分（编码/往返 0 不一致）；该脚本为一次性工具**未入库**，仓库内可复现的是上述断言。
**预置桥接自检**：`XyPresetBridgeTest` **54/54** 通过（5 份原始样本，keys 16/19/8/21/20，`encode(pubgm,1080)=206 字节 ≤291`；多行选行/3 段 custom.d/逐字节往返）。
**编辑器链路自检**：`EditSelfTest` **62/62**、`PresetSelfTest` **33/33**（Node 24 + `@kit` 最小 stub 运行）。

### 9.6 2026-12-15 对齐修复（#3 / #8 / #12 编解码侧）

| 项 | 修复内容 | 依据 |
|---|---|---|
| #3 回显保真 | `EditControl` 增加 `forceNoRepeat/periodRaw/macroIndex/macroValid/switchKeyDevice/switchKeyMouseForm/hasRDevice/rDevice/support1..4`；`EditCodec.fromXy/keyToControl ↔ toXy/controlToKey`、`clone/controlCopy`、`EditStore` DTO 全透传；direction/motion 的 `hasRDevice/rDevice` 原样保留（不再重置） | `acd.java:106-127,209-213`、`aca.java:30`、`ace.java:30` |
| #3 半径 drift | 读回半径 `rDevice` 原样透传供 encode 直接写；px 域 `r` 仅供 UI。例：`rDevice=101, screenMin=1440` 旧逻辑 trunc→44→99 丢值，现逐字节保真 | `BaseBean.transformRForDirection` |
| #5 模型侧 | `EditMapping` 增加 `firmwareMajor=8/firmwareMinor=5/firmwareGit=884/strategyCode=0`，`toXy` 写入 `XyDeviceProfile`、`fromXy` 回填 | `abw.java:73,87,95`、`acd.java:106,114` |
| #8 support | `XyKey.support1..4`；`XiaoyaoCodec.deriveSupport(keys)`，`encode` 覆盖 `cfg.support`；桥接如实填键与 `cfg.support` | `abw.java:105-114` |
| #8 macroValid | 默认 false（无宏库）；桥接不再置 true；`macroIndex>=0`（回读）优先写回；5 槽/重复 macroId/静态 map 残留差异已注释 | `acv.java:259-265`、`acd.a` |
| #8 walkOn | `XyDirection.walkOn` 默认 1；桥接 `readInt(walk_on,1)` + 缺字段 warning | `DirectionBean.java:150-154` |
| #12 清理 | 删 `EditCodec.toXy` 死变量 `eff`（改为真正同步 `m.screenMin`）；`HEADER_LEN` 不再是未使用常量（`encode` 校验 `header()` 实长必须 = 38，异常抛错）；默认画像注释更正（King1/K3 deviceType=6）；`MappingTypes` type8 注释更正；`encode` 溢出改为抛错 | `a.java:85-93`、`aej.java` |
| 225B 夹具 | `docs/shots/realdevice/slot-A-readback-225B.txt`：`decode→encode` 逐字节相等；画像 **K3(deviceType=6) / 8.5.884 / Utman 0**、`screenMin=1080`（夹具含 type20 mode3，画像须让 `supportRepeatSupport()=true`；rDevice=810 在 1080 下整除，回显后任意短边都相等） | 真机回读 |

### 9.7 2026-12-15 对齐修复（#1 / #10 / #11 / #14 传输侧）

| 项 | 修复内容 | 依据 |
|---|---|---|
| #1 V1 通道 | 写通道改为 `0xFF02`；通知改订阅 `0xFF01`+`0xFF04`（FF01 后 400ms 开 FF04，两条通知各用独立帧缓冲）；`0xFF02` 只写不收 | `ade.java:36-38,48-57,84-94,147-149`、`g.java:10-13` |
| #1/#11 V2 通知 | 按型号策略订阅：K3/D3 系（adh/adj，type 3/6）只订阅 `0xFFF3`；Tmax/Xmax 系（adk/adn，type 4/8）只订阅 `0xFFF2`（`adn.java:48-51`、`adk.java:5`；一刀切去掉 FFF2 会丢失 Tmax/Xmax 输入）。不再对 `0x2A19 / 0x2102 / 0x2103 / 0x2100` 开通知（原版未订阅；`0x2102` 等是写回调而非 notify） | `adi.java:60-64`、`adh.java:16-19`、`adn.java:48-51` |
| #10 写入稳健性 | GATT 读/写/订阅走串行 Promise 队列；单次操作 5s 超时（`Promise.race` + 清理定时器）；错误码区分 -2/-3/-4/-96/-97/-99；`HjSession.writeDeviceConfig` 对 -2/-97 等 1000/3000ms 重试最多 2 次（总尝试 ≤3），返回最后错误码；新增 `XyConst.describeError()` | `d.java:88,734-760`、`adl.java:129-213,258-285`、`abt.java:82-116`、`acv.java:118-160` |
| #11 0x2001 | 核实回读不写 `0x2001`（保持不变），更新 `XyUuids`/本文档注释 | `abt.java:82-86`、`mvp/presenter/a.java:289-292` |
| #11 压枪门禁 | 写 0x2011 仅允许 V2 且 type∈{3,6}（adh/adj 继承链）；DevicePage 隐藏写入控件并给原因；`HjBleCentral.writeXiaoyaoRecoil` 保护性拒绝（-1 + emitError） | `DeviceInfoActivity.java:571-584`、`d.java:293-311` |
| #11 0x2006 | 改按 **SINT16**（2 字节有符号小端）解析，不足 2 字节返回 -1 | `agh.java:15` |
| #11 connType | 持久化连接方式（`StoreKey.CONNECT_TYPE`，默认 CONFIG=1）；V1 cmd221 与 V2 0xFFF6 首字节取持久化值；切换成功才持久化并更新快照 | `app/b.java:7`、`ade.java:111`、`adi.java:114-119`、`adh.java:38`、`f.java:134-145` |
| #14 生命周期 | `HjSession.setConfigModeRequired/onAppBackground/onAppForeground`；EntryAbility 前后台接线：退后台发 HID(0)、回前台按标记恢复 CONFIG(1)；RSSI 轮询随应用前后台启停（原版无该轮询，见 `HjBleCentral.setRssiPollingEnabled`） | `app/a.java:84-89`、`DragViewActivity.java:169`、`HjDevTestActivity.java:201,210` |
| #5 画像 | `ConnSnapshot.firmwareGit` 透出（connect 重置、onInfo 拷贝）；`HjDeviceInfo.firmwareGit` 由协议层解析（V2 0xFFF5 value[8..9] 小端；V1 CMD220 子帧0=0） | `agi.java:29` |

> 说明：以上为静态对齐，**未真机复测**。真机需重点回归：V1 写入/通知通道；V2 订阅集合（K3 仅 FFF3、Tmax/Xmax 仅 FFF2）后键鼠/回读是否正常；写入 5s 超时/重试；K3 压枪写入；退后台切 HID 后回前台恢复 CONFIG。

## 10. 未确认项（不猜，列清楚）

1. **gameId 来源**：原版从 Room 表 `app_info.game_id` 取（云端题库下发，APK 无内置库）。我们写入时需要该值；候选做法：回读现有配置取包头第 5 字节作为 gameId，或允许用户手填。
2. **A/M 两套槽位语义**：文案「选中 [A] 或 [M]（也可游戏内快捷键切换）」；是否对应「安卓模式/映射模式」未确认。
3. **回读的 MTU/分包**：源码未申请 MTU，真机可能读不全。
4. **降级通道**（无 `0x2102`）在 K3 上是否出现：K3 通常具备 0x2102，降级路径仅作兜底。
5. **写尾包 support 4 字节**：默认全 0；type20 按键存在时取 `KeyAttribute.support1..4`（压枪相关），具体含义未确认。
6. **半径单位的物理意义**：原版把屏幕像素按 `×3240/min` 归一化后写入，换机（不同 DPI/分辨率）会漂移；本实现照抄该行为，**未修正**。
7. **usage ↔ 内部码多值**：`k.java` 反向查表时 1/2/3、4..16 存在多值映射，实现取较小者；对编码结果无影响（同一 usage）。
8. **type1(upmouse≠0) / type10 / type17 / type8 的字节同形**：设备靠包头记录数消歧，回读解析时可能归类不唯一（解码器按记录数启发式处理）。
9. **`macroValid` / 宏索引**：仅当预设引用 type23 且存在宏表时有效，最多 5 个宏（`acd.a` 映射表）；未在真机验证宏执行。
   **实现约定（2026-12-15）**：本仓无宏库（`macro/macro_touch.d` 未接入），`macroValid` 默认 false → 不占槽、不写 136 记录；读回 `macroIndex>=0` 可原样写回。`acd.a` 在 Java 是进程级静态 map（只 put 不清空，跨写包可能残留旧槽位），本移植每次按当前 keys 重算（等价「无残留」），差异已在 `XiaoyaoCodec.macroIndexMap` 注释说明。
10. **降级通道 B 列表**（无 0x2102）在 K3 上是否出现未确认；本实现仅作兜底。
11. **`PresetCodec.parseFileText` 的切分语义**：已修（ArkTS `split(sep, limit)` 会丢尾部，Java 不会），映射页导入依赖修复后的实现。
12. **写入应答方式**：原实现用「特征值 notify 队列」推进分块；本实现以 **GATT 写响应（promise）** 作为每块成功标志（更保守）。语义等价性**未在真机验证**。
13. **回读半径归一化**：解码后 `rDevice`（设备单位，短边 3240）需按**真实屏幕短边**逆向换算回 px，否则换机会二次缩放；编辑器已按实时短边处理（v2.2.1 修复）。

### 10.1 真机验证后补充/更正（2026-12-13，K3 实测）

14. **剩余空间（`0x2006`）原版从不主动读取**：`adl.java:69` 取出了该特征值，但全文再无读取；`agh.java` 的解析器只在设备主动通知时触发，且值被塞进队列 `x`，而 `adl.java:124-125` 显示该队列**只有写入、没有读取**。原版界面也无「剩余空间」字样。**结论：本实现不应主动读它，界面无需显示**（已移除）。这也意味着「写入前检查剩余空间」无原版依据，真机上恒不生效。
15. **包头偏移 3 不是槽位号**（更正本文 §3）：见 §3 的更正说明。
16. **M 空间回读失败**：真机向 `0x2001` 写 2 后读 `0x2103` 返回 `2900099`（操作失败）0 字节，同一实现读 A（`0x2102`）正常返回 225 字节。**「M 为空」与「读法差异」两种解释均未证实**，标记未确认。
17. **原版无写 M 空间的代码路径**：`abt.java:111-113` → `adl.java:168-213` 只写 `q`（`0x2102`）且无选槽步骤；`adl.java` 字段 `z` 在写入函数中未被使用；`adl.B` 降级列表虽含 `0x2103`，但块大小 70 时 291 字节最多 5 块（索引 0–4），永远走不到 `B[5]`。因此「保存到 M 空间」属本实现扩展，**且因写入通道只有 `0x2102`，实际会覆盖 A 空间——已在 App 中禁用**。
    **更正（复核指出）**：本文早期及 `docs/12` 初版称「`0x2001` 仅用于回读选槽」**不成立**。原版回读是直接按通道读（`mvp/presenter/a.java:289-292`：`abtVar.a(1); abtVar.a(2);` → `adl.e(1)` 读 `0x2102`、`adl.e(2)` 读 `0x2103`），`0x2001` 全程只被 `abt.d()` → `adl.d(0)` 写过一次字节 `0`（`mvp/presenter/f.java:116`，setAutoMode 用），**从未写 1/2**。因此本实现的「先写 2001 选槽再读」已按原版改为直接读。
18. **V2 固件/序列号是裸字节**：`0xFFF5` 由 `agi.java` 解析（版本 `[3].[2]`、镜像 `[4]` 65/66→A/B、IC `[5]`），`0xFFFC` 由 `agg.java` → `zq.b(bytes,false)` 逐字节 `%x` 不补零拼接。二者**不可**送入 0x67 帧解码器。
19. **连接后需等待**：原版服务发现后等 1400ms 再开通知、再等 1000ms 才开始读（`adi.java:41-46/60-75`、`ade.java:106-114`），且回读数据经**通知**回传；原版判定回读有效的最小长度为 >10 字节（`abt.java:80`）。本实现已按此对齐。
