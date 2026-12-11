import { http, webSocket } from '@kit.NetworkKit';
import { AudioEngineBridge } from '../media/AudioEngineBridge';
import { getBoolean, getNumber, getObject, getString, getStringArray, parseJsonObject } from '../model/JsonHelper';
import {
  AudioControlEvent,
  BrowsePageData,
  CoreMeta,
  EngineTelemetry,
  GatewayManifest,
  QueueItem,
  RoonZone,
  ServerProfile,
  SoodCoreInfo
} from '../model/Types';
import {
  buildHttpUrl,
  buildImageProxyUrl,
  buildWsUrl,
  cloneProfile,
  normalizeCodecChoice,
  RouteCandidate,
  shouldSwitchRoute
} from '../store/ProfileRouting';
import { ServerProfileStore } from '../store/ServerProfileStore';
import { MooClient, MooClientCallbacks, TransportControlAction } from './MooClient';
import { NetworkWatcher } from './NetworkWatcher';
import { SoodClient } from './SoodClient';

export class GatewayClientCallbacks {
  onTelemetry: (telemetry: EngineTelemetry) => void = () => {};
  onZones: (zones: RoonZone[]) => void = () => {};
  onQueue: (queue: QueueItem[]) => void = () => {};
  onDiscoveredCores: (cores: SoodCoreInfo[]) => void = () => {};
}

class GatewayAuthHeader {
  Authorization: string = '';

  constructor(token: string) {
    this.Authorization = 'Bearer ' + token;
  }
}

export function parseManifestJson(bodyStr: string): GatewayManifest | null {
  const obj = parseJsonObject(bodyStr);
  if (!obj) {
    return null;
  }
  const manifest = new GatewayManifest();
  manifest.gatewayVersion = getString(obj, 'gateway_version', '');
  manifest.coreOnline = getBoolean(obj, 'core_online', false);
  manifest.playerName = getString(obj, 'player_name', 'Roon Harmony');
  manifest.audioSource = getString(obj, 'audio_source', 'slimproto');
  manifest.defaultCodec = normalizeCodecChoice(getString(obj, 'default_codec', 'opus'));
  manifest.supportedCodecs = getStringArray(obj, 'supported_codecs');
  manifest.streamEpoch = getNumber(obj, 'stream_epoch', 1);

  const coreObj = getObject(obj, 'core');
  if (coreObj) {
    manifest.core.coreId = getString(coreObj, 'core_id', '');
    manifest.core.displayName = getString(coreObj, 'display_name', '');
    manifest.core.displayVersion = getString(coreObj, 'display_version', '');
  }
  const epObj = getObject(obj, 'endpoints');
  if (epObj) {
    manifest.endpoints.mooWs = getString(epObj, 'moo_ws', '/api');
    manifest.endpoints.imagePrefix = getString(epObj, 'image_prefix', '/api/image/');
    manifest.endpoints.audioControlWs = getString(epObj, 'audio_control_ws', '/ohos/audio/control');
    manifest.endpoints.audioStream = getString(epObj, 'audio_stream', '/ohos/audio/stream');
  }
  return manifest;
}

export function parseControlEventJson(raw: string, fallbackEpoch: number): AudioControlEvent | null {
  const obj = parseJsonObject(raw);
  if (!obj) {
    return null;
  }
  const ev = new AudioControlEvent();
  ev.type = getString(obj, 'type', 'state');
  ev.epoch = getNumber(obj, 'epoch', fallbackEpoch);
  ev.paused = getBoolean(obj, 'paused', false);
  ev.volume = getNumber(obj, 'volume', 1.0);
  ev.codec = getString(obj, 'codec', '');
  ev.sampleRate = getNumber(obj, 'sample_rate', 48000);
  ev.channels = getNumber(obj, 'channels', 2);
  ev.bits = getNumber(obj, 'bits', 16);
  return ev;
}

export class GatewayClient {
  private profileStore: ServerProfileStore;
  private callbacks: GatewayClientCallbacks;
  private sood: SoodClient = new SoodClient();
  private moo: MooClient;
  private netWatcher: NetworkWatcher = new NetworkWatcher();
  private audioEngine: AudioEngineBridge = new AudioEngineBridge();

  private activeProfile: ServerProfile | null = null;
  private activeBaseUrl: string = '';
  private activeRouteType: string = 'offline';
  private isDirectCoreOnly: boolean = false;
  private coreMeta: CoreMeta = new CoreMeta();

  private audioCtrlWs: webSocket.WebSocket | null = null;
  private audioStreamWs: webSocket.WebSocket | null = null;
  private statsTimer: number = -1;
  private reconnectTimer: number = -1;
  private reconnectDelayMs: number = 2000;
  private lastConnectAttemptMs: number = 0;
  private autoSwitchInProgress: boolean = false;
  private lanProbeTimer: number = -1;
  private lanProbeIntervalMs: number = 15000;
  private manualDisconnect: boolean = false;
  private engineInitialized: boolean = false;
  private localControlPauseOverride: boolean = false;
  private currentEpoch: number = 1;
  private connectionState: EngineTelemetry = new EngineTelemetry();

  constructor(profileStore: ServerProfileStore, callbacks: GatewayClientCallbacks) {
    this.profileStore = profileStore;
    this.callbacks = callbacks;

    const mooCb = new MooClientCallbacks();
    mooCb.onReady = (core: CoreMeta) => {
      this.coreMeta = core;
      this.connectionState.status = 'connected';
      this.connectionState.coreName = core.displayName;
      this.connectionState.coreVersion = core.displayVersion;
      this.connectionState.statusDetail = this.activeRouteType.toUpperCase() +
        (this.activeProfile !== null && this.activeProfile.preferredMode === 'auto' ? ' (auto)' : '');
      this.reconnectDelayMs = 2000;
      this.emitTelemetry();
      this.scheduleLanFailbackProbe();
    };
    mooCb.onPairingRequired = (core: CoreMeta) => {
      this.coreMeta = core;
      this.connectionState.status = 'pairing_required';
      this.connectionState.coreName = core.displayName;
      this.connectionState.coreVersion = core.displayVersion;
      this.connectionState.statusDetail = 'Authorize "Roon Harmony Native" in Roon -> Settings -> Extensions';
      this.emitTelemetry();
    };
    mooCb.onExtensionToken = (token: string) => {
      if (this.activeProfile) {
        this.activeProfile.roonExtensionToken = token;
        this.profileStore.updateRoonExtensionToken(this.activeProfile.id, token);
      }
    };
    mooCb.onZonesUpdated = (zones: RoonZone[]) => {
      this.callbacks.onZones(zones);
    };
    mooCb.onQueueUpdated = (queue: QueueItem[]) => {
      this.callbacks.onQueue(queue);
    };
    mooCb.onDisconnected = (reason: string) => {
      if (!this.manualDisconnect) {
        this.connectionState.status = 'error';
        this.connectionState.statusDetail = reason;
        this.emitTelemetry();
        this.scheduleReconnect();
      }
    };

    this.moo = new MooClient(mooCb);
  }

  async connectWithProfile(profile: ServerProfile): Promise<void> {
    this.disconnect();
    this.manualDisconnect = false;
    this.activeProfile = cloneProfile(profile);
    this.lastConnectAttemptMs = Date.now();
    this.connectionState.status = 'connecting';
    this.connectionState.statusDetail = 'Resolving route...';
    this.emitTelemetry();
    if (this.activeProfile.preferredMode === 'auto') {
      this.netWatcher.start(() => {
        this.onNetworkChanged();
      });
    }

    const routes: RouteCandidate[] = profile.bearerToken.trim().length > 0
      ? await this.profileStore.resolveRoutes(profile)
      : [];

    for (let i = 0; i < routes.length; i++) {
      const candidate: RouteCandidate = routes[i];
      try {
        const manifest = await this.fetchManifest(candidate.baseUrl, profile.bearerToken);
        this.activeBaseUrl = candidate.baseUrl;
        this.activeRouteType = candidate.routeType;
        this.isDirectCoreOnly = false;
        this.coreMeta = manifest.core;
        this.currentEpoch = manifest.streamEpoch > 0 ? manifest.streamEpoch : 1;

        this.connectionState.routeType = candidate.routeType;
        this.connectionState.activeBaseUrl = candidate.baseUrl;
        this.connectionState.coreName = manifest.core.displayName;
        this.connectionState.coreVersion = manifest.core.displayVersion;
        this.emitTelemetry();

        const mooWsUrl = buildWsUrl(candidate.baseUrl, manifest.endpoints.mooWs, profile.bearerToken);
        this.moo.connect(mooWsUrl, profile.bearerToken, profile.roonExtensionToken);

        if (profile.enableLocalPlayback) {
          this.startLocalAudioPipeline(candidate.baseUrl, profile);
        }
        return;
      } catch (_err) {
        // Try next route candidate
      }
    }

    // Fallback to direct Roon Core MOO/1 on LAN if configured or discovered via SOOD
    let directHost = profile.directRoonHost.trim();
    let directPort = profile.directRoonPort > 0 ? profile.directRoonPort : 9100;
    if (directHost.length === 0 && profile.preferredMode !== 'wan') {
      this.connectionState.status = 'discovering';
      this.connectionState.statusDetail = 'Searching LAN via SOOD...';
      this.emitTelemetry();
      const cores = await this.sood.discoverCores(2000);
      this.callbacks.onDiscoveredCores(cores);
      if (cores.length > 0) {
        directHost = cores[0].host;
        directPort = cores[0].httpPort;
      }
    }

    if (directHost.length > 0 && profile.preferredMode !== 'wan') {
      this.activeBaseUrl = 'http://' + directHost + ':' + directPort.toString();
      this.activeRouteType = 'direct-lan';
      this.isDirectCoreOnly = true;
      this.connectionState.routeType = 'direct-lan';
      this.connectionState.activeBaseUrl = this.activeBaseUrl;
      this.emitTelemetry();

      const wsUrl = 'ws://' + directHost + ':' + directPort.toString() + '/api';
      this.moo.connect(wsUrl, '', profile.roonExtensionToken);
      return;
    }

    this.connectionState.status = 'error';
    this.connectionState.statusDetail = 'No reachable Gateway or Roon Core found';
    this.emitTelemetry();
    this.scheduleReconnect();
  }

  disconnect(): void {
    this.manualDisconnect = true;
    this.clearTimers();
    this.clearLanProbe();
    this.netWatcher.stop();
    this.moo.disconnect();
    this.stopLocalAudioPipeline();
    this.activeBaseUrl = '';
    this.activeRouteType = 'offline';
    this.connectionState.status = 'disconnected';
    this.connectionState.routeType = 'offline';
    this.connectionState.statusDetail = 'Disconnected';
    this.emitTelemetry();
  }

  async discoverLanCores(): Promise<SoodCoreInfo[]> {
    const cores = await this.sood.discoverCores(2200);
    this.callbacks.onDiscoveredCores(cores);
    return cores;
  }

  async controlZone(zoneOrOutputId: string, action: TransportControlAction): Promise<void> {
    await this.moo.sendControl(zoneOrOutputId, action);
  }

  async seekZone(zoneOrOutputId: string, seconds: number): Promise<void> {
    await this.moo.seekAbsolute(zoneOrOutputId, seconds);
  }

  async setZoneVolume(outputId: string, value: number): Promise<void> {
    await this.moo.changeVolume(outputId, value);
  }

  subscribeZoneQueue(zoneOrOutputId: string): void {
    this.moo.subscribeQueue(zoneOrOutputId);
  }

  async playQueueItem(zoneOrOutputId: string, queueItemId: number): Promise<void> {
    await this.moo.playFromHere(zoneOrOutputId, queueItemId);
  }

  async playBrowseItem(hierarchy: string, itemKey: string, zoneOrOutputId: string): Promise<void> {
    await this.moo.playBrowseItem(hierarchy, itemKey, zoneOrOutputId);
  }

  async transferZone(fromZoneOrOutputId: string, toZoneOrOutputId: string): Promise<void> {
    await this.moo.transferZone(fromZoneOrOutputId, toZoneOrOutputId);
  }

  async browseLibrary(
    hierarchy: string,
    zoneOrOutputId: string,
    itemKey: string,
    popAll: boolean = false,
    popLevels: number = 0,
    inputText: string = ''
  ): Promise<BrowsePageData> {
    return await this.moo.browse(hierarchy, zoneOrOutputId, itemKey, popAll, popLevels, inputText);
  }

  getArtworkUrl(imageKey: string, size: number = 400): string {
    if (imageKey.length === 0 || this.activeBaseUrl.length === 0) {
      return '';
    }
    const token = (!this.isDirectCoreOnly && this.activeProfile) ? this.activeProfile.bearerToken : '';
    return buildImageProxyUrl(this.activeBaseUrl, token, imageKey, size);
  }

  setLocalPaused(paused: boolean): void {
    this.localControlPauseOverride = paused;
    if (this.engineInitialized) {
      this.audioEngine.setPaused(paused);
    }
    this.emitTelemetry();
  }

  setLocalVolume(volume01: number): void {
    if (this.engineInitialized) {
      this.audioEngine.setVolume(volume01);
    }
  }

  private async fetchManifest(baseUrl: string, token: string): Promise<GatewayManifest> {
    const req: http.HttpRequest = http.createHttp();
    const url = buildHttpUrl(baseUrl, '/ohos/manifest');
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 4000,
      readTimeout: 4000,
      header: new GatewayAuthHeader(token.trim())
    };
    try {
      const resp: http.HttpResponse = await req.request(url, options);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error('HTTP ' + resp.responseCode.toString());
      }
      const bodyStr: string = typeof resp.result === 'string' ? resp.result : '';
      const manifest = parseManifestJson(bodyStr);
      if (!manifest) {
        throw new Error('Invalid manifest JSON');
      }
      return manifest;
    } catch (err) {
      if (err instanceof Error) {
        throw err;
      }
      throw new Error('HTTP request failed: ' + JSON.stringify(err));
    } finally {
      req.destroy();
    }
  }

  private startLocalAudioPipeline(baseUrl: string, profile: ServerProfile): void {
    this.stopLocalAudioPipeline();
    this.audioEngine.init(48000, 2, 16);
    this.engineInitialized = true;

    const opts: webSocket.WebSocketRequestOptions = {};
    if (profile.bearerToken.trim().length > 0) {
      opts.header = new GatewayAuthHeader(profile.bearerToken.trim());
    }

    const ctrlUrl = buildWsUrl(baseUrl, '/ohos/audio/control', profile.bearerToken);
    const ctrlWs = webSocket.createWebSocket();
    this.audioCtrlWs = ctrlWs;
    ctrlWs.on('message', (_err: Object, payload: string | ArrayBuffer) => {
      if (typeof payload !== 'string') {
        return;
      }
      const ev = parseControlEventJson(payload, this.currentEpoch);
      if (!ev) {
        return;
      }
      if (ev.type === 'flush' || ev.epoch > this.currentEpoch) {
        this.currentEpoch = ev.epoch;
        this.audioEngine.flushEpoch(ev.epoch);
      }
      if (!this.localControlPauseOverride) {
        this.audioEngine.setPaused(ev.paused);
      }
      this.audioEngine.setVolume(ev.volume);
    });
    ctrlWs.connect(ctrlUrl, opts).catch(() => {});

    const q = new Map<string, string>();
    q.set('codec', profile.audioCodec);
    const streamUrl = buildWsUrl(baseUrl, '/ohos/audio/stream', profile.bearerToken, q);
    const streamWs = webSocket.createWebSocket();
    this.audioStreamWs = streamWs;
    streamWs.on('message', (_err: Object, data: string | ArrayBuffer) => {
      if (typeof data !== 'string' && data.byteLength > 0) {
        this.audioEngine.pushRohaBytes(data);
      }
    });
    streamWs.connect(streamUrl, opts).catch(() => {});

    this.statsTimer = setInterval(() => {
      this.emitTelemetry();
    }, 500);
  }

  private stopLocalAudioPipeline(): void {
    if (this.statsTimer >= 0) {
      clearInterval(this.statsTimer);
      this.statsTimer = -1;
    }
    if (this.audioCtrlWs) {
      try {
        this.audioCtrlWs.off('message');
        this.audioCtrlWs.close();
      } catch (_e) {}
      this.audioCtrlWs = null;
    }
    if (this.audioStreamWs) {
      try {
        this.audioStreamWs.off('message');
        this.audioStreamWs.close();
      } catch (_e) {}
      this.audioStreamWs = null;
    }
    if (this.engineInitialized) {
      this.audioEngine.destroy();
      this.engineInitialized = false;
    }
  }

  private emitTelemetry(): void {
    if (this.engineInitialized) {
      const st = this.audioEngine.getStats();
      this.connectionState.localEpoch = st.epoch;
      this.connectionState.bufferedMs = st.bufferedMs;
      this.connectionState.underruns = st.underruns;
      this.connectionState.sampleRate = st.sampleRate;
      this.connectionState.channels = st.channels;
      this.connectionState.paused = st.paused;
      this.connectionState.lastInterruptHint = st.lastInterruptHint;
    }
    const snapshot = new EngineTelemetry();
    snapshot.routeType = this.connectionState.routeType;
    snapshot.activeBaseUrl = this.connectionState.activeBaseUrl;
    snapshot.status = this.connectionState.status;
    snapshot.statusDetail = this.connectionState.statusDetail;
    snapshot.coreName = this.connectionState.coreName;
    snapshot.coreVersion = this.connectionState.coreVersion;
    snapshot.localEpoch = this.connectionState.localEpoch;
    snapshot.bufferedMs = this.connectionState.bufferedMs;
    snapshot.underruns = this.connectionState.underruns;
    snapshot.sampleRate = this.connectionState.sampleRate;
    snapshot.channels = this.connectionState.channels;
    snapshot.paused = this.connectionState.paused;
    snapshot.lastInterruptHint = this.connectionState.lastInterruptHint;
    this.callbacks.onTelemetry(snapshot);
  }

  private clearTimers(): void {
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }

  private clearLanProbe(): void {
    if (this.lanProbeTimer >= 0) {
      clearTimeout(this.lanProbeTimer);
      this.lanProbeTimer = -1;
    }
  }

  // While streaming over WAN, poll the LAN route in the background so the app
  // returns to the fast local link as soon as the home network is reachable again.
  private scheduleLanFailbackProbe(): void {
    this.clearLanProbe();
    if (this.manualDisconnect || this.activeProfile === null || this.activeProfile.preferredMode !== 'auto') {
      return;
    }
    if (this.activeRouteType !== 'wan') {
      return;
    }
    this.lanProbeTimer = setTimeout(() => {
      this.lanProbeTimer = -1;
      this.probeLanFailback().catch(() => {}).finally(() => {
        this.scheduleLanFailbackProbe();
      });
    }, this.lanProbeIntervalMs);
  }

  private async probeLanFailback(): Promise<void> {
    if (this.manualDisconnect || this.activeProfile === null || this.connectionState.status !== 'connected') {
      return;
    }
    if (this.activeRouteType !== 'wan') {
      return;
    }
    const profile = cloneProfile(this.activeProfile);
    const routes = await this.profileStore.resolveRoutes(profile);
    if (routes.length === 0 || routes[0].routeType !== 'lan') {
      return;
    }
    const healthy = await this.probeGatewayHealth(routes[0].baseUrl);
    if (!healthy || this.manualDisconnect || this.connectionState.status !== 'connected') {
      return;
    }
    // LAN is preferred again and reachable: switch back automatically.
    this.connectWithProfile(profile).catch(() => {});
  }

  private async probeGatewayHealth(baseUrl: string): Promise<boolean> {
    const req: http.HttpRequest = http.createHttp();
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 1500,
      readTimeout: 1500
    };
    try {
      const resp: http.HttpResponse = await req.request(buildHttpUrl(baseUrl, '/healthz'), options);
      return resp.responseCode >= 200 && resp.responseCode < 300;
    } catch (_err) {
      return false;
    } finally {
      req.destroy();
    }
  }

  private scheduleReconnect(): void {
    this.clearTimers();
    if (this.manualDisconnect || !this.activeProfile) {
      return;
    }
    const profileToRetry = cloneProfile(this.activeProfile);
    const delay = this.reconnectDelayMs;
    this.reconnectDelayMs = Math.min(15000, this.reconnectDelayMs * 2);
    this.reconnectTimer = setTimeout(() => {
      if (!this.manualDisconnect) {
        this.connectWithProfile(profileToRetry).catch(() => {});
      }
    }, delay);
  }

  private onNetworkChanged(): void {
    if (this.manualDisconnect || this.activeProfile === null || this.activeProfile.preferredMode !== 'auto') {
      return;
    }
    // Ignore the netAvailable burst emitted while a connection attempt is still settling.
    if (this.connectionState.status === 'connecting' && Date.now() - this.lastConnectAttemptMs < 4000) {
      return;
    }
    if (this.autoSwitchInProgress) {
      return;
    }
    this.autoSwitchInProgress = true;
    this.tryAutoSwitch().catch(() => {}).finally(() => {
      this.autoSwitchInProgress = false;
    });
  }

  private async tryAutoSwitch(): Promise<void> {
    if (this.activeProfile === null) {
      return;
    }
    const profile = cloneProfile(this.activeProfile);
    const routes = await this.profileStore.resolveRoutes(profile);
    if (routes.length === 0) {
      return;
    }
    const best = routes[0];
    const healthy = this.connectionState.status === 'connected';
    if (!shouldSwitchRoute(this.activeRouteType, this.activeBaseUrl, healthy, best)) {
      return;
    }
    // A better route is available (or the current one is unhealthy): reconnect automatically.
    this.connectWithProfile(profile).catch(() => {});
  }
}
