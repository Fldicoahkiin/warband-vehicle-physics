# 能力与证据

每项能力在哪里实现，怎样重新验证。

「证据」一栏里，等宽字体的单词是不开游戏的物理测试 `vphys_harness <场景> config\vphys.ini` 的场景；`internal` 是内部数据结构的测试，`game_script_test` 是游戏脚本的测试，运行方法见[构建与测试](development.md#测试)；V 开头的编号见[环境核实表](verification.md)；视频指[演示视频](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases)里的片段名。

<a id="功能"></a>
## 功能

| 能力 | 实现 | 证据 |
|---|---|---|
| 载具互撞：冲量、转动、侧翻、倒扣 | `src/world.cpp` | `crash`、`rollover`、`native_cart`；视频「侧面撞翻」「腾空翻滚」 |
| 按质量分配碰撞后的速度 | `vphys.ini` 里每种载具的 `mass` | `mass`；[V44](verification.md#v44)；视频「重车撞轻车」「轻车撞重车」 |
| 双方的位置与朝向写回 prop | `vphys_game.lua` 的 `write_back` | 自检「M4 write-back」，误差 0；[V13](verification.md#v13) |
| 前进、后退、转向、刹车 | [设计 §5.3](design.md#驱动模型) | `drive`、`brake`、`terrain_slope`；自检 M3 |
| 用 W/A/S/D 驾驶，人物站定或坐着 | `vphys_game.lua` 的 `read_keys`、`drive`、`ride` | 实战测试 `keys`；[V35](verification.md#v35)、[V54](verification.md#v54) |
| 撞到人和马 | DLL 判断，脚本结算 | `agents`；[V33](verification.md#v33)、[V38](verification.md#v38)、[V41](verification.md#v41) |
| 碰撞、倾覆、恢复事件 | `VP_EV_COLLISION`、`VP_EV_OVERTURNED`、`VP_EV_RECOVERED` | `crash`、`rollover`、`game_script_test`；[V43](verification.md#v43) |
| 碰撞音效 | `vphys_game.lua` 的 `play` | [V26](verification.md#v26) |
| 倾覆后不能驾驶 | `World::drive` | `rollover`；自检「M4 drive locked」 |
| 自制载具 | `tools/blender_export.py`、`tools/add_vehicles.ps1` | `shapes`、`models_test`；实战测试 `custom`；[V55](verification.md#v55)、[V56](verification.md#v56) |

<a id="约束"></a>
## 约束

| 约束 | 做法 | 证据 |
|---|---|---|
| 引擎能力先实测再使用 | 每项写明验证方法与替代路径，没有核实的标【待核实】 | [环境核实表](verification.md) |
| 载具状态只由 DLL 决定 | 位置和朝向只在 5 种时刻写入 DLL | [设计 §5.1](design.md#单向写回)、[§4.4](design.md#人马)；`agents` |
| 不依赖 prop 之间的碰撞回调 | 载具互撞全部在 DLL 里计算 | [设计 §4.3](design.md#过滤)；`crash` |
| 不从物理引擎内部调用 Lua | 事件先进缓冲，推进结束后由 Lua 取走 | [设计 §6](design.md#事件)；`events` |
| 只在单机启动 | 多人任务返回 -4，没有玩家返回 -5 | `abi`、`game_script_test` |
| 单位与坐标系明确 | 三方 1:1，右手系，+Z 朝上 | [设计 §2](design.md#单位)；[V18](verification.md#v18) |
| 两种位数分别编译，不混用 | CMake、安装脚本、代理 DLL 三处检查 | [构建](development.md#构建)；[V28](verification.md#v28) |
| 静态链接 Bullet，不外露符号 | 只导出 `vp_` 开头的函数，只依赖 `KERNEL32.dll` | 查看 `dist` 里 DLL 的导出表与导入表 |
| 不修改 exe | 只放置 DLL 与脚本，给载具 prop 加标志，卸载时还原 | [装了哪些文件](install.md#安装内容)；安装测试 `install_test.ps1`；[V29](verification.md#v29) |

<a id="规格"></a>
## 技术规格

| 内容 | 位置 | 证据 |
|---|---|---|
| 固定时间步长；暂停、切换任务、慢动作、失去焦点 | [设计 §3](design.md#固定步长) | `internal`；[V9](verification.md#v9)、[V10](verification.md#v10)、[V25](verification.md#v25) |
| 地面与建筑的来源，三种方案对比 | [设计 §4.2](design.md#碰撞几何来源) | `statics`、`edge`、`inside_building`；[V14](verification.md#v14)、[V15](verification.md#v15) |
| 载具参数、形状与质心 | `vphys.h` 的 `vp_vehicle_desc`；[设计 §4.1](design.md#载具实例) | `config`、`shapes` |
| 碰撞过滤 | [设计 §4.3](design.md#过滤) | `terrain_off`、`agents` |
| 事件缓冲的容量、淘汰与取出 | [设计 §6](design.md#事件) | `events`、`internal` |
| DLL 接口 | `vphys.h`；[设计 §7](design.md#abi) | `abi`；头文件里的 `static_assert` |
| 状态检查与回退 | [设计 §7](design.md#状态回退) | `abi`、`internal`、`random_ops` |
| 参数起始值与调法 | `config/vphys.ini`；[调参](risks.md#调参) | `config` |
| 为什么选 Bullet、为什么不用引擎自带的物理 | [设计 §1](design.md#架构) | [V17](verification.md#v17) |
| 两种 Lua 调用方式 | `bridge/lua_bridge.cpp`（使用中）、`lua/vphys_ffi.lua`（备选） | [V3](verification.md#v3)、[V6](verification.md#v6) |
| 创建与清理 | [设计 §6.2](design.md#生命周期) | `soak`、`game_script_test` |
| 性能与长时间运行 | [里程碑与验收数值](milestones.md) | `budget`、`soak`；实战测试 `soak` |

<a id="风险"></a>
## 风险

| 风险 | 规避与参数 | 证据 |
|---|---|---|
| 32 位地址空间；不假设 LAA；位数匹配 | [内存与位数](risks.md#32-位内存) | [V1](verification.md#v1)；`abi`；32 位 30 分钟[长时间运行](milestones.md#长时间运行) |
| 多载具的 CPU 开销：休眠、冻结、降频、简化碰撞形状 | [很多载具同时活动](risks.md#多载具) | `budget`、`freeze`；[性能](milestones.md#性能)；[V22](verification.md#v22)、[V49](verification.md#v49) |
| 朝向跳变：四元数双覆盖、欧拉角回绕、引擎动画干预 | [车体朝向突然跳变](risks.md#姿态跳变) | `internal`；自检「M4 write-back」；[V13](verification.md#v13) |
| 高速穿透 | [高速穿透](risks.md#高速穿透) | `statics`：40 m/s 撞 0.5 m 厚的墙；[V49](verification.md#v49) |
| 数值发散 | [模拟失稳](risks.md#数值发散) | `random_ops`、`mass`、`soak`；长时间运行回退 0 次 |
| 内存偏移随版本漂移 | 不使用偏移；[备用方案](design.md#备用写回方案)要求版本表、机器码核对与降级 | [V29](verification.md#v29)、[V52](verification.md#v52)、[V60](verification.md#v60) |

<a id="验收"></a>
## 量化验收

目标与实测都在[里程碑与验收数值](milestones.md#性能)，由发布的 DLL 测得，两种位数全部达标：

| 指标 | 怎样重测 |
|---|---|
| 每帧 CPU 时间 | `budget` |
| 静止抖动、行驶高度波动 | `settle`、`drive` |
| 事件延迟 | `crash` |
| 撞翻的速度 | `rollover`、`native_cart` |
| 30 分钟无 NaN、刚体数与事件缓冲稳定 | `soak`；游戏内实战测试 `soak` |

引擎能力的核实结果见[环境核实表](verification.md)，目前没有待核实的项目。
