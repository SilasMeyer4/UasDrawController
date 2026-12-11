import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uasdraw/core/models/bindings.dart';
import 'package:uasdraw/core/models/connection_profile.dart';
import 'package:uasdraw/core/models/log_entry.dart';
import 'package:uasdraw/core/services/connection_manager.dart';
import 'package:uasdraw/core/services/log_store.dart';
import 'package:uasdraw/core/widgets/copyable_text.dart';

import 'drawing_screen_test.dart' show buttonFor, scrollTo;
import 'helpers/fake_transport.dart';
import 'widget_test.dart' show withApp;
import 'workspace_workflow_test.dart' show workspaceResponse;

void main() {
  final clipboardWrites = <String>[];

  setUp(() {
    clipboardWrites.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboardWrites.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets(
    'messages are selectable and copy their complete multiline text',
    (tester) async {
      const message =
          'Service failed: /uas_draw/start\nDetails: connection closed';
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: CopyableText(message))),
      );
      expect(find.byType(SelectableText), findsOneWidget);
      await tester.tap(find.byTooltip('Copy message'));
      await tester.pump();
      expect(clipboardWrites, [message]);
      expect(find.text('Copied to clipboard'), findsOneWidget);
    },
  );

  testWidgets('clipboard failures are handled without crashing', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            throw PlatformException(code: 'clipboard_unavailable');
          }
          return null;
        });
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: CopyableText('error details'))),
    );
    await tester.tap(find.byTooltip('Copy message'));
    await tester.pump();
    expect(
      find.textContaining('Could not copy to the clipboard'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('large exports are generated only when Copy is pressed', (
    tester,
  ) async {
    var exports = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CopyTextButton(
            textToCopy: () {
              exports++;
              return 'exported logs';
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(exports, 0);
    await tester.tap(find.byTooltip('Copy message'));
    await tester.pump();
    expect(exports, 1);
    expect(clipboardWrites, ['exported logs']);
  });

  testWidgets(
    'copy logs preserves context, arrival order and the current filter',
    (tester) async {
      await withApp(tester, (h) async {
        final info = LogEntry(
          stamp: DateTime.utc(2026, 11, 29, 10, 20, 30),
          severity: LogSeverity.info,
          node: '/interpreter',
          message: 'G-code loaded',
        );
        final error = LogEntry(
          stamp: DateTime.utc(2026, 11, 29, 10, 20, 31),
          severity: LogSeverity.error,
          node: '/mavros',
          message: 'Mode rejected\nCheck setpoint stream',
        );
        await tester.tap(find.text('Logs'));
        await tester.pump();
        await tester.pump();
        final emptyCopy = tester.widget<CopyTextButton>(
          find.byType(CopyTextButton),
        );
        expect(emptyCopy.enabled, isFalse);

        h.logs.add(info);
        h.logs.add(error);
        await tester.pump(LogStore.flushInterval);
        await tester.pump();
        await tester.tap(find.byTooltip('Copy filtered logs'));
        await tester.pump();
        expect(
          clipboardWrites.last,
          '${info.clipboardText}\n${error.clipboardText}',
        );
        expect(
          clipboardWrites.last,
          contains('2026-11-29T10:20:31.000Z [ERROR] [/mavros]'),
        );

        await tester.tap(find.widgetWithText(FilterChip, 'Error'));
        await tester.pump();
        await tester.tap(find.byTooltip('Copy filtered logs'));
        await tester.pump();
        expect(clipboardWrites.last, error.clipboardText);

        await tester.tap(find.byTooltip('Copy log entry'));
        await tester.pump();
        expect(clipboardWrites.last, error.clipboardText);
      });
    },
  );

  testWidgets('drawing service errors can be copied without selecting text', (
    tester,
  ) async {
    const reason = 'Has no valid gcode data\nUpload a file before starting';
    final transport = FakeTransport()
      ..onServiceCall = (service, args) =>
          service == '/uas_draw/interpreter/start_interpreting'
          ? {'success': false, 'message': reason}
          : workspaceResponse(service, args);
    await withApp(
      tester,
      (h) async {
        await tester.tap(find.text('Drawing'));
        await tester.pump();
        await tester.tap(buttonFor('Start interpreting'));
        await tester.pump();
        await scrollTo(tester, find.byTooltip('Copy drawing error'));
        await tester.tap(find.byTooltip('Copy drawing error'));
        await tester.pump();
        expect(clipboardWrites.last, reason);
        expect(h.cm.isConnected, isTrue);
      },
      bindings: Bindings.mavros(),
      manager: ConnectionManager(transportFactory: () => transport),
    );
  });

  testWidgets('connection errors have a working one-tap copy action', (
    tester,
  ) async {
    await withApp(
      tester,
      (h) async {
        expect(h.cm.error, isNotNull);
        await tester.tap(find.byTooltip('Copy connection error').first);
        await tester.pump();
        expect(clipboardWrites.last, h.cm.error);
      },
      profile: ConnectionProfile(
        name: 'Bad URL',
        wsUrl: 'http://localhost:9090',
      ),
    );
  });
}
