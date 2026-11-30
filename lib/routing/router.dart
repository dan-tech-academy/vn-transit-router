import '../data/geo.dart';
import '../data/transit_data.dart';
import 'fares.dart';

/// Tunables for the estimate-based router. There are no timetables in the
/// data, so ride times come from distance and waits from headways.
class RouterConfig {
  final double walkSpeed; // m/s
  final double walkDetour; // straight-line to real-path factor
  final double accessRadius;
  final double accessRadiusMax;
  final double transferRadius;
  final int maxRides;
  const RouterConfig({
    this.walkSpeed = 1.2,
    this.walkDetour = 1.3,
    this.accessRadius = 800,
    this.accessRadiusMax = 2500,
    this.transferRadius = 250,
    this.maxRides = 4,
  });

  static double speedOf(TransitMode m) => switch (m) {
    TransitMode.bus => 22 / 3.6,
    TransitMode.metro => 45 / 3.6,
    TransitMode.ferry => 20 / 3.6,
  };

  static int dwellOf(TransitMode m) => switch (m) {
    TransitMode.bus => 20,
    TransitMode.metro => 30,
    TransitMode.ferry => 120,
  };

  static int defaultHeadwayMin(TransitMode m) => switch (m) {
    TransitMode.bus => 15,
    TransitMode.metro => 10,
    TransitMode.ferry => 60,
  };
}

/// Seconds after leaving the first stop at which a vehicle leaves each stop.
List<int> stopSeconds(TransitRoute r) => [
  for (var i = 0; i < r.stops.length; i++)
    (r.dist[i] / RouterConfig.speedOf(r.mode)).round() +
        i * RouterConfig.dwellOf(r.mode),
];

enum LegKind { walk, ride }

/// What to favour when ranking itineraries.
enum RoutePreference { fastest, lessWalking, fewerTransfers }

class Leg {
  final LegKind kind;
  final int seconds;
  final int metres;
  final List<Geo> path;
  final String fromName;
  final String toName;

  // Ride-only fields.
  final TransitRoute? route;
  final int fromPos;
  final int toPos;
  final int waitSeconds;
  final int fare;

  const Leg.walk({
    required this.seconds,
    required this.metres,
    required this.path,
    required this.fromName,
    required this.toName,
  }) : kind = LegKind.walk,
       route = null,
       fromPos = 0,
       toPos = 0,
       waitSeconds = 0,
       fare = 0;

  const Leg.ride({
    required TransitRoute this.route,
    required this.fromPos,
    required this.toPos,
    required this.seconds,
    required this.waitSeconds,
    required this.metres,
    required this.path,
    required this.fromName,
    required this.toName,
    required this.fare,
  }) : kind = LegKind.ride;

  int get stopCount => toPos - fromPos;

  /// This walk along a different path.
  Leg rewalk(List<Geo> path, int metres, int seconds) => Leg.walk(
    seconds: seconds,
    metres: metres,
    path: path,
    fromName: fromName,
    toName: toName,
  );

  Leg _waiting(int wait) => Leg.ride(
    route: route!,
    fromPos: fromPos,
    toPos: toPos,
    seconds: seconds,
    waitSeconds: wait,
    metres: metres,
    path: path,
    fromName: fromName,
    toName: toName,
    fare: fare,
  );
}

/// [planned] with its walks replaced by [walked], leg for leg. A vehicle that
/// leaves at a fixed time on [day] still leaves then, so the wait for it
/// absorbs the change in walking time. Null when a walk now takes so long
/// that such a vehicle is missed.
List<Leg>? withWalks(List<Leg> planned, List<Leg> walked, DateTime day) {
  final out = <Leg>[];
  var was = 0, now = 0;
  for (var i = 0; i < planned.length; i++) {
    final p = planned[i];
    if (p.kind == LegKind.walk) {
      was += p.seconds;
      now += walked[i].seconds;
      out.add(walked[i]);
      continue;
    }
    var wait = p.waitSeconds;
    if (p.route!.timedAt(
      day,
      Duration(
        seconds:
            (p.route!.headwayMin ??
                RouterConfig.defaultHeadwayMin(p.route!.mode)) *
            30,
      ),
    )) {
      wait += was - now;
      if (wait < 0) return null;
    }
    was += p.waitSeconds + p.seconds;
    now += wait + p.seconds;
    out.add(wait == p.waitSeconds ? p : p._waiting(wait));
  }
  return out;
}

class Itinerary {
  final List<Leg> legs;
  Itinerary(this.legs);

  late final int seconds = legs.fold(
    0,
    (a, l) => a + l.seconds + l.waitSeconds,
  );
  late final int walkMetres = legs
      .where((l) => l.kind == LegKind.walk)
      .fold(0, (a, l) => a + l.metres);
  late final int fare = legs.fold(0, (a, l) => a + l.fare);
  late final List<Leg> rides = legs
      .where((l) => l.kind == LegKind.ride)
      .toList();
  int get transfers => rides.isEmpty ? 0 : rides.length - 1;
  bool get walkOnly => rides.isEmpty;
  String get signature => rides.map((l) => l.route!.lineKey).join('>');
}

class TransitRouter {
  final TransitData data;
  final RouterConfig config;
  late final List<List<int>> _cum; // seconds from first stop, per route
  late final List<List<(int, int)>> _footpaths; // stop -> (stop, seconds)

  TransitRouter(this.data, {this.config = const RouterConfig()}) {
    _cum = [for (final r in data.routes) stopSeconds(r)];
    _footpaths = [
      for (final s in data.stops)
        [
          for (final (o, d) in data.stopsNear(s.geo, config.transferRadius))
            if (o.index != s.index) (o.index, walkSeconds(d)),
        ],
    ];
  }

  /// Longest straight-line distance offered as a walk when no transit fits.
  static const maxWalkOnlyMetres = 8000.0;

  int walkSeconds(double straightMetres) =>
      (straightMetres * config.walkDetour / config.walkSpeed).round();

  int waitSeconds(TransitRoute r) =>
      (r.headwayMin ?? RouterConfig.defaultHeadwayMin(r.mode)) * 30;

  Set<int> _closed = const {};

  /// Longest wait accepted for a line that runs at fixed departure times.
  static const maxTimedWait = 3600;

  /// Per route with fixed departures: when each one leaves the first stop,
  /// in seconds after the trip start. Negative for vehicles already under way.
  Map<int, List<int>> _timed = const {};

  /// How much a second on foot costs in the search, relative to riding.
  double _walkWeight = 1;

  void _loadDepartures(DateTime at) {
    final vn = at.toUtc().add(const Duration(hours: 7));
    final now = vn.hour * 3600 + vn.minute * 60 + vn.second;
    _timed = {};
    for (final r in data.routes) {
      if (!r.timedAt(at, Duration(seconds: waitSeconds(r)))) continue;
      _timed[r.index] = [
        for (final day in const [-1, 0, 1])
          for (final m in r.singlesOn(at.add(Duration(days: day))))
            day * 86400 + m * 60 - now,
      ];
    }
  }

  /// Returns up to [maxResults] distinct itineraries, best first. Routes whose
  /// mapped service hours exclude [departAt] are not used. Empty when the
  /// places are too far apart to walk and no transit connects them.
  List<Itinerary> plan(
    Geo origin,
    Geo dest, {
    String originName = 'Điểm đi',
    String destName = 'Điểm đến',
    int maxResults = 5,
    DateTime? departAt,
    RoutePreference preference = RoutePreference.fastest,
    Set<TransitMode>? modes,
  }) {
    _preference = preference;
    // Matches the ranking: a metre on foot costs 3 s more than its duration.
    _walkWeight = preference == RoutePreference.lessWalking
        ? 1 + 3 * config.walkSpeed
        : 1;
    _timed = const {};
    if (departAt != null) _loadDepartures(departAt);
    _closed = {
      for (final r in data.routes)
        if ((modes != null && !modes.contains(r.mode)) ||
            // Boarding happens after the average wait.
            (departAt != null &&
                !_timed.containsKey(r.index) &&
                !r.inServiceAt(
                  departAt,
                  wait: Duration(seconds: waitSeconds(r)),
                )))
          r.index,
    };
    final results = <Itinerary>[];
    final seen = <String>{};
    void add(Itinerary? it) {
      if (it == null || it.walkOnly || !seen.add(it.signature)) return;
      results.add(it);
    }

    final direct = distanceBetween(origin, dest);
    final walk = Itinerary([
      Leg.walk(
        seconds: walkSeconds(direct),
        metres: (direct * config.walkDetour).round(),
        path: [origin, dest],
        fromName: originName,
        toName: destName,
      ),
    ]);

    final access = _access(origin, modes);
    final egress = _access(dest, modes);
    if (access.isNotEmpty && egress.isNotEmpty) {
      final banned = <String>{};
      final first = _raptor(
        origin,
        dest,
        access,
        egress,
        banned,
        originName,
        destName,
      );
      first.forEach(add);
      // Alternatives: forbid each line of the best plan in turn.
      if (first.isNotEmpty) {
        for (final leg in first.first.rides) {
          if (results.length >= maxResults + 2) break;
          _raptor(
            origin,
            dest,
            access,
            egress,
            {leg.route!.lineKey},
            originName,
            destName,
          ).forEach(add);
        }
      }
    }
    // Riding has to beat walking the whole way, by time or by preference.
    results.removeWhere(
      (it) =>
          direct < 5000 &&
          (preference == RoutePreference.lessWalking
              ? _score(it) > _score(walk)
              : it.seconds > walk.seconds),
    );
    results.sort((a, b) => _score(a).compareTo(_score(b)));
    if (direct <= 3000 || (results.isEmpty && direct <= maxWalkOnlyMetres)) {
      results.add(walk);
      results.sort((a, b) => _score(a).compareTo(_score(b)));
    }
    return results.take(maxResults).toList();
  }

  // Generalised cost: time plus penalties for transfers and long walks.
  int _score(Itinerary it) => switch (_preference) {
    RoutePreference.fastest =>
      it.seconds + it.transfers * 300 + (it.walkMetres * 0.3).round(),
    RoutePreference.lessWalking =>
      it.seconds + it.transfers * 300 + (it.walkMetres * 3).round(),
    RoutePreference.fewerTransfers =>
      it.seconds + it.transfers * 1800 + (it.walkMetres * 0.3).round(),
  };

  RoutePreference _preference = RoutePreference.fastest;

  List<(Stop, double)> _access(Geo p, Set<TransitMode>? modes) {
    if (modes != null) {
      // Stations of a wanted mode are sparse: look further and skip the rest.
      return [
        for (final e in data.stopsNear(p, config.accessRadiusMax))
          if (e.$1.routes.any((r) => modes.contains(data.routes[r].mode))) e,
      ].take(12).toList();
    }
    var near = data.stopsNear(p, config.accessRadius, limit: 60);
    if (near.length < 3) {
      near = data.stopsNear(p, config.accessRadiusMax, limit: 12);
    }
    return near;
  }

  static const int _inf = 1 << 40;

  List<Itinerary> _raptor(
    Geo origin,
    Geo dest,
    List<(Stop, double)> access,
    List<(Stop, double)> egress,
    Set<String> banned,
    String originName,
    String destName,
  ) {
    final n = data.stops.length;
    final rounds = config.maxRides;
    // tau[k][s]: cheapest arrival at s using at most k rides, in seconds
    // with walking weighted by the preference. clock[k][s] is its real time.
    final tau = List.generate(rounds + 1, (_) => List.filled(n, _inf));
    final clock = List.generate(rounds + 1, (_) => List.filled(n, _inf));
    final pWait = List.generate(rounds + 1, (_) => List.filled(n, 0));
    int cost(int walkSec) => (walkSec * _walkWeight).round();
    // Parent pointers: ride (route, boardPos, alightPos) or walk (fromStop).
    final pRoute = List.generate(rounds + 1, (_) => List.filled(n, -1));
    final pBoard = List.generate(rounds + 1, (_) => List.filled(n, -1));
    final pAlight = List.generate(rounds + 1, (_) => List.filled(n, -1));
    final pWalkFrom = List.generate(rounds + 1, (_) => List.filled(n, -1));

    var marked = <int>{};
    for (final (s, d) in access) {
      tau[0][s.index] = cost(walkSeconds(d));
      clock[0][s.index] = walkSeconds(d);
      marked.add(s.index);
    }
    final egressTime = {
      for (final (s, d) in egress) s.index: cost(walkSeconds(d)),
    };

    for (var k = 1; k <= rounds && marked.isNotEmpty; k++) {
      final cur = tau[k];
      final prev = tau[k - 1];
      final curT = clock[k], prevT = clock[k - 1];
      for (var s = 0; s < n; s++) {
        cur[s] = prev[s];
        curT[s] = prevT[s];
      }
      final routesToScan = <int>{};
      for (final s in marked) {
        routesToScan.addAll(data.stops[s].routes);
      }
      final next = <int>{};
      for (final ri in routesToScan) {
        final r = data.routes[ri];
        if (banned.contains(r.lineKey) || _closed.contains(ri)) continue;
        final cum = _cum[ri];
        final timed = _timed[ri];
        var bestOffset = _inf;
        var timeOffset = 0;
        var boardWait = 0;
        var boardPos = -1;
        for (var i = 0; i < r.stops.length; i++) {
          final s = r.stops[i];
          if (boardPos >= 0) {
            final arr = bestOffset + cum[i];
            if (arr < cur[s]) {
              cur[s] = arr;
              curT[s] = timeOffset + cum[i];
              pRoute[k][s] = ri;
              pBoard[k][s] = boardPos;
              pAlight[k][s] = i;
              pWait[k][s] = boardWait;
              pWalkFrom[k][s] = -1;
              next.add(s);
            }
          }
          if (prev[s] < _inf) {
            var wait = waitSeconds(r);
            if (timed != null) {
              // Wait for the next vehicle to reach this stop.
              wait = _inf;
              for (final d in timed) {
                final w = d + cum[i] - prevT[s];
                if (w >= 0 && w < wait) wait = w;
              }
              if (wait > maxTimedWait) continue;
            }
            final off = prev[s] + wait - cum[i];
            if (off < bestOffset) {
              bestOffset = off;
              timeOffset = prevT[s] + wait - cum[i];
              boardWait = wait;
              boardPos = i;
            }
          }
        }
      }
      // Foot transfers from stops improved by a ride in this round.
      // Snapshot ride arrivals first so a walk relaxed earlier in this loop
      // cannot hide another stop's outgoing transfers.
      // The ride parent of a stop is kept when a walk later improves it, so
      // a transfer is rebuilt from the same arrival it was scored with.
      final rideArrivals = [for (final s in next) (s, cur[s], curT[s])];
      for (final (s, at, atT) in rideArrivals) {
        for (final (o, sec) in _footpaths[s]) {
          final arr = at + cost(sec);
          if (arr < cur[o]) {
            cur[o] = arr;
            curT[o] = atT + sec;
            pWalkFrom[k][o] = s;
            next.add(o);
          }
        }
      }
      marked = next;
    }

    final out = <Itinerary>[];
    var bestSoFar = _inf;
    for (var k = 1; k <= rounds; k++) {
      var best = _inf;
      var bestStop = -1;
      egressTime.forEach((s, sec) {
        if (tau[k][s] < _inf && tau[k][s] + sec < best) {
          best = tau[k][s] + sec;
          bestStop = s;
        }
      });
      // Keep only Pareto-better options: more rides must buy real time.
      if (bestStop < 0 || best >= bestSoFar - 120) continue;
      bestSoFar = best;
      final it = _build(
        k,
        bestStop,
        origin,
        dest,
        tau,
        pRoute,
        pBoard,
        pAlight,
        pWalkFrom,
        pWait,
        originName,
        destName,
      );
      if (it != null) out.add(it);
    }
    return out;
  }

  Itinerary? _build(
    int k,
    int endStop,
    Geo origin,
    Geo dest,
    List<List<int>> tau,
    List<List<int>> pRoute,
    List<List<int>> pBoard,
    List<List<int>> pAlight,
    List<List<int>> pWalkFrom,
    List<List<int>> pWait,
    String originName,
    String destName,
  ) {
    final legs = <Leg>[];
    var s = endStop;
    var round = k;
    var guard = 0;
    var afterWalk = false;
    while (round > 0 && guard++ < 64) {
      // Step down to the round where this arrival was actually produced.
      while (!afterWalk && round > 0 && tau[round][s] == tau[round - 1][s]) {
        round--;
      }
      if (round == 0) break;
      final walkFrom = pWalkFrom[round][s];
      if (!afterWalk && walkFrom >= 0) {
        final a = data.stops[walkFrom], b = data.stops[s];
        final d = distanceBetween(a.geo, b.geo);
        legs.add(
          Leg.walk(
            seconds: walkSeconds(d),
            metres: (d * config.walkDetour).round(),
            path: [a.geo, b.geo],
            fromName: a.displayName,
            toName: b.displayName,
          ),
        );
        s = walkFrom;
        afterWalk = true;
        continue;
      }
      afterWalk = false;
      if (pRoute[round][s] < 0) return null;
      final r = data.routes[pRoute[round][s]];
      final bp = pBoard[round][s], ap = pAlight[round][s];
      final cum = _cum[r.index];
      final metres = r.dist[ap] - r.dist[bp];
      legs.add(
        Leg.ride(
          route: r,
          fromPos: bp,
          toPos: ap,
          seconds: cum[ap] - cum[bp],
          waitSeconds: pWait[round][s],
          metres: metres,
          path: r.shapeBetween(bp, ap),
          fromName: data.stops[r.stops[bp]].displayName,
          toName: data.stops[r.stops[ap]].displayName,
          fare: estimateFare(r, metres),
        ),
      );
      s = r.stops[bp];
      round--;
    }
    final first = data.stops[s];
    final last = data.stops[endStop];
    final dA = distanceBetween(origin, first.geo);
    final dE = distanceBetween(last.geo, dest);
    final ordered = <Leg>[
      Leg.walk(
        seconds: walkSeconds(dA),
        metres: (dA * config.walkDetour).round(),
        path: [origin, first.geo],
        fromName: originName,
        toName: first.displayName,
      ),
      ...legs.reversed,
      Leg.walk(
        seconds: walkSeconds(dE),
        metres: (dE * config.walkDetour).round(),
        path: [last.geo, dest],
        fromName: last.displayName,
        toName: destName,
      ),
    ];
    final merged = <Leg>[];
    for (final l in ordered) {
      if (l.kind == LegKind.walk && l.metres < 15) continue;
      if (l.kind == LegKind.walk &&
          merged.isNotEmpty &&
          merged.last.kind == LegKind.walk) {
        final p = merged.removeLast();
        merged.add(
          Leg.walk(
            seconds: p.seconds + l.seconds,
            metres: p.metres + l.metres,
            path: [...p.path, ...l.path],
            fromName: p.fromName,
            toName: l.toName,
          ),
        );
      } else {
        merged.add(l);
      }
    }
    return Itinerary(merged);
  }
}
