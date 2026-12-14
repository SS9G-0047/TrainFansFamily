import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/ticket_12306/ticket_12306_auth_settings.dart';
import '../services/ticket_12306/ticket_12306_service.dart';

/// 12306 账号与登录状态设置页。
///
/// 登录凭证只保存在本机，用于查询「我的订单 / 本人车票 / 电子发票」，
/// 不会上传到本软件的任何服务器。
class Ticket12306SettingsPage extends StatefulWidget {
  const Ticket12306SettingsPage({super.key});

  @override
  State<Ticket12306SettingsPage> createState() =>
      _Ticket12306SettingsPageState();
}

enum _LoginMethod { qr, account }

class _Ticket12306SettingsPageState extends State<Ticket12306SettingsPage> {
  final Ticket12306Service _service = Ticket12306Service();
  Ticket12306Service? _accountService;

  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _idSuffixController = TextEditingController();
  final _smsCodeController = TextEditingController();

  Ticket12306Credentials? _credentials;
  bool _loading = true;
  bool _checking = false;
  _LoginMethod _loginMethod = _LoginMethod.qr;

  // 扫码登录
  Uint8List? _loginQrImage;
  String? _loginStatus;
  bool _loginStatusIsError = false;
  bool _loginBusy = false;
  int _loginGeneration = 0;

  // 账号密码登录
  bool _savePassword = true;
  bool _obscurePassword = true;
  bool _accountBusy = false;
  bool _smsRequired = false;
  bool _smsCodeSent = false;
  String? _accountStatus;
  bool _accountStatusIsError = false;
  int _accountGeneration = 0;

  // 人证核验
  Uint8List? _verifyQrImage;
  String? _verifyStatus;
  bool _verifyStatusIsError = false;
  bool _verifyBusy = false;
  int _verifyGeneration = 0;

  bool get _isLoggedIn => _credentials?.isComplete ?? false;

  bool get _canRequestSms =>
      !_accountBusy &&
      RegExp(r'^\d{3}[0-9Xx]$').hasMatch(_idSuffixController.text.trim());

  bool get _canSubmitAccount {
    if (_accountBusy) return false;
    if (_usernameController.text.trim().isEmpty ||
        _passwordController.text.isEmpty) {
      return false;
    }
    if (_smsRequired) {
      return _smsCodeSent &&
          RegExp(r'^\d{6}$').hasMatch(_smsCodeController.text.trim());
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _loginGeneration++;
    _accountGeneration++;
    _verifyGeneration++;
    _accountService?.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _idSuffixController.dispose();
    _smsCodeController.dispose();
    _service.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final credentials = await Ticket12306AuthSettings.load();
    final account = await Ticket12306AuthSettings.loadAccount();
    if (!mounted) return;
    final usable = credentials?.isComplete ?? false;
    if (usable) _service.restoreCredentials(credentials!);
    _usernameController.text = (account?.username.trim().isNotEmpty ?? false)
        ? account!.username
        : (credentials?.username ?? '');
    _passwordController.text = account?.password ?? '';
    _savePassword = account?.savePassword ?? true;
    setState(() {
      _credentials = usable ? credentials : null;
      _loading = false;
      if (credentials != null && !usable) {
        _loginStatus = '登录凭证已过期，请重新登录';
        _loginStatusIsError = true;
        _accountStatus = '登录凭证已过期，请重新登录';
        _accountStatusIsError = true;
      }
    });
    if (usable) await _checkCredentialValidity();
  }

  /// 向 12306 确认登录与人证核验凭证是否仍然有效。
  Future<void> _checkCredentialValidity() async {
    final current = _credentials;
    if (current == null || _checking) return;
    setState(() => _checking = true);
    try {
      final state = await _service.checkCredentials();
      if (!mounted || _credentials != current) return;
      if (!state.loginValid) {
        await Ticket12306AuthSettings.clear();
        _service.clearSession();
        if (!mounted) return;
        setState(() {
          _credentials = null;
          _loginQrImage = null;
          _loginStatus = '登录凭证已过期，请重新登录';
          _loginStatusIsError = true;
          _accountStatus = '登录凭证已过期，请重新登录';
          _accountStatusIsError = true;
          _verifyQrImage = null;
          _verifyStatus = null;
          _verifyStatusIsError = false;
        });
        return;
      }
      final exported = _service.exportCredentials(
        invoiceVerified: state.invoiceVerified,
        loginAt: current.loginAt,
      );
      if (exported.cookies.isEmpty) return;
      final updated = Ticket12306Credentials(
        username: state.username.trim().isEmpty
            ? current.username
            : state.username,
        cookies: exported.cookies,
        loginAt: current.loginAt,
        invoiceVerified: state.invoiceVerified,
      );
      await Ticket12306AuthSettings.save(updated);
      if (!mounted) return;
      setState(() {
        _credentials = updated;
        if (current.invoiceVerified && !state.invoiceVerified) {
          _verifyStatus = '人证核验凭证已过期，请重新核验';
          _verifyStatusIsError = true;
        }
      });
    } catch (_) {
      // 网络不可用时保留上次凭证状态，避免误判为过期。
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  // —— 扫码登录 ——

  Future<void> _startQrLogin() async {
    final generation = ++_loginGeneration;
    final previous = _credentials;
    _accountGeneration++;
    _accountService?.dispose();
    _accountService = null;
    setState(() {
      _accountBusy = false;
      _smsRequired = false;
      _smsCodeSent = false;
      _accountStatus = null;
      _accountStatusIsError = false;
      _loginBusy = true;
      _loginQrImage = null;
      _loginStatus = '正在获取登录二维码...';
      _loginStatusIsError = false;
    });
    try {
      final qr = await _service.createQrCode();
      if (!mounted || generation != _loginGeneration) return;
      setState(() {
        _loginQrImage = _decodeImage(qr.imageBase64);
        _loginStatus = '请使用铁路 12306 App 扫码并确认登录';
      });
      await _pollQrLogin(qr.uuid, generation);
    } catch (error) {
      if (!mounted || generation != _loginGeneration) return;
      if (previous != null) _service.restoreCredentials(previous);
      setState(() {
        _loginStatusIsError = true;
        _loginStatus = '登录失败：$error';
      });
    } finally {
      if (mounted && generation == _loginGeneration) {
        setState(() => _loginBusy = false);
      }
    }
  }

  Future<void> _pollQrLogin(String uuid, int generation) async {
    while (mounted && generation == _loginGeneration) {
      final status = await _service.checkQrStatus(uuid);
      if (!mounted || generation != _loginGeneration) return;
      setState(() {
        _loginStatusIsError = false;
        _loginStatus = status.message.isEmpty ? '等待扫码确认' : status.message;
      });
      if (status.code == '2') {
        final ticket = status.uamtk;
        if (ticket == null || ticket.isEmpty) {
          throw const Ticket12306Exception('扫码成功，但未获得登录票据');
        }
        await _completeQrLogin(ticket, generation);
        return;
      }
      if (status.code == '3') {
        throw const Ticket12306Exception('二维码已过期，请重新获取');
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Future<void> _completeQrLogin(String uamtk, int generation) async {
    setState(() => _loginStatus = '正在完成登录校验...');
    final username = await _service.completeLogin(uamtk);
    if (!mounted || generation != _loginGeneration) return;
    final credentials = _service.exportCredentials(invoiceVerified: false);
    await Ticket12306AuthSettings.save(credentials);
    if (!mounted || generation != _loginGeneration) return;
    setState(() {
      _credentials = credentials;
      _loginQrImage = null;
      _loginStatus = '登录成功：${username.isEmpty ? '已登录账号' : username}';
      _loginStatusIsError = false;
      _accountStatus = '扫码登录成功';
      _accountStatusIsError = false;
      _smsRequired = false;
      _smsCodeSent = false;
      _smsCodeController.clear();
      _idSuffixController.clear();
      _verifyQrImage = null;
      _verifyStatus = null;
      _verifyStatusIsError = false;
    });
  }

  // —— 账号密码登录 ——

  Future<void> _startAccountLogin() async {
    if (_accountBusy || !_canSubmitAccount) return;
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final generation = ++_accountGeneration;
    _loginGeneration++;
    _accountService?.dispose();
    final loginService = _accountService = Ticket12306Service();
    setState(() {
      _accountBusy = true;
      _accountStatus = '正在检查登录环境...';
      _accountStatusIsError = false;
      _loginBusy = false;
      _loginQrImage = null;
      _loginStatus = null;
      _loginStatusIsError = false;
    });
    try {
      final checkCode = await loginService.checkLoginVerify(username);
      if (!mounted || generation != _accountGeneration) return;
      if (checkCode == '3') {
        setState(() {
          _smsRequired = true;
          _smsCodeSent = false;
          _smsCodeController.clear();
          _accountStatus = '请输入账号绑定的证件号后 4 位，然后获取短信验证码';
          _accountStatusIsError = false;
        });
        return;
      }
      if (checkCode != '0') {
        throw const Ticket12306Exception('该账号登录需要滑块或额外验证，请改用扫码登录');
      }
      setState(() => _accountStatus = '正在登录...');
      final credentials = await _performAccountLogin(
        loginService,
        username: username,
        password: password,
        smsCode: '',
      );
      if (generation == _accountGeneration) {
        loginService.dispose();
        _accountService = null;
      }
      if (!mounted || generation != _accountGeneration) return;
      _service.restoreCredentials(credentials);
      _applyAccountLogin(credentials, username);
    } catch (error) {
      if (generation == _accountGeneration) {
        loginService.dispose();
        _accountService = null;
      }
      if (!mounted || generation != _accountGeneration) return;
      setState(() {
        _accountStatusIsError = true;
        _accountStatus = '登录失败：$error';
      });
    } finally {
      if (mounted && generation == _accountGeneration) {
        setState(() => _accountBusy = false);
      }
    }
  }

  Future<void> _submitSmsLogin() async {
    if (_accountBusy) return;
    final loginService = _accountService;
    if (loginService == null) {
      setState(() {
        _accountStatus = '验证码会话已失效，请重新登录';
        _accountStatusIsError = true;
      });
      return;
    }
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final smsCode = _smsCodeController.text.trim();
    if (smsCode.length != 6) {
      setState(() {
        _accountStatus = '请输入 6 位短信验证码';
        _accountStatusIsError = true;
      });
      return;
    }
    final generation = ++_accountGeneration;
    setState(() {
      _accountBusy = true;
      _accountStatus = '正在登录...';
      _accountStatusIsError = false;
    });
    try {
      final credentials = await _performAccountLogin(
        loginService,
        username: username,
        password: password,
        smsCode: smsCode,
      );
      if (generation == _accountGeneration) {
        loginService.dispose();
        _accountService = null;
      }
      if (!mounted || generation != _accountGeneration) return;
      _service.restoreCredentials(credentials);
      _applyAccountLogin(credentials, username);
    } catch (error) {
      if (generation == _accountGeneration) {
        loginService.dispose();
        _accountService = null;
      }
      if (!mounted || generation != _accountGeneration) return;
      setState(() {
        _smsRequired = false;
        _smsCodeSent = false;
        _smsCodeController.clear();
        _idSuffixController.clear();
        _accountStatusIsError = true;
        _accountStatus = '登录失败：$error';
      });
    } finally {
      if (mounted && generation == _accountGeneration) {
        setState(() => _accountBusy = false);
      }
    }
  }

  Future<void> _sendSmsCode() async {
    final loginService = _accountService;
    if (loginService == null || !_canRequestSms) return;
    setState(() {
      _accountBusy = true;
      _accountStatus = '正在发送短信验证码...';
      _accountStatusIsError = false;
    });
    try {
      await loginService.requestSmsCode(
        username: _usernameController.text.trim(),
        idSuffix: _idSuffixController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _smsCodeSent = true;
        _accountStatus = '验证码已发送，请填写 6 位短信验证码';
        _accountStatusIsError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _accountStatusIsError = true;
        _accountStatus = '发送失败：$error';
      });
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
  }

  Future<Ticket12306Credentials> _performAccountLogin(
    Ticket12306Service service, {
    required String username,
    required String password,
    required String smsCode,
  }) async {
    final uamtk = await service.loginWithPassword(
      username,
      password,
      smsCode: smsCode,
    );
    await service.completeLogin(uamtk);
    final credentials = service.exportCredentials(invoiceVerified: false);
    await Ticket12306AuthSettings.save(credentials);
    await Ticket12306AuthSettings.saveAccount(
      username: username,
      password: password,
      savePassword: _savePassword,
    );
    return credentials;
  }

  void _applyAccountLogin(Ticket12306Credentials credentials, String username) {
    if (!_savePassword) _passwordController.clear();
    setState(() {
      _credentials = credentials;
      _smsRequired = false;
      _smsCodeSent = false;
      _smsCodeController.clear();
      _idSuffixController.clear();
      _accountStatus = '登录成功：${username.isEmpty ? '已登录账号' : username}';
      _accountStatusIsError = false;
      _loginStatus = null;
      _loginStatusIsError = false;
      _loginQrImage = null;
      _verifyQrImage = null;
      _verifyStatus = null;
      _verifyStatusIsError = false;
    });
  }

  // —— 人证核验 ——

  Future<void> _startVerify() async {
    final generation = ++_verifyGeneration;
    setState(() {
      _verifyBusy = true;
      _verifyQrImage = null;
      _verifyStatus = '正在获取核验二维码...';
      _verifyStatusIsError = false;
    });
    try {
      final qr = await _service.createInvoiceVerificationQr();
      if (!mounted || generation != _verifyGeneration) return;
      setState(() {
        _verifyQrImage = _decodeImage(qr.imageBase64);
        _verifyStatus = '请在铁路 12306 App 中完成人证核验';
      });
      await _pollVerify(qr.uuid, generation);
    } catch (error) {
      if (!mounted || generation != _verifyGeneration) return;
      setState(() {
        _verifyStatusIsError = true;
        _verifyStatus = '人证核验失败：$error';
      });
    } finally {
      if (mounted && generation == _verifyGeneration) {
        setState(() => _verifyBusy = false);
      }
    }
  }

  Future<void> _pollVerify(String uuid, int generation) async {
    while (mounted && generation == _verifyGeneration) {
      final status = await _service.checkInvoiceVerificationQr(uuid);
      if (!mounted || generation != _verifyGeneration) return;
      setState(() {
        _verifyStatusIsError = false;
        _verifyStatus = status.message;
      });
      if (status.code == '2') {
        final current = _credentials;
        if (current != null) {
          final updated = _service.exportCredentials(
            invoiceVerified: true,
            loginAt: current.loginAt,
          );
          await Ticket12306AuthSettings.save(updated);
          if (!mounted || generation != _verifyGeneration) return;
          setState(() => _credentials = updated);
        }
        setState(() {
          _verifyQrImage = null;
          _verifyStatus = '人证核验通过，可加载本人车票与电子发票';
        });
        return;
      }
      if (status.code == '3' || status.code == '4') {
        throw const Ticket12306Exception('核验二维码已失效，请重新获取');
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  // —— 退出登录 ——

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出 12306 账号'),
        content: const Text('将清除本机保存的登录凭证，已导入的行程不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    _loginGeneration++;
    _verifyGeneration++;
    await Ticket12306AuthSettings.clear();
    _service.clearSession();
    if (!mounted) return;
    setState(() {
      _credentials = null;
      _loginQrImage = null;
      _loginStatus = null;
      _loginStatusIsError = false;
      _verifyQrImage = null;
      _verifyStatus = null;
      _verifyStatusIsError = false;
    });
  }

  Uint8List? _decodeImage(String base64Text) {
    try {
      return base64Decode(base64Text);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('12306 账号')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _buildStatusCard(scheme),
                const SizedBox(height: 12),
                if (_isLoggedIn) _buildVerifyCard(scheme),
                if (_isLoggedIn) const SizedBox(height: 12),
                if (!_isLoggedIn) _buildLoginMethodCard(scheme),
                if (!_isLoggedIn) const SizedBox(height: 12),
                if (!_isLoggedIn && _loginMethod == _LoginMethod.qr)
                  _buildQrLoginCard(scheme),
                if (!_isLoggedIn && _loginMethod == _LoginMethod.account)
                  _buildAccountLoginCard(scheme),
                const SizedBox(height: 24),
                Text(
                  '说明：登录凭证仅保存在本机，用于查询你自己的 12306 订单与车票；'
                  '本软件不提供购票、改签、退票服务，也不会把账号信息上传到任何服务器。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildStatusCard(ColorScheme scheme) {
    final credentials = _credentials;
    final username = credentials?.username ?? '';
    final verified = credentials?.invoiceVerified ?? false;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: Icon(
              _isLoggedIn ? Icons.verified_user : Icons.account_circle_outlined,
              color: _isLoggedIn ? scheme.primary : scheme.onSurfaceVariant,
            ),
            title: Text(
              _isLoggedIn ? (username.isEmpty ? '已登录' : username) : '未登录',
            ),
            subtitle: Text(
              !_isLoggedIn
                  ? '登录后可导入近 1 个月的 12306 订单'
                  : verified
                  ? '已通过人证核验，可导入本人车票与电子发票'
                  : '尚未人证核验，只能导入近 1 个月订单',
            ),
            trailing: _checking
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : _isLoggedIn
                ? TextButton(onPressed: _logout, child: const Text('退出登录'))
                : null,
          ),
          if (_isLoggedIn && !verified)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: _verifyBusy ? null : _startVerify,
                  icon: const Icon(Icons.badge_outlined),
                  label: const Text('人证核验'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVerifyCard(ColorScheme scheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '人证核验',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (_verifyQrImage != null)
              Center(child: _buildQrImage(_verifyQrImage!))
            else if (_verifyBusy)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: CircularProgressIndicator(),
                ),
              ),
            if (_verifyStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _verifyStatus!,
                  style: TextStyle(
                    color: _verifyStatusIsError
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              '在铁路 12306 App 中扫码完成核验后，可查询电子发票与本人车票（最多回溯一年）。',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoginMethodCard(ColorScheme scheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('登录 12306', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              '登录仅用于读取你本人的订单与车票；凭证只保存在本机，不会上传到任何服务器。',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            SegmentedButton<_LoginMethod>(
              segments: const [
                ButtonSegment(
                  value: _LoginMethod.qr,
                  icon: Icon(Icons.qr_code_2),
                  label: Text('扫码登录'),
                ),
                ButtonSegment(
                  value: _LoginMethod.account,
                  icon: Icon(Icons.password),
                  label: Text('账号密码'),
                ),
              ],
              selected: {_loginMethod},
              onSelectionChanged: (value) {
                setState(() => _loginMethod = value.first);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQrLoginCard(ColorScheme scheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (_loginQrImage != null)
              _buildQrImage(_loginQrImage!)
            else if (_loginBusy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: CircularProgressIndicator(),
              )
            else
              Icon(Icons.qr_code_2, size: 96, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            if (_loginStatus != null)
              Text(
                _loginStatus!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _loginStatusIsError
                      ? scheme.error
                      : scheme.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _loginBusy ? null : _startQrLogin,
              icon: const Icon(Icons.qr_code_scanner),
              label: Text(_loginQrImage == null ? '获取登录二维码' : '重新获取二维码'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQrImage(Uint8List bytes) {
    return Image.memory(
      bytes,
      width: 200,
      height: 200,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => const SizedBox(
        width: 200,
        height: 200,
        child: Center(child: Text('二维码加载失败')),
      ),
    );
  }

  Widget _buildAccountLoginCard(ColorScheme scheme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _usernameController,
              enabled: !_accountBusy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '12306 账号',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passwordController,
              enabled: !_accountBusy,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                labelText: '密码',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                  icon: Icon(
                    _obscurePassword ? Icons.visibility : Icons.visibility_off,
                  ),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('记住密码'),
              subtitle: const Text('保存在系统安全存储中，仅本机可读'),
              value: _savePassword,
              onChanged: _accountBusy
                  ? null
                  : (value) => setState(() => _savePassword = value),
            ),
            if (_smsRequired) ...[
              const Divider(),
              TextField(
                controller: _idSuffixController,
                enabled: !_accountBusy,
                keyboardType: TextInputType.text,
                decoration: const InputDecoration(
                  labelText: '证件号后 4 位',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _smsCodeController,
                      enabled: !_accountBusy,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '短信验证码',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _canRequestSms ? _sendSmsCode : null,
                    child: Text(_smsCodeSent ? '重新发送' : '获取验证码'),
                  ),
                ],
              ),
            ],
            if (_accountStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _accountStatus!,
                  style: TextStyle(
                    color: _accountStatusIsError
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: !_canSubmitAccount
                  ? null
                  : (_smsRequired ? _submitSmsLogin : _startAccountLogin),
              child: _accountBusy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(_smsRequired ? '验证并登录' : '登录'),
            ),
          ],
        ),
      ),
    );
  }
}
