"""慢放时叠加在画面上的内容：场景内的标注，以及右侧的数据栏。"""
import math

import numpy as np
import skia

from draw import *
from film import BOX_EDGES, BRAKE, FLAGS, POS, SPEED, STEER, THROTTLE, TILT, VEHICLES, basis, box_corners

KIND = {"prison_cart": "囚车", "cart": "马车", "handcart": "小推车", "vphys_wagon": "货车", "vphys_wedge": "楔形车", "vphys_ram": "撞槌车",
        "vphys_tower": "瞭望塔车", "vphys_flatbed": "平板车", "vphys_log": "圆木", "vphys_crate": "木箱"}
OVERTURNED, INVERTED, SLEEPING, FROZEN = 1, 2, 8, 16
COLUMN_X, COLUMN_W = 1440, 440


def state(flags):
    if flags & FROZEN:
        return "冻结", BLUE
    if flags & OVERTURNED:
        return ("倾覆 · 倒扣" if flags & INVERTED else "倾覆"), RED
    return ("休眠", DIM) if flags & SLEEPING else ("活动", GREEN)


# ---------------------------------------------------------------- 场景内

def hull(points):
    """投影点的凸包。"""
    points = sorted(points)
    def half(sequence):
        chain = []
        for p in sequence:
            while len(chain) > 1 and (chain[-1][0] - chain[-2][0]) * (p[1] - chain[-2][1]) <= (chain[-1][1] - chain[-2][1]) * (p[0] - chain[-2][0]):
                chain.pop()
            chain.append(p)
        return chain[:-1]
    path = skia.Path()
    path.addPoly([skia.Point(*p) for p in half(points) + half(points[::-1])], True)
    return path


def shapes(cv, camera, boxes, balls, rgb, alpha=1.0, width=1.8):
    """画一组碰撞形状：合成一条外轮廓，落在模型上的棱线压得很淡，让模型本身看得清。"""
    outline = skia.Path()
    for corners in boxes:
        points = [camera.point(p) for p in corners]
        whole = all(p and max(abs(p[0]), abs(p[1])) < 1e4 for p in points)
        if whole:
            outline = skia.Op(outline, hull(points), skia.PathOp.kUnion_PathOp)
        for i, j in BOX_EDGES:
            line(cv, camera.line(corners[i], corners[j]), rgb, (0.2 if whole else 0.5) * alpha, 1.2)
    for middle, radius in balls:
        ring = [camera.point(middle + (camera.x * math.cos(a) + camera.z * math.sin(a)) * radius) for a in np.arange(0, 2 * math.pi, math.pi / 16)]
        if all(ring):
            circle = hull(ring)
            outline = skia.Op(outline, circle, skia.PathOp.kUnion_PathOp)
            cv.drawPath(circle, stroke(WHITE, 1.2, 0.3 * alpha))
    cv.drawPath(outline, stroke(rgb, width, 0.8 * alpha))


def body(cv, camera, film, prop, vehicle, rgb, alpha=1.0, width=1.8):
    """求解器使用的碰撞形状。"""
    origin, rotation = basis(vehicle)
    parts = VEHICLES[film.kinds[prop]]["shapes"]
    shapes(cv, camera, [box_corners(n[:3], n[3:6], n[6:]) @ rotation.T + origin for kind, n in parts if kind == "box"],
           [(rotation @ np.array(n[:3]) + origin, n[3]) for kind, n in parts if kind != "box"], rgb, alpha, width)


def center(cv, camera, film, prop, vehicle):
    p = camera.point(film.center_of_mass(prop, vehicle))
    if p:
        cv.drawCircle(*p, 7, fill((10, 14, 20), 0.9))
        cv.drawCircle(*p, 4.6, fill(YELLOW))
    return p


def velocity(cv, camera, film, prop, vehicle, speed):
    if np.linalg.norm(speed) > 0.4:
        start = film.center_of_mass(prop, vehicle)
        arrow(cv, camera.line(start, start + speed * 0.16), YELLOW, width=3.5)


def tag(cv, camera, film, prop, vehicle, name, rgb, taken):
    """载具头顶的名字，和右侧卡片同色。位置被撞击标注占用时不画。"""
    entry = VEHICLES[film.kinds[prop]]
    top = max(n[2] + (n[5] if shape == "box" else n[3]) for shape, n in entry["shapes"])
    p = camera.point(film.center_of_mass(prop, vehicle) + np.array([0, 0, top - entry["com"][2] + 0.7]))
    if p and 40 < p[0] < COLUMN_X - 60 and 90 < p[1] < 1000:
        w = width_of(name, 21, 600) + 24
        if any(p[0] - w / 2 < x + tw and x < p[0] + w / 2 and p[1] - 26 < y + 68 and y < p[1] + 8 for x, y, tw in taken):
            return
        panel(cv, p[0] - w / 2, p[1] - 26, w, 34, 0.72, 6)
        text(cv, name, p[0], p[1] - 2, 21, rgb, 600, align="c")


def people(cv, camera, agents):
    for _, human, x, y, z, fx, fy, _hp in agents:
        half = (.3, .3, .9) if human else (.4, 1.1, 1.0)
        n = math.hypot(fx, fy) or 1
        turn = np.array([[fy / n, fx / n, 0], [-fx / n, fy / n, 0], [0, 0, 1]])
        shapes(cv, camera, [box_corners((0, 0, half[2]), half) @ turn.T + (x, y, z)], [], YELLOW if human else PINK, 0.85, 1.5)


def statics(cv, camera, film, around, radius=12):
    for x1, x2, y1, y2, z1, z2 in film.statics:
        d = math.hypot(max(x1 - around[0], 0, around[0] - x2), max(y1 - around[1], 0, around[1] - y2))
        if d < radius:
            top = min(z2, z1 + 5.5)
            corners = np.array([[x, y, z] for z in (z1 + 1, top) for y in (y1, y2) for x in (x1, x2)])
            shapes(cv, camera, [corners], [], GREEN, (1 - d / radius) ** 1.2, 1.4)


def height_field(cv, camera, around, z, n=13):
    x0, y0 = math.floor(around[0]), math.floor(around[1])
    for i in range(-n, n + 1):
        for k in range(-n, n, 2):
            fade = max(0.0, 1 - math.hypot(i, k + 1) / n)
            line(cv, camera.line((x0 + i, y0 + k, z), (x0 + i, y0 + k + 2, z)), CYAN, 0.55 * fade, 1.3)
            line(cv, camera.line((x0 + k, y0 + i, z), (x0 + k + 2, y0 + i, z)), CYAN, 0.55 * fade, 1.3)


def trail(cv, camera, film, prop, now, since):
    previous = None
    for t in np.arange(max(since, now - 6), now, 0.08):
        origin, rotation = basis(film.at(t)["vehicles"][prop])
        point = rotation @ np.array([0, .97, -.62]) + origin
        if previous is not None:
            line(cv, camera.line(previous, point), ORANGE, 0.75 * (1 - (now - t) / 6.5), 5)
        previous = point


def impacts(cv, camera, events, now, heap=False):
    """撞击点、冲量与接近速度。同屏最多 4 条标注，其余只画圆环。返回标注占用的 (x, y, 宽)。"""
    placed = []
    recent = [e for e in events if e["name"] == "collision" and 0 <= now - e["t"] < 1.5 and e["impulse"] >= (900 if heap else 250)]
    for e in sorted(recent, key=lambda e: -e["impulse"]):
        age, p = now - e["t"], camera.point(e["at"])
        if not p or not (0 < p[0] < COLUMN_X - 20 and 0 < p[1] < 1080):
            continue
        grow, alpha = min(1, age / 0.35), 1 if age < 1.1 else (1.5 - age) / 0.4
        cv.drawCircle(*p, 12 + 40 * (1 - (1 - grow) ** 3), stroke(RED, 5 - 3 * grow, alpha * (1 - 0.55 * grow)))
        cv.drawCircle(*p, 6, fill(RED, alpha))
        if len(placed) >= 4:
            continue
        if e["agent"] >= 0:
            head = "%s　%.1f m/s" % ("撞到战马" if e["human"] == 2 else "撞到步兵", e["value"])
            foot = "生命 %d → %d" % (e["hp_before"], e["hp_after"]) if e["value"] >= 3 else "车没有动，不结算伤害"
        else:
            head, foot = "冲量 %.0f N·s" % e["impulse"], "接近速度 %.1f m/s" % e["rel_speed"]
        w = max(width_of(head, 23, 600), width_of(foot, 19)) + 30
        x, y = min(max(p[0] + 50, 50), COLUMN_X - 30 - w), max(p[1] - 130, 100)
        while any(abs(y - q[1]) < 78 and abs(x - q[0]) < 260 for q in placed):
            y -= 80
        if y < 90:
            continue
        placed.append((x, y, w))
        line(cv, (p, (x, y + 68)), RED, 0.7 * alpha, 1.5)
        panel(cv, x, y, w, 68, 0.62 * alpha)
        text(cv, head, x + 15, y + 29, 23, (255, 146, 128), 600, alpha)
        text(cv, foot, x + 15, y + 55, 19, WHITE, 400, alpha)
    return placed


# ---------------------------------------------------------------- 右侧数据栏与底栏

def heading(cv, title, body_text, label, rgb, alpha=1.0):
    """右上角：标签、事件名、说明。返回下沿。"""
    lines = wrap(body_text, 22, COLUMN_W - 40)
    h = 104 + 32 * len(lines)
    panel(cv, COLUMN_X, 30, COLUMN_W, h, 0.72 * alpha)
    text(cv, label, COLUMN_X + 20, 62, 19, rgb, 600, alpha)
    text(cv, title, COLUMN_X + 20, 102, 34, WHITE, 600, alpha)
    for i, row in enumerate(lines):
        text(cv, row, COLUMN_X + 20, 140 + 32 * i, 22, (222, 228, 236), 400, alpha)
    return 30 + h + 10


def vehicle_card(cv, y, film, prop, vehicle, name, rgb, motion, compact):
    mass, (speed, spin, tilt) = VEHICLES[film.kinds[prop]]["mass"], motion
    rows = [("质量", "%g" % mass, "kg"), ("速度", "%.1f" % speed, "m/s"), ("角速度", "%.2f" % spin, "rad/s"), ("倾角", "%.0f" % tilt, "°")]
    if compact:
        rows = rows[1:2] + rows[3:]
        name = "%s　%g kg" % (name, mass)
    else:
        rows += [("动量", "%.0f" % (mass * speed), "kg·m/s"), ("动能", "%.1f" % (mass * speed * speed / 2000), "kJ")]
    return y + card(cv, COLUMN_X, y, COLUMN_W, name, rgb, rows, state(int(vehicle[FLAGS]))) + 10


def heap_card(cv, y, film, vehicles):
    flags = [int(v[FLAGS]) for v in vehicles.values()]
    rows = [("%s　%g kg" % (label, VEHICLES[kind]["mass"]), "%d" % sum(film.kinds[p] == kind for p in vehicles), "台") for kind, label in KIND.items() if kind in {film.kinds[p] for p in vehicles}]
    rows += [("活动", "%d" % sum(not f & (SLEEPING | FROZEN) for f in flags), "台"), ("休眠", "%d" % sum(bool(f & SLEEPING) for f in flags), "台"),
             ("倾覆", "%d" % sum(f & OVERTURNED for f in flags), "台")]
    return y + card(cv, COLUMN_X, y, COLUMN_W, "场上载具", WHITE, rows) + 10


def inputs(cv, y, vehicle):
    panel(cv, COLUMN_X, y, COLUMN_W, 116)
    bars = (("油门", THROTTLE, -1, GREEN), ("转向", STEER, -1, CYAN), ("刹车", BRAKE, 0, RED))
    for i, (name, index, low, rgb) in enumerate(bars):
        value, mid = vehicle[index], y + 25 + 33 * i
        text(cv, name, COLUMN_X + 20, mid + 7, 19, GREY)
        left, width = COLUMN_X + 82, COLUMN_W - 180
        at = lambda v: left + width * (v - low) / (1 - low)
        cv.drawRoundRect(skia.Rect.MakeXYWH(left, mid - 5, width, 10), 5, 5, fill(WHITE, 0.16))
        if abs(value) > 0.01:
            cv.drawRoundRect(skia.Rect.MakeLTRB(min(at(0), at(value)), mid - 5, max(at(0), at(value)), mid + 5), 5, 5, fill(rgb))
        text(cv, "%+.0f%%" % (value * 100) if value else "0%", COLUMN_X + COLUMN_W - 16, mid + 7, 19, WHITE, 500, align="r")
    return y + 126


def event_log(cv, y, events, now, since, rows=4):
    """DLL 交给 Lua 的事件，字段名与 vp_event 相同。"""
    h = 44 + 25 * rows
    panel(cv, COLUMN_X, y, COLUMN_W, h)
    text(cv, "DLL → Lua 事件", COLUMN_X + 20, y + 29, 19, GREY, 500)
    seen = [e for e in events if since <= e["t"] <= now]
    text(cv, "共 %d 条" % len(seen), COLUMN_X + COLUMN_W - 16, y + 29, 18, DIM, align="r")
    for i, e in enumerate(seen[-rows:]):
        if e["name"] == "collision":
            row = "collision  impulse=%.0f rel_speed=%.1f" % (e["impulse"], e["rel_speed"])
            if e["agent"] >= 0:
                row = "collision  agent=%d value=%.1f" % (e["agent"], e["value"])
        else:
            row = e["name"]
        text(cv, row, COLUMN_X + 20, y + 56 + 25 * i, 17, WHITE if now - e["t"] < 0.4 else GREY, family="Menlo")
    return y + h + 10


def solver_bar(cv, film, now, rate, extra=""):
    window = [film.at(now - d)["stats"] for d in np.arange(0, 0.4, 0.04)]
    s = window[0]
    items = ["%g 倍慢放" % rate if rate < 1 else "正常速度", "固定步长 1/120 s", "物理步 #%d" % s["tick"], "求解 %.0f µs/帧" % (sum(w["step_us"] for w in window) / len(window)),
             "活动刚体 %d / %d 台车" % (s["active"], s["vehicles"]), "接触对 %d" % s["contacts"]] + ([extra] if extra else [])
    x = 40
    panel(cv, x, 1010, sum(width_of(i, 19) for i in items) + 34 * len(items) + 6, 42)
    for i, item in enumerate(items):
        x += text(cv, item, x + 20, 1037, 19, YELLOW if i == 0 else (214, 221, 230), 600 if i == 0 else 400) + 34
