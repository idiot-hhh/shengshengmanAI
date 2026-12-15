// Run with Node 24 from the project root. Load the actual ArkTS model in memory.
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { readFileSync, writeFileSync } from 'node:fs';
import assert from 'node:assert/strict';
registerHooks({
  resolve(id, ctx, next) {
    return next(ctx.parentURL?.endsWith('.ets') && id.startsWith('.') ? id + '.ets' : id, ctx);
  },
  load(url, ctx, next) {
    if (!url.endsWith('.ets')) return next(url, ctx);
    const source = readFileSync(new URL(url), 'utf8')
      .replace("import { http } from '@kit.NetworkKit';", '')
      .replace('import { PitchResult }','import type { PitchResult }')
      .replace('import { ReferenceNote }', 'import type { ReferenceNote }')
      .replace('import { GameStats }', 'import type { GameStats }')
      .replace('import { DemoSong, noteName, TargetNote }', 'import { type DemoSong, noteName, type TargetNote }')
      .replace('import { AnalysisResult }','import type { AnalysisResult }')
      .replace('BEAT_SECONDS, TargetNote', 'BEAT_SECONDS, type TargetNote')
      .replace('import { ImportedScore, ScoreEvent }', 'import type { ImportedScore, ScoreEvent }');
    return { format: 'module', source: stripTypeScriptTypes(source), shortCircuit: true };
  }
});
const { analyzeImportedRecording, decodeWav } = await import('./entry/src/main/ets/model/AudioAnalysis.ets');
const { renderScore } = await import('./entry/src/main/ets/model/Score.ets');
function melody(notes, beats) {
  let duration = 0;
  const events = notes.map((midi, i) => ({ midi, start: duration, end: duration += beats[i] }));
  return { title: 'test', bpm: 120, duration, events };
}
const notes = [60, 66, null, 67, 69, 71, 72];
const target = melody(notes, notes.map(() => 0.5));
function run(actual, beats, score = target) {
  const wav = renderScore(melody(actual, beats));
  return analyzeImportedRecording(decodeWav(new Uint8Array(wav)), score);
}
for (const beats of [.5, .35, .7, [.32,.35,.4,.65,.77,.55,.45]]) {
  const lengths = Array.isArray(beats) ? beats : notes.map(() => beats);
  const r = run([60,65,null,67,69,71,72], lengths);
  console.log(beats, r.score, r.notes.map(n => n.cents));
  assert.equal(r.score, 83);
  assert.equal(r.coverage, 100);
  assert.ok(Math.abs(r.notes[1].cents + 100) <= 2);
  assert.ok(Math.abs(r.notes[2].start - lengths.slice(0,3).reduce((a,b)=>a+b)) < .1);
  assert.equal(run(notes, lengths).score, 100);
}
const missed = run([60,66,null,67,null,71,72], notes.map(() => .6));
assert.equal(missed.notes[3].cents, null);
assert.equal(missed.coverage, 83);
assert.equal(missed.score, 83);
assert.equal(analyzeImportedRecording(new Float32Array(32000), target).score, null);
for (const ms of [0,500,1000]) {
  const wav = readFileSync('samples/LeYaAI-Alignment-' + ms + 'ms.wav');
  const result = analyzeImportedRecording(decodeWav(new Uint8Array(wav)), melody([60,66,null,67],[.5,.5,.5,.5]));
  console.log(ms, result.leadingSilence, result.notes.map(n=>n.cents));
  assert.equal(result.score, 67);
  assert.ok(Math.abs(result.leadingSilence - ms / 1000) < .04);
}
const four = melody([60,66,null,67], [.5,.5,.5,.5]);
for (const [name, lengths] of Object.entries({
  Fast: [.35,.35,.35,.35], Slow: [.7,.7,.7,.7], Variable: [.34,.42,.58,.72]
})) {
  const wav = new Uint8Array(renderScore(melody([60,65,null,67], lengths)));
  const r = analyzeImportedRecording(decodeWav(wav), four);
  assert.equal(r.aligned, true);
  assert.equal(r.score, 67);
  assert.equal(r.coverage, 100);
  assert.ok(Math.abs(r.notes[1].cents + 100) <= 2);
  if (process.argv.includes('--samples')) writeFileSync('samples/FourBeats-' + name + '.wav', wav);
}
const partial = run([60,66], [.5,.5]);
assert.equal(partial.aligned, false);
assert.equal(partial.coverage, 33);
const { LiveTake, publishTake, consumeTake } = await import('./entry/src/main/ets/audio/LiveTake.ets');
const { scoreNotes, scaleFrame, scaleTargetAt } = await import('./entry/src/main/ets/audio/PitchGameScore.ets');
const { scoreFeedback } = await import('./entry/src/main/ets/audio/CoachFeedback.ets');
const track = scoreNotes(four);
assert.deepEqual(track.map(n => [n.startMs, n.endMs, n.midiPitch]), [[0,500,60],[500,1000,66],[1500,2000,67]]);
assert.deepEqual([0,499,500,1000,1499,1500,2000].map(t => scaleTargetAt(t,track)), [60,60,66,0,0,67,0]);
assert.equal(scaleFrame(1100,track).nextLyric,'G4');
const irregular = scoreNotes(melody([null,61,62,null],[.25,.25,.75,.5]));
assert.deepEqual([0,250,500,1250].map(t => scaleTargetAt(t,irregular)), [0,61,62,0]);
for (const rate of [16000,48000]) {
  const take = new LiveTake();
  for (const midi of [65,66]) {
    take.beginSegment(0);
    const original = new Int16Array(renderScore(melody([60,midi,null,67],[.5,.5,.5,.5])),44);
    const stride = rate/16000;
    const pcm = Int16Array.from({length:original.length*stride},(_,i)=>original[Math.floor(i/stride)]);
    for (let i=0; i<pcm.length; i+=311) {
      if (i===311*30) take.beginSegment(i*1000/rate);
      take.append(pcm.subarray(i,i+311),rate);
    }
    publishTake(take.finish(2000));
    const samples = new Float32Array(consumeTake());
    assert.equal(consumeTake(),undefined);
    assert.equal(samples.length,32000);
    const result = analyzeImportedRecording(samples,four);
    assert.equal(result.score,midi===65?67:100);
    const feedback=scoreFeedback(result,120);
    assert.equal(feedback.finding.kind,midi===65?'pitch':'steady');
    assert.equal(feedback.finding.bpm,120);
    assert.equal(feedback.finding.noteIndex,midi===65?2:0);
  }
}
console.log('PASS: alignment, score events, live PCM, retry, coach');

const { createDrill, compareFocus, songScore } = await import('./entry/src/main/ets/model/FocusDrill.ets');
const { SONGS } = await import('./entry/src/main/ets/model/DemoSong.ets');
const { LiveJudge } = await import('./entry/src/main/ets/audio/LiveJudge.ets');
const firstAttempt = run([60,65,null,67], [.5,.5,.5,.5], four);
const problem = scoreFeedback(firstAttempt, four.bpm).finding;
const drill = createDrill(four, problem.noteIndex, -100, '合成测试', 'context', 75);
assert.equal(drill.score.bpm, 90);
assert.deepEqual(drill.score.events.map(event => event.midi), [60,66,null,67]);
assert.equal(drill.focus, 1);
assert.equal(drill.score.events[3].start, 2);
assert.equal(four.duration, 2);
const tuned = analyzeImportedRecording(decodeWav(new Uint8Array(renderScore(drill.score))), drill.score);
assert.equal(tuned.score, 100);
assert.match(compareFocus(drill, tuned, '合成测试'), /缩小 100 音分/);
assert.doesNotMatch(compareFocus(drill, tuned, '麦克风跟唱'), /缩小/);
const quiet = analyzeImportedRecording(new Float32Array(32000), drill.score);
assert.match(compareFocus(drill, quiet, '合成测试'), /未检测/);
const alone = createDrill(four, 2, null, '导入的录音', 'single', 80);
assert.equal(alone.focus, 0);
assert.deepEqual(alone.score.events.map(event => event.midi), [66]);
assert.equal(createDrill(four, 4, null, '', 'context', 80), undefined);
assert.equal(createDrill(four, 0, 0, '', 'context', 80), undefined);
const long = melody([60,62,64], [10,10,10]);
assert.ok(createDrill(long, 2, -90, '', 'context', 75).score.duration <= 30);
const repeat = songScore(SONGS[0]);
assert.equal(createDrill(repeat, 4, 70, '', 'context', 80).score.events[0].midi, 67);
assert.equal(createDrill(repeat, 7, 70, '', 'context', 80).focus, 1);
console.log('PASS: slow drill, rest, repeated pitches, target comparison, silence and source labels');

function judgeFrames(errors, voicedMs = 500) {
  const judge = new LiveJudge(track);
  for (let i = 0; i < track.length; i++) {
    const note = track[i];
    for (let t = 16; t < 500; t += 32) {
      judge.add(note.startMs + t, t <= voicedMs ? note.midiPitch + errors[i] / 100 : 0);
    }
  }
  return judge.advance(2000);
}
assert.deepEqual(judgeFrames([0,0,0]), { points: 300, combo: 3, best: 3, count: 3, grade: 'Perfect' });
assert.equal(judgeFrames([0,25,50]).grade, 'Great');
assert.equal(judgeFrames([0,50,100]).grade, 'Good');
assert.equal(judgeFrames([0,0,105]).combo, 0);
assert.equal(judgeFrames([0,0,0], 100).points, 0);
const silentJudge = new LiveJudge(track);
silentJudge.add(1250, 67);
assert.equal(silentJudge.advance(1500).count, 2);
assert.equal(silentJudge.advance(2000).points, 0);
assert.equal(silentJudge.advance(2200).count, 3);
console.log('PASS: note-level game grades, rests, coverage, combo and single settlement');

const { CountIn, consumeSession } = await import('./entry/src/main/ets/audio/LiveTake.ets');
for (const rate of [16000, 48000]) {
  const cue = new CountIn(75);
  const block = new Int16Array(rate / 50);
  const start = cue.begin(1000);
  assert.equal(start, 3400);
  assert.equal(cue.remaining(1000), 3);
  assert.equal(cue.remaining(1800), 2);
  assert.equal(cue.remaining(3400), 0);
  assert.equal(cue.trim(block, rate, 3400).length, 0);
  assert.equal(cue.trim(block, rate, 3410).length, rate / 100);
  assert.equal(cue.trim(block, rate, 3430).length, rate / 50);
}
const stats = judgeFrames([0,0,0]);
publishTake(new ArrayBuffer(12), stats);
assert.deepEqual(consumeSession().stats, stats);
assert.equal(consumeSession(), undefined);
console.log('PASS: count-in PCM boundary and single-use report');

let trials = 0;
let maxError = 0;
for (const lengths of [[.5,.5,.5,.5],[.35,.35,.35,.35],[.7,.7,.7,.7],[.34,.42,.58,.72]]) {
  for (const i of [0,1,3]) {
    for (const step of [-1,1]) {
      const actual = [60,66,null,67];
      actual[i] += step;
      const result = run(actual, lengths, four);
      const finding = scoreFeedback(result, 120).finding;
      assert.equal(finding.noteIndex, i === 3 ? 3 : i + 1);
      assert.equal(finding.kind, 'pitch');
      assert.equal(Math.sign(finding.delta), step);
      maxError = Math.max(maxError, Math.abs(finding.delta - step * 100));
      trials++;
    }
  }
}
console.log('Synthetic single-error trials:', trials, 'max error in cents:', maxError);
assert.ok(maxError <= 3);

const { createScaleNotes } = await import('./entry/src/main/ets/audio/PitchGameScore.ets');
const { ScaleRangeAssessment } = await import('./entry/src/main/ets/model/VocalRange.ets');
const { planTransposition, transposeScore, practiceRange } = await import('./entry/src/main/ets/model/Transposition.ets');
const scale = createScaleNotes();
function measure(change) {
  const assessment = new ScaleRangeAssessment();
  for (const [i, n] of scale.entries()) {
    for (let t = 0; t < n.endMs - n.startMs; t += 32) {
      const [midi, confidence = .94, voiced = true] = change(n.midiPitch, i, t);
      assessment.add(n.startMs + t, midi, confidence, voiced);
    }
  }
  return assessment.result();
}
const lower = measure((p, i, t) => [p - 12 + (t === 320 ? 12 : .12 * Math.sin(t))]);
assert.deepEqual(lower, { lowMidi: 48, highMidi: 60, matchedPairs: 8 });
assert.deepEqual(measure(p => [p === 72 ? 60 : p]), { lowMidi: 60, highMidi: 71, matchedPairs: 7 });
assert.deepEqual(measure(p => [p - 5, p < 64 ? .6 : .95]), { lowMidi: 59, highMidi: 67, matchedPairs: 6 });
assert.deepEqual(measure(p => [p - 22]), { lowMidi: 38, highMidi: 50, matchedPairs: 8 });
assert.deepEqual(measure(p => [p + 11]), { lowMidi: 71, highMidi: 83, matchedPairs: 8 });
const paused = new ScaleRangeAssessment();
const resumed = new ScaleRangeAssessment();
for (const [idx, n] of scale.entries()) {
  if (idx === 5) resumed.resume();
  for (let t = 64; t < 512; t += 32) {
    if (t === 288) paused.resume();
    paused.add(n.startMs + t, n.midiPitch, .98, true);
    resumed.add(n.startMs + t, n.midiPitch - 12, .95, true);
    resumed.add(n.startMs + t, 82, .95, true);
    resumed.add(n.startMs + t - 12, 81, .95, true);
  }
}
assert.equal(paused.result(), undefined);
assert.deepEqual(resumed.result(), lower);
for (const change of [() => [60], p => [p,.8], p => [p,.98,false], () => [NaN],
  p => [p,NaN], (p,i) => [i < 8 ? p : 0], (p,i,t) => [p,.95,t < 240 || t > 480],
  (p,i) => [i < 8 ? p : p - 12], (p,i,t) => [p + (t % 64 ? 1 : -1)]]) {
  assert.equal(measure(change), undefined);
}
const comfortable = { lowMidi:45, highMidi:64 };
const original = melody([52,null,67],[.5,.25,.75]);
const plan = planTransposition(original, comfortable);
assert.equal(plan.semitones, -3);
assert.equal(plan.outsideNotes, 0);
assert.deepEqual(plan.score, melody([49,null,64],[.5,.25,.75]));
assert.deepEqual(original.events.map(e=>e.midi), [52,null,67]);
assert.equal(planTransposition(plan.score, comfortable).semitones, 0);
assert.equal(planTransposition(melody([41,51],[1,1]), comfortable).semitones, 4);
assert.equal(planTransposition(melody([null],[1]), comfortable).semitones, 0);
assert.throws(() => transposeScore(original, .5));
assert.throws(() => transposeScore(original, 61));
assert.throws(() => planTransposition(original, { lowMidi: 71, highMidi: 60 }));
const wide = planTransposition(melody([46,70],[4,1]), comfortable);
assert.equal(wide.semitones, -2);
assert.equal(wide.outsideNotes, 2);
assert.equal(wide.outsideSeconds, 5);
assert.equal(wide.score.events[1].midi - wide.score.events[0].midi, 24);
// Independent exhaustive oracle across both MIDI boundaries, rests and unequal note lengths.
let checkedKeys = 0;
for (const bass of [0, 31, 45, 52, 63, 84, 127]) {
  for (const top of [0, 42, 60, 64, 76, 93, 127]) {
    for (const limits of [comfortable, lower, {lowMidi: 50, highMidi: 50}]) {
      const probe = melody([bass, null, top], [.5, 1.25, 2]);
      const selected = planTransposition(probe, limits);
      const cost = shift => [bass,top].reduce((total, midi, i) => {
        const m = midi + shift;
        if (m < 0 || m > 127) return Infinity;
        return total + [.5,2][i] * Math.max(limits.lowMidi - m, m - limits.highMidi, 0) ** 2;
      }, 0);
      const possible = Array.from({length: 255}, (_,i) => i - 127);
      possible.sort((a,b) => cost(a) - cost(b) || Math.abs(a) - Math.abs(b));
      assert.equal(cost(selected.semitones), cost(possible[0]));
      assert.equal(Math.abs(selected.semitones), Math.abs(possible[0]));
      assert.equal(selected.score.events[1].midi, null);
      assert.equal(planTransposition(selected.score, limits).semitones, 0);
      checkedKeys++;
    }
  }
}
console.log('PASS: exhaustive shift comparison, cases:', checkedKeys);
practiceRange.clear();
assert.equal(practiceRange.prepare(repeat).semitones, 0);
practiceRange.update(lower);
practiceRange.update(undefined);
assert.equal(practiceRange.prepare(repeat).semitones, -9);
practiceRange.clear();
assert.equal(practiceRange.prepare(repeat).semitones, 0);
console.log('PASS: stable range, invalid takes, octave rejection, timing, rests, transposition and session');

// Actual offline YIN on a rendered scale. Confidence is only provided by the live detector.
const { analyzeScore } = await import('./entry/src/main/ets/model/AudioAnalysis.ets');
const octave = { title: 'octave', bpm: 80, duration: 12, events: scale.map(n =>
  ({ midi: n.midiPitch - 12, start: n.startMs / 1000, end: n.endMs / 1000 })) };
const calibration = new ScaleRangeAssessment();
let last = -Infinity;
for (const frame of analyzeScore(decodeWav(new Uint8Array(renderScore(octave))), octave).pitch) {
  if (frame.time * 1000 - last < 29) continue;
  last = frame.time * 1000;
  calibration.add(last, frame.midi ?? 0, 1, frame.midi !== null);
}
assert.deepEqual(calibration.result(), lower);
const adapted = planTransposition(repeat, calibration.result()).score;
assert.deepEqual(scoreNotes(adapted).map(n => n.midiPitch), [51,51,58,58,60,60,58]);
assert.equal(analyzeImportedRecording(decodeWav(new Uint8Array(renderScore(adapted))), adapted).score, 100);
assert.equal(createDrill(adapted, 4, 70, '', 'context', 80).score.events[0].midi, 58);
console.log('PASS: synthesized C3-C4 -> offline YIN -> -9 semitones -> track, DTW score 100, drill');

const { beatMs, leadMs, renderBacking, BackingCursor, beatPulse, gradeFlash } =
  await import('./entry/src/main/ets/audio/BeatGuide.ets');
const rhythm = new Int16Array(renderBacking(scale, 80, 12000));
const half = rhythm.length / 2;
const intro = 2250 * 16;
const hasAudio = (pcm, at, length = 12) => pcm.subarray(at, at + length * 16).some(v => v !== 0);
assert.equal(half, intro + 12000 * 16);
for (let i = 0; i < 19; i++) {
  assert.ok(hasAudio(rhythm, 750 * i * 16));
  assert.ok(!hasAudio(rhythm, (750 * i + 160) * 16, 120));
}
assert.ok(!hasAudio(rhythm, half, 2250));
assert.ok(hasAudio(rhythm, half + intro));
const emptyRoom = Float32Array.from(rhythm.subarray(intro,half), x => x / 32768);
const percussionTest = analyzeScore(emptyRoom, octave);
assert.equal(percussionTest.score, null);
const percussionJudge = new LiveJudge(scale);
for (const s of percussionTest.pitch) percussionJudge.add(s.time * 1000, s.midi ?? 0);
assert.equal(percussionJudge.advance(12000).points, 0);
for (const bpm of [20, 75, 80, 117, 163, 400]) {
  const start = new CountIn(bpm).begin(123);
  assert.equal(start - 123, leadMs(bpm));
  const pcm = new Int16Array(renderBacking([], bpm, 30000));
  const beat = beatMs(bpm);
  const final = Math.floor(29920 / beat) * beat;
  assert.ok(hasAudio(pcm, Math.round((leadMs(bpm) + final) * 16)));
  assert.ok(beatPulse(final, bpm) > .99);
  assert.equal(beatPulse(final + beat * .8, bpm), 0);
}
const reader = new BackingCursor(rhythm, 80);
const window = new Int16Array(320);
window.fill(73);
reader.write(window, 0, true);
assert.ok(window.every(x => x === 0));
reader.arm(3250, 1500);
reader.write(window, 1000, false);
assert.deepEqual(window, rhythm.slice(0, 320));
reader.write(window, 3240, false);
assert.deepEqual(window.slice(160), rhythm.slice(intro + 24000, intro + 24160));
reader.write(window, 3260, true);
assert.ok(window.some((x,i) => x !== rhythm[intro + 24160 + i]));
reader.write(window, 14000, true);
assert.ok(window.every(x => x === 0));
assert.equal(gradeFlash(0, 0, '—'), 0);
assert.equal(gradeFlash(240, 250, 'Perfect'), 0);
assert.equal(gradeFlash(250, 250, 'Perfect'), 1);
assert.equal(gradeFlash(750, 250, 'Great'), 0);
console.log('PASS: beat grid, count-in, speaker percussion, wired guide, resume, tail silence, grade fade');

// Rhythm ground truth is encoded in the PCM, not supplied to the detector.
const { analyzeLiveRecording } = await import('./entry/src/main/ets/model/AudioAnalysis.ets');
const timeScore = melody([60,62,64,65,67,69], Array(6).fill(.5));
const pcmFor = score => decodeWav(new Uint8Array(renderScore(score)));
const liveTime = (take, ref = timeScore) => analyzeLiveRecording(pcmFor(take), ref);
const takeAt = (idx, startDelta, endDelta = 0, original = timeScore) => {
  const take = structuredClone(original);
  if (idx && take.events[idx-1].end === take.events[idx].start && startDelta < 0) {
    take.events[idx-1].end += startDelta;
  }
  take.events[idx].start += startDelta;
  take.events[idx].end += endDelta;
  return take;
};
const cleanTime = liveTime(timeScore);
assert.equal(cleanTime.rhythm.score, 100);
assert.equal(cleanTime.rhythm.matched, 6);
const firstLate = liveTime(takeAt(0, .18));
assert.ok(Math.abs(firstLate.rhythm.notes[0].onsetMs - 180) <= 25);
assert.equal(firstLate.leadingSilence, 0);
assert.equal(firstLate.rhythm.guided, true);
const earlyTime = liveTime(takeAt(2, -.16));
const lateTime = liveTime(takeAt(2, .17));
for (const [analysis, expected] of [[earlyTime,-160],[lateTime,170]]) {
  assert.ok(Math.abs(analysis.rhythm.notes[2].onsetMs - expected) <= 25);
  assert.ok(analysis.rhythm.score < 100);
  const finding = scoreFeedback(analysis,120).finding;
  assert.equal(finding.kind, 'rhythm');
  assert.equal(finding.noteIndex, 3);
  assert.equal(Math.sign(finding.delta), Math.sign(expected));
}
const shortTime = liveTime(takeAt(2,0,-.19));
assert.ok(Math.abs(shortTime.rhythm.notes[2].durationMs + 190) <= 30);
assert.equal(scoreFeedback(shortTime,120).finding.kind, 'duration');
const longTime = liveTime(takeAt(1,0,.18,four),four);
assert.ok(Math.abs(longTime.rhythm.notes[1].durationMs - 180) <= 30);
assert.equal(longTime.rhythm.notes.length, 3);
assert.equal(scoreFeedback(longTime,120).finding.kind, 'duration');
const restStart = melody([null,60,62,null,64],[.5,.5,.5,.5,.5]);
assert.equal(liveTime(restStart,restStart).rhythm.score,100);
assert.equal(liveTime(repeat,repeat).rhythm.score,100);
const held = liveTime(melody([60],[1.5]),melody([60,60,60],[.5,.5,.5]));
assert.equal(held.rhythm.matched,1);
assert.notEqual(held.rhythm.score,100);
assert.equal(analyzeLiveRecording(new Float32Array(48000), timeScore).rhythm.score,null);
assert.equal(missed.rhythm.notes[3].onsetMs,null);
for (const rate of [.7,1.4]) {
  const slower = melody([60,62,64,65,67,69],Array(6).fill(.5 * rate));
  const sung = pcmFor(slower);
  const withSilence = new Float32Array(sung.length + 8000);
  withSilence.set(sung,8000);
  const free = analyzeImportedRecording(withSilence,timeScore);
  assert.equal(free.rhythm.guided,false);
  assert.equal(free.rhythm.score,100);
  assert.ok(Math.abs(free.rhythm.tempoRatio-rate) <= .02);
  const local = analyzeImportedRecording(pcmFor(takeAt(3,.15,0,slower)),timeScore);
  assert.ok(Math.abs(local.rhythm.notes[3].onsetMs-150) <= 30);
}
console.log('PASS: live and free rhythm, late first note, rests, repeats, silence and duration');
const vibrato = Float32Array.from({length: 48000}, (_,i) =>
  .4 * Math.sin(2*Math.PI*(261.63*i/16000 + .27*Math.sin(2*Math.PI*5*i/16000))));
assert.equal(analyzeLiveRecording(vibrato,melody([60],[3])).rhythm.notes[0].heldMs,3000);
const noisy = pcmFor(takeAt(2,.18));
let seed = 123;
for (let i=0; i<noisy.length; i++) {
  seed=(Math.imul(seed,1664525)+1013904223)>>>0;
  noisy[i] += (seed / 4294967296 - .5) * .04;
}
const noiseTest = analyzeLiveRecording(noisy,timeScore);
assert.ok(Math.abs(noiseTest.rhythm.notes[1].durationMs) < 50);
assert.equal(noiseTest.rhythm.notes[2].onsetMs,180);
const slowFocus = createDrill(timeScore, 3, 170, 'live', 'context', 75);
slowFocus.timingKind = 'rhythm';
assert.match(compareFocus(slowFocus, { ...tuned, rhythm: undefined }, 'live'), /无法比较/);
slowFocus.beforeBeatMs = 500;
assert.match(compareFocus(slowFocus,liveTime(slowFocus.score,slowFocus.score),'live'),/缩小 0.34 拍/);
const shortFocus = createDrill(timeScore, 3, -190, 'live','single',75);
shortFocus.timingKind = 'duration';
shortFocus.beforeBeatMs = 500;
assert.match(compareFocus(shortFocus,liveTime(shortFocus.score,shortFocus.score),'live'),/时值偏差.*毫秒/);
for (const [name, onset, end] of [['normal',0,0],['early',-.16,0],['late',.16,0],['short',0,-.16],['long',0,.16]]) {
  const performance = takeAt(1,onset,end,four);
  const wav = new Uint8Array(renderScore(performance));
  const result = analyzeImportedRecording(decodeWav(wav),four);
  const finding = scoreFeedback(result,120).finding;
  const timing = result.rhythm.notes[1];
  assert.equal(result.score,100);
  assert.equal(timing.onsetMs, Math.round(onset*1000));
  assert.equal(timing.durationMs, Math.round((end-onset)*1000));
  assert.equal(finding.kind, onset ? 'rhythm' : end ? 'duration' : 'steady');
  assert.equal(finding.noteIndex, name === 'normal' ? 0 : 2);
  console.log(name, 'pitch', result.score, 'rhythm', result.rhythm.score, 'onset', timing.onsetMs, 'duration', timing.durationMs);
  if (process.argv.includes('--rhythm-samples')) writeFileSync('../rhythm-release/FourBeats-' + name + '.wav',wav);
}
console.log('PASS: vibrato, noise, tempo-adjusted drills and five four-beat WAV fixtures');
{
  const {readNumbers}=await import('./entry/src/main/ets/model/NumberScore.ets');
  const {comparisonPcm,alignedReference}=await import('./entry/src/main/ets/model/Replay.ets');
  const score=readNumbers("1=D 1 - | 0 #2/ 3/. 1' 5,",120);
  assert.deepEqual(score.events.map(e=>e.midi),[62,null,65,66,74,57]);
  assert.equal(score.duration,3.125);
  for(const bad of ['0 -','8','1=X 12','-1','1'.repeat(200),'#0','1///*']) assert.throws(()=>readNumbers(bad,80));
  assert.throws(()=>readNumbers('123',0));
  const pair=readNumbers('1 0 2',120);
  const aligned=alignedReference(pair,[0,1],[.5,1.5],.25,1.5);
  const take=new Float32Array(16000*2).fill(.25);
  const voice=new Int16Array(comparisonPcm(take.buffer,false,aligned,1));
  const guide=new Int16Array(comparisonPcm(take.buffer,false,aligned,2));
  const mix=new Int16Array(comparisonPcm(take.buffer,false,aligned,3));
  assert.equal(voice[10],8192);
  assert.ok(guide.slice(0,4000).every(x=>x===0));
  assert.ok(guide.slice(4200,8000).some(x=>x!==0));
  assert.ok(guide.slice(13000,19000).every(x=>x===0));
  assert.equal(mix[5001],Math.round(voice[5001]*.74+guide[5001]*.43));
  assert.ok(new Int16Array(comparisonPcm(renderScore(pair),true,pair,1)).some(x=>x!==0));
  console.log('PASS: numbered notation, invalid input, WAV and live comparison with offset and silence');
}
