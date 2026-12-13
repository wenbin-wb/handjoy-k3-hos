# -*- coding: utf-8 -*-
"""把解出的映射点位按不同换算假设画到游戏截图上，肉眼比对哪种假设对得上。"""
import os, sys, tempfile
from PIL import Image, ImageDraw, ImageFont
# decode-map.py 带连字符不能直接 import，用 importlib 按文件路径载入
import importlib.util
_spec = importlib.util.spec_from_file_location('decode_map', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'decode-map.py'))
_mod = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_mod)
decode_main = _mod.main
DESIGN_W, DESIGN_H = _mod.DESIGN_W, _mod.DESIGN_H

here = os.path.dirname(os.path.abspath(__file__))

buf, points, labels, cfg = decode_main()

# 找截图
search_dirs = [here, os.path.join(here, '..', 'docs', 'shots', 'realdevice')]
for d in search_dirs:
    cands = [os.path.join(d, f) for f in os.listdir(d) if f.lower().endswith(('.jpg', '.jpeg')) and 'keylayout' in f]
    if cands:
        break
else:
    cands = []
src = None
for c in cands:
    im = Image.open(c)
    if im.size[0] > im.size[1]:      # 横屏游戏截图
        src = c
        break
if src is None:
    print('没找到横屏截图，现有：', cands)
    sys.exit(1)

img = Image.open(src).convert('RGB')
W, H = img.size
print('截图', src, W, H, '比例 %.3f' % (W / H), ' 设计比例 %.3f' % (DESIGN_W / DESIGN_H))

try:
    font = ImageFont.truetype('C:/Windows/Fonts/msyh.ttc', 26)
except Exception:
    font = ImageFont.load_default()


def draw_hypothesis(name, fn, color, out_name):
    im = img.copy()
    d = ImageDraw.Draw(im, 'RGBA')
    for (dx, dy), lab in zip(points, labels):
        sx, sy = fn(dx, dy, W, H)
        if -50 <= sx <= W + 50 and -50 <= sy <= H + 50:
            r = 22
            d.ellipse([sx - r, sy - r, sx + r, sy + r], outline=color + (255,), width=4)
            d.line([sx - 30, sy, sx + 30, sy], fill=color + (200,), width=2)
            d.line([sx, sy - 30, sx, sy + 30], fill=color + (200,), width=2)
            d.text((sx + 26, sy - 34), lab, fill=color + (255,), font=font)
    d.text((20, 16), name, fill=color + (255,), font=font)
    out = os.path.join(tempfile.gettempdir(), out_name)
    im.save(out)
    print('已保存', out)


# 假设 A：按轴等比（比例映射）——设计 0..5760 → 屏宽，0..3240 → 屏高
def hyp_axis(dx, dy, W, H):
    return (dx / DESIGN_W * W, dy / DESIGN_H * H)


# 假设 B：等比缩放 + 水平居中（fit by height，左右留边）
def hyp_fit_h(dx, dy, W, H):
    k = H / DESIGN_H
    used_w = DESIGN_W * k
    off = (W - used_w) / 2
    return (off + dx * k, dy * k)


# 假设 C：等比缩放 + 垂直居中（fit by width，上下裁切）
def hyp_fit_w(dx, dy, W, H):
    k = W / DESIGN_W
    used_h = DESIGN_H * k
    off = (H - used_h) / 2
    return (dx * k, off + dy * k)


draw_hypothesis('假设A：按轴等比铺满（当前实现）', hyp_axis, (255, 60, 60), 'overlay-A.png')
draw_hypothesis('假设B：等比缩放+水平居中', hyp_fit_h, (60, 220, 60), 'overlay-B.png')
draw_hypothesis('假设C：等比缩放+垂直居中(上下裁)', hyp_fit_w, (80, 160, 255), 'overlay-C.png')
