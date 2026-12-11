import 'dart:convert';

/// Whether a [Binding] points at a ROS topic, service or action server.
enum BindingKind { topic, service, action }

/// Maps one logical UI action onto a concrete ROS name, type and (for
/// services and actions) the default request fields to send.
class Binding {
  const Binding({
    required this.name,
    required this.type,
    this.kind = BindingKind.topic,
    this.args = const <String, dynamic>{},
  });

  const Binding.topic(
    this.name,
    this.type, {
    this.args = const <String, dynamic>{},
  }) : kind = BindingKind.topic;

  const Binding.service(
    this.name,
    this.type, {
    this.args = const <String, dynamic>{},
  }) : kind = BindingKind.service;

  const Binding.action(
    this.name,
    this.type, {
    this.args = const <String, dynamic>{},
  }) : kind = BindingKind.action;

  /// Absolute ROS name, e.g. `/UasDraw/arm`.
  final String name;

  /// Fully qualified type, e.g. `std_srvs/srv/Trigger`.
  final String type;

  final BindingKind kind;

  /// Request fields sent with a service call. Callers may override these.
  final Map<String, dynamic> args;

  bool get isService => kind == BindingKind.service;

  bool get isAction => kind == BindingKind.action;

  /// Merges [extra] over the binding defaults.
  Map<String, dynamic> argsWith(Map<String, dynamic> extra) =>
      <String, dynamic>{...args, ...extra};

  Binding copyWith({
    String? name,
    String? type,
    BindingKind? kind,
    Map<String, dynamic>? args,
  }) =>
      Binding(
        name: name ?? this.name,
        type: type ?? this.type,
        kind: kind ?? this.kind,
        args: args ?? this.args,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'type': type,
        'kind': kind.name,
        if (args.isNotEmpty) 'args': args,
      };

  static Binding fromJson(Map<String, dynamic> json) => Binding(
        name: json['name'] as String? ?? '',
        type: json['type'] as String? ?? '',
        // Falls back to `topic` for profiles saved before actions existed.
        kind: BindingKind.values.firstWhere(
          (kind) => kind.name == json['kind'],
          orElse: () => BindingKind.topic,
        ),
        args: (json['args'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{},
      );

  @override
  String toString() => '${kind.name} $name [$type]';
}

/// Logical action keys used throughout the UI.
enum LogicalAction {
  joy,
  drawData,
  penContact,
  arm,
  manual,
  stabilized,
  altitude,
  position,
  acro,
  offboard,
  hold,
  mission,
  land,
  rtl,
  loadGcodeContent,
  startInterpreting,
  setpointPositionLocal,
  battery,
  state,
  cancelDrawing,
  pause,
  resume,
  setPen,
  setHome,
  setOrigin,
  setDrawingContext,
  drawPicture,
  bufferStatus,
  rosout,
}

/// A complete set of [Binding]s, keyed by [LogicalAction].
///
/// Nothing in the app hardcodes ROS names any more: every screen resolves a
/// [LogicalAction] through this object, which is stored per connection profile
/// and can be overridden in the UI.
class Bindings {
  Bindings(this._map);

  final Map<LogicalAction, Binding> _map;

  /// Binding for [action], or `null` when the action is not bound.
  Binding? get(LogicalAction action) => _map[action];

  Map<LogicalAction, Binding> get all => Map.unmodifiable(_map);

  Bindings withOverride(LogicalAction action, Binding binding) =>
      Bindings(<LogicalAction, Binding>{..._map, action: binding});

  /// Bindings shared by every preset because they belong to the ROS graph
  /// itself rather than to one node: `/rosout` is where every node logs.
  static Map<LogicalAction, Binding> get _shared => <LogicalAction, Binding>{
        LogicalAction.rosout: const Binding.topic(
          '/rosout',
          'rcl_interfaces/msg/Log',
        ),
      };

  /// Bindings served by the UasDraw drawing node itself.
  ///
  /// Both presets draw through the same node, so these are shared rather than
  /// repeated: only the vehicle commands differ between them.
  static Map<LogicalAction, Binding> get _drawingNode =>
      <LogicalAction, Binding>{
        LogicalAction.loadGcodeContent: const Binding.service(
          '/uas_draw/load_gcode_content',
          'uas_draw_interfaces/srv/LoadGCodeContent',
          args: <String, dynamic>{'content': ''},
        ),
        // gcode_interpreter creates this as a relative name in the uas_draw
        // namespace, so the fully qualified service is under /uas_draw.
        LogicalAction.startInterpreting: const Binding.service(
          '/uas_draw/interpreter/start_interpreting',
          'std_srvs/srv/Trigger',
        ),
        LogicalAction.cancelDrawing: const Binding.service(
          '/uas_draw/cancel_drawing',
          'uas_draw_interfaces/srv/Cancel',
        ),
        LogicalAction.pause: const Binding.service(
          '/uas_draw/pause',
          'uas_draw_interfaces/srv/Pause',
        ),
        LogicalAction.resume: const Binding.service(
          '/uas_draw/resume',
          'uas_draw_interfaces/srv/Resume',
        ),
        LogicalAction.setPen: const Binding.service(
          '/uas_draw/set_pen',
          'uas_draw_interfaces/srv/SetPen',
        ),
        LogicalAction.setHome: const Binding.service(
          '/uas_draw/set_home',
          'uas_draw_interfaces/srv/SetHome',
        ),
        LogicalAction.setOrigin: const Binding.service(
          '/uas_draw/set_origin',
          'uas_draw_interfaces/srv/SetOrigin',
        ),
        LogicalAction.setDrawingContext: const Binding.service(
          '/uas_draw/set_drawing_context',
          'uas_draw_interfaces/srv/SetDrawingContext',
        ),
        LogicalAction.drawPicture: const Binding.action(
          '/uas_draw/draw_picture',
          'uas_draw_interfaces/action/DrawPicture',
        ),
        // processors publishes the interpolated motion segments on
        // data/processed in the uas_draw namespace.
        LogicalAction.drawData: const Binding.topic(
          '/uas_draw/data/processed',
          'uas_draw_interfaces/msg/MotionSegment',
        ),
        // processors publishes the free capacity of the queue feeding the
        // interpolator under this relative name in the uas_draw namespace.
        LogicalAction.bufferStatus: const Binding.topic(
          '/uas_draw/processors_pipe/free_queue_capacity',
          'uas_draw_interfaces/msg/BufferStatus',
        ),
        // Gazebo contact sensor stream, bridged by ros_gz_bridge. The app uses
        // it to draw the pen trace locally instead of spawning mark models.
        LogicalAction.penContact: const Binding.topic(
          '/pen/contact',
          'ros_gz_interfaces/msg/Contacts',
        ),
      };

  /// Mode service exposed by the UasDraw safety wrapper.
  ///
  /// The wrapper owns the PX4 mode encoding, so the app only sends a plain
  /// `std_srvs/srv/Trigger` per mode.
  static Binding _wrapperMode(String mode) => Binding.service(
        '/UasDraw/$mode',
        'std_srvs/srv/Trigger',
      );

  /// PX4 mode through MAVROS' `MAV_CMD_DO_SET_MODE` (176).
  ///
  /// [mainMode] and [subMode] are the PX4 custom mode values from
  /// `px4_custom_mode.h`. `param1` must carry
  /// `MAV_MODE_FLAG_CUSTOM_MODE_ENABLED` (1), otherwise PX4 ignores the custom
  /// mode fields.
  static Binding _px4Mode(int mainMode, {int subMode = 0}) => Binding.service(
        '/mavros/cmd/command',
        'mavros_msgs/srv/CommandLong',
        args: <String, dynamic>{
          'broadcast': false,
          'command': 176,
          'confirmation': 0,
          'param1': 1,
          'param2': mainMode,
          'param3': subMode,
          'param4': 0,
          'param5': 0,
          'param6': 0,
          'param7': 0,
        },
      );

  /// Legacy bindings for a separately installed UasDraw wrapper and Joy
  /// receiver. The current workspace launch does not provide those nodes.
  factory Bindings.uasDraw() => Bindings(<LogicalAction, Binding>{
        ..._shared,
        ..._drawingNode,
        LogicalAction.joy: const Binding.topic(
          '/UasDraw/joy',
          'sensor_msgs/msg/Joy',
        ),
        LogicalAction.arm: const Binding.service(
          '/UasDraw/arm',
          'std_srvs/srv/Trigger',
        ),
        LogicalAction.manual: _wrapperMode('manual'),
        LogicalAction.stabilized: _wrapperMode('stabilized'),
        LogicalAction.altitude: _wrapperMode('altitude'),
        LogicalAction.position: _wrapperMode('position'),
        LogicalAction.acro: _wrapperMode('acro'),
        LogicalAction.offboard: _wrapperMode('offboard'),
        LogicalAction.hold: _wrapperMode('hold'),
        LogicalAction.mission: _wrapperMode('mission'),
        LogicalAction.land: _wrapperMode('land'),
        LogicalAction.rtl: _wrapperMode('rtl'),
        LogicalAction.setpointPositionLocal: const Binding.topic(
          '/mavros/setpoint_position/local',
          'geometry_msgs/msg/PoseStamped',
        ),
        LogicalAction.battery: const Binding.topic(
          '/mavros/battery',
          'mavros_msgs/msg/BatteryState',
        ),
        LogicalAction.state: const Binding.topic(
          '/mavros/state',
          'mavros_msgs/msg/State',
        ),
      });

  /// Talks to MAVROS directly, with no UasDraw wrapper node.
  ///
  /// MAVROS 2.x has **no** `/mavros/set_mode` and no `/mavros/cmd/rtl` service.
  /// Mode changes go through `/mavros/cmd/command` with
  /// `MAV_CMD_DO_SET_MODE` (176). The PX4 custom mode values come from
  /// `px4_custom_mode.h`, e.g. `MANUAL = 1`, `ALTCTL = 2`, `POSCTL = 3`,
  /// `AUTO = 4`, `ACRO = 5`, `OFFBOARD = 6`, `STABILIZED = 7`, with AUTO
  /// sub-modes `LOITER = 3`, `MISSION = 4`, `RTL = 5`.
  ///
  /// The current workspace preset. Pilot sticks use MAVROS' MANUAL_CONTROL
  /// subscriber; the ROS interpolator separately owns Offboard setpoints.
  factory Bindings.mavros() => Bindings(<LogicalAction, Binding>{
        ..._shared,
        ..._drawingNode,
        LogicalAction.joy: const Binding.topic(
          '/mavros/manual_control/send',
          'mavros_msgs/msg/ManualControl',
        ),
        LogicalAction.arm: const Binding.service(
          '/mavros/cmd/arming',
          'mavros_msgs/srv/CommandBool',
          args: <String, dynamic>{'value': true},
        ),
        LogicalAction.manual: _px4Mode(1),
        LogicalAction.stabilized: _px4Mode(7),
        LogicalAction.altitude: _px4Mode(2),
        LogicalAction.position: _px4Mode(3),
        LogicalAction.acro: _px4Mode(5),
        LogicalAction.offboard: _px4Mode(6),
        LogicalAction.hold: _px4Mode(4, subMode: 3),
        LogicalAction.mission: _px4Mode(4, subMode: 4),
        LogicalAction.land: const Binding.service(
          '/mavros/cmd/land',
          'mavros_msgs/srv/CommandTOL',
          args: <String, dynamic>{
            'min_pitch': 0.0,
            'yaw': 0.0,
            'latitude': 0.0,
            'longitude': 0.0,
            'altitude': 0.0,
          },
        ),
        LogicalAction.rtl: _px4Mode(4, subMode: 5),
        LogicalAction.setpointPositionLocal: const Binding.topic(
          '/mavros/setpoint_position/local',
          'geometry_msgs/msg/PoseStamped',
        ),
        LogicalAction.battery: const Binding.topic(
          '/mavros/battery',
          'mavros_msgs/msg/BatteryState',
        ),
        LogicalAction.state: const Binding.topic(
          '/mavros/state',
          'mavros_msgs/msg/State',
        ),
      });

  /// Named presets the UI offers.
  static final Map<String, Bindings> presets = <String, Bindings>{
    'uasDraw': Bindings.uasDraw(),
    'mavros': Bindings.mavros(),
  };

  static String presetName(Bindings bindings) {
    final encoded = jsonEncode(bindings.toJson());
    for (final entry in presets.entries) {
      if (jsonEncode(entry.value.toJson()) == encoded) return entry.key;
    }
    return 'custom';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        for (final entry in _map.entries) entry.key.name: entry.value.toJson(),
      };

  static Bindings fromJson(Map<String, dynamic> json) {
    final parsed = <LogicalAction, Binding>{
      for (final entry in json.entries)
        if (LogicalAction.values.asNameMap().containsKey(entry.key))
          LogicalAction.values.asNameMap()[entry.key]!: Binding.fromJson(
            (entry.value as Map).cast<String, dynamic>(),
          ),
    };

    // The old direct-MAVROS preset accidentally pointed its sticks at a
    // nonexistent UasDraw Joy receiver. Migrate only that exact stock binding
    // on MAVROS profiles; preserve wrapper profiles and custom joystick links.
    final savedJoy = parsed[LogicalAction.joy];
    if (savedJoy != null && parsed[LogicalAction.arm]?.name == '/mavros/cmd/arming' &&
        savedJoy.name == '/UasDraw/joy' &&
        savedJoy.type == 'sensor_msgs/msg/Joy' &&
        savedJoy.kind == BindingKind.topic && savedJoy.args.isEmpty) {
      parsed[LogicalAction.joy] = Bindings.mavros().get(LogicalAction.joy)!;
    }

    // Renamed ROS interfaces. Profiles saved before the rename keep the old
    // topic/type, which makes rosbridge fail at subscribe time with
    // "module 'uas_draw_interfaces.msg' has no attribute 'UasDrawDataBlock'".
    // Migrate only the stock names so user remaps keep working.
    final savedData = parsed[LogicalAction.drawData];
    final currentData = _drawingNode[LogicalAction.drawData]!;
    if (savedData != null &&
        savedData.type == 'uas_draw_interfaces/msg/UasDrawDataBlock') {
      parsed[LogicalAction.drawData] = savedData.copyWith(
        name: savedData.name == '/uas_draw/data' ? currentData.name : null,
        type: currentData.type,
      );
    }
    final savedBuffer = parsed[LogicalAction.bufferStatus];
    if (savedBuffer != null && savedBuffer.name == '/uas_draw/buffer_status') {
      parsed[LogicalAction.bufferStatus] = savedBuffer.copyWith(
        name: _drawingNode[LogicalAction.bufferStatus]!.name,
      );
    }

    // Profiles saved before a logical action existed would otherwise lose it.
    // Only fill gaps: an explicit entry in the profile always wins.
    final defaults = <LogicalAction, Binding>{
      ..._shared,
      ..._drawingNode,
    };

    // Vehicle commands differ between presets, so infer which preset the
    // profile belongs to from its arm binding and fill the rest from there. A
    // customised profile matches neither and keeps only the shared defaults.
    final preset = switch (parsed[LogicalAction.arm]?.name) {
      '/mavros/cmd/arming' => presets['mavros'],
      '/UasDraw/arm' => presets['uasDraw'],
      _ => null,
    };
    if (preset != null) {
      for (final entry in preset.all.entries) {
        defaults.putIfAbsent(entry.key, () => entry.value);
      }
    }

    for (final entry in defaults.entries) {
      parsed.putIfAbsent(entry.key, () => entry.value);
    }

    return Bindings(parsed);
  }
}
