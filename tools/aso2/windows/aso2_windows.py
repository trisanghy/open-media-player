"""ASO2 Windows preview, forked from macOS checkpoint 1.0.23.
Local UI and explicitly consented Telegram controls. GPL-3.0-or-later.
"""
import ctypes, hashlib, json, os, pathlib, queue, re, secrets, subprocess, sys, threading, time
import tkinter as tk
from tkinter import ttk, filedialog, messagebox
import urllib.request, urllib.parse, ssl, tempfile, uuid
import certifi
from PIL import ImageGrab
import keyring

VERSION = "1.0.24-win.1"
MAC_CHECKPOINT = "5159f660b7b63904df7b0c183d61f10128304ecc"
BASE = pathlib.Path(os.environ.get("LOCALAPPDATA", pathlib.Path.home())) / "ASO2-Windows"
MAX_FILE = 20 * 1024 * 1024
BG, PANEL, FG, PURPLE = "#15131e", "#211d30", "#eeeaf7", "#7651cd"
TOKEN = re.compile(r"[0-9]{5,20}:[A-Za-z0-9_-]{20,100}")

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
    try: return json.loads((BASE/"settings.json").read_text(encoding="utf-8"))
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
        self.live_stop=threading.Event(); self.live_thread=None; self.name=""
        self.net=opener()
    def api(self,method,data=None,body=None,ctype="application/json"):
        req=urllib.request.Request("https://api.telegram.org/bot"+self.token+"/"+method,
            data=body if body is not None else json.dumps(data or {}).encode(),headers={"Content-Type":ctype},method="POST")
        with self.net.open(req,timeout=18) as res: result=json.loads(res.read(2_000_000))
        if not result.get("ok"): raise ValueError("Telegram từ chối yêu cầu")
        return result.get("result")
    def reply(self,uid,s):
        if not self.stop.is_set(): self.api("sendMessage",{"chat_id":uid,"text":s})
    def menu_payload(self,uid,page="home"):
        if not self.permitted(uid): return None
        sections={
            "home": ("ASO2 Windows · "+VERSION, [("Live","live"),("File","file"),("Trạng thái","status")]),
            "live": ("Live ảnh: "+("đang chạy" if self.live_thread and self.live_thread.is_alive() else "tắt")+"\n/s · /live [phút] · /liveoff\nChỉ hoạt động khi đã cấp quyền trên máy.",[("Menu chính","home")]),
            "file": ("Nhận tệp: "+("đã bật" if self.incoming else "đã tắt")+"\nGửi tệp sau khi bật nhận file trên máy.",[("Menu chính","home")]),
            "status": ("ASO2 "+VERSION+"\nTelegram đã kết nối\nChia sẻ màn hình: "+("bật" if self.capture else "tắt"),[("Menu chính","home")]),
        }
        if page not in sections: return None
        text,buttons=sections[page]
        return {"chat_id":uid,"text":text,"reply_markup":{"inline_keyboard":[[{"text":label,"callback_data":"wmenu:"+target} for label,target in buttons]]}}
    def direct_menu(self,uid,cmd):
        if cmd not in ("/start","/menu","/help"): return False
        payload=self.menu_payload(uid)
        if payload is None: return False
        self.api("sendMessage",payload)
        return True
    def menu_callback(self,q):
        if not isinstance(q,dict): return False
        f=q.get("from",{}); m=q.get("message",{}); c=m.get("chat",{})
        uid=f.get("id"); data=q.get("data","")
        if type(uid) is not int or f.get("is_bot") or c.get("type")!="private" or c.get("id")!=uid or not self.permitted(uid): return False
        if not isinstance(data,str) or not data.startswith("wmenu:") or not isinstance(q.get("id"),str) or type(m.get("message_id")) is not int: return False
        payload=self.menu_payload(uid,data[6:])
        if payload is None: return False
        self.api("answerCallbackQuery",{"callback_query_id":q["id"]})
        self.api("editMessageText",dict(payload,message_id=m["message_id"]))
        return True
    def pair(self):
        self.code=f"{secrets.randbelow(1000000):06d}"; self.expires=time.monotonic()+300; self.attempts=0
        return self.code
    def permitted(self,uid):
        return not self.stop.is_set() and self.enabled and self.owner==uid
    def photo(self,uid):
        if not self.permitted(uid) or not self.capture: return
        import io
        img=ImageGrab.grab()
        img.thumbnail((1280,720))
        buf=io.BytesIO(); img.convert("RGB").save(buf,format="JPEG",quality=65)
        if not self.permitted(uid) or not self.capture: return
        b="aso2-"+uuid.uuid4().hex
        body=(f"--{b}\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n{uid}\r\n--{b}\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"screen.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n").encode()+buf.getvalue()+f"\r\n--{b}--\r\n".encode()
        self.api("sendPhoto",body=body,ctype="multipart/form-data; boundary="+b)
    def live(self,uid,minutes):
        if self.live_thread and self.live_thread.is_alive(): return
        self.live_stop=threading.Event()
        def run():
            end=time.monotonic()+minutes*60 if minutes else float("inf")
            self.events.put(("live","Đang Live ảnh"))
            try:
                while self.permitted(uid) and self.capture and not self.live_stop.is_set() and time.monotonic()<end:
                    self.photo(uid)
                    self.live_stop.wait(5)
            except Exception: self.events.put(("status","Live ảnh bị gián đoạn"))
            finally: self.events.put(("live","Live ảnh đã dừng"))
        self.live_thread=threading.Thread(target=run,daemon=True); self.live_thread.start()
    def receive(self,uid,m):
        if not self.permitted(uid) or not self.incoming or not self.directory: return
        doc=m.get("document")
        if not isinstance(doc,dict):
            photos=m.get("photo")
            if isinstance(photos,list) and photos: doc=photos[-1]
            else: doc=next((m[k] for k in ("video","animation","audio","voice") if isinstance(m.get(k),dict)),None)
        if not isinstance(doc,dict): return
        name=doc.get("file_name") or "Telegram_"+uuid.uuid4().hex[:12]+(".jpg" if m.get("photo") else ".bin")
        size=doc.get("file_size")
        if not valid_name(name) or (size is not None and (type(size) is not int or not 0<size<=MAX_FILE)): raise ValueError("Tệp không hợp lệ")
        meta=self.api("getFile",{"file_id":doc["file_id"]})
        path=meta.get("file_path","")
        if not re.fullmatch(r"[A-Za-z0-9_./-]+",path) or any(p in ("",".","..") for p in path.split("/")): raise ValueError("Đường dẫn Telegram không hợp lệ")
        dest=pathlib.Path(self.directory)
        if not dest.is_dir() or dest.is_symlink() or getattr(dest.stat(),"st_file_attributes",0)&0x400: raise ValueError("Thư mục không hợp lệ")
        with self.net.open("https://api.telegram.org/file/bot"+self.token+"/"+path,timeout=30) as response:
            data=response.read(MAX_FILE+1)
        if not 0<len(data)<=MAX_FILE or not self.permitted(uid) or not self.incoming: raise ValueError("Tệp quá lớn hoặc đã tắt quyền")
        stem,suffix=pathlib.Path(name).stem,pathlib.Path(name).suffix
        for i in range(1000):
            target=dest/(name if i==0 else f"{stem} ({i}){suffix}")
            try:
                with target.open("xb") as f: f.write(data)
                self.reply(uid,"Đã lưu: "+target.name); self.events.put(("status","Đã nhận "+target.name)); return
            except FileExistsError: continue
        raise ValueError("Quá nhiều tên trùng")
    def dispatch(self,m):
        uid=private_sender(m)
        if uid is None: return
        text=m.get("text","")
        if not isinstance(text,str): return
        cmd,*args=text.strip().split(maxsplit=1) if text.strip() else [""]
        cmd,target,*_=cmd.partition("@")
        if target and cmd and text.split()[0].split("@")[-1].lower()!=self.name.lower(): return
        cmd=cmd.lower()
        if cmd=="/pair" and self.code and time.monotonic()<self.expires and self.attempts<5:
            self.attempts+=1
            if args and secrets.compare_digest(args[0],self.code):
                self.owner=uid; self.code=None; self.events.put(("pair",uid)); self.reply(uid,"Đã ghép đôi ASO2 Windows."); return
        if not self.permitted(uid): return
        if self.direct_menu(uid,cmd): return
        if cmd in ("/status","/version"):
            self.reply(uid,f"ASO2 {VERSION}\nBot đã kết nối\nLive ảnh: "+("đang chạy" if self.live_thread and self.live_thread.is_alive() else "tắt")); return
        if cmd=="/s":
            if self.capture: self.photo(uid)
            else: self.reply(uid,"Bật quyền chia sẻ màn hình trên máy trước.")
            return
        if cmd=="/liveoff":
            self.live_stop.set(); self.reply(uid,"Đã yêu cầu dừng Live ảnh."); return
        if cmd=="/live":
            if not self.capture: self.reply(uid,"Bật quyền chia sẻ màn hình trên máy trước."); return
            if args and (not args[0].isdigit() or not 1<=int(args[0])<=1440): self.reply(uid,"Nhập 1–1440 phút."); return
            self.live(uid,int(args[0]) if args else 0); return
        if not cmd.startswith("/"):
            self.receive(uid,m)
    def run(self):
        offset=None
        while not self.stop.is_set():
            try:
                if offset is None:
                    self.name=self.api("getMe")["username"]
                    old=self.api("getUpdates",{"offset":-1,"timeout":0,"allowed_updates":["message","callback_query"]}) or []
                    offset=max([0]+[u["update_id"]+1 for u in old])
                self.events.put(("status","Bot @"+self.name+" · đã kết nối"))
                updates=self.api("getUpdates",{"offset":offset,"timeout":3,"allowed_updates":["message","callback_query"]}) or []
                for u in updates:
                    offset=max(offset,u["update_id"]+1)
                    try:
                        if "callback_query" in u: self.menu_callback(u["callback_query"])
                        else: self.dispatch(u.get("message",{}))
                    except Exception: self.events.put(("status","Một yêu cầu không thực hiện được"))
            except Exception:
                self.events.put(("status","Bot mất kết nối · đang thử lại"))
                self.stop.wait(3)

class App:
    def __init__(self,root):
        self.root=root; self.cfg=load(); self.events=queue.Queue(); self.bot=None; self.awake_until=None
        root.title("ASO2 Windows · "+VERSION); root.geometry("940x590"); root.minsize(720,460); root.configure(bg=BG)
        self.status=tk.StringVar(value="Chưa kết nối Telegram"); self.live_state=tk.StringVar(value="Live ảnh đã tắt")
        self.remote=tk.BooleanVar(value=False); self.capture=tk.BooleanVar(value=False); self.receive=tk.BooleanVar(value=False)
        self.folder=tk.StringVar(value=str(pathlib.Path.home()/"Downloads"))
        self.sidebar=tk.Frame(root,bg=PANEL,width=185); self.sidebar.pack(side="left",fill="y"); self.sidebar.pack_propagate(False)
        tk.Label(self.sidebar,text="ASO2",font=("Segoe UI",23,"bold"),bg=PANEL,fg=FG).pack(anchor="w",padx=20,pady=(24,5))
        tk.Label(self.sidebar,text="WINDOWS",bg=PANEL,fg="#b4a3df").pack(anchor="w",padx=22,pady=(0,20))
        self.body=tk.Frame(root,bg=BG); self.body.pack(side="left",fill="both",expand=True,padx=28,pady=24)
        for page in ("Trang chủ","Live","File","Ứng dụng","Cài đặt"):
            tk.Button(self.sidebar,text=page,anchor="w",bg=PANEL,fg=FG,activebackground=PURPLE,activeforeground="white",bd=0,padx=22,pady=13,command=lambda p=page:self.show(p)).pack(fill="x")
        tk.Label(self.sidebar,text=VERSION,bg=PANEL,fg="#a69cb7").pack(side="bottom",pady=15)
        self.show("Trang chủ"); root.after(200,self.tick); root.protocol("WM_DELETE_WINDOW",self.close)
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
            self.button("Dừng Live",lambda:self.bot.live_stop.set() if self.bot else None)
            self.label("Quay video và RTMPS: chưa chuyển sang Windows.")
        elif page=="File":
            self.label("Thư mục nhận tệp Telegram")
            self.label("",textvariable=self.folder)
            self.button("Chọn thư mục",self.choose)
            self.check("Tự lưu tệp từ chủ sở hữu",self.receive)
            self.button("Mở thư mục",lambda:os.startfile(self.folder.get()))
            self.label("Duyệt tệp từ xa: chưa hỗ trợ.")
        elif page=="Ứng dụng":
            self.label("Mở danh sách ứng dụng Windows tại máy.")
            self.button("Mở danh sách ứng dụng",lambda:subprocess.Popen(["explorer.exe","shell:AppsFolder"]))
            self.label("Mở ứng dụng từ Telegram: chưa hỗ trợ.")
        else:
            self.label("Bot Token (lưu trong Windows Credential Manager)")
            self.entry=tk.Entry(self.body,show="*",width=50); self.entry.pack(anchor="w",pady=5)
            try: self.entry.insert(0,keyring.get_password("ASO2-Windows","telegram") or "")
            except Exception: pass
            self.button("Kết nối bot",self.connect)
            self.button("Tạo mã ghép đôi 6 số",self.pair)
            self.button("Ngắt kết nối và thu hồi quyền",self.disconnect)
            self.label("",textvariable=self.status)
    def connect(self):
        token=self.entry.get().strip()
        if not TOKEN.fullmatch(token): messagebox.showerror("ASO2","Token không hợp lệ"); return
        self.disconnect()
        try:keyring.set_password("ASO2-Windows","telegram",token)
        except Exception: messagebox.showwarning("ASO2","Không lưu được token. Chỉ dùng phiên hiện tại.")
        self.bot=Bot(token,self.events); self.sync()
        threading.Thread(target=self.bot.run,daemon=True).start()
    def pair(self):
        if not self.bot: messagebox.showinfo("ASO2","Kết nối bot trước."); return
        code=self.bot.pair(); messagebox.showinfo("ASO2","Gửi /pair "+code+" vào bot riêng trong 5 phút.")
    def disconnect(self):
        if self.bot:self.bot.stop.set();self.bot.live_stop.set()
        self.bot=None; self.remote.set(False); self.capture.set(False); self.receive.set(False)
        self.status.set("Chưa kết nối Telegram")
    def sync(self):
        if self.bot:
            self.bot.enabled=self.remote.get(); self.bot.capture=self.capture.get(); self.bot.incoming=self.receive.get(); self.bot.directory=self.folder.get()
            if not self.bot.enabled or not self.bot.capture:self.bot.live_stop.set()
    def choose(self):
        p=filedialog.askdirectory()
        if p:self.folder.set(p);self.sync()
    def keep_awake(self,minutes):
        flags=0x80000000|(2 if minutes is not None else 0)
        if not ctypes.windll.kernel32.SetThreadExecutionState(flags):
            messagebox.showerror("ASO2","Windows không chấp nhận yêu cầu giữ sáng."); return
        self.awake_until=None if minutes is None else time.monotonic()+minutes*60 if minutes else float("inf")
        self.status.set("Đã tắt giữ sáng" if minutes is None else "Đang giữ màn hình sáng")
    def tick(self):
        while True:
            try:k,v=self.events.get_nowait()
            except queue.Empty:break
            if k=="status" and self.bot:self.status.set(v)
            elif k=="live":self.live_state.set(v)
            elif k=="pair" and self.bot and self.bot.owner==v:self.status.set("Đã ghép đôi chủ sở hữu · bật quyền tại Trang chủ")
        if self.awake_until is not None and time.monotonic()>=self.awake_until:self.keep_awake(None)
        self.root.after(200,self.tick)
    def close(self):
        self.disconnect()
        ctypes.windll.kernel32.SetThreadExecutionState(0x80000000)
        self.root.destroy()

def selftest():
    assert valid_name("ảnh cưới.jpg") and not valid_name("../a") and not valid_name("CON.txt") and not valid_name("a:stream")
    assert not private_sender({"chat":{"type":"group","id":1},"from":{"id":1},"date":time.time()})
    assert private_sender({"chat":{"type":"private","id":1},"from":{"id":1},"date":time.time()})==1
    bot=Bot.__new__(Bot); bot.owner=1; bot.enabled=True; bot.stop=threading.Event()
    bot.capture=False; bot.incoming=False; bot.live_thread=None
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
    print("ASO2_WINDOWS_SELFTEST_PASS")

if __name__=="__main__":
    if "--selftest" in sys.argv: selftest()
    else:
        if os.name!="nt":raise SystemExit("Windows only")
        app=tk.Tk(); App(app); app.mainloop()
