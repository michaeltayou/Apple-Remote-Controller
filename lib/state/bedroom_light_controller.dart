import 'dart:async';

import 'package:flutter/material.dart';

import '../services/ha_service.dart';

/// Home Assistant backed controller for the bedroom Lexman bulb.
class BedroomLightController extends ChangeNotifier {
  final HaService ha;

  YeelightState? state;
  bool reachable = false;
  double? dragBrightness;
  double? dragKelvin;

  Timer? _timer;
  DateTime _ignorePollUntil = DateTime.fromMillisecondsSinceEpoch(0);

  BedroomLightController({required this.ha}) {
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _poll());
    _poll();
  }

  bool get isOn => state?.isOn ?? false;
  int get brightness =>
      (dragBrightness ?? (state?.brightness ?? 150).toDouble()).round();
  int get kelvin => (dragKelvin ?? (state?.kelvin ?? 4000).toDouble()).round();
  String? get effect => state?.effect;
  List<String> get effects => state?.effects ?? const [];
  List<int> get rgb => state?.rgb ?? const [255, 255, 255];

  Future<void> refresh() => _poll(force: true);

  Future<void> _poll({bool force = false}) async {
    if (!ha.configured) return;
    if (!force && DateTime.now().isBefore(_ignorePollUntil)) return;
    if (dragBrightness != null || dragKelvin != null) return;
    final next = await ha.fetchLight(ha.bedroomLightEntityId);
    if (next == null) {
      if (reachable) {
        reachable = false;
        notifyListeners();
      }
      return;
    }
    state = next;
    reachable = true;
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
    final ok = await ha.lightCommand(
      ha.bedroomLightEntityId,
      on: on,
      brightness: brightness,
      kelvin: kelvin,
      rgb: rgb,
      effect: effect,
    );
    if (ok) {
      final old = state;
      if (old != null) {
        state = YeelightState(
          isOn: on ??
              (brightness != null ||
                      kelvin != null ||
                      rgb != null ||
                      effect != null
                  ? true
                  : old.isOn),
          brightness: brightness ?? old.brightness,
          kelvin: kelvin ?? old.kelvin,
          rgb: rgb ?? old.rgb,
          colorMode: rgb != null
              ? 'hs'
              : kelvin != null
                  ? 'color_temp'
                  : old.colorMode,
          effect: effect ?? (rgb != null || kelvin != null ? null : old.effect),
          effects: old.effects,
        );
      }
      reachable = true;
    } else {
      reachable = false;
    }
    notifyListeners();
    Future.delayed(const Duration(seconds: 2), _poll);
  }

  Future<void> togglePower() => _send(on: !isOn);

  /// Apply a mood preset — plain Zigbee commands (brightness + kelvin +
  /// RGB and/or the bulb's colorloop effect), no per-device scenes.
  Future<void> applyPreset({
    int? brightness,
    int? kelvin,
    List<int>? rgb,
    String? effect,
  }) =>
      _send(brightness: brightness, kelvin: kelvin, rgb: rgb, effect: effect);

  void onBrightnessChanged(double value) {
    dragBrightness = value;
    notifyListeners();
  }

  Future<void> onBrightnessEnd(double value) async {
    dragBrightness = null;
    await _send(brightness: value.round().clamp(1, 255));
  }

  void onKelvinChanged(double value) {
    dragKelvin = value;
    notifyListeners();
  }

  Future<void> onKelvinEnd(double value) async {
    dragKelvin = null;
    await _send(kelvin: value.round().clamp(2700, 6500));
  }

  Future<void> setRgb(List<int> value) => _send(rgb: value);
  Future<void> setEffect(String value) => _send(effect: value);

  Future<void> brightnessStep(int direction) =>
      _send(brightness: (brightness + direction * 18).clamp(1, 255));

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
