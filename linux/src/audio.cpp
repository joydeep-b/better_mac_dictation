#include "audio.h"
#include "protocol.h"
#include <QMutex>
#include <QThread>
#include <QtConcurrentRun>
#include <pulse/pulseaudio.h>
#include <atomic>

struct Audio::State {
    std::atomic_bool stop{false}, failed{false};
    QMutex mutex;
    QByteArray data;

    static void read(pa_stream *stream, size_t, void *userdata) {
        auto &s = *static_cast<State *>(userdata);
        const void *pcm = nullptr;
        size_t size = 0;
        if (pa_stream_peek(stream, &pcm, &size) < 0) {
            s.failed = true;
            return;
        }
        if (!size) return;
        {
            QMutexLocker lock(&s.mutex);
            if (size > size_t(Turn::maxBuffered - s.data.size())) s.failed = true;
            else if (pcm && !s.stop) s.data.append(static_cast<const char *>(pcm), qsizetype(size));
        }
        if (pa_stream_drop(stream) < 0) s.failed = true;
    }

    void run() {
        auto *loop = pa_mainloop_new();
        if (!loop) { failed = true; return; }
        auto *context = pa_context_new(pa_mainloop_get_api(loop), "Better Dictation");
        pa_stream *stream = nullptr;
        if (!context || pa_context_connect(context, nullptr, PA_CONTEXT_NOAUTOSPAWN, nullptr) < 0)
            failed = true;
        while (!stop && !failed) {
            if (pa_mainloop_iterate(loop, 0, nullptr) < 0 ||
                !PA_CONTEXT_IS_GOOD(pa_context_get_state(context))) break;
            if (!stream && pa_context_get_state(context) == PA_CONTEXT_READY) {
                pa_sample_spec format{PA_SAMPLE_S16LE, Turn::sampleRate, 1};
                stream = pa_stream_new(context, "Dictation microphone", &format, nullptr);
                if (!stream) break;
                pa_stream_set_read_callback(stream, read, this);
                pa_stream_set_moved_callback(stream, [](pa_stream *, void *u) {
                    static_cast<State *>(u)->failed = true;
                }, this);
                pa_buffer_attr attr{UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX, 1920};
                if (pa_stream_connect_record(stream, nullptr, &attr, PA_STREAM_ADJUST_LATENCY) < 0)
                    break;
            }
            if (stream && !PA_STREAM_IS_GOOD(pa_stream_get_state(stream))) break;
            QThread::msleep(5);
        }
        if (!stop) failed = true;
        if (stream) {
            pa_stream_disconnect(stream);
            pa_stream_unref(stream);
        }
        if (context) {
            pa_context_disconnect(context);
            pa_context_unref(context);
        }
        pa_mainloop_free(loop);
    }
};

Audio::Audio() : state(std::make_shared<State>()) {
    (void)QtConcurrent::run([s = state] { s->run(); });
}

Audio::~Audio() { state->stop = true; }

QByteArray Audio::take(bool stop, bool &failed) {
    QMutexLocker lock(&state->mutex);
    if (stop) state->stop = true;
    failed = state->failed;
    return std::exchange(state->data, {});
}
