import { socket } from '@kit.NetworkKit';
import { SoodCoreInfo } from '../model/Types';
import { buildSoodQuery, parseSoodPacket, SOOD_MULTICAST_ADDR, SOOD_PORT, soodPacketToCoreInfo } from './SoodProtocol';

export class SoodClient {
  async discoverCores(timeoutMs: number = 2200): Promise<SoodCoreInfo[]> {
    const discovered = new Map<string, SoodCoreInfo>();
    const udp: socket.UDPSocket = socket.constructUDPSocketInstance();

    return new Promise<SoodCoreInfo[]>((resolve) => {
      let finished: boolean = false;
      const cleanup = () => {
        if (finished) {
          return;
        }
        finished = true;
        try {
          udp.off('message');
          udp.close();
        } catch (_err) {
          // Ignore socket close error
        }
        const out: SoodCoreInfo[] = [];
        discovered.forEach((info: SoodCoreInfo) => {
          out.push(info);
        });
        resolve(out);
      };

      const timer = setTimeout(() => {
        cleanup();
      }, Math.max(400, timeoutMs));

      udp.on('message', (value: socket.SocketMessageInfo) => {
        const pkt = parseSoodPacket(value.message);
        if (!pkt) {
          return;
        }
        const remoteHost: string = value.remoteInfo.address;
        const core = soodPacketToCoreInfo(pkt, remoteHost);
        if (core) {
          const dedupKey = core.uniqueId.length > 0 ? core.uniqueId : (core.host + ':' + core.httpPort.toString());
          discovered.set(dedupKey, core);
        }
      });

      const bindAddr: socket.NetAddress = { address: '0.0.0.0', port: 0, family: 1 };
      udp.bind(bindAddr)
        .then(() => {
          try {
            const extraOpts: socket.UDPExtraOptions = { broadcast: true };
            udp.setExtraOptions(extraOpts);
          } catch (_e) {
            // Best effort broadcast flag
          }
          const tid = Date.now().toString(16);
          const payload = buildSoodQuery(tid);

          const mcastAddr: socket.NetAddress = { address: SOOD_MULTICAST_ADDR, port: SOOD_PORT, family: 1 };
          const mcastOpts: socket.UDPSendOptions = {
            data: payload,
            address: mcastAddr
          };
          udp.send(mcastOpts).catch(() => {});

          const bcastAddr: socket.NetAddress = { address: '255.255.255.255', port: SOOD_PORT, family: 1 };
          const bcastOpts: socket.UDPSendOptions = {
            data: payload,
            address: bcastAddr
          };
          udp.send(bcastOpts).catch(() => {});
        })
        .catch(() => {
          clearTimeout(timer);
          cleanup();
        });
    });
  }
}
