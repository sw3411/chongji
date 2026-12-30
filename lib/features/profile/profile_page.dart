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
import '../../domain/models/health_record.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/diet_calculator.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../diet/diet_page.dart' show dietPlansProvider;

/// 档案：它是谁、这个月花了多少、长期资料与设置的入口。
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  static const _months = [
    '一月', '二月', '三月', '四月', '五月', '六月', //
    '七月', '八月', '九月', '十月', '十一月', '十二月',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final pet = ref.watch(currentPetProvider);
    if (pet == null) {
      final loading = ref.watch(petsProvider).isLoading;
      return PageScaffold(
        title: '档案',
        body: loading
            ? loadingView
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: [
                  EmptyView(
                    icon: PhosphorIconsRegular.pawPrint,
                    title: '还没有宠物档案',
                    subtitle: '添加后可以记体重、疫苗、花费和照片',
                    action: FilledButton(
                      onPressed: () => context.push('/pet/new'),
                      child: const Text('添加宠物'),
                    ),
                  ),
                  SoftCard(
                    children: [
                      LineRow(
                        '家人与同步',
                        onTap: () => context.push('/settings/cloud'),
                      ),
                      LineRow('设置', onTap: () => context.push('/settings')),
                    ],
                  ),
                ],
              ),
      );
    }

    final now = DateTime.now();
    bool thisMonth(DateTime d) => d.year == now.year && d.month == now.month;
    final expenses =
        (ref.watch(expensesProvider).valueOrNull ?? const <Expense>[])
            .where(
              (e) => !e.isDeleted && e.petId == pet.id && thisMonth(e.date),
            )
            .toList();
    final records = ref
        .watch(currentPetRecordsProvider)
        .where((HealthRecord r) => thisMonth(r.date))
        .length;
    final moments =
        (ref.watch(momentsProvider(pet.id)).valueOrNull ?? const <Moment>[])
            .where((m) => !m.isDeleted && thisMonth(m.date))
            .length;
    final monthCount = records + moments + expenses.length;
    final plan = DietCalculator.effectivePlan(
      ref.watch(dietPlansProvider(pet.id)).valueOrNull ?? const <MealPlan>[],
      DateTime(now.year, now.month, now.day),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: p.canvas,
        body: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _Header(pet: pet),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
              child: Column(
                children: [
                  _MonthSpend(month: _months[now.month - 1], items: expenses),
                  const SizedBox(height: 14),
                  SoftCard(
                    children: [
                      LineRow(
                        '资料',
                        icon: PhosphorIconsFill.pawPrint,
                        detail: '生日、品种、项圈颜色',
                        onTap: () => context.push('/pet/${pet.id}'),
                      ),
                      LineRow(
                        '饮食计划',
                        icon: PhosphorIconsFill.bowlFood,
                        detail: plan == null
                            ? '还没有计划'
                            : '每天 ${plan.meals.length} 餐'
                                  '${plan.waterMl == null ? '' : '，饮水 ${plan.waterMl!.round()} 毫升'}',
                        onTap: () => context.push('/diet'),
                      ),
                      LineRow(
                        '就诊卡',
                        icon: PhosphorIconsFill.firstAidKit,
                        detail: '给医生看的一页',
                        onTap: () =>
                            context.push('/health/vetcard', extra: pet),
                      ),
                      LineRow(
                        '日历',
                        icon: PhosphorIconsFill.calendarBlank,
                        detail: monthCount == 0
                            ? '本月还没有记录'
                            : '${now.month} 月 $monthCount 条记录',
                        onTap: () => context.push('/calendar'),
                      ),
                      LineRow(
                        '年度回顾',
                        icon: PhosphorIconsFill.gift,
                        detail: '${now.year}',
                        onTap: () =>
                            context.push('/health/yearbook', extra: pet),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SoftCard(
                    children: [
                      LineRow(
                        '问 AI',
                        icon: PhosphorIconsFill.chatCircleDots,
                        detail: '结合它的记录回答',
                        onTap: () => context.push('/ai/chat'),
                      ),
                      LineRow(
                        '家人与同步',
                        icon: PhosphorIconsFill.usersThree,
                        detail: switch (ref
                            .watch(familySyncStatusProvider)
                            .valueOrNull) {
                          FamilySyncStatus.dirty => '有修改待同步',
                          FamilySyncStatus.synced => '已同步',
                          _ => '一起照顾它',
                        },
                        onTap: () => context.push('/settings/cloud'),
                      ),
                      LineRow(
                        '添加宠物',
                        icon: PhosphorIconsFill.plusCircle,
                        onTap: () => context.push('/pet/new'),
                      ),
                      LineRow(
                        '设置',
                        icon: PhosphorIconsFill.gearSix,
                        detail: '提醒、AI、备份',
                        onTap: () => context.push('/settings'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.pet});

  final Pet pet;

  static const double _tag = 136;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top = MediaQuery.paddingOf(context).top;
    final line = [
      pet.breed == null || pet.breed!.trim().isEmpty
          ? pet.speciesLabel
          : pet.breed!,
      if (pet.birthday != null) HealthCalculator.ageText(pet.birthday),
      if (pet.neutered) '已绝育',
    ].join('，');
    return Column(
      children: [
        Stack(
          alignment: Alignment.bottomCenter,
          children: [
            Column(
              children: [
                PawBand(
                  child: Container(
                    width: double.infinity,
                    height: top + 112,
                    alignment: Alignment.topRight,
                    padding: EdgeInsets.fromLTRB(20, top + 8, 16, 0),
                    child: PetSwitchPill(pet: pet),
                  ),
                ),
                const SizedBox(height: _tag / 2 - 6),
              ],
            ),
            Semantics(
              button: true,
              label: '编辑${pet.name}的资料',
              child: GestureDetector(
                onTap: () => context.push('/pet/${pet.id}/edit'),
                child: PetTag(
                  pet,
                  size: _tag,
                  border: BorderSide(color: p.canvas, width: 6),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              Text(
                pet.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.largeTitle(p.textPrimary, size: 32),
              ),
              const SizedBox(height: 4),
              Text(
                line,
                textAlign: TextAlign.center,
                style: AppTheme.body(p.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 本月花费：总额 + 一条按分类切开的色条（前两大类，其余归到「其他」）。
class _MonthSpend extends StatelessWidget {
  const _MonthSpend({required this.month, required this.items});

  final String month;
  final List<Expense> items;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final byCategory = <ExpenseCategory, int>{};
    for (final e in items) {
      byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amount;
    }
    final sorted = byCategory.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = sorted.fold<int>(0, (s, e) => s + e.value);
    final parts = <(String, int)>[
      for (final e in sorted.take(sorted.length == 3 ? 3 : 2))
        (e.key.label, e.value),
      if (sorted.length > 3)
        ('其他', sorted.skip(2).fold<int>(0, (s, e) => s + e.value)),
    ];
    final colors = [p.buttonBg, p.due, p.buttonBg.withValues(alpha: 0.35)];

    return GestureDetector(
      onTap: () => context.push('/expenses'),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  total == 0 ? '$month还没花钱' : '$month花了',
                  style: AppTheme.cardTitle(
                    p.textPrimary,
                  ).copyWith(fontSize: 17),
                ),
              ),
              if (total > 0)
                Text(
                  Money.format(total),
                  style: AppTheme.displayNumber(p.textPrimary, size: 34),
                )
              else
                Text('看账本', style: AppTheme.subhead(p.textSecondary)),
            ],
          ),
          if (total > 0) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: Row(
                children: [
                  for (var i = 0; i < parts.length; i++) ...[
                    if (i > 0) const SizedBox(width: 3),
                    Expanded(
                      // 占比太小时留 2% 宽，仍看得见。
                      flex: (parts[i].$2 / total * 100).ceil().clamp(2, 100),
                      child: ColoredBox(
                        color: colors[i],
                        child: const SizedBox(height: 16),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                for (var i = 0; i < parts.length; i++)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: colors[i],
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${parts[i].$1} ${Money.format(parts[i].$2)}',
                        style: AppTheme.subhead(p.textSecondary),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
