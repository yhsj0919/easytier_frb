import 'package:easytier_frb/src/core/easytier_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('easytier_flutter/ios_vpn');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('恢复扩展实例，重复恢复不重复登记', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async =>
          call.method == 'status' ? 'running' : '{"instance_id":"ios-1"}',
    );
    final engine = IosEasyTierEngine();
    await engine.restore();
    await engine.restore();
    expect(engine.listInstanceIds(), ['ios-1']);
    expect(engine.isInstanceRunning('ios-1'), isTrue);
  });

  test('停止等待系统状态，随后清除登记', () async {
    var status = 'running';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'stop') {
        status = 'stopped';
        return null;
      }
      return call.method == 'status' ? status : '{"instance_id":"ios-1"}';
    });
    final engine = IosEasyTierEngine();
    await engine.restore();
    await engine.stopInstance('ios-1');
    expect(engine.isInstanceRunning('ios-1'), isFalse);
  });

  test('系统外部停止通过监听回传', () async {
    var status = 'running';
    messenger.setMockMethodCallHandler(
      channel,
      (call) async =>
          call.method == 'status' ? status : '{"instance_id":"ios-1"}',
    );
    final engine = IosEasyTierEngine();
    await engine.restore();
    status = 'stopped';
    expect((await engine.watchSession('ios-1').first).kind, 'stopped');
    expect(engine.listInstanceIds(), isEmpty);
  });

  test('监听分别回传快照和原始事件，普通刷新使用独立查询', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'status' => 'running',
        'watchSnapshot' => '{"instance_id":"ios-1","running":true,"core_events":[{"PeerAdded":7}]}',
        _ => '{"instance_id":"ios-1","running":true}',
      };
    });
    final engine = IosEasyTierEngine();
    await engine.restore();
    await engine.getSessionSnapshot('ios-1');
    final events = await engine.watchSession('ios-1').take(2).toList();
    expect(events.map((event) => event.kind), ['snapshot', 'core_event']);
    expect(events.first.json, isNot(contains('core_events')));
    expect(events.last.json, '{"PeerAdded":7}');
    expect(calls, [
      'status',
      'snapshot',
      'snapshot',
      'status',
      'watchSnapshot',
    ]);
  });

  test('快照读取期间断开时重新确认系统 VPN 状态', () async {
    var status = 'running';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'watchSnapshot') {
        status = 'stopped';
        throw PlatformException(code: 'notConnected');
      }
      return call.method == 'status' ? status : '{"instance_id":"ios-1"}';
    });
    final engine = IosEasyTierEngine();
    await engine.restore();
    expect((await engine.watchSession('ios-1').first).kind, 'stopped');
  });

  test('未配置 VPN 时停止全部直接完成', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'status' ? 'unconfigured' : null,
    );
    await IosEasyTierEngine().stopAllInstances();
  });
}
