import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// 鸿蒙（OpenHarmony / HarmonyOS NEXT）平台判断与能力开关。
///
/// Flutter-OH 里 `dart:io` 的平台名是 `ohos`，而官方 Flutter 没有
/// `TargetPlatform.ohos`，所以这里用平台字符串判断，保证同一份代码
/// 在官方 Flutter（Android/iOS/桌面）与 Flutter-OH 下都能编译。
bool get isOhos => !kIsWeb && Platform.operatingSystem == 'ohos';

/// 蓝牙互助：鸿蒙首版没有 flutter_blue_plus 的 OHOS 实现
bool get supportsBleWarning => !kIsWeb && !isOhos;

/// 地图：鸿蒙没有 maplibre_gl / WebView 实现，首版不提供地图渲染
bool get supportsMap => !isOhos;

/// 行程定位：鸿蒙首版没有 geolocator 实现，行程可记录但没有轨迹
bool get supportsLocation => !kIsWeb && !isOhos;

/// 本地通知：鸿蒙首版没有 flutter_local_notifications 实现
bool get supportsLocalNotifications => !kIsWeb && !isOhos;

/// 内置 WebView（12306 登录、地图瓦片渲染等）
bool get supportsWebView => !isOhos;

/// 安全存储（账号 Cookie / 12306 凭据）
bool get supportsSecureStorage => !kIsWeb && !isOhos;

/// 权限申请：鸿蒙首版没有 permission_handler 实现
bool get supportsPermissionHandler => !kIsWeb && !isOhos;
