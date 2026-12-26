# Guide for AI agents and contributors

vphys adds rigid-body vehicle physics to Mount & Blade: Warband through WSE2. A C++ DLL does all the physics. Lua scripts inside the game pass commands and results between the game and the DLL. Scene props only display the result.

The detailed docs under `docs/` are in Chinese; `README.en.md` is the English overview.

## Where to start

Pick the row that matches the task. You do not need to read everything.

| Task | Read first |
|---|---|
| Understand how the engine gets into the game | [How it works](README.en.md#how-it-works) → `bridge/lua_bridge.cpp` |
| Connect another C++ library to WSE2 | [Build your own extension](README.en.md#build-your-own-extension) → `examples/hello/` → `include/vphys.h` → `bridge/` |
| Change how vehicles move or collide | [docs/design.md §3–§5](docs/design.md#固定步长) → `src/world.cpp`; parameters live in `config/vphys.ini` |
| Change controls, camera, sounds or damage | `lua/vphys_config.lua` → `lua/vphys_game.lua` |
| Add physics to another model | `config/models.ini`, `tools/shape_from_brf.py` |
| Find out whether the game engine can do something | [docs/verification.md](docs/verification.md). Each entry states how it was tested and what was observed. Do not assume anything that is not listed |
| Tune or debug | [docs/risks.md](docs/risks.md), [loading errors](docs/install.md#加载失败对照表) |

## Rules that must hold

1. The DLL alone decides where a vehicle is. Lua writes the position and rotation to the prop every frame and never the other way round. The game's own position is read only on registration, teleport, reset, mission restart, and when a distant vehicle wakes up.
2. The DLL never calls Lua, never touches game memory, and no `.exe` is modified. Events go into a queue that Lua empties after `step`.
3. Single-player only. `vp_init` requires the single-player flag and a player agent, and refuses to start without them.
4. The physics step is fixed at 1/120 s. Do not pass the frame time straight to Bullet.
5. The DLL interface uses only `extern "C"`, `__cdecl`, and structs of 4-byte fields. When a struct changes, also update its `static_assert`, `bridge/lua_bridge.cpp`, `lua/vphys_ffi.lua` and the API version.
6. Both 32-bit and 64-bit builds must compile and pass the tests.
7. Never call `require("vphys")` when `package.preload.vphys` is missing. WSE2 terminates the process and `pcall` cannot catch it.
8. Never call `dofile`, `loadfile` or `io.open` inside a Lua coroutine. WSE2 looks in the wrong folder or crashes; see V50 in [docs/verification.md](docs/verification.md#已核实).
9. No game or WSE2 files in this repository.

## Commands

These run without the game on macOS and Linux. They need CMake, Ninja and LuaJIT; the library ends in `.so` on Linux and `.dylib` on macOS.

```bash
cmake --preset host && cmake --build --preset host && ctest --preset host
```
```bash
cd lua && luajit ../tests/game_script_test.lua ../build/host/vphys_x64.so ../config/vphys.ini
```
```bash
cd lua && luajit ../tests/models_test.lua ../build/host/vphys_x64.so ../config/vphys.ini ../config/models.ini
```

Windows build with Visual Studio 2022. Repeat with `win-x86`:

```powershell
cmake --preset win-x64; cmake --build --preset win-x64; ctest --preset win-x64
```

Tests that launch the game:

```powershell
.\tests\smoke.ps1 -GameDir 'D:\Games\MountBlade Warband'
```
```powershell
.\tests\e2e\run.ps1 -GameDir 'D:\Games\MountBlade Warband'
```

`run.ps1` takes over the screen, mouse and keyboard, and has to run in a desktop session. Its exit code is 0 for pass, 1 for failure, 2 for an incomplete run. Options are listed in [docs/development.md](docs/development.md#测试).

## Conventions

- Comments say what the code does now. Add the reason only when it is not obvious.
- Use plain names. Say "position and rotation", "proxy DLL" or "game scripts" rather than project slang.
- `README.md` (Chinese) and `README.en.md` say the same things. Change both together.
- Measure a new engine fact before relying on it, then add it to `docs/verification.md` with the method, WSE2 version and bitness.
