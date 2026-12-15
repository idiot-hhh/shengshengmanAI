import { Palette } from '../components/PracticeNav';
import { common } from '@kit.AbilityKit';
import { loadToday } from '../model/Today';
import { dailyCoach } from '../audio/CoachFeedback';
import { practiceHistory } from '../model/HistoryStore';
import { Achievement, DailyPlan, Lesson, achievements, localDay,
  topic, withGuidance } from '../model/DailyPlan';

@Component
export struct DailyPage {
  @Prop @Watch('refresh') epoch: number;
  resumePlan: boolean = false;
  @State private plan?: DailyPlan = undefined;
  @State private done: boolean[] = [];
  @State private awards: Achievement = { level: 1, xp: 0, badges: [] };
  @State private message: string = '';
  @State private busy: boolean = false;
  private revision: number = 0;

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.refresh();
  }

  aboutToDisappear(): void {
    this.revision++;
  }

  private async refresh(): Promise<void> {
    const resume = this.resumePlan;
    this.resumePlan = false;
    const rev = ++this.revision;
    this.busy = true;
    this.message = '';
    try {
      const host = this.host();
      const today = await loadToday(host);
      if (this.revision !== rev) return;
      this.awards = achievements(today.all);
      this.done = today.done;
      this.plan = today.plan;
      const index = today.done.indexOf(false);
      if (resume && index >= 0) {
        this.busy = false;
        await this.start(today.plan.steps[index]);
      }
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
      const revision = this.revision;
      await practiceHistory.savePlan(this.host(), this.plan);
      if (revision !== this.revision) return;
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
      if (rev !== this.revision) return;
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

  private completed(): number {
    return this.done.filter((v: boolean) => v).length;
  }

  @Builder
  content(plan: DailyPlan) {
    Row({ space: 12 }) {
      Column({ space: 8 }) {
        Text(plan.ai ? '今日主题  ·  DeepSeek 练法' : '今日主题  ·  本地计划').fontSize(13).fontColor('#C4EFDA')
        Text(topic(plan.evidence)).fontSize(22).fontWeight(FontWeight.Bold).fontColor(Color.White)
        Text(this.done.includes(false) ? '下一项  ·  ' + plan.steps[this.done.indexOf(false)].title : '今日任务已完成')
          .fontSize(14).fontColor(Color.White)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Stack() {
        Progress({ value: this.completed(), total: plan.steps.length, type: ProgressType.Ring })
          .width(82).height(82).color('#8AF1BD').backgroundColor('#478879').style({ strokeWidth: 7 })
        Text(this.completed() + ' / ' + plan.steps.length).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Color.White)
      }
    }.width('100%').padding(18).linearGradient({ angle: 120, colors: [['#093E36', 0], ['#087657', 1]] }).borderRadius(20)
    Column({ space: 6 }) {
      Text('为什么这样练').fontSize(16).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Text(plan.evidence.attempts === 0 ? '先用短句熟悉音高和节拍。完成麦克风练习后，后续计划会参考你的表现。' :
        '近 30 天最近 ' + plan.evidence.attempts + ' 次练习中，' + (plan.evidence.occurrences ?
        plan.evidence.occurrences + ' 次出现这一问题。' : '没有发现明显偏差。'))
        .fontSize(14).lineHeight(21).fontColor('#31554A')
      if (this.change(plan)) {
        Text(this.change(plan)).fontSize(13).fontColor(Palette.strong)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(15).backgroundColor('#E1F2EB').borderRadius(16)
    Text('今日任务').fontSize(19).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
    Column({ space: 8 }) {
      ForEach(plan.steps, (step: Lesson, i: number) => {
        Row({ space: 10 }) {
          Text(this.done[i] ? '✓' : '0' + (i + 1)).fontSize(14).fontWeight(FontWeight.Bold)
            .fontColor(i === this.done.indexOf(false) ? Color.White : Palette.strong)
            .backgroundColor(i === this.done.indexOf(false) ? Palette.strong : Palette.tint)
            .borderRadius(16).width(32).height(32).textAlign(TextAlign.Center)
          Column({ space: 4 }) {
            Text(step.title + (this.done[i] ? '  ·  已完成' : '')).fontSize(16).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
            Text(step.score.title + '  ·  ' + step.score.bpm + ' BPM').fontSize(13).fontColor(Palette.muted)
            Text(step.instruction).fontSize(14).lineHeight(20).fontColor('#31554A')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Text('›').fontSize(22).fontColor(Palette.strong)
        }.width('100%').padding(13).borderRadius(16).backgroundColor(Color.White)
        .border({ width: 1, color: i === this.done.indexOf(false) ? Palette.green : Color.Transparent })
        .enabled(!this.busy).onClick(() => this.start(step))
      }, (step: Lesson, i: number) => step.key + step.instruction + this.done[i] + step.score.bpm + this.done.indexOf(false))
    }.width('100%')
    Text('麦克风跟唱覆盖率达到 60% 计入完成。可点选任意任务重练。').fontSize(13).lineHeight(20).fontColor(Palette.muted)
    if (this.done.includes(false)) {
      Button(this.done.includes(true) ? '继续训练  →' : '开始训练  →').width('100%').height(48)
        .backgroundColor(Palette.strong).enabled(!this.busy).onClick(() => this.start(plan.steps[this.done.indexOf(false)]))
    }
    if (!plan.ai && plan.evidence.attempts > 0 && !this.done.includes(true)) {
      Button('让 DeepSeek 调整练法').width('100%').enabled(!this.busy).backgroundColor(Palette.tint)
        .fontColor(Palette.strong).onClick(() => this.improve())
      Text('仅发送汇总次数、目标音、偏差、分数变化，不含曲名和录音。').fontSize(13).fontColor(Palette.muted)
    }
    Column({ space: 10 }) {
      Row() {
        Text('练习成就   Lv.' + this.awards.level).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        Blank()
        Text(this.awards.xp + ' XP').fontSize(15).fontWeight(FontWeight.Bold).fontColor(Palette.strong)
      }.width('100%')
      Progress({ value: this.awards.xp % 100, total: 100, type: ProgressType.Linear })
        .color(Palette.green).backgroundColor(Palette.tint).width('100%')
      Text(this.awards.badges.length ? this.awards.badges.join('  ·  ') : '完成首次有效练习，解锁「初试啼声」。')
        .fontSize(15).fontColor(Palette.strong)
      Text('每次有效练习 +10，每个练习日另加 20，每 100 XP 升一级。导入与合成样本不计入。')
        .fontSize(13).lineHeight(20).fontColor(Palette.muted)
    }.width('100%').alignItems(HorizontalAlign.Start).backgroundColor(Color.White).padding(16).borderRadius(18)
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row() {
          Text('计划').fontSize(28).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
          Blank()
          if (this.plan) {
            Text(this.plan.day).fontSize(14).fontColor(Palette.muted)
          }
        }.width('100%')
        if (this.message) {
          Text(this.message).fontSize(14).fontColor(this.busy ? Palette.muted : '#8D343C')
        }
        if (this.plan) {
          this.content(this.plan)
        } else if (this.busy) {
          LoadingProgress().width(32).height(32).color(Palette.strong)
        } else {
          Button('重新加载').backgroundColor(Palette.strong).onClick(() => this.refresh())
        }
      }.width('100%').constraintSize({ maxWidth: 520 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 18, bottom: 24 })
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off).backgroundColor(Palette.page)
  }
}
