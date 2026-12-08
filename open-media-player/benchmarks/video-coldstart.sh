#!/bin/bash
# OMP_VIDEO_COLDSTART_PROTOCOL=2
set -eu
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
for x in python3 ffmpeg ffprobe; do
  command -v "$x" >/dev/null || { echo "VIDEO_BLOCKED missing=$x (Homebrew: brew install python ffmpeg)"; exit 2; }
done
exec python3 - "$@" <<'PY'
import collections, json, os, pathlib, signal, statistics, subprocess as s, sys, tempfile, time
P=pathlib.Path
app=P(sys.argv[1]).resolve(); root=P(sys.argv[2]); root.mkdir(exist_ok=True)
superseded=P(sys.argv[3]); repeats=int(os.environ.get('OMP_VIDEO_REPEATS','3'))
if not 1<=repeats<=20: sys.exit('VIDEO_INVALID repeats')
bundle='org.openprojects.mediaplayer.preview'
helper=root/'probe'; source=root/'probe.swift'
source.write_text(r'''
import AppKit
import CoreGraphics
import ImageIO
let a=CommandLine.arguments
switch a[1] {
case "pids":
 for x in NSRunningApplication.runningApplications(withBundleIdentifier:a[2]) where !x.isTerminated { print(x.processIdentifier) }
case "path":
 if let p=Int32(a[2]),let x=NSRunningApplication(processIdentifier:p),let u=x.bundleURL {print(u.resolvingSymlinksInPath().path)}
case "quit":
 if let p=Int32(a[2]),let x=NSRunningApplication(processIdentifier:p){_=x.terminate()}
case "window", "pipwindow":
 let pid=Int(a[2])!
 let pip=a[1]=="pipwindow"
 let all=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
 let wins=all.filter{($0[kCGWindowOwnerPID as String] as? Int)==pid && (pip ? (($0[kCGWindowLayer as String] as? Int) ?? 0)>0 : ($0[kCGWindowLayer as String] as? Int)==0)}.compactMap { w -> (Int,Double)? in
 guard let id=w[kCGWindowNumber as String] as? Int,let b=w[kCGWindowBounds as String] as? [String:Any],let width=b["Width"] as? Double,let height=b["Height"] as? Double,width >= (pip ? 80 : 300),height >= (pip ? 80 : 200) else{return nil};return(id,width*height)
 };if let w=wins.max(by:{$0.1<$1.1}){print(w.0)}
case "permission":print(CGPreflightScreenCaptureAccess() ? "yes":"no")
case "pixels":
 guard let src=CGImageSourceCreateWithURL(URL(fileURLWithPath:a[2]) as CFURL,nil),let im=CGImageSourceCreateImageAtIndex(src,0,nil) else{exit(2)}
 let w=160,h=100;var pix=[UInt8](repeating:0,count:w*h*4)
 let ok=pix.withUnsafeMutableBytes { ptr -> Bool in
 guard let c=CGContext(data:ptr.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
 c.interpolationQuality = .none;c.draw(im,in:CGRect(x:0,y:0,width:w,height:h));return true
 };if !ok{exit(2)};var mag=0,green=0
 for i in stride(from:0,to:pix.count,by:4){let r=Int(pix[i]),g=Int(pix[i+1]),b=Int(pix[i+2]);if r>140 && b>140 && g<110 && r-g>75 && b-g>75{mag+=1};if g>140 && r<110 && b<110 && g-r>75 && g-b>75{green+=1}}
 print("\(Double(mag)/Double(w*h)) \(Double(green)/Double(w*h))")
default:exit(2)
}
''')
def run(cmd,**kw):return s.run([str(x) for x in cmd],**kw)
def out(cmd,timeout=4):
 try:
  r=run(cmd,capture_output=True,text=True,timeout=timeout);return r.stdout.strip() if r.returncode==0 else ''
 except (s.TimeoutExpired,OSError):return ''
def check():
 if superseded.exists():raise SystemExit(44)
def interrupted(*_):raise SystemExit(130)
signal.signal(signal.SIGTERM,interrupted);signal.signal(signal.SIGINT,interrupted)
run(['xcrun','swiftc','-O',source,'-o',helper],check=True)
permission=out([helper,'permission'])=='yes'
if not permission:print('VIDEO_WARNING screen_capture_permission_missing; no visible-frame PASS without pixels',flush=True)
def pids():return [int(x) for x in out([helper,'pids',bundle]).split() if x.isdigit()]
def quit_all():
 for pid in pids():
  if out([helper,'path',pid])!=str(app):raise RuntimeError('unexpected OMP bundle; not closed')
  run([helper,'quit',pid],timeout=5)
 for _ in range(40):
  if not pids():return True
  time.sleep(.2)
 return False
formats=[('mp4-h264','mp4','libx264','yuv420p'),('mov-h264','mov','libx264','yuv420p'),('mkv-hevc','mkv','libx265','yuv420p'),('mp4-hevc10','mp4','libx265','yuv420p10le'),('webm-vp9','webm','libvpx-vp9','yuv420p'),('mkv-av1','mkv','libaom-av1','yuv420p'),('avi-mpeg4','avi','mpeg4','yuv420p'),('ts-h264','ts','libx264','yuv420p'),('m2ts-h264','m2ts','libx264','yuv420p'),('mpg-mpeg2','mpg','mpeg2video','yuv420p'),('flv-h264','flv','libx264','yuv420p'),('wmv-wmv2','wmv','wmv2','yuv420p'),('m4v-h264','m4v','libx264','yuv420p'),('mov-prores','mov','prores_ks','yuv422p10le'),('3gp-h264','3gp','libx264','yuv420p'),('ogv-theora','ogv','libtheora','yuv420p')]
formats += [('portrait-mp4-h264','mp4','libx264','yuv420p'),('portrait-mov-hevc','mov','libx265','yuv420p'),('portrait-mp4-hevc10','mp4','libx265','yuv420p10le'),('portrait-webm-vp9','webm','libvpx-vp9','yuv420p'),('portrait-mkv-av1','mkv','libaom-av1','yuv420p'),('rotated-mov-h264','mov','libx264','yuv420p')]
formats.sort(key=lambda x: 0 if x[0].startswith(('portrait-','rotated-')) else 1 if x[0]=='mp4-h264' else 2)
files=[]; skipped=[]; rows=[]; piprows=[]
for i,(name,ext,codec,pix) in enumerate(formats):
 check(); print('OMP_PROGRESS %d Chuẩn bị video mẫu %s (%d/%d)'%(41+i*8//len(formats),name,i+1,len(formats)),flush=True)
 f=root/(name+'.'+ext)
 portrait=name.startswith('portrait-'); dims='360x640' if portrait else '640x360'; split='180' if portrait else '320'; height='640' if portrait else '360'
 cmd=['ffmpeg','-hide_banner','-loglevel','error','-y','-f','lavfi','-i','color=c=magenta:s='+dims+':r=24:d=40','-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-vf','drawbox=x='+split+':y=0:w='+split+':h='+height+':color=lime:t=fill','-t','40','-c:v',codec,'-pix_fmt',pix,'-threads','2','-c:a',{'webm':'libopus','ogv':'libvorbis','wmv':'wmav2','avi':'libmp3lame','mpg':'mp2'}.get(ext,'aac'),'-b:a','96k']
 if codec=='libx264':cmd+=['-preset','ultrafast']
 if codec=='libx265':cmd+=['-preset','ultrafast','-x265-params','pools=2:frame-threads=2']
 if codec=='libaom-av1':cmd+=['-cpu-used','8','-row-mt','1']
 if codec=='libvpx-vp9':cmd+=['-deadline','realtime','-cpu-used','6']
 if ext=='m4v':cmd+=['-f','mp4']
 try:
  r=run(cmd+[f],capture_output=True,timeout=180)
  if r.returncode or not f.is_file() or not f.stat().st_size:raise ValueError('encoding_failed')
  if name.startswith('rotated-'):
   rotated=root/'rotate-temp.mov'
   run(['ffmpeg','-hide_banner','-loglevel','error','-y','-i',f,'-c','copy','-metadata:s:v:0','rotate=90',rotated],check=True,timeout=45);rotated.replace(f)
  probe=out(['ffprobe','-v','error','-show_streams','-of','json',f])
  if name.startswith('rotated-') and not any(abs(float(x.get('rotation',0)))==90 for y in json.loads(probe or '{}').get('streams',[]) for x in y.get('side_data_list',[])):raise ValueError('rotation_metadata_missing')
  if not probe:raise ValueError('probe_failed')
  files.append((name,f));(root/(name+'.json')).write_text(probe)
 except (ValueError,s.TimeoutExpired,s.CalledProcessError,OSError) as e:skipped.append({'format':name,'reason':str(e)})
def status(d):
 resp=d/'response.json'; req=d/'request'; r=None
 if resp.exists():
  try:r=json.loads(resp.read_text());resp.unlink()
  except (ValueError,OSError):pass
 if not req.exists():
  tmp=d/'request.tmp';tmp.write_text('status\n');tmp.replace(req)
 return r
def pip_test(d,td,pid,name,mode,rep):
 def alive():return pid in pids()
 def request_action(action):
  deadline=time.monotonic()+7
  while (d/'request').exists():
   check()
   if not alive():raise RuntimeError('process_exited')
   if time.monotonic()>deadline:raise TimeoutError('previous_request_stalled')
   time.sleep(.05)
  (d/'response.json').unlink(missing_ok=True)
  tmp=d/'request.tmp';tmp.write_text(action+'\n');tmp.replace(d/'request')
  while time.monotonic()<deadline:
   check()
   if not alive():raise RuntimeError('process_exited')
   f=d/'response.json'
   if f.exists():
    try:
     v=json.loads(f.read_text());f.unlink()
     if v.get('command')==action:return v
    except (ValueError,OSError):pass
   time.sleep(.08)
  raise TimeoutError(action+'_timeout')
 def visible(which,cycle):
  start=time.monotonic(); samples=[]; dims=None
  while time.monotonic()-start<4:
   check()
   if not alive():raise RuntimeError('process_exited')
   wid=out([helper,which,pid])
   if wid:
    png=td/('pip-%d-%s.png'%(cycle,which))
    png.unlink(missing_ok=True)
    try:
     q=run(['/usr/sbin/screencapture','-x','-o','-l',wid,png],capture_output=True,timeout=2)
     if q.returncode==0 and png.exists():
      p=out([helper,'pixels',png]).split()
      if len(p)==2:
       samples.append([float(x) for x in p])
       if min(samples[-1])>.045:return True,time.monotonic()-start,samples
    except (OSError,ValueError,s.TimeoutExpired):pass
   time.sleep(.15)
  return False,None,samples
 for cycle in range(1,4):
  row={'format':name,'scenario':mode,'repeat':rep,'cycle':cycle,'result':'INCONCLUSIVE'}
  try:
   pre=request_action('status');row['clock_before']=pre.get('elapsed')
   row['phase']='enter';t=time.monotonic();v=request_action('video_pip_enter');row['enter_s']=time.monotonic()-t;row['enter_state']=v
   if v.get('result')!='ok' or not v.get('pip'):row['result']='PIP_ENTER_FAILED';raise ValueError('enter_not_verified')
   row['phase']='pip_frame';ok,delay,pix=visible('pipwindow',cycle);row.update(pip_visible=ok,pip_frame_s=delay,pip_pixels=pix)
   row['phase']='exit';t=time.monotonic();v=request_action('video_pip_exit');row['exit_s']=time.monotonic()-t;row['exit_state']=v
   if v.get('result')!='ok' or v.get('pip'):row['result']='PIP_EXIT_FAILED';raise ValueError('exit_not_verified')
   row['phase']='main_frame';back,delay,pix=visible('window',cycle);row.update(main_visible=back,main_frame_s=delay,main_pixels=pix)
   post=request_action('status');row['clock_after']=post.get('elapsed')
   advance=float(post.get('elapsed') or 0)-float(pre.get('elapsed') or 0);row['clock_advance_s']=advance
   row['result']='INCONCLUSIVE' if not permission else 'PIP_BLACK' if not ok else 'MAIN_BLACK' if not back else 'PLAYBACK_STALLED' if advance<.25 or not post.get('playing') else 'PASS'
   row['phase']='done'
  except Exception as e:
   row['error']=str(e)[:160]
   if not alive():row['result']='CRASH'
   elif row['result']=='INCONCLUSIVE' and isinstance(e,TimeoutError):row['result']='PIP_TIMEOUT'
  piprows.append(row);print('VIDEO_PIP '+json.dumps(row,ensure_ascii=False),flush=True)
  (root/'pip-results.json').write_text(json.dumps(piprows,indent=2))
  if row['result'] not in ('PASS','INCONCLUSIVE'):break
 return
def crash_evidence(pid):
 if not pid:return {'status':'no_pid'}
 roots=[P.home()/'Library/Logs/DiagnosticReports',P('/Library/Logs/DiagnosticReports')]
 deadline=time.monotonic()+6
 while time.monotonic()<deadline:
  check()
  for base in roots:
   try: paths=sorted(base.glob('OpenMediaPlayer*.ips'),key=lambda p:p.stat().st_mtime,reverse=True)[:5]
   except OSError:continue
   for p in paths:
    try:
     if time.time()-p.stat().st_mtime>180 or p.stat().st_size>8_000_000:continue
     raw=p.read_text(errors='replace');dec=json.JSONDecoder();meta,end=dec.raw_decode(raw.lstrip());body,_=dec.raw_decode(raw.lstrip()[end:].lstrip())
     if int(body.get('pid',-1))!=pid:continue
     threads=body.get('threads',[]);fault=body.get('faultingThread',-1)
     frames=threads[fault].get('frames',[])[:12] if isinstance(fault,int) and 0<=fault<len(threads) else []
     images=body.get('usedImages',[])
     safe=[]
     for frame in frames:
      idx=frame.get('imageIndex',-1);im=images[idx].get('name','') if isinstance(idx,int) and 0<=idx<len(images) else ''
      safe.append({'image':str(im).rsplit('/',1)[-1][:100],'symbol':str(frame.get('symbol',''))[:240],'offset':frame.get('imageOffset')})
     exc=body.get('exception',{});term=body.get('termination',{})
     return {'status':'found','exception':{k:exc.get(k) for k in ('type','signal','codes')},'termination':{k:term.get(k) for k in ('namespace','code')},'frames':safe}
    except (ValueError,OSError,TypeError,IndexError):continue
  time.sleep(.5)
 return {'status':'report_not_available'}
def trial(name,f,mode,rep):
 check()
 if not quit_all():raise RuntimeError('OMP did not terminate')
 td=root/('%s-%s-%02d'%(name,mode,rep));td.mkdir()
 first=first_play=first_vout=first_window=None;opened=None;pixel_count=after_count=black_count=0;maxclock=0.;last={};samples=[];pid=None;proc=None;err=None
 with tempfile.TemporaryDirectory(prefix='OMP-Benchmark-') as raw:
  d=P(raw);os.chmod(d,0o700);t0=time.monotonic()
  try:
   if mode=='cold_document':
    opened=t0
    run(['/usr/bin/open','-n','-a',app,f,'--args','--omp-benchmark-dir',d],check=True,timeout=10)
   else:
    with (td/'stdout.log').open('wb') as stream:proc=s.Popen([str(app/'Contents/MacOS/OpenMediaPlayer'),'--omp-benchmark-dir',str(d)],stdout=stream,stderr=s.STDOUT)
   while time.monotonic()-t0<30:
    check(); ps=pids()
    if len(ps)>1:raise RuntimeError('multiple_processes')
    if ps:
     pid=ps[0]
     if out([helper,'path',pid])!=str(app):raise RuntimeError('unexpected_app')
    elif pid is not None:raise RuntimeError('process_exited')
    elif proc is not None and proc.poll() is not None:
     pid=proc.pid;raise RuntimeError('process_exited_before_window')
    win=out([helper,'window',pid]) if pid else ''
    if win and first_window is None:first_window=time.monotonic()-t0
    if win and opened is None:
     opened=time.monotonic();run(['/usr/bin/open','-a',app,f],check=True,timeout=10)
    st=status(d)
    if st and opened is not None and st.get('extension','').lower()==f.suffix[1:].lower():
     last=st;elapsed=time.monotonic()-opened
     if st.get('playing'):
      maxclock=max(maxclock,float(st.get('elapsed',0) or 0))
      if first_play is None:first_play=elapsed
     if st.get('videoOutput') and first_vout is None:first_vout=elapsed
    if opened is not None and win:
     png=td/'sample.png';before=time.monotonic()-opened;pair=None
     try:
      png.unlink(missing_ok=True)
      capture=run(['/usr/sbin/screencapture','-x','-o','-l',win,png],capture_output=True,timeout=3)
      if not capture.returncode and png.exists():
       values=out([helper,'pixels',png]).split()
       if len(values)==2:pair=tuple(map(float,values))
     except (ValueError,OSError,s.TimeoutExpired):pass
     after=time.monotonic()-opened
     if pair is not None:
      pixel_count+=1;visible=pair[0]>.045 and pair[1]>.045
      if first is not None:
       after_count+=1;black_count+=int(not visible)
      if visible and first is None:
       first=after;first_interval=[before,after];(td/'first-visible.png').write_bytes(png.read_bytes())
     samples.append({'t':after,'pixels':pair,'state':st})
    if opened is not None and (time.monotonic()-opened>=18 or (first is not None and time.monotonic()-opened>=max(5,first+2))):break
    time.sleep(.18)
   if (name.startswith('portrait-') or name.startswith('rotated-') or name=='mp4-h264') and pid is not None and last.get('playing') and last.get('videoOutput'):
    pip_test(d,td,pid,name,mode,rep)
  except Exception as e:err=type(e).__name__+': '+str(e)[:160]
  finally:
   (td/'samples.json').write_text(json.dumps(samples))
   stopped=quit_all()
   if proc:
    try:proc.wait(timeout=3)
    except s.TimeoutExpired:pass
   if pid:
    try:
     with (td/'unified.log').open('w') as lf:run(['/usr/bin/log','show','--last','2m','--style','compact','--predicate','processID == '+str(pid)],stdout=lf,stderr=s.STDOUT,timeout=12)
    except (OSError,s.TimeoutExpired):pass
 if (err and 'process_exited' in err) or any(x['format']==name and x['scenario']==mode and x['repeat']==rep and x['result']=='CRASH' for x in piprows):
  evidence=crash_evidence(pid);print('VIDEO_CRASH '+json.dumps({'format':name,'scenario':mode,'repeat':rep,'evidence':evidence}),flush=True);(td/'crash-summary.json').write_text(json.dumps(evidence,indent=2))
 if not stopped:err='process_not_stopped'
 result='CRASH' if err and 'process_exited' in err else 'INCONCLUSIVE' if err or not permission or not pixel_count or not last else 'NO_FRAME' if first is None else 'INCONCLUSIVE' if after_count<2 else 'PLAYBACK_UNSTABLE' if black_count>=2 or maxclock<.5 else 'PASS' if first<=1 else 'SLOW'
 row={'format':name,'scenario':mode,'repeat':rep,'result':result,'launch_to_window_s':first_window,'open_to_visible_s':first,'visible_interval_s':first_interval if first is not None else None,'open_to_play_s':first_play,'open_to_vout_s':first_vout,'pixel_samples':pixel_count,'post_visible_samples':after_count,'post_black_samples':black_count,'playback_clock_s':maxclock,'state':{k:last.get(k) for k in ('state','playing','videoOutput','nativeVideoOutput','renderedFrameCount','cpuFrameOutput','width','height','videoTrack','audioTrack','recoveryCount','elapsed')},'process_stopped':stopped,'error':err}
 (td/'result.json').write_text(json.dumps(row));return row
try:
 total=len(files)*2*repeats
 for rep in range(1,repeats+1):
  for name,f in files:
   for mode in ('app_then_file','cold_document'):
    print('OMP_PROGRESS %d Kiểm tra video %d/%d %s %s lần %d'%(50+39*len(rows)//max(1,total),len(rows)+1,total,name,mode,rep),flush=True)
    row=trial(name,f,mode,rep);rows.append(row);print('VIDEO_TRIAL '+json.dumps(row,ensure_ascii=False),flush=True)
    (root/'results.json').write_text(json.dumps(rows,indent=2))
    if not row['process_stopped']:raise RuntimeError('OMP did not terminate; stop safely')
 vals=sorted(x['open_to_visible_s'] for x in rows if x['open_to_visible_s'] is not None)
 import math
 summary={'expected':len(formats)*2*repeats,'pip_expected_max':7*2*repeats*3,'pip_measured':len(piprows),'pip_counts':dict(collections.Counter(x['result'] for x in piprows)),'measured':len(rows),'counts':dict(collections.Counter(x['result'] for x in rows)),'fixtures_skipped':skipped,'screen_capture_permission':permission,'median_s':statistics.median(vals) if vals else None,'p95_s':vals[math.ceil(.95*len(vals))-1] if vals else None,'max_s':max(vals) if vals else None}
 print('VIDEO_SUMMARY '+json.dumps(summary),flush=True);(root/'summary.json').write_text(json.dumps(summary,indent=2))
 if not rows:sys.exit(2)
finally:
 quit_all()
PY
