import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/app_endpoints.dart';
import '../../models/account_user.dart';

/// 账号接口的调用结果（发送验证码 / 登录）。
class AccountResult {
  const AccountResult({
    required this.ok,
    this.message = '',
    this.error = '',
    this.retryAfter,
    this.captchaRequired = false,
    this.needsNickname = false,
  });

  final bool ok;
  final String message;
  final String error;

  /// 服务端要求等待的秒数（发送过于频繁时返回）。
  final int? retryAfter;

  /// 图形验证码缺失或不正确，需要刷新后重试。
  final bool captchaRequired;

  /// 新注册账号还没有昵称，登录后需要单独设置。
  final bool needsNickname;
}

/// 图形验证码：发送短信前由服务端下发，一次性校验。
class CaptchaChallenge {
  const CaptchaChallenge({
    required this.token,
    required this.imageBytes,
    required this.expiresIn,
  });

  final String token;
  final Uint8List imageBytes;
  final int expiresIn;
}

/// 车迷驿账号服务：手机号 + 短信验证码登录，与官网共用同一套账号。
///
/// 登录态是服务端下发的 HttpOnly 会话 Cookie，只保存在本机安全存储，
/// 不随行程或 12306 凭证上传。当前版本只提供账号身份信息，
/// 不涉及行程云端同步。
class AccountService extends ChangeNotifier {
  AccountService._();

  static final AccountService instance = AccountService._();

  static const String _cookieKey = 'account.session';
  static const String _profileKey = 'account.profile';
  static const Duration _timeout = Duration(seconds: 20);
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

  bool _ready = false;
  bool _busy = false;
  AccountUser? _user;
  String _cookie = '';
  String? _sessionError;

  /// 本机登录态是否已从存储读取完毕。
  bool get ready => _ready;

  /// 是否有账号请求正在进行。
  bool get busy => _busy;

  AccountUser? get user => _user;

  bool get isLoggedIn => _user != null;

  /// 本机是否保存了登录会话（用于同步等后台请求）。
  bool get hasSession => _cookie.isNotEmpty;

  /// 用当前登录 Cookie 调用同域接口（行程云同步使用）。
  Future<http.Response> postAuthenticated(
    String path,
    Map<String, dynamic> body,
  ) => _send('POST', path, body);

  /// 服务端判定登录失效的原因（如账号被封禁）。
  String? get sessionError => _sessionError;

  /// 读取本机登录态；有 Cookie 时后台静默校验，不阻塞启动。
  Future<void> initialize() async {
    if (_ready) return;
    try {
      _cookie = (await _secureStorage.read(key: _cookieKey)) ?? '';
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(_profileKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _user = AccountUser.fromJson(decoded);
        }
      }
    } catch (_) {
      // 安全存储不可用时按未登录处理，不影响其它功能。
    }
    _ready = true;
    notifyListeners();
    if (_cookie.isNotEmpty) {
      unawaited(refresh(silent: true));
    }
  }

  /// 获取图形验证码（发送短信前填写，服务端一次性校验）。
  Future<CaptchaChallenge?> fetchCaptcha() async {
    try {
      final response = await _send('GET', AppEndpoints.accountCaptchaPath, null);
      final data = _decode(response);
      if (response.statusCode != 200 || data?['ok'] != true) return null;
      final token = data?['token']?.toString() ?? '';
      final image = data?['image']?.toString() ?? '';
      final base64Part = image.contains(',') ? image.split(',').last : image;
      if (token.isEmpty || base64Part.isEmpty) return null;
      return CaptchaChallenge(
        token: token,
        imageBytes: base64Decode(base64Part),
        expiresIn: (data?['expires_in'] as num?)?.toInt() ?? 300,
      );
    } catch (_) {
      return null;
    }
  }

  /// 发送短信验证码。
  Future<AccountResult> requestCode(
    String phone, {
    String captchaToken = '',
    String captchaCode = '',
  }) async {
    final normalized = _normalizePhone(phone);
    if (normalized == null) {
      return const AccountResult(ok: false, error: '请输入 11 位有效手机号');
    }
    if (captchaToken.isEmpty || captchaCode.trim().isEmpty) {
      return const AccountResult(
        ok: false,
        error: '请输入图形验证码',
        captchaRequired: true,
      );
    }
    return _post(AppEndpoints.accountCodePath, {
      'phone': normalized,
      'captcha_token': captchaToken,
      'captcha_code': captchaCode.trim(),
    });
  }

  /// 验证码登录；未注册的手机号由服务端自动创建账号。
  ///
  /// 昵称不随登录提交：服务端返回 `needs_nickname` 时，
  /// 由调用方调用 [setNickname] 单独设置。
  Future<AccountResult> login({
    required String phone,
    required String code,
  }) async {
    final normalized = _normalizePhone(phone);
    if (normalized == null) {
      return const AccountResult(ok: false, error: '请输入 11 位有效手机号');
    }
    if (code.trim().isEmpty) {
      return const AccountResult(ok: false, error: '请输入短信验证码');
    }
    _setBusy(true);
    try {
      final response = await _send('POST', AppEndpoints.accountLoginPath, {
        'phone': normalized,
        'code': code.trim(),
      });
      final data = _decode(response);
      if (response.statusCode == 200 && data?['ok'] == true) {
        final user = data!['user'];
        if (user is Map<String, dynamic>) {
          _cookie = _extractCookie(response) ?? _cookie;
          _user = AccountUser.fromJson(user);
          _sessionError = null;
          await _persist();
          return AccountResult(
            ok: true,
            message: data['is_new'] == true ? '账号已创建并登录' : '登录成功',
            needsNickname: data['needs_nickname'] == true,
          );
        }
        return const AccountResult(ok: false, error: '服务器返回的账号信息格式异常');
      }
      return AccountResult(
        ok: false,
        error: _errorOf(data, response.statusCode),
      );
    } catch (_) {
      return const AccountResult(ok: false, error: '网络连接失败，请稍后重试');
    } finally {
      _setBusy(false);
    }
  }

  /// 登录后单独设置昵称（新用户首次登录时使用）。
  Future<AccountResult> setNickname(String nickname) async {
    final value = nickname.trim();
    if (value.isEmpty) {
      return const AccountResult(ok: false, error: '请输入昵称');
    }
    if (_cookie.isEmpty) {
      return const AccountResult(ok: false, error: '登录已失效，请重新登录');
    }
    _setBusy(true);
    try {
      final response = await _send('POST', AppEndpoints.accountNicknamePath, {
        'nickname': value,
      });
      final data = _decode(response);
      if (response.statusCode == 200 && data?['ok'] == true) {
        final user = data!['user'];
        if (user is Map<String, dynamic>) {
          _user = AccountUser.fromJson(user);
          await _saveProfile();
          notifyListeners();
        }
        return const AccountResult(ok: true, message: '昵称已设置');
      }
      return AccountResult(
        ok: false,
        error: _errorOf(data, response.statusCode),
      );
    } catch (_) {
      return const AccountResult(ok: false, error: '网络连接失败，请稍后重试');
    } finally {
      _setBusy(false);
    }
  }

  /// 刷新账号信息；[silent] 为 true 时不显示加载状态。
  Future<bool> refresh({bool silent = false}) async {
    if (_cookie.isEmpty) {
      _clearLocal();
      return false;
    }
    if (!silent) _setBusy(true);
    try {
      final response = await _send('GET', AppEndpoints.accountMePath, null);
      final data = _decode(response);
      if (response.statusCode == 200 && data?['ok'] == true) {
        final user = data!['user'];
        if (user is Map<String, dynamic>) {
          _user = AccountUser.fromJson(user);
          _sessionError = null;
          await _saveProfile();
          notifyListeners();
          return true;
        }
      }
      _sessionError = _errorOf(data, response.statusCode);
      await _clearLocal();
      return false;
    } catch (_) {
      // 网络异常时保留上次的账号信息，避免误判为退出登录。
      return _user != null;
    } finally {
      if (!silent) _setBusy(false);
    }
  }

  /// 退出登录。无论服务端是否可达，本机凭证都会清除。
  Future<void> logout() async {
    _setBusy(true);
    try {
      if (_cookie.isNotEmpty) {
        await _send('POST', AppEndpoints.accountLogoutPath, const {});
      }
    } catch (_) {
      // 网络失败也继续清理本机登录态。
    } finally {
      _sessionError = null;
      await _clearLocal();
      _setBusy(false);
    }
  }

  // —— 内部实现 ——

  Future<AccountResult> _post(String path, Map<String, dynamic> body) async {
    _setBusy(true);
    try {
      final response = await _send('POST', path, body);
      final data = _decode(response);
      if (response.statusCode == 200 && data?['ok'] == true) {
        return AccountResult(
          ok: true,
          message: data?['message']?.toString() ?? '',
        );
      }
      final captchaRequired =
          response.statusCode == 400 && data?['captcha_required'] == true;
      return AccountResult(
        ok: false,
        error: _errorOf(data, response.statusCode),
        retryAfter: (data?['retry_after'] as num?)?.toInt(),
        captchaRequired: captchaRequired,
      );
    } catch (_) {
      return const AccountResult(ok: false, error: '网络连接失败，请稍后重试');
    } finally {
      _setBusy(false);
    }
  }

  Future<http.Response> _send(
    String method,
    String path,
    Map<String, dynamic>? body,
  ) {
    final uri = Uri.parse('${AppEndpoints.accountBase}$path');
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) {
      headers['Content-Type'] = 'application/json; charset=utf-8';
    }
    if (_cookie.isNotEmpty) headers['Cookie'] = 'cy_session=$_cookie';
    final request = method == 'GET'
        ? http.get(uri, headers: headers)
        : http.post(
            uri,
            headers: headers,
            body: jsonEncode(body ?? const <String, dynamic>{}),
          );
    return request.timeout(_timeout);
  }

  Map<String, dynamic>? _decode(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  String _errorOf(Map<String, dynamic>? data, int statusCode) {
    final error = data?['error']?.toString().trim() ?? '';
    if (error.isNotEmpty) return error;
    if (statusCode == 401) return '登录已过期，请重新登录';
    if (statusCode == 404) return '账号服务暂未开放，请稍后重试';
    if (statusCode == 503) return '短信服务暂不可用，请稍后重试';
    return '请求失败（$statusCode），请稍后重试';
  }

  String? _extractCookie(http.Response response) {
    final header = response.headers['set-cookie'];
    if (header == null || header.isEmpty) return null;
    final match = RegExp(r'cy_session=([^;]*)').firstMatch(header);
    final value = match?.group(1)?.trim() ?? '';
    return value.isEmpty ? null : value;
  }

  /// 手机号是否合法；与发送验证码使用同一套归一化规则。
  static bool isValidPhone(String raw) => _normalizePhone(raw) != null;

  static String? _normalizePhone(String raw) {
    var text = raw.replaceAll(RegExp(r'[\s-]'), '');
    if (text.startsWith('+86')) {
      text = text.substring(3);
    } else if (text.length == 13 && text.startsWith('86')) {
      text = text.substring(2);
    }
    return RegExp(r'^1[3-9]\d{9}$').hasMatch(text) ? text : null;
  }

  Future<void> _persist() async {
    try {
      await _secureStorage.write(key: _cookieKey, value: _cookie);
    } catch (_) {
      // 写入失败只影响下次自动登录，本次登录照常可用。
    }
    await _saveProfile();
  }

  Future<void> _saveProfile() async {
    final user = _user;
    if (user == null) return;
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_profileKey, jsonEncode(user.toJson()));
    } catch (_) {
      // 忽略
    }
  }

  Future<void> _clearLocal() async {
    _cookie = '';
    _user = null;
    try {
      await _secureStorage.delete(key: _cookieKey);
    } catch (_) {
      // 忽略
    }
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(_profileKey);
    } catch (_) {
      // 忽略
    }
    notifyListeners();
  }

  void _setBusy(bool value) {
    if (_busy == value) return;
    _busy = value;
    notifyListeners();
  }
}
