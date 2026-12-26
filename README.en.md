<picture>
  <source media="(max-width: 640px) and (prefers-color-scheme: dark)" srcset="docs/assets/hero-en-dark-narrow.svg">
  <source media="(max-width: 640px)" srcset="docs/assets/hero-en-light-narrow.svg">
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-en-dark.svg">
  <img alt="vphys: rigid-body vehicles for Warband WSE2. Two wireframe carts collide and one is flipped over" src="docs/assets/hero-en-light.svg" width="100%">
</picture>

[中文](README.md) · **English** · [Demo video](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases) · [Guide for AI agents](AGENTS.md)

vphys turns the carts in Mount & Blade: Warband (WSE2) into real rigid bodies. You can drive them, crash them, roll them, pile them up, and run people over. A separate C++ DLL built on Bullet 3.25 does the physics, and Lua writes the result back into the game. Single-player only.

WSE2's Lua cannot load DLLs. This repository gets around that in under a hundred lines, and the method works for any C++ library: see [Build your own extension](#build-your-own-extension).

![A side impact at normal speed, then in slow motion with collision shapes, impulse and tilt](docs/assets/tumble.webp)

This is one clip from the [demo video](https://github.com/Fldicoahkiin/warband-vehicle-physics/releases). The full version is 3 min 20 s with 18 events. Each plays at normal speed first, then in slow motion with collision shapes, centre of mass, speed, impulse, tilt and solver state. On-screen text is in Chinese.

## Quick start

1. Download this repository, and install [WSE2](https://github.com/Ruslan-700/WSE2-Releases/releases) in your game first.
2. Drag your Warband folder onto `install.cmd`.
3. Start `mb_warband_wse2_x64.exe` and enter a custom battle in battle mode. Four vehicles appear in front of you.

| Numpad key | Action |
|---|---|
| `+` | Board the nearest vehicle; press again to get off |
| `8` `2` `4` `6` | Forward, backward, left, right |
| `5` | Brake |
| `0` | Set an overturned vehicle upright |

You get one prison cart (2400 kg, slow, shoves other vehicles aside), two carts (450 kg, the fastest at about 8 m/s) and one handcart (120 kg, the tightest turns). Enemies hit at more than 3 m/s are knocked down and hurt.

For other modules, install from the command line and pass the module's folder name as `-Module`. Add `-Uninstall` to restore everything:

```powershell
.\tools\install.ps1 -GameDir 'D:\Games\MountBlade Warband' -Module Native
```

If nothing happens, read the first line of `Modules\<module>\lua\vphys.log` and look it up in the [table of loading errors](docs/install.md#加载失败对照表) (Chinese).

Tested in game on WSE2 1.1.5.9 and 1.1.5.8 (64-bit and 32-bit) and 1.1.1.8 (32-bit), and in Prophesy of Pendor and Viking Conquest.

## How it works

### Is this DLL injection?

No. It is a **proxy DLL**. WSE2 already loads its own Lua runtime, `lua5164.dll`, at startup. We put a DLL with the same name in its place, pass every call on to the renamed original, and register one extra Lua module along the way.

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

### How it loads

1. **Forwarding is free.** The proxy's export table points straight at the original, for example `lua_pushnumber=lua5164_wse2.lua_pushnumber`. The system loader resolves it, so no extra function runs.
2. **Only one function is replaced.** `luaL_openlibs` opens the standard libraries as usual, then registers `vphys` in `package.preload`. No script has run yet at that point.
3. **The engine loads on first use.** WSE2 runs `Modules\<module>\lua\main.lua`. When it first calls `require("vphys")`, the proxy loads `vphys_x64.dll` and checks its API version.
4. **The other sandbox limits stay.** Scripts gain exactly one module and still cannot load arbitrary DLLs.

A proxy is necessary because WSE2 disables `ffi`, `package.loadlib` and the C module loaders. Entries V3–V6 in the [verification table](docs/verification.md#已核实) show how each was tested.

### What happens every frame

```
Mission start   sample ground and buildings ─▶ ground grid and fixed boxes ─▶ register vehicles, reading each prop once

Every frame     keys ─▶ control()   throttle, steering, brake
                step(dt)            0–8 physics steps of 1/120 s: drive → collide → check for overturning → interpolate
                state()  ─▶ prop    write position and rotation
                agents() ─▶ DLL     nearby people and horses, to find out who was hit
                poll()   ─▶ Lua     events such as collision or overturned: sounds, dust, damage
```

| Decision | Reason |
|---|---|
| Only the DLL decides position and rotation; one-way write every frame | If both sides could write, they would overwrite each other. [Design §5.1](docs/design.md#单向写回) |
| Ground and buildings are sampled into a grid and fixed boxes at mission start | Warband props do not collide physically with each other and send no callbacks. [Design §4.2](docs/design.md#碰撞几何来源) |
| Forces act directly on the body, with no raycast suspension | No jitter at speed; wheels catch when sliding sideways, so vehicles roll naturally. [Design §5.3](docs/design.md#驱动模型) |
| Fixed time step, rotation written as a matrix | Results do not depend on frame rate, and nothing jumps past 90° or 180°. [Design §3](docs/design.md#固定步长) |
| Events are queued and collected by Lua after the step | Calling Lua during solving would corrupt the solver's state. [Design §6](docs/design.md#事件) |

With 16 vehicles all moving, a frame costs 207 µs (64-bit, Ryzen 5 5600). Vehicles at rest go to sleep, and those more than 120 m from the player are paused.

## Build your own extension

Start from the smallest example. [examples/hello](examples/hello) adds a Lua module called `hello` to WSE2 with a single 73-line C++ file and has nothing to do with physics.

| File | Contents |
|---|---|
| `hello_bridge.cpp` | The proxy DLL. Registers `hello` with one function, `hello.add(a, b)` |
| `host.cpp` | A small program that checks the proxy without starting the game |
| `main.lua` | How to call it from the game |

It is built along with the project (see [Build and test](#build-and-test)). Rename WSE2's original to `lua5164_wse2.dll`, copy it into `build\x64\hello\Release`, and check the proxy without the game:

```powershell
.\build\x64\hello\Release\hello_host.exe .\build\x64\hello\Release\lua5164.dll "return require('hello').add(2, 3) == 5"
```

Then try it in the game:

1. Back up `lua5164.dll` in the game folder. If vphys is installed, uninstall it first; both use the same file name.
2. Rename the original to `lua5164_wse2.dll` and copy in the `lua5164.dll` you built.
3. Put `main.lua` in `Modules\<module>\lua\`. WSE2 runs this file of the active module at startup; it is where your Lua code begins.
4. Start `mb_warband_wse2_x64.exe --module <module>`. A `hello.txt` appears in the same folder. To undo, delete the proxy and rename the original back.

Once that works, replace `add` with your own functions. For a handful of functions, this one DLL is all you need.

### Larger libraries: a separate engine DLL

This project is built that way. The proxy only loads and binds; the physics lives in `vphys_x64.dll` and can be updated on its own. Start from `bridge/lua_bridge.cpp`:

| Where | Change to |
|---|---|
| `#include "vphys.h"` | Your header |
| `VPHYS_FUNCTIONS` | The list of your exported functions, looked up one by one at load time |
| `load_vphys()` | Your DLL and config file names; replace `vp_api_version` with your own version check |
| `failure()` | How to get the error text; here it is `vp_last_error` |
| `l_init`, `l_step` and so on | Your binding functions |
| The table in `l_open()` | Names mapped to binding functions. Anything not listed does not exist in Lua |
| `bridge_openlibs()` | The module name `vphys` |
| `CMakeLists.txt` | Engine target name and source files |

A binding function reads arguments and pushes results with the Lua C API:

```cpp
// focus(x, y, z)
int __cdecl l_focus(lua_State* L) {
    const float at[3] = {number(L, 1), number(L, 2), number(L, 3)};
    return success(L, vp.vp_focus_set(at));   // on failure returns nil, code, message
}
```

The easiest interface to follow is `include/vphys.h`: export only `extern "C"` functions, use fixed-size fields, start caller-sized structs with `struct_size`, return error codes from functions that can fail, let no exception leave the DLL, link the C runtime statically (`/MT`), and provide a function that returns the API version.

You do not need to regenerate **`bridge/lua_forwards.h`**. It is the union of the 32-bit and 64-bit exports and covers WSE2 1.1.1.8 to 1.1.5.9. Regenerate it only when a newer WSE2 adds exports and the installer reports missing functions; the command is in [docs/distribution.md](docs/distribution.md#适配新的-wse2-版本).

**`tools/install.ps1`** is written for this project and hard-codes file names. The parts worth reusing are renaming the original, comparing export tables, and uninstalling from a recorded list. The engine name is in `$t.Engine`, the script lists are `$scripts` and `$optional`, and only vehicles need the `scene_props.txt` handling.

### The Lua side

- **Entry point**: `Modules\<module>\lua\main.lua`, run once at startup.
- **Every frame**: `game.addTrigger("mst_template", 0, 0, 0, fn)`; interval 0 means every frame. Trigger -19 fires before a mission starts and -20 after, which suits cleanup and setup.
- **Engine operations**: `game.operation_name(...)`, numbered in `lua\msfiles\header_operations.py`. Constants for props, sounds and so on are in `game.const`, read from the `ID_*.py` files next to it. The installer generates those from the module's text files.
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

1. In `vphys_config.lua`, add your mission templates to `templates`, map prop names to vehicle types in `vehicles`, and set `demo.count` to 0. Templates for the native campaign are listed [below](#native-campaign-templates).
2. In `module_scene_props.py`, give the vehicle props the `sokf_moveable` flag. The installer adds it where it is missing, but recompiling the module removes it again.
3. Add a `[vehicle.<type>]` section for the model to `vphys.ini`. Copy one of the [ready-made models](#ready-made-models), or generate one from the collision body in a BRF file with `tools/shape_from_brf.py` and then adjust `com` and `heading`.
4. To control vehicles from script, edit `Modules\<module>\lua\main.lua` and replace the line `dofile("vphys_game.lua").attach()` written by the installer:

```lua
local vphys = dofile("vphys_game.lua").attach()

vphys.on_event(function(name, vehicle, other, event)
    if name == "overturned" then vphys.log("prop", vehicle.prop, "overturned") end
    -- for people and horses name is "collision", event.agent is the agent, event.value the vehicle's own speed
end)
-- while a mission is running:
-- vphys.register(prop, "cart")                register a prop spawned by script
-- vphys.control(prop, throttle, steer, brake) in [-1,1], [-1,1], [0,1]; positive steer turns right
-- vphys.teleport(prop, pos, vx, vy, vz)       move it, optionally with a starting velocity
-- vphys.reset(prop)                           set it upright where it is
-- vphys.drive(prop)                           put the player on it; nil to get off
-- vphys.unregister(prop)
```

- The DLL owns the position of vehicle props. Move them with `teleport`, not with `prop_instance_set_position`.
- Call `unregister` before hiding a vehicle with `scene_prop_fade_out`. A faded prop still exists and would leave an invisible obstacle.
- Do not call `dofile`, `loadfile` or `io.open` inside a Lua coroutine: WSE2 looks in the wrong folder or crashes. `attach()` reads files, so call it outside coroutines too.

### Native campaign templates

| Battle | Template |
|---|---|
| Field | `mst_lead_charge` |
| Siege: ladders, siege tower, sally | `mst_castle_attack_walls_ladder`, `mst_castle_attack_walls_belfry`, `mst_castle_attack_walls_defenders_sally` |
| After the walls fall: streets, keep | `mst_besiege_inner_battle_town_center`, `mst_besiege_inner_battle_castle` (indoors and cramped; better left out) |
| Village: raid, bandits | `mst_village_raid`, `mst_village_attack_bandits` |
| Town fight | `mst_town_fight` |

### Ready-made models

`config/vphys.ini` has the prison cart, cart and handcart. `config/models.ini` has 29 more; copy the sections you need:

| Kind | Models |
|---|---|
| Can be driven | Three wine carts, two siege towers |
| Can be pushed and tipped over | Wheelbarrow, catapult, mangonel, trebuchet, barrels, wheel, small boat, six ships |
| From Prophesy of Pendor | Bath, cauldron, throne, long table, two statues, fruit basket |

## Build and test

On Windows with Visual Studio 2022 and CMake:

```powershell
cmake --preset win-x64; cmake --build --preset win-x64; ctest --preset win-x64
```

The physics also builds and tests on macOS and Linux. Two more test levels start the game: one checks that everything loads, the other starts a campaign, enters a battle and checks the results. Commands are in [AGENTS.md](AGENTS.md#commands).

## Documentation

The detailed documents are in Chinese: [installation and errors](docs/install.md), [design](docs/design.md), [what WSE2 can and cannot do](docs/verification.md), [risks and tuning](docs/risks.md), [milestones and measurements](docs/milestones.md), [features and evidence](docs/evidence.md), [build and test](docs/development.md), [distribution](docs/distribution.md), [how the demo video is made](demo/README.md).

## License

[MIT](LICENSE). The bundled Bullet 3.25 is under the zlib license; see [THIRD_PARTY.md](THIRD_PARTY.md). This repository contains no game or WSE2 files and is not affiliated with TaleWorlds or the author of WSE2.
