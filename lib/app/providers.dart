import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:home_widget/home_widget.dart';
import 'package:uuid/uuid.dart';

import '../core/ai/ai_client.dart';
import '../core/cloud/cb_client.dart';
import '../core/cloud/cb_space_sync.dart';
import '../core/notifications/notification_service.dart';
import '../core/ai/ai_config.dart';
import '../core/ai/ai_service.dart';
import '../data/db/app_database.dart';
import '../data/repositories/backup_service.dart';
import '../data/repositories/diet_repository.dart';
import '../data/repositories/expense_repository.dart';
import '../data/repositories/health_record_repository.dart';
import '../data/repositories/medication_repository.dart';
import '../data/repositories/moment_repository.dart';
import '../data/repositories/pet_repository.dart';
import '../core/cloud/space_sync.dart';
import '../data/repositories/chat_session_repository.dart';
import '../domain/models/chat_session.dart';
import '../data/repositories/cloud_space_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../domain/models/cloud_space.dart';
import '../domain/models/daily_care.dart';
import '../domain/models/diet_profile.dart';
import '../domain/models/expense.dart';
import '../domain/models/health_record.dart';
import '../domain/models/meal_plan.dart';
import '../domain/models/medication.dart';
import '../domain/models/moment.dart';
import '../domain/models/pet.dart';
import '../domain/services/care_alerts.dart';
import '../domain/services/care_reminders.dart';
import '../domain/services/health_calculator.dart';
import '../shared/widgets/common.dart';
import 'app_settings.dart';

export '../domain/models/daily_care.dart';

final dbProvider = Provider<AppDatabase>((ref) => AppDatabase());

final petRepoProvider =
    Provider<PetRepository>((ref) => PetRepository(ref.read(dbProvider)));
final healthRepoProvider = Provider<HealthRecordRepository>(
    (ref) => HealthRecordRepository(ref.read(dbProvider)));
final momentRepoProvider = Provider<MomentRepository>(
    (ref) => MomentRepository(ref.read(dbProvider)));
final expenseRepoProvider = Provider<ExpenseRepository>(
    (ref) => ExpenseRepository(ref.read(dbProvider)));
final dietRepoProvider =
    Provider<DietRepository>((ref) => DietRepository(ref.read(dbProvider)));
final settingsRepoProvider = Provider<SettingsRepository>(
    (ref) => SettingsRepository(ref.read(dbProvider)));

final cloudSpaceRepoProvider = Provider<CloudSpaceRepository>(
    (ref) => CloudSpaceRepository(ref.read(dbProvider)));

final chatSessionRepoProvider = Provider<ChatSessionRepository>(
    (ref) => ChatSessionRepository(ref.read(dbProvider)));

final chatSessionsProvider = StreamProvider<List<ChatSession>>(
    (ref) => ref.watch(chatSessionRepoProvider).watchAll());

final cloudSpacesProvider = StreamProvider<List<CloudSpace>>(
    (ref) => ref.watch(cloudSpaceRepoProvider).watchAll());

final spaceSyncProvider = Provider<SpaceSync>(
    (ref) => SpaceSync(ref.read(dbProvider), ref.read(cloudSpaceRepoProvider)));

// ---------- CloudBase 云服务（登录 + 云端家庭同步） ----------

/// CloudBase HTTP 客户端（单例：token 会话在实例内维护）。
final cbClientProvider = Provider<CbClient>((ref) {
  final client = CbClient();
  // 冷启动恢复上次会话（失败静默——未登录状态）。
  // 只是"点火"：真正等恢复完成由 ensureSession()/restoreOnce() 兜住，
  // 避免恢复还没跑完就先匿名登录、把已登录的账号顶掉。
  client.restoreOnce();
  return client;
});

/// CloudBase 登录态（惰性：首次 watch 会等冷启动会话恢复完成）。
final cbAuthStateProvider = FutureProvider<bool>((ref) async {
  final cb = ref.read(cbClientProvider);
  await cb.restoreOnce();
  return cb.isLoggedIn;
});

/// CloudBase 云端家庭同步引擎。
final cbSpaceSyncProvider = Provider<CbSpaceSync>((ref) => CbSpaceSync(
      ref.read(dbProvider),
      ref.read(cloudSpaceRepoProvider),
      ref.read(cbClientProvider),
    ));

/// 统一的同步入口：CloudBase 家庭走云端引擎，TOS 旧空间走原引擎。
/// （按 endpoint 字段分流：'cloudbase' = 新链路。）
Future<void> syncSpace(WidgetRef ref, CloudSpace space) async {
  if (space.endpoint == 'cloudbase') {
    await ref.read(cbSpaceSyncProvider).sync(space);
  } else {
    await ref.read(spaceSyncProvider).sync(space);
  }
}

/// 某宠物的云空间角色（null = 未开启共享）。
String? cloudRoleOf(WidgetRef ref, String? petId) {
  if (petId == null) return null;
  final spaces = ref.watch(cloudSpacesProvider).valueOrNull ?? const <CloudSpace>[];
  for (final s in spaces) {
    if (s.petId == petId) return s.role;
  }
  return null;
}

/// 该宠物是否为「共享只读」（查看者），写操作前统一拦截。
bool cloudReadOnly(WidgetRef ref, String? petId) =>
    cloudRoleOf(ref, petId) == 'view';

/// 该宠物若开启了云空间，保存后自动同步（有修改才推，静默失败）。
Future<void> autoPushIfNeeded(WidgetRef ref, String? petId) async {
  if (petId == null) return;
  final spaces = ref.read(cloudSpacesProvider).valueOrNull ?? const [];
  for (final s in spaces) {
    final cbSpace = s.endpoint == 'cloudbase';
    if (s.petId == petId && s.canWrite && (cbSpace || s.hasCredentials)) {
      try {
        await syncSpace(ref, s);
      } catch (_) {}
    }
  }
}

/// 写操作前的统一入口：共享只读（查看角色）→ 提示并返回 false。
///
/// 只查本机角色，不等网络：保存先落本地，随后在后台同步合并
/// （逐条按更新时间取新，推送有版本校验），弱网下点保存不会卡住。
Future<bool> ensureWritable(
    WidgetRef ref, BuildContext context, String? petId) async {
  if (petId == null || petId.isEmpty) return true;
  final read = ref.read;
  final space = await read(cloudSpaceRepoProvider).getByPet(petId);
  if (space == null) return true; // 未开启共享，本地随意写
  if (!space.canWrite) {
    if (context.mounted) {
      showAutoToast(context, '该宠物为共享只读（查看权限），不能修改');
    }
    return false;
  }
  scheduleAutoSync(read, petId);
  return true;
}

// ---------- 家庭身份与自动同步 ----------

/// 本机身份（deviceId + 昵称），存 settings 表；首次用时自动生成。
Future<({String id, String name})> ensureIdentity(
  ProviderReader read, {
  String? wantName,
}) async {
  final repo = read(settingsRepoProvider);
  const key = 'deviceIdentity';
  final json = await repo.getJson(key);
  var id = json?['id'] as String? ?? '';
  var name = json?['name'] as String? ?? '';
  if (id.isEmpty) id = const Uuid().v4();
  if (wantName != null && wantName.trim().isNotEmpty) {
    name = wantName.trim();
  }
  await repo.setJson(key, {'id': id, 'name': name});
  return (id: id, name: name);
}

/// 自动同步调度：写入后防抖 [delay] 推拉一次（仅该宠物有家庭且可写时）。
Future<void> scheduleAutoSync(
  ProviderReader read,
  String petId, {
  Duration delay = const Duration(seconds: 6),
}) async {
  _autoSyncDebounce[petId]?.cancel();
  _autoSyncDebounce[petId] = Timer(delay, () async {
    _autoSyncDebounce.remove(petId);
    try {
      final spaces = await read(cloudSpaceRepoProvider).getAll();
      final space = spaces.where((s) => s.petId == petId).firstOrNull;
      if (space == null || !space.canWrite) return;
      if (space.endpoint != 'cloudbase' && !space.hasCredentials) return;
      if (!await hasLocalChanges(read(dbProvider), petId,
          space.lastSyncAt ?? DateTime(2000))) {
        return;
      }
      if (space.endpoint == 'cloudbase') {
        await read(cbSpaceSyncProvider).sync(space);
      } else {
        await read(spaceSyncProvider).sync(space);
      }
    } catch (_) {}
  });
}

final _autoSyncDebounce = <String, Timer>{};

// ---------- 用药计划 ----------

final medicationRepoProvider = Provider<MedicationRepository>(
    (ref) => MedicationRepository(
          ref.read(dbProvider),
          // 已服的时段今天不再提醒；取消打卡则补回。
          onLogsChanged: () =>
              rescheduleMedicationReminders(ref.read).ignore(),
        ));

/// 当前宠物的用药计划流。
final medicationPlansProvider =
    StreamProvider.family<List<MedicationPlan>, String>((ref, petId) {
  return ref.read(medicationRepoProvider).watchByPet(petId);
});

/// 今日打卡状态（计划变更时刷新）。
final medLogsProvider =
    FutureProvider.family<Map<String, Set<int>>, String>((ref, petId) {
  ref.watch(medicationPlansProvider(petId));
  return ref.read(medicationRepoProvider).todayLogs(petId);
});

/// 按当前数据重排全部提醒（到期、用药、每日摘要）。
///
/// 系统通知只能预排有限天数，所以每次启动、跨天回到前台、家庭同步后都要续排，
/// 否则几天不改数据提醒就断了。
Future<void> rescheduleAllReminders(ProviderReader read) async {
  final settings =
      await AppSettingsController(read(settingsRepoProvider)).load();
  for (final pet in await read(petRepoProvider).getAll()) {
    try {
      await NotificationService.syncPetReminders(
        pet,
        await read(healthRepoProvider).getByPet(pet.id),
        enabled: settings.reminderEnabled,
        daysBefore: settings.reminderDaysBefore,
      );
    } catch (_) {} // 单只宠物失败不影响其他提醒
  }
  // 系统强行停止 APP 会清掉闹钟但留下记录，所以这里要全部重新登记。
  await rescheduleCareReminders(read, rearm: true);
  await rescheduleDailyDigest(read);
}

Future<void> _careRescheduling = Future<void>.value();

/// 喂食、喝水、用药提醒（未来 7 天）与异常预警。数据变化后调用。
/// 排队执行：两次重排交错会留下重复通知。
Future<void> rescheduleCareReminders(ProviderReader read,
        {bool rearm = false}) =>
    _careRescheduling = _careRescheduling
        .catchError((_) {})
        .then((_) => _rescheduleCare(read, rearm: rearm));

/// 用药计划或打卡变化后调用。
Future<void> rescheduleMedicationReminders(ProviderReader read) =>
    rescheduleCareReminders(read);

Future<void> _rescheduleCare(ProviderReader read, {required bool rearm}) async {
  final settings =
      await AppSettingsController(read(settingsRepoProvider)).load();
  if (!settings.reminderEnabled) {
    await NotificationService.applyCareReminders(const [], const {});
    return;
  }
  if (!await NotificationService.isPermissionGranted()) return;
  final now = DateTime.now();
  final reminders = <CareReminder>[];
  final doneIds = <int>{};
  final alerts = <(Pet, CareAlert)>[];
  for (final pet in await read(petRepoProvider).getAll()) {
    if (pet.isDeleted) continue;
    final data = await _loadCareData(read, pet);
    final space = await read(cloudSpaceRepoProvider).getByPet(pet.id);
    final canRecord = space?.canWrite ?? true;
    final plan = planCareReminders(
      pet: pet,
      now: now,
      // 只读家人不负责喂，也没法打卡。
      meals: settings.mealReminderEnabled && canRecord,
      water: settings.waterReminderEnabled && canRecord,
      canRecord: canRecord,
      mealPlans: data.mealPlans,
      records: data.records,
      careOf: data.careOf,
      medications: data.medications,
      takenToday: await read(medicationRepoProvider).todayLogs(pet.id),
    );
    reminders.addAll(plan.reminders);
    doneIds.addAll(plan.doneIds);
    if (settings.careAlertEnabled) {
      alerts.addAll([for (final a in data.alerts(now)) (pet, a)]);
    }
  }
  // 安卓每个 APP 最多约 500 个闹钟，优先保证最近的。
  reminders.sort((a, b) => a.when.compareTo(b.when));
  await NotificationService.applyCareReminders(
    reminders.take(400).toList(),
    doneIds,
    rearm: rearm,
  );
  await _notifyCareAlerts(read, alerts, now);
}

/// 发出新的异常预警。同一件事只提醒一次；夜里发现的等到早上 9 点。
Future<void> _notifyCareAlerts(
    ProviderReader read, List<(Pet, CareAlert)> alerts, DateTime now) async {
  const storageKey = 'careAlertsSent';
  final repo = read(settingsRepoProvider);
  final before = await repo.getJson(storageKey) ?? const <String, dynamic>{};
  final sent = {...before};
  final active = {
    for (final (pet, a) in alerts)
      if (a.notify) a.key: (pet, a),
  };
  bool recent(String key) {
    final at = DateTime.tryParse('${sent[key]}');
    return at != null && now.difference(at) < const Duration(days: 7);
  }

  for (final key in before.keys) {
    if (active.containsKey(key)) continue;
    // 数据已恢复或改正：撤掉还没看的那条。
    await NotificationService.cancelById(careNotifyId(key));
    if (!recent(key)) sent.remove(key);
  }
  for (final MapEntry(:key, value: (pet, a)) in active.entries) {
    // 食量一直偏低时每周再提醒一次；体重预警跟着称重记录走，不重复。
    if (sent.containsKey(key) &&
        (a.kind != CareAlertKind.appetite || recent(key))) {
      continue;
    }
    await NotificationService.showCareAlert(
      careNotifyId(key),
      '${pet.name}：${a.title}',
      a.message,
      payload: a.route,
      at: careAlertTime(now),
    );
    sent[key] = now.toIso8601String();
  }
  if (sent.length != before.length ||
      sent.entries.any((e) => before[e.key] != e.value)) {
    await repo.setJson(storageKey, sent);
  }
}

typedef _CareData = ({
  List<HealthRecord> records,
  List<MealPlan> mealPlans,
  List<MedicationPlan> medications,
  DailyCareDay? Function(DateTime day) careOf,
  List<CareAlert> Function(DateTime now) alerts,
});

/// 直接读库而不是读界面状态：后台处理通知按钮时没有界面。
Future<_CareData> _loadCareData(ProviderReader read, Pet pet) async {
  final records = await read(healthRepoProvider).getByPet(pet.id);
  final mealPlans =
      await read(dietRepoProvider).watchPlansByPet(pet.id).first;
  final medRepo = read(medicationRepoProvider);
  final medications = await medRepo.getByPet(pet.id);
  final now = DateTime.now();
  final takenYesterday = await medRepo.logsOn(
      pet.id, DateTime(now.year, now.month, now.day - 1));
  final care = DailyCareNotifier._parse(
      await read(settingsRepoProvider).getJson(DailyCareNotifier.storageKey) ??
          const {});
  DailyCareDay? careOf(DateTime day) =>
      care[DailyCareNotifier.entryKey(pet.id, day)];
  return (
    records: records,
    mealPlans: mealPlans,
    medications: medications,
    careOf: careOf,
    alerts: (DateTime now) => buildCareAlerts(
          pet: pet,
          now: now,
          records: records,
          mealPlans: mealPlans,
          careOf: careOf,
          medications: medications,
          takenYesterday: takenYesterday,
        ),
  );
}

/// 某宠物当前的异常预警（首页横幅用），数据变化时自动更新。
final careAlertsProvider =
    FutureProvider.family<List<CareAlert>, String>((ref, petId) async {
  ref.watch(healthRecordsProvider(petId));
  ref.watch(medicationPlansProvider(petId));
  ref.watch(dailyCareProvider);
  final enabled =
      ref.watch(appSettingsProvider.select((s) => s.careAlertEnabled));
  final pet = await ref.read(petRepoProvider).getById(petId);
  if (pet == null || !enabled) return const [];
  return (await _loadCareData(ref.read, pet)).alerts(DateTime.now());
});

/// 家庭同步状态（首页小点用）。
enum FamilySyncStatus { none, synced, dirty }

/// 每 5 秒重算一次当前宠物的家庭同步状态：
/// 有家庭且本地有未推送修改 = dirty；有家庭已同步 = synced。
final familySyncStatusProvider =
    StreamProvider.autoDispose<FamilySyncStatus>((ref) async* {
  yield FamilySyncStatus.none;
  while (true) {
    await Future<void>.delayed(const Duration(seconds: 5));
    try {
      final pet = ref.read(currentPetProvider);
      if (pet == null) {
        yield FamilySyncStatus.none;
        continue;
      }
      final spaces = await ref.read(cloudSpaceRepoProvider).getAll();
      final space =
          spaces.where((s) => s.petId == pet.id).firstOrNull;
      if (space == null) {
        yield FamilySyncStatus.none;
        continue;
      }
      final dirty = await hasLocalChanges(
          ref.read(dbProvider), pet.id, space.lastSyncAt ?? DateTime(2000));
      yield dirty ? FamilySyncStatus.dirty : FamilySyncStatus.synced;
    } catch (_) {
      yield FamilySyncStatus.none;
    }
  }
});

/// 全部家庭同步（启动/回到前台用）：静默，失败不打扰。
Future<void> syncAllSpaces(ProviderReader read) async {
  try {
    final spaces = await read(cloudSpaceRepoProvider).getAll();
    for (final s in spaces) {
      try {
        if (s.endpoint == 'cloudbase') {
          await read(cbSpaceSyncProvider).sync(s);
        } else {
          await read(spaceSyncProvider).sync(s);
        }
      } catch (_) {}
    }
  } catch (_) {}
}

/// 手动同步的忙碌状态（SyncButton 用）。
final syncBusyProvider = StateProvider<bool>((ref) => false);

/// 手动同步当前宠物：无空间提示、有空间则「拉取 + 有修改才推」。
Future<void> manualSyncCurrentPet(WidgetRef ref, BuildContext context) async {
  final pet = ref.read(currentPetProvider);
  if (pet == null) {
    showAutoToast(context, '请先添加宠物');
    return;
  }
  final spaces = ref.read(cloudSpacesProvider).valueOrNull ?? const [];
  CloudSpace? space;
  for (final s in spaces) {
    if (s.petId == pet.id) space = s;
  }
  if (space == null) {
    showAutoToast(context, '该宠物未开启云空间（设置 → 云空间）');
    return;
  }
  ref.read(syncBusyProvider.notifier).state = true;
  try {
    final outcome = space.endpoint == 'cloudbase'
        ? await ref.read(cbSpaceSyncProvider).sync(space)
        : await ref.read(spaceSyncProvider).sync(space);
    if (!context.mounted) return;
    HapticFeedback.mediumImpact();
    showAutoToast(context, switch (outcome) {
      SyncOutcome.pushed => '已同步并推送最新修改 ✅',
      SyncOutcome.pulled => '已拉取最新数据（本地无修改）',
      SyncOutcome.upToDate => '已是最新，无修改不同步',
    });
  } catch (e) {
    if (context.mounted) showAutoToast(context, '同步失败：$e');
  } finally {
    ref.read(syncBusyProvider.notifier).state = false;
  }
}

final backupServiceProvider = Provider<BackupService>((ref) => BackupService(
      ref.read(dbProvider),
      ref.read(petRepoProvider),
      ref.read(healthRepoProvider),
      ref.read(momentRepoProvider),
      ref.read(expenseRepoProvider),
      ref.read(dietRepoProvider),
      ref.read(settingsRepoProvider),
      ref.read(medicationRepoProvider),
      ref.read(chatSessionRepoProvider),
    ));

// ---------- 设置 ----------

final appSettingsProvider =
    StateNotifierProvider<AppSettingsNotifier, AppSettings>(
        (ref) => AppSettingsNotifier(ref.read(settingsRepoProvider)));

class AppSettingsNotifier extends StateNotifier<AppSettings> {
  AppSettingsNotifier(this._repo) : super(AppSettings()) {
    _load();
  }

  final SettingsRepository _repo;

  Future<void> _load() async {
    state = await AppSettingsController(_repo).load();
  }

  Future<void> update(AppSettings settings) async {
    state = settings;
    await AppSettingsController(_repo).save(settings);
  }
}

/// 兼容 Ref/WidgetRef 的读取器。
typedef ProviderReader = T Function<T>(ProviderListenable<T> provider);

/// 按当前设置与全部宠物数据，重排「每日提醒摘要」通知。
Future<void> rescheduleDailyDigest(ProviderReader read) async {
  // 直接从 repo 读设置真值：启动时 provider 状态可能尚未加载完成，
  // 用默认值重排会覆盖用户的选择（如关掉的摘要被重新打开）。
  final settings = await AppSettingsController(read(settingsRepoProvider))
      .load();
  if (!settings.reminderEnabled || !settings.dailyDigestEnabled) {
    await NotificationService.syncDailyDigest(
        enabled: false, hour: 9, title: '', body: '');
    return;
  }
  final pets = await read(petRepoProvider).getAll();
  final map = <Pet, List<HealthRecord>>{};
  for (final p in pets.where((p) => !p.isDeleted)) {
    map[p] = await read(healthRepoProvider).getByPet(p.id);
  }
  final (title, body) = dailyDigestText(map);
  await NotificationService.syncDailyDigest(
    enabled: true,
    hour: settings.dailyDigestHour,
    title: title,
    body: body,
  );
  // 桌面小组件同步显示同一份摘要（失败静默）。
  try {
    await HomeWidget.saveWidgetData<String>('title', title);
    final lines = body
        .replaceAll('；', '\n')
        .split('\n')
        .where((x) => x.trim().isNotEmpty)
        .take(3)
        .toList();
    await HomeWidget.saveWidgetData<String>('line1',
        lines.isNotEmpty ? lines[0] : '');
    await HomeWidget.saveWidgetData<String>(
        'line2', lines.length > 1 ? lines[1] : '');
    await HomeWidget.saveWidgetData<String>(
        'line3', lines.length > 2 ? lines[2] : '');
    await HomeWidget.updateWidget(
      androidName: 'HomeWidgetProvider',
      qualifiedAndroidName: 'com.chongji.chongji.HomeWidgetProvider',
    );
  } catch (_) {}
}

// ---------- 宠物 ----------

/// 全部宠物（未删除）。
final petsProvider = StreamProvider<List<Pet>>((ref) {
  return ref.watch(petRepoProvider).watchAll().map(
      (pets) => pets.where((p) => !p.isDeleted).toList());
});

/// 当前选中宠物 id（持久化保存用户选择）。
final currentPetIdProvider = StateNotifierProvider<CurrentPetNotifier, String?>(
    (ref) => CurrentPetNotifier(ref.read(settingsRepoProvider)));

class CurrentPetNotifier extends StateNotifier<String?> {
  CurrentPetNotifier(this._repo) : super(null) {
    _load();
  }

  final SettingsRepository _repo;

  Future<void> _load() async {
    final saved = await _repo.get(SettingsRepository.keyCurrentPetId);
    if (saved != null) state = saved;
  }

  void select(String id) {
    state = id;
    _repo.set(SettingsRepository.keyCurrentPetId, id);
  }
}

/// 当前宠物对象：优先用户选择；选中宠物被删除/为空时回退到第一只。
final currentPetProvider = Provider<Pet?>((ref) {
  final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
  final id = ref.watch(currentPetIdProvider);
  for (final p in pets) {
    if (p.id == id) return p;
  }
  return pets.isEmpty ? null : pets.first;
});

/// 某宠物的健康记录流。
final healthRecordsProvider =
    StreamProvider.family<List<HealthRecord>, String>((ref, petId) {
  return ref.watch(healthRepoProvider).watchByPet(petId);
});

/// 当前宠物的健康记录。
final currentPetRecordsProvider = Provider<List<HealthRecord>>((ref) {
  final pet = ref.watch(currentPetProvider);
  if (pet == null) return const <HealthRecord>[];
  return ref.watch(healthRecordsProvider(pet.id)).valueOrNull ??
      const <HealthRecord>[];
});

/// 全部宠物的时刻（时间线页）。
final allMomentsProvider = StreamProvider<List<Moment>>((ref) {
  return ref.watch(momentRepoProvider).watchAll();
});

/// 某宠物的时刻。
final momentsProvider = StreamProvider.family<List<Moment>, String>(
    (ref, petId) {
  return ref.watch(momentRepoProvider).watchByPet(petId);
});

/// 全部消费。
final expensesProvider = StreamProvider<List<Expense>>((ref) {
  return ref.watch(expenseRepoProvider).watchAll();
});

/// 当前宠物的饮食偏好。
final dietProfileProvider =
    StreamProvider.family<DietProfile?, String>((ref, petId) {
  return ref.watch(dietRepoProvider).watchProfile(petId);
});

// ---------- AI ----------

final aiConfigProvider = StateNotifierProvider<AiConfigNotifier, AiConfig>(
    (ref) => AiConfigNotifier(ref.read(settingsRepoProvider)));

class AiConfigNotifier extends StateNotifier<AiConfig> {
  AiConfigNotifier(this._repo) : super(AiConfig()) {
    _load();
  }

  final SettingsRepository _repo;
  final FlutterSecureStorage _secure = const FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true));

  static const String _keyApiKey = 'chongji.ai.apiKey';

  Future<void> _load() async {
    final json = await _repo.getJson(SettingsRepository.keyAiConfig);
    var config = json == null ? AiConfig() : AiConfig.fromJson(json);

    // 密钥只在安全存储（钥匙串/Keystore），设置表不落明文。
    var key = await _secure.read(key: _keyApiKey);
    if ((key == null || key.isEmpty) && config.apiKey.trim().isNotEmpty) {
      key = config.apiKey;
      await _secure.write(key: _keyApiKey, value: key);
    }
    if (config.apiKey.isNotEmpty) {
      await _repo.setJson(SettingsRepository.keyAiConfig,
          {...config.toJson(), 'apiKey': ''});
    }
    state = AiConfig(
      enabled: config.enabled,
      provider: config.provider,
      baseUrl: config.baseUrl,
      apiKey: key ?? '',
      model: config.model,
      temperature: config.temperature,
    );
  }

  Future<void> save(AiConfig config) async {
    state = config;
    await _secure.write(key: _keyApiKey, value: config.apiKey);
    await _repo.setJson(SettingsRepository.keyAiConfig,
        {...config.toJson(), 'apiKey': ''});
  }
}

final aiClientProvider = Provider<AiClient>((ref) {
  final config = ref.watch(aiConfigProvider);
  return AiClient(config);
});

/// AI 服务门面（依赖 client，配置保存后立即生效；此前用 read 导致改配置要重启）。
final aiServiceProvider =
    Provider<AiService>((ref) => AiService(ref.watch(aiClientProvider)));

// ---------- 其他 ----------

/// 上次备份时间。
final lastBackupAtProvider = FutureProvider<DateTime?>((ref) async {
  final v = await ref
      .watch(settingsRepoProvider)
      .get(SettingsRepository.keyLastBackupAt);
  return v == null ? null : DateTime.tryParse(v);
});

// ---------- 每日照护打卡（喂食 / 饮水）与月度消费预算 ----------

final dailyCareProvider =
    StateNotifierProvider<DailyCareNotifier, Map<String, DailyCareDay>>(
  (ref) => DailyCareNotifier(
    ref.read(settingsRepoProvider),
    ref.read(cloudSpaceRepoProvider),
  ),
);

class DailyCareNotifier extends StateNotifier<Map<String, DailyCareDay>> {
  DailyCareNotifier(this._repo, [this._spaceRepo]) : super(const {}) {
    _sub = _repo.watchJson(storageKey).listen(_applyRawJson);
    _load();
  }

  static const storageKey = 'dailyCareLogs';
  final SettingsRepository _repo;
  final CloudSpaceRepository? _spaceRepo;
  StreamSubscription<Map<String, dynamic>?>? _sub;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  static String dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String entryKey(String petId, [DateTime? date]) =>
      '$petId|${dateKey(date ?? DateTime.now())}';

  DailyCareDay ofPet(String petId, [DateTime? date]) =>
      state[entryKey(petId, date)] ?? const DailyCareDay();

  void _applyRawJson(Map<String, dynamic>? json) {
    if (json == null || !mounted) return;
    state = _parse(json);
  }

  static Map<String, DailyCareDay> _parse(Map<String, dynamic> json) => {
        for (final e in json.entries)
          if (e.value is Map)
            e.key: DailyCareDay.fromJson(
                Map<String, dynamic>.from(e.value as Map)),
      };

  Future<void> _load() async {
    final json = await _repo.getJson(storageKey);
    _applyRawJson(json);
  }

  Future<String> _resolveActor(String petId) async {
    try {
      final space = await _spaceRepo?.getByPet(petId);
      if (space != null && space.memberName.trim().isNotEmpty) {
        return space.memberName.trim();
      }
    } catch (_) {}
    try {
      final idJson = await _repo.getJson('deviceIdentity');
      final name = (idJson?['name'] as String?)?.trim() ?? '';
      if (name.isNotEmpty) return name;
    } catch (_) {}
    return '';
  }

  static String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> toggleMeal(String petId, int mealIndex, [DateTime? date]) =>
      _mutate(petId, date, (cur, actor, now) {
        if (!cur.checkedMeals.contains(mealIndex)) {
          return _withMeal(cur, mealIndex, actor, now);
        }
        return cur.copyWith(
          checkedMeals: {...cur.checkedMeals}..remove(mealIndex),
          mealNotes: {...cur.mealNotes}..remove(mealIndex),
          leftovers: {...cur.leftovers}..remove(mealIndex),
        );
      });

  /// 记为已喂（重复调用不会撤销，通知按钮用）。[leftover] = 没吃完。
  Future<void> checkMeal(String petId, int mealIndex,
          {DateTime? date, bool leftover = false}) =>
      _mutate(petId, date, (cur, actor, now) {
        if (cur.checkedMeals.contains(mealIndex) && !leftover) return cur;
        return _withMeal(cur, mealIndex, actor, now, leftover: leftover);
      });

  static DailyCareDay _withMeal(
      DailyCareDay cur, int mealIndex, String actor, DateTime now,
      {bool leftover = false}) {
    final note = [
      if (actor.isNotEmpty) actor,
      _hhmm(now),
      if (leftover) '没吃完',
    ].join(' ');
    return cur.copyWith(
      checkedMeals: {...cur.checkedMeals, mealIndex},
      mealNotes: {...cur.mealNotes, mealIndex: note},
      leftovers: leftover ? {...cur.leftovers, mealIndex} : cur.leftovers,
    );
  }

  Future<void> addWater(String petId, int deltaMl, [DateTime? date]) =>
      _mutate(
          petId,
          date,
          (cur, _, _) => cur.copyWith(
              waterMl: (cur.waterMl + deltaMl).clamp(0, 10000)));

  Future<void> resetWater(String petId, [DateTime? date]) =>
      _mutate(petId, date, (cur, _, _) => cur.copyWith(waterMl: 0));

  Future<void> _tail = Future<void>.value();

  /// 逐个执行，且每次都以库内最新内容为底：通知按钮可能在后台写过库，
  /// 拿内存里的旧状态整份写回会把那次记录抹掉。
  Future<void> _mutate(
    String petId,
    DateTime? date,
    DailyCareDay Function(DailyCareDay cur, String actor, DateTime now) change,
  ) {
    final run = _tail.then((_) async {
      final now = DateTime.now();
      final actor = await _resolveActor(petId);
      final all = _parse(await _repo.getJson(storageKey) ?? const {});
      final key = entryKey(petId, date);
      final cur = all[key] ?? const DailyCareDay();
      final next = change(cur, actor, now);
      if (identical(next, cur)) return;
      await _saveEntry(
          all, key, next.copyWith(updatedBy: actor, updatedAt: now));
    });
    _tail = run.catchError((_) {});
    return run;
  }

  Future<void> _saveEntry(
      Map<String, DailyCareDay> all, String key, DailyCareDay day) async {
    final cutoff = dateKey(DateTime.now().subtract(const Duration(days: 30)));
    final next = <String, DailyCareDay>{
      for (final e in all.entries)
        if (_extractDate(e.key).compareTo(cutoff) >= 0) e.key: e.value,
      key: day,
    };
    if (mounted) state = next;
    await _repo.setJson(storageKey, {
      for (final e in next.entries) e.key: e.value.toJson(),
    });
  }

  static String _extractDate(String entryKey) {
    final idx = entryKey.lastIndexOf('|');
    return idx < 0 ? '' : entryKey.substring(idx + 1);
  }
}

/// 月度消费预算（单位：分，null=未设置）。
final monthlyBudgetProvider =
    StateNotifierProvider<MonthlyBudgetNotifier, int?>(
  (ref) => MonthlyBudgetNotifier(ref.read(settingsRepoProvider)),
);

class MonthlyBudgetNotifier extends StateNotifier<int?> {
  MonthlyBudgetNotifier(this._repo) : super(null) {
    _load();
  }

  static const _key = 'monthlyBudgetCents';
  final SettingsRepository _repo;

  Future<void> _load() async {
    final v = await _repo.getInt(_key);
    if (!mounted) return;
    state = (v == null || v <= 0) ? null : v;
  }

  Future<void> setBudget(int? cents) async {
    final clean = (cents == null || cents <= 0) ? null : cents;
    state = clean;
    await _repo.set(_key, clean?.toString() ?? '');
  }
}
