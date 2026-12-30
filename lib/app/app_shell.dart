import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../shared/widgets/common.dart';
import 'paw_sheet.dart';
import 'quick_add_sheet.dart';
import 'theme.dart';

/// 底部导航外壳：首页 / 健康 / 记一笔(中央爪印钮) / 饮食 / 时刻。
/// Liquid Glass 胶囊悬浮岛，适配深浅色暖系主题。
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF120C08),
      // 「记一笔」面板展开时，整页微微后退，层次更清楚。
      child: ValueListenableBuilder<double>(
        valueListenable: pawSheetProgress,
        child: Scaffold(
          body: navigationShell,
          extendBody: true,
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: _GlassNav(
              index: navigationShell.currentIndex,
              onSelect: (i) => navigationShell.goBranch(
                i,
                initialLocation: i == navigationShell.currentIndex,
              ),
            ),
          ),
        ),
        builder: (context, t, child) => Transform.scale(
          scale: 1 - 0.05 * t,
          alignment: const Alignment(0, -0.2),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(32 * t),
            clipBehavior: t > 0 ? Clip.antiAlias : Clip.none,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 四个主页面的切换：旧页淡出让位、新页从点击方向滑入；各页状态保留。
class BranchSwitcher extends StatefulWidget {
  const BranchSwitcher({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<BranchSwitcher> createState() => _BranchSwitcherState();
}

class _BranchSwitcherState extends State<BranchSwitcher>
    with SingleTickerProviderStateMixin {
  late final SpringValue _t =
      SpringValue(vsync: this, value: 1, spring: Springs.smooth);
  late int _from = widget.index;

  @override
  void didUpdateWidget(BranchSwitcher old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    _from = old.index;
    if (reduceMotion(context)) {
      _from = widget.index;
      _t.to(1, jump: true);
      return;
    }
    _t.value = 0;
    // 动画结束后再重建一次，把旧页移出屏幕并停掉它的动画。
    _t.to(1, velocity: 0).whenComplete(() {
      if (mounted) setState(() => _from = widget.index);
    });
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final to = widget.index;
    final dir = (to - _from).sign.toDouble();
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          Offstage(
            offstage: i != to && i != _from,
            child: TickerMode(
              enabled: i == to,
              // 隐藏页里的共享照片不参与转场，否则同一张照片会重复。
              child: HeroMode(
                enabled: i == to,
                child: IgnorePointer(
                  ignoring: i != to,
                  child: AnimatedBuilder(
                    animation: _t,
                    child: RepaintBoundary(child: widget.children[i]),
                    builder: (context, child) {
                      final t = _t.value;
                      final incoming = i == to;
                      final opacity = _from == to
                          ? 1.0
                          : incoming
                              ? (t * 1.8 - 0.3).clamp(0.0, 1.0)
                              : (1 - t * 2).clamp(0.0, 1.0);
                      final dx = _from == to
                          ? 0.0
                          : incoming
                              ? dir * 48 * (1 - t)
                              : -dir * 48 * t;
                      return Opacity(
                        opacity: opacity,
                        child: Transform.translate(
                          offset: Offset(dx, 0),
                          child: child,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 玻璃导航：选中胶囊带弹性滑动，也可以按住左右拖着切页。
class _GlassNav extends StatefulWidget {
  const _GlassNav({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  State<_GlassNav> createState() => _GlassNavState();
}

class _GlassNavState extends State<_GlassNav>
    with SingleTickerProviderStateMixin {
  static const _items = [
    (PhosphorIconsDuotone.house, PhosphorIconsFill.house, '首页'),
    (PhosphorIconsDuotone.heartStraight, PhosphorIconsFill.heartStraight, '健康'),
    (PhosphorIconsDuotone.bowlFood, PhosphorIconsFill.bowlFood, '饮食'),
    (PhosphorIconsDuotone.camera, PhosphorIconsFill.camera, '时刻'),
  ];

  /// 页面序号与五格导航位置互换（第三格是记一笔）。
  static int _slot(int i) => i > 1 ? i + 1 : i;
  static int? _page(int slot) => slot == 2 ? null : (slot > 2 ? slot - 1 : slot);

  late final SpringValue _x = SpringValue(
    vsync: this,
    value: _slot(widget.index).toDouble(),
    spring: Springs.bouncy,
  );
  bool _dragging = false;

  @override
  void didUpdateWidget(_GlassNav old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index && !_dragging) _settle();
  }

  void _settle([double? velocity]) => _x.to(
        _slot(widget.index).toDouble(),
        velocity: velocity,
        jump: reduceMotion(context),
      );

  void _dragUpdate(DragUpdateDetails d, double cell) {
    _x.follow((_x.value + d.delta.dx / cell).clamp(-0.15, 4.15));
    final page = _page(_x.value.round());
    if (page != null && page != widget.index) {
      HapticFeedback.selectionClick();
      widget.onSelect(page);
    }
  }

  @override
  void dispose() {
    _x.dispose();
    super.dispose();
  }

  Widget _item(BuildContext context, int i) {
    final p = context.palette;
    final (icon, fill, label) = _items[i];
    final selected = widget.index == i;
    final color = selected ? p.accentText : p.textSecondary;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onSelect(i);
          },
          // 整格可点，不必瞄准图标。
          child: SizedBox(
            height: 62,
            child: PressScale(
              scale: 0.9,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SpringBuilder(
                    value: selected ? 1 : 0,
                    spring: Springs.snappy,
                    builder: (context, v, _, child) =>
                        Transform.scale(scale: 1 + 0.12 * v, child: child),
                    child: Icon(selected ? fill : icon, size: 22, color: color),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.2,
                      color: color,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(31);
    return RepaintBoundary(
      // 投影画在裁剪层之外，否则会被圆角裁掉并在玻璃内侧留下暗边。
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: dark
                  ? Colors.black.withValues(alpha: 0.32)
                  : const Color(0x243D2818),
              blurRadius: 26,
              offset: const Offset(0, 9),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.compose(
              outer: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              // 提一点饱和度，玻璃下的照片颜色更通透。
              inner: const ColorFilter.matrix([
                1.35, -0.28, -0.07, 0, 0, //
                -0.09, 1.16, -0.07, 0, 0, //
                -0.09, -0.28, 1.37, 0, 0, //
                0, 0, 0, 1, 0,
              ]),
            ),
            child: Container(
              height: 64,
              decoration: BoxDecoration(
                // 注意：BoxDecoration 同时给 color 与 gradient 时 color 会被忽略，
                // 所以底色必须单独给，图标文字才不会和下方内容糊在一起。
                color: p.glassSurface,
                borderRadius: radius,
                border: Border.all(color: p.glassBorder, width: 1),
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final cell = box.maxWidth / 5;
                  return GestureDetector(
                    onHorizontalDragStart: (_) => _dragging = true,
                    onHorizontalDragUpdate: (d) => _dragUpdate(d, cell),
                    onHorizontalDragEnd: (d) {
                      _dragging = false;
                      _settle((d.primaryVelocity ?? 0) / cell);
                    },
                    onHorizontalDragCancel: () {
                      if (_dragging) {
                        _dragging = false;
                        _settle();
                      }
                    },
                    child: Stack(
                      children: [
                        AnimatedBuilder(
                          animation: _x,
                          builder: (context, child) {
                            final stretch =
                                (_x.velocity.abs() * 0.028).clamp(0.0, 0.5);
                            return Positioned(
                              left: _x.value * cell + 4,
                              top: 4,
                              bottom: 4,
                              width: cell - 8,
                              child: Transform.scale(
                                scaleX: 1 + stretch,
                                scaleY: 1 - stretch * 0.28,
                                child: child,
                              ),
                            );
                          },
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: p.accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(27),
                              border: Border.all(
                                color: p.accent.withValues(alpha: 0.16),
                                width: 0.8,
                              ),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            _item(context, 0),
                            _item(context, 1),
                            Expanded(
                              child: Center(
                                child: PawButton(
                                  onTap: () => showQuickAddSheet(context),
                                ),
                              ),
                            ),
                            _item(context, 2),
                            _item(context, 3),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
