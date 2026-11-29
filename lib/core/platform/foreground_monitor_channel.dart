import 'package:flutter/services.dart';

/// User-started Android foreground execution. Opening settings is handled by
/// SystemSettingsLauncher; only the native service can confirm actual readiness.
class ForegroundMonitorChannel {
  static const channel = MethodChannel('campushub/foreground_monitor');

  Future<bool> start(int lease) async =>
      await channel.invokeMethod<bool>('start', lease) ?? false;

  Future<bool> heartbeat(int lease) async =>
      await channel.invokeMethod<bool>('heartbeat', lease) ?? false;

  Future<void> stop(int lease) => channel.invokeMethod<void>('stop', lease);

  void onStopped(void Function(int) callback) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'stopped' && call.arguments is int) {
        callback(call.arguments as int);
      }
    });
  }
}
