#!/usr/bin/env python3
"""Build a self-contained fast installer from the verified generated installer."""
import base64
import hashlib
import pathlib
import re
import subprocess
import sys
import tempfile
import zipfile
import io

src, out = map(pathlib.Path, sys.argv[1:])
s = src.read_text(encoding="utf-8")
m = re.search(r"^b=base64\.b64decode\('([A-Za-z0-9+/=]+)'\)$", s, re.M)
if not m:
    raise SystemExit("Missing source payload")
data = base64.b64decode(m[1], validate=True)
digest = hashlib.sha256(data).hexdigest()
if "assert hashlib.sha256(b).hexdigest()=='" + digest + "'" not in s:
    raise SystemExit("Source checksum mismatch")
with tempfile.TemporaryDirectory() as tmp:
    p = pathlib.Path(tmp)
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        if z.testzip():
            raise SystemExit("Corrupt source payload")
        (p / "main.swift").write_bytes(z.read("main.swift"))
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    binary = p / "AllSelfWeb"
    subprocess.run(["xcrun", "swiftc", "-sdk", sdk, "-target", "arm64-apple-macosx14.0",
                    "-swift-version", "5", "-O", "-framework", "AppKit", "-framework", "WebKit",
                    "-framework", "ApplicationServices", "-framework", "CoreGraphics",
                    str(p / "main.swift"), "-o", str(binary)], check=True)
    native = binary.read_bytes()
start = s.index('DEVICES=(')
end = s.index('cp "$STAGE/web.py"', start)
replacement = """echo 'All Self: installing precompiled native payload'
"$PY" - "$BUILD/Contents/MacOS/AllSelfWeb" <<'ALLSELF_NATIVE'
import base64, hashlib, pathlib, sys
data = base64.b64decode('%s', validate=True)
if hashlib.sha256(data).hexdigest() != '%s':
    raise SystemExit('Native payload checksum mismatch')
p = pathlib.Path(sys.argv[1])
p.write_bytes(data)
p.chmod(0o755)
ALLSELF_NATIVE
""" % (base64.b64encode(native).decode(), hashlib.sha256(native).hexdigest())
s = s[:start] + replacement + s[end:]
out.write_text(s, encoding="utf-8")
out.chmod(0o700)
subprocess.run(["/bin/bash", "-n", str(out)], check=True)
print("Fast installer:", out, out.stat().st_size)
