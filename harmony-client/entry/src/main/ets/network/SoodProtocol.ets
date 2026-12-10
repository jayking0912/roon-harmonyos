import { SoodCoreInfo } from '../model/Types';
import { decodeUtf8, encodeUtf8 } from './MooCodec';

export const SOOD_MULTICAST_ADDR = '239.255.90.90';
export const SOOD_PORT = 9003;
export const SOOD_BROKER_SERVICE_ID = '00720724-5143-4a9b-abac-0e50cba674bb';

export class SoodPacket {
  type: string = 'Q';
  props: Map<string, string> = new Map<string, string>();
}

export function buildSoodPacket(msgType: string, props: Map<string, string>): ArrayBuffer {
  const keys: string[] = [];
  props.forEach((_v: string, k: string) => {
    keys.push(k);
  });
  keys.sort();

  const out: number[] = [0x53, 0x4f, 0x4f, 0x44, 0x02, msgType.charCodeAt(0) & 0xff];
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    const v = props.get(k);
    if (v === undefined) {
      continue;
    }
    const kb = encodeUtf8(k);
    const vb = encodeUtf8(v);
    out.push(kb.length & 0xff);
    for (let j = 0; j < kb.length; j++) {
      out.push(kb[j]);
    }
    out.push((vb.length >> 8) & 0xff, vb.length & 0xff);
    for (let j = 0; j < vb.length; j++) {
      out.push(vb[j]);
    }
  }
  const u8 = new Uint8Array(out);
  return u8.buffer.slice(0, u8.byteLength);
}

export function buildSoodQuery(transactionId: string): ArrayBuffer {
  const props = new Map<string, string>();
  props.set('query_service_id', SOOD_BROKER_SERVICE_ID);
  props.set('_tid', transactionId);
  return buildSoodPacket('Q', props);
}

export function parseSoodPacket(raw: ArrayBuffer): SoodPacket | null {
  const bytes = new Uint8Array(raw);
  if (bytes.length < 6) {
    return null;
  }
  if (bytes[0] !== 0x53 || bytes[1] !== 0x4f || bytes[2] !== 0x4f || bytes[3] !== 0x44 || bytes[4] !== 0x02) {
    return null;
  }
  const msgType = String.fromCharCode(bytes[5]);
  if (msgType !== 'Q' && msgType !== 'R') {
    return null;
  }

  const pkt = new SoodPacket();
  pkt.type = msgType;
  let pos = 6;
  while (pos < bytes.length) {
    const klen = bytes[pos++];
    if (pos + klen + 2 > bytes.length) {
      return null;
    }
    const key = decodeUtf8(bytes.slice(pos, pos + klen));
    pos += klen;
    const vlen = (bytes[pos] << 8) | bytes[pos + 1];
    pos += 2;
    if (vlen === 0xffff) {
      pkt.props.set(key, '');
      continue;
    }
    if (pos + vlen > bytes.length) {
      return null;
    }
    const val = decodeUtf8(bytes.slice(pos, pos + vlen));
    pos += vlen;
    pkt.props.set(key, val);
  }
  return pkt;
}

export function soodPacketToCoreInfo(pkt: SoodPacket, remoteHost: string): SoodCoreInfo | null {
  if (pkt.type !== 'R') {
    return null;
  }
  const sid = pkt.props.get('service_id') ?? '';
  if (sid !== SOOD_BROKER_SERVICE_ID) {
    return null;
  }
  const uniqueId = pkt.props.get('unique_id') ?? '';
  const name = pkt.props.get('name') ?? '';
  if (uniqueId.length === 0 && name.length === 0) {
    return null;
  }

  const info = new SoodCoreInfo();
  info.host = remoteHost;
  info.uniqueId = uniqueId;
  info.name = name;
  info.displayVersion = pkt.props.get('display_version') ?? '';
  info.serviceId = sid;
  const httpStr = pkt.props.get('http_port') ?? '9100';
  const tcpStr = pkt.props.get('tcp_port') ?? '9150';
  const httpPort = parseInt(httpStr, 10);
  const tcpPort = parseInt(tcpStr, 10);
  info.httpPort = isNaN(httpPort) || httpPort <= 0 ? 9100 : httpPort;
  info.tcpPort = isNaN(tcpPort) || tcpPort <= 0 ? 9150 : tcpPort;
  return info;
}
