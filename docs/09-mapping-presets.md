# 键位映射预设：数据层 + 内置预设（实现说明）

> 目标：在鸿蒙工程 仓库根 里实现「键位映射预设」的**纯逻辑 + 资源**数据层，供 UI 直接调用。
> 上游规格：`docs/03-mapping-model.md`（映射 JSON schema 与引擎逆向）。本文只讲**已实现的数据层**，不重复引擎细节。
> 样本来源：`re/android/apk/assets/touchdata/<包名>/default.d`（28 个游戏目录、111 行出厂预设；经 2026-12-17 校验，`1.30.3.3326` 与 `1.30.2.1839` 逐文件 MD5 完全一致）。
> 文档日期：2026-12-12。
>
> **现行口径（2026-12-19，#195）**：内置目录为 **5 款游戏 / 10 份预置 / 182 个键位** —— `pubgmhd`、`hyxd`、`cf`、`mrzh`、`chicken`（各 16:9 + 18:9）。`pubgm`（绝地求生：全军出击）、`zjz`（终结者2：审判日）、`lx12`（量子特攻）三款已停运游戏及其 6 份预置已删除。本文 §4、§7、§9 中「5 个 / 84 键 / 20 条断言」及 pubgm/lx12/zjz 样本是 2026-12-12 建层时的历史记录，不再代表现行内置目录；当前目录、计数与哈希以 `catalog/README.md` 为准。

---

## 0. 结论速览

| 项 | 结果 |
|---|---|
| 交付代码 | `mapping/` 目录（`CatalogModel` / `CatalogSync` / `PresetLibrary` 等）+ 10 份内置预设 JSON（`rawfile/presets/`）+ 本文 |
| 内置预设 | **10 个**（pubgmhd / hyxd / cf / mrzh / chicken 各 16:9 + 18:9），共 182 个键位（2026-12-19 #195 后；建层时为 5 个 / 84 键） |
| 无损度 | 对真实 `.d` 行做到**解析 → 序列化逐字节还原**（`direction`/`mouse`/`endX` 哨兵/未知字段全部保留） |
| 自检 | 33 条断言（`runPresetSelfTest()`，2026-12-15 扩充 3 段/选行/缺省值一致性）+ 可选 `runPresetLibrarySelfTest(rm)`；Node 24 跑**工程源码本身**实测 **33/33 全通过** |
| 构建 | `cd .; devecocli build` **通过**（exit 0，详见 §9） |
| 注意 | `PresetSelfTest.ets` / `PresetLibrary.ets` 当前未被页面 import，常规构建不会编译它们（见 §7.1 提醒） |

---

## 1. 目录结构与交付边界

```
entry/src/main/ets/mapping/
  MappingTypes.ets     数据模型（MappingKey / MappingPreset / PresetParseResult）+ 取值域常量 + 控件类型枚举
  PresetCodec.ets      `.d` 文本 <-> MappingPreset <-> JSON 的解析/校验/回写
  PresetLibrary.ets    rawfile 内置预设的枚举与加载（resourceManager 显式传入）
  PresetSelfTest.ets   断言集（runPresetSelfTest / runPresetLibrarySelfTest）

entry/src/main/resources/rawfile/presets/
  pubgmhd.json  pubgmhd_18x9.json  hyxd.json  hyxd_18x9.json  cf.json  cf_18x9.json
  mrzh.json  mrzh_18x9.json  chicken.json  chicken_18x9.json

docs/09-mapping-presets.md   本文
```

**不修改**：`pages/**`、`ble/**`、`protocol/**`、`common/**`（由并行任务维护）。
本层只**只读引用** `protocol/HjKeyEvent.ets` 的 `HjKeyCode`（键码 → 可读名）。

---

## 2. 数据模型（`MappingTypes.ets`）

### 2.1 三个契约类

| 类 | 字段 | 说明 |
|---|---|---|
| `MappingKey` | `id` / `type` / `keyRaw` / `keyName` / `x` / `y` / `extra` | 单键位；`x,y` 为 5760×3240 虚拟坐标（**原样保留，不做像素换算**） |
| `MappingPreset` | `device` / `ratio` / `title` / `game` / `keys` / `rawJson` / `hasRatio` | 一份预设 = `default.d`（或 custom.d）的一行；`hasRatio=false` 表示 3 段 custom.d 行（无比例段，`ratio=''`），`serialize` 按它回写 3/4 段 |
| `PresetParseResult` | `ok` / `error` / `preset` / `warnings` | 解析结果 |

> `warnings: Array<string>` 是**附加字段**（契约未列）。用于「不致命但需要提示」的情况：出厂数据越界、未收录键码、未知控件类型。UI 侧已按 `result.warnings.length` / `result.warnings[0]` 使用。

### 2.2 字段语义（易踩坑点）

| 字段 | 真实语义 | 坑 |
|---|---|---|
| `MappingKey.keyRaw` | 源 JSON 的 **`keyCode`** 字段，取值域是 `HjKeyEvent` **内部键值**（如 25=鼠标左键、133=左Alt），不是 BLE 帧里的设备原始码 | 契约把它叫「设备原始键码」，本层按契约命名，但**语义严格等于 `keyCode`**，因此可直接 `HjKeyCode.nameOf(keyRaw)` |
| `MappingKey.extra` | 键对象里除 `id`/`keyCode`/`onDown.type`/`onDown.x`/`onDown.y` 外的**全部内容**（`attribute.onUp`、`onDown.endX/endY`、`devType`、`entity`、`switchExtra`、`support`、`points`…） | 第二点 `endX/endY` 只在这里；回写时自动合并回去 |
| `MappingPreset.rawJson` | 原始 JSON 文本 | `serialize()` 以它为底板，才能保留 `direction`/`mouse` 等非键位控件 |
| `MappingPreset.game` | 游戏包名（`com.tencent.tmgp.pubgm`） | 内置预设的文件名是短别名，包名在 JSON 的 `game` 字段里 |
| `device` | 手柄型号号段（`HJDevice.getDeviceType()`），出厂样本只出现 3 / 6 | 合法域 1..8，越界判错 |
| `ratio` | `16:9` / `18:9` / `19.5:9` | 其它值判错 |

### 2.3 常量（`MappingConst`）与控件类型（`MappingKeyType`）

| 常量 | 值 | 依据 |
|---|---|---|
| `VIRTUAL_WIDTH` / `VIRTUAL_HEIGHT` | 5760 / 3240 | `BaseBean.WIDTH_PRECISION/HEIGHT_PRECISION` |
| `RATIOS` | `16:9` / `18:9` / `19.5:9` | `z1/aky.java:124-129` |
| `DEVICE_MIN..DEVICE_MAX` | 1..8 | `common/HjConst.ets` 的 `HjDeviceName.TABLE` |
| `COORD_TOLERANCE_RATIO` | 0.05 | 见 §6.2（由实测数据推导，**非逆向常量**） |
| `END_X_SINGLE_POINT` / `END_X_FIRE_CIRCLE` | -101 / -100 | `drag/views/DragViewKey.java:363-391` |
| `KEY_RAW_UNBOUND` / `KEY_NAME_UNBOUND` | 0 / `未绑定` | 契约约定「无绑定为 0」 |

`MappingKeyType` 枚举 = 落盘 `KeyBean.type` 全集 1..23（常量名沿用 APK，但**语义以官方中文名为准**，见 docs/03 §3.1）。

---

## 3. 接口契约（`PresetCodec.ets` / `PresetLibrary.ets`）

### 3.1 `PresetCodec`

```ts
static parseFileText(text: string): PresetParseResult
static parseJsonString(game: string, jsonText: string): PresetParseResult
static serialize(preset: MappingPreset): string
static keyDisplayName(keyRaw: number): string
```

| 方法 | 行为 |
|---|---|
| `parseFileText` | 解析 `device/ratio/title/{JSON}` 单行。行尾 `\r\n` / `\n` 均可；`split('/', 4)` 只切前 3 个分隔符（与 `ParamsFileBean.fromFileString` 一致，JSON 段里允许出现 `/`）。行首三段为**权威值**，覆盖 JSON 内同名字段。`game` 为空串（调用方可自行赋值） |
| `parseJsonString` | 解析纯 JSON。`game` 参数是**兜底值**：JSON 内有 `game` 字段时以 JSON 为准，没有才用参数（UI 常把文件名当兜底传入）。键对象支持两种写法（见 §3.3） |
| `serialize` | 输出 `device/ratio/title/{JSON}`（不含换行）。JSON 为「紧凑 + 键名升序」，与出厂 `.d` 同构 |
| `keyDisplayName` | `0` → `未绑定`；其余转发 `HjKeyCode.nameOf`（未收录返回 `#<码>`） |

### 3.2 `PresetLibrary`

```ts
static async listBuiltin(rm: resourceManager.ResourceManager): Promise<Array<PresetMeta>>
static async loadBuiltin(rm: resourceManager.ResourceManager, name: string): Promise<PresetParseResult>
export class PresetMeta { name; title; game; keyCount }
```

> **签名说明**：任务书里给了 `listBuiltin()` / `loadBuiltin(name)` 的草样，但同段又明确「**推荐** `listBuiltin(rm: resourceManager.ResourceManager)`，把依赖显式传入」。本实现采用后者（两个方法都接收 `rm`），因为非 UI 文件拿不到 `getContext(this)`。
> 若 UI 想保持无参调用，可在页面里用 `this.getUIContext().getHostContext()` 取 `rm` 后传入（`pages/PresetPage.ets` 当前即该写法）。

| 行为 | 说明 |
|---|---|
| 枚举 | `rm.getRawFileListSync('presets')` → 过滤 `.json` → 去掉后缀作为 `name`，升序。目录不存在/空目录抛异常时回落到内置清单（`pubgmhd/hyxd/cf/mrzh/chicken` 的 16:9 + 18:9 共 10 份）并 `hilog.warn` |
| 加载 | `rm.getRawFileContentSync('presets/<name>.json')` → `util.TextDecoder('utf-8')` 解码 → 去 BOM → `parseJsonString` |
| 安全 | `name` 只允许 `[A-Za-z0-9._-]`，杜绝 `../` 路径穿越 |
| 错误 | 读失败/解析失败：`loadBuiltin` 返回 `ok=false` + `error`；`listBuiltin` 跳过该条但记 `hilog` 日志（不静默吞） |

### 3.3 JSON 形态（两种都接受）

```jsonc
// A. 原始 schema（出厂 .d 用这个）
{"attribute":{"onDown":{"endX":-101,"endY":0,"type":1,"x":405,"y":1665},
              "onUp":{"endX":0,"endY":0,"type":0,"x":0,"y":0}},
 "devType":0,"entity":"key","id":0,"keyCode":25}

// B. 紧凑写法（内置 rawfile 用这个，手写友好）
{"id":1,"keyCode":25,"type":1,"x":405,"y":1665,"endX":-101,"endY":0}
```

必要字段：`type` / `x` / `y`（缺失即 `ok=false`，错误信息带 `keys[i]` 定位）。
可选字段：`keyCode`（缺省 0=未绑定）、`id`（缺省按数组下标补 1..n）、`endX`（缺省 -101）、`endY`（缺省 0）。

---

## 4. 内置预设清单

现行 10 份预置均为 `device=3`，每个游戏 16:9（`title=官方预设`）与 18:9（`title=官方预设-全面屏手机`）各一份。

| 文件 | `game`（包名） | 键位数 | 出现 type |
|---|---|---|---|
| `pubgmhd.json` | `com.tencent.tmgp.pubgmhd` | 23 | 1, 10, 13 |
| `pubgmhd_18x9.json` | `com.tencent.tmgp.pubgmhd` | 23 | 1, 10, 13 |
| `hyxd.json` | `com.netease.hyxd` | 19 | 1, 10, 13 |
| `hyxd_18x9.json` | `com.netease.hyxd` | 19 | 1, 10, 13 |
| `cf.json` | `com.tencent.tmgp.cf` | 16 | 1, 10 |
| `cf_18x9.json` | `com.tencent.tmgp.cf` | 16 | 1, 10 |
| `mrzh.json` | `com.netease.mrzh` | 14 | 1, 13 |
| `mrzh_18x9.json` | `com.netease.mrzh` | 14 | 1, 13 |
| `chicken.json` | `com.sofunny.Chicken` | 17 | 1, 13 |
| `chicken_18x9.json` | `com.sofunny.Chicken` | 21 | 1, 13 |

源 `.d`：`re/android/apk/assets/touchdata/<主包>/default.d` 的 16:9 / 18:9 行（`device=3`）。

文件格式（纯 JSON，UTF-8 无 BOM）：

```json
{
  "game": "com.netease.hyxd",
  "device": 3,
  "ratio": "16:9",
  "title": "官方预设",
  "keys": [
    { "id": 1, "keyCode": 78, "type": 1, "x": 5535, "y": 153, "endX": -101, "endY": 0 }
  ]
}
```

**转换规则（只保留必要字段）**：丢弃 `direction` / `mouse` / `attribute.onUp` / `devType` / `entity`；保留 `keyCode`(=keyRaw) / `onDown.type` / `onDown.x` / `onDown.y` / `onDown.endX` / `onDown.endY`；`id` 回填 1..n；坐标**原样**保留。

**逐项一致性校验（#9 建层时的 5 个文件 × 84 键，历史记录）**（脚本比对 `(keyCode,type,x,y,endX,endY)` 与源 `.d`）：

```
pubgm  keys=21  meta=True keys逐项一致=True id序列=True
hyxd   keys=19  meta=True keys逐项一致=True id序列=True
cf     keys=16  meta=True keys逐项一致=True id序列=True
zjz    keys=20  meta=True keys逐项一致=True id序列=True
lx12   keys=8   meta=True keys逐项一致=True id序列=True
全部一致: True
type 分布: {1: 76, 13: 3, 10: 5} | x 216 .. 5643 | y 72 .. 3087
```

---

## 5. 如何新增一个内置预设

1. 找到源文件：`re/android/apk/assets/touchdata/<游戏包名>/default.d`。
2. 选目标行：行首三段 = `<device>/<ratio>/<title>`（同一 `.d` 里有多行，见 docs/03 §2.9）。
3. 取该行第 4 段 JSON 的 `keys[]`，按 §4 的转换规则生成
   `{"game":"<包名>","device":<型号>,"ratio":"<比例>","title":"<标题>","keys":[...]}`。
4. 存为 `entry/src/main/resources/rawfile/presets/<别名>.json`（UTF-8 无 BOM，LF）。
5. 若别名不在 `PresetLibrary.FALLBACK` 里也没关系——`listBuiltin` 走 `getRawFileListSync` 自动发现；**只有**目录读不到时才用 FALLBACK，此时需同步该清单。
6. 重新 `devecocli build`，跑 `runPresetLibrarySelfTest(rm)` 验证。

`<别名>` 建议用游戏短名（`pubgmhd`/`hyxd`/`cf`/`mrzh`/`chicken`），它只作为 `PresetMeta.name` 与文件名，**不影响** `preset.game`（包名在 JSON 里）。

---

## 6. 与原版 `.d` 互转

### 6.1 导入（安卓 → 鸿蒙）

```ts
const r: PresetParseResult = PresetCodec.parseFileText(rawLineText);   // 整行 "3/16:9/官方预设/{...}"
if (r.ok) { /* r.preset.keys 可直接渲染 */ }
```

- 也接受纯 JSON：`PresetCodec.parseJsonString(文件名兜底, jsonText)`。
- 整行之外的空白/空行自动跳过取第一行非空行；`\r\n`、`\n`、BOM 均兼容。

### 6.2 导出（鸿蒙 → 安卓）

```ts
const line: string = PresetCodec.serialize(preset);      // "3/16:9/官方预设/{...}"
```

- 输出可直接写进安卓端 `/sdcard/utman/touchdata/<包名>/default.d`（一行）。
- **保真度**：对真实出厂行，`parseFileText` → `serialize` 结果**逐字节相同**（含 `direction`、`mouse`、`endX:-101` 哨兵、字段顺序）。
  原因是出厂 `.d` 的 JSON 恰好是「紧凑 + 键名升序」（111 行全部验证成立），本层输出采用同一规范。
- 对「紧凑写法」的内置 JSON，回写会升级为原始 schema（补齐 `attribute` 外壳、`id`/`keyCode` 显式写出），语义完全等价——安卓端 Gson 两种都能读。

### 6.3 校验规则（宽进严出）

| 情况 | 判定 |
|---|---|
| 行分段不足 4 段 / `device` 非数字 | `ok=false` |
| `device` 不在 1..8 | `ok=false`（`设备型号越界`） |
| `ratio` 不在 `16:9 / 18:9 / 19.5:9` | `ok=false`（`宽高比非法`） |
| JSON 空 / 语法错 / 根不是对象 | `ok=false` |
| 缺 `keys` 或 `keys` 不是数组 | `ok=false` |
| 单键缺 `type` / `x` / `y` | `ok=false`（带 `keys[i]` 定位） |
| `x ∉ [0, 5760×1.05]` 或 `y ∉ [0, 3240×1.05]` | `ok=false`（`坐标越界`） |
| 坐标在虚拟屏内但在 5760/3240 之外（如 x=5952） | `ok=true` + `warnings` |
| `endX` 非 -101/-100 且越界；`endY` 越界 | `ok=false` |
| `type` 不在 1..23 或 1004/1005 | `ok=true` + `warnings` |
| `keyCode` 未收录进键名表 | `ok=true` + `warnings` |
| `keys` 为空数组 | `ok=true` + `warnings` |

**为什么坐标容差是 5%（重要，别当成逆向结论）**：出厂样本里 `com.tencent.ig` / `com.pubg.krmobile` / `com.tencent.tmgp.pubgmhd` 的 **18:9 行**存在 `x=5952` 的键位（超 5760 约 3.3%），共 6 处。若按 0..5760 硬判死，会**误拒真实出厂预设**。因此取 5% 容差：容差内只记 `warnings`（原值保留，交给引擎层按线性映射处理——越界点会落到屏幕外，这是原版数据自身的行为），超 5% 才视为数据损坏。该阈值是**工程折中值**，逆向文档里没有对应常量。

### 6.4 格式实测修正（对 docs/03 的补正）

docs/03 §2.1 写「行尾 `\r\n`」。**实测出厂资产全部是 LF 行尾、UTF-8 无 BOM**（111 行逐字节检查：`has CR: False`）。本层解析对两者都兼容，但若要写文件回安卓端，建议按目标端习惯统一即可（安卓读取用 `split("\r\n")`，因此**写回安卓端时应使用 `\r\n`**；本层 `serialize()` 返回单行、不含行尾，行尾由调用方决定）。

---

## 7. 自检（`PresetSelfTest.ets`）

`runPresetSelfTest(): Array<PresetTestItem>`，共 **20 条**断言，值全部按真实样本推导：

| # | 断言 | 期望 |
|---|---|---|
| 1 | `.d` 行解析 device/ratio/title | `3/16:9/官方预设` |
| 2 | 键位数量 | `3` |
| 3 | 首键 keyCode/type/x/y（坐标不换算） | `25/1/405/1665` |
| 4-5 | 键位展示名 | `鼠标左键` / `鼠标右键` |
| 6-7 | `keyDisplayName(0)` / `(133)` | `未绑定` / `左Alt` |
| 8 | **序列化往返：`.d` 行逐字节一致** | 与样本行完全相同 |
| 9-10 | 紧凑写法键数 / 包名 | `2` / `com.netease.lx12` |
| 11 | 紧凑 → 回写 → 再解析字段一致 | `134/1/4266/2817` |
| 12 | 缺字段（键位无 `y`） | `ok=false`，含「缺少字段 y」 |
| 13 | 缺 `keys` 数组 | `ok=false`，含「缺少 keys 数组」 |
| 14 | 坐标越界 `x=7000` | `ok=false`，含「坐标越界」 |
| 15 | 宽高比非法 `21:9` | `ok=false`，含「宽高比非法」 |
| 16 | 设备型号非法 `9` | `ok=false`，含「设备型号越界」 |
| 17 | 空 JSON | `ok=false`，含「JSON 为空」 |
| 18 | 空 `.d` 文本 | `ok=false`，含「预设文本为空」 |
| 19 | JSON 语法错误 | `ok=false`，含「JSON 解析失败」 |
| 20 | 出厂越界数据 `x=5952` | `ok=true`、`x=5952`、`warnings≥1` |

附加（非契约）：`runPresetLibrarySelfTest(rm)` → 校验「内置预设可枚举 ≥3 个」+ 每个内置预设可解析、可回写往返（**全部键位**指纹比对：`keyRaw/type/x/y/endX`）。

### 7.1 实测运行结果（在 Node 里跑**工程源码本身**）

把 `MappingTypes.ets` / `PresetCodec.ets` / `PresetLibrary.ets` / `PresetSelfTest.ets` 原样改名为 `.ts`，用 TypeScript 4.9 编译（`--target es2021 --module commonjs`，**0 报错**），`@kit.*` 用本地桩替换（`util.TextDecoder` → Buffer、`resourceManager` → 直读 `resources/rawfile`、`hilog` → 控制台），然后直接调用两个导出函数：

```
-- runPresetSelfTest：通过 20 / 失败 0
-- runPresetLibrarySelfTest：通过 11 / 失败 0
总计失败：0
```

其中 `runPresetLibrarySelfTest` 的 11 条覆盖：内置预设可枚举（5 个）+ 每个预设「解析（title/game/keyCount 非空）」+「回写往返全部键位一致」。

另有独立的一次性校验脚本（不随工程交付）验证 `PresetCodec` 的 43 条等价断言（含 5 个内置预设逐键往返、真实 `.d` 行 869 字节逐字节还原）：**43 通过 / 0 失败**。

> ⚠️ **编译覆盖提醒**：`PresetSelfTest.ets` 目前没有被任何页面 import，因此**普通 `devecocli build` 不会编译它**（ArkTS 只编译从入口可达的文件）。本层已用两种方式补上验证：(a) 上面的 `tsc` 全量类型检查；(b) 在临时副本里把首页换成引用全部 `mapping/*` 符号的探针页做一次完整 ArkTS 构建，产物 `modules.abc`（224772 字节）中确认含 `runPresetSelfTest` / `runPresetLibrarySelfTest` / `listBuiltin` 符号，`sourceMaps.map` 中含全部 4 个 mapping 源文件。
> **建议**：把 `runPresetSelfTest()` 接入「自检」页（`pages/DiagnosePage.ets`）后，它就会进入正常编译链路。接入前若改了该文件，请用同样方式自查一次。

---

## 8. 已知未确认项 / 边界

| 项 | 状态 |
|---|---|
| `KeyBean.type` 的 19..23 等类型 | 出厂样本只出现 **1 / 10 / 13**；其余类型本层只做「常量枚举 + 未收录警告」，未做语义校验或渲染 |
| `endX=-100`（type 11 扫射键按 `r` 画圆） | 只作为合法哨兵放行，不展开画圆语义 |
| 坐标容差 0.05 | 工程折中值，**不是**逆向常量（依据 §6.3 的 6 处实测越界数据） |
| `custom.d`（用户预设） | 行格式为 `device/title/{JSON}`（**无 ratio**）。本层只实现 `default.d` 的 4 段格式；解析 `custom.d` 需调用方补 ratio 后再调 `parseFileText`。**未实现**，属持久化层 |
| `default.v`（版本号 + 文件名指针） | 未纳入本层 |
| `hjconfig.d`（AES 压枪数据）/ `macro/macro_touch.d`（按键宏） | 未纳入本层；属后续模块 |
| `id` 字段 | 出厂样本恒为 0（原版保存时才回填 1..n）。本层策略：**有则保留、无则按 1..n 补** |
| `title` 含 `/` | 会破坏 `.d` 分段，本层**不做**转义/校验（真实样本无此情况）。写入前请由调用方清洗 |
| `keyRaw` 命名 | 契约叫「设备原始键码」，实际语义是 JSON 的 `keyCode`（`HjKeyEvent` 内部键值域），已在 §2.2 标注，避免二次误解 |
| 触摸注入 | 鸿蒙端无 `MotionEvent` 注入 API（docs/03 §7.2），故本层只提供「配置可读 / 可改 / 可导出」，不做注入 |
| `PresetSelfTest` / `PresetLibrary` 的编译覆盖 | 两者当前未被页面引用 → 常规构建不编译（见 §7.1 提醒）。需接入自检页后才进常规链路 |

---

## 9. 构建与验证记录

### 9.1 命令

```powershell
cd D:\Users\Administrator\DevecostudioProjects\zhiwan\工程根
devecocli build
```

### 9.2 过程与结果

按发生顺序记录（同一工程在并行改造，故先用独立副本排除干扰）：

| # | 场景 | 结果 |
|---|---|---|
| 1 | **基线**（本层文件尚未加入，工程由并行任务改造中） | **失败**，但与本层无关：`Error Code: 11211120 / Resource Pack Error / The resource reference '$color:start_window_background' is not defined`（`color.json` 已换新主题，`module.json5` 的引用当时未补齐） |
| 2 | 独立副本全量构建（33/33 任务全新执行） | `> hvigor BUILD SUCCESSFUL in 20 s 302 ms`；`CompileArkTS ... after 13 s 449 ms`；仅有 4 条**其它模块**的警告（`KeepAlive.ets` 缺 `ohos.permission.KEEP_BACKGROUND_RUNNING`、`SettingsStore.ets` 三处「Function may throw exceptions」、`pages/Index.ets` 的 `getContext` deprecated），**mapping/ 无任何告警或错误** |
| 3 | 真实工程：touch `mapping/*.ets` 强制重编 | `> hvigor Finished :entry:default@CompileArkTS... after 731 ms` / `> hvigor BUILD SUCCESSFUL in 3 s 147 ms`（exit 0） |
| 4 | 真实工程复跑（增量） | `> hvigor BUILD SUCCESSFUL in 223 ms` / `33 tasks in total: 14 executed, 19 up-to-date`（exit 0） |
| 5 | 自检文件改进后、真实工程重编 | `> hvigor Finished :entry:default@CompileArkTS... after 1 s 896 ms` / `> hvigor BUILD SUCCESSFUL in 4 s 872 ms`（exit 0） |
| 6 | 独立副本 + **探针首页**（`Index.ets` 换成引用 mapping 全部导出符号的页面，强制真实编译 4 个文件） | `> hvigor Finished :entry:default@CompileArkTS... after 1 s 541 ms` / `> hvigor BUILD SUCCESSFUL in 4 s 810 ms`；产物 `modules.abc`（224772 字节）中含 `runPresetSelfTest` / `runPresetLibrarySelfTest` / `listBuiltin` 符号，`sourceMaps.map` 中含 `mapping/{MappingTypes,PresetCodec,PresetLibrary,PresetSelfTest}` 全部 4 项 |
| 7 | 修掉注释 bug + 去掉冗余断言函数后，探针副本复跑 | `> hvigor Finished :entry:default@CompileArkTS... after 1 s 64 ms` / `> hvigor BUILD SUCCESSFUL in 4 s 381 ms`（exit 0） |
| 8 | 真实工程最终两次构建 | `> hvigor BUILD SUCCESSFUL in 322 ms` / `> hvigor BUILD SUCCESSFUL in 196 ms`（`33 tasks in total`，exit 0；`CompileArkTS` 显示 UP-TO-DATE 说明并行构建已编译本轮改动） |
| 9 | HAP 内容检查 | `resources/rawfile/presets/{cf,hyxd,lx12,pubgm,zjz}.json` 5 个条目均在 `entry-default-signed.hap` 内（2293 / 2713 / 1199 / 2994 / 2849 字节，与源文件一致） |

### 9.3 过程中发现并修复的问题（留档）

| 问题 | 处理 |
|---|---|
| `PresetSelfTest.ets` 头部注释里写了 `re/android/apk/assets/touchdata/**/default.d`，其中的 `*/` **提前闭合了块注释**，后续中文变成非法代码 | 已改写为「`re/android/apk/assets/touchdata` 下各游戏的 `default.d`」；修复后由 §9.2 第 7 行的探针构建（真实 ArkTS 编译）+ `tsc` 双重确认 |
| **风险暴露**：该 bug 存在期间 `devecocli build` 一直是绿的——因为 `PresetSelfTest.ets` 未被任何页面 import，ArkTS 不编译不可达文件 | 已把这一点写进 §7.1 与 §8：**新增/修改 `PresetSelfTest.ets` / `PresetLibrary.ets` 后必须另做一次可达性验证**（接进自检页，或临时探针构建/`tsc` 全量检查） |

### 9.4 结论

- **`cd .; devecocli build` 通过**（exit code 0）。
- 真实工程里 `pages/PresetPage.ets` 已经 `import { PresetCodec } from '../mapping/PresetCodec'` 并使用了 `parseFileText` / `parseJsonString` / `serialize` / `keyDisplayName` / `result.warnings` / `MappingConst.VIRTUAL_WIDTH`，本次构建把它一并编译通过——**数据层与现有 UI 的真实集成点已联编验证**。
- 关键报错记录：唯一遇到的构建错误是 §9.2 第 1 行的 `$color:start_window_background` 未定义（并行任务随后补齐 `color.json` 后消失），**不是本层引入**；本层 4 个文件在真实工程与探针构建中均未产生编译错误或告警。
- **遗留动作（交给 UI 侧）**：把 `runPresetSelfTest()` 接进「自检」页（`pages/DiagnosePage.ets`），即可让 `PresetSelfTest.ets` 进入常规编译链路；接入后建议跑一次 `devecocli build` 确认。

---

## 11. 2026-12-15 对齐修复（#9 预置解析）

| 项 | 修复内容 | 依据 |
|---|---|---|
| custom.d 三段行 | `PresetCodec` / `XyPresetBridge` 按段数自动判别：4 段 `device/ratio/title/{json}`（第 2 段是合法比例且第 4 段以 `{` 开头）或 3 段 `device/title/{json}`（第 3 段以 `{` 开头，`hasRatio=false`）；`split` 保留末段余下全部 `/` | `ParamsFileBean.fromFileString z=true/false`（`ParamsFileBean.java:60-91`） |
| 多行选行 | `XyPresetBridge.fromDotTextAt(text, device, ratio, gameId, slot)`：default 行按比例过滤（无匹配回退全部 default 行，`aky.java:106-122`）→ 候选 = custom 行 ++ 过滤后 default 行（`:220-221`）→ 取第一个 `device` 匹配行（`:223-235`；本接口无「上次标题」入参，等价 lastTitle 为空走 device-only）；无匹配 device 时 Java 返回空，本接口降级候选首行并 warning；`device<=0` 不筛机型；`ratio` 空/非法不筛比例 | `aky.java:106-153`、`agy.java:26` |
| 屏幕比例 | `XyPresetBridge.ratioOfScreen(width,height)`：`max/min <=1.9`→16:9；`1.9~2.1`→18:9；`>=2.1`→19.5:9（1.9 归 16:9、2.1 归 19.5:9）；宽高非法返回默认 16:9 | `aky.java:124-129` |
| 缺省值一致 | 两解析器缺失 `endX/endY` 都按 Gson=**0**（不再用 -101 哨兵）；缺失 `type/x/y` 都拒收且错误文案一致（`keys[i] 缺少字段 x` 等）；`fromPresetText` 新增可选 `deviceType/ratio` 并把选中行标题/比例回填 | `ParamsFileBean`/`EventAttribute` Gson 语义 |
| 自检 | `PresetSelfTest` 补 3 段解析/回写、缺省一致性（与 bridge 同输入对比）、多行选行、`ratioOfScreen`；`XyPresetBridgeTest` 补多行/3 段/选行/逐字节往返；`XyPresetBridgeTest` 的往返由「键数守恒」改为「decode→encode 逐字节相等」 | — |

> 已知边界：`aky.a(Context, ParamsBean)` 的屏幕边缘坐标平移（`aai.a/i/h`）与 `custom.d`/`default.d` 文件读取属于 Android 侧文件/上下文逻辑，本仓未移植（预设加载入口由调用方传入文本；`custom.d` 目前没有落盘读写入口，仅解析支持）。

---

## 12. 2026-12-19 下线已停运游戏（#195）

- 删除 3 款已停运游戏（`pubgm` 绝地求生：全军出击、`zjz` 终结者2：审判日、`lx12` 量子特攻）及 6 份预置：
  `catalog/games.json` 与 `entry/src/main/resources/rawfile/games.json` 的对应条目、`catalog/presets/` 与
  `entry/src/main/resources/rawfile/presets/` 的 `pubgm*.json` / `zjz*.json` / `lx12*.json`、`catalog/presets/index.json` 的摘要。
- 保留 5 款：`pubgmhd` 和平精英 / PUBG Mobile、`hyxd` 荒野行动、`cf` 穿越火线、`mrzh` 明日之后、`chicken` 香肠派对
  → **5 款游戏 / 15 个安卓包名 / 10 份预置 / 182 个键位**。
- `catalog/index.json`：`updatedAt=2026-12-19`、`gamesVersion=presetsVersion=2026-12-19.1`、`gamesCount=5`、`presetsCount=10`，
  `gamesHash` / `presetsHash` 按 `tools/build-catalog.py` 口径复算（`tools/validate-catalog.py` 校验 `ALL OK`）。
- `PresetLibrary.FALLBACK` 同步为 10 份（不再含已删文件名）；`tools/build-catalog.py` 的 `GAMES` 表同步删去 3 款，
  并新增 `RETIRED_PACKAGES`（13 个包名）在重新生成时忽略旧 touchdata 的对应目录，避免把已删游戏带回来。
- 兼容：`EditMapping.game` 仍保留原包名（如 `com.netease.lx12`）。`savedGameIdFor` 对该包名查不到游戏 → 归入
  「未归类我的配置」（`EditStore.list()` 不按目录过滤，存档不会消失）；`canonicalGamePackage` 对合法包名原样保留，
  不丢归属信息。用户可在「更改所属游戏」里重新归到保留的游戏。
- 旧在线缓存兼容：`CatalogConst.RETIRED_GAME_IDS` / `RETIRED_GAME_PACKAGES` 提供退役判定
  （`CatalogModel.isRetiredGameId` / `isRetiredGamePackage` / `isRetiredGame` / `isRetiredPreset`，与
  `tools/build-catalog.py` 的 `RETIRED_PACKAGES` 对齐）。`PresetPage.mergeGames` 跳过退役缓存游戏（id 或任一旧包名命中），
  `mergeMetas` 跳过 `gameId` / `game` 命中退役清单的在线预置；其它在线新增游戏/预置仍按原逻辑追加（内置优先）。
  `runCatalogSelfTest` 新增 4 条断言（`node tools/run-selftest.mjs`：833/833）。
