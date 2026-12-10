#include "ring_buffer.h"

#include <algorithm>
#include <cstring>

namespace roon_ohos {

PcmRingBuffer::PcmRingBuffer(size_t capacityBytes)
    : buf_(std::max<size_t>(capacityBytes, 4096), 0) {}

void PcmRingBuffer::Configure(uint32_t sampleRate, uint8_t channels, uint8_t bitsPerSample) {
    std::lock_guard<std::mutex> lock(mu_);
    sampleRate_ = sampleRate > 0 ? sampleRate : 48000;
    channels_ = channels > 0 ? channels : 2;
    bitsPerSample_ = bitsPerSample >= 8 ? bitsPerSample : 16;
}

size_t PcmRingBuffer::Write(uint32_t epoch, const uint8_t* data, size_t len) {
    if (!data || len == 0) {
        return 0;
    }
    if (epoch != epoch_.load(std::memory_order_acquire)) {
        return 0;
    }

    std::lock_guard<std::mutex> lock(mu_);
    if (epoch != epoch_.load(std::memory_order_relaxed)) {
        return 0;
    }
    const size_t cap = buf_.size();
    const size_t freeSpace = cap - size_;
    const size_t toWrite = std::min(len, freeSpace);
    if (toWrite == 0) {
        return 0;
    }

    const size_t firstPart = std::min(toWrite, cap - tail_);
    std::memcpy(buf_.data() + tail_, data, firstPart);
    const size_t secondPart = toWrite - firstPart;
    if (secondPart > 0) {
        std::memcpy(buf_.data(), data + firstPart, secondPart);
    }
    tail_ = (tail_ + toWrite) % cap;
    size_ += toWrite;
    totalWritten_.fetch_add(toWrite, std::memory_order_relaxed);
    return toWrite;
}

size_t PcmRingBuffer::ReadOrSilence(uint8_t* dst, size_t len) {
    if (!dst || len == 0) {
        return 0;
    }

    std::lock_guard<std::mutex> lock(mu_);
    const size_t cap = buf_.size();
    const size_t toRead = std::min(len, size_);
    if (toRead > 0) {
        const size_t firstPart = std::min(toRead, cap - head_);
        std::memcpy(dst, buf_.data() + head_, firstPart);
        const size_t secondPart = toRead - firstPart;
        if (secondPart > 0) {
            std::memcpy(dst + firstPart, buf_.data(), secondPart);
        }
        head_ = (head_ + toRead) % cap;
        size_ -= toRead;
        totalRead_.fetch_add(toRead, std::memory_order_relaxed);
    }

    if (toRead < len) {
        std::memset(dst + toRead, 0, len - toRead);
        underruns_.fetch_add(1, std::memory_order_relaxed);
    }
    return toRead;
}

void PcmRingBuffer::Flush(uint32_t newEpoch) {
    std::lock_guard<std::mutex> lock(mu_);
    if (newEpoch > epoch_.load(std::memory_order_relaxed)) {
        epoch_.store(newEpoch, std::memory_order_release);
    }
    head_ = 0;
    tail_ = 0;
    size_ = 0;
}

uint32_t PcmRingBuffer::CurrentEpoch() const {
    return epoch_.load(std::memory_order_acquire);
}

size_t PcmRingBuffer::AvailableBytes() const {
    std::lock_guard<std::mutex> lock(mu_);
    return size_;
}

uint32_t PcmRingBuffer::BufferedMs() const {
    std::lock_guard<std::mutex> lock(mu_);
    const uint64_t bytesPerSec = static_cast<uint64_t>(sampleRate_) *
                                 static_cast<uint64_t>(channels_) *
                                 static_cast<uint64_t>(bitsPerSample_ / 8);
    if (bytesPerSec == 0) {
        return 0;
    }
    return static_cast<uint32_t>((static_cast<uint64_t>(size_) * 1000ULL) / bytesPerSec);
}

uint64_t PcmRingBuffer::UnderrunCount() const {
    return underruns_.load(std::memory_order_relaxed);
}

uint64_t PcmRingBuffer::TotalBytesRead() const {
    return totalRead_.load(std::memory_order_relaxed);
}

uint64_t PcmRingBuffer::TotalBytesWritten() const {
    return totalWritten_.load(std::memory_order_relaxed);
}

} // namespace roon_ohos
