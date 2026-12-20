const assert = require('node:assert/strict');
const fs = require('node:fs');
const { JSDOM } = require('jsdom');
const read = f=>fs.readFileSync('Client/'+f,'utf8');
const dom = new JSDOM(read('index.html'),{url:'https://daisy.invalid/',runScripts:'outside-only'});
const w = dom.window;
const $ = s=>w.document.querySelector(s);
const click = s=>{assert.ok($(s),s);assert.ok(!$(s).disabled,s);$(s).click()};
w.scrollTo=()=>{};
w.structuredClone=structuredClone;
w.HTMLDialogElement.prototype.showModal=function(){this.open=true};
w.HTMLDialogElement.prototype.close=function(){this.open=false;this.dispatchEvent(new w.Event('close'))};
w.eval(read('data.js')+'\n'+read('app.js')+'\nwindow.api={practices,merge,validate,render};');
const saved = ()=>JSON.parse(w.localStorage.getItem('daisy.v1'));
function input(s,v){const el=$(s);el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}))}
assert.equal(w.api.practices.length,9);
for (const p of w.api.practices){
  click('[data-start="'+p.id+'"]');
  for(const [index,s] of p.steps.entries()){
    if(s.input!=='patterns')assert.ok($('[data-act=next]').disabled);
    if(s.input==='score')click('[data-score="0"]');
    if(s.input==='patterns')click('input[type=checkbox]');
    if(s.input==='text')input('textarea','Тест '+index+' <img src=x>');
    assert.equal($('#steps img'),null);
    if(index===1){
      click('[data-act=close]');
      click('[data-start="'+p.id+'"]');
      assert.equal(saved().entries[0].index,1);
    }
    click('[data-act=next]');
  }
  assert.equal(saved().entries[0].finished,true);
  click('[data-act=next]');
}
assert.equal(saved().entries.length,9);
click('[data-tab="1"]');
assert.equal(w.document.querySelectorAll('.grouping').length,9);
input('input[type=search]','прогноз радости');
assert.equal(w.document.querySelectorAll('.entry').length,1);
const old=saved();
click('[data-entry]');click('[data-act=delete]');click('#keep');
assert.equal(saved().entries.length,9);
click('[data-act=delete]');click('#remove');
assert.equal(saved().entries.length,8);
assert.equal(w.api.merge(saved(),old).entries.length,8);
assert.throws(()=>w.api.validate({version:1,entries:[{}],deleted:[]}));
click('[data-tab="2"]');click('[data-start="diary"]');click('[data-act=close]');
click('[data-tab="3"]');assert.ok($('#join'));
console.log('OK · nine web flows, resume, scores, sections, search, deletion, merge, HTML escaping');
