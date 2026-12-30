import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../shared/motion.dart';
import 'theme.dart';

/// 「记一笔」面板的展开进度（0~1），底层页面据此后退、爪印钮据此隐藏。
final pawSheetProgress = ValueNotifier<double>(0);

/// 爪印钮的位置，面板从这里长出来。
final pawButtonKey = GlobalKey(debugLabel: 'pawButton');

const _buttonSize = 48.0;

/// 中央爪印钮：按下弹性收紧，点开后自己长成「记一笔」面板。
class PawButton extends StatelessWidget {
  const PawButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '记一笔',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        child: PressScale(
          scale: 0.84,
          child: ValueListenableBuilder<double>(
            valueListenable: pawSheetProgress,
            builder: (context, t, child) => Opacity(
              opacity: t > 0.01 ? 0 : 1,
              child: child,
            ),
            child: Container(
              key: pawButtonKey,
              width: _buttonSize,
              height: _buttonSize,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: AppTheme.primaryGradient,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.brandGreen.withValues(alpha: 0.36),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: const Icon(
                PhosphorIconsFill.pawPrint,
                color: Colors.white,
                size: 22,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开从爪印钮长出来的面板。
Future<T?> showPawSheet<T>(BuildContext context, {required WidgetBuilder builder}) {
  // 面板盖住底部导航，所以放在根导航器上。
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(
    _PawSheetRoute<T>(
      builder: builder,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      reduce: reduceMotion(context),
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

class _PawSheetRoute<T> extends PopupRoute<T> {
  _PawSheetRoute({
    required this.builder,
    required this.barrierLabel,
    required this.reduce,
    required this.themes,
  });

  final WidgetBuilder builder;
  final bool reduce;
  final CapturedThemes themes;

  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => true;

  // 遮罩由面板自己画，才能跟着手指下拉变淡。
  @override
  Color? get barrierColor => null;

  @override
  Duration get transitionDuration =>
      reduce ? Duration.zero : const Duration(milliseconds: 400);

  @override
  Simulation? createSimulation({required bool forward}) => reduce
      ? null
      : SpringSimulation(
          Springs.smooth,
          controller!.value,
          forward ? 1 : 0,
          controller!.velocity,
          snapToEnd: true,
          tolerance: const Tolerance(distance: 0.002, velocity: 0.02),
        );

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) =>
      themes.wrap(
        _PawSheet(
          animation: animation,
          child: Builder(builder: builder),
        ),
      );
}

class _PawSheet extends StatefulWidget {
  const _PawSheet({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_PawSheet> createState() => _PawSheetState();
}

class _PawSheetState extends State<_PawSheet>
    with SingleTickerProviderStateMixin {
  late final SpringValue _dy = SpringValue(vsync: this, spring: Springs.smooth);
  late final _both = Listenable.merge([widget.animation, _dy]);
  final _sheetKey = GlobalKey();
  Offset? _button;
  double _raw = 0;

  /// 面板高度；只在动画回调里读取，构建期间不能量尺寸。
  double _height = 400;

  @override
  void initState() {
    super.initState();
    final box = pawButtonKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.attached && box.hasSize) {
      _button = box.localToGlobal(box.size.center(Offset.zero));
    }
    _both.addListener(_report);
  }

  void _report() {
    final box = _sheetKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize && box.size.height > 0) {
      _height = box.size.height;
    }
    pawSheetProgress.value =
        (widget.animation.value * (1 - _dy.value / _height)).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _both.removeListener(_report);
    _dy.dispose();
    if (pawSheetProgress.value != 0) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => pawSheetProgress.value = 0);
    }
    super.dispose();
  }

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (_raw > _height * 0.3 || v > 700) {
      Navigator.of(context).pop();
      _dy.to(0);
    } else {
      _dy.to(0, velocity: v);
    }
    _raw = 0;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final media = MediaQuery.of(context);
    final size = media.size;
    final bottom = media.padding.bottom > 10 ? media.padding.bottom : 10.0;
    final button = _button ??
        Offset(size.width / 2, size.height - bottom - 32);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _both,
              builder: (_, __) => ColoredBox(
                color: const Color(0xFF1B110A).withValues(
                  alpha: 0.42 *
                      (widget.animation.value * (1 - _dy.value / _height))
                          .clamp(0.0, 1.0),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 10,
          right: 10,
          bottom: bottom,
          child: GestureDetector(
            onVerticalDragStart: (_) => _raw = _dy.value,
            onVerticalDragUpdate: (d) {
              _raw += d.delta.dy;
              // 向上只能拉动一点点，像橡皮筋。
              _dy.follow(_raw >= 0 ? _raw : -14 * (1 - 1 / (1 - _raw / 50)));
            },
            onVerticalDragEnd: _end,
            onVerticalDragCancel: () => _dy.to(0),
            child: AnimatedBuilder(
              animation: _both,
              builder: (context, child) {
                final t = widget.animation.value.clamp(0.0, 1.0);
                return Transform.translate(
                  offset: Offset(0, _dy.value),
                  child: ClipPath(
                    clipper: _MorphClipper(
                      t: t,
                      buttonFromBottom: size.height - bottom - button.dy,
                      buttonX: button.dx - 10,
                    ),
                    child: Stack(
                      children: [
                        child!,
                        if (t < 0.45)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: (1 - t * 2.3).clamp(0.0, 1.0),
                                child: const DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: AppTheme.terracotta,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
              child: RepaintBoundary(
                child: Material(
                  key: _sheetKey,
                  color: p.surface,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: size.height - media.padding.top - bottom - 24,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 38,
                          height: 5,
                          margin: const EdgeInsets.only(top: 10, bottom: 8),
                          decoration: BoxDecoration(
                            color: p.divider,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        Flexible(
                          // 底部安全区已由面板外边距让出。
                          child: MediaQuery.removePadding(
                            context: context,
                            removeTop: true,
                            removeBottom: true,
                            child: SingleChildScrollView(child: widget.child),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 从圆形按钮到圆角面板的连续变形。
class _MorphClipper extends CustomClipper<Path> {
  _MorphClipper({
    required this.t,
    required this.buttonFromBottom,
    required this.buttonX,
  });

  final double t;
  final double buttonFromBottom;
  final double buttonX;

  @override
  Path getClip(Size size) {
    final from = Rect.fromCircle(
      center: Offset(buttonX, size.height - buttonFromBottom),
      radius: _buttonSize / 2,
    );
    final rect = Rect.lerp(from, Offset.zero & size, t)!;
    return Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          rect,
          Radius.circular(_buttonSize / 2 + 12 * t),
        ),
      );
  }

  @override
  bool shouldReclip(_MorphClipper old) =>
      old.t != t ||
      old.buttonX != buttonX ||
      old.buttonFromBottom != buttonFromBottom;
}
