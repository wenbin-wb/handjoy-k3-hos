# HandJoy 键鼠助手 · 鸿蒙版（K3 专项 / 全设备兼容）

> 代码仓库（私有）：<https://github.com/wenbin-wb/handjoy-k3-hos>
>
> 原 Android 配置工具（`apps/android/zhiwan_1.30.3.3326.apk`，`1.30.3.3326_204c3bc`，包名 `com.zz.a`；旧版归档 `apps/android/zhiwan.apk`，`1.30.2.1839_1552488`，包名 `com.sta.mz`）已停止官方维护且无鸿蒙版。本工程以新版 APK 为基准完成**协议逆向**，并在鸿蒙上重建了一套**符合鸿蒙规范**的设备配置与诊断应用。

- 当前版本：**v2.2.2**（API 26 / HarmonyOS 7.0）
- 安装包：构建产物 `entry/build/default/outputs/default/entry-default-signed.hap`（`dist/` 不入库；需本机签名后 `devecocli build`）
- 目标设备：HJ K3（King 系，deviceType=6），同时兼容同协议族的 Kmax / Tmax / Xmax / Nano / nPro / HY01 等

---

## 一、结论先行

| 你的诉求 | 结果 |
|---|---|
| 逆向这个 APK | ✅ 完成：BLE 私有协议、映射数据模型、触摸注入链路全部还原（docs/01–03） |
| 鸿蒙端复刻「键鼠映射成游戏触摸」 | ❌ **平台禁止**（非实现取舍）：鸿蒙无障碍手势注入 API 自 API 12 废弃且无替代；唯一公开注入 API 需系统级权限且仅 PC/2in1；手机/平板无法获得全屏可交互悬浮层（`docs/04` 附官方出处） |
| 让 K3 重新可用 | ✅ **确定路径**：App 内「切换为 HID 模式」→ 系统蓝牙配对 → 即标准蓝牙键鼠。这是平台允许、且可验证的方案 |
| 鸿蒙端对齐安卓原版能力，并更完善/更规范 | ✅ 核心读写/预置/编辑器主路径落地，并补齐安卓版没有的能力（见下表）；触摸注入/悬浮窗/固件写入等平台或安全不可行；已知未对齐项（辅助射击 type20 专属面板、USB v3 G1–G8 等）见 docs/34 §11.3，不宣称 100% 全量对齐 |

## 二、功能一览（v2.2）

| 能力 | 状态 | 说明 |
|---|---|---|
| BLE 扫描 / 连接 / 自动重连 / RSSI | ✅ | 断连自动重连 ≤3 次，错误码翻译为可读原因 |
| 设备信息（固件 / IC / 序列号 / 电量 / 连接参数 / 镜像） | ✅ | V1 命令帧 + V2 特征值两条路径 |
| 连接方式 BLE ↔ HID 切换 | ✅ | K3 恢复可用键盘的关键操作 |
| 设备侧设置（触摸板模式 / 键位槽读写） | ✅ 按型号 | K3 支持键位槽**读取 + 录制写入**；不支持触摸板模式；不支持项置灰并说明原因 |
| 实时输入测试（键盘高亮 / 鼠标 / 摇杆 / 触摸板 / 事件流 / 原始帧 / 演示数据） | ✅ | 无硬件可用「演示数据」按钮验证解析链路 |
| 映射预置（16 份出厂预置 / 8 款游戏，解析 / 校验 / 导入 / 导出 `.d`） | ✅ | 与原版配置格式互通；内置 games.json 静态游戏库（8 游戏/28 安卓包名）+ `catalog/` 仓库与手动在线同步（超时/ETag/校验后写缓存/离线兜底）；`PresetPage` 分组搜索、一键写入键盘 |
| 配置分享与文本互通 | ✅ 新增（离线） | 预设详情提供系统分享、带说明的分享文本、`.d` 原文复制与 `.d` 文件导出；「导入 / 接收配置」支持粘贴聊天文本、`.d`、通用 JSON 与文件导入。`.d` 正文与安卓原版文件格式逐字节兼容；原版登录云端的二维码 / 口令不伪造，Android 原版无本地文件导入入口、iOS 未核实（docs/34 §6/§11） |
| USB 幽眼（D4 / K5 / K6 / New K5） | ✅ 新增 | 首页自动检测 USB → 出现 USB 设备卡与主 CTA「连接 USB 幽眼」，也可从「切换设备」面板进入；USB 配件（AOA）或 USB Host 识别，固件/压枪/工作间隔/音频/随机/回中延迟/flash log/本地存档映射+宏写入；真机待验（docs/31） |
| 使用必看 / 快捷键速查 / 新手引导 | ✅ | `pages/HelpPage.ets` + Index/Settings 入口；编辑器 3 步对齐引导卡、显眼导入截图、使用帮助浮层 |
| 横屏异形屏避让 | ✅ 静态 | `editor/EditorSafeArea.ets` + `view/SafeArea.ets`（AvoidArea CUTOUT/SYSTEM/NAVIGATION_INDICATOR，px→vp，画布全屏不内缩）；真机横屏截图待验 |
| 固件信息与升级链路 | ⚠️ 只读 | 协议已逆向（见 `docs/archive/08-firmware-oad.md`），写入需真机联调后才开放 |
| 协议自检 / 预置自检 / 宏自检 / 编辑器自检 / 日志导出 | ✅ | 协议 105 + 预置 81（解析 34 + 目录 30 + 同步 9 + 分享解包 8）+ 内置预设库 37（诊断页预置合计 118）+ 逍遥编码 90 + 预置桥接 54 + 宏 79 + 编辑器 89 + 幽眼 USB 55 + 统一设备能力矩阵 16 项；日志可复制或导出文件（#66/#67 后默认不含原始帧，导出已脱敏） |
| 深浅色 / 中英双语 / 手机-平板自适应（2in1 暂未声明，见 #46） | ✅ | 断点三档 + 资源令牌 |
| 首启隐私声明 / **运行时权限申请** / 权限最小化 / 后台保活 | ✅ | 未授权时扫描置灰并引导申请；蓝牙长时任务可开关 |
| 键鼠映射注入 / 宏执行 | ❌ | 平台限制，见 docs/04 |

## 三、界面

| 首页 | 设备详情 |
|---|---|
| ![首页](docs/shots/v2-home-light.png) | ![设备](docs/shots/02-device.png) |

| 输入测试 | 映射预置 |
|---|---|
| ![输入](docs/shots/05-monitor.png) | ![预置](docs/shots/v2-mapping-preset.png) |

| 诊断（历史截图，当前自检项已扩充） | 设置 |
|---|---|
| ![诊断](docs/shots/v2-diagnose-all.png) | ![设置](docs/shots/realdevice/18-settings-dev-off.png) |

深色模式与手机版式：

| 深色 | 紧凑（手机）版式 |
|---|---|
| ![深色](docs/shots/v2-home-dark.png) | ![紧凑](docs/shots/v2-home-compact.png) |

## 四、快速开始

```powershell
# 1) 安装（需已在 DevEco 配置签名）
hdc install dist\entry-default-signed.hap

# 2) 或从源码构建
cd .
devecocli build            # 产物 entry/build/default/outputs/default/entry-default-signed.hap
devecocli run --device <serial>
```

App 内路径：`扫描设备 → 连接 K3 → 输入测试确认按键上报 → 设备页「切换为 HID 模式」→ 系统蓝牙配对`。

## 五、文档

### 先读这四份（结论都在这里）

| 文档 | 内容 |
|---|---|
| [docs/14-android-parity-audit.md](docs/14-android-parity-audit.md) | **功能迁移盘点**：已实现 9 域逐项对照、平台不可行 8 类、原版死代码 9 处、已知差异 8 条 —— 回答「功能有没有搬全」 |
| [docs/15-android-alignment-audit.md](docs/15-android-alignment-audit.md) | **代码级对齐审核**：编码器已逐字节等于安卓，但发现 12 项接线缺陷（高 5 中 7，已建 Issue）—— 回答「逻辑是否等于原版」 |
| [docs/17-fix-round-report.md](docs/17-fix-round-report.md) | **Issue #1–#17 修复轮报告**：逐项修复内容、Java 依据、自检/构建验证、225B 回读夹具回归与真机待验清单 |
| [docs/13-interaction-redesign.md](docs/13-interaction-redesign.md) | **编辑器 1:1 复刻全记录**：四轮复核、面板控件实证、已知偏差速查、过程截图索引 |
| [docs/12-realdevice-verification.md](docs/12-realdevice-verification.md) | **K3 真机验证（P0）**：实测值、完整十六进制、返回码、缺陷修复、未通过项 |
| [docs/18-second-round-report.md](docs/18-second-round-report.md) | 第二轮审核修复（#18–#40）报告 + 第四轮勘误 |
| [docs/19-third-round-report.md](docs/19-third-round-report.md) | 第三轮 #44–#47 修复报告 |
| [docs/20-avscreencapture-research.md](docs/20-avscreencapture-research.md) | AVScreenCapture 截图对齐预研（#48，本轮不实施） |
| [docs/21-feature-gap-eval.md](docs/21-feature-gap-eval.md) | 核心功能缺口评估（#80） |
| [docs/22-fourth-round-report.md](docs/22-fourth-round-report.md) | 第四轮 #48–#82 修复报告（含 M 空间真机验证、宏 0x2100） |
| [docs/23-fifth-round-report.md](docs/23-fifth-round-report.md) | 第五轮 #83/#84/#86 修复报告（AvoidArea、游戏库+在线同步、极简 UI） |
| [docs/24-ios-parity-audit.md](docs/24-ios-parity-audit.md) | iOS 4.4.35 对照审查（第六轮；iOS 与鸿蒙同为无悬浮窗场景） |
| [docs/25-round6-audit-fixes.md](docs/25-round6-audit-fixes.md) | 第六轮整体审查（代码/体验/工程/iOS）与修复（自动存档回归、重连计数等；无 Issue 巡检轮） |
| [docs/26-ios-only-protocol-review.md](docs/26-ios-only-protocol-review.md) | iOS 独有协议项（发包间隔/音频/随机点击/辅助触控/回中延迟等）逐项评估：是什么、K3 适不适用、该不该实现 |
| [docs/27-round7-followup.md](docs/27-round7-followup.md) | 第七轮收尾：在线同步总超时/取消、缓存异步读、诊断文案分层、死代码清理与验证 |
| [docs/28-youyan-usb-android-baseline.md](docs/28-youyan-usb-android-baseline.md) | 幽眼 USB Android 基线调研（旧包 1.30.2；类名/行号历史对照） |
| [docs/29-youyan-ios-k5-features.md](docs/29-youyan-ios-k5-features.md) | iOS K5（幽眼）USB/MFi 能力与负载（工作间隔/音频/随机/回中延迟/K5 压枪） |
| [docs/30-harmonyos-usb-accessory.md](docs/30-harmonyos-usb-accessory.md) | 鸿蒙 USB Accessory / Host API、权限、读写与热插拔调研 |
| [docs/31-round8-youyan-usb.md](docs/31-round8-youyan-usb.md) | 第八轮：幽眼 USB 支持（D4 AOA + K5/K6/New K5 USB Host）+ 新基准 1.30.3.3326 复核 |
| [docs/32-round9-usb-static-followups.md](docs/32-round9-usb-static-followups.md) | 第九轮：幽眼 USB 静态补齐（K5/K6 周期公式、USB 宏 10 槽/300B、K6 音频反向/麦克风 UI）+ 剩余缺口（240/241、withShoot 等） |
| [docs/33-k3-realdevice-verification-round9.md](docs/33-k3-realdevice-verification-round9.md) | K3 真机验证记录（2026-12-17）：第六～七轮 UI/文案通过；在线同步 404→公开仓库+Pages 后「更新成功 16 项/已是最新」；GATT 超时/RSSI 单次告警；未验写入项 |
| [docs/34-ui-redesign.md](docs/34-ui-redesign.md) | 去 AI 味 UI 重设计、原版设备图/RSSI、型号化输入测试、配置分享/接收、真机验证记录、后续设备切换/USB 自动识别与独立复核修复（§11）、剩余对齐缺口 |
| [docs/35-unified-device-refactor.md](docs/35-unified-device-refactor.md) | 统一设备模型与交互重构的**方案 + 2026-12-18 实施记录（§6）**：DeviceHub 把 BLE/USB 合并为一个「当前设备」；首页/设备/预设/编辑器/输入测试/设置同一套逻辑；D4 无回读本地副本闭环、按型号筛选；真机验证与未验边界 |
| [docs/36-game-first-preset-ia.md](docs/36-game-first-preset-ia.md) | 游戏优先的方案库两级 IA（一级游戏卡片 → 二级官方预设 + 该游戏我的配置）、官方预设只读与复制后微调、我的配置按游戏归属/更改所属游戏、对齐背景截图跟游戏走；含真机走查 |
| [docs/28-apk-1.30.3.3326-diff.md](docs/28-apk-1.30.3.3326-diff.md) | **基准升级至 `1.30.3.3326` 对比报告**：协议差异、新增 USB 设备（K5/K6/New K5）、D4 幽眼专项说明与新旧类名映射 |

### 协议与实现参考

| 文档 | 内容 |
|---|---|
| [docs/01-ble-protocol.md](docs/01-ble-protocol.md) | BLE 设备协议：服务/特征值、0x67 帧、22 个上行 CMD、9 条下行命令、键值体系 |
| [docs/03-mapping-model.md](docs/03-mapping-model.md) | 键位映射数据模型与运行时引擎 |
| [docs/09-mapping-presets.md](docs/09-mapping-presets.md) | 映射预置数据层与内置预设 |
| [docs/11-xiaoyao-protocol.md](docs/11-xiaoyao-protocol.md) | **逍遥模式协议**：0x2000 服务族、分块写入、指令流 opcode、坐标/键码换算、回读与错误码 |
| [docs/04-harmonyos-capability.md](docs/04-harmonyos-capability.md) | **鸿蒙能力调研**：触摸注入/悬浮窗/后台保活逐条路线的结论与官方出处（"为什么做不到"的唯一权威记录） |
| [docs/07-hos-app-standards.md](docs/07-hos-app-standards.md) | 鸿蒙规范落地清单（断点/主题/i18n/隐私/长时任务/架构/测试） |

### 归档（不再维护）

`docs/archive/` 放的是被取代但仍有追溯价值的材料（早期复核报告、固件升级协议），
见 [docs/archive/README.md](docs/archive/README.md)。新读者不必读。

### 逆向基准（仓库只放 APK，产物一条命令重建）

仓库提交新版基准 `apps/android/zhiwan_1.30.3.3326.apk`（35.9 MB，同时保留 `apps/android/zhiwan.apk` 为早期 `1.30.2.1839` 对照归档）；反编译产物约 130+ MB 完全可再生产，
**不入库**。新克隆 / 换机后先跑一次：

```bash
pwsh -File tools/decompile.ps1      # Windows
bash tools/decompile.sh             # macOS / Linux（Git Bash 亦可）
```

脚本自动定位 JDK、按需下载 jadx/apktool、反编译出 `re/android/jadx`、`re/android/apktool`、`re/android/jadx_extra`，
并校验产物完整性。支持 `--skip-download`（用本地已有工具）与 `--dry-run`（只看命令）。
详见 [tools/README.md](tools/README.md)。

产物就绪后，文档里所有 `文件:行号` 引用都能直接打开核对，并可跑校验：

```bash
python tools/collect-audit-refs.py          # 文档引用的源码是否都在 re/ 下（本地校验；CI 目前只跑 catalog 校验）
python tools/audit-panel.py visible         # 面板控件的真实可见性（XML+代码交叉）
python tools/parse-if-depth.py re/android/jadx/sources/z1/acj.java 327 432   # 按括号深度读嵌套 if
```

## 六、验证状态

- 2026-12-18 **游戏优先方案库 + 按游戏背景**：一级 8 张游戏卡片（不再平铺所有方案）；二级官方预设只读 + 「我的配置 · 这个游戏」；官方详情只能「复制并微调」（`官方预设 · 副本.json` 带 `game`）；我的配置可「更改所属游戏」；编辑器对齐截图按 `mapping.game` 独立存储/加载（`editor_bg_uri_by_game_com.netease.hyxd` + `editor_bg_com.netease.hyxd.png`），切和平精英的配置无背景、切回荒野行动恢复。详见 [docs/36](docs/36-game-first-preset-ia.md) §8。
- 2026-12-18 **统一设备模型最终改造（P0–P4）**：`devecocli build` **BUILD SUCCESSFUL**；`devecocli check lint` **0 error / 16 warning**；统一设备能力矩阵自检 **16/16**（诊断页真机）；真机 D4：推荐配置按型号筛选 → 写入 → 「我的配置」出现 `D4 · 当前配置` 本地副本 → 首页「微调当前键位」打开副本 → 编辑器「发送到 USB 幽眼」→ 同副本更新；InputPage USB 进入/退出 `ReportMode 1/0` 由 hilog 证实。详见 [docs/35 §6](docs/35-unified-device-refactor.md)。同轮修复：16 份内置预置缺 `direction/mouse` 导致推荐无法写入（重建预置 + 同名内置优先）、本地副本名冒号非法、USB 单包/宏上限 500。**K3 BLE 本轮未接真机复验**（如实记 docs/35 §6.7）。
- 2026-12-18 UI 重做/优化 + D4 真机联调：`devecocli build` **BUILD SUCCESSFUL**；`devecocli check lint` **0 error / 16 warning**，全部是必要的 `@Component` vs `@Builder` 性能提醒（见 docs/34 §13）；幽眼协议自检 **55/55**（含 2 条真机回包 fixture + 4 条 USB 输入解析断言）。
- 更早第五轮清理：`devecocli build` 0 error/0 告警；`devecocli check lint` 0 error/9 warning；`devecocli check arkts` 0 error（65 文件/22 条声明型 warning）。
- 自检（最近一轮定位；早期 Node 全量结果为第七轮）：协议 **105/105**（诊断页真机，docs/33）、预置 **78/78**（含分享解包 8）、
  逍遥编码 **90/90**、预置桥接 **54/54**、宏编码 **79/79**、编辑器 **89/89**、幽眼 USB **55/55**；
  225B 真机回读夹具 `decode → encode` 逐字节相等；#3 回显字段合成往返旧实现 36 字节差异、新实现 0 差异。
- 独立验收（2026-12-15，两位独立上下文验收人）：协议/编解码/传输 0 阻断/0 严重/2 中/6 低；编辑器/UI/重构初判
  1 阻断（进入编辑器时晚发 CONFIG/锁横屏）与 1 严重（写入窗口内 dirty 误清）及若干中低项，**均已修复**，
  另有写重试次数、断连竞态、afi usage 符号扩展、断连后特征值残留等修复；修复后由新的独立上下文复验人逐项复核
  **全部通过**（无阻断/严重）。逐项处理、保留的既有偏差与复验证据见
  [docs/17-fix-round-report.md](docs/17-fix-round-report.md) §3.6 / §5。
- **真机已验证（2026-12-15 本轮，Pura 80 Pro+ / API 26 × K3 8.5.898）**：
  - 连接与信息：`FFF5` → 8.5.898、`FFF9` 12/3/100、IC 17、序列号、镜像 B；离开编辑器回 HID；
  - 诊断页真机自检（第一轮 2026-12-15；第四轮数值见上）：协议 100/100、逍遥 80/80、预置 44/44（33+内置库 11）、
    预置→设备 54/54、宏 55/55、编辑器 62/62，225B 夹具 `decode→encode` 逐字节相等；
  - 编辑器：dirty「放弃修改？」/继续编辑/放弃返回；退后台 `HID(0)`、回前台 `CONFIG(1)`；
  - 读 A：22 控件 + 方向盘 + 鼠标，225B 备份到手机；
  - **写 A：读 A → 原样写回 → 回读 225B → diff 0**；写前/写后设备 A 与原始 225B 逐字节一致。
  - 真机发现并修复：空间预检查误拦截保存（free 108<225 仍可覆写）、写后校验误把包头偏移 3 计入差异、
    空间值按 SINT16 误解析（Java 为 UINT16）。详见 [docs/17-fix-round-report.md](docs/17-fix-round-report.md) §3.7。
- 真机**未验证**：V1 通道、Tmax/Xmax V2（`FFF2` 通知）、固件升级（只读）；截图比例提示仅静态检查；第五轮之后无真机（#83 横屏 AvoidArea、#84 在线同步、#86 首页/引导观感均待真机复核）。
- 审核 Issue 状态：#1–#17（PR #41）→ #18–#40（PR #42/#43）→ #44–#47（PR #81）→ #48–#82（PR #85）→ #83/#84/#86（PR #87）**均已修复并关闭**；第六轮为无 Issue 的整体审查（报告 docs/25）。
  各轮报告：[docs/17](docs/17-fix-round-report.md)、[docs/18](docs/18-second-round-report.md)（含第四轮勘误）、[docs/19](docs/19-third-round-report.md)、[docs/22](docs/22-fourth-round-report.md)、[docs/23](docs/23-fifth-round-report.md)、[docs/24](docs/24-ios-parity-audit.md)、[docs/25](docs/25-round6-audit-fixes.md)。

## 七、重要提示

本应用为非官方维护工具，仅用于个人设备的连接、配置与故障诊断，与设备厂商无隶属关系。鸿蒙不允许第三方应用向其它应用注入触摸事件，因此不提供「按键映射成游戏触摸」功能；请在需要时使用 HID 模式配合系统蓝牙。
