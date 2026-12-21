"""Build site/index.html from out/lines.json and copy the audio."""
import json, shutil, os, sys
batch = sys.argv[1] if len(sys.argv) > 1 else "seed7"
src = os.environ.get('SRC', 'out')
note = sys.argv[2] if len(sys.argv) > 2 else ''
d = json.load(open(f'{src}/lines.json'))
keep = ['id', 'name', 'style', 'progression', 'chords', 'bpm', 'swing', 'notes', 'wildcard', 'horns']
import os
data = {'batch': batch, 'note': note, 'lines': [{k: l.get(k, False) for k in keep} for l in d['lines']]}
for l in data['lines']:
    l['notes'] = [{k: n[k] for k in ('bar', 'slot', 'kind', 'pitch', 'dur', 'root')} for n in l['notes']]
if os.path.exists(f'{src}/pairs.json'):
    data['pairs'] = json.load(open(f'{src}/pairs.json'))
data['abOnly'] = bool(os.environ.get('AB_ONLY'))
html = open(os.environ.get('TEMPLATE', 'page_template.html')).read().replace('/*DATA*/', json.dumps(data, separators=(',', ':')).replace('<', '\\u003c'))
OUTDIR = os.environ.get('OUTDIR', 'site')
os.makedirs(OUTDIR, exist_ok=True)
open(f'{OUTDIR}/index.html', 'w').write(html)
shutil.rmtree(f'{OUTDIR}/audio', ignore_errors=True)
shutil.copytree(f'{src}/audio', f'{OUTDIR}/audio')
open('/tmp/check.js', 'w').write(html.split('<script>')[-1].split('</script>')[0])
