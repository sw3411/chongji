import 'package:chongji/domain/models/daily_care.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/health_record.dart';
import 'package:chongji/domain/models/meal_plan.dart';
import 'package:chongji/domain/models/medication.dart';
import 'package:chongji/domain/models/pet.dart';
import 'package:chongji/domain/services/care_alerts.dart';
import 'package:chongji/domain/services/care_reminders.dart';
import 'package:chongji/domain/services/health_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 9, 23, 9); // 周三
final today = DateTime(2026, 9, 23);

Pet pet({double? target, DateTime? birthday}) => Pet(
      id: 'p1',
      name: '豆豆',
      species: PetSpecies.cat,
      birthday: birthday,
      targetWeight: target,
      neutered: true,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

HealthRecord weight(int daysAgo, double kg) {
  final d = DateTime(2026, 9, 23 - daysAgo);
  return HealthRecord(
      id: 'w$daysAgo',
      petId: 'p1',
      type: HealthRecordType.weight,
      date: d,
      value: kg,
      createdAt: d,
      updatedAt: d);
}

/// 每天两餐、一周循环的计划。
List<MealPlan> weekly({int meals = 2}) => [
      for (var i = 0; i < 7; i++)
        MealPlan(
          id: 'm$i',
          petId: 'p1',
          date: DateTime(2026, 8, 1 + i),
          source: PlanSource.manual,
          repeatWeekly: true,
          waterMl: 200,
          meals: [
            PlanMeal(time: '08:00', name: '早餐·干粮', grams: 30),
            PlanMeal(time: '18:30', name: '晚餐·罐头', grams: 80),
            PlanMeal(time: '随便', name: '加餐'),
          ].take(meals).toList(),
          createdAt: DateTime(2026, 8, 1),
        ),
    ];

MedicationPlan med({DateTime? createdAt, DateTime? start}) => MedicationPlan(
      id: 'med1',
      petId: 'p1',
      name: '消炎药',
      dose: '半片',
      timesPerDay: 2,
      startAt: start ?? DateTime(2026, 9, 20),
      endAt: DateTime(2026, 9, 24),
      createdAt: createdAt ?? DateTime(2026, 9, 20),
      updatedAt: DateTime(2026, 9, 20),
    );

DailyCareDay? noCare(DateTime _) => null;

void main() {
  group('提醒计划', () {
    test('喂食：按计划时间排 7 天，过点、已喂、没有时间的不排', () {
      final r = planCareReminders(
        pet: pet(),
        now: now,
        water: false,
        mealPlans: weekly(meals: 3),
        careOf: (d) => d == DateTime(2026, 9, 24)
            ? const DailyCareDay(checkedMeals: {0})
            : null,
      );
      expect(r.reminders, hasLength(12)); // 今天 1 + 明天 1 + 5 天 × 2
      final first = r.reminders.first;
      expect(first.when, DateTime(2026, 9, 23, 18, 30));
      expect(first.title, '该给豆豆喂晚餐了');
      expect(first.body, '罐头 80 克');
      expect(first.actions.map((a) => a.label), ['吃完了', '没吃完']);
      expect(r.doneIds, hasLength(1));
      expect(r.reminders.map((x) => x.id).toSet(), hasLength(12));
    });

    test('喝水：喝够进度就不提醒，按钮按目标给两档', () {
      List<int> hours(int ml) => planCareReminders(
            pet: pet(),
            now: now,
            meals: false,
            mealPlans: weekly(),
            days: 1,
            careOf: (_) => DailyCareDay(waterMl: ml),
          ).reminders.map((r) => r.when.hour).toList();
      expect(hours(0), [10, 15, 20]);
      expect(hours(70), [15, 20]);
      expect(hours(200), isEmpty);
      expect(waterActionAmounts(0), [50, 100]);
      expect(waterActionAmounts(200), [50, 100]);
      expect(waterActionAmounts(1650), [300, 600]);
    });

    test('用药：到点提醒 + 一小时后补提醒，已服的两条都撤', () {
      final r = planCareReminders(
        pet: pet(),
        now: now,
        meals: false,
        water: false,
        careOf: noCare,
        medications: [med()],
        takenToday: {
          'med1': {0}
        },
      );
      expect(r.reminders.map((x) => (x.when.day, x.when.hour)),
          [(23, 20), (23, 21), (24, 8), (24, 9), (24, 20), (24, 21)]);
      expect(r.doneIds, hasLength(2));
      expect(r.reminders[1].title, '豆豆的药还没记录');
      expect(r.reminders[1].task.payload, r.reminders[0].task.payload);
    });

    test('8 点没记录，9 点前打开 APP 仍会排 9 点的补提醒；新建计划之前的不算漏', () {
      List<int> hours(DateTime created) => planCareReminders(
            pet: pet(),
            now: DateTime(2026, 9, 23, 8, 30),
            meals: false,
            water: false,
            days: 1,
            careOf: noCare,
            medications: [med(createdAt: created)],
          ).reminders.map((r) => r.when.hour).toList();
      expect(hours(DateTime(2026, 9, 20)), [9, 20, 21]);
      expect(hours(DateTime(2026, 9, 23, 8, 20)), [20, 21]);
    });

    test('只读家人的提醒没有记录按钮', () {
      final r = planCareReminders(
        pet: pet(),
        now: now,
        meals: false,
        water: false,
        canRecord: false,
        careOf: noCare,
        medications: [med()],
      );
      expect(r.reminders, isNotEmpty);
      expect(r.reminders.every((x) => x.actions.isEmpty), isTrue);
    });

    test('payload 可还原，id 固定不变', () {
      final t = CareTask(
          kind: CareKind.medication,
          petId: 'p1',
          day: today,
          index: 1,
          refId: 'med1');
      final back = CareTask.parse(t.payload)!;
      expect(back.payload, t.payload);
      expect(back.day, today);
      expect(t.notifyId, isNot(t.missedNotifyId));
      expect(careNotifyId('a'), 0x640c292c); // FNV-1a 已知值去掉符号位
      expect(CareTask.parse('/health'), isNull);
      expect(CareTask.parse('med:x:0:1'), isNull);
      expect(CareTask.parse(null), isNull);
    });
  });

  group('体重连续下降', () {
    String? decline(List<HealthRecord> r, {Pet? p}) =>
        HealthCalculator.weightDeclineAlert(r, now: now, pet: p);

    test('连续三次变轻且合计超过 3% 才提醒', () {
      expect(decline([weight(14, 5.0), weight(7, 4.9), weight(0, 4.8)]),
          contains('最近 3 次称重一次比一次轻，共下降 4.0%'));
      expect(decline([weight(14, 5.0), weight(7, 4.97), weight(0, 4.95)]),
          isNull);
      expect(decline([weight(14, 5.0), weight(7, 5.1), weight(0, 4.9)]),
          isNull);
      expect(decline([weight(7, 5.0), weight(0, 4.8)]), isNull);
    });

    test('同一天称多次只算一次', () {
      expect(decline([weight(7, 5.0), weight(0, 4.9), weight(0, 4.8)]), isNull);
    });

    test('按目标减重不提醒，但掉得太快仍提醒', () {
      final fat = pet(target: 4.0);
      expect(decline([weight(14, 5.0), weight(7, 4.9), weight(0, 4.8)], p: fat),
          isNull);
      expect(decline([weight(14, 5.0), weight(7, 4.8), weight(0, 4.6)], p: fat),
          contains('下降 8.0%'));
    });

    test('很久没称不再重复旧趋势', () {
      expect(decline([weight(58, 5.0), weight(50, 4.9), weight(40, 4.8)]),
          isNull);
    });

    test('幼宠长身体不提示上涨', () {
      final kitten = pet(birthday: DateTime(2026, 5, 1));
      final r = [weight(20, 1.0), weight(0, 1.4)];
      expect(HealthCalculator.weightAlert(r, now: now), contains('上涨'));
      expect(HealthCalculator.weightAlert(r, now: now, pet: kitten), isNull);
    });
  });

  group('食量与漏药', () {
    List<CareAlert> alerts(DailyCareDay? Function(int daysAgo) care,
            {List<MealPlan>? plans, List<MedicationPlan> meds = const [],
            Map<String, Set<int>> taken = const {}}) =>
        buildCareAlerts(
          pet: pet(),
          now: now,
          mealPlans: plans ?? weekly(),
          careOf: (d) => care(today.difference(d).inDays),
          medications: meds,
          takenYesterday: taken,
        );
    const full = DailyCareDay(checkedMeals: {0, 1});
    const half = DailyCareDay(checkedMeals: {0, 1}, leftovers: {0, 1});

    test('连着没吃完会提醒', () {
      final a = alerts((n) => n <= 3 ? half : full).single;
      expect(a.kind, CareAlertKind.appetite);
      expect(a.message, contains('50%'));
      expect(a.notify, isTrue);
    });

    test('正常吃、没记录、历史太短都不提醒', () {
      expect(alerts((_) => full), isEmpty);
      expect(alerts((n) => n <= 3 ? null : full), isEmpty);
      expect(alerts((n) => n <= 3 ? half : (n <= 6 ? full : null)), isEmpty);
    });

    test('计划从三餐改成两餐不算食量变少', () {
      final plans = [
        for (var i = 1; i <= 17; i++)
          MealPlan(
            id: '$i',
            petId: 'p1',
            date: DateTime(2026, 9, 23 - i),
            source: PlanSource.manual,
            meals: [
              for (var m = 0; m < (i <= 3 ? 2 : 3); m++)
                PlanMeal(time: '08:00', name: '餐$m')
            ],
            createdAt: now,
          ),
      ];
      expect(
          alerts((n) => n <= 3 ? full : const DailyCareDay(checkedMeals: {0, 1, 2}),
              plans: plans),
          isEmpty);
    });

    test('昨天漏药只在首页显示，不重复发通知', () {
      final a = alerts((_) => null, meds: [med()], taken: {
        'med1': {0}
      }).single;
      expect(a.message, '昨天没有记录服药：消炎药 1 次');
      expect(a.notify, isFalse);
      expect(
          alerts((_) => null, meds: [med(start: today)]), isEmpty);
    });

    test('夜里发现的预警等到早上 9 点', () {
      expect(careAlertTime(now), now);
      expect(careAlertTime(DateTime(2026, 9, 23, 23)), DateTime(2026, 9, 24, 9));
      expect(careAlertTime(DateTime(2026, 9, 23, 2)), DateTime(2026, 9, 23, 9));
    });
  });
}
