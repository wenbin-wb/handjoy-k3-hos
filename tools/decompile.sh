#!/usr/bin/env bash
# 从仓库内的 apps/android/zhiwan_1.30.3.3326.apk（当前基准，可通过 APK_FILE 覆盖）一键生成全部反编译产物。
#
# 仓库只提交原版安装包（一手输入），不提交反编译产物（约 130 MB，完全可再生产）。
# 旧版归档 apps/android/zhiwan.apk（v1.30.2.1839）仍保留作历史对照。
# 换机 / 新克隆后执行本脚本即可重建 docs 里所有 `文件:行号` 证据所依赖的源码树。
#
# 产物目录（均在 .gitignore 中，不入库）：
#   re/android/apk/         APK 解包（classes*.dex、assets、资源）
#   re/android/jadx/        主 DEX 的 Java 反编译（审核代码逻辑用）
#   re/android/apktool/     资源/布局/strings + smali（复刻 UI 与文案用）
#   re/android/extra/       assets 内两个服务端 jar 里解出的 classes.dex
#   re/android/jadx_extra/  上面两个 dex 的 Java 反编译
#
# 用法：
#   bash tools/decompile.sh              # 自动获取缺失的 jadx / apktool
#   bash tools/decompile.sh --skip-download   # 只用本地已有工具（离线/已从旧机器拷好）
#   bash tools/decompile.sh --dry-run    # 只打印将执行的命令
#
# 依赖：JDK 11+（DevEco 的 JBR 也行）、unzip、curl 或 wget（自动下载时才需要）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SKIP_DOWNLOAD=0
DRY_RUN=0
JAVA_EXE="${JAVA_EXE:-}"
JADX_VERSION="${JADX_VERSION:-1.5.1}"
APKTOOL_VERSION="${APKTOOL_VERSION:-2.9.3}"

for arg in "$@"; do
  case "$arg" in
    --skip-download) SKIP_DOWNLOAD=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "未知参数: $arg" >&2; exit 1 ;;
  esac
done

info()  { printf '\033[36m[decompile] %s\033[0m\n' "$*"; }
warn()  { printf '\033[33m[decompile] %s\033[0m\n' "$*"; }
die()   { printf '\033[31m[decompile] %s\033[0m\n' "$*" >&2; exit 1; }
run()   { echo "  > $*"; [[ $DRY_RUN -eq 1 ]] && return 0; "$@"; }

# jadx 遇到少量无法完整反编译的类时会打印 "finished with errors, count: N" 并非 0 退出，
# 但产物树是完整的（本仓实测 2 处错误、仍产出 4269 个文件）。这类步骤只能靠产物校验兜底。
run_lenient() {
  echo "  > $*"
  [[ $DRY_RUN -eq 1 ]] && return 0
  if ! "$@"; then
    warn "$* 报告了反编译错误（jadx 对少量类无法完整反编译属正常），以产物校验结果为准"
  fi
}

# ---------- 1. 前置检查：APK ----------
APK_FILE="${APK_FILE:-$ROOT/apps/android/zhiwan_1.30.3.3326.apk}"
[[ -f "$APK_FILE" ]] || die "找不到 $APK_FILE。默认应存在 apps/android/zhiwan_1.30.3.3326.apk；缺失时从 git 取回：
  git checkout HEAD -- apps/android/zhiwan_1.30.3.3326.apk"
info "APK: $(basename "$APK_FILE") ($(du -h "$APK_FILE" | cut -f1))"

# ---------- 2. 定位 Java ----------
if [[ -z "$JAVA_EXE" ]]; then
  if command -v java >/dev/null 2>&1; then
    JAVA_EXE="$(command -v java)"
  else
    # 各平台常见位置。Windows 的条目用 Git Bash 的 /c/... 形式，
    # 这样同一个脚本在 Git Bash 里也能跑（CI 或 Windows 开发者偶尔会用）。
    for c in \
      "/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java" \
      "/Applications/DevEco-Studio.app/Contents/jbr/bin/java" \
      "/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java.exe" \
      "/Applications/Huawei/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java" \
      "$HOME/Library/Java/JavaVirtualMachines"/*/Contents/Home/bin/java \
      "/Library/Java/JavaVirtualMachines"/*/Contents/Home/bin/java \
      "/opt/homebrew/opt/openjdk"*/bin/java \
      "/usr/local/opt/openjdk"*/bin/java \
      "/opt/deveco/jbr/bin/java" \
      "/opt/huawei/deveco/jbr/bin/java" \
      "$HOME/deveco/jbr/bin/java" \
      "/usr/lib/jvm"/*/bin/java \
      "/c/Program Files/Huawei/DevEco Studio/jbr/bin/java.exe" \
      "/c/Program Files/Java"/*/bin/java.exe \
      "/c/Program Files/Eclipse Adoptium"/*/bin/java.exe
    do
      [[ -x "$c" ]] && { JAVA_EXE="$c"; break; }
    done
  fi
fi
[[ -n "$JAVA_EXE" && -x "$JAVA_EXE" ]] || die "找不到 java。请安装 JDK 11+（DevEco 自带的 JBR 亦可），或用 JAVA_EXE=/path/to/java 指定。"

# macOS 的 /usr/bin/java 是个桩：未装 JDK 时也能执行但会报错退出。
# 所以不能只看「文件存在且可执行」，必须真跑一次 -version。
if ! "$JAVA_EXE" -version >/dev/null 2>&1; then
  cat >&2 <<JAVA_HINT
!! 找到的 java 无法运行：$JAVA_EXE
   macOS 上这通常是 /usr/bin/java 这个系统桩（未安装 JDK）。请二选一：

   1) 用 DevEco Studio 自带的 JBR（推荐，无需另装）：
      export JAVA_EXE="/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java"

   2) 用 Homebrew 装 JDK：
      brew install openjdk@17
      export JAVA_EXE="\$(brew --prefix openjdk@17)/bin/java"

   然后重跑本脚本。
JAVA_HINT
  exit 1
fi
JAVA_VER="$("$JAVA_EXE" -version 2>&1 | head -1)"
info "Java: $JAVA_EXE"
info "      $JAVA_VER"

# ---------- 3. 准备工具 ----------
TOOLS="$ROOT/tools"
JADX_DIR="$TOOLS/jadx"
APKTOOL_JAR="$TOOLS/apktool.jar"

fetch() {  # fetch <url> <outfile>
  local url="$1" out="$2"
  if command -v curl >/dev/null 2>&1; then
    # 工具包体积较大（jadx ~110 MB、apktool ~20 MB），超时给足；支持断点续传
    curl -fL --retry 3 --connect-timeout 30 --max-time 1800 -C - -o "$out" "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget --tries=3 --timeout=60 --continue -O "$out" "$url"
  else
    return 1
  fi
}

ensure_jadx() {
  [[ -d "$JADX_DIR/lib" ]] && return 0
  if [[ $SKIP_DOWNLOAD -eq 1 ]]; then
    warn "缺少 jadx（期望 $JADX_DIR/lib/）。--skip-download 下不自动下载。"
    return 1
  fi
  local url="https://github.com/skylot/jadx/releases/download/v${JADX_VERSION}/jadx-${JADX_VERSION}.zip"
  local tmp; tmp="$(mktemp -d 2>/dev/null || mktemp -d -t jadx)"
  info "下载 jadx ${JADX_VERSION}（约 110 MB，慢速网络需数分钟）..."
  if [[ $DRY_RUN -eq 0 ]]; then
    if fetch "$url" "$tmp/jadx.zip" && command -v unzip >/dev/null 2>&1; then
      mkdir -p "$JADX_DIR"
      unzip -q -o "$tmp/jadx.zip" -d "$JADX_DIR"
      rm -rf "$tmp"
      info "jadx 就绪：$JADX_DIR"
      return 0
    fi
    rm -rf "$tmp"
    warn "自动下载失败。请手动下载后解压到 tools/jadx/（需含 bin/ 与 lib/）："
    warn "  $url"
    return 1
  fi
  echo "  > curl -L $url | unzip -d tools/jadx"
  return 0
}

ensure_apktool() {
  [[ -f "$APKTOOL_JAR" ]] && return 0
  if [[ $SKIP_DOWNLOAD -eq 1 ]]; then
    warn "缺少 apktool（期望 $APKTOOL_JAR）。--skip-download 下不自动下载。"
    return 1
  fi
  local url="https://github.com/iBotPeaches/Apktool/releases/download/v${APKTOOL_VERSION}/apktool_${APKTOOL_VERSION}.jar"
  info "下载 apktool ${APKTOOL_VERSION}（约 20 MB）..."
  if [[ $DRY_RUN -eq 0 ]]; then
    if fetch "$url" "$APKTOOL_JAR"; then
      info "apktool 就绪：$APKTOOL_JAR"
      return 0
    fi
    warn "自动下载失败。请手动下载到 tools/apktool.jar："
    warn "  $url"
    return 1
  fi
  echo "  > curl -L $url -o tools/apktool.jar"
  return 0
}

ensure_jadx || die "工具不齐，已中止（未产生任何产物）。"
ensure_apktool || die "工具不齐，已中止（未产生任何产物）。"

# jadx 主类在 lib/*.jar 里，用 -cp 直接调（跨平台一致，不依赖 bin/jadx 脚本）
JADX_CP="$JADX_DIR/lib/*"

# ---------- 4. 执行反编译 ----------
mkdir -p "$ROOT/re/android"

info '[1/5] 解包 APK -> re/android/apk'
if [[ $DRY_RUN -eq 0 ]]; then
  rm -rf "$ROOT/re/android/apk"
  mkdir -p "$ROOT/re/android/apk"
  if command -v unzip >/dev/null 2>&1; then
    unzip -q -o "$APK_FILE" -d "$ROOT/re/android/apk"
  elif command -v python3 >/dev/null 2>&1; then
    # 极简环境下退回 Python 的 zipfile（APK 就是 zip）
    python3 - "$APK_FILE" "$ROOT/re/android/apk" <<'PY'
import sys, zipfile
zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])
PY
  else
    die "缺少 unzip（也没有 python3 可替代）。请安装 unzip 后重试。"
  fi
else
  echo "  > unzip -q $(basename "$APK_FILE") -d re/android/apk"
fi

if [[ $DRY_RUN -eq 0 ]]; then
  shopt -s nullglob
  DEXES=("$ROOT"/re/android/apk/classes*.dex)
  shopt -u nullglob
  [[ ${#DEXES[@]} -gt 0 ]] || die "解包里没有 classes*.dex，APK 可能不完整"
  info "      找到 ${#DEXES[@]} 个 dex：$(printf '%s ' "${DEXES[@]##*/}")"
else
  DEXES=("$ROOT/re/android/apk/classes.dex" "$ROOT/re/android/apk/classes2.dex")
fi

info '[2/5] 反编译主 DEX -> re/android/jadx'
[[ $DRY_RUN -eq 0 ]] && rm -rf "$ROOT/re/android/jadx"
run_lenient "$JAVA_EXE" -cp "$JADX_CP" jadx.cli.JadxCLI \
  -d "$ROOT/re/android/jadx" --no-res -j 4 --show-bad-code ${DEXES[@]+"${DEXES[@]}"}

info '[3/5] 反编译资源 -> re/android/apktool'
run "$JAVA_EXE" -jar "$APKTOOL_JAR" d -f -o "$ROOT/re/android/apktool" "$APK_FILE"

info '[4/5] 解出 assets/support/*.jar 里的 classes.dex -> re/android/extra'
mkdir -p "$ROOT/re/android/extra"
SUPPORT="$ROOT/re/android/apk/assets/support"
if [[ -d "$SUPPORT" ]]; then
  shopt -s nullglob
  JARS=("$SUPPORT"/*.jar)
  shopt -u nullglob
  if [[ ${#JARS[@]} -eq 0 ]]; then
    warn '  assets/support 下没有 *.jar（APK 版本可能不同），跳过此步'
  fi
  for jar in ${JARS[@]+"${JARS[@]}"}; do
    base="$(basename "$jar" .jar)"
    echo "  > unzip $jar -> re/android/extra/${base}.dex"
    [[ $DRY_RUN -eq 1 ]] && continue
    tmp="$(mktemp -d 2>/dev/null || mktemp -d -t dex)"
    unzip -q -o "$jar" -d "$tmp"
    dex="$(find "$tmp" -name 'classes*.dex' | head -1 || true)"
    [[ -n "$dex" ]] && cp "$dex" "$ROOT/re/android/extra/${base}.dex"
    rm -rf "$tmp"
  done
else
  warn "  $SUPPORT 不存在，跳过此步"
fi

info '[5/5] 反编译 re/android/extra/*.dex -> re/android/jadx_extra'
[[ $DRY_RUN -eq 0 ]] && rm -rf "$ROOT/re/android/jadx_extra"
shopt -s nullglob
EXTRA_DEXES=("$ROOT"/re/android/extra/*.dex)
shopt -u nullglob
if [[ ${#EXTRA_DEXES[@]} -gt 0 ]]; then
  run_lenient "$JAVA_EXE" -cp "$JADX_CP" jadx.cli.JadxCLI \
    -d "$ROOT/re/android/jadx_extra" --no-res -j 4 --show-bad-code ${EXTRA_DEXES[@]+"${EXTRA_DEXES[@]}"}
else
  warn '  没有可反编译的 extra dex，跳过'
fi

# ---------- 5. 产物校验 ----------
if [[ $DRY_RUN -eq 1 ]]; then
  info 'DryRun 结束，未写入任何文件'
  exit 0
fi

info '校验产物 ...'
OK=1
check_count() {  # check_count <描述> <目录> <最小数量>
  local name="$1" path="$2" min="$3" n
  if [[ ! -d "$path" ]]; then warn "  缺失 $name"; OK=0; return; fi
  n="$(find "$path" -type f | wc -l | tr -d ' ')"
  if [[ "$n" -ge "$min" ]]; then
    printf '  %-32s %6s 个  OK\n' "$name" "$n"
  else
    printf '  %-32s %6s 个  偏少?\n' "$name" "$n"; OK=0
  fi
}
check_count 're/android/jadx 下的文件' "$ROOT/re/android/jadx/sources" 3000
check_count 're/android/apktool/res 下的文件' "$ROOT/re/android/apktool/res" 1000
check_count 're/android/jadx_extra 下的文件' "$ROOT/re/android/jadx_extra" 10

for k in \
  "re/android/jadx/sources/z1/aae.java" \
  "re/android/jadx/sources/z1/yv.java" \
  "re/android/jadx/sources/com/handjoy/utman/hjdevice/e.java" \
  "re/android/jadx/sources/com/handjoy/utman/hjdevice/i.java" \
  "re/android/jadx/sources/com/handjoy/utman/drag/views/container/DragViewLoadContainer.java" \
  "re/android/apktool/res/values/strings.xml"
do
  if [[ -f "$ROOT/$k" ]]; then printf '  %-64s OK\n' "$k"
  else warn "  $k 缺失"; OK=0; fi
done

echo
if [[ $OK -eq 1 ]]; then
  info '完成。下一步可跑证据校验门禁：'
  info '  python3 tools/collect-audit-refs.py'
else
  warn '产物不完整，请检查上面的提示（常见原因：APK 版本不同、工具版本不匹配）。'
  exit 1
fi
