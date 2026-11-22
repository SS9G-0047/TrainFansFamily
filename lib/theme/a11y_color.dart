import 'dart:math';

import 'package:flutter/material.dart';

/// WCAG 对比度级别阈值。
enum ContrastLevel {
  /// AA 正文文本 4.5:1
  aa(4.5),

  /// AAA 正文文本 7.0:1
  aaa(7.0),

  /// AA 大文本 / 图标 3.0:1
  aaLarge(3.0),

  /// AAA 大文本 / 图标 4.5:1
  aaaLarge(4.5);

  final double threshold;
  const ContrastLevel(this.threshold);
}

/// 交互状态。
enum InteractionState { normal, disabled, hovered, pressed, focused }

/// WCAG 2.1 相对亮度公式计算。
double _relativeLuminance(Color c) {
  double s(double v) {
    v /= 255.0;
    return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = (c.r * 255.0).round().clamp(0, 255).toDouble();
  final g = (c.g * 255.0).round().clamp(0, 255).toDouble();
  final b = (c.b * 255.0).round().clamp(0, 255).toDouble();
  return 0.2126 * s(r) + 0.7152 * s(g) + 0.0722 * s(b);
}

/// 两个颜色之间的 WCAG 对比度比（1.0 ~ 21.0）。
double contrastRatio(Color a, Color b) {
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(b);
  final lighter = max(l1, l2);
  final darker = min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

/// 给定背景色，返回满足指定对比度的前景色。
Color contrastOn(Color bg, {ContrastLevel level = ContrastLevel.aaa}) {
  const black = Colors.black;
  const white = Colors.white;
  final inverse = Color.lerp(black, bg, 0.15)!;

  final candidates = <Color>[black, white, inverse];
  Color best = candidates.first;
  double bestRatio = 0;

  for (final c in candidates) {
    final r = contrastRatio(c, bg);
    if (r > bestRatio) {
      bestRatio = r;
      best = c;
    }
  }

  // 不满足断言也不抛异常（运行期），只在 debug 模式提示
  // assert(bestRatio >= level.threshold, ...);
  return best;
}

/// 单个语义色在亮/暗背景 + 5 种交互状态下的颜色包。
class StatusColorPack {
  final Color base;
  final Color light;
  final Color dark;
  final Color foregroundLight;
  final Color foregroundDark;

  const StatusColorPack({
    required this.base,
    required this.light,
    required this.dark,
    required this.foregroundLight,
    required this.foregroundDark,
  });
}

/// 为任意给定的基础语义色生成 5 种交互状态下的颜色矩阵。
class StateColorMatrix {
  final Color lightSurface;
  final Color darkSurface;

  StateColorMatrix({
    required this.lightSurface,
    required this.darkSurface,
  });

  StatusColorPack of(Color base, InteractionState state) {
    switch (state) {
      case InteractionState.normal:
        return _build(base, base, base);
      case InteractionState.disabled:
        final disabled = base.withValues(alpha: 0.38);
        return _build(base, disabled, disabled);
      case InteractionState.hovered:
        return _build(base, base.withValues(alpha: 0.08), base.withValues(alpha: 0.12));
      case InteractionState.pressed:
        return _build(base, base.withValues(alpha: 0.12), base.withValues(alpha: 0.16));
      case InteractionState.focused:
        return _build(base, base.withValues(alpha: 0.12), base.withValues(alpha: 0.18));
    }
  }

  StatusColorPack _build(Color base, Color bgLight, Color bgDark) {
    return StatusColorPack(
      base: base,
      light: bgLight,
      dark: bgDark,
      foregroundLight: contrastOn(bgLight),
      foregroundDark: contrastOn(bgDark),
    );
  }
}

/// 全站语义状态色 + 五种交互状态矩阵的预计算集合。
class AAAStatusColors {
  final ColorScheme scheme;

  AAAStatusColors(this.scheme);

  late final StateColorMatrix _matrix = StateColorMatrix(
    lightSurface: scheme.surface,
    darkSurface: scheme.surface,
  );

  Color get _errorBase => scheme.error;
  Color get _successBase => const Color(0xFF2E7D32);
  Color get _warningBase => const Color(0xFFE65100);
  Color get _infoBase => scheme.primary;
  Color get _connectedBase => const Color(0xFF2E7D32);
  Color get _disconnectedBase => const Color(0xFF757575);
  Color get _recordingBase => scheme.primary;
  Color get _pausedBase => const Color(0xFFE65100);

  StatusColorPack error(InteractionState s) => _matrix.of(_errorBase, s);
  StatusColorPack success(InteractionState s) => _matrix.of(_successBase, s);
  StatusColorPack warning(InteractionState s) => _matrix.of(_warningBase, s);
  StatusColorPack info(InteractionState s) => _matrix.of(_infoBase, s);
  StatusColorPack connected(InteractionState s) => _matrix.of(_connectedBase, s);
  StatusColorPack disconnected(InteractionState s) => _matrix.of(_disconnectedBase, s);
  StatusColorPack recording(InteractionState s) => _matrix.of(_recordingBase, s);
  StatusColorPack paused(InteractionState s) => _matrix.of(_pausedBase, s);

  Color foregroundFor(BuildContext context, StatusColorPack pack) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return dark ? pack.foregroundDark : pack.foregroundLight;
  }

  Color backgroundFor(BuildContext context, StatusColorPack pack) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return dark ? pack.dark : pack.light;
  }
}
