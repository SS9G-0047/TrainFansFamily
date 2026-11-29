import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../config/app_endpoints.dart';

/// 更新信息模型
class AppUpdateInfo {
  final String platform;
  final String channel;
  final bool updateAvailable;
  final int? buildNumber;
  final String? versionName;
  final bool force;
  final String? changelog;
  final String? changelogHtml;
  final String? updatedAt;
  final String? url;
  final String? sha256;
  final int? size;
  final String? downloadPage;

  AppUpdateInfo({
    required this.platform,
    required this.channel,
    required this.updateAvailable,
    this.buildNumber,
    this.versionName,
    this.force = false,
    this.changelog,
    this.changelogHtml,
    this.updatedAt,
    this.url,
    this.sha256,
    this.size,
    this.downloadPage,
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    return AppUpdateInfo(
      platform: json['platform'] as String? ?? '',
      channel: json['channel'] as String? ?? 'stable',
      updateAvailable: json['updateAvailable'] as bool? ?? false,
      buildNumber: json['buildNumber'] as int?,
      versionName: json['versionName'] as String?,
      force: json['force'] as bool? ?? false,
      changelog: json['changelog'] as String?,
      changelogHtml: json['changelogHtml'] as String?,
      updatedAt: json['updatedAt'] as String?,
      url: json['url'] as String?,
      sha256: json['sha256'] as String?,
      size: json['size'] as int?,
      downloadPage: json['downloadPage'] as String?,
    );
  }

  /// 复制并修改 updateAvailable
  AppUpdateInfo copyWith({bool? updateAvailable}) {
    return AppUpdateInfo(
      platform: platform,
      channel: channel,
      updateAvailable: updateAvailable ?? this.updateAvailable,
      buildNumber: buildNumber,
      versionName: versionName,
      force: force,
      changelog: changelog,
      changelogHtml: changelogHtml,
      updatedAt: updatedAt,
      url: url,
      sha256: sha256,
      size: size,
      downloadPage: downloadPage,
    );
  }

  /// 格式化文件大小
  String get formattedSize {
    if (size == null) return '';
    if (size! < 1024) return '${size!} B';
    if (size! < 1024 * 1024) return '${(size! / 1024).toStringAsFixed(1)} KB';
    if (size! < 1024 * 1024 * 1024) {
      return '${(size! / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(size! / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// 下载状态
enum DownloadStatus {
  idle,
  downloading,
  completed,
  failed,
  installing,
}

/// 本地版本信息
class LocalVersionInfo {
  final String versionName;
  final int buildNumber;

  const LocalVersionInfo({
    required this.versionName,
    required this.buildNumber,
  });

  factory LocalVersionInfo.fromJson(Map<String, dynamic> json) {
    return LocalVersionInfo(
      versionName: json['versionName'] as String? ?? '0.0.0',
      buildNumber: json['buildNumber'] as int? ?? 0,
    );
  }
}

/// 更新服务
///
/// 负责：
/// - 检查更新
/// - Windows 平台下载安装
/// - 下载状态管理（供 UI 监听）
///
/// 版本读取优先级（从高到低）：
/// 1. assets/version.json（打包时生成，最可靠）
/// 2. package_info_plus（原生读取）
/// 3. 硬编码兜底
class UpdateService extends ChangeNotifier {
  UpdateService._();

  static final UpdateService instance = UpdateService._();

  /// 更新检测接口地址（集中在 lib/config/app_endpoints.dart，git 已忽略）
  static const String updateUrl = AppEndpoints.updateCheckUrl;

  /// 更新渠道：stable / beta
  static const String channel = 'stable';

  /// 硬编码兜底版本（最后一道防线）
  static const String _fallbackVersionName = '1.0.0';
  static const int _fallbackBuildNumber = 5;

  final Dio _dio = Dio();

  PackageInfo? _packageInfo;
  LocalVersionInfo? _assetVersion;
  bool _assetVersionLoaded = false;
  AppUpdateInfo? _latestUpdate;
  DownloadStatus _downloadStatus = DownloadStatus.idle;
  double _downloadProgress = 0.0;
  String? _downloadError;

  /// 当前应用包信息
  PackageInfo? get packageInfo => _packageInfo;

  /// 最新版本信息
  AppUpdateInfo? get latestUpdate => _latestUpdate;

  /// 下载状态
  DownloadStatus get downloadStatus => _downloadStatus;

  /// 下载进度 0.0 ~ 1.0
  double get downloadProgress => _downloadProgress;

  /// 下载错误信息
  String? get downloadError => _downloadError;

  /// 初始化（获取当前应用版本信息）
  Future<void> initialize() async {
    // 并行加载两个版本来源
    await Future.wait([
      _loadAssetVersion(),
      _loadPackageInfo(),
    ]);
  }

  /// 从 assets/version.json 读取版本（最可靠）
  Future<void> _loadAssetVersion() async {
    if (_assetVersionLoaded) return;
    _assetVersionLoaded = true;

    try {
      final jsonStr = await rootBundle.loadString('lib/assets/version.json');
      final json = jsonDecode(jsonStr) as Map<String, dynamic>;
      _assetVersion = LocalVersionInfo.fromJson(json);
      debugPrint(
        '[Update] asset version.json 读取成功: '
        '${_assetVersion!.versionName}+${_assetVersion!.buildNumber}',
      );
    } catch (e) {
      debugPrint('[Update] 读取 version.json 失败: $e');
    }
  }

  /// 从 package_info_plus 读取版本
  Future<void> _loadPackageInfo() async {
    try {
      _packageInfo = await PackageInfo.fromPlatform();
      debugPrint(
        '[Update] package_info_plus 读取结果: '
        'version=${_packageInfo?.version}, build=${_packageInfo?.buildNumber}',
      );
    } catch (e) {
      debugPrint('[Update] package_info_plus 读取失败: $e');
    }
  }

  /// 获取当前平台字符串
  String get _platform {
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    if (Platform.isIOS) return 'ios';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'unknown';
  }

  /// 获取本地版本信息
  ///
  /// 优先级：asset JSON > package_info_plus > 硬编码兜底
  LocalVersionInfo get _currentVersion {
    // 1. 优先用 asset 里的 version.json（打包时生成，最可靠）
    if (_assetVersion != null && _assetVersion!.buildNumber > 0) {
      return _assetVersion!;
    }

    // 2. 其次用 package_info_plus
    final buildFromPackage =
        int.tryParse(_packageInfo?.buildNumber ?? '');
    if (buildFromPackage != null && buildFromPackage > 0) {
      return LocalVersionInfo(
        versionName: _packageInfo?.version ?? _fallbackVersionName,
        buildNumber: buildFromPackage,
      );
    }

    // 3. 最后用硬编码兜底
    debugPrint(
      '[Update] 使用硬编码兜底版本: $_fallbackVersionName+$_fallbackBuildNumber',
    );
    return const LocalVersionInfo(
      versionName: _fallbackVersionName,
      buildNumber: _fallbackBuildNumber,
    );
  }

  /// 检查更新
  ///
  /// 返回 [AppUpdateInfo]，如果有更新则 [updateAvailable] 为 true。
  /// 客户端自己比较 build number，不依赖服务端的 updateAvailable 字段。
  Future<AppUpdateInfo?> checkUpdate() async {
    if (!_assetVersionLoaded || _packageInfo == null) {
      await initialize();
    }

    try {
      final local = _currentVersion;
      debugPrint(
        '[Update] 本地版本: ${local.versionName}+${local.buildNumber} '
        '(platform=$_platform, channel=$channel)',
      );

      final response = await _dio.get(
        updateUrl,
        queryParameters: {
          'platform': _platform,
          'channel': channel,
          'build': local.buildNumber,
        },
        options: Options(
          headers: {'Cache-Control': 'no-store'},
          receiveTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 8),
        ),
      );

      debugPrint('[Update] 服务端返回: ${response.data}');

      if (response.data is Map<String, dynamic>) {
        var info = AppUpdateInfo.fromJson(response.data);

        // 客户端自己比对版本
        final serverBuild = info.buildNumber ?? 0;
        final hasUpdate = serverBuild > local.buildNumber;

        debugPrint(
          '[Update] 版本比对: 本地 build=${local.buildNumber}, '
          '服务端 build=$serverBuild, 是否有更新=$hasUpdate',
        );

        // 用客户端比对结果覆盖服务端的 updateAvailable
        info = info.copyWith(updateAvailable: hasUpdate);

        _latestUpdate = info;
        notifyListeners();
        return _latestUpdate;
      }
    } catch (e) {
      debugPrint('检查更新失败: $e');
    }
    return null;
  }

  // ==================== 状态管理 ====================

  /// 更新下载进度
  void updateProgress(double progress) {
    _downloadProgress = progress.clamp(0.0, 1.0);
    notifyListeners();
  }

  /// 更新下载状态
  void updateStatus(DownloadStatus status, {String? error}) {
    _downloadStatus = status;
    if (error != null) _downloadError = error;
    if (status == DownloadStatus.idle) {
      _downloadProgress = 0.0;
      _downloadError = null;
    }
    notifyListeners();
  }

  /// 重置下载状态
  void resetDownload() {
    updateStatus(DownloadStatus.idle);
  }

  // ==================== Android 更新 ====================

  /// APK 分片并发下载线程数
  static const int _downloadThreads = 4;

  /// 分片下载阈值：小于 2MB 不值得开多线程
  static const int _multiThreadThreshold = 2 * 1024 * 1024;

  static const MethodChannel _apkChannel =
      MethodChannel('com.example.train_fans_family/install_apk');

  int _receivedBytes = 0;
  int _totalBytes = 0;
  double _downloadSpeed = 0;
  DateTime _lastSpeedAt = DateTime.now();
  int _lastSpeedBytes = 0;
  DateTime _lastNotifyAt = DateTime.now();

  /// 已接收字节数
  int get receivedBytes => _receivedBytes;

  /// 安装包总字节数，未知时为 0
  int get totalBytes => _totalBytes;

  /// 实时下载速度（字节/秒）
  double get downloadSpeed => _downloadSpeed;

  void _resetByteProgress() {
    _receivedBytes = 0;
    _totalBytes = 0;
    _downloadSpeed = 0;
    _lastSpeedBytes = 0;
    _lastSpeedAt = DateTime.now();
    _lastNotifyAt = DateTime.now();
    _downloadProgress = 0;
  }

  /// 上报字节级进度：按时间节流通知（约 100ms 一次），并平滑计算下载速度
  void _reportBytes(int received, int? total) {
    _receivedBytes = received;
    if (total != null && total > 0) _totalBytes = total;

    final now = DateTime.now();

    // 速度采样窗口 300ms，避免单块抖动
    final elapsedMs = now.difference(_lastSpeedAt).inMilliseconds;
    if (elapsedMs >= 300) {
      final instant = (received - _lastSpeedBytes) * 1000 / elapsedMs;
      if (instant >= 0) {
        _downloadSpeed =
            _downloadSpeed <= 0 ? instant : _downloadSpeed * 0.5 + instant * 0.5;
      }
      _lastSpeedBytes = received;
      _lastSpeedAt = now;
    }

    if (_totalBytes > 0) {
      _downloadProgress = (received / _totalBytes).clamp(0.0, 1.0);
    }

    final completed = _totalBytes > 0 && received >= _totalBytes;
    if (completed || now.difference(_lastNotifyAt).inMilliseconds >= 100) {
      _lastNotifyAt = now;
      notifyListeners();
    }
  }

  /// 续传起点：把已有的字节数作为初始进度
  void _seedByteProgress(int received, int total) {
    _receivedBytes = received;
    _totalBytes = total;
    _downloadProgress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
    _downloadSpeed = 0;
    _lastSpeedBytes = received;
    _lastSpeedAt = DateTime.now();
    _lastNotifyAt = DateTime.now();
    notifyListeners();
  }

  /// Android 平台多线程下载 APK 并唤起系统安装界面
  Future<void> downloadAndInstallAndroid() async {
    if (!Platform.isAndroid) return;
    final update = _latestUpdate;
    final url = update?.url;
    if (update == null || url == null || url.isEmpty) {
      updateStatus(DownloadStatus.failed, error: '未获取到安装包下载地址，请稍后重试');
      return;
    }
    if (_downloadStatus == DownloadStatus.downloading ||
        _downloadStatus == DownloadStatus.installing) {
      return;
    }

    // Android 8+ 需要「安装未知应用」权限
    final permission = await Permission.requestInstallPackages.request();
    if (!permission.isGranted) {
      updateStatus(
        DownloadStatus.failed,
        error: '未授予「安装未知应用」权限，请在系统设置中允许本应用安装应用后重试',
      );
      return;
    }

    _resetByteProgress();
    updateStatus(DownloadStatus.downloading);

    try {
      final apkPath = await _downloadApkMultiThreaded(
        url,
        expectedSize: update.size,
      );
      updateStatus(DownloadStatus.installing);
      final ok = await _installApk(apkPath);
      // 原生侧已经复制了一份到 FileProvider 目录，临时包可以清掉
      unawaited(_cleanupDownloadedApk(apkPath));
      if (ok) {
        updateStatus(DownloadStatus.completed);
      } else if (_downloadStatus != DownloadStatus.failed) {
        updateStatus(DownloadStatus.failed, error: '未能唤起系统安装程序');
      }
    } catch (e) {
      debugPrint('[Update] 下载失败: $e');
      updateStatus(DownloadStatus.failed, error: '下载失败：$e');
    }
  }

  Future<void> _cleanupDownloadedApk(String apkPath) async {
    try {
      final dir = File(apkPath).parent;
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// 下载工作目录名（保留未完成的分片，用于断点续传）
  static const String _workDirName = 'tff_update';

  /// 多线程分片下载 APK，返回落地文件路径。
  ///
  /// 优先用 update.json 里的 size 直接分片（[_downloadThreads] 路并发），
  /// 只有拿不到 size 时才做一次短超时 HEAD 探测。
  /// 未完成的分片与 meta.json 会保留，下次下载时按已有字节继续拉取。
  Future<String> _downloadApkMultiThreaded(
    String url, {
    int? expectedSize,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final workDir = Directory('${tempDir.path}/$_workDirName');
    if (!await workDir.exists()) {
      await workDir.create(recursive: true);
    }
    final target = File('${workDir.path}/update.apk');
    final metaFile = File('${workDir.path}/meta.json');

    // 上次已经下载完整、只是安装没成功：直接复用，不再重下
    if (await target.exists()) {
      final existSize = await target.length();
      if (existSize > 0 && existSize == expectedSize) {
        debugPrint('[Update] 复用已下载完成的安装包: $existSize 字节');
        _seedByteProgress(existSize, existSize);
        return target.path;
      }
    }

    // 只有 URL 与总大小都对得上才允许续传
    final meta = await _readMeta(metaFile);
    final canResume = meta != null &&
        meta['url'] == url &&
        meta['total'] is int &&
        (meta['total'] as int) > 0 &&
        (expectedSize == null ||
            expectedSize <= 0 ||
            meta['total'] == expectedSize);

    int? total = canResume ? meta['total'] as int : expectedSize;
    // 已知大小时先按「支持分片」尝试，服务端不支持会在分片阶段报错并自动降级
    var supportsRange = canResume || total != null;

    if (total == null || total <= 0) {
      total = null;
      final probe = await _probeRange(url);
      total = probe.$1;
      supportsRange = probe.$2;
    }

    if (canResume) {
      debugPrint('[Update] 发现未完成下载，尝试断点续传');
    } else {
      // 残留数据不属于本次下载，先清干净
      await _deletePartFiles(workDir);
      try {
        if (await metaFile.exists()) await metaFile.delete();
      } catch (_) {}
      // 整包文件只在明确超过目标大小（脏数据）时丢弃，其余交给单线程续传
      try {
        if (await target.exists()) {
          final len = await target.length();
          if (total != null && len > total) await target.delete();
        }
      } catch (_) {}
    }

    final canSplit = supportsRange &&
        total != null &&
        total >= _multiThreadThreshold &&
        _downloadThreads > 1;

    if (canSplit) {
      try {
        await _downloadParts(url, total, workDir, target, metaFile);
        return target.path;
      } on _RangeUnsupported {
        debugPrint('[Update] 服务端不支持断点续传，改用单线程整包下载');
        await _deletePartFiles(workDir);
        try {
          if (await metaFile.exists()) await metaFile.delete();
        } catch (_) {}
        _resetByteProgress();
      }
      // 其他异常保留分片，下次点击更新可继续续传
    }

    await _downloadSingle(url, target, total);
    return target.path;
  }

  /// 短超时探测 Content-Length 与 Range 支持，避免探测卡住下载
  Future<(int?, bool)> _probeRange(String url) async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 6),
      validateStatus: (status) => status != null && status < 400,
    ));
    try {
      final head = await dio.head<void>(url);
      final length = int.tryParse(
        head.headers.value(Headers.contentLengthHeader) ?? '',
      );
      final ranges = (head.headers.value('accept-ranges') ?? '')
          .toLowerCase()
          .contains('bytes');
      final hasLength = length != null && length > 0;
      return (hasLength ? length : null, ranges);
    } catch (e) {
      debugPrint('[Update] HEAD 探测失败: $e');
      return (null, false);
    } finally {
      dio.close();
    }
  }

  /// 单连接流式下载（兜底路径），已下载的部分会带 Range 续传
  Future<void> _downloadSingle(
    String url,
    File target,
    int? knownTotal,
  ) async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
      validateStatus: (status) => status != null && status < 400,
    ));
    try {
      var existing = 0;
      if (await target.exists()) {
        existing = await target.length();
        if (knownTotal != null && knownTotal > 0 && existing >= knownTotal) {
          _seedByteProgress(existing, knownTotal);
          return;
        }
      }
      if (existing > 0) {
        debugPrint('[Update] 单线程续传，从 $existing 字节继续');
      }

      final response = await dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          headers: existing > 0 ? {'Range': 'bytes=$existing-'} : null,
        ),
      );
      final body = response.data;
      if (body == null) throw StateError('下载响应为空');

      var startAt = 0;
      if (existing > 0) {
        final contentRange = response.headers.value('content-range');
        if (response.statusCode == 206 &&
            contentRange != null &&
            contentRange.toLowerCase().startsWith('bytes $existing-')) {
          startAt = existing;
        } else {
          // 服务端不支持续传，只能整包重下
          try {
            await target.delete();
          } catch (_) {}
        }
      }

      var total = knownTotal;
      final headerLength = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      if (headerLength != null && headerLength > 0) {
        total = headerLength + startAt;
      }

      final raf = await target.open(
        mode: startAt > 0 ? FileMode.append : FileMode.write,
      );
      var received = startAt;
      try {
        await for (final chunk in body.stream) {
          await raf.writeFrom(chunk);
          received += chunk.length;
          _reportBytes(received, total);
        }
        await raf.flush();
      } finally {
        await raf.close();
      }

      if (total != null && total > 0 && received != total) {
        throw StateError('下载不完整：$received/$total');
      }
      _reportBytes(received, total);
    } finally {
      dio.close();
    }
  }

  /// 第 index 个分片应有的字节数
  int _partLength(int index, int partSize, int total) {
    final start = index * partSize;
    if (start >= total) return 0;
    final end = start + partSize > total ? total : start + partSize;
    return end - start;
  }

  Future<void> _deletePartFiles(Directory workDir) async {
    for (var i = 0; i < _downloadThreads; i++) {
      try {
        await File('${workDir.path}/part_$i').delete();
      } catch (_) {}
    }
  }

  /// 读取续传元信息
  Future<Map<String, dynamic>?> _readMeta(File metaFile) async {
    try {
      if (!await metaFile.exists()) return null;
      final data = jsonDecode(await metaFile.readAsString());
      return data is Map<String, dynamic> ? data : null;
    } catch (_) {
      return null;
    }
  }

  /// 写入续传元信息（URL / 总大小 / 分片大小）
  Future<void> _saveMeta(
    File metaFile,
    String url,
    int total,
    int partSize,
  ) async {
    try {
      await metaFile.writeAsString(jsonEncode({
        'url': url,
        'total': total,
        'partSize': partSize,
        'threads': _downloadThreads,
      }));
    } catch (e) {
      debugPrint('[Update] 写入续传信息失败: $e');
    }
  }

  /// 分片并发下载并合并，已写入的分片会从断点继续
  Future<void> _downloadParts(
    String url,
    int total,
    Directory workDir,
    File target,
    File metaFile,
  ) async {
    final partSize = (total / _downloadThreads).ceil();
    final received = List<int>.filled(_downloadThreads, 0);
    final partFiles = List<File?>.filled(_downloadThreads, null);

    // 统计上次残留的分片，作为续传起点
    var existingTotal = 0;
    for (var i = 0; i < _downloadThreads; i++) {
      final expected = _partLength(i, partSize, total);
      if (expected <= 0) continue;
      final file = File('${workDir.path}/part_$i');
      var length = await file.exists() ? await file.length() : 0;
      if (length > expected) {
        // 分片比应该的还长，说明是脏数据
        try {
          await file.delete();
        } catch (_) {}
        length = 0;
      }
      received[i] = length;
      existingTotal += length;
      if (length == expected) partFiles[i] = file;
    }

    await _saveMeta(metaFile, url, total, partSize);
    if (existingTotal > 0) {
      debugPrint('[Update] 续传已有数据: $existingTotal/$total 字节');
    }
    _seedByteProgress(existingTotal, total);

    Future<void> fetchPart(int index) async {
      final expected = _partLength(index, partSize, total);
      if (expected <= 0) return;
      final have = received[index];
      if (have >= expected) return;

      final file = File('${workDir.path}/part_$index');
      final start = index * partSize + have;
      final end = index * partSize + expected - 1;

      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 60),
        validateStatus: (status) => status == 200 || status == 206,
      ));
      try {
        final response = await dio.get<ResponseBody>(
          url,
          options: Options(
            responseType: ResponseType.stream,
            headers: {'Range': 'bytes=$start-$end'},
          ),
        );
        if (response.statusCode != 206) {
          throw const _RangeUnsupported();
        }
        final contentRange = response.headers.value('content-range');
        if (contentRange != null &&
            !contentRange.toLowerCase().startsWith('bytes $start-')) {
          throw const _RangeUnsupported();
        }
        final body = response.data;
        if (body == null) throw StateError('分片 $index 响应为空');

        final raf = await file.open(
          mode: have > 0 ? FileMode.append : FileMode.write,
        );
        var written = have;
        try {
          await for (final chunk in body.stream) {
            await raf.writeFrom(chunk);
            written += chunk.length;
            received[index] = written;
            _reportBytes(received.fold<int>(0, (a, b) => a + b), total);
          }
          await raf.flush();
        } finally {
          await raf.close();
        }

        if (written != expected) {
          throw StateError('分片 $index 未下载完整：$written/$expected');
        }
        partFiles[index] = file;
      } finally {
        dio.close();
      }
    }

    try {
      await Future.wait(List.generate(_downloadThreads, fetchPart));
    } on _RangeUnsupported {
      // 服务端不支持 Range：清掉分片，交给单线程整包下载
      await _deletePartFiles(workDir);
      try {
        await metaFile.delete();
      } catch (_) {}
      rethrow;
    }

    // 按序合并
    final sink = target.openWrite();
    try {
      for (final part in partFiles) {
        await sink.addStream(part!.openRead());
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    final mergedSize = await target.length();
    if (mergedSize != total) {
      throw StateError('合并后大小不一致：$mergedSize/$total');
    }
    await _deletePartFiles(workDir);
    try {
      await metaFile.delete();
    } catch (_) {}
    _reportBytes(total, total);
  }

  /// 调用原生通道调起系统安装界面
  Future<bool> _installApk(String path) async {
    try {
      final result = await _apkChannel.invokeMethod<bool>(
        'installApk',
        {'path': path},
      );
      return result ?? false;
    } on PlatformException catch (e) {
      final message = e.message;
      if (message != null && message.isNotEmpty) {
        updateStatus(DownloadStatus.failed, error: message);
      }
      return false;
    } catch (e) {
      debugPrint('[Update] 调起安装失败: $e');
      return false;
    }
  }

  // ==================== Windows 更新 ====================

  /// Windows 平台下载并安装更新
  ///
  /// 下载完成后自动运行安装程序并退出当前应用
  Future<void> downloadAndInstallWindows() async {
    final update = _latestUpdate;
    if (update == null || update.url == null) return;
    if (!Platform.isWindows) return;

    updateStatus(DownloadStatus.downloading);

    try {
      final directory = await getTemporaryDirectory();
      final fileName = update.url!.split('/').last;
      final savePath = '${directory.path}\\$fileName';

      debugPrint('开始下载更新包到: $savePath');

      await _dio.download(
        update.url!,
        savePath,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            updateProgress(received / total);
          }
        },
        options: Options(
          receiveTimeout: const Duration(minutes: 30),
          sendTimeout: const Duration(minutes: 2),
        ),
      );

      updateStatus(DownloadStatus.installing);
      debugPrint('下载完成，开始安装...');

      // 运行安装程序（以分离模式启动，不阻塞当前进程）
      try {
        await Process.start(
          savePath,
          ['/verysilent', '/norestart'], // 尝试静默安装参数
          mode: ProcessStartMode.detached,
        );
      } catch (e) {
        // 如果静默安装失败，用普通方式运行
        debugPrint('静默安装失败，尝试普通安装: $e');
        await Process.start(
          savePath,
          [],
          mode: ProcessStartMode.normal,
        );
      }

      updateStatus(DownloadStatus.completed);

      // 短暂延迟后退出当前应用，让安装程序接管
      await Future.delayed(const Duration(milliseconds: 500));
      exit(0);
    } catch (e) {
      debugPrint('下载更新失败: $e');
      updateStatus(DownloadStatus.failed, error: e.toString());
    }
  }
}

/// 服务端不支持 Range 分片下载
class _RangeUnsupported implements Exception {
  const _RangeUnsupported();
}
