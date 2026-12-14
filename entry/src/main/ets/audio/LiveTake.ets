import { GameStats } from './LiveJudge';
import { leadMs } from './BeatGuide';

// Start the visual cue only once PCM is flowing. Trim the crossing buffer at the same boundary.
export class CountIn {
  private pulseMs: number;
  private startMs: number = -1;
  private passed: boolean = false;

  constructor(bpm: number) {
    this.pulseMs = leadMs(bpm) / 3;
  }

  begin(now: number): number {
    this.startMs = now + 3 * this.pulseMs;
    this.passed = false;
    return this.startMs;
  }

  remaining(now: number): number {
    return Math.min(3, Math.max(0, Math.ceil((this.startMs - now) / this.pulseMs)));
  }

  trim(data: Int16Array, rate: number, delivered: number): Int16Array {
    if (this.passed) {
      return data;
    }
    const count = Math.max(0, Math.floor((delivered - this.startMs) * rate / 1000));
    this.passed = count > 0;
    return data.subarray(Math.max(0, data.length - count));
  }
}

// Store at most 30 seconds of mono 16 kHz audio, independent of the chart history.
export class LiveTake {
  private samples = new Float32Array(30 * 16000);
  private length: number = 0;
  private sum: number = 0;
  private pending: number = 0;

  beginSegment(positionMs: number): void {
    this.length = Math.min(this.length, Math.round(positionMs * 16));
    this.sum = 0;
    this.pending = 0;
  }

  append(data: Int16Array, rate: number): void {
    const stride = rate / 16000;
    for (let i = 0; i < data.length && this.length < this.samples.length; i++) {
      this.sum += data[i];
      this.pending++;
      if (this.pending === stride) {
        this.samples[this.length++] = this.sum / (32768 * stride);
        this.pending = 0;
        this.sum = 0;
      }
    }
  }

  finish(durationMs: number): ArrayBuffer {
    return this.samples.slice(0, Math.min(this.length, Math.round(durationMs * 16))).buffer;
  }
}

// Only the returning result page consumes this recording. Never serialize PCM in router params.
export interface CompletedTake {
  pcm: ArrayBuffer;
  stats?: GameStats;
}
let completedTake: CompletedTake | undefined = undefined;

export function publishTake(data: ArrayBuffer, stats?: GameStats): void {
  completedTake = { pcm: data, stats: stats };
}

export function consumeSession(): CompletedTake | undefined {
  const data = completedTake;
  completedTake = undefined;
  return data;
}

export function consumeTake(): ArrayBuffer | undefined {
  return consumeSession()?.pcm;
}
