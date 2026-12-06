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
    target = a.publish / "licenses" / f"{framework}.Runtime.win-x64-{version}"
    target.mkdir(parents=True, exist_ok=True)
    if license_file is not None:
        shutil.copyfile(license_file, target / "LICENSE.txt")
    if notice_file is not None:
        shutil.copyfile(notice_file, target / "THIRD-PARTY-NOTICES.txt")
    if license_file is not None and notice_file is not None:
        print(f"Preserved exact runtime pack notices: {package}/{version}")
        continue
    # Desktop runtime packs may omit the root notice files. Preserve exact tagged
    # upstream WPF and WinForms texts as separate evidence, not a substitute
    # certification of every native binary in the combined pack.
    if framework != "Microsoft.WindowsDesktop.App":
        raise SystemExit(f"Runtime pack license or notice missing: {pack}")
    source = Path(__file__).resolve().parent / "licenses"
    for component in ("WPF", "WinForms"):
        for filename in ("license.txt", "third-party-notices.txt"):
            f = source / f"dotnet-{component}-{version}-{filename}"
            if not f.is_file():
                raise SystemExit(f"Exact tagged source notice missing: {f}")
            shutil.copyfile(f, target / f.name)
    (target / "PROVENANCE.txt").write_text(
        f"Package {package}/{version}; root license present: {license_file is not None}; "
        f"root notice present: {notice_file is not None}.\n"
        f"Exact WPF/WinForms upstream source notices, tag v{version}:\n"
        f"https://github.com/dotnet/wpf/tree/v{version}\n"
        f"https://github.com/dotnet/winforms/tree/v{version}\n"
        "Combined runtime binary notice coverage requires separate review.\n", encoding="utf-8")
    print(f"Preserved exact tagged desktop source notices; combined binary review pending: {package}/{version}")
