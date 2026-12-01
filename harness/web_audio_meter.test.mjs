import vm from 'node:vm';
import assert from 'node:assert/strict';
import test from 'node:test';
import { processorSource } from './web_audio_meter.mjs';

function meter() {
  let Processor;
  vm.runInNewContext(processorSource, {sampleRate:48000,
    AudioWorkletProcessor:class {constructor(){this.port={postMessage:()=>{}};}},
    registerProcessor:(_name,value)=>Processor=value});
  return new Processor();
}
function feed(p,value,blocks=375) {
  const output=[new Float32Array(128),new Float32Array(128)];
  for(let n=0;n<blocks;n++) p.process([[Float32Array.from({length:128},(_,i)=>value(n*128+i))]],[output]);
  assert.ok(output.every(channel=>channel.every(x=>x===0)),'meter must not duplicate audible output');
}

test('continuous meter detects a full second of silence, not just sampled RMS',()=>{
  const p=meter();feed(p,()=>0);
  assert.equal(p.frames,48000);assert.equal(p.nonzero,0);assert.equal(p.longest,48000);
});
test('tone, clipping, discontinuity and reset remain independently observable',()=>{
  const p=meter();feed(p,i=>Math.sin(i*Math.PI/24)*.1);
  assert.ok(p.nonzero>45000);assert.ok(p.longest<=1);assert.ok(p.jump<.014);
  assert.ok(Math.abs(Math.sqrt(p.sum/p.frames)-Math.sqrt(.005))<1e-8);
  assert.equal(p.clipped,0);feed(p,()=>1,1);assert.equal(p.clipped,128);
  assert.ok(p.jump>.9);p.port.onmessage();assert.equal(p.frames,0);assert.equal(p.longest,0);assert.equal(p.clipped,0);
});
