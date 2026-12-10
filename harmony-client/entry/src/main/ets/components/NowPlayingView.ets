import { TransportControlAction } from '../network/MooClient';
import { WaveformSeekBar } from './WaveformSeekBar';
import { tr } from '../model/I18n';
import {
  ROON_ACCENT,
  ROON_DIVIDER,
  ROON_FONT,
  ROON_FONT_BOLD,
  ROON_FONT_MEDIUM,
  ROON_SURFACE,
  ROON_SURFACE_ALT,
  ROON_TEXT,
  ROON_TEXT_SECONDARY,
  ROON_TEXT_TERTIARY
} from '../model/Theme';

@Component
export struct NowPlayingView {
  @Prop zoneName: string = 'No Zone Selected';
  @Prop zoneState: string = 'stopped';
  @Prop trackTitle: string = 'Select a track or press Play';
  @Prop artistName: string = 'Roon Harmony';
  @Prop albumDetail: string = '';
  @Prop artworkUrl: string = '';
  @Prop seekSec: number = 0;
  @Prop durationSec: number = 0;
  @Prop isSeekAllowed: boolean = false;
  @Prop volumeValue: number = 50;
  @Prop volumeMin: number = 0;
  @Prop volumeMax: number = 100;
  @Prop hasVolume: boolean = false;

  @Prop routeType: string = 'offline';
  @Prop localEnabled: boolean = true;
  @Prop localCodec: string = 'opus';
  @Prop sampleRate: number = 48000;
  @Prop channels: number = 2;
  @Prop bufferedMs: number = 0;
  @Prop underruns: number = 0;
  @Prop localPaused: boolean = false;
  @StorageLink('appLang') lang: string = 'zh';

  onTransportControl: (action: TransportControlAction) => void = () => {};
  onSeek: (sec: number) => void = () => {};
  onVolumeChange: (val: number) => void = () => {};
  onToggleLocalMute: () => void = () => {};
  onOpenQueue: () => void = () => {};

  private formatSeconds(totalSec: number): string {
    const clean = Math.max(0, Math.floor(totalSec));
    const min = Math.floor(clean / 60);
    const sec = clean % 60;
    const minStr = min < 10 ? '0' + min.toString() : min.toString();
    const secStr = sec < 10 ? '0' + sec.toString() : sec.toString();
    return minStr + ':' + secStr;
  }

  build() {
    Scroll() {
      Column() {
        // Artwork Card
        Column() {
          if (this.artworkUrl.length > 0) {
            Image(this.artworkUrl)
              .width(232)
              .height(232)
              .borderRadius(10)
              .objectFit(ImageFit.Cover)
              .backgroundColor(ROON_SURFACE_ALT)
              .shadow({ radius: 18, color: '#1A000000', offsetY: 6 })
          } else {
            Column({ space: 8 }) {
              Text('ROON')
                .fontSize(24)
                .fontWeight(FontWeight.Bold)
                .fontColor(ROON_TEXT_TERTIARY)
                .letterSpacing(4)
              Text('HARMONY AUDIO')
                .fontSize(11)
                .fontColor(ROON_TEXT_TERTIARY)
                .letterSpacing(2)
            }
            .width(232)
            .height(232)
            .borderRadius(10)
            .backgroundColor(ROON_SURFACE_ALT)
            .border({ width: 1, color: ROON_DIVIDER })
            .justifyContent(FlexAlign.Center)
          }
        }
        .margin({ top: 8, bottom: 12 })

        // Track Metadata
        Column({ space: 6 }) {
          Text(this.trackTitle.length > 0 ? this.trackTitle : tr(this.lang, 'nothing_playing'))
            .fontSize(22)
            .fontFamily(ROON_FONT_BOLD)
            .fontColor(ROON_TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.Center)

          Text(this.artistName.length > 0 ? this.artistName : (this.zoneName.length > 0 ? this.zoneName : tr(this.lang, 'no_zone')))
            .fontSize(15)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.Center)

          if (this.albumDetail.length > 0) {
            Text(this.albumDetail)
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_TERTIARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
          }
        }
        .width('100%')
        .padding({ left: 24, right: 24 })

        // Roon-style waveform seek bar
        Column({ space: 2 }) {
          WaveformSeekBar({
            durationSec: this.durationSec,
            seekSec: this.seekSec,
            isSeekAllowed: this.isSeekAllowed,
            seedKey: this.trackTitle + '|' + this.artistName + '|' + this.albumDetail,
            onSeek: (sec: number) => {
              this.onSeek(sec);
            }
          })
            .margin({ left: 4, right: 4 })

          Row() {
            Text(this.formatSeconds(this.seekSec))
              .fontSize(11)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_TERTIARY)
            Blank()
            Text(this.durationSec > 0 ? this.formatSeconds(this.durationSec) : '--:--')
              .fontSize(11)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_TERTIARY)
          }
          .width('100%')
          .padding({ left: 6, right: 6 })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 8 })

        // Transport Buttons
        Row({ space: 18 }) {
          Button() {
            SymbolGlyph($r('sys.symbol.backward_end_fill'))
              .fontSize(24)
              .fontColor([ROON_TEXT])
          }
          .height(48)
          .width(56)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.onTransportControl('previous'))

          Button() {
            SymbolGlyph(this.zoneState === 'playing' ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
              .fontSize(34)
              .fontColor([ROON_TEXT])
          }
          .height(60)
          .width(72)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.onTransportControl('playpause'))

          Button() {
            SymbolGlyph($r('sys.symbol.forward_end_fill'))
              .fontSize(24)
              .fontColor([ROON_TEXT])
          }
          .height(48)
          .width(56)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.onTransportControl('next'))

          Button() {
            SymbolGlyph($r('sys.symbol.list_bullet'))
              .fontSize(22)
              .fontColor([ROON_TEXT_SECONDARY])
          }
          .height(48)
          .width(48)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.onOpenQueue())
        }
        .justifyContent(FlexAlign.Center)
        .margin({ top: 10, bottom: 8 })

        // Zone Volume Control
        if (this.hasVolume) {
          Row({ space: 10 }) {
            Text(tr(this.lang, 'volume'))
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_TERTIARY)
            Slider({
              value: this.volumeValue,
              min: this.volumeMin,
              max: this.volumeMax > this.volumeMin ? this.volumeMax : 100,
              step: 1
            })
              .layoutWeight(1)
              .trackColor(ROON_DIVIDER)
              .selectedColor(ROON_ACCENT)
              .blockColor(ROON_SURFACE)
              .onChange((val: number, mode: SliderChangeMode) => {
                if (mode === SliderChangeMode.End) {
                  this.onVolumeChange(val);
                }
              })
            Text(Math.round(this.volumeValue).toString())
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_SECONDARY)
              .width(30)
              .textAlign(TextAlign.End)
          }
          .width('100%')
          .padding({ left: 24, right: 24, bottom: 10 })
        }

        // Native OHAudio & Path Telemetry Card
        Column({ space: 6 }) {
          Row() {
            Text(tr(this.lang, 'local_stream'))
              .fontSize(12)
              .fontFamily(ROON_FONT_MEDIUM)
              .fontColor(ROON_TEXT)
            Blank()
            Text(this.routeType.toUpperCase() + ' • ' + this.localCodec.toUpperCase())
              .fontSize(11)
              .fontFamily(ROON_FONT_MEDIUM)
              .fontColor(ROON_ACCENT)
          }
          .width('100%')

          Row() {
            Text(
              (this.localEnabled ? (this.sampleRate / 1000).toFixed(1) + 'kHz / ' + this.channels.toString() + 'ch' : 'Remote-Only Mode') +
              '  •  Buf ' + this.bufferedMs.toString() + 'ms  •  Drop ' + this.underruns.toString()
            )
              .fontSize(11)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_TERTIARY)
              .layoutWeight(1)

            if (this.localEnabled) {
              Button(this.localPaused ? tr(this.lang, 'resume_local') : tr(this.lang, 'mute_local'))
                .height(28)
                .fontSize(10)
                .fontFamily(ROON_FONT_MEDIUM)
                .backgroundColor(this.localPaused ? ROON_ACCENT : ROON_SURFACE_ALT)
                .fontColor(this.localPaused ? '#FFFFFF' : ROON_TEXT_SECONDARY)
                .onClick(() => this.onToggleLocalMute())
            }
          }
          .width('100%')
        }
        .width('90%')
        .padding(12)
        .backgroundColor(ROON_SURFACE)
        .borderRadius(10)
        .border({ width: 1, color: ROON_DIVIDER })
        .margin({ bottom: 12 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
  }
}
