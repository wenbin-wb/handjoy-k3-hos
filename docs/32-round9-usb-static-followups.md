# 32 · 第九轮：静态补齐幽眼 USB 剩余项（无真机；iOS + Android 1.30.3.3326 对照）

> 触发：用户「暂时不方便 D4 真机验证，先静态参考 ios 和安卓新包完成剩下的工作」。
> 无真机；全部按新基准 Android `1.30.3.3326` 源码 + iOS 4.4.35 反汇编（docs/26/29）静态对齐。
> 本轮只补 docs/31 §5 里「静态可做、风险可控」的项；**没有**改 BLE 现有行为（默认参数不变）。

## 0. 本轮做了什么（对照新包源码）

### 0.1 K5 / K6 / K7 的连发周期公式（`z1/zc.java` 新分支）

新包 `KeysConverter`（`zc`）对 `isK5K6K7()` 设备（387/388/389）改用新公式：

- **type 20（辅助射击）**：`(50 - freq) * 5`（旧/其它设备 `(10 - freq) * 2`）。
- **type 7（连点/自动点击）**：`(50 - freq) * 5`（旧/其它设备 `a(freq)` = `Math.round((((10-freq)/9)*1970+30)/10)`）。
- 具体行：`zc.java:112`（鼠标分支 type20）、`:176`（鼠标分支 type7）、`:262`（键盘分支 type20）、`:477`（键盘分支 type7）
  —— 都是 `if (this.h.isK5K6K7()) aajVar.a((50 - freq) * 5) else ...`。

实现：`XiaoyaoCodec.isK5K6K7(dev)`、`freqByte(dev, k)`、`repeatFreqByte(dev, k)`；`keysPart` 中 type20/type7（鼠标+键盘）改用它们；
`periodRaw >= 0` 解码回显优先不变。**D4（259）、K3 等仍走旧公式**（`isK5K6K7` 仅 387/388/389）。

### 0.2 USB 宏上限：10 槽 / 300 字节（旧代码按 BLE 5 槽 / 250B 拦）

新包依据：`z1/acx.java:32` `MacroKeyBean.MACRO_KEY_LIMIT = isUsbDevice() ? 10 : 5`；
`aby` 缓冲 `aej(300)`（USB 不经 `adl` 的 250B 限制）。

- `MacroStore.collectDeviceMacros(mapping, slotLimit = 5)`、`validateForWrite(mapping, slotLimit = 5, byteLimit = 250)`、
  `plansForWrite(mapping, screenMin, slotLimit = 5)`：新增可选参数，默认值 = 原 BLE 行为（K3 编辑器/预置页调用不变）。
- `MacroCodec.validate(macro, byteLimit = 250)`：新增可选 `byteLimit`；错误文案按上限说明。
- `pages/YouyanPage.ets` 的「写入幽眼」改用 `YouyanConst.K5_MACRO_SLOTS=10`、`YouyanConst.USB_MACRO_BYTES_MAX=300`；
  宏编码长度检查由裸 `300` 改为常量。
- 注意：**`EditorPage` / `PresetPage` 的 BLE 校验仍是 5 槽 / 250B**（未改，避免影响 K3）；USB 页面用独立参数。

### 0.3 K6 的音频反向 / 麦克风音量 UI

`YouyanSession` 已有 `writeAudioReverse/readAudioReverse/writeMicVolume/readMicVolume`（4,119/4,120 / 4,121/4,122），
本轮 `YouyanPage` 补：K6 显示「开启/关闭音频反向」按钮、麦克风音量输入 + 发送（值来自 `readInitial` 的 4,120 / 4,122 回包）。

### 0.4 自检

`YouyanSelfTest` 增 4 条：K5 freq=5 → 225、K3 freq=5 → 112、type20 周期 K5 225 / K3 10、`isK5K6K7` 五值；
Youyan 45 → **49**。其余套件不变（Hj 105 / Xiaoyao 90 / Bridge 54 / Macro 79 / Edit 89 / Preset 70）。

## 1. 仍剩余（未做；按重要性）

以下均来自新包 `zc.java` 与旧实现 `XiaoyaoCodec` 的差异，属「**结构性扩展**」，本轮未改：

| # | 新包内容 | 影响 | 为什么本轮不做 |
|---|---|---|---|
| G1 | **opcode 240/241 的 USB v3 新编码**：`zc.java:198,248,271,300,329,413,483,506` 等 —— 对 `isUsbDevice() && version >= 8.10.10` 的 type 1/8/10/17/24 等改用 `240/241 + ...` 新格式（含 upmouse/delay/withShoot）| **K5/K6 映射写入的按键字节与旧格式不同**；D4 USB 若固件 ≥8.10.10 也受影响 | 需要逐个 type 对照 + 解码/往返自检 + 设备帧夹具；没有真机无法验证。**当前 K5/K6 写入映射前需先确认设备固件或等 G1 完成** |
| G2 | **WithShoot 属性**（`zc.java:637-664`，`a(WithShootAttribute…)`）：K5/K6/K7 在 onDown/onUp 后追加 `[Space][i][index]…` / `[RightCtrl]…` / `[Up]…` | 辅助射击与开火联动（新功能） | 模型（`XyKey`）无 `withShoot` 字段；需模型/桥接/编辑器 UI 全链 |
| G3 | **type 23 多宏 ID**（`zc.java:198-210`）：USB ≥8.11 时 `for macroId in macroIds` 逐个写 `[KMC_RIGHT_WIN][a2][macroIndex]` | 一个按键绑定多个宏 | 模型只有单个 `macroId`；需 `macroIds` 数组 + 解析/桥接 |
| G4 | **新按键类型 26/27 与 24**（`zc.java:229-247, 318-343`）：type26 `[?,2,key,4,0,0,point,dt1,dt1+dt2,dt1+dt2+dt3]`、type27（`c.d` 新版本）等 | 新控件类型 | 模型 `TYPE_MAX=23`；编辑器无对应 UI；需先确认 UI 语义 |
| G5 | **键码映射扩展**（`zc.java:584-635`）：keycode 28→240、29→241；type23 鼠标键 25/26/28/29/34..38 → 242..249；34..38→4..8 | 部分键的编码值 | 我们 `keyToDevice` 表未含新 keycode（`HjKeyEvent.KEY_KEY_CROSS_MOUSE=10009`、`KEY_GAME_HREO_CENTER=10010` 等）|
| G6 | `supportAi`/`detectTrigger`（`zc.java:90-93,555-560,574-578`：`globalctrl` 追加） | 新 AI 发现触发 | 模型无字段；无 UI |
| G7 | K5 写参数联动（`aga.a(yv)`）：发送 params 后自动写 4 档 K5 gun config（来自 type20 `support.k5Configs`）与鼠标回中延迟（`ahb`，固件 ≥8.8.199） | K5 一键写入时压枪/回中延迟同步 | `XyConfig.support` 只有 4 字节，没有 K5 4 档配置结构；需模型扩展 |
| G8 | 其余 K5/K6 命令 UI：1,33 四指支持、1,39 场景、1,66/67 屏幕缩放、1,32 旋转、1,40 K6 速度、1,38 压枪总开关、1,37 自动点击、1,36 施压、1,26 支持模式；1,30/31 指针响应 | 高级设置 | 协议 layer 大半已有 builder（`writeScene/writeScreenScale/writeSupportMode/writeAiMode/writeGundownEnable/writeReqAutoClick/writeReqForce/readK6Speed`）；UI 未接；无真机 |

## 2. 与 iOS 的静态对照结论

- iOS K5 的 `01 03/04/05/06` 工作间隔、`01 14` 回中延迟（iOS 为 u32 4 字节；新包 Android 为 1,20 的 4 字节 `[v0,v1,v2,0]` 24 位——两者同 cmd（0x0114），**字节布局一致（都是 4 字节，低 3 字节有效）**，我们按新包实现。
- iOS `01 1c/1d` 随机（iOS 16 字节 b2/b6… 复杂；新包 Android `ahv` 固定 16 字节模板 + value at byte 10）→ 我们用新包 Android 模板；iOS 的 XOR/位序不同，**不要混用**。
- iOS `04 71` 音量 / `04 72` EQ / `01 13` 辅助触控 / `02 49` 读设备类型 / `02 51` flash log 读取 —— 新包 Android 的 USB 命令表没有（新包是 04 75/76 音频开关、04 77/78 反向、04 79/7A 麦克风、2,81/2,82 flash log、1,65 ori）。**以新包 Android 为准**（AGENTS §2.1）。
- iOS 的 `writeK5GunConfig` 8B（`01 11 <idx> <gundownSwitch> <multiShootSwitch> <g0> <g1> <g2>`）vs 新包 Android `ags` 7B（`[idx,isSupport,isRepeat,power0..2]`）→ **不同**（iOS 多两个开关）；我们用新包 7B 结构。

## 3. 验证

```text
devecocli build → BUILD SUCCESSFUL，0 Error / 0 告警
devecocli check lint → 0 error / 9 warning
devecocli check arkts → 0 error（70 文件 / 22 warning）
Node 自检 → Hj 105 / Xiaoyao 90 / Bridge 54 / Macro 79 / Edit 89 / Preset 70 / Youyan 49
validate-catalog.py → ALL OK；build-catalog.py --check → OK；collect-audit-refs → 213 命中
```

## 4. 下一轮（真机可用后）

1. 真机做 docs/31 §6 清单（D4 AOA / K5 Host）。
2. 若 K5/K6 映射写入按键异常：优先做 **G1**（240/241 新 opcode），用真机回读或真机行为作验收。
3. G7（K5 写参数联动 gun/回中延迟）、G2/G3 视玩家需求。
4. 真机确认 `isK5K6K7` 周期公式与 type20 周期在设备上生效。
