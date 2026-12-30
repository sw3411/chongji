import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/bcs.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';
import 'due_section.dart';
import 'medication_section.dart';
import 'quick_metric_sheet.dart';
import 'record_detail_sheet.dart';
import 'weight_curve.dart';

/// 健康页：色带里是体重和曲线；下面依次是该做的事、体型、用药、全部记录。
class HealthPage extends ConsumerStatefulWidget {
  const HealthPage({super.key});

  @override
  ConsumerState<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends ConsumerState<HealthPage> {
  int _windowDays = 90;
  HealthRecordType? _filter;
  String _query = '';
  final _searchCtl = TextEditingController();

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    if (pets.isEmpty) {
      return PageScaffold(
        title: '健康',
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

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: p.canvas,
        body: RefreshIndicator.adaptive(
          onRefresh: () => manualSyncCurrentPet(ref, context),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              _WeightBand(
                pet: pet,
                records: records,
                windowDays: _windowDays,
                onWindow: (v) => setState(() => _windowDays = v),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Links(pet: pet),
                    const SizedBox(height: 22),
                    DueSection(pet: pet, records: records),
                    const SizedBox(height: 22),
                    _BodyShape(records: records),
                    const SizedBox(height: 22),
                    MedicationSection(pet: pet),
                    const SizedBox(height: 22),
                    ..._recordList(pet, records),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _recordList(Pet pet, List<HealthRecord> records) {
    final p = context.palette;
    final sorted = [...records]..sort((a, b) => b.date.compareTo(a.date));
    final counts = <HealthRecordType, int>{};
    for (final r in records) {
      counts[r.type] = (counts[r.type] ?? 0) + 1;
    }
    final types = HealthRecordType.values.where(counts.containsKey).toList();
    // 筛选的类型被删光后回到全部，不留一个空列表。
    final filter = counts.containsKey(_filter) ? _filter : null;

    // 体重与体型和各自的上一次比。
    final previous = <String, HealthRecord>{};
    for (final t in const [HealthRecordType.weight, HealthRecordType.bcs]) {
      HealthRecord? newer;
      for (final r in sorted.where((r) => r.type == t && r.value != null)) {
        if (newer != null) previous[newer.id] = r;
        newer = r;
      }
    }

    final q = _query.trim().toLowerCase();
    final shown = sorted.where((r) {
      if (filter != null && r.type != filter) return false;
      return q.isEmpty ||
          [
            r.type.label,
            r.textValue,
            r.diagnosis,
            r.notes,
          ].whereType<String>().join(' ').toLowerCase().contains(q);
    }).toList();

    final rows = <Widget>[];
    String? month;
    var card = <Widget>[];
    final thisYear = DateTime.now().year;
    for (final r in shown) {
      final key = r.date.year == thisYear
          ? '${r.date.month}月'
          : '${r.date.year}年${r.date.month}月';
      if (key != month) {
        month = key;
        card = [];
        final rowsOfMonth = card;
        rows.add(
          Padding(
            padding: EdgeInsets.fromLTRB(4, rows.isEmpty ? 10 : 18, 0, 8),
            child: Text(key, style: AppTheme.label(p.textSecondary)),
          ),
        );
        rows.add(SoftCard(children: rowsOfMonth));
      }
      card.add(_dismissible(r, previous[r.id]));
    }

    return [
      Row(
        children: [
          Expanded(child: Text('记录', style: AppTheme.title(p.textPrimary))),
          SectionLink(
            '添加',
            icon: PhosphorIconsBold.plus,
            onTap: () => context.push('/health/record/new'),
          ),
        ],
      ),
      if (records.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '还没有健康记录。体重、疫苗、驱虫、就诊都可以记在这里。',
            style: AppTheme.body(p.textSecondary),
          ),
        ),
      if (records.length > 5) ...[
        const SizedBox(height: 6),
        TextField(
          controller: _searchCtl,
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            isDense: true,
            hintText: '搜药名、医院、诊断或备注',
            prefixIcon: const Icon(
              PhosphorIconsRegular.magnifyingGlass,
              size: 20,
            ),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空',
                    icon: const Icon(PhosphorIconsBold.x, size: 16),
                    onPressed: () {
                      _searchCtl.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
          style: AppTheme.body(p.textPrimary),
        ),
      ],
      if (types.length > 1) ...[
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              SelectChip(
                '全部 ${sorted.length}',
                selected: filter == null,
                onSelected: (_) => setState(() => _filter = null),
              ),
              for (final t in types) ...[
                const SizedBox(width: 8),
                SelectChip(
                  '${t.label} ${counts[t]}',
                  selected: filter == t,
                  onSelected: (_) =>
                      setState(() => _filter = filter == t ? null : t),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
      if (records.isNotEmpty && shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Text(
            '没有找到「${_query.trim()}」，换个词试试',
            style: AppTheme.body(p.textSecondary),
          ),
        ),
      ...rows,
    ];
  }

  Widget _dismissible(HealthRecord r, HealthRecord? previous) {
    final p = context.palette;
    return Dismissible(
      key: ValueKey('hr-${r.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) => ensureWritable(ref, context, r.petId),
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
        HapticFeedback.mediumImpact();
        await ref.read(healthRepoProvider).delete(r.id);
        autoPushIfNeeded(ref, r.petId);
        if (!mounted) return;
        showAutoToast(
          context,
          '已删除一条${r.type.label}记录',
          actionLabel: '撤销',
          onAction: () async {
            await ref.read(healthRepoProvider).upsert(r);
            autoPushIfNeeded(ref, r.petId);
          },
        );
      },
      child: _RecordRow(record: r, previous: previous),
    );
  }
}

/// 色带：标题、当前体重、曲线和时间范围。
class _WeightBand extends StatelessWidget {
  const _WeightBand({
    required this.pet,
    required this.records,
    required this.windowDays,
    required this.onWindow,
  });

  final Pet pet;
  final List<HealthRecord> records;
  final int windowDays;
  final ValueChanged<int> onWindow;

  @override
  Widget build(BuildContext context) {
    final weights =
        records
            .where((r) => r.type == HealthRecordType.weight && r.value != null)
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));
    var shown = weights;
    if (windowDays > 0) {
      final from = DateTime.now().subtract(Duration(days: windowDays));
      shown = weights.where((r) => r.date.isAfter(from)).toList();
      // 这段时间不够画线就退回全部，不给一块空白。
      if (shown.length < 2) shown = weights;
    }
    final status = HealthCalculator.weightStatus(pet, records);
    const ink = AppTheme.onFill;

    return PawBand(
      curve: 18,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: 22,
          top: MediaQuery.paddingOf(context).top + 8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 20, right: 12),
              child: SizedBox(
                height: 44,
                child: Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${pet.name}的健康',
                          maxLines: 1,
                          style: AppTheme.largeTitle(ink),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const SyncButtonLight(shadows: false),
                    PetSwitchPill(pet: pet),
                  ],
                ),
              ),
            ),
            if (weights.isEmpty)
              const _FirstWeigh()
            else
              Semantics(
                button: true,
                label: '当前体重 ${weightText(weights.last.value!)} 公斤，点一下记新的',
                onTap: () => showQuickMetricSheet(context),
                excludeSemantics: true,
                child: InkWell(
                  onTap: () => showQuickMetricSheet(context),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                    child: Row(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width * 0.52,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  weightText(weights.last.value!),
                                  style: AppTheme.displayNumber(ink, size: 76),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '公斤',
                                  style: AppTheme.cardTitle(
                                    ink,
                                  ).copyWith(fontSize: 18),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                shown.length < 2
                                    ? '再称一次就能看到变化'
                                    : weightChangeText(shown.first, shown.last),
                                textAlign: TextAlign.end,
                                style: AppTheme.body(ink),
                              ),
                              if (status != null)
                                Text(
                                  _statusText(status),
                                  textAlign: TextAlign.end,
                                  style: AppTheme.footnote(ink),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (shown.length >= 2) ...[
              const SizedBox(height: 4),
              WeightCurve(
                weights: shown,
                color: ink,
                targetWeight: pet.targetWeight,
              ),
              const SizedBox(height: 6),
              _WindowPicker(value: windowDays, onChanged: onWindow),
            ],
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

extension on _WeightBand {
  /// 设了目标就直说差多少；没设沿用体型给出的判断。
  String _statusText(WeightStatus status) {
    final target = pet.targetWeight;
    final now = HealthCalculator.latestWeight(records)?.value;
    if (target == null || target <= 0 || now == null) {
      return status.label.replaceAll('kg', ' 公斤');
    }
    if (status.tone == WeightStatusTone.ok) return '已经接近目标';
    final d = now - target;
    return '比目标${d > 0 ? '重' : '轻'} ${weightText(d.abs())} 公斤';
  }
}

class _FirstWeigh extends StatelessWidget {
  const _FirstWeigh();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '还没称过体重。称两次就能看到曲线。',
              style: AppTheme.body(AppTheme.onFill),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: AppTheme.onFill,
            ),
            onPressed: () => showQuickMetricSheet(context),
            child: const Text('记体重'),
          ),
        ],
      ),
    );
  }
}

/// 色带上的时间范围：选中的一段是白底。
class _WindowPicker extends StatelessWidget {
  const _WindowPicker({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  static const _items = [(90, '3个月'), (180, '半年'), (365, '一年'), (0, '全部')];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (final (days, label) in _items)
            Expanded(
              child: Semantics(
                button: true,
                selected: value == days,
                label: '看$label的曲线',
                onTap: () => onChanged(days),
                excludeSemantics: true,
                child: InkResponse(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onChanged(days);
                  },
                  child: SizedBox(
                    height: 44,
                    child: Center(
                      child: AnimatedContainer(
                        duration: Motion.fast,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: ShapeDecoration(
                          shape: const StadiumBorder(),
                          color: value == days
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            style: AppTheme.subhead(
                              value == days ? AppTheme.onFill : AppTheme.onFill,
                            ).copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 三个相关页面，文字直说。
class _Links extends StatelessWidget {
  const _Links({required this.pet});

  final Pet pet;

  @override
  Widget build(BuildContext context) {
    Widget link(String label, VoidCallback onTap) => Expanded(
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        onPressed: onTap,
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
      ),
    );
    return Row(
      children: [
        link('就诊卡', () => context.push('/health/vetcard', extra: pet)),
        const SizedBox(width: 10),
        link('日历', () => context.push('/calendar')),
        const SizedBox(width: 10),
        link('年度回顾', () => context.push('/health/yearbook', extra: pet)),
      ],
    );
  }
}

/// 体型：九格里点亮当前一格，整行可点去评估。
class _BodyShape extends StatelessWidget {
  const _BodyShape({required this.records});

  final List<HealthRecord> records;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final list =
        records
            .where((r) => r.type == HealthRecordType.bcs && r.value != null)
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    final score = list.isEmpty ? null : list.first.value!.toInt();
    final before = list.length < 2 ? null : list[1].value!.toInt();
    final trend = score == null || before == null
        ? null
        : score > before
        ? '比上次丰满'
        : score < before
        ? '比上次紧致'
        : '和上次一样';
    void open() => showQuickMetricSheet(context, initialBcs: true);

    return Semantics(
      button: true,
      label: score == null
          ? '体型，还没评估过，点一下评估'
          : '体型 $score 分，满分 9，${bcsBand(score)}，点一下重新评估',
      onTap: open,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: open,
        child: SoftCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('体型', style: AppTheme.title(p.textPrimary)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    score == null
                        ? '还没评估过'
                        : [bcsBand(score), if (trend != null) trend].join('，'),
                    textAlign: TextAlign.end,
                    style: AppTheme.body(p.textSecondary),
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
            const SizedBox(height: 10),
            Row(
              children: [
                for (var i = 1; i <= 9; i++) ...[
                  if (i > 1) const SizedBox(width: 4),
                  Expanded(
                    child: Container(
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: i == score ? p.buttonBg : p.surfaceAlt,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$i',
                          style: AppTheme.bigNumber(
                            i == score ? AppTheme.onFill : p.textSecondary,
                            size: 16,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final (text, align) in const [
                  ('太瘦', TextAlign.start),
                  ('理想', TextAlign.center),
                  ('太胖', TextAlign.end),
                ])
                  Expanded(
                    child: Text(
                      text,
                      textAlign: align,
                      style: AppTheme.captionSm(p.textSecondary),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 一条记录：日期、内容、和上次比的变化。
class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record, this.previous});

  final HealthRecord record;
  final HealthRecord? previous;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = record;
    final measured =
        r.type == HealthRecordType.weight || r.type == HealthRecordType.bcs;
    final before = previous?.value;
    final now = r.value;
    String? change;
    if (measured && before != null && now != null) {
      final d = now - before;
      change = r.type == HealthRecordType.weight
          ? d.abs() < 0.005
                ? '没变'
                : '${d > 0 ? '重' : '轻'}了 ${weightText(d.abs())}'
          : d == 0
          ? '没变'
          : d > 0
          ? '高了 ${d.toInt()}'
          : '低了 ${-d.toInt()}';
    }
    final detail = [
      if (r.textValue?.trim().isNotEmpty ?? false) r.textValue!.trim(),
      if (r.diagnosis?.trim().isNotEmpty ?? false) r.diagnosis!.trim(),
      if (r.notes?.trim().isNotEmpty ?? false) r.notes!.trim(),
    ].join('，');

    return InkWell(
      onTap: () => showRecordDetail(context, r),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 56),
              child: Text(
                '${r.date.month}.${r.date.day}',
                style: AppTheme.bigNumber(p.textPrimary, size: 17),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    recordTitle(r),
                    style: AppTheme.body(p.textPrimary).copyWith(fontSize: 16),
                  ),
                  if (detail.isNotEmpty)
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.footnote(p.textSecondary),
                    ),
                ],
              ),
            ),
            if (change != null) ...[
              const SizedBox(width: 10),
              Text(change, style: AppTheme.subhead(p.textSecondary)),
            ],
          ],
        ),
      ),
    );
  }
}
