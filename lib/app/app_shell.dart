import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../features/health/quick_metric_sheet.dart';
import '../shared/widgets/collar_widgets.dart';
import 'providers.dart';
import 'theme.dart';

/// 底部导航外壳：今天 / 健康 / 记一笔 / 时刻 / 档案。
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const _tabs = [
    (PhosphorIconsRegular.pawPrint, PhosphorIconsFill.pawPrint, '今天'),
    (PhosphorIconsRegular.chartLineUp, PhosphorIconsBold.chartLineUp, '健康'),
    (PhosphorIconsRegular.images, PhosphorIconsFill.images, '时刻'),
    (
      PhosphorIconsRegular.identificationCard,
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
          color: p.canvas,
          border: Border(top: BorderSide(color: p.divider)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: SizedBox(
              height: 66,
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
              Icon(selected ? activeIcon : icon, size: 25, color: color),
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
          onTap: () => _openRecordSheet(context),
          child: const SizedBox(
            width: 72,
            height: 52,
            child: Icon(PhosphorIconsBold.plus, size: 26, color: AppTheme.onFill),
          ),
        ),
      ),
    );
  }
}

void _openRecordSheet(BuildContext context) {
  HapticFeedback.lightImpact();
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Consumer(
          builder: (_, ref, __) {
            final pet = ref.watch(currentPetProvider);
            void open(String path) {
              Navigator.pop(sheetCtx);
              context.push(path);
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pet == null ? '记一笔' : '给${pet.name}记一笔',
                  style: AppTheme.largeTitle(
                    sheetCtx.palette.textPrimary,
                    size: 24,
                  ),
                ),
                const SizedBox(height: 10),
                LineRow(
                  '体重',
                  icon: PhosphorIconsRegular.scales,
                  detail: '拨一下刻度就好',
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showQuickMetricSheet(context);
                  },
                ),
                LineRow(
                  '花费',
                  icon: PhosphorIconsRegular.coins,
                  detail: '主粮、医疗、玩具',
                  onTap: () => open('/expense/new'),
                ),
                LineRow(
                  '照片',
                  icon: PhosphorIconsRegular.camera,
                  detail: '存进时刻',
                  onTap: () => open('/moment/new'),
                ),
                LineRow(
                  '健康',
                  icon: PhosphorIconsRegular.firstAidKit,
                  detail: '疫苗、驱虫、就诊、不舒服',
                  onTap: () => open('/health/record/new'),
                ),
                LineRow(
                  '说一句话',
                  icon: PhosphorIconsRegular.chatCircleText,
                  detail: '自动分好类再存',
                  onTap: () => open('/ai/quick-add'),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
