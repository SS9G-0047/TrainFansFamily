import 'package:flutter/material.dart';

import '../models/trip_record.dart';
import '../services/account/account_service.dart';
import '../services/account/trip_sync_service.dart';
import '../services/trip_service.dart';
import '../theme/responsive_text.dart';
import '../widgets/a11y.dart';
import '../widgets/semantic_icon.dart';
import 'import_12306_page.dart';
import 'trip_detail_page.dart';

class TripHistoryPage extends StatefulWidget {
  const TripHistoryPage({super.key});

  @override
  State<TripHistoryPage> createState() => _TripHistoryPageState();
}

class _TripHistoryPageState extends State<TripHistoryPage> {
  final TripService _tripService = TripService.instance;
  final TripSyncService _syncService = TripSyncService.instance;
  final AccountService _account = AccountService.instance;

  @override
  void initState() {
    super.initState();
    _tripService.addListener(_refresh);
    _syncService.addListener(_refresh);
    _account.addListener(_refresh);
  }

  @override
  void dispose() {
    _tripService.removeListener(_refresh);
    _syncService.removeListener(_refresh);
    _account.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final history = _tripService.history;

    return Scaffold(
      appBar: AppBar(
        title: const Text("历史行程"),
        actions: [
          SemanticIconButton(
            icon: Icons.train_outlined,
            tooltip: "从 12306 导入",
            semanticLabel: "从 12306 导入行程",
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const Import12306Page()),
              );
            },
          ),
          if (history.isNotEmpty)
            SemanticIconButton(
              icon: Icons.delete_sweep,
              tooltip: "清空全部历史行程",
              semanticLabel: "清空全部历史行程",
              onPressed: () => _confirmClearAll(context),
            ),
        ],
      ),
      body: history.isEmpty
          ? const A11yEmptyState(
              icon: Icons.history,
              title: "暂无历史行程",
              description: "开启记录后乘车和出行轨迹将出现在这里",
            )
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: history.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) return _buildSummaryCard(history);
                final record = history[index - 1];
                return _buildHistoryCard(record);
              },
            ),
    );
  }

  /// 累计统计：行程数、累计里程与累计花费。
  Widget _buildSummaryCard(List<TripRecord> history) {
    final cs = Theme.of(context).colorScheme;
    var totalDistance = 0.0;
    var totalPrice = 0.0;
    var withPrice = 0;
    for (final record in history) {
      totalDistance += record.displayDistance;
      if (record.price > 0) {
        totalPrice += record.price;
        withPrice++;
      }
    }
    final distanceText = totalDistance >= 10000
        ? "${(totalDistance / 10000).toStringAsFixed(2)} 万"
        : totalDistance.toStringAsFixed(1);
    final priceText = totalPrice >= 10000
        ? "${(totalPrice / 10000).toStringAsFixed(2)} 万"
        : totalPrice.toStringAsFixed(2);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        child: Column(
          children: [
            Row(
              children: [
                _miniStat("行程", "${history.length} 次"),
                _miniStat("累计里程", "$distanceText km"),
                _miniStat("累计花费", "¥$priceText"),
              ],
            ),
            if (withPrice > 0 && withPrice < history.length)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  "花费统计包含 $withPrice 条有票价的行程",
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryCard(TripRecord record) {
    final duration = record.duration;
    final durationStr = record.endedAt == null && record.isImported
        ? "--"
        : "${duration.inHours.toString().padLeft(2, '0')}:"
              "${(duration.inMinutes % 60).toString().padLeft(2, '0')}:"
              "${(duration.inSeconds % 60).toString().padLeft(2, '0')}";
    final detailBits = [
      if (record.routeLabel.isNotEmpty) record.routeLabel,
      if (record.seatType.isNotEmpty) record.seatType,
      if (record.seatName.isNotEmpty) record.seatName,
      if (record.price > 0) "¥${record.price.toStringAsFixed(2)}",
    ];

    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => TripDetailPage(record: record)),
          );
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _tripTypeIcon(record.tripType),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ResponsiveText(
                          record.displayTitle,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        ResponsiveText(
                          "${record.tripType.label}"
                          "${record.identifier.isNotEmpty ? ' · ${record.tripType.idLabel}：${record.identifier}' : ''}"
                          "${record.source != TripSource.local ? ' · ${record.source.label}' : ''}",
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SemanticIconButton(
                    icon: Icons.delete_outline,
                    tooltip: "删除该行程",
                    semanticLabel: "删除行程记录",
                    color: cs.error,
                    onPressed: () => _confirmDelete(context, record),
                  ),
                  Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: ResponsiveText(
                      _formatDateTime(record.startedAt),
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  _buildCloudBadge(record),
                ],
              ),
              if (detailBits.isNotEmpty) ...[
                const SizedBox(height: 2),
                ResponsiveText(
                  detailBits.join(" · "),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  _miniStat("均速", record.averageSpeed.toStringAsFixed(1)),
                  _miniStat(
                    "最高",
                    record.hasTrack ? record.maxSpeed.toStringAsFixed(0) : "--",
                  ),
                  _miniStat("里程", record.displayDistance.toStringAsFixed(2)),
                  _miniStat("时长", durationStr),
                ],
              ),
              if (!record.hasTrack) ...[
                const SizedBox(height: 6),
                ResponsiveText(
                  "未记录定位轨迹",
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 单条行程的云端状态标记。
  Widget _buildCloudBadge(TripRecord record) {
    final cs = Theme.of(context).colorScheme;
    final state = _syncService.cloudStateOf(record);
    final icon = switch (state) {
      TripCloudState.synced => Icons.cloud_done_outlined,
      TripCloudState.pending =>
        _syncService.syncing
            ? Icons.cloud_sync_outlined
            : Icons.cloud_upload_outlined,
      TripCloudState.localOnly => Icons.cloud_off_outlined,
    };
    final color = state == TripCloudState.synced
        ? cs.primary
        : cs.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 3),
        Text(state.label, style: TextStyle(fontSize: 11, color: color)),
      ],
    );
  }

  Widget _tripTypeIcon(TripType type) {
    final cs = Theme.of(context).colorScheme;
    final icon = switch (type) {
      TripType.walking => Icons.directions_walk,
      TripType.cycling => Icons.directions_bike,
      TripType.car => Icons.directions_car,
      TripType.train => Icons.train,
      TripType.airplane => Icons.flight,
    };
    return SemanticIcon(
      icon,
      semanticLabel: '行程类型',
      color: cs.primary,
      size: 28,
    );
  }

  Widget _miniStat(String label, String value) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        children: [
          ResponsiveText(
            label,
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
          ResponsiveText(
            value,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, TripRecord record) async {
    final cs = Theme.of(context).colorScheme;
    final ok = await A11yModalDialog.show<bool>(
      context,
      title: '删除行程',
      content: ResponsiveText("确定删除「${record.displayTitle}」？"),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text("取消"),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: cs.error,
            foregroundColor: cs.onError,
          ),
          child: const Text("删除"),
        ),
      ],
    );
    if (ok == true) {
      await _tripService.deleteRecord(record.id);
    }
  }

  Future<void> _confirmClearAll(BuildContext context) async {
    final cs = Theme.of(context).colorScheme;
    final ok = await A11yModalDialog.show<bool>(
      context,
      title: '清空全部历史',
      content: const ResponsiveText("确定清空所有历史行程记录？此操作不可撤销。"),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text("取消"),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: cs.error,
            foregroundColor: cs.onError,
          ),
          child: const Text("清空"),
        ),
      ],
    );
    if (ok == true) {
      await _tripService.clearHistory();
    }
  }

  String _formatDateTime(DateTime value) {
    return "${value.year}-${_two(value.month)}-${_two(value.day)} "
        "${_two(value.hour)}:${_two(value.minute)}:${_two(value.second)}";
  }

  String _two(int value) => value.toString().padLeft(2, '0');
}
