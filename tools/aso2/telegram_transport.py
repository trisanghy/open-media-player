"""ASO2 Telegram transport: extracted from All Self module 1.0.36 (65c18e4ebb2ba6c000e9be529d7b32be7b331cd1).
Only private bot transport and RTMP command parsing; no browser or AI dispatcher."""
import os, sys, json, time, re, urllib.request, urllib.error, pathlib, tempfile, contextlib, fcntl, signal, ssl, socket, errno
import certifi
from media import Media, MEDIA_COMMANDS, live_minutes
from shared_files import SharedFiles, document_message
from ai_chat import AIChat, plain_text, chat_caption, AlbumRouter, attachment_prompt
os.umask(0o077)
TOKEN = re.compile(r'^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$')
# Telegram's native slash-command menu. All actions remain owner-gated in Swift.
DEFAULT_LAUNCHER = {
    "abi": 2,
    "version": "1.3.0",
    "commands": [
        {
            "command": "menu",
            "description": "Mở bảng điều khiển"
        },
        {
            "command": "live",
            "description": "Live ảnh màn hình"
        },
        {
            "command": "s",
            "description": "Chụp ảnh màn hình"
        },
        {
            "command": "rtmp",
            "description": "Live RTMP"
        },
        {
            "command": "files",
            "description": "Quản lý file"
        },
        {
            "command": "apps",
            "description": "Mở ứng dụng Mac"
        },
        {
            "command": "running",
            "description": "Ứng dụng đang mở"
        },
        {
            "command": "close",
            "description": "Đóng ứng dụng"
        },
        {
            "command": "system",
            "description": "Thông tin hệ thống"
        },
        {
            "command": "awake",
            "description": "Giữ màn hình sáng"
        },
        {
            "command": "settings",
            "description": "Xem cài đặt"
        },
        {
            "command": "status",
            "description": "Trạng thái ASO2"
        },
        {
            "command": "version",
            "description": "Phiên bản ASO2"
        },
        {
            "command": "update",
            "description": "Cập nhật ASO2"
        },
        {
            "command": "launcher",
            "description": "Cập nhật Launcher Telegram"
        },
        {
            "command": "start",
            "description": "Bắt đầu sử dụng ASO2"
        },
        {
            "command": "help",
            "description": "Tất cả lệnh được hỗ trợ"
        }
    ],
    "groups": {
        "main": [
            [
                [
                    "Cập nhật ASO2",
                    "updateaso"
                ]
            ],
            [
                [
                    "Dừng toàn bộ Live",
                    "stoplive"
                ]
            ],
            [
                [
                    "Live ảnh",
                    "live"
                ],
                [
                    "RTMP",
                    "rtmpmenu"
                ]
            ],
            [
                [
                    "Chụp / quay",
                    "capture"
                ],
                [
                    "Trạng thái",
                    "status"
                ]
            ],
            [
                [
                    "Quản lý file",
                    "files"
                ],
                [
                    "Ứng dụng Mac",
                    "apps"
                ]
            ],
            [
                [
                    "Ứng dụng đang mở",
                    "running"
                ],
                [
                    "Đóng ứng dụng",
                    "close"
                ]
            ],
            [
                [
                    "Thông tin hệ thống",
                    "system"
                ]
            ],
            [
                [
                    "Giữ màn hình sáng",
                    "awakemenu"
                ],
                [
                    "Cài đặt",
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
                    "Chẩn đoán lỗi",
                    "rtmpdiag"
                ],
                [
                    "Mở kênh LIVE",
                    "rtmpview"
                ]
            ],
            [
                [
                    "Test màu",
                    "rtmptest"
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
                    "Ảnh tự động · trạng thái",
                    "autocapturestatus"
                ],
                [
                    "Tắt ảnh tự động",
                    "autocaptureoff"
                ]
            ],
            [
                [
                    "Xem trạng thái",
                    "settings"
                ]
            ],
            [
                [
                    "Cập nhật Launcher",
                    "launcher"
                ],
                [
                    "Phiên bản",
                    "version"
                ]
            ],
            [
                [
                    "Chẩn đoán",
                    "log"
                ],
                [
                    "Hướng dẫn",
                    "h"
                ]
            ]
        ],
        "awakemenu": [
            [
                [
                    "15 phút",
                    "awake15"
                ],
                [
                    "30 phút",
                    "awake30"
                ],
                [
                    "60 phút",
                    "awake60"
                ]
            ],
            [
                [
                    "120 phút",
                    "awake120"
                ],
                [
                    "Luôn bật",
                    "awake"
                ]
            ],
            [
                [
                    "Tắt giữ sáng",
                    "awakeoff"
                ],
                [
                    "Trạng thái",
                    "awakestatus"
                ]
            ]
        ]
    }
}
# The manifest is data only. New UI commands can alias installed capabilities;
# never execute code, shell commands, arbitrary paths or internal callback tokens.
TITLES = {'main':'ASO2 · Bảng điều khiển','capture':'Chụp và quay màn hình','photo':'Live ảnh Telegram','rtmpmenu':'RTMP Telegram','settingsmenu':'Cài đặt ASO2','awakemenu':'Giữ màn hình sáng'}
SWIFT_ACTIONS=frozenset(('status','h','help','version','settings','loginon','loginoff','hiddenon','hiddenoff','update','updateaso','updateaso2','install','stoplive','log','quiet','unquiet','apps','running','close','system','autocapturestatus','autocaptureoff','hide','menu','start'))
DIRECT_ACTIONS=frozenset(('launcher','reload','files','put','c','chat','newchat'))
RESERVED_ACTIONS=frozenset(('pair','get','mkdir','delete','rm','mv','cp','rename','appopen','appcloseask','appcloseconfirm','asoconfig','autocapturedelay','rtmpcontrol'))
def capability(action):
    if not isinstance(action,str) or not re.fullmatch(r'[a-z][a-z0-9_]{0,31}',action):return False
    if action in SWIFT_ACTIONS|DIRECT_ACTIONS|MEDIA_COMMANDS:return True
    if live_minutes(action) is not None:return True
    r=rtmp_command497('/'+action)
    if r is not None and r!='minutes:invalid':return True
    if re.fullmatch(r'awake[0-9]{1,4}',action):return 1<=int(action[5:])<=1440
    return action in ('awake','awakeoff','awakestatus')
def launcher_version(v):
    if not isinstance(v,str) or not re.fullmatch(r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}',v):raise ValueError('launcher version')
    return tuple(map(int,v.split('.')))
def validate_launcher(d):
    if not isinstance(d,dict) or type(d.get('abi')) is not int or d['abi']!=2:raise ValueError('launcher ABI')
    launcher_version(d.get('version'))
    commands=d.get('commands');groups=d.get('groups');aliases=d.get('aliases',{});titles=d.get('titles',{})
    if not isinstance(commands,list) or not 1<=len(commands)<=100 or not isinstance(groups,dict) or 'main' not in groups or not 1<=len(groups)<=32:raise ValueError('launcher layout')
    if not isinstance(aliases,dict) or len(aliases)>256 or not isinstance(titles,dict):raise ValueError('launcher extensions')
    for name,target in aliases.items():
        if not isinstance(name,str) or not re.fullmatch(r'[a-z][a-z0-9_]{0,31}',name) or capability(name) or name in RESERVED_ACTIONS or name in TITLES or not capability(target):
            raise ValueError('alias')
    for group in groups:
        if not isinstance(group,str) or not re.fullmatch(r'[a-z][a-z0-9_]{0,23}',group) or capability(group) or group in aliases or group in RESERVED_ACTIONS:raise ValueError('group')
    for group,title in titles.items():
        if group not in groups or not isinstance(title,str) or not 1<=len(title)<=64:raise ValueError('title')
    clean=[];seen=set()
    for c in commands:
        if not isinstance(c,dict):raise ValueError('command')
        name=c.get('command');desc=c.get('description')
        if not isinstance(name,str) or not (capability(name) or name in aliases) or name in seen or not isinstance(desc,str) or not 1<=len(desc)<=256:raise ValueError('command')
        clean.append({'command':name,'description':desc});seen.add(name)
    result={}
    for group,rows in groups.items():
        if not isinstance(rows,list) or not 1<=len(rows)<=98:raise ValueError('rows')
        result[group]=[];count=0
        for row in rows:
            if not isinstance(row,list) or not 1<=len(row)<=8:raise ValueError('row')
            clean_row=[]
            for item in row:
                if not isinstance(item,list) or len(item)!=2:raise ValueError('button')
                label,action=item
                if not isinstance(label,str) or not 1<=len(label)<=64 or not isinstance(action,str) or not (action in groups or action in aliases or capability(action)) or len(('a2:'+group+':'+action).encode())>64:raise ValueError('button')
                clean_row.append([label,action]);count+=1
            result[group].append(clean_row)
        if count>98:raise ValueError('too many buttons')
    out={'abi':2,'version':d['version'],'commands':clean,'groups':result}
    if aliases:out['aliases']=dict(aliases)
    if titles:out['titles']=dict(titles)
    if len(json.dumps(out,ensure_ascii=False).encode())>262144:raise ValueError('launcher size')
    return out
def command_payload(d=None):
    return {'commands':(d or DEFAULT_LAUNCHER)['commands']}
def launcher_menu(d,uid,prefix='',group='main',settings=None):
    settings=settings or {}
    selected={'rtmpp'+str(settings.get('height',720)),'rtmpfps'+str(settings.get('fps',15)),'rtmp'+str(settings.get('encoder','sw'))}
    def button(label,action):
        return {'text':('✓ ' if group=='rtmpmenu' and action in selected else '')+label,'callback_data':'a2:'+group+':'+action}
    rows=[[button(label,action) for label,action in row] for row in d['groups'][group]]
    if group!='main':rows.append([button('← Menu','main')])
    rows.append([button('↻ Làm mới',group)])
    title=d.get('titles',{}).get(group,TITLES.get(group,group))+'\nLauncher '+d['version']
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
def menu_route(group,action,launcher):
    if action in launcher['groups']:return 'group',action
    action=launcher.get('aliases',{}).get(action,action)
    if action in ('launcher','reload'):return 'launcher','/launcher'
    if action in ('files','put'):return 'files','/'+action
    if action in MEDIA_COMMANDS or live_minutes(action) is not None:return 'media','/'+action
    if capability(action):return 'swift','/'+action
    return 'unsupported',action
UPDATE_ACTIONS=frozenset(('/update','/updateaso','/updateaso2','/install'))
UPDATE_ALLOWED=UPDATE_ACTIONS|{'/status','/stoplive','/liveoff','/rtmpoff'}
def settings_inline_callback(u,owner):
    q=u.get('callback_query',{})
    if not isinstance(q,dict):return None
    sender=q.get('from',{});m=q.get('message',{});chat=m.get('chat',{})
    if type(owner) is not int or sender.get('id')!=owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=owner:return None
    data=q.get('data','');mid=m.get('message_id')
    if not isinstance(data,str) or not isinstance(q.get('id'),str) or type(mid) is not int or mid<=0:return None
    if not data.startswith('a2cfg:'):return None
    action=data[6:]
    if not re.fullmatch(r'(?:home|general|rtmp|ai|permissions|awake|(?:login|hidden|quiet|menubar|downloads):(?:on|off)|(?:media|files|apps):off|autocapture:(?:status|off)|height:(?:480|720|1080)|fps:(?:15|30|60)|duration:(?:0|60|120|300|600|900|1800|3600|14400|86400)|encoder:(?:sw|hw)|awake:(?:off|always|15|30|60|120)|ai:(?:off|refresh)|models(?:openai|gemini):[0-9]{1,5}|model(?:openai|gemini):[0-9a-f]{20})',action):return None
    return '/asoconfig '+action,mid
def auto_inline_callback(u,owner):
    q=u.get('callback_query',{})
    if not isinstance(q,dict):return None
    sender=q.get('from',{});chat=q.get('message',{}).get('chat',{})
    if type(owner) is not int or sender.get('id')!=owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=owner:return None
    data=q.get('data','')
    if not isinstance(data,str) or not isinstance(q.get('id'),str):return None
    m=re.fullmatch(r'a2auto:(status|off|5|10|15|30|60|120|300|600|1200|1800|3600)',data)
    if not m:return None
    return '/autocapture'+m[1] if m[1] in ('status','off') else '/autocapturedelay '+m[1]
def rtmp_inline_callback(u,owner):
    q=u.get('callback_query',{})
    if not isinstance(q,dict):return None
    sender=q.get('from',{});m=q.get('message',{});chat=m.get('chat',{})
    if type(owner) is not int or sender.get('id')!=owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=owner:return None
    data=q.get('data','')
    if not isinstance(data,str) or not isinstance(q.get('id'),str):return None
    match=re.fullmatch(r'a2rt:([0-9a-f]{32}):(p480|p720|p1080|fps15|fps30|fps60|stop)',data)
    if not match:return None
    return '/rtmpcontrol '+match[1]+' '+match[2]
def app_callback(u,owner):
    q=u.get('callback_query',{})
    if not isinstance(q,dict):return None
    sender=q.get('from',{});m=q.get('message',{});chat=m.get('chat',{})
    if type(owner) is not int or sender.get('id')!=owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=owner:return None
    data=q.get('data','')
    if not isinstance(data,str) or not isinstance(q.get('id'),str):return None
    match=re.fullmatch(r'a2app:(p|o|r|c|q|x):([0-9]{1,3}|[a-f0-9]{32})',data)
    if not match:return None
    kind,value=match.groups()
    if kind=='p' and re.fullmatch(r'[0-9]{1,3}',value):return '/apps '+value
    if kind in ('r','c') and re.fullmatch(r'[0-9]{1,3}',value):return ('/running ' if kind=='r' else '/close ')+value
    if kind in ('q','x') and re.fullmatch(r'[a-f0-9]{32}',value):return ('/appcloseask ' if kind=='q' else '/appcloseconfirm ')+value
    if kind=='o' and re.fullmatch(r'[a-f0-9]{32}',value):return '/appopen '+value
    return None
def update_priority(u,owner,launcher,name):
    if type(owner) is not int:return 1
    if 'callback_query' in u:
        cb=callback_action(u,owner,launcher)
        return 0 if cb and menu_route(cb[2],cb[3],launcher)[1] in UPDATE_ACTIONS else 1
    event=normalize(u,name,launcher,owner)
    if event and event['message']['from']['id']==owner and event['message']['text'] in UPDATE_ACTIONS:return 0
    return 1
def update_worker_running(root):
    try:
        pid=int((root/'update-worker-v2.lock'/'pid').read_text())
        if pid<=1:return False
        os.kill(pid,0);return True
    except (OSError,ValueError):return False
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
            data=response.read(262145)
        if len(data)>262144:raise ValueError('launcher size')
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
    if 'message is not modified' in d:return 'message not modified'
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
def normalize(u,name,launcher=None,owner=None):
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
    command=command.lower()
    if launcher is not None and type(owner) is int and uid==owner and not args:
        command=launcher.get('aliases',{}).get(command,command)
    text='/'+command+(args or '')
    m=dict(m,text=text)
    return {'update_id':u.get('update_id'),'message':m,'aso2_rtmp':rtmp_command497(text)}
def lifecycle_payload(event,settings,token,launcher,now=None):
    if not isinstance(event,dict) or not isinstance(settings,dict):return None
    owner=settings.get('owner')
    if type(owner) is not int or event.get('owner')!=owner or settings.get('remote') is not True or settings.get('token')!=token:return None
    kind=event.get('kind')
    if kind not in ('launch','wake'):return None
    stamp=event.get('timestamp')
    now=time.time() if now is None else now
    if type(stamp) not in (int,float) or not now-86400<=stamp<=now+60:return None
    version=event.get('version')
    if not isinstance(version,str) or not re.fullmatch(r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}',version):return None
    rtmp={'active':'Đang phát','stopping':'Đang dừng','off':'Tắt'}.get(event.get('rtmp'),'Không rõ')
    def state(key):return 'Bật' if event.get(key) is True else 'Tắt'
    title='ASO2 đã khởi động' if kind=='launch' else 'Mac đã thức dậy từ Sleep'
    text=(title+'\nThời gian: '+time.strftime('%H:%M:%S · %d/%m/%Y %Z',time.localtime(stamp))+
          '\nTrạng thái: Bot đã kết nối'+(' · đang cập nhật' if event.get('updating') is True else ' · sẵn sàng')+
          '\nPhiên bản ASO2: '+version+'\nLauncher: '+launcher['version']+
          '\nRTMP: '+rtmp+' · Live ảnh/video: '+state('photo')+
          '\nGiữ sáng: '+state('awake')+' · Ghi màn hình: '+('Đã cấp' if event.get('screen') is True else 'Chưa cấp'))
    return {'chat_id':owner,'text':text}
def send_lifecycle_notices(root,folder,token,launcher,api):
    # Separate queue: normal bot commands are never blocked by notice retries.
    for p in sorted((folder/'lifecycle').glob('*.json'))[:4]:
        event=read(p)
        payload=lifecycle_payload(event,read(root/'settings.json'),token,launcher)
        if payload is None:
            p.unlink(missing_ok=True);continue
        try:
            result=api('sendMessage',payload)
            if not isinstance(result,dict) or type(result.get('message_id')) is not int:return False
        except BotError:return False
        p.unlink(missing_ok=True)
    return True
def direct_menu(event,settings,token,launcher,api,busy=False):
    # Owner-only, read-only: no dependence on the GUI inbox or update gate.
    m=event.get('message',{})
    uid=m.get('from',{}).get('id')
    if type(uid) is not int or settings.get('owner')!=uid or settings.get('remote') is not True or settings.get('token')!=token:return False
    if m.get('text') not in ('/menu','/start'):return False
    prefix='Đang cập nhật ASO2; lệnh điều khiển tạm khóa.' if busy else ''
    api('sendMessage',launcher_menu(launcher,uid,prefix,settings=settings))
    return True

def run(root,folder):
    parent=os.getppid();stopped=False
    def stop(*_):
        nonlocal stopped
        stopped=True
    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)
    def alive():return not stopped and os.getppid()==parent and folder.is_dir()
    name='';launcher=None
    def status(s,ready=False):write(folder/'state.json',{'status':s,'username':name,'ready':ready,'launcher_version':launcher['version'] if isinstance(launcher,dict) else ''})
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
        files=SharedFiles(root,folder,token,api,OPENER,read,write,alive)
        ai=AIChat(root,folder,token,api,read,alive,ssl.create_default_context(cafile=certifi.where()),lambda:(folder/'update-pending').exists() or update_worker_running(root))
        albums=AlbumRouter()
        def deliver_batch(uid,docs,caption,busy,overflow=False):
            if not ai.owner_allowed(uid):return
            if busy:
                files.reply(uid,'Đang cập nhật ASO2; lô file chưa được xử lý.');return
            if overflow:
                files.reply(uid,'Lô có quá nhiều file; gửi lại tối đa 10 file.');return
            if caption is not None:
                ai.submit(uid,attachment_prompt(caption),docs)
            else:
                for item in docs:
                    try:files.background(uid,'put','',files.incoming(uid),item)
                    except (OSError,ValueError,TypeError):
                        files.reply(uid,'Bật Nhận file vào Downloads trên Mac trước.');break
        offset=None
        launcher=load_launcher(root)
        commands_ready=False; commands_retry=0.0; lifecycle_retry=0.0
        while alive():
            try:
                if (folder/'stop-media').exists():
                    media.stop(); (folder/'auto-request.json').unlink(missing_ok=True); (folder/'stop-media').unlink(missing_ok=True)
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
                        elif '_aso2_edit_message' in d:
                            message_id=d.pop('_aso2_edit_message')
                            settings=read(root/'settings.json')
                            if type(message_id) is int and message_id>0 and d['chat_id']==settings.get('owner') and settings.get('remote') is True and settings.get('token')==token:
                                try:api('editMessageText',dict(d,message_id=message_id))
                                except BotHTTP529 as e:
                                    if e.code!=400:raise
                        else:
                            api('sendMessage',d)
                updates=api('getUpdates',{'offset':offset,'timeout':2,'allowed_updates':['message','callback_query']}) or []
                owner=read(root/'settings.json').get('owner')
                update_seen=False
                for u in sorted(updates,key=lambda u:update_priority(u,owner,launcher,name)):
                    offset=max(offset,u['update_id']+1)
                    owner=read(root/'settings.json').get('owner')
                    if 'callback_query' in u:
                        data=u['callback_query'].get('data','')
                        if isinstance(data,str) and data.startswith('f2:'):
                            if not (update_seen or (folder/'update-pending').exists() or update_worker_running(root)):
                                files.callback(u,owner)
                            continue
                        if isinstance(data,str) and data.startswith('a2cfg:'):
                            settings=read(root/'settings.json')
                            choice=settings_inline_callback(u,settings.get('owner'))
                            if choice and settings.get('remote') is True and settings.get('token')==token:
                                busy=update_seen or (folder/'update-pending').exists() or update_worker_running(root)
                                full=len(list((folder/'in').glob('*.json')))>=128
                                with contextlib.suppress(BotError):
                                    api('answerCallbackQuery',{'callback_query_id':u['callback_query']['id'],'text':'Đang cập nhật.' if busy else ('Hàng đợi đầy.' if full else 'Đã nhận yêu cầu.')})
                                if not busy and not full:
                                    command,mid=choice;uid=settings['owner']
                                    event=normalize({'update_id':u['update_id'],'message':{'chat':{'type':'private','id':uid},'from':{'id':uid},'date':int(time.time()),'text':command}},name)
                                    if event:
                                        event['_aso2_settings_message_id']=mid
                                        write(folder/'in'/('%020d.json'%u['update_id']),event)
                            continue
                        if isinstance(data,str) and data.startswith('a2auto:'):
                            settings=read(root/'settings.json')
                            command=auto_inline_callback(u,settings.get('owner'))
                            if command and settings.get('remote') is True and settings.get('token')==token:
                                busy=update_seen or (folder/'update-pending').exists() or update_worker_running(root)
                                with contextlib.suppress(BotError):
                                    api('answerCallbackQuery',{'callback_query_id':u['callback_query']['id'],'text':'Đang cập nhật.' if busy else 'Đã nhận yêu cầu.'})
                                if not busy and len(list((folder/'in').glob('*.json')))<128:
                                    uid=settings['owner']
                                    event=normalize({'update_id':u['update_id'],'message':{'chat':{'type':'private','id':uid},'from':{'id':uid},'date':int(time.time()),'text':command}},name)
                                    if event:
                                        mid=u['callback_query'].get('message',{}).get('message_id')
                                        if type(mid) is int and mid>0:event['_aso2_auto_message_id']=mid
                                        write(folder/'in'/('%020d.json'%u['update_id']),event)
                            continue
                        if isinstance(data,str) and data.startswith('a2rt:'):
                            settings=read(root/'settings.json')
                            command=rtmp_inline_callback(u,settings.get('owner'))
                            if command and settings.get('remote') is True and settings.get('token')==token:
                                busy=update_seen or (folder/'update-pending').exists() or update_worker_running(root)
                                stop=command.endswith(' stop')
                                with contextlib.suppress(BotError):
                                    api('answerCallbackQuery',{'callback_query_id':u['callback_query']['id'],'text':'Đang cập nhật.' if busy and not stop else 'Đã nhận yêu cầu.'})
                                if not busy or stop:
                                    if len(list((folder/'in').glob('*.json')))<128 or stop:
                                        uid=settings['owner']
                                        event=normalize({'update_id':u['update_id'],'message':{'chat':{'type':'private','id':uid},'from':{'id':uid},'date':int(time.time()),'text':command}},name)
                                        if event:write(folder/'in'/('%020d.json'%u['update_id']),event)
                                    else:api('sendMessage',{'chat_id':settings['owner'],'text':'Hàng đợi đầy. Thử lại.'})
                            continue
                        if isinstance(data,str) and data.startswith('a2app:'):
                            command=app_callback(u,owner)
                            if command:
                                busy=update_seen or (folder/'update-pending').exists() or update_worker_running(root)
                                with contextlib.suppress(BotError):
                                    api('answerCallbackQuery',{'callback_query_id':u['callback_query']['id'],'text':'Đang cập nhật.' if busy else 'Đã nhận yêu cầu.'})
                                if not busy and len(list((folder/'in').glob('*.json')))<128:
                                    event=normalize({'update_id':u['update_id'],'message':{'chat':{'type':'private','id':owner},'from':{'id':owner},'date':int(time.time()),'text':command}},name)
                                    if event:write(folder/'in'/('%020d.json'%u['update_id']),event)
                            continue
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
                        if route=='group' and value=='settingsmenu':
                            route,value='swift','/settings'
                        if (update_seen or (folder/'update-pending').exists() or update_worker_running(root)) and value not in UPDATE_ALLOWED and route!='group':
                            api('sendMessage',{'chat_id':owner,'text':'Đang ưu tiên cập nhật ASO2. Lệnh này không được chạy.'})
                            continue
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
                        if text=='/settings':
                            event=normalize(u,name)
                            if event and len(list((folder/'in').glob('*.json')))<128:
                                event['_aso2_settings_message_id']=mid
                                write(folder/'in'/('%020d.json'%u['update_id']),event)
                            continue
                    doc=document_message(u,owner,name)
                    if doc is not None:
                        message=u['message']
                        caption=chat_caption(message.get('caption',''),name)
                        group=message.get('media_group_id')
                        busy=update_seen or (folder/'update-pending').exists() or update_worker_running(root)
                        if isinstance(group,str) and 0<len(group)<=80:
                            if not albums.add(owner,group,doc[0],caption,time.monotonic()):
                                files.reply(owner,'Lô đã kết thúc hoặc hàng đợi đầy; gửi lại file nếu cần.')
                        else:deliver_batch(owner,[doc[0]],caption,busy)
                        continue
                    normal=plain_text(u,owner)
                    if normal is not None:
                        if update_seen:
                            api('sendMessage',{'chat_id':owner,'text':'Đang cập nhật ASO2; chưa gửi tin nhắn tới AI.'})
                        else:ai.submit(owner,normal)
                        continue
                    event=normalize(u,name,launcher,owner)
                    if event is not None:
                        m=event['message']; uid=m['from']['id']
                        owner=read(root/'settings.json').get('owner')
                        if type(owner) is int and uid==owner:
                            command=m['text']
                            busy=update_seen or (folder/'update-pending').exists() or update_worker_running(root)
                            if direct_menu(event,read(root/'settings.json'),token,launcher,api,busy):
                                continue
                            if command=='/newchat':
                                ai.reset(uid);continue
                            prompt=chat_caption(command,name)
                            if prompt is not None:
                                if busy:files.reply(uid,'Đang cập nhật ASO2; chưa gửi tới AI.')
                                elif prompt:ai.submit(uid,prompt)
                                else:files.reply(uid,'Đính kèm ảnh/file, nhập /c hoặc /chat cùng câu hỏi trong chú thích rồi gửi. Album sẽ được gom tự động.')
                                continue
                            if busy and command not in UPDATE_ALLOWED:
                                api('sendMessage',{'chat_id':uid,'text':'Đang ưu tiên cập nhật ASO2. Lệnh này không được chạy.'})
                                continue
                            if command in UPDATE_ACTIONS:
                                if busy:
                                    api('sendMessage',{'chat_id':uid,'text':'ASO2 đang cập nhật; dùng /status để kiểm tra.'})
                                    continue
                                media.stop();update_seen=True
                                # Update has a reserved queue slot and is processed before ordinary commands.
                                write(folder/'in'/('00000000000000000000-%020d.json'%u['update_id']),event)
                                continue
                        if type(owner) is int and uid==owner and m['text']=='/stoplive':
                            media.stop()
                        if type(owner) is int and uid==owner and files.command(uid,m['text']):
                            continue
                        if type(owner) is int and uid==owner and media.command(uid,m['text'][1:]):
                            continue
                        if type(owner) is int and uid==owner and m['text'] in ('/launcher','/reload'):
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
                for uid,docs,caption,overflow in albums.due(time.monotonic()):
                    deliver_batch(uid,docs,caption,update_seen or (folder/'update-pending').exists() or update_worker_running(root),overflow)
                status('Bot @'+name+' · đã kết nối',ready=True)
                request_path=folder/'auto-request.json'
                if request_path.exists():
                    request=read(request_path);request_path.unlink(missing_ok=True)
                    if isinstance(request,dict) and not update_seen and not update_worker_running(root):media.automatic(request)
                if time.monotonic()>=lifecycle_retry:
                    if not send_lifecycle_notices(root,folder,token,launcher,api):
                        lifecycle_retry=time.monotonic()+30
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
    from ai_chat import selftest as ai_selftest
    ai_selftest()
    from media import selftest as media_selftest, auto_capture_selftest
    media_selftest();auto_capture_selftest()
    from shared_files import selftest as files_selftest
    files_selftest()
    d=validate_launcher(DEFAULT_LAUNCHER)
    stamp=time.time()
    event={'kind':'wake','owner':8,'timestamp':stamp,'version':'1.0.22','rtmp':'off','photo':False,'awake':True,'screen':True}
    cfg={'owner':8,'token':'test','remote':True}
    payload=lifecycle_payload(event,cfg,'test',d,stamp)
    assert payload['chat_id']==8 and 'Mac đã thức dậy' in payload['text'] and '1.0.22' in payload['text'] and ('Launcher: '+d['version']) in payload['text']
    assert 'ASO2 đã khởi động' in lifecycle_payload(dict(event,kind='launch'),cfg,'test',d,stamp)['text']
    assert lifecycle_payload(event,dict(cfg,owner=9),'test',d,stamp) is None
    assert lifecycle_payload(event,dict(cfg,remote=False),'test',d,stamp) is None
    assert lifecycle_payload(event,cfg,'other',d,stamp) is None
    assert lifecycle_payload(dict(event,timestamp=stamp-90000),cfg,'test',d,stamp) is None
    with tempfile.TemporaryDirectory() as td:
        r=pathlib.Path(td)
        (r/'lifecycle').mkdir()
        write(r/'settings.json',cfg)
        p=r/'lifecycle'/'event.json';write(p,event)
        def unavailable(*args):raise BotError('offline')
        assert not send_lifecycle_notices(r,r,'test',d,unavailable) and p.exists()
        sent=[]
        def ok(method,params):
            sent.append((method,params));return {'message_id':123}
        assert send_lifecycle_notices(r,r,'test',d,ok) and not p.exists()
        assert send_lifecycle_notices(r,r,'test',d,ok) and len(sent)==1
        write(p,dict(event,owner=9))
        assert send_lifecycle_notices(r,r,'test',d,ok) and not p.exists() and len(sent)==1
    print('ASO2_LIFECYCLE_NOTICE_RETRY_SCOPE_PASS',flush=True)
    assert launcher_menu(d,8)['reply_markup']['inline_keyboard'][0][0]['text']=='Cập nhật ASO2'
    assert len(d['groups'])==6 and sum(len(row) for rows in d['groups'].values() for row in rows)==70
    cb={'callback_query':{'id':'q','data':'a2:main:rtmpmenu','from':{'id':8},'message':{'message_id':1,'chat':{'type':'private','id':8}}}}
    assert callback_action(cb,8,d)==('q',1,'main','rtmpmenu') and callback_action(cb,9,d) is None
    for action in ('p480','p720','p1080','fps15','fps30','fps60','stop'):
        q={'callback_query':dict(cb['callback_query'],data='a2rt:'+'a'*32+':'+action)}
        assert rtmp_inline_callback(q,8)=='/rtmpcontrol '+'a'*32+' '+action
        assert rtmp_inline_callback(q,9) is None
    q={'callback_query':dict(cb['callback_query'],data='a2rt:'+'a'*32+':invalid')}
    assert rtmp_inline_callback(q,8) is None
    print('ASO2_RTMP_INLINE_ROUTE_SCOPE_PASS',flush=True)
    tested=0
    for group in d['groups']:
        markup=launcher_menu(d,8,group=group)['reply_markup']['inline_keyboard']
        for row in markup:
            for button in row:
                cb['callback_query']['data']=button['callback_data']
                parsed=callback_action(cb,8,d)
                assert parsed is not None,button
                route,value=menu_route(parsed[2],parsed[3],d)
                assert route in ('group','launcher','media','swift','files'),button
                assert callback_action(cb,9,d) is None
                tested+=1
    assert menu_route('capture','s',d)==('media','/s')
    assert menu_route('main','stoplive',d)==('swift','/stoplive')
    assert menu_route('settingsmenu','launcher',d)==('launcher','/launcher')
    assert menu_route('settingsmenu','autocapturestatus',d)==('swift','/autocapturestatus')
    assert menu_route('settingsmenu','autocaptureoff',d)==('swift','/autocaptureoff')
    q={'callback_query':{'from':{'id':8},'message':{'chat':{'type':'private','id':8}},'id':'q','data':'a2auto:3600'}}
    assert auto_inline_callback(q,8)=='/autocapturedelay 3600' and auto_inline_callback(q,9) is None
    settings_cb={'callback_query':{'from':{'id':8},'message':{'chat':{'type':'private','id':8},'message_id':42},'id':'q','data':'a2cfg:height:1080'}}
    assert settings_inline_callback(settings_cb,8)==('/asoconfig height:1080',42) and settings_inline_callback(settings_cb,9) is None
    for invalid in ('a2cfg:height:9999','a2cfg:media:on','a2cfg:files:on','a2cfg:apps:on','a2cfg:encoder:bad'):
        settings_cb['callback_query']['data']=invalid;assert settings_inline_callback(settings_cb,8) is None
    settings_cb['callback_query']['data']='a2cfg:ai:off';settings_cb['callback_query']['message']['chat']['type']='group'
    assert settings_inline_callback(settings_cb,8) is None
    q['callback_query']['data']='a2auto:0';assert auto_inline_callback(q,8) is None
    assert menu_route('main','updateaso',d)==('swift','/updateaso')
    cb['callback_query']['data']='a2:main:updateaso'
    assert update_priority(cb,8,d,'aso2bot')==0 and update_priority(cb,9,d,'aso2bot')==1
    u={'update_id':2,'message':{'chat':{'type':'private','id':8},'from':{'id':8},'date':time.time(),'text':'/update'}}
    assert update_priority(u,8,d,'aso2bot')==0
    assert update_priority(dict(u,message=dict(u['message'],text='/live')),8,d,'aso2bot')==1
    menu_event=normalize(dict(u,message=dict(u['message'],text='/menu')),'aso2bot')
    sent=[]
    def menu_api(method,params):sent.append((method,params))
    assert direct_menu(menu_event,cfg,'test',d,menu_api)
    assert direct_menu(menu_event,cfg,'test',d,menu_api,True)
    assert len(sent)==2 and sent[0][0]=='sendMessage' and 'Launcher '+d['version'] in sent[0][1]['text']
    assert 'Đang cập nhật' in sent[1][1]['text']
    assert not direct_menu(menu_event,dict(cfg,owner=9),'test',d,menu_api)
    assert not direct_menu(menu_event,dict(cfg,remote=False),'test',d,menu_api)
    assert not direct_menu(menu_event,cfg,'wrong',d,menu_api)
    assert not direct_menu(u,cfg,'test',d,menu_api)
    assert len(sent)==2
    print('ASO2_DIRECT_OWNER_MENU_PASS',flush=True)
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
    assert [c['command'] for c in commands]==['menu','live','s','rtmp','files','apps','running','close','system','awake','settings','status','version','update','launcher','start','help']
    assert not {'updateaso','updateaso2','liveoff','rtmpoff','hide','pair'} & {c['command'] for c in commands}
    reversed_launcher=dict(d,commands=list(reversed(d['commands'])))
    assert command_payload(reversed_launcher)['commands']==list(reversed(commands))
    for alias in ('/updateaso','/updateaso2','/install'):
        assert update_priority(dict(u,message=dict(u['message'],text=alias)),8,d,'aso2bot')==0
    extended=dict(d,version='1.3.1',aliases={'shortcut'+str(i):'system' for i in range(83)})
    extended['commands']=d['commands']+[{'command':k,'description':'System'} for k in extended['aliases']]
    extended['groups']=dict(d['groups'],extra=[[['System','shortcut0'],['Help','help']]])
    extended['groups']['main']=d['groups']['main']+[[['Extra','extra']]]
    extended['titles']={'extra':'More tools'}
    extended=validate_launcher(extended)
    assert len(command_payload(extended)['commands'])==100
    assert menu_route('extra','shortcut0',extended)==('swift','/system')
    assert menu_route('main','extra',extended)==('group','extra')
    assert launcher_menu(extended,8,group='extra')['text'].startswith('More tools')
    alias_event=dict(u,message=dict(u['message'],text='/shortcut0'))
    assert normalize(alias_event,'aso2bot',extended,8)['message']['text']=='/system'
    assert normalize(alias_event,'aso2bot',extended,9)['message']['text']=='/shortcut0'
    for invalid in (dict(extended,aliases={'system':'close'}),dict(extended,aliases={'foo':'exec'}),dict(extended,aliases={'foo':'appcloseconfirm'}),dict(extended,commands=extended['commands']+[{'command':'awake1','description':'extra'}])):
        try:validate_launcher(invalid)
        except ValueError:pass
        else:raise AssertionError('invalid extension accepted')
    print('ASO2_DYNAMIC_LAUNCHER_100_COMMANDS_PASS',flush=True)
    print('ASO2_CLEAN_COMMAND_ORDER_PASS',flush=True)
    assert menu_route('main','files',d)==('files','/files')
    assert menu_route('main','apps',d)==('swift','/apps')
    assert menu_route('main','awakemenu',d)==('group','awakemenu')
    for action in ('awake','awake15','awake30','awake60','awake120','awakeoff','awakestatus'):
        assert menu_route('awakemenu',action,d)==('swift','/'+action)
    print('ASO2_AWAKE_MENU_ROUTE_PASS',flush=True)
    cb['callback_query']['data']='a2app:p:2'
    assert app_callback(cb,8)=='/apps 2' and app_callback(cb,9) is None
    cb['callback_query']['data']='a2app:o:'+('a'*32)
    assert app_callback(cb,8)=='/appopen '+('a'*32)
    cb['callback_query']['data']='a2app:o:/Applications/Other.app'
    assert app_callback(cb,8) is None
    for action in ('running','close','system'):
        assert menu_route('main',action,d)==('swift','/'+action)
    for kind,value,expected in [('r','2','/running 2'),('c','0','/close 0'),('q','a'*32,'/appcloseask '+'a'*32),('x','b'*32,'/appcloseconfirm '+'b'*32)]:
        cb['callback_query']['data']='a2app:'+kind+':'+value
        assert app_callback(cb,8)==expected and app_callback(cb,9) is None
    cb['callback_query']['data']='a2app:x:123'
    assert app_callback(cb,8) is None
    print('ASO2_APP_CALLBACK_SCOPE_PASS',flush=True)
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
