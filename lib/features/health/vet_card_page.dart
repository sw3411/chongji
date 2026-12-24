import 'dart:io' as io;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/medication.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/share_card.dart';

/// 就诊健康卡：给医生看的一页纸——过敏源警示、基本情况、近 30 天异常症状、
/// 近 6 次体重迷你趋势、疫苗驱虫史、当前用药、近期就诊记录。
/// 支持深色模式下一键切换浅色打印白底并导出高清长图。
class VetCardPage extends ConsumerStatefulWidget {
  const VetCardPage({super.key, required this.pet});

  final Pet pet;

  @override
  ConsumerState<VetCardPage> createState() => _VetCardPageState();
}

class _VetCardPageState extends ConsumerState<VetCardPage> {
  final _cardKey = GlobalKey();
  bool _lightPrintMode = false;

  @override
  Widget build(BuildContext context) {
    final outerPalette = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final useLightPaper = isDark && _lightPrintMode;
    final pet = widget.pet;
    final records = ref.watch(currentPetRecordsProvider);
    final diet = ref.watch(dietProfileProvider(pet.id)).valueOrNull;
    final allergens = diet?.allergens ?? const <String>[];
    final plans =
        ref.watch(medicationPlansProvider(pet.id)).valueOrNull ?? const [];
    final activePlans = plans.where((x) => x.isOngoing).toList();

    final weights = records
        .where((r) => r.type == HealthRecordType.weight && r.value != null)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final bcs = HealthCalculator.latestBcs(records);
    final now = DateTime.now();
    final weight = HealthCalculator.latestWeight(records);

    final recentSymptoms = records
        .where(
          (r) =>
              r.type == HealthRecordType.symptom &&
              now.difference(r.date).inDays <= 30,
        )
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    final basicRows = <List<String>>[
      ['品种', pet.breedLabel],
      ['年龄', HealthCalculator.ageText(pet.birthday)],
      ['性别', pet.gender.label + (pet.neutered ? ' · 已绝育' : '')],
      if (weight != null) ['当前体重', '${weight.value!.toStringAsFixed(1)} kg'],
      if (pet.targetWeight != null)
        ['目标体重', '${pet.targetWeight!.toStringAsFixed(1)} kg'],
      if (bcs?.value != null) ['体型 BCS', '${bcs!.value!.toInt()}/9'],
      if (diet != null)
        [
          '日常主食',
          '${diet.foodType.label}${diet.brand?.isNotEmpty == true ? ' · ${diet.brand}' : ''}',
        ],
    ];

    final symptomRows = <List<String>>[
      for (final s in recentSymptoms.take(8))
        [
          '${s.date.month}/${s.date.day}',
          s.textValue?.isNotEmpty == true ? s.textValue! : '观察',
          [
            if (s.diagnosis?.isNotEmpty == true) s.diagnosis!,
            if (s.notes?.isNotEmpty == true) s.notes!,
          ].isEmpty
              ? '—'
              : [
                  if (s.diagnosis?.isNotEmpty == true) s.diagnosis!,
                  if (s.notes?.isNotEmpty == true) s.notes!,
                ].join(' · '),
        ],
    ];

    final weightRows = <List<String>>[
      for (final w in weights.take(6))
        [
          '${w.date.year}/${w.date.month}/${w.date.day}',
          '${w.value!.toStringAsFixed(1)} kg',
        ],
    ];

    final preventionRows = <List<String>>[
      for (final t in const [
        HealthRecordType.vaccine,
        HealthRecordType.dewormIn,
        HealthRecordType.dewormOut,
      ])
        () {
          final mine = records.where((r) => r.type == t).toList()
            ..sort((a, b) => b.date.compareTo(a.date));
          final last = mine.isEmpty ? null : mine.first;
          final next = HealthCalculator.nextDue(records, t);
          return [
            t.label,
            last == null
                ? '无记录'
                : '${last.date.month}/${last.date.year % 100}',
            next == null ? '—' : '${next.month}/${next.year % 100}',
          ];
        }(),
    ];

    final medRows = <List<String>>[
      for (final plan in activePlans)
        [
          plan.name,
          plan.dose.isEmpty ? '—' : plan.dose,
          '日${plan.timesPerDay}次 · 至${plan.endAt.month}/${plan.endAt.day}',
        ],
    ];

    final visits = records
        .where(
          (r) =>
              r.type == HealthRecordType.vetVisit ||
              r.type == HealthRecordType.medication ||
              r.type == HealthRecordType.surgery,
        )
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    final visitRows = <List<String>>[
      for (final v in visits.take(5))
        [
          '${v.date.year}/${v.date.month}/${v.date.day}',
          v.type.label,
          v.diagnosis?.isNotEmpty == true ? v.diagnosis! : (v.notes ?? '—'),
        ],
    ];

    return PageScaffold(
      title: '就诊健康卡',
      showBack: true,
      actions: [
        if (isDark)
          IconButton(
            tooltip: _lightPrintMode ? '切回深色视图' : '切换浅色打印白底',
            icon: Icon(
              _lightPrintMode
                  ? PhosphorIconsFill.sun
                  : PhosphorIconsDuotone.sun,
              color: _lightPrintMode
                  ? outerPalette.gold
                  : outerPalette.textSecondary,
            ),
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _lightPrintMode = !_lightPrintMode);
              showAutoToast(
                context,
                _lightPrintMode ? '已切换浅色白底，适合打印或发给医生' : '已恢复深色视图',
              );
            },
          ),
        IconButton(
          tooltip: '复制病历摘要',
          icon: const Icon(PhosphorIconsDuotone.copy),
          onPressed: () => _copySummary(
            pet: pet,
            records: records,
            activePlans: activePlans,
            weight: weight,
            bcs: bcs,
            allergens: allergens,
            recentSymptoms: recentSymptoms,
          ),
        ),
        IconButton(
          tooltip: '分享长图',
          icon: const Icon(PhosphorIconsDuotone.share),
          onPressed: () async {
            HapticFeedback.mediumImpact();
            await ShareCard.shareBoundary(
              _cardKey,
              fileName: 'vet_card_${pet.name}.png',
            );
          },
        ),
      ],
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        child: Theme(
          data: useLightPaper ? AppTheme.light() : Theme.of(context),
          child: Builder(
            builder: (cardCtx) {
              final p = cardCtx.palette;
              final recentAscWeights =
                  weights.take(6).toList().reversed.toList();
              return RepaintBoundary(
                key: _cardKey,
                child: Container(
                  decoration: BoxDecoration(
                    color: p.canvas,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _header(p, pet),
                      if (allergens.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _AllergenWarningBanner(allergens: allergens),
                      ],
                      const SizedBox(height: 14),
                      DataTableCard(
                        title: '基本情况',
                        headers: const ['项目', '档案信息'],
                        flexes: const [2, 3],
                        alignments: const [TextAlign.start, TextAlign.end],
                        rows: basicRows,
                      ),
                      if (symptomRows.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        DataTableCard(
                          title: '近 30 天异常症状（${recentSymptoms.length} 次）',
                          headers: const ['日期', '程度', '症状表现'],
                          flexes: const [2, 2, 5],
                          rows: symptomRows,
                        ),
                      ],
                      if (weightRows.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        DataTableCard(
                          title: '近 6 次体重',
                          trailing: recentAscWeights.length >= 2
                              ? _MiniWeightSparkline(
                                  records: recentAscWeights,
                                  allRecords: records,
                                  pet: pet,
                                )
                              : null,
                          headers: const ['日期', '体重'],
                          flexes: const [3, 2],
                          alignments: const [TextAlign.start, TextAlign.end],
                          rows: weightRows,
                        ),
                      ],
                      const SizedBox(height: 12),
                      DataTableCard(
                        title: '疫苗 / 驱虫',
                        headers: const ['项目', '上次', '下次到期'],
                        flexes: const [3, 2, 2],
                        alignments: const [
                          TextAlign.start,
                          TextAlign.end,
                          TextAlign.end,
                        ],
                        rows: preventionRows,
                      ),
                      if (medRows.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        DataTableCard(
                          title: '当前用药',
                          headers: const ['药品', '剂量', '疗程'],
                          flexes: const [3, 2, 3],
                          alignments: const [
                            TextAlign.start,
                            TextAlign.start,
                            TextAlign.end,
                          ],
                          rows: medRows,
                        ),
                      ],
                      if (visitRows.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        DataTableCard(
                          title: '近期就诊 / 用药记录',
                          headers: const ['日期', '类型', '诊断 / 备注'],
                          flexes: const [3, 2, 4],
                          rows: visitRows,
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Icon(
                            PhosphorIconsDuotone.pawPrint,
                            size: 16,
                            color: p.gold,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '宠迹 · 生成于 ${now.year}/${now.month}/${now.day} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
                            style: AppTheme.captionSm(p.textTertiary),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _copySummary({
    required Pet pet,
    required List<HealthRecord> records,
    required List<MedicationPlan> activePlans,
    required HealthRecord? weight,
    required HealthRecord? bcs,
    required List<String> allergens,
    required List<HealthRecord> recentSymptoms,
  }) async {
    final buf = StringBuffer()
      ..writeln('【${pet.name} · 就诊健康摘要】')
      ..writeln(
        '物种品种：${pet.species.label} · ${pet.breedLabel} · '
        '${HealthCalculator.ageText(pet.birthday)} · '
        '${pet.gender.label}${pet.neutered ? '（已绝育）' : ''}',
      );
    if (allergens.isNotEmpty) {
      buf.writeln('已知过敏源：${allergens.join('、')}');
    }
    if (weight?.value != null) {
      buf.writeln('当前体重：${weight!.value!.toStringAsFixed(1)} kg');
    }
    if (bcs?.value != null) {
      buf.writeln('体型 BCS：${bcs!.value!.toInt()}/9');
    }
    if (recentSymptoms.isNotEmpty) {
      buf.writeln('近 30 天异常症状：');
      for (final s in recentSymptoms.take(6)) {
        final sev =
            s.textValue?.isNotEmpty == true ? '【${s.textValue}】' : '';
        final detail = [
          if (s.diagnosis?.isNotEmpty == true) s.diagnosis!,
          if (s.notes?.isNotEmpty == true) s.notes!,
        ].join(' · ');
        buf.writeln(
          '- ${s.date.month}/${s.date.day} $sev${detail.isEmpty ? '异常症状记录' : detail}',
        );
      }
    }
    for (final t in const [
      HealthRecordType.vaccine,
      HealthRecordType.dewormIn,
      HealthRecordType.dewormOut,
    ]) {
      final mine = records.where((r) => r.type == t).toList()
        ..sort((a, b) => b.date.compareTo(a.date));
      final next = HealthCalculator.nextDue(records, t);
      if (mine.isNotEmpty || next != null) {
        buf.writeln(
          '${t.label}：'
          '${mine.isEmpty ? '无记录' : '上次 ${mine.first.date.year}/${mine.first.date.month}/${mine.first.date.day}'}'
          '${next == null ? '' : '（下次 ${next.year}/${next.month}/${next.day}）'}',
        );
      }
    }
    if (activePlans.isNotEmpty) {
      buf.writeln('当前用药：');
      for (final plan in activePlans) {
        buf.writeln(
          '- ${plan.name}${plan.dose.isEmpty ? '' : '（${plan.dose}）'} · '
          '每日 ${plan.timesPerDay} 次，至 ${plan.endAt.month}/${plan.endAt.day}',
        );
      }
    }
    await Clipboard.setData(ClipboardData(text: buf.toString().trim()));
    HapticFeedback.lightImpact();
    if (mounted) showAutoToast(context, '已复制病历摘要');
  }

  Widget _header(ChongjiPalette p, Pet pet) {
    final avatar = pet.avatarPath;
    return Row(
      children: [
        if (avatar != null && io.File(avatar).existsSync())
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.file(
              io.File(avatar),
              width: 54,
              height: 54,
              fit: BoxFit.cover,
              cacheWidth: 140,
            ),
          )
        else
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: p.accentSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              PhosphorIconsDuotone.pawPrint,
              size: 24,
              color: p.accentText,
            ),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pet.name,
                style: AppTheme.largeTitle(p.textPrimary, size: 21),
              ),
              Text(
                '${pet.species.label} · 就诊健康卡',
                style: AppTheme.subhead(p.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AllergenWarningBanner extends StatelessWidget {
  const _AllergenWarningBanner({required this.allergens});

  final List<String> allergens;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: p.dangerSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: p.danger.withValues(alpha: 0.32),
          width: 0.9,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              PhosphorIconsDuotone.warningOctagon,
              size: 18,
              color: p.danger,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: AppTheme.footnote(p.textPrimary),
                children: [
                  TextSpan(
                    text: '已知过敏源 / 禁忌：',
                    style: TextStyle(
                      color: p.danger,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  TextSpan(
                    text: allergens.join('、'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniWeightSparkline extends StatelessWidget {
  const _MiniWeightSparkline({
    required this.records,
    required this.allRecords,
    required this.pet,
  });

  final List<HealthRecord> records;
  final List<HealthRecord> allRecords;
  final Pet pet;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final first = records.first.value!;
    final last = records.last.value!;
    final delta = last - first;
    final tone = HealthCalculator.weightDeltaTone(
      pet,
      allRecords,
      delta,
    );
    final lineColor = switch (tone) {
      DeltaSemanticTone.positive => p.success,
      DeltaSemanticTone.neutral => p.accent,
      DeltaSemanticTone.caution => p.warning,
      DeltaSemanticTone.alert => p.danger,
    };

    final spots = [
      for (var i = 0; i < records.length; i++)
        FlSpot(i.toDouble(), records[i].value!),
    ];
    final minY = spots.map((s) => s.y).reduce((a, b) => a < b ? a : b);
    final maxY = spots.map((s) => s.y).reduce((a, b) => a > b ? a : b);
    final pad = ((maxY - minY) * 0.35).clamp(0.12, 5.0);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 68,
          height: 24,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: (spots.length - 1).toDouble(),
              minY: minY - pad,
              maxY: maxY + pad,
              gridData: const FlGridData(show: false),
              titlesData: const FlTitlesData(
                topTitles: AxisTitles(),
                rightTitles: AxisTitles(),
                bottomTitles: AxisTitles(),
                leftTitles: AxisTitles(),
              ),
              borderData: FlBorderData(show: false),
              lineTouchData: const LineTouchData(enabled: false),
              lineBarsData: [
                LineChartBarData(
                  spots: spots,
                  isCurved: true,
                  preventCurveOverShooting: true,
                  color: lineColor,
                  barWidth: 2,
                  dotData: FlDotData(
                    show: true,
                    checkToShowDot: (spot, _) => spot.x == spots.last.x,
                    getDotPainter: (_, __, ___, ____) => FlDotCirclePainter(
                      radius: 2.6,
                      color: lineColor,
                      strokeWidth: 0,
                    ),
                  ),
                  belowBarData: BarAreaData(
                    show: true,
                    color: lineColor.withValues(alpha: 0.12),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(
            color: lineColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(1)}kg',
            style: AppTheme.captionSm(lineColor).copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
