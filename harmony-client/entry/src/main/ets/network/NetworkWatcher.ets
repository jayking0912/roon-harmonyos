import { connection } from '@kit.NetworkKit';
import { wifiManager } from '@kit.ConnectivityKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * Watches physical network transitions (Wi-Fi <-> cellular, Wi-Fi roaming, cable/USB)
 * and debounces them into a single callback so the gateway client can re-resolve the
 * best LAN/WAN route without waiting for the WebSocket to time out.
 */
export class NetworkWatcher {
  private running: boolean = false;
  private debounceTimer: number = -1;
  private onChange: () => void = () => {};
  private netConn: connection.NetConnection | null = null;
  debounceMs: number = 1500;

  start(onChange: () => void): void {
    this.onChange = onChange;
    if (this.running) {
      return;
    }
    this.running = true;
    try {
      const netConn = connection.createNetConnection();
      netConn.on('netAvailable', this.handleNetAvailable);
      netConn.on('netLost', this.handleNetLost);
      netConn.register((err: BusinessError) => {
        if (err) {
          // Registration failed; route probes on reconnect still recover connectivity.
        }
      });
      this.netConn = netConn;
    } catch (_err) {
      this.netConn = null;
    }
    try {
      wifiManager.on('wifiConnectionChange', this.handleWifiConnectionChange);
    } catch (_err) {
      // Wi-Fi listener is optional; cellular/USB transitions still fire via connection events.
    }
  }

  stop(): void {
    if (!this.running) {
      return;
    }
    this.running = false;
    this.clearDebounce();
    if (this.netConn !== null) {
      try {
        this.netConn.unregister((err: BusinessError) => {
          if (err) {
            // Ignore unregister failure.
          }
        });
      } catch (_err) {
        // Ignore unregister failure.
      }
      this.netConn = null;
    }
    try {
      wifiManager.off('wifiConnectionChange', this.handleWifiConnectionChange);
    } catch (_err) {
      // Ignore unregister failure.
    }
  }

  private handleNetAvailable = (_handle: connection.NetHandle): void => {
    this.schedule();
  };

  private handleNetLost = (_handle: connection.NetHandle): void => {
    this.schedule();
  };

  private handleWifiConnectionChange = (_state: number): void => {
    this.schedule();
  };

  private schedule(): void {
    if (!this.running) {
      return;
    }
    this.clearDebounce();
    this.debounceTimer = setTimeout(() => {
      this.debounceTimer = -1;
      this.onChange();
    }, this.debounceMs);
  }

  private clearDebounce(): void {
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = -1;
    }
  }
}
