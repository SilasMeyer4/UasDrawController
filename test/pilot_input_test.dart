import 'package:flutter_test/flutter_test.dart';
import 'package:uasdraw/core/models/pilot_input.dart';

void main() {
  test(
    'MAVROS send uses MAVLink ranges, not normalized receive-topic values',
    () {
      final message = const PilotInput(
        forward: 0.5,
        right: -1,
        up: 0.5,
        yawRight: -0.25,
      ).toMessage();
      expect(message['x'], 500);
      expect(message['y'], -1000);
      expect(message['z'], 750);
      expect(message['r'], -250);
      expect(message['buttons'], 0);
      expect(message['enabled_extensions'], 0);
    },
  );

  test('neutral vertical input is 500, with bounded up/down endpoints', () {
    expect(const PilotInput().toMessage()['z'], 500);
    expect(const PilotInput(up: -1).toMessage()['z'], 0);
    expect(const PilotInput(up: 1).toMessage()['z'], 1000);
    expect(
      const PilotInput(forward: 2, right: -3, up: -4).toMessage()['x'],
      1000,
    );
    expect(
      const PilotInput(forward: 2, right: -3, up: -4).toMessage()['y'],
      -1000,
    );
    expect(const PilotInput(up: -4).toMessage()['z'], 0);
  });

  test('non-finite axes are rejected', () {
    expect(
      () => const PilotInput(forward: double.nan).toMessage(),
      throwsArgumentError,
    );
    expect(
      () => const PilotInput(up: double.infinity).toMessage(),
      throwsArgumentError,
    );
  });
}
