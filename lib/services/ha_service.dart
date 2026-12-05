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

class HaService {
  String baseUrl;
  String token;
  String entityId;
  String lampEntityId;

  // URL + entities pre-filled for this household (not secrets); the token
  // is entered once in the app and stored on the phone only.
  HaService({
    this.baseUrl = 'http://192.168.1.60:8123',
    this.token = '',
    this.entityId = 'media_player.sejour_sejour',
    this.lampEntityId = 'switch.salon_lampe_chambre_lampe',
  });

  bool get configured =>
      baseUrl.isNotEmpty && token.isNotEmpty && entityId.isNotEmpty;

  Map<String, String> get authHeaders => {'Authorization': 'Bearer $token'};

  String pictureUrl(String path) =>
      path.startsWith('http') ? path : '$baseUrl$path';

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 4);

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
