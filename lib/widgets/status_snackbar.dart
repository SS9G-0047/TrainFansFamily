import 'package:flutter/material.dart';
import '../theme/a11y_color.dart';

/// 语义化 SnackBar 工厂：floating + 图标 + closeIcon。
class StatusSnackbar {
  static SnackBar _build(
    BuildContext context, {
    required String message,
    required IconData icon,
    required Color backgroundColor,
    required Color foregroundColor,
  }) {
    return SnackBar(
      behavior: SnackBarBehavior.floating,
      showCloseIcon: true,
      closeIconColor: foregroundColor,
      backgroundColor: backgroundColor,
      content: Row(
        children: [
          Icon(icon, color: foregroundColor),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: foregroundColor, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  static void info(BuildContext context, String message) {
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      _build(
        context,
        message: message,
        icon: Icons.info_outline,
        backgroundColor: scheme.primaryContainer,
        foregroundColor: contrastOn(scheme.primaryContainer),
      ),
    );
  }

  static void success(BuildContext context, String message) {
    const success = Color(0xFF2E7D32);
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      _build(
        context,
        message: message,
        icon: Icons.check_circle_outline,
        backgroundColor: Color.lerp(success, scheme.surface, 0.7)!,
        foregroundColor: contrastOn(Color.lerp(success, scheme.surface, 0.7)!),
      ),
    );
  }

  static void warn(BuildContext context, String message) {
    const warning = Color(0xFFE65100);
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      _build(
        context,
        message: message,
        icon: Icons.warning_amber_outlined,
        backgroundColor: Color.lerp(warning, scheme.surface, 0.7)!,
        foregroundColor: contrastOn(Color.lerp(warning, scheme.surface, 0.7)!),
      ),
    );
  }

  static void error(BuildContext context, String message) {
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      _build(
        context,
        message: message,
        icon: Icons.error_outline,
        backgroundColor: scheme.errorContainer,
        foregroundColor: scheme.onErrorContainer,
      ),
    );
  }
}
