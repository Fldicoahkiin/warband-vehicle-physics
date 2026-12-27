#include "world.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <iterator>

#include "BulletCollision/CollisionDispatch/btCollisionObjectWrapper.h"
#include "BulletCollision/CollisionDispatch/btManifoldResult.h"
#include "pose.h"

namespace vphys {
namespace {

constexpr uint32_t kFreezeInterval = 30;      // 物理步；冻结检查的间隔
constexpr btScalar kBurialDepth = btScalar(0.5);  // m；质心低于地形超过此值视为状态无效
constexpr btScalar kStaticDepth = btScalar(0.25);  // m；放置时与静态碰撞盒的穿透超过此值就抬到盒顶
constexpr btScalar kGroundNormalZ = btScalar(0.5);
constexpr btScalar kImpactSpeed = btScalar(0.8);  // m/s；低于此接近速度的接触不算撞击
constexpr btScalar kBorderThickness = btScalar(5);  // m；挡墙的半厚度
constexpr btScalar kBorderHeight = btScalar(100);   // m；挡墙高出地形最高点的高度
constexpr uint32_t kImpactWindow = 3;             // 物理步；撞击冲量的累计窗口
constexpr btScalar kAgentMargin = btScalar(0.1);  // m；引擎会让人马停在碰撞体外一点，留出的接触余量
constexpr double kAgentMemory = 0.25;             // s；人马离开这么久后丢弃它的上一次位置
constexpr uint32_t kMaxAgents = 1024;

// userIndex 存载具句柄（非载具为 0），userIndex2 存 response_mask，userIndex3 存层。
vp_handle handle_of(const btCollisionObject* o) { return static_cast<vp_handle>(o->getUserIndex()); }
uint32_t response_of(const btCollisionObject* o) { return static_cast<uint32_t>(o->getUserIndex2()); }
uint32_t layer_of(const btCollisionObject* o) { return static_cast<uint32_t>(o->getUserIndex3()); }

// 同一对物体的键，与 a、b 的先后无关。地形与静态物体按层合并：
// 层值小于 16，不会与代数至少为 1 的句柄冲突。
uint64_t pair_key(vp_handle a, vp_handle b, uint32_t layer_b) {
    const uint32_t other = b ? b : layer_b;
    return (static_cast<uint64_t>(btMin(a, other)) << 32) | btMax(a, other);
}

btScalar toward_zero(btScalar speed, btScalar dt, btScalar limit) {
    return -btClamped(speed / dt, -limit, limit);
}

btVector3 limited(const btVector3& v, btScalar limit) {
    const btScalar length = v.length();
    return length > limit ? v * (limit / length) : v;
}

btMatrix3x3 rotation_of(const vp_shape& shape) {
    const btVector3 r = btVector3(shape.rotation[0], shape.rotation[1], shape.rotation[2]) * SIMD_RADS_PER_DEG;
    return btMatrix3x3(btQuaternion(btVector3(0, 0, 1), r.z()) * btQuaternion(btVector3(0, 1, 0), r.y()) *
                       btQuaternion(btVector3(1, 0, 0), r.x()));
}

// 各形状按体积分配质量，用平行轴定理合成绕质心的惯性张量，取对角线。
// 忽略惯性积：车体左右对称，前后不对称量远小于对角线上的值。
btVector3 derive_inertia(const vp_vehicle_desc& desc) {
    btScalar volume[VP_MAX_SHAPES], total = 0;
    for (int i = 0; i < desc.shape_count; ++i) {
        const float* s = desc.shapes[i].size;
        volume[i] = desc.shapes[i].type == VP_SHAPE_BOX ? 8 * s[0] * s[1] * s[2]
                                                       : btScalar(4.0 / 3.0) * SIMD_PI * s[0] * s[0] * s[0];
        total += volume[i];
    }
    btVector3 inertia(0, 0, 0);
    for (int i = 0; i < desc.shape_count; ++i) {
        const vp_shape& shape = desc.shapes[i];
        const btScalar m = desc.mass * volume[i] / total;
        const btVector3 s(shape.size[0], shape.size[1], shape.size[2]);
        const btVector3 d = btVector3(shape.center[0], shape.center[1], shape.center[2]) -
                            btVector3(desc.com[0], desc.com[1], desc.com[2]);
        btVector3 own = btVector3(1, 1, 1) * (btScalar(0.4) * m * s.x() * s.x());
        if (shape.type == VP_SHAPE_BOX) {
            const btVector3 box = btVector3(s.y() * s.y() + s.z() * s.z(), s.x() * s.x() + s.z() * s.z(),
                                            s.x() * s.x() + s.y() * s.y()) * (m / 3);
            const btMatrix3x3 r = rotation_of(shape);
            for (int k = 0; k < 3; ++k) own[k] = (r[k] * r[k]).dot(box);  // R · diag(box) · Rᵀ 的对角线
        }
        inertia += own + btVector3(d.y() * d.y() + d.z() * d.z(), d.x() * d.x() + d.z() * d.z(),
                                   d.x() * d.x() + d.y() * d.y()) * m;
    }
    return inertia;
}

}  // namespace

bool World::Dispatcher::needsCollision(const btCollisionObject* a, const btCollisionObject* b) {
    if (!world_.terrain_enabled_ && ((layer_of(a) | layer_of(b)) & VP_LAYER_TERRAIN)) return false;
    return btCollisionDispatcher::needsCollision(a, b);
}

bool World::Dispatcher::needsResponse(const btCollisionObject* a, const btCollisionObject* b) {
    return btCollisionDispatcher::needsResponse(a, b) && (response_of(a) & layer_of(b)) && (response_of(b) & layer_of(a));
}

World::World(const vp_config& config)
    : config_(config),
      dispatcher_(&configuration_, *this),
      world_(&dispatcher_, &broadphase_, &solver_, &configuration_),
      terrain_enabled_(config.terrain_collision != 0),
      slots_(static_cast<size_t>(config.max_vehicles)) {
    world_.setGravity(btVector3(0, 0, -config.gravity));
    world_.setForceUpdateAllAabbs(false);  // 默认每个物理步刷新所有包围盒，城镇的两千多个静态碰撞盒会占去大部分时间
    btContactSolverInfo& info = world_.getSolverInfo();
    info.m_numIterations = config.solver_iterations;
    info.m_erp = config.erp;
    info.m_erp2 = config.erp2;
    info.m_splitImpulse = config.split_impulse;
    info.m_splitImpulsePenetrationThreshold = config.split_threshold;
    gContactAddedCallback = &World::smooth_terrain_contact;  // DLL 私有的 Bullet 副本，不影响其他模块
}

World::~World() {
    for (Slot& slot : slots_)
        if (slot.vehicle && slot.vehicle->in_world()) leave_world(*slot.vehicle);
    clear_statics();
    remove_terrain();
}

std::unique_ptr<btRigidBody> World::make_static(btCollisionShape* shape, const btTransform& at, int layer) {
    btRigidBody::btRigidBodyConstructionInfo info(0, nullptr, shape);
    info.m_startWorldTransform = at;
    info.m_friction = 1;  // Bullet 以乘积合成摩擦，载具一侧的取值即最终摩擦
    info.m_restitution = 1;
    auto body = std::make_unique<btRigidBody>(info);
    body->setUserIndex(0);
    body->setUserIndex2(-1);
    body->setUserIndex3(layer);
    world_.addRigidBody(body.get(), layer, VP_LAYER_VEHICLE | VP_LAYER_AGENT);
    return body;
}

World::StaticBox World::make_box(const btTransform& at, const btVector3& half_extents) {
    StaticBox box;
    box.shape = std::make_unique<btBoxShape>(half_extents);
    box.body = make_static(box.shape.get(), at, VP_LAYER_STATIC);
    return box;
}

// 从物理世界移除刚体。Bullet 移除时不唤醒邻居，靠它支撑而休眠的载具会悬空，因此先逐个唤醒。
void World::take_out(btRigidBody* body) {
    for (int i = 0; i < dispatcher_.getNumManifolds(); ++i) {
        const btPersistentManifold* manifold = dispatcher_.getManifoldByIndexInternal(i);
        if (manifold->getNumContacts() == 0) continue;
        if (manifold->getBody0() == body) manifold->getBody1()->activate();
        else if (manifold->getBody1() == body) manifold->getBody0()->activate();
    }
    world_.removeRigidBody(body);
}

int32_t World::set_terrain(const vp_terrain_desc& desc, const float* heights, uint32_t count) {
    if (desc.nx < 2 || desc.ny < 2 || desc.nx > 1024 || desc.ny > 1024) return VP_E_INVALID_ARG;
    if (count != static_cast<uint32_t>(desc.nx) * static_cast<uint32_t>(desc.ny)) return VP_E_INVALID_ARG;
    if (!std::isfinite(desc.spacing) || desc.spacing < 0.1f || desc.spacing > 50.0f) return VP_E_INVALID_ARG;
    if (!std::isfinite(desc.origin[0]) || !std::isfinite(desc.origin[1])) return VP_E_INVALID_ARG;
    float low = heights[0], high = heights[0];
    for (uint32_t i = 0; i < count; ++i) {
        if (!std::isfinite(heights[i]) || std::fabs(heights[i]) > 1.0e4f) return VP_E_INVALID_ARG;
        low = btMin(low, heights[i]);
        high = btMax(high, heights[i]);
    }
    // 平坦地形的高度范围为 0，留出余量使包围盒有厚度。
    low -= 1;
    high += 1;

    remove_terrain();
    terrain_desc_ = desc;
    heights_.assign(heights, heights + count);
    terrain_shape_ = std::make_unique<btHeightfieldTerrainShape>(desc.nx, desc.ny, heights_.data(), low, high, 2, false);
    terrain_shape_->setLocalScaling(btVector3(desc.spacing, desc.spacing, 1));
    // Bullet 把高度场的包围盒中心放在刚体原点。
    btTransform at = btTransform::getIdentity();
    at.setOrigin(btVector3(desc.origin[0] + desc.spacing * (desc.nx - 1) / 2,
                           desc.origin[1] + desc.spacing * (desc.ny - 1) / 2, (low + high) / 2));
    terrain_body_ = make_static(terrain_shape_.get(), at, VP_LAYER_TERRAIN);
    terrain_body_->setUserPointer(this);
    terrain_body_->setCollisionFlags(terrain_body_->getCollisionFlags() | btCollisionObject::CF_CUSTOM_MATERIAL_CALLBACK);

    // 高度场之外没有地面，四周立墙，载具开到边界时停下而不是掉出世界。
    const btScalar half_x = desc.spacing * (desc.nx - 1) / 2, half_y = desc.spacing * (desc.ny - 1) / 2;
    const btScalar half_z = (high - low + kBorderHeight) / 2;
    const btVector3 middle(at.getOrigin().x(), at.getOrigin().y(), low + half_z);
    for (const btScalar side : {btScalar(-1), btScalar(1)}) {
        const btVector3 along_x(side * (half_x + kBorderThickness), 0, 0), along_y(0, side * (half_y + kBorderThickness), 0);
        borders_.push_back(make_box(btTransform(btMatrix3x3::getIdentity(), middle + along_x),
                                    btVector3(kBorderThickness, half_y + 2 * kBorderThickness, half_z)));
        borders_.push_back(make_box(btTransform(btMatrix3x3::getIdentity(), middle + along_y),
                                    btVector3(half_x + 2 * kBorderThickness, kBorderThickness, half_z)));
    }
    return VP_OK;
}

void World::remove_terrain() {
    for (StaticBox& border : borders_) take_out(border.body.get());
    borders_.clear();
    if (terrain_body_) take_out(terrain_body_.get());
    terrain_body_.reset();
    terrain_shape_.reset();
}

void World::enable_terrain(bool enabled) {
    terrain_enabled_ = enabled;
    for (Slot& slot : slots_) {
        if (!slot.vehicle || !slot.vehicle->in_world()) continue;
        btRigidBody* body = slot.vehicle->body.get();
        // 过滤只拦新的检测，已有的接触点会留在缓存里继续托住车，必须一并清掉。
        broadphase_.getOverlappingPairCache()->cleanProxyFromPairs(body->getBroadphaseHandle(), &dispatcher_);
        body->activate(true);
    }
}

bool World::outside_terrain(const btVector3& at) const {
    if (!terrain_shape_ || !terrain_enabled_) return false;
    const btScalar x = at.x() - terrain_desc_.origin[0], y = at.y() - terrain_desc_.origin[1];
    return x < 0 || y < 0 || x > terrain_desc_.spacing * (terrain_desc_.nx - 1) || y > terrain_desc_.spacing * (terrain_desc_.ny - 1);
}

bool World::terrain_height(const btVector3& at, btScalar& height) const {
    if (!terrain_shape_ || !terrain_enabled_) return false;
    const btScalar x = (at.x() - terrain_desc_.origin[0]) / terrain_desc_.spacing;
    const btScalar y = (at.y() - terrain_desc_.origin[1]) / terrain_desc_.spacing;
    if (x < 0 || y < 0 || x >= terrain_desc_.nx - 1 || y >= terrain_desc_.ny - 1) return false;
    const int ix = static_cast<int>(x), iy = static_cast<int>(y);
    const btScalar fx = x - ix, fy = y - iy;
    const auto h = [&](int i, int j) { return btScalar(heights_[static_cast<size_t>(j) * terrain_desc_.nx + i]); };
    height = (h(ix, iy) * (1 - fx) + h(ix + 1, iy) * fx) * (1 - fy) +
             (h(ix, iy + 1) * (1 - fx) + h(ix + 1, iy + 1) * fx) * fy;
    return true;
}

btVector3 World::terrain_normal(const btVector3& at) const {
    const btScalar reach = terrain_desc_.spacing / 2;
    const btScalar width = terrain_desc_.spacing * (terrain_desc_.nx - 1), depth = terrain_desc_.spacing * (terrain_desc_.ny - 1);
    const auto h = [&](btScalar x, btScalar y) {
        btScalar height = 0;
        terrain_height(btVector3(btClamped(x, btScalar(terrain_desc_.origin[0]), terrain_desc_.origin[0] + width * btScalar(0.9999)),
                                 btClamped(y, btScalar(terrain_desc_.origin[1]), terrain_desc_.origin[1] + depth * btScalar(0.9999)), 0),
                       height);
        return height;
    };
    return btVector3(h(at.x() - reach, at.y()) - h(at.x() + reach, at.y()), h(at.x(), at.y() - reach) - h(at.x(), at.y() + reach),
                     2 * reach).normalized();
}

// 高度场由三角形拼成，形状滑过三角形之间的内部边时会得到倾斜的伪法线，表现为行驶弹跳。
// 地表是 z = f(x, y)，用该点的真实地表法线替换即可消除。
bool World::smooth_terrain_contact(btManifoldPoint& contact, const btCollisionObjectWrapper* a, int, int,
                                   const btCollisionObjectWrapper* b, int, int) {
    // 接触法线由 b 指向 a。
    const bool terrain_is_b = layer_of(b->getCollisionObject()) == VP_LAYER_TERRAIN;
    const btCollisionObject* terrain = (terrain_is_b ? b : a)->getCollisionObject();
    const World* world = static_cast<const World*>(terrain->getUserPointer());
    const btVector3 normal = world->terrain_normal(contact.getPositionWorldOnB());
    contact.m_normalWorldOnB = terrain_is_b ? normal : -normal;
    return true;
}

int32_t World::add_static_box(const vp_pose& center, const float half_extents[3]) {
    if (statics_.size() >= static_cast<size_t>(config_.max_statics)) return VP_E_CAPACITY;
    btTransform at;
    if (!to_transform(center, at)) return VP_E_INVALID_ARG;
    for (int i = 0; i < 3; ++i)
        if (!std::isfinite(half_extents[i]) || half_extents[i] < 0.05f || half_extents[i] > 1000.0f) return VP_E_INVALID_ARG;
    statics_.push_back(make_box(at, btVector3(half_extents[0], half_extents[1], half_extents[2])));
    return VP_OK;
}

void World::clear_statics() {
    for (StaticBox& box : statics_) take_out(box.body.get());
    statics_.clear();
}

Vehicle* World::find(vp_handle handle) {
    const size_t index = handle & 0xFFFFu;
    if (handle == 0 || index >= slots_.size()) return nullptr;
    Vehicle* v = slots_[index].vehicle.get();
    return v && v->handle == handle ? v : nullptr;
}

int32_t World::add_vehicle(const vp_vehicle_desc& desc, const vp_seed& seed, vp_handle& out) {
    btTransform prop;
    if (!to_transform(seed.pose, prop)) return VP_E_INVALID_ARG;
    const btVector3 linvel(seed.linvel[0], seed.linvel[1], seed.linvel[2]);
    const btVector3 angvel(seed.angvel[0], seed.angvel[1], seed.angvel[2]);
    if (!is_finite(linvel) || !is_finite(angvel)) return VP_E_INVALID_ARG;
    if (outside_terrain(prop.getOrigin())) return VP_E_OUTSIDE;

    size_t index = 0;
    while (index < slots_.size() && slots_[index].vehicle) ++index;
    if (index == slots_.size()) return VP_E_CAPACITY;

    auto v = std::make_unique<Vehicle>();
    v->desc = desc;
    v->control.struct_size = sizeof(vp_control);

    // Bullet 刚体的原点就是质心。把每个子形状平移 -com，复合形状的原点便落在质心上。
    const btVector3 com(desc.com[0], desc.com[1], desc.com[2]);
    v->compound = std::make_unique<btCompoundShape>();
    btScalar lowest = 0;
    for (int i = 0; i < desc.shape_count; ++i) {
        const vp_shape& s = desc.shapes[i];
        std::unique_ptr<btCollisionShape> child;
        if (s.type == VP_SHAPE_BOX) child = std::make_unique<btBoxShape>(btVector3(s.size[0], s.size[1], s.size[2]));
        else child = std::make_unique<btSphereShape>(s.size[0]);
        btTransform local = btTransform::getIdentity();
        local.setOrigin(btVector3(s.center[0], s.center[1], s.center[2]) - com);
        if (s.type == VP_SHAPE_BOX) local.setBasis(rotation_of(s));
        btVector3 low, high;
        child->getAabb(local, low, high);
        lowest = btMin(lowest, low.z());
        v->compound->addChildShape(local, child.get());
        v->children.push_back(std::move(child));
    }
    v->com_height = -lowest;
    v->inertia = desc.inertia[0] > 0 ? btVector3(desc.inertia[0], desc.inertia[1], desc.inertia[2]) : derive_inertia(desc);

    btRigidBody::btRigidBodyConstructionInfo info(desc.mass, nullptr, v->compound.get(), v->inertia);
    info.m_friction = desc.friction;
    info.m_restitution = desc.restitution;
    info.m_linearDamping = desc.linear_damping;
    info.m_angularDamping = desc.angular_damping;
    info.m_linearSleepingThreshold = config_.sleep_linear;
    info.m_angularSleepingThreshold = config_.sleep_angular;
    v->body = std::make_unique<btRigidBody>(info);

    Slot& slot = slots_[index];
    if (++slot.generation == 0) slot.generation = 1;
    v->handle = (static_cast<uint32_t>(slot.generation) << 16) | static_cast<uint32_t>(index);
    v->body->setUserIndex(static_cast<int>(v->handle));
    v->body->setUserIndex2(static_cast<int>(desc.response_mask));
    v->body->setUserIndex3(static_cast<int>(desc.collision_group));

    place(*v, prop, linvel, angvel);
    v->delivered = v->published;
    v->flags |= VP_VF_POSE_DIRTY;
    enter_world(*v);
    out = v->handle;
    slot.vehicle = std::move(v);
    ++vehicle_count_;
    return VP_OK;
}

int32_t World::remove_vehicle(vp_handle handle) {
    Vehicle* v = find(handle);
    if (!v) return VP_E_INVALID_HANDLE;
    if (v->in_world()) leave_world(*v);
    impacts_.erase(std::remove_if(impacts_.begin(), impacts_.end(),
                                  [&](const Impact& i) { return i.event.a == handle || i.event.b == handle; }),
                   impacts_.end());
    for (auto it = last_collision_.begin(); it != last_collision_.end();) {
        const bool involved = static_cast<uint32_t>(it->first >> 32) == handle || static_cast<uint32_t>(it->first) == handle;
        it = involved ? last_collision_.erase(it) : std::next(it);
    }
    slots_[handle & 0xFFFFu].vehicle.reset();
    --vehicle_count_;
    return VP_OK;
}

void World::enter_world(Vehicle& v) {
    world_.addRigidBody(v.body.get(), static_cast<int>(v.desc.collision_group), static_cast<int>(v.desc.collision_mask));
    // 包围盒溢出时 Bullet 会置 DISABLE_SIMULATION，activate() 无法解除该状态，必须强制改写。
    v.body->forceActivationState(ACTIVE_TAG);
    v.body->setDeactivationTime(0);
}

void World::leave_world(Vehicle& v) { take_out(v.body.get()); }

// 各形状最低点陷入地形的最大深度，未陷入时为 0。
btScalar World::burial(const Vehicle& v, const btTransform& body) const {
    btScalar depth = 0;
    for (int i = 0; i < v.compound->getNumChildShapes(); ++i) {
        btVector3 low, high;
        const btTransform at = body * v.compound->getChildTransform(i);
        v.compound->getChildShape(i)->getAabb(at, low, high);
        btScalar ground = 0;
        if (terrain_height(at.getOrigin(), ground)) depth = btMax(depth, ground - low.z());
    }
    return depth;
}

// 车身伸出地形边界时，返回水平挪回界内的位移。留在原处会被四周的挡墙挤出，触发状态回退。
btVector3 World::shift_inside(const Vehicle& v, const btTransform& body) const {
    btVector3 shift(0, 0, 0);
    if (!terrain_shape_ || !terrain_enabled_) return shift;
    const btScalar size[] = {terrain_desc_.spacing * (terrain_desc_.nx - 1), terrain_desc_.spacing * (terrain_desc_.ny - 1)};
    btVector3 low(BT_LARGE_FLOAT, BT_LARGE_FLOAT, 0), high(-BT_LARGE_FLOAT, -BT_LARGE_FLOAT, 0);
    for (int i = 0; i < v.compound->getNumChildShapes(); ++i) {
        btVector3 child_low, child_high;
        v.compound->getChildShape(i)->getAabb(body * v.compound->getChildTransform(i), child_low, child_high);
        low.setMin(child_low);
        high.setMax(child_high);
    }
    for (int axis = 0; axis < 2; ++axis) {
        const btScalar below = terrain_desc_.origin[axis] - low[axis], above = high[axis] - terrain_desc_.origin[axis] - size[axis];
        if (below > 0) shift[axis] = below;
        else if (above > 0) shift[axis] = -above;
    }
    return shift;
}

// 放置位置落在建筑里时，返回抬到盒顶所需的高度。留在原处会被求解器以每步数米的速度挤出，触发状态回退。
btScalar World::rise_above_statics(Vehicle& v, btTransform body) {
    struct Deepest : btCollisionWorld::ContactResultCallback {
        btScalar depth = 0;
        btScalar addSingleResult(btManifoldPoint& contact, const btCollisionObjectWrapper*, int, int,
                                 const btCollisionObjectWrapper*, int, int) override {
            depth = btMax(depth, -contact.getDistance());
            return 0;
        }
    };
    const btTransform saved = v.body->getWorldTransform();
    btScalar risen = 0;
    // 盒可能相叠，每轮只处理一个；高度只增不减，每个盒至多处理一次。
    for (bool again = true; again;) {
        again = false;
        btVector3 low, high;
        v.compound->getAabb(body, low, high);
        for (const StaticBox& box : statics_) {
            btVector3 box_low, box_high;
            box.shape->getAabb(box.body->getWorldTransform(), box_low, box_high);
            if (!TestAabbAgainstAabb2(low, high, box_low, box_high)) continue;
            v.body->setWorldTransform(body);
            Deepest result;
            world_.contactPairTest(v.body.get(), box.body.get(), result);
            const btScalar step = box_high.z() - low.z();
            if (result.depth < kStaticDepth || step <= 0) continue;
            body.getOrigin().setZ(body.getOrigin().z() + step);
            risen += step;
            again = true;
            break;
        }
    }
    v.body->setWorldTransform(saved);
    return risen;
}

void World::place(Vehicle& v, const btTransform& prop, const btVector3& linvel, const btVector3& angvel) {
    btTransform body = prop;
    body.setOrigin(prop * btVector3(v.desc.com[0], v.desc.com[1], v.desc.com[2]));
    btVector3 shift = shift_inside(v, body);
    // 场景里的 prop 常有一部分埋在地下；带着深穿透开始会被求解器弹飞，先整体抬到地表。
    shift.setZ(burial(v, btTransform(body.getBasis(), body.getOrigin() + shift)));
    shift.setZ(shift.z() + rise_above_statics(v, btTransform(body.getBasis(), body.getOrigin() + shift)));
    body.getOrigin() += shift;
    v.body->setWorldTransform(body);
    v.body->setInterpolationWorldTransform(body);
    v.body->setLinearVelocity(limited(linvel, config_.max_linear_speed));
    v.body->setAngularVelocity(limited(angvel, config_.max_angular_speed));
    v.body->clearForces();
    v.body->updateInertiaTensor();
    v.previous = v.last_good = body;
    v.published = btTransform(prop.getBasis(), prop.getOrigin() + shift);
    v.published_rotation = same_hemisphere(prop.getRotation(), v.published_rotation);
    v.euler = unwrap_euler(prop.getBasis(), v.euler);
    v.load = 0;
}

int32_t World::seed_vehicle(vp_handle handle, const vp_seed& seed) {
    Vehicle* v = find(handle);
    if (!v) return VP_E_INVALID_HANDLE;
    btTransform prop;
    if (!to_transform(seed.pose, prop)) return VP_E_INVALID_ARG;
    const btVector3 linvel(seed.linvel[0], seed.linvel[1], seed.linvel[2]);
    const btVector3 angvel(seed.angvel[0], seed.angvel[1], seed.angvel[2]);
    if (!is_finite(linvel) || !is_finite(angvel)) return VP_E_INVALID_ARG;
    if (outside_terrain(prop.getOrigin())) return VP_E_OUTSIDE;

    // 先移出再移入，清掉旧位置残留的接触缓存与宽相位配对。
    if (v->in_world()) leave_world(*v);
    place(*v, prop, linvel, angvel);
    v->agents.clear();  // 车体跳变，旧的相对位置不能再用来求速度
    const bool overturned = (v->flags & VP_VF_OVERTURNED) != 0;
    v->flags = VP_VF_POSE_DIRTY;
    v->tip_timer = 0;
    v->since_transition = v->desc.tip_cooldown;
    v->consecutive_faults = 0;
    v->body->setFriction(v->desc.friction);
    enter_world(*v);
    // 倾覆标志在这里清除，与自行恢复一样通知调用方，使两种事件成对出现。
    if (overturned) emit(VP_EV_RECOVERED, *v, btAcos(btClamped(prop.getBasis().getColumn(2).z(), btScalar(-1), btScalar(1))) * SIMD_DEGS_PER_RAD);
    return VP_OK;
}

int32_t World::control_vehicle(vp_handle handle, const vp_control& control) {
    Vehicle* v = find(handle);
    if (!v) return VP_E_INVALID_HANDLE;
    if (!std::isfinite(control.throttle) || !std::isfinite(control.steer) || !std::isfinite(control.brake))
        return VP_E_INVALID_ARG;
    v->control.throttle = btClamped(control.throttle, -1.0f, 1.0f);
    v->control.steer = btClamped(control.steer, -1.0f, 1.0f);
    v->control.brake = btClamped(control.brake, 0.0f, 1.0f);
    if (v->control.throttle != 0 && v->in_world() && !(v->flags & VP_VF_OVERTURNED)) v->body->activate(true);
    return VP_OK;
}

void World::set_focus(const btVector3& focus) {
    focus_ = focus;
    has_focus_ = true;
}

int32_t World::step(float frame_dt) {
    const auto started = std::chrono::steady_clock::now();
    double dt = frame_dt;
    if (dt > config_.max_frame_dt) {
        dropped_time_ += dt - config_.max_frame_dt;
        dt = config_.max_frame_dt;
    }
    accumulator_ += dt;
    clock_ += dt;
    const double fixed = config_.fixed_dt;
    int32_t steps = 0;
    while (accumulator_ >= fixed && steps < config_.max_substeps) {
        substep();
        accumulator_ -= fixed;
        ++steps;
    }
    if (accumulator_ >= fixed) {
        const double keep = std::fmod(accumulator_, fixed);
        dropped_time_ += accumulator_ - keep;
        accumulator_ = keep;
    }
    publish(static_cast<btScalar>(accumulator_ / fixed));

    const std::chrono::duration<float, std::micro> elapsed = std::chrono::steady_clock::now() - started;
    step_us_last_ = elapsed.count();
    step_us_avg_ = step_us_avg_ == 0 ? step_us_last_ : step_us_avg_ + (step_us_last_ - step_us_avg_) * 0.02f;
    step_us_max_ = btMax(step_us_max_, step_us_last_);
    return steps;
}

// 用车体的真实形状检测人马。人马不进入物理世界，因此默认不影响载具的运动。
int32_t World::test_agents(vp_handle handle, const vp_agent* agents, uint32_t count) {
    Vehicle* v = find(handle);
    if (!v) return VP_E_INVALID_HANDLE;
    if (count > kMaxAgents) return VP_E_INVALID_ARG;
    for (uint32_t i = 0; i < count; ++i) {
        const vp_agent& g = agents[i];
        for (float x : {g.pos[0], g.pos[1], g.pos[2], g.fwd[0], g.fwd[1], g.half[0], g.half[1], g.half[2], g.mass})
            if (!std::isfinite(x)) return VP_E_INVALID_ARG;
        if (g.half[0] <= 0 || g.half[1] <= 0 || g.half[2] <= 0 || g.mass <= 0) return VP_E_INVALID_ARG;
    }
    if (!v->in_world() || !(v->desc.collision_mask & VP_LAYER_AGENT)) {
        v->agents.clear();
        return 0;
    }

    struct Closest : btCollisionWorld::ContactResultCallback {
        const btCollisionObject* vehicle;
        btScalar distance = BT_LARGE_FLOAT;
        btVector3 normal{0, 0, 0};  // 由载具指向人马
        btVector3 point{0, 0, 0};
        btScalar addSingleResult(btManifoldPoint& contact, const btCollisionObjectWrapper* a, int, int,
                                 const btCollisionObjectWrapper*, int, int) override {
            if (contact.getDistance() >= distance) return 0;
            const bool first = a->getCollisionObject() == vehicle;
            distance = contact.getDistance();
            normal = first ? -contact.m_normalWorldOnB : contact.m_normalWorldOnB;
            point = first ? contact.getPositionWorldOnA() : contact.getPositionWorldOnB();
            return 0;
        }
    };

    // 引擎里看到的是插值后的位置和朝向，刚体在它之前不到一个物理步。检测在刚体处进行，人马按相对位置搬过去。
    const btVector3 com(v->desc.com[0], v->desc.com[1], v->desc.com[2]);
    const btTransform simulated = v->body->getWorldTransform() * btTransform(btQuaternion::getIdentity(), -com);
    const btTransform shift = simulated * v->published.inverse();
    int32_t hits = 0;
    for (uint32_t i = 0; i < count; ++i) {
        const vp_agent& g = agents[i];
        const btVector3 feet(g.pos[0], g.pos[1], g.pos[2]);
        const btVector3 local = v->published.invXform(feet);
        AgentTrack& track = v->agents[g.id];
        const double elapsed = clock_ - track.time;
        if (track.time > 0 && elapsed <= 0) continue;  // 暂停中
        const bool known = track.time > 0 && elapsed < kAgentMemory;
        const btVector3 velocity = known ? (local - track.local) / btScalar(elapsed) : btVector3(0, 0, 0);
        const bool was_touching = known && track.touching;
        track.local = local;
        track.time = clock_;

        btBoxShape shape(btVector3(g.half[0], g.half[1], g.half[2]));
        btCollisionObject proxy;
        proxy.setCollisionShape(&shape);
        proxy.setWorldTransform(shift * btTransform(btQuaternion(btVector3(0, 0, 1), btAtan2(-g.fwd[0], g.fwd[1])),
                                                    feet + btVector3(0, 0, g.half[2])));
        Closest closest;
        closest.vehicle = v->body.get();
        closest.m_closestDistanceThreshold = kAgentMargin;
        world_.contactPairTest(v->body.get(), &proxy, closest);
        track.touching = closest.distance <= kAgentMargin;
        if (!track.touching || was_touching || !known) continue;

        const btScalar approach = -(v->published.getBasis() * velocity).dot(closest.normal);
        // 超过限速的相对速度来自脚本的瞬移，不是撞击。
        if (approach < kImpactSpeed || approach > config_.max_linear_speed) continue;
        if (clock_ - track.last_hit < config_.collision_cooldown) continue;
        track.last_hit = clock_;

        const btVector3 arm = closest.point - v->body->getWorldTransform().getOrigin();
        const btVector3 surface = v->body->getLinearVelocity() + v->body->getAngularVelocity().cross(arm);
        const btScalar impulse = approach * v->desc.mass * g.mass / (v->desc.mass + g.mass);
        vp_event event{};
        event.type = VP_EV_COLLISION;
        event.tick = tick_;
        event.a = v->handle;
        event.b = static_cast<uint32_t>(g.id);
        event.layer_b = VP_LAYER_AGENT;
        store(shift.invXform(closest.point), event.point);
        store(-closest.normal, event.normal);
        event.impulse = impulse;
        event.rel_speed = approach;
        event.value = btClamped(surface.dot(closest.normal), btScalar(0), approach);
        events_.push(event);
        ++hits;

        if (v->desc.response_mask & VP_LAYER_AGENT) {
            // 只取水平分量并作用在质心：撞人马让车减速，不会把车掀翻。
            v->body->activate(true);
            v->body->applyCentralImpulse(btVector3(-closest.normal.x(), -closest.normal.y(), 0) * impulse);
        }
    }
    for (auto it = v->agents.begin(); it != v->agents.end();)
        it = clock_ - it->second.time > kAgentMemory ? v->agents.erase(it) : std::next(it);
    return hits;
}

void World::substep() {
    ++tick_;
    for (Slot& slot : slots_) {
        Vehicle* v = slot.vehicle.get();
        if (!v || !v->in_world()) continue;
        v->previous = v->body->getWorldTransform();
        v->pre_linvel = v->body->getLinearVelocity();
        v->pre_angvel = v->body->getAngularVelocity();
        if (v->body->isActive()) drive(*v);
    }

    // maxSubSteps = 0 使 Bullet 恰好推进一步，时间累加完全由 World::step 负责。
    world_.stepSimulation(config_.fixed_dt, 0);

    for (Slot& slot : slots_)
        if (slot.vehicle && slot.vehicle->in_world()) check_integrity(*slot.vehicle);
    scan_contacts();
    for (Slot& slot : slots_)
        if (slot.vehicle && slot.vehicle->in_world()) update_tilt(*slot.vehicle);
    if (tick_ % kFreezeInterval == 0) update_freeze();
}

// 在接地平面内施加纵向力、侧向抓地力与转向力矩。所有力按轮下载荷缩放，
// 离地或只有单侧着地时自然减弱。
void World::drive(Vehicle& v) {
    if ((v.flags & VP_VF_OVERTURNED) || !(v.flags & VP_VF_GROUNDED)) return;
    const vp_vehicle_desc& d = v.desc;
    const btScalar dt = config_.fixed_dt;
    const btMatrix3x3& basis = v.body->getWorldTransform().getBasis();
    const btVector3 n = v.ground_normal;
    btVector3 fwd = basis.getColumn(1) * btScalar(d.heading);
    fwd -= n * fwd.dot(n);
    if (fwd.length2() < btScalar(0.01)) return;
    fwd.normalize();
    const btVector3 side = fwd.cross(n);
    const btVector3 gravity = world_.getGravity();
    const btVector3 velocity = v.body->getLinearVelocity();
    const btScalar vf = velocity.dot(fwd), vs = velocity.dot(side);
    const btScalar throttle = v.control.throttle;

    btScalar along = 0;
    if (v.control.brake > 0) {
        along = toward_zero(vf + gravity.dot(fwd) * dt, dt, d.brake_decel * v.control.brake);
    } else if (throttle > 0) {
        along = vf < 0 ? d.brake_decel * throttle : d.engine_accel * throttle * btMax(btScalar(0), 1 - vf / d.max_speed);
    } else if (throttle < 0) {
        along = vf > 0 ? d.brake_decel * throttle
                       : d.engine_accel * throttle * btMax(btScalar(0), 1 + vf / d.max_reverse_speed);
    } else {
        // 松开油门：以滚动阻力减速；重力使车加速时由挽马顶住，因此坡上不会溜车。
        const btScalar slope = gravity.dot(fwd);
        along = toward_zero(vf, dt, d.rolling_decel);
        if (vf * slope > 0 || btFabs(vf) < btScalar(0.3)) along -= slope;
        along = btClamped(along, -d.brake_decel, d.brake_decel);
    }

    const btScalar load = btMin(v.load, btScalar(1));
    const btScalar scale = d.mass * load;
    v.body->applyCentralForce(fwd * (along * scale));
    if (btFabs(vs) > d.trip_speed) {
        // 被撞得横向滑行时轮子卡住地面：很大的侧向力作用在接地点，形成侧翻力矩（绊倒侧翻）。
        const btScalar across = toward_zero(vs, dt * 2, d.trip_grip);
        v.body->applyForce(side * (across * scale), v.ground_point - v.body->getWorldTransform().getOrigin());
    } else {
        const btScalar across = toward_zero(vs + gravity.dot(side) * dt, dt * 2, d.lateral_grip);
        v.body->applyForce(side * (across * scale), basis.getColumn(2) * (-d.grip_height * v.com_height));
    }

    // 转向角速度同时受转弯半径与侧向抓地限制，高速满舵表现为转向不足而不是侧滑。
    const btScalar grip_rate = btScalar(0.85) * d.lateral_grip / btMax(btFabs(vf), btScalar(0.1));
    const btScalar max_rate = btMin(btScalar(d.max_yaw_rate), grip_rate);
    const btScalar target = -v.control.steer * btClamped(vf / d.turn_radius, -max_rate, max_rate);
    const btScalar limit = d.max_yaw_rate / d.yaw_response;
    const btScalar yaw = btClamped((target - v.body->getAngularVelocity().dot(n)) / d.yaw_response, -limit, limit);
    const btVector3 local = basis.transpose() * (n * (yaw * load));
    v.body->applyTorque(basis * (local * v.inertia));
}

// 状态回退：位置和朝向或速度非有限、单物理步位移超过限速允许的范围、或陷入地形以下时，
// 回到最近一个合格位置和朝向并清零速度。
void World::check_integrity(Vehicle& v) {
    btRigidBody& body = *v.body;
    const btTransform now = body.getWorldTransform();
    bool ok = is_finite(now) && is_finite(body.getLinearVelocity()) && is_finite(body.getAngularVelocity());
    if (ok) {
        const btScalar allowed = config_.max_linear_speed * config_.fixed_dt + config_.jump_margin;
        ok = now.getOrigin().distance2(v.last_good.getOrigin()) <= allowed * allowed;
    }
    btScalar ground = 0;
    const bool buried = ok && terrain_height(now.getOrigin(), ground) && now.getOrigin().z() < ground - kBurialDepth;
    if (ok && !buried) {
        v.last_good = now;
        body.setLinearVelocity(limited(body.getLinearVelocity(), config_.max_linear_speed));
        body.setAngularVelocity(limited(body.getAngularVelocity(), config_.max_angular_speed));
        return;
    }

    ++faults_;
    v.consecutive_faults = tick_ - v.last_fault_tick > 120 ? 1 : v.consecutive_faults + 1;
    v.last_fault_tick = tick_;
    btTransform restored = v.last_good;
    if (buried) restored.getOrigin().setZ(ground + v.com_height + btScalar(0.05));

    // 非有限的变换会污染宽相位包围盒，重建配对后再放回。
    leave_world(v);
    body.setWorldTransform(restored);
    body.setInterpolationWorldTransform(restored);
    body.setLinearVelocity(btVector3(0, 0, 0));
    body.setAngularVelocity(btVector3(0, 0, 0));
    body.setInterpolationLinearVelocity(btVector3(0, 0, 0));
    body.setInterpolationAngularVelocity(btVector3(0, 0, 0));
    body.clearForces();
    body.updateInertiaTensor();
    v.last_good = v.previous = restored;
    v.pre_linvel = v.pre_angvel = btVector3(0, 0, 0);
    if (v.consecutive_faults >= config_.fault_limit) v.flags |= VP_VF_DISABLED;
    else enter_world(v);
    emit(VP_EV_FAULT, v, static_cast<float>(v.consecutive_faults));
}

void World::record_impact(const vp_event& contact, bool responds) {
    const uint64_t key = pair_key(contact.a, contact.b, contact.layer_b);
    for (Impact& impact : impacts_) {
        if (pair_key(impact.event.a, impact.event.b, impact.event.layer_b) != key) continue;
        impact.event.impulse += contact.impulse;
        impact.event.rel_speed = btMax(impact.event.rel_speed, contact.rel_speed);
        return;
    }
    if (contact.rel_speed < kImpactSpeed) return;
    const auto cooldown = static_cast<uint32_t>(config_.collision_cooldown / config_.fixed_dt);
    const auto last = last_collision_.find(key);
    if (last != last_collision_.end() && tick_ - last->second < cooldown) return;
    impacts_.push_back({contact, tick_ + kImpactWindow - 1, responds});
}

void World::flush_impacts() {
    for (auto it = impacts_.begin(); it != impacts_.end();) {
        if (tick_ < it->until) {
            ++it;
            continue;
        }
        if (!it->responds || it->event.impulse >= config_.collision_min_impulse) {
            it->event.tick = tick_;
            last_collision_[pair_key(it->event.a, it->event.b, it->event.layer_b)] = tick_;
            events_.push(it->event);
        }
        it = impacts_.erase(it);
    }
}

// 求解完成后扫描接触流形：汇总轮下载荷与接地法线，并把撞击交给累计窗口。
void World::scan_contacts() {
    struct Ground {
        btVector3 normal{0, 0, 0};
        btVector3 point{0, 0, 0};
        btScalar impulse = 0;
    };
    std::vector<Ground> grounds(slots_.size());

    for (int i = 0; i < dispatcher_.getNumManifolds(); ++i) {
        const btPersistentManifold* manifold = dispatcher_.getManifoldByIndexInternal(i);
        const btCollisionObject* first = manifold->getBody0();
        const btCollisionObject* second = manifold->getBody1();
        btScalar sign = 1;
        if (!handle_of(first)) {
            btSwap(first, second);
            sign = -1;
        }
        Vehicle* a = find(handle_of(first));
        Vehicle* b = find(handle_of(second));
        if (!a || !a->in_world() || (b && !b->in_world())) continue;

        btScalar impulse = 0, approach = 0, deepest = BT_LARGE_FLOAT;
        btVector3 normal(0, 0, 0), weighted(0, 0, 0), point(0, 0, 0);
        for (int c = 0; c < manifold->getNumContacts(); ++c) {
            const btManifoldPoint& contact = manifold->getContactPoint(c);
            if (contact.getDistance() > btScalar(0.02)) continue;
            const btVector3 n = contact.m_normalWorldOnB * sign;
            const btVector3 at = contact.getPositionWorldOnA();
            const btScalar applied = contact.getAppliedImpulse();
            impulse += applied;
            normal += n * (applied + SIMD_EPSILON);
            weighted += at * applied;
            btVector3 relative = a->pre_linvel + a->pre_angvel.cross(at - a->previous.getOrigin());
            if (b) relative -= b->pre_linvel + b->pre_angvel.cross(at - b->previous.getOrigin());
            approach = btMax(approach, -relative.dot(n));
            if (contact.getDistance() < deepest) {
                deepest = contact.getDistance();
                point = at;
            }
        }
        if (deepest == BT_LARGE_FLOAT || normal.fuzzyZero()) continue;
        normal.normalize();

        if (!b && normal.z() > kGroundNormalZ) {
            Ground& ground = grounds[a->handle & 0xFFFFu];
            ground.normal += normal * impulse;
            ground.point += weighted;
            ground.impulse += impulse;
        }

        vp_event contact{};
        contact.type = VP_EV_COLLISION;
        contact.a = a->handle;
        contact.b = b ? b->handle : 0;
        contact.layer_b = layer_of(second);
        store(point, contact.point);
        store(normal, contact.normal);
        contact.impulse = impulse;
        contact.rel_speed = approach;
        record_impact(contact, dispatcher_.needsResponse(first, second));
    }
    flush_impacts();

    const btScalar blend = btScalar(0.2);
    for (size_t i = 0; i < slots_.size(); ++i) {
        Vehicle* v = slots_[i].vehicle.get();
        if (!v || !v->in_world() || !v->body->isActive()) continue;
        const Ground& ground = grounds[i];
        const btScalar weight = v->desc.mass * config_.gravity * config_.fixed_dt;
        const btScalar load = weight > 0 ? btMin(btScalar(3), ground.impulse / weight) : btScalar(0);
        v->load += (load - v->load) * blend;
        if (ground.impulse > 0) {
            v->ground_normal = ground.normal.normalized();
            v->ground_point = ground.point / ground.impulse;
        }
        if (v->load > btScalar(0.05)) v->flags |= VP_VF_GROUNDED;
        else v->flags &= ~static_cast<uint32_t>(VP_VF_GROUNDED);
    }
}

// 倾覆状态机：进入与退出用不同角度（滞回），越过阈值需持续 tip_dwell，
// 两次切换至少间隔 tip_cooldown。
void World::update_tilt(Vehicle& v) {
    const vp_vehicle_desc& d = v.desc;
    const btScalar up = v.body->getWorldTransform().getBasis().getColumn(2).z();
    const btScalar tilt = btAcos(up) * SIMD_DEGS_PER_RAD;
    if (tilt > d.invert_angle) v.flags |= VP_VF_INVERTED;
    else v.flags &= ~static_cast<uint32_t>(VP_VF_INVERTED);

    const bool overturned = (v.flags & VP_VF_OVERTURNED) != 0;
    const bool crossing = overturned ? tilt < d.recover_angle : tilt > d.tip_angle;
    v.since_transition += config_.fixed_dt;
    v.tip_timer = crossing ? v.tip_timer + config_.fixed_dt : 0;
    if (!crossing || v.tip_timer < d.tip_dwell || v.since_transition < d.tip_cooldown) return;

    v.flags ^= VP_VF_OVERTURNED;
    v.tip_timer = 0;
    v.since_transition = 0;
    v.body->setFriction(overturned ? d.friction : d.friction_tipped);
    emit(overturned ? VP_EV_RECOVERED : VP_EV_OVERTURNED, v, tilt);
}

void World::update_freeze() {
    if (!has_focus_) return;
    for (Slot& slot : slots_) {
        Vehicle* v = slot.vehicle.get();
        if (!v || (v->flags & VP_VF_DISABLED)) continue;
        const btScalar distance = v->body->getWorldTransform().getOrigin().distance(focus_);
        if (!(v->flags & VP_VF_FROZEN) && distance > config_.freeze_radius) {
            v->previous = v->body->getWorldTransform();
            v->body->setLinearVelocity(btVector3(0, 0, 0));
            v->body->setAngularVelocity(btVector3(0, 0, 0));
            leave_world(*v);
            v->flags |= VP_VF_FROZEN;
            emit(VP_EV_FROZEN, *v, distance);
        } else if ((v->flags & VP_VF_FROZEN) && distance < config_.thaw_radius) {
            v->flags &= ~static_cast<uint32_t>(VP_VF_FROZEN);
            enter_world(*v);
            emit(VP_EV_THAWED, *v, distance);
        }
    }
}

void World::emit(int type, const Vehicle& v, float value) {
    vp_event event{};
    event.type = type;
    event.tick = tick_;
    event.a = v.handle;
    store(v.body->getWorldTransform().getOrigin(), event.point);
    event.value = value;
    events_.push(event);
}

void World::publish(btScalar alpha) {
    for (Slot& slot : slots_) {
        Vehicle* v = slot.vehicle.get();
        if (!v) continue;
        const bool sleeping = v->in_world() && !v->body->isActive();
        if (sleeping) v->flags |= VP_VF_SLEEPING;
        else v->flags &= ~static_cast<uint32_t>(VP_VF_SLEEPING);

        btTransform prop = interpolate(v->previous, v->body->getWorldTransform(), alpha);
        prop.setOrigin(prop * -btVector3(v->desc.com[0], v->desc.com[1], v->desc.com[2]));
        v->published = prop;
        v->published_rotation = same_hemisphere(prop.getRotation(), v->published_rotation);
        v->euler = unwrap_euler(prop.getBasis(), v->euler);

        const btScalar moved = prop.getOrigin().distance2(v->delivered.getOrigin());
        const btScalar turned = prop.getBasis().getColumn(1).distance2(v->delivered.getBasis().getColumn(1)) +
                                prop.getBasis().getColumn(2).distance2(v->delivered.getBasis().getColumn(2));
        if (moved > btScalar(1.0e-8) || turned > btScalar(1.0e-8)) v->flags |= VP_VF_POSE_DIRTY;
    }
}

int32_t World::read_vehicle(vp_handle handle, vp_vehicle_state& out) {
    Vehicle* v = find(handle);
    if (!v) return VP_E_INVALID_HANDLE;
    out.flags = v->flags;
    out.pose = to_pose(v->published);
    for (int i = 0; i < 4; ++i) out.quat[i] = v->published_rotation[i];
    store(v->euler, out.euler_deg);
    store(v->body->getLinearVelocity(), out.linvel);
    store(v->body->getAngularVelocity(), out.angvel);
    const btMatrix3x3& basis = v->body->getWorldTransform().getBasis();
    out.forward_speed = v->body->getLinearVelocity().dot(basis.getColumn(1)) * v->desc.heading;
    out.tilt_deg = btAcos(basis.getColumn(2).z()) * SIMD_DEGS_PER_RAD;
    v->delivered = v->published;
    v->flags &= ~static_cast<uint32_t>(VP_VF_POSE_DIRTY);
    return VP_OK;
}

void World::stats(vp_stats& out) const {
    out = vp_stats{};
    out.struct_size = sizeof(out);
    out.vehicles = vehicle_count_;
    out.bodies = static_cast<uint32_t>(world_.getNumCollisionObjects());
    out.statics = static_cast<uint32_t>(statics_.size());
    for (const Slot& slot : slots_)
        if (slot.vehicle && slot.vehicle->in_world() && slot.vehicle->body->isActive()) ++out.active;
    out.manifolds = static_cast<uint32_t>(dispatcher_.getNumManifolds());
    out.events_queued = events_.size();
    out.events_high_water = events_.high_water();
    out.events_dropped = events_.dropped();
    out.events_capacity = EventQueue::kCapacity;
    out.tick = tick_;
    out.faults = faults_;
    out.dropped_time = static_cast<float>(dropped_time_);
    out.step_us_last = step_us_last_;
    out.step_us_avg = step_us_avg_;
    out.step_us_max = step_us_max_;
}

}  // namespace vphys
