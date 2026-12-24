'use strict';
// Desktop WebKit UI smoke test, not an iPhone camera or signing test.
// Run with Node.js and Playwright after installing Playwright WebKit.
// node tests/ios-webkit.cjs [path/to/index.html]
const {webkit} = require('playwright');
const path = require('node:path');
const assert = require('node:assert/strict');
const html = process.argv[2] ? path.resolve(process.argv[2]) :
  path.resolve(__dirname,'../harmonyos/entry/src/main/resources/rawfile/index.html');
const origin = 'https://accessionscan.invalid/';
const bridge=path.resolve(__dirname,'../ios/AccessionScan/Bridge.js');
const policy="default-src 'none'; img-src data: blob:; script-src 'unsafe-inline' 'unsafe-eval' blob:; "+
  "worker-src blob:; style-src 'unsafe-inline'; connect-src data: blob:; form-action 'none'; base-uri 'none'";

// Windows Playwright WebKit lacks the worker canvas implemented on iOS.
// This test-only substitute handles the reader's copy and resize operations.
// It receives image pixels only and has no access to labels or predictions.
function installResizeAdapter() {
  if (typeof self.OffscreenCanvas === 'function') return;
  if (typeof self.ImageData !== 'function') self.ImageData = class {
    constructor(data,width,height){ Object.assign(this,{data,width,height}); }
  };
  self.OffscreenCanvas = class {
    constructor(width,height){
      this.width=width;
      this.height=height;
      this.data=new Uint8ClampedArray(width*height*4);
    }
    getContext(){return this;}
    putImageData(image){this.data.set(image.data);}
    getImageData(){return this;}
    drawImage(src,...args){
      const [sx,sy,sw,sh]=args.length===4?[0,0,src.width,src.height]:args;
      for(let y=0;y<this.height;y++){
        const v=sy+Math.max(0,(y+.5)*sh/this.height-.5);
        const y0=Math.floor(v),y1=Math.min(src.height-1,y0+1),dy=v-y0;
        for(let x=0;x<this.width;x++){
          const u=sx+Math.max(0,(x+.5)*sw/this.width-.5);
          const x0=Math.floor(u),x1=Math.min(src.width-1,x0+1),dx=u-x0;
          for(let k=0;k<4;k++){
            const row=i=>src.data[4*(i*src.width+x0)+k]*(1-dx)+src.data[4*(i*src.width+x1)+k]*dx;
            this.data[4*(y*this.width+x)+k]=row(y0)*(1-dy)+row(y1)*dy;
          }
        }
      }
    }
  };
}
async function prepare(page){
  if(process.platform==='win32'){
    await page.addInitScript(code=>{
      const create=URL.createObjectURL.bind(URL);
      URL.createObjectURL=blob=>create(blob.type==='text/javascript'?new Blob([code,blob],{type:blob.type}):blob);
    },'('+installResizeAdapter.toString()+')();\n');
  }
}

async function run(browser) {
  const page=await browser.newPage({
    viewport:{width:375,height:812},deviceScaleFactor:3,isMobile:true,hasTouch:true,
    reducedMotion:'reduce',serviceWorkers:'block'
  });
  page.setDefaultTimeout(10000);
  const errors=[],attempts=[];
  page.on('pageerror',e=>errors.push(e.message));
  // WebKit offline mode also disables local loads on Windows. Intercept the
  // app URL in memory and reject every other HTTP request before it can leave.
  await page.context().route(/^https?:/i,route=>{
    const r=route.request();
    if(r.url()===origin && r.isNavigationRequest() && r.frame()===page.mainFrame())
      return route.fulfill({path:html,contentType:'text/html; charset=utf-8',headers:{'Content-Security-Policy':policy}});
    attempts.push(r.url());
    return route.abort();
  });
  await prepare(page);
  await page.addInitScript(()=>{
    let generation=0,photo;
    window.sim={frames:0,starts:0,files:[]};
    function send(){
      const token=generation;
      setTimeout(()=>{
        if(token!==generation)return;
        if(!photo){
          const c=document.createElement('canvas');
          c.width=264;c.height=90;
          const g=c.getContext('2d');
          g.fillStyle='#f4efe7';g.fillRect(0,0,264,90);
          g.fillStyle='#111';g.font='47px Arial';g.textAlign='center';g.fillText('Cal-0',132,61);
          photo=c.toDataURL('image/jpeg',.88);
        }
        window.sim.frames++;
        window.liveFrame(photo,true);
      },25);
    }
    const receiver={
      appearance(active){window.sim.scanning=active;},
      startLive(){throw Error('Unexpected fallback to standard preview');},
      startSmooth(){generation++;window.sim.starts++;window.livePreviewMode('native');send();},
      setLiveCrop(...box){window.sim.box=box;},
      nextFrame:send,
      stopLive(){generation++;},
      exportCsv(name,csv){window.sim.files.push({name,csv});window.nativeResult({kind:'exported'});}
    };
    window.webkit={messageHandlers:{scanner:{postMessage({action,args}){
      if(!Object.hasOwn(receiver,action)||!Array.isArray(args))throw Error('Unexpected native request');
      receiver[action](...args);
    }}}};
  });
  await page.addInitScript({path:bridge});
  const tap=op=>page.locator('[data-do="'+op+'"]:visible').first().tap();
  async function layout(label){
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1&&
      [...document.querySelectorAll('dialog[open]')].every(d=>d.scrollWidth<=d.clientWidth+1)),
      label+' overflows horizontally');
  }
  await page.goto(origin);
  assert.deepEqual(await page.evaluate(()=>[innerWidth,innerHeight]),[375,812]);
  await layout('Home');
  await page.evaluate(async()=>{await readOffline.warm();});
  await tap('liveLaunch');
  try{
    await page.waitForFunction(()=>liveCard?.stable&&logOpen()?.count===1);
  }catch(e){
    console.error(await page.evaluate(()=>[liveFailure,liveCard?.raw,liveCard?.reason,window.sim.frames]));
    throw e;
  }
  await layout('Live');
  assert.deepEqual(await page.evaluate(()=>[liveCard.raw,liveCard.result.common[0].id,
    logRow(logOpen(),0).state,document.querySelector('#sessionCount').textContent]),
    ['Cal-0','7061','Check','1']);
  assert.ok(await page.evaluate(()=>{
    const {x,y,width,height}=document.querySelector('#liveTarget').getBoundingClientRect();
    const [left,top,w,h]=window.sim.box;
    return window.sim.scanning&&fastPreview&&window.sim.frames>=2&&Math.abs(width-innerWidth*.444)<1&&
      Math.abs(x-left*innerWidth)<1&&Math.abs(y-top*innerHeight)<1&&
      Math.abs(width-w*innerWidth)<1&&Math.abs(height-h*innerHeight)<1&&
      ['#holdLive','.stop-session','#sessionButton','.live-info'].every(css=>{
        const r=document.querySelector(css).getBoundingClientRect();
        return r.left>=0&&r.right<=innerWidth+1&&r.top>=0&&r.bottom<=innerHeight+1;
      });
  }),'Crop and live controls should fit the phone viewport');
  await tap('liveHold');
  const frozen=await page.evaluate(()=>window.sim.frames);
  await page.waitForTimeout(350);
  assert.equal(await page.evaluate(()=>window.sim.frames),frozen);
  await tap('liveHold');
  await page.waitForFunction(()=>liveCard?.stable&&window.sim.starts===2);
  assert.equal(await page.evaluate(()=>logOpen().count),1);
  await tap('sessionStop');
  await layout('Stopped session');
  assert.equal(await page.evaluate(()=>window.sim.scanning),false);
  await tap('sessionExport');
  const session=await page.evaluate(()=>window.sim.files[0]);
  assert.match(session.name,/\.csv$/i);
  assert.ok(session.csv.startsWith('\uFEFF')&&session.csv.includes('"Cal-0","Check"')&&
    session.csv.includes('"7061","Cal-0"'));
  await tap('sessionList');
  await layout('List picker');
  await page.locator('#listAll').check();
  await tap('sessionListSave');
  await tap('listCSV');
  const list=await page.evaluate(()=>window.sim.files[1]);
  assert.match(list.name,/\.csv$/i);
  assert.ok(list.csv.startsWith('\uFEFF')&&list.csv.includes('"Sample ID"')&&
    list.csv.includes('"7061","Cal-0"'));
  await page.reload();
  await tap('sessionHistory');
  await tap('sessionShow');
  assert.deepEqual(await page.evaluate(()=>[window.sim.starts,logCurrent().count,!!logCurrent().end,
    active().items.map(entry=>entry.id)]),[0,1,true,['7061']]);
  await tap('sessionExport');
  assert.equal(await page.evaluate(()=>window.sim.files[0].csv),session.csv);
  assert.deepEqual(errors,[]);
  assert.deepEqual(attempts,[]);
  console.log('PASS WebKit '+browser.version()+' / 375 × 812. Printed Cal-0 → 7061, iOS bridge and simulated native crop, pause, resume, stop, history, Select all, session and list CSV, reload, no outbound requests.');
  if(process.platform==='win32')console.log('Windows test uses a local origin and test-only canvas resize fallback. The test uses the bundled OCR models and catalogue.');
}
(async()=>{
  const browser=await webkit.launch({headless:true});
  try{await run(browser);}finally{await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
