import 'dart:math';

/// 行程类型。
enum TripType {
  walking('步行', '', null, 15.0, 10.0),
  cycling('骑行', '', null, 60.0, 15.0),
  car('汽车', '线路号', '线路号（留空自动获取）', 250.0, 30.0),
  train('火车', '车次', '车次（留空自动获取）', 400.0, 10.0),
  airplane('飞机', '航班号', '航班号（留空自动获取）', 1200.0, 30.0);

  final String label;
  final String idLabel;
  final String? idHint;
  final double maxSpeed; // 合理速度上限 km/h
  final double maxAcceleration; // 合理加速度上限 km/h per second
  const TripType(
    this.label,
    this.idLabel,
    this.idHint,
    this.maxSpeed,
    this.maxAcceleration,
  );

  /// 是否需要标识符输入。
  bool get hasIdentifier => idLabel.isNotEmpty;

  String get fromJsonKey => name;
}

/// 行程数据来源。
enum TripSource {
  /// 本机开始、按定位采集生成的行程
  local('本机记录'),

  /// 从 12306 订单/电子发票/本人车票导入的行程
  rail12306('12306 导入');

  final String label;
  const TripSource(this.label);

  static TripSource fromName(String? name) => TripSource.values.firstWhere(
    (t) => t.name == name,
    orElse: () => TripSource.local,
  );
}

/// 行程轨迹点模型。
class TripPoint {
  final DateTime timestamp;
  final double speed; // km/h
  final double latitude;
  final double longitude;
  final String mileage;
  final bool rejected; // true 表示该点为异常帧（GPS跳点/stale/加速度超限），不计入任何计算

  const TripPoint({
    required this.timestamp,
    required this.speed,
    required this.latitude,
    required this.longitude,
    required this.mileage,
    this.rejected = false,
  });

  bool get hasValidLocation =>
      latitude.abs() <= 90 &&
      longitude.abs() <= 180 &&
      !(latitude == 0 && longitude == 0);

  /// 是否为有效点（位置合法且未被剔除）。
  bool get isValid => hasValidLocation && !rejected;

  factory TripPoint.fromJson(Map<String, dynamic> json) {
    return TripPoint(
      timestamp: DateTime.parse(json['timestamp'] as String),
      speed: (json['speed'] as num?)?.toDouble() ?? 0,
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      mileage: json['mileage'] as String? ?? '',
      rejected: json['rejected'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'timestamp': timestamp.toIso8601String(),
    'speed': speed,
    'latitude': latitude,
    'longitude': longitude,
    'mileage': mileage,
    'rejected': rejected,
  };
}

/// 行程记录模型。
class TripRecord {
  final String id;
  final TripType tripType;
  final String tripName;
  final String identifier; // 车次/线路号/航班号
  final DateTime startedAt;
  final DateTime? endedAt;
  final List<TripPoint> points;

  /// 数据来源：本机记录或 12306 导入。
  final TripSource source;

  // —— 铁路行程属性（12306 导入时填写） ——
  final String fromStation;
  final String toStation;
  final String seatType; // 席别，如「二等座」
  final String seatName; // 车厢座位，如「05车12F」
  final double price; // 票价（元）
  final double railwayDistanceKm; // 铁路里程（km），0 表示未知

  /// 导入来源的去重键，抓同一张票不会重复写入。
  final String importKey;

  /// 本次行程是否开启过定位采集。
  final bool locationTracked;

  /// 从服务器取得的线路矢量（WGS84，按 [lat, lon] 存储）。
  ///
  /// 没有本机定位轨迹时（如 12306 导入行程），用它在详情页展示线路走向；
  /// 取到后写入行程记录，之后离线也能查看。
  final List<List<double>> routePolyline;

  /// 云端同步版本号：本机每次修改 +1，用于多端合并时判断新旧。
  final int revision;

  /// 本机最后一次修改时间，写入云端后供增量拉取排序。
  final DateTime updatedAt;

  TripRecord({
    required this.id,
    this.tripType = TripType.train,
    this.tripName = '',
    this.identifier = '',
    required this.startedAt,
    this.endedAt,
    required this.points,
    this.source = TripSource.local,
    this.fromStation = '',
    this.toStation = '',
    this.seatType = '',
    this.seatName = '',
    this.price = 0,
    this.railwayDistanceKm = 0,
    this.importKey = '',
    this.locationTracked = true,
    this.routePolyline = const [],
    this.revision = 1,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? endedAt ?? startedAt;

  /// 附上线路矢量后的新记录。
  ///
  /// [touch] 为 true 时同时递增同步版本（默认），用于触发云端同步。
  TripRecord withRouteVector(List<List<double>> polyline, {bool touch = true}) {
    return TripRecord(
      id: id,
      tripType: tripType,
      tripName: tripName,
      identifier: identifier,
      startedAt: startedAt,
      endedAt: endedAt,
      points: points,
      source: source,
      fromStation: fromStation,
      toStation: toStation,
      seatType: seatType,
      seatName: seatName,
      price: price,
      railwayDistanceKm: railwayDistanceKm,
      importKey: importKey,
      locationTracked: locationTracked,
      routePolyline: polyline,
      revision: touch ? revision + 1 : revision,
      updatedAt: touch ? DateTime.now() : updatedAt,
    );
  }

  /// 用新的同步版本与修改时间复制一条记录。
  TripRecord withRevision(int revision, DateTime updatedAt) {
    return TripRecord(
      id: id,
      tripType: tripType,
      tripName: tripName,
      identifier: identifier,
      startedAt: startedAt,
      endedAt: endedAt,
      points: points,
      source: source,
      fromStation: fromStation,
      toStation: toStation,
      seatType: seatType,
      seatName: seatName,
      price: price,
      railwayDistanceKm: railwayDistanceKm,
      importKey: importKey,
      locationTracked: locationTracked,
      routePolyline: routePolyline,
      revision: revision,
      updatedAt: updatedAt,
    );
  }

  /// 行程时长。
  Duration get duration {
    final end = endedAt ?? DateTime.now();
    return end.difference(startedAt);
  }

  /// 是否有本机定位轨迹。
  bool get hasTrack => points.isNotEmpty;

  /// 是否为 12306 导入的行程。
  bool get isImported => source != TripSource.local;

  /// 起讫站展示文本，缺任一端则为空。
  String get routeLabel => (fromStation.isEmpty || toStation.isEmpty)
      ? ''
      : '$fromStation → $toStation';

  /// 是否有可展示的铁路里程。
  bool get hasRailwayDistance => railwayDistanceKm > 0;

  /// 是否已缓存线路矢量。
  bool get hasRouteVector => routePolyline.length >= 2;

  /// 有效轨迹点（位置合法且未被剔除）。
  List<TripPoint> get validPoints => points.where((p) => p.isValid).toList();

  /// 总距离（公里），按相邻有效点 Haversine 距离累加。
  double get totalDistance {
    final valid = validPoints;
    if (valid.length < 2) return 0;
    double total = 0;
    for (int i = 1; i < valid.length; i++) {
      total += _haversineKm(
        valid[i - 1].latitude,
        valid[i - 1].longitude,
        valid[i].latitude,
        valid[i].longitude,
      );
    }
    return total;
  }

  /// 均速 = 总距离 / 有效点时间跨度（小时），km/h。
  ///
  /// 时间跨度仅取第一个有效点到最后一个有效点之间，
  /// 被剔除的点不参与计算（包括 warmup 阶段和 GPS 丢失阶段的时间）。
  /// 没有定位轨迹的导入行程按铁路里程与发到时间估算。
  double get averageSpeed {
    final valid = validPoints;
    if (valid.length < 2) {
      final hours = duration.inSeconds / 3600;
      if (railwayDistanceKm <= 0 || endedAt == null || hours <= 0) return 0;
      return railwayDistanceKm / hours;
    }
    final timeSpan = valid.last.timestamp.difference(valid.first.timestamp);
    final hours = timeSpan.inSeconds / 3600;
    if (hours <= 0) return 0;
    return totalDistance / hours;
  }

  /// 展示用里程：优先用定位轨迹累计，其次用导入的铁路里程。
  double get displayDistance =>
      totalDistance > 0 ? totalDistance : railwayDistanceKm;

  /// 最高速度（仅有效点）。
  double get maxSpeed {
    final valid = validPoints;
    if (valid.isEmpty) return 0;
    return valid.map((p) => p.speed).reduce(max);
  }

  /// 当前速度（最后一个有效点）。
  double get currentSpeed {
    for (int i = points.length - 1; i >= 0; i--) {
      if (points[i].isValid) return points[i].speed;
    }
    return 0;
  }

  /// 最新里程（取最后一个有效点的里程，跳过被剔除的点）。
  String get latestMileage => latestValid?.mileage ?? '--';

  TripPoint? get latest => points.isEmpty ? null : points.last;

  /// 最后一个有效点（跳过被剔除的点）。
  TripPoint? get latestValid {
    for (int i = points.length - 1; i >= 0; i--) {
      if (points[i].isValid) return points[i];
    }
    return null;
  }

  /// 显示标题：行程名称优先，其次起讫站，否则用标识符，再否则用类型标签。
  String get displayTitle {
    if (tripName.isNotEmpty) return tripName;
    if (routeLabel.isNotEmpty) return routeLabel;
    if (identifier.isNotEmpty) return identifier;
    return tripType.label;
  }

  factory TripRecord.fromJson(Map<String, dynamic> json) {
    // 向后兼容：旧数据没有 tripType / tripName / 新属性，identifier 从 trainNo 读取
    final tripTypeName = json['tripType'] as String?;
    final TripType tripType = tripTypeName != null
        ? TripType.values.firstWhere(
            (t) => t.name == tripTypeName,
            orElse: () => TripType.train,
          )
        : TripType.train;

    final points = (json['points'] as List<dynamic>? ?? [])
        .map((e) => TripPoint.fromJson(e as Map<String, dynamic>))
        .toList();

    return TripRecord(
      id: json['id'] as String,
      tripType: tripType,
      tripName: json['tripName'] as String? ?? '',
      identifier:
          (json['identifier'] as String?) ?? (json['trainNo'] as String? ?? ''),
      startedAt: DateTime.parse(json['startedAt'] as String),
      endedAt: json['endedAt'] != null
          ? DateTime.parse(json['endedAt'] as String)
          : null,
      points: points,
      source: TripSource.fromName(json['source'] as String?),
      fromStation: json['fromStation'] as String? ?? '',
      toStation: json['toStation'] as String? ?? '',
      seatType: json['seatType'] as String? ?? '',
      seatName: json['seatName'] as String? ?? '',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      railwayDistanceKm: (json['railwayDistanceKm'] as num?)?.toDouble() ?? 0,
      importKey: json['importKey'] as String? ?? '',
      // 旧数据一定开过定位；新数据没有该字段时按有无轨迹判断
      locationTracked: json['locationTracked'] as bool? ?? points.isNotEmpty,
      routePolyline: (json['routePolyline'] as List<dynamic>? ?? const [])
          .whereType<List<dynamic>>()
          .map((e) => e.whereType<num>().map((n) => n.toDouble()).toList())
          .where((e) => e.length >= 2)
          .toList(),
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'tripType': tripType.name,
    'tripName': tripName,
    'identifier': identifier,
    'startedAt': startedAt.toIso8601String(),
    'endedAt': endedAt?.toIso8601String(),
    'points': points.map((p) => p.toJson()).toList(),
    'source': source.name,
    'fromStation': fromStation,
    'toStation': toStation,
    'seatType': seatType,
    'seatName': seatName,
    'price': price,
    'railwayDistanceKm': railwayDistanceKm,
    'importKey': importKey,
    'locationTracked': locationTracked,
    'routePolyline': routePolyline,
    'revision': revision,
    'updatedAt': updatedAt.toIso8601String(),
  };

  /// Haversine 公式计算两点间距离（公里）。
  static double _haversineKm(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const r = 6371.0; // 地球半径 km
    final dLat = _toRad(lat2 - lat1);
    final dLon = _toRad(lon2 - lon1);
    final a =
        pow(sin(dLat / 2), 2) +
        pow(cos(_toRad(lat1)), 2) *
            pow(cos(_toRad(lat2)), 2) *
            pow(sin(dLon / 2), 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return r * c;
  }

  static double _toRad(double deg) => deg * pi / 180;
}
