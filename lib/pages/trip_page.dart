import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:train_fans_family/widgets/maplibre_map.dart';

import '../models/trip_record.dart';
import '../services/trip_service.dart';
import '../theme/responsive_text.dart';
import '../utils/map_config.dart';
import '../widgets/a11y.dart';
import '../widgets/semantic_icon.dart';
import 'trip_history_page.dart';

class TripPage extends StatefulWidget {
  const TripPage({super.key});

  @override
  State<TripPage> createState() => _TripPageState();
}

class _TripPageState extends State<TripPage> {
  final TripService _tripService = TripService.instance;
  final MapLibreController _mapController = MapLibreController();

  /// 自动跟随当前位置。
  bool _autoFollow = true;

  /// 上次居中定位的轨迹点时间戳，避免 tick 刷新时重复 move。
  DateTime? _lastCenteredTime;

  /// 当前路径线列表。
  final List<MapPolyline> _polylines = [];

  /// 当前标记列表。
  final List<MapMarker> _circles = [];

  /// 防止注记更新重入。
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    _tripService.addListener(_refresh);
  }

  @override
  void dispose() {
    _tripService.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    if (!_tripService.isActive) {
      _polylines.clear();
      _circles.clear();
      _autoFollow = true;
      _lastCenteredTime = null;
    }
    setState(() {});
    if (_tripService.isActive) {
      _updateAnnotations();
      if (_autoFollow && _tripService.isRecording) {
        _centerOnLatest();
      }
    }
  }

  /// 将地图居中到最新有效 GPS 轨迹点（跳过被剔除的点）。
  void _centerOnLatest() {
    final last = _tripService.currentRecord.latestValid;
    if (last == null || !last.hasValidLocation) return;
    if (_lastCenteredTime == last.timestamp) return;
    _lastCenteredTime = last.timestamp;

    final target = wgs84ToGcj02(last.latitude, last.longitude);
    final zoom = _mapController.zoom;
    _mapController.move(target, zoom < 15 ? 15 : zoom);
  }

  /// 更新地图上的路径线和标记圆点。
  ///
  /// 所有坐标从 WGS-84 转换为 GCJ-02。
  void _updateAnnotations() {
    if (_isUpdating) return;
    _isUpdating = true;
    try {
      final record = _tripService.currentRecord;
      final validPoints = record.validPoints;

      _polylines.clear();
      _circles.clear();

      // 添加路径线（WGS-84 -> GCJ-02）
      if (validPoints.length > 1) {
        final wgsPoints = validPoints
            .map((p) => LatLng(p.latitude, p.longitude))
            .toList();
        final gcjPoints = wgs84ListToGcj02(wgsPoints);
        _polylines.add(MapPolyline(
          points: gcjPoints,
          color: const Color(0xFF1E88E5),
          width: 4,
        ));
      }

      // 添加当前点标记（主色）
      if (validPoints.isNotEmpty) {
        final current = wgs84ToGcj02(
          validPoints.last.latitude,
          validPoints.last.longitude,
        );
        _circles.add(MapMarker(
          point: current,
          color: const Color(0xFFE53935),
          size: 16,
        ));
      }

      // 添加起点标记（主色）
      if (validPoints.isNotEmpty) {
        final start = wgs84ToGcj02(
          validPoints.first.latitude,
          validPoints.first.longitude,
        );
        _circles.add(MapMarker(
          point: start,
          color: const Color(0xFF1E88E5),
          size: 12,
        ));
      }

      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('更新地图注记失败: $e');
    } finally {
      _isUpdating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final record = _tripService.currentRecord;
    final isActive = _tripService.isActive;

    return Scaffold(
      appBar: AppBar(
        title: ResponsiveText(
          "行程",
          style: Theme.of(context).textTheme.titleLarge,
        ),
        actions: [
          SemanticIconButton(
            icon: Icons.history,
            tooltip: "历史行程",
            semanticLabel: "查看历史行程",
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TripHistoryPage(),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          _buildRecordPanel(context, record, isActive, scheme),
          if (isActive)
            Expanded(child: _buildRealtimeMap(record, scheme))
          else
            Expanded(
              child: A11yEmptyState(
                icon: _tripTypeIcon(_tripService.tripType),
                title: "点击下方按钮开始新行程",
              ),
            ),
        ],
      ),
      floatingActionButton: !isActive
          ? FloatingActionButton.extended(
              heroTag: 'trip_start',
              onPressed: _showTripSettingsDialog,
              icon: const Icon(Icons.play_arrow),
              label: const Text("开始行程"),
            )
          : null,
    );
  }

  // —— 行程设置对话框 ——

  void _showTripSettingsDialog() {
    TripType selectedType = TripType.train;
    final nameController = TextEditingController();
    final idController = TextEditingController();

    A11yModalDialog.show(
      context,
      title: "设置行程",
      content: StatefulBuilder(
        builder: (ctx, setDialogState) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 行程类型选择
            DropdownButtonFormField<TripType>(
              initialValue: selectedType,
              decoration: const InputDecoration(
                labelText: "行程类型",
                border: OutlineInputBorder(),
              ),
              items: TripType.values.map((t) {
                return DropdownMenuItem(
                  value: t,
                  child: Row(
                    children: [
                      Icon(_tripTypeIcon(t), size: 20),
                      const SizedBox(width: 8),
                      Text(t.label),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) {
                if (v != null) {
                  setDialogState(() {
                    selectedType = v;
                    idController.clear();
                  });
                }
              },
            ),
            const SizedBox(height: 12),
            // 行程名称
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: "行程名称（可选）",
                border: OutlineInputBorder(),
              ),
            ),
            if (selectedType.hasIdentifier) ...[
              const SizedBox(height: 12),
              // 标识符（车次/线路号/航班号）
              TextField(
                controller: idController,
                decoration: InputDecoration(
                  labelText: selectedType.idLabel,
                  border: const OutlineInputBorder(),
                  hintText: selectedType.idHint,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text("取消"),
        ),
        FilledButton.icon(
          onPressed: () {
            Navigator.pop(context);
            _autoFollow = true;
            _lastCenteredTime = null;
            _tripService.startTrip(
              tripType: selectedType,
              tripName: nameController.text,
              identifier: idController.text,
            );
          },
          icon: const Icon(Icons.play_arrow),
          label: const Text("开始"),
        ),
      ],
    );
  }

  IconData _tripTypeIcon(TripType type) {
    return switch (type) {
      TripType.walking => Icons.directions_walk,
      TripType.cycling => Icons.directions_bike,
      TripType.car => Icons.directions_car,
      TripType.train => Icons.train,
      TripType.airplane => Icons.flight,
    };
  }

  // —— 记录面板 ——

  Widget _buildRecordPanel(
    BuildContext context,
    TripRecord record,
    bool isActive,
    ColorScheme scheme,
  ) {
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // 行程信息行
            if (isActive) _buildTripInfoRow(record, scheme),
            if (isActive) const SizedBox(height: 12),
            // 当前速度大显示
            _buildSpeedDisplay(record, scheme),
            const SizedBox(height: 12),
            // 统计网格
            _buildStatsGrid(record, scheme),
            if (isActive) ...[
              const SizedBox(height: 16),
              // 控制按钮
              _buildControls(isActive, scheme),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTripInfoRow(TripRecord record, ColorScheme scheme) {
    return Row(
      children: [
        Icon(_tripTypeIcon(record.tripType), size: 20, color: scheme.primary),
        const SizedBox(width: 6),
        Expanded(
          child: ResponsiveText(
            record.displayTitle,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (record.identifier.isNotEmpty)
          ResponsiveText(
            "${record.tripType.idLabel}：${record.identifier}",
            style: TextStyle(
              fontSize: 12,
              color: scheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _buildSpeedDisplay(TripRecord record, ColorScheme scheme) {
    final speed = record.currentSpeed;
    final color = _tripService.isRecording
        ? scheme.primary
        : _tripService.isPaused
            ? const Color(0xFFE65100)
            : scheme.outline;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ResponsiveText(
          speed.toStringAsFixed(0),
          minFontSize: 24,
          style: TextStyle(
            fontSize: 56,
            fontWeight: FontWeight.bold,
            color: color,
            height: 1,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8, left: 4),
          child: ResponsiveText(
            "km/h",
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Widget _buildStatsGrid(TripRecord record, ColorScheme scheme) {
    final duration = record.duration;
    final durationStr =
        "${duration.inHours.toString().padLeft(2, '0')}:"
        "${(duration.inMinutes % 60).toString().padLeft(2, '0')}:"
        "${(duration.inSeconds % 60).toString().padLeft(2, '0')}";

    return Row(
      children: [
        Expanded(
          child: _statCard("均速", record.averageSpeed.toStringAsFixed(1), "km/h", scheme),
        ),
        Expanded(
          child: _statCard("最高", record.maxSpeed.toStringAsFixed(0), "km/h", scheme),
        ),
        Expanded(
          child: _statCard("里程", record.totalDistance.toStringAsFixed(2), "km", scheme),
        ),
        Expanded(
          child: _statCard("时长", durationStr, "", scheme),
        ),
      ],
    );
  }

  Widget _statCard(String label, String value, String unit, ColorScheme scheme) {
    return Column(
      children: [
        ResponsiveText(
          label,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            ResponsiveText(
              value,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (unit.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 2),
                child: ResponsiveText(
                  unit,
                  style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildControls(bool isActive, ColorScheme scheme) {
    return Row(
      children: [
        if (_tripService.isRecording)
          Expanded(
            child: SizedBox(
              height: 52,
              child: OutlinedButton.icon(
                onPressed: _tripService.pauseTrip,
                icon: const Icon(Icons.pause),
                label: const Text("暂停"),
              ),
            ),
          )
        else
          Expanded(
            child: SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: _tripService.resumeTrip,
                icon: const Icon(Icons.play_arrow),
                label: const Text("继续"),
              ),
            ),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: () async {
                await _tripService.stopTrip();
              },
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              icon: const Icon(Icons.stop),
              label: const Text("结束"),
            ),
          ),
        ),
      ],
    );
  }

  // —— 实时地图 ——

  Widget _buildRealtimeMap(TripRecord record, ColorScheme scheme) {
    final validPoints = record.validPoints;
    final hasPoints = validPoints.isNotEmpty;

    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: MapLibreMapWidget(
                initialCenter: wgs84ToGcj02(39.9042, 116.4074),
                initialZoom: 15.0,
                markers: _circles,
                polylines: _polylines,
                controller: _mapController,
                onPositionChanged: (hasGesture) {
                  if (hasGesture && _autoFollow) {
                    setState(() => _autoFollow = false);
                  }
                },
              ),
            ),
          ),
        ),
        const MapAttribution(),
        // 定位/跟随按钮
        Positioned(
          right: 24,
          bottom: 24,
          child: Semantics(
            button: true,
            label: _autoFollow ? "已开启自动跟随，点击返回当前位置" : "返回当前位置",
            child: FloatingActionButton.small(
              heroTag: 'trip_recenter',
              tooltip: "返回当前位置",
              onPressed: () {
                setState(() => _autoFollow = true);
                _centerOnLatest();
              },
              child: Icon(
                _autoFollow ? Icons.my_location : Icons.location_searching,
              ),
            ),
          ),
        ),
        // 等待 GPS 定位提示
        if (!hasPoints)
          Positioned.fill(
            child: Center(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(height: 12),
                      ResponsiveText(
                        _tripService.isRecording
                            ? "等待GPS定位..."
                            : "已暂停",
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
