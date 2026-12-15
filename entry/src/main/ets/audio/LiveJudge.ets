import { ReferenceNote } from './PitchGameScore';

export interface GameStats {
  points: number;
  combo: number;
  best: number;
  count: number;
  grade: string;
}

export interface GameMark {
  midi: number;
  grade: string;
  coverage: number;
  endMs: number;
}

const MIN_COVERAGE = 0.6;
export const MATCH_CENTS = 25;
const LIMITS = [MATCH_CENTS, 50, 100];
const GRADES = ['Perfect', 'Great', 'Good', 'Miss'];
const POINTS = [100, 80, 50, 0];

// Each frame represents up to one hop. A callback gap never earns sustained voice credit.
export class LiveJudge {
  private marks: GameMark[] = [];
  private notes: ReferenceNote[];
  private voicedMs: number = 0;
  private weightedError: number = 0;
  private lastMs: number = -1;
  private stats: GameStats = { points: 0, combo: 0, best: 0, count: 0, grade: '—' };

  constructor(notes: ReferenceNote[]) {
    this.notes = notes;
  }

  history(): GameMark[] {
    return this.marks.slice();
  }

  add(timeMs: number, midi: number): GameStats {
    if (!Number.isFinite(timeMs) || timeMs <= this.lastMs) {
      return this.stats;
    }
    this.advance(timeMs);
    const note = this.notes[this.stats.count];
    const previous = this.lastMs;
    this.lastMs = timeMs;
    if (!note || timeMs < note.startMs || !Number.isFinite(midi) || midi <= 0) {
      return this.stats;
    }
    const end = Math.min(timeMs + 16, note.endMs);
    const start = Math.max(note.startMs, timeMs - 24, previous < note.startMs ? timeMs - 16 : previous + 16);
    const weight = end - start;
    this.voicedMs += weight;
    this.weightedError += weight * Math.abs(midi - note.midiPitch) * 100;
    return this.stats;
  }

  advance(timeMs: number): GameStats {
    while (this.stats.count < this.notes.length && this.notes[this.stats.count].endMs <= timeMs) {
      const note = this.notes[this.stats.count];
      const coverage = Math.min(1, this.voicedMs / (note.endMs - note.startMs));
      const error = this.voicedMs > 0 ? this.weightedError / this.voicedMs : Infinity;
      let level = 3;
      if (coverage >= MIN_COVERAGE) {
        level = LIMITS.findIndex((limit: number) => error <= limit);
        if (level < 0) {
          level = 3;
        }
      }
      const combo = level === 3 ? 0 : this.stats.combo + 1;
      this.marks.push({ midi: note.midiPitch, grade: GRADES[level], coverage: coverage, endMs: note.endMs });
      this.stats = { points: this.stats.points + Math.round(POINTS[level] * coverage),
        combo: combo, best: Math.max(combo, this.stats.best), count: this.stats.count + 1, grade: GRADES[level] };
      this.voicedMs = 0;
      this.weightedError = 0;
    }
    return this.stats;
  }
}
