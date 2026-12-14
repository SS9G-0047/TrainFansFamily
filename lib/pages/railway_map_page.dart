import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:train_fans_family/widgets/maplibre_map.dart';

import '../models/camera_position.dart';
import '../services/camera_position_service.dart';
import '../services/native_location_service.dart';
import '../services/train_position_service.dart';
import '../theme/responsive_text.dart';
import '../utils/map_config.dart';
import '../widgets/a11y.dart';
import '../widgets/status_snackbar.dart';
import 'camera_position_page.dart';
import 'train_position_detail_page.dart';

class RailwayMapPage extends StatefulWidget {
  /// 作为底部菜单分栏嵌入时置 false，去掉顶部标题栏
  final bool showAppBar;

  const RailwayMapPage({super.key, this.showAppBar = true});

  @override
  State<RailwayMapPage> createState() => _RailwayMapPageState();
}

enum _RailwayScheme {
  standard('标准', 'standard'),
  maxSpeed('最高速度', 'speed'),
  electrified('电气化', 'electrified');

  const _RailwayScheme(this.label, this.wire);

  final String label;
  final String wire;
}

class _RailwayMapPageState extends State<RailwayMapPage> {
  final CameraPositionService _cameraService = CameraPositionService.instance;
  final MapLibreController _mapController = MapLibreController();

  static const LatLng _initialCenter = LatLng(39.9042, 116.4074);

  _RailwayScheme _railwayScheme = _RailwayScheme.standard;

  // OpenRailwayMap 速度图例色带（10 km/h 一档）
  static const List<Color> _speedLegendColors = [
    Color(0xFF0100CB), Color(0xFF001ECB), Color(0xFF003DCB),
    Color(0xFF005BCB), Color(0xFF007ACB), Color(0xFF0098CB),
    Color(0xFF00B7CB), Color(0xFF00CBC1), Color(0xFF00CBA2),
    Color(0xFF00CB84), Color(0xFF00CB66), Color(0xFF00CB47),
    Color(0xFF00CB29), Color(0xFF00CB0A), Color(0xFF14CB00),
    Color(0xFF33CB00), Color(0xFF51CB00), Color(0xFF70CB00),
    Color(0xFF8ECB00), Color(0xFFADCB00), Color(0xFFCBCB00),
    Color(0xFFCBAD00), Color(0xFFCB8E00), Color(0xFFCB7000),
    Color(0xFFCB5100), Color(0xFFCB3300), Color(0xFFCB1400),
    Color(0xFFCB0007), Color(0xFFCB0025), Color(0xFFCB0044),
    Color(0xFFCB0062), Color(0xFFCB0081), Color(0xFFCB009F),
    Color(0xFFCB00BD), Color(0xFFBA00CB),
  ];

  LatLng? _myLocation;
  bool _showCameraPositions = false;
  bool _showMyLocation = false;
  bool _isLocating = false;
  List<MapMarker> _mapMarkers = const [];

  // 列车位置
  bool _showTrains = false;
  bool _trainLoading = false;
  double _zoom = 12;
  String? _trainDate;
  List<TrainPosition> _trains = const [];

  /// 平滑移动：每次轮询拿到「当前位置 + 未来帧」后拼成一条时间轴，
  /// 由独立小定时器按真实时间在时间轴上取点，保证两次轮询之间连续移动。
  List<TrainPosition> _displayTrains = const [];
  final Map<String, _TrainTrack> _trainTracks = {};

  /// 新数据与当前显示位置的偏差，短时间内衰减到 0，避免跳动
  final Map<String, _TrainCorrection> _trainCorrections = {};
  static const double _trainCorrectionThreshold = 0.00003; // 约 3 米
  Timer? _trainSmoothTimer;
  static const Duration _trainSmoothTick = Duration(milliseconds: 100);
  List<MapTrainMarker>? _trainMarkerCache;
  int _trainMarkerBucket = -1;
  List<TrainPosition>? _trainMarkerTrains;
  String? _trainMarkerSelected;
  String? _trainStatus;
  // 左上角状态条：屏幕内车数 / 提示 / 错误，错误统一在这里显示
  String? _trainMessage;
  bool _trainMessageIsError = false;
  DateTime? _trainMessageAt;
  Timer? _trainRefreshTimer;
  Timer? _trainDebounce;
  AppLifecycleListener? _lifecycleListener;

  // 选中的车次与轨迹浮窗
  static const Color _trainRouteColor = Color(0xFF00FF66);
  String? _selectedTrainUid;
  String? _selectedTrainCode;
  bool _trainPanelMinimized = false;
  List<MapPolyline> _routePolylines = const [];

  // 车站搜索（暂未启用）
  // final TextEditingController _searchController = TextEditingController();
  // List<RailwayStation> _searchResults = [];
  // bool _isSearching = false;
  // List<MapStationLabel> _stationLabels = [];
  // bool _showStationSearch = false;

  @override
  void initState() {
    super.initState();

    _cameraService.addListener(_onCameraServiceChanged);
    _cameraService.load();

    final gcj02Center = wgs84ToGcj02(
      _initialCenter.latitude,
      _initialCenter.longitude,
    );

    _mapController.move(gcj02Center, 12.0);

    // 退到后台时停掉 2 秒轮询，避免持续占用网络与浏览器渲染
    _lifecycleListener = AppLifecycleListener(
      onPause: _stopTrainRefreshTimer,
      onHide: _stopTrainRefreshTimer,
      onShow: _resumeTrainRefreshTimer,
      onResume: _resumeTrainRefreshTimer,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _updateMyLocation(moveToLocation: true, showError: false);
    });

    // 预取可查询日期，避免第一次打开“显示列车”时还要多等一个网络往返
    TrainPositionService.fetchDates().ignore();
  }

  @override
  void dispose() {
    _cameraService.removeListener(_onCameraServiceChanged);
    _lifecycleListener?.dispose();
    _trainRefreshTimer?.cancel();
    _trainDebounce?.cancel();
    _trainSmoothTimer?.cancel();
    // _searchController.dispose();
    super.dispose();
  }

  void _stopTrainRefreshTimer() {
    _trainRefreshTimer?.cancel();
    _trainRefreshTimer = null;
    _trainDebounce?.cancel();
    _stopTrainSmoothTimer();
  }

  void _resumeTrainRefreshTimer() {
    if (!_showTrains) return;
    _trainRefreshTimer?.cancel();
    _trainRefreshTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _refreshTrains();
    });
    _startTrainSmoothTimer();
    _refreshTrains();
  }

  void _startTrainSmoothTimer() {
    _trainSmoothTimer?.cancel();
    _trainSmoothTimer = Timer.periodic(_trainSmoothTick, (_) {
      _tickTrainSmooth();
    });
  }

  void _stopTrainSmoothTimer() {
    _trainSmoothTimer?.cancel();
    _trainSmoothTimer = null;
  }

  /// 按时间轴取当前应显示的位置，刷新显示列表。
  /// 位置没有变化（停站/已到达预测末端）时不再触发 setState。
  void _tickTrainSmooth() {
    if (!mounted || !_showTrains || _trains.isEmpty) return;
    final now = DateTime.now();
    final list = <TrainPosition>[];
    var changed = false;
    for (var i = 0; i < _trains.length; i++) {
      final train = _trains[i];
      final track = _trainTracks[train.uid];
      final point = track?.positionAt(now) ?? LatLng(train.lat, train.lon);
      var lat = point.latitude;
      var lon = point.longitude;
      final correction = _trainCorrections[train.uid];
      if (correction != null) {
        final remain = correction.remainingFactor(now);
        if (remain > 0) {
          lat += correction.dLat * remain;
          lon += correction.dLon * remain;
        }
      }
      final prev = i < _displayTrains.length ? _displayTrains[i] : null;
      if (prev != null && track != null) {
        // 只允许沿运动方向前进：新数据/预测误差导致的“后退”一律保持原位，
        // 等时间轴追上后自然继续，避免标注前后乱动。
        final ahead = track.positionAt(now.add(const Duration(milliseconds: 300)));
        final vLat = ahead.latitude - lat;
        final vLon = ahead.longitude - lon;
        final dLat = lat - prev.lat;
        final dLon = lon - prev.lon;
        if (vLat * dLat + vLon * dLon < 0 &&
            dLat.abs() + dLon.abs() > 1e-7) {
          lat = prev.lat;
          lon = prev.lon;
        }
      }
      if (prev == null || prev.lat != lat || prev.lon != lon) {
        changed = true;
      }
      list.add(train.withPoint(lat, lon));
    }
    if (!changed) return;
    setState(() => _displayTrains = list);
  }

  /// 把「当前位置 + 未来帧」拼成一条以发起请求时刻为原点的时间轴。
  _TrainTrack _buildTrainTrack(TrainPosition train, DateTime anchorAt) {
    final points = <_TrackPoint>[
      _TrackPoint(0, LatLng(train.lat, train.lon)),
    ];
    for (final frame in train.frames) {
      if (!frame.dtS.isFinite || frame.dtS <= 0) continue;
      if (!frame.lat.isFinite || !frame.lon.isFinite) continue;
      // 预测帧与当前位置相距过远时视为异常数据，跳过后面的帧
      if ((frame.lat - train.lat).abs() > 0.2 ||
          (frame.lon - train.lon).abs() > 0.2) {
        break;
      }
      points.add(_TrackPoint(frame.dtS, LatLng(frame.lat, frame.lon)));
    }
    return _TrainTrack(anchorAt: anchorAt, points: points);
  }

  void _onCameraServiceChanged() {
    if (!mounted) return;
    setState(_syncMarkers);
  }

  void _syncMarkers() {
    _mapMarkers = [..._buildCameraMarkers(), ..._buildMyLocationMarker()];
  }

  List<MapMarker> _buildCameraMarkers() {
    if (!_showCameraPositions) return [];

    return _cameraService.positions.map((pos) {
      final gcj02 = wgs84ToGcj02(pos.latitude, pos.longitude);

      return MapMarker(
        point: gcj02,
        color: const Color(0xFF2E7D32),
        size: 24,
        id: pos.id,
        hasClick: true,
        onTap: () => _showCameraPositionInfo(pos),
      );
    }).toList();
  }

  List<MapMarker> _buildMyLocationMarker() {
    if (!_showMyLocation || _myLocation == null) return [];

    final gcj02 = wgs84ToGcj02(_myLocation!.latitude, _myLocation!.longitude);

    return [
      MapMarker(
        point: gcj02,
        color: const Color(0xFF4CAF50),
        size: 36,
        isMyLocation: true,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // 作为分栏使用时没有标题栏，地图仍然铺满，但浮层要躲开状态栏
    final topInset =
        widget.showAppBar ? 0.0 : MediaQuery.paddingOf(context).top;
    return Scaffold(
      appBar: widget.showAppBar
          ? AppBar(title: const Text('铁路地图浏览'))
          : null,
      floatingActionButton: _selectedTrainUid == null
          ? FloatingActionButton.extended(
              onPressed: _locate,
              icon: _isLocating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.my_location),
              label: ResponsiveText(_isLocating ? '定位中' : '定位'),
            )
          : null,
      body: Stack(
        children: [
          MapLibreMapWidget(
            initialCenter: wgs84ToGcj02(
              _initialCenter.latitude,
              _initialCenter.longitude,
            ),
            initialZoom: 12,
            markers: _mapMarkers,
            polylines: _routePolylines,
            trainMarkers: _trainMarkers,
            onTrainTap: _onTrainTap,
            onMapReady: _onMapReady,
            onPositionChanged: _onMapMoved,
            // stationLabels: _stationLabels,
            controller: _mapController,
          ),
          // if (_showStationSearch) _buildStationSearchBar(),
          Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, 12 + topInset, 12, 12),
              child: _buildMapControls(),
            ),
          ),
          ..._buildTrainInfoOverlay(),
          const MapAttribution(),
          ..._buildRailwayLegend(),
          ..._buildTrainPanel(),
        ],
      ),
    );
  }

  Widget _buildMapControls() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: SizedBox(
          width: 190,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              A11ySwitchListTile(
                value: _showCameraPositions,
                title: '显示机位',
                onChanged: (value) {
                  setState(() {
                    _showCameraPositions = value;
                    _syncMarkers();
                  });
                },
              ),
              A11ySwitchListTile(
                value: _showMyLocation,
                title: '显示位置',
                onChanged: (value) async {
                  if (!value) {
                    setState(() {
                      _showMyLocation = false;
                      _syncMarkers();
                    });
                    return;
                  }

                  await _updateMyLocation(moveToLocation: false);
                },
              ),
              A11ySwitchListTile(
                value: _showTrains,
                title: '显示列车',
                subtitle: _trainStatus,
                onChanged: (value) async {
                  await _setShowTrains(value);
                },
              ),
              const Divider(height: 8),
              PopupMenuButton<_RailwayScheme>(
                initialValue: _railwayScheme,
                tooltip: '线网配色',
                onSelected: _setRailwayScheme,
                itemBuilder: (context) => [
                  for (final scheme in _RailwayScheme.values)
                    PopupMenuItem(
                      value: scheme,
                      child: Text(scheme.label),
                    ),
                ],
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  horizontalTitleGap: 8,
                  minLeadingWidth: 20,
                  leading: const Icon(Icons.palette_outlined, size: 20),
                  title: const Text('线网配色'),
                  subtitle: Text(_railwayScheme.label),
                  trailing: const Icon(Icons.arrow_drop_down),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _setRailwayScheme(_RailwayScheme scheme) {
    if (scheme == _railwayScheme) return;
    setState(() => _railwayScheme = scheme);
    _mapController.setRailwayScheme(scheme.wire);
  }

  List<Widget> _buildRailwayLegend() {
    if (_railwayScheme == _RailwayScheme.standard ||
        (_selectedTrainUid != null && !_trainPanelMinimized)) {
      return const [];
    }
    final theme = Theme.of(context);
    return [
      Positioned(
        left: 12,
        bottom: 12,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 200),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(10),
            boxShadow: const [
              BoxShadow(color: Color(0x33000000), blurRadius: 6),
            ],
          ),
          child: _railwayScheme == _RailwayScheme.maxSpeed
              ? _buildSpeedLegend(theme)
              : _buildElectrifiedLegend(theme),
        ),
      ),
    ];
  }

  Widget _buildSpeedLegend(ThemeData theme) {
    const labels = ['≤10', '80', '160', '240', '320', '380+'];
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: 9,
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '最高速度 km/h',
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: 180,
          height: 8,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            gradient: const LinearGradient(colors: _speedLegendColors),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: 180,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final label in labels) Text(label, style: labelStyle),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildElectrifiedLegend(ThemeData theme) {
    final labelStyle = theme.textTheme.labelSmall?.copyWith(fontSize: 9);
    Widget item(String label, Color color) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 4),
          Text(label, style: labelStyle),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '电气化制式',
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            item('未电气化', const Color(0xFF000000)),
            item('未知', const Color(0xFF808080)),
            item('第三轨', const Color(0xFF797979)),
            item('DC 750V', const Color(0xFFF930FF)),
            item('DC 1500V', const Color(0xFF0098CB)),
            item('DC 3000V', const Color(0xFF0000FF)),
            item('AC 15kV', const Color(0xFFF1F100)),
            item('AC 25kV 50Hz', const Color(0xFFFF0000)),
            item('AC 25kV 60Hz', const Color(0xFFC00000)),
            item('AC 其他', const Color(0xFFFF9F19)),
          ],
        ),
      ],
    );
  }

  List<Widget> _buildTrainInfoOverlay() {
    final message = _trainMessage;
    if (!_showTrains || message == null || message.isEmpty) return const [];

    // 右侧控制卡宽 190 + 内边距 16 + 右边距 12 + 与左侧间距 12
    const double controlsExtent = 230;
    final available = MediaQuery.sizeOf(context).width - 12 - controlsExtent;
    if (available < 96) return const [];

    final theme = Theme.of(context);
    final isError = _trainMessageIsError;
    return [
      Positioned(
        left: 12,
        top: 12 +
            (widget.showAppBar ? 0.0 : MediaQuery.paddingOf(context).top),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: available),
          child: Material(
            color: theme.colorScheme.surface.withValues(alpha: 0.92),
            elevation: 2,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: isError
                          ? theme.colorScheme.error
                          : _trainRouteColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      message,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: isError ? theme.colorScheme.error : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ];
  }

  // ── 列车位置 ─────────────────────────────────────────────────────────────

  void _onMapReady() {
    _mapController.setRailwayScheme(_railwayScheme.wire);
    final zoom = _mapController.zoom;
    if ((zoom - _zoom).abs() > 0.01) {
      setState(() => _zoom = zoom);
    }
    _scheduleTrainRefresh();
  }

  void _onMapMoved(bool _) {
    final zoom = _mapController.zoom;
    if ((zoom - _zoom).abs() > 0.01) {
      setState(() => _zoom = zoom);
    }
    _scheduleTrainRefresh();
  }

  void _scheduleTrainRefresh() {
    if (!_showTrains) return;
    _trainDebounce?.cancel();
    _trainDebounce = Timer(const Duration(milliseconds: 500), _refreshTrains);
  }

  Future<void> _setShowTrains(bool value) async {
    _stopTrainRefreshTimer();

    if (!value) {
      _trainTracks.clear();
      _trainCorrections.clear();
      setState(() {
        _showTrains = false;
        _trains = const [];
        _displayTrains = const [];
        _trainStatus = null;
        _setTrainMessage(null);
        _selectedTrainUid = null;
        _selectedTrainCode = null;
        _trainPanelMinimized = false;
        _routePolylines = const [];
      });
      return;
    }

    setState(() {
      _showTrains = true;
      _trainStatus = '加载中…';
      _setTrainMessage(null);
    });

    await _refreshTrains();

    if (!mounted || !_showTrains) return;
    _trainRefreshTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _refreshTrains();
    });
    _startTrainSmoothTimer();
  }

  Future<void> _refreshTrains() async {
    if (!_showTrains || _trainLoading) return;

    if (_zoom <= 7) {
      const hint = '放大到 Z8 以上显示列车';
      if (mounted &&
          (_trains.isNotEmpty ||
              _trainMessage != hint ||
              _trainMessageIsError)) {
        _trainTracks.clear();
        _trainCorrections.clear();
        setState(() {
          _trains = const [];
          _displayTrains = const [];
          _setTrainMessage(hint, isError: false);
        });
      }
      return;
    }

    final bounds = _mapController.bounds;
    if (bounds == null) return;

    _trainLoading = true;
    try {
      await _ensureTrainDate();
      final date = _trainDate;
      if (date == null) {
        throw const TrainPositionException('暂无列车位置数据');
      }

      // 以「发起请求的时刻」作为预测时间轴原点：接口返回的是该时刻的
      // 位置，响应慢时这段延迟会由未来帧自然补上，不会把标注拉回过去。
      final requestedAt = DateTime.now();
      // 精确到毫秒：t 是定位时间轴的原点，秒级截断会让服务端取样时间
      // 与本地时间轴错开最多 1 秒，表现为标注周期性前后抖动。
      final t = requestedAt.hour * 60 +
          requestedAt.minute +
          requestedAt.second / 60.0 +
          requestedAt.millisecond / 60000.0;

      // 接口 bbox、地图坐标空间与铁路矢量瓦片均为 WGS84，直接使用可视范围并稍作外扩
      const margin = 0.02;
      final minLon = bounds.west - margin;
      final maxLon = bounds.east + margin;
      final minLat = bounds.south - margin;
      final maxLat = bounds.north + margin;

      final frame = await TrainPositionService.fetchBox(
        date: date,
        t: t,
        minLon: minLon,
        minLat: minLat,
        maxLon: maxLon,
        maxLat: maxLat,
        limit: _zoom <= 9 ? 150 : (_zoom <= 11 ? 250 : 400),
      );

      if (!mounted || !_showTrains) return;

      // 时间轴原点取发起请求的时刻，响应延迟由未来帧补上；
      // 若新时间轴算出的当前位置与屏幕上的位置有明显差异（预测误差、
      // 请求变慢等），用一段短偏移量平滑收敛，避免忽前忽后的跳动。
      final receivedAt = DateTime.now();
      final previous = <String, LatLng>{
        for (final train in _displayTrains)
          train.uid: LatLng(train.lat, train.lon),
      };
      final tracks = <String, _TrainTrack>{};
      final corrections = <String, _TrainCorrection>{};
      final display = <TrainPosition>[];
      for (final train in frame.trains) {
        final track = _buildTrainTrack(train, requestedAt);
        tracks[train.uid] = track;
        final point = track.positionAt(receivedAt);
        var lat = point.latitude;
        var lon = point.longitude;
        final prevPoint = previous[train.uid];
        if (prevPoint != null) {
          final dLat = prevPoint.latitude - lat;
          final dLon = prevPoint.longitude - lon;
          const probe = Duration(milliseconds: 300);
          final ahead = track.positionAt(receivedAt.add(probe));
          final behind = track.positionAt(receivedAt.subtract(probe));
          final vLat = ahead.latitude - behind.latitude;
          final vLon = ahead.longitude - behind.longitude;
          if (vLat * dLat + vLon * dLon > 0) {
            // 当前显示位置比新数据更靠前：保持原位等时间轴追上，
            // 绝不为了“对齐”而让标注往回走。
            lat = prevPoint.latitude;
            lon = prevPoint.longitude;
          } else if (dLat.abs() > _trainCorrectionThreshold ||
              dLon.abs() > _trainCorrectionThreshold) {
            // 新数据在前方：用短偏移平滑追上，避免瞬间前跳
            final correction = _TrainCorrection(
              dLat: dLat,
              dLon: dLon,
              startAt: receivedAt,
            );
            corrections[train.uid] = correction;
            lat += correction.dLat;
            lon += correction.dLon;
          }
        }
        display.add(train.withPoint(lat, lon));
      }
      _trainTracks
        ..clear()
        ..addAll(tracks);
      _trainCorrections
        ..clear()
        ..addAll(corrections);

      setState(() {
        _trains = frame.trains;
        _displayTrains = display;
        _trainStatus = null;
        // 错误保留几秒再让位给车数，避免一闪而过看不清
        final errorAt = _trainMessageAt;
        final keepError = _trainMessageIsError &&
            errorAt != null &&
            DateTime.now().difference(errorAt) < const Duration(seconds: 6);
        if (!keepError) {
          _setTrainMessage(
            frame.total == 0 ? '屏幕内暂无列车' : '屏幕内 ${frame.total} 趟车',
            isError: false,
          );
        }
      });
    } catch (error) {
      if (!mounted || !_showTrains) return;
      setState(() {
        _trainStatus = null;
        _setTrainMessage(
          error is TrainPositionException ? error.message : '列车位置加载失败',
          isError: true,
        );
      });
    } finally {
      _trainLoading = false;
    }
  }

  void _setTrainMessage(String? message, {bool isError = false}) {
    _trainMessage = message;
    _trainMessageIsError = isError;
    _trainMessageAt = message == null ? null : DateTime.now();
  }

  Future<void> _ensureTrainDate() async {
    if (_trainDate != null) return;
    final dates = await TrainPositionService.fetchDates();
    if (dates.isEmpty) {
      throw const TrainPositionException('暂无列车位置数据');
    }

    final now = DateTime.now();
    final today = '${now.year.toString().padLeft(4, '0')}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}';
    _trainDate = dates.contains(today) ? today : dates.first;
  }

  List<MapTrainMarker> get _trainMarkers {
    final bucket = _zoom <= 7 ? 0 : (_zoom > 11 ? 2 : 1);
    final cached = _trainMarkerCache;
    if (cached != null &&
        bucket == _trainMarkerBucket &&
        identical(_displayTrains, _trainMarkerTrains) &&
        _selectedTrainUid == _trainMarkerSelected) {
      return cached;
    }
    final markers = _buildTrainMarkers();
    _trainMarkerBucket = bucket;
    _trainMarkerTrains = _displayTrains;
    _trainMarkerSelected = _selectedTrainUid;
    _trainMarkerCache = markers;
    return markers;
  }

  List<MapTrainMarker> _buildTrainMarkers() {
    if (!_showTrains || _zoom <= 7 || _displayTrains.isEmpty) {
      return const [];
    }

    final detailed = _zoom > 11;

    // 只有排在最前面、真正会画气泡的那几十趟车需要带文字，其余车只画圆点。
    // 手机端 JS 指令是走 URL 桥接下发的，JSON 越小越不容易卡。
    final maxLabels = detailed ? 40 : 24;
    final ordered = List<TrainPosition>.from(_displayTrains)
      ..sort((a, b) {
        final ha = a.uid == _selectedTrainUid ? 0 : 1;
        final hb = b.uid == _selectedTrainUid ? 0 : 1;
        if (ha != hb) return ha - hb;
        if (a.level != b.level) return a.level - b.level;
        return a.uid.compareTo(b.uid);
      });
    final labelledUids = <String>{
      for (var i = 0; i < ordered.length && i < maxLabels; i++) ordered[i].uid,
    };

    final markers = <MapTrainMarker>[];
    for (final train in _displayTrains) {
      final lines = <String>[];
      if (labelledUids.contains(train.uid)) {
        lines.add(train.code);
        if (detailed) {
          final next = train.nextStation;
          lines.add('下一站 ${(next == null || next.isEmpty) ? '—' : next}');
          lines.add(
            '${_delayText(train.delayMin)}  ${train.speedKmh.round()}km/h',
          );
        }
      }
      markers.add(
        MapTrainMarker(
          uid: train.uid,
          // 接口与铁路矢量瓦片同为 WGS84，直接标注才能贴合线路
          point: LatLng(train.lat, train.lon),
          color: _levelColor(train.level),
          lines: lines,
          level: train.level,
          highlighted: train.uid == _selectedTrainUid,
        ),
      );
    }
    return markers;
  }

  String _delayText(double delay) {
    if (delay > 1) return '+${delay.round()}\'';
    if (delay < -1) return '${delay.round()}\'';
    return '正点';
  }

  Color _levelColor(int level) {
    switch (level) {
      case 1:
        return const Color(0xFFFF5C5C);
      case 2:
        return const Color(0xFFFF9F43);
      case 3:
        return const Color(0xFFFFD166);
      case 4:
        return const Color(0xFF4DD0A8);
      case 5:
        return const Color(0xFF4DA3FF);
      case 6:
        return const Color(0xFF9AA7BD);
      default:
        return const Color(0xFF8FA3C8);
    }
  }

  void _onTrainTap(String uid) {
    _openTrainPanel(uid);
  }

  Future<void> _openTrainPanel(String uid) async {
    final date = _trainDate;
    if (date == null) return;

    String code = '';
    for (final train in _trains) {
      if (train.uid == uid) {
        code = train.code;
        break;
      }
    }
    if (code.isEmpty) return;

    setState(() {
      _selectedTrainUid = uid;
      _selectedTrainCode = code;
      _trainPanelMinimized = false;
      _routePolylines = const [];
    });

    try {
      final route = await TrainPositionService.fetchRoute(date: date, uid: uid);
      if (!mounted || _selectedTrainUid != uid) return;
      if (route.polyline.length < 2) return;

      setState(() {
        _routePolylines = [
          MapPolyline(
            points: route.polyline,
            color: _trainRouteColor,
            width: 4,
          ),
        ];
      });
    } catch (error) {
      if (!mounted || _selectedTrainUid != uid) return;
      setState(() {
        _setTrainMessage(
          error is TrainPositionException ? error.message : '轨迹加载失败',
          isError: true,
        );
      });
    }
  }

  void _closeTrainPanel() {
    if (_selectedTrainUid == null && _routePolylines.isEmpty) return;
    setState(() {
      _selectedTrainUid = null;
      _selectedTrainCode = null;
      _trainPanelMinimized = false;
      _routePolylines = const [];
    });
  }

  List<Widget> _buildTrainPanel() {
    final uid = _selectedTrainUid;
    final date = _trainDate;
    if (uid == null || date == null) return const [];

    if (_trainPanelMinimized) {
      return [
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: '关闭',
            onPressed: _closeTrainPanel,
            child: const Icon(Icons.close),
          ),
        ),
      ];
    }

    final height = (MediaQuery.sizeOf(context).height * 0.42)
        .clamp(260.0, 380.0)
        .toDouble();
    return [
      Positioned(
        left: 12,
        right: 12,
        bottom: 12,
        height: height,
        child: TrainPositionPanel(
          key: ValueKey(uid),
          date: date,
          uid: uid,
          code: _selectedTrainCode ?? '',
          onMinimize: () => setState(() => _trainPanelMinimized = true),
        ),
      ),
    ];
  }

  // 车站搜索（暂未启用）
  /*
  Widget _buildStationSearchBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Material(
        elevation: 4,
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          hintText: '输入车站名称搜索',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _isSearching
                              ? const Padding(
                                  padding: EdgeInsets.all(10),
                                  child: SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                )
                              : IconButton(
                                  icon: const Icon(Icons.clear),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {
                                      _searchResults = [];
                                      _stationLabels = [];
                                    });
                                  },
                                ),
                          border: const OutlineInputBorder(),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        onSubmitted: _searchStation,
                        textInputAction: TextInputAction.search,
                      ),
                    ),
                  ],
                ),
                if (_searchResults.isNotEmpty)
                  const SizedBox(height: 8),
                if (_searchResults.isNotEmpty)
                  SizedBox(
                    height: 120,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _searchResults.length,
                      itemBuilder: (context, index) {
                        final station = _searchResults[index];
                        return ListTile(
                          dense: true,
                          title: Text(station.name),
                          subtitle: Text(
                            '${station.latitude.toStringAsFixed(4)}, '
                            '${station.longitude.toStringAsFixed(4)}',
                          ),
                          trailing: const Icon(Icons.zoom_in),
                          onTap: () => _centerOnStation(station),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _searchStation(String name) async {
    if (name.trim().isEmpty) {
      setState(() {
        _searchResults = [];
        _stationLabels = [];
      });
      return;
    }

    setState(() => _isSearching = true);
    try {
      final results = await RailwayStationService.searchByName(
        name.trim(),
        limit: 10,
      );

      if (!mounted) return;

      setState(() {
        _searchResults = results;
        _stationLabels = results
            .map((s) => MapStationLabel(
                  name: s.name,
                  point: s.gcj02,
                ))
            .toList();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('搜索失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  void _centerOnStation(RailwayStation station) {
    final currentZoom = _mapController.zoom;
    _mapController.move(station.gcj02, currentZoom < 14 ? 14 : currentZoom);
  }
  */

  Future<void> _locate() async {
    await _updateMyLocation(moveToLocation: true, showError: true);
  }

  Future<void> _updateMyLocation({
    required bool moveToLocation,
    bool showError = true,
  }) async {
    if (_isLocating) return;

    setState(() => _isLocating = true);
    try {
      final location = await NativeLocationService.instance
          .getCurrentLocation();

      if (!mounted) return;
      if (location == null) {
        if (showError) {
          StatusSnackbar.warn(context, '无法获取当前位置，请授予定位权限并开启系统定位服务后重试。');
        }
        return;
      }

      final point = LatLng(location.latitude, location.longitude);
      setState(() {
        _myLocation = point;
        _showMyLocation = true;
        _syncMarkers();
      });

      if (moveToLocation) {
        final currentZoom = _mapController.zoom;
        final gcj02 = wgs84ToGcj02(point.latitude, point.longitude);
        _mapController.move(gcj02, currentZoom < 15 ? 15 : currentZoom);
      }
    } catch (error) {
      if (mounted && showError) {
        StatusSnackbar.error(context, '定位失败：$error');
      }
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  Future<void> _showCameraPositionInfo(CameraPosition position) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CameraPositionDetailPage(positionId: position.id),
      ),
    );
  }

  void _centerOnPosition(CameraPosition position) {
    final currentZoom = _mapController.zoom;

    final gcj02 = wgs84ToGcj02(position.latitude, position.longitude);

    _mapController.move(gcj02, currentZoom < 16 ? 16 : currentZoom);
  }
}

/// 时间轴上的一个预测点：相对取样时刻 [seconds] 秒的位置。
class _TrackPoint {
  final double seconds;
  final LatLng point;

  const _TrackPoint(this.seconds, this.point);
}

/// 单趟列车的平滑时间轴：当前位置 + 接口未来帧，按真实时间连续取点。
class _TrainTrack {
  final DateTime anchorAt;

  /// 按 [seconds] 升序，首项为 0 秒（取样时刻的当前位置）。
  final List<_TrackPoint> points;

  const _TrainTrack({required this.anchorAt, required this.points});

  LatLng positionAt(DateTime now) {
    if (points.isEmpty) return const LatLng(0, 0);
    if (points.length == 1) return points.first.point;

    final elapsed = now.difference(anchorAt).inMilliseconds / 1000.0;
    if (elapsed <= 0) return points.first.point;

    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final next = points[i];
      if (elapsed > next.seconds) continue;
      final span = next.seconds - prev.seconds;
      final t = span <= 0 ? 1.0 : ((elapsed - prev.seconds) / span).clamp(0.0, 1.0);
      return LatLng(
        prev.point.latitude + (next.point.latitude - prev.point.latitude) * t,
        prev.point.longitude +
            (next.point.longitude - prev.point.longitude) * t,
      );
    }
    // 超出预测帧范围时停在最后一帧，等下一次轮询接上
    return points.last.point;
  }
}

/// 新数据与当前显示位置的偏差：在 [duration] 内线性衰减到 0，
/// 用于请求延迟/预测误差造成的修正，避免标注瞬间前后跳。
class _TrainCorrection {
  final double dLat;
  final double dLon;
  final DateTime startAt;
  static const Duration duration = Duration(milliseconds: 700);

  const _TrainCorrection({
    required this.dLat,
    required this.dLon,
    required this.startAt,
  });

  double remainingFactor(DateTime now) {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    final elapsed = now.difference(startAt).inMilliseconds;
    if (elapsed <= 0) return 1;
    if (elapsed >= total) return 0;
    return 1 - elapsed / total;
  }
}
