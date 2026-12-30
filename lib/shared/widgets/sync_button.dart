import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';

/// 页面右上角手动同步按钮：拉取 + 有修改才推送。
class SyncButton extends ConsumerWidget {
  const SyncButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(syncBusyProvider);
    final p = context.palette;
    return IconButton(
      tooltip: busy ? '同步中…' : '同步云空间',
      onPressed: busy ? null : () => manualSyncCurrentPet(ref, context),
      icon: busy
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: p.accentText,
              ),
            )
          : Icon(PhosphorIconsDuotone.arrowsClockwise, color: p.accentText),
    );
  }
}

/// 深色横幅上用的浅色版本（首页）。
class SyncButtonLight extends ConsumerWidget {
  const SyncButtonLight({
    super.key,
    this.shadows = true,
    this.color = Colors.white,
  });

  final bool shadows;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(syncBusyProvider);
    final status =
        ref.watch(familySyncStatusProvider).value ?? FamilySyncStatus.none;
    final p = context.palette;
    final dotColor = switch (status) {
      FamilySyncStatus.dirty => p.warning,
      FamilySyncStatus.synced => p.success,
      _ => null,
    };
    return IconButton(
      tooltip: busy
          ? '同步中…'
          : switch (status) {
              FamilySyncStatus.dirty => '有修改待同步，点按推送',
              FamilySyncStatus.synced => '家庭数据已同步',
              _ => '同步云空间',
            },
      onPressed: busy ? null : () => manualSyncCurrentPet(ref, context),
      icon: busy
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: color,
              ),
            )
          : Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  PhosphorIconsDuotone.arrowsClockwise,
                  color: color,
                  shadows: shadows ? AppTheme.bannerShadow : null,
                ),
                if (dotColor != null)
                  Positioned(
                    right: -1,
                    top: -1,
                    child: Container(
                      width: 7.5,
                      height: 7.5,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black45, width: 1),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
