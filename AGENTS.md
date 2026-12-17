# HandJoy K3 鸿蒙端项目规范（AGENTS）

> 本文件为仓库级工作规范，与用户全局 `AGENTS.md` 叠加生效；冲突时以全局第 2 节（R1–R8）为准。
> 终极目标：**让鸿蒙手机稳定、流畅用上 HandJoy K3 键鼠，并在交互体验与工程规范上超越原版安卓。**

---

## 1. 工程结构与分层边界

仓库根目录即 DevEco 工程根（ArkTS / Stage 模型 / API 26 / HarmonyOS 7.0）。

| 目录 | 职责 | 边界约束 |
|---|---|---|
| `entry/src/main/ets/common/` | 常量、日志、偏好存储、断点、权限、设备能力矩阵 | **禁止 import UI**；无魔法值 |
| `entry/src/main/ets/protocol/` | `0x67` 帧、逍遥模式编码/解码、宏模型、自检 | **禁止 import UI**；必须与安卓反编译源码逐字节对齐 |
| `entry/src/main/ets/mapping/` | `.d` 预置解析、内置预置库、桥接 | **禁止 import UI** |
| `entry/src/main/ets/ble/` | BLE 扫描/连接/GATT 读写（`HjBleCentral`）与会话中枢（`HjSession`） | 所有 BLE 调用必须 `try/catch` + 翻译 `BusinessError.code` |
| `entry/src/main/ets/view/` | 跨页通用 UI 组件（`Widgets.ets` 等） | 纯展示用 `@Builder`，需 `@Prop` 响应式刷新或插槽才用 `@Component` |
| `entry/src/main/ets/pages/` | `Navigation` + `NavDestination` 页面 | 只做「取状态 → 渲染 → 转发操作」，不写协议拼包与持久化细节 |

---

## 2. 核心对齐与防失效铁律

1. **协议与编解码唯一基准**：
   - 任何协议帧、特征值 UUID、坐标换算、键码表、编解码分支、默认参数，**唯一基准是 `re/android/jadx/sources/` 反编译 Java 源码**（若本地无 `re/`，先按 `tools/README.md` 从 `apps/android/zhiwan_1.30.3.3326.apk` 反编译；`apps/android/zhiwan.apk` 为旧版 `1.30.2.1839` 归档，仅作历史对照）。
   - 禁止凭「看起来合理」自行实现或修改协议逻辑；`docs/*.md` 与 `*SelfTest.ets` 仅作辅助，发现冲突时以 Java 源码为准。
2. **外设模式生命周期（防键盘死锁）**：
   - 进入键位编辑（`EditorPage`）或输入测试（`InputPage`）切换为配置模式（`HjConnectType.CONFIG = 1`）。
   - 退出页面（`aboutToDisappear`）**及应用退后台（`EntryAbility.onBackground`）**时，必须恢复 HID 模式（`HjConnectType.HID = 0`），避免玩家切回游戏时键鼠无响应。
   - 按键捕获必须校验按下帧（`ev.action === 1`），防止松手抬起误绑定。
3. **高危禁用边界**：
   - **固件升级（OAD）**：只读展示信息，**严禁写入**（原版无回读校验与断点续传，属不可逆高危操作）。
   - **M 空间写入（#80 真机实测后放开，2026-12-16）**：A/M 共用写入通道 `0x2102`，槽位由包头 `header[3]` 区分（A=1，M=2；`acv.java:276-281`、`abw.a(int)`、`acc:20`）。K3 真机已验：写 M（`0x2102` + header[3]=2）返回 0，回读 M（`0x2103`）225 字节逐字节一致，且 A 空间 225 字节保持不变；K3 写前读 M 返回 2900099（未初始化），写后即可读。**仍须**：写前确认弹窗明确会覆盖目标空间；A 路径保留写前备份；M 因可能读不到，写前读失败时按原版继续并在状态里明示「未能备份 M」（不得静默）；不要动 `0x2103` 写（只读通道）。
4. **自检红线**：
   - 禁止「照着当前实现回填 `*SelfTest.ets` 期望值」。编码器与解析器改动须与安卓参考实现或真机回读夹具（如 `docs/shots/realdevice/slot-A-readback-225B.txt`）逐字节比对。

---

## 3. UI 规范与组件统一性

1. **令牌化主题**：颜色、圆角、间距、字号、触控最小尺寸（`44vp`）一律使用 `$r('app.color.*')` / `$r('app.float.*')`，**严禁在 `pages/` 或 `view/` 新增硬编码 `#...` 色值**；支持浅色/深色/跟随系统。
2. **公共组件收归**：可复用控件（按钮组、信息行、状态徽标、弹窗）沉淀至 `entry/src/main/ets/view/`，禁止在单页内复制样板代码（如 `toast` 封装、响应式断点容器）。
3. **控制单文件体量**：新功能与改造禁止继续往 `EditorPage.ets` 堆砌，新增画布/面板/浮层模块应拆分为独立子组件。
4. **优先系统组件与官方能力**：开发过程多查阅鸿蒙官方文档与本机 SDK 声明，善用 `devecocli` 工具与相关 MCP；**优先采用系统组件与系统 API**（如 `Navigation`、`PhotoViewPicker`、系统断点/主题令牌等），避免重复造轮子。
5. **鸿蒙体验优先于机械照搬**：在协议 100% 对齐安卓的前提下，交互应适配鸿蒙系统特性（如用「相册游戏截图对齐 + 透明度/比例校验」替代安卓悬浮窗、玩家友好文案、调试信息收进「专业模式」）。

---

## 4. 仓库安全与交付门禁

1. **禁止入库项**：`build-profile.json5` 中的 `signingConfigs`（本机签名路径/口令）、`re/`、`tools/jadx/`、`tools/*.jar`、`dist/`。
2. **每次提交前必跑门禁**：
   ```powershell
   devecocli build
   devecocli check lint
   ```
   - `build` 须 0 Error / 0 告警；`lint` 须 0 Error（`Widgets.ets` 必要的 `@Component` 性能提示需保留注释说明原因）。
   - 修改 `protocol/` 或 `mapping/` 后，须运行对应 `*SelfTest` 并附实际输出。
