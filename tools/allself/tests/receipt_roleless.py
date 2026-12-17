#!/usr/bin/env python3
"""Run the generated receipt JavaScript against a role-less minimized DOM."""
import base64
import io
import json
import pathlib
import re
import subprocess
import sys
import tempfile
import zipfile
from unittest.mock import patch

installer = pathlib.Path(sys.argv[1]).read_text()
match = re.search(r"^b=base64\.b64decode\('([A-Za-z0-9+/=]+)'\)$", installer, re.M)
assert match, 'missing installer payload'
with zipfile.ZipFile(io.BytesIO(base64.b64decode(match[1], validate=True))) as archive:
    web = archive.read('web.py')
    with tempfile.TemporaryDirectory() as tmp:
        pathlib.Path(tmp, 'web.py').write_bytes(web)
        sys.path.insert(0, tmp)
        import web as allself

route = 'https://chatgpt.com/g/g-p-omp/c/test'
script = allself.LABEL_RECEIPT_478_JS.replace(
    '})(ROUTE,PROMPT,NAMES)', '})(' + ','.join(map(json.dumps, [route, 'alo', []])) + ')'
)
js = r'''
const source = JSON.parse(process.argv[1]);
const assert = require('assert');
const text = v => ({nodeType:3,nodeValue:v});
const node = (tag, children=[]) => ({nodeType:1,tagName:tag,childNodes:children,
  matches(sel){return (tag==='FORM'||tag==='BUTTON') && /form|button/.test(sel)},
  closest(){return null},querySelectorAll(){return []},parentElement:null});
const root = node('MAIN',[node('P',[text('previous conversation')]),node('P',[text('alo')])]);
root.innerText='';
const editor={textContent:'alo',closest(){return null},parentElement:null};
const document={querySelector(sel){return sel==='#thread'?root:null},querySelectorAll(sel){
  if(sel==='#prompt-textarea')return [editor];
  if(sel==='#thread,main,[role="main"]')return [root];
  return [];
}};
const getComputedStyle = () => ({display:'block',visibility:'hidden'});
const location={href:'https://chatgpt.com/g/g-p-omp/c/test'};
function probe(){return JSON.parse(eval(source))}
const before=probe();
assert.strictEqual(before.roleless.count,1);assert.strictEqual(before.empty,false);
root.childNodes.push(node('P',[text('alo')]));
const notCleared=probe();assert.strictEqual(notCleared.roleless.count,2);assert.strictEqual(notCleared.empty,false);
editor.textContent='';
const after=probe();assert.strictEqual(after.roleless.count,2);assert.strictEqual(after.empty,true);
location.href='https://chatgpt.com/g/g-p-omp/c/other';
assert.deepStrictEqual(probe(),{});
console.log(JSON.stringify({before,notCleared,after}));
'''
run = subprocess.run(['node', '-e', js, json.dumps(script)], check=True, capture_output=True, text=True)
observed = json.loads(run.stdout)
t = ('1', '2', route)
with patch.object(allself, 'label_probe478', return_value=observed['before']):
    base = allself.label_baseline478(t, 'alo', [])
assert allself.label_delta478(observed['after'], base)
assert not allself.label_delta478(observed['notCleared'], base)
assert not allself.label_delta478(observed['before'], base)
print('ROLELESS_DOM_RECEIPT_557_OK')
