import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/ai/ai_client.dart';
import '../../core/constants/breeds.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/diet_calculator.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';

/// 饮食页：营养概览 + 今日饮水打卡 + 今日/明日喂食计划（含餐次打卡与手动编辑）+ AI 生成 + 历史计划。
class DietPage extends ConsumerStatefulWidget {
  const DietPage({super.key});

  @override
  ConsumerState<DietPage> createState() => _DietPageState();
}

class _DietPageState extends ConsumerState<DietPage> {
  bool _generating = false;
  String? _error;
  int _batchTotal = 1;
  int _batchDone = 0;

  @override
  Widget build(BuildContext context) {
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    if (pets.isEmpty) {
      return PageScaffold(
        title: '饮食',
        body: EmptyView(
          icon: PhosphorIconsDuotone.pawPrint,
          title: '先添加一只宠物吧',
          action: FilledButton(
            onPressed: () => context.push('/pet/new'),
            child: const Text('添加宠物'),
          ),
        ),
      );
    }

    final p = context.palette;
    final pet = ref.watch(currentPetProvider) ?? pets.first;
    final records = ref.watch(currentPetRecordsProvider);
    final profile = ref.watch(dietProfileProvider(pet.id)).valueOrNull;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final plans =
        ref.watch(dietPlansProvider(pet.id)).valueOrNull ?? const <MealPlan>[];
    final todayPlan = DietCalculator.effectivePlan(plans, today);
    final tomorrowPlan = DietCalculator.effectivePlan(plans, tomorrow);
    final history = plans.where((m) => m.date.isBefore(today)).toList();

    final careMap = ref.watch(dailyCareProvider);
    final care =
        careMap[DailyCareNotifier.entryKey(pet.id, today)] ??
            const DailyCareDay();

    final breed = findBreed(pet.breed, pet.species);
    final breedMidKg =
        breed == null ? null : (breed.minKg + breed.maxKg) / 2;
    final estimateKcal = DietCalculator.dailyKcal(
      pet,
      records,
      breedTypicalKg: breedMidKg,
    );
    final latestWeight = HealthCalculator.latestWeight(records)?.value;
    final refWeight = latestWeight ?? breedMidKg;
    final kibbleGrams = estimateKcal == null
        ? null
        : DietCalculator.kibbleGrams(estimateKcal);
    final waterMl = todayPlan?.waterMl ??
        (refWeight == null
            ? null
            : DietCalculator.waterMl(refWeight, pet.species));

    return PageScaffold(
      title: '饮食',
      leading: PetSwitcherChip(
        pet: pet,
        pets: pets,
        onSelect: (id) => ref.read(currentPetIdProvider.notifier).select(id),
        onAddPet: () => context.push('/pet/new'),
      ),
      actions: [
        const SyncButton(),
        IconButton(
          icon: Icon(
            PhosphorIconsDuotone.slidersHorizontal,
            color: p.textSecondary,
          ),
          tooltip: '饮食偏好',
          onPressed: () => context.push('/diet/preferences'),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 108),
        children: [
          _NutritionOverviewCard(
            pet: pet,
            estimateKcal: estimateKcal,
            kibbleGrams: kibbleGrams,
            waterGoalMl: waterMl,
            waterTakenMl: care.waterMl,
            profileSummary: profile == null
                ? '还没填饮食偏好（爱吃/过敏源），完善后计划更精准'
                : '${profile.foodType.label} · 每天${profile.mealsPerDay}餐'
                    '${profile.brand == null || profile.brand!.isEmpty ? "" : " · ${profile.brand}"}'
                    '${profile.allergens.isEmpty ? "" : " · 过敏:${profile.allergens.join("、")}"}',
            onOpenPreferences: () => context.push('/diet/preferences'),
            onAddWater: (delta) async {
              HapticFeedback.selectionClick();
              if (!await ensureWritable(ref, context, pet.id)) return;
              await ref
                  .read(dailyCareProvider.notifier)
                  .addWater(pet.id, delta, today);
              autoPushIfNeeded(ref, pet.id);
            },
            onResetWater: () async {
              final prevWater = care.waterMl;
              HapticFeedback.selectionClick();
              if (!await ensureWritable(ref, context, pet.id)) return;
              await ref
                  .read(dailyCareProvider.notifier)
                  .resetWater(pet.id, today);
              autoPushIfNeeded(ref, pet.id);
              if (prevWater > 0 && context.mounted) {
                showAutoToast(
                  context,
                  '已清零今日饮水（原 $prevWater ml）',
                  actionLabel: '撤销',
                  onAction: () async {
                    await ref
                        .read(dailyCareProvider.notifier)
                        .addWater(pet.id, prevWater, today);
                    autoPushIfNeeded(ref, pet.id);
                  },
                );
              }
            },
          ),
          AppSectionHeader(
            title: '喂食计划',
            icon: PhosphorIconsDuotone.bowlFood,
            iconColor: p.accentText,
            trailing: SectionLink(
              '手动制定',
              icon: PhosphorIconsDuotone.pencilSimple,
              onTap: () => _openManualSheet(pet, today, todayPlan),
            ),
          ),
          _PlanCard(
            label: '今天',
            date: today,
            plan: todayPlan,
            checkedMeals: care.checkedMeals,
            mealNotes: care.mealNotes,
            onToggleMeal: (idx) async {
              HapticFeedback.selectionClick();
              if (!await ensureWritable(ref, context, pet.id)) return;
              await ref
                  .read(dailyCareProvider.notifier)
                  .toggleMeal(pet.id, idx, today);
              autoPushIfNeeded(ref, pet.id);
            },
            onEdit: () => _openManualSheet(pet, today, todayPlan),
          ),
          const SizedBox(height: 10),
          _PlanCard(
            label: '明天',
            date: tomorrow,
            plan: tomorrowPlan,
            onEdit: () => _openManualSheet(pet, tomorrow, tomorrowPlan),
          ),
          const SizedBox(height: 14),
          PressScale(
            child: FilledButton.icon(
              onPressed:
                  _generating ? null : () => _chooseAndGenerate(pet, tomorrow),
              icon: _generating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(PhosphorIconsDuotone.sparkle),
              label: Text(
                _generating
                    ? _progressLabel
                    : 'AI 生成喂食计划',
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            StatusBanner(message: _error!, tone: StatusBannerTone.danger),
          ],
          if (history.isNotEmpty) ...[
            AppSectionHeader(
              title: '历史计划',
              icon: PhosphorIconsDuotone.clockCounterClockwise,
              iconColor: p.textSecondary,
              badge: '${history.length}',
            ),
            GroupedCard(
              dividerIndent: 16,
              children: [
                for (final plan in history.take(10))
                  ListTile(
                    onTap: () => _showPlanSheet(context, plan),
                    title: Text(
                      '${plan.date.month}/${plan.date.day} · ${plan.meals.length}餐'
                      '${plan.totalKcal == null ? "" : " · ${plan.totalKcal!.round()}kcal"}',
                      style: AppTheme.cardTitle(p.textPrimary),
                    ),
                    subtitle: Text(
                      plan.meals.map((m) => m.name).join(' / '),
                      style: AppTheme.footnote(p.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: plan.repeatWeekly
                        ? TypeChip('周循环', color: p.warning, compact: true)
                        : plan.source == PlanSource.ai
                            ? TypeChip('AI', color: p.accentText, compact: true)
                            : TypeChip('手动', color: p.info, compact: true),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openManualSheet(
    Pet pet,
    DateTime defaultDate,
    MealPlan? existing,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      isScrollControlled: true,
      builder: (_) => _ManualMealPlanSheet(
        pet: pet,
        initialDate: defaultDate,
        existing: existing,
      ),
    );
  }

  Future<void> _chooseAndGenerate(Pet pet, DateTime startDate) async {
    if (!await ensureWritable(ref, context, pet.id)) return;
    if (!mounted) return;
    final mode = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      builder: (sheetCtx) {
        final p = sheetCtx.palette;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Text(
                  '生成多久的喂食计划？',
                  style: Theme.of(sheetCtx).textTheme.titleMedium,
                ),
              ),
              ListTile(
                leading: Icon(PhosphorIconsDuotone.sun, color: p.goldText),
                title: const Text(
                  '只生成明天',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  '单日计划，先试试效果',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () => Navigator.pop(sheetCtx, 'day'),
              ),
              ListTile(
                leading: Icon(
                  PhosphorIconsDuotone.calendarBlank,
                  color: p.info,
                ),
                title: const Text(
                  '未来一周',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  '连续 7 天，每天一份专属计划',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () => Navigator.pop(sheetCtx, 'week'),
              ),
              ListTile(
                leading: Icon(
                  PhosphorIconsDuotone.arrowsClockwise,
                  color: p.accentText,
                ),
                title: const Text(
                  '一个月（周循环）',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  '生成一周模板，之后每周自动重复执行',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () => Navigator.pop(sheetCtx, 'month'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (mode == null || !mounted) return;
    switch (mode) {
      case 'day':
        await _generate(pet, startDate);
      case 'week':
        await _generateBatch(pet, startDate, days: 7, repeat: false);
      case 'month':
        await _generateBatch(pet, startDate, days: 7, repeat: true);
    }
  }

  String get _progressLabel => _batchTotal > 1
      ? 'AI 正在生成 $_batchDone/$_batchTotal 天计划…'
      : 'AI 正在生成…';

  Future<void> _generateBatch(
    Pet pet,
    DateTime startDate, {
    required int days,
    required bool repeat,
  }) async {
    setState(() {
      _generating = true;
      _error = null;
      _batchTotal = days;
      _batchDone = 0;
    });
    try {
      final records = await ref.read(healthRepoProvider).getByPet(pet.id);
      final profile = await ref.read(dietRepoProvider).getProfile(pet.id);
      final breed = findBreed(pet.breed, pet.species);
      final plans = await ref.read(aiServiceProvider).generateDietPlanBatch(
            pet,
            records,
            profile,
            startDate: startDate,
            days: days,
            repeatWeekly: repeat,
            breedTypicalKg:
                breed == null ? null : (breed.minKg + breed.maxKg) / 2,
          );
      setState(() => _batchDone = plans.length);
      for (final plan in plans) {
        await ref.read(dietRepoProvider).savePlan(plan);
      }
      autoPushIfNeeded(ref, pet.id);
      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(
          context,
          repeat
              ? '已生成一周模板，之后每周自动循环 ✅'
              : '已生成 ${plans.length} 天计划 ✅',
        );
      }
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '生成失败：$e');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _generate(Pet pet, DateTime date) async {
    setState(() {
      _generating = true;
      _error = null;
      _batchTotal = 1;
      _batchDone = 0;
    });
    try {
      final records = await ref.read(healthRepoProvider).getByPet(pet.id);
      final profile = await ref.read(dietRepoProvider).getProfile(pet.id);
      final breed = findBreed(pet.breed, pet.species);
      final plan = await ref.read(aiServiceProvider).generateDietPlan(
            pet,
            records,
            profile,
            breedTypicalKg:
                breed == null ? null : (breed.minKg + breed.maxKg) / 2,
            forDate: date,
          );
      await ref.read(dietRepoProvider).savePlan(plan);
      autoPushIfNeeded(ref, pet.id);
      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(context, '计划已生成 ✅');
      }
    } on AiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '生成失败：$e');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  void _showPlanSheet(BuildContext context, MealPlan plan) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        builder: (context, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.all(16),
          children: [_PlanDetail(plan: plan)],
        ),
      ),
    );
  }
}

class _NutritionOverviewCard extends StatelessWidget {
  const _NutritionOverviewCard({
    required this.pet,
    required this.estimateKcal,
    required this.kibbleGrams,
    required this.waterGoalMl,
    required this.waterTakenMl,
    required this.profileSummary,
    required this.onOpenPreferences,
    required this.onAddWater,
    required this.onResetWater,
  });

  final Pet pet;
  final double? estimateKcal;
  final double? kibbleGrams;
  final double? waterGoalMl;
  final int waterTakenMl;
  final String profileSummary;
  final VoidCallback onOpenPreferences;
  final ValueChanged<int> onAddWater;
  final VoidCallback onResetWater;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final goal = waterGoalMl?.round() ?? 0;
    final progress = goal <= 0 ? 0.0 : (waterTakenMl / goal).clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '营养与饮水参考',
                  style: AppTheme.cardTitle(p.textPrimary),
                ),
                const Spacer(),
                InkWell(
                  onTap: onOpenPreferences,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      '编辑偏好',
                      style: AppTheme.footnote(p.accentText)
                          .copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  _metricCol(
                    p,
                    '每日热量',
                    estimateKcal == null ? '—' : '${estimateKcal!.round()}',
                    'kcal',
                    p.accentText,
                  ),
                  _vDiv(p),
                  _metricCol(
                    p,
                    '约合干粮',
                    kibbleGrams == null ? '—' : '${kibbleGrams!.round()}',
                    'g / 天',
                    p.goldText,
                  ),
                  _vDiv(p),
                  _metricCol(
                    p,
                    '建议饮水',
                    waterGoalMl == null ? '—' : '${waterGoalMl!.round()}',
                    'ml / 天',
                    p.info,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              profileSummary,
              style: AppTheme.footnote(p.textSecondary),
            ),
            if (goal > 0) ...[
              const SizedBox(height: 14),
              Divider(height: 1, color: p.divider),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(PhosphorIconsDuotone.drop, size: 16, color: p.info),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '今日饮水 $waterTakenMl / $goal ml',
                      style: AppTheme.footnote(p.textPrimary).copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (waterTakenMl > 0) ...[
                    InkWell(
                      onTap: onResetWater,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        child: Text(
                          '清零',
                          style: AppTheme.captionSm(p.textTertiary),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  MiniActionButton(
                    '+50',
                    color: p.info,
                    filled: true,
                    onTap: () => onAddWater(50),
                  ),
                  const SizedBox(width: 6),
                  MiniActionButton(
                    '+100',
                    color: p.info,
                    filled: true,
                    onTap: () => onAddWater(100),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LiquidBar(
                value: progress,
                background: p.surfaceAlt,
                colors: progress >= 1.0
                    ? [p.success.withValues(alpha: 0.7), p.success]
                    : [p.info.withValues(alpha: 0.6), p.info],
              ),
            ] else ...[
              const SizedBox(height: 6),
              Text(
                '记录体重后自动推算热量与每日建议饮水量',
                style: AppTheme.captionSm(p.textTertiary),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _metricCol(
    ChongjiPalette p,
    String label,
    String value,
    String unit,
    Color color,
  ) {
    return Expanded(
      child: Column(
        children: [
          Text(label, style: AppTheme.captionSm(p.textSecondary)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: AppTheme.bigNumber(color, size: 20)),
          ),
          Text(unit, style: AppTheme.captionSm(p.textTertiary)),
        ],
      ),
    );
  }

  Widget _vDiv(ChongjiPalette p) =>
      Container(width: 1, height: 34, color: p.divider);

}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.label,
    required this.date,
    required this.plan,
    this.checkedMeals,
    this.mealNotes = const <int, String>{},
    this.onToggleMeal,
    this.onEdit,
  });

  final String label;
  final DateTime date;
  final MealPlan? plan;
  final Set<int>? checkedMeals;
  final Map<int, String> mealNotes;
  final ValueChanged<int>? onToggleMeal;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (plan == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Text(label, style: AppTheme.cardTitle(p.textPrimary)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '暂无计划，可手动制定或让 AI 安排',
                  style: AppTheme.subhead(p.textSecondary),
                ),
              ),
              if (onEdit != null)
                TextButton(
                  onPressed: onEdit,
                  child: const Text('去制定'),
                ),
            ],
          ),
        ),
      );
    }

    final item = plan!;
    final doneCount = checkedMeals == null
        ? 0
        : checkedMeals!.where((i) => i < item.meals.length).length;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          useRootNavigator: true, // 盖住底部导航栏
          isScrollControlled: true,
          builder: (context) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.65,
            builder: (context, controller) => ListView(
              controller: controller,
              padding: const EdgeInsets.all(16),
              children: [_PlanDetail(plan: item)],
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                  Text(label, style: AppTheme.cardTitle(p.textPrimary)),
                  if (item.repeatWeekly)
                    TypeChip(
                      date.year == item.date.year &&
                              date.month == item.date.month &&
                              date.day == item.date.day
                          ? '周循环'
                          : '周循环·${item.date.month}/${item.date.day}',
                      color: p.warning,
                      compact: true,
                    )
                  else if (item.source == PlanSource.ai)
                    TypeChip('AI', color: p.accentText, compact: true)
                  else
                    TypeChip('手动', color: p.info, compact: true),
                  if (checkedMeals != null && item.meals.isNotEmpty)
                    TypeChip(
                      '$doneCount/${item.meals.length} 餐',
                      color: doneCount >= item.meals.length
                          ? p.success
                          : p.textSecondary,
                      compact: true,
                    ),
                      ],
                    ),
                  ),
                  if (item.totalKcal != null)
                    Text(
                      '${item.totalKcal!.round()} kcal',
                      style: AppTheme.bigNumber(p.accentText, size: 17),
                    ),
                  if (onEdit != null) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: '编辑计划',
                      icon: Icon(
                        PhosphorIconsDuotone.pencilSimple,
                        size: 17,
                        color: p.textTertiary,
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: onEdit,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              for (var idx = 0; idx < item.meals.length; idx++) ...[
                if (idx > 0) SizedBox(height: onToggleMeal != null ? 0 : 8),
                (() {
                  final meal = item.meals[idx];
                  final checked = checkedMeals?.contains(idx) ?? false;
                  return Row(
                    children: [
                      if (onToggleMeal != null) ...[
                        CheckDot(
                          checked: checked,
                          semanticLabel: '${meal.name} 喂食打卡',
                          onTap: () => onToggleMeal!(idx),
                        ),
                        const SizedBox(width: 4),
                      ],
                      ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 44),
                        child: Text(
                          meal.time,
                          style: AppTheme.caption(p.textSecondary).copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          meal.name +
                              (meal.grams == null
                                  ? ''
                                  : ' · ${meal.grams!.round()}g'),
                          style: AppTheme.subhead(
                            checked ? p.textSecondary : p.textPrimary,
                          ).copyWith(
                            decoration: checked
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (checked && (mealNotes[idx]?.isNotEmpty ?? false)) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: p.successSoft,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${mealNotes[idx]} 已喂',
                            style: AppTheme.captionSm(p.success).copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      if (meal.kcal != null)
                        Text(
                          '${meal.kcal!.round()} kcal',
                          style: AppTheme.captionSm(p.textSecondary).copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  );
                })(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanDetail extends StatelessWidget {
  const _PlanDetail({required this.plan});

  final MealPlan plan;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '${plan.date.month}月${plan.date.day}日 喂食计划',
              style: AppTheme.title(p.textPrimary),
            ),
            const Spacer(),
            if (plan.totalKcal != null)
              Text(
                '${plan.totalKcal!.round()} kcal',
                style: AppTheme.bigNumber(p.accentText, size: 20),
              ),
          ],
        ),
        if (plan.waterMl != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '建议饮水 ${plan.waterMl!.round()} ml',
              style: AppTheme.footnote(p.textSecondary),
            ),
          ),
        const SizedBox(height: 14),
        for (final meal in plan.meals) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: p.accentSoft,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          meal.time,
                          style: AppTheme.caption(p.accentText).copyWith(
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          meal.name,
                          style: AppTheme.cardTitle(p.textPrimary),
                        ),
                      ),
                      if (meal.kcal != null)
                        Text(
                          '${meal.kcal!.round()} kcal',
                          style: AppTheme.footnote(p.textSecondary),
                        ),
                    ],
                  ),
                  if (meal.grams != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      '总量 ${meal.grams!.round()}g',
                      style: AppTheme.footnote(p.textPrimary),
                    ),
                  ],
                  if (meal.items.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    ...meal.items.map(
                      (i) => Text('· $i', style: AppTheme.footnote(p.textPrimary)),
                    ),
                  ],
                  if (meal.ingredients.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('食材', style: AppTheme.label(p.textSecondary)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: meal.ingredients
                          .map((i) => TypeChip(i, color: p.success, compact: true))
                          .toList(),
                    ),
                  ],
                  if (meal.steps.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('做法', style: AppTheme.label(p.textSecondary)),
                    const SizedBox(height: 4),
                    ...meal.steps.asMap().entries.map(
                          (e) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              '${e.key + 1}. ${e.value}',
                              style: AppTheme.footnote(p.textPrimary),
                            ),
                          ),
                        ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (plan.advice != null && plan.advice!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('营养建议', style: AppTheme.label(p.textSecondary)),
          const SizedBox(height: 6),
          Text(plan.advice!, style: AppTheme.footnote(p.textPrimary)),
        ],
        if (plan.warnings.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final w in plan.warnings) ...[
            StatusBanner(message: w, tone: StatusBannerTone.warning),
            const SizedBox(height: 6),
          ],
        ],
        const SizedBox(height: 20),
      ],
    );
  }
}

class _MealDraft {
  _MealDraft({
    required String time,
    required String name,
    required this.type,
    String grams = '',
    String kcal = '',
  })  : timeCtl = TextEditingController(text: _tidyTime(time) ?? time),
        nameCtl = TextEditingController(text: name),
        gramsCtl = TextEditingController(text: grams),
        kcalCtl = TextEditingController(text: kcal);

  final TextEditingController timeCtl;
  final TextEditingController nameCtl;
  final TextEditingController gramsCtl;
  final TextEditingController kcalCtl;
  String type;

  /// 统一成 "08:00"；旧版本手填出来的错误格式（如 "21:530"）返回 null。
  static String? _tidyTime(String raw) {
    final m = RegExp(r'^(\d{1,2})[:：](\d{2})$').firstMatch(raw.trim());
    if (m == null) return null;
    final h = int.parse(m[1]!), min = int.parse(m[2]!);
    return h > 23 || min > 59 ? null : formatTime(h, min);
  }

  static String formatTime(int hour, int minute) =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  bool get timeValid => _tidyTime(timeCtl.text) != null;

  void dispose() {
    timeCtl.dispose();
    nameCtl.dispose();
    gramsCtl.dispose();
    kcalCtl.dispose();
  }
}

/// 手动创建 / 编辑喂食计划弹窗。
class _ManualMealPlanSheet extends ConsumerStatefulWidget {
  const _ManualMealPlanSheet({
    required this.pet,
    required this.initialDate,
    this.existing,
  });

  final Pet pet;
  final DateTime initialDate;
  final MealPlan? existing;

  @override
  ConsumerState<_ManualMealPlanSheet> createState() =>
      _ManualMealPlanSheetState();
}

class _ManualMealPlanSheetState extends ConsumerState<_ManualMealPlanSheet> {
  late DateTime _date;
  late bool _repeatWeekly;
  late final TextEditingController _adviceCtl;
  final List<_MealDraft> _meals = [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _date = DateTime(
      widget.initialDate.year,
      widget.initialDate.month,
      widget.initialDate.day,
    );
    final e = widget.existing;
    _repeatWeekly = e?.repeatWeekly ?? false;
    _adviceCtl = TextEditingController(text: e?.advice ?? '');
    if (e != null && e.meals.isNotEmpty) {
      for (final m in e.meals) {
        _meals.add(
          _MealDraft(
            time: m.time.isEmpty ? '08:00' : m.time,
            name: m.name,
            type: m.type ?? 'kibble',
            grams: m.grams == null ? '' : m.grams!.round().toString(),
            kcal: m.kcal == null ? '' : m.kcal!.round().toString(),
          ),
        );
      }
    } else {
      _meals.addAll([
        _MealDraft(time: '08:00', name: '早餐·主粮', type: 'kibble'),
        _MealDraft(time: '19:00', name: '晚餐·主粮', type: 'kibble'),
      ]);
    }
  }

  @override
  void dispose() {
    _adviceCtl.dispose();
    for (final m in _meals) {
      m.dispose();
    }
    super.dispose();
  }

  Future<void> _pickTime(_MealDraft meal) async {
    final minutes =
        PlanMeal(time: meal.timeCtl.text, name: '').minuteOfDay ?? 8 * 60;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(
      () => meal.timeCtl.text =
          _MealDraft.formatTime(picked.hour, picked.minute),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    for (var i = 0; i < _meals.length; i++) {
      final m = _meals[i];
      if (m.nameCtl.text.trim().isNotEmpty && !m.timeValid) {
        showAutoToast(context, '第 ${i + 1} 餐的时间不对，点一下重新选');
        return;
      }
    }
    final parsedMeals = <PlanMeal>[];
    double totalKcal = 0;
    for (final m in _meals) {
      final name = m.nameCtl.text.trim();
      if (name.isEmpty) continue;
      final grams = double.tryParse(m.gramsCtl.text.trim());
      final kcal = double.tryParse(m.kcalCtl.text.trim());
      if (kcal != null) totalKcal += kcal;
      parsedMeals.add(
        PlanMeal(
          time: m.timeCtl.text.trim(),
          name: name,
          type: m.type,
          grams: grams,
          kcal: kcal,
          items: grams == null ? const [] : ['$name ${grams.round()}g'],
        ),
      );
    }
    if (parsedMeals.isEmpty) {
      showAutoToast(context, '至少保留一餐并填写名称');
      return;
    }
    if (!await ensureWritable(ref, context, widget.pet.id)) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      parsedMeals.sort((a, b) => a.time.compareTo(b.time));
      final now = DateTime.now();
      final records = await ref.read(healthRepoProvider).getByPet(widget.pet.id);
      final latestW = HealthCalculator.latestWeight(records)?.value;
      final waterMl = latestW == null
          ? widget.existing?.waterMl
          : DietCalculator.waterMl(latestW, widget.pet.species);
      await ref.read(dietRepoProvider).savePlan(
            MealPlan(
              id: '',
              petId: widget.pet.id,
              date: _date,
              source: PlanSource.manual,
              totalKcal: totalKcal > 0 ? totalKcal : null,
              waterMl: waterMl,
              meals: parsedMeals,
              advice: _adviceCtl.text.trim().isEmpty
                  ? null
                  : _adviceCtl.text.trim(),
              repeatWeekly: _repeatWeekly,
              createdAt: now,
            ),
          );
      autoPushIfNeeded(ref, widget.pet.id);
      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(context, '喂食计划已保存');
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final isToday = _date == today;

    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        maxChildSize: 0.92,
        builder: (ctx, scroll) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '制定喂食计划',
                      style: AppTheme.title(p.textPrimary),
                    ),
                  ),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scroll,
                padding: EdgeInsets.fromLTRB(
                  16,
                  4,
                  16,
                  MediaQuery.of(ctx).viewInsets.bottom + 24,
                ),
                children: [
                  Row(
                    children: [
                      AppSegmentedControl<bool>(
                        value: isToday,
                        items: const [
                          (value: true, label: '今天', icon: null),
                          (value: false, label: '明天', icon: null),
                        ],
                        onChanged: (v) =>
                            setState(() => _date = v ? today : tomorrow),
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          Text(
                            '每周循环',
                            style: AppTheme.footnote(p.textSecondary),
                          ),
                          const SizedBox(width: 6),
                          Switch(
                            value: _repeatWeekly,
                            onChanged: (v) => setState(() => _repeatWeekly = v),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < _meals.length; i++) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '第 ${i + 1} 餐',
                                  style: AppTheme.cardTitle(p.textPrimary),
                                ),
                                const Spacer(),
                                if (_meals.length > 1)
                                  IconButton(
                                    tooltip: '删除此餐',
                                    icon: Icon(
                                      PhosphorIconsDuotone.trashSimple,
                                      size: 17,
                                      color: p.danger,
                                    ),
                                    constraints: const BoxConstraints(
                                      minWidth: 30,
                                      minHeight: 30,
                                    ),
                                    padding: EdgeInsets.zero,
                                    onPressed: () {
                                      setState(() {
                                        final removed = _meals.removeAt(i);
                                        removed.dispose();
                                      });
                                    },
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                SizedBox(
                                  width: 96,
                                  child: TextField(
                                    controller: _meals[i].timeCtl,
                                    readOnly: true,
                                    showCursor: false,
                                    enableInteractiveSelection: false,
                                    onTap: () => _pickTime(_meals[i]),
                                    decoration: InputDecoration(
                                      labelText: '时间',
                                      errorText: _meals[i].timeValid
                                          ? null
                                          : '请重选',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: _meals[i].nameCtl,
                                    decoration: const InputDecoration(
                                      labelText: '餐名 / 食物',
                                      hintText: '如 早餐·冻干拌粮',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final (t, label) in const [
                                  ('kibble', '干粮'),
                                  ('fresh', '鲜食'),
                                  ('mixed', '混搭'),
                                  ('treat', '零食'),
                                ])
                                  SelectChip(
                                    label,
                                    selected: _meals[i].type == t,
                                    onSelected: (_) =>
                                        setState(() => _meals[i].type = t),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: UnitInput(
                                    controller: _meals[i].gramsCtl,
                                    label: '克数',
                                    hint: '100',
                                    unit: 'g',
                                    textInputAction: TextInputAction.next,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: UnitInput(
                                    controller: _meals[i].kcalCtl,
                                    label: '热量（可选）',
                                    hint: '350',
                                    unit: 'kcal',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  OutlinedButton.icon(
                    onPressed: () {
                      setState(() {
                        _meals.add(
                          _MealDraft(
                            time: '12:00',
                            name: '加餐',
                            type: 'mixed',
                          ),
                        );
                      });
                    },
                    icon: const Icon(PhosphorIconsDuotone.plus),
                    label: const Text('添加一餐'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _adviceCtl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: '备注 / 注意事项（可选）',
                      hintText: '如 温水泡软、饭后散步',
                    ),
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

/// 某宠物的全部计划。
final dietPlansProvider =
    StreamProvider.family<List<MealPlan>, String>((ref, petId) {
  return ref.watch(dietRepoProvider).watchPlansByPet(petId);
});
