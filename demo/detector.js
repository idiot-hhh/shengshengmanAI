// YIN on 64 ms of mono audio, running in a dedicated Worker.
export function detect(input, rate) {
  const stride = Math.max(1, Math.round(rate / 16000));
  const sr = rate / stride;
  const size = Math.min(Math.floor(input.length / stride), Math.floor(sr * .064));
  const max = Math.ceil(sr / 65);
  if (size < max*2) return null;
  const pcm = new Float32Array(size);
  let power = 0;
  for (let i=0;i<size;i++) {
    const at = input.length - stride*(size-i);
    for (let k=0;k<stride;k++) pcm[i]+=input[at+k]/stride;
    power+=pcm[i]**2;
  }
  if (power/size < .000025) return null;
  const d = new Float32Array(max+1);
  let total=0;
  for(let lag=1;lag<=max;lag++){
    let sum=0;
    for(let j=0;j<size-max;j++) sum+=(pcm[j]-pcm[j+lag])**2;
    total+=sum;
    d[lag]=total ? lag*sum/total : 1;
  }
  for(let i=Math.floor(sr/1050);i<max;i++){
    if(d[i]>=.15) continue;
    while(i<max && d[i+1]<d[i]) i++;
    const curve=d[i-1]-2*d[i]+d[i+1];
    const period=i+(curve>0 ? .5*(d[i-1]-d[i+1])/curve : 0);
    const hz=sr/period;
    if(hz<65 || hz>1050) return null;
    return {hz,midi:69+12*Math.log2(hz/440),confidence:1-d[i]};
  }
  return null;
}

export function grade(frames, start, target) {
  let ms=0,error=0,last=start,lastPitch=null;
  for (const frame of frames) {
    if (frame.t<start || frame.t>=start+.75) continue;
    const weight=Math.min(.045,frame.t-last)*1000;
    last=frame.t;
    lastPitch=frame.midi;
    if (!Number.isFinite(frame.midi) || weight<=0) continue;
    ms+=weight;
    error+=Math.abs(frame.midi-target)*100*weight;
  }
  // Cover the fraction of the final frame before the beat, never a missing tail.
  if (Number.isFinite(lastPitch) && start+.75-last<=.045) {
    const tail=(start+.75-last)*1000;
    ms+=tail;
    error+=Math.abs(lastPitch-target)*100*tail;
  }
  if (ms<450 || error/ms>100) return 0;
  return Math.round((error/ms<=25 ? 100 : error/ms<=50 ? 80 : 50)*Math.min(1,ms/750));
}

if(typeof WorkerGlobalScope !== 'undefined' && self instanceof WorkerGlobalScope) {
  self.onmessage=({data})=>self.postMessage({t:data.t, estimate:detect(data.pcm,data.rate)});
}
