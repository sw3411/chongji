import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../domain/models/pet.dart';
import '../features/health/quick_metric_sheet.dart';
import '../shared/widgets/common.dart';
import 'providers.dart';
import 'theme.dart';

/// 中央爪印钮：暖阳陶釉渐变 + 按压呼吸光晕反馈，弹出 2×2 触感快捷记一笔 Bento。
class _CenterButton extends StatefulWidget {
  const _CenterButton();

  @override
  State<_CenterButton> createState() => _CenterButtonState();
}

class _CenterButtonState extends State<_CenterButton> {
  bool _pressed = false;

  void _openQuickSheet(BuildContext context) {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return Consumer(
          builder: (sheetCtx, ref, _) {
            final p = sheetCtx.palette;
            final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
            final currentPet = ref.watch(currentPetProvider);
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: AppTheme.primaryGradient,
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            PhosphorIconsBold.pawPrint,
                            size: 15,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '记一笔',
                                style: AppTheme.title(p.textPrimary),
                              ),
                              Text(
                                currentPet == null
                                    ? '选一项开始记录，或直接说一句话'
                                    : '正在为 ${currentPet.name} 记录 · 可点右侧换宠',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.caption(p.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        if (currentPet != null && pets.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          PetSwitcherChip(
                            pet: currentPet,
                            pets: pets,
                            onSelect: (id) => ref
                                .read(currentPetIdProvider.notifier)
                                .select(id),
                            onAddPet: () {
                              Navigator.pop(sheetCtx);
                              sheetCtx.push('/pet/new');
                            },
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _BentoActionTile(
                        icon: PhosphorIconsDuotone.firstAidKit,
                        color: p.accentText,
                        bgColor: p.accentSoft,
                        title: '健康记录',
                        subtitle: '体重 · 疫苗 · 就诊',
                        onTap: () {
                          Navigator.pop(sheetCtx);
                          sheetCtx.push('/health/record/new');
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _BentoActionTile(
                        icon: PhosphorIconsDuotone.camera,
                        color: p.goldText,
                        bgColor: p.goldSoft,
                        title: '定格时刻',
                        subtitle: '照片日记 · 纪念日',
                        onTap: () {
                          Navigator.pop(sheetCtx);
                          sheetCtx.push('/moment/new');
                        },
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
                        subtitle: '主粮 · 零食 · 医疗',
                        onTap: () {
                          Navigator.pop(sheetCtx);
                          sheetCtx.push('/expense/new');
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _BentoActionTile(
                        icon: PhosphorIconsDuotone.sparkle,
                        color: p.info,
                        bgColor: p.infoSoft,
                        title: 'AI 一句话',
                        subtitle: '自然语言秒生成',
                        onTap: () {
                          Navigator.pop(sheetCtx);
                          sheetCtx.push('/ai/quick-add');
                        },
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
                      icon: PhosphorIconsDuotone.scales,
                      label: '快速记体重',
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        showQuickMetricSheet(context);
                      },
                    ),
                    _QuickPill(
                      icon: PhosphorIconsDuotone.personArmsSpread,
                      label: '评估体型',
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        showQuickMetricSheet(context, initialBcs: true);
                      },
                    ),
                    _QuickPill(
                      icon: PhosphorIconsDuotone.hospital,
                      label: '记录就诊',
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        sheetCtx.push('/health/record/new', extra: 'vetVisit');
                      },
                    ),
                    _QuickPill(
                      icon: PhosphorIconsDuotone.wallet,
                      label: '查看账本',
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        sheetCtx.push('/expenses');
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: () => _openQuickSheet(context),
      child: Semantics(
        label: '记一笔',
        button: true,
        child: AnimatedScale(
          duration: Motion.fast,
          curve: Curves.easeOutBack,
          scale: _pressed ? 0.90 : 1.0,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: Motion.normal,
                curve: Motion.curve,
                width: _pressed ? 58 : 44,
                height: _pressed ? 58 : 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.accent.withValues(alpha: _pressed ? 0.22 : 0.0),
                ),
              ),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: AppTheme.primaryGradient,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.brandGreen.withValues(alpha: 0.34),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  PhosphorIconsBold.pawPrint,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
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
    return Material(
      color: p.canvas,
      borderRadius: BorderRadius.circular(18),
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

/// 底部导航外壳：首页 / 健康 / 记一笔(中央爪印钮) / 饮食 / 时刻。
/// Liquid Glass 28px 胶囊悬浮岛，适配深浅色暖系主题。
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;

    Widget navItem(IconData icon, IconData iconFill, String label, int index) {
      final selected = navigationShell.currentIndex == index;
      return InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          navigationShell.goBranch(
            index,
            initialLocation: index == navigationShell.currentIndex,
          );
        },
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedScale(
                scale: selected ? 1.08 : 1.0,
                duration: Motion.fast,
                curve: Curves.easeOutBack,
                child: AnimatedContainer(
                  duration: Motion.fast,
                  curve: Motion.curve,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? p.accentSoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    selected ? iconFill : icon,
                    size: 20,
                    color: selected ? p.accentText : p.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  color: selected ? p.accentText : p.textSecondary,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
        ),
      );
    }

    const centerButton = _CenterButton();

    return Scaffold(
      body: navigationShell,
      extendBody: true,
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: BackdropFilter(
            filter: ImageFilter.compose(
              outer: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              inner: const ColorFilter.matrix([
                0.9155, 0.0480, 0.0365, 0, 0,
                0.0480, 0.9155, 0.0365, 0, 0,
                0.0480, 0.0365, 0.9030, 0, 0,
                0, 0, 0, 1, 0,
              ]),
            ),
            child: Container(
              height: 62,
              decoration: BoxDecoration(
                color: p.glassSurface,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: p.glassBorder, width: 1),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: dark ? 0.06 : 0.35),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.45],
                ),
                boxShadow: [
                  BoxShadow(
                    color: dark
                        ? Colors.black.withValues(alpha: 0.32)
                        : const Color(0x1C3D2818),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Center(
                      child: navItem(
                        PhosphorIconsDuotone.house,
                        PhosphorIconsFill.house,
                        '首页',
                        0,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: navItem(
                        PhosphorIconsDuotone.heartStraight,
                        PhosphorIconsFill.heartStraight,
                        '健康',
                        1,
                      ),
                    ),
                  ),
                  const Expanded(child: Center(child: centerButton)),
                  Expanded(
                    child: Center(
                      child: navItem(
                        PhosphorIconsDuotone.bowlFood,
                        PhosphorIconsFill.bowlFood,
                        '饮食',
                        2,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: navItem(
                        PhosphorIconsDuotone.camera,
                        PhosphorIconsFill.camera,
                        '时刻',
                        3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
