import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:train_fans_family/widgets/maplibre_map.dart';

import '../models/trip_record.dart';
import '../services/account/account_service.dart';
import '../services/account/trip_sync_service.dart';
import '../services/trip_route_vector_service.dart';
import '../services/trip_service.dart';
import '../utils/map_config.dart';

class TripDetailPage extends StatefulWidget {
  final TripRecord record;

  const TripDetailPage({super.key, required this.record});

  @override
  State<TripDetailPage> createState() => _TripDetailPageState();
}

class _TripDetailPageState extends State<TripDetailPage> {
  final MapLibreController _mapController = MapLibreController();

  late final List<TripPoint> _validPoints;
  late final List<LatLng> _path;
  late final LatLng _defaultCenter;
  final List<LatLng> _animatedPath = [];
  int _currentIndex = 0;
  Timer? _timer;
  bool _isPlaying = false;
  bool _showAllPath = true;

  final List<MapPolyline> _polylines = [];

  final List<MapMarker> _circles = [];

  /// 服务器返回的线路矢量（已转换到 GCJ-02，用于地图展示）。
  final List<LatLng> _routeVector = [];
  bool _loadingRoute = false;
  String? _routeError;

  @override
  void initState() {
    super.initState();
    _validPoints = widget.record.validPoints;
    _path = wgs84ListToGcj02(
      _validPoints.map((p) => LatLng(p.latitude, p.longitude)).toList(),
    );
    _routeVector.addAll(
      wgs84ListToGcj02(
        widget.record.routePolyline.map((e) => LatLng(e[0], e[1])).toList(),
      ),
    );
    _defaultCenter = wgs84ToGcj02(39.9042, 116.4074);
    if (_path.isNotEmpty) _animatedPath.add(_path.first);
    _rebuildAnnotations();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_path.isNotEmpty) {
        final point = _showAllPath ? _path.last : _path[_currentIndex];
        _mapController.move(point, 14.0);
      } else if (_routeVector.isNotEmpty) {
        _centerOnRoute();
      }
      _maybeFetchRouteVector();
    });
    // 云同步状态变化时刷新「云端」一栏。
    TripSyncService.instance.addListener(_onSyncChanged);
    AccountService.instance.addListener(_onSyncChanged);
  }

  void _onSyncChanged() {
    if (mounted) setState(() {});
  }

  /// 当天且尚未缓存的行程，自动向服务器要一次线路矢量。
  void _maybeFetchRouteVector() {
    if (_loadingRoute || _routeVector.isNotEmpty) return;
    if (widget.record.identifier.trim().isEmpty) return;
    if (!TripRouteVectorService.isToday(widget.record)) return;
    _loadRouteVector();
  }

  Future<void> _loadRouteVector() async {
    if (_loadingRoute) return;
    setState(() {
      _loadingRoute = true;
      _routeError = null;
    });
    try {
      final polyline = await TripRouteVectorService.fetchForTrip(widget.record);
      if (!mounted) return;
      if (polyline == null || polyline.length < 2) {
        setState(() => _routeError = '服务器暂无这趟车的线路数据');
        return;
      }
      final stored = polyline.map((p) => [p.latitude, p.longitude]).toList();
      await TripService.instance.attachRouteVector(widget.record.id, stored);
      if (!mounted) return;
      setState(() {
        _routeVector
          ..clear()
          ..addAll(wgs84ListToGcj02(polyline));
      });
      _updateAnnotations();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _centerOnRoute();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _routeError = '获取失败：$error');
    } finally {
      if (mounted) setState(() => _loadingRoute = false);
    }
  }

  void _centerOnRoute() {
    if (_routeVector.isEmpty) return;
    _mapController.move(_routeVector[_routeVector.length ~/ 2], 8.0);
  }

  @override
  void dispose() {
    TripSyncService.instance.removeListener(_onSyncChanged);
    AccountService.instance.removeListener(_onSyncChanged);
    _timer?.cancel();
    super.dispose();
  }

  void _startAnimation() {
    if (_path.length < 2) return;
    _timer?.cancel();
    setState(() {
      _isPlaying = true;
      _showAllPath = false;
      _currentIndex = 0;
      _animatedPath
        ..clear()
        ..add(_path.first);
    });
    _updateAnnotations();
    _advance();
  }

  void _advance() {
    if (_currentIndex >= _path.length - 1) {
      setState(() => _isPlaying = false);
      return;
    }
    final current = _validPoints[_currentIndex];
    final next = _validPoints[_currentIndex + 1];
    final diff = next.timestamp.difference(current.timestamp);
    final ms = max(200, min(3000, diff.inMilliseconds ~/ 10));

    _timer = Timer(Duration(milliseconds: ms), () {
      if (!mounted) return;
      setState(() {
        _currentIndex++;
        _animatedPath.add(_path[_currentIndex]);
      });
      _updateAnnotations();
      _moveToPath(_currentIndex);
      _advance();
    });
  }

  void _pauseAnimation() {
    _timer?.cancel();
    setState(() => _isPlaying = false);
  }

  void _resetAnimation() {
    _timer?.cancel();
    setState(() {
      _isPlaying = false;
      _currentIndex = 0;
      _showAllPath = true;
      _animatedPath
        ..clear()
        ..addAll(_path.isEmpty ? const [] : [_path.first]);
    });
    _updateAnnotations();
    if (_path.isNotEmpty) {
      _moveToPath(0);
    }
  }

  /// 将相机移动到路径中指定索引的点。
  void _moveToPath(int index) {
    if (index < 0 || index >= _path.length) return;
    _mapController.move(_path[index], _mapController.zoom);
  }

  /// 根据 _showAllPath 和 _currentIndex 重建注记列表（不触发重建）。
  void _rebuildAnnotations() {
    _polylines.clear();
    _circles.clear();

    // 添加路径线
    final List<LatLng> linePoints;
    if (_showAllPath) {
      linePoints = _path;
    } else {
      linePoints = _animatedPath;
    }
    if (linePoints.length > 1) {
      _polylines.add(
        MapPolyline(
          points: linePoints,
          color: const Color(0xFF0000FF),
          width: 3,
        ),
      );
    }

    // 服务器线路矢量（无本机轨迹时作为主线路，有轨迹时作为参考线）
    if (_routeVector.length > 1) {
      _polylines.add(
        MapPolyline(
          points: _routeVector,
          color: const Color(0xFF00897B),
          width: 3,
        ),
      );
    }

    // 确定当前点
    final LatLng? currentPoint;
    if (_path.isEmpty) {
      currentPoint = null;
    } else if (_showAllPath) {
      currentPoint = _path.last;
    } else {
      currentPoint = _path[_currentIndex];
    }

    // 添加当前点标记（红色）
    if (currentPoint != null) {
      _circles.add(
        MapMarker(
          point: currentPoint,
          color: const Color(0xFFFF0000),
          size: 16,
        ),
      );
    }

    // 添加起点标记（蓝色）
    if (_path.isNotEmpty) {
      _circles.add(MapMarker(point: _path.first, color: Colors.red, size: 12));
    }

    // 添加终点标记（橙色）
    if (_path.length > 1) {
      _circles.add(MapMarker(point: _path.last, color: Colors.red, size: 12));
    }

    // 只有线路矢量、没有定位轨迹时，标出线路首尾
    if (_path.isEmpty && _routeVector.length > 1) {
      _circles.add(
        MapMarker(point: _routeVector.first, color: Colors.blue, size: 14),
      );
      _circles.add(
        MapMarker(point: _routeVector.last, color: Colors.orange, size: 14),
      );
    }
  }

  /// 更新地图上的路径线和标记圆点。
  ///
  /// 根据 _showAllPath 决定显示完整路径或动画路径，
  /// 根据 _currentIndex 决定当前点标记位置。
  void _updateAnnotations() {
    _rebuildAnnotations();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final record = _resolveRecord(widget.record);
    final duration = record.duration;
    final durationStr = record.endedAt == null && record.isImported
        ? "--"
        : "${duration.inHours.toString().padLeft(2, '0')}:"
              "${(duration.inMinutes % 60).toString().padLeft(2, '0')}:"
              "${(duration.inSeconds % 60).toString().padLeft(2, '0')}";

    return Scaffold(
      appBar: AppBar(title: Text(record.displayTitle)),
      body: Column(
        children: [
          // 行程信息卡片
          Card(
            margin: const EdgeInsets.all(12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(
                        _tripTypeIcon(record.tripType),
                        color: Colors.blue,
                        size: 28,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              record.displayTitle,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              "${record.tripType.label}"
                              "${record.identifier.isNotEmpty ? ' · ${record.tripType.idLabel}：${record.identifier}' : ''}"
                              "${record.source != TripSource.local ? ' · ${record.source.label}' : ''}",
                              style: TextStyle(
                                color: Colors.grey.shade600,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  Row(
                    children: [
                      _statItem(
                        "均速",
                        record.averageSpeed.toStringAsFixed(1),
                        "km/h",
                      ),
                      _statItem(
                        "最高",
                        record.hasTrack
                            ? record.maxSpeed.toStringAsFixed(0)
                            : "--",
                        record.hasTrack ? "km/h" : "",
                      ),
                      _statItem(
                        "里程",
                        record.displayDistance.toStringAsFixed(2),
                        "km",
                      ),
                      _statItem("时长", durationStr, ""),
                    ],
                  ),
                  _buildExtraInfo(record),
                ],
              ),
            ),
          ),
          // 地图（定位轨迹或服务器线路矢量）
          if (_path.isNotEmpty || _routeVector.isNotEmpty) ...[
            SizedBox(
              width: double.infinity,
              height: 300,
              child: Stack(
                children: [
                  MapLibreMapWidget(
                    initialCenter: _defaultCenter,
                    initialZoom: 14,
                    controller: _mapController,
                    markers: _circles,
                    polylines: _polylines,
                  ),
                  const MapAttribution(),
                ],
              ),
            ),
            if (_path.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _isPlaying ? _pauseAnimation : _startAnimation,
                      icon: Icon(_isPlaying ? Icons.pause : Icons.play_arrow),
                    ),
                    IconButton(
                      onPressed: _resetAnimation,
                      icon: const Icon(Icons.replay),
                    ),
                    Text(
                      "${_currentIndex + 1} / ${_path.length}",
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    Text(
                      "速度：10x",
                      style: TextStyle(
                        color: Colors.grey.shade600,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            // 轨迹点列表 / 仅线路矢量时的说明
            Expanded(
              child: _path.isEmpty
                  ? _buildRouteOnlyPanel()
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      itemCount: widget.record.points.length,
                      itemBuilder: (context, index) {
                        final p = widget.record.points[index];
                        final isCurrent =
                            index == _currentIndex && !_showAllPath;
                        return ListTile(
                          dense: true,
                          leading: isCurrent
                              ? Icon(
                                  _tripTypeIcon(widget.record.tripType),
                                  color: Colors.red,
                                )
                              : p.rejected
                              ? const Icon(
                                  Icons.warning_amber,
                                  color: Colors.orange,
                                  size: 20,
                                )
                              : const Icon(
                                  Icons.access_time,
                                  color: Colors.grey,
                                ),
                          title: Text(
                            _formatDateTime(p.timestamp),
                            style: p.rejected
                                ? TextStyle(
                                    color: Colors.grey.shade400,
                                    decoration: TextDecoration.lineThrough,
                                  )
                                : null,
                          ),
                          subtitle: Text(
                            "速度：${p.speed.toStringAsFixed(0)}km/h  里程：${p.mileage.isEmpty ? '--' : p.mileage}\n"
                            "纬度：${p.latitude}  经度：${p.longitude}${p.rejected ? '  [已剔除]' : ''}",
                            style: p.rejected
                                ? TextStyle(color: Colors.grey.shade400)
                                : null,
                          ),
                          tileColor: isCurrent
                              ? Colors.red.shade50
                              : Colors.transparent,
                        );
                      },
                    ),
            ),
          ] else
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.location_off_outlined,
                        size: 56,
                        color: Colors.grey.shade500,
                      ),
                      const SizedBox(height: 12),
                      const Text("本次行程未记录定位轨迹"),
                      const SizedBox(height: 6),
                      Text(
                        record.isImported
                            ? "该行程来自 12306 导入，只包含车票信息，不含本机定位。"
                            : "开始行程时未开启定位，或定位未采集到有效点。",
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 16),
                      _buildRouteActions(record),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 只有服务器线路矢量时的下半区说明。
  Widget _buildRouteOnlyPanel() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: [
        ListTile(
          leading: const Icon(Icons.route, color: Color(0xFF00897B)),
          title: const Text("已加载线路参考"),
          subtitle: const Text("本次行程未记录定位轨迹，地图显示服务器提供的线路走向。"),
        ),
        _buildRouteActions(widget.record),
      ],
    );
  }

  /// 线路矢量的加载状态与重试入口（仅当天、有车次的行程可用）。
  Widget _buildRouteActions(TripRecord record) {
    final canFetch =
        TripRouteVectorService.isToday(record) &&
        record.identifier.trim().isNotEmpty;
    if (!canFetch) return const SizedBox.shrink();
    if (_loadingRoute) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: SizedBox.square(
          dimension: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_routeError != null) ...[
          Text(
            _routeError!,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.orange.shade800, fontSize: 12),
          ),
          const SizedBox(height: 6),
        ],
        TextButton.icon(
          onPressed: _loadRouteVector,
          icon: const Icon(Icons.cloud_download_outlined),
          label: Text(_routeVector.isEmpty ? "从服务器获取线路矢量" : "重新获取线路矢量"),
        ),
      ],
    );
  }

  /// 取历史记录里的最新版本（云端合并或补充线路矢量后 revision 会变化）。
  TripRecord _resolveRecord(TripRecord fallback) {
    for (final item in TripService.instance.history) {
      if (item.id == fallback.id) return item;
    }
    return fallback;
  }

  /// 12306 导入带来的票面信息。
  Widget _buildExtraInfo(TripRecord record) {
    final rows = <Widget>[];
    if (record.routeLabel.isNotEmpty) {
      rows.add(_infoRow("起讫站", record.routeLabel));
    }
    final seat = [
      record.seatType,
      record.seatName,
    ].where((e) => e.isNotEmpty).join(" ");
    if (seat.isNotEmpty) rows.add(_infoRow("席别座位", seat));
    if (record.price > 0) {
      rows.add(_infoRow("票价", "¥${record.price.toStringAsFixed(2)}"));
    }
    if (record.hasRailwayDistance) {
      rows.add(
        _infoRow("铁路里程", "${record.railwayDistanceKm.toStringAsFixed(0)} km"),
      );
    }
    if (record.source != TripSource.local) {
      rows.add(_infoRow("数据来源", record.source.label));
    }
    if (rows.isNotEmpty) rows.add(const SizedBox(height: 4));
    rows.add(_infoRow("云端", _cloudText(record)));
    return Column(children: [const Divider(height: 16), ...rows]);
  }

  /// 「云端」一栏的说明文字。
  String _cloudText(TripRecord record) {
    return switch (TripSyncService.instance.cloudStateOf(record)) {
      TripCloudState.synced => '已上传云端，可在其他设备查看',
      TripCloudState.pending => '等待上传（自动同步中）',
      TripCloudState.localOnly => '未登录账号，暂不同步',
    };
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
          ),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 13))),
        ],
      ),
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

  Widget _statItem(String label, String value, String unit) {
    return Expanded(
      child: Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (unit.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: Text(
                    unit,
                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatDateTime(DateTime value) {
    return "${value.year}-${_two(value.month)}-${_two(value.day)} "
        "${_two(value.hour)}:${_two(value.minute)}:${_two(value.second)}";
  }

  String _two(int value) => value.toString().padLeft(2, '0');
}
