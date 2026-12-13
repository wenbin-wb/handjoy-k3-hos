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
