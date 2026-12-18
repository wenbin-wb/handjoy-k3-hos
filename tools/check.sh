#!/usr/bin/env bash
# 交付门禁：build + lint +（可选）arkts 静态检查（#34；#45 兼容旧版 devecocli）+ 无头自检（#139B）
# 用法：bash tools/check.sh
# 说明：build 与 lint 是必过项；`devecocli check arkts` 仅在当前 CLI 支持时执行
# （devecocli 1.3.1-stable 无该子命令，直接调用会 unknown command 并让门禁必败）。
# 无头自检（tools/run-selftest.mjs）跑纯逻辑协议/预置/配置自检，不依赖 DevEco/真机；
# 本机/CI 没有 Node 或版本过低（< 22.7，无 --experimental-transform-types）时明确跳过而不是
# 误报通过（按项目规范「缺失门禁在汇报中说明」），其余失败会让门禁非 0 退出。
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
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "== 无头自检（tools/run-selftest.mjs）=="
if ! command -v node >/dev/null 2>&1; then
  echo "== 无头自检：未检测到 node，跳过（不计入通过，仅明确告知缺失门禁）=="
elif ! node -e 'const [maj,min]=process.versions.node.split(".").map(Number); process.exit(maj>22||(maj===22&&min>=7)?0:1)'; then
  echo "== 无头自检：当前 Node $(node -v) 过低（需 >= 22.7 支持 --experimental-transform-types），跳过 =="
else
  node "$SCRIPT_DIR/run-selftest.mjs"
fi
echo "全部通过（构建/lint/自检；arkts 视 CLI 能力执行；自检视 Node 版本执行）"
