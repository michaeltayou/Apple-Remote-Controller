import 'package:flutter/material.dart';

import '../models/now_playing.dart';
import '../state/remote_controller.dart';
import '../theme.dart';

/// Now-playing card: current app, title/show, play state and a REAL
/// timeline slider (position/duration from the Apple TV; drag to seek via
/// set_position). Hidden when nothing is playing.
class NowPlayingCard extends StatefulWidget {
  final RemoteController controller;

  const NowPlayingCard({super.key, required this.controller});

  @override
  State<NowPlayingCard> createState() => _NowPlayingCardState();
}

class _NowPlayingCardState extends State<NowPlayingCard> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final np = widget.controller.nowPlaying;
    if (np == null || (np.title == null && np.appName == null)) {
      return const SizedBox.shrink();
    }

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
          if (np.title != null) ...[
            const SizedBox(height: 6),
            Text(
              np.title!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ],
          if (np.subtitle != null)
            Text(
              np.subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.textDim, fontSize: 12.5),
            ),
          if (np.hasTimeline) ...[
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: AppColors.accent,
                inactiveTrackColor: AppColors.buttonPressed,
                thumbColor: AppColors.accent,
              ),
              child: Slider(
                value: (_dragValue ??
                        (np.position ?? 0).toDouble())
                    .clamp(0.0, (np.totalTime ?? 1).toDouble()),
                min: 0,
                max: (np.totalTime ?? 1).toDouble(),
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
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    NowPlaying.formatSeconds(
                        (_dragValue ?? (np.position ?? 0).toDouble()).round()),
                    style:
                        const TextStyle(color: AppColors.textDim, fontSize: 11),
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
