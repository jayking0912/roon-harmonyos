import mooAndSoodTest from './MooAndSood.test';
import mooClientTest from './MooClient.test';
import profileRoutingTest from './ProfileRouting.test';
import waveformModelTest from './WaveformModel.test';
import lyricsModelTest from './LyricsModel.test';
import deviceInfoTest from './DeviceInfo.test';
import i18nTest from './I18n.test';

export default function testsuite() {
  mooAndSoodTest();
  profileRoutingTest();
  mooClientTest();
  waveformModelTest();
  lyricsModelTest();
  deviceInfoTest();
  i18nTest();
}
