const $=q=>document.querySelector(q),$$=q=>[...document.querySelectorAll(q)],root=document.documentElement,body=document.body,content=$('#content'),input=$('#query');
const paths={grid:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',side:'M3 4h18v16H3zM9 4v16',menu:'M3 6h18M3 12h18M3 18h18',close:'M5 5l14 14M19 5 5 19',search:'M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0ZM16 16l5 5',moon:'M20.8 14a9 9 0 0 1-11-11 9.1 9.1 0 1 0 11 11Z',sun:'M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0ZM12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5',palette:'M12 3a9 9 0 1 0 0 18c2 0 2-2 1-3.2-1-1.5 0-3 1.7-3H17c6 0 5-11.8-5-11.8ZM7 12h.6M9 8h.6M14 7h.6M17 10h.6',clock:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0ZM12 7v5l4 2',right:'M9 5l7 7-7 7',down:'M5 9l7 7 7-7',left:'M15 5l-7 7 7 7',book:'M4 4h6a2 2 0 0 1 2 2v14a2 2 0 0 0-2-2H4zM20 4h-6a2 2 0 0 0-2 2v14a2 2 0 0 1 2-2h6z',audio:'M4 14v-2a8 8 0 0 1 16 0v2M4 14h3v6H5a1 1 0 0 1-1-1zM20 14h-3v6h2a1 1 0 0 0 1-1z',text:'M4 7V4h16v3M12 4v16M9 20h6',mark:'M6 3h12v18l-6-5-6 5z',sync:'M4 11a8 8 0 0 1 14-4l2 2M20 4v5h-5M20 13a8 8 0 0 1-14 4l-2-2M4 20v-5h5',wifi:'M2 9a15 15 0 0 1 20 0M5.5 12.8a10 10 0 0 1 13 0M9 16.4a5 5 0 0 1 6 0M12 20h.01',folder:'M3 5h6l2 3h10v11H3z',tools:'M5 4v6M5 14v6M12 4v10M12 18v2M19 4v3M19 11v9M3 12h4M10 16h4M17 9h4',arrow:'M5 19 19 5M6 5h13v13',fold:'M6 3l6 6 6-6M6 21l6-6 6 6',unfold:'M6 9l6-6 6 6M6 15l6 6 6-6',plus:'M4 12h16M12 4v16',minus:'M4 12h16',fit:'M9 4H4v5m11-5h5v5M4 15v5h5m6 0h5v-5',info:'M3 4h18v16H3zM15 4v16',s:'M3 4h4v16H3zM10 4h4v16h-4zM17 4h4v16h-4z',m:'M3 4h7v16H3zM14 4h7v16h-7z',l:'M3 4h18v16H3z'};
function icon(k){return '<svg aria-hidden="true" viewBox="0 0 24 24" class="ico"><path d="'+paths[k]+'"/></svg>'}
const read=(k,f)=>{try{return localStorage.getItem('fern.reference.'+k)||f}catch{return f}},save=(k,v)=>{try{localStorage.setItem('fern.reference.'+k,v)}catch{}};

// An estimate of how the picture looks on the Kobo’s color e-ink, without its frontlight.
const chroma = 0.227, tone = (() => {
  const x = [0, 6, 12, 21, 31, 46, 64, 84, 114, 138, 161, 186, 214, 255];
  const y = [67, 73, 79, 98, 104, 113, 124, 139, 156, 170, 187, 194, 215, 229];
  // Tabulate the common part of all three channels at 1/16 gray steps.
  const tone = new Float32Array(4081);
  for (let i = 0, j = 1; i < tone.length; i++) {
    const v = i / 16;
    if (v > x[j]) j++;
    const fraction = (v - x[j - 1]) / (x[j] - x[j - 1]);
    tone[i] = y[j - 1] + fraction * (y[j] - y[j - 1]) - chroma * v;
  }
  return tone;
})();
function simulateKobo(imageData) {
  const data = imageData.data;
  for (let i = 0; i < data.length; i += 4) {
    const r = data[i], g = data[i + 1], b = data[i + 2];
    const base = tone[(r * 4.784 + g * 9.392 + b * 1.824 + 0.5) | 0];
    data[i] = base + chroma * r;
    data[i + 1] = base + chroma * g;
    data[i + 2] = base + chroma * b;
  }
  return imageData;
}
// The same estimate as a filter: browsers let no script read the pixels of a picture that is a file.
// It changes only what is opaque, so that the shadow around the picture stays.
function filterKobo(canvas, ctx) {
  if (!$('#kobo')) {
    const gray = '.299 .587 .114 0 0 ', curve = Array.from({length: 256}, (_, v) => (tone[v * 16] / 255).toFixed(5)).join(' ');
    body.insertAdjacentHTML('beforeend', '<svg aria-hidden="true" width="0" height="0" style="position:fixed"><filter id="kobo" color-interpolation-filters="sRGB" x="-.2" y="-.2" width="1.4" height="1.4">' +
      '<feColorMatrix values="' + gray + gray + gray + '0 0 0 1 0"/><feComponentTransfer>' + [...'RGB'].map(c => '<feFunc' + c + ' type="table" tableValues="' + curve + '"/>').join('') + '</feComponentTransfer>' +
      '<feComposite in2="SourceGraphic" operator="arithmetic" k2="1" k3="' + chroma + '" result="kobo"/>' +
      '<feComponentTransfer in="SourceAlpha"><feFuncA type="linear" slope="255" intercept="-254"/></feComponentTransfer>' +
      '<feComposite in="kobo" operator="in"/><feMerge><feMergeNode in="SourceGraphic"/><feMergeNode/></feMerge></filter></svg>');
  }
  if (!('filter' in ctx)) { canvas.style.filter = 'url(#kobo)'; return }
  ctx.resetTransform();
  ctx.globalCompositeOperation = 'copy';
  ctx.filter = 'url(#kobo)';
  ctx.drawImage(canvas, 0, 0);
}
const D=JSON.parse($('#reference').textContent),assets=JSON.parse($('#pictures').textContent),records=D.screens,groups=D.groups;
const esc=s=>String(s??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;').replaceAll("'",'&#39;');
const screens=records.map(s=>[s.id,esc(s.name),s.g]),byId=new Map(records.map((s,i)=>[s.id,i]));
const label=p=>p.kind==='screenshot'?'Kobo screenshot':'Render';
const clean=x=>x.replace(/wi[-‑ ]?fi/ig,'wi-fi').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().trim();
const names=records.map(s=>clean([s.id,s.name].join(' ')));
const terms=records.map((s,i)=>names[i]+' '+clean([s.trigger,groups[s.g][1],...(s.behavior||[]),...s.states.flatMap(t=>[s.id+'/'+t.tag,t.condition,t.reach,...(t.behavior||[])])].join(' ')));
let contextual=false,sim=false,filter='all',selected=-1,variant=0,summary=true,lazy,shown=new Map();
const groupURL=g=>'#'+groups[g][0],route=(i,t=records[i].first,n=0)=>groupURL(records[i].g)+'/'+records[i].id+'/'+records[i].states[t].tag+(n?'~'+n:'');
// [screen, state, image, section, whether it is the start page]
function locate(hash){
 const none=[-1,-1,0,-1,true];
 let key;try{key=decodeURIComponent(hash.slice(1))}catch{return none}
 if(key==='all'||key==='todas')return [-1,-1,0,-1,false];
 // Section links from the first viewer also appear in bookmarks.
 const old={inicio:'library',lectura:'reading',texto:'text',seleccion:'selection',conexion:'connections',estado:'status',reposo:'sleep',ajustes:'settings',temas:'appearance',archivos:'files',herramientas:'tools',piezas:'parts',avisos:'parts',sistema:'system'};
 const sectionKey=k=>Object.hasOwn(old,k)?old[k]:k;
 const g=groups.findIndex(a=>a[0]===sectionKey(key.replace(/^area-/,'')));
 if(g>=0)return [-1,-1,0,g,false];
 const pos=Number(key.match(/~(\d+)$/)?.[1]||0);key=key.replace(/~\d+$/,'');
 const cut=key.indexOf('/'),head=key.slice(0,cut);
 if(!Object.hasOwn(D.routes,key)&&groups.some(a=>a[0]===sectionKey(head)))key=key.slice(cut+1);
 const idOnly=key.split('/')[0];
 const path=Object.hasOwn(D.routes,key)?D.routes[key]:Object.hasOwn(D.routes,idOnly)?D.routes[idOnly]:null;
 if(!path)return none;
 const [id,tag]=path.split('/'),i=byId.get(id),j=records[i].states.findIndex(t=>t.tag===tag);
 return [i,j,records[i].states[j].pics[pos]?pos:0,-1,false]
}
function resolve(){[current,selected,variant,section,summary]=locate(location.hash)}
const pick=i=>i===current?selected:shown.get(i)??records[i].first;
const state=i=>records[i].states[pick(i)],photo=i=>state(i).pics[i===current?variant:0];
const dimensions=i=>!photo(i)?[470,170]:contextual?photo(i).frame:photo(i).bounds.slice(2),origin=i=>photo(i)?photo(i).bounds:[0,0];
const marker=on=>on?'<span class="old" title="Has an outdated picture" aria-label="Has an outdated picture">◷</span> ':'';
// Each state counts once, by its first picture.
const types=[['all','All states'],['render','Renders'],['screenshot','Kobo screenshots'],['outdated','Outdated picture'],['missing','Without pictures']].filter(([k])=>k==='all'||records.some(s=>s.states.some(t=>t.seen===k)));
const fits=(t,k=filter)=>k==='all'||t.seen===k;
const within=()=>records.filter(s=>section<0||s.g===section).flatMap(s=>s.states);
const simButton=()=>'<button type="button" id="sim" class="outline" role="switch" aria-checked="'+sim+'">Simulate Kobo</button>';
function coverage(){
 const all=within();
 return '<div class="filters" role="group" aria-label="States by picture">'+types.map(([k,label])=>'<button class="outline" data-filter="'+k+'" aria-pressed="'+(filter===k)+'"><b>'+all.filter(t=>fits(t,k)).length+'</b> '+(k==='outdated'?'◷ ':'')+label+'</button>').join('')+simButton()+'</div>'
}
function filters(){
 $$('[data-filter]').forEach(b=>b.onclick=()=>{
  filter=b.dataset.filter;folded.clear();
  if(summary){const q=input.value;remember('all');history.pushState({filter,query:q},'','#all');render()}
  else{remember();overview()}
 });bindSim()
}
function bindSim(){
 if(!$('#sim'))return;
 $('#sim').onclick=()=>{sim=!sim;$('#sim').setAttribute('aria-checked',sim);if(current<0)populate();else{let el=$('.viewport canvas');if(el)paint(el,current)}}
}
const fullTags=new Set(records.flatMap(s=>s.states.map(t=>clean(s.id+'/'+t.tag))));
/* The states an entry is listed for: by filter, then by the words of the search that name a state.
   Null when the search names a state that isn't here or that the filter leaves out. */
function listed(i,q){
 const s=records[i];let found=s.states.map((t,j)=>j).filter(j=>fits(s.states[j]));
 if(!q||!found.length)return found;
 if(filter==='all'&&(q===clean(s.name)||q===clean(s.id)))return [];
 const tokens=q.split(/\s+/),named=tokens.filter(w=>fullTags.has(w));
 if(named.length){found=found.filter(j=>named.includes(clean(s.id+'/'+s.states[j].tag)));return found.length?found:null}
 const score=t=>{
  const tag=clean(t.tag),about=clean(t.condition||'');
  if(q===tag&&!names[i].includes(q))return 500;
  return tokens.reduce((n,w)=>n+(names[i].includes(w)?0:tag===w||tag.replaceAll('-',' ')===w?20:tag.includes(w)?10:about.includes(w)?1:0),0)
 };
 const exact=Math.max(...s.states.map(score));
 const points=found.map(j=>score(s.states[j])),top=Math.max(...points);
 if(exact>=20&&top<exact)return null;
 if(top>0)return found.filter((j,n)=>points[n]===top);
 return filter==='all'?[]:found
}
const pictured=i=>['render','screenshot'].includes(records[i].states[records[i].first].seen);
const stateName=t=>t.title||t.tag.replaceAll('-',' ').replace(/\bwi ?fi\b/g,'Wi-Fi').replace(/\b(ai|pdf|usb|ssh|ftp|qr|epub|url|html|opds|ocr)\b/g,w=>w.toUpperCase()).replace(/^./,c=>c.toUpperCase());
const chip=(i,j,on=false)=>{const t=records[i].states[j];return '<a href="'+route(i,j)+'" '+(on?'aria-current="true"':'')+' title="'+esc(t.condition)+'">'+(t.outdated?'◷ ':'')+esc(stateName(t))+'</a>'};
const sampleContext=p=>p.context==='example'||p.example?'<span class="sample-context">The background is an example.</span>':'';
function tile(i,found){
 const s=records[i],t=state(i),p=photo(i),j=pick(i);
 if(!p)return '<div class="cell">'+link(route(i,j),screens[i][1],'tile',screens[i][1]+' <small class="credit">No picture</small>')+'</div>';
 const rest=(filter==='all'&&!input.value?[]:found).filter(n=>n!==j&&s.states[n].pics.length),chips=rest.map(n=>chip(i,n)).join('');
 return '<div class="cell">'+link(route(i,j),screens[i][1],'tile','<div class="stage mat" data-id="'+i+'"></div><div class="split caption">'+marker(filter==='all'&&!input.value?s.outdated:t.outdated)+screens[i][1]+icon('arrow')+'</div>'+(j!==s.first||filter!=='all'?'<small class="credit tag">'+esc(stateName(t))+'</small>':'')+'<small class="credit">'+esc(label(p)+' · '+p.date)+(s.states.length>1&&filter==='all'&&!rest.length?' · '+s.states.length+' states':'')+'</small>'+sampleContext(p))+
 (rest.length>5?'<details class="rest"><summary>'+rest.length+' more states</summary><div class="states">'+chips+'</div></details>':chips?'<div class="states rest">'+chips+'</div>':'')+'</div>'
}
function missing(i,ids){
 const items=ids.filter(j=>!records[i].states[j].pics.length);
 return items.length?'<details class="rest"><summary>'+items.length+(items.length===1?' state without a picture':' states without pictures')+'</summary><div class="states">'+items.map(j=>chip(i,j,i===current&&j===selected)).join('')+'</div></details>':''
}
const line=(i,found)=>'<div class="entry"><a href="'+route(i,found[0]??pick(i))+'">'+screens[i][1]+'</a><small class="credit">'+(pictured(i)?esc(stateName(state(i)))+' · No picture':'No picture')+'</small></div>';
/* On the start page each section shows one row. */
function trim(){
 $$('.grid.peek').forEach(g=>{const n=getComputedStyle(g).gridTemplateColumns.split(' ').length;[...g.children].forEach((el,k)=>el.hidden=k>=n)})
}
addEventListener('resize',trim);
const bgCache={};
// The page names the folder of its pictures. The single file holds them instead.
const beside=typeof assets==='string';
function decodeAsset(id){
 const image=new Image();image.src=beside?assets+id+'.webp':'data:image/webp;base64,'+assets[id];return image.decode().then(()=>image,()=>{throw id})
}
// The storage backdrop completes a cropped render. In context, a separate
// picture can show the actual panel or list that opened the window.
async function layers(p){
 const back=D.backdrops[p.backdrop];
 const [image,base]=await Promise.all([decodeAsset(p.asset),back&&(bgCache[back]??=decodeAsset(back))]);
 return ctx=>{
  if(base)ctx.drawImage(base,0,0,...p.frame);
  ctx.drawImage(image,...p.crop)
 }
}
function behind(p){
 if(!p.context||p.context==='example')return;
 const [i,j]=locate('#'+p.context);
 return records[i].states[j].pics[0]
}
async function paint(canvas,i){
 const p=photo(i),full=contextual,apply=sim,ticket=canvas.ticket=(canvas.ticket||0)+1;
 const w=p.crop[2],[W,H]=p.frame,[fx,fy,fw,fh]=full?[0,0,W,H]:p.bounds;
 const parent=full&&behind(p);
 let draw,background,lost;
 try{[draw,background]=await Promise.all([layers(p),parent&&layers(parent)])}catch(id){lost=id}
 if(ticket!==canvas.ticket)return;
 if(lost){canvas.replaceWith(absent(beside?'Can’t open '+assets+lost+'.webp beside this page.':'Can’t open this picture.'));return}
 const factor=canvas.closest('.mat')?Math.min(1,380/Math.max(fw,fh)):Math.min(1,p.stored[0]/w*1.15);
 canvas.width=Math.max(1,Math.round(fw*factor));canvas.height=Math.max(1,Math.round(fh*factor));
 const ctx=canvas.getContext('2d',{willReadFrequently:true});ctx.imageSmoothingQuality='high';
 ctx.fillStyle=p.fill||'white';ctx.fillRect(0,0,canvas.width,canvas.height);
 ctx.scale(canvas.width/fw,canvas.height/fh);ctx.translate(-fx,-fy);
 if(background){
  background(ctx);
  ctx.save();ctx.beginPath();
  for(const rect of p.windows||[p.bounds])ctx.roundRect(...rect,28);
  if(p.keyboardTop)ctx.rect(0,p.keyboardTop,W,H-p.keyboardTop);
  ctx.clip()
 }
 draw(ctx);
 if(background)ctx.restore();
 canvas.style.filter='';
 if(apply&&beside&&location.protocol==='file:')filterKobo(canvas,ctx);
 else if(apply)ctx.putImageData(simulateKobo(ctx.getImageData(0,0,canvas.width,canvas.height)),0,0);
 canvas.dataset.ready=apply?'sim':'original'
}
function absent(text){const el=document.createElement('div');el.className='absent';el.textContent=text;return el}
function frame(i){
 const p=photo(i);if(!p)return absent('No picture for this state.');
 const el=document.createElement('canvas'),[w,h]=dimensions(i);
 el.className='preview';
 el.setAttribute('role','img');el.setAttribute('aria-label',records[i].name+' · '+stateName(state(i))+' · '+label(p)+' · '+p.date);
 el.style.aspectRatio=w+'/'+h;
 if(current<0)el.style.width=Math.min(84,(contextual?111:76)*w/h)+'%';
 paint(el,i);
 return el
}
function populate(){
 lazy?.disconnect();lazy=new IntersectionObserver(batch=>{for(const e of batch)if(e.isIntersecting){const el=e.target;el.replaceChildren(frame(+el.dataset.id));lazy.unobserve(el)}},{rootMargin:'300px'});
 $$('.mat').forEach(el=>{el.replaceChildren();lazy.observe(el)})
}
function selector(i){
 const s=records[i],t=state(i),p=photo(i),old=!p?.current&&t.outdated;
 const states=s.states.map((a,j)=>a.pics.length?chip(i,j,j===selected):'').join('');
 if(!p)return '<div class="states" aria-label="States">'+states+'</div><p class="lead">'+(pictured(i)?esc(stateName(t))+' · No picture for this state.':(selected===s.first?'':esc(stateName(t))+' · ')+'No picture for this screen.')+'</p>';
 const pages=t.pics.length>1?t.pics.map((a,j)=>'<a href="'+route(i,selected,j)+'" '+(j===variant?'aria-current="true"':'')+'>'+(a.sheet?'Part '+(j+1):t.pics.some(b=>b.kind!==a.kind)?label(a):'Page '+(j+1))+'</a>').join(''):'';
 return '<div class="states" aria-label="States">'+states+'</div><div class="sourcebar">'+(pages?'<div class="states">'+pages+'</div>':'')+'<span>'+esc(label(p)+' · '+p.date)+(old?' · ◷ Outdated':'')+'</span>'+simButton()+'</div>'+sampleContext(p)+[old,p.caption,p&&!old&&s.book_page&&p.kind==='render'?'Lines and pages may break differently on a Kobo.':''].filter(Boolean).map(x=>'<p class="warning">'+esc(x)+'</p>').join('')
}
function info(i){
 const s=records[i],t=state(i),p=photo(i),m=D.measurements[t.measurements||s.measurements],behavior=t.behavior||s.behavior;
 const block=(h,x)=>x?'<section><h3>'+h+'</h3>'+x+'</section>':'',para=x=>x?[x].flat().map(y=>'<p>'+esc(y)+'</p>').join(''):'',code=x=>x?'<code>'+esc(x)+'</code>':'';
 const links=Object.entries(s.opens||{}).map(([name,paths])=>paths.filter(a=>Object.hasOwn(D.routes,a)).map(a=>'<a href="#'+encodeURI(a)+'">'+icon('right')+esc(name)+' → '+esc(records[byId.get(D.routes[a].split('/')[0])].name)+'</a>').join('')).join('');
 const bounds=p&&(p.sheet?'Cut from a test sheet of '+p.sheet.size.join(' × ')+' px, from y '+p.sheet.y+'.':p.bounds[2]===p.frame[0]&&p.bounds[3]===p.frame[1]?'It takes the whole picture.':'The bounds of the screen itself, without the status bar, the page behind it or the shadow.');
 return block('How to open it',para(s.trigger)+para({Home:'On Home.',book:'In a book.',both:'On Home and in a book.'}[t.where||s.where]))+
 block('This state',para(t.reach===s.trigger?'':t.reach)+para(t.condition))+
 block('Opens',links)+
 block('Picture',p?para(p.note)+(contextual&&behind(p)?'<a href="#'+p.context+'">'+icon('right')+'Background · '+esc(records[locate('#'+p.context)[0]].name)+'</a>':''):para(t.missing))+
 (p?block('Measured in the picture',para('Isolated · x '+p.bounds[0]+', y '+p.bounds[1]+' · '+p.bounds.slice(2).join(' × ')+' px.')+para(bounds)+para('Whole picture '+p.frame.join(' × ')+' px.')+'<div class="samples">'+p.colors.map(c=>'<span><i style="background:'+c+'"></i>'+c+'</span>').join('')+'</div>'):'')+
 (p?.bands.length?'<details><summary>Ink bands · px</summary><p>From the top, up to 12 dark bands of 3 px or more. Luminance &lt;135, without the outer frame. Each row gives x, y, width, height and the gap above.</p><pre>'+p.bands.map(([x,y,w,h],n)=>[x,y,w,h,n?y-p.bands[n-1][1]-p.bands[n-1][3]:'–'].map(v=>String(v).padStart(5)).join('')).join('\n')+'</pre></details>':'')+
 (behavior?.length?block('Behavior',behavior.map(para).join('')):'')+
 (m?'<details><summary>Source and measurements</summary>'+code(s.id+' · '+s.builder)+code(t.tag+' · '+(t.builder||s.builder))+
 block('Measurements',para(m.sizes)+code(m.code))+block('Layers · back to front',para(m.layers))+block('Screen refresh',para(m.refresh))+'</details>':'')+
 block('Related',s.related.map(id=>{const j=byId.get(id);return '<a href="'+route(j)+'">'+icon('right')+screens[j][1]+'</a>'}).join(''))+
 block('About the pictures',para('Renders show the app with sample data. Simulate Kobo estimates how colors look with the frontlight off. Fine text may look lighter here.'))
}
function switcher(){
 return '<div class="group scope" role="group" aria-label="View"><button data-scope="isolated" aria-pressed="'+!contextual+'">Isolated</button><button data-scope="context" aria-pressed="'+contextual+'">In context</button></div>'
}
function bindScope(change){
 root.classList.toggle('inContext',contextual);
 const buttons=$$('.scope button');
 buttons.forEach((b,j)=>b.onclick=()=>{
  if(contextual===Boolean(j))return;
  contextual=Boolean(j);root.classList.toggle('inContext',contextual);
  buttons.forEach(t=>t.setAttribute('aria-pressed',t===b));
  change()
 })
}
let current=-1,section=-1,folded=new Set(),inspect=read('inspector','yes')==='yes',size=read('size',innerWidth<=610?'l':'m'),observer;
let mode=read('theme','dark');
function theme(v){
 mode=v;root.dataset.mode=v;save('theme',v);
 $('.theme').innerHTML=[['light','Light','sun'],['dark','Dark','moon']].map(([id,label,ic])=>'<button title="'+label+'" aria-label="'+label+'" aria-pressed="'+(id===v)+'" data-mode="'+id+'">'+icon(ic)+'<span>'+label+'</span></button>').join('');
}
$('.theme').onclick=e=>{const b=e.target.closest('button');if(b)theme(b.dataset.mode)};
theme(mode);$('#lens').innerHTML=icon('search');$('#clear').innerHTML=icon('close');
function mini(v){body.classList.toggle('mini',v);$('#collapse').innerHTML=icon('side');$('#collapse').title=v?'Expand navigation':'Collapse navigation';$('#collapse').setAttribute('aria-label',$('#collapse').title);save('mini',v?'yes':'no')}
mini(read('mini','no')==='yes');$('#collapse').onclick=()=>mini(!body.classList.contains('mini'));
function menu(open){body.classList.toggle('menu',open);$('#menu').innerHTML=icon(open?'close':'menu');$('#menu').setAttribute('aria-expanded',open);if(open)scrollTo(0,0)}
$('#menu').onclick=()=>menu(!body.classList.contains('menu'));
function link(url,label,cls,text){return '<a href="'+url+'" title="'+label+'" aria-label="'+label+'" class="'+cls+(url===(summary?'#overview':location.hash)?' active" aria-current="page':'')+'">'+text+'</a>'}
function nav(){
 const g=section>=0?section:current>=0?screens[current][2]:-1;
 $('nav').innerHTML=link('#overview','Overview','all',icon('l')+'<span>Overview</span>')+link('#all','All screens','all',icon('grid')+'<span>All screens</span><em>'+screens.length+'</em>')+groups.map(([id,name,ic],n)=>link(groupURL(n),name,'category',icon(ic)+'<span>'+name+'</span>'+marker(records.some(s=>s.g===n&&s.outdated))+icon(n===g?'down':'right'))+(n===g?'<div class="branch">'+screens.map((s,i)=>s[2]===n?link(route(i),s[1],i===current?'active':'',marker(records[i].outdated)+s[1]):'').join('')+'</div>':'')).join('');
 $('.crumb').innerHTML=g<0?'<span class="rootName">'+$('.logo').innerHTML+'</span>'+icon('right')+'<span>'+(summary?'Overview':'All screens')+'</span>':'<a href="#overview">Overview</a>'+icon('right')+(current<0?'<span class="categoryName">'+groups[g][1]+'</span>':'<a href="'+groupURL(g)+'">'+groups[g][1]+'</a><span class="tail">'+icon('right')+'</span><span>'+screens[current][1]+'</span>');
 $('.bar').classList.toggle('detailbar',current>=0); if(current>=0){let item=$('.branch a.active')||$('.branch a[href="'+route(current)+'"]');item?.classList.add('active');item?.setAttribute('aria-current','page'); if(item&&!body.classList.contains('menu'))$('aside').scrollTop=Math.max(0,item.offsetTop-innerHeight/3)}
}
function bulkLabel(){
 const closed=$$('button.fold').every(b=>b.getAttribute('aria-expanded')==='false'),b=$('.bulk');if(!b)return;
 b.hidden=!$('button.fold');b.title=closed?'Expand all':'Collapse all';b.setAttribute('aria-label',b.title);b.innerHTML=icon(closed?'unfold':'fold')+'<span>'+b.title+'</span>'
}
function overview(){
 const q=clean(input.value),start=summary&&!q;root.dataset.size=size;$('#clear').hidden=!input.value;$('kbd').hidden=!!input.value;
 const hits=new Map();shown=new Map();
 records.forEach((s,i)=>{
  if(section>=0&&s.g!==section||q&&!q.split(/\s+/).every(t=>terms[i].includes(t))||!s.states.some(t=>fits(t)))return;
  const found=listed(i,q);if(!found)return;hits.set(i,found);
  if(found.length&&(filter!=='all'||q))shown.set(i,found.includes(s.first)?s.first:found[0])
 });
 const exact=i=>clean(records[i].name)===q||clean(records[i].id)===q;
 const visible=[...hits.keys()],kind=filter==='all'?'':types.find(t=>t[0]===filter)[1];
 const title=q?'Results ('+visible.length+')':section>=0?groups[section][1]:start?'Fern’s screens':'All screens';
 document.title=title+' · Fern design reference';
 content.className='overview'+(start?' start':'');
 content.innerHTML='<div class="heading split"><h1>'+title+'</h1><div class="tools">'+switcher()+'<div class="group sizes">'+['Small','Medium','Large'].map((v,i)=>'<button title="'+v+'" data-size="'+'sml'[i]+'" aria-label="'+v+'" aria-pressed="'+(size==='sml'[i])+'">'+icon('sml'[i])+'<span>'+v+'</span></button>').join('')+'</div>'+(start?'':'<button class="bulk outline"></button>')+'</div></div>'+
 (start?'<p class="lead">'+records.length+' screens and shared parts. Choose a section or search by name.</p>':'')+
 coverage()+(kind&&!q?'<p class="lead">'+kind+': '+[...hits.values()].flat().length+' states in '+visible.length+' screens.</p>':'')+groups.map(([id,name,ic],g)=>({id,name,ic,g,ids:visible.filter(i=>screens[i][2]===g)})).map(group=>{
 const rank=i=>exact(i)?0:names[i].includes(q)?1:2;
 if(q)group.ids.sort((a,b)=>rank(a)-rank(b));
 return {...group,rank:q&&group.ids.length?rank(group.ids[0]):0}
 }).sort((a,b)=>a.rank-b.rank).map(({id,name,ic,g,ids})=>{
 if(!ids.length)return '';
 const withPics=ids.filter(i=>photo(i)),without=ids.filter(i=>!photo(i));
 const list=without.length?'<div class="entries">'+without.map(i=>line(i,hits.get(i))).join('')+'</div>':'';
 const first=q&&without.some(exact);

 if(start)return '<div class="section"><h2><a class="fold" href="#'+id+'">'+icon(ic)+name+'<span class="count">'+ids.length+'</span>'+marker(ids.some(i=>records[i].outdated))+'</a></h2><div class="grid peek">'+(withPics.length?withPics:without).slice(0,6).map(i=>tile(i,[])).join('')+'</div>'+(ids.length>1?'<a class="more" href="#'+id+'">See all '+ids.length+' screens'+icon('right')+'</a>':'')+'</div>';
 return '<div class="section"><h2><button class="fold" aria-expanded="'+!folded.has(g)+'" data-g="'+g+'" aria-controls="grid'+g+'">'+icon(ic)+name+'<span class="count">'+ids.length+'</span>'+icon('down')+'</button></h2><div id="grid'+g+'" '+(folded.has(g)?'hidden':'')+'>'+(first?list:'')+(withPics.length?'<div class="grid">'+withPics.map(i=>tile(i,hits.get(i))).join('')+'</div>':'')+
 (first?'':list)+'</div></div>'
 }).join('')+(visible.length?'':'<div class="empty">No matches<p><button class="outline" id="reset">Clear search</button></p></div>');
 trim();
 filters();populate();bindScope(populate);bulkLabel();
 $$('.sizes button').forEach(b=>b.onclick=()=>{size=b.dataset.size;save('size',size);root.dataset.size=size;trim();$$('.sizes button').forEach(t=>t.setAttribute('aria-pressed',t===b))});
 $$('button.fold').forEach(b=>b.onclick=()=>{const g=+b.dataset.g,close=!folded.has(g);close?folded.add(g):folded.delete(g);$('#grid'+g).hidden=close;b.setAttribute('aria-expanded',!close);bulkLabel()});
 if($('.bulk'))$('.bulk').onclick=()=>{const close=$$('button.fold').some(b=>b.getAttribute('aria-expanded')==='true');$$('button.fold').forEach(b=>{if(close===(b.getAttribute('aria-expanded')==='true'))b.click()})};
 if($('#reset'))$('#reset').onclick=clearSearch;
}
function detail(i){
 shown.clear();const s=screens[i],n=screens.length;let c=photo(i)&&frame(i),dims=dimensions(i);
 document.title=records[i].name+' · Fern design reference';content.className='detail';
 content.innerHTML='<div class="heading split"><h1>'+s[1]+'</h1><div class="tools">'+(c?switcher():'')+'<div class="row paging">'+link(route((i+n-1)%n),'Previous','step',icon('left'))+'<span class="counter">'+(i+1)+' / '+n+'</span>'+link(route((i+1)%n),'Next','step',icon('right'))+'</div><div class="divider"></div><button id="info" title="Inspector" aria-label="Inspector" class="outline" aria-pressed="'+inspect+'">'+icon('info')+'<span>Inspector</span></button></div></div>'+selector(i)+'<div class="workspace '+(inspect?'':'solo')+'"><div>'+(c?'<div class="viewer stage"><div class="viewport" tabindex="0" aria-label="Picture, can be enlarged"></div><div class="zoom"><button class="square" id="out" aria-label="Zoom out">'+icon('minus')+'</button><output></output><button class="square" id="in" aria-label="Zoom in">'+icon('plus')+'</button><div class="divider"></div><button class="square fit" id="fit">'+icon('fit')+'Fit</button><button id="native" class="square fit" title="Original size">1:1</button></div></div>':'')+missing(i,records[i].states.map((_,j)=>j))+'</div><div class="inspector" '+(inspect?'':'hidden')+'>'+info(i)+'</div></div>';
 bindSim();$('#info').onclick=()=>{inspect=!inspect;save('inspector',inspect?'yes':'no');$('.inspector').hidden=!inspect;$('.workspace').classList.toggle('solo',!inspect);$('#info').setAttribute('aria-pressed',inspect)};
 const active=$('.states[aria-label=States] [aria-current]');
 if(active)active.parentElement.scrollLeft=active.offsetLeft-active.parentElement.offsetLeft-12;
 if(!c)return;
 const v=$('.viewport');v.append(c);
 let scale=1,fit=1,fitting=true,drag=null;
 function zoom(target,x=v.clientWidth/2,y=v.clientHeight/2){
 let px=(v.scrollLeft+x-Math.max(0,(v.clientWidth-dims[0]*scale)/2))/scale,py=(v.scrollTop+y-Math.max(0,(v.clientHeight-dims[1]*scale)/2))/scale;
 fitting=target===0;scale=fitting?fit:Math.min(3,Math.max(Math.min(fit,.15),target));
 c.style.width=dims[0]*scale+'px';c.style.height=dims[1]*scale+'px';v.classList.toggle('zoomed',scale>fit+.001);
 v.scrollLeft=fitting?0:px*scale-x;v.scrollTop=fitting?0:py*scale-y;
 $('output').textContent=Math.round(scale*100)+'%';$('#in').disabled=scale>=3;$('#out').disabled=scale<=Math.min(.15,fit)+.001;
 }
 function resize(){if(!v.clientWidth)return;const gap=v.clientWidth<480?24:60;fit=Math.min(1,(v.clientWidth-gap)/dims[0],(v.clientHeight-gap)/dims[1]);zoom(fitting?0:scale)}
 bindScope(()=>{
  const [dx,dy]=origin(i),sign=contextual?1:-1;
  const px=(v.scrollLeft+Math.min(v.clientWidth,dims[0]*scale)/2)/scale+sign*dx;
  const py=(v.scrollTop+Math.min(v.clientHeight,dims[1]*scale)/2)/scale+sign*dy;
  c=frame(i);dims=dimensions(i);v.replaceChildren(c);
  $('.inspector').innerHTML=info(i);
  resize();
  if(!fitting){v.scrollLeft=px*scale-v.clientWidth/2;v.scrollTop=py*scale-v.clientHeight/2}
 });
 resize();observer=new ResizeObserver(resize);observer.observe(v);
 $('#fit').onclick=()=>zoom(0);$('#native').onclick=()=>zoom(1);$('#in').onclick=()=>zoom(scale*1.25);$('#out').onclick=()=>zoom(scale/1.25);
 v.onpointerdown=e=>{if(e.pointerType!=='mouse'||e.button)return;drag=[e.clientX,e.clientY,v.scrollLeft,v.scrollTop];v.setPointerCapture(e.pointerId);v.classList.add('drag');e.preventDefault()};
 v.onpointermove=e=>{if(!drag)return;v.scrollLeft=drag[2]+drag[0]-e.clientX;v.scrollTop=drag[3]+drag[1]-e.clientY};
 v.onpointerup=e=>{if(drag&&Math.hypot(drag[0]-e.clientX,drag[1]-e.clientY)<4){const r=v.getBoundingClientRect();zoom(scale>fit+.001?0:fit*2,e.clientX-r.left,e.clientY-r.top)}drag=null;v.classList.remove('drag')};
 v.onpointercancel=()=>{drag=null;v.classList.remove('drag')};
}
function render(){
 observer?.disconnect();lazy?.disconnect();menu(false);resolve();filter=history.state?.filter||'all';
 folded=new Set(history.state?.folded||[]);input.value=history.state?.query||'';$('#clear').hidden=!input.value;$('kbd').hidden=!!input.value;nav();
 current<0?overview():detail(current);
 const title=$('h1');title.tabIndex=-1;if(document.activeElement!==input)title.focus({preventScroll:true});
 scrollTo(0,history.state?.scroll||0);
}
history.scrollRestoration='manual';
function remember(kept=filter){history.replaceState({filter:kept,query:input.value,folded:[...folded],scroll:scrollY},'')}
document.addEventListener('click',e=>{let a=e.target.closest('a');if(!a||e.metaKey||e.ctrlKey||e.shiftKey||e.altKey||e.button)return;e.preventDefault();remember();if(a.hash!==location.hash)history.pushState({},'',a.hash);else history.replaceState({},'',a.hash);render()});
window.addEventListener('popstate',render);
matchMedia('(max-width:800px)').addEventListener('change',()=>menu(false));
function search(){folded.clear();if(current>=0||section>=0||summary&&input.value){let q=input.value;if(summary)history.replaceState({scroll:scrollY},'');history.pushState({query:q},'','#all');render()}else{remember();overview();scrollTo(0,0)}}
function clearSearch(){filter='all';input.value='';search();input.focus()}
input.oninput=search;$('#clear').onclick=clearSearch;
document.addEventListener('keydown',e=>{
 if(e.altKey||e.ctrlKey||e.metaKey)return;
 if(e.key==='Escape'){if(body.classList.contains('menu'))menu(false);else if(document.activeElement===input){if(input.value)clearSearch();else input.blur()}else if(current>=0)$('.crumb a').click();return}
 if(document.activeElement===input)return;
 if(e.key==='/'&&getComputedStyle($('.search')).display!=='none'){e.preventDefault();input.focus();input.select();return}
 if(current<0||e.target.closest('.states'))return;
 let el=({'ArrowLeft':'.step','ArrowRight':'.step:last-child','+':'#in','=':'#in','-':'#out','0':'#fit','1':'#native'})[e.key];if(el&&$(el)){e.preventDefault();$(el).click()}
});
render()
