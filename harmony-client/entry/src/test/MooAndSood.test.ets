import { describe, expect, it } from '@ohos/hypium';
import { decodeMooBytes, decodeMooMessage, decodeUtf8, encodeMooMessage, encodeUtf8 } from '../main/ets/network/MooCodec';
import {
  buildSoodPacket,
  buildSoodQuery,
  parseSoodPacket,
  SOOD_BROKER_SERVICE_ID,
  soodPacketToCoreInfo
} from '../main/ets/network/SoodProtocol';

export default function mooAndSoodTest() {
  describe('MooAndSoodProtocolTest', () => {
    it('encodes_and_decodes_moo_with_utf8_and_surrogate_emojis', 0, () => {
      const headers = new Map<string, string>();
      headers.set('Request-Id', '42');
      headers.set('Content-Length', 'ignored');
      const body = JSON.stringify({
        title: '晴天 🎵🚀 — Hi-Res Studio',
        zone: 'Living Room'
      });
      const encoded = encodeMooMessage('REQUEST', 'com.roonlabs.transport:2/control', headers, body);
      const decoded = decodeMooMessage(encoded);
      expect(decoded !== null).assertTrue();
      expect(decoded!.verb).assertEqual('REQUEST');
      expect(decoded!.name).assertEqual('com.roonlabs.transport:2/control');
      expect(decoded!.headers.get('Request-Id')).assertEqual('42');
      expect(decoded!.bodyText).assertEqual(body);

      // Empty body CONTINUE frame
      const hdr2 = new Map<string, string>();
      hdr2.set('Request-Id', '43');
      const cont = decodeMooMessage(encodeMooMessage('CONTINUE', 'Changed', hdr2));
      expect(cont !== null).assertTrue();
      expect(cont!.verb).assertEqual('CONTINUE');
      expect(cont!.bodyText).assertEqual('');
    });

    it('parses_crlf_moo_frames_and_rejects_malformed_frames', 0, () => {
      const raw = encodeUtf8('MOO/1 COMPLETE Success\r\nRequest-Id: 9\r\nContent-Length: 2\r\n\r\n{}');
      const okMsg = decodeMooBytes(raw);
      expect(okMsg !== null).assertTrue();
      expect(okMsg!.verb).assertEqual('COMPLETE');
      expect(okMsg!.name).assertEqual('Success');
      expect(okMsg!.bodyText).assertEqual('{}');

      expect(decodeMooBytes(encodeUtf8('short')) === null).assertTrue();
      expect(decodeMooBytes(encodeUtf8('MOO/1')) === null).assertTrue();
      expect(decodeMooBytes(encodeUtf8('MOO/1 BADVERB Foo\n\n')) === null).assertTrue();
      expect(decodeMooBytes(encodeUtf8('MOO/1 COMPLETE \n\n')) === null).assertTrue();
      expect(decodeMooBytes(encodeUtf8('MOO/1 COMPLETE Ok\nMalformedHeaderLine\n\n')) === null).assertTrue();
      expect(decodeMooBytes(encodeUtf8('MOO/1 COMPLETE Success\nContent-Length: 100\n\n{}')) === null).assertTrue();
      expect(decodeMooBytes(encodeUtf8('HTTP/1.1 200 OK\n\n')) === null).assertTrue();

      const utfSample = '鸿蒙Hi-Res🎧🎶';
      expect(decodeUtf8(encodeUtf8(utfSample))).assertEqual(utfSample);
    });

    it('builds_and_parses_sood_query_response_and_edge_cases', 0, () => {
      const q = buildSoodQuery('abc-123');
      const qPkt = parseSoodPacket(q);
      expect(qPkt !== null).assertTrue();
      expect(qPkt!.type).assertEqual('Q');
      expect(qPkt!.props.get('query_service_id')).assertEqual(SOOD_BROKER_SERVICE_ID);
      expect(qPkt!.props.get('_tid')).assertEqual('abc-123');
      expect(soodPacketToCoreInfo(qPkt!, '192.0.2.10') === null).assertTrue();

      const respProps = new Map<string, string>();
      respProps.set('service_id', SOOD_BROKER_SERVICE_ID);
      respProps.set('unique_id', 'core-uid-1');
      respProps.set('name', 'Studio Core');
      respProps.set('display_version', '1.8 (build 795)');
      respProps.set('http_port', '9100');
      respProps.set('tcp_port', '9150');
      const rBytes = buildSoodPacket('R', respProps);
      const rPkt = parseSoodPacket(rBytes);
      expect(rPkt !== null).assertTrue();
      const info = soodPacketToCoreInfo(rPkt!, '192.0.2.10');
      expect(info !== null).assertTrue();
      expect(info!.host).assertEqual('192.0.2.10');
      expect(info!.name).assertEqual('Studio Core');
      expect(info!.httpPort).assertEqual(9100);
      expect(info!.tcpPort).assertEqual(9150);

      // Unknown service id rejected
      const wrongSvcProps = new Map<string, string>();
      wrongSvcProps.set('service_id', '00000000-0000-0000-0000-000000000000');
      wrongSvcProps.set('name', 'Other');
      const wrongPkt = parseSoodPacket(buildSoodPacket('R', wrongSvcProps));
      expect(soodPacketToCoreInfo(wrongPkt!, '192.0.2.2') === null).assertTrue();

      // Corrupt/short/null-value (0xffff) SOOD packet checks
      const shortArr = new Uint8Array([0x53, 0x4f, 0x4f]);
      expect(parseSoodPacket(shortArr.buffer.slice(0, 3)) === null).assertTrue();
      const badMagic = new Uint8Array([0x41, 0x42, 0x43, 0x44, 0x02, 0x52]);
      expect(parseSoodPacket(badMagic.buffer.slice(0, 6)) === null).assertTrue();
      const badType = new Uint8Array([0x53, 0x4f, 0x4f, 0x44, 0x02, 0x58]);
      expect(parseSoodPacket(badType.buffer.slice(0, 6)) === null).assertTrue();
      // Key "k" with 0xffff (empty/null value)
      const nullVal = new Uint8Array([0x53, 0x4f, 0x4f, 0x44, 0x02, 0x52, 0x01, 0x6b, 0xff, 0xff]);
      const nullPkt = parseSoodPacket(nullVal.buffer.slice(0, 10));
      expect(nullPkt !== null).assertTrue();
      expect(nullPkt!.props.get('k')).assertEqual('');
    });
  });
}
