"""生成 README 用的动画 SVG。

  python3 demo/render/readme_art.py <素材目录> docs/assets

hero：两台马车相撞、翻滚。每一帧的位置和朝向取自录像同时写下的物理状态，不是手画的动画。
flow：WSE2 加载物理引擎的过程。
每张图有中英文、深浅色、宽窄屏共 8 个版本，README 用 <picture> 选择。
"""
import sys
from pathlib import Path

import numpy as np

from film import BOX_EDGES, TILT, VEHICLES, Camera, Film, basis, box_corners

THEMES = {
    "light": dict(ink="#1f2328", dim="#59636e", rule="#d1d9e0", panel="#ffffff", striker="#c2410c", struck="#0969a2", hit="#cf222e", ok="#1a7f37"),
    "dark": dict(ink="#f0f6fc", dim="#9198a1", rule="#3d444d", panel="#0d1117", striker="#ffa23a", struck="#49d3ff", hit="#ff7b72", ok="#3fb950"),
}
SANS = "system-ui,-apple-system,'Segoe UI','PingFang SC','Microsoft YaHei',sans-serif"
MONO = "ui-monospace,SFMono-Regular,Menlo,Consolas,monospace"
TEXT = {
    "zh": dict(tagline="战团 WSE2 载具刚体物理", note="轨迹取自游戏内录制的真实数据", tilt="倾角", state=("活动", "倾覆"),
               alt="", impact="撞击 {:.1f} m/s　冲量 {:.0f} N·s",
               nodes=[("mb_warband_wse2_x64.exe", "WSE2，原样不动"), ("lua5164.dll", "代理 DLL，同名替换"), ("lua5164_wse2.dll", "WSE2 原件，只改了名"),
                      ("vphys_x64.dll", "Bullet 3.25 物理世界"), ("vphys_game.lua", "Lua 游戏脚本"), ("scene prop", "场景里的车，只负责显示")],
               links=["启动时按导入表加载", "函数调用原样转发", "加载并登记模块 vphys", "油门、转向", "位置和朝向、事件", "每帧写回"]),
    "en": dict(tagline="Rigid-body vehicles for Warband WSE2", note="Motion replayed from data recorded in game", tilt="Tilt", state=("Active", "Overturned"),
               alt="", impact="Impact {:.1f} m/s   Impulse {:.0f} N·s",
               nodes=[("mb_warband_wse2_x64.exe", "WSE2, untouched"), ("lua5164.dll", "proxy, takes over the name"), ("lua5164_wse2.dll", "WSE2's own DLL, renamed"),
                      ("vphys_x64.dll", "Bullet 3.25 world"), ("vphys_game.lua", "Lua glue"), ("scene prop", "display only")],
               links=["loaded via import table", "calls forwarded", "loads engine as vphys", "throttle, steering", "pose, events", "written every frame"]),
}
FPS = 20


def animate(attribute, values, seconds, discrete=False):
    mode = ' calcMode="discrete"' if discrete else ""
    return f'<animate attributeName="{attribute}" dur="{seconds:.2f}s" repeatCount="indefinite"{mode} values="{";".join(values)}"/>'


def hero(film, lang, theme, narrow):
    color, words = THEMES[theme], TEXT[lang]
    width, height = (640, 470) if narrow else (1200, 430)
    start, first, last, hold = film.start("tumble"), 0.18, 4.4, 1.6
    times = [start + min(last, first + i / FPS) for i in range(int((last - first + hold) * FPS))]
    seconds = len(times) / FPS
    striker, struck = list(film.at(start + 0.06)["vehicles"])
    impact = next(e for e in film.events if e["shot"] == "tumble" and e["name"] == "collision" and e["b"] > 0)
    overturned = next(e for e in film.events if e["shot"] == "tumble" and e["name"] == "overturned")
    middle = film.at(impact["t"])["vehicles"][struck][1:4]

    eye = np.array([middle[0] + 17.0, middle[1] + 0.6, film.origin[2] + 3.4])
    look = np.array([middle[0], middle[1] + (0.6 if narrow else 1.2), film.origin[2] + (1.9 if narrow else 1.7)]) - eye
    camera = Camera(np.concatenate([eye, look, [0, 0, 1]]), focal=720 if narrow else 940, cx=width / 2, cy=height * 0.62)

    def ground(a, b):
        ends = camera.line(np.array([*a, film.origin[2]]), np.array([*b, film.origin[2]]))
        return "" if ends is None else "M%.0f %.0fL%.0f %.0f" % (*ends[0], *ends[1])

    x0, y0 = middle[0], round(middle[1])
    grid = "".join(ground((x0 - 6, y0 + k), (x0 + 6, y0 + k)) for k in range(-14, 16)) + "".join(ground((x0 + k, y0 - 16), (x0 + k, y0 + 16)) for k in range(-6, 7, 2))

    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" role="img" font-family="{SANS}">',
           f'<title>{words["tagline"]}</title>',
           '<defs><linearGradient id="f" x1="0" x2="1"><stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset=".18" stop-color="#fff"/>'
           '<stop offset=".82" stop-color="#fff"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>'
           f'<mask id="m"><rect width="{width}" height="{height}" fill="url(#f)"/></mask></defs>',
           '<g mask="url(#m)">', f'<path d="{grid}" stroke="{color["rule"]}" fill="none"/>']
    for prop, rgb in ((struck, color["struck"]), (striker, color["striker"])):
        shapes = VEHICLES[film.kinds[prop]]["shapes"]
        frames, wheels = [], [[] for s, _ in shapes if s == "sphere"]
        for t in times:
            origin, rotation = basis(film.at(t)["vehicles"][prop])
            path, wheel = [], 0
            for shape, n in shapes:
                if shape == "box":
                    points = [camera.point(p) for p in box_corners(n[:3], n[3:6]) @ rotation.T + origin]
                    path += ["M%.0f %.0fL%.0f %.0f" % (*points[i], *points[j]) for i, j in BOX_EDGES]
                else:
                    center = rotation @ np.array(n[:3]) + origin
                    x, y = camera.point(center)
                    wheels[wheel].append((x, y, camera.focal * n[3] / camera.local(center)[1]))
                    wheel += 1
            frames.append("".join(path))
        out.append(f'<path d="{frames[0]}" fill="none" stroke="{rgb}" stroke-width="2" stroke-linejoin="round">{animate("d", frames, seconds)}</path>')
        for track in wheels:
            axes = "".join(animate(name, ["%.0f" % p[i] for p in track], seconds) for i, name in enumerate(("cx", "cy", "r")))
            out.append(f'<circle cx="{track[0][0]:.0f}" cy="{track[0][1]:.0f}" r="{track[0][2]:.0f}" fill="none" stroke="{rgb}" stroke-width="1.5" stroke-opacity=".75">{axes}</circle>')

    hx, hy = camera.point(impact["at"])
    since = [t - impact["t"] for t in times]
    ring = [max(0, min(1, s / 0.5)) for s in since]
    out.append(f'<circle cx="{hx:.0f}" cy="{hy:.0f}" r="0" fill="none" stroke="{color["hit"]}" stroke-width="3">'
               + animate("r", ["%.0f" % (8 + 60 * r) if s >= 0 else "0" for s, r in zip(since, ring)], seconds)
               + animate("opacity", ["%.2f" % (1 - r) if s >= 0 else "0" for s, r in zip(since, ring)], seconds) + "</circle></g>")

    # 文字：名字、一句话、撞击读数、倾角
    size = 60 if narrow else 72
    out.append(f'<text x="{24 if narrow else 40}" y="{70 if narrow else 84}" font-size="{size}" font-weight="700" fill="{color["ink"]}" letter-spacing="-2">vphys</text>')
    out.append(f'<text x="{26 if narrow else 43}" y="{104 if narrow else 122}" font-size="{21 if narrow else 24}" fill="{color["dim"]}">{words["tagline"]}</text>')
    right, top = width - (24 if narrow else 40), (144 if narrow else 60)
    shown = ["1" if 0 <= s else "0" for s in since]
    impact_text = words["impact"].format(impact["rel_speed"], impact["impulse"])
    out.append(f'<text x="{right if not narrow else 26}" y="{top}" font-size="19" fill="{color["hit"]}" text-anchor="{"end" if not narrow else "start"}" font-weight="600">'
               f'{impact_text}{animate("opacity", shown, seconds, True)}</text>')
    tilts = [float(film.at(t)["vehicles"][struck][TILT]) for t in times]
    gx, gy, gw, gh = (right - 250, height - 62, 250, 34) if not narrow else (right - 220, height - 58, 220, 30)
    points = " ".join("%.0f,%.0f" % (gx + gw * i / (len(tilts) - 1), gy + gh * (1 - v / 180)) for i, v in enumerate(tilts))
    out.append(f'<line x1="{gx}" x2="{gx + gw}" y1="{gy + gh * (1 - 65 / 180):.0f}" y2="{gy + gh * (1 - 65 / 180):.0f}" stroke="{color["hit"]}" stroke-dasharray="4 4" stroke-opacity=".6"/>')
    out.append(f'<polyline points="{points}" fill="none" stroke="{color["struck"]}" stroke-width="2.5" pathLength="100" stroke-dasharray="100 100">'
               f'<animate attributeName="stroke-dashoffset" from="100" to="0" dur="{seconds:.2f}s" repeatCount="indefinite"/></polyline>')
    out.append(f'<text x="{gx}" y="{gy - 10}" font-size="15" fill="{color["dim"]}">{words["tilt"]} 0–180°</text>')
    tipped = [t >= overturned["t"] for t in times]
    for label, when, rgb in ((words["state"][0], False, color["ok"]), (words["state"][1], True, color["hit"])):
        out.append(f'<text x="{gx + gw}" y="{gy - 10}" font-size="15" font-weight="600" text-anchor="end" fill="{rgb}" opacity="{0 if when else 1}">{label}'
                   + animate("opacity", ["1" if q == when else "0" for q in tipped], seconds, True) + "</text>")
    out.append(f'<text x="{26 if narrow else 43}" y="{height - 24}" font-size="14" fill="{color["dim"]}">{words["note"] if not narrow else ""}</text>')
    return "".join(out) + "</svg>\n"


def flow(lang, theme, narrow):
    color, words = THEMES[theme], TEXT[lang]
    if narrow:
        width, height, w, h = 640, 816, 330, 84
        place = [(155, 16), (155, 176), (380, 336), (20, 336), (155, 536), (155, 716)]
        sizes = [w, w, 240, 330, w, w]
    else:
        width, height, h = 1200, 492, 88
        place = [(40, 40), (430, 40), (860, 40), (430, 210), (430, 370), (860, 370)]
        sizes = [300, 320, 300, 320, 320, 300]
    kinds = ["dim", "striker", "dim", "struck", "ok", "ink"]
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" role="img" font-family="{SANS}"><title>{words["links"][0]}</title>'
           f'<defs><marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0 0L10 5L0 10z" fill="{color["dim"]}"/></marker></defs>']

    def edge(a, b, label, tone, begin, lx, ly, anchor="middle"):
        out.append(f'<path d="M{a[0]} {a[1]}L{b[0]} {b[1]}" stroke="{color["dim"]}" stroke-width="1.6" fill="none" marker-end="url(#a)"/>')
        out.append(f'<circle r="5" fill="{color[tone]}" opacity="0"><animateMotion dur="2.4s" begin="{begin}s" repeatCount="indefinite" path="M{a[0]} {a[1]}L{b[0]} {b[1]}"/>'
                   f'<animate attributeName="opacity" dur="2.4s" begin="{begin}s" repeatCount="indefinite" values="0;1;1;0"/></circle>')
        out.append(f'<text x="{lx}" y="{ly}" font-size="16" fill="{color["dim"]}" text-anchor="{anchor}">{label}</text>')

    L = words["links"]
    if narrow:
        edge((320, 104), (320, 170), L[0], "dim", 0, 334, 142, "start")
        edge((400, 264), (480, 330), L[1], "striker", .4, 462, 292, "start")
        edge((240, 264), (190, 330), L[2], "struck", .8, 20, 306, "start")
        edge((230, 530), (160, 428), L[3], "ok", 0, 150, 492, "end")
        edge((290, 428), (330, 530), L[4], "struck", 1.2, 332, 478, "start")
        edge((320, 624), (320, 710), L[5], "ok", 1.6, 334, 672, "start")
    else:
        edge((344, 84), (424, 84), "", "dim", 0, 0, 0)
        out.append(f'<text x="190" y="156" font-size="16" fill="{color["dim"]}" text-anchor="middle">{L[0]}</text>')
        edge((754, 84), (854, 84), L[1], "striker", .4, 804, 28)
        edge((590, 132), (590, 204), L[2], "struck", .8, 606, 174, "start")
        edge((530, 366), (530, 304), L[3], "ok", 0, 516, 340, "end")
        edge((650, 302), (650, 364), L[4], "struck", 1.2, 666, 340, "start")
        edge((754, 414), (854, 414), L[5], "ok", 1.6, 804, 478)
    for (x, y), w, kind, (name, note) in zip(place, sizes, kinds, words["nodes"]):
        dash = ' stroke-dasharray="7 6"' if kind == "dim" and name.endswith("_wse2.dll") else ""
        out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="{color["panel"]}" stroke="{color[kind]}" stroke-width="2"{dash}/>'
                   f'<text x="{x + w / 2}" y="{y + h / 2 - 4}" font-size="{19 if w >= 300 else 17}" font-weight="600" fill="{color["ink"]}" text-anchor="middle" font-family="{MONO}">{name}</text>'
                   f'<text x="{x + w / 2}" y="{y + h / 2 + 22}" font-size="16" fill="{color["dim"]}" text-anchor="middle">{note}</text>')
    return "".join(out) + "</svg>\n"


def main(footage, out):
    film, out = Film(Path(footage) / "field.film"), Path(out)
    out.mkdir(parents=True, exist_ok=True)
    for lang in TEXT:
        for theme in THEMES:
            for narrow in (False, True):
                suffix = f"{lang}-{theme}{'-narrow' if narrow else ''}.svg"
                (out / f"hero-{suffix}").write_text(hero(film, lang, theme, narrow), encoding="utf-8")
                (out / f"flow-{suffix}").write_text(flow(lang, theme, narrow), encoding="utf-8")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
