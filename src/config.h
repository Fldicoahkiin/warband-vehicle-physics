#pragma once
#include <string>

#include "vphys.h"

namespace vphys {

vp_config default_config();
vp_vehicle_desc default_vehicle_desc();

// 失败时返回错误码，并把带行号的原因写入 error。
int32_t load_config(const char* path, vp_config& config, std::string& error);
int32_t load_vehicle_desc(const char* path, const char* name, vp_vehicle_desc& desc, std::string& error);

// 取值范围检查；通过时返回 nullptr，否则返回第一个不合法的字段名。
const char* invalid_field(const vp_config& config);
const char* invalid_field(const vp_vehicle_desc& desc);

}  // namespace vphys
