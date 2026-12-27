"""读取录制器写出的 .film 逐帧数据，并把世界坐标投影到录像画面。

每行以 | 分隔，第一段是类型：
  O 场地原点与起始时刻   K 载具编号、类型   X 静态碰撞盒   B 镜头开始
  F 一帧：C 镜头位置和朝向、S 求解器统计、M 玩家位置、V 载具位置和朝向与状态、A 人马
  E 一次事件：collision、overturned、recovered、frozen、thawed
"""
import bisect
import math
import re
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]

# V 段的字段。位置和朝向之后是车速、倾角和三个控制量。
FLAGS, POS, SIDE, FWD, UP = 0, slice(1, 4), slice(4, 7), slice(7, 10), slice(10, 13)
SPEED, TILT, THROTTLE, STEER, BRAKE = 13, 14, 15, 16, 17

BOX_EDGES = [(0, 1), (1, 3), (3, 2), (2, 0), (4, 5), (5, 7), (7, 6), (6, 4), (0, 4), (1, 5), (2, 6), (3, 7)]
BOX_FACES = [(0, 1, 3, 2), (4, 5, 7, 6), (0, 1, 5, 4), (2, 3, 7, 6), (0, 2, 6, 4), (1, 3, 7, 5)]


def load_vehicles(path):
    """取出 ini 里每种载具的质量、质心和碰撞形状。"""
    vehicles = {}
    for name, body in re.findall(r"\[vehicle\.(\w+)\]\n(.*?)(?=\n\[|\Z)", path.read_text(encoding="utf-8"), re.S):
        entry = {"shapes": []}
        for line in body.split("\n"):
            line = line.split(";")[0].strip()
            if "=" not in line:
                continue
            key, value = (part.strip() for part in line.split("=", 1))
            if key == "shape":
                kind, *numbers = value.split(",")
                entry["shapes"].append((kind.strip(), [float(n) for n in numbers]))
            else:
                entry[key] = [float(n) for n in value.split(",")] if "," in value else float(value)
        vehicles[name] = entry
    return vehicles


VEHICLES = load_vehicles(ROOT / "config" / "vphys.ini") | load_vehicles(ROOT / "examples" / "vehicles" / "export" / "vphys_vehicles.ini")


def basis(vehicle):
    """返回 prop 原点与旋转矩阵，列向量依次是 side、fwd、up。"""
    return vehicle[POS], np.stack([vehicle[SIDE], vehicle[FWD], vehicle[UP]], 1)


def box_corners(center, half, turn=()):
    """turn 是绕 x、y、z 轴依次旋转的角度，与 vphys.ini 相同。"""
    corners = np.array([[sign[i] * half[i] for i in range(3)]
                        for sign in ((x, y, z) for z in (-1, 1) for y in (-1, 1) for x in (-1, 1))])
    for axis, angle in enumerate(np.radians(turn)):
        c, s, i, k = math.cos(angle), math.sin(angle), (axis + 1) % 3, (axis + 2) % 3
        corners[:, i], corners[:, k] = corners[:, i] * c - corners[:, k] * s, corners[:, i] * s + corners[:, k] * c
    return corners + np.array(center)


class Film:
    def __init__(self, path):
        self.frames, self.events, self.shots, self.kinds, self.statics = [], [], [], {}, []
        for line in open(path, encoding="utf-8", errors="replace"):
            part = line.rstrip("\n").split("|")
            tag = part[0]
            if tag == "O":
                self.origin = [float(x) for x in part[1:4]]
            elif tag == "K":
                self.kinds[int(part[1])] = part[2]
            elif tag == "X":
                self.statics.append([float(x) for x in part[1:]])
            elif tag == "B":
                self.shots.append((float(part[1]), part[2]))
            elif tag == "E":
                self.events.append(self._event(part))
            elif tag == "F" and len(part) > 5:
                self.frames.append(self._frame(part))
        self.times = [f["t"] for f in self.frames]

    @staticmethod
    def _event(p):
        return dict(t=float(p[1]), shot=p[2], name=p[3], a=int(p[4]), b=int(p[5]), agent=int(p[6]),
                    impulse=float(p[7]), rel_speed=float(p[8]), value=float(p[9]),
                    at=np.array([float(x) for x in p[10:13]]), hp_before=int(p[13]), hp_after=int(p[14]), human=int(p[15]))

    @staticmethod
    def _frame(p):
        frame = dict(t=float(p[1]), shot=p[2], vehicles={}, agents=[])
        for section in p[4:]:
            tag, *values = section.split(",")
            values = [float(v) for v in values]
            if tag == "C":
                frame["camera"] = np.array(values)
            elif tag == "S":
                frame["stats"] = dict(zip(("active", "bodies", "contacts", "step_us", "tick", "vehicles", "queue", "terrain"), values))
            elif tag == "M":
                frame["player"] = values
            elif tag == "V":
                frame["vehicles"][int(values[0])] = np.array(values[1:])
            elif tag == "A":
                frame["agents"].append(values)
        return frame

    def start(self, shot):
        return next(t for t, name in self.shots if name == shot)

    def end(self, shot):
        start = self.start(shot)
        return next((t for t, _ in self.shots if t > start), self.times[-1])

    def at(self, t):
        """t 时刻的画面。同一镜头内线性插值，基向量重新正交化；传送造成的跳变不插值。"""
        i = min(max(bisect.bisect_right(self.times, t) - 1, 0), len(self.frames) - 2)
        a, b = self.frames[i], self.frames[i + 1]
        if a["shot"] != b["shot"] or b["t"] <= a["t"]:
            return a
        k = min(max((t - a["t"]) / (b["t"] - a["t"]), 0), 1)
        frame = dict(a, t=t, camera=a["camera"] * (1 - k) + b["camera"] * k, vehicles={})
        for prop, before in a["vehicles"].items():
            after = b["vehicles"].get(prop)
            if after is None or np.abs(after[POS] - before[POS]).max() > 0.8:
                frame["vehicles"][prop] = before
                continue
            mix = before * (1 - k) + after * k
            mix[FLAGS] = before[FLAGS]
            up = mix[UP] / np.linalg.norm(mix[UP])
            fwd = mix[FWD] - up * (mix[FWD] @ up)
            fwd /= np.linalg.norm(fwd)
            mix[UP], mix[FWD], mix[SIDE] = up, fwd, np.cross(fwd, up)
            frame["vehicles"][prop] = mix
        later = {agent[0]: agent for agent in b["agents"]}
        frame["agents"] = [[*x[:2], *(p * (1 - k) + q * k for p, q in zip(x[2:5], later[x[0]][2:5])), *x[5:]] if x[0] in later else x
                           for x in a["agents"]]
        return frame

    def center_of_mass(self, prop, vehicle):
        origin, rotation = basis(vehicle)
        return rotation @ np.array(VEHICLES[self.kinds[prop]]["com"]) + origin

    def _pair(self, prop, t, dt):
        a, b = self.at(t - dt), self.at(t + dt)
        same = prop in a["vehicles"] and prop in b["vehicles"] and a["shot"] == b["shot"]
        return (a["vehicles"][prop], b["vehicles"][prop]) if same else None

    def velocity(self, prop, t, dt=0.03):
        """质心速度，由相邻两帧位置和朝向求差。"""
        pair = self._pair(prop, t, dt)
        return np.zeros(3) if pair is None else (self.center_of_mass(prop, pair[1]) - self.center_of_mass(prop, pair[0])) / (2 * dt)

    def angular_speed(self, prop, t, dt=0.03):
        pair = self._pair(prop, t, dt)
        if pair is None:
            return 0.0
        delta = basis(pair[1])[1] @ basis(pair[0])[1].T
        return math.acos(max(-1.0, min(1.0, (np.trace(delta) - 1) / 2))) / (2 * dt)


class Camera:
    """针孔投影。焦距以像素计，1920×1080 画面、75° 视角时为 793。"""

    def __init__(self, camera, focal=793.0, cx=960.0, cy=539.6):
        self.origin, fwd, up = camera[:3], camera[3:6], camera[6:9]
        self.y = fwd / np.linalg.norm(fwd)
        self.x = np.cross(self.y, up)
        self.x /= np.linalg.norm(self.x)
        self.z = np.cross(self.x, self.y)
        self.focal, self.cx, self.cy = focal, cx, cy

    def local(self, point):
        d = np.asarray(point, float) - self.origin
        return np.array([d @ self.x, d @ self.y, d @ self.z])

    def project(self, c):
        return self.cx + self.focal * c[0] / c[1], self.cy - self.focal * c[2] / c[1]

    def point(self, p):
        c = self.local(p)
        return self.project(c) if c[1] > 0.1 else None

    def line(self, a, b, near=0.15):
        a, b = self.local(a), self.local(b)
        if a[1] < near and b[1] < near:
            return None
        if a[1] < near:
            a = a + (b - a) * (near - a[1]) / (b[1] - a[1])
        if b[1] < near:
            b = b + (a - b) * (near - b[1]) / (a[1] - b[1])
        return self.project(a), self.project(b)
