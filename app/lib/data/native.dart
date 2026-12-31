import 'dart:io';

import 'package:flutter/services.dart';

const privacyPolicyVersion = '2026-12-29';

/// Thin bridge to the platform code (Kotlin on Android, ArkTS on HarmonyOS).
/// We avoid third-party plugins so the same Dart code runs on both.
class NativeBridge {
  static const _channel = MethodChannel('couple_ledger/native');

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// "android" or "ohos".
  Future<String> platform() async {
    final p = await _call<String>('platform');
    if (p != null) return p;
    return Platform.operatingSystem;
  }

  /// App-private directory for the local database.
  Future<String> filesDir() async {
    final dir = await _call<String>('filesDir');
    if (dir == null) throw StateError('filesDir unavailable');
    return dir;
  }

  Future<String> appVersion() async => await _call<String>('appVersion') ?? '';

  /// 只处理用户从系统选择器选中的一张图片。取消时返回 null。
  Future<String?> pickReceipt() async {
    try {
      return await _channel.invokeMethod<String>('pickReceipt');
    } on PlatformException {
      throw StateError('无法读取截图，请裁剪后重试或换一张图片');
    } on MissingPluginException {
      throw StateError('此版本不支持选择截图');
    }
  }

  Future<bool> requestNotificationPermission() async => await _call<bool>('requestNotificationPermission') ?? false;

  Future<bool> notificationsEnabled() async => await _call<bool>('notificationsEnabled') ?? false;

  // ---- Payment capture. Native storage survives a Flutter engine restart.
  void onCaptureChanged(Future<void> Function()? callback) {
    _channel.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method == 'captureChanged') await callback();
            },
    );
  }

  Future<Map<String, dynamic>> captureStatus(String scope) async =>
      Map<String, dynamic>.from(await _call<Map>('captureStatus', {'scope': scope}) ?? {});
  Future<bool> configureCapture(String scope, List<String> sources) async =>
      await _call<bool>('configureCapture', {'scope': scope, 'sources': sources, 'policy': privacyPolicyVersion}) ??
      false;
  Future<bool> openCaptureSettings() async => await _call<bool>('openCaptureSettings') ?? false;
  Future<List<Map<String, dynamic>>> readCaptures(String scope) async {
    final rows = await _call<List>('readCaptures', {'scope': scope});
    return [
      for (final row in rows ?? [])
        if (row is Map) Map<String, dynamic>.from(row),
    ];
  }

  Future<void> ackCaptures(String scope, List<String> tokens) =>
      _call<void>('ackCaptures', {'scope': scope, 'tokens': tokens});
  Future<void> stopCapture({bool clear = false}) => _call<void>('stopCapture', {'clear': clear});

  // ---- Android: long-lived alert connection -------------------------------

  Future<void> startAlertService({
    required String baseUrl,
    required String token,
    required String userId,
    String? caPem,
  }) => _call<void>('startAlertService', {'baseUrl': baseUrl, 'token': token, 'userId': userId, 'caPem': caPem ?? ''});

  Future<void> stopAlertService() => _call<void>('stopAlertService');

  Future<bool> isIgnoringBatteryOptimizations() async => await _call<bool>('isIgnoringBatteryOptimizations') ?? false;

  Future<void> requestIgnoreBatteryOptimizations() => _call<void>('requestIgnoreBatteryOptimizations');

  Future<void> openAppSettings() => _call<void>('openAppSettings');

  // ---- HarmonyOS: Push Kit ------------------------------------------------

  Future<String?> pushToken() => _call<String>('pushToken');
}
