import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/money.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/statistics_service.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';

/// 账本页：月度汇总 + 分类占比 + 趋势 + 明细。
class ExpensesPage extends ConsumerStatefulWidget {
  const ExpensesPage({super.key});

  @override
  ConsumerState<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends ConsumerState<ExpensesPage> {
  late DateTime _month;

  /// 分类钻取：点占比行只看该分类明细（再点取消）。
  ExpenseCategory? _drillCategory;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
  }

  @override
  Widget build(BuildContext context) {
    final expenses =
        ref.watch(expensesProvider).valueOrNull ?? const <Expense>[];
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final cs = Theme.of(context).colorScheme;

    final monthExpenses =
        expenses
            .where(
              (e) => e.date.year == _month.year && e.date.month == _month.month,
            )
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    final total = monthExpenses.fold(0, (s, e) => s + e.amount);
    final slices = StatisticsService.byCategory(monthExpenses);
    final trend = StatisticsService.monthlyTrend(
      expenses.where((e) => e.date.year == _month.year).toList(),
      months: 12,
      now: _month,
    );
    final avg = StatisticsService.monthlyAverage(expenses, now: _month);
    // 环比：上月总额（用于 vs 展示）。
    final lastMonth = DateTime(_month.year, _month.month - 1);
    final lastTotal = expenses
        .where(
          (e) =>
              e.date.year == lastMonth.year && e.date.month == lastMonth.month,
        )
        .fold(0, (s, e) => s + e.amount);

    return PageScaffold(
      title: '账本',
      actions: [
        const SyncButton(),
        IconButton(
          icon: const Icon(PhosphorIconsDuotone.calendarBlank),
          tooltip: '年度账单',
          onPressed: () => context.push('/expenses/yearbook'),
        ),
        IconButton(
          icon: const Icon(PhosphorIconsDuotone.downloadSimple),
          tooltip: '导出 CSV',
          onPressed: () async {
            await ref.read(backupServiceProvider).exportCsv(expenses, {
              for (final p in pets) p.id: p.name,
            });
            if (context.mounted) showAutoToast(context, '已导出 CSV');
          },
        ),
        IconButton(
          icon: const Icon(PhosphorIconsDuotone.plus),
          tooltip: '记一笔',
          onPressed: () => context.push('/expense/new'),
        ),
      ],
      body: expenses.isEmpty
          ? EmptyView(
              icon: PhosphorIconsDuotone.wallet,
              title: '还没有消费记录',
              subtitle: '粮、零食、医疗、美容…\n为它花的每一笔都记下来',
              action: FilledButton(
                onPressed: () => context.push('/expense/new'),
                child: const Text('记第一笔'),
              ),
            )
          : RefreshIndicator.adaptive(
              onRefresh: () => manualSyncCurrentPet(ref, context),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // 月份切换 + 月度大数字。
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(PhosphorIconsDuotone.caretLeft),
                        onPressed: () => setState(
                          () =>
                              _month = DateTime(_month.year, _month.month - 1),
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: Text(
                            Fmt.monthCn(_month),
                            style: AppTheme.title(cs.onSurface),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(PhosphorIconsDuotone.caretRight),
                        onPressed: _isCurrentMonth()
                            ? null
                            : () => setState(
                                () => _month = DateTime(
                                  _month.year,
                                  _month.month + 1,
                                ),
                              ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      Money.format(total),
                      // 大数字专属排印：Manrope 细字重 + 等宽。
                      style: AppTheme.displayNumber(cs.onSurface, size: 40),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Center(
                    child: Text(
                      '本月 ${monthExpenses.length} 笔 · 月均 ${Money.formatCompact(avg)}',
                      style: AppTheme.subhead(cs.onSurfaceVariant),
                    ),
                  ),
                  if (lastTotal > 0) ...[
                    const SizedBox(height: 2),
                    Center(
                      child: Builder(
                        builder: (_) {
                          final diff = total - lastTotal;
                          final pct = (diff / lastTotal * 100).abs();
                          final up = diff >= 0;
                          return Text(
                            '较上月 ${up ? "↑" : "↓"} ${Money.formatCompact(diff.abs())}'
                            '（${pct.toStringAsFixed(0)}%）',
                            style: AppTheme.captionSm(
                              total == 0
                                  ? cs.onSurfaceVariant
                                  : up
                                  ? AppTheme.warnRed
                                  : AppTheme.green,
                            ).copyWith(fontWeight: FontWeight.w600),
                          );
                        },
                      ),
                    ),
                  ],
                  if (slices.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '分类占比',
                              style: AppTheme.label(cs.onSurfaceVariant),
                            ),
                            const SizedBox(height: 12),
                            // 横向条形图：8 分类也可读（分类名/条/金额一列）。
                            for (final s in slices.take(8))
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => setState(
                                    () => _drillCategory =
                                        _drillCategory == s.category
                                        ? null
                                        : s.category,
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 62,
                                        child: Text(
                                          s.category.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTheme.footnote(
                                            _drillCategory == s.category
                                                ? context.palette.accentText
                                                : cs.onSurface,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          child: LinearProgressIndicator(
                                            value: total == 0
                                                ? 0
                                                : (s.total / total).clamp(
                                                    0.0,
                                                    1.0,
                                                  ),
                                            minHeight: 8,
                                            backgroundColor: cs.outlineVariant
                                                .withValues(alpha: 0.4),
                                            color: expenseCategoryColor(
                                              s.category,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 110,
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.end,
                                          children: [
                                            Text(
                                              total == 0
                                                  ? ''
                                                  : '${(s.total / total * 100).round()}%',
                                              style: AppTheme.captionSm(
                                                cs.onSurfaceVariant,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              Money.format(s.total),
                                              style:
                                                  AppTheme.footnote(
                                                    cs.onSurface,
                                                  ).copyWith(
                                                    fontFeatures: const [
                                                      FontFeature.tabularFigures(),
                                                    ],
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (trend.where((t) => t.total > 0).length >= 2) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '月度趋势',
                              style: AppTheme.label(cs.onSurfaceVariant),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              height: 110,
                              child: BarChart(
                                BarChartData(
                                  gridData: const FlGridData(show: false),
                                  borderData: FlBorderData(show: false),
                                  titlesData: FlTitlesData(
                                    topTitles: const AxisTitles(),
                                    rightTitles: const AxisTitles(),
                                    leftTitles: const AxisTitles(),
                                    bottomTitles: AxisTitles(
                                      sideTitles: SideTitles(
                                        showTitles: true,
                                        reservedSize: 20,
                                        getTitlesWidget: (v, _) {
                                          final i = v.toInt();
                                          if (i < 0 || i >= trend.length) {
                                            return const SizedBox.shrink();
                                          }
                                          return Text(
                                            '${trend[i].month}月',
                                            style: AppTheme.captionSm(
                                              cs.onSurfaceVariant,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                  barGroups: [
                                    for (var i = 0; i < trend.length; i++)
                                      BarChartGroupData(
                                        x: i,
                                        barRods: [
                                          BarChartRodData(
                                            toY: trend[i].total / 100.0,
                                            color: i == _month.month - 1
                                                ? cs.primary
                                                : cs.primary.withValues(
                                                    alpha: 0.25,
                                                  ),
                                            width: 14,
                                            borderRadius: BorderRadius.circular(
                                              3,
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  // 钻取筛选：显示当前分类与清除入口。
                  if (_drillCategory != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Icon(
                            PhosphorIconsDuotone.funnel,
                            size: 14,
                            color: context.palette.accentText,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '只看「${_drillCategory!.label}」· '
                            '${monthExpenses.where((e) => e.category == _drillCategory).length} 笔',
                            style: AppTheme.footnote(
                              context.palette.accentText,
                            ),
                          ),
                          const Spacer(),
                          InkWell(
                            onTap: () => setState(() => _drillCategory = null),
                            child: Text(
                              '清除',
                              style: AppTheme.footnote(
                                context.palette.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SectionTitle('明细'),
                  Card(
                    child: Column(
                      children: monthExpenses.isEmpty
                          ? [
                              Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(
                                  '本月还没有消费',
                                  style: AppTheme.subhead(cs.onSurfaceVariant),
                                ),
                              ),
                            ]
                          : monthExpenses
                                .where(
                                  (e) => _drillCategory == null
                                      ? true
                                      : e.category == _drillCategory,
                                )
                                .map(
                                  (e) => _ExpenseRow(
                                    expense: e,
                                    petName: _petName(e.petId, pets),
                                  ),
                                )
                                .toList(),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  bool _isCurrentMonth() {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }

  static String _petName(String? petId, List<Pet> pets) {
    if (petId == null) return '全体';
    for (final p in pets) {
      if (p.id == petId) return p.name;
    }
    return '';
  }
}

class _ExpenseRow extends StatelessWidget {
  const _ExpenseRow({required this.expense, required this.petName});

  final Expense expense;
  final String petName;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = expenseCategoryColor(expense.category);
    return ListTile(
      onTap: () => context.push('/expense/${expense.id}/edit'),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          switch (expense.category) {
            ExpenseCategory.food => PhosphorIconsDuotone.bowlFood,
            ExpenseCategory.treats => PhosphorIconsDuotone.cookie,
            ExpenseCategory.medical => PhosphorIconsDuotone.hospital,
            ExpenseCategory.grooming => PhosphorIconsDuotone.scissors,
            ExpenseCategory.toys => PhosphorIconsDuotone.puzzlePiece,
            ExpenseCategory.supplies => PhosphorIconsDuotone.bag,
            ExpenseCategory.insurance => PhosphorIconsDuotone.shieldCheck,
            ExpenseCategory.other => PhosphorIconsDuotone.dotsThree,
          },
          size: 20,
          color: color,
        ),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              expense.title,
              style: AppTheme.cardTitle(cs.onSurface),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          // 就诊关联标记：这笔消费来自就诊记录。
          if (expense.relatedRecordId != null) ...[
            const SizedBox(width: 5),
            Icon(PhosphorIconsDuotone.stethoscope, size: 14, color: cs.primary),
          ],
        ],
      ),
      subtitle: Text(
        '${expense.category.label}'
        '${expense.relatedRecordId != null ? " · 来自就诊记录" : ""}'
        '${petName.isEmpty ? "" : " · $petName"}'
        '${expense.notes == null || expense.notes!.isEmpty ? "" : " · ${expense.notes}"}',
        style: AppTheme.footnote(cs.onSurfaceVariant),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        Money.format(expense.amount),
        style: AppTheme.bigNumber(cs.onSurface, size: 16),
      ),
    );
  }
}
