import http from '@ohos.net.http';
import { getBoolean, getString, parseJsonObject } from '../model/JsonHelper';
import { LyricLine, LyricsDocument, parseLrc } from '../model/LyricsModel';

const LYRICS_TIMEOUT_MS: number = 8000;
const LYRICS_CACHE_LIMIT: number = 64;
const LYRICS_PATH: string = '/ohos/lyrics';

class LyricsAuthHeader {
  Authorization: string = '';

  constructor(token: string) {
    this.Authorization = 'Bearer ' + token;
  }
}

/**
 * Parses the gateway's `/ohos/lyrics` response body.
 * Returns null for malformed JSON so callers can distinguish protocol errors from a
 * well-formed "not found" response. `synced` is derived from the parsed timestamps rather
 * than trusting the wire flag, so the flag and the line list can never disagree.
 */
export function parseLyricsDocumentJson(bodyStr: string): LyricsDocument | null {
  const obj = parseJsonObject(bodyStr);
  if (!obj) {
    return null;
  }
  const doc = new LyricsDocument();
  doc.found = getBoolean(obj, 'found', false);
  doc.source = getString(obj, 'source', '');
  doc.plain = getString(obj, 'plain_lyrics', '');

  const syncedRaw = getString(obj, 'synced_lyrics', '');
  if (syncedRaw.trim().length > 0) {
    doc.lines = parseLrc(syncedRaw);
    doc.synced = doc.lines.length > 0;
  } else {
    doc.lines = [];
    doc.synced = false;
  }
  if (!doc.found && (doc.lines.length > 0 || doc.plain.trim().length > 0)) {
    doc.found = true;
  }
  return doc;
}

/** Fetches time-synced or plain lyrics from the Companion Gateway, with an in-memory cache. */
export class LyricsClient {
  private baseUrl: string = '';
  private bearerToken: string = '';
  private cache: Map<string, LyricsDocument> = new Map<string, LyricsDocument>();
  private cacheKeys: string[] = [];

  constructor(baseUrl: string, bearerToken: string) {
    this.baseUrl = baseUrl;
    this.bearerToken = bearerToken;
  }

  /**
   * Looks lyrics up by track identity. Never throws: any transport, HTTP or JSON error
   * resolves to an empty (found=false) document, and only successful responses are cached.
   */
  async fetch(title: string, artist: string, album: string, durationSec: number): Promise<LyricsDocument> {
    if (this.baseUrl.trim().length === 0) {
      return new LyricsDocument();
    }
    const key = buildCacheKey(title, artist, album, durationSec);
    const cached = this.cache.get(key);
    if (cached !== undefined) {
      return cloneDocument(cached);
    }

    const doc = await this.request(title, artist, album, durationSec);
    if (doc === null) {
      return new LyricsDocument();
    }
    this.remember(key, doc);
    return doc;
  }

  clearCache(): void {
    this.cache.clear();
    this.cacheKeys = [];
  }

  private async request(
    title: string,
    artist: string,
    album: string,
    durationSec: number
  ): Promise<LyricsDocument | null> {
    let req: http.HttpRequest | null = null;
    try {
      req = http.createHttp();
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: LYRICS_TIMEOUT_MS,
        readTimeout: LYRICS_TIMEOUT_MS
      };
      const token = this.bearerToken.trim();
      if (token.length > 0) {
        options.header = new LyricsAuthHeader(token);
      }

      const url = this.buildUrl(title, artist, album, durationSec);
      const resp: http.HttpResponse = await req.request(url, options);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        return null;
      }
      const bodyStr: string = typeof resp.result === 'string' ? resp.result : '';
      return parseLyricsDocumentJson(bodyStr);
    } catch (_err) {
      return null;
    } finally {
      if (req !== null) {
        try {
          req.destroy();
        } catch (_err) {}
      }
    }
  }

  private buildUrl(title: string, artist: string, album: string, durationSec: number): string {
    let base = this.baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    const params: string[] = [];
    params.push('title=' + encodeURIComponent(title));
    params.push('artist=' + encodeURIComponent(artist));
    params.push('album=' + encodeURIComponent(album));
    params.push('duration=' + encodeURIComponent(formatDurationSeconds(durationSec)));
    return base + LYRICS_PATH + '?' + params.join('&');
  }

  private remember(key: string, doc: LyricsDocument): void {
    if (this.cache.has(key)) {
      this.cache.set(key, cloneDocument(doc));
      return;
    }
    while (this.cacheKeys.length >= LYRICS_CACHE_LIMIT) {
      const oldest = this.cacheKeys.shift();
      if (oldest === undefined) {
        break;
      }
      this.cache.delete(oldest);
    }
    this.cacheKeys.push(key);
    this.cache.set(key, cloneDocument(doc));
  }
}

function buildCacheKey(title: string, artist: string, album: string, durationSec: number): string {
  return title + '|' + artist + '|' + album + '|' + formatDurationSeconds(durationSec);
}

function formatDurationSeconds(durationSec: number): string {
  if (isNaN(durationSec) || durationSec < 0) {
    return '0';
  }
  return Math.round(durationSec).toString();
}

function cloneDocument(src: LyricsDocument): LyricsDocument {
  const copy = new LyricsDocument();
  copy.found = src.found;
  copy.synced = src.synced;
  copy.plain = src.plain;
  copy.source = src.source;
  copy.lines = [];
  for (let i = 0; i < src.lines.length; i++) {
    const line = new LyricLine();
    line.timeMs = src.lines[i].timeMs;
    line.text = src.lines[i].text;
    copy.lines.push(line);
  }
  return copy;
}
