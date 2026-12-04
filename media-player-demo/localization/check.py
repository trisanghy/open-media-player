import json, pathlib, re
data=json.loads((pathlib.Path(__file__).parent/'catalog.json').read_text())
keys=set(data['strings']['en'])
for lang in data['enabled']:
    assert set(data['strings'][lang])==keys, (lang,keys-set(data['strings'][lang]))
    for key in keys:
        assert set(re.findall(r'\{\d+\}',key))==set(re.findall(r'\{\d+\}',data['strings'][lang][key])), (lang,key)
assert data['default']=='en'
for lang, values in data['strings'].items():
    print(f'{lang}: {len(set(values)&keys)}/{len(keys)}', 'enabled' if lang in data['enabled'] else 'draft')
