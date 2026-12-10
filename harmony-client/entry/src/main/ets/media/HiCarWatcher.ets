import { smartMobilityCommon } from '@kit.CarKit';

/**
 * Subscribes to Huawei HiCar connection status through Car Kit. On this emulator the
 * CarService syscap/permission is usually unavailable, so start() fails soft and the
 * car UI stays reachable through Settings.
 */
export class HiCarWatcher {
  private started: boolean = false;
  private onChange: (connected: boolean) => void = () => {};

  start(onChange: (connected: boolean) => void): void {
    this.onChange = onChange;
    if (this.started) {
      return;
    }
    try {
      const awareness = smartMobilityCommon.getSmartMobilityAwareness();
      awareness.on('smartMobilityStatus', [smartMobilityCommon.SmartMobilityType.HICAR],
        (info: smartMobilityCommon.SmartMobilityInfo) => {
          this.onChange(info.status === smartMobilityCommon.SmartMobilityStatus.RUNNING);
        });
      this.started = true;
    } catch (_err) {
      this.started = false;
    }
  }

  stop(): void {
    if (!this.started) {
      return;
    }
    try {
      const awareness = smartMobilityCommon.getSmartMobilityAwareness();
      awareness.off('smartMobilityStatus', [smartMobilityCommon.SmartMobilityType.HICAR]);
    } catch (_err) {
      // Ignore unregister failure.
    }
    this.started = false;
  }
}
