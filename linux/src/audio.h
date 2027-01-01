#pragma once
#include <QByteArray>
#include <memory>

class Audio {
public:
    Audio();
    ~Audio();
    QByteArray take(bool stop, bool &failed);
private:
    struct State;
    std::shared_ptr<State> state;
};
