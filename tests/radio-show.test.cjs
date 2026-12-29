const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const castScript=fs.readFileSync('MyRadio/RadioCast.swift','utf8').split('##"""')[1].split('"""##')[0];
const show=castScript+fs.readFileSync('MyRadio/RadioShow.swift','utf8').split('##"""')[1].split('"""##')[0];
const main=fs.readFileSync('MyRadio/ContentView.swift','utf8');
new vm.Script(show);
function load(){
 const ctx=vm.createContext({URL,setTimeout,clearTimeout,document:{addEventListener(){}}});
 const cut=(a,b)=>main.slice(main.indexOf(a),main.indexOf(b,main.indexOf(a)));
 vm.runInContext("const window={};let uniqueState={seen:{},newsTitles:[],talk:{}};let startRadio,playing=false;const $=id=>/^cast/.test(id)?null:({});function dateIndex(){return 7}"
  +cut('function readingText(','function pronunciationText(')+cut('function contentKey(','function articleKeys(')+cut('function headline(','const NEWS_MAX_AGE_MS')+cut('function unseenNews(','window.radioNewsDidFinish')
  +show+';Object.assign(globalThis,{NETA,STORIES,PUNS,DOJO_IN,DOJO_OUT,QUIZ,ASK,TALK,NEWS_IN,DAY_OUT,NEWS_KINDS,CASTS,castNow:()=>cast,script,state:uniqueState})',ctx);
 return ctx;
}
const news=(title,h=1,id=title)=>({id,title,source:'テスト新聞',url:'https://example.com/'+encodeURIComponent(id),publishedAt:Date.now()-h*3600000});
test('every script parses into lines for both hosts with known cues',()=>{
 const c=load();
 const all=[...c.NETA.map(x=>x[2]),...c.STORIES.map(x=>x[2]),...c.QUIZ.map(x=>x[3]),...c.ASK.map(x=>x[1]),...Object.values(c.TALK).flat(),...c.DAY_OUT];
 for(const text of [...all,...c.DOJO_IN,...c.DOJO_OUT,...c.NEWS_IN.first,...c.NEWS_IN.next]){
  for(const raw of text.trim().split('\n'))assert.match(raw.trim(),/^(?:[HG]:.+|@(?:rim|[\d.]+))$/,raw);
 }
 for(const text of all)assert.equal(new Set(c.script(text).map(l=>l.who)).size,2,text.slice(0,30));
 for(const [kind] of c.NEWS_KINDS)assert(c.TALK[kind]?.length>=2,kind);
 for(const kind of ['serious','other'])assert(c.TALK[kind].length>=2);
});
test('grave headlines never receive a joke; harmful ones are skipped',()=>{
 const c=load();
 for(const t of ['住宅で火災 2人死亡','震度5弱の地震','バスの事故で10人けが','金メダリストが死去','パンダの赤ちゃんが死亡','バスがマンションに突っ込む 運転手や乗客15人救急搬送','5棟が全焼 逃げ遅れか'])assert.equal(c.newsKind(t).kind,'serious',t);
 assert.equal(c.newsKind('性的暴行の疑い').kind,'skip');
 assert.equal(c.newsKind('がんばる受験生に合格弁当').kind,'food');
 assert.equal(c.newsKind('動物園でペンギンの行進').kind,'animal');
 assert.equal(c.newsKind('首相が会見').kind,'politics');
 assert.equal(c.newsKind('高校ラグビー大会が開幕').kind,'sports');
 assert.equal(c.newsKind('大手銀行を買収').kind,'money');
 assert.equal(c.newsKind('チームジャパンが集合').kind,'other');
});
test('news selection keeps one grave story first, avoids repeats and old items',()=>{
 const c=load();
 const picked=c.chooseNews([[news('住宅で火災 2人死亡'),news('震度4の地震を観測'),news('古いゲームの発売',24*9)],[news('動物園でペンギンの行進が始まる'),news('新作ゲームが来春に発売へ')]]);
 assert.equal(picked[0].title,'住宅で火災 2人死亡');
 assert.equal(picked.filter(n=>c.newsKind(n.title).kind==='serious').length,1);
 const item=c.newsItem(news('動物園でペンギンの行進が始まる'),true);
 assert(item.lines.some(l=>l.text.includes('ペンギン')));
 assert(!item.lines.some(l=>/\{\w\}/.test(l.text)));
 assert.match(item.lines[item.headCount-1].text,/^(今日|昨日)、テスト新聞が伝えました。/);
});
test('corners do not repeat until everything has been used',()=>{
 const c=load();
 const seen=new Set();for(let i=0;i<7;i++){const s=c.storyItem();c.markUsed(...s.use);seen.add(s.title)}
 assert.equal(seen.size,7);
 for(let i=0;i<400;i++){const d=new Date(2027,0,1+i);const n=c.netaItem(d);assert(n.lines.length>3);c.markUsed(...n.use)}
 for(let i=0;i<30;i++){assert(!c.dojoItem().lines.some(l=>/undefined|\{/.test(l.text)));const q=c.quizItem();c.markUsed(...q.use);c.askItem()}
});
test('date page parser reads safe events only',()=>{
 const c=load();
 const page='12月27日は…\n\n== できごと ==\n537年 - 古すぎる出来事がありました\n1831年 - ビーグル号がイギリスを出航（航海は5年に及んだ）。\n1900年 – 列車の事故で多数が死亡。\n2025年 - 新しすぎる出来事がありました\n\n== 誕生日 ==\n1822年 - ルイ・パスツール、生化学者の誕生';
 const e=c.parseDayEvents(page,2026);
 assert.equal(e.length,1);assert.equal(e[0].text,'ビーグル号がイギリスを出航');
 const item=c.dayItem(page,new Date(2026,11,27));assert.match(item.lines[1].text,/1831年の12月27日/);
 assert.equal(c.dayItem(''),null);
});
test('AI dialogue is accepted only in format and without invented numbers',()=>{
 const c=load();c.setCast(new Date(2027,0,4));const ok='ハル：わあ、すごい。\nゲン：20年は長いですね。\nハル：私は三日で飽きるのに。\nゲン：それも才能です。';
 assert.equal(c.parseTalkAI(ok,'開館20年の水族館').length,4);
 assert.equal(c.parseTalkAI(ok,'水族館の記念日'),null);
 assert.equal(c.parseTalkAI('いい話ですね。','水族館'),null);
 assert.equal(c.parseTalkAI(ok+'\nハル：事故で死亡だって。','開館20年'),null);
});

const onDay=(c,i)=>c.setCast(new Date(2027,0,3+i));
test('a different pair hosts every weekday, and the same weekday brings them back',()=>{
 const c=load();
 assert.equal(c.CASTS.length,7);
 const names=c.CASTS.flatMap(x=>[x.haru.n,x.gen.n]);assert.equal(new Set(names).size,14);
 for(let i=0;i<7;i++){
  const today=onDay(c,i),next=c.CASTS[(i+1)%7];
  assert.equal(today.day,'日月火水木金土'[i]+'曜');
  assert.equal(onDay(c,i+7),today);
  const voices=x=>[x.haru.v.style,x.gen.v.style];
  assert.equal(new Set(voices(today)).size,2);
  assert(!voices(today).some(v=>voices(next).includes(v)),today.day+' shares a voice with the next day');
  for(const h of [today.haru,today.gen]){assert(h.v.style>=10000&&h.v.style<=10008);assert.equal(h.m,h.v.style<=10002,h.n);assert(h.p.length<=90);}
 }
});
test('every line of every pair uses only that day\'s names',()=>{
 const c=load();const names=c.CASTS.flatMap(x=>[x.haru.n,x.gen.n]);
 for(let i=0;i<7;i++){
  const today=onDay(c,i),others=names.filter(n=>n!==today.haru.n&&n!==today.gen.n);
  const texts=[...c.NETA.map(x=>x[2]),...c.STORIES.map(x=>x[2]),...c.QUIZ.map(x=>x[3]),...c.ASK.map(x=>x[1]),...Object.values(c.TALK).flat(),...c.DAY_OUT,...c.DOJO_IN,...c.DOJO_OUT,...today.intro,...today.outro,...today.chats.map(x=>x[2])];
  for(const t of texts)for(const l of c.script(t)){
   for(const n of others)assert(!new RegExp(n+'(さん|です)').test(l.text),today.day+': '+l.text);
   if(today.haru.m&&l.who==='haru')assert(!/私(?![^「]*」)/.test(l.text),l.text);
  }
  assert.match(c.dojoItem().title,new RegExp(today.gen.n));
  for(const x of today.intro){assert.match(x,new RegExp('H:.*'+today.haru.n+'です'));assert.match(x,new RegExp('G:.*'+today.gen.n+'です'));}
  const seen=new Set();for(let n=0;n<today.chats.length;n++){const t=c.chatItem();c.markUsed(...t.use);seen.add(t.title);assert(t.lines.length>=6)}
  assert.equal(seen.size,today.chats.length);
  const last=c.closingLines().at(-1).text;assert(last.includes(c.CASTS[(i+1)%7].haru.n)&&last.includes(c.CASTS[(i+1)%7].gen.n));
 }
});
