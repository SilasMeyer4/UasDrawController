import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:uasdraw/core/models/bindings.dart';
import 'package:uasdraw/core/models/connection_profile.dart';
import 'package:uasdraw/core/services/connection_manager.dart';
import 'package:uasdraw/core/services/profile_store.dart';

import 'helpers/fake_transport.dart';

void main() {
  test(
    'manual reconnect creates a fresh client without replaying commands',
    () async {
      final transports = List.generate(2, (_) {
        final transport = FakeTransport();
        transport.onServiceCall = (service, _) => switch (service) {
          '/rosapi/topics' => {
            'topics': ['/mavros/state'],
          },
          '/rosapi/services' => {
            'services': ['/uas_draw/interpreter/start_interpreting'],
          },
          '/rosapi/nodes' => {
            'nodes': ['/rosapi'],
          },
          _ => {'success': true},
        };
        return transport;
      });
      var connections = 0;
      final cm = ConnectionManager(
        transportFactory: () => transports[connections++],
      );
      addTearDown(cm.disconnect);
      final profile = ConnectionProfile(name: 'workspace', wsUrl: 'ws://test');
      await cm.connect(profile);
      final previousClient = cm.client!;
      await previousClient.callService(
        '/uas_draw/interpreter/start_interpreting',
        'std_srvs/srv/Trigger',
        {},
      );
      transports.first.dropConnection('server restarting');
      await Future<void>.delayed(Duration.zero);
      expect(cm.isConnected, isFalse);
      await cm.connect(profile);
      expect(cm.isConnected, isTrue);
      expect(cm.client, isNot(same(previousClient)));
      expect(cm.error, isNull);
      expect(
        transports.last.opsOfType('call_service').map((op) => op['service']),
        everyElement(startsWith('/rosapi/')),
      );
    },
  );

  test(
    'real default profiles use the flight services the workspace launches',
    () {
      for (final profile in ProfileStore().defaults.where((p) => !p.isMock)) {
        expect(
          profile.bindings.get(LogicalAction.offboard)?.name,
          '/mavros/cmd/command',
        );
      }
    },
  );

  test('discovers an interpreter that starts after rosbridge', () async {
    final transport = FakeTransport();
    var interpreterReady = false;
    final discovered = Completer<void>();
    transport.onServiceCall = (service, _) => switch (service) {
      '/rosapi/topics' => {'topics': <String>[], 'types': <String>[]},
      '/rosapi/services' => {
        'services': [
          '/mavros/cmd/command',
          if (interpreterReady) '/uas_draw/interpreter/start_interpreting',
        ],
      },
      _ => {
        'nodes': ['/rosapi'],
      },
    };
    final cm = ConnectionManager(
      transportFactory: () => transport,
      graphRefreshInterval: const Duration(milliseconds: 20),
    );
    addTearDown(cm.disconnect);
    await cm.connect(
      ConnectionProfile(
        name: 'workspace',
        wsUrl: 'ws://test',
        bindings: Bindings.mavros(),
      ),
    );
    expect(cm.isAvailable(LogicalAction.startInterpreting), isFalse);
    cm.addListener(() {
      if (cm.isAvailable(LogicalAction.startInterpreting) &&
          !discovered.isCompleted) {
        discovered.complete();
      }
    });
    interpreterReady = true;
    await discovered.future.timeout(const Duration(seconds: 2));
    expect(cm.isConnected, isTrue);
    expect(cm.isAvailable(LogicalAction.offboard), isTrue);
  });

  test(
    'unexpected disconnect reports the reason and clears the graph',
    () async {
      final transport = FakeTransport();
      transport.onServiceCall = (_, _) => {
        'nodes': ['/rosapi'],
      };
      final cm = ConnectionManager(transportFactory: () => transport);
      addTearDown(cm.disconnect);
      await cm.connect(
        ConnectionProfile(name: 'workspace', wsUrl: 'ws://test'),
      );
      var notifications = 0;
      cm.addListener(() => notifications++);
      transport.dropConnection('server closed: 1001 restarting');
      await Future<void>.delayed(Duration.zero);
      expect(cm.isConnected, isFalse);
      expect(cm.error, contains('1001 restarting'));
      expect(cm.graph.isEmpty, isTrue);
      expect(notifications, greaterThan(0));
    },
  );
}
