import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/collar.dart';
import 'app/providers.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/constants/app_info.dart';
import 'core/notifications/notification_service.dart';
import 'data/db/app_database.dart';
import 'data/repositories/expense_repository.dart';
import 'data/repositories/health_record_repository.dart';
import 'data/repositories/moment_repository.dart';
import 'features/timeline/memory_flashback.dart';

/// 全局容器（前台恢复时静默同步用，仅 main 内赋值）。
late final ProviderContainer containerGlobal;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 局部渲染异常时不闪红屏：安静面纱（深色模式给深色底，避免闪一屏白）。
  ErrorWidget.builder = (details) => _QuietError(
        dark: WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark,
      );
  final db = AppDatabase();
  final container =
      ProviderContainer(overrides: [dbProvider.overrideWithValue(db)]);
  containerGlobal = container;
  // 用药通知「已服药」action：通知栏点击即写库打卡（幂等），
  // 随后刷新桌面小组件与每日摘要。
  NotificationService.onMedTaken = (planId, slot) async {
    try {
      await container.read(medicationRepoProvider).take(planId, slot);
      await rescheduleDailyDigest(container.read);
      return true;
    } catch (_) {
      return false;
    }
  };
  unawaited(_startupTasks(container, db));
  unawaited(scheduleMemoryFlashback(container));
  // 冷启动点通知：插件不会自动派发回调，必须在首帧后主动读一次。
  unawaited(_routeColdStartNotification());
  runApp(UncontrolledProviderScope(
    container: container,
    // 字号缩放上限 1.3：大字号可读但不破版。
    child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: const ChongjiApp(),
    ),
  ));
}

/// 启动任务：清理过期墓碑 + 静默拉取全部云空间（失败不打扰）。
Future<void> _startupTasks(ProviderContainer container, AppDatabase db) async {
  try {
    await HealthRecordRepository(db).purge(365);
    await MomentRepository(db).purge(365);
    await ExpenseRepository(db).purge(365);
  } catch (_) {}
  try {
    // 提醒默认开启：若系统权限未授予（从未弹过授权框），启动时申请一次。
    final settings = container.read(appSettingsProvider);
    if (settings.reminderEnabled &&
        !await NotificationService.isPermissionGranted()) {
      await NotificationService.requestPermission();
    }
    await rescheduleDailyDigest(container.read);
  } catch (_) {}
  try {
    final spaces = await container.read(cloudSpaceRepoProvider).getAll();
    for (final s in spaces) {
      try {
        // 拉取最新；若离线期间本机有修改且可写，一并推送。
        // （cloudbase 空间走云端引擎，旧 TOS 空间走原引擎。）
        if (s.endpoint == 'cloudbase') {
          await container.read(cbSpaceSyncProvider).sync(s);
        } else {
          await container.read(spaceSyncProvider).sync(s);
        }
      } catch (_) {}
    }
  } catch (_) {}
}

/// 冷启动深链：等导航栈就绪后按通知 payload 跳转。
/// （插件只在 App 已运行时回调；冷启动必须主动读 launch details。）
Future<void> _routeColdStartNotification() async {
  final resp = await NotificationService.consumeLaunchResponse();
  if (resp == null) return;
  // 首帧前 rootNavigator 还拿不到 context：轮询等它挂上，最多约 3 秒。
  for (var i = 0; i < 20; i++) {
    if (rootNavigatorKey.currentContext != null) break;
    await Future.delayed(const Duration(milliseconds: 150));
  }
  await NotificationService.handlePayload(resp.payload, actionId: resp.actionId);
}

class ChongjiApp extends ConsumerStatefulWidget {
  const ChongjiApp({super.key});

  @override
  ConsumerState<ChongjiApp> createState() => _ChongjiAppState();
}

class _ChongjiAppState extends ConsumerState<ChongjiApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台：静默同步全部家庭（防抖 3 秒，避免短暂切换风暴）。
    if (state == AppLifecycleState.resumed) {
      Future.delayed(const Duration(seconds: 3), () {
        syncAllSpaces(containerGlobal.read);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(appSettingsProvider).themeMode;
    // 整个界面的强调色跟着当前宠物的项圈走。
    final collar = ref.watch(currentCollarProvider);
    return MaterialApp.router(
      title: AppInfo.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(collar),
      darkTheme: AppTheme.dark(collar),
      themeMode: themeMode,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      routerConfig: ref.watch(routerProvider),
    );
  }
}


/// 渲染异常占位：随主题画布与墨色，不打断整个 App。
class _QuietError extends StatelessWidget {
  const _QuietError({this.dark = false});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: dark ? AppTheme.darkBg : AppTheme.lightBg,
      child: Center(
        child: Text(
          '这块内容加载出了点问题',
          style: TextStyle(
            color: dark ? AppTheme.dInkSecondary : AppTheme.inkSecondary,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}
