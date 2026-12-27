#include "config.h"

#include <cmath>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <vector>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif

namespace vphys {
namespace {

enum class Kind { Float, Int, Vec3 };

struct Field {
    const char* key;
    Kind kind;
    size_t offset;
};

#define F(type, name) {#name, Kind::Float, offsetof(type, name)}
#define I(type, name) {#name, Kind::Int, offsetof(type, name)}
#define V(type, name) {#name, Kind::Vec3, offsetof(type, name)}

const Field kConfigFields[] = {
    F(vp_config, fixed_dt), I(vp_config, max_substeps), F(vp_config, max_frame_dt), F(vp_config, gravity),
    I(vp_config, solver_iterations), F(vp_config, erp), F(vp_config, erp2), I(vp_config, split_impulse),
    F(vp_config, split_threshold), F(vp_config, max_linear_speed), F(vp_config, max_angular_speed),
    F(vp_config, jump_margin), I(vp_config, fault_limit), F(vp_config, sleep_linear), F(vp_config, sleep_angular),
    F(vp_config, sleep_time), F(vp_config, freeze_radius), F(vp_config, thaw_radius),
    F(vp_config, collision_min_impulse), F(vp_config, collision_cooldown), I(vp_config, terrain_collision),
    I(vp_config, max_vehicles), I(vp_config, max_statics),
};

const Field kVehicleFields[] = {
    F(vp_vehicle_desc, mass), V(vp_vehicle_desc, com), V(vp_vehicle_desc, inertia), I(vp_vehicle_desc, heading),
    F(vp_vehicle_desc, friction),
    F(vp_vehicle_desc, friction_tipped), F(vp_vehicle_desc, restitution), F(vp_vehicle_desc, linear_damping),
    F(vp_vehicle_desc, angular_damping), F(vp_vehicle_desc, engine_accel), F(vp_vehicle_desc, max_speed),
    F(vp_vehicle_desc, max_reverse_speed), F(vp_vehicle_desc, brake_decel), F(vp_vehicle_desc, rolling_decel),
    F(vp_vehicle_desc, lateral_grip), F(vp_vehicle_desc, grip_height),
    F(vp_vehicle_desc, trip_speed), F(vp_vehicle_desc, trip_grip), F(vp_vehicle_desc, turn_radius),
    F(vp_vehicle_desc, max_yaw_rate), F(vp_vehicle_desc, yaw_response), F(vp_vehicle_desc, tip_angle),
    F(vp_vehicle_desc, recover_angle), F(vp_vehicle_desc, invert_angle), F(vp_vehicle_desc, tip_dwell),
    F(vp_vehicle_desc, tip_cooldown), I(vp_vehicle_desc, collision_group), I(vp_vehicle_desc, collision_mask),
    I(vp_vehicle_desc, response_mask),
};

#undef F
#undef I
#undef V

struct FileCloser {
    void operator()(FILE* f) const { std::fclose(f); }
};
using File = std::unique_ptr<FILE, FileCloser>;

File open_utf8(const char* path) {
#ifdef _WIN32
    const int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, nullptr, 0);
    if (n <= 0) return nullptr;
    std::wstring wide(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, path, -1, &wide[0], n);
    FILE* f = nullptr;
    return File(_wfopen_s(&f, wide.c_str(), L"rb") == 0 ? f : nullptr);
#else
    return File(std::fopen(path, "rb"));
#endif
}

std::string trim(const std::string& s) {
    const char* ws = " \t\r\n";
    const size_t b = s.find_first_not_of(ws);
    return b == std::string::npos ? std::string() : s.substr(b, s.find_last_not_of(ws) - b + 1);
}

bool parse_float(const std::string& text, float& out) {
    char* end = nullptr;
    const float v = std::strtof(text.c_str(), &end);
    if (text.empty() || *end != '\0' || !std::isfinite(v)) return false;
    out = v;
    return true;
}

bool parse_int(const std::string& text, int32_t& out) {
    char* end = nullptr;
    const long v = std::strtol(text.c_str(), &end, 0);
    if (text.empty() || *end != '\0' || v < INT32_MIN || v > INT32_MAX) return false;
    out = static_cast<int32_t>(v);
    return true;
}

std::vector<std::string> split(const std::string& text) {
    std::vector<std::string> parts;
    size_t start = 0;
    for (;;) {
        const size_t comma = text.find(',', start);
        parts.push_back(trim(text.substr(start, comma == std::string::npos ? comma : comma - start)));
        if (comma == std::string::npos) return parts;
        start = comma + 1;
    }
}

bool parse_floats(const std::vector<std::string>& parts, size_t first, size_t count, float* out) {
    if (parts.size() != first + count) return false;
    for (size_t i = 0; i < count; ++i)
        if (!parse_float(parts[first + i], out[i])) return false;
    return true;
}

template <size_t N>
bool set_field(const Field (&fields)[N], void* object, const std::string& key, const std::string& value, bool& known) {
    for (const Field& field : fields) {
        if (key != field.key) continue;
        known = true;
        char* target = static_cast<char*>(object) + field.offset;
        switch (field.kind) {
            case Kind::Float: return parse_float(value, *reinterpret_cast<float*>(target));
            case Kind::Int: return parse_int(value, *reinterpret_cast<int32_t*>(target));
            case Kind::Vec3: return parse_floats(split(value), 0, 3, reinterpret_cast<float*>(target));
        }
    }
    known = false;
    return false;
}

// shape = box, cx, cy, cz, hx, hy, hz [, rx, ry, rz]
// shape = sphere, cx, cy, cz, r
bool parse_shape(const std::string& value, vp_shape& shape) {
    const std::vector<std::string> parts = split(value);
    shape = vp_shape{};
    float v[9] = {};
    if (parts[0] == "box" && (parse_floats(parts, 1, 6, v) || parse_floats(parts, 1, 9, v))) {
        shape.type = VP_SHAPE_BOX;
        std::memcpy(shape.size, v + 3, sizeof(shape.size));
        std::memcpy(shape.rotation, v + 6, sizeof(shape.rotation));
    } else if (parts[0] == "sphere" && parse_floats(parts, 1, 4, v)) {
        shape.type = VP_SHAPE_SPHERE;
        shape.size[0] = v[3];
    } else {
        return false;
    }
    std::memcpy(shape.center, v, sizeof(shape.center));
    return true;
}

// 对 section 中的每个键调用 apply(key, value, known)。
template <typename Apply>
int32_t read_section(const char* path, const std::string& section, std::string& error, Apply apply) {
    const File file = open_utf8(path);
    if (!file) {
        error = std::string("cannot open ") + path;
        return VP_E_FILE;
    }
    char buffer[512];
    std::string current;
    bool found = false;
    for (int line = 1; std::fgets(buffer, sizeof(buffer), file.get()); ++line) {
        const auto fail = [&](const std::string& why) {
            error = std::string(path) + ":" + std::to_string(line) + ": " + why;
            return static_cast<int32_t>(VP_E_PARSE);
        };
        std::string text(buffer);
        if (line == 1 && text.compare(0, 3, "\xEF\xBB\xBF") == 0) text.erase(0, 3);
        text = trim(text.substr(0, text.find_first_of(";#")));
        if (text.empty()) continue;
        if (text.front() == '[') {
            if (text.back() != ']') return fail("unterminated section header");
            current = trim(text.substr(1, text.size() - 2));
            found = found || current == section;
            continue;
        }
        if (current != section) continue;
        const size_t eq = text.find('=');
        if (eq == std::string::npos) return fail("expected key = value");
        const std::string key = trim(text.substr(0, eq));
        bool known = false;
        if (!apply(key, trim(text.substr(eq + 1)), known))
            return fail((known ? "bad value for '" : "unknown key '") + key + "'");
    }
    if (!found) {
        error = std::string(path) + ": section [" + section + "] not found";
        return VP_E_PARSE;
    }
    return VP_OK;
}

bool in(float v, float lo, float hi) { return std::isfinite(v) && v >= lo && v <= hi; }
bool in(int32_t v, int32_t lo, int32_t hi) { return v >= lo && v <= hi; }

}  // namespace

vp_config default_config() {
    vp_config c{};
    c.struct_size = sizeof(c);
    c.fixed_dt = 1.0f / 120.0f;
    c.max_substeps = 8;
    c.max_frame_dt = 1.0f / 15.0f;
    c.gravity = 9.81f;
    c.solver_iterations = 20;
    c.erp = 0.2f;
    c.erp2 = 0.2f;
    c.split_impulse = 1;
    c.split_threshold = -0.02f;
    c.max_linear_speed = 40.0f;
    c.max_angular_speed = 12.0f;
    c.jump_margin = 0.25f;
    c.fault_limit = 3;
    c.sleep_linear = 0.15f;
    c.sleep_angular = 0.15f;
    c.sleep_time = 1.0f;
    c.freeze_radius = 120.0f;
    c.thaw_radius = 100.0f;
    c.collision_min_impulse = 400.0f;
    c.collision_cooldown = 0.3f;
    c.terrain_collision = 1;
    c.max_vehicles = 64;
    c.max_statics = 4096;
    return c;
}

vp_vehicle_desc default_vehicle_desc() {
    vp_vehicle_desc d{};
    d.struct_size = sizeof(d);
    d.mass = 600.0f;
    d.com[2] = 0.75f;
    d.shape_count = 5;
    d.shapes[0] = {VP_SHAPE_BOX, {0.0f, 0.0f, 1.0f}, {0.75f, 1.4f, 0.4f}, {}};
    const float x = 0.7f, y = 1.0f, r = 0.45f;
    d.shapes[1] = {VP_SHAPE_SPHERE, {-x, y, r}, {r, 0.0f, 0.0f}, {}};
    d.shapes[2] = {VP_SHAPE_SPHERE, {x, y, r}, {r, 0.0f, 0.0f}, {}};
    d.shapes[3] = {VP_SHAPE_SPHERE, {-x, -y, r}, {r, 0.0f, 0.0f}, {}};
    d.shapes[4] = {VP_SHAPE_SPHERE, {x, -y, r}, {r, 0.0f, 0.0f}, {}};
    d.heading = 1;
    d.friction = 0.05f;
    d.friction_tipped = 0.8f;
    d.restitution = 0.1f;
    d.linear_damping = 0.02f;
    d.angular_damping = 0.15f;
    d.engine_accel = 4.0f;
    d.max_speed = 12.0f;
    d.max_reverse_speed = 3.0f;
    d.brake_decel = 6.0f;
    d.rolling_decel = 0.6f;
    d.lateral_grip = 7.0f;
    d.grip_height = 0.35f;
    d.trip_speed = 2.0f;
    d.trip_grip = 60.0f;
    d.turn_radius = 5.0f;
    d.max_yaw_rate = 1.2f;
    d.yaw_response = 0.15f;
    d.tip_angle = 65.0f;
    d.recover_angle = 40.0f;
    d.invert_angle = 135.0f;
    d.tip_dwell = 0.35f;
    d.tip_cooldown = 1.0f;
    d.collision_group = VP_LAYER_VEHICLE;
    d.collision_mask = VP_LAYER_TERRAIN | VP_LAYER_STATIC | VP_LAYER_VEHICLE | VP_LAYER_AGENT;
    d.response_mask = VP_LAYER_TERRAIN | VP_LAYER_STATIC | VP_LAYER_VEHICLE;
    return d;
}

int32_t load_config(const char* path, vp_config& config, std::string& error) {
    vp_config parsed = config;
    const int32_t result = read_section(path, "world", error, [&](const std::string& key, const std::string& value, bool& known) {
        return set_field(kConfigFields, &parsed, key, value, known);
    });
    if (result != VP_OK) return result;
    if (const char* field = invalid_field(parsed)) {
        error = std::string(path) + ": [world] " + field + " is out of range";
        return VP_E_PARSE;
    }
    config = parsed;
    return VP_OK;
}

int32_t load_vehicle_desc(const char* path, const char* name, vp_vehicle_desc& desc, std::string& error) {
    const std::string section = std::string("vehicle.") + name;
    vp_vehicle_desc parsed = desc;
    // 节内出现的第一个 shape 替换默认形状表。
    int32_t shapes = 0;
    const int32_t result = read_section(path, section, error, [&](const std::string& key, const std::string& value, bool& known) {
        if (key != "shape") return set_field(kVehicleFields, &parsed, key, value, known);
        known = true;
        if (shapes == VP_MAX_SHAPES || !parse_shape(value, parsed.shapes[shapes])) return false;
        parsed.shape_count = ++shapes;
        return true;
    });
    if (result != VP_OK) return result;
    if (const char* field = invalid_field(parsed)) {
        error = std::string(path) + ": [" + section + "] " + field + " is out of range";
        return VP_E_PARSE;
    }
    desc = parsed;
    return VP_OK;
}

#define CHECK(field, lo, hi) \
    if (!in(v.field, lo, hi)) return #field

const char* invalid_field(const vp_config& v) {
    CHECK(fixed_dt, 1.0f / 480.0f, 1.0f / 30.0f);
    CHECK(max_substeps, 1, 64);
    CHECK(max_frame_dt, v.fixed_dt, 0.5f);
    CHECK(gravity, 0.0f, 50.0f);
    CHECK(solver_iterations, 1, 200);
    CHECK(erp, 0.0f, 1.0f);
    CHECK(erp2, 0.0f, 1.0f);
    CHECK(split_impulse, 0, 1);
    CHECK(split_threshold, -1.0f, 0.0f);
    CHECK(max_linear_speed, 1.0f, 100.0f);
    CHECK(max_angular_speed, 0.5f, 50.0f);
    CHECK(jump_margin, 0.01f, 5.0f);
    CHECK(fault_limit, 1, 100);
    CHECK(sleep_linear, 0.0f, 5.0f);
    CHECK(sleep_angular, 0.0f, 5.0f);
    CHECK(sleep_time, 0.1f, 60.0f);
    CHECK(freeze_radius, 1.0f, 1.0e5f);
    CHECK(thaw_radius, 0.5f, v.freeze_radius * 0.99f);
    CHECK(collision_min_impulse, 0.0f, 1.0e7f);
    CHECK(collision_cooldown, 0.0f, 60.0f);
    CHECK(terrain_collision, 0, 1);
    CHECK(max_vehicles, 1, 1024);
    CHECK(max_statics, 0, 65536);
    return nullptr;
}

const char* invalid_field(const vp_vehicle_desc& v) {
    CHECK(mass, 1.0f, 1.0e5f);
    for (float c : v.com)
        if (!in(c, -20.0f, 20.0f)) return "com";
    for (float i : v.inertia)
        if (!in(i, 0.0f, 1.0e7f)) return "inertia";
    const bool derived = v.inertia[0] == 0.0f && v.inertia[1] == 0.0f && v.inertia[2] == 0.0f;
    if (!derived && (v.inertia[0] <= 0.0f || v.inertia[1] <= 0.0f || v.inertia[2] <= 0.0f)) return "inertia";
    CHECK(shape_count, 1, VP_MAX_SHAPES);
    for (int32_t s = 0; s < v.shape_count; ++s) {
        const vp_shape& shape = v.shapes[s];
        if (shape.type != VP_SHAPE_BOX && shape.type != VP_SHAPE_SPHERE) return "shape.type";
        for (float c : shape.center)
            if (!in(c, -20.0f, 20.0f)) return "shape.center";
        const int dims = shape.type == VP_SHAPE_BOX ? 3 : 1;
        for (int i = 0; i < dims; ++i)
            if (!in(shape.size[i], 0.05f, 20.0f)) return "shape.size";
        for (float r : shape.rotation)
            if (!in(r, -360.0f, 360.0f)) return "shape.rotation";
    }
    if (v.heading != 1 && v.heading != -1) return "heading";
    CHECK(friction, 0.0f, 5.0f);
    CHECK(friction_tipped, 0.0f, 5.0f);
    CHECK(restitution, 0.0f, 1.0f);
    CHECK(linear_damping, 0.0f, 1.0f);
    CHECK(angular_damping, 0.0f, 1.0f);
    CHECK(engine_accel, 0.0f, 50.0f);
    CHECK(max_speed, 0.1f, 100.0f);
    CHECK(max_reverse_speed, 0.1f, 100.0f);
    CHECK(brake_decel, 0.0f, 50.0f);
    CHECK(rolling_decel, 0.0f, 50.0f);
    CHECK(lateral_grip, 0.0f, 50.0f);
    CHECK(grip_height, 0.0f, 1.0f);
    CHECK(trip_speed, 0.1f, 100.0f);
    CHECK(trip_grip, 0.0f, 500.0f);
    CHECK(turn_radius, 0.5f, 1000.0f);
    CHECK(max_yaw_rate, 0.0f, 10.0f);
    CHECK(yaw_response, 0.02f, 10.0f);
    CHECK(tip_angle, 1.0f, 179.0f);
    CHECK(recover_angle, 0.5f, v.tip_angle - 0.5f);
    CHECK(invert_angle, v.tip_angle, 180.0f);
    CHECK(tip_dwell, 0.0f, 10.0f);
    CHECK(tip_cooldown, 0.0f, 60.0f);
    return nullptr;
}

#undef CHECK

}  // namespace vphys
