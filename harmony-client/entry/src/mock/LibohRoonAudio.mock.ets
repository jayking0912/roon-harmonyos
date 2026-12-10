import { AudioEngineStats } from '../main/cpp/types/liboh_roon_audio/Index';

class MockAudioState {
  epoch: number = 1;
  bufferedMs: number = 0;
  underruns: number = 0;
  sampleRate: number = 48000;
  channels: number = 2;
  paused: boolean = false;
  lastInterruptHint: number = 0;
  deviceChangeReason: number = 0;
}

const mockState = new MockAudioState();

const libohRoonAudioMock: Record<string, Object> = {
  'initEngine': (sampleRate: number, channels: number, _bits: number): boolean => {
    mockState.sampleRate = sampleRate > 0 ? sampleRate : 48000;
    mockState.channels = channels > 0 ? channels : 2;
    return true;
  },
  'pushRohaBytes': (_data: ArrayBuffer): number => {
    mockState.bufferedMs = 120;
    return mockState.epoch;
  },
  'flushEpoch': (newEpoch: number): void => {
    if (newEpoch > mockState.epoch) {
      mockState.epoch = newEpoch;
    }
    mockState.bufferedMs = 0;
  },
  'setPaused': (paused: boolean): boolean => {
    mockState.paused = paused;
    return true;
  },
  'setVolume': (_volume: number): boolean => {
    return true;
  },
  'getStats': (): AudioEngineStats => {
    const out: AudioEngineStats = {
      epoch: mockState.epoch,
      bufferedMs: mockState.bufferedMs,
      underruns: mockState.underruns,
      sampleRate: mockState.sampleRate,
      channels: mockState.channels,
      paused: mockState.paused,
      lastInterruptHint: mockState.lastInterruptHint,
      deviceChangeReason: mockState.deviceChangeReason
    };
    return out;
  },
  'destroyEngine': (): void => {
    mockState.bufferedMs = 0;
  }
};

export default libohRoonAudioMock;
