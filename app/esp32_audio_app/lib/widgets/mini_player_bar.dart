import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class MiniPlayerBar extends StatelessWidget {
  const MiniPlayerBar({
    super.key,
    required this.onTapExpand,
  });

  final VoidCallback onTapExpand;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final s = controller.state;
    final isBt = s.source == AudioSourceMode.bluetooth;
    final isRadio = s.source == AudioSourceMode.radio;
    final isActive = s.status.isActive;

    return GestureDetector(
      onTap: onTapExpand,
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.bgSurface,
          border: Border(top: BorderSide(color: AppColors.hairline)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    controller.currentDisplayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.bodyStrong,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${s.source.label} · ${s.status.displayLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.small,
                  ),
                ],
              ),
            ),
            if (!isBt) ...[
              IconButton(
                onPressed: s.batteryLow ? null : controller.previousItem,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                icon: const Icon(
                  Icons.skip_previous_rounded,
                  color: AppColors.inkPrimary,
                ),
              ),
              IconButton(
                onPressed: s.batteryLow ? null : controller.togglePlayPause,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
                icon: Icon(
                  isActive
                      ? (isRadio
                          ? Icons.stop_circle_rounded
                          : Icons.pause_circle_filled_rounded)
                      : Icons.play_circle_filled_rounded,
                  color: isActive ? AppColors.accent : AppColors.inkPrimary,
                  size: 34,
                ),
              ),
              IconButton(
                onPressed: s.batteryLow ? null : controller.nextItem,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                icon: const Icon(
                  Icons.skip_next_rounded,
                  color: AppColors.inkPrimary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
