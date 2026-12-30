import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/breeds.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/meal_plan.dart';
import '../../domain/models/medication.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/diet_calculator.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';
import '../diet/diet_page.dart' show dietPlansProvider;
import '../health/complete_due.dart';
import '../health/quick_metric_sheet.dart';
import '../timeline/memory_flashback.dart';
import 'insight_section.dart';
import 'today_plan.dart';
import 'today_rail.dart';

/// 今天：一条时间线排好要做的事和已经发生的事，下面是接下来几周的提醒。
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final petsAsync = ref.watch(petsProvider);
    final pets = petsAsync.valueOrNull ?? const <Pet>[];
    if (pets.isEmpty) {
      return PageScaffold(
        title: '今天',
        actions: const [SyncButton()],
        body: petsAsync.isLoading
            ? loadingView
            : EmptyView(
                icon: PhosphorIconsRegular.pawPrint,
                title: '先添加一只宠物',
                subtitle: '之后这里会排好它每天要吃、要喝、要做的事',
                action: FilledButton(
                  onPressed: () => context.push('/pet/new'),
                  child: const Text('添加宠物'),
                ),
              ),
      );
    }
    return _Today(pet: ref.watch(currentPetProvider) ?? pets.first);
  }
}

class _Today extends ConsumerWidget {
  const _Today({required this.pet});

  final Pet pet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final records = ref.watch(currentPetRecordsProvider);
    final moments =
        ref.watch(momentsProvider(pet.id)).valueOrNull ?? const <Moment>[];
    final expenses =
        (ref.watch(expensesProvider).valueOrNull ?? const <Expense>[])
            .where((e) => e.petId == pet.id)
            .toList();
    final plan = DietCalculator.effectivePlan(
      ref.watch(dietPlansProvider(pet.id)).valueOrNull ?? const <MealPlan>[],
      today,
    );
    final care =
        ref.watch(
          dailyCareProvider.select(
            (m) => m[DailyCareNotifier.entryKey(pet.id, today)],
          ),
        ) ??
        const DailyCareDay();
    final dues = buildDueItems(pet, records);

    final items = buildTodayItems(
      now: now,
      care: care,
      meals: plan?.meals ?? const [],
      waterGoal: _waterGoal(plan, records),
      medications:
          (ref.watch(medicationPlansProvider(pet.id)).valueOrNull ??
                  const <MedicationPlan>[])
              .where((m) => m.isOngoing)
              .toList(),
      medicationLogs:
          ref.watch(medLogsProvider(pet.id)).valueOrNull ??
          const <String, Set<int>>{},
      dues: dues,
      moments: moments,
      records: records,
      expenses: expenses,
    );
    final left = items.where((i) => i.isTask && !i.done).length;
    final hasTask = items.any((i) => i.isTask);
    final upcoming = dues.where((d) => d.daysLeft > 0).toList()
      ..sort((a, b) => a.daysLeft.compareTo(b.daysLeft));
    final flashback = findMemoryFlashbacks(moments).firstOrNull;
    final alert = HealthCalculator.weightAlert(records);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: p.canvas,
        body: RefreshIndicator.adaptive(
          onRefresh: () => manualSyncCurrentPet(ref, context),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              _Header(
                pet: pet,
                date: now,
                summary: !hasTask
                    ? '今天没有安排'
                    : left == 0
                    ? '今天都照顾好了'
                    : '今天还有 $left 件事',
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (alert != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: StatusBanner(
                          message: alert,
                          tone: StatusBannerTone.warning,
                        ),
                      ),
                    TodayRail(
                      items: items,
                      actionLabel: _actionLabel,
                      onAction: (i) => _act(context, ref, i, today, records),
                      onOpen: (i) => _open(context, i),
                    ),
                    if (plan == null)
                      SoftCard(
                        children: [
                          LineRow(
                            '安排每天的饮食',
                            detail: '排好后按餐打卡',
                            onTap: () => context.push('/diet'),
                          ),
                        ],
                      ),
                    if (upcoming.isNotEmpty) ...[
                      AppSectionHeader(
                        title: '接下来',
                        padding: const EdgeInsets.only(top: 24, bottom: 6),
                        trailing: SectionLink(
                          '全部',
                          onTap: () => context.go('/health'),
                        ),
                      ),
                      SoftCard(
                        children: [
                          for (final d in upcoming.take(3))
                            _UpcomingRow(
                              due: d,
                              onTap: completableDueKinds.contains(d.kind)
                                  ? () => confirmDueComplete(
                                      context,
                                      ref,
                                      pet: pet,
                                      records: records,
                                      due: d,
                                    )
                                  : null,
                            ),
                        ],
                      ),
                    ],
                    if (flashback != null) _Flashback(moment: flashback),
                    InsightSection(pet: pet, records: records),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  int _waterGoal(MealPlan? plan, List<HealthRecord> records) =>
      dailyWaterGoal(pet, plan, records);

  static String? _actionLabel(TodayItem i) => switch (i.kind) {
    TodayKind.meal => i.done ? '撤销' : '喂了',
    TodayKind.medication => i.done ? '撤销' : '吃了',
    TodayKind.water => i.done ? null : '+50',
    TodayKind.due => switch (i.due!.kind) {
      'weight' => '去称重',
      'bcs' => '去评估',
      'birthday' || 'adoption' => '拍一张',
      _ => '完成',
    },
    _ => null,
  };

  void _open(BuildContext context, TodayItem i) {
    switch (i.kind) {
      case TodayKind.moment:
        context.push('/moment/${i.refId}/detail');
      case TodayKind.record:
        context.push('/health/record/${i.refId}/edit');
      case TodayKind.expense:
        context.push('/expense/${i.refId}/edit');
      case TodayKind.meal:
        context.push('/diet');
      case TodayKind.water:
        context.push('/record?type=water');
      case TodayKind.medication || TodayKind.due:
        context.go('/health');
    }
  }

  Future<void> _act(
    BuildContext context,
    WidgetRef ref,
    TodayItem i,
    DateTime today,
    List<HealthRecord> records,
  ) async {
    HapticFeedback.selectionClick();
    switch (i.kind) {
      case TodayKind.meal:
        if (!await ensureWritable(ref, context, pet.id)) return;
        await ref
            .read(dailyCareProvider.notifier)
            .toggleMeal(pet.id, i.index, today);
        autoPushIfNeeded(ref, pet.id);
      case TodayKind.water:
        await _addWater(context, ref, today);
      case TodayKind.medication:
        if (!await ensureWritable(ref, context, pet.id)) return;
        final repo = ref.read(medicationRepoProvider);
        i.done
            ? await repo.untake(i.refId, i.index)
            : await repo.take(i.refId, i.index);
        ref.invalidate(medLogsProvider(pet.id));
        autoPushIfNeeded(ref, pet.id);
      case TodayKind.due:
        switch (i.due!.kind) {
          case 'weight':
            context.push('/record?type=weight');
          case 'bcs':
            showQuickMetricSheet(context, initialBcs: true);
          case 'birthday' || 'adoption':
            context.push('/moment/new');
          default:
            await confirmDueComplete(
              context,
              ref,
              pet: pet,
              records: records,
              due: i.due!,
            );
        }
      case TodayKind.moment || TodayKind.record || TodayKind.expense:
        break;
    }
  }

  Future<void> _addWater(
    BuildContext context,
    WidgetRef ref,
    DateTime day,
  ) async {
    const ml = 50;
    if (!await ensureWritable(ref, context, pet.id)) return;
    final notifier = ref.read(dailyCareProvider.notifier);
    await notifier.addWater(pet.id, ml, day);
    autoPushIfNeeded(ref, pet.id);
    if (!context.mounted) return;
    showAutoToast(
      context,
      '记了 $ml 毫升水',
      actionLabel: '撤销',
      onAction: () async {
        await notifier.addWater(pet.id, -ml, day);
        if (context.mounted) autoPushIfNeeded(ref, pet.id);
      },
    );
  }
}

/// 每天建议饮水量：优先用饮食计划，其次按体重（没有体重按品种均值）估算。
int dailyWaterGoal(Pet pet, MealPlan? plan, List<HealthRecord> records) {
  final planned = plan?.waterMl;
  if (planned != null) return planned.round();
  final breed = findBreed(pet.breed, pet.species);
  final weight =
      HealthCalculator.latestWeight(records)?.value ??
      (breed == null ? null : (breed.minKg + breed.maxKg) / 2);
  return weight == null
      ? 0
      : DietCalculator.waterMl(weight, pet.species).round();
}

class _Header extends StatelessWidget {
  const _Header({required this.pet, required this.date, required this.summary});

  final Pet pet;
  final DateTime date;
  final String summary;

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];
  static const double _tag = 112;
  static const double _overlap = 58;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top = MediaQuery.paddingOf(context).top;
    final band = top + 108;
    return Stack(
      children: [
        PawBand(
          child: SizedBox(height: band, width: double.infinity),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, top + 8, 12, 0),
          child: SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${date.month}月${date.day}日 周${_weekdays[date.weekday - 1]}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.bigNumber(AppTheme.onFill, size: 20),
                    ),
                  ),
                ),
                const SyncButtonLight(shadows: false),
                PetSwitchPill(pet: pet),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(top: band - _overlap, left: 14, right: 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                button: true,
                onTap: () => context.go('/profile'),
                label: '打开${pet.name}的档案',
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: () => context.go('/profile'),
                  child: PetTag(
                    pet,
                    size: _tag - 12,
                    border: BorderSide(color: p.canvas, width: 6),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: _overlap - 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pet.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.largeTitle(p.textPrimary, size: 30),
                      ),
                      const SizedBox(height: 2),
                      Text(summary, style: AppTheme.body(p.textSecondary)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UpcomingRow extends StatelessWidget {
  const _UpcomingRow({required this.due, this.onTap});

  final DueItem due;

  /// 提前做完时可直接记下；纪念日没有这个动作。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(due.title, style: AppTheme.cardTitle(p.textPrimary)),
            ),
            const SizedBox(width: 8),
            Text(
              '${due.date.month}月${due.date.day}日',
              style: AppTheme.subhead(p.textSecondary),
            ),
            const SizedBox(width: 10),
            DueBadge(daysLeft: due.daysLeft),
          ],
        ),
      ),
    );
  }
}

/// 往年今天的照片。
class _Flashback extends StatelessWidget {
  const _Flashback({required this.moment});

  final Moment moment;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final years = DateTime.now().year - moment.date.year;
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 20),
      child: InkWell(
        onTap: () => context.push('/moment/${moment.id}/detail'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$years 年前的今天', style: AppTheme.title(p.textPrimary)),
            const SizedBox(height: 10),
            AspectRatio(
              aspectRatio: 3 / 2,
              child: LocalImage(
                moment.imagePaths.first,
                borderRadius: AppTheme.cardRadius,
              ),
            ),
            const SizedBox(height: 8),
            Text(moment.title, style: AppTheme.body(p.textSecondary)),
          ],
        ),
      ),
    );
  }
}
