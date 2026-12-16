#!/bin/bash
# Publish an API-free discovery record only after a public release is available.
set -euo pipefail
channel="${1:?channel}"; tag="${2:?tag}"
case "$channel" in stable|lab|self-optimize) ;; *) exit 2 ;; esac
repo="${GITHUB_REPOSITORY:?repository}"; source="${GITHUB_SHA:?source}"
branch="updates/omp-$channel"; path=update-release.json
work="$(mktemp -d)"; trap 'rm -rf -- "$work"' EXIT
gh api "repos/$repo/releases/tags/$tag" > "$work/release.json"
# Check the actual remote tag, not only the release's target_commitish metadata.
tag_refs="$(git ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}")"
tag_sha="$(printf '%s\n' "$tag_refs" | awk -v ref="refs/tags/$tag^{}" '$2 == ref {print $1}')"
if [[ -z "$tag_sha" ]]; then
  tag_sha="$(printf '%s\n' "$tag_refs" | awk -v ref="refs/tags/$tag" '$2 == ref {print $1}')"
fi
[[ "$tag_sha" == "$source" ]] || { echo "::error::Release tag does not resolve to exact tested source"; exit 1; }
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
# Confirm the public release assets are downloadable before changing discovery.
python3 - "$work/manifest.json" <<'PY'
import json, subprocess, sys
for asset in json.load(open(sys.argv[1]))["assets"]:
    subprocess.run(["curl","--fail","--silent","--show-error","--location","--head","--retry","2","--max-time","30",asset["browser_download_url"]],check=True,stdout=subprocess.DEVNULL)
PY
# Optimistic compare-and-swap; retry if another authorized publisher advances the pointer.
payload="$(base64 < "$work/manifest.json" | tr -d '\r\n')"
for attempt in 1 2 3; do
  gh api "repos/$repo/contents/$path?ref=$branch" > "$work/current.json"
  decision="$(python3 - "$work/current.json" "$work/manifest.json" <<'PY'
import base64,json,re,sys
old=json.loads(base64.b64decode(json.load(open(sys.argv[1]))["content"]))
new=json.load(open(sys.argv[2]))
def version(m):
    names=[a["name"] for a in m["assets"] if a["name"].endswith(".dmg")]
    assert len(names)==1
    match=re.fullmatch(r"OpenMediaPlayer-([0-9.]+)-mac-arm64-[0-9a-f]{8}\.dmg",names[0])
    assert match
    parts=tuple(map(int,match[1].split(".")))
    return parts+(0,)*max(0,4-len(parts))
if old==new:
    print("unchanged")
elif version(old)>version(new) or (version(old)==version(new) and old["published_at"]>=new["published_at"]):
    print("newer")
else:
    print("write")
PY
)"
  if [[ "$decision" == newer ]]; then
    echo "Manifest already advertises an equal/newer verified release; retaining it."
    exit 0
  fi
  if [[ "$decision" == unchanged ]]; then
    echo "Manifest already matches the verified release."
    exit 0
  fi
  blob="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["sha"])' "$work/current.json")"
  if gh api --method PUT "repos/$repo/contents/$path" -f branch="$branch" -f sha="$blob" -f message="Publish verified $channel update $tag" -f content="$payload" > "$work/write.json"; then
    # Read the exact commit returned by the successful write: a branch-name
    # read can be stale, or another valid publisher can advance it meanwhile.
    written_commit="$(python3 - "$work/write.json" <<'PY'
import json,re,sys
sha=json.load(open(sys.argv[1]))['commit']['sha']
assert re.fullmatch(r'[0-9a-f]{40}',sha)
print(sha)
PY
)"
    gh api "repos/$repo/contents/$path?ref=$written_commit" > "$work/readback.json"
    python3 - "$work/readback.json" "$work/manifest.json" <<'PY'
import base64,json,sys
actual=json.loads(base64.b64decode(json.load(open(sys.argv[1]))["content"]))
expected=json.load(open(sys.argv[2]))
assert actual==expected,"Manifest readback mismatch"
PY
    echo "VERIFIED_UPDATE_MANIFEST: $channel $tag $source"
    exit 0
  fi
  echo "::warning::Manifest write failed (attempt $attempt); re-read before retry."
  sleep "$attempt"
done
echo "::error::Release exists but update manifest publication failed."
exit 1

