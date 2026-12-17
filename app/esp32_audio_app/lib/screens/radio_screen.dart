import 'package:esp32_audio_app/models/preset_radio_stations.dart';
import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

class RadioScreen extends StatefulWidget {
  const RadioScreen({super.key});

  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen> {
  static const MethodChannel _previewChannel =
      MethodChannel('esp32_audio_app/radio_preview');

  String _selectedCategory = kRadioPresetCategories.first;
  String? _previewUrl;
  String? _loadingPreviewUrl;
  String? _addingUrl;

  @override
  void dispose() {
    _stopPreviewSilently();
    super.dispose();
  }

  Future<void> _stopPreviewSilently() async {
    try {
      await _previewChannel.invokeMethod<void>('stop');
    } catch (_) {}
  }

  Future<void> _togglePreview(PresetRadioStation preset) async {
    if (_previewUrl == preset.url) {
      await _stopPreviewSilently();
      if (mounted) setState(() => _previewUrl = null);
      return;
    }

    setState(() {
      _loadingPreviewUrl = preset.url;
      _previewUrl = null;
    });

    try {
      await _previewChannel.invokeMethod<void>('play', {'url': preset.url});
      if (!mounted) return;
      setState(() {
        _loadingPreviewUrl = null;
        _previewUrl = preset.url;
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _loadingPreviewUrl = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Không nghe thử được kênh này')),
      );
    } on MissingPluginException {
      if (!mounted) return;
      setState(() => _loadingPreviewUrl = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Thiết bị không hỗ trợ nghe thử trực tiếp')),
      );
    }
  }

  Future<void> _addPresetToSpeaker(
    SpeakerController controller,
    PresetRadioStation preset,
  ) async {
    if (_addingUrl != null) return;
    setState(() => _addingUrl = preset.url);
    final err = await controller.addRadioStation(
      name: preset.name,
      url: preset.url,
    );
    if (!mounted) return;
    setState(() => _addingUrl = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(err ?? 'Đã thêm "${preset.name}" lên loa'),
      ),
    );
  }

  Future<void> _showAddStationSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _AddRadioStationSheet(),
    );
  }

  Future<void> _selectStation(
    BuildContext context,
    SpeakerController controller,
    int index,
  ) async {
    if (_previewUrl != null) {
      await _stopPreviewSilently();
      if (mounted) setState(() => _previewUrl = null);
    }
    final err = await controller.selectStationAt(index);
    if (err != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err)),
      );
    }
  }

  Future<void> _confirmDeleteStation(
    BuildContext context,
    SpeakerController controller,
    int index,
    RadioStation station,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgSurface,
        title: const Text('Xóa kênh Radio', style: AppType.heading),
        content: Text(
          'Xóa kênh "${station.name}"?',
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
      final err = await controller.deleteRadioStationAt(index);
      if (err != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err)),
        );
      }
    }
  }

  List<Widget> _buildSpeakerSection(
    BuildContext context,
    SpeakerController controller,
    SpeakerState s,
    bool atLimit,
  ) {
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Expanded(
            child: Text('Radio trên loa', style: AppType.heading),
          ),
          IconButton(
            tooltip: 'Tải lại',
            onPressed: controller.refreshRadiosFromEsp,
            style: IconButton.styleFrom(
              backgroundColor: AppColors.bgWell,
              foregroundColor: AppColors.inkPrimary,
              fixedSize: const Size(40, 40),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 19),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: atLimit ? null : () => _showAddStationSheet(context),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Thêm kênh'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
          ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        '${controller.stations.length}/${SpeakerController.maxStations} kênh',
        style: AppType.tabular(AppType.small),
      ),
      if (s.source == AudioSourceMode.bluetooth) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.bgWell,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Text(
            'Đang ở Bluetooth — xoay núm để nghe Radio.',
            style: AppType.small,
          ),
        ),
      ],
      const SizedBox(height: 14),
      if (controller.stations.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: Text(
              'Chưa có kênh radio nào trên loa.',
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
            children: List.generate(controller.stations.length, (index) {
              final station = controller.stations[index];
              final isPlayingThis = s.source == AudioSourceMode.radio &&
                  s.trackIndex - 1 == index;
              return Column(
                children: [
                  if (index > 0)
                    const Divider(height: 1, color: AppColors.hairline),
                  Material(
                    color: isPlayingThis
                        ? AppColors.accentSoft
                        : Colors.transparent,
                    borderRadius: BorderRadius.vertical(
                      top: index == 0 ? const Radius.circular(15) : Radius.zero,
                      bottom: index == controller.stations.length - 1
                          ? const Radius.circular(15)
                          : Radius.zero,
                    ),
                    child: InkWell(
                      onTap: () => _selectStation(context, controller, index),
                      borderRadius: BorderRadius.vertical(
                        top:
                            index == 0 ? const Radius.circular(15) : Radius.zero,
                        bottom: index == controller.stations.length - 1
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
                              isPlayingThis
                                  ? Icons.graphic_eq_rounded
                                  : Icons.radio_rounded,
                              size: 20,
                              color: isPlayingThis
                                  ? AppColors.accentInk
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    station.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppType.bodyStrong.copyWith(
                                      color: isPlayingThis
                                          ? AppColors.accentInk
                                          : AppColors.inkPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    station.url,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppType.small,
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Xóa',
                              onPressed: () => _confirmDeleteStation(
                                context,
                                controller,
                                index,
                                station,
                              ),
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
    ];
  }

  List<Widget> _buildPresetSection(
    SpeakerController controller,
    bool atLimit,
    Set<String> savedUrls,
    List<PresetRadioStation> filteredPresets,
  ) {
    return [
      Row(
        children: [
          const Expanded(
            child: Text('Kho kênh gợi ý', style: AppType.heading),
          ),
          if (_previewUrl != null)
            TextButton.icon(
              onPressed: () async {
                await _stopPreviewSilently();
                if (mounted) setState(() => _previewUrl = null);
              },
              icon: const Icon(Icons.stop_circle_outlined, size: 17),
              label: const Text('Dừng nghe thử'),
            ),
        ],
      ),
      const SizedBox(height: 4),
      const Text(
        'Nghe thử trực tiếp rồi thêm lên loa.',
        style: AppType.small,
      ),
      const SizedBox(height: 12),
      SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: kRadioPresetCategories.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) {
            final cat = kRadioPresetCategories[i];
            final selected = cat == _selectedCategory;
            return ChoiceChip(
              label: Text(cat),
              selected: selected,
              onSelected: (_) => setState(() => _selectedCategory = cat),
              selectedColor: AppColors.accentSoft,
              backgroundColor: AppColors.bgSurface,
              side: BorderSide(
                color: selected ? AppColors.accent : AppColors.hairline,
              ),
              labelStyle: AppType.small.copyWith(
                color: selected ? AppColors.accentInk : AppColors.inkPrimary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
              showCheckmark: false,
            );
          },
        ),
      ),
      const SizedBox(height: 12),
      Container(
        decoration: BoxDecoration(
          color: AppColors.bgSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.hairline),
        ),
        child: Column(
          children: List.generate(filteredPresets.length, (index) {
            final preset = filteredPresets[index];
            final isPreviewing = _previewUrl == preset.url;
            final isBuffering = _loadingPreviewUrl == preset.url;
            final alreadyAdded = savedUrls.contains(preset.url);
            final isAdding = _addingUrl == preset.url;

            return Column(
              children: [
                if (index > 0)
                  const Divider(height: 1, color: AppColors.hairline),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: isPreviewing ? 'Dừng nghe thử' : 'Nghe thử',
                        onPressed:
                            isBuffering ? null : () => _togglePreview(preset),
                        style: IconButton.styleFrom(
                          backgroundColor: isPreviewing
                              ? AppColors.accentSoft
                              : AppColors.bgWell,
                          foregroundColor: isPreviewing
                              ? AppColors.accentInk
                              : AppColors.inkPrimary,
                          fixedSize: const Size(38, 38),
                        ),
                        icon: isBuffering
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                isPreviewing
                                    ? Icons.stop_rounded
                                    : Icons.play_arrow_rounded,
                                size: 20,
                              ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              preset.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.bodyStrong.copyWith(
                                color: isPreviewing
                                    ? AppColors.accentInk
                                    : AppColors.inkPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isPreviewing
                                  ? 'Đang phát thử...'
                                  : preset.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.small.copyWith(
                                color: isPreviewing
                                    ? AppColors.accentInk
                                    : AppColors.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (alreadyAdded)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.bgWell,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Đã có',
                            style: AppType.small.copyWith(
                              color: AppColors.semanticOk,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      else
                        FilledButton.tonalIcon(
                          onPressed: (atLimit || isAdding)
                              ? null
                              : () => _addPresetToSpeaker(controller, preset),
                          icon: isAdding
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.add_rounded, size: 16),
                          label: const Text('Thêm'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 6,
                            ),
                            textStyle: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final s = controller.state;
    final atLimit = controller.stations.length >= SpeakerController.maxStations;
    final savedUrls = controller.stations.map((e) => e.url.trim()).toSet();
    final filteredPresets = _selectedCategory == 'Tất cả'
        ? kPresetRadioStations
        : kPresetRadioStations
            .where((p) => p.category == _selectedCategory)
            .toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 820) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 22, 14, 32),
                  children: _buildSpeakerSection(context, controller, s, atLimit),
                ),
              ),
              Expanded(
                flex: 6,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(14, 22, 24, 32),
                  children: _buildPresetSection(
                    controller,
                    atLimit,
                    savedUrls,
                    filteredPresets,
                  ),
                ),
              ),
            ],
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
          children: [
            ..._buildSpeakerSection(context, controller, s, atLimit),
            const SizedBox(height: 26),
            ..._buildPresetSection(
              controller,
              atLimit,
              savedUrls,
              filteredPresets,
            ),
          ],
        );
      },
    );
  }
}

class _AddRadioStationSheet extends StatefulWidget {
  const _AddRadioStationSheet();

  @override
  State<_AddRadioStationSheet> createState() => _AddRadioStationSheetState();
}

class _AddRadioStationSheetState extends State<_AddRadioStationSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() || _submitting) return;
    setState(() => _submitting = true);
    final controller = context.read<SpeakerController>();
    final messenger = ScaffoldMessenger.of(context);
    final err = await controller.addRadioStation(
      name: _nameCtrl.text,
      url: _urlCtrl.text,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    Navigator.of(context).pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text('Đã thêm kênh "${_nameCtrl.text.trim()}"'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Form(
        key: _formKey,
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
            const Text('Thêm kênh Radio', style: AppType.heading),
            const SizedBox(height: 14),
            TextFormField(
              controller: _nameCtrl,
              maxLength: 40,
              style: AppType.body,
              decoration: const InputDecoration(
                labelText: 'Tên kênh',
                hintText: 'VOV1 Thời sự',
                counterText: '',
              ),
              validator: (v) {
                final text = (v ?? '').trim();
                if (text.isEmpty) return 'Vui lòng nhập tên kênh';
                if (text.contains('\n')) return 'Tên kênh không được xuống dòng';
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _urlCtrl,
              maxLength: 500,
              style: AppType.body,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'URL (http/https)',
                hintText: 'http://audio-lss.vov.vn/live/vov1.m3u8',
                counterText: '',
              ),
              validator: (v) {
                final text = (v ?? '').trim();
                if (text.isEmpty) return 'Vui lòng nhập URL';
                if (!text.startsWith('http://') &&
                    !text.startsWith('https://')) {
                  return 'Phải bắt đầu bằng http:// hoặc https://';
                }
                if (RegExp(r'[\s\r\n\t]').hasMatch(text)) {
                  return 'URL không được chứa khoảng trắng';
                }
                return null;
              },
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                child: Text(_submitting ? 'Đang lưu...' : 'Lưu'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
