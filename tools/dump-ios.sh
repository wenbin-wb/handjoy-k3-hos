#!/usr/bin/env bash
# 从仓库内的 apps/ios/zhiwan_4.4.35.ipa 重建 iOS 参考产物（不入库，re/ 已 gitignore）。
#
# iOS 包是编译后的 Mach-O（Swift/ObjC），不能像 Android 那样一键还原 Java 源码；
# 这里做的是「可复现的符号 / 字符串 / 本地化 / nib 清单」提取，供与鸿蒙端做交互与文案对照：
#   re/ios/payload/       IPA 解压（Payload/ultraman1.app/）
#   re/ios/dump/Info.plist, Info.plist.txt
#   re/ios/dump/strings.txt        strings -a 主二进制（类名、sel、文案、UUID、日志）
#   re/ios/dump/objc-classes.txt   ObjC 类清单（nm -a）
#   re/ios/dump/otool-ov.txt       ObjC 类/方法/ivar 结构（macOS otool；Linux 跳过）
#   re/ios/dump/lproj/             各语言 *.strings（nib 的本地化文案）
#   re/ios/dump/nib-classes.txt    Base.lproj/*.nib 文件名清单（视图类）
# 进一步伪代码可用 Ghidra 打开主二进制（输出可放 re/ios/ghidra/，本脚本不下载 Ghidra）。
#
# 用法：bash tools/dump-ios.sh [--dry-run]
# 依赖：unzip；macOS 自带 plutil/otool/nm/strings（Linux 用 binutils 的 nm/strings）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
IPA="apps/ios/zhiwan_4.4.35.ipa"
OUT="$ROOT/re/ios"
PAYLOAD="$OUT/payload"
APP="$PAYLOAD/Payload/ultraman1.app"
DUMP="$OUT/dump"
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1
info() { printf '\033[36m[dump-ios] %s\033[0m\n' "$*"; }
run() { if [ "$DRY" = 1 ]; then echo "  $*"; else "$@"; fi; }

[ -f "$IPA" ] || { echo "缺少 $IPA（应由仓库提供）" >&2; exit 1; }
info "解压 IPA -> re/ios/payload"
run mkdir -p "$PAYLOAD"
if [ "$DRY" = 0 ]; then
  unzip -q -o "$IPA" -d "$PAYLOAD"
fi
if [ "$DRY" = 0 ]; then
  [ -d "$APP" ] || { echo "解压后找不到 $APP" >&2; exit 1; }
fi
info "提取 Info.plist / strings / 类清单 / 本地化 / nib 清单"
run mkdir -p "$DUMP/lproj"
if [ "$DRY" = 0 ] && command -v plutil >/dev/null 2>&1; then
  plutil -p "$APP/Info.plist" > "$DUMP/Info.plist.txt" 2>&1
fi
if [ "$DRY" = 0 ]; then
  cp "$APP/Info.plist" "$DUMP/Info.plist"
  strings -a "$APP/ultraman1" > "$DUMP/strings.txt"
  for d in "$APP"/*.lproj; do
    b="$(basename "$d")"
    rm -rf "$DUMP/lproj/$b"; cp -R "$d" "$DUMP/lproj/$b"
  done
  # 注意：.nib 部分是目录，必须逐个 basename（ls 会展开目录内容 → 错的清单）
  for f in "$APP/Base.lproj"/*.nib; do basename "$f" .nib; done 2>/dev/null | sort -u > "$DUMP/nib-classes.txt" || true
  if [ "$(uname -s)" = "Darwin" ] && command -v otool >/dev/null 2>&1; then
    otool -ov "$APP/ultraman1" > "$DUMP/otool-ov.txt" 2>/dev/null || true
    # ObjC 类清单从 otool -ov 的 __objc_classlist 段取（nm 只有导入系统的 U 符号，不是 App 自己的类）。
    # 461 个类名（含 ZW/HJ 196），见 docs/24 §5.2。
    awk '/^Contents of .*__objc_classlist/ {inclass=1; next} /^Contents of / {inclass=0} inclass && /^        name / {print $3}' \
      "$DUMP/otool-ov.txt" | sort -u > "$DUMP/objc-classes.txt" || true
  else
    # Linux 的 GNU nm 不解析 Mach-O；类清单只在 macOS（otool）上生成，见 tools/README.md。
    : > "$DUMP/objc-classes.txt"
  fi
fi
info "完成：re/ios/payload + re/ios/dump（strings/类/lproj/nib 清单）"
