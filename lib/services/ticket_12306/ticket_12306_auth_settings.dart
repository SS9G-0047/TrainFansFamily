import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ticket_12306_service.dart';

/// 本机保存的 12306 账号密码，用于下次登录时自动填入。
class Ticket12306SavedAccount {
  const Ticket12306SavedAccount({
    required this.username,
    required this.password,
    this.savePassword = true,
  });

  final String username;
  final String password;
  final bool savePassword;
}

/// 12306 会话凭证的本机存储。
///
/// Cookie 只保存在本机、不上传服务器；账号密码放在系统安全存储里，
/// 用户选择「不保存密码」时只保留账号。
abstract final class Ticket12306AuthSettings {
  static const _credentialsKey = 'ticket_12306.credentials';
  static const _accountKey = 'ticket_12306.account';
  static const _secureStorage = FlutterSecureStorage();

  static Future<Ticket12306Credentials?> load() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_credentialsKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return Ticket12306Credentials.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  static Future<void> save(Ticket12306Credentials credentials) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _credentialsKey,
      jsonEncode(credentials.toJson()),
    );
  }

  static Future<void> clear() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_credentialsKey);
  }

  static Future<Ticket12306SavedAccount?> loadAccount() async {
    try {
      final raw = await _secureStorage.read(key: _accountKey);
      if (raw == null || raw.trim().isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final username = map['username']?.toString() ?? '';
      final password = map['password']?.toString() ?? '';
      if (username.trim().isEmpty && password.isEmpty) return null;
      return Ticket12306SavedAccount(
        username: username,
        password: password,
        savePassword: map['savePassword'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveAccount({
    required String username,
    required String password,
    required bool savePassword,
  }) async {
    try {
      await _secureStorage.write(
        key: _accountKey,
        value: jsonEncode({
          'username': username.trim(),
          'password': savePassword ? password : '',
          'savePassword': savePassword,
        }),
      );
    } catch (_) {
      // 安全存储不可用时只是不记住账号，不影响本次登录。
    }
  }

  static Future<void> clearAccount() async {
    try {
      await _secureStorage.delete(key: _accountKey);
    } catch (_) {
      // 忽略
    }
  }
}
