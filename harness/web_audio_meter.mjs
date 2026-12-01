export const processorSource = `
class ContinuousMeter extends AudioWorkletProcessor {
  constructor() { super(); this.reset(); this.port.onmessage=()=>this.reset(); }
  reset() { this.frames=0; this.nonzero=0; this.clipped=0; this.peak=0; this.sum=0; this.silence=0; this.longest=0; this.jump=0; this.previous=0; this.next=sampleRate; }
  process(inputs,outputs) {
    const channels=inputs[0] || [], count=outputs[0][0].length;
    for(let i=0;i<count;i++) {
      let amplitude=0, square=0;
      for(const channel of channels) { amplitude=Math.max(amplitude,Math.abs(channel[i]||0)); square+=(channel[i]||0)**2; }
      this.frames++; this.sum+=square/Math.max(1,channels.length);
      this.peak=Math.max(this.peak,amplitude);
      if(amplitude>1e-5) { this.nonzero++; this.silence=0; } else { this.silence++; this.longest=Math.max(this.longest,this.silence); }
      if(amplitude>=.999) this.clipped++;
      const value=channels[0]?.[i]||0;
      this.jump=Math.max(this.jump,Math.abs(value-this.previous)); this.previous=value;
    }
    // The parallel measurement branch outputs silence; the original destination stays connected.
    if(this.frames>=this.next) {
      this.port.postMessage({frames:this.frames,nonzero:this.nonzero,clipped:this.clipped,peak:this.peak,rms:Math.sqrt(this.sum/this.frames),longest_silence_ms:this.longest*1000/sampleRate,max_step:this.jump,sample_rate:sampleRate});
      this.next+=sampleRate;
    }
    return true;
  }
}
registerProcessor('continuous-meter',ContinuousMeter);
`;

export const meterSource = `
window.__continuousAudio=[];
window.__attachAudioMeter=(source,connect)=>{
  const context=source.context;
  if(!context.__meterReady) {
    const record={sources:[],stats:null};
    window.__continuousAudio.push(record);
    const url=URL.createObjectURL(new Blob([${JSON.stringify(processorSource)}],{type:'text/javascript'}));
    context.__meterReady=context.audioWorklet.addModule(url).then(()=>{
      URL.revokeObjectURL(url);
      const node=new AudioWorkletNode(context,'continuous-meter',{outputChannelCount:[2]});
      node.port.onmessage=event=>record.stats=event.data;
      connect.call(node,context.destination);
      context.__meterNode=node;
      return node;
    });
    context.__meterRecord=record;
  }
  context.__meterRecord.sources.push(source.constructor.name);
  context.__meterReady.then(node=>connect.call(source,node));
};
window.__resetAudioMeters=()=>window.__auditAudio.forEach(context=>context.__meterNode?.port.postMessage('reset'));
`;
