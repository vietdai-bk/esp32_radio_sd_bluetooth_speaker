import 'dart:math' as math;

import 'package:esp32_audio_app/models/speaker_models.dart';
import 'package:esp32_audio_app/theme/app_theme.dart';
import 'package:flutter/material.dart';

/// Bespoke Hydros machined-slate acoustic deck with KY-040 radial volume scale,
/// subtle vinyl/cone rotation while playing, and crisp deck status header.
class HiFiSpeakerVisual extends StatefulWidget {
  const HiFiSpeakerVisual({
    super.key,
    required this.source,
    required this.isPlaying,
    required this.volume,
    required this.isMuted,
    this.size = 168,
    this.height = 220,
    this.statusBadge,
    this.metaBadge,
  });

  final AudioSourceMode source;
  final bool isPlaying;
  final int volume;
  final bool isMuted;
  final double size;
  final double height;
  final String? statusBadge;
  final String? metaBadge;

  @override
  State<HiFiSpeakerVisual> createState() => _HiFiSpeakerVisualState();
}

class _HiFiSpeakerVisualState extends State<HiFiSpeakerVisual>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinController;

  bool get _shouldSpin =>
      widget.isPlaying && widget.source != AudioSourceMode.bluetooth;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    );
    if (_shouldSpin) {
      _spinController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant HiFiSpeakerVisual oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldSpin && !_spinController.isAnimating) {
      _spinController.repeat();
    } else if (!_shouldSpin && _spinController.isAnimating) {
      _spinController.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    _spinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveVol =
        widget.isMuted ? 0.0 : (widget.volume.clamp(0, 100) / 100.0);
    final platterSize = math.min(widget.size, widget.height - 52);
    final statusText = widget.statusBadge ??
        (widget.source == AudioSourceMode.bluetooth
            ? 'Bluetooth'
            : (widget.isPlaying ? 'Đang phát' : 'Sẵn sàng'));

    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF19222E),
            Color(0xFF222E3E),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppColors.inkPrimary.alphaPct(0.14),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.alphaPct(0.08),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: widget.isPlaying
                            ? AppColors.accentBright
                            : Colors.white.alphaPct(0.45),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      statusText,
                      style: AppType.smallStrong.copyWith(
                        fontSize: 12,
                        color: Colors.white.alphaPct(0.92),
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (widget.metaBadge != null && widget.metaBadge!.isNotEmpty)
                Text(
                  widget.metaBadge!,
                  style: AppType.tabular(AppType.small).copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.alphaPct(0.68),
                  ),
                ),
            ],
          ),
          Expanded(
            child: Center(
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: effectiveVol),
                duration: const Duration(milliseconds: 200),
                curve: const Cubic(0.22, 1, 0.36, 1),
                builder: (context, animatedVol, _) {
                  return AnimatedBuilder(
                    animation: _spinController,
                    builder: (context, _) {
                      return SizedBox(
                        width: platterSize,
                        height: platterSize,
                        child: CustomPaint(
                          painter: _HiFiDeckPainter(
                            source: widget.source,
                            isPlaying: widget.isPlaying,
                            volumeFraction: animatedVol,
                            rotationAngle:
                                _spinController.value * math.pi * 2.0,
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HiFiDeckPainter extends CustomPainter {
  const _HiFiDeckPainter({
    required this.source,
    required this.isPlaying,
    required this.volumeFraction,
    required this.rotationAngle,
  });

  final AudioSourceMode source;
  final bool isPlaying;
  final double volumeFraction;
  final double rotationAngle;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = math.min(size.width, size.height) * 0.48;

    // 1. Machined dark outer platter disc
    final platterPaint = Paint()
      ..color = const Color(0xFF111822)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, outerR, platterPaint);

    final rimPaint = Paint()
      ..color = Colors.white.alphaPct(0.11)
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, outerR, rimPaint);

    // 2. Precision radial index ticks (echoing KY-040 rotary encoder)
    const tickCount = 36;
    const startAngle = math.pi * 0.75;
    const sweepTotal = math.pi * 1.5;

    for (var i = 0; i <= tickCount; i++) {
      final t = i / tickCount;
      final angle = startAngle + t * sweepTotal;
      final isMajor = i % 6 == 0;
      final tickInner = outerR - (isMajor ? 10 : 6);
      final tickOuter = outerR - 2;
      final p1 = Offset(
        center.dx + math.cos(angle) * tickInner,
        center.dy + math.sin(angle) * tickInner,
      );
      final p2 = Offset(
        center.dx + math.cos(angle) * tickOuter,
        center.dy + math.sin(angle) * tickOuter,
      );
      final isLit = t <= volumeFraction && volumeFraction > 0;
      final tickPaint = Paint()
        ..color = isLit
            ? AppColors.accentBright
            : Colors.white.alphaPct(isMajor ? 0.34 : 0.14)
        ..strokeWidth = isMajor ? 1.6 : 1.0
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(p1, p2, tickPaint);
    }

    // 3. Mode-specific precision inner geometry
    if (source == AudioSourceMode.sd) {
      final groovePaint = Paint()
        ..color = Colors.white.alphaPct(0.09)
        ..strokeWidth = 1.0
        ..style = PaintingStyle.stroke;
      for (final factor in [0.74, 0.62, 0.50, 0.38]) {
        canvas.drawCircle(center, outerR * factor, groovePaint);
      }
      // Subtle specular arc rotating smoothly during playback
      final highlightPaint = Paint()
        ..color = Colors.white.alphaPct(isPlaying ? 0.16 : 0.07)
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final glintRect = Rect.fromCircle(center: center, radius: outerR * 0.62);
      canvas.drawArc(
          glintRect, rotationAngle - 0.35, 0.7, false, highlightPaint);
      canvas.drawArc(glintRect, rotationAngle + math.pi - 0.35, 0.7, false,
          highlightPaint);
    } else if (source == AudioSourceMode.radio) {
      final dialTrack = Paint()
        ..color = Colors.white.alphaPct(0.08)
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final dialRect = Rect.fromCircle(center: center, radius: outerR * 0.62);
      canvas.drawArc(dialRect, startAngle, sweepTotal, false, dialTrack);

      final activeSweep = sweepTotal * volumeFraction;
      if (activeSweep > 0.01) {
        final activePaint = Paint()
          ..color = AppColors.accentBright
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawArc(dialRect, startAngle, activeSweep, false, activePaint);
      }

      final innerRing = Paint()
        ..color = Colors.white.alphaPct(0.12)
        ..strokeWidth = 1.0
        ..style = PaintingStyle.stroke;
      canvas.drawCircle(center, outerR * 0.42, innerRing);

      if (isPlaying) {
        final sweepPaint = Paint()
          ..color = AppColors.accentBright.alphaPct(0.45)
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: outerR * 0.42),
          rotationAngle,
          0.9,
          false,
          sweepPaint,
        );
      }
    } else {
      for (final factor in [0.68, 0.50]) {
        final wavePaint = Paint()
          ..color = isPlaying
              ? AppColors.accentBright.alphaPct(0.60)
              : Colors.white.alphaPct(0.18)
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        final rect = Rect.fromCircle(center: center, radius: outerR * factor);
        canvas.drawArc(rect, -math.pi * 0.28, math.pi * 0.56, false, wavePaint);
        canvas.drawArc(rect, math.pi * 0.72, math.pi * 0.56, false, wavePaint);
      }
    }

    // 4. Machined graphite center cap & amber signal spindle
    final hubPaint = Paint()
      ..color = const Color(0xFF263242)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, outerR * 0.23, hubPaint);

    final hubRim = Paint()
      ..color = isPlaying
          ? AppColors.accentBright.alphaPct(0.65)
          : Colors.white.alphaPct(0.16)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, outerR * 0.23, hubRim);

    final spindlePaint = Paint()
      ..color = isPlaying ? AppColors.accentBright : Colors.white.alphaPct(0.65)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, outerR * 0.075, spindlePaint);

    // 5. Volume indicator needle notch on hub
    final needleAngle = startAngle + sweepTotal * volumeFraction;
    final nStart = Offset(
      center.dx + math.cos(needleAngle) * (outerR * 0.12),
      center.dy + math.sin(needleAngle) * (outerR * 0.12),
    );
    final nEnd = Offset(
      center.dx + math.cos(needleAngle) * (outerR * 0.21),
      center.dy + math.sin(needleAngle) * (outerR * 0.21),
    );
    canvas.drawLine(
      nStart,
      nEnd,
      Paint()
        ..color = AppColors.accentBright
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _HiFiDeckPainter oldDelegate) {
    return oldDelegate.source != source ||
        oldDelegate.isPlaying != isPlaying ||
        oldDelegate.volumeFraction != volumeFraction ||
        oldDelegate.rotationAngle != rotationAngle;
  }
}
