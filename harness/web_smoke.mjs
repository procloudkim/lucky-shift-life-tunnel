import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { spawn } from 'node:child_process';
import assert from 'node:assert/strict';
import { meterSource } from './web_audio_meter.mjs';

// A headless browser may still run Pointer Lock. Never start it on a shared desktop.
if (process.env.G005_INPUT_ISOLATED !== '1') {
  console.error('Interactive Web validation is disabled. Use a separate VM/desktop and set G005_INPUT_ISOLATED=1 there.');
  process.exit(2);
}

const root = path.resolve(process.argv[2] || 'build/web');
const output = path.resolve(process.argv[3] || 'build/validation/master-polish-06');
fs.mkdirSync(output, { recursive: true });
const profile = path.join(output, 'chrome-' + process.pid);
const ce01Mode = process.argv.includes('--ce01');
const knightHudMode = process.argv.includes('--knight-hud');
const comboMode = process.argv.includes('--combo');
const ce02Mode = process.argv.includes('--ce02');
const ce03Mode = process.argv.includes('--ce03');
const ce04Mode = process.argv.includes('--ce04');
const ce05Mode = process.argv.includes('--ce05');
const ce06Mode = process.argv.includes('--ce06');
const ce08Mode = process.argv.includes('--ce08');
const saveConflictMode = process.argv.includes('--save-conflict');
const packageInputMode = saveConflictMode || process.argv.includes('--package-input');
const ce07Mode = process.argv.includes('--ce07');
const viewportArg = ce07Mode && process.argv.find(arg=>arg.startsWith('--size='));
const [width,height] = viewportArg ? viewportArg.slice(7).split('x').map(Number) : [1280,720];
assert.ok([width,height].every(n=>Number.isInteger(n) && n>=320 && n<=3840));
const handsFreeMode = packageInputMode || ce08Mode || ce07Mode || knightHudMode || comboMode || ce02Mode || ce03Mode || ce04Mode || ce05Mode || ce06Mode;
const rarityMode = process.argv.includes('--rarity');
const fateMode = process.argv.includes('--fate');
const courseMode = process.argv.includes('--course');
const flipMode = process.argv.includes('--flip');
const bootstrapMode = packageInputMode || ce08Mode || fateMode || courseMode || flipMode || rarityMode;
const mime = { '.html':'text/html', '.js':'application/javascript', '.wasm':'application/wasm', '.pck':'application/octet-stream', '.png':'image/png', '.txt':'text/plain' };
const server = http.createServer((req,res) => {
  const pathname = new URL(req.url,'http://localhost').pathname;
  if (bootstrapMode && pathname === '/fixture.pck') {
    res.setHeader('Content-Type','application/octet-stream');
    fs.createReadStream(path.resolve('build/validation/' + (packageInputMode ? 'ce08-native' : ce08Mode ? 'ce08' : rarityMode ? 'rarity-05' : courseMode ? 'web-finish-11' : 'fate-web-10') + '/fixture.pck')).pipe(res); return;
  }
  const target = path.resolve(root, '.' + pathname);
  if (!target.startsWith(root + path.sep) && target !== root) { res.writeHead(403).end(); return; }
  const file = target === root ? path.join(root,'index.html') : target;
  if (!fs.existsSync(file) || !fs.statSync(file).isFile()) { res.writeHead(404).end(); return; }
  res.setHeader('Content-Type',mime[path.extname(file)] || 'application/octet-stream');
  if (bootstrapMode && path.basename(file) === 'index.html') {
    const html = fs.readFileSync(file,'utf8');
    assert.ok(html.includes('engine.startGame({'));
    res.end(html.replace('engine.startGame({', 'engine.preloadFile("index.pck", "/index.pck").then(() => engine.startGame({mainPack: "fixture.pck", args: '+JSON.stringify(ce08Mode || packageInputMode ? ['--max-fps','60','--','--no-desktop-input', ...(saveConflictMode ? ['--save-conflict-only'] : [])] : ['--verbose'])+',').replace('}).then(() => {\n\t\t\tsetStatusMode', '})).then(() => {\n\t\t\tsetStatusMode')); return;
  }
  if ((ce01Mode || handsFreeMode) && path.basename(file) === 'index.html') {
    const html=fs.readFileSync(file,'utf8');
    const args = handsFreeMode ? ['--fixed-fps','60','--','--no-desktop-input'] : ['--fixed-fps','60'];
    if (ce07Mode && process.argv.includes('--debug-hud')) args.push('--debug-hud');
    res.end(html.replace('engine.startGame({','engine.startGame({args:'+JSON.stringify(args)+',')); return;
  }
  if(process.argv.includes('--quit-engine') && path.basename(file)==='index.html') {
    res.end(fs.readFileSync(file,'utf8').replace('\"args\":[]','\"args\":[\"--verbose\"]')); return;
  }
  fs.createReadStream(file).pipe(res);
});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const port = server.address().port;
const chromePath = process.platform === 'linux' ? '/opt/google/chrome/chrome' : 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const chrome = spawn(chromePath,[
  '--headless=new','--remote-debugging-port=0','--user-data-dir='+profile,
  '--no-first-run','--no-default-browser-check','--disable-background-networking',
  // Linux isolation supplies surfaceless Mesa and no GPU/display devices.
  ...(process.platform === 'linux'
    ? ['--enable-gpu','--use-gl=angle','--use-angle=gl-egl','--ignore-gpu-blocklist']
    : ['--enable-unsafe-swiftshader']),
  handsFreeMode ? '--autoplay-policy=no-user-gesture-required' : '--autoplay-policy=document-user-activation-required','about:blank'
],{ windowsHide:true, stdio:['ignore','ignore','pipe'] });
let ws, pending = new Map(), id=0, sessionId;
const errors=[], warnings=[], messages=[];
try {
  const endpoint = await new Promise((resolve,reject)=>{
    let text=''; const timer=setTimeout(()=>reject(Error('Chrome CDP startup timeout')),20000);
    chrome.stderr.on('data',chunk=>{
      text += chunk.toString();
      const match=text.match(/DevTools listening on (ws:\/\/[^\s]+)/);
      if(match){clearTimeout(timer);resolve(match[1]);}
    });
    chrome.on('exit',code=>{clearTimeout(timer);reject(Error('Chrome exited '+code));});
  });
  ws = new WebSocket(endpoint);
  await new Promise((resolve,reject)=>{ws.onopen=resolve; ws.onerror=reject;});
  ws.onmessage=event=>{
    const data=JSON.parse(event.data);
    if(data.id){const entry=pending.get(data.id); if(entry){pending.delete(data.id); data.error?entry.reject(Error(JSON.stringify(data.error))):entry.resolve(data.result);}return;}
    if(data.method==='Runtime.exceptionThrown') errors.push(JSON.stringify(data.params.exceptionDetails));
    if(data.method==='Runtime.consoleAPICalled'){
      const line=data.params.args.map(a=>a.value ?? a.description ?? '').join(' ');
      messages.push(line);
      if(data.params.type==='error' || /^(SCRIPT ERROR|ERROR):/.test(line)) errors.push(line);
      if(data.params.type==='warning' || /^WARNING:/.test(line)) warnings.push(line);
    }
    if(data.method==='Log.entryAdded' && ['error','warning'].includes(data.params.entry.level)){
      (data.params.entry.level==='error'?errors:warnings).push(data.params.entry.text);
    }
  };
  const send=(method,params={},session=sessionId)=>new Promise((resolve,reject)=>{
    const number=++id; pending.set(number,{resolve,reject});
    ws.send(JSON.stringify({id:number,method,params,...(session?{sessionId:session}:{})}));
  });
  const gpu=(await send('SystemInfo.getInfo',{},null)).gpu;
  const graphics={renderer:gpu.auxAttributes.glRenderer,implementation:gpu.auxAttributes.glImplementationParts,
    webgl:gpu.featureStatus.webgl,compositing:gpu.featureStatus.gpu_compositing,width,height};
  if(process.platform === 'linux') {
    assert.match(graphics.renderer,/llvmpipe/,'Isolated Linux validation requires the CPU renderer');
    assert.equal(graphics.webgl,'enabled','WebGL must not fall back to synchronous readback');
    assert.equal(graphics.compositing,'enabled');
  }
  const target=await send('Target.createTarget',{url:'about:blank'},null);
  sessionId=(await send('Target.attachToTarget',{targetId:target.targetId,flatten:true},null)).sessionId;
  await send('Page.enable'); await send('Runtime.enable'); await send('Log.enable');
  await send('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});
  await send('Page.addScriptToEvaluateOnNewDocument',{source:meterSource});
  if (ce01Mode) await send('Page.addScriptToEvaluateOnNewDocument',{source:`
    window.__ce01Audio=[];
    const start=AudioBufferSourceNode.prototype.start;
    AudioBufferSourceNode.prototype.start=function(...args){
      const b=this.buffer;
      if(b && !this.loop && b.duration<.3){
        const pcm=b.getChannelData(0);
        const power=(a,z)=>{let sum=0,n=0; for(let i=Math.floor(b.sampleRate*a);i<Math.min(pcm.length,b.sampleRate*z);i++){sum+=pcm[i]*pcm[i];n++;}return n?sum/n:0;};
        window.__ce01Audio.push({seconds:b.duration,early:power(.001,.015),tail:power(.050,.090),speed:this.playbackRate.value});
      }
      return start.apply(this,args);
    };`});
  await send('Page.addScriptToEvaluateOnNewDocument',{source:`
    window.__renderCap=${Number(process.argv.find(a=>a.startsWith('--cap='))?.split('=')[1]||0)}; window.__fateCommand=''; window.__fateJSON=''; window.__fateCleanup=false;
    window.__auditAudio=[]; window.__auditTaps=[];
    const nativeConnect = AudioNode.prototype.connect;
    AudioNode.prototype.connect = function(destination, ...args) {
      const result = nativeConnect.call(this,destination,...args);
      if (destination === this.context.destination && !this.__auditTap) {
        this.__auditTap = this.context.createAnalyser();
        this.__auditTap.fftSize=2048;
        nativeConnect.call(this,this.__auditTap);
        window.__auditTaps.push(this.__auditTap);
        window.__attachAudioMeter(this,nativeConnect);
      }
      return result;
    };
    window.__audioRms=()=>window.__auditTaps.map(tap=>{
      const samples=new Float32Array(tap.fftSize); tap.getFloatTimeDomainData(samples);
      return Math.sqrt(samples.reduce((sum,x)=>sum+x*x,0)/samples.length);
    });
    window.AudioContext=new Proxy(window.AudioContext,{construct(target,args){
      const context=Reflect.construct(target,args); window.__auditAudio.push(context); return context;
    }});
  `});
  const evaluate=async expression=>(await send('Runtime.evaluate',{expression,returnByValue:true})).result.value;
  const until=async (expression,limit=90000)=>{
    const start=Date.now();
    while(Date.now()-start<limit){if(errors.length)throw Error(errors.join('\n'));if(await evaluate(expression))return;await new Promise(r=>setTimeout(r,100));}
    fs.writeFileSync(path.join(output,'timeout-state.json'),await evaluate('window.__fateJSON || \"{}\"'));
    throw Error('Timed out: '+expression);
  };
  await send('Page.navigate',{url:'http://127.0.0.1:'+port+'/index.html'});
  await until("document.readyState === 'complete' && !!document.querySelector('canvas') && !document.getElementById('status')");
  if (bootstrapMode && !ce08Mode && !packageInputMode) await until("!!window.__fateJSON && JSON.parse(window.__fateJSON).ui === 'LOBBY'");
  const before=await evaluate("window.__auditAudio.map(a=>a.state)");
  if (!handsFreeMode) assert.ok(before.includes('suspended'),'WebAudio must require the first gesture');
  const click=async (x,y,button='left')=>{
    await send('Input.dispatchMouseEvent',{type:'mouseMoved',x,y});
    await send('Input.dispatchMouseEvent',{type:'mousePressed',x,y,button,clickCount:1});
    await send('Input.dispatchMouseEvent',{type:'mouseReleased',x,y,button,clickCount:1});
  };
  if (fateMode || flipMode) {
    const point=await evaluate("JSON.parse(window.__fateJSON).random_button"); await click(...point);
  }
  if (!handsFreeMode) {
    await click(80,80);
    await until("window.__auditAudio.some(a=>a.state==='running')",10000);
  }
  const key=async(code,value,keyCode)=>{
    for(const type of ['keyDown','keyUp']) await send('Input.dispatchKeyEvent',{type,key:value,code,windowsVirtualKeyCode:keyCode,nativeVirtualKeyCode:keyCode});
  };
  let fateResults=[], courseResult=null, flipResults=[], rarityResult=null;
  if (packageInputMode) {
    await until('window.__packagedInputPassed === true');
  } else if (ce08Mode) {
    const captured = new Set();
    for (const base of ['knight','mage','hunter','bomber','wanderer']) {
      for (const dose of ['base','HASTE_ELIXIR','TITAN_HEART']) {
        const expected = new Set(['6','7','67','68','161','162','clutch-6','clutch-7'].map(t => base+'-'+dose+'-'+t));
        for (let n=0; n<8; n++) {
          await until('!!window.__ce08Result || (window.__ce08Frame && window.__ce08Frame !== window.__ce08Ack)');
          const tag = await evaluate('window.__ce08Frame');
          assert.ok(expected.delete(tag),'Unexpected or repeated action frame '+tag);
          const frame = await send('Page.captureScreenshot',{format:'png',fromSurface:true});
          fs.writeFileSync(path.join(output,tag+'.png'),Buffer.from(frame.data,'base64'));
          captured.add(tag);
          await evaluate('window.__ce08Ack='+JSON.stringify(tag));
        }
      }
    }
    await until('!!window.__ce08Result');
    const result = await evaluate('window.__ce08Result');
    fs.writeFileSync(path.join(output,'integration.json'),JSON.stringify(result,null,2));
    assert.deepEqual(result.failures,[]);
    assert.equal(Object.keys(result.cases).length,15);
    assert.equal(captured.size,120);
    console.log('CE08 WEB INTEGRATION PASS: 15 runs, 120 compositor frames');
  } else if (ce07Mode) {
    const tags = ['calm-first','calm-next','calm-world'];
    for (const kind of ['laser','walk']) for (const side of ['left','right']) {
      for (const phase of ['first','next',kind==='walk'?'expired':'clear']) tags.push([kind,side,phase].join('-'));
    }
    tags.push('cross-right-first','cross-right-next');
    const debug = process.argv.includes('--debug-hud');
    if (debug) tags.splice(3);
    for (const tag of tags) {
      await until('window.__ce07Frame === '+JSON.stringify(tag)+' || !!window.__ce07Result');
      assert.equal(await evaluate('window.__ce07Frame'),tag);
      const shot = await send('Page.captureScreenshot',{format:'png',fromSurface:true});
      fs.writeFileSync(path.join(output,tag+'.png'),Buffer.from(shot.data,'base64'));
      await evaluate('window.__ce07Ack='+JSON.stringify(tag));
    }
    await until('!!window.__ce07Result');
    const result = await evaluate('window.__ce07Result');
    fs.writeFileSync(path.join(output,'hud.json'),JSON.stringify(result,null,2));
    assert.deepEqual(result.failures,[]);
    assert.deepEqual(Object.keys(result.frames).sort(),tags.sort());
    for (const [tag,f] of Object.entries(result.frames)) {
      const laser = tag.startsWith('laser') || tag.startsWith('cross');
      const cliff = tag.startsWith('walk') || tag.startsWith('cross');
      assert.equal(f.hit,laser && !tag.endsWith('clear'),tag);
      assert.equal(f.source,laser ? (tag.startsWith('laser-right') ? 1 : -1) : 0,tag);
      assert.equal(f.edge,cliff ? (tag.startsWith('walk-left') ? -1 : 1) : 0,tag);
      assert.equal(f.clutch,cliff && !tag.endsWith('expired'),tag);
      assert.equal(f.fall,cliff,tag);
      assert.equal(f.hp,result.frames['calm-first'].hp-(laser?4:0),tag);
      assert.equal(f.debug,debug,tag);
      if (!process.argv.includes('--reference')) {
        assert.equal(f.edge_overlaps,0,tag);
        if (cliff) {
          const centerOffset = f.bounds[0]+f.bounds[2]/2-f.viewport[0]/2;
          assert.equal(Math.sign(centerOffset),f.edge,tag+' warning stays on the fall side');
          assert.deepEqual(f.bounds,result.frames[tag.replace(/-(next|expired)$/,'-first')].bounds,tag+' warning holds its slot');
        }
      }
    }
    await evaluate('engine.requestQuit(); true');
    await until("window.__auditAudio.every(a=>a.state==='closed')",10000);
  } else if (ce03Mode || ce04Mode || ce05Mode || ce06Mode) {
    const suite = ce06Mode ? 'window.__ce06' : ce05Mode ? 'window.__ce05' : ce04Mode ? 'window.__ce04' : 'window.__ce03';
    const modes = ce06Mode ? ['flip','left','right','star'] : ce05Mode ? ['beam','cut','cover','awakened','hidden'] : ce04Mode ? ['primary','haste','sticky','titan'] : ['base','haste','laser','titan'];
    for (const mode of modes) {
      const phases = ce06Mode ? (mode === 'flip' ? ['prepare','takeoff','left','right','landing','balance','fps'] : mode === 'star' ? ['shoulder'] : ['edge','sweep','centre','fps']) : ce05Mode ? ['before','release','clear'] : ce04Mode
        ? (['sticky','titan'].includes(mode) ? ['flight','latched','armed','blast'] : ['flight','blast'])
        : (mode === 'laser' ? ['track','lock','dodge'] : ['flight0','flight1','flight2','impact']);
      for (const phase of phases) {
        const tag = mode+'-'+phase;
        await until(suite+'Frame === '+JSON.stringify(tag)+' || !!'+suite+'Result');
        assert.equal(await evaluate(suite+'Frame'),tag,JSON.stringify(await evaluate(suite+'Result')));
        const frame = await send('Page.captureScreenshot',{format:'png',fromSurface:true});
        fs.writeFileSync(path.join(output,tag+'.png'),Buffer.from(frame.data,'base64'));
        await evaluate(suite+'Ack='+JSON.stringify(tag));
      }
    }
    await until('!!'+suite+'Result');
    const result = await evaluate(suite+'Result');
    fs.writeFileSync(path.join(output,ce06Mode?'flip-clutch.json':ce05Mode?'rift-cuts.json':ce04Mode?'bomber-blast.json':'mage-flight.json'),JSON.stringify(result,null,2));
    assert.deepEqual(result.failures,[]);
    await evaluate('engine.requestQuit(); true');
    await until("window.__auditAudio.every(a=>a.state==='closed')",10000);
  } else if (ce02Mode) {
    for (const tag of ['guard-before','guard-hit','guard-hit1','guard-hit2','guard-after','core-before','core-hit','core-hit1','core-hit2','core-after','shatter','running-guard','running-core']) {
      await until('window.__ce02Frame === '+JSON.stringify(tag));
      const frame = await send('Page.captureScreenshot',{format:'png',fromSurface:true});
      fs.writeFileSync(path.join(output,tag+'.png'),Buffer.from(frame.data,'base64'));
      await evaluate('window.__ce02Ack='+JSON.stringify(tag));
    }
    await until('!!window.__ce02Result');
    const result = await evaluate('window.__ce02Result');
    fs.writeFileSync(path.join(output,'shield-core.json'),JSON.stringify(result,null,2));
    assert.deepEqual(result.failures,[]);
    assert.ok(!result.cases.guard.fallback && !result.cases.core.fallback);
    await evaluate('engine.requestQuit(); true');
    await until("window.__auditAudio.every(a=>a.state==='closed')",10000);
  } else if (comboMode) {
    for (const tag of ['554','770','836']) {
      await until('window.__comboFrame === '+JSON.stringify(tag),90000);
      const frame = await send('Page.captureScreenshot',{format:'png',fromSurface:true});
      fs.writeFileSync(path.join(output,tag+'.png'),Buffer.from(frame.data,'base64'));
      await evaluate('window.__comboAck='+JSON.stringify(tag));
    }
    await until('!!window.__comboResult');
    const result = await evaluate('window.__comboResult');
    fs.writeFileSync(path.join(output,'combo-result.json'),JSON.stringify(result,null,2));
    assert.deepEqual(result.failures,[]);
    assert.equal(result.samples.length,3);
    assert.ok(result.samples.every(row=>row.killed && row.both_s>=.6));
    await evaluate('engine.requestQuit(); true');
    await until("window.__auditAudio.every(a=>a.state==='closed')",10000);
  } else if (knightHudMode) {
    const armFrames = ['arm-rest', ...[1,2].flatMap(swing => [0,3,'apex','recover','rest'].map(tick => `arm-cut${swing}-${tick}`)), 'arm-brace','arm-seal','arm-seal5','arm-back','arm-tps-rest','arm-tps-cut','arm-tps-follow','arm-tps-guard-rest','arm-tps-seal'];
    const frames = [...armFrames,'shield','calm','source_left-edge','source_left-result','source_right-edge','source_right-result','walk-edge','walk-result'];
    for (const tag of frames) {
      await until('window.__knightHUDFrame === '+JSON.stringify(tag),90000);
      const screenshot = await send('Page.captureScreenshot',{format:'png',fromSurface:true});
      fs.writeFileSync(path.join(output,tag+'.png'),Buffer.from(screenshot.data,'base64'));
      await evaluate('window.__knightHUDAck='+JSON.stringify(tag));
    }
    await until('!!window.__knightHUDResult',90000);
    const result = await evaluate('window.__knightHUDResult');
    fs.writeFileSync(path.join(output,'direction-result.json'),JSON.stringify(result,null,2));
    assert.deepEqual(result.failures,[]);
    await evaluate('engine.requestQuit(); true');
    await until("window.__auditAudio.every(a=>a.state==='closed')",10000);
  } else if (ce01Mode) {
    await until('Array.isArray(window.__ce01Start)');
    await click(...await evaluate('window.__ce01Start'));
    await until('window.__ce01Ready === true');
    if (!await evaluate('document.pointerLockElement === document.querySelector("canvas")')) await click(640,360);
    await until('document.pointerLockElement === document.querySelector("canvas")');
    const cases=[];
    const requested=process.argv.find(arg=>arg.startsWith('--ce01-kinds='));
    const kinds=requested ? requested.split('=')[1].split(',') : ['miss','body','head','wall','special','haste','titan','tps','kill','swarm'];
    for(const cap of (requested ? [30] : [30,60,120])) for(const kind of kinds) {
      await evaluate('window.__ce01Audio=[];window.__ce01Result=null;window.__ce01Command='+JSON.stringify(JSON.stringify({cap,kind})));
      await until('window.__ce01Result !== null',30000);
      const result=await evaluate('window.__ce01Result');
      for(let i=0;i<result.images.length;i++) fs.writeFileSync(path.join(output,`${cap}-${kind}-${String(i).padStart(2,'0')}.png`),Buffer.from(result.images[i],'base64'));
      delete result.images;
      result.audio=await evaluate('window.__ce01Audio');
      if(['head','special'].includes(kind)){
        const sec=kind==='special'?.20:.10;
        const voice=result.audio.find(v=>Math.abs(v.seconds-sec)<.002 && v.early>0);
        assert.ok(voice,kind+' WebAudio shot voice');
        result.tailRatio=voice.tail/voice.early;
        assert.ok(kind==='special'?result.tailRatio>.04:result.tailRatio<.02,kind+' release envelope');
      }
      fs.writeFileSync(path.join(output,'last-shot.json'),JSON.stringify(result,null,2));
      assert.ok(Math.abs(result.aim[0]+result.motion[1]*.002)<1e-5 && Math.abs(result.aim[1]+result.motion[0]*.002)<1e-5,'real relative mouse look');
      assert.ok(result.events.every(e=>e.hud && e.muzzle_m<.0001 && e.muzzle_px<.1),'visible production reticle and actual mesh rail origin');
      if(['head','right','left','body','wall','miss','special','kill'].includes(kind))
        assert.ok(result.events[0]?.reticle_px < 1,kind+' final surface projects onto reticle');
      if(kind==='special'){
        assert.equal(result.events[0]?.contacts.length,2);
        assert.ok(result.samples.some(s=>s.weapon_x<.85 && s.shots===0),'braced before release');
      }
      if(['left','right','head','kill'].includes(kind)){
        assert.equal(result.events[0]?.contacts[0]?.region,'head');
        assert.ok(result.samples.some(s=>s.neck_rad>.20),'head articulates under fire');
      }
      if(kind==='wall') assert.equal(result.events[0]?.wall,true);
      assert.ok(result.events.length>0,kind+' must really fire');
      assert.ok(result.samples.some(frame=>frame.effects>0),kind+' must render its attack');
      if(kind==='swarm') for(const phase of ['PREPARE','LUNGE','RECOVER']) assert.ok(result.samples.some(frame=>frame.swarm===phase),'swarm '+phase+' must appear in captured frames');
      if(kind==='head') assert.equal(result.events[0].contacts[0].region,'head');
      if(kind==='body') assert.equal(result.events[0].contacts[0].region,'body');
      if(kind==='miss'||kind==='wall') assert.equal(result.events[0].contacts.length,0);
      if(kind==='tps'||kind==='tps_center'){
        assert.ok(result.events[0].tps && result.events[0].contacts.length===1);
        const impact=result.events[0].contacts[0];
        assert.equal(impact.grazed,kind==='tps','same shoulder view, documented graze and direct control');
        assert.ok(impact.grazed ? impact.reticle_px>1 : impact.reticle_px<1,'spark marks the physical surface');
        assert.ok(Math.abs(result.events[0].camera_yaw-result.aim[1])<1e-5 && result.events[0].reticle_px<1,'TPS retains manual aim');
      }
      assert.ok(result.peak_effects<=12);
      if(kind==='kill') {
        assert.equal(result.events[0].contacts[0].shattered,true);
        assert.equal(result.events[0].shared_fragments,7,'every shard reuses the prepared mesh and tinted material');
      }
      if(kind==='haste') for(let i=1;i<result.events.length;i++) assert.ok(Math.abs(result.events[i].time-result.events[i-1].time-result.attack_interval)<1/60+1e-6,'physics cadence stays within one tick');
      cases.push(result);
      fs.writeFileSync(path.join(output,'ce01-render.json'),JSON.stringify(cases,null,2));
      console.log('CE01 RENDER '+cap+' '+kind+' '+result.events.length+' attacks');
    }
    await evaluate("window.__ce01Command='shutdown'");
    await until('window.__ce01Cleanup === true',10000);
    await evaluate('engine.requestQuit(); true');
    await until("window.__auditAudio.every(a=>a.state==='closed')",10000);
    console.log('CE01 RENDER PASS: '+cases.length+' continuous sequences, isolated CPU browser, bounded world effects and clean shutdown');
  } else if (flipMode) {
    const state=()=>evaluate("JSON.parse(window.__fateJSON)");
    const command=async value=>{
      await evaluate('window.__fateCommand='+JSON.stringify(JSON.stringify(value)));
      await until("window.__fateCommand === ''",10000);
    };
    const held=async(code,key,value,down)=>send('Input.dispatchKeyEvent',{type:down?'keyDown':'keyUp',key,code,windowsVirtualKeyCode:value,nativeVirtualKeyCode:value,modifiers:code==='AltLeft'&&down?1:0});
    for (const mode of ['base','HASTE_ELIXIR','TITAN_HEART']) {
      await command({op:'prepare'}); await key('KeyR','r',82);
      await until("JSON.parse(window.__fateJSON).runner?.elapsed > .15",10000);
      if(mode!=='base') await command({op:'doping',kind:mode});
      await held('AltLeft','Alt',18,true); await held('KeyD','d',68,true);
      await until("JSON.parse(window.__fateJSON).runner.flips === 1",2000);
      await new Promise(resolve=>setTimeout(resolve,50));
      await held('KeyD','d',68,false);
      await until("JSON.parse(window.__fateJSON).runner.flip_state === 'AIRBORNE'",2000);
      const air=await state(); assert.equal(air.runner.shots,0); assert.ok(air.runner.y>0);
      await held('AltLeft','Alt',18,true);
      await held('AltLeft','Alt',18,false);
      for (let tick=0;tick<100;tick++) {
        const sample=await state();
        if(sample.runner.landings===1)break;
        assert.equal(sample.status,'running','Alt fixture must stay in the active run');
        const correction=-sample.runner.x*3-sample.runner.vx;
        await held('KeyA','a',65,correction<-.15);await held('KeyD','d',68,correction>.15);
        await new Promise(resolve=>setTimeout(resolve,40));
      }
      await held('KeyA','a',65,false);await held('KeyD','d',68,false);
      const landing=await state();assert.equal(landing.runner.landings,1);assert.equal(landing.runner.flips,1);assert.equal(landing.status,'running');
      await key('KeyR','r',82);await until("JSON.parse(window.__fateJSON).ui === 'LOBBY'",10000);
      flipResults.push({mode,air,landing});
    }
    await command({op:'prepare'});await key('KeyR','r',82);
    await until("JSON.parse(window.__fateJSON).runner?.elapsed > .15",10000);
    await key('AltLeft','Alt',18);await until("JSON.parse(window.__fateJSON).runner.flip_state === 'AIRBORNE'",2000);
    await key('KeyR','r',82);await until("JSON.parse(window.__fateJSON).ui === 'LOBBY'",10000);
    await key('KeyR','r',82);await until("JSON.parse(window.__fateJSON).runner?.elapsed > .15",10000);
    const fresh=await state();assert.equal(fresh.runner.flip_state,'READY');assert.equal(fresh.runner.flips,0);assert.equal(fresh.runner.landings,0);assert.equal(fresh.runner.flip_held,false);
    assert.ok((await evaluate('window.__audioRms()')).some(value=>value>1e-5));
    await command({op:'shutdown'});await until('window.__fateCleanup === true',10000);
    console.log('WEB FLIP PASS: actual Alt + D, repeated Alt, base/haste/Titan, actual landing, R midair reset');
  } else if (fateMode) {
    const state=()=>evaluate("JSON.parse(window.__fateJSON)");
    const command=async value=>{
      await evaluate('window.__fateCommand='+JSON.stringify(JSON.stringify(value)));
      await until("window.__fateCommand === ''",10000);
    };
    const is=expression=>'!!window.__fateJSON && ('+expression.replaceAll('$','JSON.parse(window.__fateJSON)')+')';
    const capture=async name=>{
      const result=await send('Page.captureScreenshot',{format:'png'});
      fs.writeFileSync(path.join(output,name+'.png'),Buffer.from(result.data,'base64'));
    };
    for (const kind of ['guardian','tempest','miracle']) for (const input of ['Space','RMB']) {
      await command({op:'prepare'});
      await key('KeyR','r',82);
      await until(is("$.ui === 'RUNNING'"),10000);
      await until("document.pointerLockElement === document.querySelector('canvas')",10000);
      await command({op:'die',kind,reason:input==='RMB'?'fall':'health'});
      await until(is("$.ui === 'FATE' && $.offer_visible && $.seconds > 0"),10000);
      await until("document.pointerLockElement === null",10000);
      const offer=await state();
      assert.equal(offer.result_visible,false);
      assert.equal(offer.font_path,'res://assets/fonts/NotoSansKR.ttf');
      assert.equal(offer.korean_glyphs,true);
      assert.equal(offer.font_weight,400);
      assert.ok(offer.seconds<=5 && offer.seconds>0);
      await capture(kind+'-'+input+'-offer');
      const frozen=await state();
      assert.equal(frozen.runner.elapsed,offer.runner.elapsed);
      assert.equal(frozen.runner.distance,offer.runner.distance);
      if(input==='Space') await key('Space',' ',32); else await click(640,360,'right');
      await until(is("$.ui === 'RUNNING' && !!$.last_revive.awakening"),10000);
      await until("document.pointerLockElement === document.querySelector('canvas')",10000);
      const accepted=await state(), initial=accepted.last_revive;
      assert.equal(initial.awakening.id,kind);
      assert.equal(initial.x,0); assert.equal(initial.tps,1);
      assert.ok(Math.abs(initial.health_ratio-({guardian:.7,tempest:.6,miracle:1}[kind]))<1e-5);
      assert.deepEqual(initial.buffs,({guardian:{INVINCIBLE_STAR:4,GRAVITY_ANCHOR:6},tempest:{HASTE_ELIXIR:6,TITAN_HEART:5},miracle:{INVINCIBLE_STAR:3}}[kind]));
      assert.equal(accepted.uses,offer.uses+1);
      assert.ok(initial.chime>=0 && initial.burst>=0);
      if(kind==='miracle') assert.ok(initial.awakening.warp_m>0 && initial.distance<=1415);
      await until(is("$.runner.body_visible && $.tps_peak > 2"),2000);
      assert.equal((await state()).runner.cooldown,0,'Revive input must not also trigger a regular dash');
      await capture(kind+'-'+input+'-revived');
      const rms=await evaluate('window.__audioRms()');
      assert.ok(rms.some(x=>x>1e-5),'WebAudio must output nonzero samples');
      await until(is("$.runner.tps === 0 && Math.abs($.runner.camera_z) < .01"),5000);
      if(input==='Space') await key('Space',' ',32); else await click(640,360,'right');
      await until(is("$.runner.cooldown > 0"),2000);
      await until(is("$.runner.dash === 0"),2000);
      // Let the actual revive invincibility expire before the second lethal hit.
      await until(is("!('INVINCIBLE_STAR' in $.runner.buffs)"),7000);
      await command({op:'second_death'});
      await until(is("$.ui === 'RESULT' && $.status === 'failed'"),10000);
      const failed=await state();
      assert.equal(failed.uses,offer.uses+1); assert.equal(failed.offer_visible,false);
      assert.equal(failed.revive_count,accepted.revive_count);
      fateResults.push({kind,input,offer,initial,rms,failed});
      console.log('FATE WEB case PASS: '+kind+' / '+input);
    }
    await command({op:'prepare'}); await key('KeyR','r',82);
    await until(is("$.ui === 'RUNNING'"),10000);
    await command({op:'die',kind:'guardian'}); await until(is("$.ui === 'FATE'"),10000);
    const declined=await state(); await key('KeyR','r',82);
    await until(is("$.ui === 'RESULT'"),10000); assert.equal((await state()).uses,declined.uses);
    await command({op:'prepare'}); await key('KeyR','r',82);
    await until(is("$.ui === 'RUNNING'"),10000);
    await command({op:'die',kind:'guardian'}); await until(is("$.ui === 'FATE'"),10000);
    const timed=await state(); await until(is("$.ui === 'RESULT'"),10000);
    assert.equal((await state()).uses,timed.uses);
    assert.ok((await evaluate("window.__auditAudio.map(a=>a.state)")).includes('running'));
    await command({op:'shutdown'});
    await until('window.__fateCleanup === true',10000);
  } else if (courseMode || rarityMode) {
    const started = Date.now(), sections = new Set();
    const audioOutput={samples:0,nonzero_samples:0,peak:0,section_peaks:{}};
    if (rarityMode) {
      const initial=await evaluate('JSON.parse(window.__fateJSON)');
      assert.equal(initial.rarity.rerolls,3); assert.deepEqual(initial.rarity.hall,{});
      if(initial.render_audit.software) {
        assert.equal(initial.render_audit.scale,0.375,'CPU-only 3D pixel budget');
        assert.equal(initial.render_audit.shadow_mode,1,'CPU-only two-cascade shadows');
      }
      assert.equal(initial.rarity.hidden_text,'미확인\n???'); assert.equal(initial.rarity.hidden_tip,'미확인 인물');
      let candidate=initial.rarity.selected;
      for (let roll=0;roll<3;roll++) {
        const point=await evaluate('JSON.parse(window.__fateJSON).reroll_button'); await click(...point);
        await until('JSON.parse(window.__fateJSON).rarity.rerolls === '+(2-roll),10000);
        const next=await evaluate('JSON.parse(window.__fateJSON)');
        assert.notEqual(next.rarity.selected,candidate); assert.notEqual(next.rarity.tier,'SSSR');
        assert.ok(next.rarity.card.includes(next.rarity.tier)); candidate=next.rarity.selected;
      }
      const point=await evaluate('JSON.parse(window.__fateJSON).start_button'); await click(...point);
      rarityResult={initial,selected:candidate};
    } else await key('KeyR','r',82);
    await until("JSON.parse(window.__fateJSON).ui === 'RUNNING'",10000);
    await until("document.pointerLockElement === document.querySelector('canvas')",10000);
    await until('window.__continuousAudio.some(record=>record.stats)',10000);
    await evaluate('window.__resetAudioMeters(); true');
    let lastReport = 0;
    while(Date.now()-started < 900000) {
      if(errors.length) throw Error(errors.join('\n'));
      const state=await evaluate('JSON.parse(window.__fateJSON)');
      if(state.ui==='RESULT' || state.ui==='FATE') {courseResult=state;break;}
      // Observe sound during actual play; a single sample after the last clip may be silent.
      const levels=await evaluate('window.__audioRms()');
      const peak=Math.max(0,...levels), section=Object.keys(state.course_audit.visited).length-1;
      audioOutput.samples++;
      if(peak>1e-5) audioOutput.nonzero_samples++;
      audioOutput.peak=Math.max(audioOutput.peak,peak);
      audioOutput.section_peaks[section]=Math.max(audioOutput.section_peaks[section]||0,peak);
      if(Date.now()-lastReport>15000) {
        console.log('WEB COURSE '+state.runner.distance.toFixed(1)+'m / '+state.runner.elapsed.toFixed(2)+'s, HP '+state.runner.health_ratio.toFixed(3));
        lastReport=Date.now();
        fs.writeFileSync(path.join(output,'course-progress.json'),JSON.stringify(state,null,2));
      }
      for(const section of Object.keys(state.course_audit.visited)) if(!sections.has(section)) {
        sections.add(section);
        const shot=await send('Page.captureScreenshot',{format:'png'});
        fs.writeFileSync(path.join(output,'section-'+(Number(section)+1)+'.png'),Buffer.from(shot.data,'base64'));
      }
      await new Promise(resolve=>setTimeout(resolve,200));
    }
    assert.ok(courseResult,'Course must finish within 15 wall-clock minutes');
    if(rarityMode) {
      fs.writeFileSync(path.join(output,'trace.json'),await evaluate('window.__trace'));
      fs.writeFileSync(path.join(output,'render-steps.json'),await evaluate('window.__renderSteps'));
    }
    courseResult.wall_seconds=(Date.now()-started)/1000;
    courseResult.rms=await evaluate('window.__audioRms()');
    courseResult.audio_output=audioOutput;
    courseResult.continuous_audio=await evaluate('window.__continuousAudio');
    fs.writeFileSync(path.join(output,'course-result.json'),JSON.stringify(courseResult,null,2));
    await new Promise(resolve=>setTimeout(resolve,1500));
    const shot=await send('Page.captureScreenshot',{format:'png'});
    fs.writeFileSync(path.join(output,'course-result.png'),Buffer.from(shot.data,'base64'));
    assert.equal(courseResult.status,'cleared'); assert.equal(courseResult.ui,'RESULT');
    const audit=courseResult.course_audit;
    assert.equal(audit.length,1440); assert.ok(audit.first_distance<.3 && audit.first_distance>=0);
    assert.ok(audit.maximum_step<1,'No teleports or course skipping');
    assert.equal(Object.keys(audit.visited).length,3); assert.deepEqual(audit.checks,[]);
    assert.equal(audit.fate_used,false); assert.equal(audit.result.new_unlock,true);
    assert.equal(audit.persisted_hall_size,1); assert.equal(audit.hall_size,1);
    assert.ok(audit.group_probe_passed,'Zero and nonzero worker groups must complete');
    assert.equal(audit.audio.course_skips,0,'Whole-course generator underruns');
    assert.equal(audit.audio.voice_drops,0,'Whole-course dropped effect requests');
    assert.ok(audit.audio.clip_calls>100,'Whole-course effects must actually play');
    assert.ok(courseResult.runner.distance>=1440 && courseResult.runner.elapsed>150);
    for(const {stats} of courseResult.continuous_audio) {
      assert.ok(stats && stats.frames>stats.sample_rate*150,'Continuous output measured across the whole course');
      assert.equal(stats.clipped,0,'Actual WebAudio output must not clip');
      assert.ok(stats.nonzero/stats.frames>.995,'Continuous music must not starve between render frames');
      assert.ok(stats.longest_silence_ms<5,'No multi-millisecond output gaps hidden by sampled RMS');
    }
    assert.ok(courseResult.continuous_audio.length>0,'An actual output worklet must be attached');
    assert.ok(audioOutput.nonzero_samples>0,'Course audio must reach the actual WebAudio analyser');
    for(const section of ['0','1','2'])
      assert.ok(audioOutput.section_peaks[section]>1e-5,'Audible output required in section '+section);
    await key('KeyR','r',82);
    await until("JSON.parse(window.__fateJSON).ui === 'LOBBY'",10000);
    assert.equal((await evaluate('JSON.parse(window.__fateJSON)')).course_audit.hall_size,1);
    if (rarityMode) {
      assert.ok(courseResult.rarity.trait_boosts>0,'Actual successful attacks must activate the rarity trait');
      const saved=await evaluate('JSON.parse(window.__fateJSON).rarity');
      assert.equal(Object.keys(saved.hall).length,1);
      await evaluate('window.__fateCommand=JSON.stringify({op:"checkpoint"})');
      await until('window.__fateCleanup === true',10000);
      await evaluate('engine.requestQuit(); true');
      await until("window.__auditAudio.every(a=>a.state==='closed')",10000);
      await evaluate("window.__fateJSON=''; true");
      await send('Page.reload',{ignoreCache:true});
      await until("!!window.__fateJSON && JSON.parse(window.__fateJSON).ui === 'LOBBY'",90000);
      const restored=await evaluate('JSON.parse(window.__fateJSON).rarity');
      assert.deepEqual(restored.hall,saved.hall,'Full page reload restores the exact earned entry');
      assert.deepEqual(restored.shared,saved.shared,'Full page reload restores shared bonuses');
      assert.equal(restored.rerolls,3,'A genuinely new run gets its original three rerolls');
      await click(80,80);
      await until("window.__auditAudio.some(a=>a.state==='running')",10000);
      const point=await evaluate('JSON.parse(window.__fateJSON).start_button'); await click(...point);
      await until("JSON.parse(window.__fateJSON).runner?.elapsed > .15",10000);
      const second=await evaluate('JSON.parse(window.__fateJSON)');
      assert.deepEqual(second.rarity.shared,saved.shared);
      assert.ok(second.rarity.profile.hof_level>=1);
      await evaluate('window.__fateCommand=JSON.stringify({op:"fail"})');
      await until("JSON.parse(window.__fateJSON).ui === 'RESULT'",10000);
      const failed=await evaluate('JSON.parse(window.__fateJSON)');
      assert.equal(failed.status,'failed'); assert.equal(failed.rarity.result.bonus_delta,0);
      assert.deepEqual(failed.rarity.hall,saved.hall);
      await key('KeyR','r',82);await until("JSON.parse(window.__fateJSON).ui === 'LOBBY'",10000);
      rarityResult={...rarityResult,saved,restored,second,failed};
    }
    await evaluate('window.__fateCommand=JSON.stringify({op:"shutdown"})');
    await until('window.__fateCleanup === true',10000);
    console.log('WEB COURSE PASS: 1440m, all sections, fixed-step 60Hz physics, persisted reward, R lobby');
    if(rarityMode) console.log('RARITY WEB PASS: actual 3 rerolls, trait activation, earned save, full page reload, second run, failed run and clean exit');
  } else {
    await key('KeyR','r',82);
    await until("document.pointerLockElement === document.querySelector('canvas')",10000);
    await key('Space',' ',32);
    await new Promise(r=>setTimeout(r,250));
    await key('KeyR','r',82);
    await until("document.pointerLockElement === null",10000);
  }
  if(packageInputMode || process.argv.includes('--quit-engine')) {
    await evaluate('engine.requestQuit(); true');
    await until("window.__auditAudio.every(a=>a.state==='closed')",10000);
  }
  await new Promise(r=>setTimeout(r,1000));
  const after=await evaluate("window.__auditAudio.map(a=>a.state)");
  const threads=await evaluate("GODOT_THREADS_ENABLED");
  const sharedMemory=await evaluate("({isolated:crossOriginIsolated,sharedArrayBuffer:typeof SharedArrayBuffer})");
  assert.equal(threads,false);
  const report={browser:(await send('Browser.getVersion',{},null)).product,graphics,origin:'http://127.0.0.1:'+port,isolatedProfile:profile,threads,sharedMemory,inputLoop:!handsFreeMode,fateResults,flipResults,courseResult,rarityResult,before,after,errors,warnings,messages};
  fs.writeFileSync(path.join(output,'web-browser.json'),JSON.stringify(report,null,2));
  console.log(JSON.stringify({browser:report.browser,threads,sharedMemory,inputLoop:!handsFreeMode,before,after,errors,warnings}));
  assert.equal(errors.length,0,'Browser runtime errors');
  assert.equal(warnings.length,0,'Browser runtime warnings');
  console.log(saveConflictMode ? 'PACKAGED SAVE CONFLICT WEB PASS' : packageInputMode ? 'PACKAGED TAP/AIM WEB PASS' : ce08Mode ? 'CE08 WEB PASS: five weapons, flip, clutch, HUD and clean shutdown' : ce07Mode ? 'CE07 WEB PASS: calm, laser, cliff, simultaneous directions and clean exit' : ce06Mode ? 'CE06 WEB PASS: free look, contact, two rescues, shield framing, audio and clean shutdown' : ce05Mode ? 'CE05 WEB PASS: beam, cut, two empowered releases, clean shutdown' : ce04Mode ? 'CE04 WEB PASS: flight, visible latch, remote detonation and clean shutdown' : ce03Mode ? 'CE03 WEB PASS: three moving casts, impacts, HUD, TPS and clean shutdown' : ce02Mode ? 'CE02 WEB PASS: shield, core, actual HUD renders and clean shutdown' : comboMode ? 'COMBO WEB PASS: three HUD-on target choices, no desktop input' : knightHudMode ? 'KNIGHT HUD RENDER PASS: sword and shield motion, compositor frames and mirrored results' : rarityMode ? 'RARITY WEB COURSE AND CLEANUP PASS' : flipMode ? 'WEB FLIP AND CLEANUP PASS' : courseMode ? 'WEB COURSE AND CLEANUP PASS' : fateMode ? 'FATE WEB PASS: six keyboard/mouse revivals, three awakenings, repeated death denied, WebAudio output, isolated save cleanup' : 'MASTER-POLISH-06 WEB PASS: real click -> running WebAudio; single-thread; isolated browser save');
  await send('Browser.close',{},null);
} catch(error) {
  fs.writeFileSync(path.join(output,'web-browser-failure.json'),JSON.stringify({error:String(error),errors,warnings,messages},null,2));
  throw error;
} finally {
  if(ws)ws.close();
  if(chrome.exitCode===null)chrome.kill();
  server.closeAllConnections();
  await new Promise(resolve=>server.close(resolve));
}

