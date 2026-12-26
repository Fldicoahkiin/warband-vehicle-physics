# 给 AI 与贡献者

vphys 给《骑马与砍杀：战团》WSE2 加上载具刚体物理。C++ DLL 负责全部物理，Lua 只搬运数据，场景 prop 只负责显示。

## 阅读顺序

按任务选，不必全读。

| 任务 | 先读 |
|---|---|
| 弄懂怎么接进游戏 | [README 技术原理](README.md#技术原理) → `bridge/lua_bridge.cpp` |
| 把别的 C++ 库接进 WSE2 | [README 照着做一个自己的扩展](README.md#自己的扩展) → `include/vphys.h` → `src/api.cpp` → `bridge/` |
| 改物理行为 | [设计 §3～§5](docs/design.md#固定步长) → `src/world.cpp`，参数在 `config/vphys.ini` |
| 改游戏内表现、按键、伤害 | `lua/vphys_config.lua` → `lua/vphys_glue.lua` |
| 判断引擎能不能做某件事 | [核实表](docs/verification.md)。每条都写了验证方法与实测结果，没有列入的不要当作事实 |
| 调参、排错 | [风险与调参](docs/risks.md)、[加载失败对照表](README.md#加载失败对照表) |

## 不能破坏的约束

1. 载具位姿只由 DLL 决定。Lua 每帧把它写回 prop，不反向同步；从游戏读位姿只发生在注册、传送、扶正、任务重开和离场唤醒。
2. DLL 不调用 Lua，不访问游戏内存，不修改 exe。事件进队列，由 Lua 在 `step` 之后取走。
3. 只在单机任务中启动。`vp_init` 要求传入单机标志和玩家实体，缺一不可。
4. 固定步长 1/120 s。不要把画面帧的 dt 直接传给 Bullet。
5. ABI 只用 `extern "C"`、`__cdecl`、4 字节字段的结构体。改结构体要同时更新 `static_assert`、桥、`lua/vphys_ffi.lua` 和接口版本。
6. 32 位和 64 位都要编译通过并跑过测试。
7. `package.preload.vphys` 不存在时不能调用 `require("vphys")`，WSE2 会直接结束进程。
8. 不要在 Lua 协程里调用 `dofile`、`loadfile`、`io.open`，WSE2 会找错目录或崩溃，见 [核实表 V50](docs/verification.md#已核实)。
9. 仓库里不放游戏或 WSE2 的文件。

## 命令

不需要游戏，macOS 与 Linux 上（需要 CMake、Ninja、LuaJIT；Linux 的库后缀是 `.so`）：

```bash
cmake --preset host && cmake --build --preset host && ctest --preset host
```
```bash
cd lua && luajit ../tests/glue_test.lua ../build/host/vphys_x64.dylib ../config/vphys.ini
```

Windows 上编译成品（Visual Studio 2022），`win-x64` 换成 `win-x86` 再来一遍：

```powershell
cmake --preset win-x64; cmake --build --preset win-x64; ctest --preset win-x64
```

需要游戏的两层见 [README 测试](README.md#测试)。端到端测试会占用屏幕、鼠标和键盘。

## 写法

- 注释写代码现在做什么；原因只在不显然时写。
- 文档写成给使用者看的现状，结论附可复现的数字。
- 新的引擎事实先实测，再加进核实表，写明验证方法、WSE2 版本与位数。
