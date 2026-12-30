// ignore_for_file: depend_on_referenced_packages (sqlite3 由 drift 带入，仅测试直接使用)
import 'package:chongji/data/db/app_database.dart';
import 'package:chongji/data/repositories/medication_repository.dart';
import 'package:chongji/domain/models/medication.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

MedicationPlan plan(String id, String name) => MedicationPlan(
      id: id,
      petId: 'pet-1',
      name: name,
      startAt: DateTime(2026, 1, 1),
      endAt: DateTime(2026, 1, 7),
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

void main() {
  test('连续新建两个计划都保留（回归：空 id 互相覆盖）', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MedicationRepository(db);
    await repo.upsert(plan('', '消炎药'));
    await repo.upsert(plan('', '益生菌'));
    final all = await repo.getByPet('pet-1');
    expect(all.map((p) => p.name).toSet(), {'消炎药', '益生菌'});
    expect(all.every((p) => p.id.isNotEmpty), isTrue);
  });

  test('旧版存成空 id 的计划和打卡在打开数据库时补上 id', () async {
    final raw = sqlite3.openInMemory();
    addTearDown(raw.dispose);
    final first = AppDatabase(
        NativeDatabase.opened(raw, closeUnderlyingOnClose: false));
    await first.customSelect('SELECT 1').get();
    await first.close();
    raw.execute("INSERT INTO medication_plans (id, pet_id, name, start_at, "
        "end_at, created_at, updated_at) VALUES ('', 'pet-1', '旧药', 0, 0, 0, 0)");
    raw.execute("INSERT INTO medication_logs (id, plan_id, date, slot, taken_at) "
        "VALUES ('#d#0', '', 0, 0, 0)");

    final db = AppDatabase(
        NativeDatabase.opened(raw, closeUnderlyingOnClose: false));
    addTearDown(db.close);
    final repo = MedicationRepository(db);
    final p = (await repo.getByPet('pet-1')).single;
    expect(p.id, isNotEmpty);
    expect(await repo.logsOf(p.id), hasLength(1));
  });
}
