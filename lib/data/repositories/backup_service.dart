import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../core/constants/app_info.dart';
import '../../core/utils/image_dir.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/diet_profile.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/medication.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../db/app_database.dart';
import 'chat_session_repository.dart';
import 'diet_repository.dart';
import 'expense_repository.dart';
import 'health_record_repository.dart';
import 'medication_repository.dart';
import 'moment_repository.dart';
import 'pet_repository.dart';
import 'settings_repository.dart';

/// 备份恢复：单文件 JSON（含图片 base64），恢复前自动写回滚备份。
///
/// 覆盖范围（v2）：宠物/健康记录/时刻/账本/饮食偏好/喂食计划 +
/// 用药计划与打卡 + AI 会话 + 设置（剔除设备本地敏感键）+ 图片。
/// **不包含**：AI API Key（在系统钥匙串）、家庭密码本机记忆、家庭云绑定
/// 与 dataKey（换机后需用配对码重新加入家庭）、设备身份。
class BackupService {
  BackupService(
    this._db,
    this._pets,
    this._health,
    this._moments,
    this._expenses,
    this._diet,
    this._settings,
    this._medication,
    this._chat,
  );

  final AppDatabase _db;
  final PetRepository _pets;
  final HealthRecordRepository _health;
  final MomentRepository _moments;
  final ExpenseRepository _expenses;
  final DietRepository _diet;
  final SettingsRepository _settings;
  final MedicationRepository _medication;
  final ChatSessionRepository _chat;

  /// 设备本地敏感键：**既不导出也不导入**。
  /// - `familyPass`：家庭密码本机记忆（导出会把家庭密码写进可外发 JSON）
  /// - `deviceIdentity`：设备身份（跨设备恢复后两台机同 id，家庭成员去重/
  ///   删除对齐会错乱）
  /// AI API Key 本身不在 settings 里（只存钥匙串），无需处理。
  static const sensitiveSettingKeys = <String>{
    'familyPass',
    'deviceIdentity',
  };

  /// 校验备份文件。返回错误信息，合法返回 null。
  String? validate(Map<String, dynamic> data) {
    final format = data['format'] as String?;
    if (format != AppInfo.backupFormat) return '不是有效的宠迹备份文件';
    final version = data['version'] as int? ?? 0;
    if (version > AppInfo.backupVersion) return '备份来自更新的版本，请先升级 App';
    return null;
  }

  /// 组装完整备份 payload（导出与「恢复前回滚备份」共用；单测直接调用）。
  Future<Map<String, dynamic>> buildPayload() async {
    final petRows = await _db.select(_db.pets).get();
    final healthRows = await _db.select(_db.healthRecords).get();
    final momentRows = await _db.select(_db.moments).get();
    final expenseRows = await _db.select(_db.expenses).get();
    final dietRows = await _db.select(_db.dietProfiles).get();
    final planRows = await _db.select(_db.mealPlans).get();
    final medPlanRows = await _db.select(_db.medicationPlans).get();
    final medLogRows = await _db.select(_db.medicationLogs).get();
    final chatRows = await _db.select(_db.chatSessions).get();

    final images = <String, String>{};
    void collect(List<String> paths) {
      for (final path in paths) {
        final file = File(path);
        // key 用文件名：恢复端可映射到本机图片目录，跨设备不丢图。
        final key = p.basename(path);
        if (file.existsSync() && !images.containsKey(key)) {
          try {
            images[key] = base64Encode(file.readAsBytesSync());
          } catch (_) {}
        }
      }
    }

    for (final row in petRows) {
      final pet = AppDatabase.toPet(row);
      if (pet.avatarPath != null) collect([pet.avatarPath!]);
    }
    for (final row in momentRows) {
      collect(AppDatabase.decodeList(row.imagePaths));
    }
    for (final row in healthRows) {
      collect(AppDatabase.decodeList(row.imagePaths));
    }
    for (final row in expenseRows) {
      collect(AppDatabase.decodeList(row.imagePaths));
    }

    final settings = await _settings.exportAll()
      ..removeWhere((k, _) => sensitiveSettingKeys.contains(k));

    return {
      'app': AppInfo.appName,
      'format': AppInfo.backupFormat,
      'version': AppInfo.backupVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'pets': petRows.map((r) => AppDatabase.toPet(r).toJson()).toList(),
      'healthRecords':
          healthRows.map((r) => AppDatabase.toHealthRecord(r).toJson()).toList(),
      'moments': momentRows.map((r) => AppDatabase.toMoment(r).toJson()).toList(),
      'expenses':
          expenseRows.map((r) => AppDatabase.toExpense(r).toJson()).toList(),
      'dietProfiles':
          dietRows.map((r) => AppDatabase.toDietProfile(r).toJson()).toList(),
      'mealPlans':
          planRows.map((r) => AppDatabase.toMealPlan(r).toJson()).toList(),
      'medicationPlans':
          medPlanRows.map((r) => MedicationPlan.fromRow(r).toJson()).toList(),
      'medicationLogs':
          medLogRows.map((r) => MedicationLog.fromRow(r).toJson()).toList(),
      'chatSessions': chatRows
          .map(AppDatabase.toChatSession)
          .map((s) => s.toJson())
          .toList(),
      'settings': settings,
      'images': images,
    };
  }

  /// 导出到临时目录并拉起系统分享。返回备份文件路径。
  Future<String> export() async {
    final data = await buildPayload();
    final dir = Directory.systemTemp;
    final name =
        'chongji-backup-${DateTime.now().millisecondsSinceEpoch}.json';
    final file = File(p.join(dir.path, name));
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
    await _settings.set(
        SettingsRepository.keyLastBackupAt, DateTime.now().toIso8601String());
    await Share.shareXFiles([XFile(file.path)],
        fileNameOverrides: [name]);
    return file.path;
  }

  /// 恢复。mode=overwrite 覆盖 / merge 按 id 合并。
  /// 恢复前自动把当前数据写入临时回滚备份，返回回滚文件路径。
  /// 图片统一落到本机图片目录，并把记录里的旧路径重映射为本机路径
  /// （备份来自其他设备时路径必然不同，直接照抄会全部失效）。
  Future<String?> restore(Map<String, dynamic> data,
      {bool overwrite = false}) async {
    String? rollbackPath;
    if (overwrite) {
      try {
        final current = await buildPayload();
        final file = File(p.join(Directory.systemTemp.path,
            'chongji-rollback-${DateTime.now().millisecondsSinceEpoch}.json'));
        await file.writeAsString(jsonEncode(current));
        rollbackPath = file.path;
      } catch (_) {}
    }

    // 1) 图片先落盘到本机图片目录，生成 旧路径/文件名 → 本机路径 映射。
    final images = data['images'] as Map<String, dynamic>? ?? {};
    final pathMap = await _materializeImages(images);

    // 合并恢复：本机已有且不比备份旧的，保留本机这份。
    bool keepLocal(DateTime? local, DateTime backup) =>
        !overwrite && local != null && !backup.isAfter(local);

    await _db.transaction(() async {
      if (overwrite) {
        await _db.delete(_db.pets).go();
        await _db.delete(_db.healthRecords).go();
        await _db.delete(_db.moments).go();
        await _db.delete(_db.expenses).go();
        await _db.delete(_db.dietProfiles).go();
        await _db.delete(_db.mealPlans).go();
        await _db.delete(_db.medicationLogs).go();
        await _db.delete(_db.medicationPlans).go();
        await _db.delete(_db.chatSessions).go();
      }

      for (final raw in data['pets'] as List<dynamic>? ?? const []) {
        final json = raw as Map<String, dynamic>;
        json['avatarPath'] = remapPath(json['avatarPath'] as String?, pathMap);
        final pet = Pet.fromJson(json);
        if (keepLocal((await _pets.getById(pet.id))?.updatedAt, pet.updatedAt)) {
          continue;
        }
        await _pets.upsert(pet);
      }
      for (final raw in data['healthRecords'] as List<dynamic>? ?? const []) {
        final json = raw as Map<String, dynamic>;
        json['imagePaths'] =
            remapPaths(castStringList(json['imagePaths']), pathMap);
        final record = HealthRecord.fromJson(json);
        if (keepLocal((await _health.getById(record.id))?.updatedAt,
            record.updatedAt)) {
          continue;
        }
        await _health.upsert(record);
      }
      for (final raw in data['moments'] as List<dynamic>? ?? const []) {
        final json = raw as Map<String, dynamic>;
        json['imagePaths'] =
            remapPaths(castStringList(json['imagePaths']), pathMap);
        final moment = Moment.fromJson(json);
        if (keepLocal((await _moments.getById(moment.id))?.updatedAt,
            moment.updatedAt)) {
          continue;
        }
        await _moments.upsert(moment);
      }
      for (final raw in data['expenses'] as List<dynamic>? ?? const []) {
        final json = raw as Map<String, dynamic>;
        json['imagePaths'] =
            remapPaths(castStringList(json['imagePaths']), pathMap);
        final expense = Expense.fromJson(json);
        if (keepLocal((await _expenses.getById(expense.id))?.updatedAt,
            expense.updatedAt)) {
          continue;
        }
        await _expenses.upsert(expense);
      }
      for (final raw in data['dietProfiles'] as List<dynamic>? ?? const []) {
        final profile = DietProfile.fromJson(raw as Map<String, dynamic>);
        if (keepLocal((await _diet.getProfile(profile.petId))?.updatedAt,
            profile.updatedAt)) {
          continue;
        }
        await _diet.saveProfile(profile);
      }
      for (final raw in data['mealPlans'] as List<dynamic>? ?? const []) {
        final plan = MealPlan.fromJson(raw as Map<String, dynamic>);
        if (keepLocal((await _diet.getPlanFor(plan.petId, plan.date))?.createdAt,
            plan.createdAt)) {
          continue;
        }
        await _diet.savePlan(plan);
      }
      // v2 起的集合：旧备份没有这些键 → 空列表跳过；用药计划先于打卡。
      for (final raw in data['medicationPlans'] as List<dynamic>? ?? const []) {
        final json = raw as Map<String, dynamic>;
        // 旧备份里的计划可能没有 id，与数据库迁移用同一个补值。
        if ('${json['id']}'.isEmpty) json['id'] = 'mp-legacy';
        final plan = MedicationPlan.fromJson(json);
        if (keepLocal((await _medication.getById(plan.id))?.updatedAt,
            plan.updatedAt)) {
          continue;
        }
        await _medication.upsert(plan);
      }
      for (final raw in data['medicationLogs'] as List<dynamic>? ?? const []) {
        final json = raw as Map<String, dynamic>;
        if ('${json['planId']}'.isEmpty) {
          json['planId'] = 'mp-legacy';
          json['id'] = 'mp-legacy${json['id']}';
        }
        await _medication.upsertLog(MedicationLog.fromJson(json));
      }
      final chatAt = {
        for (final s in await _chat.getAll()) s.id: s.updatedAt,
      };
      for (final raw in data['chatSessions'] as List<dynamic>? ?? const []) {
        final session = ChatSession.fromJson(raw as Map<String, dynamic>);
        if (keepLocal(chatAt[session.id], session.updatedAt)) continue;
        await _chat.upsert(session);
      }
      final settings = data['settings'] as Map<String, dynamic>?;
      if (settings != null) {
        // 覆盖恢复会先清空 settings：本机的设备身份/家庭密码必须先留住，
        // 否则恢复完这台手机就"换了个人"，家庭同步与成员列表都会错乱。
        final localOnly = <String, String>{};
        final current = await _settings.exportAll();
        if (overwrite) {
          for (final key in sensitiveSettingKeys) {
            final v = current[key];
            if (v != null) localOnly[key] = v;
          }
        }
        final clean = <String, String>{
          for (final e in settings.entries)
            if (!sensitiveSettingKeys.contains(e.key))
              e.key: '${e.value}',
        };
        if (!overwrite) {
          // 合并恢复不改本机已有的设置；每日打卡按天补缺。
          final care = _mergeCare(clean['dailyCareLogs'], current['dailyCareLogs']);
          clean.removeWhere((k, _) => current.containsKey(k));
          if (care != null) clean['dailyCareLogs'] = care;
        }
        await _settings.importAll(clean, overwrite: overwrite);
        for (final e in localOnly.entries) {
          await _settings.set(e.key, e.value);
        }
      }
    });
    return rollbackPath;
  }

  static String? _mergeCare(String? backup, String? local) {
    if (backup == null || local == null) return null;
    try {
      return jsonEncode({
        ...jsonDecode(backup) as Map<String, dynamic>,
        ...jsonDecode(local) as Map<String, dynamic>,
      });
    } catch (_) {
      return null;
    }
  }

  /// 把备份里的图片写到本机图片目录（文件名保持不变），
  /// 返回 "备份里的key（可能是绝对路径或文件名）→ 本机路径" 映射。
  /// 单张失败不中断。
  static Future<Map<String, String>> _materializeImages(
      Map<String, dynamic> images) async {
    final map = <String, String>{};
    Directory dir;
    try {
      dir = await resolveAppImageDir();
    } catch (_) {
      return map;
    }
    for (final entry in images.entries) {
      try {
        final name = p.basename(entry.key);
        final target = p.join(dir.path, name);
        final f = File(target);
        if (!f.existsSync()) {
          await f.writeAsBytes(base64Decode(entry.value as String));
        }
        map[entry.key] = target;
        map[name] = target;
      } catch (_) {}
    }
    return map;
  }

  /// 单路径重映射：优先完整匹配，其次文件名匹配（跨设备备份），兜底原样。
  static String? remapPath(String? path, Map<String, String> map) {
    if (path == null || path.isEmpty) return path;
    return map[path] ?? map[p.basename(path)] ?? path;
  }

  /// 列表路径重映射。
  static List<String> remapPaths(List<String> paths, Map<String, String> map) =>
      [for (final x in paths) remapPath(x, map) ?? x];

  static List<String> castStringList(dynamic v) =>
      (v as List<dynamic>? ?? const []).map((e) => e.toString()).toList();

  /// 全部被引用的图片路径（供图片清理用）。
  Future<Set<String>> referencedImages() async {
    final refs = <String>{};
    for (final pet in await _pets.getAll()) {
      if (pet.avatarPath != null) refs.add(pet.avatarPath!);
    }
    for (final m in await _moments.getAll()) {
      refs.addAll(m.imagePaths);
    }
    for (final e in await _expenses.getAll()) {
      refs.addAll(e.imagePaths);
    }
    final petIds = (await _pets.getAll()).map((e) => e.id).toSet();
    for (final id in petIds) {
      for (final r in await _health.getByPet(id)) {
        refs.addAll(r.imagePaths);
      }
    }
    return refs;
  }

  /// 消费明细 CSV 导出。[petNames] 用于把 petId 映射为名字。
  Future<String> exportCsv(
    List<Expense> expenses,
    Map<String, String> petNames,
  ) async {
    final buffer = StringBuffer('\uFEFF'); // BOM：Excel 中文兼容
    buffer.writeln('日期,宠物,分类,事项,金额(元),备注');
    final sorted = [...expenses]..sort((a, b) => b.date.compareTo(a.date));
    for (final e in sorted) {
      String csv(String s) =>
          s.contains(',') || s.contains('"') || s.contains('\n')
              ? '"${s.replaceAll('"', '""')}"'
              : s;
      buffer.writeln([
        '${e.date.year}-${e.date.month.toString().padLeft(2, '0')}-${e.date.day.toString().padLeft(2, '0')}',
        csv(e.petId == null ? '全体' : (petNames[e.petId] ?? '')),
        csv(e.category.label),
        csv(e.title),
        (e.amount / 100).toStringAsFixed(2),
        csv(e.notes ?? ''),
      ].join(','));
    }
    final file = File(p.join(Directory.systemTemp.path,
        'chongji-expenses-${DateTime.now().millisecondsSinceEpoch}.csv'));
    await file.writeAsString(buffer.toString());
    await Share.shareXFiles([XFile(file.path)]);
    return file.path;
  }
}
