import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { display, font } from '@kit.ArkUI';
import { CarModeView } from '../components/CarModeView';
import { HomeView } from '../components/HomeView';
import { LibraryView } from '../components/LibraryView';
import { NowPlayingView } from '../components/NowPlayingView';
import { QueueView } from '../components/QueueView';
import { SearchView } from '../components/SearchView';
import { ServerConfigSheet } from '../components/ServerConfigSheet';
import { SettingsView } from '../components/SettingsView';
import { SortSheet } from '../components/SortSheet';
import { ZoneSheet } from '../components/ZoneSheet';
import { DeviceIcon } from '../components/DeviceIcon';
import { AvSessionControlDelegate, AvSessionController } from '../media/AvSessionController';
import { BackgroundAudioTask } from '../media/BackgroundAudioTask';
import {
  BrowseItem,
  BrowsePageData,
  EngineTelemetry,
  QueueItem,
  RoonZone,
  ServerProfile,
  SoodCoreInfo
} from '../model/Types';
import { tr } from '../model/I18n';
import { isLocalPlaybackZone, isSystemOutputZone, pickDeviceName } from '../model/DeviceInfo';
import {
  ROON_ACCENT,
  ROON_BG,
  ROON_DIVIDER,
  ROON_FONT,
  ROON_FONT_BOLD,
  ROON_FONT_MEDIUM,
  ROON_SURFACE,
  ROON_SURFACE_ALT,
  ROON_TEXT,
  ROON_TEXT_SECONDARY
} from '../model/Theme';
import { GatewayClient, GatewayClientCallbacks } from '../network/GatewayClient';
import { TransportControlAction } from '../network/MooClient';
import { buildDefaultProfile } from '../store/ProfileRouting';
import { ServerProfileStore } from '../store/ServerProfileStore';
import { HiCarWatcher } from '../media/HiCarWatcher';

@Entry
@Component
struct Index {
  @StorageLink('appLang') appLang: string = 'zh';
  @State activeTab: 'home' | 'library' | 'search' | 'settings' | 'playing' = 'home';
  @State showConfigSheet: boolean = false;
  @State showZoneSheet: boolean = false;
  @State showQueueSheet: boolean = false;
  @State showSortSheet: boolean = false;

  @State telemetry: EngineTelemetry = new EngineTelemetry();
  @State zones: RoonZone[] = [];
  @State selectedZoneId: string = '';
  @State subscribedQueueZoneId: string = '';
  @State queueItems: QueueItem[] = [];
  @State queueLoading: boolean = false;

  @State activeProfile: ServerProfile = buildDefaultProfile();
  @State currentWifiSsid: string = '';
  @State discoveredCores: SoodCoreInfo[] = [];

  @State browseHierarchy: string = 'albums';
  @State browsePage: BrowsePageData = new BrowsePageData();
  @State browseLoading: boolean = false;
  @State browseError: string = '';

  @State homeAlbums: BrowseItem[] = [];
  @State homeLoading: boolean = false;
  @State albumSort: string = 'date_added';

  @State searchResults: BrowseItem[] = [];
  @State searchLoading: boolean = false;
  @State searchHasSearched: boolean = false;

  @State localPaused: boolean = false;
  @State carMode: boolean = false;
  @State wideScreen: boolean = false;
  @State liveSeekSec: number = 0;

  private profileStore: ServerProfileStore = new ServerProfileStore();
  private gateway: GatewayClient | null = null;
  private avSession: AvSessionController = new AvSessionController();
  private bgTask: BackgroundAudioTask = new BackgroundAudioTask();
  private hiCar: HiCarWatcher = new HiCarWatcher();
  private searchItemKey: string = '';
  private libraryChildKeys: Map<string, string> = new Map<string, string>();
  private libraryKeysReady: boolean = false;
  private homeRequested: boolean = false;
  private libraryRequested: boolean = false;
  private seekTimerId: number = -1;
  private lastZoneSeek: number = -1;
  private lastTrackKey: string = '';
  private preferLocalZoneDone: boolean = false;

  aboutToAppear(): void {
    AppStorage.setOrCreate('appLang', 'zh');
    try {
      font.registerFont({ familyName: 'Lato', familySrc: $rawfile('fonts/Lato-Regular.ttf') });
      font.registerFont({ familyName: 'LatoMedium', familySrc: $rawfile('fonts/Lato-Medium.ttf') });
      font.registerFont({ familyName: 'LatoBold', familySrc: $rawfile('fonts/Lato-Bold.ttf') });
    } catch (_err) {
      // Fall back to the system font if custom font registration is unavailable.
    }
    try {
      const info = display.getDefaultDisplaySync();
      const density = info.densityPixels > 0 ? info.densityPixels : 3;
      const widthVp = info.width / (density / 160);
      const heightVp = info.height / (density / 160);
      let carDevice = false;
      try {
        carDevice = deviceInfo.deviceType === 'car';
      } catch (_deviceErr) {
        carDevice = false;
      }
      // Car head units are wide and short (e.g. 1260x600vp). Requiring the short
      // landscape shape keeps tablets and foldables on the touch-first phone layout.
      this.wideScreen = carDevice || (widthVp >= 900 && heightVp <= 760);
      if (this.wideScreen) {
        this.carMode = true;
      }
    } catch (_err) {
      // Fall back to the phone layout when display metrics are unavailable.
    }
    this.hiCar.start((connected: boolean) => {
      if (connected) {
        this.carMode = true;
      }
    });
    this.startPlaybackClock();
    this.bootstrap().catch(() => {});
  }

  aboutToDisappear(): void {
    if (this.seekTimerId >= 0) {
      clearInterval(this.seekTimerId);
      this.seekTimerId = -1;
    }
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    if (ctx) {
      this.bgTask.stop(ctx);
    }
    this.hiCar.stop();
    this.avSession.destroy();
    if (this.gateway) {
      this.gateway.disconnect();
    }
  }

  private async bootstrap(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    if (ctx) {
      await this.profileStore.init(ctx);
      this.selectedZoneId = this.profileStore.getSelectedZoneId();
      this.activeProfile = this.profileStore.getActiveProfile();
      this.currentWifiSsid = await this.profileStore.getCurrentWifiSsid();
      this.appLang = this.profileStore.getAppLanguage();
      this.albumSort = this.profileStore.getAlbumSort();

      const avDelegate = new AvSessionControlDelegate();
      avDelegate.onPlay = () => this.dispatchControl('play');
      avDelegate.onPause = () => this.dispatchControl('pause');
      avDelegate.onStop = () => this.dispatchControl('stop');
      avDelegate.onNext = () => this.dispatchControl('next');
      avDelegate.onPrevious = () => this.dispatchControl('previous');
      avDelegate.onSeekMs = (posMs: number) => {
        const z = this.getSelectedZone();
        if (z && this.gateway) {
          this.gateway.seekZone(z.zoneId, posMs / 1000).catch(() => {});
        }
      };
      await this.avSession.init(ctx, avDelegate);
    }

    const gwCb = new GatewayClientCallbacks();
    gwCb.onTelemetry = (t: EngineTelemetry) => {
      this.telemetry = t;
      const abilityCtx = AppStorage.get<common.UIAbilityContext>('abilityContext');
      if (abilityCtx && t.status === 'connected' && this.activeProfile.enableLocalPlayback) {
        this.bgTask.start(abilityCtx);
      }
      if (t.status === 'connected') {
        this.loadInitialContent();
      }
    };
    gwCb.onZones = (list: RoonZone[]) => {
      this.zones = list;
      if (list.length > 0 && !this.hasZoneId(this.selectedZoneId, list)) {
        this.selectedZoneId = list[0].zoneId;
        this.profileStore.setSelectedZoneId(this.selectedZoneId);
      }
      this.normalizeSelectedZone();
      if (list.length > 0 && !this.preferLocalZoneDone) {
        this.preferLocalZoneIfNeeded();
        // The Slimproto player can register a moment after the Core's zones; retry until seen.
        this.preferLocalZoneDone = this.findLocalZone() !== null;
      }
      const activeZ = this.getSelectedZone();
      if (activeZ && activeZ.zoneId !== this.subscribedQueueZoneId) {
        this.refreshQueueForZone(activeZ.zoneId);
      }
      const artUrl = (activeZ && this.gateway && activeZ.nowPlaying.imageKey.length > 0)
        ? this.gateway.getArtworkUrl(activeZ.nowPlaying.imageKey, 400)
        : '';
      this.avSession.updateFromZone(activeZ, artUrl);
    };
    gwCb.onQueue = (items: QueueItem[]) => {
      this.queueItems = items;
      this.queueLoading = false;
    };
    gwCb.onDiscoveredCores = (cores: SoodCoreInfo[]) => {
      this.discoveredCores = cores;
    };

    const client = new GatewayClient(this.profileStore, gwCb);
    this.gateway = client;
    if (this.activeProfile.autoConnect) {
      client.connectWithProfile(this.activeProfile).catch(() => {});
    } else {
      this.showConfigSheet = true;
    }
  }

  private loadInitialContent(): void {
    if (!this.homeRequested) {
      this.homeRequested = true;
      this.loadHome().catch(() => {});
    }
    if (!this.libraryRequested) {
      this.libraryRequested = true;
      this.loadBrowseRoot('albums').catch(() => {});
    }
  }

  private async loadHome(): Promise<void> {
    if (!this.gateway) {
      return;
    }
    this.homeLoading = true;
    try {
      const page = await this.gateway.browseLibrary('albums', this.selectedZoneId, '', true, 0, '');
      if (page.action === 'list') {
        this.homeAlbums = page.items;
      }
    } catch (_err) {
      this.homeAlbums = [];
    } finally {
      this.homeLoading = false;
    }
  }

  private hasZoneId(id: string, list: RoonZone[]): boolean {
    for (let i = 0; i < list.length; i++) {
      if (list[i].zoneId === id) {
        return true;
      }
    }
    return false;
  }

  private zoneRawDeviceName(zone: RoonZone): string {
    if (zone.outputs.length > 0) {
      const output = zone.outputs[0];
      if (output.sourceControls.length > 0 && output.sourceControls[0].displayName.length > 0) {
        return output.sourceControls[0].displayName;
      }
      if (output.displayName.length > 0) {
        return output.displayName;
      }
    }
    return zone.displayName;
  }

  /**
   * The mobile APK embeds a RAAT endpoint, so its System Output belongs to the phone.
   * Our local endpoint is the gateway's Slimproto zone (RoonOHOSGateway); present it as
   * the phone's System Output and keep the Core host's output clearly separated.
   */
  private zoneDisplayName(zone: RoonZone): string {
    if (isLocalPlaybackZone(zone)) {
      return this.appLang === 'zh' ? 'System Output · 本机' : 'System Output · This phone';
    }
    if (isSystemOutputZone(zone)) {
      return this.appLang === 'zh' ? 'System Output · Core 主机' : 'System Output · Core host';
    }
    return this.zoneRawDeviceName(zone);
  }

  private getSelectedDeviceName(): string {
    const z = this.getSelectedZone();
    return z === null ? '' : this.zoneDisplayName(z);
  }

  private getSelectedRawDeviceName(): string {
    const z = this.getSelectedZone();
    return z === null ? '' : this.zoneRawDeviceName(z);
  }

  private findLocalZone(): RoonZone | null {
    for (let i = 0; i < this.zones.length; i++) {
      if (isLocalPlaybackZone(this.zones[i])) {
        return this.zones[i];
      }
    }
    return null;
  }

  /**
   * A phone should only offer its own System Output. The Core host's System Output is a
   * different zone (the Mac's speakers); hide it from the selector when a local gateway
   * zone is available, matching the original mobile app's per-device view.
   */
  private isHiddenZone(zone: RoonZone): boolean {
    return this.findLocalZone() !== null &&
      !isLocalPlaybackZone(zone) &&
      isSystemOutputZone(zone);
  }

  private getVisibleZones(): RoonZone[] {
    const visible: RoonZone[] = [];
    for (let i = 0; i < this.zones.length; i++) {
      if (!this.isHiddenZone(this.zones[i])) {
        visible.push(this.zones[i]);
      }
    }
    return visible;
  }

  private normalizeSelectedZone(): void {
    const current = this.getSelectedZone();
    if (current !== null && this.isHiddenZone(current)) {
      const local = this.findLocalZone();
      if (local !== null) {
        this.selectedZoneId = local.zoneId;
        this.profileStore.setSelectedZoneId(local.zoneId);
        this.refreshQueueForZone(local.zoneId);
      }
    }
  }

  private preferLocalZoneIfNeeded(): void {
    if (!this.activeProfile.enableLocalPlayback) {
      return;
    }
    const local = this.findLocalZone();
    if (local === null) {
      return;
    }
    const current = this.getSelectedZone();
    if (current === null || (!isLocalPlaybackZone(current) && isSystemOutputZone(current))) {
      this.selectedZoneId = local.zoneId;
      this.profileStore.setSelectedZoneId(local.zoneId);
      this.refreshQueueForZone(local.zoneId);
    }
  }

  private getSelectedOutputLabel(): string {
    const name = this.getSelectedDeviceName();
    if (name.length === 0) {
      return tr(this.appLang, 'output') + ' ▾';
    }
    return name + ' ▾';
  }

  private getSelectedZone(): RoonZone | null {
    for (let i = 0; i < this.zones.length; i++) {
      if (this.zones[i].zoneId === this.selectedZoneId) {
        return this.zones[i];
      }
    }
    return this.zones.length > 0 ? this.zones[0] : null;
  }

  private refreshQueueForZone(zoneId: string): void {
    if (!this.gateway || zoneId.length === 0) {
      return;
    }
    this.subscribedQueueZoneId = zoneId;
    this.queueLoading = true;
    this.gateway.subscribeZoneQueue(zoneId);
  }

  /**
   * Roon only pushes seek_position on state transitions, so the UI would otherwise freeze
   * at 00:00 between transitions. This clock advances locally while the zone is playing and
   * re-syncs whenever the core reports a clearly newer position.
   */
  private startPlaybackClock(): void {
    if (this.seekTimerId >= 0) {
      return;
    }
    this.seekTimerId = setInterval(() => {
      const z = this.getSelectedZone();
      if (!z) {
        return;
      }
      const trackKey = z.nowPlaying.threeLineTitle + '|' + z.nowPlaying.lengthSeconds.toString();
      if (trackKey !== this.lastTrackKey) {
        this.lastTrackKey = trackKey;
        this.liveSeekSec = z.seekPosition;
        this.lastZoneSeek = z.seekPosition;
        return;
      }
      if (Math.abs(z.seekPosition - this.lastZoneSeek) >= 2) {
        this.liveSeekSec = z.seekPosition;
        this.lastZoneSeek = z.seekPosition;
        return;
      }
      if (z.state === 'playing') {
        let next = this.liveSeekSec + 1;
        if (z.nowPlaying.lengthSeconds > 0 && next > z.nowPlaying.lengthSeconds) {
          next = z.nowPlaying.lengthSeconds;
        }
        this.liveSeekSec = next;
      }
    }, 1000);
  }

  private onCarBrowse(hierarchy: string, itemKey: string, popAll: boolean): Promise<BrowsePageData> {
    if (!this.gateway) {
      return Promise.resolve(new BrowsePageData());
    }
    return this.gateway.browseLibrary(hierarchy, this.selectedZoneId, itemKey, popAll, 0, '');
  }

  private async onCarPlayItem(hierarchy: string, itemKey: string): Promise<void> {
    if (!this.gateway || this.selectedZoneId.length === 0) {
      return;
    }
    await this.gateway.playBrowseItem(hierarchy, itemKey, this.selectedZoneId);
  }

  private shouldRedirectToLocal(zone: RoonZone): boolean {
    return this.activeProfile.enableLocalPlayback &&
      this.telemetry.routeType === 'wan' &&
      isSystemOutputZone(zone) &&
      !isLocalPlaybackZone(zone) &&
      this.findLocalZone() !== null;
  }

  private async redirectToLocalAndControl(zone: RoonZone, action: TransportControlAction): Promise<void> {
    if (!this.gateway) {
      return;
    }
    const local = this.findLocalZone();
    if (local === null) {
      await this.gateway.controlZone(zone.zoneId, action);
      return;
    }
    try {
      await this.gateway.transferZone(zone.zoneId, local.zoneId);
      this.selectedZoneId = local.zoneId;
      this.profileStore.setSelectedZoneId(local.zoneId);
      this.refreshQueueForZone(local.zoneId);
      await this.gateway.controlZone(local.zoneId, action);
    } catch (_err) {
      await this.gateway.controlZone(zone.zoneId, action);
    }
  }

  private dispatchControl(action: TransportControlAction): void {
    const z = this.getSelectedZone();
    if (!z || !this.gateway) {
      return;
    }
    if (this.shouldRedirectToLocal(z) &&
      (action === 'play' || (action === 'playpause' && z.state !== 'playing'))) {
      this.redirectToLocalAndControl(z, action).catch(() => {});
      return;
    }
    this.gateway.controlZone(z.zoneId, action).catch(() => {});
  }

  private sorted(items: BrowseItem[]): BrowseItem[] {
    const copy: BrowseItem[] = [];
    for (let i = 0; i < items.length; i++) {
      copy.push(items[i]);
    }
    if (this.albumSort === 'title') {
      copy.sort((a: BrowseItem, b: BrowseItem) => a.title.localeCompare(b.title));
    } else if (this.albumSort === 'artist') {
      copy.sort((a: BrowseItem, b: BrowseItem) => {
        const left = a.subtitle.length > 0 ? a.subtitle : a.title;
        const right = b.subtitle.length > 0 ? b.subtitle : b.title;
        return left.localeCompare(right);
      });
    }
    return copy;
  }

  private browseBase(): string {
    return this.browseHierarchy === 'tracks' ? 'browse' : this.browseHierarchy;
  }

  private async ensureLibraryChildKeys(): Promise<void> {
    if (this.libraryKeysReady || !this.gateway) {
      return;
    }
    try {
      const root = await this.gateway.browseLibrary('browse', this.selectedZoneId, '', true, 0, '');
      let libraryKey = '';
      for (let i = 0; i < root.items.length; i++) {
        if (root.items[i].title.toLowerCase() === 'library') {
          libraryKey = root.items[i].itemKey;
          break;
        }
      }
      if (libraryKey.length === 0) {
        return;
      }
      const page = await this.gateway.browseLibrary('browse', this.selectedZoneId, libraryKey, false, 0, '');
      for (let i = 0; i < page.items.length; i++) {
        const item = page.items[i];
        this.libraryChildKeys.set(item.title.toLowerCase(), item.itemKey);
        if (item.hasInputPrompt && this.searchItemKey.length === 0) {
          this.searchItemKey = item.itemKey;
        }
      }
      this.libraryKeysReady = true;
    } catch (_err) {
      this.libraryKeysReady = false;
    }
  }

  private async loadBrowseRoot(hierarchy: string): Promise<void> {
    if (!this.gateway) {
      return;
    }
    this.browseHierarchy = hierarchy;
    this.browseLoading = true;
    this.browseError = '';
    this.browsePage = new BrowsePageData();
    try {
      if (hierarchy === 'tracks') {
        await this.ensureLibraryChildKeys();
        const tracksKey = this.libraryChildKeys.get('tracks');
        if (tracksKey === undefined || tracksKey.length === 0) {
          this.browseError = tr(this.appLang, 'no_results');
          return;
        }
        const page = await this.gateway.browseLibrary(
          'browse', this.selectedZoneId, tracksKey, false, 0, '');
        if (page.action === 'list') {
          this.browsePage = page;
        } else {
          this.browseError = tr(this.appLang, 'no_results');
        }
        return;
      }
      const page = await this.gateway.browseLibrary(hierarchy, this.selectedZoneId, '', true, 0, '');
      if (page.action === 'list') {
        this.browsePage = page;
      } else {
        this.browseError = tr(this.appLang, 'no_results');
      }
    } catch (_err) {
      this.browseError = tr(this.appLang, 'no_results');
    } finally {
      this.browseLoading = false;
    }
  }

  /**
   * Roon browse lists mix containers (action_type=list) with media actions such as
   * "Play Album" or a single track (action_type=play). The old flow browsed every item
   * and only switched tabs, which made album/track taps look like a no-op.
   */
  private isPlayAction(item: BrowseItem): boolean {
    if (item.actionType === 'play') {
      return true;
    }
    const action = item.action.toLowerCase();
    return action.startsWith('play') || action === 'play now';
  }

  private async playBrowseAction(hierarchy: string, item: BrowseItem): Promise<void> {
    if (!this.gateway) {
      return;
    }
    await this.gateway.playBrowseItem(hierarchy, item.itemKey, this.selectedZoneId);
    this.browseError = '';
    this.activeTab = 'playing';
  }

  private applyLocalVolume(outputId: string, val: number): void {
    let changed = false;
    for (let i = 0; i < this.zones.length; i++) {
      const z = this.zones[i];
      for (let j = 0; j < z.outputs.length; j++) {
        if (z.outputs[j].outputId === outputId) {
          z.outputs[j].volume.value = val;
          changed = true;
        }
      }
    }
    if (changed) {
      this.zones = this.zones.slice();
    }
  }

  private async handleBrowseItem(item: BrowseItem, inputText: string): Promise<void> {
    if (!this.gateway) {
      return;
    }
    this.browseLoading = true;
    this.browseError = '';
    try {
      if (this.isPlayAction(item)) {
        await this.playBrowseAction(this.browseBase(), item);
        return;
      }
      const page = await this.gateway.browseLibrary(
        this.browseBase(), this.selectedZoneId, item.itemKey, false, 0, inputText);
      if (page.action === 'list') {
        this.browsePage = page;
      } else {
        // Leaf tracks sometimes omit action_type; a non-list response means the item
        // answers to the play action rather than opening a child list.
        await this.playBrowseAction(this.browseBase(), item);
      }
    } catch (_err) {
      this.browseError = tr(this.appLang, 'no_results');
    } finally {
      this.browseLoading = false;
    }
  }

  private async handleBrowseBack(levels: number, toTop: boolean): Promise<void> {
    if (!this.gateway) {
      return;
    }
    this.browseLoading = true;
    try {
      const page = await this.gateway.browseLibrary(
        this.browseBase(), this.selectedZoneId, '', toTop, levels, '');
      if (page.action === 'list') {
        this.browsePage = page;
      }
    } catch (_err) {
      this.browseError = tr(this.appLang, 'no_results');
    } finally {
      this.browseLoading = false;
    }
  }

  private openHomeAlbum(item: BrowseItem): void {
    this.activeTab = 'library';
    this.browseHierarchy = 'albums';
    this.browseLoading = true;
    if (!this.gateway) {
      return;
    }
    this.gateway.browseLibrary('albums', this.selectedZoneId, item.itemKey, true, 0, '')
      .then((page: BrowsePageData) => {
        if (page.action === 'list') {
          this.browsePage = page;
        } else {
          this.activeTab = 'playing';
        }
      })
      .catch(() => {})
      .finally(() => {
        this.browseLoading = false;
      });
  }

  private openHomeSection(section: string): void {
    this.activeTab = 'library';
    const hierarchy = section === 'radio' ? 'internet_radio' : section;
    this.loadBrowseRoot(hierarchy).catch(() => {});
  }

  private async ensureSearchItemKey(): Promise<void> {
    if (this.searchItemKey.length > 0) {
      return;
    }
    await this.ensureLibraryChildKeys();
  }

  private async runSearch(query: string): Promise<void> {
    const clean = query.trim();
    if (clean.length === 0 || !this.gateway) {
      return;
    }
    this.searchLoading = true;
    this.searchHasSearched = true;
    try {
      await this.ensureSearchItemKey();
      if (this.searchItemKey.length === 0) {
        this.searchResults = [];
        return;
      }
      const page = await this.gateway.browseLibrary(
        'browse', this.selectedZoneId, this.searchItemKey, false, 0, clean);
      this.searchResults = page.action === 'list' ? page.items : [];
      this.browsePage = new BrowsePageData();
    } catch (_err) {
      this.searchResults = [];
    } finally {
      this.searchLoading = false;
    }
  }

  private openSearchResult(item: BrowseItem): void {
    if (item.hasInputPrompt || !this.gateway) {
      return;
    }
    if (this.isPlayAction(item)) {
      this.browseLoading = true;
      this.playBrowseAction('browse', item)
        .catch(() => {})
        .finally(() => {
          this.browseLoading = false;
        });
      return;
    }
    this.activeTab = 'library';
    this.browseHierarchy = 'browse';
    this.browseLoading = true;
    this.gateway.browseLibrary('browse', this.selectedZoneId, item.itemKey, false, 0, '')
      .then((page: BrowsePageData) => {
        if (page.action === 'list') {
          this.browsePage = page;
        } else {
          this.playBrowseAction('browse', item).catch(() => {});
        }
      })
      .catch(() => {})
      .finally(() => {
        this.browseLoading = false;
      });
  }

  private onLanguageChange(lang: string): void {
    this.appLang = lang;
    this.profileStore.setAppLanguage(lang).catch(() => {});
  }

  private onSortChange(sort: string): void {
    this.albumSort = sort;
    this.showSortSheet = false;
    this.profileStore.setAlbumSort(sort).catch(() => {});
  }

  private localizedStatus(): string {
    const raw = this.telemetry.statusDetail.length > 0 ? this.telemetry.statusDetail : tr(this.appLang, 'disconnected');
    if (this.appLang === 'zh') {
      return raw.replace('(auto)', '（自动）');
    }
    return raw;
  }

  private routeBadgeLabel(): string {
    if (this.telemetry.routeType === 'offline') {
      return 'URL';
    }
    const route = this.telemetry.routeType.toUpperCase();
    if (this.activeProfile.preferredMode === 'auto') {
      return (this.appLang === 'zh' ? '自动 · ' : 'AUTO · ') + route;
    }
    return route;
  }

  private statusBadgeColor(): string {
    if (this.telemetry.status === 'connected') {
      return '#E8F6EF';
    }
    if (this.telemetry.status === 'pairing_required') {
      return '#FDF3E2';
    }
    if (this.telemetry.status === 'error') {
      return '#FBEAEA';
    }
    return ROON_SURFACE_ALT;
  }

  private statusTextColor(): string {
    if (this.telemetry.status === 'connected') {
      return '#2E9E6B';
    }
    if (this.telemetry.status === 'pairing_required') {
      return '#C98A1B';
    }
    if (this.telemetry.status === 'error') {
      return '#C94A4A';
    }
    return ROON_TEXT_SECONDARY;
  }

  @Builder
  private navButton(tab: string, icon: Resource, labelKey: string) {
    Button() {
      Row({ space: 6 }) {
        SymbolGlyph(icon)
          .fontSize(18)
          .fontColor([this.activeTab === tab ? ROON_ACCENT : ROON_TEXT_SECONDARY])
        Text(tr(this.appLang, labelKey))
          .fontSize(12)
          .fontFamily(this.activeTab === tab ? ROON_FONT_MEDIUM : ROON_FONT)
          .fontColor(this.activeTab === tab ? ROON_ACCENT : ROON_TEXT_SECONDARY)
      }
    }
    .layoutWeight(1)
    .height(44)
    .backgroundColor(Color.Transparent)
    .borderRadius(8)
    .onClick(() => {
      this.activeTab = tab as 'home' | 'library' | 'search' | 'settings' | 'playing';
      if (tab === 'home' && this.homeAlbums.length === 0) {
        this.loadHome().catch(() => {});
      }
      if (tab === 'library' && this.browsePage.items.length === 0) {
        this.loadBrowseRoot(this.browseHierarchy).catch(() => {});
      }
    })
  }

  build() {
    Stack() {
      if (this.carMode && !this.showQueueSheet) {
        CarModeView({
          zoneName: this.getSelectedDeviceName(),
          zoneState: this.getSelectedZone()?.state ?? 'stopped',
          trackTitle: this.getSelectedZone()?.nowPlaying.threeLineTitle ?? '',
          artistName: this.getSelectedZone()?.nowPlaying.threeLineSubtitle ?? '',
          albumDetail: this.getSelectedZone()?.nowPlaying.threeLineDetail ?? '',
          artworkUrl: (this.gateway && (this.getSelectedZone()?.nowPlaying.imageKey.length ?? 0) > 0)
            ? this.gateway.getArtworkUrl(this.getSelectedZone()!.nowPlaying.imageKey, 700)
            : '',
          seekSec: this.liveSeekSec,
          durationSec: this.getSelectedZone()?.nowPlaying.lengthSeconds ?? 0,
          isSeekAllowed: this.getSelectedZone()?.isSeekAllowed ?? false,
          volumeValue: (this.getSelectedZone()?.outputs.length ?? 0) > 0
            ? this.getSelectedZone()!.outputs[0].volume.value : 50,
          volumeMin: (this.getSelectedZone()?.outputs.length ?? 0) > 0
            ? this.getSelectedZone()!.outputs[0].volume.min : 0,
          volumeMax: (this.getSelectedZone()?.outputs.length ?? 0) > 0
            ? this.getSelectedZone()!.outputs[0].volume.max : 100,
          hasVolume: (this.getSelectedZone()?.outputs.length ?? 0) > 0,
          connectionLabel: this.telemetry.routeType.toUpperCase() + ' · ' + this.activeProfile.audioCodec.toUpperCase(),
          coreName: this.telemetry.coreName,
          queueItems: this.queueItems,
          gatewayReady: this.telemetry.status === 'connected',
          gatewayBaseUrl: this.telemetry.activeBaseUrl,
          bearerToken: this.activeProfile.bearerToken,
          getImageUrl: (key: string, size: number) => this.gateway ? this.gateway.getArtworkUrl(key, size) : '',
          onBrowse: (hierarchy: string, itemKey: string, popAll: boolean) => this.onCarBrowse(hierarchy, itemKey, popAll),
          onPlayItem: (hierarchy: string, itemKey: string) => this.onCarPlayItem(hierarchy, itemKey),
          onPlayQueueItem: (queueItemId: number) => {
            const z = this.getSelectedZone();
            if (z && this.gateway) {
              this.gateway.playQueueItem(z.zoneId, queueItemId).catch(() => {});
            }
          },
          onTransportControl: (act: TransportControlAction) => this.dispatchControl(act),
          onSeek: (sec: number) => {
            this.liveSeekSec = sec;
            const z = this.getSelectedZone();
            if (z && this.gateway) {
              this.gateway.seekZone(z.zoneId, sec).catch(() => {});
            }
          },
          onVolumeChange: (val: number) => {
            const z = this.getSelectedZone();
            if (z && z.outputs.length > 0 && this.gateway) {
              this.applyLocalVolume(z.outputs[0].outputId, val);
              this.gateway.setZoneVolume(z.outputs[0].outputId, val).catch(() => {});
            }
          },
          onOpenQueue: () => {
            this.showQueueSheet = true;
          },
          onExit: () => {
            this.carMode = false;
          }
        })
      } else if (!this.carMode) {
        Column() {
        // Top bar
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(this.telemetry.coreName.length > 0 ? this.telemetry.coreName : this.activeProfile.name)
              .fontSize(17)
              .fontFamily(ROON_FONT_BOLD)
              .fontColor(ROON_TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.localizedStatus())
              .fontSize(11)
              .fontFamily(ROON_FONT)
              .fontColor(this.statusTextColor())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button() {
            Row({ space: 6 }) {
              DeviceIcon({ deviceName: this.getSelectedRawDeviceName(), iconSize: 20, plain: true })
              Text(this.getSelectedOutputLabel())
                .fontSize(12)
                .fontFamily(ROON_FONT_MEDIUM)
                .fontColor(ROON_TEXT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .height(32)
          .constraintSize({ maxWidth: 170 })
          .padding({ left: 10, right: 10 })
          .backgroundColor(ROON_SURFACE_ALT)
          .borderRadius(8)
          .onClick(() => {
            this.showZoneSheet = true;
          })

          Button(this.routeBadgeLabel())
            .height(32)
            .fontSize(11)
            .fontFamily(ROON_FONT_MEDIUM)
            .backgroundColor(this.statusBadgeColor())
            .fontColor(this.statusTextColor())
            .borderRadius(8)
            .onClick(() => {
              this.showConfigSheet = true;
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        .backgroundColor(ROON_SURFACE)
        .border({ width: { bottom: 1 }, color: ROON_DIVIDER })

        // Content
        Column() {
          if (this.activeTab === 'home') {
            HomeView({
              albums: this.sorted(this.homeAlbums),
              loading: this.homeLoading,
              sort: this.albumSort,
              profileName: this.activeProfile.name,
              getImageUrl: (key: string) => this.gateway ? this.gateway.getArtworkUrl(key, 400) : '',
              onSort: () => {
                this.showSortSheet = true;
              },
              onSeeAll: () => {
                this.activeTab = 'library';
                this.loadBrowseRoot('albums').catch(() => {});
              },
              onOpenAlbum: (item: BrowseItem) => this.openHomeAlbum(item),
              onOpenSection: (section: string) => this.openHomeSection(section)
            })
          } else if (this.activeTab === 'library') {
            LibraryView({
              currentTitle: this.browsePage.list.title,
              currentLevel: this.browsePage.list.level,
              activeHierarchy: this.browseHierarchy,
              items: this.sorted(this.browsePage.items),
              loading: this.browseLoading,
              errorText: this.browseError,
              sort: this.albumSort,
              getImageUrl: (key: string) => this.gateway ? this.gateway.getArtworkUrl(key, 400) : '',
              onSelectHierarchy: (h: string) => {
                this.loadBrowseRoot(h).catch(() => {});
              },
              onTapItem: (item: BrowseItem, inputText: string) => {
                this.handleBrowseItem(item, inputText).catch(() => {});
              },
              onGoBack: () => {
                this.handleBrowseBack(1, false).catch(() => {});
              },
              onGoHome: () => {
                this.handleBrowseBack(0, true).catch(() => {});
              },
              onSort: () => {
                this.showSortSheet = true;
              }
            })
          } else if (this.activeTab === 'search') {
            SearchView({
              results: this.searchResults,
              loading: this.searchLoading,
              hasSearched: this.searchHasSearched,
              getImageUrl: (key: string) => this.gateway ? this.gateway.getArtworkUrl(key, 200) : '',
              onSearch: (query: string) => {
                this.runSearch(query).catch(() => {});
              },
              onTapItem: (item: BrowseItem) => this.openSearchResult(item)
            })
          } else if (this.activeTab === 'playing') {
            NowPlayingView({
              zoneName: this.getSelectedZone()?.displayName ?? tr(this.appLang, 'no_zone'),
              zoneState: this.getSelectedZone()?.state ?? 'stopped',
              trackTitle: this.getSelectedZone()?.nowPlaying.threeLineTitle ?? '',
              artistName: this.getSelectedZone()?.nowPlaying.threeLineSubtitle ?? '',
              albumDetail: this.getSelectedZone()?.nowPlaying.threeLineDetail ?? '',
              artworkUrl: (this.gateway && (this.getSelectedZone()?.nowPlaying.imageKey.length ?? 0) > 0)
                ? this.gateway.getArtworkUrl(this.getSelectedZone()!.nowPlaying.imageKey, 500)
                : '',
              seekSec: this.liveSeekSec,
              durationSec: this.getSelectedZone()?.nowPlaying.lengthSeconds ?? 0,
              isSeekAllowed: this.getSelectedZone()?.isSeekAllowed ?? false,
              volumeValue: (this.getSelectedZone()?.outputs.length ?? 0) > 0
                ? this.getSelectedZone()!.outputs[0].volume.value : 50,
              volumeMin: (this.getSelectedZone()?.outputs.length ?? 0) > 0
                ? this.getSelectedZone()!.outputs[0].volume.min : 0,
              volumeMax: (this.getSelectedZone()?.outputs.length ?? 0) > 0
                ? this.getSelectedZone()!.outputs[0].volume.max : 100,
              hasVolume: (this.getSelectedZone()?.outputs.length ?? 0) > 0,
              routeType: this.telemetry.routeType,
              localEnabled: this.activeProfile.enableLocalPlayback,
              localCodec: this.activeProfile.audioCodec,
              sampleRate: this.telemetry.sampleRate,
              channels: this.telemetry.channels,
              bufferedMs: this.telemetry.bufferedMs,
              underruns: this.telemetry.underruns,
              localPaused: this.localPaused,
              onTransportControl: (act: TransportControlAction) => this.dispatchControl(act),
              onSeek: (sec: number) => {
                this.liveSeekSec = sec;
                const z = this.getSelectedZone();
                if (z && this.gateway) {
                  this.gateway.seekZone(z.zoneId, sec).catch(() => {});
                }
              },
              onVolumeChange: (val: number) => {
                const z = this.getSelectedZone();
                if (z && z.outputs.length > 0 && this.gateway) {
                  this.applyLocalVolume(z.outputs[0].outputId, val);
                  this.gateway.setZoneVolume(z.outputs[0].outputId, val).catch(() => {});
                }
              },
              onToggleLocalMute: () => {
                this.localPaused = !this.localPaused;
                if (this.gateway) {
                  this.gateway.setLocalPaused(this.localPaused);
                }
              },
              onOpenQueue: () => {
                this.showQueueSheet = true;
              }
            })
          } else {
            SettingsView({
              profile: this.activeProfile,
              telemetry: this.telemetry,
              sort: this.albumSort,
              onLangChange: (lang: string) => this.onLanguageChange(lang),
              onSortChange: (sort: string) => this.onSortChange(sort),
              onOpenServerSettings: () => {
                this.showConfigSheet = true;
              },
              carModeAvailable: this.wideScreen,
              onOpenCarMode: () => {
                if (this.wideScreen) {
                  this.carMode = true;
                }
              }
            })
          }
        }
        .layoutWeight(1)
        .width('100%')

        // Mini player above the tab bar
        if (this.activeTab !== 'playing' && this.zones.length > 0 && this.getSelectedZone() !== null) {
          this.miniPlayer()
        }

        // Bottom navigation
        Row({ space: 4 }) {
          this.navButton('home', $r('sys.symbol.house'), 'home')
          this.navButton('library', $r('sys.symbol.grid'), 'library')
          this.navButton('search', $r('sys.symbol.magnifyingglass'), 'search')
          this.navButton('settings', $r('sys.symbol.gearshape'), 'settings')
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 4, bottom: 8 })
        .backgroundColor(ROON_SURFACE)
        .border({ width: { top: 1 }, color: ROON_DIVIDER })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(ROON_BG)
      }

      if (this.showZoneSheet) {
        ZoneSheet({
          zones: this.getVisibleZones(),
          selectedZoneId: this.selectedZoneId,
          onSelectZone: (zid: string) => {
            this.selectedZoneId = zid;
            this.profileStore.setSelectedZoneId(zid);
            this.refreshQueueForZone(zid);
            this.showZoneSheet = false;
          },
          onVolumeChange: (outputId: string, val: number) => {
            this.applyLocalVolume(outputId, val);
            if (this.gateway) {
              this.gateway.setZoneVolume(outputId, val).catch(() => {});
            }
          },
          onClose: () => {
            this.showZoneSheet = false;
          }
        })
      }

      if (this.showConfigSheet) {
        ServerConfigSheet({
          profileId: this.activeProfile.id,
          initialName: this.activeProfile.name,
          initialLanUrl: this.activeProfile.lanUrl,
          initialWanUrl: this.activeProfile.wanUrl,
          initialToken: this.activeProfile.bearerToken,
          initialSsidsCsv: this.activeProfile.homeWifiSsids.join(', '),
          initialMode: this.activeProfile.preferredMode,
          initialCodec: this.activeProfile.audioCodec,
          initialEnableLocal: this.activeProfile.enableLocalPlayback,
          initialDirectHost: this.activeProfile.directRoonHost,
          initialDirectPort: this.activeProfile.directRoonPort,
          extensionToken: this.activeProfile.roonExtensionToken,
          currentWifiSsid: this.currentWifiSsid,
          discoveredCores: this.discoveredCores,
          onScanCores: () => {
            if (this.gateway) {
              this.gateway.discoverLanCores().catch(() => {});
            }
          },
          onSaveAndConnect: (savedProfile: ServerProfile) => {
            this.activeProfile = savedProfile;
            this.showConfigSheet = false;
            this.profileStore.saveProfile(savedProfile, true).then(() => {
              if (this.gateway) {
                this.gateway.connectWithProfile(savedProfile).catch(() => {});
              }
            }).catch(() => {});
          },
          onCancel: () => {
            this.showConfigSheet = false;
          }
        })
      }

      if (this.showQueueSheet) {
        QueueView({
          zoneName: this.getSelectedDeviceName().length > 0 ? this.getSelectedDeviceName() : tr(this.appLang, 'no_zone'),
          items: this.queueItems,
          loading: this.queueLoading,
          getImageUrl: (key: string) => this.gateway ? this.gateway.getArtworkUrl(key, 160) : '',
          onPlayQueueItem: (queueItemId: number) => {
            const z = this.getSelectedZone();
            if (z && this.gateway) {
              this.gateway.playQueueItem(z.zoneId, queueItemId).then(() => {
                this.showQueueSheet = false;
                this.activeTab = 'playing';
              }).catch(() => {});
            }
          },
          onRefreshQueue: () => {
            const z = this.getSelectedZone();
            if (z) {
              this.refreshQueueForZone(z.zoneId);
            }
          },
          onClose: () => {
            this.showQueueSheet = false;
          }
        })
      }

      if (this.showSortSheet) {
        SortSheet({
          current: this.albumSort,
          onSelect: (sort: string) => this.onSortChange(sort),
          onClose: () => {
            this.showSortSheet = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ROON_BG)
  }

  @Builder
  private miniPlayer() {
    Row({ space: 10 }) {
      if (this.getSelectedZone() !== null && this.getSelectedZone()!.nowPlaying.imageKey.length > 0) {
        Image(this.gateway ? this.gateway.getArtworkUrl(this.getSelectedZone()!.nowPlaying.imageKey, 120) : '')
          .width(42)
          .height(42)
          .borderRadius(4)
          .objectFit(ImageFit.Cover)
      } else {
        Stack() {
          SymbolGlyph($r('sys.symbol.music'))
            .fontSize(18)
            .fontColor([ROON_TEXT_SECONDARY])
        }
        .width(42)
        .height(42)
        .borderRadius(4)
        .backgroundColor(ROON_SURFACE_ALT)
      }

      Column({ space: 2 }) {
        Text(this.getSelectedZone()!.nowPlaying.threeLineTitle.length > 0
          ? this.getSelectedZone()!.nowPlaying.threeLineTitle
          : tr(this.appLang, 'nothing_playing'))
          .fontSize(13)
          .fontFamily(ROON_FONT_MEDIUM)
          .fontColor(ROON_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.getSelectedZone()!.nowPlaying.threeLineSubtitle)
          .fontSize(11)
          .fontFamily(ROON_FONT)
          .fontColor(ROON_TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.activeTab = 'playing';
      })

      Button() {
        SymbolGlyph(this.getSelectedZone()!.state === 'playing' ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
          .fontSize(22)
          .fontColor([ROON_TEXT])
      }
      .width(40)
      .height(40)
      .backgroundColor(Color.Transparent)
      .onClick(() => this.dispatchControl('playpause'))

      Button() {
        SymbolGlyph($r('sys.symbol.list_bullet'))
          .fontSize(20)
          .fontColor([ROON_TEXT_SECONDARY])
      }
      .width(36)
      .height(40)
      .backgroundColor(Color.Transparent)
      .onClick(() => {
        this.showQueueSheet = true;
      })
    }
    .width('100%')
    .padding({ left: 14, right: 10, top: 8, bottom: 8 })
    .backgroundColor(ROON_SURFACE)
    .border({ width: { top: 1 }, color: ROON_DIVIDER })
  }
}
