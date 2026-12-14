// Node 24 runs the real ArkTS model and SQL against SQLite, with the HarmonyOS driver substituted.
import assert from 'node:assert/strict';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { readFileSync, mkdtempSync, unlinkSync, rmdirSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { join } from 'node:path';

registerHooks({
  resolve(id, ctx, next) {
    return next(ctx.parentURL?.endsWith('.ets') && id.startsWith('.') ? id + '.ets' : id, ctx);
  },
  load(url, ctx, next) {
    if (!url.endsWith('.ets')) return next(url, ctx);
    const source = readFileSync(new URL(url), 'utf8')
      .replace("import { relationalStore } from '@kit.ArkData';", 'const relationalStore = globalThis.testDriver;')
      .replace("import { common } from '@kit.AbilityKit';", '')
      .replace('import { ReferenceNote }', 'import type { ReferenceNote }')
      .replace('import { AnalysisResult }','import type { AnalysisResult }')
      .replace('import { DemoSong, noteName, TargetNote }', 'import { type DemoSong, noteName, type TargetNote }')
      .replace('import { ImportedScore, ScoreEvent }', 'import type { ImportedScore, ScoreEvent }');
    return { format: 'module', source: stripTypeScriptTypes(source), shortCircuit: true };
  }
});
const { songEntry, scaleEntry, gameEntry, trendChange, primaryValue } =
  await import('./entry/src/main/ets/model/PracticeHistory.ets');
const { LiveJudge } = await import('./entry/src/main/ets/audio/LiveJudge.ets');
const dir = mkdtempSync(join(process.cwd(), '.test-history-'));
const file = join(dir, 'test.db');
let database, opened = 0, results = 0, rejectOpen = true;
globalThis.testDriver = {
  SecurityLevel: { S2:2 },
  async getRdbStore(context, config) {
    assert.equal(config.encrypt, true);
    if (rejectOpen) { rejectOpen = false; throw Error('test unavailable'); }
    database = new DatabaseSync(file);
    opened++;
    return {
      async executeSql(sql, params = []) { database.prepare(sql).run(...params); },
      async querySql(sql, params = []) {
        const statement = database.prepare(sql);
        statement.setReturnArrays(true);
        const rows = statement.all(...params);
        let cursor = -1;
        results++;
        return {
          goToNextRow: () => ++cursor < rows.length,
          getString: i => rows[cursor][i],
          getLong: i => rows[cursor][i],
          close: () => { results--; }
        };
      }
    };
  }
};
const start = new Date(2026,11,10,13,15).getTime();
const song = { title: "新歌 ' A", bpm: 120, duration:1.5, events:[
  {midi:60,start:0,end:.5},{midi:null,start:.5,end:1},{midi:62,start:1,end:1.5}
] };
const analysis = { score:50, audioDuration:1.5, hitRate:50, coverage:100,
  notes:[{midi:60,cents:0},{midi:62,cents:-100}], pitch:[{secret:true}], spectrum:[1], waveform:[2],
  rhythm:{score:91,tempoRatio:1,notes:[{onsetMs:0,durationMs:0},{onsetMs:120,durationMs:-120}]} };
const coach = {observation:'第二音偏低',exercise:'单独练第二音',finding:{kind:'pitch',noteIndex:2,delta:-100}};
const make = (n, source='麦克风跟唱', score=song) => songEntry('take-'+n,start+n*1000,source,score,
  {...analysis,score:50+n},coach);
try {
  const { HistoryStore } = await import('./entry/src/main/ets/model/HistoryStore.ets');
  assert.equal(make(1,'合成测试'),undefined);
  assert.equal(songEntry('x',start,'麦克风跟唱',song,{...analysis,score:null},coach),undefined);
  const original = make(1);
  assert.equal(original.notes[1].onsetMs,120);
  assert.equal(original.summary.rhythm,91);
  assert.equal(original.summary.issue,'pitch');
  assert.doesNotMatch(JSON.stringify(original), /secret|spectrum|waveform/);
  const db = new HistoryStore();
  await assert.rejects(db.page({},false,0),/test unavailable/);
  await Promise.all([...Array.from({length:15},(_,i)=>db.save({},make(i))),db.save({},original)]);
  assert.equal(opened,1);
  const shifted = make(15,'麦克风跟唱',{...song,events:[{midi:61,start:0,end:.5},...song.events.slice(1)]});
  await db.save({},shifted);
  await db.save({},make(16,'导入的录音'));
  const drill = {score:song,focus:1,source:'麦克风跟唱',before:-80,originalNumber:3};
  await db.save({},songEntry('drill',start,'麦克风跟唱',song,analysis,coach,undefined,drill));
  const history = await db.page({},false,0);
  assert.equal(history.total,17);
  assert.equal(history.days,1);
  assert.equal(history.durationMs,25500);
  assert.equal(history.rows[0].id,'take-15');
  assert.equal((await db.page({},true,0)).total,1);
  const trend = await db.trend({},original.summary.id);
  assert.deepEqual(trend.map(item=>item.pitch),Array.from({length:12},(_,i)=>53+i));
  assert.equal(trendChange(trend,false),11);
  assert.equal(trendChange([trend[0]],false),null);
  assert.equal(trendChange(trend,true),0);
  assert.equal((await db.trend({},'drill')).length,1);
  const scale = {duration:6, notes:[{midi:60,cents:0,expected:0,actual:0},{midi:62,expected:.75}]};
  const legacy = scaleEntry(start+86400000,scale,coach);
  assert.equal(primaryValue(legacy.summary),50);
  assert.equal(scaleEntry(start,{...scale,notes:[{midi:60}]},coach),undefined);
  await db.save({},legacy);
  await db.save({},legacy);
  const judge = new LiveJudge([{startMs:0,endMs:500,midiPitch:60}]);
  const quiet = new LiveJudge([{startMs:0,endMs:500,midiPitch:60}]);
  assert.equal(gameEntry('quiet',start,quiet.advance(500),quiet.history()),undefined);
  for (let t=16;t<500;t+=32) judge.add(t,60);
  const game = gameEntry('game',start,judge.advance(500),judge.history(),{lowMidi:48,highMidi:60,matchedPairs:8});
  assert.equal(primaryValue(game.summary),100);
  assert.equal(game.notes[0].grade,'Perfect');
  await db.save({},game);
  assert.equal(results,0);
  database.close();
  const reopened = new HistoryStore();
  const next = await reopened.page({},false,0);
  assert.equal(next.days,2);
  assert.equal(next.total,19);
  assert.equal((await reopened.page({},false,18)).rows.length,1);
  assert.deepEqual(await reopened.load({},'take-1'),JSON.parse(JSON.stringify(original)));
  await reopened.remove({},'take-1');
  assert.equal(await reopened.load({},'take-1'),undefined);
  assert.equal((await reopened.page({},false,0)).total,18);
  assert.equal(results,0);
  console.log('PASS: persisted SQLite, reopen, retry, concurrent writes, source filters, trends, scales and deletion');
  const { makeDailyPlan, withGuidance, progressFor, localDay } =
    await import('./entry/src/main/ets/model/DailyPlan.ets');
  const day = localDay(start);
  const recent = await reopened.recent({},start+20000);
  assert.ok(recent.every(item=>!item.summary.imported && item.summary.atMs<=start+20000));
  const initial = makeDailyPlan('empty', day, [make(16,'导入的录音')]);
  assert.equal(initial.evidence.attempts,0);
  assert.equal(initial.steps.length,3);
  assert.ok(initial.steps.every(s=>s.score.duration > 0 && s.score.duration <= 30));
  const plan = makeDailyPlan('abc',day,[make(3),make(2),make(0)]);
  assert.equal(plan.evidence.kind,'pitch');
  assert.equal(plan.evidence.occurrences,3);
  assert.equal(plan.evidence.midi,62);
  assert.equal(plan.evidence.pitchChange,3);
  assert.equal(plan.steps[2].score.bpm,120);
  const short=make(6);
  short.summary.kind='计划热身';
  short.score={...short.score,bpm:60};
  assert.equal(makeDailyPlan('next',day,[short,make(3)]).steps[2].score.bpm,120);
  const {achievements}=await import('./entry/src/main/ets/model/DailyPlan.ets');
  assert.equal(achievements([{...short.summary,imported:true}]).xp,0);
  const earned=achievements(Array.from({length:10},(_,i)=>({...make(i).summary,game:{best:5}})));
  assert.ok(earned.level>=2 && earned.badges.includes('五连击') && earned.badges.includes('练习十次'));
  assert.equal(plan.steps[1].score.bpm,90);
  assert.equal(plan.steps[1].score.events[1].midi,null);
  assert.doesNotMatch(JSON.stringify(plan.evidence),/title|take-|secret|notes|新歌/);
  const duplicate = make(4);
  duplicate.notes.push({...duplicate.notes[1]});
  assert.equal(makeDailyPlan('same',day,[duplicate]).evidence.occurrences,1);
  for (const [kind,onsetMs,durationMs] of [['rhythm',-160,0],['duration',0,200]]) {
    const trials = [3,2,1].map(i=>make(i));
    trials.forEach(e=>Object.assign(e.notes[1],{cents:0,onsetMs,durationMs}));
    const issue=makeDailyPlan('timed',day,trials);
    assert.equal(issue.evidence.kind,kind);
    assert.equal(issue.evidence.delta,onsetMs || durationMs);
    assert.equal(issue.evidence.occurrences,3);
  }
  const guide={warmup:'先哼唱',focus:'听清后唱',review:'连唱复查',percent:90};
  const ai=withGuidance(plan,guide);
  assert.equal(ai.steps[1].score.bpm,108);
  assert.equal(ai.steps[1].instruction,guide.focus);
  assert.equal(plan.steps[1].score.bpm,90);
  assert.throws(()=>withGuidance(plan,{...guide, percent:999}));
  assert.throws(()=>withGuidance(plan,{...guide, review:''}));
  await reopened.savePlan({},ai);
  assert.equal((await reopened.savedPlan({},day)).steps[1].instruction,guide.focus);
  assert.equal(await reopened.savedPlan({},localDay(start+86400000)),undefined);
  const done = make(31);
  done.summary.assignment=ai.steps[0].key;
  const other = make(32,'导入的录音');
  other.summary.assignment=ai.steps[1].key;
  const weak = make(33);
  weak.summary.assignment=ai.steps[2].key;
  weak.summary.coverage=20;
  assert.deepEqual(progressFor(ai,[done.summary,done.summary,other.summary,weak.summary]),[true,false,false]);
  await reopened.save({},done);
  assert.deepEqual(progressFor(ai,await reopened.today({},day)),[true,false,false]);
  await reopened.remove({},done.summary.id);
  assert.deepEqual(progressFor(ai,await reopened.today({},day)),[false,false,false]);
  await reopened.remove({},'take-2');
  assert.equal(await reopened.savedPlan({},day),undefined);
  assert.equal(results,0);
  console.log('PASS: daily planning, trends, structured guidance, source isolation, rollover and deletion');
} finally {
  if (database?.isOpen) database.close();
  if (opened) unlinkSync(file);
  rmdirSync(dir);
  delete globalThis.testDriver;
}
