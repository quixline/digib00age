// digib00age design tokens: light and dark palettes, sizes, motion and type.
// The values between the "tokens:" lines are written from src/design/tokens.json
// by src/design/build.mjs (dev/docs/STYLE_SPEC.md): change them there.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color canvas;
  final Color surfaceCard;
  final Color surfaceRaised;
  final Color surfaceSunken;
  final Color border;
  final Color borderStrong;

  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  final Color accent;
  final Color accentHover;
  final Color accentPress;
  /// The accent as words on the surfaces (v2.18 Item 3).
  final Color accentText;
  final Color onAccent;

  final Color readGreen;
  final Color favouriteGold;
  final Color favouriteText;

  // A warning notice: its words and icon, what is behind it, and its edge.
  final Color warn;
  final Color warnTint;
  final Color warnBorder;

  // The library's card face (cover cards, folder tiles, list rows).
  final Color cardTop;
  final Color cardBottom;
  final Color cardTitle;
  final Color cardMeta;
  // Other cards: issue rows and information boxes.
  final Color cardFill;

  final double pagebgBlobOpacity;

  // Under a cover in the grid and the strips.
  final Color shadowTint;
  // The cover behind an issue page's heading.
  final double backdropBlur;
  final double backdropOpacity;

  const AppColors({
    required this.canvas,
    required this.surfaceCard,
    required this.surfaceRaised,
    required this.surfaceSunken,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentHover,
    required this.accentPress,
    required this.accentText,
    required this.onAccent,
    required this.readGreen,
    required this.favouriteGold,
    required this.favouriteText,
    required this.warn,
    required this.warnTint,
    required this.warnBorder,
    required this.cardTop,
    required this.cardBottom,
    required this.cardTitle,
    required this.cardMeta,
    required this.cardFill,
    required this.pagebgBlobOpacity,
    required this.shadowTint,
    required this.backdropBlur,
    required this.backdropOpacity,
  });

  Color get accentTint => accent.withValues(alpha: 0.16);
  Color get stateReadingBlue => accent;

  static const dark = AppColors(
    // tokens:palette-dark
    canvas: Color(0xFF0D0E10),
    surfaceCard: Color(0xFF16181C),
    surfaceRaised: Color(0xFF1F2228),
    surfaceSunken: Color(0xFF2A2E36),
    border: Color(0xFF2C3038),
    borderStrong: Color(0xFF3A3F49),
    textPrimary: Color(0xFFF2F4F7),
    textSecondary: Color(0xFF9BA1AC),
    textMuted: Color(0xFF5E6470),
    accent: Color(0xFF0A5FFF),
    accentHover: Color(0xFF2E72FF),
    accentPress: Color(0xFF0048D6),
    accentText: Color(0xFF6A9CFF),
    onAccent: Color(0xFFFFFFFF),
    readGreen: Color(0xFF3FB877),
    favouriteGold: Color(0xFFF0C419),
    favouriteText: Color(0xFFF0C419),
    warn: Color(0xFFFFB547),
    warnTint: Color(0x1AFFB547),
    warnBorder: Color(0x8CFFB547),
    cardTop: Color(0xFF1B2028),
    cardBottom: Color(0xFF12161D),
    cardTitle: Color(0xFFF3ECE0),
    cardMeta: Color(0xFFC9B79F),
    cardFill: Color(0xFF13171E),
    backdropBlur: 2.0,
    backdropOpacity: 0.18,
    shadowTint: Color(0x47000000),
    pagebgBlobOpacity: 0.14,
    // end tokens
  );

  static const light = AppColors(
    // tokens:palette-light
    canvas: Color(0xFFD2EDF5),
    surfaceCard: Color(0xFFD8E3EF),
    surfaceRaised: Color(0xFFEDF0F4),
    surfaceSunken: Color(0xFFE1E6EC),
    border: Color(0xFFC8D1DC),
    borderStrong: Color(0xFFAEB9C4),
    textPrimary: Color(0xFF14161A),
    textSecondary: Color(0xFF565C66),
    textMuted: Color(0xFF888E98),
    accent: Color(0xFF0A5FFF),
    accentHover: Color(0xFF0048D6),
    accentPress: Color(0xFF0039AB),
    accentText: Color(0xFF0048D6),
    onAccent: Color(0xFFFFFFFF),
    readGreen: Color(0xFF2E9E60),
    favouriteGold: Color(0xFFF0C419),
    favouriteText: Color(0xFF7D6200),
    warn: Color(0xFF8A4B00),
    warnTint: Color(0x1F8A4B00),
    warnBorder: Color(0xFF8A4B00),
    cardTop: Color(0xFFD8E3EF),
    cardBottom: Color(0xFFD8E3EF),
    cardTitle: Color(0xFF14161A),
    cardMeta: Color(0xFF565C66),
    cardFill: Color(0xFFD8E3EF),
    backdropBlur: 3.0,
    backdropOpacity: 0.5,
    shadowTint: Color(0x47000000),
    pagebgBlobOpacity: 0.10,
    // end tokens
  );

  static AppColors of(BuildContext context) =>
      Theme.of(context).extension<AppColors>() ?? dark;

  @override
  AppColors copyWith({
    Color? canvas,
    Color? surfaceCard,
    Color? surfaceRaised,
    Color? surfaceSunken,
    Color? border,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentHover,
    Color? accentPress,
    Color? accentText,
    Color? onAccent,
    Color? readGreen,
    Color? favouriteGold,
    Color? favouriteText,
    Color? warn,
    Color? warnTint,
    Color? warnBorder,
    Color? cardTop,
    Color? cardBottom,
    Color? cardTitle,
    Color? cardMeta,
    Color? cardFill,
    double? pagebgBlobOpacity,
    Color? shadowTint,
    double? backdropBlur,
    double? backdropOpacity,
  }) {
    return AppColors(
      canvas: canvas ?? this.canvas,
      surfaceCard: surfaceCard ?? this.surfaceCard,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      surfaceSunken: surfaceSunken ?? this.surfaceSunken,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      accent: accent ?? this.accent,
      accentHover: accentHover ?? this.accentHover,
      accentPress: accentPress ?? this.accentPress,
      accentText: accentText ?? this.accentText,
      onAccent: onAccent ?? this.onAccent,
      readGreen: readGreen ?? this.readGreen,
      favouriteGold: favouriteGold ?? this.favouriteGold,
      favouriteText: favouriteText ?? this.favouriteText,
      warn: warn ?? this.warn,
      warnTint: warnTint ?? this.warnTint,
      warnBorder: warnBorder ?? this.warnBorder,
      cardTop: cardTop ?? this.cardTop,
      cardBottom: cardBottom ?? this.cardBottom,
      cardTitle: cardTitle ?? this.cardTitle,
      cardMeta: cardMeta ?? this.cardMeta,
      cardFill: cardFill ?? this.cardFill,
      pagebgBlobOpacity: pagebgBlobOpacity ?? this.pagebgBlobOpacity,
      shadowTint: shadowTint ?? this.shadowTint,
      backdropBlur: backdropBlur ?? this.backdropBlur,
      backdropOpacity: backdropOpacity ?? this.backdropOpacity,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surfaceCard: Color.lerp(surfaceCard, other.surfaceCard, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      surfaceSunken: Color.lerp(surfaceSunken, other.surfaceSunken, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentHover: Color.lerp(accentHover, other.accentHover, t)!,
      accentPress: Color.lerp(accentPress, other.accentPress, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      readGreen: Color.lerp(readGreen, other.readGreen, t)!,
      favouriteGold: Color.lerp(favouriteGold, other.favouriteGold, t)!,
      favouriteText: Color.lerp(favouriteText, other.favouriteText, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      warnTint: Color.lerp(warnTint, other.warnTint, t)!,
      warnBorder: Color.lerp(warnBorder, other.warnBorder, t)!,
      cardTop: Color.lerp(cardTop, other.cardTop, t)!,
      cardBottom: Color.lerp(cardBottom, other.cardBottom, t)!,
      cardTitle: Color.lerp(cardTitle, other.cardTitle, t)!,
      cardMeta: Color.lerp(cardMeta, other.cardMeta, t)!,
      cardFill: Color.lerp(cardFill, other.cardFill, t)!,
      pagebgBlobOpacity: pagebgBlobOpacity + (other.pagebgBlobOpacity - pagebgBlobOpacity) * t,
      shadowTint: Color.lerp(shadowTint, other.shadowTint, t)!,
      backdropBlur: backdropBlur + (other.backdropBlur - backdropBlur) * t,
      backdropOpacity: backdropOpacity + (other.backdropOpacity - backdropOpacity) * t,
    );
  }
}

class AppSpacing {
  AppSpacing._();

  // tokens:radius
  static const radiusXs = 3.0;
  static const radiusSm = 6.0;
  static const radiusMd = 8.0;
  static const radiusLg = 10.0;
  static const radiusPill = 999.0;
  // end tokens

  static const cardMin = 188.0; // was 150 — widened so 4 cards fit a row instead of 5
  static const cardGap = 14.0;
  static const coverRatio = 2 / 3;
}

/// The marks and progress bar on a cover, the same in either theme.
class AppMarks {
  AppMarks._();

  // tokens:marks
  static const star = Color(0xFFF0C419);
  static const flag = Color(0xFFFF000B);
  static const discDark = Color(0x9E000000);
  static const discLight = Color(0x99FFFFFF);
  static const track = Color(0x8C000000);
  static const progress = Color(0xFF3FB877);
  static const size = 20.0;
  static const barHeight = 4.0;
  // end tokens
}

class AppMotion {
  AppMotion._();

  // tokens:motion
  static const railDuration = Duration(milliseconds: 180);
  static const railCurve = Cubic(0.4, 0, 0.2, 1);
  static const lift = 3.0;
  // end tokens
}

// Text-style factory bound to a resolved AppColors palette — get an instance
// via AppText.of(context) rather than calling these as static members.
/// The app's text face, bundled in assets/fonts (see pubspec.yaml).
const bodyFontFamily = 'HankenGrotesk';

class AppText {
  final AppColors colors;
  const AppText(this.colors);

  static AppText of(BuildContext context) => AppText(AppColors.of(context));

  TextStyle _base({
    required double size,
    required FontWeight weight,
    double? letterSpacing,
    double? height,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: bodyFontFamily,
      fontSize: size,
      fontWeight: weight,
      letterSpacing: letterSpacing,
      height: height,
      color: color ?? colors.textPrimary,
    );
  }

  TextStyle eyebrow({Color? color}) => _base(
        size: 11,
        weight: FontWeight.w700,
        letterSpacing: 11 * 0.08,
        color: color ?? colors.textMuted,
      );

  TextStyle titleLarge({Color? color}) => _base(
        size: 32,
        weight: FontWeight.w800,
        letterSpacing: 32 * -0.02,
        height: 1.1,
        color: color ?? colors.textPrimary,
      );

  TextStyle titleMedium({Color? color}) => _base(
        size: 30,
        weight: FontWeight.w800,
        letterSpacing: 30 * -0.02,
        height: 1.1,
        color: color ?? colors.textPrimary,
      );

  TextStyle countBig({Color? color}) => _base(
        size: 22,
        weight: FontWeight.w800,
        color: color ?? colors.accent,
      );

  TextStyle body({Color? color}) => _base(
        size: 15,
        weight: FontWeight.w400,
        height: 1.7,
        color: color ?? colors.textPrimary,
      );

  TextStyle label({
    double size = 14,
    FontWeight weight = FontWeight.w700,
    Color? color,
  }) =>
      _base(size: size, weight: weight, color: color ?? colors.textPrimary);

  TextStyle meta({
    double size = 12,
    Color? color,
  }) =>
      _base(size: size, weight: FontWeight.w400, color: color ?? colors.textMuted);

  TextStyle secondary({
    double size = 14,
    Color? color,
  }) =>
      _base(size: size, weight: FontWeight.w400, color: color ?? colors.textSecondary);
}

ThemeData _buildTheme(AppColors palette, Brightness brightness) {
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: palette.accent,
      brightness: brightness,
      primary: palette.accent,
      surface: palette.surfaceCard,
    ),
    scaffoldBackgroundColor: palette.canvas,
    cardColor: palette.surfaceCard,
    dividerColor: palette.border,
    appBarTheme: AppBarTheme(
      backgroundColor: palette.surfaceCard,
      elevation: 0,
      centerTitle: false,
    ),
    tabBarTheme: const TabBarThemeData(
      dividerColor: Colors.transparent,
    ),
    // Every progress indicator is green, the reader's slider with them.
    progressIndicatorTheme:
        const ProgressIndicatorThemeData(color: AppMarks.progress),
    sliderTheme: const SliderThemeData(
      activeTrackColor: AppMarks.progress,
      thumbColor: AppMarks.progress,
    ),
    extensions: [palette],
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamily: bodyFontFamily,
      bodyColor: palette.textPrimary,
      displayColor: palette.textPrimary,
    ),
  );
}

ThemeData buildLightTheme() => _buildTheme(AppColors.light, Brightness.light);
ThemeData buildDarkTheme() => _buildTheme(AppColors.dark, Brightness.dark);
