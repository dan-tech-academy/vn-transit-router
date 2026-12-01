import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../data/geo.dart';

LatLng ll(Geo g) => LatLng(g.lat, g.lon);
Geo geoOf(LatLng p) => Geo(p.latitude, p.longitude);

/// A line on the map; dotted for walking.
class MapLine {
  final List<Geo> points;
  final Color color;
  final bool dotted;
  const MapLine(this.points, this.color, {this.dotted = false});
}

/// A round stop marker.
class MapDot {
  final Geo at;
  final Color color;
  final double size;
  final String? label;
  final VoidCallback? onTap;
  const MapDot(this.at, this.color, {this.size = 14, this.label, this.onTap});
}

/// An icon whose bottom centre sits on the point.
class MapPin {
  final Geo at;
  final Color color;
  final IconData icon;

  /// Centred on the point instead of standing on it.
  final bool centred;
  const MapPin(this.at, this.color, this.icon, {this.centred = false});
}

class GheeMapController {
  GoogleMapController? _map;
  Geo? _center;

  /// The centre of the visible map, once it has been shown.
  Geo? get center => _center;

  Future<void> move(Geo g, [double? zoom]) async => _map?.animateCamera(
    zoom == null
        ? CameraUpdate.newLatLng(ll(g))
        : CameraUpdate.newLatLngZoom(ll(g), zoom),
  );

  /// Shows all of [points] inside the map's padding.
  Future<void> fit(List<Geo> points, {bool animate = true}) async {
    final m = _map;
    if (m == null || points.isEmpty) return;
    final b = _bounds(points);
    final u = b.northeast == b.southwest
        ? CameraUpdate.newLatLngZoom(b.northeast, 16)
        : CameraUpdate.newLatLngBounds(b, 40);
    try {
      await (animate ? m.animateCamera(u) : m.moveCamera(u));
    } catch (_) {
      // The map has no size yet, or is already gone.
    }
  }
}

LatLngBounds _bounds(List<Geo> points) {
  var s = 90.0, w = 180.0, n = -90.0, e = -180.0;
  for (final p in points) {
    s = math.min(s, p.lat);
    n = math.max(n, p.lat);
    w = math.min(w, p.lon);
    e = math.max(e, p.lon);
  }
  return LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e));
}

/// The Google map used on every screen, drawn from plain lines, dots and
/// pins. [padding] keeps the camera target and the Google logo clear of
/// bars and sheets laid over the map.
class GheeMap extends StatefulWidget {
  final GheeMapController? controller;
  final Geo center;
  final double zoom;

  /// When set, the map opens showing all of these instead of [center].
  final List<Geo>? fit;
  final EdgeInsets padding;
  final List<MapLine> lines;
  final List<MapDot> dots;
  final List<MapPin> pins;

  /// Called with the centre whenever the camera comes to rest, and once
  /// when the map is first shown.
  final ValueChanged<Geo>? onIdle;

  const GheeMap({
    super.key,
    this.controller,
    required this.center,
    this.zoom = 15,
    this.fit,
    this.padding = EdgeInsets.zero,
    this.lines = const [],
    this.dots = const [],
    this.pins = const [],
    this.onIdle,
  });

  @override
  State<GheeMap> createState() => _GheeMapState();
}

class _GheeMapState extends State<GheeMap> {
  late final _own = GheeMapController();
  GheeMapController get _c => widget.controller ?? _own;

  static final _icons = <String, BitmapDescriptor>{};
  static final _pending = <String, Future<void>>{};

  @override
  void initState() {
    super.initState();
    _c._center = widget.center;
  }

  @override
  void dispose() {
    _c._map = null;
    super.dispose();
  }

  static String _dotKey(MapDot d) => 'd${d.color.toARGB32()}/${d.size}';
  static String _pinKey(MapPin p) =>
      'p${p.color.toARGB32()}/${p.icon.fontFamily}/${p.icon.codePoint}';

  /// The icon for [key], or null while it is being drawn.
  BitmapDescriptor? _icon(String key, double size, void Function(Canvas) draw) {
    final have = _icons[key];
    if (have != null) return have;
    _pending[key] ??= () async {
      const scale = 3.0;
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec)..scale(scale);
      draw(canvas);
      final px = (size * scale).ceil();
      final image = await rec.endRecording().toImage(px, px);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      _icons[key] = BitmapDescriptor.bytes(
        png!.buffer.asUint8List(),
        width: size,
        height: size,
      );
    }();
    _pending[key]!.then((_) {
      if (mounted) setState(() {});
    });
    return null;
  }

  BitmapDescriptor? _dotIcon(MapDot d) {
    final box = d.size + 8;
    return _icon(_dotKey(d), box, (c) {
      final o = Offset(box / 2, box / 2);
      c.drawCircle(
        o,
        d.size / 2,
        Paint()
          ..color = const Color(0x40000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
      );
      // A filled dot on a white disc, as on Apple Maps.
      c.drawCircle(o, d.size / 2, Paint()..color = Colors.white);
      c.drawCircle(o, d.size * 0.3, Paint()..color = d.color);
    });
  }

  BitmapDescriptor? _pinIcon(MapPin p) => _icon(_pinKey(p), 40, (c) {
    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(p.icon.codePoint),
        style: TextStyle(
          fontFamily: p.icon.fontFamily,
          package: p.icon.fontPackage,
          fontSize: 40,
          height: 1,
          color: p.color,
          shadows: const [
            Shadow(color: Colors.black38, blurRadius: 4, offset: Offset(0, 1)),
          ],
        ),
      ),
    )..layout();
    tp.paint(c, Offset((40 - tp.width) / 2, (40 - tp.height) / 2));
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final markers = <Marker>{};
    for (final (i, d) in widget.dots.indexed) {
      final icon = _dotIcon(d);
      if (icon == null) continue;
      markers.add(
        Marker(
          markerId: MarkerId('d$i'),
          position: ll(d.at),
          icon: icon,
          anchor: const Offset(0.5, 0.5),
          consumeTapEvents: d.onTap != null,
          onTap: d.onTap,
          zIndexInt: d.size.round(),
        ),
      );
    }
    for (final (i, p) in widget.pins.indexed) {
      final icon = _pinIcon(p);
      if (icon == null) continue;
      markers.add(
        Marker(
          markerId: MarkerId('p$i'),
          position: ll(p.at),
          icon: icon,
          anchor: Offset(0.5, p.centred ? 0.5 : 1),
          zIndexInt: 100,
        ),
      );
    }
    final lines = <Polyline>{};
    for (final (i, l) in widget.lines.indexed) {
      final pts = l.points.map(ll).toList();
      if (!l.dotted) {
        // White casing under the line.
        lines.add(
          Polyline(
            polylineId: PolylineId('c$i'),
            points: pts,
            color: Colors.white,
            width: 9,
            zIndex: 1,
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
          ),
        );
      }
      lines.add(
        Polyline(
          polylineId: PolylineId('l$i'),
          points: pts,
          color: l.color,
          width: l.dotted ? 6 : 5,
          zIndex: 2,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          patterns: l.dotted ? [PatternItem.dot, PatternItem.gap(8)] : const [],
        ),
      );
    }
    return GoogleMap(
      initialCameraPosition: CameraPosition(
        target: ll(widget.center),
        zoom: widget.zoom,
      ),
      style: dark ? _darkStyle : _lightStyle,
      padding: widget.padding,
      markers: markers,
      polylines: lines,
      rotateGesturesEnabled: false,
      tiltGesturesEnabled: false,
      compassEnabled: false,
      mapToolbarEnabled: false,
      zoomControlsEnabled: false,
      myLocationButtonEnabled: false,
      onMapCreated: (m) async {
        _c._map = m;
        final fit = widget.fit;
        if (fit != null && fit.isNotEmpty) {
          // Bounds can only be applied once the map has been laid out.
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (!mounted) return;
          await _c.fit(fit, animate: false);
        }
        widget.onIdle?.call(_c._center ?? widget.center);
      },
      onCameraMove: (p) => _c._center = geoOf(p.target),
      onCameraIdle: () => widget.onIdle?.call(_c._center ?? widget.center),
    );
  }
}

// Google's own transit stop icons are hidden: the app draws its stops.
const _lightStyle =
    '[{"featureType":"transit.station","elementType":"labels.icon",'
    '"stylers":[{"visibility":"off"}]}]';

const _darkStyle =
    '[{"elementType":"geometry","stylers":[{"color":"#1c1c1e"}]},'
    '{"elementType":"labels.text.fill","stylers":[{"color":"#98989f"}]},'
    '{"elementType":"labels.text.stroke","stylers":[{"color":"#1c1c1e"}]},'
    '{"featureType":"road","elementType":"geometry","stylers":[{"color":"#2c2c2e"}]},'
    '{"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#3a3a3c"}]},'
    '{"featureType":"water","elementType":"geometry","stylers":[{"color":"#0b1a2b"}]},'
    '{"featureType":"poi","elementType":"geometry","stylers":[{"color":"#232325"}]},'
    '{"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#1a2a1f"}]},'
    '{"featureType":"transit.station","elementType":"labels.icon",'
    '"stylers":[{"visibility":"off"}]}]';
