import 'dart:io' as io;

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

/// 就诊健康卡：给医生看的一页纸——基本情况（品种/年龄/性别/体重/BCS）、
/// 近 6 次体重、疫苗驱虫史、当前用药、近期就诊/用药记录。支持一键复制摘要与长图分享。
class VetCardPage extends ConsumerStatefulWidget {
  const VetCardPage({super.key, required this.pet});

  final Pet pet;

  @override
  ConsumerState<VetCardPage> createState() => _VetCardPageState();
}

class _VetCardPageState extends ConsumerState<VetCardPage> {
  final _cardKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pet = widget.pet;
    final records = ref.watch(currentPetRecordsProvider);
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

    final basicRows = <List<String>>[
      ['品种', pet.breedLabel],
      ['年龄', HealthCalculator.ageText(pet.birthday)],
      ['性别', pet.gender.label + (pet.neutered ? ' · 已绝育' : '')],
      if (weight != null) ['当前体重', '${weight.value!.toStringAsFixed(1)} kg'],
      if (pet.targetWeight != null)
        ['目标体重', '${pet.targetWeight!.toStringAsFixed(1)} kg'],
      if (bcs?.value != null) ['体型 BCS', '${bcs!.value!.toInt()}/9'],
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
        IconButton(
          tooltip: '复制病历摘要',
          icon: const Icon(PhosphorIconsDuotone.copy),
          onPressed: () => _copySummary(
            pet: pet,
            records: records,
            activePlans: activePlans,
            weight: weight,
            bcs: bcs,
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
        child: RepaintBoundary(
          key: _cardKey,
          child: Container(
            color: p.canvas,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _header(p, pet),
                const SizedBox(height: 16),
                DataTableCard(
                  title: '基本情况',
                  headers: const ['项目', '档案信息'],
                  flexes: const [2, 3],
                  alignments: const [TextAlign.start, TextAlign.end],
                  rows: basicRows,
                ),
                if (weightRows.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DataTableCard(
                    title: '近 6 次体重',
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
                    Icon(PhosphorIconsDuotone.pawPrint, size: 16, color: p.gold),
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
  }) async {
    final buf = StringBuffer()
      ..writeln('【${pet.name} · 就诊健康摘要】')
      ..writeln(
        '物种品种：${pet.species.label} · ${pet.breedLabel} · '
        '${HealthCalculator.ageText(pet.birthday)} · '
        '${pet.gender.label}${pet.neutered ? '（已绝育）' : ''}',
      );
    if (weight?.value != null) {
      buf.writeln('当前体重：${weight!.value!.toStringAsFixed(1)} kg');
    }
    if (bcs?.value != null) {
      buf.writeln('体型 BCS：${bcs!.value!.toInt()}/9');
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
              Text(pet.name, style: AppTheme.largeTitle(p.textPrimary, size: 21)),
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
