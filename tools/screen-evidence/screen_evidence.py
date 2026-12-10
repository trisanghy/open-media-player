#!/usr/bin/env python3
"""Bounded local visual evidence for macOS tests; no network or upload."""
import argparse
import collections
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

VERSION = '1.0.0'
FAILURES = {'CRASH', 'MAIN_BLACK', 'PIP_BLACK', 'PIP_TIMEOUT', 'PIP_ENTER_FAILED', 'PIP_EXIT_FAILED', 'PLAYBACK_STALLED', 'PLAYBACK_UNSTABLE', 'NO_FRAME', 'QUIT_UNVERIFIED'}


def eligible(result, verify=False):
    return bool(verify or result in FAILURES)


def emit_clip(manifest, destination, ffmpeg='ffmpeg'):
    """Encode already-captured frames; no capture during benchmark timing."""
    return subprocess.run([ffmpeg, '-hide_banner', '-loglevel', 'error', '-f', 'concat', '-safe', '1', '-i', str(manifest), '-an', '-vf', 'scale=640:360:force_original_aspect_ratio=decrease,pad=640:360:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=10', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', '-y', str(destination)], capture_output=True, timeout=20).returncode


def clip_metadata(path):
    return {'file': path.name, 'bytes': path.stat().st_size, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}


class FrameEvidence:
    """Retain bounded references to immutable, caller-verified PNG captures.

    Only use with owned synthetic/test windows. Hardlinks survive the caller's
    unlink-before-next-capture pattern. Not an FPS/compositor measurement.
    """
    def __init__(self, enabled=True, max_frames=40, clock=time.monotonic):
        self.enabled = enabled
        self.clock = clock
        self.max_frames = max(2, min(80, max_frames))
        self.frames = collections.deque()
        self.work = None
        self.seq = 0
        self.trigger = None
        self.capture_errors = 0

    def add(self, path, verified=False, stamp=None):
        if not self.enabled or not verified:
            return
        try:
            path = Path(path)
            if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= 20_000_000:
                return
            stamp = self.clock() if stamp is None else float(stamp)
            if not math.isfinite(stamp) or (self.frames and stamp < self.frames[-1][0]):
                return
            # Freeze a bounded post-trigger interval, not a late stable tail.
            if self.trigger is not None and stamp > self.trigger + 3:
                return
            if self.work is None:
                self.work = tempfile.TemporaryDirectory(prefix='screen-evidence-')
            dest = Path(self.work.name) / ('frame-%06d.png' % self.seq)
            self.seq += 1
            os.link(path, dest)
            self.frames.append((stamp, dest))
            while len(self.frames) > self.max_frames or (self.trigger is None and stamp - self.frames[0][0] > 6):
                self.frames.popleft()[1].unlink(missing_ok=True)
        except (OSError, ValueError, TypeError):
            self.capture_errors += 1

    def mark(self, stamp=None):
        if self.trigger is None:
            self.trigger = self.clock() if stamp is None else float(stamp)

    def finish(self, destination, result, verify=False, source_verified=False, ffmpeg='ffmpeg'):
        info = {'policy': 'screen-evidence-sampled-window-v1', 'version': VERSION, 'local_only': True, 'result': result, 'verification_requested': bool(verify), 'capture_errors': self.capture_errors, 'not_compositor_fps': True}
        try:
            if not self.enabled or not eligible(result, verify):
                return dict(info, status='not_requested')
            if not source_verified:
                return dict(info, status='source_unverified')
            selected = list(self.frames)
            if self.trigger is not None:
                selected = [(t,p) for t,p in selected if self.trigger-3 <= t <= self.trigger+3]
            if len(selected) < 2:
                return dict(info, status='insufficient_frames', frames=len(selected))
            destination = Path(destination)
            if destination.exists() or destination.is_symlink():
                return dict(info, status='destination_exists')
            manifest = Path(self.work.name)/'frames.txt'
            lines = []
            for i,(stamp, frame) in enumerate(selected):
                duration = selected[i+1][0]-stamp if i+1<len(selected) else .2
                lines += ["file '%s'" % frame.name, 'duration %.6f' % max(.04, duration)]
            lines += ["file '%s'" % selected[-1][1].name]
            manifest.write_text('\n'.join(lines)+'\n')
            temporary = Path(self.work.name)/'evidence.mp4'
            if emit_clip(manifest, temporary, ffmpeg) or not temporary.is_file() or not 0 < temporary.stat().st_size <= 8_000_000:
                return dict(info, status='encode_failed', frames=len(selected))
            destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            with destination.open('xb') as dst, temporary.open('rb') as src:
                os.chmod(destination, 0o600)
                shutil.copyfileobj(src, dst)
            return dict(info, status='collected', frames=len(selected), sample_span_s=round(selected[-1][0]-selected[0][0], 3), trigger_marked=self.trigger is not None, **clip_metadata(destination))
        except (OSError, ValueError, TypeError, subprocess.SubprocessError):
            return dict(info, status='capture_failed')
        finally:
            self.close()

    def close(self):
        self.frames.clear()
        if self.work is not None:
            self.work.cleanup()
            self.work = None


def record_display(args):
    """Explicit diagnostic capture on a clean display; never auto-upload."""
    if not args.allow_full_display:
        raise SystemExit('Full display recording requires --allow-full-display; close private content first.')
    if os.uname().sysname != 'Darwin':
        raise SystemExit('Native display recording requires macOS.')
    if not 5 <= args.seconds <= 60:
        raise SystemExit('seconds must be 5..60')
    if not args.command:
        raise SystemExit('Supply an explicit local test command after --')
    cmd = args.command[1:] if args.command[0] == '--' else args.command
    if not cmd:
        raise SystemExit('Missing test command')
    root = Path(tempfile.mkdtemp(prefix='screen-evidence-', dir=args.output_dir))
    raw = root/'local-full.mov'
    report = {'policy':'native-display-replay-v1','version':VERSION,'local_only':True,'diagnostic_only':True,'requested_seconds':args.seconds,'display':args.display}
    start = time.monotonic()
    recorder = subprocess.Popen(['/usr/sbin/screencapture','-v','-V',str(args.seconds),'-D',str(args.display),str(raw)])
    trigger = None
    try:
        time.sleep(1)
        # A test may emit a precise offset by writing the trigger file; otherwise
        # a failed command is only an end-of-test failure, not exact lag onset.
        env = dict(os.environ, SCREEN_EVIDENCE_TRIGGER=str(root/'trigger.json'), SCREEN_EVIDENCE_START_MONOTONIC=str(start))
        try:
            completed = subprocess.run(cmd, env=env, timeout=max(1,args.seconds-2))
            report['test_rc'] = completed.returncode
        except subprocess.TimeoutExpired:
            report['test_rc'] = 'timeout'
        elapsed = time.monotonic()-start
        try:
            mark = json.loads((root/'trigger.json').read_text())
            offset = float(mark['offset_s'])
            if math.isfinite(offset) and 0 <= offset <= elapsed:
                trigger = offset
                report['trigger_kind'] = 'test_marker'
        except (OSError,ValueError,KeyError,TypeError):
            pass
        if trigger is None and (report['test_rc'] != 0 or args.verify):
            trigger = elapsed
            report['trigger_kind'] = 'test_end_not_exact_onset'
        report['recorder_rc'] = recorder.wait(timeout=args.seconds+5)
        if report['recorder_rc'] != 0 or not raw.is_file() or raw.stat().st_size == 0:
            report['status']='capture_failed'
        elif trigger is None:
            report['status']='no_trigger'; raw.unlink()
        else:
            left=max(0,trigger-3); right=min(args.seconds,trigger+3)
            report['clip_requested_s']=[left,right]
            clip=root/'evidence.mp4'
            ffmpeg=shutil.which('ffmpeg')
            if ffmpeg and right>left:
                rc=subprocess.run([ffmpeg,'-hide_banner','-loglevel','error','-ss',str(left),'-i',str(raw),'-t',str(right-left),'-vf','scale=-2:720','-an','-c:v','h264_videotoolbox','-b:v','1800k','-pix_fmt','yuv420p','-movflags','+faststart','-y',str(clip)],capture_output=True,timeout=45).returncode
                if rc==0 and clip.is_file() and clip.stat().st_size>0:
                    report.update(status='clip_collected',**clip_metadata(clip))
                else: report['status']='clip_encode_failed_raw_local'
            else: report['status']='clip_unavailable_raw_local'
    finally:
        if recorder.poll() is None:
            recorder.terminate()
            try: recorder.wait(timeout=5)
            except subprocess.TimeoutExpired: recorder.kill();recorder.wait()
        (root/'report.json').write_text(json.dumps(report,indent=2)+'\n')
        print(root,flush=True)


def selftest():
    assert eligible('MAIN_BLACK') and eligible('PASS',True) and not eligible('SLOW') and not eligible('PASS')
    with tempfile.TemporaryDirectory() as tmp:
        d=Path(tmp); source=d/'frame.png'; ev=FrameEvidence(max_frames=3)
        for i in range(5):
            source.unlink(missing_ok=True);source.write_bytes(bytes([i+1]));ev.add(source,True,i)
        assert len(ev.frames)==3 and ev.frames[0][1].read_bytes()==b'\x03'
        ev.mark(4);source.unlink();source.write_bytes(b'x');ev.add(source,True,8)
        assert len(ev.frames)==3
        assert ev.finish(d/'not-created.mp4','PASS')['status']=='not_requested'
        assert not (d/'not-created.mp4').exists() and ev.work is None
        ev=FrameEvidence();ev.add(source,False,0);assert not ev.frames
        assert ev.finish(d/'not-created.mp4','MAIN_BLACK',source_verified=False)['status']=='source_unverified'
    print('SCREEN_EVIDENCE_SELFTEST_OK')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--version',action='version',version=VERSION)
    subs=parser.add_subparsers(dest='mode',required=True)
    subs.add_parser('self-test')
    p=subs.add_parser('record');p.add_argument('--output-dir',default=str(Path.home()/'Desktop'));p.add_argument('--seconds',type=int,default=20);p.add_argument('--display',type=int,default=1);p.add_argument('--allow-full-display',action='store_true');p.add_argument('--verify',action='store_true');p.add_argument('command',nargs=argparse.REMAINDER)
    a=parser.parse_args()
    if a.mode=='self-test':selftest()
    else:record_display(a)
