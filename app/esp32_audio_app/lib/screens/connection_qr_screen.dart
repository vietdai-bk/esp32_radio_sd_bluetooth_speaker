import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/screens/qr_scanner_screen.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

class ConnectionQrScreen extends StatefulWidget {
  const ConnectionQrScreen({super.key});

  @override
  State<ConnectionQrScreen> createState() => _ConnectionQrScreenState();
}

class _ConnectionQrScreenState extends State<ConnectionQrScreen> {
  late final TextEditingController _ipCtrl;
  final TextEditingController _ssidCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  String? _lastKnownEspIp;

  @override
  void initState() {
    super.initState();
    final controller = context.read<SpeakerController>();
    _lastKnownEspIp = controller.state.espIp;
    _ipCtrl = TextEditingController(text: controller.state.espIp);
  }

  @override
  void dispose() {
    _ipCtrl.dispose();
    _ssidCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkGithubFirmware(
    BuildContext context,
    SpeakerController controller,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final err = await controller.checkGithubFirmwareUpdate();
    if (!context.mounted) return;
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    final upd = controller.githubUpdate;
    if (upd != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            upd.hasNewerVersion
                ? 'Có bản firmware mới: ${upd.tagName}'
                : 'Loa đang ở bản mới nhất (${upd.tagName})',
          ),
        ),
      );
    }
  }

  Future<void> _startGithubOta(
    BuildContext context,
    SpeakerController controller,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final err = await controller.downloadAndStartGithubOta();
    if (!context.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(err ?? 'Đã nạp OTA xong, loa đang khởi động lại...'),
      ),
    );
  }

  Future<void> _pickAndStartOta(
    BuildContext context,
    SpeakerController controller,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withReadStream: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      if (!file.name.toLowerCase().endsWith('.bin')) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Chỉ nhận file .bin')),
        );
        return;
      }
      if (file.readStream == null || file.size <= 0) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Không đọc được file .bin')),
        );
        return;
      }

      final err = await controller.startOtaUpdate(
        fileName: file.name,
        sizeBytes: file.size,
        byteStream: file.readStream!,
      );
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(err ?? 'Đã nạp OTA xong, loa đang khởi động lại...'),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        messenger.showSnackBar(SnackBar(content: Text('Lỗi OTA: $e')));
      }
    }
  }

  Future<void> _confirmRollback(
    BuildContext context,
    SpeakerController controller,
  ) async {
    final ota = controller.state.otaInfo;
    if (ota != null && ota.sdBackups.isNotEmpty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.bgSurface,
          title: const Text('Khôi phục backup', style: AppType.heading),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Chọn phiên bản firmware muốn khôi phục:',
                    style: AppType.small,
                  ),
                  const SizedBox(height: 10),
                  if (ota.hasBackup)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.memory_rounded),
                      title: Text(
                        'Flash (${ota.backupSlot}): v${ota.backupVersion}',
                        style: AppType.bodyStrong,
                      ),
                      subtitle: const Text(
                        'Chuyển nhanh về khe dự phòng',
                        style: AppType.small,
                      ),
                      onTap: () => Navigator.of(ctx).pop(''),
                    ),
                  for (final b in ota.sdBackups)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.sd_card_rounded),
                      title: Text(
                        'SD: v${b.version}',
                        style: AppType.bodyStrong,
                      ),
                      subtitle: Text(
                        '${b.file} (${(b.size / (1024 * 1024)).toStringAsFixed(2)} MB)',
                        style: AppType.small,
                      ),
                      onTap: () => Navigator.of(ctx).pop(b.file),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Hủy'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      final msg = await controller.rollbackOta(
        file: choice.isEmpty ? null : choice,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgSurface,
        title: const Text('Khôi phục backup', style: AppType.heading),
        content: const Text(
          'Chuyển về bản firmware dự phòng và khởi động lại loa?',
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
            child: const Text('Khôi phục'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final msg = await controller.rollbackOta();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final s = controller.state;
    if (_lastKnownEspIp != s.espIp) {
      _lastKnownEspIp = s.espIp;
      _ipCtrl.text = s.espIp;
    }

    final ota = s.otaInfo;
    final otaTask = controller.otaTask;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Kết nối', style: AppType.heading),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const QrScannerScreen(),
                  ),
                );
              },
              style: AppButtonStyles.tonal,
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
              label: const Text('Quét QR'),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Card 1: Địa chỉ loa
        _SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('Địa chỉ loa', style: AppType.bodyStrong),
                  ),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: s.deviceReachable
                          ? AppColors.semanticOk
                          : AppColors.semanticDanger,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    s.deviceReachable ? 'Đã kết nối' : 'Chưa kết nối',
                    style: AppType.smallStrong.copyWith(
                      color: s.deviceReachable
                          ? AppColors.semanticOk
                          : AppColors.semanticDanger,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ipCtrl,
                      style: AppType.tabular(AppType.body),
                      decoration: const InputDecoration(
                        hintText: '192.168.1.105',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: () async {
                      await controller.updateEspIp(_ipCtrl.text);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Đang kết nối ${_ipCtrl.text.trim()}...'),
                        ),
                      );
                    },
                    child: const Text('Kết nối'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: () async {
                      _ipCtrl.text = '192.168.4.1';
                      await controller.connectToApSetupMode();
                    },
                    style: AppButtonStyles.tonalSmall,
                    child: const Text('AP 192.168.4.1'),
                  ),
                  if (s.wifiConnected &&
                      s.deviceIp.isNotEmpty &&
                      s.deviceIp != s.espIp)
                    FilledButton(
                      onPressed: () async {
                        _ipCtrl.text = s.deviceIp;
                        await controller.updateEspIp(s.deviceIp);
                      },
                      style: AppButtonStyles.tonalSmall,
                      child: Text('LAN ${s.deviceIp}'),
                    ),
                  FilledButton.icon(
                    onPressed: controller.connectAndSync,
                    style: AppButtonStyles.tonalSmall,
                    icon: const Icon(Icons.sync_rounded, size: 15),
                    label: const Text('Đồng bộ'),
                  ),
                ],
              ),
              if (controller.wifiIpMap.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Divider(height: 1, color: AppColors.hairline),
                const SizedBox(height: 10),
                const Text('IP đã lưu theo Wi-Fi', style: AppType.smallStrong),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final entry in controller.wifiIpMap.entries)
                      InputChip(
                        avatar: Icon(
                          s.espIp == entry.value
                              ? Icons.check_circle_rounded
                              : Icons.wifi_rounded,
                          size: 15,
                          color: s.espIp == entry.value
                              ? AppColors.accentInk
                              : AppColors.inkMuted,
                        ),
                        label: Text(
                          '${entry.key} · ${entry.value}',
                          style: AppType.tabular(AppType.smallStrong),
                        ),
                        onPressed: () async {
                          _ipCtrl.text = entry.value;
                          await controller.updateEspIp(entry.value);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Đang kết nối ${entry.key} (${entry.value})...',
                              ),
                            ),
                          );
                        },
                        onDeleted: () =>
                            controller.removeSavedWifiIp(entry.key),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Card 2: Wi-Fi
        _SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('Wi-Fi', style: AppType.bodyStrong),
                  ),
                  FilledButton.icon(
                    onPressed: controller.isScanningWifi
                        ? null
                        : () async {
                            final err = await controller.scanNearbyWifis();
                            if (!context.mounted) return;
                            if (err != null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(err)),
                              );
                            } else if (controller.scannedWifis.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Không thấy mạng 2,4 GHz nào'),
                                ),
                              );
                            }
                          },
                    style: AppButtonStyles.tonalSmall,
                    icon: controller.isScanningWifi
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.inkPrimary,
                            ),
                          )
                        : const Icon(Icons.radar_rounded, size: 16),
                    label: Text(controller.isScanningWifi ? 'Đang quét' : 'Quét'),
                  ),
                ],
              ),
              if (controller.scannedWifis.isNotEmpty) ...[
                const SizedBox(height: 8),
                ...List.generate(controller.scannedWifis.length, (index) {
                  final ap = controller.scannedWifis[index];
                  return Column(
                    children: [
                      if (index > 0)
                        const Divider(height: 1, color: AppColors.hairline),
                      InkWell(
                        onTap: () {
                          _ssidCtrl.text = ap.ssid;
                          if (ap.isOpen) _passCtrl.clear();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Đã chọn ${ap.ssid}')),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Icon(
                                ap.isOpen
                                    ? Icons.wifi_rounded
                                    : Icons.wifi_lock_rounded,
                                size: 17,
                                color: AppColors.inkMuted,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  ap.ssid,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.bodyStrong,
                                ),
                              ),
                              Text(
                                '${ap.rssi} dBm',
                                style: AppType.tabular(AppType.small),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                }),
                const Divider(height: 1, color: AppColors.hairline),
              ],
              if (s.savedWifis.isNotEmpty) ...[
                const SizedBox(height: 8),
                ...List.generate(s.savedWifis.length, (index) {
                  final ssid = s.savedWifis[index];
                  final inUse = s.wifiConnected && s.wifiSsid == ssid;
                  return Column(
                    children: [
                      if (index > 0)
                        const Divider(height: 1, color: AppColors.hairline),
                      InkWell(
                        onTap: () async {
                          final msg = await controller.useSavedWifi(ssid);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(msg)),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Icon(
                                inUse
                                    ? Icons.check_circle_rounded
                                    : Icons.wifi_rounded,
                                size: 17,
                                color: inUse
                                    ? AppColors.accentInk
                                    : AppColors.inkMuted,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ssid,
                                      style: (inUse
                                              ? AppType.bodyStrong
                                              : AppType.body)
                                          .copyWith(
                                        color: inUse
                                            ? AppColors.accentInk
                                            : AppColors.inkPrimary,
                                      ),
                                    ),
                                    if (controller.wifiIpMap[ssid] != null)
                                      Text(
                                        'IP đã lưu: ${controller.wifiIpMap[ssid]}',
                                        style: AppType.tabular(AppType.small),
                                      ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Xóa',
                                onPressed: () async {
                                  final msg =
                                      await controller.deleteSavedWifi(ssid);
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(msg)),
                                  );
                                },
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: AppColors.inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                }),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _ssidCtrl,
                style: AppType.body,
                decoration: const InputDecoration(
                  labelText: 'SSID',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _passCtrl,
                style: AppType.body,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Mật khẩu',
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () async {
                    final msg = await controller.applyWifiConfig(
                      ssid: _ssidCtrl.text,
                      password: _passCtrl.text,
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(msg)));
                  },
                  child: const Text('Kết nối Wi-Fi'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Card 3: Hệ thống (OTA + Màn hình khóa + Trạng thái)
        _SectionCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Firmware (OTA)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Firmware', style: AppType.bodyStrong),
                              const SizedBox(height: 2),
                              Text(
                                ota != null
                                    ? '${ota.version} · ${ota.slot}'
                                    : '--',
                                style: AppType.tabular(AppType.small),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Chọn file .bin từ máy',
                          onPressed: (ota == null ||
                                  !ota.supported ||
                                  ota.pending ||
                                  otaTask.isActive)
                              ? null
                              : () => _pickAndStartOta(context, controller),
                          style: IconButton.styleFrom(
                            backgroundColor: AppColors.bgWell,
                            foregroundColor: AppColors.inkPrimary,
                            fixedSize: const Size(38, 38),
                          ),
                          icon: const Icon(Icons.folder_open_rounded, size: 18),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: (controller.checkingGithubUpdate ||
                                  otaTask.isActive)
                              ? null
                              : () => _checkGithubFirmware(context, controller),
                          style: AppButtonStyles.tonalSmall,
                          child: Text(
                            controller.checkingGithubUpdate
                                ? 'Đang kiểm tra...'
                                : 'Kiểm tra cập nhật',
                          ),
                        ),
                      ],
                    ),
                    if (controller.githubUpdate != null) ...[
                      const SizedBox(height: 10),
                      Builder(builder: (_) {
                        final upd = controller.githubUpdate!;
                        final canFlash = ota != null &&
                            ota.supported &&
                            !ota.pending &&
                            !otaTask.isActive;
                        final mb = (upd.sizeBytes / 1048576).toStringAsFixed(2);
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: upd.hasNewerVersion
                                ? AppColors.accentSoft
                                : AppColors.bgWell,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: upd.hasNewerVersion
                                  ? AppColors.accent
                                  : AppColors.hairline,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      upd.hasNewerVersion
                                          ? 'Có bản mới: ${upd.tagName}'
                                          : 'Bản mới nhất: ${upd.tagName}',
                                      style: AppType.smallStrong.copyWith(
                                        color: upd.hasNewerVersion
                                            ? AppColors.accentInk
                                            : AppColors.inkPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${upd.assetName} · $mb MB',
                                      style: AppType.small,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed: canFlash
                                    ? () => _startGithubOta(context, controller)
                                    : null,
                                style: AppButtonStyles.tonalSmall,
                                child: Text(
                                  upd.hasNewerVersion
                                      ? 'Tải & Cập nhật'
                                      : 'Nạp lại',
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                    if (ota != null &&
                        (ota.pending ||
                            ota.hasBackup ||
                            ota.sdBackups.isNotEmpty)) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (ota.pending)
                            FilledButton(
                              onPressed: () async {
                                final msg = await controller.confirmOta();
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context)
                                    .showSnackBar(SnackBar(content: Text(msg)));
                              },
                              style: AppButtonStyles.tonalSmall,
                              child: const Text('Xác nhận'),
                            ),
                          if (ota.hasBackup || ota.sdBackups.isNotEmpty)
                            FilledButton(
                              onPressed: otaTask.isActive
                                  ? null
                                  : () => _confirmRollback(context, controller),
                              style: AppButtonStyles.tonalSmall,
                              child: const Text('Backup'),
                            ),
                        ],
                      ),
                    ],
                    if (ota != null && (ota.rolledBack || ota.pending)) ...[
                      const SizedBox(height: 8),
                      Text(
                        ota.rolledBack
                            ? 'Đã tự khôi phục bản backup.'
                            : 'Đang chạy thử bản mới (tự xác nhận sau 15s).',
                        style: AppType.smallStrong.copyWith(
                          color: AppColors.semanticWarning,
                        ),
                      ),
                    ],
                    if (otaTask.stage != OtaStage.idle) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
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
                                    otaTask.message ?? '',
                                    style: AppType.small,
                                  ),
                                ),
                                if (otaTask.isActive)
                                  TextButton(
                                    onPressed: controller.cancelOtaUpdate,
                                    child: Text(
                                      'Hủy',
                                      style: AppType.smallStrong.copyWith(
                                        color: AppColors.semanticDanger,
                                      ),
                                    ),
                                  )
                                else
                                  InkWell(
                                    onTap: controller.clearOtaTask,
                                    child: const Icon(
                                      Icons.close_rounded,
                                      size: 17,
                                      color: AppColors.inkMuted,
                                    ),
                                  ),
                              ],
                            ),
                            if (otaTask.stage == OtaStage.downloading ||
                                otaTask.stage == OtaStage.uploading) ...[
                              const SizedBox(height: 6),
                              LinearProgressIndicator(
                                value: otaTask.progress,
                                minHeight: 4,
                                backgroundColor: AppColors.hairline,
                                color: AppColors.accentBright,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.hairline),

              // Điều khiển màn hình khóa
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Điều khiển màn hình khóa',
                        style: AppType.bodyStrong,
                      ),
                    ),
                    Switch(
                      value: s.lockScreenPopupEnabled,
                      onChanged: controller.setLockScreenPopupEnabled,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.hairline),

              // Thiết bị & Nhật ký
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Thiết bị', style: AppType.bodyStrong),
                        ),
                        FilledButton(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) =>
                                _SystemLogDialog(controller: controller),
                          ),
                          style: AppButtonStyles.tonalSmall,
                          child: const Text('Nhật ký'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _DiagMetric(
                            label: 'Pin',
                            value: s.batteryPct < 0
                                ? 'Nguồn ngoài'
                                : '${s.batteryPct}%',
                          ),
                        ),
                        Expanded(
                          child: _DiagMetric(
                            label: 'RAM',
                            value: '${s.freeHeapKb} KB',
                          ),
                        ),
                        Expanded(
                          child: _DiagMetric(
                            label: 'Thẻ SD',
                            value: s.sdOk ? 'OK' : 'Chưa có',
                          ),
                        ),
                      ],
                    ),
                    if (s.batteryMv > 0) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _DiagMetric(
                              label: 'Điện áp pin',
                              value:
                                  '${(s.batteryMv / 1000).toStringAsFixed(2)} V (${s.batteryMv} mV)',
                            ),
                          ),
                          Expanded(
                            child: _DiagMetric(
                              label: 'Chân GPIO3 (÷5)',
                              value:
                                  '${(s.batteryMv / 5000).toStringAsFixed(3)} V',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.hairline),
      ),
      child: child,
    );
  }
}

class _DiagMetric extends StatelessWidget {
  const _DiagMetric({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppType.small),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.tabular(AppType.bodyStrong),
        ),
      ],
    );
  }
}

class _SystemLogDialog extends StatefulWidget {
  const _SystemLogDialog({required this.controller});

  final SpeakerController controller;

  @override
  State<_SystemLogDialog> createState() => _SystemLogDialogState();
}

class _SystemLogDialogState extends State<_SystemLogDialog> {
  String _logText = 'Đang tải...';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final text = await widget.controller.fetchSystemLog();
      if (!mounted) return;
      setState(() {
        _logText = text.isEmpty ? '(Trống)' : text;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _logText = 'Lỗi đọc nhật ký: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.bgSurface,
      title: const Text('Nhật ký', style: AppType.heading),
      content: SizedBox(
        width: 560,
        height: 360,
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.accent),
              )
            : Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.inkPrimary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SingleChildScrollView(
                  reverse: true,
                  child: SelectableText(
                    _logText,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      height: 1.4,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _logText));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Đã chép')),
            );
          },
          child: const Text('Chép'),
        ),
        TextButton(
          onPressed: _load,
          child: const Text('Tải lại'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Đóng'),
        ),
      ],
    );
  }
}
