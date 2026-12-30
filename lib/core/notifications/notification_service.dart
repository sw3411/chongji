import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/models/enums.dart';
import '../../domain/services/health_calculator.dart';

/// 本地通知：疫苗/驱虫到期 + 生日提醒。
/// 权限只在用户开启提醒开关时请求；保存记录时静默检查。
class NotificationService {
  NotificationService._();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  /// 用药通知「已服药」action 的执行钩子（由 main 注入，写库打卡）。
  /// 返回 true 表示打卡成功（通知随后取消）。
  static Future<bool> Function(String planId, int slot)? onMedTaken;

  static Future<bool> initialize() async {
    if (_initialized) return true;
    tz.initializeTimeZones();
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    final ok = await _plugin.initialize(
      const InitializationSettings(android: android, iOS: ios),
      // 通知点击跳转：payload 即目标路由（App 冷启动/前台均生效）。
      onDidReceiveNotificationResponse: (resp) =>
          handlePayload(resp.payload, actionId: resp.actionId),
    );
    _initialized = ok ?? false;
    return _initialized;
  }

  /// 统一处理通知响应（前台/后台点击 + 冷启动深链共用一份逻辑）。
  ///
  /// - `actionId == 'medTaken'`：通知栏直接打卡（payload = med:planId:slot:notifyId），
  ///   成功则取消该条通知，不导航；
  /// - payload 以 `med:` 开头：跳健康页（用药区）；
  /// - payload 以 `/` 开头：回到根路由再 push（`/home` 不重复 push）。
  static Future<void> handlePayload(String? payload, {String? actionId}) async {
    // 「已服药」action：通知栏直接打卡，不进入页面。
    if (actionId == 'medTaken') {
      final parts = (payload ?? '').split(':');
      if (parts.length == 4 && parts[0] == 'med') {
        final slot = int.tryParse(parts[2]) ?? -1;
        final ok = await onMedTaken?.call(parts[1], slot) ?? false;
        final nid = int.tryParse(parts[3]);
        if (ok && nid != null) await _plugin.cancel(nid);
      }
      return;
    }
    // med: 结构化 payload（点通知体）跳健康页用药区。
    if (payload != null && payload.startsWith('med:')) {
      final ctx = rootNavigatorKey.currentContext;
      if (ctx == null) return;
      Navigator.of(ctx, rootNavigator: true).popUntil((r) => r.isFirst);
      ctx.push('/health');
      return;
    }
    if (payload == null || !payload.startsWith('/')) return;
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null) return;
    Navigator.of(ctx, rootNavigator: true).popUntil((r) => r.isFirst);
    if (payload != '/home') ctx.push(payload);
  }

  /// 冷启动：App 是否由「点击通知」拉起？是则返回该响应。
  ///
  /// 插件不会为冷启动自动派发回调（回调只在 App 已运行时触发），
  /// 必须在首帧后主动读一次，否则点通知冷启动完全没反应。
  static Future<({String? payload, String? actionId})?>
      consumeLaunchResponse() async {
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details == null || !details.didNotificationLaunchApp) return null;
      final resp = details.notificationResponse;
      if (resp == null) return null;
      return (payload: resp.payload, actionId: resp.actionId);
    } catch (_) {
      return null;
    }
  }

  /// 请求权限（仅在用户开启提醒开关时调用，会弹系统授权框）。
  static Future<bool> requestPermission() async {
    final ready = await initialize();
    if (!ready) return false;
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) {
      final granted = await ios.requestPermissions(alert: true, badge: true);
      return granted ?? false;
    }
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      return await android.requestNotificationsPermission() ?? false;
    }
    return true;
  }

  /// 检查通知是否已授权（不弹框）。
  static Future<bool> isPermissionGranted() async {
    final ready = await initialize();
    if (!ready) return false;
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) {
      final permissions = await ios.checkPermissions();
      return permissions?.isEnabled ?? false;
    }
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      return await android.areNotificationsEnabled() ?? false;
    }
    return true;
  }

  static int _notifyId(String petId, String kind) => '$petId#$kind'.hashCode;

  /// 通用调度：到 dueDate 前 daysBefore 天的早上 9 点。
  static Future<void> _schedule(
    int notifyId,
    String title,
    String body,
    DateTime dueDate,
    int daysBefore,
    String channel,
    String channelName, {
    String payload = '/home',
  }) async {
    await initialize();
    final when = tz.TZDateTime.from(
      DateTime(dueDate.year, dueDate.month, dueDate.day, 9)
          .subtract(Duration(days: daysBefore)),
      tz.local,
    );
    if (when.isBefore(tz.TZDateTime.now(tz.local))) {
      // 新日期已过：之前按旧日期排的那条也要撤掉。
      await _plugin.cancel(notifyId);
      return;
    }
    await _plugin.zonedSchedule(
      notifyId,
      title,
      body,
      when,
      payload: payload,
      NotificationDetails(
        android: AndroidNotificationDetails(
          channel,
          channelName,
          channelDescription: '宠迹到期提醒',
          importance: Importance.defaultImportance,
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  /// 同步一只宠物的全部提醒（疫苗/体内驱虫/体外驱虫/生日）。
  /// [enabled] 为提醒总开关；[daysBefore] 提前天数。
  static Future<void> syncPetReminders(
    Pet pet,
    List<HealthRecord> records, {
    required bool enabled,
    required int daysBefore,
  }) async {
    await initialize();
    if (!enabled || pet.isDeleted) {
      await cancelPet(pet.id);
      return;
    }
    if (!await isPermissionGranted()) return;

    for (final type in [
      HealthRecordType.vaccine,
      HealthRecordType.dewormIn,
      HealthRecordType.dewormOut,
    ]) {
      final due = HealthCalculator.nextDue(records, type);
      if (due == null) {
        await _plugin.cancel(_notifyId(pet.id, type.name));
        continue;
      }
      await _schedule(
        _notifyId(pet.id, type.name),
        '${pet.name}的${type.label}快到期了',
        '${_notifyDayLabel(due)} 到期，记得安排～',
        due,
        daysBefore,
        'health_due',
        '健康到期提醒',
        payload: '/health',
      );
    }

    // 称重 / 体型评估：距上次测量满 7 天当天提醒（不用提前天数）。
    for (final type in [HealthRecordType.weight, HealthRecordType.bcs]) {
      final due = HealthCalculator.nextDue(records, type);
      if (due == null) {
        await _plugin.cancel(_notifyId(pet.id, type.name));
        continue;
      }
      await _schedule(
        _notifyId(pet.id, type.name),
        '${pet.name}该${type == HealthRecordType.weight ? "称重" : "做体型评估"}了',
        '距上次测量已 7 天，保持每周记录一次的节奏',
        due,
        0,
        'health_due',
        '健康到期提醒',
      );
    }

    final birthday = HealthCalculator.nextBirthday(pet.birthday);
    if (birthday == null) {
      await _plugin.cancel(_notifyId(pet.id, 'birthday'));
    } else {
      await _schedule(
        _notifyId(pet.id, 'birthday'),
        '今天是${pet.name}的生日 🎂',
        '祝它生日快乐，别忘了拍张照片记录一下！',
        birthday,
        0, // 生日当天提醒。
        'birthday',
        '纪念提醒',
      );
    }

    // 到家纪念日。
    final adoption = pet.adoptionDate;
    if (adoption == null || adoption.year >= DateTime.now().year) {
      await _plugin.cancel(_notifyId(pet.id, 'adoption'));
    } else {
      final next = HealthCalculator.nextAnnual(adoption);
      if (next == null) {
        await _plugin.cancel(_notifyId(pet.id, 'adoption'));
        return;
      }
      await _schedule(
        _notifyId(pet.id, 'adoption'),
        '今天是${pet.name}到家的日子 🏠',
        '又一年啦，感谢彼此的陪伴～',
        next,
        0,
        'birthday',
        '纪念提醒',
      );
    }
  }

  /// 通用：在指定时刻发一条即时通知（用药提醒等）。
  static Future<void> scheduleAt(
    int notifyId,
    String title,
    String body,
    DateTime when, {
    String payload = '/home',
    bool showTakenAction = false,
  }) async {
    await initialize();
    if (when.isBefore(DateTime.now())) return;
    await _plugin.zonedSchedule(
      notifyId,
      title,
      body,
      tz.TZDateTime.from(when, tz.local),
      payload: payload,
      NotificationDetails(
        android: AndroidNotificationDetails(
          'medication',
          '用药提醒',
          channelDescription: '按时服药打卡提醒',
          importance: Importance.defaultImportance,
          // 默认 showsUserInterface:true——点「已服药」唤起 App 执行打卡
          // 后静默（不导航）；后台 isolate 拿不到 Riverpod 容器，不走
          // 静默 action 路线。
          actions: showTakenAction
              ? const [AndroidNotificationAction('medTaken', '已服药')]
              : null,
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  /// 取消 payload 以 [prefix] 开头的全部已排通知。
  static Future<void> cancelByPayloadPrefix(String prefix) async {
    await initialize();
    for (final n in await _plugin.pendingNotificationRequests()) {
      if (n.payload?.startsWith(prefix) ?? false) await _plugin.cancel(n.id);
    }
  }

  /// 按 id 取消单条通知。
  static Future<void> cancelById(int id) async {
    await initialize();
    await _plugin.cancel(id);
  }

  /// 每日提醒摘要：预排未来 7 天（内容为当前已知事项）。
  /// 启动与保存记录时调用以刷新——即使几天没打开 App，排好的也照常推送。
  static Future<void> syncDailyDigest({
    required bool enabled,
    required int hour,
    required String title,
    required String body,
  }) async {
    await initialize();
    for (var i = 0; i < 7; i++) {
      await _plugin.cancel('digest#$i'.hashCode);
    }
    if (!enabled) return;
    if (!await isPermissionGranted()) return;
    var day = DateTime.now();
    var scheduled = 0;
    while (scheduled < 7) {
      final when = tz.TZDateTime.from(
        DateTime(day.year, day.month, day.day, hour),
        tz.local,
      );
      day = day.add(const Duration(days: 1));
      if (when.isBefore(tz.TZDateTime.now(tz.local))) continue;
      await _plugin.zonedSchedule(
        'digest#$scheduled'.hashCode,
        title,
        body,
        when,
        payload: '/home',
        NotificationDetails(
          android: const AndroidNotificationDetails(
            'daily_digest',
            '每日提醒摘要',
            channelDescription: '每天定时汇总当日到期事项',
            importance: Importance.defaultImportance,
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      scheduled++;
    }
  }

  /// 取消某宠物的全部提醒（删除宠物/关闭开关时）。
  static Future<void> cancelPet(String petId) async {
    await initialize();
    for (final kind in [
      HealthRecordType.vaccine.name,
      HealthRecordType.dewormIn.name,
      HealthRecordType.dewormOut.name,
      HealthRecordType.weight.name,
      HealthRecordType.bcs.name,
      'birthday',
      'adoption',
    ]) {
      await _plugin.cancel(_notifyId(petId, kind));
    }
  }

  static Future<void> cancelAll() async {
    await initialize();
    await _plugin.cancelAll();
  }
}

/// 通知文案里的日期（M月d日）。
String _notifyDayLabel(DateTime d) => '${d.month}月${d.day}日';
