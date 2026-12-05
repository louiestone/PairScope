// Use exchange dates for both alignment and close confirmations.
const ny = new Intl.DateTimeFormat('en-CA',{timeZone:'America/New_York',year:'numeric',month:'2-digit',day:'2-digit'});
const nyDay = ms => ny.format(ms);
function parseYahoo(root, symbol, now=Date.now()) {
  const r=root.chart&&root.chart.result&&root.chart.result[0];
  if (!r||r.meta.symbol.toUpperCase()!==symbol) throw Error(symbol+' 返回标的不符');
  const m=r.meta,t=r.timestamp,c=r.indicators.quote[0].close,reg=m.currentTradingPeriod&&m.currentTradingPeriod.regular;
  if (!t||!c||t.length!==c.length||!reg||!Number.isFinite(m.regularMarketPrice)||m.regularMarketPrice<=0||!Number.isFinite(m.regularMarketTime)) throw Error(symbol+' 行情不完整');
  const qt=m.regularMarketTime*1000;
  if (qt>now+300000) throw Error(symbol+' 行情时间异常');
  const bars=t.map((x,i)=>({time:x*1000,day:nyDay(x*1000),close:c[i]})).sort((a,b)=>a.time-b.time);
  if (bars.length<3||new Set(bars.map(x=>x.day)).size!==bars.length) throw Error(symbol+' 日期无效');
  const last=bars.find(x=>x.day===nyDay(qt));
  if (last&&(last.close===null||(qt>=reg.start*1000&&qt<=reg.end*1000))) last.close=m.regularMarketPrice;
  return {symbol,bars,quote:m.regularMarketPrice,quoteTime:qt,regularStart:reg.start*1000,regularEnd:reg.end*1000,currency:m.currency||'',fetchedAt:now};
}
function complete(series,bar,now) {
  const today=nyDay(now);
  return bar.day<today||(bar.day===today&&bar.day===nyDay(series.regularEnd)&&now>=series.regularEnd+60000&&series.quoteTime>=series.regularEnd-60000);
}
function positive(x) {return Number.isFinite(x)&&x>0;}
function pair(a,b,n,now=Date.now()) {
  const top=new Map(a.bars.map(x=>[x.day,x])),points=[];
  const ratios=b.bars.map(x=>{const y=top.get(x.day);return y&&positive(y.close)&&positive(x.close)?y.close/x.close:null;});
  for(let i=n;i<b.bars.length;i++) if(positive(ratios[i])&&positive(ratios[i-n])) {
    const bar=b.bars[i];points.push({day:bar.day,value:(ratios[i]/ratios[i-n]-1)*100,index:i,complete:complete(a,top.get(bar.day),now)&&complete(b,bar,now)});
  }
  const closed=points.filter(x=>x.complete),crosses=[];
  for(let i=1;i<closed.length;i++) {const p=closed[i-1],q=closed[i];if(q.index!==p.index+1)continue;if(p.value<=0&&q.value>0)crosses.push({...q,up:true});else if(p.value>=0&&q.value<0)crosses.push({...q,up:false});}
  return {symbol:a.symbol,benchmark:b.symbol,points,crosses,latest:points[points.length-1]||null,quoteTime:Math.min(a.quoteTime,b.quoteTime),quoteSkew:Math.abs(a.quoteTime-b.quoteTime)};
}
function rsi(s,n=6,now=Date.now()) {
  const points=[];let prev=null,count=0,gain=0,loss=0;
  s.bars.forEach((bar,index)=>{
    if(!positive(bar.close)){prev=null;count=0;gain=0;loss=0;return;}
    if(prev===null){prev=bar.close;return;}
    const delta=bar.close-prev;prev=bar.close;count++;
    if(count<=n){gain+=Math.max(delta,0);loss+=Math.max(-delta,0);if(count<n)return;gain/=n;loss/=n;}
    else {gain=(gain*(n-1)+Math.max(delta,0))/n;loss=(loss*(n-1)+Math.max(-delta,0))/n;}
    points.push({day:bar.day,value:gain+loss===0?50:100*gain/(gain+loss),index,complete:complete(s,bar,now)});
  });
  const closed=points.filter(x=>x.complete),entries=[];
  for(let i=1;i<closed.length;i++){const a=closed[i-1],b=closed[i];if(b.index===a.index+1&&((a.value<75&&b.value>=75)||(a.value>22&&b.value<=22)))entries.push(b);}
  return {points,entries,latest:points[points.length-1]||null};
}

const PairMath = {parseYahoo,pair,rsi,nyDay};
if(typeof module!=='undefined') module.exports=PairMath;
