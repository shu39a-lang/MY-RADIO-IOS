const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const source=fs.readFileSync('MyRadio/ContentView.swift','utf8');
const ctx=vm.createContext({});
vm.runInContext(source.slice(source.indexOf("const PREFS="),source.indexOf('let weatherData=null'))+';globalThis.PREFS=PREFS',ctx);
const areas=(name,o)=>[{area:{name},...o}];
const morning=[{timeSeries:[
 {timeDefines:['2026-12-27T05:00:00+09:00','2026-12-28T00:00:00+09:00'],areas:areas('中部',{weathers:['くもり　後　雨　所により　夕方　雷','晴れ']})},
 {timeDefines:['2026-12-27T06:00:00+09:00','2026-12-27T12:00:00+09:00','2026-12-27T18:00:00+09:00','2026-12-28T00:00:00+09:00'],areas:areas('中部',{pops:['90','60','20','0']})},
 {timeDefines:['2026-12-27T09:00:00+09:00','2026-12-27T00:00:00+09:00','2026-12-28T00:00:00+09:00','2026-12-28T09:00:00+09:00'],areas:areas('大分',{temps:['9','9','-1','12']})}]}];
test('prefecture list has 47 entries with forecast office codes',()=>{
 assert.equal(ctx.PREFS.length,47);
 const code=n=>ctx.PREFS.find(p=>p.n===n).c;
 assert.equal(code('東京都'),'130000');assert.equal(code('大分県'),'440000');assert.equal(code('福岡県'),'400000');
 assert.equal(code('北海道'),'016000');assert.equal(code('沖縄県'),'471000');
});
test('morning reads today, evening reads tomorrow',()=>{
 assert.equal(ctx.weatherLine(morning,'440000',new Date('2026-12-27T07:00:00+09:00')),
  '今日の大分県中部の天気は、くもりのち雨、所により夕方雷。最高気温は9度の予想です。降水確率は90パーセントなので、傘があると安心です。');
 // The 06-12 slot has passed by 13:00.
 assert.match(ctx.weatherLine(morning,'440000',new Date('2026-12-27T13:00:00+09:00')),/60パーセント/);
 assert.equal(ctx.weatherLine(morning,'440000',new Date('2026-12-27T18:00:00+09:00')),
  '明日の大分県中部の天気は、晴れ。最高気温は12度の予想です。降水確率は0パーセントです。');
});
test('stale or malformed forecasts are never spoken',()=>{
 assert.equal(ctx.weatherLine(morning,'440000',new Date('2026-12-30T07:00:00+09:00')),'');
 for(const bad of [null,[],[{}],[{timeSeries:[]}]])assert.equal(ctx.weatherLine(bad,'440000'),'');
 assert.equal(ctx.weatherLine(morning,'999999'),'');
});
test('name is addressed once and broken settings fall back',()=>{
 assert.equal(ctx.callName('しゅう'),'しゅうさん');assert.equal(ctx.callName('はなちゃん'),'はなちゃん');assert.equal(ctx.callName(' '),'');
 assert.equal(ctx.readYou('broken').music,0.35);
 const y=ctx.readYou(JSON.stringify({name:' しゅう ',pref:'1',music:9}));
 assert.equal(y.name,'しゅう');assert.equal(y.pref,'');assert.equal(y.music,0.35);
});
