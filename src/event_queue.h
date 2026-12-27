#pragma once
#include <array>
#include <cstdint>

#include "vphys.h"

namespace vphys {

// 固定容量的环形缓冲。优先级：状态事件（倾覆、恢复、冻结、状态回退）> 载具互撞与撞人马 > 撞地形或静态物体。
// 队满时淘汰优先级最低者中最旧的一条；新事件的优先级比它们都低时，丢弃新事件。
class EventQueue {
public:
    static constexpr uint32_t kCapacity = 256;

    void push(const vp_event& event) {
        if (count_ == kCapacity) {
            ++dropped_;
            uint32_t victim = 0;
            for (uint32_t i = 1; i < count_; ++i)
                if (priority(at(i)) < priority(at(victim))) victim = i;
            if (priority(event) < priority(at(victim))) return;
            for (uint32_t i = victim; i + 1 < count_; ++i) at(i) = at(i + 1);
            --count_;
        }
        at(count_++) = event;
        if (count_ > high_water_) high_water_ = count_;
    }

    uint32_t poll(vp_event* out, uint32_t capacity) {
        uint32_t n = 0;
        for (; n < capacity && count_ > 0; ++n) {
            out[n] = at(0);
            head_ = (head_ + 1) % kCapacity;
            --count_;
        }
        return n;
    }

    uint32_t size() const { return count_; }
    uint32_t high_water() const { return high_water_; }
    uint32_t dropped() const { return dropped_; }

private:
    static int priority(const vp_event& event) {
        if (event.type != VP_EV_COLLISION) return 2;
        return event.layer_b & (VP_LAYER_VEHICLE | VP_LAYER_AGENT) ? 1 : 0;
    }

    vp_event& at(uint32_t index) { return items_[(head_ + index) % kCapacity]; }

    std::array<vp_event, kCapacity> items_{};
    uint32_t head_ = 0;
    uint32_t count_ = 0;
    uint32_t high_water_ = 0;
    uint32_t dropped_ = 0;
};

}  // namespace vphys
