"""Official Sign in with ChatGPT public-client flow. Local interactive consent only."""
import base64, contextlib, hashlib, http.server, json, os, pathlib, secrets, ssl, subprocess, tempfile, time, urllib.parse, urllib.request, uuid, webbrowser
if os.name=='nt':
    import msvcrt
    import win32crypt
else:
    import fcntl
import certifi
import jwt

ISSUER='https://auth.openai.com'
RESOURCE='https://api.openai.com/v1'
TOKEN=ISSUER+'/api/accounts/oauth/token'
SCOPES='openid profile email offline_access resource.invoke chatgpt.tokens.use.direct'
PLAN='chatgpt.tokens.use.direct'
class SessionError(Exception):pass
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*a,**kw):return None
def opener():
    return urllib.request.build_opener(NoRedirect(),urllib.request.HTTPSHandler(context=ssl.create_default_context(cafile=certifi.where())))
def request(url,form=None,token=None):
    headers={'Accept':'application/json'}
    if token:headers['Authorization']='Bearer '+token
    data=None
    if form is not None:
        data=urllib.parse.urlencode(form).encode();headers['Content-Type']='application/x-www-form-urlencoded'
    with opener().open(urllib.request.Request(url,data=data,headers=headers),timeout=20) as r:
        raw=r.read(4_000_001)
    if len(raw)>4_000_000:raise SessionError('Phản hồi quá lớn.')
    return json.loads(raw) if raw else {}
def read(root,name='chatgpt-session.json'):
    try:
        p=root/('chatgpt-session.dpapi' if os.name=='nt' and name=='chatgpt-session.json' else name)
        if p.is_symlink() or p.stat().st_size>300000:return {}
        raw=p.read_bytes()
        if os.name=='nt' and name=='chatgpt-session.json':
            raw=win32crypt.CryptUnprotectData(raw,None,None,None,1)[1]
        d=json.loads(raw)
        return d if isinstance(d,dict) else {}
    except Exception:return {}
def save(root,name,data):
    root.mkdir(parents=True,exist_ok=True,mode=0o700)
    fd,tmp=tempfile.mkstemp(dir=root,prefix='.chatgpt-')
    try:
        if os.name=='nt' and name=='chatgpt-session.json':
            with os.fdopen(fd,'wb') as f:
                f.write(win32crypt.CryptProtectData(json.dumps(data).encode('utf-8'),'ASO2 ChatGPT',None,None,None,1))
            os.replace(tmp,root/'chatgpt-session.dpapi')
        else:
            with os.fdopen(fd,'w',encoding='utf-8') as f:json.dump(data,f)
            os.replace(tmp,root/name)
    finally:
        with contextlib.suppress(FileNotFoundError):os.unlink(tmp)
@contextlib.contextmanager
def locked(root):
    root.mkdir(parents=True,exist_ok=True,mode=0o700)
    path=root/'chatgpt-session.lock'
    if path.is_symlink():raise SessionError('Tệp khóa phiên không hợp lệ.')
    fd=os.open(path,os.O_CREAT|os.O_RDWR|getattr(os,'O_NOFOLLOW',0)|getattr(os,'O_BINARY',0),0o600)
    try:
        if os.name=='nt':
            if os.fstat(fd).st_size==0:os.write(fd,b'\0')
            deadline=time.monotonic()+30
            while True:
                os.lseek(fd,0,os.SEEK_SET)
                try:msvcrt.locking(fd,msvcrt.LK_NBLCK,1);break
                except OSError:
                    if time.monotonic()>=deadline:raise SessionError('Phiên ChatGPT đang bận.')
                    time.sleep(.1)
            try:yield
            finally:
                os.lseek(fd,0,os.SEEK_SET);msvcrt.locking(fd,msvcrt.LK_UNLCK,1)
        else:
            fcntl.flock(fd,fcntl.LOCK_EX);yield
    finally:os.close(fd)
def challenge(verifier):
    return base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip('=')
def valid_grant(d):
    return isinstance(d,dict) and PLAN in d.get('scopes',[]) and 'resource.invoke' in d.get('scopes',[]) and bool(d.get('access_token')) and bool(d.get('client_id'))
def identity(root):
    d=read(root)
    return d.get('client_id') if valid_grant(d) else None
def token_record(response,old):
    scopes=response.get('scope')
    scopes=scopes.split() if isinstance(scopes,str) else old.get('scopes',[])
    access=response.get('access_token');refresh=response.get('refresh_token',old.get('refresh_token'))
    expires=response.get('expires_in')
    if not isinstance(access,str) or not isinstance(refresh,str) or type(expires) not in (int,float) or expires<=0 or PLAN not in scopes or 'resource.invoke' not in scopes:
        raise SessionError('Chưa được cấp quyền sử dụng gói ChatGPT.')
    return dict(old,access_token=access,refresh_token=refresh,scopes=scopes,expires_at=time.time()+expires)
def sign_in(root):
    # Do not hold refresh lock during browser interaction.
    with locked(root):
        host=read(root,'chatgpt-host.json').get('host')
        if not isinstance(host,str):
            host='urn:uuid:'+str(uuid.uuid4());save(root,'chatgpt-host.json',{'host':host})
        old=read(root)
    state=secrets.token_urlsafe(32);nonce=secrets.token_urlsafe(32);verifier=secrets.token_urlsafe(64)
    result={}
    class Callback(http.server.BaseHTTPRequestHandler):
        def log_message(self,*args):pass
        def do_GET(self):
            u=urllib.parse.urlsplit(self.path)
            q=urllib.parse.parse_qs(u.query)
            if u.path!='/auth/callback' or q.get('state')!=[state] or self.headers.get('Host')!='127.0.0.1:'+str(self.server.server_port):
                self.send_error(400);return
            result.update({k:v[0] for k,v in q.items() if len(v)==1})
            self.send_response(200);self.send_header('Content-Type','text/plain; charset=utf-8');self.send_header('Cache-Control','no-store');self.end_headers()
            self.wfile.write('Đã nhận phản hồi. Quay lại ASO2 để kiểm tra kết quả.'.encode())
    with http.server.HTTPServer(('127.0.0.1',0),Callback) as server:
        server.timeout=1
        uri='http://127.0.0.1:'+str(server.server_port)+'/auth/callback'
        client=old.get('client_id') or 'dynamic_agent_client'
        params={'client_id':client,'ext_agent_host_id':host,'response_type':'code','redirect_uri':uri,'scope':SCOPES,'resource':RESOURCE,'state':state,'nonce':nonce,'code_challenge_method':'S256','code_challenge':challenge(verifier)}
        if client=='dynamic_agent_client':params['agent_name_hint']='ASO2'
        url=ISSUER+'/api/accounts/authorize?'+urllib.parse.urlencode(params)
        if os.name=='nt':
            if not webbrowser.open(url):raise SessionError('Không mở được trình duyệt mặc định.')
        else:subprocess.run(['/usr/bin/open',url],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        deadline=time.monotonic()+600
        while not result and time.monotonic()<deadline:server.handle_request()
    if not result.get('code') or result.get('error'):raise SessionError('Đăng nhập chưa hoàn thành hoặc đã bị từ chối.')
    issued=result.get('client_id',client)
    if not isinstance(issued,str) or not issued.startswith('oaiapp_') or (client!='dynamic_agent_client' and client!=issued):raise SessionError('Không xác minh được đăng ký ứng dụng.')
    response=request(TOKEN,{'grant_type':'authorization_code','client_id':issued,'code':result['code'],'code_verifier':verifier,'redirect_uri':uri,'resource':RESOURCE})
    id_token=response.get('id_token')
    if not isinstance(id_token,str):raise SessionError('Thiếu xác nhận danh tính.')
    header=jwt.get_unverified_header(id_token)
    if header.get('alg')!='RS256' or not isinstance(header.get('kid'),str):raise SessionError('Chữ ký xác nhận không hợp lệ.')
    jwks=request(ISSUER+'/.well-known/jwks.json')
    keys=[k for k in jwks.get('keys',[]) if k.get('kid')==header['kid'] and k.get('kty')=='RSA']
    if len(keys)!=1:raise SessionError('Không xác minh được chữ ký.')
    claims=jwt.decode(id_token,jwt.PyJWK.from_dict(keys[0]).key,algorithms=['RS256'],issuer=ISSUER,audience=issued,options={'require':['sub','exp','iat','nonce']},leeway=5)
    if claims.get('nonce')!=nonce or not claims.get('sub') or (old.get('subject') and old['subject']!=claims['sub']):raise SessionError('Danh tính không khớp.')
    record=token_record(response,{'client_id':issued,'subject':claims['sub'],'email':claims.get('email',''),'id_token':id_token})
    with locked(root):save(root,'chatgpt-session.json',record)
    return {'email':record['email']}
def access(root,client=None):
    with locked(root):
        d=read(root)
        if not valid_grant(d) or (client is not None and client!=d['client_id']):raise SessionError('Cần đăng nhập ChatGPT trong Cài đặt.')
        if d.get('expires_at',0)<=time.time()+90:
            try:
                response=request(TOKEN,{'grant_type':'refresh_token','client_id':d['client_id'],'refresh_token':d['refresh_token'],'resource':RESOURCE})
                d=token_record(response,d);save(root,'chatgpt-session.json',d)
            except Exception:raise SessionError('Không làm mới được phiên ChatGPT. Đăng nhập lại.') from None
        return d['access_token']
def models(root):
    d=request(RESOURCE+'/models',token=access(root))
    rows=d.get('models')
    if not isinstance(rows,list):raise SessionError('Không nhận được danh sách model của gói ChatGPT.')
    return [{'id':x['slug'],'name':str(x.get('display_name') or x['slug'])[:100]} for x in rows if isinstance(x,dict) and x.get('visibility')=='list' and isinstance(x.get('slug'),str)]
def logout(root):
    confirmed=False
    with locked(root):
        d=read(root)
        try:
            discovery=request(ISSUER+'/.well-known/openid-configuration')
            endpoint=discovery.get('revocation_endpoint','')
            if urllib.parse.urlsplit(endpoint).scheme=='https' and urllib.parse.urlsplit(endpoint).netloc=='auth.openai.com' and d.get('refresh_token'):
                request(endpoint,{'token':d['refresh_token'],'token_type_hint':'refresh_token','client_id':d['client_id']});confirmed=True
        except Exception:pass
        save(root,'chatgpt-session.json',{k:d[k] for k in ('client_id','subject','email') if k in d})
    return {'revoked':confirmed}
def cli(root,action):
    try:
        if action=='login':result=sign_in(root)
        elif action=='models':result={'models':models(root),'email':read(root).get('email','')}
        elif action=='logout':result=logout(root)
        else:raise SessionError('Lệnh không hợp lệ.')
        print(json.dumps(dict(result,ok=True),ensure_ascii=False))
    except SessionError as ex:print(json.dumps({'ok':False,'message':str(ex)},ensure_ascii=False))
    except Exception:print(json.dumps({'ok':False,'message':'Không hoàn thành kết nối ChatGPT. Kiểm tra tài khoản và thử lại.'},ensure_ascii=False))
def selftest():
    assert challenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk')=='E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM'
    assert not valid_grant({'scopes':['openid'],'client_id':'x','access_token':'x'})
    if os.name=='nt':
        with tempfile.TemporaryDirectory() as temp:
            root=pathlib.Path(temp);record={'access_token':'synthetic-test-secret','client_id':'oaiapp_test'}
            with locked(root):save(root,'chatgpt-session.json',record)
            assert read(root)==record and not (root/'chatgpt-session.json').exists()
            assert b'synthetic-test-secret' not in (root/'chatgpt-session.dpapi').read_bytes()
    print('ASO2_CHATGPT_OAUTH_CONTRACT_PASS',flush=True)
