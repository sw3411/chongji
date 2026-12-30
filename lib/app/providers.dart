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
import '../domain/models/diet_profile.dart';
import '../domain/models/expense.dart';
import '../domain/models/health_record.dart';
import '../domain/models/medication.dart';
import '../domain/models/moment.dart';
import '../domain/models/pet.dart';
import '../domain/services/health_calculator.dart';
import '../shared/widgets/common.dart';
import 'app_settings.dart';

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
  // 避免恢复还没跑完就先匿名登录、把手机号身份顶掉。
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
  await rescheduleMedicationReminders(read);
  await rescheduleDailyDigest(read);
}

Future<void> _medRescheduling = Future<void>.value();

/// 用药通知：活动计划未来 7 天 × 时段（08/14/20 点）。
/// 排队执行：连续打卡时两次重排交错会留下重复通知。
Future<void> rescheduleMedicationReminders(ProviderReader read) =>
    _medRescheduling = _medRescheduling
        .catchError((_) {})
        .then((_) => _rescheduleMedication(read));

Future<void> _rescheduleMedication(ProviderReader read) async {
  await NotificationService.cancelByPayloadPrefix('med:');
  final settings =
      await AppSettingsController(read(settingsRepoProvider)).load();
  if (!settings.reminderEnabled) return;
  if (!await NotificationService.isPermissionGranted()) return;
  const hours = {1: [8], 2: [8, 20], 3: [8, 14, 20]};
  final now = DateTime.now();
  final pets = await read(petRepoProvider).getAll();
  for (final pet in pets.where((p) => !p.isDeleted)) {
    final repo = read(medicationRepoProvider);
    final taken = await repo.todayLogs(pet.id);
    for (final plan in await repo.getByPet(pet.id)) {
      final slots = hours[plan.timesPerDay] ?? const [8];
      for (var slot = 0; slot < slots.length; slot++) {
        for (var d = 0; d < 7; d++) {
          final when =
              DateTime(now.year, now.month, now.day + d, slots[slot]);
          // 按每一天判断是否在疗程内：明天才开始的计划也要排上。
          if (when.isBefore(now) || !plan.covers(when)) continue;
          if (d == 0 && (taken[plan.id]?.contains(slot) ?? false)) continue;
          // id 由内容决定：重排后仍指向同一服，通知栏打卡不会误撤别的提醒。
          final nid =
              'med#${plan.id}#${when.toIso8601String()}'.hashCode;
          await NotificationService.scheduleAt(
            nid,
            '该给${pet.name}服药了 💊',
            '${plan.name}${plan.dose.isEmpty ? '' : ' ${plan.dose}'} · 今天第 ${slot + 1} 服',
            when,
            // 结构化 payload：action 点击直接打卡（planId:slot:notifyId）。
            payload: 'med:${plan.id}:$slot:$nid',
            showTakenAction: true,
          );
        }
      }
    }
  }
}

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

class DailyCareDay {
  const DailyCareDay({
    this.checkedMeals = const <int>{},
    this.waterMl = 0,
    this.mealNotes = const <int, String>{},
    this.updatedBy = '',
    this.updatedAt,
  });

  final Set<int> checkedMeals;
  final int waterMl;

  /// 每餐打卡留痕（如 `{0: '小王 08:15'}` 或 `{0: '08:15'}`）。
  final Map<int, String> mealNotes;

  /// 最近一次更新该日照护记录的家庭成员昵称。
  final String updatedBy;

  /// 最后修改时间（供家庭同步 LWW 合并与变更水位线判定）。
  final DateTime? updatedAt;

  String? mealNoteOf(int mealIndex) => mealNotes[mealIndex];

  DailyCareDay copyWith({
    Set<int>? checkedMeals,
    int? waterMl,
    Map<int, String>? mealNotes,
    String? updatedBy,
    DateTime? updatedAt,
  }) =>
      DailyCareDay(
        checkedMeals: checkedMeals ?? this.checkedMeals,
        waterMl: waterMl ?? this.waterMl,
        mealNotes: mealNotes ?? this.mealNotes,
        updatedBy: updatedBy ?? this.updatedBy,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'meals': checkedMeals.toList()..sort(),
        'waterMl': waterMl,
        if (mealNotes.isNotEmpty)
          'mealNotes': {
            for (final e in mealNotes.entries) '${e.key}': e.value,
          },
        if (updatedBy.isNotEmpty) 'updatedBy': updatedBy,
        if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      };

  factory DailyCareDay.fromJson(Map<String, dynamic> json) {
    final rawNotes = json['mealNotes'];
    final parsedNotes = <int, String>{};
    if (rawNotes is Map) {
      for (final e in rawNotes.entries) {
        final k = int.tryParse('${e.key}');
        final v = '${e.value}'.trim();
        if (k != null && v.isNotEmpty) parsedNotes[k] = v;
      }
    }
    return DailyCareDay(
      checkedMeals: {
        for (final v in (json['meals'] as List<dynamic>? ?? const []))
          if (v is num) v.toInt(),
      },
      waterMl: (json['waterMl'] as num?)?.toInt() ?? 0,
      mealNotes: parsedNotes,
      updatedBy: (json['updatedBy'] as String?)?.trim() ?? '',
      updatedAt: json['updatedAt'] is String
          ? DateTime.tryParse(json['updatedAt'] as String)
          : null,
    );
  }
}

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
    final map = <String, DailyCareDay>{};
    for (final e in json.entries) {
      if (e.value is Map<String, dynamic>) {
        map[e.key] = DailyCareDay.fromJson(e.value as Map<String, dynamic>);
      } else if (e.value is Map) {
        map[e.key] = DailyCareDay.fromJson(
          Map<String, dynamic>.from(e.value as Map),
        );
      }
    }
    state = map;
  }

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

  Future<void> toggleMeal(String petId, int mealIndex, [DateTime? date]) async {
    final now = DateTime.now();
    final actor = await _resolveActor(petId);
    final k = entryKey(petId, date);
    final cur = state[k] ?? const DailyCareDay();
    final nextMeals = {...cur.checkedMeals};
    final nextNotes = {...cur.mealNotes};
    if (nextMeals.add(mealIndex)) {
      final timeStr = _hhmm(now);
      nextNotes[mealIndex] = actor.isEmpty ? timeStr : '$actor $timeStr';
    } else {
      nextMeals.remove(mealIndex);
      nextNotes.remove(mealIndex);
    }
    await _saveEntry(
      k,
      cur.copyWith(
        checkedMeals: nextMeals,
        mealNotes: nextNotes,
        updatedBy: actor,
        updatedAt: now,
      ),
    );
  }

  Future<void> addWater(String petId, int deltaMl, [DateTime? date]) async {
    final now = DateTime.now();
    final actor = await _resolveActor(petId);
    final k = entryKey(petId, date);
    final cur = state[k] ?? const DailyCareDay();
    final nextWater = (cur.waterMl + deltaMl).clamp(0, 10000);
    await _saveEntry(
      k,
      cur.copyWith(
        waterMl: nextWater,
        updatedBy: actor,
        updatedAt: now,
      ),
    );
  }

  Future<void> resetWater(String petId, [DateTime? date]) async {
    final now = DateTime.now();
    final actor = await _resolveActor(petId);
    final k = entryKey(petId, date);
    final cur = state[k] ?? const DailyCareDay();
    await _saveEntry(
      k,
      cur.copyWith(
        waterMl: 0,
        updatedBy: actor,
        updatedAt: now,
      ),
    );
  }

  Future<void> _saveEntry(String key, DailyCareDay day) async {
    final cutoff = dateKey(DateTime.now().subtract(const Duration(days: 30)));
    final next = <String, DailyCareDay>{
      for (final e in state.entries)
        if (_extractDate(e.key).compareTo(cutoff) >= 0) e.key: e.value,
      key: day,
    };
    state = next;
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
