const assert = require('node:assert/strict');
const fs = require('node:fs');
const { JSDOM } = require('jsdom');
const read = f=>fs.readFileSync('Client/'+f,'utf8');
const wait = (ms=0)=>new Promise(resolve=>setTimeout(resolve,ms));
function setup(raw,fail=false){
  const w = new JSDOM(read('index.html'),{url:'https://daisy.invalid/',runScripts:'outside-only'}).window;
  w.scrollTo=()=>{};
  w.structuredClone=structuredClone;
  w.HTMLDialogElement.prototype.showModal=function(){this.open=true};
  w.HTMLDialogElement.prototype.close=function(){this.open=false;this.dispatchEvent(new w.Event('close'))};
  w.localStorage.setItem('daisy.v1',raw);
  const rows=new Map(),commands=[];
  let kinds;
  w.DaisyLink={send(message){
    const req=JSON.parse(message);
    const {op,ticket,entry,kind,offset}=req;
    commands.push(req);
    let value=true;
    if(fail)return w.receiveLink({ticket,error:true});
    switch(op){
      case 'init':
        kinds=Object.keys(req.kinds);
        req.legacy?.entries.forEach(e=>rows.set(e.id,e));
        break;
      case 'summary':
        value=Object.fromEntries(kinds.map(kind=>{
          const list=[...rows.values()].filter(e=>e.kind===kind);
          return [kind,{count:list.length,latest:list[0]?.updated||0,draft:list.find(e=>!e.finished)}];
        }));
        break;
      case 'page':value=[...rows.values()].filter(e=>e.kind===kind).slice(offset,offset+25);break;
      case 'put':rows.set(entry.id,entry);break;
      case 'delete':rows.delete(req.id);break;
      default:throw Error('Unknown operation');
    }
    queueMicrotask(()=>w.receiveLink({ticket,value}));
  }};
  w.eval(read('data.js')+'\n'+read('app.js')+'\nwindow.api={practices,validate,render};');
  return {w,rows,commands};
}
(async()=>{
  const legacy=JSON.stringify({version:1,entries:[],deleted:[]});
  for(const raw of ['invalid',legacy]){
    const {w}=setup(raw,true);
    await wait();
    assert.equal(w.localStorage.getItem('daisy.v1'),raw);
    assert.ok(!w.document.querySelector('#error').hidden);
    w.close();
  }
  const {w,rows,commands}=setup(legacy);
  const $ = s=>w.document.querySelector(s);
  const click = async s=>{assert.ok($(s),s);assert.ok(!$(s).disabled,s);$(s).click();await wait()};
  function input(s,v){const el=$(s);el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}))}
  await wait();
  assert.equal(w.localStorage.getItem('daisy.v1'),null);
  assert.equal(w.api.practices.length,9);
  for (const p of w.api.practices){
    await click('[data-start="'+p.id+'"]');
    for(const [index,s] of p.steps.entries()){
      if(s.input!=='patterns')assert.ok($('[data-act=next]').disabled);
      if(s.input==='score')await click('[data-score="0"]');
      if(s.input==='patterns')await click('input[type=checkbox]');
      if(s.input==='text')input('textarea','Тест '+index+' <img src=x>');
      assert.equal($('#steps img'),null);
      if(index===1){
        await click('[data-act=close]');
        await click('[data-start="'+p.id+'"]');
        assert.equal([...rows.values()].at(-1).index,1);
      }
      await click('[data-act=next]');
    }
    assert.equal([...rows.values()].at(-1).finished,true);
    await click('[data-act=next]');
  }
  assert.equal(rows.size,9);
  await click('[data-tab="1"]');
  assert.equal(w.document.querySelectorAll('.grouping').length,9);
  assert.equal(commands.filter(x=>x.op==='page').length,0);
  input('input[type=search]','прогноз радости');
  await wait(270);
  assert.equal(w.document.querySelectorAll('.entry').length,1);
  await click('[data-entry]');await click('[data-act=delete]');await click('#keep');
  assert.equal(rows.size,9);
  await click('[data-act=delete]');await click('#remove');
  assert.equal(rows.size,8);
  assert.throws(()=>w.api.validate({version:1,entries:[{}],deleted:[]}));
  await click('[data-tab="2"]');await click('[data-start="diary"]');
  const before=commands.length;
  for(let i=0;i<50;i++)input('textarea','Текст '+i);
  await wait(390);
  assert.equal(commands.length-before,1);
  assert.equal(commands.at(-1).op,'put');
  input('textarea','');
  await w.flushDraft();
  input('textarea','Новый текст');
  await click('[data-act=close]');
  assert.equal(commands.filter(x=>x.op==='delete').length,1);
  assert.equal(w.localStorage.length,0);
  await click('[data-tab="3"]');assert.ok($('#join'));
  w.close();
  const entries=Array.from({length:60},(_,i)=>({id:require('node:crypto').randomUUID(),kind:'diary',index:0,answers:{event:'Тест '+i},finished:true,updated:i}));
  const paged=setup(JSON.stringify({version:1,entries,deleted:[]}));
  await wait();
  const doc=paged.w.document;
  for(const selector of ['[data-tab="1"]','[data-group="diary"]','[data-more]']){
    doc.querySelector(selector).click();
    await wait();
  }
  assert.equal(doc.querySelectorAll('.entry').length,50);
  paged.w.close();
  console.log('OK · nine web flows, resume, scores, paging, migration, search, delete, debounce, HTML escaping');
})().catch(err=>{console.error(err);process.exitCode=1});
