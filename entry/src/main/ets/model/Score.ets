export interface ScoreXml {
  _name?: string;
  _text?: string;
  _attributes?: ScoreAttributes;
  _elements?: ScoreXml[];
}

interface ScoreAttributes {
  tempo?: string;
}

export interface ScoreEvent {
  midi: number | null;
  start: number;
  end: number;
}

export interface ImportedScore {
  title: string;
  bpm: number;
  duration: number;
  events: ScoreEvent[];
}

function child(node: ScoreXml, name: string): ScoreXml | undefined {
  return node._elements?.find((element: ScoreXml) => element._name === name);
}

function value(node: ScoreXml, name: string): string {
  return child(node, name)?._elements?.find((item: ScoreXml) => item._text !== undefined)?._text?.trim() ?? '';
}

function positive(raw: string, label: string): number {
  const number = Number(raw);
  if (!Number.isFinite(number) || number <= 0) {
    throw new Error(label + '无效。');
  }
  return number;
}

function pitchOf(note: ScoreXml): number | null {
  if (child(note, 'rest')) {
    return null;
  }
  const pitch = child(note, 'pitch');
  if (!pitch) {
    throw new Error('曲谱中存在没有明确音高的音符。');
  }
  const steps: string[] = ['C', '', 'D', '', 'E', 'F', '', 'G', '', 'A', '', 'B'];
  const step = value(pitch, 'step');
  const octaveText = value(pitch, 'octave');
  const octave = Number(octaveText);
  const alter = Number(value(pitch, 'alter'));
  const midi = steps.indexOf(step) + alter + 12 * (octave + 1);
  if (!step || !steps.includes(step) || !octaveText || !Number.isInteger(octave) ||
    !Number.isInteger(alter) || midi < 0 || midi > 127) {
    throw new Error('曲谱中存在不支持的音高。');
  }
  return midi;
}

export function readScore(xml: ScoreXml): ImportedScore {
  const root = child(xml, 'score-partwise');
  if (!root) {
    throw new Error('请选择未压缩的 MusicXML 总谱文件。');
  }
  const parts = root._elements?.filter((node: ScoreXml) => node._name === 'part') ?? [];
  if (parts.length !== 1) {
    throw new Error('请选择只有一个声部的曲谱。');
  }
  const events: ScoreEvent[] = [];
  let divisions = 0;
  let bpm = 120;
  let position = 0;
  for (const measure of parts[0]._elements ?? []) {
    if (measure._name !== 'measure') {
      continue;
    }
    for (const item of measure._elements ?? []) {
      if (item._name === 'attributes') {
        const raw = value(item, 'divisions');
        if (raw) {
          divisions = positive(raw, '节拍划分');
        }
        const staves = value(item, 'staves');
        if ((staves && staves !== '1') || child(item, 'transpose')) {
          throw new Error('请选择单谱表、按实际音高记谱的曲谱。');
        }
      } else if (item._name === 'direction' || item._name === 'sound') {
        const sound = item._name === 'sound' ? item : child(item, 'sound');
        const directionType = child(item, 'direction-type');
        const metronome = directionType ? child(directionType, 'metronome') : undefined;
        let tempo = sound?._attributes?.tempo;
        if (!tempo && metronome) {
          if (value(metronome, 'beat-unit') !== 'quarter' || child(metronome, 'beat-unit-dot')) {
            throw new Error('请使用以四分音符为单位的固定速度。');
          }
          tempo = value(metronome, 'per-minute');
        }
        if (tempo !== undefined) {
          const nextBpm = positive(tempo, '速度');
          if (nextBpm < 20 || nextBpm > 400 || (events.length > 0 && nextBpm !== bpm)) {
            throw new Error('请选择速度固定在 20–400 BPM 的曲谱。');
          }
          bpm = nextBpm;
        }
      } else if (item._name === 'backup' || item._name === 'forward' || child(item, 'chord')) {
        throw new Error('请选择不含和弦的单声部曲谱。');
      } else if (child(item, 'repeat') || child(item, 'ending')) {
        throw new Error('请先在制谱软件中展开反复段落。');
      } else if (item._name === 'note') {
        if (!divisions || child(item, 'tie') || child(item, 'grace')) {
          throw new Error('请选择时值明确、无延音线与装饰音的曲谱。');
        }
        const end = position + positive(value(item, 'duration'), '音符时值') / divisions;
        if (events.length >= 256 || end * 60 / bpm > 30) {
          throw new Error('请选择 30 秒以内、最多 256 个音符和休止的片段。');
        }
        events.push({ midi: pitchOf(item), start: position * 60 / bpm, end: end * 60 / bpm });
        position = end;
      }
    }
  }
  if (!events.some((event: ScoreEvent) => event.midi !== null)) {
    throw new Error('曲谱里没有可播放的旋律。');
  }
  const work = child(root, 'work');
  const title = value(root, 'movement-title') || (work ? value(work, 'work-title') : '');
  return { title: title || '导入的曲谱', bpm: bpm, duration: position * 60 / bpm, events: events };
}

export function activeEvent(events: ScoreEvent[], time: number): number {
  return events.findIndex((event: ScoreEvent) => time >= event.start && time < event.end);
}

export function renderScore(score: ImportedScore): ArrayBuffer {
  const rate = 16000;
  const size = Math.round(score.duration * rate) * 2;
  const data = new ArrayBuffer(44 + size);
  const wav = new DataView(data);
  wav.setUint32(0, 0x52494646);
  wav.setUint32(4, size + 36, true);
  wav.setUint32(8, 0x57415645);
  wav.setUint32(12, 0x666d7420);
  wav.setUint32(16, 16, true);
  wav.setUint16(20, 1, true);
  wav.setUint16(22, 1, true);
  wav.setUint32(24, rate, true);
  wav.setUint32(28, rate * 2, true);
  wav.setUint16(32, 2, true);
  wav.setUint16(34, 16, true);
  wav.setUint32(36, 0x64617461);
  wav.setUint32(40, size, true);
  for (const event of score.events) {
    if (event.midi === null) {
      continue;
    }
    const start = Math.round(event.start * rate);
    const length = Math.round(event.end * rate) - start;
    const frequency = 440 * 2 ** ((event.midi - 69) / 12);
    for (let i = 0; i < length; i++) {
      const phase = i * 2 * Math.PI * frequency / rate;
      const seconds = i / rate;
      const envelope = Math.min(1, i / 72, (length - i - 1) / 144) * Math.exp(-2.5 * seconds);
      const tone = Math.sin(phase) + 0.21 * Math.sin(phase * 2) + 0.08 * Math.sin(phase * 3);
      wav.setInt16(44 + (start + i) * 2, Math.round(14500 * tone * envelope), true);
    }
  }
  return data;
}
