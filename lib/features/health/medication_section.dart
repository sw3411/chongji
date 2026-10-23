import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models/medication.dart';
import '../../domain/models/pet.dart';

/// 健康页「用药计划」区块：进行中计划列表 + 添加。
class MedicationSection extends ConsumerWidget {
  const MedicationSection({super.key, required this.pet});

  final Pet pet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final plans =
        ref.watch(medicationPlansProvider(pet.id)).valueOrNull ??
        const <MedicationPlan>[];
    final logs =
        ref.watch(medLogsProvider(pet.id)).valueOrNull ??
        const <String, Set<int>>{};

    // 排序：进行中的在前，其余（已结束）折叠为计数。
    final ongoing = plans.where((x) => x.isOngoing).toList();
    final finished = plans.where((x) => !x.isOngoing).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabelRow(
          label: '用药计划 💊',
          onAdd: () => _showPlanForm(context, ref, pet, null),
        ),
        if (ongoing.isEmpty)
          _HintCard(
            text: finished > 0
                ? '当前没有进行中的用药计划（已有 $finished 个已结束）'
                : '生病或慢病期，在这里建用药计划按时提醒',
          )
        else
          Container(
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            ),
            child: Column(
              children: [
                for (var i = 0; i < ongoing.length; i++) ...[
                  if (i > 0) Divider(height: 1, indent: 52, color: p.divider),
                  _PlanRow(
                    pet: pet,
                    plan: ongoing[i],
                    taken: logs[ongoing[i].id] ?? const <int>{},
                    onEdit: () => _showPlanForm(context, ref, pet, ongoing[i]),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _SectionLabelRow extends StatelessWidget {
  const _SectionLabelRow({required this.label, this.onAdd});

  final String label;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: AppTheme.label(p.textTertiary))),
          InkWell(
            onTap: onAdd,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    PhosphorIconsDuotone.plusCircle,
                    size: 16,
                    color: p.accentText,
                  ),
                  const SizedBox(width: 4),
                  Text('新增', style: AppTheme.footnote(p.accentText)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HintCard extends StatelessWidget {
  const _HintCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: p.surfaceAlt.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      ),
      child: Text(text, style: AppTheme.footnote(p.textSecondary)),
    );
  }
}

class _PlanRow extends ConsumerWidget {
  const _PlanRow({
    required this.pet,
    required this.plan,
    required this.taken,
    this.onEdit,
  });

  final Pet pet;
  final MedicationPlan plan;
  final Set<int> taken;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final done = taken.length;
    final all = plan.timesPerDay;
    final complete = done >= all;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppTheme.gold.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(
              PhosphorIconsDuotone.pill,
              size: 20,
              color: AppTheme.goldText,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${plan.name}${plan.dose.isEmpty ? '' : ' · ${plan.dose}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.cardTitle(p.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  '每日 $all 次（${plan.slotTimesLabel}）· 至 ${plan.endAt.month}/${plan.endAt.day}',
                  style: AppTheme.captionSm(p.textSecondary),
                ),
              ],
            ),
          ),
          // 时段打卡圆点
          for (var slot = 0; slot < all; slot++)
            Padding(
              padding: EdgeInsets.only(left: slot == 0 ? 8 : 6),
              child: InkWell(
                onTap: () async {
                  HapticFeedback.selectionClick();
                  // 只读家庭成员也拦截：否则本地打卡成功、同步时被静默丢弃。
                  if (!await ensureWritable(ref, context, pet.id)) return;
                  if (taken.contains(slot)) {
                    await ref
                        .read(medicationRepoProvider)
                        .untake(plan.id, slot);
                  } else {
                    await ref.read(medicationRepoProvider).take(plan.id, slot);
                  }
                  ref.invalidate(medLogsProvider(pet.id));
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: taken.contains(slot)
                        ? AppTheme.gold
                        : p.textTertiary.withValues(alpha: 0.14),
                  ),
                  child: Icon(
                    PhosphorIconsFill.check,
                    size: 13,
                    color: taken.contains(slot) ? Colors.white : p.textTertiary,
                  ),
                ),
              ),
            ),
          if (complete)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Icon(
                PhosphorIconsFill.sealCheck,
                size: 16,
                color: AppTheme.okGreen,
              ),
            ),
          IconButton(
            icon: Icon(
              PhosphorIconsDuotone.dotsThreeVertical,
              size: 20,
              color: p.textTertiary,
            ),
            tooltip: '编辑',
            onPressed: onEdit,
          ),
        ],
      ),
    );
  }
}

/// 计划表单（底部弹层）：药名/剂量/每日次数/起止日期。
Future<void> _showPlanForm(
  BuildContext context,
  WidgetRef ref,
  Pet pet,
  MedicationPlan? existing,
) async {
  final nameCtl = TextEditingController(text: existing?.name ?? '');
  final doseCtl = TextEditingController(text: existing?.dose ?? '');
  var times = existing?.timesPerDay ?? 2;
  var start = existing?.startAt ?? DateTime.now();
  var end = existing?.endAt ?? DateTime.now().add(const Duration(days: 7));

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (sheetCtx, setSheet) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              existing == null ? '新增用药计划' : '编辑用药计划',
              style: AppTheme.title(context.palette.textPrimary),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: nameCtl,
              decoration: const InputDecoration(labelText: '药名（如 消炎药）'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: doseCtl,
              decoration: const InputDecoration(labelText: '单次剂量（如 半片 / 1mL）'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '每日次数',
                  style: AppTheme.subhead(context.palette.textPrimary),
                ),
                const SizedBox(width: 12),
                for (final t in const [1, 2, 3])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('$t 次'),
                      selected: times == t,
                      onSelected: (v) => setSheet(() => times = t),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: sheetCtx,
                        initialDate: start,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (d != null) setSheet(() => start = d);
                    },
                    child: Text('开始 ${start.month}/${start.day}'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: sheetCtx,
                        initialDate: end,
                        firstDate: start,
                        lastDate: DateTime(2100),
                      );
                      if (d != null) setSheet(() => end = d);
                    },
                    child: Text('结束 ${end.month}/${end.day}'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (existing != null)
                  TextButton(
                    onPressed: () async {
                      final sure = await showDialog<bool>(
                        context: sheetCtx,
                        builder: (dCtx) => AlertDialog(
                          title: const Text('删除该用药计划？'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(dCtx, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(dCtx, true),
                              child: const Text('删除'),
                            ),
                          ],
                        ),
                      );
                      if (sure == true) {
                        if (!sheetCtx.mounted) return;
                        // 删除前守卫：只读家庭成员直接提示，不写本地。
                        if (!await ensureWritable(ref, sheetCtx, pet.id)) {
                          return;
                        }
                        if (!sheetCtx.mounted) return;
                        await ref
                            .read(medicationRepoProvider)
                            .delete(existing.id);
                        await rescheduleMedicationReminders(ref.read);
                        if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                      }
                    },
                    child: const Text(
                      '删除',
                      style: TextStyle(color: AppTheme.warnRed),
                    ),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: () async {
                    if (nameCtl.text.trim().isEmpty) return;
                    // 新增/编辑前守卫：只读家庭成员直接提示，不写本地。
                    if (!await ensureWritable(ref, sheetCtx, pet.id)) return;
                    if (!sheetCtx.mounted) return;
                    final now = DateTime.now();
                    await ref
                        .read(medicationRepoProvider)
                        .upsert(
                          MedicationPlan(
                            id: existing?.id ?? '',
                            petId: pet.id,
                            name: nameCtl.text.trim(),
                            dose: doseCtl.text.trim(),
                            timesPerDay: times,
                            startAt: DateTime(
                              start.year,
                              start.month,
                              start.day,
                            ),
                            endAt: DateTime(end.year, end.month, end.day),
                            createdAt: existing?.createdAt ?? now,
                            updatedAt: now,
                          ),
                        );
                    await rescheduleMedicationReminders(ref.read);
                    if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                  },
                  child: Text(existing == null ? '创建' : '保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
