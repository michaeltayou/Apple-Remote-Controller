import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/ha_service.dart';
import '../services/lamp_service.dart';

enum LampReachability { unknown, online, offline }

/// State wrapper for the living-room lamp (ESPHome native API, see
/// [LampService]). Adapts the service's ValueListenable-style API to the
/// app's ChangeNotifier pattern — widgets watch this controller.
///
/// The lamp reports nothing back: only the optimistic boolean [isOn] exists,
/// updated by the service immediately after a power command is sent.
class LampController extends ChangeNotifier {
  static const _kHostKey = 'lamp_host';
  static const defaultHost = 'lampe-chambre.local';

  final LampService service;

  /// Shared Home Assistant client (configured via the TV tab settings).
  /// Used to keep the lamp's on/off state in sync with HA's 24/7 view —
  /// catches toggles done from HA itself or automations.
  final HaService ha;
  Timer? _haTimer;
  DateTime _ignoreHaUntil = DateTime.fromMillisecondsSinceEpoch(0);

  LampReachability reachability = LampReachability.unknown;
  String? statusMessage;

  LampController({LampService? service, HaService? ha})
      : service = service ?? LampService(defaultHost),
        ha = ha ?? HaService() {
    this.service.status.addListener(_syncFromService);
    this.service.lampOn.addListener(_syncFromService);
    this.service.lastError.addListener(_syncFromService);
    _init();
    _haTimer =
        Timer.periodic(const Duration(seconds: 5), (_) => _pollHa());
  }

  Future<void> _pollHa() async {
    if (!ha.configured) return;
    // Right after WE send a command, HA briefly reports the old state —
    // don't let the poll undo our own optimistic update.
    if (DateTime.now().isBefore(_ignoreHaUntil)) return;
    final state = await ha.fetchLampState();
    if (state == null) return;
    final on = state == 'on';
    if (service.lampOn.value != on) {
      service.lampOn.value = on; // notifies listeners -> UI updates
    }
  }

  bool get isOn => service.lampOn.value;
  String get host => service.host;

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kHostKey);
    if (saved != null && saved.isNotEmpty) service.configure(host: saved);
    notifyListeners();
    ping();
  }

  void _syncFromService() {
    // IMPORTANT: 'connecting' is transient (every command opens/reuses the
    // session) — it must NOT downgrade reachability, otherwise the volume-
    // key capture flaps off during each round-trip and key presses leak to
    // the phone volume. Only definitive outcomes change the state.
    reachability = switch (service.status.value) {
      LampConnectionStatus.ready => LampReachability.online,
      LampConnectionStatus.error => LampReachability.offline,
      _ => reachability,
    };
    statusMessage = service.lastError.value;
    notifyListeners();
  }

  Future<void> setHost(String host) async {
    service.configure(host: host);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHostKey, service.host);
    reachability = LampReachability.unknown;
    statusMessage = null;
    notifyListeners();
    ping();
  }

  /// Handshake-only reachability check.
  Future<void> ping() async {
    final ok = await service.testConnection();
    reachability = ok ? LampReachability.online : LampReachability.offline;
    statusMessage = ok ? null : 'Lamp unreachable — same Wi-Fi as the lamp?';
    notifyListeners();
  }

  /// Toggles power from the last known (optimistic) state.
  Future<void> power() async {
    HapticFeedback.lightImpact();
    _ignoreHaUntil = DateTime.now().add(const Duration(seconds: 3));
    if (isOn) {
      await service.turnOff();
    } else {
      await service.turnOn();
    }
  }

  Future<void> brightnessUp() => service.brightnessUp();
  Future<void> brightnessDown() => service.brightnessDown();
  Future<void> warmer() => service.kelvinUp();
  Future<void> cooler() => service.kelvinDown();

  // ----------------------------------------------------- hardware volume keys

  DateTime _lastVolKey = DateTime.fromMillisecondsSinceEpoch(0);

  /// Hardware volume key pressed while the Lamp tab is active (routed by the
  /// tab shell): adjusts brightness. Throttled to respect the device's
  /// >= 300 ms press spacing (the service queue enforces the hard limit).
  void handleVolumeKey(String direction) {
    if (reachability != LampReachability.online) return;
    final now = DateTime.now();
    if (now.difference(_lastVolKey) < const Duration(milliseconds: 350)) {
      return;
    }
    _lastVolKey = now;
    if (direction == 'up') {
      brightnessUp();
    } else {
      brightnessDown();
    }
  }

  @override
  void dispose() {
    _haTimer?.cancel();
    service.status.removeListener(_syncFromService);
    service.lampOn.removeListener(_syncFromService);
    service.lastError.removeListener(_syncFromService);
    service.dispose();
    super.dispose();
  }
}
