"""Splits data/transit.json.gz into one file per city plus a manifest, and
optionally uploads them to the Cloudflare R2 bucket the app downloads from.

  python3 tool/publish_data.py            # writes dist/data/
  python3 tool/publish_data.py --upload   # also uploads with wrangler

Uploading needs CLOUDFLARE_API_TOKEN (R2 write) and CLOUDFLARE_ACCOUNT_ID.
City files live under a versioned path and never change, so they are cached
for a year; manifest.json is uploaded last and is the only file revalidated.
"""
import collections, gzip, hashlib, json, os, re, subprocess, sys, unicodedata

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import normalize

SRC = 'data/transit.json.gz'
OUT = 'dist/data'
BUCKET = 'ghee-transit-data'


def slug(name):
    s = unicodedata.normalize('NFD', name.replace('Đ', 'D').replace('đ', 'd'))
    s = ''.join(c for c in s if not unicodedata.combining(c)).lower()
    return re.sub(r'[^a-z0-9]+', '-', s).strip('-')


def build():
    raw = open(SRC, 'rb').read()
    d = json.loads(gzip.decompress(raw))
    bad = normalize.check(d)
    if bad:
        sys.exit('\n'.join(bad[:50]) + f'\n{SRC}: {len(bad)} problem(s), nothing published')
    cities = {}
    for r in d['routes']:
        cities.setdefault(r['city'], []).append(r)
    slugs = collections.Counter(slug(c) for c in cities)
    if max(slugs.values()) > 1:
        sys.exit(f'city names that differ only in spelling: {[c for c in cities if slugs[slug(c)] > 1]}')
    blobs = []
    for city, routes in cities.items():
        local, out = {}, []
        for r in routes:
            r = dict(r)
            r['stops'] = [local.setdefault(s, len(local)) for s in r['stops']]
            out.append(r)
        # The fourth value is the stop's place in the full list: the app
        # uses it to merge stops shared between cities and to keep the order.
        stops = [d['stops'][s] + [s] for s in local]
        body = json.dumps(
            {'schema': d['schema'], 'city': city, 'stops': stops, 'routes': out},
            ensure_ascii=False, separators=(',', ':'),
        ).encode()
        blob = gzip.compress(body, 9, mtime=0)
        lats, lons = [s[0] for s in stops], [s[1] for s in stops]
        blobs.append((blob, {
            'id': slug(city),
            # south, west, north, east
            'bbox': [min(lats), min(lons), max(lats), max(lons)],
            'city': city, 'path': f'{slug(city)}.json.gz', 'bytes': len(blob),
            'sha256': hashlib.sha256(blob).hexdigest(),
            'routes': len(out), 'stops': len(stops),
        }))
    # The version names the bytes that are served, so a path never gets
    # different content, whatever gzip produced it.
    digest = hashlib.sha256(''.join(f['sha256'] for _, f in blobs).encode())
    version = d['generated'].replace('-', '') + '-' + digest.hexdigest()[:8]
    os.makedirs(f'{OUT}/v/{version}', exist_ok=True)
    files = []
    for blob, f in blobs:
        f['path'] = f'v/{version}/{f["path"]}'
        open(f'{OUT}/{f["path"]}', 'wb').write(blob)
        files.append(f)
    manifest = {
        'format': 1, 'schema': d['schema'], 'version': version, 'generated': d['generated'],
        'source': d['source'], 'files': files,
    }
    with open(f'{OUT}/manifest.json', 'w') as f:
        json.dump(manifest, f, ensure_ascii=False, indent=1)
    print(version, len(files), 'files', sum(x['bytes'] for x in files), 'bytes')
    return manifest


def put(key, content_type, cache):
    subprocess.run([
        'npx', '--yes', 'wrangler@4', 'r2', 'object', 'put', f'{BUCKET}/{key}',
        '--file', f'{OUT}/{key}', '--remote',
        '--content-type', content_type, '--cache-control', cache,
    ], check=True)


if __name__ == '__main__':
    m = build()
    if '--upload' in sys.argv:
        for f in m['files']:
            put(f['path'], 'application/gzip', 'public, max-age=31536000, immutable')
        put('manifest.json', 'application/json', 'public, max-age=300')
