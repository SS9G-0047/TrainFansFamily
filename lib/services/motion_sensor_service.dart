import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 一条加速度传感器采样（已扣除重力）。
class MotionSample {
  const MotionSample({required this.timestamp, required this.magnitude});

  final DateTime timestamp;

  /// 线性加速度模值，m/s²。
  final double magnitude;
}

/// 加速度传感器服务。
///
/// 仅 Android 端可用。行程定位期间订阅线性加速度，按「速度变化不可能超过
/// ∫|a|dt」这一物理约束，为相邻两次定位之间允许的速度变化给出上限，
/// 供 [TripService] 剔除定位跳点造成的异常速度点。
/// 传感器不可用或数据不足时返回 null，由调用方退回纯模型上限。
class MotionSensorService {
  MotionSensorService._();

  static final MotionSensorService instance = MotionSensorService._();

  static const EventChannel _channel = EventChannel(
    'com.example.train_fans_family/motion_stream',
  );

  /// 采样保留时长，只需覆盖最近几次定位之间的间隔。
  static const Duration _retain = Duration(seconds: 30);

  /// 采样覆盖时间占定位间隔的最低比例，低于该值视为数据不足。
  static const double _minCoverage = 0.6;

  /// 传感器本底噪声折算的速度容差（m/s）。
  static const double _noiseFloorMps = 0.8;

  /// 定位误差折算的速度噪声系数（m），除以间隔秒数得到 m/s。
  static const double _positionNoiseMeters = 2.0;

  /// 单条采样的加速度上限（m/s²），过滤碰撞、跌落等冲击尖峰。
  static const double _maxSampleMagnitude = 20.0;

  /// 安全余量，避免刚好等于上限的正常帧被误判。
  static const double _tolerance = 1.1;

  /// 两次采样间隔超过该值视为传感器断档，不计入积分。
  static const int _maxGapMs = 1000;

  final List<MotionSample> _samples = [];
  StreamSubscription<dynamic>? _subscription;
  bool _running = false;

  /// 当前平台是否可能提供加速度传感器。
  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 是否已收到仍在持续更新的采样。
  bool get hasData {
    if (_samples.isEmpty) return false;
    return DateTime.now().difference(_samples.last.timestamp) <=
        const Duration(seconds: 2);
  }

  /// 开始订阅加速度传感器。
  void start() {
    if (!isSupported || _running) return;
    _running = true;
    _samples.clear();
    _subscription = _channel.receiveBroadcastStream().listen(
      (event) {
        final map = event as Map<dynamic, dynamic>;
        final magnitude = (map['magnitude'] as num?)?.toDouble();
        if (magnitude == null || magnitude.isNaN || magnitude.isInfinite) return;
        _samples.add(
          MotionSample(
            timestamp: DateTime.fromMillisecondsSinceEpoch(
              (map['timestamp'] as num?)?.toInt() ??
                  DateTime.now().millisecondsSinceEpoch,
            ),
            magnitude: magnitude.clamp(0.0, _maxSampleMagnitude),
          ),
        );
        _trim();
      },
      onError: (Object error) => debugPrint('加速度传感器流错误：$error'),
    );
  }

  /// 停止订阅并清空采样。
  void stop() {
    _subscription?.cancel();
    _subscription = null;
    _running = false;
    _samples.clear();
  }

  /// 估算 [from, to] 区间内由实测加速度决定的速度变化上限（km/h）。
  ///
  /// 返回 null 表示传感器未就绪或采样覆盖不足，调用方应退回模型上限。
  double? speedChangeBoundKmh(DateTime from, DateTime to) {
    final totalMs = to.difference(from).inMilliseconds;
    if (totalMs <= 0 || !hasData) return null;

    var integrated = 0.0; // m/s
    var coveredMs = 0;
    var previous = -1;
    for (var i = 0; i < _samples.length; i++) {
      final sample = _samples[i];
      final offsetMs = sample.timestamp.difference(from).inMilliseconds;
      if (offsetMs <= 0) continue;
      if (offsetMs > totalMs) break;
      if (previous >= 0) {
        final gapMs = sample.timestamp
            .difference(_samples[previous].timestamp)
            .inMilliseconds;
        if (gapMs > 0 && gapMs <= _maxGapMs) {
          final avgMagnitude =
              (sample.magnitude + _samples[previous].magnitude) / 2;
          integrated += avgMagnitude * gapMs / 1000;
          coveredMs += gapMs;
        }
      }
      previous = i;
    }

    if (coveredMs < totalMs * _minCoverage) return null;

    final dtSeconds = totalMs / 1000;
    // 实测加速度积分 + 传感器本底噪声 + 定位误差折算的速度噪声
    final boundMps =
        (integrated + _noiseFloorMps + _positionNoiseMeters / dtSeconds) *
        _tolerance;
    return max(boundMps, 0.0) * 3.6;
  }

  void _trim() {
    final cutoff = DateTime.now().subtract(_retain);
    while (_samples.isNotEmpty && _samples.first.timestamp.isBefore(cutoff)) {
      _samples.removeAt(0);
    }
  }
}
