import { webSocket } from '@kit.NetworkKit';
import {
  getBoolean,
  getNumber,
  getObject,
  getObjectArray,
  getString,
  getStringArray,
  JsonObject,
  parseJsonObject
} from '../model/JsonHelper';
import {
  BrowseItem,
  BrowseListInfo,
  BrowsePageData,
  CoreMeta,
  QueueItem,
  RoonZone,
  ZoneNowPlaying,
  ZoneOutput,
  ZoneSourceControl,
  ZoneVolume
} from '../model/Types';
import { decodeMooBytes, encodeMooMessage, encodeUtf8, MooMessage } from './MooCodec';

export type TransportControlAction = 'play' | 'pause' | 'playpause' | 'stop' | 'previous' | 'next';

interface PendingCallback {
  onMessage: (msg: MooMessage) => void;
  onError: (reason: string) => void;
}

export interface MooSocketEvents {
  onOpen: () => void;
  onMessage: (data: string | ArrayBuffer) => void;
  onClose: () => void;
  onError: (reason: string) => void;
}

export interface MooSocketTransport {
  connect(wsUrl: string, bearerToken: string, events: MooSocketEvents): void;
  send(data: ArrayBuffer): Promise<void>;
  close(): void;
}

export class MooClientCallbacks {
  onReady: (core: CoreMeta) => void = () => {};
  onPairingRequired: (core: CoreMeta) => void = () => {};
  onExtensionToken: (token: string) => void = () => {};
  onZonesUpdated: (zones: RoonZone[]) => void = () => {};
  onQueueUpdated: (queue: QueueItem[]) => void = () => {};
  onDisconnected: (reason: string) => void = () => {};
}

class AuthHeaders {
  Authorization: string = '';

  constructor(token: string) {
    this.Authorization = 'Bearer ' + token;
  }
}

class OhosWebSocketTransport implements MooSocketTransport {
  private ws: webSocket.WebSocket | null = null;

  connect(wsUrl: string, bearerToken: string, events: MooSocketEvents): void {
    this.close();
    const sock = webSocket.createWebSocket();
    this.ws = sock;

    sock.on('open', () => events.onOpen());
    sock.on('message', (_err: Object, data: string | ArrayBuffer) => events.onMessage(data));
    sock.on('close', () => events.onClose());
    sock.on('error', (err: Object) => events.onError(JSON.stringify(err)));

    const opts: webSocket.WebSocketRequestOptions = {};
    if (bearerToken.trim().length > 0) {
      opts.header = new AuthHeaders(bearerToken.trim());
    }
    sock.connect(wsUrl, opts).catch((err: Object) => {
      events.onError(JSON.stringify(err));
    });
  }

  async send(data: ArrayBuffer): Promise<void> {
    if (!this.ws) {
      throw new Error('WebSocket not connected');
    }
    try {
      await this.ws.send(data);
    } catch (err) {
      throw new Error('WebSocket send failed: ' + JSON.stringify(err));
    }
  }

  close(): void {
    if (!this.ws) {
      return;
    }
    try {
      this.ws.off('open');
      this.ws.off('message');
      this.ws.off('close');
      this.ws.off('error');
      this.ws.close();
    } catch (_err) {
      // Ignore close error
    }
    this.ws = null;
  }
}

export class MooClient {
  private transportFactory: () => MooSocketTransport;
  private transport: MooSocketTransport | null = null;
  private reqCounter: number = 1;
  private pending: Map<string, PendingCallback> = new Map<string, PendingCallback>();
  private zonesById: Map<string, RoonZone> = new Map<string, RoonZone>();
  private queueItems: QueueItem[] = [];
  private callbacks: MooClientCallbacks;
  private activeSubscriptionReqId: string = '';
  private activeQueueReqId: string = '';
  private zonesSubscribed: boolean = false;
  private closedExplicitly: boolean = false;
  private extensionToken: string = '';
  private registrationTimerId: number = -1;
  private registrationConfirmed: boolean = false;
  // How long to wait for the core to acknowledge registry/register before assuming
  // the saved extension token is stale and the user must re-authorize in Roon.
  registrationTimeoutMs: number = 4500;

  constructor(callbacks: MooClientCallbacks, transportFactory?: () => MooSocketTransport) {
    this.callbacks = callbacks;
    this.transportFactory = transportFactory ? transportFactory : () => new OhosWebSocketTransport();
  }

  connect(wsUrl: string, bearerToken: string, savedExtensionToken: string): void {
    this.disconnect();
    this.closedExplicitly = false;
    this.extensionToken = savedExtensionToken;
    this.registrationConfirmed = false;

    const sock = this.transportFactory();
    this.transport = sock;

    const events: MooSocketEvents = {
      onOpen: () => {
        this.startHandshake().catch((err: Object) => {
          this.callbacks.onDisconnected('Handshake failed: ' + JSON.stringify(err));
        });
      },
      onMessage: (data: string | ArrayBuffer) => {
        const bytes: Uint8Array = typeof data === 'string' ? encodeUtf8(data) : new Uint8Array(data);
        const msg = decodeMooBytes(bytes);
        if (msg) {
          this.handleIncoming(msg);
        }
      },
      onClose: () => {
        this.clearRegistrationTimer();
        this.rejectAllPending('WebSocket closed');
        if (!this.closedExplicitly) {
          this.callbacks.onDisconnected('MOO connection closed');
        }
      },
      onError: (reason: string) => {
        this.clearRegistrationTimer();
        this.rejectAllPending('WebSocket error');
        if (!this.closedExplicitly) {
          this.callbacks.onDisconnected('MOO error: ' + reason);
        }
      }
    };
    sock.connect(wsUrl, bearerToken, events);
  }

  disconnect(): void {
    this.closedExplicitly = true;
    this.clearRegistrationTimer();
    this.activeSubscriptionReqId = '';
    this.activeQueueReqId = '';
    this.zonesSubscribed = false;
    this.queueItems = [];
    this.rejectAllPending('Disconnected');
    if (this.transport) {
      this.transport.close();
      this.transport = null;
    }
  }

  getZonesSnapshot(): RoonZone[] {
    const out: RoonZone[] = [];
    this.zonesById.forEach((z: RoonZone) => {
      out.push(z);
    });
    return out;
  }

  getQueueSnapshot(): QueueItem[] {
    const out: QueueItem[] = [];
    for (let i = 0; i < this.queueItems.length; i++) {
      out.push(this.queueItems[i]);
    }
    return out;
  }

  async sendControl(zoneOrOutputId: string, action: TransportControlAction): Promise<void> {
    const body = JSON.stringify({
      'zone_or_output_id': zoneOrOutputId,
      'control': action
    });
    await this.requestSingle('com.roonlabs.transport:2/control', body);
  }

  async seekAbsolute(zoneOrOutputId: string, seconds: number): Promise<void> {
    const body = JSON.stringify({
      'zone_or_output_id': zoneOrOutputId,
      'how': 'absolute',
      'seconds': Math.max(0, Math.floor(seconds))
    });
    await this.requestSingle('com.roonlabs.transport:2/seek', body);
  }

  async changeVolume(outputId: string, value: number): Promise<void> {
    const body = JSON.stringify({
      'output_id': outputId,
      'how': 'absolute',
      'value': value
    });
    await this.requestSingle('com.roonlabs.transport:2/change_volume', body);
  }

  subscribeQueue(zoneOrOutputId: string): void {
    if (!this.transport || zoneOrOutputId.length === 0) {
      return;
    }
    if (this.activeQueueReqId.length > 0) {
      this.pending.delete(this.activeQueueReqId);
      const unsubBody = JSON.stringify({ 'subscription_key': 'harmony_queue_1' });
      const hdrs = new Map<string, string>();
      hdrs.set('Request-Id', (this.reqCounter++).toString());
      this.transport.send(encodeMooMessage('REQUEST', 'com.roonlabs.transport:2/unsubscribe_queue', hdrs, unsubBody))
        .catch(() => {});
    }

    const body = JSON.stringify({
      'zone_or_output_id': zoneOrOutputId,
      'max_item_count': 60,
      'subscription_key': 'harmony_queue_1'
    });
    this.activeQueueReqId = this.subscribeStream('com.roonlabs.transport:2/subscribe_queue', body, (msg: MooMessage) => {
      const obj = parseJsonObject(msg.bodyText);
      if (obj) {
        this.applyQueueDelta(obj);
      }
    });
  }

  async transferZone(fromZoneOrOutputId: string, toZoneOrOutputId: string): Promise<void> {
    const body = JSON.stringify({
      'from_zone_or_output_id': fromZoneOrOutputId,
      'to_zone_or_output_id': toZoneOrOutputId
    });
    await this.requestSingle('com.roonlabs.transport:2/transfer_zone', body);
  }

  async playBrowseItem(hierarchy: string, itemKey: string, zoneOrOutputId: string): Promise<void> {
    const body = JSON.stringify({
      'hierarchy': hierarchy,
      'item_key': itemKey,
      'zone_or_output_id': zoneOrOutputId
    });
    await this.requestSingle('com.roonlabs.browse:1/play', body);
  }

  async playFromHere(zoneOrOutputId: string, queueItemId: number): Promise<void> {
    const body = JSON.stringify({
      'zone_or_output_id': zoneOrOutputId,
      'queue_item_id': queueItemId
    });
    await this.requestSingle('com.roonlabs.transport:2/play_from_here', body);
  }

  async browse(
    hierarchy: string,
    zoneOrOutputId: string,
    itemKey: string,
    popAll: boolean = false,
    popLevels: number = 0,
    inputText: string = ''
  ): Promise<BrowsePageData> {
    const payload: Record<string, Object> = {
      'hierarchy': hierarchy
    };
    if (zoneOrOutputId.length > 0) {
      payload['zone_or_output_id'] = zoneOrOutputId;
    }
    if (itemKey.length > 0) {
      payload['item_key'] = itemKey;
    }
    if (popAll) {
      payload['pop_all'] = true;
    }
    if (popLevels > 0) {
      payload['pop_levels'] = popLevels;
    }
    if (inputText.length > 0) {
      payload['input'] = inputText;
    }

    const resp = await this.requestSingle('com.roonlabs.browse:1/browse', JSON.stringify(payload));
    const browseObj = parseJsonObject(resp.bodyText);
    const action = getString(browseObj, 'action', 'none');
    if (action !== 'list') {
      const empty = new BrowsePageData();
      empty.action = action;
      return empty;
    }
    const listObj = getObject(browseObj, 'list');
    const level = getNumber(listObj, 'level', 0);
    return await this.loadBrowseItems(hierarchy, level, 0, 100);
  }

  async loadBrowseItems(hierarchy: string, level: number, offset: number, count: number): Promise<BrowsePageData> {
    const body = JSON.stringify({
      'hierarchy': hierarchy,
      'level': level,
      'offset': offset,
      'count': count
    });
    const resp = await this.requestSingle('com.roonlabs.browse:1/load', body);
    const root = parseJsonObject(resp.bodyText);
    const page = new BrowsePageData();
    page.action = 'list';

    const listObj = getObject(root, 'list');
    const listInfo = new BrowseListInfo();
    listInfo.title = getString(listObj, 'title', hierarchy);
    listInfo.subtitle = getString(listObj, 'subtitle', '');
    listInfo.count = getNumber(listObj, 'count', 0);
    listInfo.level = getNumber(listObj, 'level', level);
    listInfo.imageKey = getString(listObj, 'image_key', '');
    listInfo.hint = getString(listObj, 'hint', '');
    page.list = listInfo;

    const rawItems = getObjectArray(root, 'items');
    for (let i = 0; i < rawItems.length; i++) {
      const rItem = rawItems[i];
      const item = new BrowseItem();
      item.title = getString(rItem, 'title', '');
      item.subtitle = getString(rItem, 'subtitle', '');
      item.imageKey = getString(rItem, 'image_key', '');
      item.itemKey = getString(rItem, 'item_key', '');
      item.hint = getString(rItem, 'hint', '');
      item.action = getString(rItem, 'action', '');
      item.actionType = getString(rItem, 'action_type', '');
      const prompt = getObject(rItem, 'input_prompt');
      if (prompt) {
        item.hasInputPrompt = true;
        item.inputPromptText = getString(prompt, 'prompt', 'Search');
      }
      page.items.push(item);
    }
    return page;
  }

  private async startHandshake(): Promise<void> {
    const infoMsg = await this.requestSingle('com.roonlabs.registry:1/info', undefined);
    const infoObj = parseJsonObject(infoMsg.bodyText);
    const core = new CoreMeta();
    core.coreId = getString(infoObj, 'core_id', '');
    core.displayName = getString(infoObj, 'display_name', 'Roon Core');
    core.displayVersion = getString(infoObj, 'display_version', '');

    if (this.extensionToken.length === 0) {
      this.callbacks.onPairingRequired(core);
    } else {
      // A saved token can be rejected silently: Roon Core just waits for the user to
      // approve the extension and sends no frame back. Surface the authorization
      // prompt instead of leaving the UI stuck on "Resolving route...".
      this.clearRegistrationTimer();
      this.registrationTimerId = setTimeout(() => {
        this.registrationTimerId = -1;
        if (!this.registrationConfirmed) {
          this.callbacks.onPairingRequired(core);
        }
      }, this.registrationTimeoutMs);
    }

    const regPayload: Record<string, Object> = {
      'extension_id': 'com.longshot.roonharmony.remote',
      'display_name': 'Roon Harmony Native',
      'display_version': '1.0.0',
      'publisher': 'Longshot Audio',
      'email': 'support@roonharmony.local',
      'required_services': ['com.roonlabs.transport:2', 'com.roonlabs.browse:1'],
      'optional_services': ['com.roonlabs.image:1']
    };
    if (this.extensionToken.length > 0) {
      regPayload['token'] = this.extensionToken;
    }

    this.subscribeStream('com.roonlabs.registry:1/register', JSON.stringify(regPayload), (msg: MooMessage) => {
      if (msg.name === 'Registered' || msg.verb === 'CONTINUE') {
        this.clearRegistrationTimer();
        this.registrationConfirmed = true;
        const regObj = parseJsonObject(msg.bodyText);
        const token = getString(regObj, 'token', '');
        if (token.length > 0) {
          this.extensionToken = token;
          this.callbacks.onExtensionToken(token);
        }
        this.callbacks.onReady(core);
        if (!this.zonesSubscribed) {
          this.zonesSubscribed = true;
          this.subscribeZones();
        }
      } else if (msg.verb === 'COMPLETE') {
        // Registration was rejected (expired/unknown token). Ask the user to authorize.
        this.clearRegistrationTimer();
        if (!this.registrationConfirmed) {
          this.callbacks.onPairingRequired(core);
        }
      }
    });
  }

  private clearRegistrationTimer(): void {
    if (this.registrationTimerId >= 0) {
      clearTimeout(this.registrationTimerId);
      this.registrationTimerId = -1;
    }
  }

  private subscribeZones(): void {
    const body = JSON.stringify({ 'subscription_key': 'harmony_zones_1' });
    this.activeSubscriptionReqId = this.subscribeStream('com.roonlabs.transport:2/subscribe_zones', body, (msg: MooMessage) => {
      const obj = parseJsonObject(msg.bodyText);
      if (obj) {
        this.applyZonesDelta(obj);
      }
    });
  }

  private applyQueueDelta(obj: JsonObject): void {
    let changed = false;
    const fullItems = getObjectArray(obj, 'items');
    if (fullItems.length > 0 || obj['items'] !== undefined) {
      this.queueItems = [];
      for (let i = 0; i < fullItems.length; i++) {
        this.queueItems.push(this.parseQueueItem(fullItems[i]));
      }
      changed = true;
    }

    const changes = getObjectArray(obj, 'changes');
    for (let i = 0; i < changes.length; i++) {
      const ch = changes[i];
      const op = getString(ch, 'operation', '');
      const idx = Math.max(0, getNumber(ch, 'index', 0));
      if (op === 'remove') {
        const cnt = Math.max(0, getNumber(ch, 'count', 1));
        this.queueItems.splice(idx, cnt);
        changed = true;
      } else if (op === 'insert') {
        const added = getObjectArray(ch, 'items');
        const parsed: QueueItem[] = [];
        for (let j = 0; j < added.length; j++) {
          parsed.push(this.parseQueueItem(added[j]));
        }
        const before = this.queueItems.slice(0, idx);
        const after = this.queueItems.slice(idx);
        this.queueItems = before.concat(parsed).concat(after);
        changed = true;
      }
    }

    if (changed) {
      this.callbacks.onQueueUpdated(this.getQueueSnapshot());
    }
  }

  private parseQueueItem(raw: JsonObject): QueueItem {
    const q = new QueueItem();
    q.queueItemId = getNumber(raw, 'queue_item_id', 0);
    q.lengthSeconds = getNumber(raw, 'length', 0);
    q.imageKey = getString(raw, 'image_key', '');
    const twoLine = getObject(raw, 'two_line');
    const threeLine = getObject(raw, 'three_line');
    const oneLine = getObject(raw, 'one_line');
    q.title = getString(threeLine, 'line1', getString(twoLine, 'line1', getString(oneLine, 'line1', '')));
    q.subtitle = getString(threeLine, 'line2', getString(twoLine, 'line2', ''));
    q.detail = getString(threeLine, 'line3', '');
    return q;
  }

  private applyZonesDelta(obj: JsonObject): void {
    let changed = false;

    const fullZones = getObjectArray(obj, 'zones');
    if (fullZones.length > 0) {
      this.zonesById.clear();
      for (let i = 0; i < fullZones.length; i++) {
        const z = this.parseZone(fullZones[i]);
        if (z.zoneId.length > 0) {
          this.zonesById.set(z.zoneId, z);
        }
      }
      changed = true;
    }

    const added = getObjectArray(obj, 'zones_added');
    for (let i = 0; i < added.length; i++) {
      const z = this.parseZone(added[i]);
      if (z.zoneId.length > 0) {
        this.zonesById.set(z.zoneId, z);
        changed = true;
      }
    }

    const updated = getObjectArray(obj, 'zones_changed');
    for (let i = 0; i < updated.length; i++) {
      const z = this.parseZone(updated[i]);
      if (z.zoneId.length > 0) {
        this.zonesById.set(z.zoneId, z);
        changed = true;
      }
    }

    const removed = getStringArray(obj, 'zones_removed');
    for (let i = 0; i < removed.length; i++) {
      if (this.zonesById.delete(removed[i])) {
        changed = true;
      }
    }

    const seekChanged = getObjectArray(obj, 'zones_seek_changed');
    for (let i = 0; i < seekChanged.length; i++) {
      const entry = seekChanged[i];
      const zid = getString(entry, 'zone_id', '');
      const existing = this.zonesById.get(zid);
      if (existing) {
        existing.seekPosition = getNumber(entry, 'seek_position', existing.seekPosition);
        existing.nowPlaying.seekPosition = existing.seekPosition;
        changed = true;
      }
    }

    if (changed) {
      this.callbacks.onZonesUpdated(this.getZonesSnapshot());
    }
  }

  private parseZone(raw: JsonObject): RoonZone {
    const z = new RoonZone();
    z.zoneId = getString(raw, 'zone_id', '');
    z.displayName = getString(raw, 'display_name', 'Zone');
    z.state = getString(raw, 'state', 'stopped');
    z.seekPosition = getNumber(raw, 'seek_position', 0);
    z.isSeekAllowed = getBoolean(raw, 'is_seek_allowed', false);
    z.isPlayAllowed = getBoolean(raw, 'is_play_allowed', true);
    z.isPauseAllowed = getBoolean(raw, 'is_pause_allowed', false);
    z.isPreviousAllowed = getBoolean(raw, 'is_previous_allowed', false);
    z.isNextAllowed = getBoolean(raw, 'is_next_allowed', false);

    const npObj = getObject(raw, 'now_playing');
    if (npObj) {
      const np = new ZoneNowPlaying();
      np.seekPosition = z.seekPosition;
      np.lengthSeconds = getNumber(npObj, 'length', 0);
      np.imageKey = getString(npObj, 'image_key', '');
      const oneLine = getObject(npObj, 'one_line');
      np.oneLine = getString(oneLine, 'line1', '');
      const twoLine = getObject(npObj, 'two_line');
      np.twoLineTitle = getString(twoLine, 'line1', '');
      np.twoLineSubtitle = getString(twoLine, 'line2', '');
      const threeLine = getObject(npObj, 'three_line');
      np.threeLineTitle = getString(threeLine, 'line1', np.twoLineTitle);
      np.threeLineSubtitle = getString(threeLine, 'line2', np.twoLineSubtitle);
      np.threeLineDetail = getString(threeLine, 'line3', '');
      z.nowPlaying = np;
    }

    const outsRaw = getObjectArray(raw, 'outputs');
    for (let i = 0; i < outsRaw.length; i++) {
      const oRaw = outsRaw[i];
      const out = new ZoneOutput();
      out.outputId = getString(oRaw, 'output_id', '');
      out.zoneId = getString(oRaw, 'zone_id', z.zoneId);
      out.displayName = getString(oRaw, 'display_name', '');
      out.canGroupWithOutputIds = getStringArray(oRaw, 'can_group_with_output_ids');
      const scRaw = getObjectArray(oRaw, 'source_controls');
      for (let s = 0; s < scRaw.length; s++) {
        const scObj = scRaw[s];
        const sc = new ZoneSourceControl();
        sc.controlKey = getString(scObj, 'control_key', '');
        sc.displayName = getString(scObj, 'display_name', '');
        sc.supportsStandby = getBoolean(scObj, 'supports_standby', false);
        sc.status = getString(scObj, 'status', '');
        out.sourceControls.push(sc);
      }
      const vObj = getObject(oRaw, 'volume');
      if (vObj) {
        const vol = new ZoneVolume();
        vol.type = getString(vObj, 'type', 'number');
        vol.min = getNumber(vObj, 'min', 0);
        vol.max = getNumber(vObj, 'max', 100);
        vol.value = getNumber(vObj, 'value', 50);
        vol.step = getNumber(vObj, 'step', 1);
        vol.isMuted = getBoolean(vObj, 'is_muted', false);
        out.volume = vol;
      }
      z.outputs.push(out);
    }
    return z;
  }

  private handleIncoming(msg: MooMessage): void {
    if (msg.verb === 'REQUEST') {
      if (msg.name === 'com.roonlabs.ping:1/ping') {
        const rid = msg.headers.get('Request-Id') ?? '';
        if (rid.length > 0 && this.transport) {
          const hdrs = new Map<string, string>();
          hdrs.set('Request-Id', rid);
          const pong = encodeMooMessage('COMPLETE', 'Success', hdrs);
          this.transport.send(pong).catch(() => {});
        }
      }
      return;
    }

    const rid = msg.headers.get('Request-Id') ?? '';
    const cb = this.pending.get(rid);
    if (!cb) {
      return;
    }
    cb.onMessage(msg);
    if (msg.verb === 'COMPLETE' && rid !== this.activeSubscriptionReqId && rid !== this.activeQueueReqId) {
      this.pending.delete(rid);
    }
  }

  private requestSingle(servicePath: string, jsonBody?: string): Promise<MooMessage> {
    return new Promise<MooMessage>((resolve, reject) => {
      if (!this.transport) {
        reject(new Error('MOO WebSocket not connected'));
        return;
      }
      const rid = (this.reqCounter++).toString();
      const hdrs = new Map<string, string>();
      hdrs.set('Request-Id', rid);

      const cb: PendingCallback = {
        onMessage: (msg: MooMessage) => {
          if (msg.verb === 'COMPLETE') {
            if (msg.name === 'Success' || msg.name === 'Registered') {
              resolve(msg);
            } else {
              reject(new Error('MOO error: ' + msg.name + ' ' + msg.bodyText));
            }
          }
        },
        onError: (reason: string) => {
          reject(new Error(reason));
        }
      };
      this.pending.set(rid, cb);

      const bytes = encodeMooMessage('REQUEST', servicePath, hdrs, jsonBody);
      this.transport.send(bytes).catch((err: Object) => {
        this.pending.delete(rid);
        reject(new Error('Send failed: ' + JSON.stringify(err)));
      });
    });
  }

  private subscribeStream(servicePath: string, jsonBody: string, onEvent: (msg: MooMessage) => void): string {
    if (!this.transport) {
      return '';
    }
    const rid = (this.reqCounter++).toString();
    const hdrs = new Map<string, string>();
    hdrs.set('Request-Id', rid);
    const cb: PendingCallback = {
      onMessage: onEvent,
      onError: () => {}
    };
    this.pending.set(rid, cb);
    const bytes = encodeMooMessage('REQUEST', servicePath, hdrs, jsonBody);
    this.transport.send(bytes).catch(() => {
      this.pending.delete(rid);
    });
    return rid;
  }

  private rejectAllPending(reason: string): void {
    this.pending.forEach((cb: PendingCallback) => {
      cb.onError(reason);
    });
    this.pending.clear();
  }
}
