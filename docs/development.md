# 构建与测试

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
cd lua && luajit ../tests/game_script_test.lua ../build/host/vphys_x64.so ../config/vphys.ini
```

macOS 上库文件名是 `vphys_x64.dylib`。

<a id="测试"></a>
## 测试

从快到慢，前三层不需要游戏：

| 层 | 命令 | 测什么 |
|---|---|---|
| 物理 | `ctest --preset win-x64` | 21 个场景加内部测试：落地、驾驶、对撞、倾覆、质量比、冻结、事件、性能、长时间运行 |
| 游戏脚本 | `luajit ../tests/game_script_test.lua …`，完整命令见 [构建](#构建) | 用模拟的 `game` 表跑真正的游戏脚本 |
| 模型 | `luajit ../tests/models_test.lua <库> ../config/vphys.ini ../config/models.ini`，在 `lua/` 里运行 | `models.ini` 的每个模型：落地停稳、被撞、能驾驶的开得走 |
| 启动 | `.\tests\smoke.ps1 -GameDir '…'` | 启动游戏到主菜单，确认代理 DLL、引擎、脚本都已加载。先安装再运行 |
| 实战 | `.\tests\e2e\run.ps1 -GameDir '…'` | 自动开新战役、跳过建角、进入战斗、运行场景、按日志判定 |

实战测试会从原模组复制出 `Modules\vphys_e2e`，不改动原模组；游戏根目录会装上代理 DLL 和引擎，`vphys.ini` 测完放回原样。还原：运行 `install.ps1 -Module vphys_e2e -Uninstall`，再删掉这个测试模组。运行时占用屏幕、鼠标和键盘，要在桌面会话里执行。常用参数：

| 参数 | 可选值 |
|---|---|
| `-Arch` | `x64`、`x86` |
| `-Scenario` | `selftest`（14 项自检）、`ram`（撞人马）、`soak`（长时间运行，配合 `-Seconds 1800`）、`models`（逐个测 `models.ini` 里的模型） |
| `-BinDir` | 测自己编译的 DLL 时传 `.\build`，默认用 `dist` |
| `-Battle` | `field` 野战；原版另有 `streets`、`ladder`、`belfry`、`sally`、`keep`、`raid`、`bandits`、`town` |
| `-Module` | 默认 `Native`。其他模组用 `field`，不需要手动走开局 |
| `-NewGameButton` | 主菜单「新游戏」的位置，模组改了菜单布局时要给。Prophesy of Pendor 是 `0.144, 0.331` |

自己写场景：照 `tests/e2e/scenarios/ram.lua`，用 `-ScenarioFile` 指定。演示视频的录制与合成见 [demo/README.md](../demo/README.md)。

<a id="目录"></a>
## 目录

```
AGENTS.md                给 AI 与贡献者：阅读顺序、约束、命令
install.cmd              双击或拖放安装，调用 tools/install.ps1
CMakeLists.txt           目标：vphys（DLL）、lua_bridge（代理 DLL）、vphys_harness、vphys_internal
CMakePresets.json        win-x86、win-x64、host 三个预设，前两个校验位数
include/vphys.h          C ABI：结构体、错误码、导出函数，字段附单位与默认值
src/api.cpp              导出函数，参数校验，捕获异常
src/world.{h,cpp}        物理世界、载具、驱动、碰撞事件、倾覆、冻结、异常保护、人马检测
src/pose.{h,cpp}         四元数半球连续性、欧拉解绕、插值
src/config.{h,cpp}       ini 解析与取值范围检查
src/event_queue.h        环形事件缓冲
bridge/lua_bridge.cpp    替代 WSE2 的 Lua DLL，转发全部导出并登记 vphys 模块
bridge/lua_forwards.h    转发表，由 tools/gen_forwards.py 生成
lua/main.lua             入口
lua/vphys_game.lua       游戏脚本
lua/vphys_config.lua     任务模板、prop 映射、按键、音效、镜头、人马设置
lua/vphys_ffi.lua        备选调用方式，供能用 ffi 的 Lua 环境
lua/vphys_selftest.lua   游戏内自检，14 项
lua/msfiles/             操作号表
config/vphys.ini         物理参数起始值
config/models.ini        另外 29 种场景模型的形状
examples/hello/          最小的转发 DLL 示例，附不开游戏的检查程序
tests/harness.cpp        21 个不开游戏的场景与性能测量，只用公开 ABI
tests/internal.cpp       异常保护、计时、队列溢出、姿态连续性
tests/game_script_test.lua      用模拟的 game 表测试游戏脚本
tests/models_test.lua    models.ini 的不开游戏的测试
tests/check.h            断言宏
tests/smoke.ps1          启动游戏，确认加载
tests/e2e/               进入真实战斗的实战测试：运行器、游戏内驱动、场景
demo/                    演示视频：录制脚本、逐帧数据、叠加层渲染
tools/install.ps1        安装、升级、卸载
tools/package.ps1        打包随模组发放的文件
tools/shape_from_brf.py  从 BRF 模型的碰撞体生成物理形状
tools/gen_forwards.py    从 Lua DLL 的导出表生成转发表
third_party/bullet3/     Bullet 3.25 的刚体部分源码（zlib 许可），静态编入 DLL
dist/x86、dist/x64       编译好的 DLL 与测试程序
docs/                    设计、核实表、风险、里程碑、能力与证据、安装与排错、发放与维护
```
