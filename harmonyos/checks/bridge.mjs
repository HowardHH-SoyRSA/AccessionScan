// Standalone contract and configuration test. No Huawei SDK, device, images or network are used.
import { readFileSync, existsSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';
import assert from 'node:assert/strict';
const root = new URL('../', import.meta.url);
const at = rel => new URL(rel, root);
const file = rel => readFileSync(at(rel), 'utf8');
const obj = rel => JSON.parse(file(rel));
const main = 'entry/src/main/';
const app = obj('AppScope/app.json5').app;
assert.equal(app.bundleName, 'org.accessionscan.lab');
const module = obj(main + 'module.json5').module;
assert.deepEqual(module.requestPermissions.map(p => p.name), ['ohos.permission.CAMERA']);
assert.equal(module.requestPermissions[0].usedScene.when, 'inuse');
assert.equal(app.versionCode,1050004);
assert.ok(obj(main + 'resources/base/element/string.json').string.some(v => '$string:'+v.name === module.requestPermissions[0].reason));
for (const rel of ['hvigor/hvigor-config.json5','oh-package.json5','entry/oh-package.json5',
  'entry/build-profile.json5','build-profile.json5','AppScope/resources/base/element/string.json',
  main + 'resources/base/element/color.json']) obj(rel);
assert.ok(existsSync(at(main + module.abilities[0].srcEntry.slice(2))));
assert.ok(existsSync(at('AppScope/resources/base/media/scan_leaf.svg')));
const src = obj(main + 'resources/base/profile/main_pages.json').src[0];
const page = file(main + 'ets/' + src + '.ets');
assert.ok(page.includes("$rawfile('index.html')"));
assert.ok(page.includes(".fileAccess(false)"));
assert.ok(page.includes(".onLoadIntercept("));
assert.ok(page.includes("methodList: ['pick', 'exportCsv', 'startLive', 'stopLive', 'nextFrame', 'startSmooth', 'setLiveCrop']"));
const raw = main + 'resources/rawfile/index.html';
if (!process.argv.includes('--scaffold')) {
  const doc = file(raw);
  for(const hook of ['liveLaunchBar','logExportGroups','logClearHistory','confirmGuard','startListPicker','saveListSelection','countListSamples'])assert.ok(doc.includes('function '+hook));
  assert.ok(doc.includes('AccessionNative') && doc.includes('nativeResult') && doc.includes('nativeBack'));
}
const service = name => stripTypeScriptTypes(file(main+'ets/services/'+name+'.ets')
  .replace(/^import .*$/gm,'').replace(/^export /gm,''));
const script = service('LiveCamera') + '\n' + service('LabelReader') + '\n' + service('NativeBridge') + '\nNativeBridge';
let cancel=false, large=false, throwOnImage=false, bytes=[], chosen='', removed=0, open=0, live=0;
const ctx = {
  fileIo: {
    OpenMode:{ READ_ONLY:1, CREATE:2, READ_WRITE:4, TRUNC:8 },
    open: async () => ({fd: ++open}), close: async () => {open--},
    unlink: async () => {removed++},
    write: async (_,buffer) => {const head=new Uint8Array(buffer).slice(0,3);bytes.push(...head);return head.length}
  },
  fileUri: {getUriFromPath: p => 'sandbox://' + p},
  camera: {CameraPosition:{CAMERA_POSITION_BACK:1}},
  cameraPicker: {PickerMediaType:{PHOTO:1},pick:async (c,m,p) =>
    ({resultCode:cancel ? -1:0, resultUri:p.saveUri})},
  photoAccessHelper: {
    PhotoSelectOptions:class {}, PhotoViewMIMETypes:{IMAGE_TYPE:1},
    PhotoViewPicker:class {async select(){ return {photoUris:cancel ? []:['picked://one']} }}
  },
  image:{
    PropertyKey:{ORIENTATION:1}, PixelMapFormat:{RGBA_8888:1},
    createImageSource(){
      live++;
      return {
        getImageInfo:async () => ({size:{width:3840,height:2880}}),
        getImageProperty:async () => 'Right-top',
        release:async () => {live--},
        async createPixelMap(opts){
          assert.equal(opts.desiredSize.width,1920);
          live++;
          return {
            getImageInfo:async () => ({size:opts.desiredSize}),scale:async () => {},
            rotate:async angle => assert.equal(angle,90),release:async ()=>{live--}
          }
        }
      }
    },
    createImagePacker(){return {packToData:async (_, opts)=>{assert.equal(opts.quality,90);return large?new Uint8Array(500000).fill(42).buffer:new Uint8Array([1,2,3]).buffer},release:async()=>{}}}
  },
  picker:{
    DocumentViewPicker:class {async save(opts){chosen=opts.newFileNames[0];return cancel?[]:['picked://csv']}},
    DocumentSaveOptions:class {}
  },
  util:{
    TextEncoder:class {encodeInto(s){return new TextEncoder().encode(s)}},
    Base64Helper:class {encodeToStringSync(a){return Buffer.from(a).toString('base64')}}
  }
};
const NativeBridge=runInNewContext(script,ctx);
const inbox=[];
const window={nativeResult:r=>inbox.push(r)};
const bridge = new NativeBridge({
  async runJavaScript(code){
    if(throwOnImage && code.includes('data:image')) throw Error('large preview');
    assert.ok(code.length<100000);
    runInNewContext(code,{window});
    return '';
  }
},()=>({cacheDir:'cache'}));
async function event(call,kind){
  call();
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(inbox.length,1);
  assert.equal(open,0);
  assert.equal(live,0);
  const item=inbox.pop();
  assert.equal(item.kind,kind);
  return item;
}
const result=await event(()=>bridge.pick('camera'),'read');
assert.equal(result.text,'');
assert.equal(result.image,'data:image/jpeg;base64,AQID');
assert.equal(removed,1);
large=true;
const joined=await event(()=>bridge.pick('album'),'read');
assert.equal(joined.image,'data:image/jpeg;base64,'+Buffer.alloc(500000,42).toString('base64'));
assert.equal(window.__labelParts.length,0);
throwOnImage=true;
assert.ok((await event(()=>bridge.pick('album'),'error')).message);
throwOnImage=false;
large=false;
cancel=true;
await event(()=>bridge.pick('camera'),'cancel');
assert.equal(removed,2);
await event(()=>bridge.pick('album'),'cancel');
await event(()=>bridge.exportCsv('list.csv','abc'),'cancel');
assert.equal(bytes.length,0);
cancel=false;
const rows='\ufeffID,Name\r\n6413,Ull3-4\r\n7,Ö测试';
await event(()=>bridge.exportCsv('list.csv',rows),'exported');
assert.equal(chosen,'list.csv');
assert.equal(Buffer.from(bytes).toString('utf8'),rows);
await event(()=>bridge.exportCsv('苗盘 2.csv',rows),'exported');
assert.equal(chosen,'苗盘 2.csv');
await event(()=>bridge.exportCsv('../unsafe.csv','ID'),'exported');
assert.equal(chosen,'AccessionScan.csv');
await event(()=>bridge.pick('unknown'),'error');
console.log('Configuration, capture, cancellation, chunked photo transport, failure handling and UTF-8 export mocks passed.');
