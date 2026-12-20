import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'pages/home_page.dart';
import 'pages/terms_page.dart';
import 'services/account/account_service.dart';
import 'services/account/trip_sync_service.dart';
import 'services/app_settings_service.dart';
import 'services/camera_position_share_service.dart';
import 'services/incoming_file_service.dart';
import 'services/terms_service.dart';
import 'services/warning_notification_service.dart';
import 'theme/a11y_color.dart';
import 'theme/accessibility_theme.dart';
import 'widgets/status_snackbar.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

bool _handlingIncomingFile = false;

/// 处理系统「用其他应用打开 / 分享到」传入的 .tff0047 文件。
Future<void> _handleIncomingFile(String? path) async {
  if (path == null || path.isEmpty || _handlingIncomingFile) return;
  _handlingIncomingFile = true;
  IncomingFileService.instance.incomingPath.value = null;
  try {
    final result = await CameraPositionShareService.instance.importFromPath(
      path,
    );
    if (result == null) return;
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    if (!result.success) {
      StatusSnackbar.error(context, result.errorMessage ?? '导入失败');
    } else if (result.totalGroups == 0 && result.totalPositions == 0) {
      StatusSnackbar.warn(context, '文件中暂无数据');
    } else {
      StatusSnackbar.success(
        context,
        '已从分享文件导入：新增 ${result.newGroups} 个分组、${result.newPositions} 个机位，更新 ${result.updatedGroups + result.updatedPositions} 个',
      );
    }
  } catch (e) {
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    StatusSnackbar.error(context, '导入失败：$e');
  } finally {
    _handlingIncomingFile = false;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 全局错误处理：过滤地图瓦片加载过程中的非致命异常
  FlutterError.onError = (FlutterErrorDetails details) {
    final exceptionStr = details.exception.toString();
    final stackStr = details.stack?.toString() ?? '';

    if (exceptionStr.contains(
          'Attempted to send a key down event when no keys are in keysPressed',
        ) ||
        exceptionStr.contains(
          'Unable to parse JSON message: The document is empty',
        )) {
      return;
    }

    if (exceptionStr.contains('Cancelled') ||
        exceptionStr.contains('CancellationException')) {
      return;
    }
    if (exceptionStr.contains('SocketException') ||
        exceptionStr.contains('HandshakeException') ||
        exceptionStr.contains('TimeoutException') ||
        exceptionStr.contains('HttpException') ||
        exceptionStr.contains('Failed host lookup') ||
        exceptionStr.contains('Connection refused') ||
        exceptionStr.contains('Connection closed') ||
        exceptionStr.contains('NetworkImageLoadException') ||
        exceptionStr.contains('image load failed') ||
        exceptionStr.contains('ProviderException') ||
        exceptionStr.contains('Invalid tile coordinates')) {
      return;
    }
    if (stackStr.contains('tile') ||
        stackStr.contains('Tile') ||
        stackStr.contains('flutter_map') ||
        stackStr.contains('vector_map_tiles') ||
        stackStr.contains('NetworkImage') ||
        stackStr.contains('ImageProvider') ||
        stackStr.contains('ImageStream')) {
      return;
    }
    FlutterError.presentError(details);
  };

  await WarningNotificationService.instance.initialize();
  await IncomingFileService.instance.initialize();
  // 条款同意状态必须在首帧前读到，否则会先闪一下主界面再跳条款页
  await TermsService.instance.initialize();
  // 账号登录态在后台读取，不阻塞首帧
  unawaited(AccountService.instance.initialize());
  // 登录后自动同步行程（未登录不会发起任何请求）
  TripSyncService.instance.initialize();
  IncomingFileService.instance.incomingPath.addListener(() {
    _handleIncomingFile(IncomingFileService.instance.incomingPath.value);
  });
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    final settings = AppSettingsService.instance;
    return AnimatedBuilder(
      animation: settings,
      builder: (context, child) {
        // 应用主题色：用户在设置里选定的颜色作为种子色，未设置时用默认蓝
        final themeColor = settings.themeColor;
        final seedColor = themeColor ?? const Color.fromARGB(255, 37, 157, 255);
        final lightScheme = ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.light,
        );
        final darkScheme = ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.dark,
        );

        // AAA 状态色
        final lightStatus = AAAStatusColors(lightScheme);
        final darkStatus = AAAStatusColors(darkScheme);

        // AAA 合格主题
        final lightTheme = buildAccessibleTheme(
          lightScheme,
          lightStatus,
          buttonColor: themeColor,
        );
        final darkTheme = buildAccessibleTheme(
          darkScheme,
          darkStatus,
          buttonColor: themeColor,
        );

        return MaterialApp(
          title: '车迷驿',
          navigatorKey: rootNavigatorKey,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          themeMode: settings.followSystemTheme
              ? ThemeMode.system
              : ThemeMode.light,
          theme: lightTheme,
          darkTheme: darkTheme,
          home: applyClampedTextScaling(const TermsGate()),
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}

/// 条款闸门：未同意《使用条款》时只显示条款页，同意后才进入主界面。
/// 用户在设置里撤回同意后，这里会立即退回条款页。
class TermsGate extends StatelessWidget {
  const TermsGate({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: TermsService.instance,
      builder: (context, _) {
        final terms = TermsService.instance;
        if (!terms.ready) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (!terms.accepted) return const TermsPage();
        return const MyHomePage(title: '首页');
      },
    );
  }
}
