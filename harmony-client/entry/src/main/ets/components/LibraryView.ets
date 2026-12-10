import { BrowseItem } from '../model/Types';
import { tr } from '../model/I18n';
import {
  ROON_ACCENT,
  ROON_DIVIDER,
  ROON_ERROR,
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
export struct LibraryView {
  @Prop currentTitle: string = '';
  @Prop currentLevel: number = 0;
  @Prop activeHierarchy: string = 'albums';
  @Prop items: BrowseItem[] = [];
  @Prop loading: boolean = false;
  @Prop errorText: string = '';
  @Prop sort: string = 'date_added';
  @StorageLink('appLang') lang: string = 'zh';

  @State promptItemKey: string = '';
  @State promptLabel: string = '';
  @State promptInput: string = '';

  getImageUrl: (imageKey: string) => string = () => '';
  onSelectHierarchy: (hierarchy: string) => void = () => {};
  onTapItem: (item: BrowseItem, inputText: string) => void = () => {};
  onGoBack: () => void = () => {};
  onGoHome: () => void = () => {};
  onSort: () => void = () => {};

  private sortLabel(): string {
    if (this.sort === 'title') {
      return tr(this.lang, 'sort_title');
    }
    if (this.sort === 'artist') {
      return tr(this.lang, 'sort_artist');
    }
    return tr(this.lang, 'sort_date_added');
  }

  private displayTitle(): string {
    const raw = this.currentTitle;
    if (this.lang !== 'zh' || raw.length === 0) {
      return raw.length > 0 ? raw : tr(this.lang, 'library');
    }
    const lower = raw.toLowerCase();
    if (lower === 'albums') {
      return tr(this.lang, 'albums');
    }
    if (lower === 'artists') {
      return tr(this.lang, 'artists');
    }
    if (lower === 'tracks') {
      return tr(this.lang, 'tracks');
    }
    if (lower === 'genres') {
      return tr(this.lang, 'genres');
    }
    if (lower === 'playlists') {
      return tr(this.lang, 'playlists');
    }
    if (lower === 'library') {
      return tr(this.lang, 'library');
    }
    if (lower === 'my live radio') {
      return tr(this.lang, 'live_radio');
    }
    if (lower === 'search') {
      return tr(this.lang, 'search');
    }
    if (lower === 'settings') {
      return tr(this.lang, 'settings');
    }
    return raw;
  }

  private isGrid(): boolean {
    return this.activeHierarchy === 'albums' || this.activeHierarchy === 'artists';
  }

  private tabLabel(cat: string): string {
    if (cat === 'internet_radio') {
      return tr(this.lang, 'radio');
    }
    return tr(this.lang, cat);
  }

  build() {
    Column() {
      // Roon-style underlined category tabs
      Scroll() {
        Row({ space: 24 }) {
          ForEach(['albums', 'artists', 'tracks', 'genres', 'playlists', 'internet_radio'], (cat: string) => {
            Column({ space: 6 }) {
              Text(this.tabLabel(cat))
                .fontSize(13)
                .fontFamily(this.activeHierarchy === cat ? ROON_FONT_MEDIUM : ROON_FONT)
                .fontColor(this.activeHierarchy === cat ? ROON_ACCENT : ROON_TEXT_SECONDARY)
                .maxLines(1)
              Divider()
                .strokeWidth(2)
                .color(this.activeHierarchy === cat ? ROON_ACCENT : Color.Transparent)
                .width('100%')
            }
            .width(72)
            .padding({ top: 10 })
            .onClick(() => {
              this.promptItemKey = '';
              this.onSelectHierarchy(cat);
            })
          })
        }
        .padding({ left: 20, right: 20 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .backgroundColor(ROON_SURFACE)
      .border({ width: { bottom: 1 }, color: ROON_DIVIDER })

      // Title + back/top + sort
      Row({ space: 8 }) {
        if (this.currentLevel > 0) {
          Button() {
            SymbolGlyph($r('sys.symbol.chevron_backward'))
              .fontSize(20)
              .fontColor([ROON_TEXT])
          }
          .height(34)
          .width(34)
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.promptItemKey = '';
            this.onGoBack();
          })
        }
        Text(this.displayTitle())
          .fontSize(22)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(ROON_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.activeHierarchy === 'albums' && this.currentLevel === 0) {
          Button(this.sortLabel() + ' ▾')
            .height(30)
            .fontSize(11)
            .fontFamily(ROON_FONT_MEDIUM)
            .backgroundColor(Color.Transparent)
            .fontColor(ROON_TEXT_SECONDARY)
            .onClick(() => this.onSort())
        }
        if (this.currentLevel > 0) {
          Button(tr(this.lang, 'see_all'))
            .height(30)
            .fontSize(11)
            .fontFamily(ROON_FONT_MEDIUM)
            .backgroundColor(ROON_SURFACE_ALT)
            .fontColor(ROON_TEXT_SECONDARY)
            .borderRadius(6)
            .onClick(() => {
              this.promptItemKey = '';
              this.onGoHome();
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 8 })

      if (this.promptItemKey.length > 0) {
        Row({ space: 8 }) {
          TextInput({ text: this.promptInput, placeholder: this.promptLabel })
            .layoutWeight(1)
            .height(40)
            .fontFamily(ROON_FONT)
            .backgroundColor(ROON_SURFACE_ALT)
            .fontColor(ROON_TEXT)
            .placeholderColor(ROON_TEXT_TERTIARY)
            .borderRadius(8)
            .onChange((val: string) => {
              this.promptInput = val;
            })
          Button(tr(this.lang, 'search'))
            .height(40)
            .fontSize(13)
            .fontFamily(ROON_FONT_MEDIUM)
            .backgroundColor(ROON_ACCENT)
            .fontColor('#FFFFFF')
            .borderRadius(8)
            .onClick(() => {
              const target = new BrowseItem();
              target.itemKey = this.promptItemKey;
              target.title = this.promptLabel;
              this.promptItemKey = '';
              this.onTapItem(target, this.promptInput);
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, bottom: 8 })
      }

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(12)
          .fontFamily(ROON_FONT)
          .fontColor(ROON_ERROR)
          .padding({ left: 20, right: 20, bottom: 6 })
          .width('100%')
      }

      if (this.isGrid()) {
        Scroll() {
          AlbumGridView({
            items: this.items,
            loading: this.loading,
            emptyText: tr(this.lang, 'no_albums'),
            getImageUrl: (key: string) => this.getImageUrl(key),
            onTap: (item: BrowseItem) => {
              if (item.hasInputPrompt) {
                this.promptItemKey = item.itemKey;
                this.promptLabel = item.inputPromptText.length > 0 ? item.inputPromptText : item.title;
                this.promptInput = '';
              } else {
                this.onTapItem(item, '');
              }
            }
          })
            .padding({ left: 20, right: 20, top: 8, bottom: 20 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      } else {
        if (this.loading && this.items.length === 0) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(30)
              .height(30)
              .color(ROON_TEXT_TERTIARY)
            Text(tr(this.lang, 'loading_library'))
              .fontSize(12)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_TEXT_TERTIARY)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 0 }) {
            ForEach(this.items, (item: BrowseItem, index: number) => {
              ListItem() {
                Row({ space: 12 }) {
                  if (item.imageKey.length > 0) {
                    Image(this.getImageUrl(item.imageKey))
                      .width(48)
                      .height(48)
                      .borderRadius(4)
                      .objectFit(ImageFit.Cover)
                      .backgroundColor(ROON_SURFACE_ALT)
                  } else {
                    Stack() {
                      Text(item.title.length > 0 ? item.title.substring(0, 1).toUpperCase() : '#')
                        .fontSize(16)
                        .fontFamily(ROON_FONT_MEDIUM)
                        .fontColor(ROON_TEXT_SECONDARY)
                    }
                    .width(48)
                    .height(48)
                    .borderRadius(4)
                    .backgroundColor(ROON_SURFACE_ALT)
                  }

                  Column({ space: 3 }) {
                    Text(item.title)
                      .fontSize(15)
                      .fontFamily(ROON_FONT_MEDIUM)
                      .fontColor(ROON_TEXT)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (item.subtitle.length > 0) {
                      Text(item.subtitle)
                        .fontSize(12)
                        .fontFamily(ROON_FONT)
                        .fontColor(ROON_TEXT_SECONDARY)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  SymbolGlyph($r('sys.symbol.chevron_forward'))
                    .fontSize(16)
                    .fontColor([ROON_TEXT_TERTIARY])
                }
                .width('100%')
                .padding({ left: 20, right: 20, top: 12, bottom: 12 })
                .backgroundColor(ROON_SURFACE)
                .border({ width: { bottom: 1 }, color: ROON_DIVIDER })
                .onClick(() => {
                  if (item.hasInputPrompt) {
                    this.promptItemKey = item.itemKey;
                    this.promptLabel = item.inputPromptText.length > 0 ? item.inputPromptText : item.title;
                    this.promptInput = '';
                  } else {
                    this.onTapItem(item, '');
                  }
                })
              }
            }, (item: BrowseItem, index: number) => item.itemKey + '_' + index.toString())
          }
          .width('100%')
          .layoutWeight(1)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ROON_SURFACE)
  }
}
