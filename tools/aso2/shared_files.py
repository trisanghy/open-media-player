"""ASO2 file sharing: local folder opt-in, paired owner, no traversal or overwrite."""
import contextlib, json, os, pathlib, re, secrets, stat, tempfile, threading, time, urllib.request
MAX=20*1024*1024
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
    doc=m.get('document');caption=m.get('caption','')
    if not isinstance(doc,dict) or not isinstance(caption,str):return None
    match=re.fullmatch(r'/put(?:@([A-Za-z0-9_]+))?(?:\s+(.+))?',caption.strip())
    if not match or match[1] and match[1].lower()!=name.lower():return None
    return doc,match[2] or ''
class SharedFiles:
    def __init__(self,root,folder,token,api,opener,read,write,alive,home=None):
        self.root=root;self.folder=folder;self.token=token;self.api=api;self.opener=opener;self.read=read;self.write=write;self.alive=alive
        self.home=pathlib.Path(home or pathlib.Path.home()).resolve();self.actions={};self.thread=None
    def selected(self,uid):
        settings=self.read(self.root/'settings.json');cfg=self.read(self.root/'file-share.json')
        if not self.alive() or (self.folder/'update-pending').exists() or settings.get('remote') is not True or settings.get('owner')!=uid or settings.get('token')!=self.token or cfg.get('enabled') is not True:raise ValueError('consent')
        path=pathlib.Path(cfg.get('path',''))
        rel=path.relative_to(self.home)
        components=parts(rel.as_posix())
        if not components or components[0]=='Library':raise ValueError('folder')
        return tuple(components)
    @contextlib.contextmanager
    def directory(self,uid,rel,selection=None):
        root=self.selected(uid)
        if selection is not None and selection!=root:raise ValueError('folder changed')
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
        if len(self.actions)>=512:self.actions.pop(next(iter(self.actions)))
        key=secrets.token_hex(12);self.actions[key]=(now+900,op,path,selection,page)
        return {'text':label[:60],'callback_data':'f2:'+key}
    def listing(self,uid,rel='',page=0,selection=None):
        with self.directory(uid,rel,selection) as (fd,chosen):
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
            page=max(0,min(page,max(0,(len(entries)-1)//15)))
            rows=[]
            if rel:rows.append([self.button('↑ Thư mục trên','list','/'.join(parts(rel)[:-1]),chosen)])
            for kind,name in entries[page*15:page*15+15]:
                path='/'.join(parts(rel)+[name])
                rows.append([self.button(('Thư mục: ' if kind==0 else 'Tải: ')+name,'list' if kind==0 else 'get',path,chosen)])
            nav=[]
            if page:nav.append(self.button('← Trang trước','list',rel,chosen,page-1))
            if (page+1)*15<len(entries):nav.append(self.button('Trang sau →','list',rel,chosen,page+1))
            if nav:rows.append(nav)
            rows.append([self.button('Làm mới','list',rel,chosen,page)])
            self.reply(uid,'File chia sẻ /'+rel+'\nTrang '+str(page+1)+' · tối đa 20 MB/file.\nGửi tài liệu kèm chú thích /put để tải lên thư mục gốc, hoặc /put tên_thư_mục.\n/files, /get đường_dẫn, /mkdir tên_thư_mục.',reply_markup={'inline_keyboard':rows})
    def background(self,uid,op,rel,selection,doc=None):
        if self.thread and self.thread.is_alive():self.reply(uid,'Đang chuyển file; thử lại sau.');return
        self.selected(uid)
        self.write(self.folder/'file-state.json',{'active':True})
        def work():
            try:
                if op=='get':self.get(uid,rel,selection)
                else:self.put(uid,rel,selection,doc)
            except Exception:
                with contextlib.suppress(Exception):self.reply(uid,'Không hoàn thành chuyển file: kiểm tra quyền thư mục, kết nối, giới hạn 20 MB hoặc tên trùng.')
            finally:
                with contextlib.suppress(OSError):self.write(self.folder/'file-state.json',{'active':False})
        self.thread=threading.Thread(target=work,daemon=True);self.thread.start()
    def get(self,uid,rel,selection):
        p=parts(rel)
        if not p:raise ValueError('file')
        with self.directory(uid,'/'.join(p[:-1]),selection) as (fd,chosen):
            f=os.open(p[-1],os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=fd)
            with os.fdopen(f,'rb') as stream:
                st=os.fstat(stream.fileno())
                if not stat.S_ISREG(st.st_mode) or st.st_nlink!=1 or st.st_size>MAX:raise ValueError('file')
                data=stream.read(MAX+1)
        if len(data)>MAX or self.selected(uid)!=chosen:raise ValueError('file')
        boundary='aso2-'+secrets.token_hex(16)
        # Safe ASCII header; filename is encoded separately via RFC 5987 not needed for Telegram.
        filename=re.sub(r'[^A-Za-z0-9._ -]','_',p[-1])[:120] or 'file'
        body=('--'+boundary+'\r\nContent-Disposition: form-data; name="chat_id"\r\n\r\n'+str(uid)+'\r\n--'+boundary+'\r\nContent-Disposition: form-data; name="document"; filename="'+filename+'"\r\nContent-Type: application/octet-stream\r\n\r\n').encode()+data+('\r\n--'+boundary+'--\r\n').encode()
        req=urllib.request.Request('https://api.telegram.org/bot'+self.token+'/sendDocument',data=body,headers={'Content-Type':'multipart/form-data; boundary='+boundary},method='POST')
        with self.opener.open(req,timeout=30) as response:result=json.loads(response.read(1000000))
        if not result.get('ok'):raise ValueError('upload')
    def put(self,uid,rel,selection,doc):
        name=doc.get('file_name','');fid=doc.get('file_id','');size=doc.get('file_size')
        if len(parts(name))!=1 or not isinstance(fid,str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,512}',fid) or type(size) is not int or not 0<=size<=MAX:raise ValueError('document')
        with self.directory(uid,rel,selection) as (fd,chosen):
            info=self.api('getFile',{'file_id':fid});remote=info.get('file_path','')
            if not isinstance(remote,str) or not re.fullmatch(r'[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*',remote) or any(x in ('.','..') for x in remote.split('/')):raise ValueError('remote')
            tmp='.aso2-'+secrets.token_hex(16)
            dest=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600,dir_fd=fd)
            try:
                with os.fdopen(dest,'wb') as out:
                    req=urllib.request.Request('https://api.telegram.org/file/bot'+self.token+'/'+remote)
                    with self.opener.open(req,timeout=20) as response:
                        n=0
                        while True:
                            if self.selected(uid)!=chosen:raise ValueError('revoked')
                            chunk=response.read(65536)
                            if not chunk:break
                            n+=len(chunk)
                            if n>MAX or n>size:raise ValueError('size')
                            out.write(chunk)
                        if n!=size:raise ValueError('size')
                if self.selected(uid)!=chosen:raise ValueError('revoked')
                os.link(tmp,name,src_dir_fd=fd,dst_dir_fd=fd,follow_symlinks=False)
            finally:
                with contextlib.suppress(FileNotFoundError):os.unlink(tmp,dir_fd=fd)
        self.reply(uid,'Đã lưu file vào thư mục chia sẻ: '+name)
    def command(self,uid,text):
        m=re.fullmatch(r'/(files|get|mkdir|put)(?:\s+(.+))?',text)
        if not m:return False
        op,rel=m[1],m[2] or ''
        try:
            chosen=self.selected(uid)
            if op=='files':self.listing(uid,rel,selection=chosen)
            elif op=='get':self.background(uid,'get',rel,chosen)
            elif op=='mkdir':
                p=parts(rel)
                if not p:raise ValueError('name')
                with self.directory(uid,'/'.join(p[:-1]),chosen) as (fd,_):os.mkdir(p[-1],0o700,dir_fd=fd)
                self.reply(uid,'Đã tạo thư mục.')
            else:self.reply(uid,'Gửi một tài liệu có chú thích /put hoặc /put tên_thư_mục.')
        except (OSError,ValueError,TypeError):self.reply(uid,'Chưa truy cập được file. Chọn thư mục chia sẻ trên Mac; kiểm tra tên và quyền truy cập.')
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
            if self.selected(owner)!=selection:raise ValueError('revoked')
            if op=='list':self.listing(owner,rel,page,selection)
            elif op=='get':self.background(owner,'get',rel,selection)
        except (OSError,ValueError,TypeError):self.reply(owner,'Nút file đã hết hạn hoặc thư mục chưa được chia sẻ. Gửi /files.')
        return True
def selftest():
    with tempfile.TemporaryDirectory() as td:
        home=pathlib.Path(td);share=home/'Share';share.mkdir();(share/'a.txt').write_text('test')
        (share/'link').symlink_to(home)
        cfg={'settings.json':{'owner':8,'token':'test','remote':True},'file-share.json':{'enabled':True,'path':str(share)}}
        calls=[]
        m=SharedFiles(home,home,'test',lambda a,b:calls.append((a,b)),None,lambda p:cfg.get(p.name,{}),lambda *a:None,lambda:True,home)
        assert m.command(8,'/files')
        buttons=calls[-1][1]['reply_markup']['inline_keyboard']
        assert any('a.txt' in b['text'] for row in buttons for b in row)
        assert not any('link' in b['text'] for row in buttons for b in row)
        for bad in ('../x','/etc','link','a/../b'):
            try:
                with m.directory(8,bad):raise AssertionError('escape')
            except (OSError,ValueError):pass
        assert m.command(8,'/mkdir new') and (share/'new').is_dir()
        assert m.command(9,'/mkdir bad') and not (share/'bad').exists()
        cfg['file-share.json']['enabled']=False
        try:m.selected(8);raise AssertionError('revocation')
        except ValueError:pass
        u={'message':{'from':{'id':8},'chat':{'type':'private','id':8},'date':time.time(),'document':{},'caption':'/put new'}}
        assert document_message(u,8,'bot')==({},'new') and document_message(u,9,'bot') is None
        print('ASO2_FILE_SHARE_SCOPE_PASS',flush=True)
