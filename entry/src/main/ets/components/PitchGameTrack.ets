import { PitchGamePoint, ReferenceNote } from '../audio/PitchGameScore';
import { noteName } from '../audio/PitchResult';
import { practiceClock } from '../audio/PracticeAudio';
import { LivePitchFrame } from '../audio/LivePitchCapture';
import { beatMs, beatPulse } from '../audio/BeatGuide';

export const TRACK_HISTORY_MS = 850;
const LOOK_AHEAD_MS = 2850;
const MAX_TRACE_GAP_MS = 70;

export interface PitchTrackFrame {
  timeMs: number;
  points: PitchGamePoint[];
  sample?: LivePitchFrame;
  sampleTargetMidi?: number;
  bpm?: number;
  playing?: boolean;
  grade?: string;
  hitMidi?: number;
  strength?: number;
}

@Component
export struct PitchGameTrack {
  @Prop @Watch('draw') frame: PitchTrackFrame = { timeMs: 0, points: [] };
  @Prop @Watch('updatePitchAxis') notes: ReferenceNote[] = [];
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;
  private ticks: number[] = [];
  private labels: string[] = [];
  private minMidi: number = 58;
  private maxMidi: number = 74;
  private baseMinMidi: number = 58;
  private baseMaxMidi: number = 74;
  private previousTimeMs: number = 0;
  private lastPaintedSampleMs: number = -1;
  private measuredFrames: number = 0;
  private workerMs: number = 0;
  private paintMs: number = 0;
  private centerToPaintMs: number = 0;

  private updatePitchAxis(): void {
    const pitches = Array.from(new Set(this.notes.map((note: ReferenceNote): number => note.midiPitch)));
    pitches.sort((a: number, b: number): number => a - b);
    this.baseMinMidi = (pitches[0] ?? 60) - 2;
    this.baseMaxMidi = (pitches[pitches.length - 1] ?? 72) + 2;
    this.minMidi = this.baseMinMidi;
    this.maxMidi = this.baseMaxMidi;
    const step = Math.max(1, Math.ceil(pitches.length / 8));
    this.ticks = pitches.filter((_pitch: number, index: number): boolean => index % step === 0);
    this.labels = this.ticks.map((pitch: number): string => noteName(pitch));
    this.draw();
  }

  private timeX(timeMs: number, hitX: number, scale: number): number {
    return hitX + (timeMs - this.frame.timeMs) * scale;
  }

  private pitchY(midiPitch: number, top: number, height: number): number {
    return top + (this.maxMidi - midiPitch) / (this.maxMidi - this.minMidi) * height;
  }

  private noteBar(x: number, y: number, width: number, active: boolean): void {
    const ctx = this.context;
    const height = 12;
    const radius = Math.min(5, width / 2);
    // arcTo is available on the project's API 12 minimum.
    ctx.beginPath();
    ctx.moveTo(x + radius, y);
    ctx.arcTo(x + width, y, x + width, y + height, radius);
    ctx.arcTo(x + width, y + height, x, y + height, radius);
    ctx.arcTo(x, y + height, x, y, radius);
    ctx.arcTo(x, y, x + width, y, radius);
    ctx.closePath();
    ctx.fillStyle = active ? '#38D9E6' : '#237D91';
    ctx.fill();
  }

  private draw(): void {
    const ctx = this.context;
    if (!this.ready || ctx.width < 120 || ctx.height < 100) {
      return;
    }
    if (this.frame.timeMs < this.previousTimeMs) {
      this.minMidi = this.baseMinMidi;
      this.maxMidi = this.baseMaxMidi;
    }
    this.previousTimeMs = this.frame.timeMs;
    const pitch = this.frame.sample?.midiPitch ?? 0;
    if (pitch > 0) {
      if (pitch < this.minMidi) {
        this.minMidi = Math.floor(pitch / 12) * 12 - 1;
      } else if (pitch > this.maxMidi) {
        this.maxMidi = Math.ceil(pitch / 12) * 12 + 1;
      }
    }
    const left = 36;
    const right = ctx.width - 12;
    const top = 12;
    const height = ctx.height - 36;
    const width = right - left;
    const scale = width / (TRACK_HISTORY_MS + LOOK_AHEAD_MS);
    const hitX = left + TRACK_HISTORY_MS * scale;
    const visibleStart = this.frame.timeMs - TRACK_HISTORY_MS;
    const visibleEnd = this.frame.timeMs + LOOK_AHEAD_MS;

    ctx.clearRect(0, 0, ctx.width, ctx.height);
    ctx.font = '10vp sans-serif';
    ctx.textBaseline = 'middle';
    ctx.textAlign = 'right';
    ctx.fillStyle = '#9BAECC';
    ctx.strokeStyle = '#23314A';
    ctx.lineWidth = 1;
    ctx.beginPath();
    this.ticks.forEach((midiPitch: number, index: number) => {
      const y = this.pitchY(midiPitch, top, height);
      ctx.fillText(this.labels[index], left - 7, y);
      ctx.moveTo(left, y);
      ctx.lineTo(right, y);
    });
    ctx.stroke();

    ctx.save();
    ctx.beginPath();
    ctx.rect(left, top, width, height);
    ctx.clip();
    const bpm = this.frame.bpm ?? 80;
    const step = beatMs(bpm);
    const pulse = this.frame.playing ? beatPulse(this.frame.timeMs, bpm) : 0;
    ctx.beginPath();
    ctx.strokeStyle = '#223952';
    for (let beat = Math.max(0, Math.ceil(visibleStart / step)); beat * step <= visibleEnd; beat++) {
      const x = this.timeX(beat * step, hitX, scale);
      ctx.moveTo(x, top);
      ctx.lineTo(x, top + height);
    }
    ctx.stroke();
    this.notes.forEach((note: ReferenceNote) => {
      if (note.endMs < visibleStart || note.startMs > visibleEnd) {
        return;
      }
      const from = this.timeX(note.startMs, hitX, scale);
      const to = this.timeX(note.endMs, hitX, scale);
      this.noteBar(from, this.pitchY(note.midiPitch, top, height) - 6,
        Math.max(2, to - from), note.startMs <= this.frame.timeMs && this.frame.timeMs < note.endMs);
    });

    ctx.strokeStyle = '#38D9E6';
    ctx.lineWidth = 1.2 + 1.5 * pulse;
    ctx.beginPath();
    ctx.moveTo(hitX, top);
    ctx.lineTo(hitX, top + height);
    ctx.stroke();
    this.drawTrace(visibleStart, hitX, scale, top, height);
    this.drawHit(hitX, top, height);
    ctx.restore();

    ctx.textAlign = 'center';
    ctx.fillStyle = '#A7DFE8';
    ctx.fillText('判定线', hitX, ctx.height - 12);
    if (this.frame.playing) {
      ctx.fillStyle = pulse > 0.2 ? '#38D9E6' : '#8AA0BC';
      ctx.beginPath();
      ctx.arc(right - 57, ctx.height - 12, 2 + 2 * pulse, 0, 2 * Math.PI);
      ctx.fill();
      ctx.textAlign = 'right';
      ctx.fillText('第 ' + (Math.floor(this.frame.timeMs / step) + 1) + ' 拍', right, ctx.height - 12);
    }
    this.measureDraw(this.frame.sample);
  }

  private drawHit(x: number, top: number, height: number): void {
    const strength = this.frame.strength ?? 0;
    const grade = this.frame.grade ?? '';
    if (strength <= 0 || !grade || !this.frame.hitMidi) {
      return;
    }
    const ctx = this.context;
    const y = this.pitchY(this.frame.hitMidi, top, height);
    const color = grade === 'Miss' ? '#FB923C' : grade === 'Good' ? '#38D9E6' : '#4ADE80';
    ctx.save();
    ctx.globalAlpha = Math.min(1, strength * 1.7);
    if (grade !== 'Miss') {
      ctx.strokeStyle = color;
      ctx.lineWidth = 1 + 1.5 * strength;
      ctx.beginPath();
      ctx.arc(x, y, 7 + (1 - strength) * (grade === 'Perfect' ? 17 : 10), 0, Math.PI * 2);
      ctx.stroke();
    }
    ctx.fillStyle = color;
    ctx.font = 'bold 13vp sans-serif';
    ctx.textAlign = 'left';
    const offset = y < top + 38 ? 32 : -20;
    ctx.fillText(grade, x + 10, y + offset - (1 - strength) * 9);
    ctx.restore();
  }

  private measureDraw(sample?: LivePitchFrame): void {
    if (!sample || sample.timestampMs === this.lastPaintedSampleMs) {
      return;
    }
    this.lastPaintedSampleMs = sample.timestampMs;
    const now = practiceClock();
    this.measuredFrames++;
    this.workerMs += sample.analyzedAtMs - sample.deliveredAtMs;
    this.paintMs += now - sample.deliveredAtMs;
    this.centerToPaintMs += now - sample.timestampMs;
    if (this.measuredFrames === 30) {
      console.info(`[LivePitch] avg over 30 frames: callback→YIN ${(this.workerMs / 30).toFixed(1)} ms, ` +
        `callback→Canvas ${(this.paintMs / 30).toFixed(1)} ms, ` +
        `estimated PCM center→Canvas ${(this.centerToPaintMs / 30).toFixed(1)} ms`);
      this.measuredFrames = 0;
      this.workerMs = 0;
      this.paintMs = 0;
      this.centerToPaintMs = 0;
    }
  }

  private drawTrace(visibleStart: number, hitX: number, scale: number, top: number, height: number): void {
    const ctx = this.context;
    let previous = -Infinity;
    let lastX = 0;
    let lastY = 0;
    ctx.lineJoin = 'round';
    ctx.lineCap = 'round';
    ctx.lineWidth = 2.6;
    ctx.strokeStyle = '#C084FC';
    ctx.beginPath();
    for (const point of this.frame.points) {
      if (point.timeMs > this.frame.timeMs) {
        break;
      }
      if (point.timeMs < visibleStart) {
        continue;
      }
      // An unvoiced frame explicitly breaks the trace, even with consecutive timestamps.
      if (!Number.isFinite(point.midiPitch) || point.midiPitch <= 0) {
        previous = -Infinity;
        continue;
      }
      lastX = this.timeX(point.timeMs, hitX, scale);
      lastY = this.pitchY(point.midiPitch, top, height);
      if (point.timeMs - previous > MAX_TRACE_GAP_MS) {
        ctx.moveTo(lastX, lastY);
      } else {
        ctx.lineTo(lastX, lastY);
      }
      previous = point.timeMs;
    }
    ctx.stroke();
    if (this.frame.timeMs - previous <= MAX_TRACE_GAP_MS) {
      ctx.fillStyle = '#C084FC';
      ctx.beginPath();
      ctx.arc(lastX, lastY, 4, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  build() {
    Canvas(this.context)
      .width('100%')
      .height(294)
      .backgroundColor('#10192D')
      .borderRadius(14)
      .onReady(() => {
        this.ready = true;
        this.updatePitchAxis();
      })
      .onAreaChange(() => this.draw())
  }
}
