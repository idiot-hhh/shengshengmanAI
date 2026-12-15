import { noteName } from '../audio/PitchResult';

@Component
export struct RangeKeyboard {
  @Prop @Watch('draw') low: number = 60;
  @Prop @Watch('draw') high: number = 72;
  @Prop @Watch('draw') measured: boolean = false;
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private black(midi: number): boolean {
    return [1, 3, 6, 8, 10].includes(midi % 12);
  }

  private draw(): void {
    const c = this.ctx;
    if (c.width < 80 || c.height < 60) return;
    // Extend the visible interval to white keys so neither end clips a sharp.
    let first = this.low - 2;
    let last = this.high + 2;
    if (this.black(first)) first--;
    if (this.black(last)) last++;
    let whites = 0;
    for (let i = first; i <= last; i++) {
      if (!this.black(i)) whites++;
    }
    const step = c.width / whites;
    c.clearRect(0, 0, c.width, c.height);
    c.fillStyle = '#D2DFDA';
    c.fillRect(0, 0, c.width, c.height);
    c.textAlign = 'center';
    c.font = '11vp sans-serif';
    for (const dark of [false, true]) {
      let index = 0;
      for (let i = first; i <= last; i++) {
        const black = this.black(i);
        const x = index * step;
        if (!black) index++;
        if (dark !== black) continue;
        const active = this.measured && i >= this.low && i <= this.high;
        if (black) {
          c.fillStyle = active ? '#007A4B' : '#223D36';
          c.fillRect(x - step * 0.3, 0, step * 0.6, c.height * 0.59);
        } else {
          c.fillStyle = active ? '#A5ECCB' : '#FFFFFF';
          c.fillRect(x + 0.6, 1, step - 1.2, c.height - 2);
          if (i % 12 === 0 && step >= 18) {
            c.fillStyle = '#265847';
            c.fillText(noteName(i), x + step / 2, c.height - 12);
          }
        }
      }
    }
  }

  build() {
    Canvas(this.ctx).width('100%').height(96).borderRadius(10).clip(true)
      .onReady(() => this.draw()).onSizeChange(() => this.draw())
  }
}
