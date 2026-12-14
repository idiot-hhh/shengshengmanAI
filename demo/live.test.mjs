import test from 'node:test';
import assert from 'node:assert/strict';
import {detect,grade} from './detector.js';

test('browser YIN tracks both registers and breaks on silence',()=>{
  for (const rate of [16000,44100,48000]) {
    assert.equal(detect(new Float32Array(4096),rate),null);
    for (const hz of [130.81,261.63,329.63,440,523.25]) {
      const pcm=Float32Array.from({length:4096},(_,i)=>.23*Math.sin(i*hz*2*Math.PI/rate));
      const f=detect(pcm,rate);
      assert.ok(f.confidence>.95 && Math.abs(1200*Math.log2(f.hz/hz))<6);
    }
  }
});
test('one grade per beat with bounded coverage, silence and late notes',()=>{
  const frames=Array.from({length:25},(_,i)=>({t:i*.03,midi:60}));
  assert.equal(grade(frames,0,60),100);
  assert.equal(grade(frames,0,62),0);
  assert.equal(grade(frames,.75,60),0);
  assert.equal(grade(frames.slice(12),0,60),0);
  assert.equal(grade(frames.map(f=>({...f,midi:null})),0,60),0);
});
