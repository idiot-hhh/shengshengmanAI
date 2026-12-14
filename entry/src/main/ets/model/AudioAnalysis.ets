import { BEAT_SECONDS, TargetNote } from './DemoSong';
import { ImportedScore, ScoreEvent } from './Score';
import { analyzeRhythm } from './RhythmAnalysis';
import type { RhythmReport } from './RhythmAnalysis';

const RATE: number = 16000;
const FRAME: number = 1024;
const HOP: number = 160;
const MIN_LAG: number = 16;
const MAX_LAG: number = 229;
const BANDS: number = 48;
const TOLERANCE: number = 50;

export interface PitchFrame {
  time: number;
  midi: number | null;
}

export interface NoteResult {
  midi: number;
  start: number;
  end: number;
  cents: number | null;
}

export interface AnalysisResult {
  rhythm?: RhythmReport;
  duration: number;
  audioDuration: number;
  leadingSilence: number;
  aligned: boolean;
  waveform: number[];
  pitch: PitchFrame[];
  spectrum: number[][];
  notes: NoteResult[];
  score: number | null;
  coverage: number;
  hitRate: number | null;
}

function chunkName(view: DataView, at: number): string {
  return String.fromCharCode(view.getUint8(at), view.getUint8(at + 1),
    view.getUint8(at + 2), view.getUint8(at + 3));
}

export function decodeWav(bytes: Uint8Array): Float32Array {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (view.byteLength < 12 || chunkName(view, 0) !== 'RIFF' || chunkName(view, 8) !== 'WAVE') {
    throw new Error('无效的 WAV 文件');
  }
  let channels = 0;
  let sourceRate = 0;
  let bits = 0;
  let encoding = 0;
  let dataOffset = 0;
  let dataSize = 0;
  for (let at = 12; at + 8 <= view.byteLength;) {
    const name = chunkName(view, at);
    const size = view.getUint32(at + 4, true);
    const start = at + 8;
    if (size > view.byteLength - start) {
      throw new Error('WAV 数据不完整');
    }
    if (name === 'fmt ' && size >= 16) {
      encoding = view.getUint16(start, true);
      channels = view.getUint16(start + 2, true);
      sourceRate = view.getUint32(start + 4, true);
      bits = view.getUint16(start + 14, true);
    } else if (name === 'data') {
      dataOffset = start;
      dataSize = size;
    }
    at = start + size + (size % 2);
  }
  const stride = channels * 2;
  if (encoding !== 1 || (channels !== 1 && channels !== 2) || bits !== 16 ||
    sourceRate < 8000 || sourceRate > 96000 || dataSize < stride || dataSize % stride !== 0) {
    throw new Error('请选择 8–96 kHz、单声道或双声道的 16 位 PCM WAV。');
  }
  const frames = dataSize / stride;
  if (frames / sourceRate > 45) {
    throw new Error('请选择 45 秒以内的练唱录音。');
  }
  const mono = new Float32Array(frames);
  for (let i = 0; i < frames; i++) {
    const offset = dataOffset + i * stride;
    const left = view.getInt16(offset, true);
    mono[i] = channels === 1 ? left / 32768 : (left + view.getInt16(offset + 2, true)) / 65536;
  }
  if (sourceRate === RATE) {
    return mono;
  }
  const ratio = sourceRate / RATE;
  const output = new Float32Array(Math.floor(frames / ratio));
  for (let i = 0; i < output.length; i++) {
    const start = i * ratio;
    if (ratio < 1) {
      const index = Math.floor(start);
      output[i] = mono[index] + (mono[Math.min(frames - 1, index + 1)] - mono[index]) * (start - index);
    } else {
      const end = Math.min(frames, (i + 1) * ratio);
      let sum = 0;
      for (let j = Math.floor(start); j < Math.ceil(end); j++) {
        sum += mono[j] * (Math.min(j + 1, end) - Math.max(j, start));
      }
      output[i] = sum / (end - start);
    }
  }
  return output;
}

function yin(samples: Float32Array, start: number, difference: Float32Array): number | null {
  const width = FRAME - MAX_LAG;
  let energy = 0;
  for (let i = 0; i < FRAME; i++) {
    energy += samples[start + i] ** 2;
  }
  if (energy / FRAME < 0.000025) {
    return null;
  }
  let running = 0;
  difference[0] = 1;
  for (let lag = 1; lag <= MAX_LAG; lag++) {
    let sum = 0;
    for (let i = 0; i < width; i++) {
      const delta = samples[start + i] - samples[start + i + lag];
      sum += delta * delta;
    }
    running += sum;
    difference[lag] = running === 0 ? 1 : sum * lag / running;
  }
  for (let lag = MIN_LAG; lag < MAX_LAG; lag++) {
    if (difference[lag] >= 0.15) {
      continue;
    }
    while (lag < MAX_LAG && difference[lag + 1] < difference[lag]) {
      lag++;
    }
    let period = lag;
    if (lag < MAX_LAG) {
      const left = difference[lag - 1];
      const center = difference[lag];
      const right = difference[lag + 1];
      const curvature = left - 2 * center + right;
      if (curvature > 0) {
        period += 0.5 * (left - right) / curvature;
      }
    }
    return 69 + 12 * Math.log2(RATE / period / 440);
  }
  return null;
}

function waveform(samples: Float32Array): number[] {
  const buckets = Math.min(360, samples.length);
  const extrema: number[] = [];
  for (let i = 0; i < buckets; i++) {
    let low = 1;
    let high = -1;
    const end = Math.floor((i + 1) * samples.length / buckets);
    for (let j = Math.floor(i * samples.length / buckets); j < end; j++) {
      low = Math.min(low, samples[j]);
      high = Math.max(high, samples[j]);
    }
    extrema.push(low, high);
  }
  return extrema;
}

function spectrum(samples: Float32Array): number[][] {
  const columns: number[][] = [];
  const real = new Float32Array(FRAME);
  const imag = new Float32Array(FRAME);
  const window = new Float32Array(FRAME);
  const reverse = new Int32Array(FRAME);
  for (let i = 0; i < FRAME; i++) {
    window[i] = 0.5 - 0.5 * Math.cos(2 * Math.PI * i / (FRAME - 1));
    reverse[i] = (reverse[i >> 1] >> 1) | ((i & 1) * (FRAME >> 1));
  }
  for (let at = 0; at + FRAME <= samples.length; at += HOP * 2) {
    imag.fill(0);
    for (let i = 0; i < FRAME; i++) {
      real[reverse[i]] = samples[at + i] * window[i];
    }
    for (let size = 2; size <= FRAME; size *= 2) {
      const half = size / 2;
      for (let offset = 0; offset < half; offset++) {
        const angle = -2 * Math.PI * offset / size;
        const cos = Math.cos(angle);
        const sin = Math.sin(angle);
        for (let i = offset; i < FRAME; i += size) {
          const j = i + half;
          const r = real[j] * cos - imag[j] * sin;
          const im = real[j] * sin + imag[j] * cos;
          real[j] = real[i] - r;
          imag[j] = imag[i] - im;
          real[i] += r;
          imag[i] += im;
        }
      }
    }
    const column: number[] = [];
    for (let band = 0; band < BANDS; band++) {
      let peak = 0;
      const end = Math.floor((band + 1) * 256 / BANDS);
      for (let bin = Math.floor(band * 256 / BANDS); bin < end; bin++) {
        peak = Math.max(peak, (real[bin] ** 2 + imag[bin] ** 2) / (FRAME / 4) ** 2);
      }
      column.push(Math.max(0, Math.min(1, (10 * Math.log10(Math.max(peak, 1e-8)) + 70) / 70)));
    }
    columns.push(column);
  }
  return columns;
}

export function analyze(samples: Float32Array, targets: TargetNote[]): AnalysisResult {
  let start = 0;
  const events = targets.map((target: TargetNote): ScoreEvent => {
    const end = start + target.beats * BEAT_SECONDS;
    const event: ScoreEvent = { midi: target.midi, start: start, end: end };
    start = end;
    return event;
  });
  return analyzeEvents(samples, events, start);
}

export function analyzeScore(samples: Float32Array, score: ImportedScore): AnalysisResult {
  return analyzeEvents(samples, score.events, score.duration, false, score.bpm, true);
}

export function analyzeLiveRecording(samples: Float32Array, score: ImportedScore): AnalysisResult {
  // PCM starts at the end of the count-in. Preserve a late entrance, even on note one.
  return analyzeEvents(samples, score.events, score.duration, true, score.bpm, true);
}

function meanPower(samples: Float32Array, start: number, length: number): number {
  let power = 0;
  for (let i = start; i < start + length; i++) {
    power += samples[i] * samples[i];
  }
  return power / length;
}

function findVoiceStart(samples: Float32Array): number {
  const difference = new Float32Array(MAX_LAG + 1);
  let previous: number | null = null;
  let voiced = 0;
  for (let at = 0; at + FRAME <= samples.length; at += HOP) {
    const pitch = yin(samples, at, difference);
    if (pitch === null) {
      voiced = 0;
    } else {
      voiced = previous !== null && Math.abs(pitch - previous) <= 2.5 ? voiced + 1 : 1;
    }
    previous = pitch;
    if (voiced < 3) {
      continue;
    }
    // Use pitch to reject noise and short clicks, then locate the attack in 10 ms blocks.
    const threshold = Math.max(0.000025, meanPower(samples, at, FRAME) * 0.04);
    for (let onset = Math.max(0, at - 4 * HOP); onset <= at + 2 * HOP; onset += HOP) {
      let audible = 0;
      for (let i = 0; i < 4 && meanPower(samples, onset + i * HOP, HOP) >= threshold; i++) {
        audible++;
      }
      if (audible === 4) {
        return onset;
      }
    }
  }
  return -1;
}

export function analyzeImportedRecording(samples: Float32Array, score: ImportedScore): AnalysisResult {
  const firstNote = score.events.find((event: ScoreEvent) => event.midi !== null);
  const onset = firstNote ? findVoiceStart(samples) : -1;
  // Subtract the score's own opening rest before removing extra silence in the file.
  const skip = onset >= 0 && firstNote ? Math.max(0, onset - Math.round(firstNote.start * RATE)) : 0;
  const result = analyzeEvents(samples.subarray(skip), score.events, score.duration, true, score.bpm, false);
  result.leadingSilence = skip / RATE;
  return result;
}

// Segmental DTW: each event consumes a contiguous run of 20 ms observations.
// Keep original pitches and recording times intact, warp only score boundaries.
function alignEvents(events: ScoreEvent[], pitch: PitchFrame[], seconds: number): ScoreEvent[] {
  let first = 0;
  let last = events.length - 1;
  while (first <= last && events[first].midi === null) {
    first++;
  }
  while (last >= first && events[last].midi === null) {
    last--;
  }
  let tail = pitch.length - 1;
  while (tail >= 0 && pitch[tail].midi === null) {
    tail--;
  }
  if (tail < 0 || first >= last) {
    return events;
  }
  const step = 2 * HOP / RATE;
  const origin = events[first].start;
  const span = events[last].end - origin;
  const finish = Math.min(seconds, pitch[tail].time + FRAME / (2 * RATE));
  const count = Math.round((finish - origin) / step);
  const ratio = count * step / span;
  // Avoid forcing an implausible match on truncated or unrelated recordings.
  if (ratio < 0.55 || ratio > 1.8 || count < last - first + 1) {
    return events;
  }
  const back: Int32Array[] = [];
  let prev = new Float64Array(count + 1);
  prev.fill(Infinity);
  prev[0] = 0;
  for (let i = first; i <= last; i++) {
    const event = events[i];
    const target = event.midi;
    const expected = (event.end - event.start) * ratio / step;
    const prefix = new Float64Array(count + 1);
    for (let j = 0; j < count; j++) {
      const frame = Math.round(((origin + (j + 0.5) * step) * RATE - FRAME / 2) / HOP);
      const actual = pitch[Math.max(0, Math.min(pitch.length - 1, frame))].midi;
      let cost = target === actual ? 0 : 1;
      if (target !== null && actual !== null) {
        cost = Math.min(1, Math.abs(actual - target) / 2);
      }
      prefix[j + 1] = prefix[j] + cost;
    }
    const row = new Float64Array(count + 1);
    row.fill(Infinity);
    const path = new Int32Array(count + 1);
    const minLength = Math.max(1, Math.floor(expected * 0.5));
    const maxLength = Math.ceil(expected * 1.8);
    const center = (event.end - origin) * ratio / step;
    const band = Math.ceil(Math.max(1.2, span * ratio * 0.12) / step);
    for (let end = Math.max(1, Math.floor(center - band)); end <= Math.min(count, center + band); end++) {
      for (let start = Math.max(0, end - maxLength); start <= end - minLength; start++) {
        // Penalize compression so a wrong or silent note cannot disappear.
        const delta = end - start - expected;
        const total = prev[start] + prefix[end] - prefix[start] + 0.65 * delta * delta / expected;
        if (total < row[end]) {
          row[end] = total;
          path[end] = start;
        }
      }
    }
    back.push(path);
    prev = row;
  }
  if (!Number.isFinite(prev[count])) {
    return events;
  }
  const aligned: ScoreEvent[] = [];
  let end = count;
  for (let i = last; i >= first; i--) {
    const start = back[i - first][end];
    aligned.unshift({ midi: events[i].midi, start: origin + start * step, end: origin + end * step });
    end = start;
  }
  return aligned;
}

function analyzeEvents(samples: Float32Array, events: ScoreEvent[], scoreDuration: number, flexible: boolean = false,
  bpm: number = 0, guided: boolean = false): AnalysisResult {
  const pitch: PitchFrame[] = [];
  const difference = new Float32Array(MAX_LAG + 1);
  for (let at = 0; at + FRAME <= samples.length; at += HOP) {
    pitch.push({ time: (at + FRAME / 2) / RATE, midi: yin(samples, at, difference) });
  }
  const timeline = flexible ? alignEvents(events, pitch, samples.length / RATE) : events;
  const notes: NoteResult[] = [];
  let totalScore = 0;
  let detected = 0;
  let validFrames = 0;
  let hits = 0;
  for (const target of timeline) {
    const midi = target.midi;
    if (midi === null) {
      continue;
    }
    const start = target.start;
    const end = target.end;
    const duration = end - start;
    const values: number[] = [];
    const first = Math.max(0, Math.ceil(((start + duration * 0.2) * RATE - FRAME / 2) / HOP));
    for (let i = first; i < pitch.length && pitch[i].time < end - duration * 0.2; i++) {
      const actual = pitch[i].midi;
      if (actual !== null) {
        values.push((actual - midi) * 100);
      }
    }
    let cents: number | null = null;
    if (values.length >= Math.max(3, Math.ceil(duration * 0.6 * RATE / HOP * 0.5))) {
      values.sort((left, right) => left - right);
      const middle = Math.floor(values.length / 2);
      const median = values.length % 2 === 0 ? (values[middle - 1] + values[middle]) / 2 : values[middle];
      cents = Math.round(median);
      detected++;
      totalScore += Math.max(0, 100 - Math.abs(median));
      validFrames += values.length;
      hits += values.filter((value: number) => Math.abs(value) <= TOLERANCE).length;
    }
    notes.push({ midi: midi, start: start, end: end, cents: cents });
  }
  return {
    rhythm: bpm > 0 ? analyzeRhythm(samples, pitch, events, timeline, bpm, guided) : undefined,
    duration: timeline !== events ? samples.length / RATE : Math.max(samples.length / RATE, scoreDuration),
    audioDuration: samples.length / RATE,
    leadingSilence: 0,
    aligned: timeline !== events,
    waveform: waveform(samples),
    pitch: pitch,
    spectrum: spectrum(samples),
    notes: notes,
    score: detected === 0 ? null : Math.round(totalScore / notes.length),
    coverage: notes.length === 0 ? 0 : Math.round(100 * detected / notes.length),
    hitRate: validFrames === 0 ? null : Math.round(100 * hits / validFrames)
  };
}
