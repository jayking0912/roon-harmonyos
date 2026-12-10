export interface AudioEngineStats {
  epoch: number;
  bufferedMs: number;
  underruns: number;
  sampleRate: number;
  channels: number;
  paused: boolean;
  lastInterruptHint: number;
  deviceChangeReason: number;
}

export const initEngine: (sampleRate: number, channels: number, bitsPerSample: number) => boolean;
export const pushRohaBytes: (data: ArrayBuffer) => number;
export const flushEpoch: (newEpoch: number) => void;
export const setPaused: (paused: boolean) => boolean;
export const setVolume: (volume: number) => boolean;
export const getStats: () => AudioEngineStats;
export const destroyEngine: () => void;
