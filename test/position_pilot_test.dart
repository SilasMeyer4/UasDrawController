import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uasdraw/core/models/bindings.dart';
import 'package:uasdraw/core/services/connection_manager.dart';
import 'package:uasdraw/features/flight/virtual_joystick.dart';

import 'drawing_screen_test.dart' show scrollTo;
import 'helpers/fake_transport.dart';
import 'widget_test.dart' show withApp;
import 'workspace_workflow_test.dart' show workspaceResponse;

const pilotTopic = '/mavros/manual_control/send';

void status(
  FakeTransport transport, {
  String mode = 'POSCTL',
  bool connected = true,
  bool armed = false,
}) => transport.emit({
  'op': 'publish',
  'topic': '/mavros/state',
  'msg': {'mode': mode, 'connected': connected, 'armed': armed},
});

List<Map<String, dynamic>> pilotFrames(FakeTransport transport) => transport
    .opsOfType('publish')
    .where((frame) => frame['topic'] == pilotTopic)
    .toList();

Map<dynamic, dynamic> lastInput(FakeTransport transport) =>
    pilotFrames(transport).last['msg'] as Map;

Future<void> openPilot(WidgetTester tester, FakeTransport transport) async {
  await tester.tap(find.text('Flight'));
  await tester.pump();
  status(transport);
  await tester.pump();
}

Future<void> enablePilot(WidgetTester tester) async {
  final enable = find.widgetWithText(FilledButton, 'Enable joystick control');
  await scrollTo(tester, enable);
  await tester.tap(enable);
  await tester.pump();
  await tester.tap(find.widgetWithText(FilledButton, 'Enable pilot input'));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

class _DelayedSubscriberTransport extends FakeTransport {
  Map<String, dynamic>? request;

  @override
  Future<void> send(dynamic payload) async {
    if (payload is Map<String, dynamic> &&
        payload['op'] == 'call_service' &&
        payload['service'] == '/rosapi/subscribers') {
      sent.add(payload);
      request = payload;
      return;
    }
    await super.send(payload);
  }

  void reply() => emit(
    serviceResponse(request!['id'] as String, '/rosapi/subscribers', {
      'subscribers': ['/mavros/manual_control'],
    }),
  );
}

void main() {
  testWidgets(
    'a pending enable cannot restart input after backgrounding and resuming',
    (tester) async {
      final transport = _DelayedSubscriberTransport()
        ..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await openPilot(tester, transport);
          await enablePilot(tester);
          expect(transport.request, isNotNull);
          expect(pilotFrames(transport), isEmpty);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          status(transport);
          await tester.pump();
          transport.reply();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(pilotFrames(transport), isEmpty);
          expect(find.text('Enable joystick control'), findsOneWidget);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'disarmed pilot links stay centred and disarming never revives old movement',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await openPilot(tester, transport);
          await enablePilot(tester);
          final stick = find.byKey(const Key('right-flight-stick'));
          expect(tester.widget<VirtualJoystick>(stick).enabled, isFalse);
          expect(lastInput(transport)['x'], 0);
          expect(lastInput(transport)['z'], 500);
          status(transport, armed: true);
          await tester.pump();
          expect(tester.widget<VirtualJoystick>(stick).enabled, isTrue);
          await tester.ensureVisible(stick);
          await tester.pump();
          final pointer = await tester.startGesture(
            tester.getCenter(stick) - const Offset(0, 30),
          );
          await tester.pump();
          expect(lastInput(transport)['x'], greaterThan(0));
          status(transport, armed: false);
          await tester.pump();
          expect(lastInput(transport)['x'], 0);
          final count = pilotFrames(transport).length;
          status(transport, armed: true);
          await tester.pump();
          await pointer.moveBy(const Offset(0, -20));
          await pointer.up();
          await tester.pump(const Duration(milliseconds: 100));
          expect(pilotFrames(transport), hasLength(count));
          expect(tester.widget<VirtualJoystick>(stick).enabled, isFalse);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'an explicit Offboard request sends final neutral before the mode command and stops pilot input',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await openPilot(tester, transport);
          await enablePilot(tester);
          final offboard = find.widgetWithText(FilledButton, 'Offboard');
          await scrollTo(tester, offboard);
          await tester.tap(offboard);
          await tester.pump();
          final commandIndex = transport.sent.lastIndexWhere(
            (frame) =>
                frame['op'] == 'call_service' &&
                frame['service'] == '/mavros/cmd/command',
          );
          expect(commandIndex, greaterThan(0));
          expect(
            transport.sent
                .take(commandIndex)
                .any(
                  (frame) =>
                      frame['op'] == 'publish' &&
                      frame['topic'] == pilotTopic &&
                      (frame['msg'] as Map)['z'] == 500,
                ),
            isTrue,
          );
          expect(
            transport.sent
                .skip(commandIndex + 1)
                .any(
                  (frame) =>
                      frame['op'] == 'publish' && frame['topic'] == pilotTopic,
                ),
            isFalse,
          );
          final count = pilotFrames(transport).length;
          await tester.pump(const Duration(milliseconds: 100));
          expect(pilotFrames(transport), hasLength(count));
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'disarmed preparation sends minimum throttle only and does not auto-enable movement',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await tester.tap(find.text('Flight'));
          await tester.pump();
          status(transport, mode: 'STABILIZED');
          await tester.pump();
          final prepare = find.widgetWithText(
            OutlinedButton,
            'Prepare joystick link (disarmed)',
          );
          await tester.ensureVisible(prepare);
          await tester.tap(prepare);
          await tester.pump();
          await tester.tap(
            find.widgetWithText(FilledButton, 'Prepare minimum-throttle input'),
          );
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 300));
          expect(pilotFrames(transport), isNotEmpty);
          for (final frame in pilotFrames(transport)) {
            final input = frame['msg'] as Map;
            expect(
              [input['x'], input['y'], input['z'], input['r']],
              [0, 0, 0, 0],
            );
          }
          for (final stick in tester.widgetList<VirtualJoystick>(
            find.byType(VirtualJoystick),
          )) {
            expect(stick.enabled, isFalse);
          }
          final request = find.widgetWithText(
            OutlinedButton,
            'Request Position mode',
          );
          await tester.ensureVisible(request);
          await tester.pump();
          await tester.tap(request);
          await tester.pump();
          final calls = transport
              .opsOfType('call_service')
              .where(
                (frame) => !(frame['service'] as String).startsWith('/rosapi/'),
              )
              .toList();
          expect(calls, hasLength(1));
          expect((calls.single['args'] as Map)['command'], 176);
          expect((calls.single['args'] as Map)['param2'], 3);
          status(transport);
          await tester.pump();
          final count = pilotFrames(transport).length;
          await tester.pump(const Duration(milliseconds: 200));
          expect(pilotFrames(transport), hasLength(count));
          expect(find.text('Enable joystick control'), findsOneWidget);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'preparation stops immediately if PX4 becomes armed outside Position',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await tester.tap(find.text('Flight'));
          await tester.pump();
          status(transport, mode: 'STABILIZED');
          await tester.pump();
          final prepare = find.widgetWithText(
            OutlinedButton,
            'Prepare joystick link (disarmed)',
          );
          await tester.ensureVisible(prepare);
          await tester.tap(prepare);
          await tester.pump();
          await tester.tap(
            find.widgetWithText(FilledButton, 'Prepare minimum-throttle input'),
          );
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump();
          final count = pilotFrames(transport).length;
          expect(count, greaterThan(0));
          status(transport, mode: 'STABILIZED', armed: true);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(pilotFrames(transport), hasLength(count));
          expect(tester.widget<OutlinedButton>(prepare).onPressed, isNull);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets('a topic with no actual subscriber cannot enable pilot input', (
    tester,
  ) async {
    final transport = FakeTransport()
      ..onServiceCall = (service, args) => service == '/rosapi/subscribers'
          ? {'subscribers': <String>[]}
          : workspaceResponse(service, args);
    await withApp(
      tester,
      (h) async {
        await openPilot(tester, transport);
        await enablePilot(tester);
        await scrollTo(
          tester,
          find.textContaining('No ROS receiver is listening'),
        );
        expect(pilotFrames(transport), isEmpty);
      },
      bindings: Bindings.mavros(),
      manager: ConnectionManager(transportFactory: () => transport),
    );
  });

  testWidgets(
    'pilot input needs a discovered topic, fresh connected POSCTL status, and explicit confirmation',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await tester.tap(find.text('Flight'));
          await tester.pump();
          final enable = find.widgetWithText(
            FilledButton,
            'Enable joystick control',
          );
          expect(tester.widget<FilledButton>(enable).onPressed, isNull);
          status(transport, mode: 'OFFBOARD');
          await tester.pump();
          expect(tester.widget<FilledButton>(enable).onPressed, isNull);
          status(transport, connected: false);
          await tester.pump();
          expect(tester.widget<FilledButton>(enable).onPressed, isNull);
          status(transport);
          await tester.pump();
          expect(tester.widget<FilledButton>(enable).onPressed, isNotNull);
          expect(
            tester
                .widget<VirtualJoystick>(
                  find.byKey(const Key('left-flight-stick')),
                )
                .enabled,
            isFalse,
          );
          expect(pilotFrames(transport), isEmpty);
          await scrollTo(tester, enable);
          await tester.tap(enable);
          await tester.pump();
          expect(find.textContaining('COM_RC_IN_MODE'), findsOneWidget);
          await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
          await tester.pump(const Duration(milliseconds: 300));
          expect(pilotFrames(transport), isEmpty);
          expect(
            transport
                .opsOfType('call_service')
                .map((frame) => frame['service']),
            everyElement(startsWith('/rosapi/')),
          );
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'mouse sticks send MAVROS pilot input and keep neutral alive until explicitly disabled',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await openPilot(tester, transport);
          await enablePilot(tester);
          expect(lastInput(transport)['z'], 500);
          status(transport, armed: true);
          await tester.pump();
          final stick = find.byKey(const Key('right-flight-stick'));
          await tester.ensureVisible(stick);
          await tester.pump();
          final mouse = await tester.startGesture(
            tester.getCenter(stick),
            kind: PointerDeviceKind.mouse,
          );
          await mouse.moveBy(const Offset(20, -30));
          await tester.pump();
          expect(lastInput(transport)['x'], greaterThan(0));
          expect(lastInput(transport)['y'], greaterThan(0));
          expect(lastInput(transport)['z'], 500);
          await mouse.up();
          await tester.pump();
          expect(lastInput(transport)['x'], 0);
          expect(lastInput(transport)['y'], 0);
          expect(lastInput(transport)['z'], 500);
          final count = pilotFrames(transport).length;
          await tester.pump(const Duration(milliseconds: 200));
          expect(pilotFrames(transport).length, greaterThan(count));
          final disable = find.widgetWithText(
            FilledButton,
            'Disable joystick control',
          );
          await tester.ensureVisible(disable);
          await tester.pump();
          await tester.tap(disable);
          await tester.pump();
          final stopped = pilotFrames(transport).length;
          await tester.pump(const Duration(milliseconds: 200));
          expect(pilotFrames(transport), hasLength(stopped));
          expect(
            transport
                .opsOfType('publish')
                .any((frame) => frame['topic'] == '/UasDraw/joy'),
            isFalse,
          );
          expect(
            transport
                .opsOfType('call_service')
                .map((frame) => frame['service']),
            everyElement(startsWith('/rosapi/')),
          );
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'Offboard status immediately stops pilot input and returning to Position does not re-enable it',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await openPilot(tester, transport);
          await enablePilot(tester);
          final before = pilotFrames(transport).length;
          status(transport, mode: 'OFFBOARD');
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(
            pilotFrames(transport),
            hasLength(before),
            reason: 'no pilot frames in Offboard, not even neutral',
          );
          status(transport);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(pilotFrames(transport), hasLength(before));
          expect(find.text('Enable joystick control'), findsOneWidget);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'stale state or backgrounding disables pilot control without automatic restart',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await openPilot(tester, transport);
          await enablePilot(tester);
          await tester.pump(const Duration(seconds: 4));
          expect(find.text('Enable joystick control'), findsOneWidget);
          final stopped = pilotFrames(transport).length;
          await tester.pump(const Duration(milliseconds: 100));
          expect(pilotFrames(transport), hasLength(stopped));
          status(transport);
          await tester.pump();
          await enablePilot(tester);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          expect(lastInput(transport)['z'], 500);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          final backgrounded = pilotFrames(transport).length;
          await tester.pump(const Duration(milliseconds: 100));
          expect(pilotFrames(transport), hasLength(backgrounded));
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'absent MAVROS manual-control input explains what to start rather than referencing UasDraw Joy',
    (tester) async {
      final transport = FakeTransport()
        ..onServiceCall = (service, args) => service == '/rosapi/topics'
            ? {
                'topics': ['/mavros/state'],
                'types': ['mavros_msgs/msg/State'],
              }
            : workspaceResponse(service, args);
      await withApp(
        tester,
        (h) async {
          await openPilot(tester, transport);
          expect(
            find.textContaining('MAVROS joystick input is unavailable'),
            findsOneWidget,
          );
          expect(find.textContaining('no joystick receiver'), findsNothing);
          expect(pilotFrames(transport), isEmpty);
        },
        bindings: Bindings.mavros(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );
}
