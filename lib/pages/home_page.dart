import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:train_fans_family/pages/train_search_page.dart';
import '../memorial/railway_memorial_page.dart';
import '../models/function_item.dart';
import '../services/app_settings_service.dart';
import '../services/ble_warning_service.dart';
import '../services/trip_service.dart';
import '../services/update_service.dart';
import '../theme/responsive_text.dart';
import '../widgets/a11y.dart';
import '../widgets/update_dialog.dart';
import '../widgets/warning_widget.dart';
import 'about_page.dart';
import 'camera_position_page.dart';
import 'connect_page.dart';
import 'history_page.dart';
import 'railway_map_page.dart';
import 'setting_page.dart';
import 'trip_page.dart';

class MyHomePage extends StatefulWidget {
  final String title;
  const MyHomePage({super.key, required this.title});

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  final BleWarningService _bleService = BleWarningService.instance;
  final AppSettingsService _settings = AppSettingsService.instance;
  final TripService _tripService = TripService.instance;
  final UpdateService _updateService = UpdateService.instance;
  late final List<AppFunctionItem> functionList;
  bool _interruptedTripChecked = false;
  bool _updateChecked = false;

  @override
  void initState() {
    super.initState();
    _bleService.addListener(_refreshWarning);
    _settings.addListener(_refreshWarning);
    _tripService.addListener(_onTripServiceChanged);
    _settings.load();
    _updateService.initialize();
    functionList = [
      AppFunctionItem(
        icon: Icons.bluetooth_connected,
        name: "蓝牙互助",
        themeColor: Colors.blue,
        targetPage: const ConnectWarningPage(),
      ),
      AppFunctionItem(
        icon: Icons.add_location_alt,
        name: "机位管理",
        themeColor: Colors.orange,
        targetPage: const CameraPositionPage(),
      ),
      AppFunctionItem(
        icon: Icons.map,
        name: "铁路地图浏览",
        themeColor: Colors.teal,
        targetPage: const RailwayMapPage(),
      ),
      AppFunctionItem(
        icon: Icons.history,
        name: "历史查阅",
        themeColor: Colors.green,
        targetPage: const HistoryPage(),
      ),
      AppFunctionItem(
        icon: Icons.route,
        name: "行程",
        themeColor: Colors.purple,
        targetPage: const TripPage(),
      ),
      AppFunctionItem(
        icon: Icons.train,
        name: "列车数据查询",
        themeColor: const Color.fromARGB(255, 109, 22, 6),
        targetPage: const TrainSearchPage(),
      ),
      // AppFunctionItem(
      //   icon: Icons.confirmation_number_outlined,
      //   name: "铁路纪念",
      //   themeColor: Colors.brown,
      //   targetPage: const RailwayMemorialPage(),
      // ),
      AppFunctionItem(
        icon: Icons.settings,
        name: "系统设置",
        themeColor: Colors.grey.shade700,
        targetPage: const SettingPage(),
      ),
      AppFunctionItem(
        icon: Icons.info_outline,
        name: "关于",
        themeColor: Colors.blueGrey,
        targetPage: const AboutPage(),
      ),
    ].where((item) {
      if (defaultTargetPlatform == TargetPlatform.windows) {
        return item.name != "蓝牙互助" &&
            item.name != "行程" &&
            item.name != "系统设置" &&
            item.name != "历史查阅";
      }
      return true;
    }).toList();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkInterruptedTrip();
      _checkAppUpdate();
    });
  }

  @override
  void dispose() {
    _bleService.removeListener(_refreshWarning);
    _settings.removeListener(_refreshWarning);
    _tripService.removeListener(_onTripServiceChanged);
    super.dispose();
  }

  void _refreshWarning() {
    if (mounted) setState(() {});
  }

  void _onTripServiceChanged() {
    if (!mounted) return;
    setState(() {});
    _checkInterruptedTrip();
  }

  void _checkInterruptedTrip() {
    if (_interruptedTripChecked) return;
    if (!_tripService.hasInterruptedTrip) return;
    _interruptedTripChecked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showInterruptedTripDialog();
    });
  }

  Future<void> _checkAppUpdate() async {
    if (_updateChecked) return;
    if (!Platform.isAndroid && !Platform.isWindows) return;
    _updateChecked = true;
    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    final updateInfo = await _updateService.checkUpdate();
    if (!mounted) return;
    if (updateInfo != null && updateInfo.updateAvailable) {
      if (updateInfo.force) {
        await UpdateDialog.show(context, updateInfo);
      } else {
        UpdateDialog.show(context, updateInfo);
      }
    }
  }

  void _showInterruptedTripDialog() {
    final trip = _tripService.interruptedTrip;
    if (trip == null) return;
    A11yModalDialog.show(
      context,
      title: '发现未完成的行程',
      content: Text(
        '上次行程「${trip.displayTitle}」未正常结束，'
        '已记录 ${trip.validPoints.length} 个有效轨迹点。\n\n'
        '是否继续记录、保存为历史或丢弃？',
        style: const TextStyle(height: 1.5),
      ),
      actions: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton(
              onPressed: () async {
                await _tripService.discardInterruptedTrip();
                if (!context.mounted) return;
                Navigator.pop(context);
              },
              child: const Text('丢弃'),
            ),
            TextButton(
              onPressed: () async {
                await _tripService.saveInterruptedTripAsHistory();
                if (!context.mounted) return;
                Navigator.pop(context);
              },
              child: const Text('保存为历史'),
            ),
            FilledButton(
              onPressed: () async {
                await _tripService.restoreInterruptedTrip();
                if (!context.mounted) return;
                Navigator.pop(context);
              },
              child: const Text('继续记录'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visibleFunctionList = functionList.where((item) {
      return _settings.homeWarningEnabled || item.name != '预警器连接';
    }).toList();

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_settings.homeWarningEnabled &&
                  defaultTargetPlatform != TargetPlatform.windows) ...[
                buildWarningPanel(context, _bleService.warningTextList),
                const SizedBox(height: 20),
              ],
              Expanded(
                child: ListView.separated(
                  itemCount: visibleFunctionList.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final item = visibleFunctionList[index];
                    return A11yInkWell(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (ctx) => item.targetPage),
                        );
                      },
                      semanticLabel: item.name,
                      borderRadius: BorderRadius.circular(12),
                      minHeight: 56,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: item.themeColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                item.icon,
                                color: item.themeColor,
                                size: 26,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: ResponsiveText(
                                item.name,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: scheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                  height: 1.5,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.arrow_forward_ios,
                              size: 16,
                              color: scheme.onSurfaceVariant,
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
      ),
    );
  }
}
