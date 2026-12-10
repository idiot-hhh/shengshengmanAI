export interface TargetNote {
  midi: number;
  beats: number;
}

export const BEAT_SECONDS: number = 0.32;

export interface DemoSong {
  id: string;
  title: string;
  focus: string;
  notes: TargetNote[];
}

export const SONGS: DemoSong[] = [
  {
    id: 'twinkle',
    title: '小星星',
    focus: '适合练习音高转换',
    notes: [
      { midi: 60, beats: 1 }, { midi: 60, beats: 1 }, { midi: 67, beats: 1 },
      { midi: 67, beats: 1 }, { midi: 69, beats: 1 }, { midi: 69, beats: 1 },
      { midi: 67, beats: 2 }
    ]
  },
  {
    id: 'brother',
    title: '两只老虎',
    focus: '适合练习短句节奏',
    notes: [
      { midi: 60, beats: 1 }, { midi: 62, beats: 1 }, { midi: 64, beats: 1 },
      { midi: 60, beats: 1 }, { midi: 60, beats: 1 }, { midi: 62, beats: 1 },
      { midi: 64, beats: 1 }, { midi: 60, beats: 1 }
    ]
  }
];

export function sampleFile(song: DemoSong, flatEnding: boolean): string {
  return song.id + (flatEnding ? '-flat.wav' : '-in-tune.wav');
}

export function noteName(midi: number): string {
  const names: string[] = ['C', 'C♯', 'D', 'D♯', 'E', 'F', 'F♯', 'G', 'G♯', 'A', 'A♯', 'B'];
  return names[midi % 12] + (Math.floor(midi / 12) - 1);
}
