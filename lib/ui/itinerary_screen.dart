import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoPageRoute;
import 'package:flutter/material.dart';

import 'theme.dart';

import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../l10n.dart';
import '../data/transit_data.dart';
import '../routing/itinerary.dart';
import '../services/transit_api.dart';
import 'common.dart';
import 'route_detail_screen.dart';

/// Plain-text summary of an itinerary for sharing.
String itineraryShareText(
  Itinerary it,
  Place from,
  Place to,
  DateTime departAt,
) {
  final start = it.startAt(departAt), end = it.endAt(departAt);
  final b = StringBuffer()
    ..writeln('${AppState.placeName(from)} → ${AppState.placeName(to)}')
    ..writeln(
      '${fmtDateTime(start)} – ${fmtClock(end)}'
      ' (${fmtDuration(end.difference(start).inSeconds)})'
      '${it.fare != null ? ' · ${tr('vé', 'fare')} ${fmtFare(it)}' : ''}',
    );
  var n = 1;
  for (final (l, at) in legTimes(it, departAt)) {
    final time = fmtClock(at);
    if (l.kind == LegKind.walk) {
      b.writeln(
        tr(
          '$n. $time Đi bộ ${fmtDistance(l.metres)} đến ${_name(l.toName)}',
          '$n. $time Walk ${fmtDistance(l.metres)} to ${_name(l.toName)}',
        ),
      );
    } else {
      b.writeln(
        tr(
          '$n. $time ${modeLabel(l.mode)} ${l.label} từ ${l.fromName} đến ${l.toName} (${l.stopCount} trạm)',
          '$n. $time ${modeLabel(l.mode)} ${l.label} from ${l.fromName} to ${l.toName} (${l.stopCount} stops)',
        ),
      );
    }
    n++;
  }
  b.write(
    tr('Ghee · lộ trình từ Google Maps.', 'Ghee · directions by Google Maps.'),
  );
  return b.toString();
}

/// Each leg with the time it starts: rides at their departure, walks when
/// the previous leg ends (the first so the first ride is caught).
List<(Leg, DateTime)> legTimes(Itinerary it, DateTime asked) {
  final out = <(Leg, DateTime)>[];
  var clock = it.startAt(asked);
  for (final l in it.legs) {
    final at = l.departAt ?? clock;
    out.add((l, at));
    clock = l.arriveAt ?? at.add(Duration(seconds: l.seconds));
  }
  return out;
}

String fmtFare(Itinerary it) => it.fareCurrency == 'VND'
    ? fmtMoney(it.fare!.round())
    : '${it.fare} ${it.fareCurrency}';

String modeLabel(TransitMode m) => switch (m) {
  TransitMode.bus => tr('Xe buýt', 'Bus'),
  TransitMode.metro => tr('Tàu', 'Train'),
  TransitMode.ferry => tr('Tàu thuỷ', 'Ferry'),
};

String _name(String n) =>
    n == AppState.myLocationName ? tr('Vị trí của tôi', 'My location') : n;

class ItineraryScreen extends StatefulWidget {
  final Itinerary itinerary;
  final Place from;
  final Place to;
  final DateTime departAt;
  const ItineraryScreen({
    super.key,
    required this.itinerary,
    required this.from,
    required this.to,
    required this.departAt,
  });

  @override
  State<ItineraryScreen> createState() => _ItineraryScreenState();
}

class _ItineraryScreenState extends State<ItineraryScreen> {
  Itinerary get itinerary => widget.itinerary;
  Place get from => widget.from;
  Place get to => widget.to;
  DateTime get departAt => widget.departAt;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final it = itinerary;
    final points = [for (final l in it.legs) ...l.path];
    if (points.isEmpty) points.add(from.geo);
    final start = it.startAt(departAt), end = it.endAt(departAt);
    return Scaffold(
      body: Stack(
        children: [
          const MapStatusBar(),
          GheeMap(
            center: points.first,
            zoom: 16,
            fit: points,
            padding: mapPadding(context, 0.5, bar: 90),
            lines: legLines(it),
            dots: [
              for (final l in it.rides) ...[
                MapDot(l.path.first, legColor(l)),
                MapDot(l.path.last, legColor(l)),
              ],
            ],
            pins: [
              MapPin(from.geo, originColor, Icons.trip_origin, centred: true),
              MapPin(to.geo, destColor, CupertinoIcons.location_solid),
            ],
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Container(
                decoration: BoxDecoration(
                  color: t.colorScheme.surface,
                  borderRadius: BorderRadius.circular(Corners.card),
                  boxShadow: floatShadow,
                ),
                child: Row(
                  children: [
                    const BackButton(),
                    Expanded(
                      child: Text(
                        '${AppState.placeName(from)} → ${AppState.placeName(to)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('share'),
                      tooltip: tr('Chia sẻ', 'Share'),
                      icon: const Icon(CupertinoIcons.share),
                      onPressed: () => SharePlus.instance.share(
                        ShareParams(
                          text: itineraryShareText(it, from, to, departAt),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          mapSheet(
            context,
            initial: 0.5,
            min: 0.2,
            max: 0.8,
            children: (context) => [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    fmtDuration(end.difference(start).inSeconds),
                    style: t.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      [
                        '${fmtClock(start)} – ${fmtClock(end)}',
                        if (!it.walkOnly)
                          it.transfers == 0
                              ? tr('Đi thẳng', 'Direct')
                              : tr(
                                  '${it.transfers} lần chuyển',
                                  '${it.transfers} transfer${it.transfers > 1 ? 's' : ''}',
                                ),
                        tr(
                          'Đi bộ ${fmtDistance(it.walkMetres)}',
                          'Walk ${fmtDistance(it.walkMetres)}',
                        ),
                        if (it.fare != null)
                          tr('Vé ${fmtFare(it)}', 'Fare ${fmtFare(it)}'),
                      ].join(' · '),
                      style: t.textTheme.bodySmall?.copyWith(
                        color: t.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ..._steps(context),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _steps(BuildContext context) {
    final out = <Widget>[];
    for (final (l, start) in legTimes(itinerary, departAt)) {
      out.add(
        l.kind == LegKind.walk
            ? _walkStep(context, l, start)
            : _rideStep(context, l, start),
      );
    }
    out.add(
      _Step(
        time: fmtClock(itinerary.endAt(departAt)),
        color: destColor,
        icon: CupertinoIcons.location_solid,
        last: true,
        child: Text(
          AppState.placeName(to),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    );
    return out;
  }

  Widget _walkStep(BuildContext context, Leg l, DateTime start) => _Step(
    time: fmtClock(start),
    color: walkColor,
    icon: Icons.directions_walk_rounded,
    dashed: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _name(l.fromName),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          tr(
            'Đi bộ ${fmtDistance(l.metres)} · ${fmtDuration(l.seconds)}',
            'Walk ${fmtDistance(l.metres)} · ${fmtDuration(l.seconds)}',
          ),
        ),
      ],
    ),
  );

  Widget _rideStep(BuildContext context, Leg l, DateTime start) {
    final t = Theme.of(context);
    // The same line in the downloaded city data, when it is there.
    final known = context.read<AppState>().routeFor(l);
    final towards = l.headsign.isEmpty ? l.lineName : l.headsign;
    final badge = Row(
      children: [
        LineBadge.leg(l, large: true),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            towards.isEmpty ? '' : tr('Hướng $towards', 'Towards $towards'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (known != null)
          const Icon(CupertinoIcons.chevron_right, size: 16, color: Ios.grey),
      ],
    );
    final every = l.headwaySeconds;
    return _Step(
      time: fmtClock(start),
      color: legColor(l),
      icon: modeIcon(l.mode),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.fromName, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          known == null
              ? badge
              : InkWell(
                  onTap: () => Navigator.of(context).push(
                    CupertinoPageRoute(
                      builder: (_) => RouteDetailScreen(route: known),
                    ),
                  ),
                  child: badge,
                ),
          const SizedBox(height: 6),
          Text(
            [
              tr('${l.stopCount} trạm', '${l.stopCount} stops'),
              fmtDuration(l.seconds),
              if (every != null)
                tr(
                  '${fmtMinutes(every)} phút/chuyến',
                  'every ${fmtMinutes(every)} min',
                ),
              if (l.agency.isNotEmpty) l.agency,
            ].join(' · '),
            style: t.textTheme.bodySmall?.copyWith(
              color: t.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            tr(
              'Xuống: ${l.toName}${l.arriveAt == null ? '' : ' · ${fmtClock(l.arriveAt!)}'}',
              'Get off: ${l.toName}${l.arriveAt == null ? '' : ' · ${fmtClock(l.arriveAt!)}'}',
            ),
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final String time;
  final Color color;
  final IconData icon;
  final Widget child;
  final bool dashed;
  final bool last;
  const _Step({
    required this.time,
    required this.color,
    required this.icon,
    required this.child,
    this.dashed = false,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 44,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                time,
                style: t.textTheme.labelMedium?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Column(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: Icon(icon, size: 17, color: onColor(color)),
              ),
              if (!last)
                Expanded(
                  child: Container(
                    width: dashed ? 2 : 4,
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: dashed ? 0.45 : 1),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 3, bottom: last ? 0 : 18),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}
