import 'package:chongji/app/providers.dart';
import 'package:chongji/domain/models/enums.dart';
import 'package:chongji/domain/models/meal_plan.dart';
import 'package:chongji/domain/models/medication.dart';
import 'package:chongji/domain/models/moment.dart';
import 'package:chongji/domain/services/health_calculator.dart';
import 'package:chongji/features/home/today_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 30, 12);
  final meals = [
    PlanMeal(time: '08:00', name: '早餐·干粮', grams: 30),
    PlanMeal(time: '19:00', name: '晚餐·鲜食', grams: 85),
  ];
  Moment moment(DateTime date, DateTime created) => Moment(
        id: 'm',
        petId: 'p',
        type: MomentType.custom,
        date: date,
        title: '晒太阳',
        imagePaths: const ['a', 'b'],
        createdAt: created,
        updatedAt: created,
      );

  test('按时间排好：过点没做的标黄，到期事项排在现在', () {
    final items = buildTodayItems(
      now: now,
      care: const DailyCareDay(waterMl: 100),
      meals: meals,
      waterGoal: 260,
      medications: [
        MedicationPlan(
          id: 'x',
          petId: 'p',
          name: '益生菌',
          dose: '1 袋',
          startAt: now,
          endAt: now,
          createdAt: now,
          updatedAt: now,
        ),
      ],
      medicationLogs: const {
        'x': {0},
      },
      dues: [
        DueItem(title: '体型评估', date: now, daysLeft: -13, kind: 'bcs'),
        DueItem(title: '疫苗', date: now, daysLeft: 15, kind: 'vaccine'),
      ],
      moments: [
        moment(DateTime(2026, 12, 30), DateTime(2026, 12, 30, 10, 30)),
        moment(DateTime(2026, 12, 29), DateTime(2026, 12, 30, 9)),
      ],
    );
    expect(
      [for (final i in items) '${i.time} ${i.title}'],
      [
        '08:00 早餐',
        '08:00 益生菌',
        '10:30 晒太阳',
        '现在 体型评估',
        '全天 饮水 100 / 260 毫升',
        '19:00 晚餐',
        '20:00 益生菌',
      ],
    );
    expect(
      [for (final i in items) if (i.late) i.title],
      ['早餐', '体型评估'],
    );
    expect(items.where((i) => i.isTask && !i.done), hasLength(5));
    expect(items[0].sub, '干粮 30 克');
    expect(items[3].sub, '晚了 13 天');
  });

  test('喂过的一餐写明谁几点喂的，不再标黄', () {
    final items = buildTodayItems(
      now: now,
      care: const DailyCareDay(checkedMeals: {0}, mealNotes: {0: '小王 08:15'}),
      meals: meals,
    );
    expect(items.first.done, isTrue);
    expect(items.first.late, isFalse);
    expect(items.first.sub, '干粮 30 克，小王 08:15 喂了');
  });

  test('时间没写或写错时放到全天，不会崩', () {
    final items = buildTodayItems(
      now: now,
      care: const DailyCareDay(),
      meals: [PlanMeal(time: '', name: '加餐'), PlanMeal(time: '99:99', name: '夜宵')],
    );
    expect(items.map((i) => i.time), ['全天', '全天']);
    expect(items.any((i) => i.late), isFalse);
  });
}
