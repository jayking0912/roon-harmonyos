#pragma once

#include "frame_protocol.h"
#include "ring_buffer.h"

#include <atomic>
#include <cstdint>
#include <mutex>

namespace roon_ohos {

struct EngineStats {
    uint32_t epoch = 1;
    uint32_t bufferedMs = 0;
    uint64_t underruns = 0;
    uint32_t sampleRate = 48000;
    uint8_t channels = 2;
    bool paused = false;
    int32_t lastInterruptHint = 0;
    int32_t deviceChangeReason = 0;
    uint64_t syncErrors = 0;
};

// Coordinates ROHA packet decoding (PCM passthrough + OH_AudioCodec for Opus/FLAC on OHOS)
// and playback rendering via OHAudio.
class AudioEngine {
public:
    AudioEngine();
    ~AudioEngine();

    bool Init(uint32_t sampleRate, uint8_t channels, uint8_t bitsPerSample);
    void Destroy();

    uint32_t PushRohaBytes(const uint8_t* data, size_t len);
    void FlushEpoch(uint32_t newEpoch);
    bool SetPaused(bool paused);
    bool SetVolume(float volume);
    EngineStats GetStats() const;

    // Exposed for unit testing without OHOS hardware.
    size_t ReadDecodedPcmForTest(uint8_t* dst, size_t len);

private:
    void HandleFrame(const RohaFrame& frame);
    bool EnsureRenderer(uint32_t sampleRate, uint8_t channels, uint8_t bitsPerSample);
    void ReleaseRenderer();

#ifdef __OHOS__
    bool EnsureCodec(RohaCodec codec, uint32_t sampleRate, uint8_t channels, const std::vector<uint8_t>* csd);
    void SubmitToCodec(const RohaFrame& frame, bool isCSD);
    void ReleaseCodec();
#endif

    PcmRingBuffer ring_;
    FrameStreamParser parser_;

    mutable std::mutex stateMu_;
    uint32_t sampleRate_ = 48000;
    uint8_t channels_ = 2;
    uint8_t bits_ = 16;
    float volume_ = 1.0f;
    std::atomic<bool> paused_{false};
    std::atomic<int32_t> lastInterruptHint_{0};
    std::atomic<int32_t> deviceChangeReason_{0};

    struct Impl;
    Impl* impl_ = nullptr;
};

} // namespace roon_ohos
