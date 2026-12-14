import 'package:flutter/material.dart';
import '../models/ble_warning_message.dart';
import '../services/account/account_service.dart';
import '../services/app_settings_service.dart';
import '../services/lock_screen_overlay.dart';
import '../services/tts_service.dart';
import '../widgets/a11y.dart';
import '../widgets/status_snackbar.dart';
import 'account_page.dart';
import 'ticket_12306_settings_page.dart';

class SettingPage extends StatefulWidget {
  const SettingPage({super.key});

  @override
  State<SettingPage> createState() => _SettingPageState();
}

class _SettingPageState extends State<SettingPage> {
  final AppSettingsService _settings = AppSettingsService.instance;

  @override
  void initState() {
    super.initState();
    _settings.addListener(_refresh);
    _settings.load();
  }

  @override
  void dispose() {
    _settings.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("系统设置")),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          A11ySectionHeader(
            title: "浮窗与通知",
            leadingIcon: Icons.picture_in_picture_alt,
          ),
          A11ySwitchListTile(
            value: _settings.floatingOverlayEnabled,
            title: "浮窗开关",
            subtitle: "关闭后不显示桌面悬浮球、信息浮窗和锁屏预警页",
            secondaryIcon: Icons.picture_in_picture_alt,
            onChanged: (value) async {
              await _settings.setFloatingOverlayEnabled(value);
              if (!value) {
                await LockScreenOverlay.hideOverlay();
              }
            },
          ),
          A11ySwitchListTile(
            value: _settings.homeWarningEnabled,
            title: "主页显示开关",
            subtitle: "控制工具箱顶部好友互助信息卡片是否显示",
            secondaryIcon: Icons.home,
            onChanged: (value) async {
              await _settings.setHomeWarningEnabled(value);
            },
          ),
          A11ySwitchListTile(
            value: _settings.voiceBroadcastEnabled,
            title: "语音播报开关",
            subtitle: "来车时嘟嘟嘟 + 方向/列车/接近语音播报\n上行男声，下行女声",
            secondaryIcon: Icons.notifications_active,
            onChanged: (value) async {
              await _settings.setVoiceBroadcastEnabled(value);
            },
          ),
          const SizedBox(height: 8),
          A11ySectionHeader(title: "外观", leadingIcon: Icons.brightness_6),
          A11ySwitchListTile(
            value: _settings.followSystemTheme,
            title: "跟随系统深浅模式",
            subtitle: "关闭后固定使用亮色模式",
            secondaryIcon: Icons.brightness_6,
            onChanged: (value) async {
              await _settings.setFollowSystemTheme(value);
            },
          ),
          const SizedBox(height: 8),
          A11ySectionHeader(
            title: "账号与数据",
            leadingIcon: Icons.account_circle_outlined,
          ),
          AnimatedBuilder(
            animation: AccountService.instance,
            builder: (context, _) {
              final account = AccountService.instance;
              final user = account.user;
              final subtitle = user == null
                  ? "手机号验证码登录；登录后行程自动加密同步到云端"
                  : "${user.displayName} · ${user.maskedPhone}";
              return ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text("我的账号"),
                subtitle: Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AccountPage()),
                  );
                },
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.train_outlined),
            title: const Text("12306 账号"),
            subtitle: const Text("登录后可导入本人的 12306 行程，凭证仅保存在本机"),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const Ticket12306SettingsPage(),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          A11ySectionHeader(title: "语音试听", leadingIcon: Icons.volume_up),
          ListTile(
            leading: const Icon(Icons.volume_up),
            title: const Text("语音播报复试"),
            subtitle: const Text("点击试听来车语音播报效果"),
            trailing: TextButton.icon(
              onPressed: () {
                TtsService.instance.speakWarning(
                  BleWarningMessage(
                    signalStrength: '-62',
                    trainNo: 'Z155',
                    direction: '下',
                    line: '京哈线',
                    locomotive: 'SS9G-0501',
                    mileage: '10.2K',
                    speed: '160km/h',
                    receivedAt: DateTime.now(),
                  ),
                );
                StatusSnackbar.info(context, "正在播报试听语音…");
              },
              icon: const Icon(Icons.play_arrow),
              label: const Text("试听"),
            ),
          ),
        ],
      ),
    );
  }
}
