# catalog/ — HandJoy K3 静态游戏库 + 推荐配置中心（Issue #84）

纯文本 JSON，零服务器运维。客户端只读取 GitHub 上的这份目录，不下载固件、不绕过 OAD 只读红线。

```
catalog/
  index.json                 清单：schemaVersion / updatedAt / gamesHash / presetsHash / 数量
  games.json                 游戏目录（与 rawfile/games.json 字节一致）
  presets/index.json         预置摘要列表
  presets/<id>.json          16 份预置（与 rawfile/presets/<id>.json 字节一致）
```

客户端三级兜底（实现见 `entry/src/main/ets/mapping/CatalogSync.ets`）：

1. 手动点「检查在线配置更新」→ 依次尝试 **自定义源 → GitHub Pages → jsDelivr → raw.githubusercontent.com**；
   单源失败/超时（连接 5s / 读取 8s）立即换下一源；全部失败 → `ok=false`，继续用旧缓存 + 内置库。
2. 成功后：`index.json` 校验 → `games.json` → `presets/index.json` → 逐份预置 → **全部通过才写**
   `<filesDir>/catalog_cache/`（`index.json`、`games.json`、`presets/index.json`、`presets/<id>.json`、`sync_meta.json`）。
3. 离线 / 缓存不存在 / 校验失败 / `schemaVersion` 高于本端支持 → 回退 `entry/src/main/resources/rawfile/`
   的 `games.json` + `presets/*.json`（100% 离线可用）。
4. 预置列表：缓存里的在线预置覆盖同名内置预置并带「在线」标签；按游戏分组，按游戏中文名 / 别名 / 包名搜索
   （大小写不敏感）。

> 内置源是**占位**的 GitHub 地址（owner `wenbin-wb` / repo `handjoy-k3-hos` / branch `main`）：
> - `https://wenbin-wb.github.io/handjoy-k3-hos/catalog`
> - `https://cdn.jsdelivr.net/gh/wenbin-wb/handjoy-k3-hos@main/catalog`
> - `https://raw.githubusercontent.com/wenbin-wb/handjoy-k3-hos/main/catalog`
>
> 本机只验证了网络可达（raw / jsDelivr 对不存在的路径返回 404），**未在真机验证同步与缓存**；
> 需要真实仓库先推送 `catalog/` 并（可选）开启 GitHub Pages。自定义源可在 PresetPage 的
> 「自定义配置源」里设置（`SettingsStore` 键 `catalog_url`），排在内置源之前。

---

## 1. 数据来源（一手输入）

- 源：`re/android/apk/assets/touchdata/<package>/default.d`（不入库，按 `tools/README.md` 反编译得到）。
  本机实际有 **28 个包名目录**、28 个 `default.d`（Issue 描述里的 29 个目录有误——`ls -d */ | wc -l` = 28），
  111 行出厂预置；没有缺 `.d` 的目录，全部解析成功。
- 每行 `device/ratio/title/{json}`；转换沿用 `mapping/PresetCodec.ets` 既有紧凑格式：
  `keys[]` 只保留 `id`(1..n) / `keyCode` / `type` / `x` / `y` / `endX` / `endY`，
  丢弃 `direction` / `mouse` / `attribute.onUp` / `devType` / `entity`。
  **既有 5 份内置预置（pubgm/hyxd/cf/zjz/lx12）的 `keys` 与 `game/device/ratio/title` 逐项未变**，
  只新增了展示元字段 `schemaVersion/id/gameId/author/description/tags`。
- `default.v`（版本号 7/9/10/15 等）与键位无关，未使用。

### 去重口径（28 个包目录 → 8 个内容组 → 16 份预置）

同一个内容组内，所有渠道包的 `default.d` 字节相同；每份 `.d` 的 `device=3` 与 `device=6` 两行
`{json}` 逐字节相同（`16:9` 与 `18:9` 各 1 份键位），`lx12` 只有 `16:9`(device3) + `18:9`(device3/6)。
因此每组只保留 **16:9**（`<prefix>`）与 **18:9**（`<prefix>_18x9`，title 为 `官方预设-全面屏手机`）
各一份，`device` 取源行的 3；所有包名合并进 `games.json` 的 `androidPackages`。
18:9 的 `pubgmhd_18x9` 里保留了一个源数据既有坐标 `x=5952`（超出 5760 约 3.3%，在
`MappingConst.COORD_TOLERANCE_RATIO=5%` 容差内，校验器给 warning 不拒绝——与 `PresetCodec` 同口径）。

| gameId | 中文名（推断） | 包名 | 16:9 | 18:9 |
|---|---|---|---|---|
| `pubgmhd` | 和平精英 / PUBG Mobile | `com.tencent.tmgp.pubgmhd`、`com.tencent.ig`、`com.pubg.krmobile` | 23 键 | 23 键 |
| `pubgm` | 绝地求生：全军出击 | `com.tencent.tmgp.pubgm` | 21 键 | 20 键 |
| `hyxd` | 荒野行动 | `com.netease.hyxd` + 7 个渠道包 + `com.netease.rs`（待核实） | 19 键 | 19 键 |
| `zjz` | 终结者2：审判日 | `com.netease.zjz` + 8 个渠道包 + `com.tencent.tmgp.yongyong.zjz` + `com.netease.chiji`（待核实） | 20 键 | 20 键 |
| `cf` | 穿越火线：枪战王者 | `com.tencent.tmgp.cf` | 16 键 | 16 键 |
| `mrzh` | 明日之后 | `com.netease.mrzh` | 14 键 | 14 键 |
| `chicken` | 香肠派对 | `com.sofunny.Chicken` | 17 键 | 21 键 |
| `lx12` | 量子特攻 | `com.netease.lx12` | 8 键 | 8 键 |

合计 **8 款游戏 / 28 个安卓包名 / 16 份预置 / 279 个键位**。

### 中文名与别名的来源（重要：均为推断）

- 本仓 Android 反编译源码 / 资源里**没有**「包名 → 游戏中文名」的映射（grep `和平精英/荒野行动/...` 无结果）。
  iOS 中文 `Localizable.strings` 只在一段说明文字里出现过「和平精英」四个字，没有绑定包名。
- 所以 `games.json` 的 `name` / `aliases` / `category` 全部是按包名 + 公开常识给出的**推断**，每款游戏带
  `"nameInferred": true`（可选字段，缺省 false）。PresetPage 顶部也写明「游戏中文名按包名推断，仅供参考」。
- 其中 `com.netease.rs` 与 `com.netease.chiji` 的 `default.d` 与主包逐字节一致，**按内容**暂归入 `hyxd` / `zjz`；
  它们真实归属**未核实**。`com.tencent.tmgp.pubgm` 取名「绝地求生：全军出击」、`com.netease.lx12` 取名
  「量子特攻」也都是推断。`hosBundles` / `launchLinks` 没有一手来源，留空数组（`canOpenLink` 不虚构成功）。
- 以上推断如需更正，直接改 `games.json` 的 `name` / `aliases` 即可，不影响预置功能。

---

## 2. 数据契约

### 2.1 `games.json`

```json
{
  "schemaVersion": 1,
  "updatedAt": "2026-12-16",
  "games": [
    {
      "id": "pubgmhd",
      "name": "和平精英 / PUBG Mobile",
      "aliases": ["和平精英", "和平", "PUBG", "吃鸡"],
      "category": "fps",
      "androidPackages": ["com.tencent.tmgp.pubgmhd", "com.tencent.ig", "com.pubg.krmobile"],
      "hosBundles": [],
      "launchLinks": [],
      "defaultRatio": "16:9",
      "defaultPresetId": "pubgmhd",
      "presetIds": ["pubgmhd", "pubgmhd_18x9"],
      "nameInferred": true
    }
  ]
}
```

| 字段 | 类型 | 规则 |
|---|---|---|
| `schemaVersion` | int | 1 ≤ v ≤ 客户端 `SUPPORTED_SCHEMA_VERSION`（当前 1）；更高版本一律拒绝 |
| `updatedAt` | string | `YYYY-MM-DD`（首 10 字符校验） |
| `games[].id` | string | `^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$`，全局唯一 |
| `games[].name` | string | 非空（当前均为推断，见 §1） |
| `games[].aliases` | string[] | 可空；搜索时大小写不敏感匹配 |
| `games[].category` | string | 非空。当前取值：`fps` / `survival` / `casual` |
| `games[].androidPackages` | string[] | 非空；反向域名式包名；**所有游戏之间不重复** |
| `games[].hosBundles` | string[] | 可空（当前无一手来源） |
| `games[].launchLinks` | string[] | 可空（当前无一手来源） |
| `games[].defaultRatio` | string | `16:9` / `18:9` / `19.5:9`（当前一律 `16:9`，与默认预置一致） |
| `games[].defaultPresetId` | string | 必须 ∈ `presetIds` |
| `games[].presetIds` | string[] | 非空、不重复，且在 `presets/index.json` / 文件里存在 |
| `games[].nameInferred` | bool? | 可选；名称是否为推断（当前均为 true） |

### 2.2 `presets/<id>.json`

在 `PresetCodec.parseJsonString` 原有契约（`device`/`ratio`/`title`/`game`/`keys`）上**新增可选展示元字段**：

```json
{
  "schemaVersion": 1,
  "id": "pubgmhd",
  "gameId": "pubgmhd",
  "game": "com.tencent.tmgp.pubgmhd",
  "device": 3,
  "ratio": "16:9",
  "title": "官方预设",
  "author": "官方",
  "description": "安卓版出厂预置（16:9 通用）",
  "tags": ["官方", "16:9"],
  "keys": [
    {"id": 1, "keyCode": 25, "type": 1, "x": 369, "y": 1665, "endX": -101, "endY": 0}
  ]
}
```

- 文件名 `<id>` 必须等于 `id`；`^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`（客户端拒绝路径穿越）。
- `schemaVersion` 必填，1 ≤ v ≤ `SUPPORTED_SCHEMA_VERSION`。
- `gameId` 必须在 `games.json` 存在；`game` 为游戏主包名（展示/兜底）。
- `device` ∈ 1..8、`ratio` ∈ `16:9/18:9/19.5:9`、`title` 非空、`keys` 非空。
- 键位走 `PresetCodec` 校验：`type` ∈ 1..23（另有编辑器哨兵 1004/1005），`x ∈ [0, 5760×1.05]`、
  `y ∈ [0, 3240×1.05]`（5% 容差），`endX` 允许 `-101/-100/-2` 哨兵，`endY ∈ [0, 3240×1.05]`。
- 在线载荷必须通过 `PresetCodec.parseJsonString` **且**以上结构校验，才允许写缓存 / 展示。

### 2.3 `presets/index.json`

```json
{
  "schemaVersion": 1,
  "updatedAt": "2026-12-16",
  "presets": [
    {"id": "pubgmhd", "gameId": "pubgmhd", "title": "官方预设", "ratio": "16:9",
     "device": 3, "keyCount": 23, "author": "官方", "description": "…", "tags": ["官方", "16:9"]}
  ]
}
```

`id` 唯一；`gameId` 必须存在；`title/ratio/device/keyCount/gameId` 必须与该 `<id>.json` 载荷一致；
`presets` 条目数 = `index.json.presetsCount`。

### 2.4 `index.json`

```json
{
  "schemaVersion": 1,
  "updatedAt": "2026-12-16",
  "gamesVersion": "2026-12-16.1",
  "presetsVersion": "2026-12-16.1",
  "gamesHash": "sha256(规范化 games.json JSON)",
  "presetsHash": "sha256(按 id 升序的『id:sha256(文件字节)换行』拼接)",
  "gamesCount": 8,
  "presetsCount": 16
}
```

哈希口径（`tools/build-catalog.py` 生成、`tools/validate-catalog.py` 复算）：

- `gamesHash = sha256(utf8(json.dumps(games对象, ensure_ascii=False, sort_keys=True, separators=(",", ":"))))`
- `presetsHash = sha256(utf8("".join(f"{id}:{sha256(文件原始字节)}\\n" for id in sorted(ids))))`

客户端按 `schemaVersion` / `updatedAt` / `presetsHash` / `gamesHash` 比对版本；有 ETag 时优先 `If-None-Match` → 304。

---

## 3. 校验 / 构建

```bash
# 只校验（CI 与本地同一入口；只用 Python 标准库）
python3 tools/validate-catalog.py

# 从安卓 .d 重新生成 rawfile + catalog（需要本机 re/ 反编译产物）
python3 tools/build-catalog.py --touchdata re/android/apk/assets/touchdata
# 只比对：不写文件，检查现有产物是否与 .d 生成结果一致
python3 tools/build-catalog.py --touchdata re/android/apk/assets/touchdata --check
```

`tools/validate-catalog.py` 检查：schemaVersion、必填/类型、id 与包名唯一、`defaultPresetId ∈ presetIds`、
预置摘要 ↔ 载荷 ↔ 文件名一致、键位 type/坐标范围、哈希复算、`catalog` 与 `rawfile` 字节一致、
`presetIds` 双向覆盖（无孤儿预置）。CI：`.github/workflows/catalog-validate.yml`（push/PR 且改动
`catalog/**`、`rawfile/games.json`、`rawfile/presets/**`、`tools/validate-catalog.py` 时运行）。
**本机无法真跑 GitHub Actions**，只在本机 `python3` 跑过同一脚本。

## 4. 新增 / 修改配置的流程

1. 改 `rawfile/presets/<id>.json`（或 `tools/build-catalog.py` 的 GAMES 表后重生成）；
2. `python3 tools/build-catalog.py ...` 同步 `catalog/`（或手工保持 `catalog/` 与 `rawfile/` 字节一致）；
3. 改 `catalog/index.json` 的 `updatedAt` / `gamesVersion` / `presetsVersion` / 计数与哈希（生成器会写）；
4. `python3 tools/validate-catalog.py` 必须 `ALL OK`；
5. PR 合并到 `main` 后客户端下一次「检查在线配置更新」即可拿到。

## 5. 已知边界 / 未验证

- 未在真机验证 HTTP 拉取、ETag 304、缓存写入与离线回退（本次无人值守、无设备）；只做了 ArkTS 静态检查与
  Node 纯逻辑自检（`mapping/CatalogSync.ets` 的 `fetchText` 依赖 SDK，Node 无法执行）。
- GitHub Pages 源是否启用未知；jsDelivr 首次访问新文件可能缓存旧版本（`@main` 会刷新）；
  若不可用会自动落到 raw.githubusercontent.com。
- 未接入 `canOpenLink` / `openLink`（`launchLinks` / `hosBundles` 目前为空，不虚构成功）。
- `catalog/macros/` 未实现（可选，本期不做）。
