import { RoonZone, ZoneOutput } from '../model/Types';
import { tr } from '../model/I18n';
import { isLocalPlaybackZone, isSystemOutputZone, pickDeviceName } from '../model/DeviceInfo';
import {
  ROON_ACCENT,
  ROON_ACCENT_SOFT,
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
import { DeviceIcon } from './DeviceIcon';

@Component
export struct ZoneSheet {
  @Prop zones: RoonZone[] = [];
  @Prop selectedZoneId: string = '';
  @StorageLink('appLang') lang: string = 'zh';

  onSelectZone: (zoneId: string) => void = () => {};
  onVolumeChange: (outputId: string, volume: number) => void = () => {};
  onClose: () => void = () => {};

  private zoneSubtitle(zone: RoonZone): string {
    const np = zone.nowPlaying;
    if (np.threeLineTitle.length > 0) {
      return np.threeLineSubtitle.length > 0
        ? np.threeLineTitle + ' — ' + np.threeLineSubtitle
        : np.threeLineTitle;
    }
    if (np.oneLine.length > 0) {
      return np.oneLine;
    }
    return tr(this.lang, 'idle');
  }

  private zoneLabel(zone: RoonZone): string {
    if (isLocalPlaybackZone(zone)) {
      return this.lang === 'zh' ? 'System Output · 本机' : 'System Output · This phone';
    }
    if (isSystemOutputZone(zone)) {
      return this.lang === 'zh' ? 'System Output · Core 主机' : 'System Output · Core host';
    }
    return pickDeviceName(zone);
  }

  build() {
    Column() {
      Row() {
        Text(tr(this.lang, 'audio_outputs'))
          .fontSize(20)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(ROON_TEXT)
        Blank()
        Button(tr(this.lang, 'done'))
          .height(34)
          .fontSize(13)
          .fontFamily(ROON_FONT_MEDIUM)
          .backgroundColor(ROON_SURFACE_ALT)
          .fontColor(ROON_TEXT_SECONDARY)
          .borderRadius(8)
          .onClick(() => this.onClose())
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 10 })

      if (this.zones.length === 0) {
        Column({ space: 8 }) {
          Text(tr(this.lang, 'no_results'))
            .fontSize(15)
            .fontFamily(ROON_FONT_MEDIUM)
            .fontColor(ROON_TEXT)
          Text(tr(this.lang, 'search_hint'))
            .fontSize(12)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding(32)
        .justifyContent(FlexAlign.Center)
        .layoutWeight(1)
      } else {
        List({ space: 0 }) {
          ForEach(this.zones, (zone: RoonZone) => {
            ListItem() {
              Column({ space: 10 }) {
                Row({ space: 12 }) {
                  DeviceIcon({ deviceName: pickDeviceName(zone), iconSize: 38 })

                  Column({ space: 3 }) {
                    Row({ space: 6 }) {
                      Text(this.zoneLabel(zone))
                        .fontSize(16)
                        .fontFamily(ROON_FONT_MEDIUM)
                        .fontColor(zone.zoneId === this.selectedZoneId ? ROON_ACCENT : ROON_TEXT)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (isLocalPlaybackZone(zone)) {
                        Text(tr(this.lang, 'local_badge'))
                          .fontSize(9)
                          .fontFamily(ROON_FONT_BOLD)
                          .fontColor(ROON_ACCENT)
                          .backgroundColor(ROON_ACCENT_SOFT)
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .borderRadius(4)
                      }
                    }
                    .width('100%')

                    Text(this.zoneSubtitle(zone))
                      .fontSize(12)
                      .fontFamily(ROON_FONT)
                      .fontColor(ROON_TEXT_SECONDARY)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Text(tr(this.lang, zone.state))
                    .fontSize(9)
                    .fontFamily(ROON_FONT_MEDIUM)
                    .fontColor(zone.state === 'playing' ? '#2E9E6B' : ROON_TEXT_TERTIARY)
                }
                .width('100%')

                ForEach(zone.outputs, (output: ZoneOutput) => {
                  Row({ space: 10 }) {
                    Text(tr(this.lang, 'volume'))
                      .fontSize(11)
                      .fontFamily(ROON_FONT)
                      .fontColor(ROON_TEXT_TERTIARY)
                      .width(26)
                    Slider({
                      value: output.volume.value,
                      min: output.volume.min,
                      max: output.volume.max > output.volume.min ? output.volume.max : 100,
                      step: output.volume.step > 0 ? output.volume.step : 1
                    })
                      .trackColor(ROON_DIVIDER)
                      .selectedColor(ROON_ACCENT)
                      .blockColor(ROON_SURFACE)
                      .layoutWeight(1)
                      .onChange((val: number, mode: SliderChangeMode) => {
                        if (mode === SliderChangeMode.End) {
                          this.onVolumeChange(output.outputId, val);
                        }
                      })
                    Text(Math.round(output.volume.value).toString())
                      .fontSize(11)
                      .fontFamily(ROON_FONT)
                      .fontColor(ROON_TEXT_SECONDARY)
                      .width(30)
                      .textAlign(TextAlign.End)
                  }
                  .width('100%')
                }, (output: ZoneOutput) => output.outputId)
              }
              .width('100%')
              .padding({ left: 20, right: 20, top: 14, bottom: 14 })
              .backgroundColor(zone.zoneId === this.selectedZoneId ? '#F6F6FF' : ROON_SURFACE)
              .border({
                width: { bottom: 1 },
                color: ROON_DIVIDER
              })
              .onClick(() => {
                this.onSelectZone(zone.zoneId);
              })
            }
          }, (zone: RoonZone) => zone.zoneId)
        }
        .width('100%')
        .layoutWeight(1)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ROON_SURFACE)
  }
}
