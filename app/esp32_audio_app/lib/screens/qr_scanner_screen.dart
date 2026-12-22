import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/services/wifi_connect_service.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:esp32_audio_app/utils/qr_parser.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final MobileScannerController _scannerController = MobileScannerController(
    autoStart: false,
    detectionSpeed: DetectionSpeed.normal,
  );
  bool _isProcessing = false;
  bool _torchOn = false;
  bool _permissionDenied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureCameraAndStart());
  }

  Future<void> _ensureCameraAndStart() async {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      try {
        var status = await Permission.camera.status;
        if (!status.isGranted) {
          status = await Permission.camera.request();
        }
        if (!status.isGranted) {
          if (mounted) setState(() => _permissionDenied = true);
          return;
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _permissionDenied = false);
    try {
      await _scannerController.start();
    } catch (_) {}
  }

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  void _onBarcodeDetected(BarcodeCapture capture) {
    if (_isProcessing || capture.barcodes.isEmpty) return;
    final raw = capture.barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;
    _handleRawQr(raw);
  }

  Future<void> _handleRawQr(String raw) async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);

    final payload = QrConnectionParser.parse(raw);
    if (!mounted) return;

    if (payload.isSpeakerApWifi) {
      await _handleSpeakerApQr(payload);
    } else {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppColors.bgSurface,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) => _QrResultSheet(
          payload: payload,
          onConfirm: () async {
            final controller = context.read<SpeakerController>();
            final summary = await controller.applyQrPayload(payload);
            if (!ctx.mounted) return;
            Navigator.of(ctx).pop();
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(summary)),
            );
            if (payload.type != QrPayloadType.unknown) {
              Navigator.of(context).pop();
            }
          },
        ),
      );
    }

    if (mounted) {
      setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleSpeakerApQr(QrConnectionPayload payload) async {
    final ssid = payload.wifiSsid ?? '';
    final pass = payload.wifiPassword ?? '';
    final controller = context.read<SpeakerController>();

    final connected = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppColors.bgSurface,
      isScrollControlled: true,
      isDismissible: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _ApConnectingSheet(ssid: ssid, password: pass),
    );

    if (!mounted || connected != true) return;

    await controller.connectToApSetupMode();
    if (!mounted) return;

    final provisionedMsg = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.bgSurface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _WifiProvisionSheet(apSsid: ssid),
    );

    if (!mounted) return;
    if (provisionedMsg != null && provisionedMsg.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(provisionedMsg)),
      );
      Navigator.of(context).pop();
    }
  }

  Future<void> _showManualPasteDialog() async {
    final textCtrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgSurface,
        title: const Text('Nhập chuỗi QR thủ công', style: AppType.heading),
        content: TextField(
          controller: textCtrl,
          style: AppType.body,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText:
                'WIFI:T:WPA;S:LOA-A1B2;P:12345678;;\nhoặc http://192.168.1.105',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(textCtrl.text.trim()),
            child: const Text('Phân tích QR'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    if (raw != null && raw.isNotEmpty) {
      await _handleRawQr(raw);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: AppBar(
        title: const Text('Quét QR cài đặt loa'),
        actions: [
          IconButton(
            tooltip: 'Bật hoặc tắt đèn flash',
            onPressed: () async {
              await _scannerController.toggleTorch();
              if (mounted) {
                setState(() => _torchOn = !_torchOn);
              }
            },
            icon: Icon(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
              color: _torchOn ? AppColors.accent : AppColors.inkPrimary,
            ),
          ),
          IconButton(
            tooltip: 'Đổi camera',
            onPressed: _scannerController.switchCamera,
            icon: const Icon(Icons.cameraswitch_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                MobileScanner(
                  controller: _scannerController,
                  onDetect: _onBarcodeDetected,
                  errorBuilder: (ctx, error, _) => Container(
                    color: AppColors.inkPrimary,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.qr_code_scanner_rounded,
                          size: 56,
                          color: Colors.white,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _permissionDenied
                              ? 'Ứng dụng chưa có quyền Camera.'
                              : 'Không thể mở camera (${error.errorCode.name}).',
                          textAlign: TextAlign.center,
                          style:
                              AppType.bodyStrong.copyWith(color: Colors.white),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          error.errorDetails?.message ??
                              'Bạn có thể cấp quyền camera hoặc nhập chuỗi QR thủ công bên dưới.',
                          textAlign: TextAlign.center,
                          style: AppType.small.copyWith(
                            color: Colors.white.alphaPct(0.72),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: _ensureCameraAndStart,
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Text('Thử lại'),
                            ),
                            OutlinedButton.icon(
                              onPressed: openAppSettings,
                              icon: const Icon(Icons.settings_rounded, size: 18),
                              label: const Text('Cài đặt quyền'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (_permissionDenied)
                  Container(
                    color: AppColors.inkPrimary,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.videocam_off_rounded,
                          size: 56,
                          color: Colors.white,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Cần cấp quyền Camera để quét mã QR.',
                          textAlign: TextAlign.center,
                          style:
                              AppType.bodyStrong.copyWith(color: Colors.white),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: _ensureCameraAndStart,
                              icon: const Icon(Icons.camera_alt_rounded, size: 18),
                              label: const Text('Cấp quyền Camera'),
                            ),
                            OutlinedButton.icon(
                              onPressed: openAppSettings,
                              icon: const Icon(Icons.settings_rounded, size: 18),
                              label: const Text('Cài đặt'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                Center(
                  child: Container(
                    width: 230,
                    height: 230,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: AppColors.accent,
                        width: 2.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: AppColors.bgSurface,
              border: Border(top: BorderSide(color: AppColors.hairline)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Quét QR trên màn hình loa',
                    style: AppType.bodyStrong,
                  ),
                ),
                TextButton(
                  onPressed: _showManualPasteDialog,
                  child: const Text('Nhập tay'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QrResultSheet extends StatelessWidget {
  const _QrResultSheet({
    required this.payload,
    required this.onConfirm,
  });

  final QrConnectionPayload payload;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final isKnown = payload.type != QrPayloadType.unknown;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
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
          Text(_titleForType(payload), style: AppType.heading),
          const SizedBox(height: 14),
          if (payload.isSpeakerApWifi) ...[
            Text('Tên Wi-Fi loa: ${payload.wifiSsid}', style: AppType.bodyStrong),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Mật khẩu: ${payload.wifiPassword ?? ''}',
                    style: AppType.tabular(AppType.body),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: payload.wifiPassword ?? ''),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Đã chép mật khẩu AP')),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Chép MK'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Vào Wi-Fi này rồi bấm nút dưới để nối 192.168.4.1.',
              style: AppType.small,
            ),
            const SizedBox(height: 16),
          ] else ...[
            if ((payload.espHost ?? '').isNotEmpty) ...[
              Text(
                'Địa chỉ loa: ${payload.espHost}',
                style: AppType.tabular(AppType.bodyStrong),
              ),
              const SizedBox(height: 10),
            ],
            if (payload.hasWifi) ...[
              const Text('Gửi cấu hình Wi-Fi nhà cho loa',
                  style: AppType.bodyStrong),
              const SizedBox(height: 4),
              Text('SSID: ${payload.wifiSsid}', style: AppType.body),
              Text(
                'Bảo mật: ${payload.wifiSecurity ?? 'WPA'} · Mật khẩu: ${(payload.wifiPassword ?? '').isEmpty ? 'Không có' : 'Đã điền'}',
                style: AppType.small,
              ),
              const SizedBox(height: 16),
            ],
          ],
          if (!isKnown) ...[
            Text(
              'Nội dung QR chưa đúng định dạng Wi-Fi hoặc IP:\n${payload.raw}',
              style: AppType.body.copyWith(color: AppColors.inkMuted),
            ),
            const SizedBox(height: 16),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: isKnown ? onConfirm : () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              child: Text(_confirmLabel(payload)),
            ),
          ),
        ],
      ),
    );
  }

  String _titleForType(QrConnectionPayload p) {
    if (p.isSpeakerApWifi) return 'Wi-Fi cài đặt của Hydros Speaker';
    switch (p.type) {
      case QrPayloadType.hostUrl:
        return 'Phát hiện địa chỉ IP của loa';
      case QrPayloadType.wifi:
        return 'Phát hiện mã QR Wi-Fi';
      case QrPayloadType.bluetooth:
        return 'Phát hiện mã QR Bluetooth';
      case QrPayloadType.combined:
        return 'Mã QR kết nối loa';
      case QrPayloadType.unknown:
        return 'Không nhận diện được mã QR';
    }
  }

  String _confirmLabel(QrConnectionPayload p) {
    if (p.isSpeakerApWifi) return 'Mở kết nối AP (192.168.4.1)';
    if (p.type == QrPayloadType.hostUrl) return 'Kết nối tới IP này';
    if (p.hasWifi) return 'Gửi Wi-Fi này cho loa';
    if (p.type == QrPayloadType.unknown) return 'Đóng';
    return 'Áp dụng';
  }
}

class _ApConnectingSheet extends StatefulWidget {
  const _ApConnectingSheet({
    required this.ssid,
    required this.password,
  });

  final String ssid;
  final String password;

  @override
  State<_ApConnectingSheet> createState() => _ApConnectingSheetState();
}

class _ApConnectingSheetState extends State<_ApConnectingSheet> {
  bool _connecting = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _attemptConnect();
  }

  Future<void> _attemptConnect() async {
    if (mounted) {
      setState(() {
        _connecting = true;
        _failed = false;
      });
    }
    final ok = await WifiConnectService.connectToAp(
      ssid: widget.ssid,
      password: widget.password,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      if (widget.password.isNotEmpty) {
        Clipboard.setData(ClipboardData(text: widget.password));
      }
      setState(() {
        _connecting = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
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
          const Text('Kết nối Wi-Fi của loa', style: AppType.heading),
          const SizedBox(height: 12),
          Text('Wi-Fi: ${widget.ssid}', style: AppType.bodyStrong),
          if (widget.password.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Mật khẩu: ${widget.password}',
                    style: AppType.tabular(AppType.body),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: widget.password));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Đã chép mật khẩu AP')),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Chép MK'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          if (_connecting) ...[
            const Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Đang kết nối vào Wi-Fi loa... Hãy bấm "Kết nối" nếu máy hỏi.',
                    style: AppType.small,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Hủy'),
              ),
            ),
          ] else if (_failed) ...[
            Text(
              'Chưa tự kết nối được (đã chép sẵn mật khẩu). Bạn có thể thử lại hoặc tự vào Wi-Fi loa rồi bấm "Đã kết nối".',
              style: AppType.small.copyWith(color: AppColors.semanticWarning),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _attemptConnect,
                    child: const Text('Thử lại'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Đã kết nối'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Đóng'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _WifiProvisionSheet extends StatefulWidget {
  const _WifiProvisionSheet({required this.apSsid});

  final String apSsid;

  @override
  State<_WifiProvisionSheet> createState() => _WifiProvisionSheetState();
}

class _WifiProvisionSheetState extends State<_WifiProvisionSheet> {
  final TextEditingController _ssidCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<SpeakerController>().scanNearbyWifis();
    });
  }

  @override
  void dispose() {
    _ssidCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ssid = _ssidCtrl.text.trim();
    if (ssid.isEmpty) {
      setState(() => _error = 'Vui lòng nhập hoặc chọn tên Wi-Fi.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final controller = context.read<SpeakerController>();
    final res = await controller.provisionWifiAndCaptureIp(
      ssid: ssid,
      password: _passCtrl.text,
    );
    if (!mounted) return;
    if (res.message.startsWith('Lỗi') ||
        res.message.startsWith('Tên Wi-Fi') ||
        res.message.startsWith('Mật khẩu')) {
      setState(() {
        _submitting = false;
        _error = res.message;
      });
      return;
    }
    Navigator.of(context).pop(res.message);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
      child: SingleChildScrollView(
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
            const Text('Cấu hình Wi-Fi cho loa', style: AppType.heading),
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  size: 16,
                  color: AppColors.semanticOk,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Đã kết nối ${widget.apSsid} (192.168.4.1)',
                    style: AppType.smallStrong.copyWith(
                      color: AppColors.semanticOk,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: controller.isScanningWifi || _submitting
                      ? null
                      : controller.scanNearbyWifis,
                  icon: controller.isScanningWifi
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.radar_rounded, size: 16),
                  label: const Text('Quét'),
                ),
              ],
            ),
            if (controller.scannedWifis.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final ap in controller.scannedWifis.take(8))
                    ActionChip(
                      avatar: Icon(
                        ap.isOpen
                            ? Icons.wifi_rounded
                            : Icons.wifi_lock_rounded,
                        size: 15,
                      ),
                      label: Text(ap.ssid, style: AppType.smallStrong),
                      onPressed: _submitting
                          ? null
                          : () {
                              _ssidCtrl.text = ap.ssid;
                              if (ap.isOpen) _passCtrl.clear();
                              setState(() => _error = null);
                            },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _ssidCtrl,
              enabled: !_submitting,
              style: AppType.body,
              decoration: const InputDecoration(
                labelText: 'Tên Wi-Fi (SSID)',
                prefixIcon: Icon(Icons.wifi_rounded),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _passCtrl,
              enabled: !_submitting,
              obscureText: _obscure,
              style: AppType.body,
              decoration: InputDecoration(
                labelText: 'Mật khẩu Wi-Fi',
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                  ),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: AppType.small.copyWith(color: AppColors.semanticDanger),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: _submitting
                    ? const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(width: 10),
                          Text('Đang gửi và lấy IP mới...'),
                        ],
                      )
                    : const Text('Gửi cho loa kết nối'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
