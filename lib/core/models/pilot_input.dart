/// Wire format used by MAVROS 2.16's manual_control/send subscriber.
///
/// Its receive topic is normalized, but its SEND callback forwards these
/// numbers directly to MAVLink: x/y/r are [-1000,1000], z is [0,1000].
/// See mavros/src/plugins/manual_control.cpp (send_cb), and PX4's
/// MavlinkReceiver::handle_message_manual_control. Do not send +/-1 here.
class PilotInput {
  const PilotInput({
    this.forward = 0,
    this.right = 0,
    this.up = 0,
    this.yawRight = 0,
  });

  static const messageType = 'mavros_msgs/msg/ManualControl';

  final double forward;
  final double right;
  final double up;
  final double yawRight;

  static double _axis(double value) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, 'axis', 'must be finite');
    }
    return value.clamp(-1.0, 1.0);
  }

  Map<String, dynamic> toMessage() => {
    'x': (_axis(forward) * 1000).roundToDouble(),
    'y': (_axis(right) * 1000).roundToDouble(),
    // A centred, spring-return stick is neutral ONLY in the supported
    // position-controlled mode. It must never be used as manual-mode throttle.
    'z': ((_axis(up) + 1) * 500).roundToDouble(),
    'r': (_axis(yawRight) * 1000).roundToDouble(),
    'buttons': 0,
    'buttons2': 0,
    'enabled_extensions': 0,
    's': 0.0, 't': 0.0,
    'aux1': 0.0, 'aux2': 0.0, 'aux3': 0.0,
    'aux4': 0.0, 'aux5': 0.0, 'aux6': 0.0,
  };
}
