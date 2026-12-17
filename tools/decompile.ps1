<#
.SYNOPSIS
  从仓库内的 apps/android/zhiwan_1.30.3.3326.apk（当前基准，可通过 -ApkPath 覆盖）一键生成全部反编译产物（re/android/{jadx,apktool,extra,jadx_extra}）。

.DESCRIPTION
  仓库只提交原版 APK（一手输入），不提交反编译产物（约 130 MB，且完全可再生产）。
  默认反编译新版基准 apps/android/zhiwan_1.30.3.3326.apk（v1.30.3.3326，com.zz.a）；
  早期归档 apps/android/zhiwan.apk（v1.30.2.1839，com.sta.mz）仍保留作历史对照。
  换机 / 新克隆后执行本脚本即可重建 docs 里所有 `文件:行号` 证据所依赖的源码树。

  产物目录（均在 .gitignore 中，不入库）：
    re/android/apk/         APK 解包（classes*.dex、assets、资源）
    re/android/jadx/        主 DEX 的 Java 反编译（审核代码逻辑用）
    re/android/apktool/     资源/布局/strings + smali（复刻 UI 与文案用）
    re/android/extra/       assets 内两个服务端 jar 里解出的 classes.dex
    re/android/jadx_extra/  上面两个 dex 的 Java 反编译

.PARAMETER SkipDownload
  不尝试自动下载 jadx / apktool，只用本地已有的（离线或已从旧机器拷好的场景）。

.PARAMETER DryRun
  只打印将要执行的命令，不真正执行、也不写任何文件（含删除）。
  注意：不带 -DryRun 时，脚本会**先删除** re/android/apk、re/android/jadx、re/android/jadx_extra 再重建。

.EXAMPLE
  pwsh -File tools/decompile.ps1
  pwsh -File tools/decompile.ps1 -SkipDownload
  pwsh -File tools/decompile.ps1 -DryRun
#>
[CmdletBinding()]
param(
    [switch]$SkipDownload,
    [switch]$DryRun,
    [string]$ApkPath = '',
    [string]$JavaExe = '',
    [string]$JadxVersion = '1.5.1',
    [string]$ApktoolVersion = '2.9.3'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $Root

function Info($m) { Write-Host "[decompile] $m" -ForegroundColor Cyan }
function Warn($m) { Write-Host "[decompile] $m" -ForegroundColor Yellow }
function Die($m) { Write-Host "[decompile] $m" -ForegroundColor Red; exit 1 }
# jadx 遇到少量无法完整反编译的类时会打印 "finished with errors, count: N" 并以非 0 退出，
# 但产物树是完整的（本仓实测：2 处错误，sources 仍产出 4269 个文件）。
# 这类步骤不能按退出码判失败，只能靠最后的产物校验兜底。
function RunLenient([string]$exe, [string[]]$argv, [string]$label) {
    Write-Host ("  > {0} {1}" -f $exe, ($argv -join ' ')) -ForegroundColor DarkGray
    if ($DryRun) { return }
    & $exe @argv | Out-Host
    if ($LASTEXITCODE -ne 0) {
        Warn ("$label 报告了反编译错误（exit $LASTEXITCODE）；" +
            'jadx 对少量类无法完整反编译属正常，以产物校验结果为准')
    }
}

function Run([string]$exe, [string[]]$argv, [string]$label) {
    Write-Host ("  > {0} {1}" -f $exe, ($argv -join ' ')) -ForegroundColor DarkGray
    if ($DryRun) { return }
    & $exe @argv
    if ($LASTEXITCODE -ne 0) { Die "$label 失败（exit $LASTEXITCODE）" }
}

# ---------- 1. 前置检查：APK ----------
$DefaultRelApk = 'apps\android\zhiwan_1.30.3.3326.apk'
$Apk = if ($ApkPath) {
    if ([IO.Path]::IsPathRooted($ApkPath)) { $ApkPath } else { Join-Path $Root $ApkPath }
} else {
    Join-Path $Root $DefaultRelApk
}
if (-not (Test-Path $Apk)) {
    Die "找不到 $Apk。默认应存在 $DefaultRelApk（随仓库提交）；若缺失请从 git 历史取回：`n  git checkout HEAD -- apps/android/zhiwan_1.30.3.3326.apk"
}
Info ("APK: {0} ({1:N1} MB)" -f (Split-Path -Leaf $Apk), ((Get-Item $Apk).Length / 1MB))

# ---------- 2. 定位 Java ----------
if (-not $JavaExe) {
    $cands = @()
    $cmd = Get-Command java -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    $cands += @(
        'C:\Program Files\Huawei\DevEco Studio\jbr\bin\java.exe',
        'C:\Program Files\Java\jdk-21.0.10\bin\java.exe'
    )
    $cands += (Get-ChildItem 'C:\Program Files\Java' -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Join-Path $_.FullName 'bin\java.exe' })
    foreach ($c in $cands) {
        if ($c -and (Test-Path $c)) { $JavaExe = $c; break }
    }
}
if (-not $JavaExe) {
    Die "找不到 java。请安装 JDK 11+（DevEco Studio 自带的 JBR 也可以），或用 -JavaExe 指定路径。"
}
Info "Java: $JavaExe"
if (-not $DryRun) {
    $ver = (& $JavaExe -version 2>&1 | Select-Object -First 1)
    Info "       $ver"
}

# ---------- 3. 准备工具：jadx / apktool ----------
$ToolsDir = Join-Path $Root 'tools'
$JadxDir = Join-Path $ToolsDir 'jadx'
$ApktoolJar = Join-Path $ToolsDir 'apktool.jar'

function Get-Jadx {
    if (Test-Path (Join-Path $JadxDir 'lib')) { return $true }
    if ($SkipDownload) {
        Warn "缺少 jadx（期望 $JadxDir\lib\*）。加 -SkipDownload 时不自动下载。"
        return $false
    }
    $url = "https://github.com/skylot/jadx/releases/download/v$JadxVersion/jadx-$JadxVersion.zip"
    $zip = Join-Path $env:TEMP "jadx-$JadxVersion.zip"
    Info "下载 jadx $JadxVersion（约 110 MB，慢速网络需数分钟）..."
    try {
        if (-not $DryRun) {
            Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing -TimeoutSec 900
            New-Item -ItemType Directory -Force -Path $JadxDir | Out-Null
            Expand-Archive -Path $zip -DestinationPath $JadxDir -Force
            Remove-Item $zip -Force -ErrorAction SilentlyContinue
        }
        Info "jadx 就绪：$JadxDir"
        return $true
    } catch {
        Warn "自动下载失败（$($_.Exception.Message)）"
        Warn "请手动下载后解压到 tools/jadx/（使其包含 bin/ 与 lib/）："
        Warn "  $url"
        return $false
    }
}

function Get-Apktool {
    if (Test-Path $ApktoolJar) { return $true }
    if ($SkipDownload) {
        Warn "缺少 apktool（期望 $ApktoolJar）。加 -SkipDownload 时不自动下载。"
        return $false
    }
    $url = "https://github.com/iBotPeaches/Apktool/releases/download/v$ApktoolVersion/apktool_$($ApktoolVersion).jar"
    Info "下载 apktool $ApktoolVersion（约 20 MB）..."
    try {
        if (-not $DryRun) {
            Invoke-WebRequest -Uri $url -OutFile $ApktoolJar -UseBasicParsing -TimeoutSec 900
        }
        Info "apktool 就绪：$ApktoolJar"
        return $true
    } catch {
        Warn "自动下载失败（$($_.Exception.Message)）"
        Warn "请手动下载到 tools/apktool.jar："
        Warn "  $url"
        return $false
    }
}

$hasJadx = Get-Jadx
$hasApktool = Get-Apktool
if (-not ($hasJadx -and $hasApktool)) {
    Die "工具不齐，已中止（未产生任何产物）。补齐后重试，或用 -SkipDownload 指定已备好的工具。"
}

# jadx 主类放在 lib 里，用 -cp 直接调最省事（不依赖 bin/jadx.bat 的平台差异）
$JadxClasspath = Join-Path $JadxDir 'lib\*'

# ---------- 4. 执行反编译 ----------
if (-not $DryRun) { New-Item -ItemType Directory -Force -Path (Join-Path $Root 're\android') | Out-Null }

# 4.1 解包 APK
$ReApk = Join-Path $Root 're\android\apk'
Info '[1/5] 解包 APK -> re/android/apk'
if (-not $DryRun) {
    if (Test-Path $ReApk) { Remove-Item $ReApk -Recurse -Force }
    Copy-Item $Apk (Join-Path $env:TEMP 'zhiwan-unzip.zip') -Force
    Expand-Archive -Path (Join-Path $env:TEMP 'zhiwan-unzip.zip') -DestinationPath $ReApk -Force
    Remove-Item (Join-Path $env:TEMP 'zhiwan-unzip.zip') -Force -ErrorAction SilentlyContinue
} else { Write-Host ("  > Expand-Archive {0} -> re/android/apk" -f (Split-Path -Leaf $Apk)) -ForegroundColor DarkGray }

$Dexes = @(Get-ChildItem $ReApk -Filter 'classes*.dex' -ErrorAction SilentlyContinue | Sort-Object Name)
if ($DryRun) {
    Info '      （DryRun：实际会使用解包得到的 classes*.dex）'
} else {
    if ($Dexes.Count -eq 0) { Die "解包里没有 classes*.dex，APK 可能不完整" }
    Info ("      找到 {0} 个 dex：{1}" -f $Dexes.Count, (($Dexes | ForEach-Object { $_.Name }) -join ', '))
}

# 4.2 主 DEX -> Java
Info '[2/5] 反编译主 DEX -> re/android/jadx'
$ReJadx = Join-Path $Root 're\android\jadx'
if (-not $DryRun -and (Test-Path $ReJadx)) { Remove-Item $ReJadx -Recurse -Force }
$jadxArgs = @('-cp', $JadxClasspath, 'jadx.cli.JadxCLI',
    '-d', $ReJadx, '--no-res', '-j', '4', '--show-bad-code')
if ($DryRun) { $jadxArgs += (Join-Path $ReApk 'classes.dex'), (Join-Path $ReApk 'classes2.dex') }
else { $jadxArgs += ($Dexes | ForEach-Object { $_.FullName }) }
RunLenient $JavaExe $jadxArgs 'jadx 主 DEX'

# 4.3 资源与 smali
Info '[3/5] 反编译资源 -> re/android/apktool'
$ReApktool = Join-Path $Root 're\android\apktool'
Run $JavaExe @('-jar', $ApktoolJar, 'd', '-f', '-o', $ReApktool, $Apk) 'apktool'

# 4.4 assets 内两个服务端 jar -> classes.dex
Info '[4/5] 解出 assets/support/*.jar 里的 classes.dex -> re/android/extra'
$ReExtra = Join-Path $Root 're\android\extra'
if (-not $DryRun) { New-Item -ItemType Directory -Force -Path $ReExtra | Out-Null }
$SupportJars = Get-ChildItem (Join-Path $ReApk 'assets\support') -Filter '*.jar' -ErrorAction SilentlyContinue
if (-not $DryRun -and $SupportJars.Count -eq 0) { Warn '  assets/support 下没有 *.jar（APK 版本可能不同），跳过此步' }
foreach ($jar in $SupportJars) {
    $tmp = Join-Path $env:TEMP ("dex-" + [IO.Path]::GetFileNameWithoutExtension($jar.Name))
    if (-not $DryRun) {
        if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
        Copy-Item $jar.FullName ($tmp + '.zip') -Force
        Expand-Archive -Path ($tmp + '.zip') -DestinationPath $tmp -Force
        $dex = Get-ChildItem $tmp -Filter 'classes*.dex' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($dex) {
            Copy-Item $dex.FullName (Join-Path $ReExtra ([IO.Path]::GetFileNameWithoutExtension($jar.Name) + '.dex')) -Force
        }
        Remove-Item ($tmp + '.zip') -Force -ErrorAction SilentlyContinue
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host ("  > unzip {0} -> re/android/extra/{1}.dex" -f $jar.Name, [IO.Path]::GetFileNameWithoutExtension($jar.Name)) -ForegroundColor DarkGray
}

# 4.5 extra dex -> Java
Info '[5/5] 反编译 re/android/extra/*.dex -> re/android/jadx_extra'
$ReJadxExtra = Join-Path $Root 're\android\jadx_extra'
if (-not $DryRun -and (Test-Path $ReJadxExtra)) { Remove-Item $ReJadxExtra -Recurse -Force }
$ExtraDexes = @(Get-ChildItem $ReExtra -Filter '*.dex' -ErrorAction SilentlyContinue)
if ($ExtraDexes.Count -gt 0) {
    $args2 = @('-cp', $JadxClasspath, 'jadx.cli.JadxCLI',
        '-d', $ReJadxExtra, '--no-res', '-j', '4', '--show-bad-code')
    $args2 += ($ExtraDexes | ForEach-Object { $_.FullName })
    RunLenient $JavaExe $args2 'jadx extra'
} else {
    Warn '  没有可反编译的 extra dex，跳过'
}

# ---------- 5. 产物校验 ----------
if ($DryRun) { Info 'DryRun 结束，未写入任何文件'; exit 0 }

Info '校验产物 ...'
$ok = $true
$checks = @(
    @{ Name = 're/android/jadx/sources 下的文件'; Path = (Join-Path $Root 're\android\jadx\sources'); Min = 3000 },
    @{ Name = 're/android/apktool/res 下的文件'; Path = (Join-Path $Root 're\android\apktool\res'); Min = 1000 },
    @{ Name = 're/android/jadx_extra 下的 .java'; Path = (Join-Path $Root 're\android\jadx_extra'); Min = 10 }
)
foreach ($c in $checks) {
    if (-not (Test-Path $c.Path)) { Warn ("  缺失 {0}" -f $c.Name); $ok = $false; continue }
    $n = (Get-ChildItem $c.Path -Recurse -File | Measure-Object).Count
    $flag = if ($n -ge $c.Min) { 'OK' } else { '偏少?' }
    Write-Host ("  {0,-32} {1,6} 个  {2}" -f $c.Name, $n, $flag)
    if ($n -lt $c.Min) { $ok = $false }
}
# 关键证据文件抽查（1.30.3.3326 基准入口）
$keyFiles = @(
    're\android\jadx\sources\z1\aae.java',
    're\android\jadx\sources\z1\yv.java',
    're\android\jadx\sources\com\handjoy\utman\hjdevice\e.java',
    're\android\jadx\sources\com\handjoy\utman\hjdevice\i.java',
    're\android\jadx\sources\com\handjoy\utman\drag\views\container\DragViewLoadContainer.java',
    're\android\apktool\res\values\strings.xml'
)
foreach ($k in $keyFiles) {
    $p = Join-Path $Root $k
    if (Test-Path $p) { Write-Host ("  {0,-64} OK" -f $k) }
    else { Warn ("  {0,-64} 缺失" -f $k); $ok = $false }
}

Write-Host ''
if ($ok) {
    Info '完成。下一步可跑证据校验门禁：'
    Info '  python tools/collect-audit-refs.py'
} else {
    Warn '产物不完整，请检查上面的提示（常见原因：APK 版本不同、工具版本不匹配）。'
    exit 1
}
