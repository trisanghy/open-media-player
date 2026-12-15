#!/usr/bin/env python3
"""Standalone Telegram RTMPS engine, extracted from All Self 5.07."""
import os,sys,json,time,re,pathlib,subprocess,threading,asyncio,contextlib,tempfile,shutil,signal,ssl
from urllib.parse import urlsplit
os.umask(0o077)
QUALITY486={480:'900k',720:'1800k',1080:'3500k'}
SCREEN486=re.compile(r'\[(\d+)\]\s+Capture screen 0\s*$',re.M)
def read(p,default=None):
    try:
        if p.is_symlink() or p.stat().st_size>300000:return default
        return json.loads(p.read_text())
    except (OSError,ValueError):return default
def write(p,d):
    fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.state-')
    try:
        with os.fdopen(fd,'w') as f:json.dump(d,f,ensure_ascii=False)
        os.replace(tmp,p)
    finally:
        with contextlib.suppress(FileNotFoundError):os.unlink(tmp)
def binary486(name):
    p=pathlib.Path(os.environ['RTMP_FFMPEG'])
    if not p.is_file() or not os.access(p,os.X_OK):raise RuntimeError('Thiếu FFmpeg tích hợp.')
    return str(p)
def rtmp_ffmpeg497(root,folder,stopping):
    return binary486('ffmpeg')
def tunnel_log490(path):
    try:
        with open(path,'rb') as f:
            f.seek(max(0,os.fstat(f.fileno()).st_size-65536))
            return f.read(65536).decode(errors='replace')
    except OSError:return ''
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
def rtmp_minutes530(value):
    try:n=int(value)
    except (ValueError,TypeError):return 10
    return n if 0<=n<=1440 else 10

def rtmp_duration530(test,value):
    return 60 if test else (60*rtmp_minutes530(value) if rtmp_minutes530(value) else float('inf'))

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
        self.host=host;self.port=port;self.ctx=ctx or ssl.create_default_context(cafile=__import__('certifi').where())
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
def rtmp_probe_interruptible(args,timeout,stopping):
    p=subprocess.Popen(args,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    end=time.monotonic()+timeout
    try:
        while True:
            if stopping():return None
            remaining=end-time.monotonic()
            if remaining<=0:raise subprocess.TimeoutExpired(args,timeout)
            try:
                data,_=p.communicate(timeout=min(.25,remaining))
                return data
            except subprocess.TimeoutExpired:pass
    finally:rtmp_end_child499(p)
def rtmp_worker497(folder,height,fps):
    parent=os.getppid();stopped=False;capture=None;relay=None;use_relay=True;tried_native=False
    def stop(sig,frame):
        nonlocal stopped
        stopped=True
    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)
    def stopping():return stopped or (folder/'stop.request').exists() or os.getppid()!=parent
    reason='RTMP đã dừng.'
    limit=os.environ.get('ASO2_RTMP_REMAINING_SECONDS','')
    remaining_deadline=time.monotonic()+int(limit) if re.fullmatch(r'[0-9]{1,5}',limit) and 1<=int(limit)<=86400 else None
    try:
        destination=rtmp_destination497(read(folder.parent/'rtmp.json',{}))
        ff=rtmp_ffmpeg497(folder.parent,folder,stopping)
        if stopping():
            rtmp_state497(folder,'ended',reason);return
        test=os.environ.get('ALLSELF_RTMP_TEST500')=='1'
        encoder='h264_videotoolbox' if os.environ.get('ALLSELF_RTMP_ENCODER501')=='h264_videotoolbox' else 'libx264'
        available=rtmp_probe_interruptible([ff,'-hide_banner','-encoders'],15,stopping)
        if available is None:rtmp_state497(folder,'ended',reason);return
        available=available.decode(errors='replace')
        if 'libx264' not in available:raise RuntimeError('FFmpeg thiếu bộ mã hóa libx264; không thể mở chế độ tương thích.')
        if stopping():
            rtmp_state497(folder,'ended',reason);return
        index='0'
        if not test:
            result=rtmp_probe_interruptible([ff,'-hide_banner','-f','avfoundation','-list_devices','true','-i',''],8,stopping)
            if result is None:rtmp_state497(folder,'ended',reason);return
            found=SCREEN486.search(result.decode(errors='replace'))
            if not found:raise RuntimeError('Không tìm thấy màn hình Mac. Kiểm tra quyền Screen Recording.')
            index=found[1]
        if stopping():
            rtmp_state497(folder,'ended',reason);return
        minutes=rtmp_minutes530(os.environ.get('ALLSELF_RTMP_MINUTES530','0'))
        deadline=time.monotonic()+rtmp_duration530(test,minutes)
        if remaining_deadline is not None:deadline=min(deadline,remaining_deadline)
        write(folder/'rtmp-clock536.json',{'deadline':deadline if test or minutes or remaining_deadline is not None else None,'minutes':minutes})
        timeout_message='Đã hết thời lượng RTMP còn lại.' if remaining_deadline is not None else ('Đã kết thúc 60 giây bảng màu.' if test else 'RTMP tự dừng sau '+str(minutes)+' phút.')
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
                    if stopping():break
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
        if stopping():rtmp_state497(folder,'ended',reason)
        else:rtmp_state497(folder,'error',str(e) if type(e) is RuntimeError else 'Không mở được RTMP; kiểm tra cấu hình trên Mac.')
    finally:
        rtmp_end_child499(capture)
        if relay and not relay.closed.is_set():relay.close()
        if os.getppid()!=parent:shutil.rmtree(folder,ignore_errors=True)

if __name__=='__main__':
    if sys.argv[1:]==['gemini-models']:
        from gemini_session import cli
        cli('models');sys.exit(0)
    if len(sys.argv)==4 and sys.argv[1]=='chatgpt-session':
        from chatgpt_session import cli
        cli(pathlib.Path(sys.argv[2]),sys.argv[3]);sys.exit(0)
    if len(sys.argv)==4 and sys.argv[1]=='telegram':
        from telegram_transport import run
        run(pathlib.Path(sys.argv[2]),pathlib.Path(sys.argv[3]));sys.exit(0)
    if sys.argv[1:]==['telegram-selftest']:
        from telegram_transport import selftest
        selftest();sys.exit(0)
    if sys.argv[1:]==['selftest']:
        assert rtmp_watch_url507({'watch':'https://t.me/c/123/1'})
        assert not rtmp_watch_url507({'watch':'https://t.me/+secret'})
        assert rtmp_duration530(False,0)==float('inf') and rtmp_duration530(False,5)==300 and rtmp_duration530(True,0)==60
        rtmp_codec_smoke501()
        # Regression: terminate a child that ignores SIGTERM and reap it.
        p=subprocess.Popen(['/bin/sh','-c','trap "" TERM; exec /bin/sleep 60'])
        try:
            time.sleep(.2);rtmp_end_child499(p);assert p.poll() is not None
        finally:rtmp_end_child499(p)
        assert rtmp_probe_interruptible(['/bin/sleep','60'],5,lambda:True) is None
        print('ASO2_STOP_CHILD_PASS',flush=True)
    elif len(sys.argv)==5 and sys.argv[1]=='run':
        rtmp_worker497(pathlib.Path(sys.argv[2]),int(sys.argv[3]),int(sys.argv[4]))
    else:sys.exit(2)
