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
case "window":
 let pid=Int(a[2])!
 let all=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
 let wins=all.filter{($0[kCGWindowOwnerPID as String] as? Int)==pid && ($0[kCGWindowLayer as String] as? Int)==0}.compactMap { w -> (Int,Double)? in
 guard let id=w[kCGWindowNumber as String] as? Int,let b=w[kCGWindowBounds as String] as? [String:Any],let width=b["Width"] as? Double,let height=b["Height"] as? Double,width>=300,height>=200 else{return nil};return(id,width*height)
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
files=[]; skipped=[]; rows=[]
for i,(name,ext,codec,pix) in enumerate(formats):
 check(); print('OMP_PROGRESS %d Chuẩn bị video mẫu %s (%d/16)'%(41+i*8//16,name,i+1),flush=True)
 f=root/(name+'.'+ext)
 cmd=['ffmpeg','-hide_banner','-loglevel','error','-y','-f','lavfi','-i','color=c=magenta:s=640x360:r=24:d=20','-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-vf','drawbox=x=320:y=0:w=320:h=360:color=lime:t=fill','-t','20','-c:v',codec,'-pix_fmt',pix,'-threads','2','-c:a',{'webm':'libopus','ogv':'libvorbis','wmv':'wmav2','avi':'libmp3lame','mpg':'mp2'}.get(ext,'aac'),'-b:a','96k']
 if codec=='libx264':cmd+=['-preset','ultrafast']
 if codec=='libx265':cmd+=['-preset','ultrafast','-x265-params','pools=2:frame-threads=2']
 if codec=='libaom-av1':cmd+=['-cpu-used','8','-row-mt','1']
 if codec=='libvpx-vp9':cmd+=['-deadline','realtime','-cpu-used','6']
 if ext=='m4v':cmd+=['-f','mp4']
 try:
  r=run(cmd+[f],capture_output=True,timeout=180)
  if r.returncode or not f.is_file() or not f.stat().st_size:raise ValueError('encoding_failed')
  probe=out(['ffprobe','-v','error','-show_entries','stream=codec_name,pix_fmt,width,height','-of','json',f])
  if not probe:raise ValueError('probe_failed')
  files.append((name,f));(root/(name+'.json')).write_text(probe)
 except (ValueError,s.TimeoutExpired,OSError) as e:skipped.append({'format':name,'reason':str(e)})
def status(d):
 resp=d/'response.json'; req=d/'request'; r=None
 if resp.exists():
  try:r=json.loads(resp.read_text());resp.unlink()
  except (ValueError,OSError):pass
 if not req.exists():
  tmp=d/'request.tmp';tmp.write_text('status\n');tmp.replace(req)
 return r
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
 if not stopped:err='process_not_stopped'
 result='INCONCLUSIVE' if err or not permission or not pixel_count or not last else 'NO_FRAME' if first is None else 'INCONCLUSIVE' if after_count<2 else 'PLAYBACK_UNSTABLE' if black_count>=2 or maxclock<.5 else 'PASS' if first<=1 else 'SLOW'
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
 summary={'expected':16*2*repeats,'measured':len(rows),'counts':dict(collections.Counter(x['result'] for x in rows)),'fixtures_skipped':skipped,'screen_capture_permission':permission,'median_s':statistics.median(vals) if vals else None,'p95_s':vals[math.ceil(.95*len(vals))-1] if vals else None,'max_s':max(vals) if vals else None}
 print('VIDEO_SUMMARY '+json.dumps(summary),flush=True);(root/'summary.json').write_text(json.dumps(summary,indent=2))
 if not rows:sys.exit(2)
finally:
 quit_all()
PY
