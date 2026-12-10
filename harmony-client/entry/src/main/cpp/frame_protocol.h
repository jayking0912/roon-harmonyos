#pragma once

#include <cstdint>
#include <functional>
#include <vector>

namespace roon_ohos {

constexpr size_t kRohaHeaderSize = 24;
constexpr uint8_t kRohaVersion = 1;
constexpr size_t kRohaMaxPayload = 8 * 1024 * 1024;

enum class RohaCodec : uint8_t {
    PCM_S16LE = 1,
    PCM_S24LE = 2,
    PCM_S32LE = 3,
    FLAC = 4,
    OPUS_PKT = 5,
    OPUS_CSD = 6,
    CONTROL_FLUSH = 7,
};

struct RohaFrame {
    RohaCodec codec = RohaCodec::PCM_S16LE;
    uint8_t channels = 2;
    uint8_t bitsPerSample = 16;
    uint32_t sampleRate = 48000;
    uint32_t streamEpoch = 1;
    uint32_t sequence = 0;
    std::vector<uint8_t> payload;
};

// Incremental stream parser handling arbitrary chunk boundaries for ROHA binary packets.
class FrameStreamParser {
public:
    using FrameCallback = std::function<void(const RohaFrame&)>;

    void Feed(const uint8_t* data, size_t len, const FrameCallback& onFrame);
    void Reset();
    uint64_t SyncErrors() const { return syncErrors_; }

private:
    static uint32_t ReadBE32(const uint8_t* p);

    std::vector<uint8_t> accum_;
    uint64_t syncErrors_ = 0;
};

} // namespace roon_ohos
