<picture>
  <source media="(max-width: 640px) and (prefers-color-scheme: dark)" srcset="docs/assets/hero-en-dark-narrow.svg">
  <source media="(max-width: 640px)" srcset="docs/assets/hero-en-light-narrow.svg">
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-en-dark.svg">
  <img alt="vphys: vehicle physics for Warband WSE2. Two wireframe carts collide and one is flipped over" src="docs/assets/hero-en-light.svg" width="100%">
</picture>

[中文](README.md) · **English** · [Demo video](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases) · [Make your own vehicle](docs/custom-vehicles.md) · [Guide for AI agents](AGENTS.md)

vphys gives the carts in Mount & Blade: Warband (WSE2) real physics: weight, inertia, and collisions you can feel. Drive them, crash them, tip them over, pile them up, run people and horses down. It works with your own models too. Single-player only.

The simulation runs in a separate C++ DLL built on the rigid-body dynamics of Bullet 3.25, which treats a cart as an object that never deforms and works out its motion from mass, inertia and forces. Lua scripts hand the result to the game for display.

![A side impact at normal speed, then in slow motion with collision shapes, impulse and tilt](docs/assets/tumble.webp)

This is a clip from the [demo video](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases). Every event plays at normal speed first, then in slow motion with collision shapes, centre of mass, speed, impulse, tilt and the time each frame takes to compute. On-screen text is in Chinese.

| You want to | Go to |
|---|---|
| Install it and drive | [Quick start](#quick-start) |
| Drive and crash your own model | [Make your own vehicle](docs/custom-vehicles.md) (Chinese; the tools are the same) |
| Use it in your module | [Use it in your own module](#use-it-in-your-own-module) |
| See how the DLL gets into the game, and connect another C++ library the same way | [How it works](#how-it-works), [Build your own extension](#build-your-own-extension) |

## Quick start

1. Install [WSE2](https://github.com/Ruslan-700/WSE2-Releases/releases) in Warband.
2. Download this repository, or the archive from the [release page](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases), and unpack it.
3. Drag your Warband folder onto `install.cmd`.
4. Start `mb_warband_wse2_x64.exe` and enter a custom battle in battle mode. Four vehicles stand in front of you.

| Key | Numpad | Action |
|---|---|---|
| `V` | `+` | Board the nearest vehicle; press again to get off |
| `W` `S` `A` `D` | `8` `2` `4` `6` | Forward, backward, left, right |
| `Space` | `5` | Brake |
| `B` | `0` | Set an overturned vehicle upright |

While you are on a vehicle these keys only control the vehicle, and your character stays put. On horseback `W` `S` `A` `D` still control the horse, so use the numpad to steer a vehicle remotely. Change the keys under `foot_keys` and `keys` in `vphys_config.lua`.

You get one prison cart (2400 kg, slow, shoves other vehicles aside), two carts (450 kg, the fastest at about 8 m/s) and one handcart (120 kg, the tightest turns). Enemies hit at more than 3 m/s are knocked down, and the faster you go the more it hurts.

If nothing happens, read the log `Modules\Native\lua\vphys.log` and look it up in the [table of loading errors](docs/install.md#加载失败对照表). For other modules, updates and removal see [Install and troubleshoot](docs/install.md) (both in Chinese).

Tested in game on WSE2 1.1.4.6, 1.1.5.0, 1.1.5.7, 1.1.5.8 and 1.1.5.9 (64-bit and 32-bit) and 1.1.1.8 (32-bit only), with Native, Prophesy of Pendor and Viking Conquest.

## How it works

### Is this DLL injection?

No. It is a **proxy DLL**. WSE2 already loads its own Lua runtime, `lua5164.dll`, at startup. The installer puts our DLL of the same name in its place. It passes every call on to the original, which is kept under another name, and registers one extra Lua module.

<picture>
  <source media="(max-width: 640px) and (prefers-color-scheme: dark)" srcset="docs/assets/flow-en-dark-narrow.svg">
  <source media="(max-width: 640px)" srcset="docs/assets/flow-en-light-narrow.svg">
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/flow-en-dark.svg">
  <img alt="Loading: the exe loads lua5164.dll through its import table. That proxy forwards calls to the renamed original and loads the physics engine vphys_x64.dll. The Lua game script sends throttle and steering, gets back position, rotation and events, and writes them to the prop in the scene" src="docs/assets/flow-en-light.svg" width="100%">
</picture>

| | Process injection | Memory patching | Proxy DLL (this project) |
|---|---|---|---|
| Who loads the DLL | An outside program, into a running process | Usually injected first | Windows, from the exe's import table |
| Changes the exe or game memory | Yes | Yes | No |
| Depends on function addresses | Varies | Yes, breaks with every version | No, only on Lua's public C API |
| Undo | Quit the game | Quit the game | Delete the proxy, rename the original back |

What security people call "DLL hijacking" relies on the same loading rule: the folder of the exe is searched before the system folders [\[3\]](docs/references.md#ref-3). The difference is that you install this one yourself, its source is public, and you can undo it at any time.

### How it loads

1. **Forwarding is free.** The proxy's export table points straight at the original, for example `lua_pushnumber=lua5164_wse2.lua_pushnumber` [\[1\]](docs/references.md#ref-1). No extra function runs in between.
2. **Only one function is replaced.** `luaL_openlibs` opens the standard libraries as usual, then registers `vphys` in `package.preload` [\[7\]](docs/references.md#ref-7). No script has run yet at that point.
3. **The engine loads on first use.** When a script first calls `require("vphys")`, the proxy loads `vphys_x64.dll` and checks its API version.
4. **All other limits stay.** Scripts gain exactly one module, `vphys`, and still cannot load arbitrary DLLs.

A proxy is necessary because WSE2 disables `ffi`, `package.loadlib` and the loading of C modules; see [V3–V6](docs/verification.md#v3).

### What happens every frame

```
Mission start   sample ground and buildings ─▶ heightfield and static boxes ─▶ register vehicles, reading each pose once

Every frame     keys ─▶ control()   throttle, steering, brake
                step(dt)            0–8 steps of 1/120 s: driving forces → collisions → overturn check
                state()  ─▶ scene   write position and rotation to the vehicle in the game
                agents() ─▶ DLL     nearby people and horses, to find out who was hit
                poll()   ─▶ Lua     events such as collision or overturned: sounds, dust, damage
```

| Decision | Reason |
|---|---|
| Only the DLL decides position and rotation; one-way write every frame | If both sides could write, they would overwrite each other. [Design §5.1](docs/design.md#单向写回) |
| Ground and buildings are sampled into a heightfield and static boxes when the mission starts | Warband's scene props do not collide physically with each other and tell scripts nothing. [Design §4.2](docs/design.md#碰撞几何来源) |
| Fixed time step | Results do not depend on frame rate [\[4\]](docs/references.md#ref-4). [Design §3](docs/design.md#固定步长) |
| Rotation is written as a matrix, not Euler angles | Nothing jumps when a vehicle rolls past 90° or 180°. [Design §5.2](docs/design.md#姿态连续性) |
| Forces act directly on the body; wheels are spheres | Carts have no suspension, and a wheel sliding sideways catches the ground, so vehicles roll over naturally. [Design §5.3](docs/design.md#驱动模型) |
| Events are queued and collected by Lua after the step | Calling a script in the middle of the computation would corrupt the physics engine's state. [Design §6](docs/design.md#事件) |

With 16 vehicles all moving, a frame costs 207 µs (64-bit, Ryzen 5 5600). Vehicles at rest go to sleep, and those more than 120 m from the player are frozen.

## Build your own extension

The same method connects any C++ library to WSE2. Start from the smallest example: [examples/hello](examples/hello) adds a Lua module called `hello` with a single 73-line C++ file and has nothing to do with physics.

| File | Contents |
|---|---|
| `hello_bridge.cpp` | The proxy DLL. Registers `hello` with one function, `hello.add(a, b)` |
| `host.cpp` | A small program that checks the proxy without starting the game |
| `main.lua` | How to call it from the game |

It is built along with the project (see [Build and test](#build-and-test)). **Copy** WSE2's original `lua5164.dll` into `build\x64\hello\Release` under the name `lua5164_wse2.dll`, and check the proxy without the game. If vphys is installed, the original is already called `lua5164_wse2.dll` in the game folder; copy that one:

```powershell
.\build\x64\hello\Release\hello_host.exe .\build\x64\hello\Release\lua5164.dll "return require('hello').add(2, 3) == 5"
```

Then try it in the game:

1. If vphys is installed, uninstall it first; both use the same file name.
2. Rename `lua5164.dll` in the game folder to `lua5164_wse2.dll` and copy in the `lua5164.dll` you built.
3. Put `main.lua` in `Modules\<module>\lua\`. WSE2 runs this file of the active module at startup.
4. Start `mb_warband_wse2_x64.exe --module <module>`. A `hello.txt` appears in the same folder.
5. To undo, delete the DLL you built and rename the original back.

Once that works, replace `add` with your own functions. For a handful of functions, this one DLL is all you need.

### Larger libraries: a separate DLL

This project is built that way. The proxy only loads and converts arguments; the physics lives in `vphys_x64.dll` and can be updated without touching the proxy. Start from `bridge/lua_bridge.cpp`:

| Where | Change to |
|---|---|
| `#include "vphys.h"` | Your header |
| `VPHYS_FUNCTIONS` | The list of your exported functions, looked up one by one at load time |
| `load_vphys()` | Your DLL and config file names; replace `vp_api_version` with your own version check |
| `failure()` | How to get the error text; here it is `vp_last_error` |
| `l_init`, `l_step` and so on | Your binding functions |
| The table in `l_open()` | Names mapped to binding functions. Anything not listed does not exist in Lua |
| `bridge_openlibs()` | The module name `vphys` |
| `CMakeLists.txt` | Target names and source files |

A binding function reads arguments and pushes results with the Lua C API:

```cpp
// focus(x, y, z)
int __cdecl l_focus(lua_State* L) {
    const float at[3] = {number(L, 1), number(L, 2), number(L, 3)};
    return success(L, vp.vp_focus_set(at));   // on failure returns nil, code, message
}
```

For your DLL's interface, follow `include/vphys.h`: export only `extern "C"` functions; use fixed-size fields, and start every struct the caller fills in with its own size; return error codes from functions that can fail; let no C++ exception leave the DLL; link the C runtime statically (`/MT`); provide a function that returns the interface version.

You rarely need to regenerate the **forwarding table**. `bridge/lua_forwards.h` is the union of the exports of the 32-bit and 64-bit originals and covers every WSE2 version listed as tested above. If a newer WSE2 adds functions and the installer reports them missing, see [Support a new WSE2 version](docs/distribution.md#适配新的-wse2-版本).

The **installer** `tools/install.ps1` hard-codes this project's file names. The parts worth reusing are keeping the original under another name, comparing export tables, and uninstalling from a recorded list.

### The Lua side

- **Entry point**: `Modules\<module>\lua\main.lua`, run once at startup.
- **Every frame**: `game.addTrigger("mst_template", 0, 0, 0, fn)`; interval 0 means every frame. Trigger -19 fires before a mission starts and -20 after, which suits cleanup and setup.
- **Engine operations**: `game.operation_name(...)`, numbered in `lua\msfiles\header_operations.py`. The numbers of props, sounds and so on are in `game.const`, read from the `ID_*.py` files next to it. The installer generates those from the module's text files.
- **Check before you require**: if a module is missing, WSE2's `require` ends the process, and `pcall` cannot catch it:

  ```lua
  if package.preload.vphys then
      local native = require("vphys")
  end
  ```

Three things to watch for:

- A game folder can hold only one `lua5164.dll`. If two extensions both want it, merge them into one proxy that registers two modules.
- Updating WSE2 overwrites the proxy. Install again afterwards.
- Bitness must match: a 64-bit exe loads only 64-bit DLLs.

## Use it in your own module

1. Run `.\tools\install.ps1 -GameDir '<game folder>' -Module <module>`.
2. In `Modules\<module>\lua\vphys_config.lua`, add mission templates to `templates` to choose the battles it runs in. Those of the native campaign are listed [below](#native-campaign-templates).
3. In `vehicles`, say which prop is which kind of vehicle, and set `demo.count` to 0 so the demo carts no longer appear.
4. The vehicle model can come from three places:

| Source | What to do |
|---|---|
| Models from Native and Prophesy of Pendor | Copy one of the 29 ready-made sections from `config/models.ini`; see [below](#ready-made-models) |
| A model your module already has, with a collision body | Generate a section from its BRF with `tools/shape_from_brf.py`, then adjust the centre of mass and the heading; see [below](#generate-parameters-from-a-brf) |
| A new model of your own | [Make your own vehicle](docs/custom-vehicles.md): place markers in Blender, export with `tools/blender_export.py`, install with `tools/add_vehicles.ps1`. Seven example vehicles are included |

![Example vehicles in the game: crate, log, flatbed, tower, ram, wedge and wagon](docs/images/custom-vehicles.jpg)

Give vehicle props the `sokf_moveable` flag in `module_scene_props.py`. The installer adds it where it is missing, but recompiling the module removes it again.

### Generate parameters from a BRF

Find the model's line in `scene_props.txt`; the name starting with `bo_` is its collision body. The `.brf` that contains it is in the resource folder of the module or the game. For example, to make a 120 kg section for the native handcart, with `--wheels` because it has wheels:

```bash
python3 tools/shape_from_brf.py workshops.brf bo_winery_wine_cart_small_empty my_cart 120 --wheels
```

Copy the resulting `[vehicle.my_cart]` into `vphys.ini` and add `spr_prop_name = "my_cart"` to `vehicles` in `vphys_config.lua`.

### Control vehicles from script

Edit `Modules\<module>\lua\main.lua` and replace the line `dofile("vphys_game.lua").attach()` written by the installer:

```lua
local vphys = dofile("vphys_game.lua").attach()

vphys.on_event(function(name, vehicle, other, event)
    if name == "overturned" then vphys.log("prop", vehicle.prop, "overturned") end
    -- for people and horses name is "collision", event.agent is the agent, event.value the vehicle's own speed at impact
end)
```

During a battle you can call:

| Function | Effect |
|---|---|
| `vphys.register(prop, "cart")` | Register a prop spawned by script; the second argument is the vehicle type |
| `vphys.unregister(prop)` | Stop managing it |
| `vphys.control(prop, throttle, steer, brake)` | In [-1, 1], [-1, 1], [0, 1]; positive steer turns right |
| `vphys.teleport(prop, pos, vx, vy, vz)` | Move it, optionally with a starting velocity |
| `vphys.reset(prop)` | Set it upright where it is |
| `vphys.drive(prop)` | Put the player on it; `nil` to get off |

- Move vehicles with `teleport`, not with `prop_instance_set_position`: the next frame overwrites it. Pick a spot at least 5 m from other vehicles; overlapping ones are thrown apart.
- Call `unregister` before hiding a vehicle with `scene_prop_fade_out`. A faded prop still exists and would leave an invisible obstacle.
- Do not read files inside a Lua coroutine (`dofile`, `loadfile`, `io.open`), and do not call `attach()` in one. WSE2 crashes; see [V50](docs/verification.md#v50).

### Native campaign templates

| Battle | Template |
|---|---|
| Field | `mst_lead_charge` |
| Siege: ladders, siege tower, defenders' sally | `mst_castle_attack_walls_ladder`, `mst_castle_attack_walls_belfry`, `mst_castle_attack_walls_defenders_sally` |
| Streets, after the walls fall | `mst_besiege_inner_battle_town_center` |
| Castle hall; cramped, better left out | `mst_besiege_inner_battle_castle` |
| Village: raid, bandits | `mst_village_raid`, `mst_village_attack_bandits` |
| Town fight | `mst_town_fight` |

All were tested in campaigns on the 64-bit exe; see [V31](docs/verification.md#v31) and [V40](docs/verification.md#v40).

### Ready-made models

| Kind | Models |
|---|---|
| Can be driven | Three wine carts, two siege towers |
| Can be pushed and tipped over | Wheelbarrow, three kinds of catapult, barrels, wheel, small boat, six ships |
| From Prophesy of Pendor | Bathtub, cauldron, throne, long table, two statues, fruit basket |

## Build and test

On Windows with Visual Studio 2022 and CMake:

```powershell
cmake --preset win-x64; cmake --build --preset win-x64; ctest --preset win-x64
```

The physics part also builds and tests on macOS and Linux. Further tests start the game, enter a battle and check the results; see [Build and test](docs/development.md) (Chinese) or the short list in [AGENTS.md](AGENTS.md#commands).

## Documentation

The detailed documents are in Chinese.

| Document | Contents |
|---|---|
| [Make your own vehicle](docs/custom-vehicles.md) | Every step from Blender to the game, with seven examples |
| [Install and troubleshoot](docs/install.md) | Install, update, remove; what to check when loading fails |
| [Tuning and known risks](docs/risks.md) | Adjusting the feel; where to look first when something is wrong |
| [Design](docs/design.md) | Architecture, algorithms, DLL interface, notes on Bullet |
| [Verified engine behaviour](docs/verification.md) | What Warband and WSE2 can and cannot do, and how each was tested |
| [Milestones and measurements](docs/milestones.md) | Order of work, pass criteria, performance and long-run data |
| [Features and evidence](docs/evidence.md) | Where each feature lives and how to check it again |
| [Build and test](docs/development.md) | Building, testing, folder layout |
| [Distribution and maintenance](docs/distribution.md) | Shipping with a module, supporting new WSE2 versions |
| [Glossary](docs/glossary.md) | Chinese and English terms |
| [References](docs/references.md) | External sources and what each supports |
| [How the demo video is made](demo/README.md) | Recording and compositing |

## License

[MIT](LICENSE), including the models and textures of the example vehicles. The bundled Bullet 3.25 is under the zlib license; see [THIRD_PARTY.md](THIRD_PARTY.md). This repository contains no game or WSE2 files and is not affiliated with TaleWorlds or the author of WSE2.
