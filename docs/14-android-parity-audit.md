# 14 · 安卓功能迁移盘点（Full Parity Audit）

> 目的：回答「安卓所有功能是否都迁移过来了」。本文是**可核查的完整性清单**，
> 逐项给出「安卓实现位置 → 鸿蒙实现位置 → 状态」或「不做 + 源码依据」。
>
> 历史采集基线：早期对照基于 `apps/android/zhiwan.apk`（`1.30.2.1839_1552488`，`com.sta.mz`）；**当前仓库基准已升级至 `apps/android/zhiwan_1.30.3.3326.apk`（`1.30.3.3326_204c3bc`，`com.zz.a`）**，新包变化与类名映射见 [docs/28-apk-1.30.3.3326-diff.md](28-apk-1.30.3.3326-diff.md)。
> 行号随 APK 版本漂移；换版本需重跑核对。
>
> 最近更新：2026-12-17（UI 重做 + 安卓对齐修复轮；见 [docs/34](34-ui-redesign.md) §11）
>
> **与 `docs/15` 的分工**：本文回答「**功能有没有搬全**」（哪些做了、哪些平台不可行、哪些是原版死代码）；
> `docs/15-android-alignment-audit.md` 回答「**搬过来的代码逻辑是否逐字节等于安卓**」（12 项接线/对齐缺陷 + GitHub Issue）。
> 两者互补：功能齐了不等于逻辑对，逻辑对了也不代表功能全。

---

## 0. 结论摘要

| 维度 | 数量 | 说明 |
|---|---|---|
| 安卓 Activity | 25 | 含 ViewBinding/Lambda 生成类，实体约 16 个 |
| 安卓 Fragment | 40 | 含生成类，实体约 22 个 |
| 编辑器自定义 View / Container | 10 / 8 | 全部已核对 |
| **已在鸿蒙实现** | **9 大功能域** | 见 §1 |
| **平台不可行（明确不做）** | **8 类** | 见 §2，均有源码/平台依据 |
| **原版死代码（不移植）** | **9 处** | 见 §3，从未被实例化或无调用方 |
| **早期待补（历史快照）** | **2 项** | 宏面板已有基础编辑/绑定，A/M 配置名已实现；新基准新增缺口（type20 专属面板、USB v3 G1–G8）见 §4 注与 docs/34 §11.3 |

---

## 1. 已实现并对齐（逐项可查）

### 1.1 首页 / 连接

| 功能 | 安卓实现 | 鸿蒙实现 | 状态 |
|---|---|---|---|
| 设备扫描列表（名称/地址/RSSI/型号） | `ConnectQuestionActivity` 状态 D（`:279-289`） | `Index.scanCard` | ✅ |
| 扫描 8 秒自动停止 | `ConnectQuestionActivity:70` | `HjBleCentral.SCAN_AUTO_STOP_MS` + 定时器 | ✅ |
| 「没有搜索到设备」空态 + 5 条排查建议 | `conqaty_title_search_fail` / `conqaty_fail_desc` | `Index.scanTips()`（文案逐字） | ✅ |
| 点击设备连接 | `ConnectQuestionActivity:170-177` | `Index` 列表 onClick | ✅ |
| 连接超时（原版 5~15 秒，取上限） | `ConnectingActivity` 三档超时 | `HjBleCentral.CONNECT_TIMEOUT_MS = 15000` | ✅ |
| 初始化超时（25 秒） | `ConnectingActivity` + `HjKeyEvent:11` | `INIT_TIMEOUT_MS = 25000` | ✅ |
| 失联自动重连 + 上限提示 | `failed.overtimes`（150s 内 ≥3 次） | `HjSession.scheduleReconnect`（2s×3，达上限写 errorText 可见） | ✅（阈值按鸿蒙实现，见 §5 差异） |
| 蓝牙未开的可读提示 | 原版直接 `enable()` 掩盖 | `HjBleCentral` 检测 + `emitError` 文案 | ✅（鸿蒙约束下的等效） |
| 连接失败分类文案 | 原版 6 个失败 action **全部映射同一句「连接失败」**（`ConnectQuestionActivity:468-495`） | `describeBleError` 细分 6 类错误码 | ✅（比原版更细，见 §5） |

### 1.2 设备页

| 功能 | 安卓实现 | 鸿蒙实现 | 状态 |
|---|---|---|---|
| 设备名/固件/芯片/序列号/连接参数 | `DeviceInfoActivity` | `DevicePage.infoCard` | ✅ |
| 固件信息只读展示 | `DeviceInfoActivity`（升级链路） | `DevicePage.firmwareCard`（**只读，不写**） | ✅（写入属高危，见 §2） |
| **压枪配置（4 组 + 当前档）** | `DeviceInfoActivity.cs_config` + `dialog_gunconfig_setting`（`agb`/`agc` 读 0x2010/0x2011） | `DevicePage.recoilCard` + `RecoilEditDialog`（0..100 滑杆）+ `HjBleCentral.writeXiaoyaoRecoil` | ✅ |
| HID / 配置模式切换 | `h.a().a(dev, 0/1)`，`DragViewActivity:167-169` | `DevicePage.switchHid` / `editor` 进入退出 | ✅ |
| 键位槽读取 + 录制写入 | `HjDevTestActivity` | `DevicePage` 录制 7 键 | ✅ |
| 鼠标保护/疾跑锁定等键盘设置 | `SettingActivity` | `DevicePage.settingCard` | ✅ |
| GATT 服务列表 | 原版无此页（排障用） | `DevicePage.servicesCard`（仅专业模式） | ✅（鸿蒙补充） |

### 1.3 编辑器（核心）

| 功能 | 安卓实现 | 鸿蒙实现 | 状态 |
|---|---|---|---|
| 按键盘生成按键（同键重复只选中） | `DragViewContainer:2283-2374` | `EditorPage.handleInput` | ✅ |
| 按键外观（40dp 圆图 + 单行键名） | `single_key_mode_*` 原图 | APK 原图入库，逐像素一致 | ✅ |
| 拖拽移动 / 双指缩放（方向盘、摇杆） | `DragViewItem` + `PinchGesture` 等效 | `EditorPage` PanGesture + PinchGesture | ✅ |
| 拖到工具栏删除图标 = 删除 | `DragViewContainer.b():1841-1844` | 拖动时 `seeting_bar_icon_delete` + 松手判定 | ✅ |
| 点按键 → 飞入面板徽标位（300ms） | 原版视图物理移动 | 浮层 + 隐藏近似（见 §5） | ✅ |
| 设置面板两栏（左功能项 40dp / 右专属控件） | `drag_view_config.xml`（`DragViewConfigContainer` inflate 的就是它） | `EditorConfigPanel`（UI 重做为右侧浮动两栏，功能结构保留） | ✅ |
| 面板纯黑不透明背景 | `black_test.png` 实测 RGBA(0,0,0,255) | UI 重做后改为深色右侧浮窗 + 左侧遮罩（有意视觉差异） | ✅（已设计更新） |
| **面板左栏基础 7 项（逍遥模式）** | 旧包 `acj.b(int)` → 19/16/21/23/24/20/27；新包 `z1/zh.java:148-179` 对部分键码加 22、按固件收窄 27 | `editor/EditorConfigTable.ets`：暂固定基础 7 项 | ⚠️ 基础项已实现；type20「辅助射击」专属面板与动态显隐未做（docs/34 §11.3） |
| 面板项名称 | `acj.b(Context,int)`（逐字） | 同名（含原版「弹窗模式」错配文案，照抄） | ✅ |
| **UI 索引 → 设备 type 转换** | 各 `*Utman.setType()`：19→1、16→17、21→10、23→7、24→8、20→13、27→23 | `onCfgItem` 的 `types=[1,17,10,7,8,13,23]` | ✅ |
| 普通点击：防止视觉失灵三态 | `NormalUtman`（`upmouse` 0/1/2） | `EditorPage` SegBtn 三态 | ✅ |
| 连续点击：速度滑杆 + 开关键 + 设置按键 + 恢复默认 | `RepeatUtman` | `EditorPage` type7 分支 | ✅ |
| 按下抬起点击：说明 + 双点 | `DoubleClickUtman` | `EditorPage` type10 分支 | ✅ |
| **按下点击：鼠标保护开关** | `PressClick`：`toggle_is_mouse_protect_container setVisibility(0)` | `EditorPage` type17 分支（`upmouse` 0/1） | ✅ |
| **吃鸡视角：无边框 / 全屏** | `LocalMUtman:195-204`（`r=-2` / `r=-3` + `endX=-2`） | 已整体删除，仅保留说明文字（见 §7.2） | ✅（按安全口径不收） |
| 分身模式：2/3 个分身 + 关闭/开启 | `DivideUtman` | `EditorPage` type8 分支 | ✅ |
| **分身点画布显示/拖动** | `DragViewKeyDivide`（母键隐藏 `:1525`，分身用 `single_key_mode_divide`） | `EditorPage.subPoints`（母键隐藏、专属图、可拖） | ✅ |
| **点击分身 = 打开母键设置** | `Container.c():250-253` 转 parent | 同 | ✅ |
| 一键两击：主键 + 蓝色松开点 | `acd.java:164-173` 双点记录 | `subPoints` 蓝点可拖 | ✅ |
| 方向盘：疾跑切换 + 四键自定义 | `DorNormalUtman` | `EditorPage` 方向盘分支 | ✅ |
| 摇杆：疾跑锁定 + 锁定键 | `MotionNormal` | `EditorPage` 摇杆分支 | ✅ |
| 视角：鼠标速度 | `MouseFpsUtman` | `EditorPage` 视角分支 | ✅ |
| **「切换数据」编辑器内浮层** | `DragViewLoadContainer`（`Container:1050-1070` addView） | `EditorPage.loadPanel`（panelTab=4） | ✅ |
| **「保存到本地」另存为浮层** | `DragViewSaveContainer` + `dragv_setting_save.xml`（文件名 + 描述 + 列表 + 保存/返回） | `EditorPage.savePanel`（panelTab=5） | ✅ |
| 「保存到外设」子菜单 A/M | `keys_map_toolbar_more_0_sub` | 二选一对话框（ArkUI 无二级菜单） | ✅（等效） |
| 保存成功指南（可不再提醒） | `Container:624-640` + `key_show_save_guide` | `EditorPage.showSaveSuccessGuide` + `SettingsStore.getShowSaveGuide` | ✅ |
| 恢复默认 / 查看包名和分辨率 | `KeysMapToolBar:179-181` | 更多菜单 | ✅ |
| 进入切配置模式 / 退出切 HID | `DragViewActivity:167-169` | `aboutToAppear` / `aboutToDisappear` | ✅ |

### 1.4 输入测试（设备测试）

| 功能 | 安卓实现 | 鸿蒙实现 | 状态 |
|---|---|---|---|
| 按键测试（网格 + 按下高亮） | `HjDevKeyTestFragment` | `InputPage.keyboardCard` | ✅ |
| **鼠标轨迹可视化** | `MouseTestFragment`（`TrajectoryRelativeLayout`） | `InputPage.trailCard` 鼠标区（十字准线 + 80 点轨迹 + 清除） | ✅ |
| **摇杆/触摸轨迹 + 清除** | `RockerAndTouchTestFragment`（`StickTraceView` + `clear_rocker_data`） | `InputPage.trailCard` 摇杆区 | ✅ |
| 轴值/滚轮/触摸板数值 | 原版各 Fragment 内 | `InputPage.axisCard`（@Component+@Prop 保证刷新） | ✅ |
| 进出切配置模式 | `HjDevTestActivity.onStart` | `InputPage.aboutToAppear/Disappear` | ✅ |
| 事件流记录 | 原版无 | `InputPage.eventCard` | ✅（鸿蒙补充） |

### 1.5 预设 / 关于 / 设置

| 功能 | 安卓实现 | 鸿蒙实现 | 状态 |
|---|---|---|---|
| 官方预置浏览 | 云端布局库（`DragViewLoadContainer` 列表） | `PresetPage`（内置 rawfile 方案） | ✅ |
| 预置导入（.d 文本/JSON） | `z1/abw` 解析 | `PresetCodec` + `PresetPage.doImport` | ✅ |
| 预置载入编辑器 | 「切换数据」选文件 | 预置页「载入到编辑器」+ 编辑器 `onShown` 消费；已连接直接进编辑器，未连接也可先查看/编辑并提示「写入需连接」 | ✅ |
| 关于：图标/版本/官网/公众号/版权 | `AboutActivity` + `AboutFragment` | `AboutPage` | ✅ |
| 版本号 5 连击隐藏开关 | `AboutActivity:73-97`（600ms） | `AboutPage.onVersionTap`（翻转专业模式） | ✅ |
| 设备型号手动纠正 | 安卓无此能力覆盖（`DeviceSelectActivity` 是教程设备选择，不改能力） | `SettingsPage.modelCard` + `HjDeviceName.candidates()`，文档/注释已标明本应用扩展 | ✅（鸿蒙补充） |
| 设置教程链接 | `hjdevice/b.java`（新基准：K3/D3→1177、Tmax/Xmax/Nano→1208、D4→1227，域名 `bbs.hand-joy.com`） | `common/TutorialLinks.ets` + `SettingsPage.openTutorial`；未知/未连接可用 ActionMenu 选择 6 个有教程型号；K3 激活弹窗默认打开 775（安卓另有 777/755） | ✅（2026-12-17 修正旧 tid/域名） |
| K3 激活说明 | `GuideActOrConnFragment:164-165` 原文 | `SettingsPage.showK3ActiveDialog`（原文 + 鸿蒙适配说明） | ✅ |
| 外观/连接行为/数据与隐私 | `SettingActivity` | `SettingsPage` | ✅ |
| 诊断（协议自检 105 条） | 原版无 | `DiagnosePage`（专业模式入口） | ✅（鸿蒙补充） |

---

## 2. 平台不可行（明确不做，附依据）

| # | 功能 | 安卓实现 | 不可行原因 |
|---|---|---|---|
| 1 | **触摸注入 / 悬浮窗映射界面** | `FloatViewManager`、`CaptureService`、`touchservice/*` | 鸿蒙不允许第三方应用向其他应用注入触摸事件，也无法绘制系统级悬浮映射层。这也是本仓只做「逍遥模式」（映射写进键盘芯片）的根本原因 |
| 2 | **USB 调试激活链路** | `WaitingPresenter:145-153`、`ConnectingActivity:434-444`、`tutorial*` 全套 | 依赖 USB Accessory + ADB 授权 + `Settings.Secure adb_enabled` + `getprop persist.security.adbinput`；鸿蒙 NEXT 无这些 API/属性 |
| 3 | 厂商 ROM 设置页跳转 | `miui.intent.action.APP_PERM_EDITOR`、`com.miui.powerkeeper`、`com.iqoo.powersaving`、`android.settings.*` | 鸿蒙设备上不存在这些组件 |
| 4 | 读取应用信息（UsageStats） | `z1/aaf.java:62-73`、`z1/ahd.java:46-54` | 鸿蒙无 UsageStatsManager；改为显式手动流程 |
| 5 | 固件升级（OAD） | `FwListActivity` / `FwSelectActivity` / `docs/08` | 高危暂缓（不可逆风险）：原实现无回读校验、无断点续传、进度 ≥99% 时错误按成功处理；BLE 链路可行，缺的是回读校验与断点续传。本仓**只读不写** |
| 6 | 登录 / 账号 / 云同步 | `LoginActivity`、`UserInfoActivity`、`oss` 上传 | 云端服务 + 账号体系；且连接/映射全链路**不校验登录态**（`ConnectQuestionActivity:313-318` 反而移除登录菜单） |
| 7 | 游戏大厅 / 虚拟引擎 / 录屏启动 | `MainActivity`、`LoadingActivity`、VirtualApp | 依赖双开虚拟引擎与 MediaProjection，鸿蒙无对应能力 |
| 8 | 按键宏录制 | `DragViewMacroContainer`、`MacroManagerUtman`、`CaptureService` | 录制依赖触摸采集；且宏库数据（`macro_touch.d`）与云端均不可得（用户本轮明确「宏功能可以暂时不做」） |

---

## 3. 原版死代码（不移植，均有证据）

| # | 对象 | 证据 |
|---|---|---|
| 1 | `ChooseXiaoYActivity` | 未在 `AndroidManifest.xml` 注册、全源码树无 `.build(ATY_CHOOSE_XIAOY)` 调用、按钮无监听 |
| 2 | `DragViewSettingContainer` | 全源码树无 `new DragViewSettingContainer(...)` |
| 3 | `DragViewSimpleContainer` | 全源码树无 `new DragViewSimpleContainer(...)` |
| 4 | `DragViewTipsShowContainer` | 全源码树无实例化 |
| 5 | `custom/DragGuideView` | 字段 `Container.U` 从未被赋值（无 `new DragGuideView(...)`） |
| 6 | `widget/HjKeysPromptView` | 仅出现在 `R.java` 资源常量，无任何实例化 |
| 7 | `DragViewConfigDorCustomKeys` | 无外部实例化（`DragViewConfigContainer` 无引用） |
| 8 | `ConnectQuestionActivity` 的 3 处不可见控件 | `tv_scan` 恒 `invisible`（只 setText 不 setVisible）、`mainQuestionView` 恒 `gone`、`connect_failed_introduction` 恒 `gone` 且数据从未填充 |
| 9 | `GuideActOrConnFragment` 的死热区/死按钮 | 「检测激活」末页按钮被自身逻辑设 `invisible`（`:393-401`）；`connect_success` 从不显示；`to_device_repair` 热区点击处理器为空 lambda |

---

## 4. 待补（暂缓，非遗漏）

| # | 功能 | 状态 | 说明 |
|---|---|---|---|
| 1 | 按键宏面板（`RecordMacroUtman2`：我的/官方宏 tab、上传、编辑、执行方式单次/循环、搜索） | **暂缓** | 用户 2026-12-15 明确「宏功能可以暂时不做」。技术上：宏列表需读 `touchdata/<包名>/macro/macro_touch.d`（`acv.java:246-254`），本仓无宏数据；录制需触摸采集，鸿蒙不可行。可做部分：若用户提供宏文件，可实现「读列表 + 选 macroId 绑定」（编码器已支持 type23 写宏槽位，`acd.java:209-213`） |
| 2 | ~~A/M 空间配置名称显示~~ | **已实现（等效）** | 核实机制：设备包头第 5 字节只存 gameId（`abs.java` 取 `[5]`），原版用本地游戏库反查名字（`abt.java:180-187`），查不到显示 `game_other`「其他」（`:190-198`）。游戏库属游戏大厅（§2 第 7 条不可行），故改为**手动登记**：`SettingsStore.getGameName/setGameName` + 编辑器「更多 → 设置游戏名称」+ `readToEditor` 状态栏显示「游戏：<名字或『其他』>」 |

**§4 的早期待补项仅剩宏面板（现已实现 `EditorMacroPanel` 的基础编辑/绑定）；但升级新基准 1.30.3.3326 后另发现：部分 K3 键码的「辅助射击(type20)」专属属性面板与按键宏动态显隐、USB v3 编码 G1–G8 等仍未对齐，清单与边界见 [docs/32](32-round9-usb-static-followups.md) 与 [docs/34 §11.3](34-ui-redesign.md)。**

### 4.1 已核实「不是缺陷」的疑点（避免重复排查）

| 疑点 | 核实结论 | 证据 |
|---|---|---|
| `gameId` 恒为 0 是否错误 | **不是**。真机 A 空间回读的包头第 [5] 字节就是 `0x00`（`docs/shots/realdevice/slot-A-readback-225B.txt` 前 6 字节 `02 01 02 00 02 00`）。原版 gameId 由「游戏白名单数据库」按包名查得（`abt.java:101-103`），查不到即 0；本仓无游戏库，恒 0 与设备现状一致 | 回读数据 + `abt.java:101` |
| 包头 [3] 字节该写几 | **写 1 正确**。原版 `acv.java:114` → `a(paramsBean, 1)` → `abw.a(1)` → `acc(this.a=1, this.c=gameId)`，即写包时该字节恒为 1。设备里那份数据是**出厂预置**（非 App 写入），故为 0 | `acv.java:114,276-283` + `acc.java:11-22` |
| 面板索引 19/16/21/23/24/20/27 与设备 type 1/17/10/7/8/13/23 不一致 | **两套值都是对的**：前者是 UI 索引（`acj.b(int)` 名称表、`ConfigRcvAdapter` 渲染），后者是 `KeyBean.type`（`acd.java` 编码）。转换由各 `*Utman.setType()` 完成，本仓 `onCfgItem` 的 `types=[1,17,10,7,8,13,23]` 即这套映射 | 各 `*Utman` 的 setType + `acd.java:63-223` |
| 摇杆面板项名为「弹窗模式」是否写错 | **原版就是「弹窗模式」**（`acj.b(Context,200)` → `drag_view_config_one_key_two_clicking_mode_tag`）。按 1:1 复刻照抄，并注明疑为原版文案错配 | `acj.java:425-428`、`strings.xml` |

---

## 5. 已知实现差异（有意为之，非缺陷）
| 项 | 安卓 | 鸿蒙 | 原因 |
|---|---|---|---|
| 飞行动画 | 同一个 View 物理移动 | 浮层 + 原位置隐藏近似 | ArkUI 无「视图跨容器移动」能力 |
| 二级子菜单 | `SimpleTextRvAdapter` 支持子项 | 二选一对话框 | ArkUI `bindMenu` 不支持嵌套子菜单 |
| 删除判定 | 手指位置 + 位移门槛 | 控件中心 + PanGesture 默认距离 | 交互模型差异 |
| 重连阈值 | 150 秒窗口内 ≥3 次 | 2 秒间隔 × 3 次 | 鸿蒙无「系统配对态」语义，按可观测信号折中 |
| 失败原因文案 | 6 个内部 action → 同一句「连接失败」 | 按错误码细分 6 类可读文案 | 鸿蒙可观测的错误码更细；原版 UI 层面并不分类 |
| 首启教学浮层 | `DragGuideView`（**死代码**） | 未做 | 原版从未实例化 |
| 待机键（问号键） | `dragv_config_doc_desc_standby_key` | 未做 | 可选功能：待机键用于键盘待机/省电场景；本仓未接该功能键，不等同于「按键即绑定」 |
| 组合键（`shiftkey`） | `DragViewConfigKeyUnite` | 未做 | **逍遥模式不支持**：`acd.java` 编码完全不读 `shiftkey`，`acj.b()` 的逍遥分支也无该项 |

---

## 6. 核查方法（可复现）

> **前置**：下列命令依赖 `re/`（反编译产物）。仓库提交 `apps/android/zhiwan_1.30.3.3326.apk`（当前基准）及 `apps/android/zhiwan.apk`（旧版归档），产物由
> `bash tools/decompile.sh`（或 `pwsh -File tools/decompile.ps1`）生成，见 `tools/README.md`。

```powershell
# 1) 列出安卓全部界面类
Get-ChildItem re\android\jadx\sources\com\handjoy\utman\ui\activity -Filter *.java
Get-ChildItem re\android\jadx\sources\com\handjoy\utman\ui\fragment -Filter *.java

# 2) 判断某个 Container/View 是否真的被使用（死代码判定）
Get-ChildItem re\android\jadx\sources -Recurse -Filter *.java |
  Select-String -Pattern "new DragViewSimpleContainer"

# 3) 面板控件真实可见性（XML 初始 + 代码 setVisibility）
python tools/audit-panel.py visible   # 面板控件真实可见性（XML + 代码交叉）
#    python tools/audit-panel.py fields    # setVisibility 字段 → 具体控件

# 4) 面板项名称与 type 转换
#    acj.b(Context,int) 取名称；各 *Utman 的 setType(x) 取设备 type
#    读嵌套 if 用：python tools/parse-if-depth.py re/android/jadx/sources/z1/acj.java 327 432
```

**门禁（2026-12-15 本轮当时）**：`devecocli build clean` 0 告警、`devecocli check lint` 0 error、协议自检 42 条断言。当前自检数与门禁结果见 docs/34 §11。

---

## 7. 本轮独立复核与修复（2026-12-15）

按 AGENTS 第 2 节 R6（L2 需独立验收）派出两个只读复核子代理，各自独立取证、不继承作者结论。
合计发现 **28 项缺陷**（3 高危 / 9 中危 / 16 低危），**全部处理完毕**。

### 7.1 协议与连接层（10 项）

| 严重度 | 问题 | 修复 |
|---|---|---|
| 高 | 「没有搜索到设备」空态是死代码：`scanCard()` 守卫要求 `scanItems.length>0`，而空态条件为 `===0`，互斥永不成立 | 守卫改为 `!connected && (len>0 \|\| scanHit===0)` |
| 高 | 压枪写入假成功：`writeStrict` 内部 catch 后返回 false（不抛异常），调用处丢弃返回值直接 `return 0` | 检查返回值，失败 `return -1` + `emitError` |
| 中 | 自动重连计数被 `connect()` 无条件归零 → 上限提示永不触发 | `connect(resetAttempts)`，自动重连传 false |
| 中 | 蓝牙未开就点扫描 → `session.scanning` 卡死（BLE 提前 return 不走 `onScanFinished`） | `startScan()` 返回 boolean，session 成功后再置标志、失败回滚 |
| 中 | `scanHit` 用 `scanMap.size`，把耳机等非 HJ 设备与已配对合并项都算进来 | 改 `airHjHit` 只计「本轮空中首次发现的 HJ 设备」 |
| 中 | 压枪未读到基线时显示 `0 0 0 0` 且可编辑，整包写回会**清零设备其余 3 组** | `recoilReady()` 守卫（未读到显示 `--`、禁止编辑/写入）+ 进页自动读 |
| 低 | 手动停止扫描不给结论 | `stopScan(reportResult)` 按命中数回传 |
| 低 | `discover()` 无连接代际守卫，旧续体可能清掉新一轮 initTimer | 新增 `connSeq`，每个 await 后比对 |
| 低 | 服务发现阶段无超时（`getServices()` 挂起则永久卡住） | 以 `servicesReady` 判定，超时文案区分两类 |
| 低 | `clearAllTimers` 无人调用、`HjListener.onScanFinished` 空转 | cleanup 改调 `clearAllTimers`；删空转回调 |

### 7.2 UI 与编辑器（18 项）

| 严重度 | 问题 | 修复 |
|---|---|---|
| **高** | 吃鸡视角「无边框/全屏」把 `r` 写成 -2/-3，被 `EditCodec.validate` 的「r≥0」判非法 → **直接堵死「保存到键盘」**；且 type13 编码根本不读 r/endX，本仓控件尺寸也不随 r 变化 → 功能无效果却破坏保存 | **整体删除**，改为说明文字 |
| 中 | `endX=-2` 依据错误（`INSTALL_PARSE_FAILED_BAD_MANIFEST` 实为 -101，且安卓只 setEndX 不碰 endY） | 随上条一并移除 |
| 中 | 版本号连点用固定首击起点（要求 5 次全在 600ms 内，几乎不可触发） | 改滑动窗口，对齐 `AboutActivity:77-97` |
| 中 | 连点只写 `SettingsStore`、未走 `HjSession.setDeveloperMode` → 其它页面快照不更新；且本页读非响应式 getter 不刷新 | 走 `HjSession` 契约 + `@State devMode` |
| 中 | 手动型号只存 type，KING1/K3 同为 6 → 返回设置页显示成另一个名字 | 新增 `DEVICE_TYPE_OVERRIDE_NAME` 一起存 |
| 中 | 摇杆面板项名「弹窗模式」依据错误：按括号深度实算 `i==200` 返回「普通点击」，`i==800` 才是「弹窗模式」 | 改回「普通点击」 |
| 低 | `openLink` 返回 Promise 无 catch → 运行期失败变未处理 rejection | 补 `.catch` |
| 低 | 「重置本地设置」未清 `DEVICE_TYPE_OVERRIDE` | 补清理 |
| 低 | 鼠标轨迹区 300vp 在 360vp 机型溢出（可用 296vp）；满量程高亮点被裁一半 | 改 280vp + clamp 收到「半宽−半径」 |
| 低 | 摇杆量程 100 与两侧事实不符（V2 s8 ±128 / HY ≈±128 / 安卓满量程 127） | 改 127 |
| 低 | 轨迹 `ForEach` 键含坐标 → 每次采样全量重建 | `TrailPt` 加自增 id，键改用 id |
| 低 | `mouseCursor/joyCursor` 只写不读，「末点不受节流」不成立 | 真正渲染成跟手当前点 |
| 低 | 鼠标保护开关在安卓是有条件可见（`!acj.k() \|\| !a.b()`），对 type 4/8 设备不显示 | 新增 `supportsMouseProtect()` |
| 低 | 触摸板只有数值无轨迹（安卓有第二个 `StickTraceView`） | 新增触摸板独立轨迹圈 |
| 低 | KMAX2 的 `type=3` 无源码依据 | 标注「按 Kmax 同族推定、未核实」 |
| 低 | 设置教程硬编码 K3 的 tid=976（安卓按型号查表） | 历史修复曾用旧包 tid（976/978/979）与旧域名；2026-12-17 已按新基准改为 `TutorialLinks`（1177/1208/1227、`bbs.hand-joy.com`）并补未知/未连接时的教程设备选择，见 docs/34 §11 |
| 低 | 手动型号覆盖后 `label` 仍按真名推断，用户无从核对 | 设备页型号显示「自动识别（手动指定：X）」 |
| 低 | `yaqiang/downupDelay/resetMotion` 三个新字段从未读写 | 删除（`b5c226e`） |

### 7.3 复核顺带发现的既有缺陷（已修）

`EntryAbility.onCreate` 先调 `HjSession.init()`（内部读 `developerMode`）后调 `SettingsStore.init()`，
此时 store 未就绪、`getBool` 返回默认 false → **每次启动专业模式恒为 false**，与设置页落盘值相反。
已把 `SettingsStore.init` 提前。

### 7.4 方法论教训（供后续参考）

1. **反编译嵌套 `if` 必须按括号深度实算**：`acj.b()` 的三个 `if (i != N)` 是「排除法」结构，
   线性阅读会把 `return` 归到错误的层级（本轮据此写错了摇杆项名，被复核纠正）。
2. **「提交说明宣称已交付」≠「代码可达」**：空态、上限提示、压枪失败处理三处都是
   「写进去了但永远不执行」，只有对着调用链做可达性验证才能发现。
3. **新增字段必须同时接上读、写、序列化、校验四端**，否则既是死代码又会让 `validate`
   产生意外的拒绝（本轮 `r=-2` 堵死保存即此类）。
4. **验证「功能是否真的有视觉效果」再决定是否实现**：type13 的 `r=-2/-3` 在原版只影响
   画布外观，本仓控件尺寸固定 → 移植过来只有害处。
### 7.5 本轮真机验证截图（Pura 80 Pro+，2026-12-15）

存放在 `docs/shots/realdevice/`，编号 83 起接续历史序列：

| 截图 | 验证内容 |
|---|---|
| `83-scan-hj-only.png` | 扫描列表只列 HandJoy 设备（修复前实测混入 46 个耳机/手环）、副标题「1 个键盘」 |
| `84-scan-fixed.png` | 空态判定修正后：列表有键盘时不再误显示「没有搜索到设备」 |
| `85-k3-active-dialog.png` | K3 激活说明弹窗（正文为原版 `guide_fragment_k3_active_help2` 原文 + 鸿蒙适配说明） |
| `86-about-page.png` | 关于页：图标 / 应用名 / v2.2.2 / 官网 / 公众号 / 版权 |
| `87-trail-ui.png` | 输入测试三个轨迹区（鼠标矩形 / 摇杆圆 / 触摸板圆）渲染正常、无溢出 |
| `88-trail-demo.png` | 「演示数据」只回填事件流、不驱动轨迹（轨迹需真实按键输入） |
| `89-recoil-card.png` | **压枪配置读到真实数据 `20/0/0/0`**，当前档位高亮第 1 组（0x2010/0x2011 链路可用） |
| `90-panel-pressclick.png` | 按下点击面板的「鼠标保护」开关（原版有条件可见，K3 的 type 6 应显示） |
| `91-panel-divide.png` | 分身面板：原版说明原文 + 2/3 个分身 + 关闭/开启 |
| `92-canvas-divide.png` | 分身模式画布渲染（母键隐藏、分身用 `single_key_mode_divide`）；多个分身重叠（原版行为） |
| `93/94-divide-*.png` | 分身数量 2 → 3 切换（面板高亮与画布数量联动） |
| `95-98-load-panel-*.png` | 「切换数据」浮层三次迭代：分组结构 → 选中态失效（@Builder 坑）→ 修复后的高亮 +「当前 ✓」 |
| `99-load-selected.png` | 最终态：预选当前来源、青色竖条 + 勾号、底部描述随选中项变化 |

> 另注：`98-load-panel-v3.png` 那次误触意外验证了「切换数据 → 选官方预置 cf → 载入」
> 的完整链路 —— 画布成功渲染 16 个控件（含方向盘、鼠标、Tab/G/1-5/空格/F/Z/R/Q 等）。
