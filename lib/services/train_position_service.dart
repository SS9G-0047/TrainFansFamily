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

/// 列车运动状态（接口 v=1 新增）
class TrainMotion {
  final double speedKmh;
  final double accelMps2;
  final double? bearingDeg;
  final double? travelledM;
  final double? remainingM;
  final String? nextStation;
  final double? etaMin;

  const TrainMotion({
    required this.speedKmh,
    required this.accelMps2,
    this.bearingDeg,
    this.travelledM,
    this.remainingM,
    this.nextStation,
    this.etaMin,
  });

  factory TrainMotion.fromJson(Map<String, dynamic> json) {
    return TrainMotion(
      speedKmh: (json['speed_kmh'] as num?)?.toDouble() ?? 0,
      accelMps2: (json['accel_mps2'] as num?)?.toDouble() ?? 0,
      bearingDeg: (json['bearing_deg'] as num?)?.toDouble(),
      travelledM: (json['travelled_m'] as num?)?.toDouble(),
      remainingM: (json['remaining_m'] as num?)?.toDouble(),
      nextStation: json['next_station'] as String?,
      etaMin: (json['eta_min'] as num?)?.toDouble(),
    );
  }
}

/// 未来帧位置（接口 v=1 新增），用于轮询间隔内做平滑插值
class TrainFramePoint {
  final double dtS; // 相对当前取样时刻的秒数
  final String? phase;
  final double lat;
  final double lon;
  final double? progress;
  final double speedKmh;
  final String? nextStation;

  const TrainFramePoint({
    required this.dtS,
    required this.lat,
    required this.lon,
    required this.speedKmh,
    this.phase,
    this.progress,
    this.nextStation,
  });

  factory TrainFramePoint.fromJson(Map<String, dynamic> json) {
    return TrainFramePoint(
      dtS: (json['dt_s'] as num?)?.toDouble() ?? 0,
      phase: json['phase'] as String?,
      lat: (json['lat'] as num?)?.toDouble() ?? 0,
      lon: (json['lon'] as num?)?.toDouble() ?? 0,
      progress: (json['progress'] as num?)?.toDouble(),
      speedKmh: (json['speed_kmh'] as num?)?.toDouble() ?? 0,
      nextStation: json['next_station'] as String?,
    );
  }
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
  final TrainMotion? motion;
  final List<TrainFramePoint> frames;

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
    this.motion,
    this.frames = const [],
  });

  factory TrainPosition.fromJson(Map<String, dynamic> json) {
    final rawMotion = json['motion'];
    final rawFrames = json['frames'];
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
      motion: rawMotion is Map<String, dynamic>
          ? TrainMotion.fromJson(rawMotion)
          : null,
      frames: rawFrames is List
          ? rawFrames
              .whereType<Map<String, dynamic>>()
              .map(TrainFramePoint.fromJson)
              .toList()
          : const [],
    );
  }

  /// 用插值后的坐标复制一份，供平滑动画期间渲染使用
  TrainPosition withPoint(double lat, double lon) {
    return TrainPosition(
      uid: uid,
      code: code,
      level: level,
      levelName: levelName,
      lat: lat,
      lon: lon,
      phase: phase,
      from: from,
      to: to,
      nextStation: nextStation,
      line: line,
      speedKmh: speedKmh,
      delayMin: delayMin,
      delayState: delayState,
      motion: motion,
      frames: frames,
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
  ///
  /// 使用接口 v=1 并附带未来帧（默认每 2 秒一帧、共 5 帧，约 10 秒缓冲），
  /// 客户端据此在两次轮询之间连续移动；请求变慢时先用缓存帧顶着，
  /// 不会出现忽前忽后的跳动。
  static Future<TrainPositionFrame> fetchBox({
    required String date,
    required double t,
    required double minLon,
    required double minLat,
    required double maxLon,
    required double maxLat,
    int limit = 400,
    int frames = 5,
    double frameStep = 2,
  }) async {
    final body = await _getJson('/box', {
      'date': date,
      // t 的单位是分钟：必须保留秒级精度。之前只取 1 位小数（6 秒粒度），
      // 2 秒轮询会让服务端位置在 6 秒一档里来回跳，造成标注忽前忽后。
      't': t.toStringAsFixed(4),
      'bbox': '$minLon,$minLat,$maxLon,$maxLat',
      'limit': '$limit',
      'v': '1',
      'frames': '$frames',
      'frame_step': '$frameStep',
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

  /// 按「始发日期 + 车次号 + 时刻」直接取位置，不需要 uid。
  ///
  /// 车次存在但 [t] 不在其运行窗口内时接口返回 found=false，这里返回 null；
  /// 车次不存在 / 参数错误由接口返回错误信息，抛出 [TrainPositionException]。
  static Future<TrainPosition?> fetchAt({
    required String date,
    required String code,
    required double t,
    int frames = 5,
    double frameStep = 2,
  }) async {
    final body = await _getJson('/at', {
      'date': date,
      'code': code,
      't': t.toStringAsFixed(4),
      'v': '1',
      'frames': '$frames',
      'frame_step': '$frameStep',
    });

    final raw = body['position'];
    if (body['found'] != true || raw is! Map<String, dynamic>) return null;
    return TrainPosition.fromJson(raw);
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
