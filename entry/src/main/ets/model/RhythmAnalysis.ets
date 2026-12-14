import type { PitchFrame } from './AudioAnalysis';
import type { ScoreEvent } from './Score';

// All public times are milliseconds. Positive deviations mean late or too long.
export interface RhythmNote {
  startMs: number | null;
  heldMs: number | null;
  onsetMs: number | null;
  durationMs: number | null;
  onsetLimit: number;
  durationLimit: number;
}

export interface RhythmReport {
  guided: boolean;
  estimatedTempo: boolean;
  tempoRatio: number;
  matched: number;
  score: number | null;
  notes: RhythmNote[];
}

interface Attack {
  start: number;
  end: number;
  midi: number;
}

const RATE = 16000;
const HOP = 160;

function median(values: number[]): number {
  values.sort((a: number, b: number) => a - b);
  const i = Math.floor(values.length / 2);
  return (values[i] + values[Math.floor((values.length - 1) / 2)]) / 2;
}

// Split audible regions at renewed attacks (including repeated pitches), then look for
// legato transitions without a power dip. YIN frames use a 64 ms window and a 10 ms hop.
function attacks(samples: Float32Array, pitch: PitchFrame[]): Attack[] {
  const power = new Float32Array(Math.ceil(samples.length / HOP));
  for (let i = 0; i < samples.length; i++) {
    power[Math.floor(i / HOP)] += samples[i] * samples[i] / HOP;
  }
  const found: Attack[] = [];
  let cursor = 0;
  while (cursor < power.length) {
    if (power[cursor] < 0.000025) {
      cursor++;
      continue;
    }
    const start = cursor;
    let end = start + 1;
    while (++cursor < power.length && cursor < end + 3) {
      if (power[cursor] >= 0.000025) {
        end = cursor + 1;
      }
    }
    const edges: number[] = [start];
    for (let k = start + 7; k <= end - 6; k++) {
      const before = Math.max(power[k - 1], power[k - 2], power[k - 3], 0.000025);
      if (k - edges[edges.length - 1] >= 7 && power[k] > 2.5 * before && power[k] > 3 * power[k - 1] &&
        power[k + 1] > 2 * before && power[k + 2] > 2 * before) {
        edges.push(k);
      }
    }
    edges.push(end);
    for (let i = 1; i < edges.length; i++) {
      let from = edges[i - 1];
      const stop = edges[i];
      for (let k = from + 9; k < stop - 8; k++) {
        const a = pitch[k - 9]?.midi;
        const b = pitch[k - 7]?.midi;
        const c = pitch[k + 1]?.midi;
        const d = pitch[k + 3]?.midi;
        if (a != null && b != null && c != null && d != null && Math.abs(a - b) < 0.35 &&
          Math.abs(c - d) < 0.35 && Math.abs(c - b) >= 0.85) {
          // Vibrato can cross a semitone inside the short window but returns to the same center.
          const prior = pitch[Math.max(from, k - 12)]?.midi;
          const later = pitch[Math.min(stop - 6, k + 6)]?.midi;
          if (prior != null && later != null && (later - prior) * Math.sign(c - b) < 0.65) {
            continue;
          }
          // Locate the crossing between stable regions, rather than the start of the look-ahead window.
          let left = k - 7;
          let right = k + 1;
          while (left + 1 < right && Math.abs((pitch[left + 1].midi ?? Infinity) - b) < 0.4) {
            left++;
          }
          while (right - 1 > left && Math.abs((pitch[right - 1].midi ?? Infinity) - c) < 0.4) {
            right--;
          }
          const crossing = Math.round((left + right) / 2 + 3.2);
          appendAttack(found, pitch, from, crossing);
          from = crossing;
          k += 8;
        }
      }
      appendAttack(found, pitch, from, stop);
    }
  }
  return found;
}

function appendAttack(out: Attack[], pitch: PitchFrame[], start: number, end: number): void {
  const values: number[] = [];
  let first = -1;
  let last = -1;
  for (let i = start; i < end - 5 && i < pitch.length; i++) {
    const midi = pitch[i].midi;
    if (midi !== null) {
      if (first < 0) {
        first = i;
      }
      last = i;
      values.push(midi);
    }
  }
  if (values.length >= 3) {
    // Noise can keep the power gate open after a release. Bound large unvoiced margins
    // by the first/last confirmed 64 ms YIN windows, preserving small attack transients.
    const attack = first - start > 6 ? first : start;
    const release = end - (last + 6) > 6 ? last + 6 : end;
    out.push({ start: attack * 0.01, end: release * 0.01, midi: median(values) });
  }
}

// Sequence alignment permits both extra attacks and unsung notes. DTW helps identify
// the note, but never supplies the observed onset or the reference used for grading.
function match(ref: ScoreEvent[], warped: ScoreEvent[], observed: Attack[], guided: boolean): number[] {
  const width = observed.length + 1;
  const path = new Uint8Array((ref.length + 1) * width);
  let prev = new Float64Array(width);
  for (let j = 0; j < width; j++) {
    prev[j] = j;
  }
  for (let i = 1; i <= ref.length; i++) {
    const row = new Float64Array(width);
    row[0] = i;
    const note = ref[i - 1];
    const hint = warped[i - 1];
    const window = Math.max(0.16, Math.min(0.65, hint.end - hint.start));
    for (let j = 1; j < width; j++) {
      const actual = observed[j - 1];
      const dt = Math.abs(actual.start - hint.start);
      const timing = guided ? 0.65 * Math.abs(actual.start - note.start) + 0.35 * dt : dt;
      const pitchCost = Math.min(1.25, Math.abs(actual.midi - (note.midi ?? 0)) * 0.28);
      const pair = prev[j - 1] + timing / window + pitchCost;
      const omit = prev[j] + 1;
      const extra = row[j - 1] + 1;
      row[j] = Math.min(pair, omit, extra);
      path[i * width + j] = pair < Math.min(omit, extra) ? 1 : omit <= extra ? 2 : 3;
    }
    prev = row;
  }
  const links: number[] = new Array<number>(ref.length).fill(-1);
  let i = ref.length;
  let j = observed.length;
  while (i > 0 && j > 0) {
    const move = path[i * width + j];
    if (move === 1) {
      links[--i] = --j;
    } else if (move === 2) {
      i--;
    } else {
      j--;
    }
  }
  return links;
}

// Estimate one common speed, not a different local speed for each note.
function tempo(ref: ScoreEvent[], observed: Attack[], links: number[], anchor: number): number {
  const ratios: number[] = [];
  const start = observed[links[anchor]].start;
  for (let i = anchor + 1; i < links.length; i++) {
    if (links[i] >= 0) {
      const ratio = (observed[links[i]].start - start) / (ref[i].start - ref[anchor].start);
      if (ratio >= 0.55 && ratio <= 1.8) {
        ratios.push(ratio);
      }
    }
  }
  if (ratios.length === 0) {
    return 0;
  }
  if (ratios.length <= 2) {
    // Short phrases have too few onset intervals to isolate one displaced attack.
    // Also check the overall span and note lengths, without rescaling individual notes.
    let last = anchor;
    for (let i = anchor; i < links.length; i++) {
      if (links[i] >= 0) {
        last = i;
        const note = observed[links[i]];
        const length = (note.end - note.start) / (ref[i].end - ref[i].start);
        if (length >= 0.55 && length <= 1.8) {
          ratios.push(length);
        }
      }
    }
    const span = (observed[links[last]].end - start) / (ref[last].end - ref[anchor].start);
    if (span >= 0.55 && span <= 1.8) {
      ratios.push(span);
    }
  }
  return median(ratios);
}

function credit(delta: number, tolerance: number): number {
  return Math.max(0, Math.min(1, 1 - (Math.abs(delta) - tolerance) / (2 * tolerance)));
}

export function analyzeRhythm(samples: Float32Array, pitch: PitchFrame[], events: ScoreEvent[],
  timeline: ScoreEvent[], bpm: number, guided: boolean): RhythmReport {
  const ref = events.filter((event: ScoreEvent) => event.midi !== null);
  const warped = timeline.filter((event: ScoreEvent) => event.midi !== null);
  const observed = attacks(samples, pitch);
  const links = match(ref, warped, observed, guided);
  const first = links.findIndex((id: number) => id >= 0);
  const estimated = guided || first < 0 ? 0 : tempo(ref, observed, links, first);
  const ratio = estimated || 1;
  const anchor = guided || first < 0 ? 0 : observed[links[first]].start - ref[first].start * ratio;
  const onsetLimit = Math.round(Math.max(55, Math.min(140, 60000 / bpm * ratio * 0.14)));
  let matched = 0;
  let points = 0;
  const notes: RhythmNote[] = [];
  for (let i = 0; i < ref.length; i++) {
    const actual = observed[links[i]];
    const expected = ref[i];
    const length = (expected.end - expected.start) * ratio * 1000;
    const durationLimit = Math.round(Math.max(65, Math.min(200, length * 0.18)));
    const onset = actual && (guided || i !== first) ?
      Math.round(actual.start * 1000) - Math.round((anchor + expected.start * ratio) * 1000) : null;
    const held = actual ? Math.round((actual.end - actual.start) * 1000) : null;
    const duration = held === null ? null : held - Math.round(length);
    notes.push({ startMs: actual ? Math.round(actual.start * 1000) : null, heldMs: held,
      onsetMs: onset, durationMs: duration, onsetLimit: onsetLimit, durationLimit: durationLimit });
    if (duration !== null) {
      matched++;
      const sustain = credit(duration, durationLimit);
      points += onset === null ? sustain : 0.65 * credit(onset, onsetLimit) + 0.35 * sustain;
    }
  }
  return { guided: guided, estimatedTempo: estimated > 0, tempoRatio: ratio, matched: matched, notes: notes,
    score: matched === 0 ? null : Math.round(100 * points / ref.length) };
}
