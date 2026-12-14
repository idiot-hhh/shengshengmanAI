import type { AnalysisResult } from './AudioAnalysis';
import type { ImportedScore, ScoreEvent } from './Score';
import type { FocusDrill } from './FocusDrill';
import type { GameMark, GameStats } from '../audio/LiveJudge';
import type { PitchResult } from '../audio/PitchResult';
import type { CoachFeedback } from '../audio/CoachFeedback';
import type { MeasuredRange } from './VocalRange';

export interface PracticeSummary {
  assignment?: string;
  id: string;
  atMs: number;
  title: string;
  kind: string;
  imported: boolean;
  durationMs: number;
  bpm: number;
  pitch: number | null;
  rhythm: number | null;
  hitRate?: number | null;
  coverage?: number;
  issue?: string;
  noteIndex?: number;
  delta?: number;
  game?: GameStats;
  range?: MeasuredRange;
}

export interface ArchivedNote {
  midi: number;
  cents?: number | null;
  onsetMs?: number | null;
  durationMs?: number | null;
  grade?: string;
}

export interface PracticeEntry {
  summary: PracticeSummary;
  notes: ArchivedNote[];
  observation: string;
  exercise: string;
  comparison?: string;
  score?: ImportedScore;
  drill?: FocusDrill;
}

function addFinding(summary: PracticeSummary, coach: CoachFeedback): void {
  if (coach.finding) {
    summary.issue = coach.finding.kind;
    summary.noteIndex = coach.finding.noteIndex;
    summary.delta = coach.finding.delta;
  }
}

// Only whitelist the two recording paths. Bundled and on-demand synthesized tests never enter history.
export function songEntry(id: string, atMs: number, source: string, score: ImportedScore,
  result: AnalysisResult, coach: CoachFeedback, game?: GameStats, drill?: FocusDrill,
  comparison: string = ''): PracticeEntry | undefined {
  if ((source !== '麦克风跟唱' && source !== '导入的录音') || result.score === null || !result.notes.length) {
    return undefined;
  }
  const summary: PracticeSummary = {
    id: id, atMs: atMs, title: score.title.slice(0, 120), kind: drill ? '专项慢练' : '曲谱跟唱',
    imported: source === '导入的录音', bpm: score.bpm, durationMs: Math.round(result.audioDuration * 1000),
    pitch: result.score, rhythm: result.rhythm?.score ?? null, hitRate: result.hitRate,
    coverage: result.coverage, game: game
  };
  addFinding(summary, coach);
  const notes: ArchivedNote[] = [];
  result.notes.forEach((note, i) => {
    const timing = result.rhythm?.notes[i];
    notes.push({ midi: note.midi, cents: note.cents, onsetMs: timing?.onsetMs, durationMs: timing?.durationMs });
  });
  return { summary: summary, notes: notes, observation: coach.observation, exercise: coach.exercise,
    score: drill ? undefined : score, drill: drill, comparison: comparison };
}

export function scaleEntry(takeId: number, result: PitchResult, coach: CoachFeedback): PracticeEntry | undefined {
  const notes: ArchivedNote[] = [];
  let voiced = 0;
  let hits = 0;
  for (const note of result.notes) {
    if (note.cents !== undefined && Number.isFinite(note.cents)) {
      voiced++;
      if (Math.abs(note.cents) <= 50) {
        hits++;
      }
    }
    notes.push({ midi: note.midi, cents: note.cents === undefined ? null : Math.round(note.cents),
      onsetMs: note.actual === undefined ? null : Math.round((note.actual - note.expected) * 1000) });
  }
  if (!voiced) {
    return undefined;
  }
  const summary: PracticeSummary = {
    id: 'scale-' + takeId, atMs: takeId > 0 ? takeId : Date.now(), title: 'C 大调音阶', kind: '音阶录音',
    imported: false, durationMs: Math.round(result.duration * 1000), bpm: 80, pitch: null, rhythm: null,
    hitRate: Math.round(hits * 100 / notes.length), coverage: Math.round(voiced * 100 / notes.length)
  };
  addFinding(summary, coach);
  return { summary: summary, notes: notes, observation: coach.observation, exercise: coach.exercise };
}

export function gameEntry(id: string, atMs: number, game: GameStats, marks: GameMark[],
  range?: MeasuredRange, durationMs?: number): PracticeEntry | undefined {
  if (game.count !== marks.length || !marks.some((mark: GameMark) => mark.coverage >= 0.6)) {
    return undefined;
  }
  const summary: PracticeSummary = {
    id: id, atMs: atMs, title: 'C 大调上下行', kind: '音阶跟唱', imported: false,
    durationMs: Math.round(durationMs ?? marks[marks.length - 1].endMs), bpm: 80,
    pitch: null, rhythm: null, game: game, range: range
  };
  const notes: ArchivedNote[] = marks.map((mark: GameMark): ArchivedNote => {
    return { midi: mark.midi, grade: mark.grade };
  });
  return { summary: summary, notes: notes, observation: range ? '上下行唱稳了 ' + range.matchedPairs + ' 组音。' :
    '稳定音不足，本轮未更新音域。', exercise: '' };
}

// An exact grouping key keeps different keys, tempos, rests and drill targets out of the same trend.
export function groupKey(entry: PracticeEntry): string {
  const item = entry.summary;
  const score = entry.score ?? entry.drill?.score;
  const events = score?.events.map((event: ScoreEvent) =>
    event.midi + ':' + Math.round(event.start * 1000) + ':' + Math.round(event.end * 1000)).join(',') ?? '';
  return JSON.stringify([item.kind, item.title, item.bpm.toString(), events,
    entry.drill?.focus.toString() ?? '', entry.drill?.timingKind ?? '']);
}

export function primaryValue(item: PracticeSummary): number | null {
  if (item.pitch !== null) {
    return item.pitch;
  }
  if (item.game && item.game.count > 0) {
    return Math.round(item.game.points / item.game.count);
  }
  return item.hitRate ?? null;
}

export function primaryLabel(item: PracticeSummary): string {
  return item.pitch !== null ? '音准分' : item.game ? '游戏得分率' : '音准命中率';
}

export function trendChange(items: PracticeSummary[], rhythm: boolean): number | null {
  if (items.length < 2) {
    return null;
  }
  const first = items[0];
  const last = items[items.length - 1];
  const a = rhythm ? first.rhythm : primaryValue(first);
  const b = rhythm ? last.rhythm : primaryValue(last);
  return a === null || b === null ? null : b - a;
}
