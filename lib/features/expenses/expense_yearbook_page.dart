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
import '../../shared/widgets/common.dart';
import '../../shared/widgets/share_card.dart';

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
      title: '$year 年账单',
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
              subtitle: '记一笔后，年底这里就是你的年账单 💰',
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: RepaintBoundary(
                key: _cardKey,
                child: Container(
                  color: p.canvas,
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 标题区（金色仪式）
                      Row(
                        children: [
                          Icon(
                            PhosphorIconsDuotone.coins,
                            size: 20,
                            color: p.gold,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '$year · 这一年为它花的钱',
                              style: AppTheme.largeTitle(p.textPrimary, size: 24),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '每一笔都是陪伴的痕迹',
                        style: AppTheme.subhead(p.textSecondary),
                      ),
                      const SizedBox(height: 18),

                      // 2×2 Bento 大数字带
                      Row(
                        children: [
                          _stat(p, Money.format(total), '总支出'),
                          const SizedBox(width: 10),
                          _stat(p, expenses.length.toString(), '笔'),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _stat(p, Money.format(monthlyAvg), '月均'),
                          const SizedBox(width: 10),
                          _stat(
                            p,
                            maxMonthLabel == null
                                ? '—'
                                : '$maxMonthLabel ${Money.format(maxMonthTotal)}',
                            '最阔气的一个月',
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),

                      // 分类排行
                      if (slices.isNotEmpty) ...[
                        _sectionLabel(p, '钱都花在哪'),
                        const SizedBox(height: 10),
                        for (var i = 0; i < slices.length && i < 6; i++)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 26,
                                  child: Text(
                                    '${i + 1}',
                                    style: AppTheme.captionSm(p.textTertiary)
                                        .copyWith(
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ),
                                SizedBox(
                                  width: 58,
                                  child: Text(
                                    slices[i].category.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.footnote(p.textPrimary),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: total == 0
                                          ? 0
                                          : (slices[i].total / total).clamp(
                                              0.0,
                                              1.0,
                                            ),
                                      minHeight: 8,
                                      backgroundColor: p.divider,
                                      color: p.gold.withValues(
                                        alpha: 1 - i * 0.12,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 96,
                                  child: Text(
                                    '${Money.format(slices[i].total)}'
                                    ' · ${slices[i].pct.round()}%',
                                    textAlign: TextAlign.end,
                                    style: AppTheme.footnote(p.textPrimary)
                                        .copyWith(
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 20),
                      ],

                      // 月度走势（12 柱迷你）
                      if (maxMonthTotal > 0) ...[
                        _sectionLabel(p, '月度走势'),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 104,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (var m = 1; m <= 12; m++) ...[
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      // 柱高按剩余空间比例算，大字号下也不会溢出。
                                      Expanded(
                                        child: FractionallySizedBox(
                                          alignment: Alignment.bottomCenter,
                                          widthFactor: 1,
                                          heightFactor:
                                              0.05 +
                                              0.95 *
                                                  (trend
                                                          .where(
                                                            (t) => t.month == m,
                                                          )
                                                          .firstOrNull
                                                          ?.total ??
                                                      0) /
                                                  maxMonthTotal,
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              color: p.gold.withValues(
                                                alpha: 0.75,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(3),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        '$m',
                                        style: AppTheme.captionSm(
                                          p.textTertiary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (m != 12) const SizedBox(width: 3),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],

                      // 最大单笔
                      if (biggest != null) ...[
                        _sectionLabel(p, '最大的一笔'),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(
                              AppTheme.cardRadius,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: p.goldSoft,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  PhosphorIconsDuotone.crownSimple,
                                  size: 20,
                                  color: p.goldText,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      biggest.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.cardTitle(p.textPrimary),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${biggest.date.month}月${biggest.date.day}日'
                                      '${petName(biggest.petId).isEmpty ? '' : ' · ${petName(biggest.petId)}'}'
                                      ' · ${biggest.category.label}',
                                      style: AppTheme.captionSm(
                                        p.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                Money.format(biggest.amount),
                                style: AppTheme.bigNumber(
                                  p.goldText,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _stat(ChongjiPalette p, String value, String label) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: p.goldSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: p.gold.withValues(alpha: 0.22),
            width: 0.8,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                maxLines: 1,
                style: AppTheme.bigNumber(p.goldText, size: 18),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.captionSm(p.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(ChongjiPalette p, String text) =>
      Text(text, style: AppTheme.label(p.textSecondary));
}
