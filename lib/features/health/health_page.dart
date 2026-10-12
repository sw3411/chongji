import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/bcs.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';
import '../health/medication_section.dart';
import '../../shared/widgets/sync_button.dart';

/// 健康页：沉浸式健康大卡（渐变 + 背景 sparkline）+ 趋势图 +
/// 疫苗/驱虫到期 + 类型筛选 + 按月分组记录。
class HealthPage extends ConsumerStatefulWidget {
  const HealthPage({super.key});

  @override
  ConsumerState<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends ConsumerState<HealthPage> {
  /// 体重图窗口（天）：90/180/365/0=全部。
  int _chartWindowDays = 90;

  HealthRecordType? _filter;

  @override
  Widget build(BuildContext context) {
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    if (pets.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('健康')),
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
    final pet = ref.watch(currentPetProvider) ?? pets.first;
    final records = ref.watch(currentPetRecordsProvider);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final sorted = [...records]..sort((a, b) => b.date.compareTo(a.date));

    final weights = records
        .where((r) => r.type == HealthRecordType.weight && r.value != null)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    // 折线图窗口可切（3 月/半年/1 年/全部）；窗口内不足 2 点时回退全部。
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

    // 体型趋势：最近两次评估对比（变胖/变瘦/维持）。
    (String, Color?)? bcsTrend;
    if (bcsRecords.length >= 2 &&
        bcsRecords.last.value != null &&
        bcsRecords[bcsRecords.length - 2].value != null) {
      final d = bcsRecords.last.value!.toInt() -
          bcsRecords[bcsRecords.length - 2].value!.toInt();
      bcsTrend = d > 0
          ? ('变胖', AppTheme.warnRed)
          : d < 0
              ? ('变瘦', AppTheme.okGreen)
              : ('维持', null);
    }

    // 体重/体型每条记录的「上一次」，用于行内较上次对比。
    final prevById = <String, HealthRecord>{};
    for (final t in [HealthRecordType.weight, HealthRecordType.bcs]) {
      final asc = records.where((r) => r.type == t).toList()
        ..sort((a, b) => a.date.compareTo(b.date));
      for (var i = 1; i < asc.length; i++) {
        prevById[asc[i].id] = asc[i - 1];
      }
    }

    // 类型筛选：全部 + 出现过的类型（带计数）。
    final typeCounts = <HealthRecordType, int>{};
    for (final r in records) {
      typeCounts[r.type] = (typeCounts[r.type] ?? 0) + 1;
    }
    final presentTypes = HealthRecordType.values
        .where((t) => typeCounts.containsKey(t))
        .toList();
    final filtered = _filter == null
        ? sorted
        : sorted.where((r) => r.type == _filter).toList();
    final hasCycleRecords =
        records.any((r) => r.type == HealthRecordType.vaccine) ||
            records.any((r) => r.type == HealthRecordType.dewormIn) ||
            records.any((r) => r.type == HealthRecordType.dewormOut);

    return PageScaffold(
      title: '${pet.name} · 健康',
      actions: [
        const SyncButton(),
        IconButton(
          icon: Icon(PhosphorIconsDuotone.fileText,
              color: AppTheme.goldText),
          tooltip: '就诊健康卡',
          onPressed: () => context.push('/health/vetcard', extra: pet),
        ),
        IconButton(
          icon: Icon(PhosphorIconsDuotone.cake,
              color: AppTheme.goldText),
          tooltip: '健康年报',
          onPressed: () => context.push('/health/yearbook', extra: pet),
        ),
        IconButton(
          icon: Icon(PhosphorIconsDuotone.calendarBlank,
              color: context.palette.textSecondary),
          tooltip: '日历',
          onPressed: () => context.push('/calendar'),
        ),
        IconButton(
          icon: Icon(PhosphorIconsDuotone.plus,
              color: context.palette.textSecondary),
          tooltip: '添加记录',
          onPressed: () => context.push('/health/record/new'),
        ),
      ],
      body: sorted.isEmpty
          ? EmptyView(
              icon: PhosphorIconsDuotone.heartbeat,
              title: '还没有健康记录',
              subtitle: '记录体重、疫苗、驱虫，到期自动提醒 ⏰',
              action: FilledButton(
                onPressed: () => context.push('/health/record/new'),
                child: const Text('记第一条'),
              ),
            )
          : RefreshIndicator.adaptive(
              onRefresh: () => manualSyncCurrentPet(ref, context),
              child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
              children: [
                // ---- 顶部数据区：大数字直接落在画布上 ----
                _DataHeader(
                  latestWeight: latestWeight?.value,
                  weightChange: weightChange?.$1,
                  bcs: latestBcs?.value?.toInt(),
                  bcsBandText:
                      latestBcs == null ? null : bcsBand(latestBcs.value!.toInt()),
                  bcsTrend: bcsTrend,
                  recordCount: sorted.length,
                  onBcsTap: () => context.push(
                      '/health/record/new',
                      extra: HealthRecordType.bcs.name),
                  onAddTap: () => context.push('/health/record/new'),
                ),

                // ---- 趋势图：窗口可切（3 月/半年/1 年/全部），融入页面 ----
                if (chartWeights.length >= 2) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Row(
                      children: [
                        const Spacer(),
                        for (final (days, label) in [
                          (90, '3月'),
                          (180, '半年'),
                          (365, '1年'),
                          (0, '全部'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(left: 14),
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _chartWindowDays = days),
                              borderRadius: BorderRadius.circular(8),
                              child: Text(
                                label,
                                style: AppTheme.footnote(
                                  _chartWindowDays == days
                                      ? context.palette.accentText
                                      : context.palette.textTertiary,
                                ).copyWith(
                                  fontWeight: _chartWindowDays == days
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  _TrendChart(
                    weights: chartWeights,
                    targetWeight: pet.targetWeight,
                  ),
                  if (pet.targetWeight == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8, right: 4),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: GestureDetector(
                          onTap: () => context.push('/pet/${pet.id}/edit'),
                          child: Text('设置目标体重，曲线显示参考线 →',
                              style: AppTheme.footnote(
                                      context.palette.textTertiary)
                                  .copyWith(decoration: TextDecoration.underline)),
                        ),
                      ),
                    ),
                ] else
                  _ChartTeaser(weightCount: weights.length),
                const SizedBox(height: 20),

                // ---- 疫苗与驱虫 ----
                if (hasCycleRecords) ...[
                  const _SectionLabel('疫苗与驱虫 💉'),
                  _DueGroup(records: records),
                  const SizedBox(height: 18),
                ],
                // ---- 用药计划 ----
                MedicationSection(pet: pet),
                const SizedBox(height: 18),

                // ---- 记录 ----
                const _SectionLabel('记录 📋'),
                if (presentTypes.length > 1) ...[
                  SizedBox(
                    height: 32,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _TypeChip(
                          '全部 ${sorted.length}',
                          selected: _filter == null,
                          onTap: () => setState(() => _filter = null),
                        ),
                        ...presentTypes.map((t) => _TypeChip(
                              '${t.label} ${typeCounts[t]}',
                              selected: _filter == t,
                              color: recordTypeColor(t),
                              onTap: () => setState(() => _filter = t),
                            )),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (filtered.isEmpty)
                  _QuietCard(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Center(
                        child: Text('该类型还没有记录',
                            style: AppTheme.subhead(
                                context.palette.textTertiary)),
                      ),
                    ),
                  )
                else
                  ..._groupedByMonth(filtered, prevById, dark),
              ],
            ),
            ),
    );
  }

  /// 按月分组（月标题 + 行）。[prevById] 提供体重/体型的上一次记录。
  List<Widget> _groupedByMonth(List<HealthRecord> records,
      Map<String, HealthRecord> prevById, bool dark) {
    final groups = <String, List<HealthRecord>>{};
    for (final r in records) {
      final key = '${r.date.year}年${r.date.month}月';
      groups.putIfAbsent(key, () => []).add(r);
    }
    final widgets = <Widget>[];
    for (final entry in groups.entries) {
      widgets.add(_SectionLabel(entry.key));
      widgets.add(_QuietCard(
        child: Column(
          children: [
            for (var i = 0; i < entry.value.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  indent: 58,
                  color: context.palette.divider,
                ),
              _RecordRow(record: entry.value[i], previous: prevById[entry.value[i].id]),
            ],
          ],
        ),
      ));
      widgets.add(const SizedBox(height: 14));
    }
    return widgets;
  }
}

// ============================================================
// 顶部数据区：大数字直接落在画布上（与首页照片场景卡形成差异）
// ============================================================

class _DataHeader extends StatelessWidget {
  const _DataHeader({
    required this.latestWeight,
    required this.weightChange,
    required this.bcs,
    required this.bcsBandText,
    required this.bcsTrend,
    required this.recordCount,
    this.onBcsTap,
    this.onAddTap,
  });

  final double? latestWeight;
  final double? weightChange;
  final int? bcs;
  final String? bcsBandText;
  final (String, Color?)? bcsTrend;
  final int recordCount;
  final VoidCallback? onBcsTap;
  final VoidCallback? onAddTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ink = p.textPrimary;
    final inkSec = p.textSecondary;
    final inkTer = p.textTertiary;
    final deltaColor = weightChange == null || weightChange == 0
        ? inkSec
        : weightChange! > 0
            ? AppTheme.warnRed
            : AppTheme.okGreen;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // 体重大数字 + 30 天变化。
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('当前体重',
                        style: TextStyle(
                            fontSize: 11, letterSpacing: 2, color: inkTer)),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          latestWeight == null
                              ? '—'
                              : latestWeight!.toStringAsFixed(1),
                          style: TextStyle(
                            fontFamily: 'Manrope',
                            fontSize: 42,
                            fontWeight: FontWeight.w300,
                            letterSpacing: -1.2,
                            height: 1.05,
                            color: ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text('kg',
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w300,
                                color: inkSec)),
                        if (weightChange != null && weightChange != 0) ...[
                          const SizedBox(width: 10),
                          Text(
                            '30天 ${weightChange! >= 0 ? "+" : ""}${weightChange!.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: deltaColor,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              // 记一笔。
              GestureDetector(
                onTap: onAddTap,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.green.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(PhosphorIconsDuotone.plus, size: 16, color: AppTheme.green),
                      const SizedBox(width: 3),
                      Text('记一笔',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.green)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 次级信息：体型（可点击记录） + 记录数。
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: onBcsTap,
                  behavior: HitTestBehavior.opaque,
                  child: Row(
                    children: [
                      Text('体型 BCS ', style: AppTheme.subhead(inkSec)),
                      Text(
                        bcs == null
                            ? '未评估 · 点击记录'
                            : '$bcs/9${bcsBandText == null ? '' : ' · $bcsBandText'}',
                        style: AppTheme.subhead(ink)
                            .copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (bcsTrend != null) ...[
                        const SizedBox(width: 6),
                        Text(
                          '较上次${bcsTrend!.$1}',
                          style: AppTheme.subhead(bcsTrend!.$2 ?? inkSec)
                              .copyWith(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Text('共 $recordCount 条',
                  style: AppTheme.captionSm(inkTer)),
            ],
          ),
          const SizedBox(height: 14),
          // BCS 九档刻度：当前档高亮，5 档（理想）稍深作参照；
          // 点按任意档位 = 快捷记录一次体型评估。
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => context.push('/health/record/new', extra: 'bcs'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Text('1', style: AppTheme.captionSm(inkTer)),
                  const SizedBox(width: 6),
                  for (var i = 1; i <= 9; i++) ...[
                    Container(
                      width: i == bcs ? 20 : 7,
                      height: 5,
                      decoration: BoxDecoration(
                        color: bcs == null
                            ? inkTer.withValues(alpha: 0.35)
                            : i == bcs
                                ? AppTheme.green
                                : i == 5
                                    ? inkSec.withValues(alpha: 0.45)
                                    : inkTer.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    if (i < 9) const SizedBox(width: 4),
                  ],
                  const SizedBox(width: 6),
                  Text('9', style: AppTheme.captionSm(inkTer)),
                  const Spacer(),
                  Icon(PhosphorIconsDuotone.pencilSimple,
                      size: 13, color: inkTer),
                  const SizedBox(width: 3),
                  Text('评估', style: AppTheme.captionSm(inkTer)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// 趋势图：仅体重，融入画布（无卡片盒、无网格，底部发丝基线）
// ============================================================

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.weights, this.targetWeight});

  final List<HealthRecord> weights;

  /// 目标体重参考虚线（null=未设置）。
  final double? targetWeight;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final p = context.palette;
    final inkSec = p.textSecondary;
    final surface = p.surface;
    final weightColor = AppTheme.green;

    final first = weights.first.date;
    final lastDate = weights.last.date;
    double xOf(DateTime d) => d.difference(first).inDays.toDouble();
    final maxX = xOf(lastDate).clamp(1.0, double.infinity);

    final wValues = weights.map((r) => r.value!).toList();
    final minW = wValues.reduce((a, b) => a < b ? a : b);
    final maxW = wValues.reduce((a, b) => a > b ? a : b);
    final pad = (maxW - minW).clamp(0.2, 10.0) * 0.25;
    final minY = minW - pad;
    final maxY = maxW + pad;
    final range = maxY - minY;

    // 轴刻度按"比例位置"判定（0 / 0.5 / 1 三档），不因浮点漂移重叠。
    bool atFraction(double v, double f) =>
        ((v - minY) / range - f).abs() < 0.03;

    final spots = [
      for (final r in weights) FlSpot(xOf(r.date), r.value!),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 14, 2, 0),
      child: SizedBox(
        height: 200,
        child: LineChart(
          LineChartData(
            minX: 0,
            maxX: maxX,
                minY: minY,
                maxY: maxY,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(
                  show: true,
                  border: Border(
                    bottom: BorderSide(
                      color:
                          dark ? AppTheme.darkDivider : AppTheme.lightDivider,
                      width: 1,
                    ),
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
                          child: Text('${d.month}/${d.day}',
                              style: AppTheme.captionSm(inkSec)),
                        );
                      },
                    ),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 36,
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
                              style: AppTheme.captionSm(inkSec),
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
                  // 触控指示：竖向发丝线 + 放大端点。
                  getTouchedSpotIndicator: (bar, spotIndexes) => [
                    for (final _ in spotIndexes)
                      TouchedSpotIndicatorData(
                        FlLine(
                          color: weightColor.withValues(alpha: 0.35),
                          strokeWidth: 1.2,
                        ),
                        FlDotData(
                          show: true,
                          getDotPainter: (spot, x, b, i) =>
                              FlDotCirclePainter(
                            radius: 4.5,
                            color: weightColor,
                            strokeWidth: 2.5,
                            strokeColor: surface,
                          ),
                        ),
                      ),
                  ],
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => surface,
                    tooltipRoundedRadius: 12,
                    tooltipPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    tooltipBorder: BorderSide(
                        color: context.palette.divider),
                    getTooltipItems: (spots) => [
                      for (final s in spots)
                        () {
                          final d = first.add(Duration(days: s.x.toInt()));
                          return LineTooltipItem(
                            '${d.month}/${d.day}  ${s.y.toStringAsFixed(1)} kg',
                            TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: context.palette.textPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          );
                        }(),
                    ],
                  ),
                ),
                extraLinesData: (targetWeight == null)
                    ? null
                    : ExtraLinesData(
                        horizontalLines: [
                          HorizontalLine(
                            y: targetWeight!,
                            color: AppTheme.gold.withValues(alpha: 0.8),
                            strokeWidth: 1.2,
                            dashArray: [5, 4],
                            label: HorizontalLineLabel(
                              show: true,
                              alignment: Alignment.topRight,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.goldText,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                              labelResolver: (line) =>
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
                    barWidth: 2.4,
                    dotData: FlDotData(
                      show: true,
                      // 中间点多于 12 个时隐藏（糊成一串）；最新值
                      // 永远单点强调（Apple Health 式大点+粗白描边）。
                      getDotPainter: (spot, percent, bar, index) {
                        if (index == spots.length - 1) {
                          return FlDotCirclePainter(
                            radius: 4.5,
                            color: weightColor,
                            strokeWidth: 3,
                            strokeColor: surface,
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
                          strokeColor: surface,
                        );
                      },
                    ),
                    belowBarData: BarAreaData(
                      show: true,
                      gradient: LinearGradient(
                        colors: [
                          weightColor.withValues(alpha: 0.14),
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

/// 趋势图引导：体重记录不足 2 条时的常驻入口（无卡片盒，融入画布）。
class _ChartTeaser extends StatelessWidget {
  const _ChartTeaser({required this.weightCount});

  final int weightCount;

  @override
  Widget build(BuildContext context) {
    final text = weightCount == 0
        ? '记录体重后，这里会出现体重趋势图 📈'
        : '已有 1 次体重，再记 1 次即可看到趋势对比 🐾';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
      child: Row(
        children: [
          Icon(PhosphorIconsDuotone.chartLineUp,
              size: 16,
              color: context.palette.textTertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: AppTheme.subhead(
                    context.palette.textSecondary)),
          ),
          InkWell(
            onTap: () => context.push('/health/record/new',
                extra: HealthRecordType.weight.name),
            borderRadius: BorderRadius.circular(AppTheme.cardRadius - 6),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
              decoration: BoxDecoration(
                color: context.palette.accentSoft,
                borderRadius: BorderRadius.circular(AppTheme.cardRadius - 6),
              ),
              child: Text('记体重',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: context.palette.accentText)),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// 疫苗与驱虫到期
// ============================================================

class _DueGroup extends StatelessWidget {
  const _DueGroup({required this.records});

  final List<HealthRecord> records;

  @override
  Widget build(BuildContext context) {
    final types = [
      HealthRecordType.vaccine,
      HealthRecordType.dewormIn,
      HealthRecordType.dewormOut,
    ];
    return _QuietCard(
      child: Column(
        children: [
          for (var i = 0; i < types.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 54,
                color: context.palette.divider,
              ),
            _DueRow(records: records, type: types[i]),
          ],
        ],
      ),
    );
  }
}

/// 疫苗/驱虫到期行。
class _DueRow extends StatelessWidget {
  const _DueRow({required this.records, required this.type});

  final List<HealthRecord> records;
  final HealthRecordType type;

  @override
  Widget build(BuildContext context) {
    final inkSec = context.palette.textSecondary;
    final due = HealthCalculator.nextDue(records, type);
    final latest = records
        .where((r) => r.type == type)
        .fold<HealthRecord?>(null, (last, r) =>
            last == null || r.date.isAfter(last.date) ? r : last);

    final today = DateTime.now();
    int? days;
    if (due != null) {
      days = due
          .difference(DateTime(today.year, today.month, today.day))
          .inDays;
    }
    final Color color = days == null
        ? inkSec
        : days < 0
            ? AppTheme.warnRed
            : days == 0
                ? AppTheme.warnRed
                : days <= 7
                    ? AppTheme.warnAmber
                    : AppTheme.okGreen;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(type.label,
                    style: AppTheme.cardTitle(
                        context.palette.textPrimary)),
                const SizedBox(height: 2),
                Text(
                  latest == null
                      ? '还没有记录，添加后自动推算下次时间'
                      : due != null
                          ? '${due.month}月${due.day}日到期'
                          : '上次 ${latest.date.year}/${latest.date.month}/${latest.date.day}'
                              '${latest.textValue == null ? "" : " · ${latest.textValue}"}',
                  style: TextStyle(
                    fontSize: 11,
                    color: days == null ? inkSec : color,
                    fontWeight: days == null ? FontWeight.w400 : FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: () => context.push('/health/record/new', extra: type.name),
            child: days == null
                ? Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppTheme.green.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppTheme.cardRadius - 6),
                    ),
                    child: Text('去记录',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: context.palette.accentText)),
                  )
                : DueBadge(daysLeft: days),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// 记录行 / 筛选 / 通用小组件
// ============================================================

/// 单条记录行（体重/体型带「较上次」彩色对比）。
class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record, this.previous});

  final HealthRecord record;

  /// 同类型的上一次记录（按日期）。
  final HealthRecord? previous;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : AppTheme.ink;
    final inkSec = context.palette.textSecondary;
    final color = recordTypeColor(record.type);
    Widget? subtitle;
    if (record.type == HealthRecordType.weight) {
      subtitle = _DeltaText(
        current: record.value,
        previous: previous?.value,
        unit: 'kg',
        upLabel: '涨',
        downLabel: '跌',
        fixed: 2,
      );
    } else if (record.type == HealthRecordType.bcs) {
      subtitle = _DeltaText(
        current: record.value,
        previous: previous?.value,
        unit: '分',
        upLabel: '变胖',
        downLabel: '变瘦',
        flatLabel: '维持',
        fixed: 0,
        prefix: bcsBand(record.value?.toInt() ?? 5),
      );
    } else {
      final text = [
        if (record.textValue != null && record.textValue!.isNotEmpty)
          record.textValue!,
        if (record.diagnosis != null && record.diagnosis!.isNotEmpty)
          record.diagnosis!,
        if (record.notes != null && record.notes!.isNotEmpty) record.notes!,
      ].join(' · ');
      subtitle = text.isEmpty ? null : Text(text, style: AppTheme.footnote(inkSec));
    }
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      onTap: () => context.push('/health/record/${record.id}/edit'),
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(recordTypeIcon(record.type), size: 16, color: color),
      ),
      // 日期与标题同行，副标题独占下方整行宽度。
      title: Row(
        children: [
          Expanded(
            child: Text(
              record.type == HealthRecordType.weight
                  ? '${record.value} kg'
                  : record.type.label,
              style: TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w600, color: ink),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${record.date.month}/${record.date.day}',
            style: TextStyle(
              fontSize: 10.5,
              color: inkSec,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      subtitle: subtitle == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 1.5),
              child: DefaultTextStyle(
                style: AppTheme.footnote(inkSec),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: subtitle,
              ),
            ),
    );
  }
}

/// 「较上次」变化文本：红涨绿跌，首次记录显示占位。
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
  });

  final double? current;
  final double? previous;
  final String unit;
  final String upLabel;
  final String downLabel;
  final String flatLabel;
  final int fixed;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final inkSec = context.palette.textSecondary;
    final cur = current;
    final prev = previous;
    if (cur == null) return const SizedBox.shrink();
    if (prev == null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (prefix.isNotEmpty)
            Flexible(
              child: Text(prefix, style: AppTheme.footnote(inkSec)),
            ),
          if (prefix.isNotEmpty) const SizedBox(width: 6),
          Text('首次记录', style: AppTheme.footnote(inkSec)),
        ],
      );
    }
    final d = cur - prev;
    final Color color;
    final String label;
    if (d > 0) {
      color = AppTheme.warnRed;
      label = '+${d.toStringAsFixed(fixed)}$unit $upLabel';
    } else if (d < 0) {
      color = AppTheme.okGreen;
      label = '${d.toStringAsFixed(fixed)}$unit $downLabel';
    } else {
      color = inkSec;
      label = flatLabel;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (prefix.isNotEmpty)
          Flexible(child: Text(prefix, style: AppTheme.footnote(inkSec))),
        if (prefix.isNotEmpty) const SizedBox(width: 6),
        Flexible(
          child: Text(
            '较上次 $label',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.footnote(color)
                .copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// 类型筛选 chip：未选中白瓷片，选中淡染（无描边）。
class _TypeChip extends StatelessWidget {
  const _TypeChip(
    this.label, {
    required this.selected,
    this.color,
    this.onTap,
  });

  final String label;
  final bool selected;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = color ?? (dark ? Colors.white : AppTheme.ink);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? base.withValues(alpha: 0.11)
                : context.palette.surfaceAlt,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius - 6),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected
                  ? base
                  : context.palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// 区块小标题：小字 + 字距。
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.2,
          color: context.palette.textTertiary),
      ),
    );
  }
}

/// 安静的卡：白瓷片（画布底色差分层，无描边无投影）；深色微亮底。
class _QuietCard extends StatelessWidget {
  const _QuietCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      ),
      child: child,
    );
  }
}
