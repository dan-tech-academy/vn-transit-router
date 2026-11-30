"""Adds the lines of a GTFS feed (folder or .zip) to data/transit.json.gz.

  python3 tool/import_gtfs.py feed.zip --city "TP. Hồ Chí Minh" --feed hcmc-bus
      [--network "Xe buýt Thành phố Hồ Chí Minh"] [--replace] [--date 2027-01-31]

Every direction of every route becomes one entry, with the stop sequence most
of its trips follow. Hours come from frequencies.txt, or from the first-stop
departures in stop_times.txt and the service days in calendar.txt.
Lines imported earlier from the same --feed are replaced. With --replace, lines
from other sources with the same mode and number in that city are removed too,
so an official feed takes over from OpenStreetMap line by line (lines without
a number are never matched).
The result goes through normalize.py and is only written when it is valid.
"""
import argparse, collections, csv, datetime, io, math, os, statistics, sys, zipfile, zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import normalize
from normalize import DAYS, hav

# https://gtfs.org/documentation/schedule/reference/#routestxt, with the
# extended types of the same families.
def mode_of(route_type):
    t = int(route_type)
    if t in (3, 11) or 200 <= t < 300 or 700 <= t < 900: return 'bus'  # 2xx: coach
    if t in (0, 1, 2, 12) or 100 <= t < 200 or 300 <= t < 700 or 900 <= t < 1000: return 'metro'
    if t == 4 or 1000 <= t < 1100 or 1200 <= t < 1300: return 'ferry'
    return None


def read(feed, name):
    """Rows of one GTFS table; empty when the feed does not have it."""
    try:
        if os.path.isdir(feed):
            with open(os.path.join(feed, name), 'rb') as f:
                raw = f.read()
        else:
            with zipfile.ZipFile(feed) as z:
                raw = z.read(next(n for n in z.namelist() if n.split('/')[-1] == name))
    except (FileNotFoundError, StopIteration):
        return []
    rows = csv.DictReader(io.StringIO(raw.decode('utf-8-sig')))
    return [{k.strip(): (v or '').strip() for k, v in row.items() if k} for row in rows]


def minutes(hms):
    h, m = hms.split(':')[:2]
    return int(h) * 60 + int(m)


def seconds(hms):
    h, m, sec = (hms.split(':') + ['0'])[:3]
    return int(h) * 3600 + int(m) * 60 + int(sec)


def hhmm(m):
    return f'{m // 60:02d}:{m % 60:02d}'


def enc(pts):
    out = []; pl = po = 0
    for la, lo in pts:
        a = round(la * 1e5); o = round(lo * 1e5)
        for v in (a - pl, o - po):
            v = ~(v << 1) if v < 0 else v << 1
            while v >= 0x20: out.append(chr((0x20 | (v & 0x1f)) + 63)); v >>= 5
            out.append(chr(v + 63))
        pl, po = a, o
    return ''.join(out)


LAST = 29 * 60 + 59  # latest time the format can write


def along(a, b, p):
    """How far along the segment a-b (0..1) the point nearest to p is."""
    k = math.cos(math.radians(a[0]))
    dx, dy = (b[1] - a[1]) * k, b[0] - a[0]
    n = dx * dx + dy * dy
    return 0.0 if n == 0 else min(1.0, max(0.0, (((p[1] - a[1]) * k) * dx + (p[0] - a[0]) * dy) / n))


def hours(departures, ranges):
    """(opening hours, headway) from, per weekday, the departures and the
    (start, end, headway) frequency ranges at the first stop."""
    specs, gaps = [], []
    # A day whose runs all start after midnight ("25:10") is really the next
    # morning: an empty day would read as "runs at any time".
    departures = [list(x) for x in departures]; ranges = [list(x) for x in ranges]
    moved = [day for day in range(7)
             if (departures[day] or ranges[day]) and min([*departures[day], *(a for a, _, _ in ranges[day])]) >= 1440]
    late = [(departures[day], ranges[day]) for day in moved]
    for day in moved:
        departures[day], ranges[day] = [], []
    for day, (dep, rng) in zip(moved, late):
        departures[(day + 1) % 7] += [t - 1440 for t in dep]
        ranges[(day + 1) % 7] += [(a - 1440, b - 1440, h) for a, b, h in rng]
    for day in range(7):
        # A run that starts after midnight is left out: the format has no
        # way to write it on the day it belongs to.
        rs = sorted({r for r in ranges[day] if r[0] < 1440})
        dep = sorted({t for t in departures[day] if t < 1440 and not any(a <= t <= b for a, b, _ in rs)})
        gaps += [h for _, _, h in rs]
        # A service day that runs on past midnight ends after 24:00.
        late = sorted(set(departures[day]))
        step = [b - a for a, b in zip(late, late[1:])]
        # Regular departures become a range; a long break in the day (night
        # trips, then nothing until morning) keeps them as single times.
        if len(dep) >= 6 and not rs and max(step) <= max(4 * statistics.median(step), 60):
            spans = [f'{hhmm(late[0])}-{hhmm(min(late[-1], LAST))}']
            gaps += step
        else:
            spans = [hhmm(a) if a == b else f'{hhmm(a)}-{hhmm(min(b, LAST))}' for a, b, _ in rs] + [hhmm(t) for t in dep]
        specs.append(','.join(spans))
    rules, day = [], 0
    while day < 7:
        end = day
        while end < 6 and specs[end + 1] == specs[day]:
            end += 1
        if specs[day]:
            days = DAYS[day] if end == day else f'{DAYS[day]}-{DAYS[end]}'
            rules.append(f'{days} {specs[day]}')
        day = end + 1
    return '; '.join(rules), (max(1, round(statistics.median(gaps))) if gaps else None)


def convert(feed, city, feed_name, network=''):
    """(stops, routes) of the feed; routes refer to positions in stops."""
    agencies = {a.get('agency_id', ''): a.get('agency_name', '') for a in read(feed, 'agency.txt')}
    gstops = {s['stop_id']: s for s in read(feed, 'stops.txt')}
    trips = {t['trip_id']: t for t in read(feed, 'trips.txt')}
    times = collections.defaultdict(list)
    for st in read(feed, 'stop_times.txt'):
        times[st['trip_id']].append((int(st['stop_sequence']), st['stop_id'],
                                     st.get('departure_time') or st.get('arrival_time') or ''))
    shapes = collections.defaultdict(list)
    for p in read(feed, 'shapes.txt'):
        shapes[p['shape_id']].append((int(p['shape_pt_sequence']), float(p['shape_pt_lat']), float(p['shape_pt_lon'])))
    service = {c['service_id']: [d for d, k in enumerate(
        ('monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday')) if c.get(k) == '1']
        for c in read(feed, 'calendar.txt')}
    # A service that exists only as added dates runs on the weekdays of those dates.
    for c in read(feed, 'calendar_dates.txt'):
        if c.get('exception_type') == '1' and c['service_id'] not in service:
            day = datetime.datetime.strptime(c['date'], '%Y%m%d').weekday()
            added = service.setdefault(('dates', c['service_id']), [])
            if day not in added:
                added.append(day)
    service.update({k[1]: sorted(v) for k, v in list(service.items()) if isinstance(k, tuple)})
    freq = collections.defaultdict(list)
    for f in read(feed, 'frequencies.txt'):
        start, end, every = seconds(f['start_time']), seconds(f['end_time']), max(60, int(f['headway_secs']))
        # end_time is exclusive in GTFS; the app's ranges include their end.
        if end > start:
            last = start + (end - start - 1) // every * every
            freq[f['trip_id']].append((start // 60, last // 60, round(every / 60)))
    price = {f['fare_id']: float(f['price']) for f in read(feed, 'fare_attributes.txt')
             if f.get('currency_type', '').upper() == 'VND'}
    fares = collections.defaultdict(set)
    for rule in read(feed, 'fare_rules.txt'):
        if rule['fare_id'] in price:
            fares[rule.get('route_id', '')].add(price[rule['fare_id']])

    by_line = collections.defaultdict(lambda: collections.defaultdict(list))
    for t in trips.values():
        seq = sorted(times.get(t['trip_id'], []))
        if len(seq) >= 2:
            by_line[(t['route_id'], t.get('direction_id', ''))][tuple(s for _, s, _ in seq)].append((t, seq))
    at = lambda sid: (float(gstops[sid]['stop_lat']), float(gstops[sid]['stop_lon']))
    # Without direction_id, trips that start nearer the end of the line's main
    # stop sequence than its start are the return direction.
    for rid in {rid for rid, d in by_line if d == ''}:
        patterns = by_line.pop((rid, ''))
        main = max(patterns, key=lambda p: (len(patterns[p]), len(p)))
        for p, ts in patterns.items():
            back = hav(at(p[0]), at(main[-1])) < hav(at(p[0]), at(main[0]))
            by_line[(rid, '1' if back else '0')][p] += ts

    stops, where, routes, skipped = [], {}, [], 0
    def stop(sid):
        s = gstops[sid]
        key = (round(float(s['stop_lat']), 6), round(float(s['stop_lon']), 6), s.get('stop_name', ''))
        if key not in where:
            where[key] = len(stops); stops.append(list(key))
        return where[key]

    for r in read(feed, 'routes.txt'):
        mode = mode_of(r.get('route_type') or '3')
        for direction in sorted(d for rid, d in by_line if rid == r['route_id']):
            patterns = by_line[(r['route_id'], direction)]
            pattern = max(patterns, key=lambda p: (len(patterns[p]), len(p)))
            if mode is None:
                skipped += 1; continue
            seq = list(pattern)
            first = patterns[pattern][0][0]
            pts = [at(s) for s in seq]
            shape = [(la, lo) for _, la, lo in sorted(shapes.get(first.get('shape_id', ''), []))]
            if len(shape) < 2:
                shape = pts
            cum = [0]
            for a, b in zip(shape, shape[1:]):
                cum.append(cum[-1] + hav(a, b))
            idx, dist, seg, done = [], [], 0, 0.0
            for p in pts:
                # Nearest point on the shape, not before the previous stop.
                best = None
                for i in range(seg, len(shape) - 1):
                    t = along(shape[i], shape[i + 1], p)
                    q = (shape[i][0] + t * (shape[i + 1][0] - shape[i][0]), shape[i][1] + t * (shape[i + 1][1] - shape[i][1]))
                    d = hav(p, q)
                    if best is None or d < best[0]:
                        best = (d, i, t)
                _, seg, t = best
                done = max(done, cum[seg] + t * (cum[seg + 1] - cum[seg]))
                idx.append(max(idx[-1] if idx else 0, seg + (t > 0.5))); dist.append(done)
            departures = [[] for _ in range(7)]; ranges = [[] for _ in range(7)]
            for t, tseq in patterns[pattern]:
                for day in service.get(t.get('service_id', ''), range(7)):
                    if t['trip_id'] in freq:
                        ranges[day] += freq[t['trip_id']]
                    elif tseq[0][2]:
                        departures[day].append(minutes(tseq[0][2]))
            oh, hw = hours(departures, ranges)
            amounts = fares.get(r['route_id']) or fares.get('') or \
                (set(price.values()) if price and not fares else set())
            lo, hi = (round(min(amounts)), round(max(amounts))) if amounts else (0, 0)
            ends = [gstops[seq[0]].get('stop_name', ''), gstops[seq[-1]].get('stop_name', '')]
            operator = agencies.get(r.get('agency_id', ''), '') or next(iter(agencies.values()), '')
            colour = r.get('route_color', '')
            routes.append({
                'city': city,
                'id': 10 ** 12 + zlib.crc32(f'{feed_name}/{r["route_id"]}/{direction}'.encode()),
                'ref': r.get('route_short_name', ''),
                'name': r.get('route_long_name') or ' - '.join(ends),
                'from': ends[0], 'to': ends[1], 'mode': mode,
                'net': network or operator, 'op': operator,
                'col': colour if colour.startswith('#') or not colour else '#' + colour,
                'hw': hw, 'oh': oh,
                'charge': '' if not lo else f'{lo} VND' if lo == hi else f'{lo}-{hi} VND',
                'src': f'gtfs:{feed_name}',
                'stops': [stop(s) for s in seq],
                'dist': [round(m - dist[0]) for m in dist], 'idx': idx, 'shape': enc(shape),
            })
    return stops, routes, skipped


def merge(d, stops, routes, replace=False):
    """Puts the converted lines in [d]; returns how many old lines were removed."""
    src = {r['src'] for r in routes}
    taken = {(r['city'], r['mode'], r['ref']) for r in routes if r['ref']} if replace else set()
    keep = [r for r in d['routes']
            if r.get('src', 'osm') not in src and (r['city'], r['mode'], r['ref']) not in taken]
    removed = len(d['routes']) - len(keep)
    # Existing stops keep their place: the app orders and merges stops by it.
    where = {(s[0], s[1], normalize.name_key(s[2])): i for i, s in enumerate(d['stops'])}
    local = []
    for s in stops:
        key = (s[0], s[1], normalize.name_key(s[2]))
        if key not in where:
            where[key] = len(d['stops']); d['stops'].append(s)
        local.append(where[key])
    for r in routes:
        r['stops'] = [local[s] for s in r['stops']]
    d['routes'] = keep + routes
    return removed


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('gtfs'); ap.add_argument('--city', required=True)
    ap.add_argument('--feed', required=True, help='short name of the source, kept on every line as gtfs:<feed>')
    ap.add_argument('--network', default=''); ap.add_argument('--replace', action='store_true')
    ap.add_argument('--date', help='new "generated" date (YYYY-MM-DD)')
    a = ap.parse_args()
    d = normalize.normalize(normalize.load())
    stops, routes, skipped = convert(a.gtfs, a.city, a.feed, a.network)
    if not routes:
        sys.exit('no usable routes in the feed')
    removed = merge(d, stops, routes, a.replace)
    credit = f'{a.feed} (GTFS)'
    if credit not in d['source']:
        d['source'] += '; ' + credit
    if a.date:
        d['generated'] = a.date
    bad = normalize.check(normalize.normalize(d))
    if bad:
        sys.exit('\n'.join(bad[:50]) + f'\n{len(bad)} problem(s), nothing written')
    normalize.save(d)
    print(f'{len(routes)} route directions imported, {removed} replaced, {skipped} skipped (unsupported type)')
