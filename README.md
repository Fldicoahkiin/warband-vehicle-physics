<picture>
  <source media="(max-width: 640px) and (prefers-color-scheme: dark)" srcset="docs/assets/hero-zh-dark-narrow.svg">
  <source media="(max-width: 640px)" srcset="docs/assets/hero-zh-light-narrow.svg">
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-zh-dark.svg">
  <img alt="vphys：战团 WSE2 载具物理。两台线框马车相撞，其中一台被撞翻" src="docs/assets/hero-zh-light.svg" width="100%">
</picture>

**中文** · [English](README.en.md) · [演示视频](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases) · [制作自己的载具](docs/custom-vehicles.md) · [给 AI 的说明](AGENTS.md)

给《骑马与砍杀：战团》WSE2 的马车加上真实的物理：有重量和惯性，能驾驶、互撞、侧翻、堆叠，也会撞倒人和马。你自己做的模型也能用。只支持单机。

计算由独立的 C++ DLL 完成，内核是 Bullet 3.25 的刚体动力学：把车当作不会变形的物体，按质量、惯性和受力算出它怎样运动。Lua 脚本把结果交给游戏显示。

![侧面撞击：先是正常速度，再慢放并标出碰撞形状、冲量和倾角](docs/assets/tumble.webp)

上面是[演示视频](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases)的一段。每个事件先按正常速度放一遍，再慢放，并标出碰撞形状、质心、速度、冲量、倾角和每帧的计算用时。

| 想做什么 | 看这里 |
|---|---|
| 装上试玩 | [快速开始](#快速开始) |
| 让自己的模型能开、能撞 | [制作自己的载具](docs/custom-vehicles.md) |
| 在自己的模组里使用 | [接入模组](#接入模组) |
| 了解 DLL 怎样进入游戏，用同样的方法接入别的 C++ 库 | [工作原理](#工作原理)、[编写自己的扩展](#自己的扩展) |

<a id="快速开始"></a>
## 快速开始

1. 在战团里装好 [WSE2](https://github.com/Ruslan-700/WSE2-Releases/releases)。
2. 下载本仓库，或[发布页](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases)的压缩包并解压。
3. 把战团的游戏文件夹拖到 `install.cmd` 上。
4. 启动 `mb_warband_wse2_x64.exe`，进入「自定义战斗 → 战场模式 → 开始」。玩家前方有四辆车。

| 按键 | 小键盘 | 作用 |
|---|---|---|
| `V` | `+` | 登上最近的车，再按一次下车 |
| `W` `S` `A` `D` | `8` `2` `4` `6` | 前进、后退、左转、右转 |
| `空格` | `5` | 刹车 |
| `B` | `0` | 翻倒后扶正 |

在车上时，这些键只控制车，人物不会走动。骑在马上时 `W` `S` `A` `D` 仍然控制马，要用小键盘遥控车。按键在 `vphys_config.lua` 的 `foot_keys` 和 `keys` 里改。

四辆车是一辆囚车（2400 kg，慢，能顶开别的车）、两辆马车（450 kg，最快，约 8 m/s）和一辆小推车（120 kg，转弯最灵活）。以超过 3 m/s 的速度撞到敌人，对方会倒地，车速越快伤害越高。

没有生效时，看日志 `Modules\Native\lua\vphys.log`，对照[加载失败对照表](docs/install.md#加载失败对照表)。装进其他模组、更新和卸载见[安装与排错](docs/install.md)。

已在 WSE2 1.1.4.6、1.1.5.0、1.1.5.7、1.1.5.8、1.1.5.9 的 64 位和 32 位程序，以及 1.1.1.8（只有 32 位）上实测；模组测过原版、Prophesy of Pendor 和 Viking Conquest。

<a id="工作原理"></a>
## 工作原理

<a id="是不是注入"></a>
### 是 DLL 注入吗

不是，用的是**代理 DLL**（DLL proxying）。WSE2 启动时本来就会加载自己的 Lua 运行库 `lua5164.dll`。安装后，这个位置换成我们的同名 DLL：它把所有调用转给改名保留的原版 DLL，另外多登记一个 Lua 模块。

<picture>
  <source media="(max-width: 640px) and (prefers-color-scheme: dark)" srcset="docs/assets/flow-zh-dark-narrow.svg">
  <source media="(max-width: 640px)" srcset="docs/assets/flow-zh-light-narrow.svg">
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/flow-zh-dark.svg">
  <img alt="加载过程：exe 按导入表加载 lua5164.dll，它把调用转发给改名后的原版 DLL，并加载物理引擎 vphys_x64.dll；Lua 游戏脚本下发油门和转向，取回车的位置、朝向和碰撞等事件，再写回场景里的车" src="docs/assets/flow-zh-light.svg" width="100%">
</picture>

| | 进程注入 | 内存补丁 | 代理 DLL（本工程） |
|---|---|---|---|
| 由谁加载 | 外部程序塞进正在运行的游戏 | 通常先注入 | Windows 按 exe 的导入表加载 |
| 修改 exe 或游戏内存 | 是 | 是 | 否 |
| 依赖函数的内存地址 | 取决于做法 | 是，换一个版本就失效 | 否，只用 Lua 的公开接口 |
| 怎样还原 | 退出游戏 | 退出游戏 | 删掉代理 DLL，把原版改回原名 |

安全领域所说的「DLL 劫持」利用的是同一个加载机制：exe 所在的文件夹优先于系统文件夹[\[3\]](docs/references.md#ref-3)。区别在于这里由你自己安装，来源公开，可以随时还原。

<a id="加载过程"></a>
### 加载过程

1. **转发没有额外开销。** 代理 DLL 的导出表直接指向原版 DLL，例如 `lua_pushnumber=lua5164_wse2.lua_pushnumber`[\[1\]](docs/references.md#ref-1)，中间不经过额外的函数。
2. **只替换一个函数。** 替换后的 `luaL_openlibs` 先照常打开标准库，再把 `vphys` 登记到 `package.preload`[\[7\]](docs/references.md#ref-7)。这时脚本还没有开始执行。
3. **用到时才加载物理引擎。** 脚本第一次执行 `require("vphys")` 时，代理 DLL 加载 `vphys_x64.dll`，并核对接口版本。
4. **其余限制不变。** 脚本只多出 `vphys` 一个固定的模块，仍然不能加载任意 DLL。

必须用代理 DLL，是因为 WSE2 关掉了 `ffi`、`package.loadlib` 和 C 模块的加载，见 [V3～V6](docs/verification.md#v3)。

<a id="数据流"></a>
### 每帧发生什么

```
进入战场   采样地面和建筑 ──▶ 高度场与静态碰撞盒 ──▶ 注册载具，读一次位置和朝向

每一帧     按键 ─▶ control()   油门、转向、刹车
           step(dt)            以 1/120 s 为一步推进 0～8 步：驾驶力 → 碰撞 → 判断倾覆
           state()  ─▶ 场景    把位置和朝向写回游戏里的车
           agents() ─▶ DLL     附近人和马的位置，判断有没有被撞
           poll()   ─▶ Lua     碰撞、倾覆等事件：音效、扬尘、伤害
```

| 设计决定 | 原因 |
|---|---|
| 位置和朝向只由 DLL 决定，每帧单向写回 | 两边都能写就会互相覆盖，见[设计 §5.1](docs/design.md#单向写回) |
| 进入战场时把地面和建筑采样成高度场与静态碰撞盒 | 战团的场景物件之间没有物理碰撞，也不通知脚本，见[设计 §4.2](docs/design.md#碰撞几何来源) |
| 固定时间步长 | 结果与帧率无关[\[4\]](docs/references.md#ref-4)，见[设计 §3](docs/design.md#固定步长) |
| 用旋转矩阵写回，不用欧拉角 | 翻过 90° 和 180° 时画面不会跳变，见[设计 §5.2](docs/design.md#姿态连续性) |
| 力直接作用在车身上，车轮是碰撞球 | 马车没有悬架；横向滑行时车轮被地面卡住，会自然侧翻，见[设计 §5.3](docs/design.md#驱动模型) |
| 事件先排队，计算结束后由 Lua 取走 | 计算途中调用脚本会破坏物理引擎的内部状态，见[设计 §6](docs/design.md#事件) |

16 台车同时活动时，每帧耗时 207 µs（64 位，Ryzen 5 5600）。静止的车自动休眠，离玩家 120 m 以外的车冻结。

<a id="自己的扩展"></a>
## 编写自己的扩展

同样的方法可以把任何 C++ 库接进 WSE2。从最小的例子开始：[examples/hello](examples/hello) 用一个 73 行的 C++ 文件给 Lua 增加模块 `hello`，和物理无关。

| 文件 | 内容 |
|---|---|
| `hello_bridge.cpp` | 代理 DLL，登记模块 `hello`，提供函数 `hello.add(a, b)` |
| `host.cpp` | 不开游戏就能检查代理 DLL 的小程序 |
| `main.lua` | 在游戏里怎样调用 |

它随工程一起[编译](docs/development.md#构建)。把 WSE2 的原版 `lua5164.dll` **复制**一份到输出目录 `build\x64\hello\Release`，命名为 `lua5164_wse2.dll`，不开游戏就能验证。装过 vphys 时，游戏目录里的 `lua5164_wse2.dll` 才是原版，直接复制它：

```powershell
.\build\x64\hello\Release\hello_host.exe .\build\x64\hello\Release\lua5164.dll "return require('hello').add(2, 3) == 5"
```

在游戏里试：

1. 装过 vphys 的话先卸载，两者用的是同一个文件名。
2. 把游戏目录里的 `lua5164.dll` 改名为 `lua5164_wse2.dll`，再放进编译出的 `lua5164.dll`。
3. 把 `main.lua` 放到 `Modules\<模组>\lua\`。WSE2 启动时会执行当前模组的这个文件。
4. 启动 `mb_warband_wse2_x64.exe --module <模组>`，同一目录里会出现 `hello.txt`。
5. 还原：删掉编译出的 DLL，把原版改回原名。

跑通后把 `add` 换成你自己的函数。只有几个函数时，全部写在这一个 DLL 里就够了。

<a id="独立引擎"></a>
### 库比较大时，单独做一个 DLL

本工程就是这样：代理 DLL 只负责加载和参数转换，物理计算在 `vphys_x64.dll` 里，更新后者时不用改动代理 DLL。从 `bridge/lua_bridge.cpp` 改起：

| 位置 | 改成 |
|---|---|
| `#include "vphys.h"` | 你的头文件 |
| `VPHYS_FUNCTIONS` | 你的导出函数清单，加载时逐个取得地址 |
| `load_vphys()` | 你的 DLL 名和配置文件名；`vp_api_version` 换成你的版本检查 |
| `failure()` | 取得错误文字的方式，这里用的是 `vp_last_error` |
| `l_init`、`l_step` 等 | 你的绑定函数 |
| `l_open()` 里的函数表 | 函数名与绑定函数的对应。没有列进去的，在 Lua 里就不存在 |
| `bridge_openlibs()` | 模块名 `vphys` |
| `CMakeLists.txt` | 目标的名字和源文件 |

绑定函数用 Lua 的 C 接口读取参数、返回结果：

```cpp
// focus(x, y, z)
int __cdecl l_focus(lua_State* L) {
    const float at[3] = {number(L, 1), number(L, 2), number(L, 3)};
    return success(L, vp.vp_focus_set(at));   // 失败时返回 nil, 错误码, 说明
}
```

你的 DLL 的接口可以参照 `include/vphys.h`：只导出 `extern "C"` 函数；结构体只用固定长度的字段，由调用方填写的结构体首字段是自身大小；会失败的函数返回错误码；C++ 异常不越过 DLL 的边界；静态链接 C 运行库（`/MT`）；提供一个返回接口版本的函数。

**转发表**通常不用重新生成。`bridge/lua_forwards.h` 是 32 位与 64 位原版 DLL 导出函数的并集，覆盖上面实测过的全部 WSE2 版本。新版 WSE2 增加了函数、安装脚本提示缺少时，见[适配新的 WSE2 版本](docs/distribution.md#适配新的-wse2-版本)。

**安装脚本** `tools/install.ps1` 写死了本工程的文件名。可以借用的部分是：改名保留原版 DLL、比对导出表、按清单卸载。

<a id="脚本怎么写"></a>
### Lua 脚本怎么写

- **入口**是 `Modules\<模组>\lua\main.lua`，启动时执行一次。
- **每帧执行**：`game.addTrigger("mst_任务模板", 0, 0, 0, 函数)`，间隔 0 表示每帧。触发器 -19 在进入战场之前执行，-20 在之后执行，适合做清理和初始化。
- **调用引擎**：`game.操作名(...)`，操作码来自 `lua\msfiles\header_operations.py`；场景物件、音效等编号在 `game.const`，来自同目录的 `ID_*.py`。安装脚本会从模组的 txt 文件生成后者。
- **先检查再加载**：找不到模块时，WSE2 的 `require` 会直接结束游戏，`pcall` 拦不住：

  ```lua
  if package.preload.vphys then
      local native = require("vphys")
  end
  ```

三点限制：

- 一个游戏目录只能有一个 `lua5164.dll`。两个扩展都用这种方法时，要合并到同一个代理 DLL 里，各登记一个模块。
- WSE2 的更新会覆盖代理 DLL，需要重新安装。
- 位数必须一致，64 位程序只能加载 64 位 DLL。

<a id="接入模组"></a>
## 接入模组

1. 运行 `.\tools\install.ps1 -GameDir '<游戏目录>' -Module <模组>`。
2. 在 `Modules\<模组>\lua\vphys_config.lua` 的 `templates` 里加上任务模板名，决定在哪些战斗里启用。原版战役的见[下表](#战役模板)。
3. 在 `vehicles` 里写明哪种场景物件对应哪种载具，并把 `demo.count` 设为 0，不再自动生成演示用的车。
4. 载具模型的来源有三种：

| 来源 | 做法 |
|---|---|
| 原版和 Prophesy of Pendor 的模型 | 从 `config/models.ini` 复制现成的 29 种参数，见[下表](#现成的模型) |
| 模组里已有、带碰撞体的模型 | 用 `tools/shape_from_brf.py` 从 BRF 生成参数，再改质心和车头方向，用法见[下面](#从-brf-生成参数) |
| 自己新做的模型 | [制作自己的载具](docs/custom-vehicles.md)：在 Blender 里摆好标记，用 `tools/blender_export.py` 导出，用 `tools/add_vehicles.ps1` 安装。附七台示例 |

![游戏里的示例载具：木箱、圆木、平板车、塔车、撞槌车、楔形车和货车](docs/images/custom-vehicles.jpg)

在 `module_scene_props.py` 里给载具加上 `sokf_moveable` 标志。安装脚本会替没有标志的补上，但重新编译模组后会丢失。

<a id="从-brf-生成参数"></a>
### 从 BRF 生成参数

在 `scene_props.txt` 里找到模型那一行，`bo_` 开头的是碰撞体名。它所在的 `.brf` 在模组或游戏的资源文件夹里。例如给原版小推车生成一份 120 kg 的参数，`--wheels` 表示有轮子：

```bash
python3 tools/shape_from_brf.py workshops.brf bo_winery_wine_cart_small_empty my_cart 120 --wheels
```

把输出的 `[vehicle.my_cart]` 复制进 `vphys.ini`，再在 `vphys_config.lua` 的 `vehicles` 里写 `spr_物件名 = "my_cart"`。

<a id="脚本接口"></a>
### 用脚本控制

编辑 `Modules\<模组>\lua\main.lua`，把安装脚本写入的 `dofile("vphys_game.lua").attach()` 换成：

```lua
local vphys = dofile("vphys_game.lua").attach()

vphys.on_event(function(name, vehicle, other, event)
    if name == "overturned" then vphys.log("prop", vehicle.prop, "overturned") end
    -- 撞到人或马时 name 是 "collision"，event.agent 是它的编号，event.value 是车自身的撞击速度
end)
```

战场上可以调用：

| 函数 | 作用 |
|---|---|
| `vphys.register(prop, "cart")` | 注册脚本生成的场景物件，第二个参数是载具类型 |
| `vphys.unregister(prop)` | 取消注册 |
| `vphys.control(prop, 油门, 转向, 刹车)` | 取值 [-1, 1]、[-1, 1]、[0, 1]，转向为正是右转 |
| `vphys.teleport(prop, pos, vx, vy, vz)` | 移动到新位置，可以带初速度 |
| `vphys.reset(prop)` | 原地扶正 |
| `vphys.drive(prop)` | 让玩家上车，传 `nil` 下车 |

- 移动载具要用 `teleport`，不要直接调用 `prop_instance_set_position`，它会被下一帧的写回覆盖。落点离别的车至少 5 m：叠在一起的车会被强行弹开。
- 用 `scene_prop_fade_out` 隐藏载具之前先调用 `unregister`。淡出的场景物件仍然存在，不取消注册就会留下看不见的障碍。
- 不要在 Lua 协程里读文件（`dofile`、`loadfile`、`io.open`），也不要在协程里调用 `attach()`，WSE2 会崩溃，见 [V50](docs/verification.md#v50)。

<a id="战役模板"></a>
### 原版战役的任务模板

| 战斗 | 模板名 |
|---|---|
| 野战 | `mst_lead_charge` |
| 攻城：云梯、攻城塔、守军出击 | `mst_castle_attack_walls_ladder`、`mst_castle_attack_walls_belfry`、`mst_castle_attack_walls_defenders_sally` |
| 城破后的巷战 | `mst_besiege_inner_battle_town_center` |
| 城堡大厅，空间小，不建议启用 | `mst_besiege_inner_battle_castle` |
| 村庄：劫掠、剿匪 | `mst_village_raid`、`mst_village_attack_bandits` |
| 城镇平乱 | `mst_town_fight` |

都在 64 位程序的战役里实测过，见 [V31](docs/verification.md#v31)、[V40](docs/verification.md#v40)。

<a id="现成的模型"></a>
### 现成的模型

| 类别 | 模型 |
|---|---|
| 能驾驶 | 三种运酒车、两种攻城塔 |
| 会被撞动、翻倒 | 独轮车、三种投石机、木桶、车轮、小船、六种大船 |
| Prophesy of Pendor 的物件 | 浴盆、大锅、王座、长桌、两座雕像、果篮 |

<a id="开发"></a>
## 构建与测试

Windows 上需要 Visual Studio 2022 和 CMake：

```powershell
cmake --preset win-x64; cmake --build --preset win-x64; ctest --preset win-x64
```

物理部分在 macOS 和 Linux 上也能编译和测试。另有自动启动游戏、进入战斗的测试，见[构建与测试](docs/development.md)。

<a id="文档"></a>
## 文档

| 文档 | 内容 |
|---|---|
| [制作自己的载具](docs/custom-vehicles.md) | 从 Blender 到游戏的完整步骤，附七台示例 |
| [安装与排错](docs/install.md) | 安装、更新、卸载，加载失败怎样查 |
| [调参与已知风险](docs/risks.md) | 手感怎样调，出问题先查哪里 |
| [设计](docs/design.md) | 架构、算法、DLL 接口、Bullet 使用注意 |
| [环境核实表](docs/verification.md) | 战团和 WSE2 能做什么、不能做什么，附验证方法 |
| [里程碑与验收数值](docs/milestones.md) | 开发顺序、通过标准、性能与长时间运行数据 |
| [能力与证据](docs/evidence.md) | 每项能力在哪里实现，怎样重新验证 |
| [构建与测试](docs/development.md) | 编译、测试、目录说明 |
| [发放与维护](docs/distribution.md) | 随模组发放，适配新版 WSE2 |
| [术语](docs/glossary.md) | 中英文对照与含义 |
| [参考资料](docs/references.md) | 引用的外部资料，以及各自支撑了什么 |
| [演示视频的制作](demo/README.md) | 录制与合成 |

<a id="许可证"></a>
## 许可证

[MIT](LICENSE)，包括示例载具的模型和贴图。内嵌的 Bullet 3.25 采用 zlib 许可证，见 [THIRD_PARTY.md](THIRD_PARTY.md)。仓库不含游戏或 WSE2 的文件，与 TaleWorlds、WSE2 作者没有关联。
