# 安装与排错

<a id="安装"></a>
## 安装

需要：正版《骑马与砍杀：战团》，以及装在同一目录的 [WSE2](https://github.com/Ruslan-700/WSE2-Releases/releases)[\[9\]](references.md#ref-9)。

最简单的方法是把战团的游戏文件夹拖到 `install.cmd` 上，它会装进原版模组 `Native`。装进其他模组用命令行，`-Module` 填 `Modules` 下的文件夹名：

```powershell
.\tools\install.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native
```

然后启动 `mb_warband_wse2_x64.exe`，不要用原版的 `mb_warband.exe`。进入「自定义战斗 → 战场模式 → 开始」，屏幕左下角出现提示，前方有四辆车。

| 目的 | 做法 |
|---|---|
| 确认已加载 | 看 `Modules\<模组>\lua\vphys.log`，对照[下面的表](#加载失败对照表) |
| 更新 WSE2 之后 | 重新运行安装脚本。WSE2 的更新会覆盖代理 DLL |
| 更新本工程 | 重新运行安装脚本，再[合并配置](#合并配置) |
| 卸载 | 命令后面加 `-Uninstall`。装过多个模组时逐个卸载：DLL 和 `vphys.ini` 由它们共用，卸载最后一个时才还原 |

<a id="安装内容"></a>
## 装了哪些文件

不修改任何 exe。

| 文件 | 说明 |
|---|---|
| `lua5164.dll`（64 位）、`lua51.dll`（32 位） | 代理 DLL，把全部调用转给原版 DLL，另外提供 `vphys` 模块 |
| `lua5164_wse2.dll`、`lua51_wse2.dll` | WSE2 自带的 Lua DLL，改名保留 |
| `vphys_x64.dll`、`vphys_x86.dll` | 物理引擎 |
| `vphys.ini` | 物理参数 |
| `Modules\<模组>\lua\` | 游戏脚本、设置 `vphys_config.lua`、操作码与常量表 |
| `Modules\<模组>\scene_props.txt` | 只给载具 prop 加上 `sokf_moveable` 标志。没有它，人和马会穿过移动过的载具（[V32](verification.md#v32)） |

已有的 `vphys.ini`、`vphys_config.lua`、`main.lua` 和模组自己的 `msfiles` 不会被覆盖。模组已有 `main.lua` 时，在末尾追加一行。

<a id="合并配置"></a>
### 合并配置

更新本工程后，旧的配置文件保留不动。对照仓库里的 `config/vphys.ini` 与 `lua/vphys_config.lua`，补上缺少的内容：

| 缺少时的表现 | 补什么 |
|---|---|
| 只能用小键盘开车，没有按键提示 | `vphys_config.lua` 的 `foot_keys` 一节，以及 `start_hint`、`hint` 两行 |

<a id="加载失败对照表"></a>
## 加载失败对照表

日志是 `Modules\<模组>\lua\vphys.log`，每次启动重新写。从头往下看，对照下表：

| 现象 | 原因与处理 |
|---|---|
| `vphys ready: … 64-bit api 2.0 via bridge`（32 位程序为 `32-bit`） | 正常 |
| 没有 `vphys.log` | 脚本没有执行。检查启动的是不是 WSE2 的程序，以及启动的模组是不是安装时指定的那个 |
| `the Lua DLL in the game folder is the stock WSE2 one` | 代理 DLL 不在，或被 WSE2 的更新覆盖。重新安装 |
| `file not found: …\vphys_x64.dll` | 物理引擎 DLL 不在 exe 旁边 |
| `not a 64-bit DLL (error 193)`（或 `32-bit`） | 位数不对，两种 DLL 放反了 |
| `a dependency is missing (error 126)` | 自己编译时用了动态运行库。按本工程的 CMake 配置重新编译 |
| `export missing: vp_…`、`API major version …` | 代理 DLL 与物理引擎 DLL 不是同一个版本。重新安装 |
| `vphys DLL is older than these scripts …` | 只更新了脚本。重新安装 |
| `init failed: -4 …` | 多人任务，按设计不启动 |
| `init failed: -5 …` | 没有玩家 agent，按设计不启动 |
| `init failed: -12 …vphys.ini:行号…` | ini 写错了，按行号检查 |
| `register prop … failed: -14 …` | 这个 prop 在地图范围之外，没有启用物理 |
| `unknown prop name spr_…` | `vphys_config.lua` 或 `vphys_vehicles.lua` 里的 prop 名不在编号表里。改了 `scene_props.txt` 之后要重新安装 |
| `too many consecutive errors, physics stopped …` | 脚本连续出错，这一场战斗停用物理。原因写在前面几行 |
| `no sokf_moveable flag: …`，或游戏里提示 `players and horses pass through …` | `scene_props.txt` 被模组的更新或重新编译覆盖。重新安装；自己的模组应在 `module_scene_props.py` 里加上标志 |
| `scene_props.txt is not readable from Lua …` | 1.1.1.8 的正常现象，这个版本不能检查标志。用安装脚本装过就不用处理 |
| 启动时弹窗提示缺少 `lua5164_wse2.dll` 或 `lua51_wse2.dll` | 只复制了代理 DLL，没有保留原版 DLL。用安装脚本安装 |
