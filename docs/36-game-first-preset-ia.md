# 36 · 游戏优先的方案库（两级 IA）+ 我的配置按游戏 + 背景截图跟游戏走

> 2026-12-18 末期。用户反馈：选方案/换游戏不该把所有方案平铺成列表；一级应是游戏（卡片/图标），
> 二级才是这个游戏的官方预设与我自己保存的配置；官方预设不可编辑，先复制再改；所有可改的都只在
> 「我的配置」；不同游戏点开的配置，对齐背景截图也应不同（截图跟游戏走）。
> 本轮只改信息架构 / 数据归属 / 编辑器背景，不改协议与写入链路（DeviceHub 保持原样）。

## 1. 结论：三层关系一次说清

```
选方案 / 换游戏
   └─ ① 选游戏（卡片网格，先选游戏）
         ├─ ② 这个游戏的方案页
         │     ├─ 官方预设（只读）：写入 / 查看 / 分享 / 复制并微调
         │     └─ 我的配置 · 这个游戏：写入 / 查看 / 编辑 / 改所属游戏
         └─ 未归类我的配置（老数据临时入口；可改所属游戏后归队）
```

- **一级是游戏，不是方案**。8 个游戏各一张卡：首字图标 + 中文名 + 「官方 N · 我的 M」+ 比例 + 上次使用标记；
  可按中文名 / 别名 / 包名搜索。
- **二级才是这个游戏的方案**：官方预设在上（只读），我的配置在下（只列这个游戏的）。不再有“所有方案一个长列表”。
- **官方预设只读**：官方/导入来源只在详情里看、写入、分享、复制；不再有直接把官方预设载入编辑器的入口。
  「复制并微调」会先把官方内容复制到「我的配置」（带上所属游戏），再打开编辑器改副本。
- **我的配置按游戏归属**：`EditMapping.game` = 游戏包名（沿用已有字段）；复制 / 生成时写入，列表按当前游戏过滤；
  旧数据或手工从编辑器新建的配置没有游戏 → 进「未归类我的配置」，可「改所属游戏」后回到对应游戏。
- **对齐背景截图跟游戏走**：按游戏包名分 key 存 URI / 沙箱文件；进入某游戏的配置（编辑器）自动载入该游戏的截图；
  在该编辑器导入/清除截图只影响当前游戏；没有截图的游戏不会串用其它游戏的截图（无游戏旧数据沿用旧单图 key）。

## 2. 一级：选游戏（PresetPage 默认视图）

```
映射预置
先选游戏，再选方案。官方预设只读；要改请先复制到「我的配置」。        [导入 / 接收配置]

[ 搜索游戏名 / 别名 / 包名 ]
┌────────────┐ ┌────────────┐
│ 和  和平精英 / PUBG Mobile │ │ 绝  绝地求生：全军出击          │
│ 射击 · 16:9 / 18:9 · 官方2 我的0 │ │ 射击 · 16:9 / 18:9 · 官方2 我的0 │
│ [上次使用]                      │ │                                  │
└────────────┘ └────────────┘
... 8 个游戏卡片，Flex 换行 2 列 ...
[ 未归类我的配置（N）→ ]      只在存在无游戏归属的我的配置时出现
在线配置与自定义源（折叠：检查更新 / 自定义源）
```

- 卡片：44vp 首字圆角块（不新增位图资源，避免假游戏图标）+ 游戏名（最多 2 行）
  + `分类 · 比例` 辅文 + `官方 N · 我的 M` 统计 + 上次进过的游戏「上次使用」小 chip。
- 点击整张卡片（不是只有文字）→ 进入二级。
- 搜索：`CatalogModel.searchGames`（中文名 / 别名 / id / androidPackages）；无结果显示「没有匹配的游戏」。
- 底部保留「在线配置与自定义源」「导入 / 接收配置」；在线更新成功重新计算统计。

## 3. 二级：这个游戏的方案页

```
← 全部游戏
和平精英 / PUBG Mobile
官方预设只读 · 我的配置只属于这个游戏
已按当前设备 D4 筛选：2 个适用

官方预设（只读）  ·  2 个
  官方预设     23 键 · 16:9   [只读]            [写入]  >
  官方预设-全面屏手机  23 键 · 18:9  [只读]        [写入]  >
  ▸ 其他机型方案（N）  （不适用于当前 D4，可能错位）展开

我的配置 · 这个游戏  ·  M 个
  D4 · 当前配置 · 12-18 13-51   23 控件 [当前设备]   [写入] [编辑]  >
  和平精英 · 官方预设 副本      23 控件               [写入] [编辑]  >
  （空）这个游戏还没有我的配置：在官方预设里点「复制并微调」，就会出现在这里。
```

- 顶部「← 全部游戏」是页面内返回（系统返回键同效：先回一级，再退出页面）。
- **官方预设**：
  - 每行 `只读` 小徽标；点击行 → 官方详情底部面板（只读信息 + 按键预览 + 分享）。
  - 行右侧「写入」直达确认；不提供「编辑」。
  - 设备筛选仍按 docs/35 的 `DeviceCompat`：适用显示在上面；不适用收进「其他机型方案（N）」折叠组。
  - 详情面板：
    - 主按钮「写入键盘（推荐） / 发送到 USB 幽眼」；
    - 「复制并微调」（先复制到我的配置 + 写所属游戏，再进编辑器编辑器副本）；
    - 「分享方案」；
    - **移除**旧的「微调键位」直接进编辑器 / 「添加到我的配置」纯保存。
    - 固定提示：「官方预设只读，不会修改原方案；要改键位请点『复制并微调』，改动只保存到你的副本。」
- **我的配置 · 这个游戏**：
  - 只显示 `savedGameId(meta) === activeGameId` 的配置（未归类不混入任何游戏）。
  - 行：标题 + 控件数 + 设备适用性（不适用 / K3 专用→禁用写入）；「当前设备」徽标给自动本地副本。
  - 点击行 → 我的配置详情（已有键位布局预览）；详情新增「编辑键位」→ 以 `editor.pendingSavedName` 打开编辑器。
  - 行内「写入」保留（不适用设备时禁用 + 原因）；行内新增「编辑」入口。
  - 空态文案引导去官方预设「复制并微调」。
- **未归类我的配置**（一级底部入口；`activeGameId === '__ungrouped__'`）：
  - 只列 `savedGameId(meta) === ''` 的本地配置（旧版「默认数据(1)」、上一轮的 D4 当前配置等）。
  - 无官方预设；提示「这些配置还没有绑定游戏，绑定后只在对应游戏的我的配置里出现」。
  - 每行详情内「所属游戏：未设置 → 改所属游戏」：选游戏后写回 `mapping.game`，配置归入该游戏并从
    「未归类」消失；也可选「未归类」移出当前游戏。

### 3.1 我的配置「改所属游戏」

- 数据字段用现有的 `EditMapping.game`（包名）；保存/复制时写入归属。
- 归属判定（`savedGameId`）：`mapping.game` 依次按 `CatalogModel.findGameByPackage(androidPackages)` → `CatalogModel.findGame(id)`
  匹配；匹配不到或为空 → `''`（未归类）。大小写不敏感。
- 改所属游戏：`EditStore.load(name)` → `m.game = 新游戏主包名（或 ''）` → `EditStore.save(name, m)` → 刷新列表。
- 记住上次进入的游戏（`SettingsStore.lastGameId`）：一级卡片显示「上次使用」；不放宽任何写入/归属规则。

## 4. 只读与复制闭环（关键约束）

| 来源 | 可看 | 可写入 | 可分享 | 可直接编辑 | 复制到我的配置 |
|---|---|---|---|---|---|
| 官方预设（内置/在线） | ✅ | ✅ | ✅ | ❌ | ✅ 复制并微调 |
| 导入 .d / JSON | ✅ | ✅（设备适用时） | ✅ | ❌ | ✅ 复制并微调 |
| 我的配置 | ✅ | ✅（设备适用时） | ✅（可导出） | ✅ | — |
| 我的配置·当前设备自动副本 | ✅ | ✅ | ✅ | ✅ | — |

- 官方来源进入编辑器只走「复制并微调」：先 `EditStore.save` 新副本（`mapping.game=preset.game`，
  `mapping.deviceType=preset.device`，标题 `官方预设 · 副本` 之类），再 `editor.pendingSavedName` 打开编辑器。
- `PresetPage` 旧的 `loadIntoEditor()` / `editor.pendingPreset` 官方直编入口下线（EditorPage 的消费代码先保留不接）。
- 我的配置详情「编辑键位」→ `editor.pendingSavedName = meta.name` → 编辑器 `consumePendingSaved()`。
- 编辑器里的「保存到本地」只创建/覆盖我的配置；不会修改官方文件（rawfile 本来只读）。
- 设备适用性仍由 docs/35 的 `DeviceCompat.isMappingApplicable` 控制：官方/我的详情「写入」不适用时禁用；
  复制不受适用性限制（可以复制后改；写入时仍受）。

## 5. 对齐背景截图跟游戏走

- 现有单图只在 `SettingsStore.editor_bg_uri`、沙箱 `filesDir/editor_bg.png`。
- 新增「游戏键」= `EditMapping.game`（包名，空串 = 未归类）：
  - `SettingsStore.getEditorBgUri(game = '')` / `setEditorBgUri(uri, game = '')`：
    - game 非空 → `editor_bg_uri_<game>`；文件 `<filesDir>/editor_bg_<game>.png`；
    - game 为空 → 沿用旧的 `editor_bg_uri` / `editor_bg.png`（旧数据不丢）。
    - **不跨游戏回退**：没有为某游戏设置截图时，不借用别的游戏的图（只有 game='' 的旧单图归属未归类）。
  - EditorPage：
    - 加载映射后（aboutToAppear 的 pending 消费之后 / doLoad / applyPendingPreset / readToEditor / restoreDefault / restoreAuto）
      用 `this.mapping.game` 作为 key 读取背景并 `loadBackground`；切到另一游戏的配置就换该游戏截图。
    - 导入截图：copy 到按游戏区分的文件，写对应 key；清除：只清当前游戏的 key+文件。
    - 截图加载失败只清当前游戏的 key。
  - 进入某游戏「我的配置 → 编辑」或「复制并微调」，mapping.game 已在副本里 → 自动用该游戏截图。
  - 截图文件命名：game 包名里的非 `[A-Za-z0-9._-]` 字符替换为 `_`，避免路径穿越/非法字符。

## 6. 边界情况

1. **未连接设备**：不按设备筛选（`isMappingApplicable` 未连接返回 true）；一级/二级照常可看可复制；写入时提示先连接。
2. **当前设备不适配**：官方/我的条目按要求置灰写入（显示「不适用于当前 D4」）；其他机型组折叠。
3. **旧我的配置无 game**：显式进「未归类我的配置」；不偷偷猜游戏（改所属游戏由用户决定）。
4. **旧 D4 当前配置副本**：上一次已生成的 `D4 · 当前配置`（game 可能为空）留在未归类；**以后**新的写入副本带上 game。
5. **同名配置**：`EditStore` 文件名全局唯一；复制用 `uniqueSavedName` 避让（已有同名自动加（2））。
6. **游戏有多包名**：`androidPackages` 都算同一游戏；`mapping.game` 允许是任一包名（或老值 gameId）。
7. **在线游戏目录更新**：games/metas 重新合并后要重算卡片与二级数据；当前 activeGameId 不存在时回退一级。
8. **搜索**：只过滤一级游戏卡片；进入二级后清空搜索；二级内不提供全部预设搜索（列表很短）。
9. **返回**：详情/接收/分享面板 → 先关面板；二级 → 回一级；一级 → 退出页面（交给 NavDestination）。
10. **「官方预设」文案**：旧的「推荐配置」「微调键位」「添加到我的配置」在本轮统一改称「官方预设 / 复制并微调」。

## 7. 验收

1. 首页「选择方案 / 换游戏」→ 一级只看到游戏卡片（8 个），不出现 16 个方案的长列表。
2. 点「和平精英 / PUBG Mobile」→ 二级只有该游戏的 2 个官方预设 + 该游戏的我的配置；没有其它游戏。
3. 官方预设行有「只读」；详情没有直接编辑入口；点「复制并微调」→ 我的配置多一份副本，
   编辑器载入/保存编辑的都是该副本（原官方文件 rawfile 不变、再次进入官方仍原样）。
4. 我的配置随游戏隔离：给和平精英建副本后，进「荒野行动」看不到它；回和平精英能看到。
5. 未归类旧配置只在「未归类我的配置」出现；「改所属游戏」后归入对应游戏。
6. 背景截图：给游戏 A 在编辑器导入截图，切到游戏 B 的配置编辑器默认没有图；切回 A 又有；
   清除 A 不影响 B；旧无游戏配置仍沿用旧 `editor_bg_uri`。
7. 门禁：build / lint / arkts / 自检；真机 D4 走查完整链路并截图记录。

---

## 8. 实现记录（2026-12-18 16:00–16:30）

### 8.1 改动清单

- `pages/PresetPage.ets`（主改造）：删掉旧 `SegmentedControl` + 全量推荐列表 `listCard` + 全量我的配置 `savedCard`
  （约 -360 行），新增一级 `gameIndexView`（搜索 + 2 列游戏卡片 + 未归类入口 + `onlineTools`）与二级
  `gameDetailView` / `officialSection` / `myConfigSection`；`gamePickerSheet` + `pickGame` 改所属游戏；
  `applyFilter` 改成两级派生；`openGame/openUngrouped/closeGame`；`detailCard` 的「微调键位」改为
  「复制并微调」（`addToMyConfigs(true)`），删除官方直编 `loadIntoEditor`；`presetToMapping` /
  `addToMyConfigs` 写 `mapping.game = preset.game`；详情新增「所属游戏 + 更改所属游戏」与「编辑键位」。
- `mapping/CatalogModel.ets`：新增 `findGameByPackage(games, pkg)`（androidPackages 大小写不敏感）；
  `mapping/PresetSelfTest.ets` 新增 3 条断言（包名大小写、未知包名、空串）。
- `common/SettingsStore.ets` / `common/AppConst.ets`：`getEditorBgUri(game)` / `setEditorBgUri(uri, game)`
  按 `editor_bg_uri_by_game_<game>` 分开；`last_game_id`。
- `pages/EditorPage.ets`：`bgGameKey()`（`mapping.game`）；`bgFilePath()` 按游戏 `editor_bg_<safe>.png`；
  aboutToAppear 用 game key 读背景；导入/清除/加载失败均带当前 game key；6 处 mapping 替换
  （applyPendingPreset / importPreset / readToEditor / doLoad / restoreDefaultMap / restoreAutoSave）
  调 `reloadGameBackground()`；`readToEditor` 与 `restoreDefaultMap` 保留当前 `mapping.game`（设备回读
  不带包名不应丢游戏归属）；`EditorGuideCard` 已支持 `usbMode`（上一轮）。
- `view/EditorOverlays.ets`：编辑器「切换数据 → 本地存档」仍保留；**「官方预置」直接载入分组移除**，
  改为提示「官方预设只读：请从「选择方案 → 选游戏 → 复制并微调」进入」，杜绝编辑器内直接改官方的旁路。
- 资源：`zh_CN` `nav_preset` = 「选择方案」；`base/en_US` = 「Choose Plan」。
- 卡片的工程细节：一级 2 列 `Flex wrap`；首字 44vp 圆角块（不新增位图图标）；有「中文 / 英文」名时
  主名一行、英文名小字一行；全角冒号后换行；`官方 N · 我的 M` 统计；上次使用的游戏「上次」chip（不重排）。
- 没动 `DeviceHub` / 写入链路 / 协议编解码（复用上一轮）。

### 8.2 真机走查（D4 USB AOA，Pura 80 Pro+，2026-12-18 15:20–16:20）

1. 首页「选择方案 / 换游戏」→ 一级只显示 **8 个游戏卡片**，不再平铺 16 个方案；搜索/导入入口在顶部；
   底部「未归类我的配置（2）」。
2. 点「和平精英 / PUBG Mobile」→ 二级：顶部「‹ 全部游戏」+ 游戏名；「官方预设 · 只读」2 个（带只读徽标）+
   「我的配置 · 这个游戏」0 个；页面副标题明确「官方预设只读，要改请复制并微调」。
3. 点「官方预设」→ 详情：仅「发送到 USB 幽眼」「复制并微调」「分享方案」+ 只读提示，无「微调键位」/
   「添加到我的配置」。
4. 点「复制并微调」→ `官方预设 · 副本.json` 落盘，`game=com.tencent.tmgp.pubgmhd`、`deviceType=3`、
   `direction/mouse` 齐全；编辑器载入状态 `已加载存档: 官方预设 · 副本`，引导卡文案为「发送到 USB 幽眼」；
   返回二级后「我的配置 · 这个游戏 1 个」且行内有「编辑 / 写入」。
5. 切到「荒野行动」→ 我的配置 0 个（和平精英的副本不混入）；回「全部游戏」见「和平精英 · 我的 1」。
6. 「未归类我的配置 2 个」→ 详情有「所属游戏：未归类 / 更改所属游戏 / 编辑键位」；选「荒野行动」→
   `D4 · 当前配置 · 12-18 13-51.json` 的 `game` 从空改为 `com.netease.hyxd`，未归类变 1 个，
   荒野行动我的配置变 1 个。
7. **背景截图跟游戏走**（真机实测）：
   - 先前的 `editor_bg_uri` 旧单图仍指向 legacy（用于无游戏归属）；
   - 荒野行动编辑器初始 **没有**借用旧图 / 别的游戏的图（截图纯深色）；
   - 在荒野行动编辑器「选择相册截图」导入 2848×1276 截图 → 状态「已导入截图 …」，画面出现背景；
     prefs 出现 `editor_bg_uri_by_game_com.netease.hyxd = …/editor_bg_com.netease.hyxd.png`，文件 1.78 MB；
   - 切到和平精英的副本编辑器 → **无背景**；切回荒野行动的配置 → **背景恢复**（同一游戏的截图回来了）；
   - 在带背景且 `game=com.netease.hyxd` 的配置上再走「发送 / 更多 → 发送到 USB 幽眼」→ 成功，
     `hilog: hub USB 写映射 226 字节，宏 0 个，本地副本 D4 · 当前配置 · 12-18 13-51`，
     副本 `game` 仍保持 `com.netease.hyxd`（写后未丢游戏归属）。

### 8.3 门禁 / 自检

- `devecocli build` → BUILD SUCCESSFUL（含真机签名构建；收尾回滚 `build-profile.json5` 与 `oh-package-lock.json5`）。
- `devecocli check lint` → 0 Error / 16 Warning（无新增）。
- 新增 `findGameByPackage` 3 条自检断言（Catalog 自检）。
- 截图保存在 `docs/shots/ui-redesign/final-1218-game-first/`。
- 未验：K3 BLE 真机路径（本轮同上一轮仍没接 K3）；背景只实测了「荒野行动有一张、和平精英没有（不串用）、
  切回荒野行动恢复」这一组；没有分别给两个游戏各导入一张图；改所属游戏后背景随 `mapping.game` 走，
  实测的是「把 D4 当前配置改到荒野行动 → 在该游戏编辑器导入并记住背景」这一条路径。

### 8.4 独立只读复核（codex-verify-ia，2026-12-18 16:30）与处理

独立子代理审查未提交 diff 后给出「有阻断，不建议直接提交」。处理：

| 复核发现 | 处理 |
|---|---|
| `build-profile.json5` 的临时本机签名（signingConfigs + 口令）在 diff 里，禁止入库 | **提交前已回滚** `build-profile.json5` 与 `oh-package-lock.json5`（本节时仍临时存在，收尾 `git checkout`） |
| `loadBackground`/`reloadGameBackground` 均为未 await 的异步，连续切游戏时旧请求晚到会把旧游戏背景写到新配置；旧请求失败还会清当前 game 的 key | **已修**：EditorPage 增 `bgLoadSeq` 单调序号；`loadBackground` 开始时捕获 `forGame=bgGameKey()`；`createPixelMap` 返回后若序号过期则只释放 PixelMap、不写状态；catch 只有在序号仍最新时才清状态/清 `forGame` 的 key；`aboutToDisappear` 先 `bgLoadSeq += 1` 作废在途请求 |
| `readToEditor` 设备回读后无条件继承旧的 `mapping.game`，可能把 B 游戏设备内容错归 A | **已修**：设备回读只带数字 gameId（不是目录 id）→ 不再继承旧归属，`mapping.game = ''` 进「未归类」（旁边注释说明原因）；`restoreDefaultMap` 的「同一配置内恢复默认」仍保留当前 game |
| 归属按 `androidPackages` 多包名/大小写/旧 gameId 解析，但背景 key 用原始 `mapping.game` → 同游戏可能被拆成多张背景 | **已修**：`PresetPage.canonicalGamePackage()` 把所有归属（presetToMapping / addToMyConfigs）规范化为主包 `androidPackages[0]`；`pickGame` 本就用主包；旧数据若仍为副包名，`savedGameIdFor` 仍能归到同一游戏（背景 key 规范化对新数据生效） |
| 在线刷新后游戏/官方项 ForEach key 未含名称/标题等可见字段，内容变但 key 不变可能复用旧节点 | **已修**：visibleGames key + name/category/presetIds.length；official & other key + title/ratio/keyCount/device |
| 未归类页顶部与 SectionCard 重复「未归类我的配置」；Index/DevicePage/UsbDevicePanel 仍写「推荐配置」 | **已修**：SectionCard 改「未归类列表」；「推荐配置」统一改「选择方案」等新文案 |

复核确认通过：官方详情的「复制并微调」确为 `addToMyConfigs(true)` 先保存副本（带 `mapping.game` 与 `deviceType`）再 `pendingSavedName` 打开编辑器；
`pickGame` 写回并刷新；`savedGameIdFor` 隔离/未归类；`EditorOverlays` 的官方预置直载分组已删；无其它可达的官方直编旁路。

**尚未做**：复核提到的「逐包名做多套背景」实测（当前以规范主包名为 key，多包名都归并到同一游戏同一张）；K3 BLE 真机回归。如实保留为未验。
