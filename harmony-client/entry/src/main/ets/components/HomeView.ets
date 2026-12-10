import { BrowseItem } from '../model/Types';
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
import { AlbumGridView } from './AlbumGridView';

@Component
export struct HomeView {
  @Prop albums: BrowseItem[] = [];
  @Prop loading: boolean = false;
  @Prop sort: string = 'date_added';
  @Prop profileName: string = '';
  @StorageLink('appLang') lang: string = 'zh';

  getImageUrl: (imageKey: string) => string = () => '';
  onSort: () => void = () => {};
  onSeeAll: () => void = () => {};
  onOpenAlbum: (item: BrowseItem) => void = () => {};
  onOpenSection: (section: string) => void = () => {};

  private sortLabel(): string {
    if (this.sort === 'title') {
      return tr(this.lang, 'sort_title');
    }
    if (this.sort === 'artist') {
      return tr(this.lang, 'sort_artist');
    }
    return tr(this.lang, 'sort_date_added');
  }

  private recentAlbums(): BrowseItem[] {
    const out: BrowseItem[] = [];
    for (let i = 0; i < this.albums.length && i < 12; i++) {
      out.push(this.albums[i]);
    }
    return out;
  }

  build() {
    Scroll() {
      Column() {
        // Recently added section header
        Row({ space: 8 }) {
          Text(tr(this.lang, 'recently_added'))
            .fontSize(22)
            .fontFamily(ROON_FONT_BOLD)
            .fontColor(ROON_TEXT)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Button(this.sortLabel() + ' ▾')
            .height(30)
            .fontSize(11)
            .fontFamily(ROON_FONT_MEDIUM)
            .backgroundColor(Color.Transparent)
            .fontColor(ROON_TEXT_SECONDARY)
            .onClick(() => this.onSort())

          Button(tr(this.lang, 'see_all'))
            .height(30)
            .fontSize(11)
            .fontFamily(ROON_FONT_MEDIUM)
            .backgroundColor(Color.Transparent)
            .fontColor(ROON_ACCENT)
            .onClick(() => this.onSeeAll())
        }
        .width('100%')
        .padding({ left: 20, right: 12, top: 16, bottom: 10 })

        AlbumGridView({
          items: this.recentAlbums(),
          loading: this.loading,
          emptyText: tr(this.lang, 'no_albums'),
          getImageUrl: (key: string) => this.getImageUrl(key),
          onTap: (item: BrowseItem) => this.onOpenAlbum(item)
        })
          .padding({ left: 20, right: 20 })

        Divider()
          .strokeWidth(1)
          .color(ROON_DIVIDER)
          .margin({ top: 4, bottom: 18 })

        Text(tr(this.lang, 'my_library'))
          .fontSize(19)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(ROON_TEXT)
          .width('100%')
          .padding({ left: 20, bottom: 12 })

        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(['albums', 'artists', 'playlists', 'radio'], (section: string) => {
            Column({ space: 6 }) {
              Row({ space: 10 }) {
                SymbolGlyph(this.sectionIcon(section))
                  .fontSize(22)
                  .fontColor([ROON_ACCENT])
                Text(this.sectionLabel(section))
                  .fontSize(14)
                  .fontFamily(ROON_FONT_MEDIUM)
                  .fontColor(ROON_TEXT)
                  .layoutWeight(1)
                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(14)
                  .fontColor([ROON_TEXT_TERTIARY])
              }
              .width('100%')
              Text(this.sectionHint(section))
                .fontSize(11)
                .fontFamily(ROON_FONT)
                .fontColor(ROON_TEXT_TERTIARY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .width('48%')
            .padding(14)
            .margin({ bottom: 12 })
            .backgroundColor(ROON_SURFACE)
            .borderRadius(8)
            .border({ width: 1, color: ROON_DIVIDER })
            .onClick(() => this.onOpenSection(section))
          }, (section: string) => section)
        }
        .width('100%')
        .padding({ left: 20, right: 20 })

        if (this.profileName.length > 0) {
          Text(this.profileName)
            .fontSize(11)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
            .width('100%')
            .padding({ left: 20, top: 10, bottom: 24 })
            .textAlign(TextAlign.Start)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor(ROON_SURFACE)
  }

  private sectionIcon(section: string): Resource {
    if (section === 'artists') {
      return $r('sys.symbol.music_mic');
    }
    if (section === 'playlists') {
      return $r('sys.symbol.list_bullet');
    }
    if (section === 'radio') {
      return $r('sys.symbol.music_note_radiowaves_left_and_right');
    }
    return $r('sys.symbol.grid');
  }

  private sectionLabel(section: string): string {
    if (section === 'artists') {
      return tr(this.lang, 'artists');
    }
    if (section === 'playlists') {
      return tr(this.lang, 'playlists');
    }
    if (section === 'radio') {
      return tr(this.lang, 'live_radio');
    }
    return tr(this.lang, 'albums');
  }

  private sectionHint(section: string): string {
    if (section === 'artists') {
      return tr(this.lang, 'artists');
    }
    if (section === 'playlists') {
      return tr(this.lang, 'my_stuff');
    }
    if (section === 'radio') {
      return tr(this.lang, 'radio');
    }
    return tr(this.lang, 'my_library');
  }
}
