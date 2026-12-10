/**
 * Deterministic waveform envelope generator.
 *
 * Roon's public MOO/1 API does not expose the core's analysed waveform samples, so the
 * client renders a stable visual envelope derived from the track identity. The same
 * track always produces the same shape, which keeps the seek bar visually consistent
 * across reconnects and screen rotations.
 */
export function buildWaveformAmplitudes(seedKey: string, durationSec: number, count: number = 128): number[] {
  const total = Math.max(16, Math.min(256, Math.floor(count)));
  let state = hashSeed(seedKey + '|' + Math.round(durationSec).toString());
  if (state === 0) {
    state = 1;
  }
  const nextRandom = (): number => {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return state / 4294967296;
  };
  const raw: number[] = [];
  for (let i = 0; i < total; i++) {
    const t = i / (total - 1);
    let envelope = 1;
    if (t < 0.05) {
      envelope = t / 0.05;
    } else if (t > 0.95) {
      envelope = (1 - t) / 0.05;
    }
    const section = 0.5 + 0.5 * Math.abs(Math.sin(t * Math.PI * 3.4));
    const value = (0.16 + nextRandom() * 0.84) * envelope * section;
    raw.push(Math.max(0.06, Math.min(1, value)));
  }
  // Light smoothing keeps the bars organic instead of pure noise.
  for (let pass = 0; pass < 2; pass++) {
    for (let i = 1; i < total - 1; i++) {
      raw[i] = (raw[i - 1] + raw[i] * 2 + raw[i + 1]) / 4;
    }
  }
  return raw;
}

function hashSeed(raw: string): number {
  let h = 2166136261;
  for (let i = 0; i < raw.length; i++) {
    h = h ^ raw.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}
