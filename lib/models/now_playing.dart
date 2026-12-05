/// Now-playing info from the Apple TV (current app + media + position).
class NowPlaying {
  final String? appName;
  final String? appBundleId;
  final String? title;
  final String? artist;
  final String? album;
  final String? showName;
  final String? state; // Playing / Paused / Idle / Loading ...
  final int? position; // seconds
  final int? totalTime; // seconds
  final String? pictureUrl; // cover art (Home Assistant media proxy)

  const NowPlaying({
    this.appName,
    this.appBundleId,
    this.title,
    this.artist,
    this.album,
    this.showName,
    this.state,
    this.position,
    this.totalTime,
    this.pictureUrl,
  });

  factory NowPlaying.fromMap(Map<String, dynamic> map) => NowPlaying(
        appName: map['appName']?.toString(),
        appBundleId: map['appBundleId']?.toString(),
        title: map['title']?.toString(),
        artist: map['artist']?.toString(),
        album: map['album']?.toString(),
        showName: map['showName']?.toString(),
        state: map['state']?.toString(),
        position: int.tryParse(map['position']?.toString() ?? ''),
        totalTime: int.tryParse(map['totalTime']?.toString() ?? ''),
      );

  bool get isPlaying => state == 'Playing';
  bool get hasTimeline =>
      position != null && totalTime != null && (totalTime ?? 0) > 0;

  /// Secondary line: show/artist/album, whichever exists.
  String? get subtitle {
    final parts = [showName, artist, album]
        .whereType<String>()
        .where((s) => s.isNotEmpty && s != title)
        .toSet()
        .toList();
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static String formatSeconds(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }
}
