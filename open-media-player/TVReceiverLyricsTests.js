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
  let now = 1000, writes = 0, scroll = 0;
  const elems = new Map();
  const box = {style: {}, children: [], appendChild(frag) { this.children.push(...frag.children); }};
  Object.defineProperty(box, 'textContent', {set() { this.children = []; }});
  const wrap = {clientHeight: 400, clientWidth: 600, scrollHeight: 2000};
  Object.defineProperty(wrap, 'scrollTop', {get() { return scroll; }, set(v) { scroll = v; writes++; }});
  const noop = () => {};
  const ctx = {createLinearGradient: () => ({addColorStop: noop}), clearRect: noop,
    beginPath: noop, moveTo: noop, quadraticCurveTo: noop, lineTo: noop, stroke: noop, closePath: noop, fill: noop};
  const audio = {currentTime: 0, readyState: 4, paused: false};
  elems.set('lyricsWrap', wrap); elems.set('lyrics', box); elems.set('audio', audio);
  elems.set('wave', {width: 900, height: 140, getContext: () => ctx});
  const context = vm.createContext({console, performance: {now: () => now},
    window: {addEventListener: noop, matchMedia: () => ({matches: false})},
    document: {getElementById(id) {if (!elems.has(id)) elems.set(id, {style: {}}); return elems.get(id);},
      addEventListener: noop, createDocumentFragment: () => ({children: [], appendChild(n) {this.children.push(n);}}),
      createElement() {const node = {offsetHeight: 50}; Object.defineProperty(node, 'offsetTop', {get() {return parseFloat(box.style.paddingTop || '0') + box.children.indexOf(node) * 50;}}); return node;}},
    requestAnimationFrame: noop, setTimeout: noop, setInterval: noop});
  const hook = `globalThis.receiverTest={build:buildLyrics, frame:frame, line:function(){return active},
    configure:function(s,granted,elapsed){snapshot=s;visible=true;listen=true;audioKey=s.audio;routeGranted=granted;clock=elapsed;anchor=performance.now()},
    refresh:function(){if(typeof refreshLyricViewport==='function')refreshLyricViewport()},
    seekReset:function(){if(typeof lastLyricTime!=='undefined')lastLyricTime=null}};})();`;
  const cut=js.lastIndexOf("try{var saved=localStorage.getItem");
  assert.ok(cut>0, 'receiver bootstrap marker');
  vm.runInContext(js.slice(0,cut)+hook,context);
  const api=context.receiverTest;
  const song={track:'one',title:'test',plain:'',lyrics:Array.from({length:30},(_,i)=>({t:i,text:`line ${i}`})),speed:1,playing:true,offset:0,audio:'file',duration:30};
  function render(t,grant=true,clock=t) {audio.currentTime=t;api.configure(song,grant,clock);now+=16;api.frame(now);}
  return {api,song,render,box,wrap,scrollWrites:()=>writes,advance(ms){now+=ms;api.frame(now);}};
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
  'small backwards correction is stable; backwards seek is allowed': () => {
    const r=receiver();r.api.build(r.song);r.render(5.05);r.render(4.95);assert.equal(r.api.line(),5);
    r.render(2.2);assert.equal(r.api.line(),2);r.render(2.08);r.api.seekReset();r.render(1.97);assert.equal(r.api.line(),1);
  },
  'track change resets position and does not rebuild unchanged lyrics': () => {
    const r=receiver();r.api.build(r.song);r.render(15.3);const first=r.box.children[0];
    r.api.build(r.song);assert.equal(r.box.children[0],first);
    r.song.track='two';r.api.build(r.song);r.render(0.1);assert.equal(r.api.line(),0);
    assert.notEqual(r.box.children[0],first);
  },
  'resize and plain lyrics do not leave stale selection': () => {
    const r=receiver();r.api.build(r.song);r.render(9.2);r.wrap.clientHeight=300;r.api.refresh();
    assert.equal(r.api.line(),9);assert.equal(r.box.children[9].className,'line active');
    r.song.track='plain';r.song.lyrics=[];r.song.plain='First\nSecond';r.api.build(r.song);r.render(0);
    assert.equal(r.wrap.scrollTop,0);assert.equal(r.box.children.length,2);assert.equal(r.box.children[0].className,'line plain');
  }
};
let failures=0;
for(const [name,test] of Object.entries(tests)){try{test();console.log('PASS '+name);}catch(e){failures++;console.error('FAIL '+name+': '+e.message);}}
if(failures)process.exitCode=1;
