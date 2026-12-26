#pragma once
#include <cstdio>

inline int g_failures = 0;

#define EXPECT(condition, ...)                                         \
    do {                                                               \
        const bool passed = (condition);                               \
        if (!passed) ++g_failures;                                     \
        std::printf("  %s  %s", passed ? "PASS" : "FAIL", #condition); \
        std::printf("   | " __VA_ARGS__);                              \
        std::printf("\n");                                             \
    } while (0)
