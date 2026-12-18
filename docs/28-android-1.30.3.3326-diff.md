# 28 · 安卓基准升级至 `v1.30.3.3326` 对比与 D4 幽眼分析（2026-12-17）

> 新基准 APK：`apps/android/zhiwan_1.30.3.3326.apk`（`1.30.3.3326_204c3bc`，包名 `com.zz.a`，35.94 MB，MD5 `ef5ae1e7fcbf60f147be3eda4cb567d6`，HandJoy 官方原签名指纹 `AB4C7EBD357A012C409A3D8ACC387FC01EFF38D4`）。
> 早期归档 APK：`apps/android/zhiwan.apk`（`1.30.2.1839_1552488`，包名 `com.sta.mz`，21.06 MB，同证书签名），保留不覆盖作历史对照。
> 本仓库 `re/android/` 反编译产物及后续参考均**以新包 `1.30.3.3326` 为准**。

---

## 1. 结论速览

| 维度 | `1.30.2.1839` → `1.30.3.3326` 变化 | 对鸿蒙端（K3 / D4）的影响 |
|---|---|---|
| **BLE V1/V2 协议** | 服务 UUID（`0xFF00`/`0xFFF0`/`0x2000`）、0x67 帧、V2 解析器、`KeyCode` 键码表**完全一致** | ✅ 现有 `HjProtocol`/`HjBleCentral` 协议栈无需修改，与新包逐字节对齐 |
| **逍遥模式（BLE）** | 对 K3/D3/D4/Tmax BLE 设备：分块（16/70）、上限（291/250）、`0x2102`/`0x2103`/`0x2010`/`0x2011`/`0x2100`/`0x2006`、`Header` 版本字节 `2` 及指令流 opcode **无变化** | ✅ `XiaoyaoCodec` / `EditCodec` / `MacroCodec` 及 M 空间写入结论继续有效 |
| **新增设备** | 新增 **USB Host** 外设 **`K5`（387）/ `K6`（388）/ `New K5`（389）** 及专属 AI 压枪/宏/MOBA 编码分支 | ℹ️ 属有线 USB 设备（`isUsbDevice()=true`），不走 BLE 通道 |
| **D4 幽眼** | ① `DeviceNameUtils.a(HJDevice)`（`a.java:150-152`）**新增 `"D4"`**；② `DeviceTypeWrap.f()`（`b.java:128`）显示名从 `"幽眼"` 改为 `"D4"`；③ USB AOA 连接重整为 `afv` + `afs`（`deviceType=259`, `deviceIC=19`, `deviceName="D4"`） | ✅ **BLE 模式 D4（`HJ D4` / 精确 `"D4"`）已归入 `type=3`、`V2D3Strategy (aaa)` 与 K3 同族支持**；USB AOA 有线模式属 Android Accessory 专有通道 |
| **内置预置** | `assets/touchdata/*` 仍为 28 个包目录，**逐文件 MD5 完全相同** | ✅ `catalog/` 与 `rawfile/presets/` 无需因新包重导 |
| **包体膨胀来源** | 21.06 MB → 35.94 MB：新增 `assets/72d26a1efdc76abbff3626a4ed829aaa`（CV 枪械识别模板）、`com.handjoy.cvdetect`、`hjdevice.oad.*` 与过检测随机包名 `com.zz.a` | — |

---

## 2. 新增设备与新特性明细（1.30.3.3326）

### 2.1 设备识别表新增项（`hjdevice/a.java:70-106`、`b.java:39-139`）

| 蓝牙/设备名 | `deviceType` | `DeviceTypeWrap` (`b.java:107-139`) | 接入通道 | 源码证据 |
|---|---|---|---|---|
| `K5` | `387` (`256 + 131`) | `11` → `"K5"` | USB Host (`afx.java`) | `a.java:99-100`、`z1/afv.java:63-66` |
| `K6` | `388` (`256 + 132`) | `13` → `"K6"` | USB Host (`afx.java`，PID `19254`) | `a.java:101-102`、`z1/afv.java:59-62` |
| `New K5` | `389` (`256 + 133`) | `14` → `"New K5"` | USB Host (`afx.java`，PID `19255`) | `a.java:105`、`z1/afv.java:55-58` |

> 上述 3 个型号 `isUsbDevice()`（`(deviceType & 256) != 0`，`HJDevice.java:137-139`）均为 `true`。

### 2.2 USB 新固件协议扩展（不影响 BLE 设备）

- **`HeaderConverter`（`z1/zb.java:22-29`）**：包头偏移 `2` 的版本字节由旧版固定写 `2` 细化为：
  - `DeviceVersionUtils.c(f)`（`K6/K7 ≥ 31.10.178` 或 `K5 ≥ 31.10.496`）→ **`4`**；
  - 否则若 `f.isUsbDevice() && version ≥ 8.10.10` → **`3`**；
  - **其余（含全部 BLE 设备 K3/D3/D4/Tmax）→ 仍为 `2`**。
- **`KeysConverter`（`z1/zc.java`）**：新增 `HjKeyEvent.KEY_KEY_CROSS_MOUSE=10009`、`KEY_GAME_HREO_CENTER=10010` 及 USB 扩展编码分支（`240`、`241`、`type 26/27`、K5/K6/K7 `repeat` 公式 `(50-freq)*5`、`withShoot` 联动等），均受 `f.isUsbDevice()` / `f.isK5K6K7()` / `c.c(f)` / `c.d(f)` 门控，**不改变 BLE 编码**。
- **`MacroKeyBean.MACRO_KEY_LIMIT`（`z1/acx.java:32`）**：USB 设备上限提高到 `10` 个宏，**BLE 外设仍保持 `5` 个**（与鸿蒙 `EditorPage.MACRO_KEY_LIMIT = 5` 一致）。

---

## 3. D4 幽眼专题分析

结合用户持有的 **D4 幽眼**，对 `1.30.3.3326` 源码做专项核对如下：

1. **BLE 无线模式**：
   - `DeviceNameUtils.c(String)`（`a.java:81`）：`"HJ D4       "` → `deviceType = 3`（与 `HJ kmax`、`HJ D3` 同族）；
   - 连接策略（`hjdevice/e.java:301-309`）：`deviceType == 3` 且为 V2（`0xFFF0`）时走 `V2D3Strategy`（`z1/aaa.java`）+ `V2D3Parsers`（`z1/abt.java`），订阅 `0xFFF3`，初始化时读取 `0xFFF7`（PhoneType）；V1 时走 `zw.java`；
   - `DeviceNameUtils.a(HJDevice)`（`a.java:150-152`）：旧版 `1839` 仅匹配 `"HJ D3", "HJ K3", "HJ tmax"`，**新版 `3326` 补入了 `"D4"`**；
   - `DeviceTypeWrap`（`b.java:43-44, 128`）：若设备名精确等于 `"D4"` 则 `wrapType = 10`，显示名在 `3326` 由 `"幽眼"` 规范为 `"D4"`（中文名「幽眼王座」见 `strings.xml` `nick_name_youyan`）；
   - 逍遥配置与压枪：与 K3 一样受 `DeviceNameUtils.e`（`a.java:133-135`：`HJ K3 / HJ D3 / HJ D4 / HJ tmax`）及 `type ∈ {3, 6}`（`DeviceInfoActivity.java:643-646`）覆盖，支持 `0x2102` / `0x2103` / `0x2010` / `0x2011` / `0x2100`。
   - **鸿蒙端同步微调**：在 [HjConst.ets](../entry/src/main/ets/common/HjConst.ets) 中除原有的 `HJ D4` 前缀匹配外，补充精确名称 `'D4'` 识别为 `type=3 / label='D4'`，并在手动型号候选列表中加入 `D4`。
2. **USB AOA 有线模式（Android Accessory）**：
   - 当 D4 通过 USB OTG/Accessory 直连安卓时，`afv.java:38-50` + `afs.java`（`AccessoryCommunicator`）构造 `HJDevice(this)`，固定 `deviceType = 259`（`256 + 3`）、`deviceName = "D4"`、`deviceIC = 19`，走 `UsbConnectionStrategy`（`z1/afz.java`）。
   - 该通道依赖 Android 专有的 `UsbManager.openAccessory`（AOA 协议）。本条为 2026-12-17 当时的鸿蒙端状态（仅 BLE GATT 接入）；USB AOA 支持已随后在 2026-12-18 的统一设备模型改造中落地，见 [docs/35](35-unified-device-refactor.md)。

---

## 4. 核心类名对照表（`1.30.2.1839` → `1.30.3.3326`）

由于 `1.30.3.3326` 重新进行了混淆，旧版记录中引用到的主要协议与连接类在新包中的对应关系如下：

| 语义（compiled from） | `1.30.2.1839` | `1.30.3.3326` |
|---|---|---|
| `DeviceNameUtils` | `hjdevice/a.java` | `hjdevice/a.java` |
| `DeviceTypeWrap` | `hjdevice/b.java` | `hjdevice/b.java` |
| `GattError` | `hjdevice/c.java` | `hjdevice/d.java` |
| `HJDeviceConnection` | `hjdevice/d.java` | `hjdevice/e.java` |
| `HJDeviceManager` | `hjdevice/f.java` | `hjdevice/g.java` |
| `HJDeviceUtils`（UUID 表） | `hjdevice/g.java` | `hjdevice/i.java` |
| `HidProfileManager` | `hjdevice/h.java` | `hjdevice/j.java` |
| `KeyCode` | `hjdevice/i.java` | `hjdevice/k.java` |
| `UtmanKeyCodeTranslator` | `hjdevice/k.java` | `hjdevice/n.java` |
| `V2D3Strategy` / `V2DeviceStrategy` / `V2King3Strategy` | `z1/adh` / `adi` / `adj` | `z1/aaa` / `aab` / `aac` |
| `V2TmaxStrategy` / `V2XiaoyaoStrategy` / `XMaxV2Strategy` | `z1/adk` / `adl` / `adn` | `z1/aad` / `aae` / `aag` |
| `V1DefaultStrategy` (`NProStrategy`) | `z1/ade` | `z1/zx` |
| `V2D3Parsers` / `V2K3Parsers` / `V2XmaxParsers` | `z1/aft` / `afu` / `afv` | `z1/abt` / `abu` / `abv` |
| `D3KeyMouseV2Parser` / `KeyMotionV2Parser` / `TmaxKeyMotionV2Parser` | `z1/afw` / `afy` / `afz` | `z1/abw` / `aby` / `abz` |
| `GunConfigReader` / `GunReader` / `Map1V2Reader` / `Map2V2Reader` | `z1/agb` / `agc` / `agd` / `age` | `z1/acb` / `acc` / `acd` / `ace` |
| `SpaceLengthReader` / `VersionCodeV2Parser` / `SerizeNoV2Parser` | `z1/agh` / `agi` / `agg` | `z1/ach` / `aci` / `acg` |
| `ConfigTransfer` / `ConfigWriteParams` / `ConfigReadParams` / `ConfigTransferHelper` | `z1/abt` / `abw` / `abu` / `acv` | `z1/ys` / `yv` / `yr` / `yt` |
| `HeaderConverter` / `DirectionConverter` / `KeysConverter` / `MotionConverter` / `MouseConverter` | `z1/acc` / `aca` / `acd` / `ace` / `acf` | `z1/zb` / `yz` / `zc` / `zd` / `ze` |
| `MacroTransfer` / `MacroWriteParams` | `z1/abx` / `aby` | `z1/yw` / `yx` |
| `HJUsbDeviceConnection` | `z1/ajp` | `z1/afv` |
