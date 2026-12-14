import { AnalysisResult } from '../model/AudioAnalysis';
import { noteName } from '../model/DemoSong';

@Component
export struct AnalysisChart {
  @Require @Prop @Watch('draw') result: AnalysisResult;
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private draw(): void {
    const ctx = this.context;
    const left = 35;
    const width = ctx.width - left - 8;
    if (width <= 0) {
      return;
    }
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    ctx.font = '11px sans-serif';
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
    ctx.fillStyle = '#F6F0FC';
    ctx.fillRect(left, pitchTop, width, pitchHeight);
    ctx.fillRect(left, waveTop, width, waveHeight);
    ctx.fillStyle = '#211333';
    ctx.fillRect(left, specTop, width, specHeight);
    ctx.strokeStyle = '#DDD3E8';
    ctx.lineWidth = 1;
    const step = Math.max(1, Math.ceil((high - low) / 6));
    for (let midi = low; midi <= high; midi += step) {
      const y = yPitch(midi);
      ctx.beginPath();
      ctx.moveTo(left, y);
      ctx.lineTo(left + width, y);
      ctx.stroke();
      ctx.fillStyle = '#62596B';
      ctx.fillText(noteName(midi), 0, y + 4);
    }
    ctx.strokeStyle = '#8055B5';
    ctx.lineWidth = 2;
    ctx.beginPath();
    this.result.notes.forEach((note, i) => {
      if (i === 0 || note.start - this.result.notes[i - 1].end > 0.0001) {
        ctx.moveTo(xTime(note.start), yPitch(note.midi));
      } else {
        ctx.lineTo(xTime(note.start), yPitch(note.midi));
      }
      ctx.lineTo(xTime(note.end), yPitch(note.midi));
    });
    ctx.stroke();
    ctx.strokeStyle = '#087B66';
    ctx.beginPath();
    let connected = false;
    for (const point of this.result.pitch) {
      if (point.midi === null) {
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
    const colors: string[] = ['#211333', '#3D2468', '#62408B', '#9054A3', '#C56FA4',
      '#EB9B8E', '#F7C783', '#FFEDB6'];
    for (let i = 0; i < spectrum.length; i++) {
      const column = spectrum[i];
      const cell = specHeight / column.length;
      for (let band = 0; band < column.length; band++) {
        ctx.fillStyle = colors[Math.round(column[band] * (colors.length - 1))];
        ctx.fillRect(xTime(0.022 + i * 0.02), specTop + specHeight - (band + 1) * cell,
          width * 0.02 / duration + 0.25, cell + 0.25);
      }
    }
    ctx.fillStyle = '#241938';
    ctx.fillText('音高', left, 13);
    ctx.fillText('波形', left, waveTop - 7);
    ctx.fillText('频谱', left, specTop - 7);
    ctx.fillStyle = '#62596B';
    ctx.fillText('4 kHz', 0, specTop + 8);
    ctx.fillText('0 Hz', 0, specTop + specHeight);
    ctx.fillText('0 秒', left, 339);
    ctx.textAlign = 'center';
    ctx.fillText((duration / 2).toFixed(2) + ' 秒', left + width / 2, 339);
    ctx.textAlign = 'right';
    ctx.fillText(duration.toFixed(2) + ' 秒', left + width, 339);
    ctx.textAlign = 'left';
  }

  build() {
    Column({ space: 10 }) {
      Text('音频可视化').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#241938')
      Row({ space: 14 }) {
        Text('━ 标准音高').fontSize(13).fontColor('#8055B5')
        Text('━ 样本音高').fontSize(13).fontColor('#087B66')
      }
      Canvas(this.context)
        .width('100%').height(348)
        .onReady(() => this.draw())
        .onSizeChange(() => this.draw())
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(14)
    .borderRadius(18).backgroundColor('#FFFFFF')
  }
}
