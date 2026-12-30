import '../../app/providers.dart' show DailyCareDay;
import '../../core/utils/money.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/medication.dart';
import '../../domain/models/moment.dart';
import '../../domain/services/health_calculator.dart';

enum TodayKind { due, meal, medication, water, moment, record, expense }

/// 今天时间线上的一行。
class TodayItem {
  const TodayItem({
    required this.kind,
    required this.time,
    required this.sortMinutes,
    required this.title,
    this.sub = '',
    this.done = false,
    this.late = false,
    this.due,
    this.index = 0,
    this.refId = '',
    this.photo,
  });

  final TodayKind kind;

  /// 左侧显示的时间（08:00 / 现在 / 全天）。
  final String time;
  final int sortMinutes;
  final String title;
  final String sub;
  final bool done;

  /// 已经到点还没做：用「该做了」的黄。
  final bool late;

  final DueItem? due;

  /// 第几餐 / 第几次用药。
  final int index;

  /// 用药计划、时刻、记录、消费的 id。
  final String refId;
  final String? photo;

  /// 需要人去做的事（时刻、消费等只是已发生的事）。
  bool get isTask => switch (kind) {
        TodayKind.moment || TodayKind.record || TodayKind.expense => false,
        _ => true,
      };
}

/// 用药默认时段，与提醒通知一致。
const _slotHours = {
  1: [8],
  2: [8, 20],
  3: [8, 14, 20],
};

int? _minutesOf(String hhmm) {
  final m = RegExp(r'(\d{1,2})[:：](\d{2})').firstMatch(hhmm);
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  return h > 23 || min > 59 ? null : h * 60 + min;
}

String _hhmm(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

/// 「早餐·干粮」→（早餐，干粮）。
(String, String) splitMealName(String name) {
  final i = name.indexOf('·');
  return i <= 0
      ? (name, '')
      : (name.substring(0, i).trim(), name.substring(i + 1).trim());
}

String _mealSub(PlanMeal m) {
  final what = splitMealName(m.name).$2;
  final grams = m.grams;
  return [
    if (what.isNotEmpty) what,
    if (grams != null)
      '${grams == grams.roundToDouble() ? grams.round() : grams} 克',
  ].join(' ');
}

/// 把今天要做的和已经发生的排成一条时间线。纯函数，[now] 注入便于测试。
List<TodayItem> buildTodayItems({
  required DateTime now,
  required DailyCareDay care,
  List<PlanMeal> meals = const [],
  int waterGoal = 0,
  List<MedicationPlan> medications = const [],
  Map<String, Set<int>> medicationLogs = const {},
  List<DueItem> dues = const [],
  List<Moment> moments = const [],
  List<HealthRecord> records = const [],
  List<Expense> expenses = const [],
}) {
  final nowMin = now.hour * 60 + now.minute;
  bool isToday(DateTime d) =>
      d.year == now.year && d.month == now.month && d.day == now.day;
  // 只有日期没有时刻的内容，用当天保存的时间；补记的放在最前。
  (String, int) happenedAt(DateTime createdAt) {
    final local = createdAt.toLocal();
    if (!isToday(local)) return ('今天', 0);
    final m = local.hour * 60 + local.minute;
    return (_hhmm(m), m);
  }

  final items = <TodayItem>[
    for (final d in dues)
      if (d.daysLeft <= 0)
        TodayItem(
          kind: TodayKind.due,
          time: '现在',
          sortMinutes: nowMin,
          title: d.title,
          sub: d.overdue ? '晚了 ${-d.daysLeft} 天' : '就是今天',
          late: true,
          due: d,
        ),
    for (var i = 0; i < meals.length; i++)
      () {
        final m = _minutesOf(meals[i].time);
        final done = care.checkedMeals.contains(i);
        final note = care.mealNoteOf(i) ?? '';
        final sub = _mealSub(meals[i]);
        return TodayItem(
          kind: TodayKind.meal,
          time: m == null ? '全天' : _hhmm(m),
          sortMinutes: m ?? 24 * 60,
          title: splitMealName(meals[i].name).$1,
          sub: !done || note.isEmpty
              ? sub
              : [if (sub.isNotEmpty) sub, '$note 喂了'].join('，'),
          done: done,
          late: !done && m != null && m <= nowMin,
          index: i,
        );
      }(),
    for (final plan in medications)
      for (var slot = 0; slot < plan.timesPerDay; slot++)
        () {
          final hours = _slotHours[plan.timesPerDay];
          final m = hours == null ? null : hours[slot] * 60;
          final done = medicationLogs[plan.id]?.contains(slot) ?? false;
          return TodayItem(
            kind: TodayKind.medication,
            time: m == null ? '全天' : _hhmm(m),
            sortMinutes: m ?? 24 * 60,
            title: plan.name,
            sub: [
              if (plan.dose.isNotEmpty) plan.dose,
              if (plan.timesPerDay > 1) '第 ${slot + 1} 次',
            ].join('，'),
            done: done,
            late: !done && m != null && m <= nowMin,
            index: slot,
            refId: plan.id,
          );
        }(),
    if (waterGoal > 0)
      TodayItem(
        kind: TodayKind.water,
        time: '全天',
        sortMinutes: nowMin,
        title: '饮水 ${care.waterMl} / $waterGoal 毫升',
        sub: care.waterMl >= waterGoal
            ? '今天喝够了'
            : '还差 ${waterGoal - care.waterMl} 毫升',
        done: care.waterMl >= waterGoal,
      ),
    for (final m in moments)
      if (!m.isDeleted && isToday(m.date))
        () {
          final (time, min) = happenedAt(m.createdAt);
          return TodayItem(
            kind: TodayKind.moment,
            time: time,
            sortMinutes: min,
            title: m.title,
            sub: m.imagePaths.isEmpty
                ? m.type.label
                : '${m.imagePaths.length} 张照片',
            done: true,
            refId: m.id,
            photo: m.imagePaths.firstOrNull,
          );
        }(),
    for (final r in records)
      if (!r.isDeleted && isToday(r.date))
        () {
          final (time, min) = happenedAt(r.createdAt);
          return TodayItem(
            kind: TodayKind.record,
            time: time,
            sortMinutes: min,
            title: r.type.label,
            sub: recordSummary(r),
            done: true,
            refId: r.id,
          );
        }(),
    for (final e in expenses)
      if (!e.isDeleted && isToday(e.date))
        () {
          final (time, min) = happenedAt(e.createdAt);
          return TodayItem(
            kind: TodayKind.expense,
            time: time,
            sortMinutes: min,
            title: e.title,
            sub: Money.format(e.amount),
            done: true,
            refId: e.id,
          );
        }(),
  ];
  // 稳定排序：同一时刻保持 到期 → 三餐 → 用药 → 饮水 的顺序。
  final indexed = items.indexed.toList()
    ..sort((a, b) {
      final t = a.$2.sortMinutes.compareTo(b.$2.sortMinutes);
      return t != 0 ? t : a.$1.compareTo(b.$1);
    });
  return [for (final e in indexed) e.$2];
}

/// 健康记录的一句话内容。
String recordSummary(HealthRecord r) {
  final v = r.value;
  final number = v == null
      ? ''
      : v == v.roundToDouble()
          ? '${v.round()}'
          : '$v';
  return switch (r.type.name) {
    'weight' when v != null => '$number 公斤',
    'bcs' when v != null => '$number / 9',
    _ => [
        if (r.diagnosis?.trim().isNotEmpty ?? false) r.diagnosis!.trim(),
        if (r.textValue?.trim().isNotEmpty ?? false) r.textValue!.trim(),
        if ((r.diagnosis?.trim().isEmpty ?? true) &&
            (r.textValue?.trim().isEmpty ?? true) &&
            (r.notes?.trim().isNotEmpty ?? false))
          r.notes!.trim(),
      ].join('，'),
  };
}
