import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ohos.dart';

/// 安全存储统一入口。
///
/// - Android / iOS / 桌面：走 FlutterSecureStorage（Keystore / Keychain）；
/// - 鸿蒙首版：flutter_secure_storage 没有 OHOS 实现，退化为
///   SharedPreferences（仍在应用沙箱内，但没有系统级加密）。
///   后续接入 ohos 版安全存储时只需改这里。
class SecureStore {
  SecureStore._();

  static const FlutterSecureStorage _secure = FlutterSecureStorage();
  static const String _ohosPrefix = 'ohos_fallback.';

  static Future<String?> read(String key) async {
    if (!supportsSecureStorage) {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('$_ohosPrefix$key');
    }
    return _secure.read(key: key);
  }

  static Future<void> write(String key, String value) async {
    if (!supportsSecureStorage) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_ohosPrefix$key', value);
      return;
    }
    await _secure.write(key: key, value: value);
  }

  static Future<void> delete(String key) async {
    if (!supportsSecureStorage) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_ohosPrefix$key');
      return;
    }
    await _secure.delete(key: key);
  }
}
