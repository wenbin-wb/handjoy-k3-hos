# -*- coding: utf-8 -*-
"""
把键盘里那套 225 字节映射解出来，按坐标换算画到游戏截图上，肉眼核对是否重合。
解码逻辑逐行移植自 hosapp/entry/src/main/ets/protocol/XiaoyaoCodec.ets（decode 系列）。
自校验：必须消费完 184 字节指令流、得到 22 个按键、类型分布为 type20x1/type1x17/type8x1/type13x1/type17x2。
"""
import sys, os
from PIL import Image, ImageDraw, ImageFont

DESIGN_W, DESIGN_H = 5760, 3240
STREAM_OFF = 41

# ---- opcodes ----
K_QUESTION = 129
K_RIGHT_SHIFT = 130
K_LEFT_CTRL = 131
K_LIFT_WIN = 132
K_LEFT_ALT = 133
K_SPACE = 134
K_RIGHT_ALT = 135
K_RIGHT_WIN = 136
K_PRINT_SCREEN = 144
K_NUM_9 = 160
KEY_DOWN_NO_UP = 128
POINT_UP_ZERO = 176
POINT_UP_NONZERO = 177
TYPE7_KBD = 192
USB_TAIL = 240
MODE_UP_ZERO, MODE_POINT, MODE_PERIOD, MODE_NO_REPEAT = 0, 2, 3, 16
T_NORMAL, T_MOBA, T_AUTO, T_MULTI, T_DOUBLE, T_KEEP, T_CLICK, T_FIRE, T_MACRO = 1, 3, 7, 8, 10, 13, 17, 20, 23


class R:
    def __init__(self, buf, base, end):
        self.b = buf
        self.base = base
        self.end = min(end, len(buf))
        self.pos = 0

    def rem(self):
        return self.end - self.base - self.pos

    def peek(self, i):
        p = self.base + self.pos + i
        return -1 if p >= self.end else self.b[p]

    def u8(self):
        p = self.base + self.pos
        if p >= self.end:
            return -1
        self.pos += 1
        return self.b[p]

    def u16(self):
        lo = self.u8()
        hi = self.u8()
        return lo | (hi << 8)

    def skip(self, n):
        self.pos += n


def design_pt(dx, dy):
    """设备坐标 → 设计坐标（XiaoyaoCodec.designPoint）：[devY, 3240 - devX]"""
    return (dy, DESIGN_H - dx)


def freq_to_period(f):
    v = (((10 - f) / 9) * 1970 + 30) / 10
    return int(v + 0.5) if v >= 0 else -int(-v + 0.5)


def period_to_freq(p):
    for f in range(0, 11):
        if freq_to_period(f) == p:
            return f
    return -1


class Atom:
    def __init__(self):
        self.type = T_NORMAL
        self.key = 0
        self.upmouse = 0
        self.count = 1
        self.group = -1
        self.from_mouse = False
        self.pts = []
        self.freq = 0
        self.macro = -1
        self.switch_key = 0
        self.force_no_repeat = False


def push_point(a, rd):
    dx = rd.u16()
    dy = rd.u16()
    p = design_pt(dx, dy)
    a.pts.append(p)


def attach_switch(atoms, code, dev, mouse_form):
    for i in range(len(atoms) - 1, -1, -1):
        if atoms[i].type == T_FIRE:
            atoms[i].switch_key = code
            return


def decode_record_family(rd, atoms, unknown):
    flag = rd.peek(1)
    if flag != 1:
        unknown.append(K_QUESTION)
        rd.skip(1)
        return
    mode = rd.peek(3)
    if mode == K_LIFT_WIN:          # type20 switchKey 前缀 [81][01][k][132]
        rd.skip(2)
        dev = rd.u8()
        rd.skip(1)
        attach_switch(atoms, dev, dev, True)
        return
    rd.skip(2)
    b = rd.u8()
    m = rd.u8()
    a = Atom()
    a.from_mouse = True
    a.key = b
    if m == MODE_UP_ZERO:
        a.type = T_NORMAL
        a.upmouse = 0
        push_point(a, rd)
        atoms.append(a)
        return
    if m == MODE_POINT:
        a.type = T_CLICK
        a.group = MODE_POINT
        push_point(a, rd)
        atoms.append(a)
        return
    if m == MODE_PERIOD:
        pb = rd.u8()
        sign = pb - 256 if pb > 127 else pb
        if period_to_freq(pb) >= 0:
            a.type = T_AUTO
            a.freq = period_to_freq(pb)
        else:
            a.type = T_FIRE
            a.freq = 10 - int(sign / 2)
        push_point(a, rd)
        atoms.append(a)
        return
    if m == MODE_NO_REPEAT:
        a.type = T_FIRE
        a.force_no_repeat = True
        push_point(a, rd)
        atoms.append(a)
        return
    unknown.append(K_QUESTION)


def decode_keys(rd, cfg, unknown):
    atoms = []
    while rd.rem() > 0:
        op = rd.peek(0)
        if op == USB_TAIL:
            rd.skip(1)
            if rd.rem() > 0:
                rd.skip(1)
            continue
        if op == K_LIFT_WIN:
            if rd.peek(2) == K_LEFT_ALT:        # 重复点击尾 [132][k][133]
                rd.skip(1)
                rd.u8()
                rd.skip(1)
                continue
            if rd.peek(2) == K_LIFT_WIN:        # type20 switchKey（键盘形态）[132][k][132]
                rd.skip(1)
                dev = rd.u8()
                rd.skip(1)
                attach_switch(atoms, dev, dev, False)
                continue
            unknown.append(op)
            rd.skip(1)
            continue
        if op == K_QUESTION:
            decode_record_family(rd, atoms, unknown)
            continue
        if op in (KEY_DOWN_NO_UP, K_PRINT_SCREEN, K_NUM_9):
            flag = rd.u8()
            a = Atom()
            a.type = T_NORMAL
            a.key = rd.u8()
            a.upmouse = 0 if flag == KEY_DOWN_NO_UP else (1 if flag == K_PRINT_SCREEN else 2)
            a.group = op
            push_point(a, rd)
            atoms.append(a)
            continue
        if op == K_RIGHT_ALT:                    # type3
            rd.skip(1)
            a = Atom()
            a.type = T_MOBA
            a.key = rd.u8()
            rd.u8()
            rd.skip(1)
            push_point(a, rd)
            rd.u16()
            a.count = 2
            atoms.append(a)
            continue
        if op == K_LEFT_ALT:                     # type13
            rd.skip(1)
            a = Atom()
            a.type = T_KEEP
            a.key = rd.u8()
            rd.skip(1)
            push_point(a, rd)
            atoms.append(a)
            continue
        if op in (POINT_UP_ZERO, POINT_UP_NONZERO):   # type10/17/8
            a = Atom()
            a.type = T_CLICK
            a.upmouse = 1 if op == POINT_UP_NONZERO else 0
            a.group = op
            rd.skip(1)
            a.key = rd.u8()
            push_point(a, rd)
            atoms.append(a)
            continue
        if op == TYPE7_KBD:                      # type7
            rd.skip(1)
            a = Atom()
            a.type = T_AUTO
            a.key = rd.u8()
            a.freq = period_to_freq(rd.u8())
            push_point(a, rd)
            atoms.append(a)
            continue
        if op == K_RIGHT_WIN:                    # type23 宏
            rd.skip(1)
            a = Atom()
            a.type = T_MACRO
            a.key = rd.u8()
            a.macro = rd.u8()
            atoms.append(a)
            continue
        unknown.append(op)
        rd.skip(1)
    return atoms


def merged_type(a):
    if a.from_mouse:
        return T_MULTI
    if len(a.pts) == 2 and a.upmouse == 0:
        return T_DOUBLE
    return T_MULTI


def reconcile(atoms, target):
    total = sum(a.count for a in atoms)
    guard = 0
    while total > target and guard < 4096:
        guard += 1
        merged = False
        for i in range(len(atoms) - 1):
            a, b = atoms[i], atoms[i + 1]
            if (a.group >= 0 and b.group >= 0 and a.group == b.group and
                    a.key == b.key and a.upmouse == b.upmouse and a.from_mouse == b.from_mouse):
                a.pts.extend(b.pts)
                atoms.pop(i + 1)
                a.type = merged_type(a)
                total -= 1
                merged = True
                break
        if not merged:
            break


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    cand = [os.path.join(here, 'slot-A-readback-225B.txt'),
            os.path.join(here, '..', 'docs', 'shots', 'realdevice', 'slot-A-readback-225B.txt')]
    hex_path = next((c for c in cand if os.path.exists(c)), cand[0])
    hex_txt = open(hex_path, encoding='utf-8').read()
    buf = [int(t, 16) for t in hex_txt.split() if len(t) == 2]
    print('总字节', len(buf))
    stream_len = buf[39] | (buf[40] << 8)
    record_count = buf[38]
    print('记录数', record_count, ' 指令流长度', stream_len)

    rd = R(buf, STREAM_OFF, STREAM_OFF + stream_len)
    cfg = {'mouse': None, 'dir': None, 'motions': []}
    unknown = []

    # 鼠标段 [81 00 01 dx dy speed]
    if rd.peek(0) == K_QUESTION and rd.peek(1) == 0:
        rd.skip(2)
        rd.skip(1)
        dx, dy = rd.u16(), rd.u16()
        sp = rd.u16()
        cfg['mouse'] = (design_pt(dx, dy), sp)
        if rd.peek(0) == K_QUESTION and rd.peek(1) == 1 and rd.peek(2) == 3 and rd.peek(3) == K_QUESTION:
            rd.skip(4)
        non_key = 2
    else:
        non_key = 0

    # 方向盘 [83 up right down left 02 dx dy r]
    if rd.peek(0) == K_LEFT_CTRL:
        rd.skip(1)
        keys = [rd.u8() for _ in range(4)]
        rd.skip(1)
        dx, dy = rd.u16(), rd.u16()
        r = rd.u16()
        cfg['dir'] = (design_pt(dx, dy), r, keys)
        if rd.peek(0) == K_LIFT_WIN and rd.peek(2) == K_RIGHT_SHIFT:
            rd.skip(1)
            rd.u8()
            rd.skip(1)
            non_key += 3
        else:
            non_key += 2

    # 摇杆 [82|86 dx dy r]
    while rd.peek(0) in (K_RIGHT_SHIFT, K_SPACE):
        op = rd.u8()
        dx, dy = rd.u16(), rd.u16()
        r = rd.u16()
        cfg['motions'].append((1 if op == K_RIGHT_SHIFT else 2, design_pt(dx, dy), r))
        if rd.peek(0) == K_LIFT_WIN and rd.peek(2) == K_RIGHT_SHIFT:
            rd.skip(1)
            rd.u8()
            rd.skip(1)
            non_key += 2
        else:
            non_key += 1

    atoms = decode_keys(rd, cfg, unknown)
    print('剩余未消费字节', rd.rem(), ' 未知 opcode', unknown, ' 非按键记录数', non_key)
    reconcile(atoms, max(0, record_count - non_key))

    from collections import Counter
    types = Counter(a.type for a in atoms)
    print('按键数', len(atoms), ' 类型分布', dict(sorted(types.items())))

    points = []
    labels = []
    if cfg['mouse']:
        points.append(cfg['mouse'][0]); labels.append('视角')
    if cfg['dir']:
        points.append(cfg['dir'][0]); labels.append('方向盘')
    for mid, p, r in cfg['motions']:
        points.append(p); labels.append('摇杆%d' % mid)
    for i, a in enumerate(atoms):
        for pt in a.pts:
            points.append(pt)
            labels.append('t%d' % a.type)

    print('总点位', len(points))
    return buf, points, labels, cfg


if __name__ == '__main__':
    main()
