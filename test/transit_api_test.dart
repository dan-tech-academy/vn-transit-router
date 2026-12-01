import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vn_transit/data/geo.dart';
import 'package:vn_transit/data/transit_data.dart';
import 'package:vn_transit/l10n.dart';
import 'package:vn_transit/routing/itinerary.dart';
import 'package:vn_transit/services/transit_api.dart';
import 'package:vn_transit/ui/common.dart';
import 'package:vn_transit/ui/itinerary_screen.dart';

/// Google's encoded polyline format, precision 5.
String encodePolyline(List<Geo> points) {
  final b = StringBuffer();
  var lat = 0, lon = 0;
  void put(int v) {
    v = v < 0 ? ~(v << 1) : v << 1;
    while (v >= 0x20) {
      b.writeCharCode((0x20 | (v & 0x1f)) + 63);
      v >>= 5;
    }
    b.writeCharCode(v + 63);
  }

  for (final p in points) {
    final la = (p.lat * 1e5).round(), lo = (p.lon * 1e5).round();
    put(la - lat);
    put(lo - lon);
    lat = la;
    lon = lo;
  }
  return b.toString();
}

Map<String, dynamic> _latLng(double lat, double lon) => {
  'latLng': {'latitude': lat, 'longitude': lon},
};

Map<String, dynamic> _walk(
  int metres,
  String duration,
  List<double> a,
  List<double> b,
) => {
  'distanceMeters': metres,
  'staticDuration': duration,
  'polyline': {
    'encodedPolyline': encodePolyline([Geo(a[0], a[1]), Geo(b[0], b[1])]),
  },
  'startLocation': _latLng(a[0], a[1]),
  'endLocation': _latLng(b[0], b[1]),
  'travelMode': 'WALK',
};

/// A `computeRoutes` response in the shape of Google's transit example
/// (developers.google.com/maps/documentation/routes/transit-route).
final _response = {
  'routes': [
    {
      'distanceMeters': 14200,
      'duration': '2460s',
      'travelAdvisory': {
        'transitFare': {'currencyCode': 'VND', 'units': '13000'},
      },
      'legs': [
        {
          'steps': [
            _walk(120, '90s', [10.7725, 106.698], [10.7730, 106.6985]),
            _walk(80, '60s', [10.7730, 106.6985], [10.7735, 106.699]),
            {
              'distanceMeters': 13500,
              'staticDuration': '1800s',
              'polyline': {
                'encodedPolyline': encodePolyline(const [
                  Geo(10.7735, 106.699),
                  Geo(10.8, 106.75),
                  Geo(10.866, 106.801),
                ]),
              },
              'startLocation': _latLng(10.7735, 106.699),
              'endLocation': _latLng(10.866, 106.801),
              'travelMode': 'TRANSIT',
              'transitDetails': {
                'stopDetails': {
                  'departureStop': {
                    'name': 'Ga Bến Thành',
                    'location': _latLng(10.7735, 106.699),
                  },
                  'departureTime': '2026-12-01T01:05:00Z',
                  'arrivalStop': {
                    'name': 'Ga Suối Tiên',
                    'location': _latLng(10.866, 106.801),
                  },
                  'arrivalTime': '2026-12-01T01:35:00Z',
                },
                'headsign': 'Bến xe Suối Tiên',
                'headway': '600s',
                'transitLine': {
                  'agencies': [
                    {'name': 'HURC1'},
                  ],
                  'name': 'Metro số 1',
                  'nameShort': 'M1',
                  'color': '#0a84ff',
                  'textColor': '#ffffff',
                  'vehicle': {'type': 'SUBWAY'},
                },
                'stopCount': 13,
              },
            },
            _walk(500, '420s', [10.866, 106.801], [10.8665, 106.803]),
          ],
        },
      ],
    },
    {
      'distanceMeters': 900,
      'duration': '700s',
      'legs': [
        {
          'steps': [
            _walk(900, '700s', [10.7725, 106.698], [10.8665, 106.803]),
          ],
        },
      ],
    },
  ],
};

const _from = Place('Chợ Bến Thành', '', Geo(10.7725, 106.698));
const _to = Place('Suối Tiên', '', Geo(10.8665, 106.803));

void main() {
  test('a transit route becomes walk, ride, walk with the line details', () {
    final it = parseRoute(_response['routes']![0], 'A', 'B')!;
    expect(it.legs.map((l) => l.kind), [
      LegKind.walk,
      LegKind.ride,
      LegKind.walk,
    ]);
    final [first, ride, last] = it.legs;
    // Two walking steps are one walk.
    expect((first.metres, first.seconds, first.path.length), (200, 150, 4));
    expect((first.fromName, first.toName), ('A', 'Ga Bến Thành'));
    expect((last.fromName, last.toName), ('Ga Suối Tiên', 'B'));
    expect(ride.mode, TransitMode.metro);
    expect((ride.line, ride.lineName), ('M1', 'Metro số 1'));
    expect(ride.label, 'M1');
    expect(ride.headsign, 'Bến xe Suối Tiên');
    expect((ride.colour, ride.agency), ('#0a84ff', 'HURC1'));
    expect(
      (ride.stopCount, ride.seconds, ride.headwaySeconds),
      (13, 1800, 600),
    );
    expect(ride.departAt, DateTime.utc(2026, 12, 1, 1, 5).toLocal());
    expect(ride.departAt!.isUtc, isFalse);
    expect(ride.path, hasLength(3));
    expect((it.fare, it.fareCurrency), (13000, 'VND'));
    expect((it.transfers, it.walkMetres, it.walkOnly), (0, 700, false));
    // Leave in time to walk to the first ride; arrive after the last walk.
    final asked = DateTime.utc(2026, 12, 1, 1);
    expect(it.startAt(asked).toUtc(), DateTime.utc(2026, 12, 1, 1, 2, 30));
    expect(it.endAt(asked).toUtc(), DateTime.utc(2026, 12, 1, 1, 42));
  });

  test('a walking route and an empty route', () {
    final it = parseRoute(_response['routes']![1], 'A', 'B')!;
    expect(it.walkOnly, isTrue);
    final asked = DateTime.utc(2026, 12, 1, 1);
    expect(it.startAt(asked), asked);
    expect(it.endAt(asked), asked.add(const Duration(seconds: 700)));
    expect(parseRoute({'legs': []}, 'A', 'B'), isNull);
    expect(parseRoute({}, 'A', 'B'), isNull);
  });

  test('a ride without a line number or colour', () {
    final r =
        jsonDecode(jsonEncode(_response['routes']![0])) as Map<String, dynamic>;
    final t =
        r['legs'][0]['steps'][2]['transitDetails'] as Map<String, dynamic>;
    t['transitLine'] = {
      'name': 'Buýt sông Sài Gòn',
      'vehicle': {'type': 'FERRY'},
    };
    (t['stopDetails'] as Map).remove('departureTime');
    final ride = parseRoute(r, 'A', 'B')!.rides.single;
    expect((ride.label, ride.mode), ('Buýt sông Sài Gòn', TransitMode.ferry));
    expect(legColor(ride), modeTint(TransitMode.ferry));
    expect(ride.seconds, 1800); // falls back to the step's duration
  });

  test('plan sends the request the worker expects', () async {
    late Map<String, dynamic> sent;
    late Uri url;
    final api = TransitApi(
      baseUrl: 'https://api.test',
      client: MockClient((req) async {
        url = req.url;
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response.bytes(utf8.encode(jsonEncode(_response)), 200);
      }),
    );
    final found = await api.plan(
      _from,
      _to,
      departAt: DateTime.utc(2026, 12, 1, 1),
      preference: RoutePreference.fewerTransfers,
      metroOnly: true,
      lang: 'en',
    );
    expect(url.toString(), 'https://api.test/v1/routes');
    expect(sent, {
      'origin': {'lat': 10.7725, 'lon': 106.698},
      'destination': {'lat': 10.8665, 'lon': 106.803},
      'departAt': '2026-12-01T01:00:00.000Z',
      'preference': 'FEWER_TRANSFERS',
      'modes': ['SUBWAY', 'TRAIN', 'LIGHT_RAIL'],
      'lang': 'en',
    });
    expect(found, hasLength(2));
    // A bus ride is left out when only metro is wanted.
    expect(found.first.rides.single.mode, TransitMode.metro);
    expect(found.first.legs.first.fromName, 'Chợ Bến Thành');
  });

  test('metro only leaves out itineraries with a bus ride', () async {
    final bus =
        jsonDecode(jsonEncode(_response['routes']![0])) as Map<String, dynamic>;
    bus['legs'][0]['steps'][2]['transitDetails']['transitLine'] = {
      'nameShort': '19',
      'vehicle': {'type': 'BUS'},
    };
    final api = TransitApi(
      baseUrl: 'https://api.test',
      client: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'routes': [bus, ..._response['routes']!],
            }),
          ),
          200,
        ),
      ),
    );
    final all = await api.plan(_from, _to);
    expect(all.map((i) => i.rides.map((l) => l.label).join()), [
      '19',
      'M1',
      '',
    ]);
    final rail = await api.plan(_from, _to, metroOnly: true);
    expect(rail.map((i) => i.rides.map((l) => l.label).join()), ['M1', '']);
  });

  test('leaving now sends no time; errors carry the status', () async {
    Map<String, dynamic>? sent;
    var status = 200;
    final api = TransitApi(
      baseUrl: 'https://api.test',
      client: MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('{}', status);
      }),
    );
    expect(await api.plan(_from, _to), isEmpty);
    expect(sent!.keys, ['origin', 'destination', 'lang']);
    status = 429;
    await expectLater(
      api.plan(_from, _to),
      throwsA(isA<ApiException>().having((e) => e.limited, 'limited', true)),
    );
  });

  test(
    'place search: suggestions, then coordinates in the same session',
    () async {
      final calls = <(String, Map<String, dynamic>)>[];
      final api = TransitApi(
        baseUrl: 'https://api.test',
        client: MockClient((req) async {
          calls.add((
            req.url.path,
            jsonDecode(req.body) as Map<String, dynamic>,
          ));
          final body = switch (req.url.path) {
            '/v1/places/autocomplete' => {
              'suggestions': [
                {
                  'placePrediction': {
                    'placeId': 'ChIJ1',
                    'text': {'text': 'Chợ Bến Thành, Quận 1'},
                    'structuredFormat': {
                      'mainText': {'text': 'Chợ Bến Thành'},
                      'secondaryText': {'text': 'Quận 1, Hồ Chí Minh'},
                    },
                  },
                },
                {
                  'queryPrediction': {
                    'text': {'text': 'chợ'},
                  },
                },
              ],
            },
            '/v1/places/locate' => {
              'location': {'latitude': 10.7725, 'longitude': 106.698},
            },
            _ => {
              'results': [
                {
                  'formatted_address':
                      '1 Lê Lợi, Bến Nghé, Quận 1, Hồ Chí Minh, Việt Nam',
                },
              ],
            },
          };
          return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
        }),
      );
      final s = await api.suggest('cho ben', session: 'abc', near: _from.geo);
      expect(s, hasLength(1)); // query predictions are not places
      expect(
        (s.single.name, s.single.subtitle),
        ('Chợ Bến Thành', 'Quận 1, Hồ Chí Minh'),
      );
      final p = await api.locate(s.single, session: 'abc');
      expect(
        (p.name, p.geo.lat, p.geo.lon),
        ('Chợ Bến Thành', 10.7725, 106.698),
      );
      expect(calls[0].$2['session'], 'abc');
      expect(calls[1].$2, {'id': 'ChIJ1', 'session': 'abc'});
      final r = (await api.reverse(_from.geo))!;
      expect(
        (r.name, r.subtitle),
        ('1 Lê Lợi', 'Bến Nghé, Quận 1, Hồ Chí Minh'),
      );
    },
  );

  test('reverse gives null when the lookup fails', () async {
    final api = TransitApi(
      baseUrl: 'https://api.test',
      client: MockClient((_) async => http.Response('', 502)),
    );
    expect(await api.reverse(_from.geo), isNull);
  });

  test('share text lists every leg in the chosen language', () {
    final it = parseRoute(_response['routes']![0], _from.name, _to.name)!;
    final asked = DateTime.utc(2026, 12, 1, 1).toLocal();
    appLang = 'en';
    final en = itineraryShareText(it, _from, _to, asked);
    appLang = 'vi';
    final vi = itineraryShareText(it, _from, _to, asked);
    expect(en, contains('Chợ Bến Thành → Suối Tiên'));
    expect(en, contains('(40 min) · fare 13.000đ'));
    expect(en, contains('Walk 200 m to Ga Bến Thành'));
    expect(
      en,
      contains('Train M1 from Ga Bến Thành to Ga Suối Tiên (13 stops)'),
    );
    expect(
      en,
      contains(
        '3. ${fmtClock(DateTime.utc(2026, 12, 1, 1, 35).toLocal())} Walk 500 m to Suối Tiên',
      ),
    );
    expect(vi, contains('Tàu M1 từ Ga Bến Thành đến Ga Suối Tiên (13 trạm)'));
  });

  test('saved stop descriptions follow the language', () {
    appLang = 'en';
    expect(
      trStopSubtitle('Trạm · Hà Nội · tuyến 01, 02'),
      'Stop · Hà Nội · lines 01, 02',
    );
    appLang = 'vi';
    expect(
      trStopSubtitle('Stop · Hà Nội · lines 01'),
      'Trạm · Hà Nội · tuyến 01',
    );
  });
}
