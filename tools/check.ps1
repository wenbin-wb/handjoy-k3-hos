# 交付门禁：build + lint +（可选）arkts 静态检查（#34；#45 兼容旧版 devecocli）+ 无头自检（#139B）
# 用法：powershell -File tools/check.ps1
# 说明：build 与 lint 是必过项；`devecocli check arkts` 仅在当前 CLI 支持时执行
# （devecocli 1.3.1-stable 无该子命令，直接调用会 unknown command 并让门禁必败）。
# 无头自检（tools/run-selftest.mjs）跑纯逻辑协议/预置/配置自检，不依赖 DevEco/真机；
# 本机没有 node 或版本过低（< 22.7）时明确跳过而不是误报通过。
$ErrorActionPreference = 'Stop'
Write-Host '== devecocli build =='
devecocli build; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host '== devecocli check lint =='
devecocli check lint; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& devecocli check arkts --help *> $null
if ($LASTEXITCODE -eq 0) {
  Write-Host '== devecocli check arkts =='
  devecocli check arkts; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} else {
  Write-Host '== devecocli check arkts：当前 devecocli 不支持该子命令，跳过 =='
}
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Write-Host '== 无头自检（tools/run-selftest.mjs）=='
$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if (-not $nodeCmd) {
  Write-Host '== 无头自检：未检测到 node，跳过（不计入通过，仅明确告知缺失门禁）=='
} else {
  $nodeVerOk = node -e "const [maj,min]=process.versions.node.split('.').map(Number); process.exit(maj>22||(maj===22&&min>=7)?0:1)"; $nodeVerOk = $LASTEXITCODE -eq 0
  if (-not $nodeVerOk) {
    Write-Host "== 无头自检：当前 Node 版本过低（需 >= 22.7 支持 --experimental-transform-types），跳过 =="
  } else {
    node "$ScriptDir/run-selftest.mjs"; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  }
}
Write-Host '全部通过（构建/lint/自检；arkts 视 CLI 能力执行；自检视 Node 版本执行）'
