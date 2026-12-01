// Execute the pinned engine JS with fake audio nodes; no browser, device or user data.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const root=path.resolve(process.argv[2] || 'build/toolchains/web11/godot');
const source=fs.readFileSync(path.join(root,'platform/web/js/libs/library_godot_audio.js'),'utf8');
const start=source.indexOf('class SampleNode {');
const end=source.indexOf('class Bus {',start);
assert.ok(start>=0 && end>start);
const nodes=[];
function audioNode(){const node={loop:false,playbackRate:{value:1},listeners:{},
  disconnect(){},connect(){},start(){this.started=true;},
  addEventListener(name,fn){this.listeners[name]=fn;},removeEventListener(name){delete this.listeners[name];}};nodes.push(node);return node;}
const box={GodotAudio:{ctx:{createBufferSource:audioNode,currentTime:0}}};
vm.runInNewContext(source.slice(start,end)+';globalThis.SampleNode=SampleNode;',box);
const p=Object.create(box.SampleNode.prototype);
const sample={loopMode:'forward',loopBegin:0,loopEnd:158760,sampleRate:44100,getAudioBuffer:()=>({})};
Object.assign(p,{getSample:()=>sample,_source:audioNode(),_onended:null,_playbackRate:1,_pitchScale:1.35,
  _sampleNodeBuses:new Map(),_positionWorklet:null,isPaused:false,startTime:0,offset:0,pauseTime:0});
p._addEndedListener();
assert.equal(p._source.loop,true);assert.equal(p._source.loopStart,0);assert.equal(p._source.loopEnd,3.6);
assert.equal(p._source.playbackRate.value,1.35);assert.deepEqual(p._source.listeners,{});
p._restart();assert.equal(p._source.loop,true);assert.equal(p._source.playbackRate.value,1.35);assert.equal(p._source.started,true);
sample.loopMode='disabled';p._source=audioNode();let stopped=0;p.stop=()=>stopped++;p._addEndedListener();
p._source.listeners.ended();assert.equal(stopped,1,'one-shot completion must retain cleanup');
const reports=[];let Processor;
vm.runInNewContext(fs.readFileSync(path.join(root,'platform/web/js/libs/audio.position.worklet.js'),'utf8'),{
  sampleRate:48000,AudioWorkletProcessor:class{constructor(){this.port={postMessage:message=>reports.push(message)};}},
  registerProcessor:(_name,value)=>Processor=value});
const meter=new Processor();
for(let i=0;i<375;i++) meter.process([[new Float32Array(128)]],[],{reset:[0]});
assert.equal(meter.position,48000);assert.ok(reports.length>=37 && reports.length<=40);
assert.ok(48000-reports.at(-1).data<1280,'position freshness is bounded to one 25ms report');
meter.process([[new Float32Array(128)]],[],{reset:[1]});assert.equal(meter.position,128);
console.log('WEB TEMPLATE PASS: native forward loop, resampled 3.6s boundary, pitch/resume, one-shot cleanup, bounded 40Hz position reports');
