"""从 BRF 模型文件的碰撞体生成 vphys.ini 的载具小节。

  python3 tools/shape_from_brf.py <文件.brf> <碰撞体名> <类型名> <质量 kg> [--wheels] [--heading -1]

碰撞体名是 scene_props.txt 里 spr_xxx 那一行的 bo_xxx。结果写到标准输出，复制进 vphys.ini，
再在 vphys_config.lua 的 vehicles 里把 prop 名映射到类型名。

做法：把碰撞体沿长轴切成几段，每段取包围盒。--wheels 用于有轮的车：盒底抬高，四角换成球，
在不平的地面上滚得更顺。生成的是起始值，驱动参数和质心按手感再调。
"""
import argparse
import struct
from pathlib import Path

MAX_SHAPES = 8


class Reader:
    def __init__(self, data, at):
        self.data, self.at = data, at

    def take(self, form):
        values = struct.unpack_from("<" + form, self.data, self.at)
        self.at += struct.calcsize("<" + form)
        return values if len(values) > 1 else values[0]

    def string(self):
        n = self.take("I")
        if n > 64:
            raise ValueError("碰撞体结构与预期不符")
        text = self.data[self.at:self.at + n].decode("ascii")
        self.at += n
        return text


def read_part(r, kind):
    """返回一个部件的 [顶点组]。球和胶囊体化成包围盒的角点。"""
    if kind in ("manual", "manifold"):
        points = [r.take("3f") for _ in range(r.take("I"))]
        faces = []
        for _ in range(r.take("I")):
            r.take("2I")  # 朝向与标志
            faces.append([points[r.take("I")] for _ in range(r.take("I"))])
        return faces
    if kind == "face":
        points = [r.take("3f") for _ in range(r.take("I"))]
        r.take("I")
        return [points]
    if kind == "sphere":
        radius, center = r.take("f"), r.take("3f")
        r.take("I")
        ends = [center]
    elif kind == "capsule":
        radius, ends = r.take("f"), [r.take("3f"), r.take("3f")]
        r.take("I")
    else:
        raise ValueError(f"不认识的部件 {kind}")
    (x0, x1), (y0, y1), (z0, z1) = bounds([tuple(c + s * radius for c in p) for p in ends for s in (-1, 1)])
    return [[(x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z)] for z in (z0, z1)]


def read_body(path, name):
    data = Path(path).read_bytes()
    key = struct.pack("<I", len(name)) + name.encode("ascii")
    at = data.find(key)
    if at < 0:
        raise SystemExit(f"{path} 里没有 {name}")
    r = Reader(data, at + len(key))
    kind = r.string()
    if kind != "composite":
        return read_part(r, kind)
    return [face for _ in range(r.take("I")) for face in read_part(r, r.string())]


def bounds(points):
    return [(min(p[k] for p in points), max(p[k] for p in points)) for k in range(3)]


def clip(face, axis, limit, keep_above):
    """用垂直于 axis 的平面裁剪多边形。"""
    inside = (lambda p: p[axis] >= limit) if keep_above else (lambda p: p[axis] <= limit)
    out = []
    for a, b in zip(face, face[1:] + face[:1]):
        if inside(a):
            out.append(a)
        if inside(a) != inside(b):
            t = (limit - a[axis]) / (b[axis] - a[axis])
            out.append(tuple(x + (y - x) * t for x, y in zip(a, b)))
    return out


def slices(faces, count):
    """沿水平长轴均分，返回每段的包围盒；相邻且几乎相同的合并。"""
    box = bounds([p for f in faces for p in f])
    axis = 1 if box[1][1] - box[1][0] >= box[0][1] - box[0][0] else 0
    low, size = box[axis][0], box[axis][1] - box[axis][0]
    out = []
    for i in range(count):
        a, b = low + size * i / count, low + size * (i + 1) / count
        points = [p for f in faces for p in clip(clip(f, axis, a, True) or [], axis, b, False)] if size > 0 else []
        if not points:
            continue
        part = bounds(points)
        part[axis] = (a, b)
        if out and all(abs(part[k][s] - out[-1][k][s]) < 0.12 for k in range(3) if k != axis for s in (0, 1)):
            merged = [(min(p[0], q[0]), max(p[1], q[1])) for p, q in zip(part, out[-1])]
            out[-1] = merged
        else:
            out.append(part)
    return out, box


def section(faces, kind, mass, wheels, heading):
    parts, box = slices(faces, MAX_SHAPES - 4 if wheels else MAX_SHAPES)
    (x0, x1), (y0, y1), (z0, z1) = box
    lines = [f"[vehicle.{kind}]", f"mass = {mass:g}"]
    shapes = []
    radius = 0.0
    if wheels:
        radius = max(0.12, min(0.45, (z1 - z0) * 0.18, (x1 - x0) * 0.25, (y1 - y0) * 0.25))
    for part in parts:
        low = [max(part[k][0], z0 + radius) if k == 2 else part[k][0] for k in range(3)]
        half = [max(0.05, (part[k][1] - low[k]) / 2) for k in range(3)]
        center = [low[k] + half[k] for k in range(3)]
        shapes.append("shape = box, " + ", ".join(f"{v:.2f}" for v in center + half))
    if wheels:
        for y in (y0 + radius, y1 - radius):
            for x in (x0 + radius, x1 - radius):
                shapes.append(f"shape = sphere, {x:.2f}, {y:.2f}, {z0 + radius:.2f}, {radius:.2f}")
    lines.append(f"com = {(x0 + x1) / 2:.2f}, {(y0 + y1) / 2:.2f}, {z0 + (z1 - z0) * 0.35:.2f}")
    lines += shapes + [f"heading = {heading}"]
    if not wheels:
        lines += ["friction = 0.6", "engine_accel = 0", "lateral_grip = 0", "trip_grip = 0"]
    return lines, box


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("brf")
    parser.add_argument("body")
    parser.add_argument("kind")
    parser.add_argument("mass", type=float)
    parser.add_argument("--wheels", action="store_true")
    parser.add_argument("--heading", type=int, choices=(1, -1), default=1)
    args = parser.parse_args()
    lines, box = section(read_body(args.brf, args.body), args.kind, args.mass, args.wheels, args.heading)
    print("; %s：%s" % (args.body, "，".join(f"{axis} {low:.2f}～{high:.2f}" for axis, (low, high) in zip("xyz", box))))
    print("\n".join(lines))


if __name__ == "__main__":
    main()
