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
