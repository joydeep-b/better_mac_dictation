#pragma once
#include <cstdint>
#include <set>

// X server event times are unsigned 32-bit milliseconds, including across wrap.
class Gesture {
public:
    enum Action { Ignore, Start, Cancel, Finish };
    static constexpr unsigned tapWindow = 350;
    static constexpr unsigned holdGuard = 200;
    Action key(int code, bool leftControl, bool pressed, uint32_t time);
    void reset(std::set<int> held = {});
    bool active() const { return phase == Holding; }
    bool tracking() const { return phase != Idle; }

private:
    enum { Idle, First, Armed, Holding } phase = Idle;
    std::set<int> down;
    uint32_t since = 0;
};
