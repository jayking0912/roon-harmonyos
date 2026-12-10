import ohRoonAudio, { AudioEngineStats } from 'liboh_roon_audio.so';

export class AudioEngineBridge {
  private nativeReady: boolean = false;
  private initialized: boolean = false;
  private epoch: number = 1;
  private sampleRate: number = 48000;
  private channels: number = 2;
  private paused: boolean = false;

  constructor() {
    this.nativeReady = ohRoonAudio !== undefined &&
      ohRoonAudio !== null &&
      typeof ohRoonAudio.initEngine === 'function';
  }

  isNativeAvailable(): boolean {
    return this.nativeReady;
  }

  init(sampleRate: number, channels: number, bitsPerSample: number): boolean {
    this.sampleRate = sampleRate > 0 ? sampleRate : 48000;
    this.channels = channels > 0 ? channels : 2;
    this.initialized = true;
    if (this.nativeReady) {
      return ohRoonAudio.initEngine(this.sampleRate, this.channels, bitsPerSample);
    }
    return true;
  }

  pushRohaBytes(data: ArrayBuffer): number {
    if (this.nativeReady && this.initialized) {
      return ohRoonAudio.pushRohaBytes(data);
    }
    return this.epoch;
  }

  flushEpoch(newEpoch: number): void {
    if (newEpoch > this.epoch) {
      this.epoch = newEpoch;
    }
    if (this.nativeReady && this.initialized) {
      ohRoonAudio.flushEpoch(newEpoch);
    }
  }

  setPaused(paused: boolean): boolean {
    this.paused = paused;
    if (this.nativeReady && this.initialized) {
      return ohRoonAudio.setPaused(paused);
    }
    return true;
  }

  setVolume(volume: number): boolean {
    const clamped = Math.max(0.0, Math.min(1.0, volume));
    if (this.nativeReady && this.initialized) {
      return ohRoonAudio.setVolume(clamped);
    }
    return true;
  }

  getStats(): AudioEngineStats {
    if (this.nativeReady && this.initialized) {
      return ohRoonAudio.getStats();
    }
    const fallback: AudioEngineStats = {
      epoch: this.epoch,
      bufferedMs: 0,
      underruns: 0,
      sampleRate: this.sampleRate,
      channels: this.channels,
      paused: this.paused,
      lastInterruptHint: 0,
      deviceChangeReason: 0
    };
    return fallback;
  }

  destroy(): void {
    if (this.nativeReady && this.initialized) {
      ohRoonAudio.destroyEngine();
    }
    this.initialized = false;
  }
}
