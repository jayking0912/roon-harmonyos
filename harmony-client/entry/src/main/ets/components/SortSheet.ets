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
  ROON_TEXT_SECONDARY
} from '../model/Theme';

@Component
export struct SortSheet {
  @Prop current: string = 'date_added';
  @StorageLink('appLang') lang: string = 'zh';

  onSelect: (sort: string) => void = () => {};
  onClose: () => void = () => {};

  private options(): string[] {
    return ['date_added', 'title', 'artist'];
  }

  private label(sort: string): string {
    if (sort === 'title') {
      return tr(this.lang, 'sort_title');
    }
    if (sort === 'artist') {
      return tr(this.lang, 'sort_artist');
    }
    return tr(this.lang, 'sort_date_added');
  }

  build() {
    Column() {
      Row() {
        Text(tr(this.lang, 'sort_by'))
          .fontSize(19)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(ROON_TEXT)
        Blank()
        Button(tr(this.lang, 'done'))
          .height(32)
          .fontSize(12)
          .fontFamily(ROON_FONT_MEDIUM)
          .backgroundColor(ROON_SURFACE_ALT)
          .fontColor(ROON_TEXT_SECONDARY)
          .borderRadius(6)
          .onClick(() => this.onClose())
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 18, bottom: 10 })

      ForEach(this.options(), (sort: string) => {
        Row({ space: 10 }) {
          Text(this.label(sort))
            .fontSize(15)
            .fontFamily(sort === this.current ? ROON_FONT_MEDIUM : ROON_FONT)
            .fontColor(sort === this.current ? ROON_ACCENT : ROON_TEXT)
            .layoutWeight(1)
          if (sort === this.current) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(18)
              .fontColor([ROON_ACCENT])
          }
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 15, bottom: 15 })
        .backgroundColor(ROON_SURFACE)
        .border({ width: { bottom: 1 }, color: ROON_DIVIDER })
        .onClick(() => this.onSelect(sort))
      }, (sort: string) => sort)

      Blank()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ROON_SURFACE)
  }
}
