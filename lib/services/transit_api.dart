import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/geo.dart';
import '../data/transit_data.dart';
import '../routing/itinerary.dart';

class Place {
  final String name;
  final String subtitle;
  final Geo geo;
  final bool isStop;
  const Place(this.name, this.subtitle, this.geo, {this.isStop = false});

  Map<String, dynamic> toJson() => {
    'n': name,
    's': subtitle,
    'la': geo.lat,
    'lo': geo.lon,
    'st': isStop,
  };

  static Place fromJson(Map<String, dynamic> j) => Place(
    j['n'] as String,
    j['s'] as String,
    Geo((j['la'] as num).toDouble(), (j['lo'] as num).toDouble()),
    isStop: j['st'] as bool? ?? false,
  );
}

/// A place suggestion that still needs [TransitApi.locate] for coordinates.
class Suggestion {
  final String id;
  final String name;
  final String subtitle;
  const Suggestion(this.id, this.name, this.subtitle);
}

class ApiException implements Exception {
  final int status;
  final String message;
  const ApiException(this.status, this.message);

  /// Too many requests from this device or the daily budget is used up.
  bool get limited => status == 429;

  @override
  String toString() => 'ApiException($status): $message';
}

/// Transit directions and place search from Google Maps Platform, reached
/// through the Ghee API worker (see `worker/`), which holds the API key.
class TransitApi {
  static const defaultBaseUrl = String.fromEnvironment(
    'GHEE_API_URL',
    defaultValue: 'https://ghee-api.dantech.app',
  );

  final String baseUrl;
  final http.Client _client;
  TransitApi({http.Client? client, this.baseUrl = defaultBaseUrl})
    : _client = client ?? http.Client();

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final res = await _client
        .post(
          Uri.parse('$baseUrl$path'),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    final text = utf8.decode(res.bodyBytes);
    if (res.statusCode != 200) throw ApiException(res.statusCode, text);
    return jsonDecode(text) as Map<String, dynamic>;
  }

  static Map<String, double> _point(Geo g) => {'lat': g.lat, 'lon': g.lon};

  /// Up to four itineraries, as ranked by the provider. [departAt] defaults
  /// to now. With [metroOnly], itineraries that ride anything but rail are
  /// left out.
  Future<List<Itinerary>> plan(
    Place from,
    Place to, {
    DateTime? departAt,
    RoutePreference preference = RoutePreference.fastest,
    bool metroOnly = false,
    String lang = 'vi',
  }) async {
    final j = await _post('/v1/routes', {
      'origin': _point(from.geo),
      'destination': _point(to.geo),
      if (departAt != null) 'departAt': departAt.toUtc().toIso8601String(),
      if (preference == RoutePreference.lessWalking)
        'preference': 'LESS_WALKING',
      if (preference == RoutePreference.fewerTransfers)
        'preference': 'FEWER_TRANSFERS',
      if (metroOnly) 'modes': const ['SUBWAY', 'TRAIN', 'LIGHT_RAIL'],
      'lang': lang,
    });
    final out = <Itinerary>[];
    final seen = <String>{};
    for (final r in (j['routes'] as List? ?? const [])) {
      final it = parseRoute(r as Map<String, dynamic>, from.name, to.name);
      if (it == null) continue;
      if (metroOnly && it.rides.any((l) => l.mode != TransitMode.metro)) {
        continue;
      }
      if (seen.add(it.signature)) out.add(it);
    }
    return out;
  }

  /// Place suggestions for [input]. [session] ties the calls of one search
  /// to the [locate] that ends it, as Google's session pricing expects.
  Future<List<Suggestion>> suggest(
    String input, {
    required String session,
    Geo? near,
    String lang = 'vi',
  }) async {
    final j = await _post('/v1/places/autocomplete', {
      'input': input,
      'session': session,
      if (near != null) 'near': _point(near),
      'lang': lang,
    });
    return [
      for (final s in (j['suggestions'] as List? ?? const []))
        if ((s as Map<String, dynamic>)['placePrediction']
            case final Map<String, dynamic> p)
          Suggestion(
            p['placeId'] as String,
            _text(p['structuredFormat']?['mainText']) ?? _text(p['text']) ?? '',
            _text(p['structuredFormat']?['secondaryText']) ?? '',
          ),
    ];
  }

  /// The coordinates of a suggestion; ends its [session].
  Future<Place> locate(Suggestion s, {required String session}) async {
    final j = await _post('/v1/places/locate', {
      'id': s.id,
      'session': session,
    });
    final g = _geo(j['location']);
    if (g == null) throw const ApiException(502, 'Place has no location');
    return Place(s.name, s.subtitle, g);
  }

  /// The address at [p], or null when there is none or the call fails.
  Future<Place?> reverse(Geo p, {String lang = 'vi'}) async {
    try {
      final j = await _post('/v1/geocode/reverse', {
        ..._point(p),
        'lang': lang,
      });
      final results = j['results'] as List? ?? const [];
      if (results.isEmpty) return null;
      final address =
          (results.first as Map<String, dynamic>)['formatted_address']
              as String? ??
          '';
      final parts = address
          .split(', ')
          .where((s) => s != 'Việt Nam' && s != 'Vietnam')
          .toList();
      if (parts.isEmpty) return null;
      return Place(parts.first, parts.skip(1).take(3).join(', '), p);
    } catch (_) {
      return null;
    }
  }
}

String? _text(Object? o) => o is Map ? o['text'] as String? : null;

Geo? _geo(Object? o) {
  if (o is! Map) return null;
  final ll = o['latLng'] ?? o;
  final lat = ll['latitude'], lon = ll['longitude'];
  return lat is num && lon is num ? Geo(lat.toDouble(), lon.toDouble()) : null;
}

/// Seconds in a protobuf duration such as `"754s"`.
int _seconds(Object? o) => o is String && o.endsWith('s')
    ? (double.tryParse(o.substring(0, o.length - 1)) ?? 0).round()
    : 0;

TransitMode _mode(String? type) => switch (type) {
  'FERRY' => TransitMode.ferry,
  'SUBWAY' ||
  'METRO_RAIL' ||
  'MONORAIL' ||
  'HEAVY_RAIL' ||
  'COMMUTER_TRAIN' ||
  'RAIL' ||
  'TRAM' ||
  'LIGHT_RAIL' ||
  'HIGH_SPEED_TRAIN' ||
  'LONG_DISTANCE_TRAIN' => TransitMode.metro,
  _ => TransitMode.bus,
};

/// One route of a Routes API `computeRoutes` response as an itinerary, or
/// null when it has no usable steps. Consecutive walking steps become one
/// walk.
Itinerary? parseRoute(Map<String, dynamic> r, String fromName, String toName) {
  final legs = <Leg>[];
  var walkSeconds = 0, walkMetres = 0;
  var walkPath = <Geo>[];
  var lastStop = fromName;

  void endWalk(String to) {
    if (walkPath.length < 2 || (walkSeconds == 0 && walkMetres == 0)) {
      walkSeconds = walkMetres = 0;
      walkPath = [];
      return;
    }
    legs.add(
      Leg.walk(
        seconds: walkSeconds,
        metres: walkMetres,
        path: walkPath,
        fromName: lastStop,
        toName: to,
      ),
    );
    walkSeconds = walkMetres = 0;
    walkPath = [];
  }

  for (final leg in (r['legs'] as List? ?? const [])) {
    for (final raw in ((leg as Map)['steps'] as List? ?? const [])) {
      final s = raw as Map<String, dynamic>;
      final line = s['polyline']?['encodedPolyline'] as String?;
      var path = line == null ? <Geo>[] : decodePolyline(line);
      if (path.length < 2) {
        final a = _geo(s['startLocation']), b = _geo(s['endLocation']);
        path = [?a, ?b];
      }
      final metres = (s['distanceMeters'] as num?)?.round() ?? 0;
      final seconds = _seconds(s['staticDuration']);
      final t = s['transitDetails'] as Map<String, dynamic>?;
      if (s['travelMode'] != 'TRANSIT' || t == null) {
        walkSeconds += seconds;
        walkMetres += metres;
        walkPath.addAll(path);
        continue;
      }
      final stops = t['stopDetails'] as Map<String, dynamic>? ?? const {};
      final from = stops['departureStop']?['name'] as String? ?? '';
      final to = stops['arrivalStop']?['name'] as String? ?? '';
      endWalk(from);
      final tl = t['transitLine'] as Map<String, dynamic>? ?? const {};
      final depart = DateTime.tryParse(stops['departureTime'] as String? ?? '')
          ?.toLocal();
      final arrive = DateTime.tryParse(stops['arrivalTime'] as String? ?? '')
          ?.toLocal();
      final headway = _seconds(t['headway']);
      legs.add(
        Leg.ride(
          mode: _mode(tl['vehicle']?['type'] as String?),
          line: tl['nameShort'] as String? ?? '',
          lineName: tl['name'] as String? ?? '',
          headsign: t['headsign'] as String? ?? '',
          colour: tl['color'] as String? ?? '',
          textColour: tl['textColor'] as String? ?? '',
          agency: [
            for (final a in (tl['agencies'] as List? ?? const []))
              if ((a as Map)['name'] case final String n) n,
          ].join('; '),
          stopCount: (t['stopCount'] as num?)?.round() ?? 0,
          departAt: depart,
          arriveAt: arrive,
          headwaySeconds: headway > 0 ? headway : null,
          seconds: depart != null && arrive != null
              ? arrive.difference(depart).inSeconds
              : seconds,
          metres: metres,
          path: path,
          fromName: from,
          toName: to,
        ),
      );
      lastStop = to;
    }
  }
  endWalk(toName);
  if (legs.isEmpty) return null;
  final fare = r['travelAdvisory']?['transitFare'] as Map<String, dynamic>?;
  return Itinerary(
    legs,
    seconds: _seconds(r['duration']),
    metres: (r['distanceMeters'] as num?)?.round() ?? 0,
    fare: fare == null
        ? null
        : (num.tryParse('${fare['units'] ?? 0}') ?? 0) +
              ((fare['nanos'] as num?) ?? 0) / 1e9,
    fareCurrency: fare?['currencyCode'] as String? ?? '',
  );
}
