#!/usr/bin/env python3
"""Capture the real installed native Mac UI under every application theme."""
import json, os, pathlib, shutil, subprocess, sys, time, wave, math, struct
root=pathlib.Path(__file__).resolve().parent
dist=root/"dist"
out=dist/"theme-audit"
out.mkdir(parents=True,exist_ok=True)
work=out/"control"
work.mkdir(exist_ok=True)
fixture=dist/"theme-fixture"
fixture.mkdir(exist_ok=True)
for f in (dist/"library-fixture").glob("*.png"):
    shutil.copyfile(f,fixture/f.name)
# Keep the same local song active during all settings captures.
with wave.open(str(fixture/"Piano.wav"),"wb") as f:
    f.setparams((1,2,8000,0,"NONE","not compressed"))
    tone=b"".join(struct.pack("<h",int(2200*math.sin(2*math.pi*440*i/8000))) for i in range(8000))
    for _ in range(600): f.writeframesraw(tone)
(fixture/"Piano.lrc").write_text("[00:00.00] Synthetic visual audit\n[00:04.00] Synchronized lyrics\n[00:10.00] Light and dark theme\n",encoding="utf-8")
if (fixture/"Garden.png").exists():
    shutil.copyfile(fixture/"Garden.png",fixture/"Piano.png")
shutil.copyfile(dist/"fixture.mkv",fixture/"Sample video.mkv")
(fixture/"Local playlist.m3u").write_text("#EXTM3U\n#EXTINF:-1,Local test channel\nhttps://example.invalid/live.m3u8\n",encoding="utf-8")
checker=dist/"visual-contrast"
subprocess.run(["xcrun","swiftc",str(root/"VisualContrast.swift"),"-o",str(checker)],check=True)
for f in work.glob("*.json"): f.unlink()
env=dict(os.environ,CI="true",OMP_VISUAL_AUDIT_DIR=str(work),OMP_LIBRARY_FIXTURE=str(fixture))
for key in ("OMP_CAPTURE_SETTINGS","OMP_EXTERNAL_OPEN_FIXTURE","OMP_EXTERNAL_OPEN_REPORT","MEDIA_SMOKE_FILE","MEDIA_SMOKE_REPORT","OMP_LAYOUT_REPORT"):
    env.pop(key,None)
binary=dist/"Open Media Player.app"/"Contents"/"MacOS"/"OpenMediaPlayer"
themes=["Light Minimal","Graphite Purple","Midnight Blue","Pure Black","Forest Green"]
pages=["general","appearance","playback","shortcuts","slideshow","metadata","subtitles","updates","debug"]
sections=["home","recent","favorites","video","music","photos","playlists","streams","list-home"]
dialogs=["source-sheet","url-sheet","slideshow-sheet","subtitle-sheet","lyric-type","song-editor","airplay-guide"]
report=[]
failures=[]
def request(theme,screen,proc,capture=True):
    ident=str(len(report)+1)+"-"+str(time.monotonic_ns())
    cmd={"id":ident,"theme":theme,"screen":screen}
    tmp=work/"request.tmp"
    tmp.write_text(json.dumps(cmd),encoding="utf-8")
    tmp.replace(work/"request.json")
    if not capture:return
    stop=time.monotonic()+20
    while time.monotonic()<stop:
        if proc.poll() is not None: raise RuntimeError("App exited during theme audit")
        try: reply=json.loads((work/"reply.json").read_text(encoding="utf-8"))
        except (OSError,ValueError): reply={}
        if reply.get("id")==ident: break
        time.sleep(.12)
    else: raise RuntimeError("No real-window acknowledgement: "+str(cmd))
    if not reply.get("window"):raise RuntimeError("No native window for "+str(cmd))
    expected=("music" if screen.startswith("settings-") or screen in ("music-player","song-editor","lyric-type") else
              "photos" if screen=="photo-player" else "video" if screen in ("video-player","subtitle-sheet") else None)
    if expected and reply.get("currentKind")!=expected:raise RuntimeError("Wrong playback fixture: "+str(reply))
    filename=theme.lower().replace(" ","-")+"-"+screen+".png"
    target=out/filename
    subprocess.run(["screencapture","-x","-o","-l",str(reply["window"]),str(target)],check=True,timeout=10)
    if not target.is_file() or target.stat().st_size<2048:raise RuntimeError("Missing native screenshot "+filename)
    checked=subprocess.run([str(checker),str(target),theme,screen],capture_output=True,text=True,timeout=10)
    reply["file"]=filename
    reply["contrastPass"]=checked.returncode==0
    reply["pixelReport"]=(checked.stdout+checked.stderr).strip()
    report.append(reply)
    (out/"report.json").write_text(json.dumps({"screens":report,"failures":failures},indent=2),encoding="utf-8")
    print(theme,screen,reply["pixelReport"],flush=True)
    if checked.returncode!=0: failures.append(filename+": "+reply["pixelReport"])
with (out/"app.log").open("wb") as log:
    proc=subprocess.Popen([str(binary)],env=env,stdout=log,stderr=subprocess.STDOUT)
    try:
        time.sleep(2)
        for theme in themes:
            for screen in sections+["music-player"]+["settings-"+page for page in pages]+["photo-player","video-player"]:
                request(theme,screen,proc)
            if theme in ("Light Minimal","Graphite Purple"):
                for screen in dialogs:request(theme,screen,proc)
        request(themes[-1],"finish",proc,capture=False)
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:proc.wait(timeout=8)
            except subprocess.TimeoutExpired:proc.kill();proc.wait()
        (out/"report.json").write_text(json.dumps({"screens":report,"failures":failures},indent=2),encoding="utf-8")
if failures: raise SystemExit("\n".join(failures))
print(f"Captured and checked {len(report)} real native windows/sheets.")
