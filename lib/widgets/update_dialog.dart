import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/update_service.dart';
import '../theme/responsive_text.dart';
import '../widgets/a11y.dart';
import '../widgets/semantic_icon.dart';

/// 更新对话框（WCAG 2.1 AAA 无障碍版本）
class UpdateDialog extends StatefulWidget {
  final AppUpdateInfo updateInfo;

  const UpdateDialog({super.key, required this.updateInfo});

  /// 显示更新对话框
  static Future<void> show(BuildContext context, AppUpdateInfo updateInfo) {
    return showDialog(
      context: context,
      barrierDismissible: !updateInfo.force, // 强制更新不可关闭
      builder: (context) => UpdateDialog(updateInfo: updateInfo),
    );
  }

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  final UpdateService _updateService = UpdateService.instance;

  @override
  void initState() {
    super.initState();
    _updateService.addListener(_onUpdateChanged);
    _updateService.resetDownload();
  }

  @override
  void dispose() {
    _updateService.removeListener(_onUpdateChanged);
    super.dispose();
  }

  void _onUpdateChanged() {
    if (mounted) {
      // 使用 addPostFrameCallback 避免在 build 过程中触发 rebuild
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// 开始下载更新：Android 走 OTA 自动下载安装，其他平台打开下载页
  Future<void> _startDownload() async {
    if (Platform.isAndroid) {
      await _updateService.downloadAndInstallAndroid();
    } else if (Platform.isWindows) {
      await _updateService.downloadAndInstallWindows();
    } else {
      await _openDownloadPage();
    }
  }

  /// 打开浏览器下载页面
  Future<void> _openDownloadPage() async {
    final url = widget.updateInfo.downloadPage ?? widget.updateInfo.url;
    if (url != null && await canLaunchUrl(Uri.parse(url))) {
      await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    }
  }

  /// 下载进度文案：已知总长时显示 MB 与百分比，未知时显示已下载量
  String _progressText() {
    final received = _updateService.receivedBytes;
    final total = _updateService.totalBytes;
    final progress = _updateService.downloadProgress;
    final speed = _updateService.downloadSpeed;
    final speedText = speed > 0 ? ' · ${_toSpeed(speed)}' : '';
    if (total > 0) {
      return '已下载 ${_toMb(received)} / ${_toMb(total)} MB'
          '（${(progress * 100).toStringAsFixed(0)}%）$speedText';
    }
    if (received > 0) return '已下载 ${_toMb(received)} MB$speedText';
    return '正在连接下载服务器…';
  }

  String _toMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  String _toSpeed(double bytesPerSecond) {
    if (bytesPerSecond >= 1024 * 1024) {
      return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bytesPerSecond >= 1024) {
      return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${bytesPerSecond.toStringAsFixed(0)} B/s';
  }

  @override
  Widget build(BuildContext context) {
    final isForce = widget.updateInfo.force;
    final status = _updateService.downloadStatus;
    final progress = _updateService.downloadProgress;
    final error = _updateService.downloadError;
    final isAndroid = Platform.isAndroid;
    final downloading = status == DownloadStatus.downloading;
    final installing = status == DownloadStatus.installing;
    final cs = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !isForce,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (isForce) {
          // 强制更新时，按返回键退出应用
          SystemNavigator.pop();
        }
      },
      child: A11yModalDialog(
        title: isForce ? '发现重要更新' : '发现新版本',
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 版本信息
              Row(
                children: [
                  ResponsiveText(
                    'v${widget.updateInfo.versionName ?? ''}',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (widget.updateInfo.formattedSize.isNotEmpty)
                    ResponsiveText(
                      '(${widget.updateInfo.formattedSize})',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // 更新日志
              ResponsiveText(
                '更新内容：',
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.maxFinite,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ResponsiveText(
                  widget.updateInfo.changelog ?? '暂无更新说明',
                  style: const TextStyle(fontSize: 14, height: 1.5),
                ),
              ),

              const SizedBox(height: 12),

              // 下载提示
              ResponsiveText(
                isAndroid
                    ? (downloading || installing
                        ? '正在下载安装包，完成后会自动调起系统安装'
                        : '点击下方按钮下载安装包，完成后自动调起系统安装')
                    : '点击下方按钮跳转到浏览器下载更新',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),

              // 下载进度 / 结果
              if (isAndroid && downloading) ...[
                const SizedBox(height: 12),
                // 用补间动画把离散的进度回调铺平，避免进度条一格一格跳
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: progress),
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.linear,
                  builder: (context, animated, _) => LinearProgressIndicator(
                    value: animated > 0 ? animated : null,
                  ),
                ),
                const SizedBox(height: 6),
                ResponsiveText(
                  _progressText(),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ] else if (isAndroid && installing) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(value: 1),
                const SizedBox(height: 6),
                ResponsiveText(
                  '下载完成，正在调起系统安装…',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ] else if (isAndroid &&
                  status == DownloadStatus.failed &&
                  error != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  container: true,
                  label: '更新失败：$error',
                  child: ResponsiveText(
                    error,
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.error,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],

              // 强制更新提示
              if (isForce) ...[
                const SizedBox(height: 12),
                Semantics(
                  container: true,
                  label: '强制更新提醒',
                  child: Row(
                    children: [
                      SemanticIcon(
                        Icons.warning_amber_rounded,
                        semanticLabel: '强制更新警告',
                        color: cs.error,
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: ResponsiveText(
                          '此版本为强制更新，更新后才能继续使用',
                          style: TextStyle(
                            color: cs.error,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: _buildActions(isForce),
      ),
    );
  }

  List<Widget> _buildActions(bool isForce) {
    final status = _updateService.downloadStatus;
    final busy = status == DownloadStatus.downloading ||
        status == DownloadStatus.installing;

    return [
      if (!isForce)
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('稍后再说'),
        ),
      if (Platform.isAndroid) ...[
        TextButton(
          onPressed: busy ? null : _openDownloadPage,
          child: const Text('浏览器下载'),
        ),
        FilledButton.icon(
          onPressed: busy ? null : _startDownload,
          icon: const Icon(Icons.system_update, size: 18),
          label: Text(busy ? '正在更新…' : '立即下载并安装'),
        ),
      ] else
        FilledButton.icon(
          onPressed: _openDownloadPage,
          icon: const Icon(Icons.open_in_browser, size: 18),
          label: const Text('浏览器下载'),
        ),
    ];
  }
}
