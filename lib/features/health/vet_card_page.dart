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
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/share_card.dart';
import 'weight_curve.dart';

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

    final weights =
        records
            .where((r) => r.type == HealthRecordType.weight && r.value != null)
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    final bcs = HealthCalculator.latestBcs(records);
    final now = DateTime.now();
    final weight = HealthCalculator.latestWeight(records);

    final recentSymptoms =
        records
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
      ['性别', pet.gender.label + (pet.neutered ? '，已绝育' : '')],
      if (weight != null) ['当前体重', '${weight.value!.toStringAsFixed(1)} 公斤'],
      if (pet.targetWeight != null)
        ['目标体重', '${pet.targetWeight!.toStringAsFixed(1)} 公斤'],
      if (bcs?.value != null) ['体型 BCS', '${bcs!.value!.toInt()}/9'],
      if (diet != null)
        [
          '日常主食',
          '${diet.foodType.label}${diet.brand?.isNotEmpty == true ? '，${diet.brand}' : ''}',
        ],
    ];

    final symptomRows = <List<String>>[
      for (final s in recentSymptoms.take(8))
        [
          '${s.date.month}.${s.date.day}',
          s.textValue?.isNotEmpty == true ? s.textValue! : '观察',
          [
                if (s.diagnosis?.isNotEmpty == true) s.diagnosis!,
                if (s.notes?.isNotEmpty == true) s.notes!,
              ].isEmpty
              ? '—'
              : [
                  if (s.diagnosis?.isNotEmpty == true) s.diagnosis!,
                  if (s.notes?.isNotEmpty == true) s.notes!,
                ].join('，'),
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
                : '${last.date.year}.${last.date.month}.${last.date.day}',
            next == null ? '—' : '${next.year}.${next.month}.${next.day}',
          ];
        }(),
    ];

    final medRows = <List<String>>[
      for (final plan in activePlans)
        [
          plan.name,
          plan.dose.isEmpty ? '—' : plan.dose,
          '每天 ${plan.timesPerDay} 次，到 ${plan.endAt.month}月${plan.endAt.day}日',
        ],
    ];

    final visits =
        records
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
          '${v.date.year}.${v.date.month}.${v.date.day}',
          v.type.label,
          v.diagnosis?.isNotEmpty == true ? v.diagnosis! : (v.notes ?? '—'),
        ],
    ];

    return PageScaffold(
      title: '就诊卡',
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
      ],
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Row(
            children: [
              OutlinedButton(
                onPressed: () => _copySummary(
                  pet: pet,
                  records: records,
                  activePlans: activePlans,
                  weight: weight,
                  bcs: bcs,
                  allergens: allergens,
                  recentSymptoms: recentSymptoms,
                ),
                child: const Text('复制文字'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () async {
                    HapticFeedback.mediumImpact();
                    await ShareCard.shareBoundary(
                      _cardKey,
                      fileName: 'vet_card_${pet.name}.png',
                    );
                  },
                  child: const Text('发给医生'),
                ),
              ),
            ],
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
        child: Theme(
          data: useLightPaper ? AppTheme.light() : Theme.of(context),
          child: Builder(
            builder: (cardCtx) {
              final p = cardCtx.palette;
              final recentAscWeights = weights
                  .take(6)
                  .toList()
                  .reversed
                  .toList();
              return RepaintBoundary(
                key: _cardKey,
                child: Container(
                  color: p.canvas,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _header(p, pet),
                      if (allergens.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _AllergenWarningBanner(allergens: allergens),
                      ],
                      const SizedBox(height: 16),
                      _LineTable(
                        title: '基本情况',
                        flexes: const [2, 3],
                        alignments: const [TextAlign.start, TextAlign.end],
                        rows: basicRows,
                      ),
                      if (symptomRows.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        _LineTable(
                          title: '近 30 天不舒服 ${recentSymptoms.length} 次',
                          headers: const ['日期', '程度', '症状表现'],
                          flexes: const [2, 2, 5],
                          rows: symptomRows,
                        ),
                      ],
                      if (recentAscWeights.length >= 2) ...[
                        const SizedBox(height: 20),
                        _BlockTitle(
                          '最近 ${recentAscWeights.length} 次体重',
                          detail: weightChangeText(
                            recentAscWeights.first,
                            recentAscWeights.last,
                          ),
                        ),
                        WeightCurve(
                          weights: recentAscWeights,
                          color: p.textPrimary,
                          targetWeight: pet.targetWeight,
                          height: 150,
                          sidePadding: 18,
                          interactive: false,
                        ),
                      ],
                      const SizedBox(height: 20),
                      _LineTable(
                        title: '疫苗和驱虫',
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
                        const SizedBox(height: 20),
                        _LineTable(
                          title: '正在吃的药',
                          headers: const ['药品', '剂量', '疗程'],
                          flexes: const [3, 2, 5],
                          alignments: const [
                            TextAlign.start,
                            TextAlign.start,
                            TextAlign.end,
                          ],
                          rows: medRows,
                        ),
                      ],
                      if (visitRows.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        _LineTable(
                          title: '最近就诊和用药',
                          headers: const ['日期', '类型', '诊断或备注'],
                          flexes: const [3, 2, 4],
                          rows: visitRows,
                        ),
                      ],
                      const SizedBox(height: 16),
                      Text(
                        '宠迹，${now.year}年${now.month}月${now.day}日 ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')} 生成',
                        style: AppTheme.captionSm(p.textTertiary),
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
      buf.writeln('当前体重：${weight!.value!.toStringAsFixed(1)} 公斤');
    }
    if (bcs?.value != null) {
      buf.writeln('体型 BCS：${bcs!.value!.toInt()}/9');
    }
    if (recentSymptoms.isNotEmpty) {
      buf.writeln('近 30 天异常症状：');
      for (final s in recentSymptoms.take(6)) {
        final sev = s.textValue?.isNotEmpty == true ? '【${s.textValue}】' : '';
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

  Widget _header(ChongjiPalette p, Pet pet) => Row(
    children: [
      PetTag(pet, size: 64),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(pet.name, style: AppTheme.largeTitle(p.textPrimary, size: 26)),
            Text(
              '${pet.species.label}，${pet.breedLabel}',
              style: AppTheme.body(p.textSecondary),
            ),
          ],
        ),
      ),
    ],
  );
}

/// 过敏是医生最先要看到的，用醒目的黄色整块写出来。
class _AllergenWarningBanner extends StatelessWidget {
  const _AllergenWarningBanner({required this.allergens});

  final List<String> allergens;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: p.due,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '过敏：${allergens.join('、')}',
        style: AppTheme.cardTitle(p.onDue).copyWith(fontSize: 17),
      ),
    );
  }
}

class _BlockTitle extends StatelessWidget {
  const _BlockTitle(this.title, {this.detail});

  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(title, style: AppTheme.cardTitle(p.textPrimary)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              detail ?? '',
              textAlign: TextAlign.end,
              style: AppTheme.footnote(p.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// 细线表：给医生扫读用，不加底色。
class _LineTable extends StatelessWidget {
  const _LineTable({
    required this.title,
    required this.rows,
    required this.flexes,
    this.headers = const [],
    this.alignments,
  });

  final String title;
  final List<String> headers;
  final List<List<String>> rows;
  final List<int> flexes;
  final List<TextAlign>? alignments;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget line(List<String> cells, TextStyle Function(int) style) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < flexes.length; i++)
          Expanded(
            flex: flexes[i],
            child: Padding(
              padding: EdgeInsets.only(right: i == flexes.length - 1 ? 0 : 8),
              child: Text(
                i < cells.length ? cells[i] : '',
                textAlign: alignments?[i] ?? TextAlign.start,
                style: style(i),
              ),
            ),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _BlockTitle(title),
        if (headers.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: line(headers, (_) => AppTheme.captionSm(p.textSecondary)),
          ),
        for (final r in rows)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: line(
              r,
              (i) => AppTheme.footnote(i == 0 ? p.textSecondary : p.textPrimary)
                  .copyWith(
                    fontSize: 14,
                    fontWeight: i == 0 ? FontWeight.w400 : FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ),
      ],
    );
  }
}
