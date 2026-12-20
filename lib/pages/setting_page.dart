import 'package:flutter/material.dart';
import '../models/ble_warning_message.dart';
import '../services/account/account_service.dart';
import '../services/app_settings_service.dart';
import '../services/lock_screen_overlay.dart';
import '../services/tts_service.dart';
import '../theme/a11y_color.dart';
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
          ListTile(
            leading: const Icon(Icons.palette_outlined),
            title: const Text("应用主题色"),
            subtitle: Text(
              _settings.themeColor == null
                  ? "统一调整应用整体配色（按钮、选中态等）· 默认（蓝色）"
                  : "统一调整应用整体配色（按钮、选中态等）· 已自定义",
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: _settings.themeColor ?? _defaultButtonColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: _openButtonColorPicker,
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

  Future<void> _openButtonColorPicker() async {
    Color? selected = _settings.themeColor;
    final result = await A11yModalDialog.show<_ButtonColorResult>(
      context,
      title: "应用主题色",
      content: StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final current = selected ?? _defaultButtonColor;
          final hsv = HSVColor.fromColor(current);

          void update(HSVColor value) {
            setDialogState(() {
              selected = value.toColor();
            });
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 预览
              Container(
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: current,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  "主题预览",
                  style: TextStyle(
                    color: contrastOn(current),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text("预设颜色", style: Theme.of(dialogContext).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _buildColorOption(
                    dialogContext,
                    label: "默认",
                    color: _defaultButtonColor,
                    selected: selected == null,
                    onTap: () => setDialogState(() => selected = null),
                  ),
                  for (final preset in _buttonColorPresets)
                    _buildColorOption(
                      dialogContext,
                      label: preset.$1,
                      color: preset.$2,
                      selected: selected == preset.$2,
                      onTap: () => setDialogState(() => selected = preset.$2),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text("自定义颜色", style: Theme.of(dialogContext).textTheme.titleSmall),
              const SizedBox(height: 8),
              Container(
                height: 12,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  gradient: LinearGradient(
                    colors: [
                      for (var i = 0; i <= 6; i++)
                        HSVColor.fromAHSV(1, i * 60.0, 1, 1).toColor(),
                    ],
                  ),
                ),
              ),
              Slider(
                value: hsv.hue,
                max: 360,
                label: "色相 ${hsv.hue.round()}°",
                onChanged: (value) => update(hsv.withHue(value)),
              ),
              Text("饱和度 ${(hsv.saturation * 100).round()}%"),
              Slider(
                value: hsv.saturation,
                label: "饱和度 ${(hsv.saturation * 100).round()}%",
                activeColor: current,
                onChanged: (value) => update(hsv.withSaturation(value)),
              ),
              Text("明度 ${(hsv.value * 100).round()}%"),
              Slider(
                value: hsv.value,
                label: "明度 ${(hsv.value * 100).round()}%",
                activeColor: current,
                onChanged: (value) => update(hsv.withValue(value)),
              ),
            ],
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.pop(context, const _ButtonColorResult(null)),
          child: const Text("恢复默认"),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text("取消"),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, _ButtonColorResult(selected)),
          child: const Text("确定"),
        ),
      ],
    );
    if (result == null) return;
    await _settings.setThemeColor(result.color);
  }

  Widget _buildColorOption(
    BuildContext context, {
    required String label,
    required Color color,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? Theme.of(context).colorScheme.onSurface
                  : Theme.of(context).colorScheme.outlineVariant,
              width: selected ? 3 : 1,
            ),
          ),
          child: selected
              ? Icon(Icons.check, size: 20, color: contrastOn(color))
              : null,
        ),
      ),
    );
  }
}

/// 默认主题色（与主题种子色一致）
const Color _defaultButtonColor = Color(0xFF259DFF);

/// 预设主题色
const List<(String, Color)> _buttonColorPresets = [
  ("靛蓝", Color(0xFF3F51B5)),
  ("青色", Color(0xFF00897B)),
  ("绿色", Color(0xFF2E7D32)),
  ("橙色", Color(0xFFE65100)),
  ("红色", Color(0xFFC62828)),
  ("玫红", Color(0xFFD81B60)),
  ("紫色", Color(0xFF7B1FA2)),
  ("棕色", Color(0xFF6D4C41)),
  ("蓝灰", Color(0xFF455A64)),
];

/// 颜色选择结果：color 为 null 表示恢复默认
class _ButtonColorResult {
  final Color? color;

  const _ButtonColorResult(this.color);
}
