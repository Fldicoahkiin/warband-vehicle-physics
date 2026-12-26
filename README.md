<picture>
  <source media="(max-width: 640px) and (prefers-color-scheme: dark)" srcset="docs/assets/hero-zh-dark-narrow.svg">
  <source media="(max-width: 640px)" srcset="docs/assets/hero-zh-light-narrow.svg">
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-zh-dark.svg">
  <img alt="vphys：战团 WSE2 载具刚体物理。两台线框马车相撞，其中一台被撞翻" src="docs/assets/hero-zh-light.svg" width="100%">
</picture>

**中文** · [English](README.en.md) · [演示视频](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases) · [给 AI 的说明](AGENTS.md)

让《骑马与砍杀：战团》WSE2 里的马车变成真正的刚体：能驾驶、互撞、侧翻、堆叠，也会撞倒人马。物理由独立的 C++ DLL（Bullet 3.25）计算，Lua 把结果写回游戏。只支持单机。

WSE2 的 Lua 不能加载 DLL。这个仓库用不到一百行代码解决了这件事，做法可以搬到任何 C++ 库上，见 [照着做一个自己的扩展](#自己的扩展)。

![侧面撞击：先是正常速度，再慢放并标出碰撞体、冲量和倾角](docs/assets/tumble.webp)

上面是[演示视频](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases)的一段。完整版 3 分 20 秒，18 个事件，每个先按正常速度放一遍，再慢放并标出碰撞体、质心、速度、冲量、倾角和求解器状态。

<a id="快速开始"></a>
## 快速开始

1. 下载本仓库，先在游戏里装好 [WSE2](https://github.com/Ruslan-700/WSE2-Releases/releases)。
2. 把战团的游戏文件夹拖到 `install.cmd` 上。
3. 启动 `mb_warband_wse2_x64.exe`，进入「自定义战斗 → 战场模式 → 开始」。玩家前方会出现四辆车。

| 按键（小键盘） | 作用 |
|---|---|
| `+` | 登上最近的车，再按一次下车 |
| `8` `2` `4` `6` | 前进、后退、左转、右转 |
| `5` | 刹车 |
| `0` | 翻倒后扶正 |

四辆车分别是一辆囚车（2400 kg，慢，能顶开别的车）、两辆马车（450 kg，最快，约 8 m/s）和一辆小推车（120 kg，转弯最小）。车速超过 3 m/s 撞到敌人时，对方倒地并受伤。

其他模组用命令行安装，`-Module` 填模组文件夹名。加 `-Uninstall` 完整还原：

```powershell
.\tools\install.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native
```

没有生效时，看 `Modules\<模组>\lua\vphys.log` 的第一行，对照 [安装与排错](docs/install.md#加载失败对照表)。

已在 WSE2 1.1.5.9、1.1.5.8 的 64 位和 32 位程序，以及 1.1.1.8（32 位）上实际运行；在 Prophesy of Pendor 和 Viking Conquest 里也跑过。

<a id="技术原理"></a>
## 技术原理

<a id="是不是注入"></a>
### 是 DLL 注入吗

不是，是**代理 DLL**（DLL proxying，也叫转发 DLL）。WSE2 启动时本来就会加载自己的 Lua 运行库 `lua5164.dll`，我们放一个同名 DLL 顶替它，把调用转给改名后的原件，顺带多登记一个 Lua 模块。

<picture>
  <source media="(max-width: 640px) and (prefers-color-scheme: dark)" srcset="docs/assets/flow-zh-dark-narrow.svg">
  <source media="(max-width: 640px)" srcset="docs/assets/flow-zh-light-narrow.svg">
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/flow-zh-dark.svg">
  <img alt="加载过程：exe 按导入表加载 lua5164.dll，它把调用转发给改名后的原件，并加载物理引擎 vphys_x64.dll；Lua 游戏脚本下发油门和转向，取回车的位置、朝向和碰撞等事件，再写回场景里的车" src="docs/assets/flow-zh-light.svg" width="100%">
</picture>

| | 进程注入 | 内存补丁 | 代理 DLL（本工程） |
|---|---|---|---|
| 谁加载 DLL | 外部程序塞进运行中的进程 | 通常先注入 | Windows 按 exe 的导入表加载 |
| 改 exe 或游戏内存 | 改 | 改 | 不改 |
| 依赖函数地址 | 看做法 | 是，换版本就失效 | 否，只用 Lua 的公开 C API |
| 还原 | 退出进程 | 退出进程 | 删掉代理，原件改回原名 |

<a id="加载过程"></a>
### 加载过程

1. **转发不花代价。** 代理 DLL 的导出表直接指向原件，例如 `lua_pushnumber=lua5164_wse2.lua_pushnumber`。系统加载器会解析它，中间没有额外函数。
2. **只替换一个函数。** `luaL_openlibs` 先照常打开标准库，再在 `package.preload` 里登记 `vphys`。这时脚本还没开始执行。
3. **用到才加载引擎。** WSE2 执行 `Modules\<模组>\lua\main.lua`，它第一次 `require("vphys")` 时，代理 DLL 加载 `vphys_x64.dll` 并核对接口版本。
4. **沙箱其余限制不变。** 脚本只多出 `vphys` 一个固定的模块，仍然不能加载任意 DLL。

非用代理 DLL 不可，是因为 WSE2 关掉了 `ffi`、`package.loadlib` 和 C 模块加载器，逐项验证见 [核实表 V3～V6](docs/verification.md#已核实)。

<a id="数据流"></a>
### 每帧发生什么

```
任务开始   采样地形与建筑 ──▶ 地面网格和固定碰撞盒 ──▶ 注册载具，从场景物件（prop）读一次位置和朝向

每一帧     按键 ─▶ control()   油门、转向、刹车
           step(dt)            按 1/120 s 走 0～8 个物理步：驱动 → 碰撞 → 倾覆判定 → 插值
           state()  ─▶ prop    写回位置和朝向
           agents() ─▶ DLL     附近人马的位置，判断是否被撞
           poll()   ─▶ Lua     碰撞、倾覆等事件：音效、扬尘、伤害
```

| 设计决定 | 原因 |
|---|---|
| 位置和朝向只由 DLL 决定，每帧单向写回 | 两边都能写就会互相覆盖。[设计 §5.1](docs/design.md#单向写回) |
| 地形和建筑在开局采样成地面网格与固定碰撞盒 | 战团的场景物件（prop）之间没有物理碰撞，也不通知脚本。[设计 §4.2](docs/design.md#碰撞几何来源) |
| 力直接作用在刚体上，不用射线悬架 | 高速不抖，侧滑时车轮卡住地面，会自然侧翻。[设计 §5.3](docs/design.md#驱动模型) |
| 固定步长，以旋转矩阵写回 | 结果与帧率无关，翻过 90° 和 180° 不跳变。[设计 §3](docs/design.md#固定步长) |
| 事件排队，步进结束后由 Lua 取走 | 求解过程中回调 Lua 会破坏求解器状态。[设计 §6](docs/design.md#事件) |

16 台车全部活动时每帧 207 µs（64 位，Ryzen 5 5600）。静止的车休眠，离玩家 120 m 以外冻结。

<a id="自己的扩展"></a>
## 照着做一个自己的扩展

从最小的例子开始：[examples/hello](examples/hello) 用一个 73 行的 C++ 文件给 WSE2 增加 Lua 模块 `hello`，和物理无关。

| 文件 | 内容 |
|---|---|
| `hello_bridge.cpp` | 代理 DLL，登记模块 `hello`，提供 `hello.add(a, b)` |
| `host.cpp` | 不开游戏就能检查代理 DLL 的小程序 |
| `main.lua` | 游戏里怎么调用 |

它随工程一起[编译](docs/development.md#构建)。把 WSE2 的原件改名为 `lua5164_wse2.dll`，放到输出目录 `build\x64\hello\Release`，就能在没有游戏的情况下验证：

```powershell
.\build\x64\hello\Release\hello_host.exe .\build\x64\hello\Release\lua5164.dll "return require('hello').add(2, 3) == 5"
```

在游戏里试：

1. 备份游戏目录里的 `lua5164.dll`。装过 vphys 的话先卸载，两者用的是同一个文件名。
2. 原件改名为 `lua5164_wse2.dll`，把编译出的 `lua5164.dll` 放进去。
3. 把 `main.lua` 放到 `Modules\<模组>\lua\`。WSE2 启动时会执行当前模组的这个文件，它就是你的 Lua 代码的起点。
4. 启动 `mb_warband_wse2_x64.exe --module <模组>`，同一目录里会出现 `hello.txt`。还原时删掉这个 DLL，把原件改回原名。

跑通后把 `add` 换成你自己的函数。只有几个函数时，全写在这一个 DLL 里就够了。

<a id="独立引擎"></a>
### 库比较大时，做成单独的引擎 DLL

本工程就是这种结构：代理 DLL 只负责加载和绑定，物理在 `vphys_x64.dll` 里，更新引擎不用动代理 DLL。从 `bridge/lua_bridge.cpp` 改起：

| 位置 | 改成 |
|---|---|
| `#include "vphys.h"` | 你的头文件 |
| `VPHYS_FUNCTIONS` | 你的导出函数清单，加载时逐个取地址 |
| `load_vphys()` | 你的 DLL 名和配置文件名；`vp_api_version` 换成你的版本检查 |
| `failure()` | 取错误文字的方式，这里用的是 `vp_last_error` |
| `l_init`、`l_step` 等 | 你的绑定函数 |
| `l_open()` 里的函数表 | 名字到绑定函数的对应。没列进去的函数在 Lua 里不存在 |
| `bridge_openlibs()` | 模块名 `vphys` |
| `CMakeLists.txt` | 引擎目标的名字和源文件 |

绑定函数只用 Lua C API 取参数、压返回值：

```cpp
// focus(x, y, z)
int __cdecl l_focus(lua_State* L) {
    const float at[3] = {number(L, 1), number(L, 2), number(L, 3)};
    return success(L, vp.vp_focus_set(at));   // 失败时返回 nil, code, message
}
```

引擎 DLL 的接口照 `include/vphys.h` 的写法最省事：只导出 `extern "C"` 函数；结构体只用定长字段，由调用方填大小的结构体首字段是 `struct_size`；会失败的函数返回错误码；异常不出 DLL；静态链接 CRT（`/MT`）；另有一个返回接口版本的函数。

**转发表**不用重新生成。`bridge/lua_forwards.h` 是 32 位与 64 位原件导出的并集，已覆盖 WSE2 1.1.1.8 到 1.1.5.9。只有新版 WSE2 增加了导出、安装脚本报缺函数时才需要，命令见 [适配新的 WSE2 版本](docs/distribution.md#适配新的-wse2-版本)。

**安装脚本** `tools/install.ps1` 是为本工程写的，写死了文件名。可以借用的部分是改名原件、比对导出表、按清单卸载；引擎名在 `$t.Engine`，脚本清单在 `$scripts` 和 `$optional`，`scene_props.txt` 的处理只有载具才需要。

<a id="脚本怎么跑"></a>
### Lua 这边怎么写

- **入口**：`Modules\<模组>\lua\main.lua`，启动时执行一次。
- **每帧回调**：`game.addTrigger("mst_任务模板", 0, 0, 0, 函数)`，间隔 0 表示每帧。触发器 -19 在任务开始前执行，-20 在开始后执行，适合做清理和初始化。
- **引擎操作**：`game.操作名(...)`，编号来自 `lua\msfiles\header_operations.py`；场景物件、音效等常量在 `game.const`，来自同目录的 `ID_*.py`。安装脚本会从模组的 txt 文件生成它们。
- **先查再用**：WSE2 找不到模块时 `require` 会直接结束进程，`pcall` 拦不住：

  ```lua
  if package.preload.vphys then
      local native = require("vphys")
  end
  ```

三个容易踩的坑：

- 一个游戏目录只能有一个 `lua5164.dll`。两个扩展都想用这种方法时，合并到同一个代理 DLL 里各登记一个模块。
- WSE2 更新会覆盖代理 DLL，要重新安装。
- 位数必须一致：64 位 exe 只能加载 64 位 DLL。

更完整的原理见 [设计 §2～§7](docs/design.md)，Bullet 的使用注意见 [设计 §8](docs/design.md#bullet-使用注意)。

<a id="给模组接入"></a>
## 在自己的模组里使用

1. 在 `vphys_config.lua` 的 `templates` 里加任务模板名，在 `vehicles` 里把 prop 名映射到载具类型，并把 `demo.count` 设为 0。原版战役可用的模板名见 [下表](#战役模板)。
2. 在 `module_scene_props.py` 里给载具 prop 加上 `sokf_moveable`。安装脚本会替没有标志的 prop 补上，但重新编译模组后会丢失。
3. 在 `vphys.ini` 里给模型加一节 `[vehicle.<类型>]`。[现成的模型](#更多模型)直接复制；自己的模型用 `tools/shape_from_brf.py` 从 BRF 的碰撞体生成，再改 `com` 和 `heading`。调法见 [调参](docs/risks.md#调参)。
4. 需要脚本控制时，编辑 `Modules\<模组>\lua\main.lua`，把安装脚本写入的 `dofile("vphys_game.lua").attach()` 那一行换成下面这段：

```lua
local vphys = dofile("vphys_game.lua").attach()

vphys.on_event(function(name, vehicle, other, event)
    if name == "overturned" then vphys.log("prop", vehicle.prop, "overturned") end
    -- 撞到人马时 name 为 "collision"，event.agent 是编号，event.value 是车自身的撞击速度
end)
-- 任务运行期间：
-- vphys.register(prop, "cart")               注册脚本生成的 prop
-- vphys.control(prop, throttle, steer, brake) 取值 [-1,1]、[-1,1]、[0,1]，steer 为正右转
-- vphys.teleport(prop, pos, vx, vy, vz)       传送，可带初速度
-- vphys.reset(prop)                           原地扶正
-- vphys.drive(prop)                           让玩家登车驾驶，传 nil 下车
-- vphys.unregister(prop)
```

- 载具 prop 的位置由 DLL 决定。要移动它，用 `teleport`，不要直接调用 `prop_instance_set_position`。
- 用 `scene_prop_fade_out` 隐藏载具时先调用 `unregister`。淡出后的 prop 仍然有效，不注销就会留下看不见的障碍。
- 不要在 Lua 协程里调用 `dofile`、`loadfile`、`io.open`，WSE2 会找错目录或崩溃，原因见 [风险](docs/risks.md#总表)。`attach()` 会读文件，也要在协程外调用。

<a id="战役模板"></a>
### 原版战役的模板名

都已在 64 位程序的战役里跑过自检，见 [核实表 V31、V40](docs/verification.md#已核实)。

| 战斗 | 模板名 |
|---|---|
| 野战 | `mst_lead_charge` |
| 攻城：攀梯、攻城塔、守军出击 | `mst_castle_attack_walls_ladder`、`mst_castle_attack_walls_belfry`、`mst_castle_attack_walls_defenders_sally` |
| 城破后：巷战、城堡大厅 | `mst_besiege_inner_battle_town_center`、`mst_besiege_inner_battle_castle`（室内，空间小，建议不加） |
| 村庄：劫掠、剿匪 | `mst_village_raid`、`mst_village_attack_bandits` |
| 城镇平乱 | `mst_town_fight` |

<a id="更多模型"></a>
### 现成的模型

`config/vphys.ini` 里有囚车、马车和小推车。`config/models.ini` 另有 29 种，复制需要的小节即可：

| 类别 | 模型 |
|---|---|
| 能驾驶 | 三种运酒车、两种攻城塔 |
| 会被撞动、翻倒 | 独轮车、投石机三种、木桶、车轮、小船、六种大船 |
| Prophesy of Pendor 的物件 | 浴盆、大锅、王座、长桌、两座雕像、果篮 |

<a id="开发"></a>
## 构建与测试

Windows 上需要 Visual Studio 2022 和 CMake：

```powershell
cmake --preset win-x64; cmake --build --preset win-x64; ctest --preset win-x64
```

物理部分在 macOS 和 Linux 上也能编译和测试。另有启动游戏的启动测试，和自动开战役、进入战斗的实战测试。命令、参数和目录说明见 [构建与测试](docs/development.md)。

## 文档

| | |
|---|---|
| [安装与排错](docs/install.md) | 装了哪些文件，加载失败怎么查 |
| [设计](docs/design.md) | 架构、伪代码、ABI、Bullet 使用注意 |
| [环境核实表](docs/verification.md) | WSE2 能做什么、不能做什么，每条都有验证方法 |
| [风险与调参](docs/risks.md) | 手感怎么调，出问题怎么查 |
| [里程碑与验收数值](docs/milestones.md)、[能力与证据](docs/evidence.md) | 性能、长时间运行数据，每项能力的测试 |
| [构建与测试](docs/development.md)、[发放与维护](docs/distribution.md) | 编译、测试，随模组发放，适配新版 WSE2 |
| [演示视频的制作](demo/README.md) | 录制脚本和叠加层渲染 |

<a id="许可证"></a>
## 许可证

[MIT](LICENSE)。内嵌的 Bullet 3.25 采用 zlib 许可证，见 [THIRD_PARTY.md](THIRD_PARTY.md)。仓库不含游戏或 WSE2 的文件，与 TaleWorlds、WSE2 作者没有关联。
