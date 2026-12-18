# 真机接续工作手册（Handoff）

> 本仓库是「HandJoy K3 键鼠 → 鸿蒙端工具」的完整工程与文档。
> 目标：在一台**能连真机**的电脑上继续完成「逍遥模式写入」的真机验证与编辑器开发。
> 最后更新：2026-12-18（统一设备模型最终改造 P0–P4 已落地与真机 D4 验收，见 [docs/35](docs/35-unified-device-refactor.md) §6；上一轮 UI 重设计与 D4 联调见 [docs/34](docs/34-ui-redesign.md) §13–§16）

---

## 0. 获取代码

**GitHub 私有仓库（推荐）**

```
https://github.com/wenbin-wb/handjoy-k3-hos
```

```powershell
git clone https://github.com/wenbin-wb/handjoy-k3-hos.git handjoy-k3
```

> 仓库是 **private**：新机器需用同一 GitHub 账号（`wenbin-wb`）登录，或在仓库 Settings → Collaborators 里加协作者。
> 本机已配置 git 凭据（Windows 凭据管理器 `git:https://github.com`），可直接 clone / push。

**离线方式**

| 方式 | 命令 |
|---|---|
| bundle（工作区根目录，约 6.2 MB） | `git clone handjoy-k3-hos-v2-<时间戳>.bundle handjoy-k3` |
| 直接拷贝工作区 | 会把 `re/`（反编译产物）与 `tools/`（工具二进制）一起带走，约 300 MB；离线最省事 |

> 仓库**不含**签名配置：每台机器首次构建前执行下方第 2 步。

## 0.1 一分钟上手

```powershell
# 1) 环境：DevEco Studio 26（含 SDK API 26）+ devecocli + Node（DevEco 自带）
devecocli --version              # 期望 1.3.x

# 2) 首次配置签名（每台机器各自生成，仓库里不含任何凭据）
devecocli auth login
cd .
devecocli signature generate --product default

# 3) 构建 + 安装到真机
devecocli build
devecocli run --device <真机序列号>     # devecocli device list 查看
```

> 仓库里的 `build-profile.json5` 已**移除 signingConfigs**（本机签名路径/口令不入库）；本地签名材料可参考 `build-profile.local.json5.example`（示例不含真实口令）；**只能**把其中 `app.signingConfigs` 合并进 `build-profile.json5`，`build-profile.local.json5` 不会被仓库/构建自动读取。
> 若 `devecocli build` 报签名相关错误，先执行上面第 2 步。
>
> 生成签名后该文件会被本地修改。想让 `git status` 保持干净，可执行：
> ```powershell
> git update-index --skip-worktree build-profile.json5
> ```
> （`dist/` 也未入库：包是用旧机器证书签的，换机必须重签。）

---

## 1. 仓库里有什么

| 路径 | 内容 |
|---|---|
| **仓库根即 DevEco 工程**（ArkTS / Stage 模型 / API 26）：`entry/`、`AppScope/`、`hvigor/`、`build-profile.json5` 等直接位于根目录；`docs/`、`re/`、`tools/` 与之平级。入口 `entry/src/main/ets/pages/Index.ets` |
| `docs/01-ble-protocol.md` | BLE 设备协议（0x67 帧、22 上行命令、9 下行命令、键值体系） |
| `docs/03-mapping-model.md` | 映射数据模型（`.d` JSON schema、控件类型、引擎） |
| `docs/04-harmonyos-capability.md` | 鸿蒙能力调研（注入不可行的官方依据） |
| `docs/archive/06-复核报告.md` | 早期两轮独立复核过程（已归档：缺陷全修，方法论沉淀进 `tools/`） |
| `docs/07-hos-app-standards.md` | 鸿蒙规范落地清单 |
| `docs/archive/08-firmware-oad.md` | 固件升级协议（已归档：本仓只读不写，理由见 docs/14 §2 第 5 条） |
| `docs/09-mapping-presets.md` | 映射预置数据层 |
| **`docs/11-xiaoyao-protocol.md`** | **逍遥模式协议**：0x2000 服务族、分块写入、指令流 opcode、坐标/键码换算、回读 |
| **`docs/12-realdevice-verification.md`** | **真机验证报告（P0）**：实测值、完整十六进制、返回码、12 项缺陷修复、未通过项 |
| **`docs/13-interaction-redesign.md`** | 编辑器 1:1 复刻全记录（四轮复核、已知偏差速查） |
| **`docs/14-android-parity-audit.md`** | **安卓功能迁移盘点**：已实现 9 域逐项对照、平台不可行 8 类、原版死代码 9 处、待补 2 项、已知差异 8 条 |
| **`docs/15-android-alignment-audit.md`** | **代码级对齐审核**：编码器已逐字节一致，但发现 12 项接线/对齐缺陷（高 5 中 7，已建 13 个 Issue）；**本轮未改代码**，修复按 Issue 逐项进行 |
| `docs/shots/` | 模拟器截图（含 58/58、40/40 自检、预置编码字节数） |
| `docs/shots/realdevice/` | **真机截图与取证**（连接/回读/自检/界面改版、A 空间 225 字节十六进制、导出日志） |
| `dist/entry-default-signed.hap` | 本机签名产物（见 §5 注意事项） |

**未入库（体积/敏感，需要时手动补齐）**

| 路径 | 状态 | 说明 |
|---|---|---|
| `apps/android/zhiwan_1.30.3.3326.apk` | ✅ **已入库** | 新版基准 APK（35.9 MB，`1.30.3.3326_204c3bc`，`com.zz.a`） |
| `apps/android/zhiwan.apk` | ✅ **已入库** | 早期归档 APK（21 MB，`1.30.2.1839_1552488`，`com.sta.mz`） |
| `re/` | ❌ 不入库 | 反编译产物（约 130 MB：jadx 源码、apktool 资源、DEX），完全可再生产 |
| `tools/jadx/`、`tools/*.jar` | ❌ 不入库 | jadx/apktool 二进制（约 145 MB），脚本按需下载 |

**重建方式（新克隆 / 换机后的第一件事）**：

```bash
pwsh -File tools/decompile.ps1      # Windows
bash tools/decompile.sh             # macOS / Linux（Git Bash 亦可）
```

自动定位 JDK、按需下载工具、反编译出 `re/android/jadx`、`re/android/apktool`、`re/android/jadx_extra`，并校验产物；
`--skip-download` 用本地已有工具，`--dry-run` 只打印命令不写不删。
也可从旧机器直接拷 `re/` 整个目录（等效）。详见 `tools/README.md`。

---

## 2. 现在做到哪一步（能力矩阵摘要）

| 能力 | 状态 |
|---|---|
| BLE 连接 / 自动重连 / 设备信息 | ✅ **真机验证**（Pura 80 Pro+ / K3，固件 8.5 / IC 17 / 序列号已读出） |
| 扫描与设备发现 | ✅ **真机验证**（修复了「空过滤器报 401」与「已连接键盘不广播」两个阻断缺陷） |
| 输入诊断（键盘可视化 / 鼠标 / 摇杆 / 原始帧） | ✅ 模拟器验证，真机未逐项验 |
| HID 模式切换（让键盘当普通蓝牙键盘） | ✅ **真机验证**：离开编辑器回 HID；编辑器退后台 HID / 回前台 CONFIG（日志确认） |
| 映射预置浏览 / 解析 / 导入导出（5 份原厂预置） | ✅ 自检 40/40；真机自检全通过 |
| **逍遥模式：映射写入外设** | ✅ **真机验证（2026-12-15）**：读 A（225B/22 控件）→ 原样写回 → 回读 225B **diff 0**；写后设备 A 与原始备份逐字节一致 |
| **回读备份** | ✅ **真机验证**：A 空间 225 字节、22 个映射控件；M 空间读取失败（`2900099`，未确认原因） |
| 写回 / 写预置 / 编辑器写入 | ✅ 编辑器写入 A 真机通过；写预置/本地存档真机未逐项验 |
| 固件信息读取 / 升级 | 只读，不写入（K3 不上报电量） |
| 手机/平板版式 | 手机真机已验证（1276×2848）；平板/2in1 未验（2in1 暂未声明支持，见 #46） |
| 界面文案 | ✅ 已按安卓原版用词改为玩家可读；技术细节收进「专业模式」开关 |

---

## 3. 真机接续步骤（按顺序做，每步都有记录点）

### 3.1 先验证「能读」
1. 打开 App → 同意隐私 → 授予蓝牙权限
2. 首页扫描 → 连接 `HJ K3`
3. 设备页确认：协议显示 `V1（0xFF00）` 或 `V2（0xFFF0）`；「设备侧设置」副标题显示协议
4. **记录**：型号/固件版本/IC/序列号（截图或复制诊断日志）

### 3.2 再验证「逍遥通道是否存在」
1. 进入「映射配置」页
2. 看「外设映射通道」：应为 `逍遥模式可用`
3. **记录**：剩余空间、当前压枪档、压枪参数

### 3.3 回读（只读，零风险）
1. 点「回读槽位 A」→ 记录长度与十六进制
2. 点「回读槽位 M」→ 记录长度与十六进制
3. **把两段十六进制发回**（这是校准编码器最关键的输入）

> 若回读为空：可能是 MTU 限制或设备需要先触发。试：先连接后等 2s 再回读；或在「诊断」页看 `xy` 日志。
> 回读结果会自动存本地备份（`设置` 里可重置）。

### 3.4 写回同包（最低风险写入验证）
1. 回读成功后，点「写回 A 套」（写的就是刚读到的字节）
2. **记录**：返回码（0 成功；-2 超时/写失败；-3 超长；-4 无通道）
3. 再回读一次，与备份逐字节比对

### 3.5 写入预置（真正目标）
1. 「映射配置」→ 从预置写入 → 选预置 → 槽位 A/M → 填 gameId → 写入
2. 再回读一次比对
3. 切 HID 模式（设备页）→ 系统蓝牙配对 → 进游戏实测
4. **记录**：是否生效、哪些控件不对、设备剩余空间变化

### 3.6 采集日志
- 诊断页 →「复制日志」→ 粘贴回传（含 `xy`/`gatt`/`protocol` 分类）

---

## 4. 已知风险与不碰的边界

1. **写坏映射**：写前自动备份（回读）、写后校验；若写坏可写回备份或切另一槽位。
2. **不要把 A 套写到 M 套**：界面按槽位选择，写回使用对应备份。
3. **固件升级**：**不要做**。`docs/archive/08-firmware-oad.md` 显示原版无回读校验、无断点续传、≥99% 错误会当成功。
4. **gameId 未知**：原版来自云端题库；当前手填。可从回读包**第 6 字节**反推（勾选「手动 hex」查看）。
5. **A/M 语义未确认**：文案是「两套可切换配置」，真机验证后再定 UI 文案。

---

## 5. 构建/安装常见问题

| 现象 | 处理 |
|---|---|
| `install sign info inconsistent` | 本机签名与旧包不一致：`devecocli run --uninstall` 或 `signature generate --force` |
| 构建报 `signingConfigs` 缺失 | 执行 §0 第 2 步生成签名 |
| 安装失败提示 SDK | 确认真机为 HarmonyOS 6.x/7.x（API 26）；低版本需下调 `compatibleSdkVersion` |
| `dist/*.hap` 装不上 | 该包是用**旧机器证书**签的，换机请重新 `devecocli build` 生成 |
| 扫描不到设备 | 权限已授予？蓝牙已开？设备处于 BLE 模式（不是 HID 模式）？ |

---

## 5.1 GitHub 推送排障（本机实测）

若 `git push` 报 `OpenSSL SSL_connect: SSL_ERROR_SYSCALL in connection to github.com:443`，而 `git ls-remote` 正常：

```powershell
# 本机可用的组合（代理 127.0.0.1:7897 + HTTP/1.1 + 关闭 Expect: 100-continue）
git -c http.proxy=http://127.0.0.1:7897 -c https.proxy=http://127.0.0.1:7897 `
    -c http.version=HTTP/1.1 -c http.extraHeader="Expect:" push origin main
```

原因：代理对大 POST 的 `Expect: 100-continue` 处理不兼容；关掉即可。拉取/克隆不受影响。

**2026-12-13 夜补充（不依赖代理的直连排障，实测有效）**：
代理软件没开时（7897 不监听），github.com 可能被本地 DNS 缓存钉在坏 IP（57.155.223.240）上。
修复组合：`ipconfig /flushdns` 刷缓存 → `Resolve-DnsName github.com -Server 223.5.5.5`（阿里 DNS）
拿到好 IP（当时是 20.205.243.166，会漂）→ 确认 `Test-NetConnection 20.205.243.166 -Port 443` 通
→ 直接 `git push`（无需代理，HTTP/1.1 + 关 Expect 仍建议带上）。认反复失败时报
`Authentication failed` 多为网络被打断的假象，换回好 IP 即消失。

## 6. 接下来该做什么（建议顺序）

> **2026-12-15 修复轮**：GitHub Issues `#1`–`#17` 已按安卓一手源码修复/收口，新增回归自检（当时 协议 100、逍遥 80、预置桥接 54、
> 宏 55、编辑器 62、预置 33）与 225B 回读夹具逐字节回归；`devecocli build` 成功、`check lint` 0 error、`check arkts` 0 error。
> **2026-12-16 第四轮（#48–#82）**：自检 协议 102 / 逍遥 90 / 桥接 54 / 宏 79 / 编辑 87 / 预置 34；`check lint` 0 error / 10 warning；`check arkts` 0 error / 58 文件 / 21 warning；明细见 `docs/22-fourth-round-report.md` 与 docs/18 文末勘误。
> **2026-12-16 第五轮（#83–#86）**：预置 34→65（CatalogModel 27 + CatalogSync 4）、内置预置库 37（16 预置/8 游戏）、`check lint` 0 error / 9 warning、`check arkts` 0 error / 65 文件 / 22 warning；新增 catalog/、HelpPage、SafeArea 等，明细见 `docs/23-fifth-round-report.md`；iOS 对照见 `docs/24-ios-parity-audit.md`。
> **2026-12-18 统一设备模型最终改造（docs/35）**：DeviceHub 统一 BLE/USB 当前设备；首页一张当前设备卡；预设/编辑器/输入测试/设置/设备页全部收口；D4「推荐→写入→D4 当前配置本地副本→微调→再发送」真机闭环；能力矩阵自检 16/16。同轮修复 16 份内置预置缺 direction/mouse、副本名冒号非法、USB 上下限 300→500。**K3 BLE 真机写入本轮未复验**（见 docs/35 §6.7）。
> **2026-12-18 末期 游戏优先方案库（docs/36）**：选方案改为「一级 8 张游戏卡片 → 二级 官方预设只读 + 该游戏的我的配置」；官方预设只能「复制并微调」成 `我的配置` 副本（带 `mapping.game`）；「未归类我的配置」+ 改所属游戏；对齐背景截图按游戏包名分开存（`editor_bg_uri_by_game_<pkg>` / `editor_bg_<pkg>.png`），切游戏自动换图；删掉编辑器里直接载入官方预置的旁路。真机 D4 走查见 docs/36 §8。
> **2026-12-17 K3 真机验证（docs/33）**：已装 12:40 构建，K3 V2 在线；推荐配置去技术词/确认框比例提醒/压枪档命名/帮助 4 步/编辑器菜单/诊断页自检（105·54·79·89·49）通过；`helpVisible` 遮挡物理键用户确认；仓库已 **PUBLIC** + 启用 GitHub Pages → 在线同步「更新成功 16 项」→「已是最新」。未验写入类（当前生效方案刷新/saveAuto/引导卡）。下一步：用户新开会话重做 UI。
> **2026-12-17 第九轮（幽眼 USB 静态补齐）**：K5/K6/K7 连发周期公式 `(50-freq)*5`（type20/type7）；USB 宏 10 槽/300B（`MacroStore`/`MacroCodec` 可选参数，BLE 默认不变）；K6 音频反向/麦克风 UI；Youyan 自检 49。剩余缺口见 `docs/32`。
> **2026-12-17 第八轮（幽眼 USB；基于新基准 1.30.3.3326）**：新增 `protocol/YouyanProtocol.ets`、`ble/YouyanUsb.ets`、`ble/YouyanSession.ets`、`pages/YouyanPage.ets`（首页「USB 幽眼」入口）；D4（USB AOA 259）+ K5/K6/New K5（USB Host 387/388/389）；USB 包头版本字节 3/4（`XiaoyaoCodec.headerVersion`）；Youyan 自检 45；明细见 `docs/31-round8-youyan-usb.md`。
> **2026-12-17 第七轮（无 Issue 收尾）**：预置 65→70（同步 4→9，总预算/取消纯逻辑自检）、编辑器 87→89（第六轮 saveAuto 回归）；在线检查总超时 60s + 取消按钮 + 防重入；缓存读取异步化；诊断细节按专业模式分层；删 3 个未使用导出；iOS 独有协议项评估见 `docs/26-ios-only-protocol-review.md`，本轮明细见 `docs/27-round7-followup.md`。
> **本轮没有真机/模拟器**——以下真机项仍须按原顺序验证。逐项说明见 [docs/17-fix-round-report.md](docs/17-fix-round-report.md)。
> 关键待真机回归：V1 写通道/通知、V2 按型号通知（K3 仅 FFF3，Tmax/Xmax 仅 FFF2）、写入超时与重试、K3 压枪写入、
> 退后台切 HID/回前台恢复 CONFIG、编辑器 dirty（返回/切换数据确认）、截图透明度与比例提示、保存成功引导的「去设备测试」往返。
> 宏：**第四轮 #82 已实现最小可用宏编辑**（宏库随 mapping 存储、动作编辑/绑定 type23、保存映射后按 acv 顺序写 0x2100，真机写成功）；终止键/runMode 不进字节。M 空间写入真机已验证（#80，见 docs/22）。

> 真机验证已完成 P0-1～P0-3（详见 [docs/12-realdevice-verification.md](docs/12-realdevice-verification.md)）。
> **写入类操作一项都还没执行**，A 空间备份已就绪（225 字节）。

| 优先级 | 任务 | 说明 |
|---|---|---|
| **P0** | 写回同包（最低风险首次写入） | 备份已就绪；写入后自动回读比对，差异须为 0。见 docs/12 §9.1。修复轮后写包改用真实设备画像（deviceType/固件/策略），写入失败会显示中文原因 |
| P0 | 查清 M 空间读不到的原因 | 返回 `2900099`；先用安卓原版确认 M 是否有内容，再决定是否排查读法 |
| P0 | 真机复测编辑器（键盘事件生成按键） | 真机已验证「进入编辑切配置模式、按键帧到达 App、4 键生成 4 控件」；外观与面板后续重写过，需真机复走一遍（模拟器已全量验证） |
| P0 | 真机回归本轮改动 | V1/V2 通道与通知、5s 超时/重试、压枪门禁、退后台/回前台 CONFIG、编辑器 dirty 与保存引导、截图比例弹窗；清单见 docs/17 §5 |
| P1 | 宏编辑器 UI | 第四轮 #82 已实现最小可用：宏面板/宏库/绑定/0x2100 下发（自检 79 项）；设备端实际生效与全局 macro_touch.d 导入导出待补（docs/22 §4） |
| P1 | 键位槽写入回执 | 源实现 CMD152 有回包（`z1/aey.java`，`payload[1]`=槽位）；现在已解析为 `CJZC_SET_ACK`，设备页显示槽位写入回执（真机待验） |
| P0 | M 空间读取复测 | 读法已修（直接读）且 A 空间真机验证通过（22 控件载入编辑器）；M 空间待下次连真机复测 |
| P2 | 写入前空间检查 | 0x2006 已按 SINT16 解析（2 字节）；原版从不主动读空间，真机值仍可能为 -1，写入失败以返回码为准 |
| P2 | 固件升级 | 协议已逆向，风险高，需断电/CRC 保护联调；**不要做** |
| P3 | 2in1 支持 | 暂不声明（`deviceTypes` 仅 phone/tablet，避免 2in1 不支持的窗口 API 编译告警，见 #46） |

**已完成的里程碑**：真机连接与设备信息、通道探测、A 空间回读（含完整 225 字节十六进制取证）、
12 项真机缺陷修复、界面去术语 + 专业模式开关、门禁（build 0 告警 / lint 0 error / 自检全绿）、
Issue #1–#17 静态对齐修复轮（构建/自检通过，真机未复测）。

### 6.1 编辑器复刻现状（2026-12-13，两轮独立复核后）

- 键位编辑器已按安卓源码复刻：按键盘的键生成透明圆形按键（APK 原图）、拖动、点击开两栏设置面板；
  左栏功能项与说明文案逐字取自 `z1/acj.java`；各类型专属控件对照 `DragViewConfigKey*Utman.java`。
  完整依据与未对齐清单见 **docs/13 §11**（两轮复核：第一轮 24 处偏离已修，第二轮抽查主体通过）。
- 关键根因修复：连接方式 0/1 语义此前标反（0=HID、1=配置模式），进入编辑器现在写 1、退出写 0，
  真机日志验证按键帧（FFF3）到达 App。
- ArkUI 大坑（已两次踩到，**写面板必看**）：`@Builder` 参数按值传递，状态变化后不刷新；
  需要刷新的必须用 `@Component + @Prop`（见 `view/EditorWidgets.ets` 的 SegBtn/DirKeyCell 与 `view/Widgets.ets` 注释）。
  面板读嵌套对象字段的方法必须手动读 `renderTick` 建依赖，否则不重算。
- 2026-12-16 第四轮后 lint warning 9 条（`Widgets` 5、`EditorWidgets` 2、`EditorToolbar` 1、`EditorMacroPanel` 1，均为 `@Component + @Prop`/插槽必需，注释已说明）；`check arkts` 0 error / 65 文件 / 22 条声明型 warning。

---
## 7. 代码地图（改代码从这里进）

```
entry/src/main/ets/
├── protocol/
│   ├── HjProtocol.ets        # 0x67 帧 + 22 条命令解析
│   ├── XiaoyaoModel.ets      # 逍遥模式数据模型
│   ├── XiaoyaoCodec.ets      # 指令流编解码（80 项自检内嵌说明）
│   ├── XyPresetBridge.ets    # .d 预置 → 设备模型（54 项自检）
│   └── *_SelfTest/Test.ets   # 自检（诊断页直接展示）
├── ble/
│   ├── HjBleCentral.ets      # GATT + 逍遥通道（写 0x2102 / 读 0x2102·0x2103 / 空间 0x2006 SINT16）
│   └── HjSession.ets         # 状态中枢（多页订阅 + 前后台 CONFIG/HID 生命周期）
├── pages/
│   ├── Index.ets             # Navigation 宿主 + 首页（安卓式：选设备 → 连接 → 键位设置）
│   ├── DevicePage.ets        # 设备信息 / HID 切换 / 键位槽读+录制写入 / 压枪（仅 V2 type 3/6）
│   ├── EditorPage.ets        # ← 键位编辑器（安卓 1:1：按键盘生成按键/拖拽/两栏设置面板/飞行删除交互/
│   │                         #    切换数据=读取A/M+存档载入+官方预置/更多=保存到A（M 只读）等）
│   ├── InputPage.ets         # 设备测试（对照 HjDevTestActivity，进出切配置模式）
│   ├── PresetPage.ets        # 预置浏览与导入导出
│   ├── DiagnosePage.ets      # 全部自检 + 日志（入口在设置页高级选项，仅专业模式）
│   ├── HelpPage.ets          # 使用必看 / 快捷键速查（第五轮 #86）
│   └── SettingsPage.ets      # 主题/保活/开发者选项
│   └── (mapping/) CatalogModel.ets / CatalogSync.ets  # 静态游戏库 + 在线同步（#84）
│   （MappingPage 已删除：自创的读写工作台，功能并入编辑器，见 docs/13 §11.7）
├── view/                     # 公共 UI：Widgets / Toast / PageContainer / EditorWidgets / Dialogs / EditorOverlays
├── editor/                   # 编辑器纯逻辑表（EditorConfigTable）
├── common/                   # 常量、日志、设置、断点、权限、能力矩阵、EditStore（映射存档）
└── service/KeepAlive.ets     # 蓝牙长时任务
```

---

## 8. 交接时需要回传的数据（给下一位开发者/会话）

> **以下 1～5 项已在 2026-12-13 真机取得，见 [docs/12](docs/12-realdevice-verification.md)；6 项待取。**

1. ~~设备信息~~ → 已取得：HUAWEI Pura 80 Pro+ / HarmonyOS 7.0.0.111 / API 26；键盘 `HJ K3       F**`，
   固件 **8.5**、IC **17**、序列号 **3110***0581**、镜像 B、K3 不上报电量
2. ~~协议代际~~ → 已取得：**V2（0xFFF0）**
3. ~~逍遥通道~~ → 已取得：主通道 + 原始通道均存在；压枪档 0、参数 `00 00 00 00`；
   **剩余空间原版从不读取**（非故障）
4. ~~回读 A/M 十六进制~~ → A 空间 **225 字节已取证**（`docs/shots/realdevice/slot-A-readback-225B.txt`）；
   **M 空间读不到**（`2900099`）
5. ~~写回/预置返回码~~ → **写入尚未执行**，无数据
6. 诊断日志 → 已导出 1 份（`docs/shots/realdevice/hj-diag-*.log`），后续写入验证需再取
7. **新增待查**：M 空间为空还是读法不对；gameId 真实来源；写入后设备实际表现

## 0.0 ⚠️ 迁移须知（2026-12-15 重写过 git 历史）

为了让仓库不再携带 130 MB 的反编译产物，2026-12-15 用 `git filter-repo` **重写了全部历史**，
把 `re/` 从所有提交中彻底移除（只保留 `apps/android/zhiwan.apk`）。因此：

- **所有旧 clone 已与远端不兼容**：不能 `git pull`，必须**重新 clone**。
- 旧历史完整备份在 `C:\Users\wenbi\handjoy-backup-20261215-111834.bundle`（134 MB，
  `git bundle verify` 已验证），需要找回旧提交时可用它。
- 新 clone 后先跑 `bash tools/decompile.sh`（或 `pwsh -File tools/decompile.ps1`）
  重建 `re/`，否则 `docs` 里的 `文件:行号` 引用无法核对。
- GitHub 的仓库体积统计（`134 MB`）会滞后：服务端旧 pack 需等其自动 GC，
  历史本身已经不含 `re/`（`contents/re` 返回 404 可验证）。
