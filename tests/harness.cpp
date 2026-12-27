// 不开游戏的验证程序：只通过 C ABI 驱动 DLL，按场景输出可判定的数值。
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <random>
#include <string>
#include <vector>

#include "check.h"
#include "vphys.h"

namespace {

constexpr float kFrame = 1.0f / 75.0f;
const char* g_ini = nullptr;

void require(int32_t result, const char* what) {
    if (result >= 0) return;
    std::printf("  FATAL %s: %s (%s)\n", what, vp_strerror(result), vp_last_error());
    std::exit(2);
}

vp_config config() {
    vp_config c;
    vp_config_default(&c);
    return c;
}

void start(const vp_config& c = config()) {
    const vp_init_params p{sizeof(p), VP_API_VERSION, VP_MODE_SINGLEPLAYER, 0};
    vp_shutdown();
    require(vp_init(&p, &c), "vp_init");
}

template <typename Height>
void terrain(Height height, int n = 201, float spacing = 2.0f) {
    std::vector<float> h(static_cast<size_t>(n) * n);
    const float half = spacing * (n - 1) / 2;
    for (int y = 0; y < n; ++y)
        for (int x = 0; x < n; ++x) h[static_cast<size_t>(y) * n + x] = height(x * spacing - half, y * spacing - half);
    const vp_terrain_desc d{sizeof(d), {-half, -half}, spacing, n, n};
    require(vp_terrain_set(&d, h.data(), static_cast<uint32_t>(h.size())), "vp_terrain_set");
}

void flat() {
    terrain([](float, float) { return 0.0f; });
}

// yaw 为度，逆时针为正；0 时车头朝 +Y。
vp_pose pose(float x, float y, float z, float yaw = 0) {
    const float c = std::cos(yaw * 0.01745329f), s = std::sin(yaw * 0.01745329f);
    return {{x, y, z}, {c, s, 0}, {-s, c, 0}, {0, 0, 1}};
}

vp_vehicle_desc wagon() {
    vp_vehicle_desc d;
    vp_vehicle_desc_default(&d);
    return d;
}

vp_handle cart(const vp_pose& at, float speed = 0, const vp_vehicle_desc& d = wagon()) {
    vp_seed seed{sizeof(seed), VP_SEED_REGISTER, at, {at.fwd[0] * speed, at.fwd[1] * speed, 0}, {0, 0, 0}};
    vp_handle h = 0;
    require(vp_vehicle_add(&d, &seed, &h), "vp_vehicle_add");
    return h;
}

vp_vehicle_state state(vp_handle h) {
    vp_vehicle_state s{};
    s.struct_size = sizeof(s);
    require(vp_vehicle_state_get(h, &s), "vp_vehicle_state_get");
    return s;
}

void control(vp_handle h, float throttle, float steer, float brake = 0) {
    const vp_control c{sizeof(c), throttle, steer, brake};
    require(vp_vehicle_control(h, &c), "vp_vehicle_control");
}

vp_stats stats() {
    vp_stats s{};
    s.struct_size = sizeof(s);
    require(vp_stats_get(&s), "vp_stats_get");
    return s;
}

std::vector<vp_event> poll() {
    vp_event buffer[256];
    const int32_t n = vp_events_poll(buffer, 256);
    require(n, "vp_events_poll");
    return {buffer, buffer + n};
}

template <typename Each>
void run(float seconds, Each each) {
    for (int i = 0, n = static_cast<int>(seconds / kFrame); i < n; ++i) {
        require(vp_step(kFrame), "vp_step");
        each(i);
    }
}
void run(float seconds) {
    run(seconds, [](int) {});
}

float speed(const vp_vehicle_state& s) { return std::hypot(s.linvel[0], s.linvel[1], s.linvel[2]); }

double deviation(const std::vector<float>& v) {
    double mean = 0, var = 0;
    for (float x : v) mean += x;
    mean /= v.size();
    for (float x : v) var += (x - mean) * (x - mean);
    return std::sqrt(var / v.size());
}

// ---- 接口 ----
void abi() {
    std::printf("  build: %s, %u-bit\n", vp_build_info(), vp_pointer_bits());
    EXPECT(vp_api_version() == VP_API_VERSION, "0x%08x", vp_api_version());
    EXPECT(vp_pointer_bits() == sizeof(void*) * 8, "%u", vp_pointer_bits());
    EXPECT(vp_ping(41) == 42, "%d", vp_ping(41));

    const vp_config c = config();
    vp_init_params p{sizeof(p), VP_API_VERSION, VP_MODE_UNKNOWN, 0};
    EXPECT(vp_init(&p, &c) == VP_E_NOT_SINGLEPLAYER, "mode unknown");
    p.mission_mode = VP_MODE_MULTIPLAYER;
    EXPECT(vp_init(&p, &c) == VP_E_NOT_SINGLEPLAYER, "mode multiplayer");
    p.mission_mode = VP_MODE_SINGLEPLAYER;
    p.player_agent_no = -1;
    EXPECT(vp_init(&p, &c) == VP_E_NO_PLAYER, "no player");
    p.player_agent_no = 0;
    p.api_version = (VP_API_VERSION_MAJOR + 1) << 16;
    EXPECT(vp_init(&p, &c) == VP_E_API_VERSION, "next major");
    p.api_version = VP_API_VERSION;
    p.struct_size = 4;
    EXPECT(vp_init(&p, &c) == VP_E_STRUCT_SIZE, "short struct");
    EXPECT(vp_step(kFrame) == VP_E_NOT_INITIALIZED, "step before init");

    start();
    flat();
    EXPECT(vp_step(NAN) == VP_E_INVALID_ARG, "nan dt");
    const vp_handle h = cart(pose(0, 0, 0.1f));
    const vp_control bad{sizeof(bad), NAN, 0, 0};
    EXPECT(vp_vehicle_control(h, &bad) == VP_E_INVALID_ARG, "nan control");
    vp_seed seed{sizeof(seed), VP_SEED_TELEPORT, pose(0, 0, 1), {0, 0, 0}, {0, 0, 0}};
    seed.pose.up[2] = INFINITY;
    EXPECT(vp_vehicle_seed(h, &seed) == VP_E_INVALID_ARG, "inf basis");
    seed.pose = pose(0, 0, 1);
    seed.pose.side[0] = -1;
    EXPECT(vp_vehicle_seed(h, &seed) == VP_E_INVALID_ARG, "left-handed basis");
    EXPECT(vp_vehicle_remove(h) == VP_OK, "remove");
    EXPECT(vp_vehicle_remove(h) == VP_E_INVALID_HANDLE, "double remove");
    const vp_handle reused = cart(pose(0, 0, 0.1f));
    EXPECT(reused != h && (reused & 0xFFFF) == (h & 0xFFFF), "slot reused, 0x%08x -> 0x%08x", h, reused);
    EXPECT(vp_vehicle_control(h, &bad) == VP_E_INVALID_HANDLE, "stale handle");
}

// ---- 落地 ----
void settle() {
    start();
    flat();
    const vp_handle h = cart(pose(1, 2, 2.0f, 30));
    float lowest = 10;
    run(4, [&](int) { lowest = std::min(lowest, state(h).pose.pos[2]); });
    std::vector<float> x, y, z;
    run(5, [&](int) {
        const vp_vehicle_state s = state(h);
        x.push_back(s.pose.pos[0]);
        y.push_back(s.pose.pos[1]);
        z.push_back(s.pose.pos[2]);
    });
    const vp_vehicle_state s = state(h);
    const double jitter = std::max({deviation(x), deviation(y), deviation(z)});
    EXPECT(jitter < 0.001, "std dev %.6f m", jitter);
    EXPECT(lowest > -0.08f, "lowest during impact %.4f m", lowest);
    EXPECT(std::fabs(s.pose.pos[2]) < 0.03f, "rest height %.4f m", s.pose.pos[2]);
    EXPECT(s.tilt_deg < 0.5f, "tilt %.3f deg", s.tilt_deg);
    EXPECT((s.flags & VP_VF_SLEEPING) != 0, "flags 0x%x", s.flags);
    EXPECT((s.flags & VP_VF_POSE_DIRTY) == 0, "sleeping vehicle needs no write-back");
    EXPECT(stats().faults == 0, "%u", stats().faults);
}

void terrain_off() {
    start();
    flat();
    const vp_handle h = cart(pose(0, 0, 0.5f));
    require(vp_terrain_enable(0), "vp_terrain_enable");
    run(1.5f);
    const float fallen = state(h).pose.pos[2];
    EXPECT(fallen < -5.0f, "z %.2f m with terrain collision off", fallen);
    const vp_seed seed{sizeof(seed), VP_SEED_RESET, pose(0, 0, 0.5f), {0, 0, 0}, {0, 0, 0}};
    require(vp_terrain_enable(1), "vp_terrain_enable");
    require(vp_vehicle_seed(h, &seed), "vp_vehicle_seed");
    run(3);
    EXPECT(std::fabs(state(h).pose.pos[2]) < 0.03f, "z %.4f m with it on", state(h).pose.pos[2]);
    // 已经停稳并休眠的载具同样要落下去。
    EXPECT((state(h).flags & VP_VF_SLEEPING) != 0, "asleep, flags 0x%x", state(h).flags);
    require(vp_terrain_enable(0), "vp_terrain_enable");
    run(1.5f);
    EXPECT(state(h).pose.pos[2] < -5.0f, "a resting vehicle falls to z %.2f m once it is off", state(h).pose.pos[2]);
}

void terrain_slope() {
    start();
    // 坡度约 10 度并叠加起伏。
    const auto height = [](float x, float y) { return 0.18f * y + 0.4f * std::sin(x * 0.3f) * std::cos(y * 0.25f); };
    terrain(height, 401, 1.0f);
    const vp_handle h = cart(pose(0, 0, 1.5f));
    run(4);
    const vp_vehicle_state parked = state(h);
    run(10);
    const vp_vehicle_state later = state(h);
    const float creep = std::hypot(later.pose.pos[0] - parked.pose.pos[0], later.pose.pos[1] - parked.pose.pos[1]);
    EXPECT(creep < 0.05f, "parked on a slope, crept %.4f m in 10 s", creep);
    control(h, 1, 0);
    float below = 0;
    run(10, [&](int) {
        const vp_vehicle_state s = state(h);
        below = std::min(below, s.pose.pos[2] - height(s.pose.pos[0], s.pose.pos[1]));
    });
    const vp_vehicle_state s = state(h);
    EXPECT(s.pose.pos[1] > later.pose.pos[1] + 30, "climbed %.1f m", s.pose.pos[1] - later.pose.pos[1]);
    EXPECT(below > -0.35f, "origin at most %.3f m below the surface", -below);
    EXPECT(stats().faults == 0, "%u", stats().faults);
}

// ---- 驾驶 ----
void drive() {
    start();
    flat();
    const vp_handle h = cart(pose(0, -180, 0.05f));
    run(1);
    control(h, 1, 0);
    run(12);
    std::vector<float> height, roll, forward;
    run(8, [&](int) {
        const vp_vehicle_state s = state(h);
        height.push_back(s.pose.pos[2]);
        roll.push_back(s.tilt_deg);
        forward.push_back(s.forward_speed);
    });
    vp_vehicle_state s = state(h);
    EXPECT(s.forward_speed > 9.0f && s.forward_speed < 12.5f, "steady %.2f m/s", s.forward_speed);
    EXPECT(deviation(height) < 0.005, "height std dev %.5f m", deviation(height));
    EXPECT(*std::max_element(roll.begin(), roll.end()) < 1.5f, "max tilt %.3f deg",
           *std::max_element(roll.begin(), roll.end()));
    EXPECT(std::fabs(s.pose.pos[0]) < 0.5f, "lateral drift %.3f m over %.0f m", s.pose.pos[0], s.pose.pos[1] + 180);

    const float before = s.euler_deg[2];
    control(h, 0.4f, 1);
    run(3);
    s = state(h);
    EXPECT(s.euler_deg[2] < before - 60, "right turn, yaw %.1f -> %.1f deg", before, s.euler_deg[2]);
    EXPECT((s.flags & VP_VF_OVERTURNED) == 0, "upright after a full-lock turn, tilt %.1f", s.tilt_deg);

    control(h, -1, 0);
    run(6);
    s = state(h);
    EXPECT(s.forward_speed < -2.0f && s.forward_speed > -3.2f, "reverse %.2f m/s", s.forward_speed);
}

void brake() {
    start();
    flat();
    const vp_handle h = cart(pose(0, -50, 0.02f), 10);
    run(0.2f);
    control(h, 0, 0, 1);
    const float from = state(h).pose.pos[1], v0 = state(h).forward_speed;
    run(4);
    const vp_vehicle_state s = state(h);
    const float ideal = v0 * v0 / (2 * 6.0f);
    EXPECT(speed(s) < 0.05f, "speed %.4f m/s", speed(s));
    EXPECT(std::fabs(s.pose.pos[1] - from - ideal) < ideal * 0.3f, "stopped in %.2f m, ideal %.2f m from %.1f m/s",
           s.pose.pos[1] - from, ideal, v0);
}

// ---- 互撞与翻车 ----
void crash() {
    start();
    flat();
    // 迎面对撞：等质量、等速反向，总动量应保持接近 0。
    const vp_handle a = cart(pose(0, -15, 0.02f, 0), 10);
    const vp_handle b = cart(pose(0.3f, 15, 0.02f, 180), 10);
    run(0.2f);
    poll();
    uint32_t latency = 0;
    bool hit = false;
    vp_event first{};
    float va = 0, vb = 0, approach = 0;
    int frames_waited = 0;
    run(3, [&](int) {
        const float closing = state(a).linvel[1] - state(b).linvel[1];
        const uint32_t tick = stats().tick;
        for (const vp_event& e : poll())
            if (e.type == VP_EV_COLLISION && e.b != 0 && !hit) {
                hit = true;
                first = e;
                latency = tick - e.tick;
                va = state(a).linvel[1];
                vb = state(b).linvel[1];
            }
        // 撞击前最后一帧的相对速度，作为事件数值的参照。
        if (!hit && closing > 12) approach = closing;
        // 从速度第一次突变的那一帧数到事件送达的那一帧。
        if (!hit && approach - closing > 1) ++frames_waited;
    });
    EXPECT(hit, "vehicle-vehicle collision event");
    EXPECT(std::fabs(first.rel_speed - approach) < 1.0f, "event %.2f m/s, measured closing speed %.2f m/s", first.rel_speed, approach);
    const float exchanged = 600 * (approach / 2 - va);
    EXPECT(std::fabs(first.impulse - exchanged) < exchanged * 0.25f, "impulse %.0f N*s, momentum exchanged %.0f N*s", first.impulse, exchanged);
    EXPECT(latency <= 1, "polled %u substeps after it was queued", latency);
    EXPECT(frames_waited <= 2, "delivered %d frames after the first contact", frames_waited);
    EXPECT(std::fabs(va + vb) < 1.0f, "velocities after impact %.2f and %.2f m/s", va, vb);
    EXPECT(va < 3.0f && vb > -3.0f, "both stopped or rebounded");
    // 偏心撞击产生角速度。
    EXPECT(std::fabs(state(a).pose.pos[1] - state(b).pose.pos[1]) > 2.0f, "separated by %.2f m",
           std::fabs(state(a).pose.pos[1] - state(b).pose.pos[1]));

    start();
    flat();
    const vp_handle still = cart(pose(0, 0, 0.02f, 90));
    run(2);
    const vp_handle ram = cart(pose(1.0f, -8, 0.02f, 0), 12);
    float spin = 0, gained = 0;
    run(2, [&](int) {
        spin = std::max(spin, std::fabs(state(still).angvel[2]));
        gained = std::max(gained, state(still).linvel[1]);
    });
    EXPECT(gained > 3.0f, "struck vehicle reached %.2f m/s", gained);
    EXPECT(spin > 0.5f, "off-centre hit spun it at %.2f rad/s", spin);
    EXPECT(state(ram).linvel[1] < 8.0f, "ram slowed from 12 to %.2f m/s", state(ram).linvel[1]);
}

// 侧面撞击静止载具，返回其最大倾角与是否倾覆。
bool side_hit(float v, float& tilt, float& throttle_moved, const vp_vehicle_desc& d = wagon()) {
    start();
    flat();
    const vp_handle target = cart(pose(0, 0, 0.02f, 90), 0, d);
    run(1.5f);
    cart(pose(0, -6, 0.02f, d.heading > 0 ? 0.0f : 180.0f), v * static_cast<float>(d.heading), d);  // 车头在前
    bool overturned = false;
    tilt = 0;
    run(5, [&](int) {
        tilt = std::max(tilt, state(target).tilt_deg);
        for (const vp_event& e : poll()) overturned |= e.type == VP_EV_OVERTURNED && e.a == target;
    });
    const vp_vehicle_state before = state(target);
    control(target, 1, 1);
    run(2);
    const vp_vehicle_state after = state(target);
    throttle_moved = std::hypot(after.pose.pos[0] - before.pose.pos[0], after.pose.pos[1] - before.pose.pos[1]);
    return overturned;
}

void rollover() {
    float tilt = 0, moved = 0, threshold = 0;
    for (float v = 4; v <= 40; v += 2) {
        const bool over = side_hit(v, tilt, moved);
        std::printf("  side hit %4.0f m/s -> max tilt %6.1f deg%s\n", v, tilt, over ? ", overturned" : "");
        if (over && threshold == 0) threshold = v;
    }
    EXPECT(threshold >= 8 && threshold <= 24, "overturns from %.0f m/s", threshold);
    EXPECT(!side_hit(6, tilt, moved), "6 m/s stays upright, max tilt %.1f deg", tilt);
    const float hard = threshold + 4;
    EXPECT(side_hit(hard, tilt, moved), "%.0f m/s overturns, max tilt %.1f deg", hard, tilt);

    // 倒扣放置：判定倾覆、驱动锁死、Reset 后恢复。
    start();
    flat();
    const vp_handle h = cart(pose(0, 0, 0.02f));
    vp_seed seed{sizeof(seed), VP_SEED_TELEPORT, {{0, 0, 2.0f}, {1, 0, 0}, {0, -1, 0}, {0, 0, -1}}, {0, 0, 0}, {0, 0, 0}};
    require(vp_vehicle_seed(h, &seed), "vp_vehicle_seed");
    int overturned = 0, recovered = 0;
    const auto count = [&](int) {
        for (const vp_event& e : poll()) {
            overturned += e.type == VP_EV_OVERTURNED;
            recovered += e.type == VP_EV_RECOVERED;
        }
    };
    run(3, count);
    const vp_vehicle_state upside_down = state(h);
    control(h, 1, 0);
    run(2, count);
    const vp_vehicle_state driven = state(h);
    EXPECT(overturned == 1 && recovered == 0, "%d overturned, %d recovered", overturned, recovered);
    EXPECT((driven.flags & (VP_VF_OVERTURNED | VP_VF_INVERTED)) == (VP_VF_OVERTURNED | VP_VF_INVERTED), "flags 0x%x",
           driven.flags);
    EXPECT(std::fabs(driven.pose.pos[1] - upside_down.pose.pos[1]) < 0.02f, "full throttle moved it %.4f m",
           std::fabs(driven.pose.pos[1] - upside_down.pose.pos[1]));
    seed.reason = VP_SEED_RESET;
    seed.pose = pose(0, 0, 0.05f);
    require(vp_vehicle_seed(h, &seed), "vp_vehicle_seed");
    control(h, 1, 0);
    run(2, count);
    EXPECT(state(h).forward_speed > 3, "drives again after reset, %.2f m/s", state(h).forward_speed);
    EXPECT(overturned == 1 && recovered == 1, "after reset: %d overturned, %d recovered", overturned, recovered);

    // 自行恢复：一侧垫高到超过倾覆角，撤掉垫块后落平。
    start();
    flat();
    vp_vehicle_desc low = wagon();
    low.tip_angle = 20;
    low.recover_angle = 10;
    const vp_pose block = pose(-1.0f, 0, 0.4f);
    const float half[3] = {0.5f, 2.0f, 0.4f};
    require(vp_static_box_add(&block, half), "vp_static_box_add");
    vp_pose leaning = pose(0, 0, 0.5f);
    leaning.side[0] = leaning.up[2] = 0.88f;
    leaning.side[2] = -0.475f;
    leaning.up[0] = 0.475f;
    const vp_handle propped = cart(leaning, 0, low);
    overturned = recovered = 0;
    run(3, count);
    EXPECT(overturned == 1 && recovered == 0, "propped at %.1f deg: %d overturned, %d recovered", state(propped).tilt_deg, overturned, recovered);
    require(vp_static_clear(), "vp_static_clear");
    run(3, count);
    EXPECT(overturned == 1 && recovered == 1, "dropped to %.1f deg: %d overturned, %d recovered", state(propped).tilt_deg, overturned, recovered);
}

// 原版 cart：原点在轮轴高度，车头朝 -Y。
void native_cart() {
    vp_vehicle_desc d = wagon();
    require(vp_vehicle_desc_load(g_ini, "cart", &d), "vp_vehicle_desc_load");
    start();
    flat();
    const vp_handle h = cart(pose(0, 0, 0), 0, d);
    EXPECT(std::fabs(state(h).pose.pos[2] - 0.66f) < 0.01f, "lifted out of the ground to z %.3f m", state(h).pose.pos[2]);
    run(4);
    vp_vehicle_state s = state(h);
    EXPECT(std::fabs(s.pose.pos[2] - 0.66f) < 0.02f && s.tilt_deg < 1, "rests at z %.3f m, tilt %.2f deg", s.pose.pos[2], s.tilt_deg);
    EXPECT((s.flags & VP_VF_SLEEPING) != 0, "flags 0x%x", s.flags);
    control(h, 1, 0);
    run(4);
    s = state(h);
    EXPECT(s.pose.pos[1] < -10 && s.forward_speed > 4, "drives towards the shafts, y %.1f m at %.2f m/s", s.pose.pos[1], s.forward_speed);
    const float before = s.euler_deg[2];
    control(h, 0.5f, 1);
    run(2);
    EXPECT(state(h).euler_deg[2] < before - 40, "right turn, yaw %.1f -> %.1f deg", before, state(h).euler_deg[2]);
    float tilt = 0, moved = 0, threshold = 0;
    for (float v = 6; v <= 24; v += 2) {
        const bool over = side_hit(v, tilt, moved, d);
        std::printf("  side hit %4.0f m/s -> max tilt %6.1f deg%s\n", v, tilt, over ? ", overturned" : "");
        if (over && threshold == 0) threshold = v;
    }
    EXPECT(threshold >= 8 && threshold <= 18, "overturns from %.0f m/s", threshold);
}

// 质量不同的载具互撞：撞后速度由质量比决定。
void mass() {
    const auto load = [](const char* name) {
        vp_vehicle_desc d = wagon();
        require(vp_vehicle_desc_load(g_ini, name, &d), name);
        return d;
    };
    struct Result {
        float before, ram, target, moved, tilt;
    };
    // 车头相对，ram 以 speed 起步；撞击后 8 帧读取双方速度，再继续 5 秒。
    const auto collide = [](const vp_vehicle_desc& ram, const vp_vehicle_desc& target, float speed) {
        start();
        flat();
        const vp_handle b = cart(pose(0, 2, 0.02f, target.heading > 0 ? 180.0f : 0.0f), 0, target);
        run(1.5f);
        const vp_handle a = cart(pose(0, -8, 0.02f, ram.heading > 0 ? 0.0f : 180.0f), speed * static_cast<float>(ram.heading), ram);
        Result r{};
        int since = -1;
        const float from = state(b).pose.pos[1];
        run(5, [&](int) {
            const vp_vehicle_state sa = state(a), sb = state(b);
            r.tilt = std::max(r.tilt, sb.tilt_deg);
            if (since < 0 && sb.linvel[1] > 0.1f) since = 0;
            if (since < 0) r.before = sa.linvel[1];
            if (since >= 0 && ++since == 8) r.ram = sa.linvel[1], r.target = sb.linvel[1];
        });
        r.moved = state(b).pose.pos[1] - from;
        EXPECT(stats().faults == 0, "%u faults", stats().faults);
        return r;
    };

    // 同一车型只改质量：近似完全非弹性，撞后共速 = 撞前速度 * m1 / (m1 + m2)。
    vp_vehicle_desc heavy = load("cart"), light = heavy;
    heavy.mass = 1800;
    light.mass = 200;
    Result r = collide(heavy, light, 12);
    EXPECT(std::fabs(r.target - r.before * 0.9f) < r.before * 0.1f, "1800 kg into 200 kg at %.1f m/s: %.1f and %.1f m/s", r.before, r.ram, r.target);
    r = collide(light, heavy, 12);
    EXPECT(std::fabs(r.target - r.before * 0.1f) < r.before * 0.1f, "200 kg into 1800 kg at %.1f m/s: %.1f and %.1f m/s", r.before, r.ram, r.target);

    const vp_vehicle_desc big = load("prison_cart"), small = load("handcart");
    r = collide(big, small, 10);
    EXPECT(r.ram > r.before * 0.85f && r.moved > 5, "prison cart keeps %.1f of %.1f m/s, handcart shoved %.1f m", r.ram, r.before, r.moved);
    r = collide(small, big, 10);
    EXPECT(r.moved < 0.3f && r.tilt < 2, "handcart moves the prison cart %.2f m, tilt %.1f deg", r.moved, r.tilt);
}

void statics() {
    start();
    flat();
    // 厚 0.5 m 的墙，以限速 40 m/s 撞击。
    const vp_pose wall = pose(0, 20, 1.5f);
    const float half[3] = {10, 0.25f, 1.5f};
    require(vp_static_box_add(&wall, half), "vp_static_box_add");
    const vp_handle h = cart(pose(0, 0, 0.02f), 40);
    float farthest = -100;
    bool reported = false;
    run(3, [&](int) {
        farthest = std::max(farthest, state(h).pose.pos[1]);
        for (const vp_event& e : poll()) reported |= e.type == VP_EV_COLLISION && e.layer_b == VP_LAYER_STATIC;
    });
    EXPECT(farthest < 19.75f, "origin reached y = %.2f m, wall face at 19.75 m", farthest);
    EXPECT(reported, "static collision event");
    require(vp_static_clear(), "vp_static_clear");
    EXPECT(stats().bodies == 6, "%u bodies after clearing statics", stats().bodies);
}

// ---- 失去支撑 ----
// 一台车停在另一台上并休眠后，下面那台以不同方式离开，上面那台必须落下。
void support() {
    enum { kSeed, kRemove, kClearStatics, kNewTerrain, kModes };
    const char* const names[] = {"seed", "remove", "clear statics", "new terrain"};
    for (int mode = 0; mode < kModes; ++mode) {
        start();
        flat();
        vp_handle below = 0;
        if (mode == kSeed || mode == kRemove) below = cart(pose(0, 0, 0));
        const vp_pose box = pose(0, 0, 0.5f);
        const float half[3] = {4, 4, 0.5f};
        if (mode == kClearStatics) require(vp_static_box_add(&box, half), "vp_static_box_add");
        const vp_handle above = cart(pose(0, 0, mode == kNewTerrain ? 0.0f : 2.5f));
        run(8);
        const vp_vehicle_state rest = state(above);
        if (mode == kSeed) {
            const vp_seed away{sizeof(away), VP_SEED_TELEPORT, pose(30, 0, 0.1f), {0, 0, 0}, {0, 0, 0}};
            require(vp_vehicle_seed(below, &away), "vp_vehicle_seed");
        } else if (mode == kRemove) {
            require(vp_vehicle_remove(below), "vp_vehicle_remove");
        } else if (mode == kClearStatics) {
            require(vp_static_clear(), "vp_static_clear");
        } else {
            terrain([](float, float) { return -1.0f; });
        }
        run(4);
        const float fell = rest.pose.pos[2] - state(above).pose.pos[2];
        std::printf("  %s: slept %d, fell %.3f m\n", names[mode], (rest.flags & VP_VF_SLEEPING) != 0, fell);
        EXPECT((rest.flags & VP_VF_SLEEPING) != 0, "%s: asleep before", names[mode]);
        EXPECT(fell > 0.5f, "%s: %.3f m", names[mode], fell);
    }
}

// ---- 放置到建筑里 ----
void inside_building() {
    const float heights[] = {0.5f, 2, 5, 20};
    for (const float height : heights) {
        start();
        flat();
        const vp_pose lower = pose(0, 0, height / 2 - 0.5f), upper = pose(1, 0, height + 0.5f);
        const float lower_half[3] = {4, 4, height / 2 + 0.5f}, upper_half[3] = {4, 4, 0.5f};
        require(vp_static_box_add(&lower, lower_half), "vp_static_box_add");
        require(vp_static_box_add(&upper, upper_half), "vp_static_box_add");
        const vp_handle h = cart(pose(0.5f, 0.3f, 0.1f, 30));
        run(5);
        const vp_vehicle_state s = state(h);
        EXPECT(stats().faults == 0 && (s.flags & VP_VF_DISABLED) == 0, "%.1f m tall: %u faults", height, stats().faults);
        EXPECT(std::fabs(s.pose.pos[2] - height - 1) < 0.05f && s.tilt_deg < 3, "%.1f m tall: rests at z %.2f, tilt %.1f", height,
               s.pose.pos[2], s.tilt_deg);
    }
    // 只是擦着墙时原地不动。
    start();
    flat();
    const vp_pose wall = pose(0, 5, 2);
    const float half[3] = {5, 1, 3};
    require(vp_static_box_add(&wall, half), "vp_static_box_add");
    const vp_handle h = cart(pose(0, 0, 0));
    run(2);
    EXPECT(std::fabs(state(h).pose.pos[2]) < 0.05f, "beside a wall: z %.3f", state(h).pose.pos[2]);
}

// ---- 随机操作序列 ----
// 任意顺序的增删、放置、换地形、开关地形、移动焦点之后，输出必须有限，计数必须对得上。
void random_ops() {
    std::mt19937 rng(20261224);
    const auto pick = [&](int n) { return static_cast<int>(rng() % static_cast<uint32_t>(n)); };
    const auto real = [&](float low, float high) { return low + (high - low) * static_cast<float>(rng() % 100000) / 100000.0f; };
    int bad_pose = 0, bad_count = 0, rejected = 0, operations = 0;
    uint32_t faults = 0;
    for (int round = 0; round < 40; ++round) {
        start();
        flat();
        std::vector<vp_handle> alive, dead;
        uint32_t boxes = 0;
        for (int i = 0; i < 400; ++i, ++operations) {
            const vp_seed seed{sizeof(seed), VP_SEED_TELEPORT, pose(real(-210, 210), real(-210, 210), real(-3, 12), real(-180, 180)),
                               {real(-40, 40), real(-40, 40), real(-20, 20)}, {real(-15, 15), real(-15, 15), real(-15, 15)}};
            switch (pick(10)) {
                case 0:
                case 1: {
                    const vp_vehicle_desc d = wagon();
                    vp_handle h = 0;
                    const int32_t result = vp_vehicle_add(&d, &seed, &h);
                    if (result == VP_OK) alive.push_back(h);
                    else ++rejected;
                    break;
                }
                case 2:
                    if (!alive.empty()) {
                        const size_t k = static_cast<size_t>(pick(static_cast<int>(alive.size())));
                        require(vp_vehicle_remove(alive[k]), "vp_vehicle_remove");
                        dead.push_back(alive[k]);
                        alive.erase(alive.begin() + static_cast<std::ptrdiff_t>(k));
                    }
                    break;
                case 3:
                    if (!alive.empty() && vp_vehicle_seed(alive[static_cast<size_t>(pick(static_cast<int>(alive.size())))], &seed) != VP_OK) ++rejected;
                    break;
                case 4:
                    for (const vp_handle h : alive) control(h, real(-1, 1), real(-1, 1), real(-1, 1));
                    break;
                case 5: {
                    const vp_pose at = pose(real(-200, 200), real(-200, 200), 0, real(-180, 180));
                    const float half[3] = {real(0.5f, 8), real(0.5f, 8), real(0.5f, 4)};
                    require(vp_static_box_add(&at, half), "vp_static_box_add");
                    ++boxes;
                    break;
                }
                case 6:
                    if (pick(4) == 0) {
                        require(vp_static_clear(), "vp_static_clear");
                        boxes = 0;
                    }
                    break;
                case 7:
                    if (pick(4) == 0) {
                        const float a = real(0, 6), k = real(0.02f, 0.2f);
                        terrain([&](float x, float y) { return a * std::sin(k * x) * std::cos(k * y); });
                    }
                    break;
                case 8:
                    require(vp_terrain_enable(pick(4) != 0), "vp_terrain_enable");
                    break;
                default: {
                    const float at[3] = {real(-300, 300), real(-300, 300), 0};
                    require(vp_focus_set(at), "vp_focus_set");
                }
            }
            for (int k = pick(12); k > 0; --k) require(vp_step(real(0, 0.1f)), "vp_step");
            for (const vp_handle h : alive) {
                const vp_vehicle_state v = state(h);
                const vp_pose& at = v.pose;
                float sum = 0;
                for (int c = 0; c < 3; ++c) sum += at.pos[c] + at.side[c] + at.fwd[c] + at.up[c] + v.linvel[c] + v.angvel[c] + v.euler_deg[c];
                const float up = std::hypot(at.up[0], at.up[1], at.up[2]);
                bad_pose += !std::isfinite(sum) || std::fabs(up - 1) > 1.0e-3f;
            }
            for (const vp_handle h : dead) {
                vp_vehicle_state v{};
                v.struct_size = sizeof(v);
                bad_count += vp_vehicle_state_get(h, &v) != VP_E_INVALID_HANDLE;
            }
            const vp_stats now = stats();
            bad_count += now.vehicles != alive.size() || now.statics != boxes || now.bodies > alive.size() + boxes + 5;
            faults = now.faults;
        }
        std::printf("  round %d: %zu alive, %u faults\n", round, alive.size(), faults);
    }
    EXPECT(bad_pose == 0, "%d non-finite or skewed poses", bad_pose);
    EXPECT(bad_count == 0, "%d wrong counts in %d operations", bad_count, operations);
    EXPECT(rejected > 0, "%d refused seeds", rejected);
}

// ---- 地形边界 ----
void edge() {
    start();
    flat();
    const vp_handle h = cart(pose(0, 185, 0));
    run(1);
    control(h, 1, 0);
    run(12);
    vp_vehicle_state s = state(h);
    EXPECT(s.pose.pos[1] < 200 && s.pose.pos[2] > -0.05f, "driven to y %.2f m, z %.2f m", s.pose.pos[1], s.pose.pos[2]);
    vp_seed seed{sizeof(seed), VP_SEED_TELEPORT, pose(150, 150, 0.1f, -45), {40, 40, 10}, {0, 0, 0}};
    require(vp_vehicle_seed(h, &seed), "vp_vehicle_seed");
    run(6);
    s = state(h);
    EXPECT(s.pose.pos[0] < 200 && s.pose.pos[1] < 200 && s.pose.pos[2] > -0.05f, "thrown at a corner, stopped at %.2f, %.2f, %.2f",
           s.pose.pos[0], s.pose.pos[1], s.pose.pos[2]);
    EXPECT(stats().faults == 0, "%u faults", stats().faults);
    seed.pose = pose(0, 201, 0.1f);
    EXPECT(vp_vehicle_seed(h, &seed) == VP_E_OUTSIDE, "teleport beyond the terrain is refused");
    const vp_vehicle_desc d = wagon();
    vp_handle other = 0;
    EXPECT(vp_vehicle_add(&d, &seed, &other) == VP_E_OUTSIDE && other == 0, "registration beyond the terrain is refused");
    // 长车放在边界上、车身压进挡墙时，挪进地形范围，而不是留在原处被反复挤出直到停用。
    vp_vehicle_desc prison = wagon();
    require(vp_vehicle_desc_load(g_ini, "prison_cart", &prison), "vp_vehicle_desc_load");
    int disabled = 0;
    float farthest = 0;
    for (int yaw = 0; yaw < 360; yaw += 15) {
        start();
        flat();
        const vp_handle parked = cart(pose(199.9f, 199.9f, 0.1f, static_cast<float>(yaw)), 0, prison);
        run(3);
        s = state(parked);
        disabled += stats().faults > 0 || (s.flags & VP_VF_DISABLED) != 0;
        farthest = std::max(farthest, std::hypot(s.pose.pos[0] - 199.9f, s.pose.pos[1] - 199.9f));
    }
    EXPECT(disabled == 0 && farthest < 7, "24 headings in a corner: %d faulted, moved %.2f m at most", disabled, farthest);
}

// ---- 多台、冻结与长时间运行 ----
void events() {
    start();
    flat();
    // 不拉取事件，持续制造碰撞直到溢出。
    std::vector<vp_handle> carts;
    for (int i = 0; i < 32; ++i) carts.push_back(cart(pose((i % 8) * 4.0f, (i / 8) * 5.0f, 0.02f)));
    for (int round = 0; round < 60; ++round) {
        for (size_t i = 0; i < carts.size(); ++i) {
            const float x = (i % 8) * 4.0f, y = (i / 8) * 5.0f;
            const vp_seed seed{sizeof(seed), VP_SEED_TELEPORT, pose(x, y, 0.02f), {i % 2 ? -12.0f : 12.0f, 0, 0}, {0, 0, 0}};
            require(vp_vehicle_seed(carts[i], &seed), "vp_vehicle_seed");
        }
        run(0.5f);
    }
    vp_stats s = stats();
    EXPECT(s.events_queued == s.events_capacity, "%u queued of %u", s.events_queued, s.events_capacity);
    EXPECT(s.events_dropped > 0, "%u dropped", s.events_dropped);
    const std::vector<vp_event> drained = poll();
    EXPECT(std::is_sorted(drained.begin(), drained.end(), [](const vp_event& a, const vp_event& b) { return a.tick < b.tick; }),
           "%zu events in order", drained.size());
    EXPECT(stats().events_queued == 0, "%u left", stats().events_queued);
}

vp_agent person(int32_t id, float x, float y, float z = 0) { return {id, {x, y, z}, {0, 1}, {0.3f, 0.3f, 0.9f}, 80}; }

int32_t test_agents(vp_handle h, const std::vector<vp_agent>& list) {
    const int32_t n = vp_agents_test(h, list.data(), static_cast<uint32_t>(list.size()));
    require(n, "vp_agents_test");
    return n;
}

std::vector<vp_event> agent_hits() {
    std::vector<vp_event> hits;
    for (const vp_event& e : poll())
        if (e.type == VP_EV_COLLISION && e.layer_b == VP_LAYER_AGENT) hits.push_back(e);
    return hits;
}

// 车以 10 m/s 沿 +Y 驶过 standing 中的人，返回最终状态；人站着不动。
vp_vehicle_state run_over(const std::vector<vp_agent>& standing, const vp_vehicle_desc& d, std::vector<vp_event>& hits) {
    start();
    flat();
    const vp_handle h = cart(pose(0, 0, 0.02f), 10, d);
    control(h, 1, 0);
    run(1.0f, [&](int) { test_agents(h, standing); });
    hits = agent_hits();
    return state(h);
}

void agents() {
    std::vector<vp_event> hits, none;
    const std::vector<vp_agent> row = {person(0, -0.5f, 5), person(7, 0.4f, 5), person(9, 6, 5)};
    const vp_vehicle_state with = run_over(row, wagon(), hits);
    EXPECT(hits.size() == 2 && hits[0].b == 0 && hits[1].b == 7, "%zu hits, one for each of the two people in the way", hits.size());
    EXPECT(hits.size() == 2 && std::fabs(hits[1].rel_speed - 10) < 1 && hits[1].value > 9, "approach %.2f m/s, %.2f from the cart",
           hits[1].rel_speed, hits[1].value);
    EXPECT(hits.size() == 2 && hits[1].normal[1] < -0.9f, "normal points from the person to the cart, y %.2f", hits[1].normal[1]);
    const vp_vehicle_state without = run_over({}, wagon(), none);
    EXPECT(std::memcmp(&with.pose, &without.pose, sizeof(with.pose)) == 0 && with.forward_speed == without.forward_speed,
           "people leave the trajectory bit-identical, y %.3f m", with.pose.pos[1]);
    vp_vehicle_desc heavy = wagon();
    heavy.response_mask |= VP_LAYER_AGENT;
    const vp_vehicle_state slowed = run_over(row, heavy, hits);
    EXPECT(slowed.forward_speed < with.forward_speed - 1 && slowed.tilt_deg < 2, "slows when the response mask asks for it, %.2f -> %.2f m/s",
           with.forward_speed, slowed.forward_speed);

    start();
    flat();
    vp_handle h = cart(pose(0, 0, 0.02f), 8);
    control(h, 1, 0.5f);
    run(2, [&](int) {
        const vp_vehicle_state s = state(h);
        test_agents(h, {person(1, s.pose.pos[0], s.pose.pos[1], s.pose.pos[2] + 0.9f)});
    });
    EXPECT(agent_hits().empty(), "a passenger is never hit");

    start();
    flat();
    h = cart(pose(0, 0, 0.02f));
    run(4);
    EXPECT((state(h).flags & VP_VF_SLEEPING) != 0, "cart asleep, flags 0x%x", state(h).flags);
    poll();
    float y = -8;
    run(2, [&](int) {
        y = std::min(y + 8 * kFrame, -2.55f);
        test_agents(h, {{3, {0, y, 0}, {0, 1}, {0.4f, 1.1f, 1.0f}, 500}});
    });
    hits = agent_hits();
    EXPECT(hits.size() == 1 && std::fabs(hits[0].rel_speed - 8) < 1 && hits[0].value < 0.1f,
           "a horse charging a sleeping cart hits once at %.2f m/s, %.2f from the cart", hits.empty() ? 0 : hits[0].rel_speed,
           hits.empty() ? 0 : hits[0].value);

    test_agents(h, {person(4, 30, 0)});
    run(kFrame);
    test_agents(h, {person(4, 0, 0)});
    EXPECT(agent_hits().empty(), "a teleported person is not a hit");
    vp_agent bad = person(5, 0, 0);
    bad.pos[1] = NAN;
    EXPECT(vp_agents_test(h, &bad, 1) == VP_E_INVALID_ARG, "nan position");
    EXPECT(vp_agents_test(h, nullptr, 1) == VP_E_INVALID_ARG, "null list");
    require(vp_vehicle_remove(h), "vp_vehicle_remove");
    EXPECT(vp_agents_test(h, nullptr, 0) == VP_E_INVALID_HANDLE, "removed vehicle");
}

void freeze() {
    start();
    flat();
    const vp_handle near_cart = cart(pose(0, 0, 0.02f));
    const vp_handle far_cart = cart(pose(150, 0, 0.02f));
    const float origin[3] = {0, 0, 0}, beside[3] = {140, 0, 0};
    require(vp_focus_set(origin), "vp_focus_set");
    int frozen = 0, thawed = 0;
    const auto count = [&](int) {
        for (const vp_event& e : poll()) {
            frozen += e.type == VP_EV_FROZEN;
            thawed += e.type == VP_EV_THAWED;
        }
    };
    run(1, count);
    control(far_cart, 1, 0);
    run(2, count);
    EXPECT((state(far_cart).flags & VP_VF_FROZEN) != 0, "frozen beyond 120 m");
    EXPECT((state(near_cart).flags & VP_VF_FROZEN) == 0, "near one still simulated");
    EXPECT(std::fabs(state(far_cart).pose.pos[1]) < 0.01f, "frozen vehicle ignores throttle");
    EXPECT(stats().bodies == 6, "%u bodies in the world", stats().bodies);
    require(vp_focus_set(beside), "vp_focus_set");
    run(3, count);
    EXPECT(state(far_cart).pose.pos[1] > 3, "thawed and drove %.1f m", state(far_cart).pose.pos[1]);
    EXPECT(frozen == 2 && thawed == 1, "%d frozen, %d thawed", frozen, thawed);
}

void config_file() {
    vp_config defaults = config(), loaded = config();
    require(vp_config_load(g_ini, &loaded), "vp_config_load");
    EXPECT(std::fabs(loaded.fixed_dt - defaults.fixed_dt) < 1e-6f, "%.8f", loaded.fixed_dt);
    loaded.fixed_dt = defaults.fixed_dt;
    loaded.max_frame_dt = defaults.max_frame_dt;
    EXPECT(std::memcmp(&loaded, &defaults, sizeof(loaded)) == 0, "[world] matches built-in defaults");
    vp_vehicle_desc a, b;
    vp_vehicle_desc_default(&a);
    vp_vehicle_desc_default(&b);
    b.mass = 1;
    b.shape_count = 1;
    require(vp_vehicle_desc_load(g_ini, "wagon", &b), "vp_vehicle_desc_load");
    EXPECT(std::memcmp(&a, &b, sizeof(a)) == 0, "[vehicle.wagon] matches built-in defaults");
    EXPECT(vp_vehicle_desc_load(g_ini, "none", &b) == VP_E_PARSE, "%s", vp_last_error());
    EXPECT(vp_config_load("missing.ini", &loaded) == VP_E_FILE, "%s", vp_last_error());
}

// ---- 碰撞形状 ----
// 盒可以旋转，一台最多 16 个形状。
void shapes() {
    const char* path = "shapes_test.ini";
    const auto load = [&](const std::string& body, vp_vehicle_desc& d) {
        std::FILE* f = std::fopen(path, "w");
        std::fprintf(f, "[vehicle.t]\nfriction = 0.02\nengine_accel = 0\nlateral_grip = 0\ntrip_grip = 0\n%s", body.c_str());
        std::fclose(f);
        vp_vehicle_desc_default(&d);
        return vp_vehicle_desc_load(path, "t", &d);
    };
    vp_vehicle_desc ramp, slab, many;
    // 斜面的 +Y 一端抬高 30°，放在上面的滑块应当滑向 -Y。
    require(load("mass = 5000\ncom = 0, 0, 0.1\nshape = box, 0, 0, 0.1, 3, 3, 0.1\nshape = box, 0, 0, 1.5, 2, 2.4, 0.05, 30, 0, 0\n", ramp), "ramp");
    require(load("mass = 20\ncom = 0, 0, 0.1\nshape = box, 0, 0, 0.1, 0.3, 0.3, 0.1\n", slab), "slab");
    start();
    flat();
    cart(pose(0, 0, 0.02f), 0, ramp);
    run(1);
    const vp_handle s = cart(pose(0, 0, 2.2f), 0, slab);
    run(0.8f);
    EXPECT(state(s).pose.pos[1] < -0.8f && std::fabs(state(s).pose.pos[0]) < 0.1f, "slid to y %.2f, x %.2f", state(s).pose.pos[1], state(s).pose.pos[0]);
    // 绕 X 轴转 90° 的薄板竖着落地，绕 Z 轴再转 90° 后厚度方向朝 X。
    vp_vehicle_desc wall;
    require(load("com = 0, 0, 0\nshape = box, 0, 0, 0, 1.5, 1, 0.2, 90, 0, 90\n", wall), "wall");
    start();
    flat();
    const vp_handle w = cart(pose(0, 0, 1.0f), 0, wall);
    run(0.2f);
    EXPECT(std::fabs(state(w).pose.pos[2] - 1) < 0.05f, "a slab turned on edge stands %.2f m high", state(w).pose.pos[2]);

    std::string lines;
    for (int i = 0; i < VP_MAX_SHAPES; ++i) lines += "shape = sphere, 0, 0, 0.5, 0.3\n";
    EXPECT(load(lines, many) == VP_OK && many.shape_count == 16, "%d shapes", many.shape_count);
    EXPECT(load(lines + "shape = sphere, 0, 0, 0.5, 0.3\n", many) == VP_E_PARSE, "one more is refused: %s", vp_last_error());
    EXPECT(load("shape = box, 0, 0, 0, 1, 1, 1, 90\n", many) == VP_E_PARSE, "an incomplete rotation is refused: %s", vp_last_error());
    std::remove(path);
}

// N 台车持续行驶并互撞，返回每帧 CPU 用时（微秒）的均值、P99 与最大值。
struct Cost {
    double mean, p99, max;
};
Cost swarm(int n, float seconds, bool drain, vp_stats& last) {
    start();
    terrain([](float x, float y) { return 0.5f * std::sin(x * 0.05f) * std::cos(y * 0.05f); });
    const int side = static_cast<int>(std::ceil(std::sqrt(static_cast<float>(n))));
    std::vector<vp_handle> carts;
    for (int i = 0; i < n; ++i)
        carts.push_back(cart(pose((i % side - side / 2) * 6.0f, (i / side - side / 2) * 8.0f, 1.0f, i * 37.0f)));
    std::vector<float> us;
    uint32_t noise = 12345;
    run(seconds, [&](int frame) {
        us.push_back(stats().step_us_last);
        if (frame % 40 == 0)
            for (vp_handle h : carts) {
                noise = noise * 1664525u + 1013904223u;
                const vp_vehicle_state s = state(h);
                const float limit = 60;
                const bool stray = std::fabs(s.pose.pos[0]) > limit || std::fabs(s.pose.pos[1]) > limit;
                if ((s.flags & VP_VF_OVERTURNED) || stray) {
                    const float x = static_cast<float>(noise % 80) - 40, y = static_cast<float>(noise / 80 % 80) - 40;
                    const vp_seed seed{sizeof(seed), VP_SEED_RESET, pose(x, y, 1.5f, static_cast<float>(noise % 360)), {0, 0, 0}, {0, 0, 0}};
                    require(vp_vehicle_seed(h, &seed), "vp_vehicle_seed");
                }
                control(h, 1, static_cast<float>(noise >> 8 & 0xFF) / 127.5f - 1);
            }
        if (drain) poll();
    });
    last = stats();
    Cost cost{0, 0, 0};
    for (float x : us) cost.mean += x / us.size();
    std::sort(us.begin(), us.end());
    cost.p99 = us[us.size() * 99 / 100];
    cost.max = us.back();
    return cost;
}

void budget() {
    const double limit = 1000;  // 微秒；16 台全部活动时单帧均值上限
    for (int n : {4, 8, 16, 32}) {
        vp_stats s;
        const Cost cost = swarm(n, 20, true, s);
        std::printf("  %2d active: mean %7.1f us, p99 %7.1f us, max %7.1f us per 75 Hz frame, %u manifolds\n", n, cost.mean,
                    cost.p99, cost.max, s.manifolds);
        if (n == 16) EXPECT(cost.mean < limit, "%.1f us of %.0f us", cost.mean, limit);
    }
    start();
    flat();
    for (int i = 0; i < 32; ++i) cart(pose((i % 8) * 5.0f, (i / 8) * 6.0f, 0.02f));
    run(4);
    float asleep = 0;
    run(2, [&](int) { asleep = std::max(asleep, stats().step_us_last); });
    EXPECT(stats().active == 0, "%u active of 32 parked, worst frame %.1f us", stats().active, asleep);

    // 城镇里有两千多个静态碰撞盒。它们从不移动，没有载具活动时不应产生开销。
    start();
    flat();
    const float half[3] = {0.5f, 0.5f, 3.0f};
    for (int i = 0; i < 2400; ++i) {
        const vp_pose at = pose(-40.0f + static_cast<float>(i % 80), 20.0f + static_cast<float>(i / 80), 2);
        require(vp_static_box_add(&at, half), "vp_static_box_add");
    }
    cart(pose(0, 0, 0.02f));
    run(4);
    double total = 0;
    for (int i = 0; i < 300; ++i) {
        run(kFrame * 1.5f);
        total += stats().step_us_last;
    }
    EXPECT(stats().active == 0 && total / 300 < 60, "%u static boxes, all asleep: mean %.1f us", stats().statics, total / 300);
}

// 30 分钟模拟时间，每 5 分钟记录一次占用。
void soak() {
    vp_stats s;
    const auto started = std::chrono::steady_clock::now();
    const Cost cost = swarm(16, 1800, true, s);
    const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
    std::printf("  1800 s simulated in %.1f s, mean %.1f us, p99 %.1f us, max %.1f us\n", wall, cost.mean, cost.p99, cost.max);
    EXPECT(s.vehicles == 16 && s.bodies == 21, "%u vehicles, %u bodies", s.vehicles, s.bodies);
    EXPECT(s.events_dropped == 0 && s.events_high_water < s.events_capacity / 4, "high water %u, dropped %u",
           s.events_high_water, s.events_dropped);
    EXPECT(s.faults == 0, "%u integrity faults", s.faults);
    EXPECT(s.tick >= 215000, "%u substeps", s.tick);
    for (int i = 0; i < 200; ++i) {
        start();
        flat();
        const vp_handle h = cart(pose(0, 0, 0.1f));
        run(0.1f);
        if (i % 2) require(vp_vehicle_remove(h), "vp_vehicle_remove");
    }
    vp_shutdown();
    EXPECT(vp_step(kFrame) == VP_E_NOT_INITIALIZED, "200 restarts, then shut down");
}

struct Scenario {
    const char* name;
    void (*body)();
};
const Scenario kScenarios[] = {
    {"abi", abi},           {"settle", settle},     {"terrain_off", terrain_off}, {"terrain_slope", terrain_slope},
    {"drive", drive},       {"brake", brake},       {"crash", crash},             {"rollover", rollover},
    {"native_cart", native_cart}, {"mass", mass}, {"statics", statics},   {"events", events}, {"agents", agents},     {"freeze", freeze},           {"config", config_file}, {"shapes", shapes},
    {"support", support}, {"edge", edge}, {"inside_building", inside_building}, {"random_ops", random_ops}, {"budget", budget},     {"soak", soak},
};

// ---- collide：两台载具以几种速度相撞，不开游戏先看结果 ----
vp_vehicle_desc load(const char* name) {
    vp_vehicle_desc d = wagon();
    require(vp_vehicle_desc_load(g_ini, name, &d), name);
    return d;
}

// 形状在车体坐标里沿 axis 方向伸出多远，side 为 +1 或 -1
float reach(const vp_vehicle_desc& d, int axis, float side) {
    float r = 0;
    for (int32_t i = 0; i < d.shape_count; ++i) {
        const vp_shape& s = d.shapes[i];
        const float half = s.type == VP_SHAPE_SPHERE ? s.size[0] : s.size[axis];
        r = std::max(r, side * s.center[axis] + half);
    }
    return r;
}

int collide(const char* attacker, const char* target, float offset) {
    const vp_vehicle_desc a = load(attacker), b = load(target);
    std::printf("%s hits the side of %s, %.1f m from its centre, full throttle for 2 s, then brakes. Result for the target:\n", attacker, target, offset);
    std::printf("speed m/s  max tilt deg  final tilt deg  turned deg  lifted m  moved m\n");
    for (float v : {3.0f, 5.0f, 7.0f, 9.0f}) {
        start();
        flat();
        const vp_handle hit = cart(pose(0, 0, 0.05f), 0, b);
        run(1);
        const vp_vehicle_state rest = state(hit);
        const vp_handle driver = cart(pose(-(reach(a, 1, 1) + reach(b, 0, -1) + 0.3f), offset, 0.05f, -90), v, a);
        float tilt = 0, lift = 0, turned = 0, last = 0;
        run(6, [&](int frame) {
            const float t = frame * kFrame;
            control(driver, t < 2 ? 1.0f : 0.0f, 0, t < 2 ? 0.0f : 1.0f);
            const vp_vehicle_state s = state(hit);
            const float yaw = std::atan2(-s.pose.fwd[0], s.pose.fwd[1]);
            turned += std::remainder(yaw - last, 6.2831853f);
            last = yaw;
            tilt = std::max(tilt, s.tilt_deg);
            lift = std::max(lift, s.pose.pos[2] - rest.pose.pos[2]);
        });
        const vp_vehicle_state s = state(hit);
        std::printf("%9.0f  %12.0f  %14.0f  %10.0f  %8.2f  %7.1f\n", v, tilt, s.tilt_deg, turned * 57.29578f, lift, std::hypot(s.pose.pos[0], s.pose.pos[1]));
    }
    vp_shutdown();
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
    const std::string wanted = argc > 1 ? argv[1] : "all";
    g_ini = argc > 2 ? argv[2] : "config/vphys.ini";
    if (wanted == "collide") {
        if (argc < 5) {
            std::printf("usage: vphys_harness collide <vphys.ini> <attacker> <target> [offset along the target, m]\n");
            return 2;
        }
        return collide(argv[3], argv[4], argc > 5 ? std::strtof(argv[5], nullptr) : 0);
    }
    bool matched = false;
    for (const Scenario& s : kScenarios) {
        if (wanted != "all" && wanted != s.name) continue;
        matched = true;
        std::printf("[%s]\n", s.name);
        s.body();
        vp_shutdown();
    }
    if (!matched) {
        std::printf("unknown scenario %s\n", wanted.c_str());
        return 2;
    }
    std::printf("%s: %d failure(s)\n", g_failures ? "FAILED" : "OK", g_failures);
    return g_failures ? 1 : 0;
}
