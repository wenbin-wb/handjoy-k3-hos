#!/usr/bin/env bash
# 交付门禁：build + lint +（可选）arkts 静态检查（#34；#45 兼容旧版 devecocli）
# 用法：bash tools/check.sh
# 说明：build 与 lint 是必过项；`devecocli check arkts` 仅在当前 CLI 支持时执行
# （devecocli 1.3.1-stable 无该子命令，直接调用会 unknown command 并让门禁必败）。
set -euo pipefail
echo "== devecocli build =="
devecocli build
echo "== devecocli check lint =="
devecocli check lint
if devecocli check arkts --help >/dev/null 2>&1; then
  echo "== devecocli check arkts =="
  devecocli check arkts
else
  echo "== devecocli check arkts：当前 devecocli 不支持该子命令，跳过 =="
fi
echo "全部通过（构建/lint；arkts 视 CLI 能力执行）"
