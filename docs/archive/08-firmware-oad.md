# HandJoy 固件升级（OAD/DFU）链路逆向规格 —— 以 HJ K3（deviceType=6）为重点

> 来源：本机已反编译产物 `re/android/jadx/sources`（主程序）、`re/android/jadx_extra/sources`（两个 app_process 服务端）、`re/android/apk`（原件）。
> 本文只写**可由静态代码证明**的结论；凡设备端行为、业务语义无法从代码判定的，一律标注「未确认」并给出检索范围，见 §9。
> 结论日期：2026-12-12。

---

## 0. 一页速览

| 问题 | 结论 | 关键证据 |
|---|---|---|
| K3 走哪条升级链路 | **两套 OAD 并存，按「固件类型」而非「型号」二选一**：<br>① 主固件（`dataImgA/B`、`imgAs`、`imgBb`、`imgBt`）→ **TI 风格 OAD，服务 `F000FFC0`**（App 内类名 `OriginOADImpl`）<br>② 兼容/USB 侧固件（`dataCompatImg`）→ **自研 Chip559 OAD，服务 `F000FFD0`**（`Chip559OADImpl`） | `z1/aee.java:16-18`、`z1/adq.java:34-36`、`z1/adu.java:628-634`、`com/handjoy/utman/firmware/OadActivity.java:242,753-755` |
| K3 是否用 Nordic Secure DFU | **没有**。全量检索 `re/android/jadx/sources` 无 `no.nordicsemi.android.dfu`、`DfuServiceInitiator`、`DfuServiceListenerHelper`、`0xFE59` 任何实现；`no.nordicsemi.*` 只用于 BLE **扫描**（`no.nordicsemi.android.support.v18.scanner`，`OadActivity.java:409-412`）。**同时更正 `docs/01` §8 的旧结论**（见 §1.4） | grep 全量（0 命中） |
| 需要哪些 UUID | `F000FFC0`（服务）/ `F000FFC1`（identify 写 + notify）/ `F000FFC2`（块写 + notify）；`F000FFD0`（服务）/ `F000FFD1`（命令写 + notify）/ `F000FFD2`（块写 + notify）；两族都要写 CCCD `00002902` | `z1/aee.java:16-18`、`z1/adq.java:34-36`、`com/handjoy/utman/hjdevice/g.java:36` |
| 几个阶段 | **1 个传输阶段 = N 个 16 字节块（请求驱动）**；但「新方式」业务上要串联 **4 个阶段**（写 A 镜像 → 写 Bt → 写 As → 写 Bb），每阶段结束后设备重启/改名，App 重新扫描连接再继续 | `z1/adq.java:156-193`、`z1/aee.java:112-134`、`OadActivity.java:756-826` |
| 块大小 | **16 字节数据 / 18 字节帧**（LE16 块号 + 16B），一帧一次 GATT 写 | `z1/ads.java:48-51`、`z1/adq.java:277`、`z1/aee.java:160` |
| 进度/校验 | 无整包 CRC 校验，只有 ① 下载后 **文件大小 == Content-Length** ② 兼容固件 **MD5 == DB** ③ 大小 4 字节对齐且 `size/4 == hdr[6]` | `HjFwDownloadService.java:508-518`、`OadActivity.java:618-631`、`z1/adu.java:513-520` |
| 风险等级 | **高**：无写回校验、写失败静默、Chip559 状态机无超时、镜像大小硬编码、进度 ≥99% 时把错误当成功 | §7 |

---

## 1. 判定树：从广播名到最终写入实现

### 1.1 第一级：蓝牙名 → deviceType / devSubType

`com/handjoy/utman/hjdevice/a.java`

```java
// a.java:34-43
public static int a(String name) {           // getDevSubTypeByName
    if (h(name)) return 31;                  // ^HJ \w+ +U[\da-fA-F]{3}$
    return i(name) ? 32 : 0;                 // ^HJ \w+ +D[\da-fA-F]{3}$
}
// a.java:45-69  getDevIcByName（升级用 IC 号）
"HJ Kmax"→10 / "HJ K3"→17 / "HJ D3"→16 / "HJ King1"→13 / "HJ Xmax"→14 / "HJ Nano"→15 / "HJ Tmax"→12 / else 254
// a.java:71-98  getDeviceTypeByName
"HJ King1"、"HJ K3" → 6
```

| 广播名样例 | devSubType | 含义（代码可证部分） |
|---|---|---|
| `HJ K3`（常规） | 0 | 正常应用态，deviceType=6 |
| `HJ K3 U0A1`（3 位十六进制后缀，§1.1 正则） | **31** | 进入 OAD/引导态，名称带 `U` 后缀 |
| `HJ K3 D0A1` | **32** | 同上的 `D` 变体 |

> 后缀 3 位十六进制的**具体编码含义未确认**（代码只做正则匹配，从不解析这 3 位）。

### 1.2 第二级：策略类选择（`com/handjoy/utman/hjdevice/d.java:255-313`）

```java
// d.java:255-260  —— 子类型优先，与型号无关
if (devSubType == 31 || devSubType == 32) { this.E = new adf(this); return; }   // OADStrategy
...
// d.java:293-303  —— K3
if (deviceType == 6) { this.E = z ? new adj(this) : new adc(this); }
```

`z` 的含义：`d.java:437` → `a(bluetoothGatt.getService(g.c) == null)`，`g.c = 0x0000FF00`。即：

| 条件 | 策略 | 说明 |
|---|---|---|
| **没有** `0xFF00` 服务 | `adj` = `V2King3Strategy` → `adh`(V2D3) → `adl`(V2Xiaoyao) | K3 的 V2 代协议 |
| **有** `0xFF00` 服务 | `adc` = `King1Strategy` → `add` → `ade` | K3 的 V1 代协议（0x67 帧） |
| devSubType ∈ {31,32} | `adf` = `OADStrategy` | **空策略**：`a()` 只调用 `d.f()`（`z1/adf.java:14-27`），把「连接就绪」抛给上层，真正的 OAD 由独立 Service 执行 |

同时 `d.java:439`：`this.m.setUsbCompat(bluetoothGatt.getService(adq.q) != null)` —— **「USB 兼容」= 当前连接里存在 `F000FFD0` 服务**。这是 Chip559 能力的唯一运行时探测点。

### 1.3 第三级：升级入口 → OAD 实现（0 = TI-FFC0，非 0 = Chip559-FFD0）

`OadActivity` 用 intent extra `com.handjoy.utman.oad.IS_CHIP559` 决定一切（`OadActivity.java:242`、`z1/adu.java:337`）：

```ascii
                       ┌──────────────────────────────┐
                       │ OadActivity.onCreate         │
                       │ y = IS_CHIP559 (默认 0)       │  OadActivity.java:242
                       │ h = fw_target_mode(默认 1)    │  OadActivity.java:244
                       └───────────────┬──────────────┘
                                       │
                 ┌─────────────────────┴──────────────────────┐
                 │ y == 0                                     │ y != 0  (1 或 2)
                 ▼                                            ▼
   服务 F000FFC0 / FFC1 / FFC2                    服务 F000FFD0 / FFD1 / FFD2
   实现 z1.aee (OriginOADImpl)                    实现 z1.adq (Chip559OADImpl)
   固件 dataImgA|dataImgB|imgAs|imgBt|imgBb       固件 dataCompatImg<ver>.bin
   本地命名 chipType=0                            本地命名 chipType=1 (FwInfo.TYPE_CHIP559)
                                                  
   z1/adu.java:628-634:  aec x = (i != 0) ? new adq(this) : new aee(this);
```

调用来源（谁传 `IS_CHIP559`）：

| 入口 | 传值 | 证据 |
|---|---|---|
| 设备详情 → 菜单「固件版本切换」→ `FwListActivity` → `FormalOadListFragment` → `OadActivity(fw_version, target_mode=4)` | 不传（=0） | `FormalOadListFragment.java:111-115` |
| 设备详情 → 菜单「兼容固件写入」→ `FwSelectActivity.start(..., 1)` | **1** | `DeviceInfoActivity.java:269-270`、`FwSelectActivity.java:77-83` |
| 设备详情 → 弹窗 71（发现新版本）→ `OadActivity(fw_version, target_mode=4)` / `UsbOadActivity` | 不传（=0） | `DeviceInfoActivity.java:463-476` |
| 设备详情 → 弹窗 72（兼容固件被中止后的回写）→ `OadActivity(version, 2)` | **2** | `DeviceInfoActivity.java:477-484` |
| 兼容版本查询（无文件，仅查询）→ `OADAndroidService.a(ctx, null, 1)` | **1** | `DeviceInfoActivity.java:159-165`、`hjdevice/f.java:233-244` |

> **1 与 2 在代码中行为完全一致**：所有判定均为 `!= 0`（`z1/adu.java:337,629`、`OadActivity.java:296,388,619,706,753`）。差异未确认。

### 1.4 对既有文档的更正（`docs/01-ble-protocol.md` §2.3 / §8）

| 旧结论 | 更正 | 证据 |
|---|---|---|
| 「`00002000-e619-…` 一族 = Nordic nRF5 Secure DFU 控制/数据点」 | **错**。该服务是 V2 的**键位/参数/压枪/剩余空间**通道，与 DFU 无关：`adl.java:57-70` 取特征值，`aft.java:15-21` 注册的解析器分别是 `agd`(Map1参数)、`age`(Map2参数)、`agb`(当前压枪)、`agc`(压枪参数)、`agh`(剩余空间读取) | `z1/aft.java:15-21`、`z1/agd.java`、`z1/age.java`、`z1/agb.java`、`z1/agc.java`、`z1/agh.java` |
| 「`devSubType=32` 走 Nordic Secure DFU」 | **错**。31/32 都走 `adf`（空策略），随后由 `OadActivity`/`OADAndroidService` 用 FFC0 或 FFD0 完成，取决于 `IS_CHIP559` 与 `findBinPath` 选择的阶段 | `hjdevice/d.java:255-260`、`z1/adf.java:14-27` |
| 「Chip559 的块通知回块号」 | 正确，但补充：**2 字节 notify 同时把 IAP 状态置为 2**（`adq.java:81`） | `z1/adq.java:80-118` |

---

## 2. 固件来源与格式

### 2.1 服务端接口（Retrofit，`z1/ahi.java`）

| 用途 | 方法 | 证据 |
|---|---|---|
| 拉「可升级版本」 | `GET version/upgrade/get?devver=<当前版本>&dev=<IC>&flavor=1&subtype=4` → `HjNetData<List<Upgrade>>` | `ahi.java:34-36`；调用 `HjFwDownloadService.java:157-175` |
| 拉「历史/测试版本列表」 | `GET version/upgrade/history?subtype=<IC>&type=<compat?1:0>&devver=<版本>` → `ArrayList<HistoryFwBean>` | `ahi.java:22-24`；调用 `firmware/b.java:63-74` |

- `flavor = 1`、`subtype = 4` 为硬编码常量（`HjFwDownloadService.java:153-155`）。
- 基址：`zs.k = zs.j`，取值 `http://api.ku-lo.com/`（正式）或 `http://api-inter.ku-lo.com/`（其它 flavor），见 `zs.java:51-66`。
- **固件文件本体不走这个接口**，接口只给「版本号 + urla/urlb/urlc（文件 URL）」。`Upgrade.ConfigBean.getUrls()` → `Upgrade.UrlBean{urla,urlb,urlc}`（`beans/Upgrade.java:87,180-223`）。

`HistoryFwBean` 三元组语义（`HjFwDownloadService.java:347-383`）：

| 字段 | 落地文件名（chipType=0） | 落地文件名（chipType=1，兼容） |
|---|---|---|
| `urla` | `dataImgA<ver>.bin` 或 `imgAs<ver>.bin` | `dataCompatImg<ver>.bin` |
| `urlb` | `dataImgB<ver>.bin` 或 `imgBb<ver>.bin` | — |
| `urlc` | `imgBt.bin`（**无版本后缀**） | — |

命名分支开关：`a2 = b.a(b.b(dev), ver)`（`firmware/b.java:123-125`）=「IC ∈ {12,14,15,16,17} 且 `!b.a("8.0.0", ver, false)`」。**注意 `firmware/b.java:132-167` 的版本比较实现有缺陷**（首个满足 `a<=b` 的分段就返回 true），实际效果见 §7.6。

### 2.2 URL 拼接与本地目录

```java
// zs.java:33-34
zs.h = /sdcard/utman/firmware        // 正式
zs.i = /sdcard/utman/firmwaretest    // 测试
// pref "firmware_debug"=true 时，基址追加 "P"（HjFwDownloadService.java:129-131、firmware/b.java:64-67）
```

```ascii
文件 URL    = <基址>/<0x<IC>十六进制两位>[-<32位MD5>].<名字><版本>.bin
             例：http://static…/0x11/imgBb5.2.1-<md5>.bin
本地路径    = /sdcard/utman/firmware/0x11/<名字><版本>.bin
```

- 目录名 = `b.a(HJDevice)` = `String.format("0x%02x", IC & 255)`（`firmware/b.java:76-90`）。K3 → `0x11`。
- 路径拼接 `zv.a(String...)`：逐段用 `/` 连接并去掉多余的尾分隔符（`zv.java:49-66`）。
- 版本号嵌入文件名 `zv.a(String file, String ver)`：`去扩展名 + ver + "." + 扩展名`（`zv.java:26-28`）。
- **MD5 藏在 URL 里**：`HjFwDownloadService.a(String url)`（`:339-345`）取「最后一个 `-` 到最后一个 `.` 之间」的串，若匹配 `^[0-9a-fA-F]{32}$` 则作为 MD5 存库（`zv.a(str,'-')`，`zv.java:43-47`）。

### 2.3 下载与三层校验

```java
// HjFwDownloadService.java:385-388  OkHttp（com.lzy.okhttputils）10s 超时
com.lzy.okhttputils.a.a(url).b(10000L).a(callback);
```

| 层 | 校验内容 | 失败处理 | 证据 |
|---|---|---|---|
| L1 | 下载完成后 `file.length() == Content-Length`（`bao.h().b()`） | 删除文件，上报状态 7 | `HjFwDownloadService.java:508-518` |
| L2 | 兼容固件：`MD5(file) == FwInfo.binA_md5`（DB，chipType=1） | 视为无效 → 触发重新下载 | `OadActivity.java:618-631`、`FwInfoDao.java:26-27` |
| L3 | 主固件：`file.length() % 4 == 0` | 视为无效 | `OadActivity.java:633-663` |

下载状态机（EventBus `ACTION_NOTIFY_FW_DOWNLOAD_STATUS`，0 开始 / 1 下载中 / 2 成功 / 3~7 各类失败 / 8 写入中）：`HjFwDownloadService.java:537-558`，UI 侧 `OadActivity.java:669-698`。

> **没有** 整包 CRC/SHA 校验；L2 的 MD5 只对兼容固件生效。

### 2.4 镜像文件头（16 字节头，`z1/ads.java`）

```java
// ads.java:14-30
public ads(InputStream in, int chip559) {
    this.e = in.available();                       // 文件长度
    if (chip559 != 0) {                            // ← Chip559：完全不解析头，硬编码
        this.e = 45056;  this.a = 8192;  this.b = this.e/4;  this.c = {65,65,65,65};
    } else {
        this.a = hdr.shortLE(4);                   // ads.java:27  all.a → LE16
        this.b = hdr.intLE(6);                     // ads.java:28  实际只读 16 位（e(6)）
        this.c = hdr.bytes(8, 4);                  // ads.java:29
    }
}
```

| 偏移 | 长度 | 字段 | 语义（可由代码推导的） | 证据 |
|---|---|---|---|---|
| 0..3 | 4 | 未使用 | App 从不读取（疑似 CRC/保留） | `ads.java:14-30`（无读取） |
| **4..5** | 2 | `a`（short，LE） | **镜像类型标记**：低字节 `0xAA`=A 镜像 / `0xBB`=B 镜像（判据 `(a & 1)==1 ? 'B':'A'`）；高字节疑为版本 | `ads.java:27`、`FirmwareUpdateDialog.java:703-705` |
| **6..7** | 2 | `b`（LE16） | **`fileSize / 4`**（由 `adu.java:518` 的 `size / b == 4` 反推） | `ads.java:28`、`adu.java:518` |
| **8..11** | 4 | `c` | 4 字节「镜像标识」，被原样塞进 identify 帧；Chip559 路径恒为 ASCII `"AAAA"`。**真实语义未确认** | `ads.java:29`、`ads.java:20`、`adt.java:11` |
| 12..15 | 4 | 未使用 | — | — |

由此得到两个派生量（三条链路三处代码完全一致，可交叉印证）：

```
块数 blockCount = b / 4 = fileSize / 16
块 k 的数据     = file[k*16 .. k*16+15]        // 16 字节
```

| 派生量 | 计算式 | 证据 |
|---|---|---|
| Chip559 块数 | `(o.c() * 4) / 16` = `b/4` | `adq.java:195-197` |
| TI-FFC0 块数 | `(o.c() * 4) / 16` = `b/4` | `aee.java:140-142` |
| 旧 Dialog 块数 | `(short)(G.b / 4)` | `FirmwareUpdateDialog.java:999-1005` |

**Chip559 的硬编码常量**（`ads.java:16-24`）：文件长度固定 `45056`（44 KiB）、`a=8192`、`b=11264`、标识 `"AAAA"`、块数恒为 `2816`。缓冲（`aeh.java:20-23`）以 `0xFF` 预填充，故文件短于 45056 时尾部补 `0xFF`。

**上限**：`b` 以 LE16 读取 → 镜像最大 `4 × 65535 = 262140` 字节（旧 Dialog 的缓冲 `byte[262144]` 与此吻合，`FirmwareUpdateDialog.java:89`）。

### 2.5 `checksumA` / `checksumB` 的来源（重要）

**它们不来自固件文件**，而是**设备上报**的：

```java
// z1/afb.java:43-51    V1：CMD 220 子帧 4
case 4:
    firmwareInfo.image     = b(aejVar);       // 首字节 0xAA→A, 0xBB→B   (afb.java:63-73)
    firmwareInfo.checksumA = a(aejVar);        // BE16，且要求两次读到一致，否则 -1  (afb.java:55-61)
    firmwareInfo.checksumB = a(aejVar);
// z1/agi.java:16-34    V2：读 0xFFF5 的应答
image = value[4] == 65('A') ? A : 66('B') ? B : null;
version = DeviceVersionBean(value[3] /*v0*/, value[2] /*v1*/)  + v_git = BE16(value[9],value[8])
deviceIC = value[5]
```

`FirmwareInfo{image, checksumA, checksumB}`（`packet/v1/FirmwareInfo.java:33-36`）**只在选阶段时用到 `image`**；`checksumA/checksumB` 仅在日志/展示中出现（`afb.java:47-49`），**升级过程中从不与文件校验**。

---

## 3. 链路 A：TI 风格 OAD（`F000FFC0`）—— 主固件通道

> 命名证据：`aee.java` 类注释 `OriginOADImpl`；错误表 `hjdevice/j.java` = `LegacyOADError`，`hjdevice/c.java:123-162` 的 4096..4111 错误码与 TI 官方 OAD 参考实现完全同名（`OAD SERVICE NOT FOUND` / `OAD FILE NOT WORD ALIGNED` …）。**协议族判定：TI CC254x/CC26xx 系 legacy OAD**（服务 `F000FFC0` + ImageIdentify `FFC1` + ImageBlock `FFC2`）。

### 3.1 UUID 与角色

| 角色 | UUID | 方向 | 证据 |
|---|---|---|---|
| Service | `f000ffc0-0451-4000-b000-000000000000` | — | `aee.java:16`、`FirmwareUpdateDialog.java:576-578` |
| ImageIdentify | `f000ffc1-0451-4000-b000-000000000000` | App→设备 **写**；设备→App **notify** | `aee.java:17`、`aee.java:107` |
| ImageBlock | `f000ffc2-0451-4000-b000-000000000000` | App→设备 **写**；设备→App **notify**（2 字节块号） | `aee.java:18`、`aee.java:108` |
| CCCD | `00002902-0000-1000-8000-00805f9b34fb` | App→设备 写 `01 00` | `hjdevice/g.java:36`、`ado.java:231-239` |

### 3.2 三类帧格式

| 帧 | 长度 | 内容 | 证据 |
|---|---|---|---|
| 连接参数帧 | **8** | `08 00 0C 00 00 00 00 00`（min=8, max=12, latency=0, timeout=0 的 LE16 对）→ 写 **FFC2** | `aee.java:136-138`；旧实现 `FirmwareUpdateDialog.java:764-765` |
| Identify 帧 | **12** | `LE16(hdr4)` `LE16(hdr6)` `hdr8..11(4B)` `FF FF FF FF` → 写 **FFC1** | `adt.java:6-12` + `aej.java:31-43`（`aej(12)` 预填 0xFF，见 `aeh.java:20-23`） |
| 块帧 | **18** | `LE16(blockIndex)` + `image[block*16 .. +16)` → 写 **FFC2** | `ads.java:48-51`、`aee.java:160` |

> Identify 末 4 字节为缓冲初值 `0xFF`（`adt` 只写 8 字节进 12 字节缓冲），并非特殊填充。
> 块号/长度全部 **小端**：`aej.b(int)` 先低后高（`aej.java:31-43`），读 `all.a(bArr,i)` = `bArr[i] | bArr[i+1]<<8`（`all.java:29-31`）。

### 3.3 写入序列（新实现 `z1/aee.java`，由 `OADAndroidService` 驱动）

前置（`adu.java:325-461`）：`onHandleIntent` 取 `f.a().f()`（当前 HJDevice）→ `f.setGattCallback(this.j)` **换掉原连接的回调** → 用**同一个** `BluetoothGatt` 跑 OAD；文件以 `FileInputStream` 打开 → `ads` 解析头 → 校验 `size%4==0` 且 `size/b==4`（`:513-520`）→ `aec = (IS_CHIP559!=0) ? adq : aee`（`:628-634`）→ `aec.a(intent, gatt)` 找服务/特征值，找不到则 `OAD SERVICE NOT FOUND`。

| # | 动作 | 目标 | 数据 | 期望反应 | 失败/超时 |
|---|---|---|---|---|---|
| 0 | `gatt.getService(FFC0)`；`v=getChar(FFC1)`；`w=getChar(FFC2)` | — | — | 两者非空 | 任一为空 → 返回 null → 报错 4102，`f.setGattCallback(null)`（`adu.java:436-448`） |
| 1 | 写 CCCD 使能 **notify** | FFC1 | `01 00` | `onDescriptorWrite(status=0)` | 8s 看门狗：非末尾块 → 断开并报 15「bt callback time out」（`ado.java:190-209`）；status≠0 → `adx`（`ado.java:269-271`） |
| 2 | 写 CCCD 使能 **notify** | FFC2 | `01 00` | 同上 | 同上 |
| 3 | 进度置 -2（starting） | — | — | — | `aee.java:114` |
| 4 | 写连接参数帧（8B） | **FFC2** | `08 00 0C 00 00 00 00 00` | `onCharacteristicWrite`（值不被检查） | 写状态非 0 **不抛错**（见 §7.3） |
| 5 | 延时 **880 ms** | — | — | — | `aee.java:118` |
| 6 | `B = blockCount = hdr6/4` | — | — | — | 已在 `adu` 校验过 |
| 7 | 写 Identify 帧（12B） | **FFC1** | `LE16(hdr4) LE16(hdr6) hdr8..11 FFx4` | `onCharacteristicWrite`；随后设备在 **FFC2** notify `LE16(块号)` | 同 §7.3 |
| 8 | 块循环：`while (y != -1 && y < B)` | FFC2 | 18B 块帧（块号=`y`，设备请求的那一块） | 每次写后设备 notify 下一个块号 `y` | 见 §3.5 |
| 9 | 若 `y == B-1`：再写一次最后一块 | FFC2 | 同上（`y = B-1`） | 直到 `A >= B`（已写块数达标）再跳出 | `aee.java:122-130` |
| 10 | 延时 **1500 ms** | — | — | — | `aee.java:131` |
| 11 | 进度置 **-6（completed）** | — | — | — | `aee.java:133` |

```ascii
 App                                                   设备(OAD 目标)
  │  ── write CCCD(FFC1)=0100 ─────────────────────────▶ │
  │  ◀─────────────────────── onDescriptorWrite(0) ──── │
  │  ── write CCCD(FFC2)=0100 ─────────────────────────▶ │
  │  ◀─────────────────────── onDescriptorWrite(0) ──── │
  │  ── write FFC2 = 08 00 0C 00 00 00 00 00 ──────────▶ │
  │  ◀─────────────────────── onCharacteristicWrite ─── │
  │        ... 880 ms ...                                │
  │  ── write FFC1 = [h4][h6][h8..h11][FFx4] ──────────▶ │   Identify
  │  ◀─────────────────────── onCharacteristicWrite ─── │
  │  ◀────────── notify FFC2 = LE16(y=0) ─────────────── │   请求第 0 块
  │  ── write FFC2 = LE16(0) + data[0..16) ────────────▶ │   块帧(18B)
  │  ◀─────────────────────── onCharacteristicWrite ─── │
  │  ◀────────── notify FFC2 = LE16(y=1) ─────────────── │
  │  ── write FFC2 = LE16(1) + data[16..32) ───────────▶ │
  │                        ⋮                             │
  │  ◀────────── notify FFC2 = LE16(y=B-1) ───────────── │
  │  ── write FFC2 = LE16(B-1)+ data[...] ─────────────▶ │
  │  ── write FFC2 = LE16(B-1)+ data[...] (再发一次) ──▶ │
  │        ... 1500 ms ...  → 进度 -6 (completed)        │
```

### 3.4 旧实现 `FirmwareUpdateDialog`（同一 FFC0 协议，事件驱动版）

触发条件：用户在「版本切换」勾选「切换写入方式」(`FwSelectActivity.java:288-292,261`) 或机型命中 `aag.e()`（三星 Note9 系，`aag.java:53-55`）。它**不经过** OADAndroidService，而是挂在 `HJDeviceConnection` 上（`d.java:554-556` 设 listener、`d.java:467-469` 转发 notify、`d.java:519-521` 转发写状态），GATT 读写走 `firmware/a.java`（BtGattHelper 队列）。

| # | 动作 | 目标 | 数据 | 说明/证据 |
|---|---|---|---|---|
| 1 | 遍历服务找 `f000ffc0`，取 `chars[0]`=FFC1(`B`)、`chars[1]`=FFC2(`C`, **`setWriteType(1)`=无响应**)、`A.get(1)`=FFC2(`D`) | — | — | `FirmwareUpdateDialog.java:581-613` |
| 2 | 使能 notify on `C`(FFC2) | FFC2 | CCCD | `:609-612` |
| 3 | 延时 120 ms → `e()`：`j()` + `i()` | — | — | `:614-616` |
| 4 | `j()`：使能 notify on `B`；写 1 字节 `00` 到 FFC1（查询镜像 A 信息，最多重试 5 次）；若返回 0 再写 `01`（查询镜像 B） | FFC1 | `00` / `01` | `:774-817` |
| 5 | 设备 notify FFC1 4 字节 → 解析 `ver=LE16(v0,v1)`、`len=LE16(v2,v3)`、`side = (ver&1)?'B':'A'` | — | — | `:528-542` |
| 6 | `i()`：写连接参数帧 8B 到 `D`(FFC2) | FFC2 | `08 00 0C 00 00 00 00 00` | `:764-765` |
| 7 | 延时 880 ms → 读文件到 `byte[262144]`，解析头 `[4..5]/[6..7]/[8..11]` | — | — | `:617-621`、`:693-714` |
| 8 | 比对「文件 side」与「设备上报 side」，不一致提示 `Incompatible image type!` | — | — | `:716-729` |
| 9 | `f()`：写 12 字节 Identify 帧到 `B`(FFC1)，随后每 1000 ms 发一个 49169 自检消息 | FFC1 | 12B | `:655-676` |
| 10 | 设备 notify FFC2 `LE16(块号)` → `c(block)`：写 18B 块帧到 `C`(FFC2，**无响应写**) | FFC2 | 18B | `:543-545`、`:835-900` |
| 11 | 块号自增；`block+1 >= total` → 完成（`fw_update_success_for_new_proc`） | — | — | `:870-890` |

旧实现的看门狗（`FirmwareUpdateDialog.java:415-439`）：每 1 s 比对「上次块号」，连续 3 次不前进 → 最多重发 3 次；若块号一直为 0 → 重新 `d()` 初始化。总超时 **30 分钟**（`:908-910`）。

### 3.5 超时 / 重试 / 流控（新实现）

| 机制 | 参数 | 证据 |
|---|---|---|
| 每次写的完成等待 | 阻塞在 monitor 上直到 `onCharacteristicWrite`（或断连/错误） | `ado.java:284-320` |
| 末尾块特殊等待 | 当「已发+16 ≥ 总长」时启动 **8000 ms** 倒计时；超时且不在末尾 → `bt callback time out` 并主动断开 | `ado.java:190-209,322-325` |
| CCCD 使能等待 | 同上 8000 ms 机制 | `ado.java:240-276` |
| 块间节奏 | **无固定延时**，完全由设备 notify 驱动 | `aee.java:122-130` |
| 重发 | 若设备重复请求同一块号 → 只记日志再次写入（`z` 记录上次块号） | `aee.java:151-161` |
| 结束时 | 固定延时 1500 ms 再报完成 | `aee.java:131` |
| MTU | **从不请求 MTU**（全量 grep `requestMtu` 0 命中）；帧 ≤18 B，默认 MTU 23 足够 | — |

### 3.6 伪代码（TI-FFC0，不可编译，仅供实现参考）

```text
function oad_ffc0(gatt, image):
    svc = gatt.service(0xF000FFC0); identify = svc.char(0xFFC1); block = svc.char(0xFFC2)
    if identify == null or block == null: fail(4102 "OAD SERVICE NOT FOUND")

    hdr4 = LE16(image[4..5]); hdr6 = LE16(image[6..7]); imgid = image[8..11]
    if len(image) % 4 != 0: fail(4108 "NOT WORD ALIGNED")
    if len(image) / hdr6 != 4: fail(4108 "bin size invalid", got len(image)/hdr6)

    progress(-2)
    write_cccd_notify(identify, timeout=8s)
    write_cccd_notify(block,    timeout=8s)
    write(block, hex"08 00 0C 00 00 00 00 00")        # 连接参数
    sleep(880ms)

    blockCount = hdr6 / 4
    requested  = -1                                    # 设备最近一次请求的块号
    sentLast   = 0                                     # 已写块数（写回调里递增）
    on_notify(block): requested = LE16(value); progressSecondary(requested*16)
    on_write(block):  sentLast = requested + 1; bytesSent(sentLast*16)

    write(identify, LE16(hdr4) + LE16(hdr6) + imgid + hex"FF FF FF FF")

    while requested != -1 and requested < blockCount:
        write(block, LE16(requested) + image[requested*16 .. +16))
        if requested == blockCount - 1:
            write(block, LE16(requested) + image[requested*16 .. +16))    # 末块重发
            if sentLast >= blockCount: break

    sleep(1500ms); progress(-6 completed)
```

---

## 4. 链路 B：Chip559 OAD（`F000FFD0`）—— 兼容固件通道

### 4.1 UUID 与角色

| 角色 | UUID | 方向 | 证据 |
|---|---|---|---|
| Service | `F000FFD0-0451-4000-B000-000000000000` | — | `adq.java:34`（`q`，public，被 `d.java:439` 用于 `setUsbCompat`） |
| 命令/Notify | `F000FFD1-0451-4000-B000-000000000000` | App→设备 **写**；设备→App **notify** | `adq.java:35`（`t`，`v`） |
| 块/控制 | `F000FFD2-0451-4000-B000-000000000000` | App→设备 **写**；设备→App **notify** | `adq.java:36`（`r`，`w`） |

### 4.2 命令帧（`z1/adp.java`，0x85 帧）

```java
// adp.java:13-27
frame[0] = 0x85;  frame[1] = payloadLen + 1;  frame[2] = cmd;
frame[3..] = payload;  last = Σ(frame[0..len-2]) mod 256;
```

| 命令 | 帧字节（无 payload 时） | 代码入口 | 用途（按调用处推断） | 证据 |
|---|---|---|---|---|
| `0x01` | `85 01 01 87` | `adp.b()` | 状态/版本查询（无文件模式下先发它到 FFD1） | `adp.java:9,33-35`、`adq.java:212-216` |
| `0x07` | `85 01 07 8D` | `adp.e()` | **收尾/生效**（写完块后连发 3 次到 FFD1） | `adp.java:11,45-47`、`adq.java:199-210` |
| `0x08` | `85 01 08 8E` | `adp.d()` | 未进 loader 时发送（疑为「跳引导」） | `adp.java:10,41-43`、`adq.java:226` |
| `0x0A` | `85 01 0A 90` | `adp.a()` | IAP 状态查询/握手 | `adp.java:7,29-31`、`adq.java:220,213-215` |
| `0x0B` | `85 01 0B 91` | `adp.c()` | 进入/确认 IAP | `adp.java:8,37-39`、`adq.java:224,232` |

**通知判别**（`adp.java:49-60` + `adq.java:76-124`）：

| 收到的 notify（在 FFD1/FFD2） | 判据 | 效果 |
|---|---|---|
| 长度 **2** | `length == 2` | `z = 2`；**同时当作块请求**：`B = LE16`（`getIntValue(FORMAT_UINT16,0)`），`progress.secondary(B*16)` |
| `len ≥ 4 && v[2]==0x0A && v[3]==0x03` | `adp.a()` | `z = 1`（loader 就绪） → 触发一次 `ACTION_NOTIFY_IAP_STATUS` 上报（`adq.java:128-137`） |
| `len ≥ 3 && v[2]==0x0B` | `adp.b()` | `z = 2`（已在 IAP） |
| `len == 6 && v[2]==0x01` | `adp.c()` | **兼容固件版本** = `DeviceVersionBean(v[3], v[4])` → `HJDevice.setCompatFwVer()`（`adq.java:96-104`） |
| 其它 | — | `Error block response` 日志，忽略 |

### 4.3 写入序列（`adq.java:156-193` / `212-278`）

| # | 动作 | 目标 | 数据 | 期望反应 | 失败/超时 |
|---|---|---|---|---|---|
| 0 | `getService(FFD0)`，`v=FFD1`，`w=FFD2` | — | — | 非空 | 空 → 4102（`adq.java:145-154`） |
| 1 | 使能 notify | FFD1 | CCCD `01 00` | `onDescriptorWrite` | 8s 看门狗（`ado.java:190-209`） |
| 2 | 使能 notify | FFD2 | CCCD `01 00` | 同上 | 同上 |
| 3 | 若有文件：`E = hdr6/4 = 2816`；**无文件**（仅查询）→ 跳到 §4.6 | — | — | — | `adq.java:163-168` |
| 4 | **IAP 状态机** `l()`：循环「sleep 2000 → 写 `0A` 到 FFD2 → sleep 1000 → 若 z==1 写 `0B` 否则写 `08`」直到 `z ≥ 1`；再「每 60 ms 写 `0B` 到 FFD2」直到 `z == 2` | FFD2 | 0x0A / 0x0B / 0x08 | 设备 notify：`0A,03` → z=1；`0B` → z=2；2 字节 → z=2 | **无超时、无重试上限**（死循环风险，§7.4） |
| 5 | `while (B == -1) m()`：写 12 字节 Identify 到 FFD2 | FFD2 | `00 20 00 2C 41 41 41 41 FF FF FF FF` | 设备 notify 2 字节（首个块请求）→ `B` 被赋值 | **无超时**（`adq.java:170-172`） |
| 6 | sleep 100 ms；记日志「> written identify success」 | — | — | — | `adq.java:173-174` |
| 7 | **块循环**：`while (B != -1 && B < E)` → sleep 20 → `n()` | FFD2 | 18B 块帧 | 设备 notify 下一块号 | 见 §4.4 |
| 8 | `n()` 内部：若「无新块请求」则只累加重试计数（≥10 抛 `adx("Cannot write success, after many retries", -1)`） | — | — | — | `adq.java:178-180,250-259` |
| 9 | 若检测到跳块（`B - D > 1`）→ 写 **18 字节 0xFF** 到 FFD2（补洞/中断标记） | FFD2 | `FF ×18` | — | `adq.java:263-268` |
| 10 | 末块（`B == E-1`）额外再写一次；`D >= E` 才跳出 | FFD2 | 18B | — | `adq.java:181-187` |
| 11 | `j()`：**3 次**「sleep 1000 → 写 `0x07` 到 FFD1」 | FFD1 | `85 01 07 8D` | 无（写回调即可） | `adq.java:199-210` |
| 12 | sleep 1500 → 进度 **-6** | — | — | — | `adq.java:189-192` |

```ascii
 App                                                   设备(Chip559)
  │  ── write CCCD(FFD1)=0100 ─────────────────────────▶ │
  │  ◀─────────────────────── onDescriptorWrite(0) ──── │
  │  ── write CCCD(FFD2)=0100 ─────────────────────────▶ │
  │  ◀─────────────────────── onDescriptorWrite(0) ──── │
  │        ... 2000 ms ...                               │
  │  ── write FFD2 = 85 01 0A 90 ──────────────────────▶ │  IAP 查询
  │  ◀────────── notify "…0A 03…"  (z=1, loader) ─────── │
  │  ── write FFD2 = 85 01 0B 91 ──────────────────────▶ │  进入 IAP
  │  ◀────────── notify "…0B…"      (z=2) ────────────── │
  │  ── write FFD2 = Identify(12B) ────────────────────▶ │
  │  ◀────────── notify LE16(块号=0) ─────────────────── │  首个块请求
  │        ... 20 ms ...                                 │
  │  ── write FFD2 = LE16(0)+data[0..16)  (18B) ───────▶ │
  │  ◀─────────────────────── onCharacteristicWrite ─── │
  │  ◀────────── notify LE16(1) ──────────────────────── │
  │  ── write FFD2 = LE16(1)+data[16..32) ─────────────▶ │
  │                        ⋮                             │
  │  ── write FFD2 = 18×FF   (若检测到跳块) ───────────▶ │
  │  ◀────────── notify LE16(E-1) ────────────────────── │
  │  ── write FFD2 = LE16(E-1)+data ───────────────────▶ │ ×2（末块重发）
  │  ── write FFD1 = 85 01 07 8D ×3 (间隔 1000ms) ─────▶ │  收尾
  │        ... 1500 ms ... → 进度 -6 (completed)         │
```

### 4.4 块传输的流控细节（`adq.java:64-124, 250-278`）

```text
B  = 设备最近请求的块号（notify LE16）
D  = 最近一次写成功后 B+1（写回调里设置）      # "已推进到"
C  = 上次实际写的块号（用于识别「重复请求同一块」）
F  = 「自上次写之后收到了新的块请求」标志
G  = 「检测到跳块」标志（B - D > 1）
A  = 连续「无新块请求」次数（≥10 → 抛错）
E  = 块总数（2816）
```

- 每轮：`sleep(20)` → `n()`。
- `n()`：
  1. `!F` → 只 `A++`，`sleep(40)` 返回（不写）。
  2. `F=false; A=0;` 复位 18B 缓冲。
  3. `G` → 写 18×`FF`（洞标记），`G=false`，返回（**本轮不写数据块**）。
  4. 填块数据：`buffer[0..1]=LE16(B)`，`buffer[2..17]=image[B*16 .. +16)`；`B == C` 只记「re-require block」日志；否则 `C=B`；写 FFD2。

### 4.5 伪代码（Chip559-FFD0）

```text
function oad_chip559(gatt, image, hasImage):
    svc = gatt.service(0xF000FFD0); cmd = svc.char(0xFFD1); blk = svc.char(0xFFD2)
    if cmd == null or blk == null: fail(4102)
    progress(-2)
    write_cccd_notify(cmd); write_cccd_notify(blk)

    E = hasImage ? (LE16(image[6..7]) / 4) : 0
    if E == 0:
        write(cmd, hex"85 01 01 87"); sleep(1000)
        write(blk, hex"85 01 0A 90")
        return                                   # 纯查询/兼容版本上报

    state = 0                                    # 0=未知 1=loader 2=IAP
    while state < 1:
        sleep(2000); write(blk, hex"85 01 0A 90"); sleep(1000)
        write(blk, state == 1 ? hex"85 01 0B 91" : hex"85 01 08 8E")
    sleep(60)
    while state != 2: write(blk, hex"85 01 0B 91"); sleep(60)

    while requested == -1:                       # 第一个块请求
        write(blk, hex"00 20 00 2C 41 41 41 41 FF FF FF FF")
    sleep(100)
    while requested != -1 and requested < E:
        sleep(20); program_block()

    for i in 1..3: sleep(1000); write(cmd, hex"85 01 07 8D")
    sleep(1500); progress(-6 completed)

  sub program_block():
      if not newRequestSeen: retries += 1; if retries >= 10: fail(-1); sleep(40); return
      newRequestSeen = false; retries = 0
      if requested - advanced > 1: write(blk, repeat(0xFF,18)); return      # 洞
      write(blk, LE16(requested) + image[requested*16 .. +16))
```

### 4.6 无文件模式（兼容固件状态查询）

`OADAndroidService.a(ctx, null, 1)` → `adu.java:362`（`intExtra != 0 && path == null`）→ 走完 §4.3 的 1~2 步后 `adsVar = null` → `adq.a(Intent)` 里 `E = 0` → `k()`：

```text
write(FFD1) = 85 01 01 87      # 查询
sleep 1000
write(FFD2) = 85 01 0A 90      # IAP 状态
```

设备应回 notify `…01…`（6 字节，`v[3],v[4]` = 兼容固件版本）与 `…0A 03…`（loader 状态）。UI 通过 EventBus `ACTION_NOTIFY_IAP_STATUS`（`adq.java:128-137`）与 `HJDevice.setCompatFwVer`（`adq.java:96-104`）展示。

> 该模式的**实际调用点**只有 `DeviceInfoActivity.checkChip559Status()`（`DeviceInfoActivity.java:159-165`），并且只在 `isUsbCompat()`（存在 FFD0）时才执行。

---

## 5. K3 V2 路径（`adj` / `adh` / `adl`）—— 0xFFF0 下没有 OAD 入口

### 5.1 结论

**`0xFFF0` 服务族里没有任何固件写入特征值**。K3 的 V2 策略（`adj → adh → adl`）只做四类写：

| 写通道 | UUID | 写入内容 | 是否固件 |
|---|---|---|---|
| 连接参数 | `0xFFF9` | `{12,0,12,0,3,0,100,0}` | 否（`adi.java:123-126`） |
| 手机类型 / 连接方式 | `0xFFF6` | 16 字节，`[0]=phoneType` | 否（`adi.java:115-120`） |
| 硬件参数（小块） | `0x2100` | `[-1, len, 块数, byte]` + 数据块（`A=16` 或 `70` 字节），≤250 字节 | 否（`adl.java:129-166`、`adl.java:240-256`） |
| 硬件参数（文件式） | `0x2102` | `[-1, 总长, 块数]` + `[0xEF, 块号]`+数据块，≤291 字节 | 否（`adl.java:168-213`） |

`adl`/`adi`/`adh`/`adj` 中出现的所有特征值均来自 `0xFFF0` 服务（`g.h..g.n`）与 `00002000-e619-…` 服务（`g.o..g.z`），**没有** FFC0/FFD0 的任何引用（grep `hjdevice.g.(o|p|q|r|s|t|u|v|w|x|y|z)` 共 19 处，全部在 `adl.java` 与 `aft.java`）。

### 5.2 K3 V2 的固件相关信息从哪来（升级前置）

| 信息 | 来源 | 解析器 | 证据 |
|---|---|---|---|
| 版本 / 镜像(A/B) / IC / git 版本 | **读 `0xFFF5`** 的应答 | `agi` (`VersionCodeV2Parser`)：`v0=value[3]`、`v1=value[2]`、`image=value[4]`(65='A'/66='B')、`ic=value[5]`、`v_git=BE16(value[9],value[8])` | `adi.java:102-106`（`b()` → `a(this.f)`，`f`=0xFFF5，`adi.java:82-84` 走 **read**）、`afv.java:14-17`、`agi.java:16-34` |
| checksumA/B | **仅 V1**：CMD 220 子帧 4（`0xAA`/`0xBB` + 两个 BE16） | `afb` (`FirmwareInfoParser`) | `afb.java:43-52,63-73` |
| 两代的取信息方式不同 | V1：**写** CMD 220 命令帧到 `0xFF04`（`aet(0/2/4)`，`ade.java:116-135`）；V2：**读** `0xFFF5` | V2 的 `agi` **不填** `checksumA/B`（保持构造初值 -1，`FirmwareInfo.java:53-56`），只有 `image` | `ade.java:116-135`、`adi.java:102-106`、`agi.java:24-33` |
| 0xFFF3 notify | 键鼠合帧 | `afw` | `aft.java:36-39` |

`isUsbCompat`（能否走 Chip559）在 `onServicesDiscovered` 里一次性确定（`d.java:439`），此后不再刷新。

### 5.3 结论性判定树（K3 完整版）

```ascii
广播名 "HJ K3 …"
  │
  ├─ 后缀 U### / D###  → devSubType 31/32 → 策略 adf（空策略）
  │      └→ OadActivity 匹配名称 → 用 fw_target_mode 选阶段 → 跑 FFC0 或 FFD0
  │
  └─ 常规
     ├─ 无 0xFF00 服务 → adj (V2)：读 0xFFF5 得版本/镜像/IC；无固件写通道
     └─ 有 0xFF00 服务 → adc (V1)：CMD 220 帧；无固件写通道
             │
             └── 用户点「升级」──▶ OadActivity / OADAndroidService
                          ├─ IS_CHIP559 == 0 → z1.aee → F000FFC0（dataImgA/B, imgAs/Bb/Bt）
                          └─ IS_CHIP559 != 0 → z1.adq → F000FFD0（dataCompatImg，44 KiB）
```

---

## 6. 多阶段编排（`OadActivity` 的 `g` / `h` 状态机）

`OadActivity` 用两个整型表达"第几阶段"：

- `h` = `com.handjoy.fw_target_mode`（默认 1）：**1 = 旧方式（单阶段）**，**4 = 新方式（4 阶段）**（`OadActivity.java:244`、`OadActivity.java:884-890`）。
- `g` = 当前阶段（`OadActivity.java:92` 初值 0）；阶段完成后 `OADAndroidService` 报 -6 → `l(String)` → 若 `!g()` 则 `u=true; x=false; b()`（重新扫描/重连）→ 再次 `a(false)`（`OadActivity.java:979-1006`）。

`findBinPath()` 的选片逻辑（`OadActivity.java:710-827`，按代码顺序）：

| 条件 | g 变更 | 目标文件 | 证据 |
|---|---|---|---|
| `y != 0`（兼容模式），无条件优先 | 不变 | `.../0x11/dataCompatImg<ver>.bin` | `:753-755` |
| `h==4 && (g==2 ‖ 版本以 "7." 开头)` | → 3 | `imgAs.bin` | `:756-759`、`:864-866` |
| 版本 == `"8.0.720"` | → 3 | `imgAs.bin` | `:760-763` |
| `g≤1` 且 **设备镜像 = B** 且 `!b(dev)`（IC 高位置位或版本<8.0.0） | → 1 | `dataImgA<ver>.bin`（`h==4` 时先查 `OldVersionUrls` 的 6.x/A 地址） | `:765-793` |
| 同上但 `b(dev)` 为真 | → **-1** | `test/King3_As_Equal.bin`（A==B 特例） | `:794-796` |
| `g≤1` 且 **设备镜像 = A**，`h==1` | → 1 | `dataImgB<ver>.bin` | `:800-803` |
| `g≤1` 且 **设备镜像 = A**，`h!=1` | → 2 | `imgBt.bin` | `:804-805` |
| 无 `FirmwareInfo`（已在 OAD 态）且（`g==3` 或 `h==4 && subType==31`） | → 4 | `imgBb<ver>.bin` | `:807-815` |
| 无 `FirmwareInfo` 且 `subType==32` | → 1 | `<0x10>/dataImgB<ver>.bin`（**注意用的是 IC=16 目录**） | `:816-826` |

`b(HJDevice)`（`:868-870`）= `(IC 高位==0x10000000) || 版本<8.0.0` 的取反 → 即「是否属于旧制式」。

```ascii
新方式（h=4）4 阶段流水（每阶段一次连接）
  ┌──────────┐  写 dataImgA   ┌──────────┐  写 imgBt   ┌──────────┐  写 imgAs   ┌──────────┐  写 imgBb   ┌──────────┐
  │ g=0 连接 │ ─────────────▶ │ 设备重启  │ ──────────▶ │ 设备重启  │ ──────────▶ │ 设备重启  │ ──────────▶ │ g=4 完成 │
  │ 镜像=B   │  (FFC0, 12+18B)│ g=1 镜像=A│  (FFC0)     │ g=2      │  (FFC0)     │ g=3      │  (FFC0)     │ 弹窗提示 │
  └──────────┘                └──────────┘             └──────────┘             └──────────┘             └──────────┘
        ▲                          │                        │                        │
        └──── 断开→扫描(10s 周期)→按地址后 12 位匹配→重连 ◀──┴────────────────────────┘
             OadActivity.java:400-425, 129-153, 196-227
```

> 阶段推进依赖「设备重启后改名/换服务，App 重新扫描并按 `地址.substring(3)` 或型号名匹配」（`OadActivity.java:230-232`）。**设备端每个阶段暴露什么名字/服务，静态无法判定 → 未确认。**

---

## 7. 风险点（按严重度排序）

### 7.1 【高】无写回校验，完成 ≠ 成功

- `OADAndroidService` 在**写完最后一块后固定 1500 ms 即报 `-6 completed`**（`aee.java:131-133`、`adq.java:189-192`），**没有任何回读/CRC/版本比对**。
- `checksumA/B` 来自设备（§2.5），升级流程**从不使用**。
- UI 侧还有更糟的兜底：进度 ≥99% 时收到任何错误 → **直接调用 `l(str)`（当成功处理）**（`OadActivity.java:1045-1048`）。
- 阶段完成判定只看进度码（`OadActivity.java:979-1006`），不复查设备版本。

### 7.2 【高】断电/断连：无断点续传，无 A/B 双 bank 的证据

- 代码里存在「镜像 A / 镜像 B」概念（`FirmwareInfo.image`、`ads` 的 `(a&1)`、设备上报 `0xAA/0xBB`），App **按设备当前所处镜像选择写"另一侧"**（`OadActivity.java:765-805`），这是「双镜像」的**间接**证据。
- 但：**没有** bank 切换指令、没有"校验后切换"步骤、没有回滚分支；**App 端无法保证变砖保护**。
- 断连即 abort：`adu.java:465-471`（`adr` → `a(gatt)` 清理并报 4096）、`ado.java:190-209`（看门狗 → `k.b(gatt)` 主动断开）。
- 重连后 `findBinPath` 会**重新选阶段**（`g` 保存在内存的 Activity 字段里，进程被杀即丢），**不会续写同一镜像的中间块**。
- → 是否变砖取决于设备 bootloader 的 A/B 机制，**App 侧没有任何保证**（未确认设备端行为）。

### 7.3 【高】写失败静默

`ado.a(char, bytes, writeType, suppressError)` 的等待只看 `this.c`（任意回调置位），而 **`this.n`（错误码）只在 read / descriptor 回调里被赋值**（`ado.java:44-90`：读回调 `:52`、描述符读 `:70`、描述符写 `:82`）；`onCharacteristicWrite` 的状态码**只打日志**（`adq.java:64-73`、`aee.java:57-67`）。因此：**GATT 写返回非 0 时不会抛错，流程继续，最终仍报"完成"**。

### 7.4 【中高】Chip559 状态机没有超时

三处无上限循环（`adq.java:170`、`adq.java:218-235`）：

```text
while (this.z < 1) { sleep(2000); write(0x0A); sleep(1000); ... }   // 设备不响应 → 永久
while (this.z != 2) { write(0x0B); sleep(60); }                     // 同上
while (this.B == -1) { write(identify); }                            // 紧循环刷写 identify
```

唯一退出路径是 GATT 异常/断连。`while (B == -1) m()` 还会把 12 字节 identify 帧**无间隔地连续写**（GATT 有响应，速率受连接间隔限制）。

### 7.5 【中】Chip559 镜像大小硬编码 45056

`ads.java:16-24`：`chip559 != 0` 时完全忽略真实文件长度，一律按 45056 字节、2816 块处理；`aeh.java:20-23` 以 `0xFF` 预填缓冲 → 文件短则尾部补 `0xFF` 一起烧进去，文件长则截断。`adu.java:513-520` 的两条校验在此分支恒真（`45056%4==0`、`45056/11264==4`），**等于没有校验**。

### 7.6 【中】版本比较函数缺陷

`firmware/b.java:132-167`：

```java
for (i = 0; i < min(len); i++) {
    if (a[i] <= b[i]) return true;    // ← 只要某一段 a<=b 就返回 true
    if (a[i] <  b[i]) return false;   // ← 死代码（上一行已覆盖）
}
```

后果：`b.a("8.0.0", "5.2.1") = true`、`b.a("8.0.0","9.0.0") = true` → 几乎所有输入都返回 true。它被用于①文件命名新旧制式选择（`firmware/b.java:123-125`）②"是否需要新版写入方式"（`FwSelectActivity.java:258`）③阶段选择（`OadActivity.java:784`）。复刻时**不要照抄**，需明确"到底想要什么语义"。

### 7.7 【中】镜像上限 262140 字节

`hdr[6]` 为 LE16 且 `size = hdr[6]*4` → 最大 262140 B；旧 Dialog 的缓冲 `byte[262144]`（`FirmwareUpdateDialog.java:89`）与之对应。超出即静默错误。

### 7.8 【低中】旧 Dialog 的 30 分钟总超时与 15 分钟判据

`FirmwareUpdateDialog.java:908-910`：`now - f > 1800000` 才判超时；中途断连只判 `M || O < 0`（`:548-557`）。

### 7.9 必须在真机上先验证的项

1. K3 在**常规态**是否同时暴露 `F000FFC0` 与 `F000FFD0`（决定哪个入口能用）。
2. Chip559 的 `0x08 / 0x0A / 0x0B` 与设备响应的**真实对应关系**（当前只有调用顺序，无设备端文档）。
3. 「写身份帧后首个块请求是否必定在 '写回调' 之前到达」（决定 §3.6 的循环是否会被跳过——这是 TI 链路新实现的**竞态缺陷**：`aee.java:122` 的 `y != -1` 条件在首个 notify 迟到时会直接跳过整个块循环然后报完成）。
4. 8 字节连接参数帧写到 **FFC2/FFD2**（块特征值）后设备端的真实动作。
5. `identify` 帧中 `hdr[4]`（0xAA/0xBB）与 `hdr[8..11]` 的确切语义（只知被原样转发）。
6. 4 阶段流程中每个阶段设备的广播名/服务集合。
7. 兼容固件 FFD0 写入**中断后**设备是否能自动回到应用态（`ACTION_NOTIFY_IAP_STATUS` 的 2 值路径，`DeviceInfoActivity.java:178-181` 提示"已中止并回退"）。

---

## 8. 对鸿蒙复刻的建议

### 8.1 结论

- **可以纯 GATT 平移**：链路 A（FFC0）与链路 B（FFD0）都是标准 GATT 写 + notify，不依赖任何 Android 私有 API。
- **不可平移**：USB OAD（`UsbOadActivity` + `ajq/akf` 走 **AOA（Android Open Accessory）**，`ajp.java:36` `UsbManager.getAccessoryList()`），鸿蒙 ArkTS 无 AOA accessory 对应能力 → **放弃**。
- 依赖 Android 但**可以替代**的：`IntentService` + 前台通知、`BluetoothGatt` 回调换绑（`f.setGattCallback`）、`createBond`/HID、`gatt.refresh()` 隐藏 API（`adu.java:655-668`）。

### 8.2 能力映射

| Android 用法 | 证据 | HarmonyOS（`@ohos.bluetooth.ble`） |
|---|---|---|
| `getService / getCharacteristic` | `aee.java:103-109` | `GattClientDevice.getServices()` 后自行遍历 |
| `setCharacteristicNotification` + 手写 CCCD `0x2902` | `ado.java:231-239` | `setCharacteristicChangeNotification(char, enable)`，**无需手写 CCCD** |
| `writeCharacteristic(char.setValue + setWriteType)` | `ado.java:284-293`（强制 `WRITE_TYPE_DEFAULT=2`）；旧实现块写 `WRITE_TYPE_NO_RESPONSE=1`（`FirmwareUpdateDialog.java:607`） | `writeCharacteristicValue(char, value, GattWriteType)` |
| `onCharacteristicChanged` | `ado.java:76-124` | `on('BLECharacteristicChange')` |
| 8s 看门狗 / 阻塞等待 | `ado.java:190-209,284-320` | 用 `setTimeout` + Promise 重写，**不要**照搬阻塞模型 |
| `Handler.postDelayed` 阶段编排 | `OadActivity.java:400-425` | `setTimeout` / 定时器 |

### 8.3 MVP（最小可用，建议先做这一个）

| 项 | 范围 | 理由 |
|---|---|---|
| 只做**链路 A 单阶段** | 设备已是 OAD 态（subType 31，名字 `…U###`）→ 直接写 `imgBb<ver>.bin` | 无需 4 阶段编排、无需重扫，风险最小 |
| 连接参数帧 + Identify + 块循环 | 全部照 §3.3 | 纯 GATT，17 行核心逻辑 |
| 前置诊断（只读） | 读 `0xFFF5` 取版本/镜像/IC（对应 `agi`），以及探测 `FFC0/FFD0` 是否存在 | 不写设备，零风险，可先上线 |
| 失败处理 | 任何异常 → 提示"升级未完成，请重新连接后重试"，**不要**报成功 | 见 §7.1/7.3 |
| 不做 | Chip559（FFD0）、4 阶段、USB、旧 Dialog 兼容分支 | 状态机/竞态未验证 |

### 8.4 完整实现相对 MVP 多出的部分

| 增量 | 说明 | 风险 |
|---|---|---|
| 多阶段编排（h=4，g=0..4） | 阶段间断开→扫描→按地址后 12 位匹配→重连 | 中（依赖设备改名规则） |
| Chip559 兼容固件通道 | §4 全套 + 44 KiB 硬编码 + 无文件查询模式 | **高**（无超时、写失败静默） |
| 下载与版本管理 | `version/upgrade/get`、`history`、本地命名、MD5/长度校验 | 中（接口可用性、版本比较语义） |
| 设备状态刷新 | `ACTION_NOTIFY_IAP_STATUS` 语义（1=loader, 2=IAP/中止） | 中 |
| 旧 Dialog 的 `0x00/0x01` 镜像查询 | 只读 1 字节命令 → 4 字节应答，可用于升级前确认目标侧 | 低（建议纳入 MVP） |

### 8.5 给鸿蒙侧的实现顺序建议

```text
1) 只读诊断：连接 → 探测 FFC0/FFD0 → 读 0xFFF5 → 显示 版本/镜像/IC/IC 是否 17
2) 链路 A 单阶段写入（真机灰度，带完整日志：每块号、每写状态码）
3) 加"升级前后版本比对"作为唯一的成功判据（不要信进度码）
4) 再评估是否要做 4 阶段与 FFD0
```

---

## 9. 未确认清单（含检索范围）

> 检索范围（全部逐行或全量 grep）：`re/android/jadx/sources/z1/*`（ad*、ae*、af*、zs、zv、all、aej、aeh、aag、aj*、ak*）、`re/android/jadx/sources/com/handjoy/utman/firmware/*`、`com/handjoy/utman/hjdevice/*`、`com/handjoy/utman/db/**`、`com/handjoy/utman/beans/Upgrade.java`、`re/android/jadx_extra/sources/**`（对 `oad|firmware|FFD0|FFC0|dfu` 全量 grep，仅命中无关的 `broadcast`/`load`/`bin` 下载列表）、`re/android/apk/`（无 values 资源未解码，未使用 `resources.arsc` 中的 UI 文案作为证据）。

| # | 未确认项 | 已检索范围 / 为何无法确认 |
|---|---|---|
| 1 | K3 常规态实际暴露哪些 OAD 服务（FFC0/FFD0/两者） | 纯设备端行为；代码只有"探测存在性"（`d.java:439`、`aee.java:103-109`） |
| 2 | Chip559 命令 `0x01/0x07/0x08/0x0A/0x0B` 的设备端语义 | 只有调用顺序（`adq.java:199-241`），无注释无文档；类名 `Chip559CmdResolver` 不含语义 |
| 3 | 8 字节帧 `08 00 0C 00 00 00 00 00` 的设备端语义 | 两处实现（`aee.java:136-138`、`FirmwareUpdateDialog.java:764-765`）只写不解释；旧代码注释仅 "set connection:" |
| 4 | identify 帧 `hdr[4]`/`hdr[8..11]` 的语义 | 只被原样转发（`adt.java:6-12`）；Chip559 路径被硬编码成 `"AAAA"` |
| 5 | 4 阶段与设备改名/服务变化的对应 | `OadActivity` 只按名字/地址匹配（`:230-232`），不解析后缀 |
| 6 | `IS_CHIP559 = 2` 与 `1` 的差异 | 全代码只做 `!= 0` 判定（`adu.java:337,629`、`OadActivity.java:296,388,619,706`） |
| 7 | `devSubType` 后缀 3 位十六进制的编码含义 | 只做正则匹配（`hjdevice/a.java:100-106`），从不解析 |
| 8 | 官方 App 是否对 FFC0 镜像做整包 CRC | `aee.java`/`FirmwareUpdateDialog.java` 全量检索无 CRC/CheckSum 计算调用 |
| 9 | `OldVersionUrls.queryUrlA` 的 6.x 兼容地址何时入库 | 只查到读取（`OadActivity.java:771-776`），写入点未在本次范围内定位 |
| 10 | 阶段 -1（`test/King3_As_Equal.bin`）的完整触发条件 | 依赖 `b(HJDevice)` 与"版本 8.0.0"比较，而该比较函数本身有缺陷（§7.6） |

---

## 10. 证据索引（快速定位）

| 主题 | 文件:行 |
|---|---|
| 名称→子类型 / IC / 型号 | `com/handjoy/utman/hjdevice/a.java:34-43,45-69,71-98,100-106` |
| 策略选择（含 31/32 → adf） | `com/handjoy/utman/hjdevice/d.java:255-313` |
| 0xFF00 缺失 → V2 判定 & `setUsbCompat` | `d.java:427-440` |
| OAD 空策略 | `z1/adf.java:14-27` |
| OAD 服务选择（adq vs aee） | `z1/adu.java:628-634` |
| OAD 服务入口/intent/extras | `z1/adu.java:275-282,325-341,433-464` |
| 镜像加载与校验 | `z1/adu.java:513-520`、`z1/ads.java:14-30` |
| TI-FFC0 实现 | `z1/aee.java:16-18,101-161` |
| Chip559-FFD0 实现 | `z1/adq.java:34-36,64-124,128-278` |
| Chip559 命令帧 | `z1/adp.java:7-27,49-60` |
| Identify 帧 | `z1/adt.java:6-12`、`z1/aej.java:31-48`、`z1/aeh.java:20-23` |
| 写/等/超时基类 | `z1/ado.java:33-141,186-209,220-325` |
| 旧 Dialog（TI-FFC0 事件驱动版） | `firmware/FirmwareUpdateDialog.java:576-638,641-676,693-772,774-817,835-900` |
| 旧 Dialog GATT 队列 | `firmware/a.java:136-221,244-437`、`firmware/BluetoothLeService.java:161-228,290-451` |
| 阶段编排 / 选片 | `firmware/OadActivity.java:242-244,293-301,334-384,566-616,618-667,700-717,710-827,844-870,979-1006,1022-1052` |
| 进度/错误广播 | `z1/adu.java:688-830`、`z1/aed.java:52-215` |
| 下载服务 | `firmware/HjFwDownloadService.java:105-184,306-345,347-388,443-520` |
| 文件命名/版本比较 | `firmware/b.java:76-125,132-167,208-248` |
| 目录与 API 基址 | `z1/zs.java:33-34,51-84` |
| URL/路径/版本拼接、MD5 | `z1/zv.java:26-28,43-47,49-66,419-432` |
| 库表（chipType / binA_md5） | `db/entity/FwInfo.java:13-37`、`db/dao/FwInfoDao.java:26-27`、`db/dao/OldVersionUrlsDao.java:18-19` |
| 接口定义 | `z1/ahi.java:22-36` |
| 版本/镜像上报解析 | `z1/agi.java:16-34`、`z1/afb.java:43-73`、`packet/v1/FirmwareInfo.java:33-36` |
| OAD 错误码表 | `hjdevice/c.java:123-162`、`hjdevice/j.java:5-21` |
| USB OAD（AOA，Android 专有） | `firmware/UsbOadActivity.java:126-198`、`z1/ajq.java:83-93`、`z1/akf.java:22-43`、`z1/ajv.java`、`z1/ajz.java`、`z1/akg.java:14` |
| 三星 Note9 兼容开关 | `z1/aag.java:53-55`、`firmware/FwSelectActivity.java:261` |
