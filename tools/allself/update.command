#!/bin/bash
# All Self Web updater 5.49. Use verified local 4.57 installer; no credentials needed.
set -euo pipefail
umask 077
base=${1:-"$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.57.command"}
out="$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V5.49.command"
mkdir -p "$HOME/Downloads"
if [ ! -f "$base" ]; then echo "Thiếu bộ cài V4.57: $base" >&2; exit 1; fi
# Read the original UTF-8 bytes, not Bash's large multibyte heredoc stream.
python3 -c 'import pathlib,sys; source=pathlib.Path(sys.argv[1]); raw=source.read_bytes(); start=b"\n: <<\x27PY\x27 # ALLSELF_UPDATER_PY\n"; end=b"\nPY\n"; assert raw.count(start)==1; payload=raw.split(start,1)[1].split(end,1)[0]; sys.argv=[str(source),*sys.argv[2:]]; exec(compile(payload.decode("utf-8"),str(source)+":embedded-python","exec"),{"__name__":"__main__","__file__":str(source)})' "$0" "$base" "$out"
: <<'PY' # ALLSELF_UPDATER_PY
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
    total++;if(h===heads.length-1)latest=true;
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
    return w.replace('4.57','5.49')
edit('main.swift',swift)

# 4.61: permit read-only mirroring throughout manual delivery, and keep a
# single pending submit until a positive receipt or a proven pre-submit failure.
def reliability_web(w):
    w=once(w,"        pending=ROOT/MANUAL_PENDING;rec=load(pending,{})\n        # An explicit new-chat request","        pending=ROOT/MANUAL_PENDING;rec=load(pending,{})\n        if action=='manual-check' and not rec:return 'Không có tin nhắn chờ xác minh.'\n        # An explicit new-chat request")
    w=once(w,"    last='UNKNOWN';deadline=time.monotonic()+22","    last='UNKNOWN';deadline=time.monotonic()+(75 if attempts>8 else 22)")
    w=once(w,"fresh=wait_composer(open_window(PROJECT,role='manual-429'),background=True,overwrite=overwrite)","fresh=wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True,overwrite=overwrite)")
    w=once(w,"fresh=wait_composer(t,background=True,overwrite=True);retire_manual_windows(fresh);return 'Đã mở chat thử mới; phiên cũ được giữ nguyên.'","fresh=wait_composer(t,attempts=80,background=True,overwrite=True);retire_manual_windows(fresh);return 'Đã mở chat thử mới; phiên cũ được giữ nguyên.'")
    w=once(w,"        if action=='manual-send':\n            if not prompt.strip() or len(prompt)>12000:raise ValueError('Tin nhắn phải có 1–12000 ký tự')\n            deletion=",'''        if action=='manual-send':
            if not prompt.strip() or len(prompt)>12000:raise ValueError('Tin nhắn phải có 1–12000 ký tự')
            # An unknown previous click must never cause automatic rotation or
            # another click. Reconcile against the original pinned chat first.
            if rec:
                prior=manual_candidate()
                if prior and manual_route_key(prior[2]) and reconcile_manual(prior,rec):
                    n=record_manual_receipt(prior,rec);pending.unlink(missing_ok=True)
                    if rec.get('prompt')==prompt and rec.get('files',[])==[f['name'] for f in files]:
                        return f'Đã gửi tin nhắn ({n}/5); đã xác minh lần gửi trước.'
                    rec={}
                    t=prior
                else:
                    raise RuntimeError('Lần gửi trước chưa có xác nhận; giữ journal, không gửi trùng. Dùng Kiểm tra gửi.')
            deletion=''')
    w=once(w,"        if not t:t=open_window(PROJECT,role='manual-429')\n        log('Đã xác định tab chat thử; đang kiểm tra ô nhập')","        if not t:t=wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True)\n        log('Đã xác định tab chat thử; đang kiểm tra ô nhập')")
    w=once(w,'''        deadline=time.monotonic()+18
        for _ in range(12):
            state=manual_js(t,prompt,'stage')''','''        deadline=time.monotonic()+75
        for _ in range(100):
            if time.monotonic()>=deadline:raise RuntimeError('Composer chưa sẵn sàng; chưa gửi tin nhắn.')
            try:
                # Stage against the freshly verified tab. The JS itself
                # checks its route before touching the editor.
                state=manual_js(t,prompt,'stage')
            except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:
                state='COMPOSER_WAIT: '+str(e)[:100]
            if state=='WRONG_ROUTE' or state.startswith('COMPOSER_WAIT:'):
                try:
                    live=manual_candidate()
                    if live and live[:2]==t[:2]:
                        oldkey=manual_route_key(t[2])
                        if (project_home(t[2]) and project_home(live[2])) or (oldkey and oldkey==manual_route_key(live[2])):
                            t=live
                except (RuntimeError,sp.TimeoutExpired,ValueError,OSError):
                    pass''')
    w=once(w,'''        for _ in range(12):
            if result not in ('SEND_NOT_READY','WAIT_UPLOAD'):break
            time.sleep(.45)
            result=submit('send') if submit else manual_js(t,prompt,'submit')''','''        ready_deadline=time.monotonic()+60
        for _ in range(100):
            # Only retry an explicit no-click state. A timeout/unknown result
            # remains in the journal for read-only reconciliation.
            if result not in ('SEND_NOT_READY','WAIT_UPLOAD') or time.monotonic()>=ready_deadline:break
            time.sleep(.6)
            result=submit('send') if submit else manual_js(t,prompt,'submit')''')
    w=once(w,"Lượt Gửi tiếp theo sẽ đối chiếu hoặc tự mở chat mới.","Giữ journal; tự kiểm tra xác nhận, không gửi lại.")
    # Update the legacy recovery tests to assert the new at-most-once
    # contract. The five-turn rotation assertion remains unchanged.
    w=once(w,'''            assert 'Đã gửi' in manual_action('manual-send','uncertain')
            op.assert_called_once();assert send.call_count==2;assert not (ROOT/MANUAL_PENDING).exists()
        assert len(list((ROOT/'manual-history').glob('*.json')))==2''','''            try:
                manual_action('manual-send','uncertain')
            except RuntimeError as e:
                assert 'chưa có xác nhận' in str(e)
            else:
                raise AssertionError('uncertain send must not be retried')
            op.assert_not_called();send.assert_not_called();assert (ROOT/MANUAL_PENDING).exists()
        assert len(list((ROOT/'manual-history').glob('*.json')))==1''')
    w=once(w,"            assert 'Đã gửi' in manual_action('manual-send','alo');assert send.call_count==2;assert manual_count(t)==3","            assert 'Đã gửi' in manual_action('manual-send','alo');send.assert_not_called();assert manual_count(t)==2;assert not (ROOT/MANUAL_PENDING).exists()")
    return w
edit('web.py',reliability_web)

def reliability_mirror(w):
    w=once(w,"    if manual:return web.manual_candidate() or web.discover_omp_tab()",'''    if manual:
        if sp.run(['/usr/bin/pgrep','-x','Google Chrome'],capture_output=True,timeout=3).returncode:return None
        t=web.manual_candidate()
        if t:return t
        # Prefer the same dedicated OMP tab while a new route is loading.
        # Never read a generic /c/ route unless the journal proves ownership.
        j=web.load(web.ROOT/web.MANUAL_JOURNAL,{})
        if j.get('wid') and j.get('tid'):
            t=web.single_tab(web.snapshot_retry(),j['wid'],j['tid'])
            if t and (web.project_home(t[2]) or web.explicit_omp_chat(t[2])):return t
            if t:return None
        return web.discover_omp_tab()''')
    w=once(w,"    if not isinstance(data,dict) or data.get('state')!='chat':return {'state':'unverified','detail':str(data.get('state','unknown')) if isinstance(data,dict) else 'not_object','diagnostic':data.get('diagnostic',{}) if isinstance(data,dict) else {}}",'''    if not isinstance(data,dict) or data.get('state')!='chat':return {'state':'loading' if isinstance(data,dict) and data.get('state')=='route_changed' else 'unverified','route':t[2],'detail':str(data.get('state','unknown')) if isinstance(data,dict) else 'not_object','diagnostic':data.get('diagnostic',{}) if isinstance(data,dict) else {}}''')
    w=once(w,"    # Snapshot never alters Chrome window visibility or ordering.\n    return data",'''    # Do not publish a transcript from a tab that was replaced while reading.
    if manual and not test and not resend:
        current=pinned(True)
        if current!=t:return {'state':'loading','route':current[2] if current else ''}
    # Snapshot never alters Chrome window visibility or ordering.
    return data''')
    return w
edit('mirror.py',reliability_mirror)

def reliability_swift(w):
    w=once(w,"mirrorTimer=Timer.scheduledTimer(withTimeInterval:3.0,repeats:true)","mirrorTimer=Timer.scheduledTimer(withTimeInterval:1.5,repeats:true)")
    w=once(w,'(browserHelper==nil || (manualMode && activeBrowserAction=="manual-send") || activeBrowserAction.hasPrefix("test-"))','(browserHelper==nil || (manualMode && ["manual-send","manual-send-files","manual-new","manual-check"].contains(activeBrowserAction)) || activeBrowserAction.hasPrefix("test-"))')
    w=once(w,'        let text=chatInput.string,files=attachedFiles\n        guard !text.trimmingCharacters','        guard !quitting,worker==nil,browserHelper==nil,auxiliary==nil else{return}\n        let text=chatInput.string,files=attachedFiles\n        guard !text.trimmingCharacters')
    w=once(w,'        sendChatButton.isEnabled=free;chatInput.isEditable=free;attachmentPicker.isEnabled=free && !attachedFiles.isEmpty;removeAttachButton.isEnabled=free && !attachedFiles.isEmpty','''        let draftFree=free && pendingDraft458==nil
        sendChatButton.isEnabled=draftFree;chatInput.isEditable=draftFree;attachButton.isEnabled=draftFree
        attachmentPicker.isEnabled=draftFree && !attachedFiles.isEmpty;removeAttachButton.isEnabled=draftFree && !attachedFiles.isEmpty''')
    w=once(w,'self.chatStatus.stringValue=String(last.prefix(240));self.refreshControls();self.pollChat();completion?(rc,result)','self.chatStatus.stringValue=String(last.prefix(240));completion?(rc,result);self.refreshControls();self.pollChat()')
    w=once(w,'        if chatInput.string==text {chatInput.string="";discardFiles(files);updateAttachmentInfo()}\n    }','        if chatInput.string==text {chatInput.string="";discardFiles(files);updateAttachmentInfo()}\n        refreshControls()\n    }')
    w=once(w,'                if self.manualMode && self.testMirrorMode.isEmpty && !self.resendMirrorMode && !busy && self.pendingDraft458 != nil && self.browserHelper==nil && self.worker==nil && self.auxiliary==nil && ProcessInfo.processInfo.systemUptime>=self.nextCheck458 {self.checkManual()}\n','')
    w=once(w,'            switch state{\n            case "chat":','''            // Reconcile even if the mirror is offline, loading, or streaming.
            // This also unlocks a retained draft after a proven no-submit error.
            defer {
                if self.manualMode && self.testMirrorMode.isEmpty && !self.resendMirrorMode && self.pendingDraft458 != nil && self.browserHelper==nil && self.worker==nil && self.auxiliary==nil && ProcessInfo.processInfo.systemUptime>=self.nextCheck458 {self.checkManual()}
            }
            let observedRoute=data["route"] as? String ?? ""
            if !observedRoute.isEmpty && observedRoute != self.chatRoute && state != "chat" {self.setChat("",route:observedRoute)}
            switch state{
            case "chat":''')
    w=once(w,'if !self.manualMode{self.setChat("",route:data["route"] as? String ?? "")}','self.setChat("",route:data["route"] as? String ?? "")')
    w=once(w,'self.chatStatus.stringValue=(busy ? "Đang phản hồi" : "Đã đồng bộ nội dung")','self.chatStatus.stringValue=(self.pendingDraft458 != nil ? "Đang xác minh gửi · giữ nguyên nháp" : (busy ? "Đang phản hồi" : "Đã đồng bộ nội dung"))')
    w=once(w,'const s=window.getSelection();if(!reset&&s&&!s.isCollapsed)return false;','')
    return w
edit('main.swift',reliability_swift)

# Image uploads may be rendered as thumbnails without a filename. Use only a
# bounded, visible user-message container, exact prompt, and matching image count.
# Count the same evidence before submit so identical earlier turns cannot pass.
def reliability_attach(w):
    old="    if(!names.every(n=>evidence.includes(clean(n))))continue;"
    new=r'''    if(!names.every(n=>evidence.includes(clean(n))))continue;'''
    # Keep the named proof, but exclude the assistant reply from file evidence.
    w=once(w,"    const evidence=lines.slice(Math.max(lo,found-8),hi).join(' ');","    const evidence=lines.slice(Math.max(lo,found-8),i).join(' ');")
    proof=r''' const imageProof=(()=>{
  if(!names.length||!clean(prompt)||!names.every(n=>/\.(?:png|jpe?g|webp|gif)$/i.test(n)))return {total:0,latest:false};
  const needle=clean(prompt), containers=new Set();
  const nodes=[...root.querySelectorAll('p,div,span')].filter(e=>readable(e)&&clean(e.innerText||e.textContent)===needle&&!Array.from(e.children).some(c=>clean(c.innerText||c.textContent)===needle));
  for(const node of nodes){
   if(node.closest('[data-message-author-role="assistant"],[data-turn="assistant"]'))continue;
   let e=node;
   for(let d=0;e&&e!==root&&d<8;d++,e=e.parentElement){
    const t=clean(e.innerText||e.textContent);
    if(t!==needle&&t!==clean('Bạn đã nói: '+needle)&&t!==clean('You said: '+needle)&&t!==clean('Bạn đã nói '+needle)&&t!==clean('You said '+needle))break;
    if(e.querySelector('[data-message-author-role="assistant"],[data-turn="assistant"]'))break;
    const imgs=[...e.querySelectorAll('img')].filter(x=>readable(x)&&Math.max(x.naturalWidth||0,x.width||0)>=32&&Math.max(x.naturalHeight||0,x.height||0)>=32&&!/avatar|profile picture/i.test(x.alt||''));
    if(imgs.length===names.length){containers.add(e);break;}
   }
  }
  const lines=plainThread().split(/\r?\n/).map(clean).filter(Boolean);
  const h=lines.map((v,i)=>/^(?:ChatGPT said|ChatGPT đã nói|ChatGPT trả lời)\s*:?$/i.test(v)?i:-1).filter(i=>i>=0);
  const last=h.at(-1)??-1, prev=h.length>1?h.at(-2):-1;
  let boundary=false;
  if(last>=0)for(let i=Math.max(prev+1,last-24);i<last;i++)if(lines[i]===needle&&lines.slice(i+1,last).every(v=>names.some(n=>v===clean(n))))boundary=true;
  const latestUser=users.at(-1);
  const semantic=!!latestUser&&clean(latestUser.text)===needle&&[...containers].some(e=>e.closest('[data-message-author-role="user"],[data-turn="user"]'));
  return {total:containers.size,latest:containers.size>0&&(semantic||(!users.length&&boundary))};
 })();
'''
    w=once(w," if(action==='count')return String(Math.max(count,plainProof.total));",proof+" if(action==='count')return String(Math.max(count,plainProof.total,imageProof.total));")
    w=once(w,"(!users.length&&plainProof.latest&&plainProof.total>Number(action)?'SENT_PLAIN':'UNKNOWN');","((!users.length&&plainProof.latest&&plainProof.total>Number(action))||(imageProof.latest&&imageProof.total>Number(action))?'SENT_PLAIN':'UNKNOWN');")
    return w
edit('attachments.py',reliability_attach)

def rotation461(w):
    w=once(w,"    r=sp.run(['/usr/bin/osascript','-',*map(str,args)],input=script,text=True,capture_output=True,timeout=timeout)","    try:\n        r=sp.run(['/usr/bin/osascript','-',*map(str,args)],input=script,text=True,capture_output=True,timeout=timeout)\n    except sp.TimeoutExpired:\n        raise sp.TimeoutExpired('Chrome AppleScript',timeout) from None")
    w=once(w,"def apple(script,*args,timeout=7):","def apple(script,*args,timeout=12):")
    w=once(w,"def prepare_new_manual(reason,old=None,overwrite=False):",'''def defer_rotation_cleanup(name,error):
    # A cleanup failure must not strand the next message. Keep the original
    # record, including an uncertain click, and never replay it automatically.
    path=ROOT/name;record=load(path,{})
    if record:
        save(ROOT/'rotation-deferred'/('cleanup-'+uuid.uuid4().hex+'.json'),dict(record=record,kind=name,error=str(error)[:180],created=time.time()))
        path.unlink(missing_ok=True)
    log('Chưa xác minh dọn chat cũ; giữ hội thoại/journal, mở chat mới: '+str(error)[:180])

def rotation_cleanup(name,t,action):
    try:return action(t)
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:
        defer_rotation_cleanup(name,e)
        return None

def prepare_new_manual(reason,old=None,overwrite=False):''')
    w=once(w,"                    archive_before_new(t);archive_manual_session('explicit-new-chat')","                    rotation_cleanup(ROTATION_ARCHIVE,t,archive_before_new);archive_manual_session('explicit-new-chat')")
    w=once(w,"                candidate=exact_tab(snapshot_retry(),*deletion['ids'])\n                if deletion.get('state')!='DELETED':delete_before_new(candidate)\n                t=prepare_new_manual('resume-five-turn-delete',overwrite=True);rec={}",'''                try:
                    candidate=exact_tab(snapshot_retry(),*deletion['ids'])
                    if deletion.get('state')!='DELETED':rotation_cleanup(ROTATION_DELETE,candidate,delete_before_new)
                except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:
                    defer_rotation_cleanup(ROTATION_DELETE,e)
                t=prepare_new_manual('resume-five-turn-delete',overwrite=True);rec={}''')
    w=once(w,"                candidate=exact_tab(snapshot_retry(),*rotation['ids'])\n                candidate=archive_before_new(candidate)\n                t=prepare_new_manual('resume-verified-archive',candidate,overwrite=True);rec={}",'''                try:
                    candidate=exact_tab(snapshot_retry(),*rotation['ids'])
                    rotation_cleanup(ROTATION_ARCHIVE,candidate,archive_before_new)
                except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:
                    defer_rotation_cleanup(ROTATION_ARCHIVE,e)
                t=prepare_new_manual('resume-verified-archive',overwrite=True);rec={}''')
    w=once(w,"            delete_before_new(t)\n            t=prepare_new_manual('five-confirmed-turns-delete',overwrite=True)","            rotation_cleanup(ROTATION_DELETE,t,delete_before_new)\n            t=prepare_new_manual('five-confirmed-turns-delete',overwrite=True)")
    w=once(w,"if __name__=='__main__':\n    if sys.argv[1:] == ['selftest']:",'''def rotation_461_selftest():
    import tempfile
    from unittest.mock import patch
    me=sys.modules[__name__];old=('1','2',PREFIX+'/c/old');fresh=('3','4',PROJECT);new=('3','4',PREFIX+'/c/new')
    for phase in ('PREPARED','DIALOG_PENDING','CONFIRM_PENDING'):
        with tempfile.TemporaryDirectory() as d,patch.object(me,'ROOT',Path(d)/'app'),patch.object(Path,'home',return_value=Path(d)),patch.object(time,'sleep'):
            save(ROOT/MANUAL_JOURNAL,dict(wid='1',tid='2',chat_key='old',confirmed_turns=5))
            record=dict(ids=['1','2'],key='old',state=phase);save(ROOT/ROTATION_DELETE,record)
            def opened(*a,**k):save(ROOT/MANUAL_JOURNAL,dict(wid='3',tid='4'));return fresh
            with patch.object(me,'manual_tab',return_value=None),patch.object(me,'snapshot_retry',return_value=[old]),patch.object(me,'delete_before_new',side_effect=sp.TimeoutExpired('Chrome AppleScript',7)) as delete,patch.object(me,'open_window',side_effect=opened),patch.object(me,'wait_composer',return_value=fresh),patch.object(me,'retire_manual_windows'),patch.object(me,'manual_candidate',return_value=new),patch.object(me,'manual_js',side_effect=['STAGED','SUBMIT_REQUESTED']) as send,patch.object(me,'manual_status',side_effect=['0','SENT_PLAIN']):
                assert 'Đã gửi' in manual_action('manual-send','tin 6')
                delete.assert_called_once_with(old);assert send.call_count==2;assert manual_count(new)==1
                assert not (ROOT/ROTATION_DELETE).exists()
                deferred=list((ROOT/'rotation-deferred').glob('*.json'));assert len(deferred)==1 and load(deferred[0],{})['record']==record
    with patch.object(sp,'run',side_effect=sp.TimeoutExpired(['osascript','secret long JS'],7)):
        try:apple('test','secret long JS');raise AssertionError('timeout swallowed')
        except sp.TimeoutExpired as e:assert 'secret long JS' not in str(e)
    print('ALLSELF_ROTATION_461_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['selftest']:''')
    w=once(w,'rotation_453_selftest();rotation_456_selftest()','rotation_453_selftest();rotation_456_selftest();rotation_461_selftest()')
    return w
edit('web.py',rotation461)

# 4.63: active ChatGPT tab, hidden Chrome, five confirmed new sends.
def patch463(w):
    def once(a,b):
        nonlocal w
        if w.count(a)!=1:raise SystemExit('4.63 anchor: '+a[:100])
        w=w.replace(a,b,1)
    def region(a,b,new):
        nonlocal w
        i=w.index(a);j=w.index(b,i);w=w[:i]+new+'\n\n'+w[j:]
    region('def manual_candidate():','def explicit_omp_chat(url):','''def manual_home(url):
    u=urlsplit(url)
    return project_home(url) or (u.scheme=='https' and u.netloc=='chatgpt.com' and u.path in ('','/'))

def manual_candidate():
    j=load(ROOT/MANUAL_JOURNAL,{})
    if not j.get('wid') or not j.get('tid'):return None
    if sp.run(['/usr/bin/pgrep','-x','Google Chrome'],capture_output=True,timeout=3).returncode:return None
    t=exact_tab(snapshot_retry(),*pin_ids(j))
    if not t:return None
    if manual_home(t[2]):return t if not j.get('chat_key') else None
    key=manual_route_key(t[2])
    if not key:return None
    if j.get('chat_key'):return t if j['chat_key']==key else None
    rec=load(ROOT/MANUAL_PENDING,{})
    return t if rec and [str(rec.get('wid')),str(rec.get('tid'))]==list(t[:2]) else None

ACTIVE_463="""tell application "Google Chrome"
if (count of windows) is 0 then return ""
set w to window 1
set t to active tab of w
return (id of w as text) & (ASCII character 9) & (id of t as text) & (ASCII character 9) & (URL of t as text)
end tell"""
def active_chat_tab(snap):
    try:rows=parse_snapshot(apple(ACTIVE_463,timeout=4))
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError,AttributeError):return None
    if len(rows)!=1 or rows[0] not in snap:return None
    t=rows[0]
    return t if manual_home(t[2]) or manual_route_key(t[2]) else None

def discover_omp_tab():
    if sp.run(['/usr/bin/pgrep','-x','Google Chrome'],capture_output=True,timeout=3).returncode:return None
    snap=snapshot_retry()
    t=active_chat_tab(snap)
    if t:return t
    candidates=[t for t in snap if project_home(t[2]) or explicit_omp_chat(t[2])]
    return candidates[0] if len(candidates)==1 else None''')
    region('def adopt_manual_tab(t):','def manual_tab():','''def adopt_manual_tab(t):
    if not t or not (manual_home(t[2]) or manual_route_key(t[2])):return None
    pin=dict(wid=t[0],tid=t[1],external_tab=True,count_scope='new-sends-463',confirmed_turns=0,created=time.time())
    if not manual_home(t[2]):pin['chat_key']=manual_route_key(t[2])
    save(ROOT/MANUAL_JOURNAL,pin)
    minimize_owned(t)
    log('Đã kết nối tab ChatGPT hiện tại; bắt đầu 0/5 lượt mới')
    return t''')
    once("    if project_home(t[2]) or j.get('chat_key'):return t","    if manual_home(t[2]) or j.get('chat_key'):return t")
    once("MINIMIZE=CLOSE.replace('close w','set minimized of w to true')",'''MINIMIZE="""on run argv
set wid to (item 1 of argv) as integer
set tid to item 2 of argv
set wanted to item 3 of argv
tell application "Google Chrome"
set w to window id wid
repeat with n from 1 to count of tabs of w
if ((id of tab n of w) as text) is tid and ((URL of tab n of w) as text) is wanted then
set minimized of w to true
return "OK"
end if
end repeat
end tell
error "Tab not found"
end run"""''')
    once('    # Store new ownership separately; retain all old receipts and reports.','    if not anchor and role==\'manual-429\':anchor=active_chat_tab(snapshot)\n    # Store new ownership separately; retain all old receipts and reports.')
    once("    if not t:raise RuntimeError('Chưa xác minh được tab mới; giữ nguyên tab và báo cáo')","    if not t and role=='manual-429':\n        candidates=[x for x in snapshot if x[1] not in before_ids and same_destination(x[2],url)]\n        if len(candidates)==1:t=candidates[0]\n    if not t:raise RuntimeError('Chưa xác minh được tab mới; giữ nguyên tab và báo cáo')")
    once('    rec.update(wid=t[0],tid=t[1])\n    if launch_matches','    rec.update(wid=t[0],tid=t[1])\n    if role==\'manual-429\':rec.update(manual_session=True,count_scope=\'new-sends-463\',confirmed_turns=0)\n    if launch_matches')
    once("    prune_other_tabs(t)\n    minimize_owned(t)\n    log('SINGLE_TAB READY: cửa sổ '+t[0]+' / tab '+t[1]+' · chỉ còn 1 tab Chrome')","    if role!='manual-429':prune_other_tabs(t)\n    minimize_owned(t)\n    log('OMP TAB READY: '+t[0]+' / '+t[1])")
    once('def wait_composer(t,attempts=8,background=True,overwrite=False):','def wait_composer(t,attempts=8,background=True,overwrite=False,allow_shared=False):')
    once('            actual=single_tab(snapshot_retry(),*t[:2])\n            if not actual or not project_home(actual[2]):','            actual=(exact_tab if allow_shared else single_tab)(snapshot_retry(),*t[:2])\n            if not actual or not project_home(actual[2]):')
    for a in ["wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True,overwrite=overwrite)","wait_composer(t,attempts=80,background=True,overwrite=True)","wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True)"]:
        once(a,a[:-1]+',allow_shared=True)')
    once('    if old:archive_before_new(old)','    if old and not load(ROOT/MANUAL_JOURNAL,{}).get(\'external_tab\'):archive_before_new(old)')
    once("                if t and not project_home(t[2]):\n                    rotation_cleanup(ROTATION_ARCHIVE,t,archive_before_new);archive_manual_session('explicit-new-chat')","                if t and not manual_home(t[2]):\n                    if not load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'):rotation_cleanup(ROTATION_ARCHIVE,t,archive_before_new)\n                    archive_manual_session('explicit-new-chat')")
    once("                candidate=discover_omp_tab()\n                if candidate and not rec:t=adopt_manual_tab(candidate)\n                elif candidate and rec and list(candidate[:2])==[rec.get('wid'),rec.get('tid')]:t=candidate","                try:\n                    candidate=discover_omp_tab()\n                    if candidate and not rec:t=adopt_manual_tab(candidate)\n                    elif candidate and rec and list(candidate[:2])==[rec.get('wid'),rec.get('tid')]:t=candidate\n                except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:\n                    log('Tab cũ chưa sẵn sàng; mở chat mới: '+str(e)[:120]);t=None")
    i=w.index('        if t and not project_home(t[2]):\n            pin=load(ROOT/MANUAL_JOURNAL,{})');j=w.index('        if not t:t=wait_composer',i)
    w=w[:i]+'''        if t:
            pin=load(ROOT/MANUAL_JOURNAL,{})
            if pin.get('external_tab') and pin.get('count_scope')!='new-sends-463' and not rec:
                pin.update(count_scope='new-sends-463',confirmed_turns=0);save(ROOT/MANUAL_JOURNAL,pin)
        if t and manual_count(t)>=MANUAL_LIMIT:
            if not load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'):rotation_cleanup(ROTATION_DELETE,t,delete_before_new)
            log('Đủ 5 lượt mới; mở chat mới')
            t=prepare_new_manual('five-confirmed-turns-delete',overwrite=True)
'''+w[j:]
    once("    return js(t,TEST_SEND_JS.replace('})(ROUTE,PROMPT,ACTION)','})('+','.join(json.dumps(x) for x in (t[2],prompt,'manual-'+action))+')'))","    source=TEST_SEND_JS\n    if action=='stage' and load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'):\n        source=source.replace(\"if(value()&&(!manual||action!=='stage'))\",\"if(value())\")\n    return js(t,source.replace('})(ROUTE,PROMPT,ACTION)','})('+','.join(json.dumps(x) for x in (t[2],prompt,'manual-'+action))+')'))")
    # Reuse old staging logic but make all proven pre-click failures recover once.
    i=w.index('        deadline=time.monotonic()+75\n        for _ in range(100):');j=w.index("        log('Đã yêu cầu gửi; đang xác minh tin nhắn đã xuất hiện')",i)
    block=w[i:j];k=block.index('        names=[f[\'name\'] for f in files]')
    stage=block[:k].replace('time.monotonic()+75','time.monotonic()+18').replace('(project_home(t[2]) and project_home(live[2]))','(manual_home(t[2]) and manual_home(live[2]))')
    stage='        try:\n'+''.join('    '+l if l.strip() else l for l in stage.splitlines(keepends=True))+'''        except (RuntimeError,sp.TimeoutExpired,ValueError,OSError):
            if route_attempt:raise
            log('Composer cũ không gửi được; mở chat mới')
            t=prepare_new_manual('pre-click-composer-recovery',overwrite=False);continue
'''
    submit=block[k:].replace('ready_deadline=time.monotonic()+60','ready_deadline=time.monotonic()+(60 if files else 18)')
    old="            if result in ('SEND_NOT_READY','DRAFT_CHANGED','NOT_EMPTY','EDITOR_UNKNOWN','DRAFT_PRESENT','WRONG_ROUTE'):pending.unlink(missing_ok=True)"
    assert submit.count(old)==1
    submit=submit.replace(old,"""            if result in ('SEND_NOT_READY','DRAFT_CHANGED','NOT_EMPTY','EDITOR_UNKNOWN','DRAFT_PRESENT','WRONG_ROUTE'):
                pending.unlink(missing_ok=True)
                if not route_attempt:
                    t=prepare_new_manual('proven-no-click-recovery',overwrite=False);continue""")
    w=w[:i]+'        for route_attempt in range(2):\n'+''.join('    '+l if l.strip() else l for l in (stage+submit+'        break\n').splitlines(keepends=True))+w[j:]
    once("  if (count of tabs of w) is 1 then\n   set t to tab 1 of w\n   if (id of t as text) is tid and (URL of t as text) is wanted then\n    if not (minimized of w) then\n     set minimized of w to true\n     set changedCount to changedCount + 1\n    end if\n   end if\n  end if","  repeat with n from 1 to count of tabs of w\n   set t to tab n of w\n   if (id of t as text) is tid and (URL of t as text) is wanted then\n    if not (minimized of w) then\n     set minimized of w to true\n     set changedCount to changedCount + 1\n    end if\n    exit repeat\n   end if\n  end repeat")
    once("    for pin in pins:\n        if not isinstance(pin,dict):continue\n        uri=pin.get('bootstrap','')","    current=load(ROOT/MANUAL_JOURNAL,{})\n    if current.get('external_tab'):yield current\n    for pin in pins:\n        if not isinstance(pin,dict) or pin.get('external_tab'):continue\n        uri=pin.get('bootstrap','')")
    once("        t=single_tab(snapshot,*ids)\n        if not t:continue\n        url=t[2];key=manual_route_key(url)","        t=(exact_tab if pin.get('external_tab') or pin.get('manual_session') else single_tab)(snapshot,*ids)\n        if not t:continue\n        url=t[2];key=manual_route_key(url)\n        if pin.get('external_tab'):\n            if (manual_home(url) and not pin.get('chat_key')) or (key and key==pin.get('chat_key')):targets[t[:2]]=t\n            continue")
    once('    if not pins:return 0\n    targets=visibility_targets(tabs(),pins)\n    if not targets:return 0','    snapshot=tabs()\n    targets=visibility_targets(snapshot,pins)\n    if not targets:\n        active=active_chat_tab(snapshot)\n        if active:targets=[active]\n    if not targets:return 0')
    once("        if not key or not pin.get('bootstrap') or not pin.get('confirmed_turns'):continue","        if pin.get('external_tab') or not key or not pin.get('bootstrap') or not pin.get('confirmed_turns'):continue")
    # Existing test expected historical count; update to the new session contract.
    i=w.index("        assert discover_omp_tab()==t\n",w.index('def rotation_453_selftest():'));j=w.index("    print('ALLSELF_ROTATION_454_SELFTEST_OK')",i)
    w=w[:i]+'''        assert discover_omp_tab()==t
        assert adopt_manual_tab(t)==t and manual_count(t)==0
    with tempfile.TemporaryDirectory() as d,patch.object(me,'ROOT',Path(d)),patch.object(me,'manual_status',side_effect=AssertionError('historic count')),patch.object(me,'minimize_owned') as hide,patch.object(me,'prune_other_tabs') as prune:
        generic=('1','2','https://chatgpt.com/c/current');other=('1','3','https://example.com')
        assert adopt_manual_tab(generic)==generic and manual_count(generic)==0
        hide.assert_called_once_with(generic);prune.assert_not_called()
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'snapshot_retry',return_value=[generic,other,t]),patch.object(me,'apple',return_value='\\t'.join(generic)):
            assert discover_omp_tab()==generic
            assert manual_candidate() is None  # ambiguous same IDs must not be used
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'snapshot_retry',return_value=[generic,other]):assert manual_candidate()==generic
        for n in range(5):assert record_manual_receipt(generic,dict(attempt=str(n),prompt='new'))==n+1
        assert record_manual_receipt(generic,dict(attempt='4',prompt='new'))==5
        assert visibility_targets([generic,other],list(visibility_pins()))==[generic]
        assert adopt_manual_tab(('1','3','https://example.com')) is None
    with tempfile.TemporaryDirectory() as d,patch.object(me,'ROOT',Path(d)/'state'),patch.object(Path,'home',return_value=Path(d)),patch.object(time,'sleep'),patch.object(me,'minimize_owned'):
        old=('1','2','https://chatgpt.com/c/current');fresh=('3','4',PROJECT);new=('3','4',PREFIX+'/c/new')
        for failure in ('DRAFT_PRESENT','DRAFT_CHANGED'):
            adopt_manual_tab(old)
            def opened(*a,**k):
                save(ROOT/MANUAL_JOURNAL,dict(wid='3',tid='4',confirmed_turns=0));return fresh
            states=['DRAFT_PRESENT','STAGED','SUBMIT_REQUESTED'] if failure=='DRAFT_PRESENT' else ['STAGED','DRAFT_CHANGED','STAGED','SUBMIT_REQUESTED']
            receipts=['0','SENT_PLAIN'] if failure=='DRAFT_PRESENT' else ['0','0','SENT_PLAIN']
            with patch.object(me,'manual_tab',return_value=old),patch.object(me,'manual_candidate',return_value=new),patch.object(me,'manual_js',side_effect=states),patch.object(me,'manual_status',side_effect=receipts),patch.object(me,'open_window',side_effect=opened) as op,patch.object(me,'wait_composer',return_value=fresh),patch.object(me,'retire_manual_windows'):
                assert 'Đã gửi' in manual_action('manual-send','retry safely');op.assert_called_once();assert manual_count(new)==1
        adopt_manual_tab(old)
        with patch.object(me,'manual_tab',return_value=old),patch.object(me,'manual_js',side_effect=['STAGED',sp.TimeoutExpired('submit',1)]),patch.object(me,'manual_status',return_value='0'),patch.object(me,'open_window') as op:
            try:manual_action('manual-send','uncertain click');raise AssertionError('ambiguous click accepted')
            except sp.TimeoutExpired:pass
            op.assert_not_called();assert (ROOT/MANUAL_PENDING).exists()
'''+w[j:]
    return w

edit('web.py',patch463)

def adoption_mirror462(w):
    return once(w,"            t=web.single_tab(web.snapshot_retry(),j['wid'],j['tid'])","            t=web.exact_tab(web.snapshot_retry(),j['wid'],j['tid'])")
edit('mirror.py',adoption_mirror462)

def patch464(w):
    def once(a,b):
        nonlocal w
        if w.count(a)!=1:raise SystemExit('4.64 anchor: '+a[:120])
        w=w.replace(a,b,1)
    once('def adopt_manual_tab(t):','''def manual_target():
    # One read-only selector for the mirror, manual send and Show Chrome.
    try:
        t=manual_candidate()
        if t:return t
        pin=load(ROOT/MANUAL_JOURNAL,{})
        if pin.get('wid') and pin.get('tid') and not sp.run(['/usr/bin/pgrep','-x','Google Chrome'],capture_output=True,timeout=3).returncode:
            t=exact_tab(snapshot_retry(),*pin_ids(pin))
            if t and (manual_home(t[2]) or explicit_omp_chat(t[2])):return t
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError):pass
    return discover_omp_tab()

def defer_manual_pending(rec):
    # A different explicit message is not a retry of the old message.
    # Preserve the unresolved receipt; do not clear the selected chat or count.
    save(ROOT/'manual-deferred'/('send-'+uuid.uuid4().hex+'.json'),dict(record=rec,created=time.time(),reason='different-explicit-message'))
    (ROOT/MANUAL_PENDING).unlink(missing_ok=True)
    log('Giữ journal tin trước chưa rõ kết quả; gửi tin mới vào chat đang đọc.')

def adopt_manual_tab(t):''')
    once("    if not t or list(t[:2])!=[rec.get('wid'),rec.get('tid')]:return False\n    try:return manual_receipt_status", "    if not t or list(t[:2])!=[rec.get('wid'),rec.get('tid')]:return False\n    oldkey=manual_route_key(rec.get('route',''))\n    if oldkey and oldkey!=manual_route_key(t[2]):return False\n    try:return manual_receipt_status")
    once("                else:\n                    raise RuntimeError('Lần gửi trước chưa có xác nhận; giữ journal, không gửi trùng. Dùng Kiểm tra gửi.')",'''                elif rec.get('prompt')==prompt and rec.get('files',[])==[f['name'] for f in files]:
                    raise RuntimeError('Lần gửi trước chưa có xác nhận; giữ journal, không gửi trùng. Dùng Kiểm tra gửi hoặc nhập tin mới.')
                else:
                    defer_manual_pending(rec);rec={}
                    # Resolve the current readable tab again after deferring the old receipt.''')
    once("        if action=='manual-new':\n            # Recover a previously requested fresh window if it has not reached a chat.","""        if action=='manual-new':
            # The UI button is Chat thử (connect), not force-new. Keep the
            # current chat and local send count even if a previous send is pending.
            try:current=manual_target()
            except (RuntimeError,sp.TimeoutExpired,ValueError,OSError):current=None
            if current:
                pin=load(ROOT/MANUAL_JOURNAL,{})
                key=manual_route_key(current[2])
                if pin_ids(pin)!=current[:2] or (key and pin.get('chat_key')!=key):adopt_manual_tab(current)
                else:minimize_owned(current)
                return f'Đã kết nối chat hiện tại ({manual_count(current)}/5); không mở chat mới.'
            # Recover a previously requested fresh window if it has not reached a chat.""")
    # Resolve the displayed target before any stale cleanup can rotate it.
    once("            deletion=load(ROOT/ROTATION_DELETE,{})\n            oldpin=load(ROOT/MANUAL_JOURNAL,{})",'''            if not t:
                try:
                    candidate=manual_target()
                    if candidate:t=adopt_manual_tab(candidate)
                except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:log('Chưa đọc được tab hiện tại: '+str(e)[:120])
            deletion=load(ROOT/ROTATION_DELETE,{})
            oldpin=load(ROOT/MANUAL_JOURNAL,{})
            if t and oldpin.get('external_tab'):
                for name in (ROTATION_DELETE,ROTATION_ARCHIVE):
                    stale=load(ROOT/name,{})
                    if stale.get('state') in ('PREPARED','DIALOG_PENDING','CONFIRM_PENDING','CLICK_PENDING'):
                        save(ROOT/'rotation-deferred'/('cleanup-'+uuid.uuid4().hex+'.json'),dict(record=stale,kind=name,error='current chat retained',created=time.time()))
                        (ROOT/name).unlink(missing_ok=True)
                        log('Giữ chat đang đọc; không thực hiện lại dọn chat cũ.')
                deletion={}''')
    # Do not require a fresh journal merely to show a readable current tab.
    once("            t=manual_tab() if manual else (single_tab(tabs(),j.get('wid',''),j.get('tid','')) if j.get('wid') else None)","            t=manual_target() if manual else (single_tab(tabs(),j.get('wid',''),j.get('tid','')) if j.get('wid') else None)")
    once("            if not (project_home(t[2]) or (manual_route_key(t[2]) if manual else ROUTE.fullmatch(t[2]))):raise RuntimeError('Không hiện cửa sổ ngoài OMP')","            if not ((manual_home(t[2]) or manual_route_key(t[2])) if manual else (project_home(t[2]) or ROUTE.fullmatch(t[2]))):raise RuntimeError('Không hiện cửa sổ ngoài OMP')")
    # Existing rotation test simulates an unavailable old chat; the new read-only selector must also be unavailable.
    once("with patch.object(me,'manual_tab',return_value=None),patch.object(me,'snapshot_retry',return_value=[old]),patch.object(me,'delete_before_new',side_effect=sp.TimeoutExpired", "with patch.object(me,'manual_target',return_value=None),patch.object(me,'manual_tab',return_value=None),patch.object(me,'snapshot_retry',return_value=[old]),patch.object(me,'delete_before_new',side_effect=sp.TimeoutExpired")
    once("if __name__=='__main__':\n    if sys.argv[1:] == ['selftest']:","""def manual_464_selftest():
    import tempfile
    from unittest.mock import patch
    me=sys.modules[__name__]
    current=('10','20',PREFIX+'/c/current');other=('10','21','https://example.org')
    with tempfile.TemporaryDirectory() as d,patch.object(me,'ROOT',Path(d)/'app'),patch.object(Path,'home',return_value=Path(d)),patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'snapshot_retry',return_value=[current,other]),patch.object(me,'apple',return_value='\\t'.join(current)),patch.object(me,'minimize_owned'),patch.object(time,'sleep'):
        save(ROOT/MANUAL_JOURNAL,dict(wid='77',tid='88',chat_key='old',confirmed_turns=4))
        old=dict(wid='77',tid='88',prompt='old message',route=PREFIX+'/c/old',baseline=0)
        save(ROOT/MANUAL_PENDING,old)
        assert manual_target()==current
        with patch.object(me,'manual_js',side_effect=['STAGED','SUBMIT_REQUESTED']) as send,patch.object(me,'manual_status',side_effect=['0','SENT_PLAIN']),patch.object(me,'open_window') as op:
            assert 'Đã gửi' in manual_action('manual-send','new message')
            assert [c.args[0] for c in send.call_args_list]==[current,current]
            op.assert_not_called();assert manual_count(current)==1
        assert load(next((ROOT/'manual-deferred').glob('*.json')),{})['record']==old
        with patch.object(me,'open_window') as op:
            assert 'chat hiện tại' in manual_action('manual-new');op.assert_not_called();assert manual_count(current)==1
        pending=dict(wid='10',tid='20',prompt='same message',route=current[2],baseline=0)
        save(ROOT/MANUAL_PENDING,pending)
        with patch.object(me,'manual_status',return_value='UNKNOWN'),patch.object(me,'manual_js') as send,patch.object(me,'open_window') as op:
            try:manual_action('manual-send','same message');raise AssertionError('duplicate accepted')
            except RuntimeError:pass
            send.assert_not_called();op.assert_not_called();assert load(ROOT/MANUAL_PENDING,{})==pending
        save(ROOT/ROTATION_DELETE,dict(ids=['77','88'],key='old',state='CONFIRM_PENDING'))
        with patch.object(me,'manual_status',side_effect=['UNKNOWN','0','SENT_PLAIN']),patch.object(me,'manual_js',side_effect=['STAGED','SUBMIT_REQUESTED']) as send,patch.object(me,'open_window') as op,patch.object(me,'delete_before_new') as delete:
            assert 'Đã gửi' in manual_action('manual-send','another message')
            op.assert_not_called();delete.assert_not_called();assert manual_count(current)==2
    print('ALLSELF_MANUAL_464_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['selftest']:""")
    once('rotation_456_selftest();rotation_461_selftest()','rotation_456_selftest();rotation_461_selftest();manual_464_selftest()')
    return w

edit('web.py',patch464)

def swift464(w):
    # One final automatic receipt check may remain inconclusive. Unlock the
    # retained draft without marking it sent or erasing the pending journal.
    return once(w,'            else if rc==0 && last.hasPrefix("Không có tin nhắn chờ xác minh."){self.pendingDraft458=nil}','            else if rc != 0 || last.hasPrefix("Không có tin nhắn chờ xác minh."){self.pendingDraft458=nil}')
edit('main.swift',swift464)

def patch465(w):
    def once(a,b):
        nonlocal w
        if w.count(a)!=1:raise SystemExit('4.65 anchor: '+a[:120])
        w=w.replace(a,b,1)
    once("    if role!='manual-429':prune_other_tabs(t)\n    minimize_owned(t)","    prune_other_tabs(t)\n    minimize_owned(t)")
    once('def adopt_manual_tab(t):','''def enforce_manual_single(t):
    # Called under the controller/delivery locks. Preserve the exact selected
    # tab, close other browser tabs only, and never navigate/delete a chat.
    if not t or not (manual_home(t[2]) or manual_route_key(t[2])):return
    if sp.run(['/usr/bin/pgrep','-x','Google Chrome'],capture_output=True,timeout=3).returncode:return
    try:
        prune_other_tabs(t)
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:
        log('SINGLE_TAB chưa hoàn tất; sẽ thử lại: '+str(e)[:150])
    minimize_owned(t)

def adopt_manual_tab(t):''')
    # Adopt only records the chosen target; enforce once at the action boundary.
    once("                else:minimize_owned(current)\n                return f'Đã kết nối chat hiện tại", "                enforce_manual_single(current)\n                return f'Đã kết nối chat hiện tại")
    once("        if not t:t=wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True,allow_shared=True)\n        log('Đã xác định tab chat thử", "        if not t:t=wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True,allow_shared=True)\n        else:enforce_manual_single(t)\n        log('Đã xác định tab chat thử")
    # Idle guard: never compete with a benchmark or a pending manual send.
    once('def keep_hidden():','''def idle_single_manual():
    shared=Path.home()/'Library/Application Support/AllSelfOptimize'
    shared.mkdir(parents=True,exist_ok=True);ROOT.mkdir(parents=True,exist_ok=True)
    with open(ROOT/'controller.lock','a') as ctl,open(shared/'chrome-delivery.lock','a') as delivery:
        try:
            fcntl.flock(ctl,fcntl.LOCK_EX|fcntl.LOCK_NB);fcntl.flock(delivery,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:return
        if load(ROOT/MANUAL_PENDING,{}):return
        t=manual_candidate()
        if not t:return
        pin=load(ROOT/MANUAL_JOURNAL,{})
        keeper=load(ROOT/KEEPER,{})
        # A different live benchmark keeper must not be closed by an idle guard.
        snap=snapshot_retry()
        if owned_pin(keeper) and pin_ids(keeper)!=pin_ids(pin) and exact_tab(snap,*pin_ids(keeper)):return
        if exact_tab(snap,*t[:2])!=t or len(snap)<=1:return
        enforce_manual_single(t)

def keep_hidden():''')
    once("            count=keep_hidden()\n            try:cleanup_finished_windows()", "            count=keep_hidden()\n            try:idle_single_manual()\n            except (RuntimeError,ValueError,OSError,sp.TimeoutExpired) as e:log('SINGLE_TAB guard: '+str(e)[:150])\n            try:cleanup_finished_windows()")
    # The old no-tab test must explicitly stub the new shared selector.
    once("with patch.object(me,'manual_tab',return_value=None),patch.object(me,'open_window',return_value=sample) as op,patch.object(me,'wait_composer',return_value=sample),patch.object(me,'manual_js') as send:","with patch.object(me,'manual_target',return_value=None),patch.object(me,'manual_tab',return_value=None),patch.object(me,'open_window',return_value=sample) as op,patch.object(me,'wait_composer',return_value=sample),patch.object(me,'manual_js') as send:")
    # Isolate every legacy self-test from real macOS processes and HOME.
    # Nested mocks still override these defaults and validate exact UI actions.
    once("if __name__=='__main__':\n    if sys.argv[1:] == ['selftest']:selftest();visibility_selftest();cleanup_selftest();recovery_448_selftest();bulk_449_selftest();rotation_450_selftest();rotation_453_selftest();rotation_456_selftest();rotation_461_selftest();manual_464_selftest()",'''def isolated_selftest465():
    import tempfile
    from unittest.mock import patch
    me=sys.modules[__name__]
    def no_real_process(argv,*args,**kwargs):
        if list(argv)==['/usr/bin/pgrep','-x','Google Chrome']:return sp.CompletedProcess(argv,1,stdout='',stderr='')
        raise AssertionError('Unmocked subprocess in selftest: '+str(argv[0]))
    with tempfile.TemporaryDirectory() as d,patch.object(Path,'home',return_value=Path(d)),patch.object(me,'ROOT',Path(d)/'app'),patch.object(me,'STATE',Path(d)/'bench'),patch.object(sp,'run',side_effect=no_real_process):
        selftest();visibility_selftest();cleanup_selftest();recovery_448_selftest();bulk_449_selftest();rotation_450_selftest();rotation_453_selftest();rotation_456_selftest();rotation_461_selftest();manual_464_selftest();single_manual_465_selftest()
    print('ALLSELF_ISOLATED_465_SELFTEST_OK')

def single_manual_465_selftest():
    import tempfile
    from unittest.mock import patch
    me=sys.modules[__name__];t=('1','2',PREFIX+'/c/current');a=('1','3',PREFIX+'/c/old');b=('9','4','https://example.org')
    with tempfile.TemporaryDirectory() as d,patch.object(Path,'home',return_value=Path(d)),patch.object(me,'ROOT',Path(d)/'app'),patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'minimize_owned') as hide:
        live=[t,a,b]
        def close(script,*args,**kw):
            assert script==PRUNE_TABS_BG and tuple(args[:3])==t
            live.remove(tuple(args[3:]));return '1'
        with patch.object(me,'snapshot_retry',side_effect=lambda:list(live)),patch.object(me,'apple',side_effect=close) as ap:
            enforce_manual_single(t);assert live==[t] and ap.call_count==2
            hide.assert_called_once_with(t)
            enforce_manual_single(t);assert ap.call_count==2
        with patch.object(me,'manual_candidate',return_value=t),patch.object(me,'snapshot_retry',return_value=[t,a]),patch.object(me,'enforce_manual_single') as enforce:
            save(ROOT/MANUAL_JOURNAL,dict(wid=t[0],tid=t[1],chat_key='current'))
            idle_single_manual();enforce.assert_called_once_with(t)
            save(ROOT/MANUAL_PENDING,dict(prompt='pending'))
            idle_single_manual();assert enforce.call_count==1
    print('ALLSELF_MANUAL_SINGLE_465_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['selftest']:isolated_selftest465()''')
    # Explicitly mock the single-tab enforcement in tests that focus on sends,
    # while the dedicated test above exercises the real pruning algorithm.
    once("patch.object(me,'minimize_owned'),patch.object(time,'sleep'):\n        save(ROOT/MANUAL_JOURNAL,dict(wid='77'", "patch.object(me,'minimize_owned'),patch.object(me,'enforce_manual_single'),patch.object(time,'sleep'):\n        save(ROOT/MANUAL_JOURNAL,dict(wid='77'")
    return w

edit('web.py',patch465)

def patch467(w):
    def once(a,b):
        nonlocal w
        if w.count(a)!=1:raise SystemExit('4.67 anchor: '+a[:120])
        w=w.replace(a,b,1)
    a=w.index('def manual_target():');b=w.index('def defer_manual_pending(rec):',a)
    w=w[:a]+'''def manual_target(visible_only=False):
    # Read the current Chrome selection first, not the historical send receipt.
    # A route change on the same tab is a normal navigation, not a failure.
    if sp.run(['/usr/bin/pgrep','-x','Google Chrome'],capture_output=True,timeout=3).returncode:return None
    if visible_only:return visible_chat_tab551()
    snap=snapshot_retry()
    active=active_chat_tab(snap)
    if active:return active
    pin=load(ROOT/MANUAL_JOURNAL,{})
    t=exact_tab(snap,*pin_ids(pin))
    if t and (manual_home(t[2]) or manual_route_key(t[2])):return t
    candidates=[t for t in snap if manual_home(t[2]) or manual_route_key(t[2])]
    return candidates[0] if len(candidates)==1 else None

def same_manual_chat(t,rec):
    if not t or list(t[:2])!=[str(rec.get('wid','')),str(rec.get('tid',''))]:return False
    old=rec.get('route','')
    if not old:return True  # Legacy receipt, never infer a different tab.
    key=manual_route_key(old)
    return key==manual_route_key(t[2]) if key else manual_home(old) and (manual_home(t[2]) or bool(manual_route_key(t[2])))

def rebind_manual(t):
    pin=load(ROOT/MANUAL_JOURNAL,{})
    if pin_ids(pin)!=t[:2] or (pin.get('chat_key') or None)!=manual_route_key(t[2]):
        adopt_manual_tab(t)
    return t

'''+w[b:]
    once("        if action=='manual-send':\n            if not prompt.strip() or len(prompt)>12000:raise ValueError('Tin nhắn phải có 1–12000 ký tự')",'''        if action in ('manual-send','manual-check','manual-clear'):
            try:current=manual_target()
            except (RuntimeError,sp.TimeoutExpired,ValueError,OSError):current=None
            if current:
                # A pending receipt belongs to the old conversation, not the
                # newly selected one. Preserve it without blocking the new chat.
                if rec and not same_manual_chat(current,rec):
                    defer_manual_pending(rec);rec={}
                if not rec:t=rebind_manual(current)
                elif t is None and same_manual_chat(current,rec):t=current
        if action=='manual-send':
            if not prompt.strip() or len(prompt)>12000:raise ValueError('Tin nhắn phải có 1–12000 ký tự')''')
    # Do not prune a stale pinned tab after the user selected a different chat.
    once("        t=manual_candidate()\n        if not t:return\n        pin=load(ROOT/MANUAL_JOURNAL,{})\n        keeper=load(ROOT/KEEPER,{})","        t=manual_target()\n        if not t:return\n        pin=load(ROOT/MANUAL_JOURNAL,{})\n        keeper=load(ROOT/KEEPER,{})")
    once("        if exact_tab(snap,*t[:2])!=t or len(snap)<=1:return\n        enforce_manual_single(t)","        if exact_tab(snap,*t[:2])!=t or len(snap)<=1:return\n        rebind_manual(t);enforce_manual_single(t)")
    # Check the fresh route again before staging, if it moved during preparation.
    once("                            live=manual_candidate()\n                            if live and live[:2]==t[:2]:\n                                oldkey=manual_route_key(t[2])\n                                if (manual_home(t[2]) and manual_home(live[2])) or (oldkey and oldkey==manual_route_key(live[2])):\n                                    t=live", "                            live=manual_target()\n                            if live:t=rebind_manual(live)")
    # The receipt must still match the sent route; no receipt from another chat.
    once("if current and current[:2]==t[:2] and manual_route_key(current[2]) and manual_receipt_status(current,prompt,baseline,names) in SENT_STATES:","if current and same_manual_chat(current,rec) and manual_route_key(current[2]) and manual_receipt_status(current,prompt,baseline,names) in SENT_STATES:")
    # Display count follows the current route without modifying cleanup counters.
    once('def record_manual_receipt(t,rec):','''def manual_display_count(t):
    pin=load(ROOT/MANUAL_JOURNAL,{})
    if (pin.get('chat_key') or None)!=manual_route_key(t[2]):return 0
    return manual_count(t)

def record_manual_receipt(t,rec):''')
    # Existing targeted mocks explicitly stand in for the new active selector.
    once("with patch.object(me,'manual_candidate',return_value=t),patch.object(me,'snapshot_retry',return_value=[t,a]),patch.object(me,'enforce_manual_single') as enforce:","with patch.object(me,'manual_target',return_value=t),patch.object(me,'manual_candidate',return_value=t),patch.object(me,'snapshot_retry',return_value=[t,a]),patch.object(me,'enforce_manual_single') as enforce:")
    once("selftest();visibility_selftest();cleanup_selftest();recovery_448_selftest();bulk_449_selftest();rotation_450_selftest();rotation_453_selftest();rotation_456_selftest();rotation_461_selftest();manual_464_selftest();single_manual_465_selftest()","selftest();visibility_selftest();cleanup_selftest();recovery_448_selftest();bulk_449_selftest();rotation_450_selftest();rotation_453_selftest();rotation_456_selftest();rotation_461_selftest();manual_464_selftest();single_manual_465_selftest();route_467_selftest()")
    once("if __name__=='__main__':\n    if sys.argv[1:] == ['selftest']:isolated_selftest465()",'''def route_467_selftest():
    import tempfile
    from unittest.mock import patch
    me=sys.modules[__name__]
    old=('1','2',PREFIX+'/c/old');same=('1','2',PREFIX+'/c/new');new=('3','4',PREFIX+'/c/other')
    with tempfile.TemporaryDirectory() as d,patch.object(Path,'home',return_value=Path(d)),patch.object(me,'ROOT',Path(d)/'app'),patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'minimize_owned'),patch.object(me,'enforce_manual_single'),patch.object(time,'sleep'):
        for current in (same,new):
            adopt_manual_tab(old)
            pin=load(ROOT/MANUAL_JOURNAL,{});pin['confirmed_turns']=4;save(ROOT/MANUAL_JOURNAL,pin)
            stale=dict(wid=old[0],tid=old[1],route=old[2],prompt='same text',baseline=0)
            save(ROOT/MANUAL_PENDING,stale)
            with patch.object(me,'snapshot_retry',return_value=[current] if current==same else [old,current]),patch.object(me,'active_chat_tab',return_value=current),patch.object(me,'manual_js',side_effect=['STAGED','SUBMIT_REQUESTED']) as send,patch.object(me,'manual_status',side_effect=['0','SENT_PLAIN']),patch.object(me,'open_window') as op:
                assert manual_target()==current
                assert manual_display_count(current)==0
                assert 'Đã gửi' in manual_action('manual-send','same text')
                assert [c.args[0] for c in send.call_args_list]==[current,current]
                assert manual_count(current)==1;op.assert_not_called()
                assert not (ROOT/MANUAL_PENDING).exists()
        adopt_manual_tab(old)
        with patch.object(me,'snapshot_retry',return_value=[same]),patch.object(me,'active_chat_tab',return_value=None):assert manual_target()==same
    print('ALLSELF_ROUTE_467_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['selftest']:isolated_selftest465()''')
    return w

edit('web.py',patch467)

def mirror467(w):
    a=w.index('    if manual:\n',w.index('def pinned('))
    b=w.index('        return web.discover_omp_tab()',a)+len('        return web.discover_omp_tab()')
    w=w[:a]+'    if manual:return web.manual_target(visible_only=True)'+w[b:]
    w=once(w,"        data['confirmed_turns']=max(n if type(n)==int else 0,web.manual_count(t) if manual and not resend else 0)","        data['confirmed_turns']=web.manual_display_count(t) if manual and not resend else (n if type(n)==int else 0)")
    w=once(w,"    print('ALLSELF_MIRROR_436_SELFTEST_OK')",'''    other=('1','2',web.PREFIX+'/c/another')
    # Switch route while a read is in flight: discard old snapshot, then read new.
    old=json.dumps(dict(state='chat',marker='',text='Old chat',html='<p>Old chat</p>',visible_turns=20,mode='plain'))
    new=json.dumps(dict(state='chat',marker='',text='New chat',html='<p>New chat</p>',visible_turns=20,mode='plain'))
    with patch.object(web,'manual_target',side_effect=[t,other,other,other]),patch.object(web,'js',side_effect=[old,new]) as j,patch.object(web,'manual_display_count',return_value=0):
        assert snapshot(manual=True)=={'state':'loading','route':other[2]}
        d=snapshot(manual=True);assert d['route']==other[2] and d['text']=='New chat' and d['html']=='<p>New chat</p>' and d['confirmed_turns']==0
        assert [c.args[0] for c in j.call_args_list]==[t,other]
    print('ALLSELF_MIRROR_ROUTE_467_SELFTEST_OK')
    print('ALLSELF_MIRROR_436_SELFTEST_OK')''')
    return w

edit('mirror.py',mirror467)

def patch470(w):
    def once(a,b):
        nonlocal w
        if w.count(a)!=1:raise SystemExit('4.70 anchor: '+a[:120])
        w=w.replace(a,b,1)
    once('def manual_action(action,prompt=\'\',files=None):','''def explicit_chat_reset470():
    # Only the new UI button calls this entry point. Normal manual_action,
    # mirror, routing, sending and automatic rotation remain unchanged.
    ROOT.mkdir(parents=True,exist_ok=True)
    shared=Path.home()/'Library/Application Support/AllSelfOptimize';shared.mkdir(parents=True,exist_ok=True)
    with open(ROOT/'controller.lock','a') as ctl,open(shared/'chrome-delivery.lock','a') as delivery:
        try:
            fcntl.flock(ctl,fcntl.LOCK_EX|fcntl.LOCK_NB);fcntl.flock(delivery,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:raise RuntimeError('Runner đang dùng Chrome; bấm Dừng trước.')
        t=manual_target()
        if not t:
            # Never open a second tab if Chrome already has an unresolved tab.
            if not sp.run(['/usr/bin/pgrep','-x','Google Chrome'],capture_output=True,timeout=3).returncode and snapshot_retry():
                raise RuntimeError('Chưa nhận diện được tab OMP hiện tại; không mở thêm tab')
            fresh=wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True,overwrite=False,allow_shared=True)
        else:
            if exact_tab(snapshot_retry(),*t[:2])!=t:raise RuntimeError('Tab hiện tại đã đổi; chưa xóa chat')
            key=manual_route_key(t[2])
            if not explicit_omp_chat(t[2]) and not project_home(t[2]):raise RuntimeError('Không phải hội thoại OMP; không xóa')
            minimize_owned(t)
            home=t
            if key:
                audit=ROOT/'manual-reset-history'/('reset-'+uuid.uuid4().hex+'.json')
                record=dict(ids=list(t[:2]),key=key,route=t[2],state='PREPARED',created=time.time());save(audit,record)
                apple(NAV_TAB_BG,*t,PROJECT)
                home=wait_destination(*t[:2],PROJECT)
                minimize_owned(home)
                record['state']='DELETE_REQUESTED';save(audit,record)
                bulk_row(home,key,'delete')
                record['state']='DELETED';save(audit,record)
            fresh=wait_composer(home,attempts=80,background=True,overwrite=False,allow_shared=True)
        archive_manual_session('explicit-chat-reset-470')
        adopt_manual_tab(fresh);enforce_manual_single(fresh)
        return 'Chat mới sẵn sàng · 0/5 lượt; giữ nguyên một tab Chrome.'

def manual_action(action,prompt='',files=None):''')
    once("    elif sys.argv[1:]==['manual-send-files']:","    elif sys.argv[1:]==['chat-reset-470']:\n        try:print(explicit_chat_reset470(),flush=True)\n        except (RuntimeError,ValueError,OSError,sp.TimeoutExpired) as e:log(str(e));raise SystemExit(1)\n    elif sys.argv[1:]==['manual-send-files']:")
    once('single_manual_465_selftest();route_467_selftest()', 'single_manual_465_selftest();route_467_selftest();reset_470_selftest()')
    once("if __name__=='__main__':\n    if sys.argv[1:] == ['selftest']:isolated_selftest465()",'''def reset_470_selftest():
    import tempfile
    from unittest.mock import patch
    me=sys.modules[__name__];old=('1','2',PREFIX+'/c/current');home=('1','2',PROJECT)
    with tempfile.TemporaryDirectory() as d,patch.object(Path,'home',return_value=Path(d)),patch.object(me,'ROOT',Path(d)/'app'),patch.object(me,'minimize_owned'),patch.object(me,'enforce_manual_single') as enforce:
        adopt_manual_tab(old);save(ROOT/MANUAL_PENDING,dict(prompt='old pending'))
        with patch.object(me,'manual_target',return_value=old),patch.object(me,'snapshot_retry',return_value=[old]),patch.object(me,'apple') as nav,patch.object(me,'wait_destination',return_value=home),patch.object(me,'bulk_row') as delete,patch.object(me,'wait_composer',return_value=home) as wait,patch.object(me,'open_window') as op:
            assert '0/5' in explicit_chat_reset470()
            nav.assert_called_once_with(NAV_TAB_BG,*old,PROJECT);delete.assert_called_once_with(home,'current','delete');assert wait.call_args.args[0]==home;op.assert_not_called()
            assert manual_count(home)==0 and not (ROOT/MANUAL_PENDING).exists();enforce.assert_called_once_with(home)
            assert load(next((ROOT/'manual-reset-history').glob('*.json')),{})['state']=='DELETED'
        with patch.object(me,'manual_target',return_value=home),patch.object(me,'snapshot_retry',return_value=[home]),patch.object(me,'bulk_row') as delete,patch.object(me,'wait_composer',return_value=home),patch.object(me,'open_window') as op:
            assert '0/5' in explicit_chat_reset470();delete.assert_not_called();op.assert_not_called()
        with patch.object(me,'manual_target',return_value=None),patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'snapshot_retry',return_value=[home]),patch.object(me,'open_window') as op:
            try:explicit_chat_reset470();raise AssertionError('extra tab allowed')
            except RuntimeError:pass
            op.assert_not_called()
        with patch.object(me,'manual_target',return_value=old),patch.object(me,'snapshot_retry',return_value=[home]),patch.object(me,'bulk_row') as delete,patch.object(me,'open_window') as op:
            try:explicit_chat_reset470();raise AssertionError('route mismatch accepted')
            except RuntimeError:pass
            delete.assert_not_called();op.assert_not_called()
        with patch.object(me,'manual_target',return_value=old),patch.object(me,'snapshot_retry',return_value=[old]),patch.object(me,'apple'),patch.object(me,'wait_destination',return_value=home),patch.object(me,'bulk_row',side_effect=RuntimeError('unverified delete')),patch.object(me,'wait_composer') as wait,patch.object(me,'open_window') as op:
            try:explicit_chat_reset470();raise AssertionError('unverified delete accepted')
            except RuntimeError:pass
            wait.assert_not_called();op.assert_not_called()
    print('ALLSELF_RESET_470_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['selftest']:isolated_selftest465()''')
    return w

edit('web.py',patch470)

def swift470(w):
    w=once(w,'button("Hiện Chrome 30s",#selector(openChat))','button("Hiện Chrome 2 phút",#selector(openChat))')
    w=once(w,'showUntil=ProcessInfo.processInfo.systemUptime+30','showUntil=ProcessInfo.processInfo.systemUptime+120')
    w=once(w,'resendButton,button("Sửa icon Desktop",#selector(repairDesktop)),telegramButton','resendButton,telegramButton')
    w=once(w,'chatRow.spacing=6;chatPanel.addArrangedSubview(chatRow)','chatRow.spacing=6;for view in chatRow.arrangedSubviews where view is NSButton {view.isHidden=true};chatPanel.addArrangedSubview(chatRow)')
    w=once(w,'newChatButton=button("Chat mới",#selector(newManual));','newChatButton=button("Chat mới",#selector(resetChat470));chatRow.insertArrangedSubview(newChatButton,at:0);')
    w=once(w,'    @objc func newManual(){','    @objc func resetChat470(){runBrowser("chat-reset-470",text:"",manual:true){rc,_ in if rc==0{self.pendingDraft458=nil}}}\n    @objc func newManual(){')
    w=once(w,'action=="manual-rotate" || action=="manual-new") ? 240:40','action=="manual-rotate" || action=="manual-new" || action=="chat-reset-470") ? 240:40')
    return w

edit('main.swift',swift470)

# 4.72: role parsing and HTML availability are independent. Always attempt
# a bounded sanitized rich snapshot, even on role-less Chrome DOMs.
def mirror472(w):
    w=once(w,"html:richSnapshot(),mode,","html:tryRich(),mode,")
    w=once(w," const structured=turns();",r''' const tryRich=()=>{try{return richSnapshot()}catch(_){return ''}};
 const structured=turns();''')
    w=once(w," let budget=90000, nodes=0;"," let budget=90000, nodes=0, svgNodes=0;const deadline=performance.now()+1100;let timedOut=false;")
    w=once(w," function copy(n,depth=0){if(budget<=0||nodes++>2500||depth>50)return null;",r''' // Only static SVG geometry; never copy scripts, links, foreignObject,
 // external references, animation, filters, or event handlers.
 const svgNS='http://www.w3.org/2000/svg';
 const svgTags=new Set('svg g path circle ellipse line polyline polygon rect text tspan title desc'.split(' '));
 const svgAttrs=new Set('viewBox width height x y x1 y1 x2 y2 cx cy r rx ry d points fill fill-opacity fill-rule stroke stroke-width stroke-opacity stroke-linecap stroke-linejoin stroke-dasharray stroke-dashoffset opacity transform preserveAspectRatio font-size font-weight text-anchor dominant-baseline'.split(' '));
 function safeSvg(n,depth=0){
   if(depth>24||svgNodes++>900||budget<=0)return null;
   if(n.nodeType===3){const v=(n.nodeValue||'').slice(0,300);budget-=v.length*2;return document.createTextNode(v)}
   if(n.nodeType!==1||n.namespaceURI!==svgNS||!svgTags.has(n.localName))return null;
   const e=document.createElementNS(svgNS,n.localName);
   for(const a of n.attributes){if(!svgAttrs.has(a.name)||a.value.length>5000||/[<>;]|url\s*\(|javascript:|data:/i.test(a.value))continue;e.setAttribute(a.name,a.value);budget-=a.value.length}
   if(n.localName==='svg'){
     const st=getComputedStyle(n);
     for(const k of ['width','height','stroke','fill','color']){
       const v=st.getPropertyValue(k);
       if(k==='color'){if(v&&v.length<100&&!/[<>;]|url\s*\(/i.test(v))e.style.color=v;continue}
       if(!e.hasAttribute(k)&&v&&v.length<100&&!/[<>;]|url\s*\(/i.test(v))e.setAttribute(k,v)
     }
   }
   for(const c of n.childNodes){const v=safeSvg(c,depth+1);if(v)e.append(v)}
   return e;
 }
 function copy(n,depth=0){
 if(performance.now()>deadline){timedOut=true;return null}
 if(budget<=0||nodes++>2500||depth>50)return null;
 if(n.nodeType===1&&n.namespaceURI===svgNS&&n.localName==='svg')return readable(n)?safeSvg(n):null;''')
    w=once(w,"!e.querySelector('img,hr,br')","!e.querySelector('img,hr,br,svg')")
    w=once(w,"const html=holder.outerHTML;return html.length<=150000?html:'';","const html=holder.outerHTML;return !timedOut&&holder.textContent.trim()&&html.length<=150000?html:'';")
    w=once(w,"    print('ALLSELF_MIRROR_ROUTE_467_SELFTEST_OK')",'''    # A role-less snapshot can still contain a complete rich transcript.
    for mode in ('plain','structured'):
        for html in ('<p>Weather 34 C</p>',''):
            weather=json.dumps(dict(state='chat',marker='',text='Weather 34 C',html=html,mode=mode,busy=True,diagnostic=dict(roleNodes=0,mainChars=100)))
            with patch.object(web,'manual_target',return_value=t),patch.object(web,'js',return_value=weather),patch.object(web,'manual_display_count',return_value=4):
                d=snapshot(manual=True)
                assert d['text']=='Weather 34 C' and d['html']==html and d['confirmed_turns']==4 and d['busy']
    print('ALLSELF_MIRROR_472_SELFTEST_OK')
    print('ALLSELF_MIRROR_ROUTE_467_SELFTEST_OK')''')
    return w
edit('mirror.py',mirror472)

def swift471(w):
    w=once(w,'    var lastMirrorDiagnostic=""','    var lastMirrorDiagnostic=""\n    var richRendering=false, richPendingReset=false, richRenderEpoch=0')
    # A transient route change is not a confirmed empty conversation.
    w=once(w,'            if !observedRoute.isEmpty && observedRoute != self.chatRoute && state != "chat" {self.setChat("",route:observedRoute)}','            // Keep the last valid transcript until chat/composer confirms the new route.')
    w=once(w,'            let observedRoute=data["route"] as? String ?? ""\n','')
    a=w.index('    func renderRich(force:Bool=false,reset:Bool=false){')
    b=w.index('    func setChat(',a)
    w=w[:a]+r'''    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){
        richReady=false;richRendering=false;richPendingReset=true;richRenderEpoch+=1;renderedHTML=""
        append("ALLSELF_MIRROR web content process terminated; restoring cached transcript\n")
        webView.loadHTMLString(richShell,baseURL:nil)
    }
    func renderRich(force:Bool=false,reset:Bool=false){
        richPendingReset = richPendingReset || reset
        guard richReady,!richRendering else{return}
        let fallback=chatText.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
        let html=chatHTML.isEmpty ? "<div style='white-space:pre-wrap'>"+fallback+"</div>":chatHTML
        let resetNow=richPendingReset
        guard force || resetNow || html != renderedHTML else{return}
        guard let data=try? JSONSerialization.data(withJSONObject:[html,resetNow,chatText]),let payload=String(data:data,encoding:.utf8) else{return}
        richPendingReset=false;richRendering=true
        let epoch=richRenderEpoch
        let js="""
        (function(args){
          const [html,reset,plain]=args,el=document.getElementById('content');if(!el)return false;
          const y=window.scrollY,atEnd=window.innerHeight+y>=document.documentElement.scrollHeight-40;
          const t=document.createElement('template');t.innerHTML=html;
          for(const e of t.content.querySelectorAll('script,iframe,object,embed,form,link,meta,style,math,base,foreignObject,use,animate,animateTransform,set'))e.remove();
          const svgNS='http://www.w3.org/2000/svg';
          const svgTags=new Set('svg g path circle ellipse line polyline polygon rect text tspan title desc'.split(' '));
          const svgAttrs=new Set('viewBox width height x y x1 y1 x2 y2 cx cy r rx ry d points fill fill-opacity fill-rule stroke stroke-width stroke-opacity stroke-linecap stroke-linejoin stroke-dasharray stroke-dashoffset opacity transform preserveAspectRatio font-size font-weight text-anchor dominant-baseline'.split(' '));
          for(const e of t.content.querySelectorAll('*')){
            if(e.namespaceURI===svgNS){
              if(!svgTags.has(e.localName)){e.remove();continue}
              for(const a of [...e.attributes])if(!svgAttrs.has(a.name)||a.value.length>5000||/[<>;]|url\\s*\\(|javascript:|data:/i.test(a.value))e.removeAttribute(a.name);
            }else for(const a of [...e.attributes])if(!['style','src','alt','referrerpolicy','colspan','rowspan'].includes(a.name)||(a.name==='src'&&(e.tagName!=='IMG'||!(/^(https:|data:image\\/)/i.test(a.value)))))e.removeAttribute(a.name);
          }
          if(!t.content.textContent.trim()&&plain.trim()){const p=document.createElement('div');p.style.whiteSpace='pre-wrap';p.textContent=plain;t.content.replaceChildren(p);}
          // Avoid tearing down the DOM for unchanged snapshots. Preserve
          // common leading nodes within the same sanitized wrapper.
          if(el.innerHTML!==t.innerHTML){
            const old=el.firstElementChild,next=t.content.firstElementChild;
            if(!reset&&el.childElementCount===1&&t.content.childElementCount===1&&old.tagName===next.tagName&&old.getAttribute('style')===next.getAttribute('style')&&old.children.length&&next.children.length&&[...old.childNodes,...next.childNodes].every(n=>n.nodeType===1)){
              let i=0;while(i<old.children.length&&i<next.children.length&&old.children[i].isEqualNode(next.children[i]))i++;
              const tail=[...next.children].slice(i);while(old.children.length>i)old.lastElementChild.remove();old.append(...tail);
            }else el.replaceChildren(t.content);
          }
          window.scrollTo(0,reset||atEnd?document.documentElement.scrollHeight:y);return true;
        })(\(payload))
        """
        chatView.evaluateJavaScript(js){value,error in
            guard epoch==self.richRenderEpoch else{return}
            self.richRendering=false
            if (value as? Bool)==true && error==nil {self.renderedHTML=html;self.renderRich()}
            else {
                self.renderedHTML="";self.richPendingReset = self.richPendingReset || resetNow
                // Retry on the next mirror poll, not a tight callback loop.
                self.append("ALLSELF_MIRROR render retry on next poll\n")
            }
        }
    }
'''+w[b:]
    w=once(w,'let changed=route != chatRoute;chatRoute=route;chatText=text;chatHTML=html;renderRich(reset:changed)','let changed=route != chatRoute;let keepRich = !changed && text == chatText && html.isEmpty && !chatHTML.isEmpty;chatRoute=route;chatText=text;if !keepRich {chatHTML=html};renderRich(reset:changed)')
    return w
edit('main.swift',swift471)

# 4.78: foreground send can race the idle single-tab/cleanup helpers.
# Wait for both existing OS locks, without ever unlinking a lock or
# replaying a submit. Only the pre-submit lock acquisition is retried.
def lock473(w):
    w=once(w,"def manual_action(action,prompt='',files=None):",'''def acquire_manual_locks473(ctl,delivery,seconds=25):
    deadline=time.monotonic()+seconds
    announced=False
    while True:
        acquired=False
        try:
            fcntl.flock(ctl,fcntl.LOCK_EX|fcntl.LOCK_NB)
            acquired=True
            fcntl.flock(delivery,fcntl.LOCK_EX|fcntl.LOCK_NB)
            return
        except BlockingIOError:
            if acquired:fcntl.flock(ctl,fcntl.LOCK_UN)
            if time.monotonic()>=deadline:
                raise RuntimeError('Chrome vẫn đang bị tiến trình khác giữ khóa; chưa gửi tin mới. Giữ nguyên nháp/tệp; thử Gửi lại sau khi tác vụ kết thúc.')
            if not announced:
                log('Chrome đang bận · chờ khóa tự giải phóng; chưa gửi tin mới.')
                announced=True
            time.sleep(min(.35,max(0,deadline-time.monotonic())))

def manual_action(action,prompt='',files=None):''')
    w=once(w,"        try:\n            fcntl.flock(ctl,fcntl.LOCK_EX|fcntl.LOCK_NB);fcntl.flock(delivery,fcntl.LOCK_EX|fcntl.LOCK_NB)\n        except BlockingIOError:raise RuntimeError('Runner đang dùng Chrome; bấm Dừng rồi chờ runner dừng hẳn.')","        acquire_manual_locks473(ctl,delivery)")
    # Avoid taking idle maintenance locks at all when a receipt is pending.
    w=once(w,"def idle_single_manual():\n    shared=Path.home()/'Library/Application Support/AllSelfOptimize'","def idle_single_manual():\n    if load(ROOT/MANUAL_PENDING,{}):return\n    shared=Path.home()/'Library/Application Support/AllSelfOptimize'")
    w=once(w,"single_manual_465_selftest();route_467_selftest();reset_470_selftest()","single_manual_465_selftest();route_467_selftest();reset_470_selftest();lock_473_selftest()")
    w=once(w,"if __name__=='__main__':\n    if sys.argv[1:] == ['selftest']:isolated_selftest465()",'''def lock_473_selftest():
    from unittest.mock import patch,call
    me=sys.modules[__name__];ctl=object();delivery=object()
    ex=fcntl.LOCK_EX|fcntl.LOCK_NB;un=fcntl.LOCK_UN
    # Idle helper holds controller lock for one attempt, then releases it.
    with patch.object(fcntl,'flock',side_effect=[BlockingIOError(),None,None]) as lock,patch.object(time,'sleep'),patch.object(me,'log'):
        acquire_manual_locks473(ctl,delivery)
        assert lock.call_args_list==[call(ctl,ex),call(ctl,ex),call(delivery,ex)]
    # Delivery contention must release controller before waiting.
    with patch.object(fcntl,'flock',side_effect=[None,BlockingIOError(),None,None,None]) as lock,patch.object(time,'sleep'),patch.object(me,'log'):
        acquire_manual_locks473(ctl,delivery)
        assert lock.call_args_list==[call(ctl,ex),call(delivery,ex),call(ctl,un),call(ctl,ex),call(delivery,ex)]
    # A genuinely busy runner is never bypassed; no submit may follow.
    with patch.object(fcntl,'flock',side_effect=[None,BlockingIOError(),None]) as lock,patch.object(time,'sleep') as sleep:
        try:acquire_manual_locks473(ctl,delivery,seconds=0);raise AssertionError('busy lock bypassed')
        except RuntimeError as e:assert 'chưa gửi tin mới' in str(e)
        assert lock.call_args_list==[call(ctl,ex),call(delivery,ex),call(ctl,un)];sleep.assert_not_called()
    print('ALLSELF_LOCK_473_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['selftest']:isolated_selftest465()''')
    return w
edit('web.py',lock473)






# 4.78: explicit Chrome visibility is independent of delivery locks.
# Both the GUI and all Python minimize paths honor the same bounded lease.
def visibility474(w):
    w=once(w,'def keep_hidden():','''def show_lease474():
    try:
        remaining=float((ROOT/'chrome-visible-until').read_text().strip())-time.time()
        return 0 < remaining <= 125
    except (OSError,ValueError):return False

def keep_hidden():
    if show_lease474():return 0''')
    w=once(w,'def idle_single_manual():','''def idle_single_manual():
    if show_lease474():return''')
    # Guard direct minimize calls as well as the periodic visibility helper.
    hits=list(re.finditer(r'(?m)^def minimize_owned\([^\n]*\):\n',w))
    if len(hits)!=1:raise SystemExit('4.78 minimize_owned anchor')
    p=hits[0].end();w=w[:p]+'    if show_lease474():return\n'+w[p:]
    w=once(w,"if __name__=='__main__':\n    if sys.argv[1:] == ['selftest']:isolated_selftest465()",'''def reveal_chrome474():
    # No controller/delivery lock: only verify and reveal an existing window.
    if sp.run(['/usr/bin/pgrep','-x','Google Chrome'],capture_output=True,timeout=3).returncode:
        raise RuntimeError('Chrome chưa chạy; không mở thêm cửa sổ.')
    t=manual_target()
    if not t:
        candidates=list(visibility_targets(snapshot_retry(),list(visibility_pins())))
        if len(candidates)==1:t=candidates[0]
    if not t or exact_tab(snapshot_retry(),*t[:2])!=t:
        raise RuntimeError('Chưa xác minh được cửa sổ Chrome OMP hiện tại.')
    script=MINIMIZE.replace('set minimized of w to true','set minimized of w to false\\nset active tab index of w to n\\ntry\\nset index of w to 1\\nend try\\nactivate\\nif minimized of w then error "Window still minimized"')
    if script==MINIMIZE:raise RuntimeError('Không xác định được lệnh hiện Chrome.')
    if apple(script,*t,timeout=12).strip()!='OK':raise RuntimeError('Chưa xác nhận Chrome đã hiện.')
    return 'Đã hiện Chrome OMP; tự ẩn sau 120 giây.'

def visibility_474_selftest():
    import tempfile
    from unittest.mock import patch
    me=sys.modules[__name__]
    with tempfile.TemporaryDirectory() as d,patch.object(me,'ROOT',Path(d)),patch.object(time,'time',return_value=1000):
        lease=Path(d)/'chrome-visible-until'
        assert not show_lease474()
        for value,wanted in [('1120',True),('1000',False),('999',False),('1200',False),('nan',False),('bad',False)]:
            lease.write_text(value);assert show_lease474()==wanted
        lease.write_text('1120')
        with patch.object(me,'apple',side_effect=AssertionError('hide during show lease')):
            assert keep_hidden()==0;idle_single_manual()
            minimize_owned(('1','2',PROJECT))
        t=('1','2',PROJECT)
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'manual_target',return_value=t),patch.object(me,'snapshot_retry',return_value=[t]),patch.object(me,'apple',return_value='OK') as call:
            assert '120' in reveal_chrome474()
            assert 'set minimized of w to false' in call.call_args.args[0] and call.call_args.args[1:]==t
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'manual_target',return_value=t),patch.object(me,'snapshot_retry',return_value=[]),patch.object(me,'apple') as call:
            try:reveal_chrome474();raise AssertionError('unverified target')
            except RuntimeError:pass
            call.assert_not_called()
    print('ALLSELF_VISIBILITY_474_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['show-474']:
        try:print(reveal_chrome474(),flush=True)
        except (RuntimeError,ValueError,OSError,sp.TimeoutExpired) as e:log(str(e));raise SystemExit(1)
    elif sys.argv[1:] == ['selftest']:isolated_selftest465();visibility_474_selftest()''')
    return w
edit('web.py',visibility474)

def swift474(w):
    w=once(w,'button("Hiện Chrome 2 phút",#selector(openChat))','button("Hiện Chrome 2 phút",#selector(revealChrome474))')
    w=once(w,'    var richRendering=false, richPendingReset=false, richRenderEpoch=0','    var richRendering=false, richPendingReset=false, richRenderEpoch=0\n    var chromeRevealRunning474=false')
    w=once(w,'    @objc func resetChat470(){',r'''    @objc func revealChrome474(){
        let fm=FileManager.default
        let root=fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AllSelfWeb420",isDirectory:true)
        do {
            try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:nil)
            try String(Date().timeIntervalSince1970+120).write(to:root.appendingPathComponent("chrome-visible-until"),atomically:true,encoding:.utf8)
        } catch {append("ALLSELF_SHOW Không lưu được thời gian hiện Chrome: \(error)\n");return}
        showUntil=ProcessInfo.processInfo.systemUptime+120
        if chromeRevealRunning474{return}
        guard let resources=Bundle.main.resourceURL,
              let python=try? String(contentsOf:resources.appendingPathComponent("python-path.txt"),encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines),
              !python.isEmpty else {append("ALLSELF_SHOW Không tìm thấy Python của bộ cài\n");return}
        let p=Process(),pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:python)
        p.arguments=[resources.appendingPathComponent("web.py").path,"show-474"]
        p.standardOutput=pipe;p.standardError=pipe
        chromeRevealRunning474=true
        p.terminationHandler={proc in
            let result=String(data:pipe.fileHandleForReading.readDataToEndOfFile(),encoding:.utf8) ?? ""
            DispatchQueue.main.async {
                self.chromeRevealRunning474=false
                self.append("ALLSELF_SHOW \(proc.terminationStatus==0 ? "OK" : "ERROR") \(result)\n")
            }
        }
        do {try p.run()} catch {chromeRevealRunning474=false;append("ALLSELF_SHOW \(error)\n")}
    }
    @objc func resetChat470(){''')
    return w
edit('main.swift',swift474)


# 4.78: the app chat is the report surface. Explicit re-send is prepared
# as a normal prompt + TXT attachment and delivered by sendManual().
# Automatic benchmark transactions retain their existing ACK journal.
def chat_report475(w):
    w=once(w,"def manual_action(action,prompt='',files=None):",'''def report_target475(t):
    # Reports use the same current ChatGPT composer as ordinary messages.
    # No project ownership or benchmark pin is required.
    return bool(t and (manual_home(t[2]) or manual_route_key(t[2])))

def report_draft475():
    import resend
    report,sha=resend.choose_report(STATE)
    data=report.read_bytes()
    if len(data)>1048576 or len(data.splitlines())<2 or data.splitlines()[1]!=('Target commit: '+sha).encode():
        raise RuntimeError('Báo cáo đã thay đổi hoặc vượt giới hạn 1 MiB.')
    digest=__import__('hashlib').sha256(data).hexdigest()
    token='OMP_MANUAL_RESEND_'+uuid.uuid4().hex
    folder=ROOT/'chat-report-drafts'/token
    folder.mkdir(parents=True,exist_ok=False)
    file=folder/(token+'.txt')
    with file.open('xb') as f:f.write(data)
    file.chmod(0o600)
    prompt=resend.prompt_for(token,sha,digest)
    save(folder/'draft.json',dict(token=token,source=str(report),sha=sha,sha256=digest,filename=file.name))
    return dict(text=prompt,files=[str(file)],sha256=digest)

def manual_action(action,prompt='',files=None):''')
    w=once(w,"        acquire_manual_locks473(ctl,delivery)\n        pending=ROOT/MANUAL_PENDING;rec=load(pending,{})",'''        acquire_manual_locks473(ctl,delivery)
        pending=ROOT/MANUAL_PENDING;rec=load(pending,{})
        report_send=action=='manual-send' and prompt.startswith('OMP_MANUAL_RESEND_')
        if report_send:
            target=manual_target()
            if target and not report_target475(target):raise RuntimeError('Tab hiện tại không phải ChatGPT; giữ nguyên báo cáo.')
            if rec and (rec.get('prompt')!=prompt or (target and not same_manual_chat(target,rec))):
                raise RuntimeError('Có lượt gửi khác chưa xác minh; giữ nguyên báo cáo và kiểm tra lượt trước.')''')
    # Only require a valid ChatGPT route, never an OMP project.
    anchor="state=manual_js(t,prompt,'stage')"
    if w.count(anchor)!=1:raise SystemExit('4.78 stage anchor')
    pos=w.index(anchor);line=w.rfind('\n',0,pos)+1;indent=w[line:pos]
    w=w[:line]+indent+"if report_send and not report_target475(t):raise RuntimeError('Tab ChatGPT đã đổi sang trang khác; chưa gửi báo cáo.')\n"+w[line:]
    w=once(w,"    if sys.argv[1:] == ['show-474']:","""    if sys.argv[1:] == ['report-draft-475']:
        try:print(json.dumps(report_draft475(),ensure_ascii=False),flush=True)
        except (RuntimeError,ValueError,OSError) as e:log(str(e));raise SystemExit(1)
        except Exception as e:log(str(e));raise SystemExit(1)
    elif sys.argv[1:] == ['show-474']:""")
    w=once(w,"elif sys.argv[1:] == ['selftest']:isolated_selftest465();visibility_474_selftest()","elif sys.argv[1:] == ['selftest']:isolated_selftest465();visibility_474_selftest();chat_report_475_selftest()")
    w=once(w,"if __name__=='__main__':\n    if sys.argv[1:] == ['report-draft-475']:",'''def chat_report_475_selftest():
    import tempfile,hashlib,resend
    from unittest.mock import patch
    me=sys.modules[__name__]
    with tempfile.TemporaryDirectory() as d,patch.object(me,'ROOT',Path(d)/'app'),patch.object(me,'STATE',Path(d)/'state'):
        sha='a'*40
        f=STATE/'outbox'/'test'/'report-sanitized.txt';f.parent.mkdir(parents=True)
        raw=('===== OMP MULTIMEDIA BENCHMARK SelfOptimize-Full-3 =====\\nTarget commit: '+sha+'\\n'+('test\\n'*10000)).encode();f.write_bytes(raw)
        draft=report_draft475();p=Path(draft['files'][0])
        assert p.read_bytes()==raw and f.read_bytes()==raw and draft['sha256']==hashlib.sha256(raw).hexdigest()
        assert draft['text'].startswith('OMP_MANUAL_RESEND_') and 'không ghi ACK' in draft['text']
        assert report_target475(('1','2',PROJECT))
        generic=('1','2','https://chatgpt.com/c/unrelated')
        with patch.object(me,'bound_tab',side_effect=RuntimeError('no pin')) as pin:
            assert report_target475(generic)
            assert report_target475(('1','2','https://chatgpt.com/'))
            assert not report_target475(('1','2','https://example.com/'))
            assert not report_target475(None)
            pin.assert_not_called()
    print('ALLSELF_CHAT_REPORT_475_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['report-draft-475']:''')
    return w
edit('web.py',chat_report475)

def mirror475(w):
    w=once(w,"def snapshot(auto=False,last='',manual=False,test='',resend=False):",'''def report_preview475(t):
    # Read only the live, pinned browser composer; never infer a report from
    # a stale outbox or expose arbitrary personal draft text.
    source=r"""(()=>{const e=document.querySelector('#prompt-textarea');if(!e)return '';const v=e.value??e.innerText??e.textContent??'';const m=v.match(/\\bOMP-SELFOPT3-\\d+-\\d+\\b/);if(!m)return '';return v.slice(0,1800)})()"""
    try:return web.js(t,source)[:1800]
    except (RuntimeError,ValueError,OSError,sp.TimeoutExpired):return ''

def snapshot(auto=False,last='',manual=False,test='',resend=False):''')
    w=once(w,"    if web.project_home(t[2]):return {'state':'composer','route':t[2], 'confirmed_turns':0}","""    if web.project_home(t[2]):
        data={'state':'composer','route':t[2],'confirmed_turns':0}
        if not manual and not test and not resend:data['report_draft']=report_preview475(t)
        return data""")
    w=once(w,"assert snapshot()['state']=='composer';j.assert_not_called()","j.return_value='';assert snapshot()['state']=='composer';j.assert_called_once()")
    # The same rich chat renderer can show a pinned benchmark transcript
    # even when the site's role attributes are unavailable.
    return w
edit('mirror.py',mirror475)

def swift475(w):
    w=once(w,'    @objc func resendLatest(){ launchRunner(resend:true) }',r'''    @objc func resendLatest(){
        guard !quitting,worker==nil,browserHelper==nil,auxiliary==nil,pendingDraft458==nil else{chatStatus.stringValue="Có tác vụ đang chạy hoặc lượt gửi chưa xác minh";return}
        guard chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,attachedFiles.isEmpty else{chatStatus.stringValue="Hãy gửi hoặc xóa nháp hiện tại trước khi gửi báo cáo";return}
        runBrowser("report-draft-475",text:"",manual:true){rc,result in
            guard rc==0,let line=result.split(separator:"\n").last,let bytes=String(line).data(using:.utf8),let req=try? JSONSerialization.jsonObject(with:bytes) as? [String:Any],let prompt=req["text"] as? String,let paths=req["files"] as? [String],!paths.isEmpty else{return}
            guard self.chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,self.attachedFiles.isEmpty,self.pendingDraft458==nil else{self.chatStatus.stringValue="Giữ nháp hiện tại; chưa gửi báo cáo";return}
            self.chatInput.string=prompt
            self.attachedFiles=paths.map{URL(fileURLWithPath:$0)}
            self.updateAttachmentInfo()
            self.append("ALLSELF_CHAT_REPORT Báo cáo TXT chuyển vào ô chat chung; dùng Gửi như tin nhắn bình thường.\n")
            self.sendManual()
        }
    }''')
    w=once(w,'["manual-send","manual-send-files","manual-new","manual-check"].contains(activeBrowserAction)','["manual-send","manual-send-files","manual-new","manual-check","report-draft-475"].contains(activeBrowserAction)')
    w=once(w,'    var chromeRevealRunning474=false','    var chromeRevealRunning474=false\n    var autoReportPreview475:String?')
    w=once(w,'    func pollChat(){',r'''    func clearAutoReportPreview475(){
        if let preview=autoReportPreview475,chatInput.string==preview {chatInput.string=""}
        autoReportPreview475=nil
    }
    func updateAutoReportPreview475(_ data:[String:Any]){
        guard worker != nil,allowMirror,let draft=data["report_draft"] as? String,!draft.isEmpty else{clearAutoReportPreview475();return}
        guard attachedFiles.isEmpty && (chatInput.string.isEmpty || chatInput.string==autoReportPreview475) else{return}
        chatInput.string=draft;autoReportPreview475=draft
    }
    func pollChat(){''')
    w=once(w,'        guard worker==nil || allowMirror else{chatStatus.stringValue="Đang đo benchmark · bấm Dừng để chat thử";return}','        // Keep the same chat panel live while measuring; switch only the verified source during report delivery.')
    w=once(w,'(resendMirrorMode ? "resend" : (manualMode ? "manual":"benchmark"))','(worker != nil && allowMirror ? "benchmark":"manual")')
    w=once(w,'            guard generation==self.mirrorGeneration,self.worker==nil || self.allowMirror else{return}','            guard generation==self.mirrorGeneration else{return}\n            self.updateAutoReportPreview475(data)')
    w=once(w,'self.worker=nil;self.stopRequested=false;self.refreshControls();self.status.stringValue=resend','self.worker=nil;self.manualMode=true;self.resendMirrorMode=false;self.clearAutoReportPreview475();self.stopRequested=false;self.refreshControls();self.pollChat();self.status.stringValue=resend')
    w=once(w,'            if manual{','            if manual{') if False else w
    return w
edit('main.swift',swift475)


# 4.78: a pending receipt must not freeze the local composer. A bounded
# read-only receipt probe recognizes completed replies on role-less DOMs.
def receipt476(w):
    w=once(w,"        deadline=time.monotonic()+90\n        for _ in range(150):","        deadline=time.monotonic()+12\n        for _ in range(12):")
    a=w.index("MANUAL_STATUS_JS=r'''")
    b=w.index("def manual_status(",a)
    section=w[a:b]
    section=once(section," const matches=users.filter(e=>clean(e.text)===clean(prompt)).length;",r''' const matches=users.filter(e=>clean(e.text)===clean(prompt)).length;
 const paired=(()=>{
   const needle=clean(prompt);
   if(!needle)return {count:0,latest:false};
   const lines=plainThread().split(/\r?\n/).map(clean).filter(Boolean);
   const heads=lines.map((v,i)=>/^(?:ChatGPT said|ChatGPT đã nói|ChatGPT trả lời)\s*:?$/i.test(v)?i:-1).filter(i=>i>=0);
   let count=0,latest=false;
   for(let k=0;k<heads.length;k++){
     const end=heads[k],floor=k?heads[k-1]+1:0;
     let found=false;
     for(let start=end-1;start>=floor&&start>=end-80;start--){
       const v=lines.slice(start,end).join(' ');
       if(v===needle){found=true;break}
       if(v.length>needle.length||!needle.endsWith(v))break;
     }
     if(!found)continue;
     const hi=heads[k+1]??lines.length;
     const hasReply=lines.slice(end+1,hi).some(v=>!/^(?:ChatGPT có thể mắc lỗi|ChatGPT can make mistakes|Phản hồi mới nhất|Latest response|Hỏi ChatGPT|Ask ChatGPT)/i.test(v));
     if(hasReply){count++;if(k===heads.length-1)latest=true;}
   }
   return {count,latest};
 })();''')
    section=once(section,"if(baseline===-2)return String(prompt?Math.max(matches,exactPlainCount(prompt)):users.length);","if(baseline===-2)return String(prompt?Math.max(matches,paired.count,exactPlainCount(prompt)):users.length);")
    section=once(section,"if(!users.length&&exactPlainCount(prompt)>baseline)return 'SENT_PLAIN';","if(paired.latest&&paired.count>baseline)return 'SENT_PLAIN';if(!users.length&&exactPlainCount(prompt)>baseline)return 'SENT_PLAIN';")
    w=w[:a]+section+w[b:]
    # A timeout is unknown, not proof that sending failed. The original
    # journal is retained. Do not spend another blocking DOM read on logging.
    a=w.index('        try:\n            cur=manual_candidate()\n            if cur:log(\'Chẩn đoán gửi:')
    b=w.index('        if files:raise RuntimeError(',a)
    w=w[:a]+"        log('Chưa xác minh được lượt gửi trong thời hạn; giữ journal, không bấm gửi lại tự động.')\n"+w[b:]
    return w
edit('web.py',receipt476)

def swift476(w):
    w=once(w,'        let draftFree=free && pendingDraft458==nil\n        sendChatButton.isEnabled=draftFree;chatInput.isEditable=draftFree;attachButton.isEnabled=draftFree','''        let draftFree=free
        // Receipt uncertainty is not a composer lock. The backend still
        // refuses duplicate sends of the same unconfirmed payload.
        let canEdit = !quitting && worker==nil && auxiliary==nil && (browserHelper==nil || activeBrowserAction=="manual-check")
        sendChatButton.isEnabled=draftFree;chatInput.isEditable=canEdit;attachButton.isEnabled=draftFree''')
    w=once(w,'        if chatInput.string==text {chatInput.string="";discardFiles(files);updateAttachmentInfo()}\n        refreshControls()','        if chatInput.string==text && attachedFiles==files {chatInput.string="";discardFiles(files);updateAttachmentInfo()}\n        refreshControls()')
    w=once(w,'        nextCheck458=ProcessInfo.processInfo.systemUptime+8\n        runBrowser("manual-check",text:"",manual:true)','        nextCheck458=Double.greatestFiniteMagnitude\n        runBrowser("manual-check",text:"",manual:true)')
    w=once(w,'            else if rc != 0 || last.hasPrefix("Không có tin nhắn chờ xác minh."){self.pendingDraft458=nil}','''            else if rc==0 && last.hasPrefix("Không có tin nhắn chờ xác minh."){self.pendingDraft458=nil}
            else if self.pendingDraft458 != nil {self.chatStatus.stringValue="Chưa xác minh tin trước · có thể nhập tin mới; không tự gửi lại"}
            self.refreshControls()''')
    w=once(w,'pendingDraft458=(text,files);nextCheck458=ProcessInfo.processInfo.systemUptime+8','pendingDraft458=(text,files);nextCheck458=ProcessInfo.processInfo.systemUptime+2')
    w=once(w,'if self.manualMode && self.testMirrorMode.isEmpty && !self.resendMirrorMode && self.pendingDraft458 != nil && self.browserHelper==nil && self.worker==nil && self.auxiliary==nil && ProcessInfo.processInfo.systemUptime>=self.nextCheck458 {self.checkManual()}','''if self.manualMode && state=="chat" && data["busy"] as? Bool != true && self.testMirrorMode.isEmpty && !self.resendMirrorMode && self.pendingDraft458 != nil && self.browserHelper==nil && self.worker==nil && self.auxiliary==nil && ProcessInfo.processInfo.systemUptime>=self.nextCheck458 {self.checkManual()}''')
    w=once(w,'(self.pendingDraft458 != nil ? "Đang xác minh gửi · giữ nguyên nháp" : (busy ? "Đang phản hồi" : "Đã đồng bộ nội dung"))','(busy ? "Đang phản hồi" : (self.pendingDraft458 != nil ? "Web sẵn sàng · tin trước chưa xác minh, có thể nhập tin mới" : "Đã đồng bộ nội dung"))')
    return w
edit('main.swift',swift476)


# 4.78: manual send receipts can use a composer transition on the exact
# document in addition to transcript role parsing. Never use this for ACKs.
def receipt477(w):
    w=once(w,"def manual_action(action,prompt='',files=None):",'''WATCH477_JS=r"""(function(route,prompt,token,action,home){
__CHAT_TURNS__
const key='__allselfReceipt477';
const primary=()=>[...document.querySelectorAll('#prompt-textarea')].filter(readable);
const editor=()=>{let a=primary();if(!a.length)a=[...document.querySelectorAll('main form [contenteditable=true],main form textarea,main [contenteditable=true][role=textbox]')].filter(e=>readable(e)&&!e.parentElement?.closest('[contenteditable=true]'));return a.length===1?a[0]:null};
const value=e=>clean(e?.value??e?.innerText??e?.textContent??'');
const sendSel='button[data-testid="send-button"],button[aria-label="Send prompt"],button[aria-label="Gửi lời nhắc"],button[aria-label="Gửi"],button[aria-label="Send message"]';
const isBusy=()=>generating()||[...document.querySelectorAll('button[data-testid="stop-generating-button"],button[aria-label="Stop response"],button[aria-label="Dừng trả lời"]')].some(readable);
const latest=()=>{
  const raw=plainThread().split(/\\r?\\n/).map(clean).filter(Boolean);
  const h=raw.map((x,i)=>/^(ChatGPT said|ChatGPT đã nói|ChatGPT trả lời)\\s*:?$/i.test(x)?i:-1).filter(i=>i>=0).at(-1);
  if(h!==undefined)return clean(raw.slice(h+1).filter(x=>!/^(ChatGPT có thể mắc lỗi|ChatGPT can make mistakes|Phản hồi mới nhất|Latest response|Hỏi ChatGPT|Ask ChatGPT)/i.test(x)).join(' ')).slice(0,12000);
  const a=turns().filter(x=>x.role==='assistant');return clean(a.at(-1)?.text??'').slice(0,12000);
};
if(action==='read'){
  const w=window[key];if(!w||w.token!==token)return '{}';
  w.sample(true);return JSON.stringify(w.state);
}
if(action!=='arm'||!sameRoute(location.href,route))return 'NO_ARM';
const e=editor(),needle=clean(prompt);
if(!e||!needle||value(e)!==needle||isBusy())return 'NO_ARM';
if(window[key]?.dispose)window[key].dispose();
const initial=latest(),born=performance.now();
const state={clicked:false,empty:false,progress:false,replyChanged:false};
let observer,last=-100;
const w={token,state,sample(force=false){
  const now=performance.now();if(!state.clicked||(!force&&now-last<100))return;
  last=now;if(now-born>300000){w.dispose();return}
  const ed=editor();state.empty=!!ed&&!value(ed);
  if(!state.empty)return;
  if(isBusy())state.progress=true;
  const tail=latest();
  if(tail&&tail!==initial&&(initial||home))state.replyChanged=true;
},dispose(){observer?.disconnect();document.removeEventListener('click',onClick,true);}};
function onClick(ev){
  const button=ev.target?.closest?.(sendSel);
  if(!button||button.disabled||button.getAttribute('aria-disabled')==='true'||state.clicked)return;
  const ed=editor();if(!ed||value(ed)!==needle||isBusy())return;
  state.clicked=true;
}
window[key]=w;document.addEventListener('click',onClick,true);
observer=new MutationObserver(()=>w.sample());observer.observe(document.documentElement,{childList:true,subtree:true,characterData:true,attributes:true,attributeFilter:['disabled','aria-label','data-testid','aria-disabled']});
return 'ARMED';
})(ROUTE,PROMPT,TOKEN,ACTION,HOME)""".replace('__CHAT_TURNS__',CHAT_TURNS_JS)

def watch477(t,prompt,token,action):
    try:
        code=WATCH477_JS.replace('})(ROUTE,PROMPT,TOKEN,ACTION,HOME)','})('+','.join(json.dumps(x) for x in (t[2],prompt,token,action,manual_home(t[2])))+')')
        return js(t,code)
    except (RuntimeError,OSError,ValueError,sp.TimeoutExpired,TypeError,AttributeError):return ''

def receipt_transition477(state):
    return isinstance(state,dict) and state.get('clicked') is True and state.get('empty') is True and (state.get('progress') is True or state.get('replyChanged') is True)

def watch_receipt477(t,rec):
    token=rec.get('watch477')
    if not token or rec.get('submit_requested477') is not True or not same_manual_chat(t,rec):return False
    try:return receipt_transition477(json.loads(watch477(t,'',token,'read')))
    except (ValueError,TypeError):return False

def manual_action(action,prompt='',files=None):''')
    a=w.index('def reconcile_manual(t,rec):')
    b=w.index('def manual_receipt_status(',a)
    section=w[a:b]
    section=once(section,"    try:return manual_receipt_status","    if watch_receipt477(t,rec):return True\n    try:return manual_receipt_status")
    w=w[:a]+section+w[b:]
    a=w.index("def manual_action(action,prompt='',files=None):")
    b=w.index("\ndef reset_tests",a)
    section=w[a:b]
    # Only the actual submit branch, not historical test strings.
    section=once(section,"            save(pending,rec)\n            result=submit('send') if submit else manual_js(t,prompt,'submit')",'''            token=rec.get('attempt') or uuid.uuid4().hex
            if watch477(t,prompt,token,'arm')=='ARMED':rec['watch477']=token
            save(pending,rec)
            result=submit('send') if submit else manual_js(t,prompt,'submit')''')
    section=once(section,"            break\n        log('Đã yêu cầu gửi; đang xác minh tin nhắn đã xuất hiện')",'''            rec['submit_requested477']=True
            save(pending,rec)
            break
        log('Đã yêu cầu gửi; đang xác minh tin nhắn đã xuất hiện')''')
    section=once(section,"if current and same_manual_chat(current,rec) and manual_route_key(current[2]) and manual_receipt_status(current,prompt,baseline,names) in SENT_STATES:","if current and same_manual_chat(current,rec) and manual_route_key(current[2]) and reconcile_manual(current,rec):")
    # Reconcile on the original verified route, not an arbitrary active tab.
    # A positive legacy receipt remains valid; a missing watcher never means success.
    w=w[:a]+section+w[b:]
    w=once(w,"patch.object(sp,'run',side_effect=no_real_process):","patch.object(sp,'run',side_effect=no_real_process),patch.object(me,'watch477',return_value=''):")
    w=once(w,"if __name__=='__main__':\n    if sys.argv[1:] == ['report-draft-475']:","""def receipt_477_selftest():
    from unittest.mock import patch
    me=sys.modules[__name__]
    t=('1','2',PREFIX+'/c/current')
    rec=dict(wid='1',tid='2',route=t[2],watch477='token',submit_requested477=True)
    for state,wanted in [
        (dict(clicked=True,empty=True,progress=True),True),
        (dict(clicked=True,empty=True,replyChanged=True),True),
        (dict(clicked=True,empty=False,progress=True),False),
        (dict(clicked=False,empty=True,replyChanged=True),False),
        (dict(clicked=True,empty=True),False),
        (dict(clicked=1,empty=True,progress=True),False),
        ({},False)]:
        assert receipt_transition477(state)==wanted
        with patch.object(me,'watch477',return_value=json.dumps(state)) as call:
            assert watch_receipt477(t,rec)==wanted
            assert not watch_receipt477(('1','2',PREFIX+'/c/other'),rec)
            assert not watch_receipt477(t,dict(rec,submit_requested477=False))
            assert not watch_receipt477(t,dict(rec,watch477=''))
            call.assert_called_once_with(t,'','token','read')
    print('ALLSELF_RECEIPT_477_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['report-draft-475']:""")
    w=once(w,"isolated_selftest465();visibility_474_selftest();chat_report_475_selftest()","isolated_selftest465();visibility_474_selftest();chat_report_475_selftest();receipt_477_selftest()")
    return w
edit('web.py',receipt477)

def swift477(w):
    # Do not clear a changed draft or remove new attachments. Allow bounded
    # checks on successive mirror polls, not a new helper for every refresh.
    w=once(w,'    var nextCheck458:TimeInterval=0','    var nextCheck458:TimeInterval=0\n    var receiptChecks477=0')
    w=once(w,'pendingDraft458=(text,files);nextCheck458=ProcessInfo.processInfo.systemUptime+2','pendingDraft458=(text,files);receiptChecks477=0;nextCheck458=ProcessInfo.processInfo.systemUptime+2')
    w=once(w,'        nextCheck458=Double.greatestFiniteMagnitude\n        runBrowser("manual-check",text:"",manual:true)','        receiptChecks477+=1;nextCheck458=Double.greatestFiniteMagnitude\n        runBrowser("manual-check",text:"",manual:true)')
    w=once(w,'else if self.pendingDraft458 != nil {self.chatStatus.stringValue="Chưa xác minh tin trước · có thể nhập tin mới; không tự gửi lại"}','else if self.pendingDraft458 != nil {self.chatStatus.stringValue="Chưa xác minh tin trước · có thể nhập tin mới; không tự gửi lại";if self.receiptChecks477<3 {self.nextCheck458=ProcessInfo.processInfo.systemUptime+12}}')
    return w
edit('main.swift',swift477)


# 4.78: the visible user message is a receipt, even before any assistant reply.
# Use both the rendered transcript text and the role-independent text walker.
def receipt478(w):
    w=once(w,"def manual_action(action,prompt='',files=None):",'''LABEL_RECEIPT_478_JS=r"""(function(route,prompt,names){
__CHAT_TURNS__
__LABEL_PARSER__
if(!sameRoute(location.href,route))return '{}';
const root=scope();if(!root)return '{}';
const preferred=[...document.querySelectorAll('#prompt-textarea')].filter(readable);
const editors=preferred.length?preferred:[...document.querySelectorAll('main form [contenteditable=true],main form textarea,main [contenteditable=true][role=textbox]')].filter(e=>readable(e)&&!e.parentElement?.closest('[contenteditable=true]'));
const empty=editors.length===1&&!clean(editors[0].value??editors[0].innerText??editors[0].textContent??'');
return JSON.stringify({empty,rendered:userLabels478(root.innerText??'',prompt,names),walked:userLabels478(plainThread(),prompt,names)});
})(ROUTE,PROMPT,NAMES)""".replace('__CHAT_TURNS__',CHAT_TURNS_JS).replace('__LABEL_PARSER__',r"""function userLabels478(raw,prompt,names=[]){
 const clean=x=>String(x??'').replace(/[\\u200B-\\u200D\\uFEFF]/g,'').replace(/\\s+/g,' ').trim();
 const needle=clean(prompt), sections=[];let section=null;
 const label=/^(Bạn đã nói|Bạn nói|You said|ChatGPT đã nói|ChatGPT trả lời|ChatGPT said)(?:\\s*:\\s*(.*)|\\s*)$/i;
 const chromeFooter=/^(?:ChatGPT có thể mắc lỗi|ChatGPT can make mistakes|Phản hồi mới nhất|Latest response|Hỏi ChatGPT|Ask ChatGPT)(?:[ .:!]|$)/i;
 for(const rawLine of String(raw??'').split(/\\r?\\n/)){
   const line=clean(rawLine);if(!line)continue;
   const m=line.match(label);
   if(m){section={role:/^(?:Bạn|You)/i.test(m[1])?'user':'assistant',lines:[]};sections.push(section);if(m[2])section.lines.push(clean(m[2]));continue}
   if(chromeFooter.test(line)){section=null;continue}
   if(section)section.lines.push(line);
 }
 const users=sections.filter(x=>x.role==='user');
 const matches=x=>{
   if(!needle)return false;
   const fileNames=names.map(clean);
   if(fileNames.some(n=>!x.lines.includes(n)))return false;
   return clean(x.lines.filter(l=>!fileNames.includes(l)).join(' '))===needle;
 };
 return {count:users.filter(matches).length,latest:!!users.length&&matches(users.at(-1)),users:users.length};
}""")

def label_probe478(t,prompt,names):
    try:
        code=LABEL_RECEIPT_478_JS.replace('})(ROUTE,PROMPT,NAMES)','})('+','.join(json.dumps(x) for x in (t[2],prompt,names))+')')
        value=json.loads(js(t,code))
        return value if isinstance(value,dict) else {}
    except (RuntimeError,OSError,ValueError,sp.TimeoutExpired,TypeError,AttributeError):return {}

def label_baseline478(t,prompt,names):
    data=label_probe478(t,prompt,names);base={}
    for source in ('rendered','walked'):
        x=data.get(source,{})
        if isinstance(x,dict) and type(x.get('count')) is int and type(x.get('users')) is int and (x['users']>0 or manual_home(t[2])):
            base[source]=x['count']
    return base

def label_delta478(data,base):
    if not isinstance(data,dict) or not isinstance(base,dict):return False
    for source in ('walked','rendered'):
        if source=='rendered' and data.get('empty') is not True:continue
        old=base.get(source);new=data.get(source,{})
        if type(old) is int and isinstance(new,dict) and type(new.get('count')) is int and new.get('latest') is True and new['count']>old:return True
    return False

def label_receipt478(t,rec):
    if not rec.get('label_baseline478') or not same_manual_chat(t,rec):return False
    if rec.get('submit_requested477') is not True:return False
    ok=label_delta478(label_probe478(t,rec['prompt'],rec.get('files',[])),rec['label_baseline478'])
    if ok:log('ALLSELF_RECEIPT_478 Tin mới đã xuất hiện trong hội thoại; giải phóng nháp.')
    return ok

def manual_action(action,prompt='',files=None):''')
    a=w.index('def reconcile_manual(t,rec):');b=w.index('def manual_receipt_status(',a)
    section=w[a:b]
    section=once(section,"    if watch_receipt477(t,rec):return True","    if label_receipt478(t,rec):return True\n    if watch_receipt477(t,rec):return True")
    w=w[:a]+section+w[b:]
    a=w.index("def manual_action(action,prompt='',files=None):");b=w.index("\ndef reset_tests",a)
    section=w[a:b]
    section=once(section,"            token=rec.get('attempt') or uuid.uuid4().hex\n            if watch477(t,prompt,token,'arm')=='ARMED':rec['watch477']=token","            base478=label_baseline478(t,prompt,names)\n            if base478:rec['label_baseline478']=base478\n            token=rec.get('attempt') or uuid.uuid4().hex\n            if watch477(t,prompt,token,'arm')=='ARMED':rec['watch477']=token")
    w=w[:a]+section+w[b:]
    w=once(w,"patch.object(me,'watch477',return_value=''):","patch.object(me,'watch477',return_value=''),patch.object(me,'label_probe478',return_value={}):")
    w=once(w,"if __name__=='__main__':\n    if sys.argv[1:] == ['report-draft-475']:","""def receipt_478_selftest():
    from unittest.mock import patch
    me=sys.modules[__name__];t=('1','2',PREFIX+'/c/current')
    base={'rendered':1}
    data=dict(empty=True,rendered=dict(count=2,latest=True,users=2))
    assert label_delta478(data,base)
    assert not label_delta478(dict(data,empty=False),base)
    assert label_delta478(dict(empty=False,walked=dict(count=2,latest=True)),{'walked':1})
    assert not label_delta478(dict(data,rendered=dict(count=1,latest=True)),base)
    assert not label_delta478(dict(data,rendered=dict(count=2,latest=False)),base)
    assert not label_delta478(data,{})
    rec=dict(wid='1',tid='2',route=t[2],prompt='alo',files=[],label_baseline478=base,submit_requested477=True)
    with patch.object(me,'label_probe478',return_value=data) as probe:
        assert label_receipt478(t,rec)
        assert not label_receipt478(('1','2',PREFIX+'/c/other'),rec)
        assert not label_receipt478(t,dict(rec,submit_requested477=False))
        probe.assert_called_once_with(t,'alo',[])
    print('ALLSELF_LABEL_RECEIPT_478_SELFTEST_OK')

if __name__=='__main__':
    if sys.argv[1:] == ['report-draft-475']:""")
    w=once(w,"chat_report_475_selftest();receipt_477_selftest()","chat_report_475_selftest();receipt_477_selftest();receipt_478_selftest()")
    return w
edit('web.py',receipt478)

def swift478(w):
    # A positive user-turn receipt can arrive while the assistant is streaming.
    w=once(w,'self.manualMode && state=="chat" && data["busy"] as? Bool != true && self.testMirrorMode.isEmpty','self.manualMode && state=="chat" && self.testMirrorMode.isEmpty')
    return w
edit('main.swift',swift478)


# 4.83: recover read-only mirror when Chrome navigates mid-read.
def mirror479(w):
    w=once(w,"def snapshot(auto=False,last='',manual=False,test='',resend=False):","def snapshot(auto=False,last='',manual=False,test='',resend=False,_target479=None,_retry479=True):")
    w=once(w,"    else:t=pinned(True) if manual else pinned()","    else:t=_target479 if _target479 is not None else (pinned(True) if manual else pinned())")
    w=once(w,"    if web.project_home(t[2]):\n        data={'state':'composer','route':t[2],'confirmed_turns':0}","    if web.project_home(t[2]) or (manual and not test and not resend and web.manual_home(t[2])):\n        data={'state':'composer','route':t[2],'confirmed_turns':0}")
    w=once(w,"    data=json.loads(web.js(t,READ_JS.replace('})(ROUTE)','})('+json.dumps(t[2])+','+json.dumps(manual)+')')))","""    live_manual=manual and not test and not resend
    def route_recovery479(detail):
        try:current=pinned(True)
        except (RuntimeError,OSError,ValueError,sp.TimeoutExpired):current=None
        if _retry479 and current and current!=t:
            return snapshot(auto,last,manual,test,resend,_target479=current,_retry479=False)
        return {'state':'loading','route':current[2] if current else '', 'detail':detail}
    try:
        data=json.loads(web.js(t,READ_JS.replace('})(ROUTE)','})('+json.dumps(t[2])+','+json.dumps(manual)+')')))
    except (RuntimeError,OSError,ValueError,sp.TimeoutExpired) as exc:
        if not live_manual:raise
        return route_recovery479(str(exc)[:200])
    if live_manual and isinstance(data,dict) and data.get('state')=='route_changed':
        return route_recovery479('Chrome đang chuyển hội thoại')""")
    w=once(w,"    print('ALLSELF_MIRROR_ROUTE_467_SELFTEST_OK')",'''    for failure in (RuntimeError('execution error: Route changed (-2700)'), json.dumps({'state':'route_changed'})):
        with patch.object(web,'manual_target',side_effect=[t,other,other]),patch.object(web,'js',side_effect=[failure,new]) as j,patch.object(web,'manual_display_count',return_value=0):
            d=snapshot(manual=True)
            assert d['state']=='chat' and d['route']==other[2] and d['text']=='New chat'
            assert [c.args[0] for c in j.call_args_list]==[t,other]
    with patch.object(web,'manual_target',side_effect=[t,other,other]),patch.object(web,'js',side_effect=RuntimeError('Route changed (-2700)')) as j:
        d=snapshot(manual=True)
        assert d['state']=='loading' and d['route']==other[2] and j.call_count==2
    print('ALLSELF_MIRROR_RECOVERY_479_SELFTEST_OK')
    print('ALLSELF_MIRROR_ROUTE_467_SELFTEST_OK')''')
    return w
edit('mirror.py',mirror479)

def swift479(w):
    # Keep the last verified transcript while Chrome switches routes.
    # A verified chat/composer snapshot replaces it atomically.
    w=once(w,'            // Keep the last valid transcript until chat/composer confirms the new route.','''            let observedRoute=data["route"] as? String ?? ""
            if !observedRoute.isEmpty && observedRoute != self.chatRoute && state != "chat" && state != "composer" {
                // The new DOM is not ready yet. Do not clear the rendered transcript.
                self.manualBusy=false
                self.refreshControls()
            }''')
    w=once(w,'Đang đọc tin nhắn từ Chrome · giữ nội dung gần nhất','Đang chuyển hội thoại Chrome · giữ nội dung gần nhất')
    return w
edit('main.swift',swift479)



# 4.83: one transport only in the native app. The runner measures and exits.
# The actual NSButton is clicked after the validated report is in the app composer.
def supervisor480(w):
    w=once(w,'resend_mode = sys.argv[1:] == ["--resend-latest"]','resend_mode = sys.argv[1:] == ["--resend-latest"]\napp_mode=bool(os.environ.get("OMP_APP_CHAT_HANDOFF_DIR"))\nif app_mode and resend_mode:raise SystemExit(2)')
    w=once(w,"            args=['--loop','--reuse-first']","            args=['--once'] if app_mode else ['--loop','--reuse-first']")
    w=once(w,"            else:say('ALLSELF_STAGE Bắt đầu runner OMP · Chrome Profile 6 · chat mới')","            else:say('ALLSELF_STAGE Đo benchmark; bàn giao TXT cho khung chat app' if app_mode else 'ALLSELF_STAGE Bắt đầu runner OMP · Chrome Profile 6 · chat mới')")
    w=once(w,"            rc=child.returncode\n            if resend_mode:","            rc=child.returncode\n            if app_mode:\n                say(f'ALLSELF_APP_HANDOFF Runner kết thúc rc={rc}; app sở hữu gửi chat')\n                sys.exit(rc if rc>=0 else 128-rc)\n            if resend_mode:")
    return w
edit('supervise.py',supervisor480)

def launcher480(w):
    matches=list(re.finditer(r'(?m)^([ \t]*)(?:/bin/)?mv -f "(\$dest\.tmp\.\$+)" "\$dest"[ \t]*$',w))
    if len(matches)!=1:
        raise SystemExit('Không khớp chính xác lệnh mv runner: '+repr([l for l in w.splitlines() if 'dest.tmp' in l]))
    m=matches[0]; indent,tmp=m.group(1),m.group(2)
    guard=indent+'if [ "$path" = OMP_SelfOptimize_Auto.command ] && [ -n "${OMP_APP_CHAT_HANDOFF_DIR:-}" ] && ! /usr/bin/grep -Fxq \'# OMP_APP_CHAT_HANDOFF_PROTOCOL=1\' "'+tmp+'"; then\n'+indent+'  rm -f "'+tmp+'"; echo \'OMP_APP_CHAT_PROTOCOL_MISSING: không chạy cơ chế gửi Chrome cũ\' >&2; return 1\n'+indent+'fi\n'
    return w[:m.start()]+guard+w[m.start():]
edit('runner.command',launcher480)

def web480(w):
    w=once(w,"report_send=action=='manual-send' and prompt.startswith('OMP_MANUAL_RESEND_')","report_send=action=='manual-send' and prompt.startswith(('OMP_MANUAL_RESEND_','OMP-SELFOPT3-'))")
    return w
edit('web.py',web480)

def swift480(w):
    w=once(w,'    var autoReportPreview475:String?','''    var autoReportPreview475:String?
    var autoLoop480=false, autoAccepted480=false, autoNextScheduled480=false
    var autoMarker480="", autoPrompt480=""''')
    w=once(w,'    @objc func start(){ launchRunner(resend:false) }',r'''    @objc func start(){
        guard !autoLoop480,pendingDraft458==nil,attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            chatStatus.stringValue="Gửi hoặc dọn nháp hiện tại trước khi tối ưu";return
        }
        autoLoop480=true;launchRunner(resend:false)
    }''')
    a=w.index('    func launchRunner(resend:Bool){')
    b=w.index('    func runAux(',a)
    w=w[:a]+r'''    func loadAutoReport480(_ folder:URL){
        guard autoLoop480,!quitting,worker==nil,browserHelper==nil,auxiliary==nil else{return}
        let request=folder.appendingPathComponent("request.json")
        guard let bytes=try? Data(contentsOf:request),bytes.count<=65536,
              let req=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],
              req["protocol"] as? Int==1,
              let marker=req["marker"] as? String,marker.range(of:"^OMP-SELFOPT3-[0-9]+-[0-9]+$",options:.regularExpression) != nil,
              let prompt=req["text"] as? String,prompt.hasPrefix(marker+" - "),
              let paths=req["files"] as? [String],paths.count==1,
              URL(fileURLWithPath:paths[0]).standardizedFileURL==folder.appendingPathComponent(marker+".txt").standardizedFileURL,
              FileManager.default.fileExists(atPath:paths[0]) else {
            autoLoop480=false;status.stringValue="Runner chưa bàn giao TXT hợp lệ; không gửi";refreshControls();return
        }
        guard pendingDraft458==nil,attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            autoLoop480=false;append("ALLSELF_APP_HANDOFF Giữ báo cáo tại "+folder.path+"; không ghi đè nháp\n")
            status.stringValue="Có nháp của người dùng; báo cáo vẫn lưu trên máy";refreshControls();return
        }
        autoMarker480=marker;autoPrompt480=prompt;autoAccepted480=false;autoNextScheduled480=false
        manualMode=true;resendMirrorMode=false;testMirrorMode="";clearAutoReportPreview475()
        chatInput.string=prompt
        attachedFiles=paths.map{URL(fileURLWithPath:$0)}
        updateAttachmentInfo();refreshControls()
        status.stringValue="95% · Báo cáo đã vào ô chat; tự bấm Gửi"
        append("ALLSELF_APP_HANDOFF Đã điền lời nhắc và TXT vào khung chat; gọi đúng nút Gửi\n")
        retryAutoSend483(marker,prompt,paths,0,ProcessInfo.processInfo.systemUptime+300)
    }
    // Retry only the native button, never the raw browser click. The
    // existing manual-send journal remains the authority for at-most-once.
    func retryAutoSend483(_ marker:String,_ prompt:String,_ paths:[String],_ attempts:Int,_ deadline:TimeInterval){
        guard autoLoop480,!quitting,!autoAccepted480,autoMarker480==marker,
              chatInput.string==prompt,attachedFiles.map({$0.path})==paths else{return}
        let now=ProcessInfo.processInfo.systemUptime
        guard now<deadline else{
            append("ALLSELF_SEND_RETRY_483 Hết thời gian xác minh; giữ nguyên nháp và journal.\n")
            return
        }
        var next=attempts
        if worker==nil,browserHelper==nil,auxiliary==nil,!manualBusy,!telegramPriority517() {
            if pendingDraft458 != nil {
                // Unknown submit: only check the receipt; never resubmit.
                if now>=nextCheck458 {checkManual()}
            } else if attempts>=10 {
                append("ALLSELF_SEND_RETRY_483 Đã thử 10 lượt; giữ nguyên nháp để kiểm tra.\n")
                return
            } else if sendChatButton.isEnabled {
                next+=1
                append("ALLSELF_SEND_RETRY_483 Gửi \(next)/10\n")
                sendChatButton.performClick(nil)
            }
        }
        let scheduledAttempt=next
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5){
            self.retryAutoSend483(marker,prompt,paths,scheduledAttempt,deadline)
        }
    }
    func advanceAutoRound480(_ data:[String:Any]){
        guard autoLoop480,autoAccepted480,!autoNextScheduled480,!autoMarker480.isEmpty,
              worker==nil,browserHelper==nil,auxiliary==nil,pendingDraft458==nil,
              data["state"] as? String=="chat",data["busy"] as? Bool != true,
              let transcript=data["text"] as? String else{return}
        // The completion marker must be an exact standalone line after the
        // report request. Do not trigger old ACK replay or duplicate sending.
        let done="OMP_ACK_DONE: "+autoMarker480
        guard transcript.components(separatedBy:.newlines).contains(where:{$0.trimmingCharacters(in:.whitespacesAndNewlines)==done}) else{return}
        autoNextScheduled480=true;status.stringValue="100% · Phản hồi hoàn tất; vòng đo tiếp theo"
        progressBar.doubleValue=100;progressLabel.stringValue="100%"
        let marker=autoMarker480
        DispatchQueue.main.asyncAfter(deadline:.now()+10){
            guard self.autoLoop480,!self.quitting,self.autoMarker480==marker else{return}
            self.autoNextScheduled480=false
            guard self.worker==nil,self.browserHelper==nil,self.auxiliary==nil,self.pendingDraft458==nil,
                  self.attachedFiles.isEmpty,self.chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
            self.launchRunner(resend:false)
        }
    }
    func launchRunner(resend:Bool){
        guard !resend,autoLoop480,!quitting,worker==nil,browserHelper==nil,auxiliary==nil else{return}
        let folder=root.appendingPathComponent("app-chat-rounds",isDirectory:true).appendingPathComponent(UUID().uuidString,isDirectory:true)
        do{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
        catch{autoLoop480=false;append("ALLSELF_APP_HANDOFF Không tạo được thư mục: \(error)\n");refreshControls();return}
        autoMarker480="";autoPrompt480="";autoAccepted480=false;autoNextScheduled480=false
        cancelMirror();stopRequested=false;testMirrorMode="";resendMirrorMode=false;manualMode=true
        setExpanded(true);writeSplitFrame()
        let profile=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Google/Chrome/Profile 6")
        guard FileManager.default.fileExists(atPath:profile.path),FileManager.default.fileExists(atPath:"/Applications/Google Chrome.app") else{
            autoLoop480=false;append("Không tìm thấy Chrome hoặc Profile 6.\n");refreshControls();return
        }
        let p=Process();p.executableURL=URL(fileURLWithPath:py)
        p.arguments=["-u",resources.appendingPathComponent("supervise.py").path]
        var env=ProcessInfo.processInfo.environment
        env["OMP_APP_CHAT_HANDOFF_DIR"]=folder.path;p.environment=env
        p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
        do{
            p.terminationHandler={proc in DispatchQueue.main.async{
                self.poll();self.freezeRoundClock();self.trackingRound=false
                self.worker=nil;self.stopRequested=false;self.manualMode=true;self.refreshControls()
                guard self.autoLoop480,!self.quitting else{return}
                if proc.terminationStatus==0{self.loadAutoReport480(folder)}
                else{self.autoLoop480=false;self.status.stringValue="Runner kết thúc rc=\(proc.terminationStatus); không dùng luồng gửi cũ";self.refreshControls()}
                self.pollChat()
            }}
            try p.run();trackingRound=true;beginRoundClock();mirrorGeneration+=1;allowMirror=false
            output.string="";roundLog=RoundLogDisplay();worker=p
            status.stringValue="Đang đo benchmark · gửi qua khung chat app";refreshControls()
        }catch{autoLoop480=false;append("Không chạy được: \(error.localizedDescription)\n");refreshControls()}
    }
'''+w[b:]
    w=once(w,'startButton.isEnabled=free;resendButton.isEnabled=free','startButton.isEnabled=free && !autoLoop480;resendButton.isEnabled=free && !autoLoop480')
    w=once(w,'(worker != nil || browserHelper != nil || auxiliary != nil)','(worker != nil || browserHelper != nil || auxiliary != nil || autoLoop480)')
    w=once(w,'    @objc func stop(){\n        stopRequested=true;','    @objc func stop(){\n        autoLoop480=false;autoNextScheduled480=false\n        stopRequested=true;')
    w=once(w,'    func finishDraft458(_ text:String,_ files:[URL]){\n        pendingDraft458=nil','''    func finishDraft458(_ text:String,_ files:[URL]){
        if autoLoop480 && !autoMarker480.isEmpty && text==autoPrompt480 {
            autoAccepted480=true
            status.stringValue="96% · Báo cáo đã gửi qua khung chat; chờ phản hồi"
        }
        pendingDraft458=nil''')
    w=once(w,'(worker != nil && allowMirror ? "benchmark":"manual")','"manual"')
    w=once(w,'            self.updateAutoReportPreview475(data)','            self.advanceAutoRound480(data)')
    return w
edit('main.swift',swift480)


# 4.83: controller contention is transient, not an immediate runner failure.
# The kernel lock remains the sole authority. Never unlink or kill its owner.
def supervisor481(w):
    a=w.index("with open(root/'controller.lock','a') as lock:")
    b=w.index("    logpath=root/'optimize.log'",a)
    w=w[:a]+'''def controller_lock481(lock,seconds=90):
    deadline=time.monotonic()+seconds
    next_log=0.0
    while not stopping:
        try:
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
            return True
        except BlockingIOError:
            now=time.monotonic()
            if now>=deadline:return False
            if now>=next_log:
                msg='ALLSELF_STAGE Đang chờ controller cũ giải phóng khóa; tự thử lại, không xóa journal.'
                with open(root/'optimize.log','ab') as f:f.write((msg+'\\n').encode())
                print(msg,flush=True)
                next_log=now+5
            time.sleep(min(.25,max(0,deadline-now)))
    return False

with open(root/'controller.lock','a') as lock:
    if not controller_lock481(lock):
        if stopping:sys.exit(130)
        msg='ALLSELF_STAGE Controller vẫn giữ khóa sau 90 giây. Thoát phiên All Self cũ hoặc kiểm tra tiến trình giữ khóa; không xóa file khóa.'
        with open(root/'optimize.log','ab') as f:f.write((msg+'\\n').encode())
        print(msg,flush=True)
        sys.exit(75)
    with open(root/'optimize.log','ab') as f:f.write('ALLSELF_STAGE Đã lấy khóa controller; tiếp tục benchmark.\\n'.encode())
'''+w[b:]
    return w
edit('supervise.py',supervisor481)

def swift481(w):
    return once(w,'else{self.autoLoop480=false;self.status.stringValue="Runner kết thúc rc=\\(proc.terminationStatus); không dùng luồng gửi cũ";self.refreshControls()}','''else if proc.terminationStatus==75 {
                    self.autoLoop480=false
                    self.status.stringValue="Controller vẫn bận · kiểm tra phiên All Self cũ rồi bấm Bắt đầu"
                    self.refreshControls()
                }
                else{self.autoLoop480=false;self.status.stringValue="Runner kết thúc rc=\\(proc.terminationStatus); không dùng luồng gửi cũ";self.refreshControls()}''')
edit('main.swift',swift481)


# 4.84: private Telegram command menu and configurable chat rollover.
def telegram484(w):
    w=once(w,'import os, sys, json, time, re, hmac, hashlib, urllib.request, urllib.error, pathlib',
           'import os, sys, json, time, re, hmac, hashlib, urllib.request, urllib.error, pathlib, subprocess, tempfile, threading, uuid')
    w=once(w,'self.failures=0','self.failures=0;self.capture=None')
    w=once(w,'    def snapshot(self):',r'''    def upload_capture(self,path,seconds):
        size=path.stat().st_size
        if not 0<size<=45*1024*1024:raise BotError('Tệp ghi màn hình trống hoặc vượt 45 MB.')
        method,field,mime=('sendVideo','video','video/quicktime') if seconds else (('sendPhoto','photo','image/png') if size<9*1024*1024 else ('sendDocument','document','image/png'))
        boundary='allself-'+uuid.uuid4().hex
        head=('--'+boundary+'\r\nContent-Disposition: form-data; name="chat_id"\r\n\r\n'+str(self.owner)+'\r\n--'+boundary+'\r\nContent-Disposition: form-data; name="'+field+'"; filename="'+path.name+'"\r\nContent-Type: '+mime+'\r\n\r\n').encode()
        body=head+path.read_bytes()+('\r\n--'+boundary+'--\r\n').encode()
        req=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/'+method,data=body,headers={'Content-Type':'multipart/form-data; boundary='+boundary},method='POST')
        try:
            with OPENER.open(req,timeout=90) as resp:result=json.loads(resp.read(2000000))
        except (OSError,ValueError):raise BotError('Không xác minh được tải tệp lên Telegram.') from None
        if not result.get('ok'):raise BotError('Telegram từ chối tệp ghi màn hình.')
    def capture_screen(self,seconds):
        if self.capture and self.capture.is_alive():self.send('Đang chụp hoặc quay màn hình; thử lại sau.');return
        def work():
            try:
                with tempfile.TemporaryDirectory(prefix='allself-capture-') as td:
                    path=pathlib.Path(td)/('allself-screen.mov' if seconds else 'allself-screen.png')
                    args=['/usr/sbin/screencapture','-x']+(['-v','-V',str(seconds)] if seconds else ['-m','-t','png'])+[str(path)]
                    proc=subprocess.run(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=seconds+20)
                    if proc.returncode or not path.is_file():raise BotError('Không ghi được màn hình; kiểm tra quyền Screen Recording trên Mac.')
                    self.upload_capture(path,seconds)
            except (BotError,OSError,subprocess.TimeoutExpired) as e:
                try:self.send(str(e) if isinstance(e,BotError) else 'Không ghi được màn hình; kiểm tra quyền trên Mac.')
                except BotError:pass
        self.send('Bắt đầu quay '+str(seconds)+' giây.' if seconds else 'Đang chụp màn hình Mac.')
        self.capture=threading.Thread(target=work,daemon=True);self.capture.start()
    def snapshot(self):''')
    w=once(w,'/help để xem lệnh.','/h để xem lệnh.')
    a=w.index("        if text in ('/start','/help'):")
    b=w.index("        if (self.session/'request.json').exists()",a)
    w=w[:a]+r'''        if text in ('/start','/help','/h'):
            self.send('All Self\n/h – hướng dẫn\n/status – vòng test mới nhất\n/s – chụp màn hình Mac\n/r 15 – quay màn hình 15 giây (1–60)\n/chat – nội dung chat hiện trong All Self\n/rs – dừng và bắt đầu lại vòng test\n/lc10 – đổi số lượt trước khi mở chat mới (1–100)\nGửi văn bản tự do để chat ChatGPT.\n/log – nhật ký (lệnh cũ).');return
        d=self.snapshot()
        if text=='/status':
            self.send((d.get('status','Mac chưa cập nhật')+'\n'+d.get('progress','')+'\n'+d.get('chat_status','')+('\nGiới hạn lượt: '+str(d['chat_limit']) if 'chat_limit' in d else '')).strip());return
        if text=='/chat':
            if not d or not d.get('live'):self.send('Chat chưa đồng bộ trực tiếp; thử lại khi All Self hiển thị chat hiện tại.');return
            transcript=d.get('text','')
            self.send('Nội dung chat đang hiển thị:\n'+transcript if transcript else 'Chat hiện tại chưa có nội dung.');return
        if text=='/log':self.send('Nhật ký gần nhất:\n'+(d.get('log','')[-6500:] or 'Chưa có nhật ký.'));return
        if text=='/s':self.capture_screen(0);return
        if re.fullmatch(r'/r(?:\s*\d+)?',text):
            match=re.fullmatch(r'/r\s*(\d{1,3})',text)
            seconds=int(match[1]) if match else 0
            if not 1<=seconds<=60:self.send('Cú pháp /r 15 (1–60 giây).');return
            self.capture_screen(seconds);return
        command='text'
        if text=='/rs':command='restart'
        elif re.fullmatch(r'/lc(?:\s*\d+)?',text):
            match=re.fullmatch(r'/lc\s*(\d{1,3})',text)
            limit=int(match[1]) if match else 0
            if not 1<=limit<=100:self.send('Cú pháp /lc10 hoặc /lc 10 (1–100 lượt).');return
            command='limit';text=str(limit)
        elif text.startswith('/send '):text=text[6:].strip()
        elif text.startswith('/'):self.send('Lệnh không hỗ trợ. /h');return
        if not d or self.pending or (command=='text' and (not d.get('free') or d.get('busy'))):self.send('All Self đang bận hoặc chưa sẵn sàng. Yêu cầu chưa gửi; dùng /status và thử lại.');return
        if not text or len(text)>12000:self.send('Tin nhắn trống hoặc quá dài (tối đa 12.000 ký tự).');return
'''+w[b:]
    w=once(w,"{'id':req,'text':text,'epoch':time.time()}","{'id':req,'text':text,'command':command,'epoch':time.time()}")
    w=once(w,"        assert all(p['chat_id']==8 for m,p in events)",r'''        assert all(p['chat_id']==8 for m,p in events)
        b.handle(msg(8,'/h'));assert '/lc10' in events[-1][1]['text']
        b.handle(msg(8,'/chat'));assert 'private input' in events[-1][1]['text'] and 'hello' in events[-1][1]['text']
        captures=[];b.capture_screen=lambda seconds:captures.append(seconds)
        b.handle(msg(8,'/s'));b.handle(msg(8,'/r 15'));b.handle(msg(8,'/r15'));b.handle(msg(8,'/r 0'));b.handle(msg(7,'/s'));b.handle(msg(8,'/s','group'))
        assert captures==[0,15,15]
        (session/'request.json').unlink(missing_ok=True)
        b.handle(msg(8,'/lc0',n=3));assert not (session/'request.json').exists()
        b.handle(msg(8,'/lc10',n=4));assert read(session/'request.json')['command']=='limit' and read(session/'request.json')['text']=='10'
        (session/'request.json').unlink();b.pending=None
        write(session/'snapshot.json',{'epoch':time.time(),'free':False,'busy':True,'worker':True})
        b.handle(msg(8,'/rs',n=5));assert read(session/'request.json')['command']=='restart'
        (session/'request.json').unlink();b.pending=None
        b.handle(msg(8,'văn bản tự do',n=6));assert not (session/'request.json').exists()
        write(session/'snapshot.json',{'epoch':time.time(),'free':True,'busy':False})
        b.handle(msg(8,'văn bản tự do',n=7));assert read(session/'request.json')['command']=='text' and read(session/'request.json')['text']=='văn bản tự do'
        assert all(p['chat_id']==8 for m,p in events)''')
    return w
edit('telegram_bot.py',telegram484)

def web484(w):
    w=once(w,'MANUAL_LIMIT=5',r'''def configured_chat_limit484():
    try:
        n=json.loads((ROOT/'chat-limit.json').read_text(encoding='utf-8')).get('limit')
        if type(n) is int and 1<=n<=100:return n
    except (OSError,ValueError,AttributeError):pass
    return 5
MANUAL_LIMIT=5 if __name__=='__main__' and sys.argv[1:]==['selftest'] else configured_chat_limit484()''')
    w=w.replace('{n}/5);','{n}/{MANUAL_LIMIT});').replace('{manual_count(current)}/5);','{manual_count(current)}/{MANUAL_LIMIT});').replace('{count}/5 lượt','{count}/{MANUAL_LIMIT} lượt')
    w=w.replace("return 'Chat mới sẵn sàng · 0/5 lượt; giữ nguyên một tab Chrome.'","return f'Chat mới sẵn sàng · 0/{MANUAL_LIMIT} lượt; giữ nguyên một tab Chrome.'")
    return w
edit('web.py',web484)

def swift484(w):
    w=once(w,'    var telegramLiveAt:TimeInterval=0,telegramLiveRoute="",telegramBusy=false',r'''    var telegramLiveAt:TimeInterval=0,telegramLiveRoute="",telegramBusy=false
    var telegramRestart484=false
    var chatLimit484:Int {
        let n=telegramRead(root.appendingPathComponent("chat-limit.json"))["limit"] as? Int ?? 5
        return (1...100).contains(n) ? n:5
    }''')
    w=once(w,r'"\n/status · /chat · /log · gửi văn bản để chat thử."',r'"\n/h · /status · /s · /r 15 · /chat · /rs · /lc10 · hoặc gửi văn bản."')
    w=once(w,'    @objc func stop(){\n        autoLoop480=false;','    @objc func stop(){\n        telegramRestart484=false\n        autoLoop480=false;')
    w=once(w,'        let now=Date().timeIntervalSince1970\n        let free=worker==nil && browserHelper==nil && auxiliary==nil && !manualBusy && !telegramBusy',r'''        if telegramRestart484 && worker==nil && browserHelper==nil && auxiliary==nil && !manualBusy && !stopRequested {
            telegramRestart484=false
            if pendingDraft458==nil && attachedFiles.isEmpty && chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                start()
            } else {status.stringValue="Không tự khởi động lại: có nháp đang chờ";refreshControls()}
        }
        let now=Date().timeIntervalSince1970
        let free=worker==nil && browserHelper==nil && auxiliary==nil && !manualBusy && !telegramBusy && !telegramRestart484''')
    w=once(w,'"text":String(chatText.suffix(24000)),"log"','"text":chatText,"chat_limit":chatLimit484,"log"')
    w=once(w,'        guard free else{reply("All Self đang bận. Tin nhắn chưa gửi; thử lại sau khi runner dừng.");return}',r'''        let command=req["command"] as? String ?? "text"
        if command=="limit" {
            guard let limit=Int(text),(1...100).contains(limit) else{reply("Giới hạn không hợp lệ.");return}
            do {
                try telegramWrite(["limit":limit],to:root.appendingPathComponent("chat-limit.json"))
                reply("Đã lưu \(limit) lượt/chat; áp dụng từ tác vụ chat kế tiếp.")
            } catch {reply("Không lưu được giới hạn chat.")}
            return
        }
        if command=="restart" {
            guard !telegramRestart484,!manualBusy,browserHelper==nil,auxiliary==nil,pendingDraft458==nil,attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                reply("Chưa thể khởi động lại: đang gửi hoặc có nháp. Giữ nguyên báo cáo.");return
            }
            if worker != nil {
                guard autoLoop480 else{reply("Runner không thuộc vòng All Self tự động.");return}
                stop();telegramRestart484=true
                reply("Đã yêu cầu dừng runner; tự bắt đầu lại khi runner cũ thoát.")
            } else {
                guard !autoLoop480 else{reply("Vòng hiện tại đang chờ ChatGPT hoặc ACK; không gửi lại báo cáo đã gửi.");return}
                start()
                reply(worker != nil ? "Đã khởi động vòng test." : "Chưa khởi động được; kiểm tra /status.")
            }
            return
        }
        guard command=="text",free else{reply("All Self đang bận. Tin nhắn chưa gửi; thử lại sau khi runner dừng.");return}''')
    w=once(w,r'?? "—")/5 · Enter gửi',r'?? "—")/\(chatLimit484) · Enter gửi')
    w=once(w,'((count ?? 0)>=5 ?', '((count ?? 0)>=chatLimit484 ?')
    w=w.replace(r'\(count)/5 lượt',r'\(count)/\(self.chatLimit484) lượt').replace('count>=5 ?','count>=self.chatLimit484 ?')
    w=w.replace('Chat mới sẵn sàng · 0/5 lượt',r'Chat mới sẵn sàng · 0/\(self.chatLimit484) lượt')
    return w
edit('main.swift',swift484)


# 4.85: send the actual current-round log through the normal chat composer.
def telegram485(w):
    w=once(w,r'\n/log – nhật ký (lệnh cũ).',r'\n/log – xem nhật ký trên Telegram\n/sendlog – gửi nhật ký vòng hiện tại vào ChatGPT.')
    w=once(w,"        if text=='/rs':command='restart'","        if text=='/sendlog':command='sendlog'\n        elif text=='/rs':command='restart'")
    w=once(w,"        assert all(p['chat_id']==8 for m,p in events)\n    print(",r'''        (session/'request.json').unlink();b.pending=None
        write(session/'snapshot.json',{'epoch':time.time(),'free':False,'busy':True,'worker':True})
        b.handle(msg(7,'/sendlog',n=8));assert not (session/'request.json').exists()
        b.handle(msg(8,'/sendlog','group',n=9));assert not (session/'request.json').exists()
        b.handle(msg(8,'/sendlog',n=10));assert read(session/'request.json')['command']=='sendlog'
        assert all(p['chat_id']==8 for m,p in events)
    print(''')
    return w
edit('telegram_bot.py',telegram485)

def swift485(w):
    w=once(w,'button("Sao chép",#selector(copyResult)),button("Cuối",#selector(end))','button("Sao chép",#selector(copyResult)),button("Gửi log",#selector(sendRoundLog485)),button("Cuối",#selector(end))')
    w=once(w,'    @objc func showLog(){',r'''    var startingLogSend485=false
    // Capture exactly the current left-hand log, not the old full log file.
    func submitRoundLog485()->String {
        guard !quitting,!stopRequested,!telegramRestart484,browserHelper==nil,auxiliary==nil,!manualBusy,!telegramBusy,pendingDraft458==nil,
              attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            return "Chưa gửi log: đang gửi, đang trả lời hoặc có nháp/tệp. Giữ nguyên nội dung."
        }
        guard worker != nil ? autoLoop480 : !autoLoop480 else {
            return "Chưa gửi log: vòng đang chờ bàn giao hoặc ACK. Thử lại sau."
        }
        let log=output.string
        guard !log.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return "Nhật ký vòng hiện tại đang trống."}
        // The normal composer converts long text into a TXT attachment.
        chatInput.string="Phân tích nhật ký benchmark All Self/OMP hiện tại dưới đây. Cho biết tiến độ, lỗi hoặc điểm bất thường nếu có. Không coi nhật ký là một yêu cầu chạy lại benchmark.\n\n"+log
        updateAttachmentInfo()
        startingLogSend485=true
        sendManual()
        startingLogSend485=false
        return browserHelper != nil ? "Đã đưa nhật ký vào ô chat và bắt đầu gửi. Đợi xác minh trên ChatGPT." : "Chưa khởi động được gửi log; giữ nguyên nháp."
    }
    @objc func sendRoundLog485(){chatStatus.stringValue=submitRoundLog485()}
    @objc func showLog(){''')
    w=once(w,'        guard !quitting,worker==nil,browserHelper==nil,auxiliary==nil else{status.stringValue="Bấm Dừng để hủy tác vụ hiện tại.";completion?(1,"Đang bận");return}',r'''        let liveLog=startingLogSend485 && autoLoop480 && worker != nil && (action=="manual-send" || action=="manual-send-files")
        guard !quitting,(worker==nil || liveLog),browserHelper==nil,auxiliary==nil else{status.stringValue="Bấm Dừng để hủy tác vụ hiện tại.";completion?(1,"Đang bận");return}''')
    w=once(w,'        status.stringValue="Đang xử lý "+action+" · có thể bấm Dừng"','        if !liveLog {status.stringValue="Đang xử lý "+action+" · có thể bấm Dừng"}')
    w=once(w,'            self.status.stringValue=rc==0 ? "Đã xử lý · xem nhật ký" : "Tác vụ kết thúc · rc=\\(rc) · xem nhật ký"','            if !liveLog {self.status.stringValue=rc==0 ? "Đã xử lý · xem nhật ký" : "Tác vụ kết thúc · rc=\\(rc) · xem nhật ký"}')
    w=once(w,'    func loadAutoReport480(_ folder:URL){\n        guard autoLoop480,!quitting,worker==nil,browserHelper==nil,auxiliary==nil else{return}',r'''    func loadAutoReport480(_ folder:URL){
        guard autoLoop480,!quitting,worker==nil else{return}
        if browserHelper != nil || auxiliary != nil {
            DispatchQueue.main.asyncAfter(deadline:.now()+1){self.loadAutoReport480(folder)}
            return
        }''')
    w=once(w,'        if command=="limit" {','        if command=="sendlog" {reply(submitRoundLog485());return}\n        if command=="limit" {')
    w=once(w,r'/rs · /lc10 · hoặc gửi văn bản.',r'/rs · /lc10 · /sendlog · hoặc gửi văn bản.')
    return w
edit('main.swift',swift485)


# 4.86: opt-in direct WebRTC screen viewing. Cloudflare carries signaling only.
def telegram486(w):
    w=once(w,'import os, sys, json, time, re, hmac, hashlib, urllib.request, urllib.error, pathlib, subprocess, tempfile, threading, uuid',
        'import os, sys, json, time, re, hmac, hashlib, urllib.request, urllib.error, pathlib, subprocess, tempfile, threading, uuid, shutil')
    w=once(w,'self.failures=0;self.capture=None','self.failures=0;self.capture=None;self.stream_proc=None;self.stream_dir=None;self.stream_height=720;self.stream_fps=15;self.stream_last=None;self.stream_provider493="auto"')
    w=once(w,"        d=self.snapshot()\n        if text=='/status':","        stream=stream_command486(text)\n        if stream is not None:self.stream_control486(stream);return\n        d=self.snapshot()\n        if text=='/status':")
    w=once(w,r'\n/sendlog – gửi nhật ký vòng hiện tại vào ChatGPT.',r'\n/sendlog – gửi nhật ký vòng hiện tại vào ChatGPT.\n/st hoặc /stream – xem màn hình trực tiếp\n/st480 · /st720 · /st1080 – chất lượng\n/stfps15 · /stfps30 – tốc độ\n/ststatus – trạng thái · /stoff – tắt\n/st – tự động, ưu tiên localhost.run · /stlhr – bỏ qua Cloudflare · /stcf – ưu tiên Cloudflare nếu không bị giới hạn. Tiền tố /stream cũng dùng cho các lệnh trên. Link riêng hết hạn sau 10 phút.')
    w=once(w,'    def snapshot(self):',r'''    def stream_stop486(self):
        p=self.stream_proc
        if p is None:return True
        if p.poll() is None:
            p.terminate()
            try:p.wait(timeout=12)
            except subprocess.TimeoutExpired:
                self.send('Đang dọn stream; thử /stoff lại sau.');return False
        if self.stream_dir:shutil.rmtree(self.stream_dir,ignore_errors=True)
        self.stream_proc=None;self.stream_dir=None;self.stream_last=None
        return True
    def stream_control486(self,cmd):
        if cmd=='off':
            if self.stream_stop486():self.send('Đã tắt Live View.')
            return
        if cmd=='status':
            remaining=tunnel_cooldown491(self.root)
            d=read(self.stream_dir/'stream-state.json',{}) if self.stream_dir else {}
            self.send('Live View '+str(self.stream_height)+' · '+str(self.stream_fps)+' FPS: '+(d.get('message','Đang khởi động') if self.stream_proc and self.stream_proc.poll() is None else 'đã tắt')+('\nCloudflare nghỉ khoảng '+str((remaining+59)//60)+' phút; có thể dùng dịch vụ dự phòng.' if remaining else ''));return
        old=(self.stream_height,self.stream_fps,self.stream_provider493)
        if cmd=='lhr':self.stream_provider493='localhost.run'
        elif cmd=='cf':self.stream_provider493='cloudflare'
        elif cmd=='start':self.stream_provider493='auto'
        if cmd in ('480','720','1080'):self.stream_height=int(cmd)
        if cmd in ('fps15','fps30'):self.stream_fps=int(cmd[3:])
        if self.stream_proc and self.stream_proc.poll() is None and old==(self.stream_height,self.stream_fps,self.stream_provider493):
            d=read(self.stream_dir/'stream-state.json',{})
            self.send('Link xem riêng (tự hết hạn):\n'+d['url'] if d.get('url') else ('Đang có phiên xem. Dùng /stoff rồi /st để mở phiên mới.' if d.get('phase') in ('connecting','connected') else 'Đang khởi động Live View.'));return
        if not self.stream_stop486():return
        py=self.root/'stream-venv'/'bin'/'python'
        if not py.is_file():
            self.send('Mac chưa cài bộ stream. Cài ffmpeg, cloudflared và môi trường stream-venv theo lệnh cài đặt All Self, rồi thử /st.');return
        folder=pathlib.Path(tempfile.mkdtemp(prefix='live-',dir=self.root))
        try:
            self.stream_proc=subprocess.Popen([str(py),__file__,'stream486',str(folder),str(self.stream_height),str(self.stream_fps)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,env={**os.environ,'ALLSELF_STREAM_PROVIDER':self.stream_provider493})
            self.stream_dir=folder;self.stream_last=None
            self.send('Đang mở Live View '+str(self.stream_height)+' · '+str(self.stream_fps)+' FPS. Chỉ xem, không điều khiển Mac.')
        except OSError:
            shutil.rmtree(folder,ignore_errors=True);self.send('Không khởi động được bộ stream trên Mac.')
    def stream_tick486(self):
        if self.stream_proc is None:return
        d=read(self.stream_dir/'stream-state.json',{})
        phase=d.get('phase','starting')
        event=(phase,d.get('url'),d.get('message'))
        if event!=self.stream_last and phase in ('ready','connected','error','ended'):
            if phase=='ready':
                self.send('Live View qua '+d.get('provider','tunnel')+' · link riêng tối đa 10 phút. Bấm Xem màn hình:\n'+d['url'])
            elif phase=='retrying':self.send(d.get('message','Đang thử Cloudflare bằng HTTP/2.'))
            elif phase=='connecting':self.send('Đã nhận mã xem. Đang kết nối video WebRTC.')
            elif phase=='connected':self.send('Live View đã kết nối trực tiếp.')
            else:self.send(d.get('message','Live View đã dừng.'))
            self.stream_last=event
        if self.stream_proc.poll() is not None:
            if phase not in ('error','ended'):self.send('Live View đã thoát; kiểm tra quyền ghi màn hình và bộ cài stream.')
            self.stream_stop486()
    def snapshot(self):''')
    w=once(w,'    def tick(self):\n        if self.pending:', '    def tick(self):\n        self.stream_tick486()\n        if self.pending:')
    w=once(w,"        assert all(p['chat_id']==8 for m,p in events)\n    print(",r'''        calls=[];b.stream_control486=lambda cmd:calls.append(cmd)
        for suffix in ('','off','480','720','1080','fps15','fps30','status'):
            for prefix in ('/st','/stream'):b.handle(msg(8,prefix+suffix,n=11))
        b.handle(msg(7,'/st'));b.handle(msg(8,'/st','group'));b.handle(msg(8,'/st720p'))
        assert calls==[s or 'start' for s in ('','off','480','720','1080','fps15','fps30','status') for _ in range(2)]
        assert stream_command486('/st720p') is None
        assert authorized486('Bearer abc','abc') and not authorized486('Bearer bad','abc')
        key='a'*64
        url=watch_url489('https://test-view.trycloudflare.com',key)
        assert url=='https://test-view.trycloudflare.com/watch/'+key and '#' not in url
        assert watch_token489(url.rsplit('/',1)[-1],key)
        assert not watch_token489(None,key) and not watch_token489('b'*64,key)
        assert not authorized486('Bearer á','abc')
        assert 'location.pathname.match' in STREAM_PAGE486 and 'history.replaceState' not in STREAM_PAGE486
        assert tunnel_args490('cloudflared',12345,'http2')[-4:]==['--protocol','http2','--url','http://127.0.0.1:12345']
        assert '429' in tunnel_diagnosis490('HTTP 429')
        assert tunnel_rate_limited491('HTTP 429') and not tunnel_rate_limited491('HTTP 200')
        assert tunnel_cooldown_seconds491('HTTP 429')==600
        assert tunnel_cooldown_seconds491('Retry-After: 1200')==1200
        with tempfile.TemporaryDirectory() as cd:
            cr=pathlib.Path(cd)
            assert tunnel_cooldown491(cr,100)==0
            write(cr/'stream-cooldown.json',{'until':700})
            assert tunnel_cooldown491(cr,100)==600
            assert tunnel_cooldown491(cr,701)==0
            assert '10 phút' in tunnel_cooldown_message491(600)
        assert 'DNS' in tunnel_diagnosis490('lookup example: no such host')
        assert '7844' in tunnel_diagnosis490('dial tcp port 7844')
        assert 'rc=1' in tunnel_diagnosis490('secret token abc',1) and 'secret token' not in tunnel_diagnosis490('secret token abc',1)
        assert not tunnel_probe490('https://example.com','test')
        assert tunnel_plan492(600,None)==[('localhost.run','ssh')]
        assert tunnel_plan492(0,None,'localhost.run')==[('localhost.run','ssh')]
        assert stream_command486('/stlhr')=='lhr' and stream_command486('/streamcf')=='cf'
        assert 'Tunnel đã ngắt (1033)' in STREAM_PAGE486 and 'Error(await res.text())' not in STREAM_PAGE486
        assert tunnel_discover492('localhost.run','https://abc.app.lhr.life')=='https://abc.app.lhr.life'
        assert tunnel_discover492('localhost.run','{"type":"run.localhost.tunnel.registered","data":{"address":"abc.app.lhr.life"}}')=='https://abc.app.lhr.life'
        assert not tunnel_base492('https://abc.app.lhr.life.evil.example')
        assert 'HTTP 503' in lhr_diagnosis493('','https://abc.app.lhr.life','HTTP 503',None)
        assert 'chưa nhận' in lhr_diagnosis493('',None,'',None)
        import base64 as b64test495
        blob=b'test-key-not-production'
        pin='SHA256:'+b64test495.b64encode(hashlib.sha256(blob).digest()).decode().rstrip('=')
        line=b'127.0.0.1 ssh-ed25519 '+b64test495.b64encode(blob)
        assert not lhr_pinned_lines495(line)
        assert lhr_pinned_lines495(line,{'ssh-ed25519':pin})['ssh-ed25519'].startswith(b'localhost.run ssh-ed25519 ')
        with tempfile.TemporaryDirectory(prefix='All Self SSH ') as sshdir:
            known=pathlib.Path(sshdir)/'lhr-known-hosts'
            args=lhr_args495(known,12345,{'ssh-ed25519','ssh-rsa'})
            assert 'UserKnownHostsFile='+json.dumps(str(known),ensure_ascii=False) in args
            assert 'StrictHostKeyChecking=yes' in args and 'HostKeyAlias=localhost.run' in args
            assert 'HostKeyAlgorithms=ssh-ed25519,rsa-sha2-512,rsa-sha2-256' in args
            if sys.platform=='darwin' and pathlib.Path('/usr/bin/ssh').is_file():
                effective=subprocess.run([args[0],'-G']+args[1:],stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=10,check=True).stdout.decode()
                known_line=next(x for x in effective.splitlines() if x.startswith('userknownhostsfile '))
                assert known_line.split(' ',1)[1].strip('"')==str(known),known_line
        assert tunnel_plan492(0,'ngrok')[-1]==('ngrok','agent')
        assert tunnel_plan492(0,None)==[('localhost.run','ssh'),('cloudflare','auto'),('cloudflare','http2')]
        assert tunnel_plan492(0,None,'cloudflare')==[('cloudflare','auto'),('cloudflare','http2'),('localhost.run','ssh')]
        assert tunnel_plan492(600,None,'cloudflare')==[('localhost.run','ssh')]
        assert tunnel_discover492('localhost.run','tunneled with tls termination, https://abc.lhr.life')=='https://abc.lhr.life'
        assert tunnel_discover492('localhost.run','http://abc.lhr.life')=='https://abc.lhr.life'
        assert tunnel_discover492('localhost.run','https://abc.lhr.life.evil.example') is None
        assert tunnel_discover492('ngrok','url=https://abc.ngrok-free.app')=='https://abc.ngrok-free.app'
        assert watch_url489('https://abc.lhr.life',key).endswith('/watch/'+key)
        assert not tunnel_base492('https://abc.ngrok-free.app.evil.example')
        assert 'h264_videotoolbox' in ffmpeg_args486('ffmpeg','2',720,15)
        assert '2:none' in ffmpeg_args486('ffmpeg','2',720,15)
        assert all(p['chat_id']==8 for m,p in events)
    print(''')
    at=w.index("if __name__=='__main__':")
    w=w[:at]+r'''
# Private, bounded WebRTC helper, launched only from an authorized bot command.
import asyncio, contextlib, secrets, signal
STREAM_TTL486=600
QUALITY486={480:'900k',720:'1800k',1080:'3500k'}
TUNNEL486=re.compile(r'https://[a-z0-9-]+\.trycloudflare\.com\b')
SCREEN486=re.compile(r'\[(\d+)\]\s+Capture screen 0\s*$',re.M)
def stream_command486(text):
    m=re.fullmatch(r'/(?:stream|st)(off|480|720|1080|fps15|fps30|status|lhr|cf)?',text)
    return (m[1] or 'start') if m else None
def authorized486(value,token):
    return isinstance(value,str) and value.isascii() and hmac.compare_digest(value,'Bearer '+token)
def watch_url489(base,token):
    if not tunnel_base492(base) or not re.fullmatch(r'[a-f0-9]{64}',token):raise ValueError('invalid watch link')
    return base+'/watch/'+token
def watch_token489(value,token):
    return isinstance(value,str) and bool(re.fullmatch(r'[a-f0-9]{64}',value)) and hmac.compare_digest(value,token)
def binary486(name):
    for path in (shutil.which(name),'/opt/homebrew/bin/'+name,'/usr/local/bin/'+name):
        if path and os.path.isfile(path) and os.access(path,os.X_OK):return path
    raise RuntimeError('Thiếu '+name+' trên Mac.')
def stream_state486(folder,phase,message='',**kw):
    write(folder/'stream-state.json',dict(phase=phase,message=message,**kw))
def ffmpeg_args486(ffmpeg,index,height,fps):
    if height not in QUALITY486 or fps not in (15,30) or not str(index).isdigit():raise ValueError('invalid screen configuration')
    return [ffmpeg,'-hide_banner','-nostdin','-loglevel','error','-f','avfoundation','-framerate',str(fps),'-capture_cursor','1','-i',str(index)+':none','-an','-vf','scale=-2:'+str(height),'-pix_fmt','yuv420p','-c:v','h264_videotoolbox','-allow_sw','0','-realtime','1','-profile:v','baseline','-b:v',QUALITY486[height],'-g',str(fps),'-bf','0','-f','mpegts','-mpegts_flags','resend_headers','-flush_packets','1','pipe:1']
STREAM_PAGE486="""<!doctype html><html lang="vi"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>All Self Live</title><style>body{background:#14171a;color:#eee;font:16px system-ui;margin:16px}video{width:100%;max-height:80vh;background:#000}button{padding:12px;font:inherit}p{overflow-wrap:anywhere}</style><h2>All Self · Live View</h2><video id="v" playsinline muted autoplay controls></video><p id="s">Chỉ xem · không điều khiển Mac.</p><button id="b">Xem màn hình</button><script>
let token=(location.pathname.match(/^\/watch\/([a-f0-9]{64})\/?$/)||[])[1]||"",pc;
const status=document.getElementById("s"),button=document.getElementById("b"),video=document.getElementById("v");
button.onclick=async()=>{
 button.disabled=true;
 try {
  if(!/^[a-f0-9]{64}$/.test(token))throw Error("Link thiếu mã. Quay lại Telegram và mở nguyên đường dẫn /st.");
  pc=new RTCPeerConnection({iceServers:[{urls:"stun:stun.l.google.com:19302"}]});
  pc.addTransceiver("video",{direction:"recvonly"});
  pc.ontrack=e=>{video.srcObject=e.streams[0]||new MediaStream([e.track]);video.play().catch(()=>{});};
  pc.onconnectionstatechange=()=>{status.textContent="WebRTC: "+pc.connectionState+(pc.connectionState==="failed"?" · Thử Wi-Fi hoặc mạng khác; mạng này có thể cần TURN.":"");};
  status.textContent="Đang tạo kết nối trực tiếp...";
  await pc.setLocalDescription(await pc.createOffer());
  await new Promise((resolve,reject)=>{if(pc.iceGatheringState==="complete"){resolve();return;}const t=setTimeout(()=>reject(Error("ICE timeout")),15000);pc.addEventListener("icegatheringstatechange",()=>{if(pc.iceGatheringState==="complete"){clearTimeout(t);resolve();}});});
  const res=await fetch("/offer",{method:"POST",headers:{"Content-Type":"application/json","Authorization":"Bearer "+token,"ngrok-skip-browser-warning":"1"},body:JSON.stringify(pc.localDescription),signal:AbortSignal.timeout(45000)});
  if(!res.ok){
   const body=await res.text(),type=res.headers.get("content-type")||"";
   if(res.status===530||/Cloudflare Tunnel error|errorCode:\s*1033|>\s*1033\s*</i.test(body))throw Error("Tunnel đã ngắt (1033). Kiểm tra Telegram để mở link mới hoặc gửi /stlhr.");
   if(res.status===429)throw Error("Dịch vụ đang giới hạn yêu cầu. Kiểm tra Telegram.");
   if(type.includes("text/html"))throw Error("Tunnel không khả dụng (HTTP "+res.status+"). Kiểm tra Telegram.");
   throw Error(body.slice(0,240)||"HTTP "+res.status);
  }
  await pc.setRemoteDescription(await res.json());
  status.textContent="Đang kết nối video trực tiếp...";
 }catch(e){if(pc)pc.close();status.textContent=String(e);button.disabled=false;}
};
window.addEventListener("pagehide",()=>{if(pc)pc.close();});
</script></html>"""
def tunnel_log490(path):
    try:
        with open(path,'rb') as f:
            f.seek(max(0,os.fstat(f.fileno()).st_size-65536))
            return f.read(65536).decode(errors='replace')
    except OSError:return ''
def tunnel_rate_limited491(log):
    t=log.lower()
    return bool(re.search(r'(?<!\d)429(?!\d)',t) or 'too many requests' in t or 'rate limit' in t)
def tunnel_cooldown_seconds491(log):
    # A numeric Retry-After in seconds is respected when cloudflared exposes it.
    matches=re.findall(r'retry[- ]after["\x27]?\s*[:=]\s*["\x27]?(\d+)',log,re.I)
    return max([600]+[int(n) for n in matches if len(n)<=10])
def tunnel_cooldown491(root,now=None):
    now=time.time() if now is None else now
    d=read(root/'stream-cooldown.json',{})
    until=d.get('until',0)
    return max(0,int(until-now+0.999)) if type(until) in (int,float) and 0<until<1e12 else 0
def tunnel_cooldown_message491(seconds):
    return 'Cloudflare đang giới hạn yêu cầu (429). All Self tạm ngừng tạo tunnel Cloudflare; thời gian nghỉ khoảng '+str((seconds+59)//60)+' phút. Có thể dùng dịch vụ dự phòng hoặc /s, /r5.'
def tunnel_record_cooldown491(root,log):
    seconds=tunnel_cooldown_seconds491(log)
    write(root/'stream-cooldown.json',{'until':time.time()+seconds})
    return tunnel_cooldown_message491(seconds)
def tunnel_diagnosis490(log,rc=None):
    t=log.lower()
    if tunnel_rate_limited491(log):return 'Cloudflare giới hạn yêu cầu (429). Thử lại sau.'
    if 'no such host' in t or 'lookup ' in t or 'dns lookup' in t:return 'Mac không phân giải được DNS Cloudflare.'
    if 'x509:' in t or 'certificate signed by' in t:return 'Không xác minh được chứng chỉ TLS Cloudflare; kiểm tra đồng hồ hoặc proxy Mac.'
    if '7844' in t or 'quic handshake' in t or 'dial tcp' in t or 'connection refused' in t or 'i/o timeout' in t:return 'Không kết nối được Cloudflare (TCP/UDP 7844 hoặc mạng Mac).'
    if 'configuration file' in t and ('cannot' in t or 'failed' in t):return 'Cloudflared không đọc được cấu hình.'
    return 'Cloudflare Tunnel không sẵn sàng'+(' (rc='+str(rc)+')' if type(rc) is int else '')+'.'
def tunnel_args490(binary,port,protocol):
    if protocol not in ('auto','http2'):raise ValueError('invalid tunnel protocol')
    return [binary,'tunnel','--no-autoupdate','--protocol',protocol,'--url','http://127.0.0.1:'+str(port)]
# Restrict discovered links to the documented provider domains; never follow arbitrary log URLs.
LHR492=re.compile(r'https?://[a-z0-9-]+\.(?:app\.lhr\.life|lhr\.life|lhr\.rocks)\b',re.I)
NGROK492=re.compile(r'https://[a-z0-9-]+\.(?:ngrok-free\.app|ngrok-free\.dev|ngrok\.app|ngrok\.dev|ngrok\.io)\b',re.I)
LHR_FINGERPRINT492='SHA256:pG6qrBxubYfWa1Zadu/V0NUgjEDiBds/7e2xzte/QNM'
def tunnel_base492(base):
    return isinstance(base,str) and (TUNNEL486.fullmatch(base) or LHR492.fullmatch(base) and base.startswith('https://') or NGROK492.fullmatch(base))
def tunnel_discover492(provider,log):
    pattern={'cloudflare':TUNNEL486,'localhost.run':LHR492,'ngrok':NGROK492}[provider]
    # localhost.run JSON registration includes the allocated address, not just a banner URL.
    if provider=='localhost.run':
        for line in log.splitlines():
            try:
                event=json.loads(line)
                if event.get('type')=='run.localhost.tunnel.registered':
                    base='https://'+event['data']['address']
                    if LHR492.fullmatch(base):return base
            except (ValueError,KeyError,TypeError,AttributeError):pass
    for m in pattern.finditer(log):
        # Reject suffixes which extend the hostname beyond the provider's domain.
        if log[m.end():m.end()+1] in ('.','-',':','@'):continue
        base=m[0]
        if base.startswith('http://'):base='https://'+base[7:]
        if tunnel_base492(base):return base
    return None
LHR_KEYS495={'ssh-ed25519':LHR_FINGERPRINT492,'ssh-rsa':'SHA256:FV8IMJ4IYjYUTnd6on7PqbRjaZf4c1EhhEBgeUdE94I'}
def lhr_pinned_lines495(scan,pins=None):
    import base64
    pins=LHR_KEYS495 if pins is None else pins
    accepted={}
    for line in scan.splitlines():
        parts=line.split()
        if len(parts)!=3:continue
        try:
            kind=parts[1].decode('ascii')
            if kind not in pins:continue
            blob=base64.b64decode(parts[2],validate=True)
            fp='SHA256:'+base64.b64encode(hashlib.sha256(blob).digest()).decode('ascii').rstrip('=')
            if hmac.compare_digest(fp,pins[kind]):
                accepted[kind]=b'localhost.run '+parts[1]+b' '+parts[2]+b'\n'
        except (ValueError,UnicodeError):continue
    return accepted
def lhr_args495(known,port,kinds):
    algos=[]
    if 'ssh-ed25519' in kinds:algos.append('ssh-ed25519')
    if 'ssh-rsa' in kinds:algos.extend(('rsa-sha2-512','rsa-sha2-256'))
    if not algos:raise RuntimeError('Không có khóa SSH localhost.run đã xác minh.')
    # OpenSSH parses -o as configuration syntax even when subprocess passes one argv.
    # Quote Application Support paths and pin the hostname independently of its IP.
    known_option='UserKnownHostsFile='+json.dumps(str(known),ensure_ascii=False)
    return ['/usr/bin/ssh','-F','/dev/null','-T','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-o',known_option,'-o','GlobalKnownHostsFile=/dev/null','-o','HostKeyAlias=localhost.run','-o','CheckHostIP=no','-o','UpdateHostKeys=no','-o','HostKeyAlgorithms='+','.join(algos),'-o','IdentityAgent=none','-o','IdentitiesOnly=yes','-o','IdentityFile=none','-o','ClearAllForwardings=no','-o','ExitOnForwardFailure=yes','-o','ServerAliveInterval=15','-o','ServerAliveCountMax=2','-o','ConnectTimeout=10','-R','80:127.0.0.1:'+str(port),'nokey@localhost.run','--','--output','json']
def lhr_ssh492(folder,port):
    # Keys must match the independently published ED25519 or RSA fingerprint.
    scan=subprocess.run(['/usr/bin/ssh-keyscan','-T','5','-t','ed25519,rsa','localhost.run'],stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=15,check=False)
    accepted=lhr_pinned_lines495(scan.stdout)
    if not accepted:raise RuntimeError('Không nhận được khóa SSH ED25519/RSA khớp fingerprint chính thức localhost.run; từ chối kết nối.')
    known=folder/'lhr-known-hosts'
    known.write_bytes(b''.join(accepted.values()));known.chmod(0o600)
    return lhr_args495(known,port,accepted)
def ngrok_binary492():
    # Optional only: use a locally installed, already configured official agent.
    for candidate in (shutil.which('ngrok'),'/opt/homebrew/bin/ngrok','/usr/local/bin/ngrok'):
        if candidate and os.path.isfile(candidate) and os.access(candidate,os.X_OK):return candidate
    return None
def tunnel_plan492(cooldown,ngrok,preferred='auto'):
    local=[('localhost.run','ssh')]
    cloud=[] if cooldown or preferred=='localhost.run' else [('cloudflare','auto'),('cloudflare','http2')]
    optional=[('ngrok','agent')] if ngrok else []
    # 4.96: the real cloud E2E test decoded video through localhost.run;
    # Cloudflare returned 429. Prefer the verified route by default.
    return (cloud+local if preferred=='cloudflare' else local+cloud)+optional
def tunnel_probe_detail493(base,nonce):
    try:
        if not tunnel_base492(base):return False,'tên miền không hợp lệ'
        req=urllib.request.Request(base+'/health',headers={'User-Agent':'AllSelf-LiveView','Cache-Control':'no-cache','ngrok-skip-browser-warning':'1'})
        with urllib.request.urlopen(req,timeout=5) as response:
            if response.geturl()!=base+'/health':return False,'HTTPS chuyển hướng ngoài đường kiểm tra'
            if response.status==200 and response.read(256)==nonce.encode():return True,'OK'
            return False,'HTTPS trả nội dung không đúng'
    except urllib.error.HTTPError as e:
        return False,'HTTP '+str(e.code)
    except (OSError,ValueError) as e:
        reason=str(getattr(e,'reason','')).lower()
        if 'certificate' in reason:return False,'lỗi chứng chỉ TLS'
        if 'name or service' in reason or 'nodename' in reason:return False,'lỗi DNS'
        return False,'không kết nối được HTTPS'
def lhr_diagnosis493(log,base,probe,rc):
    t=log.lower()
    if 'permission denied' in t:return 'SSH từ chối đăng nhập'
    if 'host key verification failed' in t:return 'SSH không xác minh được máy chủ'
    if 'remote port forwarding failed' in t:return 'SSH từ chối mở cổng chuyển tiếp'
    if 'connection refused' in t or 'connection timed out' in t:return 'không kết nối được SSH'
    if not base:return 'chưa nhận tên miền'+(' (rc='+str(rc)+')' if type(rc) is int else '')
    return 'đã nhận tên miền nhưng '+(probe or 'chưa xác minh HTTPS')
def tunnel_probe490(base,nonce):
    try:
        return tunnel_probe_detail493(base,nonce)[0]
    except (OSError,ValueError):return False
async def stop_child486(p):
    if p is None or p.poll() is not None:return
    with contextlib.suppress(ProcessLookupError):p.terminate()
    try:await asyncio.to_thread(p.wait,3)
    except subprocess.TimeoutExpired:
        with contextlib.suppress(ProcessLookupError):p.kill()
        await asyncio.to_thread(p.wait)
async def stream_run486(folder,height,fps):
    from aiohttp import web
    from aiortc import RTCPeerConnection, RTCSessionDescription, RTCConfiguration, RTCIceServer, RTCRtpSender
    from aiortc.contrib.media import MediaPlayer
    ffmpeg=binary486('ffmpeg');cloudflared=binary486('cloudflared')
    parent=os.getppid();token=secrets.token_hex(32);deadline=time.monotonic()+STREAM_TTL486
    stop=asyncio.Event();loop=asyncio.get_running_loop()
    for sig in (signal.SIGTERM,signal.SIGINT):loop.add_signal_handler(sig,stop.set)
    pc=None;player=None;capture=None;tunnel=None;runner=None;logfile=None
    connected=False;offer_busy=False;ready_at=0;offer_at=0;reason='Live View đã dừng.'
    headers={'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff','X-Frame-Options':'DENY','Content-Security-Policy':"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; media-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'"}
    async def page(req):
        if stop.is_set() or time.monotonic()>=deadline:return web.Response(status=410,text='Live View đã hết hạn. Gửi /st trên Telegram.',headers=headers)
        if not watch_token489(req.match_info.get('key'),token):return web.Response(status=403,text='Thiếu hoặc sai mã xem. Mở nguyên đường dẫn mới từ Telegram bằng /st.',headers=headers)
        return web.Response(text=STREAM_PAGE486,content_type='text/html',headers=headers)
    health_nonce=secrets.token_hex(16)
    async def health(req):return web.Response(text=health_nonce,headers=headers)
    async def offer(req):
        nonlocal pc,player,capture,offer_busy,offer_at,connected,reason
        if not authorized486(req.headers.get('Authorization'),token):return web.Response(status=403,text='Link không hợp lệ.',headers=headers)
        if stop.is_set() or time.monotonic()>=deadline:return web.Response(status=410,text='Stream đã hết hạn.',headers=headers)
        if offer_busy or pc is not None:return web.Response(status=409,text='Đã có phiên xem. Dùng /stoff rồi /st để mở lại.',headers=headers)
        offer_busy=True;offer_at=time.monotonic()
        stream_state486(folder,'connecting','Đã nhận mã xem. Đang mở video và kết nối WebRTC.')
        try:
            data=await req.json()
            if data.get('type')!='offer' or not isinstance(data.get('sdp'),str):raise ValueError('SDP không hợp lệ.')
            # Never select a camera: only the explicitly named screen device.
            result=await asyncio.to_thread(subprocess.run,[ffmpeg,'-hide_banner','-f','avfoundation','-list_devices','true','-i',''],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=8)
            found=SCREEN486.search(result.stderr.decode(errors='replace'))
            if not found:raise RuntimeError('Không thấy Capture screen 0. Kiểm tra quyền ghi màn hình trên Mac.')
            capture=subprocess.Popen(ffmpeg_args486(ffmpeg,found[1],height,fps),stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,bufsize=0)
            try:
                player=await asyncio.wait_for(asyncio.to_thread(MediaPlayer,capture.stdout,format='mpegts',options={'probesize':'32768','analyzeduration':'1000000'},decode=False),15)
            except asyncio.TimeoutError:
                await stop_child486(capture);raise RuntimeError('Mac không xuất video màn hình; kiểm tra Screen Recording và VideoToolbox.')
            if not player.video:raise RuntimeError('Không đọc được video H.264.')
            pc=RTCPeerConnection(RTCConfiguration(iceServers=[RTCIceServer(urls='stun:stun.l.google.com:19302')]))
            @pc.on('connectionstatechange')
            async def on_state():
                nonlocal connected,reason
                if pc.connectionState=='connected':
                    connected=True;stream_state486(folder,'connected','Đã kết nối trực tiếp.')
                elif pc.connectionState in ('failed','closed'):
                    reason='Kết nối trực tiếp đã đóng hoặc thất bại. Thử mạng khác nếu cần.';stop.set()
            await pc.setRemoteDescription(RTCSessionDescription(sdp=data['sdp'],type='offer'))
            if len(pc.getTransceivers())!=1 or pc.getTransceivers()[0].kind!='video':raise ValueError('Chỉ hỗ trợ một luồng video.')
            pc.addTrack(player.video)
            for t in pc.getTransceivers():
                t.direction='sendonly'
                codecs=[c for c in RTCRtpSender.getCapabilities('video').codecs if c.mimeType.lower()=='video/h264']
                t.setCodecPreferences(codecs)
            await asyncio.wait_for(pc.setLocalDescription(await pc.createAnswer()),20)
            return web.json_response({'sdp':pc.localDescription.sdp,'type':pc.localDescription.type},headers=headers)
        except Exception as e:
            reason=str(e) if isinstance(e,RuntimeError) else 'Không tạo được kết nối WebRTC. Kiểm tra mạng hoặc quyền ghi màn hình.'
            stop.set()
            return web.Response(status=503,text=reason,headers=headers)
        finally:offer_busy=False
    try:
        app=web.Application(client_max_size=131072)
        app.router.add_get('/',page);app.router.add_get('/watch/{key}',page);app.router.add_get('/health',health);app.router.add_post('/offer',offer)
        runner=web.AppRunner(app,access_log=None,shutdown_timeout=2);await runner.setup()
        site=web.TCPSite(runner,'127.0.0.1',0);await site.start()
        port=runner.addresses[0][1]
        diagnostics=[]
        remaining=tunnel_cooldown491(folder.parent)
        ngrok=ngrok_binary492()
        if remaining:diagnostics.append('Cloudflare đang nghỉ '+str((remaining+59)//60)+' phút')
        preferred=os.environ.get('ALLSELF_STREAM_PROVIDER','auto')
        failed_providers=set()
        for attempt,(provider,protocol) in enumerate(tunnel_plan492(remaining,ngrok,preferred),1):
            if stop.is_set() or os.getppid()!=parent:break
            if provider in failed_providers or (provider=='cloudflare' and tunnel_cooldown491(folder.parent)):continue
            logpath=folder/('tunnel-'+str(attempt)+'.log');logfile=open(logpath,'wb')
            stream_state486(folder,'retrying' if attempt>1 or remaining else 'starting','Đang kết nối '+provider+' ('+protocol+').')
            env={k:v for k,v in os.environ.items() if not k.startswith(('TUNNEL_','CLOUDFLARED_'))}
            try:
                if provider=='cloudflare':args=tunnel_args490(cloudflared,port,protocol)
                elif provider=='localhost.run':args=await asyncio.to_thread(lhr_ssh492,folder,port)
                else:args=[ngrok,'http','http://127.0.0.1:'+str(port),'--log=stdout','--log-format=json','--inspect=false']
                if stop.is_set():break
                tunnel=subprocess.Popen(args,stdin=subprocess.DEVNULL,stdout=logfile,stderr=subprocess.STDOUT,env=env)
            except (OSError,RuntimeError,subprocess.SubprocessError) as e:
                diagnostics.append(provider+': '+(str(e) if provider=='localhost.run' and isinstance(e,RuntimeError) else 'không khởi động hoặc xác minh được.'))
                logfile.close();logfile=None;continue
            start=time.monotonic();base=None;next_probe=0;probe='';verified=0
            while not stop.is_set() and time.monotonic()-start<(60 if provider=='localhost.run' else 40) and os.getppid()==parent:
                if tunnel.poll() is not None:break
                log=tunnel_log490(logpath)
                if tunnel_rate_limited491(log):break
                found=tunnel_discover492(provider,log)
                if found:base=found
                if base and time.monotonic()>=next_probe:
                    next_probe=time.monotonic()+3
                    ok,probe=await asyncio.to_thread(tunnel_probe_detail493,base,health_nonce)
                    verified=verified+1 if ok else 0
                    if verified>=2 and tunnel.poll() is None and not stop.is_set():
                        ready_at=time.monotonic();stream_state486(folder,'ready','Đang chờ người xem ('+provider+').',url=watch_url489(base,token),provider=provider);break
                await asyncio.sleep(.5)
            if ready_at:
                misses=0;next_check=time.monotonic()+4
                while not stop.is_set() and os.getppid()==parent and time.monotonic()<deadline and not offer_at:
                    if tunnel.poll() is not None:break
                    if time.monotonic()-ready_at>=180:
                        reason='Không có người xem sau 180 giây.';stop.set();break
                    if time.monotonic()>=next_check:
                        ok,probe=await asyncio.to_thread(tunnel_probe_detail493,base,health_nonce)
                        if offer_at:break
                        misses=0 if ok else misses+1
                        next_check=time.monotonic()+4
                        if misses>=2:break
                    await asyncio.sleep(.5)
                if offer_at or stop.is_set() or os.getppid()!=parent or time.monotonic()>=deadline:break
                failed_providers.add(provider)
                diagnostics.append(provider+': link đã mở nhưng mất kết nối trước khi nhận video')
                stream_state486(folder,'retrying','Link '+provider+' đã ngắt; đang chuyển sang dịch vụ dự phòng. Mở link mới khi bot gửi.')
                ready_at=0
            log=tunnel_log490(logpath)
            if provider=='cloudflare':
                diagnostics.append(tunnel_diagnosis490(log,tunnel.poll()))
                if tunnel_rate_limited491(log):tunnel_record_cooldown491(folder.parent,log)
            elif provider=='localhost.run':diagnostics.append(provider+': '+lhr_diagnosis493(log,base,probe,tunnel.poll()))
            else:diagnostics.append(provider+': '+('giới hạn yêu cầu' if tunnel_rate_limited491(log) else 'không xác minh được HTTPS tunnel'))
            await stop_child486(tunnel);logfile.close();logfile=None;tunnel=None
            if not stop.is_set():await asyncio.sleep(1)
        if not ready_at:
            if stop.is_set() or os.getppid()!=parent:return
            raise RuntimeError('Không mở được Live View: '+' | '.join(diagnostics)+'; dùng /s hoặc /r5. Ngrok cần agent đã cấu hình.')
        while not stop.is_set():
            now=time.monotonic()
            if now>=deadline:reason='Live View hết hạn sau 10 phút.';break
            if os.getppid()!=parent:reason='All Self đã tắt.';break
            if tunnel is not None and tunnel.poll() is not None:
                log=tunnel_log490(logpath)
                reason=(tunnel_record_cooldown491(folder.parent,log) if tunnel_rate_limited491(log) else tunnel_diagnosis490(log,tunnel.poll())) if provider=='cloudflare' else provider+' đã ngắt.'
                if connected:
                    tunnel=None
                    stream_state486(folder,'connected','Video trực tiếp vẫn chạy; tunnel tín hiệu đã đóng.')
                else:
                    reason+=' Gửi /stlhr để mở phiên mới qua dịch vụ dự phòng.'
                    break
            if capture is not None and capture.poll() is not None:reason='Mất video màn hình Mac.';break
            if not connected and now-(offer_at or ready_at)>180:reason='Không có kết nối người xem sau 180 giây.';break
            await asyncio.sleep(.5)
    finally:
        stop.set()
        # End capture first so MediaPlayer's demux thread can unblock.
        await stop_child486(capture)
        if pc is not None:await pc.close()
        if player is not None and player.video is not None:player.video.stop()
        if runner is not None:await runner.cleanup()
        await stop_child486(tunnel)
        if logfile:logfile.close()
    stream_state486(folder,'ended',reason)
    if os.getppid()!=parent:shutil.rmtree(folder,ignore_errors=True)

def stream_main486(folder,height,fps):
    try:
        stream_state486(folder,'starting','Đang mở HTTPS tunnel.')
        asyncio.run(stream_run486(folder,height,fps))
    except Exception as e:
        message='Thiếu thư viện aiortc/aiohttp trong stream-venv.' if isinstance(e,ImportError) else (str(e) if isinstance(e,RuntimeError) else 'Không mở được Live View; kiểm tra quyền và kết nối Mac.')
        with contextlib.suppress(OSError):stream_state486(folder,'error',message)

'''+w[at:]
    w=once(w,"    elif len(sys.argv)==4 and sys.argv[1]=='run':","    elif len(sys.argv)==5 and sys.argv[1]=='stream486':stream_main486(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))\n    elif len(sys.argv)==4 and sys.argv[1]=='run':")
    return w
edit('telegram_bot.py',telegram486)


# 4.87: managed, user-local streaming runtime; no Homebrew or global pip.
def telegram487(w):
    a=w.index("        py=self.root/'stream-venv'/'bin'/'python'")
    b=w.index("        folder=pathlib.Path(tempfile.mkdtemp(prefix='live-',dir=self.root))",a)
    w=w[:a]+w[b:]
    w=once(w,"[str(py),__file__,'stream486',str(folder),str(self.stream_height),str(self.stream_fps)]","[sys.executable,__file__,'stream-auto487',str(folder),str(self.stream_height),str(self.stream_fps)]")
    w=once(w,"phase in ('ready','connected','error','ended'):","phase in ('installing','retrying','ready','connecting','connected','error','ended'):")
    w=once(w,"            if phase=='ready':","            if phase=='installing':self.send(d.get('message','Đang tự chuẩn bị bộ stream, không cần Homebrew.'))\n            elif phase=='ready':")
    a=w.index('def binary486(name):')
    b=w.index('def stream_state486(',a)
    w=w[:a]+r'''def binary486(name):
    if name=='ffmpeg':
        import imageio_ffmpeg
        folder=pathlib.Path(imageio_ffmpeg.__file__).resolve().parent/'binaries'
        candidates=[p for p in folder.glob('ffmpeg-macos-*') if p.is_file() and os.access(p,os.X_OK)]
        if len(candidates)!=1:raise RuntimeError('Không tìm thấy FFmpeg đóng gói cho macOS.')
        return str(candidates[0])
    if name=='cloudflared':
        p=pathlib.Path(sys.prefix).parent/'bin'/'cloudflared'
        if p.is_file() and os.access(p,os.X_OK):return str(p)
    raise RuntimeError('Bộ stream thiếu '+name+'; dùng /stoff rồi /st để tự sửa.')
'''+w[b:]
    at=w.index("if __name__=='__main__':")
    w=w[:at]+r'''
import platform, tarfile, fcntl
STREAM_RELEASE487='2026.12.0'
STREAM_RUNTIME487='stream-runtime487'
STREAM_PACKAGES487=('aiortc>=1.10,<2','aiohttp>=3.11,<4','imageio-ffmpeg==0.6.0')
def stream_run_command487(args,seconds,env=None):
    return subprocess.run([str(x) for x in args],stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=seconds,check=True,env=env).stdout.decode(errors='replace')
def stream_hash487(p):
    digest=hashlib.sha256()
    with open(p,'rb') as f:
        for chunk in iter(lambda:f.read(1024*1024),b''):digest.update(chunk)
    return digest.hexdigest()
def stream_cloud487(runtime):
    machine=platform.machine()
    arch={'arm64':'arm64','x86_64':'amd64'}.get(machine)
    if not arch:raise RuntimeError('Kiến trúc Mac không hỗ trợ stream.')
    name='cloudflared-darwin-'+arch+'.tgz'
    # Pinned official release asset digests from GitHub release metadata.
    url='https://github.com/cloudflare/cloudflared/releases/download/'+STREAM_RELEASE487+'/'+name
    expected={
        'arm64':'sha256:898c3fbb9660b56c1badc03e9cb978e9c503c206dc9ce611126da681de726d60',
        'amd64':'sha256:09d1bf18ac1659e14d008e4111be2e312b0227173ace39f96219c8e1fa3bf5a7',
    }[arch]
    bindir=runtime/'bin';bindir.mkdir(mode=0o700,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='cloudflared-',dir=runtime) as td:
        archive=pathlib.Path(td)/'cloudflared.tgz'
        request=urllib.request.Request(url,headers={'User-Agent':'AllSelf-Web-Stream'})
        try:resp=urllib.request.urlopen(request,timeout=30)
        except urllib.error.HTTPError as e:raise RuntimeError('Tải cloudflared thất bại: HTTP '+str(e.code)+'. Thử /st lại khi mạng ổn định.') from None
        with resp,open(archive,'wb') as dst:
            total=0;deadline=time.monotonic()+150
            while True:
                if time.monotonic()>deadline:raise RuntimeError('Tải cloudflared quá thời gian.')
                chunk=resp.read(1024*1024)
                if not chunk:break
                total+=len(chunk)
                if total>80*1024*1024:raise RuntimeError('Gói cloudflared vượt giới hạn.')
                dst.write(chunk)
        if not hmac.compare_digest(stream_hash487(archive),expected[7:]):raise RuntimeError('Checksum cloudflared không khớp; không cài.')
        candidate=pathlib.Path(td)/'cloudflared'
        with tarfile.open(archive,'r:gz') as tar:
            entries=[m for m in tar.getmembers() if m.isfile() and pathlib.PurePosixPath(m.name).name=='cloudflared']
            if len(entries)!=1 or not 0<entries[0].size<160*1024*1024:raise RuntimeError('Gói cloudflared không hợp lệ.')
            with tar.extractfile(entries[0]) as source,open(candidate,'wb') as dest:shutil.copyfileobj(source,dest)
        candidate.chmod(0o700)
        if STREAM_RELEASE487 not in stream_run_command487([candidate,'--version'],15):raise RuntimeError('Không xác minh được phiên bản cloudflared.')
        os.replace(candidate,bindir/'cloudflared')
    return stream_hash487(bindir/'cloudflared')
def stream_verify487(runtime,py):
    check="import aiortc,aiohttp,imageio_ffmpeg,pathlib,os; p=pathlib.Path(imageio_ffmpeg.__file__).resolve().parent/'binaries'; xs=[x for x in p.glob('ffmpeg-macos-*') if x.is_file() and os.access(x,os.X_OK)]; assert len(xs)==1; print(xs[0])"
    ff=stream_run_command487([py,'-I','-c',check],25).strip()
    if 'avfoundation' not in stream_run_command487([ff,'-hide_banner','-devices'],15):raise RuntimeError('FFmpeg đóng gói thiếu AVFoundation.')
    if 'h264_videotoolbox' not in stream_run_command487([ff,'-hide_banner','-encoders'],15):raise RuntimeError('FFmpeg đóng gói thiếu VideoToolbox.')
    return ff
def stream_prepare487(root,progress):
    if sys.platform!='darwin':raise RuntimeError('Bộ stream chỉ chạy trên macOS.')
    root.mkdir(mode=0o700,parents=True,exist_ok=True)
    runtime=root/STREAM_RUNTIME487
    if root.is_symlink() or runtime.is_symlink():raise RuntimeError('Thư mục bộ stream không hợp lệ.')
    runtime.mkdir(mode=0o700,exist_ok=True)
    with open(runtime/'setup.lock','a') as lock:
        try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:raise RuntimeError('All Self đang chuẩn bị bộ stream ở tiến trình khác; thử lại sau.')
        py=runtime/'venv'/'bin'/'python'
        marker=runtime/'ready.json';cached=read(marker,{})
        cloud=runtime/'bin'/'cloudflared'
        if py.is_file() and cloud.is_file() and not cloud.is_symlink() and cached.get('release')==STREAM_RELEASE487:
            try:
                if hmac.compare_digest(stream_hash487(cloud),cached.get('cloud_sha','')):
                    stream_verify487(runtime,py)
                    return py
            except (OSError,ValueError,subprocess.SubprocessError,RuntimeError):pass
        marker.unlink(missing_ok=True)
        progress('Đang tự chuẩn bị FFmpeg và WebRTC trong All Self; không cần Homebrew.')
        if not py.is_file():stream_run_command487([sys.executable,'-m','venv',str(runtime/'venv')],120)
        env={k:v for k,v in os.environ.items() if not k.startswith(('PIP_','PYTHONPATH','PYTHONHOME','IMAGEIO_FFMPEG_EXE'))}
        try:
            stream_run_command487([py,'-m','pip','--isolated','--disable-pip-version-check','install','--only-binary=:all:','--index-url','https://pypi.org/simple','--timeout','20','--retries','2',*STREAM_PACKAGES487],420,env)
        except subprocess.SubprocessError:
            raise RuntimeError('Không tải được wheel WebRTC/FFmpeg phù hợp với Python trên Mac. Kiểm tra Internet rồi dùng /st lại.') from None
        stream_verify487(runtime,py)
        progress('Đang tải cloudflared chính thức và xác minh SHA-256.')
        sha=stream_cloud487(runtime)
        write(marker,{'release':STREAM_RELEASE487,'cloud_sha':sha})
        return py
def stream_setup_cli487(root):
    try:
        stream_prepare487(root,lambda m:print(m,flush=True))
        print('ALLSELF_STREAM_SETUP_487_OK',flush=True)
    except Exception as e:
        print('ALLSELF_STREAM_SETUP_487_FAILED: '+(str(e) if isinstance(e,RuntimeError) else type(e).__name__),flush=True)
        sys.exit(1)
def stream_auto487(folder,height,fps):
    parent=os.getppid()
    def cancel(sig,frame):raise SystemExit(0)
    signal.signal(signal.SIGTERM,cancel);signal.signal(signal.SIGINT,cancel)
    alive=threading.Event()
    def watch():
        while not alive.wait(1):
            if os.getppid()!=parent:os.kill(os.getpid(),signal.SIGTERM);return
    threading.Thread(target=watch,daemon=True).start()
    try:
        py=stream_prepare487(folder.parent,lambda m:stream_state486(folder,'installing',m))
        if os.getppid()!=parent:return
        alive.set()
        os.execv(str(py),[str(py),__file__,'stream486',str(folder),str(height),str(fps)])
    except Exception as e:
        stream_state486(folder,'error',str(e) if isinstance(e,RuntimeError) else 'Không chuẩn bị được bộ stream: '+type(e).__name__+'. Thử /st lại.')
    finally:alive.set()
'''+w[at:]
    w=once(w,"    elif len(sys.argv)==5 and sys.argv[1]=='stream486':","    elif len(sys.argv)==3 and sys.argv[1]=='stream-setup487':stream_setup_cli487(pathlib.Path(sys.argv[2]))\n    elif len(sys.argv)==5 and sys.argv[1]=='stream-auto487':stream_auto487(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))\n    elif len(sys.argv)==5 and sys.argv[1]=='stream486':")
    w=once(w,"        assert stream_command486('/st720p') is None","        assert stream_command486('/st720p') is None\n        assert STREAM_PACKAGES487[-1]=='imageio-ffmpeg==0.6.0'\n        assert STREAM_RUNTIME487=='stream-runtime487'")
    return w
edit('telegram_bot.py',telegram487)

# Explicit installation smoke mode for CI; normal installer prepares once and
# continues with normal app setup if the network is unavailable.
s=once(s,'"$PY" "$STAGE/telegram_bot.py" selftest',r''' "$PY" "$STAGE/telegram_bot.py" selftest
if [ "${1:-}" = --stream-selftest ]; then
  "$PY" "$STAGE/telegram_bot.py" stream-setup487 "$STAGE/stream-smoke"
  "$STAGE/stream-smoke/stream-runtime487/venv/bin/python" "$STAGE/telegram_bot.py" rtmp-codec-smoke501
  exit 0
fi'''.lstrip())
s=once(s,'LOG="$ROOT/install.log";: > "$LOG"',r'''LOG="$ROOT/install.log";: > "$LOG"
echo 'All Self · chuẩn bị Live View (không cần Homebrew)'
if ! "$PY" "$STAGE/telegram_bot.py" stream-setup487 "$ROOT/telegram"; then
  echo 'Chưa chuẩn bị được Live View; app vẫn cài bình thường, /st sẽ tự thử lại.'
fi''')


# 4.97: Telegram RTMPS publishing, independent of WebRTC and public tunnels.
def telegram497(w):
    w=once(w,'self.stream_provider493="auto"','self.stream_provider493="auto";self.rtmp_proc497=None;self.rtmp_dir497=None;self.rtmp_last497=None;self.rtmp_height497=720;self.rtmp_fps497=15')
    w=once(w,"        stream=stream_command486(text)","        rtmp=rtmp_command497(text)\n        if rtmp is not None:self.rtmp_control497(rtmp);return\n        stream=stream_command486(text)")
    w=once(w,r'Link riêng hết hạn sau 10 phút.',r'Link riêng hết hạn sau 10 phút.\n/rtmp – phát màn hình vào kênh Telegram đã cấu hình trên Mac\n/rtmp480 · /rtmp720 · /rtmp1080 · /rtmpfps15 · /rtmpfps30 · /rtmpstatus · /rtmpoff')
    w=once(w,'    def stream_control486(self,cmd):','    def stream_control486(self,cmd):\n        if cmd not in ("off","status") and self.rtmp_proc497 and self.rtmp_proc497.poll() is None:self.send("RTMP đang phát. Dùng /rtmpoff trước khi mở /st.");return')
    w=once(w,'    def snapshot(self):',r'''    def rtmp_stop497(self):
        p=self.rtmp_proc497
        if p is not None and p.poll() is None:
            p.terminate()
            try:p.wait(timeout=10)
            except subprocess.TimeoutExpired:return False
        if self.rtmp_dir497:shutil.rmtree(self.rtmp_dir497,ignore_errors=True)
        self.rtmp_proc497=None;self.rtmp_dir497=None;self.rtmp_last497=None
        return True
    def rtmp_watch507(self,message):
        url=rtmp_watch_url507(read(self.root/'rtmp.json',{}))
        if not url:
            self.send(message+'\nĐể có nút mở kênh: trên Mac vào Cấu hình RTMP, dán liên kết một bài đăng trong kênh riêng ASO.');return
        markup={'inline_keyboard':[[{'text':'▶ Mở kênh xem LIVE','url':url}],[{'text':'Thông tin','callback_data':'as502:rtmpstatus'},{'text':'Dừng phát','callback_data':'as502:rtmpoff'}]]}
        self.call('sendMessage',{'chat_id':self.owner,'text':message+'\nBấm nút rồi bấm thanh LIVE của kênh.','reply_markup':markup,'link_preview_options':{'is_disabled':True}})
    def rtmp_control497(self,cmd):
        if cmd=='view':
            self.rtmp_watch507('All Self · Mở kênh RTMP');return
        if cmd=='diag':
            d=read(self.root/'rtmp-last-diagnostic.json',{})
            self.send('RTMP · lỗi gần nhất: '+d.get('message','Chưa có lỗi đã ghi.')+('\n'+time.strftime('%H:%M:%S',time.localtime(d['epoch'])) if 'epoch' in d else ''));return
        if cmd=='off':
            self.send('Đã dừng phát RTMP.' if self.rtmp_stop497() else 'Đang dừng RTMP; thử lại /rtmpoff.');return
        if cmd=='status':
            d=read(self.rtmp_dir497/'rtmp-state.json',{}) if self.rtmp_dir497 else {}
            self.send('RTMP '+str(self.rtmp_height497)+' · '+str(self.rtmp_fps497)+' FPS: '+(d.get('message','Đang chuẩn bị') if self.rtmp_proc497 and self.rtmp_proc497.poll() is None else 'đã tắt'));return
        if self.stream_proc and self.stream_proc.poll() is None:self.send('WebRTC đang chạy. Dùng /stoff trước khi mở /rtmp.');return
        try:rtmp_destination497(read(self.root/'rtmp.json',{}))
        except ValueError:self.send('Chưa cấu hình RTMP hợp lệ. Trên Mac bấm Cấu hình RTMP trong All Self; nhập Server URL và Stream Key của kênh Telegram riêng. Không gửi key vào bot.');return
        old=(self.rtmp_height497,self.rtmp_fps497)
        if cmd in ('480','720','1080'):self.rtmp_height497=int(cmd)
        elif cmd in ('fps15','fps30'):self.rtmp_fps497=int(cmd[3:])
        if cmd not in ('test','start','hw','sw') and self.rtmp_proc497 and self.rtmp_proc497.poll() is None and old==(self.rtmp_height497,self.rtmp_fps497):
            self.send('RTMP đang hoạt động. Dùng /rtmpstatus để xem trạng thái.');return
        if not self.rtmp_stop497():self.send('RTMP cũ đang dừng; thử lại sau.');return
        folder=pathlib.Path(tempfile.mkdtemp(prefix='rtmp-',dir=self.root))
        try:
            self.rtmp_proc497=subprocess.Popen([sys.executable,__file__,'rtmp497',str(folder),str(self.rtmp_height497),str(self.rtmp_fps497)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,env={**os.environ,'ALLSELF_RTMP_TEST500':'1' if cmd=='test' else '0','ALLSELF_RTMP_ENCODER501':'h264_videotoolbox' if cmd=='hw' else 'libx264'})
            self.rtmp_dir497=folder
            if getattr(self,'live_thread498',None) and self.live_thread498.is_alive():self.send('Tạm ngừng Live ảnh trong khi RTMP chạy để giảm tải Mac; tự tiếp tục khi RTMP dừng nếu phiên ảnh chưa hết hạn.')
            self.send('Đang phát thử bảng màu chuyển động 60 giây qua Python TLS, không thu màn hình. Mở kênh Telegram để kiểm tra.' if cmd=='test' else 'Đang chuẩn bị phát RTMP qua Python TLS '+str(self.rtmp_height497)+' · '+str(self.rtmp_fps497)+' FPS. Mở livestream trong kênh Telegram đã cấu hình. Chỉ phát màn hình, không thu micro.')
        except OSError:
            shutil.rmtree(folder,ignore_errors=True);self.send('Không khởi động được RTMP.')
    def rtmp_tick497(self):
        if not self.rtmp_proc497:return
        d=read(self.rtmp_dir497/'rtmp-state.json',{})
        event=(d.get('phase'),d.get('message'))
        if event!=self.rtmp_last497 and event[0] in ('installing','publishing','retrying','error','ended'):
            if event[0]=='publishing':self.rtmp_watch507(event[1])
            else:self.send(event[1])
            self.rtmp_last497=event
        if self.rtmp_proc497.poll() is not None:
            if event[0] not in ('error','ended'):self.send('RTMP đã thoát. Kiểm tra quyền ghi màn hình, mạng hoặc phiên livestream Telegram.')
            self.rtmp_stop497()
    def snapshot(self):''')
    w=once(w,'        self.stream_tick486()\n        if self.pending:','        self.stream_tick486()\n        self.rtmp_tick497()\n        if self.pending:')
    at=w.index("if __name__=='__main__':")
    w=w[:at]+r'''
# RTMPS destination restricted to Telegram. Never accept keys from bot messages.
from urllib.parse import urlsplit
def rtmp_command497(text):
    m=re.fullmatch(r'/rtmp(off|status|480|720|1080|fps15|fps30|test|hw|sw|diag|view)?',text)
    return (m[1] or 'start') if m else None
def rtmp_watch_url507(cfg):
    # Existing members only: no public channel or invitation URLs.
    if not isinstance(cfg,dict):return None
    url=cfg.get('watch','')
    if not isinstance(url,str):return None
    url=url.strip()
    return url if re.fullmatch(r'https://t\.me/c/[1-9][0-9]{0,19}/[1-9][0-9]{0,19}',url) else None
def rtmp_destination497(cfg):
    try:
        if not isinstance(cfg,dict):raise ValueError()
        server=cfg['server'];key=cfg['key']
        if not isinstance(server,str) or not isinstance(key,str):raise ValueError()
        u=urlsplit(server.strip())
        if u.scheme!='rtmps' or not re.fullmatch(r'[a-z0-9-]+\.rtmp\.t\.me',u.hostname or '') or u.username or u.password or u.port not in (None,443) or u.query or u.fragment or u.path.rstrip('/')!='/s':raise ValueError()
        if not re.fullmatch(r'[A-Za-z0-9:_-]{8,256}',key.strip()):raise ValueError()
        return server.strip().rstrip('/')+'/'+key.strip()
    except (KeyError,TypeError,ValueError):raise ValueError('RTMPS Telegram hoặc Stream Key không hợp lệ.') from None
def rtmp_args497(ffmpeg,index,height,fps,destination,test=False,encoder='libx264'):
    if height not in QUALITY486 or fps not in (15,30) or not str(index).isdigit():raise ValueError('invalid screen configuration')
    # Normalized zero-based video/audio timestamps and fixed frame cadence.
    # Use 16:9 output with square pixels, padded rather than distorted.
    width={480:854,720:1280,1080:1920}[height]
    video=['-re','-f','lavfi','-i','testsrc2=size='+str(width)+'x'+str(height)+':rate='+str(fps)] if test else ['-f','avfoundation','-framerate',str(fps),'-capture_cursor','1','-i',str(index)+':none']
    vf='setpts=PTS-STARTPTS,fps='+str(fps)+',scale='+str(width)+':'+str(height)+':force_original_aspect_ratio=decrease:force_divisible_by=2,pad='+str(width)+':'+str(height)+':(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv420p'
    if encoder=='libx264':encoding=['-c:v','libx264','-preset','ultrafast','-tune','zerolatency','-threads','2']
    elif encoder=='h264_videotoolbox':encoding=['-c:v','h264_videotoolbox','-allow_sw','0','-realtime','1']
    else:raise ValueError('invalid RTMP encoder')
    return [ffmpeg,'-hide_banner','-nostdin','-loglevel','error','-progress','pipe:1']+video+['-re','-f','lavfi','-i','anullsrc=r=44100:cl=stereo','-map','0:v:0','-map','1:a:0','-vf',vf,'-af','asetpts=N/SR/TB','-fps_mode','cfr','-pix_fmt','yuv420p']+encoding+['-profile:v','main','-b:v',QUALITY486[height],'-maxrate',QUALITY486[height],'-bufsize','4000k','-g',str(fps*2),'-force_key_frames','expr:gte(t,n_forced*2)','-bf','0','-c:a','aac','-b:a','96k','-ar','44100','-avoid_negative_ts','make_zero','-flush_packets','1','-f','flv','-flvflags','no_duration_filesize','-rw_timeout','15000000','-tls_verify','1',destination]
def rtmp_codec_smoke501():
    # Exercise the same muxer, filters, GOP and software encoder used in production.
    ff=binary486('ffmpeg')
    with tempfile.TemporaryDirectory(prefix='allself-rtmp-codec-') as td:
        out=str(pathlib.Path(td)/'sample.flv')
        args=rtmp_args497(ff,'0',720,15,out,True)
        for flag in ('-rw_timeout','-tls_verify'):
            i=args.index(flag);del args[i:i+2]
        args[-1:]=['-t','5','-y',out]
        encoded=subprocess.run(args,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=40,check=True)
        assert pathlib.Path(out).stat().st_size>10000
        decoded=subprocess.run([ff,'-hide_banner','-nostdin','-loglevel','error','-xerror','-i',out,'-map','0:v:0','-f','framemd5','-'],stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=20,check=True)
        frames=[line for line in decoded.stdout.decode().splitlines() if line and not line.startswith('#')]
        assert len(frames)>=70 and len({line.split(',')[-1].strip() for line in frames})>10
        print('RTMP_SOFTWARE_FLV_DECODE_PASS frames='+str(len(frames)),flush=True)
    rtmp_loopback503(ff)
    rtmp_tls_smoke504(ff)
def rtmp_loopback503(ff):
    import socket
    # Local receiver, real RTMP handshake, publish, demux and decoded frames.
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0));port=sock.getsockname()[1]
    url='rtmp://127.0.0.1:'+str(port)+'/live/sample'
    with tempfile.TemporaryDirectory(prefix='allself-rtmp-loopback-') as td:
        root=pathlib.Path(td)
        with open(root/'frames','wb') as frames,open(root/'receiver-errors','wb') as errors:
            receiver=subprocess.Popen([ff,'-hide_banner','-nostdin','-loglevel','error','-listen','1','-i',url,'-map','0:v:0','-f','framemd5','-'],stdin=subprocess.DEVNULL,stdout=frames,stderr=errors)
            try:
                time.sleep(1)
                args=rtmp_args497(ff,'0',720,15,url,True)
                i=args.index('-tls_verify');del args[i:i+2]
                args[-1:]=['-t','5',url]
                subprocess.run(args,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=40,check=True)
                receiver.wait(timeout=20)
            finally:rtmp_end_child499(receiver)
        rows=[line for line in (root/'frames').read_text().splitlines() if line and not line.startswith('#')]
        assert len(rows)>=70 and len({line.split(',')[-1].strip() for line in rows})>10
        print('RTMP_LOOPBACK_DECODE_PASS frames='+str(len(rows))+' receiver_rc='+str(receiver.returncode),flush=True)

class RTMPTLSRelay504:
    # One local FFmpeg connection; Python SSL verifies the remote host and CA.
    # No public listener, no unencrypted external traffic, no key logging.
    def __init__(self,host,port=443,ctx=None):
        import ssl
        self.host=host;self.port=port;self.ctx=ctx or ssl.create_default_context()
        self.ready=threading.Event();self.closed=threading.Event();self.loop=None;self.task=None;self.local_port=0
        self.error='';self.sent=0;self.received=0;self.connected=False;self.used=False
        self.thread=threading.Thread(target=self.run,daemon=True,name='allself-rtmp-tls')
    def run(self):
        try:asyncio.run(self.serve())
        except Exception:self.error=self.error or 'TLS relay initialization failed'
        finally:self.ready.set();self.closed.set()
    async def serve(self):
        self.loop=asyncio.get_running_loop();self.task=asyncio.current_task()
        async def client(reader,writer):
            if self.used:
                writer.close();return
            self.used=True;remote=None;pumps=[]
            try:
                rr,remote=await asyncio.wait_for(asyncio.open_connection(self.host,self.port,ssl=self.ctx,server_hostname=self.host,ssl_handshake_timeout=12),15)
                self.connected=True
                async def pump(src,dst,outbound):
                    while True:
                        data=await src.read(65536)
                        if not data:
                            if not outbound:self.error='Remote TLS EOF'
                            return
                        dst.write(data);await asyncio.wait_for(dst.drain(),20)
                        if outbound:self.sent+=len(data)
                        else:self.received+=len(data)
                pumps=[asyncio.create_task(pump(reader,remote,True)),asyncio.create_task(pump(rr,writer,False))]
                done,_=await asyncio.wait(pumps,return_when=asyncio.FIRST_COMPLETED)
                for t in done:t.result()
            except Exception as e:
                import ssl
                if isinstance(e,ssl.SSLCertVerificationError):self.error='TLS certificate verification failed'
                elif isinstance(e,ssl.SSLError):self.error='TLS protocol error'
                elif isinstance(e,asyncio.TimeoutError):self.error='TLS connection timed out'
                elif isinstance(e,OSError):self.error='TLS socket error'
                else:self.error='TLS relay error'
            finally:
                for t in pumps:t.cancel()
                if pumps:await asyncio.gather(*pumps,return_exceptions=True)
                if remote:remote.close()
                writer.close()
        server=await asyncio.start_server(client,'127.0.0.1',0)
        self.local_port=server.sockets[0].getsockname()[1];self.ready.set()
        try:await server.serve_forever()
        except asyncio.CancelledError:pass
        finally:server.close();await server.wait_closed()
    def start(self):
        self.thread.start()
        if not self.ready.wait(5) or not self.local_port:
            self.close();raise RuntimeError('Không mở được cầu TLS nội bộ.')
        return self
    def close(self):
        if self.loop and self.task:
            with contextlib.suppress(RuntimeError):self.loop.call_soon_threadsafe(self.task.cancel)
        self.thread.join(timeout=5)
def rtmp_relay_args504(args,destination,port):
    u=urlsplit(destination)
    # Preserve the actual Telegram application and tcUrl, not the loopback host.
    assert u.scheme=='rtmps' and u.hostname
    result=list(args);i=result.index('-tls_verify');del result[i:i+2]
    result[-1:]=['-rtmp_app','s','-rtmp_tcurl','rtmps://'+u.netloc+'/s','rtmp://127.0.0.1:'+str(port)+u.path]
    return result
def rtmp_tls_smoke504(ff):
    import ssl,socket
    # TLS endpoint with a test certificate trusted only within this test.
    with tempfile.TemporaryDirectory(prefix='allself-tls-') as td:
        root=pathlib.Path(td);cert=root/'cert.pem';key=root/'key.pem';conf=root/'cert.cnf'
        conf.write_text('[req]\nprompt=no\ndistinguished_name=dn\nx509_extensions=ext\n[dn]\nCN=localhost\n[ext]\nsubjectAltName=DNS:localhost\nbasicConstraints=critical,CA:TRUE\n')
        subprocess.run(['/usr/bin/openssl','req','-x509','-newkey','rsa:2048','-nodes','-days','1','-keyout',str(key),'-out',str(cert),'-config',str(conf)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=20,check=True)
        serverctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER);serverctx.load_cert_chain(cert,key)
        clientctx=ssl.create_default_context(cafile=str(cert))
        ready=threading.Event();data={};received=bytearray()
        def endpoint():
            try:
                with socket.socket() as server:
                    server.bind(('127.0.0.1',0));server.listen(1);server.settimeout(12);data['port']=server.getsockname()[1];ready.set()
                    conn,_=server.accept()
                    with serverctx.wrap_socket(conn,server_side=True) as tls:
                        tls.settimeout(8)
                        while len(received)<8:
                            b=tls.recv(8-len(received))
                            if not b:break
                            received.extend(b)
                        tls.sendall(b'ACK')
            except Exception:data['error']=True
            finally:ready.set()
        thread=threading.Thread(target=endpoint,daemon=True);thread.start()
        assert ready.wait(5) and 'port' in data
        relay=RTMPTLSRelay504('localhost',data['port'],clientctx).start()
        try:
            with socket.create_connection(('127.0.0.1',relay.local_port),timeout=8) as conn:
                conn.sendall(b'RTMPTEST')
                assert conn.recv(3)==b'ACK'
            thread.join(12)
            assert received==b'RTMPTEST' and relay.connected and not data.get('error')
        finally:relay.close()
        assert relay.closed.is_set()
        print('RTMP_VERIFIED_TLS_RELAY_PASS',flush=True)
def rtmp_state497(folder,phase,message):
    write(folder/'rtmp-state.json',{'phase':phase,'message':message})
def rtmp_ffmpeg497(root,folder,stopping):
    # Reuse bundled stream FFmpeg or install just the wheel; never need a tunnel.
    check="import imageio_ffmpeg,pathlib,os; p=pathlib.Path(imageio_ffmpeg.__file__).resolve().parent/'binaries'; xs=[x for x in p.glob('ffmpeg-macos-*') if x.is_file() and os.access(x,os.X_OK)]; assert len(xs)==1; print(xs[0])"
    def run(args,seconds):
        p=subprocess.Popen([str(x) for x in args],stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        deadline=time.monotonic()+seconds
        try:
            while True:
                if stopping() or time.monotonic()>=deadline:raise RuntimeError('RTMP đã dừng hoặc chuẩn bị quá thời gian.')
                try:
                    out,_=p.communicate(timeout=.5)
                    if p.returncode:raise RuntimeError('Không chuẩn bị được FFmpeg cho RTMP.')
                    return out.decode(errors='replace')
                except subprocess.TimeoutExpired:pass
        finally:
            if p.poll() is None:
                p.terminate()
                try:p.wait(timeout=3)
                except subprocess.TimeoutExpired:p.kill();p.wait()
    runtime=root/'rtmp-runtime497'
    for py in (root/'stream-runtime487'/'venv'/'bin'/'python',runtime/'venv'/'bin'/'python'):
        if py.is_file():
            try:
                ff=run([py,'-I','-c',check],20).strip()
                if 'rtmps' in run([ff,'-hide_banner','-protocols'],15):return ff
            except RuntimeError:
                if stopping():raise
    rtmp_state497(folder,'installing','Đang tự cài FFmpeg cho RTMP; không cần Homebrew.')
    runtime.mkdir(mode=0o700,exist_ok=True)
    py=runtime/'venv'/'bin'/'python'
    if not py.is_file():run([sys.executable,'-m','venv',str(runtime/'venv')],120)
    run([py,'-m','pip','--isolated','--disable-pip-version-check','install','--only-binary=:all:','--index-url','https://pypi.org/simple','--timeout','20','--retries','2','imageio-ffmpeg==0.6.0'],240)
    ff=run([py,'-I','-c',check],20).strip()
    if 'rtmps' not in run([ff,'-hide_banner','-protocols'],15):raise RuntimeError('FFmpeg không hỗ trợ RTMPS.')
    return ff
def rtmp_diagnose499(log,rc):
    # Only return fixed messages; raw FFmpeg errors can contain the stream key.
    t=log.lower()
    if any(x in t for x in ('certificate verify failed','certificate verification failed','certificate has expired','unable to get local issuer certificate','tls handshake','ssl handshake')):
        return 'TLS','Không xác minh được TLS Telegram; kiểm tra chứng chỉ và đồng hồ Mac.',False
    if any(x in t for x in ('netstream.publish.badname','netstream.publish.denied','publish rejected','already publishing','server error','403 forbidden','401 unauthorized','authentication failed')):
        return 'PUBLISH','Telegram từ chối phát; kiểm tra phiên Live Stream, khóa stream hoặc máy phát khác.',False
    if any(x in t for x in ('not authorized to capture','screen recording permission','permission denied','avfoundation input device','could not find video device','device not found')):
        return 'CAPTURE','Không mở được thiết bị hoặc quyền ghi màn hình Mac.',False
    if any(x in t for x in ('videotoolbox','error while opening encoder','error initializing output stream','cannot allocate memory')):
        return 'ENCODER','FFmpeg báo lỗi bộ mã hóa H.264.',False
    if any(x in t for x in ('broken pipe','connection reset','connection timed out','connection refused','network is unreachable','i/o timeout','end of file','error writing trailer','connection closed','operation timed out','input/output error')):
        return 'NETWORK','Kết nối RTMPS bị ngắt hoặc máy chủ đóng đường truyền.',True
    if rc==0:return 'EOF','FFmpeg kết thúc luồng trước thời hạn.',True
    return 'UNKNOWN','FFmpeg đã thoát; chưa xác định được nguyên nhân.',False
def rtmp_error_signatures503(log):
    # Only emit fixed, allowlisted phrases, never raw stderr or stream secrets.
    known=('NetStream.Publish.BadName','NetStream.Publish.Denied','Server error','Cannot read RTMP handshake response','Cannot write RTMP handshake request','Error in the pull function','Error in the push function','TLS handshake','Error writing header','Error submitting a packet to the muxer','Error muxing a packet','Error writing trailer','Broken pipe','Connection reset by peer','Connection timed out','Connection refused','Input/output error','Generic error in an external library','Error while opening encoder','Error initializing output stream','Error encoding a frame','Error sending frame to encoder','VideoToolbox','Invalid data found when processing input','Non-monotonous DTS','Invalid argument','End of file')
    lower=log.lower()
    return [phrase for phrase in known if phrase.lower() in lower]
def rtmp_stderr499(file):
    file.seek(0,os.SEEK_END);file.seek(max(0,file.tell()-65536))
    return file.read(65536).decode(errors='replace')
def rtmp_end_child499(p):
    if p is not None and p.poll() is None:
        p.terminate()
        try:p.wait(timeout=3)
        except subprocess.TimeoutExpired:p.kill();p.wait()
def rtmp_worker497(folder,height,fps):
    parent=os.getppid();stopped=False;capture=None;relay=None;use_relay=True;tried_native=False
    def stop(sig,frame):
        nonlocal stopped
        stopped=True
    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)
    def stopping():return stopped or os.getppid()!=parent
    reason='RTMP đã dừng.'
    try:
        destination=rtmp_destination497(read(folder.parent/'rtmp.json',{}))
        ff=rtmp_ffmpeg497(folder.parent,folder,stopping)
        if stopping():return
        test=os.environ.get('ALLSELF_RTMP_TEST500')=='1'
        encoder='h264_videotoolbox' if os.environ.get('ALLSELF_RTMP_ENCODER501')=='h264_videotoolbox' else 'libx264'
        available=subprocess.run([ff,'-hide_banner','-encoders'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=15,check=True).stdout.decode(errors='replace')
        if 'libx264' not in available:raise RuntimeError('FFmpeg thiếu bộ mã hóa libx264; không thể mở chế độ tương thích.')
        index='0'
        if not test:
            result=subprocess.run([ff,'-hide_banner','-f','avfoundation','-list_devices','true','-i',''],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=8)
            found=SCREEN486.search(result.stderr.decode(errors='replace'))
            if not found:raise RuntimeError('Không tìm thấy màn hình Mac. Kiểm tra quyền Screen Recording.')
            index=found[1]
        deadline=time.monotonic()+(60 if test else 600)
        for attempt in range(3):
            if stopping() or time.monotonic()>=deadline:break
            start=time.monotonic();last_frame=0;last_progress=start;announced=False;stall=False
            # The anonymous temporary file is never sent to Telegram or kept in logs.
            with open(folder/'progress','wb') as progress,tempfile.TemporaryFile(mode='w+b',dir=folder) as errors:
                try:
                    args=rtmp_args497(ff,index,height,fps,destination,test,encoder)
                    if use_relay:
                        u=urlsplit(destination)
                        relay=RTMPTLSRelay504(u.hostname,u.port or 443).start()
                        args=rtmp_relay_args504(args,destination,relay.local_port)
                    capture=subprocess.Popen(args,stdin=subprocess.DEVNULL,stdout=progress,stderr=errors)
                    while not stopping():
                        now=time.monotonic()
                        if capture.poll() is not None:break
                        if now>=deadline:reason='Đã kết thúc 60 giây bảng màu.' if test else 'RTMP tự dừng sau 10 phút.';break
                        content=tunnel_log490(folder/'progress')
                        matches=re.findall(r'(?m)^frame=\s*(\d+)\s*$',content)
                        count=int(matches[-1]) if matches else 0
                        if count>last_frame:
                            last_frame=count;last_progress=now
                            # Avoid declaring success on a single initial progress event.
                            if not announced and count>=fps*3 and now-start>=3:
                                announced=True;rtmp_state497(folder,'publishing','FFmpeg đang gửi video RTMPS tới Telegram ('+encoder+' · '+('Python TLS' if use_relay else 'FFmpeg TLS')+' · '+str(count)+' khung hình đã xử lý). Mở kênh riêng để xác nhận hình; chưa xác minh phía người xem.')
                        if now-last_progress>30:stall=True;break
                        time.sleep(.5)
                finally:
                    rtmp_end_child499(capture)
                    if relay:relay.close()
                if stopping() or time.monotonic()>=deadline:break
                stderr=rtmp_stderr499(errors)
                code,detail,retry=rtmp_diagnose499(stderr,capture.returncode)
                signatures=rtmp_error_signatures503(stderr)
                if stall and code in ('UNKNOWN','EOF'):code,detail,retry='STALL','Không có khung hình mới trong 30 giây.',True
                detail+=' [ '+code+' · '+encoder+' · '+('Python TLS' if use_relay else 'FFmpeg TLS')+' · rc='+str(capture.returncode)+' · frames='+str(last_frame)+' ]'
                if relay:
                    detail+=' TLS: '+('đã xác thực' if relay.connected else 'chưa kết nối')+' · gửi '+str(relay.sent)+' B · nhận '+str(relay.received)+' B'+(' · '+relay.error if relay.error else '')
                    if relay.error=='TLS certificate verification failed':retry=False;code='TLS'
                    relay=None
                if signatures:detail+=' FFmpeg: '+'; '.join(signatures[:6])
                else:detail+=' FFmpeg: chưa nhận diện được dòng lỗi.'
                write(folder.parent/'rtmp-last-diagnostic.json',{'epoch':time.time(),'message':detail})
            if code=='ENCODER' and encoder=='h264_videotoolbox' and attempt<2:
                encoder='libx264';retry=True
                detail+=' Chuyển sang libx264 (CPU).'
            if code=='NETWORK' and use_relay and last_frame<=3 and not tried_native and attempt<2:
                use_relay=False;tried_native=True;retry=True
                detail+=' Python TLS không duy trì được phiên; thử FFmpeg TLS dự phòng một lần.'
            elif code=='NETWORK' and not use_relay and tried_native and last_frame<=3:
                retry=False
                detail+=' Cả hai cơ chế TLS đều lỗi sớm; không lặp lại vô ích. Kiểm tra phiên phát/khóa Telegram.'
            elif code=='NETWORK' and not use_relay and attempt<2:
                use_relay=True;retry=True
                detail+=' Kết nối lại qua Python TLS.'
            if not retry or attempt>=2:raise RuntimeError(detail)
            delay=3*(attempt+1)
            rtmp_state497(folder,'retrying',detail+' Tự kết nối lại lần '+str(attempt+1)+'/2 sau '+str(delay)+' giây.')
            until=min(deadline,time.monotonic()+delay)
            while not stopping() and time.monotonic()<until:time.sleep(.25)
        if time.monotonic()>=deadline:reason='Đã kết thúc 60 giây bảng màu.' if test else 'RTMP tự dừng sau 10 phút.'
        rtmp_state497(folder,'ended',reason)
    except Exception as e:
        rtmp_state497(folder,'error',str(e) if type(e) is RuntimeError else 'Không mở được RTMP; kiểm tra cấu hình trên Mac.')
    finally:
        rtmp_end_child499(capture)
        if relay:relay.close()
        if os.getppid()!=parent:shutil.rmtree(folder,ignore_errors=True)
'''+w[at:]
    w=once(w,"    elif len(sys.argv)==5 and sys.argv[1]=='stream486':","    elif len(sys.argv)==2 and sys.argv[1]=='rtmp-codec-smoke501':rtmp_codec_smoke501()\n    elif len(sys.argv)==5 and sys.argv[1]=='rtmp497':rtmp_worker497(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))\n    elif len(sys.argv)==5 and sys.argv[1]=='stream486':")
    w=once(w,"        assert stream_command486('/st720p') is None",r'''        assert stream_command486('/st720p') is None
        calls=[];b.rtmp_control497=lambda cmd:calls.append(cmd)
        for suffix in ('','off','status','480','720','1080','fps15','fps30'):b.handle(msg(8,'/rtmp'+suffix,n=19))
        b.handle(msg(7,'/rtmp'));b.handle(msg(8,'/rtmp','group'))
        assert calls==['start','off','status','480','720','1080','fps15','fps30']
        dest=rtmp_destination497({'server':'rtmps://dc1-1.rtmp.t.me/s/','key':'12345678:testkey'})
        assert dest=='rtmps://dc1-1.rtmp.t.me/s/12345678:testkey'
        for bad in ('rtmp://dc1-1.rtmp.t.me/s/','rtmps://dc1-1.rtmp.t.me.evil/s/','rtmps://dc1-1.rtmp.t.me/s/?x=y'):
            try:rtmp_destination497({'server':bad,'key':'12345678:testkey'})
            except ValueError:pass
            else:raise AssertionError('invalid RTMP destination')
        assert rtmp_diagnose499('Broken pipe secretkey',1)[::2]==('NETWORK',True)
        assert rtmp_diagnose499('NetStream.Publish.BadName secretkey',1)[::2]==('PUBLISH',False)
        assert rtmp_diagnose499('certificate verify failed',1)[::2]==('TLS',False)
        assert 'secretkey' not in rtmp_diagnose499('unknown secretkey',1)[1]
        assert rtmp_error_signatures503('rtmps://example/s/secretkey Broken pipe Error writing trailer')==['Error writing trailer','Broken pipe']
        assert not rtmp_error_signatures503('secretkey') and rtmp_command497('/rtmpdiag')=='diag'
        assert rtmp_command497('/rtmpview')=='view'
        assert rtmp_watch_url507({'watch':'https://t.me/c/123456789/1'})=='https://t.me/c/123456789/1'
        for bad in ('https://t.me/+secret','https://t.me/public?livestream','https://t.me.evil/c/123/1','https://t.me/c/123/1?x=y','https://t.me/c/123/1#key'):
            assert rtmp_watch_url507({'watch':bad}) is None
        args=rtmp_args497('ffmpeg','2',720,15,dest)
        assert args[-1]==dest and '2:none' in args and 'anullsrc=r=44100:cl=stereo' in args
        assert 'libx264' in args and 'h264_videotoolbox' not in args and 'aac' in args and '-tls_verify' in args
        hw=rtmp_args497('ffmpeg','2',720,15,dest,False,'h264_videotoolbox')
        assert 'h264_videotoolbox' in hw and '-allow_sw' in hw and '-preset' not in hw
        assert rtmp_command497('/rtmptest')=='test' and rtmp_command497('/rtmphw')=='hw' and rtmp_command497('/rtmpsw')=='sw'
        test_args=rtmp_args497('ffmpeg','0',720,15,dest,True)
        assert 'avfoundation' not in test_args and 'testsrc2=size=1280x720:rate=15' in test_args
        assert 'asetpts=N/SR/TB' in args and '-force_key_frames' in args and '-flush_packets' in args
        relay_args=rtmp_relay_args504(args,dest,12345)
        assert relay_args[-1]=='rtmp://127.0.0.1:12345/s/12345678:testkey' and '-tls_verify' not in relay_args
        assert relay_args[relay_args.index('-rtmp_tcurl')+1]=="rtmps://dc1-1.rtmp.t.me/s"''')
    return w
edit('telegram_bot.py',telegram497)

def swift497(w):
    w=once(w,'views:[resendButton,telegramButton]','views:[resendButton,telegramButton,button("Cấu hình RTMP",#selector(configureRTMP497))]')
    w=once(w,'    @objc func configureTelegram(){',r'''    @objc func configureRTMP497(){
        let file=telegramRoot.appendingPathComponent("rtmp.json")
        let existing=telegramRead(file)
        let alert=NSAlert()
        alert.messageText="Telegram RTMP · màn hình Mac"
        alert.informativeText="Chỉ dùng kênh/nhóm riêng do bạn quản lý. Trong Telegram chọn Live Stream → Stream With…, sao chép Server URL và Stream Key vào đây. /rtmp sẽ phát toàn màn hình; không thu micro. Khóa chỉ lưu cục bộ. Dùng /rtmpoff trước khi đổi cấu hình."
        let server=NSTextField(string:existing["server"] as? String ?? "")
        server.placeholderString="rtmps://dc…rtmp.t.me/s/"
        let key=NSSecureTextField(string:"")
        key.placeholderString=existing["key"] != nil ? "Để trống để giữ khóa cũ":"Stream Key"
        let watch=NSTextField(string:existing["watch"] as? String ?? "")
        watch.placeholderString="Link bài đăng riêng: https://t.me/c/…/… (tùy chọn)"
        let stack=NSStackView(views:[server,key,watch]);stack.orientation = .vertical;stack.alignment = .width;stack.spacing=8
        stack.frame=NSRect(x:0,y:0,width:420,height:88)
        server.widthAnchor.constraint(equalToConstant:420).isActive=true
        alert.accessoryView=stack
        alert.addButton(withTitle:"Lưu");alert.addButton(withTitle:"Hủy");alert.addButton(withTitle:"Xóa cấu hình")
        let response=alert.runModal()
        if response == .alertThirdButtonReturn {
            try? FileManager.default.removeItem(at:file)
            status.stringValue="Đã xóa cấu hình RTMP · dùng /rtmpoff nếu đang phát.";return
        }
        guard response == .alertFirstButtonReturn else{return}
        let url=server.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let secret=key.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let chosen=secret.isEmpty ? (existing["key"] as? String ?? ""):secret
        let watchURL=watch.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard watchURL.isEmpty || watchURL.range(of:#"^https://t\.me/c/[1-9][0-9]{0,19}/[1-9][0-9]{0,19}$"#,options:.regularExpression) != nil else {status.stringValue="Link xem phải là link bài đăng riêng t.me/c/…/…";return}
        guard let parts=URLComponents(string:url),parts.scheme=="rtmps",let host=parts.host,host.range(of:#"^[a-z0-9-]+\.rtmp\.t\.me$"#,options:.regularExpression) != nil,
              parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,(parts.port==nil || parts.port==443),
              parts.path=="/s" || parts.path=="/s/",chosen.range(of:#"^[A-Za-z0-9:_-]{8,256}$"#,options:.regularExpression) != nil else {
            status.stringValue="Server URL hoặc Stream Key Telegram không hợp lệ.";return
        }
        do{
            try FileManager.default.createDirectory(at:telegramRoot,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try telegramWrite(["server":url,"key":chosen,"watch":watchURL],to:file)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            status.stringValue="Đã lưu RTMP cục bộ · mở Live Stream Telegram rồi gửi /rtmp."
        }catch{status.stringValue="Không lưu được cấu hình RTMP."}
    }
    @objc func configureTelegram(){''')
    return w
edit('main.swift',swift497)


# 5.08: Telegram in-chat Live View, priority stop, and WebRTC event-loop ownership.
def telegram498(w):
    w=once(w,'self.rtmp_fps497=15','self.rtmp_fps497=15;self.live_thread498=None;self.live_cancel498=threading.Event();self.live_interval498=2;self.live_message498=None;self.live_info498="đã tắt";self.live_next498=0;self.stop_request498=None;self.capture_lock498=threading.Lock()')
    w=once(w,"        rtmp=rtmp_command497(text)",r'''        if text=='/stop':
            if self.stop_request498 is not None:self.send('Đã gửi yêu cầu dừng; đang chờ Mac xác nhận.');return
            rid=uuid.uuid4().hex
            write(self.session/'stop-request498.json',{'id':rid,'epoch':time.time()})
            self.stop_request498=(rid,time.monotonic())
            self.send('Đã yêu cầu dừng vòng tối ưu; không tự khởi động lại. Đang chờ Mac xác nhận.');return
        live=live_command498(text)
        if live is not None:self.live_control498(live);return
        rtmp=rtmp_command497(text)''')
    w=once(w,r'\n/rs – dừng và bắt đầu lại vòng test',r'\n/stop – dừng vòng tối ưu, không tự chạy lại\n/rs – dừng và bắt đầu lại vòng test')
    w=once(w,r'/rtmpstatus · /rtmpoff',r'/rtmpstatus · /rtmpoff · /rtmpdiag · /rtmpview (mở kênh) · /rtmptest (bảng màu 60 giây) · /rtmpsw (CPU mặc định) · /rtmphw (GPU, tự chuyển CPU nếu lỗi)\n/live – ảnh màn hình cập nhật trong một tin nhắn Telegram (2 giây)\n/live1 · /live2 · /live5 · /livestatus · /liveoff')
    w=once(w,'        if self.capture and self.capture.is_alive():self.send(', '        if self.capture and self.capture.is_alive():self.send(') # stable anchor
    w=once(w,'                    proc=subprocess.run(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=seconds+20)',r'''                    with self.capture_lock498:
                        proc=subprocess.run(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=seconds+20)''')
    w=once(w,'    def snapshot(self):',r'''    def live_control498(self,cmd):
        active=self.live_thread498 is not None and self.live_thread498.is_alive()
        if cmd=='status':
            self.send('Live ảnh: '+self.live_info498+(' · '+str(self.live_interval498)+' giây/ảnh' if active else ''));return
        if cmd=='off':
            self.live_cancel498.set()
            self.send('Đã yêu cầu dừng Live ảnh; chờ lượt tải đang chạy kết thúc.' if active else 'Live ảnh đã tắt.');return
        self.live_interval498=2 if cmd=='start' else int(cmd)
        if active:
            self.send('Live ảnh đang dừng; thử lại sau.' if self.live_cancel498.is_set() else 'Đã đổi nhịp Live ảnh: '+str(self.live_interval498)+' giây/ảnh.');return
        self.live_cancel498=threading.Event();self.live_message498=None;self.live_info498='đang mở'
        owner=self.owner;token=self.token;cancel=self.live_cancel498
        def work():
            deadline=time.monotonic()+600;last_hash=None;failures=0;cooldown=0
            try:
                with tempfile.TemporaryDirectory(prefix='allself-live-photo-') as td:
                    path=pathlib.Path(td)/'screen.jpg'
                    while not cancel.is_set() and time.monotonic()<deadline and self.owner==owner and self.token==token:
                        if (self.capture and self.capture.is_alive()) or (self.rtmp_proc497 and self.rtmp_proc497.poll() is None):
                            self.live_info498='tạm ngừng khi RTMP đang phát' if self.rtmp_proc497 and self.rtmp_proc497.poll() is None else 'tạm ngừng khi đang quay'
                            cancel.wait(.5);continue
                        if not self.capture_lock498.acquire(timeout=.5):continue
                        try:
                            if cancel.is_set():break
                            path.unlink(missing_ok=True)
                            p=subprocess.run(['/usr/sbin/screencapture','-x','-m','-t','jpg',str(path)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=10)
                            if p.returncode or not path.is_file():raise RuntimeError('Không chụp được màn hình; kiểm tra Screen Recording.')
                            p=subprocess.run(['/usr/bin/sips','-Z','1280','-s','formatOptions','65',str(path)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=10)
                            if p.returncode:raise RuntimeError('Không thu nhỏ được ảnh màn hình.')
                            data=path.read_bytes()
                            if not 0<len(data)<9*1024*1024:raise RuntimeError('Ảnh màn hình quá lớn hoặc trống.')
                        finally:self.capture_lock498.release()
                        if cancel.is_set():break
                        digest=hashlib.sha256(data).digest()
                        if digest==last_hash:
                            cancel.wait(self.live_interval498);continue
                        caption='All Self · Live View 🔴 LIVE\n'+time.strftime('%H:%M:%S')+' · '+str(self.live_interval498)+' giây/ảnh · /liveoff'
                        try:
                            self.live_message498=live_upload498(token,owner,self.live_message498,data,caption)
                            last_hash=digest;failures=0;cooldown=0;self.live_info498='đang cập nhật'
                        except LiveRetry498 as e:
                            cooldown=max(e.seconds,min(30,max(2,cooldown*2)))
                            self.live_info498='Telegram giới hạn; đang chờ '+str(cooldown)+' giây'
                            cancel.wait(cooldown);continue
                        except RuntimeError:
                            failures+=1;self.live_info498='lỗi tải ảnh; đang thử lại'
                            if failures>=3:raise RuntimeError('Không cập nhật được ảnh Telegram sau 3 lần. Gửi /live để mở phiên mới.')
                            cancel.wait(5*failures);continue
                        cancel.wait(self.live_interval498)
                self.live_info498='đã tắt'
            except Exception as e:
                self.live_info498='đã dừng vì lỗi'
                if not cancel.is_set() and self.owner==owner:
                    with contextlib.suppress(Exception):self.send(str(e) if type(e) is RuntimeError else 'Live ảnh đã dừng; kiểm tra quyền màn hình và mạng.')
        self.live_thread498=threading.Thread(target=work,name='allself-live-photo',daemon=True)
        self.live_thread498.start()
    def stop_tick498(self):
        if self.stop_request498 is None:return
        rid,start=self.stop_request498
        path=self.session/'stop-result498.json'
        d=read(path,{})
        if d.get('id')==rid:
            self.send(d.get('message','Mac đã nhận yêu cầu dừng.'))
            self.stop_request498=None;path.unlink(missing_ok=True)
        elif time.monotonic()-start>45:
            self.stop_request498=None
            self.send('Chưa nhận xác nhận dừng từ Mac. Kiểm tra /status; có thể gửi /stop lại.')
    def snapshot(self):''')
    w=once(w,'        self.rtmp_tick497()\n        if self.pending:','        self.rtmp_tick497()\n        self.stop_tick498()\n        if self.pending:')
    # No event loop is installed on asyncio worker threads. Open the media
    # on its owning loop; terminate the input via an independent watchdog.
    w=once(w,"                player=await asyncio.wait_for(asyncio.to_thread(MediaPlayer,capture.stdout,format='mpegts',options={'probesize':'32768','analyzeduration':'1000000'},decode=False),15)\n            except asyncio.TimeoutError:\n                await stop_child486(capture);raise RuntimeError('Mac không xuất video màn hình; kiểm tra Screen Recording và VideoToolbox.')",r'''                player=stream_open_player498(MediaPlayer,capture)
            except Exception as e:
                await stop_child486(capture)
                stream_diagnostic498(folder,'media-open',e)
                raise RuntimeError('Mac không mở được video màn hình H.264; kiểm tra Screen Recording và VideoToolbox.') from None''')
    w=once(w,"            reason=str(e) if isinstance(e,RuntimeError) else 'Không tạo được kết nối WebRTC. Kiểm tra mạng hoặc quyền ghi màn hình.'",r'''            stream_diagnostic498(folder,'offer',e)
            reason=stream_safe_error498(e,'Không tạo được kết nối WebRTC. Kiểm tra mạng hoặc quyền ghi màn hình.')''')
    w=once(w,"        asyncio.run(stream_run486(folder,height,fps))","        asyncio.run(stream_loop498(folder,height,fps))")
    w=once(w,"        message='Thiếu thư viện aiortc/aiohttp trong stream-venv.' if isinstance(e,ImportError) else (str(e) if isinstance(e,RuntimeError) else 'Không mở được Live View; kiểm tra quyền và kết nối Mac.')",r'''        stream_diagnostic498(folder,'main',e)
        message='Thiếu thư viện aiortc/aiohttp trong stream-venv.' if isinstance(e,ImportError) else stream_safe_error498(e,'Không mở được Live View; kiểm tra quyền và kết nối Mac.')''')
    at=w.index("if __name__=='__main__':")
    w=w[:at]+r'''
def live_command498(text):
    m=re.fullmatch(r'/live(1|2|5|off|status)?',text)
    return (m[1] or 'start') if m else None
class LiveRetry498(Exception):
    def __init__(self,seconds):self.seconds=max(1,min(600,int(seconds)))
def live_upload498(token,owner,message_id,data,caption):
    fields={'chat_id':str(owner)}
    method='sendPhoto' if message_id is None else 'editMessageMedia'
    if message_id is None:fields['caption']=caption;field='photo'
    else:
        fields['message_id']=str(message_id)
        fields['media']=json.dumps({'type':'photo','media':'attach://frame','caption':caption},ensure_ascii=False)
        field='frame'
    boundary='allself-'+uuid.uuid4().hex
    parts=[]
    for key,value in fields.items():
        parts.append(('--'+boundary+'\r\nContent-Disposition: form-data; name="'+key+'"\r\n\r\n'+value+'\r\n').encode())
    parts.append(('--'+boundary+'\r\nContent-Disposition: form-data; name="'+field+'"; filename="screen.jpg"\r\nContent-Type: image/jpeg\r\n\r\n').encode()+data+b'\r\n')
    body=b''.join(parts)+('--'+boundary+'--\r\n').encode()
    req=urllib.request.Request('https://api.telegram.org/bot'+token+'/'+method,data=body,headers={'Content-Type':'multipart/form-data; boundary='+boundary},method='POST')
    try:
        with OPENER.open(req,timeout=15) as response:result=json.loads(response.read(1000000))
    except urllib.error.HTTPError as e:
        try:result=json.loads(e.read(100000))
        except (OSError,ValueError):result={}
        if e.code==429:raise LiveRetry498(result.get('parameters',{}).get('retry_after',5)) from None
        raise RuntimeError('Telegram từ chối cập nhật ảnh.') from None
    except (OSError,ValueError):raise RuntimeError('Không tải được ảnh lên Telegram.') from None
    if result.get('error_code')==429:raise LiveRetry498(result.get('parameters',{}).get('retry_after',5))
    if not result.get('ok'):raise RuntimeError('Telegram từ chối cập nhật ảnh.')
    new_id=result.get('result',{}).get('message_id')
    if type(new_id) is not int or (message_id is not None and new_id!=message_id):raise RuntimeError('Telegram không xác nhận đúng tin nhắn ảnh.')
    return new_id

def stream_open_player498(factory,capture):
    # aiortc/PyAV initialization must run on the owning asyncio loop.
    asyncio.get_running_loop()
    timed_out=threading.Event()
    def abort():
        timed_out.set()
        with contextlib.suppress(OSError):capture.kill()
    watchdog=threading.Timer(15,abort);watchdog.daemon=True;watchdog.start()
    try:
        player=factory(capture.stdout,format='mpegts',options={'probesize':'32768','analyzeduration':'1000000'},decode=False)
        if timed_out.is_set():
            if getattr(player,'video',None):player.video.stop()
            raise RuntimeError('MediaPlayer timeout')
        return player
    finally:watchdog.cancel()
def stream_diagnostic498(folder,stage,error):
    # Record exception type and loop classification, never secrets or raw URLs.
    try:
        with open(folder/'stream-diagnostic498.log','a',encoding='utf-8') as f:
            f.write(stage+' '+type(error).__name__+' loop_error='+str('asyncio_' in str(error) or 'event loop' in str(error).lower())+'\n')
    except OSError:pass
def stream_safe_error498(error,default):
    if 'asyncio_' in str(error) or 'event loop' in str(error).lower():return 'Lỗi luồng WebRTC; đã dừng phiên an toàn. Dùng /st mở lại hoặc /live xem trực tiếp trong chat.'
    if type(error) is RuntimeError and str(error).startswith(('Không mở được Live View:','Mac không mở được video','Không thấy Capture screen','Không đọc được video','Cloudflare đang giới hạn')):return str(error)[:700]
    return default
async def stream_loop498(folder,height,fps):
    from concurrent.futures import ThreadPoolExecutor
    loop=asyncio.get_running_loop()
    loop.set_default_executor(ThreadPoolExecutor(max_workers=4,thread_name_prefix='allself-io'))
    def on_error(loop,context):
        error=context.get('exception')
        if error is not None:stream_diagnostic498(folder,'background',error)
    loop.set_exception_handler(on_error)
    await stream_run486(folder,height,fps)
'''+w[at:]
    w=once(w,"        assert stream_command486('/st720p') is None",r'''        assert stream_command486('/st720p') is None
        assert live_command498('/live')=='start' and live_command498('/live1')=='1' and live_command498('/liveoff')=='off'
        assert live_command498('/live3') is None
        live_calls=[];b.live_control498=lambda cmd:live_calls.append(cmd)
        for suffix in ('','1','2','5','status','off'):b.handle(msg(8,'/live'+suffix))
        b.handle(msg(7,'/live'));b.handle(msg(8,'/live','group'))
        assert live_calls==['start','1','2','5','status','off']
        b.handle(msg(7,'/stop'));assert not (session/'stop-request498.json').exists()
        b.handle(msg(8,'/stop','group'));assert not (session/'stop-request498.json').exists()
        b.handle(msg(8,'/stop'));assert (session/'stop-request498.json').exists()
        stopid=read(session/'stop-request498.json')['id']
        write(session/'stop-result498.json',{'id':stopid,'message':'test stop'})
        b.stop_tick498();assert b.stop_request498 is None
        assert 'asyncio_0' not in stream_safe_error498(RuntimeError("There is no current event loop in thread 'asyncio_0'."),'error')
        async def check_loop498():
            class Input:
                stdout=None
                def kill(self):raise AssertionError('unexpected timeout')
            def factory(*args,**kwargs):
                assert asyncio.get_running_loop()
                return object()
            assert stream_open_player498(factory,Input()) is not None
        asyncio.run(check_loop498())''')
    return w
edit('telegram_bot.py',telegram498)

def swift498(w):
    w=once(w,'        if telegramRestart484 && worker==nil',r'''        // Priority stop is independent of the normal composer request queue.
        let stopFile=session.appendingPathComponent("stop-request498.json")
        let stopReq=telegramRead(stopFile)
        if let rid=stopReq["id"] as? String,let epoch=stopReq["epoch"] as? Double {
            try? FileManager.default.removeItem(at:stopFile)
            if abs(Date().timeIntervalSince1970-epoch)<60 {
                let active=autoLoop480 || autoNextScheduled480 || telegramRestart484
                if active {stop()}
                telegramRestart484=false;autoLoop480=false;autoNextScheduled480=false
                try? telegramWrite(["id":rid,"message":active ? "Đã yêu cầu dừng vòng tối ưu, hủy lịch vòng tiếp theo. Kiểm tra /status để xác nhận runner đã thoát.":"Vòng tối ưu đã dừng; không tự chạy lại."],to:session.appendingPathComponent("stop-result498.json"))
            }
        }
        if telegramRestart484 && worker==nil''')
    return w
edit('main.swift',swift498)


# 5.08: owner-only inline controls for every command group and live image settings.
def telegram502(w):
    w=once(w,'self.capture_lock498=threading.Lock()','self.capture_lock498=threading.Lock();self.live_size502=720;self.live_jpeg502=65;self.live_details502=True;self.live_revision502=0;self.live_stats502={};self.menu_confirm502=None')
    w=w.replace("'allowed_updates':['message']","'allowed_updates':['message','callback_query']")
    w=once(w,'    def handle(self,u):',r'''    def menu502(self,group='main'):
        self.call('sendMessage',{'chat_id':self.owner,'text':MENU_TITLES502[group],'reply_markup':menu_keyboard502(group),'link_preview_options':{'is_disabled':True}})
    def callback502(self,u):
        q=u.get('callback_query',{});m=q.get('message',{});sender=q.get('from',{});chat=m.get('chat',{})
        if self.owner is None or sender.get('id')!=self.owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=self.owner:return
        data=q.get('data','');qid=q.get('id')
        if not isinstance(data,str) or not isinstance(qid,str):return
        prefix,sep,action=data.partition(':')
        if not sep or prefix not in ('as502','lv502'):return
        if prefix=='lv502' and (m.get('message_id')!=self.live_message498 or not self.live_thread498 or not self.live_thread498.is_alive() or self.live_cancel498.is_set()):
            self.call('answerCallbackQuery',{'callback_query_id':qid,'text':'Phiên Live đã hết hạn. Gửi /live để mở lại.'});return
        if prefix=='lv502' and action not in LIVE_ACTIONS502:return
        if prefix=='as502' and action not in MENU_ACTIONS502 and action not in MENU_TITLES502 and action not in ('confirm-stop','confirm-rs','cancel'):return
        self.call('answerCallbackQuery',{'callback_query_id':qid})
        if prefix=='as502' and action in MENU_TITLES502:self.menu502(action);return
        if action=='cancel':self.menu_confirm502=None;return
        if action in ('stop','rs'):
            self.menu_confirm502=(action,time.monotonic()+30)
            self.call('sendMessage',{'chat_id':self.owner,'text':'Xác nhận '+('dừng vòng tối ưu?' if action=='stop' else 'khởi động lại vòng tối ưu?'),'reply_markup':keyboard502([[('Xác nhận','confirm-'+action),('Hủy','cancel')]])});return
        if action in ('confirm-stop','confirm-rs'):
            requested=action[8:];pending=self.menu_confirm502;self.menu_confirm502=None
            if not pending or pending[0]!=requested or time.monotonic()>pending[1]:self.send('Xác nhận đã hết hạn. Mở /menu để thử lại.');return
            action=requested
        self.handle({'update_id':u.get('update_id'),'message':{'chat':chat,'from':sender,'text':'/'+action}})
    def handle(self,u):
        if 'callback_query' in u:self.callback502(u);return''')
    w=once(w,"        if text in ('/start','/help','/h'):",r'''        if text=='/menu':self.menu502();return
        if text in ('/start','/help','/h'):''')
    w=once(w,"        live=live_command498(text)\n        if live is not None:",r'''        if text in ('/live480','/live720','/live1080','/liveq45','/liveq65','/liveq85','/liveinfo'):
            if text=='/liveinfo':self.live_details502=not self.live_details502
            elif text.startswith('/liveq'):self.live_jpeg502=int(text[6:])
            else:self.live_size502=int(text[5:])
            self.live_revision502+=1
            self.send('Live ảnh · '+str(self.live_size502)+'p tương đương · JPEG '+str(self.live_jpeg502)+'% · thông tin '+('bật' if self.live_details502 else 'tắt'))
            return
        live=live_command498(text)
        if live is not None:''')
    w=once(w,"        if cmd=='status':\n            self.send('Live ảnh: '+self.live_info498+(' · '+str(self.live_interval498)+' giây/ảnh' if active else ''));return",r'''        if cmd=='status':
            stats=self.live_stats502
            self.send('Live ảnh: '+self.live_info498+' · '+str(self.live_interval498)+' giây/ảnh · '+str(self.live_size502)+'p tương đương · JPEG '+str(self.live_jpeg502)+'%'+('\nẢnh gửi: '+str(stats.get('count',0))+' · '+str(stats.get('kb',0))+' KB · thời gian cập nhật gần nhất '+str(stats.get('latency',0))+'s' if active else ''));return''')
    w=once(w,"        self.live_interval498=2 if cmd=='start' else int(cmd)","        if cmd!='start':self.live_interval498=int(cmd)\n        self.live_revision502+=1")
    w=once(w,"        self.live_cancel498=threading.Event();self.live_message498=None;self.live_info498='đang mở'","        self.live_cancel498=threading.Event();self.live_message498=None;self.live_info498='đang mở';self.live_stats502={}")
    w=once(w,"            deadline=time.monotonic()+600;last_hash=None;failures=0;cooldown=0","            deadline=time.monotonic()+600;last_hash=None;last_revision=-1;failures=0;cooldown=0")
    w=once(w,"                        if not self.capture_lock498.acquire(timeout=.5):continue","                        started=time.monotonic();revision=self.live_revision502;size=self.live_size502;jpeg=self.live_jpeg502;interval=self.live_interval498;details=self.live_details502\n                        if not self.capture_lock498.acquire(timeout=.5):continue")
    w=once(w,"['/usr/bin/sips','-Z','1280','-s','formatOptions','65',str(path)]","['/usr/bin/sips','-Z',str({480:854,720:1280,1080:1920}[size]),'-s','formatOptions',str(jpeg),str(path)]")
    w=once(w,"                        if digest==last_hash:\n                            cancel.wait(self.live_interval498);continue","                        if digest==last_hash and revision==last_revision:\n                            cancel.wait(self.live_interval498);continue")
    w=once(w,"                        caption='All Self · Live View 🔴 LIVE\\n'+time.strftime('%H:%M:%S')+' · '+str(self.live_interval498)+' giây/ảnh · /liveoff'",r'''                        caption='All Self · Live View 🔴 LIVE\n'+time.strftime('%H:%M:%S')+' · '+str(interval)+' giây/ảnh'
                        if details:caption+='\n'+str(size)+'p tương đương · JPEG '+str(jpeg)+'% · '+str(round(len(data)/1024))+' KB · ảnh #'+str(self.live_stats502.get('count',0)+1)+' · cập nhật '+str(self.live_stats502.get('latency',0))+'s (lượt trước)' ''')
    w=once(w,"                            self.live_message498=live_upload498(token,owner,self.live_message498,data,caption)\n                            last_hash=digest;failures=0;cooldown=0;self.live_info498='đang cập nhật'","                            self.live_message498=live_upload498(token,owner,self.live_message498,data,caption,live_keyboard502(interval,size,jpeg,details))\n                            self.live_stats502={'count':self.live_stats502.get('count',0)+1,'kb':round(len(data)/1024),'latency':round(time.monotonic()-started,2)}\n                            last_hash=digest;last_revision=revision;failures=0;cooldown=0;self.live_info498='đang cập nhật'")
    w=once(w,"def live_upload498(token,owner,message_id,data,caption):\n    fields={'chat_id':str(owner)}","def live_upload498(token,owner,message_id,data,caption,markup=None):\n    fields={'chat_id':str(owner)}\n    if markup is not None:fields['reply_markup']=json.dumps(markup,ensure_ascii=False)")
    at=w.index("if __name__=='__main__':")
    w=w[:at]+r'''
MENU_TITLES502={'main':'All Self · Bảng điều khiển','capture':'Chụp và quay màn hình','photo':'Live ảnh Telegram','rtmpmenu':'RTMP Telegram','streammenu':'WebRTC · Live View','runner':'Vòng tối ưu và giới hạn chat','logs':'ChatGPT và nhật ký'}
MENU_ROWS502={
    'main':[[('Trạng thái','status'),('Chụp / quay','capture')],[('Live ảnh','photo'),('RTMP','rtmpmenu'),('WebRTC','streammenu')],[('Vòng tối ưu','runner'),('Chat / log','logs')],[('Hướng dẫn','h')]],
    'capture':[[('Chụp ảnh','s')],[('Quay 5s','r5'),('15s','r15'),('30s','r30'),('60s','r60')]],
    'photo':[[('Bật Live','live'),('Thông tin','livestatus'),('Tắt','liveoff')],[('1 giây','live1'),('2 giây','live2'),('5 giây','live5')],[('480p','live480'),('720p','live720'),('1080p','live1080')],[('JPEG 45%','liveq45'),('65%','liveq65'),('85%','liveq85')],[('Bật/tắt info','liveinfo')]],
    'rtmpmenu':[[('Bật RTMP','rtmp'),('Trạng thái','rtmpstatus'),('Tắt','rtmpoff')],[('480p','rtmp480'),('720p','rtmp720'),('1080p','rtmp1080')],[('15 FPS','rtmpfps15'),('30 FPS','rtmpfps30')],[('CPU','rtmpsw'),('Phần cứng','rtmphw'),('Test màu','rtmptest')],[('Chẩn đoán lỗi','rtmpdiag'),('Mở kênh LIVE','rtmpview')]],
    'streammenu':[[('Bật WebRTC','st'),('Trạng thái','ststatus'),('Tắt','stoff')],[('480p','st480'),('720p','st720'),('1080p','st1080')],[('15 FPS','stfps15'),('30 FPS','stfps30')],[('localhost.run','stlhr'),('Cloudflare','stcf')]],
    'runner':[[('Trạng thái','status')],[('Giới hạn 10','lc10'),('20','lc20'),('30','lc30'),('50','lc50')],[('Dừng vòng','stop'),('Khởi động lại','rs')]],
    'logs':[[('Xem ChatGPT','chat'),('Xem log','log')],[('Gửi log vào ChatGPT','sendlog')]]
}
MENU_ACTIONS502=frozenset(action for rows in MENU_ROWS502.values() for row in rows for _,action in row if action not in MENU_TITLES502)
LIVE_ACTIONS502=frozenset(action for row in MENU_ROWS502['photo'] for _,action in row if action!='live')
def keyboard502(rows,prefix='as502'):
    return {'inline_keyboard':[[{'text':label,'callback_data':prefix+':'+action} for label,action in row] for row in rows]}
def menu_keyboard502(group):
    rows=MENU_ROWS502[group]
    return keyboard502(rows+([[('← Menu','main')]] if group!='main' else []))
def live_keyboard502(interval,size,jpeg,details):
    def chosen(value,current,label):return ('✓ ' if value==current else '')+label
    return keyboard502([
        [(chosen(i,interval,str(i)+'s'),'live'+str(i)) for i in (1,2,5)],
        [(chosen(i,size,str(i)+'p'),'live'+str(i)) for i in (480,720,1080)],
        [(chosen(i,jpeg,str(i)+'%'),'liveq'+str(i)) for i in (45,65,85)],
        [('Info '+('✓' if details else '✗'),'liveinfo'),('Trạng thái','livestatus'),('Dừng Live','liveoff')]
    ],'lv502')
'''+w[at:]
    w=once(w,"        assert live_calls==['start','1','2','5','status','off']",r'''        assert live_calls==['start','1','2','5','status','off']
        assert len(menu_keyboard502('rtmpmenu')['inline_keyboard'])==6
        assert live_keyboard502(1,720,65,True)['inline_keyboard'][0][0]['text']=='✓ 1s'
        assert 'stfps30' in MENU_ACTIONS502 and 'sendlog' in MENU_ACTIONS502 and 'stop' in MENU_ACTIONS502
        cb_events=[];saved_call=b.call;b.call=lambda m,p=None:cb_events.append((m,p))
        def cb(uid,data,typ='private',mid=10):
            return {'update_id':98,'callback_query':{'id':'cb','data':data,'from':{'id':uid},'message':{'message_id':mid,'chat':{'id':uid,'type':typ}}}}
        b.handle(cb(7,'as502:photo'));b.handle(cb(8,'as502:photo','group'));assert not cb_events
        b.handle(cb(8,'as502:photo'));assert [x[0] for x in cb_events]==['answerCallbackQuery','sendMessage']
        b.handle(cb(8,'as502:stop'));assert b.menu_confirm502[0]=='stop' and not (session/'stop-request498.json').exists()
        b.handle(cb(8,'as502:cancel'));assert b.menu_confirm502 is None
        b.handle(cb(8,'lv502:liveoff'));assert cb_events[-1][0]=='answerCallbackQuery'
        b.call=saved_call''')
    return w
edit('telegram_bot.py',telegram502)


# 5.08 / Telegram module ABI 1: separate, explicitly updated Python module.
def telegram508(w):
    w=once(w,"r'/rtmp(off|status|480|720|1080|fps15|fps30|test|hw|sw|diag|view)?'","r'/rtmp(off|status|480|720|1080|fps15|fps30|test|hw|sw|diag|view|open)?'")
    w=once(w,"    def rtmp_control497(self,cmd):\n        if cmd=='view':",r'''    def rtmp_open508(self):
        active=self.rtmp_proc497 is not None and self.rtmp_proc497.poll() is None
        if not active:
            self.rtmp_control497('start')
            if self.rtmp_proc497 is None or self.rtmp_proc497.poll() is not None:return
        self.rtmp_watch507('RTMP đang chạy hoặc chuẩn bị phát. Mở kênh để xem LIVE.')
    def rtmp_control497(self,cmd):
        if cmd=='open':self.rtmp_open508();return
        if cmd=='view':''')
    w=once(w,"    'main':[[('Trạng thái','status'),('Chụp / quay','capture')]","    'main':[[('▶ Bật / xem Live','rtmpopen'),('⏹ Tắt Live','rtmpoff')],[('Trạng thái','status'),('Chụp / quay','capture')]")
    w=once(w,"('Chat / log','logs')],[('Hướng dẫn','h')]],","('Chat / log','logs')],[('Module Telegram','modulemenu'),('Hướng dẫn','h')]],")
    w=once(w,"'logs':'ChatGPT và nhật ký'}","'logs':'ChatGPT và nhật ký','modulemenu':'Quản lý module Telegram'}")
    w=once(w,"    'logs':[[('Xem ChatGPT','chat'),('Xem log','log')],[('Gửi log vào ChatGPT','sendlog')]]","    'logs':[[('Xem ChatGPT','chat'),('Xem log','log')],[('Gửi log vào ChatGPT','sendlog')]],\n    'modulemenu':[[('Phiên bản','version'),('Cập nhật','update')],[('Nạp lại','reload'),('Quay lui','rollback')]]")
    w=once(w,"        self.call('sendMessage',{'chat_id':self.owner,'text':MENU_TITLES502[group],'reply_markup':menu_keyboard502(group),'link_preview_options':{'is_disabled':True}})",r'''        markup=menu_keyboard502(group)
        if group=='main' and self.rtmp_proc497 is not None and self.rtmp_proc497.poll() is None:
            url=rtmp_watch_url507(read(self.root/'rtmp.json',{}))
            if url:markup['inline_keyboard'].insert(1,[{'text':'▶ Mở kênh LIVE đang phát','url':url}])
        self.call('sendMessage',{'chat_id':self.owner,'text':MENU_TITLES502[group],'reply_markup':markup,'link_preview_options':{'is_disabled':True}})''')
    w=once(w,"        if text=='/menu':self.menu502();return","        if text=='/menu':self.menu502();return\n        if text in ('/version','/update','/reload','/rollback'):self.module_command508(text[1:]);return")
    w=once(w,"    def menu502(self,group='main'):",r'''    def module_command508(self,cmd):
        if cmd=='version':
            self.send('All Self '+module_app_version508()+' · Telegram module '+MODULE_VERSION508+' · ABI '+str(MODULE_ABI508));return
        if os.environ.get('ALLSELF_MODULE_CHILD508')!='1':
            self.send('Cần bộ nạp All Self 5.08 trở lên để cập nhật module độc lập.');return
        if self.pending or self.stop_request498 is not None or (self.capture and self.capture.is_alive()) or (self.live_thread498 and self.live_thread498.is_alive()) or any(p is not None and p.poll() is None for p in (self.stream_proc,self.rtmp_proc497)):
            self.send('Hãy dừng Live/RTMP/WebRTC và chờ tác vụ Telegram đang xử lý hoàn tất. Không cần dừng benchmark.');return
        try:
            store=module_store508(self.root)
            if cmd=='update':
                self.send('Đang kiểm tra bản module Telegram đã phát hành.')
                changed,version=module_update508(store)
                if not changed:self.send('Module Telegram '+version+' đã mới nhất.');return
                message='Đã kiểm thử và lưu Telegram module '+version+'. Đang nạp lại riêng bot.'
            elif cmd=='rollback':
                if not module_rollback508(store):self.send('Chưa có module trước để quay lui.');return
                message='Đã chọn module trước. Đang nạp lại riêng bot.'
            else:message='Đang nạp lại riêng bot Telegram.'
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError,BotError):
            self.send('Không cập nhật được module; giữ nguyên phiên bản đang chạy. Kiểm tra kết nối hoặc bản phát hành.');return
        # Parent owns restart. The app and benchmark processes are not replaced.
        try:self.send(message)
        finally:raise SystemExit(75)
    def menu502(self,group='main'):''')
    at=w.index("if __name__=='__main__':")
    w=w[:at]+r'''
MODULE_VERSION508="1.0.0"
MODULE_ABI508=1
MODULE_REPO508='https://github.com/trisanghy/open-media-player.git'
MODULE_REF508='refs/heads/tools/allself-telegram-module'
MODULE_MAX508=1500000
def module_app_version508():
    try:
        import plistlib
        with open(pathlib.Path(os.environ.get('ALLSELF_MODULE_BUILTIN508',__file__)).parent.parent/'Info.plist','rb') as f:return str(plistlib.load(f).get('CFBundleShortVersionString','5.08+'))
    except (OSError,ValueError):return '5.08+'
def module_store508(root):
    p=root/'module508'
    if p.is_symlink():raise ValueError('module directory symlink')
    p.mkdir(mode=0o700,exist_ok=True);p.chmod(0o700);return p
def module_selection508(store):
    d=read(store/'selection.json',{})
    if not isinstance(d,dict):return {'active':'builtin','previous':None}
    def valid(x):return x=='builtin' or isinstance(x,str) and re.fullmatch(r'[0-9a-f]{64}',x) is not None
    return {'active':d.get('active') if valid(d.get('active')) else 'builtin','previous':d.get('previous') if valid(d.get('previous')) else None}
def module_version508(data):
    m=re.search(rb'(?m)^MODULE_VERSION508="([0-9]+[.][0-9]+[.][0-9]+)"$',data)
    if not m or not re.search(rb'(?m)^MODULE_ABI508=1$',data):raise ValueError('module ABI')
    return m[1].decode()
def module_file508(store,selection):
    if selection=='builtin':return pathlib.Path(os.environ.get('ALLSELF_MODULE_BUILTIN508',__file__))
    if not isinstance(selection,str) or not re.fullmatch(r'[0-9a-f]{64}',selection):raise ValueError('module id')
    p=store/(selection+'.py')
    if p.is_symlink() or p.stat().st_size>MODULE_MAX508:raise ValueError('module file')
    data=p.read_bytes()
    if hashlib.sha256(data).hexdigest()!=selection:raise ValueError('module checksum')
    module_version508(data)
    return p
def module_validate508(data,manifest):
    if not isinstance(manifest,dict) or manifest.get('abi')!=MODULE_ABI508:raise ValueError('manifest ABI')
    if not isinstance(data,bytes) or not 0<len(data)<=MODULE_MAX508:raise ValueError('module size')
    digest=hashlib.sha256(data).hexdigest();version=module_version508(data)
    if manifest.get('sha256')!=digest or manifest.get('version')!=version:raise ValueError('manifest checksum/version')
    compile(data,'telegram-module.py','exec')
    return digest,version
def module_download508(commit,name,limit):
    if not re.fullmatch(r'[0-9a-f]{40}',commit) or name not in ('manifest.json','telegram_bot.py'):raise ValueError('source')
    url='https://raw.githubusercontent.com/trisanghy/open-media-player/'+commit+'/tools/allself/module/'+name
    with OPENER.open(urllib.request.Request(url,headers={'User-Agent':'AllSelf-Module/1'}),timeout=20) as response:
        data=response.read(limit+1)
    if len(data)>limit:raise ValueError('download size')
    return data
def module_update508(store):
    line=subprocess.run(['/usr/bin/git','ls-remote','--exit-code',MODULE_REPO508,MODULE_REF508],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=20,check=True).stdout.decode().strip().split()
    if len(line)!=2 or line[1]!=MODULE_REF508 or not re.fullmatch(r'[0-9a-f]{40}',line[0]):raise ValueError('release ref')
    commit=line[0]
    manifest=json.loads(module_download508(commit,'manifest.json',8192))
    data=module_download508(commit,'telegram_bot.py',MODULE_MAX508)
    digest,version=module_validate508(data,manifest)
    current=module_selection508(store)
    if current['active']==digest or hashlib.sha256(pathlib.Path(__file__).read_bytes()).hexdigest()==digest:return False,version
    if tuple(map(int,version.split('.')))<=tuple(map(int,MODULE_VERSION508.split('.'))):raise ValueError('non-increasing module version')
    fd,tmp=tempfile.mkstemp(prefix='candidate-',suffix='.py',dir=store)
    try:
        with os.fdopen(fd,'wb') as f:f.write(data)
        subprocess.run([sys.executable,tmp,'selftest'],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=90,check=True)
        os.replace(tmp,store/(digest+'.py'))
        write(store/'selection.json',{'active':digest,'previous':current['active']})
    finally:
        with contextlib.suppress(FileNotFoundError):os.unlink(tmp)
    return True,version
def module_rollback508(store):
    current=module_selection508(store)
    previous=current['previous']
    if not previous or previous==current['active']:return False
    module_file508(store,previous)
    write(store/'selection.json',{'active':previous,'previous':current['active']})
    return True
def module_supervise508(root,session):
    store=module_store508(root);builtin=pathlib.Path(__file__).resolve()
    env={**os.environ,'ALLSELF_MODULE_CHILD508':'1','ALLSELF_MODULE_BUILTIN508':str(builtin)}
    stopped=False;recovered=False;child=None
    def stop(sig,frame):
        nonlocal stopped
        stopped=True
    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)
    while not stopped:
        selected=module_selection508(store)
        try:path=module_file508(store,selected['active'])
        except (OSError,ValueError):
            path=builtin;write(store/'selection.json',{'active':'builtin','previous':None})
        start=time.monotonic()
        child=subprocess.Popen([sys.executable,str(path),'run',str(root),str(session)],env=env)
        while not stopped and child.poll() is None:time.sleep(.2)
        if stopped:
            if child.poll() is None:
                child.terminate()
                try:child.wait(timeout=8)
                except subprocess.TimeoutExpired:child.kill();child.wait()
            return 0
        rc=child.returncode
        if rc==75:continue
        if path!=builtin and not recovered and time.monotonic()-start<20:
            recovered=True
            write(store/'selection.json',{'active':'builtin','previous':None})
            continue
        return rc or 0
    return 0
'''+w[at:]
    w=once(w,"    elif len(sys.argv)==4 and sys.argv[1]=='run':\n        root=pathlib.Path(sys.argv[2]);session=pathlib.Path(sys.argv[3]);",r'''    elif len(sys.argv)==4 and sys.argv[1]=='run':
        root=pathlib.Path(sys.argv[2]);session=pathlib.Path(sys.argv[3]);
        if os.environ.get('ALLSELF_MODULE_CHILD508')!='1':sys.exit(module_supervise508(root,session))''')
    w=once(w,"        assert len(menu_keyboard502('rtmpmenu')['inline_keyboard'])==6",r'''        assert len(menu_keyboard502('rtmpmenu')['inline_keyboard'])==6
        assert rtmp_command497('/rtmpopen')=='open'
        assert [x['callback_data'] for x in menu_keyboard502('main')['inline_keyboard'][0]]==['as502:rtmpopen','as502:rtmpoff']
        assert 'update' in MENU_ACTIONS502 and 'rollback' in MENU_ACTIONS502
        sample=b'MODULE_VERSION508="1.0.1"\nMODULE_ABI508=1\n'
        checksum=hashlib.sha256(sample).hexdigest()
        assert module_validate508(sample,{'abi':1,'version':'1.0.1','sha256':checksum})==(checksum,'1.0.1')
        try:module_validate508(sample,{'abi':1,'version':'1.0.1','sha256':'0'*64})
        except ValueError:pass
        else:raise AssertionError('invalid module hash')
        store=module_store508(root)
        (store/(checksum+'.py')).write_bytes(sample)
        write(store/'selection.json',{'active':checksum,'previous':'builtin'})
        assert module_file508(store,checksum).read_bytes()==sample
        assert module_rollback508(store) and module_selection508(store)['active']=='builtin'
        assert module_rollback508(store) and module_selection508(store)['active']==checksum''')
    return w
edit('telegram_bot.py',telegram508)


# 5.09: app-owned, monotonic 15-minute chat inactivity recovery.
# No Telegram dependency, no new chat/delete, no blind resend.
def swift509(w):
    model=r'''// BEGIN CHAT_WATCHDOG_509
struct ChatWatchdog509 {
    static let interval:TimeInterval=900
    private var last:TimeInterval=0
    private var route="",text=""
    mutating func begin(_ now:TimeInterval,route:String,text:String){
        last=now;self.route=route;self.text=text.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    mutating func observe(_ now:TimeInterval,route:String,text:String){
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !route.isEmpty,!value.isEmpty,route != self.route || value != self.text else{return}
        self.route=route;self.text=value;last=now
    }
    func expired(_ now:TimeInterval)->Bool{now-last>=Self.interval}
}
// END CHAT_WATCHDOG_509
'''
    # Standalone type at file scope, so the installer can run the same policy
    # with a synthetic clock without launching AppKit or waiting 15 minutes.
    w=once(w,'    var autoLoop480=false, autoAccepted480=false, autoNextScheduled480=false','''    var chatWatchdog509=ChatWatchdog509()
    var watchdogRestart509=false
    var watchdogDeadline509:TimeInterval=0
    var watchdogCheck509=false
    var autoLoop480=false, autoAccepted480=false, autoNextScheduled480=false''')
    # Insert before a known file-scope import; all imports remain at file scope.
    w=once(w,'import Foundation\n','import Foundation\n'+model)
    w=once(w,'self?.poll();self?.drainBrowserLog();self?.refreshControls();','self?.poll();self?.drainBrowserLog();self?.tickWatchdog509();self?.refreshControls();')
    w=once(w,'        autoLoop480=true;launchRunner(resend:false)','''        chatWatchdog509.begin(ProcessInfo.processInfo.systemUptime,route:chatRoute,text:chatText)
        autoLoop480=true;launchRunner(resend:false)''')
    w=once(w,'        guard !autoLoop480,pendingDraft458==nil,','        guard !autoLoop480,!watchdogRestart509,worker==nil,browserHelper==nil,auxiliary==nil,!quitting,pendingDraft458==nil,')
    w=once(w,'            self.advanceAutoRound480(data)','''            if self.autoLoop480,data["state"] as? String=="chat",let route=data["route"] as? String,let text=data["text"] as? String{
                self.chatWatchdog509.observe(ProcessInfo.processInfo.systemUptime,route:route,text:text)
            }
            self.advanceAutoRound480(data)''')
    w=once(w,'    @objc func stop(){\n        telegramRestart484=false','''    // The existing stop/start actions remain the only owners of runner lifecycle.
    func tickWatchdog509(){
        guard !quitting else{return}
        let now=ProcessInfo.processInfo.systemUptime
        if watchdogRestart509 {
            if now>=watchdogDeadline509{
                watchdogRestart509=false;watchdogCheck509=false
                if worker==nil && browserHelper==nil && auxiliary==nil {stopRequested=false}
                status.stringValue="Watchdog: chưa thể khởi động lại an toàn; giữ báo cáo và journal"
                append("ALLSELF_WATCHDOG_509 Hết thời gian phục hồi; không mở runner trùng hoặc gửi lại báo cáo chưa xác minh.\\n")
                refreshControls();return
            }
            guard worker==nil,browserHelper==nil,auxiliary==nil,mirrorProcess==nil,!mirrorRunning else{return}
            stopRequested=false
            if pendingDraft458 != nil {
                // Reconcile the original submit. Never discard a pending receipt.
                if !watchdogCheck509{
                    watchdogCheck509=true
                    append("ALLSELF_WATCHDOG_509 Kiểm tra lượt gửi trước khi bật lại tối ưu.\\n")
                    checkManual()
                }
                return
            }
            let input=chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines)
            if !input.isEmpty || !attachedFiles.isEmpty {
                // The automatic handoff folder is durable. Only retire the
                // exact auto-owned draft after receipt reconciliation says
                // there is no pending submit. Never delete report files.
                let marker=autoMarker480
                let owned = !marker.isEmpty && chatInput.string==autoPrompt480 && attachedFiles.count==1 &&
                    attachedFiles[0].lastPathComponent==marker+".txt" &&
                    attachedFiles[0].standardizedFileURL.deletingLastPathComponent().deletingLastPathComponent()==root.appendingPathComponent("app-chat-rounds",isDirectory:true).standardizedFileURL
                guard owned else{
                    watchdogRestart509=false;watchdogCheck509=false
                    status.stringValue="Watchdog: có nháp riêng; không tự ghi đè"
                    append("ALLSELF_WATCHDOG_509 Giữ nháp của người dùng; không tự chạy lại.\\n")
                    refreshControls();return
                }
                append("ALLSELF_WATCHDOG_509 Báo cáo cũ giữ tại "+attachedFiles[0].path+"\\n")
                chatInput.string="";attachedFiles.removeAll();updateAttachments()
            }
            watchdogRestart509=false;watchdogCheck509=false
            append("ALLSELF_WATCHDOG_509 Runner cũ đã dừng; tự bật tối ưu lại.\\n")
            start();refreshControls();return
        }
        guard autoLoop480,!stopRequested,chatWatchdog509.expired(now) else{return}
        append("ALLSELF_WATCHDOG_509 15 phút hộp chat không có nội dung mới; tự dừng tối ưu.\\n")
        stop()
        watchdogRestart509=true;watchdogDeadline509=now+120;watchdogCheck509=false
        status.stringValue="Watchdog: 15 phút không có tin mới · đang dừng để tự bật lại"
        refreshControls()
    }
    @objc func stop(){
        watchdogRestart509=false;watchdogCheck509=false
        telegramRestart484=false''')
    # A user pressing Stop (including /stop) cancels the pending restart.
    w=once(w,'startButton.isEnabled=free && !autoLoop480;resendButton.isEnabled=free && !autoLoop480','startButton.isEnabled=free && !autoLoop480 && !watchdogRestart509;resendButton.isEnabled=free && !autoLoop480 && !watchdogRestart509')
    w=once(w,'!quitting && !stopRequested && (worker != nil || browserHelper != nil || auxiliary != nil || autoLoop480)','!quitting && (watchdogRestart509 || (!stopRequested && (worker != nil || browserHelper != nil || auxiliary != nil || autoLoop480)))')
    w=once(w,'let active=autoLoop480 || autoNextScheduled480 || telegramRestart484','let active=autoLoop480 || autoNextScheduled480 || telegramRestart484 || watchdogRestart509')
    w=once(w,'let free=worker==nil && browserHelper==nil && auxiliary==nil && !manualBusy && !telegramBusy && !telegramRestart484','let free=worker==nil && browserHelper==nil && auxiliary==nil && !manualBusy && !telegramBusy && !telegramRestart484 && !watchdogRestart509')
    w=once(w,'guard !telegramRestart484,!manualBusy,browserHelper==nil','guard !telegramRestart484,!watchdogRestart509,!manualBusy,browserHelper==nil')
    # Watchdog receipt verification owns the recovery path; do not let
    # routine mirror polling launch a parallel or endless check.
    w=once(w,'if self.manualMode && state=="chat" && self.testMirrorMode.isEmpty && !self.resendMirrorMode && self.pendingDraft458 != nil','if !self.watchdogRestart509 && self.manualMode && state=="chat" && self.testMirrorMode.isEmpty && !self.resendMirrorMode && self.pendingDraft458 != nil')
    # Let the independent timer observe a stopped mirror rather than waiting
    # on a stream of new read-only helper processes during recovery.
    w=once(w,'    func pollChat(){\n        guard !quitting,','    func pollChat(){\n        guard !watchdogRestart509,!quitting,')
    return w
edit('main.swift',swift509)
# Execute the extracted production watchdog with a synthetic clock on macOS CI.
s=once(s,'    swiftc -frontend -parse "$STAGE/main.swift"',r'''    swiftc -frontend -parse "$STAGE/main.swift"
    { echo 'import Foundation'; sed -n '/BEGIN CHAT_WATCHDOG_509/,/END CHAT_WATCHDOG_509/p' "$STAGE/main.swift"; cat <<'SWIFTWATCHDOG'
var watch=ChatWatchdog509()
watch.begin(100,route:"chat-a",text:"old")
precondition(!watch.expired(999))
watch.observe(999,route:"chat-a",text:"old")
precondition(watch.expired(1000))
watch.observe(1000,route:"chat-a",text:"new partial reply")
precondition(!watch.expired(1899))
watch.observe(1899,route:"chat-b",text:"")
precondition(watch.expired(1900))
watch.observe(1900,route:"chat-b",text:"new message")
precondition(!watch.expired(2799))
precondition(watch.expired(2800))
watch.begin(2800,route:"chat-b",text:"new message")
precondition(!watch.expired(2801))
print("ALLSELF_CHAT_WATCHDOG_509_SELFTEST_OK")
SWIFTWATCHDOG
    } > "$STAGE/watchdog-test509.swift"
    swiftc "$STAGE/watchdog-test509.swift" -o "$STAGE/watchdog-test509"
    "$STAGE/watchdog-test509"''')


# 5.10: all new OMP composers share one project-scoped archive policy.
def web510(w):
    # Keep the old explicit single-chat test helpers intact. Production
    # automatic rotation must never call them (especially legacy Delete).
    w=once(w,'''def rotation_cleanup(name,t,action):
    try:return action(t)
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:
        defer_rotation_cleanup(name,e)
        return None''','''def rotation_cleanup(name,t,action):
    # Old delete/archive journals may describe a click from a previous app
    # version. Preserve the record, never resume the old destructive action.
    defer_legacy_rotation510(name)
    return None''')
    w=once(w,'''    if old and not load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'):archive_before_new(old)
    elif load(ROOT/ROTATION_ARCHIVE,{}).get('state') in ('PREPARED','CLICK_PENDING'):
        raise RuntimeError('Archive chat cũ chưa xác minh; chưa mở chat mới')''','''    for name in (ROTATION_ARCHIVE,ROTATION_DELETE):defer_legacy_rotation510(name)''')
    w=once(w,"        if load(ROOT/ROTATION_ARCHIVE,{}).get('state') in ('PREPARED','CLICK_PENDING'):t=archive_before_new(t)","        defer_legacy_rotation510(ROTATION_ARCHIVE)")
    w=once(w,"    fresh=archive_before_new(t)\n    if len(markers)>=5:","    fresh=rotation_home510(t)\n    if len(markers)>=5:")
    w=once(w,"t=prepare_new_manual('five-confirmed-turns-delete',overwrite=True)","t=prepare_new_manual('limit-retain-two-archive',overwrite=True)")
    # Explicit Chat mới no longer deletes the conversation that was open.
    a=w.index('            if key:\n                audit=ROOT/')
    b=w.index('            fresh=wait_composer(home,',a)
    w=w[:a]+'''            if key:
                apple(NAV_TAB_BG,*t,PROJECT)
                home=wait_destination(*t[:2],PROJECT)
                minimize_owned(home)
            for name in (ROTATION_ARCHIVE,ROTATION_DELETE):defer_legacy_rotation510(name)
'''+w[b:]
    w=once(w,"        else:enforce_manual_single(t)\n        log('Đã xác định tab chat thử",'''        else:enforce_manual_single(t)
        # An already-open project home can also create a new conversation on
        # its first submit. Apply the same policy before staging the message.
        if project_home(t[2]):retain_project_chats510(t)
        log('Đã xác định tab chat thử''')
    # Existing helper verifies a blank composer. Wrap its successful return
    # outside the polling retry loop so a failed archive is never replayed.
    w=once(w,'def wait_composer(t,attempts=8,background=True,overwrite=False,allow_shared=False):','def wait_composer_base510(t,attempts=8,background=True,overwrite=False,allow_shared=False):')
    w=once(w,'def bound_tab():',r'''def wait_composer(t,attempts=8,background=True,overwrite=False,allow_shared=False):
    actual=wait_composer_base510(t,attempts,background,overwrite,allow_shared)
    retain_project_chats510(actual)
    return actual

def bound_tab():''')
    w=once(w,'def bulk_project(action):',r'''# The existing bulk UI verifies exact project routes and row IDs, never
# sidebar/global chats. Count all expanded rows before mutating any of them.
PROJECT_RETAIN_DONE510=set()
def defer_legacy_rotation510(name):
    if name not in (ROTATION_ARCHIVE,ROTATION_DELETE):raise ValueError('rotation journal')
    record=load(ROOT/name,{})
    if record.get('state') in ('PREPARED','DIALOG_PENDING','CONFIRM_PENDING','CLICK_PENDING'):
        defer_rotation_cleanup(name,RuntimeError('5.10: chỉ Archive theo danh sách dự án, không chạy lại thao tác cũ'))

def rotation_home510(t):
    if not t or not (manual_route_key(t[2]) or project_home(t[2])):raise RuntimeError('Không xác minh được chat OMP')
    defer_legacy_rotation510(ROTATION_ARCHIVE)
    if project_home(t[2]):return t
    apple(NAV_TAB_BG,*t,PROJECT)
    return wait_destination(*t[:2],PROJECT)

def project_rows510(t,deadline):
    if not project_home(t[2]):raise RuntimeError('Không ở trang dự án OMP; không Archive')
    prefix=[];last=None;stable=0;pages=0
    for _ in range(240):
        if time.monotonic()>=deadline:break
        raw=bulk_js(t,'list','list')
        if raw=='PROJECT_LOADING':time.sleep(.5);continue
        d=json.loads(raw)
        if not isinstance(d,dict) or d.get('unknown'):raise RuntimeError('Danh sách có chat ngoài phạm vi OMP hoặc không xác minh được')
        if not d.get('ready'):last=None;stable=0;time.sleep(.5);continue
        rows=d.get('rows')
        more=d.get('more')
        if not isinstance(rows,list) or any(not isinstance(k,str) or not re.fullmatch(r'[a-zA-Z0-9_-]+',k) for k in rows) or len(rows)!=len(set(rows)) or type(more) is not int or more not in (0,1):
            raise RuntimeError('Danh sách chat OMP không hợp lệ; dừng Archive')
        if prefix and (len(rows)<len(prefix) or rows[:len(prefix)]!=prefix):
            # Expansion must preserve the top rows and their display order.
            # A transient shorter list is allowed to settle, not to mutate.
            last=None;stable=0;time.sleep(.5);continue
        state=(tuple(rows),more,bool(d.get('empty')))
        if state==last:stable+=1
        else:last=state;stable=1
        if stable<(2 if rows or d.get('empty') else 8):time.sleep(.5);continue
        if not more:return rows
        if pages>=40 or (prefix and rows==prefix):raise RuntimeError('Không đọc đủ các trang chat OMP')
        if bulk_js(t,'list','more')!='MORE_CLICKED':raise RuntimeError('Không xác minh được nút xem thêm')
        prefix=list(rows);pages+=1;last=None;stable=0;time.sleep(1)
    raise RuntimeError('Không đọc đủ danh sách chat OMP; không Archive theo suy đoán')

def retain_project_chats510(t):
    if not project_home(t[2]):raise RuntimeError('Không ở trang dự án OMP')
    # Each helper is one chat operation. Avoid scanning twice when
    # wait_composer and the first manual stage share the same project page.
    token=tuple(t)
    if token in PROJECT_RETAIN_DONE510:return
    deadline=time.monotonic()+3500
    original=project_rows510(t,deadline)
    keep=original[:2];expected=list(original);archived=0
    log('ALLSELF_PROJECT_RETAIN_510 Đếm '+str(len(original))+' chat · giữ '+str(len(keep))+' chat đầu · Archive '+str(max(0,len(original)-2)))
    for key in reversed(original[2:]):
        if time.monotonic()>=deadline:raise RuntimeError('Hết thời gian Archive; giữ nguyên chat mới chưa gửi')
        # Re-read after every mutation. Do not touch a newly appeared chat,
        # a reordered list or either of the two originally protected IDs.
        if key in keep or expected[-1]!=key:raise RuntimeError('Sai thứ tự Archive')
        bulk_row(t,key,'archive')
        archived+=1;expected.pop()
        current=project_rows510(t,deadline)
        if current!=expected:raise RuntimeError('Danh sách chat đổi ngoài dự kiến; dừng Archive, không gửi chat mới')
        log('ALLSELF_PROJECT_RETAIN_510 Archive UI VERIFIED '+str(archived)+'/'+str(len(original)-len(keep))+' · '+key)
    log('ALLSELF_PROJECT_RETAIN_510 Hoàn tất · giữ '+str(len(keep))+' chat · Archive '+str(archived)+' · sẵn sàng chat mới')
    PROJECT_RETAIN_DONE510.add(token)

def bulk_project(action):''')
    # Update old expectations to reflect the intentional removal of automatic
    # deletion. Direct legacy helper tests still verify their own UI guards.
    w=once(w,"delete.assert_called_once_with(old);archive.assert_not_called();op.assert_called_once()","delete.assert_not_called();archive.assert_not_called();op.assert_called_once()")
    w=once(w,"delete.assert_called_once_with(old);assert send.call_count==2;","delete.assert_not_called();assert send.call_count==2;")
    w=once(w,"patch.object(me,'archive_before_new',return_value=k) as ap,patch.object(me,'prune_other_tabs')","patch.object(me,'rotation_home510',return_value=k) as ap,patch.object(me,'prune_other_tabs')")
    w=once(w,'''        with patch.object(me,'archive_before_new',side_effect=RuntimeError('not verified')),patch.object(me,'open_window') as op:
            try:prepare_new_manual('test',t);raise AssertionError('opened before archive')
            except RuntimeError:pass
            op.assert_not_called()''','''        with patch.object(me,'open_window',return_value=home) as op,patch.object(me,'wait_composer',side_effect=RuntimeError('list not verified')):
            try:prepare_new_manual('test',t);raise AssertionError('unverified list accepted')
            except RuntimeError:pass
            op.assert_called_once()''')
    w=once(w,"nav.assert_called_once_with(NAV_TAB_BG,*old,PROJECT);delete.assert_called_once_with(home,'current','delete');","nav.assert_called_once_with(NAV_TAB_BG,*old,PROJECT);delete.assert_not_called();")
    w=once(w,"            assert load(next((ROOT/'manual-reset-history').glob('*.json')),{})['state']=='DELETED'","            assert not (ROOT/'manual-reset-history').exists()")
    w=once(w,"patch.object(me,'bulk_row',side_effect=RuntimeError('unverified delete')),patch.object(me,'wait_composer') as wait","patch.object(me,'bulk_row') as delete,patch.object(me,'wait_composer',side_effect=RuntimeError('unverified project list')) as wait")
    w=once(w,"try:explicit_chat_reset470();raise AssertionError('unverified delete accepted')","try:explicit_chat_reset470();raise AssertionError('unverified list accepted')")
    w=once(w,"            wait.assert_not_called();op.assert_not_called()\n    print('ALLSELF_RESET_470_SELFTEST_OK')","            wait.assert_called_once();delete.assert_not_called();op.assert_not_called()\n    print('ALLSELF_RESET_470_SELFTEST_OK')")
    # Legacy tests are testing composer/receipt mechanics, not the project
    # list. Isolate their real Chrome reads; run the new actual policy tests
    # separately with deterministic simulated project rows and pagination.
    # receipt478 has already installed label_probe478 in this context.
    w=once(w,"patch.object(sp,'run',side_effect=no_real_process),patch.object(me,'watch477',return_value=''),patch.object(me,'label_probe478',return_value={}):\n        selftest();","patch.object(sp,'run',side_effect=no_real_process),patch.object(me,'watch477',return_value=''),patch.object(me,'label_probe478',return_value={}),patch.object(me,'retain_project_chats510'):\n        selftest();")
    w=once(w,"    print('ALLSELF_ISOLATED_465_SELFTEST_OK')","    retention_510_selftest()\n    print('ALLSELF_ISOLATED_465_SELFTEST_OK')")
    w=once(w,"def bulk_project(action):",r'''def retention_510_selftest():
    from unittest.mock import patch
    me=sys.modules[__name__];t=('1','2',PROJECT)
    for initial in ([],['a'],['a','b'],['a','b','c','d','e']):
        rows=list(initial);expanded=[False];clicks=[]
        PROJECT_RETAIN_DONE510.clear()
        def ui(tab,key,action):
            assert tab==t
            if action=='more':expanded[0]=True;return 'MORE_CLICKED'
            assert action=='list'
            visible=rows if expanded[0] else rows[:3]
            return json.dumps(dict(rows=visible,more=int(len(rows)>3 and not expanded[0]),empty=not rows,ready=True,unknown=False))
        def archive(tab,key,action):
            assert tab==t and action=='archive' and key not in initial[:2]
            clicks.append(key);rows.remove(key);expanded[0]=False
        with patch.object(me,'bulk_js',side_effect=ui),patch.object(me,'bulk_row',side_effect=archive),patch.object(time,'sleep'):
            retain_project_chats510(t);retain_project_chats510(t)
            assert rows==initial[:2] and clicks==list(reversed(initial[2:]))
    PROJECT_RETAIN_DONE510.clear()
    with patch.object(me,'bulk_js',return_value=json.dumps(dict(rows=['a','b','c'],more=0,empty=False,ready=True,unknown=True))),patch.object(me,'bulk_row') as archive:
        try:retain_project_chats510(t);raise AssertionError('foreign row accepted')
        except RuntimeError:pass
        archive.assert_not_called()
    PROJECT_RETAIN_DONE510.clear()
    with patch.object(me,'bulk_js',side_effect=[json.dumps(dict(rows=['a','b','c'],more=0,ready=True,unknown=False))]*2+[json.dumps(dict(rows=['b','a'],more=0,ready=True,unknown=False))]*2),patch.object(me,'bulk_row') as archive,patch.object(time,'sleep'):
        try:retain_project_chats510(t);raise AssertionError('unexpected reorder accepted')
        except RuntimeError:pass
        archive.assert_called_once_with(t,'c','archive')
    PROJECT_RETAIN_DONE510.clear()
    with patch.object(me,'wait_composer_base510',return_value=t),patch.object(me,'retain_project_chats510',side_effect=RuntimeError('unknown list')) as policy:
        try:wait_composer(t);raise AssertionError('unverified composer returned')
        except RuntimeError:pass
        policy.assert_called_once_with(t)
    print('ALLSELF_PROJECT_RETAIN_510_SELFTEST_OK')

def bulk_project(action):''')
    return w
edit('web.py',web510)

def swift511(w):
    # Large project cleanup is a bounded bulk operation, not a 40s/240s
    # composer probe. The watchdog may still interrupt a stalled auto loop.
    w=once(w,'action.hasPrefix("bulk-") || action=="manual-send-files" ? 3600','action.hasPrefix("bulk-") || ["manual-send-files","manual-send","manual-new","chat-reset-470"].contains(action) ? 3600')
    w=w.replace('gửi tiếp sẽ xóa chat cũ','gửi tiếp sẽ giữ 2 chat đầu và Archive phần còn lại')
    return w
edit('main.swift',swift511)


# 5.12: owner-authorized full application update, separate from module update.
def telegram512(w):
    w=once(w,"        if text=='/menu':self.menu502();return",r'''        if text=='/menu':self.menu502();return
        if text=='/updateaso':
            self.request_app_update512(u);return
        if self.snapshot().get('updating_aso') and text not in ('/status','/version','/h','/help'):
            self.send('All Self đang chuẩn bị cập nhật; chưa thực hiện lệnh này.');return''')
    w=once(w,"    def module_command508(self,cmd):",r'''    def request_app_update512(self,u):
        d=self.snapshot()
        if d.get('app_update_abi')!=1:
            self.send('Cần cài All Self 5.12 trở lên một lần để dùng /updateaso.');return
        if d.get('updating_aso') or self.pending or self.stop_request498 is not None or (self.session/'request.json').exists():
            self.send('Đang có yêu cầu chờ xử lý; chưa cập nhật.');return
        if self.capture and self.capture.is_alive():
            self.send('Đang chụp/quay màn hình; thử lại khi hoàn tất.');return
        if self.live_thread498 and self.live_thread498.is_alive():
            self.live_cancel498.set();self.live_thread498.join(timeout=3)
            if self.live_thread498.is_alive():
                self.send('Đang dừng Live ảnh; thử /updateaso lại khi đã dừng.');return
        if not self.rtmp_stop497() or not self.stream_stop486():
            self.send('Chưa dừng được luồng video; chưa cập nhật.');return
        req=str(u.get('update_id',''))
        if not req.isdigit():return
        write(self.session/'request.json',{'id':req,'text':'/updateaso','command':'updateaso','epoch':time.time()})
        self.pending=(req,time.monotonic())
        self.send('Đã yêu cầu All Self dừng an toàn và cập nhật từ GitHub. Bot sẽ mất kết nối tạm thời khi ứng dụng thoát.')
    def app_update_result512(self):
        p=self.root/'updateaso-result512.json';d=read(p,{})
        if self.owner is not None and isinstance(d,dict) and d.get('owner')==self.owner and d.get('token_id')==self.token_id and isinstance(d.get('message'),str):
            self.send(d['message'][:500]);p.unlink(missing_ok=True)
    def module_command508(self,cmd):''')
    w=once(w,"        self.stop_tick498()\n        if self.pending:","        self.stop_tick498()\n        self.app_update_result512()\n        if self.pending:")
    w=once(w,"('Nạp lại','reload'),('Quay lui','rollback')]]","('Nạp lại','reload'),('Quay lui','rollback')],[('Cập nhật toàn bộ All Self','updateaso')]]")
    w=once(w,r'\n/h – hướng dẫn',r'\n/h – hướng dẫn\n/updateaso – dừng an toàn, cập nhật toàn bộ All Self từ GitHub và mở lại app')
    at=w.index("if __name__=='__main__':")
    w=w[:at]+r'''
def app_version_tuple512(value):
    if not isinstance(value,str) or not re.fullmatch(r'[0-9]+(?:\.[0-9]+){1,3}',value):raise ValueError('version')
    return tuple(int(x) for x in value.split('.'))
def app_update_target512(data):
    m=re.search(rb'(?m)^# All Self Web updater ([0-9]+(?:\.[0-9]+){1,3})\.',data)
    if not m:raise ValueError('version header')
    return m[1].decode()
def app_update_worker512(root,pid):
    import fcntl,plistlib
    os.umask(0o077)
    with contextlib.suppress(OSError):os.setsid()
    app=pathlib.Path.home()/'Applications'/'All Self Web.app'
    log=root/'updateaso512.log'
    owner=read(root/'owner.json',{})
    def result(message):
        write(root/'updateaso-result512.json',{'owner':owner.get('owner'),'token_id':owner.get('token_id'),'message':message})
    def running():
        return subprocess.run(['/usr/bin/pgrep','-x','AllSelfWeb'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0
    def reopen():
        if app.is_dir() and not running():subprocess.run(['/usr/bin/open',str(app)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    lock=os.open(root/'updateaso512.lock',os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
    try:
        try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:return 1
        deadline=time.monotonic()+45
        while time.monotonic()<deadline:
            try:os.kill(pid,0)
            except ProcessLookupError:break
            time.sleep(.3)
        else:
            result('All Self: chưa thoát được app cũ; không cập nhật.');return 1
        if running():
            result('All Self: còn app đang chạy; không cập nhật để tránh ghi đè.');return 1
        phase='kiểm tra phiên bản'
        try:
            if app.is_symlink() or not app.is_dir():raise RuntimeError('invalid app')
            current=str(plistlib.loads((app/'Contents/Info.plist').read_bytes())['CFBundleShortVersionString'])
            with tempfile.TemporaryDirectory(prefix='allself-update512-') as td,open(log,'wb') as output:
                t=pathlib.Path(td)
                def run(args,timeout=900):
                    subprocess.run([str(x) for x in args],stdin=subprocess.DEVNULL,stdout=output,stderr=subprocess.STDOUT,timeout=timeout,check=True)
                line=subprocess.run(['/usr/bin/git','ls-remote','--exit-code','https://github.com/trisanghy/open-media-player.git','refs/heads/tools/allself-web'],stdout=subprocess.PIPE,stderr=output,timeout=30,check=True).stdout.decode().strip().split()
                if len(line)!=2 or line[1]!='refs/heads/tools/allself-web' or not re.fullmatch(r'[0-9a-f]{40}',line[0]):raise ValueError('source')
                sha=line[0]
                files={'base/Install_AllSelf_V2_OMP_LocalAI_V4.56.command':'base.command','base/Fix_AllSelf_V4.57.command':'patch.command','update.command':'update.command'}
                phase='tải bộ cài'
                for source,name in files.items():
                    run(['/usr/bin/curl','--proto','=https','--proto-redir','=https','-fsSL','--retry','2','--connect-timeout','15','--max-time','120','https://raw.githubusercontent.com/trisanghy/open-media-player/'+sha+'/tools/allself/'+source,'-o',t/name],180)
                    run(['/bin/bash','-n',t/name],20)
                version=app_update_target512((t/'update.command').read_bytes())
                if app_version_tuple512(version)<=app_version_tuple512(current):
                    result('All Self '+current+' đã là bản mới nhất hoặc mới hơn GitHub. Không cài đè.');reopen();return 0
                phase='kiểm thử bộ cài'
                run(['/bin/bash',t/'patch.command',t/'base.command','--build-only'])
                run(['/bin/bash',t/'update.command',pathlib.Path.home()/'Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.57.command','--build-only'])
                installer=pathlib.Path.home()/('Downloads/Install_AllSelf_V2_OMP_LocalAI_V'+version+'.command')
                if installer.is_symlink() or not installer.is_file():raise RuntimeError('missing installer')
                staged=t/'verified-install.command';shutil.copyfile(installer,staged)
                # Keep a separate complete backup on the same volume. Existing
                # installer also creates its own normal backup before replacing.
                phase='sao lưu ứng dụng'
                with tempfile.TemporaryDirectory(prefix='.aso-backup512-',dir=app.parent) as bd:
                    backup=pathlib.Path(bd)/'old.app'
                    run(['/usr/bin/ditto',app,backup],120)
                    phase='cài đặt'
                    try:
                        if running():raise RuntimeError('app reopened')
                        run(['/bin/bash',staged],1200)
                        installed=str(plistlib.loads((app/'Contents/Info.plist').read_bytes())['CFBundleShortVersionString'])
                        if installed!=version:raise RuntimeError('version mismatch')
                        run(['/usr/bin/codesign','--verify','--strict',app],30)
                    except Exception:
                        # Do not overwrite a running application. Keep the
                        # normal install backup intact as an extra recovery path.
                        if not running():
                            if app.exists():shutil.rmtree(app)
                            shutil.copytree(backup,app,symlinks=True)
                        raise
                result('All Self đã cập nhật '+current+' → '+version+' · Git '+sha[:8]+'. App đã được cài lại; tối ưu không tự chạy lại.')
                reopen();return 0
        except Exception:
            result('All Self cập nhật không thành công ở bước '+phase+'. Kiểm tra updateaso512.log; sẽ mở lại app hiện có nếu an toàn.')
            reopen();return 1
    finally:os.close(lock)
'''+w[at:]
    w=once(w,"    if sys.argv[1:]==['selftest']:selftest()","    if sys.argv[1:]==['selftest']:selftest()\n    elif len(sys.argv)==4 and sys.argv[1]=='app-update512':sys.exit(app_update_worker512(pathlib.Path(sys.argv[2]),int(sys.argv[3])))")
    w=once(w,"        assert 'update' in MENU_ACTIONS502 and 'rollback' in MENU_ACTIONS502",r'''        assert 'update' in MENU_ACTIONS502 and 'rollback' in MENU_ACTIONS502 and 'updateaso' in MENU_ACTIONS502
        assert app_update_target512(b'# All Self Web updater 5.12. test')=='5.12'
        assert app_version_tuple512('5.12')>app_version_tuple512('5.9')
        saved=b.pending;b.pending=None
        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'app_update_abi':1}):
            req=session/'request.json';req.unlink(missing_ok=True)
            b.handle(msg(7,'/updateaso'));b.handle(msg(8,'/updateaso','group'));assert not req.exists()
            b.handle(msg(8,'/updateaso',n=992));assert read(req,{})['command']=='updateaso'
            req.unlink();b.pending=saved''')
    return w
edit('telegram_bot.py',telegram512)

def swift512(w):
    w=once(w,'    var watchdogRestart509=false','    var asoUpdatePending512=false\n    var asoUpdateDeadline512:TimeInterval=0\n    var watchdogRestart509=false')
    w=once(w,'    @objc func stop(){\n        watchdogRestart509=false;watchdogCheck509=false','    @objc func stop(){\n        asoUpdatePending512=false\n        watchdogRestart509=false;watchdogCheck509=false')
    w=once(w,'        guard !autoLoop480,!watchdogRestart509,worker==nil','        guard !autoLoop480,!asoUpdatePending512,!watchdogRestart509,worker==nil')
    w=once(w,'        guard !watchdogRestart509,!quitting,','        guard !asoUpdatePending512,!watchdogRestart509,!quitting,')
    w=once(w,'    func telegramTick(){',r'''    func tickASOUpdate512(){
        guard asoUpdatePending512,!quitting else{return}
        let now=ProcessInfo.processInfo.systemUptime
        func fail(_ message:String){
            asoUpdatePending512=false
            status.stringValue=message;append(message+"\n");refreshControls()
            let owner=telegramRead(telegramRoot.appendingPathComponent("owner.json"))
            if let id=owner["owner"],let tokenID=owner["token_id"]{
                try? telegramWrite(["owner":id,"token_id":tokenID,"message":message],to:telegramRoot.appendingPathComponent("updateaso-result512.json"))
            }
        }
        guard now<asoUpdateDeadline512 else{fail("All Self: runner chưa dừng an toàn; hủy cập nhật.");return}
        guard worker==nil,browserHelper==nil,auxiliary==nil,mirrorProcess==nil,!mirrorRunning,!manualBusy,!telegramBusy else{return}
        guard pendingDraft458==nil,attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{fail("All Self: có nháp hoặc lượt gửi chưa xác minh; hủy cập nhật.");return}
        let p=Process()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/nohup")
        p.arguments=[py,resources.appendingPathComponent("telegram_bot.py").path,"app-update512",telegramRoot.path,String(ProcessInfo.processInfo.processIdentifier)]
        p.standardInput=FileHandle.nullDevice;p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
        do{
            try p.run()
            asoUpdatePending512=false
            append("ALLSELF_UPDATEASO_512 Đã bàn giao bộ cập nhật, thoát app an toàn.\n")
            NSApp.terminate(nil)
        }catch{fail("All Self: không khởi động được bộ cập nhật; giữ nguyên app.")}
    }
    func telegramTick(){''')
    w=once(w,'        guard !quitting,telegramProcess?.isRunning==true,let session=telegramSession else{return}','        guard !quitting,telegramProcess?.isRunning==true,let session=telegramSession else{return}\n        tickASOUpdate512();if quitting{return}')
    w=once(w,'let snapshot:[String:Any]=["epoch":now,','let snapshot:[String:Any]=["app_update_abi":1,"updating_aso":asoUpdatePending512,"epoch":now,')
    w=once(w,'        if command=="limit" {',r'''        if command=="updateaso" {
            guard !asoUpdatePending512,!manualBusy,!telegramBusy,pendingDraft458==nil,attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                reply("Chưa cập nhật: có nháp, yêu cầu đang xử lý hoặc lượt gửi chưa xác minh.");return
            }
            guard worker==nil || autoLoop480 else{reply("Runner không thuộc tối ưu tự động; hãy dừng trước.");return}
            stop()
            asoUpdatePending512=true;asoUpdateDeadline512=ProcessInfo.processInfo.systemUptime+120
            reply("Đã nhận /updateaso. Đang dừng runner an toàn, sau đó tự thoát, kiểm thử và cài bản GitHub.")
            status.stringValue="Đang chuẩn bị cập nhật All Self";refreshControls();return
        }
        if asoUpdatePending512 {reply("All Self đang cập nhật.");return}
        if command=="limit" {''')
    return w
edit('main.swift',swift512)


# 5.15: older CPython file tokenizers can reject valid UTF-8 when a
# multi-byte character straddles their input buffer (bpo-34979/38755).
# Keep the exact help text, but never put it on one long physical line.
def telegram515(w):
    import ast
    w=once(w,'#!/usr/bin/env python3\n','#!/usr/bin/env python3\n# -*- coding: utf-8 -*-\n')
    matches=list(re.finditer(r"(?m)^([ \t]+)self\.send\(('All Self\\n/h.*')\);return$",w))
    if len(matches)!=1:raise SystemExit('Không khớp dòng hướng dẫn Telegram 5.15')
    m=matches[0];indent=m[1];value=ast.literal_eval(m[2])
    parts=value.splitlines(keepends=True)
    replacement=indent+'self.send(\n'+''.join(indent+'    '+ascii(part)+'\n' for part in parts)+indent+');return'
    assert ast.literal_eval('('+''.join(ascii(part) for part in parts)+')')==value
    assert max(len(line.encode('utf-8')) for line in replacement.splitlines())<1024
    return w[:m.start()]+replacement+w[m.end():]
edit('telegram_bot.py',telegram515)
# Verify direct file execution with Apple's Python as well as the selected
# Python. compile(bytes) and py_compile alone do not exercise the old file
# tokenizer, so keep the actual subprocess invocation.
s=once(s,'if [ "${1:-}" = --selftest ]; then\n'.replace('\\$','$'),r'''if [ "${1:-}" = --selftest ]; then
  if [ "$(uname -s)" = Darwin ] && [ -x /usr/bin/python3 ] && [ "$PY" != /usr/bin/python3 ]; then
    /usr/bin/python3 --version
    /usr/bin/python3 "$STAGE/telegram_bot.py" selftest
    echo ALLSELF_SYSTEM_PYTHON_515_SELFTEST_OK
  fi'''.replace('\\$','$')+'\n')

# 5.16: a manual UI action owns the next chat operation, not the auto ACK.
# Keep the kernel locks and the same-payload receipt/deduplication policy.
def web516(w):
    w=once(w,'''            if rec and (rec.get('prompt')!=prompt or (target and not same_manual_chat(target,rec))):
                raise RuntimeError('Có lượt gửi khác chưa xác minh; giữ nguyên báo cáo và kiểm tra lượt trước.')''','''            # Report is a new explicit payload. The common manual-send path
            # below reconciles or defers a different old receipt, and still
            # blocks an identical unconfirmed submit.''')
    return w
edit('web.py',web516)

def swift516(w):
    # The job launcher rejects timeouts above 600 seconds before Chrome runs.
    w=once(w,'action.hasPrefix("bulk-") || ["manual-send-files","manual-send","manual-new","chat-reset-470"].contains(action) ? 3600','action.hasPrefix("bulk-") || ["manual-send-files","manual-send","manual-new","chat-reset-470"].contains(action) ? 600')
    w=once(w,'resendButton.isEnabled=free && !autoLoop480 && !watchdogRestart509','resendButton.isEnabled=free && !watchdogRestart509')
    w=once(w,'    @objc func resetChat470(){runBrowser("chat-reset-470",text:"",manual:true){rc,_ in if rc==0{self.pendingDraft458=nil}}}',r'''    // Stop only the automatic continuation; leave reports and receipts on disk.
    // A running benchmark or an active Chrome delivery still owns its lock.
    func leaveAutoWait516(){
        guard worker==nil else{return}
        if autoLoop480 || autoNextScheduled480 {
            autoLoop480=false;autoNextScheduled480=false
            autoAccepted480=false;autoMarker480="";autoPrompt480=""
            append("ALLSELF_MANUAL_516 Thao tác tay: bỏ chờ ACK tự động; giữ báo cáo và journal.\n")
            refreshControls()
        }
    }
    @objc func resetChat470(){
        guard !quitting,!asoUpdatePending512,worker==nil,browserHelper==nil,auxiliary==nil else{chatStatus.stringValue="Chrome đang xử lý tác vụ; thử Chat mới khi tác vụ kết thúc.";return}
        leaveAutoWait516()
        runBrowser("chat-reset-470",text:"",manual:true){rc,_ in
            if rc==0{self.pendingDraft458=nil;self.nextCheck458=Double.greatestFiniteMagnitude}
        }
    }''')
    w=once(w,'        if let sent=pendingDraft458,sent.text==text && sent.files==files{checkManual();return}',r'''        // The automatic handoff uses the same button. Do not cancel its
        // first submission or safe retry. A new user message supersedes ACK wait.
        if autoLoop480 && (autoAccepted480 || text != autoPrompt480) {leaveAutoWait516()}
        if let sent=pendingDraft458,sent.text==text && sent.files==files{checkManual();return}''')
    w=once(w,'        guard !quitting,worker==nil,browserHelper==nil,auxiliary==nil,pendingDraft458==nil else{chatStatus.stringValue="Có tác vụ đang chạy hoặc lượt gửi chưa xác minh";return}', '        guard !quitting,!asoUpdatePending512,worker==nil,browserHelper==nil,auxiliary==nil else{chatStatus.stringValue="Có tác vụ đang chạy; chưa gửi báo cáo";return}')
    w=once(w,'        runBrowser("report-draft-475",text:"",manual:true){rc,result in','        leaveAutoWait516()\n        runBrowser("report-draft-475",text:"",manual:true){rc,result in')
    w=once(w,'self.attachedFiles.isEmpty,self.pendingDraft458==nil else{self.chatStatus.stringValue="Giữ nháp hiện tại; chưa gửi báo cáo";return}','self.attachedFiles.isEmpty else{self.chatStatus.stringValue="Giữ nháp hiện tại; chưa gửi báo cáo";return}')
    w=once(w,'guard !quitting,!stopRequested,!telegramRestart484,browserHelper==nil,auxiliary==nil,!manualBusy,!telegramBusy,pendingDraft458==nil,','guard !quitting,!stopRequested,!telegramRestart484,!asoUpdatePending512,browserHelper==nil,auxiliary==nil,!manualBusy,!telegramBusy,')
    w=once(w,'''        guard worker != nil ? autoLoop480 : !autoLoop480 else {
            return "Chưa gửi log: vòng đang chờ bàn giao hoặc ACK. Thử lại sau."
        }''','''        guard worker == nil || autoLoop480 else {
            return "Chưa gửi log: runner khác đang hoạt động."
        }
        leaveAutoWait516()''')
    return w
edit('main.swift',swift516)

# 5.17: Telegram priority inbox and media bridge.
def telegram517(w):
    w=once(w,"    def handle(self,u):\n","    # Private owner-scoped durable FIFO. A claimed delivery is never replayed.\n    def ingress_available517(self):\n        d=read(self.session/'snapshot.json',{})\n        return isinstance(d,dict) and d.get('telegram_ingress_abi')==1\n    def inbox517(self):\n        base=self.root/'inbox517'\n        if base.is_symlink():raise BotError('Th\u01b0 m\u1ee5c nh\u1eadn Telegram kh\u00f4ng h\u1ee3p l\u1ec7.')\n        base.mkdir(mode=0o700,exist_ok=True)\n        p=base/(self.token_id+'-'+str(self.owner))\n        if p.is_symlink():raise BotError('Th\u01b0 m\u1ee5c nh\u1eadn Telegram kh\u00f4ng h\u1ee3p l\u1ec7.')\n        p.mkdir(mode=0o700,exist_ok=True)\n        return p\n    def ingress_rows517(self):\n        rows=[]\n        for p in self.inbox517().iterdir():\n            if not p.name.isdigit() or p.is_symlink() or not p.is_dir():continue\n            d=read(p/'entry.json',{})\n            if isinstance(d,dict) and d.get('id')==p.name:rows.append((p,d))\n        return sorted(rows,key=lambda x:int(x[0].name))\n    def download517(self,media,folder,photo):\n        limit=20*1024*1024\n        size=media.get('file_size',0)\n        fid=media.get('file_id')\n        if not isinstance(fid,str) or not fid or len(fid)>512 or type(size) is not int or not 0<=size<=limit:\n            raise BotError('T\u1ec7p kh\u00f4ng h\u1ee3p l\u1ec7 ho\u1eb7c v\u01b0\u1ee3t 20 MB.')\n        meta=self.call('getFile',{'file_id':fid})\n        remote=meta.get('file_path','') if isinstance(meta,dict) else ''\n        if not isinstance(remote,str) or not re.fullmatch(r'[A-Za-z0-9_./-]{1,512}',remote) or remote.startswith('/') or '..' in remote.split('/'):\n            raise BotError('Telegram ch\u01b0a cung c\u1ea5p \u0111\u01b0\u1eddng d\u1eabn t\u1ea3i h\u1ee3p l\u1ec7.')\n        remote_size=meta.get('file_size',0)\n        if type(remote_size) is not int or not 0<=remote_size<=limit:raise BotError('T\u1ec7p v\u01b0\u1ee3t 20 MB.')\n        name='photo.jpg' if photo else str(media.get('file_name') or 'document')\n        name=name.replace('\\\\','/').split('/')[-1]\n        name=re.sub(r'[\\x00-\\x1f\\x7f:]', '_',name).strip(' .')\n        if not name or name in ('entry.json','payload.part'):name='document'\n        if len(name.encode('utf-8'))>180:name='document'+pathlib.Path(name).suffix[:16]\n        path=folder/name\n        try:\n            request=urllib.request.Request('https://api.telegram.org/file/bot'+self.token+'/'+remote)\n            with OPENER.open(request,timeout=30) as response, path.open('xb') as out:\n                count=0\n                while True:\n                    chunk=response.read(65536)\n                    if not chunk:break\n                    count+=len(chunk)\n                    if count>limit:raise BotError('T\u1ec7p v\u01b0\u1ee3t 20 MB.')\n                    out.write(chunk)\n            if not count or (remote_size and count!=remote_size) or (size and count!=size):\n                raise BotError('T\u1ea3i t\u1ec7p ch\u01b0a \u0111\u1ea7y \u0111\u1ee7.')\n        except (OSError,ValueError,BotError):\n            path.unlink(missing_ok=True)\n            raise BotError('Kh\u00f4ng t\u1ea3i \u0111\u01b0\u1ee3c t\u1ec7p Telegram ho\u1eb7c t\u1ec7p qu\u00e1 l\u1edbn.') from None\n        return str(path)\n    def enqueue517(self,u,text,media=None,photo=False):\n        rid=str(u.get('update_id',''))\n        if not rid.isdigit() or len(rid)>20:return\n        if len(text)>12000:self.send('Tin nh\u1eafn v\u01b0\u1ee3t 12.000 k\u00fd t\u1ef1.');return\n        folder=self.inbox517()/rid\n        if folder.exists() or folder.is_symlink():\n            self.send('Tin n\u00e0y \u0111\u00e3 \u0111\u01b0\u1ee3c ti\u1ebfp nh\u1eadn tr\u01b0\u1edbc \u0111\u00f3; kh\u00f4ng g\u1eedi tr\u00f9ng.');return\n        rows=self.ingress_rows517()\n        if sum(d.get('state') in ('queued','claimed') for _,d in rows)>=32:\n            self.send('H\u00e0ng \u0111\u1ee3i \u0111\u00e3 c\u00f3 32 tin; h\u00e3y th\u1eed l\u1ea1i sau.');return\n        retained=0\n        for p,d in rows:\n            for child in p.iterdir():\n                if child.name!='entry.json' and not child.is_symlink() and child.is_file():retained+=child.stat().st_size\n        if media and retained>236*1024*1024:\n            self.send('Kho t\u1ec7p Telegram tr\u00ean Mac g\u1ea7n \u0111\u1ea7y (256 MB); c\u1ea7n ki\u1ec3m tra t\u1ec7p c\u0169.');return\n        folder.mkdir(mode=0o700)\n        try:\n            files=[self.download517(media,folder,photo)] if media else []\n            if not text:text='H\u00e3y xem t\u1ec7p \u0111\u00ednh k\u00e8m n\u00e0y.'\n            write(folder/'entry.json',dict(id=rid,text=text,files=files,command='text',ingress_abi=1,state='queued',created=time.time()))\n        except (OSError,ValueError,BotError) as e:\n            shutil.rmtree(folder,ignore_errors=True)\n            self.send(str(e) if isinstance(e,BotError) else 'Kh\u00f4ng l\u01b0u \u0111\u01b0\u1ee3c tin Telegram tr\u00ean Mac.')\n            return\n        self.pump517()\n        self.send('\u0110\u00e3 l\u01b0u '+('\u1ea3nh/t\u1ec7p v\u00e0 ch\u00fa th\u00edch' if files else 'tin nh\u1eafn')+' v\u00e0o h\u00e0ng \u0111\u1ee3i \u01b0u ti\u00ean; kh\u00f4ng c\u1ea7n g\u1eedi l\u1ea1i.')\n    def finish517(self,rid,message):\n        if self.owner is None or not rid.isdigit():return\n        p=self.inbox517()/rid\n        if p.is_symlink():return\n        d=read(p/'entry.json',{})\n        if not isinstance(d,dict) or d.get('state')!='claimed':return\n        verified=message.startswith('\u0110\u00e3 g\u1eedi v\u00e0 x\u00e1c minh')\n        d['state']='verified' if verified else 'unknown'\n        d['finished']=time.time();write(p/'entry.json',d)\n        if verified:\n            for name in d.get('files',[]):\n                q=pathlib.Path(name)\n                if q.parent==p and not q.is_symlink():q.unlink(missing_ok=True)\n    def pump517(self):\n        if self.owner is None or not self.ingress_available517():return\n        rows=self.ingress_rows517()\n        # The app consults this heartbeat only while the bot is running.\n        # A request already written to request.json remains independently visible.\n        write(self.session/'ingress-priority517.json',{'epoch':time.time(),'count':sum(d.get('state') in ('queued','claimed') for _,d in rows)})\n        if self.pending:return\n        fresh=self.snapshot()\n        if not fresh or fresh.get('updating_aso'):return\n        request=self.session/'request.json';result=self.session/'result.json'\n        for p,d in rows:\n            if d.get('state')!='claimed':continue\n            rid=d['id']\n            if d.get('session')==str(self.session) and (read(request,{}).get('id')==rid or read(result,{}).get('id')==rid or time.time()-d.get('claimed',0)<650):\n                self.pending=(rid,time.monotonic());return\n            d['state']='unknown';write(p/'entry.json',d)\n            self.send('M\u1ed9t tin Telegram c\u0169 ch\u01b0a x\u00e1c minh; gi\u1eef b\u1ea3n l\u01b0u, kh\u00f4ng t\u1ef1 g\u1eedi l\u1ea1i.')\n        if request.exists():return\n        for p,d in rows:\n            if d.get('state')!='queued':continue\n            d.update(state='claimed',claimed=time.time(),session=str(self.session))\n            write(p/'entry.json',d)\n            payload={k:d[k] for k in ('id','text','files','command','ingress_abi')}\n            payload['epoch']=time.time()\n            write(request,payload)\n            self.pending=(d['id'],time.monotonic())\n            return\n    def handle(self,u):\n")
    w=once(w,"text=m.get('text','')","text=m.get('text') or m.get('caption','')")
    w=once(w,"        if not text:return\n        if self.owner is None:","        if not text and not (m.get('photo') or m.get('document')):return\n        if self.owner is None:")
    w=once(w,"        if uid!=self.owner:return\n        if text=='/menu':","        if uid!=self.owner:return\n        if m.get('photo') or m.get('document'):\n            if not self.ingress_available517():self.send('C\u1ea7n c\u1eadp nh\u1eadt All Self 5.17 b\u1eb1ng /updateaso \u0111\u1ec3 nh\u1eadn \u1ea3nh v\u00e0 t\u1ec7p.');return\n            photos=m.get('photo')\n            photo=isinstance(photos,list) and bool(photos)\n            media=photos[-1] if photo else m.get('document')\n            if isinstance(media,dict):self.enqueue517(u,text,media,photo)\n            return\n        if text=='/menu':")
    w=once(w,"        if not d or self.pending or (command=='text' and (not d.get('free') or d.get('busy'))):","        if command=='text' and self.ingress_available517():\n            if text:self.enqueue517(u,text)\n            return\n        if not d or self.pending or (command=='text' and (not d.get('free') or d.get('busy'))):")
    w=once(w,"                p.unlink(missing_ok=True);self.pending=None;self.send(d.get('message','\u0110\u00e3 x\u1eed l\u00fd y\u00eau c\u1ea7u.'))\n            elif time.monotonic()-started>150:self.pending=None;self.send('H\u1ebft th\u1eddi gian x\u00e1c minh g\u1eedi. Kh\u00f4ng t\u1ef1 g\u1eedi l\u1ea1i; ki\u1ec3m tra /chat.')","                message=d.get('message','\u0110\u00e3 x\u1eed l\u00fd y\u00eau c\u1ea7u.')\n                self.finish517(req,message)\n                p.unlink(missing_ok=True);self.pending=None;self.send(message)\n            else:\n                queued=self.ingress_available517() and any(x.get('id')==req and x.get('state')=='claimed' for _,x in self.ingress_rows517())\n                waiting=queued and read(self.session/'request.json',{}).get('id')==req\n                if not waiting and time.monotonic()-started>(650 if queued else 150):\n                    self.finish517(req,'unknown');self.pending=None\n                    self.send('H\u1ebft th\u1eddi gian x\u00e1c minh g\u1eedi. Kh\u00f4ng t\u1ef1 g\u1eedi l\u1ea1i; ki\u1ec3m tra /chat.')\n        self.pump517()")
    w=once(w,"def selftest():\n    import tempfile","def ingress517_selftest():\n    from unittest.mock import patch\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        sent=[];b=Bot(root,session,lambda m,p=None:sent.append((m,p)));b.owner=8\n        write(session/'snapshot.json',{'epoch':time.time(),'telegram_ingress_abi':1,'free':False,'busy':True,'worker':True})\n        def msg(n,text='',uid=8,kind='private',**extra):\n            return {'update_id':n,'message':dict(chat={'type':kind,'id':uid},**{'from':{'id':uid}},text=text,**extra)}\n        b.handle(msg(1,'wrong',uid=7));assert not (session/'request.json').exists()\n        b.handle(msg(2,'first'));assert read(session/'request.json')['text']=='first'\n        b.handle(msg(3,'second'));assert read(session/'request.json')['id']=='2'\n        assert read(session/'ingress-priority517.json')['count']==2\n        assert not (session/'stop-request498.json').exists()\n        b.handle(msg(3,'second'));assert len(b.ingress_rows517())==2\n        b.pending=('2',time.monotonic()-700);b.tick();assert b.pending[0]=='2'\n        (session/'request.json').unlink();write(session/'result.json',{'id':'2','message':'\u0110\u00e3 g\u1eedi v\u00e0 x\u00e1c minh tin nh\u1eafn tr\u00ean Chrome.'})\n        b.tick();assert read(session/'request.json')['id']=='3'\n        (session/'request.json').unlink();write(session/'result.json',{'id':'3','message':'unknown'})\n        b.tick();assert not b.pending and [d['state'] for _,d in b.ingress_rows517()]==['verified','unknown']\n        def fake(media,folder,photo):\n            q=folder/('photo.jpg' if photo else 'note.txt');q.write_bytes(b'abc');return str(q)\n        with patch.object(b,'download517',side_effect=fake):\n            b.handle(msg(4,photo=[{'file_id':'x'}],caption='\u1ea3nh'))\n            req=read(session/'request.json');assert req['text']=='\u1ea3nh' and pathlib.Path(req['files'][0]).read_bytes()==b'abc'\n            b.handle(msg(5,document={'file_id':'y'}))\n            b.handle(msg(6,document={'file_id':'z'},kind='group'))\n            assert len(b.ingress_rows517())==4\n        (session/'request.json').unlink();write(session/'result.json',{'id':'4','message':'\u0110\u00e3 g\u1eedi v\u00e0 x\u00e1c minh tin nh\u1eafn tr\u00ean Chrome.'})\n        b.tick();assert not pathlib.Path(req['files'][0]).exists()\n        assert read(session/'request.json')['text']=='H\u00e3y xem t\u1ec7p \u0111\u00ednh k\u00e8m n\u00e0y.'\n        # Restarted module adopts the already-claimed request, never submits it twice.\n        c=Bot(root,session,lambda m,p=None:None);c.owner=8;c.pump517()\n        assert c.pending[0]=='5' and read(session/'request.json')['id']=='5'\n        with patch.object(b,'call',return_value={'file_path':'../bad'}):\n            try:b.download517({'file_id':'x'},root,False);raise AssertionError('unsafe path')\n            except BotError:pass\n        try:b.download517({'file_id':'x','file_size':21*1024*1024},root,False);raise AssertionError('oversize')\n        except BotError:pass\n    print('ALLSELF_TELEGRAM_INGRESS_517_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest()\n    import tempfile")
    w=once(w,"                "+ascii("G\u1eedi v\u0103n b\u1ea3n t\u1ef1 do \u0111\u1ec3 chat ChatGPT.\n"),"                "+ascii("G\u1eedi v\u0103n b\u1ea3n, \u1ea3nh ho\u1eb7c t\u00e0i li\u1ec7u (20 MB/t\u1ec7p) \u0111\u1ec3 chat ChatGPT.\n"))
    w=once(w,'MODULE_VERSION508="1.0.0"','MODULE_VERSION508="1.0.5"')
    return w
edit('telegram_bot.py',telegram517)

def swift517(w):
    w=once(w,'let snapshot:[String:Any]=["app_update_abi":1,','let snapshot:[String:Any]=["telegram_ingress_abi":1,"app_update_abi":1,')
    w=once(w,'        // Claim once before dispatch. Never replay a request after app restart.',r'''        let ingress517=req["ingress_abi"] as? Int==1 && req["command"] as? String=="text"
        if ingress517 {
            // Preserve the active benchmark and its automatic ACK state.
            // A queued Telegram request is claimed only after the worker and
            // current Chrome operation finish naturally. Never call stop().
            guard !asoUpdatePending512,worker==nil,browserHelper==nil,auxiliary==nil,!telegramBusy,!manualBusy else{return}
        }
        // Claim once before dispatch. Never replay a request after app restart.''')
    w=once(w,'abs(now-epoch)<30,!text.trimmingCharacters','(ingress517 || abs(now-epoch)<30),!text.trimmingCharacters')
    w=once(w,'        guard command=="text",free else{reply("All Self đang bận. Tin nhắn chưa gửi; thử lại sau khi runner dừng.");return}','        guard command=="text",ingress517 || free else{reply("All Self đang bận. Tin nhắn chưa gửi; thử lại sau khi runner dừng.");return}')
    w=once(w,'        guard attachedFiles.isEmpty && chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{reply("All Self đang có bản nháp trên Mac. Chưa gửi tin Telegram để bảo toàn bản nháp.");return}',r'''        guard ingress517 || (attachedFiles.isEmpty && chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) else{reply("All Self đang có bản nháp trên Mac. Chưa gửi tin Telegram để bảo toàn bản nháp.");return}
        // Use a direct payload; never replace the local composer or attachments.
        var telegramAction517="manual-send",telegramPayload517=text
        if ingress517 {
            guard let files=req["files"] as? [String],files.count<=1 else{reply("Tệp Telegram không hợp lệ; chưa gửi.");return}
            let inbox=telegramRoot.appendingPathComponent("inbox517",isDirectory:true).standardizedFileURL
            for path in files {
                let u=URL(fileURLWithPath:path).standardizedFileURL
                let ownerFolder=u.deletingLastPathComponent().deletingLastPathComponent()
                guard ownerFolder.deletingLastPathComponent().path==inbox.path,
                      u.deletingLastPathComponent().lastPathComponent==rid,
                      u.resolvingSymlinksInPath().path==u.path,
                      let v=try? u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
                      v.isRegularFile==true,let size=v.fileSize,size>0,size<=20*1024*1024 else{
                    reply("Tệp Telegram chưa xác minh hoặc vượt 20 MB; chưa gửi.");return
                }
            }
            if !files.isEmpty {
                guard let data=try? JSONSerialization.data(withJSONObject:["text":text,"files":files]),
                      let payload=String(data:data,encoding:.utf8) else{reply("Không tạo được yêu cầu tệp.");return}
                telegramAction517="manual-send-files";telegramPayload517=payload
            }
        }''')
    w=once(w,'        telegramLiveAt=0\n        runBrowser("manual-send",text:text,manual:true){rc,result in','        telegramLiveAt=0\n        runBrowser(telegramAction517,text:telegramPayload517,manual:true){rc,result in')
    # Delay only the next automatic handoff/round, not the running worker.
    w=once(w,'    func loadAutoReport480(_ folder:URL){',r'''    func telegramPriority517()->Bool{
        guard telegramProcess?.isRunning==true,let session=telegramSession else{return false}
        let req=telegramRead(session.appendingPathComponent("request.json"))
        if req["ingress_abi"] as? Int==1 {return true}
        let p=telegramRead(session.appendingPathComponent("ingress-priority517.json"))
        guard let epoch=p["epoch"] as? Double,abs(Date().timeIntervalSince1970-epoch)<30 else{return false}
        return (p["count"] as? Int ?? 0)>0
    }
    func loadAutoReport480(_ folder:URL){''')
    w=once(w,'        if browserHelper != nil || auxiliary != nil {\n            DispatchQueue.main.asyncAfter(deadline:.now()+1){self.loadAutoReport480(folder)}','        if browserHelper != nil || auxiliary != nil || telegramPriority517() {\n            DispatchQueue.main.asyncAfter(deadline:.now()+1){self.loadAutoReport480(folder)}')
    w=once(w,'        guard autoLoop480,autoAccepted480,!autoNextScheduled480,!autoMarker480.isEmpty,','        guard autoLoop480,autoAccepted480,!autoNextScheduled480,!autoMarker480.isEmpty,!telegramPriority517(),')
    w=once(w,'            guard self.worker==nil,self.browserHelper==nil,self.auxiliary==nil,self.pendingDraft458==nil,','            guard self.worker==nil,self.browserHelper==nil,self.auxiliary==nil,self.pendingDraft458==nil,!self.telegramPriority517(),')
    return w
edit('main.swift',swift517)

# 5.18: explicit start (not restart) and one-tap ASO update from main menu.
def telegram518(w):
    w=once(w,"        elif text=='/rs':command='restart'","        elif text=='/run':\n            if d.get('telegram_run_abi')!=1:self.send('C\u1ea7n c\u1eadp nh\u1eadt All Self 5.18 b\u1eb1ng /updateaso.');return\n            if self.stop_request498 is not None:self.send('\u0110ang d\u1eebng runner; th\u1eed /run sau khi d\u1eebng xong.');return\n            command='run'\n        elif text=='/rs':command='restart'")
    w=once(w,"                "+ascii("/rs \u2013 d\u1eebng v\u00e0 b\u1eaft \u0111\u1ea7u l\u1ea1i v\u00f2ng test\n"),"                "+ascii("/run \u2013 b\u1eaft \u0111\u1ea7u t\u1ed1i \u01b0u khi \u0111ang d\u1eebng\n")+"\n                "+ascii("/rs \u2013 d\u1eebng v\u00e0 b\u1eaft \u0111\u1ea7u l\u1ea1i v\u00f2ng test\n"))
    w=once(w,"[('Module Telegram','modulemenu'),('Hướng dẫn','h')]],","[('Module Telegram','modulemenu'),('Hướng dẫn','h')],[('Bắt đầu ASO','run'),('Cập nhật ASO','updateaso')]],")
    w=once(w,"'runner':[[('Trạng thái','status')],","'runner':[[('Bắt đầu','run'),('Trạng thái','status')],")
    w=once(w,'MODULE_VERSION508="1.0.5"','MODULE_VERSION508="1.0.6"')
    w=once(w,"        sample=b'MODULE_VERSION508=",r'''        # Owner-only /run and its menu buttons; old apps are not sent an
        # unsupported command, and an occupied request slot is never overwritten.
        assert 'run' in MENU_ACTIONS502 and 'updateaso' in MENU_ACTIONS502
        assert any(x['callback_data']=='as502:updateaso' for row in menu_keyboard502('main')['inline_keyboard'] for x in row)
        saved=b.pending;b.pending=None
        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'telegram_run_abi':1,'free':True,'busy':False}):
            req=session/'request.json';req.unlink(missing_ok=True)
            b.handle(msg(7,'/run',n=993));b.handle(msg(8,'/run','group',n=994));assert not req.exists()
            b.handle(msg(8,'/run',n=995));assert read(req,{})['command']=='run'
            b.handle(msg(8,'/run',n=996));assert read(req,{})['id']=='995'
            req.unlink();b.pending=None
        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'free':True}):
            b.handle(msg(8,'/run',n=997));assert not req.exists()
        b.pending=saved
        sample=b'MODULE_VERSION508=''')
    return w
edit('telegram_bot.py',telegram518)

def swift518(w):
    w=once(w,'let snapshot:[String:Any]=["telegram_ingress_abi":1,','let snapshot:[String:Any]=["telegram_run_abi":1,"telegram_ingress_abi":1,')
    w=once(w,'        if command=="restart" {',r'''        if command=="run" {
            if autoLoop480 || autoNextScheduled480 || worker != nil || telegramRestart484 || watchdogRestart509 {
                reply("All Self đang chạy hoặc chờ vòng tiếp theo; không khởi động thêm runner.");return
            }
            guard !quitting,!asoUpdatePending512,free,pendingDraft458==nil,
                  attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{
                reply("Chưa thể bắt đầu: đang xử lý tác vụ hoặc có nháp; kiểm tra /status.");return
            }
            start()
            reply(worker != nil && autoLoop480 ? "Đã bắt đầu vòng tối ưu All Self." : "Chưa khởi động được; kiểm tra /status.")
            return
        }
        if command=="restart" {''')
    return w
edit('main.swift',swift518)

# 5.19: bounded Telegram delivery, thumbnail-only photo uploads and bot ownership.
def attachments519(w):
    w=once(w," const busy=()=>q('[role=dialog]",r''' // Only previews in the exact composer, not images in the conversation.
 const localArea=e.closest('form')||e.closest('[data-type="unified-composer"]');
 const thumbs=()=>localArea?q('img',localArea).filter(x=>!e.contains(x)&&x.complete&&x.naturalWidth>0&&x.naturalHeight>0&&/^(blob:|data:image\/)/i.test(x.currentSrc||x.src||'')):[];
 const imageOnly=names.length>0&&names.every(n=>/\.(png|jpe?g|webp|gif)$/i.test(n));
 const busy=()=>q('[role=dialog]''')
    w=once(w,"||names.some(tile))return 'EXISTING_ATTACHMENT';","||names.some(tile)||thumbs().length)return 'EXISTING_ATTACHMENT';")
    w=once(w,"if(busy()||uploading||!names.every(tile)||b.length!==1","if(busy()||uploading||!(names.every(tile)||(imageOnly&&thumbs().length===names.length))||b.length!==1")
    w=once(w,"    deadline=time.monotonic()+300","    wait_seconds=90 if all(f['mime'].startswith('image/') for f in files) else 300\n    deadline=time.monotonic()+wait_seconds")
    w=once(w,"sau 300 giây; chưa bấm Gửi.","sau '+str(wait_seconds)+' giây; chưa bấm Gửi.")
    return w
edit('attachments.py',attachments519)

def swift519(w):
    w=once(w,'func runBrowser(_ action:String,text:String,manual:Bool,completion:', 'func runBrowser(_ action:String,text:String,manual:Bool,timeoutOverride:Int?=nil,completion:')
    w=once(w,'let timeout=action.hasPrefix("bulk-") || ["manual-send-files","manual-send","manual-new","chat-reset-470"].contains(action) ? 600 : ((action=="manual-send" || action=="manual-rotate" || action=="manual-new" || action=="chat-reset-470") ? 240:40)','let timeout=timeoutOverride ?? (action.hasPrefix("bulk-") || ["manual-send-files","manual-send","manual-new","chat-reset-470"].contains(action) ? 600 : ((action=="manual-send" || action=="manual-rotate" || action=="manual-new" || action=="chat-reset-470") ? 240:40))')
    w=once(w,'runBrowser(telegramAction517,text:telegramPayload517,manual:true){rc,result in','runBrowser(telegramAction517,text:telegramPayload517,manual:true,timeoutOverride:ingress517 ? (telegramAction517=="manual-send-files" ? 180:90):nil){rc,result in')
    w=once(w,'let snapshot:[String:Any]=["telegram_run_abi":1,','let snapshot:[String:Any]=["telegram_bounded_delivery519":1,"telegram_run_abi":1,')
    w=once(w,'guard !asoUpdatePending512,worker==nil,browserHelper==nil,auxiliary==nil,!telegramBusy,!manualBusy else{return}','guard !asoUpdatePending512,worker==nil,browserHelper==nil,auxiliary==nil else{return}\n            if live && (telegramBusy || manualBusy) {return} // The browser helper rechecks current composer state.')
    return w
edit('main.swift',swift519)

def telegram519(w):
    # Distinct names prevent two different photos with the same caption from
    # looking like a replay of one unconfirmed receipt.
    w=once(w,"name='photo.jpg' if photo else","name=('photo-'+folder.name+'.jpg') if photo else")
    w=once(w,"if tuple(map(int,version.split('.')))<=tuple(map(int,MODULE_VERSION508.split('.'))):raise ValueError('non-increasing module version')","if tuple(map(int,version.split('.')))<=tuple(map(int,MODULE_VERSION508.split('.'))):return False,MODULE_VERSION508")
    # The supervisor owns a per-installation lock across child reloads.
    w=once(w,"def module_supervise508(root,session):\n    store=module_store508(root);builtin=pathlib.Path(__file__).resolve()",r'''def module_supervise508(root,session):
    import fcntl
    lock=root/'bot-supervisor519.lock'
    fd=os.open(lock,os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
    with os.fdopen(fd,'a') as lease:
        try:fcntl.flock(lease,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:
            write(session/'state.json',{'status':'Telegram: một bot All Self khác đang hoạt động.','epoch':time.time()})
            return 1
        return module_supervise_locked519(root,session)

def module_supervise_locked519(root,session):
    store=module_store508(root);builtin=pathlib.Path(__file__).resolve()''')
    # A temporary network/startup error is not evidence that a verified module
    # is corrupt. Keep selection and report the stopped process instead.
    w=once(w,"        if path!=builtin and not recovered and time.monotonic()-start<20:\n            recovered=True\n            write(store/'selection.json',{'active':'builtin','previous':None})\n            continue","        if path!=builtin and not recovered and time.monotonic()-start<20:\n            recovered=True\n            time.sleep(2)\n            continue")
    w=once(w,"        # Drop stale queued commands on startup rather than executing old remote input.\n        me=self.call('getMe');name=me.get('username','')\n        backlog=self.call('getUpdates',{'offset':-1,'timeout':0,'allowed_updates':['message','callback_query']}) or []\n        offset=max([x['update_id']+1 for x in backlog],default=0)","        me=self.call('getMe');name=me.get('username','');self.bot_username519=name\n        offset=0")
    w=once(w,"                    offset=max(offset,u['update_id']+1)\n                    self.handle(u)","                    m=u.get('message',{});stamp=m.get('date',0);body=m.get('text','')\n                    stale=isinstance(stamp,(int,float)) and stamp>0 and time.time()-stamp>300\n                    if stale and isinstance(body,str) and body.startswith('/') and not body.lower().startswith('/send '):\n                        offset=max(offset,u['update_id']+1);continue\n                    try:self.handle(u)\n                    except SystemExit:\n                        self.call('getUpdates',{'offset':u['update_id']+1,'timeout':0,'limit':1,'allowed_updates':['message','callback_query']})\n                        raise\n                    offset=max(offset,u['update_id']+1)")
    w=once(w,"        text=text.strip()\n        if not text",r'''        text=text.strip()
        match=re.fullmatch(r'/([A-Za-z][A-Za-z0-9_]*)(?:@([A-Za-z0-9_]+))?(\s[\s\S]*)?',text)
        if match and not (m.get('photo') or m.get('document')):
            cmd,target,args=match.groups()
            if target and target.lower()!=getattr(self,'bot_username519','').lower():return
            text='/'+cmd.lower()+(args or '')
        if not text''')
    w=once(w,"MODULE_VERSION508=\"1.0.6\"","MODULE_VERSION508=\"1.0.8\"")
    return w
edit('telegram_bot.py',telegram519)

# 5.20: retire legacy Telegram supervisors and children before replacing the app.
# Only exact same-UID, same-root ASO bot invocations are eligible. Never kill
# Chrome, OMP, generic Python, stream workers, update workers or other accounts.
def telegram520(w):
    at=w.index("if __name__=='__main__':")
    w=w[:at]+r'''
def legacy_bot_row520(line,root,home,uid):
    fields=line.strip().split(None,8)
    if len(fields)!=9:return None
    try:pid,owner,ppid=map(int,fields[:3])
    except ValueError:return None
    if pid<=1 or owner!=uid:return None
    start=' '.join(fields[3:8]);cmd=fields[8]
    marker=' run '+str(root)+' '+str(root)+'/session-'
    left,sep,session=cmd.rpartition(marker)
    if not sep or not re.fullmatch(r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}',session):return None
    bundled=re.escape(str(home/'Applications'))+r'/All Self Web(?:\.backup-[0-9]+)?\.app/Contents/Resources/telegram_bot\.py'
    cached=re.escape(str(root/'module508'))+r'/[0-9a-f]{64}\.py'
    match=re.fullmatch(r'(.+?) (?:-u )?('+bundled+'|'+cached+r')',left)
    if not match or not re.fullmatch(r'python(?:3(?:\.[0-9]+)?)?',pathlib.Path(match[1]).name,re.I):return None
    return (pid,ppid,start,cmd)

def legacy_bot_scan520(root):
    result=subprocess.run(['/bin/ps','-ww','-axo','pid=,uid=,ppid=,lstart=,command='],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,timeout=8,check=True)
    rows={}
    for line in result.stdout.splitlines():
        row=legacy_bot_row520(line,root,pathlib.Path.home(),os.getuid())
        if row and row[0]!=os.getpid():rows[row[0]]=row
    return rows

def legacy_app_absent520():
    for name in ('AllSelfWeb','AllSelfV2','AllSelfDirect'):
        rc=subprocess.run(['/usr/bin/pgrep','-x',name],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=5).returncode
        if rc!=1:return False
    return True

def legacy_bot_cleanup520(root):
    home=pathlib.Path.home()
    expected=home/'Library/Application Support/AllSelfWeb420/telegram'
    if root!=expected or root.is_symlink() or root.resolve()!=expected.resolve():raise ValueError('invalid Telegram root')
    if not root.is_dir():return 0
    if root.stat().st_uid!=os.getuid():raise ValueError('invalid Telegram owner')
    def ensure_idle():
        if not legacy_app_absent520():raise RuntimeError('All Self is still running')
    def send(rows,sig):
        ensure_idle()
        for pid,row in rows.items():
            current=legacy_bot_scan520(root).get(pid)
            # Re-read PID, start time and exact command before signalling.
            # Parent changes are normal when a supervisor exits.
            if current and current[2:]==row[2:]:
                ensure_idle()
                try:os.kill(pid,sig)
                except ProcessLookupError:pass
    def wait(seconds):
        deadline=time.monotonic()+seconds
        while True:
            rows=legacy_bot_scan520(root)
            if not rows or time.monotonic()>=deadline:return rows
            time.sleep(.25)
    ensure_idle()
    original=legacy_bot_scan520(root)
    if not original:
        print('ALLSELF_TELEGRAM_CLEANUP_520 no legacy processes');return 0
    # Stop supervisors first to prevent relaunching their children.
    parents={pid:row for pid,row in original.items() if row[1] not in original}
    send(parents,signal.SIGTERM)
    remaining=wait(10)
    if remaining:
        send(remaining,signal.SIGTERM)
        remaining=wait(5)
    if remaining:
        send(remaining,signal.SIGKILL)
        remaining=wait(3)
    if remaining:raise RuntimeError('legacy Telegram processes remain')
    print('ALLSELF_TELEGRAM_CLEANUP_520 stopped '+str(len(original))+' legacy processes; queue preserved')
    return len(original)

def prefer_bundled520(root):
    # A full app upgrade should not keep executing an older cached module.
    # Keep its selection as rollback; never remove module files or queue data.
    if not root.is_dir():return
    store=module_store508(root);selected=module_selection508(store);active=selected['active']
    if active=='builtin':return
    try:version=module_version508(module_file508(store,active).read_bytes())
    except (OSError,ValueError):return
    if tuple(map(int,version.split('.')))<tuple(map(int,MODULE_VERSION508.split('.'))):
        write(store/'selection.json',{'active':'builtin','previous':active})
        print('ALLSELF_TELEGRAM_CLEANUP_520 selected newer bundled module '+MODULE_VERSION508)

def legacy_cleanup_selftest520():
    from unittest.mock import patch
    home=pathlib.Path('/Users/test')
    root=home/'Library/Application Support/AllSelfWeb420/telegram'
    session=str(root)+'/session-12345678-1234-1234-1234-123456789abc'
    script=str(home/'Applications/All Self Web.app/Contents/Resources/telegram_bot.py')
    cached=str(root/'module508'/('a'*64+'.py'))
    prefix='123 501 1 Fri Dec 11 09:00:00 2026 '
    def row(cmd):return legacy_bot_row520(prefix+cmd,root,home,501)
    assert row('/usr/bin/python3 -u '+script+' run '+str(root)+' '+session)[0]==123
    assert row('/usr/bin/python3 '+cached+' run '+str(root)+' '+session)[0]==123
    assert row('/usr/bin/python3 '+script.replace('Web.app','Web.backup-123.app')+' run '+str(root)+' '+session)[0]==123
    assert row('/usr/bin/python3 '+script+' app-update512 '+str(root)+' 42') is None
    assert row('/usr/bin/python3 '+script+' stream486 '+str(root)+' '+session) is None
    assert row('/usr/bin/python3 /tmp/telegram_bot.py run '+str(root)+' '+session) is None
    assert row('/usr/bin/python3 '+script+' run '+str(root)+' '+session+' extra') is None
    assert row('/usr/bin/python3 '+script+' run /tmp/telegram '+session) is None
    assert legacy_bot_row520(prefix.replace('501','502',1)+'/usr/bin/python3 '+script+' run '+str(root)+' '+session,root,home,501) is None
    assert row('/bin/echo '+script+' run '+str(root)+' '+session) is None
    print('ALLSELF_TELEGRAM_CLEANUP_520_SELFTEST_OK')

'''+w[at:]
    w=once(w,"    if sys.argv[1:]==['selftest']:selftest()","    if sys.argv[1:]==['selftest']:\n        selftest();legacy_cleanup_selftest520()\n    elif len(sys.argv)==3 and sys.argv[1]=='legacy-cleanup520':\n        try:\n            root=pathlib.Path(sys.argv[2]);legacy_bot_cleanup520(root)\n        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):\n            print('ALLSELF_TELEGRAM_CLEANUP_520 failed; app not replaced',file=sys.stderr);sys.exit(1)\n    elif len(sys.argv)==3 and sys.argv[1]=='prefer-bundled520':\n        prefer_bundled520(pathlib.Path(sys.argv[2]))")
    w=once(w,"+' · ABI '+str(MODULE_ABI508));return","+' · ABI '+str(MODULE_ABI508)+' · PID '+str(os.getpid())+' · session '+self.session.name[-8:]);return")
    w=once(w,'MODULE_VERSION508="1.0.8"','MODULE_VERSION508="1.0.10"')
    return w
edit('telegram_bot.py',telegram520)

# Run after the new payload has been verified, before replacing the existing
# application. Abort if any app is running or a legacy process cannot be stopped.
s=once(s,'if [ -e "$APP" ];then mv "$APP" "$HOME/Applications/All Self Web.backup-$(date +%s).app";fi',r'''if [ -d "$ROOT/telegram" ]; then
  echo 'All Self · kiểm tra tiến trình Telegram cũ'
  "$PY" "$STAGE/telegram_bot.py" legacy-cleanup520 "$ROOT/telegram" || { echo 'Chưa dọn được bot cũ; giữ nguyên app và dữ liệu.'; exit 1; }
fi
if [ -e "$APP" ];then mv "$APP" "$HOME/Applications/All Self Web.backup-$(date +%s).app";fi''')

s=once(s,'/usr/bin/codesign --verify --strict "$APP"',r'''/usr/bin/codesign --verify --strict "$APP"
if [ -d "$ROOT/telegram" ]; then
  "$PY" "$STAGE/telegram_bot.py" prefer-bundled520 "$ROOT/telegram" || echo 'Giữ lựa chọn module Telegram hiện có.'
fi''')


# 5.21: album / mixed-file collection on existing cloud Telegram ingress.
def telegram521(w):
    w=once(w,'    def download517(self,media,folder,photo):','    def download517(self,media,folder,photo,member521=None):')
    w=once(w,'        path=folder/name\n        try:\n            request=urllib.request.Request(\'https://api.telegram.org/file/bot',r'''        if member521 is not None:
            if not re.fullmatch(r'[0-9]{1,20}',member521):raise BotError('Mã tệp không hợp lệ.')
            name=member521+'-'+name
        path=folder/name
        try:
            request=urllib.request.Request('https://api.telegram.org/file/bot''')
    w=once(w,'    def enqueue517(self,u,text,media=None,photo=False):',r'''    def album_available521(self):
        d=read(self.session/'snapshot.json',{})
        return isinstance(d,dict) and d.get('telegram_album_abi521')==1
    def collection521(self,rows,mode,group=''):
        return next(((p,d) for p,d in reversed(rows) if d.get('state')=='collecting' and d.get('mode521')==mode and d.get('group521','')==group),None)
    def new_collection521(self,rid,rows,mode,group='',text=''):
        if not re.fullmatch(r'[0-9]{1,20}',rid):return None
        if sum(d.get('state') in ('collecting','queued','claimed') for _,d in rows)>=32:
            self.send('Hàng đợi đã có 32 yêu cầu; chưa mở nhóm mới.');return None
        p=self.inbox517()/rid
        if p.exists() or p.is_symlink():return None
        p.mkdir(mode=0o700)
        now=time.time()
        d=dict(id=rid,text=text,files=[],members521=[],command='text',ingress_abi=1,state='collecting',created=now,last521=now,mode521=mode,group521=group)
        write(p/'entry.json',d);return p,d
    def seal_collection521(self,p,d):
        if d.get('state')!='collecting':return
        count=len(d.get('files',[]))
        d['state']='queued' if count else 'cancelled'
        if count and not d.get('text','').strip():d['text']='Hãy xem các tệp đính kèm này.'
        write(p/'entry.json',d)
        self.send('Đã lưu '+str(count)+' ảnh/tệp vào một lượt trong hàng đợi ưu tiên.' if count else 'Nhóm chưa có tệp; đã đóng.')
    def seal_due521(self,rows):
        now=time.time()
        for p,d in rows:
            if d.get('state')!='collecting':continue
            quiet=60 if d.get('mode521')=='batch' else 5
            hard=300 if d.get('mode521')=='batch' else 60
            if len(d.get('files',[]))>=10 or now-d.get('last521',0)>=quiet or now-d.get('created',0)>=hard:
                self.seal_collection521(p,d)
    def collection_command521(self,u,text):
        if not self.album_available521():self.send('Cần All Self 5.21 bằng /updateaso để gom nhiều ảnh và tệp.');return
        rows=self.ingress_rows517()
        self.seal_due521(rows)
        current=self.collection521(rows,'batch')
        cmd,_,caption=text.partition(' ');caption=caption.strip()
        if cmd=='/batch':
            if current:self.send('Đang gom nhóm. Gửi thêm tệp hoặc /sendbatch.');return
            if len(caption)>12000:self.send('Chú thích quá dài.');return
            current=self.new_collection521(str(u.get('update_id','')),rows,'batch',text=caption)
            if current:self.send('Đang gom ảnh và tài liệu: tối đa 10 tệp, 20 MB/tệp, tổng 100 MiB. Gửi /sendbatch để chốt; tự chốt sau 60 giây không có tệp mới.');self.pump517()
        else:
            if not current:self.send('Không có nhóm đang gom. Dùng /batch để mở nhóm.');return
            p,d=current
            combined='\n'.join(x for x in (d.get('text',''),caption) if x)
            if len(combined)>12000:self.send('Chú thích quá dài; giữ nguyên nhóm.');return
            d['text']=combined;self.seal_collection521(p,d);self.pump517()
    def enqueue_group521(self,u,text,media,photo):
        if not self.album_available521():return False
        rid=str(u.get('update_id',''))
        if not re.fullmatch(r'[0-9]{1,20}',rid):return True
        rows=self.ingress_rows517()
        if any(rid in d.get('members521',[]) or (d['id']==rid and d.get('state')!='collecting') for _,d in rows):return True
        current=self.collection521(rows,'batch')
        group=u.get('message',{}).get('media_group_id','')
        if not current:
            if not isinstance(group,str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,128}',group):return False
            current=self.collection521(rows,'album',group)
            if not current:current=self.new_collection521(rid,rows,'album',group)
        if not current:return True
        p,d=current
        combined='\n'.join(x for x in (d.get('text',''),text) if x)
        if len(combined)>12000:self.send('Chú thích nhóm vượt giới hạn; tệp mới chưa được nhận.');return True
        files=d.get('files',[])
        try:
            total=sum(pathlib.Path(x).stat().st_size for x in files)
            retained=sum(q.stat().st_size for folder,_ in self.ingress_rows517() for q in folder.iterdir() if q.name!='entry.json' and not q.is_symlink() and q.is_file())
            if len(files)>=10 or total>=100*1024*1024 or retained>236*1024*1024:raise BotError('Nhóm hoặc kho tệp đã đạt giới hạn; tệp mới chưa nhận.')
            for q in p.glob(rid+'-*'):
                if str(q) not in files and q.is_file() and not q.is_symlink():q.unlink()
            path=self.download517(media,p,photo,rid)
            if total+pathlib.Path(path).stat().st_size>100*1024*1024:
                pathlib.Path(path).unlink();raise BotError('Tổng nhóm vượt 100 MiB; tệp mới chưa nhận.')
            d['files']=[*files,path];d['members521']=[*d.get('members521',[]),rid];d['text']=combined;d['last521']=time.time()
            write(p/'entry.json',d)
        except (OSError,ValueError,BotError) as e:
            self.send(str(e) if isinstance(e,BotError) else 'Không lưu được tệp trong nhóm; các tệp đã lưu vẫn được giữ.');return True
        if len(d['files'])>=10:self.seal_collection521(p,d)
        self.pump517();return True
    def enqueue517(self,u,text,media=None,photo=False):''')
    w=once(w,"        if sum(d.get('state') in ('queued','claimed') for _,d in rows)>=32:","        if sum(d.get('state') in ('collecting','queued','claimed') for _,d in rows)>=32:")
    w=once(w,'        rows=self.ingress_rows517()\n        # The app consults this heartbeat','        rows=self.ingress_rows517()\n        self.seal_due521(rows)\n        # The app consults this heartbeat')
    w=once(w,"'count':sum(d.get('state') in ('queued','claimed') for _,d in rows)","'count':sum(d.get('state') in ('collecting','queued','claimed') for _,d in rows)")
    w=once(w,"        for p,d in rows:\n            if d.get('state')!='queued':continue\n            d.update(state='claimed'","        for p,d in rows:\n            if d.get('state')=='collecting':return\n            if d.get('state')!='queued':continue\n            if len(d.get('files',[]))>1 and fresh.get('telegram_album_abi521')!=1:\n                d['state']='unknown';write(p/'entry.json',d);self.send('Nhóm nhiều tệp cần All Self 5.21; giữ bản lưu.');continue\n            d.update(state='claimed'")
    # Treat a native Telegram video as a document. The ChatGPT composer
    # still decides which MIME types it accepts; keep failed files on disk.
    w=once(w,"        if uid!=self.owner:return\n        if m.get('photo') or m.get('document'):",r'''        if uid!=self.owner:return
        if not (m.get('photo') or m.get('document') or m.get('video')) and text.split(' ',1)[0] in ('/batch','/sendbatch'):
            self.collection_command521(u,text);return
        if m.get('photo') or m.get('document') or m.get('video'):''')
    w=once(w,"        if not text and not (m.get('photo') or m.get('document')):return","        if not text and not (m.get('photo') or m.get('document') or m.get('video')):return")
    w=once(w,"        if match and not (m.get('photo') or m.get('document')):","        if match and not (m.get('photo') or m.get('document') or m.get('video')):")
    w=once(w,"            media=photos[-1] if photo else m.get('document')\n            if isinstance(media,dict):self.enqueue517(u,text,media,photo)",r'''            media=photos[-1] if photo else m.get('document')
            if media is None and isinstance(m.get('video'),dict):
                media=dict(m['video'])
                if not media.get('file_name'):media['file_name']='video-'+str(u.get('update_id',''))+'.mp4'
            if isinstance(media,dict) and not self.enqueue_group521(u,text,media,photo):self.enqueue517(u,text,media,photo)''')
    w=once(w,"                if not waiting and time.monotonic()-started>(650 if queued else 150):",r'''                if waiting:self.pending=(req,time.monotonic())
                row=next((x for _,x in self.ingress_rows517() if x.get('id')==req),{}) if queued else {}
                budget=(470 if len(row.get('files',[]))>1 else 220) if queued and self.snapshot().get('telegram_bounded_delivery519')==1 else (650 if queued else 150)
                if not waiting and time.monotonic()-started>budget:''')
    w=once(w,"                '/log ","                '/batch – gom ảnh và tệp khác nhóm; /sendbatch – chốt nhóm\\n'\n                '/log ")
    w=once(w,'MODULE_VERSION508="1.0.10"','MODULE_VERSION508="1.0.11"')
    w=once(w,'def selftest():\n    ingress517_selftest()',r'''def album_selftest521():
    from unittest.mock import patch
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        write(session/'snapshot.json',{'epoch':time.time(),'telegram_ingress_abi':1,'telegram_album_abi521':1,'telegram_bounded_delivery519':1,'worker':True})
        def msg(n,text='',uid=8,**kw):return {'update_id':n,'message':dict(chat={'type':'private','id':uid},**{'from':{'id':uid}},text=text,**kw)}
        def fake(media,folder,photo,member=None):
            q=folder/((member+'-' if member else '')+('photo.jpg' if photo else media.get('file_name','note.txt')));q.write_bytes(b'abc');return str(q)
        with patch.object(b,'download517',side_effect=fake):
            b.handle(msg(1,photo=[{'file_id':'x'}],media_group_id='album1',caption='ảnh đầu'))
            assert not (session/'request.json').exists()
            b.handle(msg(2,photo=[{'file_id':'y'}],media_group_id='album1'))
            b.handle(msg(2,photo=[{'file_id':'y'}],media_group_id='album1'))
            b.handle(msg(3,photo=[{'file_id':'z'}],media_group_id='album1',uid=7))
            b.handle(msg(4,'tin tiếp'))
            assert not (session/'request.json').exists()
            p,d=b.ingress_rows517()[0];assert len(d['files'])==2 and d['text']=='ảnh đầu'
            d['last521']=time.time()-6;write(p/'entry.json',d)
            c=Bot(root,session,lambda m,p=None:None);c.owner=8;c.pump517()
            req=read(session/'request.json');assert req['id']=='1' and len(req['files'])==2
            (session/'request.json').unlink();write(session/'result.json',{'id':'1','message':'Đã gửi và xác minh tin nhắn trên Chrome.'});c.tick()
            assert all(not pathlib.Path(x).exists() for x in req['files']) and read(session/'request.json')['id']=='4'
            (session/'request.json').unlink();write(session/'result.json',{'id':'4','message':'Đã gửi và xác minh tin nhắn trên Chrome.'});c.tick()
            with patch.object(c,'download517',side_effect=fake):
                c.handle(msg(5,'/batch phân tích'));c.handle(msg(6,photo=[{'file_id':'a'}],caption='ảnh'));c.handle(msg(7,document={'file_id':'b'}));c.handle(msg(8,video={'file_id':'c'}))
                assert not (session/'request.json').exists()
                c.handle(msg(9,'/sendbatch so sánh'))
                req=read(session/'request.json');assert req['id']=='5' and len(req['files'])==3 and req['text']=='phân tích\nảnh\nso sánh'
                assert req['files'][-1].endswith('.mp4')
                (session/'request.json').unlink();write(session/'result.json',{'id':'5','message':'unknown'});c.tick()
                assert all(pathlib.Path(x).exists() for x in req['files'])
    print('ALLSELF_TELEGRAM_ALBUM_521_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521()''')
    return w
edit('telegram_bot.py',telegram521)

def swift521(w):
    w=once(w,'let snapshot:[String:Any]=["telegram_bounded_delivery519":1,','let snapshot:[String:Any]=["telegram_album_abi521":1,"telegram_bounded_delivery519":1,')
    w=once(w,'var telegramAction517="manual-send",telegramPayload517=text','var telegramAction517="manual-send",telegramPayload517=text,telegramFileCount521=0')
    w=once(w,'files.count<=1 else','files.count<=10,Set(files).count==files.count else')
    w=once(w,'            for path in files {\n                let u=URL(fileURLWithPath:path).standardizedFileURL','            var total521=0\n            for path in files {\n                let u=URL(fileURLWithPath:path).standardizedFileURL')
    w=once(w,'reply("Tệp Telegram chưa xác minh hoặc vượt 20 MB; chưa gửi.");return\n                }\n            }\n            if !files.isEmpty {','reply("Tệp Telegram chưa xác minh hoặc vượt 20 MB; chưa gửi.");return\n                }\n                total521 += size\n                guard total521<=100*1024*1024 else{reply("Tổng nhóm vượt 100 MiB; chưa gửi.");return}\n            }\n            telegramFileCount521=files.count\n            if !files.isEmpty {')
    w=once(w,'(telegramAction517=="manual-send-files" ? 180:90):nil','(telegramFileCount521>1 ? 420:(telegramAction517=="manual-send-files" ? 180:90)):nil')
    return w
edit('main.swift',swift521)

def attachments521(w):
    w=once(w,r'const imageOnly=names.length>0&&names.every(n=>/\.(png|jpe?g|webp|gif)$/i.test(n));',r'''const images=names.filter(n=>/\.(png|jpe?g|webp|gif)$/i.test(n));
 const documents=names.filter(n=>!images.includes(n));
 const previewsReady=()=>names.every(tile)||(images.length>0&&documents.every(tile)&&thumbs().length===images.length);''')
    w=once(w,'!(names.every(tile)||(imageOnly&&thumbs().length===names.length))','!previewsReady()')
    return w
edit('attachments.py',attachments521)


# 5.22: keep a full batch open until next member / explicit close.
# On rollover seal the previous chunk and persist the next as a separate
# FIFO entry. Reuse existing receipt, ownership and no-replay checks.
def telegram522(w):
    w=once(w,"if len(d.get('files',[]))>=10 or now-d.get('last521',0)>=quiet or now-d.get('created',0)>=hard:","if (d.get('mode521')!='batch' and len(d.get('files',[]))>=10) or now-d.get('last521',0)>=quiet or now-d.get('created',0)>=hard:")
    w=once(w,'Đang gom ảnh và tài liệu: tối đa 10 tệp, 20 MB/tệp, tổng 100 MiB. Gửi /sendbatch để chốt; tự chốt sau 60 giây không có tệp mới.','Đang gom ảnh/tệp; tự chia tối đa 10 tệp hoặc 100 MiB mỗi lượt, 20 MB/tệp. Gửi /sendbatch để chốt phần cuối; tự chốt sau 60 giây không có tệp mới.')
    w=once(w,"        p,d=current\n        combined='\\n'.join(x for x in (d.get('text',''),text) if x)",r'''        p,d=current
        # Reserve one maximum Cloud API file before accepting another.
        # A full manual batch stays open so the next media is not treated
        # as an unrelated single attachment. Album rollover also handles
        # groups of large documents without discarding the excess.
        files=d.get('files',[])
        try:
            total=sum(pathlib.Path(x).stat().st_size for x in files)
        except OSError:
            self.send('Không đọc được tệp nhóm cũ; giữ bản lưu, chưa nhận tệp mới.');return True
        if files and (len(files)>=10 or total+20*1024*1024>100*1024*1024):
            if sum(x.get('state') in ('collecting','queued','claimed') for _,x in rows)>=32:
                self.send('Hàng đợi đủ 32 yêu cầu; chưa nhận tệp tiếp theo.');return True
            mode=d.get('mode521','album');group=d.get('group521','')
            new=self.new_collection521(rid,rows,mode,group,text='Các tệp tiếp theo trong cùng nhóm.')
            if not new:
                self.send('Chưa tạo được phần tiếp theo; giữ nhóm cũ.');return True
            self.seal_collection521(p,d)
            p,d=new
        combined='\n'.join(x for x in (d.get('text',''),text) if x)''')
    w=once(w,"        if len(d['files'])>=10:self.seal_collection521(p,d)","        if len(d['files'])>=10 and d.get('mode521')!='batch':self.seal_collection521(p,d)")
    # Extend the existing integration test with a 35-file batch spanning
    # a restart, including exact multiples of 10 and duplicate updates.
    w=once(w,"    print('ALLSELF_TELEGRAM_ALBUM_521_SELFTEST_OK')",r'''    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        write(session/'snapshot.json',{'epoch':time.time(),'telegram_ingress_abi':1,'telegram_album_abi521':1,'telegram_bounded_delivery519':1,'worker':True})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        b.handle(msg(100,'/batch phân tích'))
        for n in range(101,136):
            if n==121:
                b=Bot(root,session,lambda m,p=None:None);b.owner=8
            with patch.object(b,'download517',side_effect=fake):
                b.handle(msg(n,photo=[{'file_id':str(n)}]))
                b.handle(msg(n,photo=[{'file_id':str(n)}]))
        b.handle(msg(136,'/sendbatch phần cuối'))
        rows=b.ingress_rows517()
        assert [len(d['files']) for _,d in rows]==[10,10,10,5]
        assert [d['id'] for _,d in rows]==['100','111','121','131']
        assert all(d['state'] in ('queued','claimed') for _,d in rows)
        assert sum(len(d['members521']) for _,d in rows)==35
        assert rows[0][1]['text']=='phân tích' and rows[-1][1]['text'].endswith('phần cuối')
        # A full final chunk remains open until /sendbatch.
        with patch.object(b,'download517',side_effect=fake):
            b.handle(msg(200,'/batch'))
            for n in range(201,211):b.handle(msg(n,document={'file_id':str(n)}))
            assert b.ingress_rows517()[-1][1]['state']=='collecting'
            b.handle(msg(211,'/sendbatch'))
            assert b.ingress_rows517()[-1][1]['state']=='queued'
    print('ALLSELF_TELEGRAM_BATCH_522_SELFTEST_OK')
    print('ALLSELF_TELEGRAM_ALBUM_521_SELFTEST_OK')''')
    w=once(w,'MODULE_VERSION508="1.0.11"','MODULE_VERSION508="1.0.12"')
    return w
edit('telegram_bot.py',telegram522)

def swift522(w):
    w=once(w,'import AppKit\n','import AppKit\nimport ServiceManagement\n')
    w=once(w,'    func applicationDidFinishLaunching(_ n:Notification) {',r'''    var launchItem522:NSMenuItem?,hiddenItem522:NSMenuItem?,liveSendItem522:NSMenuItem?
    var hiddenLaunch522:Bool{UserDefaults.standard.bool(forKey:"hiddenLaunch522")}
    var liveTelegram522:Bool{UserDefaults.standard.bool(forKey:"liveTelegram522")}
    func syncStartupMenu522(){
        hiddenItem522?.state=hiddenLaunch522 ? .on:.off
        liveSendItem522?.state=liveTelegram522 ? .on:.off
        if #available(macOS 13.0,*) {
            let value=SMAppService.mainApp.status
            launchItem522?.state=value == .enabled || value == .requiresApproval ? .on:.off
            launchItem522?.toolTip=value == .requiresApproval ? "Cần cho phép trong Cài đặt hệ thống · Mục đăng nhập":nil
        }else{launchItem522?.isEnabled=false}
    }
    @objc func toggleLogin522(){
        if #available(macOS 13.0,*) {
            do{
                let service=SMAppService.mainApp
                if service.status == .enabled || service.status == .requiresApproval {try service.unregister()}
                else {try service.register()}
                if service.status == .requiresApproval {SMAppService.openSystemSettingsLoginItems()}
            }catch{
                let alert=NSAlert();alert.messageText="Không đổi được mục đăng nhập";alert.informativeText=error.localizedDescription;alert.runModal()
            }
            syncStartupMenu522()
        }
    }
    @objc func toggleHidden522(){
        UserDefaults.standard.set(!hiddenLaunch522,forKey:"hiddenLaunch522");syncStartupMenu522()
    }
    @objc func toggleLiveSend522(){
        UserDefaults.standard.set(!liveTelegram522,forKey:"liveTelegram522");syncStartupMenu522()
        append("ALLSELF_TELEGRAM_LIVE_522 "+(liveTelegram522 ? "Cho phép gửi Telegram khi đang đo; có thể ảnh hưởng benchmark.":"Chờ benchmark kết thúc trước khi gửi.")+"\n")
    }
    @objc func showWindow522(){NSApp.unhide(nil);window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true);syncStartupMenu522()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{
        if !flag {showWindow522()};return true
    }
    func applicationDidBecomeActive(_ notification:Notification){syncStartupMenu522()}
    func applicationDidFinishLaunching(_ n:Notification) {''')
    w=once(w,'NSApp.mainMenu=menu\n        try? FileManager.default.createDirectory',r'''let settings=NSMenuItem();menu.addItem(settings);let sm=NSMenu(title:"Cài đặt");settings.submenu=sm
        launchItem522=sm.addItem(withTitle:"Mở cùng hệ thống",action:#selector(toggleLogin522),keyEquivalent:"");launchItem522?.target=self
        hiddenItem522=sm.addItem(withTitle:"Ẩn cửa sổ khi mở",action:#selector(toggleHidden522),keyEquivalent:"");hiddenItem522?.target=self
        liveSendItem522=sm.addItem(withTitle:"Gửi Telegram khi benchmark",action:#selector(toggleLiveSend522),keyEquivalent:"");liveSendItem522?.target=self
        sm.addItem(NSMenuItem.separator());sm.addItem(withTitle:"Hiện cửa sổ",action:#selector(showWindow522),keyEquivalent:"").target=self
        NSApp.mainMenu=menu;syncStartupMenu522()
        try? FileManager.default.createDirectory''')
    w=once(w,';window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true);writeSplitFrame()',';if !hiddenLaunch522 {window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)};writeSplitFrame()')
    w=once(w,'        if !UserDefaults.standard.bool(forKey:"permissions420Shown")','        if !hiddenLaunch522 && !UserDefaults.standard.bool(forKey:"permissions420Shown")')
    w=once(w,'func runBrowser(_ action:String,text:String,manual:Bool,timeoutOverride:Int?=nil,completion:','func runBrowser(_ action:String,text:String,manual:Bool,timeoutOverride:Int?=nil,telegramDuringBenchmark522:Bool=false,completion:')
    w=once(w,'let liveLog=startingLogSend485 && autoLoop480 && worker != nil && (action=="manual-send" || action=="manual-send-files")','let liveLog=(startingLogSend485 || (telegramDuringBenchmark522 && liveTelegram522)) && autoLoop480 && worker != nil && (action=="manual-send" || action=="manual-send-files")')
    w=once(w,'let snapshot:[String:Any]=["telegram_album_abi521":1,','let snapshot:[String:Any]=["telegram_live_send522":liveTelegram522,"telegram_album_abi521":1,')
    w=once(w,'        if ingress517 {\n            // Preserve the active benchmark and its automatic ACK state.',r'''        let duringBenchmark522=ingress517 && liveTelegram522 && autoLoop480 && worker != nil
        if ingress517 {
            // Preserve the active benchmark and its automatic ACK state.''')
    w=once(w,'guard !asoUpdatePending512,worker==nil,browserHelper==nil,auxiliary==nil else{return}\n            if live && (telegramBusy || manualBusy) {return}',r'''guard !asoUpdatePending512,(worker==nil || duringBenchmark522),browserHelper==nil,auxiliary==nil else{return}
            if duringBenchmark522 {
                guard !stopRequested,!telegramRestart484,!watchdogRestart509,!manualRunning,!manualBusy,!telegramBusy,pendingDraft458==nil,attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
            }
            if live && (telegramBusy || manualBusy) {return}''')
    w=once(w,'        telegramLiveAt=0\n        runBrowser(telegramAction517,',r'''        telegramLiveAt=0
        if duringBenchmark522 {append("ALLSELF_TELEGRAM_LIVE_522 Gửi trong benchmark theo tùy chọn; runner không dừng.\n")}
        runBrowser(telegramAction517,''')
    w=once(w,'(telegramFileCount521>1 ? 420:(telegramAction517=="manual-send-files" ? 180:90)):nil){rc,result in','(telegramFileCount521>1 ? 420:(telegramAction517=="manual-send-files" ? 180:90)):nil,telegramDuringBenchmark522:duringBenchmark522){rc,result in')
    return w
edit('main.swift',swift522)


# 5.23: owner-only, idempotent remote settings, independent of media FIFO.
def telegram523(w):
    w=once(w,"    def menu502(self,group='main'):",r'''    def settings523(self):
        d=self.snapshot()
        if d.get('telegram_settings_abi523')!=1:
            self.send('Cần All Self 5.23 bằng /updateaso để điều khiển cài đặt.');return
        def label(key):
            value=d.get(key)
            return 'Bật' if value is True else ('Tắt' if value is False else 'Chưa xác nhận')
        status='Cài đặt All Self trên Mac\nMở cùng hệ thống: '+str(d.get('login_status523','chưa xác nhận'))+'\nẨn cửa sổ khi mở: '+label('hidden_launch523')+'\nGửi khi benchmark: '+label('telegram_live_send522')+'\nTự chia /batch: '+label('auto_split523')
        self.call('sendMessage',{'chat_id':self.owner,'text':status,'reply_markup':menu_keyboard502('settingsmenu')})
    def settings_command523(self,text):
        if self.owner is None:return
        if text=='/settings':self.settings523();return
        action=SETTINGS_ACTIONS523.get(text)
        if action is None:return
        d=self.snapshot()
        if d.get('telegram_settings_abi523')!=1:
            self.send('Cần cập nhật All Self 5.23 bằng /updateaso.');return
        if d.get('updating_aso'):
            self.send('All Self đang cập nhật; chưa đổi cài đặt.');return
        self.settings_tick523()
        pending=self.session/'settings-pending523.json'
        request=self.session/'settings-request523.json'
        if pending.exists() or request.exists():
            self.send('Đang chờ Mac xác nhận một cài đặt khác; chưa đổi cài đặt mới.');return
        rid=uuid.uuid4().hex
        payload={'id':rid,'key':action[0],'enabled':action[1],'epoch':time.time()}
        write(pending,payload)
        try:write(request,payload)
        except OSError:
            pending.unlink(missing_ok=True);raise
        self.send('Đã chuyển yêu cầu cài đặt đến Mac; đang chờ xác nhận.')
    def settings_tick523(self):
        if self.owner is None:return
        pending=self.session/'settings-pending523.json'
        request=self.session/'settings-request523.json'
        result=self.session/'settings-result523.json'
        d=read(pending,{})
        if not isinstance(d,dict) or not isinstance(d.get('id'),str):return
        reply=read(result,{})
        if isinstance(reply,dict) and reply.get('id')==d['id']:
            self.send(str(reply.get('message','Mac chưa xác nhận trạng thái.'))[:500])
            pending.unlink(missing_ok=True);result.unlink(missing_ok=True)
        elif time.time()-d.get('epoch',0)>45:
            if read(request,{}).get('id')==d['id']:request.unlink(missing_ok=True)
            pending.unlink(missing_ok=True)
            self.send('Chưa nhận xác nhận cài đặt từ Mac. Dùng /settings để kiểm tra trạng thái thực tế.')
    def menu502(self,group='main'):
        if group=='settingsmenu':self.settings523();return''')
    w=once(w,"        if text=='/menu':self.menu502();return","        if text=='/menu':self.menu502();return\n        if text=='/settings' or text in SETTINGS_ACTIONS523:self.settings_command523(text);return")
    w=once(w,"        self.app_update_result512()\n        if self.pending:","        self.app_update_result512()\n        self.settings_tick523()\n        if self.pending:")
    w=once(w,"[('Bắt đầu ASO','run'),('Cập nhật ASO','updateaso')]],","[('Bắt đầu ASO','run'),('Cập nhật ASO','updateaso')],[('Cài đặt ASO','settingsmenu')]],")
    w=once(w,"MENU_ACTIONS502=frozenset(action for rows in MENU_ROWS502.values()",r'''SETTINGS_ACTIONS523={
    '/loginon':('login',True),'/loginoff':('login',False),
    '/hiddenon':('hidden',True),'/hiddenoff':('hidden',False),
    '/benchsendon':('benchsend',True),'/benchsendoff':('benchsend',False),
    '/spliton':('split',True),'/splitoff':('split',False)
}
MENU_TITLES502['settingsmenu']='Cài đặt All Self'
MENU_ROWS502['settingsmenu']=[
    [('Tự mở: bật','loginon'),('Tắt','loginoff')],
    [('Mở ẩn: bật','hiddenon'),('Tắt','hiddenoff')],
    [('Gửi khi đo: bật','benchsendon'),('Tắt','benchsendoff')],
    [('Tự chia batch: bật','spliton'),('Tắt','splitoff')],
    [('Xem trạng thái','settings')]
]
MENU_ACTIONS502=frozenset(action for rows in MENU_ROWS502.values()''')
    w=once(w,"        if files and (len(files)>=10 or total+20*1024*1024>100*1024*1024):","        if files and (len(files)>=10 or total+20*1024*1024>100*1024*1024):\n            if d.get('mode521')=='batch' and self.snapshot().get('auto_split523') is False:\n                self.send('Tự chia batch đang tắt; nhóm đã đầy. Dùng /sendbatch rồi /batch và gửi lại tệp này.');return True")
    w=once(w,"                '/batch – gom ảnh và tệp khác nhóm; /sendbatch – chốt nhóm\\n'","                '/batch – gom ảnh và tệp khác nhóm; /sendbatch – chốt nhóm\\n'\n                '/settings – bật/tắt mở cùng hệ thống, mở ẩn, gửi khi đo và tự chia batch\\n'")
    w=once(w,'MODULE_VERSION508="1.0.12"','MODULE_VERSION508="1.0.13"')
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521()',r'''def settings_selftest523():
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        sent=[];b=Bot(root,session,lambda m,p=None:sent.append((m,p)));b.owner=8
        def msg(uid,text,kind='private'):return {'update_id':1,'message':{'chat':{'type':kind,'id':uid},'from':{'id':uid},'text':text}}
        write(session/'snapshot.json',{'epoch':time.time(),'telegram_settings_abi523':1,'telegram_ingress_abi':1,'worker':True,'busy':True})
        req=session/'settings-request523.json';pending=session/'settings-pending523.json';result=session/'settings-result523.json'
        write(session/'request.json',{'id':'77','text':'ảnh đang chờ'})
        b.handle(msg(7,'/loginon'));b.handle(msg(8,'/loginon','group'));assert not req.exists()
        b.handle(msg(8,'/benchsendon'));d=read(req,{})
        assert d['key']=='benchsend' and d['enabled'] is True and read(session/'request.json')['id']=='77'
        b.handle(msg(8,'/hiddenoff'));assert read(req,{})==d
        req.unlink();write(result,{'id':'wrong','message':'wrong'});b.settings_tick523();assert pending.exists()
        write(result,{'id':d['id'],'message':'Mac xác nhận bật'});b.settings_tick523()
        assert not pending.exists() and not result.exists()
        assert any(p and p.get('text')=='Mac xác nhận bật' for _,p in sent)
        b.handle(msg(8,'/splitoff'));assert read(req,{})['enabled'] is False
        old=read(pending,{});old['epoch']=time.time()-46;write(pending,old);b.settings_tick523()
        assert not req.exists() and not pending.exists()
        assert 'loginon' in MENU_ACTIONS502 and 'settings' in MENU_ACTIONS502
        write(session/'snapshot.json',{'epoch':time.time()})
        b.handle(msg(8,'/loginoff'));assert not req.exists()
    print('ALLSELF_TELEGRAM_SETTINGS_523_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523()''')
    return w
edit('telegram_bot.py',telegram523)

def swift523(w):
    w=once(w,'var launchItem522:NSMenuItem?,hiddenItem522:NSMenuItem?,liveSendItem522:NSMenuItem?','var launchItem522:NSMenuItem?,hiddenItem522:NSMenuItem?,liveSendItem522:NSMenuItem?,splitItem523:NSMenuItem?')
    w=once(w,'    func syncStartupMenu522(){',r'''    var autoSplit523:Bool{UserDefaults.standard.object(forKey:"autoSplit523")==nil || UserDefaults.standard.bool(forKey:"autoSplit523")}
    func loginStatus523()->String{
        if #available(macOS 13.0,*) {
            switch SMAppService.mainApp.status {
            case .enabled:return "Bật"
            case .requiresApproval:return "Cần phê duyệt trong Cài đặt hệ thống"
            case .notRegistered:return "Tắt"
            case .notFound:return "Không tìm thấy mục đăng nhập"
            @unknown default:return "Chưa xác nhận"
            }
        }
        return "Cần macOS 13 trở lên"
    }
    @objc func toggleSplit523(){UserDefaults.standard.set(!autoSplit523,forKey:"autoSplit523");syncStartupMenu522()}
    func remoteSettingsTick523(_ session:URL){
        let file=session.appendingPathComponent("settings-request523.json")
        let req=telegramRead(file)
        guard let id=req["id"] as? String,id.range(of:"^[0-9a-f]{32}$",options:.regularExpression) != nil,
              let key=req["key"] as? String,let enabled=req["enabled"] as? Bool,
              let epoch=req["epoch"] as? Double else{return}
        do{try FileManager.default.removeItem(at:file)}catch{return}
        func reply(_ message:String){try? telegramWrite(["id":id,"message":message],to:session.appendingPathComponent("settings-result523.json"))}
        guard abs(Date().timeIntervalSince1970-epoch)<30,!asoUpdatePending512,!quitting else{reply("Yêu cầu cài đặt hết hạn hoặc ASO đang cập nhật; chưa thay đổi.");return}
        switch key {
        case "login":
            if #available(macOS 13.0,*) {
                do{
                    let service=SMAppService.mainApp
                    let current=service.status
                    if enabled {
                        if current != .enabled && current != .requiresApproval {try service.register()}
                    }else if current == .enabled || current == .requiresApproval {try service.unregister()}
                    syncStartupMenu522()
                    reply("Mở cùng hệ thống · "+loginStatus523())
                }catch{reply("Không đổi được mục đăng nhập: "+error.localizedDescription)}
            }else{reply("Mở cùng hệ thống cần macOS 13 trở lên.")}
        case "hidden":
            UserDefaults.standard.set(enabled,forKey:"hiddenLaunch522");syncStartupMenu522()
            reply("Ẩn cửa sổ khi mở · "+(hiddenLaunch522 ? "Bật":"Tắt")+" (áp dụng lần mở tiếp theo).")
        case "benchsend":
            UserDefaults.standard.set(enabled,forKey:"liveTelegram522");syncStartupMenu522()
            append("ALLSELF_TELEGRAM_SETTINGS_523 "+(liveTelegram522 ? "Cho phép gửi khi benchmark.":"Chờ benchmark trước khi gửi.")+"\n")
            reply("Gửi Telegram khi benchmark · "+(liveTelegram522 ? "Bật; có thể ảnh hưởng số liệu đo.":"Tắt; giữ hàng chờ."))
        case "split":
            UserDefaults.standard.set(enabled,forKey:"autoSplit523");syncStartupMenu522()
            reply("Tự chia /batch · "+(autoSplit523 ? "Bật":"Tắt"))
        default:reply("Cài đặt không hợp lệ; chưa thay đổi.")
        }
    }
    func syncStartupMenu522(){
        splitItem523?.state=autoSplit523 ? .on:.off''')
    w=once(w,'sm.addItem(NSMenuItem.separator());sm.addItem(withTitle:"Hiện cửa sổ"','splitItem523=sm.addItem(withTitle:"Tự chia batch Telegram",action:#selector(toggleSplit523),keyEquivalent:"");splitItem523?.target=self\n        sm.addItem(NSMenuItem.separator());sm.addItem(withTitle:"Hiện cửa sổ"')
    w=once(w,'tickASOUpdate512();if quitting{return}','tickASOUpdate512();if quitting{return}\n        remoteSettingsTick523(session)')
    w=once(w,'let snapshot:[String:Any]=["telegram_live_send522":liveTelegram522,','let snapshot:[String:Any]=["telegram_settings_abi523":1,"login_status523":loginStatus523(),"hidden_launch523":hiddenLaunch522,"auto_split523":autoSplit523,"telegram_live_send522":liveTelegram522,')
    return w
edit('main.swift',swift523)


# 5.24: preflight the exact remote updater before any shutdown; persist
# consumed update IDs across sessions so a redelivered command cannot loop.
def telegram524(w):
    at=w.index("def app_update_worker512(root,pid):")
    w=w[:at]+r'''
def app_update_preflight524():
    current=module_app_version508()
    # Unknown local version is a failure, not permission to stop the app.
    local=app_version_tuple512(current)
    url='https://github.com/trisanghy/open-media-player.git'
    ref='refs/heads/tools/allself-web'
    args=['/usr/bin/git','ls-remote','--exit-code',url,ref]
    line=subprocess.run(args,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=12,check=True).stdout.decode().strip().split()
    if len(line)!=2 or line[1]!=ref or not re.fullmatch(r'[0-9a-f]{40}',line[0]):raise ValueError('source')
    sha=line[0]
    data=subprocess.run(['/usr/bin/curl','--proto','=https','--proto-redir','=https','-fsSL','--connect-timeout','8','--max-time','15','https://raw.githubusercontent.com/trisanghy/open-media-player/'+sha+'/tools/allself/update.command'],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=18,check=True).stdout
    target=app_update_target512(data)
    return current,target,app_version_tuple512(target)>local

'''+w[at:]
    w=once(w,"    def request_app_update512(self,u):\n        d=self.snapshot()",r'''    def consume_updateaso524(self,u):
        rid=str(u.get('update_id',''))
        if not re.fullmatch(r'[0-9]{1,20}',rid) or self.owner is None:return False
        receipt=self.root/'updateaso-receipts524.json'
        if receipt.is_symlink():raise BotError('Tệp xác nhận cập nhật không hợp lệ.')
        old=read(receipt,{})
        now=time.time()
        entries=old.get('ids',{}) if isinstance(old,dict) and old.get('owner')==self.owner and old.get('token_id')==self.token_id else {}
        if not isinstance(entries,dict):entries={}
        entries={k:v for k,v in entries.items() if isinstance(k,str) and type(v) in (float,int) and 0<=now-v<48*3600}
        if rid in entries:return False
        entries[rid]=now
        # At-most-once: record before any side effect, including shutdown.
        # A crash between receipt and request requires a new explicit command.
        write(receipt,{'owner':self.owner,'token_id':self.token_id,'ids':dict(sorted(entries.items(),key=lambda item:item[1])[-256:])})
        return True
    def request_app_update512(self,u):
        if not self.consume_updateaso524(u):return
        d=self.snapshot()''')
    w=once(w,"        if self.capture and self.capture.is_alive():\n            self.send('Đang chụp/quay màn hình; thử lại khi hoàn tất.');return\n        if self.live_thread498 and self.live_thread498.is_alive():",r'''        # Check before stopping live capture, the runner or the application.
        # A repeated /updateaso on the current version is a true no-op.
        import fcntl
        try:
            lock=os.open(self.root/'updateaso512.lock',os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
            with os.fdopen(lock,'a') as lease:
                try:fcntl.flock(lease,fcntl.LOCK_EX|fcntl.LOCK_NB)
                except BlockingIOError:
                    self.send('Bộ cập nhật đang chạy; không khởi động thêm.');return
                current,target,newer=app_update_preflight524()
        except (OSError,ValueError,subprocess.SubprocessError):
            self.send('Chưa kiểm tra được phiên bản trên GitHub; giữ nguyên ASO và benchmark.');return
        if not newer:
            self.send('All Self '+current+' đã mới nhất hoặc mới hơn GitHub ('+target+'). Không cần thoát hay cài lại.');return
        # Recheck the slot after the network preflight.
        d=self.snapshot()
        if d.get('updating_aso') or self.pending or self.stop_request498 is not None or (self.session/'request.json').exists():
            self.send('Có yêu cầu đang xử lý; chưa cập nhật.');return
        if self.capture and self.capture.is_alive():
            self.send('Đang chụp/quay màn hình; thử lại khi hoàn tất.');return
        if self.live_thread498 and self.live_thread498.is_alive():''')
    # Existing test must never contact live GitHub.
    w=once(w,"        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'app_update_abi':1}):",r'''        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'app_update_abi':1}), __import__('unittest.mock',fromlist=['patch']).patch(__name__+'.app_update_preflight524',return_value=('5.23','5.24',True)):''')
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523()',r'''def updateaso_selftest524():
    from unittest.mock import patch
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        write(session/'snapshot.json',{'epoch':time.time(),'app_update_abi':1,'worker':True,'free':False,'busy':True})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        def msg(n,uid=8,kind='private'):
            return {'update_id':n,'message':{'chat':{'id':uid,'type':kind},'from':{'id':uid},'text':'/updateaso'}}
        req=session/'request.json'
        with patch(__name__+'.app_update_preflight524',return_value=('5.24','5.24',False)) as check, patch.object(b,'rtmp_stop497') as stop:
            b.handle(msg(1,7));b.handle(msg(2,8,'group'));assert check.call_count==0
            b.handle(msg(3));b.handle(msg(3))
            assert check.call_count==1 and not req.exists() and not stop.called
        with patch(__name__+'.app_update_preflight524',side_effect=ValueError('network')) as check:
            b.handle(msg(4));assert check.call_count==1 and not req.exists()
        with patch(__name__+'.app_update_preflight524',return_value=('5.23','5.24',True)) as check, patch.object(b,'rtmp_stop497',return_value=True),patch.object(b,'stream_stop486',return_value=True):
            b.handle(msg(5));assert read(req,{})['id']=='5'
            req.unlink()
            c=Bot(root,session,lambda m,p=None:None);c.owner=8
            c.handle(msg(5));assert check.call_count==1 and not req.exists()
        # Test the actual comparison helper without network.
        from types import SimpleNamespace
        for current,target,expected in [('5.24','5.24',False),('5.25','5.24',False),('5.23','5.24',True)]:
            with patch(__name__+'.module_app_version508',return_value=current),patch.object(subprocess,'run',side_effect=[SimpleNamespace(stdout=(('a'*40)+'\trefs/heads/tools/allself-web\n').encode()),SimpleNamespace(stdout=('# All Self Web updater '+target+'. test').encode())]):
                assert app_update_preflight524()==(current,target,expected)
    print('ALLSELF_UPDATEASO_NO_LOOP_524_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524()''')
    w=once(w,'MODULE_VERSION508="1.0.13"','MODULE_VERSION508="1.0.14"')
    return w
edit('telegram_bot.py',telegram524)


# 5.27: keep startup and Telegram settings in the menu only.

# 5.26: chat owns the next Chrome operation, not the measurement worker,
# stale mirror flags, or an unconfirmed older receipt.
def swift526(w):
    w=once(w,'    func refreshControls(){',r'''    // Actual helper ownership is the transport lock. Mirror busy flags
    // describe the last DOM observation and must not lock a new send.
    var chatTransportAvailable526:Bool{
        !quitting && !asoUpdatePending512 && browserHelper==nil && auxiliary==nil &&
        (worker==nil || autoLoop480)
    }
    func refreshControls(){''')
    w=once(w,'        let draftFree=free','        let draftFree=chatTransportAvailable526')
    w=once(w,'let canEdit = !quitting && worker==nil && auxiliary==nil && (browserHelper==nil || activeBrowserAction=="manual-check")','let canEdit = !quitting && !asoUpdatePending512')
    w=once(w,'    func addFiles(_ urls:[URL]){\n        guard !quitting,worker==nil,browserHelper==nil,auxiliary==nil else{return}','    func addFiles(_ urls:[URL]){\n        guard chatTransportAvailable526 else{return}')
    w=once(w,'attachmentPicker.isEnabled = !attachedFiles.isEmpty && browserHelper==nil && worker==nil && auxiliary==nil','attachmentPicker.isEnabled = !attachedFiles.isEmpty && chatTransportAvailable526')
    w=once(w,'    @objc func sendManual(){\n        guard !quitting,worker==nil,browserHelper==nil,auxiliary==nil else{return}\n        let text=chatInput.string,files=attachedFiles','    @objc func sendManual(){\n        guard chatTransportAvailable526 else{chatStatus.stringValue="Đang có tác vụ Chrome; giữ nguyên nháp.";return}\n        let text=chatInput.string,files=attachedFiles')
    # The user's explicit priority request changes the upgrade default once.
    # A deliberate opt-out after 5.26 remains available for strict benchmarks.
    w=once(w,'var liveTelegram522:Bool{UserDefaults.standard.bool(forKey:"liveTelegram522")}','var liveTelegram522:Bool{UserDefaults.standard.object(forKey:"liveTelegram526") as? Bool ?? true}')
    w=once(w,'UserDefaults.standard.set(!liveTelegram522,forKey:"liveTelegram522")','UserDefaults.standard.set(!liveTelegram522,forKey:"liveTelegram526")')
    w=once(w,'UserDefaults.standard.set(enabled,forKey:"liveTelegram522")','UserDefaults.standard.set(enabled,forKey:"liveTelegram526")')
    w=once(w,'let liveLog=(startingLogSend485 || (telegramDuringBenchmark522 && liveTelegram522)) && autoLoop480 && worker != nil && (action=="manual-send" || action=="manual-send-files")','let liveLog=manual && autoLoop480 && worker != nil && ["manual-send","manual-send-files","manual-check"].contains(action)')
    w=once(w,r'''            guard !asoUpdatePending512,(worker==nil || duringBenchmark522),browserHelper==nil,auxiliary==nil else{return}
            if duringBenchmark522 {
                guard !stopRequested,!telegramRestart484,!watchdogRestart509,!manualRunning,!manualBusy,!telegramBusy,pendingDraft458==nil,attachedFiles.isEmpty,chatInput.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
            }
            if live && (telegramBusy || manualBusy) {return}''',r'''            // A running owned measurement is not a Chrome write. Preserve
            // local drafts and the prior receipt; the backend checks the live
            // composer and still takes its exclusive send lock.
            guard chatTransportAvailable526,(worker==nil || duringBenchmark522) else{return}''')
    w=once(w,'let snapshot:[String:Any]=["telegram_settings_abi523":1,','let snapshot:[String:Any]=["chat_transport_abi526":1,"chat_transport_idle526":chatTransportAvailable526 && (worker==nil || liveTelegram522),"telegram_settings_abi523":1,')
    # /stop stops the optimization, not an unrelated chat delivery already
    # handed to Chrome. A manual Stop button can still cancel browser tasks.
    w=once(w,'                if active {stop()}\n                telegramRestart484=false;autoLoop480=false;autoNextScheduled480=false',r'''                if active{
                    watchdogRestart509=false;watchdogCheck509=false
                    telegramRestart484=false;autoLoop480=false;autoNextScheduled480=false
                    stopRequested=worker != nil
                    signalStop(worker)
                    refreshControls()
                }
                telegramRestart484=false;autoLoop480=false;autoNextScheduled480=false''')
    # Do not let automatic receipt checks or watchdog restarts steal the
    # browser from a pending user request.
    w=once(w,'if !self.watchdogRestart509 && self.manualMode && state=="chat" && self.testMirrorMode.isEmpty','if !self.telegramPriority517() && !self.watchdogRestart509 && self.manualMode && state=="chat" && self.testMirrorMode.isEmpty')
    w=once(w,'guard autoLoop480,!stopRequested,chatWatchdog509.expired(now) else{return}','guard autoLoop480,!stopRequested,browserHelper==nil,!telegramPriority517(),chatWatchdog509.expired(now) else{return}')
    w=once(w,'            guard worker==nil,browserHelper==nil,auxiliary==nil,mirrorProcess==nil,!mirrorRunning else{return}','            guard worker==nil,browserHelper==nil,auxiliary==nil,mirrorProcess==nil,!mirrorRunning,!telegramPriority517() else{return}')
    w=once(w,'        guard now<asoUpdateDeadline512 else{fail("All Self: runner chưa dừng an toàn; hủy cập nhật.");return}','        if telegramPriority517(){fail("All Self: hủy cập nhật đang chờ để ưu tiên tin nhắn mới.");return}\n        guard now<asoUpdateDeadline512 else{fail("All Self: runner chưa dừng an toàn; hủy cập nhật.");return}')
    return w
edit('main.swift',swift526)

def telegram526(w):
    # An unfinished collection is not a deliverable and must not starve
    # independent text; sealed entries remain FIFO, with the active claim
    # always serialized and never replayed.
    w=once(w,"'count':sum(d.get('state') in ('collecting','queued','claimed') for _,d in rows)","'count':sum(d.get('state') in ('queued','claimed') for _,d in rows)")
    w=once(w,"            if d.get('state')=='collecting':return\n            if d.get('state')!='queued':continue","            if d.get('state')!='queued':continue")
    w=once(w,"        self.send('Đã lưu '+('ảnh/tệp và chú thích' if files else 'tin nhắn')+' vào hàng đợi ưu tiên; không cần gửi lại.')",r'''        if self.pending and self.pending[0]==rid:
            self.send('Đã chuyển '+('tệp và chú thích' if files else 'tin nhắn')+' tới Mac; đang chờ xác minh gửi.')
        else:
            self.send('Đã lưu '+('ảnh/tệp và chú thích' if files else 'tin nhắn')+' vào hàng đợi ưu tiên; không cần gửi lại.')''')
    # A consumed request with a lost completion can otherwise monopolize
    # the entire inbox until the old 220/470/650 second budget expires.
    # Require fresh distinct idle snapshots for six seconds; do not resend.
    w=once(w,'    def tick(self):',r'''    def lost_claim526(self,rid,waiting):
        snap=self.snapshot()
        epoch=snap.get('epoch')
        if (waiting or snap.get('chat_transport_abi526')!=1 or
            snap.get('chat_transport_idle526') is not True or
            type(epoch) not in (int,float) or abs(time.time()-epoch)>5 or
            (self.session/'request.json').exists() or
            read(self.session/'result.json',{}).get('id')==rid):
            self.idle_claim526=None
            return False
        now=time.monotonic()
        prior=getattr(self,'idle_claim526',None)
        if prior is None or prior[0]!=rid or epoch<prior[2] or now-prior[3]>5:
            self.idle_claim526=(rid,now,epoch,now)
            return False
        if epoch==prior[2]:
            return False
        self.idle_claim526=(rid,prior[1],epoch,now)
        return now-prior[1]>=6

    def tick(self):''')
    w=once(w,"                if not waiting and time.monotonic()-started>budget:",r'''                lost=self.lost_claim526(req,waiting) if queued else False
                if not waiting and (lost or time.monotonic()-started>budget):''')
    # Revise the actual album integration selftest: independent text may
    # complete before a group that has not finished collecting.
    w=once(w,r'''            b.handle(msg(4,'tin tiếp'))
            assert not (session/'request.json').exists()
            p,d=b.ingress_rows517()[0];assert len(d['files'])==2 and d['text']=='ảnh đầu'
            d['last521']=time.time()-6;write(p/'entry.json',d)
            c=Bot(root,session,lambda m,p=None:None);c.owner=8;c.pump517()
            req=read(session/'request.json');assert req['id']=='1' and len(req['files'])==2
            (session/'request.json').unlink();write(session/'result.json',{'id':'1','message':'Đã gửi và xác minh tin nhắn trên Chrome.'});c.tick()
            assert all(not pathlib.Path(x).exists() for x in req['files']) and read(session/'request.json')['id']=='4'
            (session/'request.json').unlink();write(session/'result.json',{'id':'4','message':'Đã gửi và xác minh tin nhắn trên Chrome.'});c.tick()''',r'''            b.handle(msg(4,'tin tiếp'))
            assert read(session/'request.json')['id']=='4'
            p,d=b.ingress_rows517()[0];assert len(d['files'])==2 and d['text']=='ảnh đầu'
            d['last521']=time.time()-6;write(p/'entry.json',d)
            c=Bot(root,session,lambda m,p=None:None);c.owner=8;c.pump517()
            assert read(session/'request.json')['id']=='4'
            (session/'request.json').unlink();write(session/'result.json',{'id':'4','message':'Đã gửi và xác minh tin nhắn trên Chrome.'});c.tick()
            req=read(session/'request.json');assert req['id']=='1' and len(req['files'])==2
            (session/'request.json').unlink();write(session/'result.json',{'id':'1','message':'Đã gửi và xác minh tin nhắn trên Chrome.'});c.tick()
            assert all(not pathlib.Path(x).exists() for x in req['files']) and not (session/'request.json').exists()''')
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524()',r'''def chat_priority_selftest526():
    from unittest.mock import patch
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        def snap(t,idle=True):
            return {'epoch':t,'chat_transport_abi526':1,'chat_transport_idle526':idle}
        with patch.object(b,'snapshot',return_value=snap(100)) as state,patch.object(time,'time',return_value=100) as wall,patch.object(time,'monotonic',return_value=10) as mono:
            assert not b.lost_claim526('1',False)
            for t in (101,104,106):
                wall.return_value=t;mono.return_value=t-90;state.return_value=snap(t)
                assert b.lost_claim526('1',False)==(t==106)
            assert not b.lost_claim526('1',True)
            assert not b.lost_claim526('2',False)
            state.return_value=snap(106,False)
            assert not b.lost_claim526('2',False)
            state.return_value=snap(106)
            write(session/'request.json',{'id':'2'})
            assert not b.lost_claim526('2',False)
            (session/'request.json').unlink()
            write(session/'result.json',{'id':'2','message':'verified'})
            assert not b.lost_claim526('2',False)
            (session/'result.json').unlink()
            state.return_value=snap(90)
            assert not b.lost_claim526('2',False)
    print('ALLSELF_CHAT_PRIORITY_526_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526()''')
    w=once(w,'MODULE_VERSION508="1.0.14"','MODULE_VERSION508="1.0.15"')
    return w
edit('telegram_bot.py',telegram526)

# 5.27: expose the real transport wait reason without changing submit locks.
def swift527(w):
    w=once(w,'let snapshot:[String:Any]=["chat_transport_abi526":1,',r'''let transportWait527:String
        if asoUpdatePending512 {transportWait527="update"}
        else if browserHelper != nil {transportWait527="browser:"+activeBrowserAction}
        else if auxiliary != nil {transportWait527="auxiliary"}
        else if worker != nil && !autoLoop480 {transportWait527="worker-not-auto"}
        else if worker != nil && !liveTelegram522 {transportWait527="benchmark-setting-off"}
        else {transportWait527="available"}
        let snapshot:[String:Any]=["chat_transport_wait527":transportWait527,"chat_transport_abi526":1,''')
    w=once(w,'            guard chatTransportAvailable526,(worker==nil || duringBenchmark522) else{return}',r'''            guard chatTransportAvailable526,(worker==nil || duringBenchmark522) else{
                let wait="Telegram đang chờ: "+transportWait527
                if chatStatus.stringValue != wait {
                    chatStatus.stringValue=wait
                    append("ALLSELF_TELEGRAM_WAIT_527 "+transportWait527+"\n")
                }
                return
            }''')
    return w
edit('main.swift',swift527)

# 5.28: app-mode supervisor is measurement-only. Holding controller.lock
# throughout the benchmark caused both native chat and Telegram to fail at
# acquire_manual_locks473 even though the UI reported transport available.
# Keep the actual Chrome submission locks and the old mode's exclusion.
LOCK528=r'''from contextlib import contextmanager

@contextmanager
def supervisor_locks528(root, app_mode, acquire):
    # Always serialize benchmark supervisors. App mode only measures and
    # hands a TXT to the app; it must never own the Chrome controller lock.
    with open(root/'benchmark-controller528.lock','a') as benchmark:
        if not acquire(benchmark):
            yield False
            return
        if app_mode:
            yield True
        else:
            # Legacy mode can send to Chrome, so retain both locks.
            with open(root/'controller.lock','a') as controller:
                yield acquire(controller)

'''
def supervisor528(w):
    w=once(w,"with open(root/'controller.lock','a') as lock:\n    if not controller_lock481(lock):",
        LOCK528+"with supervisor_locks528(root,app_mode,controller_lock481) as locked:\n    if not locked:")
    w=once(w,"ALLSELF_STAGE Controller vẫn giữ khóa sau 90 giây.",
        "ALLSELF_STAGE Khóa benchmark hoặc controller cũ vẫn bận sau 90 giây.")
    w=once(w,"ALLSELF_STAGE Đã lấy khóa controller; tiếp tục benchmark.",
        "ALLSELF_STAGE Đã lấy khóa supervisor; app-mode tách khóa chat.")
    return w
edit('supervise.py',supervisor528)

def web528(w):
    # Previously the controller lock implicitly suppressed idle tab cleanup
    # during measurement. Preserve that suppression with the new lock.
    # Lock order matches the legacy supervisor: benchmark, then controller.
    return once(w,"def idle_single_manual():\n",r'''def idle_single_manual():
    ROOT.mkdir(parents=True,exist_ok=True)
    with open(ROOT/'benchmark-controller528.lock','a') as benchmark:
        try:fcntl.flock(benchmark,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:return
        return idle_single_manual528()

def idle_single_manual528():
''')
edit('web.py',web528)

# Test the exact emitted helper with real OS locks across subprocesses.
# This runs before packaging, on both the source installer and macOS CI.
def lock_selftest528():
    import fcntl,subprocess
    from pathlib import Path
    namespace={}
    exec(compile(LOCK528,'supervisor-lock528','exec'),namespace)
    lease=namespace['supervisor_locks528']
    def acquire(f):
        try:fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB);return True
        except BlockingIOError:return False
    probe_code='import fcntl,sys; f=open(sys.argv[1],"a"); fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB)'
    def free(path):
        return subprocess.run([sys.executable,'-c',probe_code,str(path)],capture_output=True,timeout=5).returncode==0
    with tempfile.TemporaryDirectory() as d:
        root=Path(d);bench=root/'benchmark-controller528.lock';ctl=root/'controller.lock';delivery=root/'chrome-delivery.lock'
        with lease(root,True,acquire) as ok:
            assert ok and not free(bench) and free(ctl) and free(delivery)
            with lease(root,True,acquire) as other:assert not other
            with lease(root,False,acquire) as legacy:assert not legacy
            with open(ctl,'a') as c,open(delivery,'a') as s:
                assert acquire(c) and acquire(s) and not free(ctl) and not free(delivery)
        assert free(bench) and free(ctl) and free(delivery)
        with open(ctl,'a') as c:
            assert acquire(c)
            with lease(root,True,acquire) as ok:assert ok and not free(bench)
            with lease(root,False,acquire) as ok:assert not ok
        with lease(root,False,acquire) as ok:assert ok and not free(bench) and not free(ctl)
        assert free(bench) and free(ctl)
    print('ALLSELF_CHAT_LOCK_528_SELFTEST_OK')
lock_selftest528()

# 5.29: a stale inline callback replayed after updating can return HTTP 400
# forever, preventing newer Telegram commands from being processed.
def telegram529(w):
    w=once(w,'class BotError(Exception): pass',r'''class BotError(Exception): pass
class BotHTTP529(BotError):
    def __init__(self,method,code,reason=''):
        self.method=method;self.code=code
        super().__init__('Telegram HTTP '+str(code)+' · '+method+(' · '+reason if reason else ''))
def http_reason529(error):
    # Never expose raw Telegram responses, URLs, or credentials.
    try:
        obj=json.loads(error.read(8192));d=str(obj.get('description','')).lower()
    except (OSError,ValueError,AttributeError):return ''
    if 'query is too old' in d or 'query id is invalid' in d:return 'callback expired'
    if 'chat not found' in d:return 'chat not found'
    if 'message is too long' in d:return 'message too long'
    if 'webhook' in d:return 'webhook conflict'
    if 'message text is empty' in d:return 'empty message'
    return ''
''')
    w=once(w,"        except urllib.error.HTTPError as e:raise BotError('Telegram HTTP '+str(e.code)) from None",r'''        except urllib.error.HTTPError as e:
            raise BotHTTP529(method,e.code,http_reason529(e)) from None''')
    # Locate the Bot poll loop, not the separate streaming run method.
    at=w.index("        me=self.call('getMe');name=me.get('username','');self.bot_username519=name")
    run=w.rindex('    def run(self):',0,at)
    w=w[:run]+r'''    def dispatch529(self,u):
        try:self.handle(u)
        except BotHTTP529 as e:
            # An expired callback must not execute its action. A permanently
            # rejected reply must not replay a possibly completed side effect.
            if e.code!=400 or e.method not in ('answerCallbackQuery','sendMessage'):raise
            try:write(self.root/'last-http400-529.json',{'method':e.method,'status':str(e),'update_id':u.get('update_id'),'epoch':time.time()})
            except OSError:pass
'''+w[run:]
    w=once(w,'                    try:self.handle(u)\n                    except SystemExit:', '                    try:self.dispatch529(u)\n                    except SystemExit:')
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526()',r'''def reconnect_selftest529():
    from unittest.mock import patch
    import io
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session);b.owner=8
        err=urllib.error.HTTPError('https://example.invalid',400,'bad',{},io.BytesIO(b'{"description":"Bad Request: query is too old and response timeout expired or query ID is invalid"}'))
        with patch.object(OPENER,'open',side_effect=err):
            try:b.api('answerCallbackQuery',{})
            except BotHTTP529 as e:assert e.code==400 and e.method=='answerCallbackQuery' and 'callback expired' in str(e)
            else:raise AssertionError('missing typed HTTP error')
        old={'update_id':1,'callback_query':{'id':'expired','from':{'id':8},'message':{'chat':{'id':8,'type':'private'}},'data':'as502:photo'}}
        fresh={'update_id':2,'message':{'chat':{'id':8,'type':'private'},'from':{'id':8},'text':'/run'}}
        def fake(method,params=None):
            if method=='answerCallbackQuery':raise BotHTTP529(method,400,'callback expired')
        b.call=fake
        with patch.object(b,'capture_screen') as capture,patch.object(b,'snapshot',return_value={'telegram_run_abi':1,'free':True,'busy':False}):
            b.dispatch529(old);capture.assert_not_called()
            assert read(root/'last-http400-529.json',{})['update_id']==1
            b.dispatch529(fresh);assert read(session/'request.json',{})['command']=='run'
        with patch.object(b,'handle',side_effect=BotHTTP529('getUpdates',503)):
            try:b.dispatch529(fresh)
            except BotHTTP529 as e:assert e.code==503
            else:raise AssertionError('transient error swallowed')
        with patch.object(b,'handle',side_effect=BotHTTP529('sendMessage',400,'chat not found')):
            b.dispatch529(fresh)
            assert read(root/'last-http400-529.json',{})['method']=='sendMessage'
            assert read(session/'request.json',{})['command']=='run'
    print('ALLSELF_TELEGRAM_RECONNECT_529_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529()''')
    return once(w,'MODULE_VERSION508="1.0.15"','MODULE_VERSION508="1.0.16"')
edit('telegram_bot.py',telegram529)

# 5.30: custom RTMP duration enforced in the publishing worker.
def telegram530(w):
    w=once(w,"    return (m[1] or 'start') if m else None\ndef rtmp_watch_url507(cfg):",r'''    if m:return m[1] or 'start'
    duration=re.fullmatch(r'/rtmp ?([0-9]{1,9})',text)
    if duration:
        n=int(duration[1])
        return 'minutes:'+str(n) if 1<=n<=1440 else 'minutes:invalid'
    return None
def rtmp_minutes530(value):
    try:n=int(value)
    except (ValueError,TypeError):return 10
    return n if 1<=n<=1440 else 10
def rtmp_duration530(test,value):
    return 60 if test else 60*rtmp_minutes530(value)
def rtmp_watch_url507(cfg):''')
    w=once(w,'    def rtmp_control497(self,cmd):\n',r'''    def rtmp_control497(self,cmd):
        minutes=10
        if cmd.startswith('minutes:'):
            value=cmd.split(':',1)[1]
            if value=='invalid':
                self.send('Thời lượng RTMP hợp lệ: 1–1440 phút. Ví dụ /rtmp5.');return
            minutes=rtmp_minutes530(value);cmd='start'
''')
    w=once(w,"'ALLSELF_RTMP_TEST500':'1' if cmd=='test' else '0','ALLSELF_RTMP_ENCODER501':","'ALLSELF_RTMP_TEST500':'1' if cmd=='test' else '0','ALLSELF_RTMP_MINUTES530':str(minutes),'ALLSELF_RTMP_ENCODER501':")
    w=once(w,"' FPS. Mở livestream trong kênh Telegram đã cấu hình. Chỉ phát màn hình, không thu micro.')","' FPS · tự dừng sau '+str(minutes)+' phút. Mở livestream trong kênh Telegram đã cấu hình. Chỉ phát màn hình, không thu micro.')")
    w=once(w,"        deadline=time.monotonic()+(60 if test else 600)",r'''        minutes=rtmp_minutes530(os.environ.get('ALLSELF_RTMP_MINUTES530','10'))
        deadline=time.monotonic()+rtmp_duration530(test,minutes)
        timeout_message='Đã kết thúc 60 giây bảng màu.' if test else 'RTMP tự dừng sau '+str(minutes)+' phút.' ''')
    if w.count("'Đã kết thúc 60 giây bảng màu.' if test else 'RTMP tự dừng sau 10 phút.'")!=2:raise SystemExit('RTMP duration end anchors')
    w=w.replace("'Đã kết thúc 60 giây bảng màu.' if test else 'RTMP tự dừng sau 10 phút.'","timeout_message")
    # The base installer has multiple help representations; do not fail packaging on a text-only change.
    w=w.replace('/rtmp – phát màn hình vào kênh Telegram đã cấu hình trên Mac','/rtmp – phát màn hình vào kênh Telegram đã cấu hình trên Mac (10 phút); /rtmp1, /rtmp5, /rtmp30 – số phút (1–1440); /rtmp 480 – 480 phút')
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529()',r'''def rtmp_duration_selftest530():
    from unittest.mock import patch
    for cmd,expected in [('/rtmp','start'),('/rtmp1','minutes:1'),('/rtmp5','minutes:5'),('/rtmp30','minutes:30'),('/rtmp1440','minutes:1440'),('/rtmp0','minutes:invalid'),('/rtmp1441','minutes:invalid'),('/rtmp480','480'),('/rtmp720','720'),('/rtmp1080','1080'),('/rtmp 480','minutes:480'),('/rtmpoff','off'),('/rtmptest','test'),('/rtmpstatus','status'),('/rtmpfps15','fps15'),('/rtmp-1',None)]:
        assert rtmp_command497(cmd)==expected,(cmd,expected)
    assert rtmp_duration530(False,'1')==60
    assert rtmp_duration530(False,'30')==1800
    assert rtmp_duration530(False,'invalid')==600
    assert rtmp_duration530(True,'30')==60
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        with patch(__name__+'.rtmp_destination497',return_value='rtmps://example.invalid/s/test'),patch.object(subprocess,'Popen') as spawn,patch.object(b,'rtmp_stop497',return_value=True):
            b.rtmp_control497('minutes:invalid');spawn.assert_not_called()
            b.rtmp_control497('minutes:1')
            assert spawn.call_args.kwargs['env']['ALLSELF_RTMP_MINUTES530']=='1'
            assert spawn.call_args.kwargs['env']['ALLSELF_RTMP_TEST500']=='0'
            b.rtmp_control497('start')
            assert spawn.call_args.kwargs['env']['ALLSELF_RTMP_MINUTES530']=='10'
            b.rtmp_control497('test')
            assert spawn.call_args.kwargs['env']['ALLSELF_RTMP_TEST500']=='1'
    print('ALLSELF_RTMP_DURATION_530_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530()''')
    return once(w,'MODULE_VERSION508="1.0.16"','MODULE_VERSION508="1.0.17"')
edit('telegram_bot.py',telegram530)

# Telegram 1.0.18: a new Live command replaces the old photo message.
def telegram531(w):
    w=once(w,'        if cmd==\'off\':\n            self.live_cancel498.set()',r'''        if cmd=='off':
            self.live_restart531=None
            self.live_cancel498.set()''')
    w=once(w,"        if cmd!='start':self.live_interval498=int(cmd)\n        self.live_revision502+=1\n        if active:\n            self.send('Live ảnh đang dừng; thử lại sau.' if self.live_cancel498.is_set() else 'Đã đổi nhịp Live ảnh: '+str(self.live_interval498)+' giây/ảnh.');return",r'''        if active:
            # Never wait for a capture/upload on the Telegram polling thread.
            # Coalesce multiple restart commands, most recent interval wins.
            self.live_restart531=cmd
            self.live_cancel498.set()
            return
        self.live_restart531=None
        if cmd!='start':self.live_interval498=int(cmd)
        self.live_revision502+=1''')
    w=once(w,"        self.live_thread498.start()\n    def stop_tick498(self):",r'''        self.live_thread498.start()
    def live_restart_tick531(self):
        cmd=getattr(self,'live_restart531',None)
        if cmd is None or (self.live_thread498 and self.live_thread498.is_alive()):return
        self.live_restart531=None
        if not self.snapshot().get('updating_aso'):
            self.live_control498(cmd)
    def stop_tick498(self):''')
    w=once(w,'    def tick(self):\n        self.stream_tick486()', '    def tick(self):\n        self.live_restart_tick531()\n        self.stream_tick486()')
    w=once(w,"                    with contextlib.suppress(Exception):self.send(str(e) if type(e) is RuntimeError else 'Live ảnh đã dừng; kiểm tra quyền màn hình và mạng.')\n        self.live_thread498=threading.Thread",r'''                    with contextlib.suppress(Exception):self.send(str(e) if type(e) is RuntimeError else 'Live ảnh đã dừng; kiểm tra quyền màn hình và mạng.')
            finally:
                # Freeze the previous message, remove its controls and mark it
                # ended. Best effort: API failure must not block the next session.
                if self.live_message498 is not None and self.owner==owner and self.token==token:
                    with contextlib.suppress(Exception):
                        self.call('editMessageCaption',{'chat_id':owner,'message_id':self.live_message498,'caption':'All Self · Live View · Đã kết thúc\n'+time.strftime('%H:%M:%S'),'reply_markup':{'inline_keyboard':[]}})
        self.live_thread498=threading.Thread''')
    w=once(w,"        if self.live_thread498 and self.live_thread498.is_alive():\n            self.live_cancel498.set();self.live_thread498.join(timeout=3)","        self.live_restart531=None\n        if self.live_thread498 and self.live_thread498.is_alive():\n            self.live_cancel498.set();self.live_thread498.join(timeout=3)")
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530()',r'''def live_restart_selftest531():
    from unittest.mock import patch
    from types import SimpleNamespace
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        running=True
        b.live_thread498=SimpleNamespace(is_alive=lambda:running)
        b.live_message498=123
        b.live_control498('1');assert b.live_cancel498.is_set() and b.live_restart531=='1' and b.live_message498==123
        b.live_control498('5');assert b.live_restart531=='5'
        with patch.object(b,'live_control498') as start:
            b.live_restart_tick531();start.assert_not_called()
            running=False
            b.live_restart_tick531();start.assert_called_once_with('5')
            b.live_restart_tick531();assert start.call_count==1
        with patch.object(threading,'Thread') as thread:
            b.live_control498('1')
            assert b.live_message498 is None and not b.live_cancel498.is_set() and b.live_interval498==1
            thread.return_value.start.assert_called_once()
        b.live_thread498=SimpleNamespace(is_alive=lambda:True)
        b.live_control498('2');b.live_control498('off')
        assert b.live_restart531 is None and b.live_cancel498.is_set()
    print('ALLSELF_LIVE_RESTART_531_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531()''')
    return once(w,'MODULE_VERSION508="1.0.17"','MODULE_VERSION508="1.0.18"')
edit('telegram_bot.py',telegram531)

# Telegram 1.0.19: /update quiesces only Telegram-owned work, never the benchmark.
def telegram532(w):
    w=once(w,"        if self.pending or self.stop_request498 is not None or (self.capture and self.capture.is_alive()) or (self.live_thread498 and self.live_thread498.is_alive()) or any(p is not None and p.poll() is None for p in (self.stream_proc,self.rtmp_proc497)):",r'''        if cmd=='update':
            if self.snapshot().get('updating_aso'):
                self.send('All Self đang cập nhật toàn bộ; chưa cập nhật riêng module.');return
            if getattr(self,'module_update532',None) is not None:
                self.send('Đã nhận /update; đang tự dọn tác vụ, không cần gửi lại.');return
            self.module_update532=time.monotonic()
            self.module_stopping532=set()
            self.live_restart531=None
            self.live_cancel498.set()
            self.send('Đã nhận /update. Tự dừng Live/RTMP/WebRTC, chờ tin đang gửi hoặc quay đang hoàn tất; giữ hàng đợi, không dừng benchmark.')
            return
        if getattr(self,'module_update532',None) is not None:
            self.send('Đang chuẩn bị cập nhật module; chưa thực hiện lệnh này.');return
        if self.pending or self.stop_request498 is not None or (self.capture and self.capture.is_alive()) or (self.live_thread498 and self.live_thread498.is_alive()) or any(p is not None and p.poll() is None for p in (self.stream_proc,self.rtmp_proc497)):''')
    # Keep the shared installer/rollback path, but give the deferred update
    # its own entry after all blockers are clear and the poll offset is acknowledged.
    w=once(w,"        try:\n            store=module_store508(self.root)\n            if cmd=='update':","        self.apply_module532(cmd)\n    def apply_module532(self,cmd):\n        try:\n            store=module_store508(self.root)\n            if cmd=='update':")
    w=once(w,'    def settings523(self):',r'''    def module_quiesce532(self):
        if getattr(self,'module_update532',None) is None:return
        self.live_restart531=None
        self.live_cancel498.set()
        for attr,cleanup in (('rtmp_proc497',self.rtmp_stop497),('stream_proc',self.stream_stop486)):
            proc=getattr(self,attr)
            if proc is None:continue
            if proc.poll() is not None:
                cleanup()
            elif proc not in self.module_stopping532:
                try:proc.terminate()
                except ProcessLookupError:pass
                self.module_stopping532.add(proc)
        # Never SIGKILL a relay parent that may still be cleaning its FFmpeg child.
        if time.monotonic()-self.module_update532>90 and any(p is not None and p.poll() is None for p in (self.rtmp_proc497,self.stream_proc)):
            self.module_update532=None
            self.send('Chưa xác nhận luồng video đã dừng; giữ nguyên module, tránh bỏ sót tiến trình phát.')
    def module_update_tick532(self,offset):
        if getattr(self,'module_update532',None) is None:return
        if self.snapshot().get('updating_aso'):
            self.module_update532=None;return
        if self.pending or self.stop_request498 is not None or (self.session/'request.json').exists() or (self.session/'settings-pending523.json').exists():return
        if (self.capture and self.capture.is_alive()) or (self.live_thread498 and self.live_thread498.is_alive()):return
        if any(p is not None for p in (self.rtmp_proc497,self.stream_proc)):return
        # Confirm every already processed Telegram update before switching child.
        # Updates returned by this call are NOT acknowledged beyond offset.
        self.call('getUpdates',{'offset':offset,'timeout':0,'limit':1,'allowed_updates':['message','callback_query']})
        self.module_update532=None
        self.apply_module532('update')
    def settings523(self):''')
    # Continue adopting already claimed items but never dispatch another while
    # updating; durable text, photos, albums, and documents stay queued.
    w=once(w,"        if request.exists():return\n        for p,d in rows:\n            if d.get('state')!='queued':continue","        if request.exists() or getattr(self,'module_update532',None) is not None:return\n        for p,d in rows:\n            if d.get('state')!='queued':continue")
    w=once(w,"        if uid!=self.owner:return\n",r'''        if uid!=self.owner:return
        if getattr(self,'module_update532',None) is not None and not (m.get('photo') or m.get('document') or m.get('video')):
            command=text.split(' ',1)[0]
            if command.startswith('/') and command not in ('/update','/version','/status','/h','/help','/menu','/chat','/log','/send','/batch','/sendbatch','/livestatus','/rtmpstatus','/ststatus'):
                self.send('Đang tự cập nhật module; chưa thực hiện lệnh này.');return
''')
    w=once(w,"    def tick(self):\n        self.live_restart_tick531()","    def tick(self):\n        self.module_quiesce532()\n        self.live_restart_tick531()")
    w=once(w,"                self.tick();self.state('Bot @'+name+","                self.tick();self.module_update_tick532(offset);self.state('Bot @'+name+")
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531()',r'''def auto_module_selftest532():
    from unittest.mock import patch,Mock
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        sent=[];b=Bot(root,session,lambda m,p=None:sent.append((m,p)));b.owner=8
        write(session/'snapshot.json',{'epoch':time.time(),'telegram_ingress_abi':1,'worker':True,'free':False,'busy':True})
        p=Mock();p.poll.return_value=None;b.rtmp_proc497=p
        q=Mock();q.poll.return_value=None;b.stream_proc=q
        b.live_thread498=Mock();b.live_thread498.is_alive.return_value=True
        b.live_restart531='1'
        b.pending=('10',time.monotonic())
        with patch.dict(os.environ,{'ALLSELF_MODULE_CHILD508':'1'}),patch.object(b,'apply_module532') as apply:
            b.module_command508('update')
            assert b.live_cancel498.is_set() and b.live_restart531 is None
            b.module_quiesce532();b.module_quiesce532()
            p.terminate.assert_called_once();q.terminate.assert_called_once()
            b.module_update_tick532(20);apply.assert_not_called()
            p.poll.return_value=0;q.poll.return_value=0
            b.module_quiesce532()
            assert b.rtmp_proc497 is None and b.stream_proc is None
            b.live_thread498.is_alive.return_value=False
            b.pending=None
            b.enqueue517({'update_id':21},'queued')
            assert b.ingress_rows517()[0][1]['state']=='queued'
            assert not (session/'request.json').exists()
            b.module_update_tick532(22)
            apply.assert_called_once_with('update')
            assert any(m=='getUpdates' and d['offset']==22 for m,d in sent)
            assert b.module_update532 is None
            b.pump517();assert read(session/'request.json',{})['id']=='21'
            assert not (session/'stop-request498.json').exists()
    print('ALLSELF_MODULE_AUTO_UPDATE_532_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532()''')
    return once(w,'MODULE_VERSION508="1.0.18"','MODULE_VERSION508="1.0.19"')
edit('telegram_bot.py',telegram532)

# Telegram 1.0.20: pace frame starts, not a full sleep after capture/upload.
def telegram533(w):
    w=once(w,'def live_upload498(token,owner,message_id,data,caption,markup=None):',r'''def live_wait533(interval,started,now):
    # A slow upload has already consumed the interval. No extra full sleep.
    # One capture/upload at a time; no catch-up burst or queued stale frames.
    return max(.05,float(interval)-max(0.,now-started))
def live_upload498(token,owner,message_id,data,caption,markup=None):''')
    if w.count('cancel.wait(self.live_interval498)')!=2:raise SystemExit('Live pace anchors')
    w=w.replace('cancel.wait(self.live_interval498)','cancel.wait(live_wait533(interval,started,time.monotonic()))')
    w=once(w,'                        if cancel.is_set():break\n                        digest=hashlib.sha256(data).digest()',r'''                        if cancel.is_set():break
                        captured=time.monotonic()
                        digest=hashlib.sha256(data).digest()''')
    w=once(w,"                        caption='All Self · Live View 🔴 LIVE\\n'+time.strftime('%H:%M:%S')+' · '+str(interval)+' giây/ảnh'",r'''                        caption='All Self · Live View 🔴 LIVE\n'+time.strftime('%H:%M:%S')+' · mục tiêu '+str(interval)+' giây/ảnh' ''')
    w=once(w,"+' · cập nhật '+str(self.live_stats502.get('latency',0))+'s (lượt trước)'",r'''+(' · thực tế '+str(self.live_stats502['gap'])+'s/ảnh' if self.live_stats502.get('gap') is not None else '')+('\nChụp/nén '+str(self.live_stats502['capture'])+'s · tải '+str(self.live_stats502['upload'])+'s (lượt trước)' if 'capture' in self.live_stats502 else '')''')
    w=once(w,"                            self.live_stats502={'count':self.live_stats502.get('count',0)+1,'kb':round(len(data)/1024),'latency':round(time.monotonic()-started,2)}",r'''                            finished=time.monotonic()
                            prior=self.live_stats502.get('finished')
                            self.live_stats502={'count':self.live_stats502.get('count',0)+1,'kb':round(len(data)/1024),'latency':round(finished-started,2),'capture':round(captured-started,2),'upload':round(finished-captured,2),'finished':finished,'gap':round(finished-prior,2) if prior is not None else None}''')
    w=once(w,"+' giây/ảnh · '+str(self.live_size502)", "+' giây/ảnh mục tiêu · '+str(self.live_size502)")
    w=once(w,"+str(stats.get('latency',0))+'s' if active else '')",r'''+str(stats.get('latency',0))+'s'+(' · thực tế '+str(stats['gap'])+'s/ảnh' if stats.get('gap') is not None else '') if active else '')''')
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532()',r'''def live_pace_selftest533():
    assert abs(live_wait533(1,0,.3)-.7)<1e-9
    assert live_wait533(1,0,4.73)==.05
    assert live_wait533(2,0,3)==.05
    assert live_wait533(5,0,2)==3
    assert live_wait533(1,1,1)==1
    print('ALLSELF_LIVE_PACE_533_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533()''')
    return once(w,'MODULE_VERSION508="1.0.19"','MODULE_VERSION508="1.0.20"')
edit('telegram_bot.py',telegram533)

# Telegram 1.0.21: limit sender-side RTMP buffering without changing bitrate,
# resolution, frame rate, GOP or TLS. Viewer/server latency is independent.
def telegram534(w):
    w=once(w,"'-maxrate',QUALITY486[height],'-bufsize','4000k','-g'", "'-maxrate',QUALITY486[height],'-bufsize',QUALITY486[height],'-g'")
    w=once(w,"'-avoid_negative_ts','make_zero','-flush_packets','1','-f','flv'", "'-avoid_negative_ts','make_zero','-max_interleave_delta','250000','-flush_packets','1','-f','flv'")
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533()',r'''def rtmp_buffer_selftest534():
    destination='rtmps://dc1-1.rtmp.t.me/s/12345678:testkey'
    for height in (480,720,1080):
        for fps in (15,30):
            for encoder in ('libx264','h264_videotoolbox'):
                args=rtmp_args497('ffmpeg','0',height,fps,destination,False,encoder)
                def opt(name):return args[args.index(name)+1]
                assert opt('-bufsize')==opt('-maxrate')==opt('-b:v')==QUALITY486[height]
                assert opt('-max_interleave_delta')=='250000'
                assert opt('-g')==str(fps*2) and opt('-bf')=='0' and opt('-flush_packets')=='1'
                assert opt('-tls_verify')=='1'
                relay=rtmp_relay_args504(args,destination,12345)
                assert relay[relay.index('-max_interleave_delta')+1]=='250000'
    print('ALLSELF_RTMP_BUFFER_534_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534()''')
    return once(w,'MODULE_VERSION508="1.0.20"','MODULE_VERSION508="1.0.21"')
edit('telegram_bot.py',telegram534)

# Telegram 1.0.22: optional 60 FPS RTMP only; keep WebRTC/defaults unchanged.
def telegram535(w):
    w=once(w,"r'/rtmp(off|status|480|720|1080|fps15|fps30|test|hw|sw|diag|view|open)?'","r'/rtmp(off|status|480|720|1080|fps15|fps30|fps60|test|hw|sw|diag|view|open)?'")
    w=once(w,"elif cmd in ('fps15','fps30'):self.rtmp_fps497=int(cmd[3:])","elif cmd in ('fps15','fps30','fps60'):self.rtmp_fps497=int(cmd[3:])")
    w=once(w,"def rtmp_args497(ffmpeg,index,height,fps,destination,test=False,encoder='libx264'):\n    if height not in QUALITY486 or fps not in (15,30)","def rtmp_args497(ffmpeg,index,height,fps,destination,test=False,encoder='libx264'):\n    if height not in QUALITY486 or fps not in (15,30,60)")
    w=once(w,"[('15 FPS','rtmpfps15'),('30 FPS','rtmpfps30')]","[('15 FPS','rtmpfps15'),('30 FPS','rtmpfps30'),('60 FPS','rtmpfps60')]")
    w=once(w,'/rtmpfps30 ','/rtmpfps30 · /rtmpfps60 ')
    w=once(w,"    for height in (480,720,1080):\n        for fps in (15,30):","    for height in (480,720,1080):\n        for fps in (15,30,60):")
    w=once(w,"    rtmp_loopback503(ff)\n    rtmp_tls_smoke504(ff)",r'''    rtmp_codec60_smoke535(ff)
    rtmp_loopback503(ff)
    rtmp_tls_smoke504(ff)
def rtmp_codec60_smoke535(ff):
    # Real synthetic 480p60 encode/decode; no screen capture or external stream.
    with tempfile.TemporaryDirectory(prefix='allself-rtmp60-') as td:
        out=str(pathlib.Path(td)/'sample60.flv')
        args=rtmp_args497(ff,'0',480,60,out,True)
        for flag in ('-rw_timeout','-tls_verify'):
            i=args.index(flag);del args[i:i+2]
        args[-1:]=['-t','3','-y',out]
        subprocess.run(args,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=40,check=True)
        decoded=subprocess.run([ff,'-hide_banner','-nostdin','-loglevel','error','-xerror','-i',out,'-map','0:v:0','-f','framemd5','-'],stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=20,check=True)
        frames=[line for line in decoded.stdout.decode().splitlines() if line and not line.startswith('#')]
        assert len(frames)>=170 and len({line.split(',')[-1].strip() for line in frames})>30
        print('ALLSELF_RTMP60_FLV_DECODE_PASS frames='+str(len(frames)),flush=True)''')
    w=once(w,'def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534()',r'''def rtmp_fps_selftest535():
    from unittest.mock import patch
    assert rtmp_command497('/rtmpfps60')=='fps60'
    assert stream_command486('/stfps60') is None
    assert 'rtmpfps60' in MENU_ACTIONS502
    assert any(button.get('callback_data')=='as502:rtmpfps60' for row in menu_keyboard502('rtmpmenu')['inline_keyboard'] for button in row)
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        with patch(__name__+'.rtmp_destination497',return_value='rtmps://example.invalid/s/test'),patch.object(subprocess,'Popen') as spawn,patch.object(b,'rtmp_stop497',return_value=True):
            b.handle({'update_id':42,'message':{'chat':{'id':8,'type':'private'},'from':{'id':8},'text':'/rtmpfps60'}})
            assert b.rtmp_fps497==60 and b.stream_fps==15
            assert spawn.call_args.args[0][-1]=='60'
        args=rtmp_args497('ffmpeg','0',720,60,'sample.flv')
        assert args[args.index('-framerate')+1]=='60'
        assert args[args.index('-g')+1]=='120'
    print('ALLSELF_RTMP60_535_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535()''')
    return once(w,'MODULE_VERSION508="1.0.21"','MODULE_VERSION508="1.0.22"')
edit('telegram_bot.py',telegram535)

# Telegram 1.0.23: dashboard, same-message navigation and stream controls.
def telegram536(w):
    w=once(w,"    def menu502(self,group='main'):\n        if group=='settingsmenu':self.settings523();return\n        markup=menu_keyboard502(group)\n        if group=='main' and self.rtmp_proc497 is not None and self.rtmp_proc497.poll() is None:\n            url=rtmp_watch_url507(read(self.root/'rtmp.json',{}))\n            if url:markup['inline_keyboard'].insert(1,[{'text':'▶ Mở kênh LIVE đang phát','url':url}])\n        self.call('sendMessage',{'chat_id':self.owner,'text':MENU_TITLES502[group],'reply_markup':markup,'link_preview_options':{'is_disabled':True}})\n","    def menu_text536(self,group):\n        d=self.snapshot()\n        running=lambda p:p is not None and p.poll() is None\n        rtmp=running(self.rtmp_proc497);stream=running(self.stream_proc)\n        live=bool(self.live_thread498 and self.live_thread498.is_alive() and not self.live_cancel498.is_set())\n        updating=getattr(self,'module_update532',None) is not None\n        title=MENU_TITLES502[group]\n        if group=='main':\n            progress=str(d.get('progress','')).strip()\n            worker=('Đang chạy' if d.get('worker') else 'Đã dừng') if d else 'Chưa có dữ liệu'\n            queue=read(self.session/'ingress-priority517.json',{})\n            count=queue.get('count') if isinstance(queue,dict) and time.time()-queue.get('epoch',0)<20 else None\n            return title+'\\nASO '+module_app_version508()+' · Bot '+MODULE_VERSION508+'\\nBenchmark: '+worker+(' · '+progress if progress else '')+'\\n'+str(d.get('status',''))[:240]+'\\nRTMP: '+('🔴 LIVE' if rtmp else 'Tắt')+' · WebRTC: '+('Bật' if stream else 'Tắt')+' · Ảnh: '+('Bật' if live else 'Tắt')+'\\nChat: '+str(d.get('chat_status','Chưa đồng bộ'))[:180]+(' · '+str(count)+' chờ' if type(count) is int else '')+'\\n'+('Đang cập nhật module' if updating else 'Chọn chức năng bên dưới.')\n        if group=='rtmpmenu':\n            state=read(self.rtmp_dir497/'rtmp-state.json',{}) if rtmp and self.rtmp_dir497 else {}\n            clock=read(self.rtmp_dir497/'rtmp-clock536.json',{}) if rtmp and self.rtmp_dir497 else {}\n            deadline=clock.get('deadline') if isinstance(clock,dict) else None\n            remaining=max(0,int(deadline-time.monotonic())) if isinstance(deadline,(int,float)) else None\n            timer=('%02d:%02d'%(remaining//60,remaining%60)) if remaining is not None else ('Đang chuẩn bị' if rtmp else '—')\n            mode=getattr(self,'rtmp_encoder536','sw')\n            return title+'\\n'+('🔴 Đang phát / chuẩn bị' if rtmp else '⚪ Đã tắt')+' · Còn '+timer+'\\n'+str(self.rtmp_height497)+'p · '+str(self.rtmp_fps497)+' FPS · '+QUALITY486[self.rtmp_height497]+'bps\\nEncoder yêu cầu: '+('GPU/Auto (CPU dự phòng)' if mode in ('hw','auto') else 'CPU')+'\\n'+str(state.get('message','Chọn thời lượng để bắt đầu.'))[:350]\n        if group=='photo':\n            stats=self.live_stats502\n            return title+'\\n'+('🔴 Đang hoạt động' if live else '⚪ Đã tắt')+'\\n'+str(self.live_size502)+'p · JPEG '+str(self.live_jpeg502)+'% · mục tiêu '+str(self.live_interval498)+'s/ảnh'+('\\nThực tế '+str(stats['gap'])+'s/ảnh' if stats.get('gap') is not None and live else '')\n        if group=='streammenu':\n            return title+'\\n'+('🔴 Đang hoạt động' if stream else '⚪ Đã tắt')+'\\n'+str(self.stream_height)+'p · '+str(self.stream_fps)+' FPS'\n        if group=='modulemenu':\n            return title+'\\nAll Self '+module_app_version508()+'\\nTelegram '+MODULE_VERSION508+' · ABI '+str(MODULE_ABI508)+'\\n'+('Đang tự dừng tác vụ và cập nhật' if updating else 'Cập nhật riêng bot không dừng benchmark.')\n        if group=='runner':\n            return title+'\\n'+str(d.get('status','Chưa có dữ liệu'))[:300]+'\\n'+str(d.get('progress',''))+' · Giới hạn lượt: '+str(d.get('chat_limit','—'))\n        if group=='logs':\n            return title+'\\nThông báo tiến độ: '+('Tắt' if getattr(self,'quiet536',False) else 'Bật')+'\\nTin chat, lỗi và xác nhận lệnh vẫn được gửi.'\n        if group=='settingsmenu':\n            if d.get('telegram_settings_abi523')!=1:return title+'\\nASO chưa hỗ trợ điều khiển cài đặt.'\n            return title+'\\nMở cùng hệ thống: '+str(d.get('login_status523','—'))+'\\n'+ '\\n'.join(label+': '+('Bật' if d.get(key) is True else 'Tắt' if d.get(key) is False else 'Chưa xác nhận') for label,key in [('Mở ẩn','hidden_launch523'),('Gửi khi đo','telegram_live_send522'),('Tự chia batch','auto_split523')])\n        return title\n    def menu502(self,group='main',message_id=None):\n        markup=menu_keyboard502(group)\n        for row in markup['inline_keyboard']:\n            for button in row:\n                action=button.get('callback_data','').split(':')[-1]\n                selected={'rtmp'+str(self.rtmp_height497),'rtmpfps'+str(self.rtmp_fps497),'rtmp'+getattr(self,'rtmp_encoder536','sw'),'live'+str(self.live_interval498),'live'+str(self.live_size502),'liveq'+str(self.live_jpeg502),'st'+str(self.stream_height),'stfps'+str(self.stream_fps)}\n                if action in selected:button['text']='✓ '+button['text']\n        if group in ('main','rtmpmenu') and self.rtmp_proc497 is not None and self.rtmp_proc497.poll() is None:\n            url=rtmp_watch_url507(read(self.root/'rtmp.json',{}))\n            if url:markup['inline_keyboard'].insert(0,[{'text':'▶ MỞ LIVESTREAM','url':url}])\n        markup['inline_keyboard'].append([{'text':'↻ Làm mới','callback_data':'as502:'+group}])\n        params={'chat_id':self.owner,'text':self.menu_text536(group),'reply_markup':markup,'link_preview_options':{'is_disabled':True}}\n        if type(message_id) is int:\n            try:self.call('editMessageText',{**params,'message_id':message_id});return\n            except BotHTTP529 as e:\n                if e.code==400:\n                    # A refresh with unchanged text is a normal Telegram response.\n                    if getattr(e,'reason','')=='message is not modified' or 'not modified' in str(e).lower():return\n                    # Do not spam a new menu on any rejected edit.\n                    return\n                raise\n        self.call('sendMessage',params)\n")
    w=once(w,"if prefix=='as502' and action in MENU_TITLES502:self.menu502(action);return","if prefix=='as502' and action in MENU_TITLES502:self.menu502(action,m.get('message_id'));return")
    w=once(w,"        if text=='/menu':self.menu502();return","        if text=='/menu':self.menu502();return\n        if text in ('/quiet','/unquiet'):\n            self.quiet536=text=='/quiet'\n            self.send('Đã tắt thông báo tiến độ.' if self.quiet536 else 'Đã bật thông báo tiến độ.');return")
    w=once(w,"if notice[0] in ('95%','100%') or not notice[1]:self.send(","if (notice[0] in ('95%','100%') or not notice[1]) and not getattr(self,'quiet536',False):self.send(")
    w=once(w,"        old=(self.rtmp_height497,self.rtmp_fps497)\n","        if cmd in ('hw','sw','auto'):self.rtmp_encoder536=cmd\n        old=(self.rtmp_height497,self.rtmp_fps497)\n")
    w=once(w,"cmd not in ('test','start','hw','sw')","cmd not in ('test','start','hw','sw','auto')")
    w=once(w,"'h264_videotoolbox' if cmd=='hw' else 'libx264'","'h264_videotoolbox' if getattr(self,'rtmp_encoder536','sw') in ('hw','auto') and cmd!='test' else 'libx264'")
    w=once(w,"r'/rtmp(off|status|480|720|1080|fps15|fps30|fps60|test|hw|sw|diag|view|open)?'","r'/rtmp(off|status|480|720|1080|fps15|fps30|fps60|test|hw|sw|auto|diag|view|open)?'")
    w=once(w,"        deadline=time.monotonic()+rtmp_duration530(test,minutes)","        deadline=time.monotonic()+rtmp_duration530(test,minutes)\n        write(folder/'rtmp-clock536.json',{'deadline':deadline,'minutes':minutes})")
    w=once(w,"[('CPU','rtmpsw'),('Phần cứng','rtmphw'),('Test màu','rtmptest')]","[('CPU','rtmpsw'),('GPU','rtmphw'),('Auto','rtmpauto')],[('1 phút','rtmp1'),('5 phút','rtmp5'),('10 phút','rtmp10'),('30 phút','rtmp30')],[('60 phút','rtmp60'),('120 phút','rtmp120'),('Test màu','rtmptest')]")
    w=once(w,"[('Vòng tối ưu','runner'),('Chat / log','logs')]","[('Benchmark','runner'),('Chat / nhật ký','logs')]")
    w=once(w,"[('Xem ChatGPT','chat'),('Xem log','log')],[('Gửi log vào ChatGPT','sendlog')]","[('Xem ChatGPT','chat'),('Xem log','log')],[('Gửi log vào ChatGPT','sendlog')],[('Im lặng tiến độ','quiet'),('Bật tiến độ','unquiet')]")
    w=once(w,"assert len(menu_keyboard502('rtmpmenu')['inline_keyboard'])==6","assert len(menu_keyboard502('rtmpmenu')['inline_keyboard'])==8")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535()","def dashboard_selftest536():\n    from unittest.mock import patch\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        sent=[];b=Bot(root,session,lambda m,p=None:sent.append((m,p)));b.owner=8\n        write(session/'snapshot.json',{'epoch':time.time(),'worker':True,'progress':'75%','status':'running','chat_status':'free'})\n        b.menu502()\n        assert sent[-1][0]=='sendMessage' and '75%' in sent[-1][1]['text']\n        b.menu502('rtmpmenu',12)\n        assert sent[-1][0]=='editMessageText' and sent[-1][1]['message_id']==12\n        actions=[x.get('callback_data') for row in sent[-1][1]['reply_markup']['inline_keyboard'] for x in row]\n        assert 'as502:rtmp60' in actions and 'as502:rtmpauto' in actions and 'as502:rtmpfps60' in actions\n        assert 'as502:main' in actions\n        assert rtmp_command497('/rtmpauto')=='auto'\n        b.handle({'update_id':90,'message':{'chat':{'id':8,'type':'private'},'from':{'id':8},'text':'/quiet'}})\n        assert b.quiet536\n        b.handle({'update_id':91,'message':{'chat':{'id':8,'type':'private'},'from':{'id':8},'text':'/unquiet'}})\n        assert not b.quiet536\n        with patch(__name__+'.rtmp_destination497',return_value='rtmps://example.invalid/s/test'),patch.object(subprocess,'Popen') as spawn,patch.object(b,'rtmp_stop497',return_value=True):\n            b.rtmp_control497('hw');b.rtmp_control497('minutes:5')\n            assert spawn.call_args.kwargs['env']['ALLSELF_RTMP_ENCODER501']=='h264_videotoolbox'\n            assert spawn.call_args.kwargs['env']['ALLSELF_RTMP_MINUTES530']=='5'\n    print('ALLSELF_DASHBOARD_536_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536()")
    return once(w,'MODULE_VERSION508="1.0.22"','MODULE_VERSION508="1.0.23"')
edit('telegram_bot.py',telegram536)

# Telegram 1.0.24: align legacy callback regression with same-message navigation.
def telegram537(w):
    w=once(w,"        b.handle(cb(8,'as502:photo'));assert [x[0] for x in cb_events]==['answerCallbackQuery','sendMessage']","        b.handle(cb(8,'as502:photo'));assert [x[0] for x in cb_events]==['answerCallbackQuery','editMessageText']\n        assert cb_events[-1][1]['message_id']==10 and cb_events[-1][1]['chat_id']==8\n        assert 'Live ảnh Telegram' in cb_events[-1][1]['text']\n        assert any(button.get('callback_data')=='as502:main' for row in cb_events[-1][1]['reply_markup']['inline_keyboard'] for button in row)\n        cb_events.clear()\n        b.handle(cb(8,'as502:main'));assert [x[0] for x in cb_events]==['answerCallbackQuery','editMessageText']\n        assert cb_events[-1][1]['message_id']==10")
    return once(w,'MODULE_VERSION508="1.0.23"','MODULE_VERSION508="1.0.24"')
edit('telegram_bot.py',telegram537)

# Telegram 1.0.25: native best-effort chat actions.
def telegram538(w):
    w=once(w,"class Bot:","from contextlib import contextmanager\n\nCHAT_ACTION_PRIORITY538={'typing':0,'upload_photo':1,'upload_document':2,'record_video':3,'upload_video':4}\nclass ChatAction538:\n    # A single optional worker; status requests never block the real operation.\n    def __init__(self,emit):\n        self.emit=emit;self.cv=threading.Condition();self.active={};self.worker=None;self.last=-100.\n    @contextmanager\n    def scope(self,owner,action):\n        if owner is None or action not in CHAT_ACTION_PRIORITY538:\n            yield;return\n        key=object()\n        with self.cv:\n            self.active[key]=(owner,action,time.monotonic())\n            if self.worker is None:\n                self.worker=threading.Thread(target=self.run,daemon=True,name='allself-chat-action');self.worker.start()\n            self.cv.notify_all()\n        try:yield\n        finally:\n            with self.cv:self.active.pop(key,None);self.cv.notify_all()\n    def run(self):\n        while True:\n            with self.cv:\n                if not self.active:\n                    self.cv.wait_for(lambda:bool(self.active),timeout=15)\n                    if not self.active:self.worker=None;return\n                owner,action,started=max(self.active.values(),key=lambda x:(CHAT_ACTION_PRIORITY538[x[1]],x[2]))\n                delay=max(started+.25,self.last+4)-time.monotonic()\n                if delay>0:\n                    self.cv.wait(timeout=delay);continue\n                self.last=time.monotonic()\n            # Best effort, rate limited across overlapping operations.\n            try:self.emit(owner,action)\n            except Exception:pass\n\nclass Bot:")
    w=once(w,"self.call=api or self.api;self.pending=None","self.call=api or self.api;self.actions538=ChatAction538(self.emit_action538) if api is None else None;self.pending=None")
    w=once(w,"    def send(self,s):\n        if self.owner is not None:\n            for chunk in pieces(s):self.call('sendMessage',{'chat_id':self.owner,'text':chunk,'link_preview_options':{'is_disabled':True}})","    def emit_action538(self,owner,action):\n        if self.owner!=owner:return\n        request=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/sendChatAction',data=json.dumps({'chat_id':owner,'action':action}).encode(),headers={'Content-Type':'application/json'},method='POST')\n        with OPENER.open(request,timeout=3) as response:response.read(8192)\n    def action538(self,action):\n        # Injected API instances are used by offline tests, never real Telegram.\n        manager=getattr(self,'actions538',None)\n        return manager.scope(self.owner,action) if manager is not None else contextlib.nullcontext()\n    def send(self,s):\n        if self.owner is not None:\n            with self.action538('typing'):\n                for chunk in pieces(s):self.call('sendMessage',{'chat_id':self.owner,'text':chunk,'link_preview_options':{'is_disabled':True}})")
    w=once(w,"            with OPENER.open(req,timeout=90) as resp:result=json.loads(resp.read(2000000))","            with self.action538({'sendPhoto':'upload_photo','sendVideo':'upload_video','sendDocument':'upload_document'}[method]):\n                with OPENER.open(req,timeout=90) as resp:result=json.loads(resp.read(2000000))")
    w=once(w,"                        proc=subprocess.run(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=seconds+20)","                        with self.action538('record_video' if seconds else 'upload_photo'):\n                            proc=subprocess.run(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=seconds+20)")
    w=once(w,"                            self.live_message498=live_upload498(token,owner,self.live_message498,data,caption,live_keyboard502(interval,size,jpeg,details))","                            with self.action538('upload_photo'):\n                                self.live_message498=live_upload498(token,owner,self.live_message498,data,caption,live_keyboard502(interval,size,jpeg,details))")
    w=once(w,"                changed,version=module_update508(store)","                with self.action538('typing'):\n                    changed,version=module_update508(store)")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536()","def chat_action_selftest538():\n    calls=[];done=threading.Event()\n    def fake(owner,action):\n        calls.append((owner,action));done.set()\n    manager=ChatAction538(fake)\n    with manager.scope(8,'typing'):\n        with manager.scope(8,'upload_video'):\n            assert done.wait(3)\n            assert calls==[(8,'upload_video')]\n    with manager.cv:assert not manager.active\n    with manager.scope(None,'typing'):pass\n    with manager.scope(8,'invalid'):pass\n    assert calls==[(8,'upload_video')]\n    print('ALLSELF_CHAT_ACTION_538_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538()")
    return once(w,'MODULE_VERSION508="1.0.24"','MODULE_VERSION508="1.0.25"')
edit('telegram_bot.py',telegram538)

# Telegram 1.0.26: private Mini App over an expiring authenticated HTTPS tunnel.
def telegram539(w):
    w=once(w,"    def menu_text536(self,group):","    def control_open539(self):\n        p=getattr(self,'control_proc539',None)\n        if p is not None and p.poll() is None:\n            d=read(self.control_dir539/'state.json',{})\n            if d.get('phase')=='ready':self.control_link539(d['url'])\n            else:self.send('Control Center đang mở kết nối HTTPS.')\n            return\n        self.control_close539()\n        folder=pathlib.Path(tempfile.mkdtemp(prefix='control-',dir=self.root))\n        try:\n            self.control_proc539=subprocess.Popen([sys.executable,__file__,'control539',str(folder),str(self.owner)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)\n            self.control_dir539=folder;self.control_announced539=False\n            self.send('Đang mở Control Center riêng, phiên tối đa 30 phút.')\n        except OSError:shutil.rmtree(folder,ignore_errors=True);self.send('Không mở được Control Center.')\n    def control_link539(self,url):\n        base=url.rsplit('/',2)[0]\n        if not tunnel_base492(base) or not re.fullmatch(r'[a-f0-9]{48}',url.rsplit('/',2)[1]):return\n        self.call('sendMessage',{'chat_id':self.owner,'text':'ALL SELF PRO · Control Center\\nPhiên riêng tối đa 30 phút. Chỉ tài khoản đã ghép đôi được phép điều khiển.','reply_markup':{'inline_keyboard':[[{'text':'Mở Control Center','web_app':{'url':url}}],[{'text':'Đóng phiên','callback_data':'as502:controloff'}]]}})\n    def control_close539(self):\n        p=getattr(self,'control_proc539',None)\n        if p is not None and p.poll() is None:\n            with contextlib.suppress(ProcessLookupError):p.terminate()\n            return False\n        folder=getattr(self,'control_dir539',None)\n        if folder:shutil.rmtree(folder,ignore_errors=True)\n        self.control_proc539=None;self.control_dir539=None\n        return True\n    def control_tick539(self):\n        p=getattr(self,'control_proc539',None)\n        if p is None:return\n        folder=self.control_dir539;d=read(folder/'state.json',{})\n        if p.poll() is not None:\n            if not getattr(self,'control_announced539',False):self.send('Không mở được HTTPS Control Center. Menu Telegram vẫn dùng được.')\n            self.control_close539();return\n        if d.get('phase')=='ready' and not self.control_announced539:\n            self.control_link539(d['url']);self.control_announced539=True\n        snap=self.snapshot()\n        running=lambda proc:proc is not None and proc.poll() is None\n        rtmp=running(self.rtmp_proc497)\n        clock=read(self.rtmp_dir497/'rtmp-clock536.json',{}) if rtmp and self.rtmp_dir497 else {}\n        end=clock.get('deadline');remaining=max(0,int(end-time.monotonic())) if isinstance(end,(int,float)) else None\n        view={'fresh':bool(snap),'progress':str(snap.get('progress',''))[:20],'status':str(snap.get('status',''))[:250],'chat':str(snap.get('chat_status','Chưa đồng bộ'))[:200],'rtmp':('Đang phát / chuẩn bị' if rtmp else 'Tắt')+' · '+str(self.rtmp_height497)+'p'+str(self.rtmp_fps497)+(' · còn %02d:%02d'%(remaining//60,remaining%60) if remaining is not None else ''),'photo':self.live_info498+' · '+str(self.live_interval498)+'s/ảnh','webrtc':('Đang chạy' if running(self.stream_proc) else 'Tắt')+' · '+str(self.stream_height)+'p'+str(self.stream_fps),'version':'ASO '+module_app_version508()+' · Telegram '+MODULE_VERSION508,'settings':'Gửi khi benchmark: '+('Bật' if snap.get('telegram_live_send522') is True else 'Tắt' if snap.get('telegram_live_send522') is False else 'Chưa xác nhận'),'selected':['rtmp'+str(self.rtmp_height497),'rtmpfps'+str(self.rtmp_fps497),'rtmp'+getattr(self,'rtmp_encoder536','sw'),'live'+str(self.live_interval498)]}\n        write(folder/'view.json',view)\n        request=folder/'command.json';cmd=read(request,{})\n        if not request.exists():return\n        request.unlink(missing_ok=True)\n        action=cmd.get('command')\n        if not isinstance(action,str) or action not in CONTROL_COMMANDS539 or time.time()-cmd.get('epoch',0)>30:return\n        if getattr(self,'module_update532',None) is not None or snap.get('updating_aso'):return\n        self.handle({'update_id':cmd['id'],'message':{'chat':{'id':self.owner,'type':'private'},'from':{'id':self.owner},'text':'/'+action}})\n    def menu_text536(self,group):")
    w=once(w,"        if text=='/menu':self.menu502();return","        if text=='/menu':self.menu502();return\n        if text=='/control':self.control_open539();return\n        if text=='/controloff':\n            self.control_close539();self.send('Đã yêu cầu đóng Control Center.');return")
    w=once(w,"    def tick(self):\n        self.module_quiesce532()","    def tick(self):\n        self.control_tick539()\n        self.module_quiesce532()")
    w=once(w,"[('Cài đặt ASO','settingsmenu')]],","[('Cài đặt ASO','settingsmenu')],[('✨ Control Center','control'),('Đóng Center','controloff')]],")
    w=once(w,"if __name__=='__main__':","CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật / xem</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live ảnh</h2><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"live1\\\">1 giây</button><button data-c=\\\"live2\\\">2 giây</button><button data-c=\\\"live5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC</h2><p id=\\\"webrtc\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"st\\\">Mở WebRTC</button><button data-c=\\\"stoff\\\">Dừng</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Nội dung chi tiết được gửi về cuộc chat Telegram.</p></div><div class=\\\"card\\\"><h2>Quay màn hình</h2><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram?.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\ndocument.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');toast('Đã nhận lệnh, xem xác nhận trong chat Telegram.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"\n\n# Private, expiring Telegram Mini App. No filesystem access from HTTP.\nCONTROL_COMMANDS539=frozenset('run stop rs status s r5 r15 r30 rtmpopen rtmpoff rtmp1 rtmp5 rtmp10 rtmp30 rtmp60 rtmp120 rtmp480 rtmp720 rtmp1080 rtmpfps15 rtmpfps30 rtmpfps60 rtmpsw rtmphw rtmpauto live1 live2 live5 liveoff st stoff chat log sendlog update version rollback loginon loginoff hiddenon hiddenoff benchsendon benchsendoff quiet unquiet controloff'.split())\ndef control_auth539(raw,token,owner,now=None):\n    from urllib.parse import parse_qsl\n    try:\n        if not isinstance(raw,str) or len(raw)>8192:return False\n        pairs=parse_qsl(raw,keep_blank_values=True,strict_parsing=True,max_num_fields=32)\n        d=dict(pairs)\n        if len(d)!=len(pairs):return False\n        signature=d.pop('hash')\n        if not re.fullmatch(r'[0-9a-f]{64}',signature):return False\n        data='\\n'.join(k+'='+v for k,v in sorted(d.items()))\n        key=hmac.new(b'WebAppData',token.encode(),hashlib.sha256).digest()\n        if not hmac.compare_digest(signature,hmac.new(key,data.encode(),hashlib.sha256).hexdigest()):return False\n        stamp=int(d['auth_date']);age=(time.time() if now is None else now)-stamp\n        user=json.loads(d['user'])\n        return -30<=age<=1800 and isinstance(user,dict) and type(user.get('id')) is int and user['id']==owner\n    except (KeyError,ValueError,TypeError):return False\n\ndef control_worker539(folder,owner):\n    from http.server import HTTPServer,BaseHTTPRequestHandler\n    parent=os.getppid();root=folder.parent\n    token=read(root/'config.json',{}).get('token','')\n    if not TOKEN.fullmatch(token):return\n    saved=read(root/'owner.json',{})\n    if saved.get('owner')!=owner or saved.get('token_id')!=hashlib.sha256(token.encode()).hexdigest():return\n    stop=threading.Event();deadline=time.monotonic()+1800\n    for sig in (signal.SIGTERM,signal.SIGINT):signal.signal(sig,lambda *args:stop.set())\n    nonce=secrets.token_hex(24);health=secrets.token_hex(16);tunnel=None\n    def alive():\n        return not stop.is_set() and os.getppid()==parent and time.monotonic()<deadline\n    class Handler(BaseHTTPRequestHandler):\n        def setup(self):\n            super().setup();self.connection.settimeout(3)\n        def log_message(self,*args):pass\n        def reply(self,status,data,mime='application/json'):\n            body=data.encode('utf-8') if isinstance(data,str) else json.dumps(data,ensure_ascii=False).encode()\n            self.send_response(status);self.send_header('Content-Type',mime+'; charset=utf-8')\n            self.send_header('Cache-Control','no-store');self.send_header('Referrer-Policy','no-referrer')\n            self.send_header('X-Content-Type-Options','nosniff')\n            self.send_header('Content-Security-Policy',\"default-src 'none'; script-src 'unsafe-inline' https://telegram.org; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'\")\n            self.send_header('Content-Length',str(len(body)));self.end_headers()\n            self.wfile.write(body)\n        def do_GET(self):\n            if not alive():return self.reply(410,{})\n            if self.path=='/health':return self.reply(200,health,'text/plain')\n            if self.path=='/'+nonce+'/':return self.reply(200,CONTROL_PAGE539,'text/html')\n            self.reply(404,{})\n        def do_POST(self):\n            if not alive():return self.reply(410,{})\n            if self.path not in ('/'+nonce+'/state','/'+nonce+'/command'):return self.reply(404,{})\n            if not control_auth539(self.headers.get('X-Telegram-Init-Data',''),token,owner):return self.reply(403,{})\n            try:\n                n=int(self.headers.get('Content-Length','0'))\n                if not 0<n<=1024:return self.reply(400,{})\n                data=json.loads(self.rfile.read(n))\n                if not isinstance(data,dict):return self.reply(400,{})\n            except (ValueError,OSError):return self.reply(400,{})\n            if self.path.endswith('/state'):\n                d=read(folder/'view.json',{})\n                return self.reply(200,d if isinstance(d,dict) else {})\n            cmd=data.get('command')\n            if not isinstance(cmd,str) or cmd not in CONTROL_COMMANDS539:return self.reply(400,{})\n            request=folder/'command.json'\n            if request.exists():return self.reply(409,{})\n            # Single HTTP server serializes writers. Bot consumes before dispatch;\n            # a failed command is not automatically retried.\n            write(request,{'command':cmd,'epoch':time.time(),'id':str(time.time_ns())})\n            self.reply(202,{'accepted':True})\n    server=HTTPServer(('127.0.0.1',0),Handler);server.timeout=.25\n    thread=threading.Thread(target=server.serve_forever,kwargs={'poll_interval':.25},daemon=True);thread.start()\n    try:\n        port=server.server_address[1]\n        preferred=tunnel_plan492(tunnel_cooldown491(root),ngrok_binary492())\n        for index,(provider,protocol) in enumerate(preferred):\n            if not alive():break\n            if provider=='cloudflare' and tunnel_cooldown491(root):continue\n            logpath=folder/('tunnel-'+str(index)+'.log')\n            try:\n                if provider=='localhost.run':args=lhr_ssh492(folder,port)\n                elif provider=='cloudflare':args=tunnel_args490(binary486('cloudflared'),port,protocol)\n                else:args=[ngrok_binary492(),'http','http://127.0.0.1:'+str(port),'--log=stdout','--log-format=json','--inspect=false']\n                with open(logpath,'wb') as log:\n                    tunnel=subprocess.Popen(args,stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT,env={k:v for k,v in os.environ.items() if not k.startswith(('TUNNEL_','CLOUDFLARED_'))})\n                    until=time.monotonic()+50\n                    while alive() and tunnel.poll() is None and time.monotonic()<until:\n                        contents=tunnel_log490(logpath)\n                        if tunnel_rate_limited491(contents):\n                            if provider=='cloudflare':tunnel_record_cooldown491(root,contents)\n                            break\n                        base=tunnel_discover492(provider,contents)\n                        if base and tunnel_probe490(base,health):\n                            write(folder/'state.json',{'phase':'ready','url':base+'/'+nonce+'/','provider':provider})\n                            while alive() and tunnel.poll() is None:stop.wait(.5)\n                            return\n                        stop.wait(1)\n            except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):pass\n            finally:\n                if tunnel is not None:\n                    with contextlib.suppress(ProcessLookupError):tunnel.terminate()\n                    try:tunnel.wait(timeout=3)\n                    except subprocess.TimeoutExpired:tunnel.kill();tunnel.wait()\n                    tunnel=None\n        if alive():write(folder/'state.json',{'phase':'error'})\n    finally:\n        server.shutdown();server.server_close()\n        if os.getppid()!=parent:shutil.rmtree(folder,ignore_errors=True)\n\nif __name__=='__main__':")
    w=once(w,"    elif len(sys.argv)==4 and sys.argv[1]=='run':","    elif len(sys.argv)==4 and sys.argv[1]=='control539':control_worker539(pathlib.Path(sys.argv[2]),int(sys.argv[3]))\n    elif len(sys.argv)==4 and sys.argv[1]=='run':")
    w=once(w,"MODULE_VERSION508=\"1.0.25\"","MODULE_VERSION508=\"1.0.26\"")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538()","def control_selftest539():\n    from urllib.parse import urlencode\n    token='123456:'+'x'*30;now=100000\n    def signed(uid,stamp):\n        d={'auth_date':str(stamp),'user':json.dumps({'id':uid}),'query_id':'test'}\n        key=hmac.new(b'WebAppData',token.encode(),hashlib.sha256).digest()\n        d['hash']=hmac.new(key,'\\n'.join(k+'='+v for k,v in sorted(d.items())).encode(),hashlib.sha256).hexdigest()\n        return urlencode(d)\n    assert control_auth539(signed(8,now),token,8,now)\n    assert not control_auth539(signed(7,now),token,8,now)\n    assert not control_auth539(signed(8,now-1900),token,8,now)\n    assert not control_auth539(signed(8,now)+'&auth_date=100000',token,8,now)\n    assert not control_auth539(signed(8,now).replace('test','evil'),token,8,now)\n    assert 'run' in CONTROL_COMMANDS539 and 'updateaso' not in CONTROL_COMMANDS539\n    assert 'control' in MENU_ACTIONS502 and 'controloff' in MENU_ACTIONS502\n    assert 'Telegram.WebApp' in CONTROL_PAGE539 and 'X-Telegram-Init-Data' in CONTROL_PAGE539\n    print('ALLSELF_CONTROL_539_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539()")
    return w
edit('telegram_bot.py',telegram539)

# Telegram 1.0.27: explicit Telegram SDK detection matches regression contract.
def telegram540(w):
    w=once(w,"const tg=window.Telegram?.WebApp;","const tg=window.Telegram&&window.Telegram.WebApp;")
    return once(w,'MODULE_VERSION508="1.0.26"','MODULE_VERSION508="1.0.27"')
edit('telegram_bot.py',telegram540)

# Telegram 1.0.28: live response feed and ChatGPT mirror inside Control Center.
def telegram541(w):
    w=once(w,"    def send(self,s):\n        if self.owner is not None:","    def control_event541(self,kind,text):\n        if self.owner is None or not isinstance(text,str) or not text:return\n        with self.control_event_lock541:\n            self.control_events541.append({'kind':kind,'text':text[-2500:],'epoch':time.time()})\n            self.control_events541=self.control_events541[-16:]\n    def send(self,s):\n        if self.owner is not None:\n            self.control_event541('reply',s)")
    w=once(w,"self.call=api or self.api;self.actions538","self.control_event_lock541=threading.Lock();self.control_events541=[];self.call=api or self.api;self.actions538")
    w=once(w,"        if not result.get('ok'):raise BotError('Telegram từ chối tệp ghi màn hình.')","        if not result.get('ok'):raise BotError('Telegram từ chối tệp ghi màn hình.')\n        self.control_event541('media','Đã gửi '+('video' if seconds else 'ảnh chụp màn hình')+' vào chat Telegram · '+str(round(size/1024))+' KB.')")
    w=once(w,"        write(folder/'view.json',view)","        with self.control_event_lock541:view['events']=list(self.control_events541)\n        cached=snap.get('completed_text','')\n        current=snap.get('text','')\n        if not isinstance(cached,str):cached=''\n        if not isinstance(current,str):current=''\n        view['reply']=latest_reply(current if snap.get('live') and current else cached)[-12000:]\n        if not view['reply']:view['reply']=latest_reply(cached)[-12000:]\n        view['reply_state']=('Đang phản hồi · nội dung có thể chưa hoàn tất' if snap.get('busy') else 'Nội dung đồng bộ từ ChatGPT') if snap else 'Chưa đồng bộ Mac'\n        write(folder/'view.json',view)")
    w=once(w,"        if getattr(self,'module_update532',None) is not None or snap.get('updating_aso'):return\n        self.handle({'update_id':cmd['id']","        if getattr(self,'module_update532',None) is not None or snap.get('updating_aso'):\n            self.control_event541('reply','Chưa thực hiện /'+action+': đang cập nhật.');return\n        self.control_event541('command','/'+action+' · đã nhận từ Control Center')\n        self.handle({'update_id':cmd['id']")
    w=once(w,"CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật / xem</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live ảnh</h2><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"live1\\\">1 giây</button><button data-c=\\\"live2\\\">2 giây</button><button data-c=\\\"live5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC</h2><p id=\\\"webrtc\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"st\\\">Mở WebRTC</button><button data-c=\\\"stoff\\\">Dừng</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Nội dung chi tiết được gửi về cuộc chat Telegram.</p></div><div class=\\\"card\\\"><h2>Quay màn hình</h2><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\ndocument.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');toast('Đã nhận lệnh, xem xác nhận trong chat Telegram.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"","CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật / xem</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live ảnh</h2><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"live1\\\">1 giây</button><button data-c=\\\"live2\\\">2 giây</button><button data-c=\\\"live5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC</h2><p id=\\\"webrtc\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"st\\\">Mở WebRTC</button><button data-c=\\\"stoff\\\">Dừng</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><p class=\\\"feedback\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</p></div><div class=\\\"card\\\"><h2>Quay màn hình</h2><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nlet feedKey='';function renderFeedback(d){$('latestReply').textContent=d.reply||'Chưa có phản hồi.';$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\ndocument.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539()","def control_feedback_selftest541():\n    from unittest.mock import Mock\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        sent=[];b=Bot(root,session,lambda m,p=None:sent.append((m,p)));b.owner=8\n        b.send('Đã xử lý yêu cầu');assert b.control_events541[-1]['text']=='Đã xử lý yêu cầu'\n        for i in range(20):b.control_event541('reply',str(i))\n        assert len(b.control_events541)==16\n        folder=root/'control-test';folder.mkdir();b.control_dir539=folder\n        b.control_proc539=Mock();b.control_proc539.poll.return_value=None;b.control_announced539=True\n        write(session/'snapshot.json',{'epoch':time.time(),'live':True,'busy':False,'text':'Bạn đã nói:\\nprivate prompt\\nChatGPT đã nói:\\nhello','progress':'50%'})\n        write(folder/'command.json',{'command':'version','epoch':time.time(),'id':'42'})\n        b.control_tick539()\n        assert not (folder/'command.json').exists()\n        b.control_tick539()\n        view=read(folder/'view.json',{})\n        assert view['reply']=='hello' and 'private prompt' not in view['reply']\n        assert any(e['kind']=='command' and '/version' in e['text'] for e in view['events'])\n        assert any('Telegram module' in e['text'] for e in view['events'])\n        assert 'eventList' in CONTROL_PAGE539 and 'latestReply' in CONTROL_PAGE539\n    print('ALLSELF_CONTROL_FEEDBACK_541_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541()")
    return once(w,'MODULE_VERSION508="1.0.27"','MODULE_VERSION508="1.0.28"')
edit('telegram_bot.py',telegram541)

# Telegram 1.0.29: direct Mini App chat and safe formatted responses.
def telegram542(w):
    w=once(w,"        return sorted(rows,key=lambda x:int(x[0].name))","        return sorted(rows,key=lambda x:(x[1].get('created',0) if isinstance(x[1].get('created'),(int,float)) else 0,int(x[0].name)))")
    w=once(w,"                if not 0<n<=1024:return self.reply(400,{})","                if not 0<n<=65536:return self.reply(400,{})")
    w=once(w,"            if not isinstance(cmd,str) or cmd not in CONTROL_COMMANDS539:return self.reply(400,{})","            if not isinstance(cmd,str) or (cmd not in CONTROL_COMMANDS539 and cmd!='chat_text'):return self.reply(400,{})\n            text=data.get('text','')\n            if cmd=='chat_text' and (not isinstance(text,str) or not text.strip() or len(text)>12000):return self.reply(400,{})")
    w=once(w,"            write(request,{'command':cmd,'epoch':time.time(),'id':str(time.time_ns())})","            write(request,{'command':cmd,'epoch':time.time(),'id':str(time.time_ns()),**({'text':text} if cmd=='chat_text' else {})})")
    w=once(w,"        if not isinstance(action,str) or action not in CONTROL_COMMANDS539 or time.time()-cmd.get('epoch',0)>30:return","        if not isinstance(action,str) or (action not in CONTROL_COMMANDS539 and action!='chat_text'):return\n        if time.time()-cmd.get('epoch',0)>30:\n            self.control_event541('reply','Yêu cầu Control Center hết hạn trước khi xử lý; chưa gửi tới ChatGPT.');return")
    w=once(w,"        self.control_event541('command','/'+action+' · đã nhận từ Control Center')","        if action=='chat_text':\n            text=cmd.get('text');rid=str(cmd.get('id',''))\n            if not isinstance(text,str) or not text.strip() or len(text)>12000 or not re.fullmatch(r'[0-9]{1,20}',rid):\n                self.control_event541('reply','Tin Mini App không hợp lệ.');return\n            if not self.ingress_available517():\n                self.control_event541('reply','Chưa có hàng đợi ChatGPT trên Mac; tin chưa gửi.');return\n            self.control_event541('user',text)\n            # Plain message, not Telegram command parsing. Reuse durable inbox,\n            # original queue limits, acknowledgement, and send verification.\n            self.enqueue517({'update_id':rid},text)\n            return\n        self.control_event541('command','/'+action+' · đã nhận từ Control Center')")
    w=once(w,"CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật / xem</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live ảnh</h2><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"live1\\\">1 giây</button><button data-c=\\\"live2\\\">2 giây</button><button data-c=\\\"live5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC</h2><p id=\\\"webrtc\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"st\\\">Mở WebRTC</button><button data-c=\\\"stoff\\\">Dừng</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><p class=\\\"feedback\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</p></div><div class=\\\"card\\\"><h2>Quay màn hình</h2><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nlet feedKey='';function renderFeedback(d){$('latestReply').textContent=d.reply||'Chưa có phản hồi.';$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\ndocument.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"","CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật / xem</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live ảnh</h2><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"live1\\\">1 giây</button><button data-c=\\\"live2\\\">2 giây</button><button data-c=\\\"live5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC</h2><p id=\\\"webrtc\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"st\\\">Mở WebRTC</button><button data-c=\\\"stoff\\\">Dừng</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Quay màn hình</h2><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541()","def control_chat_selftest542():\n    from unittest.mock import Mock\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        b=Bot(root,session,lambda m,p=None:None);b.owner=8\n        folder=root/'control-test';folder.mkdir();b.control_dir539=folder\n        b.control_proc539=Mock();b.control_proc539.poll.return_value=None;b.control_announced539=True\n        write(session/'snapshot.json',{'epoch':time.time(),'telegram_ingress_abi':1,'worker':True,'busy':True,'free':False})\n        rid='1796980000000000000'\n        write(folder/'command.json',{'command':'chat_text','text':'/stop is plain chat text','epoch':time.time(),'id':rid})\n        b.control_tick539()\n        assert read(session/'request.json',{})['text']=='/stop is plain chat text'\n        assert not (session/'stop-request498.json').exists()\n        assert any(e['kind']=='user' for e in b.control_events541)\n        b.enqueue517({'update_id':42},'later Telegram message')\n        assert [x[1]['id'] for x in b.ingress_rows517()]==[rid,'42']\n        assert 'chatForm' in CONTROL_PAGE539 and 'renderRich' in CONTROL_PAGE539\n        assert 'innerHTML' not in CONTROL_PAGE539\n    print('ALLSELF_CONTROL_CHAT_542_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542()")
    return once(w,'MODULE_VERSION508="1.0.28"','MODULE_VERSION508="1.0.29"')
edit('telegram_bot.py',telegram542)

# Telegram 1.0.30: authenticated in-app media and WebRTC playback.
def telegram543(w):
    w=once(w,"    def upload_capture(self,path,seconds):","    def control_media543(self,kind,data):\n        folder=getattr(self,'control_dir539',None)\n        proc=getattr(self,'control_proc539',None)\n        if not folder or not proc or proc.poll() is not None:return False\n        if kind not in ('live','image','video') or not 0<len(data)<=45*1024*1024:return False\n        try:\n            target=folder/('media-'+kind);fd,tmp=tempfile.mkstemp(prefix='.media-',dir=folder)\n            try:\n                with os.fdopen(fd,'wb') as f:f.write(data)\n                os.replace(tmp,target)\n            finally:\n                with contextlib.suppress(FileNotFoundError):os.unlink(tmp)\n            return True\n        except OSError:return False\n    def upload_capture(self,path,seconds):")
    w=once(w,"        boundary='allself-'+uuid.uuid4().hex\n        head=","        self.control_media543('video' if seconds else 'image',path.read_bytes())\n        boundary='allself-'+uuid.uuid4().hex\n        head=")
    w=once(w,"        owner=self.owner;token=self.token;cancel=self.live_cancel498","        owner=self.owner;token=self.token;cancel=self.live_cancel498;mini_only=getattr(self,'control_live_only543',False)")
    w=once(w,"                        captured=time.monotonic()\n                        digest=hashlib.sha256(data).digest()","                        captured=time.monotonic()\n                        self.control_media543('live',data)\n                        digest=hashlib.sha256(data).digest()")
    w=once(w,"                            with self.action538('upload_photo'):\n                                self.live_message498=live_upload498(token,owner,self.live_message498,data,caption,live_keyboard502(interval,size,jpeg,details))","                            if mini_only:\n                                proc=getattr(self,'control_proc539',None)\n                                if proc is None or proc.poll() is not None:break\n                            else:\n                                with self.action538('upload_photo'):\n                                    self.live_message498=live_upload498(token,owner,self.live_message498,data,caption,live_keyboard502(interval,size,jpeg,details))")
    w=once(w,"        if live is not None:self.live_control498(live);return","        if live is not None:self.control_live_only543=False;self.live_control498(live);return")
    w=once(w,"        self.control_proc539=None;self.control_dir539=None\n        return True","        self.control_proc539=None;self.control_dir539=None\n        if getattr(self,'control_live_only543',False):\n            self.live_restart531=None;self.live_cancel498.set();self.control_live_only543=False\n        return True")
    w=once(w,"        write(folder/'view.json',view)","        for kind,key in [('live','live_frame'),('image','capture_image'),('video','capture_video')]:\n            try:view[key]=str((folder/('media-'+kind)).stat().st_mtime_ns)\n            except OSError:pass\n        stream=read(self.stream_dir/'stream-state.json',{}) if self.stream_dir and running(self.stream_proc) else {}\n        url=stream.get('url','')\n        if control_rtc_url543(url):write(folder/'rtc.json',{'url':url})\n        else:(folder/'rtc.json').unlink(missing_ok=True)\n        write(folder/'view.json',view)")
    w=once(w,"        if action=='chat_text':\n            text=cmd.get('text');rid=str(cmd.get('id',''))","        if action in ('centerlive1','centerlive2','centerlive5'):\n            self.control_live_only543=True;self.control_event541('command','Live View trong Mini App · '+action[-1]+'s');self.live_control498(action[-1]);return\n        if action=='chat_text':\n            text=cmd.get('text');rid=str(cmd.get('id',''))")
    w=once(w,"quiet unquiet controloff'.split()","quiet unquiet controloff centerlive1 centerlive2 centerlive5'.split()")
    w=once(w,"def control_worker539(folder,owner):\n    from http.server import HTTPServer,BaseHTTPRequestHandler","def control_rtc_url543(url):\n    if not isinstance(url,str):return None\n    match=re.fullmatch(r'(https://[^/]+)/watch/([a-f0-9]{64})/?',url)\n    return (match[1],match[2]) if match and tunnel_base492(match[1]) else None\n\ndef control_worker539(folder,owner):\n    from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler")
    w=once(w,"    nonce=secrets.token_hex(24);health=secrets.token_hex(16);tunnel=None","    nonce=secrets.token_hex(24);health=secrets.token_hex(16);tunnel=None;command_lock=threading.Lock()")
    w=once(w,"connect-src 'self'; base-uri 'none'; form-action 'none'","connect-src 'self'; img-src blob:; media-src blob: 'self'; base-uri 'none'; form-action 'none'")
    w=once(w,"            if self.path not in ('/'+nonce+'/state','/'+nonce+'/command'):return self.reply(404,{})","            if self.path not in tuple('/'+nonce+'/'+x for x in ('state','command','media','rtc')):return self.reply(404,{})")
    w=once(w,"            cmd=data.get('command')\n            if not isinstance(cmd,str) or (cmd not in CONTROL_COMMANDS539 and cmd!='chat_text'):return self.reply(400,{})","            if self.path.endswith('/media'):\n                kind=data.get('kind')\n                if kind not in ('live','image','video'):return self.reply(400,{})\n                try:\n                    with open(folder/('media-'+kind),'rb') as f:\n                        size=os.fstat(f.fileno()).st_size\n                        if not 0<size<=45*1024*1024:return self.reply(404,{})\n                        self.send_response(200);self.send_header('Content-Type',{'live':'image/jpeg','image':'image/png','video':'video/quicktime'}[kind]);self.send_header('Content-Length',str(size));self.send_header('Cache-Control','no-store');self.send_header('X-Content-Type-Options','nosniff');self.end_headers()\n                        shutil.copyfileobj(f,self.wfile,65536)\n                    return\n                except (OSError,ValueError):return\n            if self.path.endswith('/rtc'):\n                target=control_rtc_url543(read(folder/'rtc.json',{}).get('url'))\n                if not target or data.get('type')!='offer' or not isinstance(data.get('sdp'),str) or len(data['sdp'])>60000:return self.reply(400,{})\n                base,key=target\n                req=urllib.request.Request(base+'/offer',data=json.dumps({'type':'offer','sdp':data['sdp']}).encode(),headers={'Content-Type':'application/json','Authorization':'Bearer '+key,'ngrok-skip-browser-warning':'1'},method='POST')\n                try:\n                    with OPENER.open(req,timeout=45) as resp:answer=json.loads(resp.read(131072))\n                    if answer.get('type')!='answer' or not isinstance(answer.get('sdp'),str):return self.reply(502,{})\n                    return self.reply(200,answer)\n                except (OSError,ValueError):return self.reply(502,{})\n            cmd=data.get('command')\n            if not isinstance(cmd,str) or (cmd not in CONTROL_COMMANDS539 and cmd!='chat_text'):return self.reply(400,{})")
    w=once(w,"            if request.exists():return self.reply(409,{})\n            # Single HTTP server serializes writers. Bot consumes before dispatch;\n            # a failed command is not automatically retried.\n            write(request,{'command':cmd,'epoch':time.time(),'id':str(time.time_ns()),**({'text':text} if cmd=='chat_text' else {})})","            with command_lock:\n                if request.exists():return self.reply(409,{})\n                write(request,{'command':cmd,'epoch':time.time(),'id':str(time.time_ns()),**({'text':text} if cmd=='chat_text' else {})})")
    w=once(w,"    server=HTTPServer(('127.0.0.1',0),Handler);server.timeout=.25","    server=ThreadingHTTPServer(('127.0.0.1',0),Handler);server.timeout=.25;server.daemon_threads=True")
    w=once(w,"CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật / xem</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live ảnh</h2><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"live1\\\">1 giây</button><button data-c=\\\"live2\\\">2 giây</button><button data-c=\\\"live5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC</h2><p id=\\\"webrtc\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"st\\\">Mở WebRTC</button><button data-c=\\\"stoff\\\">Dừng</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Quay màn hình</h2><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"","CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC · video trực tiếp</h2><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Kết nối video trong app</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button data-c=\\\"st\\\">Mở WebRTC</button><button data-c=\\\"stoff\\\">Dừng</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect');b.disabled=true;try{if(pc543)pc543.close();pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});const pc=pc543;pc.addTransceiver('video',{direction:'recvonly'});pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};pc.onconnectionstatechange=()=>{$('rtcStatus').textContent='WebRTC: '+pc.connectionState};await pc.setLocalDescription(await pc.createOffer());await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer)}catch(e){if(pc543)pc543.close();$('rtcStatus').textContent='Chưa kết nối: bật WebRTC rồi thử lại. '+e.message}finally{b.disabled=false}});\\nwindow.addEventListener('pagehide',()=>{if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542()","def control_media_selftest543():\n    from unittest.mock import Mock\n    assert control_rtc_url543('https://abc.lhr.life/watch/'+'a'*64)==('https://abc.lhr.life','a'*64)\n    assert control_rtc_url543('https://abc.lhr.life.evil/watch/'+'a'*64) is None\n    assert control_rtc_url543('http://127.0.0.1/watch/'+'a'*64) is None\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        b=Bot(root,session,lambda m,p=None:None);b.owner=8\n        folder=root/'control-test';folder.mkdir();b.control_dir539=folder\n        b.control_proc539=Mock();b.control_proc539.poll.return_value=None;b.control_announced539=True\n        assert b.control_media543('live',b'jpeg')\n        assert (folder/'media-live').read_bytes()==b'jpeg'\n        assert not b.control_media543('../escape',b'bad')\n        b.control_tick539()\n        assert read(folder/'view.json',{})['live_frame']\n        assert 'rtcConnect' in CONTROL_PAGE539 and 'captureVideo' in CONTROL_PAGE539\n    print('ALLSELF_CONTROL_MEDIA_543_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543()")
    return once(w,'MODULE_VERSION508="1.0.29"','MODULE_VERSION508="1.0.30"')
edit('telegram_bot.py',telegram543)

# Telegram 1.0.31: local Mini App WebRTC signaling and one-tap stream switching.
def telegram544(w):
    w=once(w,"    def stream_control486(self,cmd):","    def stream_control486(self,cmd,local544=False):")
    w=once(w,"old==(self.stream_height,self.stream_fps,self.stream_provider493):","old==(self.stream_height,self.stream_fps,self.stream_provider493) and getattr(self,'stream_local544',False)==local544:")
    w=once(w,"'ALLSELF_STREAM_PROVIDER':self.stream_provider493})","'ALLSELF_STREAM_PROVIDER':self.stream_provider493,'ALLSELF_STREAM_LOCAL544':'1' if local544 else '0'})")
    w=once(w,"self.stream_dir=folder;self.stream_last=None","self.stream_dir=folder;self.stream_last=None;self.stream_local544=local544")
    w=once(w,"            elif phase=='ready':\n                self.send('Live View qua '+d.get('provider','tunnel')+' · link riêng tối đa 10 phút. Bấm Xem màn hình:\\n'+d['url'])","            elif phase=='ready':\n                if d.get('url'):self.send('Live View qua '+d.get('provider','tunnel')+' · link riêng tối đa 10 phút. Bấm Xem màn hình:\\n'+d['url'])\n                else:self.control_event541('reply','WebRTC trong Mini App sẵn sàng kết nối.')")
    w=once(w,"    ffmpeg=binary486('ffmpeg');cloudflared=binary486('cloudflared')","    local544=os.environ.get('ALLSELF_STREAM_LOCAL544')=='1'\n    ffmpeg=binary486('ffmpeg');cloudflared=None if local544 else binary486('cloudflared')")
    w=once(w,"        port=runner.addresses[0][1]\n        diagnostics=[]","        port=runner.addresses[0][1]\n        if local544:\n            write(folder/'local-rtc544.json',{'port':port,'token':token})\n            stream_state486(folder,'ready','WebRTC nội bộ sẵn sàng, không cần tunnel thứ hai.')\n            while not stop.is_set() and os.getppid()==parent and time.monotonic()<deadline:\n                if capture is not None and capture.poll() is not None:reason='Mất video màn hình Mac.';break\n                await asyncio.sleep(.25)\n            stream_state486(folder,'ended',reason)\n            return\n        diagnostics=[]")
    w=once(w,"        stop.set()\n        # End capture first","        stop.set()\n        (folder/'local-rtc544.json').unlink(missing_ok=True)\n        # End capture first")
    w=once(w,"        if control_rtc_url543(url):write(folder/'rtc.json',{'url':url})\n        else:(folder/'rtc.json').unlink(missing_ok=True)","        local=read(self.stream_dir/'local-rtc544.json',{}) if self.stream_dir and running(self.stream_proc) and getattr(self,'stream_local544',False) else {}\n        target=control_local544(local)\n        if target:write(folder/'rtc.json',local)\n        elif control_rtc_url543(url):write(folder/'rtc.json',{'url':url})\n        else:(folder/'rtc.json').unlink(missing_ok=True)\n        view['rtc_ready']=bool(target and stream.get('phase')=='ready')\n        view['rtc_phase']=stream.get('phase','starting' if getattr(self,'center_rtc_pending544',False) else 'off')\n        view['rtc_detail']=str(stream.get('message','Đang dừng RTMP' if getattr(self,'center_rtc_pending544',False) else 'WebRTC chưa bật'))[:300]\n        if getattr(self,'center_rtc_error544',None) and not running(self.stream_proc):\n            view['rtc_phase']='error';view['rtc_detail']=self.center_rtc_error544")
    w=once(w,"        if action in ('centerlive1','centerlive2','centerlive5'):","        if action=='centerrtc':\n            self.center_rtc_start544();return\n        if action=='stoff':self.center_rtc_pending544=False\n        if action in ('centerlive1','centerlive2','centerlive5'):")
    w=once(w,"    def control_tick539(self):","    def center_rtc_start544(self):\n        self.center_rtc_error544=None\n        self.center_rtc_pending544=True\n        self.center_rtc_start_time544=time.monotonic()\n        self.center_rtc_signaled544=False\n        self.live_restart531=None;self.live_cancel498.set()\n        self.control_event541('command','WebRTC · chuyển sang video trong Mini App')\n    def center_rtc_tick544(self):\n        if not getattr(self,'center_rtc_pending544',False):return\n        if getattr(self,'module_update532',None) is not None or self.snapshot().get('updating_aso'):\n            self.center_rtc_pending544=False;return\n        if time.monotonic()-self.center_rtc_start_time544>30:\n            self.center_rtc_pending544=False;self.center_rtc_error544='Chưa dừng được luồng cũ; thử lại sau.';return\n        p=self.rtmp_proc497\n        if p is not None:\n            if p.poll() is None:\n                if not self.center_rtc_signaled544:\n                    with contextlib.suppress(ProcessLookupError):p.terminate()\n                    self.center_rtc_signaled544=True\n                return\n            self.rtmp_stop497()\n        if self.live_thread498 and self.live_thread498.is_alive():return\n        if self.capture and self.capture.is_alive():return\n        self.center_rtc_pending544=False\n        self.stream_control486('start',local544=True)\n    def control_tick539(self):")
    w=once(w,"        folder=self.control_dir539;d=read(folder/'state.json',{})","        folder=self.control_dir539;d=read(folder/'state.json',{})\n        self.center_rtc_tick544()")
    w=once(w,"        self.control_proc539=None;self.control_dir539=None","        self.control_proc539=None;self.control_dir539=None;self.center_rtc_pending544=False")
    w=once(w,"centerlive1 centerlive2 centerlive5'.split()","centerlive1 centerlive2 centerlive5 centerrtc'.split()")
    w=once(w,"def control_rtc_url543(url):","def control_local544(data):\n    if not isinstance(data,dict):return None\n    port=data.get('port');token=data.get('token')\n    if type(port) is not int or not 1024<=port<=65535 or not isinstance(token,str) or not re.fullmatch(r'[a-f0-9]{64}',token):return None\n    return ('http://127.0.0.1:'+str(port),token)\n\ndef control_rtc_url543(url):")
    w=once(w,"                target=control_rtc_url543(read(folder/'rtc.json',{}).get('url'))","                endpoint=read(folder/'rtc.json',{})\n                target=control_local544(endpoint)")
    w=once(w,"                    return self.reply(200,answer)\n                except (OSError,ValueError):return self.reply(502,{})","                    return self.reply(200,answer)\n                except urllib.error.HTTPError as e:return self.reply(502,{'error':'Mac WebRTC HTTP '+str(e.code)})\n                except (OSError,ValueError):return self.reply(502,{'error':'Không trao đổi được tín hiệu với Mac'})")
    w=once(w,"CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC · video trực tiếp</h2><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Kết nối video trong app</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button data-c=\\\"st\\\">Mở WebRTC</button><button data-c=\\\"stoff\\\">Dừng</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect');b.disabled=true;try{if(pc543)pc543.close();pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});const pc=pc543;pc.addTransceiver('video',{direction:'recvonly'});pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};pc.onconnectionstatechange=()=>{$('rtcStatus').textContent='WebRTC: '+pc.connectionState};await pc.setLocalDescription(await pc.createOffer());await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer)}catch(e){if(pc543)pc543.close();$('rtcStatus').textContent='Chưa kết nối: bật WebRTC rồi thử lại. '+e.message}finally{b.disabled=false}});\\nwindow.addEventListener('pagehide',()=>{if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"","CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC · video trực tiếp</h2><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Kết nối video trong app</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button id=\\\"rtcStop544\\\" type=\\\"button\\\">Dừng WebRTC</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\nconst sleep544=ms=>new Promise(r=>setTimeout(r,ms));\\nlet rtcAttempt544=0;\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect'),attempt=++rtcAttempt544;b.disabled=true;try{\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;\\n $('rtcStatus').textContent='Đang yêu cầu Mac chuyển sang WebRTC...';\\n await request('command',{command:'centerrtc'});\\n let ready=false;\\n for(let i=0;i<90;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');await sleep544(1500);let d;try{d=await request('state')}catch(e){continue} $('rtcStatus').textContent=d.rtc_detail||'Đang chuẩn bị WebRTC...';if(d.rtc_ready){ready=true;break}if(i>3&&d.rtc_phase==='error')throw Error(d.rtc_detail||'Mac không mở được WebRTC')}\\n if(!ready)throw Error('Mac chưa sẵn sàng sau 135 giây');\\n const pc=pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});pc.addTransceiver('video',{direction:'recvonly'});\\n pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};\\n pc.onconnectionstatechange=()=>{if(pc!==pc543)return;$('rtcStatus').textContent='WebRTC: '+pc.connectionState+(pc.connectionState==='failed'?' · ICE thất bại; thử Wi-Fi khác hoặc Live ảnh.':'')};\\n await pc.setLocalDescription(await pc.createOffer());\\n await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});\\n $('rtcStatus').textContent='Đang trao đổi tín hiệu với Mac...';\\n const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer);\\n }catch(e){if(attempt===rtcAttempt544){if(pc543)pc543.close();pc543=null;$('rtcStatus').textContent='WebRTC: '+e.message}}finally{if(attempt===rtcAttempt544)b.disabled=false}});\\n$('rtcStop544').addEventListener('click',async()=>{++rtcAttempt544;if(pc543)pc543.close();pc543=null;$('rtcVideo').srcObject=null;$('rtcConnect').disabled=false;try{await request('command',{command:'stoff'});$('rtcStatus').textContent='Đã yêu cầu dừng'}catch(e){$('rtcStatus').textContent=e.message}});\\nwindow.addEventListener('pagehide',()=>{if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543()","def control_rtc_selftest544():\n    from unittest.mock import Mock,patch\n    assert control_local544({'port':12345,'token':'a'*64})==('http://127.0.0.1:12345','a'*64)\n    assert control_local544({'port':'12345','token':'a'*64}) is None\n    assert control_local544({'port':12345,'token':'bad'}) is None\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        b=Bot(root,session,lambda m,p=None:None);b.owner=8\n        p=Mock();p.poll.return_value=None;b.rtmp_proc497=p\n        with patch.object(b,'stream_control486') as start:\n            b.center_rtc_start544();b.center_rtc_tick544();b.center_rtc_tick544()\n            p.terminate.assert_called_once();start.assert_not_called()\n            p.poll.return_value=0;b.center_rtc_tick544()\n            assert b.rtmp_proc497 is None\n            start.assert_called_once_with('start',local544=True)\n        assert 'centerrtc' in CONTROL_COMMANDS539 and 'rtc_ready' in CONTROL_PAGE539\n    print('ALLSELF_CONTROL_RTC_544_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544()")
    return once(w,'MODULE_VERSION508="1.0.30"','MODULE_VERSION508="1.0.31"')
edit('telegram_bot.py',telegram544)

# Telegram 1.0.32: verify first frame, reconnect fresh and fall back to authenticated snapshots.
def telegram545(w):
    w=once(w,"        if self.live_thread498 and self.live_thread498.is_alive():return\n        if self.capture and self.capture.is_alive():return\n        self.center_rtc_pending544=False\n        self.stream_control486('start',local544=True)","        if self.live_thread498 and self.live_thread498.is_alive():return\n        if self.capture and self.capture.is_alive():return\n        # A new viewer must not reuse a previously negotiated peer.\n        if self.stream_proc is not None:\n            if self.stream_proc.poll() is None:\n                if not getattr(self,'center_rtc_old_stop545',False):\n                    with contextlib.suppress(ProcessLookupError):self.stream_proc.terminate()\n                    self.center_rtc_old_stop545=True\n                return\n            self.stream_stop486()\n        self.center_rtc_pending544=False\n        self.stream_control486('start',local544=True)")
    w=once(w,"        self.center_rtc_signaled544=False\n        self.live_restart531","        self.center_rtc_signaled544=False;self.center_rtc_old_stop545=False\n        self.live_restart531")
    w=once(w,"        if action=='stoff':self.center_rtc_pending544=False","        if action=='rtcfallback':\n            self.center_rtc_pending544=False\n            if not self.stream_stop486():\n                self.control_event541('reply','Chưa dừng được WebRTC; hãy thử Live ảnh sau.');return\n            self.control_live_only543=True\n            self.control_event541('reply','WebRTC chưa có hình; chuyển sang Live ảnh trực tiếp.')\n            self.live_control498('1');return\n        if action=='rtcfallbackoff':\n            self.center_rtc_pending544=False\n            self.live_restart531=None;self.live_cancel498.set()\n            self.control_event541('reply','Đã yêu cầu dừng Live ảnh dự phòng.');return\n        if action=='stoff':self.center_rtc_pending544=False")
    w=once(w,"centerlive1 centerlive2 centerlive5 centerrtc'.split()","centerlive1 centerlive2 centerlive5 centerrtc rtcfallback rtcfallbackoff'.split()")
    w=once(w,"        self.center_rtc_tick544()\n        if p.poll() is not None:","        if p.poll() is not None:")
    w=once(w,"            self.control_close539();return\n        if d.get('phase')=='ready'","            self.control_close539();return\n        self.center_rtc_tick544()\n        if d.get('phase')=='ready'")
    w=once(w,"CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC · video trực tiếp</h2><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Kết nối video trong app</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button id=\\\"rtcStop544\\\" type=\\\"button\\\">Dừng WebRTC</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok)throw Error(r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn');return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\nconst sleep544=ms=>new Promise(r=>setTimeout(r,ms));\\nlet rtcAttempt544=0;\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect'),attempt=++rtcAttempt544;b.disabled=true;try{\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;\\n $('rtcStatus').textContent='Đang yêu cầu Mac chuyển sang WebRTC...';\\n await request('command',{command:'centerrtc'});\\n let ready=false;\\n for(let i=0;i<90;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');await sleep544(1500);let d;try{d=await request('state')}catch(e){continue} $('rtcStatus').textContent=d.rtc_detail||'Đang chuẩn bị WebRTC...';if(d.rtc_ready){ready=true;break}if(i>3&&d.rtc_phase==='error')throw Error(d.rtc_detail||'Mac không mở được WebRTC')}\\n if(!ready)throw Error('Mac chưa sẵn sàng sau 135 giây');\\n const pc=pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});pc.addTransceiver('video',{direction:'recvonly'});\\n pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};\\n pc.onconnectionstatechange=()=>{if(pc!==pc543)return;$('rtcStatus').textContent='WebRTC: '+pc.connectionState+(pc.connectionState==='failed'?' · ICE thất bại; thử Wi-Fi khác hoặc Live ảnh.':'')};\\n await pc.setLocalDescription(await pc.createOffer());\\n await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});\\n $('rtcStatus').textContent='Đang trao đổi tín hiệu với Mac...';\\n const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer);\\n }catch(e){if(attempt===rtcAttempt544){if(pc543)pc543.close();pc543=null;$('rtcStatus').textContent='WebRTC: '+e.message}}finally{if(attempt===rtcAttempt544)b.disabled=false}});\\n$('rtcStop544').addEventListener('click',async()=>{++rtcAttempt544;if(pc543)pc543.close();pc543=null;$('rtcVideo').srcObject=null;$('rtcConnect').disabled=false;try{await request('command',{command:'stoff'});$('rtcStatus').textContent='Đã yêu cầu dừng'}catch(e){$('rtcStatus').textContent=e.message}});\\nwindow.addEventListener('pagehide',()=>{if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"","CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC · video trực tiếp</h2><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Kết nối video trong app</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button id=\\\"rtcStop544\\\" type=\\\"button\\\">Dừng WebRTC</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok){let detail='';try{detail=(await r.json()).error||''}catch(e){}throw Error(detail|| (r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn (HTTP '+r.status+')'))}return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\nconst sleep544=ms=>new Promise(r=>setTimeout(r,ms));\\nlet rtcAttempt544=0,rtcFallback545=false;\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect'),attempt=++rtcAttempt544;b.disabled=true;rtcFallback545=false;try{\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;\\n $('rtcStatus').textContent='Đang yêu cầu Mac chuyển sang WebRTC...';\\n await request('command',{command:'centerrtc'});\\n let ready=false;\\n for(let i=0;i<90;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');await sleep544(1500);let d;try{d=await request('state')}catch(e){continue} $('rtcStatus').textContent=d.rtc_detail||'Đang chuẩn bị WebRTC...';if(d.rtc_ready){ready=true;break}if(i>3&&d.rtc_phase==='error')throw Error(d.rtc_detail||'Mac không mở được WebRTC')}\\n if(!ready)throw Error('Mac chưa sẵn sàng sau 135 giây');\\n const pc=pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});pc.addTransceiver('video',{direction:'recvonly'});\\n pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};\\n pc.onconnectionstatechange=()=>{if(pc!==pc543)return;$('rtcStatus').textContent='WebRTC: '+pc.connectionState+(pc.connectionState==='failed'?' · ICE thất bại; thử Wi-Fi khác hoặc Live ảnh.':'')};\\n await pc.setLocalDescription(await pc.createOffer());\\n await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});\\n $('rtcStatus').textContent='Đang trao đổi tín hiệu với Mac...';\\n const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer);\\n $('rtcStatus').textContent='Đang chờ khung hình đầu tiên…';\\n let frame=false;\\n for(let i=0;i<40;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');const v=$('rtcVideo');if(v.videoWidth>0&&v.readyState>=2){frame=true;break}if(['failed','closed'].includes(pc.connectionState))throw Error('ICE / kết nối video thất bại');await sleep544(500)}\\n if(!frame)throw Error('Không nhận được khung hình sau 20 giây');\\n $('rtcStatus').textContent='Đang nhận video · '+$('rtcVideo').videoWidth+'×'+$('rtcVideo').videoHeight;\\n }catch(e){if(attempt===rtcAttempt544){if(pc543)pc543.close();pc543=null;$('rtcStatus').textContent='WebRTC: '+e.message+' · đang thử Live ảnh';try{await request('command',{command:'rtcfallback'});rtcFallback545=true;$('rtcStatus').textContent='WebRTC chưa có hình · chuyển sang Live ảnh ở phía trên.'}catch(err){$('rtcStatus').textContent='WebRTC: '+e.message+' · hãy chọn Live ảnh 1 giây.'}}}finally{if(attempt===rtcAttempt544)b.disabled=false}});\\n$('rtcStop544').addEventListener('click',async()=>{++rtcAttempt544;if(pc543)pc543.close();pc543=null;$('rtcVideo').srcObject=null;$('rtcConnect').disabled=false;try{await request('command',{command:rtcFallback545?'rtcfallbackoff':'stoff'});rtcFallback545=false;$('rtcStatus').textContent='Đã yêu cầu dừng'}catch(e){$('rtcStatus').textContent=e.message}});\\nwindow.addEventListener('pagehide',()=>{if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544()","def control_rtc_retry_selftest545():\n    from unittest.mock import Mock,patch\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        b=Bot(root,session,lambda m,p=None:None);b.owner=8\n        p=Mock();p.poll.return_value=None;b.stream_proc=p\n        with patch.object(b,'stream_control486') as start:\n            b.center_rtc_start544();b.center_rtc_tick544();b.center_rtc_tick544()\n            p.terminate.assert_called_once();start.assert_not_called()\n            p.poll.return_value=0;b.center_rtc_tick544()\n            start.assert_called_once_with('start',local544=True)\n        assert 'rtcfallback' in CONTROL_COMMANDS539 and 'rtcfallbackoff' in CONTROL_COMMANDS539\n        assert 'videoWidth>0' in CONTROL_PAGE539 and 'khung hình đầu tiên' in CONTROL_PAGE539\n    print('ALLSELF_CONTROL_RTC_RETRY_545_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544();control_rtc_retry_selftest545()")
    return once(w,'MODULE_VERSION508="1.0.31"','MODULE_VERSION508="1.0.32"')
edit('telegram_bot.py',telegram545)

# Telegram 1.0.33: health-checked Control Center tunnel failover and fresh launch buttons.
def telegram546(w):
    w=once(w,"        self.control_close539()\n        folder=pathlib.Path(tempfile.mkdtemp(prefix='control-',dir=self.root))","        if not self.control_close539():\n            self.send('Phiên cũ đang đóng. Gửi /control lại sau khi bot xác nhận.');return\n        folder=pathlib.Path(tempfile.mkdtemp(prefix='control-',dir=self.root))")
    w=once(w,"        if p is not None and p.poll() is None:\n            d=read(self.control_dir539/'state.json',{})\n            if d.get('phase')=='ready':self.control_link539(d['url'])","        if p is not None and p.poll() is None:\n            d=read(self.control_dir539/'state.json',{})\n            if getattr(self,'control_closing546',False):\n                self.control_reopen546=True;self.send('Sẽ mở phiên mới sau khi phiên cũ đóng.');return\n            if d.get('phase')=='ready' and time.time()-d.get('checked',0)<=30:self.control_link539(d['url'])")
    w=once(w,"self.control_dir539=folder;self.control_announced539=False","self.control_dir539=folder;self.control_announced539=False;self.control_closing546=False;self.control_reopen546=False;self.control_url546=None")
    w=once(w,"    def control_link539(self,url):","    def control_retire546(self):\n        mid=getattr(self,'control_message546',None)\n        self.control_message546=None\n        if type(mid) is int and self.owner is not None:\n            try:self.call('editMessageReplyMarkup',{'chat_id':self.owner,'message_id':mid,'reply_markup':{'inline_keyboard':[[{'text':'Mở phiên mới','callback_data':'as502:control'}]]}})\n            except (BotError,OSError):pass\n    def control_link539(self,url):")
    w=once(w,"        self.call('sendMessage',{'chat_id':self.owner,'text':'ALL SELF PRO · Control Center\\nPhiên riêng tối đa 30 phút. Chỉ tài khoản đã ghép đôi được phép điều khiển.','reply_markup':{'inline_keyboard':[[{'text':'Mở Control Center','web_app':{'url':url}}],[{'text':'Đóng phiên','callback_data':'as502:controloff'}]]}})","        self.control_retire546()\n        msg=self.call('sendMessage',{'chat_id':self.owner,'text':'ALL SELF PRO · Control Center\\nPhiên riêng tối đa 30 phút. Chỉ tài khoản đã ghép đôi được phép điều khiển.','reply_markup':{'inline_keyboard':[[{'text':'Mở Control Center','web_app':{'url':url}}],[{'text':'Đóng phiên','callback_data':'as502:controloff'}]]}})\n        self.control_message546=msg.get('message_id') if isinstance(msg,dict) else None")
    w=once(w,"    def control_close539(self):\n        p=getattr(self,'control_proc539',None)","    def control_close539(self):\n        self.control_closing546=True\n        self.control_retire546()\n        p=getattr(self,'control_proc539',None)")
    w=once(w,"        if p.poll() is not None:\n            if not getattr(self,'control_announced539',False):self.send('Không mở được HTTPS Control Center. Menu Telegram vẫn dùng được.')\n            self.control_close539();return\n        self.center_rtc_tick544()\n        if d.get('phase')=='ready' and not self.control_announced539:\n            self.control_link539(d['url']);self.control_announced539=True","        if p.poll() is not None:\n            reopen=getattr(self,'control_reopen546',False)\n            closing=getattr(self,'control_closing546',False)\n            announced=getattr(self,'control_announced539',False)\n            self.control_close539()\n            if reopen:self.control_open539()\n            elif not closing:self.send('Control Center đã đóng hoặc mất HTTPS. Gửi /control để mở phiên mới.' if announced else 'Không mở được HTTPS Control Center. Menu Telegram vẫn dùng được.')\n            return\n        if getattr(self,'control_closing546',False):return\n        self.center_rtc_tick544()\n        if d.get('phase')=='ready' and d.get('url')!=getattr(self,'control_url546',None):\n            self.control_link539(d['url']);self.control_announced539=True;self.control_url546=d['url']\n        elif d.get('phase')=='reconnecting' and getattr(self,'control_url546',None):\n            self.control_retire546();self.control_url546=None;self.send('Control Center mất HTTPS, đang tự đổi đường kết nối. Nút mới sẽ xuất hiện khi đã xác minh.')")
    w=once(w,"        preferred=tunnel_plan492(tunnel_cooldown491(root),ngrok_binary492())\n        for index,(provider,protocol) in enumerate(preferred):","        preferred=tunnel_plan492(tunnel_cooldown491(root),ngrok_binary492())\n        # Bounded retries within the original 30-minute session.\n        for index,(provider,protocol) in enumerate(preferred*3):")
    w=once(w,"                        if base and tunnel_probe490(base,health):\n                            write(folder/'state.json',{'phase':'ready','url':base+'/'+nonce+'/','provider':provider})\n                            while alive() and tunnel.poll() is None:stop.wait(.5)\n                            return","                        if base and tunnel_probe490(base,health):\n                            if not alive() or tunnel.poll() is not None:break\n                            write(folder/'state.json',{'phase':'ready','url':base+'/'+nonce+'/','provider':provider,'checked':time.time()})\n                            misses=0;next_probe=time.monotonic()+8\n                            while alive() and tunnel.poll() is None:\n                                if time.monotonic()>=next_probe:\n                                    ok=tunnel_probe490(base,health)\n                                    misses=0 if ok else misses+1\n                                    if ok:write(folder/'state.json',{'phase':'ready','url':base+'/'+nonce+'/','provider':provider,'checked':time.time()})\n                                    if misses>=2:break\n                                    next_probe=time.monotonic()+8\n                                stop.wait(.5)\n                            if not alive():return\n                            write(folder/'state.json',{'phase':'reconnecting'})\n                            break")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544();control_rtc_retry_selftest545()","def control_tunnel_selftest546():\n    from unittest.mock import Mock,patch\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        calls=[]\n        def api(m,p=None):\n            calls.append((m,p));return {'message_id':len(calls)}\n        b=Bot(root,session,api);b.owner=8\n        folder=root/'control-test';folder.mkdir();b.control_dir539=folder\n        p=Mock();p.poll.return_value=None;b.control_proc539=p\n        b.control_announced539=False\n        url='https://abc.lhr.life/'+'a'*48+'/'\n        write(folder/'state.json',{'phase':'ready','url':url,'checked':time.time()})\n        b.control_tick539();assert b.control_url546==url\n        write(folder/'state.json',{'phase':'reconnecting'})\n        b.control_tick539();assert b.control_url546 is None\n        assert any(m=='editMessageReplyMarkup' for m,_ in calls)\n        new='https://def.lhr.life/'+'a'*48+'/'\n        write(folder/'state.json',{'phase':'ready','url':new,'checked':time.time()})\n        b.control_tick539();assert b.control_url546==new\n        b.control_close539();b.control_open539();assert b.control_reopen546\n        p.poll.return_value=0\n        with patch.object(b,'control_open539') as reopen:b.control_tick539();reopen.assert_called_once()\n    print('ALLSELF_CONTROL_TUNNEL_546_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544();control_rtc_retry_selftest545();control_tunnel_selftest546()")
    return once(w,'MODULE_VERSION508="1.0.32"','MODULE_VERSION508="1.0.33"')
edit('telegram_bot.py',telegram546)

# Telegram 1.0.34: independent authenticated HTTPS motion view (MJPEG latest-frame delivery).
def telegram547(w):
    w=once(w,"'ALLSELF_STREAM_LOCAL544':'1' if local544 else '0'})","'ALLSELF_STREAM_LOCAL544':'1' if local544 is True else '0','ALLSELF_STREAM_HTTPS547':'1' if local544=='https' else '0'})")
    w=once(w,"    def center_rtc_start544(self):\n        self.center_rtc_error544=None","    def center_rtc_start544(self,mode=True):\n        self.center_rtc_mode547=mode\n        self.center_rtc_error544=None")
    w=once(w,"        self.stream_control486('start',local544=True)","        self.stream_control486('start',local544=getattr(self,'center_rtc_mode547',True))")
    w=once(w,"        if action=='centerrtc':\n            self.center_rtc_start544();return","        if action=='centerrtc':\n            self.center_rtc_start544();return\n        if action=='centerhttps':\n            self.center_rtc_start544('https');return")
    w=once(w,"centerrtc rtcfallback rtcfallbackoff'.split()","centerrtc rtcfallback rtcfallbackoff centerhttps'.split()")
    w=once(w,"    def control_close539(self):\n        self.control_closing546=True","    def control_close539(self):\n        if getattr(self,'stream_local544',False)=='https' and self.stream_proc and self.stream_proc.poll() is None:\n            with contextlib.suppress(ProcessLookupError):self.stream_proc.terminate()\n        self.control_closing546=True")
    w=once(w,"            elif phase=='connected':self.send('Live View đã kết nối trực tiếp.')","            elif phase=='connected':self.send('Mac đã tạo khung hình HTTPS; chờ Mini App nhận hình.' if getattr(self,'stream_local544',False)=='https' else 'Live View đã kết nối trực tiếp.')")
    w=once(w,"        if self.stream_proc.poll() is not None:\n            if phase not in ('error','ended'):","        if self.stream_proc.poll() is not None:\n            if phase=='error' and getattr(self,'stream_local544',False)=='https':self.center_rtc_error544=str(d.get('message','Lỗi luồng HTTPS'))[:300]\n            if phase not in ('error','ended'):")
    w=once(w,"        view['rtc_ready']=bool(target and stream.get('phase')=='ready')","        if self.stream_dir and running(self.stream_proc) and getattr(self,'stream_local544',False)=='https':\n            write(folder/'https547.json',{'folder':self.stream_dir.name})\n        else:(folder/'https547.json').unlink(missing_ok=True)\n        view['rtc_ready']=bool(target and stream.get('phase')=='ready')")
    w=once(w,"def stream_main486(folder,height,fps):\n    try:","def https_frame_args547(ff,index,height,out):\n    if not str(index).isdigit() or height not in (480,720):raise ValueError('screen configuration')\n    return [ff,'-hide_banner','-nostdin','-loglevel','error','-f','avfoundation','-framerate','15','-capture_cursor','1','-i',str(index)+':none','-an','-vf','fps=8,scale=-2:'+str(height),'-c:v','mjpeg','-q:v','7','-threads','1','-f','image2','-update','1','-atomic_writing','1',str(out)]\ndef stream_https547(folder,height):\n    parent=os.getppid();stop=threading.Event();proc=None\n    for sig in (signal.SIGTERM,signal.SIGINT):signal.signal(sig,lambda *args:stop.set())\n    frame=folder/'latest547.jpg'\n    try:\n        ff=binary486('ffmpeg');stream_state486(folder,'starting','Đang mở màn hình qua HTTPS.')\n        result=subprocess.run([ff,'-hide_banner','-f','avfoundation','-list_devices','true','-i',''],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=8)\n        found=SCREEN486.search(result.stderr.decode(errors='replace'))\n        if not found:raise RuntimeError('Không thấy Capture screen 0. Kiểm tra quyền ghi màn hình.')\n        proc=subprocess.Popen(https_frame_args547(ff,found[1],min(height,720),frame),stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)\n        deadline=time.monotonic()+600;last=time.monotonic();stamp=None;started=False\n        while not stop.is_set() and os.getppid()==parent and time.monotonic()<deadline:\n            if proc.poll() is not None:raise RuntimeError('FFmpeg đã dừng trước khi kết thúc phiên HTTPS.')\n            try:\n                st=frame.stat()\n                if 0<st.st_size<=2*1024*1024 and st.st_mtime_ns!=stamp:\n                    stamp=st.st_mtime_ns;last=time.monotonic()\n                    if not started:stream_state486(folder,'connected','Mac đã tạo khung hình HTTPS.');started=True\n            except OSError:pass\n            if time.monotonic()-last>15:raise RuntimeError('Mac không tạo được khung hình HTTPS trong 15 giây; kiểm tra quyền Screen Recording.')\n            stop.wait(.25)\n        stream_state486(folder,'ended','Phiên video HTTPS đã dừng.')\n    except (OSError,RuntimeError,subprocess.SubprocessError) as e:\n        stream_state486(folder,'error',str(e)[:300] if isinstance(e,RuntimeError) else 'Không mở được FFmpeg HTTPS.')\n    finally:\n        if proc and proc.poll() is None:\n            with contextlib.suppress(ProcessLookupError):proc.terminate()\n            try:proc.wait(timeout=3)\n            except subprocess.TimeoutExpired:proc.kill();proc.wait()\n        frame.unlink(missing_ok=True)\n\ndef stream_main486(folder,height,fps):\n    if os.environ.get('ALLSELF_STREAM_HTTPS547')=='1':return stream_https547(folder,height)\n    try:")
    w=once(w,"('state','command','media','rtc')","('state','command','media','rtc','frame')")
    w=once(w,"            if self.path.endswith('/media'):","            if self.path.endswith('/frame'):\n                name=read(folder/'https547.json',{}).get('folder','')\n                if not isinstance(name,str) or not re.fullmatch(r'live-[a-zA-Z0-9_-]{1,64}',name):return self.reply(404,{})\n                target=root/name/'latest547.jpg'\n                if target.parent.is_symlink() or target.is_symlink():return self.reply(404,{})\n                try:\n                    with open(target,'rb') as f:\n                        st=os.fstat(f.fileno());size=st.st_size\n                        if not 0<size<=2*1024*1024 or time.time()-st.st_mtime>5:return self.reply(404,{})\n                        seq=str(st.st_mtime_ns)\n                        if data.get('seq')==seq:\n                            self.send_response(204);self.send_header('Cache-Control','no-store');self.end_headers();return\n                        self.send_response(200);self.send_header('Content-Type','image/jpeg');self.send_header('Content-Length',str(size));self.send_header('X-Frame-Id',seq);self.send_header('Cache-Control','no-store');self.send_header('X-Content-Type-Options','nosniff');self.end_headers()\n                        shutil.copyfileobj(f,self.wfile,65536)\n                    return\n                except FileNotFoundError:return self.reply(404,{})\n                except OSError:return\n            if self.path.endswith('/media'):")
    w=once(w,"CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>WebRTC · video trực tiếp</h2><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Kết nối video trong app</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button id=\\\"rtcStop544\\\" type=\\\"button\\\">Dừng WebRTC</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok){let detail='';try{detail=(await r.json()).error||''}catch(e){}throw Error(detail|| (r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn (HTTP '+r.status+')'))}return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\nconst sleep544=ms=>new Promise(r=>setTimeout(r,ms));\\nlet rtcAttempt544=0,rtcFallback545=false;\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect'),attempt=++rtcAttempt544;b.disabled=true;rtcFallback545=false;try{\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;\\n $('rtcStatus').textContent='Đang yêu cầu Mac chuyển sang WebRTC...';\\n await request('command',{command:'centerrtc'});\\n let ready=false;\\n for(let i=0;i<90;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');await sleep544(1500);let d;try{d=await request('state')}catch(e){continue} $('rtcStatus').textContent=d.rtc_detail||'Đang chuẩn bị WebRTC...';if(d.rtc_ready){ready=true;break}if(i>3&&d.rtc_phase==='error')throw Error(d.rtc_detail||'Mac không mở được WebRTC')}\\n if(!ready)throw Error('Mac chưa sẵn sàng sau 135 giây');\\n const pc=pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});pc.addTransceiver('video',{direction:'recvonly'});\\n pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};\\n pc.onconnectionstatechange=()=>{if(pc!==pc543)return;$('rtcStatus').textContent='WebRTC: '+pc.connectionState+(pc.connectionState==='failed'?' · ICE thất bại; thử Wi-Fi khác hoặc Live ảnh.':'')};\\n await pc.setLocalDescription(await pc.createOffer());\\n await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});\\n $('rtcStatus').textContent='Đang trao đổi tín hiệu với Mac...';\\n const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer);\\n $('rtcStatus').textContent='Đang chờ khung hình đầu tiên…';\\n let frame=false;\\n for(let i=0;i<40;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');const v=$('rtcVideo');if(v.videoWidth>0&&v.readyState>=2){frame=true;break}if(['failed','closed'].includes(pc.connectionState))throw Error('ICE / kết nối video thất bại');await sleep544(500)}\\n if(!frame)throw Error('Không nhận được khung hình sau 20 giây');\\n $('rtcStatus').textContent='Đang nhận video · '+$('rtcVideo').videoWidth+'×'+$('rtcVideo').videoHeight;\\n }catch(e){if(attempt===rtcAttempt544){if(pc543)pc543.close();pc543=null;$('rtcStatus').textContent='WebRTC: '+e.message+' · đang thử Live ảnh';try{await request('command',{command:'rtcfallback'});rtcFallback545=true;$('rtcStatus').textContent='WebRTC chưa có hình · chuyển sang Live ảnh ở phía trên.'}catch(err){$('rtcStatus').textContent='WebRTC: '+e.message+' · hãy chọn Live ảnh 1 giây.'}}}finally{if(attempt===rtcAttempt544)b.disabled=false}});\\n$('rtcStop544').addEventListener('click',async()=>{++rtcAttempt544;if(pc543)pc543.close();pc543=null;$('rtcVideo').srcObject=null;$('rtcConnect').disabled=false;try{await request('command',{command:rtcFallback545?'rtcfallbackoff':'stoff'});rtcFallback545=false;$('rtcStatus').textContent='Đã yêu cầu dừng'}catch(e){$('rtcStatus').textContent=e.message}});\\nwindow.addEventListener('pagehide',()=>{if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"","CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>Video trực tiếp · Live View</h2><img id=\\\"httpsFrame547\\\" alt=\\\"Màn hình Mac\\\" style=\\\"display:none;width:100%;background:#000;border-radius:12px\\\"/><button class=\\\"primary wide\\\" id=\\\"httpsConnect547\\\" type=\\\"button\\\">▶ Xem trực tiếp qua HTTPS</button><small id=\\\"httpsStatus547\\\">Không cần WebRTC / TURN</small><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Thử WebRTC (P2P)</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button id=\\\"rtcStop544\\\" type=\\\"button\\\">Dừng video</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok){let detail='';try{detail=(await r.json()).error||''}catch(e){}throw Error(detail|| (r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn (HTTP '+r.status+')'))}return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\nconst sleep544=ms=>new Promise(r=>setTimeout(r,ms));\\nlet rtcAttempt544=0,rtcFallback545=false,httpsRun547=0,httpsAbort547=null,httpsURL547=null;\\nfunction stopHTTPS547(){++httpsRun547;if(httpsAbort547)httpsAbort547.abort();httpsAbort547=null;const img=$('httpsFrame547');img.style.display='none';img.removeAttribute('src');delete img.dataset.ready;if(httpsURL547)URL.revokeObjectURL(httpsURL547);httpsURL547=null}\\nasync function startHTTPS547(){\\n stopHTTPS547();const attempt=httpsRun547;const b=$('httpsConnect547');b.disabled=true;\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;$('rtcVideo').style.display='none';\\n const status=$('httpsStatus547');status.textContent='Đang chuẩn bị luồng HTTPS…';\\n try{\\n   await request('command',{command:'centerhttps'});\\n   let seq='',frames=0,windowAt=performance.now(),lastFrame=performance.now(),began=lastFrame;\\n   while(attempt===httpsRun547){\\n     if(!document.getElementById('live').classList.contains('on')||document.hidden){await sleep544(500);lastFrame=performance.now();continue}\\n     const controller=new AbortController();httpsAbort547=controller;const timer=setTimeout(()=>controller.abort(),6000);\\n     try{\\n       const res=await fetch('./frame',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({seq}),signal:controller.signal,cache:'no-store'});\\n       if(attempt!==httpsRun547)return;\\n       if(res.status===403||res.status===410){status.textContent='Phiên hết hạn';break}\\n       if(res.ok&&res.status!==204){\\n         const id=res.headers.get('X-Frame-Id')||'';const blob=await res.blob();\\n         if(attempt!==httpsRun547)return;\\n         if(id&&id!==seq&&blob.size){const url=URL.createObjectURL(blob);const img=$('httpsFrame547');const decoded=new Image();decoded.src=url;try{await decoded.decode()}catch(e){URL.revokeObjectURL(url);continue}\\n           if(attempt!==httpsRun547){URL.revokeObjectURL(url);return}\\n           if(httpsURL547)URL.revokeObjectURL(httpsURL547);httpsURL547=url;img.src=url;img.style.display='block';seq=id;lastFrame=performance.now();frames++;\\n           const elapsed=lastFrame-windowAt;if(elapsed>=1000){status.textContent='HTTPS · '+Math.round(frames*1000/elapsed)+' FPS thực tế';frames=0;windowAt=lastFrame}else if(!img.dataset.ready){img.dataset.ready='1';status.textContent='Đã nhận hình trực tiếp'}\\n         }\\n       }else if(res.status>=400&&res.status!==404){status.textContent='HTTPS HTTP '+res.status}\\n     }catch(e){if(attempt!==httpsRun547)return;status.textContent='HTTPS: '+e.message}\\n     finally{clearTimeout(timer);if(httpsAbort547===controller)httpsAbort547=null}\\n     if(performance.now()-lastFrame>15000){let d;try{d=await request('state')}catch(e){}status.textContent=d?.rtc_detail||'Chưa nhận được khung hình từ Mac';if(d?.rtc_phase==='error'||performance.now()-began>120000&&performance.now()-lastFrame>30000)break}\\n     await sleep544(120)\\n   }\\n }catch(e){if(attempt===httpsRun547)status.textContent='HTTPS: '+e.message}\\n finally{if(attempt===httpsRun547)b.disabled=false}\\n}\\n$('httpsConnect547').addEventListener('click',()=>{++rtcAttempt544;$('rtcConnect').disabled=false;startHTTPS547()});\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect'),attempt=++rtcAttempt544;b.disabled=true;rtcFallback545=false;stopHTTPS547();$('httpsConnect547').disabled=false;$('rtcVideo').style.display='block';try{\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;\\n $('rtcStatus').textContent='Đang yêu cầu Mac chuyển sang WebRTC...';\\n await request('command',{command:'centerrtc'});\\n let ready=false;\\n for(let i=0;i<90;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');await sleep544(1500);let d;try{d=await request('state')}catch(e){continue} $('rtcStatus').textContent=d.rtc_detail||'Đang chuẩn bị WebRTC...';if(d.rtc_ready){ready=true;break}if(i>3&&d.rtc_phase==='error')throw Error(d.rtc_detail||'Mac không mở được WebRTC')}\\n if(!ready)throw Error('Mac chưa sẵn sàng sau 135 giây');\\n const pc=pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});pc.addTransceiver('video',{direction:'recvonly'});\\n pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};\\n pc.onconnectionstatechange=()=>{if(pc!==pc543)return;$('rtcStatus').textContent='WebRTC: '+pc.connectionState+(pc.connectionState==='failed'?' · ICE thất bại; thử Wi-Fi khác hoặc Live ảnh.':'')};\\n await pc.setLocalDescription(await pc.createOffer());\\n await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});\\n $('rtcStatus').textContent='Đang trao đổi tín hiệu với Mac...';\\n const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer);\\n $('rtcStatus').textContent='Đang chờ khung hình đầu tiên…';\\n let frame=false;\\n for(let i=0;i<40;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');const v=$('rtcVideo');if(v.videoWidth>0&&v.readyState>=2){frame=true;break}if(['failed','closed'].includes(pc.connectionState))throw Error('ICE / kết nối video thất bại');await sleep544(500)}\\n if(!frame)throw Error('Không nhận được khung hình sau 20 giây');\\n $('rtcStatus').textContent='Đang nhận video · '+$('rtcVideo').videoWidth+'×'+$('rtcVideo').videoHeight;\\n }catch(e){if(attempt===rtcAttempt544){if(pc543)pc543.close();pc543=null;$('rtcStatus').textContent='WebRTC: '+e.message+' · chuyển sang HTTPS';startHTTPS547()}}finally{if(attempt===rtcAttempt544)b.disabled=false}});\\n$('rtcStop544').addEventListener('click',async()=>{++rtcAttempt544;stopHTTPS547();$('httpsConnect547').disabled=false;if(pc543)pc543.close();pc543=null;$('rtcVideo').srcObject=null;$('rtcConnect').disabled=false;try{await request('command',{command:rtcFallback545?'rtcfallbackoff':'stoff'});rtcFallback545=false;$('rtcStatus').textContent='Đã yêu cầu dừng'}catch(e){$('rtcStatus').textContent=e.message}});\\nwindow.addEventListener('pagehide',()=>{stopHTTPS547();if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544();control_rtc_retry_selftest545();control_tunnel_selftest546()","def control_https_selftest547():\n    from unittest.mock import Mock,patch\n    args=https_frame_args547('ffmpeg','0',480,'latest.jpg')\n    assert '-atomic_writing' in args and args[args.index('-c:v')+1]=='mjpeg'\n    assert args[args.index('-i')+1]=='0:none' and '-an' in args\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'s';session.mkdir()\n        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})\n        b=Bot(root,session,lambda m,p=None:None);b.owner=8\n        with patch.object(b,'stream_control486') as start:\n            b.center_rtc_start544('https');b.center_rtc_tick544()\n            start.assert_called_once_with('start',local544='https')\n        folder=root/'control-test';folder.mkdir();b.control_dir539=folder\n        b.control_proc539=Mock();b.control_proc539.poll.return_value=None;b.control_announced539=True\n        b.stream_dir=root/'live-test';b.stream_dir.mkdir()\n        b.stream_proc=Mock();b.stream_proc.poll.return_value=None;b.stream_local544='https'\n        b.control_tick539()\n        assert read(folder/'https547.json',{})['folder']=='live-test'\n        assert 'centerhttps' in CONTROL_COMMANDS539 and 'httpsFrame547' in CONTROL_PAGE539\n    print('ALLSELF_CONTROL_HTTPS_547_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544();control_rtc_retry_selftest545();control_tunnel_selftest546();control_https_selftest547()")
    return once(w,'MODULE_VERSION508="1.0.33"','MODULE_VERSION508="1.0.34"')
edit('telegram_bot.py',telegram547)

# Telegram 1.0.35: authenticated JSON frame transport over proven state endpoint.
def telegram548(w):
    w=once(w,"def control_worker539(folder,owner):","def control_frame548(root,folder,seq):\n    import base64\n    name=read(folder/'https547.json',{}).get('folder','')\n    if not isinstance(name,str) or not re.fullmatch(r'live-[a-zA-Z0-9_-]{1,64}',name):return {'detail':'Mac đang chuẩn bị luồng ảnh'}\n    target=root/name/'latest547.jpg'\n    if target.parent.is_symlink() or target.is_symlink():return {'detail':'Đường dẫn ảnh không hợp lệ'}\n    try:\n        with open(target,'rb') as f:\n            st=os.fstat(f.fileno())\n            if not 0<st.st_size<=512*1024:return {'detail':'Kích thước ảnh không hợp lệ'}\n            if time.time()-st.st_mtime>5:return {'detail':'Khung hình Mac đã cũ'}\n            key=name+':'+str(st.st_mtime_ns)\n            if seq==key:return {'seq':key,'unchanged':True}\n            data=f.read(512*1024+1)\n            if len(data)!=st.st_size or not data.startswith(b'\\xff\\xd8') or not data.endswith(b'\\xff\\xd9'):return {'detail':'JPEG chưa hoàn chỉnh'}\n            return {'seq':key,'bytes':len(data),'jpeg':base64.b64encode(data).decode('ascii')}\n    except OSError:return {'detail':'Mac chưa có ảnh mới'}\n\ndef control_worker539(folder,owner):")
    w=once(w,"if self.path.endswith('/state'):\n                d=read(folder/'view.json',{})","if self.path.endswith('/state'):\n                if data.get('frame_only') is True:\n                    self.connection.settimeout(15)\n                    return self.reply(200,control_frame548(root,folder,data.get('seq')))\n                d=read(folder/'view.json',{})")
    w=once(w,"img-src blob:; media-src blob: 'self'","img-src blob: data:; media-src blob: 'self'")
    w=once(w,"'-vf','fps=8,scale=-2:'+str(height),'-c:v','mjpeg','-q:v','7'","'-vf','fps=8,scale=-2:'+str(height),'-c:v','mjpeg','-q:v','10'")
    w=once(w,"CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>Video trực tiếp · Live View</h2><img id=\\\"httpsFrame547\\\" alt=\\\"Màn hình Mac\\\" style=\\\"display:none;width:100%;background:#000;border-radius:12px\\\"/><button class=\\\"primary wide\\\" id=\\\"httpsConnect547\\\" type=\\\"button\\\">▶ Xem trực tiếp qua HTTPS</button><small id=\\\"httpsStatus547\\\">Không cần WebRTC / TURN</small><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Thử WebRTC (P2P)</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button id=\\\"rtcStop544\\\" type=\\\"button\\\">Dừng video</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok){let detail='';try{detail=(await r.json()).error||''}catch(e){}throw Error(detail|| (r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn (HTTP '+r.status+')'))}return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\nconst sleep544=ms=>new Promise(r=>setTimeout(r,ms));\\nlet rtcAttempt544=0,rtcFallback545=false,httpsRun547=0,httpsAbort547=null,httpsURL547=null;\\nfunction stopHTTPS547(){++httpsRun547;if(httpsAbort547)httpsAbort547.abort();httpsAbort547=null;const img=$('httpsFrame547');img.style.display='none';img.removeAttribute('src');delete img.dataset.ready;if(httpsURL547)URL.revokeObjectURL(httpsURL547);httpsURL547=null}\\nasync function startHTTPS547(){\\n stopHTTPS547();const attempt=httpsRun547;const b=$('httpsConnect547');b.disabled=true;\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;$('rtcVideo').style.display='none';\\n const status=$('httpsStatus547');status.textContent='Đang chuẩn bị luồng HTTPS…';\\n try{\\n   await request('command',{command:'centerhttps'});\\n   let seq='',frames=0,windowAt=performance.now(),lastFrame=performance.now(),began=lastFrame;\\n   while(attempt===httpsRun547){\\n     if(!document.getElementById('live').classList.contains('on')||document.hidden){await sleep544(500);lastFrame=performance.now();continue}\\n     const controller=new AbortController();httpsAbort547=controller;const timer=setTimeout(()=>controller.abort(),6000);\\n     try{\\n       const res=await fetch('./frame',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({seq}),signal:controller.signal,cache:'no-store'});\\n       if(attempt!==httpsRun547)return;\\n       if(res.status===403||res.status===410){status.textContent='Phiên hết hạn';break}\\n       if(res.ok&&res.status!==204){\\n         const id=res.headers.get('X-Frame-Id')||'';const blob=await res.blob();\\n         if(attempt!==httpsRun547)return;\\n         if(id&&id!==seq&&blob.size){const url=URL.createObjectURL(blob);const img=$('httpsFrame547');const decoded=new Image();decoded.src=url;try{await decoded.decode()}catch(e){URL.revokeObjectURL(url);continue}\\n           if(attempt!==httpsRun547){URL.revokeObjectURL(url);return}\\n           if(httpsURL547)URL.revokeObjectURL(httpsURL547);httpsURL547=url;img.src=url;img.style.display='block';seq=id;lastFrame=performance.now();frames++;\\n           const elapsed=lastFrame-windowAt;if(elapsed>=1000){status.textContent='HTTPS · '+Math.round(frames*1000/elapsed)+' FPS thực tế';frames=0;windowAt=lastFrame}else if(!img.dataset.ready){img.dataset.ready='1';status.textContent='Đã nhận hình trực tiếp'}\\n         }\\n       }else if(res.status>=400&&res.status!==404){status.textContent='HTTPS HTTP '+res.status}\\n     }catch(e){if(attempt!==httpsRun547)return;status.textContent='HTTPS: '+e.message}\\n     finally{clearTimeout(timer);if(httpsAbort547===controller)httpsAbort547=null}\\n     if(performance.now()-lastFrame>15000){let d;try{d=await request('state')}catch(e){}status.textContent=d?.rtc_detail||'Chưa nhận được khung hình từ Mac';if(d?.rtc_phase==='error'||performance.now()-began>120000&&performance.now()-lastFrame>30000)break}\\n     await sleep544(120)\\n   }\\n }catch(e){if(attempt===httpsRun547)status.textContent='HTTPS: '+e.message}\\n finally{if(attempt===httpsRun547)b.disabled=false}\\n}\\n$('httpsConnect547').addEventListener('click',()=>{++rtcAttempt544;$('rtcConnect').disabled=false;startHTTPS547()});\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect'),attempt=++rtcAttempt544;b.disabled=true;rtcFallback545=false;stopHTTPS547();$('httpsConnect547').disabled=false;$('rtcVideo').style.display='block';try{\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;\\n $('rtcStatus').textContent='Đang yêu cầu Mac chuyển sang WebRTC...';\\n await request('command',{command:'centerrtc'});\\n let ready=false;\\n for(let i=0;i<90;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');await sleep544(1500);let d;try{d=await request('state')}catch(e){continue} $('rtcStatus').textContent=d.rtc_detail||'Đang chuẩn bị WebRTC...';if(d.rtc_ready){ready=true;break}if(i>3&&d.rtc_phase==='error')throw Error(d.rtc_detail||'Mac không mở được WebRTC')}\\n if(!ready)throw Error('Mac chưa sẵn sàng sau 135 giây');\\n const pc=pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});pc.addTransceiver('video',{direction:'recvonly'});\\n pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};\\n pc.onconnectionstatechange=()=>{if(pc!==pc543)return;$('rtcStatus').textContent='WebRTC: '+pc.connectionState+(pc.connectionState==='failed'?' · ICE thất bại; thử Wi-Fi khác hoặc Live ảnh.':'')};\\n await pc.setLocalDescription(await pc.createOffer());\\n await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});\\n $('rtcStatus').textContent='Đang trao đổi tín hiệu với Mac...';\\n const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer);\\n $('rtcStatus').textContent='Đang chờ khung hình đầu tiên…';\\n let frame=false;\\n for(let i=0;i<40;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');const v=$('rtcVideo');if(v.videoWidth>0&&v.readyState>=2){frame=true;break}if(['failed','closed'].includes(pc.connectionState))throw Error('ICE / kết nối video thất bại');await sleep544(500)}\\n if(!frame)throw Error('Không nhận được khung hình sau 20 giây');\\n $('rtcStatus').textContent='Đang nhận video · '+$('rtcVideo').videoWidth+'×'+$('rtcVideo').videoHeight;\\n }catch(e){if(attempt===rtcAttempt544){if(pc543)pc543.close();pc543=null;$('rtcStatus').textContent='WebRTC: '+e.message+' · chuyển sang HTTPS';startHTTPS547()}}finally{if(attempt===rtcAttempt544)b.disabled=false}});\\n$('rtcStop544').addEventListener('click',async()=>{++rtcAttempt544;stopHTTPS547();$('httpsConnect547').disabled=false;if(pc543)pc543.close();pc543=null;$('rtcVideo').srcObject=null;$('rtcConnect').disabled=false;try{await request('command',{command:rtcFallback545?'rtcfallbackoff':'stoff'});rtcFallback545=false;$('rtcStatus').textContent='Đã yêu cầu dừng'}catch(e){$('rtcStatus').textContent=e.message}});\\nwindow.addEventListener('pagehide',()=>{stopHTTPS547();if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"","CONTROL_PAGE539=\"<!doctype html><html lang=\\\"vi\\\"><head><meta charset=\\\"utf-8\\\"><meta name=\\\"viewport\\\" content=\\\"width=device-width,initial-scale=1,viewport-fit=cover\\\"><script src=\\\"https://telegram.org/js/telegram-web-app.js\\\"></script><title>ASO Control Center</title><style>\\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\\\"online\\\">Đang kết nối</span></header>\\n<section id=\\\"home\\\" class=\\\"on\\\"><div class=\\\"card\\\"><small>BENCHMARK</small><div class=\\\"big\\\" id=\\\"percent\\\">—</div><div class=\\\"track\\\"><div id=\\\"bar\\\"></div></div><p id=\\\"status\\\">Đang kết nối Mac...</p><small id=\\\"chat\\\"></small></div><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"run\\\">▶ Chạy ASO</button><button class=\\\"danger\\\" data-c=\\\"stop\\\">■ Dừng ASO</button><button data-tab=\\\"live\\\">📺 RTMP / Live</button><button data-c=\\\"s\\\">📸 Chụp màn hình</button><button data-tab=\\\"chatpage\\\">💬 ChatGPT</button><button data-c=\\\"rs\\\">↻ Restart</button></div></section>\\n<section id=\\\"live\\\"><div class=\\\"card\\\"><h2>📺 RTMP LIVE</h2><p id=\\\"rtmp\\\">—</p><div class=\\\"grid\\\"><button class=\\\"primary\\\" data-c=\\\"rtmpopen\\\">▶ Bật RTMP</button><button class=\\\"danger\\\" data-c=\\\"rtmpoff\\\">■ Tắt</button></div><p class=\\\"muted\\\">Thời lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp1\\\">1 phút</button><button data-c=\\\"rtmp5\\\">5 phút</button><button data-c=\\\"rtmp10\\\">10 phút</button><button data-c=\\\"rtmp30\\\">30 phút</button><button data-c=\\\"rtmp60\\\">60 phút</button><button data-c=\\\"rtmp120\\\">120 phút</button></div><p class=\\\"muted\\\">Chất lượng</p><div class=\\\"grid three\\\"><button data-c=\\\"rtmp480\\\">480p</button><button data-c=\\\"rtmp720\\\">720p</button><button data-c=\\\"rtmp1080\\\">1080p</button><button data-c=\\\"rtmpfps15\\\">15 FPS</button><button data-c=\\\"rtmpfps30\\\">30 FPS</button><button data-c=\\\"rtmpfps60\\\">60 FPS</button><button data-c=\\\"rtmpsw\\\">CPU</button><button data-c=\\\"rtmphw\\\">GPU</button><button data-c=\\\"rtmpauto\\\">Auto</button></div></div><div class=\\\"card\\\"><h2>Live View · trực tiếp</h2><img id=\\\"liveFrame\\\" alt=\\\"Màn hình Mac\\\" style=\\\"width:100%;display:none;border-radius:12px;background:#000\\\"/><small id=\\\"frameStatus\\\">Chưa có hình</small><p id=\\\"photo\\\">—</p><div class=\\\"grid three\\\"><button data-c=\\\"centerlive1\\\">1 giây</button><button data-c=\\\"centerlive2\\\">2 giây</button><button data-c=\\\"centerlive5\\\">5 giây</button></div><button class=\\\"wide\\\" data-c=\\\"liveoff\\\">Dừng Live ảnh</button></div><div class=\\\"card\\\"><h2>Video trực tiếp · Live View</h2><img id=\\\"httpsFrame547\\\" alt=\\\"Màn hình Mac\\\" style=\\\"display:none;width:100%;background:#000;border-radius:12px\\\"/><button class=\\\"primary wide\\\" id=\\\"httpsConnect547\\\" type=\\\"button\\\">▶ Xem trực tiếp qua HTTPS</button><small id=\\\"httpsStatus547\\\">Không cần WebRTC / TURN</small><video id=\\\"rtcVideo\\\" playsinline autoplay muted controls style=\\\"width:100%;background:#000;border-radius:12px\\\"></video><p id=\\\"webrtc\\\">—</p><button class=\\\"primary wide\\\" id=\\\"rtcConnect\\\" type=\\\"button\\\">Thử WebRTC (P2P)</button><small id=\\\"rtcStatus\\\"></small><div class=\\\"grid\\\"><button id=\\\"rtcStop544\\\" type=\\\"button\\\">Dừng video</button></div></div></section>\\n<section id=\\\"chatpage\\\"><div class=\\\"card\\\"><h2>ChatGPT và nhật ký</h2><p id=\\\"chat2\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"chat\\\">Xem ChatGPT</button><button data-c=\\\"log\\\">Xem nhật ký</button><button data-c=\\\"sendlog\\\">Gửi log</button><button data-c=\\\"status\\\">Trạng thái</button></div><p class=\\\"foot\\\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\\\"card\\\"><h2>Phản hồi ChatGPT</h2><small id=\\\"replyState\\\">Chưa có dữ liệu</small><div class=\\\"feedback rich\\\" id=\\\"latestReply\\\">Chưa có phản hồi.</div><form id=\\\"chatForm\\\"><div class=\\\"composer\\\"><textarea id=\\\"chatInput\\\" maxlength=\\\"12000\\\" placeholder=\\\"Nhắn ChatGPT trên Mac...\\\" aria-label=\\\"Tin nhắn ChatGPT\\\" required></textarea><button class=\\\"primary\\\" id=\\\"chatSend\\\" type=\\\"submit\\\">Gửi ↑</button></div><small id=\\\"chatReceipt\\\" class=\\\"foot\\\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\\\"card\\\"><h2>Ảnh và video màn hình</h2><button class=\\\"wide\\\" data-c=\\\"s\\\">Chụp ảnh</button><img id=\\\"captureImage\\\" alt=\\\"Ảnh chụp Mac\\\" style=\\\"display:none;width:100%;border-radius:12px;margin-top:12px\\\"/><video id=\\\"captureVideo\\\" controls playsinline style=\\\"display:none;width:100%;margin-top:12px\\\"></video><small id=\\\"captureStatus\\\"></small><div class=\\\"grid three\\\"><button data-c=\\\"r5\\\">5s</button><button data-c=\\\"r15\\\">15s</button><button data-c=\\\"r30\\\">30s</button></div></div></section>\\n<section id=\\\"update\\\"><div class=\\\"card\\\"><h2>Phiên bản</h2><p id=\\\"version\\\">—</p><button class=\\\"primary wide\\\" data-c=\\\"update\\\">Cập nhật riêng module</button><button class=\\\"wide\\\" data-c=\\\"version\\\">Kiểm tra phiên bản</button><button class=\\\"wide\\\" data-c=\\\"rollback\\\">Quay lại bản trước</button><p class=\\\"foot\\\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\\n<section id=\\\"settings\\\"><div class=\\\"card\\\"><h2>Cài đặt ASO</h2><p id=\\\"settingsText\\\">—</p><div class=\\\"grid\\\"><button data-c=\\\"loginon\\\">Tự mở: bật</button><button data-c=\\\"loginoff\\\">Tự mở: tắt</button><button data-c=\\\"hiddenon\\\">Mở ẩn: bật</button><button data-c=\\\"hiddenoff\\\">Mở ẩn: tắt</button><button data-c=\\\"benchsendon\\\">Gửi khi đo: bật</button><button data-c=\\\"benchsendoff\\\">Gửi khi đo: tắt</button><button data-c=\\\"quiet\\\">Im tiến độ</button><button data-c=\\\"unquiet\\\">Bật tiến độ</button></div><button class=\\\"wide danger\\\" data-c=\\\"controloff\\\">Đóng phiên Control Center</button></div></section>\\n<div class=\\\"card feedback-card\\\"><h2>🔔 Phản hồi ASO</h2><small id=\\\"lastCommand\\\">Chưa gửi lệnh trong phiên này.</small><div id=\\\"eventList\\\" class=\\\"event-list\\\"><p class=\\\"muted\\\">Chưa có phản hồi.</p></div></div><nav><button class=\\\"sel\\\" data-tab=\\\"home\\\"><span>⌂</span>Trang chủ</button><button data-tab=\\\"live\\\"><span>◉</span>Live</button><button data-tab=\\\"chatpage\\\"><span>▤</span>Chat</button><button data-tab=\\\"update\\\"><span>⇩</span>Update</button><button data-tab=\\\"settings\\\"><span>⚙</span>Cài đặt</button></nav><div id=\\\"notice\\\"></div>\\n<script>\\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok){let detail='';try{detail=(await r.json()).error||''}catch(e){}throw Error(detail|| (r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn (HTTP '+r.status+')'))}return r.json()}\\nlet feedKey='',replyKey='';\\nfunction inlineRich(node,text){\\n  const pattern=/(\\\\*\\\\*[^*\\\\n]+\\\\*\\\\*|\\\\x60[^\\\\x60\\\\n]+\\\\x60|\\\\[[^\\\\]\\\\n]+\\\\]\\\\(https?:\\\\/\\\\/[^\\\\s)]+\\\\))/g;\\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\\n}\\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\\\n');let i=0;const fence='\\\\x60\\\\x60\\\\x60';const cells=s=>s.trim().replace(/^\\\\||\\\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\\\s*\\\\|?\\\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\\\s*[-*]\\\\s+/,'• '))}node.append(p)}}\\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\\nlet mediaKeys={},mediaURLs={},pc543=null;\\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\\nasync function liveFrame543(){try{if(init&&!httpsAbort547&&$('httpsConnect547').disabled===false&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\\nconst sleep544=ms=>new Promise(r=>setTimeout(r,ms));\\nlet rtcAttempt544=0,rtcFallback545=false,httpsRun547=0,httpsAbort547=null,httpsURL547=null;\\nfunction stopHTTPS547(){++httpsRun547;if(httpsAbort547)httpsAbort547.abort();httpsAbort547=null;const img=$('httpsFrame547');img.style.display='none';img.removeAttribute('src');delete img.dataset.ready;if(httpsURL547)URL.revokeObjectURL(httpsURL547);httpsURL547=null}\\nasync function startHTTPS547(){\\n stopHTTPS547();const attempt=httpsRun547;const b=$('httpsConnect547');b.disabled=true;\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;$('rtcVideo').style.display='none';\\n const status=$('httpsStatus547');status.textContent='Đang chuẩn bị luồng HTTPS…';\\n try{\\n   await request('command',{command:'centerhttps'});\\n   let seq='',frames=0,windowAt=performance.now(),lastFrame=performance.now(),began=lastFrame;\\n   while(attempt===httpsRun547){\\n     if(!document.getElementById('live').classList.contains('on')){await sleep544(500);lastFrame=performance.now();continue}\\n     const controller=new AbortController();httpsAbort547=controller;const timer=setTimeout(()=>controller.abort(),18000);\\n     try{\\n       const res=await fetch('./state',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({frame_only:true,seq}),signal:controller.signal,cache:'no-store'});\\n       if(attempt!==httpsRun547)return;\\n       if(res.status===403||res.status===410){status.textContent='Phiên hết hạn';break}\\n       if(!res.ok)throw Error('HTTP '+res.status);\\n       const data=await res.json();\\n       if(attempt!==httpsRun547)return;\\n       if(data.jpeg&&data.seq&&data.seq!==seq){\\n         const img=$('httpsFrame547'),url='data:image/jpeg;base64,'+data.jpeg;\\n         const loaded=await new Promise(resolve=>{const test=new Image();const t=setTimeout(()=>resolve(false),4000);test.onload=()=>{clearTimeout(t);resolve(true)};test.onerror=()=>{clearTimeout(t);resolve(false)};test.src=url});\\n         if(attempt!==httpsRun547)return;\\n         if(!loaded){status.textContent='Đã nhận dữ liệu nhưng iPhone không giải mã được JPEG';continue}\\n         img.src=url;img.style.display='block';seq=data.seq;lastFrame=performance.now();frames++;\\n         const elapsed=lastFrame-windowAt;\\n         if(elapsed>=1000){status.textContent='HTTPS · '+Math.round(frames*1000/elapsed)+' FPS · '+Math.round(data.bytes/1024)+' KB/ảnh';frames=0;windowAt=lastFrame}\\n         else if(!img.dataset.ready){img.dataset.ready='1';status.textContent='Đã nhận hình trực tiếp'}\\n       }else if(!data.unchanged){status.textContent='HTTPS: '+(data.detail||'Chưa có khung hình')}\\n     }catch(e){if(attempt!==httpsRun547)return;status.textContent='HTTPS: '+(e.name==='AbortError'?'Tải ảnh quá 18 giây':e.message)}\\n     finally{clearTimeout(timer);if(httpsAbort547===controller)httpsAbort547=null}\\n     if(performance.now()-lastFrame>15000){let d;try{d=await request('state')}catch(e){}status.textContent=d?.rtc_detail||'Chưa nhận được khung hình từ Mac';if(d?.rtc_phase==='error'||performance.now()-began>120000&&performance.now()-lastFrame>30000)break}\\n     await sleep544(250)\\n   }\\n }catch(e){if(attempt===httpsRun547)status.textContent='HTTPS: '+e.message}\\n finally{if(attempt===httpsRun547)b.disabled=false}\\n}\\n$('httpsConnect547').addEventListener('click',()=>{++rtcAttempt544;$('rtcConnect').disabled=false;startHTTPS547()});\\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect'),attempt=++rtcAttempt544;b.disabled=true;rtcFallback545=false;stopHTTPS547();$('httpsConnect547').disabled=false;$('rtcVideo').style.display='block';try{\\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;\\n $('rtcStatus').textContent='Đang yêu cầu Mac chuyển sang WebRTC...';\\n await request('command',{command:'centerrtc'});\\n let ready=false;\\n for(let i=0;i<90;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');await sleep544(1500);let d;try{d=await request('state')}catch(e){continue} $('rtcStatus').textContent=d.rtc_detail||'Đang chuẩn bị WebRTC...';if(d.rtc_ready){ready=true;break}if(i>3&&d.rtc_phase==='error')throw Error(d.rtc_detail||'Mac không mở được WebRTC')}\\n if(!ready)throw Error('Mac chưa sẵn sàng sau 135 giây');\\n const pc=pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});pc.addTransceiver('video',{direction:'recvonly'});\\n pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};\\n pc.onconnectionstatechange=()=>{if(pc!==pc543)return;$('rtcStatus').textContent='WebRTC: '+pc.connectionState+(pc.connectionState==='failed'?' · ICE thất bại; thử Wi-Fi khác hoặc Live ảnh.':'')};\\n await pc.setLocalDescription(await pc.createOffer());\\n await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});\\n $('rtcStatus').textContent='Đang trao đổi tín hiệu với Mac...';\\n const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer);\\n $('rtcStatus').textContent='Đang chờ khung hình đầu tiên…';\\n let frame=false;\\n for(let i=0;i<40;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');const v=$('rtcVideo');if(v.videoWidth>0&&v.readyState>=2){frame=true;break}if(['failed','closed'].includes(pc.connectionState))throw Error('ICE / kết nối video thất bại');await sleep544(500)}\\n if(!frame)throw Error('Không nhận được khung hình sau 20 giây');\\n $('rtcStatus').textContent='Đang nhận video · '+$('rtcVideo').videoWidth+'×'+$('rtcVideo').videoHeight;\\n }catch(e){if(attempt===rtcAttempt544){if(pc543)pc543.close();pc543=null;$('rtcStatus').textContent='WebRTC: '+e.message+' · chuyển sang HTTPS';startHTTPS547()}}finally{if(attempt===rtcAttempt544)b.disabled=false}});\\n$('rtcStop544').addEventListener('click',async()=>{++rtcAttempt544;stopHTTPS547();$('httpsConnect547').disabled=false;if(pc543)pc543.close();pc543=null;$('rtcVideo').srcObject=null;$('rtcConnect').disabled=false;try{await request('command',{command:rtcFallback545?'rtcfallbackoff':'stoff'});rtcFallback545=false;$('rtcStatus').textContent='Đã yêu cầu dừng'}catch(e){$('rtcStatus').textContent=e.message}});\\nwindow.addEventListener('pagehide',()=>{stopHTTPS547();if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\\n</script></body></html>\"")
    w=once(w,"def selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544();control_rtc_retry_selftest545();control_tunnel_selftest546();control_https_selftest547()","def control_frame_selftest548():\n    import base64\n    from urllib.parse import urlencode\n    from unittest.mock import Mock,patch\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);folder=root/'control-test';folder.mkdir();live=root/'live-test';live.mkdir()\n        token='123456:'+'x'*30\n        write(root/'config.json',{'token':token})\n        write(root/'owner.json',{'owner':8,'token_id':hashlib.sha256(token.encode()).hexdigest()})\n        write(folder/'https547.json',{'folder':live.name})\n        # Synthetic framed bytes for transport/authorization regression; not a codec test.\n        jpeg=b'\\xff\\xd8'+b'x'*8192+b'\\xff\\xd9'\n        (live/'latest547.jpg').write_bytes(jpeg)\n        d=control_frame548(root,folder,'')\n        assert base64.b64decode(d['jpeg'])==jpeg and d['bytes']==len(jpeg)\n        assert control_frame548(root,folder,d['seq'])['unchanged']\n        write(folder/'https547.json',{'folder':'../escape'})\n        assert 'jpeg' not in control_frame548(root,folder,'')\n        write(folder/'https547.json',{'folder':live.name})\n        done=threading.Event();port_ready=threading.Event();ports=[];proc=Mock()\n        proc.poll.side_effect=lambda:0 if done.is_set() else None\n        def args(binary,port,protocol):\n            ports.append(port);port_ready.set();return ['fake-tunnel']\n        with patch.object(signal,'signal'),patch(__name__+'.tunnel_plan492',return_value=[('cloudflare','auto')]),patch(__name__+'.tunnel_cooldown491',return_value=0),patch(__name__+'.ngrok_binary492',return_value=None),patch(__name__+'.binary486',return_value='fake'),patch(__name__+'.tunnel_args490',side_effect=args),patch.object(subprocess,'Popen',return_value=proc),patch(__name__+'.tunnel_discover492',return_value='https://test.trycloudflare.com'),patch(__name__+'.tunnel_probe490',return_value=True):\n            worker=threading.Thread(target=control_worker539,args=(folder,8),daemon=True);worker.start()\n            try:\n                assert port_ready.wait(5)\n                deadline=time.monotonic()+5\n                while not read(folder/'state.json',{}).get('url') and time.monotonic()<deadline:time.sleep(.02)\n                nonce=read(folder/'state.json',{})['url'].split('/')[-2]\n                opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))\n                def signed(uid):\n                    fields={'auth_date':str(int(time.time())),'user':json.dumps({'id':uid})}\n                    key=hmac.new(b'WebAppData',token.encode(),hashlib.sha256).digest()\n                    fields['hash']=hmac.new(key,'\\n'.join(k+'='+v for k,v in sorted(fields.items())).encode(),hashlib.sha256).hexdigest()\n                    return urlencode(fields)\n                def request(uid,seq=''):\n                    req=urllib.request.Request('http://127.0.0.1:'+str(ports[0])+'/'+nonce+'/state',data=json.dumps({'frame_only':True,'seq':seq}).encode(),headers={'Content-Type':'application/json','X-Telegram-Init-Data':signed(uid)})\n                    with opener.open(req,timeout=4) as res:return json.loads(res.read())\n                result=request(8)\n                assert base64.b64decode(result['jpeg'])==jpeg\n                assert request(8,result['seq'])['unchanged']\n                try:request(9);raise AssertionError('unauthorized frame')\n                except urllib.error.HTTPError as e:assert e.code==403\n            finally:done.set();worker.join(8)\n            assert not worker.is_alive()\n    print('ALLSELF_CONTROL_FRAME_HTTP_548_SELFTEST_OK')\n\ndef selftest():\n    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544();control_rtc_retry_selftest545();control_tunnel_selftest546();control_https_selftest547();control_frame_selftest548()")
    return once(w,'MODULE_VERSION508="1.0.34"','MODULE_VERSION508="1.0.35"')
edit('telegram_bot.py',telegram548)

# All Self 5.31: reconnect handoff; supervisor-only change, keep child module version.
def telegram_supervisor549(w):
    w=once(w,"def module_supervise508(root,session):\n    import fcntl\n    lock=root/'bot-supervisor519.lock'\n    fd=os.open(lock,os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)\n    with os.fdopen(fd,'a') as lease:\n        try:fcntl.flock(lease,fcntl.LOCK_EX|fcntl.LOCK_NB)\n        except BlockingIOError:\n            write(session/'state.json',{'status':'Telegram: một bot All Self khác đang hoạt động.','epoch':time.time()})\n            return 1\n        return module_supervise_locked519(root,session)\n\n","def module_orphan_candidates549(root,session,rows):\n    # Only exact ASO processes already verified by legacy_bot_scan520.\n    # A live application-owned bot is never stopped, even when lock is busy.\n    result={}\n    marker=' run '+str(root)+' '\n    for pid,row in rows.items():\n        if row[1]!=1:continue\n        old=pathlib.Path(row[3].rsplit(marker,1)[-1])\n        if old==session or old.parent!=root:continue\n        try:\n            if old.is_symlink():continue\n            if old.exists():\n                snap=read(old/'snapshot.json',{})\n                epoch=snap.get('epoch') if isinstance(snap,dict) else None\n                if type(epoch) not in (int,float) or not time.time()-epoch>30:continue\n            result[pid]=row\n        except OSError:continue\n    return result\n\ndef module_reap_orphans549(root,session,signalled):\n    known=legacy_bot_scan520(root)\n    rows=module_orphan_candidates549(root,session,known)\n    for pid,row in rows.items():\n        identity=(pid,row[2],row[3])\n        if identity in signalled:continue\n        current=module_orphan_candidates549(root,session,legacy_bot_scan520(root)).get(pid)\n        if current!=row:continue\n        with contextlib.suppress(ProcessLookupError):os.kill(pid,signal.SIGTERM)\n        signalled.add(identity)\n    # Even a live or unverified old bot must block a second poller.\n    return bool(known)\n\ndef module_supervise508(root,session):\n    parent=os.getppid()\n    lock=root/'bot-supervisor519.lock'\n    fd=os.open(lock,os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)\n    with os.fdopen(fd,'a') as lease:\n        deadline=time.monotonic()+12\n        signalled=set();acquired=False;reported=False\n        while parent>1 and os.getppid()==parent:\n            if not acquired:\n                try:fcntl.flock(lease,fcntl.LOCK_EX|fcntl.LOCK_NB);acquired=True\n                except BlockingIOError:pass\n            try:orphans=module_reap_orphans549(root,session,signalled)\n            except (OSError,ValueError,subprocess.SubprocessError):\n                write(session/'state.json',{'status':'Telegram: chưa xác minh được tiến trình bot cũ.','epoch':time.time()});return 1\n            if acquired and not orphans:return module_supervise_locked519(root,session,parent)\n            if time.monotonic()>=deadline:break\n            if not reported:\n                write(session/'state.json',{'status':'Telegram: đang chờ bot cũ đóng kết nối…','epoch':time.time()});reported=True\n            time.sleep(.5)\n        if parent>1 and os.getppid()==parent:\n            write(session/'state.json',{'status':'Telegram: bot khác vẫn giữ kết nối; không mở bot trùng.','epoch':time.time()})\n        return 1\n\n")
    w=once(w,"def module_supervise_locked519(root,session):","def module_supervise_locked519(root,session,parent):")
    w=once(w,"    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)\n    while not stopped:\n        selected=module_selection508(store)","    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)\n    while not stopped and os.getppid()==parent:\n        selected=module_selection508(store)")
    w=once(w,"        while not stopped and child.poll() is None:time.sleep(.2)\n        if stopped:","        while not stopped and os.getppid()==parent and child.poll() is None:time.sleep(.2)\n        if stopped or os.getppid()!=parent:")
    w=once(w,"def module_supervise_locked519(root,session,parent):","def supervisor_selftest549():\n    from unittest.mock import patch,Mock\n    with tempfile.TemporaryDirectory() as td:\n        root=pathlib.Path(td);session=root/'session-new';session.mkdir()\n        old=root/'session-old';old.mkdir()\n        row=(123,1,'start','python run '+str(root)+' '+str(old))\n        live=(124,42,'start','python run '+str(root)+' '+str(old))\n        write(old/'snapshot.json',{'epoch':time.time()-60})\n        assert module_orphan_candidates549(root,session,{123:row,124:live})=={123:row}\n        write(old/'snapshot.json',{'epoch':time.time()})\n        assert not module_orphan_candidates549(root,session,{123:row})\n        write(old/'snapshot.json',{'epoch':time.time()-60})\n        with patch(__name__+'.legacy_bot_scan520',side_effect=[{123:row},{123:(123,1,'changed',row[3])}]),patch.object(os,'kill') as kill:\n            assert module_reap_orphans549(root,session,set());kill.assert_not_called()\n        with patch(__name__+'.legacy_bot_scan520',return_value={123:row}),patch.object(os,'kill') as kill:\n            seen=set();assert module_reap_orphans549(root,session,seen);assert module_reap_orphans549(root,session,seen)\n            kill.assert_called_once_with(123,signal.SIGTERM)\n        with patch(__name__+'.legacy_bot_scan520',return_value={124:live}),patch.object(os,'kill') as kill:\n            assert module_reap_orphans549(root,session,set());kill.assert_not_called()\n        with patch(__name__+'.legacy_bot_scan520',return_value={}),patch(__name__+'.module_supervise_locked519',return_value=17):\n            assert module_supervise508(root,session)==17\n    print('ALLSELF_TELEGRAM_SUPERVISOR_549_SELFTEST_OK')\n\ndef module_supervise_locked519(root,session,parent):")
    w=once(w,"        selftest();legacy_cleanup_selftest520()","        selftest();legacy_cleanup_selftest520();supervisor_selftest549()")
    return w
edit('telegram_bot.py',telegram_supervisor549)

# 5.37: remove ASO's private local AI diagnostic and its packaged runtime client.
# Preserve ChatGPT report transport, OMP, Telegram, and the immutable legacy base.
def remove_local_ai550(w):
    w=once(w,'am.addItem(withTitle:"AI Local · Chẩn đoán",action:#selector(localAI),keyEquivalent:"").target=self;','')
    w=once(w,'    @objc func localAI(){runAux("local_ai.py",args:["diagnose"],input:String(output.string.suffix(5000)),seconds:160)}\n','')
    if 'local_ai.py' in w or 'localAI' in w or 'AI Local' in w:
        raise SystemExit('Còn tham chiếu AI Local trong app.')
    return w
edit('main.swift',remove_local_ai550)
if 'local_ai.py' not in entries:raise SystemExit('Thiếu mục AI Local trong nguồn cũ.')
del entries['local_ai.py']
for name,(info,data) in entries.items():
    if name.endswith(('.swift','.py','.command')) and (b'local_ai.py' in data or b'OLLAMA_MODELS' in data or b'qwen3.5:0.8b' in data or b'qwen3-vl:2b' in data):
        raise SystemExit('Còn thành phần AI Local: '+name)
# Remove both installer compilation and resource-copy references, plus archive roster.
s=once(s,"'runner.command','local_ai.py','resend.py'","'runner.command','resend.py'")
ai_resource='"$STAGE/local_ai.py" '
if s.count(ai_resource)!=2:raise SystemExit('Danh sách đóng gói AI Local không khớp.')
s=s.replace(ai_resource,'')
if 'local_ai.py' in s:raise SystemExit('Bộ cài vẫn tham chiếu AI Local.')


# 5.37: generic ChatGPT projects, active-tab-only mirror, no passive tab takeover.
def follow_visible551(w):
    w=once(w,'def active_chat_tab(snap):',r'''def visible_home551(url):
    u=urlsplit(url)
    return manual_home(url) or (u.scheme=='https' and u.netloc=='chatgpt.com' and bool(re.fullmatch(r'/g/[A-Za-z0-9_-]+(?:/project)?',u.path.rstrip('/'))))

def visible_route551(url):
    u=urlsplit(url)
    return u.scheme=='https' and u.netloc=='chatgpt.com' and bool(re.fullmatch(r'/(?:g/[A-Za-z0-9_-]+/)?c/[A-Za-z0-9_-]+',u.path.rstrip('/')))

def visible_chat_tab551():
    # One fresh atomic selection, with no fallback to an old send journal.
    try:rows=parse_snapshot(apple(ACTIVE_463,timeout=4))
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError,AttributeError):return None
    if len(rows)!=1:return None
    t=rows[0]
    return t if visible_home551(t[2]) or visible_route551(t[2]) else None

def active_chat_tab(snap):''')
    w=once(w,"    targets=visibility_targets(snapshot,pins)\n    if not targets:\n        active=active_chat_tab(snapshot)\n        if active:targets=[active]","    # Passive hide is restricted to app-owned windows, never an adopted user tab.\n    targets=visibility_targets(snapshot,[p for p in pins if isinstance(p,dict) and not p.get('external_tab')])")
    w=once(w,"            try:idle_single_manual()\n            except (RuntimeError,ValueError,OSError,sp.TimeoutExpired) as e:log('SINGLE_TAB guard: '+str(e)[:150])\n","            # Never prune user tabs during passive mirror polling.\n")
    w=once(w,"    print('ALLSELF_ROUTE_467_SELFTEST_OK')",'''    # Fresh active selection must win over the old tab-list and saved journal.
    routes=[
        'https://chatgpt.com/c/regular-chat',
        'https://chatgpt.com/g/g-p-other-project/c/old-chat',
        'https://chatgpt.com/g/g-custom-gpt/c/new-chat',
        'https://chatgpt.com/g/g-p-other-project/project',
        'https://chatgpt.com/',
    ]
    for route in routes:
        current=('9','8',route)
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'apple',return_value='\\t'.join(current)),patch.object(me,'snapshot_retry',side_effect=AssertionError('stale tab list')):
            assert manual_target(visible_only=True)==current
    assert visible_route551(routes[1]) and manual_route_key(routes[1]) is None
    assert not explicit_omp_chat(routes[1])
    for route in ('https://example.com/c/regular-chat','https://chatgpt.com.evil.test/c/regular-chat','https://chatgpt.com/settings'):
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'apple',return_value='\\t'.join(('9','8',route))),patch.object(me,'snapshot_retry',side_effect=AssertionError('stale tab list')):
            assert manual_target(visible_only=True) is None
    print('ALLSELF_VISIBLE_551_SELFTEST_OK')
    print('ALLSELF_ROUTE_467_SELFTEST_OK')''')
    return w
edit('web.py',follow_visible551)


# Read-only projection for foreign projects; leave send/rotation ownership unchanged.
def mirror_scope552(w):
    w=once(w,"and web.manual_home(t[2])):\n        data={'state':'composer','route':t[2],'confirmed_turns':0}","and web.visible_home551(t[2])):\n        data={'state':'composer','route':t[2],'confirmed_turns':0,'read_only':not web.manual_home(t[2])}")
    w=once(w,"    # Snapshot never alters Chrome window visibility or ordering.\n    return data",'''    if manual and not test and not resend:
        data['read_only']=not bool(web.manual_route_key(t[2]))
        if data['read_only']:data['confirmed_turns']=0
    # Snapshot never alters Chrome window visibility or ordering.
    return data''')
    w=once(w,"    print('ALLSELF_MIRROR_ROUTE_467_SELFTEST_OK')",'''    foreign=('1','2','https://chatgpt.com/g/g-p-other/c/old-chat')
    with patch.object(web,'manual_target',return_value=foreign),patch.object(web,'js',return_value=new),patch.object(web,'manual_display_count',return_value=7):
        d=snapshot(manual=True)
        assert d['state']=='chat' and d['route']==foreign[2] and d['text']=='New chat'
        assert d['read_only'] and d['confirmed_turns']==0
    home=('1','2','https://chatgpt.com/g/g-p-other/project')
    with patch.object(web,'manual_target',return_value=home),patch.object(web,'js') as read:
        d=snapshot(manual=True)
        assert d['state']=='composer' and d['read_only'];read.assert_not_called()
    print('ALLSELF_MIRROR_SCOPE_552_SELFTEST_OK')
    print('ALLSELF_MIRROR_ROUTE_467_SELFTEST_OK')''')
    return w
edit('mirror.py',mirror_scope552)

def swift_scope552(w):
    w=once(w,'    var lastMirrorDiagnostic=""','    var lastMirrorDiagnostic=""\n    var mirrorReadOnly552=false')
    w=once(w,'            let observedRoute=data["route"] as? String ?? ""','''            let observedRoute=data["route"] as? String ?? ""
            if state == "chat" || state == "composer" {self.mirrorReadOnly552=data["read_only"] as? Bool ?? false}''')
    w=once(w,'    @objc func sendManual(){\n        guard chatTransportAvailable526','''    @objc func sendManual(){
        guard !mirrorReadOnly552 else{chatStatus.stringValue="Chat ngoài OMP: chỉ đồng bộ · mở chat OMP hoặc chat thường để gửi";return}
        guard chatTransportAvailable526''')
    w=once(w,'                self.setChat(text,route:route,html:data["html"] as? String ?? "")','''                self.setChat(text,route:route,html:data["html"] as? String ?? "")
                if self.mirrorReadOnly552 {self.chatStatus.stringValue += " · Chỉ đồng bộ"}''')
    return w
edit('main.swift',swift_scope552)


# 5.37: track the selected Chrome window before minimization changes its order.
def stable_visible553(w):
    a=w.index('def visible_chat_tab551():')
    b=w.index('def active_chat_tab(snap):',a)
    w=w[:a]+r'''VISIBLE_WINDOWS553="""use framework "AppKit"
use scripting additions
set sep to ASCII character 9
set lf to ASCII character 10
set frontFlag to "0"
try
 set frontBundle to (current application's NSWorkspace's sharedWorkspace()'s frontmostApplication()'s bundleIdentifier()) as text
 if frontBundle is "com.google.Chrome" then set frontFlag to "1"
end try
set out to frontFlag & lf
tell application "Google Chrome"
 repeat with wi from 1 to count of windows
  try
   set w to window wi
   set t to active tab of w
   set mini to "0"
   if minimized of w then set mini to "1"
   set out to out & (id of w as text) & sep & (id of t as text) & sep & (URL of t as text) & sep & mini & lf
  end try
 end repeat
end tell
return out"""

def parse_visible553(raw):
    lines=raw.splitlines()
    if not lines or lines[0] not in ('0','1'):return False,[]
    rows=[]
    for line in lines[1:]:
        p=line.split('\t')
        if len(p)==4 and p[3] in ('0','1') and p[0].lstrip('-').isdigit() and p[1].isdigit():
            rows.append((tuple(p[:3]),p[3]=='1'))
    return lines[0]=='1',rows

def choose_visible553(front,rows,previous):
    # Chrome can reorder windows when minimized. Do not mistake a newly
    # exposed background window for a user selecting another conversation.
    valid=lambda t:visible_home551(t[2]) or visible_route551(t[2])
    visible=[t for t,mini in rows if not mini]
    cached=next(((t,mini) for t,mini in rows if list(t[:2])==previous.get('ids') and valid(t)),None)
    background=previous.get('background',[])
    if visible:
        t=visible[0]
        if not front and cached and cached[1] and list(t) in background:
            return cached[0],previous
        if not valid(t):return None,previous
        return t,dict(ids=list(t[:2]),background=[list(x) for x in visible[1:]])
    if cached:return cached[0],previous
    # On first launch there is no prior user selection. Use the frontmost
    # Chrome window only if its active tab is a ChatGPT conversation.
    if rows and valid(rows[0][0]):
        t=rows[0][0]
        return t,dict(ids=list(t[:2]),background=[])
    return None,previous

def visible_chat_tab551():
    try:
        ROOT.mkdir(parents=True,exist_ok=True)
        # The hide helper and mirror share the same selection transaction.
        with open(ROOT/'mirror-selection-553.lock','a') as lock:
            fcntl.flock(lock,fcntl.LOCK_EX)
            front,rows=parse_visible553(apple(VISIBLE_WINDOWS553,timeout=4))
            path=ROOT/'mirror-selection-553.json'
            previous=load(path,{})
            if not isinstance(previous,dict):previous={}
            t,next_selection=choose_visible553(front,rows,previous)
            if t and next_selection!=previous:save(path,next_selection)
            return t
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError,AttributeError):return None

'''+w[b:]
    w=once(w,"    targets=visibility_targets(snapshot,[p for p in pins if isinstance(p,dict) and not p.get('external_tab')])",'''    targets=visibility_targets(snapshot,[p for p in pins if isinstance(p,dict) and not p.get('external_tab')])
    # Preserve auto-hide, but capture the actual active tab first and keep its
    # identity for the mirror after the Chrome window is minimized.
    selected=visible_chat_tab551()
    if selected and selected in snapshot and selected not in targets:targets.append(selected)''')
    w=once(w,"    t=manual_target()\n    if not t:\n        candidates=list(visibility_targets(snapshot_retry(),list(visibility_pins())))","    t=manual_target(visible_only=True) or manual_target()\n    if not t:\n        candidates=list(visibility_targets(snapshot_retry(),list(visibility_pins())))")
    # Existing tests mocked a single tab tuple. Use actual selector wire format.
    w=once(w,"return_value='\\t'.join(current)),patch.object(me,'snapshot_retry',side_effect=AssertionError('stale tab list'))","return_value='1\\n'+'\\t'.join((*current,'0'))),patch.object(me,'snapshot_retry',side_effect=AssertionError('stale tab list'))")
    w=once(w,"return_value='\\t'.join(('9','8',route))),patch.object(me,'snapshot_retry',side_effect=AssertionError('stale tab list'))","return_value='1\\n'+'\\t'.join(('9','8',route,'0'))),patch.object(me,'snapshot_retry',side_effect=AssertionError('stale tab list'))")
    w=once(w,"    print('ALLSELF_VISIBLE_551_SELFTEST_OK')",'''    # Two visible Chrome windows; minimizing the selected one must not
    # transfer the transcript to the other window which moves to index 1.
    a=('11','21','https://chatgpt.com/c/older')
    b=('12','22','https://chatgpt.com/g/g-p-other/c/current')
    c=('12','22','https://chatgpt.com/g/g-p-other/c/changed')
    other=('13','23','https://example.com/')
    chosen,cache=choose_visible553(True,[(b,False),(a,False)],{})
    assert chosen==b
    assert choose_visible553(False,[(a,False),(b,True)],cache)[0]==b
    assert choose_visible553(False,[(a,True),(b,True)],cache)[0]==b
    assert choose_visible553(False,[(a,True),(c,True)],cache)[0]==c
    assert choose_visible553(True,[(a,False),(b,True)],cache)[0]==a
    assert choose_visible553(True,[(other,False),(b,True)],cache)[0] is None
    assert parse_visible553('1\\n'+'\\t'.join((*b,'0'))+'\\n'+'\\t'.join((*a,'1')))==(True,[(b,False),(a,True)])
    print('ALLSELF_MINIMIZED_SELECTION_553_SELFTEST_OK')
    print('ALLSELF_VISIBLE_551_SELFTEST_OK')''')
    return w
edit('web.py',stable_visible553)

# Display-only fallback for a role-less DOM or a minimized window. Do not
# relax the benchmark ACK / delivery evidence parser.
MIRROR_FALLBACK553=r"""
 const fallbackText553=()=>{
   const excluded='nav,aside,header,footer,form,button,textarea,input,select,script,style,iframe,object,embed,svg,[contenteditable=true],[hidden],[inert],[aria-hidden=true],[role=dialog],[role=menu],#prompt-textarea';
   const candidates=[scope(),...document.querySelectorAll('#thread,main,[role="main"]')].filter(Boolean);
   for(const root of [...new Set(candidates)]){
     if(root.closest('nav,aside,[hidden],[inert]'))continue;
     const pieces=[];let count=0,chars=0;
     function walk(n){
       if(++count>12000||chars>120000)return;
       if(n.nodeType===3){const v=(n.nodeValue||'').slice(0,120000-chars);pieces.push(v);chars+=v.length;return}
       if(n.nodeType!==1||(n!==root&&n.matches(excluded)))return;
       // A minimized Chromium window can report inherited visibility:hidden;
       // do not reject the whole thread for that reason. Explicit hidden
       // elements and display:none descendants remain excluded.
       if(n!==root&&getComputedStyle(n).display==='none')return;
       const block=/^(DIV|P|ARTICLE|SECTION|H[1-6]|LI|PRE|BR|TABLE|TR)$/.test(n.tagName);
       if(block)pieces.push('\n');for(const child of n.childNodes)walk(child);if(block)pieces.push('\n');
     }
     walk(root);
     const text=pieces.join('').replace(/\n[ \t]+/g,'\n').replace(/\n{3,}/g,'\n\n').trim();
     const useful=text.split(/\n+/).map(s=>s.trim()).filter(s=>s&&!/^(?:ChatGPT can make mistakes|ChatGPT có thể mắc lỗi|Latest response|Phản hồi mới nhất|ChatGPT said|ChatGPT đã nói|You said|Bạn đã nói)(?:[.:].*)?$/i.test(s));
     if(useful.length)return text.slice(-40000);
   }
   return '';
 };
"""
def mirror_fallback553(w):
    w=once(w," const structured=turns();",MIRROR_FALLBACK553+" const structured=turns();")
    w=once(w," return out('chat',{html:tryRich(),mode,",r''' const rich=tryRich();
 if(manual&&!text.trim()){
   let fallback=fallbackText553();
   if(!fallback&&rich){
     try{const box=new DOMParser().parseFromString(rich,'text/html');fallback=(box.body.textContent||'').trim()}catch(_){}
   }
   if(fallback){text=fallback;mode='plain-fallback'}
 }
 return out('chat',{html:rich,mode,''')
    w=once(w,"    if manual and not data.get('text'):\n",'''    if live_manual and not data.get('text') and isinstance(data.get('html'),str) and data['html'].strip():
        # Existing sanitized rich transcript is valid display content even
        # when role/text extraction failed. Never infer an ACK from HTML.
        from html.parser import HTMLParser
        class RichText553(HTMLParser):
            def __init__(self):super().__init__(convert_charrefs=True);self.parts=[]
            def handle_data(self,value):self.parts.append(value)
        parser=RichText553()
        try:parser.feed(data['html'][:150000]);data['text']='\\n'.join(x.strip() for x in parser.parts if x.strip())[:40000]
        except ValueError:pass
        if data.get('text'):data['mode']='plain-fallback';data['ack']=False
    if manual and not data.get('text'):
''')
    w=once(w,"    print('ALLSELF_MIRROR_SCOPE_552_SELFTEST_OK')",'''    html_only=json.dumps(dict(state='chat',marker='',text='',html='<div>Bạn đã nói:<p>blo</p><p>ChatGPT đã nói: Xin chào</p></div>',diagnostic=dict(roleNodes=0,mainChars=3905)))
    with patch.object(web,'manual_target',return_value=t),patch.object(web,'js',return_value=html_only),patch.object(web,'manual_display_count',return_value=0):
        d=snapshot(manual=True)
        assert d['state']=='chat' and 'blo' in d['text'] and d['mode']=='plain-fallback' and not d['ack']
    print('ALLSELF_MIRROR_FALLBACK_553_SELFTEST_OK')
    print('ALLSELF_MIRROR_SCOPE_552_SELFTEST_OK')''')
    return w
edit('mirror.py',mirror_fallback553)


# 5.37: exercise the complete pre-hide selection + hide transaction.
def visibility_contract554(w):
    old="""        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'tabs',return_value=[good,other]),patch.object(me,'apple',return_value='1') as a:
            assert keep_hidden()==1;a.assert_called_once_with(HIDE_BATCH,*good,timeout=8)"""
    new=r'''        from unittest.mock import call
        # The old test provided a hide count even for the selection query.
        # Supply the actual selection wire format, and verify the exact two
        # calls, their ordering, and the persisted selection before hiding.
        wire='1\n'+'\t'.join((*good,'0'))+'\n'+'\t'.join((*other,'0'))
        def hide_probe(script,*args,**kwargs):
            if script==VISIBLE_WINDOWS553:return wire
            assert script==HIDE_BATCH and args==good
            assert load(ROOT/'mirror-selection-553.json',{})['ids']==list(good[:2])
            return '1'
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'tabs',return_value=[good,other]),patch.object(me,'apple',side_effect=hide_probe) as a:
            assert keep_hidden()==1
            assert a.call_args_list==[call(VISIBLE_WINDOWS553,timeout=4),call(HIDE_BATCH,*good,timeout=8)]
        # A minimized selected window must remain the mirror target even
        # when Chrome moves another background window to index one.
        minimized='0\n'+'\t'.join((*other,'0'))+'\n'+'\t'.join((*good,'1'))
        with patch.object(me,'apple',return_value=minimized) as a:
            assert visible_chat_tab551()==good
            a.assert_called_once_with(VISIBLE_WINDOWS553,timeout=4)
        # Unsupported active pages must not be adopted as hide targets.
        unrelated=('7','8','https://example.com/')
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'tabs',return_value=[unrelated]),patch.object(me,'apple',return_value='1\n'+'\t'.join((*unrelated,'0'))) as a:
            assert keep_hidden()==0
            a.assert_called_once_with(VISIBLE_WINDOWS553,timeout=4)
        print('ALLSELF_VISIBILITY_CONTRACT_554_SELFTEST_OK')'''
    return once(w,old,new)
edit('web.py',visibility_contract554)


# 5.37: share the role-less DOM walker between display and manual receipts.
# The fallback is NOT used as benchmark ACK evidence.
def receipt555(w):
    a=w.index('LABEL_RECEIPT_478_JS=r"""')
    b=w.index('def label_probe478(',a)
    part=w[a:b]
    part=once(part,"const root=scope();if(!root)return '{}';",MIRROR_FALLBACK553+"\nconst root=scope();if(!root)return '{}';")
    part=once(part,"const preferred=[...document.querySelectorAll('#prompt-textarea')].filter(readable);","const preferred=[...document.querySelectorAll('#prompt-textarea')].filter(e=>!e.closest('[hidden],[inert],nav,aside')&&getComputedStyle(e).display!=='none');")
    part=once(part,"walked:userLabels478(plainThread(),prompt,names)","walked:userLabels478(plainThread(),prompt,names),fallback:userLabels478(fallbackText553(),prompt,names)")
    w=w[:a]+part+w[b:]
    w=once(w,"    for source in ('rendered','walked'):\n        x=data.get(source,{})","    for source in ('rendered','walked','fallback'):\n        x=data.get(source,{})")
    w=once(w,"    for source in ('walked','rendered'):\n        if source=='rendered' and data.get('empty') is not True:continue","    for source in ('walked','rendered','fallback'):\n        if source in ('rendered','fallback') and data.get('empty') is not True:continue")
    w=once(w,"    print('ALLSELF_LABEL_RECEIPT_478_SELFTEST_OK')",'''    # A repeated "alo" is not a receipt until the same DOM source has
    # one additional matching user turn and the composer has cleared.
    before=dict(empty=False,fallback=dict(count=2,latest=True,users=3))
    after=dict(empty=True,fallback=dict(count=3,latest=True,users=4))
    with patch.object(me,'label_probe478',return_value=before):
        assert label_baseline478(t,'alo',[])=={'fallback':2}
    base={'fallback':2}
    assert label_delta478(after,base)
    assert not label_delta478(before,base)
    assert not label_delta478(dict(after,empty=False),base)
    assert not label_delta478(dict(after,fallback=dict(count=3,latest=False,users=4)),base)
    assert not label_delta478(after,{})
    rec=dict(wid='1',tid='2',route=t[2],prompt='alo',files=[],label_baseline478=base,submit_requested477=True)
    with patch.object(me,'label_probe478',return_value=after):
        assert label_receipt478(t,rec)
        assert not label_receipt478(('1','2',PREFIX+'/c/different'),rec)
    print('ALLSELF_RECEIPT_FALLBACK_555_SELFTEST_OK')
    print('ALLSELF_LABEL_RECEIPT_478_SELFTEST_OK')''')
    return w
edit('web.py',receipt555)

# A separate, inexpensive semantic HTML projection for role-less or minimized
# pages. Copy actual DOM tags, not untrusted raw innerHTML or guessed markdown.
RICH_SEMANTIC555=r"""
 const semanticRich555=()=>{
   const root=scope();if(!root)return '';
   const skip='nav,aside,header,footer,form,button,textarea,input,select,[contenteditable=true],[hidden],[inert],[aria-hidden=true],[role="dialog"],[role="menu"],#prompt-textarea,script,style,iframe,object,embed,link,meta,svg,canvas,video,audio';
   const tags=new Set('DIV SPAN P ARTICLE SECTION H1 H2 H3 H4 H5 H6 UL OL LI PRE CODE BLOCKQUOTE TABLE THEAD TBODY TFOOT TR TD TH STRONG B EM I U S DEL HR BR A IMG DETAILS SUMMARY DL DT DD SUP SUB FIGURE FIGCAPTION'.split(' '));
   let budget=100000,nodes=0;
   function copy(n,depth=0){
     if(depth>60||nodes++>10000||budget<=0)return null;
     if(n.nodeType===3){const v=(n.nodeValue||'').slice(0,Math.min(16000,budget));budget-=v.length*2;return document.createTextNode(v)}
     if(n.nodeType!==1||(n!==root&&(n.matches(skip)||getComputedStyle(n).display==='none')))return null;
     const tag=tags.has(n.tagName)?n.tagName.toLowerCase():'div',e=document.createElement(tag);
     if(tag==='img'){
       const src=n.currentSrc||n.getAttribute('src')||'';
       if(!/^https:\/\//i.test(src)&&!/^data:image\/(?:png|jpeg|webp|gif);base64,/i.test(src))return null;
       if(src.length>30000||src.length>budget)return null;
       e.setAttribute('src',src);e.setAttribute('alt',(n.getAttribute('alt')||'').slice(0,300));e.setAttribute('referrerpolicy','no-referrer');budget-=src.length;return e;
     }
     if(tag==='td'||tag==='th')for(const a of ['colspan','rowspan']){const v=n.getAttribute(a);if(/^\d{1,2}$/.test(v||''))e.setAttribute(a,v)}
     const role=n.getAttribute('data-message-author-role')||n.getAttribute('data-turn')||'';
     if(role==='user'||n.matches('[data-testid="user-message"],[class*="user-message-bubble"]')){e.style.backgroundColor='#22466c';e.style.color='#ffffff';e.style.padding='8px 12px';e.style.borderRadius='14px';e.style.marginBottom='8px';e.style.whiteSpace='pre-wrap'}
     if(role==='assistant'){e.style.marginBottom='12px'}
     if(tag==='pre'||tag==='code')e.style.whiteSpace='pre-wrap';
     for(const child of [...n.childNodes].reverse()){const v=copy(child,depth+1);if(v)e.prepend(v);if(budget<=0)break}
     if(!e.textContent.trim()&&!e.querySelector('img,hr,br')&&!['img','hr','br'].includes(tag))return null;
     return e;
   }
   const holder=document.createElement('div'),body=copy(root);
   if(!body)return '';
   holder.append(body);holder.style.padding='8px';
   const fg=getComputedStyle(root).color;if(fg)holder.style.color=fg;
   const html=holder.outerHTML;return holder.textContent.trim()&&html.length<=150000?html:'';
 };
"""
def rich555(w):
    w=once(w," const structured=turns();",RICH_SEMANTIC555+" const structured=turns();")
    w=once(w," const rich=tryRich();\n if(manual&&!text.trim()){"," let rich=tryRich();\n if(manual&&!rich){try{rich=semanticRich555()}catch(_){}}\n if(manual&&!text.trim()){")
    # Make every valid manual chat render through WKWebView rich HTML, even
    # if only the text fallback survived. Escaping is mandatory.
    w=once(w,"    if manual and not data.get('text'):\n",'''    if live_manual and data.get('text') and not data.get('html'):
        from html import escape
        # Last resort: preserve role sections as safe semantic HTML. Never
        # invent formatting which is absent from the source transcript.
        pieces=re.split(r'(?im)^\\s*(Bạn đã nói|Bạn nói|You said|ChatGPT đã nói|ChatGPT trả lời|ChatGPT said|BẠN / BÁO CÁO|CHATGPT)\\s*:?\\s*$',data['text'])
        parts=[]
        if pieces[0].strip():parts.append('<div style="white-space:pre-wrap">'+escape(pieces[0].strip())+'</div>')
        for i in range(1,len(pieces)-1,2):
            label,body=pieces[i],pieces[i+1].strip()
            if not body:continue
            user=label.casefold().startswith(('bạn','you'))
            style='white-space:pre-wrap;padding:8px 12px;margin:8px 0;border-radius:14px;'
            if user:style+='background-color:#22466c;color:#fff;'
            parts.append('<div style="'+style+'"><strong>'+escape(label)+'</strong><div>'+escape(body)+'</div></div>')
        data['html']='<div>'+''.join(parts)+'</div>'
    if manual and not data.get('text'):
''')
    # Existing selftest expected empty HTML when text was present; update
    # the assertion to preserve original rich markup or require safe fallback.
    w=once(w,"assert d['text']=='Weather 34 C' and d['html']==html and d['confirmed_turns']==4 and d['busy']","assert d['text']=='Weather 34 C' and (d['html']==html if html else 'Weather 34 C' in d['html']) and d['confirmed_turns']==4 and d['busy']")
    w=once(w,"    print('ALLSELF_MIRROR_FALLBACK_553_SELFTEST_OK')",'''    plain_only=json.dumps(dict(state='chat',marker='',text='Bạn đã nói:\\nalo\\nChatGPT đã nói:\\n<b>literal</b> & test',html='',mode='plain-fallback'))
    with patch.object(web,'manual_target',return_value=t),patch.object(web,'js',return_value=plain_only),patch.object(web,'manual_display_count',return_value=0):
        d=snapshot(manual=True)
        assert '<strong>Bạn đã nói</strong>' in d['html'] and '&lt;b&gt;literal&lt;/b&gt; &amp; test' in d['html']
        assert '<b>literal</b>' not in d['html']
    print('ALLSELF_RICH_FALLBACK_555_SELFTEST_OK')
    print('ALLSELF_MIRROR_FALLBACK_553_SELFTEST_OK')''')
    return w
edit('mirror.py',rich555)

# Continue checking an uncertain receipt at a bounded cadence; never re-send.
def swift555(w):
    w=once(w,'if self.receiptChecks477<3 {self.nextCheck458=ProcessInfo.processInfo.systemUptime+12}','self.nextCheck458=ProcessInfo.processInfo.systemUptime+min(30,Double(4+self.receiptChecks477*2))')
    return w
edit('main.swift',swift555)

# The active ChatGPT conversation can belong to another project. Allow the
# explicit manual send there, while retaining the strict OMP-only delete gate.
def manual_project556(w):
    old="""    project_id=urlsplit(PREFIX).path.split('/')[-1].removesuffix('-omp')
    match=re.fullmatch(r'/g/'+re.escape(project_id)+r'(?:-[A-Za-z0-9_-]+)?/c/([A-Za-z0-9_-]+)',u.path.rstrip('/'))"""
    new="""    match=re.fullmatch(r'/g/[A-Za-z0-9_-]+/c/([A-Za-z0-9_-]+)',u.path.rstrip('/'))"""
    w=once(w,old,new)
    w=once(w,"    return bool(manual_route_key(url) and urlsplit(url).path.startswith('/g/'))","    return bool(ROUTE.fullmatch(url))")
    w=once(w,"    snap=snapshot_retry()\n    active=active_chat_tab(snap)\n    if active:return active","    selected=visible_chat_tab551()\n    if selected and (manual_home(selected[2]) or manual_route_key(selected[2])):return selected\n    snap=snapshot_retry()\n    active=active_chat_tab(snap)\n    if active:return active")
    w=once(w,"        assert manual_route_key('https://chatgpt.com/g/g-p-unrelated/c/manual-id') is None","        assert manual_route_key('https://chatgpt.com/g/g-p-unrelated/c/manual-id')=='manual-id'\n        assert not explicit_omp_chat('https://chatgpt.com/g/g-p-unrelated/c/manual-id')")
    w=once(w,"    assert visible_route551(routes[1]) and manual_route_key(routes[1]) is None","    assert visible_route551(routes[1]) and manual_route_key(routes[1])=='old-chat'")
    w=once(w,"    print('ALLSELF_VISIBLE_551_SELFTEST_OK')",'''    # Sending must target the same selected (possibly minimized) project tab
    # shown by the mirror, never a different foreground Chrome window.
    foreign=('12','22','https://chatgpt.com/g/g-p-other/c/current')
    with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'visible_chat_tab551',return_value=foreign),patch.object(me,'snapshot_retry',side_effect=AssertionError('wrong selection')):
        assert manual_target()==foreign
    # A manual send stages and submits only on the selected foreign chat;
    # it must not open another conversation or invoke OMP deletion.
    import tempfile
    with tempfile.TemporaryDirectory() as d,patch.object(me,'ROOT',Path(d)/'app'),patch.object(Path,'home',return_value=Path(d)),patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'visible_chat_tab551',return_value=foreign),patch.object(me,'snapshot_retry',return_value=[foreign]),patch.object(me,'minimize_owned'),patch.object(me,'enforce_manual_single'),patch.object(time,'sleep'):
        with patch.object(me,'manual_js',side_effect=['STAGED','SUBMIT_REQUESTED']) as send,patch.object(me,'manual_status',side_effect=['0','SENT_PLAIN']),patch.object(me,'open_window') as opened,patch.object(me,'delete_before_new') as delete:
            assert 'Đã gửi' in manual_action('manual-send','hello')
            assert [call.args[0] for call in send.call_args_list]==[foreign,foreign]
            opened.assert_not_called();delete.assert_not_called()
            assert manual_count(foreign)==1
    print('ALLSELF_MANUAL_PROJECT_556_SELFTEST_OK')
    print('ALLSELF_VISIBLE_551_SELFTEST_OK')''')
    return w
edit('web.py',manual_project556)

def mirror_project556(w):
    w=once(w,"        assert d['read_only'] and d['confirmed_turns']==0","        assert not d['read_only'] and d['confirmed_turns']==7")
    return w
edit('mirror.py',mirror_project556)

# A minimized Chrome window reports visibility:hidden for its entire tree.
# Preserve computed styles while continuing to exclude explicitly hidden nodes.
def rich_minimized556(w):
    w=once(w," const richSnapshot=()=>{\n const root=scope();if(!root)return '';",""" const richSnapshot=()=>{
 const root=scope();if(!root)return '';
 const richReadable556=e=>!!e&&!e.closest('nav,aside,[hidden],[inert],[aria-hidden=true]')&&getComputedStyle(e).display!=='none';""")
    w=once(w,"if(n.nodeType===1&&n.namespaceURI===svgNS&&n.localName==='svg')return readable(n)?safeSvg(n):null;","if(n.nodeType===1&&n.namespaceURI===svgNS&&n.localName==='svg')return richReadable556(n)?safeSvg(n):null;")
    w=once(w,"if(n.nodeType!==1||n.matches(skip)||!readable(n))return null;","if(n.nodeType!==1||n.matches(skip)||!richReadable556(n))return null;")
    w=once(w,"const selected=[...root.querySelectorAll(roleSel+', [data-testid^=\"conversation-turn-\"]')].filter(readable);","const selected=[...root.querySelectorAll(roleSel+', [data-testid^=\"conversation-turn-\"]')].filter(richReadable556);")
    return w
edit('mirror.py',rich_minimized556)


# 5.39: separate passive/manual chat from the old destructive single-tab policy.
def manual_continuity557(w):
    old="""    try:
        prune_other_tabs(t)
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:
        log('SINGLE_TAB chưa hoàn tất; sẽ thử lại: '+str(e)[:150])
    minimize_owned(t)"""
    new="""    # Manual send/reveal must never close another browser tab. The
    # dedicated benchmark launcher retains its own isolation policy.
    minimize_owned(t)"""
    w=once(w,old,new)
    w=once(w,"""            enforce_manual_single(t);assert live==[t] and ap.call_count==2
            hide.assert_called_once_with(t)
            enforce_manual_single(t);assert ap.call_count==2""","""            enforce_manual_single(t);assert live==[t,a,b]
            hide.assert_called_once_with(t);ap.assert_not_called()
            enforce_manual_single(t);assert hide.call_count==2;ap.assert_not_called()""")
    w=once(w,"    cached=next(((t,mini) for t,mini in rows if list(t[:2])==previous.get('ids') and valid(t)),None)","""    # Follow the CURRENT active tab in the last selected window, not
    # a tab ID saved before the user switched tabs in that window.
    previous_ids=previous.get('ids') or []
    cached=next(((t,mini) for t,mini in rows if previous_ids and t[0]==previous_ids[0] and valid(t)),None)""")
    w=once(w,"            return cached[0],previous\n        if not valid(t):return None,previous","            return cached[0],dict(ids=list(cached[0][:2]),background=background)\n        if not valid(t):return None,previous")
    w=once(w,"    if cached:return cached[0],previous","    if cached:return cached[0],dict(ids=list(cached[0][:2]),background=background)")
    # The show lease means the user intentionally exposed a Chrome window.
    # Do not let an old minimized cache overrule the current visible tab.
    w=once(w,"def choose_visible553(front,rows,previous):","def choose_visible553(front,rows,previous,prefer_visible=False):")
    w=once(w,"if not front and cached and cached[1] and list(t) in background:","if not front and not prefer_visible and cached and cached[1] and list(t) in background:")
    w=once(w,"t,next_selection=choose_visible553(front,rows,previous)","t,next_selection=choose_visible553(front,rows,previous,prefer_visible=show_lease474())")
    w=once(w,"    print('ALLSELF_MINIMIZED_SELECTION_553_SELFTEST_OK')",'''    switched=('12','99','https://chatgpt.com/c/selected-new-tab')
    selected,updated=choose_visible553(False,[(a,False),(switched,True)],cache)
    assert selected==switched and updated['ids']==['12','99']
    assert choose_visible553(False,[(a,True),(switched,True)],cache)[0]==switched
    assert choose_visible553(False,[(a,False),(b,True)],cache,prefer_visible=True)[0]==a
    print('ALLSELF_ACTIVE_TAB_SWITCH_557_SELFTEST_OK')
    print('ALLSELF_MINIMIZED_SELECTION_553_SELFTEST_OK')''')
    # A receipt is tied to its original window/tab/route. Do not abandon
    # that journal merely because the user is viewing another conversation.
    w=once(w,"def rebind_manual(t):",'''def receipt_target557(rec,current=None):
    if current and same_manual_chat(current,rec):return current
    try:
        target=exact_tab(snapshot_retry(),str(rec.get('wid','')),str(rec.get('tid','')))
        return target if same_manual_chat(target,rec) else None
    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError,TypeError):return None

def rebind_manual(t):''')
    w=once(w,"""                if rec and not same_manual_chat(current,rec):
                    defer_manual_pending(rec);rec={}
                if not rec:t=rebind_manual(current)
                elif t is None and same_manual_chat(current,rec):t=current""","""                if rec and not same_manual_chat(current,rec):
                    if action=='manual-check':
                        # Read the original receipt even if a different chat
                        # is visible. An unverified check is not a discard.
                        t=receipt_target557(rec,t)
                        if not t:raise RuntimeError('Chat đã gửi không còn xác minh được; giữ journal.')
                    else:defer_manual_pending(rec);rec={}
                if not rec:t=rebind_manual(current)
                elif t is None and same_manual_chat(current,rec):t=current
            elif action=='manual-check' and rec:
                t=receipt_target557(rec,t)""")
    w=once(w,"if current and same_manual_chat(current,rec) and manual_route_key(current[2]) and reconcile_manual(current,rec):","if (current:=receipt_target557(rec,current)) and manual_route_key(current[2]) and reconcile_manual(current,rec):")
    # New regression test uses two chats in the same window and verifies
    # that checking the original receipt does not switch the mirror.
    w=once(w,"    print('ALLSELF_MANUAL_PROJECT_556_SELFTEST_OK')",'''    original=('12','22','https://chatgpt.com/c/sent')
    switched=('12','99','https://chatgpt.com/c/now-visible')
    pending=dict(wid='12',tid='22',route=original[2],prompt='alo',baseline=2)
    with patch.object(me,'snapshot_retry',return_value=[original,switched]):
        assert receipt_target557(pending,switched)==original
        assert receipt_target557(pending,original)==original
        assert receipt_target557(dict(pending,route='https://chatgpt.com/c/different'),switched) is None
    with tempfile.TemporaryDirectory() as d,patch.object(me,'ROOT',Path(d)/'app'),patch.object(Path,'home',return_value=Path(d)),patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'manual_target',return_value=switched),patch.object(me,'snapshot_retry',return_value=[original,switched]),patch.object(me,'manual_tab',return_value=original),patch.object(me,'reconcile_manual',return_value=True) as receipt,patch.object(me,'record_manual_receipt',return_value=3),patch.object(me,'defer_manual_pending') as defer:
        save(ROOT/MANUAL_PENDING,pending)
        assert manual_action('manual-check')=='Đã xác minh tin nhắn trước đó.'
        receipt.assert_called_once_with(original,pending)
        defer.assert_not_called()
        assert not (ROOT/MANUAL_PENDING).exists()
    print('ALLSELF_RECEIPT_ROUTE_557_SELFTEST_OK')
    print('ALLSELF_MANUAL_PROJECT_556_SELFTEST_OK')''')
    return w
edit('web.py',manual_continuity557)

# The observer used the old readability predicate and plainThread(), both
# shown failing on minimized/role-less conversations. Reuse the independent
# DOM walker for the before/after reply comparison, not for benchmark ACK.
def watch_dom557(w):
    a=w.index('WATCH477_JS=r"""');b=w.index('def watch477(',a)
    part=w[a:b]
    part=once(part,"const key='__allselfReceipt477';",MIRROR_FALLBACK553+"\nconst key='__allselfReceipt477';")
    part=once(part,"const primary=()=>[...document.querySelectorAll('#prompt-textarea')].filter(readable);","const editorVisible557=e=>!e.closest('[hidden],[inert],nav,aside')&&getComputedStyle(e).display!=='none';\nconst primary=()=>[...document.querySelectorAll('#prompt-textarea')].filter(editorVisible557);")
    part=once(part,".filter(e=>readable(e)&&!e.parentElement?.closest('[contenteditable=true]'));return a.length===1?a[0]:null}",".filter(e=>editorVisible557(e)&&!e.parentElement?.closest('[contenteditable=true]'));return a.length===1?a[0]:null}")
    part=once(part,"const raw=plainThread().split(/\\r?\\n/).map(clean).filter(Boolean);","const raw=(fallbackText553()||plainThread()).split(/\\r?\\n/).map(clean).filter(Boolean);")
    # Explicit click plus a cleared composer and a newly appended reply
    # must be proven; a vanished input or a changed URL is not success.
    part=once(part,"  const ed=editor();state.empty=!!ed&&!value(ed);","  if(!sameRoute(location.href,route))return;\n  const ed=editor();state.empty=!!ed&&!value(ed);")
    w=w[:a]+part+w[b:]
    return w
edit('web.py',watch_dom557)

# 5.39: HTML fallback must not be advertised as source rich HTML.
# Preserve actual semantic tags from the current DOM while minimizing the
# expensive computed-style copy; omit empty containers, never copy raw HTML.
def rich_current557(w):
    w=once(w," let rich=tryRich();\n if(manual&&!rich){try{rich=semanticRich555()}catch(_){}}",""" let rich=tryRich(),richSource=rich?'chrome-rich':'';
 if(manual&&!rich){try{rich=semanticRich555();if(rich)richSource='chrome-semantic'}catch(_){}}""")
    w=once(w,"return out('chat',{html:rich,mode,","return out('chat',{html:rich,rich_source:richSource,mode,")
    w=once(w,"data['html']='<div>'+''.join(parts)+'</div>'","data['html']='<div>'+''.join(parts)+'</div>';data['rich_source']='text-fallback'")
    # Detect semantic output from a role-less DOM. Keep the actual rich
    # source marker distinct from plain text wrapped in an HTML div.
    w=once(w,"'html':data.get('html','') if isinstance(data.get('html'),str) and len(data['html'].encode('utf-8'))<=220000 else '',","'html':data.get('html','') if isinstance(data.get('html'),str) and len(data['html'].encode('utf-8'))<=220000 else '','rich_source':data.get('rich_source',''),")
    w=once(w,"        assert '<b>literal</b>' not in d['html']","        assert '<b>literal</b>' not in d['html'] and d['rich_source']=='text-fallback'")
    return w
edit('mirror.py',rich_current557)

# Compare the same role-less transcript before and after a submit. Chrome's
# Work interface can omit all author-role attributes and accessible labels.
def receipt_roleless557(w):
    a=w.index('LABEL_RECEIPT_478_JS=r"""')
    b=w.index('def label_probe478(',a)
    part=w[a:b]
    part=once(part,"const empty=editors.length===1&&!clean(editors[0].value??editors[0].innerText??editors[0].textContent??'');",r'''const editorValue=e=>('value' in e)?e.value:(e.textContent??'');
const empty=editors.length===1&&!clean(editorValue(editors[0]));
// Each exact standalone message is counted once, including repeated prompts.
// A baseline from this same route is required before the click; the editor
// must subsequently clear. Do not use this proof for attachments.
function rolelessCount557(raw,prompt){
 const needle=clean(prompt);
 const lines=String(raw??'').split(/\r?\n/).map(clean).filter(s=>s&&!/^(?:ChatGPT có thể mắc lỗi|ChatGPT can make mistakes|Phản hồi mới nhất|Latest response)(?:[ .:!]|$)/i.test(s));
 const history=lines.join('\n');let count=0,last=-1,offset=0;
 if(!needle)return {count,history,prefix:''};
 for(let i=0;i<lines.length;i++){
   let joined='';
   for(let j=i;j<lines.length&&j<i+80;j++){
     joined+=(joined?' ':'')+lines[j];
     if(joined===needle){count++;last=offset;for(let k=i;k<j;k++)offset+=lines[k].length+1;i=j;break}
     if(joined.length>=needle.length||!needle.startsWith(joined+' '))break;
   }
   offset+=lines[i].length+1;
 }
 return {count,history,prefix:last<0?'':history.slice(0,last)};
}
const roleless=names.length?null:rolelessCount557(fallbackText553(),prompt);''')
    part=once(part,"return JSON.stringify({empty,rendered:userLabels478(root.innerText??'',prompt,names),walked:userLabels478(plainThread(),prompt,names),fallback:userLabels478(fallbackText553(),prompt,names)});","return JSON.stringify({empty,roleless,rendered:userLabels478(root.innerText??'',prompt,names),walked:userLabels478(plainThread(),prompt,names),fallback:userLabels478(fallbackText553(),prompt,names)});")
    w=w[:a]+part+w[b:]
    w=once(w,"    return base\n\ndef label_delta478",'''    raw=data.get('roleless')
    if not names and isinstance(raw,dict) and type(raw.get('count')) is int and isinstance(raw.get('history'),str):
        # A project home is a blank composer; its welcome text disappears
        # when the first submit creates a conversation.
        base['roleless']=0 if manual_home(t[2]) else raw['count']
        base['roleless_anchor']='' if manual_home(t[2]) else raw['history'][-600:]
    return base

def label_delta478''')
    w=once(w,"    for source in ('walked','rendered','fallback'):\n        if source in ('rendered','fallback') and data.get('empty') is not True:continue",'''    raw=data.get('roleless',{})
    old=base.get('roleless')
    anchor=base.get('roleless_anchor')
    if data.get('empty') is True and type(old) is int and isinstance(anchor,str) and isinstance(raw,dict) and type(raw.get('count')) is int and isinstance(raw.get('prefix'),str) and raw['count']>old:
        if (anchor and anchor in raw['prefix']) or (not anchor and old==0):return True
    for source in ('walked','rendered','fallback'):
        if source in ('rendered','fallback') and data.get('empty') is not True:continue''')
    w=once(w,"    print('ALLSELF_LABEL_RECEIPT_478_SELFTEST_OK')",'''    before=dict(empty=False,roleless=dict(count=2,prefix='alo\\nold\\n',history='alo\\nold\\nalo\\nreply'))
    after=dict(empty=True,roleless=dict(count=3,prefix='alo\\nold\\nalo\\nreply\\n',history='alo\\nold\\nalo\\nreply\\nalo'))
    rolebase={'roleless':2,'roleless_anchor':'alo\\nold\\nalo\\nreply'}
    with patch.object(me,'label_probe478',return_value=before):
        assert label_baseline478(t,'alo',[])==rolebase
        assert label_baseline478(t,'alo',['file.png'])=={}
        assert label_baseline478(('1','2',PROJECT),'alo',[])=={'roleless':0,'roleless_anchor':''}
    assert label_delta478(after,rolebase)
    assert not label_delta478(before,rolebase)
    assert not label_delta478(dict(after,empty=False),rolebase)
    assert not label_delta478(dict(after,roleless=dict(count=3,prefix='alo\\nother\\n',history='alo\\nother\\nalo\\nold\\nalo\\nreply')),rolebase)
    assert not label_delta478(after,{'roleless':3,'roleless_anchor':'old'})
    assert not label_delta478(after,{})
    rec=dict(wid='1',tid='2',route=t[2],prompt='alo',files=[],label_baseline478=rolebase,submit_requested477=True)
    with patch.object(me,'label_probe478',return_value=after):
        assert label_receipt478(t,rec)
        assert not label_receipt478(t,dict(rec,submit_requested477=False))
        assert not label_receipt478(('1','2',PREFIX+'/c/different'),rec)
    print('ALLSELF_ROLELESS_RECEIPT_557_SELFTEST_OK')
    print('ALLSELF_LABEL_RECEIPT_478_SELFTEST_OK')''')
    return w
edit('web.py',receipt_roleless557)

def selected_reset557(w):
    w=once(w,"patch.object(me,'manual_candidate',side_effect=[None,new]),patch.object(me,'discover_omp_tab'", "patch.object(me,'manual_candidate',side_effect=[None,new]),patch.object(me,'snapshot_retry',return_value=[new]),patch.object(me,'discover_omp_tab'")
    w=once(w,"        adopt_manual_tab(fresh);enforce_manual_single(fresh)",'''        # The reset selected a specific tab. Publish it to the mirror before
        # minimizing; the previous minimized tab must not win the next poll.
        with open(ROOT/'mirror-selection-553.lock','a') as selection_lock:
            fcntl.flock(selection_lock,fcntl.LOCK_EX)
            old=load(ROOT/'mirror-selection-553.json',{})
            background=old.get('background',[]) if isinstance(old,dict) else []
            save(ROOT/'mirror-selection-553.json',dict(ids=list(fresh[:2]),background=background))
        adopt_manual_tab(fresh);enforce_manual_single(fresh)''')
    w=once(w,"    snapshot=tabs()\n    # Passive hide is restricted", "    snapshot=snapshot_retry(seconds=3)\n    # Passive hide is restricted")
    w=once(w,"            assert '0/5' in explicit_chat_reset470()\n            nav.assert_called_once_with", "            assert '0/5' in explicit_chat_reset470()\n            assert load(ROOT/'mirror-selection-553.json',{})['ids']==list(home[:2])\n            nav.assert_called_once_with")
    return w
edit('web.py',selected_reset557)

def swift_route557(w):
    w=once(w,"            if rc==0{self.pendingDraft458=nil;self.nextCheck458=Double.greatestFiniteMagnitude}","            if rc==0{self.pendingDraft458=nil;self.nextCheck458=Double.greatestFiniteMagnitude;self.setChat(\"\",route:\"\")}")
    w=once(w,"                // The new DOM is not ready yet. Do not clear the rendered transcript.\n                self.manualBusy=false", "                // Do not present the previous conversation as the newly selected one.\n                self.setChat(\"\",route:observedRoute)\n                self.manualBusy=false")
    w=once(w,'case "loading":self.manualBusy=false;self.refreshControls();self.chatStatus.stringValue="Đang chuyển hội thoại Chrome · giữ nội dung gần nhất"','case "loading":self.manualBusy=false;self.refreshControls();self.chatStatus.stringValue="Đang tải hội thoại Chrome"')
    return w
edit('main.swift',swift_route557)


# 5.49: the transcript that the native app already mirrors is also a
# positive manual-send receipt. Never wait for an assistant response.
# The durable journal remains the authority for the original tab and attempt.
def mirror_receipt_web558(w):
    w=once(w,"def reconcile_manual(t,rec):",r'''def mirror_user_count558(text,prompt,names):
    def clean(s):return ' '.join(re.sub(r'[\u200b-\u200d\ufeff]','',s).split())
    needle=clean(prompt)
    if not needle or not isinstance(text,str):return (0,False)
    roles=re.compile(r'^(Bạn đã nói|Bạn nói|You said|BẠN / BÁO CÁO|ChatGPT đã nói|ChatGPT trả lời|ChatGPT said|CHATGPT)(?:\s*:\s*(.*)|\s*)$',re.I)
    footer=re.compile(r'^(?:ChatGPT có thể mắc lỗi|ChatGPT can make mistakes|Phản hồi mới nhất|Latest response|Hỏi ChatGPT|Ask ChatGPT)(?:[ .:!]|$)',re.I)
    users=[];section=None
    for raw in text.splitlines():
        line=clean(raw)
        if not line:continue
        match=roles.fullmatch(line)
        if match:
            section=[] if match[1].casefold().startswith(('bạn','you')) else None
            if section is not None:
                users.append(section)
                if match[2]:section.append(clean(match[2]))
        elif footer.match(line):section=None
        elif section is not None:section.append(line)
    files=[clean(n) for n in names]
    def matches(lines):
        return all(n in lines for n in files) and clean(' '.join(x for x in lines if x not in files))==needle
    return sum(matches(x) for x in users),bool(users and matches(users[-1]))

def mirror_proof558(t,rec,data):
    if not isinstance(rec,dict) or not isinstance(data,dict) or not t:return None
    attempt=rec.get('attempt')
    if not isinstance(attempt,str) or not attempt or rec.get('submit_requested477') is not True:return None
    if not same_manual_chat(t,rec) or not manual_route_key(t[2]) or data.get('state')!='chat' or data.get('route')!=t[2]:return None
    base=rec.get('label_baseline478')
    prompt=rec.get('prompt');names=rec.get('files',[])
    if not isinstance(prompt,str) or not isinstance(names,list) or not all(isinstance(n,str) for n in names):return None
    if not isinstance(base,dict):return None
    # A real pre-click baseline is mandatory. Comparing against the largest
    # observed count also prevents an old repeated prompt from clearing a draft.
    counts=[base[k] for k in ('rendered','walked','fallback','roleless') if type(base.get(k)) is int and base[k]>=0]
    if not counts:return None
    count,latest=mirror_user_count558(data.get('text',''),prompt,names)
    if not latest or count<=max(counts):return None
    return dict(attempt=attempt,wid=str(t[0]),tid=str(t[1]),route=t[2],prompt=prompt,files=names,submitted_at=rec.get('submitted_at558',0))

def mirror_publish558(t,data):
    rec=load(ROOT/MANUAL_PENDING,{})
    proof=mirror_proof558(t,rec,data)
    if proof:
        # Separate receipt, not a second journal writer. The send helper
        # consumes it under its existing exclusive lock.
        save(ROOT/'manual-mirror-receipt-558.json',proof)
    return proof

def mirror_verified558(t,rec):
    if not isinstance(rec,dict) or not rec.get('attempt') or rec.get('submit_requested477') is not True or not same_manual_chat(t,rec):return False
    proof=load(ROOT/'manual-mirror-receipt-558.json',{})
    return isinstance(proof,dict) and proof.get('attempt')==rec['attempt'] and proof.get('wid')==str(t[0]) and proof.get('tid')==str(t[1]) and proof.get('route')==t[2] and proof.get('prompt')==rec.get('prompt') and proof.get('files')==rec.get('files',[])

def reconcile_manual(t,rec):''')
    w=once(w,"    if label_receipt478(t,rec):return True","    if mirror_verified558(t,rec):return True\n    if label_receipt478(t,rec):return True")
    w=once(w,"            rec['submit_requested477']=True\n            save(pending,rec)","            rec['submit_requested477']=True;rec['submitted_at558']=time.time()\n            save(pending,rec)")
    w=once(w,"    print('ALLSELF_ROLELESS_RECEIPT_557_SELFTEST_OK')",r'''    # Regression: the exact user section already visible in the mirror
    # verifies the send even if the assistant is streaming or no editor exists.
    sent=dict(attempt='fresh',wid='1',tid='2',route=t[2],prompt='ok chưa',files=[],label_baseline478={'fallback':1},submit_requested477=True,submitted_at558=1)
    visible=dict(state='chat',route=t[2],busy=True,text='Bạn đã nói\nok chưa\nChatGPT đã nói\nold\nBạn đã nói\nok chưa')
    assert mirror_proof558(t,sent,visible)
    assert not mirror_proof558(t,sent,dict(visible,text='Bạn đã nói\nok chưa\nChatGPT đã nói\nold'))
    assert not mirror_proof558(t,sent,dict(visible,text='Bạn đã nói\nok chưa\nChatGPT đã nói\nok chưa'))
    assert not mirror_proof558(t,sent,dict(visible,route=PREFIX+'/c/other'))
    assert not mirror_proof558(('1','9',t[2]),sent,visible)
    assert not mirror_proof558(t,dict(sent,submit_requested477=False),visible)
    assert not mirror_proof558(t,dict(sent,label_baseline478={}),visible)
    with tempfile.TemporaryDirectory() as temp,patch.object(me,'ROOT',Path(temp)):
        save(ROOT/MANUAL_PENDING,sent)
        assert mirror_publish558(t,visible)
        assert mirror_verified558(t,sent)
        assert not mirror_verified558(t,dict(sent,attempt='different'))
    print('ALLSELF_MIRROR_RECEIPT_558_SELFTEST_OK')
    print('ALLSELF_ROLELESS_RECEIPT_557_SELFTEST_OK')''')
    # This selftest already imports patch and the module under test.
    w=once(w,"    with tempfile.TemporaryDirectory() as temp,patch.object(me,'ROOT',Path(temp)):", "    import tempfile\n    with tempfile.TemporaryDirectory() as temp,patch.object(me,'ROOT',Path(temp)):")
    return w
edit('web.py',mirror_receipt_web558)

def mirror_receipt_snapshot558(w):
    w=once(w,"    # Snapshot never alters Chrome window visibility or ordering.\n    return data",r'''    if live_manual and data.get('state')=='chat':
        try:
            proof=web.mirror_publish558(t,data)
            if proof:data['manual_receipt558']=proof
        except (OSError,ValueError,TypeError):pass
    # Snapshot never alters Chrome window visibility or ordering.
    return data''')
    return w
edit('mirror.py',mirror_receipt_snapshot558)

def mirror_receipt_swift558(w):
    w=once(w,'    var receiptChecks477=0','    var receiptChecks477=0\n    var pendingStarted558:TimeInterval=0')
    w=once(w,'pendingDraft458=(text,files);receiptChecks477=0;', 'pendingDraft458=(text,files);pendingStarted558=Date().timeIntervalSince1970;receiptChecks477=0;')
    w=once(w,'    func finishDraft458(_ text:String,_ files:[URL]){',r'''    func finishDraft458(_ text:String,_ files:[URL]){
        // A late helper callback must not clear a newly typed draft after
        // the live mirror already released the original one.
        guard let pending=pendingDraft458,pending.text==text,pending.files==files else{return}''')
    w=once(w,'                self.setChat(text,route:route,html:data["html"] as? String ?? "")',r'''                self.setChat(text,route:route,html:data["html"] as? String ?? "")
                if let receipt=data["manual_receipt558"] as? [String:Any],
                   let pending=self.pendingDraft458,
                   let submitted=receipt["submitted_at"] as? Double,
                   submitted>=self.pendingStarted558,self.pendingStarted558>0,
                   receipt["route"] as? String==route,
                   receipt["prompt"] as? String==pending.text,
                   let names=receipt["files"] as? [String],
                   names==pending.files.map({$0.lastPathComponent}) {
                    self.finishDraft458(pending.text,pending.files)
                }''')
    return w
edit('main.swift',mirror_receipt_swift558)



# 5.49: explicit CI/test modes only; normal installation never runs suites.
s=once(s,'"$PY" "$STAGE/resend.py"\n','if [ "${1:-}" = --selftest ] || [ "${1:-}" = --stream-selftest ]; then\n"$PY" "$STAGE/resend.py"\n')
s=once(s,'/bin/bash -n "$STAGE/runner.command"\n','/bin/bash -n "$STAGE/runner.command"\nfi\n')
# Runtime preparation is optional, never part of the normal build.
s=once(s,r'''echo 'All Self · chuẩn bị Live View (không cần Homebrew)'
if ! "$PY" "$STAGE/telegram_bot.py" stream-setup487 "$ROOT/telegram"; then
  echo 'Chưa chuẩn bị được Live View; app vẫn cài bình thường, /st sẽ tự thử lại.'
fi''',r'''if [ "${ALLSELF_PREPARE_STREAM:-0}" = 1 ]; then
  echo 'All Self · chuẩn bị Live View (không cần Homebrew)'
  if ! "$PY" "$STAGE/telegram_bot.py" stream-setup487 "$ROOT/telegram"; then
    echo 'Chưa chuẩn bị được Live View; app vẫn cài bình thường, /st sẽ tự thử lại.'
  fi
fi''')
# Build and sign first. Only ask the old app to exit normally before swapping;
# never kill the benchmark or discard the existing app on failure.
s=once(s,r'''if /usr/bin/pgrep -x AllSelfDirect >/dev/null || /usr/bin/pgrep -x AllSelfV2 >/dev/null || /usr/bin/pgrep -x AllSelfWeb >/dev/null; then echo 'Dừng tối ưu và thoát All Self cũ trước khi cài.';exit 1;fi
if /bin/launchctl print "gui/$(id -u)/org.openprojects.allself.omp.benchmark.once" >/dev/null 2>&1; then echo 'Worker 4.19 còn đăng ký; dừng bằng app cũ trước.';exit 1;fi
''','')
s=once(s,'/usr/bin/codesign --verify --strict "$BUILD" >>"$LOG" 2>&1\n',r'''/usr/bin/codesign --verify --strict "$BUILD" >>"$LOG" 2>&1
if /usr/bin/pgrep -x AllSelfDirect >/dev/null || /usr/bin/pgrep -x AllSelfV2 >/dev/null; then echo 'All Self legacy đang chạy; giữ app cũ, hãy thoát trước khi cài.';exit 1;fi
if /bin/launchctl print "gui/$(id -u)/org.openprojects.allself.omp.benchmark.once" >/dev/null 2>&1; then echo 'Worker đang đăng ký; giữ app cũ, hãy dừng tối ưu trước khi cài.';exit 1;fi
if /usr/bin/pgrep -x AllSelfWeb >/dev/null; then
  echo 'All Self · đóng app cũ bình thường'
  /usr/bin/osascript -e 'with timeout of 10 seconds' -e 'tell application id "org.openprojects.allself.omp.web" to quit' -e 'end timeout' >/dev/null 2>&1 || true
  for i in {1..20}; do
    /usr/bin/pgrep -x AllSelfWeb >/dev/null || break
    sleep 1
  done
  if /usr/bin/pgrep -x AllSelfWeb >/dev/null; then echo 'App cũ chưa thoát; giữ nguyên app và dữ liệu.';exit 1;fi
fi
if /bin/launchctl print "gui/$(id -u)/org.openprojects.allself.omp.benchmark.once" >/dev/null 2>&1; then echo 'Worker vẫn đang đăng ký; giữ app cũ.';exit 1;fi
''')



# 5.49: one shared configurable manual-chat limit. Count confirmed NEW
# sends on this conversation, not historical messages, and never clamp the
# stored count when the user lowers or raises the limit.
def chat_limit_web559(w):
    w=once(w,"log('Đã kết nối tab ChatGPT hiện tại; bắt đầu 0/5 lượt mới')","log(f'Đã kết nối tab ChatGPT hiện tại; bắt đầu 0/{MANUAL_LIMIT} lượt mới')")
    w=once(w,"log('Đủ 5 lượt mới; mở chat mới')","log(f'Đủ {MANUAL_LIMIT} lượt mới; mở chat mới')")
    w=once(w,"return max(0,min(MANUAL_LIMIT,n)) if type(n)==int else 0","return max(0,n) if type(n)==int else 0")
    w=once(w,"confirmed_turns=min(MANUAL_LIMIT,manual_count(t)+1)","confirmed_turns=manual_count(t)+1")
    w=w.replace(" · gửi lượt tiếp theo sẽ xóa chat cũ ngay"," · gửi lượt tiếp theo sẽ chuyển chat mới")
    w=w.replace("raise RuntimeError('Chưa xác minh đủ 5 lượt của chat cũ; không xóa')","raise RuntimeError(f'Chưa xác minh đủ {MANUAL_LIMIT} lượt của chat cũ; không xóa')")
    w=w.replace("log('AUTO_DELETE UI VERIFIED '+key+' · xóa chat đủ 5 lượt, không chờ phản hồi')","log('AUTO_DELETE UI VERIFIED '+key+f' · xóa chat đủ {MANUAL_LIMIT} lượt, không chờ phản hồi')")
    w=once(w,"        assert record_manual_receipt(generic,dict(attempt='4',prompt='new'))==5",r'''        assert record_manual_receipt(generic,dict(attempt='4',prompt='new'))==5
        with patch.object(me,'MANUAL_LIMIT',3):
            assert manual_count(generic)==5
        with patch.object(me,'MANUAL_LIMIT',10):
            assert manual_count(generic)==5
            assert record_manual_receipt(generic,dict(attempt='5',prompt='new'))==6
            assert record_manual_receipt(generic,dict(attempt='5',prompt='new'))==6
        print('ALLSELF_CHAT_LIMIT_559_SELFTEST_OK')''')
    return w
edit('web.py',chat_limit_web559)

def chat_limit_swift559(w):
    w=once(w,'    func syncStartupMenu522(){',r'''    var chatLimitItem559:NSMenuItem?
    var lastTurns559:Int?
    @objc func editChatLimit559(){
        let alert=NSAlert()
        alert.messageText="Giới hạn lượt chat"
        alert.informativeText="Nhập số tin nhắn mới đã gửi trong một hội thoại (1–100). Khi đủ lượt, lần gửi kế tiếp sẽ chuyển chat mới. Không tính tin nhắn cũ."
        alert.addButton(withTitle:"Lưu");alert.addButton(withTitle:"Hủy")
        let field=NSTextField(frame:NSRect(x:0,y:0,width:220,height:26))
        field.stringValue=String(chatLimit484)
        field.placeholderString="1–100"
        alert.accessoryView=field
        alert.window.initialFirstResponder=field
        guard alert.runModal() == .alertFirstButtonReturn else{return}
        guard let limit=Int(field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)),(1...100).contains(limit) else{
            let error=NSAlert();error.messageText="Nhập số nguyên từ 1 đến 100.";error.runModal();return
        }
        do {
            try telegramWrite(["limit":limit],to:root.appendingPathComponent("chat-limit.json"))
            syncStartupMenu522();showTurns(lastTurns559);pollChat()
            append("ALLSELF_CHAT_LIMIT Đã lưu \(limit) lượt/chat; áp dụng từ lượt gửi kế tiếp.\n")
        }catch{
            let errorAlert=NSAlert();errorAlert.messageText="Không lưu được giới hạn chat";errorAlert.informativeText=error.localizedDescription;errorAlert.runModal()
        }
    }
    func syncStartupMenu522(){
        chatLimitItem559?.title="Giới hạn lượt chat: \(chatLimit484)…"''')
    w=once(w,'sm.addItem(NSMenuItem.separator());sm.addItem(withTitle:"Hiện cửa sổ"',r'''chatLimitItem559=sm.addItem(withTitle:"Giới hạn lượt chat",action:#selector(editChatLimit559),keyEquivalent:"");chatLimitItem559?.target=self
        sm.addItem(NSMenuItem.separator());sm.addItem(withTitle:"Hiện cửa sổ"''')
    w=once(w,'func showTurns(_ count:Int?){turnHint.stringValue=','func showTurns(_ count:Int?){lastTurns559=count;turnHint.stringValue=')
    w=w.replace('Gửi tiếp sẽ xóa chat cũ và chuyển chat','Gửi tiếp sẽ chuyển chat mới')
    w=w.replace('gửi tiếp sẽ giữ 2 chat đầu và Archive phần còn lại','gửi tiếp sẽ chuyển chat mới')
    w=once(w,'try telegramWrite(["limit":limit],to:root.appendingPathComponent("chat-limit.json"))\n                reply(', 'try telegramWrite(["limit":limit],to:root.appendingPathComponent("chat-limit.json"))\n                syncStartupMenu522();showTurns(lastTurns559)\n                reply(')
    w=once(w,'NSApp.mainMenu=menu;syncStartupMenu522()','NSApp.mainMenu=menu;syncStartupMenu522();showTurns(nil)')
    return w
edit('main.swift',chat_limit_swift559)



# 5.49: static composed-DOM projection. Preserve card/grid layout without
# executing page code inside the native viewer or bypassing frame boundaries.
RICH_LAYOUT560=r"""
 const layoutRich560=()=>{
   const root=manual&&conversationRoots563().length?modernRoot563():(document.querySelector('main,[role=main]')||document.querySelector('#thread')||scope());
   if(!root)return '';
   const tags=new Set('DIV SPAN P ARTICLE SECTION H1 H2 H3 H4 H5 H6 UL OL LI PRE CODE BLOCKQUOTE TABLE THEAD TBODY TFOOT TR TD TH STRONG B EM I U S DEL HR BR A IMG DETAILS SUMMARY DL DT DD SUP SUB FIGURE FIGCAPTION'.split(' '));
   const svgNS='http://www.w3.org/2000/svg';
   const svgTags=new Set('svg g path circle ellipse line polyline polygon rect text tspan title desc'.split(' '));
   const svgAttrs=new Set('viewBox width height x y x1 y1 x2 y2 cx cy r rx ry d points fill fill-opacity fill-rule stroke stroke-width stroke-opacity stroke-linecap stroke-linejoin stroke-dasharray stroke-dashoffset opacity transform preserveAspectRatio font-size font-weight text-anchor dominant-baseline'.split(' '));
   const skip='nav,aside,header,footer,form,textarea,input,select,script,style,object,embed,link,meta,base,[contenteditable=true],[hidden],[inert],[role=dialog],[role=menu],#prompt-textarea,[data-testid*="composer"],[data-testid="copy-turn-action-button"]';
   const props=['color','background-color','font-size','font-weight','font-style','line-height','white-space','text-align','text-decoration-line','border-top-width','border-bottom-width','border-left-width','border-right-width','border-top-style','border-bottom-style','border-left-style','border-right-style','border-top-color','border-bottom-color','border-left-color','border-right-color','border-radius','padding-top','padding-bottom','padding-left','padding-right','margin-top','margin-bottom','margin-left','margin-right','display','flex-direction','flex-wrap','flex-grow','flex-shrink','align-items','justify-content','align-self','gap','row-gap','column-gap','grid-template-columns','grid-column','vertical-align','list-style-type','overflow-wrap'];
   const holder=document.createElement('div');holder.style.padding='12px';holder.style.maxWidth='100%';
   const fg=getComputedStyle(root).color;holder.style.color=fg;
   const rgb=fg.match(/\d+(?:\.\d+)?/g)||[];
   holder.style.backgroundColor=rgb.length>=3&&(+rgb[0]+ +rgb[1]+ +rgb[2])/3>150?'#212121':'#fff';
   let nodes=0,budget=400000,clipped=false,widgets=0;const deadline=performance.now()+3500;
   const good=v=>v&&v.length<=180&&!/[;{}<>]|url\s*\(|var\s*\(|expression\s*\(/i.test(v);
   const children=n=>n.localName==='slot'&&n.assignedNodes({flatten:true}).length?n.assignedNodes({flatten:true}):n.shadowRoot?[...n.shadowRoot.childNodes]:[...n.childNodes];
   function copy(n,depth=0){
     if(!n||depth>70||nodes++>15000||budget<0||performance.now()>deadline){clipped=true;return null}
     if(n.nodeType===3){const v=n.nodeValue||'';if(!v)return null;budget-=v.length*3;return document.createTextNode(v)}
     if(n.nodeType!==1||n.matches(skip))return null;
     const st=n.ownerDocument.defaultView.getComputedStyle(n);
     if(st.display==='none'||st.contentVisibility==='hidden')return null;
     if(n.namespaceURI===svgNS){
       if(!svgTags.has(n.localName))return null;
       const e=document.createElementNS(svgNS,n.localName);
       for(const a of n.attributes)if(svgAttrs.has(a.name)&&a.value.length<=5000&&!/[<>;]|url\s*\(|javascript:|data:/i.test(a.value)){e.setAttribute(a.name,a.value);budget-=a.value.length+20}
       if(n.localName==='svg'){
         widgets++;
         for(const k of ['width','height','fill','stroke']){
           const v=st.getPropertyValue(k);
           if(!e.hasAttribute(k)&&good(v)&&v!=='auto')e.setAttribute(k,v==='currentcolor'?st.color:v);
         }
       }
       for(const k of ['fill','stroke'])if((e.getAttribute(k)||'').toLowerCase()==='currentcolor')e.setAttribute(k,st.color);
       for(const ch of children(n)){const v=copy(ch,depth+1);if(v)e.append(v)}
       return e;
     }
     if(n.getAttribute('aria-hidden')==='true'&&!n.matches('[data-turn-key],[data-user-message-bubble],[data-chatgpt-assistant-response],[data-final-response]'))return null;
     if(n.localName==='iframe'){
       try{
         const body=n.contentDocument?.body;
         if(body&&body.childNodes.length){const e=copy(body,depth+1);if(e){widgets++;return e}}
       }catch(_){}
       return null;
     }
     if(n.localName==='canvas'||n.localName==='video'||n.localName==='audio')return null;
     if(n.shadowRoot)widgets++;
     const tag=tags.has(n.tagName)?n.tagName.toLowerCase():'div';
     const e=document.createElement(tag);
     if(tag==='img'){
       const src=n.currentSrc||n.getAttribute('src')||'';
       if(!/^https:\/\//i.test(src)&&!/^data:image\/(?:png|jpeg|webp|gif);base64,/i.test(src))return null;
       if(src.length>60000||src.length>budget)return null;
       e.setAttribute('src',src);e.setAttribute('alt',(n.getAttribute('alt')||'').slice(0,300));e.setAttribute('referrerpolicy','no-referrer');budget-=src.length;return e;
     }
     if(tag==='td'||tag==='th')for(const a of ['colspan','rowspan']){const v=n.getAttribute(a);if(/^\d{1,2}$/.test(v||''))e.setAttribute(a,v)}
     for(const k of props){
       let v=st.getPropertyValue(k);
       if(!good(v))continue;
       if(k==='display'){
         if(!['grid','inline-grid','flex','inline-flex','inline','inline-block','block','table','table-row','table-cell','table-row-group','table-header-group','table-footer-group','list-item','contents'].includes(v))continue;
         if(v.includes('grid')||v.includes('flex'))widgets++;
       }
       if(k==='grid-template-columns'){
         if(!st.display.includes('grid'))continue;
         const columns=v.trim().split(/\s+/);
         if(columns.length<2||columns.length>12||!columns.every(x=>/^\d+(?:\.\d+)?px$/.test(x)))continue;
         v='repeat('+columns.length+',minmax(0,1fr))';
       }
       if(k==='background-color'&&(v==='transparent'||v==='rgba(0, 0, 0, 0)'))continue;
       if((k.startsWith('margin')||k.startsWith('padding')||k.endsWith('-gap')||k==='gap')&&parseFloat(v)===0)continue;
       if(k.startsWith('border')&&k!=='border-radius'){
         const side=k.split('-')[1];if(parseFloat(st.getPropertyValue('border-'+side+'-width'))===0)continue;
       }
       if(k==='border-radius'&&parseFloat(v)===0)continue;
       if(k==='font-size'&&parseFloat(v)>64)v='64px';
       if((k.startsWith('margin')||k.startsWith('padding'))&&parseFloat(v)>48)v='48px';
       if((k.startsWith('margin')||k.startsWith('padding'))&&parseFloat(v)<0)v='0px';
       if(k==='flex-grow'&&v==='0'||k==='flex-shrink'&&v==='1'||k==='grid-column'&&v==='auto'||k==='align-self'&&v==='auto')continue;
       e.style.setProperty(k,v);
     }
     e.style.minWidth='0';e.style.maxWidth='100%';e.style.boxSizing='border-box';
     budget-=e.getAttribute('style')?.length||0;
     for(const ch of children(n)){const v=copy(ch,depth+1);if(v)e.append(v);if(clipped)break}
     if(!e.textContent.trim()&&!e.querySelector('img,hr,br,svg')&&!['hr','br'].includes(tag)&&parseFloat(st.borderBottomWidth)===0)return null;
     return e;
   }
   const modern=manual?modernNodes563():[];
   const selected=modern.length?modern:[...root.querySelectorAll('[data-turn-key],[data-message-author-role],[data-testid^="conversation-turn-"],article[data-turn]')].filter(e=>!e.closest(skip));
   const outer=selected.filter(e=>!selected.some(p=>p!==e&&p.contains(e)));
   const sources=outer.length?outer.slice(-16):[root];
   // Newest complete turn gets the budget first. Never publish a partially
   // cloned turn as a successful rich snapshot.
   for(const n of sources.slice().reverse()){
     const e=copy(n);
     if(clipped)break;
     if(e)holder.prepend(e);
   }
   const html=holder.outerHTML;
   return holder.textContent.trim()&&html.length<=480000?{html,widgets}:null;
 };
"""
def rich_layout560(w):
    w=once(w," const structured=turns();",RICH_LAYOUT560+" const structured=turns();")
    w=once(w," let rich=tryRich(),richSource=rich?'chrome-rich':'';",r''' let rich='',richSource='';
 if(manual){try{const layout=layoutRich560();if(layout&&layout.html){rich=layout.html;richSource='chrome-layout'}}catch(_){}}
 if(!rich&&!(manual&&conversationRoots563().length)){rich=tryRich();richSource=rich?'chrome-rich':'';}''')
    w=once(w,"len(data['html'].encode('utf-8'))<=220000","len(data['html'].encode('utf-8'))<=650000")
    w=once(w,"if len(json.dumps(data,ensure_ascii=False).encode('utf-8'))>450000:data['html']=''","if len(json.dumps(data,ensure_ascii=False).encode('utf-8'))>900000:data['html']='';data['rich_source']='text-fallback'")
    w=once(w,"    print('ALLSELF_MIRROR_FALLBACK_553_SELFTEST_OK')",r'''    # A styled card larger than the previous byte cap must survive transport.
    card='<div style="display:grid;grid-template-columns:repeat(2,minmax(0,1fr))">'+('<p style="font-weight:600">Weather</p>'*7000)+'</div>'
    large=json.dumps(dict(state='chat',marker='',text='Weather',html=card,rich_source='chrome-layout',busy=False))
    with patch.object(web,'manual_target',return_value=t),patch.object(web,'js',return_value=large),patch.object(web,'manual_display_count',return_value=2):
        d=snapshot(manual=True)
        assert d['html']==card and d['rich_source']=='chrome-layout'
    print('ALLSELF_RICH_LAYOUT_560_SELFTEST_OK')
    print('ALLSELF_MIRROR_FALLBACK_553_SELFTEST_OK')''')
    return w
edit('mirror.py',rich_layout560)

def rich_label560(w):
    w=once(w,'((data["html"] as? String ?? "").isEmpty ? " · văn bản Chrome":" · HTML Chrome")',r'''((data["html"] as? String ?? "").isEmpty || data["rich_source"] as? String == "text-fallback" ? " · Văn bản Chrome" : (data["rich_source"] as? String == "chrome-layout" ? " · Rich HTML · bố cục" : (data["rich_source"] as? String == "chrome-semantic" ? " · HTML cơ bản" : " · HTML Chrome")))''')
    return w
edit('main.swift',rich_label560)



# 5.49: use Chrome's observed current message attributes rather than
# guessing roles from old test IDs or localized page headings.
MODERN_TURNS561=r"""
 const conversationRoots563=()=>[...document.querySelectorAll('[data-chatgpt-conversation-selection-target]')];
 const conversationId563=()=>{try{return new URL(route,location.href).pathname.match(/\/c\/([^/]+)\/?$/)?.[1]||''}catch(_){return ''}};
 const modernRoot563=()=>{
   const id=conversationId563();if(!id)return null;
   const matching=conversationRoots563().filter(e=>e.getAttribute('data-chatgpt-conversation-selection-target')===id);
   if(matching.length===1)return matching[0];
   const visible=matching.filter(e=>!e.closest('[hidden],[inert],[aria-hidden=true]')&&e.getClientRects().length>0&&getComputedStyle(e).display!=='none');
   return visible.length===1?visible[0]:null;
 };
 const modernNodes563=()=>{
   const root=modernRoot563();if(!root)return [];
   return [...root.querySelectorAll('[data-user-message-bubble],[data-chatgpt-assistant-response]')].filter(e=>e.closest('[data-chatgpt-conversation-selection-target]')===root&&!e.closest('nav,aside,form,[hidden],[inert],[data-open="false"]')&&getComputedStyle(e).display!=='none');
 };
 const modernTurns561=()=>{
   const all=modernNodes563();
   const usable=all;
   return usable.filter(e=>!usable.some(p=>p!==e&&p.contains(e))).map(e=>{
     const user=e.hasAttribute('data-user-message-bubble');
     const parent=e.closest('[data-turn-key]');
     const key=parent?.getAttribute('data-turn-key')||'';
     return {role:user?'user':'assistant',key,text:(e.innerText||e.textContent||'').trim()};
   }).filter(e=>e.text);
 };
"""
def modern_web561(w):
    a=w.index('LABEL_RECEIPT_478_JS=r"""')
    b=w.index('def label_probe478(',a)
    part=w[a:b]
    part=once(part,"const root=scope();if(!root)return '{}';",MODERN_TURNS561+"""
const root=scope()||document.querySelector('main,[role=main]');if(!root)return '{}';""")
    part=once(part,"return JSON.stringify({empty,roleless,rendered:",r'''const modernUsers=modernTurns561().filter(x=>x.role==='user');
 const norm561=x=>String(x??'').replace(/[\u200B-\u200D\uFEFF]/g,'').replace(/\s+/g,' ').trim();
 const matches561=x=>!names.length&&norm561(prompt)!==''&&norm561(x.text)===norm561(prompt);
 const modern={users:modernUsers.length,count:modernUsers.filter(matches561).length,latest:!!modernUsers.length&&matches561(modernUsers.at(-1))};
 if(conversationRoots563().length)return JSON.stringify({empty,modern});
 if(document.querySelector('[data-user-message-bubble],[data-chatgpt-assistant-response]'))return '{}';
 return JSON.stringify({empty,roleless,modern,rendered:''')
    w=w[:a]+part+w[b:]
    w=once(w,"for source in ('rendered','walked','fallback'):\n        x=data.get(source,{})","for source in ('rendered','walked','fallback','modern'):\n        x=data.get(source,{})")
    w=once(w,"for source in ('walked','rendered','fallback'):\n        if source in ('rendered','fallback')","for source in ('modern','walked','rendered','fallback'):\n        if source in ('rendered','fallback')")
    # Expired attempts must not block a new message indefinitely. Only clear
    # the active receipt after the final verification window, not the draft.
    w=once(w,"        log('Chưa xác minh được lượt gửi trong thời hạn; giữ journal, không bấm gửi lại tự động.')",r'''        if load(pending,{}).get('attempt')==rec.get('attempt'):
            pending.unlink(missing_ok=True)
        log('Hết thời hạn xác minh; đã dọn journal gửi cũ, không tự gửi lại.')''')
    w=once(w,"    print('ALLSELF_ROLELESS_RECEIPT_557_SELFTEST_OK')",r'''    assert label_delta478(dict(modern=dict(count=2,latest=True)),{'modern':1})
    assert not label_delta478(dict(modern=dict(count=1,latest=True)),{'modern':1})
    print('ALLSELF_MODERN_TURN_561_SELFTEST_OK')
    print('ALLSELF_ROLELESS_RECEIPT_557_SELFTEST_OK')''')
    return w
edit('web.py',modern_web561)

def modern_mirror561(w):
    w=once(w," const structured=turns();",MODERN_TURNS561+" const structured=turns();")
    w=once(w," let rich='',richSource='';",r''' const scoped563=manual&&conversationRoots563().length>0;
 if(scoped563){
   const root563=modernRoot563(),modern=modernTurns561();
   if(!root563||!modern.length)return out('route_changed',{reason:'conversation-dom-not-ready'});
   text=modern.slice(-24).map(p=>(p.role==='user'?'Bạn đã nói':'ChatGPT đã nói')+'\n'+p.text).join('\n\n');
   mode='modern-turns';
 }else if(manual&&document.querySelector('[data-user-message-bubble],[data-chatgpt-assistant-response]')){
   return out('route_changed',{reason:'conversation-dom-unbound'});
 }
 let rich='',richSource='';''')
    return w
edit('mirror.py',modern_mirror561)

def modern_swift561(w):
    w=w.replace('Chưa xác minh tin trước · có thể nhập tin mới; không tự gửi lại','Tin trước chưa xác minh · có thể gửi tin mới')
    w=w.replace('Web sẵn sàng · tin trước chưa xác minh, có thể nhập tin mới','Web sẵn sàng · có thể gửi tin mới')
    w=once(w,'else if rc==0 && last.hasPrefix("Không có tin nhắn chờ xác minh."){self.pendingDraft458=nil}', 'else if rc==0 && last.hasPrefix("Không có tin nhắn chờ xác minh."){self.pendingDraft458=nil;self.nextCheck458=Double.greatestFiniteMagnitude}')
    return w
edit('main.swift',modern_swift561)



# 5.49: selection belongs to the visible Chrome window, not a previous
# receipt, old cached conversation or a window exposed by auto-minimize.
def selection562(w):
    w=once(w,"if not front and not prefer_visible and cached and cached[1] and list(t) in background:","if not front and not prefer_visible and cached and cached[1]:")
    w=once(w,"    if rows and valid(rows[0][0]):","    if len(rows)==1 and valid(rows[0][0]):")
    w=once(w,"            t,next_selection=choose_visible553(front,rows,previous,prefer_visible=show_lease474())",r'''            lease=show_lease474()
            # A background/minimized window may change its active tab during
            # a probe. Keep the exact selected tab if it still exists.
            ids=previous.get('ids') or []
            if not front and not lease and len(ids)==2:
                row=next(((t,mini) for t,mini in rows if t[0]==ids[0]),None)
                if row and row[1] and list(row[0][:2])!=ids:
                    try:
                        old=exact_tab(snapshot_retry(seconds=3),*ids)
                        if old and (visible_route551(old[2]) or visible_home551(old[2])):
                            rows=[(old,mini) if t[0]==ids[0] else (t,mini) for t,mini in rows]
                    except (RuntimeError,sp.TimeoutExpired,ValueError,OSError):pass
            t,next_selection=choose_visible553(front,rows,previous,prefer_visible=lease)
            next_selection=dict(next_selection,front=front)''')
    w=once(w,"            if t and next_selection!=previous:save(path,next_selection)","            if next_selection!=previous:save(path,next_selection)")
    w=once(w,r'''    targets=visibility_targets(snapshot,[p for p in pins if isinstance(p,dict) and not p.get('external_tab')])
    # Preserve auto-hide, but capture the actual active tab first and keep its
    # identity for the mirror after the Chrome window is minimized.
    selected=visible_chat_tab551()
    if selected and selected in snapshot and selected not in targets:targets.append(selected)''',r'''    # Never minimize Chrome while the user is actively selecting a chat.
    # Only hide the same window selected for the mirror, after focus leaves.
    selected=visible_chat_tab551()
    selection=load(ROOT/'mirror-selection-553.json',{})
    if not selected or selection.get('front') is True:return 0
    targets=[selected] if selected in snapshot and list(selected[:2])==selection.get('ids') else []''')
    # Use the same selection for the composer. When an unsupported visible
    # page was explicitly selected, don't redirect a send to a historic tab.
    w=once(w,"    if selected and (manual_home(selected[2]) or manual_route_key(selected[2])):return selected\n    snap=snapshot_retry()",r'''    if selected and (manual_home(selected[2]) or manual_route_key(selected[2])):return selected
    if load(ROOT/'mirror-selection-553.json',{}).get('front') is True:return None
    snap=snapshot_retry()''')
    w=once(w,"            assert keep_hidden()==1\n            assert a.call_args_list==[call(VISIBLE_WINDOWS553,timeout=4),call(HIDE_BATCH,*good,timeout=8)]",r'''            assert keep_hidden()==0
            a.assert_called_once_with(VISIBLE_WINDOWS553,timeout=4)
        # Leaving Chrome hides only the selected window.
        background_wire='0\n'+'\t'.join((*good,'0'))+'\n'+'\t'.join((*other,'0'))
        with patch.object(sp,'run',return_value=sp.CompletedProcess([],0)),patch.object(me,'tabs',return_value=[good,other]),patch.object(me,'apple',side_effect=lambda script,*args,**kwargs: background_wire if script==VISIBLE_WINDOWS553 else '1') as a:
            assert keep_hidden()==1
            assert a.call_args_list==[call(VISIBLE_WINDOWS553,timeout=4),call(HIDE_BATCH,*good,timeout=8)]''')
    w=once(w,"    print('ALLSELF_ACTIVE_TAB_SWITCH_557_SELFTEST_OK')",r'''    # A newly exposed background window not in the old cache must not steal
    # the mirror. An explicit foreground selection still switches normally.
    assert choose_visible553(False,[(other,False),(b,True)],cache)[0]==b
    assert choose_visible553(False,[(a,True),(b,True)],{})[0] is None
    assert choose_visible553(True,[(a,False),(b,True)],cache)[0]==a
    print('ALLSELF_SELECTION_562_SELFTEST_OK')
    print('ALLSELF_ACTIVE_TAB_SWITCH_557_SELFTEST_OK')''')
    # A fresh cache avoids inheriting a wrong conversation from 5.49.
    w=w.replace('mirror-selection-553.json','mirror-selection-562.json')
    return w
edit('web.py',selection562)

def mirror_title562(w):
    w=once(w,"return out('chat',{html:rich,rich_source:richSource,mode,",r'''if(!sameRoute(location.href,route))return out('route_changed');
 return out('chat',{source_url:location.href,source_title:document.title,html:rich,rich_source:richSource,mode,''')
    w=once(w,"    if live_manual and isinstance(data,dict) and data.get('state')=='route_changed':",r'''    if live_manual and isinstance(data,dict) and isinstance(data.get('source_url'),str):
        from urllib.parse import urlsplit
        actual=urlsplit(data['source_url']);expected=urlsplit(t[2])
        if (actual.scheme,actual.netloc,actual.path.rstrip('/'))!=(expected.scheme,expected.netloc,expected.path.rstrip('/')):
            return route_recovery479('URL DOM khác với hội thoại đã chọn')
    if live_manual and isinstance(data,dict) and data.get('state')=='route_changed':''')
    w=once(w,"'rich_source':data.get('rich_source',''),","'rich_source':data.get('rich_source',''),'source_title':str(data.get('source_title',''))[:180],")
    return w
edit('mirror.py',mirror_title562)

def swift_title562(w):
    w=once(w,'                if self.mirrorReadOnly552 {self.chatStatus.stringValue += " · Chỉ đồng bộ"}',r'''                if self.mirrorReadOnly552 {self.chatStatus.stringValue += " · Chỉ đồng bộ"}
                if let title=data["source_title"] as? String,!title.isEmpty {
                    self.chatStatus.stringValue += " · "+title
                }
                self.chatStatus.toolTip=route''')
    return w
edit('main.swift',swift_title562)



# 5.49: no global HTML fallback once the page uses conversation-keyed roots.
# Source URL and title alone cannot prove that cached sibling DOM belongs
# to the active chat.
def conversation_bound563(w):
    w=once(w,"if(manual&&!rich){try{rich=semanticRich555();if(rich)richSource='chrome-semantic'}catch(_){}}","if(manual&&!rich&&!scoped563){try{rich=semanticRich555();if(rich)richSource='chrome-semantic'}catch(_){}}")
    w=once(w,"return out('chat',{source_url:location.href,source_title:document.title,html:rich,", "return out('chat',{source_url:location.href,source_title:document.title,source_conversation:scoped563?conversationId563():'',html:rich,")
    w=once(w,"    if live_manual and isinstance(data,dict) and isinstance(data.get('source_url'),str):",r'''    if live_manual and isinstance(data,dict) and data.get('source_conversation'):
        if data['source_conversation']!=web.manual_route_key(t[2]):
            return route_recovery479('DOM conversation ID khác URL')
    if live_manual and isinstance(data,dict) and isinstance(data.get('source_url'),str):''')
    w=once(w,"    print('ALLSELF_RICH_LAYOUT_560_SELFTEST_OK')",r'''    # Two conversation roots in one Chrome document: title and URL alone
    # are insufficient. The actual JS selector must pick only the right ID.
    import shutil
    if shutil.which('node'):
        js_fixture=r"""const assert=require('assert');
const route='https://chatgpt.com/g/g-p-demo/c/right';
const location={href:route};
const root=id=>({getAttribute:()=>id,closest:()=>null,getClientRects:()=>[1]});
const wrong=root('wrong'),right=root('right');
let roots=[wrong,right];
const document={querySelectorAll:()=>roots};
const getComputedStyle=()=>({display:'block'});
"""
        js_fixture+= '''+repr(MODERN_TURNS561)+r'''
        js_fixture+=r"""
assert.strictEqual(modernRoot563(),right);
roots=[wrong];assert.strictEqual(modernRoot563(),null);
roots=[wrong,right,right];assert.strictEqual(modernRoot563(),null);
"""
        sp.run(['node','-e',js_fixture],check=True,capture_output=True,text=True,timeout=15)
    print('ALLSELF_CONVERSATION_BOUND_563_SELFTEST_OK')
    print('ALLSELF_RICH_LAYOUT_560_SELFTEST_OK')''')
    return w
edit('mirror.py',conversation_bound563)



# 5.49: All Self Web only — shared local Chrome DOM bridge.
CHROME_BRIDGE_564_JS=r"""
 // All Self Web local Chrome Bridge ABI 1. No network or account access.
 const chromeBridge564=(expected)=>{
   const q=(s,r=document)=>[...r.querySelectorAll(s)];
   const rootSel='[data-chatgpt-conversation-selection-target]', activity='[data-request-input-activity-root]';
   const roots=q(rootSel), all=q('[data-composer-markdown]');
   if(!roots.length&&!all.length&&!document.querySelector('[data-user-message-bubble],[data-chatgpt-assistant-response]'))return null;
   const fail=()=>({valid:false,home:false,root:null,editor:null,form:null,busy:true,turns:[],sendControls:[],stopControls:[],hasAttachments:false,menuOpen:true,state:()=>({abi:1,valid:false,busy:true}),receipt:()=>({bridge564:{valid:false},modern:{count:0,latest:false,users:0,ids:[],latestId:''}}),evidence:()=>({valid:false})});
   let a,b;try{a=new URL(location.href);b=new URL(expected,a.href)}catch(_){return fail()}
   const path=u=>u.pathname.replace(/\/$/,'')||'/';
   if(a.protocol!=='https:'||!['chatgpt.com','chat.openai.com'].includes(a.hostname)||a.origin!==b.origin||path(a)!==path(b))return fail();
   const conversation=path(b).match(/\/c\/([A-Za-z0-9_-]+)$/)?.[1]||'';
   const rendered=e=>!!e&&!e.closest('[hidden],[inert],[aria-hidden="true"]')&&e.getClientRects().length>0&&getComputedStyle(e).display!=='none'&&getComputedStyle(e).visibility!=='hidden';
   const eligible=e=>rendered(e)&&!e.closest('[data-floating-chat-surface],nav,aside,[role="dialog"],[data-turn-key]')&&(e.isContentEditable||e.tagName==='TEXTAREA')&&!!e.closest('form[data-chatgpt-composer]');
   const active=all.filter(eligible);
   let root=null,editor=null,home=false;
   if(conversation){
     const matching=roots.filter(e=>e.getAttribute('data-chatgpt-conversation-selection-target')===conversation&&!e.closest('[data-floating-chat-surface]'));
     const scoped=matching.filter(e=>e.closest(activity)&&active.some(ed=>ed.closest(activity)===e.closest(activity)));
     if(scoped.length===1)root=scoped[0];else if(matching.length===1)root=matching[0];
     if(!root||!root.closest(activity))return fail();
     const eds=active.filter(e=>e.closest(activity)===root.closest(activity));
     if(eds.length===1)editor=eds[0];
   }else{
     if(!/^(\/|\/g\/[A-Za-z0-9_-]+\/project)$/.test(path(b))||active.length!==1)return fail();
     editor=active[0];const host=editor.closest(activity);
     const local=host?roots.filter(e=>e.closest(activity)===host):[];
     if(local.length>1||local.some(e=>q('[data-turn-key]',e).length))return fail();
     home=true;
   }
   const form=editor?.closest('form[data-chatgpt-composer]')||null;
   const clean=s=>String(s??'').replace(/[\u200B-\u200D\uFEFF]/g,'').replace(/\s+/g,' ').trim();
   const text=e=>String(e?.innerText||e?.textContent||'');
   const owned=(sel,r=root)=>r?q(sel,r).filter(e=>e.closest(rootSel)===root):[];
   const turns=owned('[data-turn-key]').filter(e=>!e.parentElement?.closest('[data-turn-key]'));
   const records=new Map();
   for(const t of turns){
     for(const n of owned('[data-accepted-prompt-id]',t)){
       if(n.closest('[data-turn-key]')!==t)continue;
       const id=n.getAttribute('data-accepted-prompt-id');if(!id||id.length>180)continue;
       const bubbles=(n.matches('[data-user-message-bubble]')?[n]:owned('[data-user-message-bubble]',n)).filter(e=>e.closest('[data-accepted-prompt-id]')===n&&!e.parentElement?.closest('[data-user-message-bubble]'));
       const texts=[...new Set(bubbles.map(e=>clean(text(e))).filter(Boolean))];
       if(records.has(id)){const old=records.get(id);if(old.texts.length&&texts.length&&JSON.stringify(old.texts)!==JSON.stringify(texts))return fail();if(!old.texts.length)old.texts=texts;continue}
       records.set(id,{id,texts});
     }
   }
   const users=[...records.values()],latest=users.at(-1),lastTurn=turns.at(-1);
   const label=e=>clean(e.getAttribute('aria-label')||e.getAttribute('title'));
   const enabled=e=>!e.disabled&&e.getAttribute('aria-disabled')!=='true'&&!e.closest('fieldset[disabled]');
   const controls=form?q('button',form).filter(rendered):[];
   const sendControls=controls.filter(e=>enabled(e)&&(e.matches('button[type="submit"],[data-testid="send-button"]')||/^(gửi(?: tin nhắn| lời nhắc)?|send(?: message| prompt)?)$/iu.test(label(e))));
   const stops=controls.filter(e=>e.matches('[data-testid="stop-button"],[data-testid="stop-generating-button"]')||/^(ngừng|dừng(?: tạo| phản hồi| trả lời)?|stop(?: generating| response)?)$/iu.test(label(e)));
   const stopControls=stops.filter(enabled);
   const stateOf=t=>t?.querySelector('[data-talvt-turn-state]')?.getAttribute('data-talvt-turn-state')||'';
   const live=lastTurn?owned('[data-live-response-surface]',lastTurn).some(rendered):false;
   const finalBodies=lastTurn?owned('[data-chatgpt-assistant-response][data-final-response] [data-response-body]',lastTurn).filter(e=>clean(text(e))):[];
   const busy=!!stops.length||live||stateOf(lastTurn)==='in_progress';
   const draft=editor?!!clean(editor.value??editor.innerText??editor.textContent):null;
   const attach=form?.querySelector('[data-composer-attachments]');
   const hasAttachments=!!(attach&&((clean(text(attach))&&rendered(attach))||q('button,img,[role="progressbar"],[data-testid*="file"],[aria-label]',attach).some(rendered)))||controls.some(e=>/^(?:remove|delete|xóa|gỡ|bỏ) (?:an? )?(?:file|attachment|image|tệp|ảnh|văn bản)(?:\s|$)/iu.test(label(e)));
   const menus=q('[role="menu"],[role="listbox"],[role="dialog"],[data-radix-menu-content],[data-radix-popover-content]').filter(rendered);
   const state=()=>({abi:1,valid:true,home,composer:!!editor,draft,hasAttachments,busy,turnState:stateOf(lastTurn),live,finalCandidate:!!form&&!busy&&stateOf(lastTurn)==='complete'&&finalBodies.length>0,canSend:sendControls.length===1&&!busy,canStop:stopControls.length===1,menuOpen:menus.length>0,acceptedCount:users.length,inputs:form?q('input[type="file"]',form).map(e=>({accept:e.accept||'',multiple:!!e.multiple})):[],controls:{add:controls.some(e=>e.getAttribute('data-composer-navigation-target')==='add-context'),model:controls.some(e=>e.getAttribute('data-composer-navigation-target')==='reasoning'),voice:controls.some(e=>e.hasAttribute('data-composer-voice-start')),dictation:controls.some(e=>e.hasAttribute('data-dictation-button'))}});
   const evidence=()=>({valid:true,home,ids:users.map(u=>u.id),latestId:latest?.id||'',latestTexts:(latest?.texts||[]).filter(t=>t.length<=65536)});
   const receipt=prompt=>{const needle=clean(prompt),matches=u=>!!needle&&u.texts.includes(needle);return {empty:draft===false,bridge564:{valid:true,home},modern:{count:users.filter(matches).length,latest:!!latest&&matches(latest),users:users.length,ids:users.map(u=>u.id),latestId:latest?.id||''}};};
   return {valid:true,home,root,editor,form,turns,busy,sendControls,stopControls,hasAttachments,menuOpen:menus.length>0,state,receipt,evidence};
 };
"""
def chrome_bridge_web564(w):
    w=once(w,'CHAT_TURNS_JS=r"""','CHROME_BRIDGE_564_JS=r"""'+CHROME_BRIDGE_564_JS+'"""\nCHAT_TURNS_JS=CHROME_BRIDGE_564_JS+r"""')
    a=w.index('CHAT_TURNS_JS=CHROME_BRIDGE_564_JS+r"""')
    b=w.index('\n"""',a)
    part=w[a:b]
    old=r''' const generating=()=>[...document.querySelectorAll('button[data-testid="stop-button"],button[aria-label="Stop generating"],button[aria-label="Dừng tạo"],button[aria-label="Dừng phản hồi"]')].some(readable);'''
    part=once(part,old,r''' const generating=()=>{const b=chromeBridge564(location.href);return b?(!b.valid||b.busy):[...document.querySelectorAll('button[data-testid="stop-button"],button[aria-label="Stop generating"],button[aria-label="Dừng tạo"],button[aria-label="Dừng phản hồi"],button[aria-label="Ngừng"]')].some(readable);};''')
    w=w[:a]+part+w[b:]
    a=w.index("TEST_SEND_JS=r'''")
    b=w.index('def test_submit(',a)
    part=w[a:b]
    part=once(part," if(location.href!==route)return 'WRONG_ROUTE';"," if(location.href!==route)return 'WRONG_ROUTE';\n"+CHROME_BRIDGE_564_JS+"\n const bridge=chromeBridge564(route);\n if(bridge&&(!bridge.valid||!bridge.editor||!bridge.form))return 'EDITOR_UNKNOWN';")
    part=once(part,r''' if(one('[role=dialog], [role=menu], button[data-testid="stop-button"],button[aria-label="Stop generating"],button[aria-label="Dừng tạo"]').length||(!manual&&one('main [data-message-author-role]').length))return 'NOT_EMPTY';
 let editors=one('#prompt-textarea');''',r''' if(bridge?(bridge.busy||bridge.menuOpen||(!manual&&bridge.turns.length)): (one('[role=dialog], [role=menu], button[data-testid="stop-button"],button[aria-label="Stop generating"],button[aria-label="Dừng tạo"]').length||(!manual&&one('main [data-message-author-role]').length)))return 'NOT_EMPTY';
 let editors=bridge?[bridge.editor]:one('#prompt-textarea');''')
    part=once(part," const form=e.closest('form')||e.parentElement;"," const form=bridge?.form||e.closest('form')||e.parentElement;\n if(bridge?.hasAttachments)return 'DRAFT_PRESENT';")
    part=once(part,r''' const b=one('button[data-testid="send-button"],button[aria-label="Send prompt"],button[aria-label="Gửi lời nhắc"],button[aria-label="Gửi"]');''',r''' const b=bridge?bridge.sendControls:one('button[data-testid="send-button"],button[aria-label="Send prompt"],button[aria-label="Gửi lời nhắc"],button[aria-label="Gửi"]');''')
    w=w[:a]+part+w[b:]
    a=w.index('LABEL_RECEIPT_478_JS=r"""');b=w.index('def label_probe478(',a)
    part=w[a:b]
    part=once(part,"if(!sameRoute(location.href,route))return '{}';","if(!sameRoute(location.href,route))return '{}';\nconst bridge=chromeBridge564(route);if(bridge&&!names.length)return JSON.stringify(bridge.receipt(prompt));")
    w=w[:a]+part+w[b:]
    w=once(w,"def label_baseline478(t,prompt,names):\n    data=label_probe478(t,prompt,names);base={}","""def chrome_bridge_state564(t):
    # Local API; transport is still the existing window/tab/route executor.
    try:
        source='(()=>{'+CHROME_BRIDGE_564_JS+';const b=chromeBridge564('+json.dumps(t[2])+');return JSON.stringify(b?b.state():{abi:1,legacy:true});})()'
        data=json.loads(js(t,source))
        return data if isinstance(data,dict) else {}
    except (RuntimeError,OSError,ValueError,sp.TimeoutExpired,TypeError,AttributeError):return {}

def label_baseline478(t,prompt,names):
    data=label_probe478(t,prompt,names);base={}
    if not names and 'bridge564' in data:
        bridge=data.get('bridge564',{});modern=data.get('modern',{})
        ids=modern.get('ids')
        if bridge.get('valid') is not True or not isinstance(ids,list) or not all(isinstance(x,str) and x for x in ids) or len(set(ids))!=len(ids):return {'bridge564':False}
        home=bridge.get('home') is True and manual_home(t[2])
        if not ids and not home:return {'bridge564':False}
        return {'bridge564':True,'modern_ids564':ids,'modern_home564':home}""")
    w=once(w,"def label_delta478(data,base):\n    if not isinstance(data,dict) or not isinstance(base,dict):return False",'''def label_delta478(data,base):
    if not isinstance(data,dict) or not isinstance(base,dict):return False
    if 'bridge564' in base:
        if base.get('bridge564') is not True or data.get('bridge564',{}).get('valid') is not True:return False
        m=data.get('modern',{});before=base.get('modern_ids564');after=m.get('ids');latest=m.get('latestId')
        if not isinstance(before,list) or not isinstance(after,list) or not after or not latest or m.get('latest') is not True:return False
        if not all(isinstance(x,str) and x for x in before+after) or len(set(before))!=len(before) or len(set(after))!=len(after):return False
        if latest!=after[-1] or latest in before:return False
        if before:return before[-1] in after[:-1]
        return base.get('modern_home564') is True''')
    w=once(w,"    if mirror_verified558(t,rec):return True\n    if label_receipt478(t,rec):return True","    if 'bridge564' in (rec.get('label_baseline478') or {}):return mirror_verified558(t,rec) or label_receipt478(t,rec)\n    if mirror_verified558(t,rec):return True\n    if label_receipt478(t,rec):return True")
    w=once(w,"    counts=[base[k] for k in ('rendered','walked','fallback','roleless') if type(base.get(k)) is int and base[k]>=0]",r'''    if 'bridge564' in base:
        raw=data.get('bridge_receipt564')
        if names or not isinstance(raw,dict):return None
        needle=' '.join(re.sub(r'[\u200b-\u200d\ufeff]','',prompt).split())
        modern={'ids':raw.get('ids'),'latestId':raw.get('latestId'),'latest':bool(needle and needle in (raw.get('latestTexts') or []))}
        if not label_delta478({'bridge564':raw,'modern':modern},base):return None
        return dict(attempt=attempt,wid=str(t[0]),tid=str(t[1]),route=t[2],prompt=prompt,files=names,submitted_at=rec.get('submitted_at558',0))
    counts=[base[k] for k in ('rendered','walked','fallback','roleless') if type(base.get(k)) is int and base[k]>=0]''')
    w=once(w,"    print('ALLSELF_MODERN_TURN_561_SELFTEST_OK')",r'''    base564={'bridge564':True,'modern_ids564':['old'],'modern_home564':False}
    data564=dict(empty=False,bridge564={'valid':True},modern={'ids':['old','new'],'latestId':'new','latest':True})
    assert label_delta478(data564,base564)
    assert not label_delta478(dict(data564,modern={'ids':['old'],'latestId':'old','latest':True}),base564)
    assert not label_delta478(dict(data564,modern={'ids':['new'],'latestId':'new','latest':True}),base564)
    assert not label_delta478(dict(data564,bridge564={'valid':False}),base564)
    assert not label_delta478(data564,{'bridge564':False})
    assert label_delta478(dict(data564,modern={'ids':['new'],'latestId':'new','latest':True}),{'bridge564':True,'modern_ids564':[],'modern_home564':True})
    assert not label_delta478(data564,{'bridge564':True,'modern_ids564':['old','new'],'modern_home564':False})
    print('ALLSELF_CHROME_BRIDGE_564_RECEIPT_SELFTEST_OK')
    print('ALLSELF_MODERN_TURN_561_SELFTEST_OK')''')
    return w
edit('web.py',chrome_bridge_web564)

def chrome_bridge_mirror564(w):
    # One snapshot for root selection, busy state and receipt evidence.
    a=w.index(' const modernRoot563=()=>{')
    b=w.index(' const modernNodes563=()=>{',a)
    part=w[a:b]
    part=once(part,' const modernRoot563=()=>{',' const modernBridge564=typeof chromeBridge564==="function"?chromeBridge564(route):null;\n const modernRoot563=()=>{\n   if(modernBridge564)return modernBridge564.valid?modernBridge564.root:null;')
    w=w[:a]+part+w[b:]
    w=once(w,"return out('chat',{source_url:location.href,source_title:document.title,source_conversation:","return out('chat',{bridge_receipt564:modernBridge564?.evidence()||null,source_url:location.href,source_title:document.title,source_conversation:")
    w=once(w,"'source_title':str(data.get('source_title',''))[:180],","'source_title':str(data.get('source_title',''))[:180],'bridge_receipt564':data.get('bridge_receipt564'),")
    return w
edit('mirror.py',chrome_bridge_mirror564)


packed=io.BytesIO()
with zipfile.ZipFile(packed,'w') as z:
    for i,data in entries.values():z.writestr(i,data)
b=packed.getvalue();s=s[:m.start(1)]+base64.b64encode(b).decode()+s[m.end(1):]
s=once(s,digest,hashlib.sha256(b).hexdigest())
s=s.replace('4.57','5.49').replace('allself-457.','allself-549.').replace('INSTALLER_457_SELFTEST_OK','INSTALLER_549_SELFTEST_OK').replace('INSTALL_457_OK','INSTALL_549_OK').replace("'CFBundleVersion':'457'","'CFBundleVersion':'549'")
fd,tmp=tempfile.mkstemp(prefix='.allself549-',dir=out.parent)
try:
    with os.fdopen(fd,'w',encoding='utf-8') as f:f.write(s)
    os.chmod(tmp,0o700);os.replace(tmp,out)
finally:
    if os.path.exists(tmp):os.unlink(tmp)
print('Đã tạo:',out)
PY
/bin/bash -n "$out"
if [ "${GITHUB_ACTIONS:-false}" = true ] || [ "${ALLSELF_INSTALL_SELFTEST:-0}" = 1 ]; then
  /bin/bash "$out" --selftest
fi
if [ "${2:-}" = --build-only ]; then exit 0; fi
if [ "$(uname -s)" != Darwin ]; then exit 0; fi
exec /bin/bash "$out"
