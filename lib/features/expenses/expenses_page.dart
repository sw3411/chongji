import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/money.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/statistics_service.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';
import 'expense_charts.dart';

/// 账本：一个月花了多少、花在哪、每一笔；点分类或月份柱子可以往下看。
class ExpensesPage extends ConsumerStatefulWidget {
  const ExpensesPage({super.key});

  @override
  ConsumerState<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends ConsumerState<ExpensesPage> {
  late DateTime _month;

  /// 宠物筛选：null 表示全部（含全体共同消费）。
  String? _selectedPetId;

  /// 只看这一类的明细；再点一次取消。
  ExpenseCategory? _drillCategory;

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

    final monthExpenses =
        scopedExpenses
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

    // 换到没有这一类的月份时自动放开筛选。
    final drill = slices.any((s) => s.category == _drillCategory)
        ? _drillCategory
        : null;
    final filteredDetails = drill == null
        ? monthExpenses
        : monthExpenses.where((e) => e.category == drill).toList();

    return PageScaffold(
      title: '账本',
      showBack: true,
      actions: [
        const SyncButton(),
        IconButton(
          icon: const Icon(PhosphorIconsBold.plus),
          tooltip: '记一笔',
          onPressed: () => context.push('/expense/new'),
        ),
      ],
      body: allExpenses.isEmpty
          ? EmptyView(
              icon: PhosphorIconsDuotone.wallet,
              title: '还没有消费记录',
              subtitle: '买粮、看病、洗澡，记下来就知道钱花在哪',
              action: FilledButton(
                onPressed: () => context.push('/expense/new'),
                child: const Text('记第一笔'),
              ),
            )
          : RefreshIndicator.adaptive(
              onRefresh: () => manualSyncCurrentPet(ref, context),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                children: [
                  if (pets.length > 1) ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          SelectChip(
                            '全部',
                            selected: activePetId == null,
                            onSelected: (_) =>
                                setState(() => _selectedPetId = null),
                          ),
                          for (final pet in pets) ...[
                            const SizedBox(width: 8),
                            SelectChip(
                              pet.name,
                              selected: activePetId == pet.id,
                              onSelected: (_) =>
                                  setState(() => _selectedPetId = pet.id),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  Row(
                    children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '${_month.month}',
                                style: AppTheme.displayNumber(
                                  p.textPrimary,
                                  size: 40,
                                ),
                              ),
                              TextSpan(
                                text: ' 月  ${_month.year}',
                                style: AppTheme.body(p.textSecondary),
                              ),
                            ],
                          ),
                          maxLines: 1,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(PhosphorIconsBold.caretLeft, size: 20),
                        tooltip: '上个月',
                        onPressed: () => _turn(-1),
                      ),
                      IconButton(
                        icon: const Icon(
                          PhosphorIconsBold.caretRight,
                          size: 20,
                        ),
                        tooltip: '下个月',
                        onPressed: _isCurrentMonth() ? null : () => _turn(1),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      Money.format(total),
                      style: AppTheme.displayNumber(p.textPrimary),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      '${monthExpenses.length} 笔',
                      if (lastTotal > 0 && total > 0)
                        total == lastTotal
                            ? '和上月一样多'
                            : '比上月${total > lastTotal ? '多' : '少'} ${Money.formatCompact((total - lastTotal).abs())}',
                      if (avg > 0) '平均每月 ${Money.formatCompact(avg)}',
                    ].join('，'),
                    style: AppTheme.body(p.textSecondary),
                  ),
                  // 预算是所有宠物合计的，只在「全部」里显示。
                  if (activePetId == null) ...[
                    const SizedBox(height: 14),
                    _BudgetStrip(
                      spentCents: total,
                      budgetCents: budgetCents,
                      onEdit: () => _openBudgetSheet(budgetCents),
                    ),
                  ],
                  if (slices.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    Text('花在哪', style: AppTheme.title(p.textPrimary)),
                    const SizedBox(height: 10),
                    SoftCard(
                      children: [
                        CategoryBars(
                          items: [
                            for (final s in slices) (s.category, s.total),
                          ],
                          selected: drill,
                          onTap: (c) => setState(
                            () => _drillCategory = drill == c ? null : c,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (trend.where((t) => t.total > 0).length >= 2) ...[
                    const SizedBox(height: 22),
                    Text(
                      '${_month.year} 年每个月',
                      style: AppTheme.title(p.textPrimary),
                    ),
                    const SizedBox(height: 10),
                    SoftCard(
                      padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
                      children: [
                        MonthBars(
                          totals: {for (final t in trend) t.month: t.total},
                          selected: _month.month,
                          onTap: (m) {
                            final to = DateTime(_month.year, m);
                            if (to.isAfter(DateTime.now())) return;
                            setState(() => _month = to);
                          },
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          drill == null ? '每一笔' : '${drill.label}的每一笔',
                          style: AppTheme.title(p.textPrimary),
                        ),
                      ),
                      if (drill != null)
                        TextButton(
                          onPressed: () =>
                              setState(() => _drillCategory = null),
                          child: const Text('看全部'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (filteredDetails.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(
                        '这个月还没有花销',
                        style: AppTheme.body(p.textSecondary),
                      ),
                    )
                  else
                    SoftCard(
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
                                PhosphorIconsBold.trashSimple,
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
                  const SizedBox(height: 14),
                  SoftCard(
                    children: [
                      LineRow(
                        '年度账单',
                        detail: '${_month.year}',
                        onTap: () => context.push(
                          '/expenses/yearbook',
                          extra: _month.year,
                        ),
                      ),
                      LineRow(
                        '导出表格',
                        detail: 'CSV，全部花销',
                        onTap: () async {
                          await ref.read(backupServiceProvider).exportCsv(
                            allExpenses,
                            {for (final pet in pets) pet.id: pet.name},
                          );
                          if (context.mounted) showAutoToast(context, '已导出');
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }

  void _turn(int by) =>
      setState(() => _month = DateTime(_month.year, _month.month + by));

  Future<void> _openBudgetSheet(int? currentCents) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _BudgetEditorSheet(
        initialCents: currentCents,
        onSave: (cents) async {
          await ref.read(monthlyBudgetProvider.notifier).setBudget(cents);
          if (mounted) {
            showAutoToast(context, cents == null ? '已取消预算' : '已更新预算');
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
    if (petId == null) return '全家共用';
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
    final budget = budgetCents;
    if (budget == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(onPressed: onEdit, child: const Text('定个每月预算')),
      );
    }
    final ratio = budget <= 0 ? 0.0 : spentCents / budget;
    final over = spentCents > budget;
    final left = (budget - spentCents).abs();
    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    over
                        ? '超出预算 ${Money.formatCompact(left)}'
                        : '预算还剩 ${Money.formatCompact(left)}',
                    style: AppTheme.cardTitle(p.textPrimary),
                  ),
                ),
                Text(
                  '共 ${Money.formatCompact(budget)}，改',
                  style: AppTheme.subhead(p.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // 快用完或超了就是「该留意了」，和别处一样用黄色。
            LinearProgressIndicator(
              value: ratio.clamp(0.0, 1.0),
              minHeight: 10,
              backgroundColor: p.surfaceAlt,
              color: ratio >= 0.85 ? p.due : p.buttonBg,
            ),
          ],
        ),
      ),
    );
  }
}

class _BudgetEditorSheet extends StatefulWidget {
  const _BudgetEditorSheet({required this.initialCents, required this.onSave});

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
          Text('每月预算', style: AppTheme.title(p.textPrimary)),
          const SizedBox(height: 4),
          Text('所有宠物加起来，每个月打算花多少', style: AppTheme.footnote(p.textSecondary)),
          const SizedBox(height: 16),
          UnitInput(
            controller: _ctl,
            label: '金额',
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
                  child: const Text('取消预算'),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: () async {
                    final yuan = double.tryParse(_ctl.text.trim());
                    final cents = (yuan == null || yuan <= 0)
                        ? null
                        : (yuan * 100).round();
                    Navigator.pop(context);
                    await widget.onSave(cents);
                  },
                  child: const Text('保存'),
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
    final e = expense;
    final facts = [
      e.category.label,
      if (petName.isNotEmpty) petName,
      if (e.relatedRecordId != null) '来自就诊记录',
      if (e.notes?.trim().isNotEmpty ?? false) e.notes!.trim(),
    ].join('，');
    return InkWell(
      onTap: () => context.push('/expense/${e.id}/edit'),
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 56),
              child: Text(
                '${e.date.month}.${e.date.day}',
                style: AppTheme.bigNumber(p.textPrimary, size: 17),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.body(p.textPrimary).copyWith(fontSize: 16),
                  ),
                  Text(
                    facts,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              Money.format(e.amount),
              style: AppTheme.bigNumber(p.textPrimary, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
