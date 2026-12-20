import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart' as ll;
import 'package:maplibre_gl/maplibre_gl.dart' as mgl;

import 'maplibre_map.dart';
import 'maplibre_map_mobile.dart' as webview;
import '../utils/ohos.dart';

/// Android / iOS 使用 maplibre_gl 原生渲染；其他桌面平台继续走 WebView 实现。
/// 鸿蒙（Flutter-OH）暂无 maplibre_gl / WebView 适配，先给占位提示。
State<MapLibreMapWidget> createMapLibreState() {
  if (!supportsMap) {
    return _UnsupportedMapState();
  }
  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    return _MapLibreNativeState();
  }
  return webview.createMapLibreState();
}

/// 鸿蒙首版没有可用的地图渲染实现
class _UnsupportedMapState extends State<MapLibreMapWidget> {
  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFe5e5e5),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            '鸿蒙版暂不支持地图显示，请在 Android / iOS 端查看',
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

const String _markersSource = 'tfm-markers-src';
const String _markersLayer = 'tfm-markers-circle';
const String _meSource = 'tfm-me-src';
const String _meRing1Layer = 'tfm-me-ring1';
const String _meRing2Layer = 'tfm-me-ring2';
const String _meDotLayer = 'tfm-me-dot';
const String _trainsSource = 'tfm-trains';
const String _trainsLayer = 'tfm-trains-dots';
const String _circlesSource = 'tfm-circles-src';
const String _circlesFillLayer = 'tfm-circles-fill';
const String _circlesStrokeLayer = 'tfm-circles-stroke';
const String _stationsSource = 'tfm-stations-src';
const String _stationsDotLayer = 'tfm-stations-dot';
const String _stationsLabelLayer = 'tfm-stations-label';

const List<String> _railCasingLayers = [
  'rw-casing-main',
  'rw-casing',
  'rw-hs-casing',
  'rw-bridge-casing',
  'rw-tunnel-base',
];

final RegExp _railLineLayerPattern = RegExp(r'^rw-.+-(under|ground|over)$');

/// 需要按设备像素比放大的样式属性（只放大线条宽度，字体和图标尺寸保持原样）
const Set<String> _scaledPaintProps = {'line-width'};

/// 描边 / 外框类图层：宽度保持样式原值，不随线路本体一起放大
const List<String> _outlineLayerMarkers = ['casing', 'outline', 'tunnel-base'];

class _MapLibreNativeState extends State<MapLibreMapWidget> {
  mgl.MapLibreMapController? _map;
  String? _styleJson;
  String? _initError;
  bool _styleReady = false;
  bool _readyNotified = false;
  bool _lastMoveWasGesture = false;

  late final _NativeControllerImpl _ctrlImpl;
  final List<_PolylineIds> _polylineLayers = [];

  /// 铁路线网原始配色（从 style JSON 中解析），用于切回标准配色
  final Map<String, dynamic> _railOriginalColors = {};

  // 列车气泡（Flutter 覆盖层，保持黑色半透明背景）
  List<_TrainLabel> _labels = [];
  final Map<String, int> _placements = {};
  final Map<String, _LabelSize> _labelSizes = {};
  bool _labelsHidden = false;
  int _labelToken = 0;
  Size _viewport = Size.zero;

  /// 列车图层同步串行化：高频率更新时合并为「写一次 + 最新数据再补一次」
  bool _trainSyncRunning = false;
  bool _trainSyncQueued = false;

  /// 原生 MapLibre 把样式里的 px 直接当物理像素绘制（不像 JS 版会乘
  /// devicePixelRatio），导致线条过细、虚线看不出。
  ///
  /// 这里按设备像素比放大线路本体（描边/外框保持样式原宽，不跟着变粗）；
  /// `line-dasharray` 以线宽为单位，线宽恢复后虚线长度也会自动恢复，
  /// 无需单独处理。
  double _sizeScale = 1.0;

  @override
  void initState() {
    super.initState();
    _ctrlImpl = _NativeControllerImpl(widget.initialZoom, {
      'lat': widget.initialCenter.latitude,
      'lng': widget.initialCenter.longitude,
    });
    _ctrlImpl.onScheme = _applyRailwayScheme;
    _loadStyle();
  }

  Future<void> _loadStyle() async {
    try {
      final raw = await rootBundle.loadString(maplibreStyleAssetPath);
      if (!mounted) return;
      final dpr = View.of(context).devicePixelRatio;
      if (dpr.isFinite && dpr > 0) {
        _sizeScale = dpr;
      }
      final style = _scaleStyleSizes(resolveMapStyle(raw), _sizeScale);
      debugPrint('MapLibre native style size scale: $_sizeScale');
      if (!mounted) return;
      setState(() => _styleJson = style);
    } catch (e) {
      debugPrint('MapLibre native style load failed: $e');
      if (mounted) setState(() => _initError = e.toString());
    }
  }

  /// 放大样式里线路本体的线宽（描边/外框保持原值）。
  /// 注意：MapLibre 只允许 `zoom` 出现在顶层 step/interpolate 里，
  /// 所以不能整体包一层 `['*', ...]`，只能放大插值输出值。
  /// line-dasharray 以线宽为单位，线宽放大后虚线长度自然恢复。
  String _scaleStyleSizes(String raw, double scale) {
    if (!(scale > 1)) return raw;
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return raw;
    final layers = decoded['layers'];
    if (layers is! List) return raw;
    for (final layer in layers) {
      if (layer is! Map) continue;
      final id = layer['id'];
      if (id is String && _outlineLayerMarkers.any(id.contains)) continue;
      _scaleSizeProps(layer['paint'], _scaledPaintProps, scale);
    }
    return jsonEncode(decoded);
  }

  void _scaleSizeProps(dynamic container, Set<String> names, double scale) {
    if (container is! Map) return;
    for (final name in names) {
      final value = container[name];
      if (value == null) continue;
      container[name] = _scaleStyleValue(value, scale);
    }
  }

  /// 按 [scale] 放大一个尺寸表达式：
  /// - 数字直接相乘；
  /// - `interpolate` / `step` 只放大输出值，保留顶层结构（zoom 只能在顶层）；
  /// - 其他表达式（不含 zoom）整体乘上比例。
  dynamic _scaleStyleValue(dynamic value, double scale) {
    if (value is num) return value * scale;
    if (value is List && value.isNotEmpty) {
      final head = value[0];
      if (head == 'interpolate') {
        final out = List<dynamic>.from(value);
        for (var i = 4; i < out.length; i += 2) {
          out[i] = _scaleStyleValue(out[i], scale);
        }
        return out;
      }
      if (head == 'step') {
        final out = List<dynamic>.from(value);
        if (out.length > 2) out[2] = _scaleStyleValue(out[2], scale);
        for (var i = 4; i < out.length; i += 2) {
          out[i] = _scaleStyleValue(out[i], scale);
        }
        return out;
      }
      return [
        '*',
        value,
        scale,
      ];
    }
    return value;
  }

  void _onMapCreated(mgl.MapLibreMapController controller) {
    _map = controller;
  }

  Future<void> _onStyleLoaded() async {
    final map = _map;
    if (map == null || _styleReady) return;
    _styleReady = true;
    _parseRailOriginalColors();
    try {
      await _createStaticLayers(map);
    } catch (e) {
      debugPrint('MapLibre native layer creation failed: $e');
    }
    await _readViewport();
    _ctrlImpl._map = map;
    widget.controller?.attach(_ctrlImpl);
    await _syncAll();
    if (!_readyNotified) {
      _readyNotified = true;
      widget.onMapReady?.call();
    }
  }

  Future<void> _createStaticLayers(mgl.MapLibreMapController map) async {
    await map.addGeoJsonSource(_markersSource, _emptyCollection());
    await map.addCircleLayer(
      _markersSource,
      _markersLayer,
      mgl.CircleLayerProperties(
        circleRadius: [
          'interpolate',
          ['linear'],
          ['zoom'],
          8,
          [
            '/',
            ['get', 'size'],
            4,
          ],
          15,
          [
            '/',
            ['get', 'size'],
            2,
          ],
        ],
        circleColor: ['get', 'color'],
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 2,
      ),
    );

    await map.addGeoJsonSource(_meSource, _emptyCollection());
    await map.addCircleLayer(
      _meSource,
      _meRing1Layer,
      mgl.CircleLayerProperties(
        circleRadius: [
          '/',
          ['get', 'size'],
          2,
        ],
        circleColor: 'rgba(0,0,0,0)',
        circleStrokeColor: ['get', 'color'],
        circleStrokeWidth: 3,
      ),
    );
    await map.addCircleLayer(
      _meSource,
      _meRing2Layer,
      mgl.CircleLayerProperties(
        circleRadius: [
          '/',
          ['get', 'size'],
          4,
        ],
        circleColor: 'rgba(0,0,0,0)',
        circleStrokeColor: ['get', 'color'],
        circleStrokeWidth: 2,
        circleStrokeOpacity: 0.8,
      ),
    );
    await map.addCircleLayer(
      _meSource,
      _meDotLayer,
      mgl.CircleLayerProperties(
        circleRadius: [
          '*',
          ['get', 'size'],
          0.14,
        ],
        circleColor: ['get', 'color'],
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 2,
      ),
    );

    await map.addGeoJsonSource(_trainsSource, _emptyCollection());
    await map.addCircleLayer(
      _trainsSource,
      _trainsLayer,
      mgl.CircleLayerProperties(
        circleRadius: [
          'interpolate',
          ['linear'],
          ['zoom'],
          8,
          3.2,
          12,
          4.8,
        ],
        circleColor: ['get', 'color'],
        circleStrokeWidth: 1.2,
        circleStrokeColor: '#ffffff',
      ),
    );

    await map.addGeoJsonSource(_circlesSource, _emptyCollection());
    await map.addFillLayer(
      _circlesSource,
      _circlesFillLayer,
      mgl.FillLayerProperties(
        fillColor: ['get', 'fillColor'],
        fillOpacity: 0.25,
      ),
    );
    await map.addLineLayer(
      _circlesSource,
      _circlesStrokeLayer,
      mgl.LineLayerProperties(
        lineColor: ['get', 'color'],
        lineWidth: 2,
        lineOpacity: 0.8,
      ),
    );

    await map.addGeoJsonSource(_stationsSource, _emptyCollection());
    await map.addCircleLayer(
      _stationsSource,
      _stationsDotLayer,
      mgl.CircleLayerProperties(
        circleRadius: 5,
        circleColor: '#C62828',
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 2,
      ),
    );
    await map.addSymbolLayer(
      _stationsSource,
      _stationsLabelLayer,
      mgl.SymbolLayerProperties(
        textField: ['get', 'name'],
        textFont: const ['Open Sans Regular', 'Arial Unicode MS Regular'],
        textSize: 14,
        textOffset: const [0, -1.2],
        textAnchor: 'bottom',
        textAllowOverlap: true,
        textIgnorePlacement: true,
        textKeepUpright: true,
        textColor: '#C62828',
        textHaloColor: 'rgba(255,255,255,0.95)',
        textHaloWidth: 2.5,
      ),
    );
  }

  void _parseRailOriginalColors() {
    final raw = _styleJson;
    if (raw == null || _railOriginalColors.isNotEmpty) return;
    try {
      final style = jsonDecode(raw) as Map<String, dynamic>;
      final layers = style['layers'];
      if (layers is! List) return;
      for (final layer in layers) {
        if (layer is! Map) continue;
        final id = layer['id'];
        if (id is! String || !_railLineLayerPattern.hasMatch(id)) continue;
        if (layer['type'] != 'line') continue;
        final paint = layer['paint'];
        final color = paint is Map ? paint['line-color'] : null;
        _railOriginalColors[id] = color;
      }
    } catch (e) {
      debugPrint('MapLibre native parse railway style failed: $e');
    }
  }

  Future<void> _applyRailwayScheme(String scheme) async {
    final map = _map;
    if (map == null || !_styleReady) {
      return;
    }
    for (final id in _railCasingLayers) {
      try {
        await map.setLayerVisibility(id, scheme == 'standard');
      } catch (_) {
        // 样式里可能没有该图层
      }
    }
    for (final entry in _railOriginalColors.entries) {
      dynamic color;
      if (scheme == 'speed') {
        color = _speedColorExpression();
      } else if (scheme == 'electrified') {
        color = _electrificationColorExpression();
      } else {
        color = entry.value;
      }
      try {
        await map.setLayerProperties(
          entry.key,
          mgl.LineLayerProperties(lineColor: color),
        );
      } catch (e) {
        debugPrint('MapLibre native set railway color failed: $e');
      }
    }
  }

  Future<void> _readViewport() async {
    final map = _map;
    if (map == null) return;
    final position = map.cameraPosition;
    if (position != null && position.zoom.isFinite) {
      _ctrlImpl._zoom = position.zoom;
      _ctrlImpl._center = {
        'lat': position.target.latitude,
        'lng': position.target.longitude,
      };
    }
    try {
      final region = await map.getVisibleRegion();
      _ctrlImpl._bounds = {
        'west': region.southwest.longitude,
        'south': region.southwest.latitude,
        'east': region.northeast.longitude,
        'north': region.northeast.latitude,
      };
    } catch (e) {
      debugPrint('MapLibre native read bounds failed: $e');
    }
  }

  Future<void> _syncAll() async {
    if (!_styleReady || _map == null) {
      return;
    }
    await _syncMarkers();
    await _syncPolylines();
    await _syncCircles();
    await _syncStations();
    await _syncTrains();
  }

  Future<void> _syncMarkers() async {
    final map = _map;
    if (map == null) return;
    final dots = <Map<String, dynamic>>[];
    final mine = <Map<String, dynamic>>[];
    for (final marker in widget.markers) {
      final feature = {
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': [marker.point.longitude, marker.point.latitude],
        },
        'properties': {
          'color': _hex(marker.color),
          'size': marker.size,
          'id': marker.id,
          'hasClick': marker.hasClick ? 1 : 0,
        },
      };
      if (marker.isMyLocation) {
        mine.add(feature);
      } else {
        dots.add(feature);
      }
    }
    await map.setGeoJsonSource(_markersSource, _collection(dots));
    await map.setGeoJsonSource(_meSource, _collection(mine));
  }

  Future<void> _syncPolylines() async {
    final map = _map;
    if (map == null) return;
    for (final ids in _polylineLayers) {
      try {
        await map.removeLayer(ids.layer);
      } catch (_) {}
      try {
        await map.removeSource(ids.source);
      } catch (_) {}
    }
    _polylineLayers.clear();
    for (var i = 0; i < widget.polylines.length; i++) {
      final polyline = widget.polylines[i];
      if (polyline.points.length < 2) continue;
      final sourceId = 'tfm-poly-$i';
      final layerId = 'tfm-poly-line-$i';
      final coords = polyline.points
          .map((p) => [p.longitude, p.latitude])
          .toList();
      try {
        await map.addGeoJsonSource(sourceId, {
          'type': 'Feature',
          'geometry': {'type': 'LineString', 'coordinates': coords},
          'properties': <String, dynamic>{},
        });
        await map.addLineLayer(
          sourceId,
          layerId,
          mgl.LineLayerProperties(
            lineColor: _hex(polyline.color),
            lineWidth: polyline.width * _sizeScale,
            lineJoin: 'round',
            lineCap: 'round',
          ),
        );
        _polylineLayers.add(_PolylineIds(sourceId, layerId));
      } catch (e) {
        debugPrint('MapLibre native polyline failed: $e');
      }
    }
  }

  Future<void> _syncCircles() async {
    final map = _map;
    if (map == null) return;
    final features = <Map<String, dynamic>>[];
    for (final circle in widget.circles) {
      features.add({
        'type': 'Feature',
        'geometry': _circlePolygon(
          circle.point.latitude,
          circle.point.longitude,
          circle.radius,
        ),
        'properties': {
          'color': _hex(circle.color),
          'fillColor': _hex(circle.fillColor),
        },
      });
    }
    await map.setGeoJsonSource(_circlesSource, _collection(features));
  }

  Future<void> _syncStations() async {
    final map = _map;
    if (map == null) return;
    final features = <Map<String, dynamic>>[];
    for (final station in widget.stationLabels) {
      features.add({
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': [station.point.longitude, station.point.latitude],
        },
        'properties': {'name': station.name},
      });
    }
    await map.setGeoJsonSource(_stationsSource, _collection(features));
  }

  Future<void> _syncTrains() async {
    // 平滑移动会以 10Hz 左右刷新列车位置；若上一次写入还没结束，
    // 只标记「有更新」，等当前写入完成后用最新数据再写一次，
    // 避免 platform channel 调用堆积导致一顿一顿。
    if (_trainSyncRunning) {
      _trainSyncQueued = true;
      return;
    }
    _trainSyncRunning = true;
    try {
      do {
        _trainSyncQueued = false;
        await _applyTrainFeatures();
      } while (_trainSyncQueued);
    } finally {
      _trainSyncRunning = false;
    }
  }

  Future<void> _applyTrainFeatures() async {
    final map = _map;
    if (map == null) return;
    final features = <Map<String, dynamic>>[];
    for (final train in widget.trainMarkers) {
      if (!train.point.latitude.isFinite || !train.point.longitude.isFinite) {
        continue;
      }
      features.add({
        'type': 'Feature',
        'properties': {'uid': train.uid, 'color': _hex(train.color)},
        'geometry': {
          'type': 'Point',
          'coordinates': [train.point.longitude, train.point.latitude],
        },
      });
    }
    await map.setGeoJsonSource(_trainsSource, _collection(features));
    _refreshTrainLabels();
  }

  // ── 列车气泡 ───────────────────────────────────────────────────────────────

  void _refreshTrainLabels() {
    final maxLabels = _ctrlImpl.zoom > 11 ? 40 : 24;
    final sorted = widget.trainMarkers
        .where((t) => t.lines.isNotEmpty && t.point.latitude.isFinite)
        .toList()
      ..sort((a, b) {
        if (a.highlighted != b.highlighted) return a.highlighted ? -1 : 1;
        if (a.level != b.level) return a.level - b.level;
        return a.uid.compareTo(b.uid);
      });
    final selected = sorted.take(maxLabels);
    final labels = <_TrainLabel>[];
    for (final train in selected) {
      final key = train.lines.join('\u0001');
      final size = _measureLabel(train, key);
      labels.add(
        _TrainLabel(
          uid: train.uid,
          point: train.point,
          color: train.color,
          lines: train.lines,
          level: train.level,
          highlighted: train.highlighted,
          width: size.width,
          height: size.height,
        ),
      );
    }
    _labels = labels;
    if (_labelsHidden || labels.isEmpty) {
      if (labels.isEmpty && mounted) setState(() {});
      return;
    }
    unawaited(_updateLabelPositions());
  }

  _LabelSize _measureLabel(MapTrainMarker train, String key) {
    final cacheKey = '${train.uid}\u0000$key';
    final cached = _labelSizes[cacheKey];
    if (cached != null) return cached;
    var width = 0.0;
    var height = 0.0;
    for (var i = 0; i < train.lines.length; i++) {
      final painter = TextPainter(
        text: TextSpan(text: train.lines[i], style: _labelTextStyle(i)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      width = math.max(width, painter.width);
      height += painter.height;
    }
    final size = _LabelSize(width + 10, height + 4);
    _labelSizes[cacheKey] = size;
    return size;
  }

  TextStyle _labelTextStyle(int index) {
    if (index == 0) {
      return const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: Colors.white,
        height: 1.25,
      );
    }
    return const TextStyle(
      fontSize: 10,
      color: Color(0xFFD9D9D9),
      height: 1.25,
    );
  }

  Future<void> _updateLabelPositions() async {
    final map = _map;
    if (map == null || _labels.isEmpty || _labelsHidden) return;
    final token = ++_labelToken;
    final labels = _labels;
    List<math.Point> points;
    try {
      points = await map.toScreenLocationBatch(
        labels.map((l) => mgl.LatLng(l.point.latitude, l.point.longitude)),
      );
    } catch (e) {
      debugPrint('MapLibre native project labels failed: $e');
      return;
    }
    if (!mounted || token != _labelToken || _labelsHidden) return;
    final count = math.min(labels.length, points.length);
    for (var i = 0; i < count; i++) {
      labels[i].x = points[i].x.toDouble();
      labels[i].y = points[i].y.toDouble();
    }
    _layoutLabels(labels, _viewport.width, _viewport.height);
    setState(() => _labels = labels);
  }

  void _layoutLabels(List<_TrainLabel> labels, double vw, double vh) {
    final placed = <_Rect>[];
    for (final label in labels) {
      placed.add(_Rect(label.x - 6, label.y - 6, label.x + 6, label.y + 6));
    }
    for (final label in labels) {
      final w = label.width;
      final h = label.height;
      final offsets = <List<double>>[
        [12, -h / 2],
        [-w - 12, -h / 2],
        [12, -h - 10],
        [12, 10],
        [-w - 12, -h - 10],
        [-w - 12, 10],
        [12, -h - 34],
        [12, 34],
      ];
      var best = _placements[label.uid] ?? 0;
      if (best < 0 || best >= offsets.length) best = 0;
      final order = <int>[
        best,
        for (var i = 0; i < offsets.length; i++)
          if (i != best) i,
      ];
      var bestScore = double.infinity;
      var chosen = best;
      for (final index in order) {
        final dx = offsets[index][0];
        final dy = offsets[index][1];
        final rect = _Rect(
          label.x + dx - 1,
          label.y + dy - 1,
          label.x + dx + w + 1,
          label.y + dy + h + 1,
        );
        var score = 0.0;
        for (final other in placed) {
          score += rect.overlapArea(other);
          if (score >= bestScore) break;
        }
        if (vw > 0 && vh > 0) {
          score += (math.max(0, -rect.left) + math.max(0, rect.right - vw)) * h;
          score += (math.max(0, -rect.top) + math.max(0, rect.bottom - vh)) * w;
        }
        if (score < bestScore) {
          bestScore = score;
          chosen = index;
        }
        if (score == 0) break;
      }
      _placements[label.uid] = chosen;
      label.dx = offsets[chosen][0];
      label.dy = offsets[chosen][1];
      label.visible = label.x > -300 &&
          label.y > -300 &&
          label.x < vw + 300 &&
          label.y < vh + 300;
      placed.add(
        _Rect(
          label.x + label.dx - 1,
          label.y + label.dy - 1,
          label.x + label.dx + w + 1,
          label.y + label.dy + h + 1,
        ),
      );
    }
  }

  // ── 相机与点击事件 ─────────────────────────────────────────────────────────

  void _onCameraMove(mgl.CameraPosition position) {
    if (position.zoom.isFinite) _ctrlImpl._zoom = position.zoom;
    _ctrlImpl._center = {
      'lat': position.target.latitude,
      'lng': position.target.longitude,
    };
    if (!_labelsHidden && _labels.isNotEmpty) {
      _labelToken++;
      _labelsHidden = true;
      if (mounted) setState(() {});
    }
  }

  Future<void> _onCameraIdle() async {
    if (!_styleReady) return;
    await _readViewport();
    if (!mounted) return;
    _labelsHidden = false;
    _refreshTrainLabels();
    widget.onPositionChanged?.call(_lastMoveWasGesture);
    _lastMoveWasGesture = false;
  }

  Future<void> _onMapClick(
    math.Point<double> point,
    mgl.LatLng coordinates,
  ) async {
    final map = _map;
    if (map != null) {
      try {
        final features = await map.queryRenderedFeatures(
          point,
          const [_trainsLayer, _markersLayer],
          null,
        );
        for (final feature in features) {
          final props = _featureProperties(feature);
          if (props == null) continue;
          final uid = props['uid'];
          if (uid is String && uid.isNotEmpty) {
            widget.onTrainTap?.call(uid);
            break;
          }
          final hasClick = props['hasClick'];
          if (hasClick == 1 || hasClick == true) {
            final id = props['id'];
            if (id is String) {
              for (final marker in widget.markers) {
                if (marker.id == id) {
                  marker.onTap?.call();
                  break;
                }
              }
            }
            break;
          }
        }
      } catch (e) {
        debugPrint('MapLibre native query features failed: $e');
      }
    }
    if (!mounted) return;
    widget.onMapTap?.call(ll.LatLng(coordinates.latitude, coordinates.longitude));
  }

  Map? _featureProperties(dynamic feature) {
    if (feature is! Map) return null;
    final props = feature['properties'];
    if (props is Map) return props;
    return feature;
  }

  @override
  void didUpdateWidget(MapLibreMapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_styleReady) return;
    // 列车平滑移动会以较高频率更新 trainMarkers，这里按图层分别同步，
    // 避免每次都重建 polyline / circles 等无关图层造成闪烁和卡顿。
    if (!identical(oldWidget.markers, widget.markers)) {
      unawaited(_syncMarkers());
    }
    if (!identical(oldWidget.polylines, widget.polylines)) {
      unawaited(_syncPolylines());
    }
    if (!identical(oldWidget.circles, widget.circles)) {
      unawaited(_syncCircles());
    }
    if (!identical(oldWidget.stationLabels, widget.stationLabels)) {
      unawaited(_syncStations());
    }
    if (!identical(oldWidget.trainMarkers, widget.trainMarkers)) {
      unawaited(_syncTrains());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initError != null) {
      return ColoredBox(
        color: const Color(0xFFe5e5e5),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '地图加载失败: $_initError',
              style: const TextStyle(fontSize: 12, color: Colors.red),
            ),
          ),
        ),
      );
    }
    final styleJson = _styleJson;
    if (styleJson == null) {
      return const ColoredBox(
        color: Color(0xFFe5e5e5),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = Size(constraints.maxWidth, constraints.maxHeight);
        return Stack(
          children: [
            Positioned.fill(
              child: Listener(
                // maplibre_gl 0.27.x 没有 onCameraMoveStarted(reason)，
                // 用指针事件近似判断「本次移动是否来自用户手势」
                onPointerMove: (_) => _lastMoveWasGesture = true,
                child: mgl.MapLibreMap(
                styleString: styleJson,
                initialCameraPosition: mgl.CameraPosition(
                  target: mgl.LatLng(
                    widget.initialCenter.latitude,
                    widget.initialCenter.longitude,
                  ),
                  zoom: widget.initialZoom,
                ),
                minMaxZoomPreference: const mgl.MinMaxZoomPreference(
                  maplibreMinZoom,
                  maplibreMaxZoom,
                ),
                rotateGesturesEnabled: false,
                tiltGesturesEnabled: false,
                compassEnabled: false,
                logoEnabled: false,
                trackCameraPosition: true,
                onMapCreated: _onMapCreated,
                onStyleLoadedCallback: _onStyleLoaded,
                onMapClick: _onMapClick,
                onCameraMove: _onCameraMove,
                onCameraIdle: _onCameraIdle,
                ),
              ),
            ),
            if (!_labelsHidden)
              for (final label in _labels)
                if (label.visible)
                  Positioned(
                    left: label.x + label.dx,
                    top: label.y + label.dy,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onTrainTap?.call(label.uid),
                      child: Container(
                        width: label.width,
                        height: label.height,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x9E000000),
                          borderRadius: BorderRadius.circular(2),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x59000000),
                              blurRadius: 3,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < label.lines.length; i++)
                              Text(
                                label.lines[i],
                                maxLines: 1,
                                softWrap: false,
                                textScaler: TextScaler.noScaling,
                                style: _labelTextStyle(i),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _labelToken++;
    _ctrlImpl._map = null;
    _ctrlImpl.onScheme = null;
    widget.controller?.detach();
    super.dispose();
  }
}

class _NativeControllerImpl {
  mgl.MapLibreMapController? _map;
  double _zoom;
  Map<String, double> _center;
  Map<String, double>? _bounds;
  void Function(String scheme)? onScheme;

  _NativeControllerImpl(this._zoom, this._center);

  void move(double lat, double lng, double zoom) {
    _center = {'lat': lat, 'lng': lng};
    _zoom = zoom;
    final map = _map;
    if (map == null) return;
    map
        .moveCamera(
          mgl.CameraUpdate.newLatLngZoom(mgl.LatLng(lat, lng), zoom),
        )
        .catchError((Object e) {
      debugPrint('MapLibre native move failed: $e');
      return false;
    });
  }

  void setRailwayScheme(String scheme) {
    onScheme?.call(scheme);
  }

  double get zoom => _zoom;
  Map<String, double> get center => _center;
  Map<String, double>? get bounds => _bounds;
}

class _PolylineIds {
  final String source;
  final String layer;

  const _PolylineIds(this.source, this.layer);
}

class _TrainLabel {
  final String uid;
  final ll.LatLng point;
  final Color color;
  final List<String> lines;
  final int level;
  final bool highlighted;
  final double width;
  final double height;
  double x = 0;
  double y = 0;
  double dx = 12;
  double dy = 0;
  bool visible = false;

  _TrainLabel({
    required this.uid,
    required this.point,
    required this.color,
    required this.lines,
    required this.level,
    required this.highlighted,
    required this.width,
    required this.height,
  });
}

class _LabelSize {
  final double width;
  final double height;

  const _LabelSize(this.width, this.height);
}

class _Rect {
  final double left;
  final double top;
  final double right;
  final double bottom;

  const _Rect(this.left, this.top, this.right, this.bottom);

  double overlapArea(_Rect other) {
    final w = math.min(right, other.right) - math.max(left, other.left);
    final h = math.min(bottom, other.bottom) - math.max(top, other.top);
    return (w > 0 && h > 0) ? w * h : 0;
  }
}

Map<String, dynamic> _emptyCollection() => _collection(const []);

Map<String, dynamic> _collection(List<Map<String, dynamic>> features) => {
      'type': 'FeatureCollection',
      'features': features,
    };

Map<String, dynamic> _circlePolygon(
  double lat,
  double lng,
  double radiusMeters, {
  int segments = 64,
}) {
  final coords = <List<double>>[];
  final latRad = lat * math.pi / 180;
  for (var i = 0; i <= segments; i++) {
    final angle = (i / segments) * 2 * math.pi;
    final dLat = (radiusMeters / 111320) * math.cos(angle);
    final dLng = (radiusMeters / (111320 * math.cos(latRad))) * math.sin(angle);
    coords.add([lng + dLng, lat + dLat]);
  }
  return {
    'type': 'Polygon',
    'coordinates': [coords],
  };
}

String _hex(Color color) {
  final red = (color.r * 255).round().clamp(0, 255).toRadixString(16).padLeft(
        2,
        '0',
      );
  final green = (color.g * 255).round().clamp(0, 255).toRadixString(16).padLeft(
        2,
        '0',
      );
  final blue = (color.b * 255).round().clamp(0, 255).toRadixString(16).padLeft(
        2,
        '0',
      );
  return '#$red$green$blue';
}

List<dynamic> _speedColorExpression() => [
      'case',
      ['has', 'maxspeed'],
      [
        'step',
        ['to-number', ['get', 'maxspeed'], -1],
        '#808080',
        0,
        '#0100CB',
        11,
        '#001ECB',
        21,
        '#003DCB',
        31,
        '#005BCB',
        41,
        '#007ACB',
        51,
        '#0098CB',
        61,
        '#00B7CB',
        71,
        '#00CBC1',
        81,
        '#00CBA2',
        91,
        '#00CB84',
        101,
        '#00CB66',
        111,
        '#00CB47',
        121,
        '#00CB29',
        131,
        '#00CB0A',
        141,
        '#14CB00',
        151,
        '#33CB00',
        161,
        '#51CB00',
        171,
        '#70CB00',
        181,
        '#8ECB00',
        191,
        '#ADCB00',
        201,
        '#CBCB00',
        211,
        '#CBAD00',
        221,
        '#CB8E00',
        231,
        '#CB7000',
        241,
        '#CB5100',
        251,
        '#CB3300',
        261,
        '#CB1400',
        271,
        '#CB0007',
        281,
        '#CB0025',
        291,
        '#CB0044',
        301,
        '#CB0062',
        321,
        '#CB0081',
        341,
        '#CB009F',
        361,
        '#CB00BD',
        381,
        '#BA00CB',
      ],
      '#808080',
    ];

List<dynamic> _electrificationColorExpression() {
  final freq = ['to-number', ['get', 'frequency'], 0];
  final volt = ['to-number', ['get', 'voltage'], 0];
  return [
    'case',
    ['!', ['has', 'electrified']],
    '#808080',
    ['==', ['get', 'electrified'], 'no'],
    '#000000',
    ['==', ['get', 'electrified'], 'rail'],
    '#797979',
    ['!', ['has', 'voltage']],
    '#808080',
    ['!', ['has', 'frequency']],
    '#808080',
    ['==', freq, 0],
    [
      'case',
      ['<', volt, 750],
      '#FF79B8',
      ['==', volt, 750],
      '#F930FF',
      ['<', volt, 1000],
      '#D033FF',
      ['==', volt, 1000],
      '#5C1CCB',
      ['<', volt, 1500],
      '#007ACB',
      ['==', volt, 1500],
      '#0098CB',
      ['<', volt, 3000],
      '#00B7CB',
      ['==', volt, 3000],
      '#0000FF',
      '#1969FF',
    ],
    [
      'case',
      ['<', volt, 15000],
      '#97FF2F',
      ['<', volt, 25000],
      '#F1F100',
      [
        'all',
        ['==', volt, 25000],
        ['==', freq, 50],
      ],
      '#FF0000',
      [
        'all',
        ['==', volt, 25000],
        ['==', freq, 60],
      ],
      '#C00000',
      '#FF9F19',
    ],
  ];
}
