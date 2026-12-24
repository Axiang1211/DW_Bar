#!/usr/bin/env python3
"""Preview only: writes watch faces with DW Bar's complications into a simulator's face library.
usage: faces.py <sim data dir> <face spec json>"""
import sys, os, json, plistlib, glob, uuid, time
data, spec = sys.argv[1], json.loads(sys.argv[2])
N = data + '/Library/NanoTimeKit'
L = N + '/CollectionStores/GlobalStores/LibraryFaces'
desc = {}
for f in glob.glob(N + '/ComplicationCollectionStores/GlobalStores/WidgetComplications/ComplicationDescriptors/app.dwbar.ios.watchkitapp/*/descriptor'):
    raw = open(f, 'rb').read()
    try: d = json.loads(raw)
    except Exception: d = plistlib.loads(raw)
    desc[d['displayName']] = d['widgetDescriptor']
print('DESC', sorted(desc))
FACES = {
  'infograph': (30, {"analytics id": "whistler-analog", "customization": {"color": "white"}, "face type": "whistler-analog", "forMigration": False, "version": 4}),
  'shiba': (44, {"analytics id": "shiba", "bundle id": "com.apple.NTKShibaFaceBundle", "customization": {"color": "color 4", "style": "style 3"}, "face type": "bundle", "forMigration": False, "version": 4}),
}
if os.path.exists('/tmp/nike.json'): FACES['nike'] = tuple(json.load(open('/tmp/nike.json')))
style, face = FACES[spec['face']]
face = dict(face); face['metrics'] = {"dateCreated": time.time() - 978307200 if False else time.time(), "editedState": 2, "origin": 5}
if 'color' in spec: face['customization'] = dict(face['customization'], color=spec['color'])
c = {}
for slot, want in spec['slots'].items():
    m = [k for k in desc if want in k] if want else []
    if not m: print('MISSING', want); continue
    w = desc[m[0]]
    b = {k: (v if isinstance(v, str) else __import__('base64').b64encode(v).decode()) for k, v in w.items()}
    c[slot] = {"app": "app.dwbar.ios.watchkitapp", "descriptor": b, "extension": "app.dwbar.ios.watchkitapp", "type": 56}
face['complications'] = c
sel = open(L + '/selected-uuid.string').read().strip().strip('"')
man = plistlib.load(open(L + '/manifest.plist', 'rb'))
for m in man:
    if m['uuid'] == sel: m['style'] = style
plistlib.dump(man, open(L + '/manifest.plist', 'wb'))
json.dump(face, open(f'{L}/Faces/{sel}/face.json', 'w'))
print('WROTE', spec['face'], list(c))
