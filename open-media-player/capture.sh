#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="$PWD/dist/Open Media Player.app"
MODE="${1:-home}"
case "$MODE" in home|playback) ;; *) echo "Use home or playback" >&2; exit 2;; esac
test -x "$APP/Contents/MacOS/OpenMediaPlayer"
cat >dist/Window.swift <<'SWIFT'
import AppKit
import CoreGraphics
let pid = pid_t(CommandLine.arguments[1])!
if let app=NSRunningApplication(processIdentifier:pid){ _=app.activate(options:[.activateAllWindows]) }
let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
for w in windows {
 guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
 let bounds=w[kCGWindowBounds as String] as? [String:Any],
 (bounds["Width"] as? NSNumber)?.intValue ?? 0 >= 800,
 (bounds["Height"] as? NSNumber)?.intValue ?? 0 >= 500,
 let id=w[kCGWindowNumber as String] as? NSNumber else {continue}
 print(id);exit(0)
}
exit(1)
SWIFT
xcrun swiftc dist/Window.swift -o dist/window
cat >dist/VideoPixels.swift <<'SWIFT'
import CoreGraphics
import ImageIO
import Foundation
let url=URL(fileURLWithPath:CommandLine.arguments[1])
guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),let image=CGImageSourceCreateImageAtIndex(source,0,nil) else{exit(2)}
let w=100,h=100
var pixels=[UInt8](repeating:0,count:w*h*4)
let valid=pixels.withUnsafeMutableBytes{buf -> Bool in
    guard let ctx=CGContext(data:buf.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
    ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h));return true
}
guard valid else{exit(2)}
var colored=0,total=0
for y in 32..<66{for x in 47..<90{
    let i=(y*w+x)*4
    let r=Int(pixels[i]),g=Int(pixels[i+1]),b=Int(pixels[i+2])
    if max(r,g,b)>65 && max(r,g,b)-min(r,g,b)>25{colored+=1}
    total+=1
}}
print("Visible video color samples: \(colored)/\(total)")
// The generated testsrc2 clip has strongly colored regions throughout.
if Double(colored)/Double(total)<0.12{exit(1)}
SWIFT
xcrun swiftc dist/VideoPixels.swift -o dist/video-pixels
PID=""
cleanup(){ if test -n "$PID"; then kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; fi; }
trap cleanup EXIT
capture(){
  local path="$1" id
  for i in $(seq 1 25); do
    if id=$(dist/window "$PID"); then
      sleep 1
      screencapture -x -l "$id" "$path"
      test -s "$path"
      sips -g pixelWidth -g pixelHeight "$path"
      return 0
    fi
    kill -0 "$PID" 2>/dev/null || return 1
    sleep 1
  done
  return 1
}
if [[ "$MODE" == home ]]; then
  rm -f dist/home-real.png
  mkdir -p dist/library-fixture
  python3 - <<'PY'
import struct,zlib,wave
from pathlib import Path
root=Path("dist/library-fixture")
def chunk(tag,data): return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data)&0xffffffff)
for name,colors in [("Sunset", (130,45,170)),("Mountain",(40,110,160)),("Garden",(35,125,80))]:
    w,h=320,180
    raw=b"".join(b"\0"+bytes(min(255,c+(x+y)//7) for x in range(w) for c in colors) for y in range(h))
    (root/(name+".png")).write_bytes(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(raw))+chunk(b"IEND",b""))
for name in ("Piano","Ambient"):
    with wave.open(str(root/(name+".wav")),"wb") as f: f.setparams((1,2,8000,0,"NONE","not compressed")); f.writeframes(b"\0\0"*8000)
PY
  CI=true OMP_LIBRARY_FIXTURE="$PWD/dist/library-fixture" "$APP/Contents/MacOS/OpenMediaPlayer" >dist/launch.log 2>&1 &
  PID=$!
  capture dist/home-real.png
  cleanup; PID=""
  # Exercise the same external-open path as Finder; verify the selected photo
  # remains current and all immediate photo/music siblings publish on main.
  rm -f dist/external-open.json
  CI=true OMP_EXTERNAL_OPEN_FIXTURE="$PWD/dist/library-fixture/Mountain.png" OMP_EXTERNAL_OPEN_REPORT="$PWD/dist/external-open.json" "$APP/Contents/MacOS/OpenMediaPlayer" >dist/external-open.log 2>&1 &
  PID=$!
  for n in $(seq 1 25); do
    test ! -s dist/external-open.json || break
    kill -0 "$PID" 2>/dev/null || { cat dist/external-open.log; exit 1; }
    sleep 1
  done
  python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));assert r["mainThread"] and r["currentPreserved"] and r["selected"]=="Mountain.png" and {"Mountain.png","Sunset.png","Garden.png","Piano.wav","Ambient.wav"}.issubset(r["entries"]),r;print(r)' dist/external-open.json
  capture dist/external-open-real.png
  kill -0 "$PID"
  cleanup; PID=""
  # Capture the real music player from the same binary, with synthetic audio
  # and lyrics (no personal media, no network or copyrighted song fixture).
  python3 - <<'PY'
import math, struct, wave
from pathlib import Path
root=Path("dist/library-fixture")
with wave.open(str(root/"Piano.wav"),"wb") as f:
    f.setparams((1,2,16000,0,"NONE","not compressed"))
    f.writeframes(b"".join(struct.pack("<h",int(3000*math.sin(2*math.pi*440*i/16000))) for i in range(16000*24)))
(root/"Piano.lrc").write_text("[00:00.00] Synthetic audio demonstration\n[00:05.00] Synchronized lyrics preview\n[00:10.00] Next line of the test fixture\n[00:16.00] End of the demonstration\n",encoding="utf-8")
(root/"Piano.png").write_bytes((root/"Garden.png").read_bytes())
PY
  rm -f dist/music-external-open.json
  CI=true OMP_EXTERNAL_OPEN_FIXTURE="$PWD/dist/library-fixture/Piano.wav" OMP_EXTERNAL_OPEN_REPORT="$PWD/dist/music-external-open.json" "$APP/Contents/MacOS/OpenMediaPlayer" >dist/music-capture.log 2>&1 &
  PID=$!
  for n in $(seq 1 25); do
    test ! -s dist/music-external-open.json || break
    kill -0 "$PID" 2>/dev/null || { cat dist/music-capture.log; exit 1; }
    sleep 1
  done
  python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));assert r["mainThread"] and r["currentPreserved"] and r["selected"]=="Piano.wav",r' dist/music-external-open.json
  sleep 2
  capture dist/music-real.png
  kill -0 "$PID"
  cleanup; PID=""
  CI=true OMP_CAPTURE_SETTINGS=1 OMP_LIBRARY_FIXTURE="$PWD/dist/library-fixture" "$APP/Contents/MacOS/OpenMediaPlayer" >dist/settings.log 2>&1 &
  PID=$!
  capture dist/settings-real.png
  cleanup; PID=""
  rm -f dist/layout-small.json dist/home-small-real.png
  CI=true OMP_LIBRARY_FIXTURE="$PWD/dist/library-fixture" OMP_LAYOUT_REPORT="$PWD/dist/layout-small.json" "$APP/Contents/MacOS/OpenMediaPlayer" >dist/layout-small.log 2>&1 &
  PID=$!
  for n in $(seq 1 15); do
    if test -s dist/layout-small.json && python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));assert 820<=r["viewport"][2]<=880 and 540<=r["viewport"][3]<=600' dist/layout-small.json 2>/dev/null; then break; fi
    sleep 1
  done
  capture dist/home-small-real.png
  python3 - <<'PY'
import json
r=json.load(open("dist/layout-small.json"))
x,y,w,h=r["viewport"]
assert 820<=w<=880 and 540<=h<=600, r
def contained(inner, outer):
    a,b,c,d=inner
    x,y,w,h=outer
    return c>0 and d>0 and a>=x-1 and b>=y-1 and a+c<=x+w+1 and b+d<=y+h+1
for name in ("header","headerContent","transport","transportContent","timeline"):
    assert contained(r[name],r["viewport"]), (name,r)
assert contained(r["headerContent"],r["header"]), r
assert contained(r["transportContent"],r["transport"]), r
assert contained(r["timeline"],r["transport"]), r
print("Compact macOS layout verified", r)
PY
  exit 0
fi
# Actual playback must be independently verified, never inferred from a clock.
rm -f dist/playback.json dist/playback-real.png dist/playback-failed.png dist/playback-failure.txt dist/playback.json.surface-request dist/playback.json.surface-result dist/playback-return-real.png
ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'testsrc2=size=640x360:rate=25' -f lavfi -i 'sine=frequency=440:sample_rate=48000' -t 30 -c:v libx264 -pix_fmt yuv420p -preset ultrafast -g 25 -c:a aac dist/fixture.mkv
cp dist/fixture.mkv dist/fixture-next.mkv
printf '%s\n' '[00:00.00] Synthetic test opening' '[00:05.00] First checkpoint' '[00:12.00] Selected lyric checkpoint' '[00:18.00] Final checkpoint' >dist/fixture.lrc
printf '%s\n' '1' '00:00:00,000 --> 00:00:08,000' 'Synthetic subtitle' '' '2' '00:00:12,000 --> 00:00:16,000' 'Seek checkpoint' >dist/fixture.srt
CI=true MEDIA_SMOKE_FILE="$PWD/dist/fixture.mkv" MEDIA_SMOKE_REPORT="$PWD/dist/playback.json" "$APP/Contents/MacOS/OpenMediaPlayer" >dist/playback.log 2>&1 &
PID=$!
for n in $(seq 1 60); do
  if test -s dist/playback.json; then
    python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));assert r["engine"]=="VLCKit" and r["playing"] is True and r["videoOutput"] is True and r["elapsed"]>0.2 and r["renderer"]=="cpu-frame-output" and r["presentedFrames"]>=2 and r["videoSeekBefore"]<8 and 11.5<=r["videoSeekActual"]<16 and r["presentedFrames"]>r["framesBeforeSeek"] and r["localSubtitleLoaded"] and r["videoLyricsEmpty"] and r["seekFadeCompleted"] and r["seekFadeOutMs"]==240 and r["seekFadeInMs"]==360' dist/playback.json
    capture dist/playback-real.png
    dist/video-pixels dist/playback-real.png
    touch dist/playback.json.surface-request
    for n in $(seq 1 15); do
      test ! -s dist/playback.json.surface-result || break
      sleep 1
    done
    python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));assert r["enteredPiP"] and r["returnedToMain"] and r["repeatedVideoSwitches"] and r["repeatedPiPReturns"],r' dist/playback.json.surface-result
    capture dist/playback-return-real.png
    dist/video-pixels dist/playback-return-real.png
    cat dist/playback.json dist/playback.json.surface-result
    exit 0
  fi
  if ! kill -0 "$PID" 2>/dev/null; then echo "Application exited without video output evidence." >dist/playback-failure.txt; break; fi
  # A documented failure after the two renderer attempts is sufficient.
  if grep -q 'OMP video output failed: no presented frames after renderer attempts' dist/playback.log; then
    echo "VLC renderer failed to present video frames." >dist/playback-failure.txt
    break
  fi
  sleep 1
done
test -s dist/playback-failure.txt || echo "Timed out without verified VLC video output." >dist/playback-failure.txt
if grep -q 'Failure to create CGL context' dist/playback.log; then
  echo "VLC reported Failure to create CGL context (OpenGL)." >>dist/playback-failure.txt
fi
capture dist/playback-failed.png || true
cat dist/playback-failure.txt >&2
tail -n 70 dist/playback.log >&2 || true
exit 1
