import { inferDeviceKind } from '../model/DeviceInfo';
import { ROON_DIVIDER, ROON_SURFACE_ALT, ROON_TEXT_SECONDARY } from '../model/Theme';

/** Small monochrome device badge used in the output picker and header. */
@Component
export struct DeviceIcon {
  @Prop deviceName: string = '';
  @Prop iconSize: number = 34;
  @Prop plain: boolean = false;

  private iconRes(): Resource {
    switch (inferDeviceKind(this.deviceName)) {
      case 'phone':
        return $r('sys.symbol.phone_badge_wifi_fill');
      case 'tablet':
        return $r('sys.symbol.pad_and_iphone');
      case 'computer':
        return $r('sys.symbol.computer_fill');
      case 'tv':
        return $r('sys.symbol.full_screen_tv');
      default:
        return $r('sys.symbol.speaker_fill');
    }
  }

  build() {
    Stack() {
      SymbolGlyph(this.iconRes())
        .fontSize(this.iconSize * 0.52)
        .fontColor([ROON_TEXT_SECONDARY])
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .borderRadius(this.plain ? 0 : this.iconSize * 0.3)
    .backgroundColor(this.plain ? Color.Transparent : ROON_SURFACE_ALT)
    .border({ width: this.plain ? 0 : 1, color: ROON_DIVIDER })
  }
}
