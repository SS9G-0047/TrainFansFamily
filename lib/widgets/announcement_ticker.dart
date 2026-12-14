import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/announcement_service.dart';

/// 首页顶部循环滚动的公告条
///
/// 内容整段向左平移，移完一整份后用新的一份接上，形成无缝循环。
class AnnouncementTicker extends StatefulWidget {
  final List<Announcement> items;

  /// 用户主动关闭滚动公告；为 null 时不显示关闭按钮。
  /// 调用方负责记住「已关闭的是哪一版公告」，公告更新后应重新展示。
  final VoidCallback? onClose;

  const AnnouncementTicker({super.key, required this.items, this.onClose});

  @override
  State<AnnouncementTicker> createState() => _AnnouncementTickerState();
}

class _AnnouncementTickerState extends State<AnnouncementTicker>
    with SingleTickerProviderStateMixin {
  /// 滚动速度（像素/秒）
  static const double _speed = 55;

  final GlobalKey _unitKey = GlobalKey();
  late final AnimationController _controller =
      AnimationController(vsync: this);
  double _unitWidth = 0;
  int _copies = 2;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(covariant AnnouncementTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _measure() {
    if (!mounted) return;
    final box = _unitKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final width = box.size.width;
    if (width <= 0) return;

    // 内容比一屏还短时多复制几份，保证整屏铺满
    final viewport = MediaQuery.sizeOf(context).width;
    final copies = math.max(2, (viewport / width).ceil() + 1);
    if (copies != _copies) {
      _copies = copies;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
      return;
    }

    _unitWidth = width;
    _controller.duration = Duration(
      milliseconds: math.max(6000, (width / _speed * 1000).round()),
    );
    if (!_paused) _controller.repeat();
  }

  void _pause() {
    _paused = true;
    _controller.stop();
  }

  void _resume() {
    _paused = false;
    if (_unitWidth > 0) _controller.repeat();
  }

  Widget _buildUnit({Key? key}) {
    return Row(
      key: key,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in widget.items) _TickerItem(item: item),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;

    final units = <Widget>[
      for (var i = 0; i < _copies; i++)
        _buildUnit(key: i == 0 ? _unitKey : null),
    ];

    return Semantics(
      label: '公告：${widget.items.map((e) => e.plainText).join('；')}',
      child: Container(
        height: 38,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: [
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '公告',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.4,
                  fontWeight: FontWeight.w700,
                  color: scheme.onPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: MouseRegion(
                onEnter: (_) => _pause(),
                onExit: (_) => _resume(),
                child: ClipRect(
                  child: AnimatedBuilder(
                    animation: _controller,
                    builder: (context, child) => Transform.translate(
                      offset: Offset(-_controller.value * _unitWidth, 0),
                      child: child,
                    ),
                    child: OverflowBox(
                      alignment: Alignment.centerLeft,
                      maxWidth: double.infinity,
                      child: Row(mainAxisSize: MainAxisSize.min, children: units),
                    ),
                  ),
                ),
              ),
            ),
            if (widget.onClose != null) ...[
              IconButton(
                tooltip: '关闭滚动公告',
                icon: const Icon(Icons.close, size: 16),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                onPressed: widget.onClose,
              ),
              const SizedBox(width: 4),
            ],
          ],
        ),
      ),
    );
  }
}

class _TickerItem extends StatelessWidget {
  final Announcement item;

  const _TickerItem({required this.item});

  Color _color(ColorScheme scheme) {
    switch (item.type) {
      case 'warning':
        return Colors.orange.shade700;
      case 'critical':
        return scheme.error;
      default:
        return scheme.primary;
    }
  }

  IconData _icon() {
    switch (item.type) {
      case 'warning':
        return Icons.warning_amber_rounded;
      case 'critical':
        return Icons.error_outline;
      default:
        return Icons.campaign_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = _color(scheme);
    return Padding(
      padding: const EdgeInsets.only(right: 28),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_icon(), size: 14, color: color),
          const SizedBox(width: 5),
          if (item.typeLabel.isNotEmpty) ...[
            Text(
              item.typeLabel,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            item.plainText,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
