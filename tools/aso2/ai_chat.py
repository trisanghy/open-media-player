"""Owner-only conversational AI. No tools, execution, filesystem context or media."""
import base64, contextlib, json, mimetypes, queue, re, threading, time, urllib.request, urllib.error
from pathlib import PurePath
import chatgpt_session as session
import gemini_session as gemini

class ChatError(Exception):pass

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):return None

def plain_text(update,owner,now=None):
    m=update.get('message')
    if not isinstance(m,dict) or type(owner) is not int:return None
    sender=m.get('from',{});chat=m.get('chat',{})
    if sender.get('id')!=owner or sender.get('is_bot') or chat.get('type')!='private' or chat.get('id')!=owner:return None
    if any(k in m for k in ('document','photo','video','audio','voice','animation','video_note','sticker','forward_origin')):return None
    stamp=m.get('date')
    if type(stamp) not in (int,float) or abs((time.time() if now is None else now)-stamp)>120:return None
    value=m.get('text')
    if not isinstance(value,str):return None
    value=value.strip()
    if not value or value.startswith('/'):return None
    return value

def configuration(raw):
    if not isinstance(raw,dict):return None
    provider=raw.get('provider')
    if provider not in ('openai','gemini'):return None
    key=raw.get(provider+'_key');model=raw.get(provider+'_model')
    if not isinstance(key,str) or not re.fullmatch(r'[!-~]{12,512}',key):return None
    if not isinstance(model,str) or not re.fullmatch(r'[A-Za-z0-9._-]{1,100}',model):return None
    return provider,key,model

MAX_AI_BYTES=12*1024*1024
MAX_AI_FILES=10
def chat_caption(value,name=''):
    if not isinstance(value,str):return None
    match=re.fullmatch(r'/(?:c|chat)(?:@([A-Za-z0-9_]+))?(?:\s+([\s\S]*))?',value.strip(),re.I)
    if not match or (match[1] and match[1].lower()!=name.lower()):return None
    return (match[2] or '').strip()

class AlbumRouter:
    """Hold Telegram media groups briefly, including uncaptioned members."""
    def __init__(self):self.pending={};self.closed={}
    def add(self,uid,group,doc,caption,now):
        key=(uid,group)
        if key in self.closed:return False
        if key not in self.pending:
            if len(self.pending)>=32:return False
            self.pending[key]=[now,now,[],None,False]
        item=self.pending[key];item[1]=now
        if caption is not None:item[3]=caption if item[3] is None else item[3]
        if len(item[2])>=MAX_AI_FILES:item[4]=True
        else:item[2].append(doc)
        return True
    def due(self,now):
        self.closed={k:v for k,v in self.closed.items() if now-v<180}
        result=[]
        for key,item in list(self.pending.items()):
            first,last,docs,caption,overflow=item
            if now-last<5 and now-first<20 and len(docs)<MAX_AI_FILES:continue
            del self.pending[key];self.closed[key]=now
            result.append((key[0],docs,caption,overflow))
        return result

def attachment_prompt(extra=''):
    return 'Phân tích tài liệu này.'+('\nYêu cầu bổ sung: '+extra.strip() if extra.strip() else '')

def attachment_type(name,provider,declared=None,data=b''):
    # Detect common signatures before relying on extension or Telegram's MIME.
    if data.startswith(b'%PDF-'):return 'application/pdf'
    if data.startswith(b'\xff\xd8\xff'):return 'image/jpeg'
    if data.startswith(b'\x89PNG\r\n\x1a\n'):return 'image/png'
    if data.startswith((b'GIF87a',b'GIF89a')):return 'image/gif'
    if data[:4]==b'RIFF' and data[8:12]==b'WEBP':return 'image/webp'
    if data and len(data)<=512*1024:
        try:
            text=data.decode('utf-8-sig')
            if text and all(ord(c)>=32 or c in '\t\r\n' for c in text):return 'text/plain'
        except UnicodeError:pass
    guessed=mimetypes.guess_type(name,strict=False)[0]
    if isinstance(declared,str) and declared!='application/octet-stream' and re.fullmatch(r'[A-Za-z0-9!#$&^_.+-]+/[A-Za-z0-9!#$&^_.+-]+',declared):return declared.lower()
    return guessed or 'application/octet-stream'

def fetch_attachment(opener,api,token,doc,provider,remaining,allowed):
    name=doc.get('file_name','');fid=doc.get('file_id','');size=doc.get('file_size')
    if not isinstance(name,str) or len(name)>255 or not isinstance(fid,str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,512}',fid):raise ChatError('Thông tin file không hợp lệ.')
    name=PurePath(name.replace('\\','/')).name
    if size is not None and (type(size) is not int or not 0<size<=remaining):raise ChatError('Lô AI vượt giới hạn 12 MB hoặc file rỗng.')
    if not allowed():raise ChatError('Phiên AI đã thay đổi.')
    try:
        info=api('getFile',{'file_id':fid})
        remote=info.get('file_path','');actual=info.get('file_size',size)
        if not isinstance(remote,str) or not re.fullmatch(r'[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*',remote) or any(x in ('.','..') for x in remote.split('/')):raise ChatError('Đường dẫn file Telegram không hợp lệ.')
        if actual is not None and (type(actual) is not int or not 0<actual<=remaining or (size is not None and size!=actual)):raise ChatError('Dung lượng file không hợp lệ hoặc vượt 12 MB.')
        data=bytearray()
        with opener.open(urllib.request.Request('https://api.telegram.org/file/bot'+token+'/'+remote),timeout=25) as response:
            while True:
                if not allowed():raise ChatError('Phiên AI đã thay đổi.')
                chunk=response.read(65536)
                if not chunk:break
                data.extend(chunk)
                if len(data)>remaining or (actual is not None and len(data)>actual):raise ChatError('Lô AI vượt giới hạn 12 MB.')
        if not data or (actual is not None and len(data)!=actual):raise ChatError('File tải về không đủ.')
        raw=bytes(data)
        return name,attachment_type(name,provider,doc.get('mime_type'),raw),raw
    except ChatError:raise
    except Exception:raise ChatError('Không tải được file từ Telegram.') from None

def attachment_parts(provider,attachments):
    result=[]
    for name,mime,data in attachments:
        if mime=='text/plain':
            if len(data)>512*1024:raise ChatError('File văn bản vượt 512 KB: '+name)
            try:text=data.decode('utf-8-sig')
            except UnicodeError:raise ChatError('File văn bản cần mã hóa UTF-8: '+name) from None
            label='Tệp '+name+':\n'+text
            result.append({'type':'input_text','text':label} if provider=='openai' else {'text':label})
            continue
        encoded=base64.b64encode(data).decode('ascii')
        if provider=='openai':
            if mime in ('image/jpeg','image/png','image/webp','image/gif'):result.append({'type':'input_image','image_url':'data:'+mime+';base64,'+encoded})
            else:result.append({'type':'input_file','filename':name,'file_data':'data:'+mime+';base64,'+encoded})
        else:result.extend([{'text':'Tệp '+name},{'inline_data':{'mime_type':mime,'data':encoded}}])
    return result

def build_request(config,history,text,attachments=(),plan=False):
    provider,key,model=config
    turns=list(history)+[('user',text)]
    if provider=='openai':
        url='https://api.openai.com/v1/responses'
        headers={'Authorization':'Bearer '+key,'Content-Type':'application/json'}
        data={'model':model,'input':[{'role':role,'content':value} for role,value in turns],
              'max_output_tokens':1200,'store':False}
    else:
        url='https://generativelanguage.googleapis.com/v1beta/models/'+model+':generateContent'
        headers={'x-goog-api-key':key,'Content-Type':'application/json'}
        data={'contents':[{'role':'model' if role=='assistant' else 'user','parts':[{'text':value}]} for role,value in turns],
              'generationConfig':{'maxOutputTokens':1200}}
    if attachments:
        parts=attachment_parts(provider,attachments)
        if provider=='openai':
            data['input'][-1]['content']=[{'type':'input_text','text':text}]+parts
        else:data['contents'][-1]['parts'].extend(parts)
    if plan:
        data.pop('max_output_tokens',None);data['stream']=True
    payload=json.dumps(data,ensure_ascii=False).encode('utf-8')
    if len(payload)>19*1024*1024:raise ChatError('Yêu cầu AI quá lớn.')
    return urllib.request.Request(url,data=payload,headers=headers,method='POST')

def parse_response(provider,body):
    try:
        if provider=='openai':
            parts=[c['text'] for item in body.get('output',[]) if item.get('type')=='message' for c in item.get('content',[]) if c.get('type')=='output_text' and isinstance(c.get('text'),str)]
        else:
            candidates=body.get('candidates',[])
            parts=[c['text'] for c in candidates[0].get('content',{}).get('parts',[]) if isinstance(c.get('text'),str) and c.get('thought') is not True] if candidates else []
        result='\n'.join(parts).strip()
    except (TypeError,KeyError,AttributeError,IndexError):raise ChatError('AI trả về dữ liệu không hợp lệ.') from None
    if not result:raise ChatError('AI không trả về văn bản. Thử câu hỏi khác.')
    return result[:6000]

def read_plan_stream(response):
    chunks=[];total=0;complete=False
    for line in response:
        total+=len(line)
        if total>2_000_000:raise ChatError('Phản hồi quá lớn.')
        if not line.startswith(b'data:'):continue
        raw=line[5:].strip()
        if raw==b'[DONE]':break
        event=json.loads(raw);kind=event.get('type')
        if kind=='response.output_text.delta':chunks.append(event.get('delta',''))
        elif kind=='response.completed':complete=True;break
        elif kind in ('response.failed','response.incomplete','error'):raise ChatError('ChatGPT chưa hoàn thành phản hồi; kiểm tra hạn mức gói.')
    if not complete or not ''.join(chunks).strip():raise ChatError('ChatGPT chưa trả về nội dung hoàn chỉnh.')
    return ''.join(chunks)[:6000]

def ask(opener,config,history,text,attachments=(),plan=False):
    try:
        with opener.open(build_request(config,history,text,attachments,plan),timeout=120 if plan else 60) as r:
            if plan:return read_plan_stream(r)
            data=r.read(2_000_001)
        if len(data)>2_000_000:raise ChatError('Phản hồi AI quá lớn.')
        return parse_response(config[0],json.loads(data))
    except urllib.error.HTTPError as e:
        messages={400:'Model từ chối yêu cầu hoặc định dạng file. Thử model khác; file không được lưu vào Downloads.',401:'API key không hợp lệ.',403:'API key chưa có quyền sử dụng model.',404:'Không tìm thấy model.',429:'Đã hết hạn mức hoặc bị giới hạn API.'}
        raise ChatError(messages.get(e.code,'Dịch vụ AI đang gặp lỗi.')) from None
    except (OSError,ValueError):raise ChatError('Không kết nối được AI. Kiểm tra mạng và API key.') from None

class AIChat:
    def __init__(self,root,folder,token,api,read,alive,context,updating):
        self.root=root;self.folder=folder;self.token=token;self.api=api;self.read=read;self.alive=alive;self.updating=updating
        self.opener=urllib.request.build_opener(NoRedirect(),urllib.request.HTTPSHandler(context=context))
        self.jobs=queue.Queue(maxsize=4);self.lock=threading.Lock()
        self.history=[];self.identity=None;self.generation=0
        threading.Thread(target=self.worker,daemon=True).start()
    def owner_allowed(self,uid):
        settings=self.read(self.root/'settings.json')
        return self.alive() and settings.get('remote') is True and settings.get('owner')==uid and settings.get('token')==self.token
    def current(self):
        raw=self.read(self.root/'ai-chat.json')
        if raw.get('provider')=='gemini_cli':
            model=raw.get('gemini_model')
            if isinstance(model,str) and gemini.MODEL.fullmatch(model):return ('gemini','local-cli',model)
            return None
        client=session.identity(self.root)
        model=raw.get('openai_model')
        if raw.get('provider')=='chatgpt' and client and isinstance(model,str) and re.fullmatch(r'[A-Za-z0-9._-]{1,100}',model):return ('openai',client,model)
        return None
    def ready(self,uid,cfg):
        return self.owner_allowed(uid) and not self.updating() and self.current()==cfg
    def reply(self,uid,text):
        with contextlib.suppress(Exception):self.api('sendMessage',{'chat_id':uid,'text':text})
    def reset(self,uid):
        if not self.owner_allowed(uid):return
        with self.lock:
            self.generation+=1;self.history=[];self.identity=None
        self.reply(uid,'Đã xóa ngữ cảnh chat AI trong phiên này.')
    def submit(self,uid,text,docs=()):
        if not self.owner_allowed(uid):return
        cfg=self.current()
        if cfg is None:
            self.reply(uid,'AI chưa bật. Mở ASO2 → Cài đặt → Chat AI, đăng nhập và chọn model.');return
        if self.updating():
            self.reply(uid,'ASO2 đang cập nhật, chưa gửi tin nhắn tới AI.');return
        if len(docs)>MAX_AI_FILES:
            self.reply(uid,'Tối đa 10 file mỗi lô AI.');return
        if len(text)>8000:
            self.reply(uid,'Tin nhắn AI tối đa 8.000 ký tự.');return
        with self.lock:generation=self.generation
        try:self.jobs.put_nowait((uid,text,cfg,generation,tuple(docs)))
        except queue.Full:self.reply(uid,'AI đang có nhiều tin nhắn chờ. Thử lại sau.')
    def worker(self):
        while self.alive():
            try:uid,text,cfg,generation,docs=self.jobs.get(timeout=.5)
            except queue.Empty:continue
            try:
                if not self.ready(uid,cfg):continue
                with self.lock:
                    if generation!=self.generation:continue
                    ident=(uid,cfg)
                    if self.identity!=ident:self.history=[];self.identity=ident
                    history=list(self.history)
                try:
                    with contextlib.suppress(Exception):self.api('sendChatAction',{'chat_id':uid,'action':'typing'})
                    attachments=[];remaining=MAX_AI_BYTES
                    def allowed():
                        with self.lock:valid=generation==self.generation
                        return valid and self.ready(uid,cfg)
                    for doc in docs:
                        item=fetch_attachment(self.opener,self.api,self.token,doc,cfg[0],remaining,allowed)
                        remaining-=len(item[2]);attachments.append(item)
                    if not allowed():continue
                    if cfg[0]=='gemini':
                        try:result=gemini.ask(cfg[2],history,text,attachments)
                        except gemini.GeminiError as ex:raise ChatError(str(ex)) from None
                    else:
                        try:access=session.access(self.root,cfg[1])
                        except session.SessionError as ex:raise ChatError(str(ex)) from None
                        if not allowed():continue
                        result=ask(self.opener,('openai',access,cfg[2]),history,text,attachments,plan=True)
                except ChatError as e:
                    if self.ready(uid,cfg):self.reply(uid,str(e))
                    continue
                except Exception:
                    if self.ready(uid,cfg):self.reply(uid,'Không hoàn thành yêu cầu AI. Kiểm tra phiên đăng nhập và thử lại.')
                    continue
                if not self.ready(uid,cfg):continue
                with self.lock:
                    if generation!=self.generation:continue
                    self.history=(history+[('user',text[:4000]),('assistant',result[:3000])])[-8:]
                label='ChatGPT' if cfg[0]=='openai' else 'Gemini'
                for i in range(0,len(result),1800):
                    if not self.ready(uid,cfg):break
                    with self.lock:
                        if generation!=self.generation:break
                    self.reply(uid,('['+label+']\n' if i==0 else '')+result[i:i+1800])
            finally:self.jobs.task_done()

def selftest():
    owner=7;now=1000
    u={'message':{'from':{'id':owner},'chat':{'type':'private','id':owner},'date':now,'text':'Xin chào'}}
    assert plain_text(u,owner,now)=='Xin chào' and plain_text(u,8,now) is None
    for v in ('/menu',' /update','/unknown',''):
        assert plain_text({'message':dict(u['message'],text=v)},owner,now) is None
    assert plain_text({'message':dict(u['message'],photo=[])},owner,now) is None
    assert plain_text({'message':dict(u['message'],chat={'type':'group','id':owner})},owner,now) is None
    assert plain_text(u,owner,now+121) is None
    cfg=configuration({'provider':'openai','openai_key':'test-key-123456','openai_model':'gpt-4.1-mini'})
    assert cfg and not configuration({'provider':'off'})
    req=build_request(cfg,[('assistant','Hi')],'Hello')
    data=json.loads(req.data)
    assert req.full_url=='https://api.openai.com/v1/responses' and data['store'] is False and 'tools' not in data
    assert req.get_header('Authorization')=='Bearer test-key-123456'
    assert parse_response('openai',{'output':[{'type':'message','content':[{'type':'output_text','text':'Hello'}]}]})=='Hello'
    g=configuration({'provider':'gemini','gemini_key':'test-key-123456','gemini_model':'gemini-3.6-flash'})
    req=build_request(g,[('assistant','Hi')],'Hello')
    assert req.full_url.endswith('/gemini-3.6-flash:generateContent') and json.loads(req.data)['contents'][0]['role']=='model'
    assert parse_response('gemini',{'candidates':[{'content':{'parts':[{'text':'private thought','thought':True},{'text':'Hello'}]}}]})=='Hello'
    assert configuration({'provider':'gemini','gemini_key':'test-key-123456','gemini_model':'../other'}) is None
    assert chat_caption('/c Tóm tắt')=='Tóm tắt' and chat_caption('/chat')==''
    assert attachment_prompt(chat_caption('/c'))==attachment_prompt(chat_caption('/chat'))=='Phân tích tài liệu này.'
    assert attachment_prompt('Tóm tắt')=='Phân tích tài liệu này.\nYêu cầu bổ sung: Tóm tắt'
    assert attachment_type('unknown.xyz','gemini',data=b'hello')=='text/plain'
    assert attachment_type('no-extension','openai',data=b'\x00\xff')=='application/octet-stream'
    assert attachment_type('unknown','gemini',data=b'%PDF-1.7')=='application/pdf'
    assert attachment_type('sample.custom','gemini','application/x-custom',b'\x00')=='application/x-custom'
    for config_ in (cfg,g):
        req=build_request(config_,[],'Analyze',[('arbitrary.unknown','application/octet-stream',b'\x00\xff')])
        assert b'AP8=' in req.data
    assert chat_caption('/chat@other','bot') is None and chat_caption('/chatty') is None
    router=AlbumRouter()
    assert router.add(7,'album',{'file_id':'one'},None,0)
    assert router.add(7,'album',{'file_id':'two'},'So sánh',1)
    assert not router.due(4)
    batch=router.due(6)
    assert batch==[(7,[{'file_id':'one'},{'file_id':'two'}],'So sánh',False)]
    assert not router.add(7,'album',{},None,7)
    assert router.add(7,'normal',{},None,8)
    assert router.due(13)==[(7,[{}],None,False)]
    sample=[('a.png','image/png',b'abc'),('b.pdf','application/pdf',b'pdf')]
    p=json.loads(build_request(cfg,[],'Compare',sample).data)['input'][-1]['content']
    assert [x['type'] for x in p]==['input_text','input_image','input_file']
    assert p[1]['image_url']=='data:image/png;base64,YWJj'
    p=json.loads(build_request(g,[],'Compare',sample).data)['contents'][-1]['parts']
    assert p[2]['inline_data']['mime_type']=='image/png' and p[4]['inline_data']['mime_type']=='application/pdf'
    import io
    class Fake:
        def open(self,req,timeout):
            assert req.full_url.startswith('https://api.telegram.org/file/bot')
            return io.BytesIO(b'abc')
    doc={'file_name':'a.png','file_id':'abc','file_size':3}
    assert fetch_attachment(Fake(),lambda *a:{'file_path':'photos/a.png','file_size':3},'token',doc,'openai',10,lambda:True)==('a.png','text/plain',b'abc')
    for remaining in (2,0):
        try:fetch_attachment(Fake(),lambda *a:{},'token',doc,'openai',remaining,lambda:True)
        except ChatError:pass
        else:raise AssertionError('limit')
    session.selftest()
    gemini.selftest()
    payload=json.loads(build_request(cfg,[],'Hello',plan=True).data)
    assert payload['stream'] is True and payload['store'] is False and 'max_output_tokens' not in payload
    assert read_plan_stream(io.BytesIO(b'data: {"type":"response.output_text.delta","delta":"Hi"}\n\ndata: {"type":"response.completed"}\n'))=='Hi'
    print('ASO2_AI_ATTACHMENT_BATCH_PASS',flush=True)
    print('ASO2_AI_TEXT_ROUTING_AND_API_PASS',flush=True)
