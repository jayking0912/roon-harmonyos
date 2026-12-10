#include "frame_protocol.h"

#include <cstring>

namespace roon_ohos {

uint32_t FrameStreamParser::ReadBE32(const uint8_t* p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
}

void FrameStreamParser::Reset() {
    accum_.clear();
}

void FrameStreamParser::Feed(const uint8_t* data, size_t len, const FrameCallback& onFrame) {
    if (!data || len == 0) {
        return;
    }
    accum_.insert(accum_.end(), data, data + len);

    size_t offset = 0;
    while (accum_.size() - offset >= kRohaHeaderSize) {
        const uint8_t* hdr = accum_.data() + offset;

        // Re-sync if magic/version mismatch
        if (hdr[0] != 'R' || hdr[1] != 'O' || hdr[2] != 'H' || hdr[3] != 'A' || hdr[4] != kRohaVersion) {
            offset++;
            syncErrors_++;
            continue;
        }

        const uint32_t payloadLen = ReadBE32(hdr + 20);
        if (payloadLen > kRohaMaxPayload) {
            offset += 4;
            syncErrors_++;
            continue;
        }

        if (accum_.size() - offset < kRohaHeaderSize + payloadLen) {
            break; // Wait for more bytes
        }

        RohaFrame frame;
        frame.codec = static_cast<RohaCodec>(hdr[5]);
        frame.channels = hdr[6] > 0 ? hdr[6] : 2;
        frame.bitsPerSample = hdr[7] >= 8 ? hdr[7] : 16;
        frame.sampleRate = ReadBE32(hdr + 8);
        frame.streamEpoch = ReadBE32(hdr + 12);
        frame.sequence = ReadBE32(hdr + 16);
        if (payloadLen > 0) {
            frame.payload.assign(hdr + kRohaHeaderSize, hdr + kRohaHeaderSize + payloadLen);
        }

        if (onFrame) {
            onFrame(frame);
        }
        offset += kRohaHeaderSize + payloadLen;
    }

    if (offset > 0) {
        accum_.erase(accum_.begin(), accum_.begin() + static_cast<std::ptrdiff_t>(offset));
    }
}

} // namespace roon_ohos
