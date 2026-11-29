import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/responsive_text.dart';
import 'semantic_icon.dart';

// ============================================================================
// A11yInkWell —— 最小点击区 48×48 + 边界约束
// ============================================================================

class A11yInkWell extends StatelessWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget child;
  final double minWidth;
  final double minHeight;
  final BorderRadius? borderRadius;
  final String? semanticLabel;
  final bool enabled;

  const A11yInkWell({
    super.key,
    required this.onTap,
    required this.child,
    this.onLongPress,
    this.minWidth = 48,
    this.minHeight = 48,
    this.borderRadius,
    this.semanticLabel,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    Widget material = Material(
      color: Colors.transparent,
      borderRadius: borderRadius,
      child: InkWell(
        onTap: enabled ? onTap : null,
        onLongPress: enabled ? onLongPress : null,
        borderRadius: borderRadius,
        splashFactory: InkRipple.splashFactory,
        child: child,
      ),
    );

    Widget content = ConstrainedBox(
      constraints: BoxConstraints(minWidth: minWidth, minHeight: minHeight),
      child: ClipRRect(
        borderRadius: borderRadius ?? BorderRadius.zero,
        child: material,
      ),
    );

    if (semanticLabel != null) {
      content = Semantics(button: true, label: semanticLabel, child: content);
    }

    return content;
  }
}

// ============================================================================
// A11ySectionHeader —— heading 语义
// ============================================================================

class A11ySectionHeader extends StatelessWidget {
  final String title;
  final IconData? leadingIcon;
  final TextStyle? style;

  const A11ySectionHeader({
    super.key,
    required this.title,
    this.leadingIcon,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = style ?? Theme.of(context).textTheme.titleMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Semantics(
        header: true,
        label: title,
        child: Row(
          children: [
            if (leadingIcon != null) ...[
              Icon(leadingIcon, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: ResponsiveText(title, style: effectiveStyle),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// A11yEmptyState
// ============================================================================

class A11yEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? description;
  final Widget? actionButton;

  const A11yEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.actionButton,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: title,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(height: 12),
              ResponsiveText(
                title,
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              if (description != null) ...[
                const SizedBox(height: 6),
                ResponsiveText(
                  description!,
                  style: Theme.of(context).textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
              ],
              if (actionButton != null) ...[
                const SizedBox(height: 12),
                actionButton!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// A11yModalDialog —— 焦点捕获
// ============================================================================

class A11yModalDialog extends StatefulWidget {
  final String title;
  final Widget content;
  final List<Widget> actions;
  final bool barrierDismissible;

  const A11yModalDialog({
    super.key,
    required this.title,
    required this.content,
    this.actions = const [],
    this.barrierDismissible = true,
  });

  static Future<T?> show<T>(
    BuildContext context, {
    required String title,
    required Widget content,
    List<Widget> actions = const [],
    bool barrierDismissible = true,
  }) {
    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (ctx) => A11yModalDialog(
        title: title,
        content: content,
        actions: actions,
        barrierDismissible: barrierDismissible,
      ),
    );
  }

  @override
  State<A11yModalDialog> createState() => _A11yModalDialogState();
}

class _A11yModalDialogState extends State<A11yModalDialog> {
  final FocusScopeNode _dialogScope = FocusScopeNode();
  final FocusNode _keyboardFocus = FocusNode();

  @override
  void dispose() {
    _dialogScope.dispose();
    _keyboardFocus.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dialogScope.requestFocus(_keyboardFocus);
    });
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      node: _dialogScope,
      child: KeyboardListener(
        focusNode: _keyboardFocus,
        onKeyEvent: (event) {
          if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
            if (widget.barrierDismissible && mounted) {
              Navigator.pop(context);
            }
          }
        },
        child: AlertDialog(
          title: Semantics(header: true, child: Text(widget.title)),
          content: SingleChildScrollView(child: widget.content),
          actions: widget.actions,
        ),
      ),
    );
  }
}

// ============================================================================
// A11yTextField —— 错误语义绑定
// ============================================================================

class A11yTextField extends StatelessWidget {
  final String label;
  final TextEditingController? controller;
  final String? hintText;
  final String? errorText;
  final void Function(String)? onChanged;
  final TextInputType? keyboardType;
  final bool obscureText;
  final int? maxLines;

  const A11yTextField({
    super.key,
    required this.label,
    this.controller,
    this.hintText,
    this.errorText,
    this.onChanged,
    this.keyboardType,
    this.obscureText = false,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    final hasError = errorText != null && errorText!.isNotEmpty;
    final decoration = InputDecoration(
      labelText: label,
      hintText: hintText,
      errorText: errorText,
      border: const OutlineInputBorder(),
      enabledBorder: const OutlineInputBorder(),
      focusedBorder: OutlineInputBorder(
        borderSide: BorderSide(color: Theme.of(context).colorScheme.primary, width: 2),
      ),
      errorBorder: const OutlineInputBorder(),
      focusedErrorBorder: const OutlineInputBorder(borderSide: BorderSide(width: 2)),
    );

    return Semantics(
      label: hasError ? '$label，$errorText' : label,
      textField: true,
      child: TextField(
        controller: controller,
        decoration: decoration,
        onChanged: onChanged,
        keyboardType: keyboardType,
        obscureText: obscureText,
        maxLines: maxLines,
      ),
    );
  }
}

// ============================================================================
// A11ySwitchListTile —— 带状态语义的开关
// ============================================================================

class A11ySwitchListTile extends StatelessWidget {
  final bool value;
  final String title;
  final String? subtitle;
  final IconData? secondaryIcon;
  final ValueChanged<bool> onChanged;

  const A11ySwitchListTile({
    super.key,
    required this.value,
    required this.title,
    this.subtitle,
    this.secondaryIcon,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final switchState = value ? '已开启' : '已关闭';
    return SwitchListTile(
      value: value,
      onChanged: (newValue) {
        onChanged(newValue);
        // 部分机型缺少 primaryColor 会抛 PlatformException，这里吞掉避免
        // 每次切换开关都冒出一条未捕获异常
        unawaited(
          SystemChrome.setApplicationSwitcherDescription(
            ApplicationSwitcherDescription(
              label: '$title ${newValue ? "已开启" : "已关闭"}',
            ),
          ).catchError((Object _) {}),
        );
      },
      title: ResponsiveText(title, style: Theme.of(context).textTheme.titleMedium),
      subtitle: subtitle != null
          ? ResponsiveText(subtitle!, style: Theme.of(context).textTheme.bodyMedium)
          : null,
      secondary: secondaryIcon != null
          ? SemanticIcon(
              secondaryIcon!,
              semanticLabel: '$title 状态：$switchState',
            )
          : null,
      tileColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }
}

// ============================================================================
// A11ySection —— 带 heading + 分隔
// ============================================================================

class A11ySection extends StatelessWidget {
  final String title;
  final IconData? icon;
  final List<Widget> children;

  const A11ySection({
    super.key,
    required this.title,
    this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        A11ySectionHeader(title: title, leadingIcon: icon),
        ...children,
      ],
    );
  }
}
