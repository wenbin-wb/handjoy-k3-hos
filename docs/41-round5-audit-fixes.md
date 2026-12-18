# 41 · 第五轮「自查审计」新 issue 修复（#150–#167）

> 2026-12-19。在完成第四轮全部 issue（#93–#143、#90）与体验优化 #146/#147（PR #149，merge `b6358a0`）之后，
> 又用 6 个只读审计代理从「协议 / 设备层 / 编辑器 / 方案库 / 工程质量 / UI 文案」六个维度做了新一轮深挖，
> 去重后在 GitHub 新开 18 个 issue（#150–#167：高 10、中 7、低 1），并逐条修复。

## 1. 结论

- `devecocli build` → BUILD SUCCESSFUL
- `devecocli check lint` → 0 Error / 14 Warning（均为原有 `@Component` 性能提示）
- `devecocli check arkts` → 0 error / 24 warning（与 #146/#147 新增权限相关的既有提示）
- `node tools/run-selftest.mjs` → **825/825** 通过（12 组；新增 AppLog 18、CatalogUrlSafety 30、DeviceHubReconcile 1；Xiaoyao 186、Preset 100、Catalog 43）
- 独立只读复核：两名复核者分别复核协议/安全/设备与编辑器/方案库修复（见本文件 §4）
- 复核发现并修正：B1 #151 IPv6 非规范写法 / IPv4 十六进制八进制主机绕过（补充解析器+6 条断言）；B2 #158 竞态自检接入 runner；P1 EditorPage 删除存档入口清镜像指针；P2 #155 极窄画布封顶；P3 微调链绑定选中目标；P4 重置后编辑框草稿收口；若干过期注释。
- **全程无真机**（`devecocli device list` 没有活跃设备）：所有交互/时序相关修复仍待真机验证。

## 2. 新 issue 与修复

| Issue | 严重度 | 问题 | 修复 |
|---|---|---|---|
| #150 | 高 | AppLog.sanitize 分隔符正则可被设备名里的 `"` / `…` 绕过，脱敏失效 | 三条设备名规则由懒惰匹配改贪婪回溯到行内最后一个分隔符；新增 `common/AppLogSelfTest.ets`（18 条，注册 `AppLog` 组） |
| #151 | 高 | CatalogSync 私网/环回校验可被 `[::ffff:127.0.0.1]`、`2130706433`、`0x7f000001`、`127%2E0%2E0%2E1`、`localhost.`、`[fc00::1]` 等绕过 | host 先 decodeURIComponent→小写→去尾点；拒纯数字/0x；解 IPv4-mapped IPv6（点分与十六进制）；`fc00::/7`/`fe80::/10` 段判断；新增 `mapping/CatalogSelfTest.ets`（24 条，`CatalogUrlSafety` 组） |
| #152 | 高 | supportFireSwitch 鼠标形态尾 decode 用了键盘反查表，EX1–EX5 回读变键盘键 | 改 `mouseButtonKey(devByte)`；补 EX1–EX5 往返断言 |
| #153 | 高 | H1/H2（176/177）反查表用有符号 `-115/-116` 建 key，decode 永远查不到 → 丢键 | `buildDeviceToKey` 的 key 统一 `& 0xFF`；补 176/177 往返断言 |
| #154 | 高 | 撤销/重做：整份映射替换不清历史、禁用态可点、微调不入栈、空拖拽入栈 | 新增 `resetUndoHistory()` 并在 7 个整份替换入口调用；`.enabled(canUndo/canRedo)`；空栈 toast；`nudgeChainActive` 合并相邻微调入栈；`onKeyDragStart` 判空提前 return |
| #155 | 高 | 「松」点/分身点初始错开在画布边缘失效，退化为完全重叠 | `staggerDx/staggerDy(baseX,index)` 按母键是否越过画布中点动态选方向；夹紧后仍与母键同点则反向兜底 |
| #156 | 高 | `CatalogConst.KEY_TYPES_ALLOWED` 缺 24/26/27 → 含新类型在线预置被硬拒 | 补 24/26/27；PresetSelfTest 增 4 条（含 type25 仍拒的回归） |
| #157 | 高 | #146 重命名/删除「我的配置」未同步 DeviceHub 自动副本指针 → 「微调当前键位」报「加载失败」 | SettingsStore 新增 `renameDeviceMirrorPointers`/`clearDeviceMirrorPointers`（getAllSync 枚举镜像 key 前缀）；renameSaved/deleteSaved 成功后调用 |
| #158 | 高 | `reconcileConfigModeAfterSwitch` 与 `configModeChain` 竞态，release 后迟到 reconcile 可把 active 留 CONFIG | 抽 `DeviceHub.reconcileConfigModeCore(deps)`：await 旧设备 HID 后**复检 configModeRequired**，收尾统一 `enqueueConfigMode()`；新增可控 Promise 的竞态自检 |
| #159 | 高 | USB identityChanged 自动重连无 manualConnect 门禁，会抢走用户手动选的 BLE | `YouyanSnapshot.manualConnect` + `connect(manual=true)`；`refreshAccessory` identityChanged 内部重开传 `connect(false)`；`onUsbState` 抢占 preferred 需 `s.manualConnect` |
| #160 | 中 | USB/BLE 共用同一个「首次引导不再提示」开关 | 拆 `HOME_GUIDE_DISMISSED_BLE/USB`；EntryAbility 一次性迁移旧值（迁移标记）；Index 按 kind 读写；SettingsPage 重置同时清两个 key |
| #161 | 中 | 19.5:9 屏上屏幕比例匹配提示恒「不匹配」 | `ratioMatchLevel` 改长宽比数值分级（≤5% 大致相符 / ≤10% 略有差异 / 否则差异较大），新增 `ratioStringToValue` 稳健解析 |
| #162 | 中 | 设置重置后 PresetPage 的 sourceUrl/sourceDraft 残留，可能「保存」复活已清空的自定义源 | `onShown` 重读 `SettingsStore.getCatalogUrl()`，仅当编辑框未展开时同步 draft |
| #163 | 中 | 磁吸参考线只接入按键拖拽，摇杆/方向盘/视角未接入 | `magnetSnapDesign` 加 4 个 exclude 参数；onMotion/onDirection/onMouse PanUpdate 接入 |
| #164 | 中 | 新控件缺 focusable；EditorLineLayer 每次 build 重绘；颜色硬编码 | 补 `.focusable(true).tabIndex(0)`；`@State mergedCanvasLines` 缓存（15 处 guideLines 赋值后 `rebuildMergedCanvasLines()`）；颜色改命名常量 + 注释（对应 editor_text_primary / editor_highlight） |
| #165 | 中 | hosBundles 全空 → 「一键直达游戏」恒不触发；GET_BUNDLE_INFO 权限不可达 | 文档说明（README + docs/40 §4）：数据源待确认，当前不生效 |
| #166 | 中 | records>255 时 `out.u8(records)` 静默回绕 | 字节行为按 Android 原版不变；把 `lastEncodeTruncated` 条件扩为 `records > 255`，让调用方（USB 已有 truncated 检查）能感知；补 255/256/300 边界断言 |
| #167 | 低 | 「重命名/复制为新配置」弹窗无防重复打开 | open 前先 `close()` 旧 controller（共用同一 controller 字段） |

## 3. 测试补充

- `XiaoyaoSelfTest`：+17 条（EX1–EX5 鼠标形态、H1/H2、records 边界）
- `PresetSelfTest`：+4 条（#156）
- 新增 `common/AppLogSelfTest.ets`（18 条，#150）并注册 `AppLog` 组
- 新增 `mapping/CatalogSelfTest.ets`（24 条，#151）并注册 `CatalogUrlSafety` 组
- `DeviceHubSelfTest`：新增 `runDeviceHubReconcileRaceSelfTest`（#158），**尚未接入 `run-selftest`/DiagnosePage**（因此不计入 818 总数，仅在临时副本中人工验证通过）；后续可把 `runDeviceHubSelfTest` 改 async 后接入

## 4. 独立复核

两名只读复核者（review-r5-a：协议/安全/设备；review-r5-b：编辑器/方案库）对本轮改动做了审查：
- review-r5-a：判定 2 个阻断（#151 仍可被非规范 IPv6 / 八进制十进制 IPv4 绕过；#158 新自检未接 runner）与 2 个低风险提示（引导切 kind 收起、过期注释）。已在合并前修复（新增 `parseIpv6Groups`/`parseIpv4NumberHost` 与 6 条断言；`DeviceHubReconcile` 组接入 runner → 825/825；Index `guideVisible=!guideDismissed`；并给 reconcile 的 fire-and-forget 加了 `.catch`）。
- review-r5-b：结论可合并；指出 #157 漏 EditorPage 删除入口（已补）、#155 极窄画布封顶（已改 `room/(index+2)` 封顶）、nudge 链跨控件合并（已绑定 `nudgeChainUid` 并在改类型/点数/触发方式处断链）、#162 编辑框打开时仍留旧 draft（已改为以最新 URL 为准并收起编辑框）与若干过期注释（已改）。

## 5. 已知残留（新增 / 未做）

- #151 仅字符串层规范化：不做请求前 DNS 解析，DNS rebinding（合法域名解析到内网 IP）仍未堵上；建议后续单独立项。已覆盖 WHATWG 等价 IPv4 数值写法与非规范 IPv6 展开。
- #158 新竞态自检尚未接入正式 runner/诊断页；真机时序（双连接 + 编辑中切换 active + 退出）待验。
- #166 仅在 truncated 标志上暴露记录数回绕，未在 UI 层做提示/拦截（当前既有配置规模理论上很难触发）。
- #151 内嵌 IPv6 全形态/其他特殊数字表示（如八进制）未逐一枚举，已覆盖主流绕过向量；如需更强可改为白名单。
- #164 EditorLineLayer 的颜色未走 `$r` 令牌解析（Canvas 内无已验证的资源解析先例），用命名常量 + 注释记录当前取值；令牌改动需同步。
- 与更早轮次相同：#105 编辑器多宏 UI、#116 部分性能项、#131/#140/#141 的全仓铺开仍未做。
- 所有交互/时序的真实设备表现（#109/#110/#111/#138 等）仍未真机验证。
