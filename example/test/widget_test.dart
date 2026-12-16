import 'dart:math';

import 'package:example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outbox_sync/outbox_sync.dart';

void main() {
  testWidgets('shows one row per retry', (tester) async {
    await tester.pumpWidget(ExampleApp(random: Random(1)));
    expect(find.text('before this retry'), findsNWidgets(6));
  });

  testWidgets('without jitter, shows the plain doubling schedule', (
    tester,
  ) async {
    await tester.pumpWidget(ExampleApp(random: Random(1)));
    await tester.tap(find.text(Jitter.none.name));
    await tester.pumpAndSettle();
    for (final ms in [500, 1000, 2000, 4000, 8000, 16000]) {
      expect(find.text('$ms ms'), findsOneWidget);
    }
  });
}
