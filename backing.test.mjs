// Node 24. Exercise the ArkTS renderer lifecycle with a fake device and controllable audio clock.
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

let now = 1000;
let fail = false;
let created = 0;
let released = 0;
let active;
let beforeStart = async () => {};
class Renderer {
  listeners = new Map();
  on(event, fn) { this.listeners.set(event, fn); }
  off(event) { this.listeners.delete(event); }
  async start() { await beforeStart(); this.state = 1; }
  async stop() { this.state = 0; }
  async release() {
    assert.equal(this.listeners.size, 0);
    assert.notEqual(this.state, 1);
    released++;
  }
  getCurrentOutputDevicesSync() { return [{deviceType:3}]; }
  read() {
    const out = new Int16Array(320);
    this.listeners.get('writeData')(out.buffer);
    return out;
  }
}
globalThis.liveBackingTest = {
  practiceClock: () => now,
  audio: {
    AudioSamplingRate:{}, AudioChannel:{}, AudioSampleFormat:{}, AudioEncodingType:{}, StreamUsage:{},
    AudioState:{STATE_RUNNING:1}, DeviceType:{WIRED_HEADSET:3, WIRED_HEADPHONES:4, USB_HEADSET:22},
    InterruptForceType:{INTERRUPT_FORCE:1}, InterruptHint:{INTERRUPT_HINT_STOP:2},
    createAudioRenderer: async () => {
      if (fail) throw new Error('expected test device failure');
      created++;
      active = new Renderer();
      return active;
    }
  },
  taskpool: { Task: class { constructor(fn,...args) { this.run = () => fn(...args); } },
    execute: task => Promise.resolve(task.run()) }
};
registerHooks({
  resolve(id, ctx, next) {
    return next(ctx.parentURL?.endsWith('.ets') && id.startsWith('.') ? id + '.ets' : id, ctx);
  },
  load(url, ctx, next) {
    if (!url.endsWith('.ets')) return next(url, ctx);
    const source = readFileSync(new URL(url), 'utf8')
      .replace(/^import \{ (audio|taskpool|practiceClock) \} from .+;$/gm, 'const { $1 } = globalThis.liveBackingTest;')
      .replace('import { ReferenceNote }', 'import type { ReferenceNote }')
      .replace('@Concurrent', '');
    return { format: 'module', source: stripTypeScriptTypes(source), shortCircuit: true };
  }
});
const { LiveBacking } = await import('./entry/src/main/ets/audio/LiveBacking.ets');
const player = new LiveBacking();
const labels = [];
const start = () => player.start([{startMs:0,endMs:750,midiPitch:60}],80,750,mode => labels.push(mode));
await start();
assert.equal(labels.at(-1), '拨弦与节拍');
assert.ok(active.read().every(v => v === 0));
player.arm(3250, 0);
now = 3350;
assert.ok(active.read().some(v => v !== 0));
const change = active.listeners.get('outputDeviceChange');
change([{deviceType:2}]);
assert.equal(labels.at(-1), '打击乐');
now += 20;
assert.ok(active.read().every(v => v === 0));
change([{deviceType:22}]);
now += 20;
assert.ok(active.read().some(v => v !== 0));
change([{deviceType:3},{deviceType:2}]);
assert.equal(labels.at(-1), '打击乐');
active.listeners.get('audioInterrupt')({forceType:1,hintType:2});
await player.pending;
assert.equal(labels.at(-1), '仅视觉节拍');
assert.equal(created, released);
fail = true;
await start();
assert.equal(labels.at(-1), '仅视觉节拍');
fail = false;
const entered = Promise.withResolvers();
const delayed = Promise.withResolvers();
beforeStart = () => { entered.resolve(); return delayed.promise; };
const slow = start();
await entered.promise;
player.stop();
const stale = active.listeners.get('writeData');
const fresh = start();
delayed.resolve();
await Promise.all([slow, fresh]);
const muted = new Int16Array(320).fill(99);
stale(muted.buffer);
assert.ok(muted.every(v => !v));
change([{deviceType:2}]);
assert.equal(labels.at(-1), '拨弦与节拍');
player.stop();
player.stop();
await player.pending;
assert.equal(created, 3);
assert.equal(created, released);
delete globalThis.liveBackingTest;
console.log('PASS: output routes, interruption, failed device, late start, restart, duplicate stop and cleanup');
