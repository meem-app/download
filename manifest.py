"""latest.json: what the page needs to download the APK itself, piece by piece
(design/app_map/download.py). Browsers that split a big download in three can
lose a part of it, so each piece carries its own sha-256.
  manifest.py <tag>   prints the json of a released tag
"""
import hashlib
import json
import subprocess
import sys

git = lambda *a: subprocess.run(['git', *a], check=True, capture_output=True).stdout
tag = sys.argv[1]
commit = git('rev-parse', tag + '^{commit}').decode().strip()
names = sorted(n for n in git('ls-tree', '-r', '--name-only', commit, 'parts/').decode().split())
whole, parts, size = hashlib.sha256(), [], 0
for n in names:
    b = git('show', f'{commit}:{n}')
    whole.update(b)
    size += len(b)
    parts.append([n, len(b), hashlib.sha256(b).hexdigest()])
assert whole.hexdigest() == git('show', f'{commit}:meem.apk.sha256').decode().split()[0], 'the pieces are not the APK'
print(json.dumps(dict(tag=tag, commit=commit, size=size, sha256=whole.hexdigest(), parts=parts), indent=0))
