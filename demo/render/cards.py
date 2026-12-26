"""片头的原理说明与片尾。"""
import skia

from draw import *

STEPS = [
    ("游戏照常启动", "WSE2 会从游戏目录加载自己的 Lua 运行库 lua5164.dll。"),
    ("同名的转发 DLL 顶替它", "原件改名保留，函数调用照样转给原件。这种做法叫代理 DLL（DLL proxying）。"),
    ("多登记一个 Lua 模块", "WSE2 的 Lua 沙箱不允许加载 DLL，转发 DLL 替它加载物理引擎，并登记为模块 vphys。"),
    ("每帧来回一次", "Lua 下发油门和转向，引擎按 1/120 s 求解，Lua 再把位置和朝向写回场景里的车。"),
]
INTRO_SECONDS, OUTRO_SECONDS = 19.0, 7.0
FACTS = [
    ("运行环境", "WSE2 1.1.5.9、1.1.5.8（64 位、32 位）与 1.1.1.8（32 位），自检 14 / 14"),
    ("性能", "16 台车全部活动时每帧 207 µs（64 位），静止后自动休眠"),
    ("长时间运行", "两种位数各 31 分钟，数值异常 0，丢失事件 0"),
    ("代码", "C++17、Bullet 3.25、LuaJIT，MIT 许可，含全部测试脚本"),
]


def ease(t, start, length=0.5):
    x = max(0.0, min(1.0, (t - start) / length))
    return 1 - (1 - x) ** 3


def node(cv, x, y, w, h, title, note, rgb, alpha, dashed=False):
    rect = skia.Rect.MakeXYWH(x, y, w, h)
    cv.drawRoundRect(rect, 12, 12, fill((22, 30, 41), 0.95 * alpha))
    edge = stroke(rgb, 2.2, alpha)
    if dashed:
        edge.setPathEffect(skia.DashPathEffect.Make([9, 7], 0))
    cv.drawRoundRect(rect, 12, 12, edge)
    text(cv, title, x + w / 2, y + h / 2 - 5, 25, WHITE, 600, alpha, "c", "Menlo" if title.endswith((".dll", ".exe")) else "PingFang SC")
    text(cv, note, x + w / 2, y + h / 2 + 27, 20, rgb, 400, alpha, "c")


def link(cv, x0, y0, x1, y1, label, alpha, label_x, label_y, align="l"):
    arrow(cv, ((x0, y0), (x1, y1)), GREY, alpha, 3)
    text(cv, label, label_x, label_y, 19, GREY, 400, alpha, align)


def intro(cv, t):
    cv.clear(color((13, 18, 26)))
    text(cv, "物理引擎怎么装进战团", 110, 142, 56, WHITE, 600, ease(t, 0))
    text(cv, "代理 DLL，不是进程注入；不修改 exe，不读写游戏内存", 112, 196, 28, ORANGE, 500, ease(t, 0.4))
    starts = [1.4, 4.4, 8.4, 12.4]
    for i, ((title, body), start) in enumerate(zip(STEPS, starts)):
        a, y = ease(t, start), 300 + 176 * i
        current = i == len(STEPS) - 1 or t < starts[i + 1]
        shade = a * (1 if current else 0.62)
        text(cv, str(i + 1), 112, y + 4, 40, ORANGE, 600, shade)
        text(cv, title, 170, y, 31, WHITE, 600, shade)
        for k, row in enumerate(wrap(body, 23, 600)):
            text(cv, row, 170, y + 42 + 34 * k, 23, (208, 216, 226), 400, shade)
    left, wide = 920, 420
    a1, a2, a3, a4 = (ease(t, s) for s in starts)
    node(cv, left, 270, wide, 96, "mb_warband_wse2_x64.exe", "WSE2，原样不动", GREY, a1)
    node(cv, left, 470, wide, 96, "lua5164.dll", "代理 DLL，同名替换" if a2 > 0.05 else "WSE2 自带", ORANGE if a2 > 0.05 else GREY, a1)
    link(cv, left + 210, 370, left + 210, 455, "启动时加载", a1, left + 228, 422)
    node(cv, 1460, 470, 350, 96, "lua5164_wse2.dll", "WSE2 原件，只改了名", GREY, a2, True)
    link(cv, left + wide + 6, 518, 1444, 518, "转发", a2, 1396, 500, "c")
    node(cv, left, 670, wide, 96, "vphys_x64.dll", "本工程：Bullet 3.25 刚体世界", CYAN, a3)
    link(cv, left + 210, 570, left + 210, 655, "加载，登记模块 vphys", a3, left + 228, 622)
    node(cv, left, 870, wide, 96, "Lua 游戏脚本", "vphys_game.lua", GREEN, a4)
    node(cv, 1460, 870, 350, 96, "场景里的车", "prop，只负责显示", PINK, a4)
    link(cv, left + 150, 866, left + 150, 782, "油门、转向", a4, left + 134, 830, "r")
    link(cv, left + 270, 770, left + 270, 855, "位置和朝向、事件", a4, left + 288, 822)
    link(cv, left + wide + 6, 918, 1444, 918, "写回", a4, 1396, 900, "c")
    text(cv, "32 位程序同理，文件名是 lua51.dll 与 vphys_x86.dll", 1810, 1030, 20, DIM, 400, a4, "r")


def outro(cv, t):
    cv.clear(color((13, 18, 26)))
    text(cv, "战团载具物理", 200, 236, 60, WHITE, 600, ease(t, 0))
    for i, (name, value) in enumerate(FACTS):
        a, y = ease(t, 0.3 + 0.2 * i), 370 + 110 * i
        text(cv, name, 200, y, 30, ORANGE, 600, a)
        text(cv, value, 400, y, 30, (236, 240, 245), 400, a)
