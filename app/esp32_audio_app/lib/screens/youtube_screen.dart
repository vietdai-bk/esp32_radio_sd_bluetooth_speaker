import 'dart:async';

import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class YoutubeScreen extends StatefulWidget {
  const YoutubeScreen({super.key});

  @override
  State<YoutubeScreen> createState() => _YoutubeScreenState();
}

class _YoutubeScreenState extends State<YoutubeScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  Timer? _suggestDebounce;
  List<String> _suggestions = const [];
  int _suggestSeq = 0;
  String _activeTopic = '';

  static const List<String> _topics = [
    'Lofi Chill',
    'Acoustic',
    'V-Pop',
    'Jazz',
    'Nhạc Trịnh',
    'Bolero',
  ];

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    setState(() {});
    _suggestDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() => _suggestions = const []);
      return;
    }
    final seq = ++_suggestSeq;
    _suggestDebounce = Timer(const Duration(milliseconds: 240), () async {
      if (!mounted) return;
      final list =
          await context.read<SpeakerController>().fetchYoutubeSuggestions(trimmed);
      if (!mounted || seq != _suggestSeq) return;
      if (_searchCtrl.text.trim() != trimmed) return;
      setState(() => _suggestions = list);
    });
  }

  Future<void> _search(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _suggestDebounce?.cancel();
    _suggestSeq++;
    _searchCtrl.text = trimmed;
    _searchCtrl.selection = TextSelection.collapsed(offset: trimmed.length);
    setState(() {
      _activeTopic = trimmed;
      _suggestions = const [];
    });
    _searchFocus.unfocus();
    await context.read<SpeakerController>().searchYoutube(trimmed);
  }

  Future<void> _downloadToSd(YoutubeTrackResult track) async {
    final controller = context.read<SpeakerController>();
    final messenger = ScaffoldMessenger.of(context);
    final err = await controller.downloadYoutubeToSd(track);
    if (!mounted) return;
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    final uploadedName = controller.lastUploadedFileName;
    messenger.showSnackBar(
      SnackBar(
        content: Text('Đã lưu "${track.title}" vào thẻ SD'),
        action: uploadedName == null
            ? null
            : SnackBarAction(
                label: 'Phát ngay',
                onPressed: () {
                  controller.selectTrack(
                    TrackItem(
                      id: uploadedName,
                      title: track.title,
                      fileName: uploadedName,
                      sizeBytes: 0,
                      format: 'AAC',
                      durationLabel: track.durationLabel,
                    ),
                  );
                },
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final task = controller.uploadTask;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        const Text('YouTube', style: AppType.heading),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                focusNode: _searchFocus,
                style: AppType.body,
                textInputAction: TextInputAction.search,
                onSubmitted: _search,
                onChanged: _onQueryChanged,
                decoration: InputDecoration(
                  hintText: 'Tìm bài hát trên YouTube...',
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: AppColors.inkMuted,
                    size: 20,
                  ),
                  suffixIcon: _searchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _suggestDebounce?.cancel();
                            _suggestSeq++;
                            _searchCtrl.clear();
                            setState(() => _suggestions = const []);
                          },
                          icon: const Icon(
                            Icons.clear_rounded,
                            color: AppColors.inkMuted,
                            size: 18,
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: controller.isSearchingYoutube
                  ? null
                  : () => _search(_searchCtrl.text),
              child: controller.isSearchingYoutube
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Tìm'),
            ),
          ],
        ),
        if (_searchFocus.hasFocus &&
            _searchCtrl.text.trim().isNotEmpty &&
            _suggestions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: AppColors.bgSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.hairline),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(_suggestions.length, (i) {
                final text = _suggestions[i];
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (i > 0)
                      const Divider(height: 1, color: AppColors.hairline),
                    InkWell(
                      onTap: () => _search(text),
                      borderRadius: BorderRadius.vertical(
                        top: i == 0 ? const Radius.circular(14) : Radius.zero,
                        bottom: i == _suggestions.length - 1
                            ? const Radius.circular(14)
                            : Radius.zero,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.search_rounded,
                              size: 17,
                              color: AppColors.inkMuted,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                text,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppType.body,
                              ),
                            ),
                            const Icon(
                              Icons.north_west_rounded,
                              size: 16,
                              color: AppColors.inkMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              }),
            ),
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _topics.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final topic = _topics[i];
              final selected = _activeTopic == topic;
              return GestureDetector(
                onTap: () => _search(topic),
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: selected ? AppColors.accentSoft : AppColors.bgWell,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: selected ? AppColors.accent : AppColors.hairline,
                    ),
                  ),
                  child: Text(
                    topic,
                    style: AppType.smallStrong.copyWith(
                      color:
                          selected ? AppColors.accentInk : AppColors.inkPrimary,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        if (controller.isSearchingYoutube && controller.youtubeResults.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 56),
            child: Center(
              child: CircularProgressIndicator(color: AppColors.accent),
            ),
          )
        else if (controller.youtubeError != null &&
            controller.youtubeResults.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Center(
              child: Text(
                controller.youtubeError!,
                textAlign: TextAlign.center,
                style: AppType.body.copyWith(color: AppColors.inkMuted),
              ),
            ),
          )
        else if (controller.youtubeResults.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 56),
            child: Center(
              child: Text(
                'Nhập tên bài hát để tìm và tải vào thẻ SD.',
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
              children: List.generate(controller.youtubeResults.length, (i) {
                final track = controller.youtubeResults[i];
                final isThisBusy =
                    task.isActive && task.activeYoutubeId == track.videoId;
                return Column(
                  children: [
                    if (i > 0)
                      const Divider(height: 1, color: AppColors.hairline),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 84,
                              height: 48,
                              child: Image.network(
                                track.thumbnailUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  color: AppColors.bgWell,
                                  child: const Icon(
                                    Icons.music_video_rounded,
                                    color: AppColors.inkMuted,
                                    size: 22,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.bodyStrong,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${track.author} · ${track.durationLabel} · ~${track.estimatedSizeMb} MB',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.tabular(AppType.small),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          if (isThisBusy)
                            SizedBox(
                              width: 68,
                              child: Column(
                                children: [
                                  SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      value: task.progress > 0
                                          ? task.progress
                                          : null,
                                      strokeWidth: 2.5,
                                      color: AppColors.accent,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${(task.progress * 100).round()}%',
                                    style: AppType.tabular(AppType.small),
                                  ),
                                ],
                              ),
                            )
                          else
                            FilledButton(
                              onPressed: task.isActive
                                  ? null
                                  : () => _downloadToSd(track),
                              style: AppButtonStyles.tonalSmall,
                              child: const Text('Tải về SD'),
                            ),
                        ],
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
