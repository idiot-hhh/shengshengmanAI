import { ImportedScore, ScoreEvent } from '../model/Score';
import { noteName } from '../model/DemoSong';
const BEAT_MS = 750;

export interface ReferenceNote {
  id: string;
  startMs: number;
  endMs: number;
  midiPitch: number;
  lyric?: string;
}

export interface PitchGamePoint {
  timeMs: number;
  midiPitch: number;
}

export interface PitchGameFrame {
  timeMs: number;
  targetMidi: number;
  currentLyric: string;
  nextLyric: string;
}

const PITCHES = [60, 62, 64, 65, 67, 69, 71, 72, 72, 71, 69, 67, 65, 64, 62, 60];
const SYLLABLES = ['Do', 'Re', 'Mi', 'Fa', 'Sol', 'La', 'Si', 'Do',
  'Do', 'Si', 'La', 'Sol', 'Fa', 'Mi', 'Re', 'Do'];

export const SCALE_DURATION_MS = PITCHES.length * BEAT_MS;

export function createScaleNotes(): ReferenceNote[] {
  return PITCHES.map((midiPitch: number, index: number): ReferenceNote => ({
    id: 'scale-' + index,
    startMs: index * BEAT_MS,
    endMs: (index + 1) * BEAT_MS - (index % 4 === 3 ? 160 : 55),
    midiPitch: midiPitch,
    lyric: SYLLABLES[index]
  }));
}

export function scoreNotes(score: ImportedScore): ReferenceNote[] {
  const notes: ReferenceNote[] = [];
  score.events.forEach((event: ScoreEvent, index: number) => {
    if (event.midi !== null) {
      notes.push({ id: 'note-' + index, startMs: event.start * 1000, endMs: event.end * 1000,
        midiPitch: event.midi, lyric: noteName(event.midi) });
    }
  });
  return notes;
}

export function scaleTargetAt(timeMs: number, notes: ReferenceNote[]): number {
  const note = notes.find((n: ReferenceNote) => timeMs >= n.startMs && timeMs < n.endMs);
  return note?.midiPitch ?? 0;
}

export function scaleFrame(timeMs: number, notes: ReferenceNote[]): PitchGameFrame {
  const current = notes.find((n: ReferenceNote) => timeMs >= n.startMs && timeMs < n.endMs);
  const next = notes.find((n: ReferenceNote) => n.startMs > timeMs);
  return { timeMs: timeMs, targetMidi: current?.midiPitch ?? 0,
    currentLyric: current?.lyric ?? '休止', nextLyric: next?.lyric ?? '' };
}
