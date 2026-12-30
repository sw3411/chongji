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
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';

/// 饮食计划：今天吃什么、喝了多少，明天的安排，每天的参考量，过去的计划。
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
        showBack: true,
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
    final breedMidKg = breed == null ? null : (breed.minKg + breed.maxKg) / 2;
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
    final waterMl =
        todayPlan?.waterMl ??
        (refWeight == null
            ? null
            : DietCalculator.waterMl(refWeight, pet.species));

    return PageScaffold(
      title: '饮食',
      showBack: true,
      actions: [
        if (pets.length > 1)
          PetSwitcherChip(
            pet: pet,
            pets: pets,
            onSelect: (id) =>
                ref.read(currentPetIdProvider.notifier).select(id),
            onAddPet: () => context.push('/pet/new'),
          ),
        const SyncButton(),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SoftCard(
            children: [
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
            ],
          ),
          const SizedBox(height: 12),
          SoftCard(
            children: [
              _WaterRow(
                goalMl: waterMl?.round() ?? 0,
                takenMl: care.waterMl,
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
                      '已清零今日饮水（原来 $prevWater 毫升）',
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
            ],
          ),
          const SizedBox(height: 12),
          SoftCard(
            children: [
              _PlanCard(
                label: '明天',
                date: tomorrow,
                plan: tomorrowPlan,
                onEdit: () => _openManualSheet(pet, tomorrow, tomorrowPlan),
              ),
            ],
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _generating
                ? null
                : () => _chooseAndGenerate(pet, tomorrow),
            icon: _generating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(PhosphorIconsBold.sparkle, size: 18),
            label: Text(_generating ? _progressLabel : '让 AI 排明天或一周'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            StatusBanner(message: _error!, tone: StatusBannerTone.danger),
          ],
          const SizedBox(height: 26),
          Text('每天参考', style: AppTheme.title(p.textPrimary)),
          const SizedBox(height: 10),
          SoftCard(
            children: [
              const SizedBox(height: 6),
              if (estimateKcal == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    '记一次体重，就能算出热量和饮水量',
                    style: AppTheme.body(p.textSecondary),
                  ),
                )
              else
                for (final (label, value) in [
                  ('热量', '${estimateKcal.round()} 千卡'),
                  if (kibbleGrams != null)
                    ('全吃干粮', '约 ${kibbleGrams.round()} 克'),
                  if (waterMl != null) ('饮水', '${waterMl.round()} 毫升'),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            label,
                            style: AppTheme.body(p.textSecondary),
                          ),
                        ),
                        Text(
                          value,
                          style: AppTheme.bigNumber(p.textPrimary, size: 18),
                        ),
                      ],
                    ),
                  ),
              const SizedBox(height: 8),
              LineRow(
                '口味和过敏',
                detail: profile == null
                    ? '填了更准'
                    : [
                        profile.foodType.label,
                        if (profile.allergens.isNotEmpty)
                          '不能吃${profile.allergens.join('、')}'
                        else if (profile.brand?.isNotEmpty ?? false)
                          profile.brand!,
                      ].join('，'),
                onTap: () => context.push('/diet/preferences'),
              ),
            ],
          ),
          if (history.isNotEmpty) ...[
            const SizedBox(height: 26),
            Text('以前的计划', style: AppTheme.title(p.textPrimary)),
            const SizedBox(height: 10),
            SoftCard(
              children: [
                for (final plan in history.take(10))
                  InkWell(
                    onTap: () => _showPlanSheet(context, plan),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 54),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Row(
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 56),
                            child: Text(
                              '${plan.date.month}.${plan.date.day}',
                              style: AppTheme.bigNumber(
                                p.textPrimary,
                                size: 17,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  plan.meals
                                      .map((m) => m.name.replaceAll('·', ' '))
                                      .join('、'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTheme.body(p.textPrimary),
                                ),
                                Text(
                                  [
                                    '${plan.meals.length} 餐',
                                    if (plan.totalKcal != null)
                                      '${plan.totalKcal!.round()} 千卡',
                                    _planSource(plan),
                                  ].join('，'),
                                  style: AppTheme.footnote(p.textSecondary),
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
      builder: (sheetCtx) {
        final p = sheetCtx.palette;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('排多久？', style: AppTheme.title(p.textPrimary)),
                const SizedBox(height: 10),
                for (final (value, title, detail) in const [
                  ('day', '明天', '先试一天'),
                  ('week', '一周', '七天各不相同'),
                  ('month', '每周重复', '排好一周，之后照着来'),
                ])
                  LineRow(
                    title,
                    detail: detail,
                    onTap: () => Navigator.pop(sheetCtx, value),
                  ),
              ],
            ),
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

  String get _progressLabel =>
      _batchTotal > 1 ? 'AI 正在生成 $_batchDone/$_batchTotal 天计划…' : 'AI 正在生成…';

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
      final plans = await ref
          .read(aiServiceProvider)
          .generateDietPlanBatch(
            pet,
            records,
            profile,
            startDate: startDate,
            days: days,
            repeatWeekly: repeat,
            breedTypicalKg: breed == null
                ? null
                : (breed.minKg + breed.maxKg) / 2,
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
          repeat ? '已生成一周模板，之后每周自动重复' : '已生成 ${plans.length} 天计划',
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
      final plan = await ref
          .read(aiServiceProvider)
          .generateDietPlan(
            pet,
            records,
            profile,
            breedTypicalKg: breed == null
                ? null
                : (breed.minKg + breed.maxKg) / 2,
            forDate: date,
          );
      await ref.read(dietRepoProvider).savePlan(plan);
      autoPushIfNeeded(ref, pet.id);
      if (mounted) {
        HapticFeedback.mediumImpact();
        showAutoToast(context, '计划已生成');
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

/// 计划从哪来的。
String _planSource(MealPlan plan) => plan.repeatWeekly
    ? '每周重复'
    : plan.source == PlanSource.ai
    ? 'AI 排的'
    : '自己排的';

/// 今天的饮水：一条水位加两个按钮。
class _WaterRow extends StatelessWidget {
  const _WaterRow({
    required this.goalMl,
    required this.takenMl,
    required this.onAddWater,
    required this.onResetWater,
  });

  final int goalMl;
  final int takenMl;
  final ValueChanged<int> onAddWater;
  final VoidCallback onResetWater;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (goalMl <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '饮水 $takenMl / $goalMl 毫升',
                  style: AppTheme.cardTitle(
                    p.textPrimary,
                  ).copyWith(fontSize: 17),
                ),
              ),
              if (takenMl > 0)
                TextButton(
                  onPressed: onResetWater,
                  child: Text('清零', style: AppTheme.subhead(p.textSecondary)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (takenMl / goalMl).clamp(0.0, 1.0),
            minHeight: 10,
            backgroundColor: p.surfaceAlt,
            color: p.buttonBg,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final (i, ml) in const [50, 100].indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => onAddWater(ml),
                    child: Text('+$ml'),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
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
    final item = plan;
    final meals = item?.meals ?? const <PlanMeal>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(label, style: AppTheme.title(p.textPrimary)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                item == null
                    ? ''
                    : [
                        if (item.totalKcal != null)
                          '${item.totalKcal!.round()} 千卡',
                        _planSource(item),
                      ].join('，'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.subhead(p.textSecondary),
              ),
            ),
            if (onEdit != null)
              TextButton(
                onPressed: onEdit,
                child: Text(item == null ? '排一下' : '修改'),
              ),
          ],
        ),
        if (item == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('还没有安排', style: AppTheme.body(p.textSecondary)),
          ),
        for (final (idx, meal) in meals.indexed)
          _mealRow(context, item!, idx, meal),
      ],
    );
  }

  Widget _mealRow(BuildContext context, MealPlan item, int idx, PlanMeal meal) {
    final p = context.palette;
    final checked = checkedMeals?.contains(idx) ?? false;
    final fedAt = checked ? mealNotes[idx] : null;
    final toggle = onToggleMeal;
    final facts = [
      if (meal.grams != null) '${meal.grams!.round()} 克',
      if (meal.kcal != null) '${meal.kcal!.round()} 千卡',
      if (fedAt?.isNotEmpty ?? false) '$fedAt 喂的',
    ].join('，');
    return InkWell(
      onTap: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          builder: (context, controller) => ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            children: [_PlanDetail(plan: item)],
          ),
        ),
      ),
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 56),
              child: Text(
                meal.time,
                style: AppTheme.bigNumber(p.textPrimary, size: 17),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    meal.name.replaceAll('·', ' '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.body(p.textPrimary).copyWith(
                      fontSize: 16,
                      fontWeight: checked ? FontWeight.w400 : FontWeight.w600,
                    ),
                  ),
                  if (facts.isNotEmpty)
                    Text(facts, style: AppTheme.footnote(p.textSecondary)),
                ],
              ),
            ),
            if (toggle != null)
              CheckDot(
                checked: checked,
                semanticLabel: '${meal.name} 喂食打卡',
                onTap: () => toggle(idx),
              ),
          ],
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
              '${plan.date.month}月${plan.date.day}日',
              style: AppTheme.title(p.textPrimary),
            ),
            const Spacer(),
            if (plan.totalKcal != null)
              Text(
                '${plan.totalKcal!.round()} 千卡',
                style: AppTheme.bigNumber(p.textPrimary, size: 20),
              ),
          ],
        ),
        if (plan.waterMl != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '饮水 ${plan.waterMl!.round()} 毫升',
              style: AppTheme.footnote(p.textSecondary),
            ),
          ),
        const SizedBox(height: 14),
        for (final meal in plan.meals)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 56),
                      child: Text(
                        meal.time,
                        style: AppTheme.bigNumber(p.textPrimary, size: 17),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        meal.name.replaceAll('·', ' '),
                        style: AppTheme.cardTitle(p.textPrimary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      [
                        if (meal.grams != null) '${meal.grams!.round()} 克',
                        if (meal.kcal != null) '${meal.kcal!.round()} 千卡',
                      ].join('，'),
                      style: AppTheme.footnote(p.textSecondary),
                    ),
                  ],
                ),
                for (final (title, body) in [
                  if (meal.items.isNotEmpty) ('', meal.items.join('\n')),
                  if (meal.ingredients.isNotEmpty)
                    ('食材', meal.ingredients.join('、')),
                  if (meal.steps.isNotEmpty)
                    (
                      '做法',
                      [
                        for (final (i, step) in meal.steps.indexed)
                          '${i + 1}. $step',
                      ].join('\n'),
                    ),
                ]) ...[
                  const SizedBox(height: 6),
                  if (title.isNotEmpty)
                    Text(title, style: AppTheme.label(p.textSecondary)),
                  Text(body, style: AppTheme.body(p.textPrimary)),
                ],
              ],
            ),
          ),
        if (plan.advice != null && plan.advice!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('建议', style: AppTheme.label(p.textSecondary)),
          const SizedBox(height: 6),
          Text(plan.advice!, style: AppTheme.body(p.textPrimary)),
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
  }) : timeCtl = TextEditingController(text: time),
       nameCtl = TextEditingController(text: name),
       gramsCtl = TextEditingController(text: grams),
       kcalCtl = TextEditingController(text: kcal);

  final TextEditingController timeCtl;
  final TextEditingController nameCtl;
  final TextEditingController gramsCtl;
  final TextEditingController kcalCtl;
  String type;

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

  Future<void> _save() async {
    if (_saving) return;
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
          time: m.timeCtl.text.trim().isEmpty ? '08:00' : m.timeCtl.text.trim(),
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
      final records = await ref
          .read(healthRepoProvider)
          .getByPet(widget.pet.id);
      final latestW = HealthCalculator.latestWeight(records)?.value;
      final waterMl = latestW == null
          ? widget.existing?.waterMl
          : DietCalculator.waterMl(latestW, widget.pet.species);
      await ref
          .read(dietRepoProvider)
          .savePlan(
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
                    child: Text('安排喂食', style: AppTheme.title(p.textPrimary)),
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
                  20,
                  4,
                  20,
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
                            '每周重复',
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
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.surfaceAlt,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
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
                                    decoration: const InputDecoration(
                                      labelText: '时间',
                                      hintText: '08:00',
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
                                    unit: '克',
                                    textInputAction: TextInputAction.next,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: UnitInput(
                                    controller: _meals[i].kcalCtl,
                                    label: '热量（可选）',
                                    hint: '350',
                                    unit: '千卡',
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
                          _MealDraft(time: '12:00', name: '加餐', type: 'mixed'),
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
final dietPlansProvider = StreamProvider.family<List<MealPlan>, String>((
  ref,
  petId,
) {
  return ref.watch(dietRepoProvider).watchPlansByPet(petId);
});
