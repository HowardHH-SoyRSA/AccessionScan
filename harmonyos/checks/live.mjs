// Node 24, no device or network. Simulated OS camera and ArkWeb callbacks.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInContext } from 'node:vm';

const source = file => stripTypeScriptTypes(readFileSync(new URL(
  '../entry/src/main/ets/services/' + file + '.ets', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '').replace(/^export /gm, ''));
const tick = () => new Promise(resolve => setImmediate(resolve));
const deferred = () => Promise.withResolvers();
let opened = 0, released = 0, maps = 0, packers = 0, outputs = 0, sessions = 0, receivers = 0;
let allow = true, requests = 0, permissionGate, rotate = 0, lastRotation = 0;
let time = 1000, timer = 0, badPixels = false, shotFailed = false, err, onArrival, encoded = 0;
let sendGate, bufferGate, frameCount = 0, focus = 0, nextInside = false, chunkStop = false;
const timers = new Map(), received = [], errors = [];
const web = createContext({ window: {
  liveFrame: url => { received.push(url); if (nextInside) bridge.nextFrame(); },
  liveError: msg => errors.push(msg)
}});
const controller = {
  async runJavaScript(code) {
    assert.ok(code.length < 100000);
    runInContext(code, web);
    if (sendGate && code.startsWith('window.__liveParts=')) await sendGate.promise;
    if (chunkStop && code.startsWith('window.__liveParts=')) bridge.stopLive();
    return '';
  }
};
const cap = (fmt, w, h) => ({format:fmt, size:{width:w,height:h}});
const dev = {cameraPosition:1, cameraType:0, cameraOrientation:90};
const profiles = [cap(0,1280,720),cap(3,640,480),cap(3,1920,1080),cap(3,1280,720)];
const manager = {
  getSupportedCameras: () => [{cameraPosition:2,cameraType:0},dev],
  getSupportedOutputCapability(d) {assert.equal(d,dev);return {previewProfiles:profiles}},
  createCameraInput() {
    return {on(){}, async open(){opened++;assert.equal(opened,1)}, async close(){opened--}};
  },
  createPreviewOutput(p,surface) {
    assert.equal(p,profiles[3]);assert.equal(surface,'surface');outputs++;
    return {on(){},getPreviewRotation(degrees){
      assert.equal(degrees,rotate*90);
      return (90+degrees)%360;
    },async release(){outputs--}};
  },
  createSession() {
    sessions++;
    return {on(name,f){err=f},beginConfig(){},addInput(){},addOutput(){},
      async commitConfig(){if(shotFailed)throw Error('occupied')},async start(){},
      isFocusModeSupported:()=>true,setFocusMode(){focus++},
      async stop(){},async release(){sessions--}
    };
  }
};
const payload = Buffer.alloc(170000, 42);
const context = createContext({
  Date:{now:()=>time},
  setTimeout(fn,ms){timers.set(++timer,{fn,ms});return timer},
  clearTimeout(id){timers.delete(id)},
  display:{getDefaultDisplaySync:()=>({rotation:rotate})},
  abilityAccessCtrl:{createAtManager:()=>({async requestPermissionsFromUser(c,perms) {
    requests++;assert.deepEqual(Array.from(perms),['ohos.permission.CAMERA']);
    if (permissionGate) await permissionGate.promise;
    return {authResults:[allow ? 0 : -1]};
  }})},
  camera:{
    CameraType:{CAMERA_TYPE_DEFAULT:0},CameraPosition:{CAMERA_POSITION_BACK:1},
    CameraFormat:{CAMERA_FORMAT_YUV_420_SP:3},SceneMode:{NORMAL_PHOTO:1},
    FocusMode:{FOCUS_MODE_CONTINUOUS_AUTO:1},getCameraManager:()=>manager
  },
  image:{
    ComponentType:{JPEG:4},ImageFormat:{JPEG:2000},PixelMapFormat:{NV21:8,RGBA_8888:3},
    createImageReceiver(size,format,capacity) {
      assert.equal(size.width,1280);assert.equal(format,2000);assert.ok(capacity>=3);
      receivers++;
      return {async getReceivingSurfaceId(){return 'surface'},
        on(name,fn){onArrival=fn}, off(){onArrival=undefined},async release(){receivers--},
        async readLatestImage(){
          frameCount++;
          return {size:{width:2,height:2},async getComponent(type){
            assert.equal(type,4);
            if(bufferGate)await bufferGate.promise;
            return {rowStride:4,byteBuffer:new Uint8Array(badPixels?[1,2]:[1,2,0,0,3,4,0,0,5,6,0,0]).buffer};
          },async release(){released++}};
        }
      };
    },
    async createPixelMap(bytes,opts){
      assert.deepEqual([...new Uint8Array(bytes)],[1,2,3,4,5,6]);
      assert.equal(opts.srcPixelFormat,8);
      maps++;
      lastRotation=0;
      return {async rotate(n){lastRotation=n},async release(){maps--}};
    },
    createImagePacker(){
      packers++;
      return {async packToData(){encoded++;return payload.buffer},async release(){packers--}};
    }
  },
  util:{Base64Helper:class {encodeToStringSync(a){return Buffer.from(a).toString('base64')}}}
});
const Bridge=runInContext(source('LiveCamera')+'\n'+source('NativeBridge')+'\nNativeBridge',context);
const bridge=new Bridge(controller,()=>({}));
async function frame() {time+=90;onArrival();await tick()}
async function idle() {
  await tick();
  assert.deepEqual([opened,maps,packers,outputs,sessions,receivers,timers.size],[0,0,0,0,0,0,0]);
  assert.equal(frameCount,released);
  assert.equal(web.window.__liveParts,undefined);
}
allow=false;bridge.startLive();await idle();assert.match(errors.pop(),/Allow camera/);
allow=true;permissionGate=deferred();bridge.startLive();await tick();bridge.stopLive();
permissionGate.resolve();await idle();permissionGate=undefined;
shotFailed=true;bridge.startLive();await idle();assert.match(errors.pop(),/unavailable/);
shotFailed=false;
bridge.startLive();await tick();assert.equal(opened,1);assert.equal(focus,1);
await frame();assert.equal(received.pop(),'data:image/jpeg;base64,'+payload.toString('base64'));
assert.equal(lastRotation,90);
await frame();assert.equal(encoded,1);
bridge.nextFrame();bridge.nextFrame();rotate=2;await frame();assert.equal(lastRotation,270);
await frame();assert.equal(encoded,2);
nextInside=true;rotate=1;bridge.nextFrame();await frame();await frame();assert.equal(encoded,4);
onArrival();await tick();assert.equal(encoded,4); // throttled
nextInside=false;
bufferGate=deferred();onArrival();await tick();time+=100;onArrival();await tick();
bridge.hide();bridge.startLive();bufferGate.resolve();bufferGate=undefined;
await idle();assert.equal(encoded,4);
bridge.show();bridge.startLive();await tick();err();await idle();assert.match(errors.pop(),/unavailable/);
bridge.startLive();await tick();badPixels=true;await frame();await frame();await frame();
await idle();badPixels=false;assert.match(errors.pop(),/interrupted/);
bridge.startLive();await tick();chunkStop=true;await frame();await idle();
chunkStop=false;assert.equal(received.length,3);
bridge.startLive();await tick();assert.equal(timers.get(timer).ms,7000);
timers.get(timer).fn();await idle();assert.match(errors.pop(),/interrupted/);
bridge.startLive();await tick();await frame();assert.equal(timers.get(timer).ms,30000);
timers.get(timer).fn();await idle();assert.match(errors.pop(),/paused/);
// A burst while a buffer is held must drain the newest queued frame.
bridge.startLive();await tick();bufferGate=deferred();
const initial=frameCount;
await frame();onArrival();onArrival();onArrival();
assert.equal(frameCount,initial+1);
bufferGate.resolve();bufferGate=undefined;await tick();
assert.equal(frameCount,initial+2);bridge.stopLive();await idle();
// Stop must free the camera even while the background Web page is suspended.
bridge.startLive();await tick();sendGate=deferred();await frame();
bridge.hide();await idle();sendGate.resolve();sendGate=undefined;await idle();
bridge.show();bridge.startLive();await tick();bridge.stopLive();bridge.startLive();await tick();
assert.equal(opened,1);bridge.detach();await idle();assert.equal(errors.length,0);
const before=requests;bridge.startLive();await tick();assert.equal(requests,before);
console.log('Live camera simulations passed. Permissions, failed startup, rotation, stride, backpressure, chunks, stop/restart, errors, idle timeout and cleanup.');

// Dual-output preview and physical crop tests. All pixel planes are synthetic.
const Preview = runInContext('PreviewSurface', context);
const uv = runInContext('compactNV21', context);
const directRects = [], directRotations = [], timing = [];
const surface = {
  getXComponentSurfaceId: () => 'direct',
  setXComponentSurfaceRotation({lock}) {assert.equal(lock,true)},
  setXComponentSurfaceRect({surfaceWidth:w,surfaceHeight:h}) {directRects.push([w,h])}
};
const geometry = new Preview();
const region = (angle) => {
  const r = geometry.region(1280,720,angle);
  return [r.x,r.y,r.size.width,r.size.height];
};
geometry.resize(surface,360,640);
geometry.configure(1280,720,90);
geometry.crop(.25,0,.5,.25);
assert.deepEqual(region(90),[0,180,320,360]);
assert.deepEqual(region(270),[960,180,320,360]);
geometry.resize(surface,640,360);
geometry.configure(1280,720,0);
assert.deepEqual(region(0),[320,0,640,180]);
assert.deepEqual(region(180),[320,540,640,180]);
geometry.resize(surface,360,360);
geometry.crop(0,0,1,1);
assert.deepEqual(directRects.at(-1),[640,360]);
assert.deepEqual(region(0),[280,0,720,720]);
geometry.configure(1280,720,90);
assert.deepEqual(directRects.at(-1),[360,640]);
assert.deepEqual(region(90),[280,0,720,720]);
geometry.crop(0,0,0,0);
assert.equal(geometry.region(1280,720,90),undefined);
const strided = new Uint8Array(10*6).map((_,i)=>i);
const packed = uv({byteBuffer:strided.buffer,rowStride:10},8,4,{x:2,y:2,size:{width:4,height:2}});
assert.deepEqual([...new Uint8Array(packed)],[22,23,24,25,32,33,34,35,52,53,54,55]);

let unsupported=false, delayed=false, directStart, lastFrameCropped=false, lastSize, trace=[];
const standardOutput=manager.createPreviewOutput;
const standardSession=manager.createSession;
const standardReceiver=context.image.createImageReceiver;
const standardMap=context.image.createPixelMap;
const select=()=>{trace=[];smooth.startSmooth()};
context.hilog={info(...args){timing.push(args.slice(2).join(' '))}};
web.window.livePreviewMode = mode => trace.push(mode);
web.window.liveFrame = (url,cropped=false) => {
  trace.push('frame');
  lastFrameCropped=cropped;
  assert.equal(url,'data:image/jpeg;base64,'+payload.toString('base64'));
};
manager.createPreviewOutput = function(p,id) {
  if(id!=='direct')return standardOutput(p,id);
  outputs++;
  return {
    screen:true,
    on(event,fn){if(event==='frameStart')directStart=fn},
    setPreviewRotation(angle,lock){assert.equal(lock,true);directRotations.push(angle)},
    async release(){outputs--}
  };
};
manager.createSession = function(){
  const session=standardSession();
  let screen=false;
  session.addOutput=o=>{if(o.screen)screen=true};
  session.commitConfig=async()=>{if(screen && unsupported) throw Error('no two streams')};
  session.start=async()=>{if(screen && !delayed) directStart()};
  return session;
};
context.image.createImageReceiver = function(...args){
  const r=standardReceiver(...args);
  r.readLatestImage=async()=>{
    frameCount++;
    return {size:{width:64,height:36},async getComponent(){
      return {rowStride:80,byteBuffer:new Uint8Array(80*54).fill(3).buffer};
    },async release(){released++}};
  };
  return r;
};
context.image.createPixelMap = async(bytes,opts)=>{
  lastSize=[opts.size.width,opts.size.height];
  assert.equal(bytes.byteLength,lastSize[0]*lastSize[1]*1.5);
  maps++;return {async rotate(){},async release(){maps--}};
};
const smooth=new Bridge(controller,()=>({applicationInfo:{debug:true}}));
rotate=0;
smooth.layout(surface,360,640);
smooth.setLiveCrop(.25,0,.5,.25);
select();await tick();
assert.deepEqual(trace,['native']);assert.equal(outputs,2);
assert.equal(directRotations.at(-1),90);
await frame();assert.deepEqual(trace,['native','frame']);
assert.equal(lastFrameCropped,true);assert.deepEqual(lastSize,[16,20]);
time+=10100;await frame();
assert.equal(trace.length,2);
assert.ok(timing.some(t=>t.includes('receiver_fps=')&&t.includes('sent_fps=')));
smooth.nextFrame();smooth.setLiveCrop(0,0,0,0);await frame();
assert.equal(lastFrameCropped,false);assert.deepEqual(lastSize,[64,36]);
smooth.setLiveCrop(.25,0,.5,.25);
smooth.layout(surface,640,360);rotate=3;smooth.nextFrame();await frame();
assert.equal(directRotations.at(-1),0);assert.deepEqual(lastSize,[32,10]);
smooth.stopLive();await idle();
unsupported=true;select();await tick();
assert.deepEqual(trace,['standard']);assert.equal(outputs,1);
await frame();assert.equal(lastFrameCropped,false);assert.deepEqual(lastSize,[64,36]);
smooth.stopLive();await idle();
unsupported=false;delayed=true;select();await tick();await frame();
assert.deepEqual(trace,[]);timers.get(timer).fn();await tick();
assert.deepEqual(trace,['standard']);assert.equal(outputs,1);
smooth.stopLive();await idle();
allow=false;const requestsBefore=requests;select();await idle();
assert.equal(requests,requestsBefore+1);assert.match(errors.pop(),/Allow camera/);
allow=true;delayed=false;select();await tick();smooth.startLive();await tick();
assert.deepEqual(trace,['native','standard']);assert.equal(outputs,1);
smooth.hide();await idle();assert.equal(errors.length,0);
console.log('Dual output, rejected profiles, first exposure, single-stream restart, normalized viewport crops, NV21 row padding and timing counters passed.');

