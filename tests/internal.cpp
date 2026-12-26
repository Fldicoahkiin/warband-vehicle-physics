// 直接链接物理核心，验证 C ABI 触发不到的保护路径：NaN 注入、位置跳变、欧拉与四元数连续性。
#include <cmath>
#include <limits>
#include <vector>

#include "check.h"
#include "config.h"
#include "pose.h"
#include "world.h"

namespace {

using namespace vphys;

vp_seed upright(float x, float y, float z) {
    return {sizeof(vp_seed), VP_SEED_REGISTER, {{x, y, z}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}}, {0, 0, 0}, {0, 0, 0}};
}

void flat(World& world) {
    const std::vector<float> h(101 * 101, 0.0f);
    const vp_terrain_desc d{sizeof(d), {-100, -100}, 2, 101, 101};
    world.set_terrain(d, h.data(), static_cast<uint32_t>(h.size()));
}

int faults(World& world) {
    vp_event e[64];
    int n = 0;
    for (uint32_t i = 0, got = world.poll(e, 64); i < got; ++i) n += e[i].type == VP_EV_FAULT;
    return n;
}

void integrity() {
    std::printf("[integrity]\n");
    World world(default_config());
    flat(world);
    vp_handle a = 0, b = 0;
    world.add_vehicle(default_vehicle_desc(), upright(0, 0, 0.05f), a);
    world.add_vehicle(default_vehicle_desc(), upright(3, 0, 0.05f), b);
    for (int i = 0; i < 100; ++i) world.step(1.0f / 75);

    const float nan = std::numeric_limits<float>::quiet_NaN();
    world.find(a)->body->setLinearVelocity(btVector3(nan, 0, 0));
    world.step(1.0f / 75);
    vp_vehicle_state s{};
    world.read_vehicle(a, s);
    EXPECT(std::isfinite(s.pose.pos[0]) && std::fabs(s.pose.pos[0]) < 0.1f, "x %.4f after NaN velocity", s.pose.pos[0]);
    EXPECT(faults(world) == 1, "one FAULT event");
    world.read_vehicle(b, s);
    EXPECT(std::isfinite(s.pose.pos[0]) && std::fabs(s.pose.pos[0] - 3) < 0.1f, "neighbour unaffected, x %.4f", s.pose.pos[0]);

    btTransform jumped = world.find(a)->body->getWorldTransform();
    jumped.getOrigin() += btVector3(50, 0, 0);
    world.find(a)->body->setWorldTransform(jumped);
    world.step(1.0f / 75);
    world.read_vehicle(a, s);
    EXPECT(std::fabs(s.pose.pos[0]) < 0.1f, "x %.4f after a 50 m jump", s.pose.pos[0]);

    for (int i = 0; i < 5; ++i) {
        world.find(a)->body->setAngularVelocity(btVector3(nan, nan, nan));
        world.step(1.0f / 75);
    }
    world.read_vehicle(a, s);
    EXPECT((s.flags & VP_VF_DISABLED) != 0, "disabled after repeated faults, flags 0x%x", s.flags);
    world.seed_vehicle(a, upright(0, 0, 0.05f));
    for (int i = 0; i < 200; ++i) world.step(1.0f / 75);
    world.read_vehicle(a, s);
    EXPECT((s.flags & VP_VF_DISABLED) == 0 && std::fabs(s.pose.pos[2]) < 0.03f, "seed revives it, z %.4f", s.pose.pos[2]);

    btTransform buried = world.find(a)->body->getWorldTransform();
    buried.getOrigin().setZ(btScalar(-0.6));
    world.find(a)->last_good = buried;
    world.find(a)->body->setWorldTransform(buried);
    for (int i = 0; i < 100; ++i) world.step(1.0f / 75);
    world.read_vehicle(a, s);
    EXPECT(std::fabs(s.pose.pos[2]) < 0.03f, "buried vehicle lifted to z %.4f", s.pose.pos[2]);
}

void timing() {
    std::printf("[timing]\n");
    World world(default_config());
    int total = 0;
    for (int i = 0; i < 1000; ++i) total += world.step(0.0131f);
    EXPECT(std::abs(total - 1572) <= 1, "%d substeps for 13.1 s", total);
    EXPECT(world.step(0) == 0, "paused frame runs no substep");
    const int burst = world.step(2.0f);
    vp_stats s{};
    world.stats(s);
    EXPECT(burst == 8 && std::fabs(s.dropped_time - 1.9333f) < 0.01f, "2 s hitch: %d substeps, %.4f s dropped", burst, s.dropped_time);
}

void overflow() {
    std::printf("[overflow]\n");
    const auto make = [](int type, uint32_t layer, uint32_t tick) {
        vp_event e{};
        e.type = type;
        e.b = layer == VP_LAYER_VEHICLE ? 9 : 0;  // 0 也是合法的人马编号
        e.layer_b = layer;
        e.tick = tick;
        return e;
    };
    EventQueue queue;
    queue.push(make(VP_EV_OVERTURNED, 0, 0));
    queue.push(make(VP_EV_COLLISION, VP_LAYER_VEHICLE, 1));
    for (uint32_t t = 2; t < EventQueue::kCapacity; ++t) queue.push(make(VP_EV_COLLISION, VP_LAYER_TERRAIN, t));
    queue.push(make(VP_EV_COLLISION, VP_LAYER_VEHICLE, 1000));
    queue.push(make(VP_EV_RECOVERED, 0, 1001));
    for (uint32_t t = 0; t < 300; ++t) queue.push(make(VP_EV_COLLISION, t % 2 ? VP_LAYER_AGENT : VP_LAYER_VEHICLE, 2000 + t));
    queue.push(make(VP_EV_COLLISION, VP_LAYER_TERRAIN, 5000));
    std::vector<vp_event> out(EventQueue::kCapacity);
    const uint32_t n = queue.poll(out.data(), EventQueue::kCapacity);
    int states = 0, ground = 0;
    bool ordered = true;
    for (uint32_t i = 0; i < n; ++i) {
        states += out[i].type != VP_EV_COLLISION;
        ground += out[i].type == VP_EV_COLLISION && out[i].layer_b == VP_LAYER_TERRAIN;
        ordered = ordered && (i == 0 || out[i - 1].tick < out[i].tick);
    }
    EXPECT(states == 2, "%d state events survive", states);
    EXPECT(ground == 0, "%d ground hits left once vehicle and agent hits fill the queue", ground);
    EXPECT(n == EventQueue::kCapacity && ordered, "%u events, still in order", n);
    EXPECT(queue.dropped() == 303, "%u dropped", queue.dropped());
}

void continuity() {
    std::printf("[continuity]\n");
    btVector3 euler(0, 0, 0);
    btQuaternion q(0, 0, 0, 1);
    float worst_euler = 0, worst_dot = 1, raw_worst = 0;
    btVector3 raw_previous(0, 0, 0);
    btMatrix3x3 basis = btMatrix3x3::getIdentity();
    // 连续翻滚 20 圈，每步 2 度，转轴缓慢变化，使俯仰多次越过 90 度。
    for (int i = 0; i < 3600; ++i) {
        const btVector3 axis = btVector3(1, btSin(i * btScalar(0.003)), btCos(i * btScalar(0.002)) * btScalar(0.5)).normalized();
        basis = btMatrix3x3(btQuaternion(axis, 2 * SIMD_RADS_PER_DEG)) * basis;
        basis = btMatrix3x3([&] { btQuaternion r; basis.getRotation(r); return r.normalized(); }());
        const btVector3 next = unwrap_euler(basis, euler);
        const btVector3 raw = unwrap_euler(basis, btVector3(0, 0, 0));
        // 万向锁附近偏航与横滚本就会快速互换，只在俯仰离开极点时比较。
        const bool away = btFabs(basis.getColumn(1).z()) < btScalar(0.95);
        if (away && i > 0) {
            worst_euler = btMax(worst_euler, (next - euler).length());
            raw_worst = btMax(raw_worst, (raw - raw_previous).length());
        }
        euler = next;
        raw_previous = raw;
        btQuaternion r;
        basis.getRotation(r);
        const btQuaternion fixed = same_hemisphere(r, q);
        worst_dot = btMin(worst_dot, fixed.dot(q));
        q = fixed;
    }
    EXPECT(worst_euler < 30, "largest euler step %.1f deg (without unwrapping %.1f)", worst_euler, raw_worst);
    EXPECT(worst_dot > 0.99f, "smallest consecutive quaternion dot %.4f", worst_dot);

    const btTransform a(btQuaternion(btVector3(0, 0, 1), btScalar(3.0)));
    const btTransform b(btQuaternion(btVector3(0, 0, 1), btScalar(-3.0)));
    const btTransform mid = interpolate(a, b, btScalar(0.5));
    EXPECT(mid.getBasis().getColumn(0).x() < -0.99f, "interpolating 172 to -172 deg passes through 180, cos %.3f",
           mid.getBasis().getColumn(0).x());
}

}  // namespace

int main() {
    integrity();
    timing();
    overflow();
    continuity();
    std::printf("%s: %d failure(s)\n", g_failures ? "FAILED" : "OK", g_failures);
    return g_failures ? 1 : 0;
}
