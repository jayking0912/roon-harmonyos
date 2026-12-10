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

@Component
export struct SearchView {
  @Prop results: BrowseItem[] = [];
  @Prop loading: boolean = false;
  @Prop hasSearched: boolean = false;
  @StorageLink('appLang') lang: string = 'zh';

  @State query: string = '';

  getImageUrl: (imageKey: string) => string = () => '';
  onSearch: (query: string) => void = () => {};
  onTapItem: (item: BrowseItem) => void = () => {};

  build() {
    Column() {
      Text(tr(this.lang, 'search'))
        .fontSize(26)
        .fontFamily(ROON_FONT_BOLD)
        .fontColor(ROON_TEXT)
        .width('100%')
        .padding({ left: 20, top: 18, bottom: 12 })

      Row({ space: 8 }) {
        TextInput({ text: this.query, placeholder: tr(this.lang, 'search_placeholder') })
          .layoutWeight(1)
          .height(44)
          .fontFamily(ROON_FONT)
          .backgroundColor(ROON_SURFACE_ALT)
          .fontColor(ROON_TEXT)
          .placeholderColor(ROON_TEXT_TERTIARY)
          .borderRadius(8)
          .onChange((val: string) => {
            this.query = val;
          })
          .onSubmit(() => this.onSearch(this.query))

        Button(tr(this.lang, 'search'))
          .height(44)
          .fontSize(13)
          .fontFamily(ROON_FONT_MEDIUM)
          .backgroundColor(ROON_ACCENT)
          .fontColor('#FFFFFF')
          .borderRadius(8)
          .onClick(() => this.onSearch(this.query))
      }
      .width('100%')
      .padding({ left: 20, right: 20, bottom: 12 })

      if (this.loading) {
        Column({ space: 10 }) {
          LoadingProgress()
            .width(30)
            .height(30)
            .color(ROON_TEXT_TERTIARY)
          Text(tr(this.lang, 'loading'))
            .fontSize(12)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (!this.hasSearched) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(34)
            .fontColor([ROON_TEXT_TERTIARY])
          Text(tr(this.lang, 'search_hint'))
            .fontSize(12)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.results.length === 0) {
        Column({ space: 8 }) {
          Text(tr(this.lang, 'no_results'))
            .fontSize(15)
            .fontFamily(ROON_FONT_MEDIUM)
            .fontColor(ROON_TEXT)
          Text(tr(this.lang, 'search_hint'))
            .fontSize(12)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 0 }) {
          ForEach(this.results, (item: BrowseItem, index: number) => {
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
                    Text(item.title.length > 0 ? item.title.substring(0, 1).toUpperCase() : '♪')
                      .fontSize(18)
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
              .onClick(() => this.onTapItem(item))
            }
          }, (item: BrowseItem, index: number) => item.itemKey + '_' + index.toString())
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
