# 文档索引

本目录收录当前版本仍有效的技术规格、平台调研与设计记录。产品概述与构建方式见 [README](../README.md)。

## 产品与交互设计

| 文档 | 内容 |
|---|---|
| [44-round8-type20-shot-assist.md](44-round8-type20-shot-assist.md) | 第八轮 #199：辅助射击（type20）按键类型入口与 4 档 support 力度面板 |
| [45-round9-detail-panel-standby.md](45-round9-detail-panel-standby.md) | 第九轮：按键详情布局修复（可滚动区变大）+ 删除微调步进器 + 安卓同款「?」待设置键 |
| [43-round7-editor-ux-fixes.md](43-round7-editor-ux-fixes.md) | 第七轮用户反馈的编辑器体验修复（#191–#195）：顶部遮挡/磁吸/分身虚线/帮助/停运游戏 |
| [42-round6-ux-audit-fixes.md](42-round6-ux-audit-fixes.md) | 第六轮体验/UI/交互深挖审计（#169–#186）：18 项修复、复核与 backlog |
| [41-round5-audit-fixes.md](41-round5-audit-fixes.md) | 第五轮自查审计新 issue（#150–#167）修复汇总：协议/安全/设备/编辑器/方案库逐条修复与测试补充 |
| [40-round4-all-fixes.md](40-round4-all-fixes.md) | 第四轮深度审核全部 issue（#99–#143、#90）修复汇总：逐条状态、复核阻断项、验证数字与已知残留 |
| [39-round4-eng-fixes.md](39-round4-eng-fixes.md) | 第四轮工程/安全/性能/文档修复：#135 CatalogSync 异步 IO、#137 URL/响应体上限、#138 backgroundModes、#139 哈希/无头自检、#140 日志脱敏、#142 文档更正（含未做/转交清单） |
| [38-round4-high-fixes.md](38-round4-high-fixes.md) | 第四轮审核高优先项接手：#98 鼠标键分支表、#107 写入目标 token、#124 K3 内置预置适用族 |
| [37-round10-issue-fixes.md](37-round10-issue-fixes.md) | 第十轮 issue #93–#97 修复记录：协议容量/循环宏/鼠标键宏、生命周期令牌、本地副本按游戏隔离、安全区与编辑器细节 |
| [36-game-first-preset-ia.md](36-game-first-preset-ia.md) | 游戏优先的两级方案库：一级游戏卡片 → 二级官方预设 / 该游戏的我的配置；官方预设只读与复制闭环；我的配置按游戏归属；对齐背景截图跟游戏走 |
| [35-unified-device-refactor.md](35-unified-device-refactor.md) | 统一设备模型：BLE / USB 共用一套「当前设备」状态、能力矩阵与写入入口；D4 无回读本地副本闭环 |
| [34-ui-redesign.md](34-ui-redesign.md) | UI 重设计：主题令牌、公共组件、配置导入导出与分享、真机走查 |
| [07-hos-app-standards.md](07-hos-app-standards.md) | HarmonyOS 应用工程规范与分层边界 |

## 协议与数据

| 文档 | 内容 |
|---|---|
| [01-ble-protocol.md](01-ble-protocol.md) | BLE 协议规格、GATT 通道、型号识别 |
| [03-mapping-model.md](03-mapping-model.md) | 键位映射数据模型与运行时映射引擎 |
| [09-mapping-presets.md](09-mapping-presets.md) | 预置数据层、内置预置、`.d` 解析与校验 |
| [11-xiaoyao-protocol.md](11-xiaoyao-protocol.md) | 逍遥模式协议与映射写入 |
| [28-android-1.30.3.3326-diff.md](28-android-1.30.3.3326-diff.md) | Android 版 1.30.3.3326 行为对照（兼容基准） |

## 平台调研

| 文档 | 内容 |
|---|---|
| [04-harmonyos-capability.md](04-harmonyos-capability.md) | HarmonyOS 平台能力边界调研 |
| [30-harmonyos-usb-accessory.md](30-harmonyos-usb-accessory.md) | HarmonyOS USB Accessory 的 API、权限、读写与热插拔 |

## 素材

- [screenshots/](screenshots/)：当前版本的界面截图（最终两轮）。
- [fixtures/slot-A-readback-225B.txt](fixtures/slot-A-readback-225B.txt)：真机 A 槽回读 225 字节夹具（逍遥编解码逐字节比对）。

> 历史轮次报告、过程审计与旧截图已清理，不再维护。
