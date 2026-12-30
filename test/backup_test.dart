import 'package:chongji/domain/models/health_record.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/core/constants/app_info.dart';
import 'package:chongji/data/db/app_database.dart';
import 'package:chongji/data/repositories/backup_service.dart';
import 'package:chongji/data/repositories/chat_session_repository.dart';
import 'package:chongji/data/repositories/diet_repository.dart';
import 'package:chongji/data/repositories/expense_repository.dart';
import 'package:chongji/data/repositories/health_record_repository.dart';
import 'package:chongji/data/repositories/medication_repository.dart';
import 'package:chongji/data/repositories/moment_repository.dart';
import 'package:chongji/data/repositories/pet_repository.dart';
import 'package:chongji/data/repositories/settings_repository.dart';
import 'package:chongji/domain/models/chat_session.dart';
import 'package:chongji/domain/models/meal_plan.dart';
import 'package:chongji/domain/models/medication.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// 备份格式 v2 回归：补全用药/AI 会话、剔除设备本地敏感键、
/// 覆盖恢复不把别机的身份与家庭密码带过来。
void main() {
  late AppDatabase db;
  late BackupService backup;
  late MedicationRepository medication;
  late ChatSessionRepository chats;
  late SettingsRepository settings;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    medication = MedicationRepository(db);
    chats = ChatSessionRepository(db);
    settings = SettingsRepository(db);
    backup = BackupService(
      db,
      PetRepository(db),
      HealthRecordRepository(db),
      MomentRepository(db),
      ExpenseRepository(db),
      DietRepository(db),
      settings,
      medication,
      chats,
    );
  });

  tearDown(() async => db.close());

  MedicationPlan plan() => MedicationPlan(
        id: 'mp-1',
        petId: 'pet-1',
        name: '消炎药',
        dose: '1 片',
        timesPerDay: 3,
        startAt: DateTime(2026, 10, 1),
        endAt: DateTime(2026, 10, 7),
        createdAt: DateTime(2026, 10, 1, 9),
        updatedAt: DateTime(2026, 10, 1, 9),
      );

  MedicationLog log() => MedicationLog(
        id: 'mp-1#2026-10-02T00:00:00.000#0',
        planId: 'mp-1',
        date: DateTime(2026, 10, 2),
        slot: 0,
        takenAt: DateTime(2026, 10, 2, 8, 5),
      );

  ChatSession session() => ChatSession(
        id: 'cs-1',
        title: '九月最近怎么样',
        petId: 'pet-1',
        petName: '九月',
        messages: [
          ChatMessage(isUser: true, answer: '九月最近怎么样'),
          ChatMessage(isUser: false, answer: '一切正常', thinking: '查了记录'),
        ],
        createdAt: DateTime(2026, 10, 3, 10),
        updatedAt: DateTime(2026, 10, 3, 10, 2),
      );

  test('导出 payload：包含用药/打卡/AI 会话，剔除家庭密码与设备身份', () async {
    await medication.upsert(plan());
    await medication.upsertLog(log());
    await chats.upsert(session());
    await settings.set('familyPass', '{"CJ-X":"secret"}');
    await settings.set('deviceIdentity', '{"id":"dev-1","name":"我的手机"}');
    await settings.set(SettingsRepository.keyThemeMode, 'dark');

    final payload = await backup.buildPayload();

    expect(payload['format'], AppInfo.backupFormat);
    expect(payload['version'], 2);
    expect((payload['medicationPlans'] as List).length, 1);
    expect((payload['medicationLogs'] as List).length, 1);
    expect((payload['chatSessions'] as List).length, 1);

    final exported = payload['settings'] as Map<String, String>;
    expect(exported.containsKey('familyPass'), isFalse,
        reason: '家庭密码写进备份 = 一转发就泄露');
    expect(exported.containsKey('deviceIdentity'), isFalse,
        reason: '设备身份跨机恢复会让家庭成员去重/删除对齐错乱');
    expect(exported[SettingsRepository.keyThemeMode], 'dark');
  });

  test('覆盖恢复：还原用药与 AI 会话，本机身份/家庭密码不被覆盖', () async {
    final payload = <String, dynamic>{
      'app': AppInfo.appName,
      'format': AppInfo.backupFormat,
      'version': 2,
      'pets': const [],
      'healthRecords': const [],
      'moments': const [],
      'expenses': const [],
      'dietProfiles': const [],
      'mealPlans': const [],
      'medicationPlans': [plan().toJson()],
      'medicationLogs': [log().toJson()],
      'chatSessions': [session().toJson()],
      'settings': <String, String>{
        'familyPass': '{"CJ-OTHER":"other-secret"}',
        'deviceIdentity': '{"id":"other-device"}',
        SettingsRepository.keyThemeMode: 'light',
      },
      'images': const <String, dynamic>{},
    };
    await settings.set('familyPass', '{"CJ-LOCAL":"local"}');
    await settings.set('deviceIdentity', '{"id":"my-device"}');

    await backup.restore(payload, overwrite: true);

    expect(await settings.get('familyPass'), '{"CJ-LOCAL":"local"}');
    expect(await settings.get('deviceIdentity'), '{"id":"my-device"}');
    expect(await settings.get(SettingsRepository.keyThemeMode), 'light');
    expect((await medication.getByPet('pet-1')).length, 1);
    expect((await medication.logsOf('mp-1')).length, 1);
    expect((await chats.getAll()).length, 1);
    final restored = (await chats.getAll()).first;
    expect(restored.messages.length, 2);
    expect(restored.messages.last.thinking, '查了记录');
  });

  test('合并恢复：本机较新的内容不被旧备份覆盖，缺的补回来', () async {
    HealthRecord weight(String id, double kg) => HealthRecord(
          id: id,
          petId: 'pet-1',
          type: HealthRecordType.weight,
          date: DateTime(2026, 1, 1),
          value: kg,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        );
    final health = HealthRecordRepository(db);
    await health.upsert(weight('same', 5)); // updatedAt = 现在
    await settings.set(SettingsRepository.keyThemeMode, 'dark');
    await backup.restore({
      'healthRecords': [weight('same', 4).toJson(), weight('lost', 3).toJson()],
      'settings': {SettingsRepository.keyThemeMode: 'light', 'currency': 'USD'},
    });
    expect((await health.getById('same'))!.value, 5);
    expect((await health.getById('lost'))!.value, 3);
    expect(await settings.get(SettingsRepository.keyThemeMode), 'dark');
    expect(await settings.get('currency'), 'USD');
  });

  test('旧版 v1 备份仍可恢复（新集合缺失跳过）', () async {
    final payload = <String, dynamic>{
      'format': AppInfo.backupFormat,
      'version': 1,
      'pets': const [],
      'healthRecords': const [],
      'moments': const [],
      'expenses': const [],
      'dietProfiles': const [],
      'mealPlans': const [],
      'settings': <String, String>{SettingsRepository.keyOnboarded: 'true'},
      'images': const <String, dynamic>{},
    };
    expect(backup.validate(payload), isNull);
    await backup.restore(payload, overwrite: true);
    expect(await settings.getBool(SettingsRepository.keyOnboarded), isTrue);
  });

  test('原生安卓版备份：喂食计划字段在外层也能读到', () {
    final plan = MealPlan.fromJson({
      'id': 'm1',
      'petId': 'p1',
      'date': '2026-12-25T00:00:00.000',
      'source': 'manual',
      'totalKcal': 240,
      'advice': '少量多餐',
      'repeatWeekly': true,
      'createdAt': '2026-12-25T00:00:00.000',
    });
    expect(plan.totalKcal, 240);
    expect(plan.advice, '少量多餐');
    expect(plan.repeatWeekly, isTrue);
  });

  test('validate：格式错/版本过新报错', () {
    expect(
        backup.validate({
          'format': 'other',
          'version': 1,
        }),
        contains('不是有效'));
    expect(
        backup.validate({
          'format': AppInfo.backupFormat,
          'version': AppInfo.backupVersion + 1,
        }),
        contains('升级'));
  });
}
