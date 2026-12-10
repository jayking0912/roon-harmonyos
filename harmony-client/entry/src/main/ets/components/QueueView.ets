import { QueueItem } from '../model/Types';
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
export struct QueueView {
  @Prop zoneName: string = 'No Zone';
  @Prop items: QueueItem[] = [];
  @Prop loading: boolean = false;
  @StorageLink('appLang') lang: string = 'zh';

  getImageUrl: (imageKey: string) => string = () => '';
  onPlayQueueItem: (queueItemId: number) => void = () => {};
  onRefreshQueue: () => void = () => {};
  onClose: () => void = () => {};

  private formatDuration(totalSec: number): string {
    if (totalSec <= 0) {
      return '--:--';
    }
    const min = Math.floor(totalSec / 60);
    const sec = Math.floor(totalSec % 60);
    const minStr = min < 10 ? '0' + min.toString() : min.toString();
    const secStr = sec < 10 ? '0' + sec.toString() : sec.toString();
    return minStr + ':' + secStr;
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(tr(this.lang, 'queue'))
            .fontSize(20)
            .fontFamily(ROON_FONT_BOLD)
            .fontColor(ROON_TEXT)
          Text(this.zoneName + ' · ' + this.items.length.toString() + ' ' + tr(this.lang, 'tracks_count'))
            .fontSize(12)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button(tr(this.lang, 'refresh'))
          .height(30)
          .fontSize(12)
          .fontFamily(ROON_FONT_MEDIUM)
          .backgroundColor(ROON_SURFACE_ALT)
          .fontColor(ROON_TEXT_SECONDARY)
          .borderRadius(6)
          .onClick(() => this.onRefreshQueue())

        Button(tr(this.lang, 'done'))
          .height(30)
          .fontSize(12)
          .fontFamily(ROON_FONT_MEDIUM)
          .backgroundColor(ROON_ACCENT)
          .fontColor('#FFFFFF')
          .borderRadius(6)
          .onClick(() => this.onClose())
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 12, bottom: 10 })
      .backgroundColor(ROON_SURFACE)
      .border({ width: { bottom: 1 }, color: ROON_DIVIDER })

      if (this.loading && this.items.length === 0) {
        Column() {
          LoadingProgress()
            .width(32)
            .height(32)
            .color(ROON_ACCENT)
          Text(tr(this.lang, 'loading'))
            .fontSize(12)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
            .margin({ top: 10 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.items.length === 0) {
        Column({ space: 6 }) {
          Text(tr(this.lang, 'queue_empty'))
            .fontSize(15)
            .fontFamily(ROON_FONT_MEDIUM)
            .fontColor(ROON_TEXT)
          Text(tr(this.lang, 'queue_empty_hint'))
            .fontSize(12)
            .fontFamily(ROON_FONT)
            .fontColor(ROON_TEXT_TERTIARY)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 0 }) {
          ForEach(this.items, (item: QueueItem, index: number) => {
            ListItem() {
              Row({ space: 12 }) {
                Text((index + 1).toString())
                  .fontSize(12)
                  .fontFamily(ROON_FONT)
                  .fontColor(index === 0 ? ROON_ACCENT : ROON_TEXT_TERTIARY)
                  .width(24)
                  .textAlign(TextAlign.Center)

                if (item.imageKey.length > 0) {
                  Image(this.getImageUrl(item.imageKey))
                    .width(44)
                    .height(44)
                    .borderRadius(4)
                    .objectFit(ImageFit.Cover)
                    .backgroundColor(ROON_SURFACE_ALT)
                } else {
                  Row() {
                    Text('♪')
                      .fontSize(16)
                      .fontColor(ROON_TEXT_TERTIARY)
                  }
                  .width(44)
                  .height(44)
                  .borderRadius(4)
                  .backgroundColor(ROON_SURFACE_ALT)
                  .justifyContent(FlexAlign.Center)
                }

                Column({ space: 2 }) {
                  Text(item.title.length > 0 ? item.title : 'Unknown Track')
                    .fontSize(14)
                    .fontFamily(index === 0 ? ROON_FONT_BOLD : ROON_FONT_MEDIUM)
                    .fontColor(index === 0 ? ROON_ACCENT : ROON_TEXT)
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

                Text(this.formatDuration(item.lengthSeconds))
                  .fontSize(11)
                  .fontFamily(ROON_FONT)
                  .fontColor(ROON_TEXT_TERTIARY)
              }
              .width('100%')
              .padding({ left: 20, right: 20, top: 10, bottom: 10 })
              .backgroundColor(index === 0 ? '#F6F6FF' : ROON_SURFACE)
              .border({ width: { bottom: 1 }, color: ROON_DIVIDER })
              .onClick(() => {
                this.onPlayQueueItem(item.queueItemId);
              })
            }
          }, (item: QueueItem, index: number) => item.queueItemId.toString() + '_' + index.toString())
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
