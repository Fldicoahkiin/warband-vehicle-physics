#include <cmath>
#include <memory>
#include <string>
#include <thread>

#include "config.h"
#include "vphys.h"
#include "world.h"

namespace {

std::unique_ptr<vphys::World> g_world;
std::thread::id g_owner;
std::string g_error;

int32_t fail(int32_t result, const char* detail) {
    g_error = detail;
    return result;
}

int32_t report(int32_t result) {
    if (result < 0) g_error = vp_strerror(result);
    return result;
}

// 所有导出函数的外壳：异常在这里终止，转换成错误码。
template <typename Body>
int32_t guarded(Body body) noexcept {
    try {
        return body();
    } catch (const std::exception& e) {
        try {
            g_error = e.what();
        } catch (...) {
        }
    } catch (...) {
    }
    return VP_E_INTERNAL;
}

template <typename Body>
int32_t with_world(Body body) noexcept {
    return guarded([&]() -> int32_t {
        if (!g_world) return report(VP_E_NOT_INITIALIZED);
        if (std::this_thread::get_id() != g_owner) return report(VP_E_WRONG_THREAD);
        return report(body(*g_world));
    });
}

template <typename T>
int32_t check(const T* object) {
    if (!object) return VP_E_INVALID_ARG;
    return object->struct_size == sizeof(T) ? VP_OK : VP_E_STRUCT_SIZE;
}

}  // namespace

#define REQUIRE(object)                                       \
    if (const int32_t bad = check(object)) return report(bad)

extern "C" {

VP_API uint32_t VP_CALL vp_api_version(void) { return VP_API_VERSION; }
VP_API uint32_t VP_CALL vp_pointer_bits(void) { return static_cast<uint32_t>(sizeof(void*) * 8); }
VP_API int32_t VP_CALL vp_ping(int32_t x) { return static_cast<int32_t>(static_cast<uint32_t>(x) + 1u); }

VP_API const char* VP_CALL vp_build_info(void) {
#if defined(_MSC_VER)
#define VP_STR2(x) #x
#define VP_STR(x) VP_STR2(x)
    return "vphys 1.0 bullet 3.25 msvc " VP_STR(_MSC_VER);
#else
    return "vphys 1.0 bullet 3.25 " __VERSION__;
#endif
}

VP_API const char* VP_CALL vp_strerror(int32_t result) {
    switch (result) {
        case VP_OK: return "ok";
        case VP_E_NOT_INITIALIZED: return "vp_init has not succeeded";
        case VP_E_ALREADY_INITIALIZED: return "already initialized; call vp_shutdown first";
        case VP_E_API_VERSION: return "caller and DLL disagree on the major API version";
        case VP_E_NOT_SINGLEPLAYER: return "refused: mission is not confirmed single-player";
        case VP_E_NO_PLAYER: return "refused: no player agent";
        case VP_E_INVALID_ARG: return "invalid argument";
        case VP_E_INVALID_HANDLE: return "invalid or stale handle";
        case VP_E_CAPACITY: return "capacity reached";
        case VP_E_STRUCT_SIZE: return "struct_size mismatch";
        case VP_E_WRONG_THREAD: return "called from a thread other than the one that ran vp_init";
        case VP_E_FILE: return "file cannot be opened";
        case VP_E_PARSE: return "configuration file is invalid";
        case VP_E_INTERNAL: return "internal error";
        case VP_E_OUTSIDE: return "position is outside the terrain";
        default: return "unknown result";
    }
}

VP_API const char* VP_CALL vp_last_error(void) { return g_error.c_str(); }

VP_API int32_t VP_CALL vp_config_default(vp_config* out) {
    if (!out) return VP_E_INVALID_ARG;
    *out = vphys::default_config();
    return VP_OK;
}

VP_API int32_t VP_CALL vp_config_load(const char* path, vp_config* inout) {
    return guarded([&]() -> int32_t {
        REQUIRE(inout);
        if (!path) return report(VP_E_INVALID_ARG);
        return vphys::load_config(path, *inout, g_error);
    });
}

VP_API int32_t VP_CALL vp_vehicle_desc_default(vp_vehicle_desc* out) {
    if (!out) return VP_E_INVALID_ARG;
    *out = vphys::default_vehicle_desc();
    return VP_OK;
}

VP_API int32_t VP_CALL vp_vehicle_desc_load(const char* path, const char* name, vp_vehicle_desc* inout) {
    return guarded([&]() -> int32_t {
        REQUIRE(inout);
        if (!path || !name) return report(VP_E_INVALID_ARG);
        return vphys::load_vehicle_desc(path, name, *inout, g_error);
    });
}

VP_API int32_t VP_CALL vp_init(const vp_init_params* params, const vp_config* config) {
    return guarded([&]() -> int32_t {
        REQUIRE(params);
        if ((params->api_version >> 16) != VP_API_VERSION_MAJOR) return report(VP_E_API_VERSION);
        if (params->mission_mode != VP_MODE_SINGLEPLAYER) return report(VP_E_NOT_SINGLEPLAYER);
        if (params->player_agent_no < 0) return report(VP_E_NO_PLAYER);
        REQUIRE(config);
        if (const char* field = vphys::invalid_field(*config)) return fail(VP_E_INVALID_ARG, field);
        if (g_world) return report(VP_E_ALREADY_INITIALIZED);
        g_world = std::make_unique<vphys::World>(*config);
        g_owner = std::this_thread::get_id();
        return VP_OK;
    });
}

VP_API int32_t VP_CALL vp_shutdown(void) {
    return guarded([&]() -> int32_t {
        if (g_world && std::this_thread::get_id() != g_owner) return report(VP_E_WRONG_THREAD);
        g_world.reset();
        return VP_OK;
    });
}

VP_API int32_t VP_CALL vp_terrain_set(const vp_terrain_desc* desc, const float* heights, uint32_t count) {
    return with_world([&](vphys::World& world) -> int32_t {
        REQUIRE(desc);
        return heights ? world.set_terrain(*desc, heights, count) : VP_E_INVALID_ARG;
    });
}

VP_API int32_t VP_CALL vp_terrain_enable(int32_t enabled) {
    return with_world([&](vphys::World& world) -> int32_t {
        world.enable_terrain(enabled != 0);
        return VP_OK;
    });
}

VP_API int32_t VP_CALL vp_static_box_add(const vp_pose* center, const float half_extents[3]) {
    return with_world([&](vphys::World& world) -> int32_t {
        return center && half_extents ? world.add_static_box(*center, half_extents) : VP_E_INVALID_ARG;
    });
}

VP_API int32_t VP_CALL vp_static_clear(void) {
    return with_world([&](vphys::World& world) -> int32_t {
        world.clear_statics();
        return VP_OK;
    });
}

VP_API int32_t VP_CALL vp_vehicle_add(const vp_vehicle_desc* desc, const vp_seed* seed, vp_handle* out) {
    return with_world([&](vphys::World& world) -> int32_t {
        REQUIRE(desc);
        REQUIRE(seed);
        if (!out) return VP_E_INVALID_ARG;
        *out = 0;
        if (vphys::invalid_field(*desc)) return VP_E_INVALID_ARG;
        return world.add_vehicle(*desc, *seed, *out);
    });
}

VP_API int32_t VP_CALL vp_vehicle_remove(vp_handle h) {
    return with_world([&](vphys::World& world) { return world.remove_vehicle(h); });
}

VP_API int32_t VP_CALL vp_vehicle_seed(vp_handle h, const vp_seed* seed) {
    return with_world([&](vphys::World& world) -> int32_t {
        REQUIRE(seed);
        if (seed->reason < VP_SEED_REGISTER || seed->reason > VP_SEED_THAW) return VP_E_INVALID_ARG;
        return world.seed_vehicle(h, *seed);
    });
}

VP_API int32_t VP_CALL vp_vehicle_control(vp_handle h, const vp_control* control) {
    return with_world([&](vphys::World& world) -> int32_t {
        REQUIRE(control);
        return world.control_vehicle(h, *control);
    });
}

VP_API int32_t VP_CALL vp_vehicle_state_get(vp_handle h, vp_vehicle_state* out) {
    return with_world([&](vphys::World& world) -> int32_t {
        REQUIRE(out);
        return world.read_vehicle(h, *out);
    });
}

VP_API int32_t VP_CALL vp_focus_set(const float pos[3]) {
    return with_world([&](vphys::World& world) -> int32_t {
        if (!pos || !std::isfinite(pos[0]) || !std::isfinite(pos[1]) || !std::isfinite(pos[2])) return VP_E_INVALID_ARG;
        world.set_focus(btVector3(pos[0], pos[1], pos[2]));
        return VP_OK;
    });
}

VP_API int32_t VP_CALL vp_step(float frame_dt) {
    return with_world([&](vphys::World& world) -> int32_t {
        if (!std::isfinite(frame_dt) || frame_dt < 0) return VP_E_INVALID_ARG;
        return world.step(frame_dt);
    });
}

VP_API int32_t VP_CALL vp_agents_test(vp_handle h, const vp_agent* agents, uint32_t count) {
    return with_world([&](vphys::World& world) -> int32_t {
        if (!agents && count > 0) return VP_E_INVALID_ARG;
        return world.test_agents(h, agents, count);
    });
}

VP_API int32_t VP_CALL vp_events_poll(vp_event* out, uint32_t capacity) {
    return with_world([&](vphys::World& world) -> int32_t {
        if (!out && capacity > 0) return VP_E_INVALID_ARG;
        return static_cast<int32_t>(world.poll(out, capacity));
    });
}

VP_API int32_t VP_CALL vp_stats_get(vp_stats* out) {
    return with_world([&](vphys::World& world) -> int32_t {
        REQUIRE(out);
        world.stats(*out);
        return VP_OK;
    });
}

}  // extern "C"
