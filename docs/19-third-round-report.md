# 19 · 第三轮审核修复报告（Issue #44–#47，2026-12-16）

> **历史快照**：本文的检查数字（56 文件等）是第三轮当时的值；后续见 [docs/23](23-fifth-round-report.md)（第五轮）与 [docs/25](25-round6-audit-fixes.md)（第六轮），当前值以 docs/25 §5 为准。

> 结论：#44–#47 均已修复；`devecocli build` 在**清理缓存后 0 Error / 0 告警**；`check lint` 0 error / 9 warning（既有 custom-component 提示）；`check arkts` 0 error（56 文件）；Node 自检 100/82/54/55/62/34 全绿。真机 K3 回归见 §3（本次会话中设备一度断开，未完成部分如实标注）。

## 逐项

| Issue | 状态 | 处理与证据 |
|---|---|---|
| #44 [中][生命周期] 退后台/离开页面误覆写持久化 connectType | ✅ | `HjSession.setConnectType(type, persist = true)`：`persist` 控制是否写 `SettingsStore.setConnectType`。`onAppBackground()`、`onAppForeground()`、`EditorPage.enterConfigMode()/leaveConfigMode()`、`InputPage.aboutToAppear()/aboutToDisappear()` 均传 `persist = false`（临时切换，只更新运行时设备状态与快照）；`DevicePage.switchHid()` 传 `true`（用户主动选择 HID 偏好）。新增 `HjBleHooks.resolveConnectType`：连接初始化（`runInitSequence`）下发连接方式前过一层，`HjSession` 在 `configModeRequired` 为真（编辑器/设备测试在栈顶）时返回 CONFIG——即使用户偏好被设为 HID，重连后页面也不会丢按键。DevicePage 增加互逆操作「切回配置模式（App 设置）」（`switchConfig()`，persist=true），用户可把 HID 偏好改回 CONFIG。 |
| #45 [低][门禁] `tools/check.*` 调不存在的 `devecocli check arkts` | ✅ | `check.sh` / `check.ps1` 先探测 `devecocli check arkts --help`：当前 CLI 支持则执行，老版本（如 1.3.1-stable）自动跳过并提示，门禁仍返回 0。用 shim 模拟旧 CLI 验证跳过路径（exit 0）；真实 CLI 跑 `bash tools/check.sh` 全流程 exit 0。 |
| #46 [低][编译告警] EditorPage.applyOrientation 在 2in1 下 2 条 ArkTS 告警 | ✅ | 按用户决定「暂不考虑 2in1，就手机和平板」：`entry/src/main/module.json5` 的 `deviceTypes` 改回 `["phone","tablet"]`（#34 曾加回 2in1）。**注意：需清缓存**（`devecocli build clean`）——否则 `.hvigor` 缓存仍带旧 deviceTypes，构建仍报 2in1 告警。清理后 `devecocli build` **0 Error / 0 告警**。同步更新 README/HANDOFF/docs/07/BreakpointUtil/Index/SettingsPage 的 2in1 表述（2in1 暂未声明支持）。方向/系统栏 API 调用保留（phone/tablet 可用）。 |
| #47 [低][编辑器] demoKeyPress 使用侧键与未收录键码 | ✅ | `EditorPage.DEMO_KEY_CODES = [107,108,109,110,134,93,95]`（A/S/D/F/空格/Q/E，均为 `HjKeyCode.NAMES` 已收录且 `XiaoyaoCodec.keyToDevice()` 返回有效 usage：4/22/7/9/44/20/8；旧的 30..33/44..46 → 0）。演示按键依次新增/选中这些键，不再出现「侧键A」「#44」。 |

## 2. 验证命令与输出

```text
devecocli build clean && devecocli build   # 无 ArkTS 告警，0 Error（r12c 日志）
devecocli check lint                       # 0 error / 9 warning
devecocli check arkts                      # 0 error（56 文件）
bash tools/check.sh                        # exit 0（build + lint + arkts）
PATH=/tmp/fakebin:$PATH bash tools/check.sh  # 模拟旧版 CLI：跳过 arkts，exit 0
node /tmp/hj-harness/run-all.cjs           # HjSelfTest 100/100、Xiaoyao 82/82、Bridge 54/54、Macro 55/55、Edit 62/62、Preset 34/34
```

## 3. 真机（K3，Pura 80 Pro+ × HJ K3 8.5.898，Round 12：2026-12-16 12:27–13:05）

用 `devecocli run` 构建安装 `dsh-round3`（ad2dc36）后真机验证：

| 项 | 实测 |
|---|---|
| #44 偏好不被临时切换覆盖 | 起始 `connect_type=0`（旧代码遗留）→ 进入编辑器（运行时切 CONFIG，日志「临时，不覆盖偏好」）→ 按 Home 退后台（运行时 HID）→ 回前台（运行时 CONFIG）→ 关闭编辑器（HID）：三次读取 `handjoy_settings` 的 `connect_type` 始终为 **0**，未被覆盖 |
| #44 设备页显式切换写入偏好 | 设备页「切回配置模式（App 设置）」→ `connect_type` 变 **1**，按钮变为「当普通蓝牙键盘用」；点「当普通蓝牙键盘用」→ `connect_type` 变 **0**，按钮变回「切回配置模式（App 设置）」 |
| #44 最终状态 | 再次点「切回配置模式（App 设置）」→ 偏好 **1**；按 Home 退后台 → 偏好仍 **1**（运行时 HID）；重新启动应用 → 偏好仍 **1**，首页已连接、设备处于普通键鼠（HID） |
| #47 演示按键 | 编辑器「更多 → 演示按键」连续点 3 次 → 状态依次「已添加「A」」「已添加「S」」「已添加「D」」，画布出现 A/S/D 三个可编码键，不再出现侧键A / #44 |
| 写 A 回归（#3/#37） | 读 A（225B）→ 原样写回 → 回读 225B **diff 0**；写前 11:40 备份、写后 13:00 备份逐字节一致（用户当日上午自行调整的键位未被破坏；与昨日原始夹具的 31 字节差异即用户调整） |
| #46 构建告警 | `devecocli build clean && devecocli build`：**0 Error / 0 告警**（清理旧缓存后 2in1 告警消失） |
| #45 门禁脚本 | 真实 CLI `bash tools/check.sh` exit 0；shim 模拟 1.3.1-stable（无 `check arkts`）跳过该步、exit 0 |

未真机验证的分支：`resolveConnectType` 在「偏好=HID 且编辑器/设备测试在栈顶时重连」的运行时路径（代码静态核对 + 初始化日志逻辑一致，无真机断连重连注入）。

## 4. 边界

- 2in1 暂不声明支持（手机/平板）；`EditorPage.applyOrientation` 仍调用方向/系统栏 API（手机/平板可用）。
- #44 后仅设备页的显式切换会写入 `connect_type` 偏好；若偏好为 HID，重连时首页初始化是 HID，进入编辑器/设备测试时临时切 CONFIG。
