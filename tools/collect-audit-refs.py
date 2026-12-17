#!/usr/bin/env python3
"""校验 docs 里的 `文件:行号` 证据引用，是否都能在本仓反编译产物里找到。

背景：docs/13、docs/14、docs/15 有数百处证据引用，指向 `re/android/jadx/sources/**`（反编译 Java）
与 `re/android/apktool`（资源/文案/布局）。

前置：`re/android/` 需先由 `tools/decompile.sh`（或 `decompile.ps1`）生成 —— 仓库提交
`apps/android/zhiwan_1.30.3.3326.apk`（当前默认基准）及 `apps/android/zhiwan.apk`（早期归档），反编译产物不入库。

用法（在仓库根执行）：
    python tools/collect-audit-refs.py            # 只检查文件是否存在
    python tools/collect-audit-refs.py --line     # 额外校验 `file.java:123` 的行号（仅提示）
    python tools/collect-audit-refs.py --line --strict   # 行号越界也算失败（CI 用）

退出码：全部命中返回 0；有缺失或行号越界返回 1，可作为 CI 门禁。

注意同名文件：反编译产物里 `d.java`、`a.java`、`b.java` 这类名字在不同包下大量重复
（如 `com/handjoy/utman/hjdevice/d.java` 与 `z1/d.java`）。所以行号校验必须对**所有**
同名候选逐一尝试，只要有一个能满足行号即视为通过，否则会大量误报。
"""
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS = os.path.join(ROOT, 'docs')
RE_DIR = os.path.join(ROOT, 're', 'android')

# 文档里写的是简称（如 DivideUtman.java），实际文件名带前缀
ALIAS = {
    'DivideUtman.java': 'DragViewConfigKeyDivideUtman.java',
    'DoubleClickUtman.java': 'DragViewConfigKeyDoubleClickUtman.java',
    'MotionNormal.java': 'DragViewConfigMotionNormal.java',
}

# 原版 App 集成的第三方触摸注入服务端（assets/support/*.jar），不在 re/android/jadx 主产物内
SKIP = {
    'ActionBuilder.java', 'BasicClientHandler.java', 'CRC16.java', 'EchoServer.java',
    'HMACMD5.java', 'NumberBytes.java', 'PacketData.java', 'QuickServer.java',
    'ReflectInputManager.java', 'ShellUtils.java', 'TouchCommandHandler.java',
    'TouchInput.java', 'TouchServer.java', 'TouchServerSocket.java', 'Utils.java',
    'KeyCode.java', 'MotionBuilder.java', '1.java',
}

# 只跳过「APK 解包中间物」这一棵目录。注意不能简单地按子串 "apk" 判断，
# 否则会把 re/android/apktool（恰恰是必需的资源产物）也跳过。
SKIP_DIR = os.path.join(RE_DIR, 'apk')


def index_re():
    """文件名 -> [候选路径列表]（同名文件全部保留，便于行号校验逐一尝试）"""
    idx = {}
    if not os.path.isdir(RE_DIR):
        print('!! 找不到 re/android/（反编译产物不入库，需本地生成）。请先执行：')
        print('     bash tools/decompile.sh           # macOS / Linux（Git Bash 亦可）')
        print('     pwsh -File tools/decompile.ps1    # Windows')
        print('   或从旧机器直接拷 re/ 目录过来。详见 tools/README.md')
        return idx
    for root, dirs, files in os.walk(RE_DIR):
        # 精确跳过 re/android/apk 目录树
        if os.path.abspath(root) == os.path.abspath(SKIP_DIR) or \
                os.path.abspath(root).startswith(os.path.abspath(SKIP_DIR) + os.sep):
            dirs[:] = []
            continue
        for f in files:
            if f == 'aux.java':  # Windows 保留名，无法索引
                continue
            idx.setdefault(f, []).append(os.path.join(root, f))
    return idx


def doc_refs():
    java, xml, lined = set(), set(), []
    for fn in sorted(os.listdir(DOCS)):
        if not fn.endswith('.md'):
            continue
        txt = io.open(os.path.join(DOCS, fn), encoding='utf-8', errors='replace').read()
        java.update(m.group(0) for m in re.finditer(r'[\w\-]+\.java', txt))
        xml.update(m.group(0) for m in re.finditer(r'[\w\-]+\.xml', txt))
        for m in re.finditer(r'([\w\-]+\.java):(\d+)(?:-(\d+))?', txt):
            lined.append((fn, m.group(1), int(m.group(2)), m.group(3)))
    return java, xml, lined


def main():
    check_line = '--line' in sys.argv
    idx = index_re()
    if not idx:
        sys.exit(1)

    java_refs, xml_refs, lined = doc_refs()
    missing = []
    for name in sorted(java_refs | xml_refs):
        if name in SKIP:
            continue
        real = ALIAS.get(name, name)
        if real not in idx:
            missing.append(name)

    if missing:
        print('文档引用了但 re/ 里找不到的（%d 个）：' % len(missing))
        for m in missing:
            print('  ' + m)
    else:
        print('文档引用的 %d 个源码/资源文件全部在 re/ 下命中'
              % len((java_refs | xml_refs) - SKIP))

    bad_lines = 0
    if check_line and lined:
        print('\n行号抽查（共 %d 处 `file:line` 引用；同名文件全部候选都试过）：' % len(lined))
        for doc, fname, ln, end in lined:
            real = ALIAS.get(fname, fname)
            cands = idx.get(real)
            if not cands:
                continue
            hi = int(end) if end else ln
            ok = False
            best_total = 0
            for p in cands:
                try:
                    total = sum(1 for _ in io.open(p, encoding='utf-8', errors='replace'))
                except OSError:
                    continue
                best_total = max(best_total, total)
                if hi <= total:
                    ok = True
                    break
            if not ok:
                bad_lines += 1
                print('  !! %s 引用 %s:%d，但同名候选里最长的也只有 %d 行（疑似版本漂移）'
                      % (doc, fname, hi, best_total))
        if bad_lines == 0:
            print('  所有 `file:line` 引用均能在某个同名文件的范围内对上')

    # 默认只把「文件找不到」当门禁；行号漂移仅提示。
    # 原因：文档里会刻意保留「初版写错、后更正」的历史记录
    # （如 docs/12 的 acc.java:17-31 更正说明），那类引用按设计就是越界的。
    # 需要严格门禁时加 --strict。
    strict = '--strict' in sys.argv
    sys.exit(1 if (missing or (strict and bad_lines)) else 0)


if __name__ == '__main__':
    main()
