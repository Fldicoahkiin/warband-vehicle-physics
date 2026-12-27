"""生成示例载具的 Blender 场景 vehicles.blend。模型和贴图全部由本脚本算出，没有外部素材。

  blender -b -P examples/vehicles/build.py -- <输出.blend>

每台载具是一个集合，含模型、碰撞标记、质心和座位，格式见 tools/blender_export.py 开头。
想做自己的车不需要读这个文件，打开 vehicles.blend 照着改即可。
"""
import math
import random
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector
from mathutils.bvhtree import BVHTree

random.seed(7)
rng = np.random.default_rng(7)


# ---------------------------------------------------------------- 贴图

def noise(size, octaves):
    """可平铺的噪声：若干整数频率的余弦叠加。octaves 为 (最大 u 频率, 最大 v 频率, 个数, 幅度)。"""
    u, v = np.meshgrid(np.arange(size) / size, np.arange(size) / size)
    out = np.zeros((size, size))
    for fu, fv, count, amplitude in octaves:
        for _ in range(count):
            a, b, phase = rng.integers(-fu, fu + 1), rng.integers(1, fv + 1), rng.uniform(0, 2 * np.pi)
            out += amplitude / math.sqrt(count) * np.cos(2 * np.pi * (a * u + b * v) + phase)
    return out


def ramp(t, colors):
    t = np.clip(t, 0, 1) * (len(colors) - 1)
    i = np.minimum(t.astype(int), len(colors) - 2)
    c = np.array(colors, float)
    return c[i] + (c[i + 1] - c[i]) * (t - i)[..., None]


def image(name, rgb):
    size = rgb.shape[0]
    img = bpy.data.images.new(name, size, size)
    pixels = np.ones((size, size, 4), np.float32)
    pixels[..., :3] = np.clip(rgb / 255, 0, 1)
    img.pixels.foreach_set(pixels.ravel())
    img.pack()
    return img


def material(name, rgb):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    tex, tint, mix = nodes.new("ShaderNodeTexImage"), nodes.new("ShaderNodeVertexColor"), nodes.new("ShaderNodeMixRGB")
    tex.image, tint.layer_name, mix.blend_type = image(name, rgb), "Color", "MULTIPLY"
    mix.inputs[0].default_value = 1
    links.new(tex.outputs[0], mix.inputs[1])
    links.new(tint.outputs[0], mix.inputs[2])
    bsdf = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    links.new(mix.outputs[0], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 0.9
    return mat


def make_materials():
    grain = noise(512, [(1, 9, 10, 0.55), (2, 40, 24, 0.55), (4, 120, 40, 0.4)])
    cracks = np.clip(noise(512, [(1, 60, 30, 1.0)]) - 1.7, 0, 1)
    wood = ramp(0.5 + grain * 0.24, [(98, 72, 49), (146, 111, 76), (182, 144, 102), (208, 172, 128)]) * (1 - 0.6 * cracks[..., None])
    bark_ridges = np.abs(noise(256, [(3, 14, 12, 0.8), (8, 30, 20, 0.5)]))
    bark = ramp(bark_ridges * 0.75, [(62, 49, 38), (110, 87, 66), (146, 121, 96), (166, 143, 118)])
    rust = noise(256, [(6, 6, 16, 0.6), (30, 30, 30, 0.5)])
    iron = ramp(0.45 + rust * 0.2, [(68, 63, 60), (96, 92, 90), (124, 119, 116), (146, 122, 102)])
    weave = noise(256, [(2, 3, 8, 0.4)]) + 0.5 * np.cos(np.arange(256) * np.pi)[None] + 0.5 * np.cos(np.arange(256) * np.pi)[:, None]
    cloth = ramp(0.5 + weave * 0.12, [(122, 28, 24), (178, 42, 36), (206, 66, 54)])
    return [material(n, t) for n, t in (("vphys_wood", wood), ("vphys_iron", iron), ("vphys_bark", bark), ("vphys_cloth", cloth))]


WOOD, IRON, BARK, CLOTH = range(4)


# ---------------------------------------------------------------- 建模

class Model:
    def __init__(self):
        self.bm = bmesh.new()
        self.uv = self.bm.loops.layers.uv.new("UVMap")
        self.tint = self.bm.loops.layers.float_color.new("Color")

    def _finish(self, faces, mat, shade):
        shade *= random.uniform(0.86, 1.1)
        for f in faces:
            f.material_index = mat
            for loop in f.loops:
                loop[self.tint] = (shade, shade, shade, 1)

    def beam(self, size, at, turn=(0, 0, 0), mat=WOOD, bevel=0.012, shade=1.0, taper=1.0):
        """长方体，边长 size，中心 at，turn 为角度。木纹沿最长的边。"""
        half = Vector(size) / 2
        part = bmesh.new()
        bmesh.ops.create_cube(part, size=2)
        for v in part.verts:
            v.co = Vector(v.co[k] * half[k] for k in range(3))
        if bevel:
            bmesh.ops.bevel(part, geom=part.edges[:], offset=min(bevel, min(half) * 0.6), segments=1, affect="EDGES")
        long = max(range(3), key=lambda k: size[k])
        if taper != 1:
            for v in part.verts:
                k = 1 + (taper - 1) * (v.co[long] / half[long] + 1) / 2
                for axis in range(3):
                    if axis != long:
                        v.co[axis] *= k
        move = Matrix.Translation(at) @ Euler([math.radians(a) for a in turn]).to_matrix().to_4x4()
        shift = Vector((random.random(), random.random()))
        made = {v: self.bm.verts.new(move @ v.co) for v in part.verts}
        faces = []
        part.normal_update()
        for f in part.faces:
            face = self.bm.faces.new([made[v] for v in f.verts])
            flat = max(range(3), key=lambda k: abs(f.normal[k]))
            across = [k for k in range(3) if k != flat]
            if long in across:
                along, other = long, next(k for k in across if k != long)
            else:
                along, other = across
            for loop, v in zip(face.loops, f.verts):
                loop[self.uv].uv = (v.co[along] * 0.8 + shift.x, v.co[other] * 1.6 + shift.y)
            faces.append(face)
        part.free()
        self._finish(faces, mat, shade)

    def tube(self, start, end, radius, sides=12, mat=WOOD, shade=1.0, end_radius=None, caps=True, cap_mat=None):
        """圆柱或圆台。"""
        start, end = Vector(start), Vector(end)
        axis = end - start
        frame = axis.to_track_quat("Z", "Y").to_matrix()
        rings = []
        for at, r in ((start, radius), (end, radius if end_radius is None else end_radius)):
            rings.append([self.bm.verts.new(at + frame @ Vector((math.cos(t) * r, math.sin(t) * r, 0)))
                          for t in (2 * math.pi * i / sides for i in range(sides))])
        shift, faces = random.random(), []
        for i in range(sides):
            j = (i + 1) % sides
            f = self.bm.faces.new((rings[0][i], rings[0][j], rings[1][j], rings[1][i]))
            f.smooth = True
            for loop, (u, v) in zip(f.loops, ((0, i), (0, i + 1), (axis.length, i + 1), (axis.length, i))):
                loop[self.uv].uv = (u * 0.8 + shift, v / sides * max(1, round(radius * 10)))
            faces.append(f)
        self._finish(faces, mat, shade)
        if caps:
            ends = [self.bm.faces.new(rings[0][::-1]), self.bm.faces.new(rings[1])]
            for f in ends:
                for loop in f.loops:
                    local = frame.transposed() @ (loop.vert.co - start)
                    loop[self.uv].uv = (local.x * 1.5 + shift, local.y * 1.5)
            self._finish(ends, mat if cap_mat is None else cap_mat, shade * 1.15)

    def ring(self, center, inner, outer, width, sides=20, mat=WOOD, shade=1.0):
        """绕 X 轴的圆环，截面为矩形。"""
        center, loops = Vector(center), []
        for i in range(sides):
            t = 2 * math.pi * i / sides
            d = Vector((0, math.cos(t), math.sin(t)))
            loops.append([self.bm.verts.new(center + d * r + Vector((x, 0, 0)))
                          for r, x in ((outer, width / 2), (outer, -width / 2), (inner, -width / 2), (inner, width / 2))])
        faces = []
        for i in range(sides):
            a, b = loops[i], loops[(i + 1) % sides]
            for k in range(4):
                m = (k + 1) % 4
                f = self.bm.faces.new((a[k], a[m], b[m], b[k]))
                length = 2 * math.pi * outer / sides
                for loop, (u, v) in zip(f.loops, ((i, 0), (i, 1), (i + 1, 1), (i + 1, 0))):
                    loop[self.uv].uv = (u * length * 0.8, v * 0.12 + k * 0.2)
                faces.append(f)
        self._finish(faces, mat, shade)

    def wheel(self, x, y, radius, width=0.09, spokes=10):
        side = 1 if x > 0 else -1
        at = Vector((x, y, radius))
        self.ring(at, radius * 0.95, radius, width * 1.05, mat=IRON)
        self.ring(at, radius * 0.80, radius * 0.95, width, shade=0.95)
        self.tube(at - Vector((0.13 * side, 0, 0)), at + Vector((0.15 * side, 0, 0)), radius * 0.2, 10, shade=0.85)
        self.tube(at + Vector((0.13 * side, 0, 0)), at + Vector((0.17 * side, 0, 0)), radius * 0.13, 8, mat=IRON)
        for i in range(spokes):
            t = 360 * i / spokes
            r = math.radians(t)
            mid = at + Vector((0, -math.sin(r), math.cos(r))) * radius * 0.5
            self.beam((width * 0.55, width * 0.6, radius * 0.7), mid, (t, 0, 0), bevel=0.006, shade=0.92)

    def shade(self, ground=True):
        """把环境光遮蔽乘进顶点颜色：凹处和靠近地面的地方变暗。"""
        self.bm.normal_update()
        tree = BVHTree.FromBMesh(self.bm)
        directions = []
        for i in range(40):
            z = 1 - (i + 0.5) / 40 * 2
            t = i * 2.39996
            directions.append(Vector((math.cos(t) * math.sqrt(1 - z * z), math.sin(t) * math.sqrt(1 - z * z), z)))
        for f in self.bm.faces:
            center = f.calc_center_median()
            for loop in f.loops:
                n = loop.vert.normal if f.smooth else f.normal
                at = loop.vert.co.lerp(center, 0.08) + f.normal * 0.004
                open_, total = 0.0, 0.0
                for d in directions:
                    w = d.dot(n)
                    if w <= 0.05:
                        continue
                    total += w
                    hit = tree.ray_cast(at, d, 1.2)[3]
                    if ground and d.z < 0 and -at.z / d.z < 1.2:
                        hit = min(hit or 9, -at.z / d.z)
                    open_ += w * (1 if hit is None else min(1, 0.15 + hit / 1.2))
                k = 0.58 + 0.42 * (open_ / total if total else 1)
                c = loop[self.tint]
                loop[self.tint] = (min(1, c[0] * k), min(1, c[1] * k), min(1, c[2] * k), 1)


# ---------------------------------------------------------------- 场景

def empty(collection, name, kind, at, scale=(1, 1, 1), turn=(0, 0, 0)):
    o = bpy.data.objects.new(name, None)
    o.empty_display_type, o.empty_display_size = kind, 1
    o.location, o.scale = at, scale
    o.rotation_euler = [math.radians(a) for a in turn]
    collection.objects.link(o)
    return o


def vehicle(name, model, offset, com, shapes, seat=None, ground=True, **physics):
    """offset 只用来在 Blender 里把几台车排开，导出时以 origin 为准。"""
    collection = bpy.data.collections.new(name)
    bpy.context.scene.collection.children.link(collection)
    model.shade(ground)
    mesh = bpy.data.meshes.new(name)
    model.bm.to_mesh(mesh)
    mesh.color_attributes.active_color_name = "Color"
    for m in MATERIALS:
        mesh.materials.append(m)
    collection.objects.link(bpy.data.objects.new(name, mesh))
    empty(collection, "origin", "PLAIN_AXES", (0, 0, 0), (0.3,) * 3)
    empty(collection, "com", "SINGLE_ARROW", com, (0.4,) * 3)
    for shape in shapes:
        if len(shape) == 4:
            empty(collection, "wheel", "SPHERE", shape[:3], (shape[3],) * 3)
        else:
            empty(collection, "box", "CUBE", shape[:3], shape[3:6], shape[6:] or (0, 0, 0))
    if seat:
        at, options = seat
        o = empty(collection, "seat", "ARROWS", at, (0.3,) * 3)
        for key, value in options.items():
            o[key] = value
    for key, value in physics.items():
        collection[key] = value
    for o in collection.objects:
        o.location += Vector(offset)
    for o in collection.objects:
        if o.type == "EMPTY":
            o.hide_render = True


def wagon(offset):
    m = Model()
    for i in range(7):                                                      # 底板，前端伸出作脚踏
        m.beam((0.205, 4.2 if 1 <= i <= 5 else 2.9, 0.05), (-0.645 + i * 0.215, 0.35 if 1 <= i <= 5 else -0.3, 0.765))
    for y in (-1.5, -0.35, 0.8, 1.45, 2.2):
        m.beam((1.5, 0.12, 0.1), (0, y, 0.69), shade=0.85)
    m.beam((0.14, 3.4, 0.13), (0, 0.15, 0.58), shade=0.8)                   # 主梁
    for y in (-1.15, 1.45):
        m.beam((1.62, 0.14, 0.14), (0, y, 0.44), shade=0.8)                 # 车轴
        for x in (-0.85, 0.85):
            m.wheel(x, y, 0.42)
    for side in (-1, 1):
        for i in range(3):
            m.beam((0.04, 2.9, 0.155), (0.78 * side, -0.35, 0.88 + i * 0.175))
        for y in (-1.7, -0.8, 0.1, 1.0):
            m.beam((0.05, 0.08, 0.66), (0.825 * side, y, 1.03), shade=0.85)
            m.beam((0.012, 0.09, 0.03), (0.856 * side, y, 0.92), mat=IRON, bevel=0)
    for y in (1.10, -1.75):
        for i in range(3):
            m.beam((1.52, 0.04, 0.155), (0, y, 0.88 + i * 0.175))
    m.beam((1.36, 0.42, 0.05), (0, 1.52, 1.20))                             # 驾驶座：坐板、支架、靠背
    for x in (-0.6, 0.6):
        m.beam((0.06, 0.36, 0.40), (x, 1.52, 0.98), shade=0.85)
        m.beam((0.05, 0.06, 0.42), (x, 1.28, 1.42), (-8, 0, 0), shade=0.85)
    m.beam((1.36, 0.04, 0.16), (0, 1.26, 1.54), (-8, 0, 0))
    m.beam((1.06, 0.04, 0.36), (0, 2.50, 0.93), (-24, 0, 0))                # 挡泥板
    m.beam((0.05, 0.05, 0.95), (0.74, 1.86, 1.05), (-14, 0, 0), shade=0.8)  # 右侧的刹车杆
    m.tube((0.74, 1.98, 1.50), (0.74, 2.01, 1.62), 0.03, 8, mat=IRON)
    m.tube((0.80, 1.02, 1.2), (0.80, 1.02, 2.5), 0.022, 8, shade=0.8)       # 右侧的小旗
    m.beam((0.012, 0.62, 0.36), (0.80, 0.70, 2.28), mat=CLOTH, bevel=0)
    vehicle("vphys_wagon", m, offset, (0, -0.1, 0.70), [
        (0, 0.35, 0.72, 0.75, 2.10, 0.07), (-0.78, -0.35, 1.08, 0.05, 1.45, 0.28), (0.78, -0.35, 1.08, 0.05, 1.45, 0.28),
        (0, 1.10, 1.08, 0.75, 0.05, 0.28), (0, -1.75, 1.08, 0.75, 0.05, 0.28),
        (-0.85, 1.45, 0.42, 0.42), (0.85, 1.45, 0.42, 0.42), (-0.85, -1.15, 0.42, 0.42), (0.85, -1.15, 0.42, 0.42)],
        seat=((0, 1.60, 0.79), {"animation": "anim_vphys_sit", "distance": 9.5, "height": 4.2}),
        mass=500.0, max_speed=11.0, turn_radius=5.0, rolling_decel=1.5)


def wedge(offset):
    m = Model()
    for i in range(8):
        m.beam((0.23, 2.4, 0.06), (-0.81 + i * 0.2314, -0.9, 0.81))
    for y in (-1.9, -0.9, 0.1):
        m.beam((1.86, 0.14, 0.30), (0, y, 0.63), shade=0.8)
    for x in (-0.86, 0.86):
        m.beam((0.12, 2.4, 0.36), (x, -0.9, 0.62), shade=0.88)
        m.beam((0.10, 2.06, 0.13), (x, 1.06, 0.45), (-24, 0, 0), shade=0.85)
    for i in range(8):                                                      # 斜面
        m.beam((0.23, 2.04, 0.05), (-0.81 + i * 0.2314, 1.05, 0.52), (-24, 0, 0))
    for t in (0.25, 1.0, 1.75):
        y = 0.12 + t * math.cos(math.radians(24))
        m.beam((1.92, 0.09, 0.014), (0, y, 0.965 - t * math.sin(math.radians(24)) - 0.005), (-24, 0, 0), mat=IRON, bevel=0)
    m.beam((1.92, 0.10, 0.05), (0, 1.99, 0.115), (-24, 0, 0), mat=IRON)
    for y in (-1.6, 0.3):
        m.beam((1.8, 0.13, 0.13), (0, y, 0.40), shade=0.8)
        for x in (-1.02, 1.02):
            m.wheel(x, y, 0.38, 0.11, 8)
    m.beam((1.7, 0.05, 0.62), (0, 0.12, 1.14), shade=0.95)                  # 挡板，保护站着的驾驶者
    for x in (-0.8, 0.8):
        m.beam((0.07, 0.07, 0.75), (x, 0.06, 1.1), shade=0.85)
    vehicle("vphys_wedge", m, offset, (0, -0.6, 0.40), [
        (0, -0.9, 0.62, 0.95, 1.20, 0.22), (0, 1.05, 0.50, 0.95, 1.00, 0.05, -24, 0, 0), (0, 0.12, 1.14, 0.85, 0.05, 0.31),
        (-1.02, 0.30, 0.38, 0.38), (1.02, 0.30, 0.38, 0.38), (-1.02, -1.60, 0.38, 0.38), (1.02, -1.60, 0.38, 0.38)],
        seat=((0, -0.45, 0.84), {"distance": 10.0, "height": 4.5}),
        mass=1200.0, engine_accel=5.0, max_speed=11.0, turn_radius=6.0, rolling_decel=1.5)


def ram(offset):
    m = Model()
    for x in (-0.72, 0.72):
        m.beam((0.18, 3.4, 0.20), (x, -0.3, 0.72), shade=0.9)
        for y in (-1.7, 1.1):
            m.beam((0.14, 0.14, 1.22), (x * 0.88, y, 1.38), (0, 9 if x < 0 else -9, 0), shade=0.88)
    for y in (-1.7, -0.3, 1.1):
        m.beam((1.5, 0.14, 0.16), (0, y, 0.70), shade=0.85)
    for y in (-1.7, 1.1):
        m.beam((1.16, 0.13, 0.13), (0, y, 1.98), shade=0.85)
    m.beam((0.14, 3.6, 0.14), (0, -0.3, 2.16), shade=0.88)
    for side in (-1, 1):                                                    # 棚顶
        for i in range(5):
            m.beam((0.24, 3.8, 0.035), (side * (0.13 + i * 0.185), -0.3, 2.33 - i * 0.125), (0, 34 * side, 0), shade=0.95)
    m.tube((0, -2.0, 1.15), (0, 3.05, 1.15), 0.20, 14, mat=BARK, cap_mat=WOOD)  # 撞槌
    m.tube((0, 2.75, 1.15), (0, 3.15, 1.15), 0.235, 14, mat=IRON)
    m.tube((0, 3.15, 1.15), (0, 3.42, 1.15), 0.20, 14, mat=IRON, end_radius=0.05)
    for y in (-1.5, -0.3, 0.95):
        for x in (-0.2, 0.2):
            m.tube((x, y, 1.15), (x * 0.5, y, 2.1), 0.022, 6, mat=IRON)
    for y in (-1.4, 0.8):
        m.beam((1.9, 0.15, 0.15), (0, y, 0.52), shade=0.8)
        for x in (-1.02, 1.02):
            m.wheel(x, y, 0.45, 0.13, 8)
    vehicle("vphys_ram", m, offset, (0, -0.2, 0.90), [
        (0, -0.3, 0.72, 0.82, 1.70, 0.12), (0, -0.3, 1.75, 0.70, 1.55, 0.35), (0, 0.65, 1.15, 0.20, 2.70, 0.20),
        (-1.02, 0.80, 0.45, 0.45), (1.02, 0.80, 0.45, 0.45), (-1.02, -1.40, 0.45, 0.45), (1.02, -1.40, 0.45, 0.45)],
        seat=((0, -2.2, 0.05), {"distance": 12.0, "height": 5.0}),
        mass=1500.0, engine_accel=2.5, max_speed=8.0, turn_radius=8.0, rolling_decel=1.5)


def tower(offset):
    m = Model()
    for x in (-0.42, 0.42):
        for y in (-0.42, 0.42):
            m.beam((0.13, 0.13, 3.9), (x, y, 2.45), shade=0.92)
    for z in (0.62, 1.75, 2.9):
        for k in (-0.42, 0.42):
            m.beam((1.04, 0.08, 0.11), (0, k, z), shade=0.88)
            m.beam((0.08, 1.04, 0.11), (k, 0, z + 0.115), shade=0.88)
    for z in (1.18, 2.32):
        for k, t in ((-0.45, 52), (0.45, -52)):
            m.beam((1.24, 0.04, 0.08), (0, k, z + 0.03), (0, t, 0), shade=0.85)
            m.beam((0.04, 1.24, 0.08), (k, 0, z + 0.09), (t, 0, 0), shade=0.85)
    for x in (-0.62, 0.62):                                                 # 斜撑，托住伸出的平台
        for y in (-0.42, 0.42):
            m.beam((0.08, 0.08, 0.62), (x, y, 3.18), (0, 40 if x > 0 else -40, 0), shade=0.85)
    for i in range(7):
        m.beam((0.225, 1.62, 0.05), (-0.69 + i * 0.23, 0, 3.42))
    for k in (-0.79, 0.79):
        for i in range(4):
            m.beam((1.62, 0.05, 0.15), (0, k, 3.55 + i * 0.165))
            m.beam((0.05, 1.52, 0.15), (k, 0, 3.55 + i * 0.165))
        for q in (-0.6, 0, 0.6):
            m.beam((0.24, 0.06, 0.26), (q, k, 4.30))
            m.beam((0.06, 0.24, 0.26), (k, q, 4.30))
    for x in (-0.2, 0.2):
        m.beam((0.05, 0.05, 2.9), (x, -0.53, 2.0), shade=0.85)
    for i in range(9):
        m.beam((0.42, 0.04, 0.04), (0, -0.55, 0.75 + i * 0.3))
    for y in (-0.50, 0.50):
        m.beam((1.05, 0.12, 0.12), (0, y, 0.40), shade=0.8)
        for x in (-0.56, 0.56):
            m.wheel(x, y, 0.35, 0.10, 8)
    vehicle("vphys_tower", m, offset, (0, 0, 2.7), [
        (0, 0, 0.62, 0.50, 0.50, 0.10), (0, 0, 2.05, 0.48, 0.48, 1.35), (0, 0, 3.92, 0.82, 0.82, 0.52),
        (-0.56, 0.50, 0.35, 0.35), (0.56, 0.50, 0.35, 0.35), (-0.56, -0.50, 0.35, 0.35), (0.56, -0.50, 0.35, 0.35)],
        mass=500.0, engine_accel=2.0, max_speed=5.0, turn_radius=6.0, rolling_decel=1.5)


def flatbed(offset):
    m = Model()
    for i in range(9):
        m.beam((0.215, 3.3, 0.06), (-0.88 + i * 0.22, 0, 0.50))
    for y in (-1.5, -0.75, 0, 0.75, 1.5):
        m.beam((1.96, 0.12, 0.10), (0, y, 0.42), shade=0.85)
    for x in (-0.98, 0.98):
        m.beam((0.05, 3.3, 0.14), (x, 0, 0.47), shade=0.88)
        for y in (-1.3, -0.45, 0.45, 1.3):
            m.beam((0.03, 0.09, 0.16), (x * 1.03, y, 0.47), mat=IRON, bevel=0)
    for y in (-1.3, 1.3):
        for x in (-1.12, 1.12):
            m.wheel(x, y, 0.30, 0.12, 6)
        m.beam((2.1, 0.1, 0.1), (0, y, 0.30), shade=0.8)
    vehicle("vphys_flatbed", m, offset, (0, 0, 0.35), [
        (0, 0, 0.46, 1.00, 1.65, 0.07), (-1.12, 1.30, 0.30, 0.30), (1.12, 1.30, 0.30, 0.30),
        (-1.12, -1.30, 0.30, 0.30), (1.12, -1.30, 0.30, 0.30)],
        seat=((0, 0.6, 0.53), {"distance": 9.0, "height": 4.0}), mass=500.0, max_speed=9.0, rolling_decel=1.5)


LOOSE = dict(friction=0.6, engine_accel=0.0, lateral_grip=0.0, trip_grip=0.0)


def log(offset):
    m = Model()
    m.tube((0, -2.05, 0), (0, 2.05, 0), 0.30, 16, mat=BARK, cap_mat=WOOD, end_radius=0.28)
    for y, t in ((-0.9, 40), (0.5, 200), (1.3, 110)):
        r = math.radians(t)
        d = Vector((math.cos(r), 0, math.sin(r)))
        m.tube(Vector((0, y, 0)) + d * 0.22, Vector((0, y + 0.03, 0)) + d * 0.36, 0.055, 8, mat=BARK, cap_mat=WOOD)
    vehicle("vphys_log", m, offset, (0, 0, 0), [(0, -1.75 + 0.5 * i, 0, 0.30) for i in range(8)], ground=False,
            mass=250.0, rolling_decel=0.0, linear_damping=0.1, angular_damping=0.6, tip_angle=175.0, invert_angle=179.0, **LOOSE)


def crate(offset):
    m = Model()
    h = 0.35
    for s in (-1, 1):
        for i in range(4):
            q = -0.2475 + i * 0.165
            m.beam((0.60, 0.022, 0.158), (0, s * (h - 0.03), h + q), shade=1.02)
            m.beam((0.022, 0.60, 0.158), (s * (h - 0.03), 0, h + q), shade=1.02)
            m.beam((0.158, 0.60, 0.022), (q, 0, h + s * (h - 0.03)), shade=1.02)
        for t in (-1, 1):
            m.beam((0.07, 0.07, 0.70), (s * (h - 0.035), t * (h - 0.035), h), shade=0.85)
            m.beam((0.56, 0.07, 0.07), (0, s * (h - 0.035), h + t * (h - 0.035)), shade=0.85)
            m.beam((0.07, 0.56, 0.07), (s * (h - 0.035), 0, h + t * (h - 0.035)), shade=0.85)
    vehicle("vphys_crate", m, offset, (0, 0, 0.35), [(0, 0, 0.35, 0.35, 0.35, 0.35)], mass=40.0, **LOOSE)


for block in (bpy.data.objects, bpy.data.meshes, bpy.data.cameras, bpy.data.lights, bpy.data.collections):
    for item in list(block):
        block.remove(item)
bpy.context.scene.unit_settings.system = "METRIC"
MATERIALS = make_materials()
wagon((0, 0, 0))
wedge((4, 0, 0))
ram((8, 0, 0))
tower((12, 0, 0))
flatbed((16, 0, 0))
log((19.5, 0, 0.3))
crate((21.5, 0, 0))
bpy.ops.wm.save_as_mainfile(filepath=sys.argv[sys.argv.index("--") + 1], compress=True)
