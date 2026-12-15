# 逆向工具链（本地）

| 工具 | 位置 | 用途 |
|---|---|---|
| jadx 1.5.1 | `tools/jadx/` | DEX → Java 反编译（本工程 `re/jadx`、`re/jadx_extra` 均由它产出） |
| apktool 2.9.3 | `tools/apktool.jar` | 资源/Manifest 解码 + smali（`re/apktool`） |
| CFR 0.152 | `tools/cfr.jar` | class/jar 反编译（备用） |

## 复现反编译

```powershell
# 需要 JDK 11+（本机可用 DevEco 自带 JBR 或 C:\Program Files\Java\jdk-21*）
$java = "C:\Program Files\Java\jdk-21.0.10\bin\java.exe"

# 1) 解包 APK
Expand-Archive -Path .\zhiwan.apk -DestinationPath .\re\apk -Force

# 2) DEX → Java
& $java -cp .\tools\jadx\lib\* jadx.cli.JadxCLI -d .\re\jadx --no-res -j 4 --show-bad-code `
  .\re\apk\classes.dex .\re\apk\classes2.dex

# 3) 资源与 smali
& $java -jar .\tools\apktool.jar d -f -o .\re\apktool .\zhiwan.apk

# 4) assets 内的两个 app_process 服务端（jar 里其实是 classes.dex）
#    解出后用 jadx 反编译到 re/jadx_extra
```

> 注：`assets/support/htouch.jar`、`touchservice.jar` 是「jar 外壳 + classes.dex」结构，
> 需先解压出 `classes.dex` 再喂给 jadx（参考 `re/jadx_extra`）。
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
python tools/parse-if-depth.py re/jadx/sources/z1/acj.java 327 432
```

**为什么必须两边交叉核对**：逍遥模式各 `*Utman` 面板里大量控件在 XML 中是
`visibility="gone"`，只有代码 `setVisibility(0)` 才真正显示；只看 XML 或只看 Java
都会得出相反结论（`docs/14-android-parity-audit.md` §5/§7 的结论即由此得出）。

**为什么看嵌套 if 要带深度**：jadx 把 `switch`/嵌套判断展开成多层 `if (i != X) {...}`，
线性阅读会把 `return` 归到错误层级。本仓曾因此把摇杆面板项名读成「弹窗模式」
（实际 `i==200` 返回「普通点击」，`i==800` 才是「弹窗模式」），被独立复核纠正，
见 `docs/14-android-parity-audit.md` §7.4。