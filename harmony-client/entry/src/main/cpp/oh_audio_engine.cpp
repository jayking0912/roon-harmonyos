#include "oh_audio_engine.h"

#include <algorithm>
#include <cstring>
#include <deque>
#include <utility>
#include <vector>

#ifdef __OHOS__
#include <hilog/log.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_audiocodec.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <multimedia/player_framework/native_avformat.h>
#include <ohaudio/native_audiorenderer.h>
#include <ohaudio/native_audiostreambuilder.h>

#undef LOG_TAG
#define LOG_TAG "RoonOhAudio"
#endif

namespace roon_ohos {

struct AudioEngine::Impl {
#ifdef __OHOS__
    OH_AudioRenderer* renderer = nullptr;
    OH_AVCodec* codec = nullptr;
    RohaCodec activeCodecType = RohaCodec::PCM_S16LE;
    uint32_t activeCodecEpoch = 0;

    std::mutex codecQueueMu;
    std::deque<std::pair<uint32_t, OH_AVBuffer*>> freeInputBuffers;
    std::deque<std::pair<std::vector<uint8_t>, bool>> pendingPackets;
    std::atomic<int64_t> ptsUs{0};
    std::atomic<bool> hasAudioFrames{false};
#endif
};

namespace {
#ifdef __OHOS__
OH_AudioStream_SampleFormat MapSampleFormat(uint8_t bits) {
    switch (bits) {
    case 24:
        return AUDIOSTREAM_SAMPLE_S24LE;
    case 32:
        return AUDIOSTREAM_SAMPLE_S32LE;
    default:
        return AUDIOSTREAM_SAMPLE_S16LE;
    }
}

void FillAndPushInputBuffer(OH_AVCodec* codec, uint32_t index, OH_AVBuffer* buffer,
                            const std::vector<uint8_t>& payload, bool isCSD,
                            std::atomic<int64_t>& ptsUs) {
    if (!codec || !buffer || payload.empty()) {
        return;
    }
    uint8_t* dst = OH_AVBuffer_GetAddr(buffer);
    int32_t cap = OH_AVBuffer_GetCapacity(buffer);
    if (!dst || cap <= 0) {
        return;
    }
    int32_t copySz = std::min<int32_t>(cap, static_cast<int32_t>(payload.size()));
    std::memcpy(dst, payload.data(), static_cast<size_t>(copySz));
    OH_AVCodecBufferAttr attr{};
    attr.pts = isCSD ? 0 : ptsUs.fetch_add(20000, std::memory_order_relaxed);
    attr.size = copySz;
    attr.offset = 0;
    attr.flags = isCSD ? AVCODEC_BUFFER_FLAGS_CODEC_DATA : AVCODEC_BUFFER_FLAGS_NONE;
    OH_AVBuffer_SetBufferAttr(buffer, &attr);
    OH_AudioCodec_PushInputBuffer(codec, index);
}
#endif
} // namespace

AudioEngine::AudioEngine() : ring_(2 * 1024 * 1024), impl_(new Impl()) {}

AudioEngine::~AudioEngine() {
    Destroy();
    delete impl_;
    impl_ = nullptr;
}

bool AudioEngine::Init(uint32_t sampleRate, uint8_t channels, uint8_t bitsPerSample) {
    std::lock_guard<std::mutex> lock(stateMu_);
    sampleRate_ = sampleRate > 0 ? sampleRate : 48000;
    channels_ = channels > 0 ? channels : 2;
    bits_ = bitsPerSample >= 8 ? bitsPerSample : 16;
#ifdef __OHOS__
    impl_->hasAudioFrames.store(false, std::memory_order_release);
#endif
    ring_.Configure(sampleRate_, channels_, bits_);
    return EnsureRenderer(sampleRate_, channels_, bits_);
}

void AudioEngine::Destroy() {
    std::lock_guard<std::mutex> lock(stateMu_);
#ifdef __OHOS__
    ReleaseCodec();
#endif
    ReleaseRenderer();
    parser_.Reset();
}

uint32_t AudioEngine::PushRohaBytes(const uint8_t* data, size_t len) {
    parser_.Feed(data, len, [this](const RohaFrame& f) { HandleFrame(f); });
    return ring_.CurrentEpoch();
}

void AudioEngine::FlushEpoch(uint32_t newEpoch) {
    ring_.Flush(newEpoch);
#ifdef __OHOS__
    std::lock_guard<std::mutex> lock(stateMu_);
    impl_->hasAudioFrames.store(false, std::memory_order_release);
    if (impl_->codec) {
        {
            std::lock_guard<std::mutex> ql(impl_->codecQueueMu);
            impl_->pendingPackets.clear();
            impl_->freeInputBuffers.clear();
        }
        OH_AudioCodec_Flush(impl_->codec);
        OH_AudioCodec_Start(impl_->codec);
    }
    if (impl_->renderer) {
        OH_AudioRenderer_Flush(impl_->renderer);
    }
#endif
}

bool AudioEngine::SetPaused(bool paused) {
    paused_.store(paused, std::memory_order_release);
#ifdef __OHOS__
    std::lock_guard<std::mutex> lock(stateMu_);
    if (!impl_->renderer) {
        return false;
    }
    OH_AudioStream_State curState = AUDIOSTREAM_STATE_INVALID;
    OH_AudioRenderer_GetCurrentState(impl_->renderer, &curState);
    if (paused) {
        if (curState != AUDIOSTREAM_STATE_RUNNING) {
            return true;
        }
        return OH_AudioRenderer_Pause(impl_->renderer) == AUDIOSTREAM_SUCCESS;
    }
    if (curState == AUDIOSTREAM_STATE_RUNNING) {
        return true;
    }
    return OH_AudioRenderer_Start(impl_->renderer) == AUDIOSTREAM_SUCCESS;
#else
    return true;
#endif
}

bool AudioEngine::SetVolume(float volume) {
    float clamped = std::max(0.0f, std::min(1.0f, volume));
    std::lock_guard<std::mutex> lock(stateMu_);
    volume_ = clamped;
#ifdef __OHOS__
    if (!impl_->renderer) {
        return true;
    }
    return OH_AudioRenderer_SetVolume(impl_->renderer, clamped) == AUDIOSTREAM_SUCCESS;
#else
    return true;
#endif
}

EngineStats AudioEngine::GetStats() const {
    std::lock_guard<std::mutex> lock(stateMu_);
    EngineStats s;
    s.epoch = ring_.CurrentEpoch();
    s.bufferedMs = ring_.BufferedMs();
    s.underruns = ring_.UnderrunCount();
    s.sampleRate = sampleRate_;
    s.channels = channels_;
    s.paused = paused_.load(std::memory_order_acquire);
    s.lastInterruptHint = lastInterruptHint_.load(std::memory_order_acquire);
    s.deviceChangeReason = deviceChangeReason_.load(std::memory_order_acquire);
    s.syncErrors = parser_.SyncErrors();
    return s;
}

size_t AudioEngine::ReadDecodedPcmForTest(uint8_t* dst, size_t len) {
    return ring_.ReadOrSilence(dst, len);
}

void AudioEngine::HandleFrame(const RohaFrame& frame) {
    if (frame.codec == RohaCodec::CONTROL_FLUSH) {
        FlushEpoch(frame.streamEpoch);
        return;
    }

    if (frame.streamEpoch > ring_.CurrentEpoch()) {
        FlushEpoch(frame.streamEpoch);
    } else if (frame.streamEpoch < ring_.CurrentEpoch()) {
        return;
    }

    if (frame.codec == RohaCodec::PCM_S16LE ||
        frame.codec == RohaCodec::PCM_S24LE ||
        frame.codec == RohaCodec::PCM_S32LE) {
        std::lock_guard<std::mutex> lock(stateMu_);
        if (frame.sampleRate != sampleRate_ || frame.channels != channels_ || frame.bitsPerSample != bits_) {
            sampleRate_ = frame.sampleRate;
            channels_ = frame.channels;
            bits_ = frame.bitsPerSample;
            ring_.Configure(sampleRate_, channels_, bits_);
            EnsureRenderer(sampleRate_, channels_, bits_);
        }
        ring_.Write(frame.streamEpoch, frame.payload.data(), frame.payload.size());
#ifdef __OHOS__
        impl_->hasAudioFrames.store(true, std::memory_order_release);
#endif
        return;
    }

#ifdef __OHOS__
    if (frame.codec == RohaCodec::OPUS_CSD) {
        std::lock_guard<std::mutex> lock(stateMu_);
        sampleRate_ = 48000;
        channels_ = frame.channels;
        bits_ = 16;
        ring_.Configure(48000, frame.channels, 16);
        EnsureRenderer(48000, frame.channels, 16);
        // OpusHead extradata is passed via OH_MD_KEY_CODEC_CONFIG inside EnsureCodec; do not push as audio frame.
        EnsureCodec(RohaCodec::OPUS_PKT, 48000, frame.channels, &frame.payload);
        return;
    }
    if (frame.codec == RohaCodec::FLAC && frame.payload.size() >= 4 &&
        frame.payload[0] == 'f' && frame.payload[1] == 'L' &&
        frame.payload[2] == 'a' && frame.payload[3] == 'C') {
        // The gateway prefixes the FLAC stream with its fLaC/STREAMINFO header and sends
        // it as the first payload. It is codec extradata, not an audio frame; feed it to
        // the decoder as CSD or OH_AudioCodec never starts (result: silent playback).
        std::lock_guard<std::mutex> lock(stateMu_);
        sampleRate_ = frame.sampleRate > 0 ? frame.sampleRate : 44100;
        channels_ = frame.channels;
        bits_ = 16;
        ring_.Configure(sampleRate_, channels_, 16);
        EnsureRenderer(sampleRate_, channels_, 16);
        EnsureCodec(RohaCodec::FLAC, sampleRate_, channels_, &frame.payload);
        return;
    }

    if (frame.codec == RohaCodec::OPUS_PKT || frame.codec == RohaCodec::FLAC) {
        std::lock_guard<std::mutex> lock(stateMu_);
        if (frame.sampleRate != sampleRate_ || frame.channels != channels_) {
            sampleRate_ = frame.sampleRate > 0 ? frame.sampleRate : 48000;
            channels_ = frame.channels;
            bits_ = 16;
            ring_.Configure(sampleRate_, channels_, 16);
            EnsureRenderer(sampleRate_, channels_, 16);
        }
        if (EnsureCodec(frame.codec, sampleRate_, channels_, nullptr)) {
            SubmitToCodec(frame, false);
        }
    }
#endif
}

bool AudioEngine::EnsureRenderer(uint32_t sampleRate, uint8_t channels, uint8_t bitsPerSample) {
#ifdef __OHOS__
    ReleaseRenderer();

    OH_AudioStreamBuilder* builder = nullptr;
    if (OH_AudioStreamBuilder_Create(&builder, AUDIOSTREAM_TYPE_RENDERER) != AUDIOSTREAM_SUCCESS || !builder) {
        return false;
    }
    OH_AudioStreamBuilder_SetSamplingRate(builder, static_cast<int32_t>(sampleRate));
    OH_AudioStreamBuilder_SetChannelCount(builder, static_cast<int32_t>(channels));
    OH_AudioStreamBuilder_SetSampleFormat(builder, MapSampleFormat(bitsPerSample));
    OH_AudioStreamBuilder_SetEncodingType(builder, AUDIOSTREAM_ENCODING_TYPE_RAW);
    OH_AudioStreamBuilder_SetRendererInfo(builder, AUDIOSTREAM_USAGE_MUSIC);
    OH_AudioStreamBuilder_SetLatencyMode(builder, AUDIOSTREAM_LATENCY_MODE_NORMAL);

    OH_AudioRenderer_Callbacks cbs{};
    cbs.OH_AudioRenderer_OnWriteData = [](OH_AudioRenderer*, void* userData, void* buffer, int32_t length) -> int32_t {
        auto* self = static_cast<AudioEngine*>(userData);
        if (!self || !buffer || length <= 0) {
            return 0;
        }
        if (self->paused_.load(std::memory_order_acquire) ||
            !self->impl_->hasAudioFrames.load(std::memory_order_acquire)) {
            std::memset(buffer, 0, static_cast<size_t>(length));
            return 0;
        }
        self->ring_.ReadOrSilence(static_cast<uint8_t*>(buffer), static_cast<size_t>(length));
        return 0;
    };
    cbs.OH_AudioRenderer_OnInterruptEvent = [](OH_AudioRenderer*, void* userData,
                                               OH_AudioInterrupt_ForceType, OH_AudioInterrupt_Hint hint) -> int32_t {
        auto* self = static_cast<AudioEngine*>(userData);
        if (self) {
            self->lastInterruptHint_.store(static_cast<int32_t>(hint), std::memory_order_release);
            if (hint == AUDIOSTREAM_INTERRUPT_HINT_PAUSE || hint == AUDIOSTREAM_INTERRUPT_HINT_STOP) {
                self->paused_.store(true, std::memory_order_release);
            } else if (hint == AUDIOSTREAM_INTERRUPT_HINT_RESUME) {
                self->paused_.store(false, std::memory_order_release);
            }
        }
        return 0;
    };
    cbs.OH_AudioRenderer_OnError = [](OH_AudioRenderer*, void*, OH_AudioStream_Result err) -> int32_t {
        OH_LOG_ERROR(LOG_APP, "OHAudio renderer error: %{public}d", static_cast<int>(err));
        return 0;
    };

    OH_AudioStreamBuilder_SetRendererCallback(builder, cbs, this);
    OH_AudioStreamBuilder_SetRendererOutputDeviceChangeCallback(
        builder,
        [](OH_AudioRenderer*, void* userData, OH_AudioStream_DeviceChangeReason reason) {
            auto* self = static_cast<AudioEngine*>(userData);
            if (self) {
                self->deviceChangeReason_.store(static_cast<int32_t>(reason), std::memory_order_release);
                if (reason == REASON_OLD_DEVICE_UNAVAILABLE) {
                    self->paused_.store(true, std::memory_order_release);
                }
            }
        },
        this);

    OH_AudioRenderer* renderer = nullptr;
    OH_AudioStream_Result genRes = OH_AudioStreamBuilder_GenerateRenderer(builder, &renderer);
    OH_AudioStreamBuilder_Destroy(builder);
    if (genRes != AUDIOSTREAM_SUCCESS || !renderer) {
        return false;
    }

    OH_AudioRenderer_SetVolume(renderer, volume_);
    if (!paused_.load(std::memory_order_acquire)) {
        OH_AudioRenderer_Start(renderer);
    }
    impl_->renderer = renderer;
    return true;
#else
    (void)sampleRate;
    (void)channels;
    (void)bitsPerSample;
    return true;
#endif
}

void AudioEngine::ReleaseRenderer() {
#ifdef __OHOS__
    if (impl_->renderer) {
        OH_AudioStream_State st = AUDIOSTREAM_STATE_INVALID;
        OH_AudioRenderer_GetCurrentState(impl_->renderer, &st);
        if (st == AUDIOSTREAM_STATE_RUNNING || st == AUDIOSTREAM_STATE_PAUSED) {
            OH_AudioRenderer_Stop(impl_->renderer);
        }
        OH_AudioRenderer_Release(impl_->renderer);
        impl_->renderer = nullptr;
    }
#endif
}

#ifdef __OHOS__
bool AudioEngine::EnsureCodec(RohaCodec codecType, uint32_t sampleRate, uint8_t channels,
                              const std::vector<uint8_t>* csd) {
    bool hasCsd = (csd != nullptr && !csd->empty());
    if (impl_->codec && impl_->activeCodecType == codecType && !hasCsd) {
        return true;
    }
    ReleaseCodec();

    const char* mime = (codecType == RohaCodec::FLAC) ? OH_AVCODEC_MIMETYPE_AUDIO_FLAC
                                                      : OH_AVCODEC_MIMETYPE_AUDIO_OPUS;
    OH_AVCodec* dec = OH_AudioCodec_CreateByMime(mime, false);
    if (!dec) {
        OH_LOG_ERROR(LOG_APP, "Failed to create audio decoder for mime %{public}s", mime);
        return false;
    }

    OH_AVFormat* fmt = OH_AVFormat_CreateAudioFormat(mime, static_cast<int32_t>(sampleRate), static_cast<int32_t>(channels));
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, SAMPLE_S16LE);
    if (csd && !csd->empty()) {
        OH_AVFormat_SetBuffer(fmt, OH_MD_KEY_CODEC_CONFIG, csd->data(), csd->size());
    }

    OH_AVCodecCallback cb{};
    cb.onError = [](OH_AVCodec*, int32_t errorCode, void*) {
        OH_LOG_ERROR(LOG_APP, "OH_AudioCodec error: %{public}d", errorCode);
    };
    cb.onStreamChanged = [](OH_AVCodec*, OH_AVFormat*, void*) {};
    cb.onNeedInputBuffer = [](OH_AVCodec* codec, uint32_t index, OH_AVBuffer* buffer, void* userData) {
        auto* self = static_cast<AudioEngine*>(userData);
        if (!self || !buffer) {
            return;
        }
        std::pair<std::vector<uint8_t>, bool> item;
        bool hasItem = false;
        {
            std::lock_guard<std::mutex> ql(self->impl_->codecQueueMu);
            if (!self->impl_->pendingPackets.empty()) {
                item = std::move(self->impl_->pendingPackets.front());
                self->impl_->pendingPackets.pop_front();
                hasItem = true;
            } else {
                self->impl_->freeInputBuffers.emplace_back(index, buffer);
            }
        }
        if (hasItem) {
            FillAndPushInputBuffer(codec, index, buffer, item.first, item.second, self->impl_->ptsUs);
        }
    };
    cb.onNewOutputBuffer = [](OH_AVCodec* codec, uint32_t index, OH_AVBuffer* buffer, void* userData) {
        auto* self = static_cast<AudioEngine*>(userData);
        if (!self || !buffer) {
            return;
        }
        OH_AVCodecBufferAttr attr{};
        if (OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK && attr.size > 0) {
            uint8_t* pcm = OH_AVBuffer_GetAddr(buffer);
            if (pcm) {
                self->ring_.Write(self->ring_.CurrentEpoch(), pcm + attr.offset, static_cast<size_t>(attr.size));
                self->impl_->hasAudioFrames.store(true, std::memory_order_release);
            }
        }
        OH_AudioCodec_FreeOutputBuffer(codec, index);
    };

    if (OH_AudioCodec_RegisterCallback(dec, cb, this) != AV_ERR_OK ||
        OH_AudioCodec_Configure(dec, fmt) != AV_ERR_OK ||
        OH_AudioCodec_Prepare(dec) != AV_ERR_OK ||
        OH_AudioCodec_Start(dec) != AV_ERR_OK) {
        OH_AVFormat_Destroy(fmt);
        OH_AudioCodec_Destroy(dec);
        return false;
    }

    OH_AVFormat_Destroy(fmt);
    impl_->codec = dec;
    impl_->activeCodecType = codecType;
    return true;
}

void AudioEngine::SubmitToCodec(const RohaFrame& frame, bool isCSD) {
    if (!impl_->codec || frame.payload.empty()) {
        return;
    }
    OH_AVCodec* codec = impl_->codec;
    std::pair<uint32_t, OH_AVBuffer*> freeSlot{0, nullptr};
    bool hasFreeSlot = false;
    {
        std::lock_guard<std::mutex> ql(impl_->codecQueueMu);
        if (!impl_->freeInputBuffers.empty()) {
            freeSlot = impl_->freeInputBuffers.front();
            impl_->freeInputBuffers.pop_front();
            hasFreeSlot = true;
        } else {
            if (impl_->pendingPackets.size() >= 256) {
                impl_->pendingPackets.pop_front();
            }
            impl_->pendingPackets.emplace_back(frame.payload, isCSD);
        }
    }
    if (hasFreeSlot) {
        FillAndPushInputBuffer(codec, freeSlot.first, freeSlot.second, frame.payload, isCSD, impl_->ptsUs);
    }
}

void AudioEngine::ReleaseCodec() {
    if (impl_->codec) {
        OH_AudioCodec_Stop(impl_->codec);
        OH_AudioCodec_Destroy(impl_->codec);
        impl_->codec = nullptr;
    }
    std::lock_guard<std::mutex> ql(impl_->codecQueueMu);
    impl_->pendingPackets.clear();
    impl_->freeInputBuffers.clear();
}
#endif

} // namespace roon_ohos
