import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../domain/models/health_record.dart';

/// 体重曲线：数值直接写在点上，日期写在底部；按住或滑动可看任意一次。
///
/// 写不下的标签自动省略，顺序是「选中 → 最新 → 最早 → 目标 → 其余」。
class WeightCurve extends StatefulWidget {
  const WeightCurve({
    super.key,
    required this.weights,
    required this.color,
    this.targetWeight,
    this.height = 168,
    this.sidePadding = 24,
    this.interactive = true,
  }) : assert(weights.length >= 2);

  /// 按日期升序，至少两条，且都有数值。
  final List<HealthRecord> weights;
  final Color color;
  final double? targetWeight;
  final double height;
  final double sidePadding;
  final bool interactive;

  @override
  State<WeightCurve> createState() => _WeightCurveState();
}

class _WeightCurveState extends State<WeightCurve> {
  int? _selected;

  @override
  void didUpdateWidget(WeightCurve old) {
    super.didUpdateWidget(old);
    if (old.weights.length != widget.weights.length ||
        old.weights.first.id != widget.weights.first.id) {
      _selected = null;
    }
  }

  void _pick(double dx, double width) {
    final fractions = _fractions(widget.weights);
    final inner = width - widget.sidePadding * 2;
    var best = 0;
    var distance = double.infinity;
    for (var i = 0; i < fractions.length; i++) {
      final d = (widget.sidePadding + fractions[i] * inner - dx).abs();
      if (d < distance) {
        distance = d;
        best = i;
      }
    }
    if (best == _selected) return;
    HapticFeedback.selectionClick();
    setState(() => _selected = best);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.weights;
    final scaler = MediaQuery.textScalerOf(context);
    final height =
        widget.height + math.max(0, scaler.scale(34) - 34).toDouble();
    return Semantics(
      label:
          '体重曲线，${w.length} 次。'
          '${curveDate(w.first.date)} ${weightText(w.first.value!)} 公斤，'
          '${curveDate(w.last.date)} ${weightText(w.last.value!)} 公斤',
      child: LayoutBuilder(
        builder: (context, box) {
          final paint = CustomPaint(
            size: Size(box.maxWidth, height),
            painter: _CurvePainter(
              weights: w,
              color: widget.color,
              target: widget.targetWeight,
              side: widget.sidePadding,
              selected: _selected,
              scaler: scaler,
              base: DefaultTextStyle.of(context).style,
            ),
          );
          if (!widget.interactive) return paint;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _pick(d.localPosition.dx, box.maxWidth),
            onHorizontalDragUpdate: (d) =>
                _pick(d.localPosition.dx, box.maxWidth),
            child: paint,
          );
        },
      ),
    );
  }
}

/// 去掉多余的 0，但至少留一位小数：5 → 5.0，5.25 → 5.25。
String weightText(double v) {
  final two = v.toStringAsFixed(2);
  return two.endsWith('0') ? v.toStringAsFixed(1) : two;
}

String curveDate(DateTime d, {bool withYear = false}) =>
    withYear ? '${d.year}年${d.month}月' : '${d.month}月${d.day}日';

/// 一段时间的变化，说人话：「3 个月重了 0.3 公斤」。
String weightChangeText(HealthRecord from, HealthRecord to) {
  final days = to.date.difference(from.date).inDays;
  final span = days < 45
      ? '$days 天'
      : days < 700
      ? '${(days / 30.4).round()} 个月'
      : '${(days / 365).round()} 年';
  final d = to.value! - from.value!;
  if (d.abs() < 0.005) return '$span没有变化';
  return '$span${d > 0 ? '重' : '轻'}了 ${weightText(d.abs())} 公斤';
}

List<double> _fractions(List<HealthRecord> w) {
  final first = w.first.date;
  final total = w.last.date.difference(first).inMinutes;
  if (total <= 0) {
    return [for (var i = 0; i < w.length; i++) i / (w.length - 1)];
  }
  return [for (final r in w) r.date.difference(first).inMinutes / total];
}

class _CurvePainter extends CustomPainter {
  _CurvePainter({
    required this.weights,
    required this.color,
    required this.target,
    required this.side,
    required this.selected,
    required this.scaler,
    required this.base,
  });

  final List<HealthRecord> weights;
  final Color color;
  final double? target;
  final double side;
  final int? selected;
  final TextScaler scaler;

  /// 画布不会继承页面字体，要自己带进来。
  final TextStyle base;

  TextPainter _text(String s, TextStyle style) => TextPainter(
    text: TextSpan(text: s, style: base.merge(style)),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final n = weights.length;
    final values = [for (final r in weights) r.value!];
    final numberStyle = AppTheme.bigNumber(color, size: 17);
    final dateStyle = AppTheme.footnote(color).copyWith(fontSize: 13);
    final labelH = _text('0', numberStyle).height;
    final dateH = _text('0', dateStyle).height;

    // 上下都给数值标签留位置；底部另留日期一行。
    final top = labelH + 14;
    final bottom = size.height - dateH - 6 - labelH - 10;

    var lo = values.reduce(math.min);
    var hi = values.reduce(math.max);
    final t = target;
    if (t != null) {
      lo = math.min(lo, t);
      hi = math.max(hi, t);
    }
    // 几十克的波动不该画成陡坡。
    if (hi - lo < 0.4) {
      final mid = (hi + lo) / 2;
      lo = mid - 0.2;
      hi = mid + 0.2;
    }
    double yOf(double v) => bottom - (v - lo) / (hi - lo) * (bottom - top);
    final fractions = _fractions(weights);
    final inner = size.width - side * 2;
    final points = [
      for (var i = 0; i < n; i++)
        Offset(side + fractions[i] * inner, yOf(values[i])),
    ];

    final sel = selected != null && selected! < n ? selected : null;
    if (sel != null) {
      canvas.drawLine(
        points[sel],
        Offset(points[sel].dx, size.height - dateH - 4),
        Paint()
          ..color = color.withValues(alpha: 0.55)
          ..strokeWidth = 1.5,
      );
    }

    // 圆滑曲线：每段两头都水平进出，不会冲过真实的最高、最低点。
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < n; i++) {
      final a = points[i - 1], b = points[i];
      final half = (b.dx - a.dx) / 2;
      final (sa, sb) = (_slope(points, i - 1), _slope(points, i));
      path.cubicTo(
        a.dx + half * 0.8,
        a.dy + sa * half * 0.8,
        b.dx - half * 0.8,
        b.dy - sb * half * 0.8,
        b.dx,
        b.dy,
      );
    }
    canvas.drawPath(
      Path.from(path)
        ..lineTo(points.last.dx, size.height - dateH - 6)
        ..lineTo(points.first.dx, size.height - dateH - 6)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.42),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTRB(0, top, size.width, size.height - dateH)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    final dot = Paint()..color = color;
    final heart = Paint()..color = Colors.white;
    for (var i = 0; i < n; i++) {
      if (i == n - 1 || i == sel) {
        canvas
          ..drawCircle(points[i], 9, dot)
          ..drawCircle(points[i], 4.5, heart);
      } else if (n <= 14) {
        canvas
          ..drawCircle(points[i], 6, dot)
          ..drawCircle(points[i], 2.8, heart);
      }
    }

    // 标签按重要性放，放不下就不写。
    final order = <int>{if (sel != null) sel, n - 1, 0};
    final key = order.length;
    if (n <= 10) {
      order.addAll([for (var i = 1; i < n - 1; i++) i]);
    } else {
      order
        ..add(values.indexOf(values.reduce(math.max)))
        ..add(values.indexOf(values.reduce(math.min)));
    }
    final placed = <Rect>[];
    bool free(Rect r, double gap) =>
        placed.every((o) => !o.inflate(gap).overlaps(r));
    double clampX(double center, double width) => (center - width / 2)
        .clamp(4.0, math.max(4.0, size.width - width - 4))
        .toDouble();

    void placeTarget() {
      if (t == null) return;
      final tp = _text('目标 ${weightText(t)}', dateStyle);
      final y = yOf(t);
      for (final at in [
        Offset(size.width - tp.width - 8, y + 4),
        Offset(8, y - tp.height - 4),
        Offset(size.width - tp.width - 8, y - tp.height - 4),
        Offset(8, y + 4),
      ]) {
        final r = at & tp.size;
        if (!free(r, 4) || _hitsLine(points, r.inflate(3))) continue;
        tp.paint(canvas, at);
        placed.add(r);
        return;
      }
    }

    for (final (k, i) in order.indexed) {
      if (k == key) placeTarget();
      final o = points[i];
      final tp = _text(weightText(values[i]), numberStyle);
      // 谷底的数字写在下面，不压线。
      final valley =
          i > 0 &&
          i < n - 1 &&
          values[i - 1] > values[i] &&
          values[i + 1] > values[i];
      final y = valley ? o.dy + 9 : o.dy - tp.height - 9;
      final r = Offset(clampX(o.dx, tp.width), y) & tp.size;
      if (k > 0 && !free(r, 5)) continue;
      tp.paint(canvas, r.topLeft);
      placed.add(r);
    }
    if (order.length == key) placeTarget();

    // 目标线遇到数字就断开，不从字上划过去。
    if (t != null) {
      final y = yOf(t);
      final dash = Paint()
        ..color = color.withValues(alpha: 0.7)
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      for (var x = 0.0; x < size.width; x += 10) {
        if (!free(Rect.fromLTRB(x, y - 1, x + 5, y + 1), 3)) continue;
        canvas.drawLine(Offset(x, y), Offset(x + 3, y), dash);
      }
    }

    final years = weights.first.date.year != weights.last.date.year;
    final spanDays = weights.last.date.difference(weights.first.date).inDays;
    placed.clear();
    final dates = <int>{if (sel != null) sel, n - 1, 0};
    for (var i = 1; i < n - 1; i++) {
      dates.add(i);
    }
    for (final (k, i) in dates.indexed) {
      final tp = _text(
        curveDate(
          weights[i].date,
          withYear: i != sel && years && spanDays > 300,
        ),
        dateStyle,
      );
      final r =
          Offset(clampX(points[i].dx, tp.width), size.height - tp.height) &
          tp.size;
      if (k > 0 && !free(r, 10)) continue;
      tp.paint(canvas, r.topLeft);
      placed.add(r);
    }
  }

  /// 单调插值的斜率：转折点处为 0，其余取两侧较缓的一边。
  static double _slope(List<Offset> pts, int i) {
    double s(int k) {
      final dx = pts[k + 1].dx - pts[k].dx;
      return dx <= 0 ? 0 : (pts[k + 1].dy - pts[k].dy) / dx;
    }

    if (i == 0) return s(0);
    if (i == pts.length - 1) return s(i - 1);
    final (a, b) = (s(i - 1), s(i));
    if (a * b <= 0) return 0;
    return a.abs() < b.abs() ? a : b;
  }

  bool _hitsLine(List<Offset> pts, Rect r) {
    for (var i = 1; i < pts.length; i++) {
      for (var s = 0; s <= 12; s++) {
        if (r.contains(Offset.lerp(pts[i - 1], pts[i], s / 12)!)) return true;
      }
    }
    return false;
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.weights != weights ||
      old.color != color ||
      old.target != target ||
      old.selected != selected ||
      old.scaler != scaler;
}
