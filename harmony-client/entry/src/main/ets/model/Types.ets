export type ConnectionMode = 'auto' | 'lan' | 'wan';
export type AudioCodecChoice = 'opus' | 'flac' | 'pcm';
export type ConnectionStatus = 'disconnected' | 'discovering' | 'connecting' | 'pairing_required' | 'connected' | 'error';

export class ServerProfile {
  id: string = 'default';
  name: string = 'Home Gateway';
  lanUrl: string = '';
  wanUrl: string = '';
  bearerToken: string = '';
  homeWifiSsids: string[] = [];
  preferredMode: ConnectionMode = 'auto';
  audioCodec: AudioCodecChoice = 'opus';
  enableLocalPlayback: boolean = true;
  directRoonHost: string = '';
  directRoonPort: number = 9100;
  roonExtensionToken: string = '';
  autoConnect: boolean = true;
}

export class CoreMeta {
  coreId: string = '';
  displayName: string = '';
  displayVersion: string = '';
}

export class ManifestEndpoints {
  mooWs: string = '/api';
  imagePrefix: string = '/api/image/';
  audioControlWs: string = '/ohos/audio/control';
  audioStream: string = '/ohos/audio/stream';
}

export class GatewayManifest {
  gatewayVersion: string = '';
  core: CoreMeta = new CoreMeta();
  coreOnline: boolean = false;
  playerName: string = '';
  audioSource: string = '';
  defaultCodec: AudioCodecChoice = 'opus';
  supportedCodecs: string[] = [];
  streamEpoch: number = 1;
  endpoints: ManifestEndpoints = new ManifestEndpoints();
}

export class ZoneVolume {
  type: string = 'number';
  min: number = 0;
  max: number = 100;
  value: number = 50;
  step: number = 1;
  isMuted: boolean = false;
}

export class ZoneSourceControl {
  controlKey: string = '';
  displayName: string = '';
  supportsStandby: boolean = false;
  status: string = '';
}

export class ZoneOutput {
  outputId: string = '';
  zoneId: string = '';
  displayName: string = '';
  canGroupWithOutputIds: string[] = [];
  volume: ZoneVolume = new ZoneVolume();
  sourceControls: ZoneSourceControl[] = [];
}

export class ZoneNowPlaying {
  oneLine: string = '';
  twoLineTitle: string = '';
  twoLineSubtitle: string = '';
  threeLineTitle: string = '';
  threeLineSubtitle: string = '';
  threeLineDetail: string = '';
  lengthSeconds: number = 0;
  seekPosition: number = 0;
  imageKey: string = '';
}

export class RoonZone {
  zoneId: string = '';
  displayName: string = '';
  state: string = 'stopped';
  seekPosition: number = 0;
  isSeekAllowed: boolean = false;
  isPlayAllowed: boolean = true;
  isPauseAllowed: boolean = false;
  isPreviousAllowed: boolean = false;
  isNextAllowed: boolean = false;
  outputs: ZoneOutput[] = [];
  nowPlaying: ZoneNowPlaying = new ZoneNowPlaying();
}

export class BrowseItem {
  title: string = '';
  subtitle: string = '';
  imageKey: string = '';
  itemKey: string = '';
  hint: string = '';
  action: string = '';
  actionType: string = '';
  hasInputPrompt: boolean = false;
  inputPromptText: string = '';
}

export class BrowseListInfo {
  title: string = '';
  subtitle: string = '';
  count: number = 0;
  level: number = 0;
  imageKey: string = '';
  hint: string = '';
}

export class BrowsePageData {
  action: string = '';
  list: BrowseListInfo = new BrowseListInfo();
  items: BrowseItem[] = [];
}

export class AudioControlEvent {
  type: string = 'state';
  epoch: number = 1;
  paused: boolean = false;
  volume: number = 1.0;
  codec: string = '';
  sampleRate: number = 48000;
  channels: number = 2;
  bits: number = 16;
}

export class EngineTelemetry {
  routeType: string = 'offline';
  activeBaseUrl: string = '';
  status: ConnectionStatus = 'disconnected';
  statusDetail: string = '';
  coreName: string = '';
  coreVersion: string = '';
  localEpoch: number = 1;
  bufferedMs: number = 0;
  underruns: number = 0;
  sampleRate: number = 48000;
  channels: number = 2;
  paused: boolean = false;
  lastInterruptHint: number = 0;
}

export class SoodCoreInfo {
  host: string = '';
  uniqueId: string = '';
  name: string = '';
  displayVersion: string = '';
  serviceId: string = '';
  tcpPort: number = 9150;
  httpPort: number = 9100;
}

export class QueueItem {
  queueItemId: number = 0;
  title: string = '';
  subtitle: string = '';
  detail: string = '';
  lengthSeconds: number = 0;
  imageKey: string = '';
}
