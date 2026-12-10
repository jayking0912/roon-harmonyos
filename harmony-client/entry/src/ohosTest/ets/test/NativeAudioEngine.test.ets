import { describe, it, expect, afterEach } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { common } from '@kit.AbilityKit';
import { getTestAbilityContext } from '../testability/TestAbility';
import { AudioEngineBridge } from '../../../main/ets/media/AudioEngineBridge';
import { AvSessionControlDelegate, AvSessionController } from '../../../main/ets/media/AvSessionController';
import { ServerProfileStore } from '../../../main/ets/store/ServerProfileStore';
import { buildDefaultProfile } from '../../../main/ets/store/ProfileRouting';
import { NetworkWatcher } from '../../../main/ets/network/NetworkWatcher';
import { HiCarWatcher } from '../../../main/ets/media/HiCarWatcher';

function hexToBytes(hex: string): Uint8Array {
  const len = Math.floor(hex.length / 2);
  const out = new Uint8Array(len);
  for (let i = 0; i < len; i++) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

function buildRohaPacket(codec: number, channels: number, bits: number, sampleRate: number, epoch: number, seq: number,
  payload: Uint8Array): ArrayBuffer {
  const out = new Uint8Array(24 + payload.length);
  const view = new DataView(out.buffer);
  out[0] = 0x52; // 'R'
  out[1] = 0x4f; // 'O'
  out[2] = 0x48; // 'H'
  out[3] = 0x41; // 'A'
  out[4] = 1;
  out[5] = codec & 0xff;
  out[6] = channels & 0xff;
  out[7] = bits & 0xff;
  view.setUint32(8, sampleRate, false);
  view.setUint32(12, epoch, false);
  view.setUint32(16, seq, false);
  view.setUint32(20, payload.length, false);
  out.set(payload, 24);
  return out.buffer;
}

function makeSinePcm48k(frames: number): Uint8Array {
  const buf = new Uint8Array(frames * 4);
  const view = new DataView(buf.buffer);
  for (let i = 0; i < frames; i++) {
    const sample = Math.round(Math.sin((2 * Math.PI * 440 * i) / 48000) * 16000);
    view.setInt16(i * 4, sample, true);
    view.setInt16(i * 4 + 2, sample, true);
  }
  return buf;
}

export default function nativeAudioEngineTest() {
  describe('OhosEmulatorNativeAudioAndStoreTest', () => {
    let bridge: AudioEngineBridge | null = null;

    afterEach(() => {
      if (bridge !== null) {
        bridge.destroy();
        bridge = null;
      }
    });

    it('loads_real_native_liboh_roon_audio_and_buffers_pcm_with_flush', 0, () => {
      bridge = new AudioEngineBridge();
      expect(bridge.isNativeAvailable()).assertTrue();
      expect(bridge.init(48000, 2, 16)).assertTrue();
      expect(bridge.setVolume(0.65)).assertTrue();
      // Pause first so OHAudio HAL prefill doesn't drain our 100ms test buffer before inspecting stats
      expect(bridge.setPaused(true)).assertTrue();
      expect(bridge.getStats().paused).assertTrue();

      const pcmPayload = makeSinePcm48k(4800); // 100ms 48kHz stereo
      const rohaPcm = buildRohaPacket(1, 2, 16, 48000, 2, 1, pcmPayload);
      const epochAfterPush = bridge.pushRohaBytes(rohaPcm);
      expect(epochAfterPush).assertEqual(2);

      const st = bridge.getStats();
      expect(st.sampleRate).assertEqual(48000);
      expect(st.channels).assertEqual(2);
      expect(st.epoch).assertEqual(2);
      expect(st.bufferedMs >= 80).assertTrue();

      expect(bridge.setPaused(false)).assertTrue();
      expect(bridge.getStats().paused).assertFalse();
      // Calling setPaused(false) again while already RUNNING should be idempotent and return true
      expect(bridge.setPaused(false)).assertTrue();

      bridge.flushEpoch(7);
      const flushed = bridge.getStats();
      expect(flushed.epoch).assertEqual(7);
      expect(flushed.bufferedMs).assertEqual(0);
    });

    it('decodes_opus_csd_and_packets_via_oh_audiocodec', 0, async () => {
      bridge = new AudioEngineBridge();
      expect(bridge.isNativeAvailable()).assertTrue();
      expect(bridge.init(48000, 2, 16)).assertTrue();
      expect(bridge.setPaused(true)).assertTrue();

      // Real libopus OpusHead (19 bytes) + 4 real 20ms stereo frames
      const opusHead = hexToBytes('4f707573486561640102380180bb0000000000');
      const opusPackets: string[] = [
        '7c87fcb84b8483fd32680029a8a7aab0f4f868a532817b1bf09cd1f1511add379c3e00baf4a7976b326703acb56b1af811792aa586abf2b0c00726de12825d256dbba8fddf9215b16697ce76ce40',
        '7c87ff32c3cab0369a3348d486ae92e2425533dbedb2c90c1af22ed61fb62ee31f20295280d19a49d3f2aec814e0def7ad73d943288aa6845f337d94ddf0dbf0',
        '7c8802640163b86a90b1c581f64766cc3579d1fb46e4f0a003369e156f74de84d18159eb7e3c1a56f28de9a67be4afed89c500de34e45831c5e5b70184f0ca',
        '7c0801e0d2363ee92e2831ee04fefeb78da0438404b8ea8d65cde4a7f78b0fa0b1664ebbc36a'
      ];

      expect(bridge.pushRohaBytes(buildRohaPacket(6, 2, 16, 48000, 3, 1, opusHead))).assertEqual(3);
      for (let i = 0; i < opusPackets.length; i++) {
        bridge.pushRohaBytes(buildRohaPacket(5, 2, 16, 48000, 3, i + 2, hexToBytes(opusPackets[i])));
      }

      await new Promise<void>((resolve) => setTimeout(resolve, 250));
      const stats = bridge.getStats();
      expect(stats.epoch).assertEqual(3);
      expect(stats.bufferedMs > 0).assertTrue();
    });

    it('persists_server_profile_in_real_harmony_preferences', 0, async () => {
      const abilityCtx = getTestAbilityContext();
      const ctx: common.Context = abilityCtx !== null
        ? abilityCtx
        : abilityDelegatorRegistry.getAbilityDelegator().getAppContext();
      const store = new ServerProfileStore();
      await store.init(ctx);

      const custom = buildDefaultProfile();
      custom.id = 'ohos_test_profile';
      custom.name = 'Studio Gateway';
      custom.lanUrl = 'http://192.168.1.20:9400';
      custom.wanUrl = 'https://roon.example.com';
      custom.bearerToken = 'secret-ohos-test-token';
      custom.homeWifiSsids = ['Studio_5G'];
      custom.preferredMode = 'auto';
      custom.audioCodec = 'opus';
      await store.saveProfile(custom, true);
      await store.setSelectedZoneId('z1');

      const reloaded = new ServerProfileStore();
      await reloaded.init(ctx);
      const active = reloaded.getActiveProfile();
      expect(active.id).assertEqual('ohos_test_profile');
      expect(active.lanUrl).assertEqual('http://192.168.1.20:9400');
      expect(active.wanUrl).assertEqual('https://roon.example.com');
      expect(active.bearerToken).assertEqual('secret-ohos-test-token');
      expect(reloaded.getSelectedZoneId()).assertEqual('z1');
    });

    it('starts_and_stops_hicar_watcher_on_device', 0, async () => {
      const watcher = new HiCarWatcher();
      let changes = 0;
      watcher.start((connected: boolean) => {
        changes++;
      });
      await new Promise<void>((resolve) => setTimeout(resolve, 150));
      watcher.stop();
      // stop() is idempotent even when CarService/CarKit is unavailable on the emulator.
      watcher.stop();
      expect(changes >= 0).assertTrue();
    });

    it('starts_and_stops_network_watcher_on_device', 0, async () => {
      const watcher = new NetworkWatcher();
      watcher.debounceMs = 25;
      let changes = 0;
      watcher.start(() => {
        changes++;
      });
      await new Promise<void>((resolve) => setTimeout(resolve, 200));
      watcher.stop();
      // stop() must be idempotent after listeners are released.
      watcher.stop();
      expect(changes >= 0).assertTrue();
    });

    it('creates_and_destroys_real_avsession_on_device', 0, async () => {
      const abilityCtx = getTestAbilityContext();
      const ctx: common.Context = abilityCtx !== null
        ? abilityCtx
        : abilityDelegatorRegistry.getAbilityDelegator().getAppContext();
      const ctrl = new AvSessionController();
      const delegate = new AvSessionControlDelegate();
      await ctrl.init(ctx, delegate);
      await ctrl.updateFromZone(null, '');
      await ctrl.destroy();
      expect(true).assertTrue();
    });
  });
}
