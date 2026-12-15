import { AnalysisResult } from '../model/AudioAnalysis';
import { noteName } from '../model/DemoSong';

@Component
export struct AnalysisChart {
  @Require @Prop @Watch('draw') result: AnalysisResult;
  @Prop details: boolean = false;
  @Prop sample: boolean = false;
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private draw(): void {
    const ctx = this.context;
    const left = 40;
    const width = ctx.width - left - 8;
    if (width <= 0) {
      return;
    }
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    ctx.font = '11vp sans-serif';
    const duration = this.result.duration;
    const pitchTop = 24;
    const pitchHeight = 112;
    const waveTop = 163;
    const waveHeight = 49;
    const specTop = 241;
    const specHeight = 80;
    let low = 127;
    let high = 0;
    for (const note of this.result.notes) {
      low = Math.min(low, note.midi);
      high = Math.max(high, note.midi);
    }
    for (const point of this.result.pitch) {
      if (point.midi !== null) {
        low = Math.min(low, point.midi);
        high = Math.max(high, point.midi);
      }
    }
    low = Math.floor(low) - 1;
    high = Math.ceil(high) + 1;
    const yPitch = (midi: number): number => pitchTop + (high - midi) * pitchHeight / (high - low);
    const xTime = (time: number): number => left + width * time / duration;
    ctx.fillStyle = '#F6FAF8';
    ctx.fillRect(left, pitchTop, width, pitchHeight);
    if (this.details) ctx.fillRect(left, waveTop, width, waveHeight);
    ctx.fillStyle = '#0D302D';
    if (this.details) ctx.fillRect(left, specTop, width, specHeight);
    ctx.strokeStyle = '#DFE9E4';
    ctx.lineWidth = 1;
    const step = Math.max(1, Math.ceil((high - low) / 6));
    for (let midi = low; midi <= high; midi += step) {
      const y = yPitch(midi);
      ctx.beginPath();
      ctx.moveTo(left, y);
      ctx.lineTo(left + width, y);
      ctx.stroke();
      ctx.fillStyle = '#546960';
      ctx.fillText(noteName(midi), 0, y + 4);
    }
    ctx.strokeStyle = '#A0A4AB';
    ctx.lineWidth = 5;
    ctx.beginPath();
    for (const note of this.result.notes) {
      ctx.moveTo(xTime(note.start), yPitch(note.midi));
      ctx.lineTo(xTime(note.end), yPitch(note.midi));
    }
    ctx.stroke();
    ctx.strokeStyle = '#009D60';
    ctx.lineWidth = 2;
    ctx.beginPath();
    let connected = false;
    let index = 0;
    for (const point of this.result.pitch) {
      while (index < this.result.notes.length && this.result.notes[index].end <= point.time) {
        const end = this.result.notes[index++].end;
        if (index < this.result.notes.length && this.result.notes[index].start > end + 0.0001) connected = false;
      }
      if (index >= this.result.notes.length || point.time < this.result.notes[index].start || point.midi === null) {
        connected = false;
      } else {
        const x = xTime(point.time);
        const y = yPitch(point.midi);
        if (connected) {
          ctx.lineTo(x, y);
        } else {
          ctx.moveTo(x, y);
        }
        connected = true;
      }
    }
    ctx.stroke();

    if (!this.details) {
      this.timeAxis(left, width, duration, 156);
      return;
    }
    const waveform = this.result.waveform;
    const middle = waveTop + waveHeight / 2;
    ctx.strokeStyle = '#087B66';
    ctx.lineWidth = 1;
    ctx.beginPath();
    for (let i = 0; i < waveform.length; i += 2) {
      const x = xTime(this.result.audioDuration * (i + 1) / waveform.length);
      ctx.moveTo(x, middle - waveform[i] * waveHeight / 2);
      ctx.lineTo(x, middle - waveform[i + 1] * waveHeight / 2);
    }
    ctx.stroke();

    const spectrum = this.result.spectrum;
    const colors: string[] = ['#0D302D', '#10483E', '#146753', '#209677', '#5AC29C',
      '#A8EABB', '#F7C783', '#FFEDB6'];
    for (let i = 0; i < spectrum.length; i++) {
      const column = spectrum[i];
      const cell = specHeight / column.length;
      for (let band = 0; band < column.length; band++) {
        ctx.fillStyle = colors[Math.round(column[band] * (colors.length - 1))];
        ctx.fillRect(xTime(0.032 + i * 0.02), specTop + specHeight - (band + 1) * cell,
          width * 0.02 / duration + 0.25, cell + 0.25);
      }
    }
    ctx.fillStyle = '#122C26';
    ctx.fillText('音高', left, 13);
    ctx.fillText('波形', left, waveTop - 7);
    ctx.fillText('频谱', left, specTop - 7);
    ctx.fillStyle = '#546960';
    ctx.fillText('4 kHz', 0, specTop + 8);
    ctx.fillText('0 Hz', 0, specTop + specHeight);
    this.timeAxis(left, width, duration, 339);
  }

  private timeAxis(left: number, width: number, duration: number, y: number): void {
    const ctx = this.context;
    ctx.fillStyle = '#546960';
    ctx.fillText('0 秒', left, y);
    ctx.textAlign = 'center';
    ctx.fillText((duration / 2).toFixed(2) + ' 秒', left + width / 2, y);
    ctx.textAlign = 'right';
    ctx.fillText(duration.toFixed(2) + ' 秒', left + width, y);
    ctx.textAlign = 'left';
  }

  build() {
    Column({ space: 10 }) {
      Text(this.details ? '详细分析' : '音高对比').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#122C26')
      Row({ space: 14 }) {
        Text('━ 标准音高').fontSize(13).fontColor('#67736E')
        Text(this.sample ? '━ 示例音高' : '━ 我的音高').fontSize(13).fontColor('#087B66')
      }
      Canvas(this.context)
        .width('100%').height(this.details ? 348 : 166)
        .onReady(() => this.draw())
        .onSizeChange(() => this.draw())
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(14)
    .borderRadius(18).backgroundColor('#FFFFFF')
  }
}
