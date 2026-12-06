#!/usr/bin/env python3
"""Collect reproducible license evidence for the actual publish tree, not legal approval."""
import argparse, hashlib, json, os, pathlib, re, shutil, xml.etree.ElementTree as ET
P = pathlib.Path
p = argparse.ArgumentParser()
p.add_argument("--publish", type=P, required=True)
p.add_argument("--output", type=P, required=True)
p.add_argument("--assets", type=P, help="Exact obj/project.assets.json for Windows")
a = p.parse_args()
root = a.publish.resolve()
out = a.output.resolve()
if not root.is_dir():
    p.error("publish directory does not exist")
if out == root or root in out.parents:
    p.error("output must be outside publish tree")
out.mkdir(parents=True, exist_ok=True)
def digest(f):
    with f.open("rb") as h:
        return hashlib.file_digest(h, "sha256").hexdigest() if hasattr(hashlib, "file_digest") else sha(h)
def sha(h):
    d = hashlib.sha256()
    for chunk in iter(lambda: h.read(1024*1024), b""):
        d.update(chunk)
    return d.hexdigest()
def notice(f):
    # Packaged notices are often named after their component, e.g. VLCKit-3.7.3-COPYING.txt.
    if any(part.lower() in ("license", "licenses", "licences", "notices") for part in f.parts[:-1]):
        return True
    return bool(re.match(r"^(licen[cs]e|copying|copyright|notice|third[-_ ]?party)", f.name, re.I) or re.search(r"(?:^|[._ -])(licen[cs]e[s]?|copying|copyright|notice[s]?|third[-_ ]?party)(?:$|[._ -])", f.name, re.I))
def clean(s):
    return re.sub(r"[^A-Za-z0-9._-]", "_", s)
files = []
for f in sorted(root.rglob("*")):
    if f.is_symlink():
        files.append({"path":f.relative_to(root).as_posix(),"symlink":os.readlink(f)})
    elif f.is_file():
        files.append({"path":f.relative_to(root).as_posix(),"size":f.stat().st_size,"sha256":digest(f),"notice_candidate":notice(f.relative_to(root))})
        if notice(f.relative_to(root)):
            dest = out/"published-notices"/f.relative_to(root)
            dest.parent.mkdir(parents=True,exist_ok=True)
            shutil.copyfile(f,dest)
packages = []
if a.assets:
    data = json.loads(a.assets.read_text(encoding="utf-8"))
    for key, lib in sorted(data.get("libraries",{}).items()):
        if lib.get("type") != "package": continue
        rel = lib.get("path","")
        if not rel: continue
        candidates = [P(base)/rel for base in data.get("packageFolders",{})]
        folder = next((x for x in candidates if x.is_dir()),None)
        item = {"id_version":key,"path":rel,"resolved":folder is not None,"sha512":lib.get("sha512"),"license":None,"license_type":None,"legacy_license_url":None,"notice_files":[]}
        if folder:
            for spec in folder.glob("*.nuspec"):
                try:
                    doc = ET.parse(spec).getroot()
                    for elem in doc.iter():
                        tag = elem.tag.rsplit("}",1)[-1]
                        if tag == "license":
                            item["license"] = elem.text
                            item["license_type"] = elem.attrib.get("type")
                        elif tag == "licenseUrl":
                            item["legacy_license_url"] = elem.text
                except ET.ParseError: pass
                break
            for f in sorted(folder.rglob("*")):
                if not f.is_file() or f.is_symlink(): continue
                declared = item["license_type"] == "file" and f.relative_to(folder).as_posix() == (item["license"] or "").replace("\\","/")
                if not (notice(f.relative_to(folder)) or declared): continue
                dest = out/"nuget-notices"/clean(key)/f.relative_to(folder)
                dest.parent.mkdir(parents=True,exist_ok=True)
                shutil.copyfile(f,dest)
                item["notice_files"].append({"path":f.relative_to(folder).as_posix(),"sha256":digest(f)})
        packages.append(item)
report = {"status":"evidence_only_not_redistribution_approval","source_sha":os.environ.get("GITHUB_SHA"),"files":files,"nuget_packages":packages}
(out/"inventory.json").write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n",encoding="utf-8")
print(f"Collected {len(files)} shipped entries and {len(packages)} resolved NuGet package records; legal review still required.")
