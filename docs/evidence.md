# 能力与证据

每项能力在哪里实现、怎样重新验证。没有实测过的只有 [待核实清单](verification.md#待核实) 里的几项，方案不依赖它们。

证据一栏的 `场景名` 指不开游戏的测试 `vphys_harness <场景> config\vphys.ini`，`internal` 与 `game_script_test` 是另外两个测试程序，V 编号见 [核实表](verification.md#已核实)。

<a id="纪律"></a>
## 约束

| 约束 | 做法 | 证据 |
|---|---|---|
| 引擎能力先核实再使用 | 53 项已核实，每项写验证方法与替代路径；未核实的标【待核实】 | [核实表](verification.md) |
| 载具状态只由 DLL 决定，游戏到 DLL 不逐帧同步 | 位置和朝向只在 `vp_seed.reason` 的 5 种事件点写入；人马位置是输入，单独说明理由与防冲突机制 | [设计 §5.1](design.md#单向写回)、[§4.4](design.md#人马)；`agents` |
| 不依赖 prop 之间的碰撞回调 | 载具互撞全部在 DLL 内求解 | [设计 §4.3](design.md#过滤)；`crash` |
| 不从物理回调里调用 Lua | 接触只写入 DLL 的环形缓冲，`vp_step` 返回后由 Lua 取走 | [设计 §6](design.md#事件)；`events` |
| 只在单机启动 | 多人、未确认、没有玩家实体分别返回 -4、-4、-5 | `abi`、`game_script_test` |
| 单位与坐标系明确 | 三方 1:1，右手系，+Z 上 | [设计 §2](design.md#单位)；V18 |
| 两种位数分别编译，不跨位数加载 | 两套预设，CMake、安装脚本、代理 DLL 三处校验 | [README 构建](development.md#构建)；V28 |
| 静态链接 Bullet，不外露符号 | 两个 DLL 各 26 个导出，全部以 `vp_` 开头，只导入 `KERNEL32.dll` | 读 `dist` 里的导出表与导入表 |
| 不修改 exe | 安装脚本只放置 DLL、脚本，并给载具 prop 加标志；卸载还原 | [README 安装了什么](install.md#安装内容)；V29 |

<a id="功能"></a>
## 功能

| 能力 | 实现 | 证据 |
|---|---|---|
| P0 冲量、角速度、侧翻、倒扣 | `src/world.cpp` | `crash`、`rollover`、`native_cart`；[演示视频](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases)「侧面撞翻」「腾空翻滚」 |
| P0 大小车互撞按质量分配速度 | `config/vphys.ini` 每种载具的 `mass`；自带囚车 2400 kg、马车 450 kg、小推车 120 kg | `mass`；V44；演示视频「重车撞轻车」「轻车撞重车」 |
| P0 双方速度与姿态写回 prop | `lua/vphys_game.lua` 的 `write_back` | 游戏内自检「M4 write-back」，误差 0；V13 |
| P1 前进、后退、转向、刹车，不用射线悬架 | [设计 §5.3](design.md#驱动模型) | `drive`、`brake`、`terrain_slope`；游戏内自检 M3 |
| P2 人物站上车面 | 游戏脚本 `drive`、`ride` | V21、V35 |
| P2 人马撞击载具 | DLL 判定，游戏脚本结算 | `agents`；V32、V33、V38、V41 |
| 事件：碰撞、倾覆、恢复 | `VP_EV_COLLISION`、`VP_EV_OVERTURNED`、`VP_EV_RECOVERED` | `crash`、`rollover`、`game_script_test`；V43 |
| Lua 播放音效 | 游戏脚本 `play` | V26 |
| 倾覆后锁死驱动 | `World::drive` 直接返回 | `rollover`；游戏内自检「M4 drive locked」 |

<a id="规格"></a>
## 技术规格

| 内容 | 位置 | 证据 |
|---|---|---|
| 固定步长、物理步上限、dt 钳制；暂停、切换、倍速、失焦 | [设计 §3](design.md#固定步长) | `internal`；V9、V10、V25 |
| 地形与建筑来源的方案对比 | [设计 §4.2](design.md#碰撞几何来源) | `statics`、`edge`、`inside_building`；V14、V15 |
| 载具结构体与质心偏移 | `include/vphys.h` 的 `vp_vehicle_desc`；[设计 §4.1](design.md#载具实例) | `config` |
| 过滤组、掩码、是否相交与是否产生冲量 | [设计 §4.3](design.md#过滤) | `terrain_off`、`agents` |
| 事件队列的容量、溢出、拉取 | [设计 §6](design.md#事件) | `events`、`internal` |
| ABI | `include/vphys.h`；[设计 §7](design.md#abi) | `abi`；头文件里的 `static_assert` |
| 数值稳健性在 DLL 内 | [设计 §7](design.md#abi) | `abi`、`internal`、`random_ops` |
| 参数起始值与调参方法 | `config/vphys.ini`；[风险与调参](risks.md#调参) | `config` |

<a id="交付"></a>
## 文档索引

| 内容 | 位置 |
|---|---|
| 双位数构建、加载失败对照 | [README](../README.md) |
| 发放、发布包、资源清理 | [发放与维护](distribution.md) |
| 两条 Lua 调用路径 | 代理 DLL `bridge/lua_bridge.cpp`（在用，标准 Lua 5.1 的 C API 也适用）；`lua/vphys_ffi.lua`（备选，供能用 `ffi` 的 Lua 环境） |
| Bullet 选型、不复用内置物理的理由 | [设计 §1](design.md#架构) |
| 关键伪代码 | DLL 层：[设计 §3](design.md#固定步长)、[§5](design.md#同步与写回)、[§6](design.md#事件)；Lua 层：[§6.1](design.md#lua-伪代码) |
| Bullet 3.x 使用注意 | [设计 §8](design.md#bullet-使用注意)。`btClock` 在 3.25 中仍然存在，与常见说法不同，见 V20 |
| 风险清单 | [风险](risks.md) |
| M0～M5 的顺序、依赖、通过标准与排查 | [里程碑](milestones.md) |
| 量化验收与硬件假设 | [验收数值](milestones.md#验收数值) |
