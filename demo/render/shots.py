"""演示视频的剪辑清单。

每个事件先按正常速度播放（play），右侧只写事件；再慢放（study），叠加碰撞体、受力与状态。
时间是相对镜头开始的秒数。
"""
from dataclasses import dataclass, field

# 录像时间 = 日志时间 + 偏移。由画面与投影对齐得到，每段录像一个值。
OFFSET = {"field": -128.40, "ram": -473.21, "town": -108.485, "freeze": -124.785, "horse": -105.12, "battle": -122.815, "models": 1.460}
AUDIO_LAG = 0.17


@dataclass
class Clip:
    film: str
    shot: str
    start: float
    end: float
    rate: float = 1.0


@dataclass
class Event:
    title: str
    happens: str                 # 正常速度时右侧的说明：画面里发生了什么
    explains: str                # 慢放时右侧的说明：底层怎么算
    play: list
    study: list
    names: list = field(default_factory=list)   # 载具在卡片里的名字，按录制顺序
    graph: str = ""              # speed、tilt、omega、height、distance、cost
    layers: str = ""             # agents、statics、grid、trail、inputs、heap


def one(film, shot, start, end, rate=1.0):
    return [Clip(film, shot, start, end, rate)]


EVENTS = [
    Event("冲进步兵方阵", "玩家驾驶 450 kg 的马车，以 7.9 m/s 冲进 32 人的方阵，被撞的人倒地受伤。",
          "黄框是每个人的碰撞盒。DLL 判断车碰到了谁，游戏脚本按车速结算伤害。",
          one("battle", "wedge", 4.1, 9.9), one("battle", "wedge", 7.15, 8.45, .25), ["玩家的马车"], "speed", "agents inputs"),
    Event("登车与驾驶", "登上最近的马车，前进、转向、刹车、倒车。",
          "油门、转向和刹车直接变成作用在刚体上的力与力矩，不用射线悬架。",
          one("field", "board", .3, 3.2) + one("field", "drive", .2, 8.2) + one("field", "drive", 9.7, 13.6),
          one("field", "drive", 3.2, 6.2, .5), ["玩家的马车"], "speed", "inputs trail"),
    Event("撞开挡路的车", "驾驶 2400 kg 的囚车，依次撞开小推车和两台马车。",
          "每次撞击都让囚车减速，减多少由双方的质量比决定。",
          one("ram", "plough", 1.5, 6.2), one("ram", "plough", 3.1, 4.75, .25), ["囚车", "小推车", "马车 A", "马车 B"], "speed", "inputs"),
    Event("撞在车尾", "马车撞上另一台马车的尾部，被撞的车原地打转。",
          "冲量的作用线没有穿过被撞车的质心（黄点），一部分变成角速度。",
          one("field", "spin", .2, 3.4), one("field", "spin", .72, 2.0, .25), ["撞来的马车", "被撞的马车"], "omega"),
    Event("侧面撞翻", "马车从侧面撞来，被撞的车侧翻。",
          "车轮横着滑时会卡住地面，质心继续前冲，形成倾覆力矩。倾角超过 65° 并持续 0.35 s 判定倾覆。",
          one("field", "flip", .2, 3.9), one("field", "flip", .8, 2.1, .25), ["撞来的马车", "被撞的马车"], "tilt"),
    Event("腾空翻滚", "撞速提高到 15.5 m/s，被撞的车腾空翻滚。",
          "姿态以完整的旋转矩阵写回游戏，越过 90° 和 180° 都不跳变。",
          one("field", "tumble", .2, 4.4), one("field", "tumble", .48, 1.9, .25), ["撞来的马车", "被撞的马车"], "tilt"),
    Event("重车撞轻车", "2400 kg 的囚车撞上 120 kg 的小推车，小推车被顶着走。",
          "质量比 20 : 1。求解器按质量分配冲量，囚车只损失很小一部分速度。",
          one("field", "big2small", .5, 3.6), one("field", "big2small", .95, 2.0, .25), ["囚车", "小推车"], "speed"),
    Event("轻车撞重车", "反过来，小推车撞上囚车，当场停住。",
          "同样的求解过程，质量比变成 1 : 20，囚车几乎没有位移。",
          one("field", "small2big", .5, 3.5), one("field", "small2big", .95, 2.0, .25), ["小推车", "囚车"], "speed"),
    Event("重车侧撞马车", "囚车侧撞 450 kg 的马车，马车被抛起并翻倒。",
          "马车获得的速度超过囚车剩余的速度；落地后两车再次接触，产生第二次撞击。",
          one("field", "big2mid", .4, 4.2), one("field", "big2mid", .82, 2.0, .25), ["囚车", "马车"], "tilt"),
    Event("驾驶途中被撞翻", "玩家驾驶时被侧面撞翻，自动落到车旁。",
          "收到倾覆事件后，游戏脚本让玩家下车，落点选在翻滚方向的反侧，避免被压住。",
          one("field", "thrown", .4, 3.15), one("field", "thrown", .82, 2.0, .25), ["玩家的马车", "撞来的马车"], "tilt"),
    Event("倾覆锁死与扶正", "翻倒后给满油门也不动；按扶正键，车回到轮子上。",
          "倾覆期间 DLL 忽略驱动输入。扶正时重置位置和朝向并清零速度，倾角回到 40° 以内即解锁。",
          one("field", "locked", .0, 2.9) + one("field", "righted", .1, 2.3), one("field", "locked", .3, 2.3, 1) + one("field", "righted", .2, 1.4, .4), ["玩家的马车"], "tilt", "inputs"),
    Event("囚车冲阵", "玩家站在囚车顶上，驾车压向步兵方阵。",
          "4.6 m/s 的低速撞击：人被推开，多数不掉血。伤害随车速增加。",
          one("battle", "wedge_side", 4.9, 9.75), one("battle", "wedge_side", 8.2, 9.5, .25), ["玩家的囚车"], "speed", "agents inputs"),
    Event("迎面撞上骑兵", "马车与冲锋的战马正面相撞，战马受伤，骑手停下。",
          "接近速度 17.5 m/s，其中车贡献 9.3 m/s。只按车的部分结算伤害。",
          one("ram", "cavalry", .35, 3.35), one("ram", "cavalry", .95, 2.0, .25), ["马车"], "speed", "agents"),
    Event("停下的车挡住战马", "战马冲向一辆停稳的车，被车身挡住。",
          "引擎里 prop 的碰撞体跟着位置和朝向一起更新，所以能挡住人和马。车没有动，双方无伤。",
          one("horse", "blocked", 2.3, 5.6), one("horse", "blocked", 2.9, 4.6, .4), ["马车"], "speed", "agents"),
    Event("撞上石墙", "马车以 9.9 m/s 撞上城里的石墙，被弹回。",
          "绿框是进入战斗时采样建筑得到的静态碰撞盒，这座城共 2461 个，用时 0.32 s。",
          one("town", "wall", .05, 3.5), one("town", "wall", .72, 1.75, .25), ["马车"], "speed", "statics"),
    Event("落地与休眠", "马车从 2.5 m 高处倾斜落下，很快停稳。",
          "蓝色网格是开局采样得到的地面，每格 1 m。静止 1 s 后刚体休眠，不再占用求解时间。",
          one("field", "drop", .02, 3.6), one("field", "drop", .5, 1.5, .25) + one("field", "drop", 2.0, 4.2, 1), ["马车"], "height", "grid"),
    Event("远处冻结", "马车满油门驶离玩家，超过 120 m 后停在原地。",
          "超出冻结半径，刚体移出物理世界。玩家回到 100 m 以内再恢复，两个半径错开以免反复切换。",
          one("freeze", "freeze", .06, 3.4), one("freeze", "freeze", 1.1, 2.5, .4), ["马车"], "distance", "inputs"),
    Event("十四台车同时落下", "三种车混在一起落下、挤压、堆叠。",
          "所有车在同一个物理世界里，任意两台之间都有碰撞响应。灰色表示已经休眠。",
          one("field", "heap", .0, 7.4), one("field", "heap", .75, 2.0, .25) + one("field", "heap", 12.4, 14.6, 1), [], "cost", "heap"),
    Event("七台自制载具", "模型、贴图和碰撞形状都在 Blender 里做好，一次导出。",
          "彩色线框是物理引擎使用的碰撞形状，只有盒和球，每台最多 16 个。",
          one("models", "lineup", .3, 8.6), one("models", "lineup", .3, 8.6), ["货车", "楔形车", "撞槌车", "瞭望塔车"], "cost"),
    Event("坐在车凳上驾驶", "走到车旁按 V 上车。人坐在车凳上，W/A/S/D 控制车。",
          "座位是模型里的一个标记，每帧把人放到那里，并设为坐姿动作。",
          one("models", "seat", .3, 3.2) + one("models", "ride", .2, 10.5), one("models", "ride", 3.6, 6.6, .5), ["玩家的货车"], "speed", "inputs"),
    Event("车斗载货", "五个木箱放进车斗，加速、急转、刹车，一个都没掉。",
          "车斗是底板加四面挡板，中间留空。箱子和车斗之间每一步都在计算碰撞。",
          one("models", "cargo", .1, 9.4), one("models", "cargo", 3.6, 5.6, .4), ["货车"], "speed"),
    Event("载货的车被撞翻", "撞槌车从侧面撞上货车，车翻倒，木箱洒了一地。",
          "撞槌高 1.15 m，高于货车的质心 0.70 m，冲量把车掀翻。",
          one("models", "spill", .3, 5.0), one("models", "spill", .75, 2.3, .25), ["撞槌车", "货车"], "tilt"),
    Event("质心高低的差别", "两台货车以相同速度撞上同样 500 kg 的平板车和塔车。平板车不翘，塔车倒下。",
          "平板车的质心高 0.35 m，塔车 2.70 m。质心越高、轮距越窄，越容易翻。",
          one("models", "height", .3, 4.6), one("models", "height", .9, 2.9, .3), ["平板车", "瞭望塔车"], "tilt"),
    Event("被楔形车头铲起", "同一台平板车，这次被楔形车撞上，整台被铲了起来。",
          "车头是一个倾斜 24° 的碰撞盒，把水平的冲量变成向上的。",
          one("models", "scoop", .3, 4.4), one("models", "scoop", .8, 2.3, .25), ["楔形车", "平板车"], "tilt"),
    Event("撞在一端", "同样是撞槌车撞货车，撞在车尾，货车原地打转，没有翻。",
          "撞击点离质心越远，冲量越多变成转动，越少变成翻倒。",
          one("models", "spinout", .3, 4.4), one("models", "spinout", .8, 2.4, .25), ["撞槌车", "货车"], "omega"),
    Event("撞散木箱", "货车冲进十个木箱堆成的墙。",
          "每个木箱都是独立的刚体，40 kg，互相之间也会碰撞。灰色表示已经休眠。",
          one("models", "pile", .2, 5.0), one("models", "pile", 1.0, 2.6, .25), ["货车"], "speed"),
    Event("滚动的圆木", "货车把圆木撞得滚动起来，撞进前面的木箱堆。",
          "圆木由八个排成一列的球组成，所以能滚动；用盒就只会滑动。",
          one("models", "roll", .2, 5.0), one("models", "roll", .7, 2.7, .3), ["圆木", "货车"], "omega"),
]
