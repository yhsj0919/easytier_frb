import 'dart:io';

import 'package:flutter/services.dart';

/// Android 系统 VpnService 的内部桥接层。
final class PlatformVpn {
  PlatformVpn._();

  static const _methodChannel = MethodChannel('easytier_flutter/vpn');
  static const _eventChannel = EventChannel('easytier_flutter/vpn_events');
  static Stream<Map<String, dynamic>>? _events;

  static bool get isRequired => Platform.isAndroid;

  static Stream<Map<String, dynamic>> get events {
    return _events ??= _eventChannel
        .receiveBroadcastStream()
        .map((event) => Map<String, dynamic>.from(event as Map))
        .asBroadcastStream();
  }

  static Stream<Map<String, dynamic>> get started => events
      .where((event) => event['event'] == 'vpn_service_start')
      .map((event) => Map<String, dynamic>.from(event['data'] as Map));

  static Future<bool> prepare() async {
    if (!isRequired) return true;
    return await _methodChannel.invokeMethod<bool>('prepareVpn') ?? false;
  }

  static int _request = 0;

  static Future<int> start({
    required List<String> addresses,
    required List<String> routes,
    String? dns,
    int mtu = 1300,
  }) async {
    final request = (++_request).toString();
    final result = events.firstWhere(
      (event) =>
          (event['event'] == 'vpn_service_start' ||
              event['event'] == 'vpn_service_error') &&
          (event['data'] as Map)['configId'] == request,
    );
    // 同时等待平台调用与回执，调用失败时也消费回执的超时错误。
    final replies = await Future.wait<Object?>([
      result.timeout(const Duration(seconds: 15)),
      _methodChannel.invokeMethod<void>('startVpn', {
        'configId': request,
        'addresses': addresses,
        'routes': routes,
        'dns': dns,
        'mtu': mtu,
      }),
    ], eagerError: true);
    final reply = replies.first as Map;
    final data = reply['data'] as Map;
    if (reply['event'] == 'vpn_service_error') {
      throw StateError('Android VPN 创建失败：${data['message']}');
    }
    return data['fd'] as int;
  }

  static Future<void> stop() async {
    if (!isRequired) return;
    await _methodChannel.invokeMethod<void>('stopVpn');
  }

  static Future<void> finishUpdate() =>
      _methodChannel.invokeMethod<void>('finishVpnUpdate');
}
