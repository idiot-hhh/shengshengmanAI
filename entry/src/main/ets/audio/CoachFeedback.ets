import { AnalysisResult } from '../model/AudioAnalysis';
import { noteName } from '../model/DemoSong';
import { http } from '@kit.NetworkKit';
import { PitchResult } from './PitchResult';
import type { Evidence, Guidance } from '../model/DailyPlan';

// The emulator routes this address to the development computer.
const COACH_URL = 'http://10.0.2.2:8787/api/coach';

export async function dailyCoach(evidence: Evidence): Promise<Guidance> {
  const request = http.createHttp();
  try {
    const result = await request.request(COACH_URL + '/daily', {
      method: http.RequestMethod.POST, header: { 'Content-Type': 'application/json' },
      extraData: JSON.stringify(evidence), usingCache: false, expectDataType: http.HttpDataType.STRING,
      connectTimeout: 3000, readTimeout: 15000
    });
    if (result.responseCode !== 200 || typeof result.result !== 'string') {
      throw new Error('教练未就绪');
    }
    return JSON.parse(result.result) as Guidance;
  } finally {
    request.destroy();
  }
}

interface CoachFinding {
  kind: string;
  noteIndex: number;
  delta: number;
  guided: boolean;
  bpm: number;
  target?: string;
}

export interface CoachFeedback {
  observation: string;
  exercise: string;
  finding?: CoachFinding;
}

export interface CoachResponse {
  exercise?: string;
  code?: string;
  scope?: string;
  percent?: number;
}

export function buildCoachFeedback(result: PitchResult): CoachFeedback {
  const matched = result.notes.filter(note => note.actual !== undefined && note.cents !== undefined);
  if (matched.length < 3) {
    return {
      observation: matched.length === 0 ? '还没有匹配到可点评的音符。' : '匹配到的音符太少。',
      exercise: '先听一遍示范，再跟着屏幕拍点完整录一遍音阶。'
    };
  }

  let priority = 1;
  let previousOffset = 0;
  let firstMissing = 0;
  let finding: CoachFinding = { kind: 'steady', noteIndex: 0, delta: 0, guided: result.guided, bpm: 80 };
  result.notes.forEach((note, index) => {
    if (note.actual === undefined || note.cents === undefined) {
      if (firstMissing === 0) {
        firstMissing = index + 1;
      }
      return;
    }
    const cents = Math.round(note.cents);
    const offset = Math.round((note.actual - note.expected) * 1000);
    const pitchPriority = Math.abs(cents) / 50;
    // Rank where a timing shift begins so a sustained delay does not blame the last note.
    const rhythmPriority = Math.min(Math.abs(offset), Math.abs(offset - previousOffset)) / 150;
    if (pitchPriority > priority) {
      priority = pitchPriority;
      finding = { kind: 'pitch', noteIndex: index + 1, delta: cents, guided: result.guided, bpm: 80 };
    }
    if (rhythmPriority > priority) {
      priority = rhythmPriority;
      finding = { kind: 'rhythm', noteIndex: index + 1, delta: offset, guided: result.guided, bpm: 80 };
    }
    previousOffset = offset;
  });

  const note = `第 ${finding.noteIndex} 个音`;
  if (finding.kind === 'pitch') {
    const direction = finding.delta > 0 ? '偏高' : '偏低';
    return {
      observation: `${note}${direction}约 ${Math.abs(finding.delta)} 音分。`,
      exercise: `听一遍示范，单独跟唱${note}三次，再把它和前后音连起来唱。`,
      finding: finding
    };
  }
  if (finding.kind === 'rhythm') {
    const direction = finding.delta > 0 ? '晚进' : '早进';
    const cue = result.guided ? '看屏幕拍点' : '跟着示范的节拍';
    return {
      observation: `${note}${direction}约 ${Math.abs(finding.delta)} 毫秒。`,
      exercise: `先${cue}拍手数拍，再在对应的拍点只唱${note}，连续练三次。`,
      finding: finding
    };
  }
  if (firstMissing > 0) {
    finding.kind = 'missing';
    finding.noteIndex = firstMissing;
    return {
      observation: `第 ${firstMissing} 个音没有匹配到。`,
      exercise: '先跟示范慢唱这一音和相邻的音，再按原速度唱完整音阶。',
      finding: finding
    };
  }
  return {
    observation: '已匹配的音符没有明显的音高或节奏偏差。',
    exercise: '按同样的拍点再唱一遍，每个音保持均匀的音量。',
    finding: finding
  };
}

export async function requestCoachPlan(finding: CoachFinding): Promise<CoachResponse> {
  const request = http.createHttp();
  try {
    const response = await request.request(COACH_URL, {
      method: http.RequestMethod.POST,
      header: { 'Content-Type': 'application/json' },
      extraData: JSON.stringify(finding),
      expectDataType: http.HttpDataType.STRING,
      usingCache: false,
      connectTimeout: 3000,
      readTimeout: 15000
    });
    const body = typeof response.result === 'string' ? JSON.parse(response.result) as CoachResponse : undefined;
    if (response.responseCode === 503 && body?.code === 'NOT_CONFIGURED') {
      throw new Error('DeepSeek 密钥尚未配置，可先使用本地建议。');
    }
    if (response.responseCode !== 200 || !body?.exercise?.trim() || body.exercise.length > 120) {
      throw new Error('AI 暂时没有返回练习建议，可先使用本地建议。');
    }
    return body;
  } finally {
    request.destroy();
  }
}

function timingFeedback(result: AnalysisResult, bpm: number): CoachFeedback | undefined {
  const rhythm = result.rhythm;
  if (!rhythm) {
    return undefined;
  }
  let priority = 1;
  let index = -1;
  let delta = 0;
  let kind = '';
  for (let i = 0; i < rhythm.notes.length; i++) {
    const timing = rhythm.notes[i];
    const start = timing.onsetMs ?? 0;
    const length = timing.durationMs ?? 0;
    const startPriority = Math.abs(start) / timing.onsetLimit;
    const lengthPriority = Math.abs(length) / timing.durationLimit;
    if (startPriority > priority) {
      priority = startPriority;
      kind = 'rhythm';
      delta = start;
      index = i;
    }
    if (lengthPriority > priority) {
      priority = lengthPriority;
      kind = 'duration';
      delta = length;
      index = i;
    }
  }
  if (index < 0) {
    return undefined;
  }
  const attack = kind === 'rhythm';
  const label = attack ? (delta < 0 ? '抢拍' : '拖拍') : (delta < 0 ? '唱短了' : '唱长了');
  const onsetTip = delta < 0 ? '先拍手数两遍，等拍点到达再开口，别提前换音。' :
    '提前一拍吸气，跟着拍点起音，把这个音和前一拍连练三次。';
  const holdTip = delta < 0 ? '用“呜”平稳延长这个音，数满拍数后再收声。' :
    '边打拍子边唱，在音符结束处收声，给下一拍留出空间。';
  return { observation: '第 ' + (index + 1) + ' 个音' + label + '约 ' + Math.abs(delta) + ' 毫秒。',
    exercise: attack ? onsetTip : holdTip,
    finding: { kind: kind, noteIndex: index + 1, delta: delta, guided: rhythm.guided, bpm: bpm,
      target: noteName(result.notes[index].midi) } };
}

export function scoreFeedback(result: AnalysisResult, bpm: number): CoachFeedback {
  let worst = 0;
  let index = 0;
  let missing = 0;
  result.notes.forEach((note, i) => {
    if (note.cents === null) {
      if (!missing) {
        missing = i + 1;
      }
    } else if (Math.abs(note.cents) > Math.abs(worst)) {
      worst = note.cents;
      index = i + 1;
    }
  });
  if (result.score === null) {
    return { observation: '没有检测到稳定音高。', exercise: '靠近麦克风，先用一个长音试唱。' };
  }
  if (Math.abs(worst) > 50) {
    return { observation: '第 ' + index + ' 个音' + (worst > 0 ? '偏高' : '偏低') + Math.abs(worst) + ' 音分。',
      exercise: '听标准音，单独唱准这个音，再加上前后两个音。',
      finding: { kind: 'pitch', noteIndex: index, delta: worst, guided: false, bpm: bpm,
        target: noteName(result.notes[index - 1].midi) } };
  }
  const timing = timingFeedback(result, bpm);
  if (timing) {
    return timing;
  }
  if (missing) {
    return { observation: '第 ' + missing + ' 个音没有稳定音高。', exercise: '先数拍，再把这个音唱完整。',
      finding: { kind: 'missing', noteIndex: missing, delta: 0, guided: false, bpm: bpm,
        target: noteName(result.notes[missing - 1].midi) } };
  }
  if (result.rhythm && result.rhythm.matched < result.notes.length) {
    const lost = result.rhythm.notes.findIndex(item => item.startMs === null);
    return { observation: '第 ' + (lost + 1) + ' 个音的起音不够清晰。',
      exercise: '用“哒”逐音轻唱，重复音也要重新起音，保持拍点均匀。' };
  }
  return { observation: '各音的音高中位偏差都在 50 音分内。', exercise: '连唱一遍，注意保持气息稳定。',
    finding: { kind: 'steady', noteIndex: 0, delta: 0, guided: false, bpm: bpm } };
}
