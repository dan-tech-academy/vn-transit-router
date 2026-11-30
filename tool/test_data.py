"""python3 -m unittest tool/test_data.py"""
import os, sys, tempfile, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import import_gtfs, normalize as n

FEED = {
    'agency.txt': 'agency_id,agency_name,agency_url,agency_timezone\nA,Cty CP  Xe Buýt Mẫu,http://x,Asia/Ho_Chi_Minh\n',
    'routes.txt': 'route_id,agency_id,route_short_name,route_long_name,route_type,route_color\n'
                  'R1,A,01,Bến Thành - Chợ Lớn,3,1601D3\nR9,A,C,Cáp treo,6,\n',
    'stops.txt': 'stop_id,stop_name,stop_lat,stop_lon\n'
                 'S1,Bến Thành,10.7725,106.698\nS2,Nguyễn Trãi,10.765,106.685\nS3,Chợ Lớn,10.752,106.66\n',
    'calendar.txt': 'service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\n'
                    'WD,1,1,1,1,1,0,0,20270101,20271231\nSA,0,0,0,0,0,1,0,20270101,20271231\n',
    'trips.txt': 'route_id,service_id,trip_id,direction_id,shape_id\n'
                 + ''.join(f'R1,WD,T{i},0,SH\n' for i in range(8))
                 + 'R1,SA,TS,0,SH\nR1,WD,TB,1,\nR1,WD,TX,0,SH\nR9,WD,TC,0,\n',
    'stop_times.txt': 'trip_id,arrival_time,departure_time,stop_id,stop_sequence\n'
                      + ''.join(f'T{i},0{5 + i // 4}:{i % 4 * 15:02d}:00,0{5 + i // 4}:{i % 4 * 15:02d}:00,S1,1\n'
                                f'T{i},06:00:00,06:00:00,S2,2\nT{i},06:10:00,06:10:00,S3,3\n' for i in range(8))
                      + 'TS,07:00:00,07:00:00,S1,1\nTS,07:10:00,07:10:00,S2,2\nTS,07:20:00,07:20:00,S3,3\n'
                        'TB,05:30:00,05:30:00,S3,1\nTB,05:50:00,05:50:00,S1,2\n'
                        'TX,09:00:00,09:00:00,S1,1\nTX,09:20:00,09:20:00,S3,2\n'
                        'TC,09:00:00,09:00:00,S1,1\nTC,09:20:00,09:20:00,S3,2\n',
    'shapes.txt': 'shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\n'
                  'SH,10.7725,106.698,1\nSH,10.77,106.69,2\nSH,10.765,106.685,3\nSH,10.752,106.66,4\n',
    'fare_attributes.txt': 'fare_id,price,currency_type,payment_method,transfers\nF,7000,VND,0,0\n',
    'fare_rules.txt': 'fare_id,route_id\nF,R1\n',
}


def base():
    return {'generated': '2027-01-01', 'source': 'test', 'stops': [
        [10.7725, 106.698, 'Bến Thành'], [10.76, 106.68, 'Chợ  Lớn'], [10.75, 106.66, 'Chợ Lớn'], [10.75, 106.65, 'chợ lớn'],
    ], 'routes': [{
        'city': 'TP. Hồ Chí Minh', 'id': 1, 'ref': '01', 'name': 'Tuyến 01', 'from': 'shuttle starting point',
        'to': 'Chợ lớn', 'mode': 'bus', 'net': '', 'op': 'Cty CP Xe Buýt Mẫu.;Công ty Cổ phần Xe buýt Mẫu',
        'col': 'RED', 'hw': 0, 'oh': 'mo-SU 5:00 - 21:00;Sa 07:00, 17:15', 'charge': '15,000–22,000 VND',
        'stops': [0, 1], 'dist': [0, 2400], 'idx': [0, 1], 'shape': import_gtfs.enc([(10.7725, 106.698), (10.76, 106.68)]),
    }]}


class NormalizeTest(unittest.TestCase):
    def test_values(self):
        self.assertEqual([n.colour(c) for c in ('#1601D3', 'aqua', '0af', 'nope', '')],
                         ['#1601d3', '#00ffff', '#00aaff', '', ''])
        self.assertEqual([n.charge(c) for c in ('15000đ', '≈20,000 VND', '13.000–40.000 VND', '10.00 CNY;35,000 VND', '2 USD')],
                         ['15000 VND', '20000 VND', '13000-40000 VND', '35000 VND', ''])
        self.assertEqual(n.opening_hours('Mo-SU 5:30 - 19:00;sa 07:00, 17:15'), 'Mo-Su 05:30-19:00; Sa 07:00,17:15')
        self.assertEqual(n.operator('Công ty CPVT & DV Liên Ninh.'), 'Công ty Cổ phần Vận tải và Dịch vụ Liên Ninh')
        self.assertEqual(n.name_key('Bến xe Biên Hoà'), n.name_key('BẾN XE  BIÊN HÒA'))
        self.assertNotEqual(n.name_key('Tân Quy'), n.name_key('Tân Quý'))
        self.assertNotEqual(n.name_key('Đường 3/2'), n.name_key('Đường 32'))

    def test_dataset(self):
        d = base()
        self.assertTrue(n.validate(d))
        n.normalize(d)
        self.assertEqual(n.check(d), [])
        r = d['routes'][0]
        self.assertEqual((r['col'], r['hw'], r['oh'], r['charge'], r['from'], r['to'], r['src']),
                         ('#ff0000', None, 'Mo-Su 05:00-21:00; Sa 07:00,17:15', '15000-22000 VND', '', 'Chợ Lớn', 'osm'))
        self.assertEqual(r['op'], 'Công ty Cổ phần Xe Buýt Mẫu')
        self.assertEqual([s[2] for s in d['stops']], ['Bến Thành', 'Chợ Lớn', 'Chợ Lớn', 'Chợ Lớn'])

    def test_rejects(self):
        for key, value in (('col', 'red'), ('charge', '7.000đ'), ('oh', 'sáng đến tối'), ('hw', 0),
                           ('mode', 'tram'), ('stops', [0, 99]), ('dist', [5, 1]), ('shape', '')):
            d = n.normalize(base())
            d['routes'][0][key] = value
            self.assertTrue(n.validate(d), key)

    def test_repo_data(self):
        self.assertEqual(n.check(n.load()), [])


class GtfsTest(unittest.TestCase):
    def test_import(self):
        with tempfile.TemporaryDirectory() as feed:
            for name, body in FEED.items():
                with open(os.path.join(feed, name), 'w', encoding='utf-8') as f:
                    f.write(body)
            stops, routes, skipped = import_gtfs.convert(feed, 'TP. Hồ Chí Minh', 'mau')
        self.assertEqual((len(routes), skipped), (2, 1))
        d = n.normalize(base())
        self.assertEqual(import_gtfs.merge(d, stops, routes, replace=True), 1)
        self.assertEqual(n.check(n.normalize(d)), [])
        out, back = d['routes']
        self.assertEqual((out['ref'], out['name'], out['from'], out['to'], out['mode'], out['src']),
                         ('01', 'Bến Thành - Chợ Lớn', 'Bến Thành', 'Chợ Lớn', 'bus', 'gtfs:mau'))
        self.assertEqual((out['col'], out['charge'], out['op']), ('#1601d3', '7000 VND', 'Công ty Cổ phần Xe Buýt Mẫu'))
        self.assertEqual((out['oh'], out['hw']), ('Mo-Fr 05:00-06:45; Sa 07:00', 15))
        self.assertEqual((back['oh'], back['hw'], back['from']), ('Mo-Fr 05:30', None, 'Chợ Lớn'))
        # The existing "Bến Thành" stop is reused; the two new ones are appended.
        self.assertEqual((out['stops'], len(d['stops'])), ([0, 4, 5], 6))
        self.assertEqual((out['idx'], out['dist'][0]), ([0, 2, 3], 0))

    def test_hours(self):
        day = lambda dep=(), rng=(): import_gtfs.hours([list(dep)] * 7, [list(rng)] * 7)
        # A frequency window keeps the timed trips outside it; runs after midnight stay on their service day.
        self.assertEqual(day([330, 600, 1290, 1470], [(360, 1260, 10), (1450, 1500, 10)]),
                         ('Mo-Su 06:00-21:00,24:10-25:00,05:30,21:30', 10))
        self.assertEqual(day([330, 1470]), ('Mo-Su 05:30,24:30', None))
        self.assertTrue(n.OH_RULE.fullmatch('Mo-Su 05:30,24:30'))
        self.assertEqual(day([300 + 10 * i for i in range(120)]), ('Mo-Su 05:00-24:50', 10))
        # Runs that all start after midnight belong to the next morning.
        self.assertEqual(import_gtfs.hours([[1450, 1500]] + [[]] * 6, [[]] * 7), ('Tu 00:10,01:00', None))
        # Night trips moved next to daytime ones do not turn into all-day service.
        self.assertEqual(import_gtfs.hours([[1450, 1470]] + [[]] * 6, [[]] * 7)[0], 'Tu 00:10,00:30')
        gap = import_gtfs.hours([[10, 30, 600, 620, 640, 660]] * 7, [[]] * 7)
        self.assertEqual(gap, ('Mo-Su 00:10,00:30,10:00,10:20,10:40,11:00', None))
        self.assertEqual(import_gtfs.hours([[]] * 7, [[(1380, 1800, 30)]] * 7), ('Mo-Su 23:00-29:59', 30))
        self.assertEqual(import_gtfs.hours([[600]] * 7, [[(1799, 1900, 30)]] * 7)[0], 'Mo-Su 29:59,10:00')
        self.assertEqual(import_gtfs.seconds('07:00:30'), 25230)
        self.assertEqual(import_gtfs.mode_of('200'), 'bus')
        self.assertIsNone(import_gtfs.mode_of('1100'))

    def test_feed_variants(self):
        feed = dict(FEED)
        # No direction_id, service given only as dates, shape starting before the first stop.
        feed['trips.txt'] = feed['trips.txt'].replace('direction_id', 'x').replace('R1,SA,', 'R1,DT,')
        feed['calendar_dates.txt'] = 'service_id,date,exception_type\nDT,20270102,1\nDT,20270109,1\n'
        feed['shapes.txt'] = feed['shapes.txt'].replace('SH,10.7725,106.698,1', 'SH,10.78,106.71,0\nSH,10.7725,106.698,1')
        feed['frequencies.txt'] = 'trip_id,start_time,end_time,headway_secs\nTB,05:30:00,07:00:00,1800\n'
        with tempfile.TemporaryDirectory() as folder:
            for name, body in feed.items():
                with open(os.path.join(folder, name), 'w', encoding='utf-8') as f:
                    f.write(body)
            stops, routes, _ = import_gtfs.convert(folder, 'TP. Hồ Chí Minh', 'mau')
        d = n.normalize(base())
        import_gtfs.merge(d, stops, routes)
        self.assertEqual(n.check(n.normalize(d)), [])
        out, back = d['routes'][1:]
        self.assertEqual((out['oh'], out['dist'][0], out['idx']), ('Mo-Fr 05:00-06:45; Sa 07:00', 0, [1, 3, 4]))
        self.assertEqual((back['from'], back['oh'], back['hw']), ('Chợ Lớn', 'Mo-Fr 05:30-06:30', 30))
        self.assertTrue(all(b > a for a, b in zip(out['dist'], out['dist'][1:])))


if __name__ == '__main__':
    unittest.main()
