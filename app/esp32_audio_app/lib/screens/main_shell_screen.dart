import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/screens/connection_qr_screen.dart';
import 'package:esp32_audio_app/screens/player_screen.dart';
import 'package:esp32_audio_app/screens/radio_screen.dart';
import 'package:esp32_audio_app/screens/sd_library_screen.dart';
import 'package:esp32_audio_app/screens/youtube_screen.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:esp32_audio_app/widgets/mini_player_bar.dart';
import 'package:esp32_audio_app/widgets/upload_progress_banner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

class MainShellScreen extends StatefulWidget {
  const MainShellScreen({super.key});

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _NavItemData {
  const _NavItemData({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class _MainShellScreenState extends State<MainShellScreen>
    with WidgetsBindingObserver {
  int _selectedTab = 0;
  String? _promptedFirmwareTag;
  bool _showingFirmwareDialog = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestNotificationPermission());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final controller = context.read<SpeakerController>();
      final ota = controller.state.otaInfo;
      if (ota != null && ota.supported && !ota.pending && !controller.otaTask.isActive) {
        controller.checkGithubFirmwareUpdate();
      }
    }
  }

  Future<void> _requestNotificationPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final status = await Permission.notification.status;
      if (!status.isGranted) {
        await Permission.notification.request();
      }
    } catch (_) {}
  }

  Future<void> _showFirmwareUpdateDialog(
    SpeakerController controller,
    OtaInfo ota,
    GithubFirmwareUpdate upd,
  ) async {
    try {
      final mb = (upd.sizeBytes / 1048576).toStringAsFixed(2);
      final shouldUpdate = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.bgSurface,
          title: Text('Có bản firmware mới (${upd.tagName})', style: AppType.heading),
          content: Text(
            'Loa đang chạy ${ota.version}. Bản mới ${upd.tagName} ($mb MB) đã phát hành trên GitHub.\n\nBạn có muốn tải về và cập nhật OTA ngay không?',
            style: AppType.body,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Để sau'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Cập nhật ngay'),
            ),
          ],
        ),
      );
      if (shouldUpdate == true && mounted) {
        _goToTab(4);
        final err = await controller.downloadAndStartGithubOta();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(err ?? 'Đã nạp OTA xong, loa đang khởi động lại...'),
            ),
          );
        }
      }
    } finally {
      _showingFirmwareDialog = false;
    }
  }

  static const List<_NavItemData> _navItems = [
    _NavItemData(
      label: 'Phát nhạc',
      icon: Icons.speaker_outlined,
      selectedIcon: Icons.speaker_rounded,
    ),
    _NavItemData(
      label: 'Thẻ SD',
      icon: Icons.sd_card_outlined,
      selectedIcon: Icons.sd_card_rounded,
    ),
    _NavItemData(
      label: 'Radio',
      icon: Icons.radio_outlined,
      selectedIcon: Icons.radio_rounded,
    ),
    _NavItemData(
      label: 'YouTube',
      icon: Icons.ondemand_video_outlined,
      selectedIcon: Icons.ondemand_video_rounded,
    ),
    _NavItemData(
      label: 'Kết nối',
      icon: Icons.settings_input_antenna_rounded,
      selectedIcon: Icons.settings_input_antenna_rounded,
    ),
  ];

  void _goToTab(int index) {
    setState(() => _selectedTab = index.clamp(0, _navItems.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final s = controller.state;
    final upd = controller.githubUpdate;
    final ota = s.otaInfo;
    if (upd != null &&
        upd.hasNewerVersion &&
        ota != null &&
        ota.supported &&
        !ota.pending &&
        !controller.otaTask.isActive &&
        !_showingFirmwareDialog &&
        _promptedFirmwareTag != upd.tagName) {
      _promptedFirmwareTag = upd.tagName;
      _showingFirmwareDialog = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showFirmwareUpdateDialog(controller, ota, upd);
      });
    }
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 840;

    final statusColor = s.deviceReachable
        ? AppColors.semanticOk
        : (s.isDemoMode ? AppColors.accent : AppColors.semanticDanger);
    final statusLabel = s.isDemoMode
        ? 'Demo'
        : (s.deviceReachable
            ? (s.wifiConnected && s.wifiSsid.isNotEmpty
                ? s.wifiSsid
                : s.espIp)
            : 'Offline');
    final batteryLabel = s.batteryPct < 0 ? 'Nguồn ngoài' : '${s.batteryPct}%';

    const pages = <Widget>[
      PlayerScreen(),
      SdLibraryScreen(),
      RadioScreen(),
      YoutubeScreen(),
      ConnectionQrScreen(),
    ];

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: isDesktop
          ? Row(
              children: [
                _DesktopSidebar(
                  items: _navItems,
                  selectedIndex: _selectedTab,
                  onSelect: _goToTab,
                  statusColor: statusColor,
                  statusLabel: statusLabel,
                  batteryPct: s.batteryPct,
                  batteryLabel: batteryLabel,
                  showBattery: s.deviceReachable || s.isDemoMode,
                ),
                const VerticalDivider(width: 1, color: AppColors.hairline),
                Expanded(
                  child: Column(
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1160),
                          child: const UploadProgressBanner(),
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1160),
                            child: IndexedStack(
                              index: _selectedTab,
                              children: pages,
                            ),
                          ),
                        ),
                      ),
                      if (_selectedTab != 0)
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1160),
                            child: MiniPlayerBar(
                              onTapExpand: () => _goToTab(0),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            )
          : Column(
              children: [
                Container(
                  color: AppColors.bgCanvas,
                  child: SafeArea(
                    bottom: false,
                    child: SizedBox(
                      height: 56,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.asset(
                                'assets/app_logo.png',
                                width: 28,
                                height: 28,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 10),
                            const Text(
                              'Hydros Speaker',
                              style: AppType.brandWordmark,
                            ),
                            const Spacer(),
                            InkWell(
                              onTap: () => _goToTab(4),
                              borderRadius: BorderRadius.circular(999),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.bgSurface,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: AppColors.hairline),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        color: statusColor,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 110),
                                      child: Text(
                                        statusLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppType.smallStrong,
                                      ),
                                    ),
                                    if (s.deviceReachable || s.isDemoMode) ...[
                                      const SizedBox(width: 5),
                                      if (s.batteryPct >= 100)
                                        const Icon(
                                          Icons.bolt_rounded,
                                          size: 16,
                                          color: AppColors.semanticOk,
                                        )
                                      else
                                        Text(
                                          '· $batteryLabel',
                                          style:
                                              AppType.tabular(AppType.small),
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1, color: AppColors.hairline),
                const UploadProgressBanner(),
                Expanded(
                  child: IndexedStack(
                    index: _selectedTab,
                    children: pages,
                  ),
                ),
                if (_selectedTab != 0)
                  MiniPlayerBar(
                    onTapExpand: () => _goToTab(0),
                  ),
                _MobileBottomBar(
                  items: _navItems,
                  selectedIndex: _selectedTab,
                  onSelect: _goToTab,
                ),
              ],
            ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    required this.statusColor,
    required this.statusLabel,
    required this.batteryPct,
    required this.batteryLabel,
    required this.showBattery,
  });

  final List<_NavItemData> items;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final Color statusColor;
  final String statusLabel;
  final int batteryPct;
  final String batteryLabel;
  final bool showBattery;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 224,
      color: AppColors.bgSurface,
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/app_logo.png',
                    width: 32,
                    height: 32,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Hydros Speaker',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.brandWordmark,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Expanded(
            child: Column(
              children: List.generate(items.length, (i) {
                final item = items[i];
                final active = i == selectedIndex;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color:
                        active ? AppColors.accentSoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      onTap: () => onSelect(i),
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              item.icon,
                              size: 20,
                              color: active
                                  ? AppColors.accentInk
                                  : AppColors.inkMuted,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                item.label,
                                style: (active
                                        ? AppType.bodyStrong
                                        : AppType.body)
                                    .copyWith(
                                  color: active
                                      ? AppColors.accentInk
                                      : AppColors.inkPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          InkWell(
            onTap: () => onSelect(4),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.bgWell,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.hairline),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      statusLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.smallStrong,
                    ),
                  ),
                  if (showBattery) ...[
                    const SizedBox(width: 4),
                    if (batteryPct >= 100)
                      const Icon(
                        Icons.bolt_rounded,
                        size: 16,
                        color: AppColors.semanticOk,
                      )
                    else
                      Text(
                        batteryLabel,
                        style: AppType.tabular(AppType.small),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileBottomBar extends StatelessWidget {
  const _MobileBottomBar({
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<_NavItemData> items;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.bgSurface,
        border: Border(top: BorderSide(color: AppColors.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: List.generate(items.length, (index) {
              final item = items[index];
              final selected = index == selectedIndex;
              return Expanded(
                child: InkWell(
                  onTap: () => onSelect(index),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: 48,
                        height: 28,
                        decoration: BoxDecoration(
                          color: selected
                              ? AppColors.accentSoft
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          selected ? item.selectedIcon : item.icon,
                          color: selected
                              ? AppColors.inkPrimary
                              : AppColors.inkMuted,
                          size: 20,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.small.copyWith(
                          color: selected
                              ? AppColors.inkPrimary
                              : AppColors.inkMuted,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
