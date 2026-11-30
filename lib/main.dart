import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'l10n.dart';
import 'ui/common.dart';
import 'ui/nearby_screen.dart';
import 'ui/planner_screen.dart';
import 'ui/routes_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Be Vietnam Pro',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState()..load(),
      child: const TransitApp(),
    ),
  );
}

class TransitApp extends StatelessWidget {
  const TransitApp({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return MaterialApp(
      title: 'Ghee',
      themeMode: app.themeMode,
      locale: Locale(app.lang),
      supportedLocales: const [Locale('vi'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (app.loadError != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(CupertinoIcons.wifi_slash, size: 48),
                const SizedBox(height: 16),
                Text(
                  tr(
                    'Không tải được dữ liệu tuyến. Hãy kết nối mạng để tải hoặc sửa dữ liệu.',
                    'Could not load route data. Connect to download or repair it.',
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  '${app.loadError}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: app.retryLoad,
                  icon: const Icon(CupertinoIcons.arrow_clockwise),
                  label: Text(tr('Thử lại', 'Try again')),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (!app.ready) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(tr('Đang tải dữ liệu tuyến...', 'Loading route data...')),
            ],
          ),
        ),
      );
    }
    return pageStatusBar(
      context,
      Scaffold(
        body: IndexedStack(
          index: app.tab,
          children: const [PlannerScreen(), RoutesScreen(), NearbyScreen()],
        ),
        bottomNavigationBar: ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 54,
              child: Row(
                children: [
                  _tab(
                    context,
                    app,
                    0,
                    CupertinoIcons.arrow_branch,
                    tr('Tìm đường', 'Plan'),
                  ),
                  _tab(
                    context,
                    app,
                    1,
                    Icons.directions_bus_rounded,
                    tr('Tuyến', 'Routes'),
                  ),
                  _tab(
                    context,
                    app,
                    2,
                    CupertinoIcons.location_solid,
                    tr('Gần đây', 'Nearby'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(
    BuildContext context,
    AppState app,
    int index,
    IconData icon,
    String label,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final color = app.tab == index ? scheme.primary : scheme.outline;
    return Expanded(
      child: Semantics(
        button: true,
        selected: app.tab == index,
        child: FocusRing(
          onTap: () => app.setTab(index),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: color),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
