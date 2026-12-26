#pragma once
#include <memory>
#include <unordered_map>
#include <vector>

#include "btBulletDynamicsCommon.h"
#include "BulletCollision/CollisionShapes/btHeightfieldTerrainShape.h"
#include "event_queue.h"
#include "vphys.h"

namespace vphys {

// 人马在载具坐标系里的上一次位置，用来求相对速度。
struct AgentTrack {
    btVector3 local;
    double time = 0;
    double last_hit = -1.0e9;
    bool touching = false;
};

struct Vehicle {
    vp_handle handle = 0;
    vp_vehicle_desc desc{};
    vp_control control{};
    uint32_t flags = 0;

    std::vector<std::unique_ptr<btCollisionShape>> children;
    std::unique_ptr<btCompoundShape> compound;
    std::unique_ptr<btRigidBody> body;
    btScalar com_height = 0;   // 质心到最低形状点的距离
    btVector3 inertia{0, 0, 0};

    btTransform previous;      // 上一物理步的刚体变换，用于插值
    btTransform last_good;     // 最近一个通过异常保护检查的变换
    btVector3 pre_linvel{0, 0, 0};  // 求解前的速度，用于计算接近速度
    btVector3 pre_angvel{0, 0, 0};

    btVector3 ground_normal{0, 0, 1};
    btVector3 ground_point{0, 0, 0};  // 按法向冲量加权的接地点，世界坐标
    btScalar load = 0;         // 轮下法向载荷 / 自重，经平滑

    btScalar tip_timer = 0;
    btScalar since_transition = 1.0e6f;
    int32_t consecutive_faults = 0;
    uint32_t last_fault_tick = 0;

    btTransform published;     // 插值后的 prop 原点变换
    btTransform delivered;     // 调用方最近一次取走的变换
    btQuaternion published_rotation{0, 0, 0, 1};
    btVector3 euler{0, 0, 0};

    std::unordered_map<int32_t, AgentTrack> agents;

    bool in_world() const { return (flags & (VP_VF_FROZEN | VP_VF_DISABLED)) == 0; }
};

class World {
public:
    explicit World(const vp_config& config);
    ~World();
    World(const World&) = delete;
    World& operator=(const World&) = delete;

    int32_t set_terrain(const vp_terrain_desc& desc, const float* heights, uint32_t count);
    void enable_terrain(bool enabled);
    int32_t add_static_box(const vp_pose& center, const float half_extents[3]);
    void clear_statics();

    int32_t add_vehicle(const vp_vehicle_desc& desc, const vp_seed& seed, vp_handle& out);
    int32_t remove_vehicle(vp_handle handle);
    int32_t seed_vehicle(vp_handle handle, const vp_seed& seed);
    int32_t control_vehicle(vp_handle handle, const vp_control& control);
    int32_t read_vehicle(vp_handle handle, vp_vehicle_state& out);

    void set_focus(const btVector3& focus);
    int32_t step(float frame_dt);
    int32_t test_agents(vp_handle handle, const vp_agent* agents, uint32_t count);
    uint32_t poll(vp_event* out, uint32_t capacity) { return events_.poll(out, capacity); }
    void stats(vp_stats& out) const;

    Vehicle* find(vp_handle handle);

private:
    // 层间的相交与响应策略；地形开关在这里生效。
    class Dispatcher : public btCollisionDispatcher {
    public:
        Dispatcher(btCollisionConfiguration* configuration, const World& world)
            : btCollisionDispatcher(configuration), world_(world) {}
        bool needsCollision(const btCollisionObject* a, const btCollisionObject* b) override;
        bool needsResponse(const btCollisionObject* a, const btCollisionObject* b) override;

    private:
        const World& world_;
    };

    struct StaticBox {
        std::unique_ptr<btBoxShape> shape;
        std::unique_ptr<btRigidBody> body;
    };

    // 一次撞击的冲量分布在相邻几个物理步里，累计 kImpactWindow 个物理步后才成为事件。
    struct Impact {
        vp_event event;
        uint32_t until;
        bool responds;
    };

    struct Slot {
        std::unique_ptr<Vehicle> vehicle;
        uint16_t generation = 0;
    };

    std::unique_ptr<btRigidBody> make_static(btCollisionShape* shape, const btTransform& at, int layer);
    StaticBox make_box(const btTransform& at, const btVector3& half_extents);
    void take_out(btRigidBody* body);
    bool outside_terrain(const btVector3& at) const;
    void remove_terrain();
    void place(Vehicle& v, const btTransform& prop, const btVector3& linvel, const btVector3& angvel);
    btScalar burial(const Vehicle& v, const btTransform& body) const;
    btVector3 shift_inside(const Vehicle& v, const btTransform& body) const;
    btScalar rise_above_statics(Vehicle& v, btTransform body);
    void enter_world(Vehicle& v);
    void leave_world(Vehicle& v);

    void substep();
    void drive(Vehicle& v);
    void scan_contacts();
    void check_integrity(Vehicle& v);
    void update_tilt(Vehicle& v);
    void update_freeze();
    void publish(btScalar alpha);
    void emit(int type, const Vehicle& v, float value);
    bool terrain_height(const btVector3& at, btScalar& height) const;
    btVector3 terrain_normal(const btVector3& at) const;
    static bool smooth_terrain_contact(btManifoldPoint& contact, const btCollisionObjectWrapper* a, int, int,
                                       const btCollisionObjectWrapper* b, int, int);
    void record_impact(const vp_event& contact, bool responds);
    void flush_impacts();

    vp_config config_;
    btDefaultCollisionConfiguration configuration_;
    Dispatcher dispatcher_;
    btDbvtBroadphase broadphase_;
    btSequentialImpulseConstraintSolver solver_;
    btDiscreteDynamicsWorld world_;

    std::vector<float> heights_;
    vp_terrain_desc terrain_desc_{};
    std::unique_ptr<btHeightfieldTerrainShape> terrain_shape_;
    std::unique_ptr<btRigidBody> terrain_body_;
    std::vector<StaticBox> borders_;  // 地形四周的挡墙
    bool terrain_enabled_;

    std::vector<StaticBox> statics_;
    std::vector<Slot> slots_;
    uint32_t vehicle_count_ = 0;

    EventQueue events_;
    std::vector<Impact> impacts_;
    std::unordered_map<uint64_t, uint32_t> last_collision_;  // 物体对 -> 最近一次事件的物理步序号

    bool has_focus_ = false;
    btVector3 focus_{0, 0, 0};
    double accumulator_ = 0;
    double dropped_time_ = 0;
    double clock_ = 0;  // s，累计推进的时间
    uint32_t tick_ = 0;
    uint32_t faults_ = 0;
    float step_us_last_ = 0;
    float step_us_avg_ = 0;
    float step_us_max_ = 0;
};

}  // namespace vphys
