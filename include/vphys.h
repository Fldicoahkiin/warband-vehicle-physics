/*
 * vphys.h - 载具刚体物理引擎的 C ABI。
 *
 * 坐标与单位（DLL、Lua、WSE2 position 三者一致，换算比 1:1）
 *   长度 米；质量 千克；时间 秒；速度 m/s；角速度 rad/s；冲量 N*s
 *   右手系：+X 右，+Y 前，+Z 上
 *   朝向以三个单位基向量传递：side(+X)、fwd(+Y)、up(+Z)，与 WSE2 position 的 s/f/u 一一对应
 *   欧拉角只作诊断输出，单位 度，顺序与 WSE2 game.rotation:rotate 一致（Z-X-Y）
 *
 * ABI 规则
 *   - 全部导出为 extern "C" + __cdecl，x86 与 x64 相同
 *   - 结构体只含 4 字节的 float / int32 / uint32，没有隐式填充，两种位数布局完全相同
 *   - 输入输出结构体的首字段 struct_size 由调用方填 sizeof，不符时返回 VP_E_STRUCT_SIZE
 *   - 对象以 uint32 句柄引用（低 16 位槽位 + 高 16 位代数），0 恒为无效句柄
 *   - 异常不会越过边界；所有失败都以负的 vp_result 返回
 *   - 世界类函数（vp_shutdown 及其后声明的全部函数）只能在调用 vp_init 的线程上调用
 */
#ifndef VPHYS_H
#define VPHYS_H

#include <stdint.h>

#if defined(_WIN32)
#  define VP_CALL __cdecl
#  if defined(VPHYS_BUILD)
#    define VP_API __declspec(dllexport)
#  else
#    define VP_API __declspec(dllimport)
#  endif
#else
#  define VP_CALL
#  define VP_API __attribute__((visibility("default")))
#endif

/* 主版本不同即不兼容；次版本只追加函数。 */
#define VP_API_VERSION_MAJOR 2u
#define VP_API_VERSION_MINOR 0u
#define VP_API_VERSION ((VP_API_VERSION_MAJOR << 16) | VP_API_VERSION_MINOR)

#define VP_MAX_SHAPES 16

#ifdef __cplusplus
extern "C" {
#endif

typedef uint32_t vp_handle;

typedef enum vp_result {
    VP_OK = 0,
    VP_E_NOT_INITIALIZED = -1,
    VP_E_ALREADY_INITIALIZED = -2,
    VP_E_API_VERSION = -3,        /* 调用方与 DLL 的主版本不同 */
    VP_E_NOT_SINGLEPLAYER = -4,   /* 任务是多人模式，或调用方没有确认为单机 */
    VP_E_NO_PLAYER = -5,          /* 没有玩家 agent */
    VP_E_INVALID_ARG = -6,        /* 空指针、NaN/Inf、越界取值 */
    VP_E_INVALID_HANDLE = -7,     /* 句柄从未分配或已释放 */
    VP_E_CAPACITY = -8,           /* 载具数或静态物体数达到上限 */
    VP_E_STRUCT_SIZE = -9,
    VP_E_WRONG_THREAD = -10,
    VP_E_FILE = -11,              /* ini 不存在或不可读 */
    VP_E_PARSE = -12,             /* ini 的节、键或值不合法 */
    VP_E_INTERNAL = -13,
    VP_E_OUTSIDE = -14            /* 放置位置在地形范围之外 */
} vp_result;

/* ---- 单机判定：调用方把引擎查询结果原样传入，未查询时必须是 UNKNOWN ---- */
typedef enum vp_mission_mode {
    VP_MODE_UNKNOWN = 0,
    VP_MODE_SINGLEPLAYER = 1,
    VP_MODE_MULTIPLAYER = 2
} vp_mission_mode;

typedef struct vp_init_params {
    uint32_t struct_size;
    uint32_t api_version;     /* 填 VP_API_VERSION */
    int32_t  mission_mode;    /* vp_mission_mode */
    int32_t  player_agent_no; /* get_player_agent_no 的返回值，< 0 视为无玩家 */
} vp_init_params;

/* ---- 世界配置，对应 vphys.ini 的 [world] 节 ---- */
typedef struct vp_config {
    uint32_t struct_size;
    float    fixed_dt;            /* s    1/120  固定物理步长 */
    int32_t  max_substeps;        /*      8      单次 vp_step 的物理步上限 */
    float    max_frame_dt;        /* s    1/15   单次 vp_step 接受的 dt 上限 */
    float    gravity;             /* m/s2 9.81 */
    int32_t  solver_iterations;   /*      20 */
    float    erp;                 /*      0.2    非 split impulse 约束的位置修正系数 */
    float    erp2;                /*      0.2    split impulse 的位置修正系数 */
    int32_t  split_impulse;       /*      1 */
    float    split_threshold;     /* m   -0.02   穿透深于此值时用 split impulse */
    float    max_linear_speed;    /* m/s  40 */
    float    max_angular_speed;   /* rad/s 12 */
    float    jump_margin;         /* m    0.25   单步最大位移：超过就回退 = 限速 * dt + 本值 */
    int32_t  fault_limit;         /*      3      连续回退达到此数后停用该载具 */
    float    sleep_linear;        /* m/s  0.15 */
    float    sleep_angular;       /* rad/s 0.15 */
    float    sleep_time;          /* s    1.0 */
    float    freeze_radius;       /* m    120    离焦点超过此距离时冻结 */
    float    thaw_radius;         /* m    100    回到此距离内时唤醒，须小于 freeze_radius */
    float    collision_min_impulse;  /* N*s 400  碰撞事件的冲量下限 */
    float    collision_cooldown;     /* s   0.30 同一对物体的碰撞事件间隔 */
    int32_t  terrain_collision;      /*     1    0 时载具穿过地形，用于对照测试 */
    int32_t  max_vehicles;           /*     64 */
    int32_t  max_statics;            /*     4096 */
} vp_config;

/* ---- 碰撞层 ---- */
typedef enum vp_layer {
    VP_LAYER_TERRAIN  = 1 << 0,
    VP_LAYER_STATIC   = 1 << 1,
    VP_LAYER_VEHICLE  = 1 << 2,
    VP_LAYER_AGENT    = 1 << 3   /* 人物与马匹，见 vp_agents_test */
} vp_layer;

typedef enum vp_shape_type { VP_SHAPE_BOX = 0, VP_SHAPE_SPHERE = 1 } vp_shape_type;

typedef struct vp_shape {
    int32_t type;      /* vp_shape_type */
    float   center[3]; /* m，相对 prop 原点 */
    float   size[3];   /* m，盒：半边长；球：size[0] 为半径 */
    float   rotation[3]; /* deg，盒绕自身中心依次绕 x、y、z 轴旋转；与 Blender 的 XYZ 欧拉角相同 */
} vp_shape;

/* ---- 载具描述，对应 vphys.ini 的 [vehicle.<名称>] 节 ---- */
typedef struct vp_vehicle_desc {
    uint32_t struct_size;
    float    mass;               /* kg   600 */
    float    com[3];             /* m    质心，相对 prop 原点 */
    float    inertia[3];         /* kg*m2 绕质心主轴；全 0 时由形状推导 */
    int32_t  shape_count;
    vp_shape shapes[VP_MAX_SHAPES];
    int32_t  heading;            /*      1    车头朝 prop 的 +Y 为 1，朝 -Y 为 -1 */

    float    friction;           /*      0.05 正立时的接触摩擦，滚动由驱动模型处理 */
    float    friction_tipped;    /*      0.8  倾覆后的接触摩擦 */
    float    restitution;        /*      0.1 */
    float    linear_damping;     /* 1/s  0.02 */
    float    angular_damping;    /* 1/s  0.15 */

    float    engine_accel;       /* m/s2 4.0  满油门加速度 */
    float    max_speed;          /* m/s  12.0 前进极速 */
    float    max_reverse_speed;  /* m/s  3.0 */
    float    brake_decel;        /* m/s2 6.0 */
    float    rolling_decel;      /* m/s2 0.6  松开油门时的滚动阻力 */
    float    lateral_grip;       /* m/s2 7.0  侧向抓地加速度上限 */
    float    grip_height;        /*      0.35 侧向力作用点：0 质心，1 地面 */
    float    trip_speed;         /* m/s  2.0  侧滑快于此值时车轮卡住地面，产生侧翻力矩 */
    float    trip_grip;          /* m/s2 60   轮子卡住地面时的侧向减速度上限，作用在接地点 */
    float    turn_radius;        /* m    5.0  满舵转弯半径 */
    float    max_yaw_rate;       /* rad/s 1.2 */
    float    yaw_response;       /* s    0.15 转向角速度的跟踪时间常数 */

    float    tip_angle;          /* deg  65   倾角超过此值开始计入倾覆 */
    float    recover_angle;      /* deg  40   倾角低于此值开始计入恢复 */
    float    invert_angle;       /* deg  135  倾角超过此值置 INVERTED 标志 */
    float    tip_dwell;          /* s    0.35 状态切换前需要持续的时间 */
    float    tip_cooldown;       /* s    1.0  两次状态切换的最小间隔 */

    uint32_t collision_group;    /* VP_LAYER_VEHICLE */
    uint32_t collision_mask;     /* 与之相交的层 */
    uint32_t response_mask;      /* 其中产生冲量的层；只在 collision_mask 里的层仅报告事件 */
} vp_vehicle_desc;

typedef struct vp_pose {
    float pos[3];
    float side[3];
    float fwd[3];
    float up[3];
} vp_pose;

/* 读取游戏里的位置的原因。游戏到 DLL 的位置和朝向写入只允许发生在这些事件点。 */
typedef enum vp_seed_reason {
    VP_SEED_REGISTER = 1,
    VP_SEED_TELEPORT = 2,
    VP_SEED_RESTART = 3,
    VP_SEED_RESET = 4,
    VP_SEED_THAW = 5
} vp_seed_reason;

typedef struct vp_seed {
    uint32_t struct_size;
    int32_t  reason;        /* vp_seed_reason */
    vp_pose  pose;          /* prop 原点处的位置和朝向；低于地形或陷在静态碰撞盒里时整体抬到其上 */
    float    linvel[3];     /* 质心线速度 */
    float    angvel[3];
} vp_seed;

typedef struct vp_control {
    uint32_t struct_size;
    float    throttle;      /* [-1, 1]，负为倒车 */
    float    steer;         /* [-1, 1]，正为右转 */
    float    brake;         /* [0, 1] */
} vp_control;

typedef enum vp_vehicle_flags {
    VP_VF_OVERTURNED = 1 << 0,  /* 倾覆，驱动输入被忽略 */
    VP_VF_INVERTED   = 1 << 1,  /* 倒扣 */
    VP_VF_GROUNDED   = 1 << 2,
    VP_VF_SLEEPING   = 1 << 3,
    VP_VF_FROZEN     = 1 << 4,  /* 远处冻结，不在物理世界中 */
    VP_VF_DISABLED   = 1 << 5,  /* 连续回退后停用，须 vp_vehicle_seed 恢复 */
    VP_VF_POSE_DIRTY = 1 << 6   /* 位置和朝向自上次读取后有变化，需要写回 prop */
} vp_vehicle_flags;

typedef struct vp_vehicle_state {
    uint32_t struct_size;
    uint32_t flags;
    vp_pose  pose;          /* 插值后的 prop 原点位置和朝向，直接写回 */
    float    quat[4];       /* x y z w，相邻两帧的符号保持一致 */
    float    euler_deg[3];  /* x 俯仰, y 横滚, z 偏航，逐帧连续，可超出 +-180 */
    float    linvel[3];
    float    angvel[3];
    float    forward_speed; /* m/s，沿车头方向 */
    float    tilt_deg;      /* 车体 +Z 与世界 +Z 的夹角 */
} vp_vehicle_state;

typedef enum vp_event_type {
    VP_EV_COLLISION = 1,    /* a 与 b；b 的含义由 layer_b 决定：载具为句柄，人马为 vp_agent.id，地形与静态物体为 0 */
    VP_EV_OVERTURNED = 2,
    VP_EV_RECOVERED = 3,    /* 自行翻正，或在倾覆状态下被 vp_vehicle_seed 重新放置；与 OVERTURNED 成对出现 */
    VP_EV_FROZEN = 4,
    VP_EV_THAWED = 5,
    VP_EV_FAULT = 6         /* 状态回退：状态无效，已放回上一个有效状态；value 为连续次数 */
} vp_event_type;

typedef struct vp_event {
    int32_t   type;
    uint32_t  tick;         /* 产生事件的物理步序号 */
    vp_handle a;
    vp_handle b;
    uint32_t  layer_b;
    float     point[3];
    float     normal[3];    /* 由 b 指向 a */
    float     impulse;      /* N*s，撞击开始后 3 个物理步内的法向冲量之和；人马：双方约化质量 * rel_speed */
    float     rel_speed;    /* m/s，沿法线的最大接近速度 */
    float     value;        /* 人马碰撞：接近速度中由载具自身运动贡献的部分，m/s */
} vp_event;

/* 载具附近的一个人或一匹马，近似为直立的盒。位置由引擎决定，DLL 只用它判断碰撞。 */
typedef struct vp_agent {
    int32_t id;        /* 引擎的 agent 编号 */
    float   pos[3];    /* m，脚底中心 */
    float   fwd[2];    /* 水平朝向，不要求单位长度 */
    float   half[3];   /* m，半边长：左右、前后、上下 */
    float   mass;      /* kg */
} vp_agent;

typedef struct vp_terrain_desc {
    uint32_t struct_size;
    float    origin[2];     /* m，第 (0,0) 个采样点的世界 x y */
    float    spacing;       /* m */
    int32_t  nx;            /* x 方向采样数，2..1024 */
    int32_t  ny;
} vp_terrain_desc;

typedef struct vp_stats {
    uint32_t struct_size;
    uint32_t vehicles;
    uint32_t bodies;          /* 物理世界内的刚体数，含静态物体与地形 */
    uint32_t statics;
    uint32_t active;          /* 未休眠且未冻结的载具数 */
    uint32_t manifolds;
    uint32_t events_queued;
    uint32_t events_high_water;
    uint32_t events_dropped;
    uint32_t events_capacity;
    uint32_t tick;            /* 累计物理步数 */
    uint32_t faults;          /* 累计回退次数 */
    float    dropped_time;    /* s，超出上限而丢弃的累计时间 */
    float    step_us_last;    /* 最近一次 vp_step 的 CPU 用时 */
    float    step_us_avg;     /* 指数滑动平均 */
    float    step_us_max;
} vp_stats;

/* ---- 握手 ---- */
VP_API uint32_t    VP_CALL vp_api_version(void);
VP_API uint32_t    VP_CALL vp_pointer_bits(void);         /* 32 或 64 */
VP_API int32_t     VP_CALL vp_ping(int32_t x);            /* 返回 x + 1 */
VP_API const char* VP_CALL vp_build_info(void);           /* 静态 ASCII 字符串 */
VP_API const char* VP_CALL vp_strerror(int32_t result);   /* 静态 ASCII 字符串 */
VP_API const char* VP_CALL vp_last_error(void);           /* 最近一次失败的细节，UTF-8，下次失败前有效 */

/* ---- 配置；path 为 UTF-8。文件中缺省的键保持传入值。 ---- */
VP_API int32_t VP_CALL vp_config_default(vp_config* out);
VP_API int32_t VP_CALL vp_config_load(const char* path, vp_config* inout);
VP_API int32_t VP_CALL vp_vehicle_desc_default(vp_vehicle_desc* out);
VP_API int32_t VP_CALL vp_vehicle_desc_load(const char* path, const char* name, vp_vehicle_desc* inout);

/* ---- 生命周期 ---- */
VP_API int32_t VP_CALL vp_init(const vp_init_params* params, const vp_config* config);
VP_API int32_t VP_CALL vp_shutdown(void);                 /* 可重复调用 */

/* ---- 场景 ---- */
/* heights 为 nx*ny 个高度，按行优先 heights[iy*nx + ix]，内容被复制。 */
VP_API int32_t VP_CALL vp_terrain_set(const vp_terrain_desc* desc, const float* heights, uint32_t count);
VP_API int32_t VP_CALL vp_terrain_enable(int32_t enabled);
VP_API int32_t VP_CALL vp_static_box_add(const vp_pose* center, const float half_extents[3]);
VP_API int32_t VP_CALL vp_static_clear(void);

/* ---- 载具 ---- */
VP_API int32_t VP_CALL vp_vehicle_add(const vp_vehicle_desc* desc, const vp_seed* seed, vp_handle* out);
VP_API int32_t VP_CALL vp_vehicle_remove(vp_handle h);
VP_API int32_t VP_CALL vp_vehicle_seed(vp_handle h, const vp_seed* seed);
VP_API int32_t VP_CALL vp_vehicle_control(vp_handle h, const vp_control* control);
/* 读取状态并清除 POSE_DIRTY。 */
VP_API int32_t VP_CALL vp_vehicle_state_get(vp_handle h, vp_vehicle_state* out);

/* ---- 推进 ---- */
VP_API int32_t VP_CALL vp_focus_set(const float pos[3]);  /* 冻结半径的圆心，通常是玩家位置 */
VP_API int32_t VP_CALL vp_step(float frame_dt);           /* 返回执行的物理步数，或负的错误码 */
/* 在 vp_step 之后逐载具调用，传入它附近的全部人马。接近速度由相邻两次调用的位置求出，
 * 因此随车移动的人不算被撞。新产生的撞击进入事件队列；返回其数量。
 * 载具的 response_mask 含 VP_LAYER_AGENT 时才因撞击减速，默认不含。 */
VP_API int32_t VP_CALL vp_agents_test(vp_handle h, const vp_agent* agents, uint32_t count);
VP_API int32_t VP_CALL vp_events_poll(vp_event* out, uint32_t capacity); /* 返回取出的事件数 */
VP_API int32_t VP_CALL vp_stats_get(vp_stats* out);

#ifdef __cplusplus
}

static_assert(sizeof(float) == 4 && sizeof(int32_t) == 4, "vphys ABI needs 32-bit float and int");
static_assert(sizeof(vp_init_params) == 16, "vp_init_params layout");
static_assert(sizeof(vp_config) == 96, "vp_config layout");
static_assert(sizeof(vp_shape) == 40, "vp_shape layout");
static_assert(sizeof(vp_vehicle_desc) == 36 + 40 * VP_MAX_SHAPES + 104, "vp_vehicle_desc layout");
static_assert(sizeof(vp_pose) == 48, "vp_pose layout");
static_assert(sizeof(vp_seed) == 80, "vp_seed layout");
static_assert(sizeof(vp_control) == 16, "vp_control layout");
static_assert(sizeof(vp_vehicle_state) == 116, "vp_vehicle_state layout");
static_assert(sizeof(vp_event) == 56, "vp_event layout");
static_assert(sizeof(vp_agent) == 40, "vp_agent layout");
static_assert(sizeof(vp_terrain_desc) == 24, "vp_terrain_desc layout");
static_assert(sizeof(vp_stats) == 64, "vp_stats layout");
#endif

#endif /* VPHYS_H */
