import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';

export class BackgroundAudioTask {
  private running: boolean = false;

  async start(context: common.UIAbilityContext): Promise<void> {
    if (this.running || !canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.ContinuousTask')) {
      return;
    }
    try {
      const bundleName = context.abilityInfo ? context.abilityInfo.bundleName : 'com.longshot.roonharmony';
      const abilityName = context.abilityInfo ? context.abilityInfo.name : 'EntryAbility';
      const agentInfo: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: bundleName,
            abilityName: abilityName
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent = await wantAgent.getWantAgent(agentInfo);
      await backgroundTaskManager.startBackgroundRunning(
        context,
        backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
        agent
      );
      this.running = true;
    } catch (_err) {
      // Best effort: previewer or unauthorized env may not support continuous tasks
    }
  }

  async stop(context: common.Context): Promise<void> {
    if (!this.running || !canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.ContinuousTask')) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(context);
    } catch (_err) {
      // Ignore stop error
    }
    this.running = false;
  }

  isRunning(): boolean {
    return this.running;
  }
}
