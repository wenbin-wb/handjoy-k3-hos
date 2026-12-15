# 交付门禁：build + lint + arkts 检查（#34）
# 用法：powershell -File tools/check.ps1
$ErrorActionPreference = 'Stop'
Write-Host '== devecocli build =='
devecocli build; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host '== devecocli check lint =='
devecocli check lint; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host '== devecocli check arkts =='
devecocli check arkts; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host '全部通过（构建/lint/arkts）'
