import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/bcs.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/collar_widgets.dart';
import '../../shared/widgets/common.dart';
import '../health/weight_curve.dart';

/// 资料：这只宠物的基本情况，和与它有关的几页。
class PetDetailPage extends ConsumerWidget {
  const PetDetailPage(this.petId, {super.key});

  final String petId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    Pet? pet;
    for (final item in pets) {
      if (item.id == petId) pet = item;
    }
    if (pet == null) {
      return Scaffold(body: loadingView);
    }
    final p0 = pet;
    final records =
        ref.watch(healthRecordsProvider(p0.id)).valueOrNull ??
        const <HealthRecord>[];
    final weight = HealthCalculator.latestWeight(records);
    final bcs = HealthCalculator.latestBcs(records);
    final companionDays = HealthCalculator.companionDays(p0);
    String day(DateTime d) => '${d.year}年${d.month}月${d.day}日';
    void openHealth() {
      ref.read(currentPetIdProvider.notifier).select(petId);
      context.go('/health');
    }

    final facts = <(String, String)>[
      ('品种', '${p0.species.label}，${p0.breedLabel}'),
      ('性别', '${p0.gender.label}${p0.neutered ? '，已绝育' : ''}'),
      if (p0.birthday != null)
        ('生日', '${day(p0.birthday!)}，${HealthCalculator.ageText(p0.birthday)}'),
      if (p0.adoptionDate != null) ('到家', day(p0.adoptionDate!)),
      if (p0.targetWeight != null)
        ('目标体重', '${p0.targetWeight!.toStringAsFixed(1)} 公斤'),
      if (p0.notes?.trim().isNotEmpty ?? false) ('备注', p0.notes!.trim()),
    ];

    return PageScaffold(
      title: '资料',
      showBack: true,
      actions: [
        TextButton(
          onPressed: () => context.push('/pet/${p0.id}/edit'),
          child: const Text('修改'),
        ),
        PopupMenuButton<String>(
          tooltip: '更多',
          onSelected: (v) => _onMenu(context, ref, v, p0),
          itemBuilder: (context) => [
            const PopupMenuItem(value: 'switch', child: Text('设为当前宠物')),
            PopupMenuItem(
              value: 'delete',
              child: Text('删除宠物', style: TextStyle(color: p.danger)),
            ),
          ],
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Row(
            children: [
              PetTag(p0, size: 88),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p0.name,
                      style: AppTheme.largeTitle(p.textPrimary, size: 30),
                    ),
                    if (companionDays != null)
                      Text(
                        '在一起 $companionDays 天',
                        style: AppTheme.body(p.textSecondary),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SoftCard(
            children: [
              for (final (label, text) in facts)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 84),
                        child: Text(
                          label,
                          style: AppTheme.body(p.textSecondary),
                        ),
                      ),
                      Expanded(
                        child: Text(text, style: AppTheme.body(p.textPrimary)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          SoftCard(
            children: [
              LineRow(
                '体重',
                detail: weight == null
                    ? '还没称过'
                    : '${weightText(weight.value!)} 公斤，${weight.date.month}月${weight.date.day}日',
                onTap: openHealth,
              ),
              LineRow(
                '体型',
                detail: bcs == null
                    ? '还没评估过'
                    : '${bcs.value!.toInt()}/9，${bcsBand(bcs.value!.toInt())}',
                onTap: openHealth,
              ),
              LineRow(
                '饮食计划',
                onTap: () {
                  ref.read(currentPetIdProvider.notifier).select(petId);
                  context.push('/diet');
                },
              ),
              LineRow(
                '就诊卡',
                detail: '给医生看的一页',
                onTap: () {
                  ref.read(currentPetIdProvider.notifier).select(petId);
                  context.push('/health/vetcard', extra: p0);
                },
              ),
              LineRow(
                '年度回顾',
                onTap: () {
                  ref.read(currentPetIdProvider.notifier).select(petId);
                  context.push('/health/yearbook', extra: p0);
                },
              ),
              LineRow('账本', onTap: () => context.push('/expenses')),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _onMenu(
    BuildContext context,
    WidgetRef ref,
    String action,
    Pet pet,
  ) async {
    switch (action) {
      case 'switch':
        ref.read(currentPetIdProvider.notifier).select(pet.id);
        if (context.mounted) showAutoToast(context, '已切换到 ${pet.name}');
        break;
      case 'delete':
        final confirmed = await showConfirmDialog(
          context,
          title: '删除 ${pet.name}？',
          content: '将删除它的全部健康记录、时刻、喂食计划；消费记录会保留（标记为无归属）。此操作不可恢复。',
          confirmLabel: '删除',
          destructive: true,
        );
        if (confirmed == true) {
          HapticFeedback.heavyImpact();
          try {
            await NotificationService.cancelPet(pet.id);
          } catch (_) {}
          try {
            // 先解绑再删数据：否则后台同步可能把宠物又拉回来。
            final space = await ref
                .read(cloudSpaceRepoProvider)
                .getByPet(pet.id);
            if (space != null) {
              if (space.endpoint == 'cloudbase') {
                await ref.read(cbSpaceSyncProvider).leaveSpace(space);
              } else {
                await ref.read(spaceSyncProvider).leaveSpace(space);
              }
            }
          } catch (_) {}
          await ref.read(petRepoProvider).hardDelete(pet.id);
          try {
            await rescheduleMedicationReminders(ref.read);
            await rescheduleDailyDigest(ref.read);
          } catch (_) {}
          if (context.mounted) {
            showAutoToast(context, '已删除');
            context.go('/home');
          }
        }
        break;
    }
  }
}
