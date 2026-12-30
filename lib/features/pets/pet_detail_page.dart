import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';

/// 宠物详情：档案总览 + 相伴天数 + 体重状态 + 各模块与报告工具入口。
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
    final records = ref.watch(healthRecordsProvider(p0.id)).valueOrNull ??
        const <HealthRecord>[];
    final weight = HealthCalculator.latestWeight(records);
    final bcs = HealthCalculator.latestBcs(records);
    final companionDays = HealthCalculator.companionDays(p0);
    final weightStatus = HealthCalculator.weightStatus(p0, records);

    return PageScaffold(
      title: p0.name,
      showBack: true,
      actions: [
        IconButton(
          icon: const Icon(PhosphorIconsDuotone.pencilSimple),
          tooltip: '编辑档案',
          onPressed: () => context.push('/pet/${p0.id}/edit'),
        ),
        PopupMenuButton<String>(
          onSelected: (v) => _onMenu(context, ref, v, p0),
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'switch', child: Text('设为当前宠物')),
            PopupMenuItem(value: 'delete', child: Text('删除宠物')),
          ],
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PetAvatar(path: p0.avatarPath, size: 76),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    p0.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.title(p.textPrimary),
                                  ),
                                ),
                                if (companionDays != null) ...[
                                  const SizedBox(width: 8),
                                  TypeChip(
                                    '相伴 $companionDays 天',
                                    color: p.goldText,
                                    compact: true,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '${p0.species.label} · ${p0.breedLabel} · ${HealthCalculator.ageText(p0.birthday)}',
                              style: AppTheme.subhead(p.textSecondary),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${p0.gender.label}${p0.neutered ? " · 已绝育" : ""}',
                              style: AppTheme.caption(p.textTertiary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (weightStatus != null) ...[
                    const SizedBox(height: 12),
                    StatusBanner(
                      message: weightStatus.label,
                      tone: switch (weightStatus.tone) {
                        WeightStatusTone.ok => StatusBannerTone.success,
                        WeightStatusTone.warn => StatusBannerTone.warning,
                        WeightStatusTone.info => StatusBannerTone.info,
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: MetricTile(
                  label: '当前体重',
                  value: weight == null ? '—' : '${weight.value}',
                  subValue: weight == null
                      ? '去健康页记录'
                      : 'kg · ${weight.date.month}/${weight.date.day}',
                  accent: true,
                  onTap: () {
                    ref.read(currentPetIdProvider.notifier).select(petId);
                    context.go('/health');
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: MetricTile(
                  label: '体型评分',
                  value: bcs == null ? '—' : '${bcs.value!.toInt()}/9',
                  subValue: bcs == null ? '未评估' : 'BCS',
                  onTap: () {
                    ref.read(currentPetIdProvider.notifier).select(petId);
                    context.go('/health');
                  },
                ),
              ),
            ],
          ),
          if (p0.birthday != null ||
              p0.adoptionDate != null ||
              p0.targetWeight != null ||
              (p0.notes?.isNotEmpty ?? false)) ...[
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    InfoRow(
                      '生日',
                      p0.birthday == null
                          ? null
                          : '${p0.birthday!.year}年${p0.birthday!.month}月${p0.birthday!.day}日',
                      icon: PhosphorIconsDuotone.cake,
                    ),
                    InfoRow(
                      '到家日期',
                      p0.adoptionDate == null
                          ? null
                          : '${p0.adoptionDate!.year}年${p0.adoptionDate!.month}月${p0.adoptionDate!.day}日',
                      icon: PhosphorIconsDuotone.house,
                    ),
                    InfoRow(
                      '目标体重',
                      p0.targetWeight == null
                          ? null
                          : '${p0.targetWeight!.toStringAsFixed(1)} kg',
                      icon: PhosphorIconsDuotone.target,
                    ),
                    InfoRow(
                      '备注',
                      p0.notes,
                      icon: PhosphorIconsDuotone.notePencil,
                    ),
                  ],
                ),
              ),
            ),
          ],
          AppSectionHeader(
            title: '日常记录',
            icon: PhosphorIconsDuotone.pawPrint,
            iconColor: p.accentText,
          ),
          GroupedCard(
            dividerIndent: 56,
            children: [
              ListTile(
                leading: _leadingIcon(
                  PhosphorIconsDuotone.heartbeat,
                  p.accentText,
                  p.accentSoft,
                ),
                title: Text('健康记录', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  '体重 / 疫苗 / 驱虫 / 就诊',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsDuotone.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () {
                  ref.read(currentPetIdProvider.notifier).select(petId);
                  context.go('/health');
                },
              ),
              ListTile(
                leading: _leadingIcon(
                  PhosphorIconsDuotone.bowlFood,
                  p.success,
                  p.successSoft,
                ),
                title: Text(
                  '饮食与喂食计划',
                  style: AppTheme.cardTitle(p.textPrimary),
                ),
                subtitle: Text(
                  '偏好设置 + AI 计划',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsDuotone.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () {
                  ref.read(currentPetIdProvider.notifier).select(petId);
                  context.go('/diet');
                },
              ),
              ListTile(
                leading: _leadingIcon(
                  PhosphorIconsDuotone.camera,
                  p.goldText,
                  p.goldSoft,
                ),
                title: Text('时刻', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  '照片时间线',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsDuotone.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.go('/timeline'),
              ),
            ],
          ),
          AppSectionHeader(
            title: '健康报告与账单',
            icon: PhosphorIconsDuotone.fileText,
            iconColor: p.goldText,
          ),
          GroupedCard(
            dividerIndent: 56,
            children: [
              ListTile(
                leading: _leadingIcon(
                  PhosphorIconsDuotone.fileText,
                  p.goldText,
                  p.goldSoft,
                ),
                title: Text('就诊健康卡', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  '一页纸病历摘要，方便给医生查看',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsDuotone.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/health/vetcard', extra: p0),
              ),
              ListTile(
                leading: _leadingIcon(
                  PhosphorIconsDuotone.cake,
                  p.goldText,
                  p.goldSoft,
                ),
                title: Text('健康年报', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  '体重变化、高光照片墙与年度回顾',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsDuotone.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/health/yearbook', extra: p0),
              ),
              ListTile(
                leading: _leadingIcon(
                  PhosphorIconsDuotone.wallet,
                  p.info,
                  p.infoSoft,
                ),
                title: Text('消费账本', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  '查看各项花销与预算对比',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsDuotone.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/expenses'),
              ),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _leadingIcon(IconData icon, Color fg, Color bg) => Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 18, color: fg),
      );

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
            final space =
                await ref.read(cloudSpaceRepoProvider).getByPet(pet.id);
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
