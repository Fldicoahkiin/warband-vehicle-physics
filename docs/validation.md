# 验证标准与数据

怎样算正常，怎样测，测得多少，以及改了某个部分之后该跑哪个测试。

等宽字体的名字是测试：`vphys_harness <名字> config\vphys.ini` 不开游戏运行一项；`internal`、`game_script_test`、`models_test` 是另外三个不开游戏的测试；`selftest`、`keys`、`ram`、`soak`、`custom` 前面注明「实战」的要启动游戏。运行方法见[构建与测试](development.md#测试)。V 开头的编号见[环境核实表](verification.md)。

<a id="顺序"></a>
<a id="通过标准"></a>
## 按顺序验证

移植到新环境，或者改动了物理部分之后，从上往下验证，32 位和 64 位都要做。后一项依赖前一项：车停不稳时，分不清抖动来自碰撞还是地面；车速不能控制时，造不出速度已知的撞击。所以载具互撞虽然最重要，也排在落地和驾驶之后。

编号与自检写进日志的编号一致。

| 编号 | 通过标准 | 怎样测 | 不通过时先查 |
|---|---|---|---|
| M0 加载 | 日志第一行是 `vphys ready: … api 2.0 via bridge` | `abi`；启动游戏看 `vphys.log` | [加载失败对照表](install.md#加载失败对照表) |
| M1 引擎能力 | 版本与位数、Lua、每帧回调、prop 的查找、位置写回、地面与建筑、内置物理这 7 类能力都有实测结论 | [环境核实表](verification.md) | 结论是不是只来自文档 |
| M2 落地 | 停稳后 2 s 内移动不到 2 mm，然后休眠；关闭地形碰撞时下落，打开后停住 | `settle`、`terrain_off` | 悬空或陷地：`shape` 与模型不符。一直不休眠：车轮没有同时着地 |
| M3 驾驶 | 前进超过 3 m/s，能刹停、倒车、转向；行驶中高度标准差小于 5 mm | `drive`、`brake`、`terrain_slope` | 方向相反：`heading` 应为 -1。走不动：`friction` 太大 |
| M4 互撞与翻车 | 碰撞、倾覆、恢复事件都传到脚本；引擎读回的朝向与 DLL 相差小于 0.001；倾覆后踩油门不会动 | `crash`、`rollover`、`native_cart` | 撞不翻：见[调参](risks.md#调参)。朝向不一致：有别的脚本在移动 prop |
| M5 多台与长时间 | 没有状态回退，刚体数量不增长，事件不丢失 | `freeze`、`events`、`soak`；设置 `debug = true` 后每 10 s 一行统计 | `dropped` 增长：脚本没有取完事件。`faults` 增长：见[模拟失稳](risks.md#数值发散) |
| M6 人和马 | 被撞者受伤、倒地、被推开；人和马不影响载具的轨迹 | `agents`；实战 `ram` | [撞到人和马](design.md#人马) |

![被侧面撞翻的马车](images/side-hit.jpg)

![14 辆马车落成一堆](images/pile.jpg)

<a id="性能"></a>
## 性能

测试 `budget`。硬件是 AMD Ryzen 5 5600，16 GB 内存，Windows 11 64 位；MSVC 14.44，Release。数值是每帧（75 Hz）占用的 CPU 时间，越小越好。

| 项目 | 目标 | 64 位 | 32 位 |
|---|---|---|---|
| 16 台全部活动，平均 | ≤ 1000 µs | 207 µs | 274 µs |
| 16 台全部活动，99% 的帧低于 | ≤ 2000 µs | 410 µs | 488 µs |
| 32 台全部活动，平均 | ≤ 2000 µs | 412 µs | 552 µs |
| 32 台全部休眠，30 次测量里最慢的一帧 | ≤ 100 µs | 44 µs | 80 µs |
| 全部休眠，场上有 2400 个静态碰撞盒，平均 | ≤ 60 µs | 20 µs | 21 µs |

重复 25 次，32 位的第一项最高为 351 µs。

<a id="精度"></a>
## 精度与碰撞

| 项目 | 目标 | 64 位 | 32 位 | 测试 |
|---|---|---|---|---|
| 静止时的位置标准差 | ≤ 1 mm | 0 | 0 | `settle` |
| 行驶时的高度标准差 | ≤ 5 mm | 0.12 mm | 0.12 mm | `drive` |
| 从车速开始变化到脚本收到事件 | ≤ 2 帧 | 1 帧 | 1 帧 | `crash` |
| 从多快开始会被侧面撞翻，默认参数的车 | 8～24 m/s 之间 | 10 m/s | 10 m/s | `rollover` |
| 从多快开始会被侧面撞翻，原版马车 | 8～18 m/s 之间 | 10 m/s | 10 m/s | `native_cart` |
| 模拟 30 分钟：状态回退、丢失事件 | 0、0 | 0、0 | 0、0 | `soak` |
| 连续重开 200 场任务 | 没有残留 | 没有残留 | 没有残留 | `soak` |

事件延迟来自冲量的累计时间：接触后累计 3 个物理步（25 ms）再上报，约合两帧，第一帧就是车速开始变化的那一帧。「模拟 30 分钟」由测试程序全速推进，只需约一分钟。

<a id="长时间运行"></a>
## 游戏内长时间运行

实战 `soak`，WSE2 1.1.5.9：在战役野战里放 14 台马车，随机行驶、互撞、撞人和马，玩家反复上下车，连续 30 分钟。通过标准是前两行全为 0。

| 项目 | 64 位 | 32 位 |
|---|---|---|
| 状态回退、无效数值 | 0、0 | 0、0 |
| 丢失事件 | 0 | 0 |
| 碰撞事件，其中撞到人和马 | 9733，7721 | 5900，3611 |
| 倾覆、恢复 | 5、5 | 20、20 |
| 玩家登车 | 119 次 | 108 次 |
| 每帧物理耗时，平均 | 531 µs | 542 µs |
| 每帧物理耗时，最慢的一帧 | 1977 µs | 1774 µs |
| 事件缓冲最多占用（容量 256） | 14 | 14 |
| Lua 内存 | 2.9～5.5 MB，不增长 | 2.9～5.5 MB，不增长 |
| 帧率，平均 | 88 | 86 |

耗时包括碰撞、驾驶和人马检测。

<a id="对照"></a>
## 改了哪里，跑哪个测试

「视频」指[演示视频](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases)里的片段名。

<a id="功能"></a>
### 功能

| 功能 | 实现 | 测试与实测 |
|---|---|---|
| 载具互撞：冲量、转动、侧翻、倒扣 | `src/world.cpp` | `crash`、`rollover`、`native_cart`；视频「侧面撞翻」「腾空翻滚」 |
| 按质量分配碰撞后的速度 | `vphys.ini` 里每种载具的 `mass` | `mass`；[V44](verification.md#v44)；视频「重车撞轻车」「轻车撞重车」 |
| 位置与朝向写回 prop | `vphys_game.lua` 的 `write_back` | 自检「M4 write-back」；[V13](verification.md#v13) |
| 前进、后退、转向、刹车 | [设计 §5.3](design.md#驱动模型) | `drive`、`brake`、`terrain_slope`；自检 M3 |
| 用 W/A/S/D 驾驶，人物站定或坐着 | `vphys_game.lua` 的 `read_keys`、`drive`、`ride` | 实战 `keys`；[V35](verification.md#v35)、[V54](verification.md#v54) |
| 撞到人和马 | DLL 判断，脚本结算 | `agents`；实战 `ram`；[V33](verification.md#v33)、[V38](verification.md#v38)、[V41](verification.md#v41) |
| 碰撞、倾覆、恢复事件 | `VP_EV_COLLISION`、`VP_EV_OVERTURNED`、`VP_EV_RECOVERED` | `crash`、`rollover`、`game_script_test`；[V43](verification.md#v43) |
| 碰撞音效 | `vphys_game.lua` 的 `play` | [V26](verification.md#v26) |
| 倾覆后不能驾驶 | `World::drive` | `rollover`；自检「M4 drive locked」 |
| 自制载具 | `tools/blender_export.py`、`tools/add_vehicles.ps1` | `shapes`、`models_test`、`install_test.ps1`；实战 `custom`；[V55](verification.md#v55)、[V56](verification.md#v56) |

<a id="约束"></a>
### 设计约束

| 约束 | 做法 | 测试与实测 |
|---|---|---|
| 载具状态只由 DLL 决定 | [只在 5 种时刻把位置写入 DLL](design.md#单向写回) | `agents`：有没有人马，载具的轨迹逐位相同 |
| 载具互撞不经过游戏引擎 | [碰撞过滤](design.md#过滤) | `crash`、`terrain_off`、`agents` |
| 物理引擎计算时不调用 Lua | [事件先进缓冲](design.md#事件) | `events`、`internal` |
| 只在单机启动 | 多人任务返回 -4，没有玩家返回 -5 | `abi`、`game_script_test` |
| 结果与帧率无关 | [固定时间步长](design.md#固定步长) | `internal`；[V9](verification.md#v9)、[V10](verification.md#v10)、[V25](verification.md#v25) |
| 三方单位与坐标系 1:1 | [单位与坐标系](design.md#单位) | [V18](verification.md#v18) |
| 两种位数不混用 | CMake、安装脚本、代理 DLL 三处检查 | `abi`；[V28](verification.md#v28) |
| 不外露 Bullet 的符号 | 只导出 `vp_` 开头的函数，只依赖 `KERNEL32.dll` | 查看 `dist` 里 DLL 的导出表与导入表 |
| 接口与参数有版本和范围检查 | [DLL 接口](design.md#abi)、[载具参数](design.md#载具实例) | `abi`、`config`；头文件里的 `static_assert` |
| 地面与建筑来自引擎查询 | [地面与建筑从哪里来](design.md#碰撞几何来源) | `statics`、`edge`、`inside_building`；[V14](verification.md#v14)、[V15](verification.md#v15) |
| 任务结束后不留下任何物体 | [创建与清理](design.md#生命周期) | `soak`、`game_script_test` |
| 不修改 exe，可以完整还原 | [装了哪些文件](install.md#安装内容) | `install_test.ps1`；[V29](verification.md#v29) |

<a id="风险"></a>
### 风险

| 风险 | 对策 | 测试与实测 |
|---|---|---|
| 32 位程序的地址空间 | [内存与位数](risks.md#32-位内存) | [V1](verification.md#v1)；实战 `soak` 的 32 位数据 |
| 很多载具同时活动 | [休眠、冻结与降级顺序](risks.md#多载具) | `budget`、`freeze`；[V22](verification.md#v22)、[V49](verification.md#v49) |
| 车体朝向突然跳变 | [三种成因与对策](risks.md#姿态跳变) | `internal`；自检「M4 write-back」 |
| 高速穿透 | [步长与限速](risks.md#高速穿透) | `statics`：40 m/s 撞 0.5 m 厚的墙 |
| 模拟失稳 | [状态回退与参数](risks.md#数值发散) | `random_ops`、`mass`、`soak` |
| WSE2 更新 | [重新安装；不依赖内存地址](risks.md#wse2-更新) | [V29](verification.md#v29)、[V52](verification.md#v52) |
