import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import test from 'node:test';

// Source contracts only: no Godot, Chrome, sockets, native input or user saves.
const root = path.resolve(import.meta.dirname, '..');
const read = name => fs.readFileSync(path.join(root,name),'utf8').replace(/\r\n/g,'\n');
const walk = dir => fs.readdirSync(path.join(root,dir),{withFileTypes:true}).flatMap(entry =>
  entry.isDirectory() ? walk(dir+'/'+entry.name) : [dir+'/'+entry.name]);

test('real Web launch gate stops before files, server or browser, including headless modes', () => {
  const source=read('harness/web_smoke.mjs');
  const start=source.indexOf("if (process.env.G005_INPUT_ISOLATED !== '1')");
  const end=source.indexOf('const root =');
  assert.ok(start>=0 && start<end && end<source.indexOf('fs.mkdirSync'));
  assert.ok(end<source.indexOf('http.createServer') && end<source.indexOf('const chrome = spawn'));
  const gate=source.slice(start,end);
  for(const value of [undefined,'','0','true']) {
    const exit={}; const notices=[];
    assert.throws(()=>vm.runInNewContext(gate,{
      process:{env:{G005_INPUT_ISOLATED:value},exit(code){exit.code=code;throw exit;}},
      console:{error(message){notices.push(message);}}
    }),error=>error===exit && error.code===2);
    assert.equal(notices.length,1);
  }
  vm.runInNewContext(gate,{process:{env:{G005_INPUT_ISOLATED:'1'}},console:{error(){assert.fail('unexpected refusal');}}});
});

test('headless and passive game input share the only mouse-mode/focus writer', () => {
  const policy=read('scripts/core/input_policy.gd');
  assert.ok(policy.includes('DisplayServer.get_name() != "headless" and "--no-desktop-input" not in OS.get_cmdline_user_args()'));
  assert.ok(policy.includes('if enabled(): Input.mouse_mode = mode'));
  assert.ok(policy.includes('if enabled(): control.grab_focus()'));
  const direct=/Input\.mouse_mode\s*=(?!=)|\.grab_focus\(|\.warp_mouse\(|DisplayServer\.(mouse_set_mode|mouse_set_position|window_move_to_foreground)\(/;
  for(const file of walk('scripts').filter(name=>name.endsWith('.gd') && !name.endsWith('/input_policy.gd'))) {
    assert.doesNotMatch(read(file),direct,file);
  }
  for(const file of ['scripts/player/player.gd','scripts/ui/run_ui.gd','scripts/ui/fate_overlay.gd','scripts/ui/result_overlay.gd']) {
    assert.ok(read(file).includes('preload("res://scripts/core/input_policy.gd")'),file);
  }
});

test('background validation does not subscribe to or react to desktop focus', () => {
  const ui=read('scripts/ui/run_ui.gd');
  assert.ok(ui.includes('if InputPolicy.enabled():\n\t\tget_tree().root.focus_exited.connect'));
  for(const name of ['_focus_lost','_focus_gained']) {
    assert.ok(ui.includes('func '+name+'() -> void:\n\tif not InputPolicy.enabled(): return'));
  }
  assert.ok(ui.includes('state not in ["RUNNING", "FATE"] or not InputPolicy.enabled()'));
  for(const line of ui.split('\n').filter(line=>line.includes('gui_release_focus()'))) assert.ok(line.includes('if InputPolicy.enabled():'));
});

test('all native render/audio entry points require explicit desktop isolation', () => {
  const guard='if not preload("res://harness/native_input.gd").require_isolated_desktop(self): return';
  for(const name of ['render_smoke','flip_render','combat_render','visual_capture','visual08_capture','audio_audit','audio_latency']) {
    const source=read('harness/'+name+'.gd');
    const first=source.match(/func run\([^\n]*\)[^\n]*:\n([^\n]*)/);
    assert.equal(first?.[1].trim(),guard,name);
  }
  assert.ok(read('harness/rarity_render.gd').includes('if DisplayServer.get_name() != "headless" and not preload("res://harness/native_input.gd").require_isolated_desktop(self): return'));
  assert.ok(read('harness/rarity_ui_smoke.gd').includes('if native and not preload("res://harness/native_input.gd").require_isolated_desktop(scene_tree):'));
});

test('shared GUI helper refuses before dispatch and never warps or raises focus', () => {
  const helper=read('harness/native_input.gd');
  assert.doesNotMatch(helper,/\.warp_mouse\(|\.grab_focus\(/);
  assert.ok(helper.includes('if OS.get_environment("G005_INPUT_ISOLATED") == "1": return true'));
  assert.ok(helper.includes('tree.quit(2)\n\treturn false'));
  const click=helper.slice(helper.indexOf('static func click('));
  assert.ok(click.indexOf('if not require_isolated_desktop(tree)')<click.indexOf('push_input'));
});

test('fresh fallback report creates its directory and handles create/open/write errors', () => {
  const source=read('harness/flip_smoke.gd');
  const mkdir=source.indexOf('DirAccess.make_dir_recursive_absolute(folder)');
  const open=source.indexOf('var report := FileAccess.open(');
  assert.ok(mkdir>=0 && mkdir<open);
  assert.match(source.slice(mkdir,open),/if code != OK:[\s\S]*check\(false,/);
  assert.match(source.slice(open),/if report == null:\n\t\t\tcheck\(false,[\s\S]*\n\t\telse:\n\t\t\treport.store_string/);
  assert.ok(source.includes('"completed":failures.is_empty()'));
  assert.ok(source.includes('report.flush()\n\t\t\tcheck(report.get_error()==OK,'));
  assert.doesNotMatch(source,/FileAccess\.open\([^\n]*\)\.store_string/);
});

test('an aborted flip suite cannot silently turn into an aggregate PASS', () => {
  const flip=read('harness/flip_smoke.gd'); const smoke=read('harness/smoke.gd');
  assert.ok(flip.includes('var completed := false'));
  assert.ok(flip.includes('func run(tree:SceneTree)->PackedStringArray:\n\tcompleted = false'));
  assert.ok(flip.indexOf('completed = failures.is_empty()')>flip.indexOf('report.close()'));
  assert.ok(smoke.includes('failures.append_array(await flip.run(self))\n\tif not flip.completed:\n\t\tfailures.append('));
});

test('Linux browser preflight rejects hardware or synchronous readback before opening the game', () => {
  const source=read('harness/web_smoke.mjs');
  const start=source.indexOf("  if(process.platform === 'linux') {");
  const end=source.indexOf("  const target=await send('Target.createTarget'");
  assert.ok(start>0 && end>start);
  const gate=source.slice(start,end);
  const graphics={renderer:'ANGLE (Mesa, llvmpipe)',webgl:'enabled',compositing:'enabled'};
  const check=value=>vm.runInNewContext(gate,{process:{platform:'linux'},graphics:value,assert});
  check(graphics);
  for(const invalid of [
    {...graphics,renderer:'ANGLE (hardware)'},
    {...graphics,webgl:'enabled_readback'},
    {...graphics,compositing:'disabled_software'},
  ]) assert.throws(()=>check(invalid),assert.AssertionError);
});

test('CPU lighting detection never downgrades an unknown or hardware WebGL renderer', () => {
  const source=read('scripts/level/life_tunnel.gd');
  const match=source.match(/JavaScriptBridge\.eval\("""([\s\S]*?)"""\)/);
  assert.ok(match,'Exercise the same renderer predicate used by the level');
  const detect=(renderer,extension=true,context=true)=>vm.runInNewContext(match[1],{
    document:{getElementById(id){
      assert.equal(id,'canvas');
      return {getContext(kind){
        assert.equal(kind,'webgl2');
        return context ? {
          getExtension(name){assert.equal(name,'WEBGL_debug_renderer_info');return extension?{UNMASKED_RENDERER_WEBGL:1}:null;},
          getParameter(key){assert.equal(key,1);return renderer;}
        }:null;
      }};
    }}
  });
  for(const name of ['ANGLE (Mesa, llvmpipe (LLVM 20.1.2 256 bits))','ANGLE (Google, SwiftShader Device)','softpipe']) assert.equal(detect(name),true);
  for(const name of ['AMD Radeon 8060S','NVIDIA GeForce','Apple M2','WebKit WebGL','']) assert.equal(detect(name),false);
  assert.equal(detect('llvmpipe',false),false);
  assert.equal(detect('llvmpipe',true,false),false);
});