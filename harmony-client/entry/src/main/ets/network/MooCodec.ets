export type MooVerb = 'REQUEST' | 'CONTINUE' | 'COMPLETE';

export class MooMessage {
  verb: string = 'REQUEST';
  name: string = '';
  headers: Map<string, string> = new Map<string, string>();
  body: Uint8Array = new Uint8Array(0);
  bodyText: string = '';
}

export function encodeUtf8(str: string): Uint8Array {
  const out: number[] = [];
  for (let i = 0; i < str.length; i++) {
    let code = str.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < str.length) {
      const next = str.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        code = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
        i++;
      }
    }
    if (code <= 0x7f) {
      out.push(code);
    } else if (code <= 0x7ff) {
      out.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code <= 0xffff) {
      out.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    } else {
      out.push(
        0xf0 | (code >> 18),
        0x80 | ((code >> 12) & 0x3f),
        0x80 | ((code >> 6) & 0x3f),
        0x80 | (code & 0x3f)
      );
    }
  }
  return new Uint8Array(out);
}

export function decodeUtf8(bytes: Uint8Array): string {
  let result = '';
  let i = 0;
  while (i < bytes.length) {
    const b0 = bytes[i++];
    if (b0 <= 0x7f) {
      result += String.fromCharCode(b0);
    } else if ((b0 & 0xe0) === 0xc0 && i < bytes.length) {
      const b1 = bytes[i++];
      const cp = ((b0 & 0x1f) << 6) | (b1 & 0x3f);
      result += String.fromCharCode(cp);
    } else if ((b0 & 0xf0) === 0xe0 && i + 1 < bytes.length) {
      const b1 = bytes[i++];
      const b2 = bytes[i++];
      const cp = ((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f);
      result += String.fromCharCode(cp);
    } else if ((b0 & 0xf8) === 0xf0 && i + 2 < bytes.length) {
      const b1 = bytes[i++];
      const b2 = bytes[i++];
      const b3 = bytes[i++];
      let cp = ((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f);
      cp -= 0x10000;
      result += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
    } else {
      result += '\ufffd';
    }
  }
  return result;
}

export function encodeMooMessage(
  verb: MooVerb,
  name: string,
  headers: Map<string, string>,
  jsonBody?: string
): ArrayBuffer {
  const bodyBytes = jsonBody !== undefined && jsonBody.length > 0 ? encodeUtf8(jsonBody) : new Uint8Array(0);
  let headerStr = 'MOO/1 ' + verb + ' ' + name + '\n';

  const keys: string[] = [];
  headers.forEach((_v: string, k: string) => {
    keys.push(k);
  });
  keys.sort();

  let hasContentType = false;
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    if (k === 'Content-Length') {
      continue;
    }
    if (k === 'Content-Type') {
      hasContentType = true;
    }
    const v = headers.get(k);
    if (v !== undefined) {
      headerStr += k + ': ' + v + '\n';
    }
  }
  if (bodyBytes.length > 0) {
    if (!hasContentType) {
      headerStr += 'Content-Type: application/json\n';
    }
    headerStr += 'Content-Length: ' + bodyBytes.length.toString() + '\n';
  }
  headerStr += '\n';

  const headerBytes = encodeUtf8(headerStr);
  const total = new Uint8Array(headerBytes.length + bodyBytes.length);
  total.set(headerBytes, 0);
  if (bodyBytes.length > 0) {
    total.set(bodyBytes, headerBytes.length);
  }
  return total.buffer.slice(0, total.byteLength);
}

export function decodeMooMessage(raw: ArrayBuffer): MooMessage | null {
  return decodeMooBytes(new Uint8Array(raw));
}

export function decodeMooBytes(bytes: Uint8Array): MooMessage | null {
  if (bytes.length < 8) {
    return null;
  }

  // Find header terminator \n\n or \r\n\r\n
  let sepIdx = -1;
  let sepLen = 0;
  for (let i = 0; i <= bytes.length - 2; i++) {
    if (bytes[i] === 0x0a && bytes[i + 1] === 0x0a) {
      sepIdx = i;
      sepLen = 2;
      break;
    }
    if (i <= bytes.length - 4 &&
      bytes[i] === 0x0d && bytes[i + 1] === 0x0a &&
      bytes[i + 2] === 0x0d && bytes[i + 3] === 0x0a) {
      sepIdx = i;
      sepLen = 4;
      break;
    }
  }
  if (sepIdx < 0) {
    return null;
  }

  const headerBlock = decodeUtf8(bytes.slice(0, sepIdx)).replace(/\r\n/g, '\n');
  const lines = headerBlock.split('\n');
  if (lines.length === 0) {
    return null;
  }

  const startLine = lines[0];
  if (!startLine.startsWith('MOO/1 ')) {
    return null;
  }
  const restStart = startLine.substring(6);
  const spaceIdx = restStart.indexOf(' ');
  if (spaceIdx <= 0) {
    return null;
  }
  const verb = restStart.substring(0, spaceIdx);
  const name = restStart.substring(spaceIdx + 1);
  if (verb !== 'REQUEST' && verb !== 'CONTINUE' && verb !== 'COMPLETE') {
    return null;
  }
  if (name.length === 0) {
    return null;
  }

  const headers = new Map<string, string>();
  for (let i = 1; i < lines.length; i++) {
    const line = lines[i];
    if (line.trim().length === 0) {
      continue;
    }
    const colon = line.indexOf(':');
    if (colon <= 0) {
      return null;
    }
    const k = line.substring(0, colon).trim();
    const v = line.substring(colon + 1).trim();
    headers.set(k, v);
  }

  let bodyBytes = bytes.slice(sepIdx + sepLen);
  const clStr = headers.get('Content-Length');
  if (clStr !== undefined) {
    const cl = parseInt(clStr, 10);
    if (isNaN(cl) || cl < 0 || bodyBytes.length < cl) {
      return null;
    }
    bodyBytes = bodyBytes.slice(0, cl);
  }

  const msg = new MooMessage();
  msg.verb = verb;
  msg.name = name;
  msg.headers = headers;
  msg.body = bodyBytes;
  msg.bodyText = bodyBytes.length > 0 ? decodeUtf8(bodyBytes) : '';
  return msg;
}
