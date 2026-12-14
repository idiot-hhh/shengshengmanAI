import type { ImportedScore, ScoreEvent } from './Score';

export function readNumbers(raw: string, bpm: number): ImportedScore {
  if (!Number.isInteger(bpm) || bpm < 20 || bpm > 400) throw new Error('速度请输入 20 到 400 之间的整数。');
  const source = raw.trim().replace(/’|′|\u0307/g, "'").replace(/，|\u0323/g, ',').replace(/♯/g, '#')
    .replace(/♭/g, 'b').replace(/[—–]/g, '-');
  if (source.length > 4096) throw new Error('请分段输入简谱。');
  const degrees = [0, 0, 2, 4, 5, 7, 9, 11];
  const keys = ['C','D','E','F','G','A','B'];
  const header = /^1\s*=\s*([#b]?)([A-G])([#b]?)/.exec(source);
  let i = header ? header[0].length : 0;
  const sign = header ? header[1] + header[3] : '';
  if (sign.length > 1) throw new Error('请检查调号。');
  const base = 60 + (header ? degrees[keys.indexOf(header[2]) + 1] : 0) + (sign === '#' ? 1 : sign === 'b' ? -1 : 0);
  const events: ScoreEvent[] = [];
  let beat = 0;
  while (i < source.length) {
    if (/[\s|｜]/.test(source[i])) {
      i++;
      continue;
    }
    if (source[i] === '-' && events.length) {
      beat++;
      events[events.length - 1].end = beat * 60 / bpm;
      i++;
      continue;
    }
    const token = /^([#b]?)([0-7])([',]*)(\/{0,2})(\.?)/.exec(source.slice(i));
    if (!token) throw new Error('请校对第 ' + (i + 1) + ' 个字符，音符用 0 到 7 表示。');
    const degree = Number(token[2]);
    const octave = token[3];
    if (octave.length > 1 || (!degree && (octave || token[1]))) throw new Error('请检查八度和休止符标记。');
    const pitch = base + degrees[degree] + (token[1] === '#' ? 1 : token[1] === 'b' ? -1 : 0) +
      (octave === "'" ? 12 : octave === ',' ? -12 : 0);
    if (degree && (pitch < 38 || pitch > 83)) throw new Error('音符超出可测范围，请调整八度。');
    const start = beat * 60 / bpm;
    beat += (token[5] ? 1.5 : 1) / Math.pow(2, token[4].length);
    events.push({ midi: degree ? pitch : null, start: start, end: beat * 60 / bpm });
    i += token[0].length;
  }
  if (!events.some(e => e.midi !== null)) throw new Error('请至少输入一个有效音符。');
  if (events.length > 256 || beat * 60 / bpm > 30) throw new Error('请将简谱控制在 30 秒、256 个音符以内。');
  return { title: '简谱练习 · ' + (header ? header[0] : '1=C'), bpm: bpm, duration: beat * 60 / bpm, events: events };
}
