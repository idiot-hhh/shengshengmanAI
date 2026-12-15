import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { practiceHistory } from './HistoryStore';
import { DailyPlan, localDay, makeDailyPlan, progressFor } from './DailyPlan';
import { PracticeSummary } from './PracticeHistory';

export interface Today {
  plan: DailyPlan;
  done: boolean[];
  all: PracticeSummary[];
}

export async function loadToday(host: common.UIAbilityContext): Promise<Today> {
  const now = Date.now();
  const day = localDay(now);
  const saved = await practiceHistory.savedPlan(host, day);
  const all = await practiceHistory.allPractice(host);
  const recent = await practiceHistory.recent(host, now);
  const active = saved && (progressFor(saved, all).includes(true) ||
    saved.inputs.join(',') === recent.map(item => item.summary.id).join(','));
  const plan = saved && active ? saved : makeDailyPlan(util.generateRandomUUID(), day, recent);
  return { plan: plan, all: all, done: progressFor(plan, all) };
}
