import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';
import '../../domain/models/medication.dart';
import '../db/app_database.dart';

/// 用药计划与打卡仓库。
class MedicationRepository {
  MedicationRepository(this._db, {this.onLogsChanged});

  final AppDatabase _db;

  /// 打卡变化后触发（重排用药提醒）。
  final void Function()? onLogsChanged;

  Stream<List<MedicationPlan>> watchByPet(String petId) {
    return (_db.select(_db.medicationPlans)
          ..where((t) => t.petId.equals(petId))
          ..orderBy([(t) => OrderingTerm.desc(t.startAt)]))
        .watch()
        .map((rows) => rows.map((r) => MedicationPlan.fromRow(r)).toList());
  }

  Future<List<MedicationPlan>> getByPet(String petId) async {
    final rows = await (_db.select(_db.medicationPlans)
          ..where((t) => t.petId.equals(petId)))
        .get();
    return rows.map((r) => MedicationPlan.fromRow(r)).toList();
  }

  Future<MedicationPlan?> getById(String id) async {
    final rows = await (_db.select(_db.medicationPlans)
          ..where((t) => t.id.equals(id)))
        .get();
    return rows.isEmpty ? null : MedicationPlan.fromRow(rows.first);
  }

  Future<void> upsert(MedicationPlan plan) async {
    await _db.into(_db.medicationPlans).insertOnConflictUpdate(
        MedicationPlansCompanion(
          // 新建时表单传空 id：必须生成，否则每个新计划都覆盖上一个。
          id: Value(plan.id.isEmpty ? const Uuid().v4() : plan.id),
          petId: Value(plan.petId),
          name: Value(plan.name),
          dose: Value(plan.dose),
          timesPerDay: Value(plan.timesPerDay),
          startAt: Value(plan.startAt),
          endAt: Value(plan.endAt),
          createdAt: Value(plan.createdAt),
          updatedAt: Value(plan.updatedAt),
        ));
  }

  Future<void> delete(String id) async {
    await (_db.delete(_db.medicationPlans)..where((t) => t.id.equals(id)))
        .go();
    await (_db.delete(_db.medicationLogs)
          ..where((t) => t.planId.equals(id)))
        .go();
  }

  /// 某宠物全部计划的今日打卡（planId → 已服 slot 集合）。
  Future<Map<String, Set<int>>> todayLogs(String petId) =>
      logsOn(petId, DateTime.now());

  /// 某宠物全部计划在某天的打卡（planId → 已服 slot 集合）。
  Future<Map<String, Set<int>>> logsOn(String petId, DateTime date) async {
    final day = DateTime(date.year, date.month, date.day);
    final plans = await getByPet(petId);
    final ids = plans.map((p) => p.id).toList();
    if (ids.isEmpty) return {};
    final rows = await (_db.select(_db.medicationLogs)
          ..where((t) => t.planId.isIn(ids))
          ..where((t) => t.date.equals(day)))
        .get();
    final out = <String, Set<int>>{};
    for (final r in rows) {
      out.putIfAbsent(r.planId, () => {}).add(r.slot);
    }
    return out;
  }

  /// 打卡某计划的下一个未服时段（slot 由调用方指定亦可）。
  /// [date] 缺省为今天；隔天才点昨晚的通知时要记到昨天。
  Future<void> take(String planId, int slot, {DateTime? date}) async {
    final now = DateTime.now();
    final d = date ?? now;
    final day = DateTime(d.year, d.month, d.day);
    await _db.into(_db.medicationLogs).insertOnConflictUpdate(
          MedicationLogsCompanion(
            id: Value('$planId#${day.toIso8601String()}#$slot'),
            planId: Value(planId),
            date: Value(day),
            slot: Value(slot),
            takenAt: Value(now),
          ),
        );
    onLogsChanged?.call();
  }

  Future<void> untake(String planId, int slot) async {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    await (_db.delete(_db.medicationLogs)
          ..where((t) => t.planId.equals(planId))
          ..where((t) => t.date.equals(day))
          ..where((t) => t.slot.equals(slot)))
        .go();
    onLogsChanged?.call();
  }

  /// 备份恢复用：按原样写入一条打卡（日期/时间戳都来自备份，不归一化）。
  Future<void> upsertLog(MedicationLog log) async {
    await _db.into(_db.medicationLogs).insertOnConflictUpdate(
          MedicationLogsCompanion(
            id: Value(log.id),
            planId: Value(log.planId),
            date: Value(log.date),
            slot: Value(log.slot),
            takenAt: Value(log.takenAt),
          ),
        );
  }

  /// 某计划的（planId, date, slot）→ takenAt 全量（就诊卡/统计用）。
  Future<List<MedicationLog>> logsOf(String planId) async {
    final rows = await (_db.select(_db.medicationLogs)
          ..where((t) => t.planId.equals(planId)))
        .get();
    return rows.map((r) => MedicationLog.fromRow(r)).toList();
  }
}
