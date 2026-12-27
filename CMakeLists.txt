cmake_minimum_required(VERSION 3.20)
project(vphys LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Release)
endif()

math(EXPR VPHYS_BITS "${CMAKE_SIZEOF_VOID_P} * 8")
if(DEFINED VPHYS_EXPECT_BITS AND NOT VPHYS_EXPECT_BITS EQUAL VPHYS_BITS)
  message(FATAL_ERROR "预期 ${VPHYS_EXPECT_BITS} 位构建，工具链实际为 ${VPHYS_BITS} 位")
endif()
if(VPHYS_BITS EQUAL 32)
  set(VPHYS_ARCH x86)
else()
  set(VPHYS_ARCH x64)
endif()

if(MSVC)
  # 静态 CRT：DLL 不依赖 VC 运行库安装，也不与游戏共享堆。
  set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
  add_compile_options(/utf-8 /fp:precise)
  if(VPHYS_ARCH STREQUAL "x86")
    add_compile_options(/arch:SSE2)
  endif()
elseif(MINGW)
  add_link_options(-static)
  if(VPHYS_ARCH STREQUAL "x86")
    # 32 位调用方只保证 4 字节栈对齐；浮点统一走 SSE2，不受 D3D9 修改 x87 精度的影响。
    add_compile_options(-msse2 -mfpmath=sse -mstackrealign)
  endif()
endif()

# ---- Bullet 3.25，只编译刚体部分 ----
set(BULLET_SRC ${CMAKE_CURRENT_SOURCE_DIR}/third_party/bullet3/src)
file(GLOB BULLET_FILES CONFIGURE_DEPENDS
  ${BULLET_SRC}/LinearMath/*.cpp
  ${BULLET_SRC}/BulletCollision/*/*.cpp
  ${BULLET_SRC}/BulletDynamics/Character/*.cpp
  ${BULLET_SRC}/BulletDynamics/ConstraintSolver/*.cpp
  ${BULLET_SRC}/BulletDynamics/Dynamics/*.cpp
  ${BULLET_SRC}/BulletDynamics/Vehicle/*.cpp)
add_library(bullet STATIC ${BULLET_FILES})
target_include_directories(bullet SYSTEM PUBLIC ${BULLET_SRC})
if(MSVC)
  target_compile_options(bullet PRIVATE /W0)
  target_compile_definitions(bullet PRIVATE _CRT_SECURE_NO_WARNINGS)
else()
  target_compile_options(bullet PRIVATE -w)
endif()

# ---- 物理核心与 DLL ----
add_library(vphys_core STATIC src/config.cpp src/pose.cpp src/world.cpp)
target_include_directories(vphys_core PUBLIC include src)
target_link_libraries(vphys_core PUBLIC bullet)

add_library(vphys SHARED src/api.cpp)
target_link_libraries(vphys PRIVATE vphys_core)
target_include_directories(vphys INTERFACE include)
foreach(target vphys_core vphys)
  target_compile_definitions(${target} PRIVATE VPHYS_BUILD)
  if(MSVC)
    target_compile_options(${target} PRIVATE /W4 /WX)
  else()
    target_compile_options(${target} PRIVATE -Wall -Wextra -Werror)
  endif()
endforeach()
set_target_properties(vphys PROPERTIES PREFIX "" OUTPUT_NAME vphys_${VPHYS_ARCH})

# ---- 代理 DLL：与 WSE2 的 Lua DLL 同名，转发全部调用 ----
if(MSVC)
  add_library(lua_bridge SHARED bridge/lua_bridge.cpp)
  target_include_directories(lua_bridge PRIVATE include)
  target_compile_options(lua_bridge PRIVATE /W4 /WX)
  if(VPHYS_ARCH STREQUAL "x86")
    set(VPHYS_LUA_NAME lua51)
  else()
    set(VPHYS_LUA_NAME lua5164)
  endif()
  set_target_properties(lua_bridge PROPERTIES PREFIX "" OUTPUT_NAME ${VPHYS_LUA_NAME})

  # 最小示例。输出名与代理 DLL 相同，单独放一个目录。
  add_library(hello_bridge SHARED examples/hello/hello_bridge.cpp)
  add_executable(hello_host examples/hello/host.cpp)
  target_compile_options(hello_bridge PRIVATE /W4 /WX)
  target_compile_options(hello_host PRIVATE /W4 /WX)
  set_target_properties(hello_bridge hello_host PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/hello
    ARCHIVE_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/hello)
  set_target_properties(hello_bridge PROPERTIES PREFIX "" OUTPUT_NAME ${VPHYS_LUA_NAME})
endif()

# ---- 验证 ----
enable_testing()
add_executable(vphys_harness tests/harness.cpp)
target_link_libraries(vphys_harness PRIVATE vphys)
add_executable(vphys_internal tests/internal.cpp)
target_link_libraries(vphys_internal PRIVATE vphys_core)
target_compile_definitions(vphys_internal PRIVATE VPHYS_BUILD)
foreach(scenario abi settle terrain_off drive brake crash rollover native_cart mass statics support edge inside_building random_ops terrain_slope events agents freeze config shapes)
  add_test(NAME ${scenario} COMMAND vphys_harness ${scenario} ${CMAKE_CURRENT_SOURCE_DIR}/config/vphys.ini)
endforeach()
add_test(NAME budget COMMAND vphys_harness budget)
add_test(NAME soak COMMAND vphys_harness soak)
add_test(NAME internal COMMAND vphys_internal)
set_tests_properties(budget PROPERTIES RUN_SERIAL TRUE)
