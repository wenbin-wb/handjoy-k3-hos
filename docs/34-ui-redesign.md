# UI 重设计：去除概念稿感、突出重点与配置互通

> 日期：2026-12-17
> 范围：ArkUI 视觉与交互、主题令牌、公共组件、应用图标、安卓/iOS 配置互通与分享入口；不改协议帧、编解码、坐标换算和写入通道。

## 1. 结论

第一版原型有两类明显问题：一是英文 eyebrow、大标题宣传语、橙色图标铺满、2×2 大卡片这类“AI 概念稿”痕迹；二是主操作不够突出，真正需要重点展示的“当前设备 / 当前方案 / 去留与写入”被周边入口淹没。

本轮改成一套更接近系统工具产品的界面：

- **中文直白标题**：删掉 `PLAYBOOK / PREFERENCES / LIVE INPUT / BUTTON PROPERTIES` 等装饰性英文小节词和营销式大标题，页面直接用系统导航标题 + 一句说明。
- **只强调真正的主操作**：首页只留一个全宽主按钮“选择方案 / 换游戏”；工具改为原生分组列表行，图标统一为中性色；橙色只用于主 CTA、选中态和按下反馈。
- **设备与信号真实呈现**：从安卓原版 APK 取回设备外观图、K3 键盘线稿与 RSSI 信号格，按型号展示，不再用通用蓝牙图标代替。
- **按键测试按型号布局**：依据 `HjDevTestActivity.initData` smali，type 2/4/8 使用手柄按键 + 摇杆/触摸板布局；键鼠型号使用键盘 + 鼠标布局。
- **配置可分享、可接收、可互通**：新增系统分享、复制带说明的分享文本、复制纯 `.d` 原文、导出 `.d` 文件；接收面板支持直接粘贴（含好友分享文本）、文件导入，并标出原版云端二维码/口令的真实边界。

## 2. 去“AI 味”的取舍

| 之前容易像概念稿的做法 | 现在 |
|---|---|
| `PLAYBOOK / PREFERENCES / LIVE INPUT` 等英文小标签 | 删除；用中文标题和一句具体说明 |
| 首页“常用工具”2×2 大图标卡片 | 一张系统设置式分组列表：按键测试 / 压枪与设备设置 / 使用必看；USB 幽眼改为自动检测的独立设备卡（§10–§11） |
| 所有图标都是橙色浅底徽章 | 中性 `neutral_soft` 底 + 次级文字色图标；品牌色只给主操作与选中态 |
| “按你的习惯来”“所有自检，一页看清”式宣传文案 | 直接写功能与结果，例如“自动重连 / 断连后自动尝试重连（最多 3 次）” |
| 大面积橙色品牌块、发光和过圆的大圆角 | 18vp 卡片、16vp 内边距；按钮 12vp；无装饰性阴影/光晕 |
| 多套边界模糊的按钮和彩色选中块 | 统一 `UiButton`、`ListRow`、`SegmentedControl`；选中使用滑块/中性底色 |

## 3. 视觉令牌

全部在 `entry/src/main/resources/base/element/color.json` 与 `dark/element/color.json` 成对定义；页面与组件的主色/语义色走 `$r('app.color.*')`。编辑器固定深色区仍有 37 处历史 `Color.White`（文字/按钮，不是裸 hex），属于尚未清完的令牌债（不构成确定的视觉错误）。

| 语义 | 浅色 | 深色 |
|---|---|---|
| `bg_page` | `#F3F2EF` | `#0C0C0D` |
| `bg_card` | `#FFFFFF` | `#171719` |
| `bg_card_alt` | `#EDEBE7` | `#202024` |
| `text_primary` | `#161618` | `#F3F2F4` |
| `text_secondary` | `#54535A` | `#B7B5BD` |
| `text_tertiary` | `#66646C` | `#99969F` |
| `brand` | `#BF351B` | `#C53A20` |
| `brand_text` | `#A62C14` | `#FF9278` |
| `brand_soft` | `#F7E8E1` | `#2B1B16` |
| `card_outline` | `#E3DFD8` | `#2B2B31` |
| `success / warning / danger` | `#166B48 / #845400 / #A52F24` | `#5CD5A0 / #FFC36E / #FF9186` |
| `device_plate` | `#EEEBE6` | `#D5D2CC` |

尺寸令牌：`radius_card=18vp`、`radius_card_sm=14vp`、`radius_button=12vp`、`radius_chip=10vp`；`card_padding=16vp`；`touch_min=48vp`；`font_card_title=16fp`、`font_body=14fp`、`font_caption=12fp`、`font_title=24fp`；`line_body=22vp`。

对比度用 WCAG 相对亮度脚本复核：明暗两套主题的正文、辅助、链接、状态前景/浅底以及主按钮组合均 ≥ 4.5:1（浅色 `text_tertiary` 在 `bg_card_alt` 为 4.89，在 `brand_soft` 为 4.88；`text_on_brand/brand` 浅 5.61 / 深 5.25）。

## 4. 公共组件

- `view/DesignComponents.ets`：`IconBadge`（tone 0 品牌浅底 / 1 品牌实底上透明 / 2 中性底）、`ListRow`（图标 + 标题 + 说明 + 箭头，48vp 触控、`clickEffect` 轻按反馈）、`SegmentedControl`（实体滑块式分段选择）、`UiButton`（主/次/危险/文字，48vp）。
- `view/ConfigShareSheet.ets`：底部分享面板，包含“发送给好友 / 复制分享文本 / 复制 .d 原文 / 导出为 .d 文件”。
- `view/Widgets.ets`：`SectionCard`（18vp / 16vp 内边距 / 卡片描边）、`StatusChip`（语义圆点 + 浅底）、`InfoRow`、`ActionTile`、`KeyCap`、`AxisItem`、`LoadingRow`、`EmptyTip`。
- `view/DeviceArt.ets`：型号 → 原版外观图、RSSI → 原版三档信号图的纯映射。
- 移除了第一版的 `PageIntro`、`QuickActionCard`、`NavRow`，不再保留未使用组件。

## 5. 页面改造

### 首页（Index.ets）

- 顶部只留 `HandJoy 键鼠助手` + 齿轮设置按钮；不再自制 K3 品牌小方块、英文品牌行和两套“已连接”标题。
- 已连接设备卡：原版 K3 键盘线稿（其他型号使用对应原版产品图）+ 设备名 + 状态徽标 + 原版 RSSI 信号格；当前方案 21fp 粗体高亮；**唯一全宽主按钮“选择方案 / 换游戏”**；下方只有“微调当前键位”和“断开连接”两个弱操作。
- 未连接卡：原版蓝牙图标改为中性、文案改“连接 K3 / 打开键盘电源，靠近手机后扫描添加”，权限/蓝牙/错误提示保留并统一为内联提示条。
- 工具区改单张分组列表卡（`ListRow`），不再使用 2×2 彩色卡片；未连接时显示“推荐配置 / 按键测试 / 使用必看”。USB 幽眼后续移出工具列表，改由自动检测设备卡与「切换设备」面板承接（§10–§11）。
- 首次引导卡改为普通 `bg_card` + 分隔线：标题“首次使用，按这 3 步完成”，数字为唯一强调；不再用整块橙色，并修复浅色图标不可见问题。
- 扫描结果行显示原版型号外观图、名称、RSSI 信号格；专业模式仍显示地址/信号细节。
- 隐私弹层支持纵向滚动、最大高度 88%、左右 20vp 留白，避免小屏把按钮挤出。

### 输入测试（InputPage.ets）

- 顶部设备页头：原版型号外观图、设备名、测试布局说明（“键鼠测试布局 · 键盘 + 鼠标”或“手柄测试布局 · 按键 + 摇杆 / 触摸板”）、RSSI。
- 键鼠布局：保留横向 Scroll 键盘（48vp 行高、键帽 38×38 / 宽键 54）；“鼠标”卡显示鼠标按键/滚轮，K3 不再显示无意义的摇杆/触摸板字段；轨迹区只显示鼠标轨迹。
- 手柄布局（`HjDeviceFamily.isGamepad`：type 2/4/8）：不显示完整键盘，改“按键”卡（`HjKeyCode.nameOf` 实时显示按下键名）；数值卡显示左/右摇杆与触摸板；轨迹卡显示 L/R 摇杆与触摸板轨迹。
- 依据：`HjDevTestActivity.initData` smali 的 Fragment 分支（type 2/4/8 → `RockerAndTouchTestFragment`，键鼠 → `MouseTestFragment`）。

### 设备（DevicePage.ets）

- 基本卡改为“原版产品图 + 设备名 + 已连接徽标 + RSSI 信号格”；型号识别/覆盖后外观随之变化。
- 触摸板绝对/相对按钮有真实选中态；键位槽改为两行 4 列（每键 ≥48vp）并高亮当前读取槽位。

### 预设（PresetPage.ets）

- 顶部：一句说明 + 右侧“导入 / 接收配置”；`SegmentedControl` 切换“推荐配置 / 我的配置”，主列表不再常驻在线配置和导入卡。
- 推荐配置：在线配置与自定义源收进折叠区；列表行有圆形选中指示、品牌浅底选中态与边界；写入按钮保持可达；搜索/在线检查/本地存档逻辑不变。
- 点任意方案行会立即打开**方案详情底部面板**（内部复用同一张详情卡）；操作区在按键列表之前——全宽品牌主按钮“写入键盘（推荐）”，下方并排“微调键位 / 分享方案”，然后才是说明、适用信息、添加到我的配置与 12 键预览。列表底部不再重复渲染内联详情；导入成功后也直接打开详情面板。
- 我的配置：统一成中性卡片行与紧凑写入按钮。
- 接收面板：支持 TextArea 粘贴（分享文本/`.d`/JSON）、从文件导入（`.d/.json/.txt`）、“识别并查看”；解析后同时支持 `default.d` 四段、`custom.d` 三段和纯 JSON；校验失败/残缺标记给出明确原因。粘贴入口为系统 TextArea 的长按粘贴，不申请 `READ_PASTEBOARD` 权限。
- 导入/导出/一键写入的协议链路、写入前确认/备份/回读校验保持原样。

### 编辑器与其它页面

- 配置面板按钮由“保存”改为“完成”，无障碍文本明确“返回画布；尚未写入键盘”。
- 工具栏改为紧凑浮动条：左侧横线把手可拖动整个工具栏（轻点回到顶部居中，拖动限制在画布内），设备徽标仍作为按键删除落点；只保留“添加 / 截图图标 / 保存 / 更多 / 关闭图标”，把“切换数据”“按键宏”收进“保存 / 更多”菜单；截图背景开关与滑杆仅在导入截图后出现。“保存 / 更多”是唯一强调按钮，用户可见说明同步改口。
- 键位属性面板改为**右侧浮动面板**（约 76% 宽、最大 860vp，左侧遮罩可点空白关闭），不再整屏纯黑留大片空栏；标题 20fp / 说明 13fp 层级、开关统一信号橙，左栏保留基础七项（普通点击/按下点击/按下抬起点击/连续点击/分身/吃鸡视角/按键宏）与各专属控件，专属控件区可纵向滚动。新基准 Android 1.30.3.3326 对部分键码新增「辅助射击(22/type20)」并收窄宏项条件，本轮尚未实现 type20 面板，见 §11 已知缺口。**【#199 已补】鼠标键（25..29/34..38）普通按键左栏动态出现「辅助射击」+ 4 档 support 力度面板，见 `docs/44-round8-type20-shot-assist.md`。**
- 未连接键盘时也可以从预设详情进入编辑器查看/编辑（顶部提示“写入需连接”），不再只能看 toast；分享/应用等写设备动作仍需连接。
- 状态行取消 50% 宽度截断，提升为 12fp 主色文字并占据剩余宽度；所有写入/面板逻辑未改。
- 设置页保留原分组与功能，颜色模式改用 `SegmentedControl`；删除英文大标题导语。
- Device / Diagnose / Youyan 删除英文大标题与 marketing copy；帮助页改用直接的中文编号说明，并新增“配置分享与互通”说明卡。
- Dialogs 统一新主题、24vp 内边距、48vp 触控和 14–18fp 文案。

## 6. 配置分享与跨端互通（本轮新增）

### 已实现

1. **分享方案**（预设详情 → 分享 / 分享方案）：
   - **系统分享**：`@kit.ShareKit` 的 `systemShare.ShareController.show`，通过系统分享面板把配置文本发到微信、文件传输助手等。
   - **复制分享文本**：`mapping/ConfigShare.buildMessage` 生成带方案、游戏、适用机型、比例、键数说明的文本，正文在 `----- HANDJOY CONFIG BEGIN/END -----` 之间，接收端自动提取；无标记的聊天文本里也能提取 `.d` 行。
   - **复制 .d 原文**：与安卓原版 `.d` 文件格式一致；四段（带比例）对应 `default.d`，三段（无比例）对应 `custom.d`，分享面板与分享说明按实际格式显示。
   - **导出 .d 文件**：沿用 `DocumentViewPicker` 保存，便于备份或发给好友；Android 原版 App 没有本地文件导入入口，因此不宣称原版可直接导入此文件。
2. **接收配置**：`mapping/ConfigShare.extract` 解包；`PresetCodec.parseFileText / parseJsonString` 继续做原校验；错误和警告继续展示。“我的配置”和预置切换后仍能一键写入键盘。
3. **分享自检**：`PresetSelfTest.ets` 新增 8 条断言（分享消息解包、纯 `.d`、纯 JSON、聊天文本中提取、残缺标记、无正文、`19.5:9` 比例、三段 `custom.d` 保真）；用真实 `com.tencent.tmgp.pubgm/default.d` 首行（3959 字节）做临时 Node 离线 TS 验证——27 项检查全过，包含 `19.5:9`、三段 `custom.d` 与空标题 `.d` 回归，解析→序列化逐字节一致，分享消息 4409 字节。
4. **资源复用**：`hj_model_*.png`、`hj_rssi_1..3.png` 从安卓原版 `re/android/apktool/res/drawable-xxhdpi` 复制并改名；RSSI 档位阈值沿用 `ic_rssi_bar.xml` 的 `maxLevel 10/33/100` 与 `(rssi+127)*100/147` 公式。

### 边界（如实说明）

- 安卓/iOS 原版的 **二维码分享 / 口令分享 / 有效期** 是登录后调用官方云服务生成/解析的在线交换（Android `ConfigSelectActivity` 登录校验 + OSS 上传；iOS `shareDataForQRCode:macroData:expireTime:bundleid:`），本应用没有官方服务凭据，也没有协议/接口依据可复用，因此**没有伪造同款云端二维码/口令**。
- 离线互通使用：系统分享文本、剪贴板/文本粘贴、`.d`/JSON 文件导出导入。`.d` 与安卓原版文件格式逐字节相容；但 Android 原版 App 的配置接收只有扫码/识图/口令（且依赖登录云服务），没有本地文件导入入口；iOS 原版离线导入文件入口同样未核实，因此不宣称把文件直接导入原版 Android/iOS App。
- `systemShare` 已在真机确认可拉起系统分享面板（预览显示“HandJoy 键位配置 / 方案：官方预设”并列出微信、飞书等目标）；失败仍会 toast 并引导改用“复制分享文本”。

## 7. 独立复核问题的处理

| 复核问题 | 处理 |
|---|---|
| EditorPage `@StorageLink` 先建键导致 `PersistentStorage.persistProp` 覆盖持久 true | 在 `EntryAbility.onCreate`、页面构造前先 `persistProp` 两个引导键（`StoreKey.HOME_GUIDE_DISMISSED / EDITOR_GUIDE_DISMISSED`）；EditorPage/Index 删除晚来的 persist 调用 |
| 浅色“3 步上手”白图标在 `brand_soft` 上 1.22:1 | 引导卡重做后取消该图标整块；不再使用白图标 in 浅底 |
| 浅色 `text_tertiary` 在 `bg_card_alt / brand_soft` 低于 4.5:1 | `text_tertiary` 改为 `#66646C`，深色改 `#99969F`，其余中性/状态色同步重算，全部 ≥4.5 |
| Docs 仍写 NavRow/PageIntro 与“不落盘” | 本文件重写；代码引用同步 |
| 旧“更多 / 直接写入键盘 / 扫描设备”口径残留 | 更新 Device/Help/Editor/HjSession 的可读文案；内部历史注释中的旧称不用于 UI |
| 第二轮复核：`19.5:9` 无法被 `ConfigShare.extract` 识别 | 不用只匹配 `\d+:\d+` 的正则，改为按分段规则 + `MappingConst.RATIOS` 判断；新增 19.5:9 直贴与往返断言 |
| 第二轮复核：三段 `custom.d` 导入后 `hasRatio` 丢失，分享/导出变成四段 | 新增 `detailHasRatio` 状态，`selectMeta`/`doImport` 写入，`currentPreset()` 与所有详情导出/应用/编辑器路径统一使用它；share caption 按三段/四段显示 |
| 第二轮复核：成功导入后旧 `detailError` 残留会遮住写入按钮 | 成功导入时清空 `detailError` |
| 第二轮复核：RSSI 归一化与安卓 int 截断有边界差异 | 改为 `Math.floor`（与 Android `(int)` 一致） |
| 第二轮复核：`HjDeviceFamily.isKeyboardMouse` 无调用易误用 | 删除未使用的方法 |
| 第二轮复核：分段控件高度 40vp 低于触控最小规范 | 改成 `touch_sm=44vp` |
| 额外安全行为：幽眼写入映射原为直接发送 | 第二轮前已加二次确认，写明覆盖映射、USB 无回读 ACK、发送成功仍需进游戏验证，确认后才调用原 `writeMapping` |

## 8. 验证与门禁

| 项目 | 结果 |
|---|---|
| `devecocli build` | **BUILD SUCCESSFUL**；临时调试签名下签名 HAP 构建成功；最终移除本地签名材料后仅 CLI 提示 `No signingConfig found for product default`，源码无编译错误 |
| `devecocli check lint` | **0 Error / 15 Warning / 0 Suggestion**；全部为 `@performance/avoid-overusing-custom-component-check`，涉及新增 `DesignComponents`、`ConfigShareSheet`、`DeviceSwitcherSheet` 与既有组件。`@Prop` 响应式刷新/回调必需，组件注释已说明 |
| 分享文本离线自检 | **PASS 27 项**（真实 PUBGM `default.d` 首行 3959B；消息 4409B；16:9 / 19.5:9 / 三段 custom.d / 空标题 `.d` 往返）；另加教程链接映射 10 项断言 |
| 对比度脚本 | 明暗主题关键组合 ≥4.5:1（最高边界 `text_tertiary` on `bg_card_alt` 4.89 / `brand_soft` 4.88） |
| 硬编码色值 | `pages/`、`view/` 无裸 `#RRGGBB`；`Color.White` 仍有 37 处（集中在编辑器固定深色面板/按钮，历史令牌债，见 §12） |
| 真机验证（HUAWEI Pura 80 Pro+） | 临时生成本地调试签名后 `devecocli run` 多次安装启动成功。真机确认：首页（未连接/已连接）、映射预置、导入/接收面板、方案详情底部面板、分享面板、系统分享拉起、键位编辑器的紧凑工具栏、把手拖动与轻点复位、离线进入编辑器、右侧浮动属性面板（过程截图已清理）。测试中添加了临时方向键/载入预置但未执行任何写入键盘动作；临时签名材料已移除，`build-profile.json5` 恢复干净 |
| 独立子代理复核 | 第一轮 3 个阻断项（引导持久化时序、浅底白图标、浅色对比度）已修；第二轮找出 `19.5:9` 解包与 `custom.d` `hasRatio` 两个阻断并已按上表修复，另清理了旧错误残留、RSSI 取整、触控高度；最终源码与离线自检结果见前文记录，建议签名环境补齐真机走查 |

## 9. 待真机确认的重点

1. 首页/输入页在更窄屏（360vp）、浅色主题、折叠屏的截图验收（真机目前验证的是深色模式）。
2. 工具栏拖动后“把按键拖到设备徽标删除”的落点随动（删除区会随徽标 onAreaChange 更新，已在源码确认，但未真机完成拖删操作）。
3. 安卓/iOS 原版对 `.d` 的离线导入边界（已核实 Android 原版无本地文件入口；iOS 未核实）。
4. 引导持久化的冷启动实测（代码时序已按 SDK 规则调整）。
5. 完整 `PresetSelfTest` 在诊断页的运行时结果（当前只做了新增 ConfigShare 的离线 TS 验证与全量构建）。

## 10. 18:14 反馈追加：设备切换 / USB 自动识别 / 编辑器对齐原型

- **USB 不再列在「工具」里**：插上幽眼后首页自动出现「USB 幽眼」设备卡（已自动识别 / 已连接），点击进入原 USB 页面；未插入时首页不出现、也不占工具位。
- **首页「切换设备」**：未连接卡与已连接卡的设备标题旁都有 `切换设备 ›`，点开底部「切换设备」面板。面板把蓝牙设备与 USB 幽眼并列：蓝牙行显示 K3/已连接/RSSI 或扫描入口，USB 行显示型号、已检测到/已连接/未检测到与原文错误；蓝牙行可「扫描附近的蓝牙设备」/「设备信息」，USB 行可进 USB 页面连接或打开设置。
- **自动识别**：首页在取得隐私同意后订阅 `YouyanSession`，每 2s 调 `refreshAccessory()`（系统无 USB 配件热插拔回调），`hasAccessory/connected` 快照变化即刷新设备卡与切换面板。识别归识别，实际打开 USB 仍需进入 USB 页完成系统授权——没有绕过授权自动连接。
- **编辑器属性面板对齐原型**：在右侧浮动面板上增加「按键属性」小标、`键名 · 功能名` 大标题与「功能名 · 已选中」状态行；保留原 Android 的功能项列表、专属控件与全部回调。左侧列表/右栏逻辑没改。
- **工具栏更扁**：去掉上下 4vp 内边距，整条变成 44vp 单行 + 5vp 左右边距，圆角 14→12，间距 4→3；仍保留把手拖动/轻点复位、设备删除区、所有按钮 44vp 触控高度。
- **本轮验证状态**：改动后 `devecocli build` BUILD SUCCESSFUL、`devecocli check lint`（随后拆出 DeviceSwitcherSheet 时为 0 Error / 15 Warning，均为必要 @Component 性能提醒；18:14 当日当时为 14）。本轮安装时真机已从电脑断开（`devecocli device list`: No active devices），所以**切换设备面板、USB 自动检测与最新属性标题/扁平工具栏尚未做真机截图验收**；待用户重新连接真机后补安装验证。

## 11. 19:00 后整体优化轮（独立复核驱动）

### 11.1 这轮修了什么

| 来源 | 问题 | 处理 |
|---|---|---|
| Android 对齐审查 P0 | 设置教程仍用旧域名 `bbs.handjoy.com` 和旧 tid 976/979/978，多个型号直接「暂无教程」 | 新增纯逻辑 `common/TutorialLinks.ets`：按新版 `hjdevice/b.java` 映射 K3/D3→1177、Tmax/Xmax/Nano→1208、D4→1227；域名改 `bbs.hand-joy.com`；K3 激活引导使用 775/777/755 三链接（弹窗默认打开第一条 775）。未连接/未知型号改为 Android `DeviceSelectActivity` 语义的教程设备选择菜单（6 个有教程型号），不再直接报暂无 |
| Android 对齐审查 P0 | 预设行「写入」嵌套在整行 onClick 内，点写入会同时冒泡打开方案详情（ArkTS `ClickEvent` 没有 stopPropagation） | 重构行结构：左侧信息区独立点击打开详情，右侧「写入」为兄弟节点，仅触发写入确认；点击热区 ≥48vp |
| Android 对齐审查 P1 | 首页有 USB 时仍以蓝牙扫描为唯一橙色主 CTA，且连接 USB 还要再进页面点一次 | 检测到 USB 时首页 USB 卡显示全宽主按钮「连接 USB 幽眼」，直接调 `YouyanSession.connect()`（系统 USB 授权照常弹出）；此时蓝牙扫描按钮降为次要样式。USB 已连接后按钮改为「打开 USB 设置」 |
| Android 对齐审查 P1 | 新基准 Android 部分键码的 K3 左栏含「辅助射击(22/type20)」，当前固定 7 项没有；面板却提示玩家去设置【辅助射击】 | 不谎称已有入口：修正注释与玩家说明为「力度在设备页调节」；将 type20 完整专属面板（含支持属性/频率/K5 配置/确认写支持参数）列为已知缺口，待专门排期与真机验证 |
| Android 对齐审查 P1 | 分享/导出文案把「格式一致」说成可在 Android/iOS 原版直接传文件，而原版无本地导入入口 | 改文案：说明是 `.d` 文件格式一致、原版二维码/口令依赖官方云服务且不伪造；导出用于备份或发好友；`ConfigShare` 去掉「安卓原版可保存为…」的操作承诺，改为只说明格式 |
| Android 对齐审查 P2 | 拔出 USB 后旧型号/错误仍留在切换设备 UI | `DeviceSwitcherSheet.usbTitle()` 以 hasAccessory/connected 为准；Index 仅在 hasDevice 时传 model/error；`YouyanSession.refreshAccessory` 无配件且未连接时清 model/deviceType |
| Android 对齐审查 P2 | 未连接时选择教程语义跑偏到能力覆盖 | `SettingsPage.modelCard` 与 `AppConst/HjConst` 注释明确为「本应用扩展的型号纠正」，不再声称对齐 DeviceSelectActivity；教程选择另由 ActionMenu 完成 |
| 首页审查重要 1 | 属性右栏无滚动，新增摘要后小屏高度可能挤掉底部控件 | 将专属控件 Column 包进 `Scroll` + `layoutWeight(1)`，头部/底部固定；新增「按键值 / 位置」摘要只对普通按键显示；右栏可滚 |
| 首页审查重要 2 | 首次打开属性面板仍飞向旧整屏几何的 fallback | 新增 `cfgBadgeFallbackX/Y`，按 76% 浮窗、最大 860vp、左栏 25%、徽标 40vp 与安全区计算落点；后续仍由 `onBadgeArea` 实时坐标覆盖 |
| 首页审查重要 3 | 详情/分享/接收/切换设备底部面板未拦系统返回 | `PresetPage` NavDestination 增加 `onBackPressed`：receive→share→detail 依层关闭并 return true；`Index @Entry` 增加 `onBackPress` 关切换面板/拦隐私弹层 |
| 首页审查重要 4 | 「切换设备 ›」热区不足 44vp | 两处入口加 `touch_sm`/`touch_min` 与 44vp 最小宽度、focusable/tabIndex；工具栏拖动把手由 34→`touch_sm(44)` |
| 首页审查重要 5/6 | 拔线后旧型号；扫描/连接中点按钮会关面板却无动作 | 同 P2 清理；切面板新增 `bleConnecting`，连接中按钮禁用显示「正在连接…」，扫描中显示「停止扫描」并原地停止，不关闭面板 |
| 首页审查建议 | 预设导入成功关闭接收面板后详情不可见；`selectMeta` 异常会卡 loading；`doImport` 与在途选择竞态；空标题 `.d` 自产自销失败 | 导入成功直接打开详情底部面板；`selectMeta` 加 try/catch、失败清旧字段；`doImport` 递增 `selectSeq`、清 loading；`looksLikeDLine` 与 `PresetCodec.splitRow` 对齐允许空 title（仅拒绝非法比例），27 项离线校验通过 |
| 首页审查建议 | Index 与 YouyanPage 双重 USB 轮询；隐私重置未停 | 新增 `StoreKey.YOUYAN_PAGE_ACTIVE`（仅 AppStorage），USB 页在前台时 Index 2s timer 跳过一次枚举但保留监听；隐私重置/撤回时停 timer、清快照并关面板（注：`YouyanPage.ets` 已在 #35 统一设备模型改造中删除，现为 `DevicePage` 的 `UsbDevicePanel`） |
| 首页审查建议 | 设备名 `HJ K3       F82` 多空格导致截断；导入/导出/编辑说明与代码注释有旧称 | 新增 `compactDeviceName` 用于已连接卡、设备切换、设备页、输入页；更新 EditorConfigPanel/EditorConfigTable/Tutorial 相关注释 |
| 代码规范 | 首页设备切换 UI 塞进 Index；新增入口文档与旧审计结论互相矛盾 | 拆出 `view/DeviceSwitcherSheet.ets`（@Component+@Prop，Index 减少约 190 行）；Tutorial 映射抽为纯逻辑可离线测试；本文件与 README/docs14 同步修正 |

### 11.2 本轮验证（2026-12-17 19:00–19:40）

- `devecocli build`：**BUILD SUCCESSFUL**（最新源码含 `TutorialLinks`、ActionMenu 元组、预设行去嵌套点击、属性面板 Scroll 等）；无签名时仅 CLI `No signingConfig found for product default`。
- `devecocli check lint`：**0 Error / 15 Warning / 0 Suggestion**；15 条全部是必要的 `@Component` 性能提醒（新增 `DeviceSwitcherSheet` 一条）。
- 离线 Node/TS 校验：**27 项通过**（原 16 + 空标题 `.d` + 教程 tid/domain/三链接等 11 项）。脚本为临时 `/tmp/k3-share-test`，不随仓；仓库内对应的 App 自检是 `PresetSelfTest` 分享 8 条。
- 本轮两次独立只读审查：`android-parity-audit2`（核对 1.30.3.3326 的 `hjdevice/b.java`、`z1/zh.java`、`ConnectQuestionActivity`、`ConfigSelectActivity` 等一手源）与 `ui-round-audit`（复核未提交 UI 差异、生命周期、嵌套点击、热区、返回键）；发现的 P0/P1/重要项已在上表处理，剩余项见下。
- **真机未验**：19:07 起 `devecocli device list` / `hdc list targets` 均为空（设备已从电脑断开）；本轮所有新改动只经过编译、Lint、离线测试与源码复核，**没有安装到真机**，上一轮真机截图仍是 18:20 左右的版本（过程截图已清理）。

### 11.3 仍存在的已知对齐缺口（未假装完成）

1. **辅助射击（type20）完整属性面板**：新基准 Android 1.30.3.3326 的 K3 对部分键码显示该项；本应用未实现其支持属性/频率/K5 配置/确认写设备参数等完整交互，当前不暴露入口，也不提示玩家去设置。连带「按键宏」按 keycode/固件动态显隐尚未对齐。
   > **#199（2026-12-20）已补齐最小可用版**：鼠标键（25..29/34..38）左栏「辅助射击」入口、4 档 support 力度滑杆（0..100）、freq 1..10、切 type20 时带入设备页 0x2011 快照；宏项按 USB≥8.11 / type23 回读特例动态显隐。K5 专属支持参数、switchKey 未做；真机未验。详见 `docs/44-round8-type20-shot-assist.md`。
2. **USB K5/K6 的 G1–G8**：240/241 新编码、WithShoot、type23 多宏 ID、type 26/27、键码扩展、supportAi、K5 写参数联动、其余 K5/K6 命令 UI——涉及协议/模型扩展且无真机回读夹具，未动。
3. **“我的配置” / 编辑器当前配置的分享**：仍只有预置详情（含导入结果）可分享；本地 `EditMapping → MappingPreset` 无损桥接未实现。
4. **按型号专项真机验证**：USB 自动检测/直连授权、扁平工具栏 44vp、属性面板 Scroll/摘要/首次飞行落点、切换面板和系统返回拦截均未在本轮真机复核。
5. **iOS 离线导入文件**仍未证实；不宣称一键导入 iOS 原版。

### 11.4 复核收尾（同轮二次只读复验）

- `ui-round-audit` 复验：**通过，无残留阻断**；9 项增量确认生效（Scroll、fly 几何、返回键、热区、USB 清理/轮询互斥、44vp 把手、拆分点击区、导入/选择竞态、空 title `.d`）。其后修掉 3 个非阻断点：`cfgBadgeFallbackY` 以左栏头部 80vp 垂直居中改为 `insetTop + 45`；`selectMeta` catch 补清 `detailDevice/detailRatio/detailHasRatio`；文档/注释旧称与 Lint 数字对齐。
- `android-parity-audit2` 复验：**整体通过，无新阻断**；确认教程 tid/域名/三条 K3 链接、ActionMenu 元组、首页 USB 主 CTA、预设行去冒泡、分享文案、`EditorConfigTable` 缺口说明、DeviceSelect 语义和 README 105/78/115/49 数字均与代码一致。其后补：USB 已识别时隐藏连接卡中的蓝牙权限/关闭前导提示；`YouyanSession.disconnect()` 清 `errorText`；清理 EditorHelpOverlay / HelpPage / DevicePage 三处「先去设置辅助射击」的旧引导。
- `devecocli build`（最后一次）：**BUILD SUCCESSFUL**；`devecocli check lint`：**0 Error / 15 Warning / 0 Suggestion**。真机仍为 `No active devices`，本轮改动未安装；需要用户重新连接并解锁手机后再做真机走查。

## 12. 2026-12-18 上午静态走查续（无真机）

- `devecocli build` → **BUILD SUCCESSFUL**；`devecocli check lint` → **0 Error / 15 Warning / 0 Suggestion**；`devecocli check arkts` → **0 error / 22 warning**（全部为权限声明型：ACCESS_BLUETOOTH / INTERNET / KEEP_BACKGROUND_RUNNING，`entry/src/main/module.json5` 已声明，属静态检查已知误报）。
- 新一轮独立只读静态审查 `static-deep-review` 结论：**通过，无新增阻断**；按审查修复了以下确定问题：
  1. **导入详情被在线刷新覆盖**：`loadList()` 在导入后仍会 `selectMeta(metas[0])`。新增保护：`selectedKey` 为空且 `detailJson` 非空（刚导入正在看）时，即使目录刷新/首次列表加载结束也不自动选中首项，保留导入详情（PresetPage.loadList）。
  2. **导入非致命 warnings 丢失**：新增 `detailWarning` + `warningSummary`，`selectMeta`/`doImport` 写入，方案详情顶部显示「导入提示：…」警告条；此前 `warnings` 只在随即关闭的接收面板里显示。
  3. `uniqueSavedName()` 第 100 个同名候选未检查即返回、可能覆盖 `(99)` 存档：改为每轮先检候选再生成下一个，100 次后加时间戳兜底。
  4. 重置确认文案与实际行为对齐：改成“重置后将立即重新展示隐私声明要求同意”（实际在当前进程立即弹层）。
  5. 幽眼写入确认期间断开 USB 时 `writeMapping`/`askWriteMapping` 静默 return：改为明确 toast「USB 幽眼已断开/尚未连接」或「正在发送」。
  6. 教程语义对齐 Android：已识别但没有 tid 的型号（如 Kmax/King1）直接提示“该设备暂无设置教程”，只有未连接/未知机型才弹 6 项教程设备选择菜单；修正 TutorialLinks/SettingsPage 注释。
  7. 清理未使用 import（`YouyanLink`、`YouyanBytes`、`MACRO_TYPE_CLICK`）；更新 EditorPage/EditorConfigPanel 旧“整屏”注释与本文件 Color.White 统计（37 处历史令牌债）。
     - **#142 更正（2026-12-18 第四轮复审）**：该条「已清理未用 import」的声明未完全落实——`ble/YouyanUsb.ets:19` 仍 import `YouyanBytes`；`pages/DevicePage.ets`/`EditorPage.ets`/`InputPage.ets` 仍 import 未用的 `LinkKind`；`protocol/YouyanProtocol.ets` 仍 import 未用的 `XyDeviceProfile`；`pages/EditorPage.ets` 仍有未用私有常量 `SUB_POINT_VP`。清理状态以 `docs/39-round4-eng-fixes.md` 为准。
  8. 额外：YouyanSession 重新插线时清除上次连接失败遗留 errorText；loadList 竞态防护同 1。
- 仍未解决/待真机：type20 辅助射击完整面板（#199 已补 4 档力度入口，仍待真机验）、USB v3 G1–G8、我的配置分享、真实设备上的 USB 授权/切换面板/属性面板滚动。上述 8 条仅编译+Lint+ArkTS 静态检查+独立只读审查，未真机验证。


## 13. 2026-12-18 真机 D4（USB AOA）联调：发现并修复 2 个真机阻断

> 无线调试连接（`hdc tconn 192.168.103.199:45717`），D4 通过 USB 接手机。此前「插上但未检测到」的原因：手机系统弹出「为 USB 设备选择一个应用」，列的是卓易通里的 Android 版「直玩」；**关掉该弹窗后 **本应用的 USB 幽眼页自动显示「已检测到 D4 · Handjoy / USB 配件（AOA）」**。点「连接 USB 幽眼」→ 系统弹「是否允许 键鼠助手 使用 SilverBox ?」→ 允许 → 「已连接 USB 幽眼」。

### 13.1 真机发现并修复

1. **D4 回包帧头第 4 字节是 `0x00`（请求帧是 `0x02`），导致所有回包被当垃圾丢掉**
   - 真机 AOA 收发正常（发送 10 字节 → 收到 15/13/11/11/14/11 字节），但 UI 一直「固件版本 未读到」「升级器版本 -」「压枪 0」。
   - 用调试日志看回包：`15,0,2,0,227,227,11,0,2,80,1,8,9,0,1` = total=15、`[2]=2 [3]=0`、`E3 E3`、innerLen=11、cmd=(2,80)、data=`1,8,9,0,1`（固件 8.9.256）。
   - 我们的 `YouyanProtocol.parseFrame` / `YouyanFrameReader.feed` 要求 `buf[2]===2 && buf[3]===2`（用请求帧规则校验回包）；Android `afz.a(byte[],int)` 只看长度切帧、不校验 0x02 02。
   - 修复：新增 `YouyanConst.VER_RESPONSE=0x00`，`parseFrame`/`feed` 接受第 4 字节 0x02（请求）或 0x00（回包）；`YouyanSelfTest` 新增 2 条真机回包 fixture 断言（49→51），诊断页实跑 **51/51 通过**。修复后固件 **8.9.256**、升级器 **287**、当前档第 1 档。
2. **D4 四档压枪读到了但界面显示 0；直接保存会把设备值覆盖成 0**
   - 修复帧头后读到 4 档 **18 / 19 / 30 / 7**、设备工作间隔 7、鼠标工作间隔 10；但四档输入框全是 `0`。
   - `YouyanPage.syncDrafts()` 只处理 `s.isK5()` 的 `k5Guns`；D4 的 `s.gunValues` 从不回填（D4 借用 K5 的 12 格 `k5Powers` 前 4 格）。
   - 修复：`!s.isK5() && s.gunValues.length===4` 且草稿全 0 时，把 `k5Powers[0..3]` 设为读到的值（`k5Powers` 有 12 格，不能要求长度相等）。现在界面显示 18/19/30/7。
3. **「刷新设置」看起来无变化：两处「按值传参」不刷新**
   - `refresh()` 只 `readSettings()` + toast；`syncDrafts()` 只填空不覆盖已有输入，回读值永远不进输入框。
   - 同时 `numField` 是 `@Builder` 按值传 `text`，即使 `@State` 变了 `TextInput` 也不会刷新。
   - 修复：`refresh()` 等 600ms（回包异步）后 `syncDrafts(snapshot, true)` 强制回填并 toast「已刷新设置」；把 9 处 `numField(...)` 改为 `YouyanNumField`（`@Component + @Prop valueText/label/a11y`，`@Builder` 删掉）。实测：把设备工作间隔草稿改成 99 → 点「刷新设置」→ 变回 7。
4. **小修**：`USB 配件（AOD/AOA）` → `USB 配件（AOA）`；临时诊断日志降为 `AppLog.debug`（仅专业模式）+ 删除 chunk hex 临时日志。

### 13.2 真机已验证（2026-12-18，D4 USB AOA）

- 首页：USB 自动检测卡片「USB 直连 · 已自动识别 / D4 · 已检测到」+ 全宽主 CTA「连接 USB 幽眼」→ 已连接 / 打开 USB 设置（过程截图已清理）。
- USB 授权弹窗：标题「USB 访问授权」文案「是否允许 键鼠助手 使用 SilverBox ?」，点允许后成功 `openAccessory(fd)`。
- 读回：固件 8.9.256、升级器 287、当前档第 1 档、四档力度 18/19/30/7、设备工作间隔 7、鼠标工作间隔 10。
- 写回：点「保存 4 档力度」用相同值 18/19/30/7 写回，AOA 发送 14 字节（10 帧头 + 4 数据）；未做映射/宏/工作间隔写入。
- 诊断页「幽眼 USB 协议自检」：**51/51 通过**（含 2 条真机回包 fixture）。

### 13.3 仍未做

- `刷新设置` 现在能覆盖草稿，但弹出键盘/切离页面后 TextInput 状态由 @Prop 回填的体验仍需真机多点几次确认。
- D4 的映射/宏写入、随机点击、压枪写入回读（USB 无 ACK）、K5/K6 USB Host 路径、K5 特有命令仍无真机验证。
- 原 Android「为 USB 设备选择应用」弹窗中只列了卓易通的安卓版「直玩」，没有本应用（本应用需从自己的入口连接，需先关闭该弹窗）。


### 13.4 本轮门禁

- `devecocli build` → **BUILD SUCCESSFUL**
- `devecocli check lint` → **0 Error / 16 Warning / 0 Suggestion**（新增 `YouyanNumField` @Component 1 条；全部为 `@performance/avoid-overusing-custom-component-check`，@Prop 响应式刷新/回调所必需）
- `devecocli check arkts` → **0 error / 22 warning**（同前，权限声明型）
- `devecocli check` 的设备诊断页：幽眼 USB 协议自检 **51/51**；协议自检 105/105。
- 收尾已恢复仓库无签名 `build-profile.json5` 并还原 `oh-package-lock.json5`；手机上的已安装构建是本轮代码（临时签名构建）。


## 14. 2026-12-18 协议复核（Android 1.30.3.3326 + iOS 抽样）与继续真机验证

独立只读复核 `youyan-protocol-review` 逐条对照 Android（`z1/ah*`/`afz`/`aga`/`agb`）+ iOS 反汇编抽样：D4 已验链路（2,80/3,85/1,5/1,6/1,21/1,23）无新阻断，请求号/负载/响应号/解析偏移与 Android 一致。发现并修了：

| # | 问题（证据） | 修复 |
|---|---|---|
| B1 | `encodeParams` 强制 deviceType=259 → K5/K6 的 headerVersion 恒 2、period 公式（`(50-freq)*5`）走不到，round9 修复成了死代码；而修好画像就会命中尚未移植的 G1 240/241 新编码（`zc.java:198..506`） | **在 G1 完成前，K5/K6 映射写入显式阻止**（`writeMapping` 开头 `snap.isK5()` → toast）；D4 保持 259+8.9.256 已验证路径；注释说明 |
| S1 | flash log 长度 `aig` 是 **u32 LE**（`ajz.b(a,0)`），ETS 用了 u16；旧 fixture [0,2] 两版都过 | 改 `YouyanBytes.u32`；自检夹具改 `00 02 01 00 → 66048` 才能检出高位 |
| S2 | flash log 错：Android `FlashLogActivity` 是 194 字节/块、`ago(addr, 总长度)`、收到 2,82 回包才发下一块（300ms 重试）；旧 ETS 256 字节、第二 u32 传块长、写完即连发 | `onFrame` FLASH_LOG 后调用 `requestFlashChunk()`（`flashPending` 防重），`readFlashLog(got,total)`；去掉 awaitClip |
| S3 | 写映射顺序反了：Android `zo.java:229-299` 先 1,18 写宏，成功后再 1,16 写参数；ETS 先参数后宏（注释还写反） | 改为宏先、失败则中止不发参数；成功后再 `writeParams` |
| S4 | `isK6K7()` 包含 New K5 389，Android 对 389 同样读音频反向/麦克风；ETS 只判 K6 | 条件改为 `K6 || NEW_K5`（YouyanSession 两处 + YouyanPage 两处） |
| S5 | 帧头校验比 Android 严；K5 回包 [2]/[3] 未证 | `parseFrame`/feed 只保留 `E3 E3` + 长度一致性校验，不再检查 [2]/[3]（请求帧写仍用 02 02） |
| S6 | 1,21 靠 data 长度 4 分流 D4/K5 | 暂不改（真机 D4 14B 已证可走）；记为未证 |
| S7 | USB 上限 300 是旧包（新包 `yv.java:104-105` 为 500、`yx.java:41` 宏 500） | 未改（保守值，会拦合法大包；记待核） |
| S8 | 注释错：随机点击“16 字节”实为 14；K5 压枪“7 字节”实为 6 | 已改为 14 / 6 |
| 小 | `connect()` 重连未清 `randomTesting/flashLogLen/flashLogHex/lastFrameText` | 已补清 |

另（前一轮已做）：Android `DeviceInfoActivity.java:626-634` 只在 `isK5K6K7` 显示 flash log；已把 `flashCard()` 移入 `isK5()` 分支（D4 不再出现禁用的「设备日志」卡）。

### 14.1 继续真机验证（2026-12-18，D4 USB AOA，无线 hdc）

- 工作间隔写入：设备工作间隔草稿 7→8 → 发送工作间隔（发 1,3 + 1,4 两帧 11 字节）→ 刷新设置回读 → **8** 生效；再改回 7 → 发送 → 回读 **7**（恢复原值）。
- 刷新设置：改草稿 99 → 点刷新 → 回读 7（第 13 节修的 @Prop + force sync 也验证）。
- D4 下 flash log 卡已隐藏；四档力度仍读 18/19/30/7，工作间隔 7/10。
- 还验证：`诊断页 幽眼 USB 协议自检 51/51`（改 flash 夹具后的 51 项）。
- 未做：D4 映射/宏写入实发（会覆盖设备映射且 USB 无回读，需要用户确认）；K5/K6 因 G1 未移植现在被阻止写入。

### 14.2 门禁

- `devecocli build` → BUILD SUCCESSFUL
- `devecocli check lint` → 0 Error / 16 Warning / 0 Suggestion
- `devecocli check arkts` → 0 error / 22 warning（权限型）
- 说明：所有修改均以 Android 新基准为准；iOS 的 8 字节 K5 压枪、`encodeDeviceWorkInterval` 等与 Android 不一致处未采用（与 Android 一致）。


## 15. 2026-12-18 下午：按键测试接 USB 幽眼（D4）

**用户反馈**：USB 幽眼页显示「已连接」，进「按键测试」仍显示「未连接」。

**原因**：`InputPage` 只订阅 BLE 的 `HjSession`；USB 幽眼是独立的 `YouyanSession`（D4=259），连接态没接进按键测试页。Android `HjDevTestActivity.initData` 对 `deviceType=259` 用的也是 `HjDevKeyTestFragment + MouseTestFragment`（键鼠布局），所以 D4 本来应可做按键测试。

**修复**：

1. `InputPage` 订阅 `YouyanSession`（`onState`/`onInput`）：USB 已连接时页头显示 D4 产品图 +「USB 直连 · 键鼠测试布局 · 键盘 + 鼠标」+「已连接」；`isGamepadLayout()`、`supportsPad()` 兼容 USB 设备（259→键鼠布局）；离开/返回时同步快照。
2. 新增 `YouyanInputParser`（对照 Android `z1/air.java` KeyMouseParser）：对 1,1 帧的 14 字节 payload：
   - `[0]` 鼠标按键位图 → 25/26/27/34/35/36/37/38；
   - `[1..2]/[3..4]` dx/dy：value = data[2] | data[1]<<8（int16，注意 Android 的字节序不是常规 LE）；
   - `[5]` 滚轮（Android 仅固件 ≥8.11 处理 → D4 8.9.256 跳过）；
   - `[6]` 修饰键 bit→`HjKeyCode.normalize(290+bit)`；`[7]` 非 0 时跳 usage；
   - `[8..13]` 6 个 HID usage → `normalize(signed(usage)+300)`，使用 Android 的 HashSet 差分语义（按下=新出现、抬起=消失，含 key=1 整帧忽略）。
3. `YouyanListener` 加 `onInput`；`YouyanSession.onFrame` 处理 `KEY_MOUSE`（0x0101）→ `emitInput`，并把 inputParser 在 connect 时 reset。
4. 按 Android `HjDevTestActivity.onStart → setConnectType(1) → afv.a(1) → afz.a(1)`：进 InputPage 时对 USB 发 `ReportMode(1)`，离开发 `ReportMode(0)`。
5. `DeviceArt` + 新资源 `hj_model_d4.png`（Android 原版 `home_d4.png` 500×500）：type 259 / label D4 显示 D4 产品图。
6. 自检新增 4 条 USB 输入解析断言（usage 4→A 按下 107、鼠标左键 25 + dx=5、usage 变 0→A 抬起、再发全 0 帧只补发左键抬起）→ 51→**55**；诊断页实跑 **55/55 通过**。

**真机验证（2026-12-18，D4 USB AOA）**：

- 重装后首页「连接 USB 幽眼」→ 已连接 → 「按键测试」页面显示「D4 / USB 直连 · 键鼠测试布局 · 键盘 + 鼠标 / 已连接」，页头为 D4 原版产品图。
- hilog 看到进入 InputPage 时发出 `AOA 发送 11 字节`（10 字节帧头 + ReportMode=1）；离开时发 ReportMode(0)。
- 诊断页幽眼 USB 协议自检 55/55。

**未验**：没有真的按 D4 上接的键盘/鼠标（当时没有输入设备）——1,1 输入帧的真实回包仅由 Android air 源码与自检 fixture 验证；K5/K6 的 USB 输入路径未验证。


## 16. 2026-12-18 下午：“我的配置”可看键位布局；D4 的读取边界

### 16.1 D4 读不到“设备里的配置”是协议边界

Android 1.30.3.3326 的 USB 幽眼协议只有写映射 `1,16` 与写宏 `1,18`（无 ACK、无回读映射命令；见 docs/28-android-1.30.3.3326-diff.md）；「回读 A/M 空间」是 BLE K3 的 0x2103 / 0x2006 通道，D4 没有对应命令。所以 App **无法从 D4 读回设备上当前那份配置**——只能把本地配置写进去，然后到游戏里验证。页面「写入映射」卡原本也写了 “USB 协议没有回读/ACK”。K3 蓝牙连接时才有「回读槽位」功能。

### 16.2 “我的配置”新增键位布局详情

原「我的配置」tab 只有 标题 / N 个控件 / 「写入」按钮，点行没有任何反应——看不到键位。已修：

- “我的配置”每行左侧改为可点区域（+ chevron，右侧「写入」为兄弟节点，不嵌套点击）→ 打开「我的配置 · 键位布局」底部面板（`savedDetailSheet`）。
- 面板显示：标题、`N 个按键（另含方向盘 / 视角 / 摇杆）`、`写入键盘（推荐）` 按钮，以及 **键名 / 功能 / 坐标（专业模式）** 的键位列表：
  - 列表来源 `EditStore.load(meta.name)` 的 `EditMapping`：`controls[].keyRaw → PresetCodec.keyDisplayName`、`controls[].type → EditCodec.typeName(type)`；
  - 先列方向 / 视角 / 摇杆（若有），再列全部普通按键；
  - 空列表给 EmptyTip。
- 返回键按层级关闭（savedDetail → receive → share → detail），scrim 点击也关。
- 真机验证（2026-12-18 12:40，Pura 80 Pro+）：「我的配置」1 份「默认数据(1)」22 个按键 → 点行 → 面板显示 22 个按键（另含方向盘/视角/摇杆）、方向盘 → 方向键、视角 → 鼠标、鼠标左键 → 辅助射击、… 等。
- 顺便把计数与列表一致：面板头用 `meta.controls`（22 个按键），而不是把方向盘/视角也算进去的 24 个控件。


## 17. 2026-12-18 末期：统一设备模型最终改造（P0–P4）

按 [docs/35](35-unified-device-refactor.md) 的 P0–P4 完成最后一轮统一重构，实施/验收/未验边界全部记在 docs/35 §6：

- DeviceHub 成为唯一「当前设备」门面（BLE K3 / USB D4 同一快照+能力）；首页一张当前设备卡；D4 也有「选择方案 / 换游戏」「微调当前键位」「设备设置」。
- 写入统一走 `DeviceHub.writeMapping`：BLE 保留 备份+回读+宏；USB D4 先宏后参数、无回读取而代之写后自动存「D4 · 当前配置」本地副本（同名复用）；预设/编辑器/我的配置/输入测试/设置都收到统一状态上。
- 按型号筛选：推荐配置仅显示适用当前设备（D4 走产品兼容族 3，非 Android 严格行为，见 docs/35 §6.2）；不适用的收进「其他机型方案」；我的配置按 `deviceType` 标适用/不适用；导入提示。
- DevicePage 吸收 USB 幽眼页（`UsbDevicePanel`），删除 `YouyanPage.ets`；旧 `youyan` 路由仍映射 DevicePage。
- **沿途修复的真实阻断**：16 份内置预置缺 `direction/mouse`（type13 校验必失败）→ 重建预置（保留原始控件）+ 同名内置优先；本地副本名不能用半角冒号；USB 单包/宏上限 300→500（Android 1.30.3.3326 一手依据）。
- 真机 D4 实测（2026-12-18）：推荐配置筛选 → 写入成功 → 我的配置出现 D4 当前配置（当前设备徽标）→ 首页「微调当前键位」打开 → 再次发送成功且同名副本更新；能力矩阵自检 16/16。截图：`docs/screenshots/final-1218/`。
