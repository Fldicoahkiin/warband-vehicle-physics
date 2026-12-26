# 安装与排错

<a id="安装内容"></a>
## 安装了什么

不修改任何 exe。

| 文件 | 说明 |
|---|---|
| `lua51.dll`（32 位）、`lua5164.dll`（64 位） | 代理 DLL。WSE2 的 Lua 沙箱禁止加载 DLL，代理 DLL 把全部调用转给原件，只额外提供 `vphys` 一个模块 |
| `lua51_wse2.dll`、`lua5164_wse2.dll` | WSE2 自带的 Lua DLL，改名保留 |
| `vphys_x86.dll`、`vphys_x64.dll`、`vphys.ini` | 物理引擎与物理参数 |
| `Modules\<模组>\lua\` | 游戏脚本、`vphys_config.lua`、操作号与常量表 |
| `Modules\<模组>\scene_props.txt` | 只给 `vehicles` 里的 prop 加 `sokf_moveable` 标志。没有它，玩家和马会穿过移动过的载具。卸载时还原 |

脚本不会覆盖已有的 `vphys.ini`、`vphys_config.lua`、`main.lua` 和 `msfiles`，只更新它自己写入的操作号表。已有 `main.lua` 时在末尾追加一行。更新版本时配置要自己合并，见 [发放与维护](distribution.md#合并配置)。

<a id="加载失败对照表"></a>
## 确认加载与失败对照表

看 `Modules\<模组>\lua\vphys.log` 的第一行。

| 现象 | 原因与处理 |
|---|---|
| `vphys ready: … 64-bit api 1.1 via bridge`（或 `32-bit`） | 正常 |
| 没有 `vphys.log` | `main.lua` 没有执行。检查启动的是不是 WSE2 的程序，以及 `-Module` 是否与启动的模组一致 |
| `the Lua DLL in the game folder is the stock WSE2 one` | 代理 DLL 不在，或被 WSE2 更新覆盖。重新安装 |
| `file not found: …\vphys_x64.dll` | 路径错误，DLL 不在 exe 旁边 |
| `not a 64-bit DLL (error 193)`（或 `32-bit`） | 位数不匹配，两种 DLL 放反了 |
| `a dependency is missing (error 126)` | 使用了动态 CRT 的自编译版本。按本工程的 CMake 配置重编 |
| `export missing: vp_…` | 符号缺失，DLL 与代理 DLL 不是同一版本 |
| `API major version …` | 同上 |
| `vphys DLL is older than these scripts …` | 只更新了脚本。物理照常，车撞人马没有伤害。重新运行安装脚本 |
| `init failed: -4 …` / `-5 …` | 多人任务 / 没有玩家实体，按设计拒绝启动 |
| `init failed: -12 …vphys.ini:行号…` | ini 写错，信息里有行号 |
| `register prop … failed: -14 …` | prop 在地形范围之外，没有启用物理 |
| `no sokf_moveable flag: …`，或游戏里提示 `players and horses pass through …` | `scene_props.txt` 被模组更新或重新编译覆盖。重新运行安装脚本；自己的模组在 `module_scene_props.py` 里加上标志 |
| `scene_props.txt is not readable from Lua …` | 1.1.1.8 的正常现象，这个版本不能检查标志。用安装脚本装过就不用处理 |
| 启动时弹出缺少 `lua51_wse2.dll` 或 `lua5164_wse2.dll` | 只复制了代理 DLL，没有改名保留原件。用安装脚本 |
