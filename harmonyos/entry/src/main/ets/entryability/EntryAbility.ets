import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(windowStage: window.WindowStage): void {
    const main = windowStage.getMainWindowSync();
    main.setWindowLayoutFullScreen(false).catch(() => {
      // The page also supports safe-area insets.
    });
    windowStage.loadContent('pages/Index');
  }
}
