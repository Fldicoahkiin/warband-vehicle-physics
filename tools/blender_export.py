"""把 Blender 场景里的载具导出成战团模组能用的一套文件。

命令行：blender -b 车.blend -P tools/blender_export.py -- --out <文件夹> [--name <资源包名>]
图形界面：编辑 → 偏好设置 → 插件 → 从磁盘安装本文件，然后用 文件 → 导出 → vphys 载具。

每个含有碰撞标记的集合是一台载具，集合名就是模型名和载具类型名。集合里放：

  网格物体            看得见的模型。每种材质导出成一个分件；材质里有贴图就一起导出，
                      没有贴图就按名字引用游戏里已有的材质
  空物体，立方体      碰撞盒，缩放是半边长，可以旋转
  空物体，球体        碰撞球，缩放是半径，用来当车轮
  空物体 com          质心，必须有
  空物体 seat         驾驶者的站立点或座位。自定义属性 animation、distance、height 可选
  空物体 origin       物件原点，没有时用世界原点
  网格物体 bo_…       给人、马和箭用的碰撞体，没有时由上面的碰撞标记生成

集合的自定义属性是物理参数，键名与 vphys.ini 的 [vehicle.*] 相同，mass 必须有。
单位是米，+Y 朝前，+Z 朝上，与游戏一致。
"""
import argparse
import math
import re
import struct
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector

bl_info = {
    "name": "vphys vehicles (Mount & Blade: Warband)",
    "author": "Flacier",
    "version": (1, 0, 0),
    "blender": (4, 2, 0),
    "location": "File > Export > vphys vehicles",
    "category": "Import-Export",
}

MAX_SHAPES = 16
MOVEABLE = 0x10000  # sokf_moveable：移动后人马的碰撞体跟着更新
PHYSICS_KEYS = """mass inertia friction friction_tipped restitution linear_damping angular_damping engine_accel max_speed
max_reverse_speed brake_decel rolling_decel lateral_grip grip_height trip_speed trip_grip turn_radius max_yaw_rate yaw_response
tip_angle recover_angle invert_angle tip_dwell tip_cooldown collision_group collision_mask response_mask heading""".split()


class ExportError(Exception):
    pass


# ---------------------------------------------------------------- BRF

def text(value):
    data = value.encode("ascii")
    return struct.pack("<I", len(data)) + data


def floats(*values):
    return struct.pack(f"<{len(values)}f", *values)


def write_brf(path, textures, materials, meshes, bodies):
    out = text("rfver ") + struct.pack("<I", 1)
    for kind, records in (("texture", textures), ("material", materials), ("mesh", meshes), ("body", bodies)):
        if records:
            out += text(kind) + struct.pack("<I", len(records)) + b"".join(records)
    Path(path).write_bytes(out + text("end"))


def material_record(name, texture):
    maps = [texture, "none", "none", "none", "none"]
    return text(name) + struct.pack("<I", 0x8000000) + text("tex_mul_color_static") + b"".join(map(text, maps)) + floats(1, 0, 0, 0)


def mesh_record(name, material, corners):
    """corners：每个三角形角一项 (位置, 颜色 BGRA, 法线, 切线, 切线符号, uv)，每三项一个三角形，逆时针朝外。"""
    points, vertices, order, triangles = {}, {}, [], []
    for position, color, normal, tangent, sign, uv in corners:
        point = points.setdefault(position, len(points))
        key = (point, color, normal, tangent, sign, uv)
        if key not in vertices:
            vertices[key] = len(vertices)
            order.append(struct.pack("<I", point) + color + floats(*normal, *tangent) + bytes([sign]) + floats(*uv))
        triangles.append(vertices[key])
    if len(order) > 65535:
        raise ExportError(f"{name} 有 {len(order)} 个顶点，一个分件最多 65535 个，拆成两种材质")
    return (text(name) + struct.pack("<I", 0x30000) + text(material)
            + struct.pack("<I", len(points)) + b"".join(floats(*p) for p in points)
            + struct.pack("<II", 0, 0)
            + struct.pack("<I", len(order)) + b"".join(order)
            + struct.pack(f"<I{len(triangles)}I", len(triangles) // 3, *triangles))


def manifold(points, faces):
    out = text("manifold") + struct.pack("<I", len(points)) + b"".join(floats(*p) for p in points)
    out += struct.pack("<I", len(faces))
    for face in faces:
        out += struct.pack(f"<iII{len(face)}I", -1, 0, len(face), *face)
    return out


def body_record(name, parts):
    return text(name) + (parts[0] if len(parts) == 1 else text("composite") + struct.pack("<I", len(parts)) + b"".join(parts))


# ---------------------------------------------------------------- DDS（DXT1，带 mipmap）

def dxt1(pixels):
    """pixels：高 × 宽 × 3 的 0～255 数组，边长是 4 的倍数。每个 4×4 小块取亮度最大、最小两色作端点。"""
    h, w, _ = pixels.shape
    blocks = pixels.reshape(h // 4, 4, w // 4, 4, 3).transpose(0, 2, 1, 3, 4).reshape(-1, 16, 3).astype(np.float32)
    luma = blocks @ np.array([0.299, 0.587, 0.114], np.float32)
    rows = np.arange(len(blocks))

    def pack565(c):
        r, g, b = np.clip(np.rint(c * [31 / 255, 63 / 255, 31 / 255]), 0, [31, 63, 31]).astype(np.uint16).T
        return r << 11 | g << 5 | b

    def unpack565(v):
        return np.stack([(v >> 11) * (255 / 31), (v >> 5 & 63) * (255 / 63), (v & 31) * (255 / 31)], 1).astype(np.float32)

    high, low = pack565(blocks[rows, luma.argmax(1)]), pack565(blocks[rows, luma.argmin(1)])
    swap = high < low
    high[swap], low[swap] = low[swap], high[swap]
    a, b = unpack565(high), unpack565(low)
    palette = np.stack([a, b, (2 * a + b) / 3, (a + 2 * b) / 3], 1)
    index = ((blocks[:, :, None] - palette[:, None]) ** 2).sum(3).argmin(2).astype(np.uint32)
    index[high == low] = 0
    bits = (index << (2 * np.arange(16, dtype=np.uint32))).sum(1, dtype=np.uint32)
    out = np.zeros(len(blocks), dtype=[("a", "<u2"), ("b", "<u2"), ("bits", "<u4")])
    out["a"], out["b"], out["bits"] = high, low, bits
    return out.tobytes()


def write_dds(path, image):
    w, h = image.size
    if w < 4 or h < 4 or w & (w - 1) or h & (h - 1):
        raise ExportError(f"贴图 {image.name} 是 {w}×{h}，边长必须是 2 的幂")
    pixels = np.empty(w * h * image.channels, np.float32)
    image.pixels.foreach_get(pixels)
    level = np.flipud(pixels.reshape(h, w, image.channels)[:, :, :3]) * 255
    data, count, size = b"", 0, max(1, w // 4) * max(1, h // 4) * 8
    while True:
        data += dxt1(np.pad(level, ((0, -level.shape[0] % 4), (0, -level.shape[1] % 4), (0, 0)), mode="edge"))
        count += 1
        if level.shape[0] == 1 and level.shape[1] == 1:
            break
        if level.shape[0] > 1:
            level = (level[0::2] + level[1::2]) / 2
        if level.shape[1] > 1:
            level = (level[:, 0::2] + level[:, 1::2]) / 2
    header = struct.pack("<4s7I44x", b"DDS ", 124, 0xA1007, h, w, size, 0, count)
    header += struct.pack("<2I4s5I", 32, 4, b"DXT1", 0, 0, 0, 0, 0) + struct.pack("<5I", 0x401008, 0, 0, 0, 0)
    Path(path).write_bytes(header + data)


# ---------------------------------------------------------------- 读取场景

def is_named(o, *names):
    """Blender 会给重名的物体加上 .001 这样的后缀。"""
    return re.sub(r"\.\d+$", "", o.name) in names


def named(collection, name):
    return next((o for o in collection.all_objects if o.type == "EMPTY" and is_named(o, name)), None)


def markers(collection):
    return [o for o in collection.all_objects
            if o.type == "EMPTY" and o.empty_display_type in ("CUBE", "SPHERE") and not is_named(o, "com", "seat", "origin")]


def base_color_image(material):
    """接在「基础色」上的贴图，没有接就取第一张。"""
    if not material.node_tree:
        return None
    images = [n for n in material.node_tree.nodes if n.type == "TEX_IMAGE" and n.image]
    linked = [n for n in images if any(link.to_socket.name == "Base Color" for out in n.outputs for link in out.links)]
    return next((n.image for n in linked + images), None)


def tidy(value, digits=4):
    value = round(value, digits)
    return 0.0 if value == 0 else value


def read_shapes(collection, to_prop):
    shapes = []
    for o in sorted(markers(collection), key=lambda o: o.name):
        position, rotation, scale = (to_prop @ o.matrix_world).decompose()
        size = [abs(s) * o.empty_display_size for s in scale]
        if o.empty_display_type == "SPHERE":
            shapes.append(("sphere", position, [max(size)], None))
        else:
            if min(size) < 0.05:
                raise ExportError(f"{o.name} 的半边长小于 0.05 m，薄板也要给够厚度，否则高速时会被穿过")
            shapes.append(("box", position, size, rotation))
    if not 1 <= len(shapes) <= MAX_SHAPES:
        raise ExportError(f"{collection.name} 有 {len(shapes)} 个碰撞形状，允许 1～{MAX_SHAPES} 个")
    return shapes


BOX_FACES = ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3))


def read_body(collection, shapes, to_prop):
    """给人、马和箭用的碰撞体。"""
    source = next((o for o in collection.all_objects if o.type == "MESH" and o.name.startswith("bo_")), None)
    if source:
        move = to_prop @ source.matrix_world
        faces = [tuple(p.vertices) for p in source.data.polygons]
        if move.determinant() < 0:
            faces = [f[::-1] for f in faces]
        return [manifold([tuple(move @ v.co) for v in source.data.vertices], faces)]
    parts, points, faces = [], [], []
    for kind, position, size, rotation in shapes:
        if kind == "sphere":
            parts.append(text("sphere") + floats(size[0], *position) + struct.pack("<I", 0))
            continue
        first = len(points)
        for i in range(8):
            corner = Vector([s if i >> k & 1 else -s for k, s in enumerate(size)])
            points.append(tuple(position + rotation @ corner))
        faces += [tuple(first + i for i in f) for f in BOX_FACES]
    if points:
        faces = [f if outward(points, f) else f[::-1] for f in faces]
        parts.insert(0, manifold(points, faces))
    return parts


def outward(points, face):
    box = points[face[0] // 8 * 8:face[0] // 8 * 8 + 8]
    center = sum((Vector(p) for p in box), Vector()) / 8
    a, b, c = (Vector(points[i]) for i in face[:3])
    return (b - a).cross(c - a).dot(a - center) > 0


def read_meshes(collection, to_prop):
    """返回 {材质: 角列表}。"""
    parts = {}
    graph = bpy.context.evaluated_depsgraph_get()
    for o in collection.all_objects:
        if o.type != "MESH" or o.name.startswith("bo_"):
            continue
        evaluated = o.evaluated_get(graph)
        mesh = bpy.data.meshes.new_from_object(evaluated, preserve_all_data_layers=True, depsgraph=graph)
        move = to_prop @ o.matrix_world
        mesh.transform(move)
        if move.determinant() < 0:
            mesh.flip_normals()
        if not mesh.uv_layers.active:
            raise ExportError(f"{o.name} 没有 UV")
        if any(len(p.vertices) > 4 for p in mesh.polygons):
            import bmesh
            b = bmesh.new()
            b.from_mesh(mesh)
            bmesh.ops.triangulate(b, faces=[f for f in b.faces if len(f.verts) > 4])
            b.to_mesh(mesh)
            b.free()
        mesh.calc_tangents()
        mesh.calc_loop_triangles()
        uv, colors = mesh.uv_layers.active.data, mesh.color_attributes.active_color
        for triangle in mesh.loop_triangles:
            slot = o.material_slots[triangle.material_index].material if o.material_slots else None
            if slot is None:
                raise ExportError(f"{o.name} 有的面没有材质")
            corners = parts.setdefault(slot, [])
            for loop_index in triangle.loops:
                loop = mesh.loops[loop_index]
                color = (1.0, 1.0, 1.0)
                if colors:
                    color = colors.data[loop.vertex_index if colors.domain == "POINT" else loop_index].color_srgb
                b, g, r = (min(255, max(0, round(color[k] * 255))) for k in (2, 1, 0))
                u, v = uv[loop_index].uv
                corners.append((tuple(tidy(x) for x in mesh.vertices[loop.vertex_index].co), bytes((b, g, r, 255)),
                                tuple(tidy(x) for x in loop.normal), tuple(tidy(x) for x in loop.tangent),
                                1 if loop.bitangent_sign > 0 else 0, (tidy(u, 5), tidy(1 - v, 5))))
        bpy.data.meshes.remove(mesh)
    if not parts:
        raise ExportError(f"{collection.name} 里没有可见的网格")
    return parts


# ---------------------------------------------------------------- 输出

def number(value):
    return f"{tidy(value, 3):g}"


def ini_section(collection, shapes, com):
    properties = {k: v for k, v in collection.items() if isinstance(v, (int, float)) or hasattr(v, "__len__")}
    unknown = set(properties) - set(PHYSICS_KEYS)
    if unknown:
        raise ExportError(f"{collection.name} 的自定义属性 {'、'.join(sorted(unknown))} 不是 vphys.ini 的参数")
    if "mass" not in properties:
        raise ExportError(f"{collection.name} 缺少自定义属性 mass（kg）")
    lines = [f"[vehicle.{collection.name}]", f"mass = {number(properties.pop('mass'))}", "com = " + ", ".join(map(number, com))]
    for kind, position, size, rotation in shapes:
        values = [*position, *size]
        if rotation is not None:
            angles = [math.degrees(a) for a in rotation.to_euler("XYZ")]
            if max(map(abs, angles)) > 0.05:
                values += angles
        lines.append(f"shape = {kind}, " + ", ".join(map(number, values)))
    for key in PHYSICS_KEYS:
        if key in properties:
            value = properties[key]
            lines.append(f"{key} = " + (", ".join(map(number, value)) if hasattr(value, "__len__") else number(value)))
    return "\n".join(lines) + "\n"


def lua_entry(collection, to_prop):
    seat = named(collection, "seat")
    if not seat:
        return None
    fields = ["seat = { " + ", ".join(map(number, (to_prop @ seat.matrix_world).translation)) + " }"]
    # 属性值会写进 Lua 源码，只接受动作名和数字
    if "animation" in seat:
        if not re.fullmatch(r"anim_\w+", str(seat["animation"]), re.ASCII):
            raise ExportError(f"{collection.name} 的 seat：animation 应当是 anim_ 开头的动作名")
        fields.append(f'animation = "{seat["animation"]}"')
    for key in ("distance", "height"):
        if key in seat:
            if not isinstance(seat[key], (int, float)):
                raise ExportError(f"{collection.name} 的 seat：{key} 应当是数字")
            fields.append(f"{key} = {number(seat[key])}")
    return f"        {collection.name} = {{ {', '.join(fields)} }},"


def export(out, name):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    found = [c for c in bpy.data.collections if markers(c) and not any(markers(k) for k in c.children)]
    if not found:
        raise ExportError("场景里没有载具：集合中要有立方体或球体的空物体作碰撞标记")
    textures, materials, meshes, bodies = {}, {}, [], []
    ini, props, entries, mapping = [], [], [], []
    for collection in sorted(found, key=lambda c: c.name):
        label = collection.name
        if not re.fullmatch(r"[a-z][a-z0-9_]*", label):
            raise ExportError(f"集合名 {label} 只能用小写字母、数字和下划线，并以字母开头")
        origin, com = named(collection, "origin"), named(collection, "com")
        if not com:
            raise ExportError(f"{label} 缺少名为 com 的空物体（质心）")
        to_prop = Matrix()
        if origin:  # 只取位置和旋转，空物体的缩放是显示大小
            at, turn, _ = origin.matrix_world.decompose()
            to_prop = (Matrix.Translation(at) @ turn.to_matrix().to_4x4()).inverted()
        shapes = read_shapes(collection, to_prop)
        parts = read_meshes(collection, to_prop)
        for i, (material, corners) in enumerate(parts.items()):
            image = base_color_image(material)
            texture = re.sub(r"\.\w+$", "", image.name) if image else ""
            for kind, value in (("材质", material.name), ("贴图", texture)):
                if not re.fullmatch(r"[\w.\-]*", value, re.ASCII):
                    raise ExportError(f"{kind}名 {value} 只能用英文字母、数字和 _ . -")
            if image and material.name not in materials:
                write_dds(out / f"{texture}.dds", image)
                textures[texture] = text(texture + ".dds") + struct.pack("<I", 0)
                materials[material.name] = material_record(material.name, texture)
            meshes.append(mesh_record(label if i == 0 else f"{label}.{i}", material.name, corners))
        bodies.append(body_record(f"bo_{label}", read_body(collection, shapes, to_prop)))
        ini.append(ini_section(collection, shapes, (to_prop @ com.matrix_world).translation))
        props.append(f"spr_{label} {MOVEABLE} 0 {label} bo_{label} 0")
        mapping.append(f'        spr_{label} = "{label}",')
        entries.append(lua_entry(collection, to_prop))
        print(f"{label}：{len(shapes)} 个碰撞形状，{sum(len(c) // 3 for c in parts.values())} 个三角形")
    write_brf(out / f"{name}.brf", list(textures.values()), list(materials.values()), meshes, bodies)
    (out / f"{name}.ini").write_text("\n".join(ini) + "\n", encoding="utf-8", newline="\n")
    (out / f"{name}.scene_props.txt").write_text("\n".join(props) + "\n", encoding="ascii", newline="\n")
    python = [f'  ("{p.split()[0][4:]}", sokf_moveable, "{p.split()[3]}", "{p.split()[4]}", []),' for p in props]
    (out / f"{name}.module_scene_props.py").write_text("\n".join(python) + "\n", encoding="ascii", newline="\n")
    lua = ["-- 由 tools/blender_export.py 生成。vphys_game.lua 启动时读取，与 vphys_config.lua 合并。", "return {",
           "    vehicles = {", *mapping, "    },", "    drive = {", *filter(None, entries), "    },",
           "    -- 自定义战斗开始时在玩家前方各生成一台，便于试车。随模组发布前删掉这一行。",
           f"    demo = {{ props = {{ {', '.join(repr(p.split()[0]).replace(chr(39), chr(34)) for p in props)} }}, count = {len(props)} }},", "}"]
    (out / "vphys_vehicles.lua").write_text("\n".join(lua) + "\n", encoding="utf-8", newline="\n")
    print(f"已写入 {out}")


# ---------------------------------------------------------------- 图形界面

class EXPORT_OT_vphys(bpy.types.Operator):
    bl_idname = "export_scene.vphys"
    bl_label = "Export vphys vehicles"
    filepath: bpy.props.StringProperty(subtype="FILE_PATH")
    filter_glob: bpy.props.StringProperty(default="*.brf", options={"HIDDEN"})

    def invoke(self, context, _event):
        self.filepath = "vehicles.brf"
        context.window_manager.fileselect_add(self)
        return {"RUNNING_MODAL"}

    def execute(self, _context):
        path = Path(self.filepath)
        try:
            export(path.parent, path.stem)
        except ExportError as error:
            self.report({"ERROR"}, str(error))
            return {"CANCELLED"}
        return {"FINISHED"}


def menu(self, _context):
    self.layout.operator(EXPORT_OT_vphys.bl_idname, text="vphys vehicles (.brf)")


def register():
    bpy.utils.register_class(EXPORT_OT_vphys)
    bpy.types.TOPBAR_MT_file_export.append(menu)


def unregister():
    bpy.types.TOPBAR_MT_file_export.remove(menu)
    bpy.utils.unregister_class(EXPORT_OT_vphys)


if __name__ == "__main__":
    if "--" in sys.argv:
        parser = argparse.ArgumentParser(prog="blender_export.py")
        parser.add_argument("--out", required=True)
        parser.add_argument("--name", default="vehicles")
        options = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
        try:
            export(options.out, options.name)
        except ExportError as error:
            print(f"导出失败：{error}", file=sys.stderr)
            sys.exit(1)
    else:
        register()
