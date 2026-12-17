# 33 · 第九轮 K3 真机验证记录（2026-12-17 下午，Pura 80 Pro+ + K3 8.5.898）

> 设备：HUAWEI Pura 80 Pro+（LMR-AL10，API 26）蓝牙已连 HJ K3（V2 0xFFF0，固件 8.5 / 序列号 3110106900220581）。App 重新安装 **12:40 的 signed HAP**（含第七～九轮）。
> 工具：`devecocli device/app/ui`（layout/find/click/swipe/scrollsearch/screenshot）+ `hdc shell hilog`。未做设备写入（写入类检查见 §3）。
> 结论：**第六～七轮的 UI/文案修复在真机基本通过**；**在线同步的 404 = 仓库私有 + Pages 未开**，已解决并真机复验。

## 1. 真机验证结果（通过）

| 项 | 证据（真机 UI）|
|---|---|
| 安装/启动 | `device app install --replace entry-default-signed.hap` 成功；启动后首页出现「USB 幽眼」「使用必看」 |
| 首页 | 「已连接 / V2（0xFFF0）」「HJ K3 F82」「当前生效方案 配置 1（常用 / 自动）」「3 步上手」；关闭专业模式后技术信息卡不显示 |
| 设置 · 设备型号 | 候选出现 **D4**（用户新 `HjConst` 的 D4 精确识别）|
| 专业模式 | Settings「高级选项 → 专业模式」切换有效：开→预设详情出现 游戏包名 / 适用机型（型号 3）/ 虚拟坐标系 / `#id` `type` `x,y`；关→只剩 键名、适用机型（Kmax / Kmax2 / D3 / D4）、宽高比、按键数 |
| 推荐配置页 | 标题「推荐配置 16 个」；行内按钮「写入键盘」；「我的配置 1 份」；详情无 `#id/type/坐标`（关专业模式）|
| 写入确认框（未确认）| 「…写入键盘配置 1（常用 / 自动），覆盖当前映射。注意：该配置与当前手机分辨率不匹配（配置按 16:9 制作，当前屏幕为 19.5:9）。应用后需要自行调整按键位置。是否继续？」→ 点「取消」退出，**未写设备**；F4 比例提醒 + 去 A 空间措辞通过 |
| 设备页 | 「4 档压枪力度」「压枪档 1–4」「键盘当前档」「正在编辑：压枪档 1」「4 档压枪力度：每档 0–100…」→ 压枪档改名通过 |
| 使用必看 | 「首次连接 K3（4 步）」4 步步骤齐全（K3 开机 / 进入配对状态 / 连接键盘鼠标 / 连接 K3）；「直接写入键盘（推荐）」；无「设备测试」 |
| 编辑器 · 更多 | 菜单项「保存到键盘 · 配置 1（常用 / 自动）｜Win+Alt+1」「…配置 2（备用 / 手动）｜Win+Alt+2」「恢复默认」「保存到本地」「恢复自动存档」「设置游戏名称」「技术信息（包名 / 分辨率，排查用）」「导入游戏截图（鸿蒙补充）」「演示按键」「使用帮助（快捷键 / 物理开关 / 排查）」|
| 编辑器 · 使用帮助浮层 | 能打开；排查文案「2. 到「按键测试」页按一下，确认键盘硬件有反应」→ `EditorHelpOverlay` 用词已统一 |
| **helpVisible 遮挡物理键** | **用户手动按 K3 键：无新增控件**（符合 `handleInput` 的 helpVisible 门禁）→ 通过 |
| 诊断页 | 协议自检 **105/105 全部通过**；预置→设备编码 **54/54**；宏编码 **79/79**（新文案）；映射编辑器 **89/89**；幽眼 USB 协议 **49/49**（仅看卡片计数，未逐一比对）|

## 2. 在线同步：已解决（非代码问题）

- 修复前：真机点「检查在线配置更新」~5s 后 →「在线更新失败，继续使用内置库（https://raw.githubusercontent.com/…/catalog：HTTP 404）」。
  原因：仓库 **PRIVATE** → GitHub Pages 未开 + raw/jsdelivr 公网不可见。
- 已做：`gh repo edit … --visibility public`（visibility=PUBLIC）；`POST /repos/.../pages`（source: main / 根目录），Pages 构建 `built`。
- 现在三个源都 200：pages.github.io（`/handjoy-k3-hos/catalog/index.json`）、jsdelivr、raw。
- 真机复验：
  - 第一次（Pages 还在构建）→「**更新成功 16 项**」`上次同步：2026-12-17 14:57`，log「在线目录同步成功：16 份预置 / 8 款游戏（cdn.jsdelivr.net）」（说明换源成功）。
  - Pages 构建完再点 → 「**已是最新**」（ETag 304 命中）。
  - 取消：点后按钮确实变「取消检查」+「正在检查在线配置（最长约 60 秒，可点「取消检查」）…」；但两次都因源很快失败而没抓到「已取消在线检查」终态（取消按钮与文案可见已验）。
- 备注：GitHub Pages 首次构建需要约 1–2 分钟；构建期间第一源会 404 后自动换 jsdelivr（正常降级）。

## 3. 真机日志里看到的两条（暂未定性，留观察）

- `14:10:46 ble/GATT 原生操作超时后 5000ms 仍未结束，断开连接并让本次失败`（`HjBleCentral.waitGattSettled` 的看门狗；随后可能自动重连，14:15 检查仍是「已连接」）。
- `14:56 ble/读取 RSSI 失败：2900099（Operation failed）` 一次；`14:57 在线目录源不可用：github.io … HTTP 404，换下一个源`（Pages 构建前，属正常换源）。
- `长时任务申请失败 9800005（不影响使用）` 两条（`KeepAlive` 申请后台长时任务失败，App 自己标注不影响使用）。

## 4. 还没做 / 未验证（下轮或下个会话）

1. **整轮 UI 重做（用户已决定新开会话专门修 UI）**：用户原话「现在 UI 太差了，我准备新开会话专门去修」。本轮已确认的 UI 文案/对比度修复只是“不太难看”，整体设计仍需重做。
2. 涉及**写设备**的 K3 项未做：「当前生效方案」在编辑器保存后刷新、`saveAuto` 自动存档、引导卡遮挡画布、重连次数上限 3、重置设置清引导标记。
3. 引导卡：`editorGuideDismissed/homeGuideDismissed` 目前为已 dismiss 状态，未触发显示验证。
4. USB 幽眼（D4/K5/K6）真机未验证；`docs/31` §6 清单待做；`docs/32` §1 的 G1–G8 静态缺口仍在。
5. 未跑 `devecocli verify` 等自动化；变更后 build/lint/arkts/harness 见 docs/32。

## 5. 仓库状态

- HEAD `b8de06a`（PR #92 merged）；工作区干净（写完本文件后会再提交一次 docs）。
- 仓库 visibility = **PUBLIC**；GitHub Pages 已启用（main / 根目录）。**注意**：git 历史早期提交（`82e0298` 引入、`a643533` 移除）里有 `build-profile.json5` 的 signingConfigs 加密串（`storePassword`/`keyPassword` + 本机 p7b 路径）；用户确认「没有敏感信息，直接公开」。如日后要清理需改写历史并 force push（未做）。
- 安装包：`entry/build/default/outputs/default/entry-default-signed.hap`（12:40 构建，已装在手机）；`build-profile.json5` 已还原为无签名版本。
- 真机测试截图/layout 存档：`/tmp/k3verify/`（临时）。
