import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../domain/models/pet.dart';
import '../features/health/quick_metric_sheet.dart';
import '../shared/widgets/common.dart';
import 'paw_sheet.dart';
import 'providers.dart';
import 'theme.dart';

/// 打开「记一笔」：选一项开始，或就地切到体重 / 体型刻度盘。
Future<void> showQuickAddSheet(BuildContext context) =>
    showPawSheet<void>(context, builder: (_) => const _QuickAddSheet());

enum _Pane { menu, weight, bcs }

class _QuickAddSheet extends ConsumerStatefulWidget {
  const _QuickAddSheet();

  @override
  ConsumerState<_QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends ConsumerState<_QuickAddSheet> {
  _Pane _pane = _Pane.menu;

  void _open(String location, {Object? extra}) {
    final router = GoRouter.of(context);
    Navigator.pop(context);
    router.push(location, extra: extra);
  }

  void _show(_Pane pane) {
    HapticFeedback.selectionClick();
    setState(() => _pane = pane);
  }

  @override
  Widget build(BuildContext context) {
    final duration = reduceMotion(context)
        ? Duration.zero
        : const Duration(milliseconds: 340);
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        // 退场的一页不占高度，面板直接朝新内容的高度变。
        layoutBuilder: (current, previous) => Stack(
          children: [
            for (final w in previous)
              Positioned(left: 0, right: 0, top: 0, child: w),
            if (current != null) current,
          ],
        ),
        transitionBuilder: (child, animation) {
          final fromRight = child.key != const ValueKey(_Pane.menu);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween(
                begin: Offset(fromRight ? 0.35 : -0.25, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(
          key: ValueKey(_pane),
          child: _pane == _Pane.menu
              ? _menu(context)
              : QuickMetricPanel(initialBcs: _pane == _Pane.bcs),
        ),
      ),
    );
  }

  Widget _menu(BuildContext context) {
    final p = context.palette;
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final pet = ref.watch(currentPetProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  pet == null ? '记一笔' : '给${pet.name}记一笔',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.largeTitle(p.textPrimary, size: 21),
                ),
              ),
              if (pet != null && pets.isNotEmpty) ...[
                const SizedBox(width: 8),
                PetSwitcherChip(
                  pet: pet,
                  pets: pets,
                  onSelect: (id) =>
                      ref.read(currentPetIdProvider.notifier).select(id),
                  onAddPet: () => _open('/pet/new'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _BentoActionTile(
                  icon: PhosphorIconsDuotone.scales,
                  color: p.accentText,
                  bgColor: p.accentSoft,
                  title: '记体重',
                  subtitle: '拖动刻度就好',
                  onTap: () => _show(_Pane.weight),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _BentoActionTile(
                  icon: PhosphorIconsDuotone.camera,
                  color: p.goldText,
                  bgColor: p.goldSoft,
                  title: '定格时刻',
                  subtitle: '照片和纪念日',
                  onTap: () => _open('/moment/new'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _BentoActionTile(
                  icon: PhosphorIconsDuotone.coins,
                  color: p.success,
                  bgColor: p.successSoft,
                  title: '记笔消费',
                  subtitle: '主粮、零食、医疗',
                  onTap: () => _open('/expense/new'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _BentoActionTile(
                  icon: PhosphorIconsDuotone.sparkle,
                  color: p.info,
                  bgColor: p.infoSoft,
                  title: 'AI 一句话',
                  subtitle: '说一句自动归类',
                  onTap: () => _open('/ai/quick-add'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _QuickPill(
                icon: PhosphorIconsDuotone.firstAidKit,
                label: '健康记录',
                onTap: () => _open('/health/record/new'),
              ),
              _QuickPill(
                icon: PhosphorIconsDuotone.personArmsSpread,
                label: '评估体型',
                onTap: () => _show(_Pane.bcs),
              ),
              _QuickPill(
                icon: PhosphorIconsDuotone.hospital,
                label: '记录就诊',
                onTap: () => _open('/health/record/new', extra: 'vetVisit'),
              ),
              _QuickPill(
                icon: PhosphorIconsDuotone.wallet,
                label: '查看账本',
                onTap: () => _open('/expenses'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BentoActionTile extends StatelessWidget {
  const _BentoActionTile({
    required this.icon,
    required this.color,
    required this.bgColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final Color bgColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PressScale(
      child: Material(
      color: p.canvas,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: p.divider, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: color),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.cardTitle(p.textPrimary),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.captionSm(p.textSecondary),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

class _QuickPill extends StatelessWidget {
  const _QuickPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: p.accentText),
            const SizedBox(width: 5),
            Text(
              label,
              style: AppTheme.footnote(p.textPrimary).copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

