#!/usr/bin/env python3
"""Copy notices from the exact .NET self-contained runtime packs selected by publish."""
import argparse
import json
import shutil
from pathlib import Path

p = argparse.ArgumentParser()
p.add_argument("--publish", required=True, type=Path)
p.add_argument("--assets", required=True, type=Path)
a = p.parse_args()
config = json.loads((a.publish / "OpenMediaPlayer.runtimeconfig.json").read_text(encoding="utf-8-sig"))
assets = json.loads(a.assets.read_text(encoding="utf-8-sig"))
roots = [Path(x) for x in assets.get("packageFolders", {})]
frameworks = {f["name"]: f["version"] for f in config["runtimeOptions"].get("includedFrameworks", [])}
for framework in ("Microsoft.NETCore.App", "Microsoft.WindowsDesktop.App"):
    version = frameworks.get(framework)
    if not version:
        raise SystemExit(f"Missing self-contained runtime framework: {framework}")
    package = framework.lower() + ".runtime.win-x64"
    pack = next((root / package / version for root in roots if (root / package / version).is_dir()), None)
    if pack is None:
        raise SystemExit(f"Exact restored runtime pack not found: {package}/{version}")
    files = {x.name.lower(): x for x in pack.iterdir() if x.is_file()}
    license_file = next((files[n] for n in ("license.txt", "license", "license.md") if n in files), None)
    notice_file = next((files[n] for n in ("third-party-notices.txt", "thirdpartynotices.txt", "third-party-notices.md") if n in files), None)
    if license_file is None or notice_file is None:
        raise SystemExit(f"Runtime pack license or notice missing: {pack}")
    target = a.publish / "licenses" / f"{framework}.Runtime.win-x64-{version}"
    target.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(license_file, target / "LICENSE.txt")
    shutil.copyfile(notice_file, target / "THIRD-PARTY-NOTICES.txt")
    print(f"Preserved exact runtime pack notices: {package}/{version}")
