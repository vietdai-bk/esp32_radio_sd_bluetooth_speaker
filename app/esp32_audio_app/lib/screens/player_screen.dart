import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/state/speaker_controller.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:esp32_audio_app/utils/filename_normalizer.dart';
import 'package:esp32_audio_app/widgets/hifi_turntable_visual.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class PlayerScreen extends StatelessWidget {
  const PlayerScreen({super.key});

  Future<void> _onModeTap(
    BuildContext context,
    SpeakerController controller,
    AudioSourceMode mode,
  ) async {
    final msg = await controller.setSourceMode(mode);
    if (msg != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg)),
      );
    }
  }

  static IconData _modeIcon(AudioSourceMode mode) {
    switch (mode) {
      case AudioSourceMode.sd:
        return Icons.sd_card_rounded;
      case AudioSourceMode.radio:
        return Icons.radio_rounded;
      case AudioSourceMode.bluetooth:
        return Icons.bluetooth_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SpeakerController>();
    final s = controller.state;
    final alertMessage = _buildAlertMessage(s);

    final statusBadge = s.source == AudioSourceMode.bluetooth
        ? 'Bluetooth'
        : (s.source == AudioSourceMode.radio &&
                s.status == PlaybackStatus.playing
            ? 'LIVE'
            : s.status.displayLabel);

    final metaBadge = (s.codec.isNotEmpty && s.kbps > 0)
        ? '${s.codec.toUpperCase()} · ${s.kbps}k'
        : (s.trackCount > 0 ? '${s.trackIndex}/${s.trackCount}' : null);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 760;

        if (isWide) {
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 48).clamp(0, double.infinity),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (alertMessage != null) ...[
                      _AlertStrip(
                        message: alertMessage.text,
                        isWarning: alertMessage.isWarning,
                      ),
                      const SizedBox(height: 16),
                    ],
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          flex: 5,
                          child: HiFiSpeakerVisual(
                            source: s.source,
                            isPlaying: s.status.isActive,
                            volume: s.volume,
                            isMuted: s.isMuted,
                            size: 224,
                            height: 292,
                            statusBadge: statusBadge,
                            metaBadge: metaBadge,
                          ),
                        ),
                        const SizedBox(width: 40),
                        Expanded(
                          flex: 6,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              HardwareSegmentedControl<AudioSourceMode>(
                                items: AudioSourceMode.values,
                                selected: s.source,
                                labelBuilder: (m) => m.label,
                                iconBuilder: _modeIcon,
                                onChanged: (m) =>
                                    _onModeTap(context, controller, m),
                              ),
                              const SizedBox(height: 22),
                              _TrackHeaderAndProgress(controller: controller),
                              const SizedBox(height: 22),
                              _TransportControls(
                                controller: controller,
                                centered: false,
                              ),
                              const SizedBox(height: 20),
                              _CompactVolumeBar(controller: controller),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final deckHeight = (constraints.maxHeight * 0.34).clamp(184.0, 228.0);

        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (alertMessage != null) ...[
                      _AlertStrip(
                        message: alertMessage.text,
                        isWarning: alertMessage.isWarning,
                      ),
                      const SizedBox(height: 10),
                    ],
                    HardwareSegmentedControl<AudioSourceMode>(
                      items: AudioSourceMode.values,
                      selected: s.source,
                      labelBuilder: (m) => m.label,
                      iconBuilder: _modeIcon,
                      onChanged: (m) => _onModeTap(context, controller, m),
                    ),
                    const SizedBox(height: 14),
                    HiFiSpeakerVisual(
                      source: s.source,
                      isPlaying: s.status.isActive,
                      volume: s.volume,
                      isMuted: s.isMuted,
                      size: deckHeight - 54,
                      height: deckHeight,
                      statusBadge: statusBadge,
                      metaBadge: metaBadge,
                    ),
                    const SizedBox(height: 18),
                    _TrackHeaderAndProgress(controller: controller),
                    const Spacer(),
                    const SizedBox(height: 14),
                    _TransportControls(
                      controller: controller,
                      centered: true,
                    ),
                    const Spacer(),
                    const SizedBox(height: 14),
                    _CompactVolumeBar(controller: controller),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  _AlertInfo? _buildAlertMessage(SpeakerState s) {
    if (s.lastSyncError != null) {
      return _AlertInfo(s.lastSyncError!, false);
    }
    if (!s.isDemoMode && s.deviceReachable && !s.pcfOk) {
      return const _AlertInfo('Lỗi module nút bấm HW-171', false);
    }
    if (s.batteryLow) {
      return const _AlertInfo('Pin yếu, hãy cắm sạc', false);
    }
    if (s.deviceError.isNotEmpty) {
      return _AlertInfo(s.deviceError, false);
    }
    if (s.batteryWarn > 0) {
      final msg = s.batteryWarn <= 5
          ? 'Pin rất yếu (5%)'
          : 'Pin yếu (${s.batteryWarn}%)';
      return _AlertInfo(msg, true);
    }
    return null;
  }
}

class _AlertInfo {
  const _AlertInfo(this.text, this.isWarning);
  final String text;
  final bool isWarning;
}

class _TrackHeaderAndProgress extends StatelessWidget {
  const _TrackHeaderAndProgress({required this.controller});

  final SpeakerController controller;

  String _conciseSubtitle(SpeakerState s) {
    switch (s.source) {
      case AudioSourceMode.sd:
        if (s.trackCount > 0 && s.trackIndex > 0) {
          return 'Bài ${s.trackIndex} / ${s.trackCount}';
        }
        return 'Thẻ nhớ MicroSD';
      case AudioSourceMode.radio:
        if (s.status == PlaybackStatus.connecting ||
            s.status == PlaybackStatus.buffering) {
          return s.status.displayLabel;
        }
        if (s.streamTitle.isNotEmpty) return s.streamTitle;
        if (s.trackCount > 0 && s.trackIndex > 0) {
          return 'Kênh ${s.trackIndex} / ${s.trackCount}';
        }
        return 'Internet Radio';
      case AudioSourceMode.bluetooth:
        return 'Kết nối không dây MH-M28';
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = controller.state;
    final isStoppedZero = s.status == PlaybackStatus.stopped && s.elapsedSec == 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          controller.currentDisplayTitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppType.displayTitle,
        ),
        const SizedBox(height: 4),
        Text(
          _conciseSubtitle(s),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.small,
        ),
        if (s.source == AudioSourceMode.sd) ...[
          const SizedBox(height: 14),
          _SeekableProgressBar(
            elapsedSec: s.elapsedSec,
            totalSec: s.totalSec,
            isStoppedZero: isStoppedZero,
            enabled: s.totalSec > 0 && s.currentName.isNotEmpty,
            onSeek: controller.seekTo,
          ),
        ],
      ],
    );
  }
}

class _SeekableProgressBar extends StatefulWidget {
  const _SeekableProgressBar({
    required this.elapsedSec,
    required this.totalSec,
    required this.isStoppedZero,
    required this.enabled,
    required this.onSeek,
  });

  final int elapsedSec;
  final int totalSec;
  final bool isStoppedZero;
  final bool enabled;
  final ValueChanged<int> onSeek;

  @override
  State<_SeekableProgressBar> createState() => _SeekableProgressBarState();
}

class _SeekableProgressBarState extends State<_SeekableProgressBar> {
  double? _dragSec;

  @override
  Widget build(BuildContext context) {
    final maxSec = widget.totalSec > 0 ? widget.totalSec.toDouble() : 1.0;
    final shownSec = (_dragSec ?? widget.elapsedSec.toDouble()).clamp(0.0, maxSec);
    final ratio = widget.totalSec > 0 ? (shownSec / maxSec).clamp(0.0, 1.0) : 0.0;

    return Column(
      children: [
        if (widget.enabled)
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: AppColors.accentBright,
              inactiveTrackColor: AppColors.bgWell,
              thumbColor: AppColors.accentBright,
              overlayColor: AppColors.accentBright.alphaPct(0.18),
            ),
            child: Slider(
              min: 0,
              max: maxSec,
              value: shownSec,
              onChanged: (v) => setState(() => _dragSec = v),
              onChangeEnd: (v) {
                setState(() => _dragSec = null);
                widget.onSeek(v.round());
              },
            ),
          )
        else
          _TrackProgressBar(ratio: ratio),
        const SizedBox(height: 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              widget.isStoppedZero && _dragSec == null
                  ? '--:--'
                  : FilenameNormalizer.formatDurationSeconds(shownSec.round()),
              style: AppType.tabular(AppType.small),
            ),
            Text(
              widget.totalSec > 0
                  ? FilenameNormalizer.formatDurationSeconds(widget.totalSec)
                  : '--:--',
              style: AppType.tabular(AppType.small),
            ),
          ],
        ),
      ],
    );
  }
}

class _TrackProgressBar extends StatelessWidget {
  const _TrackProgressBar({required this.ratio});

  final double ratio;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 12,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          const thumbSize = 11.0;
          final clamped = ratio.clamp(0.0, 1.0);
          final fillWidth = width * clamped;
          final thumbLeft =
              (fillWidth - thumbSize / 2).clamp(0.0, width - thumbSize);

          return Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 5,
                decoration: BoxDecoration(
                  color: AppColors.bgWell,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              if (fillWidth > 0)
                Container(
                  width: fillWidth,
                  height: 5,
                  decoration: BoxDecoration(
                    color: AppColors.accentBright,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              if (clamped > 0)
                Positioned(
                  left: thumbLeft,
                  child: Container(
                    width: thumbSize,
                    height: thumbSize,
                    decoration: BoxDecoration(
                      color: AppColors.accentBright,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.bgCanvas,
                        width: 1.8,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TransportControls extends StatelessWidget {
  const _TransportControls({
    required this.controller,
    required this.centered,
  });

  final SpeakerController controller;
  final bool centered;

  Future<void> _runAction(
    BuildContext context,
    Future<String?> Function() action,
  ) async {
    final err = await action();
    if (err != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = controller.state;
    final isBt = s.source == AudioSourceMode.bluetooth;
    final isRadio = s.source == AudioSourceMode.radio;
    final isBusyNet = s.status == PlaybackStatus.connecting ||
        s.status == PlaybackStatus.buffering;
    final isActive = s.status.isActive;
    final canControl = !isBt && !s.batteryLow;

    if (isBt) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: AppColors.bgSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.hairline),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.bluetooth_audio_rounded,
              size: 18,
              color: AppColors.accentInk,
            ),
            SizedBox(width: 8),
            Flexible(
              child: Text(
                'Điều khiển nhạc trực tiếp trên điện thoại',
                style: AppType.smallStrong,
              ),
            ),
          ],
        ),
      );
    }

    return Row(
      mainAxisAlignment:
          centered ? MainAxisAlignment.center : MainAxisAlignment.start,
      children: [
        IconButton(
          onPressed: canControl
              ? () => _runAction(context, controller.previousItem)
              : null,
          style: IconButton.styleFrom(
            backgroundColor: AppColors.bgSurface,
            foregroundColor: AppColors.inkPrimary,
            side: const BorderSide(color: AppColors.hairline),
            fixedSize: const Size(52, 52),
            padding: EdgeInsets.zero,
            alignment: Alignment.center,
          ),
          icon: const Icon(Icons.skip_previous_rounded, size: 26),
        ),
        const SizedBox(width: 24),
        DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: (isActive ? AppColors.accent : AppColors.inkPrimary)
                    .alphaPct(isActive ? 0.28 : 0.16),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: FilledButton(
            onPressed: canControl
                ? () => _runAction(context, controller.togglePlayPause)
                : null,
            style: FilledButton.styleFrom(
              backgroundColor:
                  isActive ? AppColors.accentBright : AppColors.inkPrimary,
              foregroundColor: isActive ? AppColors.inkPrimary : Colors.white,
              shape: const CircleBorder(),
              minimumSize: const Size(68, 68),
              fixedSize: const Size(68, 68),
              padding: EdgeInsets.zero,
              alignment: Alignment.center,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              elevation: 0,
            ),
            child: Center(
              child: isBusyNet
                  ? SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: isActive ? AppColors.inkPrimary : Colors.white,
                      ),
                    )
                  : Icon(
                      isActive
                          ? (isRadio ? Icons.stop_rounded : Icons.pause_rounded)
                          : Icons.play_arrow_rounded,
                      size: 34,
                    ),
            ),
          ),
        ),
        const SizedBox(width: 24),
        IconButton(
          onPressed: canControl
              ? () => _runAction(context, controller.nextItem)
              : null,
          style: IconButton.styleFrom(
            backgroundColor: AppColors.bgSurface,
            foregroundColor: AppColors.inkPrimary,
            side: const BorderSide(color: AppColors.hairline),
            fixedSize: const Size(52, 52),
            padding: EdgeInsets.zero,
            alignment: Alignment.center,
          ),
          icon: const Icon(Icons.skip_next_rounded, size: 26),
        ),
      ],
    );
  }
}

class _CompactVolumeBar extends StatelessWidget {
  const _CompactVolumeBar({required this.controller});

  final SpeakerController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.state;

    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: s.isMuted ? 'Bật tiếng' : 'Tắt tiếng',
            onPressed: controller.toggleMute,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            icon: Icon(
              s.isMuted || s.volume == 0
                  ? Icons.volume_off_rounded
                  : s.volume < 45
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
              color: s.isMuted ? AppColors.semanticDanger : AppColors.inkPrimary,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: 'Giảm 5%',
            onPressed: () => controller.stepVolume(-5),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: const Icon(
              Icons.remove_rounded,
              color: AppColors.inkMuted,
              size: 18,
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: (s.isMuted ? 0 : s.volume).toDouble(),
                min: 0,
                max: 100,
                divisions: 20,
                onChanged: (v) => controller.setVolume(v.round()),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Tăng 5%',
            onPressed: () => controller.stepVolume(5),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: const Icon(
              Icons.add_rounded,
              color: AppColors.inkMuted,
              size: 18,
            ),
          ),
          SizedBox(
            width: 42,
            child: Text(
              s.isMuted ? '0%' : '${s.volume}%',
              textAlign: TextAlign.right,
              style: AppType.tabular(AppType.smallStrong).copyWith(
                color: s.isMuted ? AppColors.semanticDanger : AppColors.accentInk,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AlertStrip extends StatelessWidget {
  const _AlertStrip({
    required this.message,
    required this.isWarning,
  });

  final String message;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final color =
        isWarning ? AppColors.semanticWarning : AppColors.semanticDanger;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.alphaPct(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.alphaPct(0.25)),
      ),
      child: Text(
        message,
        style: AppType.smallStrong.copyWith(color: color),
      ),
    );
  }
}
