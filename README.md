# HandJoy 键鼠助手 · HarmonyOS

面向 HarmonyOS 的 HandJoy 外设配置与诊断工具。通过蓝牙或 USB 连接 HandJoy 键盘与幽眼设备，提供设备信息、键位映射、官方预设、个人配置、输入测试与诊断等能力。

- 版本：**v2.2.2**（API 26 / HarmonyOS 7.0，ArkTS / Stage 模型）
- 仓库：<https://github.com/wenbin-wb/handjoy-k3-hos>
- 非官方第三方工具，详见[免责声明](#免责声明)

## 功能

- **统一设备中心**：BLE 与 USB 统一为「当前设备」，状态、能力和操作入口由设备能力决定；支持 BLE 扫描/连接/自动重连与 USB 接入检测。
- **设备信息与设置**：固件、电量、连接参数、序列号等；按型号能力提供连接模式、键位槽、灵敏度、压枪、工作间隔等设置。
- **游戏优先的方案库**：8 款游戏、16 份内置官方预设。一级选游戏，二级查看该游戏的官方预设与「我的配置」；官方预设只读，必须「复制并微调」为个人配置后才能编辑；我的配置按游戏归属，可更改所属游戏。
- **键位编辑器**：拖动、缩放、增删按键与属性编辑，宏编辑，截图对齐背景（每个游戏独立保存），配置导入、导出与分享。
- **输入测试**：键盘高亮、鼠标、摇杆、触摸板、事件流与原始帧；无设备时可使用演示数据验证解析链路。
- **诊断与自检**：协议、预置库、逍遥编码、幽眼 USB、设备能力矩阵、编辑器与宏等内置自检，日志可复制或导出。
- **外观与适配**：深浅色主题、手机与平板自适应；界面**中文为主**，仅 11 个框架级文案 key（应用名、页面标题、隐私声明等，12 处引用）有 zh_CN/en_US 资源，页面说明文案未做双语（#142 更正，此前「中英双语」属过度承诺）。

## 支持设备

| 设备 | 连接方式 | 说明 |
|---|---|---|
| HJ K3（King 系） | BLE | 键位槽读写、灵敏度、压枪等按能力提供；统一设备模型改造后 K3 蓝牙写入链路尚未真机回归（见 docs/35 §6），不宣称「主要验证型号」 |
| Kmax / Kmax2 / D3 / 蓝牙 D4 / Tmax / Xmax / Nano / nPro2 | BLE | 按型号能力矩阵提供对应功能（如 King 系键位槽、Tmax/Xmax 触摸板模式） |
| 幽眼 D4 | USB Accessory（AOA） | 已真机验证：检测、连接、设置读取、映射写入及本地副本 |
| 幽眼 K5 / K6 / New K5 | USB Host | USB 通道与部分设置已实现；映射写入暂不可用（USB 新编码未移植），真机未验证 |

> 设备实际可用的功能以连接后的「设备能力」为准。**固件升级（OAD）仅只读展示**，当前版本不提供写入。

## 界面

| 首页（D4 已连接） | 选择方案 · 游戏 |
|---|---|
| ![首页](docs/screenshots/final-1218/02-home-d4-connected.png) | ![选择方案](docs/screenshots/final-1218-game-first/01-game-index.png) |

| 游戏详情 · 官方预设 / 我的配置 | 官方预设只读详情 |
|---|---|
| ![游戏详情](docs/screenshots/final-1218-game-first/02-game-detail.png) | ![官方预设只读](docs/screenshots/final-1218-game-first/03-official-readonly-detail.png) |

| USB 设备页 | 键位编辑器 |
|---|---|
| ![USB 设备](docs/screenshots/final-1218/04-device-usb-top.png) | ![键位编辑器](docs/screenshots/final-1218/16-editor-from-mirror.png) |

| 输入测试 | 设备能力自检 |
|---|---|
| ![输入测试](docs/screenshots/final-1218/12-input-usb.png) | ![能力自检](docs/screenshots/final-1218/14-diagnose-hub-selftest.png) |

更多截图见 [docs/screenshots](docs/screenshots/)。

## 环境要求

- DevEco Studio（HarmonyOS SDK，API 26）
- `devecocli` CLI
- 开发者签名：在 DevEco Studio 中配置自动签名，或按 `build-profile.local.json5.example` 在本机生成 `signingConfigs`。**签名配置不要提交**。

## 构建与运行

```bash
# 查看可用设备
hdc list targets

# 构建
devecocli build

# 质量检查（build + lint + arkts）
bash tools/check.sh

# 安装并在真机运行
devecocli run --device <设备序列号>
```

构建产物位于 `entry/build/default/outputs/default/`：配置签名后生成 `entry-default-signed.hap`，未配置签名时为 `entry-default-unsigned.hap`。

## 项目结构

```
entry/src/main/ets/
  common/        DeviceHub、设备能力矩阵、设置/日志、偏好与编辑存储
  ble/           BLE 与 USB 会话（HjBleCentral / HjSession / YouyanSession / YouyanUsb）
  protocol/      BLE 帧、逍遥协议、幽眼 USB 协议、映射模型与自检
  mapping/       预设解析、内置预置库、游戏目录与在线同步
  editor/        编辑器几何模型、配置表与画布工具
  pages/         首页、设备、选择方案、编辑器、输入测试、设置、诊断等页面
  view/          公共 UI 组件
  service/       后台会话服务
entry/src/main/resources/
                主题、文案、内置游戏目录与预置 JSON
catalog/         在线配置中心的静态 JSON（GitHub Pages）
tools/           构建、校验与本地测试工具
docs/            技术规格、调研与设计记录
```

## 架构要点

- **DeviceHub**：BLE 与 USB 两套连接统一为一个「当前设备」快照（`DeviceHub.snapshot()`）；页面只订阅一个设备状态，不再按连接方式分家。
- **统一写入入口**：`DeviceHub.writeMapping()` 根据设备能力选择写入方式。
  - BLE：写前读取备份，写入后回读比对。
  - USB D4：无回读校验，写入成功后自动保存/更新「当前设备」本地副本，可在「我的配置」里继续微调。
- **方案模型**：`EditMapping.game` 保存所属游戏主包名；「我的配置」按游戏筛选，未归属的配置进入「未归类我的配置」；官方预设始终只读，复制副本才可编辑。
- **设备能力矩阵**：`DeviceCapability` / `DeviceCompat` 按型号决定可用功能与预设适用性，不适用项置灰并说明原因。
- **自检**：诊断页内置协议、预置、逍遥编码、幽眼 USB、设备能力、编辑器、宏等自测；开发门禁与数据校验见 [`tools/`](tools/)。

## 文档

完整索引见 [docs/README.md](docs/README.md)。当前维护的文档：

| 文档 | 内容 |
|---|---|
| [docs/36-game-first-preset-ia.md](docs/36-game-first-preset-ia.md) | 游戏优先的两级方案库、官方预设只读与复制闭环、我的配置按游戏、按游戏背景截图 |
| [docs/35-unified-device-refactor.md](docs/35-unified-device-refactor.md) | 统一设备模型：BLE / USB 同一套状态、能力与写入入口 |
| [docs/34-ui-redesign.md](docs/34-ui-redesign.md) | UI 重设计：主题令牌、公共组件、配置导入导出与分享 |
| [docs/01-ble-protocol.md](docs/01-ble-protocol.md) | BLE 协议规格与型号识别 |
| [docs/03-mapping-model.md](docs/03-mapping-model.md) | 键位映射数据模型与运行时映射语义 |
| [docs/09-mapping-presets.md](docs/09-mapping-presets.md) | 预置数据层、内置预置与 `.d` 解析 |
| [docs/11-xiaoyao-protocol.md](docs/11-xiaoyao-protocol.md) | 逍遥模式协议与映射写入 |
| [docs/28-android-1.30.3.3326-diff.md](docs/28-android-1.30.3.3326-diff.md) | Android 版 1.30.3.3326 行为对照（兼容基准） |
| [docs/30-harmonyos-usb-accessory.md](docs/30-harmonyos-usb-accessory.md) | HarmonyOS USB Accessory 的 API、权限、读写与热插拔调研 |
| [docs/04-harmonyos-capability.md](docs/04-harmonyos-capability.md) | HarmonyOS 平台能力边界调研 |
| [docs/07-hos-app-standards.md](docs/07-hos-app-standards.md) | 鸿蒙应用工程规范与分层边界 |

历史轮次报告、过程审计与旧截图已清理，不再维护。

## 验证

- `devecocli build`：BUILD SUCCESSFUL
- `devecocli check lint`：0 Error / 16 Warning（均为公共组件的性能提示，无错误）
- `devecocli check arkts`：0 error
- 诊断页自检（真机）：协议 105、预置 81、内置预设库 37、逍遥编码 90、预置桥接 54、宏 79、编辑器 89、幽眼 USB 55、统一设备能力矩阵 16
- 真机（HUAWEI Pura 80 Pro+，D4 USB AOA）：选择方案 → 复制并微调 → 编辑器 → 发送到 USB 幽眼 →「我的配置」本地副本 → 再次发送更新；按游戏独立保存/恢复对齐背景截图
- `python3 tools/validate-catalog.py` 通过；`catalog-validate` GitHub Action 在目录数据变更时运行

验证细节与未验边界见 [docs/35 §6](docs/35-unified-device-refactor.md) 与 [docs/36 §8](docs/36-game-first-preset-ia.md)。最新一轮统一设备模型改造之后，K3 蓝牙写入链路尚未在真机复验。

## 已知限制

- HarmonyOS 不允许第三方应用向其它应用注入触摸事件，因此本应用**不提供**「按键映射成游戏触摸」功能；请使用设备的 HID 模式配合系统蓝牙。
- 固件升级（OAD）只做信息展示，不提供写入。
- 幽眼 K5 / K6 / New K5 仅完成 USB Host 通道与部分设置；当前版本不支持映射写入（USB 新编码尚未移植），真机未验证。
- D4 USB 写入无设备回读，成功以发送结果为准，并自动保存本地副本；BLE 写入仍做回读比对。
- 应用不包含云账号、联网登录或付费功能；在线配置更新仅拉取公开的静态目录数据。
- 「一键直达游戏」（`offerGameLaunch`）及其对应的 `GET_BUNDLE_INFO` 权限当前对全部内置游戏不生效：`catalog/games.json` 的 `hosBundles` 字段全部为空，该能力待人工核实各游戏鸿蒙原生包名后启用（详见 [docs/40 §4](docs/40-round4-all-fixes.md#4-已知残留如实)）。

## 免责声明

- 本项目为个人维护的第三方工具，**非 HandJoy 官方产品**，与 HandJoy 品牌方及其关联公司不存在隶属、合作、授权或背书关系。文中出现的产品名称、商标归其各自权利人所有。
- 本工具仅用于用户自有 HandJoy 设备的连接、配置与故障诊断，请勿用于未经授权的设备，或用于违反当地法律法规及设备使用条款的用途。
- 修改设备映射、灵敏度、压枪等参数存在覆盖设备原有配置的风险。请在写入前仔细阅读界面提示，并自行做好备份。
- 本软件按「现状」提供，不附带任何明示或默示的担保；作者不对因使用本工具造成的设备损坏、数据丢失或其他损失承担责任。
