#include "pose.h"

#include <cmath>

namespace vphys {

bool is_finite(const btVector3& v) { return std::isfinite(v.x()) && std::isfinite(v.y()) && std::isfinite(v.z()); }

bool is_finite(const btTransform& t) {
    return is_finite(t.getOrigin()) && is_finite(t.getBasis()[0]) && is_finite(t.getBasis()[1]) &&
           is_finite(t.getBasis()[2]);
}

void store(const btVector3& v, float out[3]) {
    out[0] = v.x();
    out[1] = v.y();
    out[2] = v.z();
}

bool to_transform(const vp_pose& pose, btTransform& out) {
    const btVector3 origin(pose.pos[0], pose.pos[1], pose.pos[2]);
    btVector3 side(pose.side[0], pose.side[1], pose.side[2]);
    btVector3 fwd(pose.fwd[0], pose.fwd[1], pose.fwd[2]);
    const btVector3 up(pose.up[0], pose.up[1], pose.up[2]);
    if (!is_finite(origin) || !is_finite(side) || !is_finite(fwd) || !is_finite(up)) return false;
    if (origin.length() > btScalar(1.0e5)) return false;
    const btScalar tolerance = btScalar(0.02);
    const auto unit = [&](const btVector3& axis) { return btFabs(axis.length() - 1) <= tolerance; };
    if (!unit(side) || !unit(fwd) || !unit(up)) return false;
    if (btFabs(side.dot(fwd)) > tolerance || side.cross(fwd).dot(up) < 1 - 2 * tolerance) return false;

    fwd.normalize();
    side = (side - fwd * side.dot(fwd)).normalized();
    const btVector3 u = side.cross(fwd);
    out.setOrigin(origin);
    out.getBasis().setValue(side.x(), fwd.x(), u.x(), side.y(), fwd.y(), u.y(), side.z(), fwd.z(), u.z());
    return true;
}

vp_pose to_pose(const btTransform& t) {
    vp_pose pose;
    store(t.getOrigin(), pose.pos);
    store(t.getBasis().getColumn(0), pose.side);
    store(t.getBasis().getColumn(1), pose.fwd);
    store(t.getBasis().getColumn(2), pose.up);
    return pose;
}

btQuaternion same_hemisphere(const btQuaternion& q, const btQuaternion& reference) {
    return q.dot(reference) < 0 ? -q : q;
}

btTransform interpolate(const btTransform& from, const btTransform& to, btScalar alpha) {
    const btQuaternion a = from.getRotation();
    const btQuaternion b = same_hemisphere(to.getRotation(), a);
    return btTransform(a.slerp(b, alpha).normalized(), from.getOrigin().lerp(to.getOrigin(), alpha));
}

namespace {

btScalar nearest_turn(btScalar angle, btScalar previous) {
    return angle + 360 * std::round((previous - angle) / 360);
}

btVector3 nearest_turn(const btVector3& angles, const btVector3& previous) {
    return btVector3(nearest_turn(angles.x(), previous.x()), nearest_turn(angles.y(), previous.y()),
                     nearest_turn(angles.z(), previous.z()));
}

}  // namespace

btVector3 unwrap_euler(const btMatrix3x3& basis, const btVector3& previous) {
    const btVector3 side = basis.getColumn(0), fwd = basis.getColumn(1), up = basis.getColumn(2);
    const btScalar sin_pitch = btClamped(fwd.z(), btScalar(-1), btScalar(1));
    const btScalar pitch = btAsin(sin_pitch) * SIMD_DEGS_PER_RAD;
    if (btFabs(sin_pitch) > btScalar(0.99999)) {
        // 万向锁：偏航与横滚只有组合可观测，固定横滚为上一帧的值。
        const btScalar roll = previous.y();
        const btScalar combined = btAtan2(side.y(), side.x()) * SIMD_DEGS_PER_RAD;
        const btScalar yaw = sin_pitch > 0 ? combined - roll : combined + roll;
        return nearest_turn(btVector3(pitch, roll, yaw), previous);
    }
    const btScalar roll = btAtan2(-side.z(), up.z()) * SIMD_DEGS_PER_RAD;
    const btScalar yaw = btAtan2(-fwd.x(), fwd.y()) * SIMD_DEGS_PER_RAD;
    const btVector3 direct = nearest_turn(btVector3(pitch, roll, yaw), previous);
    const btVector3 flipped = nearest_turn(btVector3(180 - pitch, roll + 180, yaw + 180), previous);
    return direct.distance2(previous) <= flipped.distance2(previous) ? direct : flipped;
}

}  // namespace vphys
