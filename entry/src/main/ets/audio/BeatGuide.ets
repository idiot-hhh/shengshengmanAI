import { ReferenceNote } from './PitchGameScore';

const SAMPLES_PER_MS = 16;
const TAU = Math.PI * 2;

export function beatMs(bpm: number): number {
  return 60000 / Math.max(20, Math.min(400, bpm));
}

export function leadMs(bpm: number): number {
  // Keep the three preparatory taps audible even at very fast/slow tempos.
  let step = beatMs(bpm);
  while (step > 1000) {
    step /= 2;
  }
  while (step < 500) {
    step *= 2;
  }
  return Math.round(step * 3);
}

export function beatPulse(timeMs: number, bpm: number): number {
  const step = beatMs(bpm);
  const elapsed = timeMs - Math.floor(timeMs / step + 1e-8) * step;
  return Math.max(0, 1 - Math.max(0, elapsed) / Math.min(175, step * 0.6));
}

export function gradeFlash(now: number, start: number, grade: string): number {
  return start < 0 || now < start || grade === '—' ? 0 : Math.max(0, 1 - (now - start) / 390);
}

// Short swept transients have no sustained target F0. Render on a worker, never in writeData.
function tap(layer: Int16Array, atMs: number, accent: boolean, offbeat: boolean): void {
  const start = Math.round(atMs * SAMPLES_PER_MS);
  const length = (offbeat ? 11 : accent ? 39 : 24) * SAMPLES_PER_MS;
  const amplitude = offbeat ? 1250 : accent ? 4300 : 3050;
  for (let i = 0; i < length && start + i < layer.length; i++) {
    const t = i / 16000;
    const x = i / length;
    const body = Math.sin(TAU * t * (accent ? 480 - 205 * x : 1340 - 510 * x));
    const edge = Math.sin(TAU * (3180 * t + 0.24 * Math.sin(4351 * t)));
    const wave = offbeat ? edge : body * 0.75 + edge * 0.25;
    layer[start + i] = Math.round(amplitude * wave * Math.min(1, i / 8) * (1 - x) * (1 - x));
  }
}

function pluck(layer: Int16Array, atMs: number, durationMs: number, midi: number): void {
  const start = Math.round(atMs * SAMPLES_PER_MS);
  let bass = midi - 12;
  while (bass < 36) {
    bass += 12;
  }
  while (bass > 59) {
    bass -= 12;
  }
  const frequency = 440 * Math.pow(2, (bass - 69) / 12);
  const n = Math.round(Math.min(440, durationMs) * SAMPLES_PER_MS);
  for (let i = 0; i < n && start + i < layer.length; i++) {
    const phase = TAU * frequency * i / 16000;
    const envelope = Math.min(1, i / 90, (n - i) / 300) * Math.exp(-5 * i / n);
    const wave = Math.sin(phase) + 0.35 * Math.sin(phase * 2) + 0.17 * Math.sin(phase * 3);
    layer[start + i] = Math.round(4500 * envelope * wave);
  }
}

// First half is the speaker-safe rhythm layer. The second is only mixed for wired headphones.
export function renderBacking(notes: ReferenceNote[], bpm: number, durationMs: number): ArrayBuffer {
  if (!Number.isFinite(bpm) || !Number.isFinite(durationMs) || durationMs <= 0 || durationMs > 30001) {
    throw new Error('伴奏时长或速度无效');
  }
  const lead = leadMs(bpm);
  const step = beatMs(bpm);
  const size = Math.round((lead + durationMs) * SAMPLES_PER_MS);
  const pcm = new Int16Array(2 * size);
  const rhythm = pcm.subarray(0, size);
  const strings = pcm.subarray(size);
  for (let i = 0; i < 3; i++) {
    tap(rhythm, i * lead / 3, i === 0, false);
  }
  for (let i = 0; i * step < durationMs; i++) {
    tap(rhythm, lead + i * step, i % 4 === 0, false);
    if (step >= 400) {
      tap(rhythm, lead + (i + 0.5) * step, false, true);
    }
  }
  for (const note of notes) {
    pluck(strings, lead + note.startMs, note.endMs - note.startMs, note.midiPitch);
  }
  return pcm.buffer;
}

export class BackingCursor {
  private pcm: Int16Array;
  private lead: number;
  private epochMs: number = -1;
  private skip: number = 0;
  private cursor: number = 0;

  constructor(pcm: Int16Array, bpm: number) {
    this.pcm = pcm;
    this.lead = leadMs(bpm);
  }

  arm(songStartMs: number, positionMs: number): void {
    this.epochMs = songStartMs - this.lead;
    this.skip = Math.round(positionMs * SAMPLES_PER_MS);
    this.cursor = 0;
  }

  write(output: Int16Array, now: number, wired: boolean): void {
    if (this.epochMs < 0) {
      output.fill(0);
      return;
    }
    const expected = Math.round((now - this.epochMs) * SAMPLES_PER_MS);
    // Keep adjacent buffers contiguous despite callback jitter. Drop stale audio after a stall.
    if (Math.abs(expected - this.cursor) > 80 * SAMPLES_PER_MS) {
      this.cursor = expected;
    }
    const size = this.pcm.length / 2;
    const boundary = this.lead * SAMPLES_PER_MS;
    for (let i = 0; i < output.length; i++) {
      const index = this.cursor < boundary ? this.cursor : this.cursor + this.skip;
      output[i] = index < 0 || index >= size ? 0 : this.pcm[index] + (wired ? this.pcm[index + size] : 0);
      this.cursor++;
    }
  }
}
