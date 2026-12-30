import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../domain/models/health_record.dart';
import '../../shared/motion.dart';

/// 体重走势：首次出现时描出曲线，切换时间段时整条线变形，手指左右划过读数。
///
/// 读数只落在真实记录上，不显示插值出来的数。
class WeightChart extends StatefulWidget {
  const WeightChart({super.key, required this.weights, this.targetWeight});

  /// 按日期升序，至少两条。
  final List<HealthRecord> weights;
  final double? targetWeight;

  @override
  State<WeightChart> createState() => _WeightChartState();
}

class _WeightChartState extends State<WeightChart>
    with TickerProviderStateMixin {
  late final SpringValue _morph =
      SpringValue(vsync: this, value: 1, spring: Springs.smooth);
  late final AnimationController _draw = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final SpringValue _cursor =
      SpringValue(vsync: this, value: 1, spring: Springs.bouncy);
  late final SpringValue _touch =
      SpringValue(vsync: this, spring: Springs.snappy);

  late ChartShape _to = ChartShape.of(widget.weights, widget.targetWeight);
  late ChartShape _from = _to;
  int? _picked;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    reduceMotion(context) ? _draw.value = 1 : _draw.forward();
  }

  @override
  void didUpdateWidget(WeightChart old) {
    super.didUpdateWidget(old);
    final next = ChartShape.of(widget.weights, widget.targetWeight);
    if (next.sameAs(_to)) return;
    _from = ChartShape.lerp(_from, _to, _morph.value);
    _to = next;
    _picked = null;
    _touch.to(0, jump: true);
    _cursor.to(1, jump: true);
    if (reduceMotion(context)) {
      _morph.to(1, jump: true);
    } else {
      _morph.value = 0;
      _morph.to(1, velocity: 0);
    }
  }

  @override
  void dispose() {
    _morph.dispose();
    _draw.dispose();
    _cursor.dispose();
    _touch.dispose();
    super.dispose();
  }

  void _pick(double dx, double width) {
    final x = ((dx - _ChartPainter.left) /
            (width - _ChartPainter.left - _ChartPainter.right))
        .clamp(0.0, 1.0);
    var best = 0;
    for (var i = 1; i < _to.spots.length; i++) {
      if ((_to.spots[i].x - x).abs() < (_to.spots[best].x - x).abs()) best = i;
    }
    if (best == _picked) return;
    HapticFeedback.selectionClick();
    setState(() => _picked = best);
    _cursor.to(_to.spots[best].x, jump: reduceMotion(context));
    _touch.to(1, jump: reduceMotion(context));
  }

  void _release() {
    if (_picked == null) return;
    setState(() => _picked = null);
    _touch.to(0, jump: reduceMotion(context));
    _cursor.to(1, jump: reduceMotion(context));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final first = _to.spots.first;
    final last = _to.spots.last;
    return Semantics(
      label: '体重走势，${first.date.month}月${first.date.day}日 '
          '${first.value.toStringAsFixed(1)} 公斤，'
          '${last.date.month}月${last.date.day}日 ${last.value.toStringAsFixed(1)} 公斤',
      child: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) =>
                _pick(d.localPosition.dx, box.maxWidth),
            onHorizontalDragUpdate: (d) =>
                _pick(d.localPosition.dx, box.maxWidth),
            onHorizontalDragEnd: (_) => _release(),
            onHorizontalDragCancel: _release,
            onLongPressStart: (d) => _pick(d.localPosition.dx, box.maxWidth),
            onLongPressMoveUpdate: (d) =>
                _pick(d.localPosition.dx, box.maxWidth),
            onLongPressEnd: (_) => _release(),
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size(box.maxWidth, 212),
                painter: _ChartPainter(
                  from: _from,
                  to: _to,
                  morph: _morph,
                  draw: _draw,
                  cursor: _cursor,
                  touch: _touch,
                  picked: _picked,
                  target: widget.targetWeight,
                  palette: p,
                  label: DefaultTextStyle.of(context)
                      .style
                      .merge(AppTheme.captionSm(p.textSecondary)),
                  scaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.3),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一段体重数据归一化后的形状，固定采样点数，方便两段之间插值。
@visibleForTesting
class ChartShape {
  ChartShape._(this.ys, this.minY, this.maxY, this.spots);

  static const samples = 72;

  /// 等距采样的体重值。
  final List<double> ys;
  final double minY;
  final double maxY;
  final List<({double x, double value, DateTime date})> spots;

  factory ChartShape.of(List<HealthRecord> weights, double? target) {
    // 同一天多次记录只留最后一次，否则曲线会竖着跳。
    final byDay = <int, HealthRecord>{};
    for (final r in weights) {
      byDay[DateTime.utc(r.date.year, r.date.month, r.date.day)
          .millisecondsSinceEpoch] = r;
    }
    final keys = byDay.keys.toList()..sort();
    final span = keys.last - keys.first;
    final list = [
      for (final k in keys)
        (
          x: span == 0 ? 1.0 : (k - keys.first) / span,
          value: byDay[k]!.value!,
          date: byDay[k]!.date,
        ),
    ];
    final values = [for (final s in list) s.value, if (target != null) target];
    final lo = values.reduce(math.min);
    final hi = values.reduce(math.max);
    final pad = (hi - lo).clamp(0.2, 10.0) * 0.22;
    return ChartShape._(
      _monotone(list.map((s) => s.x).toList(), list.map((s) => s.value).toList()),
      lo - pad,
      hi + pad,
      list,
    );
  }

  static ChartShape lerp(ChartShape a, ChartShape b, double t) => ChartShape._(
        [
          for (var i = 0; i < samples; i++)
            a.ys[i] + (b.ys[i] - a.ys[i]) * t,
        ],
        a.minY + (b.minY - a.minY) * t,
        a.maxY + (b.maxY - a.maxY) * t,
        b.spots,
      );

  bool sameAs(ChartShape o) =>
      minY == o.minY && maxY == o.maxY && listEquals(spots, o.spots);

  double valueAt(double x) {
    final f = x.clamp(0.0, 1.0) * (samples - 1);
    final i = math.min(f.floor(), samples - 2);
    return ys[i] + (ys[i + 1] - ys[i]) * (f - i);
  }

  /// 单调三次插值：线条圆润，但不会冲出真实数据的高低点。
  static List<double> _monotone(List<double> x, List<double> y) {
    final n = x.length;
    if (n == 1) return List.filled(samples, y.first);
    final d = [for (var i = 0; i < n - 1; i++) (y[i + 1] - y[i]) / (x[i + 1] - x[i])];
    final m = List<double>.filled(n, 0);
    m[0] = d.first;
    m[n - 1] = d.last;
    for (var i = 1; i < n - 1; i++) {
      m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2;
    }
    for (var i = 0; i < n - 1; i++) {
      if (d[i] == 0) {
        m[i] = m[i + 1] = 0;
        continue;
      }
      final a = m[i] / d[i];
      final b = m[i + 1] / d[i];
      final s = a * a + b * b;
      if (s > 9) {
        final k = 3 / math.sqrt(s);
        m[i] = k * a * d[i];
        m[i + 1] = k * b * d[i];
      }
    }
    var j = 0;
    return [
      for (var s = 0; s < samples; s++)
        () {
          final px = s / (samples - 1);
          while (j < n - 2 && px > x[j + 1]) {
            j++;
          }
          final h = x[j + 1] - x[j];
          final t = ((px - x[j]) / h).clamp(0.0, 1.0);
          final t2 = t * t;
          final t3 = t2 * t;
          return (2 * t3 - 3 * t2 + 1) * y[j] +
              (t3 - 2 * t2 + t) * h * m[j] +
              (-2 * t3 + 3 * t2) * y[j + 1] +
              (t3 - t2) * h * m[j + 1];
        }(),
    ];
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.from,
    required this.to,
    required this.morph,
    required this.draw,
    required this.cursor,
    required this.touch,
    required this.picked,
    required this.target,
    required this.palette,
    required this.label,
    required this.scaler,
  }) : super(repaint: Listenable.merge([morph, draw, cursor, touch]));

  static const left = 36.0;
  static const right = 12.0;
  static const _top = 34.0;
  static const _bottom = 26.0;

  final ChartShape from;
  final ChartShape to;
  final Animation<double> morph;
  final Animation<double> draw;
  final Animation<double> cursor;
  final Animation<double> touch;
  final int? picked;
  final double? target;
  final ChongjiPalette palette;
  final TextStyle label;
  final TextScaler scaler;

  TextPainter _text(String s, TextStyle style) => TextPainter(
        text: TextSpan(
          text: s,
          style: style.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();

  static double _phase(double t, double a, double b) =>
      ((t - a) / (b - a)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final s = ChartShape.lerp(from, to, morph.value);
    final w = size.width - left - right;
    final h = size.height - _top - _bottom;
    double px(double x) => left + x * w;
    double py(double v) => _top + h - (v - s.minY) / (s.maxY - s.minY) * h;
    final accent = palette.accent;
    final reveal = Curves.easeInOutCubic.transform(draw.value);

    // 横线与刻度
    final grid = Paint()
      ..color = palette.divider
      ..strokeWidth = 0.8;
    for (final f in const [0.0, 0.5, 1.0]) {
      final v = s.minY + (s.maxY - s.minY) * f;
      final y = py(v);
      canvas.drawLine(Offset(left, y), Offset(size.width - right, y), grid);
      final tp = _text(v.toStringAsFixed(1), label);
      tp.paint(canvas, Offset(left - 8 - tp.width, y - tp.height / 2));
    }

    // 日期：起、中、止
    final d0 = to.spots.first.date;
    final d1 = to.spots.last.date;
    final days = d1.difference(d0).inDays;
    String day(DateTime d) => days > 400
        ? '${d.year % 100}年${d.month}月'
        : '${d.month}/${d.day}';
    final fade = morph.value.clamp(0.0, 1.0);
    final dateStyle = label.copyWith(
      color: label.color!.withValues(alpha: label.color!.a * fade),
    );
    final dates = [
      (0.0, d0),
      if (days > 1) (0.5, d0.add(Duration(days: days ~/ 2))),
      if (days > 0) (1.0, d1),
    ];
    for (final (f, d) in dates) {
      final tp = _text(day(d), dateStyle);
      final x = (px(f) - tp.width / 2)
          .clamp(left - 8, size.width - tp.width);
      tp.paint(canvas, Offset(x, size.height - tp.height));
    }

    // 曲线与面积
    final line = Path();
    for (var i = 0; i < ChartShape.samples; i++) {
      final x = px(i / (ChartShape.samples - 1));
      final y = py(s.ys[i]);
      i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
    }
    final area = Path.from(line)
      ..lineTo(px(1), _top + h)
      ..lineTo(px(0), _top + h)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, _top),
          Offset(0, _top + h),
          [
            accent.withValues(alpha: 0.26 * _phase(draw.value, 0.5, 1)),
            accent.withValues(alpha: 0),
          ],
        ),
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = accent;
    if (reveal >= 1) {
      canvas.drawPath(line, stroke);
    } else {
      final m = line.computeMetrics().first;
      canvas.drawPath(m.extractPath(0, m.length * reveal), stroke);
    }

    // 目标线
    if (target != null) {
      final y = py(target!);
      final dash = Paint()
        ..color = palette.gold.withValues(alpha: 0.9)
        ..strokeWidth = 1.4;
      for (var x = left; x < size.width - right; x += 9) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 5, size.width - right), y),
          dash,
        );
      }
      final tp = _text(
        '目标 ${target!.toStringAsFixed(1)}',
        label.copyWith(color: palette.goldText, fontWeight: FontWeight.w700),
      );
      // 曲线起点若压住文字，就放到线的另一侧。
      final above = s.valueAt(0.1) <= target!;
      tp.paint(
        canvas,
        Offset(left + 4, above ? y - tp.height - 3 : y + 3),
      );
    }

    // 真实记录点
    if (to.spots.length <= 12) {
      final a = _phase(draw.value, 0.7, 1) * _phase(morph.value, 0.6, 1);
      if (a > 0) {
        for (final sp in to.spots.take(to.spots.length - 1)) {
          final o = Offset(px(sp.x), py(s.valueAt(sp.x)));
          canvas
            ..drawCircle(o, 4 * a, Paint()..color = palette.surface)
            ..drawCircle(o, 2.8 * a, Paint()..color = accent);
        }
      }
    }

    // 光标：平时停在最新一条，划动时跟着手指
    final show = _phase(draw.value, 0.85, 1);
    if (show <= 0) return;
    final cx = px(cursor.value.clamp(0.0, 1.0));
    final cy = py(s.valueAt(cursor.value));
    final t = touch.value.clamp(0.0, 1.0);
    if (t > 0) {
      canvas.drawLine(
        Offset(cx, _top - 6),
        Offset(cx, _top + h),
        Paint()
          ..color = palette.textPrimary.withValues(alpha: 0.3 * t)
          ..strokeWidth = 1.3,
      );
    }
    canvas
      ..drawCircle(
        Offset(cx, cy),
        (9 + 7 * touch.value) * show,
        Paint()..color = accent.withValues(alpha: 0.2),
      )
      ..drawCircle(Offset(cx, cy), 7 * show, Paint()..color = palette.surface)
      ..drawCircle(Offset(cx, cy), 4.8 * show, Paint()..color = accent);

    if (t > 0 && picked != null) {
      final sp = to.spots[picked!];
      final tp = TextPainter(
        text: TextSpan(
          children: [
            TextSpan(
              text: '${_num(sp.value)} kg',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            TextSpan(
              text: '  ${sp.date.year == DateTime.now().year ? '' : '${sp.date.year}/'}'
                  '${sp.date.month}/${sp.date.day}',
              style: TextStyle(
                fontSize: 12,
                color: palette.canvas.withValues(alpha: 0.78 * t),
              ),
            ),
          ],
          style: label.copyWith(color: palette.canvas.withValues(alpha: t)),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final bw = tp.width + 22;
      final bh = tp.height + 10;
      final bx = (cx - bw / 2).clamp(0.0, size.width - bw);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(bx, -4, bw, bh),
          const Radius.circular(12),
        ),
        Paint()..color = palette.textPrimary.withValues(alpha: t),
      );
      tp.paint(canvas, Offset(bx + 11, 1));
    }
  }

  static String _num(double v) =>
      v.toStringAsFixed((v * 10 - (v * 10).round()).abs() < 0.001 ? 1 : 2);

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.from != from ||
      old.to != to ||
      old.picked != picked ||
      old.palette != palette ||
      old.scaler != scaler ||
      old.target != target;
}
