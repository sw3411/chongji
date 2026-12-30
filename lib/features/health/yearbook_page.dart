import 'dart:io' as io;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/money.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/moment.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/share_card.dart';
import 'weight_curve.dart';

/// 健康年报：它的一年——体重变化、大事记、花费、精选照片墙，
/// 项圈色开头；可导出长图分享。AI 已配置时附一段总结。
class YearbookPage extends ConsumerStatefulWidget {
  const YearbookPage({super.key, required this.pet, this.year});

  final Pet pet;
  final int? year;

  @override
  ConsumerState<YearbookPage> createState() => _YearbookPageState();
}

class _YearbookPageState extends ConsumerState<YearbookPage> {
  final _cardKey = GlobalKey();
  late int year = widget.year ?? DateTime.now().year;
  String? _aiText;
  bool _aiLoading = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pet = widget.pet;
    final records = ref
        .watch(currentPetRecordsProvider)
        .where((r) => r.date.year == year)
        .toList();
    final moments =
        (ref.watch(allMomentsProvider).valueOrNull ?? const <Moment>[])
            .where((m) => m.petId == pet.id && m.date.year == year)
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    final expenses = (ref.watch(expensesProvider).valueOrNull ?? const [])
        .where((e) => e.petId == pet.id && e.date.year == year && !e.isDeleted)
        .toList();

    final weights =
        records
            .where((r) => r.type == HealthRecordType.weight && r.value != null)
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));
    final spend = expenses.fold<int>(0, (s, e) => s + e.amount);
    final vaccines = records
        .where((r) => r.type == HealthRecordType.vaccine)
        .length;
    final photoPaths = [
      for (final m in moments)
        if (m.imagePaths.isNotEmpty) m.imagePaths.first,
    ].take(9).toList();

    final nowYear = DateTime.now().year;

    return PageScaffold(
      title: '回顾',
      showBack: true,
      actions: [
        IconButton(
          tooltip: '上一年',
          icon: const Icon(PhosphorIconsBold.caretLeft),
          onPressed: () => setState(() => year--),
        ),
        IconButton(
          tooltip: '下一年',
          icon: const Icon(PhosphorIconsBold.caretRight),
          onPressed: year >= nowYear ? null : () => setState(() => year++),
        ),
        IconButton(
          tooltip: '分享长图',
          icon: const Icon(PhosphorIconsDuotone.share),
          onPressed: () async {
            HapticFeedback.mediumImpact();
            await ShareCard.shareBoundary(
              _cardKey,
              fileName: 'yearbook_${pet.name}_$year.png',
            );
          },
        ),
      ],
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24),
        child: RepaintBoundary(
          key: _cardKey,
          child: Container(
            color: p.canvas,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 一整块色带，中间不能拼接，否则会露出细缝。
                PawBand(
                  curve: 18,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '$year',
                                      style: AppTheme.displayNumber(
                                        AppTheme.onFill,
                                        size: 72,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${pet.name}的一年',
                                    style: AppTheme.largeTitle(AppTheme.onFill),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            PetTag(
                              pet,
                              size: 92,
                              border: const BorderSide(
                                color: Colors.white,
                                width: 4,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (weights.length > 1)
                        Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  weightChangeText(weights.first, weights.last),
                                  style: AppTheme.body(AppTheme.onFill),
                                ),
                              ),
                            ),
                            WeightCurve(
                              weights: weights,
                              color: AppTheme.onFill,
                              height: 150,
                              interactive: false,
                            ),
                            const SizedBox(height: 32),
                          ],
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (label, value) in [
                        ('健康记录', '${records.length} 条'),
                        ('疫苗', '$vaccines 次'),
                        ('时刻', '${moments.length} 个'),
                        ('花销', Money.format(spend)),
                      ])
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  style: AppTheme.body(p.textSecondary),
                                ),
                              ),
                              Text(
                                value,
                                style: AppTheme.bigNumber(
                                  p.textPrimary,
                                  size: 22,
                                ),
                              ),
                            ],
                          ),
                        ),

                      // AI 总结（已配置时）
                      if (_aiLoading)
                        const Padding(
                          padding: EdgeInsets.only(top: 14),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else if (_aiText != null) ...[
                        const SizedBox(height: 14),
                        Text(_aiText!, style: AppTheme.body(p.textPrimary)),
                      ] else if (ref.watch(aiConfigProvider).isReady)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: TextButton.icon(
                            onPressed: _generateAi,
                            icon: const Icon(
                              PhosphorIconsDuotone.sparkle,
                              size: 16,
                            ),
                            label: const Text('让 AI 写一段年度总结'),
                          ),
                        ),

                      // 照片墙
                      if (photoPaths.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        Text('这一年的照片', style: AppTheme.title(p.textPrimary)),
                        const SizedBox(height: 8),
                        for (
                          var row = 0;
                          row < (photoPaths.length / 3).ceil();
                          row++
                        )
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                for (
                                  var i = row * 3;
                                  i < (row + 1) * 3 && i < photoPaths.length;
                                  i++
                                )
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 2,
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(16),
                                        child: AspectRatio(
                                          aspectRatio: 1,
                                          child: Image.file(
                                            io.File(photoPaths[i]),
                                            fit: BoxFit.cover,
                                            cacheWidth: 300,
                                            errorBuilder: (_, __, ___) =>
                                                const SizedBox.expand(),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],

                      const SizedBox(height: 18),
                      Text(
                        '宠迹，$year 年度回顾',
                        style: AppTheme.captionSm(p.textTertiary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _generateAi() async {
    setState(() => _aiLoading = true);
    try {
      final pet = widget.pet;
      final records = ref.read(currentPetRecordsProvider);
      final dues = buildDueItems(pet, records);
      final text = await ref
          .read(aiServiceProvider)
          .homeInsight(
            pet,
            records.where((r) => r.date.year == year).toList(),
            dues,
          );
      if (mounted) setState(() => _aiText = text);
    } catch (e) {
      if (mounted) {
        showAutoToast(context, '生成失败：$e');
      }
    } finally {
      if (mounted) setState(() => _aiLoading = false);
    }
  }
}
