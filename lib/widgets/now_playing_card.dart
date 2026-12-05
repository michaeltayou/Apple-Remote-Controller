import 'dart:async';

import 'package:flutter/material.dart';

import '../models/now_playing.dart';
import '../state/remote_controller.dart';
import '../theme.dart';

/// Now-playing card: current app, title/show, play state and a timeline
/// slider that feels like YouTube's scrubber:
///  - the thumb advances SMOOTHLY (locally interpolated every second between
///    the 4 s polls instead of jumping);
///  - big grabbable thumb + tall touch target;
///  - while dragging, a large time preview shows the seek target;
///  - the seek itself fires on release (like YouTube).
/// Hidden when nothing is playing.
class NowPlayingCard extends StatefulWidget {
  final RemoteController controller;

  const NowPlayingCard({super.key, required this.controller});

  @override
  State<NowPlayingCard> createState() => _NowPlayingCardState();
}

class _NowPlayingCardState extends State<NowPlayingCard> {
  double? _dragValue;

  // Local interpolation between 4 s polls so the thumb glides like YouTube.
  Timer? _ticker;
  int _basePosition = 0;
  DateTime _baseAt = DateTime.now();
  int? _lastSeenPosition;
  String? _lastSeenTitle;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final np = widget.controller.nowPlaying;
      if (mounted &&
          _dragValue == null &&
          np != null &&
          np.isPlaying &&
          np.hasTimeline) {
        setState(() {}); // re-render with the advanced position
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  int _displayPosition(NowPlaying np) {
    if (_dragValue != null) return _dragValue!.round();
    final elapsed =
        np.isPlaying ? DateTime.now().difference(_baseAt).inSeconds : 0;
    return (_basePosition + elapsed).clamp(0, np.totalTime ?? 1 << 31);
  }

  @override
  Widget build(BuildContext context) {
    final np = widget.controller.nowPlaying;
    if (np == null || (np.title == null && np.appName == null)) {
      return const SizedBox.shrink();
    }

    // New poll data arrived (and the user isn't dragging) -> re-anchor the
    // local interpolation to the authoritative position.
    if (_dragValue == null &&
        (np.position != _lastSeenPosition || np.title != _lastSeenTitle)) {
      _lastSeenPosition = np.position;
      _lastSeenTitle = np.title;
      _basePosition = np.position ?? 0;
      _baseAt = DateTime.now();
    }

    final total = (np.totalTime ?? 1).toDouble();
    final display = _displayPosition(np).toDouble().clamp(0.0, total);
    final dragging = _dragValue != null;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.buttonPressed, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                np.isPlaying ? Icons.play_circle_filled : Icons.pause_circle,
                color: np.isPlaying ? AppColors.online : AppColors.textDim,
                size: 20,
              ),
              const SizedBox(width: 8),
              if (np.appName != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.button,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    np.appName!,
                    style: const TextStyle(
                        color: AppColors.textDim, fontSize: 11.5),
                  ),
                ),
              const Spacer(),
              Text(
                np.state ?? '',
                style: const TextStyle(color: AppColors.textDim, fontSize: 11.5),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (np.pictureUrl != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    np.pictureUrl!,
                    headers: widget.controller.haAuthHeaders,
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (np.title != null)
                      Text(
                        np.title!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    if (np.subtitle != null)
                      Text(
                        np.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppColors.textDim, fontSize: 12.5),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (np.hasTimeline) ...[
            // Big seek-target preview while dragging (YouTube-style).
            if (dragging)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Center(
                  child: Text(
                    NowPlaying.formatSeconds(display.round()),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: AppColors.accent,
                    ),
                  ),
                ),
              ),
            SizedBox(
              height: 44, // tall touch target — easy to grab like YouTube
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 9),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 20),
                  activeTrackColor: AppColors.accent,
                  inactiveTrackColor: AppColors.buttonPressed,
                  thumbColor: AppColors.accent,
                  overlayColor: AppColors.accent.withValues(alpha: 0.15),
                ),
                child: Slider(
                  value: display.clamp(0.0, total),
                  min: 0,
                  max: total,
                  onChanged: (v) {
                    widget.controller.seekDragActive = true;
                    setState(() => _dragValue = v);
                  },
                  onChangeEnd: (v) async {
                    setState(() => _dragValue = null);
                    widget.controller.seekDragActive = false;
                    await widget.controller.seekTo(v.round());
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    NowPlaying.formatSeconds(display.round()),
                    style: TextStyle(
                      color: dragging ? AppColors.accent : AppColors.textDim,
                      fontSize: 11,
                      fontWeight: dragging ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  Text(
                    NowPlaying.formatSeconds(np.totalTime ?? 0),
                    style:
                        const TextStyle(color: AppColors.textDim, fontSize: 11),
                  ),
                ],
              ),
            ),
          ] else
            const SizedBox(height: 8),
        ],
      ),
    );
  }
}
