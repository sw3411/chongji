import '../../app/providers.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/moment.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 「去年今天」回忆推送：启动时检查所有时刻记录，
/// 历史同月同日有照片的 → 当天 20:00 推本地通知。
///
/// 设计：
/// - 纯本地查询（moment 表），零云端成本；
/// - 只对「≥1 年前」的同月同日生效（去年的今天才有回忆感）；
/// - 当天有多个回忆取照片最多的一条，标题带宠物名；
/// - 每天启动时重排（幂等：固定 notifyId=90001 专属段，过期不推）。

Future<void> scheduleMemoryFlashback(ProviderContainer container) async {
  try {
    final now = DateTime.now();
    // 至少 1 年前才可能有回忆。
    final moments = await container.read(momentRepoProvider).getAll();
    final pets = await container.read(petRepoProvider).getAll();

    Moment? best;
    String? petName;
    for (final m in moments) {
      if (m.imagePaths.isEmpty) continue;
      if (m.date.year >= now.year) continue; // 今年的不算
      final isSameDay =
          m.date.month == now.month && m.date.day == now.day;
      if (!isSameDay) continue;
      if (best == null || m.imagePaths.length > best.imagePaths.length) {
        best = m;
        petName = pets
            .where((p) => p.id == m.petId)
            .map((p) => p.name)
            .firstOrNull;
      }
    }
    if (best == null) return;

    final yearsAgo = now.year - best.date.year;
    final when = DateTime(now.year, now.month, now.day, 20, 0);
    if (when.isBefore(DateTime.now())) return; // 已过 20 点今天不推

    await NotificationService.scheduleAt(
      90001,
      '还记得吗？$yearsAgo 年前的今天 📸',
      '「${best.title}」——$petName 的这个瞬间已经过去 $yearsAgo 年了，点开看看',
      when,
      payload: '/timeline',
    );
  } catch (_) {
    // 回忆推送失败静默：不影响任何主流程。
  }
}
