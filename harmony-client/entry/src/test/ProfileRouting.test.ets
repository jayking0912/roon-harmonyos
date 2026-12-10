import { describe, expect, it } from '@ohos/hypium';
import {
  getBoolean,
  getNumber,
  getObject,
  getObjectArray,
  getString,
  getStringArray,
  parseJsonObject
} from '../main/ets/model/JsonHelper';
import {
  buildDefaultProfile,
  buildHttpUrl,
  buildImageProxyUrl,
  buildWsUrl,
  cloneProfile,
  formatSsidList,
  isSsidMatch,
  isValidHttpUrl,
  normalizeBaseUrl,
  normalizeCodecChoice,
  parseSsidList,
  selectCandidateRoutes,
  shouldSwitchRoute,
  validateProfile
} from '../main/ets/store/ProfileRouting';

export default function profileRoutingTest() {
  describe('ProfileRoutingAndJsonTest', () => {
    it('normalizes_urls_and_validates_profiles', 0, () => {
      expect(normalizeBaseUrl('')).assertEqual('');
      expect(normalizeBaseUrl('ws://192.0.2.5:9400///')).assertEqual('http://192.0.2.5:9400');
      expect(normalizeBaseUrl('wss://roon.example.com/api/')).assertEqual('https://roon.example.com');
      expect(normalizeBaseUrl('192.168.1.20:9400/')).assertEqual('http://192.168.1.20:9400');
      expect(normalizeBaseUrl('roon.example.com')).assertEqual('https://roon.example.com');
      expect(normalizeBaseUrl('http://')).assertEqual('');
      expect(normalizeBaseUrl('bad url with spaces')).assertEqual('');

      expect(isValidHttpUrl('https://roon.example.com')).assertTrue();
      expect(isValidHttpUrl('')).assertFalse();
      expect(normalizeCodecChoice('FLAC')).assertEqual('flac');
      expect(normalizeCodecChoice('pcm')).assertEqual('pcm');
      expect(normalizeCodecChoice('unknown')).assertEqual('opus');

      const p = buildDefaultProfile();
      expect(p.lanUrl).assertEqual('');
      p.lanUrl = 'http://192.168.1.20:9400';
      p.bearerToken = 'secret-token';
      expect(validateProfile(p)).assertEqual('');

      const copy = cloneProfile(p);
      expect(copy.bearerToken).assertEqual('secret-token');

      p.lanUrl = 'bad url';
      expect(validateProfile(p).indexOf('LAN') >= 0).assertTrue();
      p.lanUrl = 'http://192.168.1.20:9400';
      p.wanUrl = 'bad url';
      expect(validateProfile(p).indexOf('WAN') >= 0).assertTrue();
      p.wanUrl = '';
      p.bearerToken = '';
      expect(validateProfile(p).indexOf('Token') >= 0).assertTrue();

      p.lanUrl = '';
      expect(validateProfile(p).indexOf('Enter at least one') >= 0).assertTrue();
      p.directRoonHost = '192.0.2.10';
      expect(validateProfile(p)).assertEqual('');

      p.directRoonPort = 70000;
      expect(validateProfile(p).length > 0).assertTrue();
    });

    it('switches_routes_by_home_ssid_and_mode', 0, () => {
      const p = buildDefaultProfile();
      p.lanUrl = 'http://192.168.1.20:9400';
      p.wanUrl = 'https://roon.example.com';
      p.bearerToken = 'tok';
      p.homeWifiSsids = parseSsidList('"Home_5G", Home_Mesh, Home_5G');
      expect(p.homeWifiSsids.length).assertEqual(2);
      expect(formatSsidList(p.homeWifiSsids)).assertEqual('Home_5G, Home_Mesh');
      expect(isSsidMatch('"home_5g"', p.homeWifiSsids)).assertTrue();
      expect(isSsidMatch('<unknown ssid>', p.homeWifiSsids)).assertFalse();
      expect(isSsidMatch('', p.homeWifiSsids)).assertFalse();

      // At home Wi-Fi -> LAN first, WAN second
      const homeRoutes = selectCandidateRoutes(p, 'Home_5G');
      expect(homeRoutes.length).assertEqual(2);
      expect(homeRoutes[0].routeType).assertEqual('lan');
      expect(homeRoutes[1].routeType).assertEqual('wan');

      // Away or cellular -> WAN first, LAN fallback
      const awayRoutes = selectCandidateRoutes(p, 'Airport_WiFi');
      expect(awayRoutes.length).assertEqual(2);
      expect(awayRoutes[0].routeType).assertEqual('wan');
      expect(awayRoutes[1].routeType).assertEqual('lan');

      // Automatic re-route decision helper (used on network change events)
      expect(shouldSwitchRoute('wan', 'https://roon.example.com', true, awayRoutes[0])).assertFalse();
      expect(shouldSwitchRoute('wan', 'https://roon.example.com', true, homeRoutes[0])).assertTrue();
      expect(shouldSwitchRoute('lan', 'http://192.168.1.20:9400', false, homeRoutes[0])).assertTrue();
      expect(shouldSwitchRoute('offline', '', false, awayRoutes[0])).assertTrue();

      // Forced LAN and forced WAN modes
      p.preferredMode = 'lan';
      const forcedLan = selectCandidateRoutes(p, 'Airport_WiFi');
      expect(forcedLan.length).assertEqual(1);
      expect(forcedLan[0].routeType).assertEqual('lan');

      p.preferredMode = 'wan';
      const forcedWan = selectCandidateRoutes(p, 'Home_5G');
      expect(forcedWan.length).assertEqual(1);
      expect(forcedWan[0].routeType).assertEqual('wan');
    });

    it('builds_http_ws_and_image_proxy_urls', 0, () => {
      expect(buildHttpUrl('http://192.168.1.20:9400/', 'ohos/manifest')).assertEqual('http://192.168.1.20:9400/ohos/manifest');

      const q = new Map<string, string>();
      q.set('codec', 'opus');
      const streamWs = buildWsUrl('https://roon.example.com/', '/ohos/audio/stream', 'tok+1', q);
      expect(streamWs).assertEqual('wss://roon.example.com/ohos/audio/stream?codec=opus&token=tok%2B1');

      const lanWs = buildWsUrl('http://192.168.1.20:9400', '/api', 'tok');
      expect(lanWs).assertEqual('ws://192.168.1.20:9400/api?token=tok');

      const img = buildImageProxyUrl('http://192.168.1.20:9400', 'tok', 'img/key 1', 360);
      expect(img.indexOf('/api/image/img%2Fkey%201?') >= 0).assertTrue();
      expect(img.indexOf('token=tok') >= 0).assertTrue();
      expect(buildImageProxyUrl('', 'tok', 'k')).assertEqual('');
    });

    it('extracts_typed_json_fields_safely', 0, () => {
      const obj = parseJsonObject(
        '{"name":"Core","port":"9100","num":9150,"ok":true,"nested":{"id":"x"},"tags":["a","b",42],"items":[{"k":"1"},"bad"]}'
      );
      expect(obj !== null).assertTrue();
      expect(getString(obj, 'name')).assertEqual('Core');
      expect(getString(obj, 'missing', 'def')).assertEqual('def');
      expect(getNumber(obj, 'port')).assertEqual(9100);
      expect(getNumber(obj, 'num')).assertEqual(9150);
      expect(getNumber(obj, 'missing', 7)).assertEqual(7);
      expect(getBoolean(obj, 'ok')).assertTrue();
      expect(getBoolean(obj, 'missing', false)).assertFalse();

      const nested = getObject(obj, 'nested');
      expect(getString(nested, 'id')).assertEqual('x');
      expect(getObject(obj, 'missing') === null).assertTrue();

      const tags = getStringArray(obj, 'tags');
      expect(tags.length).assertEqual(2);
      expect(getStringArray(obj, 'missing').length).assertEqual(0);

      expect(getObjectArray(obj, 'items').length).assertEqual(1);
      expect(getObjectArray(null, 'items').length).assertEqual(0);
      expect(getString(null, 'a', 'z')).assertEqual('z');
      expect(getNumber(null, 'a', 5)).assertEqual(5);
      expect(getBoolean(null, 'a', true)).assertTrue();
      expect(parseJsonObject('') === null).assertTrue();
      expect(parseJsonObject('[1,2]') === null).assertTrue();
      expect(parseJsonObject('not-json') === null).assertTrue();
    });
  });
}
