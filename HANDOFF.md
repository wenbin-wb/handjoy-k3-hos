# 真机接续工作手册（Handoff）

> 本仓库是「HandJoy K3 键鼠 → 鸿蒙端工具」的完整工程与文档。
> 目标：在一台**能连真机**的电脑上继续完成「逍遥模式写入」的真机验证与编辑器开发。
> 最后更新：2026-12-12（v2.0.0）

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
| 直接拷贝工作区 | 含 `zhiwan.apk` / `re/` / `tools/` 二进制（见 §1 说明），体积约 300 MB |

> 仓库**不含**签名配置：每台机器首次构建前执行下方第 2 步。

## 0.1 一分钟上手

```powershell
# 1) 环境：DevEco Studio 26（含 SDK API 26）+ devecocli + Node（DevEco 自带）
devecocli --version              # 期望 1.3.x

# 2) 首次配置签名（每台机器各自生成，仓库里不含任何凭据）
devecocli auth login
cd hosapp
devecocli signature generate --product default

# 3) 构建 + 安装到真机
devecocli build
devecocli run --device <真机序列号>     # devecocli device list 查看
```

> 仓库里的 `hosapp/build-profile.json5` 已**移除 signingConfigs**（本机签名路径/口令不入库）。
> 若 `devecocli build` 报签名相关错误，先执行上面第 2 步。
>
> 生成签名后该文件会被本地修改。想让 `git status` 保持干净，可执行：
> ```powershell
> git update-index --skip-worktree hosapp/build-profile.json5
> ```
> （`dist/` 也未入库：包是用旧机器证书签的，换机必须重签。）

---

## 1. 仓库里有什么

| 路径 | 内容 |
|---|---|
| `hosapp/` | 鸿蒙应用（ArkTS / Stage 模型 / API 26）。入口 `entry/src/main/ets/pages/Index.ets` |
| `docs/01-ble-protocol.md` | BLE 设备协议（0x67 帧、22 上行命令、9 下行命令、键值体系） |
| `docs/02-touch-injection-protocol.md` | 原版手机侧注入链路（Android 专有，参考用） |
| `docs/03-mapping-model.md` | 映射数据模型（`.d` JSON schema、控件类型、引擎） |
| `docs/04-harmonyos-capability.md` | 鸿蒙能力调研（注入不可行的官方依据） |
| `docs/05-方案与使用说明.md` | v1 详细方案与使用说明 |
| `docs/06-复核报告.md` | 两轮独立复核 + 整改记录（§9/§10 为逍遥模式） |
| `docs/07-hos-app-standards.md` | 鸿蒙规范落地清单 |
| `docs/08-firmware-oad.md` | 固件升级协议（只读，未开放写入） |
| `docs/09-mapping-presets.md` | 映射预置数据层 |
| **`docs/10-v2变更与验收.md`** | v2 功能对照、验证矩阵、未实现项 |
| **`docs/11-xiaoyao-protocol.md`** | **逍遥模式协议**：0x2000 服务族、分块写入、指令流 opcode、坐标/键码换算、回读 |
| `docs/shots/` | 模拟器截图（含 58/58、40/40 自检、预置编码字节数） |
| `dist/entry-default-signed.hap` | 本机签名产物（见 §5 注意事项） |

**未入库（体积/敏感，需要时手动补齐）**

| 路径 | 说明 |
|---|---|
| `zhiwan.apk` | 原版 APK（21 MB），逆向输入 |
| `re/` | 反编译产物（137 MB：jadx 源码、apktool 资源、DEX） |
| `tools/` | jadx/apktool/cfr 二进制（145 MB），按 `tools/README.md` 可重新下载 |

补齐方式：从旧机器直接拷这三个目录，或按 `tools/README.md` 重新反编译 `zhiwan.apk`。

---

## 2. 现在做到哪一步（能力矩阵摘要）

| 能力 | 状态 |
|---|---|
| BLE 连接 / 自动重连 / 设备信息 | ✅ 模拟器验证 |
| 输入诊断（键盘可视化 / 鼠标 / 摇杆 / 原始帧） | ✅ 模拟器验证 |
| HID 模式切换（让键盘当普通蓝牙键盘） | ✅ 代码完成，**真机待验** |
| 映射预置浏览 / 解析 / 导入导出（5 份原厂预置） | ✅ 自检 40/40 |
| **逍遥模式：映射写入外设** | ✅ 编码器 58/58 + 差分 400 组 0 差异；**真机写入未验证** |
| 回读备份 / 写回 / 手动 hex 写入 | ✅ 界面完成，**真机回读未验证**（MTU/分包未知） |
| 固件信息读取 / 升级 | 只读，不写入 |
| 手机/2in1 真机版式 | 仅用「开发者选项→强制布局档位」验证 |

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
3. **固件升级**：**不要做**。docs/08 显示原版无回读校验、无断点续传、≥99% 错误会当成功。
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

## 6. 接下来该做什么（建议顺序）

| 优先级 | 任务 | 说明 |
|---|---|---|
| P0 | 回读真实包 → 校准编码器 | 用真机回读的 hex 与 `XiaoyaoCodec.encode()` 结果做差分，确认指令流语义（尤其 type 20/23 与 support 尾） |
| P0 | 验证 gameId 与 A/M | 从回读包头第 6 字节取 gameId；两个槽位分别读、分别写 |
| ✅ | 拖拽式映射编辑器 | 已完成：画布/拖拽/属性面板/按键捕获/存档/校验/写入 |
| P1 | 宏编辑器 UI | 编码器（55 项自检）与写通道（`writeXiaoyaoMacro`）已就绪，缺动作编辑界面与宏表存储 |
| P2 | 键位槽（CJCZ）写入 | 已实现：读取(CMD151) + 录制 7 键写入(CMD152)；设备回执未解析，需回读核对 |
| P2 | 固件升级 | 协议已逆向，风险高，需断电/CRC 保护联调 |
| P3 | 手机/2in1 真机版式 | 断点逻辑已就绪，需真机截图确认 |

---

## 7. 代码地图（改代码从这里进）

```
hosapp/entry/src/main/ets/
├── protocol/
│   ├── HjProtocol.ets        # 0x67 帧 + 22 条命令解析
│   ├── XiaoyaoModel.ets      # 逍遥模式数据模型
│   ├── XiaoyaoCodec.ets      # 指令流编解码（58 项自检内嵌说明）
│   ├── XyPresetBridge.ets    # .d 预置 → 设备模型（40 项自检）
│   └── *_SelfTest/Test.ets   # 自检（诊断页直接展示）
├── ble/
│   ├── HjBleCentral.ets      # GATT + 逍遥通道（写 0x2102 / 读 0x2001+0x2102 / 空间 0x2006）
│   └── HjSession.ets         # 状态中枢（多页订阅）
├── pages/
│   ├── Index.ets             # Navigation 宿主 + 首页
│   ├── DevicePage.ets        # 设备信息 / HID 切换 / 键位槽读+录制写入
│   ├── MappingPage.ets       # 逍遥模式主界面（回读/写回/预置写入/手动 hex）
│   ├── EditorPage.ets        # ← 映射编辑器（画布拖拽 + 属性面板 + 存档 + 写入）
│   ├── InputPage.ets         # 输入诊断
│   ├── PresetPage.ets        # 预置浏览与导入导出
│   ├── DiagnosePage.ets      # 全部自检 + 日志
│   └── SettingsPage.ets      # 主题/保活/开发者选项
├── common/                   # 常量、日志、设置、断点、权限、能力矩阵、EditStore（映射存档）
└── service/KeepAlive.ets     # 蓝牙长时任务
```

---

## 8. 交接时需要回传的数据（给下一位开发者/会话）

1. 设备信息：型号 / 固件版本 / IC / 序列号
2. 协议代际：V1 还是 V2
3. 逍遥通道：可用性 / 剩余空间 / 压枪参数
4. **回读 A、M 两个槽位的完整十六进制**
5. 写回/写入预置的返回码与写入后回读差异
6. 诊断日志（复制即可）
