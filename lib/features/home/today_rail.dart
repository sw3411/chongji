import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/theme.dart';
import '../../shared/widgets/collar_widgets.dart';
import 'today_plan.dart';

/// 今天要做的事，一件一张卡片；做完的踩上一个脚印。
class TodayRail extends StatelessWidget {
  const TodayRail({
    super.key,
    required this.items,
    required this.actionLabel,
    required this.onAction,
    required this.onOpen,
  });

  final List<TodayItem> items;

  /// 行尾按钮文字；返回 null 则不显示按钮。
  final String? Function(TodayItem) actionLabel;
  final ValueChanged<TodayItem> onAction;
  final ValueChanged<TodayItem> onOpen;

  @override
  Widget build(BuildContext context) {
    var step = 0;
    return Column(
      children: [
        for (final item in items)
          _RailRow(
            key: ValueKey(
              '${item.kind.name}|${item.refId}|${item.index}|'
              '${item.due?.kind ?? ''}',
            ),
            item: item,
            // 脚印左右交替，像真的走过去。
            leftFoot: item.done ? (step++).isEven : true,
            action: actionLabel(item),
            onAction: () => onAction(item),
            onOpen: () => onOpen(item),
          ),
      ],
    );
  }
}

class _RailRow extends StatelessWidget {
  const _RailRow({
    super.key,
    required this.item,
    required this.leftFoot,
    required this.action,
    required this.onAction,
    required this.onOpen,
  });

  final TodayItem item;
  final bool leftFoot;
  final String? action;
  final VoidCallback onAction;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final photo = item.photo;
    final still = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(22);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        // 做完的事退到底色里，没做的留在白卡片上。
        color: item.done ? p.surface.withValues(alpha: 0.45) : p.surface,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  AnimatedSwitcher(
                    duration: still ? Duration.zero : Motion.normal,
                    switchInCurve: Curves.easeOutBack,
                    transitionBuilder: (child, a) =>
                        ScaleTransition(scale: a, child: child),
                    child: item.done
                        ? _Paw(left: leftFoot, key: const ValueKey('paw'))
                        : SoftIcon(
                            _iconOf(item),
                            key: const ValueKey('icon'),
                            size: 44,
                            bg: item.late
                                ? p.goldSoft
                                : null,
                            fg: item.late ? p.goldText : null,
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style:
                              AppTheme.cardTitle(
                                item.done ? p.textSecondary : p.textPrimary,
                              ).copyWith(
                                fontWeight: item.done
                                    ? FontWeight.w500
                                    : FontWeight.w700,
                              ),
                        ),
                        const SizedBox(height: 1),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            // 「现在」已经由黄色说明，不再写一遍。
                            if (!item.late) ...[
                              Text(
                                item.time,
                                style: AppTheme.bigNumber(
                                  p.textSecondary,
                                  size: 14,
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: Text(
                                item.sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.subhead(p.textSecondary),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (photo != null && ImageStore.exists(photo)) ...[
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 64,
                      height: 52,
                      child: LocalImage(photo, borderRadius: 16),
                    ),
                  ],
                  if (action != null) ...[
                    const SizedBox(width: 10),
                    _ActionPill(
                      label: action!,
                      tone: item.done
                          ? _PillTone.quiet
                          : item.late
                          ? _PillTone.due
                          : _PillTone.soft,
                      semanticLabel: '$action，${item.title}',
                      onTap: onAction,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

IconData _iconOf(TodayItem i) => switch (i.kind) {
  TodayKind.meal => PhosphorIconsFill.bowlFood,
  TodayKind.water => PhosphorIconsFill.drop,
  TodayKind.medication => PhosphorIconsFill.pill,
  TodayKind.moment => PhosphorIconsFill.camera,
  TodayKind.record => PhosphorIconsFill.heartbeat,
  TodayKind.expense => PhosphorIconsFill.wallet,
  TodayKind.due => switch (i.due?.kind) {
    'weight' => PhosphorIconsFill.scales,
    'bcs' => PhosphorIconsFill.ruler,
    'vaccine' => PhosphorIconsFill.syringe,
    'birthday' => PhosphorIconsFill.cake,
    'adoption' => PhosphorIconsFill.house,
    _ => PhosphorIconsFill.shieldCheck,
  },
};

class _Paw extends StatelessWidget {
  const _Paw({super.key, required this.left});

  final bool left;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox.square(
      dimension: 44,
      child: Transform.rotate(
        angle: left ? -0.3 : 0.3,
        child: Icon(PhosphorIconsFill.pawPrint, size: 32, color: p.buttonBg),
      ),
    );
  }
}

enum _PillTone { due, soft, quiet }

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.label,
    required this.tone,
    required this.semanticLabel,
    required this.onTap,
  });

  final String label;
  final _PillTone tone;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, fg) = switch (tone) {
      _PillTone.due => (p.due, p.onDue),
      _PillTone.soft => (p.accentSoft, p.accentText),
      _PillTone.quiet => (Colors.transparent, p.textSecondary),
    };
    return Semantics(
      container: true,
      button: true,
      label: semanticLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: bg,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 72, minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
