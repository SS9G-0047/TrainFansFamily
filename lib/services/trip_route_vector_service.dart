import 'package:latlong2/latlong.dart';

import '../models/trip_record.dart';
import 'railway_station_service.dart';
import 'train_position_service.dart';

/// 为「当天的行程」向 TFF 推演服务索取线路矢量。
///
/// 推演接口只接受 uid，这里用出发日期 + 车次在当前时刻的框选结果反查 uid，
/// 再用 uid 取整趟车的折线。查到的 uid 与「无数据」结果都会在本进程内缓存，
/// 避免反复打开行程详情时重复请求。
class TripRouteVectorService {
  static const _fullChina = _Bbox(
    minLon: 73,
    minLat: 18,
    maxLon: 135,
    maxLat: 54,
    limit: 6000,
    isChina: true,
  );

  /// 查询一次即可覆盖车站周边
  static const _stationMargin = 0.8;

  /// GPS 轨迹点外扩，覆盖列车已走过的范围
  static const _trackMargin = 0.8;

  static const _noDataTtl = Duration(minutes: 10);

  static final Map<String, String> _uidCache = {};
  static final Map<String, DateTime> _noDataUntil = {};

  /// 行程是否属于今天（只有当天有推演数据可取）。
  static bool isToday(TripRecord trip) {
    return _dateKey(trip.startedAt) == _dateKey(DateTime.now());
  }

  /// 取线路矢量；没有可用数据时返回 null。
  static Future<List<LatLng>?> fetchForTrip(TripRecord trip) async {
    final code = _primaryCode(trip.identifier);
    if (code.isEmpty || !isToday(trip)) return null;

    final date = _dateKey(trip.startedAt);
    final cacheKey = '$date|$code';
    final blockedUntil = _noDataUntil[cacheKey];
    if (blockedUntil != null && DateTime.now().isBefore(blockedUntil)) {
      return null;
    }

    final dates = await TrainPositionService.fetchDates();
    if (!dates.contains(date)) {
      _markNoData(cacheKey);
      return null;
    }

    final cachedUid = _uidCache[cacheKey];
    if (cachedUid != null) {
      final route = await _fetchRoute(date, cachedUid);
      if (route != null) return route;
      _uidCache.remove(cacheKey);
    }

    final codes = _codes(trip.identifier);
    final departMinutes = _minutesOfDay(trip.startedAt);
    final boxes = await _candidateBoxes(trip);

    for (final box in boxes) {
      // 中国全境查询很重，只试出发时刻一次；局部框选可按时间前后多试几次
      final offsets = box.isChina ? const [0.0] : const [0.0, 15.0, 40.0];
      for (final offset in offsets) {
        final frame = await TrainPositionService.fetchBox(
          date: date,
          t: _clampMinutes(departMinutes + offset),
          minLon: box.minLon,
          minLat: box.minLat,
          maxLon: box.maxLon,
          maxLat: box.maxLat,
          limit: box.limit,
          frames: 0,
        );
        for (final train in frame.trains) {
          if (!_matches(train.code, codes)) continue;
          _uidCache[cacheKey] = train.uid;
          final route = await _fetchRoute(date, train.uid);
          if (route != null) return route;
        }
      }
    }

    _markNoData(cacheKey);
    return null;
  }

  static Future<List<LatLng>?> _fetchRoute(String date, String uid) async {
    try {
      final route = await TrainPositionService.fetchRoute(date: date, uid: uid);
      return route.polyline.length >= 2 ? route.polyline : null;
    } on TrainPositionException {
      return null;
    }
  }

  /// 候选框选范围：本机轨迹 → 起讫站 → 中国全境。
  static Future<List<_Bbox>> _candidateBoxes(TripRecord trip) async {
    final boxes = <_Bbox>[];
    final trackBox = _trackBox(trip);
    if (trackBox != null) {
      boxes.add(trackBox);
    } else {
      // 车站库查询可能较慢，超时就退回中国全境查询
      final stationBox = await _stationBox(
        trip,
      ).timeout(const Duration(seconds: 4), onTimeout: () => null);
      if (stationBox != null) boxes.add(stationBox);
    }
    boxes.add(_fullChina);
    return boxes;
  }

  /// 用本机轨迹点的外接矩形缩小查询范围。
  static _Bbox? _trackBox(TripRecord trip) {
    if (trip.points.isEmpty) return null;
    var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0;
    for (final point in trip.points) {
      if (point.latitude < minLat) minLat = point.latitude;
      if (point.latitude > maxLat) maxLat = point.latitude;
      if (point.longitude < minLon) minLon = point.longitude;
      if (point.longitude > maxLon) maxLon = point.longitude;
    }
    return _Bbox(
      minLon: (minLon - _trackMargin).clamp(73.0, 135.0),
      minLat: (minLat - _trackMargin).clamp(18.0, 54.0),
      maxLon: (maxLon + _trackMargin).clamp(73.0, 135.0),
      maxLat: (maxLat + _trackMargin).clamp(18.0, 54.0),
      limit: 800,
    );
  }

  /// 用起讫站坐标缩小查询范围（车站库不可用时返回 null）。
  static Future<_Bbox?> _stationBox(TripRecord trip) async {
    final from = trip.fromStation.trim();
    final to = trip.toStation.trim();
    if (from.isEmpty || to.isEmpty) return null;
    try {
      final results = await Future.wait([
        RailwayStationService.searchByName(from),
        RailwayStationService.searchByName(to),
      ]);
      if (results[0].isEmpty || results[1].isEmpty) return null;
      final a = results[0].first;
      final b = results[1].first;
      final minLat = a.latitude < b.latitude ? a.latitude : b.latitude;
      final maxLat = a.latitude < b.latitude ? b.latitude : a.latitude;
      final minLon = a.longitude < b.longitude ? a.longitude : b.longitude;
      final maxLon = a.longitude < b.longitude ? b.longitude : a.longitude;
      return _Bbox(
        minLon: (minLon - _stationMargin).clamp(73.0, 135.0),
        minLat: (minLat - _stationMargin).clamp(18.0, 54.0),
        maxLon: (maxLon + _stationMargin).clamp(73.0, 135.0),
        maxLat: (maxLat + _stationMargin).clamp(18.0, 54.0),
        limit: 1200,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _matches(String serverCode, Set<String> codes) {
    // 服务端同一交路可能返回「G1228/G1225」这样的组合车次，需要拆分比对
    final serverCodes = serverCode
        .toUpperCase()
        .replaceAll(' ', '')
        .split('/')
        .where((e) => e.isNotEmpty);
    for (final code in serverCodes) {
      if (codes.contains(code)) return true;
    }
    return false;
  }

  static Set<String> _codes(String identifier) {
    return identifier
        .toUpperCase()
        .split('/')
        .map((e) => e.trim().replaceAll(' ', ''))
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  static String _primaryCode(String identifier) {
    final codes = _codes(identifier);
    return codes.isEmpty ? '' : codes.first;
  }

  static String _dateKey(DateTime time) {
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    return '${time.year}$month$day';
  }

  static double _minutesOfDay(DateTime time) {
    return time.hour * 60 + time.minute + time.second / 60;
  }

  static double _clampMinutes(double minutes) {
    if (minutes < 0) return 0;
    if (minutes > 1439) return 1439;
    return minutes;
  }

  static void _markNoData(String cacheKey) {
    _noDataUntil[cacheKey] = DateTime.now().add(_noDataTtl);
  }
}

class _Bbox {
  const _Bbox({
    required this.minLon,
    required this.minLat,
    required this.maxLon,
    required this.maxLat,
    required this.limit,
    this.isChina = false,
  });

  final double minLon;
  final double minLat;
  final double maxLon;
  final double maxLat;
  final int limit;
  final bool isChina;
}
