/**
 * LRC lyrics parsing.
 *
 * Supports the common LRC dialect served by public lyric providers: `[mm:ss.xx]` and
 * `[mm:ss.xxx]` timestamps (one or more per line), `[ar:]` / `[ti:]` style metadata tags,
 * and a global `[offset:+/-ms]` adjustment. Timestamps are converted to whole milliseconds.
 *
 * Offset semantics follow the adjusted-timestamp convention: the offset is added to every
 * timestamp, so a positive value delays the line and a negative value advances it.
 */

export class LyricLine {
  timeMs: number = 0;
  text: string = '';
}

export class LyricsDocument {
  found: boolean = false;
  synced: boolean = false;
  lines: LyricLine[] = [];
  plain: string = '';
  source: string = '';
}

/**
 * Parses an LRC document into time-sorted lines. Metadata tags, empty lyric lines and
 * duplicate (time, text) pairs are dropped. CRLF and lone CR line endings are accepted.
 */
export function parseLrc(raw: string): LyricLine[] {
  const normalized = raw.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const rows: string[] = normalized.split('\n');
  // A single offset tag applies to the whole document, regardless of where it appears.
  const offsetMs = findOffsetMs(rows);
  const parsed: LyricLine[] = [];

  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    let cursor = 0;
    const times: number[] = [];
    // Timestamps and metadata tags form a prefix; stop at the first non-tag character.
    while (cursor < row.length && row.charAt(cursor) === '[') {
      const close = row.indexOf(']', cursor + 1);
      if (close < 0) {
        break;
      }
      const tag = row.substring(cursor + 1, close);
      const timeMs = parseTimeTag(tag);
      if (timeMs >= 0) {
        times.push(timeMs);
      }
      cursor = close + 1;
    }
    if (times.length === 0) {
      continue;
    }
    const text = row.substring(cursor).trim();
    if (text.length === 0) {
      continue;
    }
    for (let t = 0; t < times.length; t++) {
      const line = new LyricLine();
      line.timeMs = Math.round(times[t] + offsetMs);
      line.text = text;
      parsed.push(line);
    }
  }

  parsed.sort((a: LyricLine, b: LyricLine): number => a.timeMs - b.timeMs);

  const unique: LyricLine[] = [];
  for (let i = 0; i < parsed.length; i++) {
    const line = parsed[i];
    if (unique.length > 0) {
      const prev = unique[unique.length - 1];
      if (prev.timeMs === line.timeMs && prev.text === line.text) {
        continue;
      }
    }
    unique.push(line);
  }
  return unique;
}

/**
 * Index of the last line whose timestamp is at or before `positionMs`.
 * Returns -1 when the position precedes the first line, and clamps to the
 * last index once the position passes the end of the document.
 * Assumes `lines` is sorted ascending by time (as produced by parseLrc).
 */
export function activeLineIndex(lines: LyricLine[], positionMs: number): number {
  if (lines.length === 0) {
    return -1;
  }
  if (positionMs < lines[0].timeMs) {
    return -1;
  }
  let low = 0;
  let high = lines.length - 1;
  let result = 0;
  while (low <= high) {
    const mid = Math.floor((low + high) / 2);
    if (lines[mid].timeMs <= positionMs) {
      result = mid;
      low = mid + 1;
    } else {
      high = mid - 1;
    }
  }
  return result;
}

/** Parses `mm:ss`, `mm:ss.x`, `mm:ss.xx` or `mm:ss.xxx` into milliseconds (-1 when invalid). */
function parseTimeTag(tag: string): number {
  const colon = tag.indexOf(':');
  if (colon <= 0 || colon === tag.length - 1) {
    return -1;
  }
  const minutesStr = tag.substring(0, colon);
  let secondsStr = tag.substring(colon + 1);
  let fractionStr = '';
  const dot = secondsStr.indexOf('.');
  if (dot >= 0) {
    fractionStr = secondsStr.substring(dot + 1);
    secondsStr = secondsStr.substring(0, dot);
  }
  if (!isDigits(minutesStr) || !isDigits(secondsStr)) {
    return -1;
  }
  if (fractionStr.length > 0 && !isDigits(fractionStr)) {
    return -1;
  }
  const minutes = Number(minutesStr);
  const seconds = Number(secondsStr);
  if (isNaN(minutes) || isNaN(seconds)) {
    return -1;
  }
  let fractionMs = 0;
  if (fractionStr.length > 0) {
    fractionMs = Math.round(Number(fractionStr) * 1000 / Math.pow(10, fractionStr.length));
  }
  return Math.round(minutes * 60000 + seconds * 1000 + fractionMs);
}

/** Finds the last valid `[offset:+/-ms]` tag; invalid tags leave the offset unchanged. */
function findOffsetMs(rows: string[]): number {
  let offsetMs = 0;
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    let cursor = 0;
    while (cursor < row.length && row.charAt(cursor) === '[') {
      const close = row.indexOf(']', cursor + 1);
      if (close < 0) {
        break;
      }
      const tag = row.substring(cursor + 1, close);
      if (tag.toLowerCase().startsWith('offset:')) {
        const value = Number(tag.substring(7).trim());
        if (!isNaN(value)) {
          offsetMs = Math.round(value);
        }
      }
      cursor = close + 1;
    }
  }
  return offsetMs;
}

function isDigits(raw: string): boolean {
  if (raw.length === 0) {
    return false;
  }
  for (let i = 0; i < raw.length; i++) {
    const code = raw.charCodeAt(i);
    if (code < 48 || code > 57) {
      return false;
    }
  }
  return true;
}
