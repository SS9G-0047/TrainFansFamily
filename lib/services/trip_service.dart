import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/trip_record.dart';
import 'ble_warning_service.dart';
import 'lock_screen_overlay.dart';
import 'motion_sensor_service.dart';
import 'native_location_service.dart';

/// 行程状态。
enum TripState { idle, recording, paused }

/// 已删除行程的墓碑，等待同步到云端后清除。
class TripTombstone {
  const TripTombstone({
    required this.id,
    required this.revision,
    required this.updatedAt,
  });

  final String id;
  final int revision;
  final DateTime updatedAt;

  factory TripTombstone.fromJson(Map<String, dynamic> json) => TripTombstone(
    id: json['id'] as String,
    revision: (json['revision'] as num?)?.toInt() ?? 1,
    updatedAt:
        DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'revision': revision,
    'updatedAt': updatedAt.toIso8601String(),
  };
}

/// 行程记录服务。
///
/// 使用手机 GPS 实时定位记录轨迹点和速度，
/// 同时监听 [BleWarningService] 自动填充车次和里程。
/// 支持开始/暂停/恢复/结束行程，已结束的行程持久化到 SharedPreferences。
class TripService extends ChangeNotifier with WidgetsBindingObserver {
  TripService._() {
    _bleService.addListener(_onBleMessage);
    WidgetsBinding.instance.addObserver(this);
    _loadHistory();
    _loadTombstones();
    _loadInterruptedTrip();
  }

  static final TripService instance = TripService._();

  static const String _storageKey = 'trip_records';
  static const String _tombstoneKey = 'trip_tombstones';
  static const String _activeTripKey = 'trip_active';
  static const int _maxRecords = 200;

  /// 单次行程连续记录上限，超过后自动暂停并询问是否继续
  static const Duration sessionLimit = Duration(hours: 72);

  /// 本次连续记录起点（继续记录时重置，不影响行程总时长）
  DateTime? _sessionStartedAt;

  bool _sessionLimitReached = false;

  /// 是否因超过 72 小时上限而被自动暂停，等待用户决定
  bool get sessionLimitReached => _sessionLimitReached;

  /// 基准建立所需的连续一致帧数。
  static const int _baselineFrames = 3;

  /// GPS 信号丢失阈值（秒），超过则重新进入基准建立阶段。
  static const int _gpsGapThresholdSec = 5;

  /// 自动保存间隔（秒）。
  static const int _autoSaveIntervalSec = 10;

  final BleWarningService _bleService = BleWarningService.instance;
  final NativeLocationService _locationService = NativeLocationService.instance;
  final MotionSensorService _motionService = MotionSensorService.instance;

  // —— 当前行程状态 ——
  TripState _state = TripState.idle;
  TripType _tripType = TripType.train;
  String _tripName = '';
  String _identifier = '';
  TripSource _source = TripSource.local;
  String _fromStation = '';
  String _toStation = '';
  String _seatType = '';
  String _seatName = '';
  double _price = 0;
  double _railwayDistanceKm = 0;
  String _importKey = '';
  DateTime? _startedAt;
  final List<TripPoint> _currentPoints = [];

  /// 行程是否同时开启定位采集。行程与定位互相独立：
  /// 关闭定位时行程照常计时，只是不记录轨迹点。
  bool _locationTracking = false;
  Timer? _tickTimer;
  StreamSubscription<GpsLocationUpdate>? _gpsSubscription;

  // BLE 最新里程（用于在 GPS 记录点中附带里程信息）
  String _latestMileage = '';

  // 速度基准是否已建立（连续 N 帧速度一致后才建立）
  bool _baselineReady = false;

  // 上一次有效速度，用于加速度异常帧检测
  double _lastValidSpeed = 0;

  // 基准建立期间的候选速度列表（需连续一致才采纳）
  final List<double> _pendingSpeeds = [];

  // 上一个真实 GPS 帧的轨迹点（用于距离计算，stale 帧不更新此值）
  TripPoint? _lastRealPoint;

  // 上一个真实帧的时间戳（用于 GPS 信号丢失检测）
  DateTime? _lastRealFrameTime;

  // 当前帧是否被剔除（GPS跳点/加速度超限等），由 _calculateSpeed 设置
  bool _lastFrameRejected = false;

  // 自动保存定时器
  Timer? _autoSaveTimer;

  // 中断的未完成行程（App 被杀死后恢复用）
  TripRecord? _interruptedTrip;

  // —— 已完成行程 ——
  final List<TripRecord> _history = [];

  // 已删除、等待同步到云端的行程（按 id 去重）
  final Map<String, TripTombstone> _tombstones = {};

  // Getters
  TripState get state => _state;
  bool get isRecording => _state == TripState.recording;
  bool get isPaused => _state == TripState.paused;
  bool get isActive => _state != TripState.idle;
  TripType get tripType => _tripType;
  String get tripName => _tripName;
  String get identifier => _identifier;
  List<TripPoint> get currentPoints => List.unmodifiable(_currentPoints);
  List<TripRecord> get history => List.unmodifiable(_history);

  /// 等待同步到云端的删除记录。
  List<TripTombstone> get pendingTombstones {
    final list = _tombstones.values.toList()
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    return List.unmodifiable(list);
  }

  /// 当前行程是否开启定位采集。
  bool get isLocationTracking => _locationTracking;

  /// 是否存在未完成的中断行程。
  bool get hasInterruptedTrip => _interruptedTrip != null;

  /// 中断行程记录（可能为 null）。
  TripRecord? get interruptedTrip => _interruptedTrip;

  /// 当前行程的临时记录对象（用于 UI 读取统计信息）。
  TripRecord get currentRecord => TripRecord(
    id: _startedAt?.millisecondsSinceEpoch.toString() ?? '',
    tripType: _tripType,
    tripName: _tripName,
    identifier: _identifier,
    startedAt: _startedAt ?? DateTime.now(),
    endedAt: null,
    points: List.from(_currentPoints),
    source: _source,
    fromStation: _fromStation,
    toStation: _toStation,
    seatType: _seatType,
    seatName: _seatName,
    price: _price,
    railwayDistanceKm: _railwayDistanceKm,
    importKey: _importKey,
    locationTracked: _locationTracking,
  );

  // —— 行程控制 ——

  /// 开始新行程。
  ///
  /// [trackLocation] 为 false 时只记录行程本身（时间、车次等），不采集定位，
  /// 之后可用 [enableLocationTracking] 单独开启。
  void startTrip({
    TripType tripType = TripType.train,
    String tripName = '',
    String identifier = '',
    bool trackLocation = true,
    TripSource source = TripSource.local,
    String fromStation = '',
    String toStation = '',
    String seatType = '',
    String seatName = '',
    double price = 0,
    double railwayDistanceKm = 0,
    String importKey = '',
  }) {
    if (_state != TripState.idle) return;
    // Windows 端不提供行程记录，只支持查看与导入
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) return;
    _tripType = tripType;
    _tripName = tripName.trim();
    _identifier = identifier.trim();
    _source = source;
    _fromStation = fromStation.trim();
    _toStation = toStation.trim();
    _seatType = seatType.trim();
    _seatName = seatName.trim();
    _price = price;
    _railwayDistanceKm = railwayDistanceKm;
    _importKey = importKey;
    _startedAt = DateTime.now();
    _currentPoints.clear();
    _latestMileage = '';
    _lastValidSpeed = 0;
    _baselineReady = false;
    _pendingSpeeds.clear();
    _lastRealPoint = null;
    _lastRealFrameTime = null;
    _state = TripState.recording;
    _sessionStartedAt = null;
    _sessionLimitReached = false;
    _locationTracking = false;
    _startTick();
    if (trackLocation) _startLocationTracking();
    _startAutoSave();
    notifyListeners();
  }

  /// 行程进行中单独开启定位采集（需要用户已同意位置采集）。
  void enableLocationTracking() {
    // 暂停中的行程先恢复，避免开了定位却不采集
    if (_state == TripState.paused) resumeTrip();
    if (_state != TripState.recording || _locationTracking) return;
    _startLocationTracking();
    notifyListeners();
  }

  /// 关闭定位采集，行程本身继续计时。
  void disableLocationTracking() {
    if (!_locationTracking) return;
    _locationTracking = false;
    _sessionStartedAt = null;
    _sessionLimitReached = false;
    _stopGpsStream();
    _stopBackgroundRunning();
    notifyListeners();
  }

  /// 启动定位采集相关的所有资源。
  void _startLocationTracking() {
    _locationTracking = true;
    _baselineReady = false;
    _pendingSpeeds.clear();
    _lastRealPoint = null;
    _lastRealFrameTime = null;
    _sessionStartedAt = DateTime.now();
    _sessionLimitReached = false;
    _startGpsStream();
    _ensureBackgroundRunning();
  }

  /// 暂停行程。
  void pauseTrip() {
    if (_state != TripState.recording) return;
    _state = TripState.paused;
    _stopTick();
    _stopGpsStream();
    _stopAutoSave();
    _saveActiveTrip();
    notifyListeners();
  }

  /// 恢复行程。
  void resumeTrip() {
    if (_state != TripState.paused) return;
    _state = TripState.recording;
    if (_locationTracking) {
      _baselineReady = false;
      _pendingSpeeds.clear();
      _lastRealPoint = null;
      _lastRealFrameTime = null;
      _startGpsStream();
      _ensureBackgroundRunning();
    }
    _startTick();
    _startAutoSave();
    notifyListeners();
  }

  /// 结束行程并保存到历史记录。
  Future<void> stopTrip() async {
    if (_state == TripState.idle) return;
    _stopTick();
    _stopGpsStream();
    _stopAutoSave();
    _stopBackgroundRunning();

    final endedAt = DateTime.now();
    final record = TripRecord(
      id: (_startedAt ?? endedAt).millisecondsSinceEpoch.toString(),
      tripType: _tripType,
      tripName: _tripName,
      identifier: _identifier,
      startedAt: _startedAt ?? endedAt,
      endedAt: endedAt,
      points: List.from(_currentPoints),
      source: _source,
      fromStation: _fromStation,
      toStation: _toStation,
      seatType: _seatType,
      seatName: _seatName,
      price: _price,
      railwayDistanceKm: _railwayDistanceKm,
      importKey: _importKey,
      locationTracked: _locationTracking || _currentPoints.isNotEmpty,
    );
    _history.insert(0, record);
    if (_history.length > _maxRecords) {
      _history.removeRange(_maxRecords, _history.length);
    }
    await _saveHistory();

    await _clearActiveTrip();
    _state = TripState.idle;
    _tripType = TripType.train;
    _tripName = '';
    _identifier = '';
    _source = TripSource.local;
    _fromStation = '';
    _toStation = '';
    _seatType = '';
    _seatName = '';
    _price = 0;
    _railwayDistanceKm = 0;
    _importKey = '';
    _startedAt = null;
    _sessionStartedAt = null;
    _sessionLimitReached = false;
    _locationTracking = false;
    _latestMileage = '';
    _currentPoints.clear();
    notifyListeners();
  }

  /// 写入导入的行程（12306 或手动补录），不进入实时记录状态。
  ///
  /// 返回实际新增的条数；[TripRecord.importKey] 相同的已存在行程会被跳过。
  Future<int> addImportedTrips(List<TripRecord> trips) async {
    var added = 0;
    for (final trip in trips) {
      if (trip.importKey.isNotEmpty &&
          _history.any((r) => r.importKey == trip.importKey)) {
        continue;
      }
      // 导入发生在当前时刻，用新的修改时间保证云端按最新顺序收到
      _history.add(trip.withRevision(trip.revision, DateTime.now()));
      added++;
    }
    if (added == 0) return 0;

    _history.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    if (_history.length > _maxRecords) {
      _history.removeRange(_maxRecords, _history.length);
    }
    await _saveHistory();
    notifyListeners();
    return added;
  }

  /// 把服务器取到的线路矢量缓存进指定历史行程。
  Future<void> attachRouteVector(
    String tripId,
    List<List<double>> polyline,
  ) async {
    if (polyline.length < 2) return;
    final index = _history.indexWhere((r) => r.id == tripId);
    if (index < 0) return;
    _history[index] = _history[index].withRouteVector(polyline);
    await _saveHistory();
    notifyListeners();
  }

  /// 删除指定历史行程。
  Future<void> deleteRecord(String id) async {
    final index = _history.indexWhere((r) => r.id == id);
    final revision = index >= 0 ? _history[index].revision + 1 : 1;
    _history.removeWhere((r) => r.id == id);
    _tombstones[id] = TripTombstone(
      id: id,
      revision: revision,
      updatedAt: DateTime.now(),
    );
    await _saveHistory();
    await _saveTombstones();
    notifyListeners();
  }

  /// 清空所有历史行程。
  Future<void> clearHistory() async {
    final now = DateTime.now();
    for (final record in _history) {
      _tombstones[record.id] = TripTombstone(
        id: record.id,
        revision: record.revision + 1,
        updatedAt: now,
      );
    }
    _history.clear();
    await _saveHistory();
    await _saveTombstones();
    notifyListeners();
  }

  /// 把云端拉到的行程合并进本机历史（云端版本更新才覆盖）。
  ///
  /// 返回实际写入的条数。行程长期保留，只有用户删除行程或注销账号时才会消失。
  Future<int> mergeCloudTrips(List<TripRecord> trips) async {
    if (trips.isEmpty) return 0;
    var applied = 0;
    for (final trip in trips) {
      final index = _history.indexWhere((r) => r.id == trip.id);
      if (index < 0) {
        _history.add(trip);
        applied++;
      } else if (trip.revision > _history[index].revision) {
        _history[index] = trip;
        applied++;
      }
    }
    if (applied == 0) return 0;
    _history.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    if (_history.length > _maxRecords) {
      _history.removeRange(_maxRecords, _history.length);
    }
    await _saveHistory();
    notifyListeners();
    return applied;
  }

  /// 应用云端删除（不再生成新的墓碑）。
  Future<void> applyCloudDeletions(Iterable<String> ids) async {
    final targets = ids.toSet();
    if (targets.isEmpty) return;
    for (final id in targets) {
      _tombstones.remove(id);
    }
    final before = _history.length;
    _history.removeWhere((r) => targets.contains(r.id));
    if (_history.length == before) return;
    await _saveHistory();
    await _saveTombstones();
    notifyListeners();
  }

  /// 云端已确认收到的删除记录，从本机队列移除。
  Future<void> ackTombstones(Set<String> ids) async {
    var changed = false;
    for (final id in ids) {
      if (_tombstones.remove(id) != null) changed = true;
    }
    if (changed) await _saveTombstones();
  }

  // —— 内部逻辑 ——

  /// BLE 报文监听：仅用于火车行程自动填充车次和里程。
  void _onBleMessage() {
    final message = _bleService.latestMessage;
    if (message == null) return;

    // 仅火车行程自动填充车次
    if (_tripType == TripType.train) {
      final trainNo = _cleanField(message.trainNo);
      if (_identifier.isEmpty && trainNo.isNotEmpty) {
        _identifier = trainNo;
        notifyListeners();
      }
    }

    final mileage = _cleanField(message.mileage);
    if (mileage.isNotEmpty) {
      _latestMileage = mileage;
    }
  }

  /// 启动 GPS 位置流，每个更新记录一个轨迹点。
  ///
  /// 速度计算三阶段设计（修复 Bug1/2/3）：
  /// - **stale 帧**：上次已知位置（可能过期），记录位置但速度为 0，
  ///   重置基准建立状态，不作为后续速度计算参考。
  /// - **基准建立阶段**：收集连续一致的速度样本（通过加速度校验），
  ///   达到 [_baselineFrames] 帧后建立可信基准。
  ///   此阶段始终做 maxSpeed + 加速度双重检查，
  ///   GPS 跳点会被加速度校验拦截，不会污染基准（修复 Bug2）。
  /// - **正常阶段**：maxSpeed + 加速度双重检查，异常帧回退到上次有效速度。
  /// - **GPS 丢失恢复**：真实帧间隔超过 [_gpsGapThresholdSec] 秒时，
  ///   重新进入基准建立阶段（修复 Bug3）。
  /// - **第一帧处理**：不依赖 GPS 硬件速度，仅记录位置，速度为 0，
  ///   后续帧通过距离差分计算速度（修复 Bug1）。
  ///
  /// 加速度校验同时使用设备加速度传感器：
  /// 相邻两帧的速度变化不可能超过传感器实测加速度的积分
  /// （见 [MotionSensorService.speedChangeBoundKmh]），
  /// 超过即判为定位跳点并剔除；传感器不可用时退回行程类型的模型上限。
  void _startGpsStream() {
    _stopGpsStream();
    _motionService.start();
    _gpsSubscription = _locationService.locationStream().listen(
      (update) {
        if (_state != TripState.recording || !_locationTracking) return;

        double speed = 0;
        bool rejected = false;

        if (update.stale) {
          // stale 帧：重置基准建立状态，标记为剔除
          _baselineReady = false;
          _pendingSpeeds.clear();
          _lastRealPoint = null;
          _lastRealFrameTime = null;
          rejected = true;
        } else {
          speed = _calculateSpeed(update);
          rejected = _lastFrameRejected;
          _lastRealFrameTime = update.timestamp;
        }

        final point = TripPoint(
          timestamp: update.timestamp,
          speed: speed,
          latitude: update.latitude,
          longitude: update.longitude,
          mileage: _latestMileage,
          rejected: rejected,
        );
        _currentPoints.add(point);

        // 仅非剔除的真实帧才更新 _lastRealPoint，
        // 防止 GPS 跳点位置污染下一帧的距离计算
        if (!update.stale && !rejected) {
          _lastRealPoint = point;
        }

        notifyListeners();
      },
      onError: (error) {
        debugPrint('GPS 位置流错误：$error');
      },
    );
  }

  /// 计算当前真实帧的速度。
  ///
  /// 使用距离差分作为主速度源，GPS 硬件速度仅在正常阶段距离计算失败时
  /// 作为最后手段回退。
  /// 通过 [_lastFrameRejected] 向调用方传递当前帧是否被剔除。
  double _calculateSpeed(GpsLocationUpdate update) {
    _lastFrameRejected = false;
    final now = update.timestamp;

    // Bug3: GPS 信号丢失检测——真实帧间隔过长则重新建立基准
    if (_lastRealFrameTime != null) {
      final gapSec = now.difference(_lastRealFrameTime!).inSeconds;
      if (gapSec > _gpsGapThresholdSec) {
        _baselineReady = false;
        _pendingSpeeds.clear();
        _lastRealPoint = null;
      }
    }

    // Bug1: 第一个真实帧（或重置后的第一帧）
    // 不依赖 GPS 硬件速度，仅记录位置，速度为 0
    // 此帧位置有效，不标记为剔除
    if (_lastRealPoint == null || !_lastRealPoint!.hasValidLocation) {
      return 0;
    }

    final last = _lastRealPoint!;
    final distanceKm = _haversineKm(
      last.latitude,
      last.longitude,
      update.latitude,
      update.longitude,
    );
    final dtMs = now.difference(last.timestamp).inMilliseconds;
    final hours = dtMs / 3600000.0;
    final dtSeconds = dtMs / 1000.0;

    if (hours <= 0 || dtSeconds <= 0) {
      // 时间差为 0：无法计算速度，标记为剔除
      _lastFrameRejected = true;
      return _baselineReady ? _lastValidSpeed : 0;
    }

    final rawSpeed = distanceKm / hours;

    // 绝对上限检查（始终生效）
    if (rawSpeed > _tripType.maxSpeed) {
      // 超过上限：GPS 跳点，标记为剔除
      _lastFrameRejected = true;
      if (!_baselineReady) _pendingSpeeds.clear();
      return _baselineReady ? _lastValidSpeed : 0;
    }

    if (!_baselineReady) {
      // Bug2: 基准建立阶段——用加速度校验验证帧间一致性
      // 不再跳过加速度检查，GPS 跳点会被拦截
      if (_pendingSpeeds.isEmpty) {
        // 第一个候选速度，暂不做一致性校验
        _pendingSpeeds.add(rawSpeed);
        return rawSpeed;
      }

      final maxDelta = _allowedSpeedDelta(last.timestamp, now, dtSeconds);
      final actualDelta = (rawSpeed - _pendingSpeeds.last).abs();
      if (actualDelta > maxDelta) {
        // 不一致：GPS 跳点，丢弃已有候选
        // 不将跳点速度加入候选（位置不可信），标记为剔除
        _lastFrameRejected = true;
        _pendingSpeeds.clear();
        return rawSpeed;
      }

      // 一致：添加候选
      _pendingSpeeds.add(rawSpeed);
      if (_pendingSpeeds.length >= _baselineFrames) {
        // 达到所需帧数，建立可信基准
        _baselineReady = true;
        _lastValidSpeed = rawSpeed;
      }
      return rawSpeed;
    }

    // 正常阶段：加速度检查
    final maxDelta = _allowedSpeedDelta(last.timestamp, now, dtSeconds);
    final actualDelta = (rawSpeed - _lastValidSpeed).abs();
    if (actualDelta > maxDelta) {
      // 异常帧：使用上次有效速度，不更新基准，标记为剔除
      _lastFrameRejected = true;
      return _lastValidSpeed;
    }

    // 正常帧：更新基准
    _lastValidSpeed = rawSpeed;

    // Bug1 fallback: 距离计算结果为 0 时（静止），回退到 GPS 硬件速度
    if (rawSpeed == 0 &&
        update.speed > 0 &&
        update.speed <= _tripType.maxSpeed) {
      _lastValidSpeed = update.speed;
      return update.speed;
    }

    return rawSpeed;
  }

  /// 本帧允许的最大速度变化（km/h）。
  ///
  /// 取行程类型物理上限与加速度传感器实测上限中的较小值：
  /// 传感器实测加速度积分决定了这段时间内速度最多能变化多少，
  /// 超出即说明是定位跳点而非真实加减速。
  double _allowedSpeedDelta(DateTime from, DateTime to, double dtSeconds) {
    final modelDelta = _tripType.maxAcceleration * dtSeconds;
    final sensorDelta = _motionService.speedChangeBoundKmh(from, to);
    if (sensorDelta == null) return modelDelta;
    return min(modelDelta, sensorDelta);
  }

  void _stopGpsStream() {
    _gpsSubscription?.cancel();
    _gpsSubscription = null;
    _motionService.stop();
  }

  /// 请求电池优化白名单并启动前台服务，确保后台不被系统杀死。
  void _ensureBackgroundRunning() {
    // 请求电池优化白名单
    LockScreenOverlay.isIgnoringBatteryOptimizations().then((ok) {
      if (!ok) {
        LockScreenOverlay.requestIgnoreBatteryOptimizations();
      }
    });
    // 启动前台服务保活
    final displayName = _tripName.isNotEmpty
        ? _tripName
        : (_identifier.isNotEmpty ? identifier : '行程记录');
    _locationService.startTripForegroundService(tripName: displayName);
  }

  /// 停止行程前台服务。
  void _stopBackgroundRunning() {
    _locationService.stopTripForegroundService();
  }

  /// 每秒 tick：刷新时长显示。
  void _startTick() {
    _stopTick();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _checkSessionLimit();
      notifyListeners();
    });
  }

  /// 连续开启定位达到 72 小时就自动停止定位采集（《使用条款》3.2），
  /// 由界面询问用户是否继续。行程本身继续计时，不受影响。
  void _checkSessionLimit() {
    if (_state != TripState.recording ||
        !_locationTracking ||
        _sessionLimitReached) {
      return;
    }
    final started = _sessionStartedAt;
    if (started == null) return;
    if (DateTime.now().difference(started) < sessionLimit) return;
    _locationTracking = false;
    _sessionStartedAt = null;
    _stopGpsStream();
    _stopBackgroundRunning();
    _sessionLimitReached = true;
    notifyListeners();
  }

  /// 用户选择暂不继续采集：清除提醒，等下次手动开启定位再计时。
  void dismissSessionLimitNotice() {
    if (!_sessionLimitReached) return;
    _sessionLimitReached = false;
    notifyListeners();
  }

  /// 用户选择继续：以当前时刻重新计 72 小时，行程总时长不受影响
  void continueAfterSessionLimit() {
    if (!_sessionLimitReached) return;
    _sessionLimitReached = false;
    if (_state != TripState.recording) resumeTrip();
    _startLocationTracking();
    notifyListeners();
  }

  void _stopTick() {
    _tickTimer?.cancel();
    _tickTimer = null;
  }

  String _cleanField(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed == '#' || trimmed == '--') return '';
    return trimmed;
  }

  /// Haversine 公式计算两点间距离（公里）。
  static double _haversineKm(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const r = 6371.0;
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

  // —— 持久化 ——

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_storageKey);
      if (jsonStr == null) return;
      final list = json.decode(jsonStr) as List<dynamic>;
      final loaded = list
          .map((e) => TripRecord.fromJson(e as Map<String, dynamic>))
          .toList();
      // 行程长期保留，只有用户删除行程或注销账号时才会消失。
      _history.clear();
      _history.addAll(loaded);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = json.encode(_history.map((r) => r.toJson()).toList());
      await prefs.setString(_storageKey, jsonStr);
    } catch (_) {}
  }

  Future<void> _loadTombstones() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_tombstoneKey);
      if (jsonStr == null) return;
      final list = json.decode(jsonStr) as List<dynamic>;
      _tombstones.clear();
      for (final item in list) {
        final tombstone = TripTombstone.fromJson(item as Map<String, dynamic>);
        _tombstones[tombstone.id] = tombstone;
      }
    } catch (_) {}
  }

  Future<void> _saveTombstones() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _tombstoneKey,
        json.encode(_tombstones.values.map((t) => t.toJson()).toList()),
      );
    } catch (_) {}
  }

  // —— 进行中行程自动保存 / 崩溃恢复 ——

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // App 进入后台时立即保存，防止被系统杀死后丢失数据
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_state == TripState.recording || _state == TripState.paused) {
        _saveActiveTrip();
      }
    }
  }

  void _startAutoSave() {
    _stopAutoSave();
    _autoSaveTimer = Timer.periodic(
      const Duration(seconds: _autoSaveIntervalSec),
      (_) => _saveActiveTrip(),
    );
  }

  void _stopAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = null;
  }

  /// 将当前进行中的行程保存到 SharedPreferences（防崩溃丢失）。
  Future<void> _saveActiveTrip() async {
    if (_state == TripState.idle) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = {
        'tripType': _tripType.name,
        'tripName': _tripName,
        'identifier': _identifier,
        'source': _source.name,
        'fromStation': _fromStation,
        'toStation': _toStation,
        'seatType': _seatType,
        'seatName': _seatName,
        'price': _price,
        'railwayDistanceKm': _railwayDistanceKm,
        'importKey': _importKey,
        'locationTracking': _locationTracking,
        'startedAt': _startedAt?.toIso8601String(),
        'mileage': _latestMileage,
        'points': _currentPoints.map((p) => p.toJson()).toList(),
      };
      await prefs.setString(_activeTripKey, json.encode(data));
    } catch (_) {}
  }

  /// 清除进行中行程的持久化数据。
  Future<void> _clearActiveTrip() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_activeTripKey);
    } catch (_) {}
  }

  /// 从 SharedPreferences 加载中断的行程。
  Future<void> _loadInterruptedTrip() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_activeTripKey);
      if (jsonStr == null) return;

      final data = json.decode(jsonStr) as Map<String, dynamic>;
      final tripTypeName = data['tripType'] as String? ?? 'train';
      final TripType tripType = TripType.values.firstWhere(
        (t) => t.name == tripTypeName,
        orElse: () => TripType.train,
      );

      final startedAtStr = data['startedAt'] as String?;
      if (startedAtStr == null) {
        await prefs.remove(_activeTripKey);
        return;
      }

      final points = (data['points'] as List<dynamic>? ?? [])
          .map((e) => TripPoint.fromJson(e as Map<String, dynamic>))
          .toList();

      _interruptedTrip = TripRecord(
        id: DateTime.parse(startedAtStr).millisecondsSinceEpoch.toString(),
        tripType: tripType,
        tripName: data['tripName'] as String? ?? '',
        identifier: data['identifier'] as String? ?? '',
        startedAt: DateTime.parse(startedAtStr),
        endedAt: null,
        points: points,
        source: TripSource.fromName(data['source'] as String?),
        fromStation: data['fromStation'] as String? ?? '',
        toStation: data['toStation'] as String? ?? '',
        seatType: data['seatType'] as String? ?? '',
        seatName: data['seatName'] as String? ?? '',
        price: (data['price'] as num?)?.toDouble() ?? 0,
        railwayDistanceKm: (data['railwayDistanceKm'] as num?)?.toDouble() ?? 0,
        importKey: data['importKey'] as String? ?? '',
        locationTracked: data['locationTracking'] as bool? ?? points.isNotEmpty,
      );
      notifyListeners();
    } catch (_) {}
  }

  /// 恢复中断的行程，继续记录。
  Future<void> restoreInterruptedTrip() async {
    if (_interruptedTrip == null || _state != TripState.idle) return;

    final trip = _interruptedTrip!;
    _tripType = trip.tripType;
    _tripName = trip.tripName;
    _identifier = trip.identifier;
    _source = trip.source;
    _fromStation = trip.fromStation;
    _toStation = trip.toStation;
    _seatType = trip.seatType;
    _seatName = trip.seatName;
    _price = trip.price;
    _railwayDistanceKm = trip.railwayDistanceKm;
    _importKey = trip.importKey;
    _startedAt = trip.startedAt;
    _currentPoints.clear();
    _currentPoints.addAll(trip.points);
    _latestMileage = trip.latestValid?.mileage ?? '';
    _lastValidSpeed = 0;
    _baselineReady = false;
    _pendingSpeeds.clear();
    _lastRealPoint = null;
    _lastRealFrameTime = null;
    _locationTracking = false;
    _interruptedTrip = null;

    _state = TripState.recording;
    _startTick();
    // 中断前开着定位的，恢复后继续按定位记录
    if (trip.locationTracked) _startLocationTracking();
    _startAutoSave();
    notifyListeners();
  }

  /// 将中断的行程保存为历史记录（不继续记录）。
  Future<void> saveInterruptedTripAsHistory() async {
    if (_interruptedTrip == null) return;

    final trip = _interruptedTrip!;
    final record = TripRecord(
      id: trip.id,
      tripType: trip.tripType,
      tripName: trip.tripName,
      identifier: trip.identifier,
      startedAt: trip.startedAt,
      endedAt: DateTime.now(),
      points: trip.points,
      source: trip.source,
      fromStation: trip.fromStation,
      toStation: trip.toStation,
      seatType: trip.seatType,
      seatName: trip.seatName,
      price: trip.price,
      railwayDistanceKm: trip.railwayDistanceKm,
      importKey: trip.importKey,
      locationTracked: trip.locationTracked,
    );
    _history.insert(0, record);
    if (_history.length > _maxRecords) {
      _history.removeRange(_maxRecords, _history.length);
    }
    await _saveHistory();

    _interruptedTrip = null;
    await _clearActiveTrip();
    notifyListeners();
  }

  /// 丢弃中断的行程。
  Future<void> discardInterruptedTrip() async {
    _interruptedTrip = null;
    await _clearActiveTrip();
    notifyListeners();
  }

  @override
  void dispose() {
    _bleService.removeListener(_onBleMessage);
    WidgetsBinding.instance.removeObserver(this);
    _stopTick();
    _stopGpsStream();
    _stopAutoSave();
    super.dispose();
  }
}
