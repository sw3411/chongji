import 'dart:math' as math;

import '../models/health_record.dart';
import '../models/pet.dart';
import '../models/enums.dart';
import '../../core/constants/breeds.dart';

/// 健康相关计算：年龄 / 体重趋势 / BCS 分档 / 下次到期 / 生日。
/// 全部纯函数，now 由调用方注入。
class HealthCalculator {
  HealthCalculator._();

  /// 月龄（按日历月近似：30.44 天/月）。
  static int ageInMonths(DateTime? birthday, {DateTime? now}) {
    if (birthday == null) return 0;
    final n = now ?? DateTime.now();
    if (birthday.isAfter(n)) return 0;
    int months = (n.year - birthday.year) * 12 + (n.month - birthday.month);
    if (n.day < birthday.day) months--;
    return math.max(0, months);
  }

  /// 年龄展示：不足 1 个月「刚到家」；不足 12 个月「X个月」；否则「X岁Y个月」。
  static String ageText(DateTime? birthday, {DateTime? now}) {
    if (birthday == null) return '年龄未填';
    final months = ageInMonths(birthday, now: now);
    if (months <= 0) return '未满月';
    if (months < 12) return '$months个月';
    final years = months ~/ 12;
    final rest = months % 12;
    return rest == 0 ? '$years岁' : '$years岁$rest个月';
  }

  /// 生活阶段（供热量系数与 AI 参考）。
  static String lifeStage(DateTime? birthday, PetSpecies species,
      {DateTime? now}) {
    final months = ageInMonths(birthday, now: now);
    if (months < 4) return '幼年（4个月以下）';
    if (months < 12) return '幼年（4-12个月）';
    final years = months / 12.0;
    if (species == PetSpecies.dog && years >= 7) return '老年';
    if (species == PetSpecies.cat && years >= 10) return '老年';
    return '成年';
  }

  /// 最新体重（kg）。记录未按时间排序时先排序。
  static HealthRecord? latestWeight(List<HealthRecord> records) {
    final weights = records.where((r) => r.type == HealthRecordType.weight);
    if (weights.isEmpty) return null;
    return weights.reduce((a, b) => a.date.isAfter(b.date) ? a : b);
  }

  static HealthRecord? latestBcs(List<HealthRecord> records) {
    final bcs = records.where((r) => r.type == HealthRecordType.bcs);
    if (bcs.isEmpty) return null;
    return bcs.reduce((a, b) => a.date.isAfter(b.date) ? a : b);
  }

  /// 体重趋势：与 windowDays 天前最近一次记录比较。
  /// 返回 (差值 kg, 变化率%)；样本不足返回 null。
  static (double, double)? weightChange(
    List<HealthRecord> records,
    int windowDays, {
    DateTime? now,
  }) {
    final n = now ?? DateTime.now();
    final weights = records
        .where((r) => r.type == HealthRecordType.weight && r.value != null)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    if (weights.isEmpty) return null;
    final latest = weights.last;
    final cutoff = n.subtract(Duration(days: windowDays));
    HealthRecord? baseline;
    for (final r in weights) {
      if (!r.date.isAfter(cutoff)) baseline = r;
    }
    // 窗口内只有一条：与更早的最近一条比（若有）。
    if (baseline == null && weights.length >= 2) baseline = weights.first;
    if (baseline == null || baseline.id == latest.id) return null;
    final diff = latest.value! - baseline.value!;
    final pct = baseline.value! == 0 ? 0.0 : diff / baseline.value! * 100;
    return (diff, pct);
  }

  /// 下次到期（疫苗/驱虫）：最近一次记录日期 + 周期。
  static DateTime? nextDue(
    List<HealthRecord> records,
    HealthRecordType type, {
    DateTime? now,
  }) {
    final list = records.where((r) => r.type == type).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    if (list.isEmpty) return null;
    // 有周期用周期；无周期用该类型默认周期。
    final last = list.last;
    final days = last.cycleDays ?? _defaultCycleDays(type);
    return last.date.add(Duration(days: days));
  }

  /// 默认周期：体内驱虫 90 天、体外驱虫 30 天、疫苗 365 天、
  /// 称重与体型评估建议每周一次（7 天）。
  static int _defaultCycleDays(HealthRecordType type) => switch (type) {
        HealthRecordType.dewormIn => 90,
        HealthRecordType.dewormOut => 30,
        HealthRecordType.vaccine => 365,
        HealthRecordType.weight => 7,
        HealthRecordType.bcs => 7,
        _ => 0,
      };

  /// 下一个生日（月日循环；今年已过则取明年）。
  static DateTime? nextBirthday(DateTime? birthday, {DateTime? now}) {
    if (birthday == null) return null;
    return nextAnnual(birthday, now: now);
  }

  /// 任意年度纪念日（生日 / 到家纪念日）的下一次到来。
  static DateTime? nextAnnual(DateTime? date, {DateTime? now}) {
    if (date == null) return null;
    final n = now ?? DateTime.now();
    var next = DateTime(n.year, date.month, date.day);
    if (next.isBefore(DateTime(n.year, n.month, n.day))) {
      next = DateTime(n.year + 1, date.month, date.day);
    }
    return next;
  }

  /// 品种典型体重区间文本（找不到返回 null）。
  static String? breedRangeLabel(Pet pet) => findBreed(pet.breed, pet.species)?.rangeLabel;

  /// 体重异常波动预警（本地规则，不依赖 AI）：先看下降，再看上涨。
  ///
  /// 传入 [pet] 时，幼宠长身体、偏瘦增重等正常上涨不提示。
  static String? weightAlert(List<HealthRecord> records,
      {DateTime? now, Pet? pet}) {
    final decline = weightDeclineAlert(records, now: now, pet: pet);
    if (decline != null) return decline;
    final weights = _dailyWeights(records, 30, now ?? DateTime.now());
    if (weights.length < 2) return null;
    final first = weights.first.value!;
    final last = weights.last.value!;
    if (first <= 0) return null;
    final delta = (last - first) / first;
    if (delta < 0.08) return null;
    if (pet != null &&
        weightDeltaTone(pet, records, last - first, now: now) ==
            DeltaSemanticTone.positive) {
      return null;
    }
    return '近 30 天体重上涨 ${(delta * 100).toStringAsFixed(1)}%，'
        '注意控制食量与零食，避免超重';
  }

  /// 体重下降预警，满足其一：
  /// - 30 天内首尾跌幅 ≥5%；
  /// - 最近至少 3 次称重一次比一次轻（60 天内），且合计 ≥3%。
  ///   3% 以内多半是称重误差；传入 [pet] 时，超重宠物按目标减重不提示。
  static String? weightDeclineAlert(List<HealthRecord> records,
      {DateTime? now, Pet? pet}) {
    final n = now ?? DateTime.now();
    final month = _dailyWeights(records, 30, n);
    if (month.length >= 2 && month.first.value! > 0) {
      final drop = 1 - month.last.value! / month.first.value!;
      if (drop >= 0.05) {
        return '近 30 天体重下降 ${(drop * 100).toStringAsFixed(1)}%，'
            '建议关注食欲与精神状态，必要时就医检查';
      }
    }

    // 最近一个月没称过，旧趋势不再提醒。
    if (month.isEmpty) return null;
    final weights = _dailyWeights(records, 60, n);
    var start = weights.length - 1;
    while (start > 0 && weights[start - 1].value! > weights[start].value!) {
      start--;
    }
    final times = weights.length - start;
    if (times < 3) return null;
    final from = weights[start].value!, to = weights.last.value!;
    final drop = 1 - to / from;
    if (drop < 0.03) return null;
    if (pet != null &&
        weightDeltaTone(pet, records, to - from, now: n) ==
            DeltaSemanticTone.positive) {
      return null;
    }
    return '最近 $times 次称重一次比一次轻，共下降 ${(drop * 100).toStringAsFixed(1)}%，'
        '建议关注食欲与精神状态，必要时就医检查';
  }

  /// 最近 [days] 天的体重，按日期升序；同一天称多次只留最后一次。
  static List<HealthRecord> _dailyWeights(
      List<HealthRecord> records, int days, DateTime now) {
    final start = DateTime(now.year, now.month, now.day - days);
    final sorted = records
        .where((r) =>
            r.type == HealthRecordType.weight &&
            r.value != null &&
            !r.date.isBefore(start))
        .toList()
      ..sort((a, b) {
        final d = a.date.compareTo(b.date);
        return d != 0 ? d : a.createdAt.compareTo(b.createdAt);
      });
    final byDay = <DateTime, HealthRecord>{};
    for (final r in sorted) {
      byDay[DateTime(r.date.year, r.date.month, r.date.day)] = r;
    }
    return byDay.values.toList();
  }

  /// 体重状态评估：优先对比 [pet.targetWeight]，无目标体重时对比品种参考区间。
  static WeightStatus? weightStatus(
    Pet pet,
    List<HealthRecord> records, {
    DateTime? now,
  }) {
    final latest = latestWeight(records)?.value;
    if (latest == null) return null;

    final target = pet.targetWeight;
    if (target != null && target > 0) {
      final diff = latest - target;
      if (diff.abs() <= math.max(0.1, target * 0.03)) {
        return WeightStatus(
          label: '已接近目标 ${target.toStringAsFixed(1)}kg',
          tone: WeightStatusTone.ok,
        );
      }
      if (diff > 0) {
        return WeightStatus(
          label:
              '距目标 ${target.toStringAsFixed(1)}kg 偏高 ${diff.toStringAsFixed(1)}kg',
          tone: WeightStatusTone.warn,
        );
      }
      return WeightStatus(
        label:
            '距目标 ${target.toStringAsFixed(1)}kg 偏低 ${(-diff).toStringAsFixed(1)}kg',
        tone: WeightStatusTone.info,
      );
    }

    final breed = findBreed(pet.breed, pet.species);
    if (breed == null) return null;
    if (pet.birthday != null && ageInMonths(pet.birthday, now: now) < 12) {
      return WeightStatus(
        label: '成长期 · 成年参考 ${breed.rangeLabel}',
        tone: WeightStatusTone.info,
      );
    }
    if (latest < breed.minKg) {
      return WeightStatus(
        label: '低于品种参考区间（${breed.rangeLabel}）',
        tone: WeightStatusTone.info,
      );
    }
    if (latest > breed.maxKg) {
      return WeightStatus(
        label: '高于品种参考区间（${breed.rangeLabel}）',
        tone: WeightStatusTone.warn,
      );
    }
    return WeightStatus(
      label: '位于品种参考区间（${breed.rangeLabel}）',
      tone: WeightStatusTone.ok,
    );
  }

  /// 已相伴天数（优先到家日期，其次生日；未满 1 天或缺失返回 null）。
  static int? companionDays(Pet pet, {DateTime? now}) {
    final base = pet.adoptionDate ?? pet.birthday;
    if (base == null) return null;
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final start = DateTime(base.year, base.month, base.day);
    final days = today.difference(start).inDays;
    return days >= 1 ? days : null;
  }

  /// 目标导向型体重变化语义色调（告别固定「红涨绿跌」）：
  /// - 幼宠生长期、偏瘦宠（BCS ≤3 / 低于目标或品种下限）适度增重 → [DeltaSemanticTone.positive]
  /// - 超重宠（BCS ≥6 / 高于目标或品种上限）温和减重 → [DeltaSemanticTone.positive]
  /// - 正常成年宠 ±3% 以内日常生理波动 → [DeltaSemanticTone.neutral]
  /// - 触发短期骤降 ≥5% 或骤增 ≥8% → [DeltaSemanticTone.alert]
  static DeltaSemanticTone weightDeltaTone(
    Pet pet,
    List<HealthRecord> records,
    double delta, {
    DateTime? now,
  }) {
    if (delta.abs() < 0.03) return DeltaSemanticTone.neutral;
    final latest = latestWeight(records)?.value;
    if (latest == null) return DeltaSemanticTone.neutral;
    final prev = latest - delta;
    final pct = prev > 0 ? delta / prev : 0.0;

    // 1) 短期剧烈掉秤（≥5%）在任何阶段都属于高优关注信号。
    if (pct <= -0.05) return DeltaSemanticTone.alert;

    // 2) 若设定了明确目标体重：按距离目标的收敛方向判定。
    final target = pet.targetWeight;
    if (target != null && target > 0 && prev > 0) {
      final distNow = (latest - target).abs();
      final distPrev = (prev - target).abs();
      if (distNow <= math.max(0.1, target * 0.03)) {
        return DeltaSemanticTone.positive;
      }
      if (distNow < distPrev - 0.02) {
        return pct >= 0.12
            ? DeltaSemanticTone.caution
            : DeltaSemanticTone.positive;
      }
      return pct >= 0.08
          ? DeltaSemanticTone.alert
          : DeltaSemanticTone.caution;
    }

    // 3) 幼年成长期（<12 个月）：稳步长肉为积极信号，掉秤需警惕。
    final isGrowing =
        pet.birthday != null && ageInMonths(pet.birthday, now: now) < 12;
    if (isGrowing) {
      return delta > 0
          ? DeltaSemanticTone.positive
          : DeltaSemanticTone.caution;
    }

    // 4) 结合最新 BCS 或品种参考区间判断偏瘦 / 偏胖。
    final bcsScore = latestBcs(records)?.value?.toInt();
    final breed = findBreed(pet.breed, pet.species);
    final isUnderweight =
        (bcsScore != null && bcsScore <= 3) ||
        (bcsScore == null && breed != null && prev < breed.minKg);
    final isOverweight =
        (bcsScore != null && bcsScore >= 6) ||
        (bcsScore == null && breed != null && prev > breed.maxKg);

    if (isUnderweight) {
      return delta > 0
          ? DeltaSemanticTone.positive
          : DeltaSemanticTone.caution;
    }
    if (isOverweight) {
      if (delta < 0) return DeltaSemanticTone.positive;
      return pct >= 0.08
          ? DeltaSemanticTone.alert
          : DeltaSemanticTone.caution;
    }

    // 5) 理想区间内的成年宠物：±3% 内温和中性，超 8% 警示，其余轻提示。
    if (pct.abs() <= 0.03) return DeltaSemanticTone.neutral;
    if (pct >= 0.08) return DeltaSemanticTone.alert;
    return DeltaSemanticTone.caution;
  }

  /// 体型评分（BCS 1–9，理想区间 4–5）变化语义：
  /// 向 4.5 理想中心收敛为 [DeltaSemanticTone.positive]，偏离为 caution/alert。
  static DeltaSemanticTone bcsDeltaTone(int currentScore, int previousScore) {
    if (currentScore == previousScore) return DeltaSemanticTone.neutral;
    final distNow = (currentScore - 4.5).abs();
    final distPrev = (previousScore - 4.5).abs();
    if (distNow < distPrev) return DeltaSemanticTone.positive;
    if (currentScore <= 2 || currentScore >= 8) return DeltaSemanticTone.alert;
    return DeltaSemanticTone.caution;
  }
}

enum DeltaSemanticTone { positive, neutral, caution, alert }

enum WeightStatusTone { ok, warn, info }

class WeightStatus {
  const WeightStatus({required this.label, required this.tone});

  final String label;
  final WeightStatusTone tone;
}

/// 首页到期项视图模型。
class DueItem {
  DueItem({
    required this.title,
    required this.date,
    required this.daysLeft,
    required this.kind,
  });

  final String title;
  final DateTime date;

  /// 负数 = 已过期天数。
  final int daysLeft;

  /// vaccine / dewormIn / dewormOut / birthday。
  final String kind;

  bool get overdue => daysLeft < 0;
}

/// 汇总一只宠物的全部到期项（疫苗 / 体内驱虫 / 体外驱虫 / 生日）。
List<DueItem> buildDueItems(
  Pet pet,
  List<HealthRecord> records, {
  DateTime? now,
}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final items = <DueItem>[];

  for (final type in [
    HealthRecordType.vaccine,
    HealthRecordType.dewormIn,
    HealthRecordType.dewormOut,
  ]) {
    final due = HealthCalculator.nextDue(records, type, now: n);
    if (due == null) continue;
    final days = due.difference(today).inDays;
    // 生日之外的到期项只显示未来 60 天与已过期 30 天内的。
    if (days > 60 || days < -30) continue;
    items.add(DueItem(
      // 副行已带「M月D日 到期」，标题不重复"到期"二字。
      title: type.label,
      date: due,
      daysLeft: days,
      kind: type.name,
    ));
  }

  // 称重 / 体型评估：两次测量间隔不超过 7 天。
  // 到期前 3 天开始提示，过期 30 天后不再打扰。
  for (final type in [HealthRecordType.weight, HealthRecordType.bcs]) {
    final due = HealthCalculator.nextDue(records, type, now: n);
    if (due == null) continue;
    final days = due.difference(today).inDays;
    if (days > 3 || days < -30) continue;
    items.add(DueItem(
      title: type == HealthRecordType.weight ? '称重测量' : '体型评估',
      date: due,
      daysLeft: days,
      kind: type.name,
    ));
  }

  final birthday = HealthCalculator.nextBirthday(pet.birthday, now: n);
  if (birthday != null) {
    items.add(DueItem(
      title: '生日',
      date: birthday,
      daysLeft: birthday.difference(today).inDays,
      kind: 'birthday',
    ));
  }

  // 到家纪念日（与生日独立，都值得纪念）。
  final adoption = pet.adoptionDate;
  if (adoption != null) {
    final next = HealthCalculator.nextAnnual(adoption, now: n);
    // 到家当年不算纪念日。
    if (next != null && adoption.year < n.year) {
      items.add(DueItem(
        title: '到家纪念日',
        date: next,
        daysLeft: next.difference(today).inDays,
        kind: 'adoption',
      ));
    }
  }

  items.sort((a, b) => a.daysLeft.abs().compareTo(b.daysLeft.abs()));
  return items;
}

/// 每日提醒摘要文案（系统通知用）：汇总全部宠物 [windowDays] 天内到期事项。
/// 返回 (标题, 正文)；无事项时给出安静的一句。now 注入保证可测。
(String, String) dailyDigestText(
  Map<Pet, List<HealthRecord>> petRecords, {
  int windowDays = 7,
  DateTime? now,
}) {
  final n = now ?? DateTime.now();
  final items = <(String, DueItem)>[];
  for (final e in petRecords.entries) {
    if (e.key.isDeleted) continue;
    for (final d in buildDueItems(e.key, e.value, now: n)) {
      if (d.daysLeft <= windowDays) items.add((e.key.name, d));
    }
  }
  items.sort((a, b) => a.$2.daysLeft.compareTo(b.$2.daysLeft));
  if (items.isEmpty) {
    return ('宠迹 · 今日提醒', '没有到期的事项，一切都在计划中 🐾');
  }
  final lines = items.take(4).map((e) {
    final title = e.$2.title.replaceAll('到期', '');
    final when = e.$2.daysLeft < 0
        ? '已过期'
        : e.$2.daysLeft == 0
            ? '就在今天'
            : '还有${e.$2.daysLeft}天';
    return '${e.$1}·$title $when';
  });
  final more = items.length > 4 ? '，共${items.length}项' : '';
  return ('宠迹 · 今日提醒 ${items.length} 项', '${lines.join('；')}$more');
}
