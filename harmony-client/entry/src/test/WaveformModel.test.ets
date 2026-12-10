import { describe, expect, it } from '@ohos/hypium';
import { buildWaveformAmplitudes } from '../main/ets/model/WaveformModel';

export default function waveformModelTest() {
  describe('WaveformModelTest', () => {
    it('generates_stable_in_range_amplitudes', 0, () => {
      const a = buildWaveformAmplitudes('超人不会飞|周杰伦|跨时代', 300, 128);
      const b = buildWaveformAmplitudes('超人不会飞|周杰伦|跨时代', 300, 128);
      expect(a.length).assertEqual(128);
      expect(b.length).assertEqual(128);
      for (let i = 0; i < a.length; i++) {
        expect(a[i]).assertEqual(b[i]);
        expect(a[i] >= 0.06 && a[i] <= 1).assertTrue();
      }
      // Envelope fades in and out instead of starting at full scale.
      expect(a[0] < 0.35).assertTrue();
      expect(a[a.length - 1] < 0.35).assertTrue();
      // Different tracks must not share the same visual shape.
      const c = buildWaveformAmplitudes('Easy Way Out|Low Roar|Death Stranding', 288, 128);
      let differences = 0;
      for (let i = 0; i < a.length; i++) {
        if (Math.abs(a[i] - c[i]) > 0.0001) {
          differences++;
        }
      }
      expect(differences > 60).assertTrue();
      // Custom bar counts are clamped into the supported range.
      expect(buildWaveformAmplitudes('x', 10, 8).length).assertEqual(16);
      expect(buildWaveformAmplitudes('x', 10, 999).length).assertEqual(256);
    });
  });
}
