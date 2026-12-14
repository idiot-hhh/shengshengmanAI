import { fileIo } from '@kit.CoreFileKit';
import { analyzeAudio } from 'libpitchanalysis.so';

export interface PitchPoint {
  time: number;
  hz: number;
}

export interface ScaleNote {
  midi: number;
  expected: number;
  actual?: number;
  hz?: number;
  cents?: number;
}

export interface PitchResult {
  duration: number;
  guided: boolean;
  points: PitchPoint[];
  onsets: number[];
  notes: ScaleNote[];
  unmatchedOnsets: number;
}

export function noteName(midi: number): string {
  const names = ['C', 'C♯', 'D', 'D♯', 'E', 'F', 'F♯', 'G', 'G♯', 'A', 'A♯', 'B'];
  return names[Math.round(midi) % 12] + (Math.floor(Math.round(midi) / 12) - 1);
}

export async function readPitch(path: string, firstBeat?: number): Promise<PitchResult> {
  const file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
  try {
    const size = (await fileIo.stat(file.fd)).size;
    if (size <= 0) {
      throw new Error('音频文件为空。');
    }
    const result = firstBeat === undefined ? await analyzeAudio(file.fd, size) :
      await analyzeAudio(file.fd, size, firstBeat);
    return JSON.parse(result) as PitchResult;
  } finally {
    await fileIo.close(file);
  }
}
