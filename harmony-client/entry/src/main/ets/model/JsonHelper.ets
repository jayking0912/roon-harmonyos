export type JsonObject = Record<string, Object>;

export function parseJsonObject(raw: string): JsonObject | null {
  try {
    const trimmed = raw.trim();
    if (trimmed.length === 0 || !trimmed.startsWith('{')) {
      return null;
    }
    const parsed = JSON.parse(trimmed) as Object | null;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return null;
    }
    return parsed as JsonObject;
  } catch (_err) {
    return null;
  }
}

export function getString(obj: JsonObject | null, key: string, fallback: string = ''): string {
  if (!obj) {
    return fallback;
  }
  const v = obj[key];
  if (typeof v === 'string') {
    return v;
  }
  return fallback;
}

export function getNumber(obj: JsonObject | null, key: string, fallback: number = 0): number {
  if (!obj) {
    return fallback;
  }
  const v = obj[key];
  if (typeof v === 'number' && !isNaN(v)) {
    return v;
  }
  if (typeof v === 'string') {
    const n = Number(v);
    if (!isNaN(n)) {
      return n;
    }
  }
  return fallback;
}

export function getBoolean(obj: JsonObject | null, key: string, fallback: boolean = false): boolean {
  if (!obj) {
    return fallback;
  }
  const v = obj[key];
  if (typeof v === 'boolean') {
    return v;
  }
  return fallback;
}

export function getObject(obj: JsonObject | null, key: string): JsonObject | null {
  if (!obj) {
    return null;
  }
  const v = obj[key];
  if (v !== null && v !== undefined && typeof v === 'object' && !Array.isArray(v)) {
    return v as JsonObject;
  }
  return null;
}

export function getObjectArray(obj: JsonObject | null, key: string): JsonObject[] {
  if (!obj) {
    return [];
  }
  const v = obj[key];
  if (!Array.isArray(v)) {
    return [];
  }
  const arr = v as Object[];
  const out: JsonObject[] = [];
  for (let i = 0; i < arr.length; i++) {
    const item = arr[i];
    if (item !== null && item !== undefined && typeof item === 'object' && !Array.isArray(item)) {
      out.push(item as JsonObject);
    }
  }
  return out;
}

export function getStringArray(obj: JsonObject | null, key: string): string[] {
  if (!obj) {
    return [];
  }
  const v = obj[key];
  if (!Array.isArray(v)) {
    return [];
  }
  const arr = v as Object[];
  const out: string[] = [];
  for (let i = 0; i < arr.length; i++) {
    const item = arr[i];
    if (typeof item === 'string') {
      out.push(item);
    }
  }
  return out;
}
