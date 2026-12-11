#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Private, opt-in Telegram transport. All browser mutations stay in AppKit's existing dispatcher."""
import os, sys, json, time, re, hmac, hashlib, urllib.request, urllib.error, pathlib, subprocess, tempfile, threading, uuid, shutil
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
def read(p, default=None):
    try:
        if p.is_symlink() or p.stat().st_size>300000:return default
        return json.loads(p.read_text(encoding='utf-8'))
    except (OSError,ValueError):return default

def write(p,d):
    tmp=p.with_name(p.name+'.tmp-'+str(os.getpid()))
    fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    try:
        with os.fdopen(fd,'w',encoding='utf-8') as f:json.dump(d,f,ensure_ascii=False)
        os.replace(tmp,p)
    finally:
        try:tmp.unlink()
        except FileNotFoundError:pass

def latest_reply(text):
    # Mirror has two known representations. Do not relay user/report bodies automatically.
    parts=re.split(r'(?m)^(?:CHATGPT|ChatGPT đã nói:|ChatGPT said:)\s*$',text)
    if len(parts)<2:return ''
    s=re.split(r'(?m)^(?:BẠN / BÁO CÁO|Bạn đã nói:|You said:)\s*$',parts[-1])[0]
    return '\n'.join(l for l in s.strip().splitlines() if not re.match(r'^(ChatGPT có thể mắc lỗi|ChatGPT can make mistakes|Phản hồi mới nhất|Latest response|Đang suy nghĩ|Thinking)',l.strip(),re.I)).strip()

def pieces(s,limit=3500):
    # Telegram counts UTF-16 units; split without breaking supplementary characters.
    buf=[];size=0
    for c in s:
        n=2 if ord(c)>0xffff else 1
        if size+n>limit:yield ''.join(buf);buf=[];size=0
        buf.append(c);size+=n
    if buf:yield ''.join(buf)

from contextlib import contextmanager

CHAT_ACTION_PRIORITY538={'typing':0,'upload_photo':1,'upload_document':2,'record_video':3,'upload_video':4}
class ChatAction538:
    # A single optional worker; status requests never block the real operation.
    def __init__(self,emit):
        self.emit=emit;self.cv=threading.Condition();self.active={};self.worker=None;self.last=-100.
    @contextmanager
    def scope(self,owner,action):
        if owner is None or action not in CHAT_ACTION_PRIORITY538:
            yield;return
        key=object()
        with self.cv:
            self.active[key]=(owner,action,time.monotonic())
            if self.worker is None:
                self.worker=threading.Thread(target=self.run,daemon=True,name='allself-chat-action');self.worker.start()
            self.cv.notify_all()
        try:yield
        finally:
            with self.cv:self.active.pop(key,None);self.cv.notify_all()
    def run(self):
        while True:
            with self.cv:
                if not self.active:
                    self.cv.wait_for(lambda:bool(self.active),timeout=15)
                    if not self.active:self.worker=None;return
                owner,action,started=max(self.active.values(),key=lambda x:(CHAT_ACTION_PRIORITY538[x[1]],x[2]))
                delay=max(started+.25,self.last+4)-time.monotonic()
                if delay>0:
                    self.cv.wait(timeout=delay);continue
                self.last=time.monotonic()
            # Best effort, rate limited across overlapping operations.
            try:self.emit(owner,action)
            except Exception:pass

class Bot:
    def __init__(self,root,session,api=None):
        self.root=root;self.session=session;self.config=read(root/'config.json',{})
        self.token=self.config.get('token','');self.code=self.config.get('code','')
        if not TOKEN.fullmatch(self.token):raise BotError('Token không hợp lệ')
        self.token_id=hashlib.sha256(self.token.encode()).hexdigest()
        saved=read(root/'owner.json',{})
        self.owner=saved.get('owner') if saved.get('token_id')==self.token_id and type(saved.get('owner')) is int else None
        self.control_event_lock541=threading.Lock();self.control_events541=[];self.call=api or self.api;self.actions538=ChatAction538(self.emit_action538) if api is None else None;self.pending=None;self.last_reply=None;self.sample=None;self.stable=0;self.last_notice=None;self.failures=0;self.capture=None;self.stream_proc=None;self.stream_dir=None;self.stream_height=720;self.stream_fps=15;self.stream_last=None;self.stream_provider493="auto";self.rtmp_proc497=None;self.rtmp_dir497=None;self.rtmp_last497=None;self.rtmp_height497=720;self.rtmp_fps497=15;self.live_thread498=None;self.live_cancel498=threading.Event();self.live_interval498=2;self.live_message498=None;self.live_info498="đã tắt";self.live_next498=0;self.stop_request498=None;self.capture_lock498=threading.Lock();self.live_size502=720;self.live_jpeg502=65;self.live_details502=True;self.live_revision502=0;self.live_stats502={};self.menu_confirm502=None
    def api(self,method,params=None):
        request=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/'+method,data=json.dumps(params or {}).encode(),headers={'Content-Type':'application/json'},method='POST')
        try:
            with OPENER.open(request,timeout=18) as r:obj=json.loads(r.read(2000000))
        except urllib.error.HTTPError as e:
            raise BotHTTP529(method,e.code,http_reason529(e)) from None
        except (OSError,ValueError):raise BotError('Không kết nối được Telegram') from None
        if not obj.get('ok'):raise BotError('Telegram từ chối yêu cầu')
        return obj.get('result')
    def emit_action538(self,owner,action):
        if self.owner!=owner:return
        request=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/sendChatAction',data=json.dumps({'chat_id':owner,'action':action}).encode(),headers={'Content-Type':'application/json'},method='POST')
        with OPENER.open(request,timeout=3) as response:response.read(8192)
    def action538(self,action):
        # Injected API instances are used by offline tests, never real Telegram.
        manager=getattr(self,'actions538',None)
        return manager.scope(self.owner,action) if manager is not None else contextlib.nullcontext()
    def control_event541(self,kind,text):
        if self.owner is None or not isinstance(text,str) or not text:return
        with self.control_event_lock541:
            self.control_events541.append({'kind':kind,'text':text[-2500:],'epoch':time.time()})
            self.control_events541=self.control_events541[-16:]
    def send(self,s):
        if self.owner is not None:
            self.control_event541('reply',s)
            with self.action538('typing'):
                for chunk in pieces(s):self.call('sendMessage',{'chat_id':self.owner,'text':chunk,'link_preview_options':{'is_disabled':True}})
    def control_media543(self,kind,data):
        folder=getattr(self,'control_dir539',None)
        proc=getattr(self,'control_proc539',None)
        if not folder or not proc or proc.poll() is not None:return False
        if kind not in ('live','image','video') or not 0<len(data)<=45*1024*1024:return False
        try:
            target=folder/('media-'+kind);fd,tmp=tempfile.mkstemp(prefix='.media-',dir=folder)
            try:
                with os.fdopen(fd,'wb') as f:f.write(data)
                os.replace(tmp,target)
            finally:
                with contextlib.suppress(FileNotFoundError):os.unlink(tmp)
            return True
        except OSError:return False
    def upload_capture(self,path,seconds):
        size=path.stat().st_size
        if not 0<size<=45*1024*1024:raise BotError('Tệp ghi màn hình trống hoặc vượt 45 MB.')
        method,field,mime=('sendVideo','video','video/quicktime') if seconds else (('sendPhoto','photo','image/png') if size<9*1024*1024 else ('sendDocument','document','image/png'))
        self.control_media543('video' if seconds else 'image',path.read_bytes())
        boundary='allself-'+uuid.uuid4().hex
        head=('--'+boundary+'\r\nContent-Disposition: form-data; name="chat_id"\r\n\r\n'+str(self.owner)+'\r\n--'+boundary+'\r\nContent-Disposition: form-data; name="'+field+'"; filename="'+path.name+'"\r\nContent-Type: '+mime+'\r\n\r\n').encode()
        body=head+path.read_bytes()+('\r\n--'+boundary+'--\r\n').encode()
        req=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/'+method,data=body,headers={'Content-Type':'multipart/form-data; boundary='+boundary},method='POST')
        try:
            with self.action538({'sendPhoto':'upload_photo','sendVideo':'upload_video','sendDocument':'upload_document'}[method]):
                with OPENER.open(req,timeout=90) as resp:result=json.loads(resp.read(2000000))
        except (OSError,ValueError):raise BotError('Không xác minh được tải tệp lên Telegram.') from None
        if not result.get('ok'):raise BotError('Telegram từ chối tệp ghi màn hình.')
        self.control_event541('media','Đã gửi '+('video' if seconds else 'ảnh chụp màn hình')+' vào chat Telegram · '+str(round(size/1024))+' KB.')
    def capture_screen(self,seconds):
        if self.capture and self.capture.is_alive():self.send('Đang chụp hoặc quay màn hình; thử lại sau.');return
        def work():
            try:
                with tempfile.TemporaryDirectory(prefix='allself-capture-') as td:
                    path=pathlib.Path(td)/('allself-screen.mov' if seconds else 'allself-screen.png')
                    args=['/usr/sbin/screencapture','-x']+(['-v','-V',str(seconds)] if seconds else ['-m','-t','png'])+[str(path)]
                    with self.capture_lock498:
                        with self.action538('record_video' if seconds else 'upload_photo'):
                            proc=subprocess.run(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=seconds+20)
                    if proc.returncode or not path.is_file():raise BotError('Không ghi được màn hình; kiểm tra quyền Screen Recording trên Mac.')
                    self.upload_capture(path,seconds)
            except (BotError,OSError,subprocess.TimeoutExpired) as e:
                try:self.send(str(e) if isinstance(e,BotError) else 'Không ghi được màn hình; kiểm tra quyền trên Mac.')
                except BotError:pass
        self.send('Bắt đầu quay '+str(seconds)+' giây.' if seconds else 'Đang chụp màn hình Mac.')
        self.capture=threading.Thread(target=work,daemon=True);self.capture.start()
    def stream_stop486(self):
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
    def stream_control486(self,cmd,local544=False):
        if cmd not in ("off","status") and self.rtmp_proc497 and self.rtmp_proc497.poll() is None:self.send("RTMP đang phát. Dùng /rtmpoff trước khi mở /st.");return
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
        if self.stream_proc and self.stream_proc.poll() is None and old==(self.stream_height,self.stream_fps,self.stream_provider493) and getattr(self,'stream_local544',False)==local544:
            d=read(self.stream_dir/'stream-state.json',{})
            self.send('Link xem riêng (tự hết hạn):\n'+d['url'] if d.get('url') else ('Đang có phiên xem. Dùng /stoff rồi /st để mở phiên mới.' if d.get('phase') in ('connecting','connected') else 'Đang khởi động Live View.'));return
        if not self.stream_stop486():return
        folder=pathlib.Path(tempfile.mkdtemp(prefix='live-',dir=self.root))
        try:
            self.stream_proc=subprocess.Popen([sys.executable,__file__,'stream-auto487',str(folder),str(self.stream_height),str(self.stream_fps)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,env={**os.environ,'ALLSELF_STREAM_PROVIDER':self.stream_provider493,'ALLSELF_STREAM_LOCAL544':'1' if local544 is True else '0','ALLSELF_STREAM_HTTPS547':'1' if local544=='https' else '0'})
            self.stream_dir=folder;self.stream_last=None;self.stream_local544=local544
            self.send('Đang mở Live View '+str(self.stream_height)+' · '+str(self.stream_fps)+' FPS. Chỉ xem, không điều khiển Mac.')
        except OSError:
            shutil.rmtree(folder,ignore_errors=True);self.send('Không khởi động được bộ stream trên Mac.')
    def stream_tick486(self):
        if self.stream_proc is None:return
        d=read(self.stream_dir/'stream-state.json',{})
        phase=d.get('phase','starting')
        event=(phase,d.get('url'),d.get('message'))
        if event!=self.stream_last and phase in ('installing','retrying','ready','connecting','connected','error','ended'):
            if phase=='installing':self.send(d.get('message','Đang tự chuẩn bị bộ stream, không cần Homebrew.'))
            elif phase=='ready':
                if d.get('url'):self.send('Live View qua '+d.get('provider','tunnel')+' · link riêng tối đa 10 phút. Bấm Xem màn hình:\n'+d['url'])
                else:self.control_event541('reply','WebRTC trong Mini App sẵn sàng kết nối.')
            elif phase=='retrying':self.send(d.get('message','Đang thử Cloudflare bằng HTTP/2.'))
            elif phase=='connecting':self.send('Đã nhận mã xem. Đang kết nối video WebRTC.')
            elif phase=='connected':self.send('Mac đã tạo khung hình HTTPS; chờ Mini App nhận hình.' if getattr(self,'stream_local544',False)=='https' else 'Live View đã kết nối trực tiếp.')
            else:self.send(d.get('message','Live View đã dừng.'))
            self.stream_last=event
        if self.stream_proc.poll() is not None:
            if phase=='error' and getattr(self,'stream_local544',False)=='https':self.center_rtc_error544=str(d.get('message','Lỗi luồng HTTPS'))[:300]
            if phase not in ('error','ended'):self.send('Live View đã thoát; kiểm tra quyền ghi màn hình và bộ cài stream.')
            self.stream_stop486()
    def rtmp_stop497(self):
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
    def rtmp_open508(self):
        active=self.rtmp_proc497 is not None and self.rtmp_proc497.poll() is None
        if not active:
            self.rtmp_control497('start')
            if self.rtmp_proc497 is None or self.rtmp_proc497.poll() is not None:return
        self.rtmp_watch507('RTMP đang chạy hoặc chuẩn bị phát. Mở kênh để xem LIVE.')
    def rtmp_control497(self,cmd):
        minutes=10
        if cmd.startswith('minutes:'):
            value=cmd.split(':',1)[1]
            if value=='invalid':
                self.send('Thời lượng RTMP hợp lệ: 1–1440 phút. Ví dụ /rtmp5.');return
            minutes=rtmp_minutes530(value);cmd='start'
        if cmd=='open':self.rtmp_open508();return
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
        if cmd in ('hw','sw','auto'):self.rtmp_encoder536=cmd
        old=(self.rtmp_height497,self.rtmp_fps497)
        if cmd in ('480','720','1080'):self.rtmp_height497=int(cmd)
        elif cmd in ('fps15','fps30','fps60'):self.rtmp_fps497=int(cmd[3:])
        if cmd not in ('test','start','hw','sw','auto') and self.rtmp_proc497 and self.rtmp_proc497.poll() is None and old==(self.rtmp_height497,self.rtmp_fps497):
            self.send('RTMP đang hoạt động. Dùng /rtmpstatus để xem trạng thái.');return
        if not self.rtmp_stop497():self.send('RTMP cũ đang dừng; thử lại sau.');return
        folder=pathlib.Path(tempfile.mkdtemp(prefix='rtmp-',dir=self.root))
        try:
            self.rtmp_proc497=subprocess.Popen([sys.executable,__file__,'rtmp497',str(folder),str(self.rtmp_height497),str(self.rtmp_fps497)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,env={**os.environ,'ALLSELF_RTMP_TEST500':'1' if cmd=='test' else '0','ALLSELF_RTMP_MINUTES530':str(minutes),'ALLSELF_RTMP_ENCODER501':'h264_videotoolbox' if getattr(self,'rtmp_encoder536','sw') in ('hw','auto') and cmd!='test' else 'libx264'})
            self.rtmp_dir497=folder
            if getattr(self,'live_thread498',None) and self.live_thread498.is_alive():self.send('Tạm ngừng Live ảnh trong khi RTMP chạy để giảm tải Mac; tự tiếp tục khi RTMP dừng nếu phiên ảnh chưa hết hạn.')
            self.send('Đang phát thử bảng màu chuyển động 60 giây qua Python TLS, không thu màn hình. Mở kênh Telegram để kiểm tra.' if cmd=='test' else 'Đang chuẩn bị phát RTMP qua Python TLS '+str(self.rtmp_height497)+' · '+str(self.rtmp_fps497)+' FPS · tự dừng sau '+str(minutes)+' phút. Mở livestream trong kênh Telegram đã cấu hình. Chỉ phát màn hình, không thu micro.')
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
    def live_control498(self,cmd):
        active=self.live_thread498 is not None and self.live_thread498.is_alive()
        if cmd=='status':
            stats=self.live_stats502
            self.send('Live ảnh: '+self.live_info498+' · '+str(self.live_interval498)+' giây/ảnh mục tiêu · '+str(self.live_size502)+'p tương đương · JPEG '+str(self.live_jpeg502)+'%'+('\nẢnh gửi: '+str(stats.get('count',0))+' · '+str(stats.get('kb',0))+' KB · thời gian cập nhật gần nhất '+str(stats.get('latency',0))+'s'+(' · thực tế '+str(stats['gap'])+'s/ảnh' if stats.get('gap') is not None else '') if active else ''));return
        if cmd=='off':
            self.live_restart531=None
            self.live_cancel498.set()
            self.send('Đã yêu cầu dừng Live ảnh; chờ lượt tải đang chạy kết thúc.' if active else 'Live ảnh đã tắt.');return
        if active:
            # Never wait for a capture/upload on the Telegram polling thread.
            # Coalesce multiple restart commands, most recent interval wins.
            self.live_restart531=cmd
            self.live_cancel498.set()
            return
        self.live_restart531=None
        if cmd!='start':self.live_interval498=int(cmd)
        self.live_revision502+=1
        self.live_cancel498=threading.Event();self.live_message498=None;self.live_info498='đang mở';self.live_stats502={}
        owner=self.owner;token=self.token;cancel=self.live_cancel498;mini_only=getattr(self,'control_live_only543',False)
        def work():
            deadline=time.monotonic()+600;last_hash=None;last_revision=-1;failures=0;cooldown=0
            try:
                with tempfile.TemporaryDirectory(prefix='allself-live-photo-') as td:
                    path=pathlib.Path(td)/'screen.jpg'
                    while not cancel.is_set() and time.monotonic()<deadline and self.owner==owner and self.token==token:
                        if (self.capture and self.capture.is_alive()) or (self.rtmp_proc497 and self.rtmp_proc497.poll() is None):
                            self.live_info498='tạm ngừng khi RTMP đang phát' if self.rtmp_proc497 and self.rtmp_proc497.poll() is None else 'tạm ngừng khi đang quay'
                            cancel.wait(.5);continue
                        started=time.monotonic();revision=self.live_revision502;size=self.live_size502;jpeg=self.live_jpeg502;interval=self.live_interval498;details=self.live_details502
                        if not self.capture_lock498.acquire(timeout=.5):continue
                        try:
                            if cancel.is_set():break
                            path.unlink(missing_ok=True)
                            p=subprocess.run(['/usr/sbin/screencapture','-x','-m','-t','jpg',str(path)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=10)
                            if p.returncode or not path.is_file():raise RuntimeError('Không chụp được màn hình; kiểm tra Screen Recording.')
                            p=subprocess.run(['/usr/bin/sips','-Z',str({480:854,720:1280,1080:1920}[size]),'-s','formatOptions',str(jpeg),str(path)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=10)
                            if p.returncode:raise RuntimeError('Không thu nhỏ được ảnh màn hình.')
                            data=path.read_bytes()
                            if not 0<len(data)<9*1024*1024:raise RuntimeError('Ảnh màn hình quá lớn hoặc trống.')
                        finally:self.capture_lock498.release()
                        if cancel.is_set():break
                        captured=time.monotonic()
                        self.control_media543('live',data)
                        digest=hashlib.sha256(data).digest()
                        if digest==last_hash and revision==last_revision:
                            cancel.wait(live_wait533(interval,started,time.monotonic()));continue
                        caption='All Self · Live View 🔴 LIVE\n'+time.strftime('%H:%M:%S')+' · mục tiêu '+str(interval)+' giây/ảnh' 
                        if details:caption+='\n'+str(size)+'p tương đương · JPEG '+str(jpeg)+'% · '+str(round(len(data)/1024))+' KB · ảnh #'+str(self.live_stats502.get('count',0)+1)+(' · thực tế '+str(self.live_stats502['gap'])+'s/ảnh' if self.live_stats502.get('gap') is not None else '')+('\nChụp/nén '+str(self.live_stats502['capture'])+'s · tải '+str(self.live_stats502['upload'])+'s (lượt trước)' if 'capture' in self.live_stats502 else '') 
                        try:
                            if mini_only:
                                proc=getattr(self,'control_proc539',None)
                                if proc is None or proc.poll() is not None:break
                            else:
                                with self.action538('upload_photo'):
                                    self.live_message498=live_upload498(token,owner,self.live_message498,data,caption,live_keyboard502(interval,size,jpeg,details))
                            finished=time.monotonic()
                            prior=self.live_stats502.get('finished')
                            self.live_stats502={'count':self.live_stats502.get('count',0)+1,'kb':round(len(data)/1024),'latency':round(finished-started,2),'capture':round(captured-started,2),'upload':round(finished-captured,2),'finished':finished,'gap':round(finished-prior,2) if prior is not None else None}
                            last_hash=digest;last_revision=revision;failures=0;cooldown=0;self.live_info498='đang cập nhật'
                        except LiveRetry498 as e:
                            cooldown=max(e.seconds,min(30,max(2,cooldown*2)))
                            self.live_info498='Telegram giới hạn; đang chờ '+str(cooldown)+' giây'
                            cancel.wait(cooldown);continue
                        except RuntimeError:
                            failures+=1;self.live_info498='lỗi tải ảnh; đang thử lại'
                            if failures>=3:raise RuntimeError('Không cập nhật được ảnh Telegram sau 3 lần. Gửi /live để mở phiên mới.')
                            cancel.wait(5*failures);continue
                        cancel.wait(live_wait533(interval,started,time.monotonic()))
                self.live_info498='đã tắt'
            except Exception as e:
                self.live_info498='đã dừng vì lỗi'
                if not cancel.is_set() and self.owner==owner:
                    with contextlib.suppress(Exception):self.send(str(e) if type(e) is RuntimeError else 'Live ảnh đã dừng; kiểm tra quyền màn hình và mạng.')
            finally:
                # Freeze the previous message, remove its controls and mark it
                # ended. Best effort: API failure must not block the next session.
                if self.live_message498 is not None and self.owner==owner and self.token==token:
                    with contextlib.suppress(Exception):
                        self.call('editMessageCaption',{'chat_id':owner,'message_id':self.live_message498,'caption':'All Self · Live View · Đã kết thúc\n'+time.strftime('%H:%M:%S'),'reply_markup':{'inline_keyboard':[]}})
        self.live_thread498=threading.Thread(target=work,name='allself-live-photo',daemon=True)
        self.live_thread498.start()
    def live_restart_tick531(self):
        cmd=getattr(self,'live_restart531',None)
        if cmd is None or (self.live_thread498 and self.live_thread498.is_alive()):return
        self.live_restart531=None
        if not self.snapshot().get('updating_aso'):
            self.live_control498(cmd)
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
    def snapshot(self):
        d=read(self.session/'snapshot.json',{})
        if not isinstance(d,dict) or not isinstance(d.get('epoch'),(float,int)) or abs(time.time()-d['epoch'])>15:return {}
        return d
    def consume_updateaso524(self,u):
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
        d=self.snapshot()
        if d.get('app_update_abi')!=1:
            self.send('Cần cài All Self 5.12 trở lên một lần để dùng /updateaso.');return
        if d.get('updating_aso') or self.pending or self.stop_request498 is not None or (self.session/'request.json').exists():
            self.send('Đang có yêu cầu chờ xử lý; chưa cập nhật.');return
        # Check before stopping live capture, the runner or the application.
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
        self.live_restart531=None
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
    def module_command508(self,cmd):
        if cmd=='version':
            self.send('All Self '+module_app_version508()+' · Telegram module '+MODULE_VERSION508+' · ABI '+str(MODULE_ABI508)+' · PID '+str(os.getpid())+' · session '+self.session.name[-8:]);return
        if os.environ.get('ALLSELF_MODULE_CHILD508')!='1':
            self.send('Cần bộ nạp All Self 5.08 trở lên để cập nhật module độc lập.');return
        if cmd=='update':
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
        if self.pending or self.stop_request498 is not None or (self.capture and self.capture.is_alive()) or (self.live_thread498 and self.live_thread498.is_alive()) or any(p is not None and p.poll() is None for p in (self.stream_proc,self.rtmp_proc497)):
            self.send('Hãy dừng Live/RTMP/WebRTC và chờ tác vụ Telegram đang xử lý hoàn tất. Không cần dừng benchmark.');return
        self.apply_module532(cmd)
    def apply_module532(self,cmd):
        try:
            store=module_store508(self.root)
            if cmd=='update':
                self.send('Đang kiểm tra bản module Telegram đã phát hành.')
                with self.action538('typing'):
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
    def module_quiesce532(self):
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
    def settings523(self):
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
    def control_open539(self):
        p=getattr(self,'control_proc539',None)
        if p is not None and p.poll() is None:
            d=read(self.control_dir539/'state.json',{})
            if getattr(self,'control_closing546',False):
                self.control_reopen546=True;self.send('Sẽ mở phiên mới sau khi phiên cũ đóng.');return
            if d.get('phase')=='ready' and time.time()-d.get('checked',0)<=30:self.control_link539(d['url'])
            else:self.send('Control Center đang mở kết nối HTTPS.')
            return
        if not self.control_close539():
            self.send('Phiên cũ đang đóng. Gửi /control lại sau khi bot xác nhận.');return
        folder=pathlib.Path(tempfile.mkdtemp(prefix='control-',dir=self.root))
        try:
            self.control_proc539=subprocess.Popen([sys.executable,__file__,'control539',str(folder),str(self.owner)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
            self.control_dir539=folder;self.control_announced539=False;self.control_closing546=False;self.control_reopen546=False;self.control_url546=None
            self.send('Đang mở Control Center riêng, phiên tối đa 30 phút.')
        except OSError:shutil.rmtree(folder,ignore_errors=True);self.send('Không mở được Control Center.')
    def control_retire546(self):
        mid=getattr(self,'control_message546',None)
        self.control_message546=None
        if type(mid) is int and self.owner is not None:
            try:self.call('editMessageReplyMarkup',{'chat_id':self.owner,'message_id':mid,'reply_markup':{'inline_keyboard':[[{'text':'Mở phiên mới','callback_data':'as502:control'}]]}})
            except (BotError,OSError):pass
    def control_link539(self,url):
        base=url.rsplit('/',2)[0]
        if not tunnel_base492(base) or not re.fullmatch(r'[a-f0-9]{48}',url.rsplit('/',2)[1]):return
        self.control_retire546()
        msg=self.call('sendMessage',{'chat_id':self.owner,'text':'ALL SELF PRO · Control Center\nPhiên riêng tối đa 30 phút. Chỉ tài khoản đã ghép đôi được phép điều khiển.','reply_markup':{'inline_keyboard':[[{'text':'Mở Control Center','web_app':{'url':url}}],[{'text':'Đóng phiên','callback_data':'as502:controloff'}]]}})
        self.control_message546=msg.get('message_id') if isinstance(msg,dict) else None
    def control_close539(self):
        if getattr(self,'stream_local544',False)=='https' and self.stream_proc and self.stream_proc.poll() is None:
            with contextlib.suppress(ProcessLookupError):self.stream_proc.terminate()
        self.control_closing546=True
        self.control_retire546()
        p=getattr(self,'control_proc539',None)
        if p is not None and p.poll() is None:
            with contextlib.suppress(ProcessLookupError):p.terminate()
            return False
        folder=getattr(self,'control_dir539',None)
        if folder:shutil.rmtree(folder,ignore_errors=True)
        self.control_proc539=None;self.control_dir539=None;self.center_rtc_pending544=False
        if getattr(self,'control_live_only543',False):
            self.live_restart531=None;self.live_cancel498.set();self.control_live_only543=False
        return True
    def center_rtc_start544(self,mode=True):
        self.center_rtc_mode547=mode
        self.center_rtc_error544=None
        self.center_rtc_pending544=True
        self.center_rtc_start_time544=time.monotonic()
        self.center_rtc_signaled544=False;self.center_rtc_old_stop545=False
        self.live_restart531=None;self.live_cancel498.set()
        self.control_event541('command','WebRTC · chuyển sang video trong Mini App')
    def center_rtc_tick544(self):
        if not getattr(self,'center_rtc_pending544',False):return
        if getattr(self,'module_update532',None) is not None or self.snapshot().get('updating_aso'):
            self.center_rtc_pending544=False;return
        if time.monotonic()-self.center_rtc_start_time544>30:
            self.center_rtc_pending544=False;self.center_rtc_error544='Chưa dừng được luồng cũ; thử lại sau.';return
        p=self.rtmp_proc497
        if p is not None:
            if p.poll() is None:
                if not self.center_rtc_signaled544:
                    with contextlib.suppress(ProcessLookupError):p.terminate()
                    self.center_rtc_signaled544=True
                return
            self.rtmp_stop497()
        if self.live_thread498 and self.live_thread498.is_alive():return
        if self.capture and self.capture.is_alive():return
        # A new viewer must not reuse a previously negotiated peer.
        if self.stream_proc is not None:
            if self.stream_proc.poll() is None:
                if not getattr(self,'center_rtc_old_stop545',False):
                    with contextlib.suppress(ProcessLookupError):self.stream_proc.terminate()
                    self.center_rtc_old_stop545=True
                return
            self.stream_stop486()
        self.center_rtc_pending544=False
        self.stream_control486('start',local544=getattr(self,'center_rtc_mode547',True))
    def control_tick539(self):
        p=getattr(self,'control_proc539',None)
        if p is None:return
        folder=self.control_dir539;d=read(folder/'state.json',{})
        if p.poll() is not None:
            reopen=getattr(self,'control_reopen546',False)
            closing=getattr(self,'control_closing546',False)
            announced=getattr(self,'control_announced539',False)
            self.control_close539()
            if reopen:self.control_open539()
            elif not closing:
                reason=d.get('reason','')
                detail='\n'+reason[:360] if isinstance(reason,str) and reason else ''
                self.send(('Control Center đã đóng hoặc mất HTTPS. Gửi /control để mở phiên mới.' if announced else 'Không mở được HTTPS Control Center. Menu Telegram vẫn dùng được.')+detail)
            return
        if getattr(self,'control_closing546',False):return
        self.center_rtc_tick544()
        if d.get('phase')=='ready' and d.get('url')!=getattr(self,'control_url546',None):
            self.control_link539(d['url']);self.control_announced539=True;self.control_url546=d['url']
        elif d.get('phase')=='reconnecting' and getattr(self,'control_url546',None):
            self.control_retire546();self.control_url546=None;self.send('Control Center mất HTTPS, đang tự đổi đường kết nối. Nút mới sẽ xuất hiện khi đã xác minh.')
        snap=self.snapshot()
        running=lambda proc:proc is not None and proc.poll() is None
        rtmp=running(self.rtmp_proc497)
        clock=read(self.rtmp_dir497/'rtmp-clock536.json',{}) if rtmp and self.rtmp_dir497 else {}
        end=clock.get('deadline');remaining=max(0,int(end-time.monotonic())) if isinstance(end,(int,float)) else None
        view={'fresh':bool(snap),'progress':str(snap.get('progress',''))[:20],'status':str(snap.get('status',''))[:250],'chat':str(snap.get('chat_status','Chưa đồng bộ'))[:200],'rtmp':('Đang phát / chuẩn bị' if rtmp else 'Tắt')+' · '+str(self.rtmp_height497)+'p'+str(self.rtmp_fps497)+(' · còn %02d:%02d'%(remaining//60,remaining%60) if remaining is not None else ''),'photo':self.live_info498+' · '+str(self.live_interval498)+'s/ảnh','webrtc':('Đang chạy' if running(self.stream_proc) else 'Tắt')+' · '+str(self.stream_height)+'p'+str(self.stream_fps),'version':'ASO '+module_app_version508()+' · Telegram '+MODULE_VERSION508,'settings':'Gửi khi benchmark: '+('Bật' if snap.get('telegram_live_send522') is True else 'Tắt' if snap.get('telegram_live_send522') is False else 'Chưa xác nhận'),'selected':['rtmp'+str(self.rtmp_height497),'rtmpfps'+str(self.rtmp_fps497),'rtmp'+getattr(self,'rtmp_encoder536','sw'),'live'+str(self.live_interval498)]}
        with self.control_event_lock541:view['events']=list(self.control_events541)
        cached=snap.get('completed_text','')
        current=snap.get('text','')
        if not isinstance(cached,str):cached=''
        if not isinstance(current,str):current=''
        view['reply']=latest_reply(current if snap.get('live') and current else cached)[-12000:]
        if not view['reply']:view['reply']=latest_reply(cached)[-12000:]
        view['reply_state']=('Đang phản hồi · nội dung có thể chưa hoàn tất' if snap.get('busy') else 'Nội dung đồng bộ từ ChatGPT') if snap else 'Chưa đồng bộ Mac'
        for kind,key in [('live','live_frame'),('image','capture_image'),('video','capture_video')]:
            try:view[key]=str((folder/('media-'+kind)).stat().st_mtime_ns)
            except OSError:pass
        stream=read(self.stream_dir/'stream-state.json',{}) if self.stream_dir and running(self.stream_proc) else {}
        url=stream.get('url','')
        local=read(self.stream_dir/'local-rtc544.json',{}) if self.stream_dir and running(self.stream_proc) and getattr(self,'stream_local544',False) else {}
        target=control_local544(local)
        if target:write(folder/'rtc.json',local)
        elif control_rtc_url543(url):write(folder/'rtc.json',{'url':url})
        else:(folder/'rtc.json').unlink(missing_ok=True)
        if self.stream_dir and running(self.stream_proc) and getattr(self,'stream_local544',False)=='https':
            write(folder/'https547.json',{'folder':self.stream_dir.name})
        else:(folder/'https547.json').unlink(missing_ok=True)
        view['rtc_ready']=bool(target and stream.get('phase')=='ready')
        view['rtc_phase']=stream.get('phase','starting' if getattr(self,'center_rtc_pending544',False) else 'off')
        view['rtc_detail']=str(stream.get('message','Đang dừng RTMP' if getattr(self,'center_rtc_pending544',False) else 'WebRTC chưa bật'))[:300]
        if getattr(self,'center_rtc_error544',None) and not running(self.stream_proc):
            view['rtc_phase']='error';view['rtc_detail']=self.center_rtc_error544
        write(folder/'view.json',view)
        request=folder/'command.json';cmd=read(request,{})
        if not request.exists():return
        request.unlink(missing_ok=True)
        action=cmd.get('command')
        if not isinstance(action,str) or (action not in CONTROL_COMMANDS539 and action!='chat_text'):return
        if time.time()-cmd.get('epoch',0)>30:
            self.control_event541('reply','Yêu cầu Control Center hết hạn trước khi xử lý; chưa gửi tới ChatGPT.');return
        if getattr(self,'module_update532',None) is not None or snap.get('updating_aso'):
            self.control_event541('reply','Chưa thực hiện /'+action+': đang cập nhật.');return
        if action=='centerrtc':
            self.center_rtc_start544();return
        if action=='centerhttps':
            self.center_rtc_start544('https');return
        if action=='rtcfallback':
            self.center_rtc_pending544=False
            if not self.stream_stop486():
                self.control_event541('reply','Chưa dừng được WebRTC; hãy thử Live ảnh sau.');return
            self.control_live_only543=True
            self.control_event541('reply','WebRTC chưa có hình; chuyển sang Live ảnh trực tiếp.')
            self.live_control498('1');return
        if action=='rtcfallbackoff':
            self.center_rtc_pending544=False
            self.live_restart531=None;self.live_cancel498.set()
            self.control_event541('reply','Đã yêu cầu dừng Live ảnh dự phòng.');return
        if action=='stoff':self.center_rtc_pending544=False
        if action in ('centerlive1','centerlive2','centerlive5'):
            self.control_live_only543=True;self.control_event541('command','Live View trong Mini App · '+action[-1]+'s');self.live_control498(action[-1]);return
        if action=='chat_text':
            text=cmd.get('text');rid=str(cmd.get('id',''))
            if not isinstance(text,str) or not text.strip() or len(text)>12000 or not re.fullmatch(r'[0-9]{1,20}',rid):
                self.control_event541('reply','Tin Mini App không hợp lệ.');return
            if not self.ingress_available517():
                self.control_event541('reply','Chưa có hàng đợi ChatGPT trên Mac; tin chưa gửi.');return
            self.control_event541('user',text)
            # Plain message, not Telegram command parsing. Reuse durable inbox,
            # original queue limits, acknowledgement, and send verification.
            self.enqueue517({'update_id':rid},text)
            return
        self.control_event541('command','/'+action+' · đã nhận từ Control Center')
        self.handle({'update_id':cmd['id'],'message':{'chat':{'id':self.owner,'type':'private'},'from':{'id':self.owner},'text':'/'+action}})
    def menu_text536(self,group):
        d=self.snapshot()
        running=lambda p:p is not None and p.poll() is None
        rtmp=running(self.rtmp_proc497);stream=running(self.stream_proc)
        live=bool(self.live_thread498 and self.live_thread498.is_alive() and not self.live_cancel498.is_set())
        updating=getattr(self,'module_update532',None) is not None
        title=MENU_TITLES502[group]
        if group=='main':
            progress=str(d.get('progress','')).strip()
            worker=('Đang chạy' if d.get('worker') else 'Đã dừng') if d else 'Chưa có dữ liệu'
            queue=read(self.session/'ingress-priority517.json',{})
            count=queue.get('count') if isinstance(queue,dict) and time.time()-queue.get('epoch',0)<20 else None
            return title+'\nASO '+module_app_version508()+' · Bot '+MODULE_VERSION508+'\nBenchmark: '+worker+(' · '+progress if progress else '')+'\n'+str(d.get('status',''))[:240]+'\nRTMP: '+('🔴 LIVE' if rtmp else 'Tắt')+' · WebRTC: '+('Bật' if stream else 'Tắt')+' · Ảnh: '+('Bật' if live else 'Tắt')+'\nChat: '+str(d.get('chat_status','Chưa đồng bộ'))[:180]+(' · '+str(count)+' chờ' if type(count) is int else '')+'\n'+('Đang cập nhật module' if updating else 'Chọn chức năng bên dưới.')
        if group=='rtmpmenu':
            state=read(self.rtmp_dir497/'rtmp-state.json',{}) if rtmp and self.rtmp_dir497 else {}
            clock=read(self.rtmp_dir497/'rtmp-clock536.json',{}) if rtmp and self.rtmp_dir497 else {}
            deadline=clock.get('deadline') if isinstance(clock,dict) else None
            remaining=max(0,int(deadline-time.monotonic())) if isinstance(deadline,(int,float)) else None
            timer=('%02d:%02d'%(remaining//60,remaining%60)) if remaining is not None else ('Đang chuẩn bị' if rtmp else '—')
            mode=getattr(self,'rtmp_encoder536','sw')
            return title+'\n'+('🔴 Đang phát / chuẩn bị' if rtmp else '⚪ Đã tắt')+' · Còn '+timer+'\n'+str(self.rtmp_height497)+'p · '+str(self.rtmp_fps497)+' FPS · '+QUALITY486[self.rtmp_height497]+'bps\nEncoder yêu cầu: '+('GPU/Auto (CPU dự phòng)' if mode in ('hw','auto') else 'CPU')+'\n'+str(state.get('message','Chọn thời lượng để bắt đầu.'))[:350]
        if group=='photo':
            stats=self.live_stats502
            return title+'\n'+('🔴 Đang hoạt động' if live else '⚪ Đã tắt')+'\n'+str(self.live_size502)+'p · JPEG '+str(self.live_jpeg502)+'% · mục tiêu '+str(self.live_interval498)+'s/ảnh'+('\nThực tế '+str(stats['gap'])+'s/ảnh' if stats.get('gap') is not None and live else '')
        if group=='streammenu':
            return title+'\n'+('🔴 Đang hoạt động' if stream else '⚪ Đã tắt')+'\n'+str(self.stream_height)+'p · '+str(self.stream_fps)+' FPS'
        if group=='modulemenu':
            return title+'\nAll Self '+module_app_version508()+'\nTelegram '+MODULE_VERSION508+' · ABI '+str(MODULE_ABI508)+'\n'+('Đang tự dừng tác vụ và cập nhật' if updating else 'Cập nhật riêng bot không dừng benchmark.')
        if group=='runner':
            return title+'\n'+str(d.get('status','Chưa có dữ liệu'))[:300]+'\n'+str(d.get('progress',''))+' · Giới hạn lượt: '+str(d.get('chat_limit','—'))
        if group=='logs':
            return title+'\nThông báo tiến độ: '+('Tắt' if getattr(self,'quiet536',False) else 'Bật')+'\nTin chat, lỗi và xác nhận lệnh vẫn được gửi.'
        if group=='settingsmenu':
            if d.get('telegram_settings_abi523')!=1:return title+'\nASO chưa hỗ trợ điều khiển cài đặt.'
            return title+'\nMở cùng hệ thống: '+str(d.get('login_status523','—'))+'\n'+ '\n'.join(label+': '+('Bật' if d.get(key) is True else 'Tắt' if d.get(key) is False else 'Chưa xác nhận') for label,key in [('Mở ẩn','hidden_launch523'),('Gửi khi đo','telegram_live_send522'),('Tự chia batch','auto_split523')])
        return title
    def menu502(self,group='main',message_id=None):
        markup=menu_keyboard502(group)
        for row in markup['inline_keyboard']:
            for button in row:
                action=button.get('callback_data','').split(':')[-1]
                selected={'rtmp'+str(self.rtmp_height497),'rtmpfps'+str(self.rtmp_fps497),'rtmp'+getattr(self,'rtmp_encoder536','sw'),'live'+str(self.live_interval498),'live'+str(self.live_size502),'liveq'+str(self.live_jpeg502),'st'+str(self.stream_height),'stfps'+str(self.stream_fps)}
                if action in selected:button['text']='✓ '+button['text']
        if group in ('main','rtmpmenu') and self.rtmp_proc497 is not None and self.rtmp_proc497.poll() is None:
            url=rtmp_watch_url507(read(self.root/'rtmp.json',{}))
            if url:markup['inline_keyboard'].insert(0,[{'text':'▶ MỞ LIVESTREAM','url':url}])
        markup['inline_keyboard'].append([{'text':'↻ Làm mới','callback_data':'as502:'+group}])
        params={'chat_id':self.owner,'text':self.menu_text536(group),'reply_markup':markup,'link_preview_options':{'is_disabled':True}}
        if type(message_id) is int:
            try:self.call('editMessageText',{**params,'message_id':message_id});return
            except BotHTTP529 as e:
                if e.code==400:
                    # A refresh with unchanged text is a normal Telegram response.
                    if getattr(e,'reason','')=='message is not modified' or 'not modified' in str(e).lower():return
                    # Do not spam a new menu on any rejected edit.
                    return
                raise
        self.call('sendMessage',params)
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
        if prefix=='as502' and action in MENU_TITLES502:self.menu502(action,m.get('message_id'));return
        if action=='cancel':self.menu_confirm502=None;return
        if action in ('stop','rs'):
            self.menu_confirm502=(action,time.monotonic()+30)
            self.call('sendMessage',{'chat_id':self.owner,'text':'Xác nhận '+('dừng vòng tối ưu?' if action=='stop' else 'khởi động lại vòng tối ưu?'),'reply_markup':keyboard502([[('Xác nhận','confirm-'+action),('Hủy','cancel')]])});return
        if action in ('confirm-stop','confirm-rs'):
            requested=action[8:];pending=self.menu_confirm502;self.menu_confirm502=None
            if not pending or pending[0]!=requested or time.monotonic()>pending[1]:self.send('Xác nhận đã hết hạn. Mở /menu để thử lại.');return
            action=requested
        self.handle({'update_id':u.get('update_id'),'message':{'chat':chat,'from':sender,'text':'/'+action}})
    # Private owner-scoped durable FIFO. A claimed delivery is never replayed.
    def ingress_available517(self):
        d=read(self.session/'snapshot.json',{})
        return isinstance(d,dict) and d.get('telegram_ingress_abi')==1
    def inbox517(self):
        base=self.root/'inbox517'
        if base.is_symlink():raise BotError('Thư mục nhận Telegram không hợp lệ.')
        base.mkdir(mode=0o700,exist_ok=True)
        p=base/(self.token_id+'-'+str(self.owner))
        if p.is_symlink():raise BotError('Thư mục nhận Telegram không hợp lệ.')
        p.mkdir(mode=0o700,exist_ok=True)
        return p
    def ingress_rows517(self):
        rows=[]
        for p in self.inbox517().iterdir():
            if not p.name.isdigit() or p.is_symlink() or not p.is_dir():continue
            d=read(p/'entry.json',{})
            if isinstance(d,dict) and d.get('id')==p.name:rows.append((p,d))
        return sorted(rows,key=lambda x:(x[1].get('created',0) if isinstance(x[1].get('created'),(int,float)) else 0,int(x[0].name)))
    def download517(self,media,folder,photo,member521=None):
        limit=20*1024*1024
        size=media.get('file_size',0)
        fid=media.get('file_id')
        if not isinstance(fid,str) or not fid or len(fid)>512 or type(size) is not int or not 0<=size<=limit:
            raise BotError('Tệp không hợp lệ hoặc vượt 20 MB.')
        meta=self.call('getFile',{'file_id':fid})
        remote=meta.get('file_path','') if isinstance(meta,dict) else ''
        if not isinstance(remote,str) or not re.fullmatch(r'[A-Za-z0-9_./-]{1,512}',remote) or remote.startswith('/') or '..' in remote.split('/'):
            raise BotError('Telegram chưa cung cấp đường dẫn tải hợp lệ.')
        remote_size=meta.get('file_size',0)
        if type(remote_size) is not int or not 0<=remote_size<=limit:raise BotError('Tệp vượt 20 MB.')
        name=('photo-'+folder.name+'.jpg') if photo else str(media.get('file_name') or 'document')
        name=name.replace('\\','/').split('/')[-1]
        name=re.sub(r'[\x00-\x1f\x7f:]', '_',name).strip(' .')
        if not name or name in ('entry.json','payload.part'):name='document'
        if len(name.encode('utf-8'))>180:name='document'+pathlib.Path(name).suffix[:16]
        if member521 is not None:
            if not re.fullmatch(r'[0-9]{1,20}',member521):raise BotError('Mã tệp không hợp lệ.')
            name=member521+'-'+name
        path=folder/name
        try:
            request=urllib.request.Request('https://api.telegram.org/file/bot'+self.token+'/'+remote)
            with OPENER.open(request,timeout=30) as response, path.open('xb') as out:
                count=0
                while True:
                    chunk=response.read(65536)
                    if not chunk:break
                    count+=len(chunk)
                    if count>limit:raise BotError('Tệp vượt 20 MB.')
                    out.write(chunk)
            if not count or (remote_size and count!=remote_size) or (size and count!=size):
                raise BotError('Tải tệp chưa đầy đủ.')
        except (OSError,ValueError,BotError):
            path.unlink(missing_ok=True)
            raise BotError('Không tải được tệp Telegram hoặc tệp quá lớn.') from None
        return str(path)
    def album_available521(self):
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
            if (d.get('mode521')!='batch' and len(d.get('files',[]))>=10) or now-d.get('last521',0)>=quiet or now-d.get('created',0)>=hard:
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
            if current:self.send('Đang gom ảnh/tệp; tự chia tối đa 10 tệp hoặc 100 MiB mỗi lượt, 20 MB/tệp. Gửi /sendbatch để chốt phần cuối; tự chốt sau 60 giây không có tệp mới.');self.pump517()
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
            if d.get('mode521')=='batch' and self.snapshot().get('auto_split523') is False:
                self.send('Tự chia batch đang tắt; nhóm đã đầy. Dùng /sendbatch rồi /batch và gửi lại tệp này.');return True
            if sum(x.get('state') in ('collecting','queued','claimed') for _,x in rows)>=32:
                self.send('Hàng đợi đủ 32 yêu cầu; chưa nhận tệp tiếp theo.');return True
            mode=d.get('mode521','album');group=d.get('group521','')
            new=self.new_collection521(rid,rows,mode,group,text='Các tệp tiếp theo trong cùng nhóm.')
            if not new:
                self.send('Chưa tạo được phần tiếp theo; giữ nhóm cũ.');return True
            self.seal_collection521(p,d)
            p,d=new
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
        if len(d['files'])>=10 and d.get('mode521')!='batch':self.seal_collection521(p,d)
        self.pump517();return True
    def enqueue517(self,u,text,media=None,photo=False):
        rid=str(u.get('update_id',''))
        if not rid.isdigit() or len(rid)>20:return
        if len(text)>12000:self.send('Tin nhắn vượt 12.000 ký tự.');return
        folder=self.inbox517()/rid
        if folder.exists() or folder.is_symlink():
            self.send('Tin này đã được tiếp nhận trước đó; không gửi trùng.');return
        rows=self.ingress_rows517()
        if sum(d.get('state') in ('collecting','queued','claimed') for _,d in rows)>=32:
            self.send('Hàng đợi đã có 32 tin; hãy thử lại sau.');return
        retained=0
        for p,d in rows:
            for child in p.iterdir():
                if child.name!='entry.json' and not child.is_symlink() and child.is_file():retained+=child.stat().st_size
        if media and retained>236*1024*1024:
            self.send('Kho tệp Telegram trên Mac gần đầy (256 MB); cần kiểm tra tệp cũ.');return
        folder.mkdir(mode=0o700)
        try:
            files=[self.download517(media,folder,photo)] if media else []
            if not text:text='Hãy xem tệp đính kèm này.'
            write(folder/'entry.json',dict(id=rid,text=text,files=files,command='text',ingress_abi=1,state='queued',created=time.time()))
        except (OSError,ValueError,BotError) as e:
            shutil.rmtree(folder,ignore_errors=True)
            self.send(str(e) if isinstance(e,BotError) else 'Không lưu được tin Telegram trên Mac.')
            return
        self.pump517()
        if self.pending and self.pending[0]==rid:
            self.send('Đã chuyển '+('tệp và chú thích' if files else 'tin nhắn')+' tới Mac; đang chờ xác minh gửi.')
        else:
            self.send('Đã lưu '+('ảnh/tệp và chú thích' if files else 'tin nhắn')+' vào hàng đợi ưu tiên; không cần gửi lại.')
    def finish517(self,rid,message):
        if self.owner is None or not rid.isdigit():return
        p=self.inbox517()/rid
        if p.is_symlink():return
        d=read(p/'entry.json',{})
        if not isinstance(d,dict) or d.get('state')!='claimed':return
        verified=message.startswith('Đã gửi và xác minh')
        d['state']='verified' if verified else 'unknown'
        d['finished']=time.time();write(p/'entry.json',d)
        if verified:
            for name in d.get('files',[]):
                q=pathlib.Path(name)
                if q.parent==p and not q.is_symlink():q.unlink(missing_ok=True)
    def pump517(self):
        if self.owner is None or not self.ingress_available517():return
        rows=self.ingress_rows517()
        self.seal_due521(rows)
        # The app consults this heartbeat only while the bot is running.
        # A request already written to request.json remains independently visible.
        write(self.session/'ingress-priority517.json',{'epoch':time.time(),'count':sum(d.get('state') in ('queued','claimed') for _,d in rows)})
        if self.pending:return
        fresh=self.snapshot()
        if not fresh or fresh.get('updating_aso'):return
        request=self.session/'request.json';result=self.session/'result.json'
        for p,d in rows:
            if d.get('state')!='claimed':continue
            rid=d['id']
            if d.get('session')==str(self.session) and (read(request,{}).get('id')==rid or read(result,{}).get('id')==rid or time.time()-d.get('claimed',0)<650):
                self.pending=(rid,time.monotonic());return
            d['state']='unknown';write(p/'entry.json',d)
            self.send('Một tin Telegram cũ chưa xác minh; giữ bản lưu, không tự gửi lại.')
        if request.exists() or getattr(self,'module_update532',None) is not None:return
        for p,d in rows:
            if d.get('state')!='queued':continue
            if len(d.get('files',[]))>1 and fresh.get('telegram_album_abi521')!=1:
                d['state']='unknown';write(p/'entry.json',d);self.send('Nhóm nhiều tệp cần All Self 5.21; giữ bản lưu.');continue
            d.update(state='claimed',claimed=time.time(),session=str(self.session))
            write(p/'entry.json',d)
            payload={k:d[k] for k in ('id','text','files','command','ingress_abi')}
            payload['epoch']=time.time()
            write(request,payload)
            self.pending=(d['id'],time.monotonic())
            return
    def handle(self,u):
        if 'callback_query' in u:self.callback502(u);return
        m=u.get('message',{});chat=m.get('chat',{});sender=m.get('from',{});uid=sender.get('id');text=m.get('text') or m.get('caption','')
        if chat.get('type')!='private' or type(uid) is not int or chat.get('id')!=uid or sender.get('is_bot') or not isinstance(text,str):return
        text=text.strip()
        match=re.fullmatch(r'/([A-Za-z][A-Za-z0-9_]*)(?:@([A-Za-z0-9_]+))?(\s[\s\S]*)?',text)
        if match and not (m.get('photo') or m.get('document') or m.get('video')):
            cmd,target,args=match.groups()
            if target and target.lower()!=getattr(self,'bot_username519','').lower():return
            text='/'+cmd.lower()+(args or '')
        if not text and not (m.get('photo') or m.get('document') or m.get('video')):return
        if self.owner is None:
            if self.code and text.startswith('/pair ') and hmac.compare_digest(text[6:].strip(),self.code):
                write(self.root/'owner.json',{'owner':uid,'token_id':self.token_id});self.owner=uid;self.code='';self.send('Đã kết nối All Self OMP. /h để xem lệnh.');self.last_reply=None
            return
        if uid!=self.owner:return
        if getattr(self,'module_update532',None) is not None and not (m.get('photo') or m.get('document') or m.get('video')):
            command=text.split(' ',1)[0]
            if command.startswith('/') and command not in ('/update','/version','/status','/h','/help','/menu','/chat','/log','/send','/batch','/sendbatch','/livestatus','/rtmpstatus','/ststatus'):
                self.send('Đang tự cập nhật module; chưa thực hiện lệnh này.');return
        if not (m.get('photo') or m.get('document') or m.get('video')) and text.split(' ',1)[0] in ('/batch','/sendbatch'):
            self.collection_command521(u,text);return
        if m.get('photo') or m.get('document') or m.get('video'):
            if not self.ingress_available517():self.send('Cần cập nhật All Self 5.17 bằng /updateaso để nhận ảnh và tệp.');return
            photos=m.get('photo')
            photo=isinstance(photos,list) and bool(photos)
            media=photos[-1] if photo else m.get('document')
            if media is None and isinstance(m.get('video'),dict):
                media=dict(m['video'])
                if not media.get('file_name'):media['file_name']='video-'+str(u.get('update_id',''))+'.mp4'
            if isinstance(media,dict) and not self.enqueue_group521(u,text,media,photo):self.enqueue517(u,text,media,photo)
            return
        if text=='/menu':self.menu502();return
        if text=='/control':self.control_open539();return
        if text=='/controloff':
            self.control_close539();self.send('Đã yêu cầu đóng Control Center.');return
        if text in ('/quiet','/unquiet'):
            self.quiet536=text=='/quiet'
            self.send('Đã tắt thông báo tiến độ.' if self.quiet536 else 'Đã bật thông báo tiến độ.');return
        if text=='/settings' or text in SETTINGS_ACTIONS523:self.settings_command523(text);return
        if text=='/updateaso':
            self.request_app_update512(u);return
        if self.snapshot().get('updating_aso') and text not in ('/status','/version','/h','/help'):
            self.send('All Self đang chuẩn bị cập nhật; chưa thực hiện lệnh này.');return
        if text in ('/version','/update','/reload','/rollback'):self.module_command508(text[1:]);return
        if text in ('/start','/help','/h'):
            self.send(
                'All Self\n'
                '/h \u2013 h\u01b0\u1edbng d\u1eabn\n'
                '/updateaso \u2013 d\u1eebng an to\xe0n, c\u1eadp nh\u1eadt to\xe0n b\u1ed9 All Self t\u1eeb GitHub v\xe0 m\u1edf l\u1ea1i app\n'
                '/status \u2013 v\xf2ng test m\u1edbi nh\u1ea5t\n'
                '/s \u2013 ch\u1ee5p m\xe0n h\xecnh Mac\n'
                '/r 15 \u2013 quay m\xe0n h\xecnh 15 gi\xe2y (1\u201360)\n'
                '/chat \u2013 n\u1ed9i dung chat hi\u1ec7n trong All Self\n'
                '/stop \u2013 d\u1eebng v\xf2ng t\u1ed1i \u01b0u, kh\xf4ng t\u1ef1 ch\u1ea1y l\u1ea1i\n'
                '/run \u2013 b\u1eaft \u0111\u1ea7u t\u1ed1i \u01b0u khi \u0111ang d\u1eebng\n'
                '/rs \u2013 d\u1eebng v\xe0 b\u1eaft \u0111\u1ea7u l\u1ea1i v\xf2ng test\n'
                '/lc10 \u2013 \u0111\u1ed5i s\u1ed1 l\u01b0\u1ee3t tr\u01b0\u1edbc khi m\u1edf chat m\u1edbi (1\u2013100)\n'
                'G\u1eedi v\u0103n b\u1ea3n, \u1ea3nh ho\u1eb7c t\xe0i li\u1ec7u (20 MB/t\u1ec7p) \u0111\u1ec3 chat ChatGPT.\n'
                '/batch – gom ảnh và tệp khác nhóm; /sendbatch – chốt nhóm\n'
                '/settings – bật/tắt mở cùng hệ thống, mở ẩn, gửi khi đo và tự chia batch\n'
                '/log \u2013 xem nh\u1eadt k\xfd tr\xean Telegram\n'
                '/sendlog \u2013 g\u1eedi nh\u1eadt k\xfd v\xf2ng hi\u1ec7n t\u1ea1i v\xe0o ChatGPT.\n'
                '/st ho\u1eb7c /stream \u2013 xem m\xe0n h\xecnh tr\u1ef1c ti\u1ebfp\n'
                '/st480 \xb7 /st720 \xb7 /st1080 \u2013 ch\u1ea5t l\u01b0\u1ee3ng\n'
                '/stfps15 \xb7 /stfps30 \u2013 t\u1ed1c \u0111\u1ed9\n'
                '/ststatus \u2013 tr\u1ea1ng th\xe1i \xb7 /stoff \u2013 t\u1eaft\n'
                '/st \u2013 t\u1ef1 \u0111\u1ed9ng, \u01b0u ti\xean localhost.run \xb7 /stlhr \u2013 b\u1ecf qua Cloudflare \xb7 /stcf \u2013 \u01b0u ti\xean Cloudflare n\u1ebfu kh\xf4ng b\u1ecb gi\u1edbi h\u1ea1n. Ti\u1ec1n t\u1ed1 /stream c\u0169ng d\xf9ng cho c\xe1c l\u1ec7nh tr\xean. Link ri\xeang h\u1ebft h\u1ea1n sau 10 ph\xfat.\n'
                '/rtmp \u2013 ph\xe1t m\xe0n h\xecnh v\xe0o k\xeanh Telegram \u0111\xe3 c\u1ea5u h\xecnh tr\xean Mac\n'
                '/rtmp480 \xb7 /rtmp720 \xb7 /rtmp1080 \xb7 /rtmpfps15 \xb7 /rtmpfps30 · /rtmpfps60 \xb7 /rtmpstatus \xb7 /rtmpoff \xb7 /rtmpdiag \xb7 /rtmpview (m\u1edf k\xeanh) \xb7 /rtmptest (b\u1ea3ng m\xe0u 60 gi\xe2y) \xb7 /rtmpsw (CPU m\u1eb7c \u0111\u1ecbnh) \xb7 /rtmphw (GPU, t\u1ef1 chuy\u1ec3n CPU n\u1ebfu l\u1ed7i)\n'
                '/live \u2013 \u1ea3nh m\xe0n h\xecnh c\u1eadp nh\u1eadt trong m\u1ed9t tin nh\u1eafn Telegram (2 gi\xe2y)\n'
                '/live1 \xb7 /live2 \xb7 /live5 \xb7 /livestatus \xb7 /liveoff'
            );return
        if text=='/stop':
            if self.stop_request498 is not None:self.send('Đã gửi yêu cầu dừng; đang chờ Mac xác nhận.');return
            rid=uuid.uuid4().hex
            write(self.session/'stop-request498.json',{'id':rid,'epoch':time.time()})
            self.stop_request498=(rid,time.monotonic())
            self.send('Đã yêu cầu dừng vòng tối ưu; không tự khởi động lại. Đang chờ Mac xác nhận.');return
        if text in ('/live480','/live720','/live1080','/liveq45','/liveq65','/liveq85','/liveinfo'):
            if text=='/liveinfo':self.live_details502=not self.live_details502
            elif text.startswith('/liveq'):self.live_jpeg502=int(text[6:])
            else:self.live_size502=int(text[5:])
            self.live_revision502+=1
            self.send('Live ảnh · '+str(self.live_size502)+'p tương đương · JPEG '+str(self.live_jpeg502)+'% · thông tin '+('bật' if self.live_details502 else 'tắt'))
            return
        live=live_command498(text)
        if live is not None:self.control_live_only543=False;self.live_control498(live);return
        rtmp=rtmp_command497(text)
        if rtmp is not None:self.rtmp_control497(rtmp);return
        stream=stream_command486(text)
        if stream is not None:self.stream_control486(stream);return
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
        if text=='/sendlog':command='sendlog'
        elif text=='/run':
            if d.get('telegram_run_abi')!=1:self.send('Cần cập nhật All Self 5.18 bằng /updateaso.');return
            if self.stop_request498 is not None:self.send('Đang dừng runner; thử /run sau khi dừng xong.');return
            command='run'
        elif text=='/rs':command='restart'
        elif re.fullmatch(r'/lc(?:\s*\d+)?',text):
            match=re.fullmatch(r'/lc\s*(\d{1,3})',text)
            limit=int(match[1]) if match else 0
            if not 1<=limit<=100:self.send('Cú pháp /lc10 hoặc /lc 10 (1–100 lượt).');return
            command='limit';text=str(limit)
        elif text.startswith('/send '):text=text[6:].strip()
        elif text.startswith('/'):self.send('Lệnh không hỗ trợ. /h');return
        if command=='text' and self.ingress_available517():
            if text:self.enqueue517(u,text)
            return
        if not d or self.pending or (command=='text' and (not d.get('free') or d.get('busy'))):self.send('All Self đang bận hoặc chưa sẵn sàng. Yêu cầu chưa gửi; dùng /status và thử lại.');return
        if not text or len(text)>12000:self.send('Tin nhắn trống hoặc quá dài (tối đa 12.000 ký tự).');return
        if (self.session/'request.json').exists():self.send('Đang có yêu cầu chờ xử lý.');return
        req=str(u.get('update_id',''))
        if not req.isdigit():return
        write(self.session/'request.json',{'id':req,'text':text,'command':command,'epoch':time.time()});self.pending=(req,time.monotonic());self.send('Đã chuyển yêu cầu tới Mac, đang xác minh gửi…')
    def lost_claim526(self,rid,waiting):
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

    def tick(self):
        self.control_tick539()
        self.module_quiesce532()
        self.live_restart_tick531()
        self.stream_tick486()
        self.rtmp_tick497()
        self.stop_tick498()
        self.app_update_result512()
        self.settings_tick523()
        if self.pending:
            req,started=self.pending;p=self.session/'result.json';d=read(p,{})
            if d.get('id')==req:
                message=d.get('message','Đã xử lý yêu cầu.')
                self.finish517(req,message)
                p.unlink(missing_ok=True);self.pending=None;self.send(message)
            else:
                queued=self.ingress_available517() and any(x.get('id')==req and x.get('state')=='claimed' for _,x in self.ingress_rows517())
                waiting=queued and read(self.session/'request.json',{}).get('id')==req
                if waiting:self.pending=(req,time.monotonic())
                row=next((x for _,x in self.ingress_rows517() if x.get('id')==req),{}) if queued else {}
                budget=(470 if len(row.get('files',[]))>1 else 220) if queued and self.snapshot().get('telegram_bounded_delivery519')==1 else (650 if queued else 150)
                lost=self.lost_claim526(req,waiting) if queued else False
                if not waiting and (lost or time.monotonic()-started>budget):
                    self.finish517(req,'unknown');self.pending=None
                    self.send('Hết thời gian xác minh gửi. Không tự gửi lại; kiểm tra /chat.')
        self.pump517()
        if self.owner is None:return
        d=self.snapshot()
        if not d:return
        notice=(d.get('progress',''),d.get('worker',False))
        if self.last_notice is None:self.last_notice=notice
        elif notice!=self.last_notice:
            self.last_notice=notice
            if (notice[0] in ('95%','100%') or not notice[1]) and not getattr(self,'quiet536',False):self.send('OMP · '+d.get('status','')+' · '+notice[0])
        cached=d.get('completed_text',''); completed=d.get('completed_epoch',0)
        if cached and isinstance(completed,(int,float)) and completed>0:
            reply=latest_reply(cached);route=d.get('completed_route','')
        else:
            reply=latest_reply(d.get('text','')) if d.get('live') and not d.get('busy') else '';route=d.get('route','')
        if not reply:self.sample=None;self.stable=0;return
        sig=hashlib.sha256((route+'\n'+reply).encode()).hexdigest()
        if sig==self.sample:self.stable+=1
        else:self.sample=sig;self.stable=1
        if self.last_reply is None and not self.pending and self.stable>=2:
            # First observation is sent once, including a just-completed remote response.
            self.send('ChatGPT · OMP:\n'+reply[-12000:]);self.last_reply=sig
        elif self.stable>=2 and self.last_reply!=sig:
            self.send('ChatGPT · OMP:\n'+reply[-12000:]);self.last_reply=sig
    def state(self,status):write(self.session/'state.json',{'status':status,'paired':self.owner is not None,'epoch':time.time()})
    def dispatch529(self,u):
        try:self.handle(u)
        except BotHTTP529 as e:
            # An expired callback must not execute its action. A permanently
            # rejected reply must not replay a possibly completed side effect.
            if e.code!=400 or e.method not in ('answerCallbackQuery','sendMessage'):raise
            try:write(self.root/'last-http400-529.json',{'method':e.method,'status':str(e),'update_id':u.get('update_id'),'epoch':time.time()})
            except OSError:pass
    def run(self):
        me=self.call('getMe');name=me.get('username','');self.bot_username519=name
        offset=0
        self.state('Bot @'+name+' · '+('đã ghép đôi' if self.owner else 'chờ /pair'))
        while True:
            try:
                updates=self.call('getUpdates',{'offset':offset,'timeout':3,'allowed_updates':['message','callback_query']}) or []
                for u in updates:
                    m=u.get('message',{});stamp=m.get('date',0);body=m.get('text','')
                    stale=isinstance(stamp,(int,float)) and stamp>0 and time.time()-stamp>300
                    if stale and isinstance(body,str) and body.startswith('/') and not body.lower().startswith('/send '):
                        offset=max(offset,u['update_id']+1);continue
                    try:self.dispatch529(u)
                    except SystemExit:
                        self.call('getUpdates',{'offset':u['update_id']+1,'timeout':0,'limit':1,'allowed_updates':['message','callback_query']})
                        raise
                    offset=max(offset,u['update_id']+1)
                self.tick();self.module_update_tick532(offset);self.state('Bot @'+name+' · '+('đã ghép đôi' if self.owner else 'chờ /pair'));time.sleep(.7)
            except BotError as e:self.state(str(e));time.sleep(5)

def ingress517_selftest():
    from unittest.mock import patch
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        sent=[];b=Bot(root,session,lambda m,p=None:sent.append((m,p)));b.owner=8
        write(session/'snapshot.json',{'epoch':time.time(),'telegram_ingress_abi':1,'free':False,'busy':True,'worker':True})
        def msg(n,text='',uid=8,kind='private',**extra):
            return {'update_id':n,'message':dict(chat={'type':kind,'id':uid},**{'from':{'id':uid}},text=text,**extra)}
        b.handle(msg(1,'wrong',uid=7));assert not (session/'request.json').exists()
        b.handle(msg(2,'first'));assert read(session/'request.json')['text']=='first'
        b.handle(msg(3,'second'));assert read(session/'request.json')['id']=='2'
        assert read(session/'ingress-priority517.json')['count']==2
        assert not (session/'stop-request498.json').exists()
        b.handle(msg(3,'second'));assert len(b.ingress_rows517())==2
        b.pending=('2',time.monotonic()-700);b.tick();assert b.pending[0]=='2'
        (session/'request.json').unlink();write(session/'result.json',{'id':'2','message':'Đã gửi và xác minh tin nhắn trên Chrome.'})
        b.tick();assert read(session/'request.json')['id']=='3'
        (session/'request.json').unlink();write(session/'result.json',{'id':'3','message':'unknown'})
        b.tick();assert not b.pending and [d['state'] for _,d in b.ingress_rows517()]==['verified','unknown']
        def fake(media,folder,photo):
            q=folder/('photo.jpg' if photo else 'note.txt');q.write_bytes(b'abc');return str(q)
        with patch.object(b,'download517',side_effect=fake):
            b.handle(msg(4,photo=[{'file_id':'x'}],caption='ảnh'))
            req=read(session/'request.json');assert req['text']=='ảnh' and pathlib.Path(req['files'][0]).read_bytes()==b'abc'
            b.handle(msg(5,document={'file_id':'y'}))
            b.handle(msg(6,document={'file_id':'z'},kind='group'))
            assert len(b.ingress_rows517())==4
        (session/'request.json').unlink();write(session/'result.json',{'id':'4','message':'Đã gửi và xác minh tin nhắn trên Chrome.'})
        b.tick();assert not pathlib.Path(req['files'][0]).exists()
        assert read(session/'request.json')['text']=='Hãy xem tệp đính kèm này.'
        # Restarted module adopts the already-claimed request, never submits it twice.
        c=Bot(root,session,lambda m,p=None:None);c.owner=8;c.pump517()
        assert c.pending[0]=='5' and read(session/'request.json')['id']=='5'
        with patch.object(b,'call',return_value={'file_path':'../bad'}):
            try:b.download517({'file_id':'x'},root,False);raise AssertionError('unsafe path')
            except BotError:pass
        try:b.download517({'file_id':'x','file_size':21*1024*1024},root,False);raise AssertionError('oversize')
        except BotError:pass
    print('ALLSELF_TELEGRAM_INGRESS_517_SELFTEST_OK')

def album_selftest521():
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
            assert read(session/'request.json')['id']=='4'
            p,d=b.ingress_rows517()[0];assert len(d['files'])==2 and d['text']=='ảnh đầu'
            d['last521']=time.time()-6;write(p/'entry.json',d)
            c=Bot(root,session,lambda m,p=None:None);c.owner=8;c.pump517()
            assert read(session/'request.json')['id']=='4'
            (session/'request.json').unlink();write(session/'result.json',{'id':'4','message':'Đã gửi và xác minh tin nhắn trên Chrome.'});c.tick()
            req=read(session/'request.json');assert req['id']=='1' and len(req['files'])==2
            (session/'request.json').unlink();write(session/'result.json',{'id':'1','message':'Đã gửi và xác minh tin nhắn trên Chrome.'});c.tick()
            assert all(not pathlib.Path(x).exists() for x in req['files']) and not (session/'request.json').exists()
            with patch.object(c,'download517',side_effect=fake):
                c.handle(msg(5,'/batch phân tích'));c.handle(msg(6,photo=[{'file_id':'a'}],caption='ảnh'));c.handle(msg(7,document={'file_id':'b'}));c.handle(msg(8,video={'file_id':'c'}))
                assert not (session/'request.json').exists()
                c.handle(msg(9,'/sendbatch so sánh'))
                req=read(session/'request.json');assert req['id']=='5' and len(req['files'])==3 and req['text']=='phân tích\nảnh\nso sánh'
                assert req['files'][-1].endswith('.mp4')
                (session/'request.json').unlink();write(session/'result.json',{'id':'5','message':'unknown'});c.tick()
                assert all(pathlib.Path(x).exists() for x in req['files'])
    with tempfile.TemporaryDirectory() as td:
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
    print('ALLSELF_TELEGRAM_ALBUM_521_SELFTEST_OK')

def settings_selftest523():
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

def updateaso_selftest524():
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

def chat_priority_selftest526():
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

def reconnect_selftest529():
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

def rtmp_duration_selftest530():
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

def live_restart_selftest531():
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

def auto_module_selftest532():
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

def live_pace_selftest533():
    assert abs(live_wait533(1,0,.3)-.7)<1e-9
    assert live_wait533(1,0,4.73)==.05
    assert live_wait533(2,0,3)==.05
    assert live_wait533(5,0,2)==3
    assert live_wait533(1,1,1)==1
    print('ALLSELF_LIVE_PACE_533_SELFTEST_OK')

def rtmp_buffer_selftest534():
    destination='rtmps://dc1-1.rtmp.t.me/s/12345678:testkey'
    for height in (480,720,1080):
        for fps in (15,30,60):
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

def rtmp_fps_selftest535():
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

def dashboard_selftest536():
    from unittest.mock import patch
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        sent=[];b=Bot(root,session,lambda m,p=None:sent.append((m,p)));b.owner=8
        write(session/'snapshot.json',{'epoch':time.time(),'worker':True,'progress':'75%','status':'running','chat_status':'free'})
        b.menu502()
        assert sent[-1][0]=='sendMessage' and '75%' in sent[-1][1]['text']
        b.menu502('rtmpmenu',12)
        assert sent[-1][0]=='editMessageText' and sent[-1][1]['message_id']==12
        actions=[x.get('callback_data') for row in sent[-1][1]['reply_markup']['inline_keyboard'] for x in row]
        assert 'as502:rtmp60' in actions and 'as502:rtmpauto' in actions and 'as502:rtmpfps60' in actions
        assert 'as502:main' in actions
        assert rtmp_command497('/rtmpauto')=='auto'
        b.handle({'update_id':90,'message':{'chat':{'id':8,'type':'private'},'from':{'id':8},'text':'/quiet'}})
        assert b.quiet536
        b.handle({'update_id':91,'message':{'chat':{'id':8,'type':'private'},'from':{'id':8},'text':'/unquiet'}})
        assert not b.quiet536
        with patch(__name__+'.rtmp_destination497',return_value='rtmps://example.invalid/s/test'),patch.object(subprocess,'Popen') as spawn,patch.object(b,'rtmp_stop497',return_value=True):
            b.rtmp_control497('hw');b.rtmp_control497('minutes:5')
            assert spawn.call_args.kwargs['env']['ALLSELF_RTMP_ENCODER501']=='h264_videotoolbox'
            assert spawn.call_args.kwargs['env']['ALLSELF_RTMP_MINUTES530']=='5'
    print('ALLSELF_DASHBOARD_536_SELFTEST_OK')

def chat_action_selftest538():
    calls=[];done=threading.Event()
    def fake(owner,action):
        calls.append((owner,action));done.set()
    manager=ChatAction538(fake)
    with manager.scope(8,'typing'):
        with manager.scope(8,'upload_video'):
            assert done.wait(3)
            assert calls==[(8,'upload_video')]
    with manager.cv:assert not manager.active
    with manager.scope(None,'typing'):pass
    with manager.scope(8,'invalid'):pass
    assert calls==[(8,'upload_video')]
    print('ALLSELF_CHAT_ACTION_538_SELFTEST_OK')

def control_selftest539():
    from urllib.parse import urlencode
    token='123456:'+'x'*30;now=100000
    def signed(uid,stamp):
        d={'auth_date':str(stamp),'user':json.dumps({'id':uid}),'query_id':'test'}
        key=hmac.new(b'WebAppData',token.encode(),hashlib.sha256).digest()
        d['hash']=hmac.new(key,'\n'.join(k+'='+v for k,v in sorted(d.items())).encode(),hashlib.sha256).hexdigest()
        return urlencode(d)
    assert control_auth539(signed(8,now),token,8,now)
    assert not control_auth539(signed(7,now),token,8,now)
    assert not control_auth539(signed(8,now-1900),token,8,now)
    assert not control_auth539(signed(8,now)+'&auth_date=100000',token,8,now)
    assert not control_auth539(signed(8,now).replace('test','evil'),token,8,now)
    assert 'run' in CONTROL_COMMANDS539 and 'updateaso' not in CONTROL_COMMANDS539
    assert 'control' in MENU_ACTIONS502 and 'controloff' in MENU_ACTIONS502
    assert 'Telegram.WebApp' in CONTROL_PAGE539 and 'X-Telegram-Init-Data' in CONTROL_PAGE539
    print('ALLSELF_CONTROL_539_SELFTEST_OK')

def control_feedback_selftest541():
    from unittest.mock import Mock
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        sent=[];b=Bot(root,session,lambda m,p=None:sent.append((m,p)));b.owner=8
        b.send('Đã xử lý yêu cầu');assert b.control_events541[-1]['text']=='Đã xử lý yêu cầu'
        for i in range(20):b.control_event541('reply',str(i))
        assert len(b.control_events541)==16
        folder=root/'control-test';folder.mkdir();b.control_dir539=folder
        b.control_proc539=Mock();b.control_proc539.poll.return_value=None;b.control_announced539=True
        write(session/'snapshot.json',{'epoch':time.time(),'live':True,'busy':False,'text':'Bạn đã nói:\nprivate prompt\nChatGPT đã nói:\nhello','progress':'50%'})
        write(folder/'command.json',{'command':'version','epoch':time.time(),'id':'42'})
        b.control_tick539()
        assert not (folder/'command.json').exists()
        b.control_tick539()
        view=read(folder/'view.json',{})
        assert view['reply']=='hello' and 'private prompt' not in view['reply']
        assert any(e['kind']=='command' and '/version' in e['text'] for e in view['events'])
        assert any('Telegram module' in e['text'] for e in view['events'])
        assert 'eventList' in CONTROL_PAGE539 and 'latestReply' in CONTROL_PAGE539
    print('ALLSELF_CONTROL_FEEDBACK_541_SELFTEST_OK')

def control_chat_selftest542():
    from unittest.mock import Mock
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        folder=root/'control-test';folder.mkdir();b.control_dir539=folder
        b.control_proc539=Mock();b.control_proc539.poll.return_value=None;b.control_announced539=True
        write(session/'snapshot.json',{'epoch':time.time(),'telegram_ingress_abi':1,'worker':True,'busy':True,'free':False})
        rid='1796980000000000000'
        write(folder/'command.json',{'command':'chat_text','text':'/stop is plain chat text','epoch':time.time(),'id':rid})
        b.control_tick539()
        assert read(session/'request.json',{})['text']=='/stop is plain chat text'
        assert not (session/'stop-request498.json').exists()
        assert any(e['kind']=='user' for e in b.control_events541)
        b.enqueue517({'update_id':42},'later Telegram message')
        assert [x[1]['id'] for x in b.ingress_rows517()]==[rid,'42']
        assert 'chatForm' in CONTROL_PAGE539 and 'renderRich' in CONTROL_PAGE539
        assert 'innerHTML' not in CONTROL_PAGE539
    print('ALLSELF_CONTROL_CHAT_542_SELFTEST_OK')

def control_media_selftest543():
    from unittest.mock import Mock
    assert control_rtc_url543('https://abc.lhr.life/watch/'+'a'*64)==('https://abc.lhr.life','a'*64)
    assert control_rtc_url543('https://abc.lhr.life.evil/watch/'+'a'*64) is None
    assert control_rtc_url543('http://127.0.0.1/watch/'+'a'*64) is None
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        folder=root/'control-test';folder.mkdir();b.control_dir539=folder
        b.control_proc539=Mock();b.control_proc539.poll.return_value=None;b.control_announced539=True
        assert b.control_media543('live',b'jpeg')
        assert (folder/'media-live').read_bytes()==b'jpeg'
        assert not b.control_media543('../escape',b'bad')
        b.control_tick539()
        assert read(folder/'view.json',{})['live_frame']
        assert 'rtcConnect' in CONTROL_PAGE539 and 'captureVideo' in CONTROL_PAGE539
    print('ALLSELF_CONTROL_MEDIA_543_SELFTEST_OK')

def control_rtc_selftest544():
    from unittest.mock import Mock,patch
    assert control_local544({'port':12345,'token':'a'*64})==('http://127.0.0.1:12345','a'*64)
    assert control_local544({'port':'12345','token':'a'*64}) is None
    assert control_local544({'port':12345,'token':'bad'}) is None
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        p=Mock();p.poll.return_value=None;b.rtmp_proc497=p
        with patch.object(b,'stream_control486') as start:
            b.center_rtc_start544();b.center_rtc_tick544();b.center_rtc_tick544()
            p.terminate.assert_called_once();start.assert_not_called()
            p.poll.return_value=0;b.center_rtc_tick544()
            assert b.rtmp_proc497 is None
            start.assert_called_once_with('start',local544=True)
        assert 'centerrtc' in CONTROL_COMMANDS539 and 'rtc_ready' in CONTROL_PAGE539
    print('ALLSELF_CONTROL_RTC_544_SELFTEST_OK')

def control_rtc_retry_selftest545():
    from unittest.mock import Mock,patch
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        p=Mock();p.poll.return_value=None;b.stream_proc=p
        with patch.object(b,'stream_control486') as start:
            b.center_rtc_start544();b.center_rtc_tick544();b.center_rtc_tick544()
            p.terminate.assert_called_once();start.assert_not_called()
            p.poll.return_value=0;b.center_rtc_tick544()
            start.assert_called_once_with('start',local544=True)
        assert 'rtcfallback' in CONTROL_COMMANDS539 and 'rtcfallbackoff' in CONTROL_COMMANDS539
        assert 'videoWidth>0' in CONTROL_PAGE539 and 'khung hình đầu tiên' in CONTROL_PAGE539
    print('ALLSELF_CONTROL_RTC_RETRY_545_SELFTEST_OK')

def control_tunnel_selftest546():
    from unittest.mock import Mock,patch
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        calls=[]
        def api(m,p=None):
            calls.append((m,p));return {'message_id':len(calls)}
        b=Bot(root,session,api);b.owner=8
        folder=root/'control-test';folder.mkdir();b.control_dir539=folder
        p=Mock();p.poll.return_value=None;b.control_proc539=p
        b.control_announced539=False
        url='https://abc.lhr.life/'+'a'*48+'/'
        write(folder/'state.json',{'phase':'ready','url':url,'checked':time.time()})
        b.control_tick539();assert b.control_url546==url
        write(folder/'state.json',{'phase':'reconnecting'})
        b.control_tick539();assert b.control_url546 is None
        assert any(m=='editMessageReplyMarkup' for m,_ in calls)
        new='https://def.lhr.life/'+'a'*48+'/'
        write(folder/'state.json',{'phase':'ready','url':new,'checked':time.time()})
        b.control_tick539();assert b.control_url546==new
        b.control_close539();b.control_open539();assert b.control_reopen546
        p.poll.return_value=0
        with patch.object(b,'control_open539') as reopen:b.control_tick539();reopen.assert_called_once()
    with patch(__name__+'.binary486',side_effect=RuntimeError),patch(__name__+'.shutil.which',return_value='/test/cloudflared'),patch(__name__+'.os.path.isfile',side_effect=lambda p:p=='/test/cloudflared'),patch(__name__+'.os.access',return_value=True):
        assert control_cloudflared549()=='/test/cloudflared'
    print('ALLSELF_CONTROL_TUNNEL_546_SELFTEST_OK')

def control_https_selftest547():
    from unittest.mock import Mock,patch
    args=https_frame_args547('ffmpeg','0',480,'latest.jpg')
    assert '-atomic_writing' in args and args[args.index('-c:v')+1]=='mjpeg'
    assert args[args.index('-i')+1]=='0:none' and '-an' in args
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir()
        write(root/'config.json',{'token':'123456:'+'x'*30,'code':'ABC123'})
        b=Bot(root,session,lambda m,p=None:None);b.owner=8
        with patch.object(b,'stream_control486') as start:
            b.center_rtc_start544('https');b.center_rtc_tick544()
            start.assert_called_once_with('start',local544='https')
        folder=root/'control-test';folder.mkdir();b.control_dir539=folder
        b.control_proc539=Mock();b.control_proc539.poll.return_value=None;b.control_announced539=True
        b.stream_dir=root/'live-test';b.stream_dir.mkdir()
        b.stream_proc=Mock();b.stream_proc.poll.return_value=None;b.stream_local544='https'
        b.control_tick539()
        assert read(folder/'https547.json',{})['folder']=='live-test'
        assert 'centerhttps' in CONTROL_COMMANDS539 and 'httpsFrame547' in CONTROL_PAGE539
    print('ALLSELF_CONTROL_HTTPS_547_SELFTEST_OK')

def control_frame_selftest548():
    import base64
    from urllib.parse import urlencode
    from unittest.mock import Mock,patch
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);folder=root/'control-test';folder.mkdir();live=root/'live-test';live.mkdir()
        token='123456:'+'x'*30
        write(root/'config.json',{'token':token})
        write(root/'owner.json',{'owner':8,'token_id':hashlib.sha256(token.encode()).hexdigest()})
        write(folder/'https547.json',{'folder':live.name})
        # Synthetic framed bytes for transport/authorization regression; not a codec test.
        jpeg=b'\xff\xd8'+b'x'*8192+b'\xff\xd9'
        (live/'latest547.jpg').write_bytes(jpeg)
        d=control_frame548(root,folder,'')
        assert base64.b64decode(d['jpeg'])==jpeg and d['bytes']==len(jpeg)
        assert control_frame548(root,folder,d['seq'])['unchanged']
        write(folder/'https547.json',{'folder':'../escape'})
        assert 'jpeg' not in control_frame548(root,folder,'')
        write(folder/'https547.json',{'folder':live.name})
        done=threading.Event();port_ready=threading.Event();ports=[];proc=Mock()
        proc.poll.side_effect=lambda:0 if done.is_set() else None
        def args(binary,port,protocol):
            ports.append(port);port_ready.set();return ['fake-tunnel']
        with patch.object(signal,'signal'),patch(__name__+'.tunnel_plan492',return_value=[('cloudflare','auto')]),patch(__name__+'.tunnel_cooldown491',return_value=0),patch(__name__+'.ngrok_binary492',return_value=None),patch(__name__+'.binary486',return_value='fake'),patch(__name__+'.tunnel_args490',side_effect=args),patch.object(subprocess,'Popen',return_value=proc),patch(__name__+'.tunnel_discover492',return_value='https://test.trycloudflare.com'),patch(__name__+'.tunnel_probe490',return_value=True):
            worker=threading.Thread(target=control_worker539,args=(folder,8),daemon=True);worker.start()
            try:
                assert port_ready.wait(5)
                deadline=time.monotonic()+5
                while not read(folder/'state.json',{}).get('url') and time.monotonic()<deadline:time.sleep(.02)
                nonce=read(folder/'state.json',{})['url'].split('/')[-2]
                opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
                def signed(uid):
                    fields={'auth_date':str(int(time.time())),'user':json.dumps({'id':uid})}
                    key=hmac.new(b'WebAppData',token.encode(),hashlib.sha256).digest()
                    fields['hash']=hmac.new(key,'\n'.join(k+'='+v for k,v in sorted(fields.items())).encode(),hashlib.sha256).hexdigest()
                    return urlencode(fields)
                def request(uid,seq=''):
                    req=urllib.request.Request('http://127.0.0.1:'+str(ports[0])+'/'+nonce+'/state',data=json.dumps({'frame_only':True,'seq':seq}).encode(),headers={'Content-Type':'application/json','X-Telegram-Init-Data':signed(uid)})
                    with opener.open(req,timeout=4) as res:return json.loads(res.read())
                result=request(8)
                assert base64.b64decode(result['jpeg'])==jpeg
                assert request(8,result['seq'])['unchanged']
                try:request(9);raise AssertionError('unauthorized frame')
                except urllib.error.HTTPError as e:assert e.code==403
            finally:done.set();worker.join(8)
            assert not worker.is_alive()
    print('ALLSELF_CONTROL_FRAME_HTTP_548_SELFTEST_OK')

def selftest():
    ingress517_selftest();album_selftest521();settings_selftest523();updateaso_selftest524();chat_priority_selftest526();reconnect_selftest529();rtmp_duration_selftest530();live_restart_selftest531();auto_module_selftest532();live_pace_selftest533();rtmp_buffer_selftest534();rtmp_fps_selftest535();dashboard_selftest536();chat_action_selftest538();control_selftest539();control_feedback_selftest541();control_chat_selftest542();control_media_selftest543();control_rtc_selftest544();control_rtc_retry_selftest545();control_tunnel_selftest546();control_https_selftest547();control_frame_selftest548()
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        root=pathlib.Path(td);session=root/'s';session.mkdir();write(root/'config.json',{'token':'123456:'+ 'x'*30,'code':'ABC123'})
        events=[];b=Bot(root,session,lambda m,p=None:events.append((m,p)))
        def msg(uid,text,typ='private',n=1):return {'update_id':n,'message':{'chat':{'type':typ,'id':uid},'from':{'id':uid},'text':text}}
        b.handle(msg(7,'/pair WRONG'));b.handle(msg(7,'/pair ABC123','group'));assert b.owner is None
        b.handle(msg(8,'/pair ABC123'));assert b.owner==8 and read(root/'owner.json')['owner']==8
        write(session/'snapshot.json',{'epoch':time.time(),'free':True,'busy':False,'live':True,'text':'Bạn đã nói:\nprivate input\nChatGPT đã nói:\nhello','route':'r','progress':'95%','status':'ok'})
        b.handle(msg(7,'evil'));assert not (session/'request.json').exists()
        b.handle(msg(8,'alo'));assert read(session/'request.json')['text']=='alo';b.handle(msg(8,'second',n=2));assert read(session/'request.json')['text']=='alo'
        write(session/'result.json',{'id':'1','message':'verified'});b.tick();assert b.pending is None
        b.tick();assert any('hello' in p['text'] for m,p in events);assert not any('private input' in p['text'] for m,p in events)
        assert all(len(s.encode('utf-16-le'))//2<=3500 for s in pieces('😀'*4000))
        assert latest_reply('BẠN / BÁO CÁO\na\nCHATGPT\nb')=='b'
        assert all(p['chat_id']==8 for m,p in events)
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
        (session/'request.json').unlink();b.pending=None
        write(session/'snapshot.json',{'epoch':time.time(),'free':False,'busy':True,'worker':True})
        b.handle(msg(7,'/sendlog',n=8));assert not (session/'request.json').exists()
        b.handle(msg(8,'/sendlog','group',n=9));assert not (session/'request.json').exists()
        b.handle(msg(8,'/sendlog',n=10));assert read(session/'request.json')['command']=='sendlog'
        calls=[];b.stream_control486=lambda cmd:calls.append(cmd)
        for suffix in ('','off','480','720','1080','fps15','fps30','status'):
            for prefix in ('/st','/stream'):b.handle(msg(8,prefix+suffix,n=11))
        b.handle(msg(7,'/st'));b.handle(msg(8,'/st','group'));b.handle(msg(8,'/st720p'))
        assert calls==[s or 'start' for s in ('','off','480','720','1080','fps15','fps30','status') for _ in range(2)]
        assert stream_command486('/st720p') is None
        assert live_command498('/live')=='start' and live_command498('/live1')=='1' and live_command498('/liveoff')=='off'
        assert live_command498('/live3') is None
        live_calls=[];b.live_control498=lambda cmd:live_calls.append(cmd)
        for suffix in ('','1','2','5','status','off'):b.handle(msg(8,'/live'+suffix))
        b.handle(msg(7,'/live'));b.handle(msg(8,'/live','group'))
        assert live_calls==['start','1','2','5','status','off']
        assert len(menu_keyboard502('rtmpmenu')['inline_keyboard'])==8
        assert rtmp_command497('/rtmpopen')=='open'
        assert [x['callback_data'] for x in menu_keyboard502('main')['inline_keyboard'][0]]==['as502:rtmpopen','as502:rtmpoff']
        assert 'update' in MENU_ACTIONS502 and 'rollback' in MENU_ACTIONS502 and 'updateaso' in MENU_ACTIONS502
        assert app_update_target512(b'# All Self Web updater 5.12. test')=='5.12'
        assert app_version_tuple512('5.12')>app_version_tuple512('5.9')
        saved=b.pending;b.pending=None
        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'app_update_abi':1}), __import__('unittest.mock',fromlist=['patch']).patch(__name__+'.app_update_preflight524',return_value=('5.23','5.24',True)):
            req=session/'request.json';req.unlink(missing_ok=True)
            b.handle(msg(7,'/updateaso'));b.handle(msg(8,'/updateaso','group'));assert not req.exists()
            b.handle(msg(8,'/updateaso',n=992));assert read(req,{})['command']=='updateaso'
            req.unlink();b.pending=saved
        # Owner-only /run and its menu buttons; old apps are not sent an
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
        assert module_rollback508(store) and module_selection508(store)['active']==checksum
        assert live_keyboard502(1,720,65,True)['inline_keyboard'][0][0]['text']=='✓ 1s'
        assert 'stfps30' in MENU_ACTIONS502 and 'sendlog' in MENU_ACTIONS502 and 'stop' in MENU_ACTIONS502
        cb_events=[];saved_call=b.call;b.call=lambda m,p=None:cb_events.append((m,p))
        def cb(uid,data,typ='private',mid=10):
            return {'update_id':98,'callback_query':{'id':'cb','data':data,'from':{'id':uid},'message':{'message_id':mid,'chat':{'id':uid,'type':typ}}}}
        b.handle(cb(7,'as502:photo'));b.handle(cb(8,'as502:photo','group'));assert not cb_events
        b.handle(cb(8,'as502:photo'));assert [x[0] for x in cb_events]==['answerCallbackQuery','editMessageText']
        assert cb_events[-1][1]['message_id']==10 and cb_events[-1][1]['chat_id']==8
        assert 'Live ảnh Telegram' in cb_events[-1][1]['text']
        assert any(button.get('callback_data')=='as502:main' for row in cb_events[-1][1]['reply_markup']['inline_keyboard'] for button in row)
        cb_events.clear()
        b.handle(cb(8,'as502:main'));assert [x[0] for x in cb_events]==['answerCallbackQuery','editMessageText']
        assert cb_events[-1][1]['message_id']==10
        b.handle(cb(8,'as502:stop'));assert b.menu_confirm502[0]=='stop' and not (session/'stop-request498.json').exists()
        b.handle(cb(8,'as502:cancel'));assert b.menu_confirm502 is None
        b.handle(cb(8,'lv502:liveoff'));assert cb_events[-1][0]=='answerCallbackQuery'
        b.call=saved_call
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
        asyncio.run(check_loop498())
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
        assert relay_args[relay_args.index('-rtmp_tcurl')+1]=="rtmps://dc1-1.rtmp.t.me/s"
        assert STREAM_PACKAGES487[-1]=='imageio-ffmpeg==0.6.0'
        assert STREAM_RUNTIME487=='stream-runtime487'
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
    print('ALLSELF_TELEGRAM_451_SELFTEST_OK')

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
    local544=os.environ.get('ALLSELF_STREAM_LOCAL544')=='1'
    ffmpeg=binary486('ffmpeg');cloudflared=None if local544 else binary486('cloudflared')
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
                player=stream_open_player498(MediaPlayer,capture)
            except Exception as e:
                await stop_child486(capture)
                stream_diagnostic498(folder,'media-open',e)
                raise RuntimeError('Mac không mở được video màn hình H.264; kiểm tra Screen Recording và VideoToolbox.') from None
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
            stream_diagnostic498(folder,'offer',e)
            reason=stream_safe_error498(e,'Không tạo được kết nối WebRTC. Kiểm tra mạng hoặc quyền ghi màn hình.')
            stop.set()
            return web.Response(status=503,text=reason,headers=headers)
        finally:offer_busy=False
    try:
        app=web.Application(client_max_size=131072)
        app.router.add_get('/',page);app.router.add_get('/watch/{key}',page);app.router.add_get('/health',health);app.router.add_post('/offer',offer)
        runner=web.AppRunner(app,access_log=None,shutdown_timeout=2);await runner.setup()
        site=web.TCPSite(runner,'127.0.0.1',0);await site.start()
        port=runner.addresses[0][1]
        if local544:
            write(folder/'local-rtc544.json',{'port':port,'token':token})
            stream_state486(folder,'ready','WebRTC nội bộ sẵn sàng, không cần tunnel thứ hai.')
            while not stop.is_set() and os.getppid()==parent and time.monotonic()<deadline:
                if capture is not None and capture.poll() is not None:reason='Mất video màn hình Mac.';break
                await asyncio.sleep(.25)
            stream_state486(folder,'ended',reason)
            return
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
        (folder/'local-rtc544.json').unlink(missing_ok=True)
        # End capture first so MediaPlayer's demux thread can unblock.
        await stop_child486(capture)
        if pc is not None:await pc.close()
        if player is not None and player.video is not None:player.video.stop()
        if runner is not None:await runner.cleanup()
        await stop_child486(tunnel)
        if logfile:logfile.close()
    stream_state486(folder,'ended',reason)
    if os.getppid()!=parent:shutil.rmtree(folder,ignore_errors=True)

def https_frame_args547(ff,index,height,out):
    if not str(index).isdigit() or height not in (480,720):raise ValueError('screen configuration')
    return [ff,'-hide_banner','-nostdin','-loglevel','error','-f','avfoundation','-framerate','15','-capture_cursor','1','-i',str(index)+':none','-an','-vf','fps=8,scale=-2:'+str(height),'-c:v','mjpeg','-q:v','10','-threads','1','-f','image2','-update','1','-atomic_writing','1',str(out)]
def stream_https547(folder,height):
    parent=os.getppid();stop=threading.Event();proc=None
    for sig in (signal.SIGTERM,signal.SIGINT):signal.signal(sig,lambda *args:stop.set())
    frame=folder/'latest547.jpg'
    try:
        ff=binary486('ffmpeg');stream_state486(folder,'starting','Đang mở màn hình qua HTTPS.')
        result=subprocess.run([ff,'-hide_banner','-f','avfoundation','-list_devices','true','-i',''],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=8)
        found=SCREEN486.search(result.stderr.decode(errors='replace'))
        if not found:raise RuntimeError('Không thấy Capture screen 0. Kiểm tra quyền ghi màn hình.')
        proc=subprocess.Popen(https_frame_args547(ff,found[1],min(height,720),frame),stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        deadline=time.monotonic()+600;last=time.monotonic();stamp=None;started=False
        while not stop.is_set() and os.getppid()==parent and time.monotonic()<deadline:
            if proc.poll() is not None:raise RuntimeError('FFmpeg đã dừng trước khi kết thúc phiên HTTPS.')
            try:
                st=frame.stat()
                if 0<st.st_size<=2*1024*1024 and st.st_mtime_ns!=stamp:
                    stamp=st.st_mtime_ns;last=time.monotonic()
                    if not started:stream_state486(folder,'connected','Mac đã tạo khung hình HTTPS.');started=True
            except OSError:pass
            if time.monotonic()-last>15:raise RuntimeError('Mac không tạo được khung hình HTTPS trong 15 giây; kiểm tra quyền Screen Recording.')
            stop.wait(.25)
        stream_state486(folder,'ended','Phiên video HTTPS đã dừng.')
    except (OSError,RuntimeError,subprocess.SubprocessError) as e:
        stream_state486(folder,'error',str(e)[:300] if isinstance(e,RuntimeError) else 'Không mở được FFmpeg HTTPS.')
    finally:
        if proc and proc.poll() is None:
            with contextlib.suppress(ProcessLookupError):proc.terminate()
            try:proc.wait(timeout=3)
            except subprocess.TimeoutExpired:proc.kill();proc.wait()
        frame.unlink(missing_ok=True)

def stream_main486(folder,height,fps):
    if os.environ.get('ALLSELF_STREAM_HTTPS547')=='1':return stream_https547(folder,height)
    try:
        stream_state486(folder,'starting','Đang mở HTTPS tunnel.')
        asyncio.run(stream_loop498(folder,height,fps))
    except Exception as e:
        stream_diagnostic498(folder,'main',e)
        message='Thiếu thư viện aiortc/aiohttp trong stream-venv.' if isinstance(e,ImportError) else stream_safe_error498(e,'Không mở được Live View; kiểm tra quyền và kết nối Mac.')
        with contextlib.suppress(OSError):stream_state486(folder,'error',message)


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

# RTMPS destination restricted to Telegram. Never accept keys from bot messages.
from urllib.parse import urlsplit
def rtmp_command497(text):
    m=re.fullmatch(r'/rtmp(off|status|480|720|1080|fps15|fps30|fps60|test|hw|sw|auto|diag|view|open)?',text)
    if m:return m[1] or 'start'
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
    if height not in QUALITY486 or fps not in (15,30,60) or not str(index).isdigit():raise ValueError('invalid screen configuration')
    # Normalized zero-based video/audio timestamps and fixed frame cadence.
    # Use 16:9 output with square pixels, padded rather than distorted.
    width={480:854,720:1280,1080:1920}[height]
    video=['-re','-f','lavfi','-i','testsrc2=size='+str(width)+'x'+str(height)+':rate='+str(fps)] if test else ['-f','avfoundation','-framerate',str(fps),'-capture_cursor','1','-i',str(index)+':none']
    vf='setpts=PTS-STARTPTS,fps='+str(fps)+',scale='+str(width)+':'+str(height)+':force_original_aspect_ratio=decrease:force_divisible_by=2,pad='+str(width)+':'+str(height)+':(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv420p'
    if encoder=='libx264':encoding=['-c:v','libx264','-preset','ultrafast','-tune','zerolatency','-threads','2']
    elif encoder=='h264_videotoolbox':encoding=['-c:v','h264_videotoolbox','-allow_sw','0','-realtime','1']
    else:raise ValueError('invalid RTMP encoder')
    return [ffmpeg,'-hide_banner','-nostdin','-loglevel','error','-progress','pipe:1']+video+['-re','-f','lavfi','-i','anullsrc=r=44100:cl=stereo','-map','0:v:0','-map','1:a:0','-vf',vf,'-af','asetpts=N/SR/TB','-fps_mode','cfr','-pix_fmt','yuv420p']+encoding+['-profile:v','main','-b:v',QUALITY486[height],'-maxrate',QUALITY486[height],'-bufsize',QUALITY486[height],'-g',str(fps*2),'-force_key_frames','expr:gte(t,n_forced*2)','-bf','0','-c:a','aac','-b:a','96k','-ar','44100','-avoid_negative_ts','make_zero','-max_interleave_delta','250000','-flush_packets','1','-f','flv','-flvflags','no_duration_filesize','-rw_timeout','15000000','-tls_verify','1',destination]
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
    rtmp_codec60_smoke535(ff)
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
        print('ALLSELF_RTMP60_FLV_DECODE_PASS frames='+str(len(frames)),flush=True)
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
        minutes=rtmp_minutes530(os.environ.get('ALLSELF_RTMP_MINUTES530','10'))
        deadline=time.monotonic()+rtmp_duration530(test,minutes)
        write(folder/'rtmp-clock536.json',{'deadline':deadline,'minutes':minutes})
        timeout_message='Đã kết thúc 60 giây bảng màu.' if test else 'RTMP tự dừng sau '+str(minutes)+' phút.' 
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
                        if now>=deadline:reason=timeout_message;break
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
        if time.monotonic()>=deadline:reason=timeout_message
        rtmp_state497(folder,'ended',reason)
    except Exception as e:
        rtmp_state497(folder,'error',str(e) if type(e) is RuntimeError else 'Không mở được RTMP; kiểm tra cấu hình trên Mac.')
    finally:
        rtmp_end_child499(capture)
        if relay:relay.close()
        if os.getppid()!=parent:shutil.rmtree(folder,ignore_errors=True)

def live_command498(text):
    m=re.fullmatch(r'/live(1|2|5|off|status)?',text)
    return (m[1] or 'start') if m else None
class LiveRetry498(Exception):
    def __init__(self,seconds):self.seconds=max(1,min(600,int(seconds)))
def live_wait533(interval,started,now):
    # A slow upload has already consumed the interval. No extra full sleep.
    # One capture/upload at a time; no catch-up burst or queued stale frames.
    return max(.05,float(interval)-max(0.,now-started))
def live_upload498(token,owner,message_id,data,caption,markup=None):
    fields={'chat_id':str(owner)}
    if markup is not None:fields['reply_markup']=json.dumps(markup,ensure_ascii=False)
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

MENU_TITLES502={'main':'All Self · Bảng điều khiển','capture':'Chụp và quay màn hình','photo':'Live ảnh Telegram','rtmpmenu':'RTMP Telegram','streammenu':'WebRTC · Live View','runner':'Vòng tối ưu và giới hạn chat','logs':'ChatGPT và nhật ký','modulemenu':'Quản lý module Telegram'}
MENU_ROWS502={
    'main':[[('▶ Bật / xem Live','rtmpopen'),('⏹ Tắt Live','rtmpoff')],[('Trạng thái','status'),('Chụp / quay','capture')],[('Live ảnh','photo'),('RTMP','rtmpmenu'),('WebRTC','streammenu')],[('Benchmark','runner'),('Chat / nhật ký','logs')],[('Module Telegram','modulemenu'),('Hướng dẫn','h')],[('Bắt đầu ASO','run'),('Cập nhật ASO','updateaso')],[('Cài đặt ASO','settingsmenu')],[('✨ Control Center','control'),('Đóng Center','controloff')]],
    'capture':[[('Chụp ảnh','s')],[('Quay 5s','r5'),('15s','r15'),('30s','r30'),('60s','r60')]],
    'photo':[[('Bật Live','live'),('Thông tin','livestatus'),('Tắt','liveoff')],[('1 giây','live1'),('2 giây','live2'),('5 giây','live5')],[('480p','live480'),('720p','live720'),('1080p','live1080')],[('JPEG 45%','liveq45'),('65%','liveq65'),('85%','liveq85')],[('Bật/tắt info','liveinfo')]],
    'rtmpmenu':[[('Bật RTMP','rtmp'),('Trạng thái','rtmpstatus'),('Tắt','rtmpoff')],[('480p','rtmp480'),('720p','rtmp720'),('1080p','rtmp1080')],[('15 FPS','rtmpfps15'),('30 FPS','rtmpfps30'),('60 FPS','rtmpfps60')],[('CPU','rtmpsw'),('GPU','rtmphw'),('Auto','rtmpauto')],[('1 phút','rtmp1'),('5 phút','rtmp5'),('10 phút','rtmp10'),('30 phút','rtmp30')],[('60 phút','rtmp60'),('120 phút','rtmp120'),('Test màu','rtmptest')],[('Chẩn đoán lỗi','rtmpdiag'),('Mở kênh LIVE','rtmpview')]],
    'streammenu':[[('Bật WebRTC','st'),('Trạng thái','ststatus'),('Tắt','stoff')],[('480p','st480'),('720p','st720'),('1080p','st1080')],[('15 FPS','stfps15'),('30 FPS','stfps30')],[('localhost.run','stlhr'),('Cloudflare','stcf')]],
    'runner':[[('Bắt đầu','run'),('Trạng thái','status')],[('Giới hạn 10','lc10'),('20','lc20'),('30','lc30'),('50','lc50')],[('Dừng vòng','stop'),('Khởi động lại','rs')]],
    'logs':[[('Xem ChatGPT','chat'),('Xem log','log')],[('Gửi log vào ChatGPT','sendlog')],[('Im lặng tiến độ','quiet'),('Bật tiến độ','unquiet')]],
    'modulemenu':[[('Phiên bản','version'),('Cập nhật','update')],[('Nạp lại','reload'),('Quay lui','rollback')],[('Cập nhật toàn bộ All Self','updateaso')]]
}
SETTINGS_ACTIONS523={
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

MODULE_VERSION508="1.0.36"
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
    if tuple(map(int,version.split('.')))<=tuple(map(int,MODULE_VERSION508.split('.'))):return False,MODULE_VERSION508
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
            time.sleep(2)
            continue
        return rc or 0
    return 0

def app_version_tuple512(value):
    if not isinstance(value,str) or not re.fullmatch(r'[0-9]+(?:\.[0-9]+){1,3}',value):raise ValueError('version')
    return tuple(int(x) for x in value.split('.'))
def app_update_target512(data):
    m=re.search(rb'(?m)^# All Self Web updater ([0-9]+(?:\.[0-9]+){1,3})\.',data)
    if not m:raise ValueError('version header')
    return m[1].decode()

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

CONTROL_PAGE539="<!doctype html><html lang=\"vi\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1,viewport-fit=cover\"><script src=\"https://telegram.org/js/telegram-web-app.js\"></script><title>ASO Control Center</title><style>\n*{box-sizing:border-box}body{margin:0;background:#11161e;color:#f0f4fa;font:15px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;padding:18px 16px 100px}header{display:flex;justify-content:space-between;align-items:center;margin:8px 0 20px}h1{font-size:23px;margin:0}small,.muted{color:#a1adbd}#online{font-size:12px;color:#64e3ad}section{display:none}section.on{display:block}.card{background:#202936;border:1px solid #303c4c;border-radius:20px;padding:17px;margin-bottom:14px}.big{font-size:37px;color:#64e3ad;font-weight:750;margin:8px 0}.track{height:7px;border-radius:8px;background:#3a4655;overflow:hidden}.track div{height:100%;background:#64e3ad;width:0;transition:width .35s}p{line-height:1.5;overflow-wrap:anywhere}button{font:inherit;color:#edf4ff;background:#283445;border:1px solid #3d4b5e;border-radius:13px;padding:13px 8px;min-height:48px;cursor:pointer}button:active{transform:scale(.97)}button:disabled{opacity:.45}button.primary{background:#176e54;border-color:#369b79}button.danger{color:#ff9999}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.wide{width:100%;margin-top:10px}nav{position:fixed;bottom:0;left:0;right:0;display:flex;padding:10px 8px calc(10px + env(safe-area-inset-bottom));gap:4px;background:#161e29;border-top:1px solid #344153}nav button{flex:1;min-width:0;font-size:11px;background:transparent;border:0;padding:6px 1px}nav button.sel{color:#64e3ad}nav span{display:block;font-size:20px;margin-bottom:4px}#notice{position:fixed;bottom:80px;left:12px;right:12px;background:#334256;padding:12px;border-radius:12px;display:none;z-index:3}h2{font-size:17px;margin:0 0 12px}button.chosen{border-color:#64e3ad;color:#64e3ad}.foot{font-size:12px;color:#9aabbd}.feedback{white-space:pre-wrap;overflow-wrap:anywhere;line-height:1.55;font-size:14px}.event{padding:11px 0;border-top:1px solid #344153}.event time{display:block;color:#9aabbd;font-size:11px;margin-bottom:5px}.event strong{color:#64e3ad;font-size:12px}.event p{margin:5px 0}.feedback-card{margin-top:14px}#latestReply{max-height:55vh;overflow:auto}.event-list{max-height:45vh;overflow:auto}.composer{display:flex;gap:8px;align-items:end;margin-top:12px}textarea{flex:1;min-width:0;min-height:65px;max-height:160px;resize:vertical;background:#141c27;color:#f0f4fa;border:1px solid #3d4b5e;border-radius:12px;padding:12px;font:inherit}.rich{white-space:normal;overflow-wrap:anywhere}.rich p{white-space:pre-wrap;margin:8px 0}.rich pre{white-space:pre;overflow:auto;background:#11161e;border-radius:10px;padding:12px;font-size:12px}.rich code{font-family:monospace;background:#141c27;padding:2px 4px}.rich h3,.rich h4{margin:14px 0 6px}.rich table{border-collapse:collapse;width:100%;font-size:12px}.rich td,.rich th{border:1px solid #3d4b5e;padding:6px;text-align:left}.rich a{color:#80b8ff}.user-event{color:#80b8ff}\n</style></head><body><header><div><h1>ALL SELF PRO</h1><small>Remote Control Center</small></div><span id=\"online\">Đang kết nối</span></header>\n<section id=\"home\" class=\"on\"><div class=\"card\"><small>BENCHMARK</small><div class=\"big\" id=\"percent\">—</div><div class=\"track\"><div id=\"bar\"></div></div><p id=\"status\">Đang kết nối Mac...</p><small id=\"chat\"></small></div><div class=\"grid\"><button class=\"primary\" data-c=\"run\">▶ Chạy ASO</button><button class=\"danger\" data-c=\"stop\">■ Dừng ASO</button><button data-tab=\"live\">📺 RTMP / Live</button><button data-c=\"s\">📸 Chụp màn hình</button><button data-tab=\"chatpage\">💬 ChatGPT</button><button data-c=\"rs\">↻ Restart</button></div></section>\n<section id=\"live\"><div class=\"card\"><h2>📺 RTMP LIVE</h2><p id=\"rtmp\">—</p><div class=\"grid\"><button class=\"primary\" data-c=\"rtmpopen\">▶ Bật RTMP</button><button class=\"danger\" data-c=\"rtmpoff\">■ Tắt</button></div><p class=\"muted\">Thời lượng</p><div class=\"grid three\"><button data-c=\"rtmp1\">1 phút</button><button data-c=\"rtmp5\">5 phút</button><button data-c=\"rtmp10\">10 phút</button><button data-c=\"rtmp30\">30 phút</button><button data-c=\"rtmp60\">60 phút</button><button data-c=\"rtmp120\">120 phút</button></div><p class=\"muted\">Chất lượng</p><div class=\"grid three\"><button data-c=\"rtmp480\">480p</button><button data-c=\"rtmp720\">720p</button><button data-c=\"rtmp1080\">1080p</button><button data-c=\"rtmpfps15\">15 FPS</button><button data-c=\"rtmpfps30\">30 FPS</button><button data-c=\"rtmpfps60\">60 FPS</button><button data-c=\"rtmpsw\">CPU</button><button data-c=\"rtmphw\">GPU</button><button data-c=\"rtmpauto\">Auto</button></div></div><div class=\"card\"><h2>Live View · trực tiếp</h2><img id=\"liveFrame\" alt=\"Màn hình Mac\" style=\"width:100%;display:none;border-radius:12px;background:#000\"/><small id=\"frameStatus\">Chưa có hình</small><p id=\"photo\">—</p><div class=\"grid three\"><button data-c=\"centerlive1\">1 giây</button><button data-c=\"centerlive2\">2 giây</button><button data-c=\"centerlive5\">5 giây</button></div><button class=\"wide\" data-c=\"liveoff\">Dừng Live ảnh</button></div><div class=\"card\"><h2>Video trực tiếp · Live View</h2><img id=\"httpsFrame547\" alt=\"Màn hình Mac\" style=\"display:none;width:100%;background:#000;border-radius:12px\"/><button class=\"primary wide\" id=\"httpsConnect547\" type=\"button\">▶ Xem trực tiếp qua HTTPS</button><small id=\"httpsStatus547\">Không cần WebRTC / TURN</small><video id=\"rtcVideo\" playsinline autoplay muted controls style=\"width:100%;background:#000;border-radius:12px\"></video><p id=\"webrtc\">—</p><button class=\"primary wide\" id=\"rtcConnect\" type=\"button\">Thử WebRTC (P2P)</button><small id=\"rtcStatus\"></small><div class=\"grid\"><button id=\"rtcStop544\" type=\"button\">Dừng video</button></div></div></section>\n<section id=\"chatpage\"><div class=\"card\"><h2>ChatGPT và nhật ký</h2><p id=\"chat2\">—</p><div class=\"grid\"><button data-c=\"chat\">Xem ChatGPT</button><button data-c=\"log\">Xem nhật ký</button><button data-c=\"sendlog\">Gửi log</button><button data-c=\"status\">Trạng thái</button></div><p class=\"foot\">Phản hồi mới nhất được đồng bộ ngay bên dưới; bản đầy đủ vẫn có trong Telegram.</p></div><div class=\"card\"><h2>Phản hồi ChatGPT</h2><small id=\"replyState\">Chưa có dữ liệu</small><div class=\"feedback rich\" id=\"latestReply\">Chưa có phản hồi.</div><form id=\"chatForm\"><div class=\"composer\"><textarea id=\"chatInput\" maxlength=\"12000\" placeholder=\"Nhắn ChatGPT trên Mac...\" aria-label=\"Tin nhắn ChatGPT\" required></textarea><button class=\"primary\" id=\"chatSend\" type=\"submit\">Gửi ↑</button></div><small id=\"chatReceipt\" class=\"foot\">Dùng chung hàng đợi ưu tiên với Telegram.</small></form></div><div class=\"card\"><h2>Ảnh và video màn hình</h2><button class=\"wide\" data-c=\"s\">Chụp ảnh</button><img id=\"captureImage\" alt=\"Ảnh chụp Mac\" style=\"display:none;width:100%;border-radius:12px;margin-top:12px\"/><video id=\"captureVideo\" controls playsinline style=\"display:none;width:100%;margin-top:12px\"></video><small id=\"captureStatus\"></small><div class=\"grid three\"><button data-c=\"r5\">5s</button><button data-c=\"r15\">15s</button><button data-c=\"r30\">30s</button></div></div></section>\n<section id=\"update\"><div class=\"card\"><h2>Phiên bản</h2><p id=\"version\">—</p><button class=\"primary wide\" data-c=\"update\">Cập nhật riêng module</button><button class=\"wide\" data-c=\"version\">Kiểm tra phiên bản</button><button class=\"wide\" data-c=\"rollback\">Quay lại bản trước</button><p class=\"foot\">Cập nhật hoặc rollback sẽ đóng phiên Control Center. Mở lại bằng /control.</p></div></section>\n<section id=\"settings\"><div class=\"card\"><h2>Cài đặt ASO</h2><p id=\"settingsText\">—</p><div class=\"grid\"><button data-c=\"loginon\">Tự mở: bật</button><button data-c=\"loginoff\">Tự mở: tắt</button><button data-c=\"hiddenon\">Mở ẩn: bật</button><button data-c=\"hiddenoff\">Mở ẩn: tắt</button><button data-c=\"benchsendon\">Gửi khi đo: bật</button><button data-c=\"benchsendoff\">Gửi khi đo: tắt</button><button data-c=\"quiet\">Im tiến độ</button><button data-c=\"unquiet\">Bật tiến độ</button></div><button class=\"wide danger\" data-c=\"controloff\">Đóng phiên Control Center</button></div></section>\n<div class=\"card feedback-card\"><h2>🔔 Phản hồi ASO</h2><small id=\"lastCommand\">Chưa gửi lệnh trong phiên này.</small><div id=\"eventList\" class=\"event-list\"><p class=\"muted\">Chưa có phản hồi.</p></div></div><nav><button class=\"sel\" data-tab=\"home\"><span>⌂</span>Trang chủ</button><button data-tab=\"live\"><span>◉</span>Live</button><button data-tab=\"chatpage\"><span>▤</span>Chat</button><button data-tab=\"update\"><span>⇩</span>Update</button><button data-tab=\"settings\"><span>⚙</span>Cài đặt</button></nav><div id=\"notice\"></div>\n<script>\nconst tg=window.Telegram&&window.Telegram.WebApp;tg?.ready();tg?.expand();const init=tg?.initData||'';const $=id=>document.getElementById(id);let busy=false,toastTimer;\nfunction toast(t){$('notice').textContent=t;$('notice').style.display='block';clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('notice').style.display='none',3500)}\nfunction tab(id){document.querySelectorAll('section').forEach(e=>e.classList.toggle('on',e.id===id));document.querySelectorAll('nav button').forEach(e=>e.classList.toggle('sel',e.dataset.tab===id))}\nasync function request(route,body){const r=await fetch('./'+route,{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify(body||{}),cache:'no-store'});if(!r.ok){let detail='';try{detail=(await r.json()).error||''}catch(e){}throw Error(detail|| (r.status===403?'Mở lại bằng Telegram /control':r.status===409?'Đang có lệnh chờ xử lý':'Kết nối gián đoạn (HTTP '+r.status+')'))}return r.json()}\nlet feedKey='',replyKey='';\nfunction inlineRich(node,text){\n  const pattern=/(\\*\\*[^*\\n]+\\*\\*|\\x60[^\\x60\\n]+\\x60|\\[[^\\]\\n]+\\]\\(https?:\\/\\/[^\\s)]+\\))/g;\n  let pos=0;for(const match of text.matchAll(pattern)){node.append(document.createTextNode(text.slice(pos,match.index)));const t=match[0];let el;if(t.startsWith('**')){el=document.createElement('strong');el.textContent=t.slice(2,-2)}else if(t.startsWith('\\x60')){el=document.createElement('code');el.textContent=t.slice(1,-1)}else{const i=t.lastIndexOf('](');el=document.createElement('a');el.textContent=t.slice(1,i);el.href=t.slice(i+2,-1);el.target='_blank';el.rel='noopener noreferrer';el.addEventListener('click',e=>{if(tg?.openLink){e.preventDefault();tg.openLink(el.href)}})}node.append(el);pos=match.index+t.length}node.append(document.createTextNode(text.slice(pos)));\n}\nfunction renderRich(node,text){node.replaceChildren();const lines=text.split('\\n');let i=0;const fence='\\x60\\x60\\x60';const cells=s=>s.trim().replace(/^\\||\\|$/g,'').split('|').map(x=>x.trim());while(i<lines.length){const line=lines[i++];if(line.startsWith(fence)){const pre=document.createElement('pre');let code=[];while(i<lines.length&&!lines[i].startsWith(fence))code.push(lines[i++]);if(i<lines.length)i++;pre.textContent=code.join('\\n');node.append(pre);continue}if(line.includes('|')&&i<lines.length&&/^\\s*\\|?\\s*:?-{3,}/.test(lines[i])&&lines[i].includes('|')){const table=document.createElement('table');const add=(row,tag)=>{const tr=document.createElement('tr');for(const v of cells(row)){const cell=document.createElement(tag);inlineRich(cell,v);tr.append(cell)}table.append(tr)};add(line,'th');i++;while(i<lines.length&&lines[i].includes('|')&&lines[i].trim())add(lines[i++],'td');node.append(table);continue}if(!line.trim())continue;let p;const heading=line.match(/^#{1,6}\\s+(.*)$/);if(heading){p=document.createElement('h3');inlineRich(p,heading[1])}else{p=document.createElement('p');inlineRich(p,line.replace(/^\\s*[-*]\\s+/,'• '))}node.append(p)}}\nfunction renderFeedback(d){const reply=d.reply||'Chưa có phản hồi.';if(reply!==replyKey){replyKey=reply;renderRich($('latestReply'),reply)}$('replyState').textContent=d.reply_state||'Chưa có dữ liệu';const rows=d.events||[];const key=JSON.stringify(rows);if(key===feedKey)return;feedKey=key;const box=$('eventList');box.replaceChildren();if(!rows.length){const p=document.createElement('p');p.className='muted';p.textContent='Chưa có phản hồi.';box.append(p)}for(const row of rows.slice().reverse()){const item=document.createElement('div');item.className='event';const time=document.createElement('time');time.textContent=new Date(row.epoch*1000).toLocaleTimeString();const title=document.createElement('strong');title.textContent=row.kind==='user'?'BẠN':row.kind==='command'?'LỆNH':row.kind==='media'?'TỆP / ẢNH / VIDEO':'PHẢN HỒI';const p=document.createElement('p');p.className='feedback';p.textContent=row.text;item.append(time,title,p);box.append(item)}}\nasync function poll(){if(!init){$('online').textContent='Chỉ mở từ Telegram';return}try{const d=await request('state');$('online').textContent=d.fresh?'● Online':'● Chưa đồng bộ';$('percent').textContent=d.progress||'—';$('bar').style.width=Math.max(0,Math.min(100,parseFloat(d.progress)||0))+'%';$('status').textContent=d.status||'Chưa có dữ liệu';$('chat').textContent=$('chat2').textContent=d.chat||'—';$('rtmp').textContent=d.rtmp;$('photo').textContent=d.photo;$('webrtc').textContent=d.webrtc;$('version').textContent=d.version;$('settingsText').textContent=d.settings;renderFeedback(d);capture543(d);document.querySelectorAll('[data-c]').forEach(e=>e.classList.toggle('chosen',(d.selected||[]).includes(e.dataset.c)))}catch(e){$('online').textContent=e.message}finally{setTimeout(poll,3000)}}\nlet mediaKeys={},mediaURLs={},pc543=null;\nasync function media543(name,element,key){if(!key||mediaKeys[name]===key)return;const r=await fetch('./media',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({kind:name}),cache:'no-store'});if(!r.ok)throw Error('Chưa có dữ liệu ảnh/video');const blob=await r.blob();const url=URL.createObjectURL(blob);const el=$(element);if(mediaURLs[name])URL.revokeObjectURL(mediaURLs[name]);mediaURLs[name]=url;mediaKeys[name]=key;el.src=url;el.style.display='block'}\nasync function liveFrame543(){try{if(init&&!httpsAbort547&&$('httpsConnect547').disabled===false&&document.getElementById('live').classList.contains('on')){const d=await request('state');if(d.live_frame){await media543('live','liveFrame',d.live_frame);$('frameStatus').textContent='Ảnh cập nhật trực tiếp từ Mac'}}}catch(e){$('frameStatus').textContent=e.message}finally{setTimeout(liveFrame543,1000)}}\nasync function capture543(d){try{if(!document.getElementById('chatpage').classList.contains('on'))return;if(d.capture_image)await media543('image','captureImage',d.capture_image);if(d.capture_video)await media543('video','captureVideo',d.capture_video);if(d.capture_image||d.capture_video)$('captureStatus').textContent='Ảnh/video mới nhất của phiên'}catch(e){$('captureStatus').textContent=e.message}}\nconst sleep544=ms=>new Promise(r=>setTimeout(r,ms));\nlet rtcAttempt544=0,rtcFallback545=false,httpsRun547=0,httpsAbort547=null,httpsURL547=null;\nfunction stopHTTPS547(){++httpsRun547;if(httpsAbort547)httpsAbort547.abort();httpsAbort547=null;const img=$('httpsFrame547');img.style.display='none';img.removeAttribute('src');delete img.dataset.ready;if(httpsURL547)URL.revokeObjectURL(httpsURL547);httpsURL547=null}\nasync function startHTTPS547(){\n stopHTTPS547();const attempt=httpsRun547;const b=$('httpsConnect547');b.disabled=true;\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;$('rtcVideo').style.display='none';\n const status=$('httpsStatus547');status.textContent='Đang chuẩn bị luồng HTTPS…';\n try{\n   await request('command',{command:'centerhttps'});\n   let seq='',frames=0,windowAt=performance.now(),lastFrame=performance.now(),began=lastFrame;\n   while(attempt===httpsRun547){\n     if(!document.getElementById('live').classList.contains('on')){await sleep544(500);lastFrame=performance.now();continue}\n     const controller=new AbortController();httpsAbort547=controller;const timer=setTimeout(()=>controller.abort(),18000);\n     try{\n       const res=await fetch('./state',{method:'POST',headers:{'Content-Type':'application/json','X-Telegram-Init-Data':init},body:JSON.stringify({frame_only:true,seq}),signal:controller.signal,cache:'no-store'});\n       if(attempt!==httpsRun547)return;\n       if(res.status===403||res.status===410){status.textContent='Phiên hết hạn';break}\n       if(!res.ok)throw Error('HTTP '+res.status);\n       const data=await res.json();\n       if(attempt!==httpsRun547)return;\n       if(data.jpeg&&data.seq&&data.seq!==seq){\n         const img=$('httpsFrame547'),url='data:image/jpeg;base64,'+data.jpeg;\n         const loaded=await new Promise(resolve=>{const test=new Image();const t=setTimeout(()=>resolve(false),4000);test.onload=()=>{clearTimeout(t);resolve(true)};test.onerror=()=>{clearTimeout(t);resolve(false)};test.src=url});\n         if(attempt!==httpsRun547)return;\n         if(!loaded){status.textContent='Đã nhận dữ liệu nhưng iPhone không giải mã được JPEG';continue}\n         img.src=url;img.style.display='block';seq=data.seq;lastFrame=performance.now();frames++;\n         const elapsed=lastFrame-windowAt;\n         if(elapsed>=1000){status.textContent='HTTPS · '+Math.round(frames*1000/elapsed)+' FPS · '+Math.round(data.bytes/1024)+' KB/ảnh';frames=0;windowAt=lastFrame}\n         else if(!img.dataset.ready){img.dataset.ready='1';status.textContent='Đã nhận hình trực tiếp'}\n       }else if(!data.unchanged){status.textContent='HTTPS: '+(data.detail||'Chưa có khung hình')}\n     }catch(e){if(attempt!==httpsRun547)return;status.textContent='HTTPS: '+(e.name==='AbortError'?'Tải ảnh quá 18 giây':e.message)}\n     finally{clearTimeout(timer);if(httpsAbort547===controller)httpsAbort547=null}\n     if(performance.now()-lastFrame>15000){let d;try{d=await request('state')}catch(e){}status.textContent=d?.rtc_detail||'Chưa nhận được khung hình từ Mac';if(d?.rtc_phase==='error'||performance.now()-began>120000&&performance.now()-lastFrame>30000)break}\n     await sleep544(250)\n   }\n }catch(e){if(attempt===httpsRun547)status.textContent='HTTPS: '+e.message}\n finally{if(attempt===httpsRun547)b.disabled=false}\n}\n$('httpsConnect547').addEventListener('click',()=>{++rtcAttempt544;$('rtcConnect').disabled=false;startHTTPS547()});\n$('rtcConnect').addEventListener('click',async()=>{const b=$('rtcConnect'),attempt=++rtcAttempt544;b.disabled=true;rtcFallback545=false;stopHTTPS547();$('httpsConnect547').disabled=false;$('rtcVideo').style.display='block';try{\n if(pc543){pc543.close();pc543=null}$('rtcVideo').srcObject=null;\n $('rtcStatus').textContent='Đang yêu cầu Mac chuyển sang WebRTC...';\n await request('command',{command:'centerrtc'});\n let ready=false;\n for(let i=0;i<90;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');await sleep544(1500);let d;try{d=await request('state')}catch(e){continue} $('rtcStatus').textContent=d.rtc_detail||'Đang chuẩn bị WebRTC...';if(d.rtc_ready){ready=true;break}if(i>3&&d.rtc_phase==='error')throw Error(d.rtc_detail||'Mac không mở được WebRTC')}\n if(!ready)throw Error('Mac chưa sẵn sàng sau 135 giây');\n const pc=pc543=new RTCPeerConnection({iceServers:[{urls:'stun:stun.l.google.com:19302'}]});pc.addTransceiver('video',{direction:'recvonly'});\n pc.ontrack=e=>{$('rtcVideo').srcObject=e.streams[0]||new MediaStream([e.track]);$('rtcVideo').play().catch(()=>{})};\n pc.onconnectionstatechange=()=>{if(pc!==pc543)return;$('rtcStatus').textContent='WebRTC: '+pc.connectionState+(pc.connectionState==='failed'?' · ICE thất bại; thử Wi-Fi khác hoặc Live ảnh.':'')};\n await pc.setLocalDescription(await pc.createOffer());\n await new Promise((resolve,reject)=>{if(pc.iceGatheringState==='complete'){resolve();return}const t=setTimeout(()=>reject(Error('ICE timeout')),15000);pc.addEventListener('icegatheringstatechange',()=>{if(pc.iceGatheringState==='complete'){clearTimeout(t);resolve()}})});\n $('rtcStatus').textContent='Đang trao đổi tín hiệu với Mac...';\n const answer=await request('rtc',pc.localDescription);await pc.setRemoteDescription(answer);\n $('rtcStatus').textContent='Đang chờ khung hình đầu tiên…';\n let frame=false;\n for(let i=0;i<40;i++){if(attempt!==rtcAttempt544)throw Error('Đã hủy');const v=$('rtcVideo');if(v.videoWidth>0&&v.readyState>=2){frame=true;break}if(['failed','closed'].includes(pc.connectionState))throw Error('ICE / kết nối video thất bại');await sleep544(500)}\n if(!frame)throw Error('Không nhận được khung hình sau 20 giây');\n $('rtcStatus').textContent='Đang nhận video · '+$('rtcVideo').videoWidth+'×'+$('rtcVideo').videoHeight;\n }catch(e){if(attempt===rtcAttempt544){if(pc543)pc543.close();pc543=null;$('rtcStatus').textContent='WebRTC: '+e.message+' · chuyển sang HTTPS';startHTTPS547()}}finally{if(attempt===rtcAttempt544)b.disabled=false}});\n$('rtcStop544').addEventListener('click',async()=>{++rtcAttempt544;stopHTTPS547();$('httpsConnect547').disabled=false;if(pc543)pc543.close();pc543=null;$('rtcVideo').srcObject=null;$('rtcConnect').disabled=false;try{await request('command',{command:rtcFallback545?'rtcfallbackoff':'stoff'});rtcFallback545=false;$('rtcStatus').textContent='Đã yêu cầu dừng'}catch(e){$('rtcStatus').textContent=e.message}});\nwindow.addEventListener('pagehide',()=>{stopHTTPS547();if(pc543)pc543.close();Object.values(mediaURLs).forEach(URL.revokeObjectURL)});liveFrame543();\n$('chatForm').addEventListener('submit',async e=>{e.preventDefault();if(busy||!init)return;const input=$('chatInput');const text=input.value.trim();if(!text)return;busy=true;$('chatSend').disabled=true;$('chatReceipt').textContent='Đang gửi tới Mac…';try{await request('command',{command:'chat_text',text});input.value='';$('chatReceipt').textContent='Đã chuyển yêu cầu · chờ xác nhận hàng đợi';toast('Đã chuyển tin nhắn. Xem phản hồi ASO.')}catch(e){$('chatReceipt').textContent=e.message;toast(e.message)}finally{busy=false;$('chatSend').disabled=false}});document.addEventListener('click',async e=>{const b=e.target.closest('button');if(!b)return;if(b.dataset.tab){tab(b.dataset.tab);return}const c=b.dataset.c;if(!c||busy||!init)return;if(['stop','rs','rollback','update','controloff'].includes(c)&&!confirm('Xác nhận thao tác '+b.textContent+'?'))return;busy=true;b.disabled=true;try{await request('command',{command:c});tg?.HapticFeedback?.impactOccurred('light');$('lastCommand').textContent='Đã xếp lệnh /'+c+' · chờ phản hồi từ Mac';toast('Đã xếp lệnh. Xem phản hồi bên dưới.')}catch(e){toast(e.message)}finally{busy=false;b.disabled=false}});poll();\n</script></body></html>"

# Private, expiring Telegram Mini App. No filesystem access from HTTP.
CONTROL_COMMANDS539=frozenset('run stop rs status s r5 r15 r30 rtmpopen rtmpoff rtmp1 rtmp5 rtmp10 rtmp30 rtmp60 rtmp120 rtmp480 rtmp720 rtmp1080 rtmpfps15 rtmpfps30 rtmpfps60 rtmpsw rtmphw rtmpauto live1 live2 live5 liveoff st stoff chat log sendlog update version rollback loginon loginoff hiddenon hiddenoff benchsendon benchsendoff quiet unquiet controloff centerlive1 centerlive2 centerlive5 centerrtc rtcfallback rtcfallbackoff centerhttps'.split())
def control_auth539(raw,token,owner,now=None):
    from urllib.parse import parse_qsl
    try:
        if not isinstance(raw,str) or len(raw)>8192:return False
        pairs=parse_qsl(raw,keep_blank_values=True,strict_parsing=True,max_num_fields=32)
        d=dict(pairs)
        if len(d)!=len(pairs):return False
        signature=d.pop('hash')
        if not re.fullmatch(r'[0-9a-f]{64}',signature):return False
        data='\n'.join(k+'='+v for k,v in sorted(d.items()))
        key=hmac.new(b'WebAppData',token.encode(),hashlib.sha256).digest()
        if not hmac.compare_digest(signature,hmac.new(key,data.encode(),hashlib.sha256).hexdigest()):return False
        stamp=int(d['auth_date']);age=(time.time() if now is None else now)-stamp
        user=json.loads(d['user'])
        return -30<=age<=1800 and isinstance(user,dict) and type(user.get('id')) is int and user['id']==owner
    except (KeyError,ValueError,TypeError):return False

def control_local544(data):
    if not isinstance(data,dict):return None
    port=data.get('port');token=data.get('token')
    if type(port) is not int or not 1024<=port<=65535 or not isinstance(token,str) or not re.fullmatch(r'[a-f0-9]{64}',token):return None
    return ('http://127.0.0.1:'+str(port),token)

def control_rtc_url543(url):
    if not isinstance(url,str):return None
    match=re.fullmatch(r'(https://[^/]+)/watch/([a-f0-9]{64})/?',url)
    return (match[1],match[2]) if match and tunnel_base492(match[1]) else None

def control_frame548(root,folder,seq):
    import base64
    name=read(folder/'https547.json',{}).get('folder','')
    if not isinstance(name,str) or not re.fullmatch(r'live-[a-zA-Z0-9_-]{1,64}',name):return {'detail':'Mac đang chuẩn bị luồng ảnh'}
    target=root/name/'latest547.jpg'
    if target.parent.is_symlink() or target.is_symlink():return {'detail':'Đường dẫn ảnh không hợp lệ'}
    try:
        with open(target,'rb') as f:
            st=os.fstat(f.fileno())
            if not 0<st.st_size<=512*1024:return {'detail':'Kích thước ảnh không hợp lệ'}
            if time.time()-st.st_mtime>5:return {'detail':'Khung hình Mac đã cũ'}
            key=name+':'+str(st.st_mtime_ns)
            if seq==key:return {'seq':key,'unchanged':True}
            data=f.read(512*1024+1)
            if len(data)!=st.st_size or not data.startswith(b'\xff\xd8') or not data.endswith(b'\xff\xd9'):return {'detail':'JPEG chưa hoàn chỉnh'}
            return {'seq':key,'bytes':len(data),'jpeg':base64.b64encode(data).decode('ascii')}
    except OSError:return {'detail':'Mac chưa có ảnh mới'}

def control_cloudflared549():
    # Prefer the verified bundled runtime; allow an already installed local
    # Cloudflared as a fallback without downloading code or weakening TLS.
    try:return binary486('cloudflared')
    except RuntimeError:
        for candidate in ('/opt/homebrew/bin/cloudflared','/usr/local/bin/cloudflared',shutil.which('cloudflared')):
            if candidate and os.path.isfile(candidate) and os.access(candidate,os.X_OK):return candidate
        raise RuntimeError('Cloudflared unavailable')

def control_worker539(folder,owner):
    from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
    parent=os.getppid();root=folder.parent
    token=read(root/'config.json',{}).get('token','')
    if not TOKEN.fullmatch(token):
        write(folder/'state.json',{'phase':'error','reason':'Cấu hình Telegram không hợp lệ.'});return
    saved=read(root/'owner.json',{})
    if saved.get('owner')!=owner or saved.get('token_id')!=hashlib.sha256(token.encode()).hexdigest():
        write(folder/'state.json',{'phase':'error','reason':'Không xác minh được tài khoản đã ghép đôi.'});return
    stop=threading.Event();deadline=time.monotonic()+1800
    for sig in (signal.SIGTERM,signal.SIGINT):signal.signal(sig,lambda *args:stop.set())
    nonce=secrets.token_hex(24);health=secrets.token_hex(16);tunnel=None;command_lock=threading.Lock()
    def alive():
        return not stop.is_set() and os.getppid()==parent and time.monotonic()<deadline
    class Handler(BaseHTTPRequestHandler):
        def setup(self):
            super().setup();self.connection.settimeout(3)
        def log_message(self,*args):pass
        def reply(self,status,data,mime='application/json'):
            body=data.encode('utf-8') if isinstance(data,str) else json.dumps(data,ensure_ascii=False).encode()
            self.send_response(status);self.send_header('Content-Type',mime+'; charset=utf-8')
            self.send_header('Cache-Control','no-store');self.send_header('Referrer-Policy','no-referrer')
            self.send_header('X-Content-Type-Options','nosniff')
            self.send_header('Content-Security-Policy',"default-src 'none'; script-src 'unsafe-inline' https://telegram.org; style-src 'unsafe-inline'; connect-src 'self'; img-src blob: data:; media-src blob: 'self'; base-uri 'none'; form-action 'none'")
            self.send_header('Content-Length',str(len(body)));self.end_headers()
            self.wfile.write(body)
        def do_GET(self):
            if not alive():return self.reply(410,{})
            if self.path=='/health':return self.reply(200,health,'text/plain')
            if self.path=='/'+nonce+'/':return self.reply(200,CONTROL_PAGE539,'text/html')
            self.reply(404,{})
        def do_POST(self):
            if not alive():return self.reply(410,{})
            if self.path not in tuple('/'+nonce+'/'+x for x in ('state','command','media','rtc','frame')):return self.reply(404,{})
            if not control_auth539(self.headers.get('X-Telegram-Init-Data',''),token,owner):return self.reply(403,{})
            try:
                n=int(self.headers.get('Content-Length','0'))
                if not 0<n<=65536:return self.reply(400,{})
                data=json.loads(self.rfile.read(n))
                if not isinstance(data,dict):return self.reply(400,{})
            except (ValueError,OSError):return self.reply(400,{})
            if self.path.endswith('/state'):
                if data.get('frame_only') is True:
                    self.connection.settimeout(15)
                    return self.reply(200,control_frame548(root,folder,data.get('seq')))
                d=read(folder/'view.json',{})
                return self.reply(200,d if isinstance(d,dict) else {})
            if self.path.endswith('/frame'):
                name=read(folder/'https547.json',{}).get('folder','')
                if not isinstance(name,str) or not re.fullmatch(r'live-[a-zA-Z0-9_-]{1,64}',name):return self.reply(404,{})
                target=root/name/'latest547.jpg'
                if target.parent.is_symlink() or target.is_symlink():return self.reply(404,{})
                try:
                    with open(target,'rb') as f:
                        st=os.fstat(f.fileno());size=st.st_size
                        if not 0<size<=2*1024*1024 or time.time()-st.st_mtime>5:return self.reply(404,{})
                        seq=str(st.st_mtime_ns)
                        if data.get('seq')==seq:
                            self.send_response(204);self.send_header('Cache-Control','no-store');self.end_headers();return
                        self.send_response(200);self.send_header('Content-Type','image/jpeg');self.send_header('Content-Length',str(size));self.send_header('X-Frame-Id',seq);self.send_header('Cache-Control','no-store');self.send_header('X-Content-Type-Options','nosniff');self.end_headers()
                        shutil.copyfileobj(f,self.wfile,65536)
                    return
                except FileNotFoundError:return self.reply(404,{})
                except OSError:return
            if self.path.endswith('/media'):
                kind=data.get('kind')
                if kind not in ('live','image','video'):return self.reply(400,{})
                try:
                    with open(folder/('media-'+kind),'rb') as f:
                        size=os.fstat(f.fileno()).st_size
                        if not 0<size<=45*1024*1024:return self.reply(404,{})
                        self.send_response(200);self.send_header('Content-Type',{'live':'image/jpeg','image':'image/png','video':'video/quicktime'}[kind]);self.send_header('Content-Length',str(size));self.send_header('Cache-Control','no-store');self.send_header('X-Content-Type-Options','nosniff');self.end_headers()
                        shutil.copyfileobj(f,self.wfile,65536)
                    return
                except (OSError,ValueError):return
            if self.path.endswith('/rtc'):
                endpoint=read(folder/'rtc.json',{})
                target=control_local544(endpoint)
                if not target or data.get('type')!='offer' or not isinstance(data.get('sdp'),str) or len(data['sdp'])>60000:return self.reply(400,{})
                base,key=target
                req=urllib.request.Request(base+'/offer',data=json.dumps({'type':'offer','sdp':data['sdp']}).encode(),headers={'Content-Type':'application/json','Authorization':'Bearer '+key,'ngrok-skip-browser-warning':'1'},method='POST')
                try:
                    with OPENER.open(req,timeout=45) as resp:answer=json.loads(resp.read(131072))
                    if answer.get('type')!='answer' or not isinstance(answer.get('sdp'),str):return self.reply(502,{})
                    return self.reply(200,answer)
                except urllib.error.HTTPError as e:return self.reply(502,{'error':'Mac WebRTC HTTP '+str(e.code)})
                except (OSError,ValueError):return self.reply(502,{'error':'Không trao đổi được tín hiệu với Mac'})
            cmd=data.get('command')
            if not isinstance(cmd,str) or (cmd not in CONTROL_COMMANDS539 and cmd!='chat_text'):return self.reply(400,{})
            text=data.get('text','')
            if cmd=='chat_text' and (not isinstance(text,str) or not text.strip() or len(text)>12000):return self.reply(400,{})
            request=folder/'command.json'
            with command_lock:
                if request.exists():return self.reply(409,{})
                write(request,{'command':cmd,'epoch':time.time(),'id':str(time.time_ns()),**({'text':text} if cmd=='chat_text' else {})})
            self.reply(202,{'accepted':True})
    server=ThreadingHTTPServer(('127.0.0.1',0),Handler);server.timeout=.25;server.daemon_threads=True
    thread=threading.Thread(target=server.serve_forever,kwargs={'poll_interval':.25},daemon=True);thread.start()
    try:
        port=server.server_address[1]
        preferred=tunnel_plan492(tunnel_cooldown491(root),ngrok_binary492())
        diagnostics={};unavailable=set()
        # Bounded retries within the original 30-minute session.
        for index,(provider,protocol) in enumerate(preferred*3):
            if not alive():break
            if provider in unavailable:continue
            if provider=='cloudflare' and tunnel_cooldown491(root):
                diagnostics[provider]='Cloudflare đang nghỉ do giới hạn yêu cầu (429).';continue
            base=None
            logpath=folder/('tunnel-'+str(index)+'.log')
            try:
                if provider=='localhost.run':args=lhr_ssh492(folder,port)
                elif provider=='cloudflare':
                    try:cloud=control_cloudflared549()
                    except RuntimeError:
                        diagnostics[provider]='Không tìm thấy Cloudflared đã cài đặt.';unavailable.add(provider);continue
                    args=tunnel_args490(cloud,port,protocol)
                else:args=[ngrok_binary492(),'http','http://127.0.0.1:'+str(port),'--log=stdout','--log-format=json','--inspect=false']
                with open(logpath,'wb') as log:
                    tunnel=subprocess.Popen(args,stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT,env={k:v for k,v in os.environ.items() if not k.startswith(('TUNNEL_','CLOUDFLARED_'))})
                    until=time.monotonic()+50
                    while alive() and tunnel.poll() is None and time.monotonic()<until:
                        contents=tunnel_log490(logpath)
                        if tunnel_rate_limited491(contents):
                            if provider=='cloudflare':tunnel_record_cooldown491(root,contents)
                            break
                        base=tunnel_discover492(provider,contents)
                        if base and tunnel_probe490(base,health):
                            if not alive() or tunnel.poll() is not None:break
                            write(folder/'state.json',{'phase':'ready','url':base+'/'+nonce+'/','provider':provider,'checked':time.time()})
                            misses=0;next_probe=time.monotonic()+8
                            while alive() and tunnel.poll() is None:
                                if time.monotonic()>=next_probe:
                                    ok=tunnel_probe490(base,health)
                                    misses=0 if ok else misses+1
                                    if ok:write(folder/'state.json',{'phase':'ready','url':base+'/'+nonce+'/','provider':provider,'checked':time.time()})
                                    if misses>=2:break
                                    next_probe=time.monotonic()+8
                                stop.wait(.5)
                            if not alive():return
                            write(folder/'state.json',{'phase':'reconnecting'})
                            break
                        stop.wait(1)
                contents=tunnel_log490(logpath)
                if provider=='cloudflare':diagnostics[provider]=tunnel_diagnosis490(contents,tunnel.poll())
                elif provider=='localhost.run':diagnostics[provider]='localhost.run: '+lhr_diagnosis493(contents,base,'chưa xác minh HTTPS',tunnel.poll())
                else:diagnostics[provider]='ngrok: chưa xác minh HTTPS.'
            except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):
                diagnostics[provider]=provider+': không khởi tạo được tunnel hoặc xác minh máy chủ.'
            finally:
                if tunnel is not None:
                    with contextlib.suppress(ProcessLookupError):tunnel.terminate()
                    try:tunnel.wait(timeout=3)
                    except subprocess.TimeoutExpired:tunnel.kill();tunnel.wait()
                    tunnel=None
        if alive():
            if tunnel_cooldown491(root) and 'cloudflare' not in diagnostics:diagnostics['cloudflare']='Cloudflare đang nghỉ do giới hạn yêu cầu (429).'
            write(folder/'state.json',{'phase':'error','reason':' | '.join(diagnostics.values())[:360] or 'Không tìm thấy đường HTTPS khả dụng.'})
    finally:
        server.shutdown();server.server_close()
        if os.getppid()!=parent:shutil.rmtree(folder,ignore_errors=True)

if __name__=='__main__':
    if sys.argv[1:]==['selftest']:
        selftest();legacy_cleanup_selftest520()
    elif len(sys.argv)==3 and sys.argv[1]=='legacy-cleanup520':
        try:
            root=pathlib.Path(sys.argv[2]);legacy_bot_cleanup520(root)
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):
            print('ALLSELF_TELEGRAM_CLEANUP_520 failed; app not replaced',file=sys.stderr);sys.exit(1)
    elif len(sys.argv)==3 and sys.argv[1]=='prefer-bundled520':
        prefer_bundled520(pathlib.Path(sys.argv[2]))
    elif len(sys.argv)==4 and sys.argv[1]=='app-update512':sys.exit(app_update_worker512(pathlib.Path(sys.argv[2]),int(sys.argv[3])))
    elif len(sys.argv)==3 and sys.argv[1]=='stream-setup487':stream_setup_cli487(pathlib.Path(sys.argv[2]))
    elif len(sys.argv)==5 and sys.argv[1]=='stream-auto487':stream_auto487(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))
    elif len(sys.argv)==2 and sys.argv[1]=='rtmp-codec-smoke501':rtmp_codec_smoke501()
    elif len(sys.argv)==5 and sys.argv[1]=='rtmp497':rtmp_worker497(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))
    elif len(sys.argv)==5 and sys.argv[1]=='stream486':stream_main486(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))
    elif len(sys.argv)==4 and sys.argv[1]=='control539':control_worker539(pathlib.Path(sys.argv[2]),int(sys.argv[3]))
    elif len(sys.argv)==4 and sys.argv[1]=='run':
        root=pathlib.Path(sys.argv[2]);session=pathlib.Path(sys.argv[3]);
        if os.environ.get('ALLSELF_MODULE_CHILD508')!='1':sys.exit(module_supervise508(root,session))
        try:Bot(root,session).run()
        except (BotError,OSError,ValueError) as e:
            try:write(session/'state.json',{'status':str(e) if isinstance(e,BotError) else 'Telegram không khởi động được','epoch':time.time()})
            except OSError:pass
            sys.exit(1)
    else:sys.exit(2)
