import '../../models/trip_record.dart';

/// 行程云端同步的紧凑编码。
///
/// 目标是把单条行程压到尽量小：字段用单字母键、坐标保留 5 位小数（约 1 米）、
/// 轨迹时间改为相对行程起点的秒数，异常帧标记只在需要时出现。服务端收到后
/// 还会 zlib 压缩再加密，因此这里不重复压缩。
class TripSyncCodec {
  TripSyncCodec._();

  /// 单条最多上传的轨迹点数，超出时等间隔抽样（保留首尾）。
  static const int maxPoints = 50000;

  static Map<String, dynamic> encode(TripRecord record) {
    final startMs = record.startedAt.millisecondsSinceEpoch;
    final startSec = startMs ~/ 1000;

    final points = <List<dynamic>>[];
    final source = record.points;
    final step = source.length > maxPoints
        ? (source.length / maxPoints).ceil()
        : 1;
    for (var i = 0; i < source.length; i += step) {
      final point = source[i];
      final item = <dynamic>[
        _coord(point.latitude),
        _coord(point.longitude),
        point.timestamp.millisecondsSinceEpoch ~/ 1000 - startSec,
        _oneDecimal(point.speed),
      ];
      if (point.rejected) item.add(1);
      points.add(item);
    }
    if (step > 1 && source.isNotEmpty) {
      final last = source.last;
      final tail = <dynamic>[
        _coord(last.latitude),
        _coord(last.longitude),
        last.timestamp.millisecondsSinceEpoch ~/ 1000 - startSec,
        _oneDecimal(last.speed),
        if (last.rejected) 1,
      ];
      final already = points.isNotEmpty && points.last[2] == tail[2];
      if (!already) points.add(tail);
    }

    final latestMileage = record.latestValid?.mileage ?? '';

    return {
      't': record.tripType.index,
      'n': record.tripName,
      'c': record.identifier,
      's': record.source.index,
      'f': record.fromStation,
      'o': record.toStation,
      'e': record.seatType,
      'u': record.seatName,
      'p': record.price,
      'd': record.railwayDistanceKm,
      'k': record.importKey,
      'a': startMs,
      'b': record.endedAt?.millisecondsSinceEpoch ?? 0,
      'l': record.locationTracked ? 1 : 0,
      if (latestMileage.isNotEmpty) 'm': latestMileage,
      'q': points,
      'r': [
        for (final item in record.routePolyline)
          if (item.length >= 2) [_coord(item[0]), _coord(item[1])],
      ],
    };
  }

  /// 解码云端行程；[revision] 与 [updatedAt] 来自服务端行元数据。
  static TripRecord? decode(
    Map<String, dynamic>? data, {
    required String id,
    required int revision,
    required DateTime updatedAt,
  }) {
    if (data == null) return null;
    final startMs = _int(data['a']);
    if (startMs <= 0) return null;
    final startedAt = DateTime.fromMillisecondsSinceEpoch(startMs);
    final endedMs = _int(data['b']);

    final tripTypeIndex = _int(data['t']);
    final sourceIndex = _int(data['s']);

    final points = <TripPoint>[];
    for (final raw in (data['q'] as List<dynamic>? ?? const [])) {
      if (raw is! List || raw.length < 4) continue;
      final rejected = raw.length > 4 && _int(raw[4]) == 1;
      points.add(
        TripPoint(
          timestamp: DateTime.fromMillisecondsSinceEpoch(
            startMs + _int(raw[2]) * 1000,
          ),
          speed: _double(raw[3]),
          latitude: _double(raw[0]),
          longitude: _double(raw[1]),
          mileage: '',
          rejected: rejected,
        ),
      );
    }

    final latestMileage = data['m']?.toString() ?? '';
    if (latestMileage.isNotEmpty) {
      for (var i = points.length - 1; i >= 0; i--) {
        if (!points[i].rejected) {
          points[i] = TripPoint(
            timestamp: points[i].timestamp,
            speed: points[i].speed,
            latitude: points[i].latitude,
            longitude: points[i].longitude,
            mileage: latestMileage,
            rejected: false,
          );
          break;
        }
      }
    }

    final route = <List<double>>[];
    for (final raw in (data['r'] as List<dynamic>? ?? const [])) {
      if (raw is List && raw.length >= 2) {
        route.add([_double(raw[0]), _double(raw[1])]);
      }
    }

    return TripRecord(
      id: id,
      tripType:
          TripType.values[tripTypeIndex.clamp(0, TripType.values.length - 1)],
      tripName: data['n']?.toString() ?? '',
      identifier: data['c']?.toString() ?? '',
      startedAt: startedAt,
      endedAt: endedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(endedMs)
          : null,
      points: points,
      source:
          TripSource.values[sourceIndex.clamp(0, TripSource.values.length - 1)],
      fromStation: data['f']?.toString() ?? '',
      toStation: data['o']?.toString() ?? '',
      seatType: data['e']?.toString() ?? '',
      seatName: data['u']?.toString() ?? '',
      price: _double(data['p']),
      railwayDistanceKm: _double(data['d']),
      importKey: data['k']?.toString() ?? '',
      locationTracked: _int(data['l']) == 1,
      routePolyline: route,
      revision: revision,
      updatedAt: updatedAt,
    );
  }

  static double _coord(double value) =>
      double.tryParse(value.toStringAsFixed(5)) ?? 0;

  static double _oneDecimal(double value) =>
      double.tryParse(value.toStringAsFixed(1)) ?? 0;

  static int _int(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static double _double(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }
}
