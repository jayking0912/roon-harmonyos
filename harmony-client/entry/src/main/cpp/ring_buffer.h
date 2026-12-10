#pragma once

#include <atomic>
#include <cstdint>
#include <mutex>
#include <vector>

namespace roon_ohos {

// Thread-safe PCM byte ring buffer with monotonic stream_epoch fencing.
class PcmRingBuffer {
public:
    explicit PcmRingBuffer(size_t capacityBytes = 1024 * 1024);

    void Configure(uint32_t sampleRate, uint8_t channels, uint8_t bitsPerSample);

    // Writes PCM bytes tagged with epoch. Stale epoch writes are dropped.
    // Returns number of bytes actually written.
    size_t Write(uint32_t epoch, const uint8_t* data, size_t len);

    // Reads up to len bytes into dst. Zero-pads remaining bytes if underflow occurs
    // and increments underrun counter. Returns bytes read from buffer.
    size_t ReadOrSilence(uint8_t* dst, size_t len);

    // Advances epoch and drops all buffered audio from previous epochs.
    void Flush(uint32_t newEpoch);

    uint32_t CurrentEpoch() const;
    size_t AvailableBytes() const;
    uint32_t BufferedMs() const;
    uint64_t UnderrunCount() const;
    uint64_t TotalBytesRead() const;
    uint64_t TotalBytesWritten() const;

private:
    mutable std::mutex mu_;
    std::vector<uint8_t> buf_;
    size_t head_ = 0;
    size_t tail_ = 0;
    size_t size_ = 0;

    std::atomic<uint32_t> epoch_{1};
    std::atomic<uint64_t> underruns_{0};
    std::atomic<uint64_t> totalRead_{0};
    std::atomic<uint64_t> totalWritten_{0};

    uint32_t sampleRate_ = 48000;
    uint8_t channels_ = 2;
    uint8_t bitsPerSample_ = 16;
};

} // namespace roon_ohos
