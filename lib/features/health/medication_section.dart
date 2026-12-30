import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models/medication.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';

/// 健康页「用药计划」区块：进行中计划（带疗程进度）+ 可折叠已结束计划 + 添加。
class MedicationSection extends ConsumerStatefulWidget {
  const MedicationSection({super.key, required this.pet});

  final Pet pet;

  @override
  ConsumerState<MedicationSection> createState() => _MedicationSectionState();
}

class _MedicationSectionState extends ConsumerState<MedicationSection> {
  bool _showFinished = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pet = widget.pet;
    final plans =
        ref.watch(medicationPlansProvider(pet.id)).valueOrNull ??
        const <MedicationPlan>[];
    final logs =
        ref.watch(medLogsProvider(pet.id)).valueOrNull ??
        const <String, Set<int>>{};

    final ongoing = plans.where((x) => x.isOngoing).toList();
    final finished = plans.where((x) => !x.isOngoing).toList()
      ..sort((a, b) => b.endAt.compareTo(a.endAt));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('用药', style: AppTheme.title(p.textPrimary))),
            SectionLink(
              '添加',
              icon: PhosphorIconsBold.plus,
              onTap: () => _openForm(context, pet, null),
            ),
          ],
        ),
        if (ongoing.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              finished.isNotEmpty ? '现在没有在吃的药' : '在吃药时加进来，会按时提醒，也能打卡',
              style: AppTheme.body(p.textSecondary),
            ),
          )
        else
          SoftCard(
            children: [
              for (final plan in ongoing)
                _PlanRow(
                  pet: pet,
                  plan: plan,
                  taken: logs[plan.id] ?? const <int>{},
                  onEdit: () => _openForm(context, pet, plan),
                ),
            ],
          ),
        if (finished.isNotEmpty) ...[
          InkWell(
            onTap: () => setState(() => _showFinished = !_showFinished),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  Text(
                    '吃完的药 ${finished.length}',
                    style: AppTheme.subhead(
                      p.textSecondary,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    _showFinished
                        ? PhosphorIconsBold.caretUp
                        : PhosphorIconsBold.caretDown,
                    size: 13,
                    color: p.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (_showFinished)
            SoftCard(
              children: [
                for (final plan in finished)
                  InkWell(
                    onTap: () => _openForm(context, pet, plan),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 54),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${plan.name}${plan.dose.isEmpty ? '' : '，${plan.dose}'}',
                                  style: AppTheme.body(p.textPrimary),
                                ),
                                Text(
                                  '${plan.startAt.month}月${plan.startAt.day}日到${plan.endAt.month}月${plan.endAt.day}日，每天 ${plan.timesPerDay} 次',
                                  style: AppTheme.footnote(p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            PhosphorIconsBold.caretRight,
                            size: 15,
                            color: p.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ],
    );
  }

  Future<void> _openForm(
    BuildContext context,
    Pet pet,
    MedicationPlan? existing,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _MedicationFormSheet(pet: pet, existing: existing),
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
    final all = plan.timesPerDay;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = DateTime(
      plan.startAt.year,
      plan.startAt.month,
      plan.startAt.day,
    );
    final end = DateTime(plan.endAt.year, plan.endAt.month, plan.endAt.day);
    final totalDays = (end.difference(start).inDays + 1).clamp(1, 3650);
    final dayIdx = (today.difference(start).inDays + 1).clamp(1, totalDays);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: onEdit,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${plan.name}${plan.dose.isEmpty ? '' : '，${plan.dose}'}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.cardTitle(
                          p.textPrimary,
                        ).copyWith(fontSize: 17),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '第 $dayIdx 天，共 $totalDays 天\n${plan.slotTimesLabel.replaceAll(' / ', '、')}',
                        style: AppTheme.footnote(p.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              for (var slot = 0; slot < all; slot++)
                CheckDot(
                  checked: taken.contains(slot),
                  semanticLabel: '${plan.name} 第${slot + 1}次用药',
                  onTap: () async {
                    HapticFeedback.selectionClick();
                    if (!await ensureWritable(ref, context, pet.id)) return;
                    if (taken.contains(slot)) {
                      await ref
                          .read(medicationRepoProvider)
                          .untake(plan.id, slot);
                    } else {
                      await ref
                          .read(medicationRepoProvider)
                          .take(plan.id, slot);
                    }
                    ref.invalidate(medLogsProvider(pet.id));
                    autoPushIfNeeded(ref, pet.id);
                  },
                ),
              IconButton(
                icon: Icon(
                  PhosphorIconsBold.dotsThreeVertical,
                  size: 19,
                  color: p.textSecondary,
                ),
                tooltip: '修改${plan.name}',
                onPressed: onEdit,
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (dayIdx / totalDays).clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: p.surfaceAlt,
            color: p.buttonBg,
          ),
        ],
      ),
    );
  }
}

/// 计划表单弹层：使用 State 管理控制器生命周期，统一使用 SelectChip / FormDateField / showConfirmDialog。
class _MedicationFormSheet extends ConsumerStatefulWidget {
  const _MedicationFormSheet({required this.pet, this.existing});

  final Pet pet;
  final MedicationPlan? existing;

  @override
  ConsumerState<_MedicationFormSheet> createState() =>
      _MedicationFormSheetState();
}

class _MedicationFormSheetState extends ConsumerState<_MedicationFormSheet> {
  late final TextEditingController _nameCtl;
  late final TextEditingController _doseCtl;
  late int _times;
  late DateTime _start;
  late DateTime _end;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtl = TextEditingController(text: e?.name ?? '');
    _doseCtl = TextEditingController(text: e?.dose ?? '');
    _times = e?.timesPerDay ?? 2;
    _start = e?.startAt ?? DateTime.now();
    _end = e?.endAt ?? DateTime.now().add(const Duration(days: 7));
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _doseCtl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_nameCtl.text.trim().isEmpty) {
      showAutoToast(context, '请填写药名');
      return;
    }
    if (!await ensureWritable(ref, context, widget.pet.id)) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final e = widget.existing;
      await ref
          .read(medicationRepoProvider)
          .upsert(
            MedicationPlan(
              id: e?.id ?? '',
              petId: widget.pet.id,
              name: _nameCtl.text.trim(),
              dose: _doseCtl.text.trim(),
              timesPerDay: _times,
              startAt: DateTime(_start.year, _start.month, _start.day),
              endAt: DateTime(_end.year, _end.month, _end.day),
              createdAt: e?.createdAt ?? now,
              updatedAt: now,
            ),
          );
      await rescheduleMedicationReminders(ref.read);
      autoPushIfNeeded(ref, widget.pet.id);
      if (mounted) {
        HapticFeedback.mediumImpact();
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final e = widget.existing;
    if (e == null || _saving) return;
    final sure = await showConfirmDialog(
      context,
      title: '删除该用药计划？',
      content: '删除后关联提醒也会取消。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (sure != true || !mounted) return;
    if (!await ensureWritable(ref, context, widget.pet.id)) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(medicationRepoProvider).delete(e.id);
      await rescheduleMedicationReminders(ref.read);
      autoPushIfNeeded(ref, widget.pet.id);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isEdit = widget.existing != null;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isEdit ? '编辑用药计划' : '新增用药计划',
              style: AppTheme.title(p.textPrimary),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameCtl,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: '药名',
                hintText: '如 速诺 / 消炎药',
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _doseCtl,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: '单次剂量（可选）',
                hintText: '如 半片 / 1mL',
                counterText: '',
              ),
            ),
            const SizedBox(height: 14),
            Text('每日次数', style: AppTheme.fieldLabel(p.textSecondary)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in const [1, 2, 3])
                  SelectChip(
                    '$t 次',
                    selected: _times == t,
                    onSelected: (_) => setState(() => _times = t),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FormDateField(
                    label: '开始日期',
                    value: _start,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                    onChanged: (d) => setState(() {
                      _start = d;
                      if (_end.isBefore(d)) _end = d;
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FormDateField(
                    label: '结束日期',
                    value: _end,
                    firstDate: _start,
                    lastDate: DateTime(2100),
                    onChanged: (d) => setState(() => _end = d),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                if (isEdit)
                  TextButton.icon(
                    onPressed: _saving ? null : _delete,
                    icon: Icon(
                      PhosphorIconsDuotone.trashSimple,
                      size: 18,
                      color: p.danger,
                    ),
                    label: Text('删除', style: TextStyle(color: p.danger)),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(isEdit ? '保存' : '创建计划'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
