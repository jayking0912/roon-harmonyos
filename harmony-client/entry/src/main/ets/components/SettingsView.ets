import { tr } from '../model/I18n';
import { EngineTelemetry, ServerProfile } from '../model/Types';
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

@Component
export struct SettingsView {
  @Prop profile: ServerProfile = new ServerProfile();
  @Prop telemetry: EngineTelemetry = new EngineTelemetry();
  @Prop sort: string = 'date_added';
  @Prop carModeAvailable: boolean = false;
  @StorageLink('appLang') lang: string = 'zh';

  onLangChange: (lang: string) => void = () => {};
  onSortChange: (sort: string) => void = () => {};
  onOpenServerSettings: () => void = () => {};
  onOpenCarMode: () => void = () => {};

  private sortLabel(sort: string): string {
    if (sort === 'title') {
      return tr(this.lang, 'sort_title');
    }
    if (sort === 'artist') {
      return tr(this.lang, 'sort_artist');
    }
    return tr(this.lang, 'sort_date_added');
  }

  @Builder
  private sectionTitle(key: string) {
    Text(tr(this.lang, key))
      .fontSize(11)
      .fontFamily(ROON_FONT_MEDIUM)
      .fontColor(ROON_TEXT_TERTIARY)
      .width('100%')
      .padding({ left: 20, top: 22, bottom: 8 })
  }

  build() {
    Scroll() {
      Column() {
        Text(tr(this.lang, 'settings'))
          .fontSize(26)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(ROON_TEXT)
          .width('100%')
          .padding({ left: 20, top: 18, bottom: 4 })

        // Language
        this.sectionTitle('language')
        Row({ space: 8 }) {
          ForEach(['zh', 'en'], (code: string) => {
            Button(code === 'zh' ? '中文' : 'English')
              .height(40)
              .layoutWeight(1)
              .fontSize(13)
              .fontFamily(this.lang === code ? ROON_FONT_MEDIUM : ROON_FONT)
              .backgroundColor(this.lang === code ? ROON_ACCENT : ROON_SURFACE_ALT)
              .fontColor(this.lang === code ? '#FFFFFF' : ROON_TEXT_SECONDARY)
              .borderRadius(8)
              .onClick(() => this.onLangChange(code))
          }, (code: string) => code)
        }
        .width('100%')
        .padding({ left: 20, right: 20 })

        // Library sort
        this.sectionTitle('library_sort_default')
        Row({ space: 8 }) {
          ForEach(['date_added', 'title', 'artist'], (sort: string) => {
            Button(this.sortLabel(sort))
              .height(38)
              .layoutWeight(1)
              .fontSize(12)
              .fontFamily(this.sort === sort ? ROON_FONT_MEDIUM : ROON_FONT)
              .backgroundColor(this.sort === sort ? ROON_ACCENT_SOFT : ROON_SURFACE_ALT)
              .fontColor(this.sort === sort ? ROON_ACCENT : ROON_TEXT_SECONDARY)
              .borderRadius(8)
              .onClick(() => this.onSortChange(sort))
          }, (sort: string) => sort)
        }
        .width('100%')
        .padding({ left: 20, right: 20 })

        Text(tr(this.lang, 'sort_note'))
          .fontSize(10)
          .fontFamily(ROON_FONT)
          .fontColor(ROON_TEXT_TERTIARY)
          .width('100%')
          .padding({ left: 20, right: 20, top: 6 })

        // Car mode / HiCar
        this.sectionTitle('car_mode')
        Column({ space: 8 }) {
          Text(tr(this.lang, 'car_mode_hint'))
            .fontSize(11)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
            .width('100%')
          if (this.carModeAvailable) {
            Button(tr(this.lang, 'open_car_mode'))
              .width('100%')
              .height(48)
              .fontSize(14)
              .fontFamily(ROON_FONT_MEDIUM)
              .backgroundColor('#141922')
              .fontColor('#FFFFFF')
              .borderRadius(8)
              .onClick(() => this.onOpenCarMode())
          }
        }
        .width('100%')
        .padding({ left: 20, right: 20 })

        // Server & routing
        this.sectionTitle('server_routing')
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(tr(this.lang, 'profile'))
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_SECONDARY)
              .width(80)
            Text(this.profile.name)
              .fontSize(13)
              .fontFamily(ROON_FONT_MEDIUM)
              .fontColor(ROON_TEXT)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Row({ space: 8 }) {
            Text(tr(this.lang, 'server_url'))
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_SECONDARY)
              .width(80)
            Text(this.profile.lanUrl.length > 0 ? this.profile.lanUrl : this.profile.wanUrl)
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Row({ space: 8 }) {
            Text(tr(this.lang, 'route'))
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_SECONDARY)
              .width(80)
            Text((this.telemetry.routeType.length > 0 ? this.telemetry.routeType.toUpperCase() : '—') +
              (this.profile.preferredMode === 'auto' ? ' · ' + tr(this.lang, 'auto') : ''))
              .fontSize(12)
              .fontFamily(ROON_FONT_MEDIUM)
              .fontColor(ROON_ACCENT)
              .layoutWeight(1)
          }

          Button(tr(this.lang, 'open_server_settings'))
            .width('100%')
            .height(42)
            .fontSize(13)
            .fontFamily(ROON_FONT_MEDIUM)
            .backgroundColor(ROON_SURFACE_ALT)
            .fontColor(ROON_TEXT)
            .borderRadius(8)
            .margin({ top: 4 })
            .onClick(() => this.onOpenServerSettings())
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 14, bottom: 14 })
        .backgroundColor(ROON_SURFACE)
        .border({ width: { top: 1, bottom: 1 }, color: ROON_DIVIDER })

        // About
        this.sectionTitle('about')
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(tr(this.lang, 'core'))
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_SECONDARY)
              .width(80)
            Text(this.telemetry.coreName.length > 0
              ? this.telemetry.coreName + (this.telemetry.coreVersion.length > 0 ? ' · ' + this.telemetry.coreVersion : '')
              : '—')
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Row({ space: 8 }) {
            Text(tr(this.lang, 'version'))
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_SECONDARY)
              .width(80)
            Text('1.0.0 (HarmonyOS)')
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT)
              .layoutWeight(1)
          }
        }
        .width('100%')
        .padding({ left: 20, right: 20, bottom: 30 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor(ROON_SURFACE)
  }
}
