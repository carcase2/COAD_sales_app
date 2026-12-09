// lib/theme/app_theme.dart
import 'package:coad_customer_calls/theme/app_tokens.dart';
import 'package:flutter/material.dart';

/// 영업 현장용 — 가독성·대비·원탭 액션 위주의 Material 3 테마
/// (테슬라 앱: 상태 우선 · 큰 터치 · 최소 크롬)
class AppTheme {
  AppTheme._();

  // 세련된 슬레이트-인디고 베이스 톤
  static const Color _seed = Color(0xFF4F46E5);

  static TextStyle? _scaled(TextStyle? style, double factor) {
    if (style == null) return null;
    final size = style.fontSize;
    if (size == null) return style;
    return style.copyWith(fontSize: size * factor);
  }

  static TextTheme _scaleTextTheme(TextTheme theme, double factor) {
    return theme.copyWith(
      displayLarge: _scaled(theme.displayLarge, factor),
      displayMedium: _scaled(theme.displayMedium, factor),
      displaySmall: _scaled(theme.displaySmall, factor),
      headlineLarge: _scaled(theme.headlineLarge, factor),
      headlineMedium: _scaled(theme.headlineMedium, factor),
      headlineSmall: _scaled(theme.headlineSmall, factor),
      titleLarge: _scaled(theme.titleLarge, factor),
      titleMedium: _scaled(theme.titleMedium, factor),
      titleSmall: _scaled(theme.titleSmall, factor),
      bodyLarge: _scaled(theme.bodyLarge, factor),
      bodyMedium: _scaled(theme.bodyMedium, factor),
      bodySmall: _scaled(theme.bodySmall, factor),
      labelLarge: _scaled(theme.labelLarge, factor),
      labelMedium: _scaled(theme.labelMedium, factor),
      labelSmall: _scaled(theme.labelSmall, factor),
    );
  }

  static ThemeData _build({
    required Brightness brightness,
    required ColorScheme colorScheme,
    required TextTheme baseTextTheme,
  }) {
    final textTheme = _scaleTextTheme(baseTextTheme, 0.92);

    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    );

    final isDark = brightness == Brightness.dark;
    final cardColor = isDark
        ? colorScheme.surfaceContainerLow
        : colorScheme.surfaceContainerLowest;
    final appBarBg = isDark
        ? colorScheme.surfaceContainerLow
        : colorScheme.surfaceContainerLowest;
    final inputFill = isDark
        ? colorScheme.surfaceContainerLow
        : colorScheme.surfaceContainerLowest;
    final navBg = isDark
        ? colorScheme.surfaceContainer
        : colorScheme.surfaceContainerLow;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      textTheme: textTheme,
      scaffoldBackgroundColor: colorScheme.surface,
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        backgroundColor: appBarBg,
        foregroundColor: colorScheme.onSurface,
        titleTextStyle: textTheme.titleMedium?.copyWith(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: colorScheme.onSurface,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        color: cardColor,
        margin: EdgeInsets.zero,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          minimumSize: const Size(64, AppTokens.primaryCtaHeight),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 15,
            letterSpacing: -0.2,
          ),
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, AppTokens.primaryCtaHeight),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(
            AppTokens.minTouchTarget,
            AppTokens.minTouchTarget,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          foregroundColor: colorScheme.onSurfaceVariant,
        ),
      ),
      // FadeUpwards — 짧고 가벼운 화면 전환 (const 가능)
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
      // InkSparkle 은 프래그먼트 셰이더라 첫 탭 때 셰이더 컴파일 끊김이 생기고
      // 저사양 안드로이드에서 매 탭 비용도 크다 — 가벼운 InkRipple 로.
      splashFactory: InkRipple.splashFactory,
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
        backgroundColor: colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        selectedColor: colorScheme.primaryContainer.withValues(alpha: 0.55),
        labelStyle: textTheme.labelMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: textTheme.labelMedium?.copyWith(
          color: colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: WidgetStatePropertyAll(
            textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ),
      listTileTheme: ListTileThemeData(
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        iconColor: colorScheme.onSurfaceVariant,
        textColor: colorScheme.onSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: inputFill,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 16,
        ),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(
            color: colorScheme.primary.withValues(alpha: 0.5),
            width: 1.5,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(
            color: colorScheme.error.withValues(alpha: 0.5),
            width: 1.5,
          ),
        ),
        labelStyle: TextStyle(
          color: colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
        hintStyle: TextStyle(
          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          fontSize: 14,
        ),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) {
          return TextStyle(
            color: states.contains(WidgetState.focused)
                ? colorScheme.primary
                : colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          );
        }),
      ),
      navigationBarTheme: NavigationBarThemeData(
        elevation: 0,
        backgroundColor: navBg,
        height: 68,
        indicatorColor: colorScheme.primaryContainer.withValues(alpha: 0.62),
        labelTextStyle: WidgetStateTextStyle.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
            color: selected
                ? colorScheme.primary
                : colorScheme.onSurfaceVariant,
          );
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        elevation: 4,
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        thickness: 1,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        backgroundColor: isDark
            ? colorScheme.surfaceContainerHigh
            : colorScheme.surfaceContainerLowest,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark
            ? colorScheme.surfaceContainerHigh
            : colorScheme.surfaceContainerLowest,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        elevation: 2,
        backgroundColor: colorScheme.primaryContainer,
        foregroundColor: colorScheme.onPrimaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }

  /// 테마는 한 번만 만든다 — 테마 모드 전환 등으로 앱 루트가 다시 빌드될 때
  /// ColorScheme.fromSeed(톤 팔레트 계산)를 반복하지 않도록 캐시.
  static final ThemeData lightTheme = light();
  static final ThemeData darkTheme = dark();

  static ThemeData light() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.light,
      surface: const Color(0xFFF6F8FC),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
    );

    final baseTextTheme =
        Typography.material2021(platform: TargetPlatform.android).black
            .apply(
              bodyColor: const Color(0xFF1E2430),
              displayColor: const Color(0xFF111827),
            )
            .copyWith(
              titleLarge: const TextStyle(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
              titleMedium: const TextStyle(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
              bodyLarge: const TextStyle(
                fontSize: 16,
                height: 1.5,
                letterSpacing: -0.1,
              ),
              bodyMedium: const TextStyle(
                fontSize: 15,
                height: 1.5,
                letterSpacing: -0.1,
              ),
              labelLarge: const TextStyle(
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            );

    return _build(
      brightness: Brightness.light,
      colorScheme: colorScheme,
      baseTextTheme: baseTextTheme,
    );
  }

  static ThemeData dark() {
    // 테슬라식 깊은 다크 — 대비 높은 표면, 낮은 채도
    final colorScheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.dark,
      surface: const Color(0xFF0B0C10),
      surfaceContainerLowest: const Color(0xFF14161C),
    );

    final baseTextTheme =
        Typography.material2021(platform: TargetPlatform.android).white
            .apply(
              bodyColor: colorScheme.onSurface,
              displayColor: colorScheme.onSurface,
            )
            .copyWith(
              titleLarge: TextStyle(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: colorScheme.onSurface,
              ),
              titleMedium: TextStyle(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: colorScheme.onSurface,
              ),
              bodyLarge: TextStyle(
                fontSize: 16,
                height: 1.5,
                letterSpacing: -0.1,
                color: colorScheme.onSurface,
              ),
              bodyMedium: TextStyle(
                fontSize: 15,
                height: 1.5,
                letterSpacing: -0.1,
                color: colorScheme.onSurface,
              ),
              labelLarge: TextStyle(
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
                color: colorScheme.onSurface,
              ),
            );

    return _build(
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      baseTextTheme: baseTextTheme,
    );
  }
}
