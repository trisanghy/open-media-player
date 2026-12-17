#!/bin/bash
# Patch the verified 4.56 installer, retaining the original app installer and its selftests.
set -euo pipefail
umask 077
export PYTHONUTF8=1
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
SRC="${1:-$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.56.command}"
if [ ! -f "$SRC" ]; then
  printf 'Không thấy bộ cài 4.56: %s\nHãy đặt bộ cài gốc vào Downloads hoặc truyền đường dẫn làm tham số thứ nhất.\n' "$SRC" >&2; exit 1
fi
OUT="$HOME/Downloads/Install_AllSelf_V2_OMP_LocalAI_V4.57.command"
mkdir -p "$HOME/Downloads"
PY=$(command -v python3)
"$PY" - "$SRC" "$OUT" <<'PYTHON'
import base64, hashlib, io, os, pathlib, re, sys, tempfile, zipfile
src,out=map(pathlib.Path,sys.argv[1:])
s=src.read_text(encoding='utf-8')
m=re.search(r"^b=base64\.b64decode\('([A-Za-z0-9+/=]+)'\)$",s,re.M)
if not m: raise SystemExit('Không nhận dạng được payload của bộ cài 4.56.')
b=base64.b64decode(m[1],validate=True)
expected='02d19f3fecf4cf923c1009427ec009303377965f215c46f9ffb8ba38662bf3dd'
if hashlib.sha256(b).hexdigest()!=expected: raise SystemExit('Payload không đúng bản 4.56 đã đối chiếu; không sửa mù.')
def replace_once(s,old,new):
    if s.count(old)!=1: raise SystemExit('Không khớp mã nguồn: '+old[:120])
    return s.replace(old,new,1)
with zipfile.ZipFile(io.BytesIO(b)) as z:
    if z.testzip(): raise SystemExit('Payload hỏng.')
    entries={i.filename:(i,z.read(i)) for i in z.infolist()}
    if set(entries)!={'main.swift','web.py','supervise.py','runner.command','local_ai.py','resend.py','desktop.py','mirror.py','job.py','telegram_bot.py','attachments.py'}: raise SystemExit('Danh sách mã nguồn không đúng.')
job=entries['job.py'][1].decode('utf-8')
job=replace_once(job,"('bulk-archive','bulk-delete')","('bulk-archive','bulk-delete','manual-send-files')")
job=replace_once(job,"if not 0<seconds<=limit or not command:raise ValueError('invalid job')", "if not 0<seconds<=limit or not command:\n        print(f'ALLSELF_JOB invalid job: timeout={seconds:g}, limit={limit}',file=sys.stderr,flush=True);return 2")
job=replace_once(job,"    print('ALLSELF_JOB_433_SELFTEST_OK')",'''    # Manual attachment jobs use the 3600 s budget; unrelated jobs do not.
    with tempfile.TemporaryDirectory() as d:
        stub=Path(d)/'web.py';stub.write_text('print("FILE_JOB_OK")',encoding='utf-8')
        r=subprocess.run(runner+['3600',sys.executable,str(stub),'manual-send-files'],capture_output=True,text=True,timeout=5)
        assert r.returncode==0 and r.stdout.strip()=='FILE_JOB_OK', (r.returncode,r.stderr)
        for args in (['3601',sys.executable,str(stub),'manual-send-files'],['601',sys.executable,str(stub),'manual-send']):
            r=subprocess.run(runner+args,capture_output=True,text=True,timeout=5)
            assert r.returncode==2 and 'invalid job' in r.stderr, (r.returncode,r.stderr)
    print('ALLSELF_JOB_457_SELFTEST_OK')''')
compile(job,'job.py','exec')
swift=entries['main.swift'][1].decode('utf-8')
old='''    func fileURLs(_ pb:NSPasteboard)->[URL] {
        (pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []).filter{$0.isFileURL}
    }
    override func paste(_ sender:Any?) {
        let pb=NSPasteboard.general, urls=fileURLs(NSPasteboard.general)
        if !urls.isEmpty {onFiles?(urls);return}
        if pb.string(forType:.string)==nil,let image=NSImage(pasteboard:pb),let data=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:data),let png=bitmap.representation(using:.png,properties:[:]) {onImage?(png);return}
        super.paste(sender)
    }'''
new='''    func fileURLs(_ pb:NSPasteboard)->[URL] {
        var urls=(pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) ?? []).compactMap { object -> URL? in
            guard let url=object as? NSURL else{return nil};return url as URL
        }
        for item in pb.pasteboardItems ?? [] {
            if let value=item.string(forType:.fileURL),let url=URL(string:value),url.isFileURL {urls.append(url)}
        }
        if let paths=pb.propertyList(forType:NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            urls.append(contentsOf:paths.filter{$0.hasPrefix("/")}.map{URL(fileURLWithPath:$0)})
        }
        var seen=Set<URL>()
        return urls.filter{$0.isFileURL}.map{$0.standardizedFileURL}.filter{seen.insert($0).inserted}
    }
    override func paste(_ sender:Any?) {
        guard isEditable else{return}
        let pb=NSPasteboard.general, urls=fileURLs(pb)
        if !urls.isEmpty {onFiles?(urls);return}
        // Screenshot PNG/TIFF can coexist with text on the macOS pasteboard.
        if let png=pb.data(forType:.png),!png.isEmpty {onImage?(png);return}
        if let data=pb.data(forType:.tiff),let bitmap=NSBitmapImageRep(data:data),let png=bitmap.representation(using:.png,properties:[:]) {onImage?(png);return}
        if pb.string(forType:.string)==nil,let image=NSImage(pasteboard:pb),let data=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:data),let png=bitmap.representation(using:.png,properties:[:]) {onImage?(png);return}
        super.paste(sender)
    }
    private func attachmentPasteShortcut(_ event:NSEvent)->Bool {
        let flags=event.modifierFlags.intersection([.command,.control,.option,.shift])
        return event.charactersIgnoringModifiers?.lowercased()=="v" && (flags == .command || flags == .control)
    }
    override func performKeyEquivalent(with event:NSEvent)->Bool {
        if isEditable && window?.firstResponder === self && attachmentPasteShortcut(event) {paste(nil);return true}
        return super.performKeyEquivalent(with:event)
    }'''
swift=replace_once(swift,old,new)
swift=replace_once(swift,'    override func keyDown(with event: NSEvent) {\n','    override func keyDown(with event: NSEvent) {\n        if isEditable && attachmentPasteShortcut(event) {paste(nil);return}\n')
# Keep existing attachment queue, upload verification, and text paste behavior.
swift=swift.replace('4.56','4.57')
entries['job.py']=(entries['job.py'][0],job.encode())
entries['main.swift']=(entries['main.swift'][0],swift.encode())
packed=io.BytesIO()
with zipfile.ZipFile(packed,'w') as z:
    for i,data in entries.values():z.writestr(i,data)
b=packed.getvalue()
s=s[:m.start(1)]+base64.b64encode(b).decode()+s[m.end(1):]
s=replace_once(s,expected,hashlib.sha256(b).hexdigest())
s=s.replace('4.56','4.57').replace('allself-456.','allself-457.').replace('INSTALLER_456_SELFTEST_OK','INSTALLER_457_SELFTEST_OK').replace('INSTALL_456_OK','INSTALL_457_OK').replace("'CFBundleVersion':'456'","'CFBundleVersion':'457'")
fd,tmp=tempfile.mkstemp(prefix='.allself457-',dir=out.parent)
try:
    with os.fdopen(fd,'w',encoding='utf-8') as f:f.write(s)
    os.chmod(tmp,0o700);os.replace(tmp,out)
finally:
    if os.path.exists(tmp):os.unlink(tmp)
print('Đã tạo bộ cài:',out)
PYTHON
/bin/bash -n "$OUT"
if [ "${GITHUB_ACTIONS:-false}" = true ] || [ "${ALLSELF_INSTALL_SELFTEST:-0}" = 1 ]; then
  /bin/bash "$OUT" --selftest
fi
if [ "${2:-}" = --build-only ]; then exit 0; fi
if [ "$(uname -s)" != Darwin ]; then echo 'Đã tạo bộ cài; chỉ cài app trên macOS.'; exit 0; fi
if /usr/bin/pgrep -x AllSelfWeb >/dev/null; then
  echo 'Dừng vòng tối ưu và thoát All Self Web, sau đó chạy bộ cài 4.57 vừa tạo:'
  printf '/bin/bash %q\n' "$OUT"; exit 0
fi
exec /bin/bash "$OUT"
