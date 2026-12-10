import { ImportedScore, ScoreEvent } from './Score';

interface Span {
  start: number;
  end: number;
}

interface Glyph {
  columns: Span;
  top: number;
  bottom: number;
  stems: number;
  head: number;
}

function spans(counts: Int32Array, threshold: number): Span[] {
  const result: Span[] = [];
  let start = -1;
  for (let i = 0; i <= counts.length; i++) {
    if (i < counts.length && counts[i] >= threshold) {
      if (start < 0) {
        start = i;
      }
    } else if (start >= 0) {
      result.push({ start: start, end: i - 1 });
      start = -1;
    }
  }
  return result;
}

function inspect(ink: Uint8Array, width: number, columns: Span, top: number,
  bottom: number, gap: number): Glyph {
  const vertical = new Int32Array(columns.end - columns.start + 1);
  const rows = new Int32Array(bottom - top + 1);
  let first = bottom;
  let last = top;
  for (let y = top; y <= bottom; y++) {
    for (let x = columns.start; x <= columns.end; x++) {
      if (ink[y * width + x]) {
        rows[y - top]++;
        vertical[x - columns.start]++;
        first = Math.min(first, y);
        last = Math.max(last, y);
      }
    }
  }
  // A filled head spans several dense rows. A ledger line is wider than the head.
  let best = 0;
  let head = -1;
  const radius = Math.max(2, Math.round(gap * 0.25));
  for (let i = 0; i < rows.length; i++) {
    let weight = 0;
    let center = 0;
    for (let j = Math.max(0, i - radius); j <= Math.min(rows.length - 1, i + radius); j++) {
      if (rows[j] >= gap * 0.38 && rows[j] < gap * 1.38) {
        weight += rows[j];
        center += rows[j] * j;
      }
    }
    if (weight > best) {
      best = weight;
      head = top + center / weight;
    }
  }
  const height = last - first + 1;
  const threshold = height < 2.35 * gap ? 1.32 * gap : 2.25 * gap;
  return { columns: columns, top: first, bottom: last,
    stems: spans(vertical, Math.ceil(threshold)).length, head: head };
}

export function recognizeScore(rgba: Uint8Array, width: number, height: number): ImportedScore {
  if (width < 140 || height < 70 || rgba.length !== width * height * 4) {
    throw new Error('请选用足够清晰的单行五线谱图片。');
  }
  const ink = new Uint8Array(width * height);
  const horizontal = new Int32Array(height);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const offset = (y * width + x) * 4;
      if (rgba[offset + 3] > 128 && rgba[offset] + rgba[offset + 1] + rgba[offset + 2] < 420) {
        ink[y * width + x] = 1;
        horizontal[y]++;
      }
    }
  }
  const staff = spans(horizontal, Math.ceil(width * 0.53));
  if (staff.length !== 5) {
    throw new Error('未找到一行清晰的五线谱。请裁剪到一行并摆正图片。');
  }
  const topLine = (staff[0].start + staff[0].end) / 2;
  const bottomLine = (staff[4].start + staff[4].end) / 2;
  const gap = (bottomLine - topLine) / 4;
  let left = width;
  for (let i = 0; i < 5; i++) {
    const line = staff[i];
    const center = (line.start + line.end) / 2;
    if (gap < 6 || Math.abs(center - (topLine + i * gap)) > gap * 0.17) {
      throw new Error('五线谱线距不一致，请选用平直的印刷谱。');
    }
    for (let y = line.start; y <= line.end; y++) {
      for (let x = 0; x < width; x++) {
        if (ink[y * width + x]) {
          left = Math.min(x, left);
          ink[y * width + x] = 0;
        }
      }
    }
  }
  const top = Math.max(0, Math.floor(topLine - 3 * gap));
  const bottom = Math.min(height - 1, Math.ceil(bottomLine + 3 * gap));
  const vertical = new Int32Array(width);
  // Reserve the opening margin for the clef and time signature.
  for (let x = Math.ceil(left + 4.5 * gap); x < width; x++) {
    for (let y = top; y <= bottom; y++) {
      vertical[x] += ink[y * width + x];
    }
  }
  const events: ScoreEvent[] = [];
  const naturals: number[] = [0, 2, 4, 5, 7, 9, 11];
  const raisedNotes: Set<number> = new Set<number>();
  let sharp: Glyph | undefined;
  for (const columns of spans(vertical, 2)) {
    const glyph = inspect(ink, width, columns, top, bottom, gap);
    const glyphWidth = columns.end - columns.start + 1;
    const glyphHeight = glyph.bottom - glyph.top + 1;
    if (glyphWidth < gap * 0.3 && glyphHeight >= gap * 3.5) {
      raisedNotes.clear();
      continue; // Barline.
    }
    if (glyphWidth < gap * 0.24 || glyphHeight < gap * 0.7) {
      continue;
    }
    if (glyph.stems >= 2 && glyphHeight < 2.35 * gap && glyphWidth <= gap * 1.15) {
      if (sharp) {
        throw new Error('识别到相邻的多个升号，请裁剪为无调号的短谱。');
      }
      sharp = glyph;
      continue;
    }
    let midi: number | null = null;
    if (glyph.stems === 1 && glyphHeight >= gap * 2.35 && glyphWidth <= gap * 1.8 && glyph.head >= 0) {
      const steps = Math.round((bottomLine - glyph.head) * 2 / gap);
      const diatonic = 4 * 7 + 2 + steps; // Bottom treble line is E4.
      midi = 12 * (Math.floor(diatonic / 7) + 1) + naturals[diatonic % 7];
      if (sharp) {
        if (columns.start - sharp.columns.end > gap * 1.8 ||
          Math.abs(glyph.head - (sharp.top + sharp.bottom) / 2) > gap * 0.7) {
          throw new Error('有升号无法匹配到音符。');
        }
        raisedNotes.add(midi);
        sharp = undefined;
      }
      if (raisedNotes.has(midi)) {
        midi++;
      }
    } else if (glyph.stems === 0 && glyphWidth <= gap * 1.4 &&
      glyphHeight >= gap * 1.8 && glyphHeight < gap * 3.75 && !sharp) {
      // Only the quarter-rest shape is in scope for this reader.
      midi = null;
    } else {
      throw new Error('有符号无法识别。请使用只有四分音符、四分休止符和临时升号的清晰高音谱。');
    }
    const start = events.length * 0.5;
    events.push({ midi: midi, start: start, end: start + 0.5 });
  }
  if (sharp || !events.some((event: ScoreEvent) => event.midi !== null) || events.length > 60) {
    throw new Error('未识别出可试听的单声部短旋律。');
  }
  return { title: '图片识谱', bpm: 120, duration: events.length * 0.5, events: events };
}
