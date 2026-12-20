import 'dart:async';

import 'package:amalfi_pos_desktop/services/desktop_sync_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'periodic ticks cannot overlap and stop prevents late catalog work',
    (tester) async {
      final release = Completer<void>();
      var syncs = 0;
      var pulls = 0;
      final runner = DesktopSyncRunner(
        canRun: () => true,
        interval: const Duration(seconds: 1),
        runSync: () async {
          syncs++;
          await release.future;
        },
        pullCatalog: () async {
          pulls++;
        },
      );
      runner.start();
      runner.start();
      await tester.pump(const Duration(seconds: 5));
      expect(syncs, 1);
      runner.stop();
      release.complete();
      await tester.pump();
      expect(pulls, 0);
      await tester.pump(const Duration(seconds: 5));
      expect(syncs, 1);
      runner.dispose();
    },
  );

  testWidgets(
    'runner never starts without verified authorization, and dispose cancels ticks',
    (tester) async {
      var allowed = false;
      var calls = 0;
      final runner = DesktopSyncRunner(
        canRun: () => allowed,
        interval: const Duration(seconds: 1),
        runSync: () async {
          calls++;
        },
        pullCatalog: () async {
          calls++;
        },
      );
      runner.start();
      await tester.pump(const Duration(seconds: 2));
      expect(calls, 0);
      allowed = true;
      runner.start();
      await tester.pump();
      expect(calls, 2);
      runner.dispose();
      await tester.pump(const Duration(seconds: 3));
      expect(calls, 2);
    },
  );
}
