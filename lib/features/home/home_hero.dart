import 'dart:async';
import 'dart:io' as io;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/theme.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';
import '../../shared/widgets/sync_button.dart';

/// 首页滚动时顶栏的高度（不含状态栏）。
const homeBarHeight = 54.0;

/// 首页大图：左右翻页带视差，上滑时比内容慢，下拉时跟手放大。
class HeroPhotos extends StatefulWidget {
  const HeroPhotos({
    super.key,
    required this.images,
    required this.fallback,
    required this.scroll,
  });

  /// 照片路径；为空时显示渐变底。
  final List<String> images;
  final Gradient fallback;
  final ScrollController scroll;

  /// 按大图高度解码，预加载与显示必须用同一个来源才能命中缓存。
  static ImageProvider provider(
    BuildContext context,
    String path,
    double height,
  ) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // 高度变化动画期间不要反复解码：按 64 像素取整。
    final h = (height * 1.15 * dpr / 64).ceil() * 64;
    return ResizeImage.resizeIfNeeded(
      null,
      h.clamp(64, 1792),
      FileImage(io.File(path)),
    );
  }

  @override
  State<HeroPhotos> createState() => _HeroPhotosState();
}

class _HeroPhotosState extends State<HeroPhotos> {
  static const _interval = Duration(seconds: 8);
  final _pages = PageController();
  Timer? _timer;
  bool _touching = false;

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didUpdateWidget(HeroPhotos old) {
    super.didUpdateWidget(old);
    if (listEquals(old.images, widget.images)) return;
    _restart();
    // 照片变少时，控制器可能停在已经不存在的页。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pages.hasClients) return;
      final last = widget.images.length - 1;
      if ((_pages.page ?? 0) > last && last >= 0) _pages.jumpToPage(last);
    });
  }

  void _restart() {
    _timer?.cancel();
    if (widget.images.length < 2) return;
    _timer = Timer.periodic(_interval, (_) => _advance());
  }

  void _advance() {
    if (!mounted || _touching || !_pages.hasClients) return;
    // 页面被盖住、切走，或已经滑过大图时不翻页，省电也不打扰。
    if (!TickerMode.of(context)) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (reduceMotion(context)) return;
    if (widget.scroll.hasClients && widget.scroll.offset > 80) return;
    final next = ((_pages.page ?? 0).round() + 1) % widget.images.length;
    _pages.animateToPage(
      next,
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeInOutCubicEmphasized,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  double _pageOr(int fallback) =>
      _pages.hasClients && _pages.position.haveDimensions
          ? (_pages.page ?? fallback.toDouble())
          : fallback.toDouble();

  @override
  Widget build(BuildContext context) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(gradient: widget.fallback),
      child: const SizedBox.expand(),
    );
    if (widget.images.isEmpty) return fallback;
    return LayoutBuilder(
      builder: (context, box) {
        return Listener(
          onPointerDown: (_) => _touching = true,
          onPointerUp: (_) {
            _touching = false;
            _restart();
          },
          onPointerCancel: (_) => _touching = false,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              AnimatedBuilder(
                animation: widget.scroll,
                builder: (context, child) {
                  final o =
                      widget.scroll.hasClients ? widget.scroll.offset : 0.0;
                  if (o < 0) {
                    // 下拉：照片从顶边开始放大，填满拉出来的空隙。
                    final s = (box.maxHeight - o) / box.maxHeight;
                    return Transform(
                      alignment: Alignment.topCenter,
                      transform: Matrix4.diagonal3Values(s, s, 1)
                        ..setTranslationRaw(0, o, 0),
                      child: child,
                    );
                  }
                  return Transform.translate(
                    offset: Offset(0, math.min(o * 0.42, box.maxHeight)),
                    child: child,
                  );
                },
                child: RepaintBoundary(
                  child: PageView.builder(
                    controller: _pages,
                    itemCount: widget.images.length,
                    onPageChanged: (_) {
                      if (_touching) HapticFeedback.selectionClick();
                    },
                    itemBuilder: (context, i) => ClipRect(
                      child: AnimatedBuilder(
                        animation: _pages,
                        builder: (context, child) {
                          final d = (i - _pageOr(i)).clamp(-1.0, 1.0);
                          return Transform.translate(
                            offset: Offset(-d * box.maxWidth * 0.36, 0),
                            child: child,
                          );
                        },
                        child: Image(
                          image: HeroPhotos.provider(
                            context,
                            widget.images[i],
                            box.maxHeight,
                          ),
                          fit: BoxFit.cover,
                          // 宠物的脸多半偏上，裁切时往上让一点。
                          alignment: const Alignment(0, -0.25),
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => fallback,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.images.length > 1)
                Positioned(
                  right: 24,
                  bottom: 116,
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _pages,
                      builder: (context, _) =>
                          _dots(widget.images.length, _pageOr(0)),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 指示点宽度随手指连续变化；照片多时只画当前附近几个。
  Widget _dots(int n, double page) {
    const window = 7;
    final first = n <= window
        ? 0
        : (page.round() - window ~/ 2).clamp(0, n - window);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = first; i < first + math.min(n, window); i++)
          () {
            final a = (1 - (i - page).abs()).clamp(0.0, 1.0);
            return Container(
              width: 5 + 13 * a,
              height: 5,
              margin: const EdgeInsets.only(left: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.5 + 0.5 * a),
                borderRadius: BorderRadius.circular(3),
              ),
            );
          }(),
      ],
    );
  }
}

/// 换宠物时，新内容从头像的位置铺成圆，盖住旧内容。
class CircleReveal extends StatefulWidget {
  const CircleReveal({
    super.key,
    required this.id,
    required this.center,
    required this.child,
    this.ready,
  });

  /// 铺开前的准备（最多等 250ms）。
  final Future<void> Function()? ready;

  /// 变化时触发一次铺开。
  final String id;
  final Offset center;
  final Widget child;

  @override
  State<CircleReveal> createState() => _CircleRevealState();
}

class _CircleRevealState extends State<CircleReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
    value: 1,
  );
  (String, Widget)? _old;

  @override
  void didUpdateWidget(CircleReveal old) {
    super.didUpdateWidget(old);
    if (old.id == widget.id || reduceMotion(context)) return;
    _old = (old.id, old.child);
    _t.value = 0;
    _start(widget.id);
  }

  Future<void> _start(String id) async {
    await widget.ready?.call().timeout(
          const Duration(milliseconds: 250),
          onTimeout: () {},
        );
    // 等待期间又换了一只，就交给后一次处理。
    if (!mounted || widget.id != id) return;
    _t.forward(from: 0).whenComplete(() {
      if (mounted) setState(() => _old = null);
    });
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final old = _old;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (old != null)
          KeyedSubtree(
            key: ValueKey(old.$1),
            child: IgnorePointer(child: old.$2),
          ),
        AnimatedBuilder(
          key: ValueKey(widget.id),
          animation: _t,
          child: widget.child,
          builder: (context, child) => ClipPath(
            clipper: _CircleClipper(_t.value, widget.center),
            // 铺满后撤掉裁剪，避免每帧多一层开销，也让下拉放大不被裁掉。
            clipBehavior: _t.value >= 1 ? Clip.none : Clip.antiAlias,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _CircleClipper extends CustomClipper<Path> {
  _CircleClipper(this.t, this.center);

  final double t;
  final Offset center;

  @override
  Path getClip(Size size) {
    if (t >= 1) {
      return Path()..addRect((Offset.zero & size).inflate(size.height));
    }
    final far = Offset(
      math.max(center.dx, size.width - center.dx),
      math.max(center.dy, size.height - center.dy),
    ).distance;
    return Path()
      ..addOval(
        Rect.fromCircle(
          center: center,
          radius: far * Curves.easeOutCubic.transform(t),
        ),
      );
  }

  @override
  bool shouldReclip(_CircleClipper old) => old.t != t || old.center != center;
}

/// 裁掉照片视差超出大图底边的部分，但保留上方下拉放大的部分。
class HeroBottomClipper extends CustomClipper<Rect> {
  const HeroBottomClipper();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, -size.height, size.width, size.height);

  @override
  bool shouldReclip(HeroBottomClipper old) => false;
}

/// 首页悬浮顶栏：照片上透明，滑过照片后变成玻璃，体重数字从托盘飞进来。
class HomeTopBar extends StatelessWidget {
  const HomeTopBar({
    super.key,
    required this.scroll,
    required this.heroHeight,
    required this.trayAnchor,
    required this.weightText,
    required this.pet,
    required this.pets,
    required this.onSelectPet,
    required this.onAddPet,
    required this.onAi,
    required this.onSettings,
  });

  final ScrollController scroll;
  final Animation<double> heroHeight;

  /// 托盘里体重数字左上角的位置：dx 距左边，dy 距大图底边。
  final ValueListenable<Offset?> trayAnchor;

  /// null 表示还没有体重，不需要飞入。
  final String? weightText;
  final Pet pet;
  final List<Pet> pets;
  final ValueChanged<String> onSelectPet;
  final VoidCallback onAddPet;
  final VoidCallback onAi;
  final VoidCallback onSettings;

  static TextStyle weightStyle(Color color) =>
      AppTheme.displayNumber(color, size: 34);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final top = MediaQuery.paddingOf(context).top;
    final width = MediaQuery.sizeOf(context).width;
    final barH = top + homeBarHeight;
    final scaler = MediaQuery.textScalerOf(context);

    // 只为了排版：量出体重数字的宽高。
    Size? number;
    if (weightText != null) {
      final tp = TextPainter(
        text: TextSpan(text: weightText, style: weightStyle(Colors.white)),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      number = Size(tp.width + 24, tp.height);
      tp.dispose();
    }

    return AnimatedBuilder(
      animation: Listenable.merge([scroll, heroHeight, trayAnchor]),
      builder: (context, _) {
        final s = scroll.hasClients ? scroll.offset : 0.0;
        final g = ((s - (heroHeight.value - barH - 56)) / 56).clamp(0.0, 1.0);
        final fg = Color.lerp(Colors.white, p.textPrimary, g)!;
        const scale = 0.6;
        final reserve = number == null ? 0.0 : number.width * scale + 6;

        Widget? flying;
        final anchor = trayAnchor.value;
        if (number != null && anchor != null) {
          // 缩放以左侧中点为原点，所以全程按中线对齐。
          final yTray = heroHeight.value - anchor.dy - s + number.height / 2;
          final yBar = top + homeBarHeight / 2;
          final y = math.max(yTray, yBar);
          final k = Curves.easeInOut
              .transform((1 - (y - yBar) / 96).clamp(0.0, 1.0));
          final xBar = width - 6 - 3 * 44 - reserve;
          flying = Positioned(
            left: 0,
            top: 0,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Transform(
                  alignment: Alignment.centerLeft,
                  transform: Matrix4.diagonal3Values(
                    lerpDouble(1, scale, k)!,
                    lerpDouble(1, scale, k)!,
                    1,
                  )..setTranslationRaw(
                      lerpDouble(anchor.dx, xBar, k)!,
                      y - number.height / 2,
                      0,
                    ),
                  child: WeightNumber(text: weightText!, color: fg),
                ),
              ),
            ),
          );
        }

        return Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: barH,
              child: Stack(
                children: [
                  if (g > 0)
                    Positioned.fill(
                      child: ClipRect(
                        child: BackdropFilter(
                          filter: ImageFilter.blur(
                            sigmaX: 20 * g,
                            sigmaY: 20 * g,
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: p.canvas.withValues(alpha: 0.72 * g),
                              border: Border(
                                bottom: BorderSide(
                                  color: p.divider.withValues(alpha: g),
                                  width: 0.8,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 16,
                    right: 6,
                    bottom: 0,
                    height: homeBarHeight,
                    child: Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: reserve * g),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: PressScale(
                                child: PetSwitcherChip(
                                  pet: pet,
                                  pets: pets,
                                  onPhoto: true,
                                  photoColor: fg,
                                  onSelect: onSelectPet,
                                  onAddPet: onAddPet,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 44,
                          child: SyncButtonLight(color: fg, shadows: g < 0.5),
                        ),
                        for (final (icon, tip, tap) in [
                          (PhosphorIconsDuotone.sparkle, 'AI 助手', onAi),
                          (PhosphorIconsDuotone.gear, '设置', onSettings),
                        ])
                          SizedBox(
                            width: 44,
                            child: PressScale(
                              scale: 0.82,
                              child: IconButton(
                                icon: Icon(
                                  icon,
                                  color: fg,
                                  shadows:
                                      g < 0.5 ? AppTheme.bannerShadow : null,
                                ),
                                tooltip: tip,
                                onPressed: tap,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (flying != null) flying,
          ],
        );
      },
    );
  }
}

/// 体重大数字 + 单位；新记录保存后每一位滚到新值。
class WeightNumber extends StatelessWidget {
  const WeightNumber({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          RollingNumber(text, style: HomeTopBar.weightStyle(color)),
          const SizedBox(width: 3),
          Text(
            'kg',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: color.withValues(alpha: 0.85),
            ),
          ),
        ],
      );
}

/// 今日照护进度环；当面从未完成变成全部完成时，撒一把爪印。
class CareRing extends StatefulWidget {
  const CareRing({
    super.key,
    required this.done,
    required this.total,
    required this.scopeId,
  });

  final int done;
  final int total;

  /// 换宠物或跨天时变化，避免把切换误当成刚完成。
  final String scopeId;

  @override
  State<CareRing> createState() => _CareRingState();
}

class _CareRingState extends State<CareRing> {
  @override
  void didUpdateWidget(CareRing old) {
    super.didUpdateWidget(old);
    final finished = widget.total > 0 &&
        widget.done >= widget.total &&
        old.done < old.total &&
        old.total == widget.total &&
        old.scopeId == widget.scopeId;
    if (finished && !reduceMotion(context) && TickerMode.of(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        HapticFeedback.mediumImpact();
        final box = context.findRenderObject()! as RenderBox;
        showPawBurst(context, box.localToGlobal(box.size.center(Offset.zero)));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      width: 28,
      height: 28,
      child: SpringBuilder(
        value: widget.total == 0 ? 0 : widget.done / widget.total,
        spring: Springs.bouncy,
        builder: (_, v, __, ___) => CustomPaint(
          painter: _RingPainter(
            v,
            p.surfaceAlt,
            widget.done >= widget.total ? p.success : p.accent,
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.v, this.track, this.color);

  final double v;
  final Color track;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(3);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint);
    if (v > 0.002) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * v.clamp(0.0, 1.0),
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.v != v || old.color != color || old.track != track;
}

/// 在屏幕某处撒一把爪印，播完自动移除。
void showPawBurst(BuildContext context, Offset at) {
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => IgnorePointer(
      child: _PawBurst(at: at, onDone: () => entry.remove()),
    ),
  );
  overlay.insert(entry);
}

class _PawBurst extends StatefulWidget {
  const _PawBurst({required this.at, required this.onDone});

  final Offset at;
  final VoidCallback onDone;

  @override
  State<_PawBurst> createState() => _PawBurstState();
}

class _PawBurstState extends State<_PawBurst>
    with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..forward().whenComplete(widget.onDone);

  late final _paws = () {
    final r = math.Random();
    return [
      for (var i = 0; i < 14; i++)
        (
          angle: -math.pi * (0.05 + 0.5 * r.nextDouble()),
          reach: 90 + r.nextDouble() * 190,
          size: 14 + r.nextDouble() * 14,
          gold: r.nextBool(),
        ),
    ];
  }();

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        builder: (context, _) {
          final t = _t.value;
          final out = Curves.easeOutQuart.transform((t / 0.6).clamp(0.0, 1.0));
          return Stack(
            children: [
              for (final w in _paws)
                Positioned(
                  left: widget.at.dx + math.cos(w.angle) * w.reach * out,
                  top: widget.at.dy +
                      math.sin(w.angle) * w.reach * out +
                      170 * t * t,
                  child: Opacity(
                    opacity: (1 - (t - 0.55) / 0.45).clamp(0.0, 1.0),
                    child: Transform.rotate(
                      angle: math.cos(w.angle) * out * 1.4,
                      child: Icon(
                        PhosphorIconsFill.pawPrint,
                        size: w.size * out,
                        color: w.gold ? AppTheme.gold : AppTheme.terracotta,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}
