import { common } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { RoonZone } from '../model/Types';

export class AvSessionControlDelegate {
  onPlay: () => void = () => {};
  onPause: () => void = () => {};
  onStop: () => void = () => {};
  onNext: () => void = () => {};
  onPrevious: () => void = () => {};
  onSeekMs: (positionMs: number) => void = () => {};
}

export class AvSessionController {
  private session: avSession.AVSession | null = null;
  private lastAssetId: string = '';

  async init(context: common.Context, delegate: AvSessionControlDelegate): Promise<void> {
    if (this.session) {
      return;
    }
    try {
      const sess = await avSession.createAVSession(context, 'RoonHarmonySession', 'audio');
      sess.on('play', () => delegate.onPlay());
      sess.on('pause', () => delegate.onPause());
      sess.on('stop', () => delegate.onStop());
      sess.on('playNext', () => delegate.onNext());
      sess.on('playPrevious', () => delegate.onPrevious());
      sess.on('seek', (timeMs: number) => delegate.onSeekMs(timeMs));
      await sess.activate();
      this.session = sess;
    } catch (_err) {
      // Ignore on environments without AVSession service
    }
  }

  async updateFromZone(zone: RoonZone | null, artworkUrl: string): Promise<void> {
    if (!this.session || !zone) {
      return;
    }
    const np = zone.nowPlaying;
    const title = np.threeLineTitle.length > 0 ? np.threeLineTitle : (np.oneLine.length > 0 ? np.oneLine : zone.displayName);
    const artist = np.threeLineSubtitle.length > 0 ? np.threeLineSubtitle : np.twoLineSubtitle;
    const assetKey = zone.zoneId + '|' + title + '|' + artist + '|' + np.imageKey;

    try {
      if (assetKey !== this.lastAssetId && title.length > 0) {
        this.lastAssetId = assetKey;
        const meta: avSession.AVMetadata = {
          assetId: assetKey,
          title: title,
          artist: artist.length > 0 ? artist : 'Roon',
          album: np.threeLineDetail,
          duration: np.lengthSeconds > 0 ? np.lengthSeconds * 1000 : undefined,
          mediaImage: artworkUrl.length > 0 ? artworkUrl : undefined
        };
        await this.session.setAVMetadata(meta);
      }

      let pbState = avSession.PlaybackState.PLAYBACK_STATE_STOP;
      if (zone.state === 'playing') {
        pbState = avSession.PlaybackState.PLAYBACK_STATE_PLAY;
      } else if (zone.state === 'paused') {
        pbState = avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
      } else if (zone.state === 'loading') {
        pbState = avSession.PlaybackState.PLAYBACK_STATE_BUFFERING;
      }

      const playbackState: avSession.AVPlaybackState = {
        state: pbState,
        position: {
          elapsedTime: Math.max(0, Math.floor(zone.seekPosition * 1000)),
          updateTime: Date.now()
        }
      };
      await this.session.setAVPlaybackState(playbackState);
    } catch (_err) {
      // Ignore transient AVSession update failures
    }
  }

  async destroy(): Promise<void> {
    if (!this.session) {
      return;
    }
    try {
      this.session.off('play');
      this.session.off('pause');
      this.session.off('stop');
      this.session.off('playNext');
      this.session.off('playPrevious');
      this.session.off('seek');
      await this.session.deactivate();
      await this.session.destroy();
    } catch (_err) {
      // Ignore cleanup failure
    }
    this.session = null;
  }
}
