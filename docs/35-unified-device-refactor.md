# 35 · 统一设备模型与交互重构方案（蓝牙 / USB 同一套逻辑）

> 2026-12-18。用户反馈：连接 D4 后找不到「键位微调」入口；整体页面像两个 App（蓝牙一套、USB 一套）；连 D4 时到处还是 K3 的设置。
> 原则：**对用户而言只有“当前设备”，连接方式只是属性**；UI 由「设备能力」决定显示哪些区块，不再由“用哪条 Session”决定。
> 参考：Android 1.30.3.3326 用一个 `HJDevice` 表示所有设备（`deviceType`/`isUsbDevice()`/`isK5K6K7()`…），`DeviceInfoActivity` 在同一页面按能力显隐区块；`DragViewActivity`/`DragViewConfigContainer` 对 USB/蓝牙走同一编辑器与同一套配置；`HjDevTestActivity` 对 259(D4) 也用键鼠测试 Fragment。iOS 则仅 K5/MFi 通道，只作字段参考。

## 0. 现状为什么割裂（证据）

| 现象 | 根因（代码） |
|---|---|
| 首页已连 D4，仍有「连接设备／扫描附近的设备」的 K3 卡片 | 首页 = `connectedCard()`(只看 `HjSession`) + 顶部 `usbDeviceCard()`(只看 `YouyanSnapshot`) 两块并列，没有“当前设备”这一个对象 |
| D4 连上后首页没有「选择方案 / 换游戏」「微调当前键位」 | 这两个按钮只写在 `connectedCard()`（BLE 的 `this.snap.connected` 分支）里，USB 卡只有「打开 USB 设置」 |
| 预设详情点「微调键位」能进编辑器，但保存/写入还是按蓝牙走；D4 没有真正写进去的路径 | `EditorPage` 的写入/备份/回读全是 `HjSession` 的 BLE 通道（`writeDeviceConfig`/`readDeviceMap` 0x2103…）；`PresetPage.doApply` 同样只调用 `HjSession.writeDeviceConfig` |
| D4 的压枪/工作间隔/写入映射 在单独的「USB 幽眼」页，K3 的同类设置又在「设备」页 | `YouyanPage` 是独立路由和独立信息架构；`DevicePage` 是 BLE 专属（键位槽、触摸板、连接参数、固件…） |
| 有些 K3 专属项在 D4 连接时仍然出现，而 D4 真正能调的项又找不到 | 页面用 `snap.connected`/`DeviceCapability`（BLE 型号 type 1–8）判断，没有把 USB 的 `deviceType`（259/387/388/389）与能力并进同一个 capability |
| 输入测试已同时认两条会话（上一轮刚补） | 是打补丁式：`InputPage` 自己同时订阅两个 session |

结论：不是再修几个 if，而是**在会话层之上加一个统一「当前设备」门面**，所有页面只和它打交道。

## 1. 目标架构

```
HjSession (BLE)  ─┐
                  ├── DeviceHub（唯一“当前设备”状态 + 能力 + 操作）
YouyanSession(USB)┘        │
                            ├─ DeviceCapabilities（能力：能否回读/备份、槽位、压枪…）
                            ├─ DeviceOperations（统一写映射/写宏/读回/压枪/工作间隔…）
                            └─ listeners → 首页/设备/预设/编辑/输入/设置 全部只订阅它
```

新的 `common/DeviceHub.ets`（无 UI 依赖，可测）：

```ts
enum LinkKind { BLE, USB }
class ActiveDeviceSnapshot {
  connected; kind; name; model; type;            // BLE type 1–8；USB 259/387/388/389
  capability: ActiveCapabilities; fw; rssi; battery;
}
class ActiveCapabilities {
  canEditMapping; canReadback; canBackup; slots: 1|2;
  hasGun; hasIntervals; hasFlashLog; hasInputTest; hasHidSwitch;
}
// 操作（返回统一结果，带 verified/backup 等语义）
writeMapping(cfg, opts): Promise<DeviceWriteResult>   // BLE→HjSession.writeDeviceConfig；D4→YouyanProtocol.encodeParams + YouyanSession.writeParams + 宏
readMapping(slot): Promise<Uint8Array|null>            // 仅 BLE；USB 返回 null（能力里 canReadback=false）
writeGun / intervals / logs …                          // 各自适配
```

- **BLE 适配器**：沿用现有 `HjSession.writeDeviceConfig` 的「写前备份 + 0x2102 + 回读比对 + 宏」语义，不改协议。
- **USB 适配器（D4 259）**：`EditCodec.toXy` → 用 D4 画像（deviceType=259、固件取 `YouyanSnapshot.fw`）→ `YouyanProtocol.encodeParams`；宏用 `MacroStore.plansForWrite(..., 10 槽/300B)`；**先宏（1,18）后参数（1,16）**（Android zo.java 顺序）。**不备份、不回读、无 ACK**——统一结果里 `verified:false`，UI 文案自动换成“USB 无回读，写后请进游戏验证”。
- **K5/K6/NewK5（387/388/389）**：G1 的 240/241 新编码未移植前，`writeMapping` 在 `DeviceHub` 层就被能力门禁拦下并给出原因（不是各页面散落的 if）。
- **切换设备**：同一时刻只有一个 active；连接 BLE 时若 USB 仍连着 → 提示/保留 USB 可切换；切换面板列出蓝牙设备 + USB 设备 + 扫描，选中哪条就激活哪条。

## 2. 页面信息架构（统一后）

1. **首页**：只有一张「当前设备」卡。
   - 已连接：原版型号图 + 名称 + 连接方式 chip（蓝牙 / USB）+ 状态 + 信号（BLE）或 USB 标识；当前方案；主按钮「选择方案 / 换游戏」；次操作「微调当前键位」「设备设置」；底部「切换设备」「断开」。
   - 未连接：一个连接卡：扫描附近的蓝牙设备（BLE）／已检测到 USB 幽眼时出现「连接 USB 幽眼」；「重连上次设备」；「切换设备」→ 底部面板（蓝牙行 + USB 行 + 扫描）。
   - 删除重复的 `connectedCard()`/`usbDeviceCard()` 双卡并存。
2. **设备（DevicePage，统一）**：区块按 capability 显示——
   - 基本信息：型号、连接方式（蓝牙/USB）、固件、序列号、RSSI/USB 设备信息；
   - 压枪 / 辅助射击：D4=4 档力度（现在在 YouyanPage）；BLE 的按型号压枪保留；
   - 设备设置：USB=D4 工作间隔/回中延迟/（K5/K6 的特有项）、BLE=键位槽/触摸板/连接参数；
   - 日志：flash log（只有 isK5K6K7，D4 隐藏）；诊断入口；
   - 删去在 USB 下无意义的 K3 区块（键位槽、触摸板、HID 切换等），不做假灰按钮。
3. **预设 / 我的配置**：写入 & 微调都走 DeviceHub；D4 连接时也能从预设详情「写入键盘」「微调键位」并把编辑结果写回 D4；无回读能力的设备在确认文案里说明。
4. **编辑器**：`保存 / 更多 → 保存到键盘` 走 DeviceHub；USB D4 写入用上面的 USB 适配器（无备份、无回读）；BLE 保留备份/回读。**首页 USB 设备卡也提供「微调当前键位」**（当前 D4 只能在预设详情里进编辑器）。
5. **输入测试**：已双会话；改为只读 DeviceHub。
6. **「USB 幽眼」独立页**：第一阶段保留路由（旧链接）但入口移入「设备页 → 更多/设备设置」；等功能合并完后删除独立入口。
7. **设置**：`设备型号（手动纠正）` 仅对 BLE 显示（USB 型号已由设备名/协议确定）。

## 3. 分阶段实施与验收

| 阶段 | 内容 | 验收 |
|---|---|---|
| **P0 门面** | 新增 `DeviceHub/ActiveCapabilities`，BLE/USB 两个适配器；不改 UI | 构建通过；能力矩阵单测（BLE K3 / D4 / K5） |
| **P1 首页统一** | 一张当前设备卡（已连接/未连接）+ 切换设备面板统一；D4 也能「选择方案」「微调当前键位」 | 真机：D4 连接下的首页不再出现「连接设备／扫描附近的设备」第二套；功能入口和 BLE K3 一致（除能力不同的项） |
| **P2 写入统一（键位微调闭环）** | EditorPage/PresetPage 的写设备走 DeviceHub → D4 走 USB 写映射；保存成功后状态为「已发送（USB 无回读）」 | 真机：D4 连接→ 预设 微调 → 编辑器改键 → 保存到键盘 → 主机端看到 1,16 发送；不假称“校验一致” |
| **P3 设备页合并** | DevicePage 吸收 YouyanPage（压枪、间隔、回中、日志等）按能力显示；移掉独立 USB 页入口 | 真机：D4 的压枪四档/间隔/写入映射在设备页都能操作；K3 页面不受影响 |
| **P4 收尾** | 输入测试改走 DeviceHub；Settings 的 K3-only 项隐藏；清旧路由/文案；docs/README 更新；回归构建、lint、自检 | build/lint 0 error、真机走查（D4 + K3 若在） |

风险 / 注意：
- **不能破坏已验证的 K3 写入链路**（写前备份、生成校验、A/M 槽位）；DeviceHub 的 BLE 适配器必须逐字节沿用 `HjSession.writeDeviceConfig`。
- **D4 无回读**：能力模型里必须显式表达 `canReadback=false`，页面文案/确认同意动态改写；不能用 BLE 的“校验一致”文案。
- **K5/K6 写映射仍被 G1 阻断**（本轮前已 gate），DeviceHub 的 `writeMapping` 能力层保留同样的拒绝。
- 退出编辑器/输入页的配置模式恢复：BLE 的 setConnectType(0) 与 USB 的 ReportMode(0) 由适配器统一发。
- 不动协议编解码；只移动“状态/入口/写入路由”。

## 4. 立即可做的第一步（P1 的最小切口）

1. 在 `Index` 里：`usbConnected` 时不再渲染 BLE connectCard；改为复用同一张「已连接设备卡」（USB 数据源）。
2. 给 USB 设备卡加「选择方案 / 换游戏」「微调当前键位」两个操作（微调暂时进入编辑器查看，写入等 P2 接通）。
3. 「切换设备」面板里蓝牙/USB 二选一，连接另一端前提示需要断开当前设备。

后续按表推进 P2（这是用户最缺的“键位微调 + 写入”闭环），再 P3 合并设置。

## 5. 追加需求（用户 2026-12-18 补充）

### 5.1 配置要跟着型号走

现象：连着 D4 时，推荐配置 / 我的配置仍按“全局库”全量显示，看起来都是给 K3 的：

- `PresetPage` 从不按当前连接的型号过滤/标注；`listCard` 的 16 份内置预置 `device=3`（适用 `Kmax / Kmax2 / D3 / D4` 家族），在线目录、导入 .d、`我的配置` 也不做适用性提示；
- `我的配置` 里那条「默认数据(1)」是之前 K3 时代建立的（device 6 的布局），D4 连接时仍然显示「写入」按钮，键位坐标其实不适用于 D4；
- `PresetPage.loadIntoEditor` / 写入只看 `HjSession`，更谈不上“按当前设备选择可用配置”。

**计划**：

1. `DeviceHub` 提供 `presetFamily`（当前设备对应的 .d 机型段）：BLE→`HjDeviceName.toModel(type)`（1–8）；USB 259→按 Android 源码核实（暂按 `Kmax/D3/D4` 同族 3 处理，需在一手源码里确认），K5/K6→另行归类。
2. **推荐配置列表默认只显示当前设备可用的**；不适用的收进可展开的「其他机型」组（标“不适用于当前 D4”）。未连接时显示全部并注明“连接设备后可按型号筛选”。
3. **我的配置**：保存时记 `deviceFamily/deviceType`；列表按当前设备过滤/标注（不适用的不显示「写入」改为禁用+“K3 专用”）；`添加到我的配置` 时把来源 device 落进去（现在 EditMapping.deviceType 有，但列表未用）。
4. **导入 .d / JSON**：按 `device` 字段提示“这是 K3（6）的配置，当前设备 D4 不适用/可能错位”；仍允许导入查看/编辑，编辑后写回时更新为当前 deviceType。
5. 预设详情的「适用机型」继续显示 deviceLabel；对 259 要映射成 D4，而不是显示“其他机型”。
6. 参考 Android：同一个 `HJDevice` 的型号/能力决定配置列表与可编辑项，不出现“蓝牙配置/ USB 配置”两套预设。

### 5.2 D4 没有回读 → 写入成功后本地自动存一份，方便微调

D4 USB 协议无回读（1,16 只写、无 ACK）。目前「写入幽眼」把本地存档写进 D4 后什么都没留下——想再改只能重新从预设开始。计划：

1. `DeviceHub.writeMapping()` 成功后，对 **canReadback=false** 的设备自动 `EditStore.save` 一份“当前设备配置（本地副本）”，名字如 `D4 · 当前配置 · 12-18 13:02`，`deviceType=259`；后续“微调当前键位”优先载入这份本地副本。
2. 同一份副本在每次“保存到键盘 / 写入幽眼”成功后同步更新（不重复新增），成为该设备的“本地镜像”；`我的配置` 中以「当前设备」徽标标出。
3. 编辑器「保存到键盘」（USB）成功后，提示明确写 “已发送（USB 无回读，已保存本地副本，下次可微调）”，不能再显示 BLE 的“校验一致”。
4. 首页/设备页给“D4 微调当前键位”直接用这份本地副本进 EditorPage（若没有则引导从推荐配置/我的配置选择）。
5. BLE K3 仍以回读比对为准（`canReadback=true`，写后 readback 校验一致后再刷新 clean 基线），不改变既有流程。
6. 这一条也顺带解决“D4 键位微调闭环”：写入 → 存本地副本 → 可再次编辑 → 再写入。

**验收（真机 D4）**：连接 D4 → 推荐配置只显示适配 D4 的（device 3 族）→ 写入 → 「我的配置」出现 `D4 · 当前配置` 本地副本 → 首页「微调当前键位」打开该副本 → 改键 → 保存到键盘 → 再次写成功且本地副本更新。

---

## 6. 2026-12-18 本轮落地记录（P0–P4 已实现）

> 本节是本轮（2026-12-18 13:00–14:10）的实现与验收记录；上面的 §1–§5 是改造前的方案原文，保留不改。

### 6.0 一句话结论

已按 P0→P4 完成：**DeviceHub 成为唯一“当前设备”门面**（BLE K3 与 USB D4 同一套状态/能力/操作）；
首页只剩一张当前设备卡；预设与编辑器写入统一走 `DeviceHub.writeMapping`；D4 走 USB 无回读写入 +
自动本地副本 + 可再次微调闭环；DevicePage 吸收 USB 幽眼设置；InputPage / Settings / 编辑器菜单
不再出现两套逻辑。**真机 D4 已走通「推荐配置 → 写入 → 我的配置出现 D4 当前配置 → 首页微调当前键位 →
打开本地副本 → 保存到键盘 → 再次发送成功且同名副本更新」**（证据见 §6.6）。

### 6.1 P0 统一门面（新增 `entry/src/main/ets/common/DeviceHub.ets`）

- `LinkKind` / `ActiveDeviceSnapshot` / `ActiveCapabilities` / `DeviceListener` / `DeviceWriteOptions` /
  `DeviceWriteResult` / `DeviceCompat`。
- `DeviceHub.get().init()` 在 `EntryAbility.onCreate` 调一次；只在这里 `addListener` HjSession 与
  YouyanSession。Index / DevicePage / PresetPage / EditorPage / InputPage / SettingsPage 全部改为
  只 `DeviceHub.addListener(DeviceListener)`（`grep` 无页面直接 `addListener` 旧会话）。
- 能力矩阵（`ActiveCapabilities`，单元自检 16/16，见 §6.7）：
  - BLE：`canReadback/canBackup=true`、`slots=2`、`hasHidSwitch/hasKeymapSlot/hasRecoil/hasPadType` 按
    `DeviceCapability`；`presetFamily=capability.type`。
  - USB D4：`canReadback/canBackup=false`、`slots=1`、`hasGun/hasIntervals=true`、`hasFlashLog=false`、
    `canEditMapping=true`、`presetFamily=3`（见 §6.2 的一手核实）。
  - USB K5：`canEditMapping=false` + `mappingBlockReason` 非空（G1 240/241 未移植仍拒绝）。
  - `supportsPad`（输入测试触摸板区）USB=false / BLE=按 capability。
- 双连接 active：新连接会更新 preferred（编辑/测试中 `configModeRequired` 不自动抢）；`switchActive(kind)`
  为异步，切换时旧设备 HID/ReportMode(0)、新 active CONFIG/ReportMode(1)，`HjSession` 的
  `configModeRequired` 只在 active=BLE 时置位，避免 USB 编辑时给另一台 BLE 发 CONFIG。
- 写锁 + 目标快照：`writeMapping` 入口 `writing` 互斥；先固化 `ActiveDeviceSnapshot`，跨 await 的
  `profileForWrite / validateMapping / saveLocalMirror` 都用这份快照；写入后 `sameTarget()` 变化则不落副本
  并明示。
- `writeMapping` 返回统一 `DeviceWriteResult`：`ok / verified / mappingWritten / message / diff / macroCount /
  localCopyName / localCopySaved`。页面不再自己判断「蓝牙 or USB」。
- 独立自检 `common/DeviceHubSelfTest.ets` 已接入 DiagnosePage「统一设备能力矩阵自检」：**16/16 通过**。

### 6.2 一条必须写明的一手核实：D4 的 presetFamily=3 不是 Android 的严格行为

- Android 1.30.3.3326：AOA D4 的 `HJDevice` 构造器固定 **deviceType=259**（`HJDevice.java:65`，由
  `z1/afv.java:36/39` `new HJDevice(this)` 得到）；配置列表在 `z1/acx.java:37 / :45` 是
  `paramsFileBean.device == e.getDeviceType()` **整数严格相等**，没有族映射。蓝牙名 `HJ D4` 才会被
  `hjdevice/a.java:81` 识别为 3，那只用于蓝牙构造器（`HJDevice.java:81`）。
- 因此 Android 的严格行为是：D4(USB 259) 不会匹配 `device=3` 的 16 份内置推荐。**docs/35 §5.1 的
  「暂按 Kmax/D3/D4 同族 3」是产品兼容取舍，不是 Android 源码事实**，本轮继续采用 3 族是为了让
  D4 真正能用上 16 份内置推荐（否则推荐列表对 D4 为空）。
- 已在代码 `DeviceCompat.PRESET_FAMILY_D4` 的注释与自检名称（“产品兼容族，非 Android 严格行为”）
  标明；实际效果以真机 D4 写入 16:9 推荐成功为准（见 §6.6）。**键位仍可能需要按当前屏幕比例微调**：
  D4 与 16:9 推荐的比例不匹配时，确认框会明确警告（实测本机 19.5:9）。

### 6.3 P1 首页统一

- 删除首页 `usbDeviceCard` / BLE `connectedCard` 二选一的双卡；改为 `homeList()` 只有
  `hubSnap.connected` 一个分支：一张 `connectedCard`。
  - 原版型号图（`deviceModelImage(hubSnap.type, modelLabel)`，D4 显示原版 D4 图）+ 名称 + `USB`/`蓝牙`
    连接方式 chip + 已连接 + 固件（`D4 · 固件 8.9.256`）+ RSSI（仅蓝牙）。
  - 主按钮「选择方案 / 换游戏」；次按钮「微调当前键位」「设备设置」；底部「切换设备」「断开连接」。
  - 未连接：若 `hubSnap.usbDetected` → 「D4 已检测到」+ 主按钮「连接 USB 幽眼」+ 次按钮「改连蓝牙设备」；
    否则走原来的蓝牙扫描/重连卡。不再出现“已连 D4 还显示连接设备/扫描附近设备”的第二套。
- 首页 `微调当前键位` 对 USB：`DeviceHub.localMirrorName()` → 把 `editor.pendingSavedName` 放进
  AppStorage → 进 EditorPage；无副本时弹出引导（去选择方案）。
- `DeviceSwitcherSheet` 新增 `usbConnecting` / `activeKind`：已连设备显示「当前设备」；已连的另一个可
  「设备设置」并先 `switchActive`；已检测到 USB 直接「连接 USB 幽眼」；无配件时「重新检测 USB」。
- 用户从 USB 切换到 BLE（或反向）时若另一端已连接，会先弹确认（不强行断蓝牙，可随时切回）；扫描结果
  点「连接」也会先确认会切换当前设备。
- 真机截图：`docs/shots/ui-redesign/final-1218/01-home-d4-detected.png`、
  `02-home-d4-connected.png`、`11-switcher-usb.png`。

### 6.4 P2 写入统一 / 按型号筛选 / D4 本地副本闭环

- **EditorPage**：`confirmWrite / doWrite` 改走 `DeviceHub.writeMapping`；删除原 BLE 专用
  writeDeviceMacros/writeIssues/syncDeviceProfile 死代码。UI 分支：
  - BLE 仍问「配置 1 / 配置 2」；USB 只显示「发送到 D4 (USB)」一个确认，明确“USB 无回读（无 ACK）/
    发送成功≠生效 / 自动存本地副本”。
  - `EditorToolbar` 新增 `usbMode`：USB 时菜单只有「发送到 USB 幽眼（无回读，写后自动存本地副本）」，
    不再出现配置 2 / Win+Alt+2。
  - `LoadDataPanel` 新增 `canReadDevice`：USB 时隐藏「从键盘读取（A/M）」两组（没有回读命令），改为提示。
  - USB 写成功不再弹 K3 的「保存到键盘成功 / 系统蓝牙配对 HID」指南（那是蓝牙场景）。
- **PresetPage**：`doApply` 走 `hub.writeMapping`；USB 确认框为「发送到 USB 幽眼」；成功后刷新
  「我的配置」。`syncDeviceProfile` 用 `hub.profileForWrite`。
- **按型号筛选**（§5.1）：
  - `DeviceCompat.mappingFamily(259)=3`；`ActiveCapabilities.presetFamily/label`；
  - 推荐配置按 `isMappingApplicable` 分组：适用显示在上，其余进可展开「其他机型方案（N）」；未连接时
    显示全部并提示「连接设备后可按型号筛选」；顶部显示「已按当前设备 D4 筛选：16 个适用」。
  - 「我的配置」：`EditedMappingMeta` 新增 `deviceType`（`EditStore.list()` 从 `EditMapping.deviceType`
    填入，旧档也兼容）；不适用条目的写入键禁用并显示「不适用 / 不适用于当前 D4」；本地副本有
    「当前设备」徽标；详情面板同样禁用并给出 `DeviceCompat.mismatchText`。
  - 导入 .d/JSON 的 `importResult` 和预设详情 `metaLine` 下方都会按 `device` 字段显示不适用提示；
    仍可导入查看。
  - `deviceLabel(259)` 显示 `D4`（不是“其他机型”）；`presetFamilyLabel` 3 显示 `Kmax / D3 / D4`。
  - 写入/添加我的配置后 `mapping.deviceType` 会校正为当前设备（259）；`fromPresetText` 的设备号合法
    范围只到 8，Editor 在载入预置/恢复默认/写成功后把 `deviceType` 校正为 hub 的类型（否则「我的配置」
    的适用性会错判）。
- **D4 无回读 → 自动本地副本**（§5.2）：
  - `writeMappingUsb` 成功后 `saveLocalMirror(profiled, snap)` 写 `EditStore.save`：
    `title = 名字`，`desc='写入后自动保存的当前设备配置，可在「我的配置」里继续微调'`，`deviceType=259`，
    `firmware=8.9.256`，`strategyCode=3`，`slot=A`。
  - 名字格式：`D4 · 当前配置 · 12-18 13-51`（**时间用 `-` 不用 `:`，因为 `EditStore.nameError` 明确
    拒绝半角冒号**，docs 原文示例 `13:02` 不能直接用）；首次生成后按 `deviceType + USB 序列号` 存入
    `SettingsStore` 的 `device_mirror_name_<key>`，后续每次写入复用同名覆盖（不新增）。序列号可读时用
    `259_<serial>`，同型号两台 D4 不会互相覆盖；序列号读不到才退回按型号共用。
  - 读回：`EditStore.list()` 给出 `deviceType`；`hub.localMirrorName()` 只返回存在文件的当前 USB 副本。
    EditorPage 新 `consumePendingSaved()` 消费 `editor.pendingSavedName`（aboutToAppear 与 onShown 都调）。
  - 真机：写入后 `mappings/` 只多出 `D4 · 当前配置 · 12-18 13-51.json`；第二次从编辑器的
    「发送到 USB 幽眼」成功后同一文件 13:51→13:53 更新（未新增第二份）；`deviceType=259`、固件 8.9.256。
- **USB 单包/单宏上限**：`z1/yv.java:104` 用 `aaj(500)`（K6K7=1000）、`z1/yx.java:41` 宏 `aaj(500)`；
  旧 `USB_PAYLOAD_MAX/USB_MACRO_BYTES_MAX=300` 会误拦合法大包（docs/34 §14 S7 记待核），本轮改 **500**，
  自检有断言覆盖。

### 6.5 P3 设备页合并 + P4 收尾

- `DevicePage.build()` 顶层 `hubSnap.isUsb()` 分支：USB 显示 `usbDeviceCard()`（D4 图/型号/固件/升级器/
  序列号/USB 标识(专业模式)/刷新设置/断开连接/选择方案/微调当前键位）+ 新增 `view/UsbDevicePanel.ets`
  （USB 设置、压枪四档/D4、K5 逐档、工作间隔与回中、K5 音频/随机/朝向/麦克风、flash log、写入映射
  列表），全部订阅 DeviceHub；BLE 原分支保留。
- **删除 `pages/YouyanPage.ets`**（-888 行）；`RouteName.YOUYAN` 旧路由仍保留在 `destBuilder` 但映射到
  `DevicePage()`（旧链接兼容）。Index 的 `openUsbSettings`、`DeviceSwitcherSheet` 的 USB 设置入口全部
  指向 `RouteName.DEVICE`；`StoreKey.YOUYAN_PAGE_ACTIVE` 与对应双重轮询判断已删（USB 页面不再单独轮询，
  Home 的 2s 配件轮询统一负责）。
- DevicePage 内旧 19 处 HjSession 调用改为 `this.hub.*` 透传（`refreshInfo/writeRecoilConfig/writeKeymap/
  setPadType/requestKeymap/setConnectType/...`），页面不再直接持有 HjSession。
- **InputPage**：删掉 `youyanListener` 与直接 `HjSession` 订阅，只 `hub.addListener`；`onEvent` /
  `onInputRow` 统一走 hub（USB 1,1 输入由 hub 合成同格式 InputRow）。`usbActive()` 改走 `hubSnap.isUsb()`
  （不再无条件 `youyan.connected`，两设备同时在线时 active 正确）；`activeName/activeType/supportsPad/
  isGamepadLayout` 读 hubSnap；关于配置模式改 `hub.enterConfigMode()/leaveConfigMode()`。
  `runDemo()` 在 USB active 下返回 -1 并提示仅蓝牙。
- **SettingsPage**：新增 hub 订阅；USB active 时隐藏「自动重连 / 后台保活」和「设备型号手动纠正」
  （BLE-only），「K3 激活说明」不再被 USB 的 `deviceName` 误触发；`deviceName` 从 hub 快照来，`D4`
  走教程 tid 1227。另 AboutPage/设置的专业模式改 `DeviceHub.setDeveloperMode`（同步 USB 会话）。
- `EntryAbility.onForeground/onBackground` 改调 `DeviceHub.onAppForeground/onAppBackground`（BLE 原逻辑 +
  USB ReportMode 恢复/退出）；`hub.enterConfigMode()` = BLE connectType=1 / USB ReportMode(1)。
- 真机：输入测试页头 D4/USB/已连接；hilog 见进入时 `AOA 发送 11 字节`（ReportMode=1）、退出时再 11 字节
  （ReportMode=0）；设备页 USB 分支；设置页 USB 下 BLE-only 项隐藏；切换面板「当前设备」标在 USB。
- 截图：`04-device-usb-top.png`、`05-device-usb-settings.png`、`06-preset-filter.png`、
  `07-preset-write-confirm.png`、`08-preset-mine-afterwrite.png`、`09-editor-usb-menu.png`、
  `10-editor-usb-confirm.png`、`12-input-usb.png`、`13-settings-usb.png`。

### 6.6 沿途发现并修复的两个真实阻断（不在原计划里）

1. **16 份内置预置 JSON 丢了 direction / mouse / motions → 「推荐配置 → 写入」必失败**
   - 现状：`tools/build-catalog.py` 的 `compact_keys(obj)` 只写 `keys`；`presets/*.json` 与
     `catalog/presets/*.json` 都没有 `mouse`/`direction`。写入前 `EditCodec.validate` 报
     「存在吃鸡视角控件（type13）但没有 mouse 控件：原版该类型依赖鼠标动作（docs/03 §3.1）」。
     （复现：真机点击推荐配置「写入」→ toast 即此句；此前 51/55 自检都不会覆盖预置验证链路。）
   - 修复：`build-catalog.py` 增加 `compact_non_key_controls()`（原样保留 `direction` / `mouse` /
     `motions`，其余元数据不变），用 `python3 tools/build-catalog.py --date 2026-12-16` 重建
     16 份 rawfile 与 catalog 副本（`presetsHash` 变 `5d8f4b9f…`，gamesHash 不变）。
   - 同时 `PresetPage.mergeMetas` 改为**同名以内置为准、在线只补新预设**：旧在线缓存里的同 16 份
     keys-only 预置会覆盖新内置，导致修复无法生效；内置随 App 版本发布、包含完整原始控件，必须
     能盖住过期的同名在线缓存。真机 16 份「在线」标签消失、改用内置后写入通过。
   - 修复后真机：确认框出现（含 16:9 与 19.5:9 比例不匹配的提醒）→「覆盖并发送」→ hilog
     `AOA 发送 236 字节`、`hub USB 写映射 226 字节，宏 0 个，本地副本 D4 · 当前配置 · 12-18 13-51`。
2. **本地副本名若照 docs 原文用 `13:02` 会被 `EditStore.nameError` 判非法（半角冒号）** → 实际用
   `12-18 13-51`（`-` 分隔）。自检有「含半角冒号非法」防回归断言。

### 6.7 验证（2026-12-18）

> 截图全部位于 `docs/shots/ui-redesign/final-1218/`（01–16；14 为能力矩阵自检 16/16，15/16 为编辑器发送后与载入本地副本）。

- **构建**：`devecocli build` → BUILD SUCCESSFUL（无签名构建也成功；真机安装使用 `devecocli signature
  generate --product default` 临时签名，收尾已回滚 `build-profile.json5`，不入库）。
- **lint**：`devecocli check lint` → **0 Error / 16 Warning / 0 Suggestion**（全部是必要的
  `@Component` 性能提示；新增 UsbNumField 已附“必须 @Component+@Prop 否则回读不刷新”的注释，
  与 docs/34 §13 同因）。`devecocli check arkts` → **0 error** / 权限声明型 warning（与上轮同性质）。
- **自检**：DiagnosePage「统一设备能力矩阵自检」**16/16 通过**（BLE K3 / USB D4 / USB K5
  能力矩阵、兼容族、副本名合法/含冒号非法、USB 上限 500）；原有幽眼 USB 55/55、协议 105/105 等照旧。
- **真机 D4（USB AOA，Pura 80 Pro+，无线 hdc，2026-12-18 13:38–14:01）**：
  1. 首页显示「D4 已检测到」→ 点「连接 USB 幽眼」→ 统一当前设备卡（D4/USB/已连接/固件 8.9.256）。
  2. 「设备设置」→ USB 分支：D4 图、固件 8.9.256、升级器 287、序列号、压枪四档（读 18/19/30/7）、
     工作间隔 7/10、写入映射列表；无 flash log / 音频 / 配置 2 等 K3-only 项。
  3. 「选择方案 / 换游戏」→ 推荐配置顶部「已按当前设备 D4 筛选：16 个适用」（全部 device3）。
  4. 点「官方预设」写入 → USB 确认（无回读文案 + 比例不匹配提醒）→ 覆盖并发送 → 成功 toast 含
     「USB 无回读…已保存本地副本」；hilog `AOA 发送 236 字节` + 本地 `mappings/D4 · 当前配置 · 12-18 13-51.json`
     （deviceType=259、firmware 8.9.256、strategyCode=3、23 控件含方向盘/鼠标）。
  5. 「我的配置」出现该副本 +「当前设备」徽标；「默认数据(1)」仍显示。
  6. 首页「微调当前键位」→ Editor 状态「已加载存档：D4 · 当前配置 · 12-18 13-51（23 控件 / 含方向盘 /
     含鼠标）」；「保存 / 更多」菜单 USB 只有「发送到 USB 幽眼（无回读，写后自动存本地副本）」。
  7. 编辑器再发送 → 确认「发送到 D4 (USB)」→ 成功；hilog 13:53:55 再 `AOA 发送 236 字节`；
     同一副本文件 mtime 13:51→13:53（仍只有一份），无重复新增。
  8. 「按键测试」：页头 D4 / USB 直连 / 键盘+鼠标 / 已连接；进入 hilog `AOA 发送 11 字节`
     （ReportMode=1），返回 `AOA 发送 11 字节`（ReportMode=0）且日志写「退出设备测试：设备恢复普通模式」。
  9. 「切换设备」面板：蓝牙未连接可扫描、USB D4 标「当前设备」；设置页 USB 下 BLE-only 区块已隐藏。
  10. 诊断页「统一设备能力矩阵自检 16/16」。
- **未验证/边界（如实）**：
  - 本轮无 K3 蓝牙真机可连，**未重走 BLE 真机写入**；BLE 写入代码路径来自原逻辑迁移（逐条对照：
    备份 A 失败取消 / M 失败说明继续、回读 diff、宏顺序 0x2100 按 plans）；须在下一次 K3 真机可用时
    回归 A/M 写入 + 回读一致 + 宏写入。
  - 本轮真机写入的预置无宏（宏 0 个）→ **USB 宏路径未真机实发**（代码与 Android zo.java 先宏后参数一致，
    宏上限 500 读过源码）。K5/K6 映射仍被能力门禁阻止，未碰。
  - 真机 16:9 推荐写进 19.5:9 屏后，游戏内实际键位是否合用未验（确认框已警告比例不匹配）。
  - 预置修复后没有验证“在线新预设（不同名）”是否仍能追加（mergeMetas 只保留新名字的 online；代码审阅可证）。
- **本轮文件清单**：新增 `common/DeviceHub.ets`、`common/DeviceHubSelfTest.ets`、
  `view/UsbDevicePanel.ets`；删除 `pages/YouyanPage.ets`；改 `Index/DevicePage/PresetPage/EditorPage/
  InputPage/SettingsPage/DiagnosePage/AboutPage/EntryAbility/DeviceSwitcherSheet/EditorToolbar/
  EditorOverlays/YouyanProtocol/EditStore/SettingsStore/AppConst`、`tools/build-catalog.py` 与
  16×2 预置 JSON + `catalog/index.json`。

### 6.8 独立只读复核与处理（codex-verify，2026-12-18 14:15）

独立子代理读 `git diff` + 新旧代码后给出「有阻断，不建议直接提交」的结论（它当时看到临时签名 `build-profile.json5`
带 signingConfig 是本轮唯一阻断，收尾已回滚不入库）。其余按严重度处理：

| 复核发现 | 处理 |
|---|---|
| `addToMyConfigs()` 经 `syncDeviceProfile` 把来源 device=3/6 的预置写成当前 `deviceType=259`，会误判 D4 适用 | **已修**：`addToMyConfigs` 在保存前把 `mapping.deviceType = preset.device`（来源机型段）；真正写入时仍由 DeviceHub 的 `profileForWrite` 按当前设备覆盖 |
| 「其他机型方案」详情的「写入键盘（推荐）」一直可点，D4 可能误覆盖 | **已修**：`detailApplicable()`（`DeviceCompat.isMappingApplicable(detailDevice, hubSnap)`）不通过时写入键禁用并显示「不适用于当前设备」，`askApplyDetail` 再兜底；仍可查看/微调（与 §5.1 第 4 条“导入仍允许查看/编辑”一致） |
| 编辑/测试中 active 因拔出/断连自动切换，没重新下发 CONFIG/ReportMode | **已修**：onBleState/onUsbState 捕获切换前 active，`reconcileConfigModeAfterSwitch()` 旧设备 HID/0、新 active CONFIG/1，并重同步 HjSession 的 configModeRequired（只在 active=BLE 时置位）；`switchActive` 共用该路径 |
| USB 固件未读回时沿用映射默认 8.5.884（D4 应为 8.9.256） | **已修**：`writeBlockedReasonFor` 在 USB fw 未读到（major<0）时拦截写入并提示稍候/刷新设置；实际 8.9.256 正常写（真机 14:29 复测仍成功） |
| 宏 1,18 已发后 1,16 失败，只报“发送映射失败” | **已修**：`result.macroCount` 保留已发数量；文案明确「映射参数发送失败…已先发送 N 个宏，可能处于新宏+旧映射半状态，请重新发送整份」 |
| USB 编辑器仍有 K3 专属帮助、关闭确认写「配置 1 / Win+Alt+1」、引导卡也提配置 1 | **已修**：EditorToolbar 的 `usbMode` 下不显示「使用帮助」菜单；requestClose 文案/按钮改「发送并关闭」；EditorGuideCard 加 `usbMode` 改「发送到 USB 幽眼」 |
| DeviceHub 常量未标明产品兼容族、写锁未挡 switch/disconnect、Settings 重置绕过 hub | **已修**：DeviceCompat 注释补齐 Android 严格比较依据；`switchActive`/`disconnect*` 在 `writing` 时拒绝并 warn；Settings 重置改 `DeviceHub.get().setConfigModeRequired(false)` |
| mergeMetas 永久内置优先会屏蔽同名在线更新（安全换新鲜度的取舍） | **保留并明示**：本轮 16 份内置为完整原始控件，旧在线缓存 keys-only 会覆盖并破坏写入；同名以内置为准，在线只补新预置（若以后要恢复在线覆盖，应先校验 `direction/mouse` 完整性再合并）。 |
| 逐 await 校验连接代际、防止 BLE 断开重连到另一台串写 | 未做完整代际校验（`sameTarget` 只保护副本保存）；本轮以 `writing` 互斥 + 禁止写中切换/断开 + 写前快照固化兜住最常见路径。真机/下轮如需可再加 `connectionSeq` 绑定。**未验** |

复核确认已核对通过：BLE 主链路（A 失败取消/M 失败说明继续、回读比对、宏顺序、A/M header）、
USB 先宏后参数/无回读/本地副本、同序列号复用同文件、主流程无直接订阅旧会话、K3-only 入口裁剪。
真机复核后的最终构建（14:29）再次走「推荐配置 → 写入」，hilog：`hub USB 写映射 226 字节，宏 0 个，本地副本 D4 · 当前配置 · 12-18 13-51`（同名复用不新增）。

> 后续改动：2026-12-18 末期按用户反馈把「选方案 / 换游戏」重构为**游戏优先的两级 IA**（一级游戏卡片 →
> 二级官方预设 + 该游戏的我的配置；官方预设只读，复制后微调；我的配置按游戏归属；对齐截图跟游戏走），
> 详见 [docs/36](36-game-first-preset-ia.md)。本文 §6 的 DeviceHub / 写入链路保持有效，未被该 IA 改动覆盖。
