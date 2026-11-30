import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoPageRoute;
import 'package:flutter/material.dart';

import 'theme.dart';

import 'package:provider/provider.dart';

import '../l10n.dart';
import '../app_state.dart';
import '../data/geo.dart';
import '../services/transit_api.dart';
import 'map_pick_screen.dart';

class PlaceSearchScreen extends StatefulWidget {
  final String title;
  const PlaceSearchScreen({super.key, required this.title});

  @override
  State<PlaceSearchScreen> createState() => _PlaceSearchScreenState();
}

class _PlaceSearchScreenState extends State<PlaceSearchScreen> {
  final _controller = TextEditingController();
  bool _searchedOnline = false;
  List<Place> _stops = [];
  List<Suggestion> _online = [];

  /// Groups this screen's suggestions and the final lookup into one billed
  /// request.
  final _session =
      '${DateTime.now().microsecondsSinceEpoch}-${identityHashCode(Object())}';
  bool _loading = false;
  String? _error;
  int _seq = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    final q = text.trim();
    _seq++;
    setState(() {
      _stops = q.length < 2 ? [] : _matchStops(q);
      _online = [];
      _searchedOnline = false;
      _loading = false;
      _error = null;
    });
  }

  // Nominatim's usage policy forbids search-as-you-type, so the online
  // lookup only runs when the user submits the query.
  void _onSubmitted(String text) {
    final q = text.trim();
    if (q.length < 3) return;
    setState(() {
      _loading = true;
      _searchedOnline = true;
    });
    _searchOnline(q);
  }

  List<Place> _matchStops(String q) {
    final app = context.read<AppState>();
    final data = app.data!;
    final needle = foldVi(q);
    final seen = <String, List<Geo>>{};
    final out = <Place>[];
    for (final s in data.stops) {
      if (s.name.isEmpty || s.routes.isEmpty) continue;
      if (!foldVi(s.name).contains(needle)) continue;
      final city = data.routes[s.routes.first].city;
      // Collapse platforms of one stop, keep same-name stops elsewhere.
      final same = seen[s.name] ??= [];
      if (same.any((g) => distanceBetween(g, s.geo) < 250)) continue;
      same.add(s.geo);
      final lines = {for (final r in s.routes) data.routes[r].label}.take(5);
      out.add(
        Place(
          s.name,
          tr(
            'Trạm · $city · tuyến ${lines.join(', ')}',
            'Stop · $city · lines ${lines.join(', ')}',
          ),
          s.geo,
          isStop: true,
        ),
      );
      if (out.length >= 10) break;
    }
    return out;
  }

  Future<void> _searchOnline(String q) async {
    final app = context.read<AppState>();
    final seq = ++_seq;
    try {
      final res = await app.api.suggest(
        q,
        session: _session,
        near: app.lastKnown ?? app.city.center,
        lang: app.lang,
      );
      if (!mounted || seq != _seq) return;
      setState(() {
        _online = res;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _online = [];
        _loading = false;
        _error = tr(
          'Không tìm được địa điểm trực tuyến. Kiểm tra kết nối mạng.',
          'Online place search failed. Check your connection.',
        );
      });
    }
  }

  Future<void> _locate(Suggestion s) async {
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _loading = true);
    try {
      final p = await app.api.locate(s, session: _session);
      if (mounted) _done(p);
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Không lấy được vị trí địa điểm này.',
              'Could not get this place\'s location.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _done(Place p) {
    context.read<AppState>().remember(p);
    Navigator.of(context).pop(p);
  }

  Future<void> _useMyLocation() async {
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _loading = true);
    try {
      final g = await app.locate();
      if (mounted) {
        Navigator.of(context).pop(Place(AppState.myLocationName, '', g));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickOnMap() async {
    final p = await Navigator.of(context)
        .push<Place>(CupertinoPageRoute(builder: (_) => const MapPickScreen()));
    if (p != null && mounted) _done(p);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final typing = _controller.text.trim().length >= 2;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        backgroundColor: scheme.surface,
        titleSpacing: 0,
        title: TextField(
          key: const Key('place-query'),
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _onChanged,
          onSubmitted: _onSubmitted,
          decoration: InputDecoration(
            hintText: widget.title,
            isDense: true,
            filled: true,
            fillColor: scheme.surfaceContainerHigh,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(Corners.small),
            ),
            enabledBorder: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(Corners.small),
            ),
            focusedBorder: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(Corners.small),
            ),
          ),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w400),
        ),
        actions: [
          if (_controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(CupertinoIcons.xmark_circle_fill),
              onPressed: () {
                _controller.clear();
                _onChanged('');
              },
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: _loading
              ? const LinearProgressIndicator(minHeight: 2)
              : const SizedBox(height: 2),
        ),
      ),
      body: ListView(
        children: [
          ListTile(
            key: const Key('use-my-location'),
            leading: const Icon(CupertinoIcons.location_fill),
            title: Text(tr('Vị trí của tôi', 'My location')),
            onTap: _useMyLocation,
          ),
          ListTile(
            key: const Key('pick-on-map'),
            leading: const Icon(CupertinoIcons.map_fill),
            title: Text(tr('Chọn trên bản đồ', 'Pick on map')),
            onTap: _pickOnMap,
          ),
          const SizedBox(height: 8),
          if (!typing) ...[
            if (app.home != null) _tile(app.home!, CupertinoIcons.house_fill),
            if (app.work != null)
              _tile(app.work!, CupertinoIcons.briefcase_fill),
            if (app.saved.isNotEmpty) _header(tr('Đã lưu', 'Saved')),
            for (final p in app.saved) _tile(p, CupertinoIcons.star_fill),
            if (app.recent.isNotEmpty) _header(tr('Gần đây', 'Recent')),
            for (final p in app.recent) _tile(p, CupertinoIcons.clock),
          ] else ...[
            if (_stops.isNotEmpty) _header(tr('Trạm dừng', 'Stops')),
            for (final p in _stops) _tile(p, Icons.directions_bus_rounded),
            if (_online.isNotEmpty) _header(tr('Địa điểm', 'Places')),
            for (final (i, p) in _online.indexed)
              ListTile(
                key: Key('suggestion-$i'),
                leading: const Icon(CupertinoIcons.location),
                title: Text(p.name),
                subtitle: p.subtitle.isEmpty ? null : Text(p.subtitle),
                onTap: () => _locate(p),
              ),
            if (_online.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  'Google Maps',
                  key: const Key('places-attribution'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (!_searchedOnline && _controller.text.trim().length >= 3)
              ListTile(
                key: const Key('search-online'),
                leading: const Icon(CupertinoIcons.search),
                title: Text(
                  tr(
                    'Tìm địa danh “${_controller.text.trim()}”',
                    'Search places for “${_controller.text.trim()}”',
                  ),
                ),
                subtitle: const Text('Google Maps'),
                onTap: () => _onSubmitted(_controller.text),
              ),
            if (_searchedOnline &&
                !_loading &&
                _stops.isEmpty &&
                _online.isEmpty &&
                _error == null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(tr('Không có kết quả.', 'No results.')),
              ),
          ],
        ],
      ),
    );
  }

  Widget _header(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  Widget _tile(Place p, IconData icon) => ListTile(
    leading: Icon(icon),
    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: p.subtitle.isEmpty
        ? null
        : Text(
            trStopSubtitle(p.subtitle),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
    trailing: IconButton(
      tooltip: tr('Lưu địa điểm', 'Save place'),
      icon: Icon(
        context.watch<AppState>().isSaved(p)
            ? CupertinoIcons.star_fill
            : CupertinoIcons.star,
      ),
      onPressed: () => context.read<AppState>().toggleSaved(p),
    ),
    onTap: () => _done(p),
  );
}
