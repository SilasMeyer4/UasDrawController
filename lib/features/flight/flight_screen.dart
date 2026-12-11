import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/models/bindings.dart';
import '../../core/models/pilot_input.dart';
import '../../core/rosbridge/ros_client.dart';
import '../../core/services/connection_manager.dart';
import '../../core/widgets/copyable_text.dart';
import 'virtual_joystick.dart';

/// Position-mode pilot input through MAVROS, or a legacy Joy binding for a
/// separately installed wrapper. Flight commands remain separate service calls.
class FlightScreen extends StatefulWidget {
  const FlightScreen({super.key});

  /// Pilot publishing rate while enabled (including centred input). Legacy
  /// Joy bindings use the same rate only while a stick is held.
  static const Duration joyPeriod = Duration(milliseconds: 50);
  static const Duration stateMaxAge = Duration(seconds: 3);

  @override
  State<FlightScreen> createState() => _FlightScreenState();
}

class _FlightScreenState extends State<FlightScreen>
    with WidgetsBindingObserver {
  double _x = 0;
  double _y = 0;
  double _z = 0;
  double _yaw = 0;
  bool _engaged = false;
  bool _leftActive = false;
  bool _rightActive = false;
  int _stickReset = 0;
  RosClient? _joyClient;
  Binding? _joyBinding;
  Timer? _timer;
  String? _lastError;
  String? _lastStatus;
  int _published = 0;
  StreamSubscription<Map<String, dynamic>>? _stateSub;
  RosClient? _stateClient;
  String? _stateTopic;
  String? _mode;
  bool? _fcuConnected;
  bool? _armed;
  Timer? _stateExpiry;
  bool _stateStale = true;
  bool _confirmingPilot = false;
  bool _verifyingPilot = false;
  bool _preparingPilot = false;
  bool _foreground = true;
  int _controlEpoch = 0;
  Future<void>? _neutralSent;

  /// Flight-controller modes offered as one-tap buttons.
  static const List<(String, LogicalAction)> _boardModes =
      <(String, LogicalAction)>[
        ('Manual', LogicalAction.manual),
        ('Stabilized', LogicalAction.stabilized),
        ('Altitude', LogicalAction.altitude),
        ('Position', LogicalAction.position),
        ('Acro', LogicalAction.acro),
        ('Offboard', LogicalAction.offboard),
        ('Hold', LogicalAction.hold),
        ('Mission', LogicalAction.mission),
      ];

  /// Cached because `dispose` runs after the element is deactivated, and
  /// `context.read` is not allowed to walk the tree from there.
  ConnectionManager? _cm;

  /// Set while `dispose` runs, where `mounted` is still true.
  bool _disposing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Routes remain mounted during their exit animation. Stop input as soon as
    // another tab/page becomes current, not only when disposal finally runs.
    if (ModalRoute.isCurrentOf(context) == false &&
        (_engaged || _verifyingPilot)) {
      _stop();
    }
    final next = context.read<ConnectionManager>();
    if (identical(next, _cm)) return;
    _cm?.removeListener(_onConnectionChanged);
    _cm = next..addListener(_onConnectionChanged);
    _syncStateSubscription();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stateExpiry?.cancel();
    _cm?.removeListener(_onConnectionChanged);
    // `mounted` is still true inside dispose, so guard the setState calls
    // explicitly: Flutter forbids rebuilding an element being unmounted.
    _disposing = true;
    _stop();
    _stopStateSubscription();
    _cm = null;
    super.dispose();
  }

  void _onConnectionChanged() {
    _syncStateSubscription();
    if (_cm?.isConnected != true ||
        (_engaged &&
            (!identical(_joyClient, _cm?.client) ||
                _cm?.isAvailable(LogicalAction.joy) != true))) {
      _stop();
    } else if (_engaged && _isPilot(_joyBinding) && _activePilotBlock != null) {
      _stop(
        sendNeutral: false,
        reason: 'Joystick control disabled: $_activePilotBlock',
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _stop();
  }

  void _syncStateSubscription() {
    final cm = _cm;
    final client = cm?.client;
    final binding = cm?.profile?.bindings.get(LogicalAction.state);
    if (cm?.isConnected != true || client == null || binding == null) {
      _stopStateSubscription();
      return;
    }
    if (identical(client, _stateClient) && binding.name == _stateTopic) return;
    _stopStateSubscription();
    _stateClient = client;
    _stateTopic = binding.name;
    _stateSub = client.messages.listen((frame) {
      if (frame['op'] != 'publish' || frame['topic'] != _stateTopic) return;
      final msg = frame['msg'];
      if (msg is! Map<String, dynamic> || !mounted || _disposing) return;
      final previouslyArmed = _armed;
      final previousMode = _mode;
      setState(() {
        _mode = msg['mode'] as String?;
        _fcuConnected = msg['connected'] as bool?;
        _armed = msg['armed'] as bool?;
        _stateStale = false;
      });
      _stateExpiry?.cancel();
      _stateExpiry = Timer(FlightScreen.stateMaxAge, () {
        if (!mounted || _disposing) return;
        setState(() => _stateStale = true);
        if ((_engaged && _isPilot(_joyBinding)) || _verifyingPilot) {
          _stop(
            sendNeutral: false,
            reason: 'Joystick control disabled: PX4 status is stale.',
          );
        }
      });
      if (_verifyingPilot &&
          (previousMode != _mode ||
              previouslyArmed != _armed ||
              _fcuConnected != true)) {
        _stop(
          sendNeutral: false,
          reason: 'Vehicle status changed during enable. Confirm joystick control again.',
        );
      } else if (_engaged &&
          _isPilot(_joyBinding) &&
          _activePilotBlock != null) {
        _stop(
          sendNeutral: false,
          reason: 'Joystick control disabled: $_activePilotBlock',
        );
      } else if (_engaged &&
          _isPilot(_joyBinding) &&
          !_preparingPilot &&
          previouslyArmed == true &&
          _armed != true) {
        _stop(reason: 'Joystick control disabled after PX4 reported disarmed.');
      }
    });
    unawaited(
      client.subscribe(
        binding.name,
        binding.type,
        throttleRate: 200,
        queueLength: 1,
      ),
    );
  }

  void _stopStateSubscription() {
    unawaited(_stateSub?.cancel());
    final client = _stateClient;
    final topic = _stateTopic;
    if (client != null && topic != null) {
      unawaited(client.unsubscribe(topic));
    }
    _stateSub = null;
    _stateClient = null;
    _stateTopic = null;
    _mode = null;
    _fcuConnected = null;
    _armed = null;
    _stateExpiry?.cancel();
    _stateExpiry = null;
    _stateStale = true;
  }

  static bool _isPilot(Binding? binding) =>
      binding?.type == PilotInput.messageType;

  bool get _freshState => !_stateStale;

  String? get _pilotLinkBlockReason {
    final cm = _cm;
    final binding = cm?.profile?.bindings.get(LogicalAction.joy);
    if (cm?.isConnected != true) return 'Connect to ROS first.';
    if (!_foreground) {
      return 'Return the app to the foreground to enable pilot input.';
    }
    if (!_isPilot(binding) || binding?.kind != BindingKind.topic) {
      return 'Select the mavros binding preset for Position-mode joystick control.';
    }
    // Do not assume availability when graph discovery failed or returned no
    // data: this is a flight input, not an optional monitoring subscription.
    if (cm!.graph.topicType(binding!.name) != PilotInput.messageType) {
      return 'MAVROS joystick input is unavailable. Start MAVROS with its '
          'manual_control plugin and refresh Diagnostics.';
    }
    if (!_freshState) return 'Waiting for fresh PX4 status.';
    if (_fcuConnected != true) return 'MAVROS has no connection to PX4.';
    if (_armed == null) return 'Waiting for PX4 arming status.';
    return null;
  }

  String? get _pilotBlockReason {
    final linkBlock = _pilotLinkBlockReason;
    if (linkBlock != null) return linkBlock;
    if (_mode != 'POSCTL') {
      return 'Select Position and wait for PX4 to report POSCTL '
          '(current: ${_mode ?? 'unknown'}).';
    }
    return null;
  }

  String? get _preparationBlockReason {
    final linkBlock = _pilotLinkBlockReason;
    if (linkBlock != null) return linkBlock;
    if (_armed != false) {
      return 'Minimum-throttle preparation is allowed only while PX4 reports disarmed.';
    }
    if (_mode == 'POSCTL') {
      return 'Position is confirmed. Enable joystick control explicitly to fly.';
    }
    return null;
  }

  String? get _activePilotBlock =>
      _preparingPilot ? _preparationBlockReason : _pilotBlockReason;

  Future<void> _enablePilot({bool preparation = false}) async {
    String? blocked() =>
        preparation ? _preparationBlockReason : _pilotBlockReason;
    if (_confirmingPilot || _engaged || blocked() != null) return;
    _confirmingPilot = true;
    final requestEpoch = _controlEpoch;
    final client = _cm?.client;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          preparation
              ? 'Prepare joystick link while disarmed?'
              : 'Enable Position-mode joystick control?',
        ),
        content: SingleChildScrollView(
          child: Text(
            '${preparation ? 'Preparation sends zero directional/yaw input and MINIMUM throttle '
                      'while PX4 reports disarmed. The sticks stay disabled. Do not arm from another controller '
                      'during preparation. Then request Position mode and enable joystick control separately.\n\n' : 'The app will send MAVLink pilot input continuously, including centred '
                      'input when you release the sticks. Moving a stick can move the aircraft.\n\n'}'
            'Before enabling, check that PX4 accepts MAVLink joystick input '
            '(COM_RC_IN_MODE), no other joystick is competing for control, and '
            'loss-of-input failsafes are configured. The app does not check or '
            'change those settings.\n\n'
            'Disabling control, leaving this page, or losing the app connection '
            'stops the input stream and may trigger a PX4 failsafe. '
            'Centring a stick is not landing or disarming.\n\n'
            'No automatic arming, takeoff, or mode changes will be requested.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              preparation
                  ? 'Prepare minimum-throttle input'
                  : 'Enable pilot input',
            ),
          ),
        ],
      ),
    );
    _confirmingPilot = false;
    if (!mounted ||
        accepted != true ||
        requestEpoch != _controlEpoch ||
        !identical(client, _cm?.client) ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    if (blocked() != null) {
      setState(() => _lastError = blocked());
      return;
    }
    setState(() {
      _confirmingPilot = true;
      _verifyingPilot = true;
    });
    try {
      final binding = _cm!.profile!.bindings.get(LogicalAction.joy)!;
      final response = await client!.callService(
        '/rosapi/subscribers',
        'rosapi_msgs/srv/Subscribers',
        {'topic': binding.name},
      );
      if (!mounted ||
          requestEpoch != _controlEpoch ||
          !identical(client, _cm?.client) ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final values = response['values'];
      final subscribers = values is Map ? values['subscribers'] : null;
      if (subscribers is! List ||
          !subscribers.any((value) => value is String && value.isNotEmpty)) {
        setState(
          () => _lastError =
              'No ROS receiver is listening for MAVROS pilot input. '
              'Start MAVROS with the manual_control plugin and refresh Diagnostics.',
        );
        return;
      }
      if (blocked() != null) {
        setState(() => _lastError = blocked());
        return;
      }
      _x = _y = _z = _yaw = 0;
      _start(preparation: preparation);
    } on Object catch (err) {
      if (mounted) {
        setState(
          () => _lastError = 'Could not verify the joystick receiver: $err',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _confirmingPilot = false;
          _verifyingPilot = false;
        });
      }
    }
  }

  /// Starts publishing input at a fixed rate. rosbridge needs the topic to be
  /// advertised first; [RosClient.publish] does that on the first message.
  void _start({bool preparation = false}) {
    if (!mounted || _disposing || !_foreground) return;
    if (!_engaged) {
      _joyClient = _cm?.client;
      _joyBinding = _cm?.profile?.bindings.get(LogicalAction.joy);
      if (_joyClient?.isConnected != true ||
          _joyBinding?.kind != BindingKind.topic) {
        return;
      }
      if (_isPilot(_joyBinding) &&
          (preparation ? _preparationBlockReason : _pilotBlockReason) != null) {
        return;
      }
      _preparingPilot = preparation;
      _controlEpoch++;
    }
    _timer ??= Timer.periodic(
      FlightScreen.joyPeriod,
      (_) => unawaited(_publishJoy()),
    );
    if (!_engaged) {
      setState(() {
        _engaged = true;
        _lastError = null;
      });
    }
    unawaited(_publishJoy());
  }

  /// Ends the session and attempts a final neutral sample. MAVROS pilot input
  /// uses z=500 in Position, or minimum throttle z=0 for disarmed preparation;
  /// neither sending this sample nor stopping the stream is a flight failsafe.
  ///
  /// Deliberately usable from [dispose]: it only touches [_cm] and state, and
  /// never reads the element tree.
  void _stop({bool sendNeutral = true, String? reason}) {
    final wasEngaged = _engaged;
    final client = _joyClient;
    final binding = _joyBinding;
    final preparation = _preparingPilot;
    final epoch = ++_controlEpoch;
    _timer?.cancel();
    _timer = null;
    _x = _y = _z = _yaw = 0;
    _leftActive = _rightActive = false;
    _stickReset++;
    if (mounted && !_disposing) {
      setState(() {
        _engaged = false;
        if (reason != null) _lastStatus = reason;
      });
    }
    _engaged = false;
    _preparingPilot = false;
    _verifyingPilot = false;
    _joyClient = null;
    _joyBinding = null;
    _neutralSent = null;
    if (wasEngaged && sendNeutral && client != null && binding != null) {
      _neutralSent = _sendNeutral(
        client,
        binding,
        epoch,
        preparation: preparation,
      );
      unawaited(_neutralSent);
    }
  }

  Future<void> _sendNeutral(
    RosClient client,
    Binding binding,
    int epoch, {
    bool preparation = false,
  }) async {
    try {
      if (!client.isConnected) return;
      await client.advertise(binding.name, binding.type);
      if (epoch != _controlEpoch ||
          !client.isConnected ||
          !identical(client, _cm?.client)) {
        return;
      }
      if (_isPilot(binding) &&
          _pilotBlockReason != null &&
          !(preparation && _preparationBlockReason == null)) {
        return;
      }
      await client.publish(
        binding.name,
        _isPilot(binding)
            ? PilotInput(up: preparation ? -1 : 0).toMessage()
            : {
                'axes': [0.0, 0.0, 0.0, 0.0],
                'buttons': <int>[],
              },
      );
    } on Object {
      // The final neutral sample is best effort, not a network-loss failsafe.
    }
  }

  Future<void> _publishJoy() async {
    final client = _joyClient;
    final binding = _joyBinding;
    final epoch = _controlEpoch;
    if (client == null || binding == null || !client.isConnected) return;
    try {
      // Read the latest axes only AFTER advertise. A queued startup publish
      // must never replay old nonzero input after stopping or changing modes.
      await client.advertise(binding.name, binding.type);
      if (epoch != _controlEpoch || !_engaged || !client.isConnected) return;
      if (_isPilot(binding) && _activePilotBlock != null) {
        _stop(
          sendNeutral: false,
          reason: 'Joystick control disabled: $_activePilotBlock',
        );
        return;
      }
      await client.publish(
        binding.name,
        _isPilot(binding)
            ? (_preparingPilot
                      ? const PilotInput(up: -1)
                      : _armed != true
                      ? const PilotInput()
                      : PilotInput(
                          forward: _x,
                          right: _y,
                          up: _z,
                          yawRight: _yaw,
                        ))
                  .toMessage()
            : {
                'axes': <double>[_x, -_y, _z, _yaw],
                'buttons': <int>[],
              },
      );
      _published++;
      // Rebuild the sample counter once a second, not on every 20 Hz sample.
      if (mounted && !_disposing && _published % 20 == 0) setState(() {});
    } on Object catch (err) {
      if (epoch == _controlEpoch && mounted && !_disposing) {
        _stop(sendNeutral: false);
        setState(() => _lastError = 'Joystick send failed: $err');
      }
    }
  }

  void _setStick(bool left, Offset value, bool active) {
    if (!mounted || _disposing) return;
    final pilot = _isPilot(_cm?.profile?.bindings.get(LogicalAction.joy));
    if (pilot &&
        (!_engaged ||
            _preparingPilot ||
            _armed != true ||
            _pilotBlockReason != null)) {
      return;
    }
    setState(() {
      if (left) {
        _leftActive = active;
        _z = value.dy;
        _yaw = value.dx;
      } else {
        _rightActive = active;
        _x = value.dy;
        _y = value.dx;
      }
      _lastError = null;
    });
    if (pilot) {
      // Keep centred pilot input alive while explicitly enabled. Stopping the
      // stream every time the mouse is released would trigger RC-loss logic.
      unawaited(_publishJoy());
    } else if (_leftActive || _rightActive) {
      _start();
    } else {
      _stop();
    }
  }

  Future<void> _invoke(
    String label,
    LogicalAction action, {
    Map<String, dynamic> extra = const <String, dynamic>{},
  }) async {
    final cm = context.read<ConnectionManager>();
    final client = cm.client;
    final binding = cm.profile?.bindings.get(action);
    if (client == null || binding == null) return;
    if (_preparingPilot && action == LogicalAction.arm) {
      setState(
        () => _lastError =
            'Joystick preparation is disarmed-only. '
            'Select Position and enable joystick control before requesting arming.',
      );
      return;
    }
    if (!binding.isService) {
      setState(() {
        _lastStatus = null;
        _lastError = '${binding.name} is a topic, not a service';
      });
      return;
    }
    setState(() {
      _lastStatus = null;
      _lastError = null;
    });
    try {
      if ((_engaged || _verifyingPilot) && action != LogicalAction.arm) {
        _stop(
          reason:
              'Joystick control disabled before $label. Enable it again after returning to Position.',
        );
        await _neutralSent;
        if (!mounted || !identical(client, cm.client)) return;
      }
      final response = await client.callService(
        binding.name,
        binding.type,
        binding.argsWith(extra),
      );
      if (!mounted) return;
      final values = response['values'];
      final result = values is Map<String, dynamic>
          ? values['operation_result']
          : null;
      final ok = result is Map<String, dynamic>
          ? result['was_successful'] == true
          : values is Map<String, dynamic> &&
                (values['success'] == true || values['mode_sent'] == true);
      final message = result is Map<String, dynamic>
          ? result['message']
          : (values is Map<String, dynamic> ? values['message'] : null);
      if (!ok) {
        setState(
          () => _lastError = message is String && message.isNotEmpty
              ? message
              : '${binding.name} reported failure'
                    '${values is Map<String, dynamic> && values['result'] is num ? ' (MAVLink result ${values['result']})' : ''}',
        );
      } else {
        setState(
          () => _lastStatus =
              '$label: '
              '${message is String && message.isNotEmpty ? message : 'ok'}',
        );
      }
    } on RosServiceCallException catch (err) {
      if (mounted) setState(() => _lastError = err.reason);
    } on Object catch (err) {
      if (mounted) setState(() => _lastError = err.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final cm = context.watch<ConnectionManager>();
    if (!cm.isConnected) {
      return Scaffold(
        appBar: AppBar(title: const Text('Flight')),
        body: const Center(child: Text('Flight - not connected')),
      );
    }

    final joy = cm.profile?.bindings.get(LogicalAction.joy);
    final rate = (1000 / FlightScreen.joyPeriod.inMilliseconds).round();

    return Scaffold(
      appBar: AppBar(title: const Text('Flight')),
      body: ListView(
        physics: _leftActive || _rightActive
            ? const NeverScrollableScrollPhysics()
            : null,
        padding: const EdgeInsets.all(16),
        children: [
          _joystickCard(cm, joy, rate),
          const SizedBox(height: 16),
          const Text(
            'Board mode',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text('PX4 mode: ${_mode ?? 'waiting for /mavros/state'}'),
          Text(
            'FCU link: ${_fcuConnected == null
                ? 'unknown'
                : _fcuConnected!
                ? 'connected'
                : 'disconnected'}; '
            '${_armed == null
                ? 'arming state unknown'
                : _armed!
                ? 'armed'
                : 'disarmed'}',
          ),
          if (!cm.isAvailable(LogicalAction.offboard) &&
              cm.profile?.bindings.get(LogicalAction.offboard)?.name ==
                  '/UasDraw/offboard')
            const Text(
              'No /UasDraw flight wrapper found. For uas_draw_launch, edit '
              'this connection profile and select the mavros binding preset.',
              style: TextStyle(color: Colors.orange),
            ),
          Text(
            'Switch the flight controller mode. Offboard hands control to the '
            'companion computer. The ROS interpolator must keep streaming '
            'setpoints; the joystick stream is not an Offboard heartbeat. '
            'A service acknowledgement is not confirmation: check PX4 mode above. '
            'Use Position or Hold to leave Offboard.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in _boardModes)
                _commandButton(
                  mode.$1,
                  mode.$2,
                  enabled: cm.isAvailable(mode.$2),
                  prominent: mode.$2 == LogicalAction.offboard,
                ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Vehicle commands',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _commandButton(
                'Arm',
                LogicalAction.arm,
                enabled: cm.isAvailable(LogicalAction.arm),
              ),
              _commandButton(
                'Land',
                LogicalAction.land,
                enabled: cm.isAvailable(LogicalAction.land),
              ),
              _commandButton(
                'RTL',
                LogicalAction.rtl,
                enabled: cm.isAvailable(LogicalAction.rtl),
              ),
            ],
          ),
          if (_lastStatus != null) ...[
            const SizedBox(height: 12),
            CopyableText(
              _lastStatus!,
              style: const TextStyle(color: Colors.green),
              copyTooltip: 'Copy flight result',
            ),
          ],
          if (_lastError != null) ...[
            const SizedBox(height: 12),
            CopyableText(
              _lastError!,
              style: const TextStyle(color: Colors.red),
              copyTooltip: 'Copy flight error',
            ),
          ],
        ],
      ),
    );
  }

  Widget _joystickCard(ConnectionManager cm, Binding? joy, int rate) {
    final pilot = _isPilot(joy);
    final blocked = pilot ? _pilotBlockReason : null;
    final enabled = pilot
        ? _engaged && !_preparingPilot && _armed == true && blocked == null
        : joy?.kind == BindingKind.topic && cm.isAvailable(LogicalAction.joy);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Virtual joysticks',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Mouse: left-click and hold, then drag either stick. '
              'Release to centre. Touch: hold and drag; use two fingers for both sticks.',
            ),
            const SizedBox(height: 8),
            if (pilot) ...[
              const Text(
                'Position-mode pilot control through MAVROS. Select Position, '
                'wait for PX4 to report POSCTL, then enable joystick control. '
                'No automatic arming, takeoff, or mode changes.',
              ),
              const SizedBox(height: 8),
              Text(
                'Reported mode: ${_mode ?? 'waiting for PX4'} · '
                '${_freshState ? 'status current' : 'status missing or stale'}',
              ),
              if (blocked != null)
                Text(
                  blocked,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_verifyingPilot)
                const Text('Checking for a MAVROS joystick receiver…'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Tooltip(
                    message: _commandHelp(LogicalAction.position),
                    child: OutlinedButton(
                      onPressed:
                          _mode == 'POSCTL' ||
                              !cm.isAvailable(LogicalAction.position)
                          ? null
                          : () => _invoke('Position', LogicalAction.position),
                      child: const Text('Request Position mode'),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _engaged
                        ? () => _stop(
                            reason: 'Joystick control disabled. PX4 input-loss failsafes may apply.',
                          )
                        : blocked == null && !_confirmingPilot
                        ? _enablePilot
                        : null,
                    icon: Icon(_engaged ? Icons.stop : Icons.sports_esports),
                    label: Text(
                      _preparingPilot
                          ? 'Stop joystick preparation'
                          : _engaged
                          ? 'Disable joystick control'
                          : 'Enable joystick control',
                    ),
                  ),
                  if (_mode != 'POSCTL' && !_engaged)
                    OutlinedButton(
                      onPressed:
                          _preparationBlockReason == null && !_confirmingPilot
                          ? () => _enablePilot(preparation: true)
                          : null,
                      child: const Text('Prepare joystick link (disarmed)'),
                    ),
                ],
              ),
              if (_mode != 'POSCTL') ...[
                const SizedBox(height: 8),
                Text(
                  _preparingPilot
                      ? 'Preparing only: zero directional/yaw input and minimum throttle. '
                            'Request Position, then enable joystick control separately.'
                      : 'If PX4 needs pilot input before accepting Position, prepare the joystick '
                            'link while disarmed first. This never arms or changes modes.',
                ),
              ],
              const SizedBox(height: 8),
              if (_engaged && !_preparingPilot && _armed != true)
                const Text(
                  'Joystick link enabled with centred input. Movement controls '
                  'unlock only after PX4 reports armed. Arming is a separate, deliberate command.',
                ),
              const Text(
                'While enabled, centred input keeps being sent after you release '
                'the sticks. Disable, leaving Flight, backgrounding, stale status '
                'or connection loss stops input and may trigger PX4 failsafes. '
                'PX4 must accept MAVLink pilot input; its settings are not changed by the app.',
              ),
            ] else
              Text(
                'This profile uses a separate ROS joystick receiver. For the standard '
                'workspace, select the mavros binding preset for Position-mode flying. '
                'The standard workspace has no joystick receiver for this legacy link.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (!pilot && !enabled)
              const Text('Joystick topic unavailable. Controls are disabled.'),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final size = ((constraints.maxWidth - 16) / 2).clamp(
                  80.0,
                  200.0,
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          const Text(
                            'Left stick',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const Text(
                            'Up/down + yaw',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          VirtualJoystick(
                            key: const Key('left-flight-stick'),
                            size: size,
                            label: 'Left flight stick',
                            tooltip:
                                'Left-click and drag (or touch and drag). '
                                'Move up/down for vertical input; left/right for yaw. '
                                'Release to centre this stick. '
                                'MAVROS pilot input is allowed only in Position mode.',
                            upLabel: 'Up',
                            downLabel: 'Down',
                            leftLabel: 'Yaw L',
                            rightLabel: 'Yaw R',
                            enabled: enabled,
                            resetToken: _stickReset,
                            onChanged: (value, active) =>
                                _setStick(true, value, active),
                          ),
                          Text(
                            'Up ${_z.toStringAsFixed(2)} · Yaw ${_yaw.toStringAsFixed(2)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        children: [
                          const Text(
                            'Right stick',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const Text(
                            'Forward/back + sideways',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          VirtualJoystick(
                            key: const Key('right-flight-stick'),
                            size: size,
                            label: 'Right flight stick',
                            tooltip:
                                'Left-click and drag (or touch and drag). '
                                'Move up/down for forward/back input; left/right for sideways input. '
                                'Release to centre this stick. '
                                'In MAVROS Position control, directions are relative to the vehicle heading.',
                            upLabel: 'Forward',
                            downLabel: 'Back',
                            leftLabel: 'Left',
                            rightLabel: 'Right',
                            enabled: enabled,
                            resetToken: _stickReset,
                            onChanged: (value, active) =>
                                _setStick(false, value, active),
                          ),
                          Text(
                            'Forward ${_x.toStringAsFixed(2)} · Right ${_y.toStringAsFixed(2)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Text(
              '${joy?.name ?? 'No joystick binding'} · $rate Hz ${pilot ? 'while enabled' : 'while held'}\n'
              '${pilot ? (_preparingPilot
                        ? 'Disarmed link preparation — minimum throttle'
                        : _engaged
                        ? 'Joystick control enabled'
                        : 'Joystick control disabled') : (_engaged ? 'Sending joystick input' : 'Idle — sticks centred')} '
              '· $_published samples sent\n'
              'Inputs are normalized (−1 to +1), not speeds in m/s.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Tooltip(
              message:
                  'Centre both sticks. '
                  '${pilot ? 'Centred pilot input keeps being sent until you disable control.' : 'Joystick publishing stops.'} '
                  'This does not brake, land, change flight mode, or cancel drawing.',
              child: OutlinedButton.icon(
                onPressed: _engaged && !_preparingPilot
                    ? (pilot ? _centrePilotSticks : _stop)
                    : null,
                icon: const Icon(Icons.center_focus_strong),
                label: const Text('Centre both sticks'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _centrePilotSticks() {
    setState(() {
      _x = _y = _z = _yaw = 0;
      _leftActive = _rightActive = false;
      _stickReset++;
    });
    unawaited(_publishJoy());
  }

  static String _commandHelp(LogicalAction action) => switch (action) {
    LogicalAction.manual =>
      'Request Manual mode. Requires a separate pilot control link; '
          'the app joysticks are not automatically connected to PX4.',
    LogicalAction.stabilized => 'Request Stabilized mode: attitude stabilization with pilot throttle input.',
    LogicalAction.altitude => 'Request Altitude mode: altitude assistance with pilot horizontal control.',
    LogicalAction.position =>
      'Request Position mode to leave Offboard. Requires valid position estimates '
          'and a pilot input source. Then explicitly enable the joysticks. Does not cancel drawing.',
    LogicalAction.acro => 'Request Acro mode: pilot rate control, without self-leveling. Advanced use only.',
    LogicalAction.offboard =>
      'Request Offboard mode: the ROS companion supplies flight setpoints. '
          'Does not arm, take off, or start G-code interpretation.',
    LogicalAction.hold =>
      'Request Hold/Loiter mode to leave Offboard and ask PX4 to hold position. '
          'Requires valid estimates; does not cancel drawing.',
    LogicalAction.mission =>
      'Request Mission mode to execute a mission already uploaded to PX4. '
          'This is not the G-code drawing job.',
    LogicalAction.arm => 'Request arming. Motors may start. Does not request takeoff. Sends immediately.',
    LogicalAction.land =>
      'Request landing through the bound ROS service. Sends immediately.',
    LogicalAction.rtl =>
      'Request return-to-launch through PX4. Requires a valid home position '
          'and a suitable flight environment. Sends immediately.',
    _ => 'Send this command through the active ROS binding.',
  };

  Widget _commandButton(
    String label,
    LogicalAction action, {
    required bool enabled,
    bool prominent = false,
    Map<String, dynamic> extra = const <String, dynamic>{},
  }) {
    final cm = context.read<ConnectionManager>();
    final binding = cm.profile?.bindings.get(action);
    final missing = binding == null || !binding.isService;
    final onPressed = enabled && !missing
        ? () => _invoke(label, action, extra: extra)
        : null;
    // Offboard is the mode that hands control to the companion computer, so it
    // gets the filled style instead of blending in with the other modes.
    return Tooltip(
      message:
          '${_commandHelp(action)}'
          '${!enabled || missing ? '\nUnavailable: ROS service not found or not configured.' : ''}',
      child: prominent
          ? FilledButton(onPressed: onPressed, child: Text(label))
          : ElevatedButton(onPressed: onPressed, child: Text(label)),
    );
  }
}
