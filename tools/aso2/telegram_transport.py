"""ASO2 Telegram transport: extracted from All Self module 1.0.36 (65c18e4ebb2ba6c000e9be529d7b32be7b331cd1).
Only private bot transport and RTMP command parsing; no browser or AI dispatcher."""
import os, sys, json, time, re, urllib.request, urllib.error, pathlib, tempfile, contextlib, fcntl, signal, ssl, socket, errno
import certifi
os.umask(0o077)
TOKEN = re.compile(r'^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$')
# Telegram's native slash-command menu. All actions remain owner-gated in Swift.
COMMANDS = [
    ("start","Mở ASO2"),
    ("pair","Ghép đôi với Mac"),
    ("menu","Hiện bàn phím điều khiển"),
    ("launcher","Cập nhật menu Telegram riêng"),
    ("help","Hướng dẫn"),
    ("h","Hướng dẫn nhanh"),
    ("status","Trạng thái ASO2"),
    ("s","Trạng thái nhanh"),
    ("rtmp","Bắt đầu phát RTMP"),
    ("rtmp5","Phát 5 phút"),
    ("rtmp10","Phát 10 phút"),
    ("rtmpoff","Dừng phát"),
    ("rtmptest","Test màu 60 giây"),
    ("rtmpstatus","Trạng thái phát"),
    ("rtmpview","Mở kênh LIVE"),
    ("rtmp480","Phát 480p"),
    ("rtmp720","Phát 720p"),
    ("rtmp1080","Phát 1080p"),
    ("rtmpfps15","Phát 15 FPS"),
    ("rtmpfps30","Phát 30 FPS"),
    ("rtmpfps60","Phát 60 FPS"),
    ("rtmpsw","Phát bằng CPU"),
    ("rtmphw","Phát bằng GPU"),
    ("rtmpdiag","Chẩn đoán RTMP"),
    ("version","Phiên bản ASO2"),
    ("hide","Ẩn bàn phím"),
]
DEFAULT_LAUNCHER = {
    'abi':1, 'version':'1.0.0',
    'commands':[{'command':c,'description':d} for c,d in COMMANDS],
    'keyboard':[
        ['/s','/h','/launcher'],
        ['/rtmp','/rtmp5','/rtmpoff'],
        ['/rtmpstatus','/rtmptest','/rtmpview'],
        ['/rtmp480','/rtmp720','/rtmp1080'],
        ['/rtmpfps15','/rtmpfps30','/rtmpfps60'],
        ['/rtmpsw','/rtmphw','/rtmpdiag'],
        ['/menu','/hide']
    ]
}
ALLOWED_COMMANDS = frozenset(c for c,_ in COMMANDS)
def launcher_version(v):
    if not isinstance(v,str) or not re.fullmatch(r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}',v):
        raise ValueError('launcher version')
    return tuple(map(int,v.split('.')))
def validate_launcher(d):
    if not isinstance(d,dict) or type(d.get('abi')) is not int or d['abi']!=1:
        raise ValueError('launcher ABI')
    launcher_version(d.get('version'))
    commands=d.get('commands'); rows=d.get('keyboard')
    if not isinstance(commands,list) or not 1<=len(commands)<=100 or not isinstance(rows,list) or not 1<=len(rows)<=12:
        raise ValueError('launcher layout')
    clean=[]; seen=set()
    for c in commands:
        if not isinstance(c,dict):raise ValueError('command')
        name=c.get('command');desc=c.get('description')
        if not isinstance(name,str) or name not in ALLOWED_COMMANDS or name in seen or not isinstance(desc,str) or not 1<=len(desc)<=256:
            raise ValueError('command')
        clean.append({'command':name,'description':desc});seen.add(name)
    if not {'start','pair','menu','launcher','hide','rtmpoff'}<=seen:raise ValueError('required commands')
    keys=[]
    for row in rows:
        if not isinstance(row,list) or not 1<=len(row)<=4:raise ValueError('row')
        if any(not isinstance(k,str) or not k.startswith('/') or k[1:] not in seen for k in row):raise ValueError('key')
        keys.append(list(row))
    if '/launcher' not in {k for row in keys for k in row}:raise ValueError('launcher key')
    return {'abi':1,'version':d['version'],'commands':clean,'keyboard':keys}
def command_payload(d=None):
    return {'commands':(d or DEFAULT_LAUNCHER)['commands']}
def launcher_menu(d,uid,prefix='ASO2 · Điều khiển RTMP'):
    return {'chat_id':uid,'text':prefix+'\nLauncher '+d['version']+'\nChọn lệnh để điều khiển. /rtmpoff để dừng.',
            'reply_markup':{'keyboard':[[{'text':k} for k in row] for row in d['keyboard']],
                            'resize_keyboard':True,'is_persistent':True}}
def load_launcher(root):
    try:
        d=validate_launcher(read(root/'launcher.json'))
        if launcher_version(d['version'])>=launcher_version(DEFAULT_LAUNCHER['version']):return d
    except (ValueError,TypeError):pass
    return validate_launcher(DEFAULT_LAUNCHER)
def remote_launcher():
    # Only HTTPS JSON from the exact remote Git commit. No executable content.
    repo='trisanghy/open-media-player'
    def fetch(url):
        req=urllib.request.Request(url,headers={'User-Agent':'ASO2-Telegram-Launcher','Accept':'application/json','Cache-Control':'no-cache'})
        with OPENER.open(req,timeout=12) as response:
            data=response.read(65537)
        if len(data)>65536:raise ValueError('launcher size')
        return json.loads(data)
    ref=fetch('https://api.github.com/repos/'+repo+'/git/ref/heads/tools/aso2-launcher?ts='+str(int(time.time())))
    obj=ref.get('object',{});sha=obj.get('sha','')
    if ref.get('ref')!='refs/heads/tools/aso2-launcher' or obj.get('type')!='commit' or not re.fullmatch(r'[0-9a-f]{40}',sha):
        raise ValueError('launcher ref')
    return validate_launcher(fetch('https://raw.githubusercontent.com/'+repo+'/'+sha+'/launcher.json'))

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

# The frozen macOS Python runtime cannot rely on a system Python CA path.
# Use the same bundled verified CA store as the RTMP TLS engine.
def make_opener():
    return urllib.request.build_opener(NoRedirect(), urllib.request.HTTPSHandler(
        context=ssl.create_default_context(cafile=certifi.where())))

OPENER=make_opener()

def connection_reason(error):
    # Do not display raw exception strings: URLs can contain the bot token.
    if isinstance(error,urllib.error.URLError):error=error.reason
    if isinstance(error,ssl.SSLCertVerificationError):return 'TLS: không xác minh được chứng chỉ Telegram'
    if isinstance(error,ssl.SSLError):return 'TLS: lỗi bắt tay kết nối Telegram'
    if isinstance(error,socket.gaierror):return 'DNS: không phân giải được api.telegram.org'
    if isinstance(error,TimeoutError):return 'Telegram: kết nối quá thời gian chờ'
    if isinstance(error,ConnectionRefusedError):return 'Telegram: kết nối bị từ chối'
    if isinstance(error,OSError) and error.errno in (errno.ENETUNREACH,errno.EHOSTUNREACH):return 'Telegram: không có đường kết nối mạng'
    if isinstance(error,ValueError):return 'Telegram: phản hồi không đúng định dạng'
    return 'Telegram: lỗi kết nối mạng (kiểm tra Internet hoặc proxy)'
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
            reason=http_reason529(e)
            if e.code in (401,404):reason='Token không hợp lệ hoặc đã bị thu hồi'
            elif e.code==409:reason='Bot đang được ứng dụng khác sử dụng hoặc còn webhook'
            elif e.code==429:reason='Telegram giới hạn yêu cầu; đang thử lại'
            raise BotHTTP529(method,e.code,reason) from None
        except (OSError,ValueError) as e:raise BotError(connection_reason(e)) from None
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
    name=''
    def status(s,ready=False):write(folder/'state.json',{'status':s,'username':name,'ready':ready})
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
        offset=None
        launcher=load_launcher(root)
        commands_ready=False; commands_retry=0.0
        while alive():
            try:
                if offset is None:
                    name=api('getMe').get('username','')
                    if not isinstance(name,str) or not re.fullmatch(r'[A-Za-z0-9_]{5,32}',name):
                        name='';raise BotError('Telegram không trả về username bot hợp lệ')
                    status('Bot @'+name+' · đang kiểm tra nhận lệnh')
                    # Drop stale backlog at session start; never replay a prior stream command.
                    updates=api('getUpdates',{'offset':-1,'timeout':0,'allowed_updates':['message']}) or []
                    offset=max([u['update_id']+1 for u in updates]+[0])
                for p in sorted((folder/'out').glob('*.json'))[:32]:
                    d=read(p)
                    # Consume once before dispatch to avoid duplicate sends after ambiguous HTTP results.
                    p.unlink()
                    if isinstance(d.get('chat_id'),int) and isinstance(d.get('text'),str):
                        if d.get('_aso2_menu') is True:
                            if d['chat_id']==read(root/'settings.json').get('owner'):
                                api('sendMessage',launcher_menu(launcher,d['chat_id'],d['text']))
                        else:
                            api('sendMessage',d)
                updates=api('getUpdates',{'offset':offset,'timeout':2,'allowed_updates':['message']}) or []
                for u in updates:
                    offset=max(offset,u['update_id']+1)
                    event=normalize(u,name)
                    if event is not None:
                        m=event['message']; uid=m['from']['id']
                        owner=read(root/'settings.json').get('owner')
                        if type(owner) is int and uid==owner and m['text']=='/launcher':
                            try:
                                candidate=remote_launcher()
                                if launcher_version(candidate['version'])<launcher_version(launcher['version']):
                                    raise ValueError('launcher downgrade')
                                if candidate['version']==launcher['version'] and candidate!=launcher:
                                    raise ValueError('launcher version unchanged')
                                if not api('setMyCommands',command_payload(candidate)):
                                    raise BotError('menu registration failed')
                                write(root/'launcher.json',candidate)
                                launcher=candidate;commands_ready=True
                                api('sendMessage',launcher_menu(launcher,uid,'Đã cập nhật menu Telegram riêng.'))
                            except (OSError,ValueError,TypeError,AttributeError,BotError):
                                api('sendMessage',{'chat_id':uid,'text':'Chưa cập nhật được Launcher; giữ menu hiện tại '+launcher['version']+'. Thử /launcher lại.'})
                            continue
                        if len(list((folder/'in').glob('*.json')))<128:
                            write(folder/'in'/('%020d.json'%u['update_id']),event)
                status('Bot @'+name+' · đã kết nối',ready=True)
                # Menu registration is independent of receiving/sending messages.
                # Retry on failure without interrupting the polling loop.
                if not commands_ready and time.monotonic() >= commands_retry:
                    commands_retry=time.monotonic()+60
                    try:
                        commands_ready=bool(api('setMyCommands',command_payload(launcher)))
                    except BotError:
                        pass
            except BotError as e:
                status(str(e));time.sleep(3)
    except (OSError,ValueError,BotError) as e:
        if alive():status(str(e) if isinstance(e,BotError) else 'Không khởi động được bot ASO2.')
def selftest():
    d=validate_launcher(DEFAULT_LAUNCHER)
    assert launcher_menu(d,8)['reply_markup']['keyboard'][0][2]['text']=='/launcher'
    assert launcher_version('1.10.0')>launcher_version('1.2.0')
    bad=dict(d,keyboard=[['/exec','/launcher']])
    try:validate_launcher(bad)
    except ValueError:pass
    else:raise AssertionError('unsupported command accepted')
    commands=command_payload(d)['commands']
    assert len(commands)==len({c['command'] for c in commands}) and len(commands)<=100
    assert all(re.fullmatch(r'[a-z0-9_]{1,32}',c['command']) and 1<=len(c['description'])<=256 for c in commands)
    assert {'menu','s','h','rtmp','rtmpoff','rtmptest','rtmpview'} <= {c['command'] for c in commands}
    assert ssl.create_default_context(cafile=certifi.where()).cert_store_stats()['x509_ca']>0
    assert connection_reason(urllib.error.URLError(ssl.SSLCertVerificationError(1,'secret'))) == 'TLS: không xác minh được chứng chỉ Telegram'
    assert connection_reason(urllib.error.URLError(socket.gaierror(-2,'secret'))).startswith('DNS:')
    assert connection_reason(TimeoutError('secret')).startswith('Telegram: kết nối quá')
    assert rtmp_command497('/rtmp1')=='minutes:1'
    assert rtmp_command497('/rtmp 1441')=='minutes:invalid'
    assert rtmp_command497('/rtmpfps60')=='fps60'
    assert rtmp_command497('/send hello') is None
    m={'update_id':1,'message':{'chat':{'type':'private','id':8},'from':{'id':8},'date':time.time(),'text':'/RTMP1@aso2bot'}}
    assert normalize(m,'aso2bot')['aso2_rtmp']=='minutes:1'
    assert normalize(m,'other') is None
    m['message']['chat']['type']='group';assert normalize(m,'aso2bot') is None
    print('ASO2_TELEGRAM_TRANSPORT_SELFTEST_OK')
