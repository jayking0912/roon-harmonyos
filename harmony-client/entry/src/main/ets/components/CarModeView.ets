import { promptAction } from '@kit.ArkUI';
import { BrowseItem, BrowsePageData, QueueItem } from '../model/Types';
import { activeLineIndex, LyricLine, LyricsDocument } from '../model/LyricsModel';
import { LyricsClient } from '../network/LyricsClient';
import { TransportControlAction } from '../network/MooClient';
import { ROON_FONT, ROON_FONT_BOLD, ROON_FONT_MEDIUM } from '../model/Theme';

/**
 * Dedicated head-unit surface for the car.
 *
 * The layout is intentionally different from the phone app: a persistent left rail, a
 * landscape "now playing" split view, large playlist/artist shelves and an immersive
 * full-screen artwork + synced-lyrics stage. It is driven by browse callbacks from Index
 * so the same Roon session powers both surfaces.
 */

const CAR_BG = '#07090C';
const CAR_PANEL = '#11161F';
const CAR_PANEL_HI = '#1A2130';
const CAR_TEXT = '#F5F7FB';
const CAR_MUTED = '#97A1B2';
const CAR_DIM = '#667085';
const CAR_ACCENT = '#7C7CF5';
const CAR_ACCENT_SOFT = '#232746';
const CAR_LINE = '#232A36';
const CAR_OK = '#4CC38A';

class CarCrumb {
  hierarchy: string = '';
  itemKey: string = '';
  title: string = '';

  constructor(hierarchy: string, itemKey: string, title: string) {
    this.hierarchy = hierarchy;
    this.itemKey = itemKey;
    this.title = title;
  }
}

@Component
export struct CarModeView {
  @Prop zoneName: string = '';
  @Prop zoneState: string = 'stopped';
  @Prop @Watch('onTrackChanged') trackTitle: string = '';
  @Prop @Watch('onTrackChanged') artistName: string = '';
  @Prop albumDetail: string = '';
  @Prop artworkUrl: string = '';
  @Prop seekSec: number = 0;
  @Prop durationSec: number = 0;
  @Prop isSeekAllowed: boolean = false;
  @Prop volumeValue: number = 50;
  @Prop volumeMin: number = 0;
  @Prop volumeMax: number = 100;
  @Prop hasVolume: boolean = false;
  @Prop connectionLabel: string = '';
  @Prop coreName: string = '';
  @Prop queueItems: QueueItem[] = [];
  @Prop @Watch('onGatewayChanged') gatewayReady: boolean = false;
  @Prop @Watch('onEndpointChanged') gatewayBaseUrl: string = '';
  @Prop @Watch('onEndpointChanged') bearerToken: string = '';
  @StorageLink('appLang') lang: string = 'zh';

  @State section: string = 'playing';
  @State playlists: BrowseItem[] = [];
  @State artists: BrowseItem[] = [];
  @State rootsLoaded: boolean = false;
  @State rootLoading: boolean = false;
  @State sectionError: string = '';
  @State levels: CarCrumb[] = [];
  @State detailItems: BrowseItem[] = [];
  @State detailTitle: string = '';
  @State detailLoading: boolean = false;
  @State detailError: string = '';
  @State fullScreen: boolean = false;
  @State lyricsDoc: LyricsDocument = new LyricsDocument();
  @State lyricsLoading: boolean = false;
  @State lyricsKey: string = '';

  onTransportControl: (action: TransportControlAction) => void = () => {};
  onSeek: (sec: number) => void = () => {};
  onVolumeChange: (value: number) => void = () => {};
  onExit: () => void = () => {};
  onOpenQueue: () => void = () => {};
  onPlayQueueItem: (queueItemId: number) => void = () => {};
  getImageUrl: (imageKey: string, size: number) => string = () => '';
  onBrowse: (hierarchy: string, itemKey: string, popAll: boolean) => Promise<BrowsePageData> =
    async (hierarchy: string, itemKey: string, popAll: boolean): Promise<BrowsePageData> => {
      return new BrowsePageData();
    };
  onPlayItem: (hierarchy: string, itemKey: string) => Promise<void> =
    async (hierarchy: string, itemKey: string): Promise<void> => {};

  private lyricsClient: LyricsClient | null = null;

  aboutToAppear(): void {
    this.rebuildLyricsClient();
    if (this.gatewayReady) {
      this.loadRoots().catch(() => {});
    }
    this.fetchLyrics().catch(() => {});
  }

  private t(zh: string, en: string): string {
    return this.lang === 'zh' ? zh : en;
  }

  private rebuildLyricsClient(): void {
    this.lyricsClient = new LyricsClient(this.gatewayBaseUrl, this.bearerToken);
    this.lyricsKey = '';
  }

  private onEndpointChanged(): void {
    this.rebuildLyricsClient();
    if (this.trackTitle.length > 0) {
      this.fetchLyrics().catch(() => {});
    }
  }

  private onGatewayChanged(): void {
    if (this.gatewayReady) {
      this.rootsLoaded = false;
      this.loadRoots().catch(() => {});
    }
  }

  private onTrackChanged(): void {
    this.lyricsKey = '';
    this.lyricsDoc = new LyricsDocument();
    this.fetchLyrics().catch(() => {});
  }

  private async loadRoots(): Promise<void> {
    if (!this.gatewayReady || this.rootLoading) {
      return;
    }
    this.rootLoading = true;
    this.sectionError = '';
    try {
      const pl = await this.onBrowse('playlists', '', true);
      this.playlists = pl.items;
      const ar = await this.onBrowse('artists', '', true);
      this.artists = ar.items;
      this.rootsLoaded = true;
    } catch (_err) {
      this.rootsLoaded = false;
      this.sectionError = this.t('无法加载资料库，请检查网关连接', 'Could not load the library. Check the gateway.');
    } finally {
      this.rootLoading = false;
    }
  }

  private switchSection(next: string): void {
    this.section = next;
    this.levels = [];
    this.detailItems = [];
    this.detailError = '';
    if ((next === 'playlists' || next === 'artists') && !this.rootsLoaded && !this.rootLoading) {
      this.loadRoots().catch(() => {});
    }
  }

  private formatSeconds(totalSec: number): string {
    const clean = Math.max(0, Math.floor(totalSec));
    const min = Math.floor(clean / 60);
    const sec = clean % 60;
    return (min < 10 ? '0' + min.toString() : min.toString()) + ':' +
      (sec < 10 ? '0' + sec.toString() : sec.toString());
  }

  private stateLabel(): string {
    if (this.zoneState === 'playing') {
      return this.t('正在播放', 'Playing');
    }
    if (this.zoneState === 'paused') {
      return this.t('已暂停', 'Paused');
    }
    return this.t('待机', 'Idle');
  }

  private artwork(size: number): string {
    return this.artworkUrl.length > 0 ? this.artworkUrl : '';
  }

  private async fetchLyrics(): Promise<void> {
    const title = this.trackTitle.trim();
    const artist = this.artistName.trim();
    if (title.length === 0 || this.gatewayBaseUrl.length === 0 || this.lyricsClient === null) {
      return;
    }
    const key = title + '|' + artist + '|' + this.albumDetail + '|' + Math.round(this.durationSec).toString();
    if (key === this.lyricsKey) {
      return;
    }
    this.lyricsKey = key;
    this.lyricsLoading = true;
    const doc = await this.lyricsClient.fetch(title, artist, this.albumDetail, this.durationSec);
    if (this.lyricsKey !== key) {
      return;
    }
    this.lyricsDoc = doc;
    this.lyricsLoading = false;
  }

  private activeLyricIndex(): number {
    if (!this.lyricsDoc.synced || this.lyricsDoc.lines.length === 0) {
      return -1;
    }
    return activeLineIndex(this.lyricsDoc.lines, this.seekSec * 1000);
  }

  private lyricWindow(): LyricLine[] {
    const lines = this.lyricsDoc.lines;
    if (lines.length === 0) {
      return [];
    }
    const active = Math.max(0, this.activeLyricIndex());
    let start = active - 2;
    if (start < 0) {
      start = 0;
    }
    const end = Math.min(lines.length, start + 7);
    const out: LyricLine[] = [];
    for (let i = start; i < end; i++) {
      out.push(lines[i]);
    }
    return out;
  }

  private playItem(hierarchy: string, item: BrowseItem): void {
    this.onPlayItem(hierarchy.length > 0 ? hierarchy : this.currentHierarchy(), item.itemKey)
      .then(() => {
        promptAction.showToast({ message: this.t('正在播放 ', 'Playing ') + item.title, duration: 1600 });
      })
      .catch(() => {
        promptAction.showToast({ message: this.t('无法播放该项目', 'Unable to play this item'), duration: 2000 });
      });
  }

  private currentHierarchy(): string {
    if (this.levels.length > 0) {
      return this.levels[this.levels.length - 1].hierarchy;
    }
    return this.section === 'artists' ? 'artists' : 'playlists';
  }

  private openDetail(hierarchy: string, item: BrowseItem, playFirst: boolean = false): void {
    const crumbs: CarCrumb[] = [];
    for (let i = 0; i < this.levels.length; i++) {
      crumbs.push(this.levels[i]);
    }
    crumbs.push(new CarCrumb(hierarchy, item.itemKey, item.title));
    this.levels = crumbs;
    this.detailItems = [];
    this.loadDetail(hierarchy, item.itemKey, playFirst).catch(() => {});
  }

  /**
   * Roon's public browse API only exposes a play action for leaf music items. Containers
   * (playlists, artists, albums without an explicit action) must be opened first, so we
   * drill down until we reach something playable.
   */
  private actOnDetailItem(item: BrowseItem): void {
    const hierarchy = this.currentHierarchy();
    const playable = hierarchy === 'playlists' ||
      this.levels.length >= 2 ||
      item.actionType === 'play' ||
      item.action.length > 0;
    if (playable) {
      this.playItem(hierarchy, item);
    } else {
      this.openDetail(hierarchy, item);
    }
  }

  private async loadDetail(hierarchy: string, itemKey: string, playFirst: boolean = false): Promise<void> {
    this.detailLoading = true;
    this.detailError = '';
    try {
      const page = await this.onBrowse(hierarchy, itemKey, false);
      this.detailItems = page.items;
      this.detailTitle = page.list.title.length > 0 ? page.list.title : this.levels[this.levels.length - 1].title;
      if (playFirst && this.detailItems.length > 0) {
        this.playItem(hierarchy, this.detailItems[0]);
      }
    } catch (_err) {
      this.detailItems = [];
      this.detailError = this.t('加载失败', 'Failed to load');
    } finally {
      this.detailLoading = false;
    }
  }

  private goBack(): void {
    if (this.levels.length <= 1) {
      this.levels = [];
      this.detailItems = [];
      this.detailError = '';
      return;
    }
    const next: CarCrumb[] = [];
    for (let i = 0; i < this.levels.length - 1; i++) {
      next.push(this.levels[i]);
    }
    this.levels = next;
    const crumb = next[next.length - 1];
    this.loadDetail(crumb.hierarchy, crumb.itemKey).catch(() => {});
  }

  private sectionTitle(): string {
    if (this.section === 'playlists') {
      return this.t('歌单', 'Playlists');
    }
    if (this.section === 'artists') {
      return this.t('歌手', 'Artists');
    }
    if (this.section === 'queue') {
      return this.t('播放队列', 'Queue');
    }
    return this.t('正在播放', 'Now Playing');
  }

  private openFullScreen(): void {
    this.fullScreen = true;
    if (this.lyricsKey.length === 0) {
      this.fetchLyrics().catch(() => {});
    }
  }

  // ------------------------------- navigation -------------------------------

  @Builder
  private navItem(key: string, icon: Resource, zh: string, en: string) {
    Column({ space: 5 }) {
      SymbolGlyph(icon)
        .fontSize(26)
        .fontColor([this.section === key ? CAR_ACCENT : CAR_MUTED])
      Text(this.t(zh, en))
        .fontSize(12)
        .fontFamily(this.section === key ? ROON_FONT_MEDIUM : ROON_FONT)
        .fontColor(this.section === key ? CAR_TEXT : CAR_MUTED)
    }
    .width(92)
    .height(74)
    .borderRadius(18)
    .backgroundColor(this.section === key ? CAR_ACCENT_SOFT : Color.Transparent)
    .justifyContent(FlexAlign.Center)
    .onClick(() => this.switchSection(key))
  }

  @Builder
  private navRail() {
    Column() {
      Row({ space: 10 }) {
        Column() {
        }
        .width(12)
        .height(12)
        .borderRadius(6)
        .backgroundColor(CAR_ACCENT)
        Text('ROON')
          .fontSize(18)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(CAR_TEXT)
      }
      .width('100%')
      .padding({ left: 16, bottom: 22 })

      this.navItem('playing', $r('sys.symbol.play_fill'), '正在播放', 'Playing')
      this.navItem('playlists', $r('sys.symbol.list_bullet'), '歌单', 'Playlists')
      this.navItem('artists', $r('sys.symbol.music'), '歌手', 'Artists')
      this.navItem('queue', $r('sys.symbol.music_note_radiowaves_left_and_right'), '队列', 'Queue')

      Blank()

      Column({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.chevron_backward'))
          .fontSize(22)
          .fontColor([CAR_MUTED])
        Text(this.t('退出', 'Exit'))
          .fontSize(11)
          .fontColor(CAR_MUTED)
      }
      .width(92)
      .height(64)
      .justifyContent(FlexAlign.Center)
      .onClick(() => this.onExit())
    }
    .width(112)
    .height('100%')
    .padding({ top: 18, bottom: 14 })
    .backgroundColor('#0A0D13')
    .border({ width: { right: 1 }, color: CAR_LINE })
  }

  @Builder
  private headerBar() {
    Row({ space: 14 }) {
      Column({ space: 2 }) {
        Text(this.sectionTitle())
          .fontSize(26)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(CAR_TEXT)
        Text(this.zoneName.length > 0 ? this.zoneName : this.t('未选择输出', 'No zone'))
          .fontSize(12)
          .fontFamily(ROON_FONT)
          .fontColor(CAR_DIM)
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      Row({ space: 7 }) {
        Column() {
        }
        .width(8)
        .height(8)
        .borderRadius(4)
        .backgroundColor(this.zoneState === 'playing' ? CAR_OK : CAR_DIM)
        Text(this.stateLabel())
          .fontSize(12)
          .fontColor(CAR_MUTED)
      }
      .padding({ left: 10, right: 12 })
      .height(30)
      .borderRadius(15)
      .backgroundColor(CAR_PANEL)

      Text(this.connectionLabel)
        .fontSize(11)
        .fontColor(CAR_DIM)

      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.chevron_forward'))
          .fontSize(15)
          .fontColor([CAR_MUTED])
        Text(this.coreName.length > 0 ? this.coreName : 'Roon')
          .fontSize(12)
          .fontFamily(ROON_FONT_MEDIUM)
          .fontColor(CAR_MUTED)
      }
      .height(32)
      .padding({ left: 12, right: 10 })
      .borderRadius(16)
      .backgroundColor(CAR_PANEL)
    }
    .width('100%')
    .height(72)
    .padding({ left: 24, right: 24 })
    .border({ width: { bottom: 1 }, color: CAR_LINE })
  }

  // ------------------------------- now playing -------------------------------

  @Builder
  private artworkBlock(size: number) {
    Stack({ alignContent: Alignment.BottomEnd }) {
      if (this.artworkUrl.length > 0) {
        Image(this.artworkUrl)
          .width(size)
          .height(size)
          .borderRadius(22)
          .objectFit(ImageFit.Cover)
          .shadow({ radius: 40, color: '#80000000', offsetY: 18 })
      } else {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.music'))
            .fontSize(58)
            .fontColor(['#3C4658'])
          Text('ROON')
            .fontSize(20)
            .fontFamily(ROON_FONT_BOLD)
            .fontColor('#2E3644')
        }
        .width(size)
        .height(size)
        .borderRadius(22)
        .backgroundColor(CAR_PANEL)
        .justifyContent(FlexAlign.Center)
      }

      Button() {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.full_screen_tv'))
            .fontSize(16)
            .fontColor(['#FFFFFF'])
          Text(this.t('全屏', 'Full'))
            .fontSize(11)
            .fontFamily(ROON_FONT_MEDIUM)
            .fontColor('#FFFFFF')
        }
      }
      .height(34)
      .padding({ left: 12, right: 12 })
      .backgroundColor('#CC000000')
      .borderRadius(17)
      .margin({ right: 12, bottom: 12 })
      .onClick(() => this.openFullScreen())
    }
    .onClick(() => this.openFullScreen())
  }

  @Builder
  private transportRow() {
    Row({ space: 18 }) {
      Button() {
        SymbolGlyph($r('sys.symbol.backward_end_fill'))
          .fontSize(32)
          .fontColor([CAR_TEXT])
      }
      .width(64)
      .height(64)
      .backgroundColor(CAR_PANEL_HI)
      .borderRadius(32)
      .onClick(() => this.onTransportControl('previous'))

      Button() {
        SymbolGlyph(this.zoneState === 'playing' ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
          .fontSize(40)
          .fontColor(['#FFFFFF'])
      }
      .width(86)
      .height(86)
      .backgroundColor(CAR_ACCENT)
      .borderRadius(43)
      .shadow({ radius: 18, color: '#557C7CF5', offsetY: 6 })
      .onClick(() => this.onTransportControl('playpause'))

      Button() {
        SymbolGlyph($r('sys.symbol.forward_end_fill'))
          .fontSize(32)
          .fontColor([CAR_TEXT])
      }
      .width(64)
      .height(64)
      .backgroundColor(CAR_PANEL_HI)
      .borderRadius(32)
      .onClick(() => this.onTransportControl('next'))
    }
  }

  @Builder
  private progressBlock() {
    Column({ space: 2 }) {
      Slider({
        value: this.seekSec,
        min: 0,
        max: this.durationSec > 0 ? this.durationSec : 1,
        step: 1,
        style: SliderStyle.OutSet
      })
        .width('100%')
        .height(26)
        .trackColor(CAR_PANEL_HI)
        .selectedColor(CAR_ACCENT)
        .blockColor(CAR_TEXT)
        .enabled(this.isSeekAllowed)
        .onChange((value: number, mode: SliderChangeMode) => {
          if (mode === SliderChangeMode.End) {
            this.onSeek(value);
          }
        })

      Row() {
        Text(this.formatSeconds(this.seekSec))
          .fontSize(12)
          .fontColor(CAR_DIM)
        Blank()
        Text(this.formatSeconds(this.durationSec))
          .fontSize(12)
          .fontColor(CAR_DIM)
      }
      .width('100%')
    }
    .width('100%')
    .margin({ top: 8, bottom: 2 })
  }

  @Builder
  private volumeBlock() {
    if (this.hasVolume) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.speaker_minus'))
          .fontSize(18)
          .fontColor([CAR_MUTED])
        Slider({
          value: this.volumeValue,
          min: this.volumeMin,
          max: this.volumeMax > this.volumeMin ? this.volumeMax : 100,
          step: 1,
          style: SliderStyle.InSet
        })
          .layoutWeight(1)
          .height(24)
          .trackColor(CAR_PANEL_HI)
          .selectedColor(CAR_ACCENT)
          .blockColor(CAR_TEXT)
          .onChange((value: number, mode: SliderChangeMode) => {
            if (mode === SliderChangeMode.End) {
              this.onVolumeChange(value);
            }
          })
        SymbolGlyph($r('sys.symbol.speaker_plus'))
          .fontSize(18)
          .fontColor([CAR_MUTED])
      }
      .width('100%')
    }
  }

  @Builder
  private playingView() {
    Row({ space: 34 }) {
      Column({ space: 14 }) {
        this.artworkBlock(352)
        Row({ space: 8 }) {
          this.chip(this.t('全屏封面', 'Full screen'), $r('sys.symbol.full_screen_tv'), () => this.openFullScreen())
          this.chip(this.t('歌词', 'Lyrics'), $r('sys.symbol.music_mic'), () => this.openFullScreen())
          this.chip(this.t('队列', 'Queue'), $r('sys.symbol.list_bullet'), () => this.switchSection('queue'))
        }
      }
      .width(352)

      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text(this.t('正在播放', 'NOW PLAYING'))
            .fontSize(11)
            .fontFamily(ROON_FONT_MEDIUM)
            .fontColor(CAR_ACCENT)
          if (this.albumDetail.length > 0) {
            Text('· ' + this.albumDetail)
              .fontSize(12)
              .fontColor(CAR_DIM)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')

        Text(this.trackTitle.length > 0 ? this.trackTitle : this.t('暂无正在播放', 'Nothing playing'))
          .fontSize(38)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(CAR_TEXT)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Text(this.artistName.length > 0 ? this.artistName : '—')
          .fontSize(20)
          .fontFamily(ROON_FONT)
          .fontColor(CAR_MUTED)
          .maxLines(1)
          .width('100%')

        this.progressBlock()

        Row({ space: 24 }) {
          this.transportRow()
          Blank()
          Column({ space: 2 }) {
            Text(this.t('音量', 'Volume'))
              .fontSize(10)
              .fontColor(CAR_DIM)
            this.volumeBlock()
          }
          .width(220)
        }
        .width('100%')
        .margin({ top: 2 })

        Blank()

        this.lyricPreview()
      }
      .layoutWeight(1)
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 26, right: 26, top: 22, bottom: 18 })
  }

  private currentLyricText(): string {
    if (!this.lyricsDoc.synced || this.lyricsDoc.lines.length === 0) {
      return '';
    }
    const active = this.activeLyricIndex();
    if (active < 0) {
      return this.lyricsDoc.lines[0].text;
    }
    return this.lyricsDoc.lines[active].text;
  }

  private nextLyricText(): string {
    if (!this.lyricsDoc.synced || this.lyricsDoc.lines.length === 0) {
      return '';
    }
    const active = this.activeLyricIndex();
    const current = this.currentLyricText();
    let next = active + 1;
    while (next >= 0 && next < this.lyricsDoc.lines.length &&
      this.lyricsDoc.lines[next].text === current) {
      next++;
    }
    if (next >= 0 && next < this.lyricsDoc.lines.length) {
      return this.lyricsDoc.lines[next].text;
    }
    return '';
  }

  @Builder
  private lyricPreview() {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.music_mic'))
          .fontSize(13)
          .fontColor([CAR_ACCENT])
        Text(this.t('歌词', 'LYRICS'))
          .fontSize(10)
          .fontFamily(ROON_FONT_MEDIUM)
          .fontColor(CAR_ACCENT)
        Blank()
        Row({ space: 2 }) {
          Text(this.t('全屏歌词', 'Full lyrics'))
            .fontSize(10)
            .fontColor(CAR_DIM)
          SymbolGlyph($r('sys.symbol.chevron_forward'))
            .fontSize(12)
            .fontColor([CAR_DIM])
        }
      }
      .width('100%')

      if (this.lyricsLoading && !this.lyricsDoc.found) {
        Text(this.t('歌词匹配中…', 'Matching lyrics…'))
          .fontSize(15)
          .fontColor(CAR_DIM)
          .width('100%')
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
      } else if (this.currentLyricText().length > 0) {
        Text(this.currentLyricText())
          .fontSize(19)
          .fontFamily(ROON_FONT_MEDIUM)
          .fontColor(CAR_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
        Text(this.nextLyricText())
          .fontSize(13)
          .fontColor(CAR_DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)
      } else {
        Text(this.t('暂无歌词 · 点击进入全屏歌词', 'No lyrics yet · tap for full screen'))
          .fontSize(13)
          .fontColor(CAR_DIM)
          .width('100%')
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .height(118)
    .padding({ left: 16, right: 16, top: 12, bottom: 10 })
    .backgroundColor(CAR_PANEL)
    .borderRadius(16)
    .onClick(() => this.openFullScreen())
  }

  @Builder
  private chip(label: string, icon: Resource, action: () => void) {
    Button() {
      Row({ space: 6 }) {
        SymbolGlyph(icon)
          .fontSize(15)
          .fontColor([CAR_MUTED])
        Text(label)
          .fontSize(11)
          .fontFamily(ROON_FONT_MEDIUM)
          .fontColor(CAR_MUTED)
      }
    }
    .height(32)
    .padding({ left: 12, right: 12 })
    .backgroundColor(CAR_PANEL)
    .borderRadius(16)
    .onClick(action)
  }

  // ------------------------------- shelves -------------------------------

  @Builder
  private playlistCard(item: BrowseItem) {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        if (item.imageKey.length > 0) {
          Image(this.getImageUrl(item.imageKey, 500))
            .width('100%')
            .aspectRatio(1)
            .borderRadius(14)
            .objectFit(ImageFit.Cover)
        } else {
          Column() {
            Text(item.title.length > 0 ? item.title.substring(0, 1) : '♫')
              .fontSize(58)
              .fontFamily(ROON_FONT_BOLD)
              .fontColor('#6E7A96')
          }
          .width('100%')
          .aspectRatio(1)
          .borderRadius(14)
          .linearGradient({ angle: 145, colors: [['#232A44', 0.0], ['#141A28', 1.0]] })
          .justifyContent(FlexAlign.Center)
        }

        Button() {
          SymbolGlyph($r('sys.symbol.play_fill'))
            .fontSize(24)
            .fontColor(['#FFFFFF'])
        }
        .width(52)
        .height(52)
        .backgroundColor(CAR_ACCENT)
        .borderRadius(26)
        .margin({ right: 10, bottom: 10 })
        .onClick(() => this.openDetail('playlists', item, true))
      }
      .onClick(() => this.openDetail('playlists', item))

      Row({ space: 6 }) {
        Column({ space: 1 }) {
          Text(item.title)
            .fontSize(17)
            .fontFamily(ROON_FONT_MEDIUM)
            .fontColor(CAR_TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.playlistSubtitle(item))
            .fontSize(11)
            .fontColor(CAR_DIM)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button() {
          SymbolGlyph($r('sys.symbol.chevron_forward'))
            .fontSize(16)
            .fontColor([CAR_MUTED])
        }
        .width(32)
        .height(32)
        .backgroundColor(CAR_PANEL_HI)
        .borderRadius(16)
        .onClick(() => this.openDetail('playlists', item))
      }
      .width('100%')
    }
    .padding(10)
    .backgroundColor(CAR_PANEL)
    .borderRadius(18)
    .onClick(() => this.openDetail('playlists', item))
  }

  private playlistSubtitle(item: BrowseItem): string {
    const raw = item.subtitle.length > 0 ? item.subtitle : this.t('Roon 歌单', 'Roon playlist');
    if (this.lang === 'zh' && raw.endsWith('Tracks')) {
      return raw.substring(0, raw.length - 6).trim() + ' ' + this.t('首', 'tracks');
    }
    return raw;
  }

  @Builder
  private artistCard(item: BrowseItem) {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        if (item.imageKey.length > 0) {
          Image(this.getImageUrl(item.imageKey, 500))
            .width('100%')
            .aspectRatio(1)
            .borderRadius(14)
            .objectFit(ImageFit.Cover)
        } else {
          Column() {
            Text(item.title.length > 0 ? item.title.substring(0, 1) : '?')
              .fontSize(44)
              .fontFamily(ROON_FONT_BOLD)
              .fontColor(CAR_MUTED)
          }
          .width('100%')
          .aspectRatio(1)
          .borderRadius(14)
          .backgroundColor(CAR_PANEL_HI)
          .justifyContent(FlexAlign.Center)
        }
        Button() {
          SymbolGlyph($r('sys.symbol.chevron_forward'))
            .fontSize(18)
            .fontColor(['#FFFFFF'])
        }
        .width(40)
        .height(40)
        .backgroundColor('#CC000000')
        .borderRadius(20)
        .margin({ right: 8, bottom: 8 })
      }

      Text(item.title)
        .fontSize(16)
        .fontFamily(ROON_FONT_MEDIUM)
        .fontColor(CAR_TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(item.subtitle.length > 0 ? item.subtitle : this.t('艺术家', 'Artist'))
        .fontSize(11)
        .fontColor(CAR_DIM)
        .maxLines(1)
        .width('100%')
    }
    .padding(10)
    .backgroundColor(CAR_PANEL)
    .borderRadius(16)
    .onClick(() => this.openDetail('artists', item))
  }

  @Builder
  private playlistsView() {
    Column({ space: 14 }) {
      Row({ space: 10 }) {
        Text(this.t('我的歌单', 'My playlists'))
          .fontSize(20)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(CAR_TEXT)
        Text(this.playlists.length.toString())
          .fontSize(12)
          .fontColor(CAR_DIM)
        Blank()
        Text(this.t('点播放按钮开始播放，点封面查看曲目', 'Tap play to start, artwork for tracks'))
          .fontSize(11)
          .fontColor(CAR_DIM)
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      if (this.rootLoading && !this.rootsLoaded) {
        this.loadingState()
      } else if (this.sectionError.length > 0) {
        this.errorState(this.sectionError)
      } else if (this.playlists.length === 0) {
        this.emptyState(this.t('暂无歌单', 'No playlists'), this.t('在 Roon 中创建播放列表后会显示在这里', 'Create a playlist in Roon to see it here'))
      } else {
        Grid() {
          ForEach(this.playlists, (item: BrowseItem) => {
            GridItem() {
              this.playlistCard(item)
            }
          }, (item: BrowseItem) => item.itemKey)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr')
        .columnsGap(14)
        .rowsGap(14)
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding(18)
  }

  @Builder
  private artistsView() {
    Column({ space: 14 }) {
      Row({ space: 10 }) {
        Text(this.t('歌手', 'Artists'))
          .fontSize(20)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(CAR_TEXT)
        Text(this.artists.length.toString())
          .fontSize(12)
          .fontColor(CAR_DIM)
        Blank()
        Text(this.t('选择歌手查看专辑', 'Pick an artist to browse albums'))
          .fontSize(11)
          .fontColor(CAR_DIM)
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      if (this.rootLoading && !this.rootsLoaded) {
        this.loadingState()
      } else if (this.sectionError.length > 0) {
        this.errorState(this.sectionError)
      } else if (this.artists.length === 0) {
        this.emptyState(this.t('暂无歌手', 'No artists'), this.t('资料库同步完成后会自动出现', 'Artists appear after the library syncs'))
      } else {
        Grid() {
          ForEach(this.artists, (item: BrowseItem) => {
            GridItem() {
              this.artistCard(item)
            }
          }, (item: BrowseItem) => item.itemKey)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr')
        .columnsGap(14)
        .rowsGap(14)
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding(18)
  }

  // ------------------------------- detail / queue -------------------------------

  @Builder
  private detailView() {
    Column({ space: 8 }) {
      Row({ space: 12 }) {
        Button() {
          SymbolGlyph($r('sys.symbol.chevron_backward'))
            .fontSize(20)
            .fontColor([CAR_TEXT])
        }
        .width(42)
        .height(42)
        .backgroundColor(CAR_PANEL)
        .borderRadius(21)
        .onClick(() => this.goBack())

        Column({ space: 2 }) {
          Text(this.detailTitle.length > 0 ? this.detailTitle : this.levels[this.levels.length - 1].title)
            .fontSize(24)
            .fontFamily(ROON_FONT_BOLD)
            .fontColor(CAR_TEXT)
            .maxLines(1)
          Text(this.detailItems.length.toString() + ' ' + this.t('项', 'items'))
            .fontSize(11)
            .fontColor(CAR_DIM)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 4, right: 4, bottom: 4 })

      if (this.detailLoading) {
        this.loadingState()
      } else if (this.detailError.length > 0) {
        this.errorState(this.detailError)
      } else if (this.detailItems.length === 0) {
        this.emptyState(this.t('没有内容', 'Nothing here'), this.t('请返回并选择其他项目', 'Go back and pick another item'))
      } else {
        List({ space: 4 }) {
          ForEach(this.detailItems, (item: BrowseItem, index: number) => {
            ListItem() {
              Row({ space: 14 }) {
                Text((index + 1).toString())
                  .fontSize(12)
                  .fontColor(CAR_DIM)
                  .width(26)
                  .textAlign(TextAlign.Center)

                if (item.imageKey.length > 0) {
                  Image(this.getImageUrl(item.imageKey, 160))
                    .width(58)
                    .height(58)
                    .borderRadius(8)
                    .objectFit(ImageFit.Cover)
                } else {
                  Column() {
                    SymbolGlyph($r('sys.symbol.music'))
                      .fontSize(22)
                      .fontColor(['#3B4557'])
                  }
                  .width(58)
                  .height(58)
                  .borderRadius(8)
                  .backgroundColor(CAR_PANEL_HI)
                  .justifyContent(FlexAlign.Center)
                }

                Column({ space: 2 }) {
                  Text(item.title)
                    .fontSize(17)
                    .fontFamily(ROON_FONT_MEDIUM)
                    .fontColor(CAR_TEXT)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(item.subtitle)
                    .fontSize(12)
                    .fontColor(CAR_DIM)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Button() {
                  SymbolGlyph($r('sys.symbol.play_fill'))
                    .fontSize(18)
                    .fontColor(['#FFFFFF'])
                }
                .width(42)
                .height(42)
                .backgroundColor(CAR_ACCENT)
                .borderRadius(21)
                .onClick(() => this.actOnDetailItem(item))
              }
              .width('100%')
              .height(74)
              .padding({ left: 10, right: 12 })
              .borderRadius(12)
              .backgroundColor(CAR_PANEL)
              .onClick(() => this.actOnDetailItem(item))
            }
          }, (item: BrowseItem) => item.itemKey)
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding(18)
  }

  @Builder
  private queueView() {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text(this.t('播放队列', 'Queue'))
          .fontSize(20)
          .fontFamily(ROON_FONT_BOLD)
          .fontColor(CAR_TEXT)
        Text(this.queueItems.length.toString() + ' ' + this.t('首', 'tracks'))
          .fontSize(12)
          .fontColor(CAR_DIM)
        Blank()
        Text(this.t('队列随 Roon 实时更新', 'Live from Roon'))
          .fontSize(11)
          .fontColor(CAR_DIM)
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      if (this.queueItems.length === 0) {
        this.emptyState(this.t('队列为空', 'Queue is empty'), this.t('从歌单或歌手页开始播放', 'Start playing from playlists or artists'))
      } else {
        List({ space: 3 }) {
          ForEach(this.queueItems, (item: QueueItem, index: number) => {
            ListItem() {
              Row({ space: 14 }) {
                Text((index + 1).toString())
                  .fontSize(12)
                  .fontColor(index === 0 ? CAR_ACCENT : CAR_DIM)
                  .width(30)
                  .textAlign(TextAlign.Center)

                Image(this.getImageUrl(item.imageKey, 120))
                  .width(50)
                  .height(50)
                  .borderRadius(7)
                  .objectFit(ImageFit.Cover)

                Column({ space: 2 }) {
                  Text(item.title)
                    .fontSize(16)
                    .fontFamily(index === 0 ? ROON_FONT_MEDIUM : ROON_FONT)
                    .fontColor(index === 0 ? CAR_ACCENT : CAR_TEXT)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(item.subtitle)
                    .fontSize(11)
                    .fontColor(CAR_DIM)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(this.formatSeconds(item.lengthSeconds))
                  .fontSize(12)
                  .fontColor(CAR_DIM)
              }
              .width('100%')
              .height(64)
              .padding({ left: 10, right: 12 })
              .borderRadius(10)
              .backgroundColor(index === 0 ? CAR_ACCENT_SOFT : CAR_PANEL)
              .onClick(() => this.onPlayQueueItem(item.queueItemId))
            }
          }, (item: QueueItem) => item.queueItemId.toString())
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding(18)
  }

  @Builder
  private loadingState() {
    Column({ space: 10 }) {
      LoadingProgress()
        .width(40)
        .height(40)
        .color(CAR_ACCENT)
      Text(this.t('正在加载…', 'Loading…'))
        .fontSize(13)
        .fontColor(CAR_DIM)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private emptyState(title: string, detail: string) {
    Column({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.music'))
        .fontSize(46)
        .fontColor(['#333C4D'])
      Text(title)
        .fontSize(18)
        .fontFamily(ROON_FONT_MEDIUM)
        .fontColor(CAR_MUTED)
      Text(detail)
        .fontSize(12)
        .fontColor(CAR_DIM)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private errorState(message: string) {
    Column({ space: 12 }) {
      Text(message)
        .fontSize(14)
        .fontColor('#F2A5A5')
        .textAlign(TextAlign.Center)
      Button(this.t('重试', 'Retry'))
        .height(38)
        .fontSize(13)
        .backgroundColor(CAR_ACCENT)
        .fontColor('#FFFFFF')
        .borderRadius(19)
        .onClick(() => {
          this.rootsLoaded = false;
          this.loadRoots().catch(() => {});
        })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  // ------------------------------- full screen -------------------------------

  @Builder
  private lyricsPanel() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.music_mic'))
          .fontSize(15)
          .fontColor([CAR_ACCENT])
        Text(this.t('歌词', 'LYRICS'))
          .fontSize(11)
          .fontFamily(ROON_FONT_MEDIUM)
          .fontColor(CAR_ACCENT)
      }
      .width('100%')

      if (this.lyricsLoading && !this.lyricsDoc.found) {
        Row({ space: 10 }) {
          LoadingProgress()
            .width(22)
            .height(22)
            .color(CAR_ACCENT)
          Text(this.t('正在匹配歌词…', 'Matching lyrics…'))
            .fontSize(14)
            .fontColor(CAR_DIM)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.lyricsDoc.synced && this.lyricsDoc.lines.length > 0) {
        Column({ space: 12 }) {
          ForEach(this.lyricWindow(), (line: LyricLine) => {
            Text(line.text)
              .fontSize(this.lyricsDoc.lines[Math.max(0, this.activeLyricIndex())] === line ? 32 : 20)
              .fontFamily(this.lyricsDoc.lines[Math.max(0, this.activeLyricIndex())] === line
                ? ROON_FONT_BOLD : ROON_FONT)
              .fontColor(this.lyricsDoc.lines[Math.max(0, this.activeLyricIndex())] === line
                ? CAR_TEXT : '#7E8899')
              .textAlign(TextAlign.Center)
              .width('100%')
              .maxLines(2)
          }, (line: LyricLine) => line.timeMs.toString() + line.text)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.lyricsDoc.plain.length > 0) {
        Scroll() {
          Text(this.lyricsDoc.plain)
            .fontSize(18)
            .lineHeight(32)
            .fontColor(CAR_MUTED)
            .textAlign(TextAlign.Center)
            .width('100%')
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      } else {
        Column({ space: 8 }) {
          Text('♪')
            .fontSize(44)
            .fontColor('#3A4353')
          Text(this.t('暂无歌词', 'No lyrics yet'))
            .fontSize(17)
            .fontFamily(ROON_FONT_MEDIUM)
            .fontColor(CAR_MUTED)
          Text(this.t('网关会自动从 LRCLIB 匹配同步歌词', 'The gateway matches synced lyrics from LRCLIB'))
            .fontSize(12)
            .fontColor(CAR_DIM)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private fullScreenView() {
    Stack() {
      if (this.artworkUrl.length > 0) {
        Image(this.artworkUrl)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .blur(60)
          .opacity(0.35)
      }

      Column() {
      }
      .width('100%')
      .height('100%')
      .linearGradient({
          angle: 180,
          colors: [['#0B0F18', 0.0], ['#07090C', 0.55], ['#05070A', 1.0]]
        })

      Column() {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text(this.zoneName.length > 0 ? this.zoneName : 'Roon')
              .fontSize(12)
              .fontColor(CAR_DIM)
            Text(this.connectionLabel)
              .fontSize(10)
              .fontColor('#556074')
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          Button() {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.chevron_backward'))
                .fontSize(15)
                .fontColor(['#FFFFFF'])
              Text(this.t('退出全屏', 'Exit'))
                .fontSize(12)
                .fontFamily(ROON_FONT_MEDIUM)
                .fontColor('#FFFFFF')
            }
          }
          .height(38)
          .padding({ left: 14, right: 14 })
          .backgroundColor('#33FFFFFF')
          .borderRadius(19)
          .onClick(() => {
            this.fullScreen = false;
          })
        }
        .width('100%')
        .padding({ left: 30, right: 30, top: 18 })

        Row({ space: 44 }) {
          Column({ space: 18 }) {
            if (this.artworkUrl.length > 0) {
              Image(this.artworkUrl)
                .width(280)
                .height(280)
                .borderRadius(24)
                .objectFit(ImageFit.Cover)
                .shadow({ radius: 60, color: '#B3000000', offsetY: 24 })
            } else {
              Column() {
                SymbolGlyph($r('sys.symbol.music'))
                  .fontSize(72)
                  .fontColor(['#3C4658'])
              }
              .width(280)
              .height(280)
              .borderRadius(24)
              .backgroundColor(CAR_PANEL)
              .justifyContent(FlexAlign.Center)
            }

            Column({ space: 6 }) {
              Text(this.trackTitle.length > 0 ? this.trackTitle : this.t('暂无正在播放', 'Nothing playing'))
                .fontSize(26)
                .fontFamily(ROON_FONT_BOLD)
                .fontColor(CAR_TEXT)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .textAlign(TextAlign.Center)
                .width('100%')
              Text(this.artistName.length > 0 ? this.artistName : '—')
                .fontSize(17)
                .fontColor(CAR_MUTED)
                .maxLines(1)
                .textAlign(TextAlign.Center)
                .width('100%')
            }
            .width(300)
          }

          Column() {
            this.lyricsPanel()
          }
          .layoutWeight(1)
          .height(420)
          .padding({ left: 32, right: 32, top: 6 })
          .border({ width: { left: 1 }, color: '#1E2531' })
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 44, right: 44, top: 10 })
        .alignItems(VerticalAlign.Center)
        .justifyContent(FlexAlign.Center)

        Row({ space: 30 }) {
          Column({ space: 4 }) {
            this.progressBlock()
          }
          .layoutWeight(1)

          Row({ space: 18 }) {
            Button() {
              SymbolGlyph($r('sys.symbol.backward_end_fill'))
                .fontSize(26)
                .fontColor([CAR_TEXT])
            }
            .width(54)
            .height(54)
            .backgroundColor('#22FFFFFF')
            .borderRadius(27)
            .onClick(() => this.onTransportControl('previous'))

            Button() {
              SymbolGlyph(this.zoneState === 'playing' ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
                .fontSize(34)
                .fontColor(['#FFFFFF'])
            }
            .width(78)
            .height(78)
            .backgroundColor(CAR_ACCENT)
            .borderRadius(39)
            .shadow({ radius: 20, color: '#667C7CF5', offsetY: 8 })
            .onClick(() => this.onTransportControl('playpause'))

            Button() {
              SymbolGlyph($r('sys.symbol.forward_end_fill'))
                .fontSize(26)
                .fontColor([CAR_TEXT])
            }
            .width(54)
            .height(54)
            .backgroundColor('#22FFFFFF')
            .borderRadius(27)
            .onClick(() => this.onTransportControl('next'))
          }
        }
        .width('100%')
        .padding({ left: 44, right: 44, top: 12, bottom: 26 })
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(CAR_BG)
  }

  // ------------------------------- root -------------------------------

  build() {
    Stack() {
      if (this.fullScreen) {
        this.fullScreenView()
      } else {
        Row() {
          this.navRail()
          Column() {
            this.headerBar()
            if (this.section === 'playing') {
              this.playingView()
            } else if (this.section === 'playlists') {
              if (this.levels.length > 0) {
                this.detailView()
              } else {
                this.playlistsView()
              }
            } else if (this.section === 'artists') {
              if (this.levels.length > 0) {
                this.detailView()
              } else {
                this.artistsView()
              }
            } else {
              this.queueView()
            }
          }
          .layoutWeight(1)
          .height('100%')
          .padding({ bottom: 52 })
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(CAR_BG)
  }
}
