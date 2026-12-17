import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:esp32_audio_app/utils/filename_normalizer.dart';
import 'package:esp32_audio_app/widgets/upload_music_sheet.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class SdLibraryScreen extends StatefulWidget {
  const SdLibraryScreen({super.key});

  @override
  State<SdLibraryScreen> createState() => _SdLibraryScreenState();
}

class _SdLibraryScreenState extends State<SdLibraryScreen> {
  String _searchQuery = '';

  Future<void> _selectTrack(
    BuildContext context,
    SpeakerController controller,
    TrackItem track,
  ) async {
    final err = await controller.selectTrack(track);
    if (err != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err)),
      );
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    SpeakerController controller,
    TrackItem track,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgSurface,
        title: const Text('Xóa bài hát', style: AppType.heading),
        content: Text(
          'Xóa "${track.fileName}" khỏi thẻ SD?',
          style: AppType.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.semanticDanger,
            ),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final err = await controller.deleteTrack(track);
      if (err != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final s = controller.state;

    final totalBytes =
        controller.tracks.fold<int>(0, (sum, t) => sum + t.sizeBytes);

    final filteredTracks = controller.tracks.where((track) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return track.title.toLowerCase().contains(q) ||
          track.fileName.toLowerCase().contains(q);
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Expanded(
              child: Text('Thẻ nhớ SD', style: AppType.heading),
            ),
            IconButton(
              tooltip: 'Tải lại',
              onPressed: controller.rescanSd,
              style: IconButton.styleFrom(
                backgroundColor: AppColors.bgWell,
                foregroundColor: AppColors.inkPrimary,
                fixedSize: const Size(40, 40),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 19),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: s.sdOk ? () => UploadMusicSheet.show(context) : null,
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: const Text('Tải lên'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '${controller.tracks.length} bài · ${FilenameNormalizer.formatBytes(totalBytes)}',
          style: AppType.tabular(AppType.small),
        ),
        if (!s.sdOk) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.semanticDanger.alphaPct(0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.semanticDanger.alphaPct(0.22),
              ),
            ),
            child: Text(
              'Chưa gắn thẻ SD.',
              style:
                  AppType.smallStrong.copyWith(color: AppColors.semanticDanger),
            ),
          ),
        ] else if (s.source == AudioSourceMode.bluetooth) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.bgWell,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text(
              'Đang ở Bluetooth — xoay núm để phát.',
              style: AppType.small,
            ),
          ),
        ],
        const SizedBox(height: 14),
        TextField(
          onChanged: (v) => setState(() => _searchQuery = v),
          style: AppType.body,
          decoration: const InputDecoration(
            hintText: 'Tìm bài hát...',
            prefixIcon: Icon(
              Icons.search_rounded,
              color: AppColors.inkMuted,
              size: 20,
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (filteredTracks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Text(
                s.sdOk ? 'Chưa có bài nhạc nào.' : 'Chưa có thẻ SD.',
                style: AppType.body.copyWith(color: AppColors.inkMuted),
              ),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: AppColors.bgSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.hairline),
            ),
            child: Column(
              children: List.generate(filteredTracks.length, (index) {
                final track = filteredTracks[index];
                final isCurrent = s.source == AudioSourceMode.sd &&
                    s.currentName.isNotEmpty &&
                    s.currentName.toLowerCase() == track.fileName.toLowerCase();
                return Column(
                  children: [
                    if (index > 0)
                      const Divider(height: 1, color: AppColors.hairline),
                    Material(
                      color: isCurrent
                          ? AppColors.accentSoft
                          : Colors.transparent,
                      borderRadius: BorderRadius.vertical(
                        top: index == 0
                            ? const Radius.circular(15)
                            : Radius.zero,
                        bottom: index == filteredTracks.length - 1
                            ? const Radius.circular(15)
                            : Radius.zero,
                      ),
                      child: InkWell(
                        onTap: () => _selectTrack(context, controller, track),
                        borderRadius: BorderRadius.vertical(
                          top: index == 0
                              ? const Radius.circular(15)
                              : Radius.zero,
                          bottom: index == filteredTracks.length - 1
                              ? const Radius.circular(15)
                              : Radius.zero,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isCurrent
                                    ? Icons.graphic_eq_rounded
                                    : Icons.music_note_rounded,
                                size: 20,
                                color: isCurrent
                                    ? AppColors.accentInk
                                    : AppColors.inkMuted,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.bodyStrong.copyWith(
                                        color: isCurrent
                                            ? AppColors.accentInk
                                            : AppColors.inkPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${track.format} · ${FilenameNormalizer.formatBytes(track.sizeBytes)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.tabular(AppType.small),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Xóa',
                                onPressed: () =>
                                    _confirmDelete(context, controller, track),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: AppColors.inkMuted,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              }),
            ),
          ),
      ],
    );
  }
}
