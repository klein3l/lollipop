// Licensed under GPLv2 or any later version.

#pragma once

#include <deque>
#include <mutex>
#include "audio_core/input.h"

namespace AudioCore {

class SDL2Input final : public Input {
public:
    ~SDL2Input() override;
    void StartSampling(const InputParameters& params) override;
    void StopSampling() override;
    bool IsSampling() override;
    void AdjustSampleRate(u32 sample_rate) override;
    Samples Read() override;

private:
    static void OnCapture(void* context, u8* bytes, int length);

    std::mutex mutex;
    std::deque<u8> pending;
    u32 device = 0;
    std::size_t max_pending = 0;
};

} // namespace AudioCore
