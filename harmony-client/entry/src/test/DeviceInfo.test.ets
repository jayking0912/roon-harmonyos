import { describe, expect, it } from '@ohos/hypium';
import { deviceEmoji, inferDeviceKind, isLocalPlaybackZone, pickDeviceName } from '../main/ets/model/DeviceInfo';
import { RoonZone, ZoneOutput, ZoneSourceControl } from '../main/ets/model/Types';

function zoneWith(deviceName: string, zoneName: string = 'Unnamed'): RoonZone {
  const z = new RoonZone();
  z.zoneId = 'z-' + deviceName;
  z.displayName = zoneName;
  const out = new ZoneOutput();
  out.outputId = 'o-' + deviceName;
  out.displayName = zoneName;
  const sc = new ZoneSourceControl();
  sc.controlKey = '1';
  sc.displayName = deviceName;
  out.sourceControls.push(sc);
  z.outputs.push(out);
  return z;
}

export default function deviceInfoTest() {
  describe('DeviceInfoTest', () => {
    it('infers_device_kind_and_picks_readable_names', 0, () => {
      expect(inferDeviceKind('DiningRoom')).assertEqual('speaker');
      expect(inferDeviceKind('System Output')).assertEqual('computer');
      expect(inferDeviceKind('RoonOHOSGateway')).assertEqual('phone');
      expect(inferDeviceKind('Apple TV')).assertEqual('tv');
      expect(inferDeviceKind('iPhone 15')).assertEqual('phone');
      expect(inferDeviceKind('iPad Pro')).assertEqual('tablet');

      const dining = zoneWith('DiningRoom');
      expect(pickDeviceName(dining)).assertEqual('DiningRoom');
      expect(isLocalPlaybackZone(dining)).assertFalse();

      const gateway = zoneWith('RoonOHOSGateway');
      expect(pickDeviceName(gateway)).assertEqual('RoonOHOSGateway');
      expect(isLocalPlaybackZone(gateway)).assertTrue();

      // When the source-control name is missing, fall back to the output display name.
      const noSource = new RoonZone();
      noSource.displayName = 'Study';
      const out = new ZoneOutput();
      out.displayName = 'Bookshelf Speakers';
      noSource.outputs.push(out);
      expect(pickDeviceName(noSource)).assertEqual('Bookshelf Speakers');

      // Emoji mapping is stable for every supported class.
      expect(deviceEmoji('phone')).assertEqual('📱');
      expect(deviceEmoji('computer')).assertEqual('💻');
      expect(deviceEmoji('tv')).assertEqual('📺');
      expect(deviceEmoji('speaker')).assertEqual('🔊');
    });
  });
}
