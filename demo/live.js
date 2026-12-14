import {grade} from './detector.js';

const el = id => document.getElementById(id);
const canvas = el('live-track'), ctx = canvas.getContext('2d');
const state = el('live-state'), metrics = el('live-metrics');
const start = el('start-live'), listen = el('listen-live'), pause = el('pause-live');
const end = el('end-live'), register = el('register');
const steps = [0,2,4,5,7,9,11,12], beat = .75, duration = beat * steps.length;
let current;

function close(message) {
  const s = current;
  current = null;
  if (s) {
    cancelAnimationFrame(s.raf);
    s.stream?.getTracks().forEach(track => track.stop());
    s.worker?.terminate();
    s.audio.close().catch(()=>{});
  }
  pause.hidden = end.hidden = true;
  start.disabled = listen.disabled = register.disabled = false;
  state.textContent = message;
}

function guide(audio, midi, when, length) {
  const osc = audio.createOscillator(), gain = audio.createGain();
  osc.frequency.value = 440 * 2 ** ((midi-69)/12);
  gain.gain.setValueAtTime(0,when);
  gain.gain.linearRampToValueAtTime(.12,when+.012);
  gain.gain.linearRampToValueAtTime(0,when+length);
  osc.connect(gain).connect(audio.destination);
  osc.start(when);
  osc.stop(when+length);
}

function draw(s, t) {
  const w = canvas.clientWidth, h = canvas.clientHeight, ratio = Math.min(2,devicePixelRatio);
  if (canvas.width!==Math.round(w*ratio) || canvas.height!==Math.round(h*ratio)) {
    canvas.width = Math.round(w*ratio);
    canvas.height = Math.round(h*ratio);
    ctx.setTransform(ratio,0,0,ratio,0,0);
  }
  const x = sec => w*(.31+(sec-t)/5);
  const y = pitch => h*(.5-(pitch-s.base-6)/18);
  ctx.clearRect(0,0,w,h);
  steps.forEach((step,i)=>{
    const top = y(s.base+step);
    ctx.fillStyle='#182a42';
    ctx.fillRect(0,top,w,1);
    ctx.fillStyle = i<s.points.length ? (s.points[i] ? '#4ade80':'#fb923c') : '#38d9e6';
    ctx.beginPath();
    ctx.roundRect(x(i*beat),top-6,w*beat/5-2,12,5);
    ctx.fill();
    ctx.fillStyle='#071729';
    ctx.font='bold 11px sans-serif';
    ctx.fillText(i===7?'1′':String(i+1),x(i*beat)+6,top+4);
  });
  ctx.fillStyle='#bde7ff';
  ctx.fillRect(x(t),0,2,h);
  ctx.lineWidth=3;
  ctx.strokeStyle='#c084fc';
  ctx.beginPath();
  let last=-Infinity;
  for (const f of s.frames) {
    if (f.midi===null || f.t<t-1.6) { last=-Infinity; continue; }
    if (f.t-last>.095) ctx.moveTo(x(f.t),y(f.midi));
    else ctx.lineTo(x(f.t),y(f.midi));
    last=f.t;
  }
  ctx.stroke();
}

function sample(s,{t,estimate}) {
  s.pending=false;
  if(s!==current || s.paused) return;
  const prev=s.frames.at(-1);
  let midi=estimate?.midi ?? null;
  if(midi!==null && prev?.midi!=null && t-prev.t<.08 && Math.abs(midi-prev.midi)<.7) {
    midi=.72*midi+.28*prev.midi;
  }
  s.frames.push({t,midi});
  while(s.points.length<steps.length && t>=(s.points.length+1)*beat) {
    const i=s.points.length;
    const points=grade(s.frames,i*beat,s.base+steps[i]);
    s.points.push(points);
    s.combo=points?s.combo+1:0;
    s.best=Math.max(s.best,s.combo);
  }
  const index=Math.floor(t/beat);
  const diff=Math.round((midi-s.base-steps[index])*100);
  const pitch=estimate ? Math.round(estimate.hz)+' Hz' : '未检测到稳定音高';
  const deviation=estimate && index>=0 && index<8 ? ' · '+(diff>0?'+':'')+diff+' 音分' : '';
  metrics.textContent=pitch+deviation+' · 连击 '+s.combo;
  if(t>=duration) {
    draw(s,duration);
    const total=Math.round(s.points.reduce((a,b)=>a+b,0)/steps.length);
    close('得分 '+total+' / 100　命中 '+s.points.filter(Boolean).length+' / 8　最佳连击 '+s.best);
  }
}

function tick(s) {
  if(current!==s || s.paused) return;
  const t=s.audio.currentTime-s.origin;
  if(s.audio.state==='closed' || t>duration+1) return close('音频中断，请重新开始。');
  if(!s.pending && t-s.last>=.028) {
    const pcm=new Float32Array(s.analyser.fftSize);
    s.analyser.getFloatTimeDomainData(pcm);
    s.pending=true;
    s.last=t;
    s.worker.postMessage({pcm,rate:s.audio.sampleRate,t:t-.032},[pcm.buffer]);
  }
  state.textContent=t<0 ? '准备 · '+Math.ceil(-t/beat) : '跟唱 · 第 '+Math.min(8,Math.floor(t/beat)+1)+' 音';
  draw(s,t);
  s.raf=requestAnimationFrame(()=>tick(s));
}

async function begin(demo) {
  if(current) return;
  if(!demo && (!isSecureContext || !navigator.mediaDevices?.getUserMedia)) {
    return close('请通过 HTTPS 或 localhost 打开，并允许浏览器使用麦克风。');
  }
  let s;
  try {
    const audio = new AudioContext();
    current=s={audio,base:Number(register.value),frames:[],points:[],last:-Infinity,best:0,combo:0};
    start.disabled=listen.disabled=register.disabled=true;
    end.hidden=false;
    el('live-panel').hidden=true;
    state.textContent=demo?'示范播放中…':'请允许使用麦克风…';
    await audio.resume();
    if(s!==current) return;
    if(demo) {
      const at=audio.currentTime+.08;
      steps.forEach((step,i)=>guide(audio,s.base+step,at+i*beat,.7));
      const done=()=>{
        if(s!==current) return;
        if(audio.currentTime>=at+duration) return close('示范结束，点击开始跟唱。');
        s.raf=requestAnimationFrame(done);
      };
      return done();
    }
    // Speech processing can suppress sustained notes. The reference stops before the downbeat.
    const stream=await navigator.mediaDevices.getUserMedia({audio:{
      channelCount:1,echoCancellation:false,autoGainControl:false,noiseSuppression:false
    }});
    if(s!==current) return stream.getTracks().forEach(track=>track.stop());
    s.stream=stream;
    stream.getAudioTracks()[0].onended=()=>{ if(current===s) close('麦克风已断开，请重新连接。'); };
    s.worker=new Worker(new URL('./detector.js',import.meta.url),{type:'module'});
    s.worker.onerror=()=>{if(current===s) close('音高检测未能启动，请刷新后重试。');};
    s.worker.onmessage=event=>sample(s,event.data);
    s.analyser=audio.createAnalyser();
    s.analyser.fftSize=2**Math.ceil(Math.log2(audio.sampleRate*.064));
    s.source=audio.createMediaStreamSource(stream);
    s.source.connect(s.analyser);
    s.origin=audio.currentTime+.06+3*beat;
    for(let i=0;i<3;i++) guide(audio,s.base,s.origin-(3-i)*beat,.14);
    pause.hidden=el('live-panel').hidden=false;
    pause.disabled=false;
    pause.textContent='暂停';
    metrics.textContent='';
    tick(s);
  } catch(error) {
    if(current===s || !current) close(error.name==='NotAllowedError' ?
      '麦克风权限被拒绝，请在站点设置中允许后重试。':'音频不可用，请检查设备和浏览器后重试。');
  }
}

pause.onclick=async()=>{
  const s=current;
  if(!s?.stream || pause.disabled) return;
  pause.disabled=true;
  const resume=s.paused;
  s.paused=true;
  cancelAnimationFrame(s.raf);
  s.stream.getAudioTracks()[0].enabled=!!resume;
  try {
    if(resume) await s.audio.resume();
    else await s.audio.suspend();
    if(current!==s) return;
    s.paused=!resume;
    pause.disabled=false;
    pause.textContent=resume?'暂停':'继续';
    if(resume) tick(s);
    else state.textContent='已暂停';
  } catch { if(current===s) close('音频中断，请重新开始。'); }
};
listen.onclick=()=>begin(true);
start.onclick=()=>begin(false);
end.onclick=()=>close('已结束，可重新开始练习。');
window.addEventListener('pagehide',()=>close('已退出练习。'));
document.addEventListener('visibilitychange',()=>{if(document.hidden && current) close('离开页面，已停止音频。');});
