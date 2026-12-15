import { ImportedScore, ScoreEvent } from './Score';
import type { PitchRange } from './VocalRange';

export interface TranspositionPlan {
  score: ImportedScore;
  semitones: number;
  outsideNotes: number;
  outsideSeconds: number;
}

function validNote(midi: number): boolean {
  return Number.isInteger(midi) && midi >= 0 && midi <= 127;
}

// Copy the events. Never change an imported score in place.
export function transposeScore(score: ImportedScore, semitones: number): ImportedScore {
  if (!Number.isInteger(semitones) || Math.abs(semitones) > 127) {
    throw new Error('移调量必须是有效的整数半音数。');
  }
  const events = score.events.map((event: ScoreEvent): ScoreEvent => {
    const pitch = event.midi === null ? null : event.midi + semitones;
    if ((event.midi !== null && !validNote(event.midi)) || (pitch !== null && !validNote(pitch))) {
      throw new Error('曲谱音高超出了 MIDI 范围。');
    }
    return { midi: pitch, start: event.start, end: event.end };
  });
  return { title: score.title, bpm: score.bpm, duration: score.duration, events: events };
}

export function planTransposition(source: ImportedScore, range?: PitchRange): TranspositionPlan {
  if (!range) {
    return { score: source, semitones: 0, outsideNotes: 0, outsideSeconds: 0 };
  }
  if (!validNote(range.lowMidi) || !validNote(range.highMidi) || range.lowMidi > range.highMidi) {
    throw new Error('音域上下限无效。');
  }
  let low = 128;
  let high = -1;
  for (const event of source.events) {
    if (event.midi !== null) {
      if (!validNote(event.midi) || !Number.isFinite(event.end - event.start) || event.end <= event.start) {
        throw new Error('曲谱音高或时长无效。');
      }
      low = Math.min(low, event.midi);
      high = Math.max(high, event.midi);
    }
  }
  const minimum = range.lowMidi - low;
  const maximum = range.highMidi - high;
  // Closest key that includes the complete melody, including zero for an empty score.
  if (minimum <= maximum) {
    const shift = Math.max(minimum, Math.min(0, maximum));
    return { score: transposeScore(source, shift), semitones: shift, outsideNotes: 0, outsideSeconds: 0 };
  }

  // Wider than the measured range. Evaluate legal whole-song shifts between the two extremes.
  let bestCost = Number.POSITIVE_INFINITY;
  let bestShift = 0;
  let outsideNotes = 0;
  let outsideSeconds = 0;
  const first = Math.max(0 - low, maximum);
  const last = Math.min(127 - high, minimum);
  for (let shift = first; shift <= last; shift++) {
    let cost = 0;
    let count = 0;
    let seconds = 0;
    for (const event of source.events) {
      if (event.midi === null) {
        continue;
      }
      const pitch = event.midi + shift;
      const distance = Math.max(0, range.lowMidi - pitch, pitch - range.highMidi);
      if (distance > 0) {
        const duration = event.end - event.start;
        cost += duration * distance * distance;
        count++;
        seconds += duration;
      }
    }
    if (cost < bestCost - 1e-8 || (Math.abs(cost - bestCost) <= 1e-8 && Math.abs(shift) < Math.abs(bestShift))) {
      bestCost = cost;
      bestShift = shift;
      outsideNotes = count;
      outsideSeconds = seconds;
    }
  }
  return { score: transposeScore(source, bestShift), semitones: bestShift,
    outsideNotes: outsideNotes, outsideSeconds: outsideSeconds };
}

class PracticeRange {
  private range?: PitchRange;

  update(measured?: PitchRange): void {
    if (measured) {
      this.range = { lowMidi: measured.lowMidi, highMidi: measured.highMidi };
    }
  }

  measured(): PitchRange | undefined {
    return this.range ? { lowMidi: this.range.lowMidi, highMidi: this.range.highMidi } : undefined;
  }

  clear(): void {
    this.range = undefined;
  }

  prepare(original: ImportedScore): TranspositionPlan {
    return planTransposition(original, this.range);
  }
}

// Process-local only. No microphone data or profile is written to disk.
export const practiceRange = new PracticeRange();
