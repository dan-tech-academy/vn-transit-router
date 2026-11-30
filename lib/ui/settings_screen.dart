import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../l10n.dart';
import 'common.dart';
import 'theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final t = Theme.of(context);
    // A grouped section as in iOS Settings: a small caption over a card.
    Widget section(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              title.toUpperCase(),
              style: t.textTheme.labelMedium?.copyWith(
                color: t.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: BoxDecoration(
              color: t.colorScheme.surface,
              borderRadius: BorderRadius.circular(Corners.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
    Widget segmented<T extends Object>(
      Key key,
      T value,
      Map<T, String> options,
      void Function(T) onChanged,
    ) => Container(
      key: key,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Corners.small),
      ),
      child: Row(
        children: [
          for (final e in options.entries)
            Expanded(
              child: Semantics(
                button: true,
                selected: e.key == value,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => onChanged(e.key),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: e.key != value
                          ? Colors.transparent
                          : t.brightness == Brightness.dark
                          ? const Color(0xFF636366)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      e.value,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: e.key == value
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    Widget note(String s) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        s,
        style: t.textTheme.bodySmall?.copyWith(
          color: t.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    return pageStatusBar(
      context,
      Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Row(
                children: [
                  const BackButton(),
                  Text(
                    tr('Cài đặt', 'Settings'),
                    style: t.textTheme.headlineSmall,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              section(tr('Giao diện', 'Appearance'), [
                segmented<ThemeMode>(const Key('theme'), app.themeMode, {
                  ThemeMode.system: tr('Hệ thống', 'System'),
                  ThemeMode.light: tr('Sáng', 'Light'),
                  ThemeMode.dark: tr('Tối', 'Dark'),
                }, app.setThemeMode),
              ]),
              section(tr('Ngôn ngữ', 'Language'), [
                segmented<String>(const Key('lang'), app.lang, const {
                  'vi': 'Tiếng Việt',
                  'en': 'English',
                }, app.setLang),
              ]),
              section(tr('Tìm đường', 'Routing'), [
                SwitchListTile.adaptive(
                  key: const Key('street-walking'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    tr('Đường đi bộ theo phố', 'Street walking paths'),
                  ),
                  value: app.streetWalking,
                  onChanged: (v) => app.setRouting(streetWalking: v),
                ),
                note(
                  tr(
                    'Cần mạng. Gửi toạ độ chặng đi bộ (có thể gồm vị trí của bạn) đến routing.openstreetmap.de.',
                    'Needs a connection. Sends walk end points (which may include your location) to routing.openstreetmap.de.',
                  ),
                ),
              ]),
              section(tr('Bản đồ offline', 'Offline map'), [
                Text(
                  tr(
                    'Vùng bản đồ đã xem được lưu 30 ngày.',
                    'Map areas you have viewed are kept for 30 days.',
                  ),
                ),
                note(
                  tr(
                    'Tìm đường giữa các trạm chạy offline.',
                    'Routing between stops works offline.',
                  ),
                ),
              ]),
              section(tr('Dữ liệu', 'Data'), [
                Text(
                  tr(
                    '© OpenStreetMap contributors (ODbL) · xe-buyt.com',
                    '© OpenStreetMap contributors (ODbL) · xe-buyt.com',
                  ),
                ),
                note(
                  tr(
                    'Vị trí xe là ước tính theo lịch, không phải GPS.',
                    'Vehicle positions are schedule estimates, not GPS.',
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('licenses'),
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: () => showLicensePage(
                      context: context,
                      applicationName: 'Ghee',
                    ),
                    child: Text(tr('Giấy phép', 'Licences')),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
