import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:uasdraw/core/models/bindings.dart';
import 'package:uasdraw/core/models/connection_profile.dart';

void main() {
  group('presets', () {
    test('uasDraw maps commands to the wrapper node services', () {
      final bindings = Bindings.uasDraw();
      expect(bindings.get(LogicalAction.arm)?.name, '/UasDraw/arm');
      expect(bindings.get(LogicalAction.arm)?.isService, isTrue);
      expect(bindings.get(LogicalAction.arm)?.type, 'std_srvs/srv/Trigger');
      expect(bindings.get(LogicalAction.joy)?.name, '/UasDraw/joy');
      expect(bindings.get(LogicalAction.joy)?.isService, isFalse);
      expect(
        bindings.get(LogicalAction.drawData)?.name,
        '/uas_draw/data/processed',
      );
      expect(
        bindings.get(LogicalAction.drawData)?.type,
        'uas_draw_interfaces/msg/MotionSegment',
      );
    });

    test('mavros preset uses real MAVROS 2.x service names and types', () {
      final bindings = Bindings.mavros();
      expect(bindings.get(LogicalAction.joy)?.name, '/mavros/manual_control/send');
      expect(bindings.get(LogicalAction.joy)?.type, 'mavros_msgs/msg/ManualControl');
      expect(bindings.get(LogicalAction.arm)?.name, '/mavros/cmd/arming');
      expect(
        bindings.get(LogicalAction.arm)?.type,
        'mavros_msgs/srv/CommandBool',
      );
      expect(bindings.get(LogicalAction.land)?.name, '/mavros/cmd/land');
      expect(
        bindings.get(LogicalAction.land)?.type,
        'mavros_msgs/srv/CommandTOL',
      );
      // MAVROS 2.x has no /mavros/set_mode and no /mavros/cmd/rtl service.
      expect(bindings.get(LogicalAction.offboard)?.name, '/mavros/cmd/command');
      expect(bindings.get(LogicalAction.rtl)?.name, '/mavros/cmd/command');
    });

    test('uasDraw maps every board mode to a wrapper Trigger service', () {
      final bindings = Bindings.uasDraw();
      const modes = <LogicalAction, String>{
        LogicalAction.manual: '/UasDraw/manual',
        LogicalAction.stabilized: '/UasDraw/stabilized',
        LogicalAction.altitude: '/UasDraw/altitude',
        LogicalAction.position: '/UasDraw/position',
        LogicalAction.acro: '/UasDraw/acro',
        LogicalAction.offboard: '/UasDraw/offboard',
        LogicalAction.hold: '/UasDraw/hold',
        LogicalAction.mission: '/UasDraw/mission',
      };
      for (final entry in modes.entries) {
        final binding = bindings.get(entry.key)!;
        expect(binding.name, entry.value, reason: '${entry.key} name');
        expect(binding.isService, isTrue, reason: '${entry.key} kind');
        expect(
          binding.type,
          'std_srvs/srv/Trigger',
          reason: '${entry.key} type',
        );
      }
    });

    test('mode commands use MAV_CMD_DO_SET_MODE with PX4 custom modes', () {
      final bindings = Bindings.mavros();
      // mainMode/subMode from px4_custom_mode.h. AUTO carries LOITER/MISSION/
      // RTL in param3, the rest are single modes.
      const expected = <LogicalAction, (int, int)>{
        LogicalAction.manual: (1, 0),
        LogicalAction.stabilized: (7, 0),
        LogicalAction.altitude: (2, 0),
        LogicalAction.position: (3, 0),
        LogicalAction.acro: (5, 0),
        LogicalAction.offboard: (6, 0),
        LogicalAction.hold: (4, 3),
        LogicalAction.mission: (4, 4),
        LogicalAction.rtl: (4, 5),
      };
      for (final entry in expected.entries) {
        final binding = bindings.get(entry.key)!;
        expect(binding.name, '/mavros/cmd/command');
        expect(binding.type, 'mavros_msgs/srv/CommandLong');
        expect(binding.args['command'], 176, reason: '${entry.key} command');
        // param1 must enable PX4 custom mode handling.
        expect(binding.args['param1'], 1, reason: '${entry.key} param1');
        expect(
          binding.args['param2'],
          entry.value.$1,
          reason: '${entry.key} main mode',
        );
        expect(
          binding.args['param3'],
          entry.value.$2,
          reason: '${entry.key} sub mode',
        );
      }
    });

    test('both presets call the interpreter Trigger service', () {
      for (final preset in Bindings.presets.values) {
        final binding = preset.get(LogicalAction.startInterpreting)!;
        expect(binding.name, '/uas_draw/interpreter/start_interpreting');
        expect(binding.type, 'std_srvs/srv/Trigger');
        expect(binding.isService, isTrue);
      }
    });

    test('CommandBool arming defaults to arming the vehicle', () {
      expect(Bindings.mavros().get(LogicalAction.arm)?.args['value'], isTrue);
    });

    test('CommandTOL land sends all required fields', () {
      final land = Bindings.mavros().get(LogicalAction.land)!;
      for (final field in [
        'min_pitch',
        'yaw',
        'latitude',
        'longitude',
        'altitude',
      ]) {
        expect(land.args.containsKey(field), isTrue, reason: 'missing $field');
      }
    });

    test('every logical action is bound in both presets', () {
      for (final preset in Bindings.presets.values) {
        for (final action in LogicalAction.values) {
          expect(preset.get(action), isNotNull, reason: '$action unbound');
        }
      }
    });

    test('presetName identifies stock presets and custom edits', () {
      expect(Bindings.presetName(Bindings.uasDraw()), 'uasDraw');
      expect(Bindings.presetName(Bindings.mavros()), 'mavros');
      final edited = Bindings.uasDraw().withOverride(
        LogicalAction.arm,
        const Binding.service('/other/arm', 'std_srvs/srv/Trigger'),
      );
      expect(Bindings.presetName(edited), 'custom');
    });
  });

  group('overrides', () {
    test('withOverride replaces one action and leaves the rest alone', () {
      final edited = Bindings.uasDraw().withOverride(
        LogicalAction.battery,
        const Binding.topic('/other/batt', 'sensor_msgs/msg/BatteryState'),
      );
      expect(edited.get(LogicalAction.battery)?.name, '/other/batt');
      expect(edited.get(LogicalAction.arm)?.name, '/UasDraw/arm');
    });

    test('argsWith merges caller overrides over preset defaults', () {
      const binding = Binding.service(
        '/x',
        'std_srvs/srv/Trigger',
        args: <String, dynamic>{'a': 1, 'b': 2},
      );
      expect(binding.argsWith(<String, dynamic>{'b': 3}), <String, dynamic>{
        'a': 1,
        'b': 3,
      });
    });
  });

  group('serialisation', () {
    test('migrates the old stock MAVROS joystick but preserves wrapper/custom bindings', () {
      final saved = Bindings.mavros().toJson()
        ..['joy'] = const Binding.topic('/UasDraw/joy', 'sensor_msgs/msg/Joy').toJson();
      expect(Bindings.fromJson(saved).get(LogicalAction.joy)?.name,
          '/mavros/manual_control/send');
      expect(Bindings.fromJson(Bindings.uasDraw().toJson()).get(LogicalAction.joy)?.name,
          '/UasDraw/joy');
      saved['joy'] = const Binding.topic('/custom/joy', 'sensor_msgs/msg/Joy').toJson();
      expect(Bindings.fromJson(saved).get(LogicalAction.joy)?.name, '/custom/joy');
    });

    test('bindings round-trip through JSON', () {
      final original = Bindings.mavros();
      final restored = Bindings.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );
      expect(restored.toJson(), original.toJson());
    });

    test('unknown action keys are ignored and missing defaults are filled', () {
      final restored = Bindings.fromJson(<String, dynamic>{
        'joy': <String, dynamic>{
          'name': '/j',
          'type': 'sensor_msgs/msg/Joy',
          'kind': 'topic',
        },
        'notAnAction': <String, dynamic>{'name': '/x'},
      });
      expect(restored.get(LogicalAction.joy)?.name, '/j');
      // New defaults are merged into profiles saved before they existed.
      expect(restored.get(LogicalAction.penContact)?.name, '/pen/contact');
    });

    test('migrates pre-MotionSegment drawing bindings', () {
      final saved = Bindings.uasDraw().toJson()
        ..['drawData'] = <String, dynamic>{
          'name': '/uas_draw/data',
          'type': 'uas_draw_interfaces/msg/UasDrawDataBlock',
          'kind': 'topic',
        }
        ..['bufferStatus'] = <String, dynamic>{
          'name': '/uas_draw/buffer_status',
          'type': 'uas_draw_interfaces/msg/BufferStatus',
          'kind': 'topic',
        };
      final restored = Bindings.fromJson(saved);
      expect(
        restored.get(LogicalAction.drawData)?.name,
        '/uas_draw/data/processed',
      );
      expect(
        restored.get(LogicalAction.drawData)?.type,
        'uas_draw_interfaces/msg/MotionSegment',
      );
      expect(
        restored.get(LogicalAction.bufferStatus)?.name,
        '/uas_draw/processors_pipe/free_queue_capacity',
      );
    });

    test('a custom drawing topic keeps its name but gains the new type', () {
      final saved = Bindings.uasDraw().toJson()
        ..['drawData'] = <String, dynamic>{
          'name': '/custom/segments',
          'type': 'uas_draw_interfaces/msg/UasDrawDataBlock',
          'kind': 'topic',
        };
      final restored = Bindings.fromJson(saved);
      expect(restored.get(LogicalAction.drawData)?.name, '/custom/segments');
      expect(
        restored.get(LogicalAction.drawData)?.type,
        'uas_draw_interfaces/msg/MotionSegment',
      );
    });

    test('a saved preset profile gains actions added since it was saved', () {
      // Simulate a pre-mode profile by dropping the newly added actions.
      final saved = Bindings.uasDraw().toJson()
        ..remove('manual')
        ..remove('offboard')
        ..remove('mission')
        ..remove('startInterpreting');
      final restored = Bindings.fromJson(saved);
      expect(restored.get(LogicalAction.manual)?.name, '/UasDraw/manual');
      expect(restored.get(LogicalAction.offboard)?.name, '/UasDraw/offboard');
      expect(restored.get(LogicalAction.mission)?.name, '/UasDraw/mission');
      expect(
        restored.get(LogicalAction.startInterpreting)?.name,
        '/uas_draw/interpreter/start_interpreting',
      );
    });

    test('a saved MAVROS profile keeps MAVROS mode bindings', () {
      final saved = Bindings.mavros().toJson()
        ..remove('manual')
        ..remove('offboard')
        ..remove('mission');
      final restored = Bindings.fromJson(saved);
      expect(restored.get(LogicalAction.manual)?.args['param2'], 1);
      expect(restored.get(LogicalAction.offboard)?.args['param2'], 6);
      expect(restored.get(LogicalAction.mission)?.args['param3'], 4);
    });

    test('profile round-trips with its bindings', () {
      final profile = ConnectionProfile(
        name: 'Drone',
        wsUrl: 'ws://10.0.0.5:9090',
        bindings: Bindings.mavros(),
      );
      final restored = ConnectionProfile.fromJson(
        jsonDecode(jsonEncode(profile.toJson())) as Map<String, dynamic>,
      );
      expect(restored.name, 'Drone');
      expect(restored.wsUrl, 'ws://10.0.0.5:9090');
      expect(restored.isMock, isFalse);
      expect(
        restored.bindings.get(LogicalAction.arm)?.name,
        '/mavros/cmd/arming',
      );
    });

    test('a profile without bindings falls back to the uasDraw preset', () {
      final restored = ConnectionProfile.fromJson(<String, dynamic>{
        'name': 'legacy',
        'wsUrl': 'ws://localhost:9090',
      });
      expect(restored.bindings.get(LogicalAction.arm)?.name, '/UasDraw/arm');
    });

    test('copyWith keeps unspecified fields', () {
      final profile = ConnectionProfile(name: 'a', wsUrl: 'ws://x:9090');
      final copy = profile.copyWith(isMock: true);
      expect(copy.name, 'a');
      expect(copy.wsUrl, 'ws://x:9090');
      expect(copy.isMock, isTrue);
      expect(copy.bindings.get(LogicalAction.joy)?.name, '/UasDraw/joy');
    });
  });
}
