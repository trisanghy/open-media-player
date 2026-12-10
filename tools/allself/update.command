#!/bin/bash
# All Self Web updater 4.62. Use verified local 4.57 installer; no credentials needed.
set -euo pipefail
umask 077
base=${1:-"$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.57.command"}
out="$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.62.command"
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
    return w.replace('4.57','4.62')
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

# 4.62: manual chat adoption is independent of controller ownership and
# history parsing; all sends still use an exact OMP route and a local receipt.
def patch462(w):
    def once(a,b):
        nonlocal w
        if w.count(a)!=1:raise SystemExit('Không khớp nguồn 4.62: '+a[:150])
        w=w.replace(a,b,1)
    def region(a,b,new):
        nonlocal w
        i=w.index(a);j=w.index(b,i);w=w[:i]+new+'\n\n'+w[j:]
    once("    t=single_tab(snapshot_retry(),j['wid'],j['tid'])\n    if not t:return None\n    if project_home(t[2]):return t if not j.get('chat_key') else None", "    t=exact_tab(snapshot_retry(),j['wid'],j['tid'])\n    if not t:return None\n    if project_home(t[2]):return t if not j.get('chat_key') else None")
    region('def adopt_manual_tab(t):','def manual_tab():','''def adopt_manual_tab(t):
    if not t:return None
    if not (project_home(t[2]) or explicit_omp_chat(t[2])):return None
    # An OMP route can be opened by the user; no ownership or history-count gate.
    # Sending still checks the exact tab/route and waits for a usable composer.
    count=0
    if not project_home(t[2]):
        try:
            observed=manual_status(t,'',-2)
            if str(observed).isdigit():count=min(MANUAL_LIMIT,int(observed))
        except (RuntimeError,sp.TimeoutExpired,ValueError,OSError):pass
    pin=dict(wid=t[0],tid=t[1],external_tab=True,confirmed_turns=count,created=time.time())
    if not project_home(t[2]):pin['chat_key']=manual_route_key(t[2])
    save(ROOT/MANUAL_JOURNAL,pin)
    log(f'Đã kết nối tab OMP hiện có {t[1]} · không yêu cầu quyền sở hữu hoặc số lượt cũ')
    return t''')
    once("                candidate=discover_omp_tab()\n                if candidate and not rec:t=adopt_manual_tab(candidate)\n                elif candidate and rec and list(candidate[:2])==[rec.get('wid'),rec.get('tid')]:t=candidate", "                try:\n                    candidate=discover_omp_tab()\n                    if candidate and not rec:t=adopt_manual_tab(candidate)\n                    elif candidate and rec and list(candidate[:2])==[rec.get('wid'),rec.get('tid')]:t=candidate\n                except (RuntimeError,sp.TimeoutExpired,ValueError,OSError) as e:\n                    log('Không đọc được tab OMP cũ; mở chat mới: '+str(e)[:120]);t=None")
    once("            log('Đã đủ 5 lượt; xóa chat cũ ngay và mở chat mới để gửi.')\n            rotation_cleanup(ROTATION_DELETE,t,delete_before_new)","            if load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'):\n                log('Đủ 5 lượt; giữ hội thoại do người dùng mở và chuyển chat mới.')\n            else:\n                log('Đã đủ 5 lượt; xóa chat cũ ngay và mở chat mới để gửi.')\n                rotation_cleanup(ROTATION_DELETE,t,delete_before_new)")
    once("    if old:archive_before_new(old)\n    elif load(ROOT/ROTATION_ARCHIVE,{}).get('state') in ('PREPARED','CLICK_PENDING'):","    if old and not load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'):archive_before_new(old)\n    elif load(ROOT/ROTATION_ARCHIVE,{}).get('state') in ('PREPARED','CLICK_PENDING'):")
    once("                    rotation_cleanup(ROTATION_ARCHIVE,t,archive_before_new);archive_manual_session('explicit-new-chat')","                    if not load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'):rotation_cleanup(ROTATION_ARCHIVE,t,archive_before_new)\n                    archive_manual_session('explicit-new-chat')")
    once("        if not key or not pin.get('bootstrap') or not pin.get('confirmed_turns'):continue","        if pin.get('external_tab') or not key or not pin.get('bootstrap') or not pin.get('confirmed_turns'):continue")
    once("    # Store new ownership separately; retain all old receipts and reports.\n", "    if not anchor and role=='manual-429':\n        anchor=next((x for x in snapshot if project_home(x[2]) or explicit_omp_chat(x[2])),None)\n    # Store new ownership separately; retain all old receipts and reports.\n")
    once("    if not t:raise RuntimeError('Chưa xác minh được tab mới; giữ nguyên tab và báo cáo')", "    if not t and role=='manual-429':\n        candidates=[x for x in snapshot if x[1] not in before_ids and same_destination(x[2],url)]\n        if len(candidates)==1:t=candidates[0]\n    if not t:raise RuntimeError('Chưa xác minh được tab mới; giữ nguyên tab và báo cáo')")
    once("    prune_other_tabs(t)\n    minimize_owned(t)\n    log('SINGLE_TAB READY: cửa sổ '+t[0]+' / tab '+t[1]+' · chỉ còn 1 tab Chrome')", "    if role!='manual-429':\n        prune_other_tabs(t);minimize_owned(t)\n    elif single_tab(snapshot_retry(),*t[:2]):minimize_owned(t)\n    log('OMP TAB READY: cửa sổ '+t[0]+' / tab '+t[1])")
    once("def wait_composer(t,attempts=8,background=True,overwrite=False):", "def wait_composer(t,attempts=8,background=True,overwrite=False,allow_shared=False):")
    once("            actual=single_tab(snapshot_retry(),*t[:2])\n            if not actual or not project_home(actual[2]):", "            actual=(exact_tab if allow_shared else single_tab)(snapshot_retry(),*t[:2])\n            if not actual or not project_home(actual[2]):")
    for a in ["wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True,overwrite=overwrite)","wait_composer(t,attempts=80,background=True,overwrite=True)","wait_composer(open_window(PROJECT,role='manual-429'),attempts=80,background=True)"]:
        once(a,a[:-1]+',allow_shared=True)')
    # Unknown tab readiness is a pre-submit problem; fall back once, not after a click.
    once("        deadline=time.monotonic()+75\n        for _ in range(100):\n            if time.monotonic()>=deadline:raise RuntimeError('Composer chưa sẵn sàng; chưa gửi tin nhắn.')", "        external=bool(load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'))\n        deadline=time.monotonic()+(12 if external else 75)\n        for _ in range(180):\n            if time.monotonic()>=deadline:\n                if not external:raise RuntimeError('Composer chưa sẵn sàng; chưa gửi tin nhắn.')\n                t=prepare_new_manual('old-composer-unready',overwrite=False);external=False;deadline=time.monotonic()+75")
    once("            if state=='DRAFT_PRESENT':raise RuntimeError('Có tệp đính kèm trong ô chat; không tự xóa tệp')\n            if state=='CLEAR_FAILED':raise RuntimeError('Không xóa được văn bản nháp; chưa gửi')\n            if time.monotonic()>=deadline:raise RuntimeError('Composer chưa sẵn sàng: '+state)","            if state in ('DRAFT_PRESENT','CLEAR_FAILED') and external:\n                t=prepare_new_manual('old-composer-draft',overwrite=False);external=False;deadline=time.monotonic()+75;continue\n            if state=='DRAFT_PRESENT':raise RuntimeError('Có bản nháp khác trong ô chat; không tự xóa')\n            if state=='CLEAR_FAILED':raise RuntimeError('Không xóa được văn bản nháp; chưa gửi')")
    once("    return js(t,TEST_SEND_JS.replace('})(ROUTE,PROMPT,ACTION)','})('+','.join(json.dumps(x) for x in (t[2],prompt,'manual-'+action))+')'))", "    source=TEST_SEND_JS\n    if action=='stage' and load(ROOT/MANUAL_JOURNAL,{}).get('external_tab'):\n        source=source.replace(\"if(value()&&(!manual||action!=='stage'))\",\"if(value())\")\n    return js(t,source.replace('})(ROUTE,PROMPT,ACTION)','})('+','.join(json.dumps(x) for x in (t[2],prompt,'manual-'+action))+')'))")
    once("        with patch.object(me,'manual_status',side_effect=['0','UNKNOWN','3']):\n            assert adopt_manual_tab(t)==t and manual_count(t)==3\n        prune.assert_called_once_with(t)\n        with patch.object(me,'manual_status',return_value='0'),patch.object(me,'prune_other_tabs') as prune:\n            try:adopt_manual_tab(t);raise AssertionError('unknown count adopted')\n            except RuntimeError:pass\n            prune.assert_not_called()\n            assert manual_count(t)==3", "        with patch.object(me,'manual_status',return_value='3'):\n            assert adopt_manual_tab(t)==t and manual_count(t)==3\n        prune.assert_not_called()\n        with patch.object(me,'manual_status',return_value='0'),patch.object(me,'prune_other_tabs') as prune:\n            assert adopt_manual_tab(t)==t and manual_count(t)==0\n            prune.assert_not_called()\n        with patch.object(me,'manual_status',side_effect=RuntimeError('loading')):\n            assert adopt_manual_tab(t)==t and manual_count(t)==0\n        assert load(ROOT/MANUAL_JOURNAL,{})['external_tab']\n        assert adopt_manual_tab(('1','3','https://chatgpt.com/c/unrelated')) is None")
    return w
edit('web.py',patch462)

def adoption_mirror462(w):
    return once(w,"            t=web.single_tab(web.snapshot_retry(),j['wid'],j['tid'])","            t=web.exact_tab(web.snapshot_retry(),j['wid'],j['tid'])")
edit('mirror.py',adoption_mirror462)


packed=io.BytesIO()
with zipfile.ZipFile(packed,'w') as z:
    for i,data in entries.values():z.writestr(i,data)
b=packed.getvalue();s=s[:m.start(1)]+base64.b64encode(b).decode()+s[m.end(1):]
s=once(s,digest,hashlib.sha256(b).hexdigest())
s=s.replace('4.57','4.62').replace('allself-457.','allself-462.').replace('INSTALLER_457_SELFTEST_OK','INSTALLER_462_SELFTEST_OK').replace('INSTALL_457_OK','INSTALL_462_OK').replace("'CFBundleVersion':'457'","'CFBundleVersion':'462'")
fd,tmp=tempfile.mkstemp(prefix='.allself462-',dir=out.parent)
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
