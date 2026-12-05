'use strict';
const $=id=>document.getElementById(id), host=window.chrome.webview, wait=new Map();let seq=0;
function send(key,on){return new Promise((resolve,reject)=>{const id=++seq;wait.set(id,{resolve,reject});host.postMessage({id,key,on});});}
host.addEventListener('message',({data:r})=>{const p=wait.get(r.id);if(p){wait.delete(r.id);r.error?p.reject(Error(r.error)):p.resolve(r.data)}});
const read=(key,empty)=>{try{return JSON.parse(localStorage.getItem(key))??empty}catch{return empty}};
const save=(key,v)=>{try{localStorage.setItem(key,JSON.stringify(v))}catch{$('priceStatus').textContent='本地缓存无法保存'}};
const opt=Object.assign({symbol:'VTV',period:35,theme:'system',pin:false},read('settings',{})), cache=read('snapshot',{}), checks=read('checks',{}), busy=new Set();
const test=new URLSearchParams(location.search).has('test'), syms=Feeds.symbols.slice(0,4), keys=['prices','aaii','cnn','naaim'];
const css=v=>getComputedStyle(document.documentElement).getPropertyValue('--'+v).trim(), fmt=(x,n=1)=>Number.isFinite(x)?x.toFixed(n):'—',signed=(x,n)=>Number.isFinite(x)?(x>0?'+':'')+fmt(x,n):'—';
const et=(ms)=>new Intl.DateTimeFormat('zh-CN',{timeZone:'America/New_York',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(ms);
function tint(v,limit){if(!Number.isFinite(v))return css('ink');const t=Math.min(1,Math.abs(v/limit))**0.55;const c=s=>s.match(/[0-9a-f]{2}/gi).map(x=>parseInt(x,16)),a=c(css('ink')),b=c(css(v>=0?'red':'green'));return 'rgb('+a.map((n,i)=>Math.round(n+(b[i]-n)*t)).join(',')+')';}
function chart(key,pts,signals){const cv=$(key),h=cv.clientHeight,w=cv.clientWidth;if(!w)return;const dpr=devicePixelRatio||1;cv.width=Math.round(w*dpr);cv.height=Math.round(h*dpr);const c=cv.getContext('2d');c.scale(dpr,dpr);const p=pts.slice(-60),isR=key==='rsi';const hint=$(key+'Hint');
  const end=p.at(-1);hint.textContent=end?end.day+'　'+fmt(end.value,2)+(isR?'':'%')+(end.complete?' · 已收盘':' · 盘中待确认'):'等待行情';if(!end)return;
  let lo=isR?0:Math.min(0,...p.map(q=>q.value)),hi=isR?100:Math.max(0,...p.map(q=>q.value));if(!isR){const pad=Math.max(.2,(hi-lo)*.12);lo-=pad;hi+=pad}
  const x=q=>4+(q.index-p[0].index)/Math.max(1,end.index-p[0].index)*(w-37),y=v=>h-9-(v-lo)/(hi-lo)*(h-22);
  c.font='10px Segoe UI';for(const line of isR?[22,75]:[0]){c.fillStyle=css('muted');c.fillText(line+(isR?'':'%'),w-28,y(line)+3);c.strokeStyle=css('line');c.setLineDash([3,3]);c.beginPath();c.moveTo(2,y(line));c.lineTo(w-32,y(line));c.stroke();}
  for(let i=1;i<p.length;i++){const a=p[i-1],b=p[i];if(b.index!==a.index+1)continue;c.setLineDash(b.complete?[]:[3,2]);c.strokeStyle=tint(isR?(50-b.value):-b.value,isR?27:3);c.lineWidth=1.8;c.beginPath();c.moveTo(x(a),y(a.value));c.lineTo(x(b),y(b.value));c.stroke();}
  for(const q of signals.filter(q=>q.index>=p[0].index)){c.fillStyle=tint(isR?50-q.value:q.up?-1:1,isR?27:1);c.beginPath();c.arc(x(q),y(q.value),3,0,Math.PI*2);c.fill();}
  const orig=hint.textContent;cv.onpointermove=e=>{const mx=e.clientX-cv.getBoundingClientRect().left,q=p.reduce((a,b)=>Math.abs(x(a)-mx)<Math.abs(x(b)-mx)?a:b);hint.textContent=q.day+'　'+fmt(q.value,2)+(isR?'':'%')+(q.complete?' · 已收盘':' · 盘中待确认')};cv.onpointerleave=()=>hint.textContent=orig;
}
function card(key,title,score,v,color,info){const a=$(key);a.replaceChildren();const add=(tag,s)=>{const e=document.createElement(tag);e.textContent=s;a.append(e);return e;};add('h3',title);add('strong',score).style.color=color;
  if(key==='aaii'&&v){const bar=add('div','');bar.className='bar';for(const [value,col] of [[v.bull,'red'],[100-v.bull-v.bear,'line'],[v.bear,'green']]){const i=document.createElement('i');i.style.width=Math.max(0,value)+'%';i.style.background=css(col);bar.append(i)}}
  if(v){add('p',info);add('p',v.source);add('p',v.kind+' '+(v.stamp?et(v.stamp)+' ET':v.date));if(['aaii','naaim'].includes(key))add('p',v.kind==='报道'?'调查截止日待核实':weeklyDue(v)?'待核对新一期':'本期调查已取得');}
  const check=checks[key];add('p',busy.has(key)?'检查中…':check?.error?(v?'抓取失败 · 保留缓存':'暂未取得数据'):check?'检查 '+new Date(check.at).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'}):'等待检查');
}
function render(){document.documentElement.dataset.theme=opt.theme;$('periodTag').textContent='ROC '+opt.period;
  const s=cache.prices?.series, pairs=$('pairs');pairs.replaceChildren();let chosen;
  for(const sym of syms){const data=s&&PairMath.pair(s[sym],s.QQQ,opt.period);if(sym===opt.symbol)chosen=data;const b=document.createElement('button');b.setAttribute('aria-pressed',sym===opt.symbol);b.textContent=sym+' / QQQ';const v=document.createElement('strong');v.textContent=data?.latest?signed(data.latest.value,2)+'%':'—';v.style.color=tint(-data?.latest?.value,3);b.append(v);b.onclick=()=>{opt.symbol=sym;save('settings',opt);render()};pairs.append(b)}
  const r=s&&PairMath.rsi(s.QQQ);chart('roc',chosen?.points||[],chosen?.crosses||[]);chart('rsi',r?.points||[],r?.entries||[]);$('rsiVal').textContent=fmt(r?.latest?.value);$('rsiVal').style.color=tint(50-r?.latest?.value,27);
  const dates=(arr,p)=>arr?.filter(p).at(-1)?.day??'—';$('rocEvents').textContent='向上确认 '+dates(chosen?.crosses,x=>x.up)+'　向下确认 '+dates(chosen?.crosses,x=>!x.up);$('rsiEvents').textContent='超买 ≥75 '+dates(r?.entries,x=>x.value>=75)+'　超卖 ≤22 '+dates(r?.entries,x=>x.value<=22);
  const a=cache.aaii,c=cache.cnn,n=cache.naaim,change=n&&Number.isFinite(n.previous)?n.value-n.previous:NaN;
  card('aaii','AAII 散户',signed(a?.value,1),a,tint(-a?.value,15),a?'多 '+fmt(a.bull)+'% / 空 '+fmt(a.bear)+'%':'');card('cnn','恐贪指数',fmt(c?.value,0),c,tint(50-c?.value,50),c?c.value<25?'极度恐惧':c.value<45?'恐惧':c.value<=55?'中性':c.value<=75?'贪婪':'极度贪婪':'');card('naaim','NAAIM 仓位',fmt(n?.value),n,tint(change,20),isFinite(change)?(change>0?'加仓 ':change<0?'减仓 ':'持平 ')+signed(change,1):'前值暂缺');
  $('priceStatus').textContent=(chosen?.latest?'报价 '+et(chosen.quoteTime)+' ET':'尚无行情')+(checks.prices?.error?' · 行情请求失败':'')+(busy.size?' · 更新中':'');
}
function weeklyDue(v){const d=new Date(PairMath.nyDay(Date.now()));d.setUTCDate(d.getUTCDate()-(d.getUTCDay()+3)%7-1);return Feeds.period(v)<d.toISOString().slice(0,10);}
function active(t){const q=cache.prices?.series?.QQQ;if(q&&PairMath.nyDay(q.regularStart)===PairMath.nyDay(t))return t>=q.regularStart&&t<q.regularEnd;
  const day=new Date(PairMath.nyDay(t)).getUTCDay(),hm=et(t).slice(-5);return day>=1&&day<=5&&hm>='09:30'&&hm<'16:00';}
function interval(k,t){if(k==='prices'||k==='cnn')return active(t)?60000:900000;const v=cache[k];return !v||checks[k]?.error||v.kind==='报道'||weeklyDue(v)?900000:3600000;}
async function refresh(force=false){await Promise.all(keys.map(async k=>{const t=Date.now();if(busy.has(k)||!force&&checks[k]&&t>=checks[k].at&&t-checks[k].at<interval(k,t))return;
  busy.add(k);render();try{const v=await Feeds.load(k,send,t,cache[k]);if(k==='prices'||!cache[k]||Feeds.order(v,cache[k])>=0)cache[k]=v;checks[k]={at:Date.now()};save('snapshot',cache);}
  catch(e){checks[k]={at:Date.now(),error:String(e.message||e)}}finally{save('checks',checks);busy.delete(k);render()}}));}
$('settings').onclick=()=>{$('controls').hidden=!$('controls').hidden};$('period').value=opt.period;$('theme').value=opt.theme;$('pin').checked=opt.pin;
$('period').onchange=e=>{const n=Number(e.target.value);if(Number.isInteger(n)&&n>=1&&n<=252)opt.period=n;e.target.value=opt.period;save('settings',opt);render()};
$('theme').onchange=e=>{opt.theme=e.target.value;save('settings',opt);render()};$('pin').onchange=async e=>{opt.pin=e.target.checked;await send('pin',opt.pin);save('settings',opt)};
$('refresh').onclick=()=>refresh(true);window.addEventListener('resize',render);matchMedia('(prefers-color-scheme: dark)').addEventListener('change',render);
render();
if(test){(async()=>{let pass=false;try{if(await send('ping')!=='pong')throw Error();$('settings').click();$('period').value=12;$('period').dispatchEvent(new Event('change'));$('pairs').children[2].click();$('theme').value='dark';$('theme').dispatchEvent(new Event('change'));await refresh(true);pass=opt.period===12&&opt.symbol==='SCHD'&&document.documentElement.dataset.theme==='dark'&&!!checks.naaim?.error&&$('naaim').textContent.includes('暂未取得数据');}finally{host.postMessage({id:++seq,key:'finish',on:pass})}})();}
else{send('pin',opt.pin);refresh(true);let last=Date.now();setInterval(()=>{const t=Date.now();refresh(t-last>60000);last=t;},5000);}
