# 逆向工具链与复现

## 仓库里有什么、没有什么

| | 说明 |
|---|---|
| ✅ **入库** | `apps/android/zhiwan_1.30.3.3326.apk`（当前基准，`1.30.3.3326_204c3bc`，`com.zz.a`，35.9 MB）、`apps/android/zhiwan.apk`（历史归档，`1.30.2.1839_1552488`，`com.sta.mz`，21 MB）、`apps/ios/zhiwan_4.4.35.ipa`（14.9 MB） |
| ❌ **不入库** | `re/` 全部反编译与解包产物 —— 完全可由 `apps/` 重新生成，没必要在每次 `git clone` 时下载 |
| ❌ **不入库** | jadx / apktool 工具二进制（约 145 MB）—— 由脚本按需下载，或从旧机器拷贝 |

**换机器 / 新克隆后的第一件事**，重建反编译产物（docs 里所有 `文件:行号` 证据都依赖它）：

```bash
# Windows
pwsh -File tools/decompile.ps1

# macOS / Linux（Git Bash 也能跑）
bash tools/decompile.sh
```

脚本会自动：定位 JDK → 下载缺失的 jadx/apktool → 解包 APK → 反编译主 DEX →
反编译资源 → 解出 `assets/support/*.jar` 里的 dex 再反编译 → 校验产物。

| 参数 | 作用 |
|---|---|
| （无） | 缺工具时自动下载 |
| `--skip-download` / `-SkipDownload` | 只用本地已有工具（离线，或已从旧机器拷好） |
| `--dry-run` / `-DryRun` | 只打印将执行的命令，不写、不删任何文件 |

产物目录（均在 `.gitignore` 中）：

```
re/android/apk/         APK 解包（classes*.dex、assets、资源）
re/android/jadx/        主 DEX 的 Java 反编译 —— 核对代码逻辑用
re/android/apktool/     资源/布局/strings + smali —— 复刻 UI 与文案用
re/android/extra/       assets 内两个服务端 jar 里解出的 classes.dex
re/android/jadx_extra/  上面两个 dex 的 Java 反编译
re/ios/payload/         IPA 解压产物（Payload/ultraman1.app/）
re/ios/dump/            iOS 提取的 Info.plist / ObjC 符号 / 字符串等
re/ios/ghidra/          iOS Mach-O 反编译工程或导出伪代码
```

## iOS 参考产物（可选，对照交互/文案用）

iOS 包是编译后的 Mach-O，无法像 Android 一样一键得到可读源码；用下面的脚本做可复现的符号 / 字符串 / 本地化 / nib 清单提取：

```bash
bash tools/dump-ios.sh          # 解包 -> re/ios/payload，提取 -> re/ios/dump
bash tools/dump-ios.sh --dry-run
```

产物：`re/ios/payload/Payload/ultraman1.app/`、`re/ios/dump/{Info.plist.txt,strings.txt,objc-classes.txt,otool-ov.txt,lproj/,nib-classes.txt}`。
> **平台**：`otool -ov`、`objc-classes.txt`（461 个 App 类）、`Info.plist.txt`（plutil）仅 macOS 有；Linux/Windows 只能拿到 `strings.txt`、`lproj/`、`nib-classes.txt`（GNU nm 不解析 Mach-O）。`objc-classes.txt` 从 `otool -ov` 的 `__objc_classlist` 段取，不再用 nm（nm 只有导入系统的 U 符号）。
需要我时可用 Ghidra 打开主二进制做伪代码（输出放 `re/ios/ghidra/`，脚本不下载 Ghidra）。
注意：iOS 与鸿蒙同样**没有系统全局悬浮窗**，交互流程（相册截图对齐、编辑器内宏、一键应用、玩家文案）可参考 iOS；
协议 UUID/命令与 Android 同源，iOS 对照审查见 `docs/24-ios-parity-audit.md`（docs/22 有 round4 记录）。

## 工具版本与手动获取

脚本默认下载这两个版本（与产出本仓基线时的版本一致，避免行号漂移）：

| 工具 | 版本 | 下载地址 | 放到 |
|---|---|---|---|
| jadx | 1.5.1 | `https://github.com/skylot/jadx/releases/download/v1.5.1/jadx-1.5.1.zip` | `tools/jadx/`（需含 `bin/`、`lib/`） |
| apktool | 2.9.3 | `https://github.com/iBotPeaches/Apktool/releases/download/v2.9.3/apktool_2.9.3.jar` | `tools/apktool.jar` |

前置依赖：**JDK 11+**（DevEco Studio 自带的 JBR 就行，脚本会自动找）。

> **首次运行会下载约 130 MB 工具**（jadx 完整包 110 MB + apktool 20 MB，jadx 官方只提供
> 含 GUI 的完整发行包）。慢速网络下可能要几分钟；脚本超时已放宽到 15–30 分钟并支持断点续传。
> 不想等就从旧机器把 `tools/jadx/` 和 `tools/apktool.jar` 拷过来，用 `--skip-download`。
`unzip`（macOS/Linux 自带；Windows 上 Git Bash 也有，脚本还会回退到 Python 的 zipfile）。

要固定其他版本：

```bash
pwsh -File tools/decompile.ps1 -JadxVersion 1.5.0 -ApktoolVersion 2.9.2
JADX_VERSION=1.5.0 bash tools/decompile.sh
```

> **版本一致性提醒**：`docs/13`、`docs/14`、`docs/15` 里的早期行号是按 `zhiwan.apk`（1.30.2.1839）+ jadx 1.5.1 写的；
> 当前反编译脚本已切换至新版基准 `apps/android/zhiwan_1.30.3.3326.apk`（1.30.3.3326），新旧类名对照见 `docs/28-apk-1.30.3.3326-diff.md`。
> 如需重建旧版，可传 `-ApkPath apps\android\zhiwan.apk`（Windows）或 `APK_FILE=apps/android/zhiwan.apk`（Linux/macOS）。

## 反编译完成后的校验

```bash
# 1) 文档里引用到的源码/资源是否都在 re/ 下（本地校验，退出码 0 = 通过；当前 CI 只跑 catalog 校验）
python tools/collect-audit-refs.py

# 2) 额外校验 `file.java:123` 的行号是否落在文件行数内
#    （默认只提示；文档里会刻意保留「初版写错、后更正」的记录，所以不加 --strict）
python tools/collect-audit-refs.py --line --strict
```

## 取证与校准脚本（入库，可直接复现）

| 脚本 | 用途 |
|---|---|
| `tools/decode-map.py` | 把真机回读的映射十六进制解码成控件坐标（逐行移植 `XiaoyaoCodec.decode` 系列），并可按不同换算假设画到游戏截图上用于校准 |

用法（Python 3 + Pillow）：

```powershell
# 1) 解码并自校验（应输出：剩余未消费 0、按键 22 个、类型分布 {1:17, 8:1, 13:1, 17:2, 20:1}）
python tools/decode-map.py

# 2) 生成三种换算假设的叠图（需要同目录放游戏截图与 slot-A-readback-225B.txt）
python tools/overlay-by-hypothesis.py
```

说明：脚本只读本地文件，不连设备、不写设备。详见 `docs/13-interaction-redesign.md` §8。

## 复刻对照工具（入库，只读反编译产物）

| 脚本 | 用途 |
|---|---|
| `tools/audit-panel.py` | 审计键位设置面板的「真实可见控件」：交叉 XML 初始 `visibility` 与代码 `setVisibility()` |
| `tools/parse-if-depth.py` | 按括号深度打印反编译方法体，正确阅读 jadx 展开的「排除法」嵌套 `if` |

用法：

```powershell
# 三个视图：dump=导出控件/文案，visible=交叉可见性，fields=字段→控件映射
python tools/audit-panel.py dump
python tools/audit-panel.py visible
python tools/audit-panel.py fields

# 读嵌套 if 必须带缩进柱（否则容易把 return 归到错误层级）
python tools/parse-if-depth.py re/android/jadx/sources/z1/acj.java 327 432
```

**为什么必须两边交叉核对**：逍遥模式各 `*Utman` 面板里大量控件在 XML 中是
`visibility="gone"`，只有代码 `setVisibility(0)` 才真正显示；只看 XML 或只看 Java
都会得出相反结论（`docs/14-android-parity-audit.md` §5/§7 的结论即由此得出）。

**为什么看嵌套 if 要带深度**：jadx 把 `switch`/嵌套判断展开成多层 `if (i != X) {...}`，
线性阅读会把 `return` 归到错误层级。本仓曾因此把摇杆面板项名读成「弹窗模式」
（实际 `i==200` 返回「普通点击」，`i==800` 才是「弹窗模式」），被独立复核纠正，
见 `docs/14-android-parity-audit.md` §7.4。

## 从旧机器直接拷贝（不想跑反编译时）

把旧机器的这两处整个拷过来即可，效果与跑脚本一致：

```
<旧机器>/handjoy-k3-hos/re/          -> 本仓 re/
<旧机器>/handjoy-k3-hos/tools/jadx/  -> 本仓 tools/jadx/   （仅当还要重新反编译才需要）
<旧机器>/handjoy-k3-hos/tools/apktool.jar -> 本仓 tools/apktool.jar
```
