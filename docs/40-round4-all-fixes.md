# 40 · 第四轮深度审核 issue 全部修复汇总（#99–#143、#90）

> 2026-12-19。第四轮审核（总览 #143）新开 45 条（高 7、中 33、低 5）。
> 其中 #98/#107/#124 已在 PR #145 合并（`ebdf8b4`）；其余 42 条 + 总览 #143 + 基准升级跟踪 #90 在本轮完成，
> 本轮 PR 合并后 44 个 open issue 全部关闭。全程无真机（`devecocli device list` → No active devices）。

## 1. 结论

- `devecocli build`：BUILD SUCCESSFUL。
- `devecocli check lint`：0 Error / 14 Warning（全部为原有 `@Component` 性能提示）。
- `devecocli check arkts`：0 error / 22 条权限声明 warning。
- `node tools/run-selftest.mjs`（新增无头自检入口）：**751/751** 通过，
  分 Xiaoyao 169、Macro 90、Youyan 55、Edit 102、XyPresetBridge 64、Preset 96、Catalog 39、DeviceHub 26、Hj 110。
- `python3 tools/validate-catalog.py`：ALL OK（LF 与 CRLF 两种检出均通过）。
- 独立只读复核：协议（verify-proto-r4）与 UI/工程（verify-apps-r4）两轮复核；已按复核修完 4 个阻断（B1–B4）与 1 个重要问题（I1），复核复验后确认。
- **未验证**：无真机，所有设备时序、USB/BLE 生命周期、安全区/布局、长时保活与 `backgroundModes` 生效性未做真机走查。

## 2. 逐条状态

| Issue | 本轮处理 | 备注 |
|---|---|---|
| #99 | 修 | type23：鼠标分支仅 USB≥8.11 按 `macroIds` 多引用写 `[136][a2][idx]`；键盘分支按 `zc.java:427-438` **没有 USB 门控**（issue 正文与源码相反，以源码为准），净 count 为 refs−1；鼠标分支净 refs |
| #100 | 修 | 删除 `REPEAT_SWITCH_DEFAULT=171` 默认写尾；仅 `≥8.2.844 && repeatSwitch>0` 写；鼠标形态 `81 01 d 85` / 键盘 `84 dev 85` / K5K6K7 额外 01；`g` 来自 type7 与鼠标 type20 |
| #101 | 修 | 删除 type20 per-key switchKey 尾；全局 `supportFireSwitch` 尾 `81 01 key 84` / `84 key 84`（K5K6K7 再 01），位于 keys 后、repeat 尾前；模型/桥接/EditCodec/EditStore/decode 透传 |
| #102 | 修 | MOBA 3/4/5/6 键盘分支统一；K3/D4 count=1；K5/K6/K7 `c.c(h)` 门限（`mobaAttribute==null` 不写字节、count=1，与源码一致；完整 K5 mobaAttribute 模型未做） |
| #103 | 修 | type24/26/27 鼠标/键盘编码、版本门限、decode、EditCodec 类型域/SERIALIZED_TYPES/桥接（`support.deltaTime*`） |
| #104 | 修 | raw 415–424→180–189、176/177→-115/-116；K 10009/10010；`keyToDevice(180..189)` 反向表补齐（复核 B1）；H1/H2 名称 |
| #105 | 修（协议/持久化）；编辑器 UI 仍单宏 | `macroAttributes[]` 优先 + 旧单数兼容；`macroIds/macroIndexes`；多引用编码/decode 合并；编辑器宏面板多宏交互未改（保留 `macroId` 兼容） |
| #106 | 修 | `XyMouse.resetTime` 模型/桥接/EditCodec/EditStore；`writeMappingUsb` 在 `writeParams` 后按 `≥8.8.199 && mouse!=null` 发 `[1,20,...]`；自检期望更新到新基准 |
| #108 | 修 | `DeviceSwitcherSheet` 内承接扫描结果（连接/无结果/扫描中）；Index 不再关闭面板才扫描 |
| #109 | 修（静态，需真机） | Host 读循环仅 fatal code（14400001/14400008/14400013）累计错误，超时/未知按无数据退避；AOA 未动 |
| #110 | 修（静态，需真机） | `appInBackground`；后台不 CONFIG、连接完成补 HID(0)、回前台非编辑恢复 HID；退后台 USB 与 BLE 并行；1s 重发 |
| #111 | 修 | 仅手动 connect 更新 preferred；`switchActive` 同 kind 也钉 preferred；USB 写成功用开始快照保存本地副本 |
| #112 | 修 | YouyanSession 写成功后更新 `state.*` + emitState；UsbDevicePanel 写入 busy 串行；refresh 改回包等待窗口（可取消） |
| #113 | 修 | UsbDevicePanel 草稿按设备 key + dirty 标记回填，空串/0 保留，换设备才重置 |
| #114 | 已由上轮 #93 修复并确认 | DevicePage `panelRefreshTick` → UsbDevicePanel `@Watch` loadSaved |
| #115 | 修 | `lastKind` + USB 拔出空态（重新检测 USB/回首页），不再显示旧蓝牙数据 |
| #116 | 大部分修 | YouyanSession KEY_MOUSE 不再 emitState；HjSession inputs 环形缓冲 + InputRow.id；Index.onState 不每帧 syncFromSettings；BLE hex 部分门控；`PresetPage.applyFilter` 每帧未改（已随不广播而缓解） |
| #117 | 修 | 协议 `walkKey>0` 门控 + K5K6K7 额外 82 编/解码；UI 静步键捕获、默认 walkOn=0、validate/告警 |
| #118 | 修 | 引导卡显示时 handleInput 早退 + 工具栏入口门禁 |
| #119 | 修 | `macroActionRevision` 进 ForEach key（增删动作/整映射替换时递增），避免旧卡片节点 |
| #120 | 修 | `cfgSelIndexByKind` 未映射返回 -1；EditorPage 全部 cfgSel 边界安全；未支持类型只读提示 + 改 type 需确认 |
| #121 | 修 | 删除宏确认弹窗（宏名/动作数/绑定数）；视角菜单语义修正（有则“移除视角（需确认）”，无则“添加”），删除后抑制自动复活 |
| #122 | 修 | 背景原子导入（tmp→解码验证→rename→setKey）；load 仅 ENOENT 清 key；切游戏重置显隐/透明度；FNV-1a64 文件名；清除入口 |
| #123 | 修 | 保存面板内错误、失败不改 title/desc；写前不再 live reorder；busy 不丢抬起；a11y role/text/输入高度 |
| #125 | 修 | 多行 `.d` 按设备族+比例选行（`parseFileTextAt`）；无 game JSON 兜底 `''` 不写 imported |
| #126 | 修 | 「我的配置」详情增加分享/导出（独立 savedShare 状态）；`fromEditMapping` 支持新字段 |
| #127 | 修 | mergeGames 内置优先；官方 N 按 metas 派生；CatalogSync staging 目录原子写缓存 |
| #128 | 修 | 重置披露逐项、async 清 catalog_cache/背景图/日志、AppLog.clear；重置行 360vp 不再右裁 |
| #129 | 修 5 项 | runDemo 不限 kind + 文案；USB 无记录文案/maxLines(2)；错误单一承载/清除；扫描空态去重/清旧结果/时间；layout_override_seq 即时重算 tier |
| #130 | 修 | HelpPage 按 USB/BLE 分节；Diagnose 失败优先/折叠/≥12fp/复制失败项；导出改 DocumentViewPicker + 剪贴板兜底 |
| #131 | 部分（作用域内） | Toast 默认时长统一；DesignComponents/Widgets/ConfigShareSheet + 各页 Text 按钮 focusable/clickEffect/触控；字号令牌化。全仓 117 处未全部铺开 |
| #132 | 修 | 三份 `privacy_content` 披露 USB/联网目录/后台保活 |
| #133 | 修 | saveSource 校验/query 拒绝/掩码；applying 禁导航；canApplyNow writeBlockedReason；未连接文案；统一 applyLabel；loadList 不覆盖详情；applicability 复检；validatePreset game 归属校验 |
| #134 | 修（作用域内 8 项） | 刷新重读固件；flash 超时重试；换设备重开；canWrite 原因；write 结果字段（backupSaved/macroWritten）；recoilBusy 提示；术语/AI 状态 |
| #135 | 修 | CatalogSync 全部异步 fs；EditStore.list 元数据缓存（save/remove 失效）+ localMirrorName 只读指针 |
| #136 | 修 | EditorPage pageAlive 标志（await 后检查、离页后不挂 PixelMap）；UsbDevicePanel timer/disposed 清理 |
| #137 | 修 | URL 仅 https + 拒 userinfo/环回/私网；日志与 meta 只存 origin；响应体 2MB、分享文本 256K、JSON 512K/400 keys、文件 1MB 上限；CatalogModel game 归属 |
| #138 | 修（需真机） | module.json5 EntryAbility 加 `backgroundModes: ["bluetoothInteraction"]` |
| #139 | 修 | validate-catalog 文本归一换行哈希（LF/CRLF 均 OK）+ `.gitattributes`；新增 `tools/run-selftest.mjs`（9 组无头入口）并接入 check.sh/ps1；CI 未改 |
| #140 | 部分 | AppLog.sanitize 覆盖「正在连接 …」；HjBleCentral/DeviceHub/部分页面 catch 补记异常对象、宏名脱敏。全仓约 100 处 catch 未全改（清单见 docs/39） |
| #141 | 部分 | 清除若干未用 import/常量/方法（YouyanBytes、LinkKind、XyDeviceProfile、SUB_POINT_VP、disconnectUsb、loadCachedGames/listCachedPresets 等）；分层重构未做 |
| #142 | 修 | README 去除「中英双语」过度承诺；docs/07 颜色/断言数/目录树/AppStorage/脱敏；docs/34 更正 |
| #143 | 总览回复并关闭 | 45 条逐条状态见本文件与 docs/39；#98/#107/#124 在 PR #145 |
| #90 | 基准跟踪回复并关闭 | 基准升级的遗漏项（#99–#106 等）本轮已对齐；D4 USB 等说明已更新 |

## 3. 复核发现并修正（阻断级）

- **B1**：#104 只补了 `normalize(415–424)` 的 raw→内部映射，反向 `keyCodeAt300() → buildKeyToDevice()` 未补 180–189 → `keyToDevice=0` → validate 拒写。已补 `case 415..424` 与反向断言。
- **B2**：#100/#101 两全局尾顺序写反（repeat 尾在 support 尾前）；正确 `keys → supportFireSwitch → repeatClickSwitch → USB`。已调整并补双尾存在断言。
- **B3**：#102 只处理 type3，type4/5/6 键盘键空流被 validate 拒；已改 3/4/5/6 共用 MOBA 分支并补类型表/断言。
- **B4**：#103 type26 的 deltaTime 读 `attribute.deltaTime*` 路径错；真实 `.d` 是 `attribute.support.deltaTime*`。已改并兼容旧紧凑夹具；`XyBridgeConst.SERIALIZED_TYPES` 补 4/5/6/24/26/27。
- **I1**：#117 K5/K6/K7 Direction 的额外 82 只在编码写、decode 未消费 → 重编码漂移；decode 加可选设备档并在 K5K6K7 多 skip 1 字节。
- **I3**：#126 `fromEditMapping` 补齐 macroAttributes、deltaTime、resetTime、supportFireSwitch、repeatClickSwitch。

## 4. 已知残留（如实）

- 无真机：全部设备时序、后台/保活、安全区/布局未走查；文档未宣称已验证。
- #102 K5/K6/K7 的 `mobaAttribute != null` 分支（useForMouseDirection/stopKey/gameMobaR）未建模（K5 映射写入仍被 `mappingBlockReason` 挡住）。
- #105 编辑器宏面板仍按单宏交互（数据层/编码/持久化支持多宏）。
- #116 `PresetPage.applyFilter` 在收到状态广播时仍重算（KEY_MOUSE 已不再广播，频率大降）；BLE 部分帧 hex 仍构造。
- #131 未全仓铺开字面量字号/重点按钮；#140 catch 未全仓改；#141 分层重构未做（view 业务/DeviceHub 拆分）。
- #139 CI workflow 未改（仅本地门禁工具）；`check.ps1` 本机无 pwsh 未实测。
- 自检为 Node 纯逻辑（无设备），不等于真机验证。
- **#165**：#146 新增的 `offerGameLaunch`（一键直达游戏）与 `module.json5` 的 `GET_BUNDLE_INFO` 权限，当前对内置全部 8 款游戏均不生效——`catalog/games.json`、`rawfile/games.json` 的 `hosBundles` 字段全部为 `[]`（共 16 处），`offerGameLaunch` 在 `hosBundles.length === 0` 时直接 return。即该权限声明的能力在当前数据源下不可达，待人工核实各游戏的鸿蒙原生包名并填入 `hosBundles` 后才会生效。

## 5. 相关文档

- [39-round4-eng-fixes.md](39-round4-eng-fixes.md)（工程组明细）
- [38-round4-high-fixes.md](38-round4-high-fixes.md)（#98/#107/#124）
- [37-round10-issue-fixes.md](37-round10-issue-fixes.md)（#93–#97）
