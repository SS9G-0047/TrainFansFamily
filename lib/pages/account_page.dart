import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/account_user.dart';
import '../services/account/account_service.dart';
import '../services/account/trip_sync_service.dart';
import '../widgets/a11y.dart';
import '../widgets/status_snackbar.dart';
import '../widgets/trip_share_agreement.dart';
import 'terms_page.dart';

/// 车迷驿账号页：手机号 + 短信验证码登录，查看本人账号信息。
class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final AccountService _account = AccountService.instance;
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _captchaController = TextEditingController();

  Timer? _countdownTimer;
  int _countdown = 0;
  bool _sendingCode = false;
  bool _submitting = false;
  bool _loadingCaptcha = false;
  CaptchaChallenge? _captcha;
  String? _error;

  @override
  void initState() {
    super.initState();
    // 正常情况下 main() 已开始初始化；这里兜底直接进入本页的情况。
    if (!_account.ready) unawaited(_account.initialize());
    unawaited(_refreshCaptcha());
    unawaited(_loadAgreement());
  }

  /// 《行程共享协议》：签署＝开通账号，登录前必须勾选
  static const String _agreementPrefsKey = 'trip_share_agreement_version';
  bool _agreed = false;

  Future<void> _loadAgreement() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      if (prefs.getString(_agreementPrefsKey) == kTripShareAgreementVersion) {
        setState(() => _agreed = true);
      }
    } catch (_) {
      // 读不到就当作没同意，让用户重新勾选
    }
  }

  Future<void> _acceptAgreement() async {
    if (_agreed) return;
    final ok = await showTripShareAgreement(context);
    if (!mounted || !ok) return;
    setState(() => _agreed = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_agreementPrefsKey, kTripShareAgreementVersion);
    } catch (_) {
      // 本地记录失败不影响本次登录
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _phoneController.dispose();
    _codeController.dispose();
    _captchaController.dispose();
    super.dispose();
  }

  void _startCountdown(int seconds) {
    _countdownTimer?.cancel();
    setState(() => _countdown = seconds);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdown <= 1) {
        timer.cancel();
        setState(() => _countdown = 0);
      } else {
        setState(() => _countdown--);
      }
    });
  }

  Future<void> _refreshCaptcha() async {
    if (_loadingCaptcha) return;
    setState(() => _loadingCaptcha = true);
    final captcha = await _account.fetchCaptcha();
    if (!mounted) return;
    setState(() {
      _loadingCaptcha = false;
      _captcha = captcha;
      _captchaController.clear();
    });
  }

  Future<void> _sendCode() async {
    if (_sendingCode || _countdown > 0) return;
    FocusScope.of(context).unfocus();
    setState(() => _error = null);
    if (!AccountService.isValidPhone(_phoneController.text)) {
      setState(() => _error = '请输入 11 位有效手机号');
      return;
    }
    final captcha = _captcha;
    if (captcha == null || _captchaController.text.trim().isEmpty) {
      setState(() => _error = '请输入图形验证码');
      if (captcha == null) unawaited(_refreshCaptcha());
      return;
    }
    setState(() => _sendingCode = true);
    final result = await _account.requestCode(
      _phoneController.text,
      captchaToken: captcha.token,
      captchaCode: _captchaController.text,
    );
    if (!mounted) return;
    setState(() => _sendingCode = false);
    // 图形验证码一次性使用，无论成功失败都换一张。
    unawaited(_refreshCaptcha());
    if (result.ok) {
      _startCountdown(60);
      StatusSnackbar.success(
        context,
        result.message.isEmpty ? '验证码已发送' : result.message,
      );
    } else {
      if (result.retryAfter != null && result.retryAfter! > 0) {
        _startCountdown(result.retryAfter!);
      }
      setState(() => _error = result.error);
    }
  }

  Future<void> _login() async {
    if (_submitting) return;
    if (!_agreed) {
      setState(() => _error = '请先阅读并勾选同意《车迷驿 行程共享协议（含账号同步）》');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _submitting = true;
      _error = null;
    });
    final result = await _account.login(
      phone: _phoneController.text,
      code: _codeController.text,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (result.ok) {
      _codeController.clear();
      _countdownTimer?.cancel();
      setState(() => _countdown = 0);
      StatusSnackbar.success(context, result.message);
      if (result.needsNickname) {
        await _askNickname();
      }
    } else {
      setState(() => _error = result.error);
    }
  }

  /// 新用户登录后单独设置昵称（官网已改为不随登录请求提交）。
  Future<void> _askNickname() async {
    final controller = TextEditingController();
    final value = await A11yModalDialog.show<String>(
      context,
      title: '设置昵称',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('新账号还没有昵称，设置一个便于在行程记录中展示。'),
          const SizedBox(height: 12),
          A11yTextField(
            label: '昵称',
            controller: controller,
            hintText: '2-20 个字符',
            onChanged: (_) {},
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(''),
          child: const Text('稍后再说'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text('保存'),
        ),
      ],
    );
    final nickname = (value ?? '').trim();
    if (!mounted || nickname.isEmpty) return;
    final result = await _account.setNickname(nickname);
    if (!mounted) return;
    if (result.ok) {
      StatusSnackbar.success(context, '昵称已设置');
    } else {
      StatusSnackbar.error(context, result.error);
    }
  }

  Future<void> _refresh() async {
    final ok = await _account.refresh();
    if (!mounted) return;
    if (!ok) {
      StatusSnackbar.error(context, _account.sessionError ?? '刷新失败，请稍后重试');
    } else {
      StatusSnackbar.success(context, '账号信息已更新');
    }
  }

  Future<void> _logout() async {
    final confirmed = await A11yModalDialog.show<bool>(
      context,
      title: '退出登录',
      content: const Text('退出后本机登录凭证会被清除，需要重新用手机号验证码登录。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('退出登录'),
        ),
      ],
    );
    if (confirmed != true) return;
    await _account.logout();
    if (!mounted) return;
    StatusSnackbar.info(context, '已退出登录');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('我的账号')),
      body: AnimatedBuilder(
        animation: _account,
        builder: (context, _) {
          if (!_account.ready) {
            return const Center(child: CircularProgressIndicator());
          }
          final user = _account.user;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: user == null
                ? _buildLogin(context)
                : _buildProfile(context, user),
          );
        },
      ),
    );
  }

  // —— 未登录：验证码登录 ——

  List<Widget> _buildLogin(BuildContext context) {
    final theme = Theme.of(context);
    final canSubmit =
        !_submitting &&
        !_account.busy &&
        _phoneController.text.trim().isNotEmpty &&
        _codeController.text.trim().isNotEmpty;
    return [
      Icon(
        Icons.account_circle_outlined,
        size: 64,
        color: theme.colorScheme.primary,
      ),
      const SizedBox(height: 8),
      Text(
        '登录车迷驿账号',
        textAlign: TextAlign.center,
        style: theme.textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      Text(
        '手机号 + 短信验证码登录，未注册的手机号首次登录会自动创建账号。',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 20),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '登录后会把本机行程加密同步到云端（含定位轨迹），用于多端查看与备份；'
                  '未登录时不会上传任何行程。',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      ),
      if (_account.sessionError != null) ...[
        const SizedBox(height: 12),
        _buildErrorBanner(theme, _account.sessionError!),
      ],
      const SizedBox(height: 16),
      A11yTextField(
        label: '手机号',
        controller: _phoneController,
        hintText: '请输入 11 位手机号',
        keyboardType: TextInputType.phone,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 12),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: A11yTextField(
              label: '图形验证码',
              controller: _captchaController,
              hintText: '输入右侧 4 位字符',
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 12),
          _buildCaptchaImage(theme),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: A11yTextField(
              label: '短信验证码',
              controller: _codeController,
              hintText: '6 位数字',
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            height: 56,
            child: OutlinedButton(
              onPressed: _sendingCode || _countdown > 0 ? null : _sendCode,
              child: Text(
                _sendingCode
                    ? '发送中…'
                    : (_countdown > 0 ? '${_countdown}s 后重发' : '获取验证码'),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: _agreed,
            semanticLabel: '我已阅读并同意车迷驿行程共享协议',
            onChanged: (value) async {
              if (value == true) {
                await _acceptAgreement();
              } else {
                setState(() => _agreed = false);
              }
            },
          ),
          Expanded(
            child: GestureDetector(
              onTap: _acceptAgreement,
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text.rich(
                  TextSpan(
                    style: theme.textTheme.bodySmall,
                    children: [
                      const TextSpan(text: '我已阅读并同意'),
                      TextSpan(
                        text: '《车迷驿 行程共享协议（含账号同步）》',
                        style: TextStyle(color: theme.colorScheme.primary),
                      ),
                      const TextSpan(text: '，签署即开通账号并允许行程上传同步。'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        _buildErrorBanner(theme, _error!),
      ],
      const SizedBox(height: 20),
      FilledButton(
        onPressed: canSubmit ? _login : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(_submitting ? '登录中…' : '登录 / 注册'),
        ),
      ),
      const SizedBox(height: 12),
      TextButton(
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const TermsPage(reviewOnly: true),
            ),
          );
        },
        child: const Text('登录即表示同意《使用条款》'),
      ),
    ];
  }

  // —— 已登录：账号信息 ——

  List<Widget> _buildProfile(BuildContext context, AccountUser user) {
    final theme = Theme.of(context);
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: theme.colorScheme.primaryContainer,
                child: Icon(
                  Icons.person,
                  size: 30,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(user.displayName, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      user.maskedPhone,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              _buildStatusChip(theme, user),
            ],
          ),
        ),
      ),
      if (!user.isActive || _account.sessionError != null) ...[
        const SizedBox(height: 12),
        _buildErrorBanner(
          theme,
          _account.sessionError ??
              (user.isActive ? '' : '账号状态异常：${user.statusLabel}'),
        ),
      ],
      const SizedBox(height: 12),
      Card(
        child: Column(
          children: [
            _infoRow(theme, '手机号', user.phone),
            const Divider(height: 1),
            _infoRow(
              theme,
              '昵称',
              user.nickname.isEmpty ? '未设置' : user.nickname,
            ),
            const Divider(height: 1),
            _infoRow(theme, '账号状态', user.statusLabel),
            const Divider(height: 1),
            _infoRow(
              theme,
              '注册时间',
              user.createdAt.isEmpty ? '—' : user.createdAt,
            ),
            const Divider(height: 1),
            _infoRow(
              theme,
              '最后登录',
              user.lastLoginAt.isEmpty ? '—' : user.lastLoginAt,
            ),
            const Divider(height: 1),
            _infoRow(theme, '登录次数', '${user.loginCount} 次'),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _buildSyncRow(theme),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        onPressed: _account.busy ? null : _refresh,
        icon: _account.busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh),
        label: const Text('刷新账号信息'),
      ),
      const SizedBox(height: 8),
      FilledButton.tonalIcon(
        onPressed: _account.busy ? null : _logout,
        icon: const Icon(Icons.logout),
        label: const Text('退出登录'),
      ),
      const SizedBox(height: 12),
      Text(
        '登录凭证以加密会话 Cookie 的形式只保存在本机，退出登录即清除；'
        '不会与行程、12306 凭证混用。',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ];
  }

  Widget _buildSyncRow(ThemeData theme) {
    return AnimatedBuilder(
      animation: TripSyncService.instance,
      builder: (context, _) {
        final sync = TripSyncService.instance;
        final total = sync.tripCount;
        final synced = sync.syncedTripCount;
        final count = total == 0 ? '' : '已上云 $synced/$total 条';
        final String text;
        var color = theme.colorScheme.onSurfaceVariant;
        var icon = Icons.cloud_done_outlined;
        if (sync.syncing) {
          icon = Icons.cloud_sync_outlined;
          text = total == 0 ? '正在同步行程…' : '正在同步行程…（$count）';
        } else if (sync.error != null) {
          icon = Icons.cloud_off_outlined;
          color = theme.colorScheme.error;
          text = '同步失败：${sync.error}';
        } else if (sync.lastSyncedAt != null) {
          text = total == 0
              ? '最近同步：${_formatSyncTime(sync.lastSyncedAt!)}'
              : '$count · 最近同步 ${_formatSyncTime(sync.lastSyncedAt!)}';
        } else {
          text = total == 0 ? '登录后自动加密同步本机行程' : count;
        }
        return Card(
          child: ListTile(
            leading: Icon(icon, color: color),
            title: const Text('行程云同步'),
            subtitle: Text(text, style: TextStyle(color: color)),
            trailing: TextButton(
              onPressed: sync.syncing ? null : sync.syncNow,
              child: const Text('立即同步'),
            ),
          ),
        );
      },
    );
  }

  String _formatSyncTime(DateTime time) {
    final local = time.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  Widget _buildStatusChip(ThemeData theme, AccountUser user) {
    final active = user.isActive;
    final color = active ? theme.colorScheme.primary : theme.colorScheme.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        user.statusLabel,
        style: theme.textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }

  /// 图形验证码图片，点击可刷新。
  Widget _buildCaptchaImage(ThemeData theme) {
    final captcha = _captcha;
    return Tooltip(
      message: '点击刷新图形验证码',
      child: InkWell(
        onTap: _loadingCaptcha ? null : _refreshCaptcha,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 104,
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          child: _loadingCaptcha || captcha == null
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Image.memory(captcha.imageBytes, fit: BoxFit.contain),
        ),
      ),
    );
  }

  Widget _buildErrorBanner(ThemeData theme, String message) {
    if (message.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline,
            size: 20,
            color: theme.colorScheme.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(value, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
