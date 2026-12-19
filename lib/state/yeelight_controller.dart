import 'dart:async';

import 'package:flutter/material.dart';

import '../services/ha_service.dart';

/// State for the Yeelight color bulb — fully HA-driven: REAL feedback
/// (on/off, brightness, kelvin, rgb, effect) and full control via HA's
/// light services. Polls every 5 s; slider drags are applied locally and
/// sent once on release (poll application pauses while dragging).
class YeelightController extends ChangeNotifier {
  final HaService ha;

  YeelightState? state;
  bool reachable = false;

  /// Local slider values while dragging (null = follow polled state).
  double? dragBrightness;
  double? dragKelvin;

  Timer? _timer;
  DateTime _ignorePollUntil = DateTime.fromMillisecondsSinceEpoch(0);

  YeelightController({required this.ha}) {
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
    _poll();
  }

  bool get isOn => state?.isOn ?? false;

  int get brightness =>
      (dragBrightness ?? (state?.brightness ?? 128).toDouble()).round();
  int get kelvin =>
      (dragKelvin ?? (state?.kelvin ?? 4000).toDouble()).round();
  List<int> get rgb => state?.rgb ?? const [255, 255, 255];
  String? get effect => state?.effect;
  List<String> get effects => state?.effects ?? const [];

  /// Manual refresh (app-bar button).
  Future<void> refresh() => _poll(force: true);

  Future<void> _poll({bool force = false}) async {
    if (!ha.configured) return;
    if (!force && DateTime.now().isBefore(_ignorePollUntil)) return;
    if (dragBrightness != null || dragKelvin != null) return;
    final s = await ha.fetchYeelight();
    if (s == null) {
      if (reachable) {
        reachable = false;
        notifyListeners();
      }
      return;
    }
    reachable = true;
    state = s;
    notifyListeners();
  }

  Future<void> _send({
    bool? on,
    int? brightness,
    int? kelvin,
    List<int>? rgb,
    String? effect,
  }) async {
    _ignorePollUntil = DateTime.now().add(const Duration(seconds: 2));
    final ok = await ha.yeelightCommand(
      on: on,
      brightness: brightness,
      kelvin: kelvin,
      rgb: rgb,
      effect: effect,
    );
    if (ok) {
      // Optimistic local state so the UI reacts instantly.
      final s = state;
      if (s != null) {
        state = YeelightState(
          isOn: on ?? (brightness != null || kelvin != null || rgb != null || effect != null ? true : s.isOn),
          brightness: brightness ?? s.brightness,
          kelvin: kelvin ?? s.kelvin,
          rgb: rgb ?? s.rgb,
          colorMode: rgb != null
              ? 'rgb'
              : kelvin != null
                  ? 'color_temp'
                  : s.colorMode,
          effect: effect ?? (rgb != null || kelvin != null ? null : s.effect),
          effects: s.effects,
        );
      }
      reachable = true;
    } else {
      reachable = false;
    }
    notifyListeners();
    // Re-sync with the truth shortly after.
    Future.delayed(const Duration(seconds: 2), _poll);
  }

  Future<void> togglePower() => _send(on: !isOn);

  void onBrightnessChanged(double v) {
    dragBrightness = v;
    notifyListeners();
  }

  Future<void> onBrightnessEnd(double v) async {
    dragBrightness = null;
    await _send(brightness: v.round().clamp(1, 255));
  }

  void onKelvinChanged(double v) {
    dragKelvin = v;
    notifyListeners();
  }

  Future<void> onKelvinEnd(double v) async {
    dragKelvin = null;
    await _send(kelvin: v.round().clamp(1700, 6500));
  }

  Future<void> setRgb(List<int> rgb) => _send(rgb: rgb);

  Future<void> setEffect(String effect) => _send(effect: effect);

  /// Clear an active effect by returning to warm-white color-temp mode.
  Future<void> clearEffect() => _send(kelvin: 4000);

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
