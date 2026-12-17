# 17 · Issue #1–#17 修复轮报告（2026-12-15）

> **历史快照**：本文的自检/构建数字是第一轮当时的值；后续轮次见 [docs/23](23-fifth-round-report.md)（第五轮）与 [docs/25](25-round6-audit-fixes.md)（第六轮），当前值以 docs/25 §5 为准。

> **一句话结论**：`#1`–`#12`、`#14`–`#16` 已按安卓一手源码修复并补齐回归自检；`#4` 按 Issue 给出的备选修法收口（明确本版不下发宏 + 门禁，不再堵死保存）；`#17` 完成了颜色令牌、公共组件/浮层/纯逻辑表抽取与页面样板收敛，**`EditorPage` 的巨石拆分只完成第一步（3875→3382 行；重构后 3295，独立验收修复补入 87 行）**；2026-12-15 18:00 起在 **HUAWEI Pura 80 Pro+（API 26）真机 + HJ K3（固件 8.5.898 / IC 17）** 上完成首轮真机回归：连接/设备信息、诊断页全部自检、编辑器 dirty 与生命周期、A 空间读回+写回（225B，diff 0）均通过；真机还发现并修复了 3 个静态验收未覆盖的问题（空间预检查误拦截、回读校验把包头偏移 3 计入差异、空间值按 SINT16 误解析），详见 §3.7。V1/Tmax/Xmax 与 2in1 仍无设备可验。独立上下文验收发现的 **1 个阻断（编辑器生命周期晚发 CONFIG/锁横屏）与 1 个严重问题（写入窗口内 dirty 误清）**及若干中低项均已修复，详见 §3.6；其余既有偏差如实记录在 §5。
>
> 基准：修复前 HEAD `6033429`；Android 一手证据 `re/android/jadx/sources/**` + `re/android/apktool/**`；本报告只记录已核实的证据，不把自检/文档当 Java 依据。

---

## 0. 交付状态

| 项 | 结果 |
|---|---|
| `devecocli build` | **成功**（exit 0，无 error/告警输出；产物 `entry/build/default/outputs/default/entry-default-signed.hap`）。**第四轮 #77 勘误**：此句曾与 #46 的 2in1 告警矛盾；第三轮 #46 已移除 2in1 并 clean build 0 Error/0 告警（docs/19 §2）；第四轮未复跑全量 build（Lead 统一构建） |
| `devecocli check lint` | 第一轮 **0 error / 8 warning**；**第四轮现测 0 error / 10 warning**（+ EditorMacroPanel 1 条）（新增 `EditorToolbar` 1 条同类型；`Widgets` 5、`EditorWidgets` 2、`PageContainer` 1，均为 `@Component + @Prop` 刷新/插槽必需） |
| `devecocli check arkts` | **0 error**（58 个文件；21 条 warning 是既有的 `ACCESS_BLUETOOTH`/`KEEP_BACKGROUND_RUNNING` 权限声明提示） |
| 纯模块自检（Node 24 转译源码运行） | 第一轮：`HjSelfTest 100/100`、`Xiaoyao 80/80`、`XyPresetBridgeTest 54/54`、`Macro 55/55`、`Edit 62/62`、`Preset 33/33`；**第四轮现测**：`HjSelfTest 102/102`、`Xiaoyao 90/90`、`XyPresetBridgeTest 54/54`、`Macro 79/79`、`Edit 87/87`、`Preset 34/34` |
| 真机回读夹具 | `docs/shots/realdevice/slot-A-readback-225B.txt`：`decode → encode` 逐字节相等；经 `EditCodec.fromXy → toXy → encode` 在 screenMin=1080/1276/1440 下也逐字节相等 |
| 文档引用门禁 | `python tools/collect-audit-refs.py` → 163 个引用全部命中（需本地 `re/`） |
| 独立验收 | 两位独立上下文验收人（协议/编解码/传输；编辑器/UI/重构）：前者 0 阻断/0 严重/2 中/6 低，后者初判 1 阻断/1 严重/2 中/若干低；发现项均已修复或记录，逐项见 §3.6 |
| 真机/模拟器 | **K3 V2 已真机回归（2026-12-15，§3.7）**：连接、自检、dirty、生命周期、A 读回+写回（225B diff 0）；V1/Tmax/Xmax/2in1/M 写入未验 |

### 0.1 Issue 完成度总览

| Issue | 状态 | 说明 |
|---|---|---|
| #1 V1 通道 | ✅ 已修 | 写 0xFF02；通知 FF01+FF04、FF04 独立帧缓冲；V2 按型号订阅（见 §2） |
| #2 CMD154 | ✅ 已修 | 键盘段改 32 位混排位图（`afl`）+ 独立差量；155 保持 `afi` |
| #3 读回→写回丢字段 | ✅ 已修 | `EditControl`/`EditStore`/`EditCodec` 全链路透传；合成回显 + 225B 夹具回归 |
| #4 宏链路 | ⚠️ **按备选修法收敛** | 工具栏/面板/诊断页明示「本版不下发宏」；type23 新建门禁，不再堵死保存；已有宏映射可原样保存；**宏库、宏动作编辑、宏数据下发仍未接通**（后续 M2） |
| #5 硬编码设备画像 | ✅ 已修 | 真实 deviceType/固件（V2 FFF5 git、V1 CMD220 v_git=0）注入 `XyDeviceProfile`；策略码固定 0 的依据见 §2；固件未知保留保守默认并在状态/日志注明 |
| #6 输入解析 5 处 | ✅ 已修 | 130 双摇杆/死区/去重、214 vs 合帧鼠标、218 十六进制、251 基准、220 子帧4；另 152/174/224 回包可观测，166 归连接层（见 §2） |
| #7 CJCZ page 6 | ✅ 已修 | 10000–10099 ↔ page 6 双向回退；表命中优先；King/Kmax 两套表 |
| #8 support/macroValid/walkOn | ✅ 已修 | support 由 type20 推导并覆盖、macroValid 默认 false、walkOn 缺省 1 |
| #9 多行 .d / custom.d / 解析器一致 | ✅ 已修 | `fromDotTextAt` 按比例+设备选行、3/4 段自动判别、缺省值一致、typeName 对齐 Java；已知边界见 §5 |
| #10 写入稳健性 | ✅ 已修 | GATT 串行队列、5s 超时、错误码区分、-2/-97 重试≤2 次（总尝试≤3）、0x2006 SINT16 |
| #11 传输细节 | ✅ 已修 | 0x2001 回读核实（修复前已改，见 §2）、通知集合、压枪门禁、connType 持久化 |
| #12 默认参数/自检/死代码 | ✅ 已修 | 连续点击 freq=5、一键两击 endX/endY=x/y；自检改为 Java 字面期望；死代码清理 |
| #13 审核总览 | ✅ 已归档 | 不涉及新代码；`docs/15` 顶部加修复状态与本文链接 |
| #14 生命周期/捕获 | ✅ 已修 | 退后台发 HID、回前台按标记恢复 CONFIG；捕获只认按下帧；自动创建仅 `panelTab===0` |
| #15 M 空间/未保存保护 | ✅ 已修 | 「保存到 M 空间」假入口移除；dirty 指纹保护系统返回/关闭/切换数据/暂存预置；M 读取保留 |
| #16 交互体验 | ✅ 已修 | 截图透明度+显隐、竖屏/比例校验、写成功引导（HID 配对+去设备测试+不再提醒）、InputPage 信息分层与 L/R 摇杆 |
| #17 架构与规范 | ⚠️ **部分完成** | 颜色令牌（EditorPage 原 77 处 + Widgets 的 #DCE9FF 全部收归令牌，代码级硬编码 # 为 0）、公共组件/浮层/纯逻辑表抽取、toast/PageContainer、未使用导入、诊断页宏说明已完成；`EditorPage` 仍 3387 行（画布/配置面板/工具栏/写入逻辑未拆）；i18n 未扩展（见 §5） |

---

## 1. 逐 Issue 改动与验证

### #1 / #10 / #11 / #14：BLE 传输与生命周期

证据：`z1/ade.java:36-38,48-57,84-94,147-149`、`z1/adi.java:60-64`、`z1/adh.java:16-19`、`z1/adn.java:48-51`、`z1/adk.java:5`、`z1/adl.java:129-213,258-285`、`z1/acv.java:118-160`、`z1/abt.java:82-116`、`z1/agh.java:15`、`DeviceInfoActivity.java:571-584`、`hjdevice/d.java:88,293-311,651-666,734-760`、`app/a.java:84-89`、`app/b.java:7`、`EntryAbility` 接线见 `entry/src/main/ets/entryability/EntryAbility.ets`。

- V1：写通道改为 `0xFF02`；通知改 `0xFF01 + 0xFF04`（FF01 后 400ms 开 FF04；FF01/FF04 各用独立 `HjFrameDecoder`）；`0xFF02` 只写不收。
- V2：按型号策略订阅——K3/King1/D3/D4（type 3→adh、6→adj）只订阅 `0xFFF3`；Tmax/Xmax（type 4→adk、8→adn）只订阅 `0xFFF2`；不再对 `0x2A19/0x2102/0x2103/0x2100` 开通知。**Issue #11 原文的「V2 只通知 FFF3」对 K3/D3 成立，但对 Tmax/Xmax 不成立**（见 §2）。
- 写入：所有 GATT 读/写/订阅走串行 Promise 队列；单次操作 5s 超时并清理定时器；错误码区分 `0/-1/-2/-3/-4/-96/-97/-98(不产生)/-99`；`HjSession.writeDeviceConfig` 对 `-2`/`-97` 分别等 1000/3000ms 重试最多 2 次（总尝试 ≤3）；`XyConst.describeError()` 提供中文原因。
- `0x2006` 改按 SINT16（2 字节有符号小端）；不足 2 字节返回 -1。
- 压枪 `0x2011`：仅 V2 且 type∈{3,6}（adh/adj 继承链）可写；DevicePage 隐藏写入控件并给出原因，BLE 层保护性拒绝。
- connType：`StoreKey.CONNECT_TYPE` 持久化（默认 CONFIG=1）；V1 cmd221 / V2 0xFFF6 首字节取持久化值；切换成功才持久化并更新快照/画像。
- 生命周期：`HjSession.setConfigModeRequired/onAppBackground/onAppForeground`；EntryAbility 退后台发 HID(0)、回前台按标记恢复 CONFIG(1)；RSSI 轮询随应用前后台启停。
- 顺带：`ConnSnapshot.firmwareGit` 透出（connect 重置、onInfo 拷贝）。

验证：`devecocli check arkts` 0 error；lint 0 error；传输队友自建 36 项纯逻辑校验 + 40 项静态不变量脚本全部通过（临时脚本未入库）；上述行为**未真机复测**。

### #2 / #6 / #7：协议解析与键码

证据：`z1/afg.java`、`afh.java`、`afl.java`、`afi.java`、`afq.java`、`afj.java`、`afk.java`、`afy.java`、`afz.java`、`afw.java`、`afd.java`、`aff.java`、`afc.java`、`afb.java`、`afo.java`、`afp.java`、`afr.java`、`aey.java`、`zq.java`、`d.java:651-666,689-700`、`i.java:502-533,625-643`。

- CMD154 键盘段改为 `afl`（32 位混排位图 + XOR 差量，`deviceType==4` 先 `&0xFFFF00`），与 CMD129 使用两个独立状态；155 仍用 `afi`。215/155/V2 各用独立键盘状态；154/155/V2/214 各用独立鼠标状态。
- 130：左右各一路事件、`d.a` 四参的死区（`|x|>=20 || |y|>=20` 才保留两轴）、与上一帧去重；`HjInputEvent.motionId`（1=左/2=右）。**V2 `afy/afz` 与 HY `afd` 也调用同一个 `d.a` 四参**，因此同样有死区/去重/motionId=1。
- 214 用 `afq`：3 位按键、位移**无条件上报（含 0,0）**、滚轮 = `-(无符号字节)`（0xFF→-255）；154/155/V2 FFF3 用 `afj`：8 位按键、位移仅非 0、滚轮 = `-(有符号字节)`（0xFF→+1）。
- 218：`zq.b(bytes,false)` 十六进制逐字节 `%x` 不补零；payload<16 时按 `aej.a(0,16)` 得空串（与 Java 对标准帧的语义一致；畸形短帧的取舍见 §2/§5）。
- 251/254：当前坐标每帧刷新；基准只在 254 中 `code>213` 且按下时刷新为当前坐标；`code>213` 任意变化在键事件后补 `PAD_ABS(0,0)`；251 仅在 254 位图非 0 时上报，x=lerp(dy)、y=-lerp(dx)（相对按下点基准）。
- 220 子帧4：A=BE(p2,p3) 须等于 BE(p4,p5)，B=BE(p6,p7) 须等于 BE(p8,p9)，不等置 -1；子帧0 置 `firmwareGit=0`（V1）；V2 FFF5 `git=(value[9]<<8)|value[8]`（长度≤9 时按 Java 置 0）。
- 未处理回包：152 → `CJZC_SET_ACK{x=slot}`（payload[1]）；174 → 写 `info.conn*`（不跳过首字节）；224 → `DEVICE_NOTE`（UTF-8 文本，不改 serial）；166 在 Java 里仍只是日志 + 连接层 HID/通知动作（`d.f()`），本仓不伪造解析事件，留给连接层（当前未消费，见 §5）。
- CJCZ：10000–10099 ↔ page 6；表命中优先；King/Kmax 两套表；未知仍 `[255,255]`/`-999`。

验证：`HjSelfTest` 重写为 100 项（原始 42 项相关断言全部按 Java 重算，另含独立验收补的 afi 符号扩展用例），deviceType 2/3/4/6/8 下均 100/100；协议队友另用独立转写的参考解析器做随机差分 112 组 0 差异（临时脚本未入库）。

### #3 / #5（模型侧）/ #8 / #9 / #12（编解码侧）：数据与预置

证据：`z1/acd.java:106-127,209-213,236-238`、`aca.java:30-37`、`ace.java:30-37`、`abw.java:73,87,95,105-114`、`acv.java:257-269`、`DirectionBean.java:150-154`、`azy`/`aky.java:106-153`、`ParamsFileBean.java:60-91`、`acj.java:443-520`、`Gson` 缺省语义。

- #3：`EditControl` 新增 `forceNoRepeat/periodRaw/macroIndex/macroValid/switchKeyDevice/switchKeyMouseForm/hasRDevice/rDevice/support1..4`；`fromXy/keyToControl ↔ toXy/controlToKey`、`clone/controlCopy`、`EditStore` DTO 全透传；旧存档缺字段走默认；direction/motion 的 `hasRDevice/rDevice` 不再重置；旧 `mapping.support` 迁移到首个 type20。
- #8：`XyKey.support1..4` + `XiaoyaoCodec.deriveSupport(keys)`；`encode` 用推导值覆盖 `cfg.support`（不信任调用方预填）；`macroValid` 默认 false；`macroIndex>=0` 读回优先写回；`acv` 的 5 槽/重复 macroId/静态 map 差异已注释说明；`walkOn` 默认 1。
- #9：`XyPresetBridge.fromDotTextAt(text, device, ratio, gameId, slot)` + `ratioOfScreen(width,height)`（1.9/2.1 边界按 Java：≤1.9→16:9、<2.1→18:9、≥2.1→19.5:9）；3/4 段自动判别；`custom.d` 3 段；缺 `type/x/y` 两解析器都拒收且文案一致，缺 `endX/endY` 按 Gson=0（不再 -101）；`EditCodec.fromPresetText(..., deviceType, ratio)`；`typeName` 对齐 `acj.b(ctx, acj.c(menuOf(type)))`（type8→分身模式、type10→按下抬起点击等）。
- #12：连续点击 freq 默认 5、一键两击 endX/endY 在 EditorPage（见下）；`EditCodec.toXy` 删除未使用 `eff` 并真正同步 `screenMin`；`HEADER_LEN` 校验 header 实长=38；`encode` 溢出改为抛 `Error` + `lastEncodeTruncated=true`（不返回截断包）；注释/死代码修正。
- #5（模型侧）：`EditMapping` 增加 `firmwareMajor=8/firmwareMinor=5/firmwareGit=884/strategyCode=0`；`toXy` 写 `XyDeviceProfile`、`fromXy` 回填。
- 新增硬回归：225B 真机夹具 `decode→encode` 逐字节相等；含 `forceNoRepeat`/`periodRaw`/`switchKeyDevice`+`switchKeyMouseForm`/`macroIndex`/`rDevice=101@1440` 的合成配置走 `fromXy→toXy→encode` 逐字节相等（旧代码 36 字节差异、包长 114→115；新代码 0 差异）；`XyPresetBridgeTest` 往返改为逐字节相等。

验证：`Xiaoyao 80/80`、`XyPresetBridgeTest 54/54`、`Edit 62/62`、`Preset 33/33`（Node 24；`@kit` 仅临时 stub，未入库）。独立验收见 §3.6。

### #4 / #12（编辑器侧）/ #14（编辑器侧）/ #15 / #16：编辑器与输入页

证据：`DragViewConfigContainer.java:185-201`、`DragViewConfigKeyRepeatUtman.java:27,135-137`、`DragViewConfigKeyDoubleClickUtman.java:189-191`、`DirectionBean.java:150-154`、`DragViewContainer.java:624-640`、`strings.xml:24`；SDK `nav_destination.d.ts:733`（`onBackPressed`）、`@ohos.multimedia.image.d.ts`（`getImageInfo`）。

- #4：工具栏「按键宏」不再声称编码器就绪；面板 key='27' 前置门禁（固件<8.2.846 且 Utman、已有 type23≥5、本仓无宏库）均只提示不改 type；已有 type23 可编辑/保存（回读 `macroIndex` 写回）；写成功引导保留原版说明+不再提醒，新增 HID 配对确认 + 「去设备测试」；DiagnosePage 宏卡片加「仅编码器自检，本版不下发宏」说明。
- #12：`onCfgItem` 切 type7 时 `freq<=0→5`；切 type10 时 `endX/endY=x/y`（每次重置，无 +400）；`cfgDoc(27)=模拟手指操作`；新建方向盘 `walkOn=1`；pinch 改 r 时清 `hasRDevice/rDevice`；删除 `TypeOption/TYPE_OPTIONS/buildTypes/typeIndex/currentR/currentX/currentY/currentEndX/currentEndY/currentFreq/canWrite/doValidate/@State slot` 等无引用代码。
- #14：`dirCaptureSlot/lockCapture/capturing` 捕获仅 `ev.action===1`；JOYSTICK/MOUSE_MOVE 自动创建仅 `panelTab===0`；新建摇杆 `motionId` 取事件值；EditorPage/InputPage 在 aboutToAppear/onShown 置 `setConfigModeRequired(true)`、aboutToDisappear 置 false；EditorPage 在非首次 onShown 重发 CONFIG（覆盖「编辑器→设备测试→返回编辑器」）；`pageCovered` 防止被 InputPage 覆盖期间误改映射。**独立验收阻断项修复**：`aboutToAppear` 的 applyOrientation/`setConfigModeRequired`/`enterConfigMode` 已移到第一个 await（`loadBackground`）之前；`applyOrientation` 增加 `orientationSeq` 丢弃晚到的旧窗口回调；`closeCfgPanel` 清空所有按键捕获标志，`repeatCapture`/`lockCapture` 另加 `panelTab===1` 门禁。
- #15：删除「保存到 M 空间」分支与 `askSaveSlot`；`confirmWrite` 标题「保存到键盘（A 空间）」并注明 M 只读；所有写入/备份/回读固定 A 空间；`readToEditor`/`doLoad` 归一 `mapping.slot=SLOT_A`；M 空间仍可读取；dirty 用 `JSON.stringify(mapping)` 指纹，基线在初始/载入/保存成功/写入校验一致/恢复默认后刷新，守卫系统返回（`onBackPressed`）、关闭按钮、切换数据载入、暂存预置替换；取消不替换。**独立验收严重项修复**：写入/读取期间置 `busy`（全屏遮罩 + `handleInput`/`onBackPressed`/`requestClose`/`confirmWrite` 门禁，`readToEditor` 用 finally 复位）；`doWrite` 在开始时捕获 `writeFp`，写入成功后只用 `writeFp` 刷新干净基线（写入窗口内若有编辑仍保持 dirty），编码前对同一画像副本再次 `validate`。
- #16：背景透明度 0..1 滑杆 + 工具栏显隐开关（默认 1/显示）；导入时读图片尺寸，竖屏或与屏幕横屏比差 >5% 弹确认（取消/仍导入），读尺寸失败继续但状态注明；保存成功引导新增「去设备测试」；InputPage 默认折叠操作记录/事件流/原始帧（专业模式首次自动展开），左右摇杆分别显示 L/R 与轨迹。
- #5/#9 集成：`syncDeviceProfile()` 返回 clone（不污染 dirty 指纹），deviceType/firmware 取真实快照，固件三字段齐全才整套覆盖（否则保留 8.5.884 并在状态/日志注明），strategyCode 固定 0；`confirmWrite` 与 `doWrite` 均用同一画像副本校验（独立验收低-5）；`importPreset`/`applyPendingPreset` 传当前设备类型与屏幕比例，解析失败不替换；临时预置/恢复默认/保存本地/写成功后正确更新 `loadedFrom`。

验证：`devecocli check arkts` 0 error、lint 0 error；**UI 交互/布局未在真机或模拟器上验证**（见 §4）。

### #17：架构与规范

- 颜色：`EditorPage` 原 77 处硬编码色值全部替换为 `editor_*` 令牌；base/dark `color.json` 新增 34 个编辑器令牌（同一套深色面板色值，浅/深模式保持一致视觉）；`view/Widgets.ets` 原 `#DCE9FF` 收归 `action_primary_desc` 令牌；**全工程 pages/view/editor 代码级硬编码 `#` 为 0**（仅 `Widgets.ets` 一条注释提到原色值）。
- 组件收归：`SegBtn/DirKeyCell` → `view/EditorWidgets.ets`；`AxisItem` → `view/Widgets.ets`；`RecoilEditDialog`/`GameNameDialog`/`SaveGuideDialog` → `view/Dialogs.ets`；`SaveDataPanel/LoadDataPanel` → `view/EditorOverlays.ets`；功能项/文档/type 映射纯表 → `editor/EditorConfigTable.ets`。
- 跨页样板：新增 `view/Toast.ets`（`showToast`）与 `view/PageContainer.ets`（响应式滚动容器）；8 个页面接入共享 toast，7 页接入 PageContainer（EditorPage 无 Scroll，保留自身布局）；清理 `promptAction` 等未使用导入。
- `EditorPage.ets` 3875→**3387** 行（修复轮前 3363 → T4 功能新增到 3875 → 重构到 3295 → 独立验收修复补入 87 行 → 真机修复补入 5 行）。**未完成**：`canvasArea`、`cfgPanel`、`toolbarBar`、`handleInput`、`doWrite/readToEditor`、截图导入与编辑态仍在页内；未按 Issue 建议拆成 `EditorCanvas/EditorConfigPanel` 独立组件（状态耦合高，强行拆分风险大）。
- i18n：本轮只维持既有导航/隐私字符串；页面内文案未迁移到 `$r('app.string.*')`（Issue #17 第 5 条未在本轮解决，列为后续）。

---

## 2. 与 Issue 原文不一致 / 已过期的点（以 Java 一手为准）

1. **#11 第 1 条（回读前写 0x2001）在修复前基线已不存在**：`readXiaoyaoMap` 已是直接读（`abt.java:82-86`、`mvp/presenter/a.java:289-292`），本轮核实保留并修正 `XyUuids` 注释。
2. **#11 通知集合**：Issue 写「V2 只对 FFF3 开通知」。对 K3/D3（adh/adj）成立；对 Tmax/Xmax V2（adk/adn）不成立——`adn.java:48-51` 只对 `0xFFF2` 开通知，`adk` 继承。实现按型号区分，避免回归 Tmax/Xmax 输入。
3. **#6 CMD214**：`afq` 的位移无条件上报（含 0,0），旧实现过滤零位移；按键 3 位、滚轮无符号取负。154/155/V2 的 `afj` 才是有符号滚轮、8 位按键、仅非零位移。V2/HY 摇杆也走 `d.a` 四参，因此也有死区/去重/motionId=1。
4. **#6 CMD251**：是相对「254 按下点基准」的位移，不是每帧差量；`code>213` 的变化会补发 `PAD_ABS(0,0)`。**CMD220 子帧4** 是「每项读两次、相同才采纳，否则 -1」，不是 A/B 各取 2 字节。
5. **#6 CMD218**：`payload<16` 时 `aej.a(0,16)` 返回空数组 → 序列号置空（按 Java 对标准帧的处理；畸形短帧未逐字节模拟）。
6. **#6 CMD152** 槽位在 `payload[1]`（跳过 payload[0]）；**174 不跳过首字节**；**224** 仅日志不改 serial；**166** 在 Java 是连接层行为（`d.f()`），当前解析层不产生事件。
7. **#5 策略码**：本端只实现 Utman（acv）写入路径与 acj 面板，`strategyCode` 固定 0 有代码路径依据；deviceType/固件改为真实连接值。Issue 的「策略码也别硬编码」在当前架构下等价于显式标注 Utman 策略；如需支持其他策略需先实现对应写入/面板。
8. **#12 CMD129 deviceType=4 自检**：按 `afl` 的 `& 0xFFFF00`，bit0..7 会被抹掉；旧自检期望 `500:1` 必红；已重写（含 bit8 保留用例）。**同 issue 的 225B 夹具实际含 type20、type8 和 17×2，不含 type23**；回读→写回需 K3(6)/8.5.884/Utman0 画像（`supportRepeatSupport=true`），否则 type20 会变 mode16。
9. **#9 多行选行的降级**：`aky.java` 找不到 device 时返回空 `ParamsFileBean`；本实现为可继续载入降级为候选首行并写 warning（注释/文档已明示）。
10. **#4 采用备选修法**：Issue 允许「明确标注本版不下发宏」；未接通宏库/宏动作编辑/宏下发（P1 后续）。

---

## 3. 验证记录（可复现）

### 3.1 构建 / 静态检查

```bash
cd <repo>
devecocli build                 # Build completed successfully（exit 0，0 error / 0 告警输出）
devecocli check lint            # 0 error / 8 warning（custom-component 性能提示，均有注释说明）
devecocli check arkts           # 0 error；21 条权限声明 warning（既有）
python tools/collect-audit-refs.py   # 163 个引用全部命中（需本地 re/）
```

产物：`entry/build/default/outputs/default/entry-default-signed.hap`（最终构建/安装时间 2026-12-15 18:07，晚于最后源文件修改）。

### 3.2 自检（Node 24 跑工程源码）

临时 Node 转译工具（`/tmp/hj-harness`，未入库）编译 `protocol/mapping/common/ble` 源码并对 `@kit.*` 用最小 stub；结果：

```
HjSelfTest: 100/100 passed       # deviceType 2/3/4/6/8 均 100/100
Xiaoyao: 80/80 passed
Bridge: 54/54 passed
Macro: 55/55 passed
Edit: 62/62 passed
Preset: 33/33 passed
```

> 真机/模拟器上可在「设置 → 诊断」页运行同一批自检（`DiagnosePage` 已全部接入）；Node 工具只用于本次开发验证。

### 3.3 字节级回归（独立于实现者自检）

- 225B 夹具：`XiaoyaoCodec.decode → encode` 逐字节相等（screenMin=1080/1200/1440/720/2848、deviceType 3/6、git 884/898 下均 diff 0）；经 `EditCodec.fromXy → toXy → encode` 在 1080/1276/1440 下 diff 0（slot 需保留夹具值 0 才是纯往返；编辑器写入时按实际 A 槽=1 写 header 第 4 字节，这是有意行为）。
- 合成回显（旧代码反证）：旧实现 36 字节差异、包长 114→115；新实现 0 差异、114 字节（含 `forceNoRepeat`、`periodRaw=99`、`switchKeyDevice=0`、`macroIndex=0`、`rDevice=101@1440`、motion rDevice=103）。
- 协议队友独立 Java 语义转写参考解析器随机差分：112 组 0 差异（临时脚本未入库）。

### 3.4 代码复核

- 各模块实现者按 Java 行号逐项对照并互相核对接口（HjSession/EditorPage/DevicePage）。
- 静态扫描：全工程 `pages/view/editor` 代码级硬编码 `#` 为 0（仅 1 条注释提到原色值）；页面无 `private toast`/`promptAction` 残留；未使用导入脚本通过；`git diff --check` 通过。

### 3.5 真机覆盖面与仍未验证项（必须如实标注）

- 已真机执行（§3.7）：K3 V2 连接/设备信息、诊断页全量自检、dirty 与生命周期、A 读回+写回、HID/CONFIG 切换。
- **仍未真机执行**：V1 通道（无 V1 设备）、Tmax/Xmax V2（无设备）、2in1 版式、M 空间写入（硬件只开放 A）、固件升级（明确只读）、截图比例提示交互；这些仍为源码推导/静态检查。
- `EditorPage` 重构后的浮层 `@Prop` 刷新、`@CustomDialog` 跨文件导出、`PageContainer` 高度、过渡动画只经构建/真机基本点击（未做逐项视觉验收）。

### 3.6 独立验收（R6）

本轮安排两位**独立上下文**验收人（只读、不继承实现者结论，以 Java 一手源码/需求为准；临时脚本均在 /tmp，未入库）。

**验收人 A（协议/编解码/传输）**：独立复算 KeyCode/CJCZ 全表、225B 夹具、自造 `XyConfig` 字节与随机帧差分，结论 **0 阻断 / 0 严重 / 2 中 / 6 低**，未发现新的字节级偏差。发现项处理：

| 发现 | 处理 |
|---|---|
| 中-1：写重试多 1 次（ETS 总尝试 4 次，Java 3 次） | **已修**：`HjSession.MAX_WRITE_RETRIES=2`（`aqq.java:52-57` 首次失败 num=1 → 最多 2 次重试，总尝试 3 次）；注释/docs/11 同步 |
| 中-2：主动/远端断连后旧 discover 续体仍回调 onConnected（既有） | **已修**：`HjBleCentral.cleanup()` 递增 `connSeq`，让所有旧续体在 seq 校验处退出 |
| 低-1：通用键盘帧 usage≥0x80 未按 Java byte 符号扩展（既有） | **已修**：`HjProtocol.keyboardRaw()`（0x9C → raw 200 → 50）；`HjSelfTest` 新增 usage=0x9C 符号扩展用例（总数 100 项，deviceType 2/3/4/6/8 均 100/100） |
| 低-6：断连/重连未清 0x2000 服务特征值引用（既有） | **已修**：`cleanup()` 清空全部 xy* 特征值并重置 `xyStatus` |
| 低-2：V2 初始化顺序用 adi 基础序列，未按 adh/adn 策略分支（既有） | **保留并记录**（§5）：需真机验证时序，本轮不改既有连接路径 |
| 低-3：166 不消费、V1 FF04 开通知时点与 Java 有差异（既有） | **保留并记录**（§5） |
| 低-4：`fingerSupport` 未入 `XyKey/EditControl`（既有） | **保留并记录**（§5，不影响 acd 字节） |
| 低-5：无匹配 device 时降级首行（有意偏离） | **保留**（注释/文档已说明） |

**验收人 B（编辑器/UI/重构）**：初判 **不通过**（1 阻断 / 1 严重 / 2 中 / 若干低）；逐项修复如下：

| 发现 | 处理 |
|---|---|
| **阻断**：`aboutToAppear` 把方向/`setConfigModeRequired`/`enterConfigMode` 放在 `await loadBackground` 之后；快速返回/退后台时晚到续体在 HID 之后重新发 CONFIG/锁横屏；`getLastWindow` 晚到回调也可覆盖竖屏恢复 | **已修**：生命周期动作全部移到第一个 await 之前；`applyOrientation` 加 `orientationSeq`，旧续体丢弃；`loadBackground` await 后续体只更新背景状态 |
| **严重**：`doWrite`/`readToEditor` 异步窗口无 `busy` 门禁；写成功后 `markClean` 用当前 mapping，写入窗口内的新编辑被误标已保存；`confirmWrite` 可重入 | **已修**：`doWrite` 开始捕获 `writeFp`，成功后只用 `writeFp` 清基线；`doWrite`/`readToEditor`/`confirmWrite` 的 `busy` 守卫（`readToEditor` finally 复位）；`handleInput`/`onBackPressed`/`requestClose` 在 busy 时拒绝；全屏 busy 遮罩（`HitTestMode.Block`）阻断画布/工具栏/浮层点击 |
| 中：`closeCfgPanel` 未清 `capturing/repeatCapture/lockCapture/lockUiOn/dirCaptureSlot`；`repeatCapture`/`lockCapture` 未按 panelTab 门禁 | **已修**：关闭面板清空全部捕获标志；两条分支加 `panelTab===1` 门禁 |
| 低：`doWrite` 编码前不重新 validate（确认弹窗期间画像变化） | **已修**：`doWrite` 用同一 `profiled` 副本再次 validate |
| 低：逐字段覆盖固件会拼混合版本 | **已修**：三字段齐全才整套覆盖，否则保留默认并在状态/日志注明 |
| 低：`loadedFrom` 在临时预置/恢复默认/保存本地/写成功后未更新 | **已修**：对应路径更新（写 A 校验一致 → 'A空间'；保存本地 → 存档名；恢复默认/临时预置 → 空） |
| 低：type23 面板文案称预置宏索引会写回，但预置无宏 | **已修**：文案改为「回读得到的宏索引会原样写回（无宏库数据时不写宏引用记录，记录数仍按原版 +1）」 |
| 低：`Widgets.ets` 代码级 `#DCE9FF` | **已修**：新增 `action_primary_desc` 令牌（base/dark）并替换 |
| 中/交付：工作区含本机签名 `build-profile.json5`、`oh-package-lock.json5`、`re` 符号链接等非本轮改动 | **已清理**：提交前恢复签名/锁文件、移除 `re` 符号链接与 `.cache/`；提交只含本轮源码/文档/资源（`.cache/` 已加入 .gitignore） |

> 复验：修复后由**新的独立上下文复验人**（只读）逐项复核上述 1–6 类（生命周期顺序、写入/读取 busy 与 writeFp、捕获清理、画像校验/固件/loadedFrom/文案、令牌清零、重试次数、connSeq/xy 清理、keyboardRaw、提交内容），**全部通过，未发现阻断/严重问题**；并确认 `git show --stat HEAD` 不含本机签名/锁文件/`.cache`/`re`。复验人指出「usage 0x9C 项不是列表第 100 项、只是总数 100」，已在表中修正表述。期间部分额外复验子代理/交叉复核因网络切换模型中断，未产出结论、不纳入验收依据。**K3 真机已于 18:00 回归（§3.7）**，其余机型/边界仍需按 §4 实测。

### 3.7 真机回归（2026-12-15 18:00–18:15）

环境：HUAWEI Pura 80 Pro+（API 26，序列号 4YN0***6147）× HJ K3（固件 **8.5.898**、IC 17、序列号 3110***0581、连接参数 12/3/100、镜像 B）。真机 HAP 由 `devecocli run` 构建安装（18:07 产物），非静态推断。

| 项目 | 实测结果 |
|---|---|
| 连接/初始化 | 成功；`FFF5` 原始值 `00 01 05 08 42 11 00 00 82 03 ...` → 8.5.898；`FFF9` 12/3/100；设备详情型号 K3、序列号/IC/镜像均正确；离开编辑器后连接方式回到「普通键鼠」 |
| 诊断页自检（真机运行） | 协议 **100/100 全部通过**；逍遥编码 **80/80**；映射预置 **44/44**（33 项 + 内置预置库 11 项）；预置→设备编码 **54/54**；宏编码 **55/55**；编辑器 **62/62**；225B 夹具 `decode→encode` 逐字节相等 |
| 编辑器 dirty | 添加方向盘 → 关闭弹「放弃修改？」；「继续编辑」留在页内；再次关闭 →「放弃修改」返回首页，无残留 |
| 生命周期 | 编辑器内按 Home：日志 `应用退后台：下发 HID(0)`；回到前台：`应用回前台：恢复 CONFIG(1)`，编辑器仍在、按键通道恢复 |
| 读 A | 22 控件 + 方向盘 + 鼠标；状态「已读取A空间：22 个控件 + 方向盘…已备份到手机」，`xy_backup_A` = 225B |
| **写 A（关键）** | 读 A → 原样写回：编码 **225 字节**（deviceType=6 / 8.5.898 / strategy0，`supportRepeatSupport=true`，type20 `forceNoRepeat=false`）→ 15 块 → 回读 225B → **diff 0**，状态「写入成功并校验一致（225 字节）✅」；写后 `xy_backup_A` 与写前 225B **逐字节一致**（设备 A 未被破坏） |

真机发现并已修复（静态验收未覆盖）：

1. **空间预检查误拦截**（`EditorPage.doWrite`）：设备 `0x2010` 报剩余 **108 < 225**，原实现直接 return，导致「读回同一份 A 再写回」也永远保存失败。Android `adl` 写入路径**没有**该预检查（空间不足由设备返回 -1），且实测设备可覆写同尺寸映射。已改为：只告警，不拦截，由设备判定。
2. **写后回读把包头偏移 3 计入差异**：app 写 `slot=1`（`acv` 语义），设备回读该字节恒为 0；原逐字节比较会误报「差异 1 字节」。已新增 `XiaoyaoCodec.HEADER_CALLER_OFFSET=3` 并在校验时跳过该字节（其余字节仍严格比较；长度差仍计入）。
3. **剩余空间按 SINT16 解析**：Java `agh.a()` 用 `getIntValue(FORMAT_UINT16, 0)`（无符号）；原实现把 ≥0x8000 转负。已改为无符号，与本机实测/Java 一致。

> 说明：真机验证中曾用临时调试入口把备份的原始 A（225B）写回设备（临时代码已删除，最终 HAP 重新构建安装）；最终 A 内容与原始 225B 逐字节一致。真机只覆盖 **K3 V2**，V1、Tmax/Xmax、2in1 与 M 空间写入仍未实测。

---

## 4. 剩余真机待验清单（K3 主链路已完成，按此顺序补测）

1. **V1 设备**（M2/nPro/Kmax/King1 等）：连接后写通道是否走 `0xFF02`、FF01/FF04 是否都能收到帧、固件/序列号/连接参数是否读得到。
2. **V2 设备**：
   - K3/King1（type 6）与 Kmax/D3（type 3）：只订阅 `0xFFF3`，键鼠/摇杆输入是否正常；
   - Tmax/Xmax V2（type 4/8）：只订阅 `0xFFF2`，键鼠/摇杆/触摸板输入是否正常。
3. **写入**：回读 A → 编辑 → 写回 A，回读逐字节一致；人为断连/不回写回调时 5s 超时与 `-2`/`-97` 重试是否在预期时间结束、UI 不卡死、错误文案可读；`0x2006` 2 字节值；K3 压枪 4 字节写入；非 type 3/6 设备压枪区块隐藏且有原因。
4. **生命周期**：编辑器/输入测试中退后台 → 键盘恢复 HID（游戏可用）→ 回前台 → 自动恢复 CONFIG；编辑器 → 保存成功引导「去设备测试」→ 返回编辑器按键仍可上报。
5. **编辑器**：不编辑直接返回不弹确认；拖点/改类型/切数据载入/关闭按钮/系统返回触发「放弃修改？」；取消后内容保留；保存成功引导的「不再提醒」/HID 配对提示/去设备测试；旧存档（无新回显字段）载入→保存不报错且字节不漂移。
6. **截图对齐**：导入/清除/透明度/显隐；竖屏截图与比例不一致弹确认，取消不覆盖原背景；读尺寸失败时状态提示。
7. **InputPage**：默认折叠事件流，展开后原始帧/复制/演示数据可用；专业模式自动展开；左右摇杆与轨迹区分。
8. **首页/设备/设置/诊断/预置/关于**：PageContainer 迁移后的版式（尤其 Index 的 `layoutWeight(1)`、关于页居中、Input/Device 滚动）；诊断页自检全部绿色（HjSelfTest 100、Xiaoyao 80、Bridge 54、Macro 55、Edit 62、Preset 33 + 内置预设库）。
9. **失败回滚**：写入失败后设备原内容是否保留；`readToEditor` 数据完整性校验；写前备份可在「设置」回滚。

---

## 5. 已知边界 / 后续

- **#4 宏**：只做了 UI 明示 + 门禁 + 已有 type23 保真；宏库（`macro/macro_touch.d`）、宏动作编辑、`writeXiaoyaoMacro` 调用链仍未接通，需按 Android 原版（云端/本地宏文件）另立任务。
- **#17 拆分**：`EditorPage.ets` 仍 3387 行；画布、配置面板、工具栏、输入处理、写入/回读、截图逻辑未拆成独立组件/控制器。后续建议先在 `editor/` 下抽 `EditorConfigModel`/`EditorWriteFlow` 纯逻辑，再按「状态归父、展示归子」拆组件，避免 `@Builder` 按值传参与嵌套对象刷新坑。
- **i18n**：页面内硬编码中文未迁移 `$r('app.string.*')`，中英双语覆盖仍不完整。
- **PresetPage 多行 `.d`**：`PresetCodec.parseFileText` 仍取首个非空行；多行选行仅在 `XyPresetBridge.fromDotTextAt`（编辑器导入）生效。`custom.d` 只做解析/回写格式支持，没有文件读写入口。
- **166 回包**：协议层未消费（Java 的连接层 HID 绑定/重开通知动作在 HarmonyOS 无对应实现；当前初始化已自行开通知，无 HID Host 绑定能力）。
- **V2 初始化顺序（既有偏差，独立验收低-2）**：Android 按策略分支——adh/adj（type 3/6）读 FFF5→读 FFF9→写 FFF6→读 FFF7→读 FFFC；adn/adk（type 4/8）读 FFF5→写 FFF6→写 FFF9→读 FFF7→读 FFFC→1.5s 后 5×读 FFF9；ETS 目前统一用 adi 基础序列（写 FFF9→读 FFFC→读 FFF5→写 FFF6→读 FFF9/FFF7）。既有 K3 真机连接与读取正常，但未按策略对齐，需真机回归后再改（不在本轮 issue 范围）。
- **fingerSupport（既有）**：`XyKey`/`EditControl` 未承载 `support.fingerSupport`，`typeName`/桥接不反映 Java 的「type1/10 + fingerSupport → 菜单 26（辅助射击）」覆盖；不影响 acd 字节，属 UI 语义边界。
- **PresetCodec 与 bridge 的缺 keys 策略**：`PresetCodec` 缺 `keys` 直接报错；`XyPresetBridge` 仅 warning 并继续（更接近 Java Gson/abw 的 null 分支）；两者不完全是同一严格度，已记录。
- **畸形短帧**：协议层对极短帧做了安全截断/零填充（不抛异常），与 Java `aej` 越界行为存在已知差异（正常帧已覆盖测试）。
- **V1 时序常数（既有）**：ETS V1 也等 `NOTIFY_SETTLE_MS=1000ms` 才发初始化；Android V1 在 FF01 后 400ms 即开始。仅影响首条命令时机，未见功能风险。
- **GATT 写失败状态码**：`doWriteStrict` 把 write Promise 拒绝折叠为 `-96`；Java `adl` 会把 `onCharacteristicWrite` 的非 0 原始 status 返回。只影响错误码/排障文案，不影响写入成功路径。
- **策略码**：只实现 Utman 写入路径；若未来支持其他策略，`XyDeviceProfile.strategyCode` 需从真实策略选择注入，不能固定 0。
- **真机/模拟器**：K3 V2 主链路已实测（§3.7）；V1/Tmax/Xmax/2in1 仍无设备，相关判断为源码推导；M 空间写入未验。
- **GitHub**：本轮先处理 #1–#17；随后仓库新增第二轮审核 Issue **#18–#40（23 项）**，除与本轮重叠的断连特征值清理（#22）、connectType 持久化（#19）、写入互斥/捕获态清理（#39 部分）等外，**其余未在本轮修复**。本轮只推送已真机验证的 #1–#17 修复，并按 Issue 逐条回复「已修/部分/待第二轮」，**不关闭 Issue**（等更多真机回归）。

---

## 6. 变更文件清单（本轮）

- 协议/编码：`protocol/HjProtocol.ets`、`HjKeyEvent.ets`、`HjSelfTest.ets`、`XiaoyaoModel.ets`、`XiaoyaoCodec.ets`、`EditModel.ets`、`EditCodec.ets`、`XyPresetBridge.ets`、`XiaoyaoSelfTest.ets`、`EditSelfTest.ets`、`XyPresetBridgeTest.ets`
- 预置/存储：`mapping/PresetCodec.ets`、`PresetSelfTest.ets`、`MappingTypes.ets`、`common/EditStore.ets`
- 传输/生命周期：`ble/HjBleCentral.ets`、`ble/HjSession.ets`、`common/HjConst.ets`、`common/XyUuids.ets`、`common/SettingsStore.ets`、`common/AppConst.ets`、`common/DeviceCapability.ets`、`entryability/EntryAbility.ets`
- 页面/视图：`pages/EditorPage.ets`、`InputPage.ets`、`DevicePage.ets`、`DiagnosePage.ets`、`AboutPage.ets`、`Index.ets`、`PresetPage.ets`、`SettingsPage.ets`；新增 `view/Toast.ets`、`PageContainer.ets`、`EditorWidgets.ets`、`Dialogs.ets`、`EditorOverlays.ets`；`view/Widgets.ets`；新增 `editor/EditorConfigTable.ets`
- 资源：`resources/base/element/color.json`、`resources/dark/element/color.json`
- 文档：`docs/01`、`03`、`09`、`11`、`12`、`15`、`16`（状态）；`README.md`、`HANDOFF.md`；本文件
- 仓库卫生：`.gitignore` 增加 `.cache/`（DevEco 检查生成的 tsbuildinfo）；**提交不包含**本机签名 `build-profile.json5`、构建改写的 `oh-package-lock.json5`、`re/` 符号链接与 `.cache/`
