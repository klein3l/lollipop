// Licensed under GPLv2 or any later version.

#include <algorithm>
#include <SDL.h>
#include "audio_core/sdl2_input.h"
#include "common/logging/log.h"

namespace AudioCore {

SDL2Input::~SDL2Input() {
    StopSampling();
}

void SDL2Input::StartSampling(const InputParameters& params) {
    if (device || !params.sample_rate || (params.sample_size != 8 && params.sample_size != 16)) {
        return;
    }
    if (SDL_InitSubSystem(SDL_INIT_AUDIO) < 0) {
        LOG_ERROR(Audio, "Could not initialize microphone audio: {}", SDL_GetError());
        return;
    }
    parameters = params;
    const auto sample_bytes = params.sample_size / 8;
    max_pending = std::max<std::size_t>(params.buffer_size, params.sample_rate * sample_bytes / 4);
    max_pending -= max_pending % sample_bytes;
    const bool signed_pcm = params.sign == Signedness::Signed;
    SDL_AudioSpec capture{};
    capture.freq = params.sample_rate;
    capture.format = params.sample_size == 8 ? (signed_pcm ? AUDIO_S8 : AUDIO_U8)
                                             : (signed_pcm ? AUDIO_S16LSB : AUDIO_U16LSB);
    capture.channels = 1;
    capture.samples = 512;
    capture.callback = &OnCapture;
    capture.userdata = this;
    device = SDL_OpenAudioDevice(nullptr, SDL_TRUE, &capture, nullptr, 0);
    if (!device) {
        LOG_ERROR(Audio, "Could not open microphone: {}", SDL_GetError());
        SDL_QuitSubSystem(SDL_INIT_AUDIO);
        return;
    }
    SDL_PauseAudioDevice(device, 0);
}

void SDL2Input::StopSampling() {
    if (!device) {
        return;
    }
    SDL_CloseAudioDevice(device);
    SDL_QuitSubSystem(SDL_INIT_AUDIO);
    device = 0;
    std::scoped_lock lock(mutex);
    pending.clear();
}

bool SDL2Input::IsSampling() {
    return device != 0;
}

void SDL2Input::AdjustSampleRate(u32 sample_rate) {
    if (IsSampling() && parameters.sample_rate != sample_rate) {
        auto params = parameters;
        params.sample_rate = sample_rate;
        StopSampling();
        StartSampling(params);
    }
}

Samples SDL2Input::Read() {
    if (!device) {
        return {};
    }
    std::scoped_lock lock(mutex);
    const auto sample_bytes = std::max<unsigned>(1, parameters.sample_size / 8);
    auto count = std::min<std::size_t>(pending.size(), parameters.buffer_size);
    count -= count % sample_bytes;
    const auto end = pending.begin() + count;
    Samples result(pending.begin(), end);
    pending.erase(pending.begin(), end);
    return result;
}

void SDL2Input::OnCapture(void* context, u8* bytes, int length) {
    if (!context || !bytes || length <= 0) {
        return;
    }
    auto& input = *static_cast<SDL2Input*>(context);
    std::scoped_lock lock(input.mutex);
    const auto count = std::min<std::size_t>(length, input.max_pending);
    const auto discard = input.pending.size() + count > input.max_pending
                             ? input.pending.size() + count - input.max_pending
                             : 0;
    input.pending.erase(input.pending.begin(), input.pending.begin() + discard);
    input.pending.insert(input.pending.end(), bytes + length - count, bytes + length);
}

} // namespace AudioCore
