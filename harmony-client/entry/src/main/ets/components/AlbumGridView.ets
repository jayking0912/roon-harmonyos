import { BrowseItem } from '../model/Types';
import { tr } from '../model/I18n';
import {
  ROON_DIVIDER,
  ROON_FONT,
  ROON_FONT_MEDIUM,
  ROON_SURFACE_ALT,
  ROON_TEXT,
  ROON_TEXT_SECONDARY,
  ROON_TEXT_TERTIARY
} from '../model/Theme';

/** Reusable Roon-style album grid (used by Home and the Albums library view). */
@Component
export struct AlbumGridView {
  @Prop items: BrowseItem[] = [];
  @Prop loading: boolean = false;
  @Prop emptyText: string = '';
  @StorageLink('appLang') lang: string = 'zh';

  @State cellWidth: number = 112;

  getImageUrl: (imageKey: string) => string = () => '';
  onTap: (item: BrowseItem) => void = () => {};

  private columnGap: number = 10;

  build() {
    Column() {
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
        .padding(32)
      } else if (this.items.length === 0) {
        Text(this.emptyText.length > 0 ? this.emptyText : tr(this.lang, 'no_albums'))
          .fontSize(13)
          .fontFamily(ROON_FONT)
          .fontColor(ROON_TEXT_TERTIARY)
          .width('100%')
          .padding({ top: 24, bottom: 24 })
          .textAlign(TextAlign.Center)
      } else {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
          ForEach(this.items, (item: BrowseItem, index: number) => {
            Column({ space: 6 }) {
              if (item.imageKey.length > 0) {
                Image(this.getImageUrl(item.imageKey))
                  .width('100%')
                  .aspectRatio(1)
                  .borderRadius(4)
                  .objectFit(ImageFit.Cover)
                  .backgroundColor(ROON_SURFACE_ALT)
              } else {
                Stack() {
                  Text(item.title.length > 0 ? item.title.substring(0, 1).toUpperCase() : '♪')
                    .fontSize(26)
                    .fontFamily(ROON_FONT_MEDIUM)
                    .fontColor(ROON_TEXT_TERTIARY)
                }
                .width('100%')
                .aspectRatio(1)
                .borderRadius(4)
                .backgroundColor(ROON_SURFACE_ALT)
              }

              Text(item.title.length > 0 ? item.title : '—')
                .fontSize(13)
                .fontFamily(ROON_FONT_MEDIUM)
                .fontColor(ROON_TEXT)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')

              if (item.subtitle.length > 0) {
                Text(item.subtitle)
                  .fontSize(11)
                  .fontFamily(ROON_FONT)
                  .fontColor(ROON_TEXT_SECONDARY)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }
            .width(this.cellWidth)
            .margin({
              right: index % 3 === 2 ? 0 : this.columnGap,
              bottom: 16
            })
            .onClick(() => this.onTap(item))
          }, (item: BrowseItem, index: number) => item.itemKey + '_' + index.toString())
        }
        .width('100%')
        .onAreaChange((_oldValue: Area, newValue: Area) => {
          const width = typeof newValue.width === 'number' ? newValue.width : parseFloat(newValue.width.toString());
          if (!Number.isNaN(width) && width > 0) {
            const next = (width - this.columnGap * 2) / 3;
            if (Math.abs(next - this.cellWidth) > 1) {
              this.cellWidth = next;
            }
          }
        })
      }
    }
    .width('100%')
  }
}
