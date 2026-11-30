import 'theme.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../data/geo.dart';
import '../data/transit_data.dart';
import '../l10n.dart';
import '../routing/router.dart';

const walkColor = Ios.orange;

/// Walking colour for text and icons drawn on the app's own surfaces.
Color walkInk(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFFF9F0A)
    : const Color(0xFFC25E00);

const originColor = Ios.green;
const destColor = Ios.red;

/// Persistent folder for viewed map tiles; set at startup.
String? tileCacheDir;

Color modeColor(TransitRoute r) {
  if (r.colour.startsWith('#') && r.colour.length == 7) {
    final v = int.tryParse(r.colour.substring(1), radix: 16);
    if (v != null) return Color(0xFF000000 | v);
  }
  return modeTint(r.mode);
}

/// One colour per kind of vehicle, whatever colour the line itself has.
Color modeTint(TransitMode m) => switch (m) {
  TransitMode.bus => Ios.green,
  TransitMode.metro => Ios.purple,
  TransitMode.ferry => Ios.teal,
};

/// Readable text colour on [c]; some lines are tagged with very light colours.
/// Black or white, whichever contrasts more with [c].
Color onColor(Color c) {
  const dark = Color(0xFF1C1C1E);
  final l = c.computeLuminance() + 0.05;
  return l / (dark.computeLuminance() + 0.05) > 1.05 / l ? dark : Colors.white;
}

IconData modeIcon(TransitMode m) => switch (m) {
  TransitMode.bus => Icons.directions_bus_rounded,
  TransitMode.metro => Icons.subway_rounded,
  TransitMode.ferry => Icons.directions_boat_rounded,
};

LatLng ll(Geo g) => LatLng(g.lat, g.lon);
Geo geoOf(LatLng p) => Geo(p.latitude, p.longitude);

/// Whole minutes, never 0 for a leg that takes any time.
int fmtMinutes(int seconds) =>
    seconds <= 0 ? 0 : (seconds / 60).round().clamp(1, 1 << 31);

String fmtDuration(int seconds) {
  final m = fmtMinutes(seconds);
  if (m < 60) return tr('$m phút', '$m min');
  return tr('${m ~/ 60} giờ ${m % 60} phút', '${m ~/ 60} h ${m % 60} min');
}

String fmtDistance(num metres) => metres < 1000
    ? '${metres.round()} m'
    : '${(metres / 1000).toStringAsFixed(1)} km';

String fmtMoney(int vnd) {
  final s = vnd.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '$bđ';
}

String fmtClock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Pill showing a line number, e.g. a bus "19" or metro "L1".
class LineBadge extends StatelessWidget {
  final TransitRoute route;
  final bool large;
  const LineBadge(this.route, {super.key, this.large = false});

  @override
  Widget build(BuildContext context) {
    final c = modeColor(route);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: large ? 10 : 7,
        vertical: large ? 5 : 3,
      ),
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(large ? 9 : 7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(modeIcon(route.mode), size: large ? 18 : 14, color: onColor(c)),
          const SizedBox(width: 4),
          Text(
            route.label,
            style: TextStyle(
              color: onColor(c),
              fontWeight: FontWeight.w700,
              fontSize: large ? 16 : 13,
            ),
          ),
        ],
      ),
    );
  }
}

class OsmTileLayer extends StatelessWidget {
  const OsmTileLayer({super.key});

  @override
  Widget build(BuildContext context) => TileLayer(
    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    userAgentPackageName: 'dev.dantech.vn_transit',
    maxZoom: 19,
    // Tiles the user has viewed stay on the device and show when offline.
    tileProvider: NetworkTileProvider(
      cachingProvider: tileCacheDir == null
          ? null
          : BuiltInMapCachingProvider.getOrCreateInstance(
              cacheDirectory: tileCacheDir,
              maxCacheSize: 300000000,
              // Keep showing viewed tiles offline after the server's expiry.
              overrideFreshAge: const Duration(days: 30),
            ),
    ),
  );
}

class OsmAttribution extends StatelessWidget {
  const OsmAttribution({super.key});

  @override
  Widget build(BuildContext context) => const SimpleAttributionWidget(
    source: Text(
      'OpenStreetMap contributors',
      style: TextStyle(color: Colors.black87),
    ),
    backgroundColor: Color(0xCCFFFFFF),
  );
}

Marker dotMarker(
  Geo g,
  Color color, {
  double size = 14,
  VoidCallback? onTap,
  String? label,
}) => Marker(
  point: ll(g),
  width: size + 12,
  height: size + 12,
  child: Semantics(
    label: label,
    button: onTap != null,
    child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: Container(
          width: size,
          height: size,
          // A filled dot on a white disc, as on Apple Maps.
          padding: EdgeInsets.all(size / 5),
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 3)],
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ),
      ),
    ),
  ),
);

/// Room to keep clear of the floating bar and the sheet when fitting a trip,
/// shrunk on short screens so some map is always left to fit into.
EdgeInsets fitPadding(double height, double top, double bottom) {
  final room = (height - 120).clamp(0.0, double.infinity);
  final k = top + bottom > room ? room / (top + bottom) : 1.0;
  return EdgeInsets.fromLTRB(40, top * k, 40, bottom * k);
}

Marker pinMarker(Geo g, Color color, IconData icon) => Marker(
  point: ll(g),
  width: 40,
  height: 40,
  alignment: Alignment.topCenter,
  child: Icon(
    icon,
    color: color,
    size: 40,
    shadows: const [
      Shadow(color: Colors.black38, blurRadius: 4, offset: Offset(0, 1)),
    ],
  ),
);

String fmtDateTime(DateTime t) =>
    '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} ${fmtClock(t)}';

List<Polyline> legPolylines(Itinerary it) => [
  for (final l in it.legs)
    if (l.kind == LegKind.walk)
      Polyline(
        points: l.path.map(ll).toList(),
        strokeWidth: 5,
        color: walkColor,
        pattern: const StrokePattern.dotted(),
      )
    else
      Polyline(
        points: l.path.map(ll).toList(),
        strokeWidth: 6,
        color: modeColor(l.route!),
        borderStrokeWidth: 2,
        borderColor: Colors.white,
      ),
];

/// Sheet over a full-screen map: rounded top, drag handle, map credit.
Widget mapSheet(
  BuildContext context, {
  required double initial,
  required double min,
  required double max,
  DraggableScrollableController? controller,
  required List<Widget> Function(BuildContext) children,
}) {
  final t = Theme.of(context);
  return DraggableScrollableSheet(
    controller: controller,
    initialChildSize: initial,
    minChildSize: min,
    maxChildSize: max,
    snap: true,
    builder: (context, scroll) => DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(Corners.sheet),
        ),
        boxShadow: floatShadow,
      ),
      child: Material(
        color: t.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(Corners.sheet),
        ),
        clipBehavior: Clip.antiAlias,
        // The handle and the map credit stay put while the content scrolls.
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom,
          ),
          child: CustomScrollView(
            controller: scroll,
            slivers: [
              PinnedHeaderSliver(
                child: ColoredBox(
                  color: t.colorScheme.surface,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          width: 36,
                          height: 5,
                          decoration: BoxDecoration(
                            color: t.colorScheme.outlineVariant,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            '© OpenStreetMap',
                            style: t.textTheme.labelSmall?.copyWith(
                              color: t.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList.list(children: children(context)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

SystemUiOverlayStyle _systemBars(BuildContext context, {required bool map}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    // Map tiles stay light in the dark theme, so status icons stay dark there.
    statusBarIconBrightness: dark && !map ? Brightness.light : Brightness.dark,
    statusBarBrightness: dark && !map ? Brightness.dark : Brightness.light,
    // The app draws behind the navigation bar itself.
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
    systemNavigationBarIconBrightness: dark
        ? Brightness.light
        : Brightness.dark,
  );
}

/// System bar colours for a screen with a full-screen map under a sheet.
class MapStatusBar extends StatelessWidget {
  const MapStatusBar({super.key});

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: _systemBars(context, map: true),
    child: const SizedBox.expand(),
  );
}

/// System bar colours that contrast with the page background, for screens
/// without an app bar.
Widget pageStatusBar(BuildContext context, Widget child) =>
    AnnotatedRegion<SystemUiOverlayStyle>(
      value: _systemBars(context, map: false),
      child: child,
    );

/// A tappable area that shows a ring while it has keyboard focus.
class FocusRing extends StatefulWidget {
  const FocusRing({
    super.key,
    required this.onTap,
    required this.child,
    this.radius = Corners.small,
  });

  final VoidCallback onTap;
  final Widget child;
  final double radius;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    return InkWell(
      borderRadius: radius,
      onTap: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: _focused
              ? Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                )
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}

/// A flat card: a rounded tile in [color] showing [icon] and [label], then
/// [child].
class StubCard extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String? label;
  final Widget child;
  final VoidCallback? onTap;

  /// Whether the card sits on the page background rather than on a sheet.
  final bool onPage;
  const StubCard({
    super.key,
    required this.color,
    required this.icon,
    this.label,
    required this.child,
    this.onTap,
    this.onPage = false,
  });

  @override
  Widget build(BuildContext context) {
    final on = onColor(color);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: onPage ? scheme.surface : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Corners.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, color: on, size: label == null ? 26 : 20),
                      if (label != null)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label!,
                            maxLines: 1,
                            style: TextStyle(
                              color: on,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Floating bar over a full-screen map.
class MapTopBar extends StatelessWidget {
  final Widget title;
  final List<Widget> actions;
  final bool back;
  const MapTopBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.back = true,
  });

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(Corners.card),
            boxShadow: floatShadow,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                if (back) const BackButton() else const SizedBox(width: 20),
                Expanded(child: title),
                ...actions,
                if (actions.isEmpty) const SizedBox(width: 16),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Shows [g] in the part of a full-screen map left clear by bar and sheet.
CameraFit fitPoint(BuildContext context, Geo g, double sheet, double zoom) {
  final h = MediaQuery.sizeOf(context).height;
  return CameraFit.coordinates(
    coordinates: [ll(g)],
    minZoom: zoom,
    maxZoom: zoom,
    padding: fitPadding(h, MediaQuery.paddingOf(context).top + 80, h * sheet),
  );
}
