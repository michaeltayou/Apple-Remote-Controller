import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Minimal Home Assistant REST client for the Apple TV entity.
///
/// HA (always-on, e.g. on a Raspberry Pi) tracks what tvOS 27 hides from
/// direct clients: real power state, the CURRENT APP (app_name/app_id), the
/// switchable app list (source_list), now-playing metadata and cover art.
/// One GET per poll, one POST to launch an app — no SDK.
class HaTvState {
  final String state; // playing / paused / idle / on / off / standby
  final String? appName;
  final String? appId;
  final String? title;
  final String? artist;
  final double? position;
  final double? duration;
  final double? volumeLevel;
  final List<String> sourceList;
  final String? picturePath; // relative, e.g. /api/media_player_proxy/...

  const HaTvState({
    required this.state,
    this.appName,
    this.appId,
    this.title,
    this.artist,
    this.position,
    this.duration,
    this.volumeLevel,
    this.sourceList = const [],
    this.picturePath,
  });

  bool get isOff => state == 'off' || state == 'standby';
}

/// Yeelight color bulb state (all REAL feedback, unlike the ESPHome lamp).
class YeelightState {
  final bool isOn;
  final int? brightness; // 0-255
  final int? kelvin; // 1700-6500
  final List<int>? rgb;
  final String? colorMode; // color_temp / hs / rgb
  final String? effect;
  final List<String> effects;

  const YeelightState({
    required this.isOn,
    this.brightness,
    this.kelvin,
    this.rgb,
    this.colorMode,
    this.effect,
    this.effects = const [],
  });
}

class HaService {
  String baseUrl;
  String token;
  String entityId;
  String lampEntityId;
  String yeelightEntityId;
  String bedroomLightEntityId;

  // URL + entities pre-filled for this household (not secrets); the token
  // is entered once in the app and stored on the phone only.
  HaService({
    this.baseUrl = 'http://192.168.1.60:8123',
    this.token = '',
    this.entityId = 'media_player.sejour_sejour',
    this.lampEntityId = 'switch.salon_lampe_chambre_lampe',
    this.yeelightEntityId = 'light.yeelight_color_0x53646ee',
    this.bedroomLightEntityId = 'light.lexman_bulb',
  });

  bool get configured =>
      baseUrl.isNotEmpty && token.isNotEmpty && entityId.isNotEmpty;

  Map<String, String> get authHeaders => {'Authorization': 'Bearer $token'};

  String pictureUrl(String path) =>
      path.startsWith('http') ? path : '$baseUrl$path';

  HttpClient _client() =>
      HttpClient()..connectionTimeout = const Duration(seconds: 4);

  /// GET /api/states/<entity> -> parsed TV state, or null on any failure.
  Future<HaTvState?> fetchState() async {
    if (!configured) return null;
    final client = _client();
    try {
      final req = await client
          .getUrl(Uri.parse('$baseUrl/api/states/$entityId'))
          .timeout(const Duration(seconds: 5));
      req.headers.set('Authorization', 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return null; // 401 = bad token
      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final attrs = (json['attributes'] as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      return HaTvState(
        state: json['state']?.toString() ?? 'unknown',
        appName: attrs['app_name']?.toString(),
        appId: attrs['app_id']?.toString(),
        title: attrs['media_title']?.toString(),
        artist: attrs['media_artist']?.toString(),
        position: (attrs['media_position'] as num?)?.toDouble(),
        duration: (attrs['media_duration'] as num?)?.toDouble(),
        volumeLevel: (attrs['volume_level'] as num?)?.toDouble(),
        sourceList: (attrs['source_list'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        picturePath: attrs['entity_picture']?.toString(),
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Lamp switch state from HA: 'on' / 'off' (optimistic in HA — it is the
  /// last command sent, since the lamp hardware reports nothing back), or
  /// null when unreachable/not configured.
  Future<String?> fetchLampState() async {
    if (!configured || lampEntityId.isEmpty) return null;
    final client = _client();
    try {
      final req = await client
          .getUrl(Uri.parse('$baseUrl/api/states/$lampEntityId'))
          .timeout(const Duration(seconds: 5));
      req.headers.set('Authorization', 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(await res.transform(utf8.decoder).join())
          as Map<String, dynamic>;
      final state = json['state']?.toString();
      return (state == 'on' || state == 'off') ? state : null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Yeelight color bulb state (real feedback: brightness/kelvin/rgb/effect).
  Future<YeelightState?> fetchYeelight() => fetchLight(yeelightEntityId);

  /// State for any Home Assistant light entity.
  Future<YeelightState?> fetchLight(String lightEntityId) async {
    if (!configured || lightEntityId.isEmpty) return null;
    final client = _client();
    try {
      final req = await client
          .getUrl(Uri.parse('$baseUrl/api/states/$lightEntityId'))
          .timeout(const Duration(seconds: 5));
      req.headers.set('Authorization', 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(await res.transform(utf8.decoder).join())
          as Map<String, dynamic>;
      final attrs = (json['attributes'] as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      final rgbRaw = attrs['rgb_color'] as List?;
      return YeelightState(
        isOn: json['state']?.toString() == 'on',
        brightness: (attrs['brightness'] as num?)?.round(),
        kelvin: (attrs['color_temp_kelvin'] as num?)?.round(),
        rgb: rgbRaw?.map((e) => (e as num).round()).toList(),
        colorMode: attrs['color_mode']?.toString(),
        effect: attrs['effect']?.toString(),
        effects: (attrs['effect_list'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Full Yeelight control: POST light/turn_on|off with any combination of
  /// brightness (0-255), kelvin (1700-6500), rgb and effect.
  Future<bool> yeelightCommand({
    bool? on,
    int? brightness,
    int? kelvin,
    List<int>? rgb,
    String? effect,
  }) =>
      lightCommand(
        yeelightEntityId,
        on: on,
        brightness: brightness,
        kelvin: kelvin,
        rgb: rgb,
        effect: effect,
      );

  /// Send a light command to a selected Home Assistant entity.
  Future<bool> lightCommand(
    String lightEntityId, {
    bool? on,
    int? brightness,
    int? kelvin,
    List<int>? rgb,
    String? effect,
  }) async {
    if (!configured || lightEntityId.isEmpty) return false;
    final service = (on == false) ? 'turn_off' : 'turn_on';
    final body = <String, dynamic>{'entity_id': lightEntityId};
    if (brightness != null) body['brightness'] = brightness;
    if (kelvin != null) body['color_temp_kelvin'] = kelvin;
    if (rgb != null) body['rgb_color'] = rgb;
    if (effect != null) body['effect'] = effect;
    final client = _client();
    try {
      final req = await client
          .postUrl(Uri.parse('$baseUrl/api/services/light/$service'))
          .timeout(const Duration(seconds: 5));
      req.headers.set('Authorization', 'Bearer $token');
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final res = await req.close().timeout(const Duration(seconds: 6));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  /// Launch an app on the TV by its HA source name
  /// (POST /api/services/media_player/select_source).
  Future<bool> selectSource(String source) async {
    if (!configured) return false;
    final client = _client();
    try {
      final req = await client
          .postUrl(
              Uri.parse('$baseUrl/api/services/media_player/select_source'))
          .timeout(const Duration(seconds: 5));
      req.headers.set('Authorization', 'Bearer $token');
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'entity_id': entityId, 'source': source}));
      final res = await req.close().timeout(const Duration(seconds: 8));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }
}
