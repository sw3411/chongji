import 'dart:math' as math;

import '../models/daily_care.dart';
import '../models/health_record.dart';
import '../models/meal_plan.dart';
import '../models/medication.dart';
import '../models/pet.dart';
import 'diet_calculator.dart';
import 'health_calculator.dart';

enum CareAlertKind { weight, appetite, missedMedication }

/// 一条异常预警。
class CareAlert {
  const CareAlert({
    required this.kind,
    required this.key,
    required this.title,
    required this.message,
    required this.route,
    this.notify = true,
  });

  final CareAlertKind kind;

  /// 同一件事的标识，用来避免重复提醒。
  final String key;
  final String title;
  final String message;

  /// 点通知打开的页面。
  final String route;

  /// 是否发系统通知；false 只在首页显示。
  final bool notify;
}

/// 汇总一只宠物当前的异常。纯函数，不依赖 AI。
List<CareAlert> buildCareAlerts({
  required Pet pet,
  required DateTime now,
  required DailyCareDay? Function(DateTime day) careOf,
  List<HealthRecord> records = const [],
  List<MealPlan> mealPlans = const [],
  List<MedicationPlan> medications = const [],
  Map<String, Set<int>> takenYesterday = const {},
}) {
  final decline =
      HealthCalculator.weightDeclineAlert(records, now: now, pet: pet);
  final weight =
      decline ?? HealthCalculator.weightAlert(records, now: now, pet: pet);
  final appetite = _appetiteAlert(now, careOf, mealPlans);
  final missed = _missedYesterday(now, medications, takenYesterday);
  return [
    if (weight != null)
      CareAlert(
        kind: CareAlertKind.weight,
        key: 'weight|${pet.id}|${HealthCalculator.latestWeight(records)?.id}',
        title: decline != null ? '体重在下降' : '体重涨得有点快',
        message: weight,
        route: '/health',
        notify: decline != null,
      ),
    if (appetite != null)
      CareAlert(
        kind: CareAlertKind.appetite,
        key: 'appetite|${pet.id}',
        title: '最近吃得比平时少',
        message: appetite,
        route: '/diet',
      ),
    if (missed != null)
      CareAlert(
        kind: CareAlertKind.missedMedication,
        key: 'missed|${pet.id}',
        title: '昨天有药没记录',
        message: missed,
        route: '/health',
        // 到点一小时没记录时已经单独通知过。
        notify: false,
      ),
  ];
}

/// 食量：最近 3 天与再往前两周相比，低于七成就提示。
///
/// 每天按「吃掉的餐数 ÷ 计划餐数」算，没吃完算半餐，计划改了餐数也能比。
/// 完全没记录的日子不算，避免把忘记打卡当成没吃；今天还没过完也不算。
String? _appetiteAlert(DateTime now, DailyCareDay? Function(DateTime) careOf,
    List<MealPlan> mealPlans) {
  double? eaten(int daysAgo) {
    final day = DateTime(now.year, now.month, now.day - daysAgo);
    final care = careOf(day);
    if (care == null || care.checkedMeals.isEmpty) return null;
    final fed = care.checkedMeals.length;
    final left = care.leftovers.intersection(care.checkedMeals).length;
    final planned =
        DietCalculator.effectivePlan(mealPlans, day)?.meals.length ?? fed;
    return (fed - left * 0.5) / math.max(planned, fed);
  }

  double avg(List<double> v) => v.reduce((a, b) => a + b) / v.length;
  final recent = [for (var i = 1; i <= 3; i++) eaten(i)].nonNulls.toList();
  final usual = [for (var i = 4; i <= 17; i++) eaten(i)].nonNulls.toList();
  if (recent.length < 2 || usual.length < 5) return null;
  final ratio = avg(recent) / avg(usual);
  if (ratio > 0.7) return null;
  return '最近 3 天记录的食量约为平时的 ${(ratio * 100).round()}%。'
      '如果不是漏记，请留意精神和饮水，一直没胃口就去看医生';
}

String? _missedYesterday(DateTime now, List<MedicationPlan> medications,
    Map<String, Set<int>> taken) {
  final missed = <String>[];
  for (final med in medications) {
    var n = 0;
    for (final (slot, hour) in med.slotHours.indexed) {
      final when = DateTime(now.year, now.month, now.day - 1, hour);
      if (med.covers(when) &&
          when.isAfter(med.createdAt) &&
          !(taken[med.id]?.contains(slot) ?? false)) {
        n++;
      }
    }
    if (n > 0) missed.add('${med.name} $n 次');
  }
  return missed.isEmpty ? null : '昨天没有记录服药：${missed.join('、')}';
}

/// 预警在什么时候响：白天立刻，夜里等到早上 9 点。
DateTime careAlertTime(DateTime now) {
  if (now.hour >= 8 && now.hour < 22) return now;
  return DateTime(now.year, now.month, now.day + (now.hour >= 22 ? 1 : 0), 9);
}
