import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/ble_warning_service.dart';
import '../theme/responsive_text.dart';
import '../widgets/a11y.dart';
import '../widgets/semantic_icon.dart';
import '../widgets/status_snackbar.dart';

const String _kConnectIntro = '''
可以通过蓝牙和附近车友分享当前位置的过车情况。
''';

class ConnectWarningPage extends StatefulWidget {
  const ConnectWarningPage({super.key});

  @override
  State<ConnectWarningPage> createState() => _ConnectWarningPageState();
}

class _ConnectWarningPageState extends State<ConnectWarningPage> {
  final List<BluetoothDevice> _deviceList = [];
  final BleWarningService _bleService = BleWarningService.instance;
  StreamSubscription<List<ScanResult>>? _scanResultsSubscription;
  StreamSubscription<bool>? _isScanningSubscription;
  bool _isScanning = false;
  String? _savedDeviceId;
  String? _savedDeviceName;

  @override
  void initState() {
    super.initState();
    _bleService.addListener(_refresh);
    _loadSavedDevice();
    _listenScanningState();
  }

  @override
  void dispose() {
    _bleService.removeListener(_refresh);
    _scanResultsSubscription?.cancel();
    _isScanningSubscription?.cancel();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSavedDevice() async {
    final sp = await SharedPreferences.getInstance();
    setState(() {
      _savedDeviceId = sp.getString("ble_device_id");
      _savedDeviceName = sp.getString("ble_device_name");
    });
    if (_savedDeviceId != null) {
      final device = BluetoothDevice(remoteId: DeviceIdentifier(_savedDeviceId!));
      unawaited(_autoConnectDevice(device));
    }
  }

  Future<void> _saveDevice(BluetoothDevice device) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString("ble_device_id", device.remoteId.str);
    await sp.setString(
      "ble_device_name",
      device.platformName.isNotEmpty ? device.platformName : "未知设备",
    );
    setState(() {
      _savedDeviceId = device.remoteId.str;
      _savedDeviceName = device.platformName;
    });
  }

  Future<void> _clearSavedDevice() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove("ble_device_id");
    await sp.remove("ble_device_name");
    setState(() {
      _savedDeviceId = null;
      _savedDeviceName = null;
    });
  }

  void _listenScanningState() {
    _isScanningSubscription?.cancel();
    _isScanningSubscription = FlutterBluePlus.isScanning.listen((bool scanning) {
      if (mounted) setState(() => _isScanning = scanning);
    });
  }

  Future<void> _scanToggle() async {
    if (_isScanning) {
      await FlutterBluePlus.stopScan();
    } else {
      final ready = await _bleService.ensureBluetoothReady();
      if (!ready) {
        if (!context.mounted) return;
        StatusSnackbar.error(context, _bleService.statusText);
        return;
      }

      if (_bleService.isTestMode) {
        if (!context.mounted) return;
        StatusSnackbar.info(context, "BLE 测试模式运行中，示例数据每 5 秒推送一次");
        return;
      }

      _deviceList.clear();
      await _scanResultsSubscription?.cancel();
      _scanResultsSubscription = FlutterBluePlus.scanResults.listen((List<ScanResult> results) {
        for (var result in results) {
          final exists =
              _deviceList.any((device) => device.remoteId == result.device.remoteId);
          if (!exists) {
            setState(() => _deviceList.add(result.device));
          }
        }
      });
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 5));
    }
  }

  Future<void> _connectDevice(BluetoothDevice device) async {
    try {
      final ready = await _bleService.ensureBluetoothReady();
      if (!ready) {
        if (!context.mounted) return;
        StatusSnackbar.error(context, _bleService.statusText);
        return;
      }

      await FlutterBluePlus.stopScan();
      await _bleService.connectAndSubscribe(device);
      await _saveDevice(device);
      if (!context.mounted) return;
      StatusSnackbar.success(context, "已连接设备：${_deviceName(device)}");
    } catch (e) {
      if (!context.mounted) return;
      StatusSnackbar.error(context, "连接失败：$e");
    }
  }

  Future<void> _autoConnectDevice(BluetoothDevice device) async {
    if (_bleService.isConnected) return;
    try {
      final ready = await _bleService.ensureBluetoothReady();
      if (!ready) return;
      await _bleService.connectAndSubscribe(device, autoRetry: true);
    } catch (_) {}
  }

  Future<void> _disconnectDevice() async {
    await _bleService.disconnect();
    if (!context.mounted) return;
    StatusSnackbar.info(context, "已断开蓝牙连接");
  }

  String _deviceName(BluetoothDevice device) {
    return device.platformName.isNotEmpty
        ? device.platformName
        : device.remoteId.str;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final connectedDevice = _bleService.connectedDevice;
    final isConnected = connectedDevice != null;
    final isReconnecting = _bleService.isReconnecting;
    final reconnectTarget = _bleService.targetDevice;

    return Scaffold(
      appBar: AppBar(title: const Text("蓝牙互助")),
      body: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_kConnectIntro.trim().isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 6),
                        ResponsiveText(
                          "简介",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: scheme.onSurface,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: SingleChildScrollView(
                        child: ResponsiveText(
                          _kConnectIntro.trim(),
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.5,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // 连接状态卡（颜色 + 文本双通道，避免纯颜色表达状态）
            Semantics(
              header: true,
              label:
                  "蓝牙连接状态：${isConnected ? '已连接' : (isReconnecting ? '正在自动重连' : '未连接')}",
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isConnected
                      ? const Color(0xFFE8F5E9)
                      : const Color(0xFFF5F5F5),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isConnected ? const Color(0xFF2E7D32) : const Color(0xFF757575),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          isConnected
                              ? Icons.check_circle
                              : (isReconnecting ? Icons.sync : Icons.cancel),
                          color: isConnected
                              ? const Color(0xFF2E7D32)
                              : (isReconnecting
                                  ? const Color(0xFFEF6C00)
                                  : const Color(0xFF757575)),
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        ResponsiveText(
                          isConnected
                              ? "当前已连接：${_deviceName(connectedDevice)}"
                              : (isReconnecting && reconnectTarget != null
                                  ? "正在自动重连：${_deviceName(reconnectTarget)}"
                                  : "当前无蓝牙设备连接"),
                          style: TextStyle(
                            fontSize: 15,
                            color: isConnected
                                ? const Color(0xFF1B5E20)
                                : (isReconnecting
                                    ? const Color(0xFFE65100)
                                    : const Color(0xFF424242)),
                            fontWeight: FontWeight.bold,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ResponsiveText(
                      _bleService.statusText,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: (isConnected || isReconnecting)
                              ? _disconnectDevice
                              : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: scheme.error,
                            foregroundColor: scheme.onError,
                          ),
                          icon: const Icon(Icons.link_off),
                          label: const Text("断开连接"),
                        ),
                        OutlinedButton.icon(
                          onPressed: _clearSavedDevice,
                          icon: const Icon(Icons.delete_forever),
                          label: const Text("清除记住设备"),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // 扫描按钮（最小 52px 保证点击区）
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: _scanToggle,
                icon: Icon(_isScanning ? Icons.stop : Icons.bluetooth_searching),
                label: Text(_isScanning ? "正在扫描蓝牙…" : "扫描附近BLE设备"),
              ),
            ),

            const SizedBox(height: 12),

            // 已记住设备提示
            if (_savedDeviceName != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ResponsiveText(
                  "已记住设备：$_savedDeviceName，打开页面自动尝试重连",
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ),

            // 设备列表
            Expanded(
              child: _deviceList.isEmpty
                  ? A11yEmptyState(
                      icon: Icons.bluetooth_disabled,
                      title: "暂无扫描到蓝牙设备",
                      description: "请点击上方扫描按钮搜索附近的 BLE 设备",
                    )
                  : ListView.builder(
                      itemCount: _deviceList.length,
                      itemBuilder: (ctx, index) {
                        BluetoothDevice dev = _deviceList[index];
                        bool isCurrConnect =
                            connectedDevice?.remoteId == dev.remoteId;
                        return A11yInkWell(
                          onTap: () => _connectDevice(dev),
                          semanticLabel:
                              "蓝牙设备 ${dev.platformName.isNotEmpty ? dev.platformName : dev.remoteId.str}，${isCurrConnect ? '已连接' : '点击连接'}",
                          minHeight: 56,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isCurrConnect
                                  ? const Color(0xFFE8F5E9)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      ResponsiveText(
                                        dev.platformName.isNotEmpty
                                            ? dev.platformName
                                            : "无名设备",
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: scheme.onSurface,
                                          height: 1.5,
                                        ),
                                      ),
                                      ResponsiveText(
                                        dev.remoteId.str,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: scheme.onSurfaceVariant,
                                          height: 1.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isCurrConnect)
                                  const SemanticIcon(
                                    Icons.check_circle,
                                    semanticLabel: "已连接到此设备",
                                    color: Color(0xFF2E7D32),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
