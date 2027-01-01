#include "gesture.h"

void Gesture::reset(std::set<int> held) {
    phase = Idle;
    down = std::move(held);
}

Gesture::Action Gesture::key(int code, bool leftControl, bool pressed, uint32_t time) {
    if (pressed) {
        if (!down.insert(code).second)
            return Ignore;
        if (!leftControl || down.size() != 1) {
            const bool cancel = active();
            phase = Idle;
            return cancel ? Cancel : Ignore;
        }
        if (phase == Armed && time - since <= tapWindow) {
            phase = Holding;
            since = time;
            return Start;
        }
        phase = First;
        return Ignore;
    }
    if (!down.erase(code) || !leftControl)
        return Ignore;
    if (active()) {
        phase = Idle;
        return time - since < holdGuard ? Cancel : Finish;
    }
    if (phase == First) {
        phase = Armed;
        since = time;
    }
    return Ignore;
}
