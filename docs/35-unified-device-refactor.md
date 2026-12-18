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
