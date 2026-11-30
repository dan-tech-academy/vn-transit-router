"""The data format every source must end up in, and the rules that get it there.

  python3 tool/normalize.py           # rewrite data/transit.json.gz in canonical form
  python3 tool/normalize.py --check   # fail when the file is invalid or not canonical

extract_osm.py, merge_schedule.py, fix_routes.py and import_gtfs.py all write
data/transit.json.gz; this is the last step after any of them, and
publish_data.py refuses to publish a file that does not pass. The format is
described in docs/data-format.md. Raise SCHEMA when a change is not readable by
released apps.
"""
import collections, gzip, json, math, re, sys, unicodedata

PATH = 'data/transit.json.gz'
SCHEMA = 1
MODES = ('bus', 'metro', 'ferry')
ROUTE_KEYS = ('city', 'id', 'ref', 'name', 'from', 'to', 'mode', 'net', 'op', 'col',
              'hw', 'oh', 'charge', 'src', 'stops', 'dist', 'idx', 'shape')
OPTIONAL_KEYS = ('sched', 'schedf')
TEXT_KEYS = ('city', 'ref', 'name', 'from', 'to', 'net', 'op', 'oh', 'charge', 'src', 'sched', 'schedf')
DAYS = ('Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su')

# Cities for routes extract_osm.py could not place (city "Khác").
EXTRA_CITIES = [('Đồng Hới - Quảng Bình', 17.468, 106.622)]
CSS_COLOURS = {
    'black': '#000000', 'white': '#ffffff', 'red': '#ff0000', 'green': '#008000',
    'blue': '#0000ff', 'yellow': '#ffff00', 'orange': '#ffa500', 'purple': '#800080',
    'aqua': '#00ffff', 'cyan': '#00ffff', 'lime': '#00ff00', 'pink': '#ffc0cb',
    'brown': '#a52a2a', 'gray': '#808080', 'grey': '#808080', 'teal': '#008080',
    'navy': '#000080', 'maroon': '#800000', 'magenta': '#ff00ff',
}
# Abbreviations spelled out in operator names, in this order.
OP_WORDS = [
    (r'CPVT', 'Cổ phần Vận tải'), (r'DVVT', 'Dịch vụ Vận tải'), (r'Cty', 'Công ty'),
    (r'CP', 'Cổ phần'), (r'VT', 'Vận tải'), (r'DV', 'Dịch vụ'), (r'HTX', 'Hợp tác xã'),
]
# Operators that are one company under several names; keys are _alias_key().
OP_ALIASES = {
    'congtycophanxekhachhanoi': 'Công ty Cổ phần Xe khách Hà Nội',
    'xinghiepxakhachnamhanoi': 'Xí nghiệp Xe khách Nam Hà Nội',
    'xinghiepbuyt1010': 'Xí nghiệp Xe buýt 10-10',
    'xinghiepxebuyt1010hanoi': 'Xí nghiệp Xe buýt 10-10',
    'congtycophanxedien': 'Công ty Cổ phần Xe điện Hà Nội',
    'congtytnhhdichvuvantaisinhthaivinbus': 'VinBus',
    'congtytnhhvantaisinhthaivinbus': 'VinBus',
    'futabuslines': 'FUTA Bus Lines',
    'various': '', 'quachgiabbq': '',
}
PLACEHOLDERS = {'shuttle starting point', 'shuttle destination'}

_INVISIBLE = re.compile('[\u200b-\u200f\u2060\ufeff\u00ad]')
# Times after midnight of the same service day are written past 24:00
# ("05:00-25:00", "24:30").
_TIME = r'[0-2]\d:[0-5]\d'
_SPAN = rf'{_TIME}(?:-{_TIME})?'
_DAY = '(?:' + '|'.join(DAYS) + ')'
_DAYSPEC = rf'{_DAY}(?:-{_DAY})?(?:,{_DAY}(?:-{_DAY})?)*'
OH_RULE = re.compile(rf'(?:{_DAYSPEC} )?{_SPAN}(?:,{_SPAN})*')
CHARGE = re.compile(r'[1-9]\d*(?:-[1-9]\d*)? VND')
COLOUR = re.compile(r'#[0-9a-f]{6}')


def text(s):
    """NFC, no invisible characters, single spaces, trimmed."""
    s = _INVISIBLE.sub('', unicodedata.normalize('NFC', s or ''))
    return ' '.join(s.split())


_TONES = '\u0300\u0301\u0303\u0309\u0323'


def name_key(s):
    """Same for names that differ only in case, punctuation, spacing or where
    the tone mark sits ("Hoà"/"Hòa"). Tones and other accents still count:
    "Tân Quy" and "Tân Quý" are different places."""
    out = []
    for word in re.findall(r'\w+', unicodedata.normalize('NFC', s.lower())):
        word = unicodedata.normalize('NFD', word)
        out.append(''.join(c for c in word if c not in _TONES) + ''.join(sorted(c for c in word if c in _TONES)))
    return unicodedata.normalize('NFC', ' '.join(out))


def _alias_key(s):
    s = unicodedata.normalize('NFD', s.lower().replace('đ', 'd'))
    return ''.join(c for c in s if c.isalnum())


def colour(s):
    s = text(s).lower()
    s = CSS_COLOURS.get(s, s)
    if re.fullmatch(r'#?[0-9a-f]{3}', s):
        s = '#' + ''.join(c * 2 for c in s.lstrip('#'))
    if re.fullmatch(r'[0-9a-f]{6}', s):
        s = '#' + s
    return s if COLOUR.fullmatch(s) else ''


def charge(s):
    """"7000 VND" or "15000-22000 VND"; amounts in other currencies are dropped."""
    for part in text(s).split(';'):
        if not re.search(r'VND|đ|₫', part, re.I):
            continue
        nums = [int(re.sub(r'[.,\s]', '', n))
                for n in re.findall(r'\d{1,3}(?:[.,]\d{3})+|\d+', part)]
        nums = [n for n in nums if n > 0]
        if nums:
            lo, hi = min(nums), max(nums)
            return f'{lo} VND' if lo == hi else f'{lo}-{hi} VND'
    return ''


def opening_hours(s):
    """"Mo-Fr 05:00-21:00; Sa 07:00,17:15": the subset of the OpenStreetMap
    opening_hours syntax the app reads. Unreadable values are returned as they
    are, so that the check reports them instead of silently losing hours."""
    rules = []
    for rule in text(s).split(';'):
        rule = re.sub(r'\b(mo|tu|we|th|fr|sa|su)\b', lambda m: m[1].capitalize(), rule.strip(), flags=re.I)
        rule = re.sub(r'\s*([-,])\s*', r'\1', rule)
        rule = re.sub(r'(?<![\d:])(\d):(\d\d)', r'0\1:\2', rule)
        if rule:
            rules.append(rule)
    return '; '.join(rules)


def operator(s):
    out = []
    for name in text(s).split(';'):
        name = text(name).rstrip('.')
        name = re.sub(r'\s*&\s*', ' và ', name)
        for short, full in OP_WORDS:
            name = re.sub(rf'(?<!\w){short}(?!\w)', full, name)
        name = OP_ALIASES.get(_alias_key(name), name)
        if name and name not in out:
            out.append(name)
    return ';'.join(out)


def _one_spelling(names):
    """Maps every spelling of a name to the most used one."""
    seen = collections.defaultdict(collections.Counter)
    for n in names:
        if n:
            seen[name_key(n)][n] += 1
    best = {k: max(c, key=lambda n: (c[n], sum(ch.isupper() for ch in n), n)) for k, c in seen.items()}
    return lambda n: best.get(name_key(n), n) if n else n


def hav(a, b):
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 12742000 * math.asin(math.sqrt(h))


def normalize(d):
    """Puts [d] in canonical form in place. Running it twice changes nothing."""
    d['schema'] = SCHEMA
    stops = d['stops']
    for s in stops:
        s[0], s[1], s[2] = round(s[0], 6), round(s[1], 6), text(s[2])
    stop_name = _one_spelling(s[2] for s in stops)
    for s in stops:
        s[2] = stop_name(s[2])
    for r in d['routes']:
        for k in TEXT_KEYS:
            if k in r or k not in OPTIONAL_KEYS:
                r[k] = text(r.get(k))
        r['src'] = r['src'] or 'osm'
        r['col'] = colour(r['col'])
        r['charge'] = charge(r['charge'])
        r['oh'] = opening_hours(r['oh'])
        r['op'] = operator(r['op'])
        r['hw'] = r['hw'] if isinstance(r.get('hw'), int) and r['hw'] > 0 else None
        for k in ('from', 'to'):
            r[k] = '' if r[k].lower() in PLACEHOLDERS else stop_name(r[k])
        if r['city'] == 'Khác':
            mid = stops[r['stops'][len(r['stops']) // 2]]
            for name, la, lo in EXTRA_CITIES:
                if hav(mid, (la, lo)) < 70000:
                    r['city'] = name
    op = _one_spelling(o for r in d['routes'] for o in r['op'].split(';'))
    for r in d['routes']:
        r['op'] = ';'.join(dict.fromkeys(op(o) for o in r['op'].split(';')))
    d['routes'] = [{k: r[k] for k in ROUTE_KEYS + OPTIONAL_KEYS if k in r} for r in d['routes']]
    return d


def shape_points(s):
    """Number of points in an encoded polyline, or -1 when it does not decode."""
    n = shift = 0
    for c in s:
        v = ord(c) - 63
        if not 0 <= v < 64:
            return -1
        if v & 0x20:
            shift += 1
        else:
            n += 1; shift = 0
    return n // 2 if shift == 0 and n % 2 == 0 else -1


def validate(d):
    """Problems that make [d] unfit to publish; empty when it is fine."""
    bad = []
    if d.get('schema') != SCHEMA:
        bad.append(f'schema is {d.get("schema")!r}, expected {SCHEMA}')
    if not re.fullmatch(r'\d{4}-\d\d-\d\d', str(d.get('generated'))):
        bad.append('generated is not YYYY-MM-DD')
    if not d.get('source'):
        bad.append('source is empty')
    stops = d.get('stops', [])
    for i, s in enumerate(stops):
        ok = (isinstance(s, list) and len(s) == 3 and isinstance(s[2], str)
              and all(isinstance(v, (int, float)) for v in s[:2]))
        if not ok:
            bad.append(f'stop {i}: not [lat, lon, name]')
        elif not (8 <= s[0] <= 24 and 102 <= s[1] <= 110):
            bad.append(f'stop {i}: {s[0]},{s[1]} is outside Vietnam')
        elif s[2] != text(s[2]):
            bad.append(f'stop {i}: name {s[2]!r} is not clean text')
    ids = collections.Counter(r.get('id') for r in d.get('routes', []))
    for n, r in enumerate(d.get('routes', [])):
        at = f'route {n} ({r.get("city")} {r.get("ref")} id {r.get("id")})'
        err = lambda m: bad.append(f'{at}: {m}')
        missing = [k for k in ROUTE_KEYS if k not in r]
        extra = [k for k in r if k not in ROUTE_KEYS + OPTIONAL_KEYS]
        if missing or extra:
            err(f'missing {missing}, unknown {extra}')
            continue
        for k in TEXT_KEYS:
            if k in r and (not isinstance(r[k], str) or r[k] != text(r[k])):
                err(f'{k} {r[k]!r} is not clean text')
        if not isinstance(r['id'], int) or isinstance(r['id'], bool) or ids[r['id']] > 1:
            err('id is not a unique integer')
        if not r['city'] or not r['name'] or not r['src']:
            err('city, name and src must not be empty')
        if r['mode'] not in MODES:
            err(f'mode {r["mode"]!r}')
        if r['col'] and not COLOUR.fullmatch(r['col']):
            err(f'col {r["col"]!r} is not #rrggbb')
        if r['charge'] and not CHARGE.fullmatch(r['charge']):
            err(f'charge {r["charge"]!r} is not "N VND" or "N-M VND"')
        if r['hw'] is not None and not (isinstance(r['hw'], int) and 1 <= r['hw'] <= 720):
            err(f'hw {r["hw"]!r} is not 1..720 minutes or null')
        if r['oh'] and not all(OH_RULE.fullmatch(x) for x in r['oh'].split('; ')):
            err(f'oh {r["oh"]!r} is not in the supported form')
        st, dist, idx = r['stops'], r['dist'], r['idx']
        ints = all(isinstance(x, list) and all(isinstance(v, int) for v in x) for x in (st, dist, idx))
        if not ints or not (len(st) == len(dist) == len(idx) >= 2):
            err('stops, dist and idx must be integer lists of one length, 2 or more')
            continue
        if any(not 0 <= s < len(stops) for s in st):
            err('stops refers to a stop that does not exist')
        if dist[0] != 0 or any(b < a for a, b in zip(dist, dist[1:])):
            err('dist must start at 0 and never decrease')
        points = shape_points(r['shape']) if isinstance(r['shape'], str) else -1
        if points < 2:
            err('shape is not an encoded polyline of 2 or more points')
        elif idx[0] < 0 or idx[-1] >= points or any(b < a for a, b in zip(idx, idx[1:])):
            err('idx must be non-decreasing positions in shape')
    return bad


def load(path=PATH):
    return json.load(gzip.open(path, 'rt', encoding='utf-8'))


def save(d, path=PATH):
    d = {k: d[k] for k in ('schema', 'generated', 'source', 'stops', 'routes')}
    with gzip.open(path, 'wt', encoding='utf-8') as f:
        json.dump(d, f, ensure_ascii=False, separators=(',', ':'))


def check(d):
    """validate(), plus a complaint when normalize() would still change [d]."""
    bad = validate(d)
    if not bad and normalize(json.loads(json.dumps(d))) != d:
        bad.append('not in canonical form: run python3 tool/normalize.py')
    return bad


if __name__ == '__main__':
    d = load()
    write = '--check' not in sys.argv
    bad = check(normalize(d) if write else d)
    for b in bad[:50]:
        print(b, file=sys.stderr)
    if bad:
        sys.exit(f'{len(bad)} problem(s) in {PATH}' + (', file left as it was' if write else ''))
    if write:
        save(d)
    print(f'{PATH}: schema {SCHEMA}, {len(d["routes"])} routes, {len(d["stops"])} stops, ok')
