"""ASO2 Windows preview, forked from macOS checkpoint 1.0.23.
Local UI and explicitly consented Telegram controls. GPL-3.0-or-later.
"""
import ctypes, hashlib, json, os, pathlib, queue, re, secrets, subprocess, sys, threading, time, contextlib
import tkinter as tk
from tkinter import ttk, filedialog, messagebox
import urllib.request, urllib.parse, ssl, tempfile, uuid
import certifi
from PIL import ImageGrab
import keyring
from ai_chat import AIChat, AlbumRouter, attachment_prompt, chat_caption, plain_text
import chatgpt_session as chatgpt
import gemini_session as gemini
import webbrowser

VERSION = "1.0.48-win.1"
MAC_CHECKPOINT = "f271d1736aaeaec2700e3ac51f6f26575d5e8fd6"
BASE = pathlib.Path(os.environ.get("LOCALAPPDATA", pathlib.Path.home())) / "ASO2-Windows"
MAX_FILE = 20 * 1024 * 1024
BG, PANEL, FG, PURPLE = "#15131e", "#211d30", "#eeeaf7", "#7651cd"
TOKEN = re.compile(r"[0-9]{5,20}:[A-Za-z0-9_-]{20,100}")
COMMANDS = [
    ("menu","Bảng điều khiển"),("live","Live ảnh"),("s","Chụp ảnh"),
    ("files","Quản lý file"),("apps","Mở ứng dụng Windows"),("awake","Giữ màn hình sáng"),
    ("settings","Cài đặt"),("status","Trạng thái"),("version","Phiên bản"),
    ("start","Bắt đầu"),("help","Toàn bộ lệnh hỗ trợ")
]
HELP = """ASO2 Windows
/menu /start · bảng điều khiển
/live hoặc /live30 · Live ảnh không giới hạn hoặc theo phút
/liveoff /stoplive · dừng Live
/s · chụp ảnh
/files · thư mục cơ bản và ổ đĩa (100 mục/trang)
/drives · ổ đĩa đã chọn trên Windows
/apps · ứng dụng Windows (100 mỗi trang)
/awake hoặc /awake30 · giữ màn hình sáng
/awakeoff /awakestatus · tắt hoặc xem trạng thái
/settings /status /version · thông tin
/c = /chat · gửi file tới AI, tự thêm Phân tích tài liệu này; không lưu Downloads
/newchat · xóa ngữ cảnh AI
Tin nhắn thường · AI đang chọn
Gửi file không có /c hoặc /chat · Downloads
/help · toàn bộ lệnh
/pair mã · ghép đôi
RTMP, quay video, launcher độc lập và tự cập nhật chưa hỗ trợ trên Windows."""
FOLDERS=("Downloads","Desktop","Documents","Pictures","Videos","Music")
AUTO_DELAYS=(5,10,15,30,60,120,300,600,1200,1800,3600)
def auto_expiry(delay):
    return delay+600
def auto_delay_label(delay):
    return f"{delay} giây" if delay<60 else f"{delay//60} phút"
def auto_default_selected(cfg):
    return not cfg or (isinstance(cfg,dict) and cfg.get("enabled") is True)
def auto_binding(token):
    return hashlib.sha256(token.encode("utf-8")).hexdigest()
def auto_config_valid(cfg,token,uid):
    return (isinstance(cfg,dict) and cfg.get("enabled") is True and type(uid) is int and uid>0 and cfg.get("owner")==uid and
            cfg.get("binding")==auto_binding(token) and type(cfg.get("delay")) is int and cfg["delay"] in AUTO_DELAYS)
def sleep_offset():
    if os.name!="nt":return None
    try:
        api=ctypes.windll.kernel32
        api.GetTickCount64.restype=ctypes.c_ulonglong
        value=ctypes.c_ulonglong()
        if not api.QueryUnbiasedInterruptTime(ctypes.byref(value)):return None
        return int(api.GetTickCount64())-value.value//10000
    except (OSError,AttributeError):return None
def resumed(before,after):
    return before is not None and after is not None and after-before>=1000
def desktop_unlocked():
    if os.name!="nt":return False
    from ctypes import wintypes
    try:
        user=ctypes.windll.user32
        user.OpenInputDesktop.argtypes=(wintypes.DWORD,wintypes.BOOL,wintypes.DWORD)
        user.OpenInputDesktop.restype=wintypes.HANDLE
        user.GetUserObjectInformationW.argtypes=(wintypes.HANDLE,ctypes.c_int,ctypes.c_void_p,wintypes.DWORD,ctypes.POINTER(wintypes.DWORD))
        user.GetUserObjectInformationW.restype=wintypes.BOOL
        user.CloseDesktop.argtypes=(wintypes.HANDLE,)
        desktop=user.OpenInputDesktop(0,False,1)
        if not desktop:return False
        try:
            name=ctypes.create_unicode_buffer(256);needed=wintypes.DWORD()
            return bool(user.GetUserObjectInformationW(desktop,2,name,ctypes.sizeof(name),ctypes.byref(needed))) and name.value.casefold()=="default"
        finally:user.CloseDesktop(desktop)
    except (OSError,AttributeError):return False

def media_document(m):
    doc=m.get("document");kind="document"
    if not isinstance(doc,dict):
        photos=m.get("photo")
        if isinstance(photos,list) and photos:
            valid=[p for p in photos if isinstance(p,dict) and isinstance(p.get("file_id"),str)]
            if not valid:return None
            doc=valid[-1];kind="photo"
        else:
            for k in ("video","animation","audio","voice","video_note"):
                if isinstance(m.get(k),dict):doc=m[k];kind=k;break
    if not isinstance(doc,dict):return None
    doc=dict(doc)
    if not doc.get("file_name"):
        ext={"photo":".jpg","video":".mp4","animation":".mp4","audio":".mp3","voice":".ogg","video_note":".mp4"}.get(kind,".bin")
        doc["file_name"]="Telegram_"+kind+"_"+str(m.get("message_id",0))+"_"+uuid.uuid4().hex[:8]+ext
    return doc
def timed_command(cmd,args,prefix):
    if cmd==prefix and not args:return 0
    value=args[0] if cmd==prefix and args else cmd[len(prefix):] if cmd.startswith(prefix) and not args else ""
    if len(value)<=4 and value.isascii() and value.isdigit() and 1<=int(value)<=1440:return int(value)
    return None
def safe_entry(path):
    try:
        st=path.lstat()
        return not path.is_symlink() and not (getattr(st,"st_file_attributes",0)&0x400)
    except OSError:return False
def local_drives():
    """Only mounted fixed/removable local volumes; no mapped network drives."""
    if os.name!="nt":return {}
    from ctypes import wintypes
    api=ctypes.windll.kernel32
    mask=api.GetLogicalDrives()
    result={}
    for i in range(26):
        if not mask & (1<<i):continue
        letter=chr(65+i)+":"
        root=letter+"\\"
        if api.GetDriveTypeW(ctypes.c_wchar_p(root)) not in (2,3):continue
        serial=wintypes.DWORD()
        label=ctypes.create_unicode_buffer(261)
        if not api.GetVolumeInformationW(ctypes.c_wchar_p(root),label,len(label),ctypes.byref(serial),None,None,None,0):continue
        result[letter]=(int(serial.value),label.value)
    return result
def authorized_drive(name,approved,available):
    if not isinstance(name,str) or not re.fullmatch(r"[A-Z]:",name):return False
    return name in approved and name in available and approved[name]==available[name][0]
def app_page(count,page):
    total=max(1,(count+99)//100);p=max(0,min(page,total-1))
    return p,total,slice(p*100,min(count,p*100+100))


def valid_name(name):
    if not isinstance(name, str) or not 1 <= len(name) <= 180 or name.startswith(".") or name.endswith((" ", ".")):
        return False
    if any(ord(c)<32 or c in '<>:"/\\|?*' for c in name):
        return False
    return name.split(".")[0].upper().rstrip() not in {"CON","PRN","AUX","NUL",*(f"COM{i}" for i in range(1,10)),*(f"LPT{i}" for i in range(1,10))}

def private_sender(m):
    c, f = m.get("chat",{}), m.get("from",{})
    u = f.get("id")
    t = m.get("date",0)
    return u if type(u) is int and c.get("type")=="private" and c.get("id")==u and not f.get("is_bot") and type(t) in (int,float) and abs(time.time()-t)<=120 else None

def load():
    try:
        data=json.loads((BASE/"settings.json").read_text(encoding="utf-8"))
        return data if isinstance(data,dict) else {}
    except (OSError, ValueError): return {}

def save(d):
    BASE.mkdir(parents=True,exist_ok=True)
    p=BASE/"settings.tmp"
    p.write_text(json.dumps(d,ensure_ascii=False),encoding="utf-8")
    os.replace(p,BASE/"settings.json")

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*a,**k): return None

def opener():
    return urllib.request.build_opener(NoRedirect(),urllib.request.HTTPSHandler(context=ssl.create_default_context(cafile=certifi.where())))

class Bot:
    def __init__(self,token,events):
        if not TOKEN.fullmatch(token): raise ValueError("Token không hợp lệ")
        self.token=token; self.events=events; self.stop=threading.Event()
        self.owner=None; self.code=None; self.expires=0; self.attempts=0; self.enabled=False
        self.capture=False; self.incoming=False; self.awake=False; self.directory=None
        self.connected=False;self.auto_config={};self.auto_generation=0
        self.live_stop=threading.Event(); self.live_thread=None; self.name=""
        self.net=opener()
        self.ai_config={"provider":"off"};self.albums=AlbumRouter()
        self.file_queue=queue.Queue(maxsize=100)
        self.file_allowed=False;self.apps_allowed=False;self.drive_allowed={}

        self.actions={};self.awake_until=None;self.deadline=float("inf")
        self.ai=AIChat(BASE,BASE,token,self.api,self.ai_read,lambda:not self.stop.is_set(),ssl.create_default_context(cafile=certifi.where()),lambda:False)
        threading.Thread(target=self.file_worker,daemon=True).start()
    def ai_read(self,path):
        if path.name=="settings.json":return {"owner":self.owner,"remote":self.enabled,"token":self.token}
        if path.name=="ai-chat.json":return dict(self.ai_config)
        return {}
    def register_action(self,kind,value):
        now=time.monotonic()
        self.actions={k:v for k,v in self.actions.items() if v[0]>now}
        if len(self.actions)>=4096:self.actions.pop(next(iter(self.actions)))
        key=secrets.token_hex(12);self.actions[key]=(now+900,kind,value)
        return "wact:"+key
    def list_apps(self):
        roots=[]
        for env in ("APPDATA","PROGRAMDATA"):
            if os.environ.get(env):roots.append(pathlib.Path(os.environ[env])/"Microsoft"/"Windows"/"Start Menu"/"Programs")
        result=[]
        for root in roots:
            if not safe_entry(root):continue
            for base,dirs,files in os.walk(root,followlinks=False):
                dirs[:]=[d for d in dirs if safe_entry(pathlib.Path(base)/d)]
                for name in files:
                    p=pathlib.Path(base)/name
                    if p.suffix.lower()==".lnk" and safe_entry(p):result.append(p)
                    if len(result)>=3000:return sorted(result,key=lambda p:p.stem.casefold())
        return sorted(set(result),key=lambda p:p.stem.casefold())
    def apps_page(self,uid,page=0):
        if not self.permitted(uid):return
        apps=self.list_apps();p,total,window=app_page(len(apps),page);entries=apps[window]
        if not self.apps_allowed:
            self.reply(uid,"Chưa bật quyền mở ứng dụng trên Windows.");return
        for start in range(0,max(1,len(entries)),50):
            rows=[[{"text":f.stem[:60],"callback_data":self.register_action("app",f)}] for f in entries[start:start+50]]
            if start+50>=len(entries):
                nav=[]
                if p:nav.append({"text":"← Trước","callback_data":self.register_action("app_page",p-1)})
                if p+1<total:nav.append({"text":"Sau →","callback_data":self.register_action("app_page",p+1)})
                if nav:rows.append(nav)
                rows.append([{"text":"Menu","callback_data":"wmenu:home"}])
            self.api("sendMessage",{"chat_id":uid,"text":f"Ứng dụng Windows · {len(apps)} · Trang {p+1}/{total}","reply_markup":{"inline_keyboard":rows}})
    def file_home(self,uid):
        if not self.permitted(uid):return
        rows=[]
        if self.file_allowed:
            for name in FOLDERS:
                root=pathlib.Path.home()/name
                if root.is_dir() and safe_entry(root):
                    rows.append([{"text":name,"callback_data":self.register_action("folder",(name,(),0))}])
        if self.drive_allowed:
            rows.append([{"text":"Ổ đĩa (This PC)","callback_data":"wmenu:drives"}])
        if not rows:self.reply(uid,"Bật chia sẻ thư mục hoặc chọn ổ đĩa trên Windows trước.");return
        rows.append([{"text":"Menu","callback_data":"wmenu:home"}])
        self.api("sendMessage",{"chat_id":uid,"text":"Quản lý file · Thư mục & ổ đĩa","reply_markup":{"inline_keyboard":rows}})
    def drives_home(self,uid):
        if not self.permitted(uid):return
        rows=[]
        available=local_drives()
        for letter,(_,label) in available.items():
            if authorized_drive(letter,self.drive_allowed,available):
                title="Ổ "+letter+(" · "+label[:40] if label else "")
                rows.append([{"text":title,"callback_data":self.register_action("folder",(letter,(),0))}])
        if not rows:
            self.reply(uid,"Chưa có ổ được cấp quyền hoặc ổ đã ngắt kết nối. Chọn ổ trên Windows.")
            return
        rows.append([{"text":"Làm mới","callback_data":"wmenu:drives"},{"text":"Quản lý file","callback_data":"wmenu:file"}])
        self.api("sendMessage",{"chat_id":uid,"text":"Ổ đĩa hiện có trên Windows","reply_markup":{"inline_keyboard":rows}})
    def root_allowed(self,name):
        if name in FOLDERS:return self.file_allowed
        return authorized_drive(name,self.drive_allowed,local_drives())
    def folder_path(self,name,parts):
        if not self.root_allowed(name) or not all(valid_name(x) for x in parts):raise ValueError("Thư mục hoặc ổ chưa được cấp quyền")
        path=pathlib.Path.home()/name if name in FOLDERS else pathlib.Path(name+"\\")
        if not safe_entry(path):raise ValueError("Thư mục không khả dụng")
        for part in parts:
            path=path/part
            if not safe_entry(path):raise ValueError("Đường dẫn không khả dụng")
        return path
    def folder_page(self,uid,name,parts,page):
        if not self.permitted(uid) or not self.root_allowed(name):return
        folder=self.folder_path(name,parts)
        entries=sorted((p for p in folder.iterdir() if valid_name(p.name) and safe_entry(p) and (p.is_dir() or p.is_file())),key=lambda p:(not p.is_dir(),p.name.casefold(),p.name))[:5000]
        page,total,window=app_page(len(entries),page)
        chosen=entries[window]
        for start in range(0,max(1,len(chosen)),50):
            if not self.permitted(uid) or not self.root_allowed(name):return
            rows=[]
            if start==0 and parts:rows.append([{"text":"↑ Thư mục trên","callback_data":self.register_action("folder",(name,parts[:-1],0))}])
            for f in chosen[start:start+50]:
                if f.is_dir():action=self.register_action("folder",(name,parts+(f.name,),0));label="Thư mục: "
                elif f.is_file():action=self.register_action("download",(name,parts+(f.name,)));label="Tải: "
                else:continue
                rows.append([{"text":(label+f.name)[:60],"callback_data":action}])
            if start+50>=len(chosen):
                nav=[]
                if page:nav.append({"text":"← Trước","callback_data":self.register_action("folder",(name,parts,page-1))})
                if page+1<total:nav.append({"text":"Sau →","callback_data":self.register_action("folder",(name,parts,page+1))})
                if nav:rows.append(nav)
                rows.append([{"text":"Làm mới","callback_data":self.register_action("folder",(name,parts,page))},{"text":"Thư mục cơ bản" if name in FOLDERS else "Danh sách ổ đĩa","callback_data":"wmenu:file" if name in FOLDERS else "wmenu:drives"}])
            title=name+"/"+"/".join(parts)+f" · Trang {page+1}/{total} · {len(entries)} mục · 100 mục/trang"
            if len(chosen)>50:title+=f"\nPhần {start//50+1}/2"
            self.api("sendMessage",{"chat_id":uid,"text":title,"reply_markup":{"inline_keyboard":rows}})
    def send_file(self,uid,name,parts):
        if not self.permitted(uid) or not self.root_allowed(name):return
        path=self.folder_path(name,parts)
        if not path.is_file() or path.stat().st_size>MAX_FILE:raise ValueError("File không hợp lệ hoặc vượt 20 MB")
        with path.open("rb") as stream:data=stream.read(MAX_FILE+1)
        if len(data)>MAX_FILE or not self.permitted(uid) or not self.root_allowed(name):return
        b="aso2-"+uuid.uuid4().hex;filename=re.sub(r"[^A-Za-z0-9._ -]","_",path.name)
        body=(f"--{b}\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n{uid}\r\n--{b}\r\nContent-Disposition: form-data; name=\"document\"; filename=\"{filename}\"\r\nContent-Type: application/octet-stream\r\n\r\n").encode()+data+f"\r\n--{b}--\r\n".encode()
        self.api("sendDocument",body=body,ctype="multipart/form-data; boundary="+b)
    def handle_action(self,uid,key):
        action=self.actions.get(key)
        if not action or action[0]<time.monotonic():self.reply(uid,"Nút đã hết hạn. Mở lại menu.");return
        _,kind,value=action
        if kind=="app_page":self.apps_page(uid,value)
        elif kind=="app":
            if self.apps_allowed and self.permitted(uid) and value in self.list_apps():
                os.startfile(str(value));self.reply(uid,"Đã gửi yêu cầu mở "+value.stem)
        elif kind=="folder":self.folder_page(uid,*value)
        elif kind=="download":
            try:self.file_queue.put_nowait((uid,"get",value))
            except queue.Full:self.reply(uid,"Hàng đợi file đầy.")
    def file_worker(self):
        while not self.stop.is_set():
            try:uid,kind,data=self.file_queue.get(timeout=.5)
            except queue.Empty:continue
            try:
                if not self.permitted(uid):continue
                if kind=="get":self.send_file(uid,*data)
                else:
                    ok=0
                    for doc in data:
                        try:
                            if self.receive_doc(uid,doc):ok+=1
                        except Exception:pass
                    if self.permitted(uid):self.reply(uid,f"Lô file hoàn tất: {ok} thành công, {len(data)-ok} lỗi.")
            except Exception:
                with contextlib.suppress(Exception):self.reply(uid,"Không chuyển được file.")
            finally:self.file_queue.task_done()
    def deliver_batch(self,uid,docs,caption,overflow=False):
        if not self.permitted(uid):return
        if overflow:self.reply(uid,"Tối đa 10 file mỗi album.");return
        if caption is not None:self.ai.submit(uid,attachment_prompt(caption),docs);return
        if not self.incoming:self.reply(uid,"Chưa bật nhận file trên Windows.");return
        try:self.file_queue.put_nowait((uid,"put",docs))
        except queue.Full:self.reply(uid,"Hàng đợi file đầy.")
    def api(self,method,data=None,body=None,ctype="application/json"):
        req=urllib.request.Request("https://api.telegram.org/bot"+self.token+"/"+method,
            data=body if body is not None else json.dumps(data or {}).encode(),headers={"Content-Type":ctype},method="POST")
        with self.net.open(req,timeout=18) as res: result=json.loads(res.read(2_000_000))
        if not result.get("ok"): raise ValueError("Telegram từ chối yêu cầu")
        return result.get("result")
    def reply(self,uid,s):
        if not self.stop.is_set(): self.api("sendMessage",{"chat_id":uid,"text":s})
    def auto_status(self):
        cfg=getattr(self,"auto_config",{})
        enabled=auto_config_valid(cfg,self.token,self.owner) if hasattr(self,"token") else False
        delay=cfg.get("delay",30) if isinstance(cfg,dict) else 30
        if delay not in AUTO_DELAYS:delay=30
        return "Ảnh tự động: "+("Bật" if enabled and self.capture else "Tắt / chưa xác nhận")+"\nThời gian chờ: "+auto_delay_label(delay)+("\nChọn thời gian cho lần tiếp theo." if enabled and cfg.get("remoteDelay") is True else "\nBật quyền đổi thời gian từ Telegram trong Cài đặt trên Windows.")
    def menu_payload(self,uid,page="home"):
        if not self.permitted(uid):return None
        sections={
            "home":("ASO2 Windows · "+VERSION,[[("Live ảnh","live"),("Chụp ảnh","s")],[("Quản lý file","file"),("Ứng dụng","apps")],[("Giữ sáng","awake"),("Cài đặt","settings")],[("Trạng thái","status")]]),
            "live":("Live ảnh · /live hoặc /live30",[[("Không giới hạn","live_start"),("30 phút","live30")],[("Dừng Live","stoplive")],[("Menu chính","home")]]),
            "awake":("Giữ màn hình sáng",[[("30 phút","awake30"),("Luôn bật","awakeon")],[("Tắt","awakeoff")],[("Menu chính","home")]]),
            "settings":("Cài đặt trên ứng dụng Windows. AI: "+self.ai_config.get("provider","off"),[[("Ảnh tự động","autocapture"),("Tắt ảnh tự động","autocaptureoff")],[("Menu chính","home")]]),
            "status":("ASO2 "+VERSION+"\nBot đã kết nối",[[("Menu chính","home")]])
        }
        if page=="autocapture":
            cfg=getattr(self,"auto_config",{});delay=cfg.get("delay",30)
            choices=[(("✓ " if n==delay else "")+auto_delay_label(n),"autodelay"+str(n)) for n in AUTO_DELAYS]
            sections[page]=(self.auto_status(),[choices[i:i+4] for i in range(0,len(choices),4)]+[[("Tắt ảnh tự động","autocaptureoff")],[("Làm mới","autocapture"),("Cài đặt","settings")]])
        if page not in sections:return None
        text,rows=sections[page]
        return {"chat_id":uid,"text":text,"reply_markup":{"inline_keyboard":[[{"text":label,"callback_data":"wmenu:"+target} for label,target in row] for row in rows]}}
    def direct_menu(self,uid,cmd):
        if cmd not in ("/start","/menu","/help"):return False
        if not self.permitted(uid):return False
        if cmd=="/help":self.reply(uid,HELP);return True
        self.api("sendMessage",self.menu_payload(uid))
        return True
    def menu_callback(self,q):
        if not isinstance(q,dict):return False
        f=q.get("from",{});m=q.get("message",{});c=m.get("chat",{})
        uid=f.get("id");data=q.get("data","")
        if type(uid) is not int or f.get("is_bot") or c.get("type")!="private" or c.get("id")!=uid or not self.permitted(uid):return False
        if not isinstance(data,str) or not isinstance(q.get("id"),str) or type(m.get("message_id")) is not int:return False
        if data.startswith("wact:"):
            self.api("answerCallbackQuery",{"callback_query_id":q["id"]});self.handle_action(uid,data[5:]);return True
        if not data.startswith("wmenu:"):return False
        action=data[6:]
        if action.startswith("autodelay") and action[9:] in tuple(map(str,AUTO_DELAYS)):
            self.api("answerCallbackQuery",{"callback_query_id":q["id"]})
            self.dispatch({"from":f,"chat":c,"date":time.time(),"text":"/autocapturedelay "+action[9:]});return True
        commands={"s":"/s","live_start":"/live","live30":"/live30","stoplive":"/stoplive","file":"/files","drives":"/drives","apps":"/apps","awake30":"/awake30","awakeon":"/awake","awakeoff":"/awakeoff","autocapturestatus":"/autocapturestatus","autocaptureoff":"/autocaptureoff"}
        if action in commands:
            self.api("answerCallbackQuery",{"callback_query_id":q["id"]})
            self.dispatch({"from":f,"chat":c,"date":time.time(),"text":commands[action]});return True
        payload=self.menu_payload(uid,action)
        if payload is None:return False
        self.api("answerCallbackQuery",{"callback_query_id":q["id"]})
        self.api("editMessageText",dict(payload,message_id=m["message_id"]));return True
    def pair(self):
        self.code=f"{secrets.randbelow(1000000):06d}"; self.expires=time.monotonic()+300; self.attempts=0
        return self.code
    def permitted(self,uid):
        return type(uid) is int and not self.stop.is_set() and self.enabled and self.owner==uid
    def photo(self,uid,guard=None):
        if not self.permitted(uid) or not self.capture or (guard is not None and not guard()):return False
        import io
        img=ImageGrab.grab()
        img.thumbnail((1280,720))
        buf=io.BytesIO(); img.convert("RGB").save(buf,format="JPEG",quality=65)
        if not self.permitted(uid) or not self.capture or (guard is not None and not guard()):return False
        b="aso2-"+uuid.uuid4().hex
        body=(f"--{b}\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n{uid}\r\n--{b}\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"screen.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n").encode()+buf.getvalue()+f"\r\n--{b}--\r\n".encode()
        self.api("sendPhoto",body=body,ctype="multipart/form-data; boundary="+b)
        return True
    def automatic_allowed(self,uid,generation):
        return (self.connected and self.permitted(uid) and self.capture and self.auto_generation==generation and auto_config_valid(self.auto_config,self.token,uid) and desktop_unlocked() and not (self.live_thread and self.live_thread.is_alive()))
    def live(self,uid,minutes):
        self.deadline=time.monotonic()+minutes*60 if minutes else float("inf")
        if self.live_thread and self.live_thread.is_alive(): return
        self.live_stop=threading.Event()
        def run():
            self.events.put(("live","Đang Live ảnh"))
            try:
                while self.permitted(uid) and self.capture and not self.live_stop.is_set() and time.monotonic()<self.deadline:
                    self.photo(uid)
                    self.live_stop.wait(5)
            except Exception: self.events.put(("status","Live ảnh bị gián đoạn"))
            finally: self.events.put(("live","Live ảnh đã dừng"))
        self.live_thread=threading.Thread(target=run,daemon=True); self.live_thread.start()
    def receive_doc(self,uid,doc):
        if not self.permitted(uid) or not self.incoming:return False
        name=doc.get("file_name")
        size=doc.get("file_size")
        if not valid_name(name) or (size is not None and (type(size) is not int or not 0<size<=MAX_FILE)): raise ValueError("Tệp không hợp lệ")
        fid=doc.get("file_id")
        if not isinstance(fid,str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,512}",fid):raise ValueError("File ID không hợp lệ")
        meta=self.api("getFile",{"file_id":fid})
        actual=meta.get("file_size",size)
        if actual is not None and (type(actual) is not int or not 0<actual<=MAX_FILE or (size is not None and size!=actual)):raise ValueError("Dung lượng không hợp lệ")
        path=meta.get("file_path","")
        if not re.fullmatch(r"[A-Za-z0-9_./-]+",path) or any(p in ("",".","..") for p in path.split("/")): raise ValueError("Đường dẫn Telegram không hợp lệ")
        dest=pathlib.Path.home()/"Downloads"
        if not dest.is_dir() or dest.is_symlink() or getattr(dest.stat(),"st_file_attributes",0)&0x400: raise ValueError("Thư mục không hợp lệ")
        with self.net.open("https://api.telegram.org/file/bot"+self.token+"/"+path,timeout=30) as response:
            data=response.read(MAX_FILE+1)
        if not 0<len(data)<=MAX_FILE or (actual is not None and len(data)!=actual) or not self.permitted(uid) or not self.incoming: raise ValueError("Tệp thiếu dữ liệu, quá lớn hoặc đã tắt quyền")
        if not safe_entry(dest):raise ValueError("Thư mục nhận không còn khả dụng")
        stem,suffix=pathlib.Path(name).stem,pathlib.Path(name).suffix
        for i in range(1000):
            target=dest/(name if i==0 else f"{stem} ({i}){suffix}")
            try:
                with target.open("xb") as f: f.write(data)
                self.events.put(("status","Đã nhận "+target.name)); return True
            except FileExistsError: continue
        raise ValueError("Quá nhiều tên trùng")
    def dispatch(self,m):
        uid=private_sender(m)
        if uid is None: return
        text=m.get("text","")
        if not isinstance(text,str): return
        cmd,*args=text.strip().split(maxsplit=1) if text.strip() else [""]
        if cmd.startswith("/"):
            cmd,separator,target=cmd.partition("@")
            if separator and target.lower()!=self.name.lower():return
        cmd=cmd.lower()
        if cmd=="/pair" and self.code and time.monotonic()<self.expires and self.attempts<5:
            self.attempts+=1
            if args and re.fullmatch(r"[0-9]{6}",args[0]) and secrets.compare_digest(args[0],self.code):
                if self.owner!=uid:
                    self.enabled=False;self.capture=False;self.incoming=False;self.file_allowed=False;self.apps_allowed=False
                    self.drive_allowed={};self.actions.clear();self.albums=AlbumRouter();self.live_stop.set()
                    self.auto_config={};self.auto_generation=getattr(self,"auto_generation",0)+1
                self.owner=uid;self.code=None;self.events.put(("pair",uid));self.reply(uid,"Đã ghép đôi ASO2 Windows. Bật quyền điều khiển trên máy.");return
        if not self.permitted(uid):return
        doc=media_document(m)
        if doc is not None:
            caption=chat_caption(m.get("caption",""),self.name);group=m.get("media_group_id")
            if isinstance(group,str) and 0<len(group)<=80:
                if not self.albums.add(uid,group,doc,caption,time.monotonic()):self.reply(uid,"Lô đã kết thúc hoặc hàng đợi đầy.")
            else:self.deliver_batch(uid,[doc],caption)
            return
        if self.direct_menu(uid,cmd):return
        if cmd=="/autocapturestatus":self.api("sendMessage",self.menu_payload(uid,"autocapture"));return
        if cmd=="/autocapturedelay":
            if len(args)!=1 or args[0] not in tuple(map(str,AUTO_DELAYS)):return
            cfg=getattr(self,"auto_config",{})
            if not self.capture or not auto_config_valid(cfg,self.token,uid) or cfg.get("remoteDelay") is not True:
                self.reply(uid,"Chưa cho phép đổi thời gian từ Telegram. Bật tùy chọn và Lưu trên Windows.");return
            self.events.put(("autocapturedelay",(self,uid,int(args[0]))));return
        if cmd=="/autocaptureoff":
            self.auto_generation=getattr(self,"auto_generation",0)+1
            delay=getattr(self,"auto_config",{}).get("delay",30)
            self.auto_config={"enabled":False,"delay":delay}
            self.events.put(("autocaptureoff",(self,uid)));return
        if cmd in ("/status","/version","/settings"):
            self.reply(uid,f"ASO2 {VERSION}\nBot đã kết nối\nAI: {self.ai_config.get('provider','off')}\nLive ảnh: "+("đang chạy" if self.live_thread and self.live_thread.is_alive() else "tắt"));return
        if cmd=="/newchat":self.ai.reset(uid);return
        prompt=chat_caption(text,self.name)
        if prompt is not None:
            if prompt:self.ai.submit(uid,prompt)
            else:self.reply(uid,"Gửi file hoặc ảnh với chú thích /c hay /chat để AI phân tích.")
            return
        if cmd=="/files":self.file_home(uid);return
        if cmd=="/drives":self.drives_home(uid);return
        if cmd=="/apps":self.apps_page(uid);return
        if cmd=="/awakestatus":
            d=self.awake_until
            self.reply(uid,"Giữ sáng: "+("tắt" if d is None else "liên tục" if d==float("inf") else str(max(0,int(d-time.monotonic())))+" giây"));return
        if cmd=="/awakeoff":self.events.put(("awake",(self,uid,None)));return
        if cmd.startswith("/awake"):
            n=timed_command(cmd,args,"/awake")
            if n is None:self.reply(uid,"Thời lượng hợp lệ 1–1440 phút.")
            else:self.events.put(("awake",(self,uid,n)))
            return
        if cmd=="/s":
            if self.capture:self.photo(uid)
            else:self.reply(uid,"Bật quyền chia sẻ màn hình trên máy trước.")
            return
        if cmd in ("/liveoff","/stoplive"):
            self.auto_generation=getattr(self,"auto_generation",0)+1
            self.live_stop.set();self.reply(uid,"Đã yêu cầu dừng Live ảnh.");return
        if cmd.startswith("/live"):
            n=timed_command(cmd,args,"/live")
            if n is None:self.reply(uid,"Thời lượng hợp lệ 1–1440 phút.");return
            if self.capture:self.live(uid,n)
            else:self.reply(uid,"Bật quyền chia sẻ màn hình trên máy trước.")
            return
        normal=plain_text({"message":m},self.owner)
        if normal is not None:self.ai.submit(uid,normal)
        elif cmd.startswith("/"):self.reply(uid,"Lệnh chưa hỗ trợ trên Windows. Xem /help.")
    def run(self):
        offset=None
        while not self.stop.is_set():
            try:
                if offset is None:
                    self.name=self.api("getMe")["username"]
                    self.api("setMyCommands",{"commands":[{"command":c,"description":d} for c,d in COMMANDS]})
                    old=self.api("getUpdates",{"offset":-1,"timeout":0,"allowed_updates":["message","callback_query"]}) or []
                    offset=max([0]+[u["update_id"]+1 for u in old])
                self.connected=True
                self.events.put(("status","Bot @"+self.name+" · đã kết nối"))
                updates=self.api("getUpdates",{"offset":offset,"timeout":3,"allowed_updates":["message","callback_query"]}) or []
                for u in updates:
                    offset=max(offset,u["update_id"]+1)
                    try:
                        if "callback_query" in u: self.menu_callback(u["callback_query"])
                        else: self.dispatch(u.get("message",{}))
                    except Exception: self.events.put(("status","Một yêu cầu không thực hiện được"))
                for uid,docs,caption,overflow in self.albums.due(time.monotonic()):self.deliver_batch(uid,docs,caption,overflow)
            except Exception:
                self.connected=False
                self.events.put(("status","Bot mất kết nối · đang thử lại"))
                self.stop.wait(3)

class App:
    def __init__(self,root):
        self.root=root; self.cfg=load(); self.events=queue.Queue(); self.bot=None; self.awake_until=None
        root.title("ASO2 Windows · "+VERSION); root.geometry("880x550"); root.minsize(720,460); root.configure(bg=BG)
        self.status=tk.StringVar(value="Chưa kết nối Telegram"); self.live_state=tk.StringVar(value="Live ảnh đã tắt")
        self.remote=tk.BooleanVar(value=False); self.capture=tk.BooleanVar(value=False); self.receive=tk.BooleanVar(value=False)
        self.folder=tk.StringVar(value=str(pathlib.Path.home()/"Downloads"))
        self.file_allowed=tk.BooleanVar(value=False);self.apps_allowed=tk.BooleanVar(value=False)
        self.selected_drives={}
        self.drive_status=tk.StringVar(value="Chưa chọn ổ chia sẻ")
        saved=self.cfg.get("ai_provider","off")
        self.ai_config={"provider":saved if saved in ("chatgpt","gemini_cli") else "off","openai_model":self.cfg.get("openai_model",""),"gemini_model":self.cfg.get("gemini_model","")}
        self.ai_window=None;self.ai_task=None
        self.auto_config=self.cfg.get("auto_capture",{});self.auto_pending=None;self.auto_banner=None;self.auto_thread=None;self.auto_result=queue.Queue();self.sleep_sample=sleep_offset()
        self.window_handle=None;self.native_window_style=None
        self.title_strip=tk.Frame(root,bg=BG,height=34)
        self.title_strip.pack(side="top",fill="x");self.title_strip.pack_propagate(False)
        self.window_label=tk.Label(self.title_strip,text="ASO2",bg=BG,fg="#a69cb7",font=("Segoe UI",10))
        self.window_label.pack(side="left",padx=13)
        for widget in (self.title_strip,self.window_label):
            widget.bind("<ButtonPress-1>",self.drag_window)
            widget.bind("<Double-Button-1>",self.toggle_maximize)
        for title,command,description in (("×",self.close,"Đóng"),("□",self.toggle_maximize,"Phóng to / khôi phục"),("−",root.iconify,"Thu nhỏ")):
            control=tk.Button(self.title_strip,text=title,command=command,bg=BG,fg=FG,activebackground=PANEL,activeforeground=FG,bd=0,highlightthickness=0,width=5,font=("Segoe UI",12),takefocus=True)
            control.pack(side="right",fill="y")
        self.sidebar=tk.Frame(root,bg=PANEL,width=185); self.sidebar.pack(side="left",fill="y"); self.sidebar.pack_propagate(False)
        tk.Label(self.sidebar,text="ASO2",font=("Segoe UI",23,"bold"),bg=PANEL,fg=FG).pack(anchor="w",padx=20,pady=(24,5))
        tk.Label(self.sidebar,text="WINDOWS",bg=PANEL,fg="#b4a3df").pack(anchor="w",padx=22,pady=(0,20))
        self.body=tk.Frame(root,bg=BG); self.body.pack(side="left",fill="both",expand=True,padx=28,pady=24)
        for page in ("Trang chủ","Live","File","Ứng dụng","Cài đặt"):
            tk.Button(self.sidebar,text=page,anchor="w",bg=PANEL,fg=FG,activebackground=PURPLE,activeforeground="white",bd=0,padx=22,pady=13,command=lambda p=page:self.show(p)).pack(fill="x")
        tk.Label(self.sidebar,text=VERSION,bg=PANEL,fg="#a69cb7").pack(side="bottom",pady=15)
        self.show("Trang chủ"); root.after(200,self.tick); root.protocol("WM_DELETE_WINDOW",self.close)
        root.after(100,self.resume_auto)
        self.apply_borderless()
    def apply_borderless(self):
        # Remove only the native caption. Keep the real resizable top-level
        # window, system menu, taskbar, Alt-Tab and keyboard window controls.
        try:
            import win32gui,win32con
            self.root.update_idletasks()
            hwnd=win32gui.GetAncestor(self.root.winfo_id(),2)
            if not hwnd:raise RuntimeError("No top-level window")
            style=win32gui.GetWindowLong(hwnd,win32con.GWL_STYLE)
            self.window_handle=hwnd;self.native_window_style=style
            win32gui.SetWindowLong(hwnd,win32con.GWL_STYLE,(style & ~win32con.WS_CAPTION)|win32con.WS_THICKFRAME|win32con.WS_SYSMENU|win32con.WS_MINIMIZEBOX|win32con.WS_MAXIMIZEBOX)
            win32gui.SetWindowPos(hwnd,0,0,0,0,0,win32con.SWP_NOMOVE|win32con.SWP_NOSIZE|win32con.SWP_NOZORDER|win32con.SWP_NOACTIVATE|win32con.SWP_FRAMECHANGED)
        except Exception:
            # If the host rejects the styling, retain a usable native window.
            if self.window_handle and self.native_window_style is not None:
                with contextlib.suppress(Exception):
                    win32gui.SetWindowLong(self.window_handle,win32con.GWL_STYLE,self.native_window_style)
                    win32gui.SetWindowPos(self.window_handle,0,0,0,0,0,win32con.SWP_NOMOVE|win32con.SWP_NOSIZE|win32con.SWP_NOZORDER|win32con.SWP_FRAMECHANGED)
            self.window_handle=None;self.title_strip.pack_forget()
    def drag_window(self,event):
        if self.window_handle:
            try:
                import win32gui,win32con
                win32gui.ReleaseCapture()
                point=(event.x_root & 0xffff)|((event.y_root & 0xffff)<<16)
                win32gui.SendMessage(self.window_handle,win32con.WM_NCLBUTTONDOWN,win32con.HTCAPTION,point)
            except Exception:pass
    def toggle_maximize(self,event=None):
        self.root.state("normal" if self.root.state()=="zoomed" else "zoomed")
    def label(self,text,**kw):
        tk.Label(self.body,text=text,bg=BG,fg=FG,anchor="w",font=("Segoe UI",11),**kw).pack(fill="x",pady=6)
    def button(self,text,cmd):
        tk.Button(self.body,text=text,command=cmd,bg=PURPLE,fg="white",activebackground="#8b68df",activeforeground="white",bd=0,padx=14,pady=9).pack(anchor="w",pady=6)
    def check(self,text,var):
        tk.Checkbutton(self.body,text=text,variable=var,command=self.sync,bg=BG,fg=FG,activebackground=BG,activeforeground=FG,selectcolor=PANEL).pack(anchor="w",pady=5)
    def show(self,page):
        for w in self.body.winfo_children():w.destroy()
        tk.Label(self.body,text=page,bg=BG,fg=FG,font=("Segoe UI",24,"bold")).pack(anchor="w",pady=(0,18))
        if page=="Trang chủ":
            self.label("",textvariable=self.status); self.label("",textvariable=self.live_state)
            self.check("Cho phép điều khiển từ chủ sở hữu Telegram",self.remote)
            self.button("Thiết lập Telegram",lambda:self.show("Cài đặt"))
            self.button("Giữ màn hình sáng 30 phút",lambda:self.keep_awake(30))
            self.button("Giữ màn hình sáng đến khi đóng ứng dụng",lambda:self.keep_awake(0))
            self.button("Tắt giữ sáng",lambda:self.keep_awake(None))
        elif page=="Live":
            self.label("",textvariable=self.live_state)
            self.check("Cho phép chụp và Live màn hình từ Telegram",self.capture)
            self.label("Live ảnh 5 giây/lần · chỉ khi đã ghép đôi và cấp quyền tại máy.")
            self.button("Dừng Live",self.stop_local_live)
            self.label("Quay video và RTMPS: chưa chuyển sang Windows.")
        elif page=="File":
            self.label("Thư mục nhận tệp Telegram")
            self.label("",textvariable=self.folder)
            self.check("Tự lưu tệp từ chủ sở hữu",self.receive)
            self.button("Mở thư mục",lambda:os.startfile(self.folder.get()))
            self.check("Cho phép duyệt 6 thư mục cơ bản",self.file_allowed)
            self.label("Hiển thị 100 mục mỗi trang Telegram.")
            self.label("",textvariable=self.drive_status)
            self.button("Chọn ổ đĩa chia sẻ",self.choose_drives)
        elif page=="Ứng dụng":
            self.label("Mở danh sách ứng dụng Windows tại máy.")
            self.button("Mở danh sách ứng dụng",lambda:subprocess.Popen(["explorer.exe","shell:AppsFolder"]))
            self.check("Cho phép mở ứng dụng Start Menu từ Telegram",self.apps_allowed)
        else:
            self.label("Bot Token (lưu trong Windows Credential Manager)")
            self.entry=tk.Entry(self.body,show="*",width=50); self.entry.pack(anchor="w",pady=5)
            try: self.entry.insert(0,keyring.get_password("ASO2-Windows","telegram") or "")
            except Exception: pass
            self.button("Cài đặt ChatGPT / Gemini",self.configure_ai)
            self.button("Ảnh khi khởi động / thức dậy",self.configure_auto_capture)
            self.button("Kết nối bot",self.connect)
            self.button("Tạo mã ghép đôi 6 số",self.pair)
            self.button("Ngắt kết nối và thu hồi quyền",self.disconnect)
            self.label("",textvariable=self.status)
    def configure_ai(self,refresh=True):
        if self.ai_window is not None and self.ai_window.winfo_exists():
            self.ai_window.lift();return
        win=tk.Toplevel(self.root);self.ai_window=win;win.title("Chat AI");win.geometry("560x480")
        provider=tk.StringVar(value=self.ai_config["provider"])
        ttk.Label(win,text="AI đang sử dụng").pack(anchor="w",padx=16,pady=(12,0))
        ttk.Combobox(win,textvariable=provider,values=("off","chatgpt","gemini_cli"),state="readonly").pack(fill="x",padx=16,pady=5)
        status=tk.StringVar(value="Đăng nhập tài khoản, tải model và lưu.")
        catalog={"openai":[],"gemini":[]};fields={}
        for p,label in (("openai","ChatGPT · gói đăng nhập"),("gemini","Gemini · Antigravity")):
            ttk.Label(win,text=label).pack(anchor="w",padx=16,pady=(10,0))
            field=ttk.Combobox(win,state="readonly",values=());field.pack(fill="x",padx=16,pady=5);fields[p]=field
        ttk.Label(win,textvariable=status,wraplength=510).pack(fill="x",padx=16,pady=8)
        controls=ttk.Frame(win);controls.pack(pady=4)
        def apply_catalog(result):
            rows,errors=result
            for p in fields:
                previous=fields[p].get() or self.ai_config.get(p+"_model","")
                ids=rows.get(p,[])
                catalog[p]=ids;fields[p].configure(values=ids)
                fields[p].set(previous if previous in ids else "")
            status.set(" · ".join(f"{p}: {len(catalog[p])} model" if catalog[p] else errors.get(p,"Chưa đăng nhập") for p in fields))
        def fetch_catalog():
            rows={};errors={}
            for p,fn in (("openai",lambda:[x["id"] for x in chatgpt.models(BASE)]),("gemini",gemini.catalog)):
                try:rows[p]=[x for x in fn() if isinstance(x,str) and re.fullmatch(r"[A-Za-z0-9._-]{1,100}",x)]
                except gemini.GeminiError as ex:errors[p]="Gemini: "+str(ex)
                except Exception:errors[p]="ChatGPT: chưa có phiên hợp lệ" if p=="openai" else "Gemini: không tải được danh sách model."
            return rows,errors
        def launch(fn,done):
            if self.ai_task is not None:
                status.set("Đang xử lý một yêu cầu tài khoản.");return
            output=queue.Queue(maxsize=1);self.ai_task=output
            def run():
                try:output.put((True,fn()))
                except Exception as ex:
                    output.put((False,str(ex) if isinstance(ex,(chatgpt.SessionError,gemini.GeminiError)) else "Không hoàn thành yêu cầu tài khoản."))
            def poll():
                try:ok,value=output.get_nowait()
                except queue.Empty:self.root.after(200,poll);return
                self.ai_task=None
                if not win.winfo_exists():return
                if ok:done(value)
                else:status.set(value)
            threading.Thread(target=run,daemon=True).start();self.root.after(200,poll)
        def refresh_models():
            if self.ai_task is not None:return
            status.set("Đang tải model từ tài khoản…");launch(fetch_catalog,apply_catalog)
        def login():
            status.set("Hoàn tất cấp quyền trong trình duyệt.")
            launch(lambda:chatgpt.sign_in(BASE),lambda _:refresh_models())
        def save_choice():
            p=provider.get();models={k:fields[k].get() for k in fields}
            if p!="off":
                k="openai" if p=="chatgpt" else "gemini"
                if not models[k] or models[k] not in catalog[k]:status.set("Đăng nhập và chọn model đã xác minh.");return False
            cfg={"provider":p,**{k+"_model":models[k] for k in fields}}
            try:
                settings=dict(self.cfg,ai_provider=p,openai_model=cfg["openai_model"],gemini_model=cfg["gemini_model"])
                save(settings);self.cfg=settings;self.ai_config=cfg
                if self.bot:self.bot.ai_config=dict(cfg)
                status.set("Đã lưu AI theo tài khoản.");return True
            except Exception:status.set("Không lưu được cài đặt AI.");return False
        def logout():
            if self.ai_task is not None:return
            provider.set("off")
            if not save_choice():return
            launch(lambda:chatgpt.logout(BASE),lambda x:(apply_catalog(({},{})),status.set("Đã đăng xuất." if x.get("revoked") else "Đã tắt AI; chưa xác nhận thu hồi phiên từ xa.")))
        def gemini_setup():
            try:gemini.executable()
            except gemini.GeminiError:
                webbrowser.open("https://antigravity.google/docs/getting-started/?tab=cli");return
            messagebox.showinfo("Gemini","Mở Terminal Windows, chạy agy login để đăng nhập Google. Sau đó tải model trong ASO2.",parent=win)
        for title,fn in (("Đăng nhập ChatGPT",login),("Kết nối Gemini",gemini_setup),("Tải model",refresh_models)):
            ttk.Button(controls,text=title,command=fn).pack(side="left",padx=3)
        controls2=ttk.Frame(win);controls2.pack(pady=8)
        ttk.Button(controls2,text="Lưu AI",command=save_choice).pack(side="left",padx=5)
        ttk.Button(controls2,text="Đăng xuất ChatGPT",command=logout).pack(side="left",padx=5)
        ttk.Label(win,text="Không dùng API key dự phòng. Gemini CLI chỉ đọc văn bản UTF-8 ≤256 KiB.",wraplength=510).pack(padx=15,pady=5)
        def periodic():
            if win.winfo_exists():
                refresh_models();win.after(120000,periodic)
        if refresh:win.after(50,periodic)
    def auto_config_save(self,value):
        try:
            cfg=dict(self.cfg,auto_capture=value);save(cfg);self.cfg=cfg;self.auto_config=value
            if self.bot:self.bot.auto_config=dict(value)
            return True
        except Exception:
            self.status.set("Không lưu được tùy chọn ảnh tự động.");return False
    def cancel_auto(self):
        self.auto_pending=None
        if self.bot:self.bot.auto_generation+=1
        if self.auto_banner is not None:
            with contextlib.suppress(tk.TclError):self.auto_banner.destroy()
            self.auto_banner=None
    def disable_auto(self):
        self.cancel_auto()
        delay=self.auto_config.get("delay",30) if isinstance(self.auto_config,dict) else 30
        value={"enabled":False,"delay":delay if delay in AUTO_DELAYS else 30}
        self.auto_config=value
        if self.bot:self.bot.auto_config=dict(value)
        ok=self.auto_config_save(value)
        if ok:self.status.set("Đã tắt ảnh tự động và hủy lịch đang chờ.")
        return ok
    def configure_auto_capture(self):
        win=tk.Toplevel(self.root);win.title("Ảnh khi khởi động / thức dậy");win.geometry("560x400")
        enabled=tk.BooleanVar(value=auto_default_selected(self.auto_config))
        saved_delay=self.auto_config.get("delay",30) if isinstance(self.auto_config,dict) else 30
        choices={auto_delay_label(n):n for n in AUTO_DELAYS}
        delay=tk.StringVar(value=auto_delay_label(saved_delay if saved_delay in AUTO_DELAYS else 30))
        ttk.Checkbutton(win,text="Tự gửi một ảnh màn hình sau khi bot sẵn sàng",variable=enabled).pack(anchor="w",padx=16,pady=14)
        ttk.Label(win,text="Thời gian chờ").pack(anchor="w",padx=16)
        grid=tk.Frame(win,bg=BG);grid.pack(fill="x",padx=16,pady=6)
        buttons={}
        def highlight(*_):
            for label,button in buttons.items():
                button.configure(bg=PURPLE if label==delay.get() else PANEL)
        for i,label in enumerate(choices):
            button=tk.Button(grid,text=label,command=lambda value=label:delay.set(value),fg=FG,bg=PANEL,relief="flat",padx=6,pady=8)
            button.grid(row=i//4,column=i%4,sticky="ew",padx=3,pady=3);buttons[label]=button
        for i in range(4):grid.columnconfigure(i,weight=1)
        delay.trace_add("write",highlight);highlight()
        remote_delay=tk.BooleanVar(value=isinstance(self.auto_config,dict) and self.auto_config.get("remoteDelay") is True)
        ttk.Checkbutton(win,text="Cho phép đổi thời gian qua Telegram",variable=remote_delay).pack(anchor="w",padx=16,pady=4)
        ttk.Label(win,text="Chỉ gửi khi màn hình mở khóa, bot đã ghép đôi, không đang Live. Khi mở ASO2 lần sau, tự kết nối lại với quyền màn hình đã lưu; không khôi phục quyền file/app.",wraplength=480).pack(anchor="w",padx=16,pady=8)
        def apply():
            if not enabled.get():self.disable_auto();win.destroy();return
            bot=self.bot
            if not bot or not bot.permitted(bot.owner) or not bot.capture:
                messagebox.showwarning("ASO2","Ghép đôi bot và bật chia sẻ màn hình trên máy trước.",parent=win);return
            if not auto_config_valid(self.auto_config,bot.token,bot.owner):
                if not messagebox.askyesno("ASO2","Cho phép gửi một ảnh tự động tới chủ bot sau khởi động/thức dậy, và lưu quyền kết nối màn hình cho lần mở ASO2 sau?",parent=win):return
            if delay.get() not in choices:return
            self.cancel_auto()
            if self.auto_config_save({"enabled":True,"owner":bot.owner,"binding":auto_binding(bot.token),"delay":choices[delay.get()],"remoteDelay":remote_delay.get()}):
                self.status.set("Đã bật ảnh tự động cho lần khởi động/thức dậy tiếp theo.");win.destroy()
        controls=ttk.Frame(win);controls.pack(pady=10)
        ttk.Button(controls,text="Lưu / xác nhận",command=apply).pack(side="left",padx=5)
        ttk.Button(controls,text="Tắt ảnh tự động",command=lambda:(self.disable_auto(),win.destroy())).pack(side="left",padx=5)
    def resume_auto(self):
        if self.bot or not isinstance(self.auto_config,dict):return
        try:token=keyring.get_password("ASO2-Windows","telegram") or ""
        except Exception:return
        uid=self.auto_config.get("owner")
        if not TOKEN.fullmatch(token) or not auto_config_valid(self.auto_config,token,uid):return
        bot=Bot(token,self.events);bot.owner=uid;bot.ai_config=dict(self.ai_config)
        self.bot=bot;self.remote.set(True);self.capture.set(True);self.sync()
        threading.Thread(target=bot.run,daemon=True).start()
        self.schedule_auto("launch")
    def schedule_auto(self,kind):
        bot=self.bot
        if not bot or not bot.permitted(bot.owner) or not bot.capture or not auto_config_valid(bot.auto_config,bot.token,bot.owner):return
        self.cancel_auto()
        self.auto_pending=[bot,bot.owner,bot.auto_generation,kind,time.monotonic()+auto_expiry(bot.auto_config["delay"]),None]
    def tick_auto(self):
        current=sleep_offset()
        if resumed(self.sleep_sample,current):self.schedule_auto("wake")
        self.sleep_sample=current
        try:
            while True:
                ok=self.auto_result.get_nowait()
                self.status.set("Đã gửi ảnh tự động." if ok else "Đã bỏ qua hoặc không gửi được ảnh tự động.")
        except queue.Empty:pass
        if self.auto_thread is not None and not self.auto_thread.is_alive():
            self.auto_thread=None
            if self.auto_banner is not None:
                with contextlib.suppress(tk.TclError):self.auto_banner.destroy()
                self.auto_banner=None
        if not self.auto_pending:return
        bot,uid,generation,kind,expires,due=self.auto_pending
        now=time.monotonic()
        if self.bot is not bot or bot.auto_generation!=generation or not bot.permitted(uid) or not bot.capture or not auto_config_valid(bot.auto_config,bot.token,uid) or now>=expires:
            self.cancel_auto();return
        if not bot.connected:
            self.auto_pending[5]=None
            if self.auto_banner is not None:self.auto_banner.destroy();self.auto_banner=None
            return
        if due is None:
            self.auto_pending[5]=now+bot.auto_config["delay"]
            if desktop_unlocked():
                banner=tk.Toplevel(self.root);self.auto_banner=banner
                banner.title("ASO2 · Ảnh tự động");banner.geometry("420x130");banner.attributes("-topmost",True)
                ttk.Label(banner,text="ASO2 sẽ gửi một ảnh màn hình sau "+auto_delay_label(bot.auto_config["delay"])+".",wraplength=390).pack(pady=12)
                ttk.Button(banner,text="Hủy lần chụp này",command=self.cancel_auto).pack()
                banner.protocol("WM_DELETE_WINDOW",self.cancel_auto)
            return
        if now<due:return
        self.auto_pending=None
        if self.auto_banner is None or not bot.automatic_allowed(uid,generation) or self.auto_thread is not None:
            self.cancel_auto();self.status.set("Đã bỏ qua ảnh tự động: màn hình chưa sẵn sàng hoặc đang Live.");return
        def send():
            try:
                guard=lambda:bot.automatic_allowed(uid,generation)
                if guard():bot.reply(uid,"ASO2: ảnh tự động sau khởi động/thức dậy theo cài đặt trên Windows.")
                self.auto_result.put(bool(bot.photo(uid,guard=guard)))
            except Exception:self.auto_result.put(False)
        self.auto_thread=threading.Thread(target=send,daemon=True);self.auto_thread.start()
    def connect(self):
        token=self.entry.get().strip()
        if not TOKEN.fullmatch(token): messagebox.showerror("ASO2","Token không hợp lệ"); return
        self.disconnect(revoke=bool(self.bot or self.auto_config))
        try:keyring.set_password("ASO2-Windows","telegram",token)
        except Exception: messagebox.showwarning("ASO2","Không lưu được token. Chỉ dùng phiên hiện tại.")
        self.bot=Bot(token,self.events); self.bot.ai_config=dict(self.ai_config);self.sync()
        threading.Thread(target=self.bot.run,daemon=True).start()
    def pair(self):
        if not self.bot: messagebox.showinfo("ASO2","Kết nối bot trước."); return
        code=self.bot.pair(); messagebox.showinfo("ASO2","Gửi /pair "+code+" vào bot riêng trong 5 phút.")
    def disconnect(self,revoke=True):
        if revoke:self.disable_auto()
        else:self.cancel_auto()
        if self.bot:self.bot.stop.set();self.bot.live_stop.set()
        self.bot=None; self.remote.set(False); self.capture.set(False); self.receive.set(False);self.file_allowed.set(False);self.apps_allowed.set(False)
        self.selected_drives={};self.drive_status.set("Chưa chọn ổ chia sẻ")
        self.status.set("Chưa kết nối Telegram")
    def sync(self):
        if self.bot:
            self.bot.enabled=self.remote.get(); self.bot.capture=self.capture.get(); self.bot.incoming=self.receive.get(); self.bot.directory=self.folder.get()
            self.bot.file_allowed=self.file_allowed.get();self.bot.apps_allowed=self.apps_allowed.get();self.bot.drive_allowed=dict(self.selected_drives)
            if not self.bot.enabled or not self.bot.capture:
                self.bot.live_stop.set()
                if isinstance(self.auto_config,dict) and self.auto_config.get("enabled") is True:self.disable_auto()
            self.bot.auto_config=dict(self.auto_config) if isinstance(self.auto_config,dict) else {}
    def stop_local_live(self):
        self.cancel_auto()
        if self.bot:self.bot.live_stop.set()
    def choose_drives(self):
        available=local_drives()
        win=tk.Toplevel(self.root);win.title("Chọn ổ đĩa chia sẻ");win.geometry("460x460")
        ttk.Label(win,text="Chọn ổ cho phép chủ bot duyệt và tải file.",wraplength=420).pack(pady=10)
        ttk.Label(win,text="Chỉ ổ cục bộ; không chia sẻ mạng hoặc cấp thêm quyền hệ thống.",wraplength=420).pack(pady=4)
        body=tk.Frame(win);body.pack(fill="both",expand=True,padx=18)
        canvas=tk.Canvas(body,highlightthickness=0);bar=ttk.Scrollbar(body,orient="vertical",command=canvas.yview)
        canvas.configure(yscrollcommand=bar.set);bar.pack(side="right",fill="y");canvas.pack(side="left",fill="both",expand=True)
        inner=ttk.Frame(canvas);canvas.create_window((0,0),window=inner,anchor="nw")
        inner.bind("<Configure>",lambda e:canvas.configure(scrollregion=canvas.bbox("all")))
        choices={}
        for letter,(serial,label) in available.items():
            var=tk.BooleanVar(value=authorized_drive(letter,self.selected_drives,available));choices[letter]=var
            ttk.Checkbutton(inner,text="Ổ "+letter+" "+label,variable=var).pack(anchor="w",pady=5)
        def apply():
            current=local_drives()
            self.selected_drives={letter:available[letter][0] for letter,var in choices.items() if var.get() and authorized_drive(letter,{letter:available[letter][0]},current)}
            self.drive_status.set("Ổ chia sẻ: "+", ".join(self.selected_drives) if self.selected_drives else "Chưa chọn ổ chia sẻ")
            self.sync();win.destroy()
        controls=ttk.Frame(win);controls.pack(pady=12)
        ttk.Button(controls,text="Bỏ chọn tất cả",command=lambda:[v.set(False) for v in choices.values()]).pack(side="left",padx=4)
        ttk.Button(controls,text="Lưu lựa chọn",command=apply).pack(side="left",padx=4)
    def choose(self):
        p=filedialog.askdirectory()
        if p:self.folder.set(p);self.sync()
    def keep_awake(self,minutes):
        flags=0x80000000|(2 if minutes is not None else 0)
        if not ctypes.windll.kernel32.SetThreadExecutionState(flags):
            messagebox.showerror("ASO2","Windows không chấp nhận yêu cầu giữ sáng."); return False
        self.awake_until=None if minutes is None else time.monotonic()+minutes*60 if minutes else float("inf")
        if self.bot:self.bot.awake_until=self.awake_until
        self.status.set("Đã tắt giữ sáng" if minutes is None else "Đang giữ màn hình sáng")
        return True
    def tick(self):
        while True:
            try:k,v=self.events.get_nowait()
            except queue.Empty:break
            if k=="status" and self.bot:self.status.set(v)
            elif k=="live":self.live_state.set(v)
            elif k=="autocapturedelay":
                bot,uid,n=v
                if self.bot is bot and bot.permitted(uid):
                    cfg=self.auto_config
                    if bot.capture and auto_config_valid(cfg,bot.token,uid) and cfg.get("remoteDelay") is True and n in AUTO_DELAYS:
                        self.cancel_auto()
                        ok=self.auto_config_save(dict(cfg,delay=n))
                        if ok:
                            self.status.set("Đã lưu thời gian cho lần khởi động/thức dậy tiếp theo.")
                            threading.Thread(target=lambda b=bot,u=uid:b.api("sendMessage",b.menu_payload(u,"autocapture")),daemon=True).start()
                        else:threading.Thread(target=bot.reply,args=(uid,"Không lưu được thời gian."),daemon=True).start()
            elif k=="autocaptureoff":
                bot,uid=v
                if self.bot is bot and bot.permitted(uid):
                    ok=self.disable_auto()
                    message="Đã tắt ảnh tự động và hủy lịch đang chờ." if ok else "Đã hủy lịch hiện tại nhưng chưa lưu được trạng thái tắt."
                    threading.Thread(target=bot.reply,args=(uid,message),daemon=True).start()
            elif k=="awake":
                bot,uid,minutes=v
                if self.bot is bot and bot.permitted(uid):
                    ok=self.keep_awake(minutes)
                    if bot.permitted(uid):
                        threading.Thread(target=bot.reply,args=(uid,"Đã áp dụng tùy chọn giữ sáng." if ok else "Windows từ chối tùy chọn giữ sáng."),daemon=True).start()
            elif k=="pair" and self.bot and self.bot.owner==v:
                if not self.bot.enabled:
                    if isinstance(self.auto_config,dict) and self.auto_config.get("enabled") is True:self.disable_auto()
                    for var in (self.remote,self.capture,self.receive,self.file_allowed,self.apps_allowed):var.set(False)
                    self.selected_drives={};self.drive_status.set("Chưa chọn ổ chia sẻ");self.sync()
                self.status.set("Đã ghép đôi chủ sở hữu · bật quyền tại Trang chủ")
        if self.awake_until is not None and time.monotonic()>=self.awake_until:self.keep_awake(None)
        self.tick_auto()
        self.root.after(200,self.tick)
    def close(self):
        self.disconnect(revoke=False)
        ctypes.windll.kernel32.SetThreadExecutionState(0x80000000)
        self.root.destroy()

def selftest():
    assert valid_name("ảnh cưới.jpg") and not valid_name("../a") and not valid_name("CON.txt") and not valid_name("a:stream")
    assert not private_sender({"chat":{"type":"group","id":1},"from":{"id":1},"date":time.time()})
    assert private_sender({"chat":{"type":"private","id":1},"from":{"id":1},"date":time.time()})==1
    bot=Bot.__new__(Bot); bot.owner=1; bot.enabled=True; bot.stop=threading.Event()
    bot.capture=False; bot.incoming=False; bot.live_thread=None;bot.ai_config={"provider":"off"}
    sent=[]; bot.api=lambda method,params:sent.append((method,params))
    assert bot.direct_menu(1,"/menu") and bot.direct_menu(1,"/start")
    assert not bot.direct_menu(2,"/menu") and not bot.direct_menu(1,"/s")
    q={"id":"test","from":{"id":1},"message":{"message_id":9,"chat":{"id":1,"type":"private"}},"data":"wmenu:live"}
    assert bot.menu_callback(q)
    assert sent[-1][0]=="editMessageText" and sent[-1][1]["message_id"]==9
    assert not bot.menu_callback(dict(q,data="wmenu:unknown"))
    assert not bot.menu_callback(dict(q,**{"from":{"id":2}}))
    bot.enabled=False
    assert not bot.direct_menu(1,"/menu") and not bot.menu_callback(q)
    assert len(sent)==4
    print("ASO2_WINDOWS_DIRECT_OWNER_MENU_PASS")
    assert timed_command("/live30",[],"/live")==30
    assert timed_command("/awake",[],"/awake")==0
    assert timed_command("/live1441",[],"/live") is None
    assert app_page(251,1)==(1,3,slice(100,200))
    volumes={"C:":(123,"System"),"D:":(456,"Data")}
    assert authorized_drive("D:",{"D:":456},volumes)
    assert not authorized_drive("C:",{"D:":456},volumes)
    assert not authorized_drive("D:",{"D:":999},volumes)
    assert not authorized_drive("D:",{"D:":456},{})
    assert not authorized_drive("D:\\..",{"D:":456},volumes)
    if os.name=="nt":
        drives=local_drives()
        assert all(re.fullmatch(r"[A-Z]:",d) for d in drives)
        assert drives, "No local drives detected on Windows CI"
    print("ASO2_WINDOWS_DRIVE_SCOPE_PASS")
    assert media_document({"photo":[{"file_id":"a"}]})["file_name"].endswith(".jpg")
    assert [c for c,d in COMMANDS][:3]==["menu","live","s"]
    assert COMMANDS[-1][0]=="help"
    assert attachment_prompt(chat_caption("/c"))==attachment_prompt(chat_caption("/chat"))
    from ai_chat import selftest as ai_selftest
    ai_selftest()
    chatgpt.selftest()
    gemini.selftest()
    from unittest.mock import patch
    import io
    bot.enabled=True;bot.owner=1;bot.file_allowed=True;bot.actions={}
    with tempfile.TemporaryDirectory() as temp:
        home=pathlib.Path(temp);folder=home/"Documents";folder.mkdir()
        for n in range(205):(folder/("item-%03d.txt"%n)).write_text("x")
        with patch.object(pathlib.Path,"home",return_value=home):
            sent.clear()
            def page_entries(page):
                offset=len(sent);bot.folder_page(1,"Documents",(),page)
                payloads=[p for method,p in sent[offset:] if method=="sendMessage"]
                assert len(payloads)==(2 if page<2 else 1)
                assert all(sum(map(len,p["reply_markup"]["inline_keyboard"]))<=100 for p in payloads)
                return [b["text"] for p in payloads for row in p["reply_markup"]["inline_keyboard"] for b in row if b["text"].startswith("Tải: ")]
            first,second,third=page_entries(0),page_entries(1),page_entries(2)
            assert [len(first),len(second),len(third)]==[100,100,5]
            assert len(set(first+second+third))==205
            offset=len(sent);bot.folder_page(2,"Documents",(),0);assert len(sent)==offset
            bot.file_allowed=False;bot.folder_page(1,"Documents",(),0);assert len(sent)==offset
            bot.file_allowed=True
            with patch.object(bot,"root_allowed",side_effect=lambda name:name=="D:"),patch.object(bot,"folder_path",return_value=folder):
                offset=len(sent);bot.folder_page(1,"D:",(),0)
                payloads=[p for method,p in sent[offset:] if method=="sendMessage"]
                assert len(payloads)==2 and all("100 mục/trang" in p["text"] for p in payloads)
    print("ASO2_WINDOWS_FILE_PAGE_100_PASS")

    bot.enabled=True;bot.owner=1;bot.name="testbot";bot.code=None;bot.events=queue.Queue()
    requests=[]
    class MockAI:
        def submit(self,*args):requests.append(args)
    bot.ai=MockAI()
    def msg(value,uid=1):return {"chat":{"type":"private","id":uid},"from":{"id":uid},"date":time.time(),"text":value}
    bot.dispatch(msg("hello@example.org giải thích email"))
    assert requests[-1]==(1,"hello@example.org giải thích email")
    bot.dispatch(msg("/chat@testbot xin chào"))
    assert requests[-1]==(1,"xin chào")
    bot.dispatch(msg("/chat@other không gửi"))
    assert len(requests)==2
    bot.dispatch(msg("/awake30"))
    assert bot.events.get_nowait()==("awake",(bot,1,30))
    bot.code="123456";bot.expires=time.monotonic()+60;bot.attempts=0
    bot.actions={};bot.live_stop=threading.Event();bot.capture=True;bot.incoming=True;bot.file_allowed=True;bot.apps_allowed=True;bot.drive_allowed={"D:":123}
    bot.dispatch(msg("/pair không-phải-số",2))
    assert bot.owner==1
    bot.dispatch(msg("/pair 123456",2))
    assert bot.events.get_nowait()==("pair",2)
    assert bot.owner==2 and not bot.enabled and not bot.capture and not bot.incoming and not bot.drive_allowed
    assert not bot.permitted(1) and not bot.permitted(2) and not bot.permitted(None)
    bot.owner=1;bot.enabled=True;bot.incoming=True;bot.token="fake";bot.api=lambda *a:{"file_path":"docs/a.txt","file_size":3}
    class MockNet:
        def __init__(self,raw):self.raw=raw
        def open(self,*args,**kwargs):return io.BytesIO(self.raw)
    with tempfile.TemporaryDirectory() as temp:
        home=pathlib.Path(temp);dest=home/"Downloads";dest.mkdir()
        doc={"file_name":"a.txt","file_id":"fake","file_size":3}
        with patch.object(pathlib.Path,"home",return_value=home):
            bot.net=MockNet(b"ab")
            try:bot.receive_doc(1,doc)
            except ValueError:pass
            else:raise AssertionError("truncated file accepted")
            assert not list(dest.iterdir())
            bot.net=MockNet(b"abc")
            assert bot.receive_doc(1,doc)
            assert bot.receive_doc(1,doc)
            assert (dest/"a.txt").read_bytes()==b"abc" and (dest/"a (1).txt").read_bytes()==b"abc"
    token="12345:"+("x"*30)
    cfg={"enabled":True,"owner":1,"binding":auto_binding(token),"delay":30}
    assert auto_config_valid(cfg,token,1) and not auto_config_valid(cfg,token,2)
    assert not auto_config_valid(cfg,token+"x",1)
    assert not auto_config_valid(dict(cfg,enabled=False),token,1)
    assert not auto_config_valid(dict(cfg,delay=0),token,1)
    assert all(auto_config_valid(dict(cfg,delay=n),token,1) and auto_expiry(n)>n for n in AUTO_DELAYS)
    assert auto_expiry(3600)==4200 and auto_delay_label(3600)=="60 phút"
    assert auto_default_selected({}) and not auto_default_selected({"enabled":False})
    assert resumed(1000,3000) and not resumed(1000,1005) and not resumed(None,5000)
    bot.token=token;bot.owner=1;bot.enabled=True;bot.capture=True;bot.connected=True;bot.auto_config=cfg;bot.auto_generation=4
    with patch(__name__+".desktop_unlocked",return_value=True):
        assert bot.automatic_allowed(1,4) and not bot.automatic_allowed(2,4) and not bot.automatic_allowed(1,3)
        bot.capture=False;assert not bot.automatic_allowed(1,4);bot.capture=True
    with patch(__name__+".desktop_unlocked",return_value=False):assert not bot.automatic_allowed(1,4)
    bot.name="testbot"
    assert "Bật" in bot.auto_status()
    panel=bot.menu_payload(1,"autocapture")
    assert sum(b["callback_data"].startswith("wmenu:autodelay") for row in panel["reply_markup"]["inline_keyboard"] for b in row)==11
    # Isolate the authorization scenario from previous pairing/file events.
    bot.events=queue.Queue();blocked=[];bot.api=lambda *a:blocked.append(a)
    assert bot.auto_config.get("remoteDelay") is not True
    bot.dispatch(msg("/autocapturedelay 3600"))
    assert bot.events.empty() and blocked and "Chưa cho phép" in blocked[-1][1]["text"]
    bot.auto_config=dict(bot.auto_config,remoteDelay=True)
    bot.dispatch(msg("/autocapturedelay 3600"))
    assert bot.events.get_nowait()==("autocapturedelay",(bot,1,3600))
    assert any(b["callback_data"]=="wmenu:autocaptureoff" for row in bot.menu_payload(1,"settings")["reply_markup"]["inline_keyboard"] for b in row)
    bot.dispatch(msg("/autocaptureoff"))
    assert bot.auto_config["enabled"] is False and bot.events.get_nowait()==("autocaptureoff",(bot,1))
    assert "Tắt" in bot.auto_status()
    print("ASO2_WINDOWS_AUTO_CAPTURE_SCOPE_PASS")
    print("ASO2_WINDOWS_REGRESSION_PASS")
    print("ASO2_WINDOWS_SELFTEST_PASS")

if __name__=="__main__":
    if "--selftest" in sys.argv:selftest()
    elif "--gui-smoke" in sys.argv:
        if os.name!="nt":raise SystemExit("Windows only")
        root=tk.Tk();ui=App(root)
        root.update()
        import win32gui,win32con
        assert ui.window_handle and ui.title_strip.winfo_ismapped()
        style=win32gui.GetWindowLong(ui.window_handle,win32con.GWL_STYLE)
        assert not (style & win32con.WS_CAPTION) and style & win32con.WS_THICKFRAME and style & win32con.WS_SYSMENU
        print("ASO2_WINDOWS_BORDERLESS_STYLE_PASS")
        for page in ("Trang chủ","Live","File","Ứng dụng","Cài đặt"):
            ui.show(page);root.update_idletasks();root.update()
        ui.choose_drives();root.update()
        ui.configure_ai(refresh=False);root.update()
        ui.close()
        print("ASO2_WINDOWS_GUI_SMOKE_PASS")
    else:
        if os.name!="nt":raise SystemExit("Windows only")
        app=tk.Tk(); App(app); app.mainloop()
