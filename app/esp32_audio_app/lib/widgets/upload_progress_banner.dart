import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class UploadProgressBanner extends StatelessWidget {
  const UploadProgressBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final task = controller.uploadTask;

    if (task.stage == UploadStage.idle) {
      return const SizedBox.shrink();
    }

    final isFailed = task.stage == UploadStage.failed;
    final isDone = task.stage == UploadStage.completed;
    final accent = isFailed
        ? AppColors.semanticDanger
        : isDone
            ? AppColors.semanticOk
            : AppColors.accent;

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 10, 20, 2),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  task.normalizedName.isNotEmpty
                      ? task.normalizedName
                      : task.originalName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.smallStrong,
                ),
              ),
              if (task.isActive)
                TextButton(
                  onPressed: controller.cancelUpload,
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Hủy',
                    style: AppType.smallStrong
                        .copyWith(color: AppColors.semanticDanger),
                  ),
                )
              else
                InkWell(
                  onTap: controller.clearUploadBanner,
                  child: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: AppColors.inkMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  isFailed
                      ? (task.errorMessage ?? task.stage.label)
                      : task.stage.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.small,
                ),
              ),
              if (task.speedKbps > 0 && task.isActive)
                Text(
                  '${task.speedKbps.toStringAsFixed(0)} KB/s · ${(task.progress * 100).round()}%',
                  style: AppType.tabular(AppType.smallStrong)
                      .copyWith(color: accent),
                ),
            ],
          ),
          if (task.isActive) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: task.progress,
                minHeight: 3,
                backgroundColor: AppColors.hairline,
                color: accent,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
