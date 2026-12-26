# vphys：战团 WSE2 载具刚体物理

给《骑马与砍杀：战团》WSE2 写的载具物理前置库，附可玩的演示。它用一个独立的 C++ DLL（Bullet 3.25）加一层 Lua，让场景里的马车变成真正的刚体：能驾驶、互撞、侧翻、倒扣、堆叠，也会撞倒人马。只支持单机。

仓库同时是一份参考实现：WSE2 的 Lua 不能加载 DLL，这里给出了把任意 C++ 库接进去的完整做法，从加载、接口、数据流到测试。

![站在马车上驾驶](docs/images/driving.jpg)

**[演示视频](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases)**（在 Release 附件里，有声）。开头讲加载原理，之后 18 个事件各放两遍：先是正常速度的游戏画面，再慢放并标出碰撞体、质心、速度、冲量、倾角和底层状态。数值取自同一次运行的日志，不是后期估算。

| 想做什么 | 看哪里 |
|---|---|
| 装上玩 | [快速开始](#快速开始) |
| 弄懂它怎么进到游戏里 | [技术原理](#技术原理) |
| 把同样的方法用在别的库上 | [照着做一个自己的扩展](#自己的扩展) |
| 用在自己的模组里 | [在自己的模组里使用](#给模组接入)、[发放与维护](docs/distribution.md) |
| 改代码、跑测试 | [构建](#构建)、[测试](#测试) |
| 让 AI 读这个仓库 | 从 [AGENTS.md](AGENTS.md) 开始，里面有阅读顺序和不能破坏的约束 |

已在 WSE2 1.1.5.8 的 64 位与 32 位程序、以及 1.1.1.8（只有 32 位）上实际运行。

文档：[设计](docs/design.md)、[环境核实表](docs/verification.md)、[风险与调参](docs/risks.md)、[里程碑与验收数值](docs/milestones.md)、[能力与证据](docs/evidence.md)、[发放与维护](docs/distribution.md)。

<a id="快速开始"></a>
## 快速开始

把战团的游戏文件夹拖到 `install.cmd` 上，或在 PowerShell 中从工程根目录运行：

```powershell
.\tools\install.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native
```

游戏目录里必须已经装好 WSE2，目录里有 32 位、64 位哪种程序就装哪一套。启动 `mb_warband_wse2_x64.exe` 或 `mb_warband_wse2.exe`，进入「自定义战斗 → 战场模式 → 开始」，玩家前方会出现四辆车，场景里原有的同类车也会一起启用：

| 车 | 质量 | 特点 |
|---|---|---|
| 囚车 | 2400 kg | 起步慢，能顶开别的车；玩家站在车顶 |
| 马车，两辆 | 450 kg | 最快，约 8 m/s |
| 小推车 | 120 kg | 转弯最小，撞上大车会当场停住 |


| 按键（小键盘） | 作用 |
|---|---|
| `+` | 登上 12 m 内最近的马车，再按一次下车 |
| `8` `2` | 前进、后退 |
| `4` `6` | 左转、右转 |
| `5` | 刹车 |
| `0` | 扶正正在驾驶的马车；没有驾驶时扶正最近的一辆 |

![冲进步兵队列](docs/images/ram.jpg)

车速超过 3 m/s 撞到人或马时，对方倒地并按车速受伤，己方只倒地不受伤，玩家自己也会被撞伤；数值在 `vphys_config.lua` 的 `agents` 中调整。

驾驶时玩家站在车上，镜头跟在车后。马车倾覆时玩家自动落地。骑马时只遥控，不登车。镜头、站立点、扬尘与碎屑都在 `vphys_config.lua` 的 `drive` 与 `effects` 中调整。

加 `-SelfTest` 安装后，进入战斗会自动执行落地、驾驶、对撞、倾覆检查，约 30 秒，结果写入 `Modules\Native\lua\vphys.log`。

还原。安装脚本会记录它新建的文件，卸载时逐个删除并恢复 WSE2 原来的 Lua DLL：

```powershell
.\tools\install.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native -Uninstall
```

<a id="技术原理"></a>
## 技术原理

<a id="是不是注入"></a>
### 是 DLL 注入吗

不是。用的是**代理 DLL**（DLL proxying，也叫转发 DLL）：放一个同名 DLL 顶替游戏本来就要加载的那个，把调用转给改名后的原件，自己顺带多做一件事。

| | 进程注入 | 内存补丁、挂钩 | 本工程：代理 DLL |
|---|---|---|---|
| 谁加载 DLL | 外部程序往运行中的进程里塞 | 通常先注入 | Windows 按 exe 的导入表正常加载 |
| 需要另开注入器 | 要 | 要 | 不要 |
| 修改 exe 或游戏内存 | 改进程内存 | 改 | 不改 |
| 依赖函数地址、特征码 | 看做法 | 是，版本一变就失效 | 否，只依赖 Lua 的公开 C API |
| 还原 | 退出进程 | 退出进程 | 删掉代理，把原件改回原名 |

能这样做，是因为 WSE2 的 exe 在导入表里写着 `lua5164.dll`（32 位是 `lua51.dll`），而 Lua 的 C API 是公开、稳定的接口。Lua DLL 也正好是脚本和引擎之间的接缝：在这里登记一个模块，Lua 脚本就能直接用。

<a id="加载过程"></a>
### 加载过程

```mermaid
flowchart TD
    exe["mb_warband_wse2_x64.exe<br/>原样不动"] -- "导入表：lua5164.dll" --> bridge["lua5164.dll<br/>转发桥（bridge/）"]
    bridge -- "其余导出原样转发" --> original["lua5164_wse2.dll<br/>WSE2 原件，改了名"]
    bridge -- "LoadLibrary，登记 package.preload.vphys" --> engine["vphys_x64.dll<br/>Bullet 物理世界（src/）"]
    glue["vphys_glue.lua<br/>胶水层（lua/）"] -- "require 'vphys'" --> bridge
    glue -- "每帧写回位姿" --> prop["场景里的 prop"]
```

1. **Windows 加载代理。** exe 启动时按导入表找 `lua5164.dll`，在游戏目录里找到的是转发桥。
2. **转发由链接器完成。** 桥的导出表里，每个函数都指向原件，例如 `lua_pushnumber=lua5164_wse2.lua_pushnumber`。这种转发由系统加载器解析，没有中间函数，也没有额外开销。清单在 `bridge/lua_forwards.h`，由 `tools/gen_forwards.py` 从原件生成。
3. **只拦一个函数。** `luaL_openlibs` 换成桥自己的版本：先调用原件，再往 `package.preload` 里放一个 `vphys`。这个时间点标准库已就绪，而脚本还没执行。

   ```cpp
   extern "C" void __cdecl bridge_openlibs(lua_State* L) {
       if (!resolve_lua()) return;
       lua.luaL_openlibs(L);                       // 原件照常执行
       lua.lua_getfield(L, kGlobalsIndex, "package");
       lua.lua_getfield(L, -1, "preload");
       lua.lua_pushcclosure(L, l_open, 0);         // require("vphys") 时才调用
       lua.lua_setfield(L, -2, "vphys");
       // 类型检查与栈平衡见 bridge/lua_bridge.cpp
   }
   ```

4. **WSE2 执行 `Modules\<模组>\lua\main.lua`，它第一次 `require("vphys")` 时加载引擎。** 桥从自己所在的目录加载 `vphys_x64.dll`，逐个取出 `vp_*` 函数并核对接口版本。文件缺失、位数不符、缺依赖、版本不符各有不同的错误信息，见 [失败对照表](#加载失败对照表)。
5. **沙箱的其余限制不变。** 脚本只多出 `vphys` 这一个固定的模块，仍然不能加载任意 DLL。

<a id="为什么要桥"></a>
### 为什么非要桥不可

WSE2 的 Lua 关掉了 `ffi`、`package.loadlib` 和 C 模块加载器，模块系统的操作（`header_operations.py`）里也没有加载 DLL 的。逐项验证见 [核实表 V3～V6](docs/verification.md#已核实)。

<a id="数据流"></a>
### 每帧发生什么

```
任务开始   Lua 采样地形高度与建筑 ──▶ DLL 建高度场和静态盒 ──▶ 逐台注册载具（从 prop 读一次位姿）

每一帧     读按键 ─▶ control(油门, 转向, 刹车)
           step(dt) ─▶ DLL 按 1/120 s 走 0～8 个子步：驱动力 → 碰撞求解 → 倾覆判定 → 插值
           state()  ─▶ 位姿写回 prop
           agents() ─▶ 附近人马的位置交给 DLL 判断是否被撞
           poll()   ─▶ 取走事件：音效、扬尘、伤害、倾覆后下车
```

五条设计决定：

- **载具状态只由 DLL 决定。** prop 只负责显示，每帧从 DLL 单向写回。只有注册、传送、扶正、任务重开和离场唤醒这几个时刻才从游戏读位姿，两边不会互相覆盖。见 [设计 §5.1](docs/design.md#单向写回)。
- **不依赖引擎的碰撞回调。** 战团的 prop 之间没有物理碰撞，车与车、车与地形、车与建筑都在 DLL 里求解。地形按 1 m 采样成高度场，高出地面的部分合并成静态盒。见 [设计 §4.2](docs/design.md#碰撞几何来源)。
- **车不用射线悬架。** 驱动力、侧向抓地和转向力矩直接作用在刚体上；车轮侧滑时产生绊翻力矩，所以会自然侧翻。见 [设计 §5.3](docs/design.md#驱动模型)。
- **与帧率无关。** 步长固定，画面帧之间插值。姿态以 3×3 旋转矩阵写回，翻过 90° 和 180° 不跳变。见 [设计 §3](docs/design.md#固定步长)、[§5.2](docs/design.md#姿态连续性)。
- **事件用轮询，不用回调。** Bullet 求解时不能重入 Lua，所以事件先进队列，步进结束后由 Lua 取走。见 [设计 §6](docs/design.md#事件)。

静止的车休眠，离玩家 120 m 以外冻结。16 台全部活动时每帧 207 µs（64 位），见 [验收数值](docs/milestones.md#验收数值)。

<a id="自己的扩展"></a>
## 照着做一个自己的扩展

先看最小的例子：[examples/hello](examples/hello) 用一个七十多行的 C++ 文件给 WSE2 的 Lua 增加模块 `hello`，和物理完全无关。

| 文件 | 内容 |
|---|---|
| `hello_bridge.cpp` | 转发 DLL，登记模块 `hello`，提供 `hello.add(a, b)` |
| `host.cpp` | 不开游戏就能检查转发 DLL 的小程序 |
| `main.lua` | 游戏里怎么调用 |

它随 [构建](#构建) 一起编译。把 WSE2 的原件改名为 `lua5164_wse2.dll`，放到输出目录 `build\x64\hello\Release`，就能在没有游戏的情况下验证：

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

本工程就是这种结构：桥只负责加载和绑定，物理在 `vphys_x64.dll` 里，更新引擎不用动桥。从 `bridge/lua_bridge.cpp` 改起：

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

**转发表**不用重新生成。`bridge/lua_forwards.h` 是 32 位与 64 位原件导出的并集，已覆盖 WSE2 1.1.1.8 到 1.1.5.8。只有新版 WSE2 增加了导出、安装脚本报缺函数时才需要，命令见 [适配新的 WSE2 版本](docs/distribution.md#适配新的-wse2-版本)。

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

- 一个游戏目录只能有一个 `lua5164.dll`。两个扩展都想用这种方法时，合并到同一个桥里各登记一个模块。
- WSE2 更新会覆盖桥，要重新安装。
- 位数必须一致：64 位 exe 只能加载 64 位 DLL。

更完整的原理见 [设计 §2～§7](docs/design.md)，Bullet 的坑见 [设计 §8](docs/design.md#bullet-踩坑)。

<a id="给模组接入"></a>
## 在自己的模组里使用

1. 在 `vphys_config.lua` 的 `templates` 里加任务模板名，在 `vehicles` 里把 prop 名映射到载具类型，并把 `demo.count` 设为 0。原版战役可用的模板名见 [下表](#战役模板)。
2. 在 `module_scene_props.py` 里给载具 prop 加上 `sokf_moveable`。安装脚本会替没有标志的 prop 补上，但重新编译模组后会丢失。
3. 在 `vphys.ini` 复制 `[vehicle.wagon]` 为 `[vehicle.<类型>]`，按模型尺寸修改 `shape`、`com` 和 `heading`。调法见 [调参](docs/risks.md#调参)。
4. 更多现成的形状在 `config/models.ini`：运酒车、攻城塔、投石机、木桶、船，以及 Prophesy of Pendor 的物件，共 29 种。自己的模型用 `tools/shape_from_brf.py` 从 BRF 的碰撞体生成。
5. 需要脚本控制时，编辑 `Modules\<模组>\lua\main.lua`，把安装脚本写入的 `dofile("vphys_glue.lua").attach()` 那一行换成下面这段：

```lua
local vphys = dofile("vphys_glue.lua").attach()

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

<a id="安装内容"></a>
## 安装了什么

不修改任何 exe。

| 文件 | 说明 |
|---|---|
| `lua51.dll`（32 位）、`lua5164.dll`（64 位） | 转发桥。WSE2 的 Lua 沙箱禁止加载 DLL，桥把全部调用转给原件，只额外提供 `vphys` 一个模块 |
| `lua51_wse2.dll`、`lua5164_wse2.dll` | WSE2 自带的 Lua DLL，改名保留 |
| `vphys_x86.dll`、`vphys_x64.dll`、`vphys.ini` | 物理引擎与物理参数 |
| `Modules\<模组>\lua\` | 胶水脚本、`vphys_config.lua`、操作号与常量表 |
| `Modules\<模组>\scene_props.txt` | 只给 `vehicles` 里的 prop 加 `sokf_moveable` 标志。没有它，玩家和马会穿过移动过的载具。卸载时还原 |

脚本不会覆盖已有的 `vphys.ini`、`vphys_config.lua`、`main.lua` 和 `msfiles`，只更新它自己写入的操作号表。已有 `main.lua` 时在末尾追加一行。更新版本时配置要自己合并，见 [发放与维护](docs/distribution.md#合并配置)。

<a id="加载失败对照表"></a>
## 确认加载与失败对照表

看 `Modules\<模组>\lua\vphys.log` 的第一行。

| 现象 | 原因与处理 |
|---|---|
| `vphys ready: … 64-bit api 1.1 via bridge`（或 `32-bit`） | 正常 |
| 没有 `vphys.log` | `main.lua` 没有执行。检查启动的是不是 WSE2 的程序，以及 `-Module` 是否与启动的模组一致 |
| `the Lua DLL in the game folder is the stock WSE2 one` | 桥不在，或被 WSE2 更新覆盖。重新安装 |
| `file not found: …\vphys_x64.dll` | 路径错误，DLL 不在 exe 旁边 |
| `not a 64-bit DLL (error 193)`（或 `32-bit`） | 位数不匹配，两种 DLL 放反了 |
| `a dependency is missing (error 126)` | 使用了动态 CRT 的自编译版本。按本工程的 CMake 配置重编 |
| `export missing: vp_…` | 符号缺失，DLL 与桥不是同一版本 |
| `API major version …` | 同上 |
| `vphys DLL is older than these scripts …` | 只更新了脚本。物理照常，车撞人马没有伤害。重新运行安装脚本 |
| `init failed: -4 …` / `-5 …` | 多人任务 / 没有玩家实体，按设计拒绝启动 |
| `init failed: -12 …vphys.ini:行号…` | ini 写错，信息里有行号 |
| `register prop … failed: -14 …` | prop 在地形范围之外，没有启用物理 |
| `no sokf_moveable flag: …`，或游戏里提示 `players and horses pass through …` | `scene_props.txt` 被模组更新或重新编译覆盖。重新运行安装脚本；自己的模组在 `module_scene_props.py` 里加上标志 |
| `scene_props.txt is not readable from Lua …` | 1.1.1.8 的正常现象，这个版本不能检查标志。用安装脚本装过就不用处理 |
| 启动时弹出缺少 `lua51_wse2.dll` 或 `lua5164_wse2.dll` | 只复制了桥，没有改名保留原件。用安装脚本 |

<a id="构建"></a>
## 构建

需要 Visual Studio 2022（含 C++ 桌面开发）和 CMake 3.20 以上。Bullet 3.25 的刚体部分源码在 `third_party/bullet3`，静态编入 DLL，不用另外下载。

```powershell
cmake --preset win-x86
```
```powershell
cmake --build --preset win-x86
```
```powershell
ctest --preset win-x86
```

x64 把三处 `win-x86` 换成 `win-x64`。两套输出分别在 `build\x86\Release` 与 `build\x64\Release`；

安装脚本默认用仓库自带的 `dist`。要装自己编译的，加 `-BinDir`：

```powershell
.\tools\install.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native -BinDir .\build
```

预设会校验位数，工具链不符时配置阶段就报错。

macOS 与 Linux 用 `host` 预设编译物理部分，跑不需要游戏的测试。需要 CMake、Ninja 和 LuaJIT：

```bash
cmake --preset host
```
```bash
cmake --build --preset host
```
```bash
ctest --preset host
```
```bash
cd lua && luajit ../tests/glue_test.lua ../build/host/vphys_x64.so ../config/vphys.ini
```

macOS 上库文件名是 `vphys_x64.dylib`。

<a id="测试"></a>
## 测试

从快到慢，前三层不需要游戏：

| 层 | 命令 | 测什么 |
|---|---|---|
| 无头物理 | `ctest --preset win-x64` | 21 个场景加内部测试：落地、驾驶、对撞、倾覆、质量比、冻结、事件、性能、长跑 |
| 胶水层 | `luajit ../tests/glue_test.lua …`，完整命令见 [构建](#构建) | 用模拟的 `game` 表跑真正的胶水脚本 |
| 模型 | `luajit ../tests/models_test.lua <库> ../config/vphys.ini ../config/models.ini`，在 `lua/` 里运行 | `models.ini` 的每个模型：落地停稳、被撞、能驾驶的开得走 |
| 冒烟 | `.\tests\smoke.ps1 -GameDir '…'` | 启动游戏到主菜单，确认桥、引擎、脚本都已加载。先安装再运行 |
| 端到端 | `.\tests\e2e\run.ps1 -GameDir '…'` | 自动开新战役、跳过建角、进入战斗、运行场景、按日志判定 |

端到端测试会从原模组复制出 `Modules\vphys_e2e`，不改动原模组；游戏根目录会装上转发桥和引擎，`vphys.ini` 测完放回原样。还原：运行 `install.ps1 -Module vphys_e2e -Uninstall`，再删掉这个测试模组。运行时占用屏幕、鼠标和键盘，要在桌面会话里执行。常用参数：

| 参数 | 可选值 |
|---|---|
| `-Arch` | `x64`、`x86` |
| `-Scenario` | `selftest`（14 项自检）、`ram`（撞人马）、`soak`（长跑，配合 `-Seconds 1800`）、`models`（逐个测 `models.ini` 里的模型） |
| `-BinDir` | 测自己编译的 DLL 时传 `.\build`，默认用 `dist` |
| `-Battle` | `field` 野战；原版另有 `streets`、`ladder`、`belfry`、`sally`、`keep`、`raid`、`bandits`、`town` |
| `-Module` | 默认 `Native`。其他模组用 `field`，例如 Prophesy of Pendor，不需要手动走开局 |

自己写场景：照 `tests/e2e/scenarios/ram.lua`，用 `-ScenarioFile` 指定。演示视频的录制与合成见 [demo/README.md](demo/README.md)。

<a id="目录"></a>
## 目录

```
AGENTS.md                给 AI 与贡献者：阅读顺序、约束、命令
install.cmd              双击或拖放安装，调用 tools/install.ps1
CMakeLists.txt           目标：vphys（DLL）、lua_bridge（转发桥）、vphys_harness、vphys_internal
CMakePresets.json        win-x86、win-x64、host 三个预设，前两个校验位数
include/vphys.h          C ABI：结构体、错误码、导出函数，字段附单位与默认值
src/api.cpp              导出函数，参数校验，捕获异常
src/world.{h,cpp}        物理世界、载具、驱动、碰撞事件、倾覆、冻结、熔断、人马检测
src/pose.{h,cpp}         四元数半球连续性、欧拉解绕、插值
src/config.{h,cpp}       ini 解析与取值范围检查
src/event_queue.h        环形事件缓冲
bridge/lua_bridge.cpp    替代 WSE2 的 Lua DLL，转发全部导出并登记 vphys 模块
bridge/lua_forwards.h    转发表，由 tools/gen_forwards.py 生成
lua/main.lua             入口
lua/vphys_glue.lua       胶水层
lua/vphys_config.lua     任务模板、prop 映射、按键、音效、镜头、人马设置
lua/vphys_ffi.lua        备选传输层，供有 ffi 的宿主
lua/vphys_selftest.lua   游戏内自检，14 项
lua/msfiles/             操作号表
config/vphys.ini         物理参数起始值
config/models.ini        另外 29 种场景模型的形状
examples/hello/          最小的转发 DLL 示例，附不开游戏的检查程序
tests/harness.cpp        21 个无头场景与性能测量，只用公开 ABI
tests/internal.cpp       熔断、计时、队列溢出、姿态连续性
tests/glue_test.lua      用模拟的 game 表测试胶水层
tests/models_test.lua    models.ini 的无头测试
tests/check.h            断言宏
tests/smoke.ps1          启动游戏，确认加载
tests/e2e/               进入真实战斗的端到端测试：运行器、游戏内驱动、场景
demo/                    演示视频：录制脚本、逐帧数据、叠加层渲染
tools/install.ps1        安装、升级、卸载
tools/package.ps1        打包随模组发放的文件
tools/shape_from_brf.py  从 BRF 模型的碰撞体生成物理形状
tools/gen_forwards.py    从 Lua DLL 的导出表生成转发表
third_party/bullet3/     Bullet 3.25 的刚体部分源码（zlib 许可），静态编入 DLL
dist/x86、dist/x64       编译好的 DLL 与测试程序
docs/                    设计、核实表、风险、里程碑、能力与证据、发放与维护
```

<a id="许可证"></a>
## 许可证

本工程的代码与文档采用 [MIT 许可证](LICENSE)。内嵌的 Bullet 3.25 采用 zlib 许可证，见 [THIRD_PARTY.md](THIRD_PARTY.md)。

仓库不含游戏或 WSE2 的文件。本工程与 TaleWorlds、WSE2 作者没有关联。
