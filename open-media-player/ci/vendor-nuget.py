#!/usr/bin/env python3
"""Source-owned local NuGet feed using original packages and restore SHA-512."""
import base64, hashlib, json, os, re, sys, tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
STORE=ROOT/'vendor'/'nuget'
CHUNK=40_000_000
def component(s):
    if not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9._+-]*',s) or s in ('.','..'):
        raise ValueError('Unsafe package name/version')
    return s.lower()
def digest(p):
    h=hashlib.sha512()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''): h.update(b)
    return base64.b64encode(h.digest()).decode()
def read_manifest(d):
    m=json.loads((d/'manifest.json').read_text())
    assert d==STORE/component(m['id'])/component(m['version'])
    assert m['parts'] and len(m['parts'])<=1000
    assert m['parts']==[f'part-{i:04d}' for i in range(len(m['parts']))]
    assert len(base64.b64decode(m['sha512'],validate=True))==64
    return m
def restore(feed):
    feed.mkdir(parents=True,exist_ok=True)
    count=0
    for manifest in STORE.glob('*/*/manifest.json'):
        d=manifest.parent
        m=read_manifest(d)
        dest=feed/(component(m['id'])+'.'+component(m['version'])+'.nupkg')
        if dest.exists() and digest(dest)==m['sha512']:
            count+=1;continue
        tmp=dest.with_suffix('.tmp')
        h=hashlib.sha512()
        try:
            with tmp.open('wb') as out:
                for name in m['parts']:
                    p=d/name
                    assert p.is_file() and 0<p.stat().st_size<=CHUNK
                    b=p.read_bytes();h.update(b);out.write(b)
            if base64.b64encode(h.digest()).decode()!=m['sha512']:
                raise ValueError('NuGet vendor SHA-512 mismatch: '+str(d))
            tmp.replace(dest);count+=1
        finally:
            tmp.unlink(missing_ok=True)
    print('SOURCE HIT: NuGet packages',count)
def archive(assets):
    data=json.loads(assets.read_text(encoding='utf-8-sig'))
    count=0;missing=[]
    folders=[Path(p) for p in data['packageFolders']]
    for identity,lib in data['libraries'].items():
        if lib.get('type')!='package':continue
        name,version=identity.rsplit('/',1)
        n,v=component(name),component(version)
        expected=lib.get('sha512','').removeprefix('sha512-')
        if not expected:missing.append(identity);continue
        src=next((f/n/v/(n+'.'+v+'.nupkg') for f in folders if (f/n/v/(n+'.'+v+'.nupkg')).is_file()),None)
        if src is None:missing.append(identity);continue
        if digest(src)!=expected:raise ValueError('NuGet restore hash mismatch: '+identity)
        d=STORE/n/v
        if (d/'manifest.json').is_file():
            old=read_manifest(d)
            if old['sha512']==expected:
                h=hashlib.sha512()
                for part in old['parts']:h.update((d/part).read_bytes())
                if base64.b64encode(h.digest()).decode()==expected:
                    count+=1;continue
        d.mkdir(parents=True,exist_ok=True)
        for p in d.glob('part-*'):p.unlink()
        parts=[]
        with src.open('rb') as f:
            for i,b in enumerate(iter(lambda:f.read(CHUNK),b'')):
                p=f'part-{i:04d}'
                (d/p).write_bytes(b);parts.append(p)
        (d/'manifest.json').write_text(json.dumps(dict(id=n,version=v,sha512=expected,parts=parts),indent=2)+'\n')
        count+=1
    print('VENDORED exact NuGet packages:',count,'unavailable:',missing)
    if missing:raise SystemExit('Some original nupkg archives were unavailable; not claiming complete vendor coverage.')
if __name__=='__main__':
    if len(sys.argv)!=3:raise SystemExit('restore FEED | archive ASSETS')
    if sys.argv[1]=='restore':restore(Path(sys.argv[2]))
    elif sys.argv[1]=='archive':archive(Path(sys.argv[2]))
    else:raise SystemExit('Unknown mode')
