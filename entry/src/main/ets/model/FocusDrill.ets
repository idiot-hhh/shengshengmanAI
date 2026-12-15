import { ImportedScore, ScoreEvent } from './Score';
import { AnalysisResult } from './AudioAnalysis';
import { DemoSong, noteName, TargetNote } from './DemoSong';

export interface FocusDrill {
  score: ImportedScore;
  originalNumber: number;
  focus: number;
  before: number | null;
  timingKind?: string;
  beforeBeatMs?: number;
  source: string;
}

export function songScore(song: DemoSong): ImportedScore {
  const bpm = 100;
  let duration = 0;
  const events = song.notes.map((note: TargetNote): ScoreEvent => {
    const start = duration;
    duration += note.beats * 60 / bpm;
    return { midi: note.midi, start: start, end: duration };
  });
  return { title: song.title, bpm: bpm, duration: duration, events: events };
}

// Analysis numbers count sung notes only. Keep the intervening rests from the original score.
export function createDrill(score: ImportedScore, number: number, before: number | null,
  source: string, scope: string, percent: number): FocusDrill | undefined {
  const indices: number[] = [];
  score.events.forEach((event: ScoreEvent, index: number) => {
    if (event.midi !== null) {
      indices.push(index);
    }
  });
  if (!Number.isInteger(number) || number < 1 || number > indices.length) {
    return undefined;
  }
  const index = number - 1;
  const radius = scope === 'single' ? 0 : 1;
  const first = Math.max(0, index - radius);
  const last = Math.min(indices.length - 1, index + radius);
  const start = score.events[indices[first]].start;
  const span = score.events[indices[last]].end - start;
  // Never truncate the target or its neighbours when slowing a long phrase.
  const bpm = Math.min(score.bpm, Math.max(20, Math.ceil(score.bpm * span / 30),
    Math.round(score.bpm * percent / 100)));
  const stretch = score.bpm / bpm;
  const events = score.events.slice(indices[first], indices[last] + 1).map((event: ScoreEvent): ScoreEvent => {
    return { midi: event.midi, start: (event.start - start) * stretch, end: (event.end - start) * stretch };
  });
  const name = noteName(score.events[indices[index]].midi ?? 60);
  const phrase: ImportedScore = { title: '原谱第 ' + number + ' 音 · ' + name, bpm: bpm,
    duration: events[events.length - 1].end, events: events };
  return { score: phrase, originalNumber: number, focus: index - first, before: before, source: source };
}

export function compareFocus(drill: FocusDrill, result: AnalysisResult, source: string): string {
  if (drill.timingKind && !result.rhythm) {
    return '暂无有效节奏数据，无法比较本次节奏偏差。';
  }
  if (drill.timingKind && result.rhythm) {
    const timing = result.rhythm.notes[drill.focus];
    const onset = drill.timingKind === 'rhythm';
    const value = onset ? timing?.onsetMs : timing?.durationMs;
    if (value === undefined || value === null) {
      return '这次无法判断目标音的节奏。请跟着节拍再唱一遍。';
    }
    const limit = onset ? timing.onsetLimit : timing.durationLimit;
    const label = onset ? '起音' : '时值';
    const now = '本次' + label + '偏差 ' + (value > 0 ? '+' : '') + value + ' 毫秒。';
    const next = Math.abs(value) <= limit ? '已在节奏容差内，回到原曲连唱。' : '先数拍，再练一次。';
    if (source !== drill.source || !drill.beforeBeatMs || drill.before === null) {
      return now + next;
    }
    const beat = 60000 / drill.score.bpm * result.rhythm.tempoRatio;
    const change = Math.abs(drill.before) / drill.beforeBeatMs - Math.abs(value) / beat;
    const delta = Math.abs(change) < 0.005 ? '按拍数比较，偏差相同。' :
      '偏差' + (change > 0 ? '缩小 ' : '增大 ') + Math.abs(change).toFixed(2) + ' 拍。';
    return now + delta + next;
  }
  const after = result.notes[drill.focus]?.cents;
  if (after === undefined || after === null) {
    return '本次未检测到目标音。请先试听，再对准麦克风唱完整。';
  }
  const now = '本次偏差 ' + (after > 0 ? '+' : '') + after + ' 音分。';
  const next = Math.abs(after) <= 50 ? '已在 ±50 音分内，回到原曲连唱。' : '先听准目标音，再练一次。';
  if (source !== drill.source) {
    return now + '两次音频来源不同，分别展示。' + next;
  }
  if (drill.before === null) {
    return '上次未检测到目标音。' + now + next;
  }
  const change = Math.abs(drill.before) - Math.abs(after);
  const delta = change === 0 ? '绝对偏差相同。' :
    '绝对偏差' + (change > 0 ? '缩小 ' : '增大 ') + Math.abs(change) + ' 音分。';
  return now + delta + next;
}
