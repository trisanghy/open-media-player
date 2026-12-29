// Standalone regression: node TVReceiverLyricsTests.js [PlayerTVOutput.swift]
// Exercise the actual embedded receiver JavaScript with a deterministic DOM/clock.
// A real TV/WebView is still required to verify compositor behavior visually.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const swift = fs.readFileSync(process.argv[2] || path.join(__dirname, 'PlayerTVOutput.swift'), 'utf8');
const js = swift.match(/<script>\n([\s\S]*?)<\/script><\/body><\/html>/)[1];

function receiver() {
  let now = 1000, writes = 0, scroll = 0, audioClock = 0, audioWrites = 0, responseStatus=200, responseBody='';
  const elems = new Map();
  const box = {style: {}, children: [], appendChild(frag) { this.children.push(...frag.children); }};
  Object.defineProperty(box, 'textContent', {set() { this.children = []; }});
  const wrap = {clientHeight: 400, clientWidth: 600, scrollHeight: 2000};
  Object.defineProperty(wrap, 'scrollTop', {get() { return scroll; }, set(v) { scroll = v; writes++; }});
  const noop = () => {};
  const ctx = {createLinearGradient: () => ({addColorStop: noop}), clearRect: noop,
    beginPath: noop, moveTo: noop, quadraticCurveTo: noop, lineTo: noop, stroke: noop, closePath: noop, fill: noop};
  const audio = {readyState: 4, paused: false, seeking:false, pause(){this.paused=true;}, play(){this.paused=false;}, volume:1, muted:false};
  Object.defineProperty(audio, 'currentTime', {get() {return audioClock;}, set(v) {audioWrites++; audioClock=v;}});
  elems.set('lyricsWrap', wrap); elems.set('lyrics', box); elems.set('audio', audio);
  elems.set('wave', {width: 900, height: 140, getContext: () => ctx});
  class MockXHR {open(){} setRequestHeader(){} send(){this.status=responseStatus;this.responseText=responseBody;this.onload();}}
  const context = vm.createContext({console, XMLHttpRequest:MockXHR,performance: {now: () => now},
    window: {addEventListener: noop, matchMedia: () => ({matches: false})},
    document: {activeElement:{},body:{},getElementById(id) {if (!elems.has(id)) elems.set(id, {style: {},getAttribute(){return '';},setAttribute(){},removeAttribute(){},focus(){}}); return elems.get(id);},
      addEventListener: noop, createDocumentFragment: () => ({children: [], appendChild(n) {this.children.push(n);}}),
      createElement() {const node = {offsetHeight: 50}; Object.defineProperty(node, 'offsetTop', {get() {return parseFloat(box.style.paddingTop || '0') + box.children.indexOf(node) * 50;}}); return node;}},
    requestAnimationFrame: noop, setTimeout: noop, setInterval: noop});
  const hook = `globalThis.receiverTest={build:buildLyrics, frame:frame, line:function(){return active},
    configure:function(s,granted,elapsed){snapshot=s;visible=true;listen=true;audioKey=s.audio;routeGranted=granted;clock=elapsed;anchor=performance.now()},
    refresh:function(){if(typeof refreshLyricViewport==='function')refreshLyricViewport()},
    seekReset:function(){if(typeof lastLyricTime!=='undefined')lastLyricTime=null},
    sync:function(s,t){snapshot=s;listen=true;audioKey=s.audio;routeGranted=false;syncAudio(s,t)},
    align:function(s,t){if(typeof alignAudio==='function')alignAudio(s,t)},poll:function(){token='test';visible=true;listen=true;poll()},isSnapshot:function(){return !!snapshot}};})();`;
  const cut=js.lastIndexOf("try{var saved=localStorage.getItem");
  assert.ok(cut>0, 'receiver bootstrap marker');
  vm.runInContext(js.slice(0,cut)+hook,context);
  const api=context.receiverTest;
  const song={track:'one',timeline:'one:0',title:'test',plain:'',lyrics:Array.from({length:90},(_,i)=>({t:i,text:`line ${i}`})),speed:1,playing:true,offset:0,audio:'file',duration:30};
  function render(t,grant=true,clock=t) {audioClock=t;api.configure(song,grant,clock);now+=16;api.frame(now);}
  return {api,song,render,box,wrap,audio,scrollWrites:()=>writes,audioWrites:()=>audioWrites,sampleAudio(t){audioClock=t;},tick(ms){now+=ms;},advance(ms){now+=ms;api.frame(now);},receive(s,status=200){responseStatus=status;responseBody=JSON.stringify(s);now+=140;api.poll();api.frame(now);}};
}

const tests = {
  'stationary rows and at most one scroll write per transition': () => {
    const r=receiver();r.api.build(r.song);r.render(0);const before=r.scrollWrites();
    r.render(1);r.render(2);assert.equal(r.scrollWrites(),before,'visible rows must stay stationary');
    r.render(3);const after=r.scrollWrites();assert.equal(after-before,1);
    for(let i=0;i<40;i++)r.advance(16);
    assert.equal(r.scrollWrites(),after,'no frame-by-frame scroll writes');
    assert.equal(r.api.line(),3);assert.equal(r.box.children[3].className,'line active');
  },
  'ungranted audio does not select the wrong lyric': () => {
    const r=receiver();r.api.build(r.song);r.render(10,false,3.2);assert.equal(r.api.line(),3);
  },
  'small backwards correction is stable; explicit backwards seek is allowed': () => {
    const r=receiver();r.api.build(r.song);r.render(5.05);r.render(4.95);assert.equal(r.api.line(),5);
    r.song.timeline='one:1';r.render(2.2);assert.equal(r.api.line(),2);
    r.song.timeline='one:2';r.render(1.97);assert.equal(r.api.line(),1);
  },
  'startup clock bounce for first 30 seconds never reverses highlighted row': () => {
    const r=receiver();r.api.build(r.song);let last=-1;
    for(let sec=1;sec<=35;sec++){
      r.render(sec+.05,true,sec+.05);assert.ok(r.api.line()>=last);last=r.api.line();
      if(sec<=30){r.render(sec-1.1,false,sec-1.1);assert.equal(r.api.line(),last,'large backwards clock correction must not imitate a seek');}
    }
    assert.equal(r.api.line(),35);
  },
  'actual polling path ignores rollback and reconnect without a timeline change': () => {
    const r=receiver();const s={...r.song,music:true,playing:true,audio:'',artist:'',bands:[],cover:'',volume:.8,canSeek:true};
    r.receive({...s,elapsed:8.1});assert.ok(r.api.isSnapshot());assert.equal(r.api.line(),8);
    r.receive({...s,elapsed:6.2});assert.ok(r.api.isSnapshot());assert.equal(r.api.line(),8);
    r.receive(s,503);assert.equal(r.api.isSnapshot(),false);
    r.receive({...s,elapsed:7});assert.ok(r.api.isSnapshot());assert.equal(r.api.line(),8);
    r.receive({...s,timeline:'one:explicit-seek',elapsed:2.2,seeking:true});assert.ok(r.api.isSnapshot());assert.equal(r.api.line(),2);
  },
  'title and unused plain-lyrics refresh do not rebuild timed lines': () => {
    const r=receiver();r.api.build(r.song);r.render(6);const first=r.box.children[0];
    r.song.title='resolved title';r.song.plain='late plain metadata';r.api.build(r.song);assert.equal(r.box.children[0],first);
    r.render(4);assert.equal(r.api.line(),6);
  },
  'audio alignment does not seek repeatedly while decoder is seeking': () => {
    const r=receiver();r.api.build(r.song);r.sampleAudio(0);r.api.sync(r.song,12);const first=r.audioWrites();assert.equal(first,1);
    r.audio.seeking=true;
    for(let i=0;i<10;i++){r.sampleAudio(0);r.tick(140);r.api.sync(r.song,12+i*.14);}
    assert.equal(r.audioWrites(),first,'never interrupt an in-flight seek');
    r.audio.seeking=false;r.sampleAudio(13.4);r.tick(140);r.api.sync(r.song,13.4);assert.equal(r.audioWrites(),first);
  },
  'brief drift during startup does not trigger seek; sustained drift is corrected once': () => {
    const r=receiver();r.sampleAudio(10);r.api.sync(r.song,10);const before=r.audioWrites();
    r.sampleAudio(7);r.tick(140);r.api.sync(r.song,10.14);r.sampleAudio(10.28);r.tick(140);r.api.sync(r.song,10.28);assert.equal(r.audioWrites(),before);
    for(let i=0;i<4;i++){r.tick(140);r.sampleAudio(7);r.api.sync(r.song,11+i*.14);}
    assert.equal(r.audioWrites(),before+1);r.sampleAudio(7);r.tick(140);r.api.sync(r.song,11.7);assert.equal(r.audioWrites(),before+1);
  },
  'audio clock only used when aligned with the correct timeline': () => {
    const r=receiver();r.api.build(r.song);r.sampleAudio(10);r.api.align(r.song,10);
    r.render(10.8,true,10.2);assert.equal(r.api.line(),10);
    r.song.timeline='one:seek';r.render(10.8,true,2.2);assert.equal(r.api.line(),2,'old decoder position must not undo server-confirmed rewind');
  },
  'track change resets position and does not rebuild unchanged lyrics': () => {
    const r=receiver();r.api.build(r.song);r.render(15.3);const first=r.box.children[0];
    r.api.build(r.song);assert.equal(r.box.children[0],first);
    r.song.track='two';r.song.timeline='two:0';r.api.build(r.song);r.render(0.1);assert.equal(r.api.line(),0);
    assert.notEqual(r.box.children[0],first);
  },
  'resize and plain lyrics do not leave stale selection': () => {
    const r=receiver();r.api.build(r.song);r.render(9.2);r.wrap.clientHeight=300;r.api.refresh();
    assert.equal(r.api.line(),9);assert.equal(r.box.children[9].className,'line active');
    r.song.track='plain';r.song.timeline='plain:0';r.song.lyrics=[];r.song.plain='First\nSecond';r.api.build(r.song);r.render(0);
    assert.equal(r.wrap.scrollTop,0);assert.equal(r.box.children.length,2);assert.equal(r.box.children[0].className,'line plain');
  }
};
let failures=0;
for(const [name,test] of Object.entries(tests)){try{test();console.log('PASS '+name);}catch(e){failures++;console.error('FAIL '+name+': '+e.message);}}
if(failures)process.exitCode=1;
