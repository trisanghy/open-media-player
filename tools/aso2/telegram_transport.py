"""ASO2 Telegram transport: extracted from All Self module 1.0.36 (65c18e4ebb2ba6c000e9be529d7b32be7b331cd1).
Only private bot transport and RTMP command parsing; no browser or AI dispatcher."""
import os, sys, json, time, re, urllib.request, urllib.error, pathlib, tempfile, contextlib, fcntl, signal
os.umask(0o077)
TOKEN = re.compile(r'^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$')
class BotError(Exception): pass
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

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs): return None

OPENER=urllib.request.build_opener(NoRedirect())
def rtmp_command497(text):
    m=re.fullmatch(r'/rtmp(off|status|480|720|1080|fps15|fps30|fps60|test|hw|sw|auto|diag|view|open)?',text)
    if m:return m[1] or 'start'
    duration=re.fullmatch(r'/rtmp ?([0-9]{1,9})',text)
    if duration:
        n=int(duration[1])
        return 'minutes:'+str(n) if 1<=n<=1440 else 'minutes:invalid'
    return None

class Transport:
    def __init__(self, token):
        if not TOKEN.fullmatch(token):raise BotError('Token không hợp lệ')
        self.token=token
    def api(self,method,params=None):
        request=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/'+method,data=json.dumps(params or {}).encode(),headers={'Content-Type':'application/json'},method='POST')
        try:
            with OPENER.open(request,timeout=18) as r:obj=json.loads(r.read(2000000))
        except urllib.error.HTTPError as e:
            raise BotHTTP529(method,e.code,http_reason529(e)) from None
        except (OSError,ValueError):raise BotError('Không kết nối được Telegram') from None
        if not obj.get('ok'):raise BotError('Telegram từ chối yêu cầu')
        return obj.get('result')

def read(p):
    try:
        if p.is_symlink() or p.stat().st_size>300000:return {}
        return json.loads(p.read_text())
    except (OSError,ValueError):return {}
def write(p,d):
    fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.state-')
    try:
        with os.fdopen(fd,'w') as f:json.dump(d,f,ensure_ascii=False)
        os.replace(tmp,p)
    finally:
        with contextlib.suppress(FileNotFoundError):os.unlink(tmp)
def normalize(u,name):
    m=u.get('message')
    if not isinstance(m,dict):return None
    chat=m.get('chat',{});sender=m.get('from',{});uid=sender.get('id')
    if chat.get('type')!='private' or type(uid) is not int or chat.get('id')!=uid or sender.get('is_bot'):return None
    stamp=m.get('date',0)
    if not isinstance(stamp,(int,float)) or abs(time.time()-stamp)>120:return None
    text=m.get('text')
    if not isinstance(text,str):return None
    match=re.fullmatch(r'/([A-Za-z][A-Za-z0-9_]*)(?:@([A-Za-z0-9_]+))?(\s[\s\S]*)?',text.strip())
    if not match:return None
    command,target,args=match.groups()
    if target and target.lower()!=name.lower():return None
    text='/'+command.lower()+(args or '')
    m=dict(m,text=text)
    return {'update_id':u.get('update_id'),'message':m,'aso2_rtmp':rtmp_command497(text)}
def run(root,folder):
    parent=os.getppid();stopped=False
    def stop(*_):
        nonlocal stopped
        stopped=True
    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)
    def alive():return not stopped and os.getppid()==parent and folder.is_dir()
    def status(s):write(folder/'state.json',{'status':s})
    try:
        lock=open(root/'telegram.lock','a')
        until=time.monotonic()+8
        while alive():
            try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB);break
            except BlockingIOError:
                if time.monotonic()>until:status('Bot ASO2 đã chạy ở tiến trình khác.');return
                time.sleep(.2)
        if not alive():return
        api=Transport(read(root/'settings.json').get('token','')).api
        offset=None;name=''
        while alive():
            try:
                if offset is None:
                    name=api('getMe').get('username','')
                    # Drop stale backlog at session start; never replay a prior stream command.
                    updates=api('getUpdates',{'offset':-1,'timeout':0,'allowed_updates':['message']}) or []
                    offset=max([u['update_id']+1 for u in updates]+[0])
                for p in sorted((folder/'out').glob('*.json'))[:32]:
                    d=read(p)
                    # Consume once before dispatch to avoid duplicate sends after ambiguous HTTP results.
                    p.unlink()
                    if isinstance(d.get('chat_id'),int) and isinstance(d.get('text'),str):
                        api('sendMessage',d)
                updates=api('getUpdates',{'offset':offset,'timeout':2,'allowed_updates':['message']}) or []
                for u in updates:
                    offset=max(offset,u['update_id']+1)
                    event=normalize(u,name)
                    if event is not None and len(list((folder/'in').glob('*.json')))<128:
                        write(folder/'in'/('%020d.json'%u['update_id']),event)
                status('Bot @'+name+' · đã kết nối')
            except BotError as e:
                status(str(e));time.sleep(3)
    except (OSError,ValueError,BotError) as e:
        if alive():status(str(e) if isinstance(e,BotError) else 'Không khởi động được bot ASO2.')
def selftest():
    assert rtmp_command497('/rtmp1')=='minutes:1'
    assert rtmp_command497('/rtmp 1441')=='minutes:invalid'
    assert rtmp_command497('/rtmpfps60')=='fps60'
    assert rtmp_command497('/send hello') is None
    m={'update_id':1,'message':{'chat':{'type':'private','id':8},'from':{'id':8},'date':time.time(),'text':'/RTMP1@aso2bot'}}
    assert normalize(m,'aso2bot')['aso2_rtmp']=='minutes:1'
    assert normalize(m,'other') is None
    m['message']['chat']['type']='group';assert normalize(m,'aso2bot') is None
    print('ASO2_TELEGRAM_TRANSPORT_SELFTEST_OK')
