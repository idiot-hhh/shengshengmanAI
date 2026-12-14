import { groupKey, trendChange } from './PracticeHistory';
import type { PracticeEntry, PracticeSummary } from './PracticeHistory';
import type { ImportedScore, ScoreEvent } from './Score';
import { songScore, createDrill } from './FocusDrill';
import { SONGS, noteName } from './DemoSong';
import { practiceRange } from './Transposition';

export interface Evidence {
  attempts: number;
  occurrences: number;
  kind: string;
  midi: number;
  delta: number;
  comparable: number;
  pitchChange: number | null;
  rhythmChange: number | null;
}
export interface Lesson {
  key: string;
  title: string;
  instruction: string;
  score: ImportedScore;
}
export interface DailyPlan {
  day: string;
  inputs: string[];
  steps: Lesson[];
  evidence: Evidence;
  focus: number;
  ai: boolean;
}
export interface Guidance {
  warmup: string;
  focus: string;
  review: string;
  percent: number;
}
interface Issue {
  kind: string;
  midi: number;
  delta: number;
  index: number;
  entry: PracticeEntry;
  count: number;
  rank: number;
}

export function localDay(ms: number): string {
  const d = new Date(ms);
  return d.getFullYear() + '-' + (d.getMonth() + 1) + '-' + d.getDate();
}

function priority(entries: PracticeEntry[]): Issue | undefined {
  const issues = new Map<string, Issue>();
  entries.forEach((entry, position) => {
    const seen = new Set<string>();
    const add = (kind: string, index: number, delta: number, severity: number): void => {
      const midi = entry.notes[index].midi;
      const key = kind + ':' + Math.sign(delta) + ':' + (kind === 'pitch' || kind === 'missing' ? midi : 0);
      if (seen.has(key)) {
        return;
      }
      seen.add(key);
      let issue = issues.get(key);
      if (!issue) {
        issue = { kind: kind, midi: midi, delta: delta, index: index, entry: entry, count: 0, rank: 0 };
        issues.set(key, issue);
      }
      issue.count++;
      issue.rank += (1 + Math.min(4, severity) / 4) / (1 + position / 6);
    };
    const beat = 60000 / entry.summary.bpm;
    const events = (entry.score ?? entry.drill?.score)?.events.filter((e: ScoreEvent) => e.midi !== null);
    entry.notes.forEach((note, i) => {
      if (note.grade === 'Miss' || note.cents === null) {
        add('missing', i, 0, 1);
        return;
      }
      const cents = note.cents ?? 0;
      const early = note.onsetMs ?? 0;
      const length = note.durationMs ?? 0;
      const event = events?.[i];
      const timing = Math.max(55, Math.min(140, beat * 0.14));
      const hold = Math.max(65, Math.min(200, event ? (event.end - event.start) * 180 : beat * 0.18));
      if (Math.abs(cents) > 50) {
        add('pitch', i, cents, Math.abs(cents) / 50);
      }
      if (Math.abs(early) > Math.round(timing)) {
        add('rhythm', i, early, Math.abs(early) / timing);
      }
      if (Math.abs(length) > Math.round(hold)) {
        add('duration', i, length, Math.abs(length) / hold);
      }
    });
  });
  return Array.from(issues.values()).sort((a: Issue, b: Issue) => b.rank - a.rank)[0];
}

export function topic(e: Evidence): string {
  const name = noteName(e.midi);
  if (e.kind === 'pitch') {
    return name + (e.delta < 0 ? ' 偏低' : ' 偏高');
  }
  if (e.kind === 'rhythm') {
    return e.delta < 0 ? '起音抢拍' : '起音拖拍';
  }
  if (e.kind === 'duration') {
    return e.delta < 0 ? '时值偏短' : '时值偏长';
  }
  return e.kind === 'missing' ? name + ' 未稳定命中' : '连唱与音高转换';
}

function sourceScore(entry?: PracticeEntry): ImportedScore {
  if (!entry) {
    return practiceRange.prepare(songScore(SONGS[1])).score;
  }
  const score = entry.score ?? entry.drill?.score;
  if (score) {
    return score;
  }
  const events = entry.notes.map((note, i): ScoreEvent => {
    return { midi: note.midi, start: i * 0.75, end: (i + 1) * 0.75 };
  });
  return { title: entry.summary.title, bpm: 80, duration: events.length * 0.75, events: events };
}

function phrase(score: ImportedScore, index: number, percent: number): ImportedScore {
  const drill = createDrill(score, index + 1, null, '', 'context', percent);
  return drill?.score ?? score;
}

export function makeDailyPlan(id: string, day: string, input: PracticeEntry[]): DailyPlan {
  const entries = input.filter(e => !e.summary.imported && e.notes.length > 0)
    .sort((a, b) => b.summary.atMs - a.summary.atMs).slice(0, 30);
  // A drill is intentionally short or slow. Never promote it to tomorrow's full-speed song.
  const full = entries.filter(e => e.summary.kind !== '计划热身' && e.summary.kind !== '计划慢练');
  const issue = priority(full);
  const source = issue?.entry ?? full.find(e => e.summary.kind === '曲谱跟唱') ?? full[0];
  const score = sourceScore(source);
  const pitched = score.events.filter(e => e.midi !== null);
  const index = Math.min(issue?.index ?? 1, pitched.length - 1);
  const target = pitched[index]?.midi ?? 60;
  const key = source ? groupKey(source) : '';
  const peers = entries.filter(e => groupKey(e) === key).map(e => e.summary).reverse();
  const evidence: Evidence = { attempts: full.length, occurrences: issue?.count ?? 0, kind: issue?.kind ?? 'steady',
    midi: target, delta: issue?.delta ?? 0, comparable: peers.length,
    pitchChange: trendChange(peers, false), rhythmChange: trendChange(peers, true) };
  const gain = evidence.kind === 'pitch' ? evidence.pitchChange : evidence.rhythmChange;
  const percent = !issue || (gain ?? 0) >= 10 ? 90 : 75;
  const root = day + '/' + id + '/';
  const warm: ImportedScore = { title: '听音热身 · ' + noteName(target), bpm: 80, duration: 3,
    events: [{ midi: target, start: 0, end: 1.25 }, { midi: null, start: 1.25, end: 1.5 },
      { midi: target, start: 1.5, end: 3 }] };
  let tip = '先听清相邻音的距离，再连唱这一小节。';
  if (issue?.kind === 'rhythm') {
    tip = issue.delta < 0 ? '先拍手数拍，等判定线到达再换音。' : '提前一拍吸气，拍点到达就开口。';
  } else if (issue?.kind === 'duration') {
    tip = issue.delta < 0 ? '保持元音，数满音符的拍数再收声。' : '对准音符末端收声，留出下一拍。';
  } else if (issue?.kind === 'pitch') {
    tip = '听准 ' + noteName(target) + (issue.delta < 0 ? '，留意上行时别唱低。' : '，放松起音，避免唱高。');
  } else if (issue) {
    tip = '用“哒”把每个音唱清楚，重复音也要重新起音。';
  }
  const steps: Lesson[] = [
    { key: root + '0', title: '听音热身', instruction: '先听标准音，再轻声哼两次，中间留出换气。', score: warm },
    { key: root + '1', title: '片段慢练', instruction: tip, score: phrase(score, index, percent) },
    { key: root + '2', title: '原速复唱', instruction: '按原速完整唱一遍，复查第 ' + (index + 1) + ' 个音。', score: score }
  ];
  return { day: day, inputs: entries.map(e => e.summary.id), steps: steps, evidence: evidence, focus: index, ai: false };
}

export function withGuidance(plan: DailyPlan, guidance: Guidance): DailyPlan {
  const text = [guidance.warmup, guidance.focus, guidance.review];
  if ((guidance.percent !== 75 && guidance.percent !== 90) ||
    text.some(s => typeof s !== 'string' || !s.trim() || s.length > 100)) {
    throw new Error('教练返回的计划无效');
  }
  const steps = plan.steps.map((step, i): Lesson => {
    return { key: step.key, title: step.title, instruction: text[i].trim(), score: i === 1 ?
      phrase(plan.steps[2].score, plan.focus, guidance.percent) : step.score };
  });
  return { day: plan.day, inputs: plan.inputs, steps: steps, evidence: plan.evidence, focus: plan.focus, ai: true };
}

export function progressFor(plan: DailyPlan, records: PracticeSummary[]): boolean[] {
  return plan.steps.map(s => records.some(r => !r.imported && r.assignment === s.key &&
    localDay(r.atMs) === plan.day && r.pitch !== null && (r.coverage ?? 0) >= 60));
}

export interface Achievement {
  level: number;
  xp: number;
  badges: string[];
}

export function achievements(items: PracticeSummary[]): Achievement {
  const valid = items.filter(r => !r.imported);
  const days = new Set(valid.map(r => localDay(r.atMs)));
  const xp = valid.length * 10 + days.size * 20;
  const badges: string[] = [];
  if (valid.length) badges.push('初试啼声');
  if (days.size >= 3) badges.push('三日练习');
  if (valid.some(r => (r.game?.best ?? 0) >= 5)) badges.push('五连击');
  if (valid.some(r => (r.pitch ?? 0) >= 90 && (r.rhythm ?? 0) >= 90)) badges.push('双优演唱');
  if (valid.length >= 10) badges.push('练习十次');
  return { level: 1 + Math.floor(xp / 100), xp: xp, badges: badges };
}
