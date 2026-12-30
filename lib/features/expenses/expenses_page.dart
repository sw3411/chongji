import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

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

/// 账本页：宠物筛选 + 月度汇总与预算 + 分类环形/条形联动占比 + 趋势 + 明细。
class ExpensesPage extends ConsumerStatefulWidget {
  const ExpensesPage({super.key});

  @override
  ConsumerState<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends ConsumerState<ExpensesPage> {
  late DateTime _month;

  /// 宠物筛选：null 表示全部（含全体共同消费）。
  String? _selectedPetId;

  /// 分类钻取：点击占比条或环形扇区只看该分类明细（再点取消）。
  ExpenseCategory? _drillCategory;

  /// 图表触摸高亮的分类下标。
  int _touchedPieIndex = -1;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final allExpenses =
        ref.watch(expensesProvider).valueOrNull ?? const <Expense>[];
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final budgetCents = ref.watch(monthlyBudgetProvider);

    // 若选中的宠物已被删则回退为全部。
    final activePetId =
        _selectedPetId != null && pets.any((pet) => pet.id == _selectedPetId)
            ? _selectedPetId
            : null;
    final scopedExpenses = activePetId == null
        ? allExpenses
        : allExpenses.where((e) => e.petId == activePetId).toList();

    final monthExpenses = scopedExpenses
        .where(
          (e) => e.date.year == _month.year && e.date.month == _month.month,
        )
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final total = monthExpenses.fold(0, (s, e) => s + e.amount);
    final slices = StatisticsService.byCategory(monthExpenses);
    final trend = StatisticsService.monthlyTrend(
      scopedExpenses.where((e) => e.date.year == _month.year).toList(),
      months: 12,
      now: _month,
    );
    final avg = StatisticsService.monthlyAverage(scopedExpenses, now: _month);

    final lastMonth = DateTime(_month.year, _month.month - 1);
    final lastTotal = scopedExpenses
        .where(
          (e) =>
              e.date.year == lastMonth.year && e.date.month == lastMonth.month,
        )
        .fold(0, (s, e) => s + e.amount);

    final filteredDetails = _drillCategory == null
        ? monthExpenses
        : monthExpenses.where((e) => e.category == _drillCategory).toList();

    return PageScaffold(
      title: '账本',
      showBack: true,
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
          onPressed: allExpenses.isEmpty
              ? null
              : () async {
                  await ref.read(backupServiceProvider).exportCsv(allExpenses, {
                    for (final pet in pets) pet.id: pet.name,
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
      body: allExpenses.isEmpty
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
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  if (pets.length > 1) ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          SelectChip(
                            '全部',
                            selected: activePetId == null,
                            onSelected: (_) => setState(() {
                              _selectedPetId = null;
                              _touchedPieIndex = -1;
                            }),
                          ),
                          for (final pet in pets) ...[
                            const SizedBox(width: 8),
                            SelectChip(
                              pet.name,
                              selected: activePetId == pet.id,
                              onSelected: (_) => setState(() {
                                _selectedPetId = pet.id;
                                _touchedPieIndex = -1;
                              }),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // 月份切换 + 月度总览卡片（含预算条）。
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              IconButton(
                                icon: const Icon(PhosphorIconsBold.caretLeft),
                                tooltip: '上个月',
                                onPressed: () => setState(() {
                                  _month =
                                      DateTime(_month.year, _month.month - 1);
                                  _touchedPieIndex = -1;
                                }),
                              ),
                              Expanded(
                                child: Center(
                                  child: Text(
                                    Fmt.monthCn(_month),
                                    style: AppTheme.title(p.textPrimary),
                                  ),
                                ),
                              ),
                              IconButton(
                                icon:
                                    const Icon(PhosphorIconsBold.caretRight),
                                tooltip: '下个月',
                                onPressed: _isCurrentMonth()
                                    ? null
                                    : () => setState(() {
                                          _month = DateTime(
                                              _month.year, _month.month + 1);
                                          _touchedPieIndex = -1;
                                        }),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            Money.format(total),
                            style:
                                AppTheme.displayNumber(p.textPrimary, size: 38),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '本月 ${monthExpenses.length} 笔 · 月均 ${Money.formatCompact(avg)}',
                            style: AppTheme.subhead(p.textSecondary),
                          ),
                          if (lastTotal > 0) ...[
                            const SizedBox(height: 4),
                            Builder(
                              builder: (_) {
                                final diff = total - lastTotal;
                                final pct = (diff / lastTotal * 100).abs();
                                final up = diff >= 0;
                                return Text(
                                  '较上月 ${up ? "↑" : "↓"} ${Money.formatCompact(diff.abs())}'
                                  '（${pct.toStringAsFixed(0)}%）',
                                  style: AppTheme.captionSm(
                                    total == 0
                                        ? p.textSecondary
                                        : up
                                            ? p.danger
                                            : p.success,
                                  ).copyWith(fontWeight: FontWeight.w600),
                                );
                              },
                            ),
                          ],
                          // 仅展示全部宠物时关联月度总预算，避免单宠口径歧义。
                          if (activePetId == null) ...[
                            const SizedBox(height: 14),
                            Divider(height: 1, color: p.divider),
                            const SizedBox(height: 12),
                            _BudgetStrip(
                              spentCents: total,
                              budgetCents: budgetCents,
                              onEdit: () => _openBudgetSheet(budgetCents),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  if (slices.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '分类占比',
                                  style: AppTheme.cardTitle(p.textPrimary),
                                ),
                                const Spacer(),
                                Text(
                                  '点击可筛选明细',
                                  style: AppTheme.captionSm(p.textTertiary),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 108,
                                  height: 108,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      PieChart(
                                        PieChartData(
                                          sectionsSpace: 2,
                                          centerSpaceRadius: 30,
                                          startDegreeOffset: -90,
                                          pieTouchData: PieTouchData(
                                            touchCallback: (ev, res) {
                                              if (!ev
                                                      .isInterestedForInteractions ||
                                                  res == null ||
                                                  res.touchedSection == null) {
                                                setState(
                                                    () => _touchedPieIndex = -1);
                                                return;
                                              }
                                              final idx = res.touchedSection!
                                                  .touchedSectionIndex;
                                              setState(
                                                  () => _touchedPieIndex = idx);
                                              if (ev is FlTapUpEvent &&
                                                  idx >= 0 &&
                                                  idx < slices.length &&
                                                  idx < 8) {
                                                HapticFeedback.selectionClick();
                                                final cat =
                                                    slices[idx].category;
                                                setState(
                                                  () => _drillCategory =
                                                      _drillCategory == cat
                                                          ? null
                                                          : cat,
                                                );
                                              }
                                            },
                                          ),
                                          sections: [
                                            for (var i = 0;
                                                i < slices.length && i < 8;
                                                i++)
                                              PieChartSectionData(
                                                value:
                                                    slices[i].total.toDouble(),
                                                title: '',
                                                radius: (_touchedPieIndex == i ||
                                                        _drillCategory ==
                                                            slices[i].category)
                                                    ? 20
                                                    : 15,
                                                color: expenseCategoryColor(
                                                        slices[i].category, p)
                                                    .withValues(
                                                  alpha: (_drillCategory ==
                                                              null ||
                                                          _drillCategory ==
                                                              slices[i].category)
                                                      ? 1.0
                                                      : 0.35,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            _drillCategory?.label ?? 'TOP 1',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style:
                                                AppTheme.captionSm(p.textTertiary),
                                          ),
                                          Text(
                                            _drillCategory != null
                                                ? '${((slices.where((s) => s.category == _drillCategory).firstOrNull?.total ?? 0) / (total == 0 ? 1 : total) * 100).round()}%'
                                                : '${(slices.first.total / (total == 0 ? 1 : total) * 100).round()}%',
                                            style: AppTheme.bigNumber(
                                              p.textPrimary,
                                              size: 15,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    children: [
                                      for (final s in slices.take(8))
                                        InkWell(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            setState(
                                              () => _drillCategory =
                                                  _drillCategory == s.category
                                                      ? null
                                                      : s.category,
                                            );
                                          },
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 4,
                                              horizontal: 4,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Container(
                                                      width: 8,
                                                      height: 8,
                                                      decoration: BoxDecoration(
                                                        color:
                                                            expenseCategoryColor(
                                                                s.category, p),
                                                        shape: BoxShape.circle,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Expanded(
                                                      child: Text(
                                                        s.category.label,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: AppTheme.footnote(
                                                          _drillCategory ==
                                                                  s.category
                                                              ? p.accentText
                                                              : p.textPrimary,
                                                        ).copyWith(
                                                          fontWeight:
                                                              _drillCategory ==
                                                                      s.category
                                                                  ? FontWeight
                                                                      .w700
                                                                  : FontWeight
                                                                      .w500,
                                                        ),
                                                      ),
                                                    ),
                                                    // 金额变长时等比缩小，不顶破一行。
                                                    Expanded(
                                                      flex: 2,
                                                      child: FittedBox(
                                                        fit: BoxFit.scaleDown,
                                                        alignment: Alignment
                                                            .centerRight,
                                                        child: Text(
                                                      '${total == 0 ? 0 : (s.total / total * 100).round()}% · ${Money.formatCompact(s.total)}',
                                                      style: AppTheme.captionSm(
                                                        p.textSecondary,
                                                      ).copyWith(
                                                        fontFeatures: const [
                                                          FontFeature
                                                              .tabularFigures(),
                                                        ],
                                                      ),
                                                    ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 4),
                                                ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                  child:
                                                      LinearProgressIndicator(
                                                    value: total == 0
                                                        ? 0
                                                        : (s.total / total)
                                                            .clamp(0.0, 1.0),
                                                    minHeight: 5,
                                                    backgroundColor:
                                                        p.surfaceAlt,
                                                    color: expenseCategoryColor(
                                                      s.category,
                                                      p,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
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
                            Row(
                              children: [
                                Text(
                                  '月度趋势',
                                  style: AppTheme.cardTitle(p.textPrimary),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '点按柱子可切月',
                                  style: AppTheme.captionSm(p.textTertiary),
                                ),
                                const Spacer(),
                                if (avg > 0)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: p.goldSoft,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '月均 ${Money.formatCompact(avg)}',
                                      style: AppTheme.captionSm(p.goldText)
                                          .copyWith(
                                              fontWeight: FontWeight.w600),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              height: 126,
                              child: BarChart(
                                BarChartData(
                                  gridData: FlGridData(
                                    show: true,
                                    drawVerticalLine: false,
                                    horizontalInterval: avg > 0
                                        ? (avg / 100.0).clamp(1.0, 1000000.0)
                                        : null,
                                    getDrawingHorizontalLine: (_) => FlLine(
                                      color: p.divider,
                                      strokeWidth: 0.7,
                                    ),
                                  ),
                                  borderData: FlBorderData(show: false),
                                  extraLinesData: avg > 0
                                      ? ExtraLinesData(
                                          horizontalLines: [
                                            HorizontalLine(
                                              y: avg / 100.0,
                                              color: p.goldText
                                                  .withValues(alpha: 0.65),
                                              strokeWidth: 1.2,
                                              dashArray: const [4, 4],
                                            ),
                                          ],
                                        )
                                      : const ExtraLinesData(),
                                  barTouchData: BarTouchData(
                                    enabled: true,
                                    touchCallback: (event, response) {
                                      if (event is FlTapUpEvent &&
                                          response?.spot != null) {
                                        final idx =
                                            response!.spot!.touchedBarGroupIndex;
                                        if (idx >= 0 && idx < trend.length) {
                                          final targetMonth = DateTime(
                                            trend[idx].year,
                                            trend[idx].month,
                                          );
                                          if (targetMonth.year != _month.year ||
                                              targetMonth.month !=
                                                  _month.month) {
                                            HapticFeedback.selectionClick();
                                            setState(() {
                                              _month = targetMonth;
                                              _touchedPieIndex = -1;
                                            });
                                          }
                                        }
                                      }
                                    },
                                    touchTooltipData: BarTouchTooltipData(
                                      getTooltipColor: (_) =>
                                          p.textPrimary.withValues(alpha: 0.9),
                                      tooltipPadding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      getTooltipItem: (group, _, rod, __) {
                                        final idx = group.x;
                                        if (idx < 0 || idx >= trend.length) {
                                          return null;
                                        }
                                        return BarTooltipItem(
                                          '${trend[idx].month}月\n${Money.format(trend[idx].total)}',
                                          TextStyle(
                                            color: p.surface,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                  titlesData: FlTitlesData(
                                    topTitles: const AxisTitles(),
                                    rightTitles: const AxisTitles(),
                                    leftTitles: const AxisTitles(),
                                    bottomTitles: AxisTitles(
                                      sideTitles: SideTitles(
                                        showTitles: true,
                                        reservedSize: 22,
                                        getTitlesWidget: (v, _) {
                                          final i = v.toInt();
                                          if (i < 0 || i >= trend.length) {
                                            return const SizedBox.shrink();
                                          }
                                          final isSel =
                                              trend[i].month == _month.month;
                                          return Padding(
                                            padding:
                                                const EdgeInsets.only(top: 4),
                                            child: Text(
                                              '${trend[i].month}月',
                                              style: AppTheme.captionSm(
                                                isSel
                                                    ? p.accentText
                                                    : p.textSecondary,
                                              ).copyWith(
                                                fontWeight: isSel
                                                    ? FontWeight.w700
                                                    : FontWeight.w400,
                                              ),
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
                                            color: trend[i].month == _month.month
                                                ? p.accent
                                                : p.accent
                                                    .withValues(alpha: 0.28),
                                            width: 14,
                                            borderRadius:
                                                BorderRadius.circular(4),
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

                  if (_drillCategory != null) ...[
                    const SizedBox(height: 12),
                    StatusBanner(
                      message:
                          '正在筛选「${_drillCategory!.label}」· ${filteredDetails.length} 笔',
                      tone: StatusBannerTone.info,
                      icon: PhosphorIconsDuotone.funnel,
                      actionLabel: '清除筛选',
                      onAction: () => setState(() => _drillCategory = null),
                    ),
                  ],

                  AppSectionHeader(
                    title: '明细',
                    icon: PhosphorIconsDuotone.receipt,
                    badge: '${filteredDetails.length}',
                  ),
                  if (filteredDetails.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            _drillCategory == null
                                ? '本月还没有消费'
                                : '本月该分类下还没有消费',
                            style: AppTheme.subhead(p.textSecondary),
                          ),
                        ),
                      ),
                    )
                  else
                    GroupedCard(
                      dividerIndent: 68,
                      children: [
                        for (final e in filteredDetails)
                          Dismissible(
                            key: ValueKey('exp-${e.id}'),
                            direction: DismissDirection.endToStart,
                            confirmDismiss: (_) =>
                                ensureWritable(ref, context, e.petId),
                            background: Container(
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 20),
                              color: p.danger,
                              child: const Icon(
                                PhosphorIconsDuotone.trashSimple,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                            onDismissed: (_) async {
                              final backup = e;
                              HapticFeedback.mediumImpact();
                              await ref
                                  .read(expenseRepoProvider)
                                  .delete(backup.id);
                              autoPushIfNeeded(ref, backup.petId);
                              if (context.mounted) {
                                showAutoToast(
                                  context,
                                  '已删除「${backup.title}」',
                                  actionLabel: '撤销',
                                  onAction: () async {
                                    await ref
                                        .read(expenseRepoProvider)
                                        .upsert(backup);
                                    autoPushIfNeeded(ref, backup.petId);
                                  },
                                );
                              }
                            },
                            child: _ExpenseRow(
                              expense: e,
                              petName: _petName(e.petId, pets),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }

  Future<void> _openBudgetSheet(int? currentCents) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      isScrollControlled: true,
      builder: (_) => _BudgetEditorSheet(
        initialCents: currentCents,
        onSave: (cents) async {
          await ref.read(monthlyBudgetProvider.notifier).setBudget(cents);
          if (mounted) {
            showAutoToast(
              context,
              cents == null ? '已清除月度预算' : '已更新月度预算',
            );
          }
        },
      ),
    );
  }

  bool _isCurrentMonth() {
    final now = DateTime.now();
    return _month.year == now.year && _month.month == now.month;
  }

  static String _petName(String? petId, List<Pet> pets) {
    if (petId == null) return '全体';
    for (final pet in pets) {
      if (pet.id == petId) return pet.name;
    }
    return '';
  }
}

class _BudgetStrip extends StatelessWidget {
  const _BudgetStrip({
    required this.spentCents,
    required this.budgetCents,
    required this.onEdit,
  });

  final int spentCents;
  final int? budgetCents;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (budgetCents == null) {
      return InkWell(
        onTap: onEdit,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
          child: Row(
            children: [
              Icon(PhosphorIconsDuotone.target, size: 16, color: p.goldText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '设置月度预算，掌控花销节奏',
                  style: AppTheme.footnote(p.textSecondary),
                ),
              ),
              Text(
                '设置',
                style: AppTheme.footnote(p.accentText)
                    .copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      );
    }

    final budget = budgetCents!;
    final ratio = budget <= 0 ? 0.0 : (spentCents / budget);
    final over = spentCents > budget;
    final barColor = over
        ? p.danger
        : ratio >= 0.85
            ? p.warning
            : p.success;
    final remain = budget - spentCents;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '月度预算 ${Money.formatCompact(budget)}',
              style: AppTheme.footnote(p.textSecondary),
            ),
            const Spacer(),
            Text(
              over
                  ? '已超支 ${Money.formatCompact(-remain)}'
                  : '剩余 ${Money.formatCompact(remain)}',
              style: AppTheme.captionSm(barColor)
                  .copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 10),
            InkWell(
              onTap: onEdit,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  '调整',
                  style: AppTheme.captionSm(p.accentText)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: ratio.clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: p.surfaceAlt,
            color: barColor,
          ),
        ),
      ],
    );
  }
}

class _BudgetEditorSheet extends StatefulWidget {
  const _BudgetEditorSheet({
    required this.initialCents,
    required this.onSave,
  });

  final int? initialCents;
  final Future<void> Function(int? cents) onSave;

  @override
  State<_BudgetEditorSheet> createState() => _BudgetEditorSheetState();
}

class _BudgetEditorSheetState extends State<_BudgetEditorSheet> {
  late final TextEditingController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = TextEditingController(
      text: widget.initialCents == null
          ? ''
          : Money.toDecimalString(widget.initialCents!),
    );
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 8, 20, 24 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('设置月度预算', style: AppTheme.title(p.textPrimary)),
          const SizedBox(height: 4),
          Text(
            '用于在「全部」账本视图展示每月花销进度',
            style: AppTheme.footnote(p.textSecondary),
          ),
          const SizedBox(height: 16),
          UnitInput(
            controller: _ctl,
            label: '每月预算金额',
            hint: '例如 1500',
            currencyPrefix: '¥',
            unit: '元/月',
            autofocus: true,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in const [500, 1000, 2000, 3000])
                SelectChip(
                  '¥$preset',
                  selected: _ctl.text.trim() == '$preset',
                  onSelected: (_) => setState(() => _ctl.text = '$preset'),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              if (widget.initialCents != null) ...[
                OutlinedButton(
                  onPressed: () async {
                    Navigator.pop(context);
                    await widget.onSave(null);
                  },
                  child: const Text('清除预算'),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: () async {
                    final yuan = double.tryParse(_ctl.text.trim());
                    final cents =
                        (yuan == null || yuan <= 0) ? null : (yuan * 100).round();
                    Navigator.pop(context);
                    await widget.onSave(cents);
                  },
                  child: const Text('保存预算'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ExpenseRow extends StatelessWidget {
  const _ExpenseRow({required this.expense, required this.petName});

  final Expense expense;
  final String petName;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = expenseCategoryColor(expense.category, p);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      onTap: () => context.push('/expense/${expense.id}/edit'),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(
          expenseCategoryIcon(expense.category),
          size: 20,
          color: color,
        ),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              expense.title,
              style: AppTheme.cardTitle(p.textPrimary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (expense.relatedRecordId != null) ...[
            const SizedBox(width: 5),
            Icon(PhosphorIconsDuotone.stethoscope, size: 14, color: p.accent),
          ],
        ],
      ),
      subtitle: Text(
        '${expense.category.label}'
        ' · ${Fmt.date(expense.date)}'
        '${expense.relatedRecordId != null ? " · 来自就诊记录" : ""}'
        '${petName.isEmpty ? "" : " · $petName"}'
        '${expense.notes == null || expense.notes!.isEmpty ? "" : " · ${expense.notes}"}',
        style: AppTheme.footnote(p.textSecondary),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        Money.format(expense.amount),
        style: AppTheme.bigNumber(p.textPrimary, size: 15.5),
      ),
    );
  }
}
