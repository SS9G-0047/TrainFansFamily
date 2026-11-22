import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:train_fans_family/models/camera_position.dart' as cam_model;
import 'package:train_fans_family/widgets/maplibre_map.dart';
import '../models/warning_history_record.dart';
import '../services/camera_position_service.dart';
import '../services/warning_history_service.dart';
import '../theme/responsive_text.dart';
import '../utils/map_config.dart';
import '../widgets/a11y.dart';
import '../widgets/semantic_icon.dart';
import '../widgets/status_snackbar.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final WarningHistoryService _historyService = WarningHistoryService.instance;
  final TextEditingController _trainController = TextEditingController();
  final TextEditingController _locomotiveController = TextEditingController();

  DateTime? _selectedDate;
  TimeOfDay? _startTime;
  TimeOfDay? _endTime;

  bool _manageMode = false;
  final Set<String> _selectedForDeletion = {};

  @override
  void initState() {
    super.initState();
    _historyService.addListener(_refresh);
    _historyService.load();
    _trainController.addListener(_refresh);
    _locomotiveController.addListener(_refresh);
  }

  @override
  void dispose() {
    _historyService.removeListener(_refresh);
    _trainController.dispose();
    _locomotiveController.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final records = _filteredRecords();
    return Scaffold(
      appBar: AppBar(
        title: ResponsiveText(
          _manageMode
              ? "已选 ${_selectedForDeletion.length} 项"
              : "历史预警记录",
          style: Theme.of(context).textTheme.titleLarge,
        ),
        actions: [
          if (!_manageMode && records.isNotEmpty)
            SemanticIconButton(
              tooltip: "批量管理",
              semanticLabel: "进入批量管理模式，可选择删除多条历史记录",
              onPressed: () => setState(() => _manageMode = true),
              icon: Icons.manage_history,
            ),
          if (!_manageMode && _historyService.records.isNotEmpty)
            SemanticIconButton(
              tooltip: "清空全部",
              semanticLabel: "清空所有历史预警记录",
              onPressed: _confirmClearAll,
              icon: Icons.delete_sweep,
            ),
          if (_manageMode)
            SemanticIconButton(
              tooltip: "退出管理",
              semanticLabel: "退出批量管理模式",
              onPressed: _exitManageMode,
              icon: Icons.close,
            ),
        ],
      ),
      bottomNavigationBar: _manageMode
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.center,
                  children: [
                    TextButton(
                      onPressed: () => setState(() {
                        if (_selectedForDeletion.length == records.length) {
                          _selectedForDeletion.clear();
                        } else {
                          _selectedForDeletion
                            ..clear()
                            ..addAll(records.map((r) => r.id));
                        }
                      }),
                      child: ResponsiveText(
                        _selectedForDeletion.length == records.length
                            ? "取消全选"
                            : "全选",
                        style: const TextStyle(fontSize: 15),
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _selectedForDeletion.isEmpty
                          ? null
                          : _confirmBatchDelete,
                      icon: SemanticIcon(
                        Icons.delete_outline,
                        semanticLabel: '删除选中的 ${_selectedForDeletion.length} 条记录',
                      ),
                      label: ResponsiveText(
                        "删除${_selectedForDeletion.isEmpty ? '' : '(${_selectedForDeletion.length})'}",
                        style: const TextStyle(fontSize: 15),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: Column(
        children: [
          _buildSearchPanel(context),
          Expanded(
            child: records.isEmpty
                ? const A11yEmptyState(
                    icon: Icons.history_edu,
                    title: "暂无匹配的历史记录",
                    description: "尝试调整搜索条件或日期范围。",
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: records.length,
                    itemBuilder: (context, index) =>
                        _buildRecordCard(records[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchPanel(BuildContext context) {
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: SemanticIcon(
                      Icons.calendar_today,
                      size: 18,
                      semanticLabel: _selectedDate == null
                          ? '选择日期'
                          : '已选择日期 ${_formatDate(_selectedDate!)}',
                    ),
                    label: ResponsiveText(
                      _selectedDate == null
                          ? "选择日期"
                          : _formatDate(_selectedDate!),
                      style: const TextStyle(fontSize: 15),
                    ),
                    onPressed: _pickDate,
                  ),
                ),
                const SizedBox(width: 8),
                SemanticIconButton(
                  tooltip: "清除日期",
                  semanticLabel: "清除已选择的日期和时间",
                  onPressed: _selectedDate == null
                      ? null
                      : () {
                          setState(() {
                            _selectedDate = null;
                            _startTime = null;
                            _endTime = null;
                          });
                        },
                  icon: Icons.clear,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _selectedDate == null
                        ? null
                        : () => _pickTime(isStart: true),
                    child: ResponsiveText(
                      _startTime == null
                          ? "开始时间"
                          : _formatTimeOfDay(_startTime!),
                      style: const TextStyle(fontSize: 15),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _selectedDate == null
                        ? null
                        : () => _pickTime(isStart: false),
                    child: ResponsiveText(
                      _endTime == null ? "结束时间" : _formatTimeOfDay(_endTime!),
                      style: const TextStyle(fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _trainController,
              decoration: InputDecoration(
                labelText: "按车次搜索",
                prefixIcon: SemanticIcon(Icons.train, semanticLabel: '搜索车次'),
                border: const OutlineInputBorder(),
                isDense: true,
                helperText: null,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _locomotiveController,
              decoration: InputDecoration(
                labelText: "按机车搜索",
                prefixIcon: SemanticIcon(
                  Icons.directions_railway,
                  semanticLabel: '搜索机车',
                ),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecordCard(WarningHistoryRecord record) {
    final scheme = Theme.of(context).colorScheme;
    final latest = record.latest;
    if (_manageMode) {
      final checked = _selectedForDeletion.contains(record.id);
      return Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: ListTile(
          leading: SemanticIconButton(
            icon: checked ? Icons.check_box : Icons.check_box_outline_blank,
            tooltip: checked ? "取消选择" : "选择此条记录",
            semanticLabel: checked
                ? "已选中，点击取消选择此条记录"
                : "未选中，点击选择此条记录",
            color: checked ? scheme.primary : null,
            onPressed: () => setState(() {
              if (checked) {
                _selectedForDeletion.remove(record.id);
              } else {
                _selectedForDeletion.add(record.id);
              }
            }),
          ),
          title: ResponsiveText(
            "车次：${record.trainNo}",
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          subtitle: ResponsiveText(
            "${_formatDateTime(record.startedAt)} 至 ${_formatDateTime(record.updatedAt)} · ${record.points.length} 个时刻",
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
          ),
          tileColor: Colors.transparent,
          onTap: () => setState(() {
            if (checked) {
              _selectedForDeletion.remove(record.id);
            } else {
              _selectedForDeletion.add(record.id);
            }
          }),
        ),
      );
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => _openDetail(record),
        onLongPress: () {
          setState(() {
            _manageMode = true;
            _selectedForDeletion.add(record.id);
          });
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: ResponsiveText(
                      "车次：${record.trainNo}",
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  SemanticIcon(
                    Icons.chevron_right,
                    semanticLabel: '点击查看车次 ${record.trainNo} 的详情',
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ResponsiveText(
                "${_formatDateTime(record.startedAt)} 至 ${_formatDateTime(record.updatedAt)} · ${record.points.length} 个时刻",
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
              const SizedBox(height: 8),
              _buildSummary(latest),
            ],
          ),
        ),
      ),
    );
  }

  void _openDetail(WarningHistoryRecord record) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => HistoryRecordDetailPage(record: record),
      ),
    );
  }

  void _exitManageMode() {
    setState(() {
      _manageMode = false;
      _selectedForDeletion.clear();
    });
  }

  Future<void> _confirmBatchDelete() async {
    if (_selectedForDeletion.isEmpty) return;
    final count = _selectedForDeletion.length;
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await A11yModalDialog.show<bool>(
      context,
      title: "批量删除",
      content: ResponsiveText(
        "确定删除选中的 $count 条历史记录？此操作不可撤销。",
        style: const TextStyle(fontSize: 15),
      ),
      actions: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const ResponsiveText("取消", style: TextStyle(fontSize: 15)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const ResponsiveText("删除", style: TextStyle(fontSize: 15)),
            ),
          ],
        ),
      ],
    );
    if (confirmed != true) return;
    await _historyService.deleteRecords(Set.from(_selectedForDeletion));
    if (!mounted) return;
    _exitManageMode();
    StatusSnackbar.success(context, "已删除 $count 条记录");
  }

  Future<void> _confirmClearAll() async {
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await A11yModalDialog.show<bool>(
      context,
      title: "清空全部历史",
      content: const ResponsiveText(
        "确定清空所有历史预警记录？此操作不可撤销。",
        style: TextStyle(fontSize: 15),
      ),
      actions: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const ResponsiveText("取消", style: TextStyle(fontSize: 15)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const ResponsiveText("清空", style: TextStyle(fontSize: 15)),
            ),
          ],
        ),
      ],
    );
    if (confirmed != true) return;
    await _historyService.clear();
    if (!mounted) return;
    StatusSnackbar.success(context, "已清空全部历史记录");
  }

  Widget _buildSummary(WarningHistoryPoint point) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _chip("机车", point.locomotive),
        _chip("上下行", point.direction),
        _chip("线路", point.line),
        _chip("最新里程", point.mileage),
        _chip("强度", point.signalStrength),
      ],
    );
  }

  Widget _chip(String label, String value) {
    return Chip(
      label: ResponsiveText(
        "$label：$value",
        style: const TextStyle(fontSize: 13, height: 1.5),
      ),
      visualDensity: VisualDensity.compact,
    );
  }

  List<WarningHistoryRecord> _filteredRecords() {
    final range = _selectedDate == null ? null : _buildDateRange();
    return _historyService.search(
      startAt: range?.$1,
      endAt: range?.$2,
      trainNo: _trainController.text,
      locomotive: _locomotiveController.text,
    );
  }

  (DateTime, DateTime) _buildDateRange() {
    final date = _selectedDate!;
    final start = _startTime == null
        ? DateTime(date.year, date.month, date.day)
        : DateTime(
            date.year,
            date.month,
            date.day,
            _startTime!.hour,
            _startTime!.minute,
          );
    final end = _endTime == null
        ? DateTime(date.year, date.month, date.day, 23, 59, 59, 999)
        : DateTime(
            date.year,
            date.month,
            date.day,
            _endTime!.hour,
            _endTime!.minute,
            59,
            999,
          );
    return (start, end);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      locale: const Locale('zh', 'CN'),
      initialDate: _selectedDate ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 1),
    );
    if (picked == null) return;
    setState(() => _selectedDate = picked);
  }

  Future<void> _pickTime({required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      helpText: isStart ? "选择开始时间" : "选择结束时间",
      cancelText: "取消",
      confirmText: "确定",
      hourLabelText: "小时",
      minuteLabelText: "分钟",
      initialTime: isStart
          ? (_startTime ?? const TimeOfDay(hour: 0, minute: 0))
          : (_endTime ?? const TimeOfDay(hour: 23, minute: 59)),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _startTime = picked;
      } else {
        _endTime = picked;
      }
    });
  }

  String _formatDate(DateTime value) => formatDate(value);
  String _formatDateTime(DateTime value) => formatDateTime(value);
  String _formatTimeOfDay(TimeOfDay value) =>
      '${_two(value.hour)}:${_two(value.minute)}';
  String _two(int value) => twoDigit(value);
}

String twoDigit(int value) => value.toString().padLeft(2, '0');

String formatDate(DateTime value) {
  return "${value.year}-${twoDigit(value.month)}-${twoDigit(value.day)}";
}

String formatDateTime(DateTime value) {
  return "${formatDate(value)} ${twoDigit(value.hour)}:${twoDigit(value.minute)}:${twoDigit(value.second)}";
}

/// 历史记录详情页：展示单条预警记录的地图动画和各时刻详情。
class HistoryRecordDetailPage extends StatefulWidget {
  final WarningHistoryRecord record;

  const HistoryRecordDetailPage({super.key, required this.record});

  @override
  State<HistoryRecordDetailPage> createState() =>
      _HistoryRecordDetailPageState();
}

class _HistoryRecordDetailPageState extends State<HistoryRecordDetailPage> {
  final MapLibreController _mapController = MapLibreController();

  late final List<WarningHistoryPoint> _validPoints;
  /// GCJ-02 坐标列表（已从 WGS-84 转换，用于地图显示）。
  late final List<LatLng> _validLatLngs;
  /// GCJ-02 动画路径点（动画播放时的已走过路径）。
  final List<LatLng> _animatedPathPoints = [];
  int _currentIndex = 0;
  Timer? _animationTimer;
  bool _isPlaying = false;
  bool _showAllPath = true;

  /// 当前地图上的线条（完整路径或动画路径）。
  List<MapPolyline> _polylines = [];
  /// 当前地图上的标记列表。
  List<MapMarker> _circles = [];

  static const double _defaultZoom = 14.0;

  @override
  void initState() {
    super.initState();
    _validPoints = _buildValidPoints();
    final wgs84Points =
        _validPoints.map(_parsePoint).whereType<LatLng>().toList();
    _validLatLngs = wgs84ListToGcj02(wgs84Points);
    if (_validLatLngs.isNotEmpty) {
      _animatedPathPoints.add(_validLatLngs.first);
    }
    _polylines = _buildPolylines();
    _circles = _buildCircles();

    // 地图就绪后将中心移动到当前路径点。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _moveCameraToCurrent();
    });
  }

  List<WarningHistoryPoint> _buildValidPoints() {
    return widget.record.points.where((p) {
      final lat = double.tryParse(p.latitude);
      final lon = double.tryParse(p.longitude);
      return lat != null &&
          lon != null &&
          lat >= -90 &&
          lat <= 90 &&
          lon >= -180 &&
          lon <= 180;
    }).toList();
  }

  cam_model.CameraPosition? get _cameraPosition {
    final cameraId = widget.record.points.firstOrNull?.cameraPositionId ?? '';
    if (cameraId.isEmpty) return null;
    for (final p in CameraPositionService.instance.positions) {
      if (p.id == cameraId) return p;
    }
    return null;
  }

  @override
  void dispose() {
    _animationTimer?.cancel();
    super.dispose();
  }

  /// 解析 WarningHistoryPoint 的字符串坐标为 WGS-84 LatLng。
  LatLng? _parsePoint(WarningHistoryPoint point) {
    final lat = double.tryParse(point.latitude);
    final lon = double.tryParse(point.longitude);
    if (lat == null || lon == null) return null;
    return LatLng(lat, lon);
  }

  // ---------------------------------------------------------------------------
  // Declarative annotation builders
  // ---------------------------------------------------------------------------

  /// 根据当前状态构建线条列表。
  List<MapPolyline> _buildPolylines() {
    if (_showAllPath && _validLatLngs.length > 1) {
      return [
        MapPolyline(
          points: _validLatLngs,
          color: const Color(0xFF0000FF),
          width: 3.0,
        ),
      ];
    } else if (!_showAllPath && _animatedPathPoints.length > 1) {
      return [
        MapPolyline(
          points: _animatedPathPoints,
          color: const Color(0xFF0000FF),
          width: 3.0,
        ),
      ];
    }
    return [];
  }

  List<MapMarker> _buildCircles() {
    final List<MapMarker> markers = [];

    final currentPoint =
        _validLatLngs.isEmpty ? null : _validLatLngs[_currentIndex];

    if (currentPoint != null) {
      markers.add(MapMarker(
        point: currentPoint,
        color: const Color(0xFFFF0000),
        size: 16,
      ));
    }

    final camera = _cameraPosition;
    if (camera != null) {
      final camGcj = wgs84ToGcj02(camera.latitude, camera.longitude);
      markers.add(MapMarker(
        point: camGcj,
        color: const Color(0xFF4CAF50),
        size: 16,
      ));
    }

    if (_validLatLngs.isNotEmpty) {
      markers.add(MapMarker(
        point: _validLatLngs.first,
        color: const Color(0xFF0000FF),
        size: 12,
      ));
    }

    if (_validLatLngs.length > 1) {
      markers.add(MapMarker(
        point: _validLatLngs.last,
        color: const Color(0xFFFF9800),
        size: 12,
      ));
    }

    return markers;
  }

  /// 更新声明式注解列表并触发重建。
  void _updateAnnotations() {
    setState(() {
      _polylines = _buildPolylines();
      _circles = _buildCircles();
    });
  }

  /// 将地图相机移动到当前动画帧对应的坐标。
  void _moveCameraToCurrent() {
    if (_validLatLngs.isEmpty) return;
    final currentPoint = _validLatLngs[_currentIndex];
    _mapController.move(currentPoint, _mapController.zoom);
  }

  // ---------------------------------------------------------------------------
  // Animation controls
  // ---------------------------------------------------------------------------

  void _startAnimation() {
    if (_validLatLngs.length < 2) return;
    _animationTimer?.cancel();
    setState(() {
      _isPlaying = true;
      _showAllPath = false;
      _currentIndex = 0;
      _animatedPathPoints
        ..clear()
        ..add(_validLatLngs.first);
    });
    _updateAnnotations();
    _advanceFrame();
  }

  void _advanceFrame() {
    if (_currentIndex >= _validLatLngs.length - 1) {
      setState(() => _isPlaying = false);
      return;
    }
    final current = _validPoints[_currentIndex];
    final next = _validPoints[_currentIndex + 1];
    final timeDiff = next.receivedAt.difference(current.receivedAt);
    // 10 倍速：真实时间差 / 10，但至少 200ms，最多 3s
    final durationMs =
        max(200, min(3000, timeDiff.inMilliseconds ~/ 10)).toInt();

    _animationTimer = Timer(Duration(milliseconds: durationMs), () {
      if (!mounted) return;
      setState(() {
        _currentIndex++;
        _animatedPathPoints.add(_validLatLngs[_currentIndex]);
      });
      _updateAnnotations();
      _moveCameraToCurrent();
      _advanceFrame();
    });
  }

  void _pauseAnimation() {
    _animationTimer?.cancel();
    setState(() => _isPlaying = false);
  }

  void _resetAnimation() {
    _animationTimer?.cancel();
    setState(() {
      _isPlaying = false;
      _currentIndex = 0;
      _showAllPath = true;
      _animatedPathPoints
        ..clear()
        ..addAll(_validLatLngs.isEmpty ? const [] : [_validLatLngs.first]);
    });
    if (_validLatLngs.isNotEmpty) {
      _moveCameraToCurrent();
    }
    _updateAnnotations();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final points = _validPoints;
    final hasMultiple = points.length > 1;

    return Scaffold(
      appBar: AppBar(
        title: ResponsiveText(
          "车次 ${widget.record.trainNo} 详情",
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      body: Column(
        children: [
          SizedBox(
            width: double.infinity,
            height: 280,
            child: Stack(
              children: [
                MapLibreMapWidget(
                  initialCenter: wgs84ToGcj02(39.9042, 116.4074),
                  initialZoom: _defaultZoom,
                  markers: _circles,
                  polylines: _polylines,
                  controller: _mapController,
                ),
                const MapAttribution(),
              ],
            ),
          ),
          if (hasMultiple)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  SemanticIconButton(
                    tooltip: _isPlaying ? "暂停播放" : "播放历史动画",
                    semanticLabel: _isPlaying
                        ? "暂停当前的历史路径动画"
                        : "开始播放历史路径动画，速度 10 倍",
                    onPressed: _isPlaying ? _pauseAnimation : _startAnimation,
                    icon: _isPlaying ? Icons.pause : Icons.play_arrow,
                  ),
                  SemanticIconButton(
                    tooltip: "重置动画",
                    semanticLabel: "停止并重置动画，显示完整路径",
                    onPressed: _resetAnimation,
                    icon: Icons.replay,
                  ),
                  ResponsiveText(
                    "${_currentIndex + 1} / ${points.length}",
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const Spacer(),
                  Semantics(
                    label: '当前动画播放速度为 10 倍',
                    child: ResponsiveText(
                      "速度：10x",
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              itemCount: widget.record.points.length,
              itemBuilder: (context, index) {
                final point = widget.record.points[index];
                final isCurrent = index == _currentIndex && _isPlaying;
                return ListTile(
                  dense: true,
                  leading: SemanticIcon(
                    isCurrent ? Icons.train : Icons.access_time,
                    semanticLabel: isCurrent
                        ? '当前位置'
                        : '历史时刻 ${formatDateTime(point.receivedAt)}',
                    color: isCurrent ? scheme.error : scheme.onSurfaceVariant,
                  ),
                  title: ResponsiveText(
                    formatDateTime(point.receivedAt),
                    style: const TextStyle(fontSize: 15),
                  ),
                  subtitle: ResponsiveText(
                    "强度：${point.signalStrength}  里程：${point.mileage}  线路：${point.line}\n"
                    "速度：${point.speed}  纬度：${point.latitude}  经度：${point.longitude}",
                    style: const TextStyle(fontSize: 13),
                  ),
                  tileColor: isCurrent
                      ? scheme.errorContainer.withValues(alpha: 0.4)
                      : Colors.transparent,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
