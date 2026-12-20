import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:train_fans_family/pages/train_search_page.dart';
import '../models/function_item.dart';
import '../services/announcement_service.dart';
import '../services/app_settings_service.dart';
import '../services/ble_warning_service.dart';
import '../services/timetable/timetable_service.dart';
import '../services/timetable/timetable_update_prompt.dart';
import '../services/trip_service.dart';
import '../services/update_service.dart';
import '../theme/responsive_text.dart';
import '../utils/ohos.dart';
import '../widgets/a11y.dart';
import '../widgets/announcement_dialog.dart';
import '../widgets/update_dialog.dart';
import '../widgets/warning_widget.dart';
import 'about_page.dart';
import 'camera_position_page.dart';
import 'connect_page.dart';
import 'history_page.dart';
import 'railway_map_page.dart';
import 'setting_page.dart';
import 'trip_page.dart';

/// 底部胶囊菜单的五个入口（「查询」是首页，放在最前）
enum _ShellTab {
  search('查询', Icons.travel_explore),
  map('地图', Icons.map_outlined),
  trip('行程', Icons.route),
  camera('机位', Icons.add_location_alt_outlined),
  toolbox('工具箱', Icons.grid_view_rounded);

  const _ShellTab(this.label, this.icon);

  final String label;
  final IconData icon;
}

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
  final AnnouncementService _announcementService = AnnouncementService.instance;
  late final List<AppFunctionItem> functionList;
  bool _interruptedTripChecked = false;
  bool _updateChecked = false;

  /// 底部胶囊菜单的全部入口
  late final List<_ShellTab> _tabs = _ShellTab.values;

  /// 默认进入「查询」，它就是首页
  _ShellTab _tab = _ShellTab.search;

  /// 已经访问过的分栏才真正创建页面。
  /// 地图、蓝牙扫描这些页面在 initState 里就会发起网络 / 扫描，
  /// 不能在启动时全部建好放在 IndexedStack 里。
  final Set<_ShellTab> _visitedTabs = <_ShellTab>{_ShellTab.search};
  final Map<_ShellTab, Widget> _tabPages = <_ShellTab, Widget>{};

  @override
  void initState() {
    super.initState();
    _bleService.addListener(_refreshWarning);
    _settings.addListener(_refreshWarning);
    _tripService.addListener(_onTripServiceChanged);
    _announcementService.addListener(_refreshWarning);
    _settings.load();
    _updateService.initialize();
    _announcementService.load();
    // 查询 / 地图 / 行程 / 机位已提升为底部菜单入口，这里只留「其它功能」
    functionList =
        [
          AppFunctionItem(
            icon: Icons.history,
            name: "历史查阅",
            themeColor: Colors.green,
            targetPage: const HistoryPage(),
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
        ];

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkInterruptedTrip();
      _startHomeTasks();
    });
  }

  @override
  void dispose() {
    _bleService.removeListener(_refreshWarning);
    _settings.removeListener(_refreshWarning);
    _tripService.removeListener(_onTripServiceChanged);
    _announcementService.removeListener(_refreshWarning);
    super.dispose();
  }

  /// 首页启动流程：首次进入先静默注册离线时刻表设备，再处理公告弹窗，
  /// 然后提示下载 / 更新时刻表，最后做版本更新检查，避免多个弹窗叠在一起。
  Future<void> _startHomeTasks() async {
    final registration = TimetableService.instance.ensureRegistered();
    await _announcementService.load();
    if (!mounted) return;
    await _maybeShowAnnouncementPopup();
    if (!mounted) return;
    await registration;
    if (!mounted) return;
    // 预热本地离线包：索引只解密一次并常驻内存，首次离线查询也能在 0.2s 内返回；
    // 若包已损坏 / 与设备授权不匹配，这里会直接清掉，下面的更新提示会重新询问下载
    final timetable = TimetableService.instance;
    if (timetable.ready) {
      await timetable.prepare();
      if (!mounted) return;
    }
    await maybePromptTimetableUpdate(context);
    if (!mounted) return;
    await _checkAppUpdate();
  }

  /// 弹窗公告：同一条公告默认只展示一次
  Future<void> _maybeShowAnnouncementPopup() async {
    final popup = _announcementService.popup;
    if (popup == null || popup.id.isEmpty) {
      debugPrint('[Announcement] 没有生效中的弹窗公告');
      return;
    }
    if (await _announcementService.hasSeenPopup(popup.id)) {
      debugPrint('[Announcement] 弹窗公告已展示过: ${popup.id}');
      return;
    }
    if (!mounted) return;
    // 已有别的弹窗在前台时这次先不弹，留给下次进入首页
    if (ModalRoute.of(context)?.isCurrent != true) {
      debugPrint('[Announcement] 当前页面不是前台，跳过弹窗');
      return;
    }
    debugPrint('[Announcement] 展示弹窗公告: ${popup.id}');
    await AnnouncementDialog.show(context, popup);
    await _announcementService.markPopupSeen(popup.id);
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
        '${trip.points.isEmpty ? '该行程未开启定位，没有轨迹点' : '已记录 ${trip.validPoints.length} 个有效轨迹点'}。\n\n'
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

  void _selectTab(_ShellTab tab) {
    if (tab == _tab) return;
    setState(() {
      _tab = tab;
      _visitedTabs.add(tab);
    });
  }

  /// 页面只创建一次，之后靠 IndexedStack 保留状态（地图视野、查询结果等）。
  /// 工具箱例外：它的内容跟随设置项（如「显示预警信息」开关）变化，
  /// 缓存住就不会重建，开关看起来会失效。
  Widget _pageFor(_ShellTab tab) => tab == _ShellTab.toolbox
      ? _buildToolboxPage()
      : _tabPages[tab] ??= _buildTabPage(tab);

  Widget _buildTabPage(_ShellTab tab) {
    switch (tab) {
      case _ShellTab.search:
        return const TrainSearchPage(showAppBar: false);
      case _ShellTab.map:
        return const RailwayMapPage(showAppBar: false);
      case _ShellTab.trip:
        return const TripPage(showAppBar: false);
      case _ShellTab.camera:
        return const CameraPositionPage(showAppBar: false);
      case _ShellTab.toolbox:
        return _buildToolboxPage();
    }
  }

  @override
  Widget build(BuildContext context) {
    // 键盘弹出时由内层页面自己压缩；外层若跟着缩放，内容会被挤两次
    //
    // extendBody: 让分栏页面铺到屏幕底部，胶囊菜单浮在内容之上，而不是占掉
    // 一条独立的高度。此时 Scaffold 会把底部安全区 + 胶囊高度的值写进
    // body 的 MediaQuery.padding.bottom，各页面据此给滚动内容留出避让空间。
    return Scaffold(
      resizeToAvoidBottomInset: false,
      extendBody: true,
      body: IndexedStack(
        index: _tabs.indexOf(_tab),
        sizing: StackFit.expand,
        children: [
          for (final tab in _tabs)
            _visitedTabs.contains(tab)
                ? _pageFor(tab)
                : const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: _buildCapsuleNav(context),
    );
  }

  // ── 底部胶囊菜单 ──────────────────────────────────────────────────────────

  Widget _buildCapsuleNav(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tabCount = _tabs.length;
    final tabIndex = _tabs.indexOf(_tab);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      // ⚠️ 必须是 Align(heightFactor: 1)：Scaffold 给 bottomNavigationBar 的是
      //    松约束（最大高度=整屏），Center/Align 默认会把高度撑满整屏，
      //    结果菜单吃掉整个屏幕，body 被挤成 0 高，看起来「只剩胶囊」。
      child: Align(
        alignment: Alignment.center,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.10),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Stack(
                children: [
                  // 选中块：换栏时在分段之间滑动，而不是原地淡入淡出
                  Positioned.fill(
                    child: AnimatedAlign(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment(
                        tabCount <= 1 ? 0 : -1 + 2 * tabIndex / (tabCount - 1),
                        0,
                      ),
                      child: FractionallySizedBox(
                        widthFactor: 1 / tabCount,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(22),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (final tab in _tabs)
                        Expanded(
                          child: _CapsuleNavItem(
                            tab: tab,
                            selected: tab == _tab,
                            onTap: () => _selectTab(tab),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── 工具箱 ────────────────────────────────────────────────────────────────

  Widget _buildToolboxPage() {
    final showWarning =
        _settings.homeWarningEnabled &&
        defaultTargetPlatform != TargetPlatform.windows;
    final showBleEntry = defaultTargetPlatform != TargetPlatform.windows &&
        supportsBleWarning;
    return Scaffold(
      body: SafeArea(
        top: true,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 首页信息：附近车友的过车预警
              if (showWarning) ...[
                buildWarningPanel(context, _bleService.warningTextList),
                const SizedBox(height: 16),
              ],
              Expanded(
                child: ListView.separated(
                  itemCount: functionList.length + (showBleEntry ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    // 第一项固定是设备连接入口（蓝牙互助）；Windows 无蓝牙能力，不显示
                    if (showBleEntry && index == 0) {
                      return _toolboxCard(
                        icon: Icons.bluetooth_connected,
                        color: Colors.blue,
                        name: '蓝牙互助',
                        subtitle: '连接好友蓝牙，和附近车友共享过车提醒',
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const ConnectWarningPage(),
                          ),
                        ),
                      );
                    }
                    final item = functionList[index - (showBleEntry ? 1 : 0)];
                    return _toolboxCard(
                      icon: item.icon,
                      color: item.themeColor,
                      name: item.name,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => item.targetPage),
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

  /// 工具箱里的功能卡片
  Widget _toolboxCard({
    required IconData icon,
    required Color color,
    required String name,
    String? subtitle,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return A11yInkWell(
      onTap: onTap,
      semanticLabel: name,
      borderRadius: BorderRadius.circular(12),
      minHeight: 56,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ResponsiveText(
                    name,
                    style: TextStyle(
                      fontSize: 15,
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                      height: 1.5,
                    ),
                  ),
                  if (subtitle != null)
                    ResponsiveText(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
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
  }
}

/// 胶囊菜单里的单个入口（底色由外层滑动块负责，这里只做颜色/缩放过渡）
class _CapsuleNavItem extends StatelessWidget {
  final _ShellTab tab;
  final bool selected;
  final VoidCallback onTap;

  const _CapsuleNavItem({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
    return A11yInkWell(
      onTap: onTap,
      semanticLabel: selected ? '${tab.label}，已选中' : tab.label,
      borderRadius: BorderRadius.circular(22),
      minHeight: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
        child: ExcludeSemantics(
          // 颜色跟着滑动块一起渐变，避免「块滑过去了、字还是旧的」
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: fg),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            builder: (context, color, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedScale(
                  scale: selected ? 1.08 : 1.0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  child: Icon(tab.icon, size: 22, color: color),
                ),
                const SizedBox(height: 2),
                ResponsiveText(
                  tab.label,
                  maxLines: 1,
                  maxFontSize: 13,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: color,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
