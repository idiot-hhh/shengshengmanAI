import { createScaleNotes } from '../audio/PitchGameScore';

export interface PitchRange {
  lowMidi: number;
  highMidi: number;
}

export interface MeasuredRange extends PitchRange {
  matchedPairs: number;
}

interface Observation {
  time: number;
  pitch: number;
  segment: number;
}

function median(values: number[]): number {
  const ordered = values.slice().sort((a: number, b: number) => a - b);
  const middle = Math.floor(ordered.length / 2);
  return (ordered[middle] + ordered[Math.floor((ordered.length - 1) / 2)]) / 2;
}

// One 750 ms slot. Reject brief transitions, disconnected fragments and octave spikes.
function stablePitch(frames: Observation[]): number {
  if (frames.length < 8) {
    return 0;
  }
  const center = median(frames.map((frame: Observation) => frame.pitch));
  const stable = frames.filter((frame: Observation) => Math.abs(frame.pitch - center) <= 0.55);
  if (stable.length < 8 || stable.length < frames.length * 0.7) {
    return 0;
  }
  let first = 0;
  for (let i = 1; i < stable.length; i++) {
    if (stable[i].segment !== stable[i - 1].segment || stable[i].time - stable[i - 1].time > 80) {
      first = i;
    }
    if (i - first >= 7 && stable[i].time - stable[first].time >= 240) {
      return median(stable.map((frame: Observation) => frame.pitch));
    }
  }
  return 0;
}

// Only the fixed up/down exercise is a probe. Never use a song's targets as observations.
export class ScaleRangeAssessment {
  private notes = createScaleNotes();
  private slots: Observation[][] = [];
  private lastMs: number = -1;
  private segment: number = 0;

  constructor() {
    for (let i = 0; i < this.notes.length; i++) {
      this.slots.push([]);
    }
  }

  resume(): void {
    this.segment++;
  }

  add(timeMs: number, midi: number, confidence: number, voiced: boolean): void {
    if (!Number.isFinite(timeMs) || timeMs <= this.lastMs || timeMs < 0 ||
      timeMs >= this.notes[this.notes.length - 1].endMs) {
      return;
    }
    this.lastMs = timeMs;
    if (!voiced || !Number.isFinite(confidence) || confidence < 0.85 || confidence > 1 ||
      !Number.isFinite(midi) || midi < 37.5 || midi >= 83.5) {
      return;
    }
    for (let i = 0; i < this.notes.length; i++) {
      const note = this.notes[i];
      if (timeMs >= note.startMs + 60 && timeMs < note.endMs - 30) {
        const slot = this.slots[i];
        if (!slot.length || timeMs - slot[slot.length - 1].time >= 15) {
          slot.push({ time: timeMs, pitch: midi, segment: this.segment });
        }
        return;
      }
    }
  }

  result(): MeasuredRange | undefined {
    const pitches: number[] = [];
    const offsets: number[] = [];
    for (let i = 0; i < this.slots.length / 2; i++) {
      const ascending = stablePitch(this.slots[i]);
      const descending = stablePitch(this.slots[this.slots.length - i - 1]);
      if (ascending > 0 && descending > 0 && Math.abs(ascending - descending) <= 0.65) {
        const pitch = (ascending + descending) / 2;
        pitches.push(pitch);
        offsets.push(pitch - this.notes[i].midiPitch);
      }
    }
    if (offsets.length < 4) {
      return undefined;
    }
    // A different starting key is valid. An isolated octave error is not.
    const shift = median(offsets);
    const verified: number[] = [];
    for (let i = 0; i < pitches.length; i++) {
      const rounded = Math.round(pitches[i]);
      if (Math.abs(offsets[i] - shift) <= 1 && !verified.includes(rounded)) {
        verified.push(rounded);
      }
    }
    verified.sort((a: number, b: number) => a - b);
    if (verified.length < 4 || verified[verified.length - 1] - verified[0] < 5) {
      return undefined;
    }
    return { lowMidi: verified[0], highMidi: verified[verified.length - 1], matchedPairs: verified.length };
  }
}
