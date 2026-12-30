import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/bcs.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';
import '../health/medication_section.dart';
import '../health/quick_metric_sheet.dart';

/// 健康页：宠物切换 + 体重/体型状态大卡（极速游标抽屉）+ 趋势图 + 疫苗/驱虫一键完成 + 用药计划 + 搜索筛选记录。
class HealthPage extends ConsumerStatefulWidget {
  const HealthPage({super.key});

  @override
  ConsumerState<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends ConsumerState<HealthPage> {
  int _chartWindowDays = 90;
  HealthRecordType? _filter;
  String _searchQuery = '';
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
    final sorted = [...records]..sort((a, b) => b.date.compareTo(a.date));

    final weights = records
        .where((r) => r.type == HealthRecordType.weight && r.value != null)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    var chartWeights = _chartWindowDays == 0
        ? weights
        : weights
            .where((r) => r.date.isAfter(
                DateTime.now().subtract(Duration(days: _chartWindowDays))))
            .toList();
    if (chartWeights.length < 2) chartWeights = weights;

    final bcsRecords = records
        .where((r) => r.type == HealthRecordType.bcs && r.value != null)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final latestWeight = weights.isEmpty ? null : weights.last;
    final latestBcs = HealthCalculator.latestBcs(records);
    final weightChange = HealthCalculator.weightChange(records, 30);
    final weightStatus = HealthCalculator.weightStatus(pet, records);
    final weightDeltaTone = weightChange == null
        ? DeltaSemanticTone.neutral
        : HealthCalculator.weightDeltaTone(pet, records, weightChange.$1);

    Color toneColorOf(DeltaSemanticTone tone) => switch (tone) {
          DeltaSemanticTone.positive => p.success,
          DeltaSemanticTone.caution => p.warning,
          DeltaSemanticTone.alert => p.danger,
          DeltaSemanticTone.neutral => p.textSecondary,
        };

    (String, Color?)? bcsTrend;
    if (bcsRecords.length >= 2 &&
        bcsRecords.last.value != null &&
        bcsRecords[bcsRecords.length - 2].value != null) {
      final curScore = bcsRecords.last.value!.toInt();
      final prevScore = bcsRecords[bcsRecords.length - 2].value!.toInt();
      final d = curScore - prevScore;
      final tone = HealthCalculator.bcsDeltaTone(curScore, prevScore);
      bcsTrend = d > 0
          ? ('变丰满', toneColorOf(tone))
          : d < 0
              ? ('变紧致', toneColorOf(tone))
              : ('维持', null);
    }

    final prevById = <String, HealthRecord>{};
    for (final t in [HealthRecordType.weight, HealthRecordType.bcs]) {
      final asc = records.where((r) => r.type == t).toList()
        ..sort((a, b) => a.date.compareTo(b.date));
      for (var i = 1; i < asc.length; i++) {
        prevById[asc[i].id] = asc[i - 1];
      }
    }

    final typeCounts = <HealthRecordType, int>{};
    for (final r in records) {
      typeCounts[r.type] = (typeCounts[r.type] ?? 0) + 1;
    }
    final presentTypes = HealthRecordType.values
        .where((t) => typeCounts.containsKey(t))
        .toList();

    final q = _searchQuery.trim().toLowerCase();
    final filtered = sorted.where((r) {
      if (_filter != null && r.type != _filter) return false;
      if (q.isEmpty) return true;
      final hay = [
        r.type.label,
        r.textValue ?? '',
        r.diagnosis ?? '',
        r.notes ?? '',
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();

    final hasCycleRecords =
        records.any((r) => r.type == HealthRecordType.vaccine) ||
            records.any((r) => r.type == HealthRecordType.dewormIn) ||
            records.any((r) => r.type == HealthRecordType.dewormOut);

    return PageScaffold(
      title: '健康',
      leading: PetSwitcherChip(
        pet: pet,
        pets: pets,
        onSelect: (id) => ref.read(currentPetIdProvider.notifier).select(id),
        onAddPet: () => context.push('/pet/new'),
      ),
      actions: [
        const SyncButton(),
        // 低频入口收进菜单并带文字说明，避免顶栏一排看不懂的图标。
        PopupMenuButton<String>(
          tooltip: '更多',
          icon: Icon(PhosphorIconsBold.dotsThree, color: p.textSecondary),
          position: PopupMenuPosition.under,
          onSelected: (route) => route == '/calendar'
              ? context.push(route)
              : context.push(route, extra: pet),
          itemBuilder: (_) => [
            for (final (route, icon, label) in const [
              ('/calendar', PhosphorIconsDuotone.calendarBlank, '健康日历'),
              ('/health/vetcard', PhosphorIconsDuotone.fileText, '就诊健康卡'),
              ('/health/yearbook', PhosphorIconsDuotone.cake, '健康年报'),
            ])
              PopupMenuItem(
                value: route,
                child: Row(
                  children: [
                    Icon(icon, size: 19, color: p.accentText),
                    const SizedBox(width: 12),
                    Text(label, style: AppTheme.body(p.textPrimary)),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(width: 4),
      ],
      body: sorted.isEmpty
          ? EmptyView(
              icon: PhosphorIconsDuotone.heartbeat,
              title: '还没有健康记录',
              subtitle: '记录体重、疫苗、驱虫，到期自动提醒',
              action: FilledButton.icon(
                onPressed: () => context.push('/health/record/new'),
                icon: const Icon(PhosphorIconsDuotone.plus),
                label: const Text('记第一条'),
              ),
            )
          : RefreshIndicator.adaptive(
              onRefresh: () => manualSyncCurrentPet(ref, context),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 108),
                children: [
                  _DataHeader(
                    latestWeight: latestWeight?.value,
                    weightChange: weightChange?.$1,
                    weightDeltaColor: toneColorOf(weightDeltaTone),
                    weightStatus: weightStatus,
                    bcs: latestBcs?.value?.toInt(),
                    bcsBandText: latestBcs == null
                        ? null
                        : bcsBand(latestBcs.value!.toInt()),
                    bcsTrend: bcsTrend,
                    recordCount: sorted.length,
                    onWeightTap: () => showQuickMetricSheet(context),
                    onBcsTap: () =>
                        showQuickMetricSheet(context, initialBcs: true),
                    onAddTap: () => context.push('/health/record/new'),
                  ),
                  const SizedBox(height: 14),
                  if (chartWeights.length >= 2) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '体重走势',
                                  style: AppTheme.cardTitle(p.textPrimary),
                                ),
                                const SizedBox(width: 12),
                                // 窄屏大字号时整体等比缩小，不挤掉标题。
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: AppSegmentedControl<int>(
                                  compact: true,
                                  value: _chartWindowDays,
                                  items: const [
                                    (value: 90, label: '3月', icon: null),
                                    (value: 180, label: '半年', icon: null),
                                    (value: 365, label: '1年', icon: null),
                                    (value: 0, label: '全部', icon: null),
                                  ],
                                  onChanged: (v) =>
                                      setState(() => _chartWindowDays = v),
                                ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            _TrendChart(
                              weights: chartWeights,
                              targetWeight: pet.targetWeight,
                            ),
                            if (pet.targetWeight == null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: InkWell(
                                    onTap: () =>
                                        context.push('/pet/${pet.id}/edit'),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 2,
                                      ),
                                      child: Text(
                                        '设置目标体重，曲线显示参考线',
                                        style: AppTheme.footnote(p.accentText)
                                            .copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ] else
                    _ChartTeaser(weightCount: weights.length),

                  if (hasCycleRecords) ...[
                    AppSectionHeader(
                      title: '疫苗与驱虫',
                      icon: PhosphorIconsDuotone.syringe,
                      iconColor: p.accentText,
                    ),
                    _DueGroup(pet: pet, records: records),
                  ],
                  const SizedBox(height: 16),
                  MedicationSection(pet: pet),

                  AppSectionHeader(
                    title: '健康记录',
                    icon: PhosphorIconsDuotone.clipboardText,
                    iconColor: p.info,
                    badge: '${filtered.length}',
                  ),
                  if (records.length > 5) ...[
                    TextField(
                      controller: _searchCtl,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '搜索疫苗、药名、医院、诊断或备注…',
                        prefixIcon: const Icon(
                          PhosphorIconsDuotone.magnifyingGlass,
                          size: 18,
                        ),
                        suffixIcon: _searchQuery.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(
                                  PhosphorIconsDuotone.x,
                                  size: 16,
                                ),
                                onPressed: () {
                                  _searchCtl.clear();
                                  setState(() => _searchQuery = '');
                                },
                              ),
                      ),
                      style: AppTheme.subhead(p.textPrimary),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (presentTypes.length > 1) ...[
                    SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          SelectChip(
                            '全部 ${sorted.length}',
                            selected: _filter == null,
                            onSelected: (_) => setState(() => _filter = null),
                          ),
                          const SizedBox(width: 8),
                          for (final t in presentTypes) ...[
                            SelectChip(
                              '${t.label} ${typeCounts[t]}',
                              selected: _filter == t,
                              color: recordTypeColor(t, p),
                              onSelected: (_) => setState(
                                () => _filter = _filter == t ? null : t,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (filtered.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Center(
                          child: Text(
                            _searchQuery.isNotEmpty
                                ? '没有匹配的记录'
                                : '该类型还没有记录',
                            style: AppTheme.subhead(p.textTertiary),
                          ),
                        ),
                      ),
                    )
                  else
                    ..._groupedByMonth(pet, records, filtered, prevById),
                ],
              ),
            ),
    );
  }

  List<Widget> _groupedByMonth(
    Pet pet,
    List<HealthRecord> allRecords,
    List<HealthRecord> records,
    Map<String, HealthRecord> prevById,
  ) {
    final p = context.palette;
    final groups = <String, List<HealthRecord>>{};
    for (final r in records) {
      final key = '${r.date.year}年${r.date.month}月';
      groups.putIfAbsent(key, () => []).add(r);
    }
    final widgets = <Widget>[];
    for (final entry in groups.entries) {
      widgets.add(
        AppSectionHeader(
          title: entry.key,
          badge: '${entry.value.length}',
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
        ),
      );
      widgets.add(
        GroupedCard(
          dividerIndent: 58,
          children: [
            for (final r in entry.value)
              Dismissible(
                key: ValueKey('hr-${r.id}'),
                direction: DismissDirection.endToStart,
                confirmDismiss: (_) => ensureWritable(ref, context, r.petId),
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
                  final backup = r;
                  HapticFeedback.mediumImpact();
                  await ref.read(healthRepoProvider).delete(backup.id);
                  autoPushIfNeeded(ref, backup.petId);
                  if (mounted) {
                    showAutoToast(
                      context,
                      '已删除一条${backup.type.label}记录',
                      actionLabel: '撤销',
                      onAction: () async {
                        await ref.read(healthRepoProvider).upsert(backup);
                        autoPushIfNeeded(ref, backup.petId);
                      },
                    );
                  }
                },
                child: _RecordRow(
                  pet: pet,
                  allRecords: allRecords,
                  record: r,
                  previous: prevById[r.id],
                ),
              ),
          ],
        ),
      );
      widgets.add(const SizedBox(height: 4));
    }
    if (widgets.isEmpty) {
      widgets.add(
        Center(
          child: Text('暂无记录', style: AppTheme.subhead(p.textTertiary)),
        ),
      );
    }
    return widgets;
  }
}

class _DataHeader extends StatelessWidget {
  const _DataHeader({
    required this.latestWeight,
    required this.weightChange,
    this.weightDeltaColor,
    required this.weightStatus,
    required this.bcs,
    required this.bcsBandText,
    required this.bcsTrend,
    required this.recordCount,
    this.onWeightTap,
    this.onBcsTap,
    this.onAddTap,
  });

  final double? latestWeight;
  final double? weightChange;
  final Color? weightDeltaColor;
  final WeightStatus? weightStatus;
  final int? bcs;
  final String? bcsBandText;
  final (String, Color?)? bcsTrend;
  final int recordCount;
  final VoidCallback? onWeightTap;
  final VoidCallback? onBcsTap;
  final VoidCallback? onAddTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final deltaColor = weightDeltaColor ?? p.textSecondary;

    final statusToneColor = switch (weightStatus?.tone) {
      WeightStatusTone.ok => p.success,
      WeightStatusTone.warn => p.warning,
      WeightStatusTone.info => p.info,
      null => p.textSecondary,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: onWeightTap,
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '当前体重',
                              style: AppTheme.label(p.textSecondary),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              PhosphorIconsDuotone.slidersHorizontal,
                              size: 12,
                              color: p.accentText,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              latestWeight == null
                                  ? '—'
                                  : latestWeight!.toStringAsFixed(1),
                              style: AppTheme.displayNumber(
                                p.textPrimary,
                                size: 40,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'kg',
                              style: AppTheme.subhead(p.textSecondary).copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (weightChange != null &&
                                weightChange!.abs() >= 0.01) ...[
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: deltaColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '30天 ${weightChange! >= 0 ? "+" : ""}${weightChange!.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: deltaColor,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        ),
                      ],
                    ),
                  ),
                ),
                PressScale(
                  child: InkWell(
                    onTap: onAddTap,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: p.accentSoft,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            PhosphorIconsDuotone.plus,
                            size: 15,
                            color: p.accentText,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '记一笔',
                            style: AppTheme.footnote(p.accentText).copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (weightStatus != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: statusToneColor.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  weightStatus!.label,
                  style: AppTheme.captionSm(statusToneColor).copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Divider(height: 1, color: p.divider),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: onBcsTap,
                    behavior: HitTestBehavior.opaque,
                    child: Row(
                      children: [
                        Text('体型 BCS ', style: AppTheme.subhead(p.textSecondary)),
                        Flexible(
                          child: Text(
                            bcs == null
                                ? '未评估 · 点击记录'
                                : '$bcs/9${bcsBandText == null ? '' : ' · $bcsBandText'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.subhead(p.textPrimary).copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (bcsTrend != null) ...[
                          const SizedBox(width: 6),
                          Text(
                            '较上次${bcsTrend!.$1}',
                            style: AppTheme.captionSm(
                              bcsTrend!.$2 ?? p.textSecondary,
                            ).copyWith(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Text(
                  '共 $recordCount 条',
                  style: AppTheme.captionSm(p.textTertiary).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onBcsTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Text('1', style: AppTheme.captionSm(p.textTertiary)),
                    const SizedBox(width: 6),
                    for (var i = 1; i <= 9; i++) ...[
                      Builder(
                        builder: (_) {
                          final segColor = (i <= 2 || i >= 8)
                              ? p.danger
                              : (i == 4 || i == 5)
                                  ? p.success
                                  : p.warning;
                          return AnimatedContainer(
                            duration: Motion.fast,
                            width: i == bcs ? 24 : 9,
                            height: i == bcs ? 7 : 5,
                            decoration: BoxDecoration(
                              color: i == bcs
                                  ? segColor
                                  : segColor.withValues(
                                      alpha: i == 5 ? 0.40 : 0.20,
                                    ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          );
                        },
                      ),
                      if (i < 9) const SizedBox(width: 4),
                    ],
                    const SizedBox(width: 6),
                    Text('9', style: AppTheme.captionSm(p.textTertiary)),
                    const Spacer(),
                    Icon(
                      PhosphorIconsDuotone.pencilSimple,
                      size: 13,
                      color: p.accentText,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      '评估',
                      style: AppTheme.captionSm(p.accentText).copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.weights, this.targetWeight});

  final List<HealthRecord> weights;
  final double? targetWeight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final weightColor = p.accent;

    final first = weights.first.date;
    final lastDate = weights.last.date;
    double xOf(DateTime d) => d.difference(first).inDays.toDouble();
    final maxX = xOf(lastDate).clamp(1.0, double.infinity);

    final wValues = weights.map((r) => r.value!).toList();
    var minW = wValues.reduce((a, b) => a < b ? a : b);
    var maxW = wValues.reduce((a, b) => a > b ? a : b);
    if (targetWeight != null) {
      if (targetWeight! < minW) minW = targetWeight!;
      if (targetWeight! > maxW) maxW = targetWeight!;
    }
    final pad = (maxW - minW).clamp(0.2, 10.0) * 0.25;
    final minY = minW - pad;
    final maxY = maxW + pad;
    final range = maxY - minY;

    bool atFraction(double v, double f) =>
        ((v - minY) / range - f).abs() < 0.03;

    final spots = [
      for (final r in weights) FlSpot(xOf(r.date), r.value!),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 16, 4, 0),
      child: SizedBox(
        height: 196,
        child: LineChart(
          LineChartData(
            minX: 0,
            maxX: maxX,
            minY: minY,
            maxY: maxY,
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: range / 2,
              getDrawingHorizontalLine: (_) => FlLine(
                color: p.divider.withValues(alpha: 0.7),
                strokeWidth: 0.8,
                dashArray: [4, 4],
              ),
            ),
            borderData: FlBorderData(
              show: true,
              border: Border(
                bottom: BorderSide(color: p.divider, width: 1),
              ),
            ),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(),
              rightTitles: const AxisTitles(),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 22,
                  interval: (maxX / 2).clamp(1.0, double.infinity),
                  getTitlesWidget: (v, _) {
                    final d = first.add(Duration(days: v.toInt()));
                    return SideTitleWidget(
                      axisSide: AxisSide.bottom,
                      child: Text(
                        '${d.month}/${d.day}',
                        style: AppTheme.captionSm(p.textSecondary),
                      ),
                    );
                  },
                ),
              ),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 38,
                  interval: range / 2,
                  getTitlesWidget: (v, _) {
                    if (!atFraction(v, 0.5) &&
                        !atFraction(v, 1) &&
                        !atFraction(v, 0)) {
                      return const SizedBox.shrink();
                    }
                    return SideTitleWidget(
                      axisSide: AxisSide.left,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          v.toStringAsFixed(1),
                          maxLines: 1,
                          style: AppTheme.captionSm(p.textSecondary),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            lineTouchData: LineTouchData(
              enabled: true,
              touchSpotThreshold: 32,
              getTouchedSpotIndicator: (bar, spotIndexes) => [
                for (final _ in spotIndexes)
                  TouchedSpotIndicatorData(
                    FlLine(
                      color: weightColor.withValues(alpha: 0.40),
                      strokeWidth: 1.2,
                    ),
                    FlDotData(
                      show: true,
                      getDotPainter: (spot, x, b, i) => FlDotCirclePainter(
                        radius: 4.5,
                        color: weightColor,
                        strokeWidth: 2.5,
                        strokeColor: p.surface,
                      ),
                    ),
                  ),
              ],
              touchTooltipData: LineTouchTooltipData(
                getTooltipColor: (_) => p.surface,
                tooltipRoundedRadius: 12,
                tooltipPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                tooltipBorder: BorderSide(color: p.divider),
                getTooltipItems: (spots) => [
                  for (final s in spots)
                    () {
                      final d = first.add(Duration(days: s.x.toInt()));
                      return LineTooltipItem(
                        '${d.month}/${d.day}  ${s.y.toStringAsFixed(1)} kg',
                        TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      );
                    }(),
                ],
              ),
            ),
            extraLinesData: targetWeight == null
                ? null
                : ExtraLinesData(
                    horizontalLines: [
                      HorizontalLine(
                        y: targetWeight!,
                        color: p.gold.withValues(alpha: 0.85),
                        strokeWidth: 1.3,
                        dashArray: [5, 4],
                        label: HorizontalLineLabel(
                          show: true,
                          alignment: Alignment.topRight,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: p.goldText,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          labelResolver: (_) =>
                              '目标 ${targetWeight!.toStringAsFixed(1)}kg',
                        ),
                      ),
                    ],
                  ),
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                isCurved: false,
                color: weightColor,
                barWidth: 2.5,
                dotData: FlDotData(
                  show: true,
                  getDotPainter: (spot, percent, bar, index) {
                    if (index == spots.length - 1) {
                      return FlDotCirclePainter(
                        radius: 5,
                        color: weightColor,
                        strokeWidth: 3.5,
                        strokeColor: p.surface,
                      );
                    }
                    if (weights.length > 12) {
                      return FlDotCirclePainter(
                        radius: 0.1,
                        color: Colors.transparent,
                        strokeWidth: 0,
                        strokeColor: Colors.transparent,
                      );
                    }
                    return FlDotCirclePainter(
                      radius: 3.5,
                      color: weightColor,
                      strokeWidth: 2,
                      strokeColor: p.surface,
                    );
                  },
                ),
                belowBarData: BarAreaData(
                  show: true,
                  gradient: LinearGradient(
                    colors: [
                      weightColor.withValues(alpha: 0.16),
                      weightColor.withValues(alpha: 0.0),
                    ],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChartTeaser extends StatelessWidget {
  const _ChartTeaser({required this.weightCount});

  final int weightCount;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = weightCount == 0
        ? '记录体重后，这里会出现体重趋势图'
        : '已有 1 次体重，再记 1 次即可看到趋势对比';
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              PhosphorIconsDuotone.chartLineUp,
              size: 18,
              color: p.accentText,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text, style: AppTheme.subhead(p.textSecondary)),
            ),
            const SizedBox(width: 8),
            InkWell(
              onTap: () => context.push(
                '/health/record/new',
                extra: HealthRecordType.weight.name,
              ),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: p.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '记体重',
                  style: AppTheme.footnote(p.accentText).copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DueGroup extends ConsumerWidget {
  const _DueGroup({required this.pet, required this.records});

  final Pet pet;
  final List<HealthRecord> records;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const types = [
      HealthRecordType.vaccine,
      HealthRecordType.dewormIn,
      HealthRecordType.dewormOut,
    ];
    return GroupedCard(
      dividerIndent: 60,
      children: [
        for (final t in types) _DueRow(pet: pet, records: records, type: t),
      ],
    );
  }
}

class _DueRow extends ConsumerWidget {
  const _DueRow({
    required this.pet,
    required this.records,
    required this.type,
  });

  final Pet pet;
  final List<HealthRecord> records;
  final HealthRecordType type;

  Future<void> _confirmComplete(
    BuildContext context,
    WidgetRef ref,
    HealthRecord? latest,
  ) async {
    final cycle = latest?.cycleDays;
    final next = DateTime.now().add(Duration(days: cycle ?? 0));
    final nextText = cycle == null ? '' : '\n下次提醒：${next.month}月${next.day}日';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheetCtx) {
        final p = sheetCtx.palette;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '今天完成「${type.label}」？',
                  style: AppTheme.title(p.textPrimary),
                ),
                const SizedBox(height: 8),
                Text(
                  '会记一条今天的记录${cycle == null ? '' : '，周期沿用每 $cycle 天'}$nextText',
                  style: AppTheme.subhead(p.textSecondary),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(sheetCtx, true),
                    child: const Text('记为今天已完成'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetCtx, false),
                    child: const Text('取消'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (ok != true || !context.mounted) return;
    if (!await ensureWritable(ref, context, pet.id)) return;
    final now = DateTime.now();
    await ref.read(healthRepoProvider).upsert(
          HealthRecord(
            id: '',
            petId: pet.id,
            type: type,
            date: DateTime(now.year, now.month, now.day),
            cycleDays: cycle,
            createdAt: now,
            updatedAt: now,
          ),
        );
    try {
      final petFresh = await ref.read(petRepoProvider).getById(pet.id);
      if (petFresh != null) {
        await NotificationService.syncPetReminders(
          petFresh,
          await ref.read(healthRepoProvider).getByPet(pet.id),
          enabled: ref.read(appSettingsProvider).reminderEnabled,
          daysBefore: ref.read(appSettingsProvider).reminderDaysBefore,
        );
      }
      await rescheduleDailyDigest(ref.read);
    } catch (_) {}
    autoPushIfNeeded(ref, pet.id);
    if (context.mounted) {
      HapticFeedback.mediumImpact();
      showAutoToast(
        context,
        cycle == null ? '已记录 🐾' : '已记录，下次 ${next.month}月${next.day}日 🐾',
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final due = HealthCalculator.nextDue(records, type);
    final latest = records
        .where((r) => r.type == type)
        .fold<HealthRecord?>(
          null,
          (last, r) => last == null || r.date.isAfter(last.date) ? r : last,
        );

    final today = DateTime.now();
    int? days;
    if (due != null) {
      days = due
          .difference(DateTime(today.year, today.month, today.day))
          .inDays;
    }
    final Color color = days == null
        ? p.textSecondary
        : days <= 0
            ? p.danger
            : days <= 7
                ? p.warning
                : p.success;
    final typeColor = recordTypeColor(type, p);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: typeColor.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(recordTypeIcon(type), size: 18, color: typeColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(type.label, style: AppTheme.cardTitle(p.textPrimary)),
                const SizedBox(height: 2),
                Text(
                  latest == null
                      ? '还没有记录，添加后自动推算下次时间'
                      : due != null
                          ? '${due.month}月${due.day}日'
                          : '上次 ${latest.date.year}/${latest.date.month}/${latest.date.day}'
                              '${latest.textValue == null ? "" : " · ${latest.textValue}"}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: days == null ? p.textSecondary : color,
                    fontWeight:
                        days == null ? FontWeight.w400 : FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (days == null)
            InkWell(
              onTap: () =>
                  context.push('/health/record/new', extra: type.name),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: p.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '去记录',
                  style: AppTheme.captionSm(p.accentText)
                      .copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            )
          else ...[
            GestureDetector(
              onTap: () =>
                  context.push('/health/record/new', extra: type.name),
              child: DueBadge(daysLeft: days),
            ),
            const SizedBox(width: 6),
            MiniActionButton(
              '完成',
              onTap: () => _confirmComplete(context, ref, latest),
            ),
          ],
        ],
      ),
    );
  }
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({
    required this.pet,
    required this.allRecords,
    required this.record,
    this.previous,
  });

  final Pet pet;
  final List<HealthRecord> allRecords;
  final HealthRecord record;
  final HealthRecord? previous;

  Color _resolveToneColor(ChongjiPalette p, DeltaSemanticTone tone) =>
      switch (tone) {
        DeltaSemanticTone.positive => p.success,
        DeltaSemanticTone.caution => p.warning,
        DeltaSemanticTone.alert => p.danger,
        DeltaSemanticTone.neutral => p.textSecondary,
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = recordTypeColor(record.type, p);
    Widget? subtitle;
    if (record.type == HealthRecordType.weight) {
      Color? overrideColor;
      if (record.value != null && previous?.value != null) {
        final historyUpTo = allRecords
            .where((r) => !r.date.isAfter(record.date))
            .toList();
        final tone = HealthCalculator.weightDeltaTone(
          pet,
          historyUpTo,
          record.value! - previous!.value!,
          now: record.date,
        );
        overrideColor = _resolveToneColor(p, tone);
      }
      subtitle = _DeltaText(
        current: record.value,
        previous: previous?.value,
        unit: 'kg',
        upLabel: '上升',
        downLabel: '下降',
        fixed: 2,
        deltaColor: overrideColor,
      );
    } else if (record.type == HealthRecordType.bcs) {
      Color? overrideColor;
      if (record.value != null && previous?.value != null) {
        final tone = HealthCalculator.bcsDeltaTone(
          record.value!.toInt(),
          previous!.value!.toInt(),
        );
        overrideColor = _resolveToneColor(p, tone);
      }
      subtitle = _DeltaText(
        current: record.value,
        previous: previous?.value,
        unit: '分',
        upLabel: '上调',
        downLabel: '下调',
        flatLabel: '维持',
        fixed: 0,
        prefix: bcsBand(record.value?.toInt() ?? 5),
        deltaColor: overrideColor,
      );
    } else {
      final text = [
        if (record.textValue != null && record.textValue!.isNotEmpty)
          record.textValue!,
        if (record.diagnosis != null && record.diagnosis!.isNotEmpty)
          record.diagnosis!,
        if (record.notes != null && record.notes!.isNotEmpty) record.notes!,
      ].join(' · ');
      subtitle =
          text.isEmpty ? null : Text(text, style: AppTheme.footnote(p.textSecondary));
    }

    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      onTap: () => context.push('/health/record/${record.id}/edit'),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(recordTypeIcon(record.type), size: 17, color: color),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              record.type == HealthRecordType.weight
                  ? '${record.value} kg'
                  : record.type.label,
              style: AppTheme.cardTitle(p.textPrimary).copyWith(fontSize: 14),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${record.date.month}/${record.date.day}',
            style: AppTheme.captionSm(p.textTertiary).copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      subtitle: subtitle == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 1.5),
              child: DefaultTextStyle.merge(
                style: AppTheme.footnote(p.textSecondary),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: subtitle,
              ),
            ),
    );
  }
}

class _DeltaText extends StatelessWidget {
  const _DeltaText({
    required this.current,
    required this.previous,
    required this.unit,
    required this.upLabel,
    required this.downLabel,
    this.flatLabel = '持平',
    this.fixed = 2,
    this.prefix = '',
    this.deltaColor,
  });

  final double? current;
  final double? previous;
  final String unit;
  final String upLabel;
  final String downLabel;
  final String flatLabel;
  final int fixed;
  final String prefix;
  final Color? deltaColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final cur = current;
    final prev = previous;
    if (cur == null) return const SizedBox.shrink();
    if (prev == null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (prefix.isNotEmpty)
            Flexible(
              child: Text(prefix, style: AppTheme.footnote(p.textSecondary)),
            ),
          if (prefix.isNotEmpty) const SizedBox(width: 6),
          Text('首次记录', style: AppTheme.footnote(p.textSecondary)),
        ],
      );
    }
    final d = cur - prev;
    final Color color;
    final String label;
    if (d > 0) {
      color = deltaColor ?? p.textSecondary;
      label = '+${d.toStringAsFixed(fixed)}$unit $upLabel';
    } else if (d < 0) {
      color = deltaColor ?? p.textSecondary;
      label = '${d.toStringAsFixed(fixed)}$unit $downLabel';
    } else {
      color = p.textSecondary;
      label = flatLabel;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (prefix.isNotEmpty)
          Flexible(
            child: Text(prefix, style: AppTheme.footnote(p.textSecondary)),
          ),
        if (prefix.isNotEmpty) const SizedBox(width: 6),
        Flexible(
          child: Text(
            '较上次 $label',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.footnote(color).copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
