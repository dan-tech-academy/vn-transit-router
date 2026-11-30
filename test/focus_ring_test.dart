import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vn_transit/ui/common.dart';

void main() {
  testWidgets('keyboard focus draws a ring and Enter activates', (t) async {
    var taps = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FocusRing(onTap: () => taps++, child: const Text('A')),
        ),
      ),
    );
    BoxDecoration ring() =>
        t
                .widget<DecoratedBox>(
                  find.descendant(
                    of: find.byType(FocusRing),
                    matching: find.byType(DecoratedBox),
                  ),
                )
                .decoration
            as BoxDecoration;
    expect(ring().border, isNull);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(ring().border, isNotNull);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(taps, 1);
  });
}
