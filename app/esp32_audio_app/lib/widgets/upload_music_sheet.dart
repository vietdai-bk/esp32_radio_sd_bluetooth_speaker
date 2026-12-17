import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:esp32_audio_app/utils/filename_normalizer.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class UploadMusicSheet extends StatefulWidget {
  const UploadMusicSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const UploadMusicSheet(),
    );
  }

  @override
  State<UploadMusicSheet> createState() => _UploadMusicSheetState();
}

class _UploadMusicSheetState extends State<UploadMusicSheet> {
  String? _selectedName;
  int _selectedSize = 0;
  Stream<List<int>>? _selectedStream;
  String? _validationError;
  bool _normalizeName = true;

  Future<void> _pickLocalFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['mp3', 'aac', 'wav'],
        withReadStream: true,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      if (!FilenameNormalizer.isSupportedAudioExtension(file.name)) {
        setState(() {
          _validationError = 'Chỉ hỗ trợ tệp .mp3, .aac hoặc .wav.';
        });
        return;
      }

      setState(() {
        _selectedName = file.name;
        _selectedSize = file.size;
        _selectedStream = file.readStream;
        _validationError = null;
      });
    } catch (e) {
      setState(() {
        _validationError = 'Không thể mở trình chọn tệp: $e';
      });
    }
  }

  void _pickDemoFile() {
    setState(() {
      _selectedName = 'Em Của Ngày Hôm Qua (Acoustic Cover).mp3';
      _selectedSize = 4250000;
      _selectedStream = null;
      _validationError = null;
    });
  }

  Future<void> _startUpload() async {
    if (_selectedName == null) return;
    final controller = context.read<SpeakerController>();
    final messenger = ScaffoldMessenger.of(context);
    final keepOriginal = !_normalizeName;
    final savedName = keepOriginal
        ? _selectedName!.trim()
        : FilenameNormalizer.normalizeForSd(_selectedName!);
    Navigator.of(context).pop();

    final ok = await controller.uploadLocalFile(
      originalName: _selectedName!,
      sizeBytes: _selectedSize,
      byteStream: _selectedStream,
      keepOriginalName: keepOriginal,
    );

    messenger.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Đã tải "$savedName" lên thẻ SD của loa.'
              : (controller.uploadTask.errorMessage ?? 'Tải tệp thất bại.'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final s = controller.state;
    final targetName = _selectedName == null
        ? null
        : (_normalizeName
            ? FilenameNormalizer.normalizeForSd(_selectedName!)
            : _selectedName!.trim());

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.hairline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Tải nhạc lên thẻ SD', style: AppType.heading),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _pickLocalFile,
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('Chọn file (MP3, AAC, WAV)'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              if (s.isDemoMode) ...[
                const SizedBox(width: 10),
                TextButton(
                  onPressed: _pickDemoFile,
                  child: const Text('File mẫu'),
                ),
              ],
            ],
          ),
          if (_validationError != null) ...[
            const SizedBox(height: 10),
            Text(
              _validationError!,
              style: AppType.small.copyWith(color: AppColors.semanticDanger),
            ),
          ],
          if (_selectedName != null) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.bgWell,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _selectedName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.bodyStrong,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        FilenameNormalizer.formatBytes(_selectedSize),
                        style: AppType.tabular(AppType.small),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '→ $targetName',
                    style: AppType.small.copyWith(color: AppColors.semanticOk),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _normalizeName,
              onChanged: (v) => setState(() => _normalizeName = v ?? true),
              title: const Text('Tên không dấu', style: AppType.small),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _selectedName == null ? null : _startUpload,
              style: FilledButton.styleFrom(
                disabledBackgroundColor: AppColors.hairline,
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              child: const Text('Tải lên'),
            ),
          ),
        ],
      ),
    );
  }
}
