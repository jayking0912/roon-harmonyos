import { AudioCodecChoice, ConnectionMode, ServerProfile, SoodCoreInfo } from '../model/Types';
import {
  ROON_ACCENT,
  ROON_ACCENT_SOFT,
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
import { cloneProfile, formatSsidList, parseSsidList, validateProfile } from '../store/ProfileRouting';

@Component
export struct ServerConfigSheet {
  @Prop initialName: string = '';
  @Prop initialLanUrl: string = '';
  @Prop initialWanUrl: string = '';
  @Prop initialToken: string = '';
  @Prop initialSsidsCsv: string = '';
  @Prop initialMode: ConnectionMode = 'auto';
  @Prop initialCodec: AudioCodecChoice = 'opus';
  @Prop initialEnableLocal: boolean = true;
  @Prop initialDirectHost: string = '';
  @Prop initialDirectPort: number = 9100;
  @Prop profileId: string = 'default';
  @Prop extensionToken: string = '';
  @Prop currentWifiSsid: string = '';
  @Prop discoveredCores: SoodCoreInfo[] = [];

  @State draftName: string = '';
  @State draftLanUrl: string = '';
  @State draftWanUrl: string = '';
  @State draftToken: string = '';
  @State draftSsidsCsv: string = '';
  @State draftMode: ConnectionMode = 'auto';
  @State draftCodec: AudioCodecChoice = 'opus';
  @State draftEnableLocal: boolean = true;
  @State draftDirectHost: string = '';
  @State draftDirectPortText: string = '9100';
  @State validationError: string = '';
  @State scanning: boolean = false;

  onScanCores: () => void = () => {};
  onSaveAndConnect: (profile: ServerProfile) => void = () => {};
  onCancel: () => void = () => {};

  aboutToAppear(): void {
    this.draftName = this.initialName;
    this.draftLanUrl = this.initialLanUrl;
    this.draftWanUrl = this.initialWanUrl;
    this.draftToken = this.initialToken;
    this.draftSsidsCsv = this.initialSsidsCsv;
    this.draftMode = this.initialMode;
    this.draftCodec = this.initialCodec;
    this.draftEnableLocal = this.initialEnableLocal;
    this.draftDirectHost = this.initialDirectHost;
    this.draftDirectPortText = (this.initialDirectPort > 0 ? this.initialDirectPort : 9100).toString();
  }

  private buildDraftProfile(): ServerProfile {
    const p = new ServerProfile();
    p.id = this.profileId.length > 0 ? this.profileId : 'default';
    p.name = this.draftName.trim().length > 0 ? this.draftName.trim() : 'Roon Gateway';
    p.lanUrl = this.draftLanUrl.trim();
    p.wanUrl = this.draftWanUrl.trim();
    p.bearerToken = this.draftToken.trim();
    p.homeWifiSsids = parseSsidList(this.draftSsidsCsv);
    p.preferredMode = this.draftMode;
    p.audioCodec = this.draftCodec;
    p.enableLocalPlayback = this.draftEnableLocal;
    p.directRoonHost = this.draftDirectHost.trim();
    const parsedPort = parseInt(this.draftDirectPortText.trim(), 10);
    p.directRoonPort = isNaN(parsedPort) ? 9100 : parsedPort;
    p.roonExtensionToken = this.extensionToken;
    p.autoConnect = true;
    return cloneProfile(p);
  }

  private handleSubmit(): void {
    const draft = this.buildDraftProfile();
    const err = validateProfile(draft);
    if (err.length > 0) {
      this.validationError = err;
      return;
    }
    this.validationError = '';
    this.onSaveAndConnect(draft);
  }

  @Builder
  private sectionLabel(text: string) {
    Text(text)
      .fontSize(11)
      .fontFamily(ROON_FONT_MEDIUM)
      .fontColor(ROON_TEXT_TERTIARY)
      .margin({ top: 16, bottom: 6 })
      .width('100%')
  }

  build() {
    Column() {
      Row() {
        Text('Gateway & Server URL')
          .fontSize(20)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(ROON_TEXT)
        Blank()
        Button('Close')
          .height(34)
          .fontSize(13)
          .backgroundColor(ROON_SURFACE_ALT)
          .fontColor(ROON_TEXT_SECONDARY)
          .onClick(() => this.onCancel())
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 16, bottom: 10 })

      Scroll() {
        Column() {
          if (this.validationError.length > 0) {
            Text(this.validationError)
              .fontSize(13)
              .fontFamily(ROON_FONT)
              .fontColor(ROON_ERROR)
              .backgroundColor('#FBEAEA')
              .borderRadius(8)
              .padding(10)
              .width('100%')
              .margin({ bottom: 8 })
          }

          this.sectionLabel('Profile Name')
          TextInput({ text: this.draftName, placeholder: 'Home Gateway' })
            .height(44)
            .backgroundColor(ROON_SURFACE_ALT)
            .fontColor(ROON_TEXT)
            .placeholderColor(ROON_TEXT_TERTIARY)
            .borderRadius(10)
            .onChange((val: string) => {
              this.draftName = val;
            })

          this.sectionLabel('Companion Gateway Public / WAN URL (HTTPS)')
          TextInput({ text: this.draftWanUrl, placeholder: 'https://roon.example.com' })
            .height(44)
            .backgroundColor(ROON_SURFACE_ALT)
            .fontColor(ROON_TEXT)
            .placeholderColor(ROON_TEXT_TERTIARY)
            .borderRadius(10)
            .onChange((val: string) => {
              this.draftWanUrl = val;
            })

          this.sectionLabel('Companion Gateway LAN URL')
          TextInput({ text: this.draftLanUrl, placeholder: 'http://192.168.1.20:9400' })
            .height(44)
            .backgroundColor(ROON_SURFACE_ALT)
            .fontColor(ROON_TEXT)
            .placeholderColor(ROON_TEXT_TERTIARY)
            .borderRadius(10)
            .onChange((val: string) => {
              this.draftLanUrl = val;
            })

          this.sectionLabel('Gateway Bearer Token')
          TextInput({ text: this.draftToken, placeholder: 'Shared secret token' })
            .type(InputType.Password)
            .height(44)
            .backgroundColor(ROON_SURFACE_ALT)
            .fontColor(ROON_TEXT)
            .placeholderColor(ROON_TEXT_TERTIARY)
            .borderRadius(10)
            .onChange((val: string) => {
              this.draftToken = val;
            })

          this.sectionLabel('Home Wi-Fi SSIDs (used by AUTO routing)')
          Row({ space: 8 }) {
            TextInput({ text: this.draftSsidsCsv, placeholder: 'HomeWiFi_5G, Mesh_LAN' })
              .layoutWeight(1)
              .height(44)
              .backgroundColor(ROON_SURFACE_ALT)
              .fontColor(ROON_TEXT)
              .placeholderColor(ROON_TEXT_TERTIARY)
              .borderRadius(10)
              .onChange((val: string) => {
                this.draftSsidsCsv = val;
              })
            if (this.currentWifiSsid.length > 0) {
              Button('+ Wi-Fi')
                .height(44)
                .fontSize(12)
                .backgroundColor(ROON_SURFACE_ALT)
                .fontColor(ROON_ACCENT)
                .onClick(() => {
                  const list = parseSsidList(this.draftSsidsCsv);
                  if (list.indexOf(this.currentWifiSsid) < 0) {
                    list.push(this.currentWifiSsid);
                  }
                  this.draftSsidsCsv = formatSsidList(list);
                })
            }
          }
          .width('100%')

          this.sectionLabel('Routing (Automatic by Default)')
          Row({ space: 8 }) {
            ForEach(['auto', 'lan', 'wan'] as ConnectionMode[], (modeItem: ConnectionMode) => {
              Button(modeItem === 'auto' ? 'AUTO' : (modeItem === 'lan' ? 'LAN ONLY' : 'WAN ONLY'))
                .layoutWeight(1)
                .height(38)
                .fontSize(12)
                .backgroundColor(this.draftMode === modeItem ? ROON_ACCENT : ROON_SURFACE_ALT)
                .fontColor(this.draftMode === modeItem ? '#FFFFFF' : ROON_TEXT_SECONDARY)
                .onClick(() => {
                  this.draftMode = modeItem;
                })
            })
          }
          .width('100%')
          Text('AUTO tries the LAN URL first on your home Wi-Fi, falls back to the public URL, and re-switches when the network changes.')
            .fontSize(10)
            .fontColor(ROON_TEXT_TERTIARY)
            .width('100%')

          Row() {
            Column({ space: 2 }) {
              Text('Local Phone Playback (OHAudio)')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(ROON_TEXT)
              Text('Stream Roon Zone audio onto this HarmonyOS device')
                .fontSize(11)
                .fontColor(ROON_TEXT_TERTIARY)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.draftEnableLocal })
              .selectedColor(ROON_ACCENT)
              .onChange((isOn: boolean) => {
                this.draftEnableLocal = isOn;
              })
          }
          .width('100%')
          .margin({ top: 16, bottom: 8 })

          if (this.draftEnableLocal) {
            this.sectionLabel('WAN / LAN Audio Stream Codec')
            Row({ space: 8 }) {
              ForEach(['opus', 'flac', 'pcm'] as AudioCodecChoice[], (codecItem: AudioCodecChoice) => {
                Button(codecItem.toUpperCase())
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(12)
                  .backgroundColor(this.draftCodec === codecItem ? ROON_ACCENT : ROON_SURFACE_ALT)
                  .fontColor(this.draftCodec === codecItem ? '#FFFFFF' : ROON_TEXT_SECONDARY)
                  .onClick(() => {
                    this.draftCodec = codecItem;
                  })
              })
            }
            .width('100%')
          }

          Row() {
            Text('Direct Roon Core (SOOD Fallback)')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(ROON_TEXT_SECONDARY)
            Blank()
            Button(this.scanning ? 'Scanning...' : 'Scan LAN')
              .height(30)
              .fontSize(11)
              .backgroundColor(ROON_SURFACE_ALT)
              .fontColor(ROON_ACCENT)
              .onClick(() => {
                this.scanning = true;
                this.onScanCores();
                setTimeout(() => {
                  this.scanning = false;
                }, 2200);
              })
          }
          .width('100%')
          .margin({ top: 16, bottom: 6 })

          Row({ space: 8 }) {
            TextInput({ text: this.draftDirectHost, placeholder: 'Core IP (e.g. 192.0.2.10)' })
              .layoutWeight(3)
              .height(42)
              .backgroundColor(ROON_SURFACE_ALT)
              .fontColor(ROON_TEXT)
              .placeholderColor(ROON_TEXT_TERTIARY)
              .borderRadius(10)
              .onChange((val: string) => {
                this.draftDirectHost = val;
              })
            TextInput({ text: this.draftDirectPortText, placeholder: '9100' })
              .layoutWeight(1)
              .height(42)
              .backgroundColor(ROON_SURFACE_ALT)
              .fontColor(ROON_TEXT)
              .placeholderColor(ROON_TEXT_TERTIARY)
              .borderRadius(10)
              .onChange((val: string) => {
                this.draftDirectPortText = val;
              })
          }
          .width('100%')

          if (this.discoveredCores.length > 0) {
            Column({ space: 6 }) {
              ForEach(this.discoveredCores, (core: SoodCoreInfo) => {
                Row() {
                  Column({ space: 2 }) {
                    Text(core.name.length > 0 ? core.name : core.host)
                      .fontSize(13)
                      .fontColor('#E4EBFA')
                    Text(core.host + ':' + core.httpPort.toString() + '  •  ' + core.displayVersion)
                      .fontSize(11)
                      .fontColor('#8290A8')
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Text('Use')
                    .fontSize(12)
                    .fontColor(ROON_ACCENT)
                }
                .width('100%')
                .padding(10)
                .backgroundColor('#171D29')
                .borderRadius(10)
                .onClick(() => {
                  this.draftDirectHost = core.host;
                  this.draftDirectPortText = core.httpPort.toString();
                })
              }, (core: SoodCoreInfo) => core.uniqueId + core.host)
            }
            .width('100%')
            .margin({ top: 8 })
          }

          Button('Save & Connect')
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontFamily(ROON_FONT_MEDIUM)
            .backgroundColor(ROON_ACCENT)
            .fontColor('#FFFFFF')
            .borderRadius(8)
            .margin({ top: 20, bottom: 24 })
            .onClick(() => this.handleSubmit())
        }
        .padding({ left: 18, right: 18 })
      }
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ROON_SURFACE)
  }
}
