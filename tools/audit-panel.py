#!/usr/bin/env python3
"""审计安卓键位设置面板的「真实可见控件」。

用法（在仓库根目录执行，需要 re/android/jadx 与 re/android/apktool 已就绪）：
    python tools/audit-panel.py dump      # 导出各面板布局的控件 id / 文案
    python tools/audit-panel.py visible   # 交叉 XML 初始 visibility 与代码 setVisibility()
    python tools/audit-panel.py fields    # 把 setVisibility 的字段映射回具体控件

为什么需要它：逍遥模式各 *Utman 配置面板里，很多控件在 XML 里是 `visibility="gone"`，
只有代码里被 setVisibility(0) 才真正显示。**只读 XML 或只读 Java 都会得出错误结论**，
必须两边交叉核对。docs/14 §5/§7 的结论就是用这三个视图得出来的。

结论口径见 docs/14-android-parity-audit.md 与 docs/13-interaction-redesign.md。
"""
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RE_JADX = os.path.join(ROOT, 're', 'android', 'jadx', 'sources')
RE_RES = os.path.join(ROOT, 're', 'android', 'apktool', 'res')
CONFIG_DIR = os.path.join(RE_JADX, 'com', 'handjoy', 'utman', 'drag', 'views', 'config')

# 逍遥模式实际会用到的面板（type = UI 索引；见 docs/14 §1.3）
PANELS = [
    ('普通点击 type1', 'drag_config_setting_normal_view_utman', 'DragViewConfigKeyNormalUtman'),
    ('按下点击 type17', 'drag_config_setting_normal_view', 'DragViewConfigKeyPressClick'),
    ('按下抬起 type10', 'drag_config_setting_normal_view_utman', 'DragViewConfigKeyDoubleClickUtman'),
    ('连续点击 type7', 'drag_config_setting_repeat_view_utman', 'DragViewConfigKeyRepeatUtman'),
    ('分身模式 type8', 'drag_config_setting_key_divide_utman', 'DragViewConfigKeyDivideUtman'),
    ('吃鸡视角 type13', 'drag_config_setting_key_strafe_view', 'DragViewConfigKeyLocalMUtman'),
]


def find_layout(name):
    for sub in ('layout-land', 'layout'):
        p = os.path.join(RE_RES, sub, name + '.xml')
        if os.path.exists(p):
            return p
    return None


def read_strings():
    p = os.path.join(RE_RES, 'values', 'strings.xml')
    if not os.path.exists(p):
        return {}
    txt = io.open(p, encoding='utf-8', errors='replace').read()
    out = {}
    for m in re.finditer(r'<string name="([^"]+)"[^>]*>(.*?)</string>', txt, re.S):
        val = re.sub(r'<[^>]+>', '', m.group(2))
        out[m.group(1)] = re.sub(r'\s+', ' ', val).strip()
    return out


def resolve(value, strings):
    if value.startswith('@string/'):
        key = value[8:]
        return '%s「%s」' % (key, strings.get(key, '?'))
    return value


def view_dump():
    strings = read_strings()
    for title, layout, _java in PANELS:
        p = find_layout(layout)
        print('=' * 70)
        print('### %s -> %s' % (title, 'FOUND' if p else 'MISSING'))
        if not p:
            continue
        raw = io.open(p, encoding='utf-8', errors='replace').read()
        ids, seen = re.findall(r'android:id="@id/(\w+)"', raw), []
        for i in ids:
            if i not in seen:
                seen.append(i)
        print('  控件 id: %s' % ', '.join(seen))
        texts = [resolve(t, strings) for t in re.findall(r'android:text="([^"]+)"', raw)]
        hints = [resolve(t, strings) for t in re.findall(r'android:hint="([^"]+)"', raw)]
        if texts:
            print('  文案: %s' % ' | '.join(texts))
        if hints:
            print('  提示: %s' % ' | '.join(hints))
        print()


def parse_visibility(raw):
    out = {}
    for m in re.finditer(r'<[^>]*android:id="@id/(\w+)"[^>]*>', raw):
        vis = re.search(r'android:visibility="(\w+)"', m.group(0))
        out[m.group(1)] = vis.group(1) if vis else 'visible'
    return out


def java_calls(cls):
    p = os.path.join(CONFIG_DIR, cls + '.java')
    if not os.path.exists(p):
        return []
    txt = io.open(p, encoding='utf-8', errors='replace').read()
    return re.findall(r'this\.(\w+)\.setVisibility\((\d)\)', txt)


def java_field_map(cls):
    p = os.path.join(CONFIG_DIR, cls + '.java')
    if not os.path.exists(p):
        return {}, ''
    txt = io.open(p, encoding='utf-8', errors='replace').read()
    out = {}
    for m in re.finditer(r'this\.(\w+)\s*=\s*\([^)]*\)\s*\w*\.?findViewById\(R\.id\.(\w+)\)', txt):
        out[m.group(1)] = m.group(2)
    return out, txt


def view_visible():
    for title, layout, cls in PANELS:
        p = find_layout(layout)
        print('=' * 66)
        print('%s  (%s)' % (title, cls))
        if not p:
            print('  布局缺失')
            continue
        vis = parse_visibility(io.open(p, encoding='utf-8', errors='replace').read())
        interesting = {k: v for k, v in vis.items()
                       if ('container' in k or 'seek_bar' in k or 'toggle' in k)}
        print('  容器初始可见性:')
        for k, v in sorted(interesting.items()):
            print('    %-52s %s' % (k, v))
        calls = java_calls(cls)
        if calls:
            print('  代码 setVisibility: %s' % ', '.join('%s=%s' % (a, b) for a, b in calls))
        print()


def view_fields():
    for title, layout, cls in PANELS:
        fm, txt = java_field_map(cls)
        print('=' * 66)
        print('%s  (%s)' % (title, cls))
        for f, v in re.findall(r'this\.(\w+)\.setVisibility\((\d)\)', txt):
            print('  字段 %-4s -> 控件 %-46s setVisibility(%s)' % (f, fm.get(f, '?'), v))
        print()


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else 'visible'
    if mode == 'dump':
        view_dump()
    elif mode == 'visible':
        view_visible()
    elif mode == 'fields':
        view_fields()
    else:
        print(__doc__)
        sys.exit(1)


if __name__ == '__main__':
    main()
