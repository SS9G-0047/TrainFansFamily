import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:train_fans_family/widgets/maplibre_map.dart';

import '../models/trip_record.dart';
import '../services/terms_service.dart';
import '../services/trip_service.dart';
import '../theme/responsive_text.dart';
import '../utils/map_config.dart';
import '../widgets/a11y.dart';
import '../widgets/semantic_icon.dart';
import 'import_12306_page.dart';
import 'trip_history_page.dart';

class TripPage extends StatefulWidget {
  /// 作为底部菜单分栏嵌入时置 false，去掉顶部标题栏
  final bool showAppBar;

  const TripPage({super.key, this.showAppBar = true});

  @override
  State<TripPage> createState() => _TripPageState();
}

class _TripPageState extends State<TripPage> {
  final TripService _tripService = TripService.instance;
  final MapLibreController _mapController = MapLibreController();

  /// Windows 端不允许开启行程，只能查看与导入。
  bool get _canStartTrip =>
      kIsWeb || defaultTargetPlatform != TargetPlatform.windows;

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

  /// 72 小时上限的询问弹窗是否已弹出（避免每秒重复弹）
  bool _limitDialogShown = false;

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
    // 连续记录超过 72 小时后自动暂停，询问是否继续（《使用条款》3.2）
    if (_tripService.sessionLimitReached && !_limitDialogShown) {
      _limitDialogShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _askSessionLimit());
    }
  }

  Future<void> _askSessionLimit() async {
    if (!mounted) return;
    final keepGoing = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("已连续开启定位 72 小时"),
        content: const Text("为控制位置采集时长，已停止定位采集，行程仍在继续计时。是否继续采集位置？"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("暂不采集"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("继续采集"),
          ),
        ],
      ),
    );
    _limitDialogShown = false;
    if (!mounted) return;
    if (keepGoing == true) {
      _tripService.continueAfterSessionLimit();
    } else {
      _tripService.dismissSessionLimitNotice();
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
        _polylines.add(
          MapPolyline(
            points: gcjPoints,
            color: const Color(0xFF1E88E5),
            width: 4,
          ),
        );
      }

      // 添加当前点标记（主色）
      if (validPoints.isNotEmpty) {
        final current = wgs84ToGcj02(
          validPoints.last.latitude,
          validPoints.last.longitude,
        );
        _circles.add(
          MapMarker(point: current, color: const Color(0xFFE53935), size: 16),
        );
      }

      // 添加起点标记（主色）
      if (validPoints.isNotEmpty) {
        final start = wgs84ToGcj02(
          validPoints.first.latitude,
          validPoints.first.longitude,
        );
        _circles.add(
          MapMarker(point: start, color: const Color(0xFF1E88E5), size: 12),
        );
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
      appBar: widget.showAppBar
          ? AppBar(
              title: ResponsiveText(
                "行程",
                style: Theme.of(context).textTheme.titleLarge,
              ),
              actions: [
                if (_tripService.state == TripState.idle)
                  SemanticIconButton(
                    icon: Icons.train_outlined,
                    tooltip: "从 12306 导入",
                    semanticLabel: "从 12306 导入行程",
                    onPressed: _openImport12306,
                  ),
                SemanticIconButton(
                  icon: Icons.history,
                  tooltip: "历史行程",
                  semanticLabel: "查看历史行程",
                  onPressed: () => _openTripHistory(context),
                ),
              ],
            )
          : null,
      body: SafeArea(
        top: !widget.showAppBar,
        bottom: false,
        child: Column(
          children: [
            // 去掉标题栏后，把「历史行程」入口收成右上角一个图标按钮
            if (!widget.showAppBar)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 4, top: 2),
                  child: SemanticIconButton(
                    icon: Icons.history,
                    tooltip: "历史行程",
                    semanticLabel: "查看历史行程",
                    onPressed: () => _openTripHistory(context),
                  ),
                ),
              ),
            _buildRecordPanel(context, record, isActive, scheme),
            if (isActive)
              Expanded(
                child: _tripService.isLocationTracking || record.hasTrack
                    ? _buildRealtimeMap(record, scheme)
                    : _buildNoLocationPlaceholder(scheme),
              )
            else
              Expanded(
                child: A11yEmptyState(
                  icon: _tripTypeIcon(_tripService.tripType),
                  title: _canStartTrip
                      ? "点击下方按钮开始新行程"
                      : "当前没有进行中的行程",
                  description: _canStartTrip
                      ? "开始行程与开启定位互相独立：不开定位也能记录行程，"
                            "只是不产生轨迹。也可以从 12306 导入已完成的行程。"
                      : "Windows 端不支持开启行程，记录请在手机端使用；"
                            "已完成的行程可以从 12306 导入后查看。",
                  actionButton: OutlinedButton.icon(
                    onPressed: _openImport12306,
                    icon: const Icon(Icons.train_outlined),
                    label: const Text("从 12306 导入"),
                  ),
                ),
              ),
          ],
        ),
      ),
      floatingActionButton: !isActive && _canStartTrip
          // 底部胶囊菜单浮在页面之上，按钮跟着抬高，别被它压住
          ? Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom,
              ),
              child: FloatingActionButton.extended(
                heroTag: 'trip_start',
                onPressed: _showTripSettingsDialog,
                icon: const Icon(Icons.play_arrow),
                label: const Text("开始行程"),
              ),
            )
          : null,
    );
  }

  // —— 行程设置对话框 ——

  void _openTripHistory(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TripHistoryPage()),
    );
  }

  void _openImport12306() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const Import12306Page()),
    );
  }

  void _showTripSettingsDialog() {
    TripType selectedType = TripType.train;
    bool trackLocation = true;
    final nameController = TextEditingController();
    final idController = TextEditingController();

    A11yModalDialog.show(
      context,
      title: "设置行程",
      content: StatefulBuilder(
        builder: (ctx, setDialogState) => SingleChildScrollView(
          child: Column(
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
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text("同时记录定位轨迹"),
                subtitle: const Text("关闭后只记录行程时间，不采集位置；行程进行中也可以单独开启"),
                value: trackLocation,
                onChanged: (v) => setDialogState(() => trackLocation = v),
              ),
            ],
          ),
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
            _startTripWithConsent(
              tripType: selectedType,
              tripName: nameController.text,
              identifier: idController.text,
              trackLocation: trackLocation,
            );
          },
          icon: const Icon(Icons.play_arrow),
          label: const Text("开始"),
        ),
      ],
    );
  }

  /// 开启定位前单独取得位置采集同意；拒绝时行程照常开始，只是不记录轨迹
  Future<void> _startTripWithConsent({
    required TripType tripType,
    required String tripName,
    required String identifier,
    bool trackLocation = true,
  }) async {
    var withLocation = trackLocation;
    if (withLocation && !TermsService.instance.tripConsent) {
      final agreed = await _askLocationConsent();
      if (!mounted) return;
      if (agreed == true) {
        await TermsService.instance.grantTripConsent();
      } else {
        withLocation = false;
      }
    }
    if (!mounted) return;
    _autoFollow = true;
    _lastCenteredTime = null;
    _tripService.startTrip(
      tripType: tripType,
      tripName: tripName,
      identifier: identifier,
      trackLocation: withLocation,
    );
  }

  /// 位置采集单独同意弹窗。返回 true 表示同意，其余表示暂不开启。
  Future<bool?> _askLocationConsent() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("位置采集说明"),
        content: const SingleChildScrollView(
          child: Text(
            "开启定位后，本软件每秒钟采集一次您的位置与时间戳，"
            "并在锁屏或切换到其他应用时继续采集，用于还原轨迹、"
            "计算平均速度与生成纪念海报。\n\n"
            "· 仅在行程开启定位期间采集，关闭定位或结束行程立即停止\n"
            "· 同时读取设备加速度传感器，仅用于校验速度、剔除异常轨迹点，"
            "原始加速度数据不保存、不上传\n"
            "· 单次超过 72 小时会自动暂停并询问是否继续\n"
            "· 数据只保存在本机，不上传任何服务器\n\n"
            "暂不开启时行程仍会照常记录，只是没有定位轨迹；"
            "车次查询、12306 导入等其余功能不受影响。",
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("暂不开启"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("同意并开启"),
          ),
        ],
      ),
    );
  }

  /// 行程进行中单独开启定位。
  Future<void> _enableLocationTracking() async {
    if (!TermsService.instance.tripConsent) {
      final agreed = await _askLocationConsent();
      if (!mounted || agreed != true) return;
      await TermsService.instance.grantTripConsent();
    }
    if (!mounted) return;
    _autoFollow = true;
    _lastCenteredTime = null;
    _tripService.enableLocationTracking();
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
              const SizedBox(height: 12),
              _buildLocationRow(scheme),
              const SizedBox(height: 8),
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
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (record.identifier.isNotEmpty)
          ResponsiveText(
            "${record.tripType.idLabel}：${record.identifier}",
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
      ],
    );
  }

  Widget _buildSpeedDisplay(TripRecord record, ColorScheme scheme) {
    final tracking = _tripService.isLocationTracking;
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
          tracking || record.hasTrack ? speed.toStringAsFixed(0) : "--",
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
          child: _statCard(
            "均速",
            record.averageSpeed.toStringAsFixed(1),
            "km/h",
            scheme,
          ),
        ),
        Expanded(
          child: _statCard(
            "最高",
            record.maxSpeed.toStringAsFixed(0),
            "km/h",
            scheme,
          ),
        ),
        Expanded(
          child: _statCard(
            "里程",
            record.totalDistance.toStringAsFixed(2),
            "km",
            scheme,
          ),
        ),
        Expanded(child: _statCard("时长", durationStr, "", scheme)),
      ],
    );
  }

  Widget _statCard(
    String label,
    String value,
    String unit,
    ColorScheme scheme,
  ) {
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
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            if (unit.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 2),
                child: ResponsiveText(
                  unit,
                  style: TextStyle(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// 定位状态行：行程与定位独立，可随时单独开启/停止。
  Widget _buildLocationRow(ColorScheme scheme) {
    final tracking = _tripService.isLocationTracking;
    return Row(
      children: [
        Icon(
          tracking ? Icons.gps_fixed : Icons.gps_off,
          size: 18,
          color: tracking ? scheme.primary : scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: ResponsiveText(
            tracking ? "正在记录定位轨迹" : "未记录定位轨迹（行程照常计时）",
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ),
        TextButton(
          onPressed: tracking
              ? _tripService.disableLocationTracking
              : _enableLocationTracking,
          child: Text(tracking ? "停止定位" : "开启定位"),
        ),
      ],
    );
  }

  /// 未开启定位时的占位区域。
  Widget _buildNoLocationPlaceholder(ColorScheme scheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.location_off_outlined,
              size: 56,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            ResponsiveText(
              "本次行程没有开启定位",
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            ResponsiveText(
              "行程仍在计时。需要轨迹时可在上方开启定位，只采集开启之后的部分。",
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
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
          // 底部胶囊菜单浮在页面之上，按钮抬到它上方
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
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
                        _tripService.isRecording ? "等待GPS定位..." : "已暂停",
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
