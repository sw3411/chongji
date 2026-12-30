import 'package:flutter/material.dart';

/// 时刻封面的共享照片：列表里的卡片和详情页大图是同一张，打开时连续放大。
class MomentHero extends StatelessWidget {
  const MomentHero({
    super.key,
    required this.id,
    required this.child,
    this.radius = 0,
    this.flightChild,
  });

  final String id;

  /// 这一侧的圆角，飞行途中会平滑过渡到另一侧的圆角。
  final double radius;
  final Widget child;

  /// 飞行时显示的内容；详情页是可翻页的相册，飞的只是当前那一张。
  final Widget? flightChild;

  @override
  Widget build(BuildContext context) => Hero(
        tag: 'moment-cover-$id',
        // 直线缩放，比默认的弧线更像"从这里打开"。
        createRectTween: (a, b) => RectTween(begin: a, end: b),
        flightShuttleBuilder: (_, animation, direction, from, to) {
          MomentHero? side(BuildContext c) =>
              c.findAncestorWidgetOfExactType<MomentHero>();
          final push = direction == HeroFlightDirection.push;
          final list = side(push ? from : to);
          // 始终飞详情页那张高清图，落地时不会变糊。
          final detail = side(push ? to : from);
          final r0 = list?.radius ?? 0;
          final r1 = detail?.radius ?? 0;
          return AnimatedBuilder(
            animation: animation,
            child: detail?.flightChild ?? detail?.child,
            builder: (_, child) => ClipRRect(
              borderRadius: BorderRadius.circular(
                r0 + (r1 - r0) * animation.value,
              ),
              child: child,
            ),
          );
        },
        child: child,
      );
}
