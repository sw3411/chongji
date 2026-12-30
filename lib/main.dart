import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app_settings.dart';
import 'app/care_actions.dart';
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
  listenForCareActions(container);
  _keepRemindersFresh(container, db);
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

/// 喂食、用药、体重等数据一变（包括家人同步过来的）就重排提醒、检查异常。
void _keepRemindersFresh(ProviderContainer container, AppDatabase db) {
  Timer? debounce;
  db
      .tableUpdates(TableUpdateQuery.onAllTables([
        db.pets,
        db.healthRecords,
        db.mealPlans,
        db.medicationPlans,
        db.medicationLogs,
        db.settings, // 每日打卡和提醒开关都存在这里
      ]))
      .listen((_) {
    debounce?.cancel();
    debounce = Timer(const Duration(seconds: 1),
        () => rescheduleCareReminders(container.read).ignore());
  });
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
    // 读库内真值：此刻 provider 还没加载完，拿到的是默认值。
    final settings =
        await AppSettingsController(container.read(settingsRepoProvider)).load();
    if (settings.reminderEnabled &&
        !await NotificationService.isPermissionGranted()) {
      await NotificationService.requestPermission();
    }
    await rescheduleAllReminders(container.read);
  } catch (_) {}
  // 拉取最新；若离线期间本机有修改且可写，一并推送。
  await syncAllSpaces(container.read);
}

/// 冷启动深链：等导航栈就绪后按通知 payload 跳转。
/// （插件只在 App 已运行时回调；冷启动必须主动读 launch details。）
Future<void> _routeColdStartNotification() async {
  final payload = await NotificationService.consumeLaunchPayload();
  if (payload == null) return;
  // 首帧前 rootNavigator 还拿不到 context：轮询等它挂上，最多约 3 秒。
  for (var i = 0; i < 20; i++) {
    if (rootNavigatorKey.currentContext != null) break;
    await Future.delayed(const Duration(milliseconds: 150));
  }
  await NotificationService.handlePayload(payload);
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
    _resumeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台：静默同步全部家庭（防抖 3 秒，避免短暂切换风暴）。
    if (state == AppLifecycleState.resumed) {
      _resumeTimer?.cancel();
      _resumeTimer = Timer(const Duration(seconds: 3), _onResumed);
    } else {
      _resumeTimer?.cancel();
    }
  }

  Timer? _resumeTimer;
  DateTime _remindersAt = DateTime.now();

  Future<void> _onResumed() async {
    // 后台处理通知按钮时可能绕过界面直接写了库，让界面重新读一次。
    final db = containerGlobal.read(dbProvider);
    db.markTablesUpdated([db.settings, db.medicationLogs]);
    containerGlobal.invalidate(medLogsProvider);
    await syncAllSpaces(containerGlobal.read);
    // 跨天后续排提醒（App 常驻后台时不会重新走启动流程）。
    final now = DateTime.now();
    if (DateUtils.isSameDay(now, _remindersAt)) return;
    _remindersAt = now;
    try {
      await rescheduleAllReminders(containerGlobal.read);
    } catch (_) {}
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
