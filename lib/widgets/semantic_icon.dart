import 'package:flutter/material.dart';

/// 带语义标签的 Icon。
///
/// [semanticLabel] 为空字符串 → 装饰性（屏幕阅读器跳过）
/// [semanticLabel] 非空 → 屏幕阅读器朗读
class SemanticIcon extends StatelessWidget {
  final IconData icon;
  final String semanticLabel;
  final double? size;
  final Color? color;

  const SemanticIcon(
    this.icon, {
    super.key,
    required this.semanticLabel,
    this.size,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final iconWidget = Icon(icon, size: size, color: color);
    if (semanticLabel.isEmpty) {
      // 装饰性：让屏幕阅读器跳过
      return iconWidget;
    }
    return Semantics(
      label: semanticLabel,
      child: iconWidget,
    );
  }
}

/// 带 tooltip + semanticLabel + 最小 48×48 点击区的 IconButton。
class SemanticIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final bool enabled;
  final Color? color;

  const SemanticIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.semanticLabel = '',
    this.onPressed,
    this.enabled = true,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveLabel = semanticLabel.isEmpty ? tooltip : semanticLabel;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        label: effectiveLabel,
        child: IconButton(
          icon: Icon(icon),
          tooltip: tooltip,
          onPressed: enabled ? onPressed : null,
          disabledColor: Theme.of(context).disabledColor,
          color: color,
        ),
      ),
    );
  }
}

/// 状态徽章：颜色 + 文本双通道，避免 1.4.1 纯颜色表达状态。
class StatusBadge extends StatelessWidget {
  final String text;
  final Color backgroundColor;
  final Color foregroundColor;
  final double? fontSize;

  const StatusBadge({
    super.key,
    required this.text,
    required this.backgroundColor,
    required this.foregroundColor,
    this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: foregroundColor,
          fontSize: fontSize ?? 12,
          fontWeight: FontWeight.w600,
          height: 1.5,
        ),
      ),
    );
  }
}
