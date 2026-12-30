import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import 'theme.dart';

/// 底部导航外壳：今天 / 健康 / 记一笔 / 时刻 / 档案。
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const _tabs = [
    (PhosphorIconsDuotone.pawPrint, PhosphorIconsFill.pawPrint, '今天'),
    (PhosphorIconsDuotone.heartbeat, PhosphorIconsFill.heartbeat, '健康'),
    (PhosphorIconsDuotone.images, PhosphorIconsFill.images, '时刻'),
    (
      PhosphorIconsDuotone.identificationCard,
      PhosphorIconsFill.identificationCard,
      '档案',
    ),
  ];

  void _go(int index) {
    HapticFeedback.selectionClick();
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget tab(int i) => Expanded(
          child: _TabItem(
            icon: _tabs[i].$1,
            activeIcon: _tabs[i].$2,
            label: _tabs[i].$3,
            selected: navigationShell.currentIndex == i,
            onTap: () => _go(i),
          ),
        );

    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: SizedBox(
              height: 70,
              child: Row(
                children: [
                  tab(0),
                  tab(1),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: _RecordButton(),
                  ),
                  tab(2),
                  tab(3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = selected ? p.accentText : p.textSecondary;
    return Semantics(
      selected: selected,
      button: true,
      // 整格可点，不必瞄准图标。
      child: InkResponse(
        onTap: onTap,
        radius: 36,
        child: SizedBox.expand(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(selected ? activeIcon : icon, size: 26, color: selected ? p.accentIcon : p.textTertiary),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  color: color,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 正中的「记一笔」：全页唯一的实心项圈色大按钮。
class _RecordButton extends StatelessWidget {
  const _RecordButton();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '记一笔',
      button: true,
      child: Material(
        color: context.palette.buttonBg,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.lightImpact();
            context.push('/record');
          },
          child: const SizedBox(
            width: 68,
            height: 54,
            child: Icon(PhosphorIconsBold.plus, size: 26, color: AppTheme.onFill),
          ),
        ),
      ),
    );
  }
}
