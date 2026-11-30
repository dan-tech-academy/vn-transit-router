import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoIcons, CupertinoPageRoute;
import 'package:flutter/material.dart';

import 'theme.dart';

import 'package:provider/provider.dart';

import '../app_state.dart';
import '../data/geo.dart';
import '../data/transit_data.dart';
import '../l10n.dart';
import '../routing/itinerary.dart';
import '../services/transit_api.dart';
import 'common.dart';
import 'itinerary_screen.dart';
import 'place_search_screen.dart';
import 'settings_screen.dart';
import 'stop_detail_screen.dart';

class PlannerScreen extends StatefulWidget {
  const PlannerScreen({super.key});

  @override
  State<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends State<PlannerScreen> {
  List<Itinerary>? _results;
  bool _loading = false;
  Object? _error;
  int _searchNo = 0;
  DateTime _searchedAt = DateTime.now();

  /// Null means leave now.
  DateTime? _departAt;
  late final AppState _app;
  int _tick = 0;
  final _map = GheeMapController();
  final _sheet = DraggableScrollableController();
  static const _sheetSize = 0.46;
  static const _sheetMin = 0.14;

  /// Stops drawn around the map centre while no trip is shown.
  List<Stop> _stops = const [];

  /// The data [_stops] came from; its stops mean nothing in another city's.
  TransitData? _stopsOf;

  static const _samples = [
    (
      'TP.HCM: Chợ Bến Thành → Suối Tiên',
      Place('Chợ Bến Thành', 'TP. Hồ Chí Minh', Geo(10.7725, 106.6980)),
      Place('Khu du lịch Suối Tiên', 'TP. Thủ Đức', Geo(10.8665, 106.8030)),
    ),
    (
      'Hà Nội: Hồ Gươm → Bến xe Mỹ Đình',
      Place('Hồ Gươm', 'Hoàn Kiếm, Hà Nội', Geo(21.0287, 105.8524)),
      Place('Bến xe Mỹ Đình', 'Nam Từ Liêm, Hà Nội', Geo(21.0285, 105.7780)),
    ),
    (
      'Hà Nội: Ga Cát Linh → Hà Đông',
      Place('Ga Cát Linh', 'Đống Đa, Hà Nội', Geo(21.0283, 105.8275)),
      Place('Ga Hà Đông', 'Hà Đông, Hà Nội', Geo(20.9710, 105.7790)),
    ),
  ];

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _tick = _app.planTick;
    _app.addListener(_onApp);
  }

  @override
  void dispose() {
    _app.removeListener(_onApp);
    super.dispose();
  }

  void _onApp() {
    if (_app.planTick == _tick) return;
    _tick = _app.planTick;
    _search();
  }

  Future<void> _search() async {
    final from = _app.from, to = _app.to;
    if (from == null || to == null || !mounted) return;
    final no = ++_searchNo;
    final at = _departAt ?? DateTime.now();
    setState(() {
      _searchedAt = at;
      _results = null;
      _error = null;
      _loading = true;
    });
    _raiseSheet(true);
    List<Itinerary>? found;
    Object? error;
    try {
      found = await _app.api.plan(
        from,
        to,
        departAt: _departAt,
        preference: _app.preference,
        metroOnly: _app.metroOnly,
        lang: _app.lang,
      );
    } catch (e) {
      error = e;
    }
    if (!mounted || no != _searchNo) return;
    setState(() {
      _loading = false;
      _results = found;
      _error = error;
    });
    final shown = found ?? const <Itinerary>[];
    _raiseSheet(shown.isEmpty);
    if (shown.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _map.fit([for (final l in shown.first.legs) ...l.path]);
    });
  }

  /// The share of the height the sheet takes with a trip on the map: lower
  /// on short screens to leave the trip some map.
  double _tripSheet() {
    final h = MediaQuery.sizeOf(context).height;
    final top = MediaQuery.paddingOf(context).top + 250;
    return ((h - top - 140) / h).clamp(_sheetMin, _sheetSize);
  }

  /// Brings the sheet back so the trip on the map is not covered. With no
  /// trip to show ([full]) it stays up so its message is seen.
  void _raiseSheet(bool full) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_sheet.isAttached) return;
      final size = full ? _sheetSize : _tripSheet();
      _sheet.reset();
      if (size < _sheetSize) {
        // After the reset has scrolled the list back to the top.
        Future.delayed(const Duration(milliseconds: 300), () {
          if (!mounted || !_sheet.isAttached) return;
          _sheet.animateTo(
            size,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        });
      }
    });
  }

  void _showStops(Geo c) {
    final data = _app.data;
    if (data == null || !mounted) return;
    setState(() {
      _stopsOf = data;
      _stops = [for (final (s, _) in data.stopsNear(c, 1500, limit: 60)) s];
    });
  }

  void _clear() {
    _searchNo++;
    setState(() {
      _results = null;
      _error = null;
      _loading = false;
    });
    _app.clearPlan();
  }

  Future<Place?> _choose(String title) => Navigator.of(context).push<Place>(
    CupertinoPageRoute(builder: (_) => PlaceSearchScreen(title: title)),
  );

  Future<void> _pick(bool from) async {
    final p = await _choose(
      from
          ? tr('Chọn điểm đi', 'Choose origin')
          : tr('Chọn điểm đến', 'Choose destination'),
    );
    if (p == null) return;
    _app.planWith(from: from ? p : null, to: from ? null : p);
  }

  /// Saved trips keep the "My location" label, not where the user was.
  Future<void> _openTrip(Place a, Place b) async {
    Future<Place> fresh(Place p) async {
      if (p.name != AppState.myLocationName) return p;
      try {
        return Place(p.name, '', await _app.locate());
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$e')));
        }
        rethrow;
      }
    }

    try {
      final from = await fresh(a), to = await fresh(b);
      _app.planWith(from: from, to: to);
    } catch (_) {}
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    // A picked time may have passed while the app stayed open.
    final base = _departAt != null && _departAt!.isAfter(now)
        ? _departAt!
        : now;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('depart-now'),
              leading: const Icon(CupertinoIcons.bolt_fill),
              title: Text(tr('Đi ngay', 'Leave now')),
              onTap: () => Navigator.pop(context, 'now'),
            ),
            ListTile(
              key: const Key('depart-pick'),
              leading: const Icon(CupertinoIcons.clock),
              title: Text(tr('Chọn giờ', 'Pick a time')),
              onTap: () => Navigator.pop(context, 'pick'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'now') {
      setState(() => _departAt = null);
      _search();
      return;
    }
    final today = DateTime(now.year, now.month, now.day);
    var picked = base;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 200,
                child: CupertinoDatePicker(
                  key: const Key('depart-wheel'),
                  use24hFormat: true,
                  initialDateTime: base,
                  minimumDate: today,
                  maximumDate: now.add(const Duration(days: 60)),
                  onDateTimeChanged: (v) => picked = v,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('depart-done'),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(tr('Xong', 'Done')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final p = picked;
    setState(
      () => _departAt = DateTime(p.year, p.month, p.day, p.hour, p.minute),
    );
    _search();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final data = app.data!;
    final shown = _results?.isNotEmpty == true ? _results!.first : null;
    // A search is shown, running or failed: the sheet is not the idle one.
    final busy = _results != null || _loading || _error != null;
    return Scaffold(
      body: Stack(
        children: [
          const MapStatusBar(),
          GheeMap(
            // A new map when the city changes, opened on that city.
            key: ValueKey(app.city.id),
            controller: _map,
            // The user's position only when it is in the chosen city.
            center:
                app.lastKnown != null &&
                    distanceBetween(app.lastKnown!, app.city.center) < 60000
                ? app.lastKnown!
                : app.city.center,
            padding: mapPadding(
              context,
              shown == null ? _sheetSize : _tripSheet(),
              bar: 250,
            ),
            onIdle: _showStops,
            lines: shown == null ? const [] : legLines(shown),
            dots: [
              if (!busy)
                for (final s
                    in identical(_stopsOf, data) ? _stops : const <Stop>[])
                  MapDot(
                    s.geo,
                    s.routes.isEmpty
                        ? walkColor
                        : modeColor(data.routes[s.routes.first]),
                    label: s.name,
                    onTap: () => Navigator.of(context).push(
                      CupertinoPageRoute(
                        builder: (_) => StopDetailScreen(stop: s),
                      ),
                    ),
                  ),
            ],
            pins: [
              if (app.from != null)
                MapPin(
                  app.from!.geo,
                  originColor,
                  Icons.trip_origin,
                  centred: true,
                ),
              if (app.to != null)
                MapPin(app.to!.geo, destColor, CupertinoIcons.location_solid),
            ],
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: _endpointsCard(app, scheme),
                ),
                _options(app),
              ],
            ),
          ),
          mapSheet(
            context,
            controller: _sheet,
            initial: _sheetSize,
            min: _sheetMin,
            max: 0.7,
            children: (_) => busy ? _resultList(app) : _idle(app),
          ),
        ],
      ),
    );
  }

  Widget _options(AppState app) {
    Widget pref(RoutePreference p, String label, String key) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        key: Key(key),
        label: Text(label),
        selected: app.preference == p,
        onSelected: (_) => app.setRouting(preference: p),
      ),
    );
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              key: const Key('depart'),
              avatar: const Icon(CupertinoIcons.clock, size: 18),
              label: Text(
                _departAt == null
                    ? tr('Đi ngay', 'Leave now')
                    : fmtDateTime(_departAt!),
              ),
              onPressed: _pickTime,
            ),
          ),
          pref(
            RoutePreference.fastest,
            tr('Nhanh nhất', 'Fastest'),
            'pref-fast',
          ),
          pref(
            RoutePreference.lessWalking,
            tr('Ít đi bộ', 'Less walking'),
            'pref-walk',
          ),
          pref(
            RoutePreference.fewerTransfers,
            tr('Ít chuyển tuyến', 'Fewer transfers'),
            'pref-transfers',
          ),
          FilterChip(
            key: const Key('metro-only'),
            label: Text(tr('Chỉ metro', 'Metro only')),
            selected: app.metroOnly,
            onSelected: (v) => app.setRouting(metroOnly: v),
          ),
        ],
      ),
    );
  }

  Widget _endpointsCard(AppState app, ColorScheme scheme) => Container(
    decoration: BoxDecoration(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(Corners.card),
      boxShadow: floatShadow,
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 2, 6),
      child: Row(
        children: [
          // Start and end marks joined by a short track, as in Apple Maps.
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(CupertinoIcons.circle_fill, size: 10, color: Ios.blue),
              Container(
                width: 2,
                height: 22,
                margin: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
              const Icon(CupertinoIcons.circle_fill, size: 10, color: Ios.red),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              children: [
                _field(
                  app.from,
                  tr('Điểm đi', 'From'),
                  () => _pick(true),
                  const Key('from'),
                ),
                const SizedBox(height: 2),
                _field(
                  app.to,
                  tr('Đi đâu?', 'Where to?'),
                  () => _pick(false),
                  const Key('to'),
                ),
              ],
            ),
          ),
          Column(
            children: [
              IconButton(
                key: const Key('settings'),
                tooltip: tr('Cài đặt', 'Settings'),
                icon: const Icon(CupertinoIcons.gear),
                onPressed: () => Navigator.of(context).push(
                  CupertinoPageRoute(builder: (_) => const SettingsScreen()),
                ),
              ),
              IconButton(
                key: const Key('swap'),
                tooltip: tr('Đổi chiều', 'Swap'),
                icon: const Icon(CupertinoIcons.arrow_up_arrow_down),
                onPressed: app.swapEndpoints,
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _field(Place? p, String hint, VoidCallback onTap, Key key) => InkWell(
    key: key,
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Container(
      height: 44,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        p == null ? hint : AppState.placeName(p),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 16,
          fontWeight: p == null ? FontWeight.w400 : FontWeight.w600,
          color: p == null
              ? Theme.of(context).colorScheme.onSurfaceVariant
              : null,
        ),
      ),
    ),
  );

  /// Home/work shortcut: tap to go there, long-press to change or remove.
  Widget _shortcut(
    String key,
    IconData icon,
    String label,
    Place? place,
    Future<void> Function(Place?) set,
  ) {
    Future<void> assign() async {
      final p = await _choose(label);
      if (p != null) await set(p);
    }

    return Expanded(
      child: Card(
        color: Theme.of(context).colorScheme.surfaceContainer,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          key: Key(key),
          dense: true,
          leading: Icon(icon),
          title: Text(label),
          subtitle: Text(
            place?.name ?? tr('Chạm để đặt', 'Tap to set'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: place == null ? assign : () => _app.planWith(to: place),
          onLongPress: place == null
              ? null
              : () => showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  builder: (context) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          leading: const Icon(CupertinoIcons.pencil),
                          title: Text(tr('Đổi địa điểm', 'Change place')),
                          onTap: () {
                            Navigator.pop(context);
                            assign();
                          },
                        ),
                        ListTile(
                          leading: const Icon(CupertinoIcons.trash),
                          title: Text(tr('Xoá', 'Remove')),
                          onTap: () {
                            Navigator.pop(context);
                            set(null);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  List<Widget> _idle(AppState app) {
    final t = Theme.of(context);
    return [
      Row(
        children: [
          _shortcut(
            'fav-home',
            CupertinoIcons.house_fill,
            tr('Nhà', 'Home'),
            app.home,
            app.setHome,
          ),
          const SizedBox(width: 8),
          _shortcut(
            'fav-work',
            CupertinoIcons.briefcase_fill,
            tr('Cơ quan', 'Work'),
            app.work,
            app.setWork,
          ),
        ],
      ),
      if (app.trips.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text(
          tr('Lộ trình đã lưu', 'Saved trips'),
          style: t.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final (a, b) in app.trips)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              color: t.colorScheme.surfaceContainer,
              child: ListTile(
                leading: const Icon(CupertinoIcons.bookmark_fill),
                title: Text(
                  '${AppState.placeName(a)} → ${AppState.placeName(b)}',
                ),
                trailing: IconButton(
                  tooltip: tr('Xoá', 'Remove'),
                  icon: const Icon(
                    CupertinoIcons.xmark,
                    size: 16,
                    color: Ios.grey,
                  ),
                  onPressed: () => app.toggleTrip(a, b),
                ),
                onTap: () => _openTrip(a, b),
              ),
            ),
          ),
      ],
      if (app.saved.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text(
          tr('Địa điểm đã lưu', 'Saved places'),
          style: t.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final p in app.saved)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              color: t.colorScheme.surfaceContainer,
              child: ListTile(
                leading: const Icon(CupertinoIcons.star_fill),
                title: Text(p.name),
                subtitle: p.subtitle.isEmpty
                    ? null
                    : Text(trStopSubtitle(p.subtitle)),
                trailing: IconButton(
                  tooltip: tr('Xoá', 'Remove'),
                  icon: const Icon(
                    CupertinoIcons.xmark,
                    size: 16,
                    color: Ios.grey,
                  ),
                  onPressed: () => app.toggleSaved(p),
                ),
                onTap: () => app.planWith(to: p),
              ),
            ),
          ),
      ],
      const SizedBox(height: 16),
      Text(tr('Thử nhanh', 'Quick try'), style: t.textTheme.titleMedium),
      const SizedBox(height: 8),
      for (final (label, a, b) in _samples)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Card(
            color: t.colorScheme.surfaceContainer,
            child: ListTile(
              leading: const Icon(CupertinoIcons.bolt_fill),
              title: Text(label),
              trailing: const Icon(
                CupertinoIcons.chevron_right,
                size: 16,
                color: Ios.grey,
              ),
              onTap: () => app.planWith(from: a, to: b),
            ),
          ),
        ),
    ];
  }

  List<Widget> _resultList(AppState app) {
    final t = Theme.of(context);
    final results = _results ?? const <Itinerary>[];
    final from = app.from, to = app.to;
    if (from == null || to == null) return const [];
    final tripSaved = app.isTripSaved(from, to);
    final header = Row(
      children: [
        Expanded(
          child: Text(
            _results == null
                ? tr('Tìm lộ trình', 'Directions')
                : tr(
                    '${results.length} lộ trình · khởi hành ${fmtClock(_searchedAt)}',
                    '${results.length} option${results.length == 1 ? '' : 's'} · leaving ${fmtClock(_searchedAt)}',
                  ),
            style: t.textTheme.labelLarge?.copyWith(
              color: t.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        IconButton(
          key: const Key('clear'),
          visualDensity: VisualDensity.compact,
          tooltip: tr('Xoá tìm kiếm', 'Clear search'),
          icon: const Icon(CupertinoIcons.xmark, size: 16, color: Ios.grey),
          onPressed: _clear,
        ),
        IconButton(
          key: const Key('save-trip'),
          visualDensity: VisualDensity.compact,
          tooltip: tripSaved
              ? tr('Bỏ lưu lộ trình', 'Remove saved trip')
              : tr('Lưu lộ trình', 'Save trip'),
          icon: Icon(
            tripSaved ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
          ),
          onPressed: () => app.toggleTrip(from, to),
        ),
      ],
    );
    return [
      header,
      if (_loading)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (_error != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            children: [
              Text(
                _error is ApiException && (_error as ApiException).limited
                    ? tr(
                        'Bạn tìm quá nhiều lần. Thử lại sau ít phút.',
                        'Too many searches. Try again in a few minutes.',
                      )
                    : tr(
                        'Không tìm được lộ trình. Kiểm tra kết nối mạng.',
                        'Could not get directions. Check your connection.',
                      ),
                key: const Key('plan-error'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('plan-retry'),
                onPressed: _search,
                child: Text(tr('Thử lại', 'Try again')),
              ),
            ],
          ),
        )
      else if (results.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Text(
            app.metroOnly
                ? tr(
                    'Không có lộ trình chỉ dùng metro giữa hai điểm này.',
                    'No metro-only trip between these places.',
                  )
                : tr(
                    'Không tìm thấy lộ trình phù hợp vào giờ này.',
                    'No trip found at this time.',
                  ),
            textAlign: TextAlign.center,
          ),
        )
      else ...[
        for (final (i, it) in results.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ItineraryCard(
              key: Key('itinerary-$i'),
              itinerary: it,
              best: i == 0,
              departAt: _searchedAt,
              onTap: () => Navigator.of(context).push(
                CupertinoPageRoute(
                  builder: (_) => ItineraryScreen(
                    itinerary: it,
                    from: from,
                    to: to,
                    departAt: _searchedAt,
                  ),
                ),
              ),
            ),
          ),
        Text(
          tr('Lộ trình từ Google Maps.', 'Directions by Google Maps.'),
          style: t.textTheme.bodySmall?.copyWith(
            color: t.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ];
  }
}

class ItineraryCard extends StatelessWidget {
  final Itinerary itinerary;
  final bool best;
  final DateTime departAt;
  final VoidCallback onTap;
  const ItineraryCard({
    super.key,
    required this.itinerary,
    required this.best,
    required this.departAt,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final it = itinerary;
    final start = it.startAt(departAt), arrive = it.endAt(departAt);
    final chips = <Widget>[];
    for (final l in it.legs) {
      if (chips.isNotEmpty) {
        chips.add(
          Icon(
            CupertinoIcons.chevron_right,
            size: 16,
            color: t.colorScheme.onSurfaceVariant,
          ),
        );
      }
      if (l.kind == LegKind.walk) {
        chips.add(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.directions_walk_rounded,
                size: 18,
                color: walkInk(context),
              ),
              Text(
                '${fmtMinutes(l.seconds)}\'',
                style: TextStyle(color: walkInk(context), fontSize: 13),
              ),
            ],
          ),
        );
      } else {
        chips.add(LineBadge.leg(l));
      }
    }
    return Material(
      color: t.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(Corners.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          fmtDuration(arrive.difference(start).inSeconds),
                          style: t.textTheme.titleLarge,
                        ),
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            '${fmtClock(start)} – ${fmtClock(arrive)}',
                            style: t.textTheme.bodyMedium?.copyWith(
                              color: t.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (best)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: t.colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              tr('Đề xuất', 'Best'),
                              style: t.textTheme.labelSmall?.copyWith(
                                color: t.colorScheme.onPrimaryContainer,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 2,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: chips,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      [
                        if (it.walkOnly)
                          tr('Chỉ đi bộ', 'Walk only')
                        else
                          it.transfers == 0
                              ? tr('Đi thẳng', 'Direct')
                              : tr(
                                  '${it.transfers} lần chuyển tuyến',
                                  '${it.transfers} transfer${it.transfers > 1 ? 's' : ''}',
                                ),
                        tr(
                          'Đi bộ ${fmtDistance(it.walkMetres)}',
                          'Walk ${fmtDistance(it.walkMetres)}',
                        ),
                        if (it.fare != null) fmtFare(it),
                      ].join(' · '),
                      style: t.textTheme.bodySmall?.copyWith(
                        color: t.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: t.colorScheme.outlineVariant,
            ),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}
