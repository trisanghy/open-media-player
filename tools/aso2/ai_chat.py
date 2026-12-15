"""Owner-only conversational AI. No tools, execution, filesystem context or media."""
import contextlib, json, queue, re, threading, time, urllib.request, urllib.error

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

def build_request(config,history,text):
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
    return urllib.request.Request(url,data=json.dumps(data,ensure_ascii=False).encode('utf-8'),headers=headers,method='POST')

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

def ask(opener,config,history,text):
    try:
        with opener.open(build_request(config,history,text),timeout=30) as r:
            data=r.read(2_000_001)
        if len(data)>2_000_000:raise ChatError('Phản hồi AI quá lớn.')
        return parse_response(config[0],json.loads(data))
    except urllib.error.HTTPError as e:
        messages={400:'Model hoặc yêu cầu không hợp lệ.',401:'API key không hợp lệ.',403:'API key chưa có quyền sử dụng model.',404:'Không tìm thấy model.',429:'Đã hết hạn mức hoặc bị giới hạn API.'}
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
        return configuration(self.read(self.root/'ai-chat.json'))
    def ready(self,uid,cfg):
        return self.owner_allowed(uid) and not self.updating() and self.current()==cfg
    def reply(self,uid,text):
        with contextlib.suppress(Exception):self.api('sendMessage',{'chat_id':uid,'text':text})
    def reset(self,uid):
        if not self.owner_allowed(uid):return
        with self.lock:
            self.generation+=1;self.history=[];self.identity=None
        self.reply(uid,'Đã xóa ngữ cảnh chat AI trong phiên này.')
    def submit(self,uid,text):
        if not self.owner_allowed(uid):return
        cfg=self.current()
        if cfg is None:
            self.reply(uid,'AI chưa bật. Mở ASO2 → Cài đặt → Chat AI để chọn ChatGPT/Gemini và lưu API key.');return
        if self.updating():
            self.reply(uid,'ASO2 đang cập nhật, chưa gửi tin nhắn tới AI.');return
        if len(text)>8000:
            self.reply(uid,'Tin nhắn AI tối đa 8.000 ký tự.');return
        with self.lock:generation=self.generation
        try:self.jobs.put_nowait((uid,text,cfg,generation))
        except queue.Full:self.reply(uid,'AI đang có nhiều tin nhắn chờ. Thử lại sau.')
    def worker(self):
        while self.alive():
            try:uid,text,cfg,generation=self.jobs.get(timeout=.5)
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
                    result=ask(self.opener,cfg,history,text)
                except ChatError as e:
                    if self.ready(uid,cfg):self.reply(uid,str(e))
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
    print('ASO2_AI_TEXT_ROUTING_AND_API_PASS',flush=True)
