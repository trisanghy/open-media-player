#!/usr/bin/env python3
"""OMP field reproduction v1.0: no benchmark IPC, no build, no forced quit."""
import argparse, hashlib, json, os, pathlib, re, subprocess as sp, sys, tempfile, time
VERSION='1.0.0'
P=pathlib.Path
FIXTURE='portrait-mp4-h264.mp4'
FIELDS=('uptime','clock','running','native','cpu','frames','track','visible','demand','pending','suspended','seek','recovery')

def samples(text):
    out=[]
    for line in text.splitlines():
        if 'OMP_FIELD_TRACE sample ' not in line: continue
        try:
            row={k:float(v) for k,v in re.findall(r'([a-z][a-z0-9_]*)=(-?[0-9]+(?:\.[0-9]+)?)',line.split('OMP_FIELD_TRACE sample ',1)[1])}
            if all(k in row for k in FIELDS): out.append(row)
        except ValueError: continue
    return out

def detect(rows):
    """Consecutive eligible samples only; native vout is not pixel evidence."""
    if not rows: return None
    b=rows[-1]
    if not b['running'] or not b['visible'] or not b['demand'] or b['pending'] or b['suspended'] or b['seek'] or b['track']<0: return None
    for reason in ('native_output_absent','clock_stalled'):
        tail=[]
        for x in reversed(rows):
            if not x['running'] or not x['visible'] or not x['demand'] or x['pending'] or x['suspended'] or x['seek'] or x['track']<0 or x['recovery']!=b['recovery']: break
            if tail and (tail[-1]['uptime']-x['uptime']>1.5 or tail[-1]['uptime']<=x['uptime']): break
            if reason=='native_output_absent' and (x['cpu'] or x['native']): break
            if reason=='clock_stalled' and abs(b['clock']-x['clock'])>.05: break
            tail.append(x)
        if len(tail)>=4 and b['uptime']-tail[-1]['uptime']>=2:
            if reason=='native_output_absent' or b['clock']>0: return reason
    return None

def selftest():
    def row(t,clock,**kw):
        return dict(uptime=t,clock=clock,running=1,native=1,cpu=0,frames=0,track=0,visible=1,demand=1,pending=0,suspended=0,seek=0,recovery=0,**{}) | kw
    assert detect([row(i*.5,3+i*.5) for i in range(6)]) is None
    assert detect([row(i*.5,3) for i in range(6)])=='clock_stalled'
    assert detect([row(i*.5,i*.5,native=0) for i in range(6)])=='native_output_absent'
    assert detect([row(i*.5,3,native=0,seek=1) for i in range(6)]) is None
    assert detect([row(i*2,3,native=0) for i in range(6)]) is None
    assert detect([row(i*.5,0) for i in range(6)]) is None
    assert samples('junk\nOMP_FIELD_TRACE sample '+' '.join(f'{k}={v}' for k,v in row(1,2).items()))==[row(1,2)]
    extra=row(1,2,nat_sub=1,nat_w=360,nat_h=640,nat_win=1,win_vis=1)
    assert samples('OMP_FIELD_TRACE sample '+' '.join(f'{k}={v}' for k,v in extra.items()))==[extra]
    print('OMP_BLACKSCREEN_AB_SELFTEST_OK')

def run(a):
    if sys.platform!='darwin': raise SystemExit('BLOCKED: macOS required; use --self-test on CI.')
    if a.arm!='baseline' and not a.allow_full_display: raise SystemExit('BLOCKED: recording captures main display; close private content and pass --allow-full-display.')
    if a.arm=='trigger' and not a.trace: raise SystemExit('BLOCKED: trigger arm needs --trace and a trace-enabled OMP build.')
    if a.arm=='baseline' and a.seek: raise SystemExit('BLOCKED: keep baseline untouched; use a recording arm for seek.')
    home=P.home(); app=home/'Applications/Open Media Player.app'; exe=app/'Contents/MacOS/OpenMediaPlayer'
    fixture=home/'Library/Caches/org.openprojects.mediaplayer.preview/video-fixtures-v1'/FIXTURE
    if not exe.is_file() or not fixture.is_file() or fixture.is_symlink(): raise SystemExit('BLOCKED: installed OMP or known synthetic fixture missing.')
    if sp.run(['/usr/bin/pgrep','-x','OpenMediaPlayer'],capture_output=True).returncode==0: raise SystemExit('BLOCKED: quit OMP normally before each independent arm.')
    root=P(tempfile.mkdtemp(prefix='OMP-BlackScreen-',dir=home/'Desktop')); os.chmod(root,0o700)
    report=root/'report.json'; trace=root/'trace.log'; movie=root/'evidence.mov'
    info={'version':VERSION,'arm':a.arm,'trace_enabled':a.trace,'benchmark_ipc':False,'build':False,'fixture':FIXTURE,'fixture_sha256':hashlib.sha256(fixture.read_bytes()).hexdigest(),'events':[],'capture_local_only':True,'pixel_verdict':'UNVERIFIED','notes':'Capture start is command invocation, not compositor start. Native vout/clock do not prove visible pixels.'}
    for k,name in [('CFBundleShortVersionString','app_version'),('OMPSourceSHA','app_sha')]:
        info[name]=sp.run(['/usr/libexec/PlistBuddy','-c','Print '+k,str(app/'Contents/Info.plist')],capture_output=True,text=True).stdout.strip() or 'unknown'
    start=time.monotonic(); recorder=None; logger=None; stream=None; seek_done=False; captured_at=None
    def event(name,**fields):
        x=dict(event=name,t_s=round(time.monotonic()-start,3),**fields);info['events'].append(x);print(json.dumps(x),flush=True)
    def capture(reason):
        nonlocal recorder,captured_at
        if recorder is not None:return
        event('capture_requested',reason=reason);captured_at=time.monotonic()
        recorder=sp.Popen(['/usr/sbin/screencapture','-v','-V','15','-D','1',str(movie)])
    try:
        if a.trace:
            stream=trace.open('w');logger=sp.Popen(['/usr/bin/log','stream','--style','compact','--level','info','--predicate','process == "OpenMediaPlayer" AND eventMessage CONTAINS "OMP_FIELD_TRACE"'],stdout=stream,stderr=sp.STDOUT);time.sleep(.7)
        if a.arm=='before':capture('scheduled_before_open');time.sleep(2)
        event('normal_open_requested');cmd=['/usr/bin/open','-a',str(app),str(fixture)]
        if a.trace:cmd+=['--args','--omp-field-trace']
        sp.run(cmd,check=True,timeout=10);opened=time.monotonic();event('normal_open_returned')
        while time.monotonic()-opened<30:
            t=time.monotonic()-opened
            if a.arm=='after' and t>=8:capture('scheduled_after_open_not_failure_proof')
            if a.arm=='trigger' and recorder is None and trace.exists():
                reason=detect(samples(trace.read_text(errors='replace')))
                if reason:capture(reason)
            if a.seek and captured_at is not None and not seek_done and time.monotonic()-captured_at>=6:
                seek_done=True
                # Target only the verified frontmost OMP; never type into another app.
                script='tell application "System Events"\nif bundle identifier of first application process whose frontmost is true is not "org.openprojects.mediaplayer.preview" then error "OMP not frontmost"\nkey code 124\nend tell'
                event('seek_key_requested');q=sp.run(['/usr/bin/osascript','-e',script],capture_output=True,timeout=6);event('seek_key_returned',rc=q.returncode)
            if recorder is not None and recorder.poll() is not None:break
            time.sleep(.25)
        if recorder is not None:
            try:info['recorder_rc']=recorder.wait(timeout=18)
            except sp.TimeoutExpired:info['recorder_rc']='timeout'
    except (OSError,sp.SubprocessError) as e: info['error']=type(e).__name__
    finally:
        for p in (recorder,logger):
            if p is not None and p.poll() is None:
                p.terminate()
                try:p.wait(timeout=4)
                except sp.TimeoutExpired:p.kill();p.wait()
        if stream:stream.close()
        if trace.exists():
            rows=samples(trace.read_text(errors='replace'));info['trace_sample_count']=len(rows);info['last_signal']=detect(rows)
        info['video_collected']=bool(info.get('recorder_rc')==0 and movie.is_file() and movie.stat().st_size>0)
        if info['video_collected']:info['video_bytes']=movie.stat().st_size
        report.write_text(json.dumps(info,indent=2)+'\n');print('OUTPUT:',root,flush=True)
    if a.arm=='trigger' and not info.get('trace_sample_count'):print('BLOCKED: no field trace samples; cannot classify trigger.',flush=True);return 2
    return 1 if info.get('error') or (recorder is not None and not info['video_collected']) else 0

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--version',action='version',version=VERSION);p.add_argument('--self-test',action='store_true');p.add_argument('--arm',choices=['baseline','before','after','trigger'],default='baseline');p.add_argument('--trace',action='store_true');p.add_argument('--seek',action='store_true');p.add_argument('--allow-full-display',action='store_true');a=p.parse_args()
    if a.self_test:selftest()
    else:sys.exit(run(a))
