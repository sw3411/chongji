import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/money.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/statistics_service.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/share_card.dart';
import 'expense_charts.dart';

/// 消费年报：这一年为它花的钱——总额/笔数/月均、分类排行、
/// 月度走势与最大单笔；金色仪式主视觉，可导出长图分享。
class ExpenseYearbookPage extends ConsumerStatefulWidget {
  const ExpenseYearbookPage({super.key, this.year});

  final int? year;

  @override
  ConsumerState<ExpenseYearbookPage> createState() =>
      _ExpenseYearbookPageState();
}

class _ExpenseYearbookPageState extends ConsumerState<ExpenseYearbookPage> {
  final _cardKey = GlobalKey();
  late int year = widget.year ?? DateTime.now().year;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final expenses =
        (ref.watch(expensesProvider).valueOrNull ?? const <Expense>[])
            .where((e) => e.date.year == year && !e.isDeleted)
            .toList();
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];

    final total = expenses.fold<int>(0, (s, e) => s + e.amount);
    final slices = StatisticsService.byCategory(expenses);
    final trend = StatisticsService.monthlyTrend(
      expenses,
      months: 12,
      now: DateTime(year, 12, 31),
    );
    final maxMonthTotal = trend.isEmpty
        ? 0
        : trend.map((t) => t.total).reduce((a, b) => a > b ? a : b);
    final maxMonthLabel = trend
        .where((t) => t.total == maxMonthTotal)
        .map((t) => '${t.month}月')
        .firstOrNull;
    // 月均口径与下方趋势图一致（都按 12 月看整年），复用统计服务。
    final monthlyAvg = StatisticsService.monthlyAverage(
      expenses,
      months: 12,
      now: DateTime(year, 12, 31),
    );
    // 「最大的一笔」按金额取最大——列表顺序不是按金额排的，不能取 first
    // （否则实际展示的是最近一笔）。空列表保持 null。
    final biggest = expenses.isEmpty
        ? null
        : expenses.reduce((a, b) => b.amount > a.amount ? b : a);

    String petName(String? id) {
      for (final pet in pets) {
        if (pet.id == id) return pet.name;
      }
      return '';
    }

    final nowYear = DateTime.now().year;

    return PageScaffold(
      title: '年度账单',
      showBack: true,
      actions: [
        IconButton(
          tooltip: '上一年',
          icon: const Icon(PhosphorIconsBold.caretLeft),
          onPressed: () => setState(() => year--),
        ),
        IconButton(
          tooltip: '下一年',
          icon: const Icon(PhosphorIconsBold.caretRight),
          onPressed: year >= nowYear ? null : () => setState(() => year++),
        ),
        IconButton(
          tooltip: '分享长图',
          icon: const Icon(PhosphorIconsDuotone.share),
          onPressed: expenses.isEmpty
              ? null
              : () async {
                  HapticFeedback.mediumImpact();
                  await ShareCard.shareBoundary(
                    _cardKey,
                    fileName: 'expense_yearbook_$year.png',
                  );
                },
        ),
      ],
      body: expenses.isEmpty
          ? EmptyView(
              icon: PhosphorIconsDuotone.coins,
              title: '$year 年还没有消费',
              subtitle: '记下花销，这里会汇总一整年',
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 24),
              child: RepaintBoundary(
                key: _cardKey,
                child: Container(
                  color: p.canvas,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PawBand(
                        curve: 16,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$year 年为它们花了',
                                style: AppTheme.cardTitle(
                                  AppTheme.onFill,
                                ).copyWith(fontSize: 17),
                              ),
                              const SizedBox(height: 4),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  Money.format(total),
                                  style: AppTheme.displayNumber(
                                    AppTheme.onFill,
                                    size: 64,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${expenses.length} 笔，平均每月 ${Money.format(monthlyAvg)}',
                                style: AppTheme.body(AppTheme.onFill),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('花在哪', style: AppTheme.title(p.textPrimary)),
                            const SizedBox(height: 4),
                            CategoryBars(
                              items: [
                                for (final s in slices) (s.category, s.total),
                              ],
                            ),
                            const SizedBox(height: 22),
                            Text('每个月', style: AppTheme.title(p.textPrimary)),
                            if (maxMonthLabel != null)
                              Text(
                                '$maxMonthLabel花得最多，${Money.format(maxMonthTotal)}',
                                style: AppTheme.body(p.textSecondary),
                              ),
                            const SizedBox(height: 12),
                            MonthBars(
                              totals: {for (final t in trend) t.month: t.total},
                            ),
                            if (biggest != null) ...[
                              const SizedBox(height: 22),
                              Text(
                                '最大的一笔',
                                style: AppTheme.title(p.textPrimary),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          biggest.title,
                                          style: AppTheme.body(
                                            p.textPrimary,
                                          ).copyWith(fontSize: 16),
                                        ),
                                        Text(
                                          [
                                            '${biggest.date.month}月${biggest.date.day}日',
                                            biggest.category.label,
                                            if (petName(
                                              biggest.petId,
                                            ).isNotEmpty)
                                              petName(biggest.petId),
                                          ].join('，'),
                                          style: AppTheme.footnote(
                                            p.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    Money.format(biggest.amount),
                                    style: AppTheme.bigNumber(
                                      p.textPrimary,
                                      size: 24,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
