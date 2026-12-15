import { PitchResult, noteName } from '../audio/PitchResult';

import { BEAT_MS } from '../audio/PracticeAudio';

const BEAT_SECONDS = BEAT_MS / 1000;

@Component
export struct PitchChart {
  @Prop @Watch('draw') result: PitchResult = {
    duration: 0, guided: false, points: [], onsets: [], notes: [], unmatchedOnsets: 0
  };
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;

  private midi(hz: number): number {
    return 69 + 12 * Math.log2(hz / 440);
  }

  private draw(): void {
    const ctx = this.canvas;
    if (!this.ready || ctx.width < 80 || ctx.height < 80 || this.result.duration <= 0) {
      return;
    }
    const left = 37;
    const top = 12;
    const width = ctx.width - left - 12;
    const height = ctx.height - top - 27;
    let low = this.result.notes.length ? this.result.notes[0].midi - 2 : 48;
    let high = this.result.notes.length ? this.result.notes[this.result.notes.length - 1].midi + 2 : 72;
    for (const point of this.result.points) {
      const midi = this.midi(point.hz);
      low = Math.min(low, Math.floor(midi));
      high = Math.max(high, Math.ceil(midi));
    }
    const noteStep = Math.max(2, Math.ceil((high - low) / 7));
    const x = (time: number): number => left + time / this.result.duration * width;
    const y = (midi: number): number => top + (high - midi) / (high - low) * height;

    ctx.clearRect(0, 0, ctx.width, ctx.height);
    ctx.font = '11vp sans-serif';
    ctx.lineWidth = 1;
    ctx.textBaseline = 'middle';
    ctx.fillStyle = '#425E53';
    ctx.strokeStyle = '#DAE8E0';
    ctx.textAlign = 'right';
    for (let note = low; note <= high; note += noteStep) {
      ctx.beginPath();
      ctx.moveTo(left, y(note));
      ctx.lineTo(left + width, y(note));
      ctx.stroke();
      ctx.fillText(noteName(note), left - 5, y(note));
    }
    ctx.textAlign = 'center';
    for (let i = 0; i <= 4; ++i) {
      const time = this.result.duration * i / 4;
      ctx.fillText(time.toFixed(1) + 's', x(time), top + height + 14);
    }

    ctx.save();
    ctx.beginPath();
    ctx.rect(left, top, width, height);
    ctx.clip();
    ctx.strokeStyle = '#A25A2C';
    ctx.setLineDash([3, 4]);
    for (const onset of this.result.onsets) {
      ctx.beginPath();
      ctx.moveTo(x(onset), top);
      ctx.lineTo(x(onset), top + height);
      ctx.stroke();
    }
    ctx.setLineDash([]);

    ctx.strokeStyle = '#A0A4AB';
    ctx.lineWidth = 5;
    for (const note of this.result.notes) {
      ctx.beginPath();
      ctx.moveTo(x(note.expected), y(note.midi));
      ctx.lineTo(x(note.expected + BEAT_SECONDS), y(note.midi));
      ctx.stroke();
    }

    ctx.lineWidth = 2;
    ctx.strokeStyle = '#009D60';
    ctx.fillStyle = '#009D60';
    ctx.beginPath();
    let previousTime = -1;
    for (const point of this.result.points) {
      const pointX = x(point.time);
      const pointY = y(this.midi(point.hz));
      if (previousTime < 0 || point.time - previousTime > 0.021) {
        ctx.fillRect(pointX, pointY, 1.5, 1.5);
        ctx.moveTo(pointX, pointY);
      } else {
        ctx.lineTo(pointX, pointY);
      }
      previousTime = point.time;
    }
    ctx.stroke();
    ctx.restore();
  }

  build() {
    Canvas(this.canvas)
      .width('100%')
      .height(235)
      .backgroundColor('#F8FBF9')
      .borderRadius(12)
      .onReady(() => {
        this.ready = true;
        this.draw();
      })
      .onAreaChange(() => this.draw())
  }
}
