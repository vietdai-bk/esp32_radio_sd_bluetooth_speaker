import 'package:esp32_audio_app/screens/connection_qr_screen.dart';
import 'package:esp32_audio_app/screens/player_screen.dart';
import 'package:esp32_audio_app/screens/radio_screen.dart';
import 'package:esp32_audio_app/screens/sd_library_screen.dart';
import 'package:esp32_audio_app/screens/youtube_screen.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:esp32_audio_app/widgets/mini_player_bar.dart';
import 'package:esp32_audio_app/widgets/upload_progress_banner.dart';
import 'package:flutter/material.dart';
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

class _MainShellScreenState extends State<MainShellScreen> {
  int _selectedTab = 0;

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
      body: Column(
        children: [
          Container(
            color: AppColors.bgCanvas,
            child: SafeArea(
              bottom: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 960),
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
                          if (isDesktop) ...[
                            const SizedBox(width: 32),
                            Expanded(
                              child: Row(
                                children: List.generate(_navItems.length, (i) {
                                  final active = i == _selectedTab;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 22),
                                    child: InkWell(
                                      onTap: () => _goToTab(i),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 8,
                                          horizontal: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          border: Border(
                                            bottom: BorderSide(
                                              color: active
                                                  ? AppColors.accent
                                                  : Colors.transparent,
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          _navItems[i].label,
                                          style: (active
                                                  ? AppType.bodyStrong
                                                  : AppType.body)
                                              .copyWith(
                                            color: active
                                                ? AppColors.inkPrimary
                                                : AppColors.inkMuted,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                          ] else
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
                                        style: AppType.tabular(AppType.small),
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
            ),
          ),
          const Divider(height: 1, color: AppColors.hairline),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: const UploadProgressBanner(),
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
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
                constraints: const BoxConstraints(maxWidth: 960),
                child: MiniPlayerBar(
                  onTapExpand: () => _goToTab(0),
                ),
              ),
            ),
          if (!isDesktop)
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
