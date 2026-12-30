import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';

/// 横向刻度尺：左右拖动选数，每过一格有轻触感。
class TickRuler extends StatefulWidget {
  const TickRuler({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
    required this.semanticLabel,
    this.majorEvery = 5,
    this.unit = '',
  });

  final double value;
  final double min;
  final double max;
  final double step;

  /// 每隔几格画一条长线并标数字。
  final int majorEvery;
  final ValueChanged<double> onChanged;
  final String semanticLabel;
  final String unit;

  @override
  State<TickRuler> createState() => _TickRulerState();
}

class _TickRulerState extends State<TickRuler> {
  static const double _gap = 14;

  /// 拖动中的连续格数；松手后以 [TickRuler.value] 为准。
  double? _drag;

  int get _total => ((widget.max - widget.min) / widget.step).round();
  double get _current => (widget.value - widget.min) / widget.step;
  int get _digits => widget.step < 1 ? 1 : 0;

  double _valueAt(int n) => double.parse(
        (widget.min + n * widget.step).toStringAsFixed(_digits),
      );

  void _emit(int n) {
    final next = _valueAt(n.clamp(0, _total));
    if ((next - widget.value).abs() < widget.step / 100) return;
    HapticFeedback.selectionClick();
    widget.onChanged(next);
  }

  String _say(double v) => '${v.toStringAsFixed(_digits)} ${widget.unit}';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final n = _current.round();
    return Semantics(
      slider: true,
      label: widget.semanticLabel,
      value: _say(widget.value),
      increasedValue: _say(_valueAt(math.min(n + 1, _total))),
      decreasedValue: _say(_valueAt(math.max(n - 1, 0))),
      onIncrease: () => _emit(n + 1),
      onDecrease: () => _emit(n - 1),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => setState(() => _drag = _current),
        onHorizontalDragUpdate: (d) {
          // 累计小数格，慢慢拖也不会丢位移。
          final next = ((_drag ?? _current) - d.delta.dx / _gap)
              .clamp(0.0, _total.toDouble());
          setState(() => _drag = next);
          _emit(next.round());
        },
        onHorizontalDragEnd: (_) => setState(() => _drag = null),
        onHorizontalDragCancel: () => setState(() => _drag = null),
        child: SizedBox(
          height: 84,
          width: double.infinity,
          child: CustomPaint(
            painter: _RulerPainter(
              position: _drag ?? _current,
              total: _total,
              isMajor: (i) =>
                  (_valueAt(i) / widget.step).round() % widget.majorEvery == 0,
              labelOf: (i) => _valueAt(i).toStringAsFixed(_digits),
              minor: p.textTertiary.withValues(alpha: 0.35),
              major: p.textSecondary,
              needle: p.buttonBg,
              labelStyle: AppTheme.bigNumber(p.textSecondary, size: 16)
                  .copyWith(fontWeight: FontWeight.w500),
              scaler: MediaQuery.textScalerOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.position,
    required this.total,
    required this.isMajor,
    required this.labelOf,
    required this.minor,
    required this.major,
    required this.needle,
    required this.labelStyle,
    required this.scaler,
  });

  final double position;
  final int total;
  final bool Function(int) isMajor;
  final String Function(int) labelOf;
  final Color minor;
  final Color major;
  final Color needle;
  final TextStyle labelStyle;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = _TickRulerState._gap;
    final mid = size.width / 2;
    final half = (mid / gap).ceil() + 3;
    final from = math.max(0, position.floor() - half);
    final to = math.min(total, position.ceil() + half);
    canvas.clipRect(Offset.zero & size);
    final paint = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var i = from; i <= to; i++) {
      final x = mid + (i - position) * gap;
      final big = isMajor(i);
      paint.color = big ? major : minor;
      canvas.drawLine(Offset(x, 14), Offset(x, big ? 44 : 30), paint);
      if (big) {
        final tp = TextPainter(
          text: TextSpan(text: labelOf(i), style: labelStyle),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 52));
      }
    }
    canvas.drawLine(
      Offset(mid, 4),
      Offset(mid, 48),
      Paint()
        ..color = needle
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _RulerPainter old) =>
      old.position != position ||
      old.total != total ||
      old.needle != needle ||
      old.major != major ||
      old.scaler != scaler;
}
