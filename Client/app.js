'use strict';
const $ = selector => document.querySelector(selector);
const esc = value => String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const get = id => practices.find(p=>p.id===id);
const session=$('#session'), deletion=$('#deletion'), page=$('#page');
const windows=!!window.chrome?.webview, epoch=978307200;
let blocked=false, tab=0, filter='Все', query='', current=null, busy=false;
let summary={},visible=new Map(),generation=0,searchTimer,saveTimer,dirty=false,saving=false;
let lastWrite=Promise.resolve(true);
const expanded=new Set(),limits=new Map(),requests=new Map();
function db(op,fields={}){
  return new Promise((resolve,reject)=>{
    if(blocked)return reject(Error());
    const ticket=crypto.randomUUID();
    requests.set(ticket,{resolve,reject});
    try{sendNative({action:'db',op,ticket,...fields})}
    catch(e){requests.delete(ticket);reject(e)}
  });
}
async function initialize(){
  try{
    const raw=localStorage.getItem('daisy.v1');
    const kinds=Object.fromEntries(practices.map(p=>[p.id,p.steps.length]));
    const legacy=raw===null?undefined:validate(JSON.parse(raw));
    if(await db('init',{kinds,legacy})!==true)throw Error();
    summary=await db('summary');
    if(raw!==null){
      if(localStorage.getItem('daisy.v1')!==raw)throw Error();
      localStorage.removeItem('daisy.v1');
    }
    render();
  }catch{fail()}
}
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
function validate(d){
  if(d?.version!==1||!Array.isArray(d.entries)||!Array.isArray(d.deleted)||!d.deleted.every(x=>uuid.test(x)))throw Error();
  const ids=new Set(d.deleted.map(x=>x.toUpperCase()));
  for(const e of d.entries){
    if(!uuid.test(e.id)||ids.has(e.id.toUpperCase())||!Number.isInteger(e.index)||!get(e.kind)?.steps[e.index]||
      !Number.isFinite(e.updated)||typeof e.finished!=='boolean'||!e.answers||typeof e.answers!=='object'||
      Array.isArray(e.answers)||Object.values(e.answers).some(x=>typeof x!=='string'))throw Error();
    ids.add(e.id.toUpperCase());
  }
  return d;
}
function fail(){
  blocked=true;
  const message='Дневник недоступен. Запись отключена, чтобы не потерять данные. Проверь свободное место и перезапусти приложение.';
  const alert=document.createElement('p');alert.setAttribute('role','alert');alert.textContent=message;
  if(session.open)$('#steps').prepend(alert);
  $('#error').hidden=false;$('#error').textContent=message;
}
const tabs=['Практики','Дневник','Справка','Синхронизация'];
const paths=['M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h7v7h-7z','M5 5Q5 3 8 3H20V21H8Q5 21 5 18Z M5 18Q5 16 8 16H20 M9 3V16','M21 12a9 9 0 1 1-18 0a9 9 0 1 1 18 0 M9 9a3 3 0 1 1 5 2l-2 2v1 M12 17v.2','M20 5V10H15 M20 10A8.3 8.3 0 0 0 4 9 M4 19V14H9 M4 14A8.3 8.3 0 0 0 20 15'];
const draft=p=>summary[p.id]?.draft;
const arrow='<span class="arrow" aria-hidden="true">›</span>';
function render(){
  generation++;clearTimeout(searchTimer);visible.clear();
  $('nav').innerHTML=tabs.map((t,i)=>'<button data-tab="'+i+'" class="'+(tab===i?'active':'')+'" aria-pressed="'+(tab===i)+'"><svg viewBox="0 0 24 24"><path d="'+paths[i]+'"/></svg>'+(i===3&&innerWidth<=750?'Связь':t)+'</button>').join('');
  $('#heading').innerHTML='<h1>'+tabs[tab]+'</h1>'+(tab<2?'<img src="cat.png" width="134" alt="">':'');
  if(tab===0){
    page.innerHTML='<div class="filters">'+['Все','Мысли','Действия','Общение'].map(f=>'<button data-filter="'+f+'" class="'+(f===filter?'active':'')+'">'+f+'</button>').join('')+'</div>'+
    practices.filter(p=>filter==='Все'||filter===p.category).map(p=>'<button class="practice" data-start="'+p.id+'"><span><b>'+p.title+'</b><small>'+(p.id==='diary'?'Взглянуть на ситуацию с другой стороны':p.subtitle)+'</small></span><span class="count">'+(draft(p)?'Шаг '+(draft(p).index+1):p.minutes+' мин')+'</span>'+arrow+'</button>').join('');
  }else if(tab===1){
    page.innerHTML='<input type="search" aria-label="Поиск по всем практикам" placeholder="Поиск по всем практикам" value="'+esc(query)+'"><div id="groups"></div>';
    $('input[type=search]').oninput=e=>{query=e.target.value;limits.clear();generation++;clearTimeout(searchTimer);searchTimer=setTimeout(groups,220)};groups();
  }else if(tab===2){
    page.innerHTML='<div class="stack"><p>Первый ответ сохраняет черновик. Открой раздел практики в дневнике, чтобы продолжить с того же шага.</p></div>'+
      practices.map(p=>'<details><summary>'+p.title+'</summary><p>'+p.guide+'</p>'+p.steps.map(s=>'<p><b>'+s.title+'</b><br>'+s.hint+'<small>'+s.example+'</small></p>').join('')+'<button class="link" data-start="'+p.id+'">К практике →</button></details>').join('')+
      '<details><summary>Ловушки мышления</summary>'+patterns.map(([n,d,x])=>'<p><b>'+n+'</b><br>'+d+'<small>'+x+'</small></p>').join('')+'</details><details><summary>О приложении и данных</summary><p>Дневник для самонаблюдения по мотивам книги Дэвида Бернса «Терапия настроения». Не заменяет помощь специалиста.</p><p>Тексты зашифрованы на устройстве. У приложения нет отдельного пароля. При потере ключа или очистке данных записи могут стать недоступны. Копии файла базы для восстановления недостаточно. Обмен с другим устройством запускается вручную. Для удаления открой запись и нажми «Удалить».</p></details>';
  }else syncPage();
}
async function groups(){
  const q=query.trim().toLowerCase(),request=++generation;
  const lists=[],items=new Map();
  try{
    for(const p of practices){
      const open=!!q||expanded.has(p.id),rows=[],limit=limits.get(p.id)||25;
      const scan=!!q&&!p.title.toLowerCase().includes(q);
      const info=summary[p.id];
      let count=scan?0:info.count,latest=scan?0:info.latest;
      if(open)for(let offset=0;offset<info.count&&(scan||rows.length<limit);offset+=25){
        const batch=await db('page',{kind:p.id,offset});
        if(request!==generation)return;
        for(const e of batch){
          if(scan){
            if(!Object.values(e.answers).some(v=>v.toLowerCase().includes(q)))continue;
            if(!count)latest=e.updated*1000;
            count++;
          }
          if(rows.length<limit){rows.push(e);items.set(e.id,e)}
        }
      }
      if(!q||count)lists.push({p,rows,count,latest,open});
    }
  }catch{fail();return}
  if(request!==generation||tab!==1)return;
  visible=items;
  lists.sort((a,b)=>b.latest-a.latest);
  $('#groups').innerHTML=lists.map(({p,rows,count,open})=>{
    return '<div class="grouping"><button class="group" data-group="'+p.id+'" aria-expanded="'+!!open+'"><b>'+p.title+(!open&&draft(p)?'<small>Есть черновик</small>':'')+'</b><span class="count">'+count+(q?'':open?'  ⌃':'  ⌄')+'</span></button>'+
      (open?rows.map(e=>'<button class="entry" data-entry="'+e.id+'"><span><small>'+new Date((e.updated+epoch)*1000).toLocaleString('ru-RU',{dateStyle:'medium',timeStyle:'short'})+(e.finished?'':' · Черновик')+'</small>'+esc((e.answers[p.steps[0].id]||p.title).slice(0,110))+'</span>'+arrow+'</button>').join('')+
      (rows.length<count?'<button class="link" data-more="'+p.id+'">Показать ещё</button>':'')+
      (!q?'<button class="link" data-start="'+p.id+'">'+(draft(p)?'Продолжить черновик':'+ Новая запись')+'</button>':''):'')+'</div>';
  }).join('')||'<p>Совпадений нет</p>';
}
function persist(op,fields){
  // The native bridge queues writes in order, even during pagehide.
  lastWrite=db(op,fields).then(()=>true,()=>{fail();return false});
  return lastWrite;
}
function flushDraft(closing=false){
  clearTimeout(saveTimer);
  if(!current||!dirty||blocked)return lastWrite;
  if(!Object.values(current.answers).some(a=>a.trim())){
    if(!closing||!current.updated)return lastWrite;
    dirty=false;
    return persist('delete',{id:current.id});
  }
  dirty=false;
  current.updated=Math.max(Date.now()-epoch*1000,Math.round(current.updated*1000)+1)/1000;
  current.revision=crypto.randomUUID().toUpperCase();
  return persist('put',{entry:current});
}
window.flushDraft=flushDraft;
document.addEventListener('visibilitychange',()=>{if(document.hidden)flushDraft()});
window.addEventListener('pagehide',()=>flushDraft());
async function finish(remove=false){
  if(saving||!current)return;
  saving=true;
  clearTimeout(saveTimer);
  $('#steps').inert=true;
  try{
    if(remove)dirty=false;
    if(!await (remove?persist('delete',{id:current.id}):flushDraft(true)))return;
    summary=await db('summary');
    current=null;dirty=false;
    session.close();
    $('#steps').replaceChildren();
    render();
  }catch{fail()}finally{saving=false;$('#steps').inert=false}
}
function start(entry){
  if(blocked||busy||saving||!entry)return;
  dirty=false;
  current=structuredClone(entry);
  stepView();session.showModal();
}
function stepView(){
  const e=current,p=get(e.kind),s=p.steps[e.index],value=e.answers[s.id]??'';
  const previous=p.steps.slice(0,e.index+(e.finished?1:0)).map(t=>'<p class="answer"><em>'+t.title+'</em><br>'+esc(e.answers[t.id]||'Пропущено')+'</p>').join('');
  let content='<div class="row"><b>'+p.title+'</b><button data-act="close" aria-label="Закрыть">Закрыть</button></div>';
  if(e.finished){
    content+='<h2>Запись сохранена</h2>';
    if(p.comparison)content+='<p>'+p.comparison+' · '+esc(e.answers.before)+' → '+esc(e.answers.after)+'</p>';
    if(p.id==='start')content+='<p>Удовольствие · '+esc(e.answers.joyBefore)+' → '+esc(e.answers.joyAfter)+'</p>';
    content+=previous;
  }else{
    content+='<details><summary>Как выполнять</summary><p>'+p.guide+'</p></details><small>Шаг '+(e.index+1)+' из '+p.steps.length+'</small><progress max="'+p.steps.length+'" value="'+(e.index+1)+'"></progress>';
    if(s.id===p.pauseAt)content+='<p>Время попробовать. Вернись к записи после занятия.<br><button data-act="close" class="link">Продолжить позже</button></p>';
    if(e.index)content+='<details><summary>Предыдущие ответы</summary>'+previous+'</details>';
    content+='<h2 id="question">'+s.title+'</h2><p>'+s.hint+'</p>';
    if(s.input==='text')content+='<textarea aria-labelledby="question" placeholder="Твой ответ">'+esc(value)+'</textarea><p class="hint">Пример · '+s.example+'</p>';
    if(s.input==='score')content+='<output>'+esc(value||'—')+'</output><input type="range" min="0" max="100" aria-labelledby="question" value="'+esc(value||50)+'"><div class="row score">'+[0,25,50,75,100].map(n=>'<button data-score="'+n+'">'+n+'</button>').join('')+'</div>';
    if(s.input==='patterns')content+=patterns.map(([n,d,x])=>'<label class="option"><input type="checkbox" value="'+n+'" '+(value.split('\n').includes(n)?'checked':'')+'><span><b>'+n+'</b><br>'+d+'<small>'+x+'</small></span></label>').join('');
  }
  content+='<footer class="row"><button class="link" data-act="delete">Удалить</button>'+(e.index&&!e.finished?'<button data-act="back">Назад</button>':'')+'<button class="primary" data-act="next"></button></footer>';
  $('#steps').innerHTML=content;session.scrollTop=0;updateFooter();
}
function updateFooter(){
  const e=current,p=get(e.kind),s=p.steps[e.index],value=e.answers[s.id]?.trim();
  const next=$('[data-act=next]');
  next.disabled=!e.finished&&!value&&s.input!=='patterns';
  next.textContent=e.finished?'Готово':e.index===p.steps.length-1?'Завершить':!value?'Пропустить':'Далее';
  $('[data-act=delete]').hidden=!e.updated&&!Object.values(e.answers).some(x=>x.trim());
}
function answer(value){
  const s=get(current.kind).steps[current.index];
  current.answers[s.id]=value;dirty=true;
  clearTimeout(saveTimer);saveTimer=setTimeout(()=>flushDraft(),350);
  updateFooter();
  if(s.input==='score'){$('output').textContent=value;$('input[type=range]').value=value}
}
session.oninput=e=>{
  const field=e.target;
  answer(field.type==='checkbox'?[...session.querySelectorAll(':checked')].map(x=>x.value).join('\n'):field.value);
};
session.oncancel=e=>{e.preventDefault();finish()};
$('#keep').onclick=()=>deletion.close();
$('#remove').onclick=()=>{deletion.close();finish(true)};
document.addEventListener('click',async event=>{
  const button=event.target.closest('button');
  if(!button||saving)return;
  const d=button.dataset;
  if(d.tab!==undefined){
    if(busy)stopLink();
    tab=+d.tab;render();scrollTo(0,0);
  }
  if(d.filter){filter=d.filter;render()}
  if(d.group&&!query.trim()){if(expanded.has(d.group))expanded.delete(d.group);else expanded.add(d.group);groups()}
  if(d.more){limits.set(d.more,(limits.get(d.more)||25)+25);groups()}
  if(d.start)start(draft(get(d.start))||{id:crypto.randomUUID().toUpperCase(),kind:d.start,index:0,answers:{},finished:false,updated:0});
  if(d.entry)start(visible.get(d.entry));
  if(d.score!==undefined)answer(d.score);
  if(d.act==='close')finish();
  if(d.act==='delete')deletion.showModal();
  if(d.act==='back'||d.act==='next'){
    if(current.finished){finish();return}
    if(d.act==='back')current.index--;
    else if(current.index+1===get(current.kind).steps.length)current.finished=true;
    else current.index++;
    saving=true;dirty=true;$('#steps').inert=true;
    if(await flushDraft())stepView();
    saving=false;$('#steps').inert=false;
  }
});
function sendNative(message){
  if(windows)window.chrome.webview.postMessage(JSON.stringify(message));
  else window.DaisyLink.send(JSON.stringify(message));
}
let ticket='';
async function refresh(){
  try{summary=await db('summary');if(!current&&tab!==3)render()}catch{fail()}
  finally{busy=false}
}
function stopLink(){sendNative({action:'cancel',ticket});ticket='';refresh()}
function syncPage(){
  page.innerHTML='<div class="stack"><p>Подключи оба устройства к одной доверенной сети Wi-Fi. Обмен разовый, без облака. На обоих устройствах нужна daisy 0.3 или новее.</p><p class="hint">Код открывает доступ ко всему дневнику. Используй его только на своих устройствах. Записи объединятся, удаления перенесутся. Для одной записи останется последняя правка.</p><div id="inputs">'+
    (windows?'<button id="host" class="primary">Создать код на 3 минуты</button>':'')+
    '<h3>Подключиться к компьютеру</h3><p>Введи полный код с экрана Mac или ПК.</p><input type="password" id="pair" placeholder="Одноразовый код" autocomplete="off"><button id="join" class="primary">Объединить дневники</button></div><p id="code" hidden></p><p id="status" role="status"></p><button id="stop" hidden>Остановить</button></div>';
  function begin(action){
    if(blocked||busy)return;
    const code=$('#pair').value.trim();$('#pair').value='';
    ticket=crypto.randomUUID();busy=true;
    $('#inputs').hidden=true;$('#stop').hidden=false;$('#status').textContent='Соединение…';
    try{sendNative({action,code,ticket})}catch{receiveLink({ticket,error:true})}
  }
  if(windows)$('#host').onclick=()=>begin('host');
  $('#join').onclick=()=>begin('join');
  $('#stop').onclick=()=>{stopLink();syncPage()};
}
function receiveLink(msg){
  const request=requests.get(msg.ticket);
  if(request){
    requests.delete(msg.ticket);
    if(msg.error)request.reject(Error());else request.resolve(msg.value);
    return;
  }
  if(!busy||msg.ticket!==ticket||tab!==3)return;
  if(msg.code){$('#code').hidden=false;$('#code').textContent=msg.code;$('#status').textContent='Ожидаю второе устройство…';return}
  ticket='';syncPage();
  $('#status').textContent=msg.ok?'Обмен завершён. Проверь результат на втором устройстве.':
    'Обмен прерван. Принятые изменения сохранены. Проверь код и доступ к сети, затем повтори подключение.';
  refresh();
}
window.receiveLink=receiveLink;
if(windows)window.chrome.webview.addEventListener('message',e=>receiveLink(e.data));
initialize();
