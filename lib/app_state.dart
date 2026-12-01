import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/data_store.dart';
import 'data/geo.dart';
import 'data/transit_data.dart';
import 'l10n.dart';
import 'routing/itinerary.dart';
import 'services/transit_api.dart';

/// A city whose stops and lines can be downloaded. [id] is the file's `id`
/// in the server's manifest.
class City {
  final String id;
  final String name;
  final Geo center;
  const City(this.id, this.name, this.center);
}

class AppState extends ChangeNotifier {
  static const cities = [
    City('tp-ho-chi-minh', 'TP. Hồ Chí Minh', Geo(10.7725, 106.6980)),
    City('ha-noi', 'Hà Nội', Geo(21.0287, 105.8524)),
  ];

  final TransitApi api;
  AppState({TransitApi? api}) : api = api ?? TransitApi();

  /// Stops and lines of [city], for browsing; trips come from [api].
  TransitData? data;
  Object? loadError;
  City city = cities.first;
  DataStore? _store;
  int _loading = 0;
  List<Place> recent = [];
  SharedPreferences? _prefs;

  // Settings.
  ThemeMode themeMode = ThemeMode.system;
  String lang = 'vi';
  RoutePreference preference = RoutePreference.fastest;
  bool metroOnly = false;

  // Favourites.
  Place? home;
  Place? work;
  List<Place> saved = [];
  List<(Place, Place)> trips = [];

  // Planner endpoints, shared so other screens can start a search.
  Place? from;
  Place? to;
  int tab = 0;
  int planTick = 0;

  void setTab(int i) {
    tab = i;
    notifyListeners();
  }

  /// Opens the planner with these endpoints and runs a search.
  void planWith({Place? from, Place? to}) {
    if (from != null) this.from = from;
    if (to != null) this.to = to;
    tab = 0;
    planTick++;
    notifyListeners();
  }

  void clearPlan() {
    from = to = null;
    notifyListeners();
  }

  void swapEndpoints() {
    final t = from;
    from = to;
    to = t;
    planTick++;
    notifyListeners();
  }

  Geo? lastKnown;

  bool get ready => data != null;

  Future<void> load() async {
    try {
      final prefs = _prefs = await SharedPreferences.getInstance();
      List<Place> places(String key) => [
        for (final s in prefs.getStringList(key) ?? const <String>[])
          Place.fromJson(jsonDecode(s) as Map<String, dynamic>),
      ];
      Place? place(String key) {
        final s = prefs.getString(key);
        return s == null
            ? null
            : Place.fromJson(jsonDecode(s) as Map<String, dynamic>);
      }

      recent = places('recent');
      saved = places('saved');
      home = place('home');
      work = place('work');
      final t = places('trips');
      trips = [for (var i = 0; i + 1 < t.length; i += 2) (t[i], t[i + 1])];
      themeMode = ThemeMode.values[prefs.getInt('theme') ?? 0];
      lang = appLang = prefs.getString('lang') ?? 'vi';
      preference = RoutePreference.values[prefs.getInt('pref') ?? 0];
      metroOnly = prefs.getBool('metroOnly') ?? false;
      final id = prefs.getString('city');
      city = cities.firstWhere((c) => c.id == id, orElse: () => cities.first);
      notifyListeners();

      final support = (await getApplicationSupportDirectory()).path;
      _store = DataStore('$support/transit');
    } catch (e) {
      loadError = e;
      notifyListeners();
      return;
    }
    await _loadCity();
  }

  /// The data in use stays until the new data is ready.
  Future<void> _loadCity() async {
    final store = _store!, id = city.id, turn = ++_loading;
    try {
      var bundle = await store.cached(id);
      if (bundle == null) {
        await store.update(id);
        bundle = await store.cached(id);
        if (bundle == null) throw StateError('Route data is incomplete');
      } else {
        // Newer data is used from the next launch, so lines and stops do
        // not change under a screen that is showing them.
        store.update(id).catchError((_) => false);
      }
      final b = bundle;
      final d = await Isolate.run(
        () => TransitData.fromParts(b.generated, b.parts),
      );
      if (turn != _loading) return;
      data = d;
      loadError = null;
    } catch (e) {
      if (turn != _loading) return;
      loadError = e;
    }
    notifyListeners();
  }

  /// Switches to [c] and downloads its stops and lines if needed.
  /// The current city stays in use, and the error is thrown, when the data
  /// of [c] cannot be loaded.
  Future<void> setCity(City c) async {
    final old = city;
    if (c.id == old.id || data == null) return;
    city = c;
    await _loadCity();
    if (city.id != c.id) return; // another switch came after this one
    final e = loadError;
    if (e != null) {
      city = old;
      loadError = null;
      notifyListeners();
      throw e;
    }
    await _prefs?.setString('city', c.id);
  }

  /// The line of [leg] in the downloaded data: same number and kind, with a
  /// stop where the ride starts, so a trip in another city matches nothing.
  TransitRoute? routeFor(Leg leg) {
    final d = data;
    if (d == null || leg.line.isEmpty || leg.path.isEmpty) return null;
    for (final r in d.routes) {
      if (r.ref != leg.line || r.mode != leg.mode) continue;
      if (r.stops.any(
        (s) => distanceBetween(d.stops[s].geo, leg.path.first) < 400,
      )) {
        return r;
      }
    }
    return null;
  }

  void retryLoad() {
    loadError = null;
    notifyListeners();
    _store == null ? load() : _loadCity();
  }

  Future<void> remember(Place p) async {
    if (p.name == myLocationName) return;
    recent.removeWhere(
      (r) =>
          r.name == p.name &&
          r.subtitle == p.subtitle &&
          distanceBetween(r.geo, p.geo) < 50,
    );
    recent.insert(0, p);
    if (recent.length > 8) recent = recent.sublist(0, 8);
    notifyListeners();
    await _prefs?.setStringList('recent', [
      for (final r in recent) jsonEncode(r.toJson()),
    ]);
  }

  static bool _same(Place a, Place b) =>
      a.name == b.name && distanceBetween(a.geo, b.geo) < 50;

  bool isSaved(Place p) => saved.any((s) => _same(s, p));

  Future<void> toggleSaved(Place p) async {
    if (isSaved(p)) {
      saved.removeWhere((s) => _same(s, p));
    } else {
      saved.insert(0, p);
    }
    notifyListeners();
    await _prefs?.setStringList('saved', [
      for (final r in saved) jsonEncode(r.toJson()),
    ]);
  }

  Future<void> setHome(Place? p) => _setPlace('home', p, (v) => home = v);
  Future<void> setWork(Place? p) => _setPlace('work', p, (v) => work = v);

  Future<void> _setPlace(
    String key,
    Place? p,
    void Function(Place?) set,
  ) async {
    set(p);
    notifyListeners();
    if (p == null) {
      await _prefs?.remove(key);
    } else {
      await _prefs?.setString(key, jsonEncode(p.toJson()));
    }
  }

  bool isTripSaved(Place a, Place b) =>
      trips.any((t) => _same(t.$1, a) && _same(t.$2, b));

  Future<void> toggleTrip(Place a, Place b) async {
    if (isTripSaved(a, b)) {
      trips.removeWhere((t) => _same(t.$1, a) && _same(t.$2, b));
    } else {
      trips.insert(0, (a, b));
    }
    notifyListeners();
    await _prefs?.setStringList('trips', [
      for (final t in trips) ...[
        jsonEncode(t.$1.toJson()),
        jsonEncode(t.$2.toJson()),
      ],
    ]);
  }

  Future<void> setThemeMode(ThemeMode m) async {
    themeMode = m;
    notifyListeners();
    await _prefs?.setInt('theme', m.index);
  }

  Future<void> setLang(String l) async {
    lang = appLang = l;
    notifyListeners();
    await _prefs?.setString('lang', l);
  }

  Future<void> setRouting({
    RoutePreference? preference,
    bool? metroOnly,
  }) async {
    this.preference = preference ?? this.preference;
    this.metroOnly = metroOnly ?? this.metroOnly;
    planTick++;
    notifyListeners();
    await _prefs?.setInt('pref', this.preference.index);
    await _prefs?.setBool('metroOnly', this.metroOnly);
  }

  /// Stored for the device location; shown translated.
  static const myLocationName = 'Vị trí của tôi';
  static String placeName(Place p) =>
      p.name == myLocationName ? tr('Vị trí của tôi', 'My location') : p.name;

  /// Returns the device location, or throws a user-facing message.
  Future<Geo> locate() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw tr(
        'Hãy bật dịch vụ vị trí (GPS) trên thiết bị.',
        'Turn on location services (GPS) on this device.',
      );
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      throw tr(
        'Ứng dụng chưa được cấp quyền vị trí.',
        'The app does not have location permission.',
      );
    }
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 15),
      ),
    );
    lastKnown = Geo(pos.latitude, pos.longitude);
    return lastKnown!;
  }
}
