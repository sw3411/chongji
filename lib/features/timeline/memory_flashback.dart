import '../../app/providers.dart';
import '../../core/notifications/notification_service.dart';
import '../../domain/models/moment.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 筛选「N 年前的今天」回忆时刻（纯函数，可用于页面横幅与通知，now 注入可测）。
/// 规则：至少 1 年前、同月同日、带至少一张照片；按照片数量降序、年份降序。
List<Moment> findMemoryFlashbacks(
  List<Moment> moments, {
  DateTime? now,
}) {
  final n = now ?? DateTime.now();
  final hits = <Moment>[
    for (final m in moments)
      if (!m.isDeleted &&
          m.imagePaths.isNotEmpty &&
          m.date.year < n.year &&
          m.date.month == n.month &&
          m.date.day == n.day)
        m,
  ];
  hits.sort((a, b) {
    final byPhotos = b.imagePaths.length.compareTo(a.imagePaths.length);
    return byPhotos != 0 ? byPhotos : b.date.compareTo(a.date);
  });
  return hits;
}

/// 「去年今天」回忆推送：启动时检查所有时刻记录，
/// 历史同月同日有照片的 → 当天 20:00 推本地通知。
Future<void> scheduleMemoryFlashback(ProviderContainer container) async {
  try {
    final now = DateTime.now();
    final moments = await container.read(momentRepoProvider).getAll();
    final hits = findMemoryFlashbacks(moments, now: now);
    if (hits.isEmpty) return;
    final best = hits.first;

    final pets = await container.read(petRepoProvider).getAll();
    final petName = pets
        .where((p) => p.id == best.petId)
        .map((p) => p.name)
        .firstOrNull;

    final yearsAgo = now.year - best.date.year;
    final when = DateTime(now.year, now.month, now.day, 20, 0);
    if (when.isBefore(DateTime.now())) return;

    await NotificationService.scheduleAt(
      90001,
      '还记得吗？$yearsAgo 年前的今天 📸',
      '「${best.title}」——${petName ?? "它"} 的这个瞬间已经过去 $yearsAgo 年了，点开看看',
      when,
      payload: '/timeline',
    );
  } catch (_) {
    // 回忆推送失败静默：不影响任何主流程。
  }
}
