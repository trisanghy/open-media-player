#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Private, opt-in Telegram transport. All browser mutations stay in AppKit's existing dispatcher."""
import os, sys, json, time, re, hmac, hashlib, urllib.request, urllib.error, pathlib, subprocess, tempfile, threading, uuid, shutil
os.umask(0o077)
TOKEN = re.compile(r'^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$')
class BotError(Exception): pass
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

class Bot:
    def __init__(self,root,session,api=None):
        self.root=root;self.session=session;self.config=read(root/'config.json',{})
        self.token=self.config.get('token','');self.code=self.config.get('code','')
        if not TOKEN.fullmatch(self.token):raise BotError('Token không hợp lệ')
        self.token_id=hashlib.sha256(self.token.encode()).hexdigest()
        saved=read(root/'owner.json',{})
        self.owner=saved.get('owner') if saved.get('token_id')==self.token_id and type(saved.get('owner')) is int else None
        self.call=api or self.api;self.pending=None;self.last_reply=None;self.sample=None;self.stable=0;self.last_notice=None;self.failures=0;self.capture=None;self.stream_proc=None;self.stream_dir=None;self.stream_height=720;self.stream_fps=15;self.stream_last=None;self.stream_provider493="auto";self.rtmp_proc497=None;self.rtmp_dir497=None;self.rtmp_last497=None;self.rtmp_height497=720;self.rtmp_fps497=15;self.live_thread498=None;self.live_cancel498=threading.Event();self.live_interval498=2;self.live_message498=None;self.live_info498="đã tắt";self.live_next498=0;self.stop_request498=None;self.capture_lock498=threading.Lock();self.live_size502=720;self.live_jpeg502=65;self.live_details502=True;self.live_revision502=0;self.live_stats502={};self.menu_confirm502=None
    def api(self,method,params=None):
        request=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/'+method,data=json.dumps(params or {}).encode(),headers={'Content-Type':'application/json'},method='POST')
        try:
            with OPENER.open(request,timeout=18) as r:obj=json.loads(r.read(2000000))
        except urllib.error.HTTPError as e:raise BotError('Telegram HTTP '+str(e.code)) from None
        except (OSError,ValueError):raise BotError('Không kết nối được Telegram') from None
        if not obj.get('ok'):raise BotError('Telegram từ chối yêu cầu')
        return obj.get('result')
    def send(self,s):
        if self.owner is not None:
            for chunk in pieces(s):self.call('sendMessage',{'chat_id':self.owner,'text':chunk,'link_preview_options':{'is_disabled':True}})
    def upload_capture(self,path,seconds):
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
                    with self.capture_lock498:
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
    def stream_control486(self,cmd):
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
        if self.stream_proc and self.stream_proc.poll() is None and old==(self.stream_height,self.stream_fps,self.stream_provider493):
            d=read(self.stream_dir/'stream-state.json',{})
            self.send('Link xem riêng (tự hết hạn):\n'+d['url'] if d.get('url') else ('Đang có phiên xem. Dùng /stoff rồi /st để mở phiên mới.' if d.get('phase') in ('connecting','connected') else 'Đang khởi động Live View.'));return
        if not self.stream_stop486():return
        folder=pathlib.Path(tempfile.mkdtemp(prefix='live-',dir=self.root))
        try:
            self.stream_proc=subprocess.Popen([sys.executable,__file__,'stream-auto487',str(folder),str(self.stream_height),str(self.stream_fps)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,env={**os.environ,'ALLSELF_STREAM_PROVIDER':self.stream_provider493})
            self.stream_dir=folder;self.stream_last=None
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
                self.send('Live View qua '+d.get('provider','tunnel')+' · link riêng tối đa 10 phút. Bấm Xem màn hình:\n'+d['url'])
            elif phase=='retrying':self.send(d.get('message','Đang thử Cloudflare bằng HTTP/2.'))
            elif phase=='connecting':self.send('Đã nhận mã xem. Đang kết nối video WebRTC.')
            elif phase=='connected':self.send('Live View đã kết nối trực tiếp.')
            else:self.send(d.get('message','Live View đã dừng.'))
            self.stream_last=event
        if self.stream_proc.poll() is not None:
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
        cfg=read(self.root/'rtmp.json',{})
        url=rtmp_watch_url507(cfg)
        if not url:
            self.send(message+'\nĐể có nút mở kênh: trên Mac vào Cấu hình RTMP, dán liên kết một bài đăng trong kênh riêng ASO.');return
        markup={'inline_keyboard':[[{'text':'▶ Mở kênh xem LIVE','url':url}],[{'text':'Thông tin','callback_data':'as502:rtmpstatus'},{'text':'Dừng phát','callback_data':'as502:rtmpoff'}]]}
        web=rtmp_web_url509(cfg)
        if web:markup['inline_keyboard'].insert(1,[{'text':'🌐 Xem bằng Telegram Web','url':web}])
        if web:markup['inline_keyboard'].insert(2,[{'text':'Web dự phòng · tìm ASO','url':'https://web.telegram.org/k/'}])
        self.call('sendMessage',{'chat_id':self.owner,'text':message+'\nBấm nút rồi bấm thanh LIVE của kênh. Web: đăng nhập tài khoản có quyền xem ASO.','reply_markup':markup,'link_preview_options':{'is_disabled':True}})
    def rtmp_open508(self):
        active=self.rtmp_proc497 is not None and self.rtmp_proc497.poll() is None
        if not active:
            self.rtmp_control497('start')
            if self.rtmp_proc497 is None or self.rtmp_proc497.poll() is not None:return
        self.rtmp_watch507('RTMP đang chạy hoặc chuẩn bị phát. Mở kênh để xem LIVE.')
    def rtmp_web509(self):
        web=rtmp_web_url509(read(self.root/'rtmp.json',{}))
        if not web:
            self.send('Chưa có link bài đăng riêng hợp lệ. Mở Cấu hình RTMP trên Mac để bổ sung.');return
        if self.rtmp_proc497 is None or self.rtmp_proc497.poll() is not None:
            self.rtmp_control497('start')
            if self.rtmp_proc497 is None or self.rtmp_proc497.poll() is not None:return
        d=read(self.rtmp_dir497/'rtmp-state.json',{}) if self.rtmp_dir497 else {}
        ready=d.get('phase')=='publishing'
        status='RTMP đang gửi dữ liệu.' if ready else 'RTMP đang chuẩn bị phát; bot sẽ gửi link lại khi bắt đầu gửi dữ liệu.'
        self.call('sendMessage',{'chat_id':self.owner,'text':status+'\nMở bằng Safari/Chrome, đăng nhập Telegram Web K với tài khoản đã tham gia ASO, rồi bấm LIVE trong kênh. Nếu link không vào kênh, dùng nút Web dự phòng và tìm ASO trong danh sách chat. Nếu không thấy LIVE, kiểm tra livestream đã được bắt đầu trong kênh Telegram.','reply_markup':{'inline_keyboard':[[{'text':'🌐 Mở kênh trên web','url':web}],[{'text':'Web dự phòng · tìm ASO','url':'https://web.telegram.org/k/'}],[{'text':'Trạng thái','callback_data':'as502:rtmpstatus'},{'text':'Tắt RTMP','callback_data':'as502:rtmpoff'}]]},'link_preview_options':{'is_disabled':True}})
    def rtmp_control497(self,cmd):
        if cmd=='web':self.rtmp_web509();return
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
    def live_control498(self,cmd):
        active=self.live_thread498 is not None and self.live_thread498.is_alive()
        if cmd=='status':
            stats=self.live_stats502
            self.send('Live ảnh: '+self.live_info498+' · '+str(self.live_interval498)+' giây/ảnh · '+str(self.live_size502)+'p tương đương · JPEG '+str(self.live_jpeg502)+'%'+('\nẢnh gửi: '+str(stats.get('count',0))+' · '+str(stats.get('kb',0))+' KB · thời gian cập nhật gần nhất '+str(stats.get('latency',0))+'s' if active else ''));return
        if cmd=='off':
            self.live_cancel498.set()
            self.send('Đã yêu cầu dừng Live ảnh; chờ lượt tải đang chạy kết thúc.' if active else 'Live ảnh đã tắt.');return
        if cmd!='start':self.live_interval498=int(cmd)
        self.live_revision502+=1
        if active:
            self.send('Live ảnh đang dừng; thử lại sau.' if self.live_cancel498.is_set() else 'Đã đổi nhịp Live ảnh: '+str(self.live_interval498)+' giây/ảnh.');return
        self.live_cancel498=threading.Event();self.live_message498=None;self.live_info498='đang mở';self.live_stats502={}
        owner=self.owner;token=self.token;cancel=self.live_cancel498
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
                        digest=hashlib.sha256(data).digest()
                        if digest==last_hash and revision==last_revision:
                            cancel.wait(self.live_interval498);continue
                        caption='All Self · Live View 🔴 LIVE\n'+time.strftime('%H:%M:%S')+' · '+str(interval)+' giây/ảnh'
                        if details:caption+='\n'+str(size)+'p tương đương · JPEG '+str(jpeg)+'% · '+str(round(len(data)/1024))+' KB · ảnh #'+str(self.live_stats502.get('count',0)+1)+' · cập nhật '+str(self.live_stats502.get('latency',0))+'s (lượt trước)' 
                        try:
                            self.live_message498=live_upload498(token,owner,self.live_message498,data,caption,live_keyboard502(interval,size,jpeg,details))
                            self.live_stats502={'count':self.live_stats502.get('count',0)+1,'kb':round(len(data)/1024),'latency':round(time.monotonic()-started,2)}
                            last_hash=digest;last_revision=revision;failures=0;cooldown=0;self.live_info498='đang cập nhật'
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
    def snapshot(self):
        d=read(self.session/'snapshot.json',{})
        if not isinstance(d,dict) or not isinstance(d.get('epoch'),(float,int)) or abs(time.time()-d['epoch'])>15:return {}
        return d
    def request_app_update512(self,u):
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
    def module_command508(self,cmd):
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
    def menu502(self,group='main'):
        markup=menu_keyboard502(group)
        if group=='main' and self.rtmp_proc497 is not None and self.rtmp_proc497.poll() is None:
            url=rtmp_watch_url507(read(self.root/'rtmp.json',{}))
            if url:markup['inline_keyboard'].insert(1,[{'text':'▶ Mở kênh LIVE đang phát','url':url}])
        self.call('sendMessage',{'chat_id':self.owner,'text':MENU_TITLES502[group],'reply_markup':markup,'link_preview_options':{'is_disabled':True}})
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
        return sorted(rows,key=lambda x:int(x[0].name))
    def download517(self,media,folder,photo):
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
    def enqueue517(self,u,text,media=None,photo=False):
        rid=str(u.get('update_id',''))
        if not rid.isdigit() or len(rid)>20:return
        if len(text)>12000:self.send('Tin nhắn vượt 12.000 ký tự.');return
        folder=self.inbox517()/rid
        if folder.exists() or folder.is_symlink():
            self.send('Tin này đã được tiếp nhận trước đó; không gửi trùng.');return
        rows=self.ingress_rows517()
        if sum(d.get('state') in ('queued','claimed') for _,d in rows)>=32:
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
        if request.exists():return
        for p,d in rows:
            if d.get('state')!='queued':continue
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
        # Normalize Telegram commands addressed explicitly to this bot, not free text.
        match=re.fullmatch(r'/([A-Za-z][A-Za-z0-9_]*)(?:@([A-Za-z0-9_]+))?(\s[\s\S]*)?',text)
        if match and not (m.get('photo') or m.get('document')):
            cmd,target,args=match.groups()
            if target and target.lower()!=getattr(self,'bot_username519','').lower():return
            text='/'+cmd.lower()+(args or '')
        if not text and not (m.get('photo') or m.get('document')):return
        if self.owner is None:
            if self.code and text.startswith('/pair ') and hmac.compare_digest(text[6:].strip(),self.code):
                write(self.root/'owner.json',{'owner':uid,'token_id':self.token_id});self.owner=uid;self.code='';self.send('Đã kết nối All Self OMP. /h để xem lệnh.');self.last_reply=None
            return
        if uid!=self.owner:return
        if m.get('photo') or m.get('document'):
            if not self.ingress_available517():self.send('Cần cập nhật All Self 5.17 bằng /updateaso để nhận ảnh và tệp.');return
            photos=m.get('photo')
            photo=isinstance(photos,list) and bool(photos)
            media=photos[-1] if photo else m.get('document')
            if isinstance(media,dict):self.enqueue517(u,text,media,photo)
            return
        if text=='/menu':self.menu502();return
        if text=='/updateaso':
            self.request_app_update512(u);return
        if self.snapshot().get('updating_aso') and text not in ('/status','/version','/h','/help'):
            self.send('All Self đang chuẩn bị cập nhật; chưa thực hiện lệnh này.');return
        if text in ('/version','/update','/reload','/rollback'):self.module_command508(text[1:]);return
        if text in ('/start','/help','/h'):
            self.send(
                'All Self\n'
                '/h – hướng dẫn\n'
                '/updateaso – dừng an toàn, cập nhật toàn bộ All Self từ GitHub và mở lại app\n'
                '/status – vòng test mới nhất\n'
                '/s – chụp màn hình Mac\n'
                '/r 15 – quay màn hình 15 giây (1–60)\n'
                '/chat – nội dung chat hiện trong All Self\n'
                '/stop – dừng vòng tối ưu, không tự chạy lại\n'
                '/run – bắt đầu tối ưu khi đang dừng\n'
                '/rs – dừng và bắt đầu lại vòng test\n'
                '/lc10 – đổi số lượt trước khi mở chat mới (1–100)\n'
                'Gửi văn bản, ảnh hoặc tài liệu (20 MB/tệp) để chat ChatGPT.\n'
                '/log – xem nhật ký trên Telegram\n'
                '/sendlog – gửi nhật ký vòng hiện tại vào ChatGPT.\n'
                '/st hoặc /stream – xem màn hình trực tiếp\n'
                '/st480 · /st720 · /st1080 – chất lượng\n'
                '/stfps15 · /stfps30 – tốc độ\n'
                '/ststatus – trạng thái · /stoff – tắt\n'
                '/st – tự động, ưu tiên localhost.run · /stlhr – bỏ qua Cloudflare · /stcf – ưu tiên Cloudflare nếu không bị giới hạn. Tiền tố /stream cũng dùng cho các lệnh trên. Link riêng hết hạn sau 10 phút.\n'
                '/rtmp – phát màn hình vào kênh Telegram đã cấu hình trên Mac\n'
                '/rtmp480 · /rtmp720 · /rtmp1080 · /rtmpfps15 · /rtmpfps30 · /rtmpstatus · /rtmpoff · /rtmpdiag · /rtmpview (mở kênh) · /rtmpweb (xem bằng Telegram Web) · /rtmptest (bảng màu 60 giây) · /rtmpsw (CPU mặc định) · /rtmphw (GPU, tự chuyển CPU nếu lỗi)\n'
                '/live – ảnh màn hình cập nhật trong một tin nhắn Telegram (2 giây)\n'
                '/live1 · /live2 · /live5 · /livestatus · /liveoff'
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
        if live is not None:self.live_control498(live);return
        rtmp=rtmp_command497(text)
        if rtmp is not None:self.rtmp_control497(rtmp);return
        stream=stream_command486(text)
        if stream is not None:self.stream_control486(stream);return
        d=self.snapshot()
        if text=='/status':
            queue=self.ingress_rows517() if self.ingress_available517() else []
            counts={state:sum(x.get('state')==state for _,x in queue) for state in ('queued','claimed','unknown')}
            extra='\nTelegram: '+str(counts['queued'])+' chờ · '+str(counts['claimed'])+' đang xử lý/chờ Mac · '+str(counts['unknown'])+' chưa xác minh (giữ bản lưu)' if self.ingress_available517() else ''
            self.send((d.get('status','Mac chưa cập nhật')+'\n'+d.get('progress','')+'\n'+d.get('chat_status','')+('\nGiới hạn lượt: '+str(d['chat_limit']) if 'chat_limit' in d else '')+extra+'\nModule Telegram: '+MODULE_VERSION508).strip());return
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
        elif text.startswith('/'):self.send('Lệnh '+text.split()[0][:80]+' chưa được hỗ trợ trên module '+MODULE_VERSION508+'. Dùng /menu hoặc /h; để gửi nguyên văn, dùng /send '+text.split()[0][:80]);return
        if command=='text' and self.ingress_available517():
            if text:self.enqueue517(u,text)
            return
        if not d or self.pending or (command=='text' and (not d.get('free') or d.get('busy'))):self.send('All Self đang bận hoặc chưa sẵn sàng. Yêu cầu chưa gửi; dùng /status và thử lại.');return
        if not text or len(text)>12000:self.send('Tin nhắn trống hoặc quá dài (tối đa 12.000 ký tự).');return
        if (self.session/'request.json').exists():self.send('Đang có yêu cầu chờ xử lý.');return
        req=str(u.get('update_id',''))
        if not req.isdigit():return
        write(self.session/'request.json',{'id':req,'text':text,'command':command,'epoch':time.time()});self.pending=(req,time.monotonic());self.send('Đã chuyển yêu cầu tới Mac, đang xác minh gửi…')
    def tick(self):
        self.stream_tick486()
        self.rtmp_tick497()
        self.stop_tick498()
        self.app_update_result512()
        if self.pending:
            req,started=self.pending;p=self.session/'result.json';d=read(p,{})
            if d.get('id')==req:
                message=d.get('message','Đã xử lý yêu cầu.')
                self.finish517(req,message)
                p.unlink(missing_ok=True);self.pending=None;self.send(message)
            else:
                queued=self.ingress_available517() and any(x.get('id')==req and x.get('state')=='claimed' for _,x in self.ingress_rows517())
                waiting=queued and read(self.session/'request.json',{}).get('id')==req
                if waiting:
                    # Queue wait is not delivery time: the benchmark may still be running.
                    self.pending=(req,time.monotonic())
                budget=220 if queued and self.snapshot().get('telegram_bounded_delivery519')==1 else (650 if queued else 150)
                if not waiting and time.monotonic()-started>budget:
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
            if notice[0] in ('95%','100%') or not notice[1]:self.send('OMP · '+d.get('status','')+' · '+notice[0])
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
    def run(self):
        # Keep pending updates on restart; only acknowledge handled updates.
        me=self.call('getMe');name=me.get('username','');self.bot_username519=name
        offset=0
        self.state('Bot @'+name+' · '+('đã ghép đôi' if self.owner else 'chờ /pair'))
        while True:
            try:
                updates=self.call('getUpdates',{'offset':offset,'timeout':3,'allowed_updates':['message','callback_query']}) or []
                for u in updates:
                    # Stale control commands must not unexpectedly restart or update the Mac.
                    m=u.get('message',{});stamp=m.get('date',0)
                    # A callback's message date is the menu creation time, not the click time.
                    body=m.get('text','')
                    stale=isinstance(stamp,(int,float)) and stamp>0 and time.time()-stamp>300
                    if stale and isinstance(body,str) and body.startswith('/') and not body.lower().startswith('/send '):
                        offset=max(offset,u['update_id']+1);continue
                    try:self.handle(u)
                    except SystemExit:
                        # Confirm this explicit reload/update before replacing the process.
                        self.call('getUpdates',{'offset':u['update_id']+1,'timeout':0,'limit':1,'allowed_updates':['message','callback_query']})
                        raise
                    offset=max(offset,u['update_id']+1)
                self.tick();self.state('Bot @'+name+' · '+('đã ghép đôi' if self.owner else 'chờ /pair'));time.sleep(.7)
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
        b.pending=('2',time.monotonic()-700);b.tick();assert b.pending[0]=='2' and time.monotonic()-b.pending[1]<5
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

def selftest():
    ingress517_selftest()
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
        assert len(menu_keyboard502('rtmpmenu')['inline_keyboard'])==7
        assert 'rtmpweb' in MENU_ACTIONS502 and rtmp_command497('/rtmpweb')=='web'
        assert rtmp_command497('/rtmpopen')=='open'
        assert [x['callback_data'] for x in menu_keyboard502('main')['inline_keyboard'][0]]==['as502:rtmpopen','as502:rtmpoff']
        assert 'update' in MENU_ACTIONS502 and 'rollback' in MENU_ACTIONS502 and 'updateaso' in MENU_ACTIONS502
        saved=b.pending;b.pending=None
        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'app_update_abi':1}):
            req=session/'request.json';req.unlink(missing_ok=True)
            b.handle(msg(7,'/updateaso'));b.handle(msg(8,'/updateaso','group'));assert not req.exists()
            b.handle(msg(8,'/updateaso',n=992));assert read(req,{})['command']=='updateaso'
            req.unlink();b.pending=saved
        assert 'run' in MENU_ACTIONS502 and 'updateaso' in MENU_ACTIONS502
        assert any(x['callback_data']=='as502:updateaso' for row in menu_keyboard502('main')['inline_keyboard'] for x in row)
        saved=b.pending;b.pending=None;b.bot_username519='MyTestBot'
        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'telegram_run_abi':1,'free':True,'busy':False}):
            req=session/'request.json';req.unlink(missing_ok=True)
            b.handle(msg(7,'/run',n=993));b.handle(msg(8,'/run','group',n=994));assert not req.exists()
            b.handle(msg(8,'/RUN@mytestbot',n=995));assert read(req,{})['command']=='run'
            b.handle(msg(8,'/run',n=996));assert read(req,{})['id']=='995'
            req.unlink();b.pending=None
            b.handle(msg(8,'/run@otherbot',n=997));assert not req.exists()
        with __import__('unittest.mock',fromlist=['patch']).patch.object(b,'snapshot',return_value={'free':True}):
            b.handle(msg(8,'/run',n=998));assert not req.exists()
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
        b.handle(cb(8,'as502:photo'));assert [x[0] for x in cb_events]==['answerCallbackQuery','sendMessage']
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
        assert rtmp_web_url509({'watch':'https://t.me/c/123456789/1','key':'secret'})=='https://web.telegram.org/k/#-123456789'
        assert rtmp_web_url509({'watch':'https://t.me/c/9007199254740992/1'}) is None
        assert rtmp_web_url509({'watch':'https://t.me/+secret'}) is None
        # Web action starts an inactive publisher, never restarts an active one,
        # and never advertises a live link after a failed start.
        class WebProc510:
            def poll(self):return None
        web_events=[]
        wb=Bot(root,session,lambda m,p=None:web_events.append((m,p)))
        wb.owner=8
        write(root/'rtmp.json',{'watch':'https://t.me/c/123456789/1'})
        starts=[]
        def web_start510(cmd):
            starts.append(cmd)
            wb.rtmp_proc497=WebProc510()
        wb.rtmp_control497=web_start510
        wb.rtmp_web509()
        assert starts==['start']
        rows=web_events[-1][1]['reply_markup']['inline_keyboard']
        assert rows[0][0]['url']=='https://web.telegram.org/k/#-123456789'
        assert rows[1][0]['url']=='https://web.telegram.org/k/'
        wb.rtmp_web509()
        assert starts==['start']
        wb.rtmp_proc497=None
        wb.rtmp_control497=lambda cmd:starts.append(cmd)
        before=len(web_events)
        wb.rtmp_web509()
        assert starts==['start','start'] and len(web_events)==before
        wb.rtmp_control497=web_start510
        write(root/'rtmp.json',{})
        wb.rtmp_web509()
        assert starts==['start','start']
        (root/'rtmp.json').unlink()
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
    m=re.fullmatch(r'/rtmp(off|status|480|720|1080|fps15|fps30|test|hw|sw|diag|view|open|web)?',text)
    return (m[1] or 'start') if m else None
def rtmp_watch_url507(cfg):
    # Existing members only: no public channel or invitation URLs.
    if not isinstance(cfg,dict):return None
    url=cfg.get('watch','')
    if not isinstance(url,str):return None
    url=url.strip()
    return url if re.fullmatch(r'https://t\.me/c/[1-9][0-9]{0,19}/[1-9][0-9]{0,19}',url) else None
def rtmp_web_url509(cfg):
    # Telegram Web K uses negative raw channel IDs (not Bot API -100-prefixed IDs).
    # The browser authenticates with Telegram directly. No session, key or invite
    # token is exported by All Self. The channel's own LIVE button joins the call.
    url=rtmp_watch_url507(cfg)
    if not url:return None
    channel=url.split('/')[4]
    if int(channel)>9007199254740991:return None
    return 'https://web.telegram.org/k/#-'+channel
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

def live_command498(text):
    m=re.fullmatch(r'/live(1|2|5|off|status)?',text)
    return (m[1] or 'start') if m else None
class LiveRetry498(Exception):
    def __init__(self,seconds):self.seconds=max(1,min(600,int(seconds)))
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
    'main':[[('▶ Bật / xem Live','rtmpopen'),('⏹ Tắt Live','rtmpoff')],[('🌐 Xem trên web','rtmpweb')],[('Trạng thái','status'),('Chụp / quay','capture')],[('Live ảnh','photo'),('RTMP','rtmpmenu'),('WebRTC','streammenu')],[('Vòng tối ưu','runner'),('Chat / log','logs')],[('Module Telegram','modulemenu'),('Hướng dẫn','h')],[('Bắt đầu ASO','run'),('Cập nhật ASO','updateaso')]],
    'capture':[[('Chụp ảnh','s')],[('Quay 5s','r5'),('15s','r15'),('30s','r30'),('60s','r60')]],
    'photo':[[('Bật Live','live'),('Thông tin','livestatus'),('Tắt','liveoff')],[('1 giây','live1'),('2 giây','live2'),('5 giây','live5')],[('480p','live480'),('720p','live720'),('1080p','live1080')],[('JPEG 45%','liveq45'),('65%','liveq65'),('85%','liveq85')],[('Bật/tắt info','liveinfo')]],
    'rtmpmenu':[[('Bật RTMP','rtmp'),('Trạng thái','rtmpstatus'),('Tắt','rtmpoff')],[('480p','rtmp480'),('720p','rtmp720'),('1080p','rtmp1080')],[('15 FPS','rtmpfps15'),('30 FPS','rtmpfps30')],[('CPU','rtmpsw'),('Phần cứng','rtmphw'),('Test màu','rtmptest')],[('Chẩn đoán lỗi','rtmpdiag'),('Mở kênh LIVE','rtmpview')],[('🌐 Xem trên web','rtmpweb')]],
    'streammenu':[[('Bật WebRTC','st'),('Trạng thái','ststatus'),('Tắt','stoff')],[('480p','st480'),('720p','st720'),('1080p','st1080')],[('15 FPS','stfps15'),('30 FPS','stfps30')],[('localhost.run','stlhr'),('Cloudflare','stcf')]],
    'runner':[[('Bắt đầu','run'),('Trạng thái','status')],[('Giới hạn 10','lc10'),('20','lc20'),('30','lc30'),('50','lc50')],[('Dừng vòng','stop'),('Khởi động lại','rs')]],
    'logs':[[('Xem ChatGPT','chat'),('Xem log','log')],[('Gửi log vào ChatGPT','sendlog')]],
    'modulemenu':[[('Phiên bản','version'),('Cập nhật','update')],[('Nạp lại','reload'),('Quay lui','rollback')],[('Cập nhật toàn bộ All Self','updateaso')]]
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

MODULE_VERSION508="1.0.9"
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
if __name__=='__main__':
    if sys.argv[1:]==['selftest']:selftest()
    elif len(sys.argv)==3 and sys.argv[1]=='stream-setup487':stream_setup_cli487(pathlib.Path(sys.argv[2]))
    elif len(sys.argv)==5 and sys.argv[1]=='stream-auto487':stream_auto487(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))
    elif len(sys.argv)==2 and sys.argv[1]=='rtmp-codec-smoke501':rtmp_codec_smoke501()
    elif len(sys.argv)==5 and sys.argv[1]=='rtmp497':rtmp_worker497(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))
    elif len(sys.argv)==5 and sys.argv[1]=='stream486':stream_main486(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))
    elif len(sys.argv)==4 and sys.argv[1]=='run':
        root=pathlib.Path(sys.argv[2]);session=pathlib.Path(sys.argv[3]);
        if os.environ.get('ALLSELF_MODULE_CHILD508')!='1':sys.exit(module_supervise508(root,session))
        try:Bot(root,session).run()
        except (BotError,OSError,ValueError) as e:
            try:write(session/'state.json',{'status':str(e) if isinstance(e,BotError) else 'Telegram không khởi động được','epoch':time.time()})
            except OSError:pass
            sys.exit(1)
    else:sys.exit(2)
