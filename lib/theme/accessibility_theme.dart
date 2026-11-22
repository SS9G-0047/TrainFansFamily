import 'dart:math';

import 'package:flutter/material.dart';

import 'a11y_color.dart';

/// 构建 WCAG 2.1 AAA 合格的 ThemeData。
ThemeData buildAccessibleTheme(ColorScheme baseScheme, AAAStatusColors status) {
  final scheme = baseScheme;
  final isDark = scheme.brightness == Brightness.dark;

  final focusColor = scheme.primary;
  final highlightColor = scheme.primary.withValues(alpha: 0.12);
  final disabledColor = scheme.onSurface.withValues(alpha: 0.38);

  // —— TextTheme ——
  TextTheme styleTheme(TextTheme raw) {
    TextStyle build(TextStyle? ts, {double minHeight = 1.5, double minFontSize = 12}) {
      final t = ts ?? const TextStyle();
      final fontSize = max(t.fontSize ?? 14.0, minFontSize);
      final height = max(t.height ?? 1.2, minHeight);
      return TextStyle(
        color: t.color ?? scheme.onSurface,
        fontSize: fontSize,
        height: height,
        fontWeight: t.fontWeight,
        letterSpacing: t.letterSpacing,
        fontFamily: t.fontFamily,
      );
    }

    return TextTheme(
      displayLarge: build(raw.displayLarge, minFontSize: 20),
      displayMedium: build(raw.displayMedium, minFontSize: 18),
      displaySmall: build(raw.displaySmall, minFontSize: 16),
      headlineLarge: build(raw.headlineLarge, minFontSize: 18),
      headlineMedium: build(raw.headlineMedium, minFontSize: 16),
      headlineSmall: build(raw.headlineSmall, minFontSize: 14),
      titleLarge: build(raw.titleLarge, minFontSize: 14),
      titleMedium: build(raw.titleMedium, minFontSize: 14),
      titleSmall: build(raw.titleSmall, minFontSize: 12),
      bodyLarge: build(raw.bodyLarge, minFontSize: 14),
      bodyMedium: build(raw.bodyMedium, minFontSize: 14),
      bodySmall: build(raw.bodySmall, minFontSize: 12),
      labelLarge: build(raw.labelLarge, minFontSize: 14),
      labelMedium: build(raw.labelMedium, minFontSize: 12),
      labelSmall: build(raw.labelSmall, minFontSize: 12),
    );
  }

  final textTheme = styleTheme(ThemeData.light().textTheme.apply(bodyColor: scheme.onSurface));

  final iconTheme = IconThemeData(size: 24, color: scheme.onSurface, opacity: 1.0);

  final snackBarTheme = SnackBarThemeData(
    behavior: SnackBarBehavior.floating,
    backgroundColor: scheme.inverseSurface,
    contentTextStyle: TextStyle(color: scheme.onInverseSurface, height: 1.5),
    showCloseIcon: true,
    closeIconColor: scheme.onInverseSurface,
  );

  final inputDecorationTheme = InputDecorationTheme(
    isDense: false,
    errorStyle: TextStyle(color: scheme.error, height: 1.5),
    helperStyle: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
  );

  ButtonStyle buttonStyle({Color? bg}) {
    final normalBg = bg ?? scheme.primary;
    final normalFg = contrastOn(normalBg);
    return ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return disabledColor;
        return normalFg;
      }),
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return normalBg.withValues(alpha: 0.38);
        if (states.contains(WidgetState.pressed)) return normalBg.withValues(alpha: 0.84);
        return normalBg;
      }),
      side: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: scheme.primary, width: 2);
        }
        return null;
      }),
      visualDensity: VisualDensity.comfortable,
    );
  }

  return ThemeData(
    brightness: scheme.brightness,
    colorScheme: scheme,
    useMaterial3: true,
    visualDensity: VisualDensity.comfortable,

    focusColor: focusColor,
    highlightColor: highlightColor,
    hoverColor: scheme.primary.withValues(alpha: 0.08),
    splashColor: scheme.primary.withValues(alpha: 0.12),

    textTheme: textTheme,

    iconTheme: iconTheme,
    primaryIconTheme: iconTheme,

    snackBarTheme: snackBarTheme,
    inputDecorationTheme: inputDecorationTheme,

    filledButtonTheme: FilledButtonThemeData(style: buttonStyle()),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      foregroundColor: scheme.primary,
      side: BorderSide(color: scheme.primary),
    )),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      foregroundColor: scheme.primary,
    )),

    cardTheme: CardThemeData(
      elevation: 1,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.4 : 0.12),
    ),

    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      selectedColor: scheme.primaryContainer,
      disabledColor: scheme.surfaceContainerLow.withValues(alpha: 0.38),
      checkmarkColor: contrastOn(scheme.primaryContainer),
      labelStyle: TextStyle(color: scheme.onSurface, height: 1.5),
      secondaryLabelStyle: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    ),

    appBarTheme: AppBarTheme(
      centerTitle: true,
      titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
      foregroundColor: scheme.onSurface,
    ),

    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium,
    ),
  );
}

/// 读取系统"减少动画"设置。
bool getReduceMotion(BuildContext context) {
  try {
    return MediaQuery.of(context).disableAnimations;
  } catch (_) {
    return false;
  }
}

/// 全局文字缩放夹取（MaterialApp 外层使用）。
Widget applyClampedTextScaling(Widget child) {
  return MediaQuery.withClampedTextScaling(
    minScaleFactor: 1.0,
    maxScaleFactor: 2.5,
    child: child,
  );
}
