import { decodeWav } from './AudioAnalysis';
import { renderScore } from './Score';
import type { ImportedScore, ScoreEvent } from './Score';

export function comparisonPcm(buffer: ArrayBuffer, wav: boolean, reference: ImportedScore, mode: number): ArrayBuffer {
  const voice = wav ? decodeWav(new Uint8Array(buffer)) : new Float32Array(buffer);
  const standard = new Int16Array(renderScore(reference), 44);
  const output = new Int16Array(Math.max(voice.length, standard.length));
  for (let i = 0; i < output.length; i++) {
    const vocal = (voice[i] ?? 0) * 32768;
    const tone = standard[i] ?? 0;
    const sample = mode === 1 ? vocal : mode === 2 ? tone : vocal * 0.74 + tone * 0.43;
    output[i] = Math.max(-32768, Math.min(32767, Math.round(sample)));
  }
  return output.buffer;
}

export function alignedReference(score: ImportedScore, start: number[], end: number[],
  leading: number, duration: number): ImportedScore {
  const events: ScoreEvent[] = [];
  for (const event of score.events) {
    if (event.midi === null) continue;
    const index = events.length;
    events.push({ midi: event.midi, start: start[index] + leading, end: end[index] + leading });
  }
  const length = Math.max(duration + leading, events[events.length - 1].end);
  return { title: score.title, duration: length, bpm: score.bpm, events: events };
}
