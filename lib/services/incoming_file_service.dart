import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 接收「用其他应用打开 / 分享到」传入的分享文件（目前仅 Android）。
///
/// 原生层（MainActivity）会把 content:// URI 复制到缓存目录，
/// 然后通过 [openFile] 或 [getLaunchFile] 把本地路径交给 Dart。
class IncomingFileService {
  IncomingFileService._();
  static final IncomingFileService instance = IncomingFileService._();

  static const MethodChannel _channel =
      MethodChannel('com.example.train_fans_family/open_file');

  /// 每当收到外部文件时更新为文件路径，消费后置回 null。
  final ValueNotifier<String?> incomingPath = ValueNotifier<String?>(null);

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized || !Platform.isAndroid) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openFile') {
        final path = call.arguments as String?;
        if (path != null && path.isNotEmpty) {
          incomingPath.value = path;
        }
      }
      return null;
    });

    try {
      final initial = await _channel.invokeMethod<String>('getLaunchFile');
      if (initial != null && initial.isNotEmpty) {
        incomingPath.value = initial;
      }
    } catch (_) {
      // 通道不可用时静默忽略
    }
  }
}
