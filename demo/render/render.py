"""把录像和逐帧数据合成演示视频。

  python3 render.py stills <素材目录> <输出目录>          每个片段出一张静帧，用来检查排版
  python3 render.py video  <素材目录> <输出.mp4> [并行数]

素材目录里每段录像有同名的 .mp4、.wav、.film，由 demo/recorder 录得。需要 ffmpeg、numpy、skia-python。
"""
import math
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from functools import lru_cache
from pathlib import Path

import numpy as np
import skia

import cards
import overlay as ui
from draw import *
from film import TILT, VEHICLES, Camera, Film
from shots import AUDIO_LAG, EVENTS, OFFSET

W, H, FPS = 1920, 1080, 60
# macOS 用硬件编解码，其他系统用 libx264
MAC = sys.platform == "darwin"
DECODE = ["-hwaccel", "videotoolbox"] if MAC else []
INTERMEDIATE = ["-c:v", "h264_videotoolbox", "-b:v", "60M"] if MAC else ["-c:v", "libx264", "-preset", "ultrafast", "-crf", "12"]
MASTER = ["-c:v", "h264_videotoolbox", "-b:v", "16M"] if MAC else ["-c:v", "libx264", "-crf", "19"]
TITLE = ("战团载具物理", "Mount & Blade: Warband · WSE2")


@lru_cache(maxsize=None)
def load(folder, name):
    return Film(Path(folder) / f"{name}.film")


def canvas(pixels):
    return skia.Surface(pixels, colorType=skia.kBGRA_8888_ColorType, alphaType=skia.kPremul_AlphaType).getCanvas()


def encode(path, images, count):
    """逐帧写入无声片段。已有的片段直接沿用，改了剪辑清单或画法后先删掉它们。"""
    if path.exists():
        return count
    partial = path.with_suffix(".part.mkv")
    out = encoder(partial)
    for image in images:
        out.stdin.write(image.tobytes())
    out.stdin.close()
    if out.wait():
        raise RuntimeError(f"{path} 编码失败")
    partial.rename(path)
    print(path.name, flush=True)
    return count


def encoder(path):
    return subprocess.Popen(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
                             *INTERMEDIATE, "-pix_fmt", "yuv420p", str(path)], stdin=subprocess.PIPE)


def segments():
    """展开成 (事件序号, 是否慢放, 片段序号, 片段)。"""
    return [(i, study, k, clip) for i, event in enumerate(EVENTS)
            for study, clips in ((False, event.play), (True, event.study)) for k, clip in enumerate(clips)]


class Scene:
    """一个片段要画的全部内容。曲线整段预先算好。"""

    def __init__(self, folder, index, study, part, clip):
        self.event, self.study, self.clip, self.index, self.part = EVENTS[index], study, clip, index, part
        self.film = load(str(folder), clip.film)
        self.zero = self.film.start(clip.shot)
        self.t0, self.t1 = self.zero + clip.start, self.zero + clip.end
        at = (self.t0 + OFFSET[clip.film]) * FPS
        self.lag = (math.ceil(at) - at) / FPS      # 解出的第一帧比 t0 晚多少秒
        self.props = list(self.film.at(self.zero + 0.06)["vehicles"])
        shown = set(self.props)
        self.events = [e for e in self.film.events if e["shot"] == clip.shot and (e["a"] in shown or e["b"] in shown)]
        self.curve = self._curve() if study else None
        self.motion = {}

    def frames(self):
        return round((self.clip.end - self.clip.start) / self.clip.rate * FPS)

    def _inside(self, t):
        return min(max(t, self.zero + 0.05), self.film.end(self.clip.shot) - 0.08)

    def _speed(self, prop, t):
        return float(np.linalg.norm(self.film.velocity(prop, self._inside(t))))

    def _curve(self):
        kind, film, first = self.event.graph, self.film, self.props[0]
        times = np.arange(self.t0, self.t1 + 0.02, 0.02)
        pair = [(rgb, prop) for rgb, prop in zip(VEHICLE_COLORS, self.props[:2])]
        def curves(value, items=pair):
            return [(rgb, [(t, value(prop, t)) for t in times]) for rgb, prop in items]
        peak = lambda series: max(v for _, points in series for _, v in points)
        if kind == "speed":
            series = curves(self._speed)
            return dict(title="速度", unit="m/s", series=series, bounds=(0, peak(series) * 1.15 + 0.5))
        if kind == "omega":
            series = curves(lambda p, t: film.angular_speed(p, self._inside(t)))
            return dict(title="角速度", unit="rad/s", series=series, bounds=(0, peak(series) * 1.15 + 0.2))
        if kind == "tilt":
            series = curves(lambda p, t: float(film.at(t)["vehicles"][p][TILT]))
            return dict(title="倾角", unit="°", series=series, bounds=(0, 185), fmt="%.0f",
                        marks=[(65, "倾覆 65°", RED), (40, "恢复 40°", GREEN)])
        if kind == "height":
            series = curves(lambda p, t: float(film.at(t)["vehicles"][p][3] - film.origin[2] - 0.66), pair[:1])
            return dict(title="离地高度", unit="m", series=series, bounds=(0, 2.4), fmt="%.2f")
        if kind == "distance":
            def distance(p, t):
                f = film.at(t)
                return float(np.hypot(f["vehicles"][p][1] - f["player"][0], f["vehicles"][p][2] - f["player"][1]))
            series = curves(distance, pair[:1])
            return dict(title="与玩家的距离", unit="m", series=series, bounds=(80, 128), fmt="%.0f",
                        marks=[(120, "冻结 120 m", BLUE), (100, "恢复 100 m", GREEN)])
        cost = lambda p, t: float(np.mean([film.at(max(t - d, self.zero))["stats"]["step_us"] for d in np.arange(0, 0.3, 0.03)]))
        series = curves(cost, [(YELLOW, first)])
        return dict(title="每帧求解耗时", unit="µs", series=series, bounds=(0, max(1200, peak(series) * 1.1)), fmt="%.0f", marks=[(1000, "预算 1000 µs", RED)])

    def draw(self, cv, step, held):
        """held 是正在显示的录像帧序号。慢放时一帧停留数步，场景内的标注按这一帧的时刻画，才不会比画面快。"""
        elapsed, now = step / FPS, self.t0 + step / FPS * self.clip.rate
        if self.study:
            self._study(cv, now, self.t0 + self.lag + held / FPS, step)
        else:
            self._play(cv, elapsed)

    def _play(self, cv, elapsed):
        fade = 1.0 if self.part else min(1, elapsed / 0.25)
        ui.heading(cv, self.event.title, self.event.happens, "%02d / %d　正常速度" % (self.index + 1, len(EVENTS)), GREEN, fade)
        if self.index == 0 and elapsed < 2.8:
            a = min(1, elapsed / 0.4, (2.8 - elapsed) / 0.4)
            panel(cv, 44, 34, 520, 128, 0.6 * a)
            text(cv, TITLE[0], 68, 98, 54, WHITE, 600, a)
            text(cv, TITLE[1], 70, 140, 24, WHITE, 400, a)

    def _study(self, cv, now, shown, step):
        film, event, layers = self.film, self.event, self.event.layers.split()
        frame, heap = film.at(shown), "heap" in event.layers
        camera, vehicles = Camera(frame["camera"]), frame["vehicles"]
        focus = vehicles[self.props[0]][1:4]
        names = event.names or [ui.KIND[film.kinds[p]] for p in self.props]
        colors = dict(zip(self.props, VEHICLE_COLORS if not heap else []))
        cards_for = self.props[:len(names)]     # 名单以外的只画碰撞形状，例如成堆的木箱
        if "grid" in layers:
            ui.height_field(cv, camera, film.origin, film.origin[2] + 0.02)
        if "statics" in layers:
            ui.statics(cv, camera, film, focus)
        if "trail" in layers:
            ui.trail(cv, camera, film, self.props[0], shown, self.zero)
        if "agents" in layers:
            ui.people(cv, camera, frame["agents"])
        for prop in reversed(self.props):
            v = vehicles[prop]
            if heap:
                ui.body(cv, camera, film, prop, v, DIM if int(v[0]) & ui.SLEEPING else VEHICLE_COLORS[list(ui.KIND).index(film.kinds[prop])], 0.8, 1.5)
                continue
            if prop not in cards_for:
                ui.body(cv, camera, film, prop, v, DIM if int(v[0]) & ui.SLEEPING else YELLOW, 0.8, 1.5)
                continue
            ui.body(cv, camera, film, prop, v, colors[prop])
            ui.center(cv, camera, film, prop, v)
            ui.velocity(cv, camera, film, prop, v, film.velocity(prop, self._inside(shown)))
        taken = ui.impacts(cv, camera, self.events, now, heap)
        if not heap:
            for prop, name in zip(self.props, names):
                ui.tag(cv, camera, film, prop, vehicles[prop], name, colors[prop], taken)

        rate = self.clip.rate
        y = ui.heading(cv, event.title, event.explains, "%02d / %d　%s" % (self.index + 1, len(EVENTS), "慢放，底层状态" if rate < 1 else "底层状态"), YELLOW)
        if heap:
            y = ui.heap_card(cv, y, film, vehicles)
        else:
            compact = len(cards_for) > 2
            for prop, name in zip(self.props, names):
                if step % 6 == 0 or prop not in self.motion:
                    t = self._inside(now)
                    self.motion[prop] = (self._speed(prop, t), film.angular_speed(prop, t), float(vehicles[prop][TILT]))
                y = ui.vehicle_card(cv, y, film, prop, vehicles[prop], name, colors[prop], self.motion[prop], compact)
        if "inputs" in layers:
            y = ui.inputs(cv, y, vehicles[self.props[0]])
        graph_h = 170
        rows = max(1, min(5, int((1052 - graph_h - 10 - y - 54) // 25)))
        y = ui.event_log(cv, y, self.events, now, self.t0 - 0.05, rows)
        graph(cv, ui.COLUMN_X, y, ui.COLUMN_W, graph_h, self.curve["title"], self.curve["unit"], self.curve["series"], shown, (self.t0, self.t1),
              self.curve["bounds"], self.curve.get("marks", ()), self.curve.get("fmt", "%.1f"))
        ui.solver_bar(cv, film, now, rate, "静态碰撞盒 2461" if "statics" in layers else "")


def decode(folder, scene, seconds):
    at = scene.t0 + OFFSET[scene.clip.film]
    return subprocess.Popen(["ffmpeg", "-v", "quiet", *DECODE, "-ss", f"{at:.4f}", "-t", f"{seconds:.3f}", "-i", str(Path(folder) / f"{scene.clip.film}.mp4"),
                             "-vf", f"fps={FPS}", "-f", "rawvideo", "-pix_fmt", "bgra", "-"], stdout=subprocess.PIPE, stdin=subprocess.DEVNULL)


def composite(folder, segment):
    """逐帧产出合成好的画面。"""
    scene = Scene(folder, *segment)
    source, size, have, raw = decode(folder, scene, scene.clip.end - scene.clip.start + 0.3), W * H * 4, -1, None
    try:
        for step in range(scene.frames()):
            while have < int(step * scene.clip.rate + 1e-6):
                data = source.stdout.read(size)
                if len(data) < size:
                    break
                raw, have = data, have + 1
            if raw is None:
                raise RuntimeError(f"{scene.clip} 没有解出画面")
            image = np.frombuffer(raw, np.uint8).reshape(H, W, 4).copy()
            image[..., 3] = 255
            scene.draw(canvas(image), step, have)
            yield step, image
    finally:
        source.stdout.close()
        source.terminate()
        source.wait()


def render_segment(folder, segment, work):
    index, study, part, _ = segment
    path = Path(work) / f"{index:02d}{'b' if study else 'a'}{part}.mkv"
    images = (image for _, image in composite(folder, segment))
    return path, encode(path, images, round((segment[3].end - segment[3].start) / segment[3].rate * FPS))


def render_card(name, seconds, work):
    def images():
        image = np.zeros((H, W, 4), np.uint8)
        for step in range(round(seconds * FPS)):
            getattr(cards, name)(canvas(image), step / FPS)
            yield image
    path = Path(work) / f"{name}.mkv"
    return path, encode(path, images(), round(seconds * FPS))


def sound(folder, segment, path, seconds):
    if segment is None:
        source = ["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo"]
        effects = "anull"
    else:
        clip = segment[3]
        at = load(str(folder), clip.film).start(clip.shot) + clip.start + OFFSET[clip.film] + AUDIO_LAG
        source = ["-ss", f"{at:.3f}", "-t", f"{clip.end - clip.start + 0.3:.3f}", "-i", str(Path(folder) / f"{clip.film}.wav")]
        slow = "" if clip.rate == 1 else f",atempo=0.5,atempo={clip.rate / 0.5:g}"
        effects = f"aresample=48000{slow},afade=t=in:d=0.04,afade=t=out:st={seconds - 0.05:.3f}:d=0.05,apad"
    subprocess.run(["ffmpeg", "-y", "-v", "error", *source, "-af", effects, "-t", f"{seconds:.5f}", "-ac", "2", str(path)], check=True, stdin=subprocess.DEVNULL)


def video(folder, out, workers):
    work = Path(out).with_suffix("")
    work.mkdir(parents=True, exist_ok=True)
    plan = segments()
    with ProcessPoolExecutor(workers) as pool:
        opening, howto, closing = (pool.submit(render_card, name, seconds, work) for name, seconds in
                                   (("intro", cards.INTRO_SECONDS), ("howto", cards.HOWTO_SECONDS), ("outro", cards.OUTRO_SECONDS)))
        jobs = [pool.submit(render_segment, folder, s, work) for s in plan]
        done = [job.result() for job in jobs]
        # 片头放在第一个事件的正常速度之后：先看到效果，再讲做法
        order = list(zip(plan, done))
        custom = next(i for i, (segment, _) in enumerate(order) if EVENTS[segment[0]].play[0].film == "models")
        order.insert(custom, (None, howto.result()))
        order.insert(len(EVENTS[0].play), (None, opening.result()))
        order.append((None, closing.result()))
    clock, chapters, videos, sounds = 0.0, [], [], []
    for segment, (path, count) in order:
        seconds, wav = count / FPS, path.with_suffix(".wav")
        sound(folder, segment, wav, seconds)
        if segment is None:
            title = {"intro": "实现原理", "howto": "制作自己的载具"}.get(path.stem, "")
        else:
            title = EVENTS[segment[0]].title if not segment[1] and segment[2] == 0 else ""
        if title:
            chapters.append("%d:%02d %s" % (clock // 60, clock % 60, title))
        clock += seconds
        videos.append(path)
        sounds.append(wav)
    for name, files in (("video", videos), ("audio", sounds)):
        (work / f"{name}.txt").write_text("".join(f"file '{f.resolve()}'\n" for f in files))
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "concat", "-safe", "0", "-i", str(work / "video.txt"), "-f", "concat", "-safe", "0", "-i", str(work / "audio.txt"),
                    "-vf", f"fade=t=out:st={clock - 0.7:.3f}:d=0.7", "-af", "volume=14dB,alimiter=limit=0.9", *MASTER, "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", str(out)], check=True, stdin=subprocess.DEVNULL)
    (work / "chapters.txt").write_text("\n".join(chapters) + "\n", encoding="utf-8")
    print("\n".join(chapters))
    print("总长 %.1f s" % clock)


def stills(folder, out):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    save = lambda image, name: skia.Image.fromarray(image, colorType=skia.kBGRA_8888_ColorType).save(str(out / name), skia.kPNG)
    image = np.zeros((H, W, 4), np.uint8)
    for name, t in (("intro", 18), ("howto", 15), ("outro", 6)):
        getattr(cards, name)(canvas(image), t)
        save(image, f"{name}.png")
    for segment in segments():
        middle = Scene(folder, *segment).frames() * 45 // 100
        for step, image in composite(folder, segment):
            if step == middle:
                save(image, f"{segment[0]:02d}{'b' if segment[1] else 'a'}{segment[2]}.png")
                break


if __name__ == "__main__":
    if len(sys.argv) < 4 or sys.argv[1] not in ("stills", "video"):
        sys.exit(__doc__)
    if sys.argv[1] == "stills":
        stills(sys.argv[2], sys.argv[3])
    else:
        video(sys.argv[2], sys.argv[3], int(sys.argv[4]) if len(sys.argv) > 4 else 2)
