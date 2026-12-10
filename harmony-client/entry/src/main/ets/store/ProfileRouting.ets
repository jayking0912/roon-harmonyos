import { AudioCodecChoice, ConnectionMode, ServerProfile } from '../model/Types';

export class RouteCandidate {
  routeType: 'lan' | 'wan' = 'lan';
  baseUrl: string = '';

  constructor(routeType: 'lan' | 'wan', baseUrl: string) {
    this.routeType = routeType;
    this.baseUrl = baseUrl;
  }
}

export function buildDefaultProfile(): ServerProfile {
  const p = new ServerProfile();
  p.id = 'default';
  p.name = 'My Roon Gateway';
  p.lanUrl = '';
  p.wanUrl = '';
  p.bearerToken = '';
  p.homeWifiSsids = [];
  p.preferredMode = 'auto';
  p.audioCodec = 'opus';
  p.enableLocalPlayback = true;
  p.directRoonHost = '';
  p.directRoonPort = 9100;
  p.roonExtensionToken = '';
  p.autoConnect = true;
  return p;
}

export function cloneProfile(src: ServerProfile): ServerProfile {
  const copy = new ServerProfile();
  copy.id = src.id;
  copy.name = src.name;
  copy.lanUrl = src.lanUrl;
  copy.wanUrl = src.wanUrl;
  copy.bearerToken = src.bearerToken;
  copy.homeWifiSsids = [];
  for (let i = 0; i < src.homeWifiSsids.length; i++) {
    copy.homeWifiSsids.push(src.homeWifiSsids[i]);
  }
  copy.preferredMode = src.preferredMode;
  copy.audioCodec = src.audioCodec;
  copy.enableLocalPlayback = src.enableLocalPlayback;
  copy.directRoonHost = src.directRoonHost;
  copy.directRoonPort = src.directRoonPort;
  copy.roonExtensionToken = src.roonExtensionToken;
  copy.autoConnect = src.autoConnect;
  return copy;
}

export function normalizeBaseUrl(raw: string): string {
  const trimmed = raw.trim();
  if (trimmed.length === 0) {
    return '';
  }

  let working = trimmed;
  if (working.toLowerCase().startsWith('ws://')) {
    working = 'http://' + working.substring(5);
  } else if (working.toLowerCase().startsWith('wss://')) {
    working = 'https://' + working.substring(6);
  } else if (!working.toLowerCase().startsWith('http://') && !working.toLowerCase().startsWith('https://')) {
    // Heuristic: default local IPs/ports without scheme to http://, domain names without port to https://
    const isLocalHost = working.startsWith('localhost') || working.startsWith('127.') ||
      working.startsWith('10.') || working.startsWith('192.168.') || working.startsWith('172.') ||
      working.indexOf(':') > 0;
    working = (isLocalHost ? 'http://' : 'https://') + working;
  }

  const schemeIdx = working.indexOf('://');
  if (schemeIdx < 0) {
    return '';
  }
  const scheme = working.substring(0, schemeIdx).toLowerCase();
  let rest = working.substring(schemeIdx + 3);
  if (rest.length === 0) {
    return '';
  }

  // Strip trailing slashes and /api suffix if user pasted a WebSocket endpoint
  while (rest.endsWith('/')) {
    rest = rest.substring(0, rest.length - 1);
  }
  if (rest.endsWith('/api')) {
    rest = rest.substring(0, rest.length - 4);
  }
  while (rest.endsWith('/')) {
    rest = rest.substring(0, rest.length - 1);
  }

  // Validate authority contains no whitespace and at least one host character
  const slashIdx = rest.indexOf('/');
  const authority = slashIdx >= 0 ? rest.substring(0, slashIdx) : rest;
  if (authority.length === 0 || authority.indexOf(' ') >= 0 || authority.indexOf('\t') >= 0) {
    return '';
  }
  return scheme + '://' + rest;
}

export function isValidHttpUrl(raw: string): boolean {
  const norm = normalizeBaseUrl(raw);
  if (norm.length === 0) {
    return false;
  }
  return norm.startsWith('http://') || norm.startsWith('https://');
}

export function validateProfile(profile: ServerProfile): string {
  const lan = normalizeBaseUrl(profile.lanUrl);
  const wan = normalizeBaseUrl(profile.wanUrl);
  if (profile.lanUrl.trim().length > 0 && lan.length === 0) {
    return 'Invalid LAN URL format';
  }
  if (profile.wanUrl.trim().length > 0 && wan.length === 0) {
    return 'Invalid WAN/Public URL format';
  }
  if (lan.length === 0 && wan.length === 0 && profile.directRoonHost.trim().length === 0) {
    return 'Enter at least one Gateway LAN URL, Public WAN URL, or Roon Core Host';
  }
  if ((lan.length > 0 || wan.length > 0) && profile.bearerToken.trim().length === 0) {
    return 'Bearer Token is required when connecting to Companion Gateway';
  }
  if (profile.directRoonPort <= 0 || profile.directRoonPort > 65535) {
    return 'Roon HTTP port must be between 1 and 65535';
  }
  return '';
}

export function parseSsidList(csv: string): string[] {
  const parts = csv.split(',');
  const out: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const clean = parts[i].trim().replace(/^"+|"+$/g, '');
    if (clean.length > 0 && out.indexOf(clean) < 0) {
      out.push(clean);
    }
  }
  return out;
}

export function formatSsidList(ssids: string[]): string {
  return ssids.join(', ');
}

export function isSsidMatch(currentSsid: string, homeSsids: string[]): boolean {
  const cleanCurrent = currentSsid.trim().replace(/^"+|"+$/g, '').toLowerCase();
  if (cleanCurrent.length === 0 || cleanCurrent === '<unknown ssid>' || cleanCurrent === 'unknown') {
    return false;
  }
  for (let i = 0; i < homeSsids.length; i++) {
    const item = homeSsids[i].trim().replace(/^"+|"+$/g, '').toLowerCase();
    if (item.length > 0 && item === cleanCurrent) {
      return true;
    }
  }
  return false;
}

export function selectCandidateRoutes(profile: ServerProfile, currentSsid: string): RouteCandidate[] {
  const lan = normalizeBaseUrl(profile.lanUrl);
  const wan = normalizeBaseUrl(profile.wanUrl);
  const routes: RouteCandidate[] = [];

  const mode: ConnectionMode = profile.preferredMode;
  if (mode === 'lan') {
    if (lan.length > 0) {
      routes.push(new RouteCandidate('lan', lan));
    }
    return routes;
  }
  if (mode === 'wan') {
    if (wan.length > 0) {
      routes.push(new RouteCandidate('wan', wan));
    }
    return routes;
  }

  // Auto mode: prioritize LAN if on configured home Wi-Fi or if no home SSID list is set
  const preferLanFirst = profile.homeWifiSsids.length === 0 || isSsidMatch(currentSsid, profile.homeWifiSsids);
  if (preferLanFirst) {
    if (lan.length > 0) {
      routes.push(new RouteCandidate('lan', lan));
    }
    if (wan.length > 0 && wan !== lan) {
      routes.push(new RouteCandidate('wan', wan));
    }
  } else {
    if (wan.length > 0) {
      routes.push(new RouteCandidate('wan', wan));
    }
    if (lan.length > 0 && lan !== wan) {
      routes.push(new RouteCandidate('lan', lan));
    }
  }
  return routes;
}

/**
 * Decides whether an automatic re-route should replace the current connection.
 * A reconnect is only worthwhile when the active route is unhealthy or when a
 * different (higher priority) candidate became available after a network change.
 */
export function shouldSwitchRoute(
  currentRouteType: string,
  currentBaseUrl: string,
  currentHealthy: boolean,
  candidate: RouteCandidate
): boolean {
  if (!currentHealthy) {
    return true;
  }
  return candidate.routeType !== currentRouteType || candidate.baseUrl !== currentBaseUrl;
}

export function buildHttpUrl(baseUrl: string, path: string, queryParams?: Map<string, string>): string {  const norm = normalizeBaseUrl(baseUrl);
  const cleanPath = path.startsWith('/') ? path : '/' + path;
  let result = norm + cleanPath;
  if (queryParams && queryParams.size > 0) {
    const parts: string[] = [];
    queryParams.forEach((value: string, key: string) => {
      parts.push(encodeURIComponent(key) + '=' + encodeURIComponent(value));
    });
    result += '?' + parts.join('&');
  }
  return result;
}

export function buildWsUrl(baseUrl: string, path: string, token: string, queryParams?: Map<string, string>): string {
  const httpUrl = buildHttpUrl(baseUrl, path, queryParams);
  let wsUrl = httpUrl;
  if (httpUrl.startsWith('https://')) {
    wsUrl = 'wss://' + httpUrl.substring(8);
  } else if (httpUrl.startsWith('http://')) {
    wsUrl = 'ws://' + httpUrl.substring(7);
  }
  if (token.trim().length > 0) {
    const sep = wsUrl.indexOf('?') >= 0 ? '&' : '?';
    wsUrl += sep + 'token=' + encodeURIComponent(token.trim());
  }
  return wsUrl;
}

export function buildImageProxyUrl(baseUrl: string, token: string, imageKey: string, size: number = 400): string {
  if (imageKey.length === 0 || baseUrl.length === 0) {
    return '';
  }
  const params = new Map<string, string>();
  params.set('scale', 'fit');
  params.set('width', size.toString());
  params.set('height', size.toString());
  params.set('format', 'image/jpeg');
  if (token.trim().length > 0) {
    params.set('token', token.trim());
  }
  return buildHttpUrl(baseUrl, '/api/image/' + encodeURIComponent(imageKey), params);
}

export function normalizeCodecChoice(raw: string): AudioCodecChoice {
  const lower = raw.trim().toLowerCase();
  if (lower === 'flac') {
    return 'flac';
  }
  if (lower === 'pcm') {
    return 'pcm';
  }
  return 'opus';
}
