# 术语

文档、代码注释和演示视频用同一套词。英文是代码里的名字或通用叫法。

<a id="战团与-wse2"></a>
## 战团与 WSE2

| 用词 | 英文 | 含义 |
|---|---|---|
| 场景物件，简称 prop | scene prop | 摆在战场上的模型，如马车、木桶。只有外观和一个供人马站立、阻挡的碰撞体，不受力 |
| agent | agent | 战场上的一个人或一匹马。骑手和坐骑是两个 agent |
| 任务 | mission | 从进入战场到离开的整个过程，例如一场野战。不是剧情任务（quest） |
| 任务模板 | mission template | 一类任务的定义，名字以 `mst_` 开头，触发器挂在它上面 |
| 触发器 | trigger | 按时间间隔或事件执行的脚本。间隔 0 表示每帧执行 |
| 操作、操作码 | operation, opcode | 脚本调用引擎功能的指令和它的编号，编号表是 `header_operations.py` |
| 模块系统 | Module System | TaleWorlds 发布的模组源码与编译工具 |
| WSE2 | Warband Script Enhancer 2 | 社区重新实现并扩展的战团引擎，自带 Lua |
| BRF | — | 战团的资源包格式，存放网格、材质、碰撞体和动画 |

<a id="加载方式"></a>
## 加载方式

| 用词 | 英文 | 含义 |
|---|---|---|
| 代理 DLL | proxy DLL, DLL proxying | 与原文件同名、代替它被加载，再把调用转给原文件的 DLL |
| 原版 DLL | original DLL | WSE2 自带的 Lua 运行库，改名为 `*_wse2.dll` 保留 |
| 导出转发 | export forwarding | 导出表里的一项直接指向另一个 DLL 的函数，由系统解析，不经过额外代码 |
| 物理引擎 DLL | engine DLL | `vphys_x64.dll` 或 `vphys_x86.dll`，全部物理计算都在里面 |
| 游戏脚本 | game scripts | `lua/` 里的 Lua 文件，在游戏和物理引擎之间传递指令与结果 |

<a id="物理"></a>
## 物理

| 用词 | 英文 | 含义 |
|---|---|---|
| 刚体 | rigid body | 不会变形的物体，只能移动和转动 |
| 刚体动力学 | rigid-body dynamics | 按质量、惯性和受力计算刚体怎样运动、碰撞后怎样反弹 |
| 载具 | vehicle | 交给物理引擎管理的 prop。不一定有轮子，木箱和圆木也算 |
| 物理步 | substep, fixed timestep | 物理引擎一次推进的时间，固定为 1/120 s，与游戏帧率无关 |
| 碰撞形状 | collision shape | 参与碰撞计算的盒和球。一台载具由最多 16 个组成，合起来是一个复合形状（compound shape） |
| 质心 | centre of mass | 质量的平均位置。越高越容易翻 |
| 惯性张量 | inertia tensor | 物体对转动的抗拒程度，由形状和质量算出 |
| 冲量 | impulse | 碰撞瞬间力对时间的累积，单位 N·s，决定碰撞后的速度变化 |
| 高度场 | heightfield | 按固定间距采样的地面高度，物理引擎用它代表地形 |
| 静态碰撞盒 | static box | 不会移动的碰撞盒，代表建筑、围墙和岩石 |
| 休眠 | sleep | 载具静止 1 s 后不再计算，被碰到时恢复 |
| 冻结 | freeze | 载具离玩家（驾驶时离所驾驶的车）超过 120 m 时移出物理世界，回到 100 m 内恢复 |
| 状态回退 | fault | 载具的位置或速度变得无效时，放回上一个有效状态并把速度清零 |
| 注册 | register | 把一个 prop 交给物理引擎管理，它从此成为载具。取消注册后变回普通 prop |
| 写回 | write-back | 把物理引擎算出的位置和朝向设给 prop |

<a id="翻车"></a>
## 翻车

| 用词 | 英文 | 含义 |
|---|---|---|
| 倾角 | tilt | 车体的「上」方向与竖直方向的夹角 |
| 倾覆 | overturned | 倾角超过 65° 并持续 0.35 s。此时驾驶输入失效 |
| 倒扣 | inverted | 倾角超过 135°，四轮朝天 |
| 恢复 | recovered | 倾角回到 40° 以内，驾驶输入重新有效 |
| 扶正 | reset | 玩家按键或脚本调用 `reset`，让载具原地回到正立 |
| 绊倒侧翻 | tripped rollover | 横向滑行的车轮被地面卡住，车身继续向前翻。车辆安全领域的通用分类[\[14\]](references.md#ref-14) |
