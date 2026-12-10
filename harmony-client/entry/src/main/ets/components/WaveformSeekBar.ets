import { buildWaveformAmplitudes } from '../model/WaveformModel';
import { ROON_ACCENT, ROON_TEXT, ROON_WAVE_UNPLAYED } from '../model/Theme';

/**
 * Roon-style waveform seek bar.
 *
 * Roon's public MOO/1 API does not expose the core's stored waveform samples
 * (verified: zone/queue payloads only carry image_key), so this component renders a
 * deterministic, track-stable waveform derived from the track metadata. It still gives
 * the same visual seek affordance: played bars are highlighted, the rest stay dim, and
 * tap / horizontal drag seeks.
 */
@Component
export struct WaveformSeekBar {
  @Prop durationSec: number = 0;
  @Prop @Watch('onProgressChanged') seekSec: number = 0;
  @Prop isSeekAllowed: boolean = false;
  @Prop dark: boolean = false;
  @Prop @Watch('onSeedChanged') seedKey: string = '';

  onSeek: (sec: number) => void = () => {};

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasW: number = 0;
  private canvasH: number = 56;
  private amps: number[] = [];
  private dragging: boolean = false;
  private dragSec: number = 0;

  aboutToAppear(): void {
    this.regenerate();
  }

  private onSeedChanged(): void {
    this.regenerate();
    this.draw();
  }

  private onProgressChanged(): void {
    this.draw();
  }

  private regenerate(): void {
    this.amps = buildWaveformAmplitudes(this.seedKey, this.durationSec, 128);
  }

  private sampleAmp(index: number, barCount: number): number {
    if (this.amps.length === 0) {
      return 0.3;
    }
    const pos = (index / Math.max(1, barCount - 1)) * (this.amps.length - 1);
    const lo = Math.floor(pos);
    const hi = Math.min(this.amps.length - 1, lo + 1);
    const frac = pos - lo;
    return this.amps[lo] * (1 - frac) + this.amps[hi] * frac;
  }

  private currentSec(): number {
    return this.dragging ? this.dragSec : this.seekSec;
  }

  private draw(): void {
    if (this.canvasW <= 0) {
      return;
    }
    const w = this.canvasW;
    const h = this.canvasH;
    this.ctx.clearRect(0, 0, w, h);
    const barCount = Math.max(36, Math.min(120, Math.floor(w / 4)));
    const gap = 2;
    const barW = Math.max(1.4, (w - gap * (barCount - 1)) / barCount);
    const progress = this.durationSec > 0
      ? Math.max(0, Math.min(1, this.currentSec() / this.durationSec))
      : 0;

    for (let i = 0; i < barCount; i++) {
      const amp = this.sampleAmp(i, barCount);
      const barH = 5 + amp * (h - 12);
      const x = i * (barW + gap);
      const y = (h - barH) / 2;
      this.ctx.fillStyle = (i / (barCount - 1)) <= progress
        ? ROON_ACCENT
        : (this.dark ? '#39424F' : ROON_WAVE_UNPLAYED);
      this.ctx.fillRect(x, y, barW, barH);
    }

    const playheadX = Math.max(0, Math.min(w, progress * w));
    this.ctx.fillStyle = this.dark ? '#FFFFFF' : ROON_TEXT;
    this.ctx.fillRect(playheadX - 1, 0, 2, h);
  }

  private parseWidth(value: Length): number {
    if (typeof value === 'number') {
      return value;
    }
    const parsed = parseFloat(value.toString());
    return Number.isNaN(parsed) ? 0 : parsed;
  }

  private xToSec(x: number): number {
    if (this.canvasW <= 0 || this.durationSec <= 0) {
      return 0;
    }
    return Math.max(0, Math.min(this.durationSec, (x / this.canvasW) * this.durationSec));
  }

  private fingerX(event: GestureEvent): number {
    if (event.fingerList.length > 0) {
      return event.fingerList[0].localX;
    }
    return 0;
  }

  private beginSeek(event: GestureEvent): void {
    if (!this.isSeekAllowed || this.durationSec <= 0) {
      return;
    }
    this.dragging = true;
    this.dragSec = this.xToSec(this.fingerX(event));
    this.draw();
  }

  private moveSeek(event: GestureEvent): void {
    if (!this.dragging) {
      return;
    }
    this.dragSec = this.xToSec(this.fingerX(event));
    this.draw();
  }

  private endSeek(): void {
    if (!this.dragging) {
      return;
    }
    this.dragging = false;
    this.onSeek(this.dragSec);
    this.draw();
  }

  build() {
    Column() {
      Canvas(this.ctx)
        .width('100%')
        .height(this.canvasH)
        .onReady(() => {
          this.draw();
        })
        .onAreaChange((_oldValue: Area, newValue: Area) => {
          this.canvasW = this.parseWidth(newValue.width);
          this.draw();
        })
        .onClick((event: ClickEvent) => {
          if (this.isSeekAllowed && this.durationSec > 0) {
            this.onSeek(this.xToSec(event.x));
          }
        })
        .gesture(
          PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 1 })
            .onActionStart((event: GestureEvent) => this.beginSeek(event))
            .onActionUpdate((event: GestureEvent) => this.moveSeek(event))
            .onActionEnd(() => this.endSeek())
            .onActionCancel(() => {
              this.dragging = false;
              this.draw();
            })
        )
    }
    .width('100%')
    .height(this.canvasH)
  }
}
