import 'package:flutter/material.dart';

import '../services/train_position_service.dart';

/// 底部固定高度的列车经停浮窗
class TrainPositionPanel extends StatefulWidget {
  final String date;
  final String uid;
  final String code;
  final VoidCallback onMinimize;

  const TrainPositionPanel({
    super.key,
    required this.date,
    required this.uid,
    required this.code,
    required this.onMinimize,
  });

  @override
  State<TrainPositionPanel> createState() => _TrainPositionPanelState();
}

class _TrainPositionPanelState extends State<TrainPositionPanel> {
  late Future<TrainPositionDetail> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<TrainPositionDetail> _load() {
    return TrainPositionService.fetchTrain(
      date: widget.date,
      uid: widget.uid,
    );
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      elevation: 8,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.code,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_formatDate(widget.date)} · 正晚点为推演预计值',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '最小化',
                  onPressed: widget.onMinimize,
                  icon: const Icon(Icons.keyboard_arrow_down),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: FutureBuilder<TrainPositionDetail>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            snapshot.error.toString(),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: theme.colorScheme.error,
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _reload,
                            icon: const Icon(Icons.refresh),
                            label: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final detail = snapshot.data;
                if (detail == null || detail.calls.isEmpty) {
                  return const Center(child: Text('暂无经停数据'));
                }
                return ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: detail.calls.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, indent: 16),
                  itemBuilder: (context, index) {
                    return _buildCallRow(
                      context,
                      detail.calls[index],
                      isFirst: index == 0,
                      isLast: index == detail.calls.length - 1,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCallRow(
    BuildContext context,
    TrainPositionCall call, {
    required bool isFirst,
    required bool isLast,
  }) {
    final theme = Theme.of(context);
    final times = <String>[];
    if (!isFirst && (call.planArr != null || call.arr != null)) {
      times.add('到 ${_formatTime(call.planArr)} → ${_formatTime(call.arr)}');
    }
    if (!isLast && (call.planDep != null || call.dep != null)) {
      times.add('发 ${_formatTime(call.planDep)} → ${_formatTime(call.dep)}');
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  call.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (isFirst) _tag(context, '始发'),
              if (isLast) _tag(context, '终到'),
              const SizedBox(width: 6),
              _delayBadge(context, call.delay),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            times.isEmpty ? '—' : times.join('    '),
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }

  Widget _tag(BuildContext context, String text) {
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text, style: const TextStyle(fontSize: 11)),
    );
  }

  Widget _delayBadge(BuildContext context, double delay) {
    final Color color = delay > 1
        ? Colors.red
        : (delay < -1 ? Colors.green : Theme.of(context).colorScheme.outline);
    final String text = delay > 1
        ? '+${delay.round()}\''
        : (delay < -1 ? '${delay.round()}\'' : '正点');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String _formatTime(double? minutes) {
    if (minutes == null) return '—';
    final total = minutes.round() % 1440;
    final hour = (total ~/ 60).toString().padLeft(2, '0');
    final minute = (total % 60).toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  String _formatDate(String yyyymmdd) {
    if (yyyymmdd.length != 8) return yyyymmdd;
    return '${yyyymmdd.substring(0, 4)}-${yyyymmdd.substring(4, 6)}-'
        '${yyyymmdd.substring(6, 8)}';
  }
}
