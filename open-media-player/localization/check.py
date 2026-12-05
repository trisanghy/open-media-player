import json, pathlib, re
data=json.loads((pathlib.Path(__file__).parent/'catalog.json').read_text())
keys=set(data['strings']['en'])
preview=set(data.get('preview',[]))
assert {'en','vi'}.issubset(data['enabled'])
assert not {'en','vi'} & preview
assert preview.issubset(data['enabled'])
for lang in data['enabled']:
    values=data['strings'][lang]
    actual=set(values)
    assert actual <= keys, (lang,actual-keys)
    if lang in preview:
        assert len(actual)>=125, (lang,len(actual))
        assert 'Beta' in data['languages'][lang] and 'fallback' in data['languages'][lang]
        assert {'Home','Library','Music','Videos','Photos','Interface language','Play / Pause','Settings','IPTV / Streams'}.issubset(actual)
    else:
        assert actual==keys, (lang,keys-actual)
    for key in actual:
        assert values[key].strip(), (lang,key)
        assert set(re.findall(r'\{\d+\}',key))==set(re.findall(r'\{\d+\}',values[key])), (lang,key)
assert data['default']=='en'
for lang, values in data['strings'].items():
    status='preview (English fallback)' if lang in preview else 'complete' if lang in data['enabled'] else 'draft'
    print(f'{lang}: {len(set(values)&keys)}/{len(keys)} {status}')
