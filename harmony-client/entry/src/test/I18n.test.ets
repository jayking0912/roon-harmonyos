import { describe, expect, it } from '@ohos/hypium';
import { normalizeLang, tr } from '../main/ets/model/I18n';

export default function i18nTest() {
  describe('I18nTest', () => {
    it('defaults_to_chinese_and_switches_to_english', 0, () => {
      expect(tr('zh', 'home')).assertEqual('首页');
      expect(tr('zh', 'library')).assertEqual('资料库');
      expect(tr('zh', 'settings')).assertEqual('设置');
      expect(tr('en', 'home')).assertEqual('Home');
      expect(tr('en', 'library')).assertEqual('Library');
      expect(tr('en', 'settings')).assertEqual('Settings');
      // Unknown language falls back to Chinese.
      expect(tr('fr', 'home')).assertEqual('首页');
      // Missing keys degrade to the key itself instead of crashing.
      expect(tr('zh', 'missing_key')).assertEqual('missing_key');
      expect(normalizeLang('en')).assertEqual('en');
      expect(normalizeLang('EN')).assertEqual('zh');
      expect(normalizeLang('')).assertEqual('zh');
    });
  });
}
