"""绘图基元：文字、面板、线段、数据卡片、曲线图。"""
import math
import re

import numpy as np
import skia

WHITE, GREY, DIM = (255, 255, 255), (190, 199, 210), (150, 160, 172)
ORANGE, CYAN, GREEN, PINK = (255, 162, 58), (73, 211, 255), (155, 229, 100), (255, 122, 182)
YELLOW, RED, BLUE = (255, 236, 92), (255, 96, 84), (150, 190, 255)
VEHICLE_COLORS = [ORANGE, CYAN, GREEN, PINK]

_manager, _fonts = skia.FontMgr(), {}


def color(rgb, alpha=1.0):
    return skia.Color(*(int(c) for c in rgb), int(max(0.0, min(1.0, alpha)) * 255))


def fill(rgb, alpha=1.0, **options):
    return skia.Paint(Color=color(rgb, alpha), AntiAlias=True, **options)


def stroke(rgb, width, alpha=1.0, **options):
    return fill(rgb, alpha, Style=skia.Paint.kStroke_Style, StrokeWidth=width, StrokeJoin=skia.Paint.kRound_Join, **options)


def font(size, weight=400, family="PingFang SC"):
    key = size, weight, family
    if key not in _fonts:
        face = _manager.matchFamilyStyle(family, skia.FontStyle(weight, 5, skia.FontStyle.kUpright_Slant))
        _fonts[key] = skia.Font(face, size)
        _fonts[key].setEdging(skia.Font.Edging.kAntiAlias)
        _fonts[key].setSubpixel(True)
    return _fonts[key]


def width_of(string, size, weight=400, family="PingFang SC"):
    return font(size, weight, family).measureText(string)


def text(cv, string, x, y, size=24, rgb=WHITE, weight=400, alpha=1.0, align="l", family="PingFang SC"):
    w = width_of(string, size, weight, family)
    x -= {"l": 0, "c": w / 2, "r": w}[align]
    cv.drawString(string, x, y, font(size, weight, family), fill(rgb, alpha))
    return w


def panel(cv, x, y, w, h, alpha=0.72, radius=10):
    cv.drawRoundRect(skia.Rect.MakeXYWH(x, y, w, h), radius, radius, fill((10, 15, 22), alpha))


def wrap(string, size, width):
    """按宽度换行。连续的字母、数字和单位不拆开，标点不放在行首。"""
    lines, current = [], ""
    for word in re.findall(r"[!-~]+(?: [!-~]+)*[，。；：、）]*|.[，。；：、）]*", string):
        if current and width_of(current + word, size) > width:
            lines.append(current.rstrip())
            current = word.lstrip()
        else:
            current += word
    return lines + [current]


def line(cv, ends, rgb, alpha=1.0, width=2.0, dash=None):
    if not ends or max(abs(v) for point in ends for v in point) > 2e4:
        return
    paint = stroke(rgb, width, alpha, StrokeCap=skia.Paint.kRound_Cap)
    if dash:
        paint.setPathEffect(skia.DashPathEffect.Make(dash, 0))
    cv.drawLine(*ends[0], *ends[1], paint)


def polygon(cv, points, rgb, alpha):
    if any(p is None or max(abs(p[0]), abs(p[1])) > 1e4 for p in points):
        return
    path = skia.Path()
    path.addPoly([skia.Point(*p) for p in points], True)
    cv.drawPath(path, fill(rgb, alpha))


def arrow(cv, ends, rgb, alpha=1.0, width=5.0):
    if not ends:
        return
    (x0, y0), (x1, y1) = ends
    if math.hypot(x1 - x0, y1 - y0) < 12 or max(abs(v) for v in (x0, y0, x1, y1)) > 1e4:
        return
    line(cv, ends, (10, 14, 20), 0.7 * alpha, width + 4)
    line(cv, ends, rgb, alpha, width)
    g = math.atan2(y1 - y0, x1 - x0)
    head = width * 2.9
    polygon(cv, [(x1 + math.cos(g + turn) * head, y1 + math.sin(g + turn) * head) for turn in (0, 2.4, -2.4)], rgb, alpha)


def card(cv, x, y, w, title, rgb, rows, badge=None):
    """标题加若干「名称 数值 单位」。返回占用高度。"""
    h = 48 + 27 * len(rows)
    panel(cv, x, y, w, h)
    cv.drawRoundRect(skia.Rect.MakeXYWH(x, y, 5, h), 2, 2, fill(rgb))
    text(cv, title, x + 20, y + 31, 23, rgb, 600)
    if badge:
        label, tone = badge
        w_label = text(cv, label, x + w - 16, y + 30, 19, tone, 500, align="r")
        cv.drawCircle(x + w - 16 - w_label - 12, y + 24, 4.5, fill(tone))
    for i, (name, value, unit) in enumerate(rows):
        row_y = y + 60 + 27 * i
        text(cv, name, x + 20, row_y, 19, GREY)
        text(cv, unit, x + w - 74, row_y, 17, DIM)
        text(cv, value, x + w - 84, row_y, 21, WHITE, 500, align="r")
    return h


def graph(cv, x, y, w, h, title, unit, series, now, span, bounds, marks=(), fmt="%.1f"):
    """series 为 [(颜色, [(t, v), …])]，只画到 now。"""
    panel(cv, x, y, w, h)
    text(cv, title, x + 18, y + 29, 19, GREY, 500)
    gx, gy, gw, gh = x + 18, y + 44, w - 36, h - 60
    (t0, t1), (lo, hi) = span, bounds
    px = lambda t: gx + gw * (t - t0) / (t1 - t0)
    py = lambda v: gy + gh * (1 - (min(max(v, lo), hi) - lo) / (hi - lo))
    line(cv, ((gx, gy + gh), (gx + gw, gy + gh)), WHITE, 0.3, 1)
    for below, (value, label, rgb) in enumerate(marks):
        line(cv, ((gx, py(value)), (gx + gw, py(value))), rgb, 0.75, 1.5, [7, 6])
        text(cv, label, gx + gw, py(value) + (17 if below else -5), 16, rgb, align="r")
    right = x + w - 18
    for rgb, points in reversed(series):
        shown = [(t, v) for t, v in points if t <= now]
        if not shown:
            continue
        shown.append((min(now, points[-1][0]), float(np.interp(now, *zip(*points)))))
        path = skia.Path()
        path.addPoly([skia.Point(px(t), py(v)) for t, v in shown], False)
        cv.drawPath(path, stroke(rgb, 3))
        cv.drawCircle(px(shown[-1][0]), py(shown[-1][1]), 5, fill(rgb))
        right -= text(cv, fmt % shown[-1][1] + " " + unit, right, y + 29, 20, rgb, 600, align="r") + 18
