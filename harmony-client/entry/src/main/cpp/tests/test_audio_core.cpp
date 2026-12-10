#include "../frame_protocol.h"
#include "../oh_audio_engine.h"
#include "../ring_buffer.h"

#include <cassert>
#include <cstdint>
#include <cstring>
#include <iostream>
#include <vector>

namespace {

using namespace roon_ohos;

void WriteBE32(uint8_t* dst, uint32_t v) {
    dst[0] = static_cast<uint8_t>((v >> 24) & 0xff);
    dst[1] = static_cast<uint8_t>((v >> 16) & 0xff);
    dst[2] = static_cast<uint8_t>((v >> 8) & 0xff);
    dst[3] = static_cast<uint8_t>(v & 0xff);
}

std::vector<uint8_t> BuildRohaPacket(RohaCodec codec, uint8_t ch, uint8_t bits, uint32_t rate,
                                     uint32_t epoch, uint32_t seq, const std::vector<uint8_t>& payload) {
    std::vector<uint8_t> out(kRohaHeaderSize + payload.size(), 0);
    out[0] = 'R';
    out[1] = 'O';
    out[2] = 'H';
    out[3] = 'A';
    out[4] = kRohaVersion;
    out[5] = static_cast<uint8_t>(codec);
    out[6] = ch;
    out[7] = bits;
    WriteBE32(out.data() + 8, rate);
    WriteBE32(out.data() + 12, epoch);
    WriteBE32(out.data() + 16, seq);
    WriteBE32(out.data() + 20, static_cast<uint32_t>(payload.size()));
    if (!payload.empty()) {
        std::memcpy(out.data() + kRohaHeaderSize, payload.data(), payload.size());
    }
    return out;
}

void TestRingBufferBasicsAndWrapAround() {
    PcmRingBuffer ring(4096);
    ring.Configure(48000, 2, 16); // 192000 B/s = 192 B/ms

    std::vector<uint8_t> chunk(3000);
    for (size_t i = 0; i < chunk.size(); ++i) {
        chunk[i] = static_cast<uint8_t>((i * 7) & 0xff);
    }

    assert(ring.Write(1, chunk.data(), chunk.size()) == 3000);
    assert(ring.AvailableBytes() == 3000);
    assert(ring.BufferedMs() == (3000 * 1000) / 192000);

    // Read half to advance head_
    std::vector<uint8_t> out(1500, 0xaa);
    assert(ring.ReadOrSilence(out.data(), out.size()) == 1500);
    for (size_t i = 0; i < 1500; ++i) {
        assert(out[i] == chunk[i]);
    }
    assert(ring.UnderrunCount() == 0);

    // Write another 2500 bytes (wraps past 4096 end)
    std::vector<uint8_t> chunk2(2500);
    for (size_t i = 0; i < chunk2.size(); ++i) {
        chunk2[i] = static_cast<uint8_t>((i + 13) & 0xff);
    }
    assert(ring.Write(1, chunk2.data(), chunk2.size()) == 2500);
    assert(ring.AvailableBytes() == 4000);

    // Writing more than free space clamps cleanly to 96 bytes
    std::vector<uint8_t> overflow(512, 0x55);
    assert(ring.Write(1, overflow.data(), overflow.size()) == 96);
    assert(ring.AvailableBytes() == 4096);

    // Read remaining tail of chunk1 + all of chunk2 + overflow
    std::vector<uint8_t> out2(4096, 0);
    assert(ring.ReadOrSilence(out2.data(), 4096) == 4096);
    for (size_t i = 0; i < 1500; ++i) {
        assert(out2[i] == chunk[1500 + i]);
    }
    for (size_t i = 0; i < 2500; ++i) {
        assert(out2[1500 + i] == chunk2[i]);
    }
    for (size_t i = 0; i < 96; ++i) {
        assert(out2[4000 + i] == 0x55);
    }

    // Underrun zero-pads remainder and increments counter
    std::vector<uint8_t> under(256, 0xff);
    assert(ring.ReadOrSilence(under.data(), under.size()) == 0);
    assert(ring.UnderrunCount() == 1);
    for (uint8_t b : under) {
        assert(b == 0);
    }
}

void TestRingBufferEpochFencing() {
    PcmRingBuffer ring(4096);
    std::vector<uint8_t> data(128, 0x42);

    assert(ring.CurrentEpoch() == 1);
    ring.Flush(3);
    assert(ring.CurrentEpoch() == 3);
    assert(ring.AvailableBytes() == 0);

    // Stale epochs rejected
    assert(ring.Write(1, data.data(), data.size()) == 0);
    assert(ring.Write(2, data.data(), data.size()) == 0);
    assert(ring.Write(4, data.data(), data.size()) == 0);

    // Current epoch accepted
    assert(ring.Write(3, data.data(), data.size()) == 128);
    assert(ring.TotalBytesWritten() == 128);

    // Flush with lower/equal epoch clears buffer without regressing epoch
    ring.Flush(2);
    assert(ring.CurrentEpoch() == 3);
    assert(ring.AvailableBytes() == 0);
}

void TestFrameStreamParserFragmentationAndResync() {
    FrameStreamParser parser;
    std::vector<RohaFrame> frames;

    std::vector<uint8_t> p1 = {1, 2, 3, 4, 5, 6};
    std::vector<uint8_t> p2 = {};
    auto pkt1 = BuildRohaPacket(RohaCodec::PCM_S24LE, 2, 24, 96000, 2, 10, p1);
    auto pkt2 = BuildRohaPacket(RohaCodec::CONTROL_FLUSH, 2, 16, 48000, 3, 11, p2);

    // Prepend garbage bytes before pkt1, append pkt2
    std::vector<uint8_t> stream = {0xde, 0xad, 0xbe, 0xef, 0x00};
    stream.insert(stream.end(), pkt1.begin(), pkt1.end());
    stream.insert(stream.end(), pkt2.begin(), pkt2.end());

    // Feed 5 bytes at a time across header/payload boundaries
    for (size_t off = 0; off < stream.size(); off += 5) {
        size_t n = std::min<size_t>(5, stream.size() - off);
        parser.Feed(stream.data() + off, n, [&](const RohaFrame& f) { frames.push_back(f); });
    }

    assert(parser.SyncErrors() == 5);
    assert(frames.size() == 2);
    assert(frames[0].codec == RohaCodec::PCM_S24LE);
    assert(frames[0].bitsPerSample == 24);
    assert(frames[0].sampleRate == 96000);
    assert(frames[0].streamEpoch == 2);
    assert(frames[0].sequence == 10);
    assert(frames[0].payload == p1);

    assert(frames[1].codec == RohaCodec::CONTROL_FLUSH);
    assert(frames[1].streamEpoch == 3);
    assert(frames[1].payload.empty());

    // Oversized payload header gets rejected and parser can reset cleanly
    auto bogus = BuildRohaPacket(RohaCodec::PCM_S16LE, 2, 16, 48000, 4, 12, {9, 9});
    WriteBE32(bogus.data() + 20, static_cast<uint32_t>(kRohaMaxPayload + 1));
    std::vector<RohaFrame> bogusFrames;
    parser.Feed(bogus.data(), bogus.size(), [&](const RohaFrame& f) { bogusFrames.push_back(f); });
    assert(bogusFrames.empty());
    assert(parser.SyncErrors() > 5);
    parser.Reset();
}

void TestAudioEngineEndToEndHost() {
    AudioEngine engine;
    assert(engine.Init(44100, 2, 16));

    auto stats = engine.GetStats();
    assert(stats.sampleRate == 44100);
    assert(stats.channels == 2);
    assert(stats.epoch == 1);

    // Push epoch 1 PCM across split writes
    std::vector<uint8_t> pcm1 = {10, 20, 30, 40, 50, 60, 70, 80};
    auto pkt1 = BuildRohaPacket(RohaCodec::PCM_S16LE, 2, 16, 44100, 1, 1, pcm1);
    assert(engine.PushRohaBytes(pkt1.data(), 11) == 1);
    assert(engine.PushRohaBytes(pkt1.data() + 11, pkt1.size() - 11) == 1);

    std::vector<uint8_t> readBuf(8, 0);
    assert(engine.ReadDecodedPcmForTest(readBuf.data(), readBuf.size()) == 8);
    assert(readBuf == pcm1);

    // Push stale epoch 0 (should be ignored) and epoch 1 again, then bump to epoch 2 via CONTROL_FLUSH
    auto stalePkt = BuildRohaPacket(RohaCodec::PCM_S16LE, 2, 16, 44100, 0, 2, {1, 1, 1, 1});
    assert(engine.PushRohaBytes(stalePkt.data(), stalePkt.size()) == 1);
    std::vector<uint8_t> emptyCheck(4, 0xaa);
    assert(engine.ReadDecodedPcmForTest(emptyCheck.data(), 4) == 0);

    auto pktOldBeforeFlush = BuildRohaPacket(RohaCodec::PCM_S16LE, 2, 16, 44100, 1, 3, {9, 9, 9, 9});
    auto flushPkt = BuildRohaPacket(RohaCodec::CONTROL_FLUSH, 2, 16, 48000, 2, 4, {});
    std::vector<uint8_t> pcm2 = {7, 6, 5, 4};
    auto pktNew = BuildRohaPacket(RohaCodec::PCM_S24LE, 2, 24, 96000, 2, 5, pcm2);

    std::vector<uint8_t> batch;
    batch.insert(batch.end(), pktOldBeforeFlush.begin(), pktOldBeforeFlush.end());
    batch.insert(batch.end(), flushPkt.begin(), flushPkt.end());
    batch.insert(batch.end(), pktNew.begin(), pktNew.end());

    assert(engine.PushRohaBytes(batch.data(), batch.size()) == 2);
    std::vector<uint8_t> out2(4, 0);
    assert(engine.ReadDecodedPcmForTest(out2.data(), 4) == 4);
    assert(out2 == pcm2);

    assert(engine.SetVolume(1.5f));
    assert(engine.SetPaused(true));
    auto stats2 = engine.GetStats();
    assert(stats2.epoch == 2);
    assert(stats2.sampleRate == 96000);
    assert(stats2.paused == true);
    engine.Destroy();
}

} // namespace

int main() {
    TestRingBufferBasicsAndWrapAround();
    TestRingBufferEpochFencing();
    TestFrameStreamParserFragmentationAndResync();
    TestAudioEngineEndToEndHost();
    std::cout << "ALL C++ AUDIO ENGINE TESTS PASSED" << std::endl;
    return 0;
}
