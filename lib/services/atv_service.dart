import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/apple_tv_app.dart';
import '../models/apple_tv_device.dart';
import '../models/now_playing.dart';

/// Thin typed wrapper around the Kotlin MethodChannel
/// (`com.example.appletv_remote/pyatv`) that talks to `atv_bridge.py`.
class AtvService {
  static const MethodChannel _channel =
      MethodChannel('com.example.appletv_remote/pyatv');

  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  AtvService() {
    _channel.setMethodCallHandler(_handleNativeEvent);
  }

  /// Called when the hardware volume keys are pressed while capture is on.
  void Function(String direction)? onVolumeKey;

  /// Async events pushed from Python (connected / connection_lost /
  /// reconnecting / pairing_complete) and forwarded by Kotlin.
  Stream<Map<String, dynamic>> get events => _events.stream;

  Future<void> _handleNativeEvent(MethodCall call) async {
    if (call.method == 'onEvent' && call.arguments is String) {
      try {
        final decoded =
            jsonDecode(call.arguments as String) as Map<String, dynamic>;
        _events.add(decoded);
      } catch (_) {
        // Malformed event — ignore rather than crash the handler.
      }
    } else if (call.method == 'volumeKey' && call.arguments is String) {
      onVolumeKey?.call(call.arguments as String);
    }
  }

  // ------------------------------------------------- shade media card

  Future<bool> isOnHomeWifi(String? deviceHost) async {
    final res = await _invoke('isOnHomeWifi', {'deviceHost': deviceHost});
    return res['ok'] == true;
  }

  Future<Map<String, dynamic>> startMediaService(
    String? lastDevice, {
    String? deviceHost,
    String? haUrl,
    String? haToken,
    String? lampEntity,
  }) =>
      _invoke('startMediaService', {
        'lastDevice': lastDevice,
        'deviceHost': deviceHost,
        'haUrl': haUrl,
        'haToken': haToken,
        'lampEntity': lampEntity,
      });

  Future<void> stopMediaService() => _invoke('stopMediaService');

  Future<void> updateMediaState({
    required bool enabled,
    required bool connected,
    required bool playing,
    required String title,
    required String subtitle,
    required int positionMs,
    required int durationMs,
    String? pictureUrl,
    String? haToken,
    String? lastDevice,
    String? deviceHost,
    String? haUrl,
    String? lampEntity,
  }) =>
      _invoke('updateMediaState', {
        'enabled': enabled,
        'connected': connected,
        'playing': playing,
        'title': title,
        'subtitle': subtitle,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'pictureUrl': pictureUrl,
        'haToken': haToken,
        'lastDevice': lastDevice,
        'deviceHost': deviceHost,
        'haUrl': haUrl,
        'lampEntity': lampEntity,
      });

  /// Ask native to intercept (or release) the hardware volume keys.
  Future<void> setVolumeKeyCapture(bool capture) async {
    try {
      await _invoke('setVolumeKeyCapture', {'capture': capture});
    } catch (_) {
      // Older builds without the handler — in-app buttons still work.
    }
  }

  Future<Map<String, dynamic>> _invoke(String method,
      [Map<String, dynamic>? args]) async {
    final raw = await _channel
        .invokeMethod<Map<dynamic, dynamic>>(method, args ?? const {});
    return raw?.map((k, v) => MapEntry(k.toString(), v)) ??
        const <String, dynamic>{};
  }

  Future<List<AppleTvDevice>> scan({int timeout = 5}) async {
    final res = await _invoke('scan', {'timeout': timeout});
    if (res['ok'] != true) {
      throw AtvException(res['error']?.toString() ?? 'Scan failed');
    }
    return (res['devices'] as List? ?? const [])
        .map((e) => AppleTvDevice.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Starts pairing; the Apple TV will show a PIN on screen.
  /// Returns the response map: `status` == 'pin_required', `protocol` name.
  Future<Map<String, dynamic>> startPairing(String identifier) =>
      _invoke('startPairing', {'identifier': identifier});

  /// Submits the 4-digit PIN shown on the TV. Response `status` is either
  /// 'done' (pairing finished for all protocols) or 'pin_required' again
  /// (another protocol needs its own PIN).
  Future<Map<String, dynamic>> finishPairing(String pin) =>
      _invoke('finishPairing', {'pin': pin});

  Future<Map<String, dynamic>> cancelPairing() => _invoke('cancelPairing');

  Future<Map<String, dynamic>> connect(String identifier) =>
      _invoke('connect', {'identifier': identifier});

  Future<Map<String, dynamic>> disconnect() => _invoke('disconnect');

  Future<bool> hasCredentials(String identifier) async {
    final res = await _invoke('hasCredentials', {'identifier': identifier});
    return res['paired'] == true;
  }

  Future<Map<String, dynamic>> unpair(String identifier) =>
      _invoke('unpair', {'identifier': identifier});

  /// Called when the app returns to the foreground — asks the bridge to
  /// probe the connection and revive it if the OS killed it while the app
  /// was backgrounded. Fire-and-forget.
  Future<void> onForeground() async {
    try {
      await _invoke('onForeground');
    } catch (_) {
      // Never let a revive attempt crash the UI.
    }
  }

  Future<void> sendCommand(String cmd) async {
    final res = await _invoke('sendCommand', {'cmd': cmd});
    if (res['ok'] != true) {
      throw AtvException(res['error']?.toString() ?? 'Command failed');
    }
  }

  Future<void> sendText(String text) async {
    final res = await _invoke('sendText', {'text': text});
    if (res['ok'] != true) {
      throw AtvException(res['error']?.toString() ?? 'Text input failed');
    }
  }

  /// Current app + now-playing info (title, state, position, duration).
  Future<NowPlaying> nowPlaying() async {
    final res = await _invoke('nowPlaying');
    if (res['ok'] != true) {
      throw AtvException(res['error']?.toString() ?? 'Now-playing failed');
    }
    return NowPlaying.fromMap(res);
  }

  /// Absolute seek (seconds) — works where the app reports a timeline.
  Future<void> setPosition(int seconds) async {
    final res = await _invoke('setPosition', {'position': seconds});
    if (res['ok'] != true) {
      throw AtvException(res['error']?.toString() ?? 'Seek failed');
    }
  }

  /// Lists launchable apps installed on the connected Apple TV.
  Future<List<AppleTvApp>> listApps() async {
    final res = await _invoke('listApps');
    if (res['ok'] != true) {
      throw AtvException(res['error']?.toString() ?? 'Could not list apps');
    }
    return (res['apps'] as List? ?? const [])
        .map((e) => AppleTvApp.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Launches an installed app by bundle id.
  Future<void> launchApp(String bundleId) async {
    final res = await _invoke('launchApp', {'bundleId': bundleId});
    if (res['ok'] != true) {
      throw AtvException(res['error']?.toString() ?? 'Could not launch app');
    }
  }
}

class AtvException implements Exception {
  final String message;
  AtvException(this.message);

  @override
  String toString() => message;
}
