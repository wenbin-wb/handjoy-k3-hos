#!/usr/bin/env python3
"""按括号深度打印反编译产物里的方法体，用来正确阅读「排除法」结构的嵌套 if。

用法（在仓库根目录执行）：
    python tools/parse-if-depth.py <java 文件> <起始行> <结束行>

为什么要这个工具：jadx 反编译常把 switch/嵌套 if 展开成多层「if (i != X) { ... }」，
线性阅读会把 `return` 归到错误的层级，从而得出相反的结论。

真实案例（docs/14 §7.4 教训 1）：z1/acj.java 的 `b(Context,int)` 里
  if (i != 200) { if (i != 700) { if (i != 800) { switch... } return「按键宏」 }
    return「弹窗模式」 } return「普通点击」
即 i==200 返回「普通点击」、i==800 才是「弹窗模式」。当初按线性顺序读成了
i==200 → 「弹窗模式」，据此改错了面板项名，被独立复核纠正。

输出带 `|    |` 形式的缩进柱，直接看柱宽即可判断某行属于第几层。
"""
import io
import os
import sys


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        sys.exit(1)
    path = sys.argv[1]
    if not os.path.isabs(path):
        path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), path)
    start = int(sys.argv[2])
    end = int(sys.argv[3])
    lines = io.open(path, encoding='utf-8', errors='replace').read().split('\n')
    depth = 0
    for i in range(max(0, start - 1), min(len(lines), end)):
        s = lines[i]
        code = s.split('//')[0]
        if s.strip():
            print('%4d |%s| %s' % (i + 1, ' ' * max(0, depth), s.rstrip()))
        depth += code.count('{') - code.count('}')


if __name__ == '__main__':
    main()
