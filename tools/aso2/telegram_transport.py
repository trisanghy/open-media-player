"""ASO2 Telegram transport: extracted from All Self module 1.0.36 (65c18e4ebb2ba6c000e9be529d7b32be7b331cd1).
Only private bot transport and RTMP command parsing; no browser or AI dispatcher."""
import os, sys, json, time, re, urllib.request, urllib.error, pathlib, tempfile, contextlib, fcntl, signal, ssl, socket, errno
import certifi
from media import Media, MEDIA_COMMANDS, live_minutes
os.umask(0o077)
TOKEN = re.compile(r'^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$')
# Telegram's native slash-command menu. All actions remain owner-gated in Swift.
DEFAULT_LAUNCHER = {
    "abi": 2,
    "version": "1.2.0",
    "commands": [
        {
            "command": "start",
            "description": "Mở ASO2"
        },
        {
            "command": "pair",
            "description": "Ghép đôi với Mac"
        },
        {
            "command": "menu",
            "description": "Bảng điều khiển ASO"
        },
        {
            "command": "launcher",
            "description": "Cập nhật menu Telegram riêng"
        },
        {
            "command": "help",
            "description": "Hướng dẫn"
        },
        {
            "command": "h",
            "description": "Hướng dẫn nhanh"
        },
        {
            "command": "status",
            "description": "Trạng thái ASO2"
        },
        {
            "command": "s",
            "description": "Chụp màn hình Mac"
        },
        {
            "command": "rtmp",
            "description": "Phát RTMP không giới hạn"
        },
        {
            "command": "rtmp5",
            "description": "Phát 5 phút"
        },
        {
            "command": "rtmp10",
            "description": "Phát 10 phút"
        },
        {
            "command": "rtmpoff",
            "description": "Dừng phát"
        },
        {
            "command": "rtmptest",
            "description": "Test màu 60 giây"
        },
        {
            "command": "rtmpstatus",
            "description": "Trạng thái phát"
        },
        {
            "command": "rtmpview",
            "description": "Mở kênh LIVE"
        },
        {
            "command": "rtmpp480",
            "description": "Phát 480p"
        },
        {
            "command": "rtmpp720",
            "description": "Phát 720p"
        },
        {
            "command": "rtmpp1080",
            "description": "Phát 1080p"
        },
        {
            "command": "rtmpfps15",
            "description": "Phát 15 FPS"
        },
        {
            "command": "rtmpfps30",
            "description": "Phát 30 FPS"
        },
        {
            "command": "rtmpfps60",
            "description": "Phát 60 FPS"
        },
        {
            "command": "rtmpsw",
            "description": "Phát bằng CPU"
        },
        {
            "command": "rtmphw",
            "description": "Phát bằng GPU"
        },
        {
            "command": "rtmpdiag",
            "description": "Chẩn đoán RTMP"
        },
        {
            "command": "version",
            "description": "Phiên bản ASO2"
        },
        {
            "command": "hide",
            "description": "Ẩn bàn phím"
        },
        {
            "command": "r5",
            "description": "Quay màn hình 5 giây"
        },
        {
            "command": "r15",
            "description": "Quay màn hình 15 giây"
        },
        {
            "command": "r30",
            "description": "Quay màn hình 30 giây"
        },
        {
            "command": "r60",
            "description": "Quay màn hình 60 giây"
        },
        {
            "command": "live",
            "description": "Live ảnh không giới hạn"
        },
        {
            "command": "liveoff",
            "description": "Tắt Live ảnh"
        },
        {
            "command": "livestatus",
            "description": "Trạng thái Live ảnh"
        },
        {
            "command": "livei1",
            "description": "Live ảnh mỗi giây"
        },
        {
            "command": "livei2",
            "description": "Live ảnh mỗi 2 giây"
        },
        {
            "command": "livei5",
            "description": "Live ảnh mỗi 5 giây"
        },
        {
            "command": "livep480",
            "description": "Live ảnh 480p"
        },
        {
            "command": "livep720",
            "description": "Live ảnh 720p"
        },
        {
            "command": "livep1080",
            "description": "Live ảnh 1080p"
        },
        {
            "command": "liveq45",
            "description": "JPEG 45%"
        },
        {
            "command": "liveq65",
            "description": "JPEG 65%"
        },
        {
            "command": "liveq85",
            "description": "JPEG 85%"
        },
        {
            "command": "liveinfo",
            "description": "Bật tắt thông tin Live ảnh"
        },
        {
            "command": "loginon",
            "description": "Mở cùng hệ thống"
        },
        {
            "command": "loginoff",
            "description": "Tắt mở cùng hệ thống"
        },
        {
            "command": "hiddenon",
            "description": "Mở ẩn"
        },
        {
            "command": "hiddenoff",
            "description": "Hiện cửa sổ khi khởi động"
        },
        {
            "command": "settings",
            "description": "Xem cài đặt"
        },
        {
            "command": "updateaso",
            "description": "Cập nhật ASO2"
        },
        {
            "command": "updateaso2",
            "description": "Cập nhật toàn bộ ASO2"
        },
        {
            "command": "reload",
            "description": "Nạp lại menu Telegram"
        },
        {
            "command": "log",
            "description": "Xem chẩn đoán ASO2"
        },
        {
            "command": "quiet",
            "description": "Tắt thông báo tiến độ"
        },
        {
            "command": "unquiet",
            "description": "Bật thông báo tiến độ"
        },
        {
            "command": "rtmpauto",
            "description": "Encoder GPU tự động"
        },
        {
            "command": "rtmp1",
            "description": "Phát RTMP 1 phút"
        },
        {
            "command": "rtmp30",
            "description": "Phát RTMP 30 phút"
        },
        {
            "command": "rtmp60",
            "description": "Phát RTMP 60 phút"
        },
        {
            "command": "rtmp120",
            "description": "Phát RTMP 120 phút"
        },
        {
            "command": "stoplive",
            "description": "Dừng toàn bộ Live ASO2"
        },
        {
            "command": "live1",
            "description": "Live ảnh 1 phút"
        },
        {
            "command": "live2",
            "description": "Live ảnh 2 phút"
        },
        {
            "command": "live5",
            "description": "Live ảnh 5 phút"
        },
        {
            "command": "live10",
            "description": "Live ảnh 10 phút"
        },
        {
            "command": "live30",
            "description": "Live ảnh 30 phút"
        },
        {
            "command": "live60",
            "description": "Live ảnh 60 phút"
        },
        {
            "command": "livem5",
            "description": "Live ảnh 5 phút"
        },
        {
            "command": "livem10",
            "description": "Live ảnh 10 phút"
        },
        {
            "command": "livem30",
            "description": "Live ảnh 30 phút"
        }
    ],
    "groups": {
        "main": [
            [
                [
                    "▶ Bật / xem Live",
                    "rtmpopen"
                ],
                [
                    "⏹ Tắt Live",
                    "stoplive"
                ]
            ],
            [
                [
                    "Trạng thái",
                    "status"
                ],
                [
                    "Chụp / quay",
                    "capture"
                ]
            ],
            [
                [
                    "Live ảnh",
                    "photo"
                ],
                [
                    "RTMP",
                    "rtmpmenu"
                ]
            ],
            [
                [
                    "Nhật ký",
                    "logs"
                ]
            ],
            [
                [
                    "Module Telegram",
                    "modulemenu"
                ],
                [
                    "Hướng dẫn",
                    "h"
                ]
            ],
            [
                [
                    "Cập nhật ASO2",
                    "updateaso"
                ]
            ],
            [
                [
                    "Cài đặt ASO2",
                    "settingsmenu"
                ]
            ]
        ],
        "capture": [
            [
                [
                    "Chụp ảnh",
                    "s"
                ]
            ],
            [
                [
                    "5s",
                    "r5"
                ],
                [
                    "15s",
                    "r15"
                ],
                [
                    "30s",
                    "r30"
                ],
                [
                    "60s",
                    "r60"
                ]
            ]
        ],
        "photo": [
            [
                [
                    "Không giới hạn",
                    "live"
                ],
                [
                    "Thông tin",
                    "livestatus"
                ],
                [
                    "Tắt",
                    "liveoff"
                ]
            ],
            [
                [
                    "5 phút",
                    "livem5"
                ],
                [
                    "10 phút",
                    "livem10"
                ],
                [
                    "30 phút",
                    "livem30"
                ]
            ],
            [
                [
                    "1 giây",
                    "livei1"
                ],
                [
                    "2 giây",
                    "livei2"
                ],
                [
                    "5 giây",
                    "livei5"
                ]
            ],
            [
                [
                    "480p",
                    "livep480"
                ],
                [
                    "720p",
                    "livep720"
                ],
                [
                    "1080p",
                    "livep1080"
                ]
            ],
            [
                [
                    "JPEG 45%",
                    "liveq45"
                ],
                [
                    "65%",
                    "liveq65"
                ],
                [
                    "85%",
                    "liveq85"
                ]
            ],
            [
                [
                    "Bật/tắt info",
                    "liveinfo"
                ]
            ]
        ],
        "rtmpmenu": [
            [
                [
                    "Không giới hạn",
                    "rtmp"
                ],
                [
                    "Trạng thái",
                    "rtmpstatus"
                ],
                [
                    "Tắt",
                    "rtmpoff"
                ]
            ],
            [
                [
                    "480p",
                    "rtmpp480"
                ],
                [
                    "720p",
                    "rtmpp720"
                ],
                [
                    "1080p",
                    "rtmpp1080"
                ]
            ],
            [
                [
                    "15 FPS",
                    "rtmpfps15"
                ],
                [
                    "30 FPS",
                    "rtmpfps30"
                ],
                [
                    "60 FPS",
                    "rtmpfps60"
                ]
            ],
            [
                [
                    "CPU",
                    "rtmpsw"
                ],
                [
                    "GPU",
                    "rtmphw"
                ],
                [
                    "Auto",
                    "rtmpauto"
                ]
            ],
            [
                [
                    "1 phút",
                    "rtmp1"
                ],
                [
                    "5 phút",
                    "rtmp5"
                ],
                [
                    "10 phút",
                    "rtmp10"
                ],
                [
                    "30 phút",
                    "rtmp30"
                ]
            ],
            [
                [
                    "60 phút",
                    "rtmp60"
                ],
                [
                    "120 phút",
                    "rtmp120"
                ],
                [
                    "Test màu",
                    "rtmptest"
                ]
            ],
            [
                [
                    "Chẩn đoán lỗi",
                    "rtmpdiag"
                ],
                [
                    "Mở kênh LIVE",
                    "rtmpview"
                ]
            ]
        ],
        "logs": [
            [
                [
                    "Xem log",
                    "log"
                ]
            ],
            [
                [
                    "Im lặng tiến độ",
                    "quiet"
                ],
                [
                    "Bật tiến độ",
                    "unquiet"
                ]
            ]
        ],
        "modulemenu": [
            [
                [
                    "Phiên bản",
                    "version"
                ],
                [
                    "Cập nhật Launcher",
                    "update"
                ]
            ],
            [
                [
                    "Nạp lại menu",
                    "reload"
                ]
            ],
            [
                [
                    "Cập nhật toàn bộ ASO2",
                    "updateaso"
                ]
            ]
        ],
        "settingsmenu": [
            [
                [
                    "Tự mở: bật",
                    "loginon"
                ],
                [
                    "Tắt",
                    "loginoff"
                ]
            ],
            [
                [
                    "Mở ẩn: bật",
                    "hiddenon"
                ],
                [
                    "Tắt",
                    "hiddenoff"
                ]
            ],
            [
                [
                    "Xem trạng thái",
                    "settings"
                ]
            ]
        ]
    }
}
ALLOWED_COMMANDS = frozenset(c['command'] for c in DEFAULT_LAUNCHER['commands'])
GROUP_ACTIONS = {g:frozenset(a for row in rows for _,a in row) for g,rows in DEFAULT_LAUNCHER['groups'].items()}
TITLES = {'main':'ASO2 · Bảng điều khiển','capture':'Chụp và quay màn hình','photo':'Live ảnh Telegram','rtmpmenu':'RTMP Telegram','logs':'Nhật ký ASO2','modulemenu':'Quản lý module Telegram','settingsmenu':'Cài đặt ASO2'}
def launcher_version(v):
    if not isinstance(v,str) or not re.fullmatch(r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}',v):raise ValueError('launcher version')
    return tuple(map(int,v.split('.')))
def validate_launcher(d):
    if not isinstance(d,dict) or type(d.get('abi')) is not int or d['abi']!=2:raise ValueError('launcher ABI')
    launcher_version(d.get('version'))
    commands=d.get('commands');groups=d.get('groups')
    if not isinstance(commands,list) or not 1<=len(commands)<=100 or not isinstance(groups,dict) or set(groups)!=set(GROUP_ACTIONS):raise ValueError('launcher layout')
    clean=[];seen=set()
    for c in commands:
        if not isinstance(c,dict):raise ValueError('command')
        name=c.get('command');desc=c.get('description')
        if not isinstance(name,str) or name not in ALLOWED_COMMANDS or name in seen or not isinstance(desc,str) or not 1<=len(desc)<=256:raise ValueError('command')
        clean.append({'command':name,'description':desc});seen.add(name)
    if not {'start','pair','menu','launcher','hide','rtmpoff'}<=seen:raise ValueError('required commands')
    result={}
    for group,rows in groups.items():
        if not isinstance(rows,list) or not 1<=len(rows)<=16:raise ValueError('rows')
        result[group]=[]
        for row in rows:
            if not isinstance(row,list) or not 1<=len(row)<=4:raise ValueError('row')
            clean_row=[]
            for item in row:
                if not isinstance(item,list) or len(item)!=2:raise ValueError('button')
                label,action=item
                if not isinstance(label,str) or not 1<=len(label)<=64 or not isinstance(action,str) or action not in GROUP_ACTIONS[group]:raise ValueError('button')
                clean_row.append([label,action])
            result[group].append(clean_row)
    return {'abi':2,'version':d['version'],'commands':clean,'groups':result}
def command_payload(d=None):
    return {'commands':(d or DEFAULT_LAUNCHER)['commands']}
def launcher_menu(d,uid,prefix='',group='main',settings=None):
    settings=settings or {}
    selected={'rtmpp'+str(settings.get('height',720)),'rtmpfps'+str(settings.get('fps',15)),'rtmp'+str(settings.get('encoder','sw'))}
    def button(label,action):
        return {'text':('✓ ' if group=='rtmpmenu' and action in selected else '')+label,'callback_data':'a2:'+group+':'+action}
    rows=[[button(label,action) for label,action in row] for row in d['groups'][group]]
    if group=='main':rows.append([button('Cập nhật Launcher','launcher')])
    else:rows.append([button('← Menu','main')])
    rows.append([button('↻ Làm mới',group)])
    title=TITLES[group]+'\nLauncher '+d['version']
    if group in ('capture','photo'):
        title+='\nCần bật quyền Chụp/quay và Live ảnh trên Mac.'
    if prefix:title=prefix+'\n'+title
    return {'chat_id':uid,'text':title,'reply_markup':{'inline_keyboard':rows},'link_preview_options':{'is_disabled':True}}
def callback_action(u,owner,launcher):
    q=u.get('callback_query')
    if not isinstance(q,dict):return None
    sender=q.get('from',{});m=q.get('message',{});chat=m.get('chat',{})
    if type(owner) is not int or sender.get('id')!=owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=owner:return None
    data=q.get('data');qid=q.get('id');mid=m.get('message_id')
    if not isinstance(data,str) or not isinstance(qid,str) or type(mid) is not int:return None
    parts=data.split(':')
    if len(parts)!=3 or parts[0]!='a2':return None
    _,group,action=parts
    if group not in launcher['groups']:return None
    actions={a for row in launcher['groups'][group] for _,a in row}
    if action not in actions|{group,'main'} and not (group=='main' and action=='launcher'):return None
    return qid,mid,group,action
# Single routing contract used by production callbacks and regression tests.
SWIFT_ACTIONS=frozenset(('status','h','version','settings','loginon','loginoff','hiddenon','hiddenoff','updateaso','updateaso2','stoplive','log','quiet','unquiet'))
def menu_route(group,action,launcher):
    if action in launcher['groups']:return 'group',action
    if action=='launcher' or (group=='modulemenu' and action in ('update','reload')):return 'launcher','/launcher'
    if action in MEDIA_COMMANDS or live_minutes(action) is not None:return 'media','/'+action
    if action in SWIFT_ACTIONS or rtmp_command497('/'+action) is not None:return 'swift','/'+action
    return 'unsupported',action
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
    m=re.fullmatch(r'/rtmp(off|status|p480|p720|p1080|fps15|fps30|fps60|test|hw|sw|auto|diag|view|open)?',text)
    if m:
        action=m[1] or 'start'
        return action[1:] if action in ('p480','p720','p1080') else action
    duration=re.fullmatch(r'/rtmp\s*([0-9]{1,9})',text)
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
        token=read(root/'settings.json').get('token','')
        api=Transport(token).api
        media=Media(root,folder,token,api,OPENER,read,write,alive)
        offset=None
        launcher=load_launcher(root)
        commands_ready=False; commands_retry=0.0
        while alive():
            try:
                if (folder/'stop-media').exists():
                    media.stop(); (folder/'stop-media').unlink(missing_ok=True)
                if offset is None:
                    name=api('getMe').get('username','')
                    if not isinstance(name,str) or not re.fullmatch(r'[A-Za-z0-9_]{5,32}',name):
                        name='';raise BotError('Telegram không trả về username bot hợp lệ')
                    status('Bot @'+name+' · đang kiểm tra nhận lệnh')
                    # Drop stale backlog at session start; never replay a prior stream command.
                    updates=api('getUpdates',{'offset':-1,'timeout':0,'allowed_updates':['message','callback_query']}) or []
                    offset=max([u['update_id']+1 for u in updates]+[0])
                for p in sorted((folder/'out').glob('*.json'))[:32]:
                    d=read(p)
                    # Consume once before dispatch to avoid duplicate sends after ambiguous HTTP results.
                    p.unlink()
                    if isinstance(d.get('chat_id'),int) and isinstance(d.get('text'),str):
                        if d.get('_aso2_menu') is True:
                            if d['chat_id']==read(root/'settings.json').get('owner'):
                                api('sendMessage',launcher_menu(launcher,d['chat_id'],d['text'],settings=read(root/'settings.json')))
                        else:
                            api('sendMessage',d)
                updates=api('getUpdates',{'offset':offset,'timeout':2,'allowed_updates':['message','callback_query']}) or []
                for u in updates:
                    offset=max(offset,u['update_id']+1)
                    owner=read(root/'settings.json').get('owner')
                    if 'callback_query' in u:
                        cb=callback_action(u,owner,launcher)
                        if not cb:
                            q=u.get('callback_query',{})
                            if type(owner) is int and q.get('from',{}).get('id')==owner and q.get('message',{}).get('chat',{}).get('id')==owner and q.get('message',{}).get('chat',{}).get('type')=='private' and isinstance(q.get('id'),str):
                                with contextlib.suppress(BotError):
                                    api('answerCallbackQuery',{'callback_query_id':q['id'],'text':'Menu cũ. Gửi /menu để mở menu mới.'})
                            continue
                        qid,mid,group,action=cb
                        try:api('answerCallbackQuery',{'callback_query_id':qid})
                        except BotError:pass
                        route,value=menu_route(group,action,launcher)
                        if route=='group':
                            params=launcher_menu(launcher,owner,group=value,settings=read(root/'settings.json'))
                            try:api('editMessageText',dict(params,message_id=mid))
                            except BotHTTP529 as e:
                                if e.code!=400:raise
                            continue
                        if route=='unsupported':
                            api('sendMessage',{'chat_id':owner,'text':'Nút cũ không còn hỗ trợ. Gửi /menu để mở bảng điều khiển mới.'})
                            continue
                        text=value
                        u={'update_id':u['update_id'],'message':{'chat':{'type':'private','id':owner},'from':{'id':owner},'date':int(time.time()),'text':text}}
                    event=normalize(u,name)
                    if event is not None:
                        m=event['message']; uid=m['from']['id']
                        owner=read(root/'settings.json').get('owner')
                        if type(owner) is int and uid==owner and m['text']=='/stoplive':
                            media.stop()
                        if type(owner) is int and uid==owner and media.command(uid,m['text'][1:]):
                            continue
                        if type(owner) is int and uid==owner and m['text'] in ('/launcher','/reload','/update'):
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
                                api('sendMessage',launcher_menu(launcher,uid,'Đã cập nhật menu Telegram riêng.',settings=read(root/'settings.json')))
                            except (OSError,ValueError,TypeError,AttributeError,BotError):
                                api('sendMessage',{'chat_id':uid,'text':'Chưa cập nhật được Launcher; giữ menu hiện tại '+launcher['version']+'. Thử /launcher lại.'})
                            continue
                        if len(list((folder/'in').glob('*.json')))<128:
                            write(folder/'in'/('%020d.json'%u['update_id']),event)
                        elif uid==owner:
                            api('sendMessage',{'chat_id':uid,'text':'Hàng đợi ASO2 đang đầy; lệnh chưa được thực hiện. Thử lại.'})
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
    from media import selftest as media_selftest
    media_selftest()
    d=validate_launcher(DEFAULT_LAUNCHER)
    assert launcher_menu(d,8)['reply_markup']['inline_keyboard'][0][0]['text']=='▶ Bật / xem Live'
    assert len(d['groups'])==7 and sum(len(row) for rows in d['groups'].values() for row in rows)==65
    cb={'callback_query':{'id':'q','data':'a2:main:rtmpmenu','from':{'id':8},'message':{'message_id':1,'chat':{'type':'private','id':8}}}}
    assert callback_action(cb,8,d)==('q',1,'main','rtmpmenu') and callback_action(cb,9,d) is None
    tested=0
    for group in d['groups']:
        markup=launcher_menu(d,8,group=group)['reply_markup']['inline_keyboard']
        for row in markup:
            for button in row:
                cb['callback_query']['data']=button['callback_data']
                parsed=callback_action(cb,8,d)
                assert parsed is not None,button
                route,value=menu_route(parsed[2],parsed[3],d)
                assert route in ('group','launcher','media','swift'),button
                assert callback_action(cb,9,d) is None
                tested+=1
    assert menu_route('capture','s',d)==('media','/s')
    assert menu_route('main','stoplive',d)==('swift','/stoplive')
    assert menu_route('modulemenu','update',d)==('launcher','/launcher')
    assert menu_route('main','updateaso',d)==('swift','/updateaso')
    assert menu_route('rtmpmenu','rtmpoff',d)==('swift','/rtmpoff')
    assert menu_route('main','run',d)[0]=='unsupported'
    print('ASO2_ALL_MENU_ROUTES_PASS buttons='+str(tested),flush=True)
    assert launcher_version('1.10.0')>launcher_version('1.2.0')
    bad=dict(d,groups=dict(d['groups'],main=[[['Bad','exec']]]))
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
    assert rtmp_command497('/rtmp')=='start'
    assert rtmp_command497('/rtmp480')=='minutes:480'
    assert rtmp_command497('/rtmpp480')=='480'
    assert rtmp_command497('/rtmp 30')=='minutes:30'
    assert rtmp_command497('/rtmp1')=='minutes:1'
    assert rtmp_command497('/rtmp 1441')=='minutes:invalid'
    assert rtmp_command497('/rtmpfps60')=='fps60'
    assert rtmp_command497('/send hello') is None
    m={'update_id':1,'message':{'chat':{'type':'private','id':8},'from':{'id':8},'date':time.time(),'text':'/RTMP1@aso2bot'}}
    assert normalize(m,'aso2bot')['aso2_rtmp']=='minutes:1'
    assert normalize(m,'other') is None
    m['message']['chat']['type']='group';assert normalize(m,'aso2bot') is None
    print('ASO2_TELEGRAM_TRANSPORT_SELFTEST_OK')
