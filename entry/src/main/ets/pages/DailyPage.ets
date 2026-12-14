import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { dailyCoach } from '../audio/CoachFeedback';
import { practiceHistory } from '../model/HistoryStore';
import { Achievement, DailyPlan, Lesson, achievements, localDay, makeDailyPlan, progressFor,
  topic, withGuidance } from '../model/DailyPlan';

@Entry
@Component
struct DailyPage {
  @State private plan?: DailyPlan = undefined;
  @State private done: boolean[] = [];
  @State private awards: Achievement = { level: 1, xp: 0, badges: [] };
  @State private message: string = '';
  @State private busy: boolean = false;
  private revision: number = 0;

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  onPageShow(): void {
    this.refresh();
  }

  onPageHide(): void {
    this.revision++;
  }

  private async refresh(): Promise<void> {
    const rev = ++this.revision;
    this.busy = true;
    this.message = '';
    try {
      const host = this.host();
      const now = Date.now();
      const day = localDay(now);
      const saved = await practiceHistory.savedPlan(host, day);
      const all = await practiceHistory.allPractice(host);
      const recent = await practiceHistory.recent(host, now);
      if (this.revision !== rev) return;
      const active = saved && (progressFor(saved, all).includes(true) ||
        saved.inputs.join(',') === recent.map(item => item.summary.id).join(','));
      const plan = saved && active ? saved : makeDailyPlan(util.generateRandomUUID(), day, recent);
      this.awards = achievements(all);
      this.done = progressFor(plan, all);
      this.plan = plan;
    } catch (_) {
      this.message = '读取历史失败，请返回后重试。';
    } finally {
      if (rev === this.revision) this.busy = false;
    }
  }

  private async start(step: Lesson): Promise<void> {
    if (!this.plan || this.busy) return;
    if (localDay(Date.now()) !== this.plan.day) {
      this.refresh();
      return;
    }
    this.busy = true;
    try {
      await practiceHistory.savePlan(this.host(), this.plan);
      await this.getUIContext().getRouter().pushUrl({ url: 'pages/ScorePage',
        params: { presetJson: JSON.stringify(step.score), lesson: step.key } });
    } catch (_) {
      this.message = '无法打开任务，请重试。';
    } finally {
      this.busy = false;
    }
  }

  private async improve(): Promise<void> {
    const plan = this.plan;
    if (!plan || this.busy) return;
    if (plan.day !== localDay(Date.now())) {
      this.refresh();
      return;
    }
    const rev = this.revision;
    this.busy = true;
    this.message = '正在向 DeepSeek 请求练法…';
    try {
      const next = withGuidance(plan, await dailyCoach(plan.evidence));
      if (rev !== this.revision) return;
      await practiceHistory.savePlan(this.host(), next);
      this.plan = next;
      this.message = '';
    } catch (_) {
      this.message = '在线教练暂不可用，可继续按本地计划练习。';
    } finally {
      if (rev === this.revision) this.busy = false;
    }
  }

  private change(plan: DailyPlan): string {
    const e = plan.evidence;
    const parts: string[] = [];
    if (e.pitchChange !== null) parts.push('音准 ' + (e.pitchChange > 0 ? '+' : '') + e.pitchChange);
    if (e.rhythmChange !== null) parts.push('节奏 ' + (e.rhythmChange > 0 ? '+' : '') + e.rhythmChange);
    return parts.length ? '同类练习 ' + e.comparable + ' 次的变化  ·  ' + parts.join('  ·  ') : '';
  }

  @Builder
  content(plan: DailyPlan) {
    Column({ space: 9 }) {
      Text(plan.day + '    /    ' + (plan.ai ? 'DeepSeek 练法' : '本地计划')).fontSize(13).fontColor('#F5D99E')
      Text(topic(plan.evidence)).fontSize(24).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
      Text(plan.evidence.attempts === 0 ? '先用短句建立基线。完成麦克风练习后，后续计划会参考你的表现。' :
        '近 30 天最近 ' + plan.evidence.attempts + ' 次练习中，' + (plan.evidence.occurrences ?
        plan.evidence.occurrences + ' 次出现这一问题。' : '没有发现明显偏差。'))
        .fontSize(15).lineHeight(23).fontColor('#E9DDFB')
      if (this.change(plan)) {
        Text(this.change(plan)).fontSize(14).fontColor('#E9DDFB')
      }
      Progress({ value: this.done.filter((v: boolean) => v).length, total: 3, type: ProgressType.Linear })
        .color('#77DEBB').backgroundColor('#594777').width('100%')
      Text('已完成 ' + this.done.filter((v: boolean) => v).length + ' / 3  ·  麦克风跟唱覆盖率达到 60% 计入')
        .fontSize(13).fontColor('#FFFFFF')
    }.width('100%').alignItems(HorizontalAlign.Start).padding(20).backgroundColor('#352064').borderRadius(20)
    if (!plan.ai && plan.evidence.attempts > 0 && !this.done.includes(true)) {
      Button('让 DeepSeek 调整练法').width('100%').enabled(!this.busy).backgroundColor('#155D56')
        .onClick(() => this.improve())
      Text('仅发送汇总次数、目标音、偏差、分数变化，不含曲名和录音。').fontSize(13).fontColor('#62596B')
    }
    ForEach(plan.steps, (step: Lesson, i: number) => {
      Column({ space: 8 }) {
        Text((i + 1) + '   ' + step.title + '  ·  ' + step.score.bpm + ' BPM')
          .fontSize(17).fontWeight(FontWeight.Bold).fontColor('#241938')
        Text(step.score.title).fontSize(14).fontColor('#155D56')
        Text(step.instruction).fontSize(15).lineHeight(22).fontColor('#62596B')
        Button(this.done[i] ? '已完成 · 再练一次' : '听示范并跟唱  ›')
          .backgroundColor(this.done[i] ? '#155D56' : '#563384').width('100%').enabled(!this.busy)
          .onClick(() => this.start(step))
      }.width('100%').alignItems(HorizontalAlign.Start).backgroundColor('#FFFFFF').padding(16).borderRadius(18)
    }, (step: Lesson, i: number) => step.key + step.instruction + this.done[i] + step.score.bpm)
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 14 }) {
          Button('‹ 返回').backgroundColor('#EDE3F9').fontColor('#4D2C79')
            .onClick(() => this.getUIContext().getRouter().back())
          Text('今日计划').fontSize(23).fontWeight(FontWeight.Bold).fontColor('#241938')
        }
        if (this.message) {
          Text(this.message).fontSize(14).fontColor('#8D343C')
        }
        if (this.plan) {
          this.content(this.plan)
        }
        Column({ space: 8 }) {
          Text('练习成就   Lv.' + this.awards.level + '  ·  ' + this.awards.xp + ' XP')
            .fontSize(18).fontWeight(FontWeight.Bold).fontColor('#15372D')
          Progress({ value: this.awards.xp % 100, total: 100, type: ProgressType.Linear }).color('#155D56')
          Text(this.awards.badges.length ? this.awards.badges.join('  ·  ') : '完成首次有效练习，解锁「初试啼声」。')
            .fontSize(15).fontColor('#155D56')
          Text('每次有效练习 +10，每个练习日另加 20，每 100 XP 升一级。导入与合成样本不计入。')
            .fontSize(13).lineHeight(20).fontColor('#31554A')
        }.width('100%').alignItems(HorizontalAlign.Start).backgroundColor('#E1F2EB').padding(18).borderRadius(18)
      }.width('100%').constraintSize({ maxWidth: 480 }).alignItems(HorizontalAlign.Start).padding(20)
    }.width('100%').height('100%').backgroundColor('#F8F5EF').align(Alignment.Top)
  }
}
