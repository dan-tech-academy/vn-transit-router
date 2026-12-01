import '../data/geo.dart';
import '../data/transit_data.dart';

enum LegKind { walk, ride }

/// What to favour when asking for itineraries.
enum RoutePreference { fastest, lessWalking, fewerTransfers }

class Leg {
  final LegKind kind;
  final int seconds;
  final int metres;
  final List<Geo> path;
  final String fromName;
  final String toName;

  // Ride-only fields.
  final TransitMode mode;
  final String line;
  final String lineName;
  final String headsign;
  final String colour;
  final String textColour;
  final String agency;
  final int stopCount;
  final DateTime? departAt;
  final DateTime? arriveAt;
  final int? headwaySeconds;

  const Leg.walk({
    required this.seconds,
    required this.metres,
    required this.path,
    required this.fromName,
    required this.toName,
  }) : kind = LegKind.walk,
       mode = TransitMode.bus,
       line = '',
       lineName = '',
       headsign = '',
       colour = '',
       textColour = '',
       agency = '',
       stopCount = 0,
       departAt = null,
       arriveAt = null,
       headwaySeconds = null;

  const Leg.ride({
    required this.mode,
    required this.line,
    required this.lineName,
    required this.headsign,
    required this.colour,
    required this.textColour,
    required this.agency,
    required this.stopCount,
    required this.departAt,
    required this.arriveAt,
    required this.headwaySeconds,
    required this.seconds,
    required this.metres,
    required this.path,
    required this.fromName,
    required this.toName,
  }) : kind = LegKind.ride;

  /// The line number, or its name when it has no number.
  String get label => line.isNotEmpty ? line : lineName;
}

class Itinerary {
  final List<Leg> legs;

  /// Door to door, waits included.
  final int seconds;
  final int metres;

  /// Total fare in [fareCurrency], when the provider knows every leg's fare.
  final num? fare;
  final String fareCurrency;

  Itinerary(
    this.legs, {
    required this.seconds,
    required this.metres,
    this.fare,
    this.fareCurrency = '',
  });

  late final int walkMetres = legs
      .where((l) => l.kind == LegKind.walk)
      .fold(0, (a, l) => a + l.metres);
  late final List<Leg> rides = legs
      .where((l) => l.kind == LegKind.ride)
      .toList();
  int _walkBefore(Leg ride) => legs
      .takeWhile((l) => l != ride)
      .where((l) => l.kind == LegKind.walk)
      .fold(0, (a, l) => a + l.seconds);

  /// When to leave the origin: in time for the first ride, or [asked] when
  /// the provider gave no ride times.
  DateTime startAt(DateTime asked) {
    final first = departAt;
    if (first == null) return asked;
    return first.subtract(Duration(seconds: _walkBefore(rides.first)));
  }

  /// Arrival at the destination when leaving at [startAt].
  DateTime endAt(DateTime asked) {
    final last = arriveAt;
    if (last == null) return startAt(asked).add(Duration(seconds: seconds));
    final after = legs.reversed
        .takeWhile((l) => l.kind == LegKind.walk)
        .fold(0, (a, l) => a + l.seconds);
    return last.add(Duration(seconds: after));
  }

  int get transfers => rides.isEmpty ? 0 : rides.length - 1;
  bool get walkOnly => rides.isEmpty;
  DateTime? get departAt => rides.isEmpty ? null : rides.first.departAt;
  DateTime? get arriveAt => rides.isEmpty ? null : rides.last.arriveAt;
  String get signature =>
      rides.map((l) => '${l.label}@${l.fromName}').join('>');
}
