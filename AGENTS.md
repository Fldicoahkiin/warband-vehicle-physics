# Guide for AI agents and contributors

vphys adds vehicle physics to Mount & Blade: Warband through WSE2. A C++ DLL computes everything with the rigid-body dynamics of Bullet 3.25. Lua scripts inside the game pass commands and results between the game and the DLL. Scene props only display the result.

The detailed docs under `docs/` are in Chinese; `README.en.md` is the English overview. [docs/glossary.md](docs/glossary.md) maps Chinese terms to English ones.

## Where to start

Pick the row that matches the task. You do not need to read everything.

| Task | Read first |
|---|---|
| Understand how the engine gets into the game | [How it works](README.en.md#how-it-works) → `bridge/lua_bridge.cpp` |
| Connect another C++ library to WSE2 | [Build your own extension](README.en.md#build-your-own-extension) → `examples/hello/` → `include/vphys.h` → `bridge/` |
| Change how vehicles move or collide | [docs/design.md §3–§5](docs/design.md#固定步长) → `src/world.cpp`; parameters live in `config/vphys.ini` |
| Change controls, camera, sounds or damage | `lua/vphys_config.lua` → `lua/vphys_game.lua` |
| Give physics to a model the game already has | `config/models.ini`, `tools/shape_from_brf.py` |
| Turn a new model into a vehicle | [Add a vehicle from Blender](#add-a-vehicle-from-blender) → [docs/custom-vehicles.md](docs/custom-vehicles.md) |
| Record or edit the demo video | [demo/README.md](demo/README.md) |
| Find out whether the game engine can do something | [docs/verification.md](docs/verification.md). Each entry states how it was tested and what was observed. Do not assume anything that is not listed |
| Tune or debug | [docs/risks.md](docs/risks.md), [loading errors](docs/install.md#加载失败对照表) |

## Rules that must hold

1. The DLL alone decides where a vehicle is. Lua writes the position and rotation to the prop every frame and never the other way round. The game's own position is read only on registration, teleport, reset, mission restart, and when a distant vehicle wakes up.
2. The DLL never calls Lua, never touches game memory, and no `.exe` is modified. Events go into a queue that Lua empties after `step`.
3. Single-player only. `vp_init` requires the single-player flag and a player agent, and refuses to start without them.
4. The physics step is fixed at 1/120 s. Do not pass the frame time straight to Bullet.
5. The DLL interface (version 2.0) uses only `extern "C"`, `__cdecl`, and structs of 4-byte fields. When a struct changes, also update its `static_assert`, `bridge/lua_bridge.cpp`, `lua/vphys_ffi.lua` and the API version.
6. Both 32-bit and 64-bit builds must compile and pass the tests.
7. Never call `require("vphys")` when `package.preload.vphys` is missing. WSE2 terminates the process and `pcall` cannot catch it.
8. Never call `dofile`, `loadfile` or `io.open` inside a Lua coroutine. WSE2 looks in the wrong folder or crashes; see [V50](docs/verification.md#v50).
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
```bash
build/host/vphys_harness collide examples/vehicles/export/vphys_vehicles.ini vphys_ram vphys_wagon
```

Windows build with Visual Studio 2022. Repeat with `win-x86`:

```powershell
cmake --preset win-x64; cmake --build --preset win-x64; ctest --preset win-x64
```

`budget` and `soak` measure real time and can fail on a slow or busy machine; CI skips them.

Checks the installer in a temporary copy, without starting the game:

```powershell
.\tests\install_test.ps1 -GameDir 'D:\Games\MountBlade Warband'
```

Tests that launch the game:

```powershell
.\tests\smoke.ps1 -GameDir 'D:\Games\MountBlade Warband'
```
```powershell
.\tests\e2e\run.ps1 -GameDir 'D:\Games\MountBlade Warband'
```

`run.ps1` takes over the screen, mouse and keyboard, and has to run in a desktop session. Its exit code is 0 for pass, 1 for failure, 2 for an incomplete run. Options are listed in [docs/development.md](docs/development.md#测试).

## Add a vehicle from Blender

`examples/vehicles/` has seven finished vehicles to copy from. `build.py` generates `vehicles.blend`, `pose.py` generates the sitting animation, and `export/` holds the exported files.

1. **Scene.** One collection per vehicle, several per file if you like; the collection name becomes the vehicle name. Metres, front towards +Y, up is +Z, wheel bottoms at z = 0. Every mesh needs UVs. Material and texture names must be ASCII; texture sides must be powers of two.
2. **Markers.** Add empties to the collection and read them as follows:

   | Empty | Meaning |
   |---|---|
   | Display type Cube | Collision box. Scale is the half size; rotation is allowed |
   | Display type Sphere | Collision sphere, used as a wheel. Scale is the radius |
   | Named `origin` | The point on the ground that becomes the prop's origin. Without it the world origin is used, so vehicles in one file would have to overlap |
   | Named `com` | Centre of mass. Its height decides how easily the vehicle tips over |
   | Named `seat` | Where the driver's feet are. Custom properties: `animation` (`anim_vphys_sit` to sit), `distance`, `height` |

   1 to 16 shapes per vehicle, half size at least 0.05 m. Leave cargo beds hollow: a floor plus four side boards. Keep shapes away from the seat, or the game engine pushes the driver up.
3. **Parameters.** Custom property `mass` (kg) on the collection is required. Any other key of `[vehicle.*]` in `config/vphys.ini` can be set the same way.
4. **Export.** `blender -b my.blend -P tools/blender_export.py -- --out <folder> --name <pack>` writes the `.brf`, `.dds`, `.ini`, `vphys_vehicles.lua` and the registration lines. It stops with a message when something is missing.
5. **Check without the game.** `vphys_harness collide <ini> <attacker> <target> [offset]` prints how far the target tips, turns, lifts and moves at 3, 5, 7 and 9 m/s.
6. **Install.** `tools\add_vehicles.ps1 -GameDir <game> -From <folder> -NewModule <module>` copies a module and registers everything in the copy. Run the same command again to update it. The original module stays untouched; `vphys.ini` in the game folder is shared by all modules.
7. **Check in the game.** Enter a custom battle; `Modules\<module>\lua\vphys.log` says `N vehicles registered`. For an automated test write a scenario and pass it as `-ScenarioFile`; `tests/e2e/scenarios/custom.lua` shows how, but it only works with the seven example vehicles.

New entries go at the end of `scene_props`. Inserting one in the middle shifts the number of every later prop and breaks existing scenes and saves. Every vehicle prop needs `sokf_moveable`; see [V32](docs/verification.md#v32).

## Conventions

- Comments say what the code does now. Add the reason only when it is not obvious.
- Use the terms in [docs/glossary.md](docs/glossary.md). Say "position and rotation", "proxy DLL" or "game scripts" rather than project slang.
- `README.md` (Chinese) and `README.en.md` say the same things. Change both together.
- Docs describe how things are now. History belongs in commit messages.
- Cite outside sources as `[n]` and list them in `docs/references.md` with what each supports.
- Measure a new engine fact before relying on it, then add it to `docs/verification.md` with the method, WSE2 version and bitness.
