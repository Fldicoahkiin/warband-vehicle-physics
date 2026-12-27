#pragma once
#include "LinearMath/btTransform.h"
#include "vphys.h"

namespace vphys {

bool is_finite(const btVector3& v);
bool is_finite(const btTransform& t);

// 基向量必须有限、单位长度误差在 2% 内、两两近似正交且为右手系；通过时输出重新正交化的变换。
bool to_transform(const vp_pose& pose, btTransform& out);
vp_pose to_pose(const btTransform& t);
void store(const btVector3& v, float out[3]);

// 让 q 与 reference 的点积为正，插值走最短的弧。q 与 -q 表示同一朝向，但在两者之间插值会绕远路。
btQuaternion same_hemisphere(const btQuaternion& q, const btQuaternion& reference);

// 位置线性插值，朝向沿最短弧插值。
btTransform interpolate(const btTransform& from, const btTransform& to, btScalar alpha);

// 把旋转矩阵分解为 Z-X-Y 欧拉角（度），并选取离 previous 最近的等价解，
// 使结果逐帧连续：既消除 +-180 回绕，也消除俯仰越过 +-90 时另两轴的 180 度跳变。
btVector3 unwrap_euler(const btMatrix3x3& basis, const btVector3& previous);

}  // namespace vphys
