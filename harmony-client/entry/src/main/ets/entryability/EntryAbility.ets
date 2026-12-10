import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  onCreate(_want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate('abilityContext', this.context);
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    } catch (_err) {
      // Ignore on unsupported runtime
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    AppStorage.setOrCreate('abilityContext', this.context);
    windowStage.loadContent('pages/Index', (err) => {
      if (err && err.code) {
        return;
      }
      try {
        const win = windowStage.getMainWindowSync();
        win.setWindowSystemBarProperties({
          statusBarColor: '#11141C',
          statusBarContentColor: '#F3F5FA',
          navigationBarColor: '#11141C',
          navigationBarContentColor: '#F3F5FA'
        });
      } catch (_e) {
        // Ignore window bar styling failures
      }
    });
  }

  onDestroy(): void {
    AppStorage.setOrCreate('abilityClosing', true);
  }
}
