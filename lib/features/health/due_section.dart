import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/theme.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import 'complete_due.dart';
import 'quick_metric_sheet.dart';

/// 健康页要列出的一件事：到期项加上它的周期。
class HealthDue {
  const HealthDue(this.item, this.cycleDays);

  final DueItem item;
  final int cycleDays;

  /// 「原定 12 月 28 日，每三个月一次」。
  String get detail {
    final d = item.date;
    final when = '${d.month}月${d.day}日';
    return '${item.overdue ? '原定 $when' : when}，${cycleText(cycleDays)}';
  }
}

/// 周期天数换成日常说法。
String cycleText(int days) => switch (days) {
  7 => '每周一次',
  14 => '每两周一次',
  >= 28 && <= 31 => '每月一次',
  >= 88 && <= 92 => '每三个月一次',
  >= 180 && <= 183 => '每半年一次',
  365 || 366 => '每年一次',
  _ => '每 $days 天一次',
};

/// 疫苗、驱虫只要记过就一直列出（不管还有多久）；
/// 称重和体型评估临近才出现，沿用提醒的时间窗。
List<HealthDue> buildHealthDues(
  Pet pet,
  List<HealthRecord> records, {
  DateTime? now,
}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final out = <HealthDue>[];
  int cycleOf(HealthRecordType type, DateTime due) {
    final last = records
        .where((r) => r.type == type)
        .reduce((a, b) => b.date.isAfter(a.date) ? b : a);
    return last.cycleDays ?? due.difference(last.date).inDays;
  }

  for (final name in completableDueKinds) {
    final type = HealthRecordType.fromName(name);
    final due = HealthCalculator.nextDue(records, type, now: n);
    if (due == null) continue;
    final day = DateTime(due.year, due.month, due.day);
    out.add(
      HealthDue(
        DueItem(
          title: type.label,
          date: day,
          daysLeft: day.difference(today).inDays,
          kind: type.name,
        ),
        cycleOf(type, due),
      ),
    );
  }
  for (final d in buildDueItems(pet, records, now: n)) {
    if (d.kind != 'weight' && d.kind != 'bcs') continue;
    out.add(HealthDue(d, cycleOf(HealthRecordType.fromName(d.kind), d.date)));
  }
  out.sort((a, b) => a.item.daysLeft.compareTo(b.item.daysLeft));
  return out;
}

/// 「该做的事」：左侧一格倒数，七天内变黄并给出动作按钮。
class DueSection extends ConsumerWidget {
  const DueSection({super.key, required this.pet, required this.records});

  final Pet pet;
  final List<HealthRecord> records;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final dues = buildHealthDues(pet, records);
    final hasCycle = dues.any((d) => completableDueKinds.contains(d.item.kind));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('该做的事', style: AppTheme.title(p.textPrimary)),
        const SizedBox(height: 10),
        if (dues.isNotEmpty)
          SoftCard(
            children: [
              for (final d in dues)
                _DueRow(
                  due: d,
                  onTap: () => switch (d.item.kind) {
                    'weight' => showQuickMetricSheet(context),
                    'bcs' => showQuickMetricSheet(context, initialBcs: true),
                    _ => confirmDueComplete(
                      context,
                      ref,
                      pet: pet,
                      records: records,
                      due: d.item,
                    ),
                  },
                ),
            ],
          ),
        if (!hasCycle)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '记下疫苗和驱虫的日期，到期前会提醒你',
                    style: AppTheme.body(p.textSecondary),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: () => context.push(
                    '/health/record/new',
                    extra: HealthRecordType.vaccine.name,
                  ),
                  child: const Text('去记录'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DueRow extends StatelessWidget {
  const _DueRow({required this.due, required this.onTap});

  final HealthDue due;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final item = due.item;
    final days = item.daysLeft;
    final soon = days <= 7;
    final ink = soon ? p.onDue : p.textPrimary;
    final action = switch (item.kind) {
      'weight' => '去称重',
      'bcs' => '去评估',
      _ => '完成',
    };
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: soon ? p.due : p.surfaceAlt,
                borderRadius: BorderRadius.circular(20),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: days == 0
                    ? Text('今天', style: AppTheme.cardTitle(ink))
                    : Column(
                        children: [
                          Text(
                            '${days.abs()}',
                            style: AppTheme.bigNumber(
                              ink,
                              size: 26,
                            ).copyWith(height: 1.08),
                          ),
                          Text(
                            days < 0 ? '天前' : '天后',
                            style: AppTheme.captionSm(
                              ink,
                            ).copyWith(fontSize: 12),
                          ),
                        ],
                      ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: AppTheme.cardTitle(
                      p.textPrimary,
                    ).copyWith(fontSize: 17),
                  ),
                  const SizedBox(height: 2),
                  Text(due.detail, style: AppTheme.footnote(p.textSecondary)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (soon)
              Semantics(
                container: true,
                button: true,
                label: '$action，${item.title}',
                onTap: onTap,
                excludeSemantics: true,
                child: FilledButton(onPressed: onTap, child: Text(action)),
              )
            else
              Icon(
                PhosphorIconsBold.caretRight,
                size: 15,
                color: p.textSecondary,
              ),
          ],
        ),
      ),
    );
  }
}
