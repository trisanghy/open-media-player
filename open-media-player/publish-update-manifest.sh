#!/bin/bash
# Publish an API-free discovery record only after a public release is available.
set -euo pipefail
channel="${1:?channel}"; tag="${2:?tag}"
case "$channel" in stable|lab|self-optimize) ;; *) exit 2 ;; esac
repo="${GITHUB_REPOSITORY:?repository}"; source="${GITHUB_SHA:?source}"
branch="updates/omp-$channel"; path=update-release.json
work="$(mktemp -d)"; trap 'rm -rf -- "$work"' EXIT
gh api "repos/$repo/releases/tags/$tag" > "$work/release.json"
python3 - "$work/release.json" "$work/manifest.json" "$channel" "$source" <<'PY'
import json,re,sys
src,dst,channel,sha=sys.argv[1:]
r=json.load(open(src))
tag=r["tag_name"]
assert not r["draft"] and r["target_commitish"]==sha and re.fullmatch(r"[0-9a-f]{40}",sha)
assert (not r["prerelease"] and re.fullmatch(r"v[0-9.]+",tag)) if channel=="stable" else (r["prerelease"] and tag=="nightly-"+channel+"-"+sha)
base="https://github.com/trisanghy/open-media-player/releases/download/"+tag+"/"
assets=[a for a in r["assets"] if a["state"]=="uploaded" and a["size"]>0 and a["browser_download_url"]==base+a["name"] and (a["name"]=="SHA256SUMS.txt" or re.fullmatch(r"OpenMediaPlayer-[0-9.]+-mac-arm64-"+sha[:8]+r"\.dmg",a["name"]))]
assert len(assets)==2 and any(a["name"]=="SHA256SUMS.txt" for a in assets)
m={k:r[k] for k in ("tag_name","target_commitish","published_at","draft","prerelease")}
m["assets"]=[{k:a[k] for k in ("name","state","size","browser_download_url")} for a in assets]
with open(dst,"w") as f: json.dump(m,f,indent=2)
PY
# Optimistic contents API write; never force-push or overwrite a newer release.
gh api "repos/$repo/contents/$path?ref=$branch" > "$work/current.json"
python3 - "$work/current.json" "$work/manifest.json" <<'PY'
import base64,json,re,sys
old=json.loads(base64.b64decode(json.load(open(sys.argv[1]))["content"]))
new=json.load(open(sys.argv[2]))
def version(m):
    names=[a["name"] for a in m["assets"] if a["name"].endswith(".dmg")]
    assert len(names)==1
    match=re.fullmatch(r"OpenMediaPlayer-([0-9.]+)-mac-arm64-[0-9a-f]{8}\.dmg",names[0])
    assert match
    return tuple(map(int,match[1].split(".")))
assert version(old)<=version(new),"Refusing version downgrade"
assert old["published_at"]<=new["published_at"],"Refusing stale publication"
PY
blob="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["sha"])' "$work/current.json")"
payload="$(base64 < "$work/manifest.json" | tr -d '\r\n')"
gh api --method PUT "repos/$repo/contents/$path" -f branch="$branch" -f sha="$blob" -f message="Publish verified $channel update $tag" -f content="$payload" >/dev/null
