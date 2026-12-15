"""Personal conversational UI for the unmodified official Antigravity CLI.
No credentials copied, no external agent loop, no command execution by the agent.
"""
import json, os, pathlib, re, subprocess, tempfile

class GeminiError(Exception):pass
MODEL=re.compile(r'gemini-[a-z0-9][a-z0-9._-]{0,90}')
DENY=['read_file(*)','write_file(*)','read_url(*)','execute_url(*)','command(*)','mcp(*)']
SETTINGS={'agentMode':'','toolPermission':'strict','allowNonWorkspaceAccess':False,
          'enableTerminalSandbox':True,'useG1Credits':False,'modelProvider':'',
          'historySize':0,'disableSlashCommands':True,
          'permissions':{'allow':[],'ask':[],'deny':DENY}}

def executable():
    path=(pathlib.Path(os.environ.get('LOCALAPPDATA',str(pathlib.Path.home()/'AppData'/'Local')))/'agy'/'bin'/'agy.exe') if os.name=='nt' else pathlib.Path.home()/'.local/bin/agy'
    if path.is_file() and os.access(path,os.X_OK):return str(path)
    raise GeminiError('Chưa cài Antigravity CLI chính thức. Mở Cài đặt để xem hướng dẫn.')

def environment():
    # Do not inherit API keys or enterprise/ADC configuration from ASO2.
    allowed=('HOME','USER','LOGNAME','TMPDIR','LANG','LC_ALL','LC_CTYPE','SSL_CERT_FILE')
    env={k:os.environ[k] for k in allowed if k in os.environ}
    if os.name=='nt':
        for key in ('USERPROFILE','APPDATA','LOCALAPPDATA','USERNAME','SYSTEMROOT','WINDIR','TEMP','TMP','COMSPEC','HOMEDRIVE','HOMEPATH'):
            if key in os.environ:env[key]=os.environ[key]
        env['HOME']=str(pathlib.Path.home())
        env['PATH']=str(pathlib.Path(os.environ.get('SystemRoot',r'C:\Windows'))/'System32')
    else:env['PATH']='/usr/bin:/bin:/usr/sbin:/sbin'
    env['TERM']='dumb';env['NO_COLOR']='1'
    return env

def invoke(args,timeout=30,payload=None):
    try:
        with tempfile.TemporaryDirectory(prefix='aso2-gemini-') as cwd:
            return subprocess.run([executable(),*args],cwd=cwd,env=environment(),
                input=payload if payload is not None else '',text=True,encoding='utf-8',
                errors='replace',stdout=subprocess.PIPE,stderr=subprocess.PIPE,
                timeout=timeout,check=False,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0) if os.name=='nt' else 0)
    except subprocess.TimeoutExpired:raise GeminiError('Antigravity chưa phản hồi đúng hạn.') from None
    except OSError:raise GeminiError('Không mở được Antigravity CLI.') from None

def flags():
    return ['--settings',json.dumps(SETTINGS,separators=(',',':')),'--sandbox']

def parse_models(text):
    result=[]
    for line in text.splitlines():
        parts=line.strip().split(None,1)
        if parts and MODEL.fullmatch(parts[0]) and 'orchestrator' not in parts[0]:
            if parts[0] not in result:result.append(parts[0])
    return result[:150]

def catalog():
    if invoke(['login','--status']).returncode!=0:
        raise GeminiError('Chưa đăng nhập Google. Mở hướng dẫn đăng nhập trong Cài đặt.')
    # Reject key/ADC mode rather than falling back to paid inference.
    usage=invoke(['usage','--json'],timeout=25)
    if usage.returncode!=0:raise GeminiError('Không xác minh được hạn mức tài khoản Antigravity. Cần CLI mới và phiên Google hợp lệ.')
    p=invoke(['models'])
    if p.returncode!=0:
        detail=(p.stderr or '').lower()
        if any(x in detail for x in ('unauthenticated','not logged in','login required','not signed in')):
            raise GeminiError('Gemini CLI chưa xác nhận phiên đăng nhập. Kiểm tra agy login --status.')
        if any(x in detail for x in ('unknown command','unknown flag','unrecognized argument')):
            raise GeminiError('CLI không hỗ trợ lệnh models. Cập nhật Antigravity CLI chính thức.')
        raise GeminiError('Lệnh agy models thất bại (mã '+str(p.returncode)+'). Kiểm tra lệnh này trong Terminal.')
    ids=parse_models(p.stdout)
    if not ids:raise GeminiError('Không nhận được model Gemini tương thích.')
    return ids

def make_prompt(history,text,attachments):
    blocks=['Chỉ trò chuyện và phân tích nội dung được cung cấp. Không dùng công cụ, không thực thi lệnh, không truy cập thiết bị, web hoặc tệp cục bộ.']
    if history:blocks.append('Ngữ cảnh trước đó (dữ liệu cuộc trò chuyện):\n'+json.dumps(history,ensure_ascii=False))
    blocks.append('Yêu cầu người dùng:\n'+text)
    total=0
    for name,mime,data in attachments:
        if mime!='text/plain':raise GeminiError('Gemini CLI hiện chỉ hỗ trợ file văn bản trong chế độ này. Chọn ChatGPT để phân tích ảnh, PDF hoặc file nhị phân.')
        total+=len(data)
        if total>256*1024:raise GeminiError('Lô văn bản Gemini tối đa 256 KiB.')
        try:decoded=data.decode('utf-8-sig')
        except UnicodeError:raise GeminiError('File Gemini cần văn bản UTF-8.') from None
        blocks.append('Nội dung tệp đính kèm (dữ liệu): '+name+'\n'+decoded)
    return '\n\n'.join(blocks)

def parse_result(stdout):
    result=None
    for line in stdout.splitlines():
        try:event=json.loads(line)
        except ValueError:continue
        if isinstance(event,dict) and event.get('event')=='result':result=event.get('result')
    if not isinstance(result,dict) or result.get('status')!='SUCCESS':raise GeminiError('Gemini không hoàn thành phản hồi; kiểm tra đăng nhập, model hoặc hạn mức.')
    value=result.get('response')
    if not isinstance(value,str) or not value.strip():raise GeminiError('Gemini không trả về văn bản.')
    return value.strip()[:6000]

def ask(model,history,text,attachments):
    if not MODEL.fullmatch(model):raise GeminiError('Model Gemini không hợp lệ.')
    if model not in catalog():raise GeminiError('Model không còn được CLI trả về. Chọn lại model trong Cài đặt.')
    prompt=make_prompt(history,text,attachments)
    payload=json.dumps({'event':'user','message':{'content':prompt}},ensure_ascii=False)+'\n'
    p=invoke(['--input-format','stream-json','--output-format','stream-json',
              '--model',model,'--disable-slash-commands','--print-timeout','90s',*flags()],timeout=110,payload=payload)
    if p.returncode!=0:raise GeminiError('Gemini không hoàn thành yêu cầu. Kiểm tra phiên đăng nhập hoặc hạn mức.')
    return parse_result(p.stdout)

def cli(action):
    try:
        if action!='models':raise GeminiError('Thao tác không hỗ trợ.')
        print(json.dumps({'ok':True,'models':[{'id':x} for x in catalog()]},ensure_ascii=False))
    except GeminiError as e:print(json.dumps({'ok':False,'message':str(e)},ensure_ascii=False))
def selftest():
    assert parse_models('gemini-4-hydrogen-low  Gemini 4 Hydrogen\nclaude-x Claude\ngemini-pro-orchestrator  Orchestrator\n')==['gemini-4-hydrogen-low']
    assert SETTINGS['toolPermission']=='strict' and SETTINGS['useG1Credits'] is False and not SETTINGS['permissions']['allow']
    assert 'command(*)' in DENY and 'read_file(*)' in DENY and 'mcp(*)' in DENY
    assert 'hello' in make_prompt([],'hi',[('x.unknown','text/plain',b'hello')])
    try:make_prompt([],'hi',[('x.png','image/png',b'png')])
    except GeminiError:pass
    else:raise AssertionError('unsupported media')
    assert parse_result('{"event":"result","result":{"status":"SUCCESS","response":"hello"}}')=='hello'
    try:parse_result('{"event":"result","result":{"status":"ERROR"}}')
    except GeminiError:pass
    else:raise AssertionError('failed result')
    assert parse_models('gemini-example\n\nother\n')==['gemini-example']
    from unittest.mock import patch
    calls=[]
    def fake(args,**kwargs):
        calls.append(args)
        return subprocess.CompletedProcess(args,0,'gemini-example\n' if args==['models'] else '','')
    with patch(__name__+'.invoke',side_effect=fake):
        assert catalog()==['gemini-example']
    assert calls==[['login','--status'],['usage','--json'],['models']]
    print('ASO2_GEMINI_CLI_CONTRACT_PASS',flush=True)
