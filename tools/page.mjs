// Edit the page shared by HarmonyOS and iOS without opening the large model in an editor.
import {readFileSync,writeFileSync,mkdirSync,existsSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {Script,runInNewContext} from 'node:vm';
import {strict as assert} from 'node:assert';
const root = new URL('../',import.meta.url);
const input = new URL('harmonyos/entry/src/main/resources/rawfile/index.html',root);
const folder = new URL('scratch/page/',root);
const names = ['style.css','catalogue.js','lookup.js','reader.js','scanner.js'];
const marker = name=>'@@'+name+'@@';
function split(html) {
  const parts = {};
  let i=0;
  const template = html.replace(/<(style|script)>([\s\S]*?)<\/\1>/g,(_,tag,source)=>{
    const key = names[i++];
    parts[key] = source;
    return '<'+tag+'>'+marker(key)+'</'+tag+'>';
  });
  assert.equal(i,names.length,'Expected one stylesheet and four inline scripts');
  return {'index.html':template,...parts};
}
function join(parts) {
  return names.reduce((html,key)=>{
    assert.equal(html.split(marker(key)).length,2,'Missing or repeated marker for '+key);
    return html.replace(marker(key),()=>parts[key]);
  },parts['index.html']);
}
function check(html) {
  const parts=split(html);
  assert.equal(join(parts),html);
  for (const key of names.slice(1)) new Script(parts[key],{filename:key});
  const digest=createHash('sha256').update(parts['reader.js']).digest('hex');
  assert.equal(digest,'c070edcffdb56a33b8fd5e94ec113f2ce6af5c3927abb42414bb5b4b544a5d0d','Unexpected 1.5.4 reader');
  const rows=runInNewContext(parts['catalogue.js']+'\nCATALOG',{}, {timeout:2000});
  assert.equal(new Set(rows.map(x=>x.id)).size,rows.length,'Duplicate sample IDs');
  assert(rows.every(x=>x.id && x.name && Array.isArray(x.stock)));
  const resolve=runInNewContext(parts['catalogue.js']+'\n'+parts['lookup.js']+'\nresolve',{}, {timeout:2000});
  assert.equal(resolve('Cal-0','camera').common[0].id,'7061');
  assert.equal(resolve('Col-0','camera').common[0].id,'6909');
  assert.equal(resolve('6413 CS78819','camera').status,'high');
  assert.equal(resolve('5811 CS78819','camera').conflict,true);
  assert.equal(resolve('CIBC-5','camera').common.length,2);
  console.log('1.5.4 reader verified. Catalogue entries',rows.length);
}
const mode=process.argv[2]||'check';
const original=readFileSync(input,'utf8');
if(mode==='unpack'){
  assert(!existsSync(folder),'scratch/page already exists. Move your edits before unpacking again.');
  mkdirSync(folder,{recursive:true});
  for(const [name,source] of Object.entries(split(original)))writeFileSync(new URL(name,folder),source);
}else if(mode==='pack'){
  const page=join(Object.fromEntries(['index.html',...names].map(name=>[name,readFileSync(new URL(name,folder),'utf8')])));
  check(page);
  writeFileSync(input,page);
}else if(mode==='check')check(original);
else throw Error('Use check, unpack or pack.');
