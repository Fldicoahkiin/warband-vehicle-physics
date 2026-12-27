# 构建与测试

<a id="构建"></a>
## 构建

只使用、不改代码时不需要构建，`dist/` 里有编译好的 DLL。

**Windows**：Visual Studio 2022（含「使用 C++ 的桌面开发」）和 CMake 3.20 以上。Bullet 的源码在 `third_party/bullet3`，不用另外下载。

```powershell
cmake --preset win-x64; cmake --build --preset win-x64; ctest --preset win-x64
```

32 位把三处 `win-x64` 换成 `win-x86`。输出在 `build\x64\Release` 与 `build\x86\Release`。工具链的位数与预设不符时，配置阶段就会报错。

安装脚本默认用 `dist/`，要装自己编译的，加 `-BinDir`：

```powershell
.\tools\install.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native -BinDir .\build
```

**macOS 与 Linux**：只能编译物理部分，运行不需要游戏的测试。需要 CMake、Ninja 和 LuaJIT。

```bash
cmake --preset host && cmake --build --preset host && ctest --preset host
```

<a id="测试"></a>
## 测试

改动之后从上往下跑。前三种不需要游戏，CI 只跑这三种，其中物理测试去掉 `budget`（性能）和 `soak`（模拟 30 分钟）：它们按实际耗时判定，在慢的或繁忙的机器上会误报。

| 测试 | 命令 | 检查什么 |
|---|---|---|
| 物理 | `ctest --preset win-x64` | 22 个场景：落地、驾驶、对撞、倾覆、质量比、形状、冻结、事件、性能、模拟 30 分钟；另有内部数据结构的测试 |
| 游戏脚本 | `game_script_test.lua` | 用模拟的引擎接口运行真正的游戏脚本 |
| 模型 | `models_test.lua` | 一份 ini 里的每个模型：能停稳、被撞会移动、有轮子的能开走 |
| 安装 | `tests\install_test.ps1` | 在临时目录里安装、添加载具、重复安装、卸载，检查编号表和文件还原。需要游戏目录，不启动游戏 |
| 启动 | `tests\smoke.ps1` | 启动游戏到主菜单，确认代理 DLL、物理引擎和脚本都已加载 |
| 实战 | `tests\e2e\run.ps1` | 自动开新战役、进入战斗、执行一个场景，按日志判断是否通过 |

`vphys_harness` 还能算任意两台载具相撞的结果，调自己的模型时用，见[外形决定碰撞的结果](custom-vehicles.md#外形与碰撞)。

两个 Lua 测试在 `lua/` 目录里运行，macOS 上库文件名以 `.dylib` 结尾：

```bash
cd lua && luajit ../tests/game_script_test.lua ../build/host/vphys_x64.so ../config/vphys.ini
```
```bash
cd lua && luajit ../tests/models_test.lua ../build/host/vphys_x64.so ../config/vphys.ini ../config/models.ini
```

安装测试和启动测试，后者要先安装：

```powershell
.\tests\install_test.ps1 -GameDir 'D:\Games\MountBlade Warband'
```
```powershell
.\tests\smoke.ps1 -GameDir 'D:\Games\MountBlade Warband'
```

<a id="实战测试"></a>
### 实战测试

```powershell
.\tests\e2e\run.ps1 -GameDir 'D:\Games\MountBlade Warband' -Scenario selftest
```

运行期间占用屏幕、鼠标和键盘，必须在桌面会话里执行。它把模组复制成 `Modules\vphys_e2e` 再测试，不改动原模组；测完把 `vphys.ini` 放回原样。返回 0 表示通过，1 表示有检查没通过，2 表示没有跑完。完整日志的路径写在输出的最后几行。

| 参数 | 可选值 |
|---|---|
| `-Scenario` | `selftest`：14 项自检。`keys`：用真实的键盘输入驾驶。`ram`：撞人和马。`soak`：长时间运行，配合 `-Seconds 1800`。`models`：逐个测试 `models.ini`。`custom`：示例载具的注册、坐姿、驾驶、上下车，以及能否挡住玩家，需要先[装好示例](custom-vehicles.md#先跑通示例)并加 `-Module vphys_vehicles`；再加 `-Outfit 9` 时玩家骑着马，只测能否挡住马 |
| `-Arch` | `x64`（默认）、`x86` |
| `-Battle` | `field` 野战（默认）。原版模组另有 `streets`、`ladder`、`belfry`、`sally`、`keep`、`raid`、`bandits`、`town` |
| `-Module` | 默认 `Native`。其他模组只能用 `-Battle field` |
| `-Outfit` | 进战场前给玩家穿上的装备，填原版的物品编号 |
| `-Scene`、`-Hour` | 录像用：战场的场景编号和时刻 |
| `-NewGameButton` | 主菜单「新游戏」按钮的位置，占窗口宽、高的比例。模组改过菜单布局时要给，Prophesy of Pendor 是 `0.144, 0.331` |
| `-BinDir` | 测试自己编译的 DLL 时传 `.\build` |
| `-ScenarioFile` | 执行自己写的场景，可以照 `tests/e2e/scenarios/ram.lua` 写 |

测试完删掉 `Modules\vphys_e2e` 即可。

<a id="目录"></a>
## 目录

```
README.md、README.en.md  总览
AGENTS.md                给 AI 与贡献者：阅读顺序、约束、命令
install.cmd              把游戏文件夹拖上来即可安装
include/vphys.h          DLL 接口：结构体、错误码、函数，字段注明单位与默认值
src/
  api.cpp                导出函数，检查参数，捕获异常
  world.{h,cpp}          物理世界：载具、驾驶、碰撞事件、倾覆、冻结、状态回退、人马检测
  pose.{h,cpp}           旋转的插值与角度连续化
  config.{h,cpp}         解析 ini，检查取值范围
  event_queue.h          事件的环形缓冲
bridge/
  lua_bridge.cpp         代理 DLL：转发调用，登记 vphys 模块
  lua_forwards.h         转发表，由 tools/gen_forwards.py 生成
lua/
  main.lua               入口
  vphys_game.lua         游戏脚本
  vphys_config.lua       设置
  vphys_selftest.lua     游戏内自检
  vphys_ffi.lua          备选的调用方式，供能用 ffi 的 Lua 环境
  msfiles/               操作码表
config/
  vphys.ini              物理参数，含三种自带载具
  models.ini             另外 29 种场景模型的形状
examples/
  hello/                 最小的代理 DLL，附不开游戏的检查程序
  vehicles/              自制载具示例：Blender 场景、生成脚本、坐姿动作、导出结果
tools/
  install.ps1            安装、更新、卸载
  add_vehicles.ps1       把自制载具装进编译好的模组
  blender_export.py      从 Blender 导出模型、碰撞体、物理参数和座位
  shape_from_brf.py      从已有的 BRF 碰撞体生成物理形状
  package.ps1            打包随模组发放的文件
  gen_forwards.py        从 Lua DLL 生成转发表
tests/                   物理、脚本、模型、安装、启动、实战测试
demo/                    演示视频的录制与合成
third_party/bullet3/     Bullet 3.25 的刚体部分源码
dist/x64、dist/x86       编译好的 DLL 与物理测试程序
docs/                    文档
```
