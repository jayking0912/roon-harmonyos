import { describe, expect, it } from '@ohos/hypium';
import { AudioEngineBridge } from '../main/ets/media/AudioEngineBridge';
import { CoreMeta, QueueItem, RoonZone } from '../main/ets/model/Types';
import { parseControlEventJson, parseManifestJson } from '../main/ets/network/GatewayClient';
import { MooClient, MooClientCallbacks, MooSocketEvents, MooSocketTransport } from '../main/ets/network/MooClient';
import { decodeMooMessage, encodeMooMessage, MooMessage, MooVerb } from '../main/ets/network/MooCodec';

class FakeMooTransport implements MooSocketTransport {
  events: MooSocketEvents | null = null;
  sentMessages: MooMessage[] = [];
  closed: boolean = false;
  lastWsUrl: string = '';
  lastToken: string = '';

  connect(wsUrl: string, bearerToken: string, events: MooSocketEvents): void {
    this.lastWsUrl = wsUrl;
    this.lastToken = bearerToken;
    this.events = events;
    this.closed = false;
  }

  async send(data: ArrayBuffer): Promise<void> {
    const msg = decodeMooMessage(data);
    if (msg) {
      this.sentMessages.push(msg);
    }
  }

  close(): void {
    this.closed = true;
  }

  triggerOpen(): void {
    if (this.events) {
      this.events.onOpen();
    }
  }

  emitServerFrame(verb: MooVerb, name: string, reqId: string, bodyJson?: string): void {
    if (!this.events) {
      return;
    }
    const hdrs = new Map<string, string>();
    if (reqId.length > 0) {
      hdrs.set('Request-Id', reqId);
    }
    const raw = encodeMooMessage(verb, name, hdrs, bodyJson);
    this.events.onMessage(raw);
  }
}

export default function mooClientTest() {
  describe('MooClientAndGatewayParsersTest', () => {
    it('completes_handshake_handles_ping_zones_and_queue_deltas', 0, async () => {
      let currentTransport: FakeMooTransport | null = null;
      const cb = new MooClientCallbacks();
      let readyCore: CoreMeta | null = null;
      let pairingCalled = false;
      let savedExtToken = '';
      let latestZones: RoonZone[] = [];
      let latestQueue: QueueItem[] = [];
      let disconnectReason = '';

      cb.onReady = (core: CoreMeta) => {
        readyCore = core;
      };
      cb.onPairingRequired = (_core: CoreMeta) => {
        pairingCalled = true;
      };
      cb.onExtensionToken = (tok: string) => {
        savedExtToken = tok;
      };
      cb.onZonesUpdated = (zones: RoonZone[]) => {
        latestZones = zones;
      };
      cb.onQueueUpdated = (q: QueueItem[]) => {
        latestQueue = q;
      };
      cb.onDisconnected = (reason: string) => {
        disconnectReason = reason;
      };

      const client = new MooClient(cb, () => {
        currentTransport = new FakeMooTransport();
        return currentTransport;
      });

      client.connect('wss://roon.example.com/api?token=abc', 'abc', '');
      const t = currentTransport!;
      expect(t.lastToken).assertEqual('abc');
      t.triggerOpen();

      expect(t.sentMessages.length).assertEqual(1);
      expect(t.sentMessages[0].name).assertEqual('com.roonlabs.registry:1/info');
      const infoReqId = t.sentMessages[0].headers.get('Request-Id')!;

      t.emitServerFrame('COMPLETE', 'Success', infoReqId,
        '{"core_id":"core-1","display_name":"Main Core","display_version":"1.8"}');

      await new Promise<void>((r) => setTimeout(r, 15));
      expect(pairingCalled).assertTrue();
      expect(t.sentMessages.length).assertEqual(2);
      expect(t.sentMessages[1].name).assertEqual('com.roonlabs.registry:1/register');
      const regReqId = t.sentMessages[1].headers.get('Request-Id')!;

      t.emitServerFrame('COMPLETE', 'Registered', regReqId, '{"token":"ext-tok-99"}');
      await new Promise<void>((r) => setTimeout(r, 10));

      expect(readyCore !== null).assertTrue();
      expect(readyCore!.displayName).assertEqual('Main Core');
      expect(savedExtToken).assertEqual('ext-tok-99');

      expect(t.sentMessages.length).assertEqual(3);
      expect(t.sentMessages[2].name).assertEqual('com.roonlabs.transport:2/subscribe_zones');
      const zoneReqId = t.sentMessages[2].headers.get('Request-Id')!;

      // Server ping keepalive -> client sends COMPLETE Success
      const sentBeforePing = t.sentMessages.length;
      t.emitServerFrame('REQUEST', 'com.roonlabs.ping:1/ping', 'srv-ping-7');
      await new Promise<void>((r) => setTimeout(r, 10));
      expect(t.sentMessages.length).assertEqual(sentBeforePing + 1);
      expect(t.sentMessages[sentBeforePing].verb).assertEqual('COMPLETE');
      expect(t.sentMessages[sentBeforePing].headers.get('Request-Id')).assertEqual('srv-ping-7');

      // Zones initial + seek + added + changed + removed
      const zonesSubJson = '{"zones":[{"zone_id":"z1","display_name":"HarmonyOS Gateway","state":"playing",' +
        '"seek_position":12,"is_seek_allowed":true,' +
        '"now_playing":{"length":240,"image_key":"img1","three_line":{"line1":"Song A","line2":"Artist A","line3":"Album A"}},' +
        '"outputs":[{"output_id":"o1","zone_id":"z1","display_name":"Squeezebox",' +
        '"volume":{"type":"number","min":0,"max":100,"value":65,"step":1,"is_muted":false},' +
        '"source_controls":[{"control_key":"1","display_name":"DiningRoom","supports_standby":false,"status":"selected"}]}]}]}';
      t.emitServerFrame('COMPLETE', 'Subscribed', zoneReqId, zonesSubJson);
      expect(latestZones.length).assertEqual(1);
      expect(latestZones[0].nowPlaying.threeLineTitle).assertEqual('Song A');
      expect(latestZones[0].outputs[0].volume.value).assertEqual(65);
      expect(latestZones[0].outputs[0].sourceControls.length).assertEqual(1);
      expect(latestZones[0].outputs[0].sourceControls[0].displayName).assertEqual('DiningRoom');
      expect(latestZones[0].outputs[0].sourceControls[0].status).assertEqual('selected');

      t.emitServerFrame('CONTINUE', 'Changed', zoneReqId,
        '{"zones_seek_changed":[{"zone_id":"z1","seek_position":45}],' +
        '"zones_added":[{"zone_id":"z2","display_name":"Kitchen","state":"paused"}]}');
      expect(client.getZonesSnapshot().length).assertEqual(2);
      expect(client.getZonesSnapshot()[0].seekPosition).assertEqual(45);

      t.emitServerFrame('CONTINUE', 'Changed', zoneReqId, '{"zones_removed":["z2"]}');
      expect(client.getZonesSnapshot().length).assertEqual(1);

      // Queue subscription + incremental insert/remove
      client.subscribeQueue('z1');
      const qMsgIdx = t.sentMessages.length - 1;
      expect(t.sentMessages[qMsgIdx].name).assertEqual('com.roonlabs.transport:2/subscribe_queue');
      const qReqId = t.sentMessages[qMsgIdx].headers.get('Request-Id')!;

      t.emitServerFrame('COMPLETE', 'Subscribed', qReqId,
        '{"items":[{"queue_item_id":101,"length":200,"image_key":"k1","three_line":{"line1":"T1","line2":"A1","line3":"D1"}},' +
        '{"queue_item_id":102,"length":180,"image_key":"k2","two_line":{"line1":"T2","line2":"A2"}}]}');
      expect(latestQueue.length).assertEqual(2);
      expect(latestQueue[0].title).assertEqual('T1');
      expect(latestQueue[1].title).assertEqual('T2');

      t.emitServerFrame('CONTINUE', 'Changed', qReqId,
        '{"changes":[{"operation":"remove","index":0,"count":1},' +
        '{"operation":"insert","index":1,"items":[{"queue_item_id":103,"length":210,"one_line":{"line1":"T3"}}]}]}');
      expect(client.getQueueSnapshot().length).assertEqual(2);
      expect(client.getQueueSnapshot()[0].queueItemId).assertEqual(102);
      expect(client.getQueueSnapshot()[1].title).assertEqual('T3');

      // Transport & browse commands
      const ctrlPromise = client.sendControl('z1', 'playpause');
      const ctrlReq = t.sentMessages[t.sentMessages.length - 1];
      expect(ctrlReq.name).assertEqual('com.roonlabs.transport:2/control');
      t.emitServerFrame('COMPLETE', 'Success', ctrlReq.headers.get('Request-Id')!);
      await ctrlPromise;

      const seekPromise = client.seekAbsolute('z1', 88);
      const seekReq = t.sentMessages[t.sentMessages.length - 1];
      expect(seekReq.name).assertEqual('com.roonlabs.transport:2/seek');
      t.emitServerFrame('COMPLETE', 'Success', seekReq.headers.get('Request-Id')!);
      await seekPromise;

      const volPromise = client.changeVolume('o1', 70);
      const volReq = t.sentMessages[t.sentMessages.length - 1];
      expect(volReq.name).assertEqual('com.roonlabs.transport:2/change_volume');
      t.emitServerFrame('COMPLETE', 'Success', volReq.headers.get('Request-Id')!);
      await volPromise;

      const playFromHerePromise = client.playFromHere('z1', 102);
      const pfhReq = t.sentMessages[t.sentMessages.length - 1];
      expect(pfhReq.name).assertEqual('com.roonlabs.transport:2/play_from_here');
      t.emitServerFrame('COMPLETE', 'Success', pfhReq.headers.get('Request-Id')!);
      await playFromHerePromise;

      const browsePromise = client.browse('albums', 'z1', '', true, 0, '');
      const bReq = t.sentMessages[t.sentMessages.length - 1];
      t.emitServerFrame('COMPLETE', 'Success', bReq.headers.get('Request-Id')!,
        '{"action":"list","list":{"title":"Albums","level":0,"count":1}}');
      await new Promise<void>((r) => setTimeout(r, 10));
      const lReq = t.sentMessages[t.sentMessages.length - 1];
      expect(lReq.name).assertEqual('com.roonlabs.browse:1/load');
      t.emitServerFrame('COMPLETE', 'Success', lReq.headers.get('Request-Id')!,
        '{"list":{"title":"Albums","level":0,"count":1},"items":[{"title":"Kind of Blue","subtitle":"Miles Davis","item_key":"alb_1","hint":"list"}]}');
      const browsePage = await browsePromise;
      expect(browsePage.items.length).assertEqual(1);
      expect(browsePage.items[0].title).assertEqual('Kind of Blue');

      t.events!.onClose();
      expect(disconnectReason.length > 0).assertTrue();
      client.disconnect();
      expect(t.closed).assertTrue();
    });

    it('surfaces_pairing_prompt_when_saved_extension_token_is_rejected_silently', 0, async () => {
      let currentTransport: FakeMooTransport | null = null;
      const cb = new MooClientCallbacks();
      let pairingCalls = 0;
      let readyCalls = 0;
      let savedExtToken = '';

      cb.onPairingRequired = (_core: CoreMeta) => {
        pairingCalls++;
      };
      cb.onReady = (_core: CoreMeta) => {
        readyCalls++;
      };
      cb.onExtensionToken = (tok: string) => {
        savedExtToken = tok;
      };

      const client = new MooClient(cb, () => {
        currentTransport = new FakeMooTransport();
        return currentTransport;
      });
      client.registrationTimeoutMs = 40;

      client.connect('ws://127.0.0.1:9400/api', 'gateway-token', 'stale-extension-token');
      const t = currentTransport!;
      t.triggerOpen();
      const infoReqId = t.sentMessages[0].headers.get('Request-Id')!;
      t.emitServerFrame('COMPLETE', 'Success', infoReqId,
        '{"core_id":"core-1","display_name":"Main Core","display_version":"1.8"}');
      await new Promise<void>((r) => setTimeout(r, 10));
      expect(pairingCalls).assertEqual(0);

      // Core stays silent because the token is stale and the user must approve in Roon.
      await new Promise<void>((r) => setTimeout(r, 80));
      expect(pairingCalls).assertEqual(1);
      expect(readyCalls).assertEqual(0);

      // Approval arrives later on the same pending register request -> becomes ready.
      const regReqId = t.sentMessages[1].headers.get('Request-Id')!;
      t.emitServerFrame('COMPLETE', 'Registered', regReqId, '{"token":"fresh-token-42"}');
      await new Promise<void>((r) => setTimeout(r, 10));
      expect(readyCalls).assertEqual(1);
      expect(savedExtToken).assertEqual('fresh-token-42');

      // The timer must not fire a second pairing prompt after success.
      await new Promise<void>((r) => setTimeout(r, 80));
      expect(pairingCalls).assertEqual(1);
      client.disconnect();
    });

    it('parses_gateway_manifest_and_audio_control_json', 0, () => {
      const m = parseManifestJson(
        '{"gateway_version":"0.1.0","core_online":true,"player_name":"HarmonyOS Gateway",' +
        '"audio_source":"slimproto","default_codec":"flac","supported_codecs":["opus","flac","pcm"],"stream_epoch":7,' +
        '"core":{"core_id":"cid","display_name":"roon","display_version":"1.8"},' +
        '"endpoints":{"moo_ws":"/api","image_prefix":"/api/image/","audio_control_ws":"/ohos/audio/control","audio_stream":"/ohos/audio/stream"}}'
      );
      expect(m !== null).assertTrue();
      expect(m!.defaultCodec).assertEqual('flac');
      expect(m!.streamEpoch).assertEqual(7);
      expect(m!.core.displayName).assertEqual('roon');
      expect(m!.endpoints.audioStream).assertEqual('/ohos/audio/stream');
      expect(parseManifestJson('bad') === null).assertTrue();

      const ev = parseControlEventJson(
        '{"type":"flush","epoch":9,"paused":true,"volume":0.75,"codec":"opus","sample_rate":48000,"channels":2,"bits":16}',
        1
      );
      expect(ev !== null).assertTrue();
      expect(ev!.type).assertEqual('flush');
      expect(ev!.epoch).assertEqual(9);
      expect(ev!.paused).assertTrue();
      expect(ev!.volume).assertEqual(0.75);
      expect(parseControlEventJson('invalid', 1) === null).assertTrue();
    });

    it('exercises_audio_engine_bridge_with_mock_or_native_lib', 0, () => {
      const bridge = new AudioEngineBridge();
      expect(bridge.init(48000, 2, 16)).assertTrue();
      const dummy = new Uint8Array([0x52, 0x4f, 0x48, 0x41]);
      expect(bridge.pushRohaBytes(dummy.buffer.slice(0, 4)) >= 1).assertTrue();
      bridge.flushEpoch(4);
      expect(bridge.setPaused(true)).assertTrue();
      expect(bridge.setVolume(0.5)).assertTrue();
      const st = bridge.getStats();
      expect(st.epoch).assertEqual(4);
      expect(st.sampleRate).assertEqual(48000);
      bridge.destroy();
    });
  });
}
