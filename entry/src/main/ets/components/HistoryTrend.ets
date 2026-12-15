import { PracticeSummary, primaryLabel, primaryValue, trendChange } from '../model/PracticeHistory';

import { Palette } from './PracticeNav';

@Component
export struct HistoryTrend {
  @Prop @Watch('draw') items: PracticeSummary[] = [];
  @State @Watch('draw') private rhythm: boolean = false;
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
      ctx.arc(x, y, 4, 0, Math.PI * 2);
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
    ctx.fillStyle = '#686C73';
    ctx.strokeStyle = '#E1EBE6';
    for (let i = 0; i < 3; i++) {
      const y = 10 + (ctx.height - 20) * i / 2;
      ctx.fillText((100 - i * 50).toString(), 0, y);
      ctx.beginPath();
      ctx.moveTo(32, y);
      ctx.lineTo(ctx.width - 6, y);
      ctx.stroke();
    }
    this.line(this.rhythm, this.rhythm ? '#1F7082' : Palette.strong);
  }

  private count(rhythm: boolean): number {
    return this.items.filter((v: PracticeSummary) => (rhythm ? v.rhythm : primaryValue(v)) !== null).length;
  }

  @Builder
  option(name: string, rhythm: boolean) {
    Button(name).height(40).layoutWeight(1).fontSize(14)
      .backgroundColor(this.rhythm === rhythm ? Palette.strong : Palette.tint)
      .fontColor(this.rhythm === rhythm ? Color.White : Palette.strong)
      .onClick(() => { this.rhythm = rhythm; })
  }

  build() {
    Column({ space: 9 }) {
      Text('练习趋势').fontSize(18).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      if (this.items.length >= 2) {
        Text(this.items[this.items.length - 1].title + '  ·  同类最近 ' + this.items.length + ' 次')
          .fontSize(14).fontColor(Palette.muted)
        if (this.count(true) > 0) {
          Row({ space: 8 }) {
            this.option(primaryLabel(this.items[this.items.length - 1]), false)
            this.option('节奏分', true)
          }.width('100%')
        }
        if (this.count(this.rhythm) >= 2) {
          Text(this.label(this.rhythm)).fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor(this.rhythm ? '#1F7082' : Palette.strong)
          Canvas(this.ctx).height(108).width('100%')
            .onReady(() => { this.ready = true; this.draw(); })
            .onAreaChange(() => this.draw())
          Text('从左到右按练习时间排列，变化量与图中首次对比。').fontSize(13).lineHeight(19).fontColor(Palette.muted)
        } else {
          Text('该指标不足两次有效结果，暂时无法比较。').fontSize(14).fontColor(Palette.muted)
        }
      } else {
        Text('再完成一次同调、同速的练习，就能看到变化。').fontSize(14).lineHeight(21).fontColor(Palette.muted)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).backgroundColor(Color.White).padding(16).borderRadius(18)
  }
}
