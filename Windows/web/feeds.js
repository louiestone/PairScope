const Feeds = (() => {
  const DAY=86400000, symbols=['VTV','CGDV','SCHD','XLP','QQQ'];
  const text=s=>String(s).replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi,' ').replace(/<[^>]+>/g,' ').replace(/&nbsp;|&#160;/gi,' ').replace(/&minus;|−/g,'-').replace(/\s+/g,' ').trim();
  const fail=()=>{throw Error('来源格式或日期无效')};
  function iso(s,now){if(!/^\d{4}-\d\d-\d\d$/.test(s)||!Number.isFinite(Date.parse(s))||new Date(s).toISOString().slice(0,10)!==s||s>PairMath.nyDay(now))fail();return s;}
  function en(s,now){const m=s.match(/^([A-Za-z]+) (\d{1,2}), (\d{4})$/);if(!m)fail();const n='January February March April May June July August September October November December'.split(' ').indexOf(m[1])+1;return iso(m[3]+'-'+String(n).padStart(2,'0')+'-'+m[2].padStart(2,'0'),now);}
  function survey(values,date,source,kind){if(values.length!==3||!values.every(v=>Number.isFinite(v)&&v>=0&&v<=100)||Math.abs(values.reduce((a,b)=>a+b,0)-100)>=0.6)fail();return {value:values[0]-values[2],bull:values[0],bear:values[2],date,source,kind};}
  function aaii(html,now){const m=text(html).match(/This week.{0,30}results\s+Week ending ([A-Za-z]+ \d{1,2}, \d{4})(.{0,600}?)Bull.{0,10}Bear Spread/i);if(!m)fail();
    return survey(['Bullish','Neutral','Bearish'].map(k=>Number(m[2].match(new RegExp(k+'\\s+([0-9.]+)%','i'))?.[1])),en(m[1],now),'AAII 官网','调查');}
  function table(html,now){const m=text(html).match(/AAII figures are from the AAII Investor Sentiment Survey, weeks ending [A-Za-z]+ \d{1,2} to ([A-Za-z]+ \d{1,2}), (\d{4})/i);if(!m)fail();
    const date=en(m[1]+', '+m[2],now);if(new Date(date).getUTCDay()!==3||now-Date.parse(date)>15*DAY)fail();
    for(const t of html.match(/<table\b[^>]*>[\s\S]*?<\/table>/gi)||[]){if((t.match(/<th\b[^>]*>[\s\S]*?<\/th>/gi)||[]).map(text).join('|')!=='Week ending|Bullish|Neutral|Bearish')continue;
      for(const r of t.match(/<tr\b[^>]*>[\s\S]*?<\/tr>/gi)||[]){const c=(r.match(/<td\b[^>]*>[\s\S]*?<\/td>/gi)||[]).map(text);if(c.length===4&&c[0]===m[1]&&c.slice(1).every(s=>/^\d+(\.\d+)?%$/.test(s)))return survey(c.slice(1).map(x=>parseFloat(x)),date,'Quantral 周度表','调查');}}fail();}
  function reports(raw,now,which){let found=[];for(const p of JSON.parse(raw)){const m=text(p.title.rendered).match(/^Market Review:\s*([A-Za-z]+ \d{1,2}, \d{4})$/i);if(!m||!/^https:\/\/www\.eoption\.com\//.test(p.link))continue;
    let date;try{date=en(m[1],now)}catch{continue}
    for(const part of p.content.rendered.split(/<\/(?:p|li)\s*>/i).map(text)){try{
      if(which==='AAII'){if(!/\bAAII\b/i.test(part)||new Date(date).getUTCDay()!==4)continue;
        const v=['Bulls','Neutrals','Bears'].map(k=>Number(part.match(new RegExp(k+'\\s+(?:[A-Za-z]+\\s+){0,4}?(?:to|at)\\s+([0-9.]+)\\s*%','i'))?.[1]));found.push(survey(v,date,'eOption','报道'));}
      else{const s=part.match(/\bNAAIM\b.{0,400}/i)?.[0].split(/\b(?:AAII|Bulls|Bears|Neutrals|American Association)\b|\b[2-9]\)/i)[0];if(!s)continue;
        const val=Number(s.match(/\bNAAIM\b.{0,350}?(?:\b(?:to|at)\s+|\bExposure(?:\s+Index)?\s*:\s*)(-?\d+(?:\.\d+)?)(?!\d|\.\d)/i)?.[1]);if(!isFinite(val)||Math.abs(val)>200)continue;
        const prev=Number(s.match(/\bfrom\s+(-?\d+(?:\.\d+)?)\s+(?:(?:the|a)\s+)?(?:prior week|previous week|last week|week earlier|week ago)/i)?.[1]);found.push({value:val,previous:isFinite(prev)&&Math.abs(prev)<=200?prev:null,date,source:'eOption',kind:'报道'});}
      }catch{}}
    }return best(found);}
  function official(raw,now){const rows=[];for(const r of raw.match(/<tr\b[^>]*>[\s\S]*?<\/tr>/gi)||[]){const c=(r.match(/<td\b[^>]*>[\s\S]*?<\/td>/gi)||[]).map(text);
    const d=c[0]?.match(/^(\d{2})\/(\d{2})\/(\d{4})$/);if(!d||!/^[-+]?\d+(\.\d+)?$/.test(c[1])||Math.abs(Number(c[1]))>200)continue;
    try{rows.push({date:iso(d[3]+'-'+d[1]+'-'+d[2],now),value:Number(c[1]),source:'NAAIM 官网（延迟）',kind:'调查'})}catch{}}
    const v=best(rows);v.previous=rows.filter(r=>r.date<v.date).sort((a,b)=>b.date.localeCompare(a.date))[0]?.value??null;return v;}
  function archive(raw,now){const r=raw.trim().split(/\r?\n/);if(r.length<3||r[0]!=='Date,Fear Greed,Rating')fail();
    const row=s=>{const [d,v,label]=s.split(',');if(!v?.trim()||!isFinite(+v)||+v<0||+v>100||!['greed','extreme greed','neutral','fear','extreme fear'].includes(label))fail();return [iso(d,now),+v]};
    const [date,value]=row(r.at(-1)),[prev,previous]=row(r.at(-2));if(date<=prev||now-Date.parse(date)>7*DAY)fail();return {value,previous,date,source:'CNN 每日备份',kind:'日线'};}
  function cnn(raw,now){const v=JSON.parse(raw).fear_and_greed,t=Date.parse(v?.timestamp);if(!Number.isFinite(v?.score)||v.score<0||v.score>100||!isFinite(t)||t>now+300000)fail();
    return {value:v.score,previous:Number.isFinite(v.previous_close)?v.previous_close:null,date:PairMath.nyDay(t),stamp:t,source:'CNN 直连',kind:'源时间'};}
  function period(v){if(v?.kind!=='报道')return v.date;const t=new Date(v.date);t.setUTCDate(t.getUTCDate()-(t.getUTCDay()+4)%7);return t.toISOString().slice(0,10);}
  function order(a,b){return period(a).localeCompare(period(b)) || ((a.kind!=='报道')-(b.kind!=='报道')) ||
    ((a.kind==='源时间')-(b.kind==='源时间')) || ((a.source==='AAII 官网')-(b.source==='AAII 官网')) || ((a.stamp||0)-(b.stamp||0)) || a.date.localeCompare(b.date);}
  function best(rows){if(!rows.length)fail();return rows.sort(order).at(-1);}
  async function load(k,get,now=Date.now(),old=null){
    const read=(id,fn)=>get(id).then(s=>fn(s,now));
    if(k==='prices'){const entries=await Promise.all(symbols.map(async sym=>{for(const h of ['query1','query2'])try{const v=PairMath.parseYahoo(JSON.parse(await get(h+sym)),sym,now);if(old?.series?.[sym]?.quoteTime>v.quoteTime||v.currency!=='USD')continue;return [sym,v]}catch{}throw Error(sym+' 行情不可用')}));return {series:Object.fromEntries(entries)};}
    if(k==='cnn'){let live;try{live=await read('cnn',cnn);if(live.date===PairMath.nyDay(now))return live}catch{}
      try{const day=await read('archive',archive);return live?best([live,day]):day}catch{if(live)return live;throw Error('CNN 及每日备份暂不可用');}}
    const paths=k==='aaii'?[['aaii',aaii],['table',table],['AAIIReport',(s,t)=>reports(s,t,'AAII')]]:[['NAAIMReport',(s,t)=>reports(s,t,'NAAIM')],['official',official]];
    const results=await Promise.allSettled(paths.map(([id,fn])=>read(id,fn)));return best(results.filter(x=>x.status==='fulfilled').map(x=>x.value));}
  return {load,best,order,period,archive,reports,table,official,aaii,cnn,symbols};
})();
if(typeof module!=='undefined')module.exports=Feeds;
