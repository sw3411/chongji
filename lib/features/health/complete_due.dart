import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../domain/models/pet.dart';
import '../../domain/services/health_calculator.dart';
import '../../shared/widgets/common.dart';

/// 可以直接「记为今天已完成」的到期项（疫苗、驱虫）。
const completableDueKinds = {'vaccine', 'dewormIn', 'dewormOut'};

/// 确认后记一条今天的记录，沿用上次周期并重排提醒。
Future<void> confirmDueComplete(
  BuildContext context,
  WidgetRef ref, {
  required Pet pet,
  required List<HealthRecord> records,
  required DueItem due,
}) async {
  final type = HealthRecordType.fromName(due.kind);
  final lastSame = [...records]..sort((a, b) => b.date.compareTo(a.date));
  final last = lastSame.where((r) => r.type == type).firstOrNull;
  final cycle = last?.cycleDays;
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
                '今天完成「${due.title}」？',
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
  final createdId = const Uuid().v4();
  await ref.read(healthRepoProvider).upsert(
        HealthRecord(
          id: createdId,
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
      cycle == null ? '已记录' : '已记录，下次 ${next.month}月${next.day}日',
      actionLabel: '撤销',
      onAction: () async {
        await ref.read(healthRepoProvider).delete(createdId);
        autoPushIfNeeded(ref, pet.id);
      },
    );
  }
}
