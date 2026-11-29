import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config/app_endpoints.dart';

/// 列车位置接口异常（网络错误、接口返回 ok=false 等）
class TrainPositionException implements Exception {
  final String message;

  const TrainPositionException(this.message);

  @override
  String toString() => message;
}

/// 某时刻某包围盒中的一列车
class TrainPosition {
  final String uid;
  final String code;
  final int level;
  final String? levelName;
  final double lat; // WGS84
  final double lon; // WGS84
  final String? phase;
  final String? from;
  final String? to;
  final String? nextStation;
  final String? line;
  final double speedKmh;
  final double delayMin; // 正数晚点，负数早点
  final String delayState;

  const TrainPosition({
    required this.uid,
    required this.code,
    required this.level,
    required this.lat,
    required this.lon,
    required this.speedKmh,
    required this.delayMin,
    required this.delayState,
    this.levelName,
    this.phase,
    this.from,
    this.to,
    this.nextStation,
    this.line,
  });

  factory TrainPosition.fromJson(Map<String, dynamic> json) {
    return TrainPosition(
      uid: json['uid'] as String? ?? '',
      code: json['code'] as String? ?? '',
      level: (json['level'] as num?)?.toInt() ?? 99,
      levelName: json['level_name'] as String?,
      lat: (json['lat'] as num?)?.toDouble() ?? 0,
      lon: (json['lon'] as num?)?.toDouble() ?? 0,
      phase: json['phase'] as String?,
      from: json['from'] as String?,
      to: json['to'] as String?,
      nextStation: json['next_station'] as String?,
      line: json['line'] as String?,
      speedKmh: (json['speed_kmh'] as num?)?.toDouble() ?? 0,
      delayMin: (json['delay_min'] as num?)?.toDouble() ?? 0,
      delayState: json['delay_state'] as String? ?? '正点',
    );
  }
}

/// box 查询结果
class TrainPositionFrame {
  final List<TrainPosition> trains;
  final int total;
  final bool truncated;
  final String? nowHm;

  const TrainPositionFrame({
    required this.trains,
    required this.total,
    required this.truncated,
    this.nowHm,
  });
}

/// 车次经停站
class TrainPositionCall {
  final String name;
  final double? arr; // 预计到达（当天分钟）
  final double? dep; // 预计出发（当天分钟）
  final double? planArr; // 计划到达
  final double? planDep; // 计划出发
  final double delay; // 正数晚点，负数早点
  final double? dwell;

  const TrainPositionCall({
    required this.name,
    required this.delay,
    this.arr,
    this.dep,
    this.planArr,
    this.planDep,
    this.dwell,
  });

  factory TrainPositionCall.fromJson(Map<String, dynamic> json) {
    return TrainPositionCall(
      name: json['name'] as String? ?? '',
      arr: (json['arr'] as num?)?.toDouble(),
      dep: (json['dep'] as num?)?.toDouble(),
      planArr: (json['plan_arr'] as num?)?.toDouble(),
      planDep: (json['plan_dep'] as num?)?.toDouble(),
      delay: (json['delay'] as num?)?.toDouble() ?? 0,
      dwell: (json['dwell'] as num?)?.toDouble(),
    );
  }
}

/// 单趟车详情（经停 + 预计正晚点）
class TrainPositionDetail {
  final String uid;
  final String code;
  final String? levelName;
  final List<TrainPositionCall> calls;

  const TrainPositionDetail({
    required this.uid,
    required this.code,
    required this.calls,
    this.levelName,
  });

  factory TrainPositionDetail.fromJson(Map<String, dynamic> json) {
    final rawCalls = json['calls'];
    return TrainPositionDetail(
      uid: json['uid'] as String? ?? '',
      code: json['code'] as String? ?? '',
      levelName: json['level_name'] as String?,
      calls: rawCalls is List
          ? rawCalls
              .whereType<Map<String, dynamic>>()
              .map(TrainPositionCall.fromJson)
              .toList()
          : const [],
    );
  }
}

/// 整趟车运行轨迹（按区间拼接后的折线）
class TrainRoute {
  final String uid;
  final String code;
  final List<LatLng> polyline;

  const TrainRoute({
    required this.uid,
    required this.code,
    required this.polyline,
  });

  factory TrainRoute.fromJson(Map<String, dynamic> json) {
    final raw = json['polyline'];
    final points = <LatLng>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is List && item.length >= 2) {
          final lat = (item[0] as num?)?.toDouble();
          final lon = (item[1] as num?)?.toDouble();
          if (lat != null && lon != null) {
            points.add(LatLng(lat, lon));
          }
        }
      }
    }
    return TrainRoute(
      uid: json['uid'] as String? ?? '',
      code: json['code'] as String? ?? '',
      polyline: points,
    );
  }
}

/// TFF 列车位置推演 API（/api/position/*）
class TrainPositionService {
  static const Duration _timeout = Duration(seconds: 12);
  static const Duration _dateCacheTtl = Duration(minutes: 10);

  static List<String>? _dateCache;
  static DateTime? _dateCacheAt;
  static Future<List<String>>? _dateInFlight;

  static Uri _uri(String path, Map<String, String> params) {
    return Uri.parse('${AppEndpoints.positionApiBase}/api/position$path')
        .replace(queryParameters: params);
  }

  static Future<Map<String, dynamic>> _getJson(
    String path,
    Map<String, String> params,
  ) async {
    final uri = _uri(path, params);
    final http.Response response;
    try {
      response = await http
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(_timeout);
    } catch (error) {
      throw TrainPositionException('网络请求失败：$error');
    }

    Map<String, dynamic> body;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const TrainPositionException('接口返回格式不正确');
      }
      body = decoded;
    } catch (error) {
      if (error is TrainPositionException) rethrow;
      throw TrainPositionException('接口返回解析失败（HTTP ${response.statusCode}）');
    }

    if (response.statusCode != 200 || body['ok'] != true) {
      final message = body['error'] as String?;
      throw TrainPositionException(
        message == null || message.isEmpty ? '请求失败（HTTP ${response.statusCode}）' : message,
      );
    }
    return body;
  }

  /// 有推演数据的日期，按日期倒序。
  /// 缓存 10 分钟并合并并发请求，避免反复开关列车时把同一请求发很多次。
  static Future<List<String>> fetchDates() {
    final cached = _dateCache;
    final cachedAt = _dateCacheAt;
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _dateCacheTtl) {
      return Future.value(cached);
    }
    final inFlight = _dateInFlight;
    if (inFlight != null) return inFlight;

    final future = _fetchDatesRemote();
    _dateInFlight = future;
    return future.whenComplete(() => _dateInFlight = null);
  }

  static Future<List<String>> _fetchDatesRemote() async {
    final body = await _getJson('/dates', const {});
    final dates = body['dates'];
    final list =
        dates is List ? dates.whereType<String>().toList() : const <String>[];
    if (list.isNotEmpty) {
      _dateCache = list;
      _dateCacheAt = DateTime.now();
    }
    return list;
  }

  /// 框内列车
  static Future<TrainPositionFrame> fetchBox({
    required String date,
    required double t,
    required double minLon,
    required double minLat,
    required double maxLon,
    required double maxLat,
    int limit = 400,
  }) async {
    final body = await _getJson('/box', {
      'date': date,
      't': t.toStringAsFixed(1),
      'bbox': '$minLon,$minLat,$maxLon,$maxLat',
      'limit': '$limit',
    });

    final rawTrains = body['trains'];
    return TrainPositionFrame(
      trains: rawTrains is List
          ? rawTrains
              .whereType<Map<String, dynamic>>()
              .map(TrainPosition.fromJson)
              .toList()
          : const [],
      total: (body['total'] as num?)?.toInt() ?? 0,
      truncated: body['truncated'] == true,
      nowHm: body['now_hm'] as String?,
    );
  }

  /// 单趟车经停与预计正晚点
  static Future<TrainPositionDetail> fetchTrain({
    required String date,
    required String uid,
  }) async {
    final body = await _getJson('/train', {'date': date, 'uid': uid});
    final train = body['train'];
    if (train is! Map<String, dynamic>) {
      throw const TrainPositionException('找不到该车次');
    }
    return TrainPositionDetail.fromJson(train);
  }

  /// 整趟车运行轨迹
  static Future<TrainRoute> fetchRoute({
    required String date,
    required String uid,
  }) async {
    final body = await _getJson('/route', {'date': date, 'uid': uid});
    return TrainRoute.fromJson(body);
  }
}
