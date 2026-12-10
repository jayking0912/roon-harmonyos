import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { wifiManager } from '@kit.ConnectivityKit';
import { getBoolean, getNumber, getObject, getObjectArray, getString, getStringArray, JsonObject, parseJsonObject } from '../model/JsonHelper';
import { AudioCodecChoice, ConnectionMode, ServerProfile } from '../model/Types';
import { buildDefaultProfile, cloneProfile, normalizeCodecChoice, selectCandidateRoutes, RouteCandidate } from './ProfileRouting';

const PREF_STORE_NAME = 'roon_harmony_profiles_v1';
const KEY_PROFILES_JSON = 'profiles_json';
const KEY_ACTIVE_PROFILE_ID = 'active_profile_id';
const KEY_SELECTED_ZONE_ID = 'selected_zone_id';
// v2: routing is automatic by default (LAN <-> WAN switches on network changes).
const KEY_SCHEMA_VERSION = 'profiles_schema_version';
const KEY_APP_LANGUAGE = 'app_language';
const KEY_ALBUM_SORT = 'album_sort';
const CURRENT_SCHEMA_VERSION = 2;

export class ServerProfileStore {
  private pref: preferences.Preferences | null = null;
  private profiles: ServerProfile[] = [];
  private activeProfileId: string = 'default';
  private selectedZoneId: string = '';
  private appLanguage: string = 'zh';
  private albumSort: string = 'date_added';

  async init(context: common.Context): Promise<void> {
    try {
      this.pref = await preferences.getPreferences(context, PREF_STORE_NAME);
      const rawProfiles = (await this.pref.get(KEY_PROFILES_JSON, '')) as string;
      const activeId = (await this.pref.get(KEY_ACTIVE_PROFILE_ID, 'default')) as string;
      const zoneId = (await this.pref.get(KEY_SELECTED_ZONE_ID, '')) as string;
      const lang = (await this.pref.get(KEY_APP_LANGUAGE, 'zh')) as string;
      const sort = (await this.pref.get(KEY_ALBUM_SORT, 'date_added')) as string;
      this.appLanguage = lang === 'en' ? 'en' : 'zh';
      this.albumSort = sort.length > 0 ? sort : 'date_added';

      this.profiles = this.decodeProfilesJson(rawProfiles);
      if (this.profiles.length === 0) {
        this.profiles = [buildDefaultProfile()];
        await this.persist();
      }
      this.activeProfileId = activeId.length > 0 ? activeId : this.profiles[0].id;
      this.selectedZoneId = zoneId;
      await this.migrateSchema();
    } catch (_err) {
      if (this.profiles.length === 0) {
        this.profiles = [buildDefaultProfile()];
      }
    }
  }

  // One-time upgrade: older builds could pin a profile to LAN/WAN. Routing is now
  // automatic (LAN first on home Wi-Fi, WAN fallback), so unpin existing profiles once.
  private async migrateSchema(): Promise<void> {
    if (!this.pref) {
      return;
    }
    const rawVersion = (await this.pref.get(KEY_SCHEMA_VERSION, 1)) as number;
    if (rawVersion >= CURRENT_SCHEMA_VERSION) {
      return;
    }
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].preferredMode !== 'auto') {
        this.profiles[i].preferredMode = 'auto';
      }
    }
    await this.pref.put(KEY_SCHEMA_VERSION, CURRENT_SCHEMA_VERSION);
    await this.persist();
  }

  getProfiles(): ServerProfile[] {
    const out: ServerProfile[] = [];
    for (let i = 0; i < this.profiles.length; i++) {
      out.push(cloneProfile(this.profiles[i]));
    }
    return out;
  }

  getActiveProfile(): ServerProfile {
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === this.activeProfileId) {
        return cloneProfile(this.profiles[i]);
      }
    }
    if (this.profiles.length > 0) {
      return cloneProfile(this.profiles[0]);
    }
    return buildDefaultProfile();
  }

  getSelectedZoneId(): string {
    return this.selectedZoneId;
  }

  async setSelectedZoneId(zoneId: string): Promise<void> {
    this.selectedZoneId = zoneId;
    if (!this.pref) {
      return;
    }
    try {
      await this.pref.put(KEY_SELECTED_ZONE_ID, zoneId);
      await this.pref.flush();
    } catch (_err) {
      // Ignore transient preference flush error
    }
  }

  getAppLanguage(): string {
    return this.appLanguage;
  }

  async setAppLanguage(lang: string): Promise<void> {
    this.appLanguage = lang === 'en' ? 'en' : 'zh';
    if (!this.pref) {
      return;
    }
    try {
      await this.pref.put(KEY_APP_LANGUAGE, this.appLanguage);
      await this.pref.flush();
    } catch (_err) {
      // Ignore transient preference flush error
    }
  }

  getAlbumSort(): string {
    return this.albumSort;
  }

  async setAlbumSort(sort: string): Promise<void> {
    this.albumSort = sort;
    if (!this.pref) {
      return;
    }
    try {
      await this.pref.put(KEY_ALBUM_SORT, this.albumSort);
      await this.pref.flush();
    } catch (_err) {
      // Ignore transient preference flush error
    }
  }

  async saveProfile(profile: ServerProfile, setActive: boolean = true): Promise<void> {
    const clean = cloneProfile(profile);
    if (clean.id.trim().length === 0) {
      clean.id = 'profile_' + Date.now().toString();
    }
    let found = false;
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === clean.id) {
        this.profiles[i] = clean;
        found = true;
        break;
      }
    }
    if (!found) {
      this.profiles.push(clean);
    }
    if (setActive) {
      this.activeProfileId = clean.id;
    }
    await this.persist();
  }

  async setActiveProfile(profileId: string): Promise<void> {
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === profileId) {
        this.activeProfileId = profileId;
        await this.persist();
        return;
      }
    }
  }

  async updateRoonExtensionToken(profileId: string, token: string): Promise<void> {
    if (token.length === 0) {
      return;
    }
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === profileId) {
        if (this.profiles[i].roonExtensionToken !== token) {
          this.profiles[i].roonExtensionToken = token;
          await this.persist();
        }
        return;
      }
    }
  }

  async getCurrentWifiSsid(): Promise<string> {
    try {
      if (!wifiManager.isWifiActive()) {
        return '';
      }
      const linked = await wifiManager.getLinkedInfo();
      return linked.ssid ?? '';
    } catch (_err) {
      return '';
    }
  }

  async resolveRoutes(profile: ServerProfile): Promise<RouteCandidate[]> {
    const ssid = await this.getCurrentWifiSsid();
    return selectCandidateRoutes(profile, ssid);
  }

  private async persist(): Promise<void> {
    if (!this.pref) {
      return;
    }
    try {
      const payload = JSON.stringify({
        profiles: this.profiles.map((p: ServerProfile) => this.profileToMap(p))
      });
      await this.pref.put(KEY_PROFILES_JSON, payload);
      await this.pref.put(KEY_ACTIVE_PROFILE_ID, this.activeProfileId);
      await this.pref.flush();
    } catch (_err) {
      // Ignore persistence write error
    }
  }

  private profileToMap(p: ServerProfile): Record<string, Object> {
    return {
      'id': p.id,
      'name': p.name,
      'lanUrl': p.lanUrl,
      'wanUrl': p.wanUrl,
      'bearerToken': p.bearerToken,
      'homeWifiSsids': p.homeWifiSsids,
      'preferredMode': p.preferredMode,
      'audioCodec': p.audioCodec,
      'enableLocalPlayback': p.enableLocalPlayback,
      'directRoonHost': p.directRoonHost,
      'directRoonPort': p.directRoonPort,
      'roonExtensionToken': p.roonExtensionToken,
      'autoConnect': p.autoConnect
    };
  }

  private decodeProfilesJson(raw: string): ServerProfile[] {
    const root = parseJsonObject(raw);
    if (!root) {
      return [];
    }
    const items = getObjectArray(root, 'profiles');
    const result: ServerProfile[] = [];
    for (let i = 0; i < items.length; i++) {
      const item: JsonObject = items[i];
      const p = new ServerProfile();
      p.id = getString(item, 'id', 'profile_' + i.toString());
      p.name = getString(item, 'name', 'Gateway');
      p.lanUrl = getString(item, 'lanUrl', '');
      p.wanUrl = getString(item, 'wanUrl', '');
      p.bearerToken = getString(item, 'bearerToken', '');
      p.homeWifiSsids = getStringArray(item, 'homeWifiSsids');
      const modeStr = getString(item, 'preferredMode', 'auto');
      p.preferredMode = (modeStr === 'lan' || modeStr === 'wan') ? (modeStr as ConnectionMode) : 'auto';
      const codecStr = getString(item, 'audioCodec', 'opus');
      p.audioCodec = normalizeCodecChoice(codecStr) as AudioCodecChoice;
      p.enableLocalPlayback = getBoolean(item, 'enableLocalPlayback', true);
      p.directRoonHost = getString(item, 'directRoonHost', '');
      p.directRoonPort = getNumber(item, 'directRoonPort', 9100);
      p.roonExtensionToken = getString(item, 'roonExtensionToken', '');
      p.autoConnect = getBoolean(item, 'autoConnect', true);
      result.push(p);
    }
    return result;
  }
}
