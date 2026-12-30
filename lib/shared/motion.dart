import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../app/theme.dart';

/// 全局弹簧参数。弹簧动画保留速度、可随时改目标，所以手指能中途接管。
abstract final class Springs {
  /// 按压、对勾等小元素：快，带一点回弹。
  static final snappy = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 520,
    ratio: 0.55,
  );

  /// 胶囊、菜单、卡片换位。
  static final bouncy = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 320,
    ratio: 0.72,
  );

  /// 页面、面板、照片等大块元素：几乎不回弹。
  static final smooth = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 240,
    ratio: 0.88,
  );
}

/// 系统开启「移除动画」时返回 true。
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// 无边界动画控制器 + 弹簧驱动。
class SpringValue extends AnimationController {
  SpringValue({
    required super.vsync,
    super.value = 0,
    SpringDescription? spring,
  })  : spring = spring ?? Springs.bouncy,
        super.unbounded();

  final SpringDescription spring;
  double _target = double.nan;

  /// 当前目标值（未启动过时等于当前值）。
  double get target => _target.isNaN ? value : _target;

  TickerFuture to(double target, {double? velocity, bool jump = false}) {
    _target = target;
    if (jump) {
      stop();
      value = target;
      return TickerFuture.complete();
    }
    return animateWith(
      SpringSimulation(
        spring,
        value,
        target,
        velocity ?? this.velocity,
        // 终点吸附，避免尾巴上残留半个像素。
        snapToEnd: true,
        tolerance: const Tolerance(distance: 0.001, velocity: 0.01),
      ),
    );
  }

  /// 手指接管：停下动画，直接跟手。
  void follow(double v) {
    _target = v;
    value = v;
  }
}

/// 目标值变化时用弹簧追过去的构建器；[velocity] 可用来做拉伸形变。
class SpringBuilder extends StatefulWidget {
  const SpringBuilder({
    super.key,
    required this.value,
    required this.builder,
    this.from,
    this.spring,
    this.child,
  });

  final double value;

  /// 首次出现时的起点；不传则直接停在 [value]。
  final double? from;
  final SpringDescription? spring;
  final Widget? child;
  final Widget Function(
    BuildContext context,
    double value,
    double velocity,
    Widget? child,
  ) builder;

  @override
  State<SpringBuilder> createState() => _SpringBuilderState();
}

class _SpringBuilderState extends State<SpringBuilder>
    with SingleTickerProviderStateMixin {
  late final SpringValue _v = SpringValue(
    vsync: this,
    value: widget.from ?? widget.value,
    spring: widget.spring,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.from != null) {
      _v.to(widget.value, jump: reduceMotion(context));
    }
  }

  @override
  void didUpdateWidget(SpringBuilder old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      _v.to(widget.value, jump: reduceMotion(context));
    }
  }

  @override
  void dispose() {
    _v.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _v,
        child: widget.child,
        builder: (context, child) =>
            widget.builder(context, _v.value, _v.velocity, child),
      );
}

/// 按压缩放：按下收紧，松手带速度弹回，连点不会卡顿。
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.scale = 0.95});

  final Widget child;
  final double scale;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  late final SpringValue _s =
      SpringValue(vsync: this, value: 1, spring: Springs.snappy);

  void _to(double v) => _s.to(v, jump: reduceMotion(context));

  @override
  void dispose() {
    _s.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _to(widget.scale),
        onPointerUp: (_) => _to(1),
        onPointerCancel: (_) => _to(1),
        child: ScaleTransition(scale: _s, child: widget.child),
      );
}

/// 滚动数字：每一位各自滚到新值；非数字字符原样显示。
class RollingNumber extends StatelessWidget {
  const RollingNumber(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    // 量字宽时要带上继承来的字体，否则数字两侧会多出空隙。
    final st = DefaultTextStyle.of(context).style.merge(style).merge(
          const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        );
    final scaler = MediaQuery.textScalerOf(context);
    final digit = TextPainter(
      text: TextSpan(text: '0', style: st),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final h = digit.height;
    final w = digit.width;
    final base = digit.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    digit.dispose();
    final n = text.length;
    return Semantics(
      label: text,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            for (var i = 0; i < n; i++)
              if (int.tryParse(text[i]) case final d?)
                // 从右往左编号，位数变化时个位仍是同一个元素。
                Baseline(
                  key: ValueKey('d${n - i}'),
                  baseline: base,
                  baselineType: TextBaseline.alphabetic,
                  child: SizedBox(
                    width: w,
                    height: h,
                    child: _RollingDigit(digit: d, height: h, style: st),
                  ),
                )
              else
                Text(text[i], key: ValueKey('s${n - i}'), style: st),
          ],
        ),
      ),
    );
  }
}

class _RollingDigit extends StatelessWidget {
  const _RollingDigit({
    required this.digit,
    required this.height,
    required this.style,
  });

  final int digit;
  final double height;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => SpringBuilder(
        value: digit.toDouble(),
        spring: Springs.smooth,
        builder: (context, v, _, __) {
          // 静止时就是一个普通文字，不留裁剪层。
          if (v == digit) return Text('$digit', style: style, maxLines: 1);
          final lo = v.floor();
          return ClipRect(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final k in [lo, lo + 1])
                  if (k >= 0 && k <= 9)
                    Positioned(
                      top: (k - v) * height,
                      child: Text('$k', style: style, maxLines: 1),
                    ),
              ],
            ),
          );
        },
      );
}

/// 选中色从手指落点铺开；取消时收回去。
class InkFill extends StatefulWidget {
  const InkFill({
    super.key,
    required this.filled,
    required this.fill,
    required this.builder,
    required this.onTap,
    this.color,
    this.radius = 14,
  });

  final bool filled;
  final Gradient fill;

  /// 未选中的底色。
  final Color? color;
  final double radius;
  final VoidCallback onTap;

  /// 参数为铺开进度 0~1，用来切换文字颜色。
  final Widget Function(BuildContext context, double t) builder;

  @override
  State<InkFill> createState() => _InkFillState();
}

class _InkFillState extends State<InkFill> {
  Offset? _origin;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = BorderRadius.circular(widget.radius);
    return PressScale(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _origin = d.localPosition,
        onTap: widget.onTap,
        child: ClipRRect(
          borderRadius: r,
          child: SpringBuilder(
            value: widget.filled ? 1 : 0,
            spring: Springs.smooth,
            builder: (context, v, _, __) => CustomPaint(
              painter: _FillPainter(
                t: v.clamp(0.0, 1.0),
                origin: _origin,
                base: widget.color ?? p.surfaceAlt,
                fill: widget.fill,
              ),
              child: widget.builder(context, v.clamp(0.0, 1.0)),
            ),
          ),
        ),
      ),
    );
  }
}

class _FillPainter extends CustomPainter {
  _FillPainter({
    required this.t,
    required this.origin,
    required this.base,
    required this.fill,
  });

  final double t;
  final Offset? origin;
  final Color base;
  final Gradient fill;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = base);
    if (t <= 0) return;
    final paint = Paint()..shader = fill.createShader(rect);
    if (t >= 1) {
      canvas.drawRect(rect, paint);
      return;
    }
    final o = origin ?? Offset(20, size.height / 2);
    final far = [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ].map((c) => (c - o).distance).reduce((a, b) => a > b ? a : b);
    canvas.drawCircle(o, far * t, paint);
  }

  @override
  bool shouldRepaint(_FillPainter old) =>
      old.t != t || old.base != base || old.fill != fill;
}

/// 带惯性的进度条：增减时末端随速度倾斜，像液面晃动。
class LiquidBar extends StatelessWidget {
  const LiquidBar({
    super.key,
    required this.value,
    required this.colors,
    required this.background,
    this.height = 12,
  });

  final double value;
  final List<Color> colors;
  final Color background;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
        value: '${(value * 100).round()}%',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(height / 2),
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: SpringBuilder(
              value: value,
              spring: Springs.bouncy,
              builder: (context, v, vel, _) => CustomPaint(
                painter: _LiquidPainter(v, vel, colors, background),
              ),
            ),
          ),
        ),
      );
}

class _LiquidPainter extends CustomPainter {
  _LiquidPainter(this.v, this.vel, this.colors, this.bg);

  final double v;
  final double vel;
  final List<Color> colors;
  final Color bg;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    if (v <= 0.001) return;
    final x = (size.width * v).clamp(0.0, size.width + 20);
    final lean = (vel * 7).clamp(-10.0, 10.0);
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(x - lean, 0)
      ..quadraticBezierTo(
        x + size.height * 0.42,
        size.height / 2,
        x + lean,
        size.height,
      )
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(colors: colors).createShader(
          Rect.fromLTWH(0, 0, size.width, size.height),
        ),
    );
  }

  @override
  bool shouldRepaint(_LiquidPainter old) =>
      old.v != v || old.vel != vel || !listEquals(old.colors, colors) || old.bg != bg;
}

/// 首次出现时轻轻上浮淡入，只播一次。
class RiseIn extends StatelessWidget {
  const RiseIn({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SpringBuilder(
        value: 1,
        from: 0,
        spring: Springs.smooth,
        child: child,
        builder: (context, t, _, child) => Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(offset: Offset(0, 14 * (1 - t)), child: child),
        ),
      );
}

/// 布局变化时（换列数、筛选），每个子项从旧位置弹到新位置。
///
/// 用法：给滚动区套一个 [FlipScope]，改布局前调 `FlipScope.capture`，
/// 每张卡外面包 [FlipItem]。
class FlipScope extends StatefulWidget {
  const FlipScope({super.key, required this.child});

  final Widget child;

  static FlipScopeState? of(BuildContext context) =>
      context.findAncestorStateOfType<FlipScopeState>();

  @override
  State<FlipScope> createState() => FlipScopeState();
}

class FlipScopeState extends State<FlipScope> {
  final _items = <Object, _FlipItemState>{};
  Map<Object, Rect> _old = const {};
  int _epoch = 0;

  /// 记下当前屏幕上每张卡的位置；紧接着 setState 改布局即可。
  void capture() {
    _old = {
      for (final e in _items.entries)
        if (e.value._rect() case final r?) e.key: r,
    };
    final epoch = ++_epoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || epoch != _epoch) return;
      for (final item in _items.values.toList()) {
        item._play(_old[item.widget.id]);
      }
      _old = const {};
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class FlipItem extends StatefulWidget {
  const FlipItem({super.key, required this.id, required this.child});

  final Object id;
  final Widget child;

  @override
  State<FlipItem> createState() => _FlipItemState();
}

class _FlipItemState extends State<FlipItem>
    with SingleTickerProviderStateMixin {
  late final SpringValue _t =
      SpringValue(vsync: this, value: 1, spring: Springs.bouncy);
  FlipScopeState? _scope;
  Offset _from = Offset.zero;
  double _scale = 1;
  bool _fresh = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = FlipScope.of(context);
    _scope?._items[widget.id] = this;
  }

  @override
  void didUpdateWidget(FlipItem old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      if (_scope?._items[old.id] == this) _scope?._items.remove(old.id);
      _scope?._items[widget.id] = this;
    }
  }

  @override
  void dispose() {
    if (_scope?._items[widget.id] == this) _scope?._items.remove(widget.id);
    _t.dispose();
    super.dispose();
  }

  Rect? _rect() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final layout = box.localToGlobal(Offset.zero) & box.size;
    // 正在飞的卡以看到的位置为准，连续切换才不会跳。
    final v = _t.value;
    final s = _scale + (1 - _scale) * v;
    return (layout.topLeft + _from * (1 - v)) & (layout.size * s);
  }

  void _play(Rect? old) {
    if (!mounted || reduceMotion(context)) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.width == 0) return;
    final now = box.localToGlobal(Offset.zero) & box.size;
    _fresh = old == null;
    _from = old == null ? Offset.zero : old.topLeft - now.topLeft;
    _scale = old == null ? 0.9 : old.width / now.width;
    if (old != null && _from.distance < 1 && (_scale - 1).abs() < 0.01) return;
    _t.value = 0;
    _t.to(1, velocity: 0);
  }

  Matrix4 _matrix(double v) {
    final s = _scale + (1 - _scale) * v;
    return Matrix4.diagonal3Values(s, s, 1)
      ..setTranslationRaw(_from.dx * (1 - v), _from.dy * (1 - v), 0);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (context, child) {
          final v = _t.value;
          final moved = Transform(
            transform: v == 1 ? Matrix4.identity() : _matrix(v),
            child: child,
          );
          return _fresh
              ? Opacity(opacity: v.clamp(0.0, 1.0), child: moved)
              : moved;
        },
      );
}
