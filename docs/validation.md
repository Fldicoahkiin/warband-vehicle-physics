# 验证标准与数据

怎样算正常，怎样测，测得多少，以及改了某个部分之后该跑哪个测试。

等宽字体的名字是测试。不开游戏的用 `vphys_harness <名字> config\vphys.ini` 运行一项；注明「实战」的要启动游戏。运行方法见[构建与测试](development.md#测试)。

<a id="顺序"></a>
<a id="通过标准"></a>
## 按顺序验证

移植到新环境，或者改动了物理部分之后，从上往下验证，32 位和 64 位都要做。后一项依赖前一项：车停不稳时，分不清抖动来自碰撞还是地面；车速不能控制时，造不出速度已知的撞击。

| 部分 | 通过标准 | 怎样测 | 不通过时先查 |
|---|---|---|---|
| 加载 | 日志第一行是 `vphys ready: … api 2.0 via bridge` | `abi`；启动游戏看 `vphys.log` | [加载失败对照表](install.md#加载失败对照表) |
| 落地 | 停稳后 2 s 内移动不到 2 mm，然后休眠；关闭地形碰撞时下落，打开后停住 | `settle`、`terrain_off` | 悬空或陷地：`shape` 与模型不符。一直不休眠：车轮没有同时着地 |
| 驾驶 | 前进超过 3 m/s，能刹停、倒车、转向；行驶中高度标准差小于 5 mm | `drive`、`brake`、`terrain_slope` | 方向相反：`heading` 应为 -1。走不动：`friction` 太大 |
| 互撞与翻车 | 碰撞、倾覆、恢复事件都传到脚本；引擎读回的朝向与 DLL 相差小于 0.001；倾覆后踩油门不会动 | `crash`、`rollover`、`native_cart` | 撞不翻：见[调参](risks.md#调参)。朝向不一致：有别的脚本在移动 prop |
| 多台与长时间 | 没有状态回退，刚体数量不增长，事件不丢失 | `freeze`、`events`、`soak`；设置 `debug = true` 后每 10 s 一行统计 | `dropped` 增长：脚本没有取完事件。`faults` 增长：见[模拟失稳](risks.md#数值发散) |
| 人和马 | 被撞者受伤、倒地、被推开；人和马不影响载具的轨迹 | `agents`；实战 `ram` | [撞到人和马](design.md#人马) |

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

| 改了 | 不开游戏 | 要启动游戏 |
|---|---|---|
| `src/world.cpp` 的碰撞、倾覆、质量 | `crash`、`rollover`、`native_cart`、`mass`、`statics`、`support`、`shapes` | `selftest` |
| `src/world.cpp` 的驾驶 | `drive`、`brake`、`terrain_slope` | `selftest`、`keys` |
| `src/world.cpp` 的地形与放置 | `settle`、`terrain_off`、`edge`、`inside_building`、`random_ops` | `selftest -Battle streets` |
| `src/world.cpp` 的人马检测 | `agents` | `ram` |
| 冻结、事件、`src/pose.cpp` | `freeze`、`events`、`internal` | `selftest` |
| `src/config.cpp`、`config/*.ini` | `config`、`models_test` | `models` |
| `include/vphys.h`、`src/api.cpp`、`bridge/` | `abi`、`game_script_test` | `smoke.ps1` |
| `lua/` | `game_script_test` | `selftest`、`keys` |
| `tools/`、`examples/vehicles/` | `models_test`、`install_test.ps1` | `custom` |
| 可能影响耗时或长时间运行的改动 | `budget`、`soak` | `soak` |
