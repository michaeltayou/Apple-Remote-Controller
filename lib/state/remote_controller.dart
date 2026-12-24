import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/apple_tv_app.dart';
import '../models/apple_tv_device.dart';
import '../models/now_playing.dart';
import '../services/atv_service.dart';
import '../services/ha_service.dart';

enum AtvStatus { initial, scanning, idle, pairing, connecting, connected }

class RemoteController extends ChangeNotifier {
  static const _kLastDeviceKey = 'last_apple_tv_identifier';
  static const _kLastDeviceHostKey = 'last_apple_tv_host';
  static const _kPowerStateKey = 'apple_tv_power_state';

  final AtvService service;

  AtvStatus status = AtvStatus.initial;
  String? statusMessage;
  List<AppleTvDevice> devices = [];
  AppleTvDevice? selectedDevice;
  AppleTvDevice? connectedDevice;

  /// Tracked power state of the connected Apple TV: 'on' / 'off' / null
  /// (unknown). pyatv cannot poll power state on newer tvOS, so we track the
  /// last known state ourselves (protocol events + our own commands).
  String? powerState;

  StreamSubscription<Map<String, dynamic>>? _eventSub;

  RemoteController({AtvService? service}) : service = service ?? AtvService() {
    _eventSub = this.service.events.listen(_handleEvent);
    this.service.onVolumeKey = handleVolumeKey;
    _init();
  }

  // ----------------------------------------------------- hardware volume keys

  DateTime _lastVolKey = DateTime.fromMillisecondsSinceEpoch(0);

  /// Hardware volume key pressed while the TV tab is active (routed by the
  /// tab shell). Throttled — key auto-repeat fires very fast.
  void handleVolumeKey(String direction) {
    if (status != AtvStatus.connected) return;
    final now = DateTime.now();
    if (now.difference(_lastVolKey) < const Duration(milliseconds: 120)) {
      return;
    }
    _lastVolKey = now;
    sendCommand(direction == 'up' ? 'volume_up' : 'volume_down');
  }

  // ------------------------------------------------------------------ init

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    powerState = prefs.getString(_kPowerStateKey);
    mediaShadeEnabled = prefs.getBool(_kMediaShadeKey) ?? false;
    await _loadHaConfig();
    await _requestPermissions();
    if (mediaShadeEnabled) {
      try {
        final lastId = prefs.getString(_kLastDeviceKey);
        final lastHost = prefs.getString(_kLastDeviceHostKey);
        if (await Permission.notification.isGranted &&
            await service.isOnHomeWifi(lastHost)) {
          await service.startMediaService(
            lastId,
            deviceHost: lastHost,
            haUrl: ha.baseUrl,
            haToken: ha.configured ? ha.token : null,
            lampEntity: ha.lampEntityId,
          );
        }
      } catch (_) {}
    }
    // Scan first: pyatv needs a fresh scan config (services/ports) to
    // connect; the credential storage only supplies the credentials.
    await scan();
    // Automatic reconnect to the last paired Apple TV on app launch.
    final last = prefs.getString(_kLastDeviceKey);
    if (last != null &&
        last.isNotEmpty &&
        devices.any((d) => d.identifier == last)) {
      await connectTo(last);
      return;
    }
    // Only one Apple TV on the network and it's already paired:
    // connect right away, no need to tap.
    if (devices.length == 1 && await hasCredentials(devices.first.identifier)) {
      await connectTo(devices.first.identifier);
    }
  }

  Future<void> _requestPermissions() async {
    try {
      // Runtime permission required on Android 13+ (API 33) for Wi-Fi
      // discovery. Internet/change-multicast-state are install-time grants.
      await Permission.nearbyWifiDevices.request();
    } catch (_) {
      // permission_handler missing a mapping shouldn't block scanning.
    }
  }

  // ------------------------------------------------------------------ scan

  Future<void> scan() async {
    status = AtvStatus.scanning;
    statusMessage = 'Scanning for Apple TVs on this network…';
    notifyListeners();
    try {
      devices = await service.scan();
      status = AtvStatus.idle;
      statusMessage = devices.isEmpty
          ? 'No Apple TVs found. Make sure your phone and Apple TV are on the same Wi-Fi.'
          : null;
    } catch (e) {
      status = AtvStatus.idle;
      statusMessage = 'Scan failed: $e';
    }
    notifyListeners();
  }

  // --------------------------------------------------------------- pairing

  /// Full pairing flow. The Apple TV shows a 4-digit PIN on the TV screen;
  /// [promptPin] must return the PIN the user typed (or null to cancel).
  /// Handles multi-protocol pairing (AirPlay, then Companion) transparently.
  Future<bool> pairAndConnect(
    AppleTvDevice device,
    Future<String?> Function(String protocol) promptPin,
  ) async {
    selectedDevice = device;
    status = AtvStatus.pairing;
    statusMessage = 'Connecting to ${device.name}…';
    notifyListeners();

    try {
      var result = await service.startPairing(device.identifier);
      while (result['ok'] == true && result['status'] == 'pin_required') {
        final protocol = result['protocol']?.toString() ?? 'AirPlay';
        final pin = await promptPin(protocol);
        if (pin == null) {
          await service.cancelPairing();
          status = AtvStatus.idle;
          statusMessage = 'Pairing cancelled.';
          notifyListeners();
          return false;
        }
        result = await service.finishPairing(pin);
        if (result['ok'] != true) break;
      }

      if (result['ok'] != true) {
        status = AtvStatus.idle;
        statusMessage = 'Pairing failed: ${result['error'] ?? 'unknown error'}';
        notifyListeners();
        return false;
      }

      return connectTo(device.identifier);
    } catch (e) {
      await service.cancelPairing();
      status = AtvStatus.idle;
      statusMessage = 'Pairing failed: $e';
      notifyListeners();
      return false;
    }
  }

  // -------------------------------------------------------------- connect

  Future<bool> connectTo(String identifier) async {
    status = AtvStatus.connecting;
    statusMessage = 'Connecting…';
    notifyListeners();
    try {
      final res = await service.connect(identifier);
      if (res['ok'] != true) {
        throw AtvException(res['error']?.toString() ?? 'Connect failed');
      }
      connectedDevice = devices.firstWhere(
        (d) => d.identifier == identifier,
        orElse: () => AppleTvDevice(
          identifier: identifier,
          name: res['name']?.toString() ?? 'Apple TV',
          address: identifier,
          model: 'Unknown',
          os: 'Unknown',
        ),
      );
      status = AtvStatus.connected;
      statusMessage = null;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kLastDeviceKey, identifier);
      await prefs.setString(
          _kLastDeviceHostKey, connectedDevice?.address ?? '');
      // Prefer the state reported by the bridge; keep our tracked value if
      // the bridge couldn't determine it.
      powerState = _normalizePowerState(res['powerState']) ?? powerState;
      await prefs.setString(_kPowerStateKey, powerState ?? 'on');
      _startNowPlayingPolling();
      // Real power state arrives via the TVSystemStatus event momentarily.
    } catch (e) {
      status = AtvStatus.idle;
      statusMessage = 'Could not connect: $e';
    }
    notifyListeners();
    return status == AtvStatus.connected;
  }

  Future<bool> hasCredentials(String identifier) =>
      service.hasCredentials(identifier);

  /// App returned to the foreground — nudge the bridge to check/revive the
  /// connection (Android freezes background apps and their sockets).
  Future<void> notifyForeground() async {
    await service.onForeground();
    if (mediaShadeEnabled) {
      try {
        await service.startMediaService(
          connectedDevice?.identifier,
          deviceHost: _mediaDeviceHost,
          haUrl: ha.baseUrl,
          haToken: ha.configured ? ha.token : null,
          lampEntity: ha.lampEntityId,
        );
        await _syncMediaShade(force: true);
      } catch (_) {}
    }
  }

  /// Disconnect and return to the scanner (switch device).
  Future<void> switchDevice() async {
    await service.disconnect();
    connectedDevice = null;
    status = AtvStatus.idle;
    statusMessage = null;
    notifyListeners();
    await scan();
  }

  /// Forget credentials (unpair) and return to the scanner.
  Future<void> unpairCurrent() async {
    final id = connectedDevice?.identifier;
    if (id != null) {
      await service.unpair(id);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kLastDeviceKey);
    await switchDevice();
  }

  // -------------------------------------------------------------- commands

  Future<void> sendCommand(String cmd) async {
    try {
      await service.sendCommand(cmd);
      if (cmd == 'power_off') await _setPowerState('off');
      if (cmd == 'power_on') await _setPowerState('on');
      // A successful command proves the link is fine — clear any stale
      // error that was left showing in the header.
      if (statusMessage != null) {
        statusMessage = null;
        notifyListeners();
      }
    } catch (e) {
      statusMessage = e.toString();
      notifyListeners();
    }
  }

  Future<void> _setPowerState(String state) async {
    powerState = state;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPowerStateKey, state);
  }

  static String? _normalizePowerState(dynamic raw) {
    if (raw == null) return null;
    switch (raw.toString().toLowerCase()) {
      case 'on':
      case 'idle':
        return 'on';
      case 'off':
        return 'off';
      default:
        return null;
    }
  }

  Future<void> sendText(String text) async {
    try {
      await service.sendText(text);
    } catch (e) {
      statusMessage = e.toString();
      notifyListeners();
    }
  }

  // ------------------------------------------------------------------- apps

  Future<List<AppleTvApp>> listApps() => service.listApps();

  Future<void> launchApp(AppleTvApp app) async {
    try {
      await service.launchApp(app.bundleId);
    } catch (e) {
      statusMessage = e.toString();
      notifyListeners();
    }
  }

  /// Launch attempt that reports success/failure without touching
  /// statusMessage — used by app detection (the TV answers differently for
  /// installed vs missing apps, so this doubles as an installed-app probe).
  Future<bool> tryLaunch(String bundleId) async {
    try {
      await service.launchApp(bundleId);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------- events

  /// Whether the user is in a remote session (connected to a device, or
  /// waiting for it to come back). Drives which screen is shown — the remote
  /// screen stays put through reconnects; only an explicit disconnect or
  /// device switch ends the session.
  bool get hasSession => connectedDevice != null;

  // ------------------------------------------------------ shade media card

  /// Spotify-style media card in Android's notification shade (native
  /// foreground MediaSession service). Persisted per install.
  bool mediaShadeEnabled = false;

  /// Why enabling the card failed: 'permission_denied' or 'not_home_wifi'.
  String? mediaShadeError;
  static const _kMediaShadeKey = 'media_shade_enabled';
  String? _lastShadeSignature;
  DateTime _lastShadeSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastWifiCheckAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _homeWifiOk = true;

  String? get _mediaDeviceHost {
    final addr = connectedDevice?.address;
    if (addr != null && addr.isNotEmpty) return addr;
    final haUri = Uri.tryParse(ha.baseUrl);
    return haUri?.host;
  }

  Future<bool> setMediaShadeEnabled(bool enable) async {
    mediaShadeError = null;
    if (enable) {
      // Android 13+ runtime notification permission for the shade card.
      try {
        final status = await Permission.notification.request();
        if (!status.isGranted) {
          mediaShadeError = 'permission_denied';
          return false;
        }
      } catch (_) {}
      try {
        if (!await service.isOnHomeWifi(_mediaDeviceHost)) {
          mediaShadeError = 'not_home_wifi';
          return false;
        }
      } catch (_) {}
    }
    mediaShadeEnabled = enable;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kMediaShadeKey, enable);
    if (enable) {
      await service.startMediaService(
        connectedDevice?.identifier,
        deviceHost: _mediaDeviceHost,
        haUrl: ha.baseUrl,
        haToken: ha.configured ? ha.token : null,
        lampEntity: ha.lampEntityId,
      );
      await _syncMediaShade(force: true);
    } else {
      await service.stopMediaService();
    }
    notifyListeners();
    return true;
  }

  Future<void> _syncMediaShade({bool force = false}) async {
    if (!mediaShadeEnabled) return;
    final now = DateTime.now();
    if (force ||
        now.difference(_lastWifiCheckAt) > const Duration(seconds: 15)) {
      _lastWifiCheckAt = now;
      try {
        _homeWifiOk = await service.isOnHomeWifi(_mediaDeviceHost);
      } catch (_) {}
    }
    if (!_homeWifiOk) return;

    final np = nowPlaying;
    final connected = status == AtvStatus.connected;
    final playing = np?.isPlaying ?? false;
    final title = np?.title ?? connectedDevice?.name ?? 'Apple TV Remote';
    final subtitle = np?.subtitle ?? np?.appName ?? 'Not playing';
    final positionMs = (np?.position ?? 0) * 1000;
    final durationMs = (np?.totalTime ?? 0) * 1000;
    // Push on any state/metadata change (or a >4 s seek), plus a 15 s keepalive.
    final signature = '$connected|$playing|$title|$subtitle|${np?.pictureUrl}|'
        '${(positionMs / 4000).round()}|$durationMs';
    if (!force &&
        signature == _lastShadeSignature &&
        now.difference(_lastShadeSentAt) < const Duration(seconds: 15)) {
      return;
    }
    _lastShadeSignature = signature;
    _lastShadeSentAt = now;
    try {
      await service.updateMediaState(
        enabled: true,
        connected: connected,
        playing: playing,
        title: title,
        subtitle: subtitle,
        positionMs: positionMs,
        durationMs: durationMs,
        pictureUrl: np?.pictureUrl,
        haToken: ha.configured ? ha.token : null,
        lastDevice: connectedDevice?.identifier,
        deviceHost: _mediaDeviceHost,
      );
    } catch (_) {}
  }

  // ------------------------------------------------------------ Home Assistant

  /// Optional HA integration: an always-on source of truth for power state,
  /// the current app (hidden by tvOS 27), the switchable app list and
  /// now-playing metadata. Config lives on the phone only (never in git).
  final HaService ha = HaService();
  bool _haActive = false;
  Timer? _haTimer;
  List<String> haSourceList = const [];

  static const _kHaUrlKey = 'ha_base_url';
  static const _kHaTokenKey = 'ha_token';
  static const _kHaEntityKey = 'ha_entity_id';
  static const _kHaLampEntityKey = 'ha_lamp_entity_id';
  static const _kHaYeelightKey = 'ha_yeelight_entity_id';
  static const _kHaBedroomLightKey = 'ha_bedroom_light_entity_id';

  bool get haConfigured => ha.configured;
  bool get haActive => _haActive;

  Future<void> _loadHaConfig() async {
    final prefs = await SharedPreferences.getInstance();
    // Keep the built-in URL/entity defaults when nothing was saved yet.
    ha.baseUrl = prefs.getString(_kHaUrlKey) ?? ha.baseUrl;
    ha.token = prefs.getString(_kHaTokenKey) ?? ha.token;
    ha.entityId = prefs.getString(_kHaEntityKey) ?? ha.entityId;
    ha.lampEntityId = prefs.getString(_kHaLampEntityKey) ?? ha.lampEntityId;
    ha.yeelightEntityId =
        prefs.getString(_kHaYeelightKey) ?? ha.yeelightEntityId;
    ha.bedroomLightEntityId =
        prefs.getString(_kHaBedroomLightKey) ?? ha.bedroomLightEntityId;
    // First launch with a seeded config: persist it so later builds (with
    // empty defaults) keep working from private storage.
    if (ha.configured && prefs.getString(_kHaTokenKey) == null) {
      await prefs.setString(_kHaUrlKey, ha.baseUrl);
      await prefs.setString(_kHaTokenKey, ha.token);
      await prefs.setString(_kHaEntityKey, ha.entityId);
      await prefs.setString(_kHaLampEntityKey, ha.lampEntityId);
      await prefs.setString(_kHaYeelightKey, ha.yeelightEntityId);
      await prefs.setString(_kHaBedroomLightKey, ha.bedroomLightEntityId);
    }
    if (ha.configured) _startHaPolling();
  }

  Future<void> setHaConfig({
    required String baseUrl,
    required String token,
    required String entityId,
    String? lampEntityId,
    String? yeelightEntityId,
    String? bedroomLightEntityId,
  }) async {
    var url = baseUrl.trim();
    if (url.isNotEmpty && !url.startsWith('http')) url = 'http://$url';
    if (url.endsWith('/')) url = url.substring(0, url.length - 1);
    ha.baseUrl = url;
    ha.token = token.trim();
    ha.entityId = entityId.trim();
    if (lampEntityId != null) ha.lampEntityId = lampEntityId.trim();
    if (yeelightEntityId != null) ha.yeelightEntityId = yeelightEntityId.trim();
    if (bedroomLightEntityId != null) {
      ha.bedroomLightEntityId = bedroomLightEntityId.trim();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHaUrlKey, ha.baseUrl);
    await prefs.setString(_kHaTokenKey, ha.token);
    await prefs.setString(_kHaEntityKey, ha.entityId);
    await prefs.setString(_kHaLampEntityKey, ha.lampEntityId);
    await prefs.setString(_kHaYeelightKey, ha.yeelightEntityId);
    await prefs.setString(_kHaBedroomLightKey, ha.bedroomLightEntityId);
    _haTimer?.cancel();
    _haTimer = null;
    _haActive = false;
    if (ha.configured) _startHaPolling();
    notifyListeners();
  }

  void _startHaPolling() {
    _haTimer?.cancel();
    _pollHa();
    _haTimer = Timer.periodic(const Duration(seconds: 5), (_) => _pollHa());
  }

  Future<void> _pollHa() async {
    final state = await ha.fetchState();
    if (state == null) {
      if (_haActive) {
        _haActive = false;
        notifyListeners();
      }
      return;
    }
    _haActive = true;
    haSourceList = state.sourceList;

    // Power truth from HA (it watches the TV 24/7).
    final power = state.isOff ? 'off' : 'on';
    if (powerState != power) {
      await _setPowerState(power);
    }

    // Rich now-playing from HA (includes the current app name).
    if (!seekDragActive) {
      nowPlaying = NowPlaying(
        appName: state.appName,
        appBundleId: state.appId,
        title: state.title,
        artist: state.artist,
        state: switch (state.state) {
          'playing' => 'Playing',
          'paused' => 'Paused',
          'idle' => 'Idle',
          'off' || 'standby' => 'Off',
          _ => state.state,
        },
        position: state.position?.round(),
        totalTime: state.duration?.round(),
        pictureUrl: state.picturePath != null
            ? ha.pictureUrl(state.picturePath!)
            : null,
      );
    }
    notifyListeners();
    _syncMediaShade();
  }

  /// Launch an app by its HA source name (works for every app HA lists).
  Future<bool> haLaunchApp(String sourceName) => ha.selectSource(sourceName);

  /// Headers for loading HA media-proxy artwork.
  Map<String, String> get haAuthHeaders => ha.authHeaders;

  // ------------------------------------------------------------ now playing

  NowPlaying? nowPlaying;
  Timer? _nowPlayingTimer;

  void _startNowPlayingPolling() {
    _nowPlayingTimer?.cancel();
    _fetchNowPlaying();
    _nowPlayingTimer =
        Timer.periodic(const Duration(seconds: 4), (_) => _fetchNowPlaying());
  }

  void _stopNowPlayingPolling() {
    _nowPlayingTimer?.cancel();
    _nowPlayingTimer = null;
    nowPlaying = null;
  }

  Future<void> _fetchNowPlaying() async {
    if (status != AtvStatus.connected) return;
    if (_haActive) return; // HA is the richer source while reachable
    try {
      final info = await service.nowPlaying();
      // Don't clobber while the user is dragging the seek slider.
      if (!seekDragActive) {
        nowPlaying = info;
        notifyListeners();
        _syncMediaShade();
      }
    } catch (_) {
      // Metadata hiccup — keep the last known info.
    }
  }

  /// True while the user drags the timeline slider (poll updates paused).
  bool seekDragActive = false;

  Future<void> seekTo(int seconds) async {
    try {
      await service.setPosition(seconds);
      // Refresh soon so the slider snaps to the real new position.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await _fetchNowPlaying();
    } catch (e) {
      statusMessage = e.toString();
      notifyListeners();
    }
  }

  void _handleEvent(Map<String, dynamic> event) {
    switch (event['type']) {
      case 'connected':
        status = AtvStatus.connected;
        statusMessage = null;
        notifyListeners();
        _startNowPlayingPolling();
        // Do NOT assume on: the TV pushes its REAL power state right after
        // connecting (TVSystemStatus event) — that event is the truth.
        break;
      case 'connection_lost':
        // Stay on the remote screen; show an in-place reconnect overlay.
        status = AtvStatus.connecting;
        statusMessage =
            'Connection lost — reconnecting to ${connectedDevice?.name ?? 'Apple TV'}…';
        notifyListeners();
        // tvOS drops the Companion link when the TV sleeps — the most common
        // reason for a lost connection is the TV turning off (HA works the
        // same way). A reconnect flips it back to on.
        _setPowerState('off');
        break;
      case 'reconnecting':
        status = AtvStatus.connecting;
        statusMessage = 'Reconnecting to ${event['device'] ?? 'Apple TV'}…';
        notifyListeners();
        break;
      case 'disconnected':
        connectedDevice = null;
        status = AtvStatus.idle;
        statusMessage = null;
        _stopNowPlayingPolling();
        notifyListeners();
        break;
      case 'power_state':
        final normalized = _normalizePowerState(event['state']);
        if (normalized != null) _setPowerState(normalized);
        break;
    }
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _nowPlayingTimer?.cancel();
    _haTimer?.cancel();
    super.dispose();
  }
}
