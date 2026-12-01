import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vn_transit/app_state.dart';
import 'package:vn_transit/data/data_store.dart';
import 'package:vn_transit/data/transit_data.dart';

Uint8List part(String city, List stops, List<int> routeStops) =>
    Uint8List.fromList(
      gzip.encode(
        utf8.encode(
          jsonEncode({
            'city': city,
            'stops': stops,
            'routes': [
              {
                'city': city,
                'id': 1,
                'ref': city,
                'name': city,
                'from': '',
                'to': '',
                'mode': 'bus',
                'net': '',
                'op': '',
                'col': '',
                'hw': null,
                'oh': '',
                'charge': '',
                'stops': routeStops,
                'dist': [for (var i = 0; i < routeStops.length; i++) i * 500],
                'idx': [for (var i = 0; i < routeStops.length; i++) 0],
                'shape': '',
              },
            ],
          }),
        ),
      ),
    );

void main() {
  late Directory tmp;
  late Map<String, List<int>> server;
  var requests = <String>[];

  http.Client client() => MockClient((req) async {
    requests.add(req.url.path);
    final body = server[req.url.path];
    return body == null
        ? http.Response('', 404)
        : http.Response.bytes(body, 200);
  });

  void publish(String version, Map<String, Uint8List> files) {
    server = {
      for (final e in files.entries) '/v/$version/${e.key}': e.value,
      '/manifest.json': utf8.encode(
        jsonEncode({
          'format': 1,
          'version': version,
          'generated': version,
          'files': [
            for (final e in files.entries)
              {
                'path': 'v/$version/${e.key}',
                'bytes': e.value.length,
                'sha256': sha256.convert(e.value).toString(),
              },
          ],
        }),
      ),
    };
  }

  final a = part(
    'A',
    [
      [10.0, 106.0, 'One', 5],
      [10.01, 106.0, 'Shared', 2],
    ],
    [0, 1],
  );
  final b = part(
    'B',
    [
      [10.01, 106.0, 'Shared', 2],
      [10.02, 106.0, 'Three', 0],
    ],
    [0, 1],
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ghee');
    requests = [];
    publish('1', {'a.gz': a, 'b.gz': b});
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  DataStore store() =>
      DataStore('${tmp.path}/transit', client: client(), baseUrl: 'http://x');

  test(
    'downloads only the chosen city, then loads it without the server',
    () async {
      expect(await store().cached('a'), isNull);
      expect(await store().update('a'), isTrue);
      expect(requests, ['/manifest.json', '/v/1/a.gz']);
      server = {};
      final bundle = (await store().cached('a'))!;
      expect(bundle.version, '1');
      expect(bundle.parts, [a]);
      expect(await store().cached('b'), isNull);
      await expectLater(store().update('a'), throwsA(isA<HttpException>()));
      expect((await store().cached('a'))!.version, '1');
    },
  );

  test('skips the download when the city file is unchanged', () async {
    await store().update('a');
    publish('2', {'a.gz': a});
    requests = [];
    expect(await store().update('a'), isFalse);
    expect(requests, ['/manifest.json']);
    expect((await store().cached('a'))!.version, '2');
  });

  test('a second city is added and the first one kept', () async {
    await store().update('a');
    expect(await store().update('b'), isTrue);
    expect((await store().cached('a'))!.parts, [a]);
    expect((await store().cached('b'))!.parts, [b]);
  });

  test('a city the server does not have is an error', () async {
    await expectLater(store().update('zz'), throwsFormatException);
  });

  test('a new version replaces the file and drops the old one', () async {
    await store().update('a');
    final a2 = part(
      'A',
      [
        [11.0, 107.0, 'Four', 7],
        [11.01, 107.0, 'Five', 8],
      ],
      [0, 1],
    );
    publish('2', {'a.gz': a2});
    expect(await store().update('a'), isTrue);
    expect((await store().cached('a'))!.parts, [a2]);
    final names = Directory('${tmp.path}/transit')
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .where((n) => n.endsWith('.gz'));
    expect(names, hasLength(1));
  });

  test('a file that does not match its checksum keeps the old data', () async {
    await store().update('a');
    final a2 = part(
      'A',
      [
        [11.0, 107.0, 'Four', 7],
        [11.01, 107.0, 'Five', 8],
      ],
      [0, 1],
    );
    publish('2', {'a.gz': a2});
    server['/v/2/a.gz'] = [1, 2, 3];
    await expectLater(store().update('a'), throwsFormatException);
    final bundle = (await store().cached('a'))!;
    expect(bundle.version, '1');
    expect(bundle.parts, [a]);
  });

  test('a damaged stored file is not used', () async {
    await store().update('a');
    File('${tmp.path}/transit/${sha256.convert(a)}.gz').writeAsBytesSync([0]);
    expect(await store().cached('a'), isNull);
    expect(await store().update('a'), isTrue);
    expect(await store().cached('a'), isNotNull);
  });

  test('stops shared by two city files are merged', () {
    final data = TransitData.fromParts('g', [a, b]);
    expect(data.stops.map((s) => s.name), ['Three', 'Shared', 'One']);
    expect(data.routes[0].stops, [2, 1]);
    expect(data.routes[1].stops, [1, 0]);
    expect(data.stops[1].routes, [0, 1]);
  });

  test('published files rebuild the full dataset', () {
    final m = jsonDecode(File('dist/data/manifest.json').readAsStringSync());
    expect([
      for (final f in m['files'] as List) f['id'],
    ], containsAll([for (final c in AppState.cities) c.id]));
    final parts = [
      for (final f in m['files'] as List)
        File('dist/data/${f['path']}').readAsBytesSync(),
    ];
    final split = TransitData.fromParts(m['generated'] as String, parts);
    final full = TransitData.fromGzip(
      File('data/transit.json.gz').readAsBytesSync(),
    );
    String key(TransitData d, TransitRoute r) =>
        '${r.osmId}|${r.city}|${r.stops.map((s) => '${d.stops[s].lat},${d.stops[s].lon},${d.stops[s].name}').join(';')}';
    expect(
      split.routes.map((r) => key(split, r)).toList()..sort(),
      full.routes.map((r) => key(full, r)).toList()..sort(),
    );
    final used = {for (final r in full.routes) ...r.stops}.toList()..sort();
    expect(split.stops.map((s) => '${s.lat},${s.lon},${s.name}').toList(), [
      for (final s in used)
        '${full.stops[s].lat},${full.stops[s].lon},${full.stops[s].name}',
    ]);
  });
}
