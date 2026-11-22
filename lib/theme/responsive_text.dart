import 'dart:math';

import 'package:flutter/material.dart';

/// 可缩放 + 行高硬保底 1.5 + 超大文字 minFontSize 硬保底的 Text 封装。
class ResponsiveText extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final double? minFontSize;
  final double? maxFontSize;
  final double minHeight;
  final TextAlign textAlign;
  final TextDirection? textDirection;
  final Locale? locale;
  final bool softWrap;
  final TextOverflow overflow;
  final int? maxLines;

  const ResponsiveText(
    this.data, {
    super.key,
    this.style,
    this.minFontSize,
    this.maxFontSize,
    this.minHeight = 1.5,
    this.textAlign = TextAlign.start,
    this.textDirection,
    this.locale,
    this.softWrap = true,
    this.overflow = TextOverflow.clip,
    this.maxLines,
  });

  @override
  Widget build(BuildContext context) {
    final base = style ?? const TextStyle();
    final baseFontSize = base.fontSize ?? 14.0;
    final textScaler = MediaQuery.textScalerOf(context);
    final scaledFontSize = textScaler.scale(baseFontSize);

    final effectiveHeight = max(base.height ?? 1.2, minHeight);

    double effectiveFontSize = scaledFontSize;
    if (baseFontSize >= 24 && minFontSize != null) {
      effectiveFontSize = max(scaledFontSize, minFontSize!);
    }
    if (maxFontSize != null) {
      effectiveFontSize = min(effectiveFontSize, maxFontSize!);
    }

    return Text(
      data,
      style: base.copyWith(
        fontSize: effectiveFontSize,
        height: effectiveHeight,
      ),
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      maxLines: maxLines,
    );
  }
}

/// 可缩放 RichText 封装。
class ResponsiveRichText extends StatelessWidget {
  final InlineSpan textSpan;
  final double minHeight;
  final double? minFontSize;

  const ResponsiveRichText({
    super.key,
    required this.textSpan,
    this.minHeight = 1.5,
    this.minFontSize,
  });

  InlineSpan _processSpan(InlineSpan span, double scale) {
    if (span is TextSpan) {
      final style = span.style;
      if (style == null) return span;
      final baseSize = style.fontSize ?? 14;
      double effectiveSize = baseSize * scale;
      if (baseSize >= 24 && minFontSize != null) {
        effectiveSize = max(effectiveSize, minFontSize!);
      }
      final effectiveHeight = max(style.height ?? 1.2, minHeight);
      return TextSpan(
        text: span.text,
        style: style.copyWith(fontSize: effectiveSize, height: effectiveHeight),
        children: span.children?.map((c) => _processSpan(c, scale)).toList(),
      );
    }
    return span;
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return RichText(text: _processSpan(textSpan, scale));
  }
}
