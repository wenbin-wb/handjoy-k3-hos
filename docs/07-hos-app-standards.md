# 鸿蒙应用规范落地清单（v2.0 实际采用）

- 适用工程：**仓库根即 DevEco 工程根**（ArkTS / Stage 模型 / API 26 / HarmonyOS 7.0）；
  `docs/`、`re/`、`tools/` 与 `entry/`、`AppScope/` 平级放在同一工程目录下
- 目标形态：phone（手机）、tablet（平板）/ foldable，一套代码自适应；2in1 暂未声明（`deviceTypes` 仅 phone/tablet，见 #46）
- 证据口径：**API 名称与版本以本机 SDK 声明文件为准**（`D:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\ets\...`，可逐行复核）；官方指南链接作为背景说明，访问日期 2026-12-12。

> 说明：本文件不做泛泛而谈，只列「本工程实际用了什么、为什么、怎么改」。每条都可在源码里找到对应实现。

---

## 1. 响应式与多设备

### 1.1 断点（官方 API）

| 项 | 内容 |
|---|---|
| API | `UIContext.getWindowWidthBreakpoint(): WidthBreakpoint`、`getWindowHeightBreakpoint()` |
| 声明位置 | `sdk/.../ets/api/@ohos.arkui.UIContext.d.ts:5269`（宽度）、`:5282`（高度）；`since 13` |
| 枚举 | `WIDTH_XS=0 (<320vp)`、`WIDTH_SM=1 (320~600)`、`WIDTH_MD=2 (600~840)`、`WIDTH_LG=3 (840~1440)`、`WIDTH_XL=4 (≥1440)`（`component/enums.d.ts`） |
| 容器级断点 | `ContainerReader` 组件（API 26，`@ohos.arkui.components.ContainerReader.d.ts`），用于组件级自适应，本工程暂未使用 |

本工程映射为三档（`common/BreakpointUtil.ets`）：

| 业务档位 | 断点 | 布局策略 |
|---|---|---|
| `COMPACT`（手机竖屏） | XS / SM | 单列；功能入口 2 列；内容最大宽 720vp |
| `MEDIUM`（平板竖屏 / 展开折叠 / 2in1 小窗） | MD | 内容最大宽 980vp；入口 4 列 |
| `EXPANDED`（平板横屏 / 2in1 全屏） | LG / XL | 内容最大宽 1280vp；入口 4 列；页边距 32vp |

落地方式：每个页面（含首页）在 `aboutToAppear()` 里取 `this.tier = BreakpointUtil.tier(this.getUIContext())`，页面级间距/限宽走 `BreakpointUtil.gutter/pagePadding/contentMaxWidth`，卡片/圆角/触控尺寸走 `app.float.*`。**个别行内尺寸仍保留字面量**（如键帽宽度 34/44、列表行高），已列入待办（见 §10）。

QA 支持：设置 → 开发者选项 → 强制布局档位（自动/紧凑/中等/扩展），可在单一设备上验证三套版式（`BreakpointUtil.setOverride`）。

### 1.2 单位与栅格
- 尺寸单位统一 vp、字号 fp；**复用值**（卡片圆角、间距刻度、触控最小尺寸）走 `app.float.*`，一次性行内尺寸直接写字面量（vp）。
- 功能入口用 `Grid` + `columnsTemplate` 按档位切换 2/4 列；卡片顺序堆叠用 `Column({space})`。

---

## 2. 架构与工程结构

```
entry/src/main/ets/
├── entryability/EntryAbility.ets      # 生命周期、颜色模式、初始化（会话/设置/长时任务上下文）
├── common/                            # 无 UI 依赖的公共层
│   ├── AppConst.ets                   # 版本、路由名、存储键（无魔法值）
│   ├── AppLog.ets                     # hilog + 内存环形日志（诊断页数据源）
│   ├── SettingsStore.ets              # preferences 封装的设置读写
│   ├── BreakpointUtil.ets             # 响应式断点
│   ├── DeviceCapability.ets           # 型号能力矩阵
│   ├── DeviceHub.ets / DeviceHubSelfTest.ets  # 统一设备门面（BLE/USB 快照+能力矩阵）与自检
│   ├── EditStore.ets                  # 「我的配置」本地存档（filesDir/mappings）
│   ├── HjConst.ets / XyUuids.ets      # BLE 协议常量 / 逍遥通道 UUID
│   └── PermissionUtil.ets / TutorialLinks.ets  # 权限申请封装 / 教程链接
├── protocol/                          # 纯逻辑：0x67 帧、各命令解析、自检
├── mapping/                           # 纯逻辑：映射预置模型/编解码/资源库/自检
│   ├── CatalogModel.ets / CatalogSync.ets  # 在线目录校验模型 / 异步同步+本地缓存
│   ├── ConfigShare.ets                # 分享文本编解码
│   └── PresetSelfTest.ets             # 预置 / 目录自检
├── ble/                               # BLE 连接层（HjBleCentral）+ 会话状态中枢（HjSession）+ USB 幽眼会话
├── editor/                            # 编辑器辅助模块（截图背景、配置表、安全区、子键位）
├── service/KeepAlive.ets              # 后台长时任务
├── view/                              # 公共 UI 组件（Widgets.ets 等纯展示）+ 面板（UsbDevicePanel 等）
└── pages/                             # 页面（Index 为 Navigation 宿主 + 首页）
```

分层规则：
- `common/`、`protocol/`、`mapping/` **不 import UI**，可被单元测试直接调用；
- 页面只做「取状态 → 渲染 → 转发操作」，业务在 `ble/HjSession.ets` 与 `protocol/`；
- 路由：`Navigation` + `NavPathStack`（首页 `pushPath`，页面用 `NavDestination`），不使用已不推荐的 `router`。

---

## 3. 状态管理与数据流

| 场景 | 采用方案 | 说明 |
|---|---|---|
| 会话状态（连接/设备信息） | 单例 `HjSession` + 快照类 `ConnSnapshot` + 页面 `@State` 整体替换 | 避免 `@State` 深拷贝语义问题；多页可同时订阅 |
| 高频输入事件 | 页面内缓冲区 + 120ms 合批刷新 | 鼠标移动可达 100+/s，逐条 setState 会掉帧 |
| 页面入参 | `NavPathStack.pushPath({ name, param })` | 当前页面无需参数，预留 |
| 偏好设置 | `SettingsStore`（preferences） | 开关即时生效并持久化 |
| 跨页共享 | 非会话的少量跨页一次性传递/UI 标记走 `AppStorage`；会话状态走 `HjSession` | 实际使用（#142 更正，并非「唯一例外」）：`editor.pendingPreset`、`editor.pendingSavedName`（PresetPage/DevicePage→EditorPage）、`last_applied_preset`（DeviceHub→首页提示）、首页/编辑器引导标记（`HOME_GUIDE_KEY`/`EDITOR_GUIDE_KEY`）、设置页强制布局档位与序号（`AppStorageKey.LAYOUT_OVERRIDE[_SEQ]`）。 |

---

## 4. 资源、主题与国际化

| 项 | 实现 |
|---|---|
| 颜色令牌 | `resources/base/element/color.json`（浅色）+ `resources/dark/element/color.json`（深色）；pages/view 下已无硬编码 `#…` 色值字面量；系统语义色仅剩 `Color.White`（38 处）/`Color.Black`（1 处）+ `view/EditorSubPointNode.ets:56` 的 `Color.Blue`（#142 更正，非仅语义黑白） |
| 尺寸令牌 | `resources/base/element/float.json`（圆角/间距/字号/触控最小尺寸 `touch_min=44vp`） |
| 国际化 | `resources/base`（英文兜底）、`zh_CN`、`en_US` 三套 `string.json`（各 18 个 key）；被业务引用的只有 11 个框架级 key / 12 处 `$r('app.string.*')`（隐私声明、页面标题、应用名），**界面以中文为主**，页面说明类文案未做双语（见 §4 取舍说明） |
| 深浅色切换 | 设置页三选一（跟随系统/浅色/深色），写 `SettingsStore` 并在启动时 `setColorMode` |
| 应用图标/启动页 | 沿用模板 `layered_image` 与 `startWindowBackground`（已补齐深浅色两套值） |

> 已知取舍与覆盖范围（如实说明）：
> 1. **已资源化**：应用名、页面标题（`nav_*`）、隐私声明全文、权限用途说明；**设置项标签仍是硬编码中文（未资源化）**；
> 2. **仍为中文**：各卡片内的说明文案、协议术语（「摇杆」「帧 cmd=」）、诊断输出——这些属技术内容，翻译反而降低可读性，且英文用户极少；
> 3. 当前 `$r('app.string.*')` 引用 key 在 base / zh_CN / en_US 三套资源中**完整覆盖**（可用脚本核对），不存在缺失 key 的运行时回退风险；**仅统计被引用的 12 处 app.string.*（11 个 key）**，页面说明类文案仍为中文（#142 更正；此前写 10 个 key）。README 不再写「中英双语」。
>
> 后续若要完整双语，需把 pages 内的说明文案迁到资源（工作量约半天），已列入待办。

---

## 5. 权限与隐私合规

| 项 | 实现 |
|---|---|
| 权限声明 | `module.json5`：`ohos.permission.ACCESS_BLUETOOTH`（user_grant，带 `reason`/`usedScene`）、`ohos.permission.KEEP_BACKGROUND_RUNNING`（长时任务） |
| 申请时机 | `PermissionUtil` 统一封装：首页在隐私同意后查询状态；点「扫描设备」时若未授权则 `requestPermissionsFromUser` 弹窗申请；拒绝后首页显示「蓝牙权限未授予」徽标 + 「申请/重新申请」按钮，并提示去系统设置开启；蓝牙未开启时给出明确文案而不是抛异常 |
| 首启隐私声明 | 首页覆盖式弹窗（`privacy_content` 资源），未同意不可进入；「退出」直接 `terminateSelf()` |
| 数据最小化 | 只读写本机：preferences（设置 + 上次设备地址 + 映射备份）、`filesDir/mappings/*.json` 本地存档（EditStore）、`filesDir/logs/*.log` 诊断导出、编辑器截图副本；不上传、不采集个人信息、不申请位置/通讯录/存储权限（更正 #77） |
| 二次确认 | 重置本地设置给出后果说明；日志导出为「主动复制到剪贴板」 |

---

## 6. 后台与生命周期

| 项 | 实现 |
|---|---|
| 长时任务 | `service/KeepAlive.ets`：`backgroundTaskManager.startBackgroundRunning(context, ['bluetoothInteraction'], wantAgent)`，声明 `KEEP_BACKGROUND_RUNNING`；`module.json5` 的 `abilities[EntryAbility].backgroundModes` 已声明 `["bluetoothInteraction"]`（#138 补上，缺它时系统会拒绝长时任务）；申请失败仅告警不阻断（部分设备/场景不支持），**实际生效仍需真机验证** |
| API 依据 | `@ohos.resourceschedule.backgroundTaskManager.d.ts:856`（字符串数组重载）、`:1321`（`BLUETOOTH_INTERACTION = 5`，本机 SDK 2026-12-18 核对；行号随 SDK 版本可能变） |
| 生命周期 | `EntryAbility.onCreate` 初始化会话/设置/保活上下文；页面 `aboutToAppear/aboutToDisappear` 成对订阅/退订；`onPageShow` 刷新断点 |
| 资源释放 | BLE 监听器成对 `off()`、GATT `close()`、RSSI 定时器与合批定时器在清理路径统一停止 |

---

## 7. 可观测性与稳定性

- **日志**：统一 `AppLog`（`hilog` 域 `0x3201`），分 `conn/gatt/protocol/ui/biz` 五类；固定 600 条环形缓冲（无 splice），`notifyChange` 100ms 合并；`debug` 仅专业模式（`AppLog.setVerbose`）记录；诊断页可筛选错误、复制导出（导出前统一脱敏）。
- **错误处理**：所有 BLE 调用 `try/catch` 并把 `BusinessError.code` 翻译为可读原因（401 权限 / 801 不支持 / 2900003 蓝牙未开 / 2900099 操作失败）。
- **状态机**：`connecting → connected → disconnected`，断连自动重连（≤3 次，可关）；重连失败给出手动入口。
- **异常处理**：关键失败（蓝牙开关状态、RSSI、窗口断点、设置读写、权限查询）均写 `AppLog.warn/error` 并带错误码；仅「清理阶段二次异常」（如注销已注销的监听、关闭已关闭的句柄）以注释说明后忽略。

---

## 8. 无障碍与可用性

- 主要可点击组件 ≥ 44vp（`touch_min`）：`ActionTile`、扫描项「连接」、键位槽按钮、布局档位按钮、输入页文本操作区、隐私弹窗按钮；均带 `accessibilityText`。少量密集控件（键帽 30vp）为可视化展示、不可点击，不计入触控目标。
- 信息行以「标签：值」朗读（`accessibilityText`），避免屏幕阅读器只读数值。
- 关键状态不只靠颜色表达（在线/离线同时有文字徽标）。
- 键盘测试页的高亮同时改变背景色与文字色，色弱用户可分辨。
- （第四轮 #70）Toggle 的 `accessibilityText` 含当前值；可点 Text/行补 `accessibilityRole` / `accessibilitySelected`；诊断页日志操作（只看错误/复制/导出/清空）最小 44vp 热区；`ActionTile` 补 role/focusable/tabIndex。
- （第四轮 #64）正文用品牌色走 `brand_text`（浅 `#A62C14` / 深 `#FF9278`，`resources/base|dark/element/color.json`），不再直接用 `brand`；`text_tertiary` 两套均 ≥4.5:1（#142 更正旧值 `#1E64D6`/`#7FA8FF`）。

---

## 9. 测试与质量门禁

| 层级 | 手段 |
|---|---|
| 协议逻辑 | `protocol/HjSelfTest.ets` 105 项断言（2026-12-18 计 `HjSelfTest.add(` 105 处；纯逻辑，不依赖硬件）；其他组：Xiaoyao/Macro/Youyan/Edit/XyPresetBridge/Preset/Catalog/DeviceHub 自检 |
| 映射预置逻辑 | `mapping/PresetSelfTest.ets`（正例/反例/往返/资源可读性） |
| 页面可达性 | 模拟器实机安装 + 逐页截图（tablet 档位已验；手机档位用「强制布局档位」验证版式；2in1 暂未声明） |
| 静态检查 | `devecocli check lint`（DevEco Code Linter） |
| 无头自检 | 第四轮 #139B：`node tools/run-selftest.mjs`（`tools/check.sh`/`check.ps1` 会调用；Node ≥22.7 的 `--experimental-transform-types`；`--list` 列组；失败退出码 1，Node 过低退出码 2）。只覆盖 pure-logic 自检，不替代 build/lint；不含需 ResourceManager 的 `runPresetLibrarySelfTest` |
| 目录数据校验 | `python3 tools/validate-catalog.py`（#139A 起哈希按 LF 归一化口径，Windows CRLF 检出不再误报）；`build-catalog.py --check` |
| 构建 | `devecocli build`（clean + 增量均通过，无 ArkTS 告警） |

---

## 10. 未采用/待办（如实记录）

| 项 | 原因 |
|---|---|
| `ohosTest` 与 `test` 目录下的 Hypium 用例 | 需要设备侧测试框架与额外构建产物；当前以「应用内自检」替代（可复现、可视化）。后续可把 `protocol/` 用例迁到 Hypium。 |
| `ContainerReader`（API 26 组件级断点） | 现有页面级断点已满足需求；组件级断点适合复杂自适应组件，后续做「输入可视化」重布局时可引入。 |
| 原子化服务/卡片 | 本工具属长时连接型应用，不适合原子化投递。 |
| 2in1 `inputEventClient` 注入预研 | 需 `ohos.permission.CONTROL_DEVICE` 与 ACL 授权，个人开发者无法获取；仅在文档中记录，不实现。 |


### 异常日志约定（#31）

- `AppLog.warn/info/error/debug(tag, text, err?)` 第三参传异常对象：主日志自动带 `code`/`message`，`stack` 追加在同一日志条目内（`\nstack/…`，不再拆成 DEBUG 行，普通模式也能留住）；hilog 统一 `%{private}s`；`debug()` 只在 `setVerbose(true)`（专业模式）时记录。
- 日志写入/导出统一 `AppLog.sanitize`（#67，按 #140 复核更正）：MAC 只留末 4 位；设备名按**具体模式**折叠——`名称="…"`、`已连接：… 协议=`、`正在连接 ……`（#140B 补上）→ `<设备>`；长 hex/长数字折叠。**不做全局的 `「…」` 折叠**（「…」大量是普通 UI 文案，见 AppLog.sanitize 注释）；用户自定义宏名是否进日志仍待源头治理（#140，见 docs/39）。导出前再次脱敏。
- `catch` 块必须记录异常对象；只有清理阶段的二次异常/返回默认值的纯探测允许注释后忽略，且不得吞掉业务失败。
