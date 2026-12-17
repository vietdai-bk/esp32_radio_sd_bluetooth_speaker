import 'package:flutter/material.dart';

extension ColorAlphaExt on Color {
  /// Compatible across Flutter 3.x without using deprecated withOpacity.
  Color alphaPct(double opacity) {
    final alpha = (opacity.clamp(0.0, 1.0) * 255).round();
    return withAlpha(alpha);
  }
}

/// Cohesive Warm Stone + Deep Slate + Logo Amber palette derived from app_logo.png
class AppColors {
  const AppColors._();

  static const Color bgCanvas = Color(0xFFF6F5F1);
  static const Color bgSurface = Color(0xFFFFFFFF);
  static const Color bgWell = Color(0xFFECEAE3);
  static const Color hairline = Color(0xFFE5E3DC);

  static const Color inkPrimary = Color(0xFF19222E);
  static const Color inkMuted = Color(0xFF616A77);

  static const Color accent = Color(0xFFD99B00);
  static const Color accentBright = Color(0xFFF5B800);
  static const Color accentSoft = Color(0xFFFEF7DC);
  static const Color accentInk = Color(0xFF7A5300);

  static const Color semanticOk = Color(0xFF1E7E45);
  static const Color semanticWarning = Color(0xFFB4690E);
  static const Color semanticDanger = Color(0xFFC62828);
}

class AppButtonStyles {
  const AppButtonStyles._();

  static ButtonStyle get tonal => FilledButton.styleFrom(
        backgroundColor: AppColors.bgWell,
        foregroundColor: AppColors.inkPrimary,
        elevation: 0,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        textStyle: AppType.smallStrong,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      );

  static ButtonStyle get tonalSmall => FilledButton.styleFrom(
        backgroundColor: AppColors.bgWell,
        foregroundColor: AppColors.inkPrimary,
        elevation: 0,
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        textStyle: AppType.smallStrong,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
        ),
      );
}

class AppType {
  const AppType._();

  static const String fontFamily = 'Plus Jakarta Sans';

  static const TextStyle brandWordmark = TextStyle(
    fontFamily: fontFamily,
    fontSize: 18,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.35,
    color: AppColors.inkPrimary,
    height: 1.2,
  );

  static const TextStyle displayTitle = TextStyle(
    fontFamily: fontFamily,
    fontSize: 20,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.35,
    color: AppColors.inkPrimary,
    height: 1.24,
  );

  static const TextStyle heading = TextStyle(
    fontFamily: fontFamily,
    fontSize: 21,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    color: AppColors.inkPrimary,
    height: 1.24,
  );

  static const TextStyle body = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    fontWeight: FontWeight.w400,
    color: AppColors.inkPrimary,
    height: 1.4,
  );

  static const TextStyle bodyStrong = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: AppColors.inkPrimary,
    height: 1.38,
  );

  static const TextStyle small = TextStyle(
    fontFamily: fontFamily,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: AppColors.inkMuted,
    height: 1.38,
  );

  static const TextStyle smallStrong = TextStyle(
    fontFamily: fontFamily,
    fontSize: 13,
    fontWeight: FontWeight.w600,
    color: AppColors.inkPrimary,
    height: 1.35,
  );

  static TextStyle tabular(TextStyle base) {
    return base.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}

class AppTheme {
  const AppTheme._();

  static ThemeData get lightTheme {
    final base = ThemeData.light(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: AppColors.bgCanvas,
      colorScheme: const ColorScheme.light(
        primary: AppColors.inkPrimary,
        secondary: AppColors.accent,
        surface: AppColors.bgSurface,
        error: AppColors.semanticDanger,
        onPrimary: Colors.white,
        onSecondary: AppColors.inkPrimary,
        onSurface: AppColors.inkPrimary,
      ),
      textTheme: base.textTheme.apply(
        fontFamily: AppType.fontFamily,
        bodyColor: AppColors.inkPrimary,
        displayColor: AppColors.inkPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.bgCanvas,
        foregroundColor: AppColors.inkPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: AppType.heading,
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.hairline,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.bgCanvas,
        hintStyle: AppType.small,
        labelStyle: AppType.small,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.inkPrimary, width: 1.4),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.accent,
        inactiveTrackColor: AppColors.hairline,
        thumbColor: AppColors.inkPrimary,
        overlayColor: AppColors.accent.alphaPct(0.14),
        trackHeight: 4,
        tickMarkShape: SliderTickMarkShape.noTickMark,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return AppColors.inkPrimary;
          }
          return AppColors.hairline;
        }),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.inkPrimary,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: AppType.bodyStrong,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.inkPrimary,
          side: const BorderSide(color: AppColors.hairline),
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          textStyle: AppType.bodyStrong,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.accentInk,
          textStyle: AppType.smallStrong,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.inkPrimary,
        contentTextStyle: AppType.small.copyWith(color: Colors.white),
        actionTextColor: AppColors.accentBright,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }
}

class HardwareSegmentedControl<T> extends StatelessWidget {
  const HardwareSegmentedControl({
    super.key,
    required this.items,
    required this.selected,
    required this.labelBuilder,
    required this.onChanged,
    this.iconBuilder,
  });

  final List<T> items;
  final T selected;
  final String Function(T item) labelBuilder;
  final ValueChanged<T> onChanged;
  final IconData Function(T item)? iconBuilder;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.bgWell,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: items.map((item) {
          final isSelected = item == selected;
          final fgColor =
              isSelected ? AppColors.inkPrimary : AppColors.inkMuted;
          final icon = iconBuilder?.call(item);
          return Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(item),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: const Cubic(0.22, 1, 0.36, 1),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color:
                      isSelected ? AppColors.bgSurface : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  border: isSelected
                      ? Border.all(color: AppColors.hairline)
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 15, color: fgColor),
                      const SizedBox(width: 6),
                    ],
                    Flexible(
                      child: Text(
                        labelBuilder(item),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: (isSelected ? AppType.smallStrong : AppType.small)
                            .copyWith(color: fgColor),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
