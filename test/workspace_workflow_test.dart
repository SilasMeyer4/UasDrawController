import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uasdraw/core/models/bindings.dart';
import 'package:uasdraw/core/services/connection_manager.dart';

import 'drawing_screen_test.dart' show buttonFor, scrollTo;
import 'helpers/fake_transport.dart';
import 'widget_test.dart' show withApp;

Map<String, dynamic> workspaceResponse(
  String service,
  Map<String, dynamic> args,
) {
  return switch (service) {
    '/rosapi/topics' => {
      'topics': [
        '/mavros/state',
        '/uas_draw/data/processed',
        '/UasDraw/joy',
        '/mavros/manual_control/send',
      ],
      'types': [
        'mavros_msgs/msg/State',
        'uas_draw_interfaces/msg/MotionSegment',
        'sensor_msgs/msg/Joy',
        'mavros_msgs/msg/ManualControl',
      ],
    },
    '/rosapi/services' => {
      'services': [
        '/mavros/cmd/command',
        '/uas_draw/load_gcode_content',
        '/uas_draw/interpreter/start_interpreting',
      ],
    },
    '/rosapi/nodes' => {
      'nodes': ['/rosapi', '/uas_draw/GCodeInterpreterNode'],
    },
    '/rosapi/subscribers' => {
      'subscribers': ['/mavros/manual_control'],
    },
    '/uas_draw/load_gcode_content' => {
      'operation_result': {'was_successful': true, 'message': 'G-code parsed'},
    },
    _ => {'success': true, 'message': ''},
  };
}

void main() {
  testWidgets(
    'a socket drop is visible on Drawing and offers manual reconnect',
    (tester) async {
      final first = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await tester.tap(find.text('Drawing'));
          await tester.pump();
          await tester.tap(buttonFor('Start interpreting'));
          await tester.pump();
          first.dropConnection('rosbridge closed (1001: restarting)');
          await tester.pump();
          expect(find.textContaining('1001: restarting'), findsOneWidget);
          expect(find.text('Drawing - not connected'), findsOneWidget);
          final reconnect = tester.widget<TextButton>(
            find.widgetWithText(TextButton, 'Reconnect'),
          );
          expect(reconnect.onPressed, isNotNull);
          expect(h.cm.isConnected, isFalse);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => first),
      );
    },
  );

  testWidgets(
    'upload, start, Offboard and Position use the workspace interfaces',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await tester.tap(find.text('Drawing'));
          await tester.pump();
          // The start control is visible without scrolling past the canvas/settings.
          expect(find.text('Start interpreting').hitTestable(), findsOneWidget);
          await scrollTo(tester, find.text('Load demo g-code'));
          await tester.tap(buttonFor('Load demo g-code'));
          await tester.pump();
          final upload = transport.lastOp('call_service');
          expect(upload['service'], '/uas_draw/load_gcode_content');
          expect((upload['args'] as Map)['content'], contains('G21'));

          await tester.tap(find.text('Flight'));
          await tester.pump();
          final offboardButton = find.widgetWithText(FilledButton, 'Offboard');
          await scrollTo(tester, offboardButton);
          await tester.tap(offboardButton);
          await tester.pump();
          final offboard = transport.lastOp('call_service');
          expect(offboard['service'], '/mavros/cmd/command');
          expect((offboard['args'] as Map)['command'], 176);
          expect((offboard['args'] as Map)['param2'], 6);
          transport.emit({
            'op': 'publish',
            'topic': '/mavros/state',
            'msg': {'connected': true, 'armed': false, 'mode': 'OFFBOARD'},
          });
          await tester.pump();
          expect(find.text('PX4 mode: OFFBOARD'), findsOneWidget);

          await tester.tap(find.text('Drawing'));
          await tester.pump();
          await tester.tap(buttonFor('Start interpreting'));
          await tester.pump();
          final start = transport.lastOp('call_service');
          expect(start['service'], '/uas_draw/interpreter/start_interpreting');
          expect(start['type'], 'std_srvs/srv/Trigger');
          expect(start['args'], isEmpty);

          await tester.tap(find.text('Flight'));
          await tester.pump();
          final positionButton = find.widgetWithText(
            ElevatedButton,
            'Position',
          );
          await scrollTo(tester, positionButton);
          await tester.tap(positionButton);
          await tester.pump();
          expect(
            (transport.lastOp('call_service')['args'] as Map)['param2'],
            3,
          );
          expect(h.cm.isConnected, isTrue);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets('a rejected Start interpreting is a failure, not a success', (
    tester,
  ) async {
    final transport = FakeTransport()
      ..onServiceCall = (service, args) =>
          service == '/uas_draw/interpreter/start_interpreting'
          ? {'success': false, 'message': 'Has no valid gcode data'}
          : workspaceResponse(service, args);
    await withApp(
      tester,
      (h) async {
        await tester.tap(find.text('Drawing'));
        await tester.pump();
        await tester.tap(buttonFor('Start interpreting'));
        await tester.pump();
        await scrollTo(tester, find.text('Start interpreting failed'));
        expect(find.text('Has no valid gcode data'), findsOneWidget);
        expect(h.cm.isConnected, isTrue);
      },
      bindings: Bindings.mavros(),
      manager: ConnectionManager(transportFactory: () => transport),
    );
  });

  testWidgets(
    'upload finishing after switching tabs does not crash the screen',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await tester.tap(find.text('Drawing'));
          await tester.pump();
          await scrollTo(tester, find.text('Load demo g-code'));
          transport.onServiceCall = null;
          await tester.tap(buttonFor('Load demo g-code'));
          await tester.pump();
          final request = transport.lastOp('call_service');
          await tester.tap(find.text('Flight'));
          await tester.pump();
          transport.emit(
            serviceResponse(
              request['id'] as String,
              request['service'] as String,
              {
                'operation_result': {'was_successful': true},
              },
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(h.cm.isConnected, isTrue);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );
}
