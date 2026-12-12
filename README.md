# HandJoy 键鼠助手 · 鸿蒙版（K3 专项 / 全设备兼容）

> 代码仓库（私有）：<https://github.com/wenbin-wb/handjoy-k3-hos>
>
> 原 Android 配置工具（`zhiwan.apk`，包名 `com.sta.mz`）已停止维护且无鸿蒙版。本工程完成**协议逆向**，并在鸿蒙上重建了一套**符合鸿蒙规范**的设备配置与诊断应用。

- 当前版本：**v2.2.0**（API 26 / HarmonyOS 7.0）
- 安装包：[dist/entry-default-signed.hap](dist/entry-default-signed.hap)
- 目标设备：HJ K3（King 系，deviceType=6），同时兼容同协议族的 Kmax / Tmax / Xmax / Nano / nPro / HY01 等

---

## 一、结论先行

| 你的诉求 | 结果 |
|---|---|
| 逆向这个 APK | ✅ 完成：BLE 私有协议、映射数据模型、触摸注入链路全部还原（docs/01–03） |
| 鸿蒙端复刻「键鼠映射成游戏触摸」 | ❌ **平台禁止**（非实现取舍）：鸿蒙无障碍手势注入 API 自 API 12 废弃且无替代；唯一公开注入 API 需系统级权限且仅 PC/2in1；手机/平板无法获得全屏可交互悬浮层（docs/04 附官方出处） |
| 让 K3 重新可用 | ✅ **确定路径**：App 内「切换为 HID 模式」→ 系统蓝牙配对 → 即标准蓝牙键鼠。这是平台允许、且可验证的方案 |
| 鸿蒙端做到安卓原版全部功能，并更完善/更规范 | ✅ 除「触摸注入 / 宏执行」外全部落地，并补齐安卓版没有的能力（见下表） |

## 二、功能一览（v2.0）

| 能力 | 状态 | 说明 |
|---|---|---|
| BLE 扫描 / 连接 / 自动重连 / RSSI | ✅ | 断连自动重连 ≤3 次，错误码翻译为可读原因 |
| 设备信息（固件 / IC / 序列号 / 电量 / 连接参数 / 镜像） | ✅ | V1 命令帧 + V2 特征值两条路径 |
| 连接方式 BLE ↔ HID 切换 | ✅ | K3 恢复可用键盘的关键操作 |
| 设备侧设置（触摸板模式 / 键位槽读写） | ✅ 按型号 | K3 支持键位槽**读取 + 录制写入**；不支持触摸板模式；不支持项置灰并说明原因 |
| 实时输入测试（键盘高亮 / 鼠标 / 摇杆 / 触摸板 / 事件流 / 原始帧 / 演示数据） | ✅ | 无硬件可用「演示数据」按钮验证解析链路 |
| 映射预置（5 个出厂预设，解析 / 校验 / 导入 / 导出 `.d`） | ✅ | 与原版配置格式互通 |
| 固件信息与升级链路 | ⚠️ 只读 | 协议已逆向（docs/08），写入需真机联调后才开放 |
| 协议自检 / 预置自检 / 宏自检 / 编辑器自检 / 日志导出 | ✅ | 26 + 31 + 55 + 41 项；日志可复制或导出文件 |
| 深浅色 / 中英双语 / 手机-平板-2in1 自适应 | ✅ | 断点三档 + 资源令牌 |
| 首启隐私声明 / **运行时权限申请** / 权限最小化 / 后台保活 | ✅ | 未授权时扫描置灰并引导申请；蓝牙长时任务可开关 |
| 键鼠映射注入 / 宏执行 | ❌ | 平台限制，见 docs/04 |

## 三、界面

| 首页 | 设备详情 |
|---|---|
| ![首页](docs/shots/v2-home-light.png) | ![设备](docs/shots/v2-device-light.png) |

| 输入测试 | 映射预置 |
|---|---|
| ![输入](docs/shots/v2-input-light.png) | ![预置](docs/shots/v2-preset-light.png) |

| 诊断（自检 22/22） | 设置 |
|---|---|
| ![诊断](docs/shots/v2-diagnose-light.png) | ![设置](docs/shots/v2-settings-light.png) |

深色模式与手机版式：

| 深色 | 紧凑（手机）版式 |
|---|---|
| ![深色](docs/shots/v2-home-dark.png) | ![紧凑](docs/shots/v2-home-compact.png) |

## 四、快速开始

```powershell
# 1) 安装（需已在 DevEco 配置签名）
hdc install dist\entry-default-signed.hap

# 2) 或从源码构建
cd hosapp
devecocli build            # 产物 entry/build/default/outputs/default/entry-default-signed.hap
devecocli run --device <serial>
```

App 内路径：`扫描设备 → 连接 K3 → 输入测试确认按键上报 → 设备页「切换为 HID 模式」→ 系统蓝牙配对`。

## 五、文档

| 文档 | 内容 |
|---|---|
| [docs/01-ble-protocol.md](docs/01-ble-protocol.md) | **BLE 设备协议**：服务/特征值、0x67 帧、22 个上行 CMD、9 条下行命令、键值体系、证据索引 |
| [docs/02-touch-injection-protocol.md](docs/02-touch-injection-protocol.md) | 原版触摸注入链路（端口/包结构/三种模式） |
| [docs/03-mapping-model.md](docs/03-mapping-model.md) | 键位映射数据模型与运行时引擎 |
| [docs/04-harmonyos-capability.md](docs/04-harmonyos-capability.md) | 鸿蒙能力调研（注入/悬浮层/后台/BLE，官方出处） |
| [docs/05-方案与使用说明.md](<docs/05-方案与使用说明.md>) | v1 详细方案与使用说明（协议细节仍适用） |
| [docs/06-复核报告.md](<docs/06-复核报告.md>) | 独立复核报告与整改记录 |
| [docs/07-hos-app-standards.md](docs/07-hos-app-standards.md) | **鸿蒙规范落地清单**（断点/主题/i18n/隐私/长时任务/架构/测试） |
| [docs/08-firmware-oad.md](docs/08-firmware-oad.md) | 固件升级协议（K3 链路、4 阶段流程、风险） |
| [docs/09-mapping-presets.md](docs/09-mapping-presets.md) | 映射预置数据层与 5 个内置预设 |
| [docs/10-v2变更与验收.md](docs/10-v2变更与验收.md) | **v2 变更、功能对照、验证矩阵、未验证项** |
| [docs/11-xiaoyao-protocol.md](docs/11-xiaoyao-protocol.md) | **逍遥模式协议**：0x2000 服务族、分块写入、指令流 opcode、坐标/键码换算、回读与错误码 |

## 六、验证状态

- 全量清理构建 **0 告警**；`devecocli check lint` **0 error**（2 条性能建议已论证保留）
- 模拟器（MatePad Pro 13 / API 26）安装、启动、六页渲染通过
- 协议自检 **22/22**、映射预置自检 **31/31**
- 深色模式、紧凑（手机）/扩展（平板/2in1）版式均截图验证
- **未验证**：真实 K3 硬件（连接/按键/HID 切换/键位槽回包），以及手机/2in1 真机版式

## 七、重要提示

本应用为非官方维护工具，仅用于个人设备的连接、配置与故障诊断，与设备厂商无隶属关系。鸿蒙不允许第三方应用向其它应用注入触摸事件，因此不提供「按键映射成游戏触摸」功能；请在需要时使用 HID 模式配合系统蓝牙。
