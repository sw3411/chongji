import 'dart:io';
import 'dart:ui';

import 'package:chongji/app/app_settings.dart';
import 'package:chongji/app/care_actions.dart';
import 'package:chongji/app/providers.dart';
import 'package:chongji/data/db/app_database.dart';
import 'package:chongji/data/repositories/pet_repository.dart';
import 'package:chongji/data/repositories/settings_repository.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/health_record.dart';
import 'package:chongji/domain/models/medication.dart';
import 'package:chongji/domain/models/pet.dart';
import 'package:chongji/domain/services/care_alerts.dart';
import 'package:chongji/domain/services/care_reminders.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假的系统通知：记住排了什么、撤了什么、弹了什么。
class FakeSystem {
  final pending = <int, Map<Object?, Object?>>{};
  final cancelled = <int>[];
  final shown = <Map<Object?, Object?>>[];
  int scheduled = 0;

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments;
    switch (call.method) {
      case 'initialize':
      case 'areNotificationsEnabled':
        return true;
      case 'zonedSchedule':
        scheduled++;
        pending[(args as Map)['id'] as int] = args;
      case 'show':
        shown.add(args as Map);
      case 'cancel':
        final id = (args as Map)['id'] as int;
        cancelled.add(id);
        pending.remove(id);
      case 'pendingNotificationRequests':
        return [
          for (final p in pending.values)
            {
              'id': p['id'],
              'title': p['title'],
              'body': p['body'],
              'payload': p['payload'],
            },
        ];
    }
    return null;
  }

  Iterable<String> get careTitles => pending.values
      .where((p) => '${p['payload']}'.startsWith('care|'))
      .map((p) => '${p['title']}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  AndroidFlutterLocalNotificationsPlugin.registerWith();

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  late FakeSystem system;
  late AppDatabase db;
  late ProviderContainer c;

  setUp(() async {
    system = FakeSystem();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('dexterous.com/flutter/local_notifications'),
            system.handle);
    db = AppDatabase(NativeDatabase.memory());
    c = ProviderContainer(overrides: [dbProvider.overrideWithValue(db)]);
    await c.read(petRepoProvider).upsert(Pet(
          id: 'p1',
          name: '豆豆',
          species: PetSpecies.cat,
          neutered: true,
          createdAt: now,
          updatedAt: now,
        ));
    await c.read(medicationRepoProvider).upsert(MedicationPlan(
          id: 'med1',
          petId: 'p1',
          name: '消炎药',
          startAt: today.subtract(const Duration(days: 2)),
          endAt: today.add(const Duration(days: 9)),
          createdAt: today.subtract(const Duration(days: 2)),
          updatedAt: now,
        ));
  });

  tearDown(() async {
    // 等重排队列跑完再关库。
    await rescheduleCareReminders(c.read).catchError((_) {});
    c.dispose();
    await db.close();
  });

  CareTask task(CareKind kind, {int index = 0, DateTime? day}) => CareTask(
        kind: kind,
        petId: 'p1',
        day: day ?? today,
        index: index,
        refId: kind == CareKind.medication ? 'med1' : '',
      );

  Future<DailyCareDay> care([DateTime? day]) async {
    final json = await c.read(settingsRepoProvider).getJson('dailyCareLogs');
    final raw = json?[DailyCareNotifier.entryKey('p1', day)];
    return raw == null
        ? const DailyCareDay()
        : DailyCareDay.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  test('喂食按钮：吃完了 / 没吃完，重复点不会撤销', () async {
    await performCareAction(c.read, task(CareKind.meal), 'done');
    await performCareAction(c.read, task(CareKind.meal), 'done');
    await performCareAction(c.read, task(CareKind.meal, index: 1), 'left');
    final d = (await care());
    expect(d.checkedMeals, {0, 1});
    expect(d.leftovers, {1});
    expect(d.mealNotes[1], endsWith('没吃完'));
    await c.read(dailyCareProvider.notifier).toggleMeal('p1', 1);
    expect((await care()).leftovers, isEmpty);
  });

  test('隔天才点的通知记到它自己那一天', () async {
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    await performCareAction(
        c.read, task(CareKind.water, day: yesterday), 'water:100');
    await performCareAction(
        c.read, task(CareKind.medication, index: 1, day: yesterday), 'done');
    expect((await care(yesterday)).waterMl, 100);
    expect((await care()).waterMl, 0);
    final repo = c.read(medicationRepoProvider);
    expect(await repo.logsOn('p1', yesterday), {
      'med1': {1}
    });
    expect(await repo.todayLogs('p1'), isEmpty);
  });

  test('计划已删、宠物不存在时不写入', () async {
    await c.read(medicationRepoProvider).delete('med1');
    expect(
        await performCareAction(c.read, task(CareKind.medication), 'done'),
        isFalse);
    expect(
        await performCareAction(
            c.read,
            CareTask(kind: CareKind.water, petId: '无', day: today, index: 0),
            'water:50'),
        isFalse);
  });

  test('同时记录互不覆盖；后台直接写过库也不会被旧状态抹掉', () async {
    final n = c.read(dailyCareProvider.notifier);
    await Future.wait([
      n.addWater('p1', 50),
      n.addWater('p1', 50),
      n.checkMeal('p1', 0),
    ]);
    // 模拟后台环境：另一个容器写同一个库。
    final other =
        ProviderContainer(overrides: [dbProvider.overrideWithValue(db)]);
    await performCareAction(other.read, task(CareKind.meal, index: 1), 'done');
    await n.addWater('p1', 50);
    other.dispose();
    final d = (await care());
    expect(d.waterMl, 150);
    expect(d.checkedMeals, {0, 1});
  });

  test('重排：没变化不重复登记，记录后撤掉对应提醒，旧版提醒被替换', () async {
    system.pending[7] = {'id': 7, 'title': '旧', 'body': '', 'payload': 'med:a:0:7'};
    system.pending[8] = {'id': 8, 'title': '疫苗', 'body': '', 'payload': '/health'};
    await rescheduleCareReminders(c.read);
    expect(system.pending.containsKey(7), isFalse);
    expect(system.pending.containsKey(8), isTrue);
    expect(system.careTitles, contains('该给豆豆服药了 💊'));
    expect(system.careTitles, contains('提醒豆豆喝水'));
    final button = system.pending.values.firstWhere(
        (p) => p['title'] == '该给豆豆服药了 💊')['platformSpecifics'] as Map;
    final action = (button['actions'] as List).single as Map;
    expect(action['title'], '已服药');
    expect(action['showsUserInterface'], isFalse);
    expect(action['cancelNotification'], isFalse);

    final before = system.scheduled;
    await rescheduleCareReminders(c.read);
    expect(system.scheduled, before);
    await rescheduleCareReminders(c.read, rearm: true);
    expect(system.scheduled, greaterThan(before));

    final t = task(CareKind.medication, index: 1);
    await performCareAction(c.read, t, 'done');
    await rescheduleCareReminders(c.read);
    expect(system.cancelled, containsAll([t.notifyId, t.missedNotifyId]));
    expect(system.pending.containsKey(t.notifyId), isFalse);
  });

  test('关掉开关后不再排', () async {
    final s = c.read(appSettingsProvider.notifier);
    await s.update(AppSettings(
        mealReminderEnabled: false, waterReminderEnabled: false));
    await rescheduleCareReminders(c.read);
    expect(system.careTitles.toSet(), {'该给豆豆服药了 💊', '豆豆的药还没记录'});
  });

  test('体重连降只通知一次，数据改正后撤掉', () async {
    final repo = c.read(healthRepoProvider);
    for (final (i, kg) in [5.0, 4.9, 4.8].indexed) {
      await repo.upsert(HealthRecord(
        id: 'w$i',
        petId: 'p1',
        type: HealthRecordType.weight,
        date: today.subtract(Duration(days: 14 - i * 7)),
        value: kg,
        createdAt: now,
        updatedAt: now,
      ));
    }
    int alertCount() =>
        system.shown.length +
        system.pending.values
            .where((p) => '${p['title']}'.contains('体重在下降'))
            .length;
    await rescheduleCareReminders(c.read);
    await rescheduleCareReminders(c.read);
    expect(alertCount(), 1);
    final banner = c.listen(careAlertsProvider('p1'), (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 200));
    String? weightBanner() => banner
        .read()
        .value!
        .where((a) => a.kind == CareAlertKind.weight)
        .firstOrNull
        ?.message;
    expect(weightBanner(), contains('最近 3 次称重'));

    await repo.delete('w2');
    await rescheduleCareReminders(c.read);
    expect(system.cancelled, contains(careNotifyId('weight|p1|w2')));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(weightBanner(), isNull);
  });

  test('点按钮时 APP 在运行：交给它处理，连点只记一次，通知随后撤掉', () async {
    listenForCareActions(c);
    addTearDown(
        () => IsolateNameServer.removePortNameMapping('chongji.careActions'));
    final t = task(CareKind.water);
    final tap = NotificationResponse(
      notificationResponseType:
          NotificationResponseType.selectedNotificationAction,
      payload: t.payload,
      actionId: 'water:50',
    );
    onCareNotificationAction(tap);
    onCareNotificationAction(tap);
    for (var i = 0; i < 50 && !system.cancelled.contains(t.notifyId); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(system.cancelled, contains(t.notifyId));
    expect(c.read(dailyCareProvider.notifier).ofPet('p1').waterMl, 50);
  });

  test('点按钮时 APP 没在运行：后台直接写进真实数据库文件', () async {
    final dir = await Directory.systemTemp.createTemp('chongji_care');
    addTearDown(() => dir.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    // 与 APP 相同的打开方式，先放进一只宠物。
    final app = AppDatabase();
    addTearDown(app.close);
    await PetRepository(app).upsert((await c.read(petRepoProvider).getAll())
        .single);

    final t = task(CareKind.meal);
    onCareNotificationAction(NotificationResponse(
      notificationResponseType:
          NotificationResponseType.selectedNotificationAction,
      payload: t.payload,
      actionId: careActionLeftover,
    ));
    for (var i = 0; i < 100 && !system.cancelled.contains(t.notifyId); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(system.cancelled, contains(t.notifyId));
    // 界面的旧连接还开着，也能读到、也能接着写。
    final json = await SettingsRepository(app).getJson('dailyCareLogs');
    final day = json![DailyCareNotifier.entryKey('p1')] as Map;
    expect(day['meals'], [0]);
    expect(day['leftovers'], [0]);
    // 等后台把提醒排完再清理目录。
    for (var i = 0; i < 100 && system.scheduled == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(system.careTitles, contains('提醒豆豆喝水'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
}
