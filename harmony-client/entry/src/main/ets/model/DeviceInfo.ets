import { RoonZone } from './Types';

/**
 * Roon's public API does not expose a device icon, so we infer a device class from the
 * output / source-control names the core reports ("DiningRoom", "System Output",
 * "RoonOHOSGateway", "Apple TV", ...). The inferred kind drives a small icon and keeps
 * otherwise-identically named "Unnamed" zones distinguishable.
 */
export function inferDeviceKind(deviceName: string): string {
  const lower = deviceName.trim().toLowerCase();
  if (lower.length === 0) {
    return 'speaker';
  }
  if (lower.indexOf('iphone') >= 0 || lower.indexOf('android') >= 0 || lower.indexOf('phone') >= 0 ||
    lower.indexOf('roonohos') >= 0 || lower.indexOf('harmony') >= 0) {
    return 'phone';
  }
  if (lower.indexOf('ipad') >= 0 || lower.indexOf('tablet') >= 0) {
    return 'tablet';
  }
  if (lower.indexOf('tv') >= 0 || lower.indexOf('display') >= 0 || lower.indexOf('projector') >= 0) {
    return 'tv';
  }
  if (lower.indexOf('mac') >= 0 || lower.indexOf('pc') >= 0 || lower.indexOf('computer') >= 0 ||
    lower.indexOf('windows') >= 0 || lower.indexOf('system output') >= 0 || lower.indexOf('coreaudio') >= 0) {
    return 'computer';
  }
  return 'speaker';
}

export function deviceEmoji(kind: string): string {
  switch (kind) {
    case 'phone':
      return '📱';
    case 'tablet':
      return '📲';
    case 'computer':
      return '💻';
    case 'tv':
      return '📺';
    default:
      return '🔊';
  }
}

/**
 * Best human-readable device name for a zone: prefer the output's source-control name
 * ("DiningRoom", "System Output"), then the output display name, then the zone name.
 */
export function pickDeviceName(zone: RoonZone): string {
  for (let i = 0; i < zone.outputs.length; i++) {
    const output = zone.outputs[i];
    if (output.sourceControls.length > 0 && output.sourceControls[0].displayName.trim().length > 0) {
      return output.sourceControls[0].displayName.trim();
    }
    if (output.displayName.trim().length > 0 && output.displayName.trim().toLowerCase() !== 'unnamed') {
      return output.displayName.trim();
    }
  }
  return zone.displayName.trim().length > 0 ? zone.displayName.trim() : 'Unknown output';
}

export function isLocalPlaybackZone(zone: RoonZone): boolean {
  for (let i = 0; i < zone.outputs.length; i++) {
    const output = zone.outputs[i];
    if (output.sourceControls.length > 0 &&
      output.sourceControls[0].displayName.toLowerCase().indexOf('roonohos') >= 0) {
      return true;
    }
    if (output.displayName.toLowerCase().indexOf('roonohos') >= 0) {
      return true;
    }
  }
  return false;
}

/** True when the zone reports the generic "System Output" device name. */
export function isSystemOutputZone(zone: RoonZone): boolean {
  return pickDeviceName(zone).toLowerCase().indexOf('system output') >= 0;
}
