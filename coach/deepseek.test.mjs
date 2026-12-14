import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseExercise, dailyEvidence, generateExercise } from './deepseek.mjs';

const reply = (plan) => ({ choices: [{ message: { content: JSON.stringify(plan) } }] });
test('daily plan sends only aggregates and accepts bounded guidance',async t=>{
  const evidence={attempts:5,occurrences:3,kind:'pitch',midi:60,delta:-65,comparable:2,pitchChange:8,rhythmChange:null};
  assert.deepEqual(dailyEvidence({...evidence,notes:[1],title:'private'}),evidence);
  assert.equal(dailyEvidence({...evidence,occurrences:6}),null);
  const plan={warmup:'轻哼两遍',focus:'单独练习',review:'完整复唱',percent:75};
  t.mock.method(globalThis,'fetch',async (_url,options)=>{
    assert.deepEqual(JSON.parse(JSON.parse(options.body).messages.at(-1).content),evidence);
    return {ok:true,json:async()=>reply({...plan,score:100})};
  });
  assert.deepEqual(await generateExercise(evidence,'test','test',true),plan);
  plan.percent=130;
  await assert.rejects(generateExercise(evidence,'test','test',true),/Invalid training plan/);
});
test('speed ratios never become a second BPM instruction in the exercise', () => {
  for (const text of ['按75拍速慢唱。','按 75 BPM 练习。','使用每分钟90拍跟唱。','以原速的90%慢唱。']) {
    const response = parseExercise(reply({exercise:text,scope:'context',percent:75}));
    assert.doesNotMatch(response.exercise,/75|90/);
    assert.equal(response.percent,75);
  }
  assert.equal(parseExercise(reply({exercise:'先数4拍，听清 A3。'})).exercise,'先数4拍，听清 A3。');
});
test('the coach can only choose supported speeds and ranges, never scores or pitches', () => {
  const exercise = '先听，再跟唱一次。';
  for (const scope of ['single', 'context']) {
    for (const percent of [75, 90]) {
      const plan = { exercise, scope, percent };
      assert.deepEqual(parseExercise(reply({ ...plan, score: 100, midi: 99 })), plan);
    }
  }
  for (const invalid of [{ scope: 'all', percent: 75 }, { scope: 'single', percent: 180 }, {}]) {
    assert.deepEqual(parseExercise(reply({ exercise, ...invalid })), { exercise });
  }
  for (const bad of ['', '   ', 'x'.repeat(121), true]) {
    assert.throws(() => parseExercise(reply({ exercise: bad })));
  }
  assert.throws(() => parseExercise({ choices: [] }));
});
