import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uasdraw/core/models/bindings.dart';
import 'package:uasdraw/core/services/connection_manager.dart';
import 'package:uasdraw/features/flight/virtual_joystick.dart';

import 'helpers/fake_transport.dart';
import 'widget_test.dart' show withApp;
import 'workspace_workflow_test.dart' show workspaceResponse;

void main() {
  Widget stick({
    required void Function(Offset, bool) onChanged,
    int resetToken = 0,
    bool enabled = true,
  }) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: VirtualJoystick(
          size: 200,
          label: 'Test stick',
          tooltip: 'Hold and drag; release to centre',
          upLabel: 'Up',
          downLabel: 'Down',
          leftLabel: 'Left',
          rightLabel: 'Right',
          enabled: enabled,
          resetToken: resetToken,
          onChanged: onChanged,
        ),
      ),
    ),
  );

  testWidgets(
    'stick clamps diagonal input and springs to zero on cancellation',
    (tester) async {
      final inputs = <(Offset, bool)>[];
      await tester.pumpWidget(
        stick(onChanged: (value, active) => inputs.add((value, active))),
      );
      final centre = tester.getCenter(find.byType(VirtualJoystick));
      final gesture = await tester.startGesture(centre);
      await gesture.moveTo(centre + const Offset(150, -150));
      await tester.pump();
      expect(inputs.last.$1.distance, closeTo(1, 0.001));
      expect(inputs.last.$1.dx, greaterThan(0));
      expect(inputs.last.$1.dy, greaterThan(0));
      await gesture.cancel();
      await tester.pump();
      expect(inputs.last, (Offset.zero, false));
    },
  );

  testWidgets('disposing a held stick resets its input', (tester) async {
    final inputs = <(Offset, bool)>[];
    await tester.pumpWidget(
      stick(onChanged: (value, active) => inputs.add((value, active))),
    );
    final pointer = await tester.startGesture(
      tester.getCenter(find.byType(VirtualJoystick)) - const Offset(0, 30),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(inputs.last, (Offset.zero, false));
    await pointer.up();
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled sticks and secondary mouse clicks send no input', (
    tester,
  ) async {
    final inputs = <(Offset, bool)>[];
    void record(Offset value, bool active) => inputs.add((value, active));
    await tester.pumpWidget(stick(enabled: false, onChanged: record));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is MouseRegion &&
            widget.cursor == SystemMouseCursors.forbidden,
      ),
      findsOneWidget,
    );
    await tester.tap(find.byType(VirtualJoystick));
    expect(inputs, isEmpty);
    await tester.pumpWidget(stick(onChanged: record));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(VirtualJoystick)),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.up();
    expect(inputs, isEmpty);
  });

  testWidgets('a reset ignores the previous pointer until a fresh press', (
    tester,
  ) async {
    final inputs = <(Offset, bool)>[];
    void record(Offset value, bool active) => inputs.add((value, active));
    await tester.pumpWidget(stick(onChanged: record));
    final centre = tester.getCenter(find.byType(VirtualJoystick));
    final gesture = await tester.startGesture(centre - const Offset(0, 30));
    await tester.pumpWidget(stick(resetToken: 1, onChanged: record));
    final count = inputs.length;
    await gesture.moveTo(centre - const Offset(0, 50));
    await gesture.up();
    expect(inputs, hasLength(count));
    final fresh = await tester.startGesture(centre);
    expect(inputs.last, (Offset.zero, true));
    await fresh.up();
  });

  testWidgets(
    'left mouse drag controls the stick and releases outside its pad',
    (tester) async {
      final inputs = <(Offset, bool)>[];
      await tester.pumpWidget(
        stick(onChanged: (value, active) => inputs.add((value, active))),
      );
      final centre = tester.getCenter(find.byType(VirtualJoystick));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: centre);
      await mouse.moveTo(centre + const Offset(20, -20));
      expect(inputs, isEmpty, reason: 'hovering must not send input');
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is MouseRegion && widget.cursor == SystemMouseCursors.grab,
        ),
        findsOneWidget,
      );
      await mouse.down(centre);
      await mouse.moveTo(centre + const Offset(30, -40));
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is MouseRegion &&
              widget.cursor == SystemMouseCursors.grabbing,
        ),
        findsOneWidget,
      );
      expect(inputs.last.$1.dx, greaterThan(0));
      expect(inputs.last.$1.dy, greaterThan(0));
      expect(inputs.last.$2, isTrue);
      await mouse.moveTo(centre + const Offset(180, -180));
      await mouse.up();
      await tester.pump();
      expect(inputs.last, (Offset.zero, false));
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is MouseRegion && widget.cursor == SystemMouseCursors.grab,
        ),
        findsOneWidget,
      );
      await mouse.removePointer();
    },
  );

  testWidgets(
    'releasing the left mouse button centres even while the right button is held',
    (tester) async {
      final inputs = <(Offset, bool)>[];
      await tester.pumpWidget(
        stick(onChanged: (value, active) => inputs.add((value, active))),
      );
      final centre = tester.getCenter(find.byType(VirtualJoystick));
      final mouse = await tester.startGesture(
        centre + const Offset(20, -20),
        pointer: 42,
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryButton | kSecondaryButton,
      );
      await mouse.updateWithCustomEvent(
        PointerMoveEvent(
          pointer: 42,
          device: 1,
          kind: PointerDeviceKind.mouse,
          position: centre + const Offset(30, -30),
          buttons: kSecondaryButton,
        ),
      );
      await tester.pump();
      expect(inputs.last, (Offset.zero, false));
      final count = inputs.length;
      await mouse.moveTo(centre + const Offset(40, -40));
      await mouse.up();
      expect(inputs, hasLength(count));
      await mouse.removePointer();
    },
  );

  List<Map<String, dynamic>> joyFrames(FakeTransport transport) => transport
      .opsOfType('publish')
      .where((frame) => frame['topic'] == '/UasDraw/joy')
      .toList();

  List<dynamic> lastAxes(FakeTransport transport) =>
      (joyFrames(transport).last['msg'] as Map)['axes'] as List;

  testWidgets(
    'mouse dragging publishes Joy and release outside sends neutral',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(tester, (h) async {
        await tester.tap(find.text('Flight'));
        await tester.pump();
        final left = find.byKey(const Key('left-flight-stick'));
        await tester.ensureVisible(left);
        await tester.pump();
        final centre = tester.getCenter(left);
        final mouse = await tester.startGesture(
          centre,
          kind: PointerDeviceKind.mouse,
        );
        await mouse.moveTo(centre + const Offset(20, -30));
        await tester.pump(const Duration(milliseconds: 200));
        expect(lastAxes(transport)[2], greaterThan(0));
        expect(lastAxes(transport)[3], greaterThan(0));
        await mouse.moveTo(centre + const Offset(180, 0));
        await mouse.up();
        await tester.pump();
        expect(lastAxes(transport), [0.0, 0.0, 0.0, 0.0]);
        final count = joyFrames(transport).length;
        await tester.pump(const Duration(milliseconds: 200));
        expect(joyFrames(transport), hasLength(count));
        await mouse.removePointer();
      }, manager: ConnectionManager(transportFactory: () => transport));
    },
  );

  testWidgets(
    'two sticks preserve Joy axes and releasing one leaves the other active',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(
        tester,
        (h) async {
          await tester.tap(find.text('Flight'));
          await tester.pump();
          final left = find.byKey(const Key('left-flight-stick'));
          final right = find.byKey(const Key('right-flight-stick'));
          await tester.ensureVisible(left);
          await tester.pump();
          final scroll = tester
              .state<ScrollableState>(find.byType(Scrollable))
              .position;
          final before = scroll.pixels;
          final leftGesture = await tester.startGesture(
            tester.getCenter(left) + const Offset(15, -20),
            pointer: 1,
          );
          final rightGesture = await tester.startGesture(
            tester.getCenter(right) + const Offset(30, -40),
            pointer: 2,
          );
          await tester.pump(const Duration(milliseconds: 200));
          expect(joyFrames(transport).length, greaterThan(3));
          expect(lastAxes(transport)[0], greaterThan(0));
          expect(lastAxes(transport)[1], lessThan(0));
          expect(lastAxes(transport)[2], greaterThan(0));
          expect(lastAxes(transport)[3], greaterThan(0));
          await rightGesture.moveBy(const Offset(0, -20));
          await tester.pump();
          expect(
            scroll.pixels,
            before,
            reason: 'stick drags must not scroll the page',
          );

          await leftGesture.up();
          await tester.pump();
          expect(lastAxes(transport)[0], greaterThan(0));
          expect(lastAxes(transport)[1], lessThan(0));
          expect(lastAxes(transport).sublist(2), [0.0, 0.0]);
          await rightGesture.up();
          await tester.pump();
          expect(lastAxes(transport), [0.0, 0.0, 0.0, 0.0]);
          final sent = joyFrames(transport).length;
          await tester.pump(const Duration(milliseconds: 200));
          expect(joyFrames(transport), hasLength(sent));
          expect(find.text('Start streaming'), findsNothing);
          expect(find.byType(Slider), findsNothing);
        },
        // Preserve coverage for a separately installed legacy Joy wrapper.
        bindings: Bindings.uasDraw(),
        manager: ConnectionManager(transportFactory: () => transport),
      );
    },
  );

  testWidgets(
    'leaving Flight while holding a stick sends neutral and stops publishing',
    (tester) async {
      final transport = FakeTransport()..onServiceCall = workspaceResponse;
      await withApp(tester, (h) async {
        await tester.tap(find.text('Flight'));
        await tester.pump();
        final stick = find.byKey(const Key('left-flight-stick'));
        await tester.ensureVisible(stick);
        await tester.pump();
        final gesture = await tester.startGesture(
          tester.getCenter(stick) - const Offset(0, 30),
        );
        await tester.pump();
        await tester.tap(find.text('Drawing'));
        await tester.pump();
        expect(lastAxes(transport), [0.0, 0.0, 0.0, 0.0]);
        final sent = joyFrames(transport).length;
        await tester.pump(const Duration(milliseconds: 200));
        expect(joyFrames(transport), hasLength(sent));
        await gesture.up();
      }, manager: ConnectionManager(transportFactory: () => transport));
    },
  );

  testWidgets(
    'no Joy topic disables sticks and explains the missing ROS receiver',
    (tester) async {
      final transport = FakeTransport()
        ..onServiceCall = (service, args) => service == '/rosapi/topics'
            ? {
                'topics': ['/mavros/state'],
                'types': ['mavros_msgs/msg/State'],
              }
            : workspaceResponse(service, args);
      await withApp(tester, (h) async {
        await tester.tap(find.text('Flight'));
        await tester.pump();
        expect(find.textContaining('no joystick receiver'), findsOneWidget);
        for (final stick in tester.widgetList<VirtualJoystick>(
          find.byType(VirtualJoystick),
        )) {
          expect(stick.enabled, isFalse);
        }
        await tester.tap(find.text('Drawing'));
        await tester.pump();
        expect(
          joyFrames(transport),
          isEmpty,
          reason: 'viewing Flight must not advertise or publish a joystick',
        );
      }, manager: ConnectionManager(transportFactory: () => transport));
    },
  );

  testWidgets('backgrounding centres both sticks and requires a fresh press', (
    tester,
  ) async {
    final transport = FakeTransport()..onServiceCall = workspaceResponse;
    await withApp(tester, (h) async {
      await tester.tap(find.text('Flight'));
      await tester.pump();
      final stick = find.byKey(const Key('left-flight-stick'));
      await tester.ensureVisible(stick);
      await tester.pump();
      final centre = tester.getCenter(stick);
      final gesture = await tester.startGesture(centre - const Offset(0, 30));
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(lastAxes(transport), [0.0, 0.0, 0.0, 0.0]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      final sent = joyFrames(transport).length;
      await gesture.moveTo(centre - const Offset(0, 50));
      await tester.pump(const Duration(milliseconds: 100));
      expect(joyFrames(transport), hasLength(sent));
      await gesture.up();
    }, manager: ConnectionManager(transportFactory: () => transport));
  });

  testWidgets('Offboard explains its effect when hovered with a mouse', (
    tester,
  ) async {
    await withApp(tester, (h) async {
      await tester.tap(find.text('Flight'));
      await tester.pump();
      final offboard = find.widgetWithText(FilledButton, 'Offboard');
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      for (var i = 0; i < 20 && offboard.evaluate().isEmpty; i++) {
        position.jumpTo(position.pixels + 150);
        await tester.pump();
      }
      await tester.ensureVisible(offboard);
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(offboard));
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.textContaining('Does not arm, take off, or start G-code'),
        findsOneWidget,
      );
      await mouse.removePointer();
    });
  });

  testWidgets('both sticks fit a narrow phone display', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await withApp(tester, (h) async {
      await tester.tap(find.text('Flight'));
      await tester.pump();
      expect(find.byType(VirtualJoystick), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  });
}
