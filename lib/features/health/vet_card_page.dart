import 'dart:io' as io;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/share_card.dart';

/// 就诊健康卡：给医生看的一页纸——基本情况（品种/年龄/性别/体重/BCS）、
/// 近 6 次体重、疫苗驱虫史、当前用药、近期就诊/用药记录。可导出长图分享。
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

    return PageScaffold(
      title: '就诊健康卡',
      actions: [
        IconButton(
          tooltip: '分享长图',
          icon: const Icon(PhosphorIconsDuotone.share),
          onPressed: () async {
            HapticFeedback.mediumImpact();
            await ShareCard.shareBoundary(_cardKey,
                fileName: 'vet_card_${pet.name}.png');
          },
        ),
      ],
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        child: RepaintBoundary(
          key: _cardKey,
          child: Container(
            color: p.canvas,
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _header(p, pet, now),
                const SizedBox(height: 18),
                _section(p, '基本情况', [
                  _kv(p, '品种', pet.breedLabel),
                  _kv(p, '年龄', HealthCalculator.ageText(pet.birthday)),
                  _kv(p, '性别',
                      pet.gender.label + (pet.neutered ? ' · 已绝育' : '')),
                  if (weight != null)
                    _kv(p, '当前体重',
                        '${weight.value!.toStringAsFixed(1)} kg'),
                  if (pet.targetWeight != null)
                    _kv(p, '目标体重', '${pet.targetWeight!.toStringAsFixed(1)} kg'),
                  if (bcs?.value != null)
                    _kv(p, '体型 BCS', '${bcs!.value!.toInt()}/9'),
                ]),
                if (weights.isNotEmpty)
                  _section(p, '近 6 次体重', [
                    for (final w in weights.take(6))
                      _kv(p, '${w.date.month}/${w.date.day}', '${w.value!.toStringAsFixed(1)} kg'),
                  ]),
                _section(p, '疫苗 / 驱虫', [
                  for (final t in [
                    HealthRecordType.vaccine,
                    HealthRecordType.dewormIn,
                    HealthRecordType.dewormOut,
                  ])
                    () {
                      final mine = records
                          .where((r) => r.type == t)
                          .toList()
                        ..sort((a, b) => b.date.compareTo(a.date));
                      final last = mine.isEmpty ? null : mine.first;
                      final next = HealthCalculator.nextDue(records, t);
                      return _kv(
                        p,
                        t.label,
                        last == null
                            ? '无记录'
                            : '上次 ${last.date.month}/${last.date.year % 100}'
                                '${next == null ? '' : ' · 下次 ${next.month}/${next.year % 100}'}',
                      );
                    }(),
                ]),
                if (activePlans.isNotEmpty)
                  _section(p, '当前用药', [
                    for (final plan in activePlans)
                      _kv(p, plan.name,
                          '${plan.dose.isEmpty ? '' : '${plan.dose} · '}每日 ${plan.timesPerDay} 次'
                          '（至 ${plan.endAt.month}/${plan.endAt.day}）'),
                  ]),
                _visits(p, records),
                const SizedBox(height: 18),
                Row(
                  children: [
                    const Icon(PhosphorIconsDuotone.pawPrint,
                        size: 16, color: AppTheme.gold),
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

  Widget _header(p, Pet pet, DateTime now) {
    final avatar = pet.avatarPath;
    return Row(
      children: [
        if (avatar != null && io.File(avatar).existsSync())
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.file(io.File(avatar),
                width: 52, height: 52, fit: BoxFit.cover, cacheWidth: 120),
          )
        else
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: p.accentSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(PhosphorIconsDuotone.pawPrint,
                size: 24, color: p.accentText),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(pet.name,
                  style: AppTheme.largeTitle(p.textPrimary, size: 20)),
              Text('${pet.species.label} · 就诊健康卡',
                  style: AppTheme.subhead(p.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _section(p, String title, List<Widget> rows) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AppTheme.label(p.textTertiary)),
          const SizedBox(height: 6),
          ...rows,
        ],
      ),
    );
  }

  Widget _kv(p, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 84,
              child: Text(k, style: AppTheme.footnote(p.textSecondary)),
            ),
            Expanded(
              child: Text(v,
                  style: AppTheme.footnote(p.textPrimary)
                      .copyWith(fontFeatures: const [
                    FontFeature.tabularFigures()
                  ])),
            ),
          ],
        ),
      );

  Widget _visits(p, List<HealthRecord> records) {
    final visits = records
        .where((r) =>
            r.type == HealthRecordType.vetVisit ||
            r.type == HealthRecordType.medication ||
            r.type == HealthRecordType.surgery)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    if (visits.isEmpty) return const SizedBox.shrink();
    return _section(p, '近期就诊 / 用药记录', [
      for (final v in visits.take(5))
        _kv(
          p,
          '${v.date.year}/${v.date.month}/${v.date.day}',
          '${v.type.label}${v.diagnosis?.isNotEmpty == true ? ' · ${v.diagnosis}' : ''}',
        ),
    ]);
  }
}
