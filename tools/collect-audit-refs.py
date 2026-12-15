#!/usr/bin/env python3
"""从 docs/*.md 收集被引用的反编译源码，复制成「审核基线集」入库。

背景：docs/13、docs/14、docs/15 里有数百处 `文件:行号` 形式的证据引用，指向
`re/jadx/sources/**`（反编译 Java）。但整个 `re/` 有 137 MB，被 .gitignore 排除，
导致**换机器或用别处克隆仓库时，所有结论都无法被独立验证**，而且 jadx 版本差异
会让行号漂移。

做法：只把文档实际引用到的文件（约 200 个 .java + 十几个 .xml，合计约 1.3 MB）
按**原目录结构、原文件内容**复制到 `docs/android-baseline/`，行号因此保持不变。

用法（在仓库根执行，需要 re/jadx 与 re/apktool 已就绪）：
    python tools/collect-audit-refs.py            # 收集并复制
    python tools/collect-audit-refs.py --check    # 只检查：文档引用的文件是否都在基线集里

基线集是**只读证据**，不要手改；重新反编译后重跑本脚本即可刷新。
"""
import io
import os
import re
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS = os.path.join(ROOT, 'docs')
RE_JADX = os.path.join(ROOT, 're', 'jadx')
RE_APKTOOL = os.path.join(ROOT, 're', 'apktool')
BASELINE = os.path.join(DOCS, 'android-baseline')

# 文档里写的是简称（如 DivideUtman.java），实际文件名带前缀；映射到真实文件
ALIAS = {
    'DivideUtman.java': 'DragViewConfigKeyDivideUtman.java',
    'DoubleClickUtman.java': 'DragViewConfigKeyDoubleClickUtman.java',
    'MotionNormal.java': 'DragViewConfigMotionNormal.java',
}

# 这些是原版 App 集成的第三方触摸注入服务端（assets/support/*.jar），
# 不在 re/jadx 主产物里；docs/02 已说明其来源，基线集不收录。
SKIP = {
    'ActionBuilder.java', 'BasicClientHandler.java', 'CRC16.java', 'EchoServer.java',
    'HMACMD5.java', 'NumberBytes.java', 'PacketData.java', 'QuickServer.java',
    'ReflectInputManager.java', 'ShellUtils.java', 'TouchCommandHandler.java',
    'TouchInput.java', 'TouchServer.java', 'TouchServerSocket.java', 'Utils.java',
    'KeyCode.java', 'MotionBuilder.java', '1.java',
}


def doc_refs():
    """返回文档里引用的 (java 文件名集合, xml 文件名集合)"""
    java, xml = set(), set()
    for fn in os.listdir(DOCS):
        if not fn.endswith('.md'):
            continue
        txt = io.open(os.path.join(DOCS, fn), encoding='utf-8', errors='replace').read()
        for m in re.finditer(r'[\w\-]+\.java', txt):
            java.add(m.group(0))
        for m in re.finditer(r'[\w\-]+\.xml', txt):
            xml.add(m.group(0))
    return java, xml


def index_files(base):
    """文件名 -> 路径（取第一个命中）"""
    idx = {}
    if not os.path.isdir(base):
        return idx
    for root, _dirs, files in os.walk(base):
        for f in files:
            idx.setdefault(f, os.path.join(root, f))
    return idx


def main():
    check_only = '--check' in sys.argv
    java_refs, xml_refs = doc_refs()

    jadx_idx = index_files(RE_JADX)
    apktool_idx = index_files(RE_APKTOOL)

    if not jadx_idx:
        print('!! 找不到 re/jadx（先用 tools/README.md 的步骤反编译）')
        sys.exit(1)

    copied, missing, skipped = 0, [], 0
    total_bytes = 0

    for name in sorted(java_refs):
        real = ALIAS.get(name, name)
        if name in SKIP or real in SKIP:
            skipped += 1
            continue
        src = jadx_idx.get(real)
        if not src:
            missing.append(name)
            continue
        rel = os.path.relpath(src, RE_JADX)
        if check_only:
            if not os.path.exists(os.path.join(BASELINE, 'jadx', rel)):
                missing.append(name)
            continue
        dst = os.path.join(BASELINE, 'jadx', rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)
        copied += 1
        total_bytes += os.path.getsize(src)

    for name in sorted(xml_refs):
        src = apktool_idx.get(name)
        if not src:
            continue
        rel = os.path.relpath(src, RE_APKTOOL)
        if check_only:
            if not os.path.exists(os.path.join(BASELINE, 'apktool', rel)):
                missing.append(name)
            continue
        dst = os.path.join(BASELINE, 'apktool', rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)
        copied += 1
        total_bytes += os.path.getsize(src)

    if check_only:
        if missing:
            print('基线集缺少 %d 个被引用的文件：' % len(missing))
            for m in missing:
                print('  ' + m)
            sys.exit(1)
        print('基线集完整：文档引用的源码都在 docs/android-baseline/ 下')
        return

    print('已复制 %d 个文件（%.2f MB）到 docs/android-baseline/' % (copied, total_bytes / 1024 / 1024))
    if skipped:
        print('跳过 %d 个（第三方触摸服务端，见 docs/02）' % skipped)
    if missing:
        print('未找到 %d 个（文档里用了简称或引用第三方库，可忽略）：' % len(missing))
        for m in missing:
            print('  ' + m)

    # 写一份说明，避免后来者误改基线
    readme = os.path.join(BASELINE, 'README.md')
    if not os.path.isdir(BASELINE):
        os.makedirs(BASELINE, exist_ok=True)
    with io.open(readme, 'w', encoding='utf-8', newline='') as f:
        f.write('# 安卓反编译审核基线（只读）\n\n'
                '这里是 `docs/13`、`docs/14`、`docs/15` 里被引用到的**那一部分**反编译源码，\n'
                '按 `re/jadx`、`re/apktool` 的原目录结构复制，**行号与文档引用一一对应**。\n\n'
                '- 不是完整反编译产物：`re/` 全量为 137 MB（jadx 22 MB + apktool 86 MB + 解包 28 MB），\n'
                '  未入库；这里只放被文档引用到的约 200 个 `.java` 与少量 `.xml`（合计约 1.3 MB）。\n'
                '- **不要手改**：重新反编译后执行 `python tools/collect-audit-refs.py` 刷新。\n'
                '- 校验完整性：`python tools/collect-audit-refs.py --check`\n\n'
                '## 来源与边界\n\n'
                '| 项 | 说明 |\n|---|---|\n'
                '| 来源 | `zhiwan.apk`（Android 版原版 App）经 jadx 1.5.1 / apktool 2.9.3 反编译 |\n'
                '| 用途 | 仅作互操作性对照证据：核对本移植实现的行为是否与安卓原版一致 |\n'
                '| 不含 | 原版资源图片、smali、assets 内第三方 jar（触摸注入服务端，见 `docs/02`） |\n'
                '| 行号 | 与 docs 引用一致；换 jadx 版本重新生成后需复核行号漂移 |\n')
    print('已写 docs/android-baseline/README.md')


if __name__ == '__main__':
    main()
