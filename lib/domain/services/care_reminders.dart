import 'dart:math' as math;

import '../models/daily_care.dart';
import '../models/health_record.dart';
import '../models/meal_plan.dart';
import '../models/medication.dart';
import '../models/pet.dart';
import 'diet_calculator.dart';

enum CareKind { meal, water, medication }

/// 通知按钮的 id。喝水按钮为 `water:毫升`。
const careActionDone = 'done';
const careActionLeftover = 'left';
const careActionWaterPrefix = 'water:';

/// 稳定的通知 id：后台与前台必须算出同一个值，不能依赖 String.hashCode。
int careNotifyId(String key) {
  var h = 0x811c9dc5;
  for (final c in key.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h & 0x7fffffff;
}

/// 一条提醒对应的那件事：谁、哪天、第几餐 / 第几次。
class CareTask {
  const CareTask({
    required this.kind,
    required this.petId,
    required this.day,
    required this.index,
    this.refId = '',
  });

  static const payloadPrefix = 'care|';

  final CareKind kind;
  final String petId;
  final DateTime day;
  final int index;

  /// 用药计划 id。
  final String refId;

  String get payload =>
      '$payloadPrefix${kind.name}|$petId|${day.year}-${day.month}-${day.day}'
      '|$index|$refId';

  int get notifyId => careNotifyId(payload);

  /// 用药到点一小时后还没记录时的那条提醒。
  int get missedNotifyId => careNotifyId('$payload|missed');

  static CareTask? parse(String? payload) {
    final p = (payload ?? '').split('|');
    if (p.length != 6 || p[0] != 'care') return null;
    final kind = CareKind.values.where((k) => k.name == p[1]).firstOrNull;
    final ymd = p[3].split('-').map(int.tryParse).nonNulls.toList();
    final index = int.tryParse(p[4]);
    if (kind == null || ymd.length != 3 || index == null) return null;
    return CareTask(
      kind: kind,
      petId: p[2],
      day: DateTime(ymd[0], ymd[1], ymd[2]),
      index: index,
      refId: p[5],
    );
  }
}

/// 一条要预排的提醒。
class CareReminder {
  const CareReminder({
    required this.id,
    required this.task,
    required this.title,
    required this.body,
    required this.when,
    this.actions = const [],
  });

  final int id;
  final CareTask task;
  final String title;
  final String body;
  final DateTime when;
  final List<({String id, String label})> actions;
}

/// 喝水提醒的钟点。
const waterReminderHours = [10, 15, 20];

/// 喝水按钮上的两档毫升数：小猫 50/100，大狗按目标放大。
List<int> waterActionAmounts(int goalMl) {
  final step = math.max(50, (goalMl / 6 / 50).round() * 50);
  return [step, step * 2];
}

/// 排出一只宠物未来 [days] 天的喂食、喝水、用药提醒。纯函数。
///
/// `doneIds` 是今天已经做完的事对应的通知，可能还挂在通知栏上，应撤掉。
({List<CareReminder> reminders, Set<int> doneIds}) planCareReminders({
  required Pet pet,
  required DateTime now,
  required DailyCareDay? Function(DateTime day) careOf,
  bool meals = true,
  bool water = true,
  bool canRecord = true,
  List<MealPlan> mealPlans = const [],
  List<HealthRecord> records = const [],
  List<MedicationPlan> medications = const [],
  Map<String, Set<int>> takenToday = const {},
  int days = 7,
}) {
  final out = <CareReminder>[];
  final doneIds = <int>{};

  void add(CareTask task, DateTime when, String title, String body,
      List<({String id, String label})> actions,
      {int? id}) {
    if (!when.isAfter(now)) return;
    out.add(CareReminder(
      id: id ?? task.notifyId,
      task: task,
      title: title,
      body: body,
      when: when,
      actions: canRecord ? actions : const [],
    ));
  }

  for (var d = 0; d < days; d++) {
    final day = DateTime(now.year, now.month, now.day + d);
    final care = careOf(day) ?? const DailyCareDay();
    final plan = DietCalculator.effectivePlan(mealPlans, day);

    if (meals && plan != null) {
      for (final (i, meal) in plan.meals.indexed) {
        final task = CareTask(
            kind: CareKind.meal, petId: pet.id, day: day, index: i);
        if (care.checkedMeals.contains(i)) {
          doneIds.add(task.notifyId);
          continue;
        }
        final minutes = meal.minuteOfDay;
        if (minutes == null) continue;
        final parts = meal.name.split('·');
        final grams = meal.grams;
        final body = [
          if (parts.length > 1) parts.skip(1).join('·').trim(),
          if (grams != null)
            '${grams == grams.roundToDouble() ? grams.round() : grams} 克',
        ].join(' ');
        add(
          task,
          DateTime(day.year, day.month, day.day, minutes ~/ 60, minutes % 60),
          '该给${pet.name}喂${parts.first.trim()}了',
          body.isEmpty ? '喂好后点下面的按钮就能记录' : body,
          const [
            (id: careActionDone, label: '吃完了'),
            (id: careActionLeftover, label: '没吃完'),
          ],
        );
      }
    }

    if (water) {
      final goal = DietCalculator.waterGoal(pet, plan, records);
      for (final (i, hour) in waterReminderHours.indexed) {
        final task = CareTask(
            kind: CareKind.water, petId: pet.id, day: day, index: i);
        // 到这个钟点该喝的量已经够了，就不打扰。
        if (goal > 0 &&
            care.waterMl * waterReminderHours.length >= goal * (i + 1)) {
          doneIds.add(task.notifyId);
          continue;
        }
        add(
          task,
          DateTime(day.year, day.month, day.day, hour),
          '提醒${pet.name}喝水',
          goal > 0
              ? '今天记了 ${care.waterMl} / $goal 毫升'
              : '今天记了 ${care.waterMl} 毫升',
          [
            for (final ml in waterActionAmounts(goal))
              (id: '$careActionWaterPrefix$ml', label: '喝了 $ml 毫升'),
          ],
        );
      }
    }

    for (final med in medications) {
      for (final (slot, hour) in med.slotHours.indexed) {
        final when = DateTime(day.year, day.month, day.day, hour);
        if (!med.covers(when)) continue;
        final task = CareTask(
          kind: CareKind.medication,
          petId: pet.id,
          day: day,
          index: slot,
          refId: med.id,
        );
        if (d == 0 && (takenToday[med.id]?.contains(slot) ?? false)) {
          doneIds.addAll([task.notifyId, task.missedNotifyId]);
          continue;
        }
        final what = '${med.name}${med.dose.isEmpty ? '' : ' ${med.dose}'}';
        const actions = [(id: careActionDone, label: '已服药')];
        add(task, when, '该给${pet.name}服药了 💊',
            '$what · 今天第 ${slot + 1} 次', actions);
        // 新建计划之前的时段不算漏。
        if (when.isAfter(med.createdAt)) {
          add(
            task,
            when.add(const Duration(hours: 1)),
            '${pet.name}的药还没记录',
            '$what · $hour 点那次。喂过了就点一下；漏了先看说明书或问医生，不要一次补双份',
            actions,
            id: task.missedNotifyId,
          );
        }
      }
    }
  }
  return (reminders: out, doneIds: doneIds);
}
