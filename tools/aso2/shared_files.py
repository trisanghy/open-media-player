"""ASO2 file sharing: local folder opt-in, paired owner, no traversal or overwrite."""
import contextlib, json, os, pathlib, re, secrets, stat, tempfile, threading, time, urllib.request
from collections import deque
MAX=20*1024*1024
PAGE_SIZE=100
MESSAGE_SIZE=50
# Leave room for navigation and batch actions below the 100 entry buttons.
FAVORITES=('Downloads','Desktop','Documents','Pictures','Movies','Music')
DIR=os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW
def parts(path):
    if path in ('','.'):return []
    if not isinstance(path,str) or len(path)>1000 or any(ord(c)<32 or ord(c)==127 for c in path):
        raise ValueError('path')
    p=path.split('/')
    if any(not x or x.startswith('.') or x in ('..','.') or '\\' in x or len(os.fsencode(x))>255 for x in p):raise ValueError('path')
    return p
def document_message(u,owner,name):
    m=u.get('message',{})
    if not isinstance(m,dict) or type(owner) is not int:return None
    sender=m.get('from',{});chat=m.get('chat',{})
    if sender.get('id')!=owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=owner:return None
    if not isinstance(m.get('date'),(int,float)) or abs(time.time()-m['date'])>120:return None
    caption=m.get('caption','')
    if not isinstance(caption,str):return None
    match=re.fullmatch(r'/put(?:@([A-Za-z0-9_]+))?(?:\s+(.+))?',caption.strip())
    if match and match[1] and match[1].lower()!=name.lower():return None
    # Telegram sends compressed photos as PhotoSize arrays, not as documents.
    # Preserve the original filename when available, otherwise assign a unique name.
    kind='document';doc=m.get(kind)
    if not isinstance(doc,dict):
        photos=m.get('photo')
        if isinstance(photos,list) and photos:
            valid=[p for p in photos if isinstance(p,dict) and isinstance(p.get('file_id'),str)]
            if not valid:return None
            def area(p):
                w,h=p.get('width',0),p.get('height',0)
                return w*h if type(w) is int and type(h) is int else 0
            doc=max(valid,key=area);kind='photo'
        else:
            for k in ('video','animation','audio','voice','video_note'):
                if isinstance(m.get(k),dict):
                    kind=k;doc=m[k];break
    if not isinstance(doc,dict):return None
    doc=dict(doc)
    if not doc.get('file_name'):
        ext={'photo':'.jpg','video':'.mp4','animation':'.mp4','audio':'.mp3','voice':'.ogg','video_note':'.mp4'}.get(kind,'.bin')
        mime=doc.get('mime_type')
        ext={'audio/mpeg':'.mp3','audio/mp4':'.m4a','audio/ogg':'.ogg','audio/wav':'.wav','audio/flac':'.flac','image/gif':'.gif','video/quicktime':'.mov','video/webm':'.webm'}.get(mime,ext) if isinstance(mime,str) else ext
        mid=m.get('message_id',0)
        if type(mid) is not int:mid=0
        doc['file_name']='Telegram_'+kind+'_'+time.strftime('%Y%m%d_%H%M%S',time.localtime(m['date']))+'_'+str(mid)+ext
    return doc,''

class SharedFiles:
    def __init__(self,root,folder,token,api,opener,read,write,alive,home=None):
        self.root=root;self.folder=folder;self.token=token;self.api=api;self.opener=opener;self.read=read;self.write=write;self.alive=alive
        self.home=pathlib.Path(home or pathlib.Path.home()).resolve();self.actions={};self.thread=None;self.queue=deque();self.selected_files=set();self.selection_root=None;self.batch_lock=threading.Lock();self.last_enqueue=0;self.cancel_generation=0;self.views={}
    def incoming(self,uid):
        settings=self.read(self.root/'settings.json');cfg=self.read(self.root/'file-share.json')
        if not self.alive() or (self.folder/'update-pending').exists() or settings.get('remote') is not True or settings.get('owner')!=uid or settings.get('token')!=self.token or cfg.get('receive_downloads') is not True:raise ValueError('consent')
        return ('Downloads',)
    @contextlib.contextmanager
    def receive_directory(self,uid):
        self.incoming(uid)
        homefd=os.open(self.home,DIR)
        try:
            fd=os.open('Downloads',DIR,dir_fd=homefd)
            try:yield fd,('Downloads',)
            finally:os.close(fd)
        finally:os.close(homefd)
    def favorites(self,uid):
        settings=self.read(self.root/'settings.json');cfg=self.read(self.root/'file-share.json')
        if not self.alive() or (self.folder/'update-pending').exists() or settings.get('remote') is not True or settings.get('owner')!=uid or settings.get('token')!=self.token:raise ValueError('consent')
        if cfg.get('enabled') is not True:return ()
        # Already enabled file sharing now includes the six standard folders.
        # Explicitly disabled sharing remains disabled.
        return FAVORITES
    def selected(self,uid,selection=None):
        roots=self.favorites(uid)
        if selection is None:
            if not roots:raise ValueError('consent')
            return (roots[0],)
        if not isinstance(selection,tuple) or len(selection)!=1 or selection[0] not in roots:raise ValueError('consent')
        return selection
    def home_menu(self,uid,mid=None):
        roots=self.favorites(uid)
        rows=[]
        for name in FAVORITES:
            rows.append([self.button(name if name in roots else name+' · chưa cấp quyền','list' if name in roots else 'locked','',(name,))])
        rows.append([{'text':'Applications · Ứng dụng Mac','callback_data':'a2:main:apps'}])
        rows.append([self.button('Nhận file vào Downloads','receive','',()),{'text':'Menu chính','callback_data':'a2:main:main'}])
        text='Quản lý file · Thư mục cơ bản\nChọn thư mục để xem. Khi bật chia sẻ trên Mac, cả sáu thư mục cơ bản đều khả dụng.'
        params={'chat_id':uid,'text':text,'reply_markup':{'inline_keyboard':rows}}
        if mid is not None:
            try:self.api('editMessageText',dict(params,message_id=mid));return
            except Exception:pass
        self.reply(uid,text,reply_markup=params['reply_markup'])
    @contextlib.contextmanager
    def directory(self,uid,rel,selection=None):
        root=self.selected(uid,selection)
        fd=os.open(self.home,DIR)
        try:
            for name in list(root)+parts(rel):
                nxt=os.open(name,DIR,dir_fd=fd);os.close(fd);fd=nxt
            yield fd,root
        finally:os.close(fd)
    def reply(self,uid,text,**kw):
        d=self.read(self.root/'settings.json')
        if self.alive() and d.get('owner')==uid and d.get('token')==self.token:self.api('sendMessage',dict(chat_id=uid,text=text,**kw))
    def button(self,label,op,path,selection,page=0):
        now=time.monotonic()
        self.actions={k:v for k,v in self.actions.items() if v[0]>now}
        if len(self.actions)>=4096:self.actions.pop(next(iter(self.actions)))
        key=secrets.token_hex(12);self.actions[key]=(now+900,op,path,selection,page)
        return {'text':label[:60],'callback_data':'f2:'+key}
    def render_listing(self,uid,payloads,mid=None):
        # A logical page can occupy two messages; refresh both after a selection.
        now=time.monotonic()
        self.views={k:v for k,v in self.views.items() if v[0]>now}
        view=self.views.get((uid,mid))
        old=list(view[1]) if view else ([mid] if type(mid) is int else [])
        ids=[]
        for i,params in enumerate(payloads):
            if not self.alive() or self.read(self.root/'settings.json').get('owner')!=uid:return
            if i<len(old):
                try:
                    self.api('editMessageText',dict(params,message_id=old[i]))
                    ids.append(old[i]);continue
                except Exception:pass
            result=self.api('sendMessage',params)
            if isinstance(result,dict) and type(result.get('message_id')) is int:ids.append(result['message_id'])
        for stale in old:
            self.views.pop((uid,stale),None)
            if stale not in ids:
                with contextlib.suppress(Exception):
                    self.api('editMessageReplyMarkup',{'chat_id':uid,'message_id':stale,'reply_markup':{'inline_keyboard':[]}})
        if len(self.views)>512:self.views.clear()
        for message_id in ids:self.views[(uid,message_id)]=(now+900,tuple(ids))
    def listing(self,uid,rel='',page=0,selection=None,mid=None):
        with self.directory(uid,rel,selection) as (fd,chosen):
            if self.selection_root!=chosen:self.selected_files.clear();self.selection_root=chosen
            entries=[]
            for name in os.listdir(fd):
                try:
                    if len(parts(name))!=1:continue
                    st=os.stat(name,dir_fd=fd,follow_symlinks=False)
                    if stat.S_ISDIR(st.st_mode):entries.append((0,name))
                    elif stat.S_ISREG(st.st_mode) and st.st_nlink==1:entries.append((1,name))
                except (OSError,ValueError):continue
                if len(entries)>5000:break
            entries.sort(key=lambda x:(x[0],x[1].casefold()))
            total=max(1,(len(entries)+PAGE_SIZE-1)//PAGE_SIZE)
            page=max(0,min(page,total-1))
            rows=[]
            rows.append([self.button('← Thư mục cơ bản','home','',())])
            if rel:rows.append([self.button('↑ Thư mục trên','list','/'.join(parts(rel)[:-1]),chosen)])
            entry_buttons=[]
            for kind,name in entries[page*PAGE_SIZE:(page+1)*PAGE_SIZE]:
                path='/'.join(parts(rel)+[name])
                if kind==0:entry_buttons.append(self.button('Thư mục: '+name,'list',path,chosen))
                else:entry_buttons.append(self.button(('✓ ' if path in self.selected_files else '☐ ')+name,'toggle',path,chosen,page))
            nav=[]
            if page:nav.append(self.button('← Trang trước','list',rel,chosen,page-1))
            if page+1<total:nav.append(self.button('Trang sau →','list',rel,chosen,page+1))
            controls=[]
            if nav:controls.append(nav)
            controls.append([self.button('Tải đã chọn ('+str(len(self.selected_files))+')','batch',rel,chosen,page),self.button('Bỏ chọn','clear',rel,chosen,page)])
            controls.append([self.button('Làm mới','list',rel,chosen,page),self.button('Nhận file','receive',rel,chosen,page)])
            controls.append([self.button('Tạo thư mục mới','mkdir',rel,chosen,page),self.button('Dừng chuyển file','cancel',rel,chosen,page)])
            text=chosen[0]+'/'+rel+'\nTrang '+str(page+1)+'/'+str(total)+' · '+str(len(entries))+' mục · 100 mục/trang.\nTối đa 20 MB/file. Chạm để chọn nhiều file, rồi bấm Tải đã chọn.'
            chunks=[entry_buttons[i:i+MESSAGE_SIZE] for i in range(0,len(entry_buttons),MESSAGE_SIZE)] or [[]]
            payloads=[]
            for i,chunk in enumerate(chunks):
                keyboard=(rows if i==0 else [])+[chunk[j:j+2] for j in range(0,len(chunk),2)]
                if i==len(chunks)-1:keyboard+=controls
                label=text+('\nPhần '+str(i+1)+'/'+str(len(chunks)) if len(chunks)>1 else '')
                payloads.append({'chat_id':uid,'text':label,'reply_markup':{'inline_keyboard':keyboard}})
            self.render_listing(uid,payloads,mid)
    def receiving_help(self,uid):
        try:
            self.incoming(uid)
            self.reply(uid,'Gửi ảnh, video, âm thanh hoặc tài liệu trực tiếp vào chat này. ASO2 tự tải theo lô vào Downloads, không cần chú thích. Tối đa 20 MB/file.')
        except ValueError:self.reply(uid,'Bật Nhận file vào Downloads trên Mac một lần.')
    def background(self,uid,op,rel,selection,doc=None):
        return self.enqueue(uid,[(op,rel,selection,doc)])
    def enqueue(self,uid,items):
        with self.batch_lock:
            if len(self.queue)+len(items)>100:
                self.reply(uid,'Hàng đợi đầy (100 file). Thử lại sau.');return False
            for op,rel,selection,doc in items:
                if op=='get':self.selected(uid,selection)
                else:self.incoming(uid)
                self.queue.append((uid,op,rel,selection,doc,self.cancel_generation))
            self.last_enqueue=time.monotonic()
            self.write(self.folder/'file-state.json',{'active':True})
            if self.thread and self.thread.is_alive():return True
            self.thread=threading.Thread(target=self.work_queue,daemon=True);self.thread.start()
        return True
    def work_queue(self):
        ok=failed=0;uid=None;saved_names=[];reasons=set()
        while True:
            time.sleep(.1)
            with self.batch_lock:
                if not self.queue:
                    # Allow documents arriving in the same burst to join this batch.
                    if time.monotonic()-self.last_enqueue<1.5:continue
                    with contextlib.suppress(OSError):self.write(self.folder/'file-state.json',{'active':False})
                    self.thread=None
                    break
                if time.monotonic()-self.last_enqueue<1.5:continue
                uid,op,rel,selection,doc,generation=self.queue.popleft()
            try:
                if generation!=self.cancel_generation:raise ValueError('cancelled')
                if op=='get':self.get(uid,rel,selection)
                else:
                    saved=self.put(uid,rel,selection,doc)
                    if isinstance(saved,str) and len(saved_names)<8:saved_names.append(saved)
                ok+=1
            except PermissionError:
                failed+=1;reasons.add('macOS chưa cho phép truy cập thư mục.')
            except FileNotFoundError:
                failed+=1;reasons.add('Không tìm thấy thư mục hoặc file.')
            except ValueError as exc:
                failed+=1
                reasons.add({'size':'File vượt 20 MB hoặc dung lượng không khớp.','consent':'Quyền chia sẻ đã tắt hoặc đang cập nhật.','revoked':'Quyền nhận file đã thay đổi.','document':'Thông tin hoặc tên file không hợp lệ.'}.get(str(exc),'File không hợp lệ hoặc phiên đã hủy.'))
            except Exception:
                failed+=1;reasons.add('Lỗi kết nối Telegram hoặc ghi file.')
        if uid is not None:
            summary='Lô file hoàn tất: '+str(ok)+' thành công, '+str(failed)+' lỗi hoặc đã hủy.'
            if saved_names:summary+='\nĐã lưu vào Downloads:\n'+'\n'.join(saved_names)
            if reasons:summary+='\n'+'\n'.join(sorted(reasons))
            with contextlib.suppress(Exception):self.reply(uid,summary)
    def cancel(self):
        with self.batch_lock:
            self.cancel_generation+=1;self.queue.clear()
    def get(self,uid,rel,selection):
        p=parts(rel)
        if not p:raise ValueError('file')
        with self.directory(uid,'/'.join(p[:-1]),selection) as (fd,chosen):
            f=os.open(p[-1],os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=fd)
            with os.fdopen(f,'rb') as stream:
                st=os.fstat(stream.fileno())
                if not stat.S_ISREG(st.st_mode) or st.st_nlink!=1 or st.st_size>MAX:raise ValueError('file')
                data=stream.read(MAX+1)
        if len(data)>MAX or self.selected(uid,chosen)!=chosen:raise ValueError('file')
        boundary='aso2-'+secrets.token_hex(16)
        # Safe ASCII header; filename is encoded separately via RFC 5987 not needed for Telegram.
        filename=re.sub(r'[^A-Za-z0-9._ -]','_',p[-1])[:120] or 'file'
        body=('--'+boundary+'\r\nContent-Disposition: form-data; name="chat_id"\r\n\r\n'+str(uid)+'\r\n--'+boundary+'\r\nContent-Disposition: form-data; name="document"; filename="'+filename+'"\r\nContent-Type: application/octet-stream\r\n\r\n').encode()+data+('\r\n--'+boundary+'--\r\n').encode()
        req=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/sendDocument',data=body,headers={'Content-Type':'multipart/form-data; boundary='+boundary},method='POST')
        with self.opener.open(req,timeout=30) as response:result=json.loads(response.read(1000000))
        if not result.get('ok'):raise ValueError('upload')
    def put(self,uid,rel,selection,doc):
        name=doc.get('file_name','');fid=doc.get('file_id','');size=doc.get('file_size')
        if len(parts(name))!=1 or not isinstance(fid,str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,512}',fid):raise ValueError('document')
        if size is not None and (type(size) is not int or not 0<=size<=MAX):raise ValueError('size')
        with self.receive_directory(uid) as (fd,chosen):
            info=self.api('getFile',{'file_id':fid})
            if not isinstance(info,dict):raise ValueError('getFile')
            remote=info.get('file_path','')
            actual_size=info.get('file_size',size)
            if actual_size is not None and (type(actual_size) is not int or not 0<=actual_size<=MAX):raise ValueError('size')
            if size is not None and actual_size is not None and size!=actual_size:raise ValueError('size')
            size=actual_size
            if not isinstance(remote,str) or not re.fullmatch(r'[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*',remote) or any(x in ('.','..') for x in remote.split('/')):raise ValueError('remote')
            tmp='.aso2-'+secrets.token_hex(16)
            dest=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600,dir_fd=fd)
            try:
                with os.fdopen(dest,'wb') as out:
                    req=urllib.request.Request('https://api.telegram.org/file/bot'+self.token+'/'+remote)
                    with self.opener.open(req,timeout=20) as response:
                        n=0
                        while True:
                            if self.incoming(uid)!=chosen:raise ValueError('revoked')
                            chunk=response.read(65536)
                            if not chunk:break
                            n+=len(chunk)
                            if n>MAX or (size is not None and n>size):raise ValueError('size')
                            out.write(chunk)
                        if size is not None and n!=size:raise ValueError('size')
                if self.incoming(uid)!=chosen:raise ValueError('revoked')
                stem,suffix=os.path.splitext(name)
                for i in range(1000):
                    saved=name if i==0 else stem+' ('+str(i)+')'+suffix
                    if len(os.fsencode(saved))>255:raise ValueError('name')
                    try:os.link(tmp,saved,src_dir_fd=fd,dst_dir_fd=fd,follow_symlinks=False);break
                    except FileExistsError:continue
                else:raise ValueError('duplicate')
            finally:
                with contextlib.suppress(FileNotFoundError):os.unlink(tmp,dir_fd=fd)
        return saved
    def command(self,uid,text):
        m=re.fullmatch(r'/(files|get|mkdir|put)(?:\s+(.+))?',text)
        if not m:return False
        op,rel=m[1],m[2] or ''
        try:
            if op=='put':self.receiving_help(uid);return True
            if op=='files' and not rel:self.home_menu(uid);return True
            p=parts(rel)
            if not p:raise ValueError('folder')
            chosen=self.selected(uid,(p[0],));rel='/'.join(p[1:])
            if op=='files':self.listing(uid,rel,selection=chosen)
            elif op=='get':self.background(uid,'get',rel,chosen)
            elif op=='mkdir':
                p=parts(rel)
                if not p:raise ValueError('name')
                with self.directory(uid,'/'.join(p[:-1]),chosen) as (fd,_):os.mkdir(p[-1],0o700,dir_fd=fd)
                self.reply(uid,'Đã tạo thư mục.')
            else:self.receiving_help(uid)
        except (OSError,ValueError,TypeError):
            self.reply(uid,'Chưa có thư mục duyệt file. Chọn thư mục chia sẻ trên Mac; kiểm tra tên và quyền truy cập.')
            if op=='files':self.receiving_help(uid)
        return True
    def callback(self,u,owner):
        q=u.get('callback_query',{})
        data=q.get('data','')
        if not isinstance(data,str) or not data.startswith('f2:'):return False
        chat=q.get('message',{}).get('chat',{});sender=q.get('from',{})
        if type(owner) is not int or sender.get('id')!=owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=owner:return True
        with contextlib.suppress(Exception):self.api('answerCallbackQuery',{'callback_query_id':q['id']})
        try:
            entry=self.actions.get(data[3:])
            if not entry or entry[0]<time.monotonic():raise ValueError('expired')
            _,op,rel,selection,page=entry
            mid=q.get('message',{}).get('message_id')
            if op=='home':self.home_menu(owner,mid);return True
            if op=='receive':self.receiving_help(owner);return True
            if op=='locked':self.reply(owner,'Bật tất cả thư mục trong mục File trên Mac.');return True
            self.selected(owner,selection)
            if op=='list':self.listing(owner,rel,page,selection,mid)
            elif op=='toggle':
                if rel in self.selected_files:self.selected_files.remove(rel)
                elif len(self.selected_files)<100:self.selected_files.add(rel)
                self.listing(owner,'/'.join(parts(rel)[:-1]),page,selection,mid)
            elif op=='clear':
                self.selected_files.clear();self.listing(owner,rel,page,selection,mid)
            elif op=='batch':
                if not self.selected_files:self.reply(owner,'Chưa chọn file.')
                else:
                    items=[('get',p,selection,None) for p in sorted(self.selected_files)]
                    if self.enqueue(owner,items):self.selected_files.clear();self.reply(owner,'Đã thêm '+str(len(items))+' file vào hàng đợi.')
                    self.listing(owner,rel,page,selection,mid)
            elif op=='receive':self.receiving_help(owner)
            elif op=='cancel':self.cancel();self.reply(owner,'Đã hủy các file đang chờ. File đang truyền sẽ kết thúc hoặc báo lỗi.')
            elif op=='mkdir':
                with self.directory(owner,rel,selection) as (fd,_):
                    for i in range(1000):
                        name='Thư mục mới' if i==0 else 'Thư mục mới ('+str(i)+')'
                        try:os.mkdir(name,0o700,dir_fd=fd);break
                        except FileExistsError:continue
                    else:raise ValueError('name')
                self.listing(owner,rel,page,selection,mid)
            elif op=='get':self.background(owner,'get',rel,selection)
        except (OSError,ValueError,TypeError):self.reply(owner,'Nút file đã hết hạn hoặc thư mục chưa được chia sẻ. Gửi /files.')
        return True
def selftest():
    with tempfile.TemporaryDirectory() as td:
        home=pathlib.Path(td).resolve();share=home/'Documents';share.mkdir();(home/'Downloads').mkdir();(share/'a.txt').write_text('test')
        (share/'link').symlink_to(home)
        cfg={'settings.json':{'owner':8,'token':'test','remote':True},'file-share.json':{'enabled':True,'path':str(share),'receive_downloads':True}}
        calls=[]
        m=SharedFiles(home,home,'test',lambda a,b:calls.append((a,b)),None,lambda p:cfg.get(p.name,{}),lambda *a:None,lambda:True,home)
        assert m.command(8,'/files')
        homebuttons=calls[-1][1]['reply_markup']['inline_keyboard']
        assert any(b['text']=='Documents' for row in homebuttons for b in row)
        assert any('Downloads'==b['text'] for row in homebuttons for b in row)
        assert m.favorites(8)==FAVORITES
        assert m.command(8,'/files Documents')
        buttons=calls[-1][1]['reply_markup']['inline_keyboard']
        assert any('a.txt' in b['text'] for row in buttons for b in row)
        assert not any('link' in b['text'] for row in buttons for b in row)
        for n in range(204):(share/('item-%03d.txt'%n)).write_text('x')
        def listing_items(page):
            offset=len(calls)
            m.listing(8,'',page,('Documents',))
            markups=[p['reply_markup']['inline_keyboard'] for method,p in calls[offset:] if method=='sendMessage']
            assert len(markups)==(2 if page<2 else 1)
            assert all(sum(map(len,markup))<=100 for markup in markups)
            return [b for markup in markups for row in markup for b in row if b['text'].startswith(('☐ ','✓ '))]
        first=listing_items(0);second=listing_items(1);third=listing_items(2)
        assert len(first)==100 and len(second)==100 and len(third)==5
        assert len({b['text'] for b in first+second+third})==205
        m.selected_files.add('a.txt')
        assert listing_items(0)[0]['text']=='✓ a.txt'
        assert m.selected_files=={'a.txt'}
        assert all(len(b['callback_data'].encode())<=64 for b in first+second+third)
        m.selected_files.clear()
        edits=[]
        def view_api(method,params):
            edits.append((method,params))
            return {'message_id':len(edits)+100}
        saved_api=m.api;m.api=view_api
        m.listing(8,'',0,('Documents',))
        assert len(edits)==2 and m.views[(8,101)][1]==(101,102)
        m.selected_files.add('a.txt')
        m.listing(8,'',0,('Documents',),102)
        assert [p['message_id'] for method,p in edits[-2:] if method=='editMessageText']==[101,102]
        assert any(b['text']=='✓ a.txt' for row in edits[-2][1]['reply_markup']['inline_keyboard'] for b in row)
        m.listing(8,'',2,('Documents',),101)
        assert edits[-1][0]=='editMessageReplyMarkup' and edits[-1][1]['message_id']==102
        m.selected_files.clear();m.api=saved_api
        print('ASO2_FILE_PAGE_100_PASS',flush=True)
        for bad in ('../x','/etc','link','a/../b'):
            try:
                with m.directory(8,bad,('Documents',)):raise AssertionError('escape')
            except (OSError,ValueError):pass
        assert m.command(8,'/mkdir Documents/new') and (share/'new').is_dir()
        assert m.command(9,'/mkdir Documents/bad') and not (share/'bad').exists()
        cfg['file-share.json']['favorites']=['Documents','Downloads','Library','..']
        assert m.selected(8,('Downloads',))==('Downloads',)
        assert m.selected(8,('Desktop',))==('Desktop',)
        for denied in (('Library',),('..',),('Users',)):
            try:m.selected(8,denied);raise AssertionError('unapproved root')
            except ValueError:pass
        cfg['file-share.json']['enabled']=False
        try:m.selected(8);raise AssertionError('revocation')
        except ValueError:pass
        u={'message':{'from':{'id':8},'chat':{'type':'private','id':8},'date':time.time(),'document':{},'caption':'/put new'}}
        assert document_message(u,8,'bot')[0]['file_name'].endswith('.bin') and document_message(u,9,'bot') is None
        u['message'].pop('caption')
        assert document_message(u,8,'bot')[0]['file_name'].endswith('.bin')
        assert m.incoming(8)==('Downloads',)
        u['message'].pop('document')
        u['message']['message_id']=42
        u['message']['photo']=[{'file_id':'small','width':90,'height':90,'file_size':2},{'file_id':'large','width':1280,'height':720,'file_size':4}]
        photo,_=document_message(u,8,'bot')
        assert photo['file_id']=='large' and photo['file_name'].endswith('_42.jpg')
        assert document_message(u,9,'bot') is None
        u['message'].pop('photo')
        for kind,ext in [('video','.mp4'),('audio','.mp3'),('voice','.ogg'),('animation','.mp4'),('video_note','.mp4')]:
            u['message'][kind]={'file_id':'media','file_size':4}
            assert document_message(u,8,'bot')[0]['file_name'].endswith(ext)
            u['message'].pop(kind)
        # Test the actual getFile/download/write path with synthetic network data.
        import io
        class FakeOpener:
            def open(self,request,timeout):return io.BytesIO(b'test')
        m.opener=FakeOpener()
        m.api=lambda method,params: {'file_path':'photos/file_42.jpg','file_size':4} if method=='getFile' else calls.append((method,params))
        saved=m.put(8,'',('Downloads',),photo)
        assert (home/'Downloads'/saved).read_bytes()==b'test'
        saved2=m.put(8,'',('Downloads',),photo)
        assert saved2!=saved and (home/'Downloads'/saved2).read_bytes()==b'test'
        missing=dict(photo,file_name='missing-size.jpg');missing.pop('file_size')
        assert m.put(8,'',('Downloads',),missing)=='missing-size.jpg'
        print('ASO2_PHOTO_VIDEO_DOWNLOAD_PASS',flush=True)
        received=[]
        m.put=lambda uid,rel,selection,doc:received.append(doc['file_name'])
        assert m.enqueue(8,[('put','',('Downloads',),{'file_name':'1.pdf'}),('put','',('Downloads',),{'file_name':'2.pdf'})])
        assert m.enqueue(8,[('put','',('Downloads',),{'file_name':'3.pdf'})])
        m.thread.join(8)
        assert received==['1.pdf','2.pdf','3.pdf']
        assert any('3 thành công' in x[1].get('text','') for x in calls)
        print('ASO2_FILE_BATCH_PASS',flush=True)
        print('ASO2_FILE_SHARE_SCOPE_PASS',flush=True)
