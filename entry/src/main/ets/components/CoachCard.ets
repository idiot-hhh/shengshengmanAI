import { PitchResult } from '../audio/PitchResult';
import { CoachFeedback, buildCoachFeedback, requestCoachPlan } from '../audio/CoachFeedback';

@Component
export struct CoachCard {
  @Prop @Watch('reset') result: PitchResult | undefined = undefined;
  @Prop @Watch('reset') custom: CoachFeedback | undefined = undefined;
  @State private feedback: CoachFeedback | undefined = undefined;
  @State private exercise: string = '';
  @State private message: string = '';
  @State private loading: boolean = false;
  @State private scope: string = 'context';
  @State private percent: number = 75;
  @State private planned: boolean = false;
  onDrill?: (scope: string, percent: number) => void;
  private revision: number = 0;

  aboutToAppear(): void {
    this.reset();
  }

  aboutToDisappear(): void {
    ++this.revision;
  }

  private reset(): void {
    ++this.revision;
    this.feedback = this.result ? buildCoachFeedback(this.result) : this.custom;
    this.exercise = '';
    this.scope = 'context';
    this.percent = 75;
    this.planned = false;
    this.message = '';
    this.loading = false;
  }

  private async askCoach(): Promise<void> {
    const finding = this.feedback?.finding;
    if (!finding || this.loading) {
      return;
    }
    const revision = this.revision;
    this.loading = true;
    this.message = '';
    try {
      const plan = await requestCoachPlan(finding);
      if (revision === this.revision) {
        this.exercise = plan.exercise?.trim() ?? '';
        if ((plan.scope === 'single' || plan.scope === 'context') &&
          (plan.percent === 75 || plan.percent === 90)) {
          this.scope = finding.kind === 'rhythm' ? 'context' : plan.scope;
          this.percent = plan.percent;
          this.planned = true;
        }
      }
    } catch (error) {
      if (revision === this.revision) {
        const message = (error as Error).message;
        this.message = message?.includes('本地建议') ? message : '无法连接 AI 教练服务，可先使用本地建议。';
      }
    } finally {
      if (revision === this.revision) {
        this.loading = false;
      }
    }
  }

  build() {
    if (this.feedback) {
      Column({ space: 8 }) {
        Text('练习建议')
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor('#15372D')
        Text(this.feedback.observation)
          .fontSize(16).lineHeight(23).fontColor('#123F30')
          .fontWeight(FontWeight.Medium)
        Text(this.exercise ? 'AI 练法' : '本地练法')
          .fontSize(12)
          .fontColor('#405951')
        Text(this.exercise || this.feedback.exercise)
          .fontSize(14).lineHeight(22)
          .fontColor('#405951')
        if (this.feedback.finding && !this.exercise) {
          Button(this.loading ? '正在生成…' : '生成 AI 练习建议')
            .enabled(!this.loading)
            .backgroundColor('#FFFFFF').fontColor('#007A4B').fontSize(14)
            .onClick(() => this.askCoach())
        }
        if (this.message) {
          Text(this.message)
            .fontSize(12)
            .fontColor('#80542E')
        }
        if (this.onDrill && this.feedback.finding && this.feedback.finding.noteIndex > 0) {
          Button((this.planned ? '按 AI 方案练习' :
            this.feedback.finding.kind === 'rhythm' || this.feedback.finding.kind === 'duration' ? '慢练节奏' : '慢练错音') +
            (this.scope === 'single' ? ' · 单音' : ' · 带相邻音'))
            .width('100%').height(46).backgroundColor('#007A4B').fontColor(Color.White)
            .onClick(() => { this.onDrill?.(this.scope, this.percent); })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(16)
      .backgroundColor('#E0F5EB')
      .borderRadius(18)
    }
  }
}
