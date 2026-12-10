#!/bin/bash
# All Self Web updater 4.58. Use verified local 4.57 installer; no credentials needed.
set -euo pipefail
umask 077
base=${1:-"$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.57.command"}
out="$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.58.command"
mkdir -p "$HOME/Downloads"
if [ ! -f "$base" ]; then echo "Thiếu bộ cài V4.57: $base" >&2; exit 1; fi
python3 - "$base" "$out" <<'PY'
import base64,hashlib,io,os,pathlib,re,sys,tempfile,zipfile
src,out=map(pathlib.Path,sys.argv[1:]); s=src.read_text(encoding='utf-8')
m=re.search(r"^b=base64\.b64decode\('([A-Za-z0-9+/=]+)'\)$",s,re.M)
if not m or 'All Self 4.57' not in s:raise SystemExit('Cần bộ cài All Self V4.57 nguyên bản.')
b=base64.b64decode(m[1],validate=True); digest=hashlib.sha256(b).hexdigest()
if "assert hashlib.sha256(b).hexdigest()=='"+digest+"'" not in s:raise SystemExit('Checksum nguồn không hợp lệ.')
with zipfile.ZipFile(io.BytesIO(b)) as z:
    if z.testzip():raise SystemExit('Payload hỏng.')
    entries={i.filename:(i,z.read(i)) for i in z.infolist()}
def edit(name,transform):
    i,data=entries[name]; data=transform(data.decode()).encode();entries[name]=(i,data)
    if name.endswith('.py'):compile(data,name,'exec')
def once(s,a,b):
    if s.count(a)!=1:raise SystemExit('Không khớp nguồn: '+a[:100])
    return s.replace(a,b,1)
# A plain transcript may omit the user heading and all role attributes.
# Count only exact prompt lines preceding an assistant heading; require the
# latest reply boundary and every attachment name for the fallback receipt.
plain=r''' const plainProof=(()=>{
  const lines=plainThread().split(/\r?\n/).map(clean).filter(Boolean);
  const heads=lines.map((v,i)=>/^(?:ChatGPT said|ChatGPT đã nói|ChatGPT trả lời)\s*:?$/i.test(v)?i:-1).filter(i=>i>=0);
  const needle=clean(prompt);let total=0,latest=false;
  for(let h=0;h<heads.length;h++){
    const i=heads[h],lo=h?heads[h-1]+1:0,hi=heads[h+1]??lines.length;
    let found=-1;
    for(let j=i-1;j>=lo&&j>=i-24;j--){
      if(lines[j]===needle){found=j;break;}
    }
    if(found<0)continue;
    if(!lines.slice(found+1,i).every(v=>names.some(n=>v===clean(n))))continue;
    const reply=lines.slice(i+1,hi).join(' ');
    const evidence=lines.slice(Math.max(lo,found-8),hi).join(' ');
    if(!names.every(n=>evidence.includes(clean(n))))continue;
    total++;if(h===heads.length-1&&reply)latest=true;
  }
  return {total,latest};
 })();
'''
def attach(a):
    a=once(a," if(action==='count')return String(count);",plain+" if(action==='count')return String(Math.max(count,plainProof.total));")
    return once(a," return count>Number(action)&&users.length&&matches(users.at(-1).text)?'SENT':'UNKNOWN';", " return count>Number(action)&&users.length&&matches(users.at(-1).text)?'SENT':(!users.length&&plainProof.latest&&plainProof.total>Number(action)?'SENT_PLAIN':'UNKNOWN');")
edit('attachments.py',attach)
def web(w):
    return once(w,'        deadline=time.monotonic()+20\n        for _ in range(25):','        deadline=time.monotonic()+90\n        for _ in range(150):')
edit('web.py',web)
def swift(w):
    w=once(w,'    var attachedFiles:[URL]=[], clipboardFiles=Set<URL>()','    var attachedFiles:[URL]=[], clipboardFiles=Set<URL>()\n    var pendingDraft458:(text:String,files:[URL])?\n    var nextCheck458:TimeInterval=0')
    w=once(w,'    @objc func clearManual(){chatInput.string="";', '    @objc func clearManual(){pendingDraft458=nil;chatInput.string="";')
    w=once(w,'    @objc func checkManual(){runBrowser("manual-check",text:"",manual:true)}','''    func finishDraft458(_ text:String,_ files:[URL]){
        pendingDraft458=nil
        if chatInput.string==text {chatInput.string="";discardFiles(files);updateAttachmentInfo()}
    }
    @objc func checkManual(){
        let sent=pendingDraft458
        nextCheck458=ProcessInfo.processInfo.systemUptime+8
        runBrowser("manual-check",text:"",manual:true){rc,result in
            let last=result.split(separator:"\\n").last.map(String.init) ?? ""
            if rc==0,let sent=sent,last.hasPrefix("Đã xác minh tin nhắn trước đó."){self.finishDraft458(sent.text,sent.files)}
            else if rc==0 && last.hasPrefix("Không có tin nhắn chờ xác minh."){self.pendingDraft458=nil}
        }
    }''')
    w=once(w,'    @objc func newManual(){manualBusy=false;', '    @objc func newManual(){pendingDraft458=nil;manualBusy=false;')
    w=once(w,'        if !needsFiles{runBrowser("manual-send",text:text,manual:true);return}', '''        if let sent=pendingDraft458,sent.text==text && sent.files==files{checkManual();return}
        pendingDraft458=(text,files);nextCheck458=ProcessInfo.processInfo.systemUptime+8
        if !needsFiles{runBrowser("manual-send",text:text,manual:true){rc,result in
            if rc==0 && result.split(separator:"\\n").last?.hasPrefix("Đã gửi tin nhắn (")==true{self.finishDraft458(text,files)}
        };return}''')
    w=once(w,'if rc==0 && last.hasPrefix("Đã gửi tin nhắn (") {if self.chatInput.string==text{self.chatInput.string=""};self.discardFiles(files)}','if rc==0 && last.hasPrefix("Đã gửi tin nhắn (") {self.finishDraft458(text,files)}')
    w=once(w,'            if rc==0 && action=="manual-send" && result.split(separator:"\\n").last?.hasPrefix("Đã gửi tin nhắn (")==true && self.chatInput.string==text{self.chatInput.string="";self.updateAttachmentInfo()}\n','')
    w=once(w,'                self.showTurns(data["confirmed_turns"] as? Int)\n','''                self.showTurns(data["confirmed_turns"] as? Int)
                if self.manualMode && self.testMirrorMode.isEmpty && !self.resendMirrorMode && !busy && self.pendingDraft458 != nil && self.browserHelper==nil && self.worker==nil && self.auxiliary==nil && ProcessInfo.processInfo.systemUptime>=self.nextCheck458 {self.checkManual()}
''')
    return w.replace('4.57','4.58')
edit('main.swift',swift)
packed=io.BytesIO()
with zipfile.ZipFile(packed,'w') as z:
    for i,data in entries.values():z.writestr(i,data)
b=packed.getvalue();s=s[:m.start(1)]+base64.b64encode(b).decode()+s[m.end(1):]
s=once(s,digest,hashlib.sha256(b).hexdigest())
s=s.replace('4.57','4.58').replace('allself-457.','allself-458.').replace('INSTALLER_457_SELFTEST_OK','INSTALLER_458_SELFTEST_OK').replace('INSTALL_457_OK','INSTALL_458_OK').replace("'CFBundleVersion':'457'","'CFBundleVersion':'458'")
fd,tmp=tempfile.mkstemp(prefix='.allself458-',dir=out.parent)
try:
    with os.fdopen(fd,'w',encoding='utf-8') as f:f.write(s)
    os.chmod(tmp,0o700);os.replace(tmp,out)
finally:
    if os.path.exists(tmp):os.unlink(tmp)
print('Đã tạo:',out)
PY
/bin/bash -n "$out"
/bin/bash "$out" --selftest
if [ "${2:-}" = --build-only ]; then exit 0; fi
if [ "$(uname -s)" != Darwin ]; then exit 0; fi
exec /bin/bash "$out"
