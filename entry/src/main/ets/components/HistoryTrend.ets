import { PracticeSummary, primaryLabel, primaryValue, trendChange } from '../model/PracticeHistory';

const PITCH_COLOR = '#6943AC';
const RHYTHM_COLOR = '#137565';

@Component
export struct HistoryTrend {
  @Prop @Watch('draw') items: PracticeSummary[] = [];
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;

  private label(rhythm: boolean): string {
    const latest = this.items[this.items.length - 1];
    const value = rhythm ? latest.rhythm : primaryValue(latest);
    const change = trendChange(this.items, rhythm);
    const unit = !rhythm && latest.pitch === null ? '%' : '';
    const diff = change === null ? '' : change === 0 ? '  持平' : '  ' + (change > 0 ? '+' : '') + change +
      (unit ? ' 个百分点' : ' 分');
    return (rhythm ? '节奏分' : primaryLabel(latest)) + '  ' + (value === null ? '—' : value + unit) + diff;
  }

  private line(rhythm: boolean, color: string): void {
    const ctx = this.ctx;
    ctx.lineWidth = 2;
    ctx.strokeStyle = color;
    ctx.fillStyle = color;
    let previous = false;
    let px = 0;
    let py = 0;
    for (let i = 0; i < this.items.length; i++) {
      const item = this.items[i];
      const value = rhythm ? item.rhythm : primaryValue(item);
      if (value === null) {
        previous = false;
        continue;
      }
      const x = 34 + (ctx.width - 44) * i / (this.items.length - 1);
      const y = 10 + (ctx.height - 20) * (1 - value / 100);
      if (previous) {
        ctx.beginPath();
        ctx.moveTo(px, py);
        ctx.lineTo(x, y);
        ctx.stroke();
      }
      ctx.beginPath();
      ctx.arc(x, y, rhythm ? 2.5 : 4, 0, Math.PI * 2);
      ctx.fill();
      previous = true;
      px = x;
      py = y;
    }
  }

  private draw(): void {
    const ctx = this.ctx;
    if (!this.ready || this.items.length < 2 || ctx.width < 80) {
      return;
    }
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    ctx.font = '11vp sans-serif';
    ctx.textBaseline = 'middle';
    ctx.lineWidth = 1;
    ctx.fillStyle = '#756A85';
    ctx.strokeStyle = '#E7E2EC';
    for (let i = 0; i < 3; i++) {
      const y = 10 + (ctx.height - 20) * i / 2;
      ctx.fillText((100 - i * 50).toString(), 0, y);
      ctx.beginPath();
      ctx.moveTo(32, y);
      ctx.lineTo(ctx.width - 6, y);
      ctx.stroke();
    }
    this.line(false, PITCH_COLOR);
    this.line(true, RHYTHM_COLOR);
  }

  build() {
    Column({ space: 8 }) {
      Text('成长曲线').fontSize(18).fontWeight(FontWeight.Bold).fontColor('#241938')
      if (this.items.length >= 2) {
        Text('同一练习最近 ' + this.items.length + ' 次，按时间从左到右。变化与图中第一次比较。')
          .fontSize(13).lineHeight(20).fontColor('#62596B')
        Canvas(this.ctx).height(118).width('100%')
          .onReady(() => { this.ready = true; this.draw(); })
          .onAreaChange(() => this.draw())
        Text(this.label(false)).fontSize(15).fontColor(PITCH_COLOR)
        if (this.items[this.items.length - 1].rhythm !== null) {
          Text(this.label(true)).fontSize(15).fontColor(RHYTHM_COLOR)
        }
      } else {
        Text('再完成一次同调、同速的练习，就能看到变化。')
          .fontSize(14).fontColor('#62596B')
      }
    }
    .width('100%').alignItems(HorizontalAlign.Start).backgroundColor('#FFFFFF').padding(18).borderRadius(18)
  }
}
