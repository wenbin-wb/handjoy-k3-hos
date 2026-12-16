#!/usr/bin/env bash
# 交付门禁：build + lint + arkts 检查（#34）
# 用法：bash tools/check.sh
set -euo pipefail
echo "== devecocli build =="
devecocli build
echo "== devecocli check lint =="
devecocli check lint
echo "== devecocli check arkts =="
devecocli check arkts
echo "全部通过（构建/lint/arkts）"
